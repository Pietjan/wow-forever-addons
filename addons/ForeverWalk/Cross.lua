-- Routes across zones. Neighbouring zones' maps overlap, and `forever walk`
-- (wow-forever-data) found where a waypoint of one stands on the other's
-- map and walked it to that map's nearest waypoint: a link (Data/Links.lua,
-- grouped per pair of zones into crossings, squares of 400 yards). A pair
-- counts only while both zones' data are what its links were found with
-- (their `made` marks).
--
-- A route first picks the zones to cross (G.Chain: from crossing to
-- crossing by straight yards on each zone's map), then sweeps along them:
-- a search over the first zone from the player reaches every link to the
-- next, whose waypoints start the next zone's search at those costs, and
-- so on to the target. One zone is decoded at a time; per zone only the
-- link each next waypoint came by and where its walk started are kept, to
-- go back from the target and route each zone's leg.
--
-- Nothing here calls the game: size(zone) gives a zone map's yards (w, h).

local _, ns = ...

local G = ns.Graph
local num, huge, sqrt = G.num, math.huge, math.sqrt

local CROSSING = 150 -- yards a zone change counts for, picking the zones

local function valid(p)
	local a, b = ns.walk and ns.walk[p.a], ns.walk and ns.walk[p.b]
	return a and b and a.made == p.madeA and b.made == p.madeB
end

-- The crossings of valid pairs, and per zone those touching it.
local function crossings()
	local list, byZone = {}, {}
	for _, p in ipairs(ns.links or {}) do
		if valid(p) then
			for _, c in ipairs(p.crossings) do
				local k = #list + 1
				list[k] = { pair = p, c = c }
				for _, zone in ipairs({ p.a, p.b }) do
					byZone[zone] = byZone[zone] or {}
					table.insert(byZone[zone], k)
				end
			end
		end
	end
	return list, byZone
end

-- G.Joined tells whether any valid links touch zone.
function G.Joined(zone)
	for _, p in ipairs(ns.links or {}) do
		if (p.a == zone or p.b == zone) and valid(p) then
			return true
		end
	end
	return false
end

-- G.Chain gives the zones a walk from (x0, y0) on zone `from` to (x1, y1)
-- on `to` crosses, in order (both ends included), or nil.
function G.Chain(from, x0, y0, to, x1, y1, size, pause)
	local list, byZone = crossings()
	local function pos(k, zone)
		local x = list[k]
		if zone == x.pair.a then
			return x.c.ax, x.c.ay
		end
		return x.c.bx, x.c.by
	end
	local function other(k, zone)
		local p = list[k].pair
		return zone == p.a and p.b or p.a
	end
	local function yards(zone, ax, ay, bx, by)
		local w, h = size(zone)
		if not (w and w > 0) then
			return huge
		end
		local dx, dy = (ax - bx) * w, (ay - by) * h
		return sqrt(dx * dx + dy * dy)
	end
	-- states: a crossing just crossed into a zone, keyed "k:zone"; "end"
	local dist, prev, done, at = {}, {}, {}, {}
	local heap = { key = {}, val = {}, n = 0 }
	local function push(key, cost, from)
		if dist[key] == nil or cost < dist[key] then
			dist[key], prev[key] = cost, from
			G.heapPush(heap, cost, key)
		end
	end
	for _, k in ipairs(byZone[from] or {}) do
		local zone = other(k, from)
		local key = k .. ":" .. zone
		at[key] = { k, zone }
		local cx, cy = pos(k, from)
		push(key, yards(from, x0, y0, cx, cy), nil)
	end
	local steps = 0
	while heap.n > 0 do
		local _, key = G.heapPop(heap)
		if key == "end" then
			break
		end
		if not done[key] then
			done[key] = true
			local k, zone = at[key][1], at[key][2]
			local cx, cy = pos(k, zone)
			if zone == to then
				push("end", dist[key] + yards(to, cx, cy, x1, y1), key)
			end
			for _, k2 in ipairs(byZone[zone] or {}) do
				if k2 ~= k then
					local z2 = other(k2, zone)
					local key2 = k2 .. ":" .. z2
					if not done[key2] then
						at[key2] = { k2, z2 }
						local x2, y2 = pos(k2, zone)
						push(key2, dist[key] + yards(zone, cx, cy, x2, y2) + CROSSING, key)
					end
				end
			end
			steps = steps + 1
			if pause and steps % 100 == 0 then
				pause()
			end
		end
	end
	if not dist["end"] then
		return nil
	end
	local chain = {}
	local key = prev["end"]
	while key do
		table.insert(chain, 1, at[key][2])
		key = prev[key]
	end
	table.insert(chain, 1, from)
	-- a zone crossed into and straight back out is no zone of the walk
	local out = {}
	for _, zone in ipairs(chain) do
		if out[#out] ~= zone then
			out[#out + 1] = zone
		end
	end
	return out
end

-- G.CutLoops gives a chain with every loop (a zone left and come back to)
-- cut out, or nil when it has none.
function G.CutLoops(chain)
	local out, at, cut = {}, {}, false
	for _, zone in ipairs(chain) do
		if at[zone] then
			for k = #out, at[zone] + 1, -1 do
				at[out[k]] = nil
				out[k] = nil
			end
			cut = true
		else
			out[#out + 1] = zone
			at[zone] = #out
		end
	end
	return cut and out or nil
end

-- The links from zone u to zone v: { u's waypoint, v's waypoint, cost }.
local function linksBetween(u, v)
	local out = {}
	for _, p in ipairs(ns.links or {}) do
		if valid(p) and ((p.a == u and p.b == v) or (p.a == v and p.b == u)) then
			for _, c in ipairs(p.crossings) do
				local s = c.links
				for at = 1, #s - 7, 8 do
					local a, b, cost = num(s, at, 3), num(s, at + 3, 3), num(s, at + 6, 2)
					if a and b and cost then
						if p.a == u then
							out[#out + 1] = { a, b, cost / 10 }
						else
							out[#out + 1] = { b, a, cost / 10 }
						end
					end
				end
			end
		end
	end
	return out
end

-- The first point of the walk that reached p.
local function origin(z, via, p)
	while via[p] do
		local e = via[p]
		p = z.ea[e] == p and z.eb[e] or z.ea[e]
	end
	return p
end

-- G.CrossRoute walks from (x0, y0) on zone `from` to (x1, y1) on `to`:
-- { legs = { { map, points, yards }, ... }, yards, zones } or nil and why.
-- The chain's loops are cut first (the zones picked by straight yards may
-- wander where maps overlap); if no walk follows the cut chain, the whole.
function G.CrossRoute(from, x0, y0, to, x1, y1, size, offRoad, pause)
	local chain = G.Chain(from, x0, y0, to, x1, y1, size, pause)
	if not chain then
		return nil, "no walk joins these zones"
	end
	local cut = G.CutLoops(chain)
	if cut then
		local r = G.Sweep(cut, x0, y0, x1, y1, size, offRoad, pause)
		if r then
			return r
		end
	end
	return G.Sweep(chain, x0, y0, x1, y1, size, offRoad, pause)
end

-- G.Sweep walks along the zones of chain (see the top of this file).
function G.Sweep(chain, x0, y0, x1, y1, size, offRoad, pause)
	offRoad = offRoad or 2
	local steps = {}
	local seeds
	local last = #chain
	local bestAt, best
	for k, zone in ipairs(chain) do
		local z, why = G.Zone(zone, pause)
		if not z then
			return nil, why
		end
		local w, h = size(zone)
		if k == 1 then
			local ps, ds = G.nearest(z, x0, y0, w, h, 4)
			seeds = {}
			for i, p in ipairs(ps) do
				seeds[p] = ds[i] * offRoad
			end
		end
		if k < last then
			local dist, via = G.search(z, seeds, offRoad, nil, nil, nil, pause)
			local nextSeeds, chosen, origins = {}, {}, {}
			for _, l in ipairs(linksBetween(zone, chain[k + 1])) do
				local d = dist[l[1]]
				if d then
					local v = d + l[3]
					if not nextSeeds[l[2]] or v < nextSeeds[l[2]] then
						nextSeeds[l[2]], chosen[l[2]] = v, l[1]
					end
				end
			end
			for _, p in pairs(chosen) do
				origins[p] = origins[p] or origin(z, via, p)
			end
			if next(nextSeeds) == nil then
				return nil, "no walk joins these zones"
			end
			steps[k] = { chosen = chosen, origins = origins }
			seeds = nextSeeds
		else
			local bs, dbs = G.nearest(z, x1, y1, w, h, 4)
			local finish = {}
			for i, p in ipairs(bs) do
				finish[p] = dbs[i] * offRoad
			end
			best = huge
			local function heur(p)
				local dx, dy = (z.x[p] - x1) * w, (z.y[p] - y1) * h
				return sqrt(dx * dx + dy * dy)
			end
			local _, via = G.search(z, seeds, offRoad, heur, function(p, c)
				if c + heur(p) >= best then
					return true
				end
				if finish[p] and c + finish[p] < best then
					best, bestAt = c + finish[p], p
				end
			end, nil, pause)
			if not bestAt then
				return nil, "no walk to there"
			end
			steps[k] = { entry = origin(z, via, bestAt) }
		end
	end
	-- back from the target: each zone's entry and exit waypoints
	local ends = {}
	local entry = steps[last].entry
	for k = last, 1, -1 do
		if k < last then
			local exit = steps[k].chosen[entry]
			ends[k] = { exit = exit, entry = k > 1 and steps[k].origins[exit] or nil }
			entry = ends[k].entry
		else
			ends[k] = { entry = entry }
		end
	end
	local legs, yards = {}, 0
	for k, zone in ipairs(chain) do
		local z = G.Zone(zone, pause)
		local w, h = size(zone)
		local fx, fy, tx, ty = x0, y0, x1, y1
		if k > 1 then
			fx, fy = z.x[ends[k].entry], z.y[ends[k].entry]
		end
		if k < last then
			tx, ty = z.x[ends[k].exit], z.y[ends[k].exit]
		end
		local r = G.Route(z, fx, fy, tx, ty, w, h, offRoad, pause)
		if not r then
			return nil, "no walk across " .. (z.name or zone)
		end
		legs[k] = { map = zone, points = r.points, yards = r.yards }
		yards = yards + r.yards
	end
	return { legs = legs, yards = yards, zones = chain, cost = best }
end
