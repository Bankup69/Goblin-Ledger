-- Professions: skill levels, known recipes, recipe colours, trainers.
local _, GL = ...
local P = {}
GL.Professions = P

-- How long each colour usually lasts after a recipe turns orange. Only used until
-- the addon has watched a recipe change colour itself; then it uses what it saw.
local EST = { y = 15, g = 30, gr = 45 }

function P:Key(prof, name) return prof .. "|" .. name end

function P:Recipe(prof, name, create)
  local key = self:Key(prof, name)
  local r = GL.db.recipes[key]
  if not r and create then
    r = { name = name, prof = prof, th = {} }
    GL.db.recipes[key] = r
  end
  return r, key
end

-- ---------------------------------------------------------------- colour learning
-- Each threshold keeps a lo/hi bound. Seeing a colour at a skill rank narrows them.
local function bound(t, which, lo, hi)
  t[which] = t[which] or {}
  local b = t[which]
  if lo and (not b.lo or lo > b.lo) then b.lo = lo end
  if hi and (not b.hi or hi < b.hi) then b.hi = hi end
end

function P:Observe(r, color, rank)
  if not rank or not color then return end
  r.th = r.th or {}
  local t = r.th
  if color == "optimal" then
    bound(t, "y", rank + 1, nil); bound(t, "g", rank + 1, nil); bound(t, "gr", rank + 1, nil)
    if not r.orangeLo or rank < r.orangeLo then r.orangeLo = rank end
  elseif color == "medium" then
    bound(t, "y", nil, rank); bound(t, "g", rank + 1, nil); bound(t, "gr", rank + 1, nil)
  elseif color == "easy" then
    bound(t, "y", nil, rank); bound(t, "g", nil, rank); bound(t, "gr", rank + 1, nil)
  elseif color == "trivial" then
    bound(t, "y", nil, rank); bound(t, "g", nil, rank); bound(t, "gr", nil, rank)
  end
end

local function clamp(v, b)
  if b then
    if b.lo and v < b.lo then v = b.lo end
    if b.hi and v > b.hi then v = b.hi end
  end
  return v
end

-- Returns yellowAt, greenAt, greyAt, startsAt, exact(bool).
-- Built-in database values are exact (green is always halfway between yellow and grey).
-- If Forever changed a recipe, what the addon sees in your profession window wins.
function P:Thresholds(r)
  local t = (r.saved and r.saved.th) or r.th or {}
  local start = r.req or r.orangeLo or (r.saved and r.saved.orangeLo)
  local y, g, gr, exact
  if r.y and r.gr and r.gr > 0 then
    y, gr = clamp(r.y, t.y), clamp(r.gr, t.gr)
    g = math.floor((y + gr) / 2)
    exact = true
    start = start or 1
  else
    if not start then
      if t.y and t.y.hi then start = math.max(1, t.y.hi - EST.y) else start = 1 end
    end
    y = clamp(start + EST.y, t.y)
    g = math.max(y, clamp(start + EST.g, t.g))
    gr = math.max(g + 1, clamp(start + EST.gr, t.gr))
    exact = t.y and t.y.lo == t.y.hi and t.gr and t.gr.lo == t.gr.hi or false
  end
  return y, g, gr, start, exact
end

-- Chance one craft gives a skill point at this rank (nil = can't craft yet).
function P:Chance(r, rank)
  local y, _, gr, start = self:Thresholds(r)
  if rank < start then return nil end
  if rank >= gr then return 0 end
  if rank < y then return 1 end
  return (gr - rank) / (gr - y)
end

function P:ColorAt(r, rank)
  local y, g, gr, start = self:Thresholds(r)
  if rank < start then return "unavailable" end
  if rank >= gr then return "trivial" end
  if rank >= g then return "easy" end
  if rank >= y then return "medium" end
  return "optimal"
end

P.COLOR_HEX = { optimal = "|cffff8040", medium = "|cffffff00", easy = "|cff40c040", trivial = "|cff808080",
  unavailable = "|cffff2020" }

-- ---------------------------------------------------------------- scanning
local function storeScan(prof, rank, maxRank, list)
  if not prof or not list then return end
  local c = GL:Char()
  c.profs[prof] = { rank = rank, max = maxRank }
  c.known[prof] = c.known[prof] or {}
  for _, s in ipairs(list) do
    local r, key = P:Recipe(prof, s.name, true)
    r.output = s.output or r.output
    r.made = s.made or r.made or 1
    r.isEnchant = s.isEnchant
    if #s.reagents > 0 then r.reagents = s.reagents end
    for _, rg in ipairs(s.reagents) do GL.Prices:RememberName(rg.name, rg.id) end
    if s.output then GL.Prices:RememberName(s.name, s.output) end
    P:Observe(r, s.color, rank)
    c.known[prof][key] = true
    if GL.Recipes then GL.Recipes:Touch(r, key) end
  end
  GL:Fire("RECIPES", prof)
end

function P:ScanTradeSkill() storeScan(GL.Compat.ReadTradeSkill()) end
function P:ScanCraft() storeScan(GL.Compat.ReadCraft()) end

function P:ScanSkills()
  local c = GL:Char()
  for name, v in pairs(GL.Compat.ReadSkillLines()) do
    c.profs[name] = c.profs[name] or {}
    c.profs[name].rank, c.profs[name].max = v.rank, v.max
  end
  -- drop professions the character unlearned
  local current = GL.Compat.ReadSkillLines()
  if next(current) then
    for name in pairs(c.profs) do
      if not current[name] then c.profs[name] = nil end
    end
  end
  GL:Fire("PROFS")
end

-- ---------------------------------------------------------------- trainers
local scanTip
local function tooltipLines(setter, ...)
  if not scanTip then
    scanTip = CreateFrame("GameTooltip", "GoblinLedgerScanTip", nil, "GameTooltipTemplate")
  end
  scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
  scanTip:ClearLines()
  if not scanTip[setter] then return {} end
  local ok = pcall(scanTip[setter], scanTip, ...)
  if not ok then return {} end
  local out = {}
  for i = 1, scanTip:NumLines() do
    local fs = _G["GoblinLedgerScanTipTextLeft" .. i]
    local t = fs and fs:GetText()
    if t then out[#out + 1] = t end
  end
  return out
end

-- "Reagents: Linen Cloth (2), Coarse Thread" -> list
local function parseReagents(lines)
  for _, line in ipairs(lines) do
    local rest = line:match("^Reagents:%s*(.+)$")
    if rest then
      local list = {}
      for part in (rest .. ","):gmatch("%s*(.-)%s*,") do
        local name, n = part:match("^(.-)%s*%((%d+)%)$")
        name = name or part
        n = tonumber(n) or 1
        name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if name ~= "" then
          list[#list + 1] = { name = name, count = n, id = GL.Prices:IdByName(name) }
        end
      end
      return list
    end
  end
end

function GL:PlayerPos()
  local zone, x, y = GetRealZoneText and GetRealZoneText() or GetZoneText(), nil, nil
  if C_Map and C_Map.GetBestMapForUnit then
    local map = C_Map.GetBestMapForUnit("player")
    if map then
      local pos = C_Map.GetPlayerMapPosition(map, "player")
      if pos then x, y = pos:GetXY() end
    end
  end
  return zone, x and math.floor(x * 1000) / 10, y and math.floor(y * 1000) / 10
end

function P:ScanTrainer()
  if not GetNumTrainerServices then return end
  if IsTradeskillTrainer and not IsTradeskillTrainer() then return end
  -- Show everything (available, too high, already known) while we read, then restore.
  local saved = {}
  if GetTrainerServiceTypeFilter and SetTrainerServiceTypeFilter then
    for _, f in ipairs({ "available", "unavailable", "used" }) do
      saved[f] = GetTrainerServiceTypeFilter(f)
      pcall(SetTrainerServiceTypeFilter, f, 1)
    end
  end
  local prof, count = nil, 0
  for i = 1, GetNumTrainerServices() do
    local name, _, kind = GetTrainerServiceInfo(i)
    if name and kind ~= "header" then
      local skillName, skillLevel = GetTrainerServiceSkillReq(i)
      if skillName and GL.PROFESSIONS[skillName] then
        prof = skillName
        local r, key = P:Recipe(skillName, name, true)
        r.req = skillLevel or r.req
        r.trainCost = GetTrainerServiceCost(i)
        r.fromTrainer = true
        r.output = r.output or GL:ItemIDFromLink(GetTrainerServiceItemLink and GetTrainerServiceItemLink(i))
        local merged = GL.Recipes and GL.Recipes:Get(key)
        if not r.reagents and not (merged and merged.reagentText) then
          r.reagents = parseReagents(tooltipLines("SetTrainerService", i))
        end
        if GL.Recipes then GL.Recipes:Touch(r, key) end
        count = count + 1
      end
    end
  end
  for f, v in pairs(saved) do pcall(SetTrainerServiceTypeFilter, f, v and 1 or 0) end
  if prof then
    local zone, x, y = GL:PlayerPos()
    local npc = UnitName("npc") or "Trainer"
    GL.db.places[prof] = GL.db.places[prof] or {}
    GL.db.places[prof][npc] = { zone = zone, x = x, y = y, faction = UnitFactionGroup("player") }
    GL:Fire("RECIPES", prof)
  end
end

GL:On("PLAYER_LOGIN", function()
  P:ScanSkills()
  -- Skills are not always readable the instant login fires, so look again shortly after.
  for _, wait in ipairs({ 2, 6, 15 }) do
    GL:Debounce("skills-retry-" .. wait, wait, function()
      local c = GL:Char()
      if not next(c.profs or {}) then P:ScanSkills() end
    end)
  end
end)
GL:On("PLAYER_ENTERING_WORLD", function() GL:Debounce("skills", 2, function() P:ScanSkills() end) end)
GL:On("SKILL_LINES_CHANGED", function() GL:Debounce("skills", 1, function() P:ScanSkills() end) end)
GL:On("TRADE_SKILL_SHOW", function() GL:Debounce("ts", 0.3, function() P:ScanTradeSkill() end) end)
GL:On("TRADE_SKILL_UPDATE", function() GL:Debounce("ts", 0.5, function() P:ScanTradeSkill() end) end)
GL:On("CRAFT_SHOW", function() GL:Debounce("craft", 0.3, function() P:ScanCraft() end) end)
GL:On("CRAFT_UPDATE", function() GL:Debounce("craft", 0.5, function() P:ScanCraft() end) end)
GL:On("TRAINER_SHOW", function() GL:Debounce("trainer", 0.3, function() P:ScanTrainer() end) end)
