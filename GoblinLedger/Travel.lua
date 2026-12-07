-- Travel: where an NPC is (zone + map coordinates), how long it takes to get there
-- from where you're standing, and the quickest way (ride, or fly then ride).
local _, GL = ...
local T = {}
GL.Travel = T

local CONTINENT_MAP = { [0] = 1415, [1] = 1414 } -- Eastern Kingdoms, Kalimdor
local CONTINENT_NAME = { [0] = "Eastern Kingdoms", [1] = "Kalimdor" }
local FLY_SPEED, FLY_DETOUR = 30, 1.3 -- yards/sec, flight paths aren't straight
local CROSSING_MIN = 7                 -- boat / tram / zeppelin, minutes

-- ---------------------------------------------------------------- positions
-- World position of the player in the database's (x, y) convention.
function T:PlayerWorld()
  if not UnitPosition then return nil end
  local a, b, _, inst = UnitPosition("player")
  if not a or (inst ~= 0 and inst ~= 1) then return nil end
  if GL.db.coordSwap then return inst, b, a end
  return inst, a, b
end

local function dist(x1, y1, x2, y2)
  local dx, dy = x1 - x2, y1 - y2
  return math.sqrt(dx * dx + dy * dy)
end

local function npcIDFromGUID(guid)
  if not guid then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind == "Creature" then return tonumber(id) end
end

-- Standing next to a known NPC tells us how the game's coordinates line up with
-- the database. Done once, automatically, the first time you talk to a vendor or trainer.
function T:Calibrate()
  if GL.db.coordCalibrated or not UnitPosition then return end
  local npc = GL.Recipes:NPC(npcIDFromGUID(UnitGUID("npc")))
  if not npc then return end
  local a, b, _, inst = UnitPosition("player")
  if not a or inst ~= npc.continent then return end
  if dist(a, b, npc.x, npc.y) < 60 then
    GL.db.coordSwap, GL.db.coordCalibrated = false, true
  elseif dist(b, a, npc.x, npc.y) < 60 then
    GL.db.coordSwap, GL.db.coordCalibrated = true, true
  end
end

-- Zone name and map % for an NPC (cached). Needs the modern map API; falls back to continent.
local whereCache = {}
function T:Where(npc)
  if whereCache[npc.id] ~= nil then return unpack(whereCache[npc.id]) end
  local result = { CONTINENT_NAME[npc.continent] or "?" }
  if C_Map and C_Map.GetMapPosFromWorldPos and CreateVector2D and UnitPosition then
    pcall(function()
      local contMap = CONTINENT_MAP[npc.continent]
      -- Which order does the map API want? Test with the player's own position.
      if GL.db.vecSwap == nil then
        local a, b, _, inst = UnitPosition("player")
        local here = C_Map.GetPlayerMapPosition(CONTINENT_MAP[inst] or 0, "player")
        if a and here then
          local hx, hy = here:GetXY()
          local _, p1 = C_Map.GetMapPosFromWorldPos(inst, CreateVector2D(a, b), CONTINENT_MAP[inst])
          if p1 then
            local x1, y1 = p1:GetXY()
            GL.db.vecSwap = math.abs(x1 - hx) + math.abs(y1 - hy) > 0.01
          end
        end
      end
      -- database (x, y) -> UnitPosition order -> map API order
      local a, b = npc.x, npc.y
      if GL.db.coordSwap then a, b = b, a end
      local vec = GL.db.vecSwap and CreateVector2D(b, a) or CreateVector2D(a, b)
      local _, cpos = C_Map.GetMapPosFromWorldPos(npc.continent, vec, contMap)
      if not cpos then return end
      local info = C_Map.GetMapInfoAtPosition(contMap, cpos:GetXY())
      if info and info.mapID then
        local _, zpos = C_Map.GetMapPosFromWorldPos(npc.continent, vec, info.mapID)
        if zpos then
          local zx, zy = zpos:GetXY()
          result = { info.name, info.mapID, math.floor(zx * 1000) / 10, math.floor(zy * 1000) / 10 }
        else
          result = { info.name, info.mapID }
        end
      end
    end)
  end
  whereCache[npc.id] = result
  return unpack(result)
end

function T:WhereText(npc)
  local zone, _, x, y = self:Where(npc)
  if x then return string.format("%s (%.0f, %.0f)", zone, x, y) end
  return zone
end

-- ---------------------------------------------------------------- routes
local function mySide() return UnitFactionGroup("player") == "Horde" and "H" or "A" end
function T:Friendly(npc) return npc.side == "N" or npc.side == mySide() end

local function nearestTaxi(cont, x, y)
  local best, bestD
  local side = mySide()
  for _, t in ipairs(GL.Recipes:Taxis()) do
    if t[1] == cont and (t[5] == side or t[5] == "N") then
      local d = dist(x, y, t[2], t[3])
      if not bestD or d < bestD then best, bestD = t, d end
    end
  end
  return best, bestD
end

local function rideSpeed() return (UnitLevel("player") or 1) >= 40 and 10.5 or 7 end

-- Returns minutes (number or nil if unknown) and a short "how to get there".
function T:Route(npc)
  if not npc.continent or npc.continent < 0 then return nil, "location not in the database" end
  local cont, px, py = self:PlayerWorld()
  if not cont then return nil, "travel time unknown here" end
  local speed = rideSpeed()
  local taxiB, dB = nearestTaxi(npc.continent, npc.x, npc.y)
  if cont == npc.continent then
    local d = dist(px, py, npc.x, npc.y)
    local ride = d / speed / 60
    local best, how = ride, string.format("ride %d yd", d)
    local taxiA, dA = nearestTaxi(cont, px, py)
    if taxiA and taxiB and taxiA ~= taxiB then
      local fly = dA / speed / 60 + dist(taxiA[2], taxiA[3], taxiB[2], taxiB[3]) * FLY_DETOUR / FLY_SPEED / 60
        + dB / speed / 60 + 0.5
      if fly < best then
        best = fly
        how = string.format("fly %s to %s, ride %d yd", taxiA[4]:match("^[^,]+") or taxiA[4],
          taxiB[4]:match("^[^,]+") or taxiB[4], dB)
      end
    end
    return math.max(1, math.floor(best + 0.5)), how
  end
  local mins = CROSSING_MIN + 3 + (dB and dB / speed / 60 or 2)
  local how = "other continent: boat/tram/zeppelin over"
  if taxiB then how = how .. string.format(", fly to %s, ride %d yd", taxiB[4]:match("^[^,]+") or taxiB[4], dB) end
  return math.floor(mins + 0.5), how .. " (or hearth if your home is there)"
end

-- Cheapest-to-reach friendly NPC from a list of ids (negative id = limited stock vendor).
function T:Nearest(ids)
  local best, bestMin, bestHow, limited
  for _, raw in ipairs(ids or {}) do
    local npc = GL.Recipes:NPC(math.abs(raw))
    if npc and self:Friendly(npc) then
      local m, how = self:Route(npc)
      local score = m or 999
      if not bestMin or score < bestMin then best, bestMin, bestHow, limited = npc, score, how, raw < 0 end
    end
  end
  if best then return best, bestMin ~= 999 and bestMin or nil, bestHow, limited end
end

function T:TimeCost(minutes)
  local s = GL.db.settings
  return ((minutes or s.fetchMinutes) / 60) * s.goldPerHour * 10000
end

-- ---------------------------------------------------------------- waypoints
function T:Waypoint(npc)
  local zone, mapID, x, y = self:Where(npc)
  local label = npc.name .. (npc.title ~= "" and (" <" .. npc.title .. ">") or "")
  if mapID and x then
    if TomTom and TomTom.AddWaypoint then
      TomTom:AddWaypoint(mapID, x / 100, y / 100, { title = label })
      GL:Print("TomTom arrow set: " .. label .. " - " .. zone)
      return
    end
    if C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
      local ok = pcall(function()
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
      end)
      if ok then GL:Print("Map pin set: " .. label .. " - " .. zone .. string.format(" (%.1f, %.1f)", x, y)) return end
    end
  end
  GL:Print(label .. " - " .. self:WhereText(npc) .. ". Install TomTom for an arrow.")
end

GL:On("MERCHANT_SHOW", function() T:Calibrate() end)
GL:On("TRAINER_SHOW", function() T:Calibrate() end)
GL:On("GOSSIP_SHOW", function() T:Calibrate() end)
