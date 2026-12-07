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

-- The recipe item for a recipe, if one exists (from AH data or what we've seen).
function S:RecipeItem(r)
  local hit = GL.Prices:RecipeItemFor(r.name)
  if hit then return hit.id, hit.req end
  if r.recipeItem then return r.recipeItem end
  return nil
end

local function timeCost()
  local s = GL.db.settings
  return (s.fetchMinutes / 60) * s.goldPerHour * 10000
end

-- Every way to learn a recipe, cheapest real cost first.
-- Each option: { kind = "trainer"|"ah"|"vendor"|"unknown", price, cost, text }
function S:Options(r)
  local opts = {}
  local travel = timeCost()
  if r.fromTrainer and r.trainCost then
    local where = ""
    local places = GL.db.places[r.prof]
    if places then
      for npc, p in pairs(places) do where = string.format(" - %s, %s", npc, p.zone or "?") break end
    end
    opts[#opts + 1] = { kind = "trainer", price = r.trainCost, cost = r.trainCost,
      text = "Trainer " .. GL:Money(r.trainCost) .. where }
  end
  local itemID = self:RecipeItem(r)
  if itemID then
    local rec = GL.Prices:Get(itemID)
    local live = GL.Prices:Live(itemID)
    local ah = live or (rec and rec.qty > 0 and (rec.minBuyout > 0 and rec.minBuyout or rec.market)) or nil
    if ah then
      opts[#opts + 1] = { kind = "ah", price = ah, cost = ah, itemID = itemID,
        text = "Auction house " .. GL:Money(ah) .. (rec and rec.qty > 0 and string.format(" (%d listed)", rec.qty) or "") }
    elseif rec then
      opts[#opts + 1] = { kind = "ah-none", price = nil, cost = math.huge, itemID = itemID,
        text = "Auction house: none listed right now (usually " .. GL:Money(rec.historical) .. ")" }
    end
    local vendors = GL.db.vendorRecipes[itemID]
    if vendors then
      for npc, v in pairs(vendors) do
        local myFaction = UnitFactionGroup("player")
        if not v.faction or v.faction == myFaction then
          local loc = v.x and string.format("%s (%.0f, %.0f)", v.zone or "?", v.x, v.y) or (v.zone or "?")
          opts[#opts + 1] = { kind = "vendor", price = v.price, cost = v.price + travel, itemID = itemID,
            text = string.format("Vendor %s - %s, %s%s", GL:Money(v.price), npc, loc, v.limited and " (limited stock)" or "") }
        end
      end
    end
  end
  table.sort(opts, function(a, b) return (a.cost or math.huge) < (b.cost or math.huge) end)
  return opts
end

-- One line verdict: "Buy on AH - 3g cheaper than a 15 min trip" etc.
function S:Verdict(r)
  local opts = self:Options(r)
  local best = opts[1]
  if not best or best.cost == math.huge then
    return GL.COLORS.grey .. "Source unknown - visit a trainer/vendor or check the AH|r", opts
  end
  if best.kind == "ah" then
    local vendor
    for _, o in ipairs(opts) do if o.kind == "vendor" then vendor = o break end end
    if vendor then
      return string.format("%sBuy on AH|r - beats the trip by %s (time valued at %dg/hr)",
        GL.COLORS.green, GL:Money(vendor.cost - best.cost), GL.db.settings.goldPerHour), opts
    end
    return GL.COLORS.green .. "Buy on AH|r - " .. GL:Money(best.price), opts
  elseif best.kind == "vendor" then
    local ah
    for _, o in ipairs(opts) do if o.kind == "ah" then ah = o break end end
    if ah then
      return string.format("%sGo get it|r - the trip saves %s over the AH", GL.COLORS.yellow,
        GL:Money(ah.cost - best.cost)), opts
    end
    return GL.COLORS.yellow .. "Go get it|r - " .. best.text, opts
  elseif best.kind == "trainer" then
    return GL.COLORS.green .. "Train it|r - " .. best.text, opts
  end
  return best.text, opts
end
