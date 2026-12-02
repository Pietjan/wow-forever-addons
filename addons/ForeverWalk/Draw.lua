-- Routes and farming loops on the world map (while it shows their zone)
-- and on the minimap. A drawing is { map = uiMapID, paths = { { points =
-- { x, y, ... } (0-1 on that map), color = { r, g, b } }, ... }, stops },
-- or for a walk across zones { legs = { { map, paths }, ... } }: each leg
-- on its own zone's map.

local _, ns = ...

local INTERVAL = 0.03 -- seconds between minimap redraws
local EDGE = 0.92 -- keep dots off the minimap's rim
local STOP_SIZE = 9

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
		d.legs = d.legs or { { map = d.map, paths = d.paths, stops = d.stops } }
		for _, leg in ipairs(d.legs) do
			for _, path in ipairs(leg.paths) do
				bounds(path)
			end
		end
	end
	ns.RefreshWorldMap()
end

function ns.Drawing()
	return drawing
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

function ns.RefreshWorldMap()
	if not mapLayer then
		return
	end
	local shown = WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()
	mapSegments.n = 0
	local stops = 0
	local leg
	for _, l in ipairs(drawing and drawing.legs or {}) do
		if l.map == shown then
			leg = l
		end
	end
	if leg then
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

-- The leg to show on the minimap: the one of the zone the player is in,
-- else the first whose map places the player.
local function minimapLeg()
	if not drawing then
		return nil
	end
	local here = C_Map.GetBestMapForUnit("player")
	local first
	for _, leg in ipairs(drawing.legs) do
		local position = C_Map.GetPlayerMapPosition(leg.map, "player")
		if position then
			if leg.map == here then
				return leg, position
			end
			first = first or { leg, position }
		end
	end
	if first then
		return first[1], first[2]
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
