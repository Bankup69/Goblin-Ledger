-- Inventory: remembers bags, bank and mailbox for every character you log into.
local _, GL = ...
local Inv = {}
GL.Inventory = Inv

local BANK = BANK_CONTAINER or -1
local NUM_BAGS = NUM_BAG_SLOTS or 4
local NUM_BANK_BAGS = NUM_BANKBAGSLOTS or 6

local function scan(bags)
  local out = {}
  for _, bag in ipairs(bags) do
    for slot = 1, GL.Compat.NumSlots(bag) do
      local id, count = GL.Compat.SlotItem(bag, slot)
      if id then out[id] = (out[id] or 0) + (count or 1) end
    end
  end
  return out
end

function Inv:ScanBags()
  local bags = {}
  for b = 0, NUM_BAGS do bags[#bags + 1] = b end
  GL:Char().bags = scan(bags)
  GL:Char().money = GetMoney()
  GL:Fire("INVENTORY")
end

local bankOpen = false
function Inv:ScanBank()
  if not bankOpen then return end
  local bags = { BANK }
  for b = NUM_BAGS + 1, NUM_BAGS + NUM_BANK_BAGS do bags[#bags + 1] = b end
  GL:Char().bank = scan(bags)
  GL:Char().bankSeen = time()
  GL:Fire("INVENTORY")
end

function Inv:ScanMail()
  if not GetInboxNumItems then return end
  local out = {}
  local maxAttach = ATTACHMENTS_MAX_RECEIVE or 12
  for i = 1, GetInboxNumItems() do
    for a = 1, maxAttach do
      local name, id, _, count = GetInboxItem(i, a)
      if type(id) ~= "number" then
        id = GL:ItemIDFromLink(GetInboxItemLink and GetInboxItemLink(i, a))
      end
      if id then
        out[id] = (out[id] or 0) + (count or 1)
        GL.Prices:RememberName(name, id)
      end
    end
  end
  GL:Char().mail = out
  GL:Fire("INVENTORY")
end

-- Where an item is across your characters.
-- Returns total and a list of { char=, where=, count= } (current char first).
function Inv:Where(id, opts)
  opts = opts or {}
  local s = GL.db.settings
  local list, total = {}, 0
  local function add(charKey, where, count)
    if count and count > 0 then
      list[#list + 1] = { char = charKey, where = where, count = count, mine = charKey == GL.charKey }
      total = total + count
    end
  end
  for key, c in pairs(GL.db.chars) do
    local mine = key == GL.charKey
    if mine or (s.useAlts and not opts.onlyMine) then
      add(key, "bags", c.bags and c.bags[id])
      if s.useBank then add(key, "bank", c.bank and c.bank[id]) end
      if s.useMail then add(key, "mail", c.mail and c.mail[id]) end
    end
  end
  table.sort(list, function(a, b)
    if a.mine ~= b.mine then return a.mine end
    return a.count > b.count
  end)
  return total, list
end

function Inv:WhereText(list, max)
  local parts = {}
  for i, e in ipairs(list) do
    if max and i > max then
      parts[#parts + 1] = "..."
      break
    end
    local who = e.mine and "you" or GL:ShortName(e.char)
    parts[#parts + 1] = string.format("%d %s (%s)", e.count, who, e.where)
  end
  return table.concat(parts, ", ")
end

GL:On("PLAYER_LOGIN", function()
  Inv:ScanBags()
end)
GL:On("PLAYER_MONEY", function() GL:Char().money = GetMoney() GL:Fire("INVENTORY") end)
GL:On("BAG_UPDATE", function()
  GL:Debounce("bags", 0.5, function() Inv:ScanBags(); Inv:ScanBank() end)
end)
GL:On("BANKFRAME_OPENED", function()
  bankOpen = true
  Inv:ScanBank()
end)
GL:On("BANKFRAME_CLOSED", function() bankOpen = false end)
GL:On("PLAYERBANKSLOTS_CHANGED", function()
  GL:Debounce("bank", 0.5, function() Inv:ScanBank() end)
end)
GL:On("MAIL_INBOX_UPDATE", function()
  GL:Debounce("mail", 0.5, function() Inv:ScanMail() end)
end)
