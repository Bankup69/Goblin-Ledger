-- Tooltip: prices, best times and where you own the item, on every item tooltip.
local _, GL = ...
local C = GL.COLORS

local function addLines(tip, id)
  local s = GL.db and GL.db.settings
  if not s or not s.tooltip or not id then return end
  local rec = GL.Prices:Get(id)
  local live = GL.Prices:Live(id)
  local added = false
  if s.tipMarket and (rec or live) then
    if live then
      tip:AddDoubleLine(C.gold .. "AH now|r", GL:Money(live), 1, 1, 1, 1, 1, 1)
    end
    if rec then
      tip:AddDoubleLine(C.gold .. "Market|r " .. C.grey .. "(14 day)|r",
        GL:Money(rec.market) .. C.grey .. " / " .. "|r" .. GL:Money(rec.historical), 1, 1, 1, 1, 1, 1)
    end
    added = true
  end
  if rec and s.tipSold and rec.soldPerDay > 0 then
    tip:AddDoubleLine(C.gold .. "Sells|r", string.format("~%s a day", rec.soldPerDay), 1, 1, 1, 1, 1, 1)
    added = true
  end
  if rec and s.tipTimes and rec.cheapHour >= 0 then
    tip:AddDoubleLine(C.gold .. "Cheapest|r", GL:BucketText(rec.cheapHour), 1, 1, 1, 0.4, 1, 0.4)
    tip:AddDoubleLine(C.gold .. "Priciest|r",
      GL:BucketText(rec.priceyHour) .. C.grey .. string.format("  (%d%% swing)", rec.swing) .. "|r",
      1, 1, 1, 1, 0.6, 0.4)
    added = true
  end
  if s.tipOwned then
    local total, list = GL.Inventory:Where(id)
    if total > 0 then
      tip:AddDoubleLine(C.gold .. "You own|r", total .. "  " .. C.grey .. GL.Inventory:WhereText(list, 3) .. "|r",
        1, 1, 1, 1, 1, 1)
      added = true
    end
  end
  -- Recipe items: who already knows it.
  local r = GL.Recipes and GL.Recipes:ByRecipeItem(id)
  if r then
    local who = {}
    for key, c in pairs(GL.db.chars) do
      if c.known and c.known[r.prof] and c.known[r.prof][r.key] then who[#who + 1] = GL:ShortName(key) end
    end
    local req = r.req and (" (" .. r.prof .. " " .. r.req .. ")") or ""
    tip:AddLine(C.gold .. "Teaches|r " .. r.name .. req, 1, 1, 1)
    tip:AddLine(#who > 0 and (C.green .. "Known by: " .. table.concat(who, ", ") .. "|r")
      or (C.yellow .. "None of your characters know this yet|r"))
    added = true
  end
  if added then tip:Show() end
end

local function onItem(tip)
  if tip.GetItem then
    local _, link = tip:GetItem()
    addLines(tip, GL:ItemIDFromLink(link))
  end
end

GL:On("PLAYER_LOGIN", function()
  if TooltipDataProcessor and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip, data)
      if tip == GameTooltip or tip == ItemRefTooltip then
        addLines(tip, data and data.id)
      end
    end)
  else
    GameTooltip:HookScript("OnTooltipSetItem", onItem)
    if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", onItem) end
  end
end)
