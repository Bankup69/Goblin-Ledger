-- Profit tab: every craft you can make, ranked by real profit after the AH cut.
local _, GL = ...
local UI, W = GL.UI, GL.UI.W
local C = GL.COLORS

local COLUMNS = {
  { title = "Recipe", width = 250, icon = true, sort = "name" },
  { title = "Mats cost", width = 92, justify = "RIGHT", sort = "cost" },
  { title = "Sells for", width = 92, justify = "RIGHT", sort = "value" },
  { title = "Profit", width = 92, justify = "RIGHT", sort = "profit" },
  { title = "Margin", width = 60, justify = "RIGHT", sort = "margin" },
  { title = "Sold/day", width = 64, justify = "RIGHT", sort = "sold" },
  { title = "Best time to sell", width = 114, justify = "RIGHT" },
}

UI:AddTab("profit", "Profit", function(p)
  local state = { prof = nil, search = "", sort = "profit" }

  local profBtn = W.Cycle(p, "Profession", 190, function()
    local list = { { value = "ALL", text = "All" } }
    for _, prof in ipairs(GL.Profit:Professions()) do list[#list + 1] = { value = prof, text = prof } end
    return list
  end, function() return state.prof or "ALL" end, function(v)
    state.prof = v ~= "ALL" and v or nil
    p:Refresh()
  end)
  profBtn:SetPoint("TOPLEFT", 0, 0)

  local search = W.Edit(p, 160, function(t) state.search = t p:Refresh() end, "Search recipes...")
  search:SetPoint("LEFT", profBtn, "RIGHT", 14, 0)

  local own = W.Check(p, "Only my current character's professions",
    "On: profit list shows recipes the character you're logged into knows.\nOff: shows recipes from every character you've opened a profession window on.",
    function() return GL.db.settings.ownProfsOnly end,
    function(v) GL.db.settings.ownProfsOnly = v p:Refresh() end)
  own:SetPoint("LEFT", search, "RIGHT", 12, 0)

  local list
  local detail = W.Panel(p)

  list = W.List(p, 784, 12, 20, COLUMNS, function(row, it)
    row.icon:SetTexture(GL.Compat.ItemIcon(it.output))
    local alt = ""
    if not GL.db.settings.ownProfsOnly and it.crafters and it.crafters[1] ~= GL.charKey then
      alt = C.grey .. " (" .. GL:ShortName(it.crafters[1]) .. ")|r"
    end
    row.cols[1]:SetText(it.name .. alt)
    row.cols[2]:SetText(it.cost and GL:Money(it.cost) or (C.red .. "no price|r"))
    row.cols[3]:SetText(it.value and GL:Money(it.value) or (C.grey .. "not on AH|r"))
    if it.profit then
      row.cols[4]:SetText((it.profit >= 0 and C.green or C.red) .. "|r" .. GL:Money(it.profit))
    else
      row.cols[4]:SetText(C.grey .. "--|r")
    end
    row.cols[5]:SetText(it.margin and string.format("%s%d%%|r", it.margin >= 0 and C.green or C.red, it.margin) or "")
    row.cols[6]:SetText(it.sold > 0 and tostring(it.sold) or (C.grey .. "0|r"))
    row.cols[7]:SetText(GL:BucketText(it.sellTime))
  end, function(it) p:ShowDetail(it) end, function(row, it)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if it.output then GameTooltip:SetHyperlink("item:" .. it.output) end
    GameTooltip:Show()
  end)
  list:SetPoint("TOPLEFT", 0, -50)
  W.Headers(p, list, COLUMNS, function(key)
    state.sort = key
    p:Refresh()
  end)

  -- Detail panel: reagents, where you already have them, sell timing.
  detail:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -6)
  detail:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
  local dTitle = W.Text(detail, "GameFontNormal", "Click a recipe to see its materials, where you have them, and when it sells best.")
  dTitle:SetPoint("TOPLEFT", 10, -10)
  local dLines = W.Text(detail, "GameFontHighlightSmall", "")
  dLines:SetPoint("TOPLEFT", dTitle, "BOTTOMLEFT", 0, -6)
  dLines:SetWidth(520)
  dLines:SetJustifyV("TOP")
  local dRight = W.Text(detail, "GameFontHighlightSmall", "")
  dRight:SetPoint("TOPLEFT", detail, "TOPLEFT", 545, -32)
  dRight:SetWidth(225)
  dRight:SetJustifyV("TOP")
  local heatBtn = W.Button(detail, "Heatmap", 110, 22, function()
    if p.current then UI:OpenMarket(p.current.output) end
  end)
  heatBtn:SetPoint("BOTTOMRIGHT", -10, 10)
  local ahBtn = W.Button(detail, "Search AH", 110, 22, function()
    if p.current and not GL.Compat.AHSearch(GL.Prices:Name(p.current.output)) then
      GL:Print("Open the auction house first.")
    end
  end)
  ahBtn:SetPoint("RIGHT", heatBtn, "LEFT", -6, 0)
  heatBtn:Hide()
  ahBtn:Hide()

  function p:ShowDetail(it)
    self.current = it
    local r = it.recipe
    dTitle:SetText(r.name .. C.grey .. "  -  " .. r.prof .. (r.made and r.made > 1 and ("  (makes " .. r.made .. ")") or "") .. "|r")
    local lines = {}
    for _, rg in ipairs(GL.Recipes:Reagents(r) or {}) do
      local id = rg.id or GL.Prices:IdByName(rg.name)
      local unit = id and GL.Prices:Buy(id)
      local own = ""
      if id then
        local total, where = GL.Inventory:Where(id)
        if total > 0 then own = C.green .. "  have " .. GL.Inventory:WhereText(where, 3) .. "|r" end
      end
      lines[#lines + 1] = string.format("%dx %s  %s%s", rg.count, rg.name,
        unit and GL:Money(unit * rg.count) or (C.red .. "no price|r"), own)
    end
    dLines:SetText(table.concat(lines, "\n"))
    local rec = GL.Prices:Get(it.output)
    local right = {}
    if rec then
      right[#right + 1] = "Listed now: " .. rec.qty
      right[#right + 1] = "Sells: ~" .. rec.soldPerDay .. " a day"
      right[#right + 1] = "Sell around: " .. GL:BucketText(rec.priceyHour)
      right[#right + 1] = "Buy mats around: " .. GL:BucketText(rec.cheapHour)
      right[#right + 1] = string.format("Daily swing: %d%%", rec.swing)
    else
      right[#right + 1] = C.grey .. "Not seen on the AH yet.|r"
    end
    local who = {}
    for _, k in ipairs(it.crafters or {}) do who[#who + 1] = GL:ShortName(k) end
    right[#right + 1] = "Crafters: " .. table.concat(who, ", ")
    dRight:SetText(table.concat(right, "\n"))
    heatBtn:Show()
    ahBtn:Show()
  end

  function p:Refresh()
    own.Refresh()
    profBtn.Refresh()
    local rows = GL.Profit:Rows({ prof = state.prof, search = state.search, sort = state.sort })
    list:SetItems(rows)
    if #rows == 0 then
      dTitle:SetText(C.yellow .. "Nothing to show yet.|r")
      dLines:SetText("Open each profession window once on each character so the addon can read your recipes.\n" ..
        "Prices come from the Goblin Ledger Sync app. Untick \"Only my current character\" to include alts.")
      dRight:SetText("")
    end
  end
end)
