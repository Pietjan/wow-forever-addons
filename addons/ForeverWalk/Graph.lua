-- A zone's walk graph, as `forever walk` (wow-forever-data) writes it from
-- the game's own terrain and collision: waypoints on land about 67 yards
-- apart, joined by edges (walks between neighbours, and shortcuts of a few
-- waypoints' reach), ordered by piece (parts no edge joins). An edge has
-- its yards, those of them off road and those swum, and its way: the walk
-- it was measured on, so a route is drawn where it was costed. Routes over
-- it cost about 2-3% more than the best walk (Arathi 300 walks, The
-- Barrens 150; 4-7% at the 90th percentile).
--
-- Nothing here calls the game: a map position is 0-1 on the zone's map
-- and yards come from the caller's map size. Long work takes a pause
-- function, called every so often, which may yield a coroutine.

local _, ns = ...

local G = {}
ns.Graph = G

G.LAYOUT = 4 -- the data layout this file reads (Data/Meta.lua's ns.meta.layout)
G.POINT_SCALE = 82.8 -- 0-100 in 8281 steps
local STEPS = 8280 -- a map's width or height in those steps
local VAR_END, VAR_BASE = 46, 45 -- a varint's digit below VAR_END ends it
local SWIM = 3 -- a swum yard counts this many times (walk.DefaultCosts, which the data was built with)
local NEAR = 4 -- a place joins the graph at its nearest waypoints
local PIECE_REACH = 150 -- and at the nearest of each other piece within these yards
local PAUSE_EVERY = 200

local byte, floor, sqrt, huge = string.byte, math.floor, math.sqrt, math.huge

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

-- decode turns a zone's packed strings (wow-forever-data's walk.Pack)
-- into arrays: points x, y (0-1); per point its half-edges (first[p] ..
-- first[p+1]-1) with the other end; per edge its yards, those off road,
-- what its swum yards cost over a walked yard, and where its way is in
-- the ways; the pieces.
local function decode(raw, pause)
	pause = pause or function() end
	local points, edges, ways = raw.points, raw.edges, raw.ways
	if type(points) ~= "string" or type(edges) ~= "string" or type(ways) ~= "string" then
		error("not walk data", 0)
	end
	local W, H = raw.w, raw.h
	if type(W) ~= "number" or type(H) ~= "number" or W <= 0 or H <= 0 then
		error("no map size in the walk data", 0)
	end
	-- points as steps from the one before, in map steps
	local xi, yi, x, y = {}, {}, {}, {}
	local n, at, px, py = 0, 1, 0, 0
	local dx, dy
	while at <= #points do
		dx, at = signed(points, at)
		dy, at = signed(points, at)
		px, py = px + dx, py + dy
		n = n + 1
		xi[n], yi[n], x[n], y[n] = px, py, px / STEPS, py / STEPS
		if n % 1000 == 0 then
			pause()
		end
	end
	-- the edges, each once from its lower end, yards over the straight
	-- line; edge e's way is the digits ways[wstart[e] .. wstart[e] +
	-- wlen[e] - 1], read when the edge is drawn (wayFrom)
	local ea, eb, eyd, eoff, ewet, wstart, wlen = {}, {}, {}, {}, {}, {}, {}
	local wat, m = 1, 0
	at = 1
	for a = 1, n do
		if a % 200 == 0 then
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
	if at ~= #edges + 1 or wat ~= #ways + 1 then
		error("walk data longer than its counts", 0)
	end
	-- the pieces (waypoints joined by edges) in turn: where each starts
	local ps = raw.pieces
	if type(ps) ~= "string" or #ps == 0 then
		error("no pieces in the walk data", 0)
	end
	local pieces, pat, start, d = {}, 1, 1, nil
	while pat <= #ps do
		d, pat = varint(ps, pat)
		start = start + d
		local k = #pieces + 1
		if start > n or (k == 1 and d ~= 0) or (k > 1 and d == 0) then
			error("pieces out of order", 0)
		end
		pieces[k] = start
	end
	-- per point, its half-edges: other end and the edge
	local count = {}
	for p = 1, n + 1 do
		count[p] = 0
	end
	for e = 1, m do
		count[ea[e]] = count[ea[e]] + 1
		count[eb[e]] = count[eb[e]] + 1
	end
	local first = { 1 }
	for p = 1, n do
		first[p + 1] = first[p] + count[p]
	end
	local fill = {}
	for p = 1, n do
		fill[p] = first[p]
	end
	local hto, hedge = {}, {}
	pause()
	for e = 1, m do
		if e % 2000 == 0 then
			pause()
		end
		local a, b = ea[e], eb[e]
		hto[fill[a]], hedge[fill[a]] = b, e
		fill[a] = fill[a] + 1
		hto[fill[b]], hedge[fill[b]] = a, e
		fill[b] = fill[b] + 1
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
				end
				farm[name] = stops
			end
		end
	end
	return {
		name = raw.name, n = n, x = x, y = y, xi = xi, yi = yi, m = m,
		ea = ea, eb = eb, yards = eyd, off = eoff, wet = ewet, ways = ways, wstart = wstart, wlen = wlen,
		first = first, hto = hto, hedge = hedge, farm = farm, pieces = pieces,
	}
end
G.decode = decode

-- Only the zone last asked for stays decoded (some 3 MB): another is
-- decoded again when asked for.
local cachedID, cached

-- G.Zone gives the decoded graph of a zone map, or nil and why not. Data
-- it cannot read is refused here, never raised later. Decoding a zone
-- takes some 25 ms: give a pause that yields (work in slices).
function G.Zone(mapID, pause)
	if cachedID == mapID then
		return cached
	end
	local raw = ns.walk and ns.walk[mapID]
	if not raw then
		return nil, "no walk data for this map"
	end
	if not (ns.meta and ns.meta.layout == G.LAYOUT) then
		return nil, "the walk data is of another version than the addon"
	end
	-- Decoding runs in a coroutine of its own: an error ends it as pcall
	-- would, and unlike pcall (Lua 5.1) it may be paused. It stops at each
	-- of its pause points; the caller's pause decides whether to yield.
	local co = coroutine.create(decode)
	local ok, z = coroutine.resume(co, raw, coroutine.yield)
	while ok and coroutine.status(co) ~= "dead" do
		if pause then
			pause()
		end
		ok, z = coroutine.resume(co)
	end
	if not ok then
		return nil, "unreadable walk data: " .. tostring(z)
	end
	cachedID, cached = mapID, z
	return z
end

-- Forget the decoded zone (it is decoded again on use).
function G.Forget()
	cachedID, cached = nil, nil
end

---------------------------------------------------------------------------
-- Costs and nearest waypoints
---------------------------------------------------------------------------

-- An edge's cost: its yards, those off road counted offRoad times, those
-- swum SWIM times.
local function cost(z, e, offRoad)
	return z.yards[e] + z.off[e] * (offRoad - 1) + z.wet[e]
end

-- The piece waypoint p is in.
local function pieceOf(z, p)
	local lo, hi = 1, #z.pieces
	while lo < hi do
		local mid = floor((lo + hi + 1) / 2)
		if z.pieces[mid] <= p then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo
end
G.pieceOf = pieceOf

-- The k waypoints nearest (x, y), then the nearest of each other piece
-- within PIECE_REACH, and their yards: map size w x h yards. A waypoint
-- near in x and y may be on a cut-off hilltop over the place: the data
-- orders the waypoints by piece, so the pieces are ranges (z.pieces).
local function nearest(z, x, y, w, h, k)
	local best, dist = {}, {}
	local pieces, piece, nextAt = z.pieces, 1, z.pieces[2] or huge
	local pBest, pDist = {}, {}
	for p = 1, z.n do
		if p == nextAt then
			piece = piece + 1
			nextAt = pieces[piece + 1] or huge
		end
		local dx, dy = (z.x[p] - x) * w, (z.y[p] - y) * h
		local d = sqrt(dx * dx + dy * dy)
		if not pDist[piece] or d < pDist[piece] then
			pBest[piece], pDist[piece] = p, d
		end
		if #best < k or d < dist[#best] then
			local i = #best < k and #best + 1 or #best
			while i > 1 and dist[i - 1] > d do
				best[i], dist[i] = best[i - 1], dist[i - 1]
				i = i - 1
			end
			best[i], dist[i] = p, d
		end
	end
	local joined = {}
	for i = 1, #best do
		joined[pieceOf(z, best[i])] = true
	end
	for q = 1, #pieces do
		if not joined[q] and pDist[q] and pDist[q] <= PIECE_REACH then
			best[#best + 1], dist[#dist + 1] = pBest[q], pDist[q]
		end
	end
	return best, dist
end
G.nearest = nearest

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

-- search runs Dijkstra (or A* with heur) over the graph from starts
-- { [point] = cost }, the edges ok allows; it stops when stop(point, cost)
-- says so for a point just settled. It returns the costs and the edge each
-- point was reached by.
local function search(z, starts, offRoad, heur, stop, ok, pause)
	local dist, via, done = {}, {}, {}
	local h = newHeap()
	for p, c in pairs(starts) do
		if not dist[p] or c < dist[p] then
			dist[p] = c
			heapPush(h, c + (heur and heur(p) or 0), p)
		end
	end
	local steps = 0
	while h.n > 0 do
		local _, p = heapPop(h)
		if not done[p] then
			done[p] = true
			if stop and stop(p, dist[p]) then
				break
			end
			local first, hto, hedge = z.first, z.hto, z.hedge
			for i = first[p], first[p + 1] - 1 do
				local q, e = hto[i], hedge[i]
				if not done[q] and (not ok or ok(e)) then
					local v = dist[p] + cost(z, e, offRoad)
					if not dist[q] or v < dist[q] then
						dist[q], via[q] = v, e
						heapPush(h, v + (heur and heur(q) or 0), q)
					end
				end
			end
			steps = steps + 1
			if pause and steps % PAUSE_EVERY == 0 then
				pause()
			end
		end
	end
	return dist, via
end
G.search = search

-- The points from a start to p, following via.
local function backtrack(z, via, p)
	local out = { p }
	while via[p] do
		local e = via[p]
		p = z.ea[e] == p and z.eb[e] or z.ea[e]
		table.insert(out, 1, p)
	end
	return out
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

-- The way of edge e from point a: its points after a, ending at the other
-- end. Its inner points are read from the data here, where they are drawn:
-- steps from the edge's lower end. A way that does not read stops where
-- it is, never an error.
local function wayFrom(z, e, a, out)
	local lo = z.ea[e]
	local b = lo == a and z.eb[e] or lo
	local ways, at, stop = z.ways, z.wstart[e], z.wstart[e] + z.wlen[e]
	local qx, qy = z.xi[lo], z.yi[lo]
	local first = #out + 1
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
		out[#out + 1], out[#out + 2] = qx / STEPS, qy / STEPS
	end
	if lo ~= a then -- walked from its higher end: the other way round
		local i, j = first, #out - 1
		while i < j do
			out[i], out[j] = out[j], out[i]
			out[i + 1], out[j + 1] = out[j + 1], out[i + 1]
			i, j = i + 2, j - 2
		end
	end
	out[#out + 1], out[#out + 2] = z.x[b], z.y[b]
end

-- G.Route finds the walk from (x0, y0) to (x1, y1) on zone z, a map w x h
-- yards: { points = { x, y, ... } (0-1, to draw), yards, cost } or nil
-- when nothing joins them. offRoad: how many times a yard off road
-- counts (2 prefers roads unless leaving them saves half the way).
function G.Route(z, x0, y0, x1, y1, w, h, offRoad, pause)
	offRoad = offRoad or 2
	local as, das = nearest(z, x0, y0, w, h, NEAR)
	local bs, dbs = nearest(z, x1, y1, w, h, NEAR)
	local starts, finish = {}, {}
	for i, p in ipairs(as) do
		starts[p] = das[i] * offRoad
	end
	for i, p in ipairs(bs) do
		finish[p] = dbs[i] * offRoad
	end
	local best, bestAt = huge, nil
	local function heur(p)
		local dx, dy = (z.x[p] - x1) * w, (z.y[p] - y1) * h
		return sqrt(dx * dx + dy * dy)
	end
	local dist, via = search(z, starts, offRoad, heur, function(p, c)
		if c + heur(p) >= best then
			return true
		end
		if finish[p] and c + finish[p] < best then
			best, bestAt = c + finish[p], p
		end
	end, nil, pause)
	if not bestAt then
		return nil
	end
	local pts = backtrack(z, via, bestAt)
	local out = { x0, y0, z.x[pts[1]], z.y[pts[1]] }
	for i = 2, #pts do
		local from, to = pts[i - 1], pts[i]
		local e = via[to]
		wayFrom(z, e, from, out)
	end
	out[#out + 1], out[#out + 2] = x1, y1
	local yards = 0
	for i = 3, #out - 1, 2 do
		local dx, dy = (out[i] - out[i - 2]) * w, (out[i + 1] - out[i - 1]) * h
		yards = yards + sqrt(dx * dx + dy * dy)
	end
	return { points = out, yards = yards, cost = best, waypoints = pts }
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

-- The stops of the named herbs and ore on zone z, one list.
function G.FarmStops(z, names)
	local stops = {}
	for _, name in ipairs(names) do
		for _, s in ipairs(z.farm[name] or {}) do
			stops[#stops + 1] = { x = s.x, y = s.y, nodes = s.nodes, detour = s.detour, name = name }
		end
	end
	return stops
end

-- Yards between every two stops within reach, over the graph (roads do not
-- matter when farming): d[a][b], nil where further than reach.
function G.StopDistances(z, stops, w, h, reach, pause)
	local joins = {}
	for i, s in ipairs(stops) do
		local ps, ds = nearest(z, s.x, s.y, w, h, NEAR)
		joins[i] = { ps = ps, ds = ds }
	end
	local d = {}
	for i = 1, #stops do
		local starts = {}
		for k, p in ipairs(joins[i].ps) do
			starts[p] = joins[i].ds[k]
		end
		local dist = search(z, starts, 1, nil, function(_, c) return c > reach end, nil, pause)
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
