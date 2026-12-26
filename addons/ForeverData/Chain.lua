-- Chain.lua: the way to one or more quests through every quest they need
-- first, as steps in an order to do them in (FD.Chain, at the end).
--
-- Nothing here calls the game: the caller says who the character is, what
-- it has done, what is in its log and where it stands, as Routes does.
local FD = ForeverData
if not FD then
	return
end

local floor, sqrt, min, max, huge = math.floor, math.sqrt, math.min, math.max, math.huge
local EMPTY = {}

-- Yards counted for a place on another continent, or one the order cannot
-- measure (a map the routes have no box for).
local FAR = 20000
-- And for a step with no known place: after all others.
local NOWHERE = 1e6
-- Yards counted to go into an instance, besides the way to its entrance,
-- and as many again to come out: the way in to the portal, the loading,
-- the fighting. So what is ready outside near the entrance is done before
-- going in, and once inside, all that is ready in there before leaving.
local INSIDE = 3000
-- Yards in a hundredth of a map the routes have no box for (a zone is some
-- 3,000 yards across).
local MAP_YARDS = 30
-- At most this many spots a step: looked at for the order, and given with
-- the step.
local SPOTS = 40
-- An item an objective asks for is placed by its likeliest sources, at
-- most SOURCES of them; one that more than COMMON things give (cloth) is not
-- placed by them unless it is a quest item.
local SOURCES, COMMON = 8, 50
local TRADE_GOODS, OTHER_GOODS = 7, 11 -- an item class, and its subclass "Other"
-- The work is done in slices: options.pause is called after this many
-- units of it (a spot measured is one).
local PAUSE_EVERY = 400
-- Work this many yards or less from an instance's entrance is part of a
-- visit to it (Maraudon's caves before the portal).
local NEAR_DOOR = 600
-- Of the things that drop an item a quest needs first, those at least this
-- share as likely as the likeliest are gone to.
local LIKELY = 1 / 3

-- Kept by hand: what no source of the data has. Classic's own scripts, and
-- RestedXP's dungeon guides say the same; the last two are Classic's only.
-- Who is not there until another is dead (npc = the one to kill).
local APPEARS = {
	[12238] = 12201, -- Zaetar's Spirit: Princess Theradras
	[13716] = 12225, -- Celebras the Redeemed: Celebras the Cursed
	[16031] = 10440, -- Ysida Harmon: Baron Rivendare
	[16073] = 16042, -- Spirit of Lord Valthalak: Lord Valthalak
}
-- What starts a quest is there once another quest's work is done.
local CALLED = {
	[6922] = { work = 6921, note = "Appears when the Fathom Stone is looted" }, -- Baron Aquanis
}
-- Where a quest sends one, when the data has it wrong: QuestieDB has the
-- forge hidden in the Deadmines beside its giver in Westfall.
local SENT = {
	[92753] = { zone = 1581, note = "At the forge hidden in the Deadmines" },
}
-- The capitals, by the side that cannot walk in.
local CLOSED = {
	alliance = { [1637] = true, [1638] = true, [1497] = true }, -- Orgrimmar, Thunder Bluff, Undercity
	horde = { [1519] = true, [1537] = true, [1657] = true }, -- Stormwind City, Ironforge, Darnassus
}
-- Who stands within this many yards is dealt with before going on.
local HERE = 50
-- How an item a quest needs first is come by, and how many of it when more
-- than one; and how what is asked for is made of them.
local KHAN = "Use the Amulet of Spirits on his spirit, then kill him"
local HOW = {
	[17761] = KHAN, [17762] = KHAN, [17763] = KHAN, [17764] = KHAN, [17765] = KHAN,
	[17758] = "Use one of the gems to join them with the Amulet of Spirits",
}
local COUNT = { [15447] = 7 }

-- At equal distance a hand-in comes first, then a new quest (often the one
-- the hand-in opened), then the work.
local RANK = { turnin = 0, accept = 1, work = 2 }

---------------------------------------------------------------------------
-- Places
---------------------------------------------------------------------------
local boxes = {}

-- A zone map's box in the world, from the routes; nil when they have none.
local function box(map)
	local b = boxes[map]
	if b == nil then
		local Routes = FD.Routes
		b = map and Routes and Routes.Map and Routes.Map(map) or false
		boxes[map] = b
	end
	return b or nil
end

local instances = {}

-- The instance an area is, or is a part of (a wing); nil for none.
local function instanceOf(area)
	local known = instances[area]
	if known == nil then
		known = false
		local z = FD.Zone(area)
		if z and z.instance then
			known = area
		elseif z and z.parent then
			local parent = FD.Zone(z.parent)
			if parent and parent.instance then
				known = z.parent
			end
		end
		instances[area] = known
	end
	return known or nil
end

-- A place on a game map as the order measures it: where it is on the map
-- (0-100) and, where the routes have the map, in the world (continent,
-- wx, wy in yards).
local function place(map, x, y)
	local p = { map = map, x = x, y = y }
	local b = map and x and y and box(map)
	if b then
		p.continent = b.continent
		p.wx = b.top - y / 100 * b.height
		p.wy = b.left - x / 100 * b.width
	end
	return p
end

-- The whole instance an instance or a wing of one is.
local function whole(instance)
	local z = FD.Zone(instance)
	local parent = z and z.parent and FD.Zone(z.parent)
	return parent and parent.instance and z.parent or instance
end

-- A spot as the order measures it: a place on its zone's map, the thing
-- standing there, and the instance it is in, if any.
local function spot(zone, x, y, thing)
	local z = zone and FD.Zone(zone)
	local s = place(z and z.map, x, y)
	s.zone, s.thing = zone, thing
	s.inside = zone and instanceOf(zone)
	return s
end

-- Yards between two places outside, as the crow flies.
local function between(a, b)
	if a.continent and b.continent then
		if a.continent ~= b.continent then
			return FAR
		end
		local dx, dy = b.wx - a.wx, b.wy - a.wy
		return sqrt(dx * dx + dy * dy)
	end
	if a.map and a.map == b.map and a.x and b.x then
		local dx, dy = b.x - a.x, b.y - a.y
		return sqrt(dx * dx + dy * dy) * MAP_YARDS
	end
	return FAR
end

local doors = {}

-- Where an instance is gone into, as places; nil when none is known. A
-- wing (Dire Maul - West) has none of its own: its instance's.
local function doorsOf(instance)
	local d = doors[instance]
	if d == nil then
		d = false
		local z = FD.Zone(instance)
		local list = z and z.entrances
		if (not list or #list == 0) and z and z.parent then
			local parent = FD.Zone(z.parent)
			list = parent and parent.entrances
		end
		for _, e in ipairs(list or EMPTY) do
			d = d or {}
			d[#d + 1] = place(e.map, e.x, e.y)
		end
		doors[instance] = d
	end
	return d or nil
end

-- Is a place outside at one of the instance's entrances?
local function atDoor(s, instance)
	for _, d in ipairs(s.wx and doorsOf(instance) or EMPTY) do
		if d.continent == s.continent and between(s, d) <= NEAR_DOOR then
			return true
		end
	end
	return false
end

-- The instance's entrance nearest to a place (the first one when it is not
-- known where from), and the yards to it; nil when no entrance is known.
local function door(from, instance)
	local list = doorsOf(instance)
	if not list then
		return nil
	end
	if not from then
		return list[1], 0
	end
	local best, yards
	for _, d in ipairs(list) do
		local y = between(from, d)
		if not best or y < yards then
			best, yards = d, y
		end
	end
	return best, yards
end

-- Where one comes out of an instance one is in: its entrance one went in
-- by, else where one went in from (no entrance known); nil when unknown.
local function exit(at)
	return at.door or at.outside
end

-- Yards from where the character is (at) to a spot. Going into an
-- instance is the way to its nearest entrance and INSIDE; coming out is
-- INSIDE and the way on from the entrance one went in by. An instance with
-- no entrance known is INSIDE away from anywhere.
local function distance(at, s)
	if not at or (s.inside and at.inside == s.inside) then
		return 0
	end
	local yards, from = 0, at
	if at.inside then
		yards, from = INSIDE, exit(at)
	end
	if s.inside then
		local _, way = door(from, s.inside)
		return yards + (way or 0) + INSIDE
	end
	if not from then
		return yards
	end
	return yards + between(from, s)
end

-- Where the character is once at a spot: the spot, or inside its
-- instance, with the entrance gone in by and where from.
local function arrive(at, s)
	if not s.inside then
		return s
	end
	if at and at.inside == s.inside then
		return at
	end
	local from = at and (at.inside and exit(at) or at) or nil
	return { inside = s.inside, door = (door(from, s.inside)), outside = from }
end

-- Every n-th row, so that at most n are left, spread over the list.
local function spread(rows, n)
	if #rows <= n then
		return rows
	end
	local out = {}
	for i = 1, n do
		out[i] = rows[floor((i - 1) * #rows / n) + 1]
	end
	return out
end

local function otherSide(row, side)
	return row.side ~= nil and side ~= nil and row.side ~= side
end

-- The spots of a creature or object, at most n, into a list.
local function thingSpots(kind, id, n, into)
	local thing = { kind = kind, id = id }
	for _, row in ipairs(spread(FD.Spawns(kind, id), n)) do
		into[#into + 1] = spot(row.zone, row.x, row.y, thing)
	end
end

-- Goods one buys or makes, not a thing to go and find: trade goods, but
-- for what only a few creatures or things have (Ogre Tannin, Dark Rune).
local function isGoods(item)
	local info = FD.Item(item)
	if not info or info.class ~= TRADE_GOODS then
		return false
	end
	return info.subclass ~= OTHER_GOODS or info.widespread or FD.DropCount(item) == 0
end

-- Where an item comes from, as things {kind, id} to go to: its likeliest
-- sources, then what QuestieDB names, then its vendors when nothing
-- gives it. One that many things give is placed by those in the quest's
-- own instance (home), when there is one.
local function itemSources(item, side, pause, home)
	local out, seen = {}, {}
	local function add(kind, id)
		local key = kind .. id
		if not seen[key] then
			seen[key] = true
			out[#out + 1] = { kind = kind, id = id }
		end
	end
	local info = FD.Item(item)
	if (info and info.class == 12) or FD.DropCount(item) <= COMMON then
		local list = {}
		for _, d in ipairs(FD.Drops(item, pause)) do
			if d.kind == "npc" or d.kind == "object" then
				list[#list + 1] = d
			end
		end
		table.sort(list, function(a, b)
			return (a.chance or 0) > (b.chance or 0)
		end)
		for i = 1, min(#list, SOURCES) do
			add(list[i].kind, list[i].id)
		end
	elseif home then
		for _, d in ipairs(FD.Drops(item, pause)) do
			if #out >= SOURCES then
				break
			end
			for _, row in ipairs((d.kind == "npc" or d.kind == "object") and FD.Spawns(d.kind, d.id) or EMPTY) do
				local inside = row.zone and instanceOf(row.zone)
				if inside and whole(inside) == home then
					add(d.kind, d.id)
					break
				end
			end
		end
	end
	for _, r in ipairs(FD.Listed(item)) do
		if (r.kind == "npc" or r.kind == "object") and not otherSide(r, side) and #out < 2 * SOURCES then
			add(r.kind, r.id)
		end
	end
	if #out == 0 then
		for _, v in ipairs(FD.Vendors(item)) do
			if #out >= SOURCES then
				break
			end
			add("npc", v.npc)
		end
	end
	return out
end

-- Where a quest is taken or handed in: its givers' (or enders') spots, and
-- the item that starts it, if one does (then the spots are its sources').
local function whoSpots(rows, side, pause)
	local spots, item = {}, nil
	for _, r in ipairs(rows) do
		if not otherSide(r, side) then
			if r.kind == "npc" or r.kind == "object" then
				thingSpots(r.kind, r.id, SPOTS, spots)
			elseif r.kind == "item" then
				item = item or r.id
				for _, t in ipairs(itemSources(r.id, side, pause)) do
					thingSpots(t.kind, t.id, SOURCES, spots)
				end
			end
		end
	end
	return spread(spots, SPOTS), item
end

local homes

-- The instance a quest is filed under, whole; nil for none. As the lists of
-- the instances have it (FD.QuestsOf "zone"): a quest filed under the area
-- outside of the same name is in them too.
local function homeOf(q, tick)
	if not homes then
		local found = {}
		for _, area in ipairs(FD.IDs("zone")) do
			local z = FD.Zone(area)
			if z and z.instance then
				for _, row in ipairs(FD.QuestsOf("zone", area)) do
					found[row.quest] = found[row.quest] or whole(area)
				end
			end
			if tick then
				tick(10)
			end
		end
		homes = found
	end
	return q.id and homes[q.id]
end

-- The items a quest needs first to do what it asks, and where they come
-- from: rows {item, spots}, in the data's order. Left out are those it
-- gives, or that are in something it gives, those it asks for itself, and
-- those what it has one kill drops anyway. Those with a source in the
-- quest's own instance are looked for there only.
local function needed(q, pause)
	local have, killed, out = {}, {}, {}
	for _, g in ipairs(q.given or EMPTY) do
		have[g.item] = true
	end
	for _, o in ipairs(q.objectives) do
		if o.kind == "item" then
			have[o.id] = true
		elseif o.kind == "npc" then
			killed[o.id] = true
		end
	end
	local home = homeOf(q)
	for _, item in ipairs(q.needsItems or EMPTY) do
		local list, best, skip = {}, 0, have[item]
		for _, d in ipairs(not skip and FD.Drops(item, pause) or EMPTY) do
			if (d.kind == "item" and have[d.id]) or (d.kind == "npc" and killed[d.id]) then
				skip = true
			elseif d.kind == "npc" or d.kind == "object" then
				list[#list + 1] = d
				best = max(best, d.chance or 0)
			end
		end
		if not skip then
			local spots, own = {}, {}
			for _, d in ipairs(list) do
				if (d.chance or 0) >= best * LIKELY then
					thingSpots(d.kind, d.id, SPOTS, spots)
				end
			end
			for _, s in ipairs(spots) do
				if home and s.inside and whole(s.inside) == home then
					own[#own + 1] = s
				end
			end
			spots = spread(#own > 0 and own or spots, SPOTS)
			if #spots > 0 then
				out[#out + 1] = { item = item, spots = spots }
			end
		end
	end
	return out
end

-- Why a quest's work has no place, or how it is done without one.
local function whyNowhere(q, needs)
	local item
	for _, o in ipairs(q.objectives) do
		if o.kind == "faction" then
			local f = FD.Faction(o.id)
			return "Standing with " .. (type(f) == "table" and f.name or type(f) == "string" and f or "a faction")
		end
		item = item or (o.kind == "item" and o.id) or nil
	end
	if item and HOW[item] then
		return HOW[item]
	end
	if #needs > 0 then
		local names = {}
		for i, n in ipairs(needs) do
			local known = FD.Item(n.item)
			names[i] = known and known.name or ("item " .. n.item)
		end
		return "Made with " .. table.concat(names, ", ")
	end
	if item and #FD.CreatedBy(item) > 0 then
		return "Made by a profession: craft it, or buy it"
	end
	if item and FD.DropCount(item) > COMMON then
		return "Many creatures drop it"
	end
	return "Where to do this is not known: see the quest's text"
end

-- The instance a spot is in, or "out" for the world outside.
local function where(s)
	return s.inside or "out"
end

-- Where a quest's work is done, in parts: its objectives' creatures and
-- objects, the sources of the items it asks for, and the places it sends
-- one. A place is outside, or an instance (a wing is a place of its own).
-- One part when one place serves every objective: only the spots there.
-- Else a part for each place some objective can only be done in, then,
-- for the objectives none of those serve, the place that serves the most
-- of them, and so on; an objective goes with the first part of a place
-- it can be done in, with its spots there only. The places it sends one
-- (FD.Places: a punch card's machines, some outside and some in) do not
-- decide where the work is: their spots go with a part in the same place,
-- and are left out where there is none. Rows {spots, objectives (indexes
-- into q.objectives)}. Also true when it sends one somewhere.
-- When the quest is filed under an instance and one place in it serves
-- every objective, the places outside are left out of the part's spots and
-- are its others, atDoor true when they are all at the entrance. Third the
-- objectives that are goods to buy or make: in no part, nil for none.
local function workParts(q, side, pause)
	local home = homeOf(q)
	-- Each objective's things, as units, and the places it sends one.
	local units = {}
	local function add(unit, kind, id)
		local key = kind .. id
		if not unit.seen[key] then
			unit.seen[key] = true
			unit.things[#unit.things + 1] = { kind = kind, id = id }
		end
	end
	local count, goods = 0, nil
	for i, o in ipairs(q.objectives) do
		local unit = { things = {}, seen = {}, objectives = { i }, spots = {} }
		if (o.kind == "npc" or o.kind == "object") and not otherSide(o, side) then
			add(unit, o.kind, o.id)
		elseif o.kind == "item" and isGoods(o.id) then
			goods = goods or {}
			goods[#goods + 1] = i
			unit = nil
		elseif o.kind == "item" then
			for _, t in ipairs(itemSources(o.id, side, pause, home)) do
				add(unit, t.kind, t.id)
			end
		end
		unit = unit or { things = {}, goods = true }
		if not unit.goods then
			units[#units + 1] = unit
		end
		count = count + #unit.things
	end
	local places = FD.Places(q.id)
	local known = SENT[q.id]
	if known then
		places = { { spots = { { zone = known.zone } } } }
	end
	local sent = { things = {}, seen = {}, objectives = {}, spots = {} }
	for _, p in ipairs(places) do
		for _, t in ipairs(p.things or EMPTY) do
			add(sent, t.kind, t.id)
		end
	end
	count = count + #sent.things
	local each = max(4, floor(SPOTS / max(1, count)))
	for _, unit in ipairs(units) do
		for _, t in ipairs(unit.things) do
			thingSpots(t.kind, t.id, each, unit.spots)
		end
	end
	for _, t in ipairs(sent.things) do
		thingSpots(t.kind, t.id, each, sent.spots)
	end
	for _, p in ipairs(places) do
		for _, s in ipairs(p.spots or EMPTY) do
			local sp = spot(s.zone, s.x, s.y)
			-- The entrance, named for a place inside.
			if home and not sp.inside and atDoor(sp, home) then
				sp = spot(home)
			end
			sent.spots[#sent.spots + 1] = sp
		end
	end

	-- The places each objective can be done in, in the order first seen.
	local placed = {}
	for _, unit in ipairs(units) do
		unit.places, unit.placeList = {}, {}
		for _, s in ipairs(unit.spots) do
			local w = where(s)
			if not unit.places[w] then
				unit.places[w] = true
				unit.placeList[#unit.placeList + 1] = w
			end
		end
		if #unit.spots > 0 then
			placed[#placed + 1] = unit
		end
	end
	-- The places chosen. Those that serve every objective, all of them
	-- (the order picks among them): one part. Else as above.
	local chosen = {}
	local function choose(w)
		if not chosen[w] then
			chosen[w] = true
			chosen[#chosen + 1] = w
		end
	end
	if #placed == 0 then
		-- Nothing known to do but the places it sends one: any of them.
		for _, s in ipairs(sent.spots) do
			choose(where(s))
		end
	else
		for _, w in ipairs(placed[1].placeList) do
			local all = true
			for _, unit in ipairs(placed) do
				if not unit.places[w] then
					all = false
					break
				end
			end
			if all then
				choose(w)
			end
		end
	end
	local single = #chosen > 0 or #placed == 0
	local others, near = nil, true
	if single and home then
		local own = {}
		for _, w in ipairs(chosen) do
			if w ~= "out" and whole(w) == home then
				own[#own + 1] = w
			end
		end
		if #own > 0 and #own < #chosen then
			others = {}
			for _, unit in ipairs(placed) do
				for _, s in ipairs(unit.spots) do
					if not s.inside and chosen.out then
						others[#others + 1] = s
						near = near and atDoor(s, home)
					end
				end
			end
			chosen = own
			for _, w in ipairs(own) do
				chosen[w] = true
			end
		end
	end
	if not single then
		for _, unit in ipairs(placed) do
			if #unit.placeList == 1 then
				choose(unit.placeList[1])
			end
		end
		while true do
			-- Objectives served, then spots there.
			local tally, room, seen, best = {}, {}, {}, nil
			for _, unit in ipairs(placed) do
				local covered = false
				for _, w in ipairs(unit.placeList) do
					covered = covered or chosen[w] or false
				end
				if not covered then
					for _, w in ipairs(unit.placeList) do
						if not tally[w] then
							seen[#seen + 1] = w
						end
						tally[w] = (tally[w] or 0) + 1
					end
					for _, s in ipairs(unit.spots) do
						local w = where(s)
						room[w] = (room[w] or 0) + 1
					end
				end
			end
			for _, w in ipairs(seen) do
				local n = tally[w]
				if not best or n > tally[best] or (n == tally[best] and room[w] > room[best]) then
					best = w
				end
			end
			if not best then
				break
			end
			choose(best)
		end
	end

	-- The parts, with the spots in their places only.
	local all, parts = {}, {}
	if single then
		all[1] = { spots = {}, objectives = {} }
		for _, w in ipairs(chosen) do
			parts[w] = all[1]
		end
	else
		for _, w in ipairs(chosen) do
			parts[w] = { spots = {}, objectives = {} }
			all[#all + 1] = parts[w]
		end
	end
	for _, unit in ipairs(placed) do
		-- The first chosen place it can be done in.
		local into
		for _, w in ipairs(chosen) do
			if unit.places[w] then
				into = w
				break
			end
		end
		local part = parts[into]
		for _, s in ipairs(unit.spots) do
			local w = where(s)
			if w == into or (single and chosen[w]) then
				part.spots[#part.spots + 1] = s
			end
		end
		for _, i in ipairs(unit.objectives) do
			part.objectives[#part.objectives + 1] = i
		end
	end
	for _, s in ipairs(sent.spots) do
		local part = parts[where(s)]
		if part then
			part.spots[#part.spots + 1] = s
		end
	end
	-- Objectives with no spot known: with the first part.
	for _, unit in ipairs(units) do
		if #unit.spots == 0 then
			for _, i in ipairs(unit.objectives) do
				all[1].objectives[#all[1].objectives + 1] = i
			end
		end
	end
	for _, part in ipairs(all) do
		table.sort(part.objectives)
		part.spots = spread(part.spots, SPOTS)
	end
	if others and #others > 0 then
		all[1].others, all[1].atDoor = spread(others, SPOTS), near
	end
	return all, #places > 0, goods
end

---------------------------------------------------------------------------
-- Which quests
---------------------------------------------------------------------------
-- Why the character cannot take a quest; nil when it can.
local function refusal(q, o)
	if q.side and o.side and q.side ~= o.side then
		return "side"
	end
	if o.race and #q.races > 0 then
		local listed = false
		for _, race in ipairs(q.races) do
			listed = listed or race == o.race
		end
		if not listed then
			return "race"
		end
	end
	if o.class and q.classes and q.classes ~= 0 and floor(q.classes / 2 ^ (o.class - 1)) % 2 == 0 then
		return "class"
	end
	if (q.untilQuest and o.done(q.untilQuest)) or (q.disabledBy and o.done(q.disabledBy)) then
		return "gone"
	end
	return nil
end

-- Are all the places in the other side's capitals (a neutral giver there
-- serves both sides in the data)? Not for a quest of the instance whose
-- entrance is there too: who goes in is there anyway.
local function closed(q, spots, side)
	local list = CLOSED[side]
	if not list or #spots == 0 then
		return false
	end
	local home = homeOf(q)
	for _, s in ipairs(spots) do
		if not list[s.zone] or (home and atDoor(s, home)) then
			return false
		end
	end
	return true
end

-- The quest that gives the item starting this one, among those it needs;
-- nil when none does.
local function rewardedBy(q, item)
	for _, list in ipairs(item and { q.requiresOne, q.requiresAll } or EMPTY) do
		for _, id in ipairs(list) do
			local before = FD.Quest(id)
			for _, r in ipairs(before and before.rewards or EMPTY) do
				if r == item then
					return id
				end
			end
		end
	end
	return nil
end

-- The quests the targets need, each before the quests that need it:
-- records {id, quest, needs (the quests to hand in first), taken}.
local function resolve(targets, o, problem, tick)
	local records, order = {}, {}
	local want

	-- Of quests one of which is needed: true when one is done; else the one
	-- to do (in the log, already wanted, or the first the character can
	-- take); nil when it can take none.
	local function pick(list)
		for _, id in ipairs(list) do
			if o.done(id) then
				return true
			end
		end
		for _, id in ipairs(list) do
			if o.taken(id) then
				return id
			end
		end
		for _, id in ipairs(list) do
			if records[id] then
				return id
			end
		end
		for _, id in ipairs(list) do
			local q = FD.Quest(id)
			if q and not refusal(q, o) then
				return id
			end
		end
		return nil
	end

	function want(id, depth)
		if o.done(id) then
			return true
		end
		local record = records[id]
		if record ~= nil then
			return record ~= false
		end
		tick(10)
		local q = FD.Quest(id)
		local why = not q and "unknown" or refusal(q, o)
		if why then
			records[id] = false
			problem(id, why)
			return false
		end
		record = { id = id, quest = q, needs = {}, taken = o.taken(id) }
		if not record.taken then
			record.spots, record.item = whoSpots(q.starts, o.side, o.pause)
			record.from = rewardedBy(q, record.item)
			if o.startable and #record.spots == 0 and not record.from then
				records[id] = false
				problem(id, "giver")
				return false
			end
			if closed(q, record.spots, o.side) then
				records[id] = false
				problem(id, "city")
				return false
			end
		end
		records[id] = record
		-- In the log: whatever it needed is done.
		if not record.taken and depth < 60 then
			local barred = false
			local function need(other)
				if want(other, depth + 1) then
					record.needs[#record.needs + 1] = other
				elseif other ~= q.fromQuest then
					barred = true
				end
			end
			for _, other in ipairs(q.requiresAll) do
				if not o.done(other) then
					need(other)
				end
			end
			if q.fromQuest and not o.done(q.fromQuest) then
				need(q.fromQuest)
			end
			if #q.requiresOne > 0 then
				local chosen = pick(q.requiresOne)
				if chosen == nil then
					problem(id, "choice")
					barred = true
				elseif chosen ~= true then
					need(chosen)
				end
			end
			if barred and o.startable then
				records[id] = false
				problem(id, "before")
				return false
			end
		end
		order[#order + 1] = record
		return true
	end

	for _, id in ipairs(targets) do
		if o.done(id) then
			problem(id, "done")
		else
			want(id, 0)
		end
	end
	return order, records
end

---------------------------------------------------------------------------
-- The order
---------------------------------------------------------------------------
local function output(s)
	return { zone = s.zone, map = s.map, x = s.x, y = s.y, inside = s.inside, thing = s.thing }
end

-- The instance (whole) a step is done in: the one all its spots are in; or
-- for a quest filed under an instance (s.home), that one when it can be
-- taken or worked at in there or at the entrance (its spots elsewhere are
-- then left out). Nil for none.
local function onlyIn(s, tick)
	tick(#s.spots)
	if s.home and s.kind ~= "turnin" then
		local own = {}
		for _, sp in ipairs(s.spots) do
			if sp.inside and whole(sp.inside) == s.home or not sp.inside and atDoor(sp, s.home) then
				own[#own + 1] = sp
			end
		end
		if #own > 0 then
			s.spots = own
			return s.home
		end
	end
	local inside
	for _, sp in ipairs(s.spots) do
		local w = sp.inside and whole(sp.inside)
		if not w or (inside and w ~= inside) then
			return nil
		end
		inside = w
	end
	return inside
end

-- For each instance, the steps outside it that steps in it wait for, not
-- by way of a step in it: what to do before going in, so that one goes
-- in once (taking a quest on another continent first, say).
local function feeders(steps, tick)
	local into = {}
	for _, s in ipairs(steps) do
		s.only = onlyIn(s, tick)
		s.out = false
		for _, sp in ipairs(s.only and s.spots or EMPTY) do
			s.out = s.out or not sp.inside
		end
	end
	for _, s in ipairs(steps) do
		local inside = s.only
		if inside then
			local set = into[inside] or {}
			into[inside] = set
			-- Through what is done at the entrance too: that itself is to be
			-- done first when something away from here waits for it.
			local stack, seen = { s }, {}
			while #stack > 0 do
				local at = table.remove(stack)
				for _, before in ipairs(at.after) do
					local here = before.only == inside
					if not here or (before.out and at.only ~= inside) then
						set[before] = true
					end
					if (not here or before.out) and not seen[before] then
						seen[before] = true
						stack[#stack + 1] = before
					end
				end
				tick(1)
			end
		end
	end
	return into
end

-- The steps of a quest chain, nearest first: each time the step that is
-- ready (all it waits for done) and nearest to where the last one left the
-- character. As the crow flies, in world yards; another continent counts
-- as far, going into or out of an instance as INSIDE besides the way to
-- or from its entrance. Before going to an instance, or to work at its
-- entrance, what is ready of what steps there wait for is done first,
-- however far; once there, all that is ready there is done before leaving.
-- A step with no known place comes when nothing else is ready, but what
-- is made of things got just before (s.here) comes right then.
local function order(steps, from, tick, problem)
	local feed = feeders(steps, tick)
	-- How many steps each waits for, and which wait for it.
	local waiting, dependants = {}, {}
	local open = {}
	for i, s in ipairs(steps) do
		s.index = i
		waiting[s] = #s.after
		for _, before in ipairs(s.after) do
			dependants[before] = dependants[before] or {}
			table.insert(dependants[before], s)
		end
		if #s.after == 0 then
			open[#open + 1] = s
		end
	end
	local out = {}
	local at = from
	local working = false -- the last step was work in an instance
	local site -- the instance (whole) one is in or at the entrance of
	-- The nearest of the open steps that keep(s) allows.
	local function nearest(keep)
		local best, bestAt, bestCost, bestSpot
		for n, s in ipairs(open) do
			if keep(s) then
				local cost, chosen = s.here and 0 or NOWHERE, nil
				if #s.spots > 0 then
					cost = huge
					for _, sp in ipairs(s.spots) do
						local d = distance(at, sp)
						if d < cost then
							cost, chosen = d, sp
						end
					end
				end
				-- Ties: a hand-in, then a new quest, then the work; then the
				-- quest's place in the chain.
				-- In an instance, all the work that is ready is one stretch:
				-- the last boss is not killed before what else is asked.
				local rank = RANK[s.kind]
				if working and s.kind == "work" and cost == 0 and not s.here then
					rank = -1
				end
				-- At its entrance, the quests there are taken before any work.
				if site and s.only == site and s.kind == "accept" and not (at and at.inside) and cost < INSIDE then
					cost = cost - INSIDE
				end
				cost = cost + rank * 0.01 + s.index * 1e-6
				if not best or cost < bestCost then
					best, bestAt, bestCost, bestSpot = s, n, cost, chosen
				end
				tick(1 + #s.spots)
			end
		end
		return best, bestAt, bestSpot
	end
	local function any()
		return true
	end
	while #open > 0 do
		local best, bestAt, bestSpot
		-- Who stands right here, outside, is dealt with first.
		local met = at and not at.inside
		if met then
			best, bestAt, bestSpot = nearest(function(s)
				return s.kind ~= "work" and #s.spots > 0
			end)
			met = best and bestSpot and not bestSpot.inside and distance(at, bestSpot) <= HERE
			if not met then
				best = nil
			end
		end
		if site and not best then
			best, bestAt, bestSpot = nearest(function(s)
				return s.only == site or s.here
			end)
		end
		if not best then
			best, bestAt, bestSpot = nearest(any)
		end
		-- Going to an instance: first what is ready of what waits
		-- elsewhere; and when that is in another, the same for it.
		local going = best.only or (bestSpot and bestSpot.inside and whole(bestSpot.inside))
		local seen = {}
		while going and not met and not (at and at.inside and going == site) and feed[going] and not seen[going] do
			seen[going] = true
			local set, to = feed[going], going
			local first, firstAt, firstSpot = nearest(function(s)
				return set[s] and (s.only == to or not seen[s.only or 0])
			end)
			if not first then
				break
			end
			best, bestAt, bestSpot = first, firstAt, firstSpot
			going = first.only
			if not going then
				-- On the way there, what is nearer and no instance's: the
				-- hand-ins of this zone before another continent.
				best, bestAt, bestSpot = nearest(function(s)
					return s == first or (not s.only and #s.spots > 0)
				end)
			end
		end
		-- About to go in: the quests at the entrance first.
		local into = not met and bestSpot and bestSpot.inside and whole(bestSpot.inside)
		if into and not (at and at.inside and whole(at.inside) == into) then
			local first, firstAt, firstSpot = nearest(function(s)
				return s.kind == "accept" and s.only == into and s.out
			end)
			if first and firstSpot and not firstSpot.inside then
				best, bestAt, bestSpot = first, firstAt, firstSpot
			end
		end
		if bestSpot and not met then
			site = best.only or (bestSpot.inside and whole(bestSpot.inside)) or nil
		end
		table.remove(open, bestAt)
		best.at = bestSpot
		if bestSpot then
			at = arrive(at, bestSpot)
		end
		out[#out + 1] = best
		working = best.kind == "work" and at ~= nil and at.inside ~= nil
		for _, s in ipairs(dependants[best] or EMPTY) do
			waiting[s] = waiting[s] - 1
			if waiting[s] == 0 then
				open[#open + 1] = s
			end
		end
	end
	if #out < #steps then
		-- What is left waits for itself (QuestieDB has a loop): in the
		-- chain's order, each quest said once.
		local placed = {}
		for _, s in ipairs(out) do
			placed[s] = true
		end
		for _, s in ipairs(steps) do
			if not placed[s] then
				out[#out + 1] = s
				problem(s.quest, "loop")
			end
		end
	end
	return out
end

-- Counts work in rough units (a spot measured is one) and calls pause
-- after every PAUSE_EVERY of them.
local function pacer(pause)
	if not pause then
		return function() end
	end
	local done = 0
	return function(units)
		done = done + units
		if done >= PAUSE_EVERY then
			done = 0
			pause()
		end
	end
end

-- FD.Chain gives the way to one or more quests (targets, quest IDs)
-- through every quest they need first: what to take, do and hand in, in an
-- order to do it in. options:
--   side    "alliance" or "horde": the other side's quests, givers and
--           enders are left out
--   race    the character's race (FD.Race's IDs) and class (1 Warrior ..
--   class   11 Druid): quests it cannot take are left out
--   done    function(questID): true when the character has handed it in
--   taken   function(questID): true when it is in the quest log
--   from    { map = uiMapID, x, y (0-100) }: where the character stands;
--           without it the order starts anywhere
--   startable  true: a quest nobody is known to give, or that needs one
--           the character cannot take, is left out (a guide would stop at
--           it); else it is in, with a note
--   pause   called between slices of the work (see FD.Search)
-- What a target needs first is done first; where it needs one of several
-- quests, the one done, else the one in the log, else one already on the
-- way, else the first it can take. A quest in the log needs nothing first.
--
-- Gives { steps, quests, problems, targets, bring }. steps in order, each
--   { kind = "accept", "work" or "turnin", quest, level (the level the
--     quest asks, nil for none),
--     zone, map, x, y, inside, thing: the spot the order went by (the
--       nearest to the step before): its area, the game map its x and y
--       (0-100) are on, the instance it is in (no x and y in there), the
--       thing standing there {kind = "npc" or "object", id}; all nil for a
--       step with no known place,
--     spots: every place the step can be done at, at most 40, rows {zone,
--       map, x, y, inside, thing}: a giver's or ender's spots, an
--       objective's creatures and objects, the sources of the items it
--       asks for, the places it sends one,
--     item: an accept's item that starts the quest (spots are where it
--       comes from),
--     objectives: a work step's objectives (indexes into FD.Quest's
--       objectives), when the work is split over places it alone can be
--       done in (inside an instance and outside, say); nil when the step
--       is all of the quest's work,
--     need, count: of a work step that is getting an item the quest needs
--       before what it asks can be done (no objective of its own): the
--       item, and how many,
--     note: a line to say with the step (why it has no place, who must be
--       dead first, how it is done), nil for none }
-- A quest in the log has no accept; one with nothing to do but go
-- somewhere (deliver a letter) has no work. quests is every quest of the
-- chain in the order of its first step, targets those asked for that are in
-- it. bring is the goods to have before going into an instance, for quests
-- taken and handed in there: rows {quest, items (IDs)}. problems are rows {quest, why}:
-- "done" (a target handed in already), "unknown" (not in the data),
-- "before" (it needs a quest that is left out; only with startable),
-- "side", "race", "class", "gone" (no longer offered: what closes it is
-- done), "choice" (it needs one of several quests first and the character
-- can take none), "city" (it is only given in the other side's capital;
-- left out too), "giver" or "ender" (nobody known starts or ends it),
-- "loop" (the data has it wait for itself); a quest the character cannot
-- take is left out, and what needs it stays in. Nil and why when targets
-- is no list of quests.
function FD.Chain(targets, options)
	if type(targets) ~= "table" or #targets == 0 then
		return nil, "no quests"
	end
	options = options or EMPTY
	local function no()
		return false
	end
	local o = {
		side = type(options.side) == "string" and options.side:lower() or nil,
		race = options.race,
		class = options.class,
		done = options.done or no,
		taken = options.taken or no,
		startable = options.startable,
		pause = options.pause,
	}
	local pause = options.pause
	local tick = pacer(pause)

	local problems, said = {}, {}
	local function problem(id, why)
		local key = id .. why
		if not said[key] then
			said[key] = true
			problems[#problems + 1] = { quest = id, why = why }
		end
	end

	homeOf(EMPTY, tick) -- made here, sliced
	local records, byID = resolve(targets, o, problem, tick)

	local steps = {}
	for _, r in ipairs(records) do
		local q = r.quest
		local level = q.requiredLevel and q.requiredLevel > 0 and q.requiredLevel or nil
		local accept, work
		if not r.taken then
			if #q.starts == 0 then
				problem(r.id, "giver")
			end
			accept = { kind = "accept", quest = r.id, level = level, spots = r.spots, item = r.item, home = homeOf(q),
				after = {} }
			if #r.spots == 0 then
				local before = r.from and FD.Quest(r.from)
				accept.here = before ~= nil
				accept.note = before and ("The item is from " .. before.name) or "Where to take this is not known"
			end
			steps[#steps + 1] = accept
			r.accept = accept
		end
		local parts, sends, goods = workParts(q, o.side, pause)
		local works, spotCount = {}, 0
		-- What it needs first: the first before the others (the Amulet of
		-- Spirits calls the khans), all before the work itself.
		local needs, before = needed(q, pause), {}
		for i, n in ipairs(needs) do
			local get = { kind = "work", quest = r.id, level = level, spots = n.spots, home = homeOf(q), need = n.item,
				count = COUNT[n.item] or 1, note = HOW[n.item], after = { accept } }
			get.after[#get.after + 1] = before[1]
			steps[#steps + 1] = get
			before[i] = get
			works[i] = get
			spotCount = spotCount + #n.spots
		end
		if #q.objectives > #(goods or EMPTY) or sends then
			for _, part in ipairs(parts) do
				work = { kind = "work", quest = r.id, level = level, spots = part.spots, home = homeOf(q), after = { accept } }
				for _, get in ipairs(before) do
					work.after[#work.after + 1] = get
				end
				if #part.spots == 0 then
					work.here = #needs > 0
					work.note = whyNowhere(q, needs)
				elseif part.others then
					work.others = part.others
					work.note = part.atDoor and "Those outside, at the entrance, count too" or nil
				end
				if SENT[r.id] then
					work.note = SENT[r.id].note
				end
				if #parts > 1 or goods then
					work.objectives = part.objectives
				end
				steps[#steps + 1] = work
				works[#works + 1] = work
				spotCount = spotCount + #part.spots
			end
		end
		if #q.ends == 0 then
			problem(r.id, "ender")
		end
		-- Goods to buy or make: last, and no place to go to. Of a quest both
		-- taken and handed in inside, they are to be brought along (bring):
		-- one is not sent out for them.
		local buy
		if goods then
			local names = {}
			for i, n in ipairs(goods) do
				local item = FD.Item(q.objectives[n].id)
				names[i] = item and item.name or "an item"
			end
			buy = { kind = "work", quest = r.id, level = level, spots = {}, after = { accept },
				note = "Buy or make: " .. table.concat(names, ", ") }
			if #works > 0 then
				buy.objectives = goods
				for _, w in ipairs(works) do
					buy.after[#buy.after + 1] = w
				end
			end
			steps[#steps + 1] = buy
			works[#works + 1] = buy
		end
		if #works == 0 then
			works[1] = accept
		end
		r.turnin = { kind = "turnin", quest = r.id, level = level, spots = (whoSpots(q.ends, o.side, pause)),
			after = works }
		if #r.turnin.spots == 0 then
			r.turnin.note = "Where to hand this in is not known"
		end
		if buy and accept and accept.spots[1] and accept.spots[1].inside and r.turnin.spots[1] and r.turnin.spots[1].inside then
			buy.here, buy.bring = true, true
		end
		steps[#steps + 1] = r.turnin
		tick(20 + 2 * (spotCount + #r.turnin.spots + (accept and #accept.spots or 0)))
	end
	-- Does a step wait for another, by way of others or not?
	local function waitsFor(step, other, seen)
		if step == other then
			return true
		end
		if seen[step] then
			return false
		end
		seen[step] = true
		tick(1)
		for _, before in ipairs(step.after) do
			if waitsFor(before, other, seen) then
				return true
			end
		end
		return false
	end
	-- A quest is taken once what it needs is handed in; one offered from
	-- another on (fromQuest) once that is taken.
	for _, r in ipairs(records) do
		for _, other in ipairs(r.accept and r.needs or EMPTY) do
			local before = byID[other]
			if before and other == r.quest.fromQuest then
				r.accept.after[#r.accept.after + 1] = before.accept
			elseif before and before.turnin then
				r.accept.after[#r.accept.after + 1] = before.turnin
			end
		end
		local called = r.accept and CALLED[r.id]
		if called and byID[called.work] then
			r.accept.note = called.note
			for _, w in ipairs(steps) do
				if w.quest == called.work and w.kind == "work" then
					r.accept.after[#r.accept.after + 1] = w
				end
			end
		end
	end

	-- One that only leads to another (no need of that one's) is handed in
	-- before that is taken: after, it is of no use, or not offered. The same
	-- for one offered until another is done.
	local function first(step, later)
		if step and later and step ~= later and not waitsFor(step, later, {}) and not waitsFor(later, step, {}) then
			later.after[#later.after + 1] = step
		end
	end
	for _, r in ipairs(records) do
		local q = r.quest
		local to = q.next and byID[q.next]
		first(r.turnin, to and to.accept)
		for _, id in ipairs({ q.untilQuest or 0, q.disabledBy or 0 }) do
			local closes = byID[id]
			first(r.accept, closes and closes.turnin)
		end
	end
	-- Work that can be done outside too is done there when its hand-in is
	-- outside and something in the instance waits for it: one goes in once.
	for _, r in ipairs(records) do
		for _, w in ipairs(steps) do
			if w.quest == r.id and w.others and r.turnin.spots[1] and not r.turnin.spots[1].inside then
				for _, s in ipairs(steps) do
					if s.quest ~= r.id and s.spots[1] and s.spots[1].inside and whole(s.spots[1].inside) == w.home
						and waitsFor(s, r.turnin, {}) then
						w.spots, w.others, w.note = w.others, nil, nil
						break
					end
				end
			end
		end
	end
	-- Who appears after a kill: after the work that has one make it, but
	-- for work that itself waits for the step.
	for _, s in ipairs(steps) do
		local thing = s.kind ~= "work" and s.spots[1] and s.spots[1].thing
		local kill = thing and thing.kind == "npc" and APPEARS[thing.id]
		if kill then
			local n = FD.Npc(kill)
			s.note = ("Appears once %s is dead"):format(n and n.name or "another")
			-- A hand-in follows its own work with who appears, and so does a
			-- quest that follows one handed in there.
			local met = s.kind == "turnin"
			for _, before in ipairs(s.after) do
				local at = before.kind == "turnin" and before.spots[1] and before.spots[1].thing
				met = met or (at ~= nil and at.kind == "npc" and at.id == thing.id) or false
			end
			for _, w in ipairs(met and EMPTY or steps) do
				for _, sp in ipairs(w.kind == "work" and w.spots or EMPTY) do
					if sp.thing and sp.thing.kind == "npc" and sp.thing.id == kill and not waitsFor(w, s, {}) then
						s.after[#s.after + 1] = w
						break
					end
				end
			end
		end
	end

	local from
	if type(options.from) == "table" and options.from.map then
		from = place(options.from.map, options.from.x, options.from.y)
	end

	local plan = { steps = {}, quests = {}, problems = problems, targets = {}, bring = {} }
	for _, id in ipairs(targets) do
		if byID[id] then
			plan.targets[#plan.targets + 1] = id
		end
	end
	local listed = {}
	for _, s in ipairs(order(steps, from, tick, problem)) do
		local step = { kind = s.kind, quest = s.quest, level = s.level, item = s.item, objectives = s.objectives,
			need = s.need, count = s.count, note = s.note, spots = {} }
		if s.at then
			local at = output(s.at)
			step.zone, step.map, step.x, step.y, step.inside, step.thing = at.zone, at.map, at.x, at.y, at.inside, at.thing
		end
		for i, sp in ipairs(s.spots) do
			step.spots[i] = output(sp)
		end
		if s.bring then
			local row = { quest = s.quest, items = {} }
			local objectives = FD.Quest(s.quest).objectives
			for _, i in ipairs(s.objectives or EMPTY) do
				row.items[#row.items + 1] = objectives[i].id
			end
			for _, o in ipairs(s.objectives and EMPTY or objectives) do
				row.items[#row.items + 1] = o.id
			end
			plan.bring[#plan.bring + 1] = row
		end
		tick(1 + #s.spots)
		plan.steps[#plan.steps + 1] = step
		if not listed[s.quest] then
			listed[s.quest] = true
			plan.quests[#plan.quests + 1] = s.quest
		end
	end
	return plan
end
