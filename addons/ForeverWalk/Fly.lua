-- Flights, boats and zeppelins. Data/Flights.lua (from the client's flight
-- masters and paths, and CMaNGOS's transports sailing client paths) gives
-- each flight master's world position, the sides that fly from it and the
-- waypoint of the walk graph it is walked to from (a zone map's waypoint
-- and the yards between), each path's yards flown, and each boat's stops
-- with the seconds round its path.
--
-- G.Travel searches the walk graph with them in it: a flight master and a
-- stop are places beside their waypoints, a flight path and a ride are
-- edges between places. Everything is counted in seconds: a walk's cost
-- (yards, those off road and swum counted more: G.Search) at the walking
-- speed, a flight its yards at the flight speed plus a minute on the
-- ground (getting on, taking off, landing), a ride half a round's wait
-- plus the ride. One search then finds the walk to a flight master, the
-- flights and the walk on together, across continents too.
--
-- The game gives no flight speed: ForeverWalk times each flight (taking
-- off to landing: ns.WatchFlight) and keeps the yards a second it flew;
-- until then the speed is a guess (DEFAULT_FLY_SPEED, regular taxis at
-- ~430% of running speed by warcraft.wiki.gg's movement speed table).
-- Which flight masters a character knows is read whenever a flight
-- master's map opens; before that, all of its side's count as known.

local _, ns = ...

local G = ns.Graph
local sqrt, huge = math.sqrt, math.huge
local KEY = G.KEY

G.DEFAULT_FLY_SPEED = 30 -- yards a second (a guess until flights are timed)
local ON_GROUND = 60 -- seconds per flight taken, besides flying
G.ON_GROUND = ON_GROUND
local AIR = 500000 -- over a flight master, flying: key -(AIR + its ID)
local STOP_KEYS = 1000000 -- a stop's key: -(STOP_KEYS + its boat x 100 + its number)

local function straight(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return sqrt(dx * dx + dy * dy)
end

-- The places one can fly or sail from: [key] = { wx, wy, continent, at (its
-- waypoint's key), piece (of the graph, that waypoint's), yards (to it),
-- name, node (a flight master's ID) }, and the rides from each key: [key] =
-- { { to, seconds, what }, ... }. Flight masters of the side that the
-- character knows (key -ID), and every stop of the boats; only those whose
-- waypoint is in the data loaded. A flight is taken once however many paths
-- it flies on: from a flight master up over it (ON_GROUND), on from over
-- one flight master to over the next (a path's yards at the flight speed),
-- and down. Without fly (walking all the way) only the lifts: a lift is
-- part of a walk.
local function placesFor(fly)
	local side, known, flySpeed = fly and fly.side, fly and fly.known, fly and fly.speed
	local f = ns.flights
	local places, rides = {}, {}
	if not (f and ns.meta and f.made == ns.meta.made) then
		return places, rides
	end
	local function has(p)
		return type(p.zone) == "number" and type(p.point) == "number" and type(p.piece) == "number" and ns.walk and ns.walk[p.zone] ~= nil
	end
	local function ride(a, to, seconds, what)
		rides[a] = rides[a] or {}
		table.insert(rides[a], { to = to, seconds = seconds, what = what })
	end
	for id, n in pairs(fly and f.nodes or {}) do
		if n.sides:find(side, 1, true) and known(id) and has(n) then
			places[-id] = { wx = n.wx, wy = n.wy, continent = n.continent, at = n.zone * KEY + n.point, piece = n.piece, yards = n.yards or 0, name = n.name, node = id }
			ride(-id, -(AIR + id), ON_GROUND, { kind = "up" })
			ride(-(AIR + id), -id, 0, { kind = "down" })
		end
	end
	for _, p in ipairs(fly and f.paths or {}) do
		if places[-p[1]] and places[-p[2]] then
			ride(-(AIR + p[1]), -(AIR + p[2]), p[3] / flySpeed, { kind = "fly", path = p })
		end
	end
	for bi, boat in ipairs(f.boats or {}) do
		local whole = fly ~= nil or boat.lift == true
		for _, s in ipairs(boat.stops) do
			whole = whole and has(s)
		end
		if whole then
			for k, s in ipairs(boat.stops) do
				places[-(STOP_KEYS + bi * 100 + k)] = { wx = s.wx, wy = s.wy, continent = s.continent, at = s.zone * KEY + s.point, piece = s.piece, yards = s.yards or 0, name = boat.name }
			end
			for i, si in ipairs(boat.stops) do
				for j, sj in ipairs(boat.stops) do
					if i ~= j then
						local sailed = (sj.arrive - si.leave) % boat.cycle
						ride(-(STOP_KEYS + bi * 100 + i), -(STOP_KEYS + bi * 100 + j), boat.cycle / 2 + sailed,
							{ kind = "boat", name = boat.name, lift = boat.lift, wait = boat.cycle / 2, ride = sailed })
					end
				end
			end
		end
	end
	return places, rides
end

-- The pieces of the graph the pieces `ends` can be reached from: theirs,
-- and those with a place that rides lead from to a place in one of them.
local function piecesTo(places, rides, ends)
	local pieces, keys = {}, {}
	for piece in pairs(ends) do
		pieces[piece] = true
	end
	local more = true
	while more do
		more = false
		for key, p in pairs(places) do
			if pieces[p.piece] and not keys[key] then
				keys[key], more = true, true
			end
		end
		for a, list in pairs(rides) do
			if not keys[a] then
				for _, r in ipairs(list) do
					if keys[r.to] then
						keys[a], more = true, true
						if places[a] then
							pieces[places[a].piece] = true
						end
						break
					end
				end
			end
		end
	end
	return pieces
end

-- A lower bound on the seconds from each key (place, or over a flight
-- master) to the place `to`: over the rides, and walking straight at the
-- walking speed between any two places of a continent (a walk costs at
-- least its straight line). Keys `to` cannot be reached from have none.
local function boundsTo(places, rides, to, speed, pause)
	local keys = {}
	for key in pairs(places) do
		keys[#keys + 1] = key
	end
	local into = {} -- rides by where they end
	for a, list in pairs(rides) do
		for _, r in ipairs(list) do
			into[r.to] = into[r.to] or {}
			table.insert(into[r.to], { from = a, seconds = r.seconds })
		end
	end
	local lb, done = {}, {}
	local heap = { key = {}, val = {}, n = 0 }
	for _, key in ipairs(keys) do
		local p = places[key]
		if p.continent == to.continent then
			lb[key] = straight(p.wx, p.wy, to.wx, to.wy) / speed
			G.heapPush(heap, lb[key], key)
		end
	end
	while heap.n > 0 do
		local _, b = G.heapPop(heap)
		if not done[b] then
			done[b] = true
			if pause then
				pause()
			end
			local pb, d = places[b], lb[b]
			if pb then
				for _, a in ipairs(keys) do
					local pa = places[a]
					if not done[a] and pa.continent == pb.continent then
						local v = d + straight(pa.wx, pa.wy, pb.wx, pb.wy) / speed
						if not lb[a] or v < lb[a] then
							lb[a] = v
							G.heapPush(heap, v, a)
						end
					end
				end
			end
			for _, r in ipairs(into[b] or {}) do
				local v = d + r.seconds
				if not done[r.from] and (not lb[r.from] or v < lb[r.from]) then
					lb[r.from] = v
					G.heapPush(heap, v, r.from)
				end
			end
		end
	end
	return lb
end

-- G.Travel finds the quickest way from place `from` to place `to`, walking
-- (lifts are part of a walk) and, with o.fly = { side = "A" or "H", known =
-- function(nodeID), speed }, flying and sailing: o.speed is the walking speed (yards a second),
-- o.offRoad as G.Walk's. It gives { steps, seconds, yards (walked), cost }
-- with steps { kind = "walk", points (world X, Y, ...), continent, yards,
-- zones, to (the flight master's or boat's name, nil at the end) } | { kind
-- = "fly", hops = { node IDs }, yards, seconds (flying), copper, to (name) }
-- | { kind = "boat", name, lift (true for one), wait, seconds (the ride) }. seconds is the trip
-- by the clock: the yards walked at o.speed, a minute and the flying for
-- each flight, waits and rides; cost is what the search counted (a walk's
-- yards off road and swum count more). nil when nothing joins the two.
function G.Travel(from, to, o)
	local speed, offRoad = o.speed, o.offRoad or G.OFF_ROAD
	local fly = o.fly
	local places, rides = placesFor(fly)
	-- Nothing joins two pieces of the graph but a ride: when none leads from
	-- where the start is to where the end is, say so at once (looking would
	-- walk all the start's piece to find that out).
	local ends, joined = {}, false
	for _, key in ipairs((G.Nearest(to.continent, to.wx, to.wy, G.NEAR, o.pause, to.map))) do
		ends[G.PieceOf(key)] = true
	end
	local reach = piecesTo(places, rides, ends)
	for _, key in ipairs((G.Nearest(from.continent, from.wx, from.wy, G.NEAR, o.pause, from.map))) do
		joined = joined or reach[G.PieceOf(key)]
	end
	if not joined then
		return nil
	end
	local lb = boundsTo(places, rides, to, speed, o.pause)
	-- the places of each continent, the nearest to the end first: a bound
	-- stops looking once a place alone is further than what it has
	local byContinent, at = {}, {}
	for key, p in pairs(places) do
		if lb[key] then
			local list = byContinent[p.continent]
			if not list then
				list = {}
				byContinent[p.continent] = list
			end
			list[#list + 1] = { wx = p.wx, wy = p.wy, lb = lb[key] }
			at[p.at] = at[p.at] or {}
			table.insert(at[p.at], key)
		end
	end
	for _, list in pairs(byContinent) do
		table.sort(list, function(a, b) return a.lb < b.lb end)
	end
	local tx, ty, tc = to.wx, to.wy, to.continent
	local function heurAt(wx, wy, continent)
		local best = continent == tc and straight(wx, wy, tx, ty) / speed or huge
		local list = byContinent[continent]
		if list then
			for i = 1, #list do
				local p = list[i]
				if p.lb >= best then
					break
				end
				local v = p.lb + straight(wx, wy, p.wx, p.wy) / speed
				if v < best then
					best = v
				end
			end
		end
		return best
	end
	local found = G.Find(from, to, {
		offRoad = offRoad, scale = 1 / speed, pause = o.pause, heurAt = heurAt,
		heurKey = function(key) return lb[key] or huge end,
		hop = function(key, d, relax)
			local list = at[key]
			if list then
				for i = 1, #list do
					relax(list[i], d + places[list[i]].yards / speed, false)
				end
			end
		end,
		extra = function(key, d, relax)
			local p = places[key]
			if p then
				relax(p.at, d + p.yards / speed, false)
			end
			for _, r in ipairs(rides[key] or {}) do
				if lb[r.to] then
					relax(r.to, d + r.seconds, r.what)
				end
			end
		end,
	})
	if not found then
		return nil
	end
	-- the keys in turn: runs of waypoints are walks, between them the
	-- flights and rides from place to place
	local keys, how = found.keys, found.how
	local steps, walked, seconds = {}, 0, 0
	local i, n = 1, #keys
	local last -- the place the next walk starts at
	while i <= n do
		if keys[i] > 0 then
			local j = i
			while j < n and keys[j + 1] > 0 do
				j = j + 1
			end
			local nextPlace = j < n and places[keys[j + 1]] or nil
			local points, through = G.Line(found, i, j, last or (i == 1 and from or nil), nextPlace or (j == n and to or nil), o.pause)
			local yards = G.lineYards(points)
			steps[#steps + 1] = { kind = "walk", points = points, continent = (select(3, G.At(keys[i]))), yards = yards, zones = through,
				to = nextPlace and nextPlace.name or nil }
			walked, seconds = walked + yards, seconds + yards / speed
			last = nil
			i = j + 1
		else
			last = places[keys[i]] or last
			local what = i < n and keys[i + 1] < 0 and how[i] or nil
			local flight = steps[#steps]
			if not what then
				flight = nil
			elseif what.kind == "up" then
				steps[#steps + 1] = { kind = "fly", hops = { last.node }, yards = 0, copper = 0, seconds = 0, to = last.name }
				seconds = seconds + ON_GROUND
			elseif what.kind == "fly" and flight and flight.kind == "fly" then
				local p = what.path
				table.insert(flight.hops, p[2])
				flight.yards, flight.copper, flight.seconds = flight.yards + p[3], flight.copper + p[4], flight.seconds + p[3] / fly.speed
				seconds = seconds + p[3] / fly.speed
			elseif what.kind == "down" and flight and flight.kind == "fly" then
				flight.to = places[keys[i + 1]].name
			elseif what.kind == "boat" then
				steps[#steps + 1] = { kind = "boat", name = what.name, lift = what.lift, wait = what.wait, seconds = what.ride }
				seconds = seconds + what.wait + what.ride
			end
			i = i + 1
		end
	end
	return { steps = steps, seconds = seconds, yards = walked, cost = found.cost }
end

---------------------------------------------------------------------------
-- In the game: known flight masters and timed flights
---------------------------------------------------------------------------

local KEEP_FLIGHTS = 100
local WATCH = 0.25 -- seconds between two looks at a flight under way
local BOARD = 10 -- seconds a flight taken has to leave the ground
local taxiNodes -- the open flight master's map: its nodes
local flight -- the flight under way: { from, to, took, air }
local watcher, since -- the frame that looks at it, made at the first flight taken

-- ns.Known gives the known() for G.Travel.
function ns.Known()
	local char = ForeverWalkCharDB
	if not (char and char.taxiSeen) then
		return function() return true end
	end
	return function(id) return char.taxi[id] == true end
end

-- ns.FlySpeed is the median of the timed flights' speeds, or the guess.
-- The flights are ForeverWalkDB.flown, each { from, to, seconds, yards };
-- one that cannot be read is passed over.
function ns.FlySpeed()
	local list = {}
	local flown = ForeverWalkDB.flown
	for _, fl in ipairs(type(flown) == "table" and flown or {}) do
		if type(fl) == "table" and type(fl.seconds) == "number" and type(fl.yards) == "number" and fl.seconds > 0 and fl.yards > 0 then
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

-- watch has the flight under way looked at every WATCH seconds, by a frame
-- shown only while one is.
local function watch()
	if not watcher then
		watcher = CreateFrame("Frame")
		watcher:SetScript("OnUpdate", function(self, elapsed)
			since = since + elapsed
			if since < WATCH then
				return
			end
			since = 0
			if not ns.WatchFlight() then
				self:Hide()
			end
		end)
	end
	since = 0
	watcher:Show()
end

-- TookTaxi follows TakeTaxiNode(slot): the flight from the current node,
-- watched from now on.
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
		flight = { from = from, to = to, took = GetTime() }
		watch()
	end
end

-- ns.WatchFlight looks at the flight taken and tells whether to look
-- again. The flight is in the air from the first look that finds the
-- player on a taxi to the first that does not, by the game's own
-- UnitOnTaxi; that time and the yards flown are kept. A flight not in the
-- air BOARD seconds after it was taken was not taken (no money, in a
-- fight).
--
-- Until 2026-12-11 a flight ended at the first PLAYER_CONTROL_GAINED that
-- found the player off the taxi. The two flights so timed in the game
-- ended minutes late (612 s for the 3,180 yards from Undercity to the
-- Sepulcher, 2,880 s for 1,545 yards): slower than walking, so no flight
-- was ever chosen. Those are ForeverWalkDB.flights, dropped at load
-- (Core.lua).
function ns.WatchFlight()
	local fl = flight
	if not fl then
		return false
	end
	local now = GetTime()
	if UnitOnTaxi("player") then
		fl.air = fl.air or now
		return true
	end
	if not fl.air then
		if now - fl.took <= BOARD then
			return true
		end
		flight = nil
		return false
	end
	flight = nil
	local seconds, yards = now - fl.air, flownYards(fl.from, fl.to)
	if yards and yards > 0 and seconds > 0 then
		local db = ForeverWalkDB
		db.flown = type(db.flown) == "table" and db.flown or {}
		table.insert(db.flown, { from = fl.from, to = fl.to, seconds = seconds, yards = yards })
		while #db.flown > KEEP_FLIGHTS do
			table.remove(db.flown, 1)
		end
	end
	return false
end
