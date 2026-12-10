-- The walk graph, as `forever walk` (wow-forever-data) writes it from the
-- game's own terrain and collision: one graph a continent, cut into a file
-- a zone map. Waypoints stand on land about 67 yards apart, each in the
-- file of one zone map (the map whose area the ground is filed under),
-- joined by edges (walks between neighbours, and shortcuts of a few
-- waypoints' reach); edges to another zone's waypoints are in both zones'
-- files, so a search needs a zone's file only once it gets there. An edge
-- has its yards, those of them off road and those swum, and its way: the
-- walk it was measured on, so a route is drawn where it was costed.
--
-- A zone file has its ground too: which waypoint the land is walked from,
-- by cells of 8.3 yards. A place joins the graph there (G.Nearest): the
-- waypoint nearest on the map may be on another floor (a lift's top over
-- its foot) or past a wall.
--
-- Nothing here calls the game. A place is { continent, wx, wy }: the
-- continent's map ID and world yards (X north, Y west), as a zone file's
-- own box turns a spot on its map into (G.World). Long work takes a pause
-- function, called every so often, which may yield a coroutine.

local _, ns = ...

local G = {}
ns.Graph = G

G.LAYOUT = 6 -- the data layout this file reads (Data/Meta.lua's ns.meta.layout)
G.POINT_SCALE = 82.8 -- 0-100 in 8281 steps
local STEPS = 8280 -- a map's width or height in those steps
local VAR_END, VAR_BASE = 46, 45 -- a varint's digit below VAR_END ends it
local SWIM = 4.5 -- a swum yard counts this many times (walk.DefaultCosts, which the data was built with)
local OFF_ROAD = 3 -- and a yard off road this many, unless the caller says: a road is where the fewest creatures are
local NEAR = 4 -- a place joins the graph at its nearest waypoints
local PIECE_REACH = 150 -- and at the nearest of each other piece within these yards
local PAUSE_EVERY = 16 -- settled waypoints between two looks at the clock (some 25 microseconds each)
local KEY = 65536 -- a waypoint's key: its zone map's ID x KEY + its number there
local KEEP = 6 -- zones kept decoded after a job (G.Trim)
G.KEY, G.NEAR = KEY, NEAR
G.OFF_ROAD = OFF_ROAD

local byte, floor, sqrt, huge = string.byte, math.floor, math.sqrt, math.huge

-- The yards between two world positions.
local function straight(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return sqrt(dx * dx + dy * dy)
end
G.straight = straight

-- nil where the string ends before the number does.
local function num(s, at, width)
	local v = 0
	for i = at, at + width - 1 do
		local d = byte(s, i)
		if not d then
			return nil
		end
		d = d - 35
		if d > 56 then
			d = d - 1
		end
		v = v * 91 + d
	end
	return v
end
G.num = num

local function need(v, what)
	if v == nil then
		error("walk data ends inside " .. what, 0)
	end
	return v
end

local function spot(s, at)
	local x, y = need(num(s, at, 2), "a spot"), need(num(s, at + 2, 2), "a spot")
	return x / G.POINT_SCALE / 100, y / G.POINT_SCALE / 100
end

-- A varint at s[at] (wow-forever-data's walk.varint): its value and where
-- the next number starts. Each digit adds digit x scale; one below VAR_END
-- ends it.
local function varint(s, at)
	local v, scale = 0, 1
	while true do
		local d = byte(s, at)
		if not d then
			error("walk data ends inside a number", 0)
		end
		d = d - 35
		if d > 56 then
			d = d - 1
		end
		if d < 0 or d > 90 then
			error("not walk data", 0)
		end
		at = at + 1
		v = v + d * scale
		if d < VAR_END then
			return v, at
		end
		scale = scale * VAR_BASE
	end
end

-- A signed varint (zigzag: 0, 1, 2, 3, ... for 0, -1, 1, -2, ...).
local function signed(s, at)
	local v
	v, at = varint(s, at)
	if v % 2 == 1 then
		return -(v + 1) / 2, at
	end
	return v / 2, at
end

-- One digit at s[at].
local function digit(s, at)
	local d = byte(s, at)
	if not d then
		error("walk data ends inside an edge", 0)
	end
	d = d - 35
	if d > 56 then
		d = d - 1
	end
	return d
end

-- decode turns a zone's packed strings (wow-forever-data's walk.Zone.Pack)
-- into arrays: its waypoints' steps on its map (xi, yi) and world yards
-- (wx, wy); per waypoint its half-edges (first[p] .. first[p+1]-1) with the
-- other end; per edge its yards, those off road, what its swum yards cost
-- over a walked yard, and where its way is in the ways; the edges to other
-- zones' waypoints (cfirst[p] .. cfirst[p+1]-1: zone cz, waypoint cb there);
-- the pieces of the continent's graph its waypoints are of.
local function decode(raw, pause)
	pause = pause or function() end
	local points, edges, ways, cross = raw.points, raw.edges, raw.ways, raw.cross
	if type(points) ~= "string" or type(edges) ~= "string" or type(ways) ~= "string" or type(cross) ~= "string" then
		error("not walk data", 0)
	end
	local W, H, top, left = raw.w, raw.h, raw.top, raw.left
	if type(W) ~= "number" or type(H) ~= "number" or W <= 0 or H <= 0 then
		error("no map size in the walk data", 0)
	end
	if type(top) ~= "number" or type(left) ~= "number" or type(raw.continent) ~= "number" then
		error("no place in the world in the walk data", 0)
	end
	-- points as steps from the one before, in map steps
	local xi, yi, wx, wy = {}, {}, {}, {}
	local n, at, px, py = 0, 1, 0, 0
	local dx, dy
	while at <= #points do
		dx, at = signed(points, at)
		dy, at = signed(points, at)
		px, py = px + dx, py + dy
		n = n + 1
		xi[n], yi[n], wx[n], wy[n] = px, py, top - py / STEPS * H, left - px / STEPS * W
		if n % 500 == 0 then
			pause()
		end
	end
	if n >= KEY then
		error("more waypoints than a zone can have", 0)
	end
	-- the edges, each once from its lower end, yards over the straight
	-- line; edge e's way is the digits ways[wstart[e] .. wstart[e] +
	-- wlen[e] - 1], read when the edge is drawn (wayFrom)
	local ea, eb, eyd, eoff, ewet, wstart, wlen = {}, {}, {}, {}, {}, {}, {}
	local wat, m = 1, 0
	at = 1
	for a = 1, n do
		if a % 50 == 0 then
			pause()
		end
		local ne, d, over, len
		ne, at = varint(edges, at)
		local ax, ay = xi[a], yi[a]
		for _ = 1, ne do
			d, at = varint(edges, at)
			local b = a + d
			if b > n then
				error("an edge to a waypoint past the last", 0)
			end
			over, at = signed(edges, at)
			local sx, sy = (ax - xi[b]) * W / STEPS, (ay - yi[b]) * H / STEPS
			local yards = (floor(sqrt(sx * sx + sy * sy) * 10 + 0.5) + over) / 10
			local off, swim = digit(edges, at), digit(edges, at + 1)
			len, at = varint(edges, at + 2)
			m = m + 1
			ea[m], eb[m], eyd[m] = a, b, yards
			eoff[m], ewet[m] = yards * off / 90, yards * swim / 90 * (SWIM - 1)
			wstart[m], wlen[m] = wat, len
			wat = wat + len
		end
	end
	if at ~= #edges + 1 then
		error("walk data longer than its counts", 0)
	end
	-- the edges to other zones' waypoints, in the order of this zone's end
	local near = raw.near
	if type(near) ~= "table" then
		error("no zones named for the crossing edges", 0)
	end
	local ca, cz, cb, cyd, coff, cwet, cwstart, cwlen = {}, {}, {}, {}, {}, {}, {}, {}
	local nc, a = 0, 0
	at = 1
	while at <= #cross do
		local d, zone, b, tenths, len
		d, at = varint(cross, at)
		a = a + d
		zone, at = varint(cross, at)
		b, at = varint(cross, at)
		tenths, at = varint(cross, at)
		local off, swim = digit(cross, at), digit(cross, at + 1)
		len, at = varint(cross, at + 2)
		zone = near[zone + 1]
		if a + 1 > n or type(zone) ~= "number" or b + 1 >= KEY then
			error("a crossing edge from or to no waypoint", 0)
		end
		nc = nc + 1
		local yards = tenths / 10
		ca[nc], cz[nc], cb[nc], cyd[nc] = a + 1, zone, b + 1, yards
		coff[nc], cwet[nc] = yards * off / 90, yards * swim / 90 * (SWIM - 1)
		cwstart[nc], cwlen[nc] = wat, len
		wat = wat + len
		if nc % 200 == 0 then
			pause()
		end
	end
	if wat ~= #ways + 1 then
		error("walk data longer than its counts", 0)
	end
	local cfirst, k = {}, 1
	for p = 1, n + 1 do
		while k <= nc and ca[k] < p do
			k = k + 1
		end
		cfirst[p] = k
		if p % 2000 == 0 then
			pause()
		end
	end
	-- the pieces (waypoints joined by edges, over all zones) its waypoints
	-- are of: runs of waypoints, each run's piece and length
	local ps = raw.pieces
	if type(ps) ~= "string" then
		error("no pieces in the walk data", 0)
	end
	local pstart, pid, pat, start = {}, {}, 1, 1
	while pat <= #ps do
		local id, count
		id, pat = varint(ps, pat)
		count, pat = varint(ps, pat)
		if count == 0 then
			error("pieces out of order", 0)
		end
		pstart[#pstart + 1], pid[#pid + 1] = start, id
		start = start + count
	end
	if start ~= n + 1 then
		error("pieces for other waypoints than there are", 0)
	end
	-- per point, its half-edges: other end and the edge
	local count = {}
	for p = 1, n + 1 do
		count[p] = 0
	end
	pause()
	for e = 1, m do
		count[ea[e]] = count[ea[e]] + 1
		count[eb[e]] = count[eb[e]] + 1
		if e % 2000 == 0 then
			pause()
		end
	end
	local first, fill = { 1 }, {}
	for p = 1, n do
		first[p + 1] = first[p] + count[p]
		fill[p] = first[p]
		if p % 2000 == 0 then
			pause()
		end
	end
	local hto, hedge = {}, {}
	pause()
	for e = 1, m do
		if e % 1000 == 0 then
			pause()
		end
		local a2, b2 = ea[e], eb[e]
		hto[fill[a2]], hedge[fill[a2]] = b2, e
		fill[a2] = fill[a2] + 1
		hto[fill[b2]], hedge[fill[b2]] = a2, e
		fill[b2] = fill[b2] + 1
	end
	local farm = {}
	if type(raw.farm) == "table" then
		for name, s in pairs(raw.farm) do
			if type(s) == "string" and #s % 7 == 0 then
				local stops = {}
				for i = 1, #s / 7 do
					local at7 = 7 * (i - 1) + 1
					local sx, sy = spot(s, at7)
					stops[i] = { x = sx, y = sy, nodes = num(s, at7 + 4, 1), detour = num(s, at7 + 5, 2) }
					if i % 100 == 0 then
						pause()
					end
				end
				farm[name] = stops
				pause()
			end
		end
	end
	return {
		name = raw.name, continent = raw.continent, top = top, left = left, w = W, h = H,
		n = n, xi = xi, yi = yi, wx = wx, wy = wy, m = m,
		ea = ea, eb = eb, yards = eyd, off = eoff, wet = ewet, ways = ways, wstart = wstart, wlen = wlen,
		first = first, hto = hto, hedge = hedge, farm = farm, pstart = pstart, pid = pid,
		nc = nc, ca = ca, cz = cz, cb = cb, cyards = cyd, coff = coff, cwet = cwet, cwstart = cwstart, cwlen = cwlen, cfirst = cfirst,
	}
end
G.decode = decode

-- The zones decoded so far (some 3 MB each), and when each was last used:
-- a search keeps every zone it reaches; G.Trim drops all but the last few.
local zones, used, tick = {}, {}, 0

-- G.Zone gives the decoded part of a zone map, or nil and why not. Data it
-- cannot read is refused here, never raised later. Decoding a zone takes
-- some 25 ms: give a pause that yields (work in slices).
function G.Zone(mapID, pause)
	local z = zones[mapID]
	if z then
		tick = tick + 1
		used[mapID] = tick
		return z
	end
	local raw = ns.walk and ns.walk[mapID]
	if not raw then
		return nil, "no walk data for this map"
	end
	if not (ns.meta and ns.meta.layout == G.LAYOUT) then
		return nil, "the walk data is of another version than the addon"
	end
	if raw.made ~= ns.meta.made then
		return nil, "the walk data is of two runs: run `forever walk` again"
	end
	-- Decoding runs in a coroutine of its own: an error ends it as pcall
	-- would, and unlike pcall (Lua 5.1) it may be paused. It stops at each
	-- of its pause points; the caller's pause decides whether to yield.
	local co = coroutine.create(decode)
	local ok
	ok, z = coroutine.resume(co, raw, coroutine.yield)
	while ok and coroutine.status(co) ~= "dead" do
		if pause then
			pause()
		end
		ok, z = coroutine.resume(co)
	end
	if not ok then
		return nil, "unreadable walk data: " .. tostring(z)
	end
	z.id = mapID
	tick = tick + 1
	zones[mapID], used[mapID] = z, tick
	return z
end

-- Forget the decoded zones (they are decoded again on use).
function G.Forget()
	zones, used = {}, {}
end

-- G.Trim keeps the keep zones used last decoded and forgets the rest.
function G.Trim(keep)
	keep = keep or KEEP
	local ids = {}
	for id in pairs(zones) do
		ids[#ids + 1] = id
	end
	table.sort(ids, function(a, b) return used[a] > used[b] end)
	for i = keep + 1, #ids do
		zones[ids[i]], used[ids[i]] = nil, nil
	end
end

-- How many zones are decoded now.
function G.Decoded()
	local n = 0
	for _ in pairs(zones) do
		n = n + 1
	end
	return n
end

-- G.World turns a spot (0-1) on a zone map with walk data into a place:
-- its world X and Y and its continent. nil for a map without.
function G.World(mapID, x, y)
	local raw = ns.walk and ns.walk[mapID]
	if raw and type(raw.top) == "number" and type(raw.w) == "number" then
		return raw.top - y * raw.h, raw.left - x * raw.w, raw.continent
	end
end

-- G.OnMap turns a world position into a spot on a zone map with walk data
-- (below 0 or over 1 off the map). nil for a map without.
function G.OnMap(mapID, wx, wy)
	local raw = ns.walk and ns.walk[mapID]
	if raw and type(raw.top) == "number" and type(raw.w) == "number" and raw.w > 0 and raw.h > 0 then
		return (raw.left - wy) / raw.w, (raw.top - wx) / raw.h
	end
end

---------------------------------------------------------------------------
-- Pieces and nearest waypoints
---------------------------------------------------------------------------

-- The piece of the continent's graph waypoint p of zone z is in.
local function pieceOf(z, p)
	local pstart = z.pstart
	local lo, hi = 1, #pstart
	while lo < hi do
		local mid = floor((lo + hi + 1) / 2)
		if pstart[mid] <= p then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return z.pid[lo]
end
G.pieceOf = pieceOf

-- A number of a zone's ground at s[at] (a varint) and where the next
-- starts, or nil where the ground ends or is no walk data: the ground is
-- read when it is asked for, so nothing here raises.
local function groundNum(s, at)
	local v, scale = 0, 1
	while true do
		local d = byte(s, at)
		if not d then
			return nil
		end
		d = d - 35
		if d > 56 then
			d = d - 1
		end
		if d < 0 or d > 90 then
			return nil
		end
		at = at + 1
		v = v + d * scale
		if d < VAR_END then
			return v, at
		end
		scale = scale * VAR_BASE
	end
end

-- Where row `row` (from 0) of a zone's ground starts in its runs: the bytes
-- before it, three digits a row in `starts` (wow-forever-data's
-- walk.Packed.GroundAt). Nil for a row there is none of and for what is no
-- number.
local function groundStart(starts, row)
	local v = 0
	for i = row * 3 + 1, row * 3 + 3 do
		local d = byte(starts, i)
		if not d then
			return nil
		end
		d = d - 35
		if d > 56 then
			d = d - 1
		end
		if d < 0 or d > 90 then
			return nil
		end
		v = v * 91 + d
	end
	return v
end

-- groundIn adds to keys the waypoints cell col of a row of a zone's ground
-- (wow-forever-data's walk.Packed.Ground) is walked from, as base + their
-- numbers. The row is s from byte `at` to byte `stop`: runs from its west
-- end, each how many cells, then the waypoint they are walked from (0:
-- none); a run of no cells gives the run before it another waypoint (a
-- floor more).
local function groundIn(s, at, stop, col, base, keys)
	local c, take = 0, false
	while at <= stop do
		local n, v
		n, at = groundNum(s, at)
		if not n then
			return
		end
		v, at = groundNum(s, at)
		if not v then
			return
		end
		if n == 0 then
			if take and v > 0 then
				keys[#keys + 1] = base + v
			end
		elseif take or c > col then
			return -- past the cell
		else
			c = c + n
			if col < c then
				if v == 0 then
					return
				end
				keys[#keys + 1] = base + v
				take = true
			end
		end
	end
end

-- G.Ground gives the waypoints the ground at a place is walked from, as
-- keys in order: one where the place has one floor, one a floor where
-- floors lie over each other in its cell (the place has no height to tell
-- them by). None where the place has no land under it (water, a roof, a
-- spot off the land) and for data without ground. Nothing is decoded for
-- it: the row of the zone's ground is read as it stands. A zone's ground
-- is one string, not one a row: a string a row was some 14,000 strings
-- for the game's collector to walk every round (measured: a full
-- collection of the data 0.7 ms against 0.1, and a longer frame).
function G.Ground(continent, wx, wy)
	local keys = {}
	if not (ns.meta and ns.meta.layout == G.LAYOUT) then
		return keys
	end
	for id, raw in pairs(ns.walk or {}) do
		local g = raw.ground
		if raw.continent == continent and raw.made == ns.meta.made and type(g) == "table"
			and type(g.at) == "string" and type(g.runs) == "string"
			and type(g.top) == "number" and type(g.left) == "number" and type(g.w) == "number"
			and type(g.cell) == "number" and g.cell > 0 then
			local col, row = floor((g.left - wy) / g.cell), floor((g.top - wx) / g.cell)
			if col >= 0 and col < g.w and row >= 0 then
				local from, to = groundStart(g.at, row), groundStart(g.at, row + 1)
				if from and to then
					groundIn(g.runs, from + 1, to, col, id * KEY, keys)
				end
			end
		end
	end
	local out = {}
	table.sort(keys)
	for i = 1, #keys do
		if keys[i] ~= keys[i - 1] then
			out[#out + 1] = keys[i]
		end
	end
	return out
end

-- byGround joins a place to the waypoints its ground is walked from, then
-- to the nearest of the waypoints an edge joins those to, k in all: the
-- walk need not pass the ground's own waypoint when it leads the other
-- way. Keys and their yards, the ground's own first, each lot the nearest
-- first; none where the waypoints' zones are not read. It pauses at every
-- table it makes: making one may run a step of the collector, and a step
-- that frees dropped zones is long (measured: 21 MB freed in one, 1.5 ms).
local function byGround(seeds, wx, wy, k, pause)
	local best, dist, seen, more = {}, {}, {}, {}
	local function nearer(a, b)
		if a.d ~= b.d then
			return a.d < b.d
		end
		return a.key < b.key
	end
	-- a zone read here ends its decoding without a pause, and the next one
	-- starts without one: pause between them, or two zones' work is one
	-- stretch
	local function at(key)
		local zid = floor(key / KEY)
		local z = G.Zone(zid, pause)
		if pause then
			pause()
		end
		local p = key - zid * KEY
		if z and z.wx[p] then
			return z, p, zid
		end
	end
	local own = {}
	for _, key in ipairs(seeds) do
		local z, p = at(key)
		if z then
			own[#own + 1] = { key = key, d = straight(z.wx[p], z.wy[p], wx, wy), z = z, p = p }
			seen[key] = true
		end
	end
	table.sort(own, nearer)
	for i, o in ipairs(own) do
		best[i], dist[i] = o.key, o.d
		local z, p = o.z, o.p
		local base = z.id * KEY
		for h = z.first[p], z.first[p + 1] - 1 do
			local q = z.hto[h]
			if not seen[base + q] then
				seen[base + q] = true
				more[#more + 1] = { key = base + q, d = straight(z.wx[q], z.wy[q], wx, wy) }
				if pause then
					pause()
				end
			end
		end
		for c = z.cfirst[p], z.cfirst[p + 1] - 1 do
			local key = z.cz[c] * KEY + z.cb[c]
			if not seen[key] then
				seen[key] = true
				local oz, q = at(key)
				if oz then
					more[#more + 1] = { key = key, d = straight(oz.wx[q], oz.wy[q], wx, wy) }
				end
			end
		end
	end
	if pause then
		pause()
	end
	table.sort(more, nearer)
	for i = 1, #more do
		if #best >= k then
			break
		end
		best[#best + 1], dist[#dist + 1] = more[i].key, more[i].d
	end
	return best, dist
end

-- nearestOnMap gives the k waypoints nearest a place on the map, then the
-- nearest of each other piece within PIECE_REACH, as keys, and their yards.
-- A waypoint near in x and y may be on a cut-off hilltop over the place:
-- joining every piece near lets the search take the one that leads
-- somewhere. Only the zones whose waypoints may be that near are decoded
-- (a zone file gives the world box its waypoints stand in).
local function nearestOnMap(continent, wx, wy, k, pause)
	local cand = {}
	for id, raw in pairs(ns.walk or {}) do
		if raw.continent == continent and type(raw.x0) == "number" then
			local dx = wx < raw.x0 and raw.x0 - wx or (wx > raw.x1 and wx - raw.x1 or 0)
			local dy = wy < raw.y0 and raw.y0 - wy or (wy > raw.y1 and wy - raw.y1 or 0)
			cand[#cand + 1] = { id = id, d = sqrt(dx * dx + dy * dy) }
		end
	end
	table.sort(cand, function(a, b)
		if a.d ~= b.d then
			return a.d < b.d
		end
		return a.id < b.id
	end)
	local best, dist = {}, {}
	local pBest, pDist = {}, {}
	for _, c in ipairs(cand) do
		-- a zone whose box is further than what is wanted has nothing nearer
		if c.d > PIECE_REACH and #best >= k and c.d >= dist[#best] then
			break
		end
		local z = G.Zone(c.id, pause)
		if z then
			local base = c.id * KEY
			local zx, zy, pstart, pid = z.wx, z.wy, z.pstart, z.pid
			local run, nextAt = 1, pstart[2] or huge
			local piece = pid[1]
			for p = 1, z.n do
				if p == nextAt then
					run = run + 1
					piece, nextAt = pid[run], pstart[run + 1] or huge
				end
				local dx, dy = zx[p] - wx, zy[p] - wy
				local d = sqrt(dx * dx + dy * dy)
				if not pDist[piece] or d < pDist[piece] then
					pBest[piece], pDist[piece] = base + p, d
				end
				if #best < k or d < dist[#best] then
					local i = #best < k and #best + 1 or #best
					while i > 1 and dist[i - 1] > d do
						best[i], dist[i] = best[i - 1], dist[i - 1]
						i = i - 1
					end
					best[i], dist[i] = base + p, d
				end
			end
			if pause then
				pause()
			end
		end
	end
	local joined, ids = {}, {}
	for i = 1, #best do
		local zid = floor(best[i] / KEY)
		joined[pieceOf(zones[zid], best[i] - zid * KEY)] = true
	end
	for piece, d in pairs(pDist) do
		if not joined[piece] and d <= PIECE_REACH then
			ids[#ids + 1] = piece
		end
	end
	table.sort(ids)
	for _, piece in ipairs(ids) do
		best[#best + 1], dist[#dist + 1] = pBest[piece], pDist[piece]
	end
	return best, dist
end

-- G.Nearest joins a place to the graph: the waypoints its walk may start or
-- end at, as keys, and the yards to each in a straight line. They are the
-- waypoints its ground is walked from and their neighbours (G.Ground,
-- byGround): the floor the place is on, not the one over or under it. A
-- place with no land under it (in the water, as a boat's stop is; on a
-- roof; data without ground) joins the waypoints nearest on the map
-- (nearestOnMap).
function G.Nearest(continent, wx, wy, k, pause)
	local seeds = G.Ground(continent, wx, wy)
	if pause then
		pause()
	end
	if #seeds > 0 then
		local best, dist = byGround(seeds, wx, wy, k, pause)
		if #best > 0 then
			return best, dist
		end
	end
	return nearestOnMap(continent, wx, wy, k, pause)
end

-- A binary heap of (key, value), lowest key first.
local function heapPush(h, key, v)
	local i = h.n + 1
	h.n = i
	while i > 1 do
		local parent = floor(i / 2)
		if h.key[parent] <= key then
			break
		end
		h.key[i], h.val[i] = h.key[parent], h.val[parent]
		i = parent
	end
	h.key[i], h.val[i] = key, v
end

local function heapPop(h)
	local topKey, topVal = h.key[1], h.val[1]
	local lastKey, lastVal = h.key[h.n], h.val[h.n]
	h.key[h.n], h.val[h.n] = nil, nil
	h.n = h.n - 1
	local i, n = 1, h.n
	if n > 0 then
		while true do
			local c = 2 * i
			if c > n then
				break
			end
			if c < n and h.key[c + 1] < h.key[c] then
				c = c + 1
			end
			if h.key[c] >= lastKey then
				break
			end
			h.key[i], h.val[i] = h.key[c], h.val[c]
			i = c
		end
		h.key[i], h.val[i] = lastKey, lastVal
	end
	return topKey, topVal
end

local function newHeap()
	return { key = {}, val = {}, n = 0 }
end
G.heapPush, G.heapPop = heapPush, heapPop

---------------------------------------------------------------------------
-- The search
---------------------------------------------------------------------------

-- G.Search runs Dijkstra (or A* with o.heurAt) over the continents' graph
-- from o.starts { [key] = cost }. A waypoint's key is its zone map's ID x
-- KEY + its number; a zone is decoded when the search first settles one of
-- its waypoints. A key below 0 is a place of the caller's (a flight master,
-- a boat's stop): o.extra(key, cost, relax) gives its ways on, and
-- o.hop(key, cost, relax) a settled waypoint's ways to such places, each by
-- relax(to, cost there, what). An edge costs its yards (those off road
-- o.offRoad times, those swum SWIM times) times o.scale. o.heurAt(wx, wy,
-- continent) and o.heurKey(key) (for keys below 0) are lower bounds on the
-- cost left. The search stops when o.stop(key, cost, cost + bound) says so
-- for a key just settled. It returns the costs, the key each key was
-- reached from, and by what: an edge of its own zone (above 0), a crossing
-- edge of the zone it was reached from (below 0), or what relax was given.
--
-- A waypoint of a zone not decoded yet has no place to bound from: it waits
-- on a weaker bound (the bound of where it was reached from, less the way
-- there), and when its turn comes its zone is decoded and it waits again on
-- its own bound if that is more. So no waypoint is settled before its turn,
-- and no zone is decoded before the search gets there.
function G.Search(o)
	local offRoad, scale, pause = o.offRoad or OFF_ROAD, o.scale or 1, o.pause
	local heurAt, heurKey, stop, extra, hop = o.heurAt, o.heurKey, o.stop, o.extra, o.hop
	local dist, via, how, done = {}, {}, {}, {}
	local weak = {} -- waypoints waiting on a weaker bound than their own
	local own = {} -- a waypoint's own bound, worked out once
	local h = newHeap()
	local function bound(key)
		if key < 0 then
			return heurKey and heurKey(key) or 0
		end
		if not heurAt then
			return 0
		end
		local b = own[key]
		if not b then
			local zid = floor(key / KEY)
			local z = zones[zid]
			local p = key - zid * KEY
			if not (z and z.wx[p]) then
				weak[key] = true
				return 0
			end
			b = heurAt(z.wx[p], z.wy[p], z.continent)
			own[key] = b
		end
		return b
	end
	for key, c in pairs(o.starts) do
		if not dist[key] or c < dist[key] then
			dist[key] = c
			heapPush(h, c + bound(key), key)
		end
	end
	local from
	local function relax(to, v, what)
		if not done[to] and (not dist[to] or v < dist[to]) then
			dist[to], via[to], how[to] = v, from, what
			heapPush(h, v + bound(to), to)
		end
	end
	local steps = 0
	while h.n > 0 do
		local f, key = heapPop(h)
		local z, zid, p
		if key > 0 and not done[key] then
			zid = floor(key / KEY)
			p = key - zid * KEY
			z = G.Zone(zid, pause)
			if not (z and p <= z.n) then
				done[key] = true -- a waypoint the data does not have: leads nowhere
			elseif weak[key] then
				weak[key] = nil
				local turn = dist[key] + bound(key)
				if turn > f then
					heapPush(h, turn, key)
					key = nil -- not its turn yet
				end
			end
		end
		if key and not done[key] then
			done[key] = true
			local d = dist[key]
			if stop and stop(key, d, f) then
				break
			end
			from = key
			if key < 0 then
				if extra then
					extra(key, d, relax)
				end
			else
				local base = zid * KEY
				local first, hto, hedge = z.first, z.hto, z.hedge
				local yards, off, wet, zx, zy, continent = z.yards, z.off, z.wet, z.wx, z.wy, z.continent
				for i = first[p], first[p + 1] - 1 do
					local q, e = base + hto[i], hedge[i]
					if not done[q] then
						local v = d + (yards[e] + off[e] * (offRoad - 1) + wet[e]) * scale
						if not dist[q] or v < dist[q] then
							dist[q], via[q], how[q] = v, key, e
							local b = 0
							if heurAt then
								b = own[q]
								if not b then
									local t = hto[i]
									b = heurAt(zx[t], zy[t], continent)
									own[q] = b
								end
							end
							heapPush(h, v + b, q)
						end
					end
				end
				local cfirst = z.cfirst
				if cfirst[p] < cfirst[p + 1] then
					local left = heurAt and bound(key) or 0
					local cz, cb, cyards, coff, cwet = z.cz, z.cb, z.cyards, z.coff, z.cwet
					for i = cfirst[p], cfirst[p + 1] - 1 do
						local q = cz[i] * KEY + cb[i]
						if not done[q] then
							local c = (cyards[i] + coff[i] * (offRoad - 1) + cwet[i]) * scale
							local v = d + c
							if not dist[q] or v < dist[q] then
								dist[q], via[q], how[q] = v, key, -i
								local zq, t, b = zones[cz[i]], cb[i], 0
								if heurAt then
									if zq and zq.wx[t] then
										b = bound(q)
									else
										-- its zone is not decoded: its bound is at
										-- least this one's less the edge
										b = left - c
										b = b > 0 and b or 0
										weak[q] = true
									end
								end
								heapPush(h, v + b, q)
							end
						end
					end
				end
				if hop then
					hop(key, d, relax)
				end
			end
			steps = steps + 1
			if pause and steps % PAUSE_EVERY == 0 then
				pause()
			end
		end
	end
	return dist, via, how
end

---------------------------------------------------------------------------
-- Routes
---------------------------------------------------------------------------

-- A signed varint inside s[at .. stop - 1] and where the next starts; nil
-- where it does not end there.
local function stepIn(s, at, stop)
	local v, scale = 0, 1
	while at < stop do
		local d = byte(s, at)
		if not d then
			break
		end
		d = d - 35
		if d > 56 then
			d = d - 1
		end
		at = at + 1
		v = v + d * scale
		if d < VAR_END then
			if v % 2 == 1 then
				return -(v + 1) / 2, at
			end
			return v / 2, at
		end
		scale = scale * VAR_BASE
	end
	return nil, at
end

-- Reads a way's inner points (digits ways[at .. stop - 1], steps on zone
-- z's map from (qx, qy)) into out as world X, Y. A way that does not read
-- stops where it is, never an error.
local function readWay(z, at, stop, qx, qy, out)
	local ways, top, left, w, h = z.ways, z.top, z.left, z.w, z.h
	while at < stop do
		local dx, dy
		dx, at = stepIn(ways, at, stop)
		if not dx then
			break
		end
		dy, at = stepIn(ways, at, stop)
		if not dy then
			break
		end
		qx, qy = qx + dx, qy + dy
		out[#out + 1], out[#out + 2] = top - qy / STEPS * h, left - qx / STEPS * w
	end
end

-- G.Way appends to out the walk from waypoint key a to key b as world X, Y
-- pairs: the points after a, ending at b. what says how b was reached
-- (G.Search's third result): an edge of their zone, or a crossing edge of
-- a's zone (below 0). Both zones are decoded (the search reached them).
function G.Way(a, b, what, out)
	local za, zb = floor(a / KEY), floor(b / KEY)
	local z = zones[za] or G.Zone(za)
	local zt = zones[zb] or G.Zone(zb)
	if not (z and zt) then
		return
	end
	local pa, pb = a - za * KEY, b - zb * KEY
	if what > 0 then
		local lo = z.ea[what]
		local first = #out + 1
		readWay(z, z.wstart[what], z.wstart[what] + z.wlen[what], z.xi[lo], z.yi[lo], out)
		if lo ~= pa then -- walked from its higher end: the other way round
			local i, j = first, #out - 1
			while i < j do
				out[i], out[j] = out[j], out[i]
				out[i + 1], out[j + 1] = out[j + 1], out[i + 1]
				i, j = i + 2, j - 2
			end
		end
	else
		local i = -what
		readWay(z, z.cwstart[i], z.cwstart[i] + z.cwlen[i], z.xi[pa], z.yi[pa], out)
	end
	out[#out + 1], out[#out + 2] = zt.wx[pb], zt.wy[pb]
end

-- The piece of the continent's graph a waypoint key is in (its zone decoded).
function G.PieceOf(key)
	local zid = floor(key / KEY)
	local z = zones[zid] or G.Zone(zid)
	return z and pieceOf(z, key - zid * KEY)
end

-- The world position of a waypoint key (its zone decoded).
function G.At(key)
	local zid = floor(key / KEY)
	local z = zones[zid] or G.Zone(zid)
	if z then
		local p = key - zid * KEY
		return z.wx[p], z.wy[p], z.continent
	end
end


-- G.Find searches from place `from` to place `to`: each joined to the graph
-- at the waypoints of its ground (G.Nearest; the yards to them count as off
-- road). o is G.Search's, less starts and stop; without o.heurAt the bound
-- is the straight line (walking only: nothing joins two continents). It
-- gives { keys, how, cost }: the keys from the first waypoint to the last
-- and how each was reached, or nil when nothing joins the two.
function G.Find(from, to, o)
	local offRoad, scale = o.offRoad or OFF_ROAD, o.scale or 1
	local as, das = G.Nearest(from.continent, from.wx, from.wy, NEAR, o.pause)
	local bs, dbs = G.Nearest(to.continent, to.wx, to.wy, NEAR, o.pause)
	if #as == 0 or #bs == 0 then
		return nil
	end
	local starts, finish = {}, {}
	for i, key in ipairs(as) do
		starts[key] = das[i] * offRoad * scale
	end
	for i, key in ipairs(bs) do
		finish[key] = dbs[i] * offRoad * scale
	end
	if not o.heurAt then
		-- walking only: nothing joins two continents, or two pieces of one
		-- (looking would walk the whole piece to find that out)
		if from.continent ~= to.continent then
			return nil
		end
		local ends, joined = {}, false
		for key in pairs(finish) do
			ends[G.PieceOf(key)] = true
		end
		for key in pairs(starts) do
			joined = joined or ends[G.PieceOf(key)]
		end
		if not joined then
			return nil
		end
	end
	local tx, ty = to.wx, to.wy
	local best, bestAt = huge, nil
	local dist, via, how = G.Search({
		starts = starts, offRoad = offRoad, scale = scale, pause = o.pause, extra = o.extra, hop = o.hop, heurKey = o.heurKey,
		heurAt = o.heurAt or function(wx, wy)
			return straight(wx, wy, tx, ty) * scale
		end,
		stop = function(key, c, f)
			if f >= best then
				return true
			end
			if finish[key] and c + finish[key] < best then
				best, bestAt = c + finish[key], key
			end
		end,
	})
	if not bestAt then
		return nil
	end
	-- back from the end, then turned round: hows[i] is how keys[i + 1] was
	-- reached from keys[i]
	local back, backHow = { bestAt }, {}
	local k = bestAt
	while via[k] do
		backHow[#back] = how[k]
		k = via[k]
		back[#back + 1] = k
	end
	local keys, hows, n = {}, {}, #back
	for i = 1, n do
		keys[i] = back[n + 1 - i]
	end
	for i = 1, n - 1 do
		hows[i] = backHow[n - i]
	end
	return { keys = keys, how = hows, cost = best, dist = dist }
end

-- The yards of a line of world X, Y pairs.
local function lineYards(points)
	local yards = 0
	for i = 3, #points - 1, 2 do
		yards = yards + straight(points[i], points[i + 1], points[i - 2], points[i - 1])
	end
	return yards
end
G.lineYards = lineYards

-- G.Line draws found.keys[i .. j] (waypoints all) as world X, Y pairs: from
-- the place `from` (or nothing) by the waypoints' ways to the place `to` (or
-- nothing). It gives the points and the zone maps walked through in turn.
function G.Line(found, i, j, from, to, pause)
	local out, through = {}, {}
	if from then
		out[1], out[2] = from.wx, from.wy
	end
	local keys, how = found.keys, found.how
	out[#out + 1], out[#out + 2] = G.At(keys[i])
	for k = i, j do
		local zid = floor(keys[k] / KEY)
		if through[#through] ~= zid then
			through[#through + 1] = zid
		end
		if k < j then
			G.Way(keys[k], keys[k + 1], how[k], out)
		end
		if pause and k % PAUSE_EVERY == 0 then
			pause()
		end
	end
	if to then
		out[#out + 1], out[#out + 2] = to.wx, to.wy
	end
	return out, through
end

-- G.Walk finds the walk from one place to another on a continent:
-- { points = { wx, wy, ... } (world, to draw), yards, cost, zones (the zone
-- maps walked through) } or nil when nothing joins them. offRoad: how many
-- times a yard off road counts (OFF_ROAD when not given: 3 prefers roads
-- unless leaving them saves two thirds of the way).
function G.Walk(from, to, offRoad, pause)
	local found = G.Find(from, to, { offRoad = offRoad or OFF_ROAD, pause = pause })
	if not found then
		return nil
	end
	local points, through = G.Line(found, 1, #found.keys, from, to, pause)
	return { points = points, yards = lineYards(points), cost = found.cost, zones = through, keys = found.keys }
end

---------------------------------------------------------------------------
-- Farming loops (wow-forever-data's walk.Loops, in Lua): stops see their
-- nodes on the minimap; a stop is worth the nodes one can walk up to there
-- and costs the yards out to them and back. A lap's yield depends on the
-- respawn (seconds) and the share of spots holding a node (occupied).
---------------------------------------------------------------------------

-- G.Yield gives a lap's seconds and the nodes an hour.
function G.Yield(rule, yards, detours, nodes)
	local occ = rule.occupied
	if not occ or occ <= 0 then
		occ = 1
	end
	local up = nodes * occ
	local lap = (yards + detours * occ) / rule.speed + up * rule.gather
	if lap <= 0 then
		return 0, 0
	end
	return lap, up * math.min(1, lap / rule.respawn) / lap * 3600
end

-- The stops of the named herbs and ore on zone z, one list: each with its
-- spot on z's map (x, y) and its place in the world.
function G.FarmStops(z, names)
	local stops = {}
	for _, name in ipairs(names) do
		for _, s in ipairs(z.farm[name] or {}) do
			stops[#stops + 1] = {
				x = s.x, y = s.y, nodes = s.nodes, detour = s.detour, name = name,
				continent = z.continent, wx = z.top - s.y * z.h, wy = z.left - s.x * z.w,
			}
		end
	end
	return stops
end

-- Yards between every two stops within reach, over the graph (roads do not
-- matter when farming): d[a][b], nil where further than reach.
function G.StopDistances(stops, reach, pause)
	local joins = {}
	for i, s in ipairs(stops) do
		local ps, ds = G.Nearest(s.continent, s.wx, s.wy, NEAR, pause)
		joins[i] = { ps = ps, ds = ds }
		if pause then
			pause()
		end
	end
	local d = {}
	for i = 1, #stops do
		local starts = {}
		for k, p in ipairs(joins[i].ps) do
			starts[p] = joins[i].ds[k]
		end
		if pause then
			pause()
		end
		local dist = G.Search({ starts = starts, offRoad = 1, pause = pause, stop = function(_, c) return c > reach end })
		local row = {}
		for j = 1, #stops do
			if j == i then
				row[j] = 0
			else
				local best = huge
				for k, p in ipairs(joins[j].ps) do
					if dist[p] and dist[p] + joins[j].ds[k] < best then
						best = dist[p] + joins[j].ds[k]
					end
				end
				if best <= reach then
					row[j] = best
				end
			end
		end
		d[i] = row
	end
	return d
end

-- 2-opt over a small loop until no swap shortens it.
local function shorten(d, loop)
	local n = #loop
	local function D(a, b)
		return d[a][b] or huge
	end
	local better = true
	while better do
		better = false
		for i = 1, n - 2 do
			for j = i + 2, n do
				local a, b = loop[i], loop[i + 1]
				local c, e = loop[j], loop[j % n + 1]
				if c ~= a and D(a, c) + D(b, e) < D(a, b) + D(c, e) - 1e-7 then
					local x, y = i + 1, j
					while x < y do
						loop[x], loop[y] = loop[y], loop[x]
						x, y = x + 1, y - 1
					end
					better = true
				end
			end
		end
	end
end

local function loopYards(d, loop)
	if #loop < 2 then
		return 0
	end
	local yards = 0
	for i = 1, #loop do
		yards = yards + (d[loop[i]][loop[i % #loop + 1]] or huge)
	end
	return yards
end

local function grow(d, stops, rule, used, seed, pause)
	local loop, inLoop = { seed }, { [seed] = true }
	local yards, det, nodes = 0, stops[seed].detour, stops[seed].nodes
	local _, rate = G.Yield(rule, yards, det, nodes)
	local added = 0
	while true do
		local bx, bpos, badd, brate = nil, nil, nil, rate
		for x, dx in pairs(d[seed]) do
			if not used[x] and not inLoop[x] and stops[x].nodes > 0 and dx < rule.speed * rule.respawn then
				for i = 1, #loop do
					local a, b = loop[i], loop[i % #loop + 1]
					local da, db = d[a][x], d[x][b]
					if da and db then
						local add = da + db - (a == b and 0 or (d[a][b] or huge))
						local _, r = G.Yield(rule, yards + add, det + stops[x].detour, nodes + stops[x].nodes)
						if r > brate + 1e-7 then
							bx, bpos, badd, brate = x, i, add, r
						end
					end
				end
			end
		end
		if not bx then
			break
		end
		table.insert(loop, bpos + 1, bx)
		inLoop[bx] = true
		yards, det, nodes, rate = yards + badd, det + stops[bx].detour, nodes + stops[bx].nodes, brate
		added = added + 1
		if added % 4 == 0 and #loop >= 4 then
			shorten(d, loop)
			yards = loopYards(d, loop)
			_, rate = G.Yield(rule, yards, det, nodes)
		end
		if pause then
			pause()
		end
	end
	if #loop >= 4 then
		shorten(d, loop)
		yards = loopYards(d, loop)
	end
	local lap, perHour = G.Yield(rule, yards, det, nodes)
	return { stops = loop, yards = yards, detours = det, nodes = nodes, lap = lap, perHour = perHour }
end

-- G.Loops finds up to count loops, each over stops the ones before left:
-- grown from every stop, the one with the most nodes an hour kept.
function G.Loops(d, stops, rule, count, pause)
	local used, out = {}, {}
	for _ = 1, count do
		local best
		for seed = 1, #stops do
			if not used[seed] and stops[seed].nodes > 0 then
				local l = grow(d, stops, rule, used, seed, pause)
				if not best or l.perHour > best.perHour then
					best = l
				end
			end
		end
		if not best or best.perHour <= 0 then
			break
		end
		for _, s in ipairs(best.stops) do
			used[s] = true
		end
		out[#out + 1] = best
	end
	return out
end
