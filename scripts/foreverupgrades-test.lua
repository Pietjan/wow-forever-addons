-- Offline checks for where ForeverUpgrades says gear comes from (Core.lua),
-- on ForeverData's real data and a stand-in game: the whole addon is loaded
-- as its .toc lists it, the list is made for a character, and what it says
-- of each piece is held against the data. The game answers the same for
-- every item (a chest piece that is an upgrade), so every piece of gear
-- with a way to get it is listed.
--   lua5.1 scripts/foreverupgrades-test.lua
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

local DIR = "addons/ForeverUpgrades/"
local who = { level = 30, class = 7, classFile = "SHAMAN", race = 6, faction = "Horde" }
function UnitClass() return "Class", who.classFile, who.class end
function UnitRace() return "Race", "Race", who.race end
function UnitFactionGroup() return who.faction, who.faction end
function UnitLevel() return who.level end
function UnitName() return "Tester" end
function GetRealmName() return "Realm" end
function UnitGroupRolesAssigned() return "NONE" end
function GetInventoryItemLink() return nil end
function GetTime() return 0 end
function debugprofilestop() return 0 end -- the clock stands still: a tick does all there is
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function tinsert(t, v) t[#t + 1] = v end
function tContains(list, value)
	for _, v in ipairs(list) do
		if v == value then return true end
	end
	return false
end
function hooksecurefunc() end
SlashCmdList, UISpecialFrames, StaticPopupDialogs = {}, {}, {}
Enum = { TooltipComparisonMethod = { WithBothHands = 2 } }
local done = {} -- quests handed in
C_QuestLog = { IsQuestFlaggedCompleted = function(id) return done[id] or false end }
C_Item = {
	-- Every item is a chest piece that needs no level and scores the same.
	GetItemInfo = function() return "Robe", "|Hitem:1234|h[Robe]|h", 2, 30, 1, nil, nil, 1, "INVTYPE_CHEST" end,
	GetItemInfoInstant = function() return 1234 end, -- no class: the data's is taken
	DoesItemExistByID = function() return true end,
	IsEquippableItem = function() return true end,
	GetItemStats = function() return { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_SPELL_POWER_SHORT = 10 } end,
}
C_TooltipComparison = { GetItemComparisonInfo = function() end }
local tick
C_Timer = { After = function() end, NewTicker = function(_, fn)
	tick = fn
	return { Cancel = function() tick = nil end }
end }
MerchantFrame = { IsShown = function() return false end }

local frames = {}
local function Mock()
	local o = { scripts = {}, shown = false }
	return setmetatable(o, { __index = function(_, k)
		if k == "SetScript" then return function(s, n, f) s.scripts[n] = f end end
		if k == "SetText" then return function(s, v) s.text = v end end
		if k == "Show" then return function(s) s.shown = true; if s.scripts.OnShow then s.scripts.OnShow(s) end end end
		if k == "Hide" then return function(s) s.shown = false end end
		if k == "IsShown" then return function(s) return s.shown end end
		if k == "SetShown" then return function(s, v) if v then s:Show() else s:Hide() end end end
		if k == "GetHeight" then return function() return 520 end end
		if k == "GetPoint" then return function() return "CENTER", nil, "CENTER", 0, 0 end end
		if k == "GetChecked" then return function() return false end end
		if k == "TitleContainer" or k == "TitleText" or k == "Text" then local m = Mock(); rawset(_, k, m); return m end
		if k == "weights" or k == "scoring" or k == "specMenu" then return nil end
		if k == "CreateTexture" or k == "CreateFontString" then return function() return Mock() end end
		return function() end
	end })
end
UIParent, GameTooltip = Mock(), Mock()
function CreateFrame(_, name)
	local f = Mock()
	frames[#frames + 1] = f
	if name then _G[name] = f end
	return f
end
local printed = {}
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end

local files = {}
for line in io.lines(DIR .. "ForeverUpgrades.toc") do
	if line:match("%S") and not line:match("^##") then files[#files + 1] = line end
end

-- The addon, loaded and logged in with the ForeverData given (nil: not
-- installed) as the character `who`.
local function Load(fd)
	ForeverData, ForeverUpgradesDB, ForeverUpgradesFrame = fd, nil, nil
	frames, printed, tick = {}, {}, nil
	local ns = {}
	for _, file in ipairs(files) do
		assert(loadfile(DIR .. file))("ForeverUpgrades", ns)
	end
	for _, f in ipairs(frames) do
		if f.scripts.OnEvent then f.scripts.OnEvent(f, "ADDON_LOADED", "ForeverUpgrades") end
	end
	return ns
end

-- The list, made to the end: item -> its entry.
local function List(ns)
	ns.Run()
	local turns = 0
	while tick and turns < 100 do
		tick()
		turns = turns + 1
	end
	ns.Collect()
	local byItem, n = {}, 0
	for _, list in pairs(ns.results) do
		for _, entry in ipairs(list) do
			byItem[entry.id] = entry
			n = n + 1
		end
	end
	return byItem, n
end

-- Without a fitting ForeverData ---------------------------------------------------

local toc = io.open(DIR .. "ForeverUpgrades.toc"):read("*a")
check("ForeverData is optional, QuestieDB is not asked for", toc:find("## OptionalDeps: Baganator, ForeverData, ForeverSnap\n", 1, true)
	and not toc:find("QuestieDB", 1, true) and not toc:find("## Dependencies", 1, true))
local ns = Load(nil)
check("no ForeverData: nothing said, the arrows work", #printed == 0 and UpgradeArrow.IsUpgrade("|Hitem:1234|h[Robe]|h") == true, printed[1])
SlashCmdList.FOREVERUPGRADES()
check("no ForeverData: the window says what it needs", ForeverUpgradesFrame and ForeverUpgradesFrame.shown
	and ForeverUpgradesFrame.status.text == "Needs ForeverData, for where gear comes from.", ForeverUpgradesFrame and ForeverUpgradesFrame.status.text)
local _, none = List(ns)
check("no ForeverData: no list is made", none == 0 and tick == nil)
ns = Load({ RequireContract = function() return false end, IDs = FD.IDs, Drops = FD.Drops, Vendors = FD.Vendors, QuestsOf = FD.QuestsOf, ZonesOf = FD.ZonesOf })
check("another layout: said once, no list", #printed == 1 and printed[1]:find("ForeverData does not fit", 1, true) and select(2, List(ns)) == 0, printed[1])
ns = Load({ RequireContract = function() return true end })
check("too old to list items: no list, nothing said", #printed == 0 and select(2, List(ns)) == 0)

-- A level 30 Horde shaman ---------------------------------------------------------

ns = Load(FD)
local listed, count = List(ns)
check("the list is made to the end", ns.phase == "done" and count > 500 and #printed == 0, ns.phase .. ", " .. count .. " pieces")

local KIND = { vendor = true, quest = true, craft = true, drop = true, object = true, inside = true, fished = true }
local function Classes(q) return q.classes or 0 end
local function Open(q, me)
	return (q.requiredLevel or 0) <= me.level and ((q.maxLevel or 0) == 0 or q.maxLevel >= me.level)
		and (not q.side or q.side == me.side)
		and (not q.races or #q.races == 0 or tContains(q.races, me.race))
		and (Classes(q) == 0 or math.floor(Classes(q) / 2 ^ (me.class - 1)) % 2 == 1)
end
-- Holds every way of every listed piece against the data, for a character.
local function Sound(byItem, me)
	local bad, seen = nil, {}
	local function fail(what) bad = bad or what end
	for id, entry in pairs(byItem) do
		local item = FD.Item(id)
		if not item or (item.class ~= 2 and item.class ~= 4) then fail("item " .. id .. " is no gear") end
		if (item and item.requiredLevel or 0) > me.level then fail("item " .. id .. " needs a higher level") end
		if #entry.ways == 0 then fail("item " .. id .. " has no way") end
		local drops, lastChance = {}, nil
		for _, drop in ipairs(FD.Drops(id)) do
			local key = drop.kind .. drop.id
			drops[key] = math.max(drops[key] or -1, drop.chance or -1)
		end
		for _, way in ipairs(entry.ways) do
			local kind, ref = way[1], way[2]
			seen[kind] = (seen[kind] or 0) + 1
			if not KIND[kind] then fail("a way of kind " .. tostring(kind)) end
			if kind == "vendor" then
				local sells = false
				for _, offer in ipairs(FD.Vendors(id)) do sells = sells or offer.npc == ref end
				local npc = FD.Npc(ref)
				if not sells then fail("vendor " .. ref .. " does not sell " .. id) end
				if npc and npc[me.side] == "hostile" then fail("vendor " .. ref .. " is hostile to the " .. me.side) end
			elseif kind == "quest" then
				local q, rewards = FD.Quest(ref), false
				for _, row in ipairs(FD.QuestsOf("item", id)) do rewards = rewards or (row.role == "reward" and row.quest == ref) end
				if not rewards then fail("quest " .. ref .. " does not reward " .. id) end
				if not (q and Open(q, me)) then fail("quest " .. ref .. " is not open to this character") end
			elseif kind == "drop" then
				local npc = FD.Npc(ref)
				if drops["npc" .. ref] == nil then fail("npc " .. ref .. " does not drop " .. id) end
				if npc and (npc.minLevel or 0) > me.level + 5 then fail("npc " .. ref .. " is out of reach") end
				if lastChance and drops["npc" .. ref] > lastChance then fail("drops of " .. id .. " are not likeliest first") end
				lastChance = drops["npc" .. ref]
			elseif kind == "object" and drops["object" .. ref] == nil then
				fail("object " .. ref .. " does not hold " .. id)
			elseif kind == "inside" and drops["item" .. ref] == nil then
				fail("item " .. ref .. " does not hold " .. id)
			elseif kind == "fished" and drops["zone" .. ref] == nil then
				fail("zone " .. ref .. " does not give " .. id)
			end
			local words = ns.Describe(way)
			-- In words, of something known by name: no "nil", and not the
			-- stand-in for a name that is not known ("NPC 12", "quest 3").
			if type(words) ~= "string" or words:find("%f[%a]nil%f[%A]") or not words:find("^%u[%a ]+: .")
				or words:find(": NPC %d+") or words:find(": quest %d+") or words:find(": object %d+") or words:find(": item %d+") or words:find(": zone %d+") then
				fail("described as " .. tostring(words))
			end
		end
	end
	return bad, seen
end
local shaman = { level = 30, side = "horde", race = 6, class = 7 }
local bad, kinds = Sound(listed, shaman)
check("every way of every piece is in the data and open to a level 30 Horde shaman", bad == nil, bad)
check("ways of every usual kind are among them", (kinds.vendor or 0) > 0 and (kinds.quest or 0) > 0 and (kinds.drop or 0) > 0 and (kinds.object or 0) > 0
	and (kinds.craft or 0) > 0, ("vendor %s quest %s drop %s object %s inside %s craft %s"):format(tostring(kinds.vendor), tostring(kinds.quest),
		tostring(kinds.drop), tostring(kinds.object), tostring(kinds.inside), tostring(kinds.craft)))

-- What the data says a character can get, the other way round: gear with a
-- way open to it is listed. Counted over all items.
local function Missing(byItem, me)
	local missing, example = 0, nil
	for _, id in ipairs(FD.IDs("item")) do
		local item = FD.Item(id)
		if (item.class == 2 or item.class == 4) and (item.requiredLevel or 0) <= me.level and not byItem[id] and not ns.ignore[id] then
			local open = false
			for _, drop in ipairs(FD.Drops(id)) do
				local npc = drop.kind == "npc" and FD.Npc(drop.id)
				open = open or drop.kind ~= "npc" or not npc or (npc.minLevel or 0) <= me.level + 5
			end
			for _, row in ipairs(FD.QuestsOf("item", id)) do
				local q = row.role == "reward" and not done[row.quest] and FD.Quest(row.quest)
				open = open or (q and Open(q, me)) or false
			end
			-- Junk by name is left out on purpose.
			local name = item.name:lower()
			local junk = name:find("deprecated") or name:find("^monster %- ") or name:find("test") or name:find("unused") or name:find("debug")
				or name:find("placeholder") or name:find("%[ph%]") or name:find("dnt") or name:find("^%d+ ") or name:find("depricated")
			if open and not junk then
				missing = missing + 1
				example = example or (id .. " " .. item.name)
			end
		end
	end
	return missing, example
end
local missing, example = Missing(listed, shaman)
check("gear the data gives a way to, open to the character, is all listed", missing == 0, missing .. " missing, such as " .. tostring(example))

-- A quest handed in is no way any more.
local rewarded, quest
for id, entry in pairs(listed) do
	if not rewarded and #entry.ways == 1 and entry.ways[1][1] == "quest" then rewarded, quest = id, entry.ways[1][2] end
end
done[quest or 0] = true
ns = Load(FD)
local after = List(ns)
check("a piece whose only way is a quest handed in is gone from the list", rewarded and listed[rewarded] and after[rewarded] == nil, rewarded)
done = {}

-- A level 60 Alliance warrior -----------------------------------------------------

who = { level = 60, class = 1, classFile = "WARRIOR", race = 1, faction = "Alliance" }
ns = Load(FD)
local warriors, more = List(ns)
local warrior = { level = 60, side = "alliance", race = 1, class = 1 }
bad = Sound(warriors, warrior)
check("every way is in the data and open to a level 60 Alliance warrior", bad == nil and more > count, bad or (more .. " pieces"))
missing, example = Missing(warriors, warrior)
check("and all gear open to that one is listed", missing == 0, missing .. " missing, such as " .. tostring(example))
local hordeOnly
for id, entry in pairs(listed) do
	for _, way in ipairs(entry.ways) do
		if way[1] == "quest" and FD.Quest(way[2]).side == "horde" then
			local still = false
			for _, other in ipairs(warriors[id] and warriors[id].ways or {}) do still = still or (other[1] == "quest" and other[2] == way[2]) end
			hordeOnly = hordeOnly == nil and not still or (hordeOnly and not still)
		end
	end
end
check("a Horde quest is a way for the shaman and none for the warrior", hordeOnly == true)

io.write(("%d checks, %d failed\n"):format(checks, failures))
if failures > 0 then
	os.exit(1)
end
