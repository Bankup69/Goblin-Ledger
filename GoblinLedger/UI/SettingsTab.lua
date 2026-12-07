-- Settings tab: three columns, everything explained on hover.
local _, GL = ...
local UI, W = GL.UI, GL.UI.W
local C = GL.COLORS

UI:AddTab("settings", "Settings", function(p)
  local S = function() return GL.db.settings end
  local widgets = {}
  local function add(w) widgets[#widgets + 1] = w return w end
  local function changed()
    if GL.Prices and GL.Prices.Reset then GL.Prices:Reset() end
    GL:Fire("SETTINGS")
  end

  local function column(x, titleText)
    local panel = W.Panel(p)
    panel:SetPoint("TOPLEFT", x, 0)
    panel:SetSize(254, 466)
    local t = W.Text(panel, "GameFontNormalLarge", titleText)
    t:SetPoint("TOPLEFT", 12, -10)
    panel.y = -38
    function panel:Check(key, label, tip)
      local cb = add(W.Check(self, label, tip, function() return S()[key] end,
        function(v) S()[key] = v changed() end))
      cb:SetPoint("TOPLEFT", 10, self.y)
      self.y = self.y - 26
      return cb
    end
    function panel:Slider(key, label, lo, hi, step, fmt, onSet)
      self.y = self.y - 14
      local s = add(W.Slider(self, label, lo, hi, step, function() return S()[key] end,
        function(v) S()[key] = v if onSet then onSet(v) end changed() end, fmt, 220))
      s:SetPoint("TOPLEFT", 16, self.y)
      self.y = self.y - 30
      return s
    end
    function panel:Cycle(key, label, options)
      local b = add(W.Cycle(self, label, 228, options, function() return S()[key] end,
        function(v) S()[key] = v changed() end))
      b:SetPoint("TOPLEFT", 12, self.y)
      self.y = self.y - 28
      return b
    end
    function panel:Gap(n) self.y = self.y - (n or 8) end
    function panel:Note(text)
      local fs = W.Text(self, "GameFontDisableSmall", text)
      fs:SetPoint("TOPLEFT", 14, self.y)
      fs:SetWidth(226)
      self.y = self.y - fs:GetStringHeight() - 8
    end
    return panel
  end

  -- Column 1: profit & prices -------------------------------------------------
  local c1 = column(0, "Profit & Prices")
  c1:Check("ownProfsOnly", "Use current character's professions",
    "On: profit is worked out only for recipes the character you're logged into knows.\nOff: includes every recipe from all your characters.")
  c1:Check("hideUnprofitable", "Hide crafts that lose money")
  c1:Slider("minSold", "Hide items selling fewer than", 0, 50, 1, function(v) return v .. " a day" end)
  -- Which auction house the prices come from. Built from whatever the sync app tracks.
  c1:Cycle("priceHouse", "Price from", function()
    local list = { { value = -1, text = "Automatic" }, { value = 0, text = "Cheapest of mine" } }
    for _, h in ipairs(GL.Prices:Houses()) do
      list[#list + 1] = { value = h.id, text = (h.name or "House"):gsub(" Auction House", "") }
    end
    return list
  end)
  c1:Cycle("buySource", "Buy price", {
    { value = "market", text = "Market" }, { value = "minbuyout", text = "Lowest listed" },
    { value = "historical", text = "14-day normal" } })
  c1:Cycle("sellSource", "Sell price", {
    { value = "market", text = "Market" }, { value = "historical", text = "14-day normal" },
    { value = "lower", text = "Lower of the two" } })
  c1:Slider("ahCut", "Auction house cut", 0, 15, 1, function(v) return v .. "%" end)
  c1:Gap()
  c1:Check("livePrices", "Use live prices from my AH searches",
    "Whenever you search the auction house, the lowest price you see beats the hourly data for a while.")
  c1:Slider("liveMaxAge", "Live prices count for", 5, 120, 5, function(v) return v .. " min" end)
  c1:Note("Market = average of the cheapest quarter of listings, refreshed every hour by the sync app.")
  c1:Note("Price from: 'Cheapest of mine' compares every house the sync app tracks and uses the\ncheapest. Pick a single house to price against that one only.")
  c1:Note("If several houses share a name, open the auction house in game, check one common\nitem, and pick the house whose price matches. That one is yours.")

  -- Column 2: level up planner ------------------------------------------------
  local c2 = column(264, "Level Up Planner")
  c2:Check("useAlts", "Count my alts' materials",
    "Subtract what your other characters have before telling you what to buy.")
  c2:Check("useBank", "Include banks", "Each character's bank is remembered the last time you opened it.")
  c2:Check("useMail", "Include mailboxes", "Remembered the last time you opened that character's mailbox.")
  c2:Check("ownedMatsFree", "Treat materials I own as free",
    "On: the planner prefers recipes using what you already have.\nOff: owned materials are valued at market price (they could be sold instead).")
  c2:Check("resaleCredit", "Subtract resale of skill-up crafts",
    "If what you craft while levelling sells on the AH, count part of its value back.")
  c2:Slider("resalePct", "Expect to resell at", 0, 100, 5, function(v) return v .. "% of market" end)
  c2:Gap()
  c2:Slider("goldPerHour", "My time is worth", 0, 500, 10, function(v) return v .. "g / hour" end)
  c2:Slider("fetchMinutes", "Trip to fetch a recipe", 1, 60, 1, function(v) return v .. " min" end)
  c2:Check("useFavor", "Plan with Merchant's Favor recipes",
    "Forever's new recipes mostly cost Merchant's Favor (from Waylaid Crates), not gold. Turn on if you have Favor to spend.")
  c2:Note("Used for \"buy it on the AH or go get it?\" A vendor recipe costs its price plus your travel time.")

  -- Column 3: tooltip, look, characters -----------------------------------------
  local c3 = column(528, "Tooltip & Look")
  c3:Check("tooltip", "Goblin Ledger lines in tooltips")
  c3:Check("tipMarket", "   Prices")
  c3:Check("tipSold", "   Sales per day")
  c3:Check("tipTimes", "   Cheapest / priciest time")
  c3:Check("tipOwned", "   What I own and where")
  c3:Check("clock24", "24-hour clock")
  c3:Check("minimap", "Minimap button")
  c3:Slider("scale", "Window size", 0.7, 1.3, 0.05, function(v) return math.floor(v * 100 + 0.5) .. "%" end,
    function(v) if GL.UI.frame then GL.UI.frame:SetScale(v) end end)

  c3:Gap(4)
  local charsTitle = W.Text(c3, "GameFontNormal", "Characters")
  charsTitle:SetPoint("TOPLEFT", 12, c3.y)
  c3.y = c3.y - 20
  local pick = { key = nil }
  local function charList()
    local list = {}
    for key in pairs(GL.db.chars) do
      if key ~= GL.charKey then list[#list + 1] = { value = key, text = GL:ShortName(key) } end
    end
    table.sort(list, function(a, b) return a.text < b.text end)
    return list
  end
  local charBtn = add(W.Cycle(c3, nil, 228, charList, function()
    if not pick.key or not GL.db.chars[pick.key] then
      local l = charList()
      pick.key = l[1] and l[1].value or nil
    end
    return pick.key or "No other characters yet"
  end, function(v) pick.key = v end))
  charBtn:SetPoint("TOPLEFT", 12, c3.y)
  c3.y = c3.y - 26
  local forget = W.Button(c3, "Forget this character", 228, 22, function()
    if pick.key and GL.db.chars[pick.key] then
      GL.db.chars[pick.key] = nil
      GL:Print("Forgot " .. pick.key .. ".")
      pick.key = nil
      charBtn.Refresh()
      GL:Fire("INVENTORY")
    end
  end)
  forget:SetPoint("TOPLEFT", 12, c3.y)
  c3.y = c3.y - 30
  c3:Note("Log into each character once and open its bags, bank, mailbox and profession windows so the addon knows what it has.")

  function p:Refresh()
    for _, w in ipairs(widgets) do if w.Refresh then w.Refresh() end end
  end
end)
