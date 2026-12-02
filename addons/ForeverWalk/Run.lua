-- Run: measures a farming run against the dials. While /farm's loops are
-- shown, a sample a second of where the player is gives the yards walked
-- and the time spent moving (speed), which stops were passed within sight
-- (60 yd) and how many node spots those stops see; each gather of a herb
-- or ore the run is for counts, with the seconds from casting to the loot
-- window closing (gather). Gathers found / spots passed is the share of
-- spots holding a node when passed: occupied x min(1, lap / respawn) in the
-- yield model. A gather within a few yards of an earlier one (this run or
-- before, kept per zone) is the same spot back again, and the time between
-- is the most the respawn can be.
--
--   ns.StartRun(zone, w, h, stops, loops)  stops { x, y, nodes, loops = { [i] = true } }, loops { perHour, lap }
--   ns.EndRun()                            saves the run in ForeverWalkDB.runs
--   ns.RunReport()                         lines for /farm stats

local _, ns = ...

local SIGHT = 60 -- yards: the minimap shows tracked nodes this far
local LEAVE = 70 -- yards: a stop is passed again only after going this far off
local SAME_SPOT = 6 -- yards: gathers this close are of the same node spot
local IDLE = 60 -- seconds without moving or gathering that stop the clock
local KEEP_GATHERS = 3000 -- gathers kept per zone for respawn gaps
local KEEP_RUNS = 50
local GATHER_SPELLS = { ["Herb Gathering"] = true, ["Mining"] = true }

local IsSecret = issecretvalue or function() return false end
local function plain(v)
	if v == nil or IsSecret(v) then
		return nil
	end
	return v
end

local run -- the run being measured, or nil
local sent -- the gather being cast: { at, target }

local function where(r)
	local ok, pos = pcall(C_Map.GetPlayerMapPosition, r.zone, "player")
	pos = ok and plain(pos)
	if not pos then
		return nil
	end
	local x, y = pos:GetXY()
	x, y = plain(x), plain(y)
	if not x or (x == 0 and y == 0) then
		return nil
	end
	return x * r.w, y * r.h
end

function ns.StartRun(zone, w, h, stops, loops, kinds)
	ns.EndRun()
	local want = {}
	for _, k in ipairs(kinds) do
		want[k:lower()] = true
	end
	run = {
		zone = zone, w = w, h = h, stops = stops, loops = loops, want = want, kinds = kinds,
		started = GetTime(), seconds = 0, yards = 0, moving = 0, lastActive = GetTime(),
		inside = {}, lastPass = {}, laps = {}, passes = 0, spots = 0, loopPasses = {},
		gathers = 0, unnamed = 0, gatherSeconds = 0, timed = 0, gaps = {},
	}
end

-- Sample once a second.
local sampler = CreateFrame("Frame")
local since = 0
sampler:SetScript("OnUpdate", function(_, elapsed)
	since = since + elapsed
	if since < 1 or not run then
		return
	end
	local dt = since
	since = 0
	ns.SampleRun(dt)
end)

function ns.SampleRun(dt)
	local r = run
	if not r then
		return
	end
	local x, y = where(r)
	local now = GetTime()
	if not x then
		r.last = nil
		return
	end
	if r.last then
		local step = math.sqrt((x - r.last[1]) ^ 2 + (y - r.last[2]) ^ 2)
		if step < 50 * math.max(dt, 1) then -- faster is a flight or a port, not walking
			r.yards = r.yards + step
			if step > 0.5 then
				r.moving = r.moving + dt
				r.lastActive = now
			end
		end
	end
	r.last = { x, y }
	if now - r.lastActive <= IDLE then
		r.seconds = r.seconds + dt
	end
	for i, s in ipairs(r.stops) do
		local d = math.sqrt((s.x * r.w - x) ^ 2 + (s.y * r.h - y) ^ 2)
		if d <= SIGHT and not r.inside[i] then
			r.inside[i] = true
			r.passes = r.passes + 1
			r.spots = r.spots + s.nodes
			for l in pairs(s.loops) do
				r.loopPasses[l] = (r.loopPasses[l] or 0) + 1
			end
			if r.lastPass[i] then
				r.laps[#r.laps + 1] = now - r.lastPass[i]
			end
			r.lastPass[i] = now
		elseif d > LEAVE then
			r.inside[i] = nil
		end
	end
end

-- A gather of the run's herbs or ore, at the player's spot.
local function gathered(target)
	local r = run
	if target and not r.want[target:lower()] then
		return
	end
	r.gathers = r.gathers + 1
	r.lastActive = GetTime()
	if not target then
		r.unnamed = r.unnamed + 1
	end
	local x, y = where(r)
	if not x then
		return
	end
	local db = ForeverWalkDB
	db.gathers = type(db.gathers) == "table" and db.gathers or {}
	local log = db.gathers[r.zone] or {}
	db.gathers[r.zone] = log
	local t = time()
	for k = #log - 2, 1, -3 do
		if math.abs(log[k] - x) <= SAME_SPOT and math.abs(log[k + 1] - y) <= SAME_SPOT
			and (log[k] - x) ^ 2 + (log[k + 1] - y) ^ 2 <= SAME_SPOT * SAME_SPOT then
			r.gaps[#r.gaps + 1] = t - log[k + 2]
			break
		end
	end
	log[#log + 1], log[#log + 2], log[#log + 3] = math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10, t
	while #log > 3 * KEEP_GATHERS do
		table.remove(log, 1)
		table.remove(log, 1)
		table.remove(log, 1)
	end
end

function ns.RunEvent(event, unit, a, b, c)
	if not run then
		return
	end
	if event == "LOOT_CLOSED" then
		if sent and sent.done then
			local secs = GetTime() - sent.at
			if secs > 0 and secs < 15 then
				run.gatherSeconds, run.timed = run.gatherSeconds + secs, run.timed + 1
			end
			sent = nil
		end
		return
	end
	if unit ~= "player" then
		return
	end
	if event == "UNIT_SPELLCAST_SENT" then
		local spell = plain(c)
		local name = spell and C_Spell and C_Spell.GetSpellName and plain(C_Spell.GetSpellName(spell))
		if name and GATHER_SPELLS[name] then
			sent = { at = GetTime(), target = plain(a), cast = plain(b) }
		end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local spell = plain(b)
		local name = spell and C_Spell and C_Spell.GetSpellName and plain(C_Spell.GetSpellName(spell))
		if name and GATHER_SPELLS[name] and sent and not sent.done then
			sent.done = true
			gathered(sent.target)
		end
	elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
		if sent and not sent.done then
			sent = nil
		end
	end
end

local function median(list)
	if #list == 0 then
		return nil
	end
	local s = {}
	for i, v in ipairs(list) do
		s[i] = v
	end
	table.sort(s)
	return s[math.floor((#s + 1) / 2)]
end

-- Summary is the run's measures, as saved and reported.
local function summary(r)
	local best, most = nil, 0
	for l, n in pairs(r.loopPasses) do
		if n > most then
			best, most = l, n
		end
	end
	local minGap
	for _, g in ipairs(r.gaps) do
		minGap = minGap and math.min(minGap, g) or g
	end
	return {
		zone = r.zone, kinds = table.concat(r.kinds, ", "), date = date("%Y-%m-%d"),
		minutes = r.seconds / 60, gathers = r.gathers, unnamed = r.unnamed,
		perHour = r.seconds > 0 and r.gathers / r.seconds * 3600 or nil,
		loop = best, predicted = best and r.loops[best] and r.loops[best].perHour or nil,
		speed = r.moving > 0 and r.yards / r.moving or nil,
		gather = r.timed > 0 and r.gatherSeconds / r.timed or nil,
		passes = r.passes, spots = r.spots,
		found = r.spots > 0 and r.gathers / r.spots or nil,
		lap = median(r.laps),
		sameSpot = #r.gaps, minGap = minGap, medianGap = median(r.gaps),
		dials = { respawn = ForeverWalkDB.respawn, occupied = ForeverWalkDB.occupied, speed = ForeverWalkDB.speed, gather = ForeverWalkDB.gather },
	}
end

function ns.EndRun()
	local r = run
	run, sent = nil, nil
	if not r or (r.gathers == 0 and r.passes == 0) then
		return
	end
	local db = ForeverWalkDB
	db.runs = type(db.runs) == "table" and db.runs or {}
	table.insert(db.runs, summary(r))
	while #db.runs > KEEP_RUNS do
		table.remove(db.runs, 1)
	end
end

function ns.RunReport()
	local s
	if run then
		s = summary(run)
	else
		local runs = ForeverWalkDB.runs
		s = type(runs) == "table" and runs[#runs]
		if not s then
			return { "no farming run yet: /farm <herbs or ore> starts one." }
		end
	end
	local lines = {}
	lines[#lines + 1] = string.format("%s run (%s): %.0f min, %d gathered%s, %s an hour%s.",
		run and "this" or "last", s.kinds, s.minutes, s.gathers,
		s.unnamed > 0 and string.format(" (%d unnamed)", s.unnamed) or "",
		s.perHour and string.format("%.0f", s.perHour) or "?",
		s.predicted and string.format(" (loop %d said %d)", s.loop, s.predicted) or "")
	lines[#lines + 1] = string.format("speed %s yd/s while moving (dial %g), %s s a node (dial %g).",
		s.speed and string.format("%.1f", s.speed) or "?", s.dials.speed,
		s.gather and string.format("%.1f", s.gather) or "?", s.dials.gather)
	if s.found then
		local lapMin = s.lap and s.lap / 60
		local share = string.format("%d stops passed seeing %d node spots: %.0f%% held a node", s.passes, s.spots, s.found * 100)
		if lapMin then
			local back = math.min(1, lapMin / s.dials.respawn)
			lines[#lines + 1] = string.format("%s, at a %.1f min lap; with respawn %g min that is %.0f%% of spots up (dial %.0f%%).",
				share, lapMin, s.dials.respawn, math.min(1, s.found / back) * 100, s.dials.occupied * 100)
		else
			lines[#lines + 1] = share .. " (no stop passed twice yet, so no lap)."
		end
	end
	if s.sameSpot > 0 then
		lines[#lines + 1] = string.format("the same spot gathered again %d times, after %.1f min at the least (median %.1f): respawn is at most that.",
			s.sameSpot, s.minGap / 60, s.medianGap / 60)
	end
	return lines
end
