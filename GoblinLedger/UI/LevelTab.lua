-- Level Up tab: cheapest path to a target skill, a bulk shopping list that
-- subtracts what's on your alts/bank/mail, and where to get each recipe.
local _, GL = ...
local UI, W = GL.UI, GL.UI.W
local C = GL.COLORS

local STEP_COLS = {
  { title = "Craft", width = 196, icon = true },
  { title = "Skill", width = 74, justify = "CENTER" },
  { title = "Crafts", width = 50, justify = "RIGHT" },
  { title = "Cost", width = 70, justify = "RIGHT" },
}
local SHOP_COLS = {
  { title = "Buy in bulk", width = 150, icon = true },
  { title = "Need", width = 40, justify = "RIGHT" },
  { title = "Here", width = 40, justify = "RIGHT" },
  { title = "Alts", width = 40, justify = "RIGHT" },
  { title = "Buy", width = 40, justify = "RIGHT" },
  { title = "Cost", width = 64, justify = "RIGHT" },
}

local function craftingChars()
  local list = {}
  for key, c in pairs(GL.db.chars) do
    for prof in pairs(c.profs or {}) do
      if GL.CRAFTING[prof] then list[#list + 1] = { value = key, text = GL:ShortName(key) } break end
    end
  end
  table.sort(list, function(a, b) return a.text < b.text end)
  return list
end

local function profsOf(key)
  local list = {}
  local c = GL.db.chars[key]
  for prof in pairs((c and c.profs) or {}) do
    if GL.CRAFTING[prof] then list[#list + 1] = { value = prof, text = prof } end
  end
  table.sort(list, function(a, b) return a.text < b.text end)
  return list
end

UI:AddTab("level", "Level Up", function(p)
  local state = { char = nil, prof = nil, target = nil, plan = nil, ahIndex = 0 }

  local function ensure()
    state.char = state.char or GL.charKey
    if not GL.db.chars[state.char] then state.char = GL.charKey end
    local profs = profsOf(state.char)
    local ok = false
    for _, o in ipairs(profs) do if o.value == state.prof then ok = true end end
    if not ok then state.prof = profs[1] and profs[1].value or nil end
  end

  local charBtn = W.Cycle(p, "Character", 170, craftingChars, function()
    ensure() return state.char end, function(v)
    state.char, state.prof, state.target = v, nil, nil
    p:Replan()
  end)
  charBtn:SetPoint("TOPLEFT", 0, 0)

  local profBtn = W.Cycle(p, "Profession", 190, function() ensure() return profsOf(state.char) end,
    function() ensure() return state.prof or "none" end, function(v)
      state.prof, state.target = v, nil
      p:Replan()
    end)
  profBtn:SetPoint("LEFT", charBtn, "RIGHT", 8, 0)

  local skillText = W.Text(p, "GameFontNormal", "")
  skillText:SetPoint("LEFT", profBtn, "RIGHT", 12, 0)

  local targetLabel = W.Text(p, "GameFontNormalSmall", "Target skill:")
  targetLabel:SetPoint("LEFT", skillText, "RIGHT", 18, 0)
  local target = W.Edit(p, 44, nil)
  target:SetNumeric(true)
  target:SetMaxLetters(3)
  target:SetPoint("LEFT", targetLabel, "RIGHT", 8, 0)
  target:SetScript("OnEnterPressed", function(self)
    state.target = tonumber(self:GetText())
    self:ClearFocus()
    p:Replan()
  end)
  local planBtn = W.Button(p, "Plan it", 80, 22, function()
    state.target = tonumber(target:GetText())
    p:Replan()
  end)
  planBtn:SetPoint("LEFT", target, "RIGHT", 6, 0)

  local steps = W.List(p, 404, 10, 20, STEP_COLS, function(row, st)
    row.icon:SetTexture(st.r.output and GL.Compat.ItemIcon(st.r.output) or "Interface\\Icons\\INV_Misc_Note_01")
    local hex = GL.Professions.COLOR_HEX[st.color] or ""
    local tag = st.known and "" or (C.yellow .. " [learn]|r")
    row.cols[1]:SetText(hex .. st.r.name .. "|r" .. tag)
    row.cols[2]:SetText(st.from .. " - " .. st.to)
    row.cols[3]:SetText("x" .. st.crafts)
    row.cols[4]:SetText(GL:Money(st.cost, true))
  end, nil, function(row, st)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(st.r.name, 1, 0.82, 0)
    local y, g, gr, _, exact = GL.Professions:Thresholds(st.r)
    GameTooltip:AddLine(string.format("Yellow %d  Green %d  Grey %d%s", y, g, gr,
      exact and "" or "  (estimated until you've seen it change colour)"), 1, 1, 1, true)
    for _, rg in ipairs(st.r.reagents or {}) do
      GameTooltip:AddLine(rg.count .. "x " .. rg.name, 0.8, 0.8, 0.8)
    end
    if not st.known then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine((GL.Sources:Verdict(st.r)), 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  steps:SetPoint("TOPLEFT", 0, -50)
  W.Headers(p, steps, STEP_COLS)

  local shop = W.List(p, 376, 10, 20, SHOP_COLS, function(row, n)
    if n.id then row.icon:SetTexture(GL.Compat.ItemIcon(n.id)) end
    row.cols[1]:SetText(n.name .. (n.vendor and (C.grey .. " (vendor)|r") or ""))
    row.cols[2]:SetText(n.need)
    row.cols[3]:SetText(n.here > 0 and (C.green .. n.here .. "|r") or (C.grey .. "0|r"))
    row.cols[4]:SetText(n.alts > 0 and (C.blue .. n.alts .. "|r") or (C.grey .. "0|r"))
    row.cols[5]:SetText(n.buy > 0 and (C.yellow .. n.buy .. "|r") or (C.green .. "0|r"))
    row.cols[6]:SetText(n.total and GL:Money(n.total, true) or (C.red .. "?|r"))
  end, function(n)
    if not GL.Compat.AHSearch(n.name) then GL:Print("Open the auction house to search for " .. n.name .. ".") end
  end, function(row, n)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(n.name, 1, 0.82, 0)
    GameTooltip:AddLine("Need " .. n.need .. ", buy " .. n.buy .. (n.unit and (" at " .. GL:Money(n.unit) .. " each") or ""), 1, 1, 1)
    if n.where and #n.where > 0 then
      GameTooltip:AddLine("Already have:", 0.4, 1, 0.4)
      for _, e in ipairs(n.where) do
        GameTooltip:AddLine(string.format("  %d  %s - %s", e.count, e.mine and "this character" or GL:ShortName(e.char), e.where), 1, 1, 1)
      end
      if n.alts > 0 then GameTooltip:AddLine("Mail it over from your alts before buying.", 0.6, 0.8, 1, true) end
    end
    if n.id then
      local rec = GL.Prices:Get(n.id)
      if rec and rec.cheapHour >= 0 then
        GameTooltip:AddLine("Cheapest around " .. GL:BucketText(rec.cheapHour), 0.4, 1, 0.4)
      end
    end
    GameTooltip:AddLine("Click to search the AH for it.", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  shop:SetPoint("TOPLEFT", steps, "TOPRIGHT", 4, 0)
  W.Headers(p, shop, SHOP_COLS)

  -- Learn panel + totals.
  local info = W.Panel(p)
  info:SetPoint("TOPLEFT", steps, "BOTTOMLEFT", 0, -6)
  info:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
  local infoTitle = W.Text(info, "GameFontNormal", "Recipes to pick up")
  infoTitle:SetPoint("TOPLEFT", 10, -10)
  local infoText = W.Text(info, "GameFontHighlightSmall", "")
  infoText:SetPoint("TOPLEFT", infoTitle, "BOTTOMLEFT", 0, -6)
  infoText:SetWidth(560)
  infoText:SetJustifyV("TOP")
  local totals = W.Text(info, "GameFontNormal", "", "RIGHT")
  totals:SetPoint("TOPRIGHT", -12, -10)
  totals:SetWidth(200)
  totals:SetJustifyV("TOP")

  local nextBtn = W.Button(info, "Search next on AH", 150, 22, function()
    local plan = state.plan
    if not plan or not plan.shopping then return end
    local buys = {}
    for _, n in ipairs(plan.shopping) do if n.buy > 0 and not n.vendor then buys[#buys + 1] = n end end
    if #buys == 0 then GL:Print("Nothing left to buy on the AH.") return end
    state.ahIndex = state.ahIndex % #buys + 1
    local n = buys[state.ahIndex]
    if GL.Compat.AHSearch(n.name) then
      GL:Print(string.format("Searching %s (%d of %d) - buy %d.", n.name, state.ahIndex, #buys, n.buy))
    else
      GL:Print("Open the auction house first.")
    end
  end)
  nextBtn:SetPoint("BOTTOMRIGHT", -10, 10)

  function p:Replan()
    ensure()
    state.ahIndex = 0
    local c = GL.db.chars[state.char]
    local pr = c and state.prof and c.profs[state.prof]
    if not pr then
      skillText:SetText(C.grey .. "No crafting profession found|r")
      steps:SetItems({}) shop:SetItems({})
      infoText:SetText("Log into a character with a crafting profession and open its profession window once.")
      totals:SetText("")
      return
    end
    skillText:SetText(string.format("Skill %s%d|r / %d", C.white, pr.rank or 0, pr.max or 0))
    local tgt = state.target or pr.max or 300
    target:SetText(tostring(tgt))
    local plan = GL.Planner:Plan(state.char, state.prof, tgt)
    state.plan = plan
    if plan.error then
      steps:SetItems({}) shop:SetItems({})
      infoText:SetText(plan.error)
      totals:SetText("")
      return
    end
    steps:SetItems(plan.steps)
    shop:SetItems(plan.shopping)
    local lines = {}
    for i, l in ipairs(plan.learn) do
      if i > 5 then lines[#lines + 1] = C.grey .. "...and " .. (#plan.learn - 5) .. " more (hover the steps)|r" break end
      lines[#lines + 1] = string.format("%s%s|r at %d: %s", C.yellow, l.r.name, l.at, l.verdict)
      for j, o in ipairs(l.opts) do
        if j > 2 then break end
        lines[#lines + 1] = "     " .. C.grey .. o.text .. "|r"
      end
    end
    if #lines == 0 then lines[1] = C.green .. "Nothing to learn - you already know every recipe on this path.|r" end
    if plan.stuck then
      lines[#lines + 1] = string.format("%sStops at %d:|r no recorded recipe gives skill there. Visit your trainer " ..
        "(the addon reads it) or check recipe vendors.", C.red, plan.stuck)
    end
    infoText:SetText(table.concat(lines, "\n"))
    local s = GL.db.settings
    totals:SetText(string.format("%d -> %d\nEstimated cost\n%s\n%s", plan.from, plan.reached,
      GL:Money(plan.total),
      C.grey .. (s.ownedMatsFree and "owned mats counted free" or "owned mats at market value") ..
      (s.resaleCredit and "\nminus resale of crafts" or "") .. "|r"))
  end

  function p:Refresh()
    charBtn.Refresh()
    profBtn.Refresh()
    self:Replan()
  end
end)
