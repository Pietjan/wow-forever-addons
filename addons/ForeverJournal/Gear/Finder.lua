-- ForeverJournal, Gear: every piece of gear that would be an upgrade, slot
-- by slot, with where it comes from. UI/Gear.lua draws it.
--
-- Moved from ForeverUpgrades/Core.lua (2026-12-13). What changed:
-- - It lives in the Journal's namespace as ns.Gear; its saved settings are
--   ForeverJournalDB.gear, copied once from ForeverUpgradesDB.window.
-- - Scoring is still ForeverUpgrades' (UpgradeArrow, Arrow.lua), which
--   also draws the bag arrows: without ForeverUpgrades the tab says what it
--   needs. Arrow.lua moves in when ForeverUpgrades is retired.
-- - Auction prices are read through Prices.lua, money written by
--   Money.lua, as everywhere in the Journal.
-- - Its events are wired in Core.lua (ns.Init, ns.LevelUp, ns.QuestGone,
--   ns.AuctionClosed).
-- - Reading ForeverData's item list (the scan, about 1.4 s of work for
--   21,868 items, measured offline) is a Work.lua job: 4 ms every frame,
--   not 8 ms every 0.05 s, so it is done sooner and never stalls a frame.
--   Asking the game for items (the pass) keeps its 0.05 s ticks of 4 ms
--   (Work.BUDGET, not 8: the Journal's rule), as the game answers between
--   them.
--
-- - What exists and where it comes from is ForeverData's: its item list,
--   and per item the quests that reward it, the mobs, chests and
--   containers that give it and the vendors that sell it. What professions
--   make is in Data.lua, from the client's recipe tables.
-- - What an item is (slot, stats, who can wear it) is asked of the game,
--   item by item: half of the gear is not in the client's files and only
--   the running game knows it. That takes a while the first time in a
--   session.
-- - Whether it is an upgrade, and by how much, is Arrow.lua's answer
--   (UpgradeArrow.Evaluate): the same spec and the same comparison with
--   what you wear as the arrows.
--
-- Listed is what you could get now: an item you can equip at your level,
-- from a quest you can still do (your race and class, its level reached,
-- not handed in yet), a vendor of your side, a drop from a mob not far
-- above your level (see ABOVE), a chest or a recipe.
-- An item with no known source is left out unless asked for, and test and
-- other items that are not for players (by their names) always, as are
-- the items listed in Ignore.lua. A recipe
-- counts for an item that binds when picked up only when the profession
-- is your own: nobody else can make that one for you. A vendor or a
-- container does not count for an item with no level requirement whose
-- item level is far above your level (see ABOVE).
--
-- What the game said about an item, and whether it is an upgrade, is kept
-- for the session. An item is looked at again only when its answer can
-- have changed: something worn in its slot changed, or your weights, role
-- or level did; after a skill change only the items you could not use.
-- Opening the window when nothing changed costs nothing.
--
-- Nothing is weighed before the game answers for everything you wear, and
-- never in the middle of a gear change: a worn item that has not loaded
-- scores nothing, and the first items looked at would all seem to beat it.
--
-- Level (a box in the window): the list as if you were that level, for
-- gear to look forward to: what that level may wear, the quests open at
-- it, the mobs in reach of it. It is weighed against what you wear now.
-- Kept until the box is emptied or the game logs out; the arrows and
-- tooltips stay at your own level.
--
-- Cheap from the auction house (a box in the window, with a price cap):
-- the list then holds only gear that can be traded (not bound when picked
-- up), that gains at least 0.1 points (see NOTHING; an empty slot takes
-- anything, also what scores nothing) and that Auctionator has a price
-- for at or under the cap, also when
-- no way above is open to you (a drop from a mob far above you, or no
-- known source), best points per gold first. The price is the lowest
-- buyout Auctionator saw at its last scan of the item, which can be days
-- old (its age is shown); Auctionator keeps one price per item, so a
-- world drop's price is for any of its random "of the ..." stats. An item
-- first seen on the auction house since the list was made counts once the
-- auction house is closed.
--
-- Not shown here: drop chances (the mob that drops an item most often is
-- named first), the skill a recipe needs, and the random "of the ..."
-- stats a world drop can roll (it is scored without them).

local ADDON, root = ...
local ns = root.Gear or {}
root.Gear = ns
-- The generated and hand-kept lists (CraftedData.lua, Ignore.lua) load
-- before this file, onto the Journal's namespace.
ns.professions, ns.crafted, ns.ignore = root.professions, root.crafted, root.ignore
root.professions, root.crafted, root.ignore = nil, nil, nil

local TICK = 0.05
local BUDGET = root.Work.BUDGET -- milliseconds of work per tick
local ASK_PER_TICK = 40 -- items asked of the game per tick
local WAITING_MAX = 200 -- asked and not answered yet, at most
local GIVE_UP = 8 -- seconds to wait for an item the game does not answer for
local WARM_UP = 3 -- seconds to wait, at most, for what you wear to answer
local CONTRACT = 1 -- ForeverData's
local CAP = 10 -- gold: the auction price cap until one is set
-- Points: a gain under this shows as +0.0, and is not worth buying.
local NOTHING = 0.05

ns.GROUPS = { "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet",
	"Finger", "Trinket", "Weapon", "Off hand", "Ranged" }
local GROUP_OF = {
	INVTYPE_HEAD = "Head", INVTYPE_NECK = "Neck", INVTYPE_SHOULDER = "Shoulder", INVTYPE_CLOAK = "Back",
	INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest", INVTYPE_WRIST = "Wrist", INVTYPE_HAND = "Hands",
	INVTYPE_WAIST = "Waist", INVTYPE_LEGS = "Legs", INVTYPE_FEET = "Feet", INVTYPE_FINGER = "Finger",
	INVTYPE_TRINKET = "Trinket", INVTYPE_WEAPON = "Weapon", INVTYPE_2HWEAPON = "Weapon",
	INVTYPE_WEAPONMAINHAND = "Weapon", INVTYPE_WEAPONOFFHAND = "Off hand", INVTYPE_SHIELD = "Off hand",
	INVTYPE_HOLDABLE = "Off hand", INVTYPE_RANGED = "Ranged", INVTYPE_RANGEDRIGHT = "Ranged",
	INVTYPE_THROWN = "Ranged", INVTYPE_RELIC = "Ranged",
}
-- Worn slot -> the groups it decides. A hand decides both hand groups: a
-- two-hander is weighed against main and off hand together.
local GROUPS_OF_SLOT = {
	[1] = { "Head" }, [2] = { "Neck" }, [3] = { "Shoulder" }, [15] = { "Back" }, [5] = { "Chest" },
	[9] = { "Wrist" }, [10] = { "Hands" }, [6] = { "Waist" }, [7] = { "Legs" }, [8] = { "Feet" },
	[11] = { "Finger" }, [12] = { "Finger" }, [13] = { "Trinket" }, [14] = { "Trinket" },
	[16] = { "Weapon", "Off hand" }, [17] = { "Weapon", "Off hand" }, [18] = { "Ranged" },
}
-- Held against a two-hander, a one-hander or an off hand alone is weighed
-- against all of it, and an off hand never wins. Such items are paired in
-- the list: each with the best of the other hand that the list holds.
-- true: always; "dual": only for a character who can dual wield.
local MAIN_HAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local OFF_HAND = { INVTYPE_HOLDABLE = true, INVTYPE_SHIELD = true, INVTYPE_WEAPONOFFHAND = "dual", INVTYPE_WEAPON = "dual" }
local WEAPON, ARMOR = 2, 4 -- item classes
local BIND_ON_PICKUP, QUEST_ITEM = 1, 4 -- GetItemInfo's bindType
-- How far above your level counts as out of reach.
--
-- In mob levels, for a drop: a mob more than this over you does not count.
-- Much gear has no level requirement (1,852 of 8,282 pieces with a source,
-- counted in QuestieDB 1.1.3, which this list was first built on), and
-- without this a level 18 character was shown what a level 63 raid boss
-- drops.
--
-- In item levels, for a vendor or a container selling or holding an item
-- with no level requirement: one more than this over your level does not
-- count. Item level stands in for what such an item asks: among gear that
-- does have a level requirement it is at most 5 above it for four in five
-- (counted there too).
local ABOVE = 5
-- Names (in lower case) of items that are not for players.
local JUNK = { "deprecated", "depricated", "^monster %- ", "%[ph%]", "%f[%a]dnt%f[%A]", "debug", "unused",
	"placeholder", "%f[%a]test%f[%A]", "%f[%a]testing%f[%A]", "^%d+ epic ", "^%d+ rare ", "^%d+ green " }

local db
local ready = false -- ForeverData, which this leans on, is there and fits
local FD -- it
-- Ignore.lua's list. Empty when that file did not load: a file new to an
-- addon may need the game restarted, not only /reload.
local ignore = ns.ignore or {}
local me = {} -- level, side ("alliance" or "horde"), race and class (their IDs)
local MAX_LEVEL = 60
local override -- the level the list is made for, when not yours

ns.results = {} -- group -> { entry, ... }, unsorted; made by ns.Collect
ns.phase = "idle" -- "scan", "load", "done"
ns.progress = { at = 0, of = 0, silent = 0 }

function ns.Changed() end -- the tab's, once it is made

local function Now()
	return debugprofilestop()
end

-- Not bit.band: the race masks go past 32 bits.
local function HasBit(mask, bit)
	return math.floor(mask / bit) % 2 == 1
end

-- Where from --------------------------------------------------------------

local function QuestDone(quest)
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		return C_QuestLog.IsQuestFlaggedCompleted(quest)
	end
	return IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(quest) or false
end

-- A quest you could still do now: not done, its level reached and not
-- outgrown, and for your side, race and class.
local function QuestOpen(id)
	local quest = FD.Quest(id)
	if not quest or QuestDone(id) then
		return false
	end
	if (quest.requiredLevel or 0) > me.level then
		return false
	end
	if (quest.maxLevel or 0) ~= 0 and quest.maxLevel < me.level then
		return false
	end
	if quest.side and quest.side ~= me.side then
		return false
	end
	-- Its races are listed where it is for part of a side.
	if quest.races and #quest.races > 0 and me.race and not tContains(quest.races, me.race) then
		return false
	end
	-- Its classes are a mask, class 1 the lowest bit.
	if (quest.classes or 0) ~= 0 and me.class and not HasBit(quest.classes, 2 ^ (me.class - 1)) then
		return false
	end
	return true
end

-- A mob you could kill, or see killed: not more than ABOVE levels over
-- you, going by the lowest level it comes in. One whose level is not
-- known counts: no telling.
local function MobInReach(id)
	local npc = FD.Npc(id)
	local low = npc and npc.minLevel or 0
	return low <= 0 or low <= me.level + ABOVE
end

-- A vendor who deals with your side: not hostile to it, as far as known.
local function SellsToMe(id)
	local npc = FD.Npc(id)
	return not npc or npc[me.side] ~= "hostile"
end

-- Dropped by many creatures: ForeverData's crowd (FD.Item), worked out
-- when the data is built, for items bound neither on pickup nor to a
-- quest (see OpenWays).
local function CrowdOf(id)
	local item = FD.Item(id)
	return item and item.crowd
end

-- The ways to get an item that are open to you, as { kind, id } with the
-- handiest first, and whether any way at all is known. Of the mobs that
-- drop it, the one that does so most often comes first.
local function Ways(id)
	local ways, known = {}, false
	for _, offer in ipairs(FD.Vendors(id)) do
		if offer.npc then
			known = true
			if SellsToMe(offer.npc) then
				ways[#ways + 1] = { "vendor", offer.npc }
			end
		end
	end
	for _, row in ipairs(FD.QuestsOf("item", id)) do
		if row.role == "reward" then
			known = true
			if QuestOpen(row.quest) then
				ways[#ways + 1] = { "quest", row.quest }
			end
		end
	end
	if ns.crafted[id] then
		known = true
		ways[#ways + 1] = { "craft", ns.crafted[id] }
	end
	local mobs, objects, inside, waters = {}, {}, {}, {}
	local seen = {}
	-- A world drop has hundreds of mobs, and reading them alone takes 2-3 ms
	-- (measured offline 2026-12-21): the scan may give the frame back while
	-- they are read, and between them here.
	for i, drop in ipairs(FD.Drops(id, root.Work.Pause)) do
		known = true
		if i % 32 == 0 then
			root.Work.Pause()
		end
		-- A mob that both drops it and is skinned for it is one way, as
		-- likely as the likelier of the two.
		local key = drop.kind .. drop.id
		local mob = seen[key]
		if mob then
			if mob ~= true and (drop.chance or -1) > (mob.chance or -1) then
				mob.chance = drop.chance
			end
		else
			seen[key] = true
			if drop.kind == "npc" then
				if MobInReach(drop.id) then
					mob = { id = drop.id, chance = drop.chance }
					seen[key] = mob
					mobs[#mobs + 1] = mob
				end
			elseif drop.kind == "object" then
				objects[#objects + 1] = { "object", drop.id }
			elseif drop.kind == "item" then
				inside[#inside + 1] = { "inside", drop.id }
			elseif drop.kind == "zone" then
				waters[#waters + 1] = { "fished", drop.id }
			end
		end
	end
	table.sort(mobs, function(a, b)
		if (a.chance or -1) ~= (b.chance or -1) then
			return (a.chance or -1) > (b.chance or -1)
		end
		return a.id < b.id
	end)
	for _, drop in ipairs(mobs) do
		ways[#ways + 1] = { "drop", drop.id }
	end
	for _, list in ipairs({ objects, inside, waters }) do
		for _, way in ipairs(list) do
			ways[#ways + 1] = way
		end
	end
	return ways, known
end

-- Prices -----------------------------------------------------------------------

-- What Auctionator last saw an item go for on the auction house (lowest
-- buyout, in copper) and how many days ago, or nil.
local function Price(id)
	local price = root.Prices.Now(id)
	if not price or price <= 0 then
		return nil
	end
	return price, root.Prices.Age(id)
end

-- Can the tab offer the auction house at all?
function ns.HasPrices()
	return root.Prices.Ready()
end

function ns.Money(copper)
	return root.Money.Short(math.floor(copper + 0.5))
end

local function Age(days)
	if not days then
		return ""
	elseif days <= 0 then
		return " (seen today)"
	end
	return days == 1 and " (seen yesterday)" or (" (seen %d days ago)"):format(days)
end

-- The cap, in gold.
function ns.AuctionCap()
	local cap = tonumber(db and db.auctionCap)
	return cap and cap > 0 and cap or CAP
end

local RANK = { "elite", "rare elite", "boss", "rare" }

-- ", Zone" for a creature or an object, by where most of it stands; for a
-- zone itself by its ID.
local function Place(kind, id)
	local area = kind == "zone" and id or FD.ZonesOf(kind, id)[1]
	local zone = area and FD.Zone(area)
	return zone and zone.name and (", " .. zone.name) or ""
end

local function Mob(id)
	local npc = FD.Npc(id)
	local low, high = npc and npc.minLevel or 0, npc and npc.maxLevel or 0
	local note = low > 0 and (high > low and (low .. "-" .. high) or tostring(low)) or nil
	local rank = npc and (npc.boss and "boss" or RANK[npc.rank or 0])
	if rank then
		note = note and (note .. " " .. rank) or rank
	end
	return (npc and npc.name or ("NPC " .. id)) .. (note and (" (" .. note .. ")") or "") .. Place("npc", id)
end

local function Named(thing, kind, id)
	return thing and thing.name or (kind .. " " .. id)
end

-- One way, in words.
function ns.Describe(way)
	local kind, id = way[1], way[2]
	if kind == "vendor" then
		return "Vendor: " .. Named(FD.Npc(id), "NPC", id) .. Place("npc", id)
	elseif kind == "quest" then
		local quest = FD.Quest(id)
		local level = quest and quest.level or 0
		return "Quest: " .. Named(quest, "quest", id) .. (level > 0 and (" [" .. level .. "]") or "")
			.. (quest and quest.zone and Place("zone", quest.zone) or "")
	elseif kind == "craft" then
		return "Crafted: " .. (ns.professions[id] or "a profession")
	elseif kind == "drop" then
		return "Drop: " .. Mob(id)
	elseif kind == "crowd" then
		local crowd = CrowdOf(id)
		if not crowd then
			return "Drop"
		end
		local levels = crowd.low and ((crowd.high or 0) > crowd.low and (crowd.low .. "-" .. crowd.high) or tostring(crowd.low))
		local note = " (" .. crowd.mobs .. " mobs" .. (levels and (", " .. levels) or "") .. ")"
		local zone = crowd.zone and FD.Zone(crowd.zone)
		if zone and zone.instance then
			return "Drop in " .. zone.name .. note
		elseif zone then
			return "Zone drop: " .. zone.name .. note
		end
		return "World drop" .. note
	elseif kind == "object" then
		return "Found in: " .. Named(FD.Object(id), "object", id) .. Place("object", id)
	elseif kind == "auction" then
		local price, age = Price(id)
		return "Auction house: " .. (price and (ns.Money(price) .. Age(age)) or "no price")
	elseif kind == "fished" then
		local zone = FD.Zone(id)
		return "Fished in: " .. (zone and zone.name or ("zone " .. id))
	end
	return "Found in: " .. Named(FD.Item(id), "item", id)
end

-- Sources: the kinds of way the list can be filtered by, in menu order,
-- and the source each way's kind belongs to. Auction house prices are the
-- auction house list's, no source here.
ns.SOURCES = {
	{ key = "quest", name = "Quest rewards" },
	{ key = "drop", name = "Drops", note = "Mobs, chests and objects, containers, fishing" },
	{ key = "vendor", name = "Vendors" },
	{ key = "craft", name = "Crafted", note = "Bind on pickup only by your own professions" },
}
local SOURCE_OF = { quest = "quest", drop = "drop", crowd = "drop", object = "drop", inside = "drop", fished = "drop",
	vendor = "vendor", craft = "craft" }

-- Is source key shown? All are until one is unticked.
function ns.SourceShown(key)
	return not (db and type(db.hidden) == "table" and db.hidden[key])
end

-- ways with those of a shown source first, and how many those are.
local function ShownFirst(ways)
	local shown, rest = {}, {}
	for _, way in ipairs(ways) do
		local source = SOURCE_OF[way[1]]
		if not source or ns.SourceShown(source) then
			shown[#shown + 1] = way
		else
			rest[#rest + 1] = way
		end
	end
	local count = #shown
	for _, way in ipairs(rest) do
		shown[#shown + 1] = way
	end
	return shown, count
end

-- The handiest way, and how many others there are.
function ns.Headline(entry)
	local ways = entry.ways
	if #ways == 0 then
		return "Source unknown"
	end
	return ns.Describe(ways[1]) .. (#ways > 1 and (" +" .. (#ways - 1)) or "")
end

-- What is kept ----------------------------------------------------------------

local candidates = {} -- item ID -> its ways: the gear in reach, from the scan
local order = {} -- the candidates, in the order they are gone through
local skip = {} -- item ID -> true: never a candidate (not gear, not in the game, junk)
local info = {} -- item ID -> what the game said: { name, link, quality, icon, group, bop, trade, level, needs }; false: no gear after all
-- item ID -> true: a candidate only because Auctionator has a price for
-- it. The scan keeps these whichever list is shown, so switching lists is
-- only a new Collect; the usual list leaves them out.
local onlyPriced = {}
local verdict = {} -- item ID -> { entry or false, unusable, and the three counts below as they were }
local silent, silentCount = {}, 0 -- item ID -> true: the game never answered for it

-- A verdict holds while these stand as they were when it was given.
local epoch = 0 -- weights, role, level
local slotEpoch = {} -- group -> what is worn there
local skillEpoch = 0 -- skills; only a verdict of "cannot use" depends on it
local worn = {} -- slot -> the link last seen there, false for none

local dirty = true -- ns.results is behind the verdicts

local function Fresh(v, group)
	return v.epoch == epoch and v.slotEpoch == (slotEpoch[group] or 0)
		and (not v.unusable or v.skillEpoch == skillEpoch)
end

-- Notes what is worn; true when a gear slot holds something else than last time.
local function LookAtGear()
	local changed = false
	for slot, groups in pairs(GROUPS_OF_SLOT) do
		local link = GetInventoryItemLink("player", slot) or false
		if worn[slot] ~= link then
			worn[slot] = link
			for _, group in ipairs(groups) do
				slotEpoch[group] = (slotEpoch[group] or 0) + 1
			end
			changed = true
		end
	end
	return changed
end

-- Does the game answer for everything you wear? Asking is also what makes
-- it load what it has not.
local function WornAnswers()
	local all = true
	for slot in pairs(GROUPS_OF_SLOT) do
		local link = worn[slot]
		if link then
			local ok, stats = pcall(C_Item.GetItemStats, link)
			if not ok or type(stats) ~= "table" then
				all = false
			end
		end
	end
	return all
end

-- The item has loaded: what the game says it is.
local function Learn(id)
	local name, link, quality, level, needs, _, _, _, equipLoc, icon, _, _, _, bind = C_Item.GetItemInfo(id)
	local group = GROUP_OF[equipLoc or ""]
	info[id] = link and group and {
		name = name or ("item " .. id), link = link, quality = quality, icon = icon, group = group, slot = equipLoc,
		bop = bind == BIND_ON_PICKUP, trade = bind ~= BIND_ON_PICKUP and bind ~= QUEST_ITEM,
		level = level or 0, needs = needs or 0,
	} or false
	return info[id]
end

-- Is the profession (a skill line) yours? Asked once, until your skills change.
local mine = {}
local function Mine(line)
	if mine[line] == nil then
		local skills, rank = C_SkillInfo, 0
		local function look(found)
			if type(found) == "table" and not found.isHeader and type(found.rank) == "number"
				and (found.skillID == line or found.parentSkillLineID == line) then
				rank = math.max(rank, found.rank)
			end
		end
		if not (skills and skills.GetNumSkillLines and skills.GetSkillLineInfo) then
			return true -- no telling: the recipe stays
		end
		if skills.GetSkillLineInfoByID then
			look(skills.GetSkillLineInfoByID(line)) -- also found under a folded header
		end
		for i = 1, skills.GetNumSkillLines() do
			look(skills.GetSkillLineInfo(i))
		end
		mine[line] = rank > 0
	end
	return mine[line]
end

-- The candidate's ways, less those that are no use to you:
-- - a recipe for an item that binds when picked up, unless the profession
--   is yours: it cannot be made for you by someone else;
-- - a vendor or a container for an item with no level requirement (none,
--   or 1) whose item level is more than ABOVE over your level.
-- - many creatures (see CrowdOf) are one way, { "crowd", id }, where the
--   first of them stood, for an item that is not bound on pickup or a
--   quest item (the game's word on it, as the data's).
local function Crowded(id, ways)
	local out, put = {}, false
	for _, way in ipairs(ways) do
		if way[1] ~= "drop" then
			out[#out + 1] = way
		elseif not put then
			out[#out + 1], put = { "crowd", id }, true
		end
	end
	return out
end

local function OpenWays(id)
	local ways, known = candidates[id], info[id]
	if not known then
		return ways
	end
	if known.trade and CrowdOf(id) then
		ways = Crowded(id, ways)
	end
	local far = known.needs <= 1 and known.level > me.level + ABOVE
	if not (known.bop or far) then
		return ways
	end
	local open, cut = {}, false
	for _, way in ipairs(ways) do
		local kind = way[1]
		if kind == "craft" and known.bop and not Mine(way[2]) then
			cut = true
		elseif far and (kind == "vendor" or kind == "inside") then
			cut = true
		else
			open[#open + 1] = way
		end
	end
	return cut and open or ways
end

local function TwoHander(link)
	return type(link) == "string" and select(9, C_Item.GetItemInfo(link)) == "INVTYPE_2HWEAPON"
end

-- Is it an upgrade? Asked of UpgradeArrow only when the last answer no
-- longer holds. False when UpgradeArrow could not tell (the game had
-- nothing on the item at that moment): the old answer is dropped, not
-- shown as if it still held, and the pass asks for the item again.
local function Judge(id)
	local known, old = info[id], verdict[id]
	if old and Fresh(old, known.group) then
		return true
	end
	local result = UpgradeArrow.Evaluate(known.link, override)
	if not result then
		if old then
			verdict[id] = nil
			if old.entry then
				dirty = true
			end
		end
		return false
	end
	local entry = false
	if result.upgrade then
		local score = result.score or 0
		entry = {
			id = id, name = known.name, link = known.link, quality = known.quality, icon = known.icon,
			-- A one-hander that does most in the off hand (dual wielding,
			-- see the arrow's Hands) is listed there.
			group = result.slot == 17 and "Off hand" or known.group, empty = result.empty,
			gain = result.empty and score or score - (result.against or 0),
		}
	end
	-- A hand item weighed against a two-hander: its own score and the
	-- two-hander's, for Collect to pair it.
	local hand = false
	local against = result.againstLinks
	if (MAIN_HAND[known.slot] or OFF_HAND[known.slot]) and result.score and not result.empty and not result.offStyle
		and against and #against == 1 and TwoHander(against[1]) then
		hand = { score = result.score, offScore = result.offScore, against = result.against or 0 }
	end
	verdict[id] = {
		entry = entry, hand = hand, unusable = result.score == nil,
		epoch = epoch, slotEpoch = slotEpoch[known.group] or 0, skillEpoch = skillEpoch,
	}
	if entry or hand or (old and (old.entry or old.hand)) then
		dirty = true
	end
	return true
end

-- In the auction house list: tradeable, priced at or under the cap. Sets
-- the entry's price, age and points per gold, and the auction house as its
-- first way.
local function Auctioned(id, entry, ways)
	if not info[id].trade or entry.gain < NOTHING then
		return false
	end
	local price, age = Price(id)
	if not price or price > ns.AuctionCap() * 10000 then
		return false
	end
	entry.price, entry.age = price, age
	entry.perGold = entry.gain / (price / 10000)
	local all = { { "auction", id } }
	for _, way in ipairs(ways) do
		all[#all + 1] = way
	end
	entry.ways = all
	return true
end

-- Best first: most points, or in the auction house list most points per gold.
function ns.Better(a, b)
	if db and db.auction and a.perGold and b.perGold and a.perGold ~= b.perGold then
		return a.perGold > b.perGold
	end
	if a.gain ~= b.gain then
		return a.gain > b.gain
	end
	return a.name < b.name
end

-- Brings ns.results up to the verdicts.
function ns.Collect()
	if not dirty then
		return
	end
	dirty = false
	local results = {}
	local auction = db.auction and ns.HasPrices()
	-- In the list shown? Sets the entry's ways, and its price in the
	-- auction house list.
	local function Keep(id, entry)
		local ways = OpenWays(id)
		if auction then
			return Auctioned(id, entry, ways)
		end
		entry.price, entry.age, entry.perGold = nil, nil, nil
		-- Kept when one of its ways is of a source shown; those come first.
		local ordered, shown = ShownFirst(ways)
		entry.ways = ordered
		if #ways > 0 then
			return shown > 0
		end
		-- With its only ways closed it is out of reach, not of unknown
		-- source; one with only a price is in the other list.
		return #candidates[id] == 0 and not onlyPriced[id]
	end
	local function Add(entry)
		local list = results[entry.group]
		if not list then
			list = {}
			results[entry.group] = list
		end
		list[#list + 1] = entry
	end
	-- A one-hander is an off hand too only when the spec's weapon style
	-- lets you dual wield.
	local style = UpgradeArrow.Style and UpgradeArrow.Style() or "any"
	local dual = CanDualWield and CanDualWield() and (style == "any" or style == "dual") or false
	local mains, offs = {}, {}
	for _, id in ipairs(order) do
		local v = verdict[id]
		if v and v.hand then
			local known = info[id]
			local function Side(list, group, score)
				local entry = {
					id = id, name = known.name, link = known.link, quality = known.quality, icon = known.icon,
					group = group, score = score, against = v.hand.against, gain = score,
				}
				if Keep(id, entry) then
					list[#list + 1] = entry
				end
			end
			if MAIN_HAND[known.slot] then
				Side(mains, known.group, v.hand.score)
			end
			local off = OFF_HAND[known.slot]
			if off == true or (off == "dual" and dual) then
				-- A weapon in the off hand scores its dps at half.
				Side(offs, "Off hand", v.hand.offScore or v.hand.score)
			end
		elseif v and v.entry and Keep(id, v.entry) then
			Add(v.entry)
		end
	end
	-- Each hand item with the best of the other hand (by score) that the
	-- list holds, other than itself; a one-hander may go without.
	local function Best(list)
		table.sort(list, function(a, b)
			if a.score ~= b.score then
				return a.score > b.score
			end
			return a.name < b.name
		end)
	end
	Best(mains)
	Best(offs)
	local function Pair(entry, others, alone)
		local with
		for _, other in ipairs(others) do
			if other.id ~= entry.id then
				with = other
				break
			end
		end
		if not (with or alone) then
			return
		end
		local gain = entry.score + (with and with.score or 0) - entry.against
		if gain <= 0.01 or (auction and gain < NOTHING) then
			return
		end
		entry.gain, entry.with = gain, with
		if auction then
			entry.perGold = gain / ((entry.price + (with and with.price or 0)) / 10000)
		end
		Add(entry)
	end
	for _, entry in ipairs(mains) do
		Pair(entry, offs, true)
	end
	for _, entry in ipairs(offs) do
		Pair(entry, mains, false)
	end
	ns.results = results
end

-- The search ---------------------------------------------------------------

local ticker
local ids, index -- ForeverData's item list and where the scan is in it
local at, waiting, waitingCount -- the pass: next in order, asked -> when
local warmUntil -- the pass waits for what you wear until then, at most
local needScan, needPass = true, true
local pricesMoved = false -- Auctionator saw items since the scan, the usual list shown
local levelSeen = 0 -- from PLAYER_LEVEL_UP, which can come before UnitLevel follows

local function Stop()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	root.Work.Stop("gearScan")
end

local function Junk(name)
	name = name:lower()
	for _, pattern in ipairs(JUNK) do
		if name:find(pattern) then
			return true
		end
	end
	return false
end

-- Gear at all, and not on the ignore list? That does not change, so it is
-- asked once per item.
local function Gear(id)
	if ignore[id] then
		return false
	end
	-- An item the game does not have never loads.
	if C_Item.DoesItemExistByID and not C_Item.DoesItemExistByID(id) then
		return false
	end
	local known = FD.Item(id)
	local _, _, _, equipLoc, _, class = C_Item.GetItemInfoInstant(id)
	if class == nil then
		class, equipLoc = known and known.class, nil -- the slot comes with the item
	end
	if class ~= WEAPON and class ~= ARMOR then
		return false
	end
	if equipLoc and not GROUP_OF[equipLoc] then
		return false
	end
	return not Junk(known and known.name or "")
end

-- Gear, wearable at your level, with a way to get it.
local function Consider(id)
	if skip[id] then
		return
	end
	if skip[id] == nil then
		skip[id] = not Gear(id)
		if skip[id] then
			return
		end
	end
	local item = FD.Item(id)
	if (item and item.requiredLevel or 0) > me.level then
		return
	end
	local ways, known = Ways(id)
	if #ways == 0 and (known or not db.unknown) then
		-- Out of reach, or of no known source: on the auction house it is not.
		if not Price(id) then
			return
		end
		onlyPriced[id] = true
	end
	candidates[id] = ways
	order[#order + 1] = id
end

local function Loaded(id)
	return C_Item.GetItemInfo(id) ~= nil
end

local function BeginPass()
	ns.phase, at, waiting, waitingCount = "load", 1, {}, 0
	warmUntil = GetTime() + WARM_UP
	ns.progress = { at = 0, of = #order, silent = silentCount }
end

local function Tick()
	local stop = Now() + BUDGET
	if ns.phase == "load" then
		local time = GetTime()
		if warmUntil then
			if not WornAnswers() and time < warmUntil then
				return
			end
			warmUntil = nil
		end
		for id, since in pairs(waiting) do
			local loaded = Loaded(id)
			local late = time - since > GIVE_UP
			if loaded or late then
				-- Loaded, it may still go unjudged (see Judge): it waits on,
				-- until it is late.
				local judged = true
				if not loaded then
					silent[id] = true
					silentCount = silentCount + 1
				elseif Learn(id) then
					judged = Judge(id)
				end
				if judged or late then
					waiting[id] = nil
					waitingCount = waitingCount - 1
				end
			end
		end
		local asked = 0
		while at <= #order and asked < ASK_PER_TICK and waitingCount < WAITING_MAX and Now() < stop do
			local id = order[at]
			at = at + 1
			local known = info[id]
			local ask = false
			if known == nil and not silent[id] then
				if Loaded(id) then
					known = Learn(id)
				else
					ask = true
				end
			end
			if known and not Judge(id) then
				ask = true -- known before, but the game has nothing on it now
			end
			if ask then
				asked = asked + 1
				if C_Item.RequestLoadItemDataByID then
					C_Item.RequestLoadItemDataByID(id)
				end
				waiting[id] = time
				waitingCount = waitingCount + 1
			end
		end
		ns.progress.at, ns.progress.silent = at - 1 - waitingCount, silentCount
		if at > #order and waitingCount == 0 then
			ns.phase = "done"
			Stop()
		end
	end
	ns.Changed()
end

local SHOW_EVERY = 1000 -- items scanned between two redraws of the progress

-- The scan, a Work.lua job: every item in ForeverData's list, a few
-- milliseconds a frame.
local function Scan()
	while true do
		local id = ids[index]
		if not id then
			return
		end
		index = index + 1
		Consider(id)
		ns.progress.at = index - 1
		if index % SHOW_EVERY == 0 then
			ns.Changed()
		end
		root.Work.Pause()
	end
end

-- Scanned: the game is asked for the items, on the ticker.
local function Scanned()
	dirty = true
	BeginPass()
	ticker = C_Timer.NewTicker(TICK, Tick)
	ns.Changed()
end

-- Brings the list up to date, when something changed since it was made.
function ns.Run()
	if not ready then
		return
	end
	if LookAtGear() then
		needPass = true -- a change no event told of
	end
	if not (needScan or needPass) then
		return
	end
	if ns.phase == "scan" and not needScan then
		needPass = false -- the scan under way ends in a pass of its own
		return
	end
	Stop()
	if needScan then
		local _, _, class = UnitClass("player")
		local _, _, race = UnitRace("player")
		me.level = override or math.max(UnitLevel("player"), levelSeen)
		me.side = UnitFactionGroup("player") == "Alliance" and "alliance" or "horde"
		me.race, me.class = race, class
		candidates, order, onlyPriced = {}, {}, {}
		pricesMoved = not ns.HasPrices() -- none to keep items for: look again later
		ids, index = FD.IDs("item"), 1
		ns.phase = "scan"
		ns.progress = { at = 0, of = #ids, silent = silentCount }
		-- Work runs it from the next frame, not here: this can be the middle
		-- of a gear change.
		root.Work.Start("gearScan", Scan, Scanned)
	else
		BeginPass()
		-- The work starts on the next tick, not here: this can be the middle
		-- of a gear change.
		ticker = C_Timer.NewTicker(TICK, Tick)
	end
	needScan, needPass = false, false
	ns.Changed()
end

-- Something changed: the answers (a pass), or also what is in reach (a
-- scan). The work waits until the window is looked at.
function ns.Stale(scan)
	needScan = needScan or scan or false
	needPass = true
	if ns.Shown and ns.Shown() then
		ns.Run()
	end
end

-- UpgradeArrow says something changed, and what kind of thing.
local function ArrowChanged(reason)
	if reason == "names" or reason == "others" then
		ns.Changed() -- a spec's name or role, or another spec's set: the scores are as they were
		return
	end
	local stale = LookAtGear()
	if reason == "skills" then
		skillEpoch = skillEpoch + 1
		mine, dirty = {}, true -- a profession may have come or gone
		stale = true
	elseif reason ~= "gear" then
		epoch = epoch + 1 -- weights, role, level, or a reason not known here
		stale = true
	end
	if stale then
		ns.Stale(false)
	end
end

-- A quest handed in gives its rewards no more.
local function QuestGone(quest)
	local kept, changed = {}, false
	for _, id in ipairs(order) do
		local ways, had = candidates[id], false
		for i = #ways, 1, -1 do
			if ways[i][1] == "quest" and ways[i][2] == quest then
				table.remove(ways, i)
				had = true
			end
		end
		if had and #ways == 0 and not Price(id) then
			candidates[id] = nil
		else
			kept[#kept + 1] = id
			if had and #ways == 0 then
				onlyPriced[id] = true -- now only on the auction house
			end
		end
		changed = changed or had
	end
	if changed then
		order, dirty = kept, true
		ns.Stale(false)
		ns.Changed()
	end
end

-- A source shown or hidden: the same verdicts, collected again.
function ns.ShowSource(key, show)
	db.hidden = type(db.hidden) == "table" and db.hidden or {}
	db.hidden[key] = not show or nil
	dirty = true
	ns.Changed()
end

function ns.ShowUnknown(show)
	db.unknown = show and true or false
	ns.Stale(true)
end

-- The auction house list, on or off: what is in reach changes with it.
-- The other list: the same items, collected again. A scan only when the
-- auction house was looked at since, the usual list shown: new prices can
-- bring items in.
function ns.ShowAuction(show)
	db.auction = show and true or false
	dirty = true
	if show and pricesMoved then
		ns.Stale(true)
	end
	ns.Changed()
end

-- The level the list is made for: a number, or nil for yours.
function ns.Level()
	return override
end

function ns.SetLevel(level)
	level = tonumber(level)
	level = level and math.max(1, math.min(MAX_LEVEL, math.floor(level))) or nil
	if level == UnitLevel("player") then
		level = nil
	end
	if level ~= override then
		override = level
		epoch = epoch + 1 -- what can be used, and so every answer
		ns.Stale(true)
		ns.Changed()
	end
end

-- A new cap only sorts the verdicts again.
function ns.SetAuctionCap(gold)
	gold = tonumber(gold)
	if gold and gold > 0 then
		db.auctionCap = gold
		dirty = true
		ns.Changed()
	end
end

function ns.Ready()
	return ready
end

-- Events (wired in Core.lua) -------------------------------------------------

-- The addon has loaded: its saved settings, and whether ForeverData and
-- ForeverUpgrades' scoring are there to make the list with.
function ns.Init(saved)
	db = saved
	ns.db = db
	-- Without ForeverData the tab says what it needs. Its data must be of the
	-- layout this was written for, and new enough to list items and what
	-- gives them.
	FD = ForeverData
	if not (FD and FD.RequireContract and FD.IDs and FD.Drops and FD.Vendors and FD.QuestsOf and FD.ZonesOf) then
		return
	end
	if not FD.RequireContract(CONTRACT) then
		print("|cffffd100Journal|r: ForeverData does not fit (too old, or of another layout), so no list of upgrades.")
		return
	end
	if not (UpgradeArrow and UpgradeArrow.Evaluate and UpgradeArrow.OnChange) then
		return
	end
	ready = true
	UpgradeArrow.OnChange(ArrowChanged)
end

-- What the tab needs and is missing, or nil.
function ns.Needs()
	if not (UpgradeArrow and UpgradeArrow.Evaluate) then
		return "Gear scoring (Gear/Arrow.lua) did not load."
	elseif not ready then
		return "Needs ForeverData, for where gear comes from."
	end
end

-- Auctionator may have seen new items: in reach for that list.
function ns.AuctionClosed()
	if not ready then
		return
	elseif db.auction then
		dirty = true
		ns.Stale(true)
	else
		pricesMoved = true -- looked for when that list is shown
	end
end

-- A level opens items and quests, and can change every answer.
function ns.LevelUp(level)
	if not ready then
		return
	end
	levelSeen = tonumber(level) or 0
	epoch = epoch + 1
	ns.Stale(true)
end

function ns.QuestTurnedIn(quest)
	if ready then
		QuestGone(tonumber(quest) or 0)
	end
end
