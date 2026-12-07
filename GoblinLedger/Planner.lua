-- Planner: cheapest path from your current skill to a target, with a shopping list
-- that knows what's already sitting on your alts, in banks and in the mail.
local _, GL = ...
local Planner = {}
GL.Planner = Planner
local P -- GL.Professions, set on first use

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

-- Cost of one craft, consuming owned stock if "owned mats are free" is on.
local function craftCost(r, stock)
  local total = 0
  for _, rg in ipairs(r.reagents) do
    local id = rg.id or GL.Prices:IdByName(rg.name)
    local unit = id and GL.Prices:Buy(id)
    if not unit then return nil end
    local need = rg.count
    if stock and id and (stock[id] or 0) > 0 then
      local use = math.min(stock[id], need)
      stock[id] = stock[id] - use
      need = need - use
    end
    total = total + unit * need
  end
  local s = GL.db.settings
  if s.resaleCredit and r.output then
    local rec = GL.Prices:Get(r.output)
    local sell = GL.Prices:Sell(r.output)
    if rec and sell and rec.soldPerDay > 0 then
      total = total - sell * (r.made or 1) * s.resalePct / 100
    end
  end
  return total
end

-- Recipes this character could use for this profession.
function Planner:Candidates(charKey, prof)
  P = P or GL.Professions
  local c = GL.db.chars[charKey] or {}
  local known = (c.known or {})[prof] or {}
  local list = {}
  for key, r in pairs(GL.db.recipes) do
    if r.prof == prof and r.reagents and #r.reagents > 0 then
      if known[key] then
        list[#list + 1] = { key = key, r = r, known = true, learn = 0 }
      else
        local opts = GL.Sources:Options(r)
        local best = opts[1]
        if best and best.cost and best.cost < math.huge then
          list[#list + 1] = { key = key, r = r, known = false, learn = best.cost, how = best }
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
    if not best then
      return picks, rank -- stuck here
    end
    if stock then
      -- consume the stock for the expected crafts
      local crafts = 1 / bestCh
      for _, rg in ipairs(best.r.reagents) do
        local id = rg.id or GL.Prices:IdByName(rg.name)
        if id and stock[id] then stock[id] = math.max(0, stock[id] - rg.count * crafts) end
      end
    end
    picks[rank] = { cd = best, score = bestScore, chance = bestCh }
  end
  return picks, nil
end

function Planner:Plan(charKey, prof, target)
  P = P or GL.Professions
  local s = GL.db.settings
  local c = GL.db.chars[charKey] or {}
  local pr = (c.profs or {})[prof]
  if not pr then return { error = "That character doesn't have " .. prof .. "." } end
  local from = pr.rank or 1
  local to = math.min(target or pr.max or 300, 375)
  if to <= from then return { error = "Already at " .. from .. ". Raise the target or train the next rank." } end

  local cands = self:Candidates(charKey, prof)
  if #cands == 0 then
    return { error = "No recipes recorded for " .. prof .. " yet. Open your " .. prof ..
      " window on this character (and visit the trainer) so the addon can read them." }
  end
  local stockBase = s.ownedMatsFree and ownedStock() or nil

  -- Pass 1: allow every learnable recipe for free, then drop any whose savings
  -- over the best already-known recipe don't pay back what it costs to learn.
  local knownOnly = {}
  for _, cd in ipairs(cands) do if cd.known then knownOnly[#knownOnly + 1] = cd end end
  local baseline = run(knownOnly, from, to, stockBase and copy(stockBase), {})
  local banned = {}
  local picks, stuck
  for _ = 1, 4 do
    picks, stuck = run(cands, from, to, stockBase and copy(stockBase), banned)
    local savings, learnCost = {}, {}
    for rank, p in pairs(picks) do
      if not p.cd.known then
        local alt = baseline[rank]
        local saved = alt and (alt.score - p.score) or math.huge
        savings[p.cd.key] = (savings[p.cd.key] or 0) + saved
        learnCost[p.cd.key] = p.cd.learn
      end
    end
    local changed = false
    for key, saved in pairs(savings) do
      if saved < learnCost[key] then banned[key] = true changed = true end
    end
    if not changed then break end
  end

  -- Merge into steps.
  local steps, learn, need = {}, {}, {}
  local last
  for rank = from, to - 1 do
    local p = picks[rank]
    if not p then break end
    if last and last.key == p.cd.key then
      last.to = rank + 1
      last.crafts = last.crafts + 1 / p.chance
      last.cost = last.cost + p.score
    else
      last = { key = p.cd.key, r = p.cd.r, from = rank, to = rank + 1, crafts = 1 / p.chance,
        cost = p.score, known = p.cd.known, how = p.cd.how }
      steps[#steps + 1] = last
      if not p.cd.known and not learn[p.cd.key] then
        local verdict, opts = GL.Sources:Verdict(p.cd.r)
        learn[p.cd.key] = { r = p.cd.r, verdict = verdict, opts = opts, cost = p.cd.learn, at = rank }
      end
    end
  end

  local total = 0
  for _, st in ipairs(steps) do
    st.crafts = math.ceil(st.crafts - 0.05)
    st.color = P:ColorAt(st.r, st.from)
    for _, rg in ipairs(st.r.reagents) do
      local id = rg.id or GL.Prices:IdByName(rg.name)
      local k = id or rg.name
      need[k] = need[k] or { id = id, name = rg.name, need = 0 }
      need[k].need = need[k].need + rg.count * st.crafts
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
    n.total = n.unit and n.unit * n.buy or nil
    n.vendor = n.id and GL.Prices:VendorBuy(n.id) and (n.unit == GL.Prices:VendorBuy(n.id))
    total = total + (n.total or 0)
    shopping[#shopping + 1] = n
  end
  table.sort(shopping, function(a, b) return (a.total or 0) > (b.total or 0) end)

  local learnList = {}
  for _, l in pairs(learn) do
    learnList[#learnList + 1] = l
    if l.cost and l.cost < math.huge then total = total + l.cost end
  end
  table.sort(learnList, function(a, b) return a.at < b.at end)

  return {
    prof = prof, from = from, to = to, reached = stuck or to, stuck = stuck,
    steps = steps, shopping = shopping, learn = learnList, total = total,
  }
end
