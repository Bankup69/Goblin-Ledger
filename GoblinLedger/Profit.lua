-- Profit: what each craft costs, what it sells for, and how fast it sells.
local _, GL = ...
local Profit = {}
GL.Profit = Profit

-- Cost of one craft's reagents. Returns cost (nil if any price is unknown), missing names.
function Profit:Cost(r, owned)
  local reagents = GL.Recipes:Reagents(r)
  if not reagents or #reagents == 0 then return nil, { "reagents unknown" } end
  local total, missing = 0, {}
  for _, rg in ipairs(reagents) do
    local id = rg.id or GL.Prices:IdByName(rg.name)
    local unit = id and GL.Prices:Buy(id)
    if owned and id and owned[id] and owned[id] > 0 then
      local use = math.min(owned[id], rg.count)
      owned[id] = owned[id] - use
      total = total + (unit or 0) * (rg.count - use)
    elseif unit then
      total = total + unit * rg.count
    else
      missing[#missing + 1] = rg.name
    end
  end
  if #missing > 0 then return nil, missing end
  return total, missing
end

-- Which characters/professions to include.
function Profit:Scope()
  local s = GL.db.settings
  local scope = {}
  for key, c in pairs(GL.db.chars) do
    if not s.ownProfsOnly or key == GL.charKey then
      for prof, list in pairs(c.known or {}) do
        for rkey in pairs(list) do
          scope[rkey] = scope[rkey] or {}
          scope[rkey][#scope[rkey] + 1] = key
        end
      end
    end
  end
  return scope
end

function Profit:Rows(filter)
  filter = filter or {}
  local s = GL.db.settings
  local rows = {}
  for rkey, crafters in pairs(self:Scope()) do
    local r = GL.Recipes:Get(rkey)
    if r and (not filter.prof or filter.prof == r.prof) and not r.isEnchant and r.output then
      local cost, missing = self:Cost(r)
      local each = GL.Prices:Sell(r.output)
      local value = each and each * (r.made or 1)
      local rec = GL.Prices:Get(r.output)
      local sold = rec and rec.soldPerDay or 0
      local profit = (cost and value) and (value - cost) or nil
      local keep = true
      if s.minSold > 0 and sold < s.minSold then keep = false end
      if s.hideUnprofitable and (not profit or profit <= 0) then keep = false end
      if filter.search and filter.search ~= "" and not r.name:lower():find(filter.search:lower(), 1, true) then
        keep = false
      end
      if keep then
        rows[#rows + 1] = {
          key = rkey, recipe = r, name = r.name, prof = r.prof, output = r.output,
          cost = cost, value = value, profit = profit, missing = missing,
          margin = (profit and cost and cost > 0) and (profit / cost * 100) or nil,
          sold = sold, sellTime = rec and rec.priceyHour or -1, crafters = crafters,
        }
      end
    end
  end
  local sort = filter.sort or "profit"
  table.sort(rows, function(a, b)
    local x, y = a[sort], b[sort]
    if sort == "name" then return a.name < b.name end
    if x == nil and y == nil then return a.name < b.name end
    if x == nil then return false end
    if y == nil then return true end
    if x == y then return a.name < b.name end
    return x > y
  end)
  return rows
end

-- Professions that show up in the profit scope (for the filter button).
function Profit:Professions()
  local seen, list = {}, {}
  for rkey in pairs(self:Scope()) do
    local r = GL.Recipes:Get(rkey)
    if r and not seen[r.prof] then
      seen[r.prof] = true
      list[#list + 1] = r.prof
    end
  end
  table.sort(list)
  return list
end
