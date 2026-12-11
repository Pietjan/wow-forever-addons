-- Routes and farming loops on the world map and the minimap. A drawing
-- is { paths = { { continent, points = { wx, wy, ... } (world X, Y), color =
-- { r, g, b } }, ... }, stops = { { continent, wx, wy }, ... } }: lines in
-- the world, shown on whichever zone map with walk data is looked at (a
-- route through three zones shows on each of their maps, as far as each
-- map reaches) and on the minimap by the map the player is on.

local _, ns = ...

local INTERVAL = 0.03 -- seconds between minimap redraws
local EDGE = 0.92 -- keep dots off the minimap's rim
local STOP_SIZE = 9
local MARGIN = 300 -- yards past a map's edge a line is kept for it (the minimap looks that far)

local drawing -- what is drawn, or nil
local mapCanvas, mapLayer, mapPainter
local miniLayer, miniPainter
local mapSegments, miniSegments = { n = 0 }, { n = 0 }
local stopPool = {}
local elapsedSince = 0

-- Bounds per path, for skipping it on the minimap.
local function bounds(path)
	local p = path.points
	local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
	for i = 1, #p - 1, 2 do
		minX, maxX = math.min(minX, p[i]), math.max(maxX, p[i])
		minY, maxY = math.min(minY, p[i + 1]), math.max(maxY, p[i + 1])
	end
	path.minX, path.maxX, path.minY, path.maxY = minX, maxX, minY, maxY
end

function ns.Show(d)
	drawing = d
	if d then
		d.paths, d.stops, d.legs = d.paths or {}, d.stops or {}, {}
	end
	ns.RefreshWorldMap()
end

function ns.Drawing()
	return drawing
end

-- The runs of a world line (X, Y, ...) that come onto a map (its box in the
-- world: top, left, w, h) or within MARGIN yards of it, as paths on that
-- map (0-1, further off it), each with the step in and the step out.
local function runsOn(src, top, left, w, h, color, out)
	local mx, my = MARGIN / w, MARGIN / h
	local run, px, py
	for i = 1, #src - 1, 2 do
		local x, y = (left - src[i + 1]) / w, (top - src[i]) / h
		if x >= -mx and x <= 1 + mx and y >= -my and y <= 1 + my then
			if not run then
				run = {}
				if px then
					run[1], run[2] = px, py
				end
			end
			run[#run + 1], run[#run + 2] = x, y
		elseif run then
			run[#run + 1], run[#run + 2] = x, y
			out[#out + 1] = { points = run, color = color }
			run = nil
		end
		px, py = x, y
	end
	if run then
		out[#out + 1] = { points = run, color = color }
	end
end

-- ns.LegOn gives the drawing as it lies on a zone map with walk data:
-- { map, paths = { { points = { x, y, ... } (0-1 on that map, further off
-- it), color } }, stops = { { x, y } } }, or nil when none of it comes onto
-- that map (or the map has no walk data: its box in the world is the
-- data's). Worked out once a map.
function ns.LegOn(map)
	if not (drawing and map) then
		return nil
	end
	local leg = drawing.legs[map]
	if leg == nil then
		leg = false
		local raw = ns.walk and ns.walk[map]
		if raw and type(raw.top) == "number" and type(raw.left) == "number" and type(raw.w) == "number" and type(raw.h) == "number" and raw.w > 0 and raw.h > 0 then
			local top, left, w, h = raw.top, raw.left, raw.w, raw.h
			local paths, stops = {}, {}
			for _, p in ipairs(drawing.paths) do
				if p.continent == raw.continent then
					runsOn(p.points, top, left, w, h, p.color, paths)
				end
			end
			for _, path in ipairs(paths) do
				bounds(path)
			end
			for _, s in ipairs(drawing.stops) do
				if s.continent == raw.continent then
					local x, y = (left - s.wy) / w, (top - s.wx) / h
					if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
						stops[#stops + 1] = { x = x, y = y }
					end
				end
			end
			if #paths > 0 or #stops > 0 then
				leg = { map = map, paths = paths, stops = stops }
			end
		end
		drawing.legs[map] = leg
	end
	return leg or nil
end

local function stopDot(i)
	local dot = stopPool[i]
	if not dot then
		dot = mapLayer:CreateTexture(nil, "OVERLAY", nil, 7)
		dot:SetTexture("Interface\\AddOns\\ForeverWalk\\trail")
		stopPool[i] = dot
	end
	return dot
end

-- The level of the line's layer on the map: over the explored-area art and
-- the fog, which the game draws as pins (its pin levels start at 2000 and
-- are handed out as pins appear, so it is asked each time), and under the
-- map's icons: the level ForeverGuide's route is on. Seen in game
-- 2026-12-11: two levels over the canvas, the line showed only where a zone
-- map has no explored-area art. The old level where the game does not say.
local function layerLevel()
	local ok, level = pcall(function()
		return WorldMapFrame:GetPinFrameLevelsManager():GetValidFrameLevel("PIN_FRAME_LEVEL_MAP_HIGHLIGHT")
	end)
	if ok and type(level) == "number" then
		return level
	end
	return mapCanvas:GetFrameLevel() + 2
end

function ns.RefreshWorldMap()
	if not mapLayer then
		return
	end
	local shown = WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()
	mapSegments.n = 0
	local stops = 0
	local leg = shown and ns.LegOn(shown)
	if leg then
		mapLayer:SetFrameLevel(layerLevel())
		local width, height = mapCanvas:GetSize()
		ns.Trail.OnCanvas(leg.paths, width, height, mapSegments)
		local scale = WorldMapFrame:GetCanvasScale()
		local unit = 1 / (scale > 0 and scale or 1)
		for _, s in ipairs(leg.stops or {}) do
			stops = stops + 1
			local dot = stopDot(stops)
			dot:SetSize(STOP_SIZE * unit, STOP_SIZE * unit)
			dot:SetVertexColor(1, 1, 1)
			dot:ClearAllPoints()
			dot:SetPoint("CENTER", mapCanvas, "TOPLEFT", s.x * width, -s.y * height)
			dot:Show()
		end
		mapLayer:Show()
		ns.Trail.Draw(mapPainter, mapCanvas, "TOPLEFT", mapSegments, unit, ns.Trail.Rect, width, height)
	else
		mapLayer:Hide()
	end
	for i = stops + 1, #stopPool do
		stopPool[i]:Hide()
	end
end

-- The leg to show on the minimap: that of the map the player is on, or
-- of the first map over it that has walk data and places the player.
local function minimapLeg()
	if not drawing then
		return nil
	end
	local id = C_Map.GetBestMapForUnit("player")
	local seen = {}
	for _ = 1, 10 do
		if not id or seen[id] then
			return nil
		end
		seen[id] = true
		if ns.walk and ns.walk[id] then
			local position = C_Map.GetPlayerMapPosition(id, "player")
			local leg = position and ns.LegOn(id)
			if leg then
				return leg, position
			end
		end
		local info = C_Map.GetMapInfo(id)
		id = info and info.parentMapID ~= 0 and info.parentMapID or nil
	end
end

local function UpdateMinimap()
	miniSegments.n = 0
	local half = Minimap:GetWidth() / 2
	local leg, position = minimapLeg()
	if position then
		local w, h = C_Map.GetMapWorldSize(leg.map)
		local radius = C_Minimap.GetViewRadius()
		local rotates = GetCVarBool("rotateMinimap") and not C_Minimap.IsRotateMinimapIgnored()
		local facing = rotates and GetPlayerFacing() or nil
		local cos, sin = 1, 0
		if facing then
			cos, sin = math.cos(facing), math.sin(facing)
		end
		if w and w > 0 and radius and radius > 0 and (facing or not rotates) then
			local px, py = position:GetXY()
			ns.Trail.OnMinimap(leg.paths, px, py, w, h, radius, half, cos, sin, miniSegments)
		end
	end
	-- With nothing to draw this hides what the last redraw left.
	ns.Trail.Draw(miniPainter, miniLayer, "CENTER", miniSegments, 1, ns.Trail.Circle, half * EDGE)
end

function ns.SetUpDrawing()
	if WorldMapFrame and not mapLayer then
		mapCanvas = WorldMapFrame:GetCanvas()
		mapLayer = CreateFrame("Frame", nil, mapCanvas)
		mapLayer:SetAllPoints()
		mapLayer:SetFrameLevel(mapCanvas:GetFrameLevel() + 2)
		mapLayer:Hide()
		mapPainter = ns.Trail.New(mapLayer)
		hooksecurefunc(WorldMapFrame, "OnMapChanged", ns.RefreshWorldMap)
		hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", ns.RefreshWorldMap)
		hooksecurefunc(WorldMapFrame, "OnCanvasSizeChanged", ns.RefreshWorldMap)
		WorldMapFrame:HookScript("OnShow", ns.RefreshWorldMap)
	end
	if Minimap and not miniLayer then
		miniLayer = CreateFrame("Frame", nil, Minimap)
		miniLayer:SetAllPoints()
		miniLayer:SetFrameLevel(Minimap:GetFrameLevel() + 5)
		miniPainter = ns.Trail.New(miniLayer)
		miniLayer:SetScript("OnUpdate", function(_, elapsed)
			elapsedSince = elapsedSince + elapsed
			if elapsedSince >= INTERVAL then
				elapsedSince = 0
				UpdateMinimap()
			end
		end)
	end
end
