-- ForeverWalk: walking routes and farming loops from the game's own
-- terrain and collision (Data/, written by `forever walk` in
-- wow-forever-data). All work runs in slices of a few milliseconds a
-- frame, so nothing stalls the game.
--
--   /walk               route to your map pin, wherever it is: one search
--                       over the world's walk graph with the flight
--                       masters, boats and zeppelins in it
--   /walk nofly         the same, walking all the way (lifts are walking)
--   /walk 45.8 46.3     route to that spot on your zone's map
--   /walk flights       the flight speed (timed or guessed), known flight masters
--   /walk clear
--   /farm               the herbs and ore this zone has stops for
--   /farm Iron Deposit, Wild Steelbloom
--                       the loops that gather the most of them an hour
--   /farm respawn 3 | occupied 1 | speed 7 | gather 3
--                       the dials: minutes until a node is back, share of
--                       spots holding a node, yards a second, seconds a node
--   /farm stats         this (or the last) run measured against the dials
--   /farm clear

local ADDON, ns = ...

local G = ns.Graph
local BUDGET = 0.003 -- seconds of work a frame
local LOOPS = 3
local ROUTE_COLOR = { 1, 0.86, 0 }
local LOOP_COLORS = { { 1, 0.86, 0 }, { 0, 0.9, 1 }, { 1, 0.24, 0.86 } }
local DEFAULTS = { respawn = 3, occupied = 1, speed = 7, gather = 3 }

local function say(fmt, ...)
	DEFAULT_CHAT_FRAME:AddMessage("|cffffd100ForeverWalk:|r " .. string.format(fmt, ...))
end

---------------------------------------------------------------------------
-- Work in slices: one job at a time; a new one replaces the old.
---------------------------------------------------------------------------

local runner = CreateFrame("Frame")
local job, sliceEnds

local function clock()
	return debugprofilestop() / 1000
end

local function pause()
	if coroutine.running() and clock() >= sliceEnds then
		coroutine.yield()
	end
end

local function run(fn)
	job = coroutine.create(fn)
	runner:Show()
end

runner:Hide()
runner:SetScript("OnUpdate", function(self)
	if not job then
		self:Hide()
		return
	end
	sliceEnds = clock() + BUDGET
	local ok, err = coroutine.resume(job)
	if not ok then
		say("|cffff4040%s|r", tostring(err))
		job = nil
	elseif coroutine.status(job) == "dead" then
		job = nil
	end
end)

---------------------------------------------------------------------------
-- Where the player is
---------------------------------------------------------------------------

-- The zone map (with walk data) the player is on: the best map or the
-- first of its parents that has data.
local function playerZone()
	local id = C_Map.GetBestMapForUnit("player")
	local seen = {}
	for _ = 1, 10 do
		if not id or seen[id] then
			return nil
		end
		seen[id] = true
		if ns.walk and ns.walk[id] then
			return id
		end
		local info = C_Map.GetMapInfo(id)
		id = info and info.parentMapID ~= 0 and info.parentMapID or nil
	end
end

local function zoneAndPlayer(pauseFn)
	local zone = playerZone()
	if not zone then
		return nil, "no walk data for where you are"
	end
	local z, why = G.Zone(zone, pauseFn)
	if not z then
		return nil, why
	end
	local w, h = C_Map.GetMapWorldSize(zone)
	local pos = C_Map.GetPlayerMapPosition(zone, "player")
	if not (w and w > 0 and pos) then
		return nil, "cannot place you on this map"
	end
	local px, py = pos:GetXY()
	return { id = zone, z = z, w = w, h = h, px = px, py = py }
end

-- The x and y of a place on a map as the game hands it over. The map pin's
-- is a plain table of the two here (seen in game 2026-12-11: no GetXY on
-- it); the game's Vector2D keeps the same two fields. Nothing for anything
-- else.
local function xy(pos)
	if type(pos) == "table" and type(pos.x) == "number" and type(pos.y) == "number" then
		return pos.x, pos.y
	end
end

-- The map pin (the game's user waypoint) on the zone map, 0-1.
local function pinOn(zone)
	local wp = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
	if not wp then
		return nil
	end
	if wp.uiMapID == zone then
		return xy(wp.position)
	end
	local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, wp.uiMapID, wp.position)
	if not ok or not continent then
		return nil
	end
	local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, world, zone)
	if ok2 then
		local x, y = xy(pos)
		if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
			return x, y
		end
	end
end

-- The map pin as a zone map with walk data and a place on it (0-1): the
-- pin's own map, or the zone at the pin on a continent's map.
local function pinTarget()
	local wp = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
	if not (wp and ns.walk) then
		return nil
	end
	local map = wp.uiMapID
	local x, y = xy(wp.position)
	if not x then
		return nil
	end
	if ns.walk[map] then
		return map, x, y
	end
	local ok, info = pcall(C_Map.GetMapInfoAtPosition, map, x, y)
	if not (ok and info and ns.walk[info.mapID]) then
		return nil
	end
	local ok1, continent, world = pcall(C_Map.GetWorldPosFromMapPos, map, wp.position)
	if not (ok1 and continent) then
		return nil
	end
	local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, world, info.mapID)
	if ok2 then
		local px, py = xy(pos)
		if px then
			return info.mapID, px, py
		end
	end
end

local function zoneName(zone)
	return ns.walk and ns.walk[zone] and ns.walk[zone].name or tostring(zone)
end

-- A spot (0-1) on a zone map with walk data as a place in the world:
-- { continent, wx, wy, map }. The map tells the floor where two lie over
-- each other: a spot on Undercity's map is in the city, not on the ground
-- of Tirisfal Glades over it.
local function placeOn(zone, x, y)
	local wx, wy, continent = G.World(zone, x, y)
	if wx then
		return { continent = continent, wx = wx, wy = wy, map = zone }
	end
end

---------------------------------------------------------------------------
-- /walk
---------------------------------------------------------------------------

local function money(copper)
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local out = {}
	if g > 0 then out[#out + 1] = g .. "g" end
	if s > 0 then out[#out + 1] = s .. "s" end
	if c > 0 or #out == 0 then out[#out + 1] = c .. "c" end
	return table.concat(out, " ")
end

local function rides(trip)
	for _, st in ipairs(trip and trip.steps or {}) do
		if st.kind ~= "walk" then
			return true
		end
	end
	return false
end

-- walkTo routes from the player to (tx, ty) on zone tmap: one search over
-- the walk graph, with flights, boats and zeppelins in it when fly is set.
local function walkTo(tmap, tx, ty, fly)
	run(function()
		local at, why = zoneAndPlayer(pause)
		if not at then
			say("%s.", why)
			return
		end
		local from, to = placeOn(at.id, at.px, at.py), placeOn(tmap, tx, ty)
		if not (from and to) then
			say("no walk data for %s.", zoneName(from and tmap or at.id))
			return
		end
		-- the player may be in the rooms over the map the game gives (at the
		-- top of an Undercity lift): the subzone tells
		from.map = G.MapOf(at.id, GetSubZoneText and GetSubZoneText() or nil)
		-- the end's own map must read too: without it the walk would end at
		-- another map's nearest waypoint, however far
		local there, whyNot = G.Zone(tmap, pause)
		if not there then
			say("%s: %s.", zoneName(tmap), whyNot)
			return
		end
		local speed = ForeverWalkDB.speed
		local flySpeed, measured = ns.FlySpeed()
		local best
		if fly and ns.flights then
			local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
			best = G.Travel(from, to, { speed = speed, pause = pause, fly = { side = side, known = ns.Known(), speed = flySpeed } })
		end
		-- The search counts a walk's yards off road and swum for more, the
		-- clock does not: where walking could still be the quicker by the
		-- clock (its straight line is), walk it to see. Not otherwise: a walk
		-- across a continent is long to look for.
		local direct
		if not rides(best) then
			direct = best or G.Travel(from, to, { speed = speed, pause = pause })
			best = direct
		elseif from.continent == to.continent and G.straight(from.wx, from.wy, to.wx, to.wy) / speed < best.seconds then
			direct = G.Travel(from, to, { speed = speed, pause = pause })
			if direct and direct.seconds <= best.seconds then
				best = direct
			end
		end
		G.Trim()
		local where = string.format("%s %.1f, %.1f", zoneName(tmap), tx * 100, ty * 100)
		if not best then
			say("no walk joins you to %s.", where)
			return
		end
		local paths = {}
		for _, st in ipairs(best.steps) do
			if st.kind == "walk" then
				paths[#paths + 1] = { continent = st.continent, points = st.points, color = ROUTE_COLOR }
			end
		end
		ns.Show({ paths = paths })
		if rides(best) then
			local parts = {}
			for _, st in ipairs(best.steps) do
				if st.kind == "walk" then
					parts[#parts + 1] = string.format("walk %d yards to %s", st.yards, st.to or where)
				elseif st.kind == "fly" then
					parts[#parts + 1] = string.format("fly to %s (%d flight%s, about %.1f min%s, %s)", st.to, #st.hops - 1, #st.hops > 2 and "s" or "",
						st.seconds / 60, measured and "" or " at a guessed flight speed", money(st.copper))
				elseif st.lift then
					parts[#parts + 1] = string.format("take the lift (about %d s)", st.wait + st.seconds)
				else
					parts[#parts + 1] = string.format("take %s (waiting about %.1f min, then %.1f min)", st.name, st.wait / 60, st.seconds / 60)
				end
			end
			say("%s: about %.1f min in all%s.", table.concat(parts, ", "), best.seconds / 60,
				direct and direct ~= best and string.format("; walking all the way %.1f min", direct.seconds / 60) or "")
		else
			local names = {}
			for _, st in ipairs(best.steps) do
				for _, id in ipairs(st.zones) do
					if names[#names] ~= zoneName(id) then
						names[#names + 1] = zoneName(id)
					end
				end
			end
			say("%d yards to %s (about %.1f min running)%s; drawn on the map and minimap.",
				best.yards, where, best.seconds / 60, #names > 1 and (", through " .. table.concat(names, ", ")) or "")
		end
	end)
end

local function walkToPin(fly)
	local tmap, px, py = pinTarget()
	if not tmap then
		-- a pin on a map without walk data may still lie on this zone's
		local zone = playerZone()
		local ox, oy
		if zone then
			ox, oy = pinOn(zone) -- not `zone and pinOn(zone)`: that keeps the x alone
		end
		if not ox then
			say("set a map pin first, or give /walk x y.")
			return
		end
		tmap, px, py = zone, ox, oy
	end
	walkTo(tmap, px, py, fly)
end

local function flightsReport()
	local speed, measured, n = ns.FlySpeed()
	local char = ForeverWalkCharDB
	local known = 0
	for _ in pairs(char.taxi or {}) do
		known = known + 1
	end
	say("flight speed %.1f yd/s (%s); %s.", speed, measured and string.format("median of %d timed flights", n) or "a guess until a flight is timed",
		char.taxiSeen and string.format("%d flight masters known to this character", known)
			or "flight masters known: not read yet (open a flight master's map once); counting all of your side's")
end

SLASH_FOREVERWALK1 = "/walk"
SlashCmdList.FOREVERWALK = function(msg)
	msg = strtrim(msg or "")
	if msg == "clear" then
		job = nil
		ns.Show(nil)
		return
	end
	local x, y = msg:match("^([%d%.]+)[%s,]+([%d%.]+)$")
	if x then
		local zone = playerZone()
		if not zone then
			say("no walk data for where you are.")
			return
		end
		walkTo(zone, tonumber(x) / 100, tonumber(y) / 100, true)
	elseif msg == "" then
		walkToPin(true)
	elseif msg == "nofly" then
		walkToPin(false)
	elseif msg == "flights" then
		flightsReport()
	else
		say("/walk (to your map pin), /walk nofly, /walk x y, /walk flights, or /walk clear.")
	end
end

---------------------------------------------------------------------------
-- /farm
---------------------------------------------------------------------------

local function dials()
	local db = ForeverWalkDB
	return { respawn = db.respawn * 60, occupied = db.occupied, speed = db.speed, gather = db.gather }
end

local function farm(names)
	run(function()
		local at, why = zoneAndPlayer(pause)
		if not at then
			say("%s.", why)
			return
		end
		local wanted, missing = {}, {}
		for _, name in ipairs(names) do
			local found
			for kind in pairs(at.z.farm) do
				if kind:lower() == name:lower() then
					found = kind
				end
			end
			if found then
				wanted[#wanted + 1] = found
			else
				missing[#missing + 1] = name
			end
		end
		if #missing > 0 then
			say("no farm stops for %s here; /farm lists what this zone has.", table.concat(missing, ", "))
		end
		if #wanted == 0 then
			return
		end
		local rule = dials()
		say("working out loops for %s...", table.concat(wanted, ", "))
		local stops = G.FarmStops(at.z, wanted)
		local d = G.StopDistances(stops, rule.speed * rule.respawn, pause)
		local loops = G.Loops(d, stops, rule, LOOPS, pause)
		if #loops == 0 then
			say("no loop found.")
			return
		end
		local paths, shown, measured, index = {}, {}, {}, {}
		for i, l in ipairs(loops) do
			for _, k in ipairs(l.stops) do
				if not index[k] then
					local s = stops[k]
					measured[#measured + 1] = { x = s.x, y = s.y, nodes = s.nodes, loops = {} }
					index[k] = #measured
				end
				measured[index[k]].loops[i] = true
			end
			local points = {}
			for k = 1, #l.stops do
				local a, b = stops[l.stops[k]], stops[l.stops[k % #l.stops + 1]]
				shown[#shown + 1] = { continent = a.continent, wx = a.wx, wy = a.wy }
				if #l.stops > 1 then
					local r = G.Walk(a, b, 1, pause)
					if r then
						for j = 1, #r.points do
							points[#points + 1] = r.points[j]
						end
					end
				end
			end
			paths[#paths + 1] = { continent = at.z.continent, points = points, color = LOOP_COLORS[(i - 1) % #LOOP_COLORS + 1] }
			say("loop %d: %d stops, %d node spots, lap %.1f min, about %d nodes an hour.", i, #l.stops, l.nodes, l.lap / 60, l.perHour)
		end
		G.Trim()
		ns.Show({ paths = paths, stops = shown })
		ns.StartRun(at.id, at.w, at.h, measured, loops, wanted)
		say("dials: respawn %g min, %d%% of spots up, %g yd/s, %g s a node (guesses until measured).",
			ForeverWalkDB.respawn, ForeverWalkDB.occupied * 100, ForeverWalkDB.speed, ForeverWalkDB.gather)
	end)
end

local function listKinds()
	run(function()
		local at, why = zoneAndPlayer(pause)
		if not at then
			say("%s.", why)
			return
		end
		local kinds = {}
		for kind, stops in pairs(at.z.farm) do
			kinds[#kinds + 1] = string.format("%s (%d)", kind, #stops)
		end
		table.sort(kinds)
		say("%s: %s.", at.z.name or "this zone", #kinds > 0 and table.concat(kinds, ", ") or "no farm stops")
	end)
end

SLASH_FOREVERWALKFARM1 = "/farm"
SlashCmdList.FOREVERWALKFARM = function(msg)
	msg = strtrim(msg or "")
	local dial, value = msg:match("^(%a+)%s+([%d%.]+)$")
	if dial and DEFAULTS[dial:lower()] then
		ForeverWalkDB[dial:lower()] = tonumber(value)
		say("%s set to %s.", dial:lower(), value)
		return
	end
	if msg == "clear" then
		job = nil
		ns.Show(nil)
		ns.EndRun()
	elseif msg == "stats" then
		for _, line in ipairs(ns.RunReport()) do
			say("%s", line)
		end
	elseif msg == "" then
		listKinds()
	else
		local names = {}
		for name in msg:gmatch("[^,]+") do
			names[#names + 1] = strtrim(name)
		end
		farm(names)
	end
end

---------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("TAXIMAP_OPENED")
for _, e in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "LOOT_CLOSED" }) do
	events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event, name, ...)
	if event:find("^UNIT_SPELLCAST") or event == "LOOT_CLOSED" then
		ns.RunEvent(event, name, ...)
	elseif event == "PLAYER_LOGOUT" then
		ns.EndRun()
	elseif event == "TAXIMAP_OPENED" then
		ns.TaxiOpened()
	elseif event == "ADDON_LOADED" and name == ADDON then
		ForeverWalkDB = ForeverWalkDB or {}
		ForeverWalkCharDB = type(ForeverWalkCharDB) == "table" and ForeverWalkCharDB or {}
		ForeverWalkDB.flights = nil -- flights timed before 2026-12-11: they ended minutes late (Fly.lua: ns.WatchFlight)
		if TakeTaxiNode then
			hooksecurefunc("TakeTaxiNode", ns.TookTaxi)
		end
		for k, v in pairs(DEFAULTS) do
			if type(ForeverWalkDB[k]) ~= "number" then
				ForeverWalkDB[k] = v
			end
		end
	elseif event == "ADDON_LOADED" and name == "Blizzard_WorldMap" then
		ns.SetUpDrawing()
	elseif event == "PLAYER_LOGIN" then
		ns.SetUpDrawing()
		if not ns.walk then
			say("no walk data: run `forever walk` in wow-forever-data.")
		elseif not (ns.meta and ns.meta.layout == G.LAYOUT) then
			say("the walk data is of another version than the addon: run `forever walk` again.")
		end
	end
end)
