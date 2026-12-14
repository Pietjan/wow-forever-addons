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
-- The work is done in slices: options.pause is called after this many
-- units of it (a spot measured is one).
local PAUSE_EVERY = 400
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

-- Where an instance is gone into, as places; nil when none is known.
local function doorsOf(instance)
	local d = doors[instance]
	if d == nil then
		d = false
		local z = FD.Zone(instance)
		for _, e in ipairs(z and z.entrances or EMPTY) do
			d = d or {}
			d[#d + 1] = place(e.map, e.x, e.y)
		end
		doors[instance] = d
	end
	return d or nil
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

-- Where an item comes from, as things {kind, id} to go to: its likeliest
-- sources, then what QuestieDB names, then its vendors when nothing
-- gives it.
local function itemSources(item, side, pause)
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

-- Where a quest's work is done: its objectives' creatures and objects,
-- the sources of the items it asks for, and the places it sends one.
local function workSpots(q, side, pause)
	local things, seen = {}, {}
	local function add(kind, id)
		local key = kind .. id
		if not seen[key] then
			seen[key] = true
			things[#things + 1] = { kind = kind, id = id }
		end
	end
	for _, o in ipairs(q.objectives) do
		if (o.kind == "npc" or o.kind == "object") and not otherSide(o, side) then
			add(o.kind, o.id)
		elseif o.kind == "item" then
			for _, t in ipairs(itemSources(o.id, side, pause)) do
				add(t.kind, t.id)
			end
		end
	end
	local places = FD.Places(q.id)
	for _, p in ipairs(places) do
		for _, t in ipairs(p.things or EMPTY) do
			add(t.kind, t.id)
		end
	end
	local spots = {}
	local each = max(4, floor(SPOTS / max(1, #things)))
	for _, t in ipairs(things) do
		thingSpots(t.kind, t.id, each, spots)
	end
	for _, p in ipairs(places) do
		for _, s in ipairs(p.spots or EMPTY) do
			spots[#spots + 1] = spot(s.zone, s.x, s.y)
		end
	end
	return spread(spots, SPOTS), #places > 0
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
		records[id] = record
		-- In the log: whatever it needed is done.
		if not record.taken and depth < 60 then
			local function need(other)
				if want(other, depth + 1) then
					record.needs[#record.needs + 1] = other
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
				elseif chosen ~= true then
					need(chosen)
				end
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

-- The steps of a quest chain, nearest first: each time the step that is
-- ready (all it waits for done) and nearest to where the last one left the
-- character. As the crow flies, in world yards; another continent counts
-- as far, going into or out of an instance as INSIDE besides the way to
-- or from its entrance, and a step with no known place as right here.
local function order(steps, from, tick, problem)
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
	while #open > 0 do
		local best, bestAt, bestCost, bestSpot
		for n, s in ipairs(open) do
			local cost, chosen = 0, nil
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
			cost = cost + RANK[s.kind] * 0.01 + s.index * 1e-6
			if not best or cost < bestCost then
				best, bestAt, bestCost, bestSpot = s, n, cost, chosen
			end
			tick(1 + #s.spots)
		end
		table.remove(open, bestAt)
		best.at = bestSpot
		if bestSpot then
			at = arrive(at, bestSpot)
		end
		out[#out + 1] = best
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
--   pause   called between slices of the work (see FD.Search)
-- What a target needs first is done first; where it needs one of several
-- quests, the one done, else the one in the log, else one already on the
-- way, else the first it can take. A quest in the log needs nothing first.
--
-- Gives { steps, quests, problems }. steps in order, each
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
--       comes from) }
-- A quest in the log has no accept; one with nothing to do but go
-- somewhere (deliver a letter) has no work. quests is every quest of the
-- chain in the order of its first step. problems are rows {quest, why}:
-- "done" (a target handed in already), "unknown" (not in the data),
-- "side", "race", "class", "gone" (no longer offered: what closes it is
-- done), "choice" (it needs one of several quests first and the character
-- can take none), "giver" or "ender" (nobody known starts or ends it),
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

	local records, byID = resolve(targets, o, problem, tick)

	local steps = {}
	for _, r in ipairs(records) do
		local q = r.quest
		local level = q.requiredLevel and q.requiredLevel > 0 and q.requiredLevel or nil
		local accept, work
		if not r.taken then
			local spots, item = whoSpots(q.starts, o.side, pause)
			if #q.starts == 0 then
				problem(r.id, "giver")
			end
			accept = { kind = "accept", quest = r.id, level = level, spots = spots, item = item, after = {} }
			steps[#steps + 1] = accept
			r.accept = accept
		end
		local spots, sends = workSpots(q, o.side, pause)
		if #q.objectives > 0 or sends then
			work = { kind = "work", quest = r.id, level = level, spots = spots, after = { accept } }
			steps[#steps + 1] = work
		end
		if #q.ends == 0 then
			problem(r.id, "ender")
		end
		r.turnin = { kind = "turnin", quest = r.id, level = level, spots = (whoSpots(q.ends, o.side, pause)),
			after = { work or accept } }
		steps[#steps + 1] = r.turnin
		tick(20 + 2 * (#spots + #r.turnin.spots + (accept and #accept.spots or 0)))
	end
	-- A quest is taken once what it needs is handed in.
	for _, r in ipairs(records) do
		for _, other in ipairs(r.accept and r.needs or EMPTY) do
			local before = byID[other]
			if before and before.turnin then
				r.accept.after[#r.accept.after + 1] = before.turnin
			end
		end
	end

	local from
	if type(options.from) == "table" and options.from.map then
		from = place(options.from.map, options.from.x, options.from.y)
	end

	local plan = { steps = {}, quests = {}, problems = problems }
	local listed = {}
	for _, s in ipairs(order(steps, from, tick, problem)) do
		local step = { kind = s.kind, quest = s.quest, level = s.level, item = s.item, spots = {} }
		if s.at then
			local at = output(s.at)
			step.zone, step.map, step.x, step.y, step.inside, step.thing = at.zone, at.map, at.x, at.y, at.inside, at.thing
		end
		for i, sp in ipairs(s.spots) do
			step.spots[i] = output(sp)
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
