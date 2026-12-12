-- ForeverData.Routes: the walking routes, as an addon calls them. Core.lua
-- hands this table out, and it is all another addon sees of them: the
-- graph, its search, the decoded zone maps and the flights' places stay in
-- ForeverData's own table (Walk.lua, Travel.lua), free to change.
--
--   local Routes = ForeverData and ForeverData.Routes
--   if Routes and Routes.RequireContract(1) then ... end
--
--   Routes.Map(map)                    a zone map that has routes: its name and its box in the world
--   Routes.Place(map, x, y, subzone)   a spot on a zone map, as a place to go from or to
--   Routes.Travel(from, to, options)   the way from one place to another
--   Routes.FlightYards(a, b)           the yards flown between two flight masters
--   Routes.DEFAULT_FLY_SPEED           a flight's yards a second, a guess until flights are timed
--   Routes.FarmKinds(map, pause)       the herbs and ore a zone map has farm stops for
--   Routes.Farm(map, names, options)   farming loops over those stops
--
-- A zone map is the game's uiMapID. Nothing here calls the game or keeps
-- anything of the player's: the caller says where they are, what they know
-- and how fast they are.
--
-- Reading a zone map's routes takes some 25 ms and a search many times
-- that. Where a call takes a `pause`, it calls it between slices of its
-- work: call from a coroutine, with a pause that yields when the frame's
-- time is up. Without one the work is done in one go. The zone maps a call
-- read are let go of when it returns, but the few used last.

local _, ns = ...

local G = ns.Graph
if not (type(G) == "table" and G.Travel) then
	return -- Walk.lua or Travel.lua did not load: no walking routes to hand out
end

local CONTRACT = 1 -- the calls above, what they take and what they give

local R = {}
ns.Routes = R

-- True when the walk data is there and of the layout the router reads, and
-- an addon written for contract n finds here what it calls. Otherwise (an
-- install cut short, data files of another version) it stands down.
function R.RequireContract(n)
	return n == CONTRACT and type(ns.walk) == "table" and type(ns.walkMeta) == "table" and ns.walkMeta.layout == G.LAYOUT
end

-- Routes.Map gives a zone map that has routes: { name, continent (the
-- continent's map ID), top (the world X of its top edge), left (the world
-- Y of its left edge), width, height (yards) }; nil for a map without.
-- That is its box as the routes were made on it: world yards (wx, wy) are
-- on the map at x = (left - wy) / width, y = (top - wx) / height. Shared
-- and cached: read it, do not change it.
local records = {}
function R.Map(map)
	local rec = records[map]
	if not rec then
		local raw = type(ns.walk) == "table" and ns.walk[map]
		if type(raw) == "table" and type(raw.top) == "number" and type(raw.left) == "number" and type(raw.w) == "number"
			and type(raw.h) == "number" and raw.w > 0 and raw.h > 0 then
			rec = {
				name = type(raw.name) == "string" and raw.name or nil, continent = raw.continent,
				top = raw.top, left = raw.left, width = raw.w, height = raw.h,
			}
			records[map] = rec
		end
	end
	return rec
end

-- Routes.Place gives a spot (x, y: 0-1) on a zone map as a place to go
-- from or to: { continent, wx, wy (world yards: X north, Y west), map,
-- subzone }; nil for a map without routes. subzone is the name the game
-- gives where the player stands (GetSubZoneText). It tells floors apart
-- where the game's map does not: on Undercity's map are the city and, at
-- the top of its lifts, the rooms over it. Leave it out for a spot that is
-- not where the player stands (a map pin).
--
-- A table { continent, wx, wy } is a place too, of no map: it is on
-- whichever ground is nearest.
function R.Place(map, x, y, subzone)
	if type(x) ~= "number" or type(y) ~= "number" or not R.Map(map) then
		return nil
	end
	local wx, wy, continent = G.World(map, x, y)
	if wx then
		return { continent = continent, wx = wx, wy = wy, map = map, subzone = subzone }
	end
end

-- A place as the search takes it: on its floor.
local function onFloor(place)
	return { continent = place.continent, wx = place.wx, wy = place.wy, map = G.MapOf(place.map, place.subzone) }
end

local function rides(trip)
	for _, step in ipairs(trip and trip.steps or {}) do
		if step.kind ~= "walk" then
			return true
		end
	end
	return false
end

local function all()
	return true
end

-- Routes.Travel gives the way from one place to another, or nil and why
-- there is none. options:
--   speed    the walking speed, yards a second
--   offRoad  how many times a yard off road counts (3 when not given: a
--            road is where the fewest creatures are, so the way keeps to
--            roads unless leaving them saves two thirds)
--   fly      { side = "Alliance" or "Horde", known = function(nodeID)
--            (true for a flight master the character has; all of the
--            side's when not given), speed (yards a second flown;
--            Routes.DEFAULT_FLY_SPEED when not given) }: flights, boats
--            and zeppelins are taken where they are quicker. Without it
--            the way is walked, lifts included.
--   pause    see above
-- The way is { steps, seconds, yards, walking }: seconds is all of it by
-- the clock, yards those walked. walking is the seconds it takes on foot
-- all the way, where that was looked at and a ride is quicker (nil
-- otherwise). A step takes its wait, if it has one, and then its seconds:
--   { kind = "walk", continent, points = { wx, wy, ... } (the line, to
--     draw), yards, seconds, zones = { the zone maps walked through, in
--     turn }, to = the name of the flight master, boat or lift walked to
--     (nil at the end) }
--   { kind = "fly", hops = { the flight masters' node IDs, from the first
--     }, to = the last one's name, yards, copper, wait (getting on and
--     off), seconds (in the air) }
--   { kind = "boat", name, wait, seconds }  a boat or a zeppelin
--   { kind = "lift", name, wait, seconds }
function R.Travel(from, to, o)
	local speed, pause = o.speed, o.pause
	-- each end's own map must read: without it the way would start or end
	-- on another map's nearest ground, however far
	for _, place in ipairs({ from, to }) do
		if place.map ~= nil then
			local z, why = G.Zone(place.map, pause)
			if not z then
				G.Trim()
				local rec = R.Map(place.map)
				return nil, string.format("%s: %s", rec and rec.name or tostring(place.map), why)
			end
		end
	end
	local a, b = onFloor(from), onFloor(to)
	local best
	if o.fly and G.HasFlights() then
		best = G.Travel(a, b, { speed = speed, offRoad = o.offRoad, pause = pause, fly = {
			side = o.fly.side == "Horde" and "H" or "A", known = o.fly.known or all, speed = o.fly.speed or G.DEFAULT_FLY_SPEED,
		} })
	end
	-- The search counts a walk's yards off road and swum for more, the
	-- clock does not: where walking could still be the quicker by the
	-- clock (its straight line is), walk it to see. Not otherwise: a walk
	-- across a continent is long to look for.
	local afoot
	if not rides(best) then
		afoot = best or G.Travel(a, b, { speed = speed, offRoad = o.offRoad, pause = pause })
		best = afoot
	elseif a.continent == b.continent and G.straight(a.wx, a.wy, b.wx, b.wy) / speed < best.seconds then
		afoot = G.Travel(a, b, { speed = speed, offRoad = o.offRoad, pause = pause })
		if afoot and afoot.seconds <= best.seconds then
			best = afoot
		end
	end
	G.Trim()
	if not best then
		return nil, "no way joins the two places"
	end
	return { steps = best.steps, seconds = best.seconds, yards = best.yards, walking = afoot and afoot ~= best and afoot.seconds or nil }
end

-- The yards flown from flight master a to flight master b (node IDs) over
-- the shortest chain of flight paths; nil when none joins them. The game
-- gives no flight speed: time a flight and divide.
R.FlightYards = G.FlownYards

-- What a flight's speed is taken for where the caller gives none.
R.DEFAULT_FLY_SPEED = G.DEFAULT_FLY_SPEED

-- Routes.FarmKinds gives the herbs and ore a zone map has farm stops for,
-- each with how many: { [name] = stops }. nil and why when the map's
-- routes do not read.
function R.FarmKinds(map, pause)
	local z, why = G.Zone(map, pause)
	local kinds
	if z then
		kinds = {}
		for name, stops in pairs(z.farm) do
			kinds[name] = #stops
		end
	end
	G.Trim()
	return kinds, why
end

-- Routes.Farm gives farming loops on a zone map over the stops of the
-- named herbs and ore (names as Routes.FarmKinds gives them): the best
-- first, each over stops the ones before it left. A stop is where one
-- stands to see nodes on the minimap. options:
--   respawn   seconds until a gathered node is back
--   occupied  the share of node spots holding a node, 0-1
--   speed     yards a second
--   gather    seconds a node takes
--   count     how many loops at most (1 when not given)
--   pause     see above
-- A loop is { stops = { { name, x, y (0-1 on the map), continent, wx, wy,
-- nodes (the node spots seen from it) }, ... } (in the order walked),
-- continent, points = { wx, wy, ... } (the lap's line, to draw), yards,
-- nodes, lap (seconds), perHour (nodes an hour) }. No loops when none is
-- worth walking; nil and why when the map's routes do not read.
function R.Farm(map, names, o)
	local pause = o.pause
	local z, why = G.Zone(map, pause)
	if not z then
		G.Trim()
		return nil, why
	end
	local rule = { respawn = o.respawn, occupied = o.occupied, speed = o.speed, gather = o.gather }
	local stops = G.FarmStops(z, names)
	local d = G.StopDistances(stops, rule.speed * rule.respawn, pause)
	local loops = {}
	for i, l in ipairs(G.Loops(d, stops, rule, o.count or 1, pause)) do
		local mine, points = {}, {}
		for k, at in ipairs(l.stops) do
			local s = stops[at]
			mine[k] = { name = s.name, x = s.x, y = s.y, continent = s.continent, wx = s.wx, wy = s.wy, nodes = s.nodes }
			if #l.stops > 1 then
				local walk = G.Walk(s, stops[l.stops[k % #l.stops + 1]], 1, pause)
				if walk then
					for j = 1, #walk.points do
						points[#points + 1] = walk.points[j]
					end
				end
			end
		end
		loops[i] = { stops = mine, continent = z.continent, points = points, yards = l.yards, nodes = l.nodes, lap = l.lap, perHour = l.perHour }
	end
	G.Trim()
	return loops
end
