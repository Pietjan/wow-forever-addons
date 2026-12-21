-- Offline checks for the Journal's Gear tab (Gear/Finder.lua, moved from
-- ForeverUpgrades/Core.lua): ForeverUpgrades' own harness
-- (scripts/foreverupgrades-test.lua) run on the Journal's copy, plus the
-- old finder and the new run side by side on the same game.
--
-- On ForeverData's real data and a stand-in game: ForeverUpgrades (for its
-- scoring, UpgradeArrow) and the Journal are loaded as their .toc files list
-- them, the list is made for a character, and what it says of each piece is
-- held against the data. The game answers the same for every item (a chest
-- piece that is an upgrade), so every piece of gear with a way to get it is
-- listed.
--   lua5.1 scripts/foreverjournal-gear-test.lua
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
		if k == "RegisterEvent" then return function(s, n) rawset(s, "events", rawget(s, "events") or {}); s.events[n] = true end end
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

local function Files(dir, toc)
	local files = {}
	for line in io.lines(dir .. toc) do
		if line:match("%S") and not line:match("^##") then files[#files + 1] = line end
	end
	return files
end
local files = Files(DIR, "ForeverUpgrades.toc")
local JOURNAL = "addons/ForeverJournal/"
local journalFiles = Files(JOURNAL, "ForeverJournal.toc")

-- What the Journal printed (ForeverUpgrades prints its own too).
local function said()
	local out = {}
	for _, line in ipairs(printed) do
		if line:find("Journal", 1, true) then out[#out + 1] = line end
	end
	return out
end

-- ForeverUpgrades and the Journal, loaded and logged in with the
-- ForeverData given (nil: not installed) as the character `who`. Returns
-- the Journal's Gear; `old` is ForeverUpgrades' own finder. journalOnly:
-- without ForeverUpgrades, as in the game since it was retired, so the
-- Journal's own arrow (Gear/Arrow.lua) scores.
local old, work
local function Load(fd, journalOnly)
	ForeverData, ForeverUpgradesDB, ForeverUpgradesFrame, ForeverJournalDB, UpgradeArrow = fd, nil, nil, nil, nil
	frames, printed, tick = {}, {}, nil
	old = {}
	for _, file in ipairs(journalOnly and {} or files) do
		assert(loadfile(DIR .. file))("ForeverUpgrades", old)
	end
	local root = {}
	for _, file in ipairs(journalFiles) do
		assert(loadfile(JOURNAL .. file))("ForeverJournal", root)
	end
	for _, name in ipairs({ "ForeverUpgrades", "ForeverJournal" }) do
		for _, f in ipairs(frames) do
			if f.scripts.OnEvent then f.scripts.OnEvent(f, "ADDON_LOADED", name) end
		end
	end
	work = root.Work
	return root.Gear
end

-- The list, made to the end: item -> its entry.
local function List(ns)
	ns.Run()
	local turns = 0
	-- The scan is a Work.lua job (the Journal's), the pass the ticker.
	while (tick or (work and work.Busy("gearScan"))) and turns < 100 do
		if work and work.Busy("gearScan") then
			work.Step()
		elseif tick then
			tick()
		end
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

local toc = io.open(JOURNAL .. "ForeverJournal.toc"):read("*a")
check("ForeverData and ForeverUpgrades are optional, QuestieDB is not asked for", toc:find("## OptionalDeps: [^\n]*ForeverData")
	and toc:find("## OptionalDeps: [^\n]*ForeverUpgrades") and not toc:find("QuestieDB", 1, true) and not toc:find("## Dependencies", 1, true))
local ns = Load(nil)
check("no ForeverData: nothing said, the arrows work", #said() == 0 and UpgradeArrow.IsUpgrade("|Hitem:1234|h[Robe]|h") == true, said()[1])
check("no ForeverData: the tab says what it needs", ns.Needs() == "Needs ForeverData, for where gear comes from.", ns.Needs())
local _, none = List(ns)
check("no ForeverData: no list is made", none == 0 and tick == nil)
ns = Load({ RequireContract = function() return false end, IDs = FD.IDs, Drops = FD.Drops, Vendors = FD.Vendors, QuestsOf = FD.QuestsOf, ZonesOf = FD.ZonesOf })
check("another layout: said once, no list", #said() == 1 and said()[1]:find("ForeverData does not fit", 1, true) and select(2, List(ns)) == 0, said()[1])
ns = Load({ RequireContract = function() return true end })
check("too old to list items: no list, nothing said", #said() == 0 and select(2, List(ns)) == 0)

-- A level 30 Horde shaman ---------------------------------------------------------

ns = Load(FD)
local listed, count = List(ns)
check("the list is made to the end", ns.phase == "done" and count > 500 and #said() == 0, ns.phase .. ", " .. count .. " pieces")

-- The same list as ForeverUpgrades' own finder, piece for piece.
do
	local before = listed
	local mine = List(old)
	local differ, example, n = 0, nil, 0
	for id, entry in pairs(mine) do
		n = n + 1
		local new = before[id]
		-- Since 2026-12-20 the drops of an item ForeverData has a crowd for
		-- are one way, where the first stood.
		local drops = 0
		for _, way in ipairs(entry.ways) do
			if way[1] == "drop" then drops = drops + 1 end
		end
		local ways, headline = #entry.ways, new and old.Headline(entry) == ns.Headline(new)
		if drops > 0 and FD.Item(id) and FD.Item(id).crowd then
			ways = ways - drops + 1
			headline = new and (entry.ways[1][1] == "drop") == (new.ways[1][1] == "crowd")
				and (entry.ways[1][1] == "drop" or old.Headline(entry):match("^[^+]*") == ns.Headline(new):match("^[^+]*"))
		end
		local same = new and math.abs(new.gain - entry.gain) < 1e-9 and #new.ways == ways and headline
		if not same then
			differ, example = differ + 1, example or id
		end
	end
	for id in pairs(before) do
		if not mine[id] then differ, example = differ + 1, example or id end
	end
	check("the same pieces, points and ways as ForeverUpgrades' finder (" .. n .. ")", differ == 0 and n == count, differ .. " differ, such as " .. tostring(example))
	ns.Run() -- the Journal's ticker again, for what follows
end

local KIND = { vendor = true, quest = true, craft = true, drop = true, crowd = true, object = true, inside = true, fished = true }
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
			elseif kind == "crowd" then
				local crowd = item and item.crowd
				if ref ~= id then fail("crowd of " .. ref .. " on " .. id) end
				if not (crowd and crowd.mobs >= 6) then fail("crowd of " .. id .. " that ForeverData has none for") end
			end
			local words = ns.Describe(way)
			if kind == "crowd" then
				words = (words:match("^World drop %(%d+ mobs") or words:match("^Drop in %u.- %(%d+ mobs")) and "Crowd: ." or words
			end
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

-- Looking ahead: the list as if level 40 ---------------------------------------

-- The game says what level each item needs, so Arrow.lua's own check counts.
local levelOne = C_Item.GetItemInfo
C_Item.GetItemInfo = function(what)
	local id = tonumber(what) or tonumber(tostring(what):match("item:(%d+)"))
	local item = id and FD.Item(id)
	return "Robe", "|Hitem:" .. tostring(id) .. "|h[Robe]|h", 2, 30, item and item.requiredLevel or 1, nil, nil, 1, "INVTYPE_CHEST"
end
-- As in the game: CanUseItem says no to an item above your level, and the
-- tooltip shows the level line red.
local RED, WHITE = { r = 1, g = 0.125, b = 0.125 }, { r = 1, g = 1, b = 1 }
local tipLines = {} -- link -> lines, for the checks below; else the level line
local function Needs(what)
	local id = tonumber(what) or tonumber(tostring(what):match("item:(%d+)"))
	local item = id and FD.Item(id)
	return item and item.requiredLevel or 1
end
local plainInstant = C_Item.GetItemInfoInstant
C_Item.GetItemInfoInstant = function(what) return tonumber(what) or tonumber(tostring(what):match("item:(%d+)")) end
local refused = {} -- item -> true: the game says no whatever the level
C_PlayerInfo = { CanUseItem = function(id) return not refused[id] and Needs(id) <= who.level end }
C_TooltipInfo = { GetHyperlink = function(link)
	if tipLines[link] then return { lines = tipLines[link] } end
	return { lines = { { leftText = "Robe", leftColor = WHITE }, { leftText = "Chest", leftColor = WHITE, rightText = "Cloth", rightColor = WHITE },
		{ leftText = "Requires Level " .. Needs(link), leftColor = Needs(link) > who.level and RED or WHITE } } }
end }
ns = Load(FD)
ns.SetLevel(40)
local ahead, aheadCount = List(ns)
C_Item.GetItemInfo = levelOne
local shaman40 = { level = 40, side = "horde", race = 6, class = 7 }
bad = Sound(ahead, shaman40)
check("at level 40: every way is open to a level 40 Horde shaman", bad == nil and aheadCount > count, bad or (aheadCount .. " against " .. count))
missing, example = Missing(ahead, shaman40)
check("at level 40: all gear open at 40 is listed", missing == 0, missing .. " missing, such as " .. tostring(example))
local needs35
for id in pairs(ahead) do
	if (FD.Item(id).requiredLevel or 0) > 30 then needs35 = id end
end
check("at level 40: gear that needs more than your level is in", needs35 ~= nil and listed[needs35] == nil)
check("at level 40: said in the status", ns.Level() == 40)
ns.SetLevel(30) -- your own
check("your own level typed: no look ahead", ns.Level() == nil)
ns.SetLevel(99)
check("past the level cap: the cap", ns.Level() == 60)
ns.SetLevel("")
local own, ownCount = List(ns)
check("box emptied: your own list again", ns.Level() == nil and ownCount == count)

-- What else is red on its tooltip, at a level to come.
C_Item.GetItemInfo = function(link) return "Tunic", link, 2, 40, 35, nil, nil, 1, "INVTYPE_CHEST" end
local LEATHER, FETCHING, PLAIN = "|Hitem:15128|h[Tunic]|h", "|Hitem:15129|h[Tunic]|h", "|Hitem:15130|h[Tunic]|h"
tipLines[LEATHER] = { { leftText = "Robust Tunic", leftColor = WHITE }, { leftText = "Chest", leftColor = WHITE, rightText = "Leather", rightColor = RED },
	{ leftText = "Requires Level 35", leftColor = RED } }
tipLines[FETCHING] = { { leftText = "Retrieving item information", leftColor = RED } }
refused[15128], refused[15129], refused[15130] = true, true, true
local leather, fetching, plain = UpgradeArrow.Evaluate(LEATHER, 40), UpgradeArrow.Evaluate(FETCHING, 40), UpgradeArrow.Evaluate(PLAIN, 40)
check("level to come: red armour type is no use", leather and leather.score == nil)
check("level to come: still fetching is no answer yet", fetching == nil)
check("level to come: only the level red is of use", plain and plain.score and plain.upgrade)
check("level to come: too high for it is still no use", UpgradeArrow.Evaluate(PLAIN, 34) and UpgradeArrow.Evaluate(PLAIN, 34).score == nil)
check("your own level: the game's no stands", UpgradeArrow.Evaluate(PLAIN) and UpgradeArrow.Evaluate(PLAIN).score == nil)
C_PlayerInfo, C_TooltipInfo, C_Texture = nil, nil, nil
C_Item.GetItemInfoInstant = plainInstant
C_Item.GetItemInfo = levelOne

-- Arrow.lua answers for another level apart from yours.
local needsInfo = C_Item.GetItemInfo
C_Item.GetItemInfo = function() return "Robe", "|Hitem:777|h[Robe]|h", 2, 40, 35, nil, nil, 1, "INVTYPE_CHEST" end
local now, later40 = UpgradeArrow.Evaluate("|Hitem:777|h[Robe]|h"), UpgradeArrow.Evaluate("|Hitem:777|h[Robe]|h", 40)
local again = UpgradeArrow.Evaluate("|Hitem:777|h[Robe]|h")
check("arrow: a level 35 item is no use at 30, of use at 40, still none at 30 after", now and now.score == nil and later40 and later40.score
	and later40.upgrade and again and again.score == nil)
check("arrow: your own level asked for is your own answer", UpgradeArrow.Evaluate("|Hitem:777|h[Robe]|h", 30) == now)
C_Item.GetItemInfo = needsInfo

-- Cheap on the auction house ------------------------------------------------------

-- A stand-in Auctionator: item -> copper, and days since seen.
local prices, ages = {}, {}
local function Priced(name, book)
	return function(_, id) return book[id] end
end
local bound = {} -- item -> true: binds when picked up
local plainInfo = C_Item.GetItemInfo
C_Item.GetItemInfo = function(id)
	return "Robe", "|Hitem:" .. id .. "|h[Robe]|h", 2, 30, 1, nil, nil, 1, "INVTYPE_CHEST", nil, nil, 4, 1, bound[id] and 1 or 2
end

-- Three listed pieces, and one out of reach: dropped only by mobs far above.
local picks = {}
for id in pairs(listed) do
	if #picks < 3 then picks[#picks + 1] = id end
end
table.sort(picks)
local cheapOne, dearOne, boundOne = picks[1], picks[2], picks[3]
local far
for _, id in ipairs(FD.IDs("item")) do
	local item = FD.Item(id)
	if not far and (item.class == 2 or item.class == 4) and (item.requiredLevel or 0) <= 30 and not listed[id] and not ns.ignore[id]
		and not item.name:lower():find("test") and #FD.Vendors(id) == 0 and #FD.QuestsOf("item", id) == 0 then
		local drops, reach = FD.Drops(id), false
		for _, drop in ipairs(drops) do
			local npc = drop.kind == "npc" and FD.Npc(drop.id)
			reach = reach or not npc or (npc.minLevel or 0) <= 35
		end
		if #drops > 0 and not reach then far = id end
	end
end
check("found an out-of-reach drop for the auction checks", far ~= nil)
-- One more, for sale, that scores nothing in an empty slot: not worth it.
local nothingOne = picks[1] and nil
for id in pairs(listed) do
	if id ~= cheapOne and id ~= dearOne and id ~= boundOne and (nothingOne == nil or id < nothingOne) then nothingOne = id end
end
local plainStats = C_Item.GetItemStats
C_Item.GetItemStats = function(link)
	if tostring(link):find("item:" .. nothingOne .. "|", 1, true) then return {} end
	return plainStats(link)
end
prices = { [cheapOne] = 50000, [dearOne] = 500000, [boundOne] = 20000, [far or 0] = 10000, [nothingOne] = 100 }
ages = { [cheapOne] = 0, [far or 0] = 3 }
bound[boundOne] = true
Auctionator = { API = { v1 = { GetAuctionPriceByItemID = Priced("price", prices), GetAuctionAgeByItemID = Priced("age", ages) } } }

ns = Load(FD)
local plain, plainCount = List(ns)
check("Auctionator there, box not ticked: the list is as without it", plainCount == count and plain[far or 0] == nil, plainCount .. " against " .. count)

ns = Load(FD)
ns.db.auction = true
local ah, ahCount = List(ns)
check("on the AH: only tradeable pieces priced at or under 10 g", ahCount == 2 and ah[cheapOne] and ah[far or 0] and not ah[dearOne] and not ah[boundOne], ahCount)
check("on the AH: what scores nothing in an empty slot is not listed", nothingOne and not ah[nothingOne])
check("on the AH: a drop out of reach counts when it is for sale", ah[far or 0] and ah[far].ways[1][1] == "auction" and #ah[far].ways == 1)
check("on the AH: the auction house is the first way, the others follow", ah[cheapOne] and ah[cheapOne].ways[1][1] == "auction"
	and #ah[cheapOne].ways == #listed[cheapOne].ways + 1)
check("on the AH: price and age in words (the Journal's money)", ah[far or 0] and ns.Describe(ah[far].ways[1]) == "Auction house: 1g 00s (seen 3 days ago)"
	and ns.Describe(ah[cheapOne].ways[1]) == "Auction house: 5g 00s (seen today)", ah[far or 0] and ns.Describe(ah[far].ways[1]))
check("on the AH: points per gold, cheaper first at the same points", ah[far or 0] and ah[cheapOne]
	and math.abs(ah[far].perGold - ah[far].gain) < 1e-9 and math.abs(ah[cheapOne].perGold - ah[cheapOne].gain / 5) < 1e-9
	and ns.Better(ah[far], ah[cheapOne]) and not ns.Better(ah[cheapOne], ah[far]))
ns.SetAuctionCap("60")
ns.Collect()
local raised = 0
for _, list in pairs(ns.results) do raised = raised + #list end
check("a higher cap lists the dearer piece, without a new scan", raised == 3 and ns.phase == "done" and tick == nil and ns.AuctionCap() == 60, raised)

-- Seen at the auction house since: in the list once it is closed.
local later
for id in pairs(listed) do
	if not prices[id] and (later == nil or id < later) then later = id end
end
prices[later] = 30000
for _, f in ipairs(frames) do
	if f.scripts.OnEvent and rawget(f, "events") and f.events.AUCTION_HOUSE_CLOSED then f.scripts.OnEvent(f, "AUCTION_HOUSE_CLOSED") end
end
local afterClose = List(ns)
check("a piece put up since is listed once the auction house closes", afterClose[later] ~= nil)

-- Switching lists collects the same items again: no scan, no pass.
local function Idle() return not work.Busy("gearScan") and tick == nil and ns.phase == "done" end
ns.ShowAuction(false)
check("box unticked: no new scan", Idle(), tostring(ns.phase))
local back, backCount = List(ns)
check("box unticked: the usual list again, no prices", backCount == count and back[cheapOne].perGold == nil and back[cheapOne].ways[1][1] ~= "auction", backCount)
check("box unticked: the piece only for sale left out", back[far or 0] == nil)
ns.ShowAuction(true)
check("box ticked again: no new scan", Idle(), tostring(ns.phase))
local again, againCount = List(ns)
check("box ticked again: the auction house list as before", againCount == 4 and again[far or 0] ~= nil and again[later] ~= nil, againCount)

-- Seen at the auction house while the usual list is shown: ticking the
-- box then looks again, once.
ns.ShowAuction(false)
List(ns)
local later2
for id in pairs(listed) do
	if not prices[id] and id ~= later and (later2 == nil or id < later2) then later2 = id end
end
prices[later2] = 30000
for _, f in ipairs(frames) do
	if f.scripts.OnEvent and rawget(f, "events") and f.events.AUCTION_HOUSE_CLOSED then f.scripts.OnEvent(f, "AUCTION_HOUSE_CLOSED") end
end
check("closed with the usual list shown: no scan yet", Idle(), tostring(ns.phase))
ns.ShowAuction(true)
local moved = List(ns)
check("then the box ticked: looked again, the new piece listed", moved[later2] ~= nil)
ns.ShowAuction(false)
check("and unticked: no scan", Idle(), tostring(ns.phase))
List(ns)

Auctionator = nil
ns = Load(FD)
ns.db.auction = true
List(ns)
check("on the AH without Auctionator: the tab can tell", ns.HasPrices() == false)
C_Item.GetItemInfo = plainInfo
C_Item.GetItemStats = plainStats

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

-- Arrows for gear needing a few levels more (Arrow.lua) ------------------------

-- A level 30 shaman wearing a chest piece of 5 Stamina, shown pieces of 10
-- that need the level in their link ("item:<id>:<level>") and would be an
-- upgrade there; Baganator's corner widget and the tooltip are watched.
who = { level = 30, class = 7, classFile = "SHAMAN", race = 6, faction = "Horde" }
local WORN = "|Hitem:9999|h[Worn]|h"
local function Piece(id, level) return ("|Hitem:%d:%d|h[Piece]|h"):format(id, level) end
local function LevelOf(link) return tonumber(link:match("item:%d+:(%d+)")) or 1 end
local savedInfo, savedInstant, savedStats, savedInv = C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink
local weak = {} -- item ids that score less than what is worn
C_Item.GetItemInfo = function(link) return "Piece", link, 2, 30, LevelOf(link), nil, nil, 1, "INVTYPE_CHEST" end
C_Item.GetItemInfoInstant = function(link) return tonumber(link:match("item:(%d+)")) end
C_Item.GetItemStats = function(link)
	local id = tonumber(link:match("item:(%d+)"))
	return { ITEM_MOD_STAMINA_SHORT = (link == WORN or weak[id]) and 5 or 10 }
end
function GetInventoryItemLink() return WORN end
C_TooltipComparison = { GetItemComparisonInfo = function() return { method = 0, item = { hyperlink = WORN } } end }
C_PlayerInfo = { CanUseItem = function(id) return true end }
local otherRed = {} -- item ids with another red line on the tooltip than the level
C_PlayerInfo.CanUseItem = function(id) return false end -- the game counts your level: every piece here needs more
C_TooltipInfo = { GetHyperlink = function(link)
	local red = { r = 1, g = 0.125, b = 0.125 }
	local lines = { { leftText = "Piece" }, { leftText = ("Requires Level %d"):format(LevelOf(link)), leftColor = red } }
	if otherRed[tonumber(link:match("item:(%d+)"))] then lines[#lines + 1] = { leftText = "Mail", leftColor = red } end
	return { lines = lines }
end }
local widget
Baganator = { API = { RegisterCornerWidget = function(_, _, fn) widget = fn end } }
local postCall
Enum.TooltipDataType = { Item = 0 }
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) postCall = fn end }
C_Texture = { GetAtlasInfo = function() return {} end }
local savedTooltip = GameTooltip
ns = Load(FD)
local function Corner(link)
	local arrow = { SetAtlas = function() end, SetTexture = function() end }
	function arrow:SetDesaturated(v) self.grey = v end
	function arrow:SetVertexColor(r, g, b) self.color = { r, g, b } end
	local shown = widget(arrow, { itemLink = link })
	return shown, arrow
end
local function Lines(link)
	local lines = {}
	GameTooltip = { GetItem = function() return "Piece", link end, AddLine = function(_, text) lines[#lines + 1] = text end,
		AddDoubleLine = function(_, text) lines[#lines + 1] = text end }
	postCall(GameTooltip, {})
	return lines
end
function IsAltKeyDown() return false end
check("future arrows: Baganator and the tooltip are hooked", widget ~= nil and postCall ~= nil)
if widget and postCall then
	local soon, edge, far = Piece(101, 33), Piece(102, 35), Piece(103, 36)
	local shown, arrow = Corner(soon)
	check("3 levels ahead and better: a yellow arrow", shown == true and arrow.grey == true and arrow.color and arrow.color[1] == 1 and arrow.color[3] == 0)
	check("3 levels ahead: IsUpgrade stays now only", UpgradeArrow.IsUpgrade(soon) == false)
	check("3 levels ahead: UpgradeKind says later (LootRolls)", UpgradeArrow.UpgradeKind(soon) == "later")
	local rollArrow = { SetAtlas = function() end, SetTexture = function() end }
	function rollArrow:SetDesaturated(v) self.grey = v end
	function rollArrow:SetVertexColor(r, g, b) self.color = { r, g, b } end
	UpgradeArrow.SetArrowKind(rollArrow, "later")
	check("SetArrowKind later: yellow", rollArrow.grey == true and rollArrow.color[1] == 1 and rollArrow.color[3] == 0)
	UpgradeArrow.SetArrowKind(rollArrow, "now")
	check("SetArrowKind now: green again", rollArrow.grey == false and rollArrow.color[2] == 1 and rollArrow.color[3] == 1)
	check("6 levels ahead: UpgradeKind false", UpgradeArrow.UpgradeKind(Piece(107, 36)) == false)
	-- The ADD copy that makes the yellow bright: made once, painted yellow,
	-- above the arrow, and shown and hidden with it.
	local savedHook = hooksecurefunc
	function hooksecurefunc(t, name, fn)
		local orig = t[name]
		t[name] = function(...) orig(...); fn(...) end
	end
	local function Tex(parent, sublevel)
		local t = { shown = false, sublevel = sublevel, parent = parent }
		function t:SetAtlas() end
		function t:SetTexture() end
		function t:SetDesaturated(v) self.grey = v end
		function t:SetVertexColor(r, g, b) self.color = { r, g, b } end
		function t:SetBlendMode(m) self.blend = m end
		function t:SetAllPoints(o) self.over = o end
		function t:GetDrawLayer() return "OVERLAY", self.sublevel end
		function t:GetParent() return self.parent end
		function t:Show() self.shown = true end
		function t:Hide() self.shown = false end
		function t:SetShown(v) self.shown = v and true or false end
		function t:IsShown() return self.shown end
		return t
	end
	local made = {}
	local frame = { CreateTexture = function(self, _, layer, _, sublevel) local t = Tex(self, sublevel); made[#made + 1] = t; return t end }
	local arrow6 = Tex(frame, 6)
	arrow6:Show()
	UpgradeArrow.SetArrowKind(arrow6, "later")
	local glow = made[1]
	check("yellow arrow: one ADD copy above it, painted yellow and shown", #made == 1 and glow.blend == "ADD" and glow.sublevel == 7
		and glow.over == arrow6 and glow.grey == true and glow.color[1] == 1 and glow.color[3] == 0 and glow.shown == true)
	arrow6:Hide()
	check("yellow arrow hidden: the copy too", glow.shown == false)
	arrow6:SetShown(true)
	check("yellow arrow shown again: the copy too", glow.shown == true)
	UpgradeArrow.SetArrowKind(arrow6, "now")
	check("green again: the copy hides, none new", glow.shown == false and #made == 1)
	arrow6:Show()
	check("green arrow shown: the copy stays hidden", glow.shown == false)
	UpgradeArrow.SetArrowKind(arrow6, "later")
	check("yellow again: the same copy comes back", glow.shown == true and #made == 1)
	hooksecurefunc = savedHook
	local lines = Lines(soon)
	check("3 levels ahead: the tooltip says the level and the points", #lines == 1 and lines[1]:find("Upgrade at level 33", 1, true) and lines[1]:find("+1.5", 1, true), lines[1])
	check("5 levels ahead still counts", (Corner(edge)) == true)
	check("6 levels ahead: no arrow, no line", (Corner(far)) == false and #Lines(far) == 0)
	weak[104] = true
	check("ahead but not better: no arrow", (Corner(Piece(104, 33))) == false)
	otherRed[105] = true
	check("ahead but unusable for more than the level: no arrow", (Corner(Piece(105, 33))) == false)
	C_PlayerInfo.CanUseItem = function() return true end
	local now, nowArrow = Corner(Piece(106, 30))
	check("at your level and better: the green arrow", now == true and nowArrow.grey == false and nowArrow.color[1] == 1 and nowArrow.color[2] == 1)
	local nowLines = Lines(Piece(106, 30))
	check("at your level: UpgradeKind says now", UpgradeArrow.UpgradeKind(Piece(106, 30)) == "now")
	check("at your level: the usual line, no level", #nowLines == 1 and nowLines[1]:find("Upgrade|r +1.5", 1, true) ~= nil, nowLines[1])
end
GameTooltip, Baganator, TooltipDataProcessor, widget, postCall = savedTooltip, nil, nil, nil, nil
C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink = savedInfo, savedInstant, savedStats, savedInv
C_TooltipComparison = { GetItemComparisonInfo = function() end }
C_PlayerInfo, C_TooltipInfo, C_Texture = nil, nil, nil

-- An answer that no longer holds is not shown ----------------------------------

-- A priest with two specs, each against its own equipment set (both hold
-- the robe worn): a robe of 21 spell power is an upgrade for the damage
-- spec (+9.3) and not for the healing one. After a switch, items the game
-- has nothing on for a moment must not keep the old spec's answer (seen in
-- game 2026-12-12: Elemental Raiment listed under Holy with Smite's +9.3,
-- gone after a /reload).
do
	local savedWho, savedInfo, savedInstant, savedStats, savedInv, savedSets, savedTime =
		who, C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink, C_EquipmentSet, GetTime
	who = { level = 40, class = 5, classFile = "PRIEST", race = 5, faction = "Horde" }
	local clock, missing = 0, {}
	GetTime = function() return clock end
	local function IdOf(x) return tonumber(x) or tonumber(tostring(x):match("item:(%d+)")) end
	C_Item.GetItemInfo = function(x)
		local id = IdOf(x)
		if missing[id] then return nil end
		return "Robe", "|Hitem:" .. id .. "|h[Robe]|h", 2, 30, 1, nil, nil, 1, "INVTYPE_CHEST"
	end
	C_Item.GetItemInfoInstant = IdOf
	C_Item.GetItemStats = function(link)
		if IdOf(link) == 100 then
			return { RESISTANCE0_NAME = 54, ITEM_MOD_STAMINA_SHORT = 7, ITEM_MOD_SPIRIT_SHORT = 12,
				ITEM_MOD_SPELL_HEALING_DONE_SHORT = 26, ITEM_MOD_SPELL_POWER_SHORT = 9 }
		end
		return { RESISTANCE0_NAME = 59, ITEM_MOD_SPELL_POWER_SHORT = 21 }
	end
	GetInventoryItemLink = function(_, slot) return slot == 5 and "|Hitem:100|h[Civinad Robes]|h" or nil end
	local names = { [0] = "Healing", [1] = "Smite" }
	C_EquipmentSet = {
		GetEquipmentSetIDs = function() return { 0, 1 } end,
		GetEquipmentSetInfo = function(id) return names[id] end,
		GetItemIDs = function() return { [5] = 100 } end,
		GetIgnoredSlots = function() return {} end,
	}
	local ns = Load(FD)
	local db = ForeverUpgradesDB.characters["Tester-Realm"]
	db.sets.shadow, db.sets.holy = 1, 0
	UpgradeArrow.SetSpec("shadow")
	local smite, n = List(ns)
	local id = next(smite)
	check("stale: the damage spec lists the robes", n > 5 and math.abs(smite[id].gain - 9.3) < 0.05, id and smite[id].gain)
	local gone = {}
	for listed in pairs(smite) do
		if #gone < 5 then
			gone[#gone + 1] = listed
			missing[listed] = true
		end
	end
	UpgradeArrow.SetSpec("holy")
	local holy, during = List(ns)
	check("stale: after the switch, items the game has nothing on are not listed with the old answer", during == 0, during)
	check("stale: the pass waits for them", ns.phase == "load")
	for _, listed in ipairs(gone) do
		missing[listed] = nil
	end
	local _, after = List(ns)
	check("stale: once the game answers, they are judged for the healing spec and the pass ends", after == 0 and ns.phase == "done", after .. " " .. tostring(ns.phase))
	-- One the game never answers for again: the pass ends without it.
	missing[gone[1]] = true
	UpgradeArrow.SetSpec("shadow")
	local _, back = List(ns)
	check("stale: back on the damage spec, all but the unanswered one are listed", back == n - 1, back)
	clock = 100
	List(ns)
	check("stale: given up on, the pass ends", ns.phase == "done")
	who, C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink, C_EquipmentSet, GetTime =
		savedWho, savedInfo, savedInstant, savedStats, savedInv, savedSets, savedTime
end

-- A priest holding a staff (seen in game 2026-12-18: no off hand listed,
-- as each was weighed alone against the whole staff). A one-hander and an
-- off hand are weighed as a pair against it: each listed with the best of
-- the other hand.
do
	local savedWho, savedInfo, savedInstant, savedStats, savedInv, savedCompare, savedUse =
		who, C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink, C_TooltipComparison, C_PlayerInfo
	who = { level = 40, class = 5, classFile = "PRIEST", race = 5, faction = "Horde" }
	local STAFF, SPHERE, STAR, HAMMER, BLADE, SHIELD = 271767, 7610, 7555, 2194, 12976, 2129
	local slot = { [STAFF] = "INVTYPE_2HWEAPON", [SPHERE] = "INVTYPE_HOLDABLE", [STAR] = "INVTYPE_HOLDABLE",
		[HAMMER] = "INVTYPE_WEAPON", [BLADE] = "INVTYPE_WEAPONMAINHAND", [SHIELD] = "INVTYPE_SHIELD" }
	local stats = {
		[STAFF] = { ITEM_MOD_SPELL_POWER_SHORT = 20, ITEM_MOD_INTELLECT_SHORT = 10 },
		[SPHERE] = { ITEM_MOD_INTELLECT_SHORT = 6 },
		[STAR] = { ITEM_MOD_INTELLECT_SHORT = 4 },
		[HAMMER] = { ITEM_MOD_SPELL_POWER_SHORT = 25 },
		[BLADE] = { ITEM_MOD_SPELL_POWER_SHORT = 23 },
		[SHIELD] = { ITEM_MOD_INTELLECT_SHORT = 20 },
	}
	local function IdOf(x) return tonumber(x) or tonumber(tostring(x):match("item:(%d+)")) end
	local function Link(id) return "|Hitem:" .. id .. "|h[Item " .. id .. "]|h" end
	local hands = STAFF
	C_Item.GetItemInfo = function(x)
		local id = IdOf(x)
		return "Item " .. id, Link(id), 2, 30, 1, nil, nil, 1, slot[id] or "INVTYPE_CHEST"
	end
	C_Item.GetItemInfoInstant = IdOf
	C_Item.GetItemStats = function(link) return stats[IdOf(link)] or {} end
	GetInventoryItemLink = function(_, s) return s == 16 and Link(hands) or nil end
	C_TooltipComparison = { GetItemComparisonInfo = function() return { method = 0, item = { hyperlink = Link(hands) } } end }
	C_PlayerInfo = { CanUseItem = function(id) return id ~= SHIELD end } -- a priest bears no shield
	local ns = Load(FD)
	UpgradeArrow.SetSpec("holy")
	local listed = List(ns)
	local function Score(id) return UpgradeArrow.Evaluate(Link(id)).score end
	local staff = Score(STAFF)
	local function Gain(id) return listed[id] and listed[id].gain end
	local function With(id) return listed[id] and listed[id].with and listed[id].with.id end
	local function Near(a, b) return a and b and math.abs(a - b) < 1e-6 end
	local all = true
	for _, id in ipairs({ SPHERE, STAR, HAMMER, BLADE }) do
		all = all and #(FD.Vendors(id)) + #(FD.Drops(id)) + #(FD.QuestsOf("item", id)) > 0
	end
	check("pairs: the test's items have ways in ForeverData", all)
	check("pairs: an off hand or a one-hander alone is less than the staff", Score(SPHERE) < staff and Score(HAMMER) < staff and Score(BLADE) < staff)
	check("pairs: the off hand is listed, with the best one-hander", listed[SPHERE] and listed[SPHERE].group == "Off hand" and With(SPHERE) == HAMMER,
		tostring(listed[SPHERE] and listed[SPHERE].group) .. " with " .. tostring(With(SPHERE)))
	check("pairs: its gain is the pair's over the staff", Near(Gain(SPHERE), Score(SPHERE) + Score(HAMMER) - staff), Gain(SPHERE))
	check("pairs: the second off hand, with the same one-hander", With(STAR) == HAMMER and Near(Gain(STAR), Score(STAR) + Score(HAMMER) - staff), Gain(STAR))
	check("pairs: the one-hander is listed under the main hand, with the best off hand", listed[HAMMER] and listed[HAMMER].group == "Weapon"
		and With(HAMMER) == SPHERE and Near(Gain(HAMMER), Score(HAMMER) + Score(SPHERE) - staff), Gain(HAMMER))
	check("pairs: a weaker one-hander is still listed when the pair beats the staff",
		Score(BLADE) + Score(SPHERE) > staff and With(BLADE) == SPHERE, Gain(BLADE))
	check("pairs: a shield the class cannot use is neither listed nor a partner", listed[SHIELD] == nil and With(HAMMER) ~= SHIELD)
	-- Without an off hand worth having, a one-hander stands alone.
	stats[SPHERE], stats[STAR] = {}, {}
	UpgradeArrow.SetSpec("shadow")
	UpgradeArrow.SetSpec("holy")
	listed = List(ns)
	check("pairs: off hands with nothing are not listed", listed[SPHERE] == nil and listed[STAR] == nil)
	check("pairs: a one-hander alone, under the staff, is not listed", listed[HAMMER] == nil and listed[BLADE] == nil)
	stats[SPHERE], stats[STAR] = { ITEM_MOD_INTELLECT_SHORT = 6 }, { ITEM_MOD_INTELLECT_SHORT = 4 }
	-- Holding a one-hander: no pairs, the usual answers.
	hands = BLADE
	UpgradeArrow.SetSpec("shadow")
	UpgradeArrow.SetSpec("holy")
	listed = List(ns)
	check("pairs: with a one-hander held, the better one-hander is listed alone",
		listed[HAMMER] and With(HAMMER) == nil and Near(Gain(HAMMER), Score(HAMMER) - Score(BLADE)), Gain(HAMMER))
	who, C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink, C_TooltipComparison, C_PlayerInfo =
		savedWho, savedInfo, savedInstant, savedStats, savedInv, savedCompare, savedUse
end

-- A warrior who can dual wield, holding a sword and a buckler (the user's
-- screenshot, 2026-12-20: Bronze Shortsword listed under the main hand as
-- "+48.2", weighed in place of the buckler at full dps). A one-hander that
-- does most in the off hand is listed there, its dps at half.
do
	local savedWho, savedInfo, savedInstant, savedStats, savedInv, savedCompare, savedUse, savedDual =
		who, C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink, C_TooltipComparison, C_PlayerInfo, CanDualWield
	who = { level = 20, class = 1, classFile = "WARRIOR", race = 2, faction = "Horde" }
	local SABRE, BUCKLER, SHORT, BETTER = 900001, 900002, 2194, 12976 -- the last two: ids with ways in ForeverData
	local slot = { [SABRE] = "INVTYPE_WEAPON", [BUCKLER] = "INVTYPE_SHIELD", [SHORT] = "INVTYPE_WEAPON", [BETTER] = "INVTYPE_WEAPON" }
	local stats = {
		[SABRE] = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20.4, ITEM_MOD_ATTACK_POWER_SHORT = 16 },
		[BUCKLER] = { RESISTANCE0_NAME = 642, ITEM_MOD_STAMINA_SHORT = 8, ITEM_MOD_SPIRIT_SHORT = 3 },
		[SHORT] = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 12.2, ITEM_MOD_AGILITY_SHORT = 3 },
		[BETTER] = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 25 },
	}
	local function IdOf(x) return tonumber(x) or tonumber(tostring(x):match("item:(%d+)")) end
	local function Link(id) return "|Hitem:" .. id .. "|h[Item " .. id .. "]|h" end
	C_Item.GetItemInfo = function(x)
		local id = IdOf(x)
		return "Item " .. id, Link(id), 2, 20, 1, nil, nil, 1, slot[id] or "INVTYPE_CHEST"
	end
	C_Item.GetItemInfoInstant = IdOf
	C_Item.GetItemStats = function(link) return stats[IdOf(link)] or {} end
	GetInventoryItemLink = function(_, s) return s == 16 and Link(SABRE) or s == 17 and Link(BUCKLER) or nil end
	C_TooltipComparison = { GetItemComparisonInfo = function()
		return { method = 0, item = { hyperlink = Link(SABRE) }, additionalItems = { { hyperlink = Link(BUCKLER) } } }
	end }
	C_PlayerInfo = { CanUseItem = function() return true end }
	function CanDualWield() return true end
	local ns = Load(FD, true)
	UpgradeArrow.SetSpec("damage")
	local listed = List(ns)
	local function Near(a, b) return a and b and math.abs(a - b) < 0.05 end
	local short, better = listed[SHORT], listed[BETTER]
	check("dual wield: the Shortsword is listed under Off hand", short and short.group == "Off hand", short and short.group)
	check("dual wield: its gain is Sabre + Shortsword (half dps) over Sabre + Buckler, not 48.2",
		short and Near(short.gain, 109.2 + 32.9 - 124.44), short and short.gain)
	check("dual wield: a sword better than the Sabre is listed under the main hand",
		better and better.group == "Weapon" and Near(better.gain, 125 + 58.2 - 124.44), better and better.gain)

	-- Weapon style on the spec: with a shield, one-handers against the main hand.
	UpgradeArrow.SetStyle("damage", "shield")
	listed = List(ns)
	short, better = listed[SHORT], listed[BETTER]
	check("shield style: the Shortsword is not listed", short == nil, short and short.gain)
	check("shield style: the better sword under the main hand, +15.8 over the Sabre",
		better and better.group == "Weapon" and Near(better.gain, 125 - 109.2), better and better.gain)
	UpgradeArrow.SetStyle("damage", "any")

	who, C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.GetItemStats, GetInventoryItemLink, C_TooltipComparison, C_PlayerInfo, CanDualWield =
		savedWho, savedInfo, savedInstant, savedStats, savedInv, savedCompare, savedUse, savedDual
end

-- Sources, on the usual character (a level 30 Horde shaman to whom every
-- piece is an upgrade).
do
	who = { level = 30, class = 7, classFile = "SHAMAN", race = 6, faction = "Horde" }
	local ns = Load(FD)
	-- Drops hidden. What stays has a way that is no drop, shown
	-- first; what goes had only drops.
	local DROPS = { drop = true, crowd = true, object = true, inside = true, fished = true }
	local all = List(ns)
	local full = {}
	for id, entry in pairs(all) do
		local kinds = {}
		for _, way in ipairs(entry.ways) do kinds[#kinds + 1] = way[1] end
		full[id] = kinds
	end
	ns.ShowSource("drop", false)
	check("sources: drops hidden", ns.SourceShown("drop") == false and ns.SourceShown("quest") == true)
	local some = List(ns)
	local bad, kept, gone, wrongGone = nil, 0, 0, nil
	for id, entry in pairs(some) do
		kept = kept + 1
		local first = entry.ways[1]
		if first and DROPS[first[1]] then bad = id end
	end
	for id, kinds in pairs(full) do
		if not some[id] then
			gone = gone + 1
			for _, kind in ipairs(kinds) do
				if not DROPS[kind] then wrongGone = id end
			end
		end
	end
	check("sources: what stays leads with a way that is no drop", bad == nil and kept > 0, bad)
	check("sources: only gear with nothing but drops goes", gone > 0 and wrongGone == nil, tostring(wrongGone) .. ", " .. gone .. " gone")
	ns.ShowSource("drop", true)
	local _, back = List(ns)
	local _, before = 0, 0
	for _ in pairs(all) do before = before + 1 end
	check("sources: ticked again, the whole list is back", back == before, back .. " against " .. before)
end

-- Many mobs: one line ("World drop", "Zone drop: X", "Drop in X") for an
-- item that is not bound on pickup; every mob for one that is (the user,
-- 2026-12-20, on a Kaleidoscope Chain tooltip with 63 drop lines).
do
	who = { level = 30, class = 7, classFile = "SHAMAN", race = 6, faction = "Horde" }
	local savedInfo = C_Item.GetItemInfo
	local bound = {} -- item ID -> bound on pickup
	C_Item.GetItemInfo = function(x)
		local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)")) or 1234
		return "Robe", "|Hitem:" .. id .. "|h[Robe]|h", 2, 30, 1, nil, nil, 1, "INVTYPE_CHEST", nil, nil, nil, nil, bound[id] and 1 or 2
	end
	local KALEIDOSCOPE
	for _, id in ipairs(FD.IDs("item")) do
		local item = FD.Item(id)
		if item and item.name == "Kaleidoscope Chain" then KALEIDOSCOPE = id end
	end
	-- A crowd item to bind on pickup: one of the first listed with many mobs.
	local ns = Load(FD)
	local listed = List(ns)
	local kinds, mixed, few, fewOne = {}, nil, 0, nil
	local crowded
	for id, entry in pairs(listed) do
		local crowd, drops = 0, 0
		for _, way in ipairs(entry.ways) do
			if way[1] == "crowd" then crowd = crowd + 1 elseif way[1] == "drop" then drops = drops + 1 end
		end
		if crowd > 0 then
			if crowd > 1 or drops > 0 then mixed = id end
			local text = ns.Describe({ "crowd", id })
			local kind = text:match("^World drop") and "world" or text:match("^Zone drop: ") and "zone" or text:match("^Drop in ") and "instance" or text
			kinds[kind] = (kinds[kind] or 0) + 1
			crowded = crowded or id
		elseif drops > 0 then
			few = few + 1
			if FD.Item(id) and FD.Item(id).crowd then fewOne = id end
		end
	end
	check("crowd: one line, no mob lines with it", crowded and mixed == nil, mixed)
	check("crowd: world, zone and instance lines all occur", (kinds.world or 0) > 0 and (kinds.zone or 0) > 0 and (kinds.instance or 0) > 0,
		("world %s, zone %s, instance %s"):format(tostring(kinds.world), tostring(kinds.zone), tostring(kinds.instance)))
	for kind in pairs(kinds) do
		check("crowd: only the three wordings", kind == "world" or kind == "zone" or kind == "instance", kind)
	end
	check("crowd: an item with no crowd keeps its mob lines, and none that has one", few > 0 and fewOne == nil, fewOne)
	local kal = KALEIDOSCOPE and listed[KALEIDOSCOPE]
	local kalText = kal and ns.Describe(kal.ways[1])
	check("crowd: Kaleidoscope Chain is a world drop", kalText and kalText:match("^World drop %(%d+ mobs, %d+%-%d+%)$"), kalText)
	-- Bound on pickup: every mob again.
	bound[crowded] = true
	local ns2 = Load(FD)
	local again = List(ns2)
	local back = again[crowded]
	local drops, crowd = 0, 0
	for _, way in ipairs(back and back.ways or {}) do
		if way[1] == "drop" then drops = drops + 1 elseif way[1] == "crowd" then crowd = crowd + 1 end
	end
	check("crowd: bound on pickup, every mob is listed", back and crowd == 0 and drops >= 1, drops .. " drops, " .. crowd .. " crowd")
	C_Item.GetItemInfo = savedInfo
end

-- The scan with a running clock: a few milliseconds a frame -------------------------

do
	who = { level = 30, class = 7, classFile = "SHAMAN", race = 6, faction = "Horde" }
	local stand = debugprofilestop
	debugprofilestop = function() return os.clock() * 1000 end
	local gear = Load(FD)
	-- Drop lists read while the scan ran, and those it could not pause in.
	local drops, lists, whole = FD.Drops, 0, 0
	FD.Drops = function(id, pause)
		lists = lists + 1
		if pause ~= work.Pause then whole = whole + 1 end
		return drops(id, pause)
	end
	gear.Run()
	local frames, longest, total = 0, 0, 0
	while work.Busy("gearScan") and frames < 100000 do
		local t0 = os.clock()
		work.Step()
		local ms = (os.clock() - t0) * 1000
		longest, total, frames = math.max(longest, ms), total + ms, frames + 1
	end
	debugprofilestop, FD.Drops = stand, drops
	check("scan: a frame can end within a drop list", lists > 0 and whole == 0, whole .. " of " .. lists .. " read whole")
	check("scan: done, in many frames", gear.phase == "load" and frames > 50, gear.phase .. " after " .. frames)
	check("scan: no frame over 8 ms", longest <= 8, ("%.1f ms"):format(longest))
	io.write(("scan: %d frames, %.0f ms of work, longest %.1f ms (about %.1f s at 60 frames a second)\n"):format(frames, total, longest, frames / 60))
end

io.write(("%d checks, %d failed\n"):format(checks, failures))
if failures > 0 then
	os.exit(1)
end
