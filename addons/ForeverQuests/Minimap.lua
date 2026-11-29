-- Dots on the minimap: the tracked quests' spawns within the minimap's view
-- radius, placed from the player's position on the current zone map and
-- turned with the minimap when it rotates. Under them the trails of the
-- creatures that walk.

local _, ns = ...

local DOT_SIZE = 8
local TURN_IN_SIZE = 18
local CELL = 14 -- dots of one quest closer than this (pixels) merge
local INTERVAL = 0.03 -- seconds between position updates
local EDGE = 0.92 -- keep dots off the round frame's rim

local layer, pool
local trailPainter
local trailSegments = { n = 0 }
local mapID, paths, mapWidth, mapHeight
local clustered, clusteredCell, clusteredAt = {}, nil, nil -- merged dots, for which cell size and state of the dots
ns.dotsVersion = 0 -- goes up when the dots change: a rebuild, or work on them done
local elapsedSince = 0

function ns.ResetMinimap()
	mapID = nil
	ns.dotsVersion = ns.dotsVersion + 1
end

local function Update()
	pool:Begin()
	local current = ns.ready and C_Map.GetBestMapForUnit("player")
	if current ~= mapID then
		mapID = current
		clusteredAt = nil
		paths = ns.PathsOn(mapID)
		mapWidth, mapHeight = 0, 0
		if mapID then
			mapWidth, mapHeight = C_Map.GetMapWorldSize(mapID)
			mapWidth, mapHeight = mapWidth or 0, mapHeight or 0
		end
	end
	local position = mapID and mapWidth > 0 and C_Map.GetPlayerMapPosition(mapID, "player")
	local half = Minimap:GetWidth() / 2
	trailSegments.n = 0
	if position then
		local px, py = position:GetXY()
		local radius = C_Minimap.GetViewRadius()
		local limit = (radius * EDGE) ^ 2
		-- Merge on a grid fixed to the map, so merged dots hold still while
		-- you move; it only changes when the zoom does.
		local cell = CELL * radius / half
		if clusteredAt ~= ns.dotsVersion or clusteredCell ~= cell then
			clusteredAt, clusteredCell = ns.dotsVersion, cell
			clustered = ns.Dots(mapID, cell / mapWidth, cell / mapHeight, "minimap")
		end
		local rotates = GetCVarBool("rotateMinimap") and not C_Minimap.IsRotateMinimapIgnored()
		local facing = rotates and GetPlayerFacing() or nil
		local cos, sin = 1, 0
		if facing then
			cos, sin = math.cos(facing), math.sin(facing)
		end
		if radius > 0 and (facing or not rotates) then
			for _, point in ipairs(clustered) do
				local east = (point.x - px) * mapWidth -- yards
				local north = (py - point.y) * mapHeight
				local x, y = east, north
				if facing then
					-- Facing is counter-clockwise from north; the rotating
					-- minimap keeps the facing direction pointing up.
					x, y = east * cos + north * sin, north * cos - east * sin
				end
				if x * x + y * y < limit then
					local dot = pool:Acquire(point)
					-- Turn-in markers above the dots and other addons' icons.
					dot:SetFrameLevel(layer:GetFrameLevel() + (point.target.turnIn and 10 or 1))
					dot:ClearAllPoints()
					dot:SetPoint("CENTER", layer, "CENTER", x / radius * half, y / radius * half)
				end
			end
			if #paths > 0 then
				ns.Trail.OnMinimap(paths, px, py, mapWidth, mapHeight, radius, half, cos, sin, trailSegments)
			end
		end
	end
	pool:Finish()
	-- With nothing to draw this hides what the last redraw left.
	ns.Trail.Draw(trailPainter, layer, "CENTER", trailSegments, 1, ns.Trail.Circle, half * EDGE)
end

local function OnUpdate(_, elapsed)
	elapsedSince = elapsedSince + elapsed
	if elapsedSince >= INTERVAL then
		elapsedSince = 0
		Update()
	end
end

function ns.SetUpMinimap()
	if layer or not Minimap then
		return
	end
	layer = CreateFrame("Frame", nil, Minimap)
	layer:SetAllPoints()
	layer:SetFrameLevel(Minimap:GetFrameLevel() + 5)
	pool = ns.DotPool(layer, DOT_SIZE, TURN_IN_SIZE, true)
	trailPainter = ns.Trail.New(layer)
	layer:SetScript("OnUpdate", OnUpdate)
end
