-- Flights in the game: which flight masters a character knows, and how
-- fast a flight is. ForeverData's routes (ForeverData.Routes) call nothing
-- in the game and keep nothing, so Routes.Travel is told both.
--
-- The game gives no flight speed: each flight is timed (taking off to
-- landing: ns.WatchFlight) and the yards a second it flew are kept; until
-- then the speed is the routes' guess (Routes.DEFAULT_FLY_SPEED). Which flight
-- masters a character knows is read whenever a flight master's map opens;
-- before that, all of its side's count as known.

local _, ns = ...

local Routes = ForeverData and ForeverData.Routes -- Core.lua stands the addon down when it cannot be read

local KEEP_FLIGHTS = 100
local WATCH = 0.25 -- seconds between two looks at a flight under way
local BOARD = 10 -- seconds a flight taken has to leave the ground
local taxiNodes -- the open flight master's map: its nodes
local flight -- the flight under way: { from, to, took, air }
local watcher, since -- the frame that looks at it, made at the first flight taken

-- ns.Known gives the known() for Routes.Travel: which flight masters count.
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
		return Routes.DEFAULT_FLY_SPEED, false
	end
	table.sort(list)
	return list[math.floor((#list + 1) / 2)], true, #list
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
	local seconds, yards = now - fl.air, Routes.FlightYards(fl.from, fl.to)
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
