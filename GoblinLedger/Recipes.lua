-- Recipes: the built-in database (every vanilla recipe, its materials, exact colour
-- thresholds, trainers and recipe items) merged with anything Forever adds that the
-- addon reads from your profession windows and trainers.
local _, GL = ...
local R = { byKey = {}, bySpell = {}, byProf = {}, byItem = {} }
GL.Recipes = R

local function DB() return _G.GoblinLedger_RecipeDB or {} end

local function parseReagents(text)
  local list = {}
  for id, n in (text or ""):gmatch("(%d+):(%d+)") do
    id = tonumber(id)
    list[#list + 1] = { id = id, count = tonumber(n), name = GL.Prices:Name(id) }
  end
  return list
end

local function add(r)
  r.key = r.prof .. "|" .. r.name
  R.byKey[r.key] = r
  if r.spell then R.bySpell[r.spell] = r end
  R.byProf[r.prof] = R.byProf[r.prof] or {}
  table.insert(R.byProf[r.prof], r)
  for _, item in ipairs(r.items or {}) do R.byItem[item] = r end
end

function R:Load()
  wipe(self.byKey) wipe(self.bySpell) wipe(self.byProf) wipe(self.byItem)
  for spell, v in pairs(DB().recipes or {}) do
    add({
      spell = spell, prof = v[1], name = v[2], req = v[3], y = v[4], gr = v[5],
      output = v[6] ~= 0 and v[6] or nil, made = v[7] or 1, isEnchant = v[6] == 0,
      reagentText = v[8], trainCost = v[9], trainers = v[10], items = v[11], auto = v[12],
      new = v[13], fromDB = true,
    })
  end
  -- Overlay what the addon has seen in game: colour observations, and Forever-only recipes.
  for key, saved in pairs(GL.db.recipes) do
    local r = self.byKey[key]
    if r then
      r.saved = saved
      if not r.output and saved.output then r.output = saved.output end
    elseif saved.prof and saved.name then
      local copy = {}
      for k, v in pairs(saved) do copy[k] = v end
      copy.saved = saved
      add(copy)
    end
  end
end

-- Reagents are parsed on first use (names need the price data loaded first).
function R:Reagents(r)
  if not r.reagents and r.reagentText then r.reagents = parseReagents(r.reagentText) end
  if r.reagents and r.needNames ~= false then
    local missing = false
    for _, rg in ipairs(r.reagents) do
      if rg.id and (not rg.name or rg.name:find("^item:")) then
        rg.name = GL.Prices:Name(rg.id)
        if rg.name:find("^item:") then missing = true end
      end
    end
    r.needNames = missing
  end
  if (not r.reagents or #r.reagents == 0) and r.saved and r.saved.reagents then r.reagents = r.saved.reagents end
  return r.reagents
end

function R:Get(key) return self.byKey[key] end
function R:ForProf(prof) return self.byProf[prof] or {} end
function R:ByRecipeItem(itemID) return self.byItem[itemID] end

-- Called by the profession scanner so new (Forever) recipes appear immediately.
function R:Touch(saved, key)
  local r = self.byKey[key]
  if r then
    r.saved = saved
    if not r.output and saved.output then r.output = saved.output end
  else
    local copy = {}
    for k, v in pairs(saved) do copy[k] = v end
    copy.saved = saved
    add(copy)
  end
end

-- Recipe item info: required skill and vendor price.
function R:RecipeItemInfo(itemID)
  local v = (DB().recipeItems or {})[itemID]
  if v then return v[1], v[2] end
end

function R:VendorsOf(itemID) return (DB().vendorsOf or {})[itemID] end
function R:Drops(itemID) return (DB().drops or {})[itemID] end
function R:WorldDrop(itemID) return (DB().worldDrops or {})[itemID] end
function R:NewSource(itemID) return (DB().favor or {})[itemID] end
function R:FavorVendor(prof)
  local v = (DB().favorVendors or {})[prof]
  local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
  if v then return v[side], (DB().favorPlaces or {})[side] end
end
function R:Ranks(prof) return (DB().ranks or {})[prof] or {} end
function R:Build() return DB().build or "?" end
function R:NPC(id)
  local v = (DB().npcs or {})[id]
  if v then return { id = id, name = v[1], title = v[2], side = v[3], continent = v[4], x = v[5], y = v[6] } end
end
function R:Taxis() return DB().taxi or {} end
function R:VendorPrice(itemID) return (DB().vendorPrice or {})[itemID] end
function R:ItemName(itemID) return (DB().names or {})[itemID] end

-- ---------------------------------------------------------------- known recipes
-- Works out which recipes a character knows without opening the profession window:
-- auto-learned recipes come with the profession, the rest are checked as known spells.
local isKnownSpell = IsPlayerSpell or IsSpellKnown
function R:DetectKnown()
  local c = GL:Char()
  for prof in pairs(c.profs or {}) do
    if GL.CRAFTING[prof] then
      c.known[prof] = c.known[prof] or {}
      for _, r in ipairs(self:ForProf(prof)) do
        if r.auto then
          c.known[prof][r.key] = true
        elseif r.spell and isKnownSpell then
          local ok, known = pcall(isKnownSpell, r.spell)
          if ok and known then c.known[prof][r.key] = true end
        end
      end
    end
  end
  GL:Fire("RECIPES")
end

-- Who has a recipe item sitting in bags, bank or mail.
function R:OwnedRecipeItem(r)
  for _, item in ipairs(r.items or {}) do
    local total, list = GL.Inventory:Where(item)
    if total > 0 then return item, list end
  end
end

-- Forever's new items aren't in the database's name list; ask the game client for them.
function R:PreloadNames()
  local c = GL:Char()
  local request = (C_Item and C_Item.RequestLoadItemDataByID) or function(id) GL.Compat.ItemInfo(id) end
  local n = 0
  for prof in pairs(c.profs or {}) do
    for _, r in ipairs(self:ForProf(prof)) do
      for id in (r.reagentText or ""):gmatch("(%d+):") do
        id = tonumber(id)
        if not GL.Compat.ItemInfo(id) then pcall(request, id) n = n + 1 end
      end
      if r.output and not GL.Compat.ItemInfo(r.output) then pcall(request, r.output) n = n + 1 end
    end
  end
  return n
end

GL:On("GET_ITEM_INFO_RECEIVED", function()
  GL:Debounce("iteminfo", 1.5, function()
    if GL.Prices.ResetNames then GL.Prices:ResetNames() end
    GL.UI:RefreshCurrent()
  end)
end)

GL:On("PLAYER_LOGIN", function()
  R:Load()
  GL:Debounce("preload", 3, function() R:PreloadNames() end)
  GL:Debounce("detectKnown", 2, function() R:DetectKnown() end)
end)
GL:On("LEARNED_SPELL_IN_TAB", function() GL:Debounce("detectKnown", 1, function() R:DetectKnown() end) end)
GL:Listen("PROFS", function() GL:Debounce("detectKnown", 1, function() R:DetectKnown() end) end)
