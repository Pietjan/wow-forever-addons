-- Flights, boats and zeppelins. Data/Flights.lua (from the client's flight
-- masters and paths, and CMaNGOS's transports sailing client paths) gives
-- each flight master's zone map, place and world position and the sides
-- that fly from it, each path's yards flown, and each boat's stops with
-- the seconds round its path. A trip may walk, fly (over several paths if
-- need be), take a boat, walk on, in any order.
--
-- G.TravelPlan weighs that against walking by estimate: straight yards x
-- DETOUR at the walking speed, flights at the flight speed plus a minute
-- on the ground per flight taken (getting to the flight master, taking
-- off, landing), boats half a round's wait plus the ride. The caller then
-- routes the walks for real.
--
-- The game gives no flight speed: ForeverWalk times each flight (taking
-- off to landing) and keeps the yards a second it flew; until then the
-- speed is a guess (DEFAULT_FLY_SPEED, regular taxis at ~430% of running
-- speed by warcraft.wiki.gg's movement speed table). Which flight masters
-- a character knows is read whenever a flight master's map opens; before
-- that, all of its side's count as known.

local _, ns = ...

local G = ns.Graph
local sqrt, huge = math.sqrt, math.huge

G.DEFAULT_FLY_SPEED = 30 -- yards a second (a guess until flights are timed)
local DETOUR = 1.3 -- walked yards per straight yard, by estimate
local ON_GROUND = 60 -- seconds per flight taken, besides flying
G.ON_GROUND = ON_GROUND

local function straight(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return sqrt(dx * dx + dy * dy)
end

-- G.TravelPlan: from and to are { wx, wy, continent } (world yards); side
-- "A" or "H"; known(nodeID) tells a flight master the character can fly
-- from and to; speeds in yards a second. Places: the start, the end,
-- flight masters (of your side, known) and boat and zeppelin stops; ways
-- between them: walking (straight x DETOUR, same continent), flights
-- (yards at flySpeed plus ON_GROUND) and boats (half a round's wait, then
-- the ride). It gives the quickest by estimate when it takes a flight or a
-- boat and beats walking: { steps = { { kind = "walk", from, to } |
-- { kind = "fly", hops = { node IDs }, yards, seconds, copper } | { kind =
-- "boat", name, from, to, wait, seconds } }, seconds } with from/to places
-- { zone, x, y, name? } (nil for the start and end); else nil. The second
-- result is walking all the way by estimate (nil across continents).
function G.TravelPlan(from, to, side, known, walkSpeed, flySpeed)
	local f = ns.flights
	local walkAll = from.continent == to.continent and straight(from.wx, from.wy, to.wx, to.wy) * DETOUR / walkSpeed or nil
	if not f then
		return nil, walkAll
	end
	-- places: [1] start, [2] end, then flight masters and stops
	local places = { { wx = from.wx, wy = from.wy, continent = from.continent }, { wx = to.wx, wy = to.wy, continent = to.continent } }
	local node = {}
	for id, n in pairs(f.nodes) do
		if n.sides:find(side, 1, true) and known(id) then
			places[#places + 1] = { wx = n.wx, wy = n.wy, continent = n.continent, zone = n.zone, x = n.x, y = n.y, name = n.name, node = id }
			node[id] = #places
		end
	end
	local out = {} -- per place: { to, seconds, step }
	for _, p in ipairs(f.paths) do
		local a, b = node[p[1]], node[p[2]]
		if a and b then
			out[a] = out[a] or {}
			table.insert(out[a], { b, p[3] / flySpeed + ON_GROUND, { kind = "fly", path = p } })
		end
	end
	for _, boat in ipairs(f.boats or {}) do
		local at = {}
		for k, s in ipairs(boat.stops) do
			places[#places + 1] = { wx = s.wx, wy = s.wy, continent = s.continent, zone = s.zone, x = s.x, y = s.y, name = boat.name }
			at[k] = #places
		end
		for i, si in ipairs(boat.stops) do
			for j, sj in ipairs(boat.stops) do
				if i ~= j then
					local ride = (sj.arrive - si.leave) % boat.cycle
					out[at[i]] = out[at[i]] or {}
					table.insert(out[at[i]], { at[j], boat.cycle / 2 + ride, { kind = "boat", name = boat.name, wait = boat.cycle / 2, ride = ride } })
				end
			end
		end
	end
	local dist, via, done = { [1] = 0 }, {}, {}
	local heap = { key = {}, val = {}, n = 0 }
	G.heapPush(heap, 0, 1)
	local function relax(a, b, secs, step)
		local v = dist[a] + secs
		if not dist[b] or v < dist[b] then
			dist[b], via[b] = v, { from = a, step = step }
			G.heapPush(heap, v, b)
		end
	end
	while heap.n > 0 do
		local _, a = G.heapPop(heap)
		if a == 2 then
			break
		end
		if not done[a] then
			done[a] = true
			local pa = places[a]
			for b, pb in ipairs(places) do
				if b ~= a and b ~= 1 and not done[b] and pb.continent == pa.continent then
					relax(a, b, straight(pa.wx, pa.wy, pb.wx, pb.wy) * DETOUR / walkSpeed, { kind = "walk" })
				end
			end
			for _, e in ipairs(out[a] or {}) do
				if not done[e[1]] then
					relax(a, e[1], e[2], e[3])
				end
			end
		end
	end
	if not dist[2] then
		return nil, walkAll
	end
	-- back from the end: the steps, walks merged, flights joined into one
	local chain = {}
	local b = 2
	while via[b] do
		table.insert(chain, 1, { from = via[b].from, to = b, step = via[b].step })
		b = via[b].from
	end
	local function placeOf(k)
		if k <= 2 then
			return nil
		end
		local p = places[k]
		return { zone = p.zone, x = p.x, y = p.y, name = p.name }
	end
	local steps, rides = {}, false
	for _, c in ipairs(chain) do
		local last = steps[#steps]
		local kind = c.step.kind
		if kind == "walk" and last and last.kind == "walk" then
			last.to, last.toK = placeOf(c.to), c.to
		elseif kind == "fly" and last and last.kind == "fly" and last.toK == c.from then
			local p = c.step.path
			table.insert(last.hops, p[2])
			last.yards, last.copper = last.yards + p[3], last.copper + p[4]
			last.seconds = last.seconds + p[3] / flySpeed
			last.to, last.toK = placeOf(c.to), c.to
		elseif kind == "fly" then
			local p = c.step.path
			rides = true
			steps[#steps + 1] = { kind = "fly", hops = { p[1], p[2] }, yards = p[3], copper = p[4], seconds = p[3] / flySpeed,
				from = placeOf(c.from), to = placeOf(c.to), toK = c.to }
		elseif kind == "boat" then
			rides = true
			steps[#steps + 1] = { kind = "boat", name = c.step.name, wait = c.step.wait, seconds = c.step.ride,
				from = placeOf(c.from), to = placeOf(c.to), toK = c.to }
		else
			steps[#steps + 1] = { kind = "walk", from = placeOf(c.from), to = placeOf(c.to), toK = c.to }
		end
	end
	if not rides or (walkAll and dist[2] >= walkAll) then
		return nil, walkAll
	end
	return { steps = steps, seconds = dist[2] }, walkAll
end

---------------------------------------------------------------------------
-- In the game: known flight masters and timed flights
---------------------------------------------------------------------------

local KEEP_FLIGHTS = 100
local taxiNodes -- the open flight master's map: its nodes
local flight -- the flight under way: { from, to, at }
local taken

-- ns.Known gives the known() for G.TravelPlan.
function ns.Known()
	local char = ForeverWalkCharDB
	if not (char and char.taxiSeen) then
		return function() return true end
	end
	return function(id) return char.taxi[id] == true end
end

-- ns.FlySpeed is the median of the timed flights' speeds, or the guess.
function ns.FlySpeed()
	local list = {}
	for _, fl in ipairs(ForeverWalkDB.flights or {}) do
		if fl.seconds > 0 and fl.yards > 0 then
			list[#list + 1] = fl.yards / fl.seconds
		end
	end
	if #list == 0 then
		return G.DEFAULT_FLY_SPEED, false
	end
	table.sort(list)
	return list[math.floor((#list + 1) / 2)], true, #list
end

-- The yards flown from node a to node b: the shortest chain of paths.
local function flownYards(a, b)
	local f = ns.flights
	if not f then
		return nil
	end
	local dist, done = { [a] = 0 }, {}
	local heap = { key = {}, val = {}, n = 0 }
	G.heapPush(heap, 0, a)
	while heap.n > 0 do
		local d, id = G.heapPop(heap)
		if id == b then
			return d
		end
		if not done[id] then
			done[id] = true
			for _, p in ipairs(f.paths) do
				if p[1] == id and (not dist[p[2]] or d + p[3] < dist[p[2]]) then
					dist[p[2]] = d + p[3]
					G.heapPush(heap, d + p[3], p[2])
				end
			end
		end
	end
end

function ns.TaxiOpened()
	local ok, mapID = pcall(GetTaxiMapID)
	local ok2, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, ok and mapID or 0)
	if not (ok2 and type(nodes) == "table") then
		return
	end
	taxiNodes = nodes
	local char = ForeverWalkCharDB
	char.taxi = type(char.taxi) == "table" and char.taxi or {}
	for _, n in ipairs(nodes) do
		if n.state == 0 or n.state == 1 then -- Current, Reachable
			char.taxi[n.nodeID] = true
		end
	end
	char.taxiSeen = true
end

-- TookTaxi follows TakeTaxiNode(slot): the flight from the current node.
function ns.TookTaxi(slot)
	local from, to
	for _, n in ipairs(taxiNodes or {}) do
		if n.state == 0 then
			from = n.nodeID
		end
		if n.slotIndex == slot then
			to = n.nodeID
		end
	end
	if from and to then
		flight = { from = from, to = to, at = GetTime() }
	end
end

-- ns.TaxiCheck is called on PLAYER_CONTROL_GAINED: a flight taken ends
-- when the player has control again off the taxi. Timed from taking the
-- flight (a second or so before taking off).
function ns.TaxiCheck()
	if not flight or UnitOnTaxi("player") then
		return
	end
	local seconds = GetTime() - flight.at
	flight, taken = nil, flight
	local yards = flownYards(taken.from, taken.to)
	if yards and seconds > 5 then
		local db = ForeverWalkDB
		db.flights = type(db.flights) == "table" and db.flights or {}
		table.insert(db.flights, { from = taken.from, to = taken.to, seconds = seconds, yards = yards })
		while #db.flights > KEEP_FLIGHTS do
			table.remove(db.flights, 1)
		end
	end
end
