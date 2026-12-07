-- Planner: cheapest path from your current skill to a goal, a shopping list that knows
-- what's on your alts/bank/mail, how far your gold gets you, and a goal watcher that
-- stops you crafting past the point you need.
local _, GL = ...
local Planner = {}
GL.Planner = Planner
local P, R -- set on first use

local function ownedStock()
  local stock = {}
  local s = GL.db.settings
  for key, c in pairs(GL.db.chars) do
    if key == GL.charKey or s.useAlts then
      for _, where in ipairs({ "bags", "bank", "mail" }) do
        if where == "bags" or (where == "bank" and s.useBank) or (where == "mail" and s.useMail) then
          for id, n in pairs(c[where] or {}) do stock[id] = (stock[id] or 0) + n end
        end
      end
    end
  end
  return stock
end

local function copy(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end

local function rid(rg) return rg.id or GL.Prices:IdByName(rg.name) end

-- Intermediates (bolts, bars, leather...): if the character knows a recipe that makes a
-- material cheaper than the AH sells it, price it at the make-it-yourself cost.
local makeMap, unitCache = {}, {}
local function rawCost(r)
  local total = 0
  for _, rg in ipairs(R:Reagents(r) or {}) do
    local u = rid(rg) and GL.Prices:Buy(rid(rg))
    if not u then return nil end
    total = total + u * rg.count
  end
  return total / (r.made or 1)
end

local function buildMakeMap(charKey)
  wipe(makeMap) wipe(unitCache)
  local c = GL.db.chars[charKey] or {}
  for prof, list in pairs(c.known or {}) do
    for key in pairs(list) do
      local r = R:Get(key)
      if r and r.output then
        local cost = rawCost(r)
        if cost and (not makeMap[r.output] or cost < makeMap[r.output].cost) then
          makeMap[r.output] = { r = r, cost = cost }
        end
      end
    end
  end
end

local function unitCost(id)
  if not id then return nil end
  local hit = unitCache[id]
  if hit ~= nil then return hit or nil, makeMap[id] and makeMap[id].use end
  local buy = GL.Prices:Buy(id)
  local m = makeMap[id]
  local v = buy
  if m then
    m.use = (not buy) or m.cost < buy * 0.97
    if m.use then v = m.cost end
  end
  unitCache[id] = v or false
  return v, m and m.use
end

-- Cost of one craft. With a stock table, owned materials are free and get used up.
local function craftCost(r, stock, noCredit)
  local total, gross = 0, 0
  for _, rg in ipairs(R:Reagents(r)) do
    local id = rid(rg)
    local unit = unitCost(id)
    local need = rg.count
    if stock and id and (stock[id] or 0) > 0 then
      local use = math.min(stock[id], need)
      stock[id] = stock[id] - use
      need = need - use
    end
    if need > 0 then
      if not unit then return nil end
      total = total + unit * need
    end
    if unit then gross = gross + unit * rg.count end
  end
  local s = GL.db.settings
  if not noCredit and s.resaleCredit and r.output then
    local rec = GL.Prices:Get(r.output)
    local sell = GL.Prices:Sell(r.output)
    if rec and sell and rec.soldPerDay > 0 then
      total = total - sell * (r.made or 1) * s.resalePct / 100
    end
  end
  -- A craft that resells for profit still isn't free: you can only sell so many,
  -- so every attempt costs at least 10% of its materials. Keeps low-odds grinds honest.
  if not noCredit then total = math.max(total, gross * 0.1) end
  return total
end

function Planner:Candidates(charKey, prof)
  P, R = GL.Professions, GL.Recipes
  local c = GL.db.chars[charKey] or {}
  local known = (c.known or {})[prof] or {}
  local list = {}
  for _, r in ipairs(R:ForProf(prof)) do
    local reagents = R:Reagents(r)
    if reagents and #reagents > 0 then
      if known[r.key] or r.auto then
        list[#list + 1] = { key = r.key, r = r, known = true, learn = 0 }
      else
        local opts = GL.Sources:Options(r)
        local best = opts[1]
        if best and best.cost and best.cost < math.huge then
          list[#list + 1] = { key = r.key, r = r, known = false, learn = best.cost, learnPrice = best.price or 0, how = best }
        end
      end
    end
  end
  return list
end

local function run(cands, from, to, stock, banned)
  local picks = {}
  for rank = from, to - 1 do
    local best, bestScore, bestCh
    for _, cd in ipairs(cands) do
      if not banned[cd.key] then
        local ch = P:Chance(cd.r, rank)
        if ch and ch > 0 then
          local cost = craftCost(cd.r, stock and copy(stock) or nil)
          if cost then
            local score = cost / ch
            if not bestScore or score < bestScore then best, bestScore, bestCh = cd, score, ch end
          end
        end
      end
    end
    if not best then return picks, rank end
    if stock then
      local crafts = 1 / bestCh
      for _, rg in ipairs(R:Reagents(best.r)) do
        local id = rid(rg)
        if id and stock[id] then stock[id] = math.max(0, stock[id] - rg.count * crafts) end
      end
    end
    picks[rank] = { cd = best, score = bestScore, chance = bestCh }
  end
  return picks, nil
end

function Planner:Plan(charKey, prof, target)
  P, R = GL.Professions, GL.Recipes
  local s = GL.db.settings
  local c = GL.db.chars[charKey] or {}
  local pr = (c.profs or {})[prof]
  if not pr then return { error = "That character doesn't have " .. prof .. "." } end
  local from = pr.rank or 1
  local to = math.min(target or pr.max or 300, 375)
  if to <= from then return { error = "Already at " .. from .. ". Raise the goal or train the next rank." } end

  buildMakeMap(charKey)
  local cands = self:Candidates(charKey, prof)
  if #cands == 0 then return { error = "No recipes found for " .. prof .. "." } end

  -- Rank training (Journeyman, Expert, Artisan) needed to get past the current cap.
  local RANK_NAME = { [150] = "Journeyman", [225] = "Expert", [300] = "Artisan", [375] = "Master" }
  local rankUps = {}
  local cap = pr.max or 75
  for _, rk in ipairs(R:Ranks(prof)) do
    local rcap, fee, rreq, lvl, trainers = rk[1], rk[2], rk[3], rk[4], rk[5]
    if rcap > cap and cap < to then
      local at = math.max(from, math.min(rreq, cap))
      local npc, minutes, how = GL.Travel:Nearest(trainers)
      local where = npc and (npc.name .. " - " .. GL.Travel:WhereText(npc) .. (minutes and string.format(", ~%d min (%s)", minutes, how) or "")) or "any " .. prof .. " trainer"
      local level = UnitLevel("player") or 0
      local warn = (lvl and lvl > 0 and charKey == GL.charKey and level < lvl) and string.format(" |cffff4040(needs level %d)|r", lvl) or ""
      rankUps[at] = { name = (RANK_NAME[rcap] or "Next rank") .. " " .. prof, fee = fee, cap = rcap,
        text = string.format("Train %s %s (cap %d) at skill %d: %s%s", RANK_NAME[rcap] or "next rank", GL:Money(fee), rcap, rreq, where, warn),
        npc = npc }
      cap = rcap
    end
  end
  local stockBase = s.ownedMatsFree and ownedStock() or nil

  -- Pick recipes: try everything learnable, then drop any whose savings over the
  -- best already-known recipe don't pay back the cost (and trip) to learn it.
  local knownOnly = {}
  for _, cd in ipairs(cands) do if cd.known then knownOnly[#knownOnly + 1] = cd end end
  local baseline = run(knownOnly, from, to, stockBase and copy(stockBase), {})
  local banned, picks, stuck = {}, nil, nil
  for _ = 1, 5 do
    picks, stuck = run(cands, from, to, stockBase and copy(stockBase), banned)
    local savings, learnCost = {}, {}
    for rank, p in pairs(picks) do
      if not p.cd.known then
        local alt = baseline[rank]
        savings[p.cd.key] = (savings[p.cd.key] or 0) + (alt and (alt.score - p.score) or math.huge)
        learnCost[p.cd.key] = p.cd.learn
      end
    end
    local changed = false
    for key, saved in pairs(savings) do
      if saved < learnCost[key] then banned[key] = true changed = true end
    end
    if not changed then break end
  end

  -- Steps, plus the per-point out-of-pocket cost for the gold forecast.
  local steps, learn, need = {}, {}, {}
  local last
  local pocket = ownedStock()
  local cumMean, cumVar = { [0] = 0 }, { [0] = 0 }
  local k = 0
  for rank = from, to - 1 do
    local p = picks[rank]
    if not p then break end
    k = k + 1
    local learnNow = 0
    if rankUps[rank] then
      local ru = rankUps[rank]
      learnNow = learnNow + ru.fee
      learn["rank" .. ru.cap] = { r = { name = ru.name }, verdict = GL.COLORS.green .. "Train it|r - " .. ru.text,
        opts = { { kind = "trainer", cost = ru.fee, price = ru.fee, text = ru.text, npc = ru.npc } },
        cost = ru.fee, price = ru.fee, at = rank, isRank = true }
    end
    if last and last.key == p.cd.key then
      last.to = rank + 1
      last.crafts = last.crafts + 1 / p.chance
      last.cost = last.cost + p.score
    else
      last = { key = p.cd.key, r = p.cd.r, from = rank, to = rank + 1, crafts = 1 / p.chance,
        cost = p.score, known = p.cd.known, chance = p.chance }
      steps[#steps + 1] = last
      if not p.cd.known and not learn[p.cd.key] then
        local verdict, opts = GL.Sources:Verdict(p.cd.r)
        learn[p.cd.key] = { r = p.cd.r, verdict = verdict, opts = opts, cost = p.cd.learn, price = p.cd.learnPrice, at = rank }
        learnNow = p.cd.learnPrice or 0
      end
    end
    -- out of pocket: only materials you'd actually have to buy
    local perCraft = craftCost(p.cd.r, pocket, true) or 0
    local q = p.chance
    cumMean[k] = cumMean[k - 1] + perCraft / q + learnNow
    cumVar[k] = cumVar[k - 1] + perCraft * perCraft * (1 - q) / (q * q)
  end

  local total = 0
  for _, st in ipairs(steps) do
    st.crafts = math.ceil(st.crafts - 0.05)
    st.color = P:ColorAt(st.r, st.from)
    for _, rg in ipairs(R:Reagents(st.r)) do
      local id = rid(rg)
      local key = id or rg.name
      need[key] = need[key] or { id = id, name = rg.name, need = 0 }
      need[key].need = need[key].need + rg.count * st.crafts
    end
  end

  -- Make intermediates yourself when that's cheaper: turn "buy 300 bolts" into "buy wool".
  local function have(id)
    local here, alts = 0, 0
    local _, list = GL.Inventory:Where(id)
    for _, e in ipairs(list) do if e.mine then here = here + e.count else alts = alts + e.count end end
    return here + (s.useAlts and alts or 0)
  end
  for key, n in pairs(need) do
    local _, make = unitCost(n.id)
    if n.id and make then
      local m = makeMap[n.id]
      local short = math.max(0, n.need - have(n.id))
      local crafts = math.ceil(short / (m.r.made or 1))
      if crafts > 0 then
        n.make = { name = m.r.name, crafts = crafts }
        for _, rg in ipairs(R:Reagents(m.r)) do
          local id = rid(rg)
          local k2 = id or rg.name
          need[k2] = need[k2] or { id = id, name = rg.name, need = 0 }
          need[k2].need = need[k2].need + rg.count * crafts
          need[k2].forMaking = m.r.name
        end
      end
    end
  end

  local shopping = {}
  for _, n in pairs(need) do
    local here, alts, whereList = 0, 0, {}
    if n.id then
      local _, list = GL.Inventory:Where(n.id)
      for _, e in ipairs(list) do
        if e.mine then here = here + e.count else alts = alts + e.count end
      end
      whereList = list
    end
    local have = here + (s.useAlts and alts or 0)
    n.here, n.alts, n.where = here, alts, whereList
    n.buy = math.max(0, n.need - have)
    n.unit = n.id and GL.Prices:Buy(n.id)
    if n.make then n.buy, n.unit = 0, 0 end -- you'll craft these from the raw mats listed
    n.total = n.unit and n.unit * n.buy or nil
    local vb = n.id and GL.Prices:VendorBuy(n.id)
    n.vendor = vb and n.unit == vb
    total = total + (n.total or 0)
    shopping[#shopping + 1] = n
  end
  table.sort(shopping, function(a, b) return (a.total or 0) > (b.total or 0) end)

  local learnList = {}
  for _, l in pairs(learn) do
    learnList[#learnList + 1] = l
    total = total + (l.price or 0)
  end
  table.sort(learnList, function(a, b) return a.at < b.at end)

  return {
    prof = prof, char = charKey, from = from, to = to, reached = stuck or to, stuck = stuck,
    steps = steps, shopping = shopping, learn = learnList, total = total,
    cumMean = cumMean, cumVar = cumVar, points = k,
  }
end

-- How far a pile of gold gets you: returns (low, high) skill. Crafting is luck, so
-- low = a bit unlucky (one standard deviation), high = a bit lucky.
function Planner:Reach(plan, gold)
  if not plan or not plan.cumMean then return nil end
  local lo, hi = 0, 0
  for k = 1, plan.points do
    local m, sd = plan.cumMean[k], math.sqrt(plan.cumVar[k])
    if m + sd <= gold then lo = k end
    if m - sd <= gold then hi = k end
  end
  return plan.from + lo, plan.from + hi
end

function Planner:Gold(charKey)
  local mine = (GL.db.chars[charKey or GL.charKey] or {}).money or 0
  local all = 0
  for _, c in pairs(GL.db.chars) do all = all + (c.money or 0) end
  return mine, all
end

-- ---------------------------------------------------------------- goal watcher
-- Remembers the plan you're working on and stops/warns you at the goal and at each
-- point where the plan switches recipes.
Planner.watch = {}   -- profession -> { plan, goal, warnedStep, done }
Planner.active = nil -- the plan shown last (for the Craft button)

function Planner:SetActive(plan)
  if plan and not plan.error and plan.char == GL.charKey then
    local w = { plan = plan, prof = plan.prof, goal = plan.to, warnedStep = {}, done = false }
    self.watch[plan.prof] = w
    self.active = w
  end
end

local function alert(msg)
  GL:Print(msg)
  if RaidNotice_AddMessage and RaidWarningFrame then
    RaidNotice_AddMessage(RaidWarningFrame, msg, (ChatTypeInfo and ChatTypeInfo["RAID_WARNING"]) or { r = 1, g = 0.82, b = 0 })
  end
  PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959)
end

local function stopRepeat()
  if StopTradeSkillRepeat then pcall(StopTradeSkillRepeat) end
end

local function currentRank(prof)
  if GetTradeSkillLine then
    local name, rank = GetTradeSkillLine()
    if name == prof and rank then return rank end
  end
  local lines = GL.Compat.ReadSkillLines()
  return lines[prof] and lines[prof].rank
end

function Planner:StepAt(rank, a)
  a = a or self.active
  if not a then return nil end
  for i, st in ipairs(a.plan.steps) do
    if rank >= st.from and rank < st.to then return st, i end
  end
end

function Planner:Check()
  for _, w in pairs(self.watch) do self:CheckOne(w) end
end

function Planner:CheckOne(a)
  if not a or a.done then return end
  local rank = currentRank(a.prof)
  if not rank then return end
  local c = GL:Char()
  if c.profs[a.prof] then c.profs[a.prof].rank = rank end
  if rank >= a.goal then
    a.done = true
    stopRepeat()
    alert(string.format("GOAL REACHED: %s %d. Stop crafting!", a.prof, rank))
    GL:Fire("RECIPES")
    return
  end
  for i, st in ipairs(a.plan.steps) do
    if rank >= st.to and not a.warnedStep[i] and a.plan.steps[i + 1] and rank < a.plan.steps[i + 1].to then
      a.warnedStep[i] = true
      stopRepeat()
      alert(string.format("%s %d: stop %s - switch to %s", a.prof, rank, st.r.name, a.plan.steps[i + 1].r.name))
    end
  end
  GL:Fire("SKILLUP", rank)
end

-- Crafts exactly what the current step still needs (profession window must be open).
function Planner:CraftStep()
  -- Prefer the plan for whichever profession window is open.
  local open = (GetTradeSkillLine and GetTradeSkillLine()) or nil
  if (not open or not self.watch[open]) and GetCraftDisplaySkillLine then open = GetCraftDisplaySkillLine() end
  local a = (open and self.watch[open]) or self.active
  if not a then GL:Print("Plan a profession on this character first.") return end
  local rank = currentRank(a.prof)
  local st = rank and self:StepAt(rank, a)
  if not st then GL:Print("Nothing left to craft in this plan.") return end
  local remaining = 0
  for k = rank, st.to - 1 do
    local ch = GL.Professions:Chance(st.r, k)
    if ch and ch > 0 then remaining = remaining + 1 / ch end
  end
  remaining = math.max(1, math.ceil(remaining - 0.05))
  if GetNumTradeSkills and GetTradeSkillLine and GetTradeSkillLine() == a.prof then
    for i = 1, GetNumTradeSkills() do
      local name, kind, available = GetTradeSkillInfo(i)
      if name == st.r.name and kind ~= "header" then
        local n = math.min(remaining, available or 0)
        if n <= 0 then GL:Print("Missing materials for " .. name .. ".") return end
        if TradeSkillFrame_SetSelection then pcall(TradeSkillFrame_SetSelection, i) end
        DoTradeSkill(i, n)
        GL:Print(string.format("Crafting %d x %s (skill %d -> %d).", n, name, rank, st.to))
        return
      end
    end
  elseif GetNumCrafts and GetCraftDisplaySkillLine and GetCraftDisplaySkillLine() == a.prof then
    for i = 1, GetNumCrafts() do
      if GetCraftInfo(i) == st.r.name then
        DoCraft(i)
        GL:Print("Enchanting " .. st.r.name .. " (enchants go one at a time).")
        return
      end
    end
  end
  GL:Print("Open your " .. a.prof .. " window to craft " .. st.r.name .. ".")
end

GL:On("CHAT_MSG_SKILL", function() Planner:Check() end)
GL:On("SKILL_LINES_CHANGED", function() GL:Debounce("goalcheck", 0.2, function() Planner:Check() end) end)
GL:On("TRADE_SKILL_UPDATE", function() GL:Debounce("goalcheck", 0.2, function() Planner:Check() end) end)
GL:On("CRAFT_UPDATE", function() GL:Debounce("goalcheck", 0.2, function() Planner:Check() end) end)
