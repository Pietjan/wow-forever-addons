-- ForeverWalk: walking routes and farming loops from the game's own
-- terrain and collision. The routes are ForeverData's (ForeverData.Routes:
-- the walk graph `forever walk` in wow-forever-data writes, and the search
-- over it); here are the commands, the drawing and what a character knows
-- of flights. All work runs in slices of a few
-- milliseconds a frame, so nothing stalls the game.
--
--   /walk               route to your map pin, wherever it is: one search
--                       over the world's walk graph with the flight
--                       masters, boats and zeppelins in it; from then on
--                       the route follows the pin each time it moves (a
--                       guide setting it on its next goal)
--   /walk nofly         the same, walking all the way (lifts are walking)
--   /walk 45.8 46.3     route to that spot on your zone's map (the pin is no
--                       longer followed)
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

local Routes = ForeverData and ForeverData.Routes
if not (Routes and Routes.RequireContract and Routes.RequireContract(1)) then
	-- No walking routes to read (a ForeverData from before it had them, or
	-- an install cut short): say so at login and at each command, and do
	-- nothing else.
	local function sorry()
		DEFAULT_CHAT_FRAME:AddMessage("|cffffd100ForeverWalk:|r ForeverData's walking routes cannot be read "
			.. "(an older ForeverData, or an install cut short). Install ForeverData again.")
	end
	SLASH_FOREVERWALK1 = "/walk"
	SlashCmdList.FOREVERWALK = sorry
	SLASH_FOREVERWALKFARM1 = "/farm"
	SlashCmdList.FOREVERWALKFARM = sorry
	local teller = CreateFrame("Frame")
	teller:RegisterEvent("PLAYER_LOGIN")
	teller:SetScript("OnEvent", sorry)
	return
end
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
		if Routes.Map(id) then
			return id
		end
		local info = C_Map.GetMapInfo(id)
		id = info and info.parentMapID ~= 0 and info.parentMapID or nil
	end
end

-- Where the player is: the zone map (with walk data), its size in the
-- world and the player's spot on it; or nil and why not.
local function zoneAndPlayer()
	local zone = playerZone()
	if not zone then
		return nil, "no walk data for where you are"
	end
	local w, h = C_Map.GetMapWorldSize(zone)
	local pos = C_Map.GetPlayerMapPosition(zone, "player")
	if not (w and w > 0 and pos) then
		return nil, "cannot place you on this map"
	end
	local px, py = pos:GetXY()
	return { id = zone, w = w, h = h, px = px, py = py }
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
	if not wp then
		return nil
	end
	local map = wp.uiMapID
	local x, y = xy(wp.position)
	if not x then
		return nil
	end
	if Routes.Map(map) then
		return map, x, y
	end
	local ok, info = pcall(C_Map.GetMapInfoAtPosition, map, x, y)
	if not (ok and info and Routes.Map(info.mapID)) then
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
	local map = Routes.Map(zone)
	return map and map.name or tostring(zone)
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

-- walkTo routes from the player to (tx, ty) on zone tmap, with flights,
-- boats and zeppelins when fly is set. Quiet (following the pin) it says
-- nothing, and takes the old route away when there is no new one.
local function walkTo(tmap, tx, ty, fly, quiet)
	local say = quiet and function() end or say
	run(function()
		local at, why = zoneAndPlayer()
		if not at then
			if quiet then
				ns.Show(nil)
			end
			say("%s.", why)
			return
		end
		-- the player may be in the rooms over the map the game gives (at the
		-- top of an Undercity lift): the subzone tells
		local from = Routes.Place(at.id, at.px, at.py, GetSubZoneText and GetSubZoneText() or nil)
		local to = Routes.Place(tmap, tx, ty)
		if not (from and to) then
			if quiet then
				ns.Show(nil)
			end
			say("no walk data for %s.", zoneName(from and tmap or at.id))
			return
		end
		local flySpeed, measured = ns.FlySpeed()
		local best, whyNot = Routes.Travel(from, to, {
			speed = ForeverWalkDB.speed, pause = pause,
			fly = fly and { side = UnitFactionGroup("player"), known = ns.Known(), speed = flySpeed } or nil,
		})
		local where = string.format("%s %.1f, %.1f", zoneName(tmap), tx * 100, ty * 100)
		if not best then
			if quiet then
				ns.Show(nil)
			end
			say("cannot get to %s: %s.", where, whyNot)
			return
		end
		local paths, rides = {}, false
		for _, st in ipairs(best.steps) do
			if st.kind == "walk" then
				paths[#paths + 1] = { continent = st.continent, points = st.points, color = ROUTE_COLOR }
			else
				rides = true
			end
		end
		ns.Show({ paths = paths })
		if rides then
			local parts = {}
			for _, st in ipairs(best.steps) do
				if st.kind == "walk" then
					parts[#parts + 1] = string.format("walk %d yards to %s", st.yards, st.to or where)
				elseif st.kind == "fly" then
					parts[#parts + 1] = string.format("fly to %s (%d flight%s, about %.1f min%s, %s)", st.to, #st.hops - 1, #st.hops > 2 and "s" or "",
						st.seconds / 60, measured and "" or " at a guessed flight speed", money(st.copper))
				elseif st.kind == "lift" then
					parts[#parts + 1] = string.format("take the lift (about %d s)", st.wait + st.seconds)
				else
					parts[#parts + 1] = string.format("take %s (waiting about %.1f min, then %.1f min)", st.name, st.wait / 60, st.seconds / 60)
				end
			end
			say("%s: about %.1f min in all%s.", table.concat(parts, ", "), best.seconds / 60,
				best.walking and string.format("; walking all the way %.1f min", best.walking / 60) or "")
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

local function walkToPin(fly, quiet)
	local tmap, px, py = pinTarget()
	if not tmap then
		-- a pin on a map without walk data may still lie on this zone's
		local zone = playerZone()
		local ox, oy
		if zone then
			ox, oy = pinOn(zone) -- not `zone and pinOn(zone)`: that keeps the x alone
		end
		if not ox then
			if quiet then
				ns.Show(nil)
			else
				say("set a map pin first, or give /walk x y.")
			end
			return
		end
		tmap, px, py = zone, ox, oy
	end
	walkTo(tmap, px, py, fly, quiet)
end

---------------------------------------------------------------------------
-- Following the map pin: after /walk to the pin, each time the pin moves
-- the route is made again to where it now is, once the pin has stayed put
-- FOLLOW_AFTER seconds (a guide moves it to the nearest of a goal's places
-- as one walks). No pin, no route. Kept for the character over a reload;
-- /walk clear, /walk x y and a farming loop end it.
---------------------------------------------------------------------------
local FOLLOW_AFTER = 1
local followed -- the pin the route was last made to: {map, x, y}
local wait -- the newest pin move's own token: an older one's timer does nothing

local function pinNow()
	local wp = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
	if not wp then
		return nil
	end
	local x, y = xy(wp.position)
	if x then
		return { map = wp.uiMapID, x = x, y = y }
	end
end

local function followPin()
	local fly = ForeverWalkCharDB.follow
	if fly == nil then
		return
	end
	local now = pinNow()
	if now and followed and now.map == followed.map and math.abs(now.x - followed.x) < 0.0005 and math.abs(now.y - followed.y) < 0.0005 then
		return
	end
	followed = now
	if not now then
		job = nil
		ns.Show(nil)
		return
	end
	walkToPin(fly, true)
end

local function followSoon()
	if ForeverWalkCharDB.follow == nil or not (C_Timer and C_Timer.After) then
		return
	end
	local mine = {}
	wait = mine
	C_Timer.After(FOLLOW_AFTER, function()
		if wait == mine then
			followPin()
		end
	end)
end

-- Starts following the pin (fly: with flights), or ends it (nil).
local function follow(fly)
	if fly ~= nil and ForeverWalkCharDB.follow == nil then
		say("the route follows your map pin from now on; /walk clear stops it.")
	end
	ForeverWalkCharDB.follow = fly
	followed = fly ~= nil and pinNow() or nil
	wait = nil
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
		follow(nil)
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
		follow(nil)
		walkTo(zone, tonumber(x) / 100, tonumber(y) / 100, true)
	elseif msg == "" or msg == "nofly" then
		local fly = msg == ""
		walkToPin(fly)
		if pinNow() then
			follow(fly)
		end
	elseif msg == "flights" then
		flightsReport()
	else
		say("/walk (to your map pin), /walk nofly, /walk x y, /walk flights, or /walk clear.")
	end
end

---------------------------------------------------------------------------
-- /farm
---------------------------------------------------------------------------

local function farm(names)
	run(function()
		local at, why = zoneAndPlayer()
		local kinds
		if at then
			kinds, why = Routes.FarmKinds(at.id, pause)
		end
		if not kinds then
			say("%s.", why)
			return
		end
		local wanted, missing = {}, {}
		for _, name in ipairs(names) do
			local found
			for kind in pairs(kinds) do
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
		local db = ForeverWalkDB
		say("working out loops for %s...", table.concat(wanted, ", "))
		local loops, whyNot = Routes.Farm(at.id, wanted, {
			respawn = db.respawn * 60, occupied = db.occupied, speed = db.speed, gather = db.gather, count = LOOPS, pause = pause,
		})
		if not loops then
			say("%s.", whyNot)
			return
		end
		if #loops == 0 then
			say("no loop found.")
			return
		end
		-- each stop is in one loop: a loop is made of stops the ones before it left
		local paths, shown, measured = {}, {}, {}
		for i, l in ipairs(loops) do
			for _, s in ipairs(l.stops) do
				measured[#measured + 1] = { x = s.x, y = s.y, nodes = s.nodes, loops = { [i] = true } }
				shown[#shown + 1] = { continent = s.continent, wx = s.wx, wy = s.wy }
			end
			paths[#paths + 1] = { continent = l.continent, points = l.points, color = LOOP_COLORS[(i - 1) % #LOOP_COLORS + 1] }
			say("loop %d: %d stops, %d node spots, lap %.1f min, about %d nodes an hour.", i, #l.stops, l.nodes, l.lap / 60, l.perHour)
		end
		ns.Show({ paths = paths, stops = shown })
		ns.StartRun(at.id, at.w, at.h, measured, loops, wanted)
		say("dials: respawn %g min, %d%% of spots up, %g yd/s, %g s a node (guesses until measured).",
			ForeverWalkDB.respawn, ForeverWalkDB.occupied * 100, ForeverWalkDB.speed, ForeverWalkDB.gather)
	end)
end

local function listKinds()
	run(function()
		local at, why = zoneAndPlayer()
		local found
		if at then
			found, why = Routes.FarmKinds(at.id, pause)
		end
		if not found then
			say("%s.", why)
			return
		end
		local kinds = {}
		for kind, stops in pairs(found) do
			kinds[#kinds + 1] = string.format("%s (%d)", kind, stops)
		end
		table.sort(kinds)
		local map = Routes.Map(at.id)
		say("%s: %s.", map and map.name or "this zone", #kinds > 0 and table.concat(kinds, ", ") or "no farm stops")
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
		follow(nil)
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
		follow(nil)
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
events:RegisterEvent("USER_WAYPOINT_UPDATED")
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
	elseif event == "USER_WAYPOINT_UPDATED" then
		followSoon()
	elseif event == "ADDON_LOADED" and name == ADDON then
		ForeverWalkDB = ForeverWalkDB or {}
		ForeverWalkCharDB = type(ForeverWalkCharDB) == "table" and ForeverWalkCharDB or {}
		if type(ForeverWalkCharDB.follow) ~= "boolean" then
			ForeverWalkCharDB.follow = nil
		end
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
		followSoon()
	end
end)
