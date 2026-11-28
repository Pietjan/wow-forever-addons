-- Offline checks for ForeverQuests' data side (Data.lua) and its start
-- (Core.lua), on ForeverData's real data and a stand-in game: which dots a
-- quest gets and what each is labelled, the ways its creatures walk and the
-- trail drawn along them (Trail.lua, and its place on the map and the
-- minimap in WorldMap.lua and Minimap.lua, on stand-in frames), what happens
-- without a fitting ForeverData, and what /fq says. The dots' own drawing
-- (Dots.lua, Areas.lua) is not loaded.
--   lua5.1 scripts/foreverquests-test.lua
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

-- ForeverData, as the game loads it ---------------------------------------------

local fdns = {}
for _, file in ipairs({ "Data/Meta.lua", "Data/Items.lua", "Data/Npcs.lua", "Data/Objects.lua", "Data/Quests.lua", "Data/Zones.lua",
	"Data/Loot.lua", "Data/Spawns.lua", "Data/Vendors.lua", "Core.lua" }) do
	assert(loadfile("addons/ForeverData/" .. file))("ForeverData", fdns)
end
local FD = ForeverData

-- The game -------------------------------------------------------------------

local printed = {}
function print(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	printed[#printed + 1] = table.concat(parts, " ")
end
local function said(needle)
	for _, line in ipairs(printed) do
		if line:find(needle, 1, true) then
			return true
		end
	end
	return false
end

SlashCmdList = {}
C_Timer = { After = function(_, fn) fn() end }
C_AddOns = { IsAddOnLoaded = function() return false end }
function IsLoggedIn() return true end
function GetCVarBool() return true end
function tContains(list, value)
	for _, v in ipairs(list) do
		if v == value then return true end
	end
	return false
end
function wipe(t)
	for k in pairs(t) do t[k] = nil end
	return t
end
function CreateVector2D(x, y) return { x = x, y = y } end

-- The quest log: the watched quests, which of them are complete, and the
-- objectives the game reports.
local watched, complete, reported = {}, {}, {}
C_QuestLog = {
	GetNumQuestWatches = function() return #watched end,
	GetQuestIDForQuestWatchIndex = function(i) return watched[i] end,
	IsComplete = function(id) return complete[id] or false end,
	GetLogIndexForQuestID = function() return 1 end,
	GetQuestWatchType = function() return 1 end,
	GetQuestsOnMap = function() return {} end,
	GetTitleForQuestID = function(id) local q = FD.Quest(id) return q and q.name end,
	GetQuestObjectives = function(id) return reported[id] or {} end,
}
-- Maps do not lie over each other here: a spot shows on its own map only.
C_Map = {
	GetWorldPosFromMapPos = function() return nil end,
	GetMapPosFromWorldPos = function() return nil end,
	GetMapInfo = function(id) return { name = "map " .. id } end,
	GetBestMapForUnit = function() return 1429 end,
}

-- ForeverQuests' files, loaded as the game does with the ForeverData
-- given (nil: not installed); login runs its start.
local function Load(fd)
	ForeverData = fd
	ForeverQuestsColors = nil
	wipe(printed)
	local ns, frame = {}, { events = {} }
	function CreateFrame()
		frame.RegisterEvent = function(self, event) self.events[event] = true end
		frame.SetScript = function(self, _, fn) self.script = fn end
		return frame
	end
	assert(loadfile("addons/ForeverQuests/Data.lua"))("ForeverQuests", ns)
	assert(loadfile("addons/ForeverQuests/Trail.lua"))("ForeverQuests", ns)
	assert(loadfile("addons/ForeverQuests/Core.lua"))("ForeverQuests", ns)
	-- What the files not loaded here give.
	for _, name in ipairs({ "HideMinimapAreas", "HideMinimapAreaTooltips", "SetUpMinimap", "ResetMinimap", "RefreshWorldMap", "HideMapAreas", "HideMapIcons" }) do
		ns[name] = function() end
	end
	frame.script(frame, "PLAYER_LOGIN")
	return ns
end

-- Without a fitting ForeverData ---------------------------------------------------

local ns = Load(nil)
check("no ForeverData: not running, and says so", not ns.ready and said("ForeverData is not loaded"), printed[1])
check("no ForeverData: no markers", ns.HasMarkers(62) == nil or ns.HasMarkers(62) == false)
SlashCmdList.FOREVERQUESTS("")
check("no ForeverData: /fq says why", said("ForeverData is missing or does not fit"))

ns = Load({ RequireContract = function() return false end, Places = function() return {} end })
check("another layout: not running", not ns.ready and said("does not fit"), printed[1])
-- ForeverData 0.3 as released: the layout fits, the places of quests are not there yet.
ns = Load({ RequireContract = function() return true end })
check("too old to know places: not running", not ns.ready and said("does not fit"), printed[1])
ns = Load({ RequireContract = function() return true end, Places = function() return {} end })
check("too old to know what is named as giving an item: not running", not ns.ready and said("does not fit"), printed[1])
ns = Load({ RequireContract = function() return true end, Places = function() return {} end, Listed = function() return {} end })
check("too old to count an item's givers: not running", not ns.ready and said("does not fit"), printed[1])
ns = Load({ RequireContract = function() return true end, Places = function() return {} end, Listed = function() return {} end, DropCount = function() return 0 end })
check("too old to know the ways creatures walk: not running", not ns.ready and said("does not fit"), printed[1])

-- With it --------------------------------------------------------------------------

ns = Load(FD)
check("ForeverData fits: running, nothing said", ns.ready == true and #printed == 0, printed[1])

local function targetOf(quest, label)
	for _, target in ipairs(quest.targets) do
		if target.label == label then return target end
	end
end
-- The dots of a target on a map, and all of the quest's on it.
local function dots(quest, uiMap, target)
	local n = 0
	for _, spot in ipairs(quest.byMap[uiMap] or {}) do
		if not target or spot[3] == target then n = n + 1 end
	end
	return n
end
local ELWYNN, ARATHI, HILLSBRAD, DESOLACE = FD.Zone(12).map, FD.Zone(45).map, FD.Zone(267).map, FD.Zone(405).map
check("the zones' game maps", ELWYNN == 1429 and ARATHI == 1417 and HILLSBRAD == 1424 and DESOLACE ~= nil)

-- A spot to reach: The Fargodeep Mine (62), handed in to Marshal Dughan.
local mine = ns.Quest(62)
local scout = targetOf(mine, "Scout through the Fargodeep Mine")
local spot = mine.byMap[ELWYNN] and mine.byMap[ELWYNN][1]
check("explore: one dot at the spot, 0-1 on the zone's map", scout and mine.count == 1 and spot and spot[3] == scout
	and math.abs(spot[1] - 0.406) < 1e-9 and math.abs(spot[2] - 0.823) < 1e-9, mine.count)
local dughan = mine.turnIns[ELWYNN] and mine.turnIns[ELWYNN][1]
check("turn-in: at who ends it, apart from the objectives", dughan and dughan[3].turnIn and dughan[3].source == "Marshal Dughan" and next(mine.turnIns, ELWYNN) == nil)
check("built once", ns.Quest(62) == mine)

-- An object worded otherwise than named: The Rescue (498).
local rescue = ns.Quest(498)
local drull = targetOf(rescue, "Rescue Drull")
check("an objective's own wording is its label, its name what to find", drull and drull.source == "Locked ball and chain"
	and targetOf(rescue, "Rescue Tog'thar") ~= nil and dots(rescue, HILLSBRAD, drull) > 0, drull and drull.source)

-- Creatures that count as another: Kodo Roundup (5561), any kodo counts as an
-- Aged Kodo; Resupplying the Excavation (273), as a creature not shipped.
local kodos = ns.Quest(5561)
local dying
for _, target in ipairs(kodos.targets) do
	if target.source == "Dying Kodo" then dying = target end
end
check("kill credit: labelled as the creature it counts as", dying and dying.label == "Aged Kodo" and dots(kodos, DESOLACE, dying) > 0, dying and dying.label)
check("a place with spots of its own beside them", targetOf(kodos, "Lure the Kodos to Smeed Scrabblescrew.") ~= nil
	and dots(kodos, DESOLACE, targetOf(kodos, "Lure the Kodos to Smeed Scrabblescrew.")) == 1)
local resupply = ns.Quest(273)
check("kill credit of a creature not shipped: its own name", targetOf(resupply, "Miran") ~= nil and targetOf(resupply, "Huldar") ~= nil)

-- A step at a thing: Death From Below (667), the cannon.
local below = ns.Quest(667)
local cannon
for _, target in ipairs(below.targets) do
	if target.source == "Cannon" then cannon = target end
end
check("a step at an object: dots where it stands, labelled with what to do", cannon and cannon.label == "Use the cannon" and dots(below, ARATHI, cannon) > 0)
check("with the spot to defend", targetOf(below, "Defend Shakes O'Breen") ~= nil and dots(below, ARATHI, targetOf(below, "Defend Shakes O'Breen")) == 1)

-- An item to bring: Bounty on Garrick Padfoot (6), his head.
local bounty = ns.Quest(6)
local garrick
for _, target in ipairs(bounty.targets) do
	if target.source == "Garrick Padfoot" then garrick = target end
end
check("an item: dots at who gives it, labelled with the item", garrick and garrick.label == "Garrick's Head" and dots(bounty, ELWYNN, garrick) > 0,
	garrick and garrick.label)

-- An item nothing is counted to give: Saving Yenniku (592), the Filled Soul
-- Gem a Soul Gem used on Yenniku becomes. QuestieDB names him.
local saving = ns.Quest(592)
local yenniku
for _, target in ipairs(saving.targets) do
	if target.source == "Yenniku" then yenniku = target end
end
check("an item: dots at what is only named as giving it", yenniku and yenniku.label == "Filled Soul Gem" and saving.count > 0 and #FD.Drops(3913) == 0,
	saving.count)

-- Something one brings that many things give gets no dots: Fiery Plate
-- Gauntlets (5124) asks for Star Rubies (over a thousand givers) and
-- Essences of Fire (some twenty), neither a quest item.
local gauntlets = ns.Quest(5124)
check("a material many things give: no dots", targetOf(gauntlets, "Star Ruby") == nil and FD.DropCount(7910) > 1000 and FD.Item(7910).class ~= 12)
check("a material few things give: dots", targetOf(gauntlets, "Essence of Fire") ~= nil and FD.DropCount(7078) <= 50 and gauntlets.count > 0)
-- A quest that asks for nothing else has none, and the game's quest area
-- stays: A Donation of Silk (7808).
local silk = ns.Quest(7808)
check("only such a material: no markers", silk.count == 0 and #silk.targets == 0 and ns.HasMarkers(7808) == false)
-- A quest item keeps its dots however many give it: the first one found
-- with more than fifty givers.
local crowded
for _, id in ipairs(FD.IDs("quest")) do
	for _, objective in ipairs(FD.Quest(id).objectives) do
		if not crowded and objective.kind == "item" and FD.Item(objective.id) and FD.Item(objective.id).class == 12 and FD.DropCount(objective.id) > 50 then
			crowded = { quest = id, item = objective.id }
		end
	end
	if crowded then break end
end
local labelled = 0
if crowded then
	for _, target in ipairs(ns.Quest(crowded.quest).targets) do
		if target.label == FD.Item(crowded.item).name then labelled = labelled + 1 end
	end
end
check("a quest item many things give: dots at all of them", crowded and labelled > 50, crowded and (crowded.quest .. " item " .. crowded.item .. ": " .. labelled))

-- Objects new in Forever that QuestieDB has without a name, named and placed
-- by wowhead's pages of them: Accessories of the Lost (88757), Essene's
-- necklace, spellbook and waterskin, each in the object of its name.
local lost = ns.Quest(88757)
local found = {}
for _, target in ipairs(lost.targets) do
	if target.source == target.label and dots(lost, FD.Zone(11).map, target) > 0 then found[target.label] = true end
end
check("objects only wowhead names: dots at each", found["Essene's Necklace"] and found["Essene's Spellbook"] and found["Essene's Waterskin"] and lost.count >= 3,
	lost.count)

-- A giver that gives an item two ways (dropped and skinned) is one place to go.
local twice
for _, id in ipairs(FD.IDs("quest")) do
	for _, objective in ipairs(FD.Quest(id).objectives) do
		if objective.kind == "item" and not twice and (FD.Item(objective.id).class == 12 or FD.DropCount(objective.id) + #FD.Listed(objective.id) <= 50) then
			local seen = {}
			for _, drop in ipairs(FD.Drops(objective.id)) do
				local key = drop.kind .. drop.id
				if seen[key] and (drop.kind == "npc" or drop.kind == "object") then twice = { quest = id, item = objective.id, kind = drop.kind, id = drop.id } end
				seen[key] = true
			end
		end
	end
	if twice then break end
end
if twice then
	local name = (twice.kind == "npc" and FD.Npc(twice.id) or FD.Object(twice.id)).name
	local label, n = FD.Item(twice.item).name, 0
	for _, target in ipairs(ns.Quest(twice.quest).targets) do
		if target.source == name and target.label == label then n = n + 1 end
	end
	local sameName = 0
	local counted = {}
	for _, drop in ipairs(FD.Drops(twice.item)) do
		local thing = drop.kind == "npc" and FD.Npc(drop.id) or drop.kind == "object" and FD.Object(drop.id)
		if thing and thing.name == name and not counted[drop.kind .. drop.id] then
			counted[drop.kind .. drop.id] = true
			sameName = sameName + 1
		end
	end
	check("a giver that gives an item two ways is one target", n == sameName, ("quest %d item %d: %d targets, %d givers of that name"):format(twice.quest, twice.item, n, sameName))
else
	check("a quest item something gives two ways, to test with", false)
end

-- Inside an instance there are no spots to dot: Into The Scarlet Monastery (1048).
local monastery = ns.Quest(1048)
check("creatures in an instance: targets, no dots", #monastery.targets >= 4 and monastery.count == 0 and next(monastery.turnIns) ~= nil, monastery.count)
check("no dots: the game's quest area stays", ns.HasMarkers(1048) == false and ns.HasMarkers(62) == true)

-- A quest ForeverData does not have.
local unknown = ns.Quest(999999999)
check("an unknown quest: nothing", unknown.count == 0 and #unknown.targets == 0 and next(unknown.turnIns) == nil and #printed == 0, printed[1])

-- Progress from the game: a finished objective's target closes.
reported[498] = { { text = "Rescue Drull: 1/1", finished = true }, { text = "Rescue Tog'thar: 0/1", finished = false } }
ns.UpdateProgress(rescue)
check("progress: read by the label", drull.open == false and drull.progress == "Rescue Drull: 1/1" and targetOf(rescue, "Rescue Tog'thar").open == true)

-- The watched quests become the dots on a map; a complete one shows where
-- to hand it in.
watched = { 62, 498, 1048, 999999999 }
ns.Rebuild()
check("watched quests with dots are active", #ns.active == 2 and ns.IsActive(62) and ns.IsActive(498) and not ns.IsActive(1048))
check("their dots on a map, finished targets left out", #ns.PointsOn(ELWYNN) == 1 and #ns.PointsOn(HILLSBRAD) == dots(rescue, HILLSBRAD) - dots(rescue, HILLSBRAD, drull),
	#ns.PointsOn(HILLSBRAD))
complete[62] = true
C_QuestLog.GetQuestsOnMap = function() return {} end
ns.Rebuild()
check("a complete quest: its turn-in, not its objectives", #ns.active == 1 and #ns.turnInQuests == 1 and ns.turnInQuests[1] == mine
	and #ns.PointsOn(ELWYNN) == #mine.turnIns[ELWYNN])

-- /fq: what is known of each watched quest.
wipe(printed)
SlashCmdList.FOREVERQUESTS("")
check("/fq: names the data it reads", said("ForeverData of " .. FD.meta.made), printed[1])
check("/fq: a quest with dots, one without, one not known", said("62 The Fargodeep Mine: 1 spawns") and said("in ForeverData but no spawn points")
	and said("999999999 ?: not in ForeverData"), table.concat(printed, "\n"))
check("/fq: where to hand it in", said("turn-in: map " .. ELWYNN))

-- Items handed over, not dropped: The Warsong Reports (6543). QuestieDB
-- names who gives each update for a report, and the Outrider rides the road
-- to Azshara.
local ASHENVALE = FD.Zone(331).map
local reports = ns.Quest(6543)
local givers = {}
for _, target in ipairs(reports.targets) do givers[target.source] = target end
check("items handed over: a dot at who hands each over", givers["Warsong Scout"] and givers["Warsong Scout"].label == "Warsong Scout Update"
	and givers["Warsong Runner"] and givers["Warsong Outrider"] and reports.count == 3 and dots(reports, ASHENVALE) == 3 and ns.HasMarkers(6543) == true, reports.count)
-- Its road is two stretches: from where it starts to the road's west end,
-- and from there on to the east end. The way back is no stretch of its own.
local stretches = reports.paths[ASHENVALE] or {}
local onRoad = #stretches == 2
for _, road in ipairs(stretches) do
	onRoad = onRoad and road.targets[1] == givers["Warsong Outrider"] and #road.targets == 1 and #road.points >= 4
	for i = 1, #road.points, 2 do
		onRoad = onRoad and road.points[i] > 0.78 and road.points[i] < 0.95 and road.points[i + 1] > 0.46 and road.points[i + 1] < 0.56
	end
end
check("a creature that walks: its way on the zone's map, 0-1", onRoad, #stretches)
check("creatures that stand still: no way", next(ns.Quest(62).paths) == nil and next(ns.Quest(498).paths) == nil)

watched = { 6543 }
ns.Rebuild()
local trails = ns.PathsOn(ASHENVALE)
check("the ways of the watched quests' creatures that touch a map", #trails == 2 and trails[1].color == reports.color and trails[2].color == reports.color
	and math.min(trails[1].minX, trails[2].minX) > 0.78 and math.max(trails[1].maxX, trails[2].maxX) < 0.95
	and math.min(trails[1].minY, trails[2].minY) > 0.46 and math.max(trails[1].maxY, trails[2].maxY) < 0.56, #trails)
check("none on another map; kept until the next rebuild", #ns.PathsOn(ELWYNN) == 0 and #ns.PathsOn(nil) == 0 and ns.PathsOn(ASHENVALE) == trails)
reported[6543] = { { text = "Warsong Outrider Update: 1/1", finished = true } }
ns.Rebuild()
check("the way of a creature that is done with is left out, as its dot is", #ns.PathsOn(ASHENVALE) == 0 and #ns.PointsOn(ASHENVALE) == 2, #ns.PointsOn(ASHENVALE))

-- The trail -----------------------------------------------------------------------

local Trail = ns.Trail
local RED, BLUE = { 1, 0, 0 }, { 0, 0, 1 }
local function near(a, b) return a ~= nil and math.abs(a - b) < 1e-9 end

-- Which part of a segment shows: on the map's canvas (x right, y down from
-- its top left) and on the round minimap.
local from, to = Trail.Rect(-10, -5, 30, -5, 20, 10)
check("map: a segment is cut at the edges", near(from, 0.25) and near(to, 0.75), from)
from, to = Trail.Rect(1, -1, 2, -2, 20, 10)
check("map: one inside is whole, one outside is none", from == 0 and to == 1 and Trail.Rect(-5, 5, 30, 5, 20, 10) == nil and Trail.Rect(30, -1, 40, -2, 20, 10) == nil)
from, to = Trail.Circle(-20, 0, 20, 0, 10)
check("minimap: a segment is cut at the rim", near(from, 0.25) and near(to, 0.75), from)
from, to = Trail.Circle(-1, 0, 1, 0, 10)
check("minimap: one inside is whole, one that misses is none", from == 0 and to == 1 and Trail.Circle(-20, 11, 20, 11, 10) == nil and Trail.Circle(20, 0, 40, 0, 10) == nil
	and Trail.Circle(3, 3, 3, 3, 10) == nil)

-- From ways to segments.
local way = { points = { 0.5, 0.5, 0.6, 0.5, 0.6, 0.3 }, color = RED, minX = 0.5, maxX = 0.6, minY = 0.3, maxY = 0.5 }
local far = { points = { 0.9, 0.9, 0.95, 0.9 }, color = BLUE, minX = 0.9, maxX = 0.95, minY = 0.9, maxY = 0.9 }
local segs = Trail.OnCanvas({ way, far }, 1000, 500, { n = 0 })
check("map: a way becomes segments on the canvas, y down", segs.n == 3 and near(segs[1][1], 500) and near(segs[1][2], -250) and near(segs[1][3], 600)
	and near(segs[2][4], -150) and segs[2].color == RED and segs[3].color == BLUE, segs.n)
check("map: the segments' tables are used again", Trail.OnCanvas({ far }, 1000, 500, segs) == segs and segs.n == 1 and near(segs[1][1], 900) and segs[1].color == BLUE)
-- A map 1000 by 500 yards, the player in its middle; the minimap shows 100
-- yards on 50 pixels. The way goes 100 yards east, then 100 north.
segs = Trail.OnMinimap({ way, far }, 0.5, 0.5, 1000, 500, 100, 50, 1, 0, { n = 0 })
check("minimap: east is right, north is up; a way that comes nowhere near is skipped", segs.n == 2 and near(segs[1][1], 0) and near(segs[1][2], 0)
	and near(segs[1][3], 50) and near(segs[1][4], 0) and near(segs[2][3], 50) and near(segs[2][4], 50), segs.n)
-- Facing west, a quarter turn counter-clockwise: east is behind, north to the right.
segs = Trail.OnMinimap({ way }, 0.5, 0.5, 1000, 500, 100, 50, math.cos(math.pi / 2), math.sin(math.pi / 2), segs)
check("minimap: turned with the player", segs.n == 2 and near(segs[1][3], 0) and near(segs[1][4], -50) and near(segs[2][3], 50) and near(segs[2][4], -50), segs[1][4])

-- Drawing, on stand-in textures.
local made = 0
local function Parent()
	return { CreateTexture = function()
		made = made + 1
		local t = { visible = true }
		function t:SetTexture() end
		function t:SetSize(w) self.w = w end
		function t:SetVertexColor(r, g, b, a) self.rgba = { r, g, b, a } end
		function t:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
		function t:Show() self.visible = true end
		function t:Hide() self.visible = false end
		return t
	end }
end
local painter = Trail.New(Parent())
local core, under = painter.core.items, painter.under.items
local line = { n = 1, { 0, 0, 60, 0, color = RED } }
local n = Trail.Draw(painter, nil, "CENTER", line, 1, Trail.Circle, 1000)
check("a trail: a dot every six pixels in the way's colour, a dark edge under each", n == 10 and made == 20 and core[1].x == 0 and core[2].x == 6 and core[10].x == 54
	and core[1].w == 2.5 and under[1].w == 4.5 and core[1].rgba[1] == 1 and core[1].rgba[4] == 1 and under[1].rgba[4] == 0.7 and under[2].x == 6, n)
Trail.Draw(painter, nil, "CENTER", line, 1, Trail.Circle, 1000)
check("it stands still: drawn again it is where it was, on the same textures", core[1].x == 0 and core[10].x == 54 and made == 20, core[1].x)
n = Trail.Draw(painter, nil, "CENTER", { n = 1, { -30, 0, 30, 0, color = RED } }, 1, Trail.Circle, 15)
check("only inside the rim; the textures left over are hidden", n == 5 and near(core[1].x, -12) and near(core[5].x, 12) and core[5].visible and not core[6].visible
	and not under[10].visible, n)
-- The same line with more of it in view: the dots that showed are where they were.
n = Trail.Draw(painter, nil, "CENTER", { n = 1, { -30, 0, 30, 0, color = RED } }, 1, Trail.Circle, 25)
check("a dot keeps its place on the way whatever part of it shows", n == 9 and near(core[1].x, -24) and near(core[3].x, -12) and near(core[7].x, 12), n)
n = Trail.Draw(painter, nil, "CENTER", { n = 2, { 0, 0, 10, 0, color = RED }, { 10, 0, 10, 10, color = RED } }, 1, Trail.Circle, 1000)
check("dots keep their distance across a bend", n == 4 and near(core[2].x, 6) and near(core[3].x, 10) and near(core[3].y, 2) and near(core[4].y, 8), n)
n = Trail.Draw(painter, nil, "CENTER", { n = 2, { 0, 0, 10, 0, color = RED }, { 100, 0, 110, 0, color = BLUE } }, 1, Trail.Circle, 1000)
check("another way starts anew, in its own colour", n == 4 and core[3].x == 100 and core[4].x == 106 and core[3].rgba[3] == 1 and core[2].rgba[1] == 1 and core[6].visible == false, n)
n = Trail.Draw(painter, nil, "CENTER", { n = 1, { 0, 0, 6000, 0, color = RED } }, 1, Trail.Circle, 10000)
check("never more than the most dots: they stand further apart", n == Trail.MAX_DOTS and near(core[2].x, 15), n)
n = Trail.Draw(painter, nil, "TOPLEFT", { n = 1, { 0, 0, 30, 0, color = RED } }, 0.5, Trail.Rect, 100, 100)
check("on a zoomed map sizes and distances stay those on screen", n == 10 and core[1].w == 1.25 and under[1].w == 2.25 and near(core[2].x, 3), n)
n = Trail.Draw(painter, nil, "CENTER", { n = 0, { 0, 0, 30, 0, color = RED } }, 1, Trail.Circle, 1000)
check("nothing to draw: all hidden", n == 0 and not core[1].visible and not under[1].visible)

-- A walker that gives two of a quest's items has one way, shown while
-- either is still wanted. A way of a single point, or in a zone without a
-- map, is none.
local fake = {
	RequireContract = function() return true end,
	Quest = function(id)
		return id == 1 and { name = "Two Things", ends = {}, objectives = { { kind = "item", id = 10 }, { kind = "item", id = 11 } } } or nil
	end,
	Item = function(id) return { name = "Thing " .. id, class = 12 } end,
	Npc = function() return { name = "Walker" } end,
	Object = function() return nil end,
	Zone = function(id) return id == 331 and { map = 1440 } or nil end,
	Drops = function() return { { kind = "npc", id = 5 } } end,
	Listed = function() return {} end,
	DropCount = function() return 1 end,
	Places = function() return {} end,
	Spawns = function() return { { zone = 331, x = 50, y = 50 } } end,
	Paths = function(id)
		return id == 5 and {
			{ zone = 331, points = { { x = 10, y = 20 }, { x = 30, y = 40 } } },
			{ zone = 331, points = { { x = 1, y = 1 } } },
			{ zone = 999, points = { { x = 1, y = 1 }, { x = 2, y = 2 } } },
		} or {}
	end,
	meta = { made = "now" },
}
local fns = Load(fake)
local both = fns.Quest(1)
local walked = both.paths[1440] and both.paths[1440][1]
check("a walker asked for twice: one way, for both targets", walked and #both.paths[1440] == 1 and #walked.targets == 2 and #both.targets == 2
	and near(walked.points[1], 0.1) and near(walked.points[4], 0.4) and next(both.paths, 1440) == nil, walked and #walked.targets)
watched = { 1 }
reported[1] = { { text = "Thing 10: 1/1", finished = true } }
fns.Rebuild()
check("shown while one of its targets is wanted", #fns.PathsOn(1440) == 1 and #fns.PointsOn(1440) == 1)
reported[1] = { { text = "Thing 10: 1/1", finished = true }, { text = "Thing 11: 1/1", finished = true } }
fns.Rebuild()
check("gone when none is", #fns.PathsOn(1440) == 0)

-- The trail on the map and the minimap ---------------------------------------------
--
-- WorldMap.lua and Minimap.lua on stand-in frames: a frame remembers its
-- level, whether it shows and the textures made on it.

local function Texture()
	local t = { visible = true }
	function t:SetTexture() end
	function t:SetSize(w) self.w = w end
	function t:SetVertexColor(r, g, b, a) self.rgba = { r, g, b, a } end
	function t:SetPoint(_, anchor, point, x, y) self.anchor, self.point, self.x, self.y = anchor, point, x, y end
	function t:Show() self.visible = true end
	function t:Hide() self.visible = false end
	return t
end
local function Frame(width, height, level)
	local f = { level = level or 1, shown = true, textures = {}, events = {} }
	function f:SetAllPoints() end
	function f:SetFrameLevel(n) self.level = n end
	function f:GetFrameLevel() return self.level end
	function f:SetScript(name, fn) self[name] = fn end
	function f:HookScript() end
	function f:Hide() self.shown = false end
	function f:Show() self.shown = true end
	function f:SetShown(on) self.shown = on and true or false end
	function f:RegisterEvent(event) self.events[event] = true end
	function f:GetSize() return width, height end
	function f:GetWidth() return width end
	function f:CreateTexture()
		local t = Texture()
		self.textures[#self.textures + 1] = t
		return t
	end
	return f
end
-- The trail's dots that show on a frame: the coloured ones (not the dark
-- edges under them).
local function showing(frame)
	local list = {}
	for _, t in ipairs(frame.textures) do
		if t.visible and t.rgba and t.rgba[4] == 1 then list[#list + 1] = t end
	end
	return list
end

local canvas = Frame(1000, 500, 1000)
WorldMapFrame = Frame()
WorldMapFrame.mapID, WorldMapFrame.scale = ASHENVALE, 1
function WorldMapFrame:GetCanvas() return canvas end
function WorldMapFrame:IsShown() return self.shown end
function WorldMapFrame:GetMapID() return self.mapID end
function WorldMapFrame:GetCanvasScale() return self.scale end
function WorldMapFrame:GetPinFrameLevelsManager() return { GetValidFrameLevel = function() return 2000 end } end
function hooksecurefunc() end
EventRegistry = { RegisterCallback = function() end }
Enum = { UIMapType = { Continent = 2, Zone = 3 } }
C_Map.GetMapInfo = function(id) return { name = "map " .. id, mapType = 3 } end
C_AddOns.IsAddOnLoaded = function() return true end
-- A minimap 100 pixels wide showing 100 yards around the player, who looks north.
Minimap = Frame(100, 100, 10)
C_Minimap = { GetViewRadius = function() return 100 end, IsRotateMinimapIgnored = function() return false end }
function GetPlayerFacing() return 0 end
local at = { 0.83, 0.52 } -- on the Outrider's road
C_Map.GetBestMapForUnit = function() return ASHENVALE end
C_Map.GetMapWorldSize = function() return 5766.67, 3843.75 end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return at[1], at[2] end } end

local function LoadDrawing(fd)
	ForeverData = fd
	ForeverQuestsColors = nil
	local dns, frames = {}, {}
	function CreateFrame()
		frames[#frames + 1] = Frame()
		return frames[#frames]
	end
	for _, file in ipairs({ "Data", "Trail", "WorldMap", "Minimap", "Core" }) do
		assert(loadfile("addons/ForeverQuests/" .. file .. ".lua"))("ForeverQuests", dns)
	end
	for _, name in ipairs({ "HideMinimapAreas", "HideMinimapAreaTooltips", "HideMapAreas", "HideMapIcons" }) do
		dns[name] = function() end
	end
	-- The dots themselves are Dots.lua's; here only that they are asked for.
	dns.DotPool = function()
		local dot = { SetFrameLevel = function() end, ClearAllPoints = function() end, SetPoint = function() end, SetScale = function() end }
		return { active = {}, asked = 0, Begin = function(self) self.asked = 0 end, Finish = function() end, Clear = function() end,
			Acquire = function(self) self.asked = self.asked + 1 return dot end }
	end
	frames[1].OnEvent(frames[1], "PLAYER_LOGIN")
	-- Made in this order: Core's event frame, the minimap's layer, the map's trail layer.
	return dns, frames[2], frames[3]
end

watched, reported[6543] = { 6543 }, nil
local dns, mini, mapTrail = LoadDrawing(FD)
check("the hooks: running, a layer on the minimap and one on the map", dns.ready == true and mini and mapTrail and mini.OnUpdate ~= nil)
local color = dns.Quest(6543).color
local onMap = showing(mapTrail)
local inside, coloured = true, true
for _, t in ipairs(onMap) do
	inside = inside and t.anchor == canvas and t.point == "TOPLEFT" and t.x >= 785.9 and t.x <= 946.1 and t.y <= -231.9 and t.y >= -278.1
	coloured = coloured and t.rgba[1] == color[1] and t.rgba[2] == color[2] and t.rgba[3] == color[3]
end
-- The road is some 175 pixels long on this canvas: thirty dots. Down it and
-- back up it would be twice that.
check("map: the Outrider's road is a trail in the quest's colour, on the canvas where the road is, once", #onMap > 22 and #onMap < 38 and inside and coloured and color ~= nil, #onMap)
check("map: the layer shows, just under the dots", mapTrail.shown == true and mapTrail.level == 1999, mapTrail.level)
check("map: it stands still: nothing redraws it between the map's own changes", mapTrail.OnUpdate == nil)
WorldMapFrame.scale = 2
dns.RefreshWorldMap()
check("map: zoomed in, the dots stay the size they are on screen and twice as many fit", onMap[1].w == 1.25 and #showing(mapTrail) > 1.8 * #onMap, #showing(mapTrail))
WorldMapFrame.scale, WorldMapFrame.mapID = 1, ELWYNN
dns.RefreshWorldMap()
check("map: another zone has no trail, and the layer rests", mapTrail.shown == false)
WorldMapFrame.mapID = ASHENVALE
dns.RefreshWorldMap()
check("map: back on the road's zone it shows again", mapTrail.shown == true and #showing(mapTrail) > 15)

mini.OnUpdate(mini, 0.05)
local onMini = showing(mini)
inside = true
for _, t in ipairs(onMini) do
	inside = inside and t.anchor == mini and t.point == "CENTER" and t.x * t.x + t.y * t.y <= 46 * 46 + 1e-6
end
check("minimap: on the road, its trail within the rim", #onMini > 5 and #onMini < 40 and inside, #onMini)
-- Where a dot is on the ground, in yards east and south of the map's corner:
-- the minimap shows half a pixel a yard.
local function ground(t) return at[1] * 5766.67 + t.x / 0.5, at[2] * 3843.75 - t.y / 0.5 end
local before = {}
for _, t in ipairs(onMini) do before[#before + 1] = { ground(t) } end
at[1] = at[1] + 10 / 5766.67 -- ten yards east
mini.OnUpdate(mini, 0.05)
local stayed = 0
for _, t in ipairs(showing(mini)) do
	local east, south = ground(t)
	for _, b in ipairs(before) do
		if math.abs(b[1] - east) < 1e-6 and math.abs(b[2] - south) < 1e-6 then stayed = stayed + 1 end
	end
end
check("minimap: walking on, the dots stay where they are on the ground", stayed >= #before - 4 and stayed > 5, stayed .. " of " .. #before)
at[1] = 0.83
at[1], at[2] = 0.2, 0.2
mini.OnUpdate(mini, 0.05)
check("minimap: far from the road, none", #showing(mini) == 0, #showing(mini))
at[1], at[2] = 0.83, 0.52
mini.OnUpdate(mini, 0.05)
check("minimap: back on the road", #showing(mini) > 5)
reported[6543] = { { text = "Warsong Outrider Update: 1/1", finished = true } }
dns.Rebuild()
mini.OnUpdate(mini, 0.05)
check("the Outrider's update in hand: no trail on the minimap or the map", #showing(mini) == 0 and mapTrail.shown == false, #showing(mini))

io.write(("%d checks, %d failed\n"):format(checks, failures))
if failures > 0 then
	os.exit(1)
end
