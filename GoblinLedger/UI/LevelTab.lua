-- Level Up tab: cheapest path to your goal, how far your gold gets you, a bulk
-- shopping list that subtracts what your alts already have, where every recipe is
-- (with travel time), and a goal watcher that stops you at the goal.
local _, GL = ...
local UI, W = GL.UI, GL.UI.W
local C = GL.COLORS

local STEP_COLS = {
  { title = "Craft", width = 188, icon = true },
  { title = "Skill", width = 70, justify = "CENTER" },
  { title = "Odds", width = 44, justify = "RIGHT" },
  { title = "Crafts", width = 44, justify = "RIGHT" },
  { title = "Cost", width = 56, justify = "RIGHT" },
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

local function pct(x) return x and string.format("%d%%", math.floor(x * 100 + 0.5)) or "-" end

UI:AddTab("level", "Level Up", function(p)
  local state = { char = nil, prof = nil, goal = nil, plan = nil, ahIndex = 0, wpIndex = 0 }

  local function ensure()
    state.char = state.char or GL.charKey
    if not GL.db.chars[state.char] then state.char = GL.charKey end
    local profs = profsOf(state.char)
    local ok = false
    for _, o in ipairs(profs) do if o.value == state.prof then ok = true end end
    if not ok then state.prof = profs[1] and profs[1].value or nil end
  end

  -- Top bar ------------------------------------------------------------------
  local charBtn = W.Cycle(p, "Character", 160, craftingChars, function() ensure() return state.char end,
    function(v) state.char, state.prof, state.goal = v, nil, nil p:Replan() end)
  charBtn:SetPoint("TOPLEFT", 0, 0)
  local profBtn = W.Cycle(p, "Profession", 180, function() ensure() return profsOf(state.char) end,
    function() ensure() return state.prof or "none" end,
    function(v) state.prof, state.goal = v, nil p:Replan() end)
  profBtn:SetPoint("LEFT", charBtn, "RIGHT", 6, 0)
  local skillText = W.Text(p, "GameFontNormal", "")
  skillText:SetPoint("LEFT", profBtn, "RIGHT", 10, 0)
  local goalLabel = W.Text(p, "GameFontNormalSmall", "Goal:")
  goalLabel:SetPoint("LEFT", skillText, "RIGHT", 14, 0)
  local goalBox = W.Edit(p, 40, nil)
  goalBox:SetNumeric(true)
  goalBox:SetMaxLetters(3)
  goalBox:SetPoint("LEFT", goalLabel, "RIGHT", 8, 0)
  goalBox:SetScript("OnEnterPressed", function(self)
    state.goal = tonumber(self:GetText()) self:ClearFocus() p:Replan()
  end)
  local planBtn = W.Button(p, "Plan it", 72, 22, function()
    state.goal = tonumber(goalBox:GetText()) p:Replan()
  end)
  planBtn:SetPoint("LEFT", goalBox, "RIGHT", 6, 0)

  -- Live status line: what's happening at your current skill right now.
  local live = W.Text(p, "GameFontHighlightSmall", "")
  live:SetPoint("TOPLEFT", 0, -28)
  live:SetWidth(784)

  -- Steps ----------------------------------------------------------------------
  local steps = W.List(p, 404, 9, 20, STEP_COLS, function(row, st)
    row.icon:SetTexture(st.r.output and GL.Compat.ItemIcon(st.r.output) or "Interface\\Icons\\Trade_Engraving")
    local hex = GL.Professions.COLOR_HEX[st.color] or ""
    row.cols[1]:SetText(hex .. st.r.name .. "|r" .. (st.known and "" or (C.yellow .. " [learn]|r")))
    row.cols[2]:SetText(st.from .. " - " .. st.to)
    row.cols[3]:SetText(hex .. pct(st.chance) .. "|r")
    row.cols[4]:SetText("x" .. st.crafts)
    row.cols[5]:SetText(GL:Money(st.cost, true))
  end, nil, function(row, st)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(st.r.name, 1, 0.82, 0)
    local y, g, gr, start = GL.Professions:Thresholds(st.r)
    GameTooltip:AddLine(string.format("|cffff8040Orange %d|r  |cffffff00Yellow %d|r  |cff40c040Green %d|r  |cff808080Grey %d|r",
      start, y, g, gr), 1, 1, 1)
    GameTooltip:AddLine(string.format("Skill-up odds: %s at %d, %s at %d", pct(GL.Professions:Chance(st.r, st.from)), st.from,
      pct(GL.Professions:Chance(st.r, st.to - 1)), st.to - 1), 1, 1, 1)
    for _, rg in ipairs(GL.Recipes:Reagents(st.r) or {}) do
      GameTooltip:AddLine(rg.count .. "x " .. rg.name, 0.8, 0.8, 0.8)
    end
    if not st.known then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine((GL.Sources:Verdict(st.r)), 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  steps:SetPoint("TOPLEFT", 0, -64)
  W.Headers(p, steps, STEP_COLS)

  -- Shopping ------------------------------------------------------------------
  local shop = W.List(p, 376, 9, 20, SHOP_COLS, function(row, n)
    if n.id then row.icon:SetTexture(GL.Compat.ItemIcon(n.id)) end
    row.cols[1]:SetText(n.name .. (n.vendor and (C.grey .. " (vendor)|r") or "") ..
      (n.make and (C.blue .. " (make " .. n.make.crafts .. ")|r") or ""))
    row.cols[2]:SetText(n.need)
    row.cols[3]:SetText(n.here > 0 and (C.green .. n.here .. "|r") or (C.grey .. "0|r"))
    row.cols[4]:SetText(n.alts > 0 and (C.blue .. n.alts .. "|r") or (C.grey .. "0|r"))
    row.cols[5]:SetText(n.make and (C.blue .. "make|r") or (n.buy > 0 and (C.yellow .. n.buy .. "|r") or (C.green .. "0|r")))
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
    if n.make then
      GameTooltip:AddLine(string.format("Cheaper to make: craft %s x%d from the materials in this list.", n.make.name, n.make.crafts), 0.6, 0.8, 1, true)
    end
    if n.forMaking then GameTooltip:AddLine("Used to make " .. n.forMaking .. ".", 0.7, 0.7, 0.7) end
    if n.vendor then GameTooltip:AddLine("Sold by trade supply vendors - cheaper than the AH.", 0.6, 0.8, 1, true) end
    if n.id then
      local rec = GL.Prices:Get(n.id)
      if rec and rec.cheapHour >= 0 then GameTooltip:AddLine("Cheapest around " .. GL:BucketText(rec.cheapHour), 0.4, 1, 0.4) end
    end
    GameTooltip:AddLine("Click to search the AH for it.", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  shop:SetPoint("TOPLEFT", steps, "TOPRIGHT", 4, 0)
  W.Headers(p, shop, SHOP_COLS)

  -- Bottom panel: gold forecast, recipes to get, buttons ----------------------------
  local info = W.Panel(p)
  info:SetPoint("TOPLEFT", steps, "BOTTOMLEFT", 0, -6)
  info:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
  local budget = W.Text(info, "GameFontNormal", "")
  budget:SetPoint("TOPLEFT", 10, -10)
  budget:SetWidth(560)
  budget:SetJustifyV("TOP")
  local infoText = W.Text(info, "GameFontHighlightSmall", "")
  infoText:SetPoint("TOPLEFT", budget, "BOTTOMLEFT", 0, -6)
  infoText:SetWidth(560)
  infoText:SetJustifyV("TOP")
  local totals = W.Text(info, "GameFontNormal", "", "RIGHT")
  totals:SetPoint("TOPRIGHT", -12, -10)
  totals:SetWidth(200)
  totals:SetJustifyV("TOP")

  local craftBtn = W.Button(info, "Craft this step", 150, 22, function() GL.Planner:CraftStep() end)
  craftBtn:SetPoint("BOTTOMRIGHT", -10, 10)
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
  nextBtn:SetPoint("BOTTOMRIGHT", craftBtn, "TOPRIGHT", 0, 4)
  local wpBtn = W.Button(info, "Waypoint next recipe", 150, 22, function()
    local plan = state.plan
    local targets = {}
    for _, l in ipairs(plan and plan.learn or {}) do
      local best = l.opts[1]
      if best and best.npc then targets[#targets + 1] = { l = l, o = best } end
    end
    if #targets == 0 then GL:Print("No recipe on this plan needs a trip.") return end
    state.wpIndex = state.wpIndex % #targets + 1
    local t = targets[state.wpIndex]
    GL:Print(string.format("%s (%d of %d): %s", t.l.r.name, state.wpIndex, #targets, t.o.text))
    GL.Travel:Waypoint(t.o.npc)
  end)
  wpBtn:SetPoint("BOTTOMRIGHT", nextBtn, "TOPRIGHT", 0, 4)

  function p:Live()
    local a = GL.Planner.watch[state.prof or ""]
    local c = GL.db.chars[state.char]
    local pr = c and state.prof and c.profs[state.prof]
    if not pr or not state.plan or state.plan.error then live:SetText("") return end
    local rank = pr.rank or 0
    local goal = state.plan.to
    if rank >= goal then
      live:SetText(C.green .. "Goal reached (" .. rank .. "). Stop crafting.|r")
      return
    end
    local st
    for _, s in ipairs(state.plan.steps) do if rank >= s.from and rank < s.to then st = s end end
    if not st then live:SetText("") return end
    local color = GL.Professions:ColorAt(st.r, rank)
    local hex = GL.Professions.COLOR_HEX[color] or ""
    live:SetText(string.format("Now at %d: craft %s%s|r - %s%s|r (%s skill-up chance per craft). Stop at %d, goal %d.%s",
      rank, hex, st.r.name, hex, color == "optimal" and "orange" or color == "medium" and "yellow" or color == "easy" and "green" or "grey",
      pct(GL.Professions:Chance(st.r, rank)), st.to, goal,
      (a and a.plan.char == GL.charKey and a.prof == state.prof) and (C.grey .. "  Watching - you'll be told to stop.|r") or ""))
  end

  function p:Replan()
    ensure()
    state.ahIndex, state.wpIndex = 0, 0
    local c = GL.db.chars[state.char]
    local pr = c and state.prof and c.profs[state.prof]
    if not pr then
      skillText:SetText(C.grey .. "No crafting profession found|r")
      steps:SetItems({}) shop:SetItems({})
      budget:SetText("")
      infoText:SetText("Log into a character with a crafting profession.")
      totals:SetText("") live:SetText("")
      return
    end
    skillText:SetText(string.format("Skill %s%d|r / %d", C.white, pr.rank or 0, pr.max or 0))
    local goal = state.goal or pr.max or 300
    goalBox:SetText(tostring(goal))
    local plan = GL.Planner:Plan(state.char, state.prof, goal)
    state.plan = plan
    if plan.error then
      steps:SetItems({}) shop:SetItems({})
      budget:SetText("") infoText:SetText(plan.error) totals:SetText("") live:SetText("")
      return
    end
    GL.Planner:SetActive(plan)
    steps:SetItems(plan.steps)
    shop:SetItems(plan.shopping)

    -- Gold forecast
    local mine, all = GL.Planner:Gold(state.char)
    local function range(gold)
      local lo, hi = GL.Planner:Reach(plan, gold)
      if lo >= plan.reached and hi >= plan.reached then return C.green .. "all the way to " .. plan.reached .. "|r" end
      if lo == hi then return C.yellow .. "about " .. lo .. "|r" end
      return C.yellow .. lo .. "-" .. hi .. "|r"
    end
    budget:SetText(string.format("%s's gold (%s) gets you to %s.   All characters (%s): %s.",
      GL:ShortName(state.char), GL:Money(mine, true), range(mine), GL:Money(all, true), range(all)))

    local lines = {}
    for i, l in ipairs(plan.learn) do
      if i > 4 then lines[#lines + 1] = C.grey .. "...and " .. (#plan.learn - 4) .. " more (hover the steps)|r" break end
      lines[#lines + 1] = string.format("%s%s|r at %d: %s", C.yellow, l.r.name, l.at, l.verdict)
      if l.opts[2] and l.opts[2].cost < math.huge then lines[#lines + 1] = "     " .. C.grey .. "or " .. l.opts[2].text .. "|r" end
    end
    if #lines == 0 then lines[1] = C.green .. "Nothing to learn - you already know every recipe on this path.|r" end
    if plan.stuck then
      lines[#lines + 1] = string.format("%sStops at %d:|r no affordable recipe gives skill there - check the trainer or AH.", C.red, plan.stuck)
    end
    infoText:SetText(table.concat(lines, "\n"))
    local s = GL.db.settings
    totals:SetText(string.format("%d -> %d\nYou'd spend\n%s\n%s", plan.from, plan.reached, GL:Money(plan.total),
      C.grey .. "after what you own" .. (s.resaleCredit and "\nplan favours crafts that resell" or "") .. "|r"))
    self:Live()
  end

  GL:Listen("SKILLUP", function() if p:IsShown() then p:Replan() end end)

  function p:Refresh()
    charBtn.Refresh()
    profBtn.Refresh()
    self:Replan()
  end
end)
