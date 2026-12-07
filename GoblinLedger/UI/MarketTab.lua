-- Market tab: the time-of-day heatmap for any item, plus the best buy-low/sell-high items.
local _, GL = ...
local UI, W = GL.UI, GL.UI.W
local C = GL.COLORS

local FLIP_COLS = {
  { title = "Item", width = 250, icon = true },
  { title = "Market", width = 100, justify = "RIGHT", sort = "market" },
  { title = "Swing", width = 70, justify = "RIGHT", sort = "swing" },
  { title = "Sold/day", width = 70, justify = "RIGHT", sort = "sold" },
  { title = "Buy around", width = 130, justify = "RIGHT" },
  { title = "Sell around", width = 130, justify = "RIGHT" },
}

local flipCache
local function flips(sortKey)
  if not flipCache then
    flipCache = {}
    local minSwing = 12 -- has to clear the 5% AH cut plus a real margin
    for id in pairs((_G.GoblinLedger_Data or {}).items or {}) do
      local rec = GL.Prices:Get(id)
      if rec and rec.swing >= minSwing and rec.soldPerDay >= 1 and rec.cheapHour >= 0 and rec.market > 0 then
        flipCache[#flipCache + 1] = {
          id = id, name = GL.Prices:Name(id), market = rec.market, swing = rec.swing, sold = rec.soldPerDay,
          buy = rec.cheapHour, sell = rec.priceyHour,
          score = rec.swing / 100 * rec.market * math.min(rec.soldPerDay, 50),
        }
      end
    end
  end
  local key = sortKey or "score"
  table.sort(flipCache, function(a, b) return a[key] > b[key] end)
  local out = {}
  local minSold = GL.db.settings.minSold
  for _, f in ipairs(flipCache) do
    if f.sold >= minSold then out[#out + 1] = f end
    if #out >= 300 then break end
  end
  return out
end

UI:AddTab("market", "Market", function(p)
  local state = { id = nil, sort = "score" }

  local label = W.Text(p, "GameFontNormal", "Item:")
  label:SetPoint("TOPLEFT", 0, -4)
  local search = W.Edit(p, 220, nil, "Type a name or shift-click an item")
  search:SetPoint("LEFT", label, "RIGHT", 10, 0)
  local function lookup(text)
    local id = GL:ItemIDFromLink(text) or GL.Prices:IdByName(text) or tonumber(text)
    if id then state.id = id p:Refresh()
    elseif text ~= "" then GL:Print("Couldn't find \"" .. text .. "\". Try the exact name or shift-click the item.") end
  end
  search:SetScript("OnEnterPressed", function(self) lookup(self:GetText()) self:ClearFocus() end)
  if ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link)
      if search:HasFocus() and link then
        search:SetText(GL.Prices:Name(GL:ItemIDFromLink(link)))
        lookup(link)
      end
    end)
  end

  local title = W.Text(p, "GameFontNormalLarge", "")
  title:SetPoint("TOPLEFT", 0, -34)
  local icon = p:CreateTexture(nil, "ARTWORK")
  icon:SetSize(22, 22)
  icon:SetPoint("RIGHT", title, "LEFT", -6, 0)

  local heat = W.Heatmap(p, 20)
  heat:SetPoint("TOPLEFT", 0, -60)

  local legend = W.Text(p, "GameFontDisableSmall",
    "|cff33cc33Green|r = cheaper than normal (buy).  |cffd93326Red|r = pricier (sell).  White dot = lots of sales.  Your local time.")
  legend:SetPoint("TOPLEFT", heat, "BOTTOMLEFT", 36, -2)

  local stats = W.Panel(p)
  stats:SetPoint("TOPLEFT", heat, "TOPRIGHT", 12, 4)
  stats:SetSize(250, 172)
  local statText = W.Text(stats, "GameFontHighlight", "")
  statText:SetPoint("TOPLEFT", 10, -10)
  statText:SetWidth(232)
  statText:SetJustifyV("TOP")
  statText:SetSpacing(3)
  local ahBtn = W.Button(stats, "Search AH", 100, 22, function()
    if state.id and not GL.Compat.AHSearch(GL.Prices:Name(state.id)) then GL:Print("Open the auction house first.") end
  end)
  ahBtn:SetPoint("BOTTOMRIGHT", -8, 8)

  local flipTitle = W.Text(p, "GameFontNormal", "Best time-of-day flips  " ..
    C.grey .. "(at least 12% daily swing and 1 sale a day; click one to see its heatmap)|r")
  flipTitle:SetPoint("TOPLEFT", 0, -258)

  local list = W.List(p, 784, 8, 20, FLIP_COLS, function(row, f)
    row.icon:SetTexture(GL.Compat.ItemIcon(f.id))
    row.cols[1]:SetText(f.name)
    row.cols[2]:SetText(GL:Money(f.market))
    row.cols[3]:SetText(C.green .. f.swing .. "%|r")
    row.cols[4]:SetText(tostring(f.sold))
    row.cols[5]:SetText(C.green .. GL:BucketText(f.buy) .. "|r")
    row.cols[6]:SetText(C.orange .. GL:BucketText(f.sell) .. "|r")
  end, function(f) state.id = f.id p:Refresh() end, function(row, f)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. f.id)
    GameTooltip:Show()
  end)
  list:SetPoint("TOPLEFT", 0, -296)
  W.Headers(p, list, FLIP_COLS, function(key) state.sort = key p:Refresh() end)

  function p:Refresh()
    if UI.marketItem then state.id, UI.marketItem = UI.marketItem, nil end
    local id = state.id
    if not id then
      title:SetText(C.grey .. "Pick an item to see when it's cheapest and priciest|r")
      icon:SetTexture(nil)
      heat:SetData(nil, nil)
      statText:SetText("")
      ahBtn:Hide()
    else
      icon:SetTexture(GL.Compat.ItemIcon(id))
      title:SetText(GL.Prices:Name(id))
      local price, sales = GL.Prices:Heat(id)
      heat:SetData(price, sales)
      local rec = GL.Prices:Get(id)
      local lines = {}
      local live = GL.Prices:Live(id)
      if live then lines[#lines + 1] = "AH now: " .. GL:Money(live) end
      if rec then
        lines[#lines + 1] = "Market: " .. GL:Money(rec.market)
        lines[#lines + 1] = "Lowest listed: " .. GL:Money(rec.minBuyout)
        lines[#lines + 1] = "14-day normal: " .. GL:Money(rec.historical)
        lines[#lines + 1] = "Listed: " .. rec.qty .. "   Sells ~" .. rec.soldPerDay .. "/day"
        lines[#lines + 1] = C.green .. "Buy: " .. GL:BucketText(rec.cheapHour) .. "|r"
        lines[#lines + 1] = C.orange .. "Sell: " .. GL:BucketText(rec.priceyHour) .. "|r"
        lines[#lines + 1] = "Daily swing: " .. rec.swing .. "%" ..
          (rec.swing < 12 and (C.grey .. " (too small to flip)|r") or "")
      else
        lines[#lines + 1] = C.grey .. "Never seen on your auction house.|r"
      end
      local total, where = GL.Inventory:Where(id)
      if total > 0 then lines[#lines + 1] = "You own " .. total .. ": " .. GL.Inventory:WhereText(where, 2) end
      if not price then lines[#lines + 1] = C.grey .. "Heatmap fills in after ~24 hours of data.|r" end
      statText:SetText(table.concat(lines, "\n"))
      ahBtn:Show()
    end
    list:SetItems(flips(state.sort))
  end
end)
