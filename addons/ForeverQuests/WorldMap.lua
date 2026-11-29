-- Dots on the world map, for zone-sized maps and smaller, and under them
-- the trails of the creatures that walk.
--
-- The dots are our own frames on the map canvas; we hook Blizzard's map
-- methods for when to redraw instead of registering a data provider, so
-- nothing of ours runs inside the map's own (secure) provider loops.

local _, ns = ...

local DOT_SIZE = 8
local TURN_IN_SIZE = 32 -- the game's quest pins draw at 32
local CELL = 15 -- dots of one quest closer than this (screen units) merge
local ZOOM_STEP = 1.2

local pool
local canvas
local hooked = false
local shownMap
local trailLayer, trailPainter
local trailSegments = { n = 0 } -- the trails on the shown map, in canvas units

local function Place(dot)
	local scale = 1 / WorldMapFrame:GetCanvasScale()
	local width, height = canvas:GetSize()
	dot:SetScale(scale)
	dot:ClearAllPoints()
	dot:SetPoint("CENTER", canvas, "TOPLEFT", dot.point.x * width / scale, -dot.point.y * height / scale)
end

local function Layout()
	if not pool then
		return
	end
	for _, dot in pairs(pool.active) do
		Place(dot)
	end
end

-- Dots just above where the quest areas were; turn-in markers where the
-- game keeps its own quest pins, above other addons' map icons.
local function FrameLevel(levelType, fallback)
	local ok, level = pcall(function()
		return WorldMapFrame:GetPinFrameLevelsManager():GetValidFrameLevel(levelType)
	end)
	return ok and level or canvas:GetFrameLevel() + fallback
end

-- The trails stand still, so they are drawn when the map's dots are, not
-- in between. The canvas is scaled with the zoom; sizes stay those on
-- screen.
local function DrawTrails()
	local scale = WorldMapFrame:GetCanvasScale()
	local width, height = canvas:GetSize()
	ns.Trail.Draw(trailPainter, canvas, "TOPLEFT", trailSegments, 1 / (scale > 0 and scale or 1), ns.Trail.Rect, width, height)
end

function ns.RefreshWorldMap()
	if not pool or not WorldMapFrame:IsShown() then
		return
	end
	local mapID = WorldMapFrame:GetMapID()
	if mapID ~= shownMap then
		shownMap = mapID
		pool:Clear()
	end
	pool:Begin()
	trailSegments.n = 0
	local info = mapID and C_Map.GetMapInfo(mapID)
	if ns.ready and info and info.mapType >= Enum.UIMapType.Zone then
		local level = FrameLevel("PIN_FRAME_LEVEL_MAP_HIGHLIGHT", 1)
		local turnInLevel = FrameLevel("PIN_FRAME_LEVEL_ACTIVE_QUEST", 2)
		local width, height = canvas:GetSize()
		-- Trails just under the dots.
		trailLayer:SetFrameLevel(math.max(level - 1, canvas:GetFrameLevel() + 1))
		ns.Trail.OnCanvas(ns.PathsOn(mapID), width, height, trailSegments)
		local scale = WorldMapFrame:GetCanvasScale()
		local points = {}
		if width * scale > 0 and height * scale > 0 then
			-- Zooming goes through many sizes; the dots are merged for a
			-- few of them (steps of a fifth), not for every one.
			local step = ZOOM_STEP ^ math.floor(math.log(scale) / math.log(ZOOM_STEP) + 0.5)
			points = ns.Dots(mapID, CELL / (width * step), CELL / (height * step), "map")
		end
		for _, point in ipairs(points) do
			local dot = pool:Acquire(point)
			dot:SetFrameLevel(point.target.turnIn and turnInLevel or level)
		end
	end
	pool:Finish()
	Layout()
	trailLayer:SetShown(trailSegments.n > 0)
	if trailSegments.n > 0 then
		DrawTrails()
	end
end

-- The game pings a quest when you open its details or click its tracker
-- button; ripple its turn-in markers like the game's own pins did. With
-- objectives = true (a quest the game has no map for) its objective dots
-- ripple instead while it is not complete.
-- The quest log re-opens the open quest on every quest log update, which
-- pings again; ripple once per opening.
local pingedOpen, pingedObjectives

local function PingQuest(_, questID, objectives)
	local open = QuestMapFrame_GetFocusedQuestID and QuestMapFrame_GetFocusedQuestID()
	if open and open == questID then
		if pingedOpen == questID and (pingedObjectives or not objectives) then
			return
		end
		pingedOpen = questID
		pingedObjectives = pingedObjectives or objectives
	end
	C_Timer.After(0, function()
		local complete = C_QuestLog.IsComplete(questID)
		for _, dot in pairs(pool and pool.active or {}) do
			local target = dot.point and dot.point.target
			if dot.wanted and target and target.quest.questID == questID
				and (target.turnIn or (objectives and not complete)) then
				ns.PlayRipple(dot)
			end
		end
	end)
end

-- The map with the most of a quest's points: its turn-in once complete,
-- else its objectives.
local function BestMap(questID)
	local quest = ns.Quest(questID)
	local byMap = C_QuestLog.IsComplete(questID) and quest.turnIns or quest.byMap
	local best, most = nil, 0
	for uiMap, points in pairs(byMap or {}) do
		if #points > most then
			best, most = uiMap, #points
		end
	end
	return best
end

-- Opening a quest's details moves the map to the map the game gives the
-- quest (GetQuestUiMapID); a quest it gives none (0) opens on whatever map
-- is shown. Such a quest opens on the map most of our points are on.
--
-- The game does the switch itself, asked through C_Map.OpenWorldMap. A map
-- set from addon code, or by a GetQuestUiMapID of our own, makes the rest
-- of the game's work on the quest log and the map count as ours, and in a
-- fight the game is then refused the mouse set-up of the pins it places
-- ("Interface action failed because of an AddOn"; the saved error of
-- 2026-11-18 shows that path). Seen in game 2026-11-28: after
-- C_Map.OpenWorldMap the map's own record of its map still reads as the
-- game's.
--
-- When: telling the map of the quest (SetFocusedQuestID) is the first
-- thing the game does to open its details, before it notes which map the
-- quest is on. A switch right then holds. A later one closes the details:
-- the quest log closes them whenever the map changes to another than the
-- one it noted. So these stay as the game has them:
--   - a quest the game gives a map of its own, also one with nothing of
--     the quest on it: the game sets that map again on every quest log
--     update;
--   - a quest opened while details are open on another map;
--   - a quest opened in a fight: whether the game takes the call there is
--     not known.
local chosen = {} -- questID -> true while its details are open on the map we chose
local wentFrom -- { from = the map shown before, to = the one we chose }, while such details are open
local leaving -- wentFrom of the details that just closed, for Back
local switching = false

local function GameHasMap(questID)
	-- With its waypoints and without: the quest log asks either.
	return GetQuestUiMapID(questID) ~= 0 or GetQuestUiMapID(questID, true) ~= 0
end

local function OpenOnOurMap(questID)
	leaving = nil
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	-- Only inside the game's opening of this quest's details, and not for
	-- the opening our own switch sets off.
	if switching or not questID or not details or details.questID ~= questID then
		return
	end
	chosen[questID] = nil
	if not ns.ready or type(GetQuestUiMapID) ~= "function" or not (C_Map and C_Map.OpenWorldMap) then
		return
	end
	local ok, map = pcall(function()
		return not GameHasMap(questID) and BestMap(questID) or nil
	end)
	if not ok or not map then
		return
	end
	local shown = WorldMapFrame:GetMapID()
	if shown ~= map then
		if details.questMapID ~= nil and details.questMapID ~= map then
			return -- details are open: they would close
		end
		if InCombatLockdown and InCombatLockdown() then
			return
		end
		switching = true
		pcall(C_Map.OpenWorldMap, map)
		switching = false
		if WorldMapFrame:GetMapID() ~= map then
			return
		end
		-- Details that stay open over several quests go back to the map
		-- before the first, as the game's own do.
		wentFrom = { from = wentFrom and wentFrom.from or shown, to = map }
	end
	chosen[questID] = true
end

-- Back: the game returns to the map it noted when the details opened,
-- which by then was ours. Go on to the one shown before, unless the map
-- was moved since.
local function BackToTheMapBefore()
	local went = leaving
	leaving = nil
	if not went or not (C_Map and C_Map.OpenWorldMap) or WorldMapFrame:GetMapID() ~= went.to then
		return
	end
	if InCombatLockdown and InCombatLockdown() then
		return
	end
	pcall(C_Map.OpenWorldMap, went.from)
end

function ns.SetUpWorldMap()
	if hooked or not WorldMapFrame then
		return
	end
	hooked = true
	canvas = WorldMapFrame:GetCanvas()
	pool = ns.DotPool(canvas, DOT_SIZE, TURN_IN_SIZE)
	trailLayer = CreateFrame("Frame", nil, canvas)
	trailLayer:SetAllPoints()
	trailLayer:Hide()
	trailPainter = ns.Trail.New(trailLayer)
	hooksecurefunc(WorldMapFrame, "OnMapChanged", ns.RefreshWorldMap)
	-- Zooming changes which dots overlap, so merge again.
	hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", ns.RefreshWorldMap)
	hooksecurefunc(WorldMapFrame, "OnCanvasSizeChanged", ns.RefreshWorldMap)
	WorldMapFrame:HookScript("OnShow", ns.RefreshWorldMap)
	-- Opening a quest's details in the map's quest log focuses it.
	hooksecurefunc(WorldMapFrame, "SetFocusedQuestID", function(_, questID)
		OpenOnOurMap(questID)
		ns.Rebuild()
	end)
	hooksecurefunc(WorldMapFrame, "ClearFocusedQuestID", function()
		pingedOpen, pingedObjectives = nil, nil
		leaving, wentFrom = wentFrom, nil
		ns.Rebuild()
	end)
	-- Hovering a quest in that log highlights it: its title, or the round
	-- icon in front of it. The icon is a button of its own that only tells
	-- the game's highlight manager, as the map's own quest pins do; a pin
	-- under the mouse is not a hover in the log, so only the log's icon
	-- counts. Title and icon are kept apart, since moving from one to the
	-- other may enter the new one before leaving the old.
	local overTitle, overIcon
	local function Hover()
		local questID = overTitle or overIcon
		if ns.hovered ~= questID then
			ns.hovered = questID
			ns.Rebuild()
		end
	end
	hooksecurefunc(WorldMapFrame, "SetHighlightedQuestID", function(_, questID)
		overTitle = questID
		Hover()
	end)
	hooksecurefunc(WorldMapFrame, "ClearHighlightedQuestID", function()
		overTitle = nil
		Hover()
	end)
	EventRegistry:RegisterCallback("SetHighlightedQuestPOI", function(_, questID)
		local contents = QuestScrollFrame and QuestScrollFrame.Contents
		local icon = contents and contents.FindButtonByQuestID and contents:FindButtonByQuestID(questID)
		if icon and icon:IsMouseOver() then
			overIcon = questID
			Hover()
		end
	end, ns)
	EventRegistry:RegisterCallback("ClearHighlightedQuestPOI", function()
		if overIcon then
			overIcon = nil
			Hover()
		end
	end, ns)
	EventRegistry:RegisterCallback("MapCanvas.PingQuestID", PingQuest, ns)
	if QuestMapFrame_ShowQuestDetails then
		-- On a map we chose, ripple the quest's markers (objective dots too):
		-- the game pings only a quest it has a map for.
		hooksecurefunc("QuestMapFrame_ShowQuestDetails", function(questID)
			if chosen[questID] then
				PingQuest(nil, questID, true)
			end
		end)
	end
	if QuestMapFrame_ReturnFromQuestDetails then
		hooksecurefunc("QuestMapFrame_ReturnFromQuestDetails", BackToTheMapBefore)
	end
	ns.HideMapAreas()
	ns.HideMapIcons()
	ns.RefreshWorldMap()
end
