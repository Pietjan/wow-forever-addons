-- Offline checks for ForeverRecorder: the game's API stood in for, the
-- addon's files loaded as the game does, its events fired, and what it
-- writes into ForeverRecorderDB checked. Secret values are stood in for by
-- a table issecretvalue knows.
--   lua5.1 scripts/foreverrecorder-test.lua
local dir = "addons/ForeverRecorder/"
local failures = 0

local function check(name, ok, detail)
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail and (": " .. tostring(detail)) or "") .. "\n")
	end
end

-- The game -------------------------------------------------------------------

local SECRET = setmetatable({}, { __tostring = function() return "<secret>" end })
function issecretvalue(v) return v == SECRET end

local now = 1000
function GetTime() return now end
function date() return "2026-11-25" end
function GetBuildInfo() return "1.60.1", "71037" end
function print() end
SlashCmdList = {}

local frames = {}
function CreateFrame()
	local f = { events = {} }
	function f:RegisterEvent(e) self.events[e] = true end
	function f:SetScript(_, fn) self.onEvent = fn end
	frames[#frames + 1] = f
	return f
end
local function fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.onEvent then
			f.onEvent(f, event, ...)
		end
	end
end

-- Where the player stands: Westfall, 52.3%, 47.8%; or in an instance.
local inInstance = false
C_Map = {
	GetBestMapForUnit = function()
		if inInstance then return nil end
		return 1436
	end,
	GetPlayerMapPosition = function()
		return { GetXY = function() return 0.523, 0.478 end }
	end,
}
function GetInstanceInfo()
	if inInstance then
		return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36
	end
	return "Westfall", "none", 0, "", 0, 0, false, 0
end

local fighting = false
function InCombatLockdown() return fighting end
function UnitAffectingCombat() return fighting end

local spells = { [8613] = "Skinning", [2366] = "Herb Gathering", [7620] = "Fishing", [133] = "Fireball" }
C_Spell = { GetSpellName = function(id) return spells[id] end }

-- The loot window: slots of { type, link or money text, quantity, sources }.
local loot = {}
local fishingLoot = false
function GetNumLootItems() return #loot end
function GetLootSlotType(i) return loot[i].type end
function GetLootSlotLink(i) return loot[i].link end
function GetLootSlotInfo(i) return "icon", loot[i].text or "item", loot[i].quantity or 1 end
function GetLootSourceInfo(i) return unpack(loot[i].sources or {}) end
function IsFishingLoot() return fishingLoot end

local function creature(id, spawn) return "Creature-0-1-0-1436-" .. id .. "-" .. (spawn or "0000AB") end
local function object(id, spawn) return "GameObject-0-1-0-1436-" .. id .. "-" .. (spawn or "0000CD") end
local function item(id) return "|cffffffff|Hitem:" .. id .. "::::::::60:::::|h[Item]|h|r" end

-- Units: token -> { guid, level, ... }.
local units = {}
function UnitGUID(u) return units[u] and units[u].guid end
function UnitExists(u) return units[u] ~= nil end
function UnitPlayerControlled(u) return units[u] and units[u].player or false end
function UnitIsPlayer(u) return units[u] and units[u].isPlayer or false end
function UnitIsDead(u) return units[u] and units[u].dead or false end
function UnitLevel(u) return units[u] and units[u].level end
function UnitName(u) return units[u] and units[u].name end
function UnitClassification(u) return units[u] and units[u].class end
function UnitCreatureType(u) return units[u] and units[u].type end
function UnitCreatureFamily(u) return units[u] and units[u].family end
function UnitReaction(u) return units[u] and units[u].reaction end
function UnitFactionGroup() return "Horde" end

-- A vendor's window: { id, price, stack, available, costs = { {value, link} } }.
local merchant = {}
function GetMerchantNumItems() return #merchant end
function GetMerchantItemID(i) return merchant[i].id end
function GetMerchantItemInfo(i)
	local m = merchant[i]
	return "name", "icon", m.price, m.stack, m.available, true, true, m.costs ~= nil
end
function GetMerchantItemCostInfo(i) return merchant[i].costs and #merchant[i].costs or 0 end
function GetMerchantItemCostItem(i, j)
	local c = merchant[i].costs[j]
	return "icon", c[1], c[2], c[3]
end

-- Talents: the Professions Legacy tree (trait system 45) is config 7;
-- Bartering is node 110286. barteringRank nil: the game gives no node.
local barteringRank = 1
C_Traits = {
	GetConfigIDBySystemID = function(system) return system == 45 and 7 or nil end,
	GetNodeInfo = function(config, node)
		if config == 7 and node == 110286 and barteringRank then
			return { currentRank = barteringRank, activeRank = barteringRank }
		end
		return {}
	end,
}

-- A quest dialog.
local quest = {}
function GetQuestID() return quest.id end
function GetNumQuestRewards() return #(quest.rewards or {}) end
function GetNumQuestChoices() return #(quest.choices or {}) end
-- quest.unloaded: items the client has not loaded yet, which give no link.
function GetQuestItemLink(kind, i)
	local id = (kind == "reward" and quest.rewards or quest.choices)[i][1]
	if quest.unloaded and quest.unloaded[id] then
		return nil
	end
	return item(id)
end
-- quest.noInfoID: the game's GetQuestItemInfo gives no item ID (sixth value).
function GetQuestItemInfo(kind, i)
	local r = (kind == "reward" and quest.rewards or quest.choices)[i]
	return "name", "icon", r[2], 1, true, (not quest.noInfoID) and r[1] or nil
end
function GetRewardMoney() return quest.money or 0 end

-- The addon --------------------------------------------------------------------

local ns = {}
for _, file in ipairs({ "Core.lua", "Loot.lua", "Vendors.lua", "Quests.lua", "Creatures.lua" }) do
	assert(loadfile(dir .. file))("ForeverRecorder", ns)
end
fire("ADDON_LOADED", "ForeverRecorder")
local db = ForeverRecorderDB
check("loaded: format and build", db.version == 1 and db.build == "1.60.1.71037", db.build)

-- Loot: a Saltwater Snapjaw corpse, read on LOOT_READY and LOOT_OPENED.
loot = {
	{ type = 1, link = item(4556), sources = { creature(2505), 1 } },
	{ type = 1, link = item(3712), sources = { creature(2505), 2 } },
	{ type = 2, text = "1 Silver\n20 Copper", sources = { creature(2505), 0 } },
}
fire("LOOT_READY")
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
local drop = db.loot.n2505 and db.loot.n2505.drop
check("a corpse counts once, read twice", drop and drop.looted == 1, drop and drop.looted)
check("its items, with amounts", drop and drop.items[4556].n == 1 and drop.items[3712].q == 2)
check("its money", drop and drop.money and drop.money.n == 1 and drop.money.total == 120)
check("placed where it was looted", db.spots.n2505 and db.spots.n2505["1436:523:478"] == 1)

-- Opened again: not counted again.
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a corpse opened again does not count again", drop.looted == 1 and drop.items[4556].n == 1)

-- Two corpses shown at once, one item split over two slots.
loot = {
	{ type = 1, link = item(4556), sources = { creature(2505, "1"), 1, creature(2505, "2"), 1 } },
	{ type = 1, link = item(3712), sources = { creature(2505, "1"), 1 } },
	{ type = 1, link = item(3712), sources = { creature(2505, "1"), 1 } },
}
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("two corpses at once count as two", drop.looted == 3, drop.looted)
check("an item split over two slots is one drop of both amounts", drop.items[3712].n == 2 and drop.items[3712].q == 4,
	drop.items[3712].n .. "/" .. drop.items[3712].q)

-- Skinning the first corpse: the same GUID, another method.
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 8613)
loot = { { type = 1, link = item(8167), sources = { creature(2505), 1 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
local skin = db.loot.n2505.skinning
check("skinning a looted corpse counts as skinning", skin and skin.looted == 1 and skin.items[8167].n == 1)
-- Long after, a plain corpse is a drop again.
now = now + 60
loot = { { type = 1, link = item(4556), sources = { creature(2505, "9"), 1 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a spell long past names nothing", drop.looted == 4, drop.looted)

-- Gathering: a herb node.
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 2366)
loot = { { type = 1, link = item(2447), sources = { object(1617), 2 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a node gathered", db.loot.o1617 and db.loot.o1617.gathering and db.loot.o1617.gathering.items[2447].q == 2)
-- A chest, no spell: contained.
now = now + 60
loot = { { type = 1, link = item(3371), sources = { object(2843), 1 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a chest", db.loot.o2843 and db.loot.o2843.contained and db.loot.o2843.contained.looted == 1)

-- Fishing: two catches, each its own window, filed under the map.
fishingLoot = true
for _ = 1, 2 do
	loot = { { type = 1, link = item(6303), quantity = 1 } }
	fire("LOOT_READY")
	fire("LOOT_OPENED")
	fire("LOOT_CLOSED")
end
fishingLoot = false
local fish = db.loot.a1436 and db.loot.a1436.fishing
check("each catch counts once", fish and fish.looted == 2 and fish.items[6303].n == 2, fish and fish.looted)

-- A secret source is left out and counted.
loot = { { type = 1, link = item(4556), sources = { SECRET, 1 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a secret source is not recorded", drop.looted == 4)
check("and counted as refused", db.secret["loot source"] == 1, db.secret["loot source"])

-- No GUID is saved anywhere.
local function hasGuid(t)
	for k, v in pairs(t) do
		if (type(k) == "string" and k:find("Creature%-")) or (type(v) == "string" and v:find("Creature%-")) then
			return true
		end
		if type(v) == "table" and hasGuid(v) then
			return true
		end
	end
	return false
end

-- Vendors.
units.npc = { guid = creature(3000), reaction = 6 }
merchant = {
	{ id = 159, price = 25, stack = 5, available = -1 },
	{ id = 18949, price = 0, stack = 1, available = 1, costs = { { 3, item(6948) }, { 10, "|Hcurrency:3402|h[Favor]|h" } } },
}
fire("MERCHANT_SHOW")
local v = db.vendors[3000]
check("a vendor's stock", v and v.seen == "2026-11-25" and v.items[159].price == 25 and v.items[159].stack == 5 and v.items[159].available == -1)
check("the discounts: standing and Bartering rank", v and v.standing == 6 and v.bartering == 1, v and (tostring(v.standing) .. " " .. tostring(v.bartering)))
check("limited stock and costs besides gold", v and v.items[18949].available == 1 and v.items[18949].costs == "i6948:3,c3402:10",
	v and v.items[18949].costs)
merchant = { { id = 117, price = 25, stack = 1, available = -1 } }
fire("MERCHANT_SHOW")
check("a visit replaces the stock", db.vendors[3000].items[117] and not db.vendors[3000].items[159])
barteringRank = nil
merchant = { { id = 117, price = 25, stack = 1, available = -1 } }
fire("MERCHANT_SHOW")
check("a rank the game does not give is left out and counted", db.vendors[3000].bartering == nil and (db.secret["bartering rank unread"] or 0) >= 1)
barteringRank = 1
fighting = true
merchant = { { id = 2287, price = 100, stack = 1, available = -1 } }
fire("MERCHANT_SHOW")
fighting = false
check("nothing read in combat", not db.vendors[3000].items[2287])

-- Quests: offered by one, taken by another; rewards and choices.
units.npc = { guid = creature(718) }
quest = { id = 192, rewards = { { 4108, 1 } }, choices = { { 4110, 1 }, { 4109, 1 } }, money = 2500 }
fire("QUEST_DETAIL")
units.npc = { guid = object(1557) }
fire("QUEST_COMPLETE")
local q = db.quests[192]
check("who offers and who takes it", q and q.starts.n718 and q.ends.o1557)
check("rewards, choices, money, in the game's order", q and q.given and q.given[1].item == 4108 and q.given[1].n == 1
	and q.choose and q.choose[1].item == 4110 and q.choose[2].item == 4109 and q.money == 2500,
	q and (tostring(q.given) .. " " .. tostring(q.choose)))
check("no unordered maps written", q and q.rewards == nil and q.choices == nil)

-- Raptor Horns (865) gives five Raptor Punch and Barkeeper's Cloak. A later
-- hand-in while the cloak is not loaded reads one of the two slots: that
-- does not take the cloak out. A whole read that differs does replace.
-- These reads have neither link nor item ID for the unloaded item.
local function items(list)
	local out = {}
	for _, r in ipairs(list or {}) do
		out[#out + 1] = r.item .. "x" .. r.n
	end
	return table.concat(out, ",")
end
units.npc = { guid = creature(3446) }
quest = { id = 865, rewards = { { 5342, 5 }, { 5343, 1 } } }
fire("QUEST_COMPLETE")
check("rewards: both read", items(db.quests[865].given) == "5342x5,5343x1", items(db.quests[865].given))
quest = { id = 865, rewards = { { 5342, 5 }, { 5343, 1 } }, unloaded = { [5343] = true }, noInfoID = true }
fire("QUEST_COMPLETE")
check("rewards: a read missing an unloaded item keeps the fuller list", items(db.quests[865].given) == "5342x5,5343x1", items(db.quests[865].given))
quest = { id = 866, rewards = { { 5342, 5 }, { 5343, 1 } }, unloaded = { [5343] = true }, noInfoID = true }
fire("QUEST_COMPLETE")
check("rewards: a partial read is kept when nothing is saved", items(db.quests[866].given) == "5342x5", items(db.quests[866].given))
quest = { id = 866, rewards = { { 5342, 5 }, { 5343, 1 } } }
fire("QUEST_COMPLETE")
check("rewards: a fuller read replaces a partial one", items(db.quests[866].given) == "5342x5,5343x1", items(db.quests[866].given))
quest = { id = 865, rewards = { { 5342, 3 } } }
fire("QUEST_COMPLETE")
check("rewards: a whole read replaces, so a change is seen", items(db.quests[865].given) == "5342x3", items(db.quests[865].given))
quest = { id = 865, choices = { { 4110, 1 }, { 4109, 1 } }, unloaded = { [4109] = true }, noInfoID = true }
fire("QUEST_COMPLETE")
check("choices: a partial read with nothing saved is kept", items(db.quests[865].choose) == "4110x1", items(db.quests[865].choose))
quest = { id = 865, choices = { { 4110, 1 }, { 4109, 1 } }, unloaded = { [4110] = true, [4109] = true }, noInfoID = true }
fire("QUEST_COMPLETE")
check("choices: a read of nothing leaves them", items(db.quests[865].choose) == "4110x1", items(db.quests[865].choose))
quest = { id = 867, rewards = { { 5342, 5 }, { 5343, 1 } }, unloaded = { [5343] = true } }
fire("QUEST_COMPLETE")
check("rewards: an unloaded item by the ID GetQuestItemInfo gives", items(db.quests[867].given) == "5342x5,5343x1", items(db.quests[867].given))

-- Creatures.
units.target = { guid = creature(2505), name = "Saltwater Snapjaw", level = 49, class = "normal", type = "Beast", family = "Turtle", reaction = 4 }
fire("PLAYER_TARGET_CHANGED")
units.target.level = 50
fire("PLAYER_TARGET_CHANGED")
local c = db.creatures[2505]
check("a creature's name, levels, kind and reaction", c and c.name == "Saltwater Snapjaw" and c.min == 49 and c.max == 50 and c.type == "Beast" and c.family == "Turtle" and c.h == "neutral")
units.target = { guid = "Player-1-0ABC", player = true }
fire("PLAYER_TARGET_CHANGED")
check("players are not recorded", not hasGuid(db) and db.creatures["Player-1-0ABC"] == nil)
units.target = { guid = creature(6000), level = SECRET }
fire("PLAYER_TARGET_CHANGED")
check("a secret level is left out", db.creatures[6000] and db.creatures[6000].min == nil and db.secret.level == 1)
units.target = { guid = creature(6001), player = SECRET }
fire("PLAYER_TARGET_CHANGED")
check("a unit the game will not say is a creature is skipped", db.creatures[6001] == nil)

-- In an instance with no map position: filed under the instance.
inInstance = true
loot = { { type = 1, link = item(5195), sources = { creature(639), 1 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
inInstance = false
check("in an instance, its map", db.spots.n639 and db.spots.n639.i36 == 1)

-- In an instance whose map keeps the GUID secret: by name in the instance.
inInstance = true
units.target = { guid = SECRET, name = "Witherfang", level = 18, class = "elite", type = SECRET, reaction = 2 }
fire("PLAYER_TARGET_CHANGED")
units.target.level = 19
fire("PLAYER_TARGET_CHANGED")
local w = db.named.i36 and db.named.i36.Witherfang
check("a secret GUID: by name in the instance, levels and rank", w and w.min == 18 and w.max == 19 and w.class == "elite" and w.h == "hostile" and w.type == nil and w.name == nil,
	w and (tostring(w.min) .. "-" .. tostring(w.max)))
check("its GUID counted as refused, no creature of it", db.secret.creature and db.secret.creature >= 1 and db.creatures[SECRET] == nil)
units.target = { guid = SECRET, name = SECRET, level = 20 }
fire("PLAYER_TARGET_CHANGED")
local count = 0
for _ in pairs(db.named.i36) do count = count + 1 end
check("a secret name too: nothing", count == 1, count)
units.target = { guid = SECRET, name = "Some Player", level = 20, isPlayer = true }
fire("PLAYER_TARGET_CHANGED")
check("a player is never filed by name", db.named.i36["Some Player"] == nil)
units.target = { guid = SECRET, name = "Ragged Ghoul", level = 16 }
fighting = true
fire("PLAYER_TARGET_CHANGED")
fighting = false
check("not in a fight", db.named.i36["Ragged Ghoul"] == nil)
inInstance = false
fire("PLAYER_TARGET_CHANGED")
check("not outside an instance", db.named.i0 == nil and db.named.i36["Ragged Ghoul"] == nil)
units.target = nil

-- A corpse's level as its loot window is read: the one creature the window
-- is of, the dead unit targeted or pointed at.
local function lootCorpses(...)
	local sources = {}
	for _, guid in ipairs({ ... }) do
		sources[#sources + 1] = guid
		sources[#sources + 1] = 1
	end
	loot = { { type = 1, link = item(2589), sources = sources } }
	fire("LOOT_OPENED")
	fire("LOOT_CLOSED")
end
inInstance = true
units.target = { guid = SECRET, name = SECRET, dead = true, level = 14, class = "normal" }
lootCorpses(creature(11318, "c1"))
local rf = db.creatures[11318]
check("in an instance: the targeted corpse's level, no name", rf and rf.min == 14 and rf.max == 14 and rf.class == "normal" and rf.name == nil,
	rf and (tostring(rf.min) .. " " .. tostring(rf.name)))
units.target.level = 15
lootCorpses(creature(11318, "c2"))
check("its levels grow with more corpses", rf and rf.min == 14 and rf.max == 15)
check("corpses counted", rf and rf.corpses == 2, rf and tostring(rf.corpses))
loot = { { type = 1, link = item(2589), sources = { creature(11318, "c9"), 1 } } }
fire("LOOT_READY")
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a window read twice is one corpse", rf and rf.corpses == 3, rf and tostring(rf.corpses))
lootCorpses(creature(11319, "c3"), creature(11320, "c4"))
check("a window of two corpses: neither", db.creatures[11319] == nil and db.creatures[11320] == nil)
units.target = { guid = SECRET, dead = false, level = 30 }
lootCorpses(creature(11321, "c5"))
check("a target alive: no level", db.creatures[11321] == nil)
units.target = { guid = creature(9999), dead = true, level = 40 }
lootCorpses(creature(11322, "c6"))
check("a dead target of another GUID: not this corpse's", db.creatures[11322] == nil)
units.mouseover = { guid = SECRET, dead = true, level = 13 }
lootCorpses(creature(11322, "c7"))
check("then the dead unit pointed at", db.creatures[11322] and db.creatures[11322].min == 13)
units.mouseover = nil
units.target = { guid = creature(11323, "c8"), dead = true, level = 22, name = "Seen" }
lootCorpses(creature(11323, "c8"))
check("a dead target of this GUID", db.creatures[11323] and db.creatures[11323].min == 22 and db.creatures[11323].corpses == 1)
units.target = { guid = SECRET, dead = true, level = 50 }
loot = { { type = 1, link = item(2589), sources = { object(3000, "o1"), 1 } } }
fire("LOOT_OPENED")
fire("LOOT_CLOSED")
check("a chest is no corpse", db.creatures[3000] == nil)
units.target = nil
inInstance = false

check("no GUID saved", not hasGuid(db))
check("/recorder reads", ns.Summary()[1]:find("1.60.1.71037", 1, true) ~= nil, ns.Summary()[1])

if failures > 0 then
	io.write(failures .. " failed\n")
	os.exit(1)
end
io.write("ok\n")
