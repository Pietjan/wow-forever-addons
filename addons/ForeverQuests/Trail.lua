-- The way a quest's creature walks, drawn as an ant trail the way
-- ForeverGuide draws its route: small dots along the path, here in the
-- quest's colour over a thin dark edge. A creature that patrols has no one
-- place to dot (the Warsong Outrider rides the road to Azshara).
--
-- Unlike the guide's, this trail stands still. The guide's dots march the
-- way to walk; a patrol has no such direction: its path is known, not
-- which way the creature is going now.
--
-- A trail is drawn from segments { ax, ay, bx, by, color = {r, g, b} }, in
-- path order, as offsets from one point of an anchor frame. Only the part
-- of a segment inside the map (a rectangle) or the minimap (a circle) is
-- walked, so a path that runs far off costs nothing.

local _, ns = ...

local Trail = {}
ns.Trail = Trail

local UNDER = { 0.08, 0.06, 0.02, 0.7 } -- thin dark edge under each dot
-- Sizes in screen pixels; the dot texture fades over its outer fifth.
local CORE, EDGE_SIZE = 2.5, 4.5 -- dot size, and of its dark edge
local SPACING = 6 -- from dot to dot along the path
-- No more dots than this on one map: past it they stand further apart, so
-- a quest with many patrols cannot make a redraw slow.
Trail.MAX_DOTS = 400
local DOT = "Interface\\AddOns\\ForeverQuests\\trail" -- soft-edged white disc

---------------------------------------------------------------------------
-- Which part of a segment shows: fractions 0-1 along it, or nothing.
---------------------------------------------------------------------------

-- Inside the map canvas: x from 0 to width, y from -height to 0.
function Trail.Rect(ax, ay, bx, by, width, height)
	local from, to = 0, 1
	local dx, dy = bx - ax, by - ay
	-- Each side: p * t <= q.
	local p1, q1 = -dx, ax
	local p2, q2 = dx, width - ax
	local p3, q3 = dy, -ay
	local p4, q4 = -dy, ay + height
	for i = 1, 4 do
		local p, q
		if i == 1 then p, q = p1, q1 elseif i == 2 then p, q = p2, q2 elseif i == 3 then p, q = p3, q3 else p, q = p4, q4 end
		if p == 0 then
			if q < 0 then
				return nil
			end
		else
			local t = q / p
			if p < 0 then
				if t > to then
					return nil
				end
				if t > from then
					from = t
				end
			else
				if t < from then
					return nil
				end
				if t < to then
					to = t
				end
			end
		end
	end
	return from, to
end

-- Inside a circle around the anchor point.
function Trail.Circle(ax, ay, bx, by, radius)
	local dx, dy = bx - ax, by - ay
	local a = dx * dx + dy * dy
	if a == 0 then
		return nil
	end
	local b = 2 * (ax * dx + ay * dy)
	local c = ax * ax + ay * ay - radius * radius
	local disc = b * b - 4 * a * c
	if disc <= 0 then
		return nil
	end
	local root = math.sqrt(disc)
	local from, to = (-b - root) / (2 * a), (-b + root) / (2 * a)
	if to <= 0 or from >= 1 then
		return nil
	end
	return from > 0 and from or 0, to < 1 and to or 1
end

---------------------------------------------------------------------------
-- From paths to segments. A path is { points = { x1, y1, x2, y2, ... },
-- color, minX, maxX, minY, maxY } on a map, 0-1 (ns.PathsOn). Segments are
-- written into `out`, whose tables are used again on the next call; out.n
-- says how many count.
---------------------------------------------------------------------------

local function segment(out, ax, ay, bx, by, color)
	local n = out.n + 1
	local s = out[n]
	if not s then
		s = {}
		out[n] = s
	end
	s[1], s[2], s[3], s[4], s.color = ax, ay, bx, by, color
	out.n = n
end

-- On the world map's canvas: x right, y down from its top left.
function Trail.OnCanvas(paths, width, height, out)
	out.n = 0
	for _, path in ipairs(paths) do
		local points = path.points
		for i = 1, #points - 3, 2 do
			segment(out, points[i] * width, -points[i + 1] * height, points[i + 2] * width, -points[i + 3] * height, path.color)
		end
	end
	return out
end

-- On the minimap, in pixels from its centre, x right and y up: the player
-- at px, py on a map mapWidth by mapHeight yards, the minimap showing
-- `radius` yards on `half` pixels, turned by cos and sin of the player's
-- facing when it rotates (1, 0 when it does not). A path that comes
-- nowhere near is skipped whole.
function Trail.OnMinimap(paths, px, py, mapWidth, mapHeight, radius, half, cos, sin, out)
	out.n = 0
	local reachX, reachY = radius / mapWidth, radius / mapHeight
	local perYard = half / radius
	for _, path in ipairs(paths) do
		if path.maxX >= px - reachX and path.minX <= px + reachX and path.maxY >= py - reachY and path.minY <= py + reachY then
			local points = path.points
			local lastX, lastY
			for i = 1, #points - 1, 2 do
				local east, north = (points[i] - px) * mapWidth, (py - points[i + 1]) * mapHeight
				-- Facing is counter-clockwise from north; the rotating
				-- minimap keeps the facing direction pointing up.
				local x, y = (east * cos + north * sin) * perYard, (north * cos - east * sin) * perYard
				if lastX then
					segment(out, lastX, lastY, x, y, path.color)
				end
				lastX, lastY = x, y
			end
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Painter: two pools of dot textures on one frame (dark edges below, the
-- coloured dots on top), used again on every redraw. A texture is only told
-- what changed: most redraws move it and nothing else.
---------------------------------------------------------------------------

local function newPool(parent, layer)
	return { parent = parent, layer = layer, items = {}, used = 0, shown = 0 }
end

function Trail.New(parent)
	return { under = newPool(parent, "ARTWORK"), core = newPool(parent, "OVERLAY") }
end

local function put(pool, size, color, anchor, point, x, y)
	local used = pool.used + 1
	pool.used = used
	local dot = pool.items[used]
	if not dot then
		dot = pool.parent:CreateTexture(nil, pool.layer)
		dot:SetTexture(DOT)
		pool.items[used] = dot
	end
	if dot.size ~= size then
		dot.size = size
		dot:SetSize(size, size)
	end
	if dot.color ~= color then
		dot.color = color
		dot:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
	end
	dot:SetPoint("CENTER", anchor, point, x, y)
	if used > pool.shown then
		dot:Show()
	end
end

local function finish(pool)
	for i = pool.used + 1, pool.shown do
		pool.items[i]:Hide()
	end
	pool.shown, pool.used = pool.used, 0
end

-- Draws the trails along `segments` (out of OnCanvas or OnMinimap) as
-- offsets from `point` of `anchor`, in units of which one screen pixel is
-- `unit`. `clip` is Trail.Rect or Trail.Circle, a and b its width and
-- height or its radius. Dots are spaced along a whole path from its first
-- point, across its bends, so a dot keeps its place on the path whatever
-- part of the path shows. Returns how many dots it drew.
function Trail.Draw(painter, anchor, point, segments, unit, clip, a, b)
	local n = segments.n or #segments
	-- What shows of each segment, and of all together.
	local visible = 0
	for i = 1, n do
		local s = segments[i]
		local dx, dy = s[3] - s[1], s[4] - s[2]
		local length = math.sqrt(dx * dx + dy * dy)
		s.length = length
		s.from, s.to = nil, nil
		if length > 0 then
			local from, to = clip(s[1], s[2], s[3], s[4], a, b)
			if from then
				s.from, s.to = from, to
				visible = visible + (to - from) * length
			end
		end
	end
	local spacing = SPACING * unit
	if visible > Trail.MAX_DOTS * spacing then
		spacing = visible / Trail.MAX_DOTS
	end
	local under, core = painter.under, painter.core
	local edge, size = EDGE_SIZE * unit, CORE * unit
	local start = 0 -- distance along the trail where this segment begins
	local last
	for i = 1, n do
		local s = segments[i]
		-- A segment that does not start where the last one ended begins a
		-- new path.
		if last and (last[3] ~= s[1] or last[4] ~= s[2]) then
			start = 0
		end
		last = s
		local length = s.length
		if s.from then
			local ax, ay = s[1], s[2]
			local ux, uy = (s[3] - ax) / length, (s[4] - ay) / length
			local low, high = start + s.from * length, start + s.to * length
			-- The first dot at or past low: k * spacing >= low.
			local d = low + (-low) % spacing
			while d < high do
				local x, y = ax + ux * (d - start), ay + uy * (d - start)
				put(under, edge, UNDER, anchor, point, x, y)
				put(core, size, s.color, anchor, point, x, y)
				d = d + spacing
			end
		end
		start = start + length
	end
	local drawn = core.used
	finish(under)
	finish(core)
	return drawn
end
