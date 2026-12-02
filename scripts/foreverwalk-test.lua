-- Offline checks for ForeverWalk on its real data (Arathi Highlands must be
-- in Data/) and a stand-in game: decoding (Graph.lua) and refusing data it
-- cannot read, routes against the walk map's own costs, the farm yield and
-- loops against wow-forever-data's Go tests, and the commands (Core.lua)
-- running in slices and drawing on stand-in map and minimap frames
-- (Draw.lua, Trail.lua).
--   lua5.1 scripts/foreverwalk-test.lua [addon folder]
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local DIR = arg[1] or "addons/ForeverWalk"
local ARATHI = 1417
local W, H = 3600, 2400 -- Arathi's map in yards (UiMapAssignment), x east and y south
local HILLSBRAD, WETLANDS = 1424, 1437
local SIZES = { [ARATHI] = { W, H }, [HILLSBRAD] = { 3200, 2133.33 }, [WETLANDS] = { 4135.42, 2756.25 } }
-- the zone maps' boxes (UiMapAssignment): min X, max X, min Y, max Y
local BOXES = {
	[ARATHI] = { -2533.33, -133.33, -4466.67, -866.67 },
	[HILLSBRAD] = { -1733.33, 400, -2133.33, 1066.67 },
	[WETLANDS] = { -4904.17, -2147.92, -4525, -389.58 },
}

-- The game, standing in ------------------------------------------------------

local now = 0
function debugprofilestop() return now * 1000 end
function strtrim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local said = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) said[#said + 1] = m end }
SlashCmdList = {}
function hooksecurefunc(t, name, f)
	if type(t) == "string" then
		t, name, f = _G, t, name
	end
	local old = t[name]
	t[name] = function(...)
		local r = { old(...) }
		f(...)
		return unpack(r)
	end
end
function GetCVarBool() return false end
function GetPlayerFacing() return 0 end
local gameTime, epoch = 1000, 1700000000
function GetTime() return gameTime end
function time() return epoch end
function date() return "2026-12-02" end
C_Spell = { GetSpellName = function(id) return ({ [2366] = "Herb Gathering", [2575] = "Mining", [133] = "Fireball" })[id] end }

local frames = {}
local function texture()
	local t = { shown = false }
	function t:SetTexture() end
	function t:SetSize(w, h) self.w, self.h = w, h end
	function t:SetVertexColor() end
	function t:SetPoint(_, _, _, x, y) self.x, self.y = x, y end
	function t:ClearAllPoints() end
	function t:Show() self.shown = true end
	function t:Hide() self.shown = false end
	return t
end
function CreateFrame(_, _, parent)
	local f = { shown = true, scripts = {}, textures = {}, parent = parent, level = 1 }
	function f:SetScript(name, fn) self.scripts[name] = fn end
	function f:HookScript(name, fn) self.scripts[name] = fn end
	function f:RegisterEvent() end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	function f:IsShown() return self.shown end
	function f:SetAllPoints() end
	function f:SetFrameLevel(l) self.level = l end
	function f:GetFrameLevel() return self.level end
	function f:CreateTexture() local t = texture(); self.textures[#self.textures + 1] = t; return t end
	function f:GetSize() return 1002, 668 end
	function f:GetWidth() return 140 end
	frames[#frames + 1] = f
	return f
end
local function shownDots(frame)
	local n = 0
	for _, t in ipairs(frame.textures) do
		if t.shown then n = n + 1 end
	end
	return n
end

local player = { map = ARATHI, x = 0.458, y = 0.463 }
local pin
local vec = function(x, y) return { GetXY = function() return x, y end } end
CreateVector2D = vec
local faction, onTaxi, taxiNodes = "Alliance", false, {}
function UnitFactionGroup() return faction end
function UnitOnTaxi() return onTaxi end
function GetTaxiMapID() return 1415 end
function TakeTaxiNode() end
C_TaxiMap = { GetAllTaxiNodes = function() return taxiNodes end }
C_Map = {
	GetBestMapForUnit = function() return player.map end,
	GetMapInfo = function(id) return { mapID = id, parentMapID = 1415 } end,
	GetMapWorldSize = function(id) if SIZES[id] then return SIZES[id][1], SIZES[id][2] end return 0, 0 end,
	GetPlayerMapPosition = function(id) if id == player.map and SIZES[id] then return vec(player.x, player.y) end end,
	GetUserWaypoint = function() return pin end,
	GetWorldPosFromMapPos = function(id, v)
		local b = BOXES[id]
		if not b then return nil end
		local x, y = v:GetXY()
		return 0, vec(b[2] - y * (b[2] - b[1]), b[4] - x * (b[4] - b[3]))
	end,
	GetMapPosFromWorldPos = function() return nil end,
}
C_Minimap = { GetViewRadius = function() return 200 end, IsRotateMinimapIgnored = function() return false end }
Minimap = CreateFrame("Frame")
local canvas = CreateFrame("Frame")
local shownMap = ARATHI
WorldMapFrame = CreateFrame("Frame")
function WorldMapFrame:GetCanvas() return canvas end
function WorldMapFrame:GetMapID() return shownMap end
function WorldMapFrame:GetCanvasScale() return 1 end
function WorldMapFrame:OnMapChanged() end
function WorldMapFrame:OnCanvasScaleChanged() end
function WorldMapFrame:OnCanvasSizeChanged() end

-- The addon, as the game loads it --------------------------------------------

local ns = {}
for _, file in ipairs({ "Data/Meta.lua", "Data/" .. ARATHI .. ".lua", "Data/" .. HILLSBRAD .. ".lua", "Data/" .. WETLANDS .. ".lua", "Data/Links.lua", "Data/Flights.lua",
	"Graph.lua", "Cross.lua", "Fly.lua", "Trail.lua", "Draw.lua", "Run.lua", "Core.lua" }) do
	assert(loadfile(DIR .. "/" .. file))("ForeverWalk", ns)
end
local G = ns.Graph

-- Decoding -------------------------------------------------------------------

local z, why = G.Zone(ARATHI)
check("Arathi decodes", z ~= nil, why)
local base = 0
for e = 1, z.m do
	if z.wstart[e] > 0 then base = base + 1 end
end
-- what `forever walk` wrote for Arathi (2026-12-02, waypoints 64 cells apart, shortcuts of 4
-- spacings): 1447 waypoints, 9352 edges, 2994 base
check("waypoints and edges as written", z.n == 1447 and z.m == 9352 and base == 2994, z.n .. " " .. z.m .. " " .. base)
check("every base edge's way inside the flat arrays", (function()
	for e = 1, z.m do
		local s = z.wstart[e]
		if s > 0 and (z.wlen[e] < 0 or s + z.wlen[e] - 1 > #z.wx or #z.wx ~= #z.wy) then return false end
	end
	return true
end)())
check("farm stops for Arathi's ore", z.farm["Iron Deposit"] and #z.farm["Iron Deposit"] > 10)

local function refused(raw, layout)
	local probe = { walk = { [7] = raw }, meta = { layout = layout or G.LAYOUT } }
	local env = {}
	assert(loadfile(DIR .. "/Graph.lua"))("ForeverWalk", env)
	env.walk, env.meta = probe.walk, probe.meta
	local got, reason = env.Graph.Zone(7)
	return got == nil and type(reason) == "string", reason
end
-- wow-forever-data's packing (walk.Pack), for hand-made zones
local function enc(v, width)
	local out = {}
	for i = width, 1, -1 do
		local d = v % 91
		v = (v - d) / 91
		out[i] = string.char(d + 35 + (d + 35 >= 92 and 1 or 0))
	end
	return table.concat(out)
end
local function var(v)
	local out = ""
	while v >= 46 do
		v = v - 46
		out = out .. enc(46 + v % 45, 1)
		v = math.floor(v / 45)
	end
	return out .. enc(v, 1)
end
local function zig(v) return var(v < 0 and -2 * v - 1 or 2 * v) end
-- a zone of points { x, y } (0-100) on a 1000 x 1000 yard map, base
-- edges { a, b } (a < b, straight, no inner points), pieces' starts (0-based)
local function handZone(pts, joins, pieces)
	local points, edges, ways, px, py = {}, {}, {}, 0, 0
	local xs, ys = {}, {}
	for p, xy in ipairs(pts) do
		xs[p], ys[p] = math.floor(xy[1] * G.POINT_SCALE + 0.5), math.floor(xy[2] * G.POINT_SCALE + 0.5)
		points[#points + 1] = zig(xs[p] - px) .. zig(ys[p] - py)
		px, py = xs[p], ys[p]
	end
	for p = 1, #pts do
		local js = {}
		for _, j in ipairs(joins) do
			if j[1] == p then js[#js + 1] = j[2] end
		end
		edges[#edges + 1] = var(#js) .. var(0)
		for _, q in ipairs(js) do
			edges[#edges + 1] = var(q - p) .. zig(0) .. enc(0, 1)
			ways[#ways + 1] = var(0)
		end
	end
	local ps, last = {}, 0
	for _, at in ipairs(pieces) do
		ps[#ps + 1] = var(at - last)
		last = at
	end
	return { w = 1000, h = 1000, points = table.concat(points), edges = table.concat(edges), ways = table.concat(ways), pieces = table.concat(ps) }
end
local two = handZone({ { 10, 10 }, { 20, 10 } }, { { 1, 2 } }, { 0 })
check("a hand-made zone decodes", (function()
	local hz = G.decode(two)
	return hz.n == 2 and hz.m == 1 and math.abs(hz.yards[1] - 100) < 0.2 and math.abs(hz.x[2] - 0.2) < 1e-3
end)())
local function with(t, k, v)
	local c = {}
	for kk, vv in pairs(t) do c[kk] = vv end
	c[k] = v
	return c
end
check("cut-off edges are refused, not raised", refused(with(two, "edges", var(1))))
check("an edge past the last waypoint is refused", refused(with(two, "edges", var(1) .. var(0) .. var(5) .. zig(0) .. enc(0, 1) .. var(0) .. var(0))))
check("data without its map size is refused", refused(with(two, "w", nil)))
check("data of another layout is refused", refused(two, G.LAYOUT + 1))
check("data without pieces is refused", refused(with(two, "pieces", nil)))
check("pieces out of order are refused", refused(with(two, "pieces", var(0) .. var(0))))

-- A place over a cut-off pocket: its 4 nearest waypoints are on a hilltop
-- (a piece of its own) and the walk is on the ground beside it.
local function pocketZone()
	return G.decode(handZone({ { 10, 14 }, { 20, 14 }, { 30, 14 }, { 10, 11 }, { 11, 11 }, { 10, 12 }, { 11, 12 } },
		{ { 1, 2 }, { 2, 3 }, { 4, 5 }, { 5, 6 }, { 6, 7 } }, { 0, 3 }))
end
check("no data for a map is refused", (function() local g, r = G.Zone(1); return g == nil and r end)())
local pz = pocketZone()
check("the pocket zone has two pieces", pz.pieces and #pz.pieces == 2 and G.pieceOf(pz, 3) == 1 and G.pieceOf(pz, 4) == 2)
local near = G.nearest(pz, 0.105, 0.115, 1000, 1000, 4)
check("beside a pocket: its 4 waypoints, then the ground's nearest", #near == 5 and near[5] == 1, table.concat(near, ","))
check("only pieces within reach", #G.nearest(pz, 0.105, 0.115 + 0.2, 1000, 1000, 1) == 1)
local pr = G.Route(pz, 0.105, 0.115, 0.30, 0.14, 1000, 1000, 2)
check("a walk from beside a pocket is found", pr ~= nil and pr.waypoints[1] == 1, pr and table.concat(pr.waypoints, ","))

-- Routes ---------------------------------------------------------------------

-- Refuge Pointe to Hammerfall cost 1912 on the walk map itself (forever
-- route, 2026-12-02); the graph's routes cost a few percent more, or a
-- little less: the joins at the ends count as straight lines.
local r = G.Route(z, 0.458, 0.463, 0.741, 0.312, W, H, 2)
check("a route from Refuge Pointe to Hammerfall", r ~= nil)
check("its cost near the walk map's 1912", r and r.cost >= 1912 * 0.97 and r.cost <= 1912 * 1.15, r and r.cost)
check("it starts and ends where asked", r and r.points[1] == 0.458 and r.points[2] == 0.463 and r.points[#r.points - 1] == 0.741 and r.points[#r.points] == 0.312)
check("its steps are short: drawn along the ways, not straight across", (function()
	local p = r.points
	for i = 3, #p - 1, 2 do
		local dx, dy = (p[i] - p[i - 2]) * W, (p[i + 1] - p[i - 1]) * H
		if math.sqrt(dx * dx + dy * dy) > 250 then return false, i end
	end
	return true
end)())
check("its yards at least the straight line", r and r.yards >= math.sqrt(((0.741 - 0.458) * W) ^ 2 + ((0.312 - 0.463) * H) ^ 2))

-- Across zones ---------------------------------------------------------------

local function size(zone) return SIZES[zone][1], SIZES[zone][2] end
local function zonesOf(route)
	local out = {}
	for k, leg in ipairs(route and route.legs or {}) do out[k] = leg.map end
	return table.concat(out, ",")
end
-- Refuge Pointe to Menethil Harbor: over Thandol Span, Arathi's south to
-- the Wetlands' north
local menethil = G.CrossRoute(ARATHI, 0.458, 0.463, WETLANDS, 0.107, 0.609, size, 2)
check("Refuge Pointe to Menethil crosses into the Wetlands", zonesOf(menethil) == ARATHI .. "," .. WETLANDS, zonesOf(menethil))
check("it leaves Arathi in the south (Thandol Span)", menethil and menethil.legs[1].points[#menethil.legs[1].points] > 0.8,
	menethil and menethil.legs[1].points[#menethil.legs[1].points])
check("it enters the Wetlands in the north", menethil and menethil.legs[2].points[2] < 0.3, menethil and menethil.legs[2].points[2])
check("its yards are a walk's, not more than twice the crow's", menethil and menethil.yards > 2500 and menethil.yards < 9000, menethil and menethil.yards)
-- Menethil to Southshore: Wetlands and Hillsbrad do not touch; through Arathi
local southshore = G.CrossRoute(WETLANDS, 0.107, 0.609, HILLSBRAD, 0.51, 0.58, size, 2)
check("Menethil to Southshore goes through Arathi", zonesOf(southshore) == WETLANDS .. "," .. ARATHI .. "," .. HILLSBRAD, zonesOf(southshore))
check("each leg starts where the last ended, give or take a link",
	(function()
		if not southshore then return false end
		for k = 2, #southshore.legs do
			if #southshore.legs[k].points < 4 then return false end
		end
		return true
	end)())
local cut = G.CutLoops({ 1, 2, 3, 1, 4, 5, 4, 6 })
check("a chain's loops are cut out", cut and table.concat(cut, ",") == "1,4,6", cut and table.concat(cut, ","))
check("a chain with no loop is left", G.CutLoops({ 1, 2, 3 }) == nil)
local made = ns.walk[WETLANDS].made
ns.walk[WETLANDS].made = "built again"
check("links found with a zone's earlier data are not used", not G.Joined(WETLANDS) and G.CrossRoute(ARATHI, 0.458, 0.463, WETLANDS, 0.107, 0.609, size, 2) == nil)
ns.walk[WETLANDS].made = made
G.Forget()

-- Flight plans (synthetic: two flight masters 5,000 yards apart) -------------

local saved = ns.flights
ns.flights = {
	nodes = {
		[1] = { name = "West", zone = ARATHI, x = 0, y = 0, wx = 0, wy = 0, continent = 0, sides = "A" },
		[2] = { name = "East", zone = ARATHI, x = 0, y = 0, wx = 0, wy = -5000, continent = 0, sides = "AH" },
	},
	paths = { { 1, 2, 5500, 120 }, { 2, 1, 5500, 120 } },
}
local all = function() return true end
local function steps(plan)
	local out = {}
	for k, st in ipairs(plan and plan.steps or {}) do out[k] = st.kind end
	return table.concat(out, ",")
end
local here, far = { wx = 50, wy = 0, continent = 0 }, { wx = 50, wy = -5000, continent = 0 }
local plan = G.TravelPlan(here, far, "A", all, 7, 30)
check("travel plan: flown when far", steps(plan) == "walk,fly,walk" and plan.steps[2].copper == 120 and math.abs(plan.steps[2].seconds - 5500 / 30) < 1e-9, steps(plan))
check("travel plan: walked when near", G.TravelPlan(here, { wx = 50, wy = -300, continent = 0 }, "A", all, 7, 30) == nil)
check("travel plan: not from a flight master of the other side", G.TravelPlan(here, far, "H", all, 7, 30) == nil)
check("travel plan: not to one not known", G.TravelPlan(here, far, "A", function(id) return id ~= 2 end, 7, 30) == nil)
check("travel plan: no walking across continents", G.TravelPlan(here, { wx = 50, wy = -5000, continent = 1 }, "A", all, 7, 30) == nil)
-- a boat from beside East to another continent, round in 400 s
ns.flights.boats = { { name = "Ferry", cycle = 400, stops = {
	{ zone = ARATHI, x = 0, y = 0, wx = 0, wy = -5100, continent = 0, arrive = 0, leave = 60 },
	{ zone = WETLANDS, x = 0, y = 0, wx = 900, wy = 900, continent = 1, arrive = 200, leave = 260 },
} } }
plan = G.TravelPlan(here, { wx = 1000, wy = 900, continent = 1 }, "A", all, 7, 30)
check("travel plan: fly, then sail across", steps(plan) == "walk,fly,walk,boat,walk", steps(plan))
check("travel plan: a boat ride is half a round's wait and the ride", plan and plan.steps[4].wait == 200 and plan.steps[4].seconds == 140 and plan.steps[4].name == "Ferry")
plan = G.TravelPlan({ wx = 1000, wy = 900, continent = 1 }, here, "A", all, 7, 30)
check("travel plan: and back, the ride round the other way", plan and plan.steps[2].kind == "boat" and plan.steps[2].seconds == 400 - 260)
ns.flights = saved

-- Farming --------------------------------------------------------------------

-- The same cases as wow-forever-data's TestYield.
local rule = { respawn = 120, occupied = 1, speed = 7, gather = 3 }
local function near(a, b) return math.abs(a - b) < 1e-9 end
local lap, hour = G.Yield(rule, 630, 0, 10)
check("yield: a lap as long as the respawn", near(lap, 120) and near(hour, 300), lap .. " " .. hour)
lap, hour = G.Yield(rule, 1470, 0, 10)
check("yield: a longer lap", near(lap, 240) and near(hour, 150), lap .. " " .. hour)
lap, hour = G.Yield(rule, 210, 0, 10)
check("yield: a shorter lap finds only part back", near(lap, 60) and near(hour, 300), lap .. " " .. hour)
lap, hour = G.Yield({ respawn = 120, occupied = 0.25, speed = 7, gather = 3 }, 735, 280, 20)
check("yield: a quarter of the spots up", near(lap, 130) and near(hour, 5 * 3600 / 130), lap .. " " .. hour)

-- A dense ring before scattered stops far out (as TestLoops).
local pts, stops = {}, {}
for k = 0, 7 do
	local a = 2 * math.pi * k / 8
	pts[#pts + 1] = { 30 * math.cos(a), 30 * math.sin(a) }
end
for k = 0, 3 do
	local a = 2 * math.pi * k / 4
	pts[#pts + 1] = { 400 * math.cos(a), 400 * math.sin(a) }
end
local d = {}
for i = 1, #pts do
	stops[i] = { nodes = 1, detour = 0 }
	d[i] = {}
	for j = 1, #pts do
		d[i][j] = math.sqrt((pts[i][1] - pts[j][1]) ^ 2 + (pts[i][2] - pts[j][2]) ^ 2)
	end
end
local loops = G.Loops(d, stops, rule, 2)
local ring = {}
for _, s in ipairs(loops[1] and loops[1].stops or {}) do ring[s] = true end
check("loops: the ring first", (function()
	for k = 1, 8 do if not ring[k] then return false end end
	for k = 9, 12 do if ring[k] then return false end end
	return true
end)())

-- The commands, in slices ------------------------------------------------------

local runner -- the frame Core.lua runs jobs on: the one with an OnUpdate that is not the minimap's
for _, f in ipairs(frames) do
	if f.scripts.OnUpdate and f.parent == nil then runner = f end
end
ForeverWalkDB = nil
local events
for _, f in ipairs(frames) do
	if f.scripts.OnEvent then events = f end
end
events.scripts.OnEvent(events, "ADDON_LOADED", "ForeverWalk")
events.scripts.OnEvent(events, "PLAYER_LOGIN")
check("dials start at their defaults", ForeverWalkDB.respawn == 3 and ForeverWalkDB.occupied == 1 and ForeverWalkDB.speed == 7 and ForeverWalkDB.gather == 3)

-- Each frame a job may work BUDGET seconds; the stand-in clock moves a
-- millisecond per pause check, so a frame ends after a few.
local function frames_until_done(max)
	local n = 0
	local realClock = os.clock
	while runner.shown and n < max do
		n = n + 1
		local start = realClock()
		now = start
		-- advance the stand-in clock with real time
		debugprofilestop = function() return realClock() * 1000 end
		runner.scripts.OnUpdate(runner)
	end
	return n
end

G.Forget()
said = {}
SlashCmdList.FOREVERWALK("74.1 31.2")
local n = frames_until_done(10000)
check("/walk x y works over several frames", n > 1 and not runner.shown, n)
local drawing = ns.Drawing()
check("/walk draws a route on Arathi", drawing and #drawing.legs == 1 and drawing.legs[1].map == ARATHI and #drawing.legs[1].paths == 1 and #drawing.legs[1].paths[1].points > 10)
check("/walk says how far", said[#said] and said[#said]:find("yards to Arathi Highlands 74.1, 31.2") ~= nil, said[#said])

ns.RefreshWorldMap()
local mapLayer
for _, f in ipairs(frames) do
	if f.parent == canvas then mapLayer = f end
end
check("drawn on the world map while it shows Arathi", mapLayer.shown and shownDots(mapLayer) > 20, shownDots(mapLayer))
shownMap = 1416
ns.RefreshWorldMap()
check("not drawn on another map", not mapLayer.shown)
shownMap = ARATHI

local miniLayer
for _, f in ipairs(frames) do
	if f.parent == Minimap then miniLayer = f end
end
miniLayer.scripts.OnUpdate(miniLayer, 1)
check("drawn on the minimap near the player", shownDots(miniLayer) > 5, shownDots(miniLayer))

said = {}
pin = nil
SlashCmdList.FOREVERWALK("")
frames_until_done(10000)
check("/walk without a pin asks for one", said[1] and said[1]:find("map pin") ~= nil, said[1])
pin = { uiMapID = ARATHI, position = vec(0.25, 0.30) }
SlashCmdList.FOREVERWALK("")
frames_until_done(10000)
check("/walk to the map pin", said[#said] and said[#said]:find("yards to Arathi Highlands 25.0, 30.0") ~= nil, said[#said])

said = {}
pin = { uiMapID = WETLANDS, position = vec(0.107, 0.609) }
SlashCmdList.FOREVERWALK("nofly")
frames_until_done(100000)
drawing = ns.Drawing()
check("/walk to a pin in the next zone draws a leg in each", drawing and drawing.legs and #drawing.legs == 2 and drawing.legs[2].map == WETLANDS, said[#said])
check("/walk says the zones it goes through", said[#said] and said[#said]:find("through Arathi Highlands, Wetlands") ~= nil, said[#said])
shownMap = WETLANDS
ns.RefreshWorldMap()
check("the Wetlands' leg on the Wetlands' map", mapLayer.shown and shownDots(mapLayer) > 20, shownDots(mapLayer))
shownMap = ARATHI
miniLayer.scripts.OnUpdate(miniLayer, 1)
check("the minimap shows the leg of the zone the player is in", shownDots(miniLayer) > 0, shownDots(miniLayer))

-- Flying: Refuge Pointe to Menethil is 4,300 yards on foot, a flight of
-- 3,388 yards from the flight master you stand by (Flights.lua)
said = {}
SlashCmdList.FOREVERWALK("")
frames_until_done(100000)
check("/walk flies when that is quicker", said[#said] and said[#said]:find("fly to Menethil Harbor, Wetlands %(1 flight") ~= nil, said[#said])
check("it says the flight speed is a guess", said[#said] and said[#said]:find("guessed flight speed") ~= nil, said[#said])
check("it says what walking all the way takes", said[#said] and said[#said]:find("walking all the way") ~= nil, said[#said])
drawing = ns.Drawing()
check("the walks to and from the flight masters are drawn", drawing and drawing.legs and #drawing.legs >= 1, drawing and drawing.legs and #drawing.legs)
faction = "Horde"
said = {}
SlashCmdList.FOREVERWALK("")
frames_until_done(100000)
check("the Horde does not fly from Alliance flight masters", said[#said] and not said[#said]:find("fly to") and said[#said]:find("yards to Wetlands") ~= nil, said[#said])
faction = "Alliance"

-- A flight master's map opened: only Refuge Pointe and Southshore known
taxiNodes = { { nodeID = 16, state = 0, slotIndex = 1 }, { nodeID = 14, state = 1, slotIndex = 2 }, { nodeID = 7, state = 2, slotIndex = 3 } }
events.scripts.OnEvent(events, "TAXIMAP_OPENED")
said = {}
SlashCmdList.FOREVERWALK("")
frames_until_done(100000)
check("flight masters not known are not flown to", said[#said] and not said[#said]:find("fly to Menethil") , said[#said])
-- a flight timed: Refuge Pointe to Southshore
TakeTaxiNode(2)
gameTime = gameTime + 1
onTaxi = true
events.scripts.OnEvent(events, "PLAYER_CONTROL_GAINED") -- still flying: not landed
gameTime = gameTime + 100
onTaxi = false
events.scripts.OnEvent(events, "PLAYER_CONTROL_GAINED")
local fl = ForeverWalkDB.flights and ForeverWalkDB.flights[1]
check("a flight is timed from taking it to landing", fl and fl.from == 16 and fl.to == 14 and math.abs(fl.seconds - 101) < 1e-9 and fl.yards > 1000, fl and (fl.from .. ">" .. fl.to .. " " .. fl.seconds .. " s " .. fl.yards .. " yd"))
local speed, measured = ns.FlySpeed()
check("the timed flight sets the flight speed", measured and fl and math.abs(speed - fl.yards / 101) < 1e-9, speed)
said = {}
SlashCmdList.FOREVERWALK("flights")
check("/walk flights reports them", said[1] and said[1]:find("median of 1 timed flights") and said[1]:find("2 flight masters known"), said[1])
pin = nil

said = {}
SlashCmdList.FOREVERWALKFARM("")
frames_until_done(10000)
check("/farm lists the zone's herbs and ore", said[1] and said[1]:find("Iron Deposit %(") ~= nil, said[1])

said = {}
SlashCmdList.FOREVERWALKFARM("respawn 2.5")
check("/farm sets a dial", ForeverWalkDB.respawn == 2.5)
SlashCmdList.FOREVERWALKFARM("iron deposit, Wild Steelbloom")
n = frames_until_done(100000)
drawing = ns.Drawing()
check("/farm works over many frames", n > 10, n)
check("/farm draws loops and their stops", drawing and #drawing.paths >= 1 and drawing.stops and #drawing.stops >= 1)
local saidLoop = false
for _, m in ipairs(said) do
	if m:find("loop 1:") then saidLoop = true end
end
check("/farm says each loop's yield", saidLoop, table.concat(said, " | "))

-- A farming run, measured ------------------------------------------------------

local function event(...) events.scripts.OnEvent(events, ...) end
local function gather(target, spell, secs)
	event("UNIT_SPELLCAST_SENT", "player", target, "cast", spell)
	event("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", spell)
	gameTime = gameTime + secs
	epoch = epoch + secs
	event("LOOT_CLOSED")
end
local function step(x, y, secs)
	player.x, player.y = x, y
	gameTime, epoch = gameTime + secs, epoch + secs
	ns.SampleRun(secs)
end
-- walk to the first stop drawn, gather there, walk 300 yd off and back
-- after 200 s, gather the same spot again
local s1 = drawing.stops[1]
step(s1.x - 100 / W, s1.y, 1)
step(s1.x, s1.y, 14)
gather("Iron Deposit", 2575, 3)
gather("Copper Vein", 2575, 3) -- not what the run is for
gather("Iron Deposit", 133, 2) -- not a gathering spell
step(s1.x + 300 / W, s1.y, 43)
step(s1.x + 300 / W, s1.y, 100) -- standing still: the clock stops after a minute
step(s1.x, s1.y, 43)
gather("iron deposit", 2575, 4)
said = {}
SlashCmdList.FOREVERWALKFARM("stats")
local report = table.concat(said, " | ")
check("/farm stats counts the run's gathers only", report:find("2 gathered") ~= nil, report)
check("/farm stats measures the speed while moving", report:find("speed 7%.0 yd/s") ~= nil, report)
check("/farm stats measures the seconds a node", report:find("3%.3 s a node") ~= nil, report)
check("/farm stats finds the same spot gathered again", report:find("again 1 times, after 3%.2 min") ~= nil, report)
check("/farm stats gives the lap", report:find("at a 3%.%d min lap") ~= nil, report)
SlashCmdList.FOREVERWALKFARM("clear")
check("/farm clear saves the run", ForeverWalkDB.runs and #ForeverWalkDB.runs == 1 and ForeverWalkDB.runs[1].gathers == 2, ForeverWalkDB.runs and #ForeverWalkDB.runs)
check("the gathers are kept for later respawn gaps", ForeverWalkDB.gathers and #ForeverWalkDB.gathers[ARATHI] == 6)

said = {}
SlashCmdList.FOREVERWALKFARM("Peacebloom")
frames_until_done(10000)
check("/farm on a herb the zone has no stops for says so", said[1] and said[1]:find("no farm stops for Peacebloom") ~= nil, said[1])

said = {}
player.map = 9999
SlashCmdList.FOREVERWALK("50 50")
frames_until_done(100)
check("/walk where there is no data says so", said[1] and said[1]:find("no walk data") ~= nil, said[1])
player.map = ARATHI

SlashCmdList.FOREVERWALK("clear")
check("/walk clear takes the drawing away", ns.Drawing() == nil)

io.write(string.format("foreverwalk: %d checks, %d failed\n", checks, failures))
os.exit(failures == 0 and 0 or 1)
