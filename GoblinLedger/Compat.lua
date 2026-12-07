-- Compat: one place that talks to WoW's APIs, so the rest of the addon
-- doesn't care whether Forever uses the classic or the modern version.
local _, GL = ...
local Compat = {}
GL.Compat = Compat

-- ---------------------------------------------------------------- items
function Compat.ItemInfo(id)
  local fn = GetItemInfo or (C_Item and C_Item.GetItemInfo)
  if not fn or not id then return nil end
  return fn(id)
end

function Compat.ItemIcon(id)
  if GetItemIcon then return GetItemIcon(id) end
  if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
  return select(10, Compat.ItemInfo(id))
end

-- classID 9 = Recipe
function Compat.ItemClass(id)
  local fn = GetItemInfoInstant or (C_Item and C_Item.GetItemInfoInstant)
  if not fn then return nil end
  local _, _, _, _, _, classID, subClassID = fn(id)
  return classID, subClassID
end

-- ---------------------------------------------------------------- bags
function Compat.NumSlots(bag)
  if C_Container and C_Container.GetContainerNumSlots then
    return C_Container.GetContainerNumSlots(bag) or 0
  end
  return GetContainerNumSlots and GetContainerNumSlots(bag) or 0
end

function Compat.SlotItem(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then return info.itemID, info.stackCount end
    return nil
  end
  if GetContainerItemInfo then
    local _, count = GetContainerItemInfo(bag, slot)
    local link = GetContainerItemLink(bag, slot)
    if link then return GL:ItemIDFromLink(link), count end
  end
  return nil
end

-- ---------------------------------------------------------------- professions
-- Returns profession, rank, maxRank, recipes{ {name, color, output, made, reagents, isEnchant} }
-- color is one of: optimal (orange), medium (yellow), easy (green), trivial (grey).
function Compat.ReadTradeSkill()
  if not GetTradeSkillLine or not GetNumTradeSkills then return nil end
  local prof, rank, maxRank = GetTradeSkillLine()
  if not prof or prof == "UNKNOWN" then return nil end
  if ExpandTradeSkillSubClass then pcall(ExpandTradeSkillSubClass, 0) end
  local list = {}
  for i = 1, GetNumTradeSkills() do
    local name, color = GetTradeSkillInfo(i)
    if name and color ~= "header" then
      local r = { name = name, color = color, reagents = {} }
      r.output = GL:ItemIDFromLink(GetTradeSkillItemLink(i))
      if GetTradeSkillNumMade then
        local lo, hi = GetTradeSkillNumMade(i)
        r.made = ((lo or 1) + (hi or lo or 1)) / 2
      end
      for j = 1, (GetTradeSkillNumReagents(i) or 0) do
        local rname, _, count = GetTradeSkillReagentInfo(i, j)
        local id = GL:ItemIDFromLink(GetTradeSkillReagentItemLink(i, j))
        if rname and count then
          table.insert(r.reagents, { id = id, name = rname, count = count })
        end
      end
      table.insert(list, r)
    end
  end
  return prof, rank, maxRank, list
end

-- Classic Enchanting lives in the separate "Craft" window.
function Compat.ReadCraft()
  if not GetCraftDisplaySkillLine or not GetNumCrafts then return nil end
  local prof, rank, maxRank = GetCraftDisplaySkillLine()
  if not prof or not rank or rank == 0 then return nil end -- hunter beast training has no rank
  if ExpandCraftSkillLine then pcall(ExpandCraftSkillLine, 0) end
  local list = {}
  for i = 1, GetNumCrafts() do
    local name, _, color = GetCraftInfo(i)
    if name and color ~= "header" then
      local r = { name = name, color = color, reagents = {}, isEnchant = true, made = 1 }
      r.output = GL:ItemIDFromLink(GetCraftItemLink and GetCraftItemLink(i))
      if r.output then r.isEnchant = false end -- wands, rods and oils are real items
      for j = 1, (GetCraftNumReagents(i) or 0) do
        local rname, _, count = GetCraftReagentInfo(i, j)
        local id = GL:ItemIDFromLink(GetCraftReagentItemLink(i, j))
        if rname and count then
          table.insert(r.reagents, { id = id, name = rname, count = count })
        end
      end
      table.insert(list, r)
    end
  end
  return prof, rank, maxRank, list
end

-- Profession skill levels from the character's skill list.
GL.PROFESSIONS = {
  Alchemy = true, Blacksmithing = true, Enchanting = true, Engineering = true,
  Leatherworking = true, Tailoring = true, Cooking = true, ["First Aid"] = true,
  Mining = true, Herbalism = true, Skinning = true, Fishing = true, Jewelcrafting = true,
}
GL.CRAFTING = {
  Alchemy = true, Blacksmithing = true, Enchanting = true, Engineering = true,
  Leatherworking = true, Tailoring = true, Cooking = true, ["First Aid"] = true,
  Mining = true, Jewelcrafting = true,
}

function Compat.ReadSkillLines()
  local out = {}
  if not GetNumSkillLines then return out end

  -- The skill list only reports skills sitting under an EXPANDED header. If your
  -- Trade Skills header is collapsed - which it is by default - professions are
  -- invisible to this API and the addon sees none. Expand everything, read, then
  -- put back exactly the headers that were collapsed.
  local wasCollapsed = {}
  if ExpandSkillHeader then
    for i = 1, GetNumSkillLines() do
      local name, isHeader, isExpanded = GetSkillLineInfo(i)
      if isHeader and name and not isExpanded then wasCollapsed[name] = true end
    end
    if next(wasCollapsed) then ExpandSkillHeader(0) end
  end

  for i = 1, GetNumSkillLines() do
    local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
    if name and not isHeader and GL.PROFESSIONS[name] then
      out[name] = { rank = rank, max = maxRank }
    end
  end

  if next(wasCollapsed) and CollapseSkillHeader then
    for i = GetNumSkillLines(), 1, -1 do
      local name, isHeader = GetSkillLineInfo(i)
      if isHeader and name and wasCollapsed[name] then CollapseSkillHeader(i) end
    end
  end
  return out
end

-- ---------------------------------------------------------------- auction house
function Compat.AHOpen()
  if AuctionHouseFrame and AuctionHouseFrame:IsShown() then return true end
  if AuctionFrame and AuctionFrame:IsShown() then return true end
  return false
end

-- Puts an item into the Blizzard AH search so you can buy it with your own click.
function Compat.AHSearch(name)
  if not name then return false end
  -- Modern auction house
  if AuctionHouseFrame and AuctionHouseFrame:IsShown() and AuctionHouseFrame.SearchBar then
    local bar = AuctionHouseFrame.SearchBar
    local ok = pcall(function()
      if bar.SearchBox then bar.SearchBox:SetText(name) end
      if bar.StartSearch then bar:StartSearch() end
    end)
    return ok
  end
  -- Classic auction house
  if AuctionFrame and AuctionFrame:IsShown() then
    if AuctionFrameTab1 and AuctionFrame.selectedTab ~= 1 then pcall(AuctionFrameTab1.Click, AuctionFrameTab1) end
    if BrowseName then BrowseName:SetText(name) end
    if AuctionFrameBrowse_Search then
      return pcall(AuctionFrameBrowse_Search)
    elseif QueryAuctionItems then
      return pcall(QueryAuctionItems, name)
    end
  end
  return false
end

-- Reads whatever the Blizzard AH is showing right now and remembers the lowest price.
local function rememberLive(id, unit)
  if not id or not unit or unit <= 0 then return end
  local live = GL.db.live
  local e = live[id]
  local now = time()
  if not e or now - e.ts > 120 or unit < e.min then
    live[id] = { min = unit, ts = now }
  end
end

local function readClassicList()
  if not GetNumAuctionItems then return end
  local n = GetNumAuctionItems("list") or 0
  for i = 1, n do
    local _, _, count, _, _, _, _, _, _, buyout = GetAuctionItemInfo("list", i)
    local id = GL:ItemIDFromLink(GetAuctionItemLink("list", i))
    if buyout and buyout > 0 and count and count > 0 then rememberLive(id, buyout / count) end
  end
  GL:Fire("LIVE_PRICES")
end

local function readCommodity(itemID)
  if not (C_AuctionHouse and C_AuctionHouse.GetNumCommoditySearchResults) then return end
  local best
  for i = 1, (C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0) do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice and (not best or r.unitPrice < best) then best = r.unitPrice end
  end
  rememberLive(itemID, best)
  GL:Fire("LIVE_PRICES")
end

local function readItemResults(itemKey)
  if not (C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults) or not itemKey then return end
  local best
  for i = 1, (C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0) do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount and (not best or r.buyoutAmount < best) then best = r.buyoutAmount end
  end
  rememberLive(itemKey.itemID, best)
  GL:Fire("LIVE_PRICES")
end

GL:On("PLAYER_LOGIN", function()
  if GetNumAuctionItems then
    GL:On("AUCTION_ITEM_LIST_UPDATE", function() GL:Debounce("ahlist", 0.3, readClassicList) end)
  end
  if C_AuctionHouse then
    GL:On("COMMODITY_SEARCH_RESULTS_UPDATED", readCommodity)
    GL:On("ITEM_SEARCH_RESULTS_UPDATED", readItemResults)
  end
end)
