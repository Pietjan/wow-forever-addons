-- Offline checks for ForeverWalk and the walking routes of ForeverData it
-- reads (ForeverData.Routes: Walk.lua, Travel.lua and Data/Walk), on the real
-- data (Arathi Highlands, Hillsbrad and the Wetlands must be in it) and a
-- stand-in game: the data as the router reads it (Walk.lua: every zone
-- decodes, edges across borders agree in both zones' files, flight masters
-- stand at waypoints) and refusing data it cannot read; the search on
-- hand-made zones (costs, pieces, borders, flights and boats: Travel.lua)
-- and on real routes against a search without bounds; the farm yield and
-- loops against wow-forever-data's Go tests; the commands (Core.lua)
-- running in slices and drawing on stand-in map and minimap frames
-- (Draw.lua, Trail.lua); and ForeverWalk standing down beside a
-- ForeverData whose walking routes it cannot read.
--   lua5.1 scripts/foreverwalk-test.lua [ForeverWalk's folder [ForeverData's folder]]
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local DIR = arg[1] or "addons/ForeverWalk"
local DATA = arg[2] or (DIR:gsub("[^/]+/*$", "") .. "ForeverData") -- beside it, as in the game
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
-- Maps without walk data a pin can be set on: Eastern Kingdoms' own (its box
-- from UiMapAssignment), and a made-up map of 400 yards around Arathi 50, 50.
local EASTERN, INSET = 1415, 99999
local OTHER_BOXES = {
	[EASTERN] = { -16000, 7466.6, -19199.9, 16000 },
	[INSET] = { -1533.33, -1133.33, -2866.67, -2466.67 },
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
	local f = { shown = true, scripts = {}, textures = {}, parent = parent, level = 1, registered = {} }
	function f:SetScript(name, fn) self.scripts[name] = fn end
	function f:HookScript(name, fn) self.scripts[name] = fn end
	function f:RegisterEvent(event) self.registered[event] = true end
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
-- A place as the game's Vector2D: the two fields and the method. The map
-- pin's place is not one: a plain table of x and y (seen in game 2026-12-11).
local vec = function(x, y) return { x = x, y = y, GetXY = function() return x, y end } end
local function box(id) return BOXES[id] or OTHER_BOXES[id] end
CreateVector2D = vec
local faction, onTaxi, taxiNodes = "Alliance", false, {}
function UnitFactionGroup() return faction end
function UnitOnTaxi() return onTaxi end
-- The subzone the game names where the player stands. Seen in game
-- 2026-12-11 on Undercity's map: "Trade Quarter" at a lift's foot, "Ruins
-- of Lordaeron" in its car and in the room at its top.
local subzone = ""
function GetSubZoneText() return subzone end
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
		local b = box(id)
		if not b then return nil end
		return 0, vec(b[2] - v.y * (b[2] - b[1]), b[4] - v.x * (b[4] - b[3]))
	end,
	GetMapPosFromWorldPos = function(_, world, id)
		local b = box(id)
		if not b then return nil end
		return id, vec((b[4] - world.y) / (b[4] - b[3]), (b[2] - world.x) / (b[2] - b[1]))
	end,
	-- the zone under a place on the continent's map
	GetMapInfoAtPosition = function(id, x, y)
		if id ~= EASTERN then return nil end
		local b = OTHER_BOXES[EASTERN]
		local wx, wy = b[2] - y * (b[2] - b[1]), b[4] - x * (b[4] - b[3])
		for zone, zb in pairs(BOXES) do
			if wx >= zb[1] and wx <= zb[2] and wy >= zb[3] and wy <= zb[4] then
				return { mapID = zone }
			end
		end
	end,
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
-- The game's pin levels (MapCanvas_PinFrameLevelsManager.lua, build 71346):
-- from 2000 up, one a kind in the order the world map adds them; the
-- explored-area art is a pin, the canvas itself far under it.
local PIN_LEVELS = { PIN_FRAME_LEVEL_MAP_EXPLORATION = 2001, PIN_FRAME_LEVEL_FOG_OF_WAR = 2005, PIN_FRAME_LEVEL_MAP_HIGHLIGHT = 2008 }
local pinLevels = { GetValidFrameLevel = function(_, kind) return PIN_LEVELS[kind] end }
function WorldMapFrame:GetPinFrameLevelsManager() return pinLevels end
function WorldMapFrame:OnCanvasScaleChanged() end
function WorldMapFrame:OnCanvasSizeChanged() end

-- The addons, as the game loads them: ForeverData, then ForeverWalk ------------

local function read(path)
	local f = assert(io.open(path))
	local text = f:read("*a")
	f:close()
	return text
end
-- An addon's files in its .toc's order, each given the addon's name and
-- the addon's own table: a .lua line is a file, an .xml line the files it
-- names, which lie beside it. seen, if given, is told each file.
local function loadAddon(dir, name, own, seen)
	for line in read(dir .. "/" .. name .. ".toc"):gmatch("[^\r\n]+") do
		local file = line:gsub("\\", "/")
		if file:match("^[%w_/]+%.lua$") then
			assert(loadfile(dir .. "/" .. file))(name, own)
			if seen then seen(file) end
		elseif file:match("^[%w_/]+%.xml$") then
			local folder = file:match("^(.*/)") or ""
			for script in read(dir .. "/" .. file):gmatch('<Script file="([^"]+)"') do
				assert(loadfile(dir .. "/" .. folder .. script))(name, own)
				if seen then seen(folder .. script) end
			end
		end
	end
end
-- fd is ForeverData's own table: the walk data is fd.walk, fd.walkMeta and
-- fd.flights, the router fd.Graph, which its Core.lua hands out.
local fd = {}
local zoneFiles = 0
loadAddon(DATA, "ForeverData", fd, function(file)
	if file:match("^Data/Walk/%d+%.lua$") then zoneFiles = zoneFiles + 1 end
end)
check("ForeverData hands out its walking routes", type(ForeverData) == "table" and ForeverData.Routes ~= nil and ForeverData.Routes == fd.Routes)
check("and not the graph they are found on", fd.Graph ~= nil and ForeverData.Routes ~= fd.Graph)
check("of the contract ForeverWalk reads", ForeverData.Routes.RequireContract(1) == true)
check("and of no other", ForeverData.Routes.RequireContract(2) == false and ForeverData.Routes.RequireContract(nil) == false)
check("the walk data's version is not ForeverData's own", fd.walkMeta ~= nil and fd.meta ~= nil and fd.walkMeta ~= fd.meta and fd.meta.contract == 1, fd.meta and fd.meta.contract)
local ns = {}
loadAddon(DIR, "ForeverWalk", ns)
-- Routes is what ForeverWalk and any other addon calls; G is the graph and
-- its search behind it, ForeverData's own, which the checks here reach
-- through ForeverData's table as the game never lets an addon
local Routes = ForeverData.Routes
local G = fd.Graph
local KEY = G.KEY
local function place(map, x, y)
	local wx, wy, continent = G.World(map, x, y)
	return { continent = continent, wx = wx, wy = wy }
end

-- The data, as the addon reads it ----------------------------------------------

local z, why = G.Zone(ARATHI)
check("Arathi decodes", z ~= nil, why)
check("every zone map in the data decodes", (function()
	local n = 0
	for id in pairs(fd.walk) do
		local got, reason = G.Zone(id)
		if not got then return false, id .. ": " .. tostring(reason) end
		n = n + 1
	end
	return n == zoneFiles and n >= 3, n
end)())
check("every edge's way inside the ways, one after the other, the crossing edges' after them", (function()
	local at = 1
	for e = 1, z.m do
		if z.wstart[e] ~= at or z.wlen[e] < 0 then return false end
		at = at + z.wlen[e]
	end
	for i = 1, z.nc do
		if z.cwstart[i] ~= at or z.cwlen[i] < 0 then return false end
		at = at + z.cwlen[i]
	end
	return at == #z.ways + 1
end)())
check("most edges have a way with inner points", (function()
	local with = 0
	for e = 1, z.m do
		if z.wlen[e] > 0 then with = with + 1 end
	end
	return with > z.m / 2, with
end)())
check("farm stops for Arathi's ore", z.farm["Iron Deposit"] and #z.farm["Iron Deposit"] > 10)
check("a map's box in the world is the game's (UiMapAssignment)", (function()
	for id, b in pairs(BOXES) do
		local raw = fd.walk[id]
		if math.abs(raw.top - b[2]) > 0.01 or math.abs(raw.left - b[4]) > 0.01 or math.abs(raw.w - (b[4] - b[3])) > 0.01 or math.abs(raw.h - (b[2] - b[1])) > 0.01 then
			return false, id
		end
	end
	return true
end)())
check("a spot on a map and its place in the world, both ways", (function()
	local wx, wy, continent = G.World(ARATHI, 0.25, 0.75)
	local x, y = G.OnMap(ARATHI, wx, wy)
	return continent == 0 and math.abs(wx - (-133.33 - 0.75 * H)) < 0.01 and math.abs(wy - (-866.67 - 0.25 * W)) < 0.01 and math.abs(x - 0.25) < 1e-9 and math.abs(y - 0.75) < 1e-9
end)())
check("Arathi has edges across its borders", z.nc > 100, z.nc)
-- over all the data: what one zone's file says of an edge across a border,
-- the other's says too; nothing joins two pieces; waypoints stand where the
-- file says its waypoints stand
local zonesIn, waypoints, edges, crossing = 0, 0, 0, 0
local function wayOf(a, b, what)
	local out = {}
	G.Way(a, b, what, out)
	return out
end
check("an edge across a border is in both zones' files: as long, and drawn the same from either end", (function()
	local worst = 0
	for id in pairs(fd.walk) do
		local za = G.Zone(id)
		zonesIn, waypoints, edges, crossing = zonesIn + 1, waypoints + za.n, edges + za.m, crossing + za.nc
		for i = 1, za.nc do
			local zb = G.Zone(za.cz[i])
			if not zb or za.cb[i] > zb.n then return false, id .. " to " .. za.cz[i] .. ": no such waypoint" end
			local back
			for j = zb.cfirst[za.cb[i]], zb.cfirst[za.cb[i] + 1] - 1 do
				if zb.cz[j] == id and zb.cb[j] == za.ca[i] then back = j end
			end
			if not back then return false, id .. " to " .. za.cz[i] .. ": not there" end
			if math.abs(zb.cyards[back] - za.cyards[i]) > 0.051 or math.abs(zb.coff[back] - za.coff[i]) > za.cyards[i] / 80 + 0.01 then
				return false, id .. " to " .. za.cz[i] .. ": another length"
			end
			if id < za.cz[i] then
				local ka, kb = id * KEY + za.ca[i], za.cz[i] * KEY + za.cb[i]
				local there, here = wayOf(ka, kb, -i), wayOf(kb, ka, -back)
				if #there ~= #here then return false, id .. " to " .. za.cz[i] .. ": ways of " .. #there / 2 .. " and " .. #here / 2 .. " points" end
				-- the inner points, the one way against the other reversed
				for k = 1, #there - 3, 2 do
					local o = #here - 2 - k
					local d = G.straight(there[k], there[k + 1], here[o], here[o + 1])
					if d > worst then worst = d end
				end
			end
		end
	end
	return worst < 4, string.format("%.1f yards apart at worst", worst)
end)())
check("the ends of every edge are in one piece of the graph", (function()
	for id in pairs(fd.walk) do
		local za = G.Zone(id)
		for e = 1, za.m do
			if G.pieceOf(za, za.ea[e]) ~= G.pieceOf(za, za.eb[e]) then return false, id end
		end
		for i = 1, za.nc do
			if G.pieceOf(za, za.ca[i]) ~= G.pieceOf(G.Zone(za.cz[i]), za.cb[i]) then return false, id .. " to " .. za.cz[i] end
		end
	end
	return true
end)())
check("a zone's waypoints stand in the box its file gives", (function()
	for id, raw in pairs(fd.walk) do
		local za = G.Zone(id)
		if za.n > 0 and type(raw.x0) ~= "number" then return false, id .. ": no box" end
		for p = 1, za.n do
			if za.wx[p] < raw.x0 - 1.5 or za.wx[p] > raw.x1 + 1.5 or za.wy[p] < raw.y0 - 1.5 or za.wy[p] > raw.y1 + 1.5 then return false, id .. ": waypoint " .. p end
		end
	end
	return true
end)())
check("the ground at a waypoint is walked from it", (function()
	-- measured on the data of 2026-12-10: at 98.7% of all 41,753 waypoints (a stop on the water has no land under it; where two
	-- waypoints stand in one cell the ground is the one's most of it is walked from)
	local n, own, none = 0, 0, 0
	for id in pairs(fd.walk) do
		local za = G.Zone(id)
		for p = 1, za.n do
			local keys = G.Ground(za.continent, za.wx[p], za.wy[p])
			n = n + 1
			if #keys == 0 then none = none + 1 end
			for _, key in ipairs(keys) do
				if key == id * KEY + p then own = own + 1 end
			end
		end
	end
	return n > 0 and own >= 0.95 * n, string.format("%d of %d waypoints; %d with no ground", own, n, none)
end)())
check("flights of the data's own run", fd.flights and fd.flights.made == fd.walkMeta.made)
check("every flight master and stop is at a waypoint of the data, with its piece", (function()
	local n = 0
	local function at(p, what)
		local zp = G.Zone(p.zone)
		if not zp or p.point < 1 or p.point > zp.n then return what .. ": no such waypoint" end
		if G.pieceOf(zp, p.point) ~= p.piece then return what .. ": piece " .. tostring(p.piece) .. ", its waypoint's " .. G.pieceOf(zp, p.point) end
		if zp.continent ~= p.continent then return what .. ": another continent" end
		local d = G.straight(zp.wx[p.point], zp.wy[p.point], p.wx, p.wy)
		if d > 300 or d > p.yards + 3 then return string.format("%s: %.0f yards from its waypoint, %s walked", what, d, tostring(p.yards)) end
		n = n + 1
	end
	for id, node in pairs(fd.flights.nodes) do
		local bad = at(node, "flight master " .. id)
		if bad then return false, bad end
	end
	for _, boat in ipairs(fd.flights.boats) do
		for k, stop in ipairs(boat.stops) do
			local bad = at(stop, boat.name .. " stop " .. k)
			if bad then return false, bad end
		end
	end
	return n >= 4, n
end)())
G.Forget()

-- Data it cannot read ------------------------------------------------------------

-- a world of hand-made zones: ForeverData's Walk.lua and Travel.lua loaded
-- anew on them, in a table of their own
local function loadInto(env, file)
	assert(loadfile(DATA .. "/" .. file))("ForeverData", env)
end
local function fresh(walk, flights)
	local env = { walk = walk, walkMeta = { layout = G.LAYOUT, made = "test" }, flights = flights }
	loadInto(env, "Walk.lua")
	loadInto(env, "Travel.lua")
	loadInto(env, "Routes.lua")
	return env.Graph, env
end
local function refused(raw, layout)
	local env = { walk = { [7] = raw }, walkMeta = { layout = layout or G.LAYOUT, made = "test" } }
	loadInto(env, "Walk.lua")
	local got, reason = env.Graph.Zone(7)
	return got == nil and type(reason) == "string", reason
end
-- wow-forever-data's packing (walk.Zone.Pack), for hand-made zones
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
-- A zone map `size` yards a side (1000), its top left at world (top, left)
-- on `continent` (all 0): pts { x, y } (0-100 on the map); joins { a, b }
-- (a < b; straight unless over = its yards over the straight line; off and
-- swim = the shares of its yards off road and swum, 0-1; way = its inner
-- points { x, y } from a); cross { a, zone, b, yards } to waypoint b of
-- another zone, in the order of a (off, swim and way as joins'); pieces
-- { id, count } (all in piece 0).
local function handZone(o)
	local size, top, left = o.size or 1000, o.top or 0, o.left or 0
	local points, edges, ways, cross, px, py = {}, {}, {}, {}, 0, 0
	local xs, ys = {}, {}
	local function steps(xy) return math.floor(xy[1] * G.POINT_SCALE + 0.5), math.floor(xy[2] * G.POINT_SCALE + 0.5) end
	local function wayFrom(p, way)
		local out, wx, wy = "", xs[p], ys[p]
		for _, xy in ipairs(way or {}) do
			local x, y = steps(xy)
			out = out .. zig(x - wx) .. zig(y - wy)
			wx, wy = x, y
		end
		return out
	end
	local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
	for p, xy in ipairs(o.pts) do
		xs[p], ys[p] = steps(xy)
		points[#points + 1] = zig(xs[p] - px) .. zig(ys[p] - py)
		px, py = xs[p], ys[p]
		local wx, wy = top - xy[2] / 100 * size, left - xy[1] / 100 * size
		x0, x1, y0, y1 = math.min(x0, wx), math.max(x1, wx), math.min(y0, wy), math.max(y1, wy)
	end
	for p = 1, #o.pts do
		local js = {}
		for _, j in ipairs(o.joins or {}) do
			if j[1] == p then js[#js + 1] = j end
		end
		edges[#edges + 1] = var(#js)
		for _, j in ipairs(js) do
			local way = wayFrom(p, j.way)
			edges[#edges + 1] = var(j[2] - p) .. zig(math.floor((j.over or 0) * 10 + 0.5))
				.. enc(math.floor((j.off or 0) * 90 + 0.5), 1) .. enc(math.floor((j.swim or 0) * 90 + 0.5), 1) .. var(#way)
			ways[#ways + 1] = way
		end
	end
	local near, index, last = {}, {}, 0
	for _, c in ipairs(o.cross or {}) do
		if not index[c[2]] then
			near[#near + 1] = c[2]
			index[c[2]] = #near - 1
		end
		local way = wayFrom(c[1], c.way)
		cross[#cross + 1] = var(c[1] - 1 - last) .. var(index[c[2]]) .. var(c[3] - 1) .. var(math.floor(c[4] * 10 + 0.5))
			.. enc(math.floor((c.off or 0) * 90 + 0.5), 1) .. enc(math.floor((c.swim or 0) * 90 + 0.5), 1) .. var(#way)
		last = c[1] - 1
		ways[#ways + 1] = way
	end
	local ps = {}
	for _, run in ipairs(o.pieces or { { 0, #o.pts } }) do
		ps[#ps + 1] = var(run[1]) .. var(run[2])
	end
	return { name = o.name or "Hand", made = "test", continent = o.continent or 0, top = top, left = left, w = size, h = size,
		x0 = x0, x1 = x1, y0 = y0, y1 = y1, points = table.concat(points), edges = table.concat(edges), cross = table.concat(cross),
		near = near, ways = table.concat(ways), pieces = table.concat(ps) }
end
-- a spot (0-100) of a hand-made map at world 0, 0, 1000 yards a side, as a place
local function spot(x, y) return { continent = 0, wx = -y * 10, wy = -x * 10 } end
local two = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } })
check("a hand-made zone decodes", (function()
	local hz = G.decode(two)
	return hz.n == 2 and hz.m == 1 and hz.nc == 0 and math.abs(hz.yards[1] - 100) < 0.2 and math.abs(hz.wx[2] + 100) < 0.1 and math.abs(hz.wy[2] + 200) < 0.1
end)())
local function with(t, k, v)
	local c = {}
	for kk, vv in pairs(t) do c[kk] = vv end
	c[k] = v
	return c
end
check("the hand-made zone is read as it is", not refused(two))
check("cut-off edges are refused, not raised", refused(with(two, "edges", var(1))))
check("an edge past the last waypoint is refused", refused(with(two, "edges", var(1) .. var(5) .. zig(0) .. enc(0, 1) .. enc(0, 1) .. var(0) .. var(0))))
check("an edge cut off inside its shares is refused", refused(with(two, "edges", var(1) .. var(1) .. zig(0) .. enc(0, 1))))
check("a way longer than the ways is refused", refused(with(two, "edges", var(1) .. var(1) .. zig(0) .. enc(0, 1) .. enc(0, 1) .. var(4) .. var(0))))
check("ways no edge has are refused", refused(with(two, "ways", zig(3) .. zig(3))))
check("data without its map size is refused", refused(with(two, "w", nil)))
check("data without its place in the world is refused", refused(with(two, "top", nil)) and refused(with(two, "continent", nil)))
check("data of another layout is refused", refused(two, G.LAYOUT + 1))
check("data of another run than the rest is refused", refused(with(two, "made", "another run")))
check("data without pieces is refused", refused(with(two, "pieces", nil)))
check("a piece of no waypoints is refused", refused(with(two, "pieces", var(0) .. var(0))))
check("pieces for more waypoints than there are, are refused", refused(with(two, "pieces", var(0) .. var(5))))
check("data without its crossing edges is refused", refused(with(two, "cross", nil)) and refused(with(two, "near", nil)))
local oneCross = var(0) .. var(0) .. var(0) .. var(1000) .. enc(0, 1) .. enc(0, 1) .. var(0)
check("a crossing edge is read", not refused(with(with(two, "cross", oneCross), "near", { 8 })))
check("a crossing edge from a waypoint the zone has not is refused", refused(with(with(two, "cross", var(5) .. oneCross:sub(2)), "near", { 8 })))
check("a crossing edge to a zone the file does not name is refused", refused(with(two, "cross", oneCross)))
check("a crossing edge cut off is refused", refused(with(with(two, "cross", oneCross:sub(1, 4)), "near", { 8 })))
check("no data for a map is refused", (function() local g, r = G.Zone(1); return g == nil and r end)())

-- Pieces and nearest waypoints ---------------------------------------------------

-- A place over a cut-off pocket: its 4 nearest waypoints are on a hilltop
-- (a piece of its own) and the walk is on the ground beside it.
local PG = fresh({ [7] = handZone({ pts = { { 10, 14 }, { 20, 14 }, { 30, 14 }, { 10, 11 }, { 11, 11 }, { 10, 12 }, { 11, 12 } },
	joins = { { 1, 2 }, { 2, 3 }, { 4, 5 }, { 5, 6 }, { 6, 7 } }, pieces = { { 0, 3 }, { 1, 4 } } }) })
local pz = PG.Zone(7)
check("the pocket zone has two pieces", pz and PG.pieceOf(pz, 3) == 0 and PG.pieceOf(pz, 4) == 1)
local near = PG.Nearest(0, -115, -105, 4)
check("beside a pocket: its 4 waypoints, then the ground's nearest", #near == 5 and near[5] == 7 * KEY + 1, table.concat(near, ","))
check("only pieces within reach", #PG.Nearest(0, -315, -105, 1) == 1)
local pr = PG.Walk(spot(10.5, 11.5), spot(30, 14), 2)
check("a walk from beside a pocket is found", pr ~= nil and pr.keys[1] == 7 * KEY + 1, pr and table.concat(pr.keys, ","))
-- two zones 5,000 yards apart, each a piece of five waypoints (a place joins
-- its four nearest, however far): nothing joins them
check("no walk from one piece to another", (function()
	local row = { { 10, 10 }, { 12, 10 }, { 14, 10 }, { 16, 10 }, { 18, 10 } }
	local joins = { { 1, 2 }, { 2, 3 }, { 3, 4 }, { 4, 5 } }
	local g = fresh({ [7] = handZone({ pts = row, joins = joins }), [8] = handZone({ top = -5000, pts = row, joins = joins, pieces = { { 1, 5 } } }) })
	local searched = false
	local search = g.Search
	g.Search = function(...) searched = true; return search(...) end
	return g.Walk(spot(10, 10), spot(18, 10), 2) ~= nil and searched and (function()
		searched = false
		return g.Walk(spot(10, 10), { continent = 0, wx = -5100, wy = -100 }, 2) == nil and not searched
	end)()
end)())

-- Edges: drawn along their ways, costed by their yards ------------------------------

local function drawn(r)
	local out = {}
	for i = 1, #(r and r.points or {}) - 1, 2 do
		out[#out + 1] = string.format("%.0f,%.0f", -r.points[i + 1] / 10, -r.points[i] / 10)
	end
	return table.concat(out, " ")
end
local BG = fresh({ [7] = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2, over = 20, way = { { 12, 14 }, { 18, 15 } } } } }) })
check("an edge's way is drawn from its lower end", drawn(BG.Walk(spot(10, 10), spot(20, 10), 2)) == "10,10 10,10 12,14 18,15 20,10 20,10",
	drawn(BG.Walk(spot(10, 10), spot(20, 10), 2)))
check("and the other way round from its higher end", drawn(BG.Walk(spot(20, 10), spot(10, 10), 2)) == "20,10 20,10 18,15 12,14 10,10 10,10",
	drawn(BG.Walk(spot(20, 10), spot(10, 10), 2)))
-- a way whose digits do not read (a number that does not end): drawn as far
-- as it reads, no error
local broken = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2, way = { { 12, 14 } } } } })
broken.ways = broken.ways:sub(1, #broken.ways - 1) .. enc(90, 1)
check("a way that does not read is drawn without it, not raised", (function()
	local ok, r = pcall(fresh({ [7] = broken }).Walk, spot(10, 10), spot(20, 10), 2)
	return ok and drawn(r) == "10,10 10,10 20,10 20,10", ok and drawn(r) or r
end)())
-- Three waypoints: 1 to 2 straight across (100 yards), or round by 3 (58
-- yards each side). A swum yard counts 4.5 times, one off road as asked
-- (3 times when not asked).
local function across(edge)
	edge[1], edge[2] = 1, 2
	return fresh({ [7] = handZone({ pts = { { 10, 10 }, { 20, 10 }, { 15, 13 } }, joins = { edge, { 1, 3 }, { 2, 3 } } }) })
end
-- from waypoint 1 to 2 over the edges: which way, and its cost
local function by(g, offRoad)
	local dist, via = g.Search({ starts = { [7 * KEY + 1] = 0 }, offRoad = offRoad })
	return (via[7 * KEY + 2] == 7 * KEY + 1 and "straight" or "round") .. string.format(" %.0f", dist[7 * KEY + 2])
end
check("straight across when it is dry", by(across({}), 2) == "straight 100", by(across({}), 2))
check("round the water when across is swum", by(across({ swim = 1 }), 2) == "round 117", by(across({ swim = 1 }), 2))
check("swum yards count whatever the road rule (farming's 1)", by(across({ swim = 1 }), 1) == "round 117", by(across({ swim = 1 }), 1))
check("a short swim is still taken: a tenth swum costs 135, round by 3 costs 233 when that is off road", (function()
	local g = fresh({ [7] = handZone({ pts = { { 10, 10 }, { 20, 10 }, { 15, 13 } }, joins = { { 1, 2, swim = 0.1 }, { 1, 3, off = 1 }, { 2, 3, off = 1 } } }) })
	return by(g, 2) == "straight 135", by(g, 2)
end)())
check("off road yards count as asked", by(across({ off = 1 }), 2) == "round 117" and by(across({ off = 1 }), 1) == "straight 100",
	by(across({ off = 1 }), 2) .. "; " .. by(across({ off = 1 }), 1))
check("off road counts 3 times when not asked: an eighth off road goes round, at 2 it went straight",
	by((across({ off = 0.12 }))) == "round 117" and by(across({ off = 0.12 }), 2) == "straight 112",
	by((across({ off = 0.12 }))) .. "; " .. by(across({ off = 0.12 }), 2))
check("a walk goes round the water too", (function()
	local wr = across({ swim = 1 }).Walk(spot(10, 10), spot(20, 10), 2)
	return wr and table.concat(wr.keys, ",") == table.concat({ 7 * KEY + 1, 7 * KEY + 3, 7 * KEY + 2 }, ","), wr and table.concat(wr.keys, ",")
end)())

-- Across a border -----------------------------------------------------------------

-- Two maps side by side (8 east of 7): a road on each, and an edge from the
-- east end of 7's to the west end of 8's, in both files, its way round a
-- point 20 yards south of the line.
local function sideBySide(crossA, nearName)
	local a = handZone({ pts = { { 10, 10 }, { 90, 10 } }, joins = { { 1, 2 } }, cross = { crossA or { 2, 8, 1, 210, way = { { 100, 12 } } } } })
	local b = handZone({ left = -1000, pts = { { 10, 10 }, { 90, 10 } }, joins = { { 1, 2 } }, cross = { { 1, 7, 2, 210, way = { { 0, 12 } } } } })
	if nearName then a.near = { nearName } end
	return fresh({ [7] = a, [8] = b })
end
local function world(r)
	local out = {}
	for i = 1, #(r and r.points or {}) - 1, 2 do
		out[#out + 1] = string.format("%.0f,%.0f", r.points[i], r.points[i + 1])
	end
	return table.concat(out, " ")
end
local SG = sideBySide()
local east = { continent = 0, wx = -100, wy = -1900 }
local over = SG.Walk(spot(10, 10), east, 2)
check("a walk across a border: its cost the three edges'", over and math.abs(over.cost - 1810) < 0.5 and table.concat(over.zones, ",") == "7,8", over and over.cost)
check("drawn along the crossing edge's way", world(over) == "-100,-100 -100,-100 -100,-900 -120,-1000 -100,-1100 -100,-1900 -100,-1900", world(over))
check("and the same way back, read from the other zone's file", world(SG.Walk(east, spot(10, 10), 2)) == "-100,-1900 -100,-1900 -100,-1100 -120,-1000 -100,-900 -100,-100 -100,-100",
	world(SG.Walk(east, spot(10, 10), 2)))
SG.Forget()
SG.Search({ starts = { [7 * KEY + 1] = 0 }, stop = function(key) return key == 7 * KEY + 2 end })
check("a zone is decoded when the search gets there, not before", SG.Decoded() == 1, SG.Decoded())
local reached = SG.Search({ starts = { [7 * KEY + 1] = 0 } })
check("and then it is", SG.Decoded() == 2 and math.abs(reached[8 * KEY + 2] - 1810) < 0.5, SG.Decoded())
SG.Trim(1)
check("trimming keeps the zones used last", SG.Decoded() == 1)
check("a crossing edge to a waypoint the other zone has not leads nowhere, no error", (function()
	local g = sideBySide({ 2, 8, 99, 210 })
	local ok, dist = pcall(g.Search, { starts = { [7 * KEY + 1] = 0 } })
	return ok and dist[7 * KEY + 2] ~= nil and dist[8 * KEY + 1] == nil and dist[8 * KEY + 2] == nil, tostring(dist)
end)())
check("nor one to a zone that is not in the data", (function()
	local g = sideBySide({ 2, 9, 1, 210 })
	local ok, dist = pcall(g.Search, { starts = { [7 * KEY + 1] = 0 }, heurAt = function() return 0 end })
	return ok and dist[7 * KEY + 2] ~= nil and dist[8 * KEY + 1] == nil, tostring(dist)
end)())
-- A waypoint over a border waits on its own bound. From S the end T lies
-- 3,000 yards east, reached only through q, 500 yards WEST in the other
-- zone: q is first found from a waypoint east of S (800 yards to it), then
-- from one west of S (500). Taken at the first, the way to T is 4,400.
check("a waypoint over a border is not settled before its turn", (function()
	local a = handZone({ size = 10000, left = 5000, pts = { { 50, 50 }, { 46, 50 }, { 51, 50 } }, joins = { { 1, 2 }, { 1, 3 } },
		cross = { { 2, 8, 1, 100 }, { 3, 8, 1, 700 } } })
	local b = handZone({ size = 10000, left = 5000, pts = { { 45, 50 }, { 80, 50 } }, joins = { { 1, 2, over = 100 } },
		cross = { { 1, 7, 2, 100 }, { 1, 7, 3, 700 } } })
	local g = fresh({ [7] = a, [8] = b })
	local tx, ty = -5000, 5000 - 8000
	local dist = g.Search({ starts = { [7 * KEY + 1] = 0 }, heurAt = function(wx, wy) return g.straight(wx, wy, tx, ty) end })
	return math.abs((dist[8 * KEY + 2] or 0) - 4100) < 0.5, dist[8 * KEY + 2]
end)())

-- Routes on the real data ------------------------------------------------------------

local refuge, hammerfall = place(ARATHI, 0.458, 0.463), place(ARATHI, 0.741, 0.312)
local menethil, southshore = place(WETLANDS, 0.107, 0.609), place(HILLSBRAD, 0.495, 0.520)
-- Refuge Pointe to Hammerfall cost 1912 on the walk map itself (forever
-- route, 2026-12-02); the graph's routes cost a few percent more, or a
-- little less: the joins at the ends count as straight lines.
local r = G.Walk(refuge, hammerfall, 2)
check("a route from Refuge Pointe to Hammerfall", r ~= nil)
check("its cost near the walk map's 1912", r and r.cost >= 1912 * 0.97 and r.cost <= 1912 * 1.15, r and r.cost)
check("it starts and ends where asked", r and r.points[1] == refuge.wx and r.points[2] == refuge.wy and r.points[#r.points - 1] == hammerfall.wx and r.points[#r.points] == hammerfall.wy)
check("its steps are short: drawn along the ways, not straight across", (function()
	local p = r.points
	for i = 3, #p - 1, 2 do
		if G.straight(p[i], p[i + 1], p[i - 2], p[i - 1]) > 250 then return false, i end
	end
	return true
end)())
check("its yards at least the straight line", r and r.yards >= G.straight(refuge.wx, refuge.wy, hammerfall.wx, hammerfall.wy))
-- Drawn where it was costed: the line between its first and last waypoint
-- is as long as its edges' walks (those are measured from cell to cell and
-- over the heights, so a little longer than the line drawn over them).
local function edgesYards(found)
	local yards = 0
	for i = 1, #found.keys - 1 do
		local zone, how = G.Zone(math.floor(found.keys[i] / KEY)), found.how[i]
		yards = yards + (how > 0 and zone.yards[how] or zone.cyards[-how])
	end
	return yards
end
local function costed(from, to)
	local found = G.Find(from, to, { offRoad = 2 })
	if not found then return false, "no way" end
	local line, walk = G.lineYards((G.Line(found, 1, #found.keys))), edgesYards(found)
	return line <= walk * 1.005 and line >= walk * 0.9, string.format("drawn %.0f, walked %.0f", line, walk)
end
check("drawn where it was costed: the line as long as the edges' walks", costed(refuge, hammerfall))
check("across borders too", costed(menethil, southshore))
-- Refuge Pointe to Menethil Harbor: over Thandol Span, Arathi's south to
-- the Wetlands' north
local function names(route)
	local out = {}
	for k, id in ipairs(route and route.zones or {}) do out[k] = fd.walk[id].name end
	return table.concat(out, " > ")
end
G.Forget()
local toMenethil = G.Walk(refuge, menethil, 2)
check("Refuge Pointe to Menethil goes from Arathi into the Wetlands", names(toMenethil) == "Arathi Highlands > Wetlands", names(toMenethil))
check("over Thandol Span: it leaves Arathi's map in the south and comes onto the Wetlands' in the north", (function()
	local p = toMenethil.points
	local south, north
	for i = 1, #p - 1, 2 do
		local _, ay = G.OnMap(ARATHI, p[i], p[i + 1])
		local wx, wy = G.OnMap(WETLANDS, p[i], p[i + 1])
		if ay <= 1 then south = ay end
		if not north and wx >= 0 and wx <= 1 and wy >= 0 then north = wy end
	end
	return south and south > 0.8 and north and north < 0.3, tostring(south) .. " " .. tostring(north)
end)())
check("its yards are a walk's, not more than twice the crow's", toMenethil and toMenethil.yards > 2500 and toMenethil.yards < 9000, toMenethil and toMenethil.yards)
-- An edge's way may be one straight piece (it is drawn within 5 yards of
-- where it was walked), and an edge reaches 533 yards along a road
-- (wow-forever-data's DefaultGraph): a longer piece is a gap.
check("one line, no gap at the border", (function()
	local p = toMenethil.points
	for i = 3, #p - 1, 2 do
		if G.straight(p[i], p[i + 1], p[i - 2], p[i - 1]) > 534 then return false, i end
	end
	return true
end)())
-- Menethil to Southshore: Wetlands and Hillsbrad do not touch; through Arathi
G.Forget()
local toSouthshore = G.Walk(menethil, southshore, 2)
check("Menethil to Southshore goes through Arathi", names(toSouthshore) == "Wetlands > Arathi Highlands > Hillsbrad Foothills", names(toSouthshore))
-- The search with bounds (zones decoded as it reaches them) finds what a
-- search without any finds.
local function plain(from, to)
	local found = G.Find(from, to, { offRoad = 2, heurAt = function() return 0 end })
	return found and found.cost
end
for _, pair in ipairs({ { "Refuge Pointe to Hammerfall", refuge, hammerfall }, { "Refuge Pointe to Menethil", refuge, menethil },
	{ "Menethil to Southshore", menethil, southshore }, { "Southshore to Hammerfall", southshore, hammerfall } }) do
	G.Forget()
	local got = G.Walk(pair[2], pair[3], 2)
	local want = plain(pair[2], pair[3])
	check(pair[1] .. ": the cheapest way there is", got and want and math.abs(got.cost - want) < 1e-6, (got and got.cost or "none") .. " against " .. tostring(want))
end
G.Forget()
G.Walk(refuge, hammerfall, 2)
check("a walk inside Arathi decodes a few zones, not the world", G.Decoded() <= 4, G.Decoded())
G.Forget()

-- Flights and boats (hand-made: two flight masters 5,000 yards apart) ----------------

-- Map 7, 10,000 yards a side: West, then East 5,000 yards on by road, and a
-- dock 100 yards past East. Map 8 on another continent: a dock and a road.
local function flightWorld(flights)
	flights.made = flights.made or "test"
	return fresh({
		[7] = handZone({ size = 10000, pts = { { 10, 50 }, { 60, 50 }, { 61, 50 } }, joins = { { 1, 2 }, { 2, 3 } } }),
		[8] = handZone({ size = 10000, continent = 1, pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } }, pieces = { { 1, 2 } } }),
	}, flights)
end
local function masters()
	return {
		[1] = { name = "West", continent = 0, wx = -5000, wy = -1000, sides = "A", zone = 7, point = 1, piece = 0, yards = 0 },
		[2] = { name = "East", continent = 0, wx = -5000, wy = -6000, sides = "AH", zone = 7, point = 2, piece = 0, yards = 0 },
	}
end
local all = function() return true end
local function kinds(trip)
	local out = {}
	for k, st in ipairs(trip and trip.steps or {}) do out[k] = st.kind end
	return table.concat(out, ",")
end
local function flying(side, known) return { speed = 7, fly = { side = side or "A", known = known or all, speed = 30 } } end
local here, far = { continent = 0, wx = -5000, wy = -1050 }, { continent = 0, wx = -5000, wy = -6050 }
local FG = flightWorld({ nodes = masters(), paths = { { 1, 2, 5500, 120 }, { 2, 1, 5500, 120 } } })
local trip = FG.Travel(here, far, flying())
check("a trip: flown when far", kinds(trip) == "walk,fly,walk" and trip.steps[2].copper == 120 and math.abs(trip.steps[2].seconds - 5500 / 30) < 1e-9
	and trip.steps[2].to == "East" and trip.steps[1].to == "West", kinds(trip))
check("its seconds: the walks, a minute on the ground and the flying", trip and math.abs(trip.seconds - (50 / 7 + 60 + 5500 / 30 + 50 / 7)) < 1e-6, trip and trip.seconds)
check("the walks are drawn to the flight master and on from the other", trip and world(trip.steps[1]) == "-5000,-1050 -5000,-1000 -5000,-1000"
	and world(trip.steps[3]) == "-5000,-6000 -5000,-6000 -5000,-6050", trip and (world(trip.steps[1]) .. " | " .. world(trip.steps[3])))
check("a trip: walked when near", kinds(FG.Travel(here, { continent = 0, wx = -5000, wy = -1350 }, flying())) == "walk")
check("a trip: not from a flight master of the other side", kinds(FG.Travel(here, far, flying("H"))) == "walk")
check("a trip: not to one not known", kinds(FG.Travel(here, far, flying("A", function(id) return id ~= 2 end))) == "walk")
check("a trip without flying is a walk", (function()
	local walked = FG.Travel(here, far, { speed = 7 })
	return kinds(walked) == "walk" and math.abs(walked.seconds - 5100 / 7) < 1e-6 and math.abs(walked.yards - 5100) < 1e-6, walked and walked.seconds
end)())
local overSea = { continent = 1, wx = -1000, wy = -2050 }
check("a trip: no walking across continents", FG.Travel(here, overSea, flying()) == nil and FG.Travel(here, overSea, { speed = 7 }) == nil)
-- a boat from the dock beside East to the other continent, round in 400 s
local function ferry()
	return { { name = "Ferry", cycle = 400, stops = {
		{ continent = 0, wx = -5000, wy = -6100, arrive = 0, leave = 60, zone = 7, point = 3, piece = 0, yards = 0 },
		{ continent = 1, wx = -1000, wy = -1000, arrive = 200, leave = 260, zone = 8, point = 1, piece = 1, yards = 0 },
	} } }
end
FG = flightWorld({ nodes = masters(), paths = { { 1, 2, 5500, 120 }, { 2, 1, 5500, 120 } }, boats = ferry() })
trip = FG.Travel(here, overSea, flying())
check("a trip: fly, then sail across", kinds(trip) == "walk,fly,walk,boat,walk", kinds(trip))
check("a boat ride is half a round's wait and the ride", trip and trip.steps[4].wait == 200 and trip.steps[4].seconds == 140 and trip.steps[4].name == "Ferry")
-- (the dock's waypoint is at the map's nearest step: half a yard off)
check("the walk to the boat goes from the flight master to the dock", trip and trip.steps[3].to == "Ferry" and math.abs(trip.steps[3].yards - 100) < 1
	and trip.steps[5].continent == 1 and math.abs(trip.steps[5].yards - 1050) < 1, trip and trip.steps[3].yards)
check("its seconds: walks, the flight, the wait and the ride", trip and math.abs(trip.seconds - (50 / 7 + 60 + 5500 / 30 + 100 / 7 + 200 + 140 + 1050 / 7)) < 0.5, trip and trip.seconds)
check("each step takes its wait and then its seconds: together the trip's", trip and (function()
	local sum = 0
	for _, st in ipairs(trip.steps) do sum = sum + (st.wait or 0) + (st.seconds or 0) end
	return math.abs(sum - trip.seconds) < 1e-6 and trip.steps[2].wait == 60 and trip.steps[1].seconds ~= nil
		and math.abs(trip.steps[1].seconds - trip.steps[1].yards / 7) < 1e-9, sum
end)())
trip = FG.Travel(overSea, here, flying())
check("and back, the ride round the other way", trip and trip.steps[2].kind == "boat" and trip.steps[2].seconds == 400 - 260, kinds(trip))
check("a boat sails without flying too", kinds(FG.Travel(far, overSea, { speed = 7, fly = { side = "H", known = function() return false end, speed = 30 } })) == "walk,boat,walk")
-- a flight over two paths is one flight: a minute on the ground once
FG = flightWorld({ nodes = (function()
	local m = masters()
	m[3] = { name = "Middle", continent = 0, wx = -5000, wy = -3500, sides = "A", zone = 7, point = 1, piece = 0, yards = 2500 }
	return m
end)(), paths = { { 1, 3, 2500, 50 }, { 3, 2, 2600, 70 } } })
trip = FG.Travel(here, far, flying())
check("two paths flown as one flight", kinds(trip) == "walk,fly,walk" and table.concat(trip.steps[2].hops, ",") == "1,3,2" and trip.steps[2].copper == 120
	and trip.steps[2].yards == 5100, trip and trip.steps[2] and table.concat(trip.steps[2].hops or {}, ","))
check("with a minute on the ground once", trip and math.abs(trip.seconds - (50 / 7 + 60 + 5100 / 30 + 50 / 7)) < 1e-6, trip and trip.seconds)
check("flights of another run than the walk data are not used", kinds(flightWorld({ made = "another run", nodes = masters(), paths = { { 1, 2, 5500, 120 } } }).Travel(here, far, flying())) == "walk")
check("a flight master at a waypoint the data has not is left out, no error", (function()
	local m = masters()
	m[2].zone = 99
	local ok, got = pcall(flightWorld({ nodes = m, paths = { { 1, 2, 5500, 120 } } }).Travel, here, far, flying())
	return ok and kinds(got) == "walk", tostring(got)
end)())

-- Lifts (hand-made: a foot and a top ten yards apart, joined by no walk) ----------

-- Map 9, 1,000 yards a side: a road from West to the lift's foot, and on
-- another piece of the graph a road from its top on to East.
local function liftWorld(boats)
	return fresh({
		[9] = handZone({ pts = { { 10, 50 }, { 50, 50 }, { 51, 50 }, { 90, 50 } }, joins = { { 1, 2 }, { 3, 4 } }, pieces = { { 0, 2 }, { 1, 2 } } }),
	}, { made = "test", nodes = {}, paths = {}, boats = boats })
end
local function mesaLift(lift)
	return { { name = "Mesa Elevator", lift = lift, cycle = 30, stops = {
		{ continent = 0, wx = -500, wy = -505, arrive = 0, leave = 5, zone = 9, point = 3, piece = 1, yards = 5 },
		{ continent = 0, wx = -500, wy = -505, arrive = 15, leave = 20, zone = 9, point = 2, piece = 0, yards = 5 },
	} } }
end
local below, above = { continent = 0, wx = -500, wy = -100 }, { continent = 0, wx = -500, wy = -900 }
FG = liftWorld(mesaLift(true))
trip = FG.Travel(below, above, { speed = 7 })
check("a lift is part of a walk: taken without flying", kinds(trip) == "walk,lift,walk" and trip.steps[2].name == "Mesa Elevator", kinds(trip))
check("a lift ride is half a round's wait and the ride", trip and trip.steps[2] and trip.steps[2].wait == 15 and trip.steps[2].seconds == 10)
check("the walks go to the lift and on from it", trip and trip.steps[1].to == "Mesa Elevator" and math.abs(trip.steps[1].yards - 405) < 1 and trip.steps[3]
	and math.abs(trip.steps[3].yards - 395) < 1, trip and trip.steps[1].yards)
check("its seconds: the walks, the wait and the ride", trip and math.abs(trip.seconds - (405 / 7 + 15 + 10 + 395 / 7)) < 0.5, trip and trip.seconds)
trip = FG.Travel(above, below, { speed = 7 })
check("and down, the ride round the other way", kinds(trip) == "walk,lift,walk" and trip.steps[2].seconds == 30 - 20, kinds(trip))
check("a lift is taken with flying on too", kinds(FG.Travel(below, above, flying())) == "walk,lift,walk")
check("what is no lift is not taken walking", (function()
	local walked = liftWorld(mesaLift(nil)).Travel(below, above, { speed = 7 })
	return kinds(walked) == "walk", kinds(walked)
end)())
check("a lift at a waypoint the data has not is left out, no error", (function()
	local boats = mesaLift(true)
	boats[1].stops[1].zone = 99
	local ok, got = pcall(liftWorld(boats).Travel, below, above, { speed = 7 })
	return ok and kinds(got) == "walk", tostring(got)
end)())

-- The ground (hand-made: the lift's map again, with its ground) -------------------

-- The ground in cells of 10 yards, one row along the road (y 50 to 51):
-- west of the lift it is walked from the foot's waypoints (1 from x 5, 2
-- from x 30), east of it from the top's (3 from x 51, 4 from x 71); the
-- lift's own cell (x 50) has both floors.
local function groundRow(runs)
	local out = {}
	for _, r in ipairs(runs) do
		out[#out + 1] = var(r[1]) .. var(r[2])
	end
	return table.concat(out)
end
local liftRow = groundRow({ { 5, 0 }, { 25, 1 }, { 20, 2 }, { 1, 2 }, { 0, 3 }, { 20, 3 }, { 25, 4 } })
-- a zone's ground as its file has it: the rows one after another, and the
-- bytes before each (and before the end), three digits each
local function liftGround(rows)
	rows = rows or { liftRow }
	local starts, before = {}, 0
	for i = 1, #rows + 1 do
		starts[i] = enc(before, 3)
		before = before + #(rows[i] or "")
	end
	return { top = -500, left = 0, cell = 10, w = 96, at = table.concat(starts), runs = table.concat(rows) }
end
-- the lift's ground with some of it another value
local function liftGroundWith(changes)
	local g = liftGround()
	for k, v in pairs(changes) do
		g[k] = v
	end
	return g
end
local function groundWorld(ground)
	local zone = handZone({ pts = { { 10, 50 }, { 50, 50 }, { 51, 50 }, { 90, 50 } }, joins = { { 1, 2 }, { 3, 4 } }, pieces = { { 0, 2 }, { 1, 2 } } })
	zone.ground = ground
	return fresh({ [9] = zone }, { made = "test", nodes = {}, paths = {}, boats = mesaLift(true) })
end
-- the waypoints (their numbers on map 9) a list of keys names
local function numbers(keys)
	local out = {}
	for i, key in ipairs(keys) do
		out[i] = key - 9 * KEY
	end
	return table.concat(out, ",")
end
local GG = groundWorld(liftGround())
local function grounds(x, y) return numbers(GG.Ground(0, -y * 10, -x * 10)) end
check("the ground at a place: the waypoint it is walked from", grounds(47.5, 50.5) == "2", grounds(47.5, 50.5))
check("past the lift it is the top's", grounds(53.5, 50.5) == "3", grounds(53.5, 50.5))
check("a cell of two floors gives both", grounds(50.5, 50.5) == "2,3", grounds(50.5, 50.5))
check("a run's first and last cells", grounds(5.5, 50.5) == "1" and grounds(29.5, 50.5) == "1" and grounds(30.5, 50.5) == "2" and grounds(95.5, 50.5) == "4")
check("no ground where the zone has none", grounds(2.5, 50.5) == "" and grounds(47.5, 51.5) == "" and grounds(47.5, 49.5) == "" and grounds(96.5, 50.5) == "")
check("a row further down the map", (function()
	local g = groundWorld(liftGround({ "", "", groundRow({ { 40, 0 }, { 3, 4 } }) }))
	return numbers(g.Ground(0, -525, -415)) == "4" and numbers(g.Ground(0, -505, -415)) == "", numbers(g.Ground(0, -525, -415))
end)())
local function joins(g, x, y) return numbers((g.Nearest(0, -y * 10, -x * 10, 4))) end
check("a place joins its ground's waypoint and that one's neighbours", joins(GG, 47.5, 50.5) == "2,1" and joins(GG, 53.5, 50.5) == "3,4", joins(GG, 47.5, 50.5))
check("without ground: the nearest on the map, the other floor's too", joins(groundWorld(nil), 47.5, 50.5) == "2,3,1,4", joins(groundWorld(nil), 47.5, 50.5))
check("a place with no ground under it joins the nearest on the map", joins(GG, 47.5, 51.5) == "2,3,1,4" and joins(GG, 2.5, 50.5) == "1,2,3,4",
	joins(GG, 47.5, 51.5))
-- 25 yards from the foot's waypoint, 35 from the top's on the map
local atFoot, atTop = spot(47.5, 50.5), spot(53.5, 50.5)
trip = GG.Travel(atFoot, above, { speed = 7 })
check("from beside a lift's foot the lift is taken", kinds(trip) == "walk,lift,walk", kinds(trip))
check("the walk to it is on the foot's floor", trip and math.abs(trip.steps[1].yards - 30) < 1, trip and trip.steps[1].yards)
check("without the ground the ride was skipped", kinds(groundWorld(nil).Travel(atFoot, above, { speed = 7 })) == "walk")
check("from beside its top the lift is taken down", kinds(GG.Travel(atTop, below, { speed = 7 })) == "walk,lift,walk")
check("to a place beside its top the lift is taken", kinds(GG.Travel(below, atTop, { speed = 7 })) == "walk,lift,walk")
check("with flying on too", kinds(GG.Travel(atFoot, above, flying())) == "walk,lift,walk")
check("no walk alone joins the foot to the top", GG.Walk(atFoot, atTop) == nil and groundWorld(nil).Walk(atFoot, atTop) ~= nil)
check("ground the addon cannot read is passed over, no error", (function()
	local whole = liftGround()
	local bad = {
		-- runs that are no numbers, cut short, or with a byte past the digits
		liftGround({ "\1\2\3" }), liftGround({ liftRow:sub(1, 3) }), liftGround({ liftRow .. "\200" }),
		-- no runs, fewer than the rows' places say, places that are no digits, cut short, past the end, back to front
		liftGroundWith({ runs = 5 }), liftGroundWith({ runs = whole.runs:sub(1, 3) }), liftGroundWith({ at = 5 }), liftGroundWith({ at = "\1\2\3\4\5\6" }),
		liftGroundWith({ at = whole.at:sub(1, 4) }), liftGroundWith({ at = enc(900, 3) .. enc(950, 3) }), liftGroundWith({ at = enc(9, 3) .. enc(2, 3) }),
		-- the ground of the layout before (a string a row), no corner, no cell
		{ top = -500, left = 0, cell = 10, w = 96, rows = { liftRow } }, { at = whole.at, runs = whole.runs }, liftGroundWith({ cell = 0 }), liftGroundWith({ top = "a" }),
		"ground", 7,
	}
	for i, ground in ipairs(bad) do
		local g = groundWorld(ground)
		local ok, got = pcall(g.Travel, atFoot, above, { speed = 7 })
		if not ok or got == nil then return false, i .. ": " .. tostring(got) end
	end
	return true
end)())

-- A city under a zone's ground (hand-made: two maps, one over the other) ---------

-- Map 8, a zone: a road on its ground from West (10, 50) by the lift's top
-- (50, 50) to East (90, 50). Map 9, a city under it, as its file says: a
-- hall from (45, 50) to the lift's foot (55, 50), on a piece of the graph
-- of its own. The cells x 45 to 55 of the road's row have both floors, the
-- zone's ground and the city's; the row south of it has no ground at all.
-- With `beside`, map 9 is no city under the ground: two maps side by side
-- whose floors lie over each other, as at a lift between two zones.
local function cityZones(beside)
	local zone = handZone({ name = "Zone", pts = { { 10, 50 }, { 50, 50 }, { 90, 50 } }, joins = { { 1, 2 }, { 2, 3 } }, pieces = { { 0, 3 } } })
	zone.ground = liftGround({ groundRow({ { 5, 0 }, { 25, 1 }, { 40, 2 }, { 26, 3 } }) })
	local city = handZone({ name = "City", pts = { { 45, 50 }, { 55, 50 } }, joins = { { 1, 2 } }, pieces = { { 1, 2 } } })
	city.ground = liftGround({ groundRow({ { 45, 0 }, { 5, 1 }, { 6, 2 } }) })
	city.under = not beside or nil
	return { [8] = zone, [9] = city }
end
local function cityLift()
	return { { name = "City Elevator", lift = true, cycle = 30, stops = {
		{ continent = 0, wx = -500, wy = -550, arrive = 0, leave = 5, zone = 9, point = 2, piece = 1, yards = 0 },
		{ continent = 0, wx = -500, wy = -500, arrive = 15, leave = 20, zone = 8, point = 2, piece = 0, yards = 0 },
	} } }
end
local CG = fresh(cityZones(), { made = "test", nodes = {}, paths = {}, boats = cityLift() })
-- the waypoints a list of keys names, as map#number
local function named(keys)
	local out = {}
	for i, key in ipairs(keys) do
		out[i] = math.floor(key / KEY) .. "#" .. key % KEY
	end
	return table.concat(out, ",")
end
local function cityJoins(x, y, map) return named((CG.Nearest(0, -y * 10, -x * 10, 4, nil, map))) end
check("over a city the ground has two floors, a map's each", named(CG.Ground(0, -505, -505)) == "8#2,9#2", named(CG.Ground(0, -505, -505)))
check("a place without a map joins both floors", cityJoins(50.5, 50.5) == "8#2,9#2,9#1,8#3", cityJoins(50.5, 50.5))
check("a place on the city's map joins the city's floor only", cityJoins(50.5, 50.5, 9) == "9#2,9#1", cityJoins(50.5, 50.5, 9))
check("a place on the zone's map over the city joins the zone's ground only", cityJoins(50.5, 50.5, 8) == "8#2,8#3,8#1", cityJoins(50.5, 50.5, 8))
check("a place on any other map over the city joins the ground too, not the city's floor", cityJoins(50.5, 50.5, 7) == "8#2,8#3,8#1", cityJoins(50.5, 50.5, 7))
check("a place on the city's map with only the zone's ground under it joins the city's waypoints near", cityJoins(35.5, 50.5, 9) == "9#1,9#2", cityJoins(35.5, 50.5, 9))
check("out of the city's reach it is on the ground found there", cityJoins(10.5, 50.5, 9) == "8#1,8#2", cityJoins(10.5, 50.5, 9))
check("a place on the zone's map where the zone has ground alone is on it", cityJoins(35.5, 50.5, 8) == "8#2,8#1,8#3", cityJoins(35.5, 50.5, 8))
check("with no ground under it, a place on the city's map joins the city's waypoints", cityJoins(50.5, 51.5, 9) == "9#2,9#1", cityJoins(50.5, 51.5, 9))
check("and one on the zone's map the zone's", cityJoins(50.5, 51.5, 8) == "8#2,8#3,8#1", cityJoins(50.5, 51.5, 8))
check("without a map the nearest of every map, as before", cityJoins(50.5, 51.5) == "8#2,9#2,9#1,8#3", cityJoins(50.5, 51.5))
check("its own map's are passed over when none is near: any map's then", cityJoins(10.5, 51.5, 9) == cityJoins(10.5, 51.5) and cityJoins(10.5, 51.5):find("^8#1") ~= nil,
	cityJoins(10.5, 51.5, 9))
check("floors of two maps side by side are not told apart by the map: both joined, on either map", (function()
	local g = fresh(cityZones(true), { made = "test", nodes = {}, paths = {}, boats = cityLift() })
	local function on(x, y, map) return named((g.Nearest(0, -y * 10, -x * 10, 4, nil, map))) end
	return on(50.5, 50.5, 9) == on(50.5, 50.5) and on(50.5, 50.5, 8) == on(50.5, 50.5) and on(50.5, 50.5):find("8#2", 1, true) ~= nil
		and on(50.5, 50.5):find("9#2", 1, true) ~= nil and on(50.5, 51.5, 9) == on(50.5, 51.5) and on(35.5, 50.5, 9) == on(35.5, 50.5), on(50.5, 50.5, 9)
end)())
-- Rooms over the city (hand-made). The game puts a room at the lift's top
-- on the city's map too, and gives no height: the subzone it names there
-- tells, where the city's file names it. The rooms are a floor of their
-- own, 100009: no zone map's number. Map 8's file keeps them, as its
-- waypoints 4 (48, 50) and 5 (52, 50, the lift's top), and they lead out
-- east to 3; the zone's ground lies right over them (2: a hill no one gets
-- onto from the rooms but by 3) and the city's hall under them.
local ROOMS = 100009
local function roomsZones(above)
	local zone = handZone({ name = "Zone", pts = { { 10, 50 }, { 50, 50 }, { 90, 50 }, { 48, 50 }, { 52, 50 } },
		joins = { { 1, 2 }, { 2, 3 }, { 3, 5 }, { 4, 5 } }, pieces = { { 0, 5 } } })
	-- x 45 to 56: the rooms and the hill over them, both floors
	zone.ground = liftGround({ groundRow({ { 5, 0 }, { 25, 1 }, { 15, 2 }, { 5, 4 }, { 0, 2 }, { 6, 5 }, { 0, 2 }, { 14, 2 }, { 26, 3 } }) })
	zone.owners = var(3) .. var(2) .. var(ROOMS)
	local city = handZone({ name = "City", pts = { { 45, 50 }, { 55, 50 } }, joins = { { 1, 2 } }, pieces = { { 1, 2 } } })
	city.ground = liftGround({ groundRow({ { 45, 0 }, { 5, 1 }, { 6, 2 } }) })
	city.under = true
	if above == nil then
		above = { ["Upper Hall"] = ROOMS }
	end
	city.above = above or nil
	return { [8] = zone, [9] = city }
end
local function roomsLift()
	return { { name = "City Elevator", lift = true, cycle = 30, stops = {
		{ continent = 0, wx = -500, wy = -550, arrive = 0, leave = 5, zone = 9, point = 2, piece = 1, yards = 0 },
		{ continent = 0, wx = -500, wy = -520, arrive = 15, leave = 20, zone = 8, point = 5, piece = 0, yards = 0 },
	} } }
end
local function roomsWorld(above) return fresh(roomsZones(above), { made = "test", nodes = {}, paths = {}, boats = roomsLift() }) end
local RG = roomsWorld()
local function roomsJoins(g, x, y, map) return named((g.Nearest(0, -y * 10, -x * 10, 4, nil, map))) end
check("the rooms' waypoints are the rooms', the hill over them the zone's", RG.OwnerOf(8 * KEY + 4) == ROOMS and RG.OwnerOf(8 * KEY + 5) == ROOMS and RG.OwnerOf(8 * KEY + 2) == 8,
	RG.OwnerOf(8 * KEY + 4))
check("on the city's map a subzone its file names is the rooms over it", RG.MapOf(9, "Upper Hall") == ROOMS, RG.MapOf(9, "Upper Hall"))
check("any other subzone, or none, is the city's own floor", RG.MapOf(9, "Hall") == 9 and RG.MapOf(9, "") == 9 and RG.MapOf(9) == 9)
check("a map on the ground, or one without data, is itself", RG.MapOf(8, "Upper Hall") == 8 and RG.MapOf(7, "Upper Hall") == 7)
-- 8#3 is no floor under the place: the rooms' way out leads to it (a waypoint's neighbours are joined with it)
check("a place in the rooms joins the rooms' floor and what it leads to: not the hill over it, not the city under it",
	roomsJoins(RG, 50.5, 50.5, RG.MapOf(9, "Upper Hall")) == "8#5,8#4,8#3", roomsJoins(RG, 50.5, 50.5, RG.MapOf(9, "Upper Hall")))
check("one in another subzone of the city's map the city's floor", roomsJoins(RG, 50.5, 50.5, RG.MapOf(9, "Hall")) == "9#2,9#1", roomsJoins(RG, 50.5, 50.5, 9))
check("a place on the zone's map there is on the hill or in the rooms: both joined, the city's floor not", (function()
	local on = roomsJoins(RG, 50.5, 50.5, 8)
	return on:find("8#2", 1, true) ~= nil and on:find("8#5", 1, true) ~= nil and on:find("9#", 1, true) == nil, on
end)())
check("a place in the rooms with none of their floor under it (a lift's car) joins their waypoints near", roomsJoins(RG, 40.5, 50.5, ROOMS) == "8#4,8#5",
	roomsJoins(RG, 40.5, 50.5, ROOMS))
check("with no ground under it at all too", roomsJoins(RG, 50.5, 51.5, ROOMS) == "8#5,8#4", roomsJoins(RG, 50.5, 51.5, ROOMS))
check("out of the rooms' reach it is on the ground found there", roomsJoins(RG, 10.5, 50.5, ROOMS) == "8#1,8#2", roomsJoins(RG, 10.5, 50.5, ROOMS))
do
	local out = { continent = 0, wx = -500, wy = -100, map = 8 } -- West, on the zone's map
	local function from(g, sub) return { continent = 0, wx = -505, wy = -505, map = g.MapOf(9, sub) } end
	local up, down = RG.Travel(from(RG, "Upper Hall"), out, { speed = 7 }), RG.Travel(from(RG, "Hall"), out, { speed = 7 })
	-- from the rooms: to 5, east to 3 and back west over the hill: 5 + 380 + 400 + 400 yards; no straight 400 from the hill's 2
	check("a walk from the rooms goes out by the rooms' own way, no lift", kinds(up) == "walk" and up.yards > 1100, kinds(up) .. ", " .. tostring(up and up.yards))
	check("one from the city under them takes the lift up into the rooms first", kinds(down) == "walk,lift,walk" and down.yards > 1100, kinds(down))
	local old = roomsWorld({ ["Upper Hall"] = 8 }) -- data that names the zone's map, not rooms: as a place on that map
	check("a subzone named as a zone map's ground is a place on that map", old.MapOf(9, "Upper Hall") == 8
		and roomsJoins(old, 50.5, 50.5, old.MapOf(9, "Upper Hall")) == roomsJoins(old, 50.5, 50.5, 8), roomsJoins(old, 50.5, 50.5, 8))
	local none = roomsWorld(false)
	check("a floor no file names is no rooms: a place on it is on the ground found there, no error", none.MapOf(9, "Upper Hall") == 9
		and roomsJoins(none, 50.5, 50.5, ROOMS) == roomsJoins(none, 50.5, 50.5, 7), roomsJoins(none, 50.5, 50.5, ROOMS))
end
check("subzones named in a way that cannot be read name nothing", (function()
	local function with(above)
		local g = roomsWorld(above)
		return g.MapOf(9, "Upper Hall"), roomsJoins(g, 50.5, 50.5, g.MapOf(9, "Upper Hall"))
	end
	local city = "9#2,9#1"
	for i, above in ipairs({ "Upper Hall", { ["Upper Hall"] = "100009" }, 8, { ["Upper Hall"] = {} } }) do
		local map, joins = with(above)
		if map ~= 9 or joins ~= city then
			return false, i .. ": " .. tostring(map) .. " " .. joins
		end
	end
	return (with({ ["Upper Hall"] = ROOMS })) == ROOMS
end)())
-- Undercity's lifts, as seen in game 2026-12-11 at the west one: Undercity's
-- map at its foot (world 1596.0, 306.9), in the car (1596.3, 291.7) and in
-- the room at its top (1596.4, 277.3) alike; "Trade Quarter" at the foot,
-- "Ruins of Lordaeron" in the car and at the top.
do
	local UNDERCITY, TIRISFAL = 1458, 1420
	local RUINS = 100000 + UNDERCITY
	local function at(wx, wy, sub)
		local map = G.MapOf(UNDERCITY, sub)
		local keys, dist = G.Nearest(0, wx, wy, 4, nil, map)
		return { continent = 0, wx = wx, wy = wy, map = map }, keys[1] and G.OwnerOf(keys[1]), dist[1]
	end
	local top, topLand, topYards = at(1596.4, 277.3, "Ruins of Lordaeron")
	local car, carLand, carYards = at(1596.3, 291.7, "Ruins of Lordaeron")
	local foot, footLand, footYards = at(1596.0, 306.9, "Trade Quarter")
	check("Undercity's file names the Ruins of Lordaeron as the rooms over it", G.MapOf(UNDERCITY, "Ruins of Lordaeron") == RUINS and G.MapOf(UNDERCITY, "Trade Quarter") == UNDERCITY,
		G.MapOf(UNDERCITY, "Ruins of Lordaeron"))
	check("at the top of Undercity's lift a walk starts in the Ruins' rooms", topLand == RUINS and topYards < 15, tostring(topLand) .. ", " .. tostring(topYards) .. " yd")
	check("in its car too, not on the hill over the shaft", carLand == RUINS and carYards < 15, tostring(carLand) .. ", " .. tostring(carYards) .. " yd")
	check("at its foot on the city's floor", footLand == UNDERCITY and footYards < 20, tostring(footLand) .. ", " .. tostring(footYards) .. " yd")
	-- every place within 15 yards of each lift's upper halt (5 yards apart, walls and all), as the game names them there
	local places, off = 0, {}
	for _, boat in ipairs(fd.flights.boats) do
		for _, st in ipairs(boat.lift and boat.stops or {}) do
			if st.zone == TIRISFAL and G.OwnerOf(st.zone * KEY + st.point) == RUINS then
				for dx = -15, 15, 5 do
					for dy = -15, 15, 5 do
						if dx * dx + dy * dy <= 225 then
							local _, land = at(st.wx + dx, st.wy + dy, "Ruins of Lordaeron")
							places = places + 1
							if land ~= RUINS then
								off[#off + 1] = string.format("%.0f, %.0f: %s", st.wx + dx, st.wy + dy, tostring(land))
							end
						end
					end
				end
			end
		end
	end
	check("round all three lifts' tops every place the game names so starts in the rooms", places == 3 * 29 and #off == 0, places .. " places, off: " .. table.concat(off, "; "))
	local brill = place(TIRISFAL, 0.61, 0.52)
	local function lifts(trip)
		local n = 0
		for _, st in ipairs(trip and trip.steps or {}) do
			if st.kind == "lift" then n = n + 1 end
		end
		return trip and n
	end
	local up, ride, down = G.Travel(top, brill, { speed = 7 }), G.Travel(car, brill, { speed = 7 }), G.Travel(foot, brill, { speed = 7 })
	check("from the top the walk to Brill takes no lift", lifts(up) == 0 and kinds(up) == "walk", kinds(up))
	check("from the car it is the same walk, within the room's 20 yards", lifts(ride) == 0 and kinds(ride) == "walk" and up and ride and math.abs(up.yards - ride.yards) < 20,
		kinds(ride) .. ", " .. tostring(up and up.yards) .. " and " .. tostring(ride and ride.yards))
	check("from the foot it takes the lift", lifts(down) == 1 and kinds(down) == "walk,lift,walk", kinds(down))
	G.Forget()
end
local west = { continent = 0, wx = -500, wy = -100, map = 8 }
local function inCity(map) return { continent = 0, wx = -505, wy = -505, map = map } end
trip = CG.Travel(inCity(9), west, { speed = 7 })
check("from a place in the city the walk starts on the city's floor: its lift is taken", kinds(trip) == "walk,lift,walk" and trip.steps[2].name == "City Elevator", kinds(trip))
check("its first walk is in the city, to the lift's foot", trip and trip.steps[1] and trip.steps[1].points and math.abs(trip.steps[1].points[#trip.steps[1].points] + 550) < 1,
	trip and trip.steps[1] and trip.steps[1].points and trip.steps[1].points[#trip.steps[1].points])
check("without the map it started on the ground over the city", kinds(CG.Travel(inCity(nil), west, { speed = 7 })) == "walk")
check("from the same spot on the zone's map it is a walk on the ground", kinds(CG.Travel(inCity(8), west, { speed = 7 })) == "walk")
check("to a place in the city the lift is taken down", kinds(CG.Travel(west, inCity(9), { speed = 7 })) == "walk,lift,walk")
check("with flying on too", kinds(CG.Travel(inCity(9), west, flying())) == "walk,lift,walk")
check("a walk alone from the city finds none up, and says so", CG.Walk(inCity(9), west) == nil and CG.Walk(inCity(8), west) ~= nil)

-- Whose land a waypoint stands on: a map's file may keep a neighbour's. Here
-- the zone's file (map 8) keeps the city's hall too, as waypoints 4 and 5 on
-- the city's land (map 9); the city's own file has no waypoints.
local function keptZone(owners)
	local zone = handZone({ name = "Zone", pts = { { 10, 50 }, { 50, 50 }, { 90, 50 }, { 45, 50 }, { 55, 50 } }, joins = { { 1, 2 }, { 2, 3 }, { 4, 5 } },
		pieces = { { 0, 3 }, { 1, 2 } } })
	zone.ground = liftGround({ groundRow({ { 5, 0 }, { 25, 1 }, { 15, 2 }, { 5, 2 }, { 0, 4 }, { 6, 2 }, { 0, 5 }, { 14, 2 }, { 26, 3 } }) })
	zone.owners = owners
	-- the city's own file: no waypoints of its own, and that it lies under the ground
	local city = { name = "City", made = "test", continent = 0, under = true }
	return fresh({ [8] = zone, [9] = city }, { made = "test", nodes = {}, paths = {}, boats = {} })
end
local hallOwners = var(3) .. var(2) .. var(9) -- pass over three waypoints, two on map 9's land
local KG = keptZone(hallOwners)
local function keptJoins(g, map) return named((g.Nearest(0, -505, -505, 4, nil, map))) end
check("a waypoint's owner: its file's map, or the map the file names", KG.OwnerOf(8 * KEY + 1) == 8 and KG.OwnerOf(8 * KEY + 3) == 8 and KG.OwnerOf(8 * KEY + 4) == 9
	and KG.OwnerOf(8 * KEY + 5) == 9, KG.OwnerOf(8 * KEY + 4))
check("a place on the city's map joins the city's floor in the zone's file", keptJoins(KG, 9) == "8#5,8#4", keptJoins(KG, 9))
check("a place on the zone's map joins the zone's ground there", keptJoins(KG, 8) == "8#2,8#3,8#1", keptJoins(KG, 8))
check("with no ground under it too: the waypoints on its map's land", named((KG.Nearest(0, -515, -505, 4, nil, 9))) == "8#5,8#4", named((KG.Nearest(0, -515, -505, 4, nil, 9))))
check("two floors that are both the map's land are both joined: a lift's foot kept by the zone around", (function()
	-- the zone's file keeps the foot (its waypoint 2) on the city's land; the top is in the city's own file
	local zones = cityZones()
	zones[8].owners = var(1) .. var(1) .. var(9)
	local g = fresh(zones, { made = "test", nodes = {}, paths = {}, boats = cityLift() })
	local on, without = named((g.Nearest(0, -505, -505, 4, nil, 9))), named((g.Nearest(0, -505, -505, 4)))
	return g.OwnerOf(8 * KEY + 2) == 9 and on == without and on:find("8#2", 1, true) ~= nil and on:find("9#2", 1, true) ~= nil, on
end)())
check("no one's land is no map's", (function()
	local g = keptZone(var(3) .. var(2) .. var(0))
	return g.OwnerOf(8 * KEY + 4) == 0 and keptJoins(g, 9) == keptJoins(g), keptJoins(g, 9)
end)())
check("owners the addon cannot read count as none, no error", (function()
	local whole = keptJoins(keptZone(nil))
	-- no numbers, cut short, a run of no waypoints, runs past what a zone can hold, not a string
	for i, owners in ipairs({ "\1\2\3", hallOwners:sub(1, 2), var(3) .. var(0) .. var(9), var(3) .. var(70000) .. var(9), hallOwners .. "\200", 5, {} }) do
		local g = keptZone(owners)
		local ok, got = pcall(keptJoins, g, 9)
		if not ok or got ~= whole or g.OwnerOf(8 * KEY + 4) ~= 8 then return false, i .. ": " .. tostring(got) end
	end
	return true
end)())

-- Farming --------------------------------------------------------------------

-- The same cases as wow-forever-data's TestYield.
local rule = { respawn = 120, occupied = 1, speed = 7, gather = 3 }
local function close(a, b) return math.abs(a - b) < 1e-9 end
local lap, hour = G.Yield(rule, 630, 0, 10)
check("yield: a lap as long as the respawn", close(lap, 120) and close(hour, 300), lap .. " " .. hour)
lap, hour = G.Yield(rule, 1470, 0, 10)
check("yield: a longer lap", close(lap, 240) and close(hour, 150), lap .. " " .. hour)
lap, hour = G.Yield(rule, 210, 0, 10)
check("yield: a shorter lap finds only part back", close(lap, 60) and close(hour, 300), lap .. " " .. hour)
lap, hour = G.Yield({ respawn = 120, occupied = 0.25, speed = 7, gather = 3 }, 735, 280, 20)
check("yield: a quarter of the spots up", close(lap, 130) and close(hour, 5 * 3600 / 130), lap .. " " .. hour)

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
-- Distances that differ there and back: shortening a loop went on for ever
-- (found 2026-12-22; it would freeze the game).
do
	local seed = 7
	local function rnd() -- the same numbers on every machine
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end
	local ended, whole = 0, true
	for _ = 1, 20 do
		local far, some = {}, {}
		for a = 1, 24 do
			far[a], some[a] = {}, { nodes = 2, detour = 10 }
			for b = 1, 24 do
				far[a][b] = a == b and 0 or 100 + 800 * rnd()
			end
		end
		debug.sethook(function() error("does not end", 0) end, "", 2e7)
		local ok, found = pcall(G.Loops, far, some, { respawn = 600, occupied = 0.5, speed = 7, gather = 4 }, 1)
		debug.sethook()
		if ok then
			ended = ended + 1
			local seen = {}
			for _, stop in ipairs(found[1].stops) do
				whole = whole and not seen[stop]
				seen[stop] = true
			end
		end
	end
	check("farming loops end where the distances differ there and back", ended == 20, ended .. " of 20 ended")
	check("... each stop in them once", whole)
end

local loops = G.Loops(d, stops, rule, 2)
local ring = {}
for _, s in ipairs(loops[1] and loops[1].stops or {}) do ring[s] = true end
check("loops: the ring first", (function()
	for k = 1, 8 do if not ring[k] then return false end end
	for k = 9, 12 do if ring[k] then return false end end
	return true
end)())
-- stops' distances over the graph: two stops 800 yards apart, each among
-- four waypoints, the walk between them 1,000 yards
check("stops' distances are walked over the graph, as far as the reach", (function()
	local g = fresh({ [7] = handZone({ pts = { { 10, 10 }, { 11, 10 }, { 10, 11 }, { 11, 11 }, { 90, 10 }, { 91, 10 }, { 90, 11 }, { 91, 11 } },
		joins = { { 1, 2 }, { 1, 3 }, { 1, 4 }, { 1, 5, over = 200 }, { 5, 6 }, { 5, 7 }, { 5, 8 } } }) })
	local dd = g.StopDistances({ spot(10, 10), spot(90, 10) }, 1500)
	local short = g.StopDistances({ spot(10, 10), spot(90, 10) }, 900)
	return math.abs(dd[1][2] - 1000) < 0.2 and math.abs(dd[2][1] - 1000) < 0.2 and dd[1][1] == 0 and short[1][2] == nil, dd[1][2]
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

-- Each frame a job may work BUDGET seconds (3 ms) and stops at its next
-- pause; the stand-in clock is the real one. slowest is the longest frame's
-- work so far, in milliseconds.
-- With FOREVERWALK_SLOW set, where the work was at the end of the longest
-- stretch between two looks at the clock is printed.
local slowest, slowestOf = 0, ""
local stretch, stretchAt, lastLook = 0, "", nil
local function frames_until_done(max, what)
	local n = 0
	local realClock = os.clock
	lastLook = nil
	debugprofilestop = function()
		local t = realClock() * 1000
		if lastLook and t - lastLook > stretch and os.getenv("FOREVERWALK_SLOW") then
			stretch, stretchAt = t - lastLook, (what or "") .. "\n" .. debug.traceback(coroutine.running() or "", 2)
		end
		lastLook = t
		return t
	end
	while runner.shown and n < max do
		n = n + 1
		local start = realClock()
		runner.scripts.OnUpdate(runner)
		local ms = (realClock() - start) * 1000
		if ms > slowest then slowest, slowestOf = ms, what or "" end
	end
	return n
end

G.Forget()
said = {}
SlashCmdList.FOREVERWALK("74.1 31.2")
local n = frames_until_done(10000, "/walk in Arathi")
check("/walk x y works over several frames", n > 1 and not runner.shown, n)
local drawing = ns.Drawing()
check("/walk draws a route", drawing and #drawing.paths == 1 and drawing.paths[1].continent == 0 and #drawing.paths[1].points > 20)
local leg = ns.LegOn(ARATHI)
check("it lies on Arathi's map", leg and leg.map == ARATHI and #leg.paths == 1 and #leg.paths[1].points > 20
	and math.abs(leg.paths[1].points[1] - 0.458) < 1e-6 and math.abs(leg.paths[1].points[2] - 0.463) < 1e-6)
check("/walk says how far", said[#said] and said[#said]:find("yards to Arathi Highlands 74.1, 31.2") ~= nil, said[#said])
check("the zones decoded for it are let go to a few", G.Decoded() <= 6, G.Decoded())

ns.RefreshWorldMap()
local mapLayer
for _, f in ipairs(frames) do
	if f.parent == canvas then mapLayer = f end
end
check("drawn on the world map while it shows Arathi", mapLayer.shown and shownDots(mapLayer) > 20, shownDots(mapLayer))
check("the line's layer is over the map's explored-area art and fog", mapLayer.level > PIN_LEVELS.PIN_FRAME_LEVEL_MAP_EXPLORATION
	and mapLayer.level > PIN_LEVELS.PIN_FRAME_LEVEL_FOG_OF_WAR, mapLayer.level)
for name, manager in pairs({
	["no pin levels"] = function() return nil end,
	["pin levels that raise"] = function() error("no") end,
	["a pin level that is no number"] = function() return { GetValidFrameLevel = function() return "high" end } end,
}) do
	local real = WorldMapFrame.GetPinFrameLevelsManager
	WorldMapFrame.GetPinFrameLevelsManager = manager
	local ok, err = pcall(WorldMapFrame.scripts.OnShow, WorldMapFrame)
	check("a map with " .. name .. " still gets the line, no error", ok and mapLayer.shown and shownDots(mapLayer) > 20
		and mapLayer.level == canvas:GetFrameLevel() + 2, ok and mapLayer.level or err)
	WorldMapFrame.GetPinFrameLevelsManager = real
end
WorldMapFrame.scripts.OnShow(WorldMapFrame)
shownMap = 1416
ns.RefreshWorldMap()
check("not drawn on a map without walk data", not mapLayer.shown)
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
pin = { uiMapID = ARATHI, position = { x = 0.25, y = 0.30 } }
SlashCmdList.FOREVERWALK("")
frames_until_done(10000, "/walk to a pin in Arathi")
check("/walk to the map pin", said[#said] and said[#said]:find("yards to Arathi Highlands 25.0, 30.0") ~= nil, said[#said])

-- Following the pin: after /walk, a pin that moves (a guide's next goal)
-- gets the route made again, quietly, once it has stayed put a second.
do
	local timers, waits = {}, {}
	C_Timer = { After = function(seconds, fn) timers[#timers + 1] = fn; waits[#waits + 1] = seconds end }
	local function due()
		local list = timers
		timers = {}
		for _, fn in ipairs(list) do fn() end
	end
	local function moved(x, y)
		pin = x and { uiMapID = ARATHI, position = { x = x, y = y } } or nil
		events.scripts.OnEvent(events, "USER_WAYPOINT_UPDATED")
	end
	-- where the drawn route ends on Arathi's map
	local function endsNear(x, y)
		local leg = ns.LegOn(ARATHI)
		local pts = leg and leg.paths[#leg.paths] and leg.paths[#leg.paths].points
		if not pts then return false, "no route" end
		local ex, ey = pts[#pts - 1], pts[#pts]
		return math.abs(ex - x) < 0.03 and math.abs(ey - y) < 0.03, string.format("%.3f, %.3f", ex, ey)
	end
	local asked = 0
	local getPin = C_Map.GetUserWaypoint
	C_Map.GetUserWaypoint = function() asked = asked + 1; return pin end

	check("following: on after /walk to the pin, said once", ForeverWalkCharDB.follow == true
		and said[#said - 1] and said[#said - 1]:find("follows your map pin", 1, true) ~= nil, said[#said - 1])
	local before = #said
	moved(0.741, 0.312)
	check("following: nothing until the pin has stayed put", not runner.shown and #timers == 1 and waits[#waits] == 1, #timers)
	due()
	frames_until_done(10000, "following the pin")
	check("following: the route goes to the pin's new place", endsNear(0.741, 0.312))
	check("following: quietly", #said == before, said[#said])

	moved(0.30, 0.35)
	asked = 0
	due()
	local once = asked
	frames_until_done(10000, "following the pin")
	moved(0.25, 0.30)
	moved(0.741, 0.312)
	asked = 0
	due()
	check("following: of quick moves only the last is followed", asked == once and #timers == 0, asked .. " vs " .. once)
	frames_until_done(10000, "following the pin")
	check("following: to the last move's place", endsNear(0.741, 0.312))
	moved(0.30, 0.35)
	due()
	frames_until_done(10000, "following the pin")
	moved(0.30, 0.35)
	due()
	check("following: a pin set again where it was makes no new route", not runner.shown)
	moved(nil)
	due()
	check("following: no pin, no route", ns.Drawing() == nil)
	moved(0.741, 0.312)
	due()
	frames_until_done(10000, "following the pin")
	check("following: a new pin after none gets its route", endsNear(0.741, 0.312))

	-- a pin the routes cannot reach takes the old route away, quietly
	before = #said
	pin = { uiMapID = 9999, position = { x = 0.5, y = 0.5 } }
	events.scripts.OnEvent(events, "USER_WAYPOINT_UPDATED")
	due()
	frames_until_done(10000, "following a pin without walk data")
	check("following: no route there, the old one goes, nothing said", ns.Drawing() == nil and #said == before, said[#said])

	-- a reload keeps it: the route is made again at login
	moved(0.741, 0.312)
	timers = {}
	ForeverWalkCharDB.follow = true
	events.scripts.OnEvent(events, "ADDON_LOADED", "ForeverWalk")
	events.scripts.OnEvent(events, "PLAYER_LOGIN")
	due()
	frames_until_done(10000, "following after a reload")
	check("following: after a reload the route is made again", endsNear(0.741, 0.312))
	ForeverWalkCharDB.follow = "yes"
	events.scripts.OnEvent(events, "ADDON_LOADED", "ForeverWalk")
	check("following: a saved value that is no choice is dropped", ForeverWalkCharDB.follow == nil)

	-- what ends it
	SlashCmdList.FOREVERWALK("nofly")
	frames_until_done(10000)
	check("following: /walk nofly follows walking all the way", ForeverWalkCharDB.follow == false)
	SlashCmdList.FOREVERWALK("clear")
	moved(0.30, 0.35)
	check("following: /walk clear ends it", ForeverWalkCharDB.follow == nil and #timers == 0 and ns.Drawing() == nil)
	SlashCmdList.FOREVERWALK("")
	frames_until_done(10000)
	SlashCmdList.FOREVERWALK("74.1 31.2")
	frames_until_done(10000)
	check("following: /walk x y ends it", ForeverWalkCharDB.follow == nil)
	SlashCmdList.FOREVERWALK("")
	frames_until_done(10000)
	SlashCmdList.FOREVERWALKFARM("Iron Deposit")
	frames_until_done(100000)
	check("following: a farming loop ends it", ForeverWalkCharDB.follow == nil)
	SlashCmdList.FOREVERWALK("")
	frames_until_done(10000)
	SlashCmdList.FOREVERWALKFARM("clear")
	check("following: /farm clear ends it", ForeverWalkCharDB.follow == nil)
	pin = nil
	SlashCmdList.FOREVERWALK("")
	check("following: /walk with no pin starts nothing", ForeverWalkCharDB.follow == nil)

	C_Map.GetUserWaypoint = getPin
	C_Timer = nil
	pin = { uiMapID = ARATHI, position = { x = 0.25, y = 0.30 } }
end

-- the places /walk searches between carry their maps: the player's and the pin's
do
	local travel, seen = G.Travel, {}
	G.Travel = function(from, to, o)
		seen[#seen + 1] = { from.map, to.map }
		return travel(from, to, o)
	end
	pin = { uiMapID = HILLSBRAD, position = { x = 0.9, y = 0.3 } }
	SlashCmdList.FOREVERWALK("nofly")
	frames_until_done(100000, "/walk to a pin in Hillsbrad")
	G.Travel = travel
	check("/walk joins the player by the map they are on and the pin by its own", seen[1] and seen[1][1] == ARATHI and seen[1][2] == HILLSBRAD,
		seen[1] and (tostring(seen[1][1]) .. " to " .. tostring(seen[1][2])))
	-- the player's map made to name a subzone as another map's ground, as Undercity's file does
	local function fromOn(sub)
		seen = {}
		G.Travel = function(from, to, o)
			seen[#seen + 1] = { from.map, to.map }
			return travel(from, to, o)
		end
		subzone = sub
		SlashCmdList.FOREVERWALK("nofly")
		frames_until_done(100000, "/walk to a pin in Hillsbrad")
		G.Travel, subzone = travel, ""
		return seen[1] and seen[1][1]
	end
	fd.walk[ARATHI].above = { ["Ruins of Lordaeron"] = HILLSBRAD }
	local inRuins, inQuarter = fromOn("Ruins of Lordaeron"), fromOn("Trade Quarter")
	fd.walk[ARATHI].above = nil
	check("/walk takes the player's floor from the subzone the game names, where the map's file names one", inRuins == HILLSBRAD and inQuarter == ARATHI,
		tostring(inRuins) .. ", " .. tostring(inQuarter))
	pin = { uiMapID = ARATHI, position = { x = 0.25, y = 0.30 } }
end

-- a pin on another map than a zone's: Arathi 50, 50 lies in no other zone's box
do
	local b, e = BOXES[ARATHI], OTHER_BOXES[EASTERN]
	local wx, wy = b[2] - 0.5 * (b[2] - b[1]), b[4] - 0.5 * (b[4] - b[3])
	said = {}
	pin = { uiMapID = EASTERN, position = { x = (e[4] - wy) / (e[4] - e[3]), y = (e[2] - wx) / (e[2] - e[1]) } }
	SlashCmdList.FOREVERWALK("")
	frames_until_done(10000, "/walk to a pin on the continent's map")
	check("/walk to a pin set on the continent's map goes to the zone under it",
		said[#said] and said[#said]:find("yards to Arathi Highlands 50.0, 50.0") ~= nil, said[#said])
	said = {}
	pin = { uiMapID = INSET, position = { x = 0.5, y = 0.5 } }
	SlashCmdList.FOREVERWALK("")
	frames_until_done(10000, "/walk to a pin on a map without walk data")
	check("/walk to a pin on a map without walk data goes to its place on this zone's",
		said[#said] and said[#said]:find("yards to Arathi Highlands 50.0, 50.0") ~= nil, said[#said])
end
for name, place in pairs({
	["no place"] = false, ["a place without x and y"] = {}, ["a place that is no table"] = 7,
	["x and y that are no numbers"] = { x = "a", y = "b" },
	["only the method, as this test's pin had before"] = { GetXY = function() return 0.25, 0.30 end },
}) do
	said = {}
	pin = { uiMapID = ARATHI, position = place or nil }
	local ok, err = pcall(SlashCmdList.FOREVERWALK, "")
	frames_until_done(10000)
	check("a pin with " .. name .. " is no pin, no error", ok and #said == 1 and said[1]:find("map pin") ~= nil, ok and said[1] or err)
end

said = {}
pin = { uiMapID = WETLANDS, position = { x = 0.107, y = 0.609 } }
SlashCmdList.FOREVERWALK("nofly")
frames_until_done(100000, "/walk nofly to Menethil")
drawing = ns.Drawing()
check("/walk to a pin in the next zone draws one line", drawing and #drawing.paths == 1 and #drawing.paths[1].points > 100, said[#said])
check("/walk says the zones it goes through", said[#said] and said[#said]:find("through Arathi Highlands, Wetlands") ~= nil, said[#said])
check("the line lies on both maps", ns.LegOn(ARATHI) ~= nil and ns.LegOn(WETLANDS) ~= nil)
check("and not on a map of another continent", (function()
	for id, raw in pairs(fd.walk) do
		if raw.continent ~= 0 then return ns.LegOn(id) == nil end
	end
	return true -- no other continent in this data
end)())
check("a map's part of the line is the part on it, with a little over its edge", (function()
	local on = ns.LegOn(WETLANDS)
	local all, inside = 0, 0
	for _, path in ipairs(on.paths) do
		local p = path.points
		for i = 1, #p - 1, 2 do
			all = all + 1
			if p[i] >= -0.1 and p[i] <= 1.1 and p[i + 1] >= -0.15 and p[i + 1] <= 1.15 then inside = inside + 1 end
		end
	end
	return all > 20 and all < #drawing.paths[1].points / 2 and inside >= all - 2 * #on.paths, all .. " points, " .. inside .. " on it"
end)())
shownMap = WETLANDS
ns.RefreshWorldMap()
check("the Wetlands' part on the Wetlands' map", mapLayer.shown and shownDots(mapLayer) > 20, shownDots(mapLayer))
shownMap = ARATHI
miniLayer.scripts.OnUpdate(miniLayer, 1)
check("the minimap shows the part on the map the player is on", shownDots(miniLayer) > 0, shownDots(miniLayer))

-- Flying: Refuge Pointe to Menethil is 4,200 yards on foot, a flight of
-- 3,388 yards from the flight master you stand by (Flights.lua)
said = {}
SlashCmdList.FOREVERWALK("")
frames_until_done(100000, "/walk to Menethil")
check("/walk flies when that is quicker", said[#said] and said[#said]:find("fly to Menethil Harbor, Wetlands %(1 flight") ~= nil, said[#said])
check("it says the flight speed is a guess", said[#said] and said[#said]:find("guessed flight speed") ~= nil, said[#said])
check("it does not look for the walk when even its straight line takes longer", said[#said] and said[#said]:find("walking all the way") == nil, said[#said])
check("it walks to Refuge Pointe's flight master first", said[#said] and said[#said]:find("walk %d+ yards to Refuge Pointe, Arathi") ~= nil, said[#said])
drawing = ns.Drawing()
check("the walks to and from the flight masters are drawn", drawing and #drawing.paths == 2, drawing and #drawing.paths)
faction = "Horde"
said = {}
SlashCmdList.FOREVERWALK("")
frames_until_done(100000, "/walk to Menethil, Horde")
check("the Horde does not fly from Alliance flight masters", said[#said] and not said[#said]:find("fly to") and said[#said]:find("yards to Wetlands") ~= nil, said[#said])
faction = "Alliance"

-- A flight master's map opened: only Refuge Pointe and Southshore known
taxiNodes = { { nodeID = 16, state = 0, slotIndex = 1 }, { nodeID = 14, state = 1, slotIndex = 2 }, { nodeID = 7, state = 2, slotIndex = 3 } }
events.scripts.OnEvent(events, "TAXIMAP_OPENED")
said = {}
SlashCmdList.FOREVERWALK("")
frames_until_done(100000, "/walk to Menethil, not known")
check("flight masters not known are not flown to", said[#said] and not said[#said]:find("fly to Menethil"), said[#said])
-- What the timer before 2026-12-11 kept, as the game's saved file had it:
-- two flights that ended minutes late, slower than walking. A load (here a
-- second one, as after /reload) drops them.
do
	local hooked = TakeTaxiNode
	ForeverWalkDB.flights = { { from = 25, to = 80, seconds = 2880, yards = 1545 }, { from = 11, to = 10, seconds = 612, yards = 3180 } }
	events.scripts.OnEvent(events, "ADDON_LOADED", "ForeverWalk")
	TakeTaxiNode = hooked -- hooked once, as in a session
	local speed, measured = ns.FlySpeed()
	check("flights timed before are dropped at load: the speed is the guess again", ForeverWalkDB.flights == nil and not measured and speed == G.DEFAULT_FLY_SPEED, speed)
end
-- A flight timed: Refuge Pointe to Southshore. The first flight taken
-- makes the frame that watches it; the game's frames come every 0.05 s.
local framesBefore = #frames
TakeTaxiNode(2)
local watcher = frames[#frames]
check("taking a flight starts the watch", #frames == framesBefore + 1 and watcher.shown and watcher.scripts.OnUpdate ~= nil)
local function pass(seconds)
	for _ = 1, math.floor(seconds / 0.05 + 0.5) do
		gameTime = gameTime + 0.05
		if watcher.shown then
			watcher.scripts.OnUpdate(watcher, 0.05)
		end
	end
end
local function timed() return ForeverWalkDB.flown and #ForeverWalkDB.flown or 0 end
pass(1) -- taken, on the ground still
onTaxi = true
pass(100)
check("nothing is kept while the flight is in the air", timed() == 0 and watcher.shown)
onTaxi = false
pass(1)
local fl = ForeverWalkDB.flown and ForeverWalkDB.flown[1]
check("a flight is timed from the first look that finds the taxi to the first that does not", timed() == 1 and fl.from == 16 and fl.to == 14 and math.abs(fl.seconds - 100) <= 0.3 and fl.yards > 1000,
	fl and (fl.from .. ">" .. fl.to .. " " .. fl.seconds .. " s " .. fl.yards .. " yd"))
check("the watch ends with the flight", not watcher.shown)
pass(600) -- and nothing after the landing adds to it
check("the flight is kept once", timed() == 1 and math.abs(ForeverWalkDB.flown[1].seconds - 100) <= 0.3)
local speed, measured = ns.FlySpeed()
check("the timed flight sets the flight speed", measured and fl and math.abs(speed - fl.yards / fl.seconds) < 1e-9, speed)
said = {}
SlashCmdList.FOREVERWALK("flights")
check("/walk flights reports them", said[1] and said[1]:find("median of 1 timed flights") and said[1]:find("2 flight masters known"), said[1])
-- a flight taken that the game refuses (no money, in a fight): never in the air
TakeTaxiNode(2)
check("no new frame for the next flight", #frames == framesBefore + 1 and watcher.shown)
pass(9)
check("a flight taken is waited for", watcher.shown)
pass(2)
check("one that does not leave the ground is given up", timed() == 1 and not watcher.shown)
onTaxi = true
pass(50) -- on a taxi no flight was taken for
onTaxi = false
pass(1)
check("and a taxi after that is not its flight", timed() == 1)
-- taken again within the wait: timed from this one's own take-off
TakeTaxiNode(2)
pass(2)
TakeTaxiNode(2)
pass(0.5)
onTaxi = true
pass(60)
onTaxi = false
pass(1)
check("a flight taken again is timed on its own", timed() == 2 and math.abs(ForeverWalkDB.flown[2].seconds - 60) <= 0.3, timed() == 2 and ForeverWalkDB.flown[2].seconds)
-- the median, and flights that cannot be read
do
	local kept = ForeverWalkDB.flown
	ForeverWalkDB.flown = { "x", { seconds = "a", yards = 1 }, { seconds = 100 }, false, { from = 1, to = 2, seconds = 100, yards = 2000 }, { from = 1, to = 2, seconds = 100, yards = 3000 },
		{ from = 1, to = 2, seconds = 100, yards = 9000 }, { from = 1, to = 2, seconds = 0, yards = 9000 } }
	local s, m, n = ns.FlySpeed()
	check("the speed is the median of the flights that can be read", m and s == 30 and n == 3, tostring(s) .. " of " .. tostring(n))
	ForeverWalkDB.flown = "x"
	s, m = ns.FlySpeed()
	check("flights that are no list: the guess", not m and s == G.DEFAULT_FLY_SPEED)
	ForeverWalkDB.flown = { kept[1] }
end

-- Data of two runs: the Wetlands' file from another run than the rest
local madeThen = fd.walk[WETLANDS].made
fd.walk[WETLANDS].made = "built again"
G.Forget()
said = {}
SlashCmdList.FOREVERWALK("nofly")
frames_until_done(100000)
check("/walk to a zone whose data is of another run says so, and draws no line there", said[#said] and said[#said]:find("Wetlands: the walk data is of two runs") ~= nil, said[#said])
fd.walk[WETLANDS].made = madeThen
G.Forget()
pin = nil

said = {}
SlashCmdList.FOREVERWALKFARM("")
frames_until_done(10000)
check("/farm lists the zone's herbs and ore", said[1] and said[1]:find("Iron Deposit %(") ~= nil, said[1])

said = {}
SlashCmdList.FOREVERWALKFARM("respawn 2.5")
check("/farm sets a dial", ForeverWalkDB.respawn == 2.5)
SlashCmdList.FOREVERWALKFARM("iron deposit, Wild Steelbloom")
n = frames_until_done(100000, "/farm")
drawing = ns.Drawing()
check("/farm works over many frames", n > 10, n)
check("/farm draws loops and their stops", drawing and #drawing.paths >= 1 and drawing.stops and #drawing.stops >= 1)
check("the loops' stops lie on Arathi's map", (function()
	local on = ns.LegOn(ARATHI)
	return on and #on.stops == #drawing.stops and #on.paths >= 1, on and #on.stops
end)())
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
local s1 = {}
s1.x, s1.y = G.OnMap(ARATHI, drawing.stops[1].wx, drawing.stops[1].wy)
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

-- ForeverData's walking routes, as an addon asks for them -------------------------

local function keysOf(t)
	local names = {}
	for name in pairs(t) do names[#names + 1] = tostring(name) end
	table.sort(names)
	return table.concat(names, " ")
end
check("an addon is handed these calls, and nothing of the graph behind them",
	keysOf(Routes) == "DEFAULT_FLY_SPEED Farm FarmKinds FlightYards Map Place RequireContract Travel", keysOf(Routes))
check("the way it is handed is not the graph's own search", Routes.Travel ~= G.Travel)

-- a zone map
do
	local map, raw = Routes.Map(ARATHI), fd.walk[ARATHI]
	check("Routes.Map gives a zone map's name and its box in the world", map ~= nil and map.name == "Arathi Highlands" and map.continent == raw.continent
		and map.top == raw.top and map.left == raw.left and map.width == raw.w and map.height == raw.h, map and map.name)
	check("and no more of its file", map ~= nil and map ~= raw and keysOf(map) == "continent height left name top width", keysOf(map or {}))
	check("the same table each time", Routes.Map(ARATHI) == map)
	check("nothing for a map without routes", Routes.Map(9999) == nil and Routes.Map(nil) == nil and Routes.Map("Arathi Highlands") == nil)
	local zone = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } })
	local _, env = fresh({ [7] = zone, [8] = "no zone file", [9] = { name = "No box", made = "test", continent = 0 } })
	check("nor for a zone file that is no table, or has no box", env.Routes.Map(7) ~= nil and env.Routes.Map(8) == nil and env.Routes.Map(9) == nil)
end

-- a place
do
	local at = Routes.Place(ARATHI, 0.25, 0.30)
	local wx, wy, continent = G.World(ARATHI, 0.25, 0.30)
	check("Routes.Place gives a spot on a zone map as a place in the world", at ~= nil and at.wx == wx and at.wy == wy and at.continent == continent and at.map == ARATHI
		and at.subzone == nil and keysOf(at) == "continent map wx wy", at and keysOf(at))
	local map = Routes.Map(ARATHI)
	check("which lies on the map where the map's box says", at ~= nil and math.abs((map.left - at.wy) / map.width - 0.25) < 1e-9 and math.abs((map.top - at.wx) / map.height - 0.30) < 1e-9)
	local named = Routes.Place(ARATHI, 0.25, 0.30, "Refuge Pointe")
	check("with the subzone the game names there", named ~= nil and named.subzone == "Refuge Pointe" and named.map == ARATHI)
	check("nothing for a map without routes, or for what is no spot", Routes.Place(9999, 0.5, 0.5) == nil and Routes.Place(nil, 0.5, 0.5) == nil
		and Routes.Place(ARATHI, nil, 0.5) == nil and Routes.Place(ARATHI, "0.5", 0.5) == nil)
end

-- the way from one place to another
local function clock(way)
	local seconds = 0
	for _, step in ipairs(way and way.steps or {}) do
		seconds = seconds + (step.wait or 0) + (step.seconds or 0)
	end
	return seconds
end
do
	local a, b = Routes.Place(ARATHI, 0.458, 0.463), Routes.Place(ARATHI, 0.741, 0.312)
	G.Forget()
	local way, why = Routes.Travel(a, b, { speed = 7 })
	local own = G.Travel({ continent = a.continent, wx = a.wx, wy = a.wy, map = ARATHI }, { continent = b.continent, wx = b.wx, wy = b.wy, map = ARATHI }, { speed = 7 })
	check("Routes.Travel walks where the graph's search does", way ~= nil and why == nil and own ~= nil and way.seconds == own.seconds and way.yards == own.yards
		and #way.steps == 1 and kinds(way) == "walk" and #way.steps[1].points == #own.steps[1].points, why or (way and kinds(way)))
	check("the way is its steps, its seconds and the yards walked", way ~= nil and keysOf(way) == "seconds steps yards", way and keysOf(way))
	check("a walk has its line, its yards, its seconds and the zone maps it goes through", way ~= nil and way.steps[1].continent == a.continent
		and #way.steps[1].points > 4 and way.steps[1].yards == way.yards and way.steps[1].seconds ~= nil and math.abs(way.steps[1].seconds - way.yards / 7) < 1e-9
		and way.steps[1].zones[1] == ARATHI and way.steps[1].to == nil)
	-- to Tirisfal Glades (1420): a walk through more zone maps than are kept
	local tirisfal = Routes.Place(1420, 0.61, 0.52)
	G.Forget()
	G.Travel({ continent = a.continent, wx = a.wx, wy = a.wy, map = ARATHI }, { continent = tirisfal.continent, wx = tirisfal.wx, wy = tirisfal.wy, map = 1420 }, { speed = 7 })
	local read = G.Decoded()
	G.Forget()
	local long = Routes.Travel(a, tirisfal, { speed = 7 })
	check("the zone maps a way read are let go of, but the few used last", long ~= nil and read > 6 and G.Decoded() == 6, read .. " read, " .. G.Decoded() .. " kept")
	local paused = 0
	Routes.Travel(a, b, { speed = 7, pause = function() paused = paused + 1 end })
	check("its work is done in slices where a pause is given", paused > 0, paused)

	-- Refuge Pointe to Menethil: a flight for the Alliance (Flights.lua)
	local menethilHarbor = Routes.Place(WETLANDS, 0.107, 0.609)
	local flown = Routes.Travel(a, menethilHarbor, { speed = 7, fly = { side = "Alliance" } })
	check("with flying it flies where that is quicker, by the side as the game names it", kinds(flown) == "walk,fly,walk"
		and flown.steps[2].to == "Menethil Harbor, Wetlands" and #flown.steps[2].hops == 2, kinds(flown))
	check("a flight is a minute's wait and the flying, at the guessed speed where none is given", flown ~= nil and flown.steps[2].wait == 60
		and math.abs(flown.steps[2].seconds - flown.steps[2].yards / Routes.DEFAULT_FLY_SPEED) < 1e-9 and Routes.DEFAULT_FLY_SPEED == 30,
		flown and flown.steps[2].seconds)
	check("the steps' waits and seconds are the way's seconds", flown ~= nil and math.abs(clock(flown) - flown.seconds) < 1e-6, flown and (clock(flown) .. " of " .. flown.seconds))
	check("it was not looked at on foot: even the straight line takes longer", flown ~= nil and flown.walking == nil, flown and flown.walking)
	local timed = Routes.Travel(a, menethilHarbor, { speed = 7, fly = { side = "Alliance", speed = 60 } })
	check("at the flight speed the caller gives", kinds(timed) == "walk,fly,walk" and math.abs(timed.steps[2].seconds - timed.steps[2].yards / 60) < 1e-9)
	local horde = Routes.Travel(a, menethilHarbor, { speed = 7, fly = { side = "Horde" } })
	check("the other side has no such flight", horde ~= nil and kinds(horde) ~= kinds(flown) and horde.seconds > flown.seconds, kinds(horde))
	local unknown = Routes.Travel(a, menethilHarbor, { speed = 7, fly = { side = "Alliance", known = function() return false end } })
	check("nor has a character who knows no flight master", kinds(unknown) == "walk" and unknown.walking == nil, kinds(unknown))
	local afoot = Routes.Travel(a, menethilHarbor, { speed = 7 })
	check("without flying it is walked", kinds(afoot) == "walk" and afoot.seconds == unknown.seconds, kinds(afoot))
end
do
	-- hand-made: a flight of 5,500 yards between two flight masters whose
	-- walk goes round by a far corner (some 10,300 yards)
	local function round()
		return fresh({ [7] = handZone({ name = "Seven", size = 10000, pts = { { 10, 50 }, { 60, 50 }, { 35, 95 } }, joins = { { 1, 3 }, { 2, 3 } } }) },
			{ made = "test", nodes = masters(), paths = { { 1, 2, 5500, 120 }, { 2, 1, 5500, 120 } }, boats = {} })
	end
	local g, env = round()
	local R = env.Routes
	local here, far = R.Place(7, 0.105, 0.50), R.Place(7, 0.605, 0.50)
	local walked = g.Travel(here, far, { speed = 7 })
	local slow = R.Travel(here, far, { speed = 7, fly = { side = "Alliance", speed = 6 } })
	check("a slow flight that still beats the walk: the walk was looked at, and its seconds are told", walked ~= nil and kinds(slow) == "walk,fly,walk"
		and slow.walking == walked.seconds and walked.seconds > slow.seconds and keysOf(slow) == "seconds steps walking yards", slow and (kinds(slow) .. " " .. tostring(slow.walking)))
	local slower = R.Travel(here, far, { speed = 7, fly = { side = "Alliance", speed = 3 } })
	check("a flight slower than the walk is not taken, though the search counts the walk for more", kinds(slower) == "walk" and slower.seconds == walked.seconds
		and slower.walking == nil, kinds(slower))
	local fast = R.Travel(here, far, { speed = 7, fly = { side = "Alliance", speed = 30 } })
	check("a quick flight is taken without looking at the walk", kinds(fast) == "walk,fly,walk" and fast.walking == nil, kinds(fast))

	local none, why = R.Travel(here, { continent = 5, wx = 0, wy = 0 }, { speed = 7 })
	check("places nothing joins: no way, and why", none == nil and why == "no way joins the two places", why)
	local zones = { [7] = handZone({ name = "Seven", pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } }),
		[8] = handZone({ name = "Eight", left = -1000, pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } }) }
	zones[8].made = "another run"
	local _, two = fresh(zones)
	none, why = two.Routes.Travel(two.Routes.Place(7, 0.1, 0.1), two.Routes.Place(8, 0.1, 0.1), { speed = 7 })
	check("an end whose map does not read: no way, and the map and why", none == nil and why == "Eight: the walk data is of two runs: run `forever walk` again", why)
	none, why = two.Routes.Travel(two.Routes.Place(8, 0.1, 0.1), two.Routes.Place(7, 0.1, 0.1), { speed = 7 })
	check("a start whose map does not read, the same", none == nil and why == "Eight: the walk data is of two runs: run `forever walk` again", why)
	local _, plain = fresh({ [7] = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } }) })
	local way = plain.Routes.Travel(plain.Routes.Place(7, 0.1, 0.1), plain.Routes.Place(7, 0.2, 0.1), { speed = 7, fly = { side = "Alliance" } })
	check("data without flights: flying asked for, the way is walked", kinds(way) == "walk", kinds(way))
end

-- flights
check("the real data has its flights", G.HasFlights() == true)
do
	local zone = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } })
	local noFlights = { made = "test", nodes = {}, paths = {}, boats = {} }
	check("without flights the search has none", fresh({ [7] = zone }).HasFlights() == false)
	check("with the flights of the data's run it has", fresh({ [7] = zone }, noFlights).HasFlights() == true)
	check("flights of another run are not the data's", fresh({ [7] = zone }, { made = "another run", nodes = {}, paths = {}, boats = {} }).HasFlights() == false)
	local _, flown = fresh({}, { made = "test", nodes = {}, paths = { { 1, 2, 1000, 10 }, { 2, 3, 500, 10 }, { 1, 3, 2000, 10 }, { 3, 1, 700, 10 } }, boats = {} })
	local yards = flown.Routes.FlightYards
	check("the yards flown are the shortest chain of paths", yards(1, 3) == 1500, yards(1, 3))
	check("a path flies one way", yards(3, 1) == 700 and yards(2, 1) == 1200, yards(2, 1))
	check("flight masters no path joins", yards(1, 9) == nil and yards(9, 1) == nil)
	check("a flight master to itself", yards(2, 2) == 0, yards(2, 2))
	local _, bare = fresh({})
	check("no flights, no yards", bare.Routes.FlightYards(1, 2) == nil)
end

-- farming
do
	G.Forget()
	local kinds, why = Routes.FarmKinds(ARATHI)
	local z = G.Zone(ARATHI)
	local same, n = kinds ~= nil, 0
	for name, stops in pairs(z.farm) do
		n = n + 1
		same = same and kinds[name] == #stops
	end
	check("Routes.FarmKinds gives what a zone map has farm stops for, each with how many", same and n > 0 and why == nil and kinds["Iron Deposit"] ~= nil
		and kinds["Iron Deposit"] > 0 and keysOf(kinds) == keysOf(z.farm), kinds and keysOf(kinds))
	local none
	none, why = Routes.FarmKinds(9999)
	check("no kinds and why for a map without routes", none == nil and why == "no walk data for this map", why)

	local rule = { respawn = 180, occupied = 1, speed = 7, gather = 3 }
	local stops = G.FarmStops(z, { "Iron Deposit" })
	local own = G.Loops(G.StopDistances(stops, rule.speed * rule.respawn), stops, rule, 2)
	G.Forget()
	local loops = Routes.Farm(ARATHI, { "Iron Deposit" }, { respawn = 180, occupied = 1, speed = 7, gather = 3, count = 2 })
	local alike, seen, apart = loops ~= nil and #loops == #own and #own > 0, {}, true
	for i, l in ipairs(loops or {}) do
		local o = own[i]
		alike = alike and o ~= nil and l.perHour == o.perHour and l.lap == o.lap and l.nodes == o.nodes and l.yards == o.yards and #l.stops == #o.stops
			and l.continent == z.continent and keysOf(l) == "continent lap nodes perHour points stops yards"
		for k, s in ipairs(l.stops) do
			local was = o and stops[o.stops[k]]
			alike = alike and was ~= nil and s.x == was.x and s.y == was.y and s.wx == was.wx and s.wy == was.wy and s.nodes == was.nodes and s.name == "Iron Deposit"
				and s.continent == z.continent and keysOf(s) == "continent name nodes wx wy x y"
			local id = s.x .. "," .. s.y
			apart = apart and not seen[id]
			seen[id] = true
		end
		alike = alike and #l.points % 2 == 0 and (#l.stops < 2 or #l.points >= 2 * #l.stops)
	end
	check("Routes.Farm gives the loops the graph's own search finds, each with its stops and its lap's line", alike, loops and #loops)
	check("each stop in one loop only", apart and loops ~= nil and #loops == 2, loops and #loops)
	-- after a walk that left more zone maps read than are kept (to Tirisfal Glades, 1420)
	local function manyRead()
		G.Forget()
		local a, b = Routes.Place(ARATHI, 0.458, 0.463), Routes.Place(1420, 0.61, 0.52)
		G.Travel({ continent = a.continent, wx = a.wx, wy = a.wy, map = ARATHI }, { continent = b.continent, wx = b.wx, wy = b.wy, map = 1420 }, { speed = 7 })
		return G.Decoded()
	end
	local read = manyRead()
	Routes.Farm(ARATHI, { "Iron Deposit" }, { respawn = 180, occupied = 1, speed = 7, gather = 3 })
	check("the zone maps read are let go of when the loops are found, but the few used last", read > 6 and G.Decoded() == 6, read .. " read, " .. G.Decoded() .. " kept")
	read = manyRead()
	Routes.FarmKinds(ARATHI)
	check("and when the kinds are told", read > 6 and G.Decoded() == 6, read .. " read, " .. G.Decoded() .. " kept")
	local one = Routes.Farm(ARATHI, { "Iron Deposit" }, { respawn = 180, occupied = 1, speed = 7, gather = 3 })
	check("one loop where no count is given: the best", one ~= nil and #one == 1 and one[1].perHour == own[1].perHour, one and #one)
	local nothing = Routes.Farm(ARATHI, { "No such herb" }, { respawn = 180, occupied = 1, speed = 7, gather = 3, count = 2 })
	check("no loops for what the map has no stops of", nothing ~= nil and #nothing == 0)
	none, why = Routes.Farm(9999, { "Iron Deposit" }, { respawn = 180, occupied = 1, speed = 7, gather = 3 })
	check("no loops and why for a map without routes", none == nil and why == "no walk data for this map", why)
	local paused = 0
	Routes.Farm(ARATHI, { "Iron Deposit" }, { respawn = 180, occupied = 1, speed = 7, gather = 3, pause = function() paused = paused + 1 end })
	check("its work is done in slices where a pause is given", paused > 0, paused)
end

-- the contract
do
	local zone = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } })
	local _, env = fresh({ [7] = zone })
	check("hand-made data of this layout is read", env.Routes.RequireContract(1) == true and env.Routes.RequireContract(2) == false)
	env.walkMeta.layout = G.LAYOUT + 1
	check("data of another layout is not read", env.Routes.RequireContract(1) == false)
	env.walkMeta = nil
	check("nor data without its version", env.Routes.RequireContract(1) == false)
	local _, none = fresh(nil)
	check("no walk data: no contract, no maps, no places, nothing raised", none.Routes.RequireContract(1) == false and none.Routes.Map(7) == nil
		and none.Routes.Place(7, 0.5, 0.5) == nil)
	local _, broken = fresh("no table")
	check("a walk table that is none", broken.Routes.RequireContract(1) == false and broken.Routes.Map(7) == nil)
	local bare = {}
	local ok, err = pcall(loadInto, bare, "Routes.lua")
	check("without the graph (an install cut short) nothing is handed out, and nothing raised", ok and bare.Routes == nil, err)
	bare = {}
	loadInto(bare, "Walk.lua")
	ok, err = pcall(loadInto, bare, "Routes.lua")
	check("nor with the graph and no flights' search", ok and bare.Routes == nil and bare.Graph ~= nil, err)
end

-- ForeverWalk beside a ForeverData whose walking routes it cannot read: it
-- says so at login and at each command, and does nothing else. This comes
-- last: ForeverWalk's files are loaded anew, which takes the commands over.
do
	local real = ForeverData
	local function standsDown(name, data)
		ForeverData = data
		local before = #frames
		local ok, err = pcall(loadAddon, DIR, "ForeverWalk", {})
		ForeverData = real
		check(name .. ": ForeverWalk loads without an error", ok, err)
		said = {}
		-- the game sends a frame the events it asked for
		local raised
		for i = before + 1, #frames do
			local f = frames[i]
			for _, event in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "TAXIMAP_OPENED", "PLAYER_LOGOUT" }) do
				if f.registered[event] and f.scripts.OnEvent then
					local fine, why = pcall(f.scripts.OnEvent, f, event, event == "ADDON_LOADED" and "ForeverWalk" or nil)
					raised = raised or (not fine and why)
				end
			end
			if f.shown and f.scripts.OnUpdate then
				local fine, why = pcall(f.scripts.OnUpdate, f, 1.5)
				raised = raised or (not fine and why)
			end
		end
		check(name .. ": nothing is raised at login or in a frame", not raised, raised)
		check(name .. ": it says so once at login", #said == 1 and said[1]:find("ForeverData's walking routes cannot be read", 1, true) ~= nil, said[1] or #said)
		local okWalk, whyWalk = pcall(SlashCmdList.FOREVERWALK, "")
		local okFarm, whyFarm = pcall(SlashCmdList.FOREVERWALKFARM, "Iron Deposit")
		check(name .. ": /walk and /farm say so too", okWalk and okFarm and #said == 3 and said[2] == said[1] and said[3] == said[1], whyWalk or whyFarm or #said)
	end
	standsDown("no ForeverData", nil)
	standsDown("a ForeverData from before it had walking routes", {})
	standsDown("walking routes without a contract", { Routes = {} })
	standsDown("walking routes of another contract", { Routes = { RequireContract = function(n) return n == 2 end } })
	local _, env = fresh({ [7] = handZone({ pts = { { 10, 10 }, { 20, 10 } }, joins = { { 1, 2 } } }) })
	env.walkMeta.layout = G.LAYOUT + 1
	standsDown("walk data of another layout", { Routes = env.Routes })
	local _, none = fresh(nil)
	standsDown("walking routes without their data", { Routes = none.Routes })
	standsDown("the routes under another name (Walk, for a day in 2026-12)", { Walk = real.Routes })
	standsDown("the graph handed out in the routes' place", { Routes = fd.Graph })
end

io.write(string.format("foreverwalk: %d zone maps, %d waypoints, %d edges and %d across borders (each in two files)\n", zonesIn, waypoints, edges, crossing))
io.write(string.format("foreverwalk: the longest frame's work %.1f ms (%s)\n", slowest, slowestOf))
if stretch > 0 then
	io.write(string.format("foreverwalk: the longest stretch without a pause %.1f ms, ending in %s\n", stretch, stretchAt))
end
io.write(string.format("foreverwalk: %d checks, %d failed\n", checks, failures))
os.exit(failures == 0 and 0 or 1)
