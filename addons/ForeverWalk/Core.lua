-- ForeverWalk: walking routes and farming loops from the game's own
-- terrain and collision (Data/, written by `forever walk` in
-- wow-forever-data). All work runs in slices of a few milliseconds a
-- frame, so nothing stalls the game.
--
--   /walk               route to your map pin (in this zone or another),
--                       flying or sailing where that is quicker
--   /walk nofly         the same, walking all the way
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

-- The map pin (the game's user waypoint) on the zone map, 0-1.
local function pinOn(zone)
	local wp = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
	if not wp then
		return nil
	end
	if wp.uiMapID == zone then
		return wp.position:GetXY()
	end
	local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, wp.uiMapID, wp.position)
	if not ok or not continent then
		return nil
	end
	local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, continent, world, zone)
	if ok2 and pos then
		local x, y = pos:GetXY()
		if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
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
	local x, y = wp.position:GetXY()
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
	if ok2 and pos then
		local px, py = pos:GetXY()
		return info.mapID, px, py
	end
end

local function mapSize(zone)
	return C_Map.GetMapWorldSize(zone)
end

local function zoneName(zone)
	return ns.walk and ns.walk[zone] and ns.walk[zone].name or tostring(zone)
end

---------------------------------------------------------------------------
-- /walk
---------------------------------------------------------------------------

-- walkLegs gives the walk from (xa, ya) on zone za to (xb, yb) on zb:
-- { legs = { { map, points, yards } }, yards } or nil.
local function walkLegs(za, xa, ya, zb, xb, yb)
	if za ~= zb then
		return G.CrossRoute(za, xa, ya, zb, xb, yb, mapSize, 2, pause)
	end
	local z = G.Zone(za, pause)
	local w, h = mapSize(za)
	local r = z and G.Route(z, xa, ya, xb, yb, w, h, 2, pause)
	if not r then
		return nil
	end
	return { legs = { { map = za, points = r.points, yards = r.yards } }, yards = r.yards }
end

-- A place on a zone map in world yards: { wx, wy, continent }.
local function worldOf(zone, x, y)
	local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, zone, CreateVector2D(x, y))
	if ok and continent and pos then
		local wx, wy = pos:GetXY()
		return { wx = wx, wy = wy, continent = continent }
	end
end

local function money(copper)
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local out = {}
	if g > 0 then out[#out + 1] = g .. "g" end
	if s > 0 then out[#out + 1] = s .. "s" end
	if c > 0 or #out == 0 then out[#out + 1] = c .. "c" end
	return table.concat(out, " ")
end

-- The drawing of legs: one per zone map, a zone walked twice (to a flight
-- master and from one) drawn as two paths on its map.
local function drawLegs(legs)
	local byMap, out = {}, {}
	for _, leg in ipairs(legs) do
		local d = byMap[leg.map]
		if not d then
			d = { map = leg.map, paths = {} }
			byMap[leg.map] = d
			out[#out + 1] = d
		end
		table.insert(d.paths, { points = leg.points, color = ROUTE_COLOR })
	end
	ns.Show({ legs = out })
end

-- walkTo routes from the player to (tx, ty) on zone tmap, flying when
-- that is quicker (and fly is set).
local function walkTo(tmap, tx, ty, fly)
	run(function()
		local at, why = zoneAndPlayer(pause)
		if not at then
			say("%s.", why)
			return
		end
		local speed = ForeverWalkDB.speed
		local direct = walkLegs(at.id, at.px, at.py, tmap, tx, ty)
		if not direct and tmap ~= at.id then
			-- no zones join: the pin may still lie on this zone's map
			local ox, oy = pinOn(at.id)
			if ox then
				tmap, tx, ty = at.id, ox, oy
				direct = walkLegs(at.id, at.px, at.py, tmap, tx, ty)
			end
		end
		local best = direct and { legs = direct.legs, yards = direct.yards, seconds = direct.yards / speed }
		local flySpeed, measured = ns.FlySpeed()
		if fly and ns.flights then
			local a, b = worldOf(at.id, at.px, at.py), worldOf(tmap, tx, ty)
			local side = UnitFactionGroup("player") == "Horde" and "H" or "A"
			local plan = a and b and G.TravelPlan(a, b, side, ns.Known(), speed, flySpeed)
			if plan and (not best or plan.seconds < best.seconds) then
				local trip = { legs = {}, yards = 0, seconds = 0, steps = plan.steps }
				local start, finish = { zone = at.id, x = at.px, y = at.py }, { zone = tmap, x = tx, y = ty }
				for _, st in ipairs(plan.steps) do
					if st.kind == "walk" then
						local p, q = st.from or start, st.to or finish
						local w = walkLegs(p.zone, p.x, p.y, q.zone, q.x, q.y)
						if not w then
							trip = nil
							break
						end
						for _, l in ipairs(w.legs) do
							trip.legs[#trip.legs + 1] = l
						end
						st.yards = w.yards
						trip.yards = trip.yards + w.yards
						trip.seconds = trip.seconds + w.yards / speed
					elseif st.kind == "fly" then
						trip.seconds = trip.seconds + st.seconds + G.ON_GROUND * (#st.hops - 1)
					else
						trip.seconds = trip.seconds + st.wait + st.seconds
					end
				end
				if trip and (not best or trip.seconds < best.seconds) then
					best = trip
				end
			end
		end
		if not best then
			say("no walk joins you to %s %.1f, %.1f.", zoneName(tmap), tx * 100, ty * 100)
			return
		end
		drawLegs(best.legs)
		local where = string.format("%s %.1f, %.1f", zoneName(tmap), tx * 100, ty * 100)
		if best.steps then
			local parts = {}
			for _, st in ipairs(best.steps) do
				local dest = st.to and st.to.name or where
				if st.kind == "walk" then
					parts[#parts + 1] = string.format("walk %d yards to %s", st.yards, dest)
				elseif st.kind == "fly" then
					parts[#parts + 1] = string.format("fly to %s (%d flight%s, about %.1f min%s, %s)", dest, #st.hops - 1, #st.hops > 2 and "s" or "",
						st.seconds / 60, measured and "" or " at a guessed flight speed", money(st.copper))
				else
					parts[#parts + 1] = string.format("take %s (waiting about %.1f min, then %.1f min)", st.name, st.wait / 60, st.seconds / 60)
				end
			end
			say("%s: about %.1f min in all%s.", table.concat(parts, ", "), best.seconds / 60,
				direct and string.format("; walking all the way %.1f min", direct.yards / speed / 60) or "")
		else
			local names = {}
			for _, leg in ipairs(best.legs) do
				if names[#names] ~= zoneName(leg.map) then
					names[#names + 1] = zoneName(leg.map)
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
		local ox, oy = zone and pinOn(zone)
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
		local d = G.StopDistances(at.z, stops, at.w, at.h, rule.speed * rule.respawn, pause)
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
				shown[#shown + 1] = { x = a.x, y = a.y }
				if #l.stops > 1 then
					local r = G.Route(at.z, a.x, a.y, b.x, b.y, at.w, at.h, 1, pause)
					if r then
						for j = 1, #r.points do
							points[#points + 1] = r.points[j]
						end
					end
				end
			end
			paths[#paths + 1] = { points = points, color = LOOP_COLORS[(i - 1) % #LOOP_COLORS + 1] }
			say("loop %d: %d stops, %d node spots, lap %.1f min, about %d nodes an hour.", i, #l.stops, l.nodes, l.lap / 60, l.perHour)
		end
		ns.Show({ map = at.id, paths = paths, stops = shown })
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
events:RegisterEvent("PLAYER_CONTROL_GAINED")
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
	elseif event == "PLAYER_CONTROL_GAINED" then
		ns.TaxiCheck()
	elseif event == "ADDON_LOADED" and name == ADDON then
		ForeverWalkDB = ForeverWalkDB or {}
		ForeverWalkCharDB = type(ForeverWalkCharDB) == "table" and ForeverWalkCharDB or {}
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
