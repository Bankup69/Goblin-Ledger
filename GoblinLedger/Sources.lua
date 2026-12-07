-- Sources: where to get a recipe, and whether the AH beats the trip.
local _, GL = ...
local S = {}
GL.Sources = S

-- Vendors: remember recipes they sell (with location) and buy prices for reagents.
function S:ScanMerchant()
  if not GetMerchantNumItems then return end
  local npc = UnitName("npc") or "Vendor"
  local zone, x, y = GL:PlayerPos()
  for i = 1, GetMerchantNumItems() do
    local link = GetMerchantItemLink(i)
    local id = GL:ItemIDFromLink(link)
    local name, _, price, qty, numAvailable, _, extendedCost = GetMerchantItemInfo(i)
    if id and price and price > 0 and not extendedCost then
      GL.Prices:RememberName(name, id)
      local unit = price / math.max(qty or 1, 1)
      local classID = GL.Compat.ItemClass(id)
      if classID == 9 then
        GL.db.vendorRecipes[id] = GL.db.vendorRecipes[id] or {}
        GL.db.vendorRecipes[id][npc] = {
          zone = zone, x = x, y = y, price = price,
          limited = numAvailable and numAvailable >= 0 or false,
          faction = UnitFactionGroup("player"),
        }
      else
        local old = GL.db.vendorPrices[id]
        if not old or unit < old then GL.db.vendorPrices[id] = unit end
      end
    end
  end
  GL:Fire("SOURCES")
end

GL:On("MERCHANT_SHOW", function() GL:Debounce("merchant", 0.3, function() S:ScanMerchant() end) end)

-- The recipe item for a recipe, if one exists.
function S:RecipeItem(r)
  if r.items and r.items[1] then return r.items[1] end
  local hit = GL.Prices:RecipeItemFor(r.name)
  if hit then return hit.id, hit.req end
  if r.saved and r.saved.recipeItem then return r.saved.recipeItem end
  return nil
end

local function npcText(npc, minutes, how)
  local t = string.format("%s - %s", npc.name, GL.Travel:WhereText(npc))
  if minutes then t = t .. string.format(", ~%d min (%s)", minutes, how) end
  return t
end

-- Every way to learn a recipe, cheapest real cost (price + your travel time) first.
-- Each option: { kind, price, cost, text, npc? }
function S:Options(r)
  local opts = {}
  local T = GL.Travel

  if r.auto then
    opts[#opts + 1] = { kind = "auto", price = 0, cost = 0, text = "Comes with the profession - nothing to buy" }
    return opts
  end

  -- 1. Already own the recipe item somewhere?
  local ownedItem, where = GL.Recipes:OwnedRecipeItem(r)
  if ownedItem then
    local e = where[1]
    local mine = e.mine
    opts[#opts + 1] = { kind = "owned", price = 0, cost = mine and 0 or 30, itemID = ownedItem, -- 30c postage
      text = mine and ("You already have it (" .. e.where .. ") - just use it")
        or string.format("%s has it (%s) - mail it over, it's free", GL:ShortName(e.char), e.where) }
  end

  -- 2. Trainer.
  local trainers = r.trainers
  if (not trainers or #trainers == 0) and r.saved and r.saved.fromTrainer then trainers = nil end
  if trainers and #trainers > 0 then
    local npc, minutes, how = T:Nearest(trainers)
    local price = r.trainCost or 0
    if npc then
      opts[#opts + 1] = { kind = "trainer", price = price, cost = price + T:TimeCost(minutes), npc = npc,
        minutes = minutes, text = "Trainer " .. GL:Money(price) .. ": " .. npcText(npc, minutes, how) }
    end
  elseif r.saved and r.saved.fromTrainer and r.saved.trainCost then
    opts[#opts + 1] = { kind = "trainer", price = r.saved.trainCost, cost = r.saved.trainCost + T:TimeCost(),
      text = "Trainer " .. GL:Money(r.saved.trainCost) .. " (your " .. r.prof .. " trainer)" }
  end

  local itemID = self:RecipeItem(r)
  if itemID then
    -- 3. Auction house.
    local rec = GL.Prices:Get(itemID)
    local live = GL.Prices:Live(itemID)
    local ah = live or (rec and rec.qty > 0 and (rec.minBuyout > 0 and rec.minBuyout or rec.market)) or nil
    if ah then
      opts[#opts + 1] = { kind = "ah", price = ah, cost = ah, itemID = itemID,
        text = "Auction house " .. GL:Money(ah) .. (rec and rec.qty > 0 and string.format(" (%d listed)", rec.qty) or "") }
    end

    -- 4. Vendors (database + any you've visited).
    local _, dbPrice = GL.Recipes:RecipeItemInfo(itemID)
    local npc, minutes, how, limited = T:Nearest(GL.Recipes:VendorsOf(itemID))
    if npc then
      local price = dbPrice or 0
      opts[#opts + 1] = { kind = "vendor", price = price, cost = price + T:TimeCost(minutes), itemID = itemID,
        npc = npc, minutes = minutes,
        text = "Vendor " .. GL:Money(price) .. ": " .. npcText(npc, minutes, how) .. (limited and " - limited stock" or "") }
    else
      local seen = GL.db.vendorRecipes[itemID]
      if seen then
        for name, v in pairs(seen) do
          if not v.faction or v.faction == UnitFactionGroup("player") then
            opts[#opts + 1] = { kind = "vendor", price = v.price, cost = v.price + T:TimeCost(), itemID = itemID,
              text = string.format("Vendor %s: %s - %s", GL:Money(v.price), name, v.zone or "?") }
            break
          end
        end
      end
    end

    -- 5. Drops, and Forever-only recipes whose source isn't in any database.
    local R = GL.Recipes
    local drops = R:Drops(itemID)
    if drops then
      local parts = {}
      for i, d in ipairs(drops) do
        if i > 2 then break end
        local npc = R:NPC(d[1])
        parts[#parts + 1] = string.format("%s (%s%%)", npc and npc.name or ("NPC " .. d[1]), d[2])
      end
      opts[#opts + 1] = { kind = "drop", cost = math.huge, itemID = itemID,
        text = "Drops from " .. table.concat(parts, ", ") .. " - farm it or watch the AH" }
    elseif R:WorldDrop(itemID) then
      opts[#opts + 1] = { kind = "drop", cost = math.huge, itemID = itemID,
        text = "Random world drop - watch the AH" }
    elseif R:NewSource(itemID) and not npc and not GL.db.vendorRecipes[itemID] then
      local vendor, place = R:FavorVendor(r.prof)
      local text = "New in Forever. Likely the Merchant's Favor vendor"
      if vendor then text = text .. " " .. vendor .. " (" .. place .. ")" end
      text = text .. ", or a Forever reputation vendor or drop. Costs Merchant's Favor, not gold."
      local cost = GL.db.settings.useFavor and T:TimeCost() or math.huge
      opts[#opts + 1] = { kind = "favor", cost = cost, price = 0, itemID = itemID, text = text }
    end
    if not ah and #opts == 0 then
      local usual = rec and rec.historical > 0 and (" (usually " .. GL:Money(rec.historical) .. ")") or ""
      opts[#opts + 1] = { kind = "drop", cost = math.huge, itemID = itemID,
        text = "Not on the AH right now" .. usual }
    end
  end
  table.sort(opts, function(a, b) return (a.cost or math.huge) < (b.cost or math.huge) end)
  return opts
end

-- One-line verdict plus the options.
function S:Verdict(r)
  local opts = self:Options(r)
  local best = opts[1]
  local C = GL.COLORS
  if not best or best.cost == math.huge then
    return C.grey .. (best and best.text or "No known source - check the AH") .. "|r", opts
  end
  if best.kind == "auto" then return C.green .. "Comes with the profession|r", opts end
  if best.kind == "owned" then return C.green .. "Free|r - " .. best.text, opts end
  local second
  for i = 2, #opts do if opts[i].cost < math.huge then second = opts[i] break end end
  if best.kind == "ah" and second and second.npc then
    return string.format("%sBuy on AH|r %s - beats the %d min trip by %s", C.green, GL:Money(best.price),
      second.minutes or GL.db.settings.fetchMinutes, GL:Money(second.cost - best.cost)), opts
  elseif best.npc and second and second.kind == "ah" then
    return string.format("%sGo get it|r - saves %s over the AH even counting your time", C.yellow,
      GL:Money(second.cost - best.cost)), opts
  end
  local label = ({ ah = "Buy on AH", vendor = "Go get it", trainer = "Train it" })[best.kind] or "Best"
  return C.green .. label .. "|r - " .. best.text, opts
end
