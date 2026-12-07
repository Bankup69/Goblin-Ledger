-- Prices: reads the hourly data written by the sync app, plus live AH looks.
local _, GL = ...
local Prices = {}
GL.Prices = Prices

local cache = {}
local nameIndex

local function data() return _G.GoblinLedger_Data or {} end

function Prices:Meta()
  local m = data().meta or {}
  return {
    generated = m.generated or 0, first = m.first or 0, latest = m.latest or 0,
    snapshots = m.snapshots or 0, market = m.market or "",
  }
end

function Prices:Count()
  if not self._count then
    local n = 0
    for _ in pairs(data().items or {}) do n = n + 1 end
    self._count = n
  end
  return self._count
end

-- Full record for an item, or nil if the AH has never seen it.
function Prices:Get(id)
  if not id then return nil end
  local hit = cache[id]
  if hit ~= nil then return hit or nil end
  local raw = (data().items or {})[id]
  if not raw then cache[id] = false return nil end
  local f = {}
  for field in (raw .. ","):gmatch("([^,]*),") do f[#f + 1] = field end
  local rec = {
    market = tonumber(f[1]) or 0, minBuyout = tonumber(f[2]) or 0, historical = tonumber(f[3]) or 0,
    qty = tonumber(f[4]) or 0, soldPerDay = tonumber(f[5]) or 0, swing = tonumber(f[6]) or 0,
    cheapHour = tonumber(f[7]) or -1, priceyHour = tonumber(f[8]) or -1,
    priceHeat = f[9] or "", salesHeat = f[10] or "",
  }
  cache[id] = rec
  return rec
end

function Prices:Live(id)
  local s = GL.db.settings
  local e = GL.db.live[id]
  if s.livePrices and e and (time() - e.ts) <= s.liveMaxAge * 60 then return e.min, e.ts end
  return nil
end

function Prices:VendorBuy(id)
  return GL.db.vendorPrices[id] or (GL.Recipes and GL.Recipes:VendorPrice(id))
end

function Prices:VendorSell(id)
  return (data().vendor or {})[id]
end

-- What one unit costs you to buy.
function Prices:Buy(id)
  local s = GL.db.settings
  local best
  local live = self:Live(id)
  local rec = self:Get(id)
  if live then
    best = live
  elseif rec then
    if s.buySource == "minbuyout" and rec.minBuyout > 0 then best = rec.minBuyout
    elseif s.buySource == "historical" and rec.historical > 0 then best = rec.historical
    else best = rec.market > 0 and rec.market or rec.historical end
  end
  local vendor = self:VendorBuy(id)
  if vendor and (not best or vendor < best) then best = vendor end
  return best
end

-- What one unit sells for after the AH cut.
function Prices:Sell(id)
  local s = GL.db.settings
  local rec = self:Get(id)
  local live = self:Live(id)
  local v
  if rec then
    if s.sellSource == "historical" then v = rec.historical
    elseif s.sellSource == "lower" then v = math.min(rec.market, rec.historical > 0 and rec.historical or rec.market)
    else v = rec.market end
  end
  if live and (not v or v == 0) then v = live end
  if not v or v == 0 then return nil end
  return v * (1 - s.ahCut / 100)
end

-- ---------------------------------------------------------------- names
function Prices:Name(id)
  if not id then return "?" end
  local n = (data().names or {})[id] or (_G.GoblinLedger_RecipeDB and GoblinLedger_RecipeDB.names[id])
  if n then return n end
  local live = GL.Compat.ItemInfo(id)
  if live then self:RememberName(live, id) return live end
  return "item:" .. id
end

local function buildNameIndex()
  nameIndex = {}
  for id, n in pairs((_G.GoblinLedger_RecipeDB or {}).names or {}) do nameIndex[n:lower()] = id end
  for id, n in pairs(data().names or {}) do nameIndex[n:lower()] = id end
  for n, id in pairs(GL.db.nameCache) do nameIndex[n] = nameIndex[n] or id end
end

function Prices:IdByName(name)
  if not name then return nil end
  if not nameIndex then buildNameIndex() end
  return nameIndex[name:lower()]
end

function Prices:RememberName(name, id)
  if not name or not id then return end
  GL.db.nameCache[name:lower()] = id
  if nameIndex then nameIndex[name:lower()] = nameIndex[name:lower()] or id end
end

-- Recipe items on the AH: "Recipe: X" / "Pattern: X" / "Plans: X" ... -> taught recipe name.
local PREFIXES = { "Recipe", "Pattern", "Plans", "Formula", "Schematic", "Manual", "Design", "Book" }
local recipeIndex

function Prices:RecipeItemsByName()
  if recipeIndex then return recipeIndex end
  recipeIndex = {}
  local recipes = data().recipes or {}
  for id, n in pairs(data().names or {}) do
    for _, p in ipairs(PREFIXES) do
      local taught = n:match("^" .. p .. ": (.+)$")
      if taught then
        local req = recipes[id]
        local prof, skill
        if req then prof, skill = req:match("^(.-):(%d+)$") end
        recipeIndex[taught:lower()] = { id = id, prof = prof, req = tonumber(skill) }
        break
      end
    end
  end
  return recipeIndex
end

function Prices:RecipeItemFor(recipeName)
  if not recipeName then return nil end
  return self:RecipeItemsByName()[recipeName:lower()]
end

-- ---------------------------------------------------------------- heatmap
-- Returns two 168-entry arrays in LOCAL time: price level 0..9 (or nil) and sales level 0..9.
function Prices:Heat(id)
  local rec = self:Get(id)
  if not rec or rec.priceHeat == "" then return nil end
  local price, sales = {}, {}
  for utc = 0, 167 do
    local b = GL:LocalBucket(utc)
    local p = rec.priceHeat:sub(utc + 1, utc + 1)
    local s = rec.salesHeat:sub(utc + 1, utc + 1)
    price[b] = tonumber(p)
    sales[b] = tonumber(s)
  end
  return price, sales
end

function Prices:ResetNames()
  nameIndex = nil
end

function Prices:Reset()
  wipe(cache)
  nameIndex, recipeIndex, self._count = nil, nil, nil
end
