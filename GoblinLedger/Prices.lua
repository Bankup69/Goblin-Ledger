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

-- ------------------------------------------------------------- houses
-- The sync app can track several auction houses (your faction's and Blackwater).

function Prices:Houses()
  local m = data().meta or {}
  if m.houses and #m.houses > 0 then return m.houses end
  return { { id = m.primaryHouse or 0, name = m.market ~= "" and m.market or "Auction house" } }
end

function Prices:HouseName(house)
  for _, h in ipairs(self:Houses()) do
    if h.id == house then return h.name end
  end
  return "Auction house"
end

local function houseTable(house)
  local d = data()
  if house and d.itemsByHouse and d.itemsByHouse[house] then return d.itemsByHouse[house] end
  return d.items or {}
end

local function parseRecord(raw)
  if not raw then return nil end
  local f = {}
  for field in (raw .. ","):gmatch("([^,]*),") do f[#f + 1] = field end
  return {
    market = tonumber(f[1]) or 0, minBuyout = tonumber(f[2]) or 0, historical = tonumber(f[3]) or 0,
    qty = tonumber(f[4]) or 0, soldPerDay = tonumber(f[5]) or 0, swing = tonumber(f[6]) or 0,
    cheapHour = tonumber(f[7]) or -1, priceyHour = tonumber(f[8]) or -1,
    priceHeat = f[9] or "", salesHeat = f[10] or "",
  }
end

function Prices:Count()
  if not self._count then
    local n = 0
    for _ in pairs(houseTable(self:CurrentHouse())) do n = n + 1 end
    self._count = n
  end
  return self._count
end

-- -1 not chosen, 0 cheapest of mine, anything else a specific house id.
function Prices:Setting()
  local want = GL.db and GL.db.settings and GL.db.settings.priceHouse
  if want == nil then want = -1 end
  if want ~= -1 then return want end
  -- Not chosen yet. If the sync app had to guess which same-named house is yours,
  -- comparing across them would mix in houses you cannot trade in, so stick to one.
  if (data().meta or {}).houseGuess then
    local houses = self:Houses()
    return houses[1] and houses[1].id or 0
  end
  return 0
end

-- True when the sync app couldn't tell which same-named house is yours.
function Prices:HouseIsAGuess()
  return ((data().meta or {}).houseGuess) and true or false
end

function Prices:CurrentHouse()
  local want = self:Setting()
  if want ~= 0 then return want end
  local houses = self:Houses()
  return houses[1] and houses[1].id or 0
end

-- Record for one item in one named house, or nil if that house has never seen it.
function Prices:GetIn(id, house)
  if not id then return nil end
  house = house or 0
  local c = cache[house]
  if not c then c = {} cache[house] = c end
  local hit = c[id]
  if hit ~= nil then return hit or nil end
  local rec = parseRecord(houseTable(house)[id])
  if rec then rec.house = house end
  c[id] = rec or false
  return rec
end

-- Full record for an item, honouring the "price from" setting.
function Prices:Get(id)
  local want = self:Setting()
  if want ~= 0 then return self:GetIn(id, want) end
  local best, bestKey
  for _, h in ipairs(self:Houses()) do
    local rec = self:GetIn(id, h.id)
    if rec then
      local key = rec.minBuyout > 0 and rec.minBuyout or rec.market
      if key > 0 and (not best or key < bestKey) then best, bestKey = rec, key end
    end
  end
  return best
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
