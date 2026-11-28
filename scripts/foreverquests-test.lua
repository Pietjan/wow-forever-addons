-- Offline checks for ForeverQuests' data side (Data.lua) and its start
-- (Core.lua), on ForeverData's real data and a stand-in game: which dots a
-- quest gets and what each is labelled, what happens without a fitting
-- ForeverData, and what /fq says. The drawing (Dots, WorldMap, Minimap) is
-- not loaded.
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

-- ForeverQuests' two files, loaded as the game does with the ForeverData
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

io.write(("%d checks, %d failed\n"):format(checks, failures))
if failures > 0 then
	os.exit(1)
end
