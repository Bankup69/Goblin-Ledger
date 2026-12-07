-- Goblin Ledger: core, saved data, events, slash commands.
local ADDON, GL = ...
_G.GoblinLedger = GL
GL.version = "0.3.0"

GL.COLORS = {
  gold = "|cffd4af37", white = "|cffffffff", grey = "|cff9d9d9d", green = "|cff1eff00",
  red = "|cffff4040", yellow = "|cffffd200", orange = "|cffff8040", blue = "|cff66bbff",
}

GL.DEFAULTS = {
  settings = {
    -- Profit
    ownProfsOnly = true,     -- only recipes the character you're on knows
    minSold = 0,             -- hide crafts selling fewer than this per day
    hideUnprofitable = false,
    priceHouse = -1,         -- -1 = not chosen yet, 0 = cheapest of mine, or a house id
    buySource = "market",    -- market | minbuyout | historical
    sellSource = "market",   -- market | historical | lower
    ahCut = 5,
    -- Inventory / planner
    useAlts = true,
    useBank = true,
    useMail = true,
    ownedMatsFree = false,   -- treat mats you already own as free
    resaleCredit = true,     -- subtract what skill-up crafts sell back for
    resalePct = 60,
    goldPerHour = 50,        -- what your time is worth, for "buy vs go get it"
    fetchMinutes = 15,       -- typical trip to fetch a recipe in the world
    useFavor = false,        -- plan with recipes bought with Merchant's Favor
    -- Live prices
    livePrices = true,
    liveMaxAge = 30,         -- minutes a live AH scan beats the hourly data
    -- Tooltip
    tooltip = true,
    tipMarket = true,
    tipSold = true,
    tipTimes = true,
    tipOwned = true,
    -- Look
    scale = 1.0,
    minimap = true,
    minimapAngle = 200,
    clock24 = false,
  },
  chars = {},        -- per-character inventory, professions, known recipes
  recipes = {},      -- everything learned about recipes, shared by all characters
  trainers = {},     -- trainer offerings by profession
  vendorRecipes = {},-- recipe item -> where vendors sell it
  vendorPrices = {}, -- item -> vendor buy price (thread, vials, flux...)
  places = {},       -- trainer locations
  live = {},         -- item -> {min=, ts=} from your own AH searches
  nameCache = {},    -- item name -> id, learned in game
}

local function merge(dst, src)
  for k, v in pairs(src) do
    if type(v) == "table" then
      if type(dst[k]) ~= "table" then dst[k] = {} end
      merge(dst[k], v)
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
end

-- ---------------------------------------------------------------- events
local frame = CreateFrame("Frame")
local handlers = {}
GL.frame = frame

function GL:On(event, fn)
  if not handlers[event] then
    -- Events that don't exist in this client are skipped instead of erroring.
    if not pcall(frame.RegisterEvent, frame, event) then return end
    handlers[event] = {}
  end
  table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do GL:SafeCall(list[i], ...) end
end)

-- Run fn(...) and report errors to BugSack/the error frame without stopping other handlers.
-- (Plain Lua 5.1 xpcall can't pass arguments, so pack them.)
function GL:SafeCall(fn, ...)
  local n, args = select("#", ...), { ... }
  return xpcall(function() return fn(unpack(args, 1, n)) end, geterrorhandler())
end

-- Lightweight message bus so the UI can refresh when data changes.
local listeners = {}
function GL:Listen(msg, fn)
  listeners[msg] = listeners[msg] or {}
  table.insert(listeners[msg], fn)
end
function GL:Fire(msg, ...)
  for _, fn in ipairs(listeners[msg] or {}) do GL:SafeCall(fn, ...) end
end

-- Run fn once, a moment later, collapsing repeated calls (bag spam etc).
local pending = {}
function GL:Debounce(key, delay, fn)
  if pending[key] then return end
  pending[key] = true
  C_Timer.After(delay, function()
    pending[key] = nil
    xpcall(fn, geterrorhandler())
  end)
end

-- ---------------------------------------------------------------- helpers
function GL:Print(...)
  print(GL.COLORS.gold .. "Goblin Ledger|r:", ...)
end

function GL:Money(copper, short)
  if not copper then return GL.COLORS.grey .. "--|r" end
  copper = math.floor(copper + 0.5)
  local neg = copper < 0
  if neg then copper = -copper end
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  local text
  if short and g >= 100 then
    text = string.format("%d|cffd4af37g|r", g)
  elseif g > 0 then
    text = string.format("%d|cffd4af37g|r %d|cffc7c7cfs|r", g, s)
  elseif s > 0 then
    text = string.format("%d|cffc7c7cfs|r %d|cffeda55fc|r", s, c)
  else
    text = string.format("%d|cffeda55fc|r", c)
  end
  if neg then return GL.COLORS.red .. "-|r" .. text end
  return text
end

function GL:CharKey()
  local name = UnitName("player") or "?"
  -- WoW Forever is realmless, so GetRealmName() is empty and the old key ended in "-".
  local realm = GetRealmName and GetRealmName() or nil
  if realm then realm = realm:gsub("%s+", "") end
  if not realm or realm == "" then return name end
  return name .. "-" .. realm
end

function GL:ShortName(charKey)
  return (charKey or ""):match("^([^-]+)") or charKey
end

function GL:Char(key)
  key = key or self.charKey
  local c = self.db.chars[key]
  if not c then
    c = { bags = {}, bank = {}, mail = {}, profs = {}, known = {} }
    self.db.chars[key] = c
  end
  return c
end

-- Hour-of-week buckets from the sync app are UTC with Monday 00:00 = 0.
-- Convert to the player's local clock.
local DAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
GL.DAYS = DAYS
function GL:UtcOffsetHours()
  if not self._utcOffset then
    local now = time()
    local utc = date("!*t", now)
    utc.isdst = nil
    -- time() reads the UTC fields as local time, so the gap is the offset (DST included).
    self._utcOffset = math.floor((now - time(utc)) / 3600 + 0.5)
  end
  return self._utcOffset
end

function GL:LocalBucket(utcBucket)
  return (utcBucket + self:UtcOffsetHours()) % 168
end

function GL:HourText(h)
  if self.db and self.db.settings.clock24 then return string.format("%02d:00", h) end
  local suffix = h < 12 and "am" or "pm"
  local hh = h % 12
  if hh == 0 then hh = 12 end
  return hh .. suffix
end

function GL:BucketText(utcBucket)
  if not utcBucket or utcBucket < 0 then return GL.COLORS.grey .. "not enough data|r" end
  local b = self:LocalBucket(utcBucket)
  return DAYS[math.floor(b / 24) + 1] .. " " .. self:HourText(b % 24)
end

function GL:ItemIDFromLink(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("item:(%d+)"))
end

-- ---------------------------------------------------------------- lifecycle
GL:On("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  GoblinLedgerDB = GoblinLedgerDB or {}
  merge(GoblinLedgerDB, GL.DEFAULTS)
  GL.db = GoblinLedgerDB
  GL.db.version = 1
end)

GL:On("PLAYER_LOGIN", function()
  GL.charKey = GL:CharKey()
  local c = GL:Char()
  c.class = select(2, UnitClass("player"))
  c.faction = UnitFactionGroup("player")
  c.level = UnitLevel("player")
  c.seen = time()
  GL:Fire("LOGIN")
  local meta = GL.Prices:Meta()
  if meta.snapshots == 0 then
    GL:Print("No price data yet. Start the Goblin Ledger Sync app on your PC, then /reload. Type " ..
      GL.COLORS.yellow .. "/gl|r to open.")
  end
end)

-- ---------------------------------------------------------------- slash
SLASH_GOBLINLEDGER1 = "/gl"
SLASH_GOBLINLEDGER2 = "/goblin"
SLASH_GOBLINLEDGER3 = "/goblinledger"
SlashCmdList.GOBLINLEDGER = function(msg)
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if msg == "debug" then
    GL:DebugReport()
  elseif msg == "profit" or msg == "level" or msg == "market" or msg == "settings" then
    GL.UI:Show(msg)
  else
    GL.UI:Toggle()
  end
end

function GL:DebugReport()
  local C = self.COLORS
  local function has(x) return x and (C.green .. "yes|r") or (C.red .. "no|r") end
  self:Print("version " .. self.version .. ", client interface " .. tostring(select(4, GetBuildInfo())))
  print("  Classic trade skill API:", has(GetNumTradeSkills))
  print("  Classic craft API (Enchanting):", has(GetNumCrafts))
  print("  Modern profession API:", has(C_TradeSkillUI))
  print("  Classic AH API:", has(QueryAuctionItems))
  print("  Modern AH API:", has(C_AuctionHouse))
  print("  C_Container:", has(C_Container))
  local meta = self.Prices:Meta()
  print("  Price data: " .. meta.snapshots .. " snapshots, " .. self.Prices:Count() .. " items, market '" ..
    tostring(meta.market) .. "'")
  local n, seen = 0, 0
  for _ in pairs(self.Recipes.byKey) do n = n + 1 end
  for _ in pairs(self.db.recipes) do seen = seen + 1 end
  print("  Recipes: " .. n .. " in database (" .. self.Recipes:Build() .. "), " .. seen .. " seen in game")
  print("  Map coordinates calibrated:", has(self.db.coordCalibrated), "(talk to any vendor/trainer once)")
  print("  TomTom arrows:", has(TomTom))
  print("  Known-recipe check (IsPlayerSpell):", has(IsPlayerSpell or IsSpellKnown))
  self:Print("Screenshot this or copy it to Claude if something isn't working.")
end
