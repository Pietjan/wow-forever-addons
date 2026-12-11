-- Who in the group needs which of my blessings, and whom to cast on next.
--
-- My blessings on a unit are read with the "HELPFUL|PLAYER" filter. When
-- the game hides aura data (in combat, in instances) the last reading is
-- kept and counted down; my own casts restart it (60 minutes). A unit
-- whose blessing state was never read counts as missing.
local _, ns = ...

local IsSecret = issecretvalue or function() return false end

ns.members = {} -- list of { unit, name, short, class } in group order
ns.byClass = {} -- class -> list of members
ns.memory = {} -- name -> { blessing = b, expires = t } from the last reading

local function Safe(fn, default, ...)
	if not fn then
		return default
	end
	local ok, value = pcall(fn, ...)
	if not ok or value == nil or IsSecret(value) then
		return default
	end
	return value
end

-- First name only, as the other Forever addons show players.
function ns.FirstName(name)
	return (name and name:match("^(%S+)")) or name or "?"
end

function ns.ScanRoster()
	if ns.testMode then
		return
	end
	wipe(ns.members)
	for c = 1, ns.NUM_CLASSES do
		ns.byClass[c] = ns.byClass[c] or {}
		wipe(ns.byClass[c])
	end
	wipe(ns.leaders)
	local units = {}
	if IsInRaid() then
		for i = 1, 40 do
			units[#units + 1] = "raid" .. i
		end
	else
		units[1] = "player"
		for i = 1, 4 do
			units[#units + 1] = "party" .. i
		end
	end
	local raid = IsInRaid()
	for i, unit in ipairs(units) do
		if Safe(UnitExists, false, unit) then
			local name = ns.Key(Safe(GetUnitName, nil, unit, true))
			local _, class = UnitClass(unit)
			local classId = class and not IsSecret(class) and ns.CLASS_ID[class]
			if name and classId then
				local m = { unit = unit, name = name, short = ns.FirstName(name), class = classId }
				ns.members[#ns.members + 1] = m
				table.insert(ns.byClass[classId], m)
			end
			if name then
				if raid then
					local _, rank = GetRaidRosterInfo(i)
					if rank and not IsSecret(rank) and rank > 0 then
						ns.leaders[name] = true
					end
				elseif Safe(UnitIsGroupLeader, false, unit) then
					ns.leaders[name] = true
				end
			end
		end
	end
end

-- The paladins in the group, by name, sorted, me first.
function ns.GroupPaladins()
	local list = {}
	for _, m in ipairs(ns.members) do
		if m.class == ns.CLASS_ID.PALADIN and ns.pallys[m.name] then
			list[#list + 1] = m.name
		end
	end
	if #ns.members == 0 and ns.pallys[ns.me] then
		list[1] = ns.me
	end
	table.sort(list, function(a, b)
		if a == ns.me or b == ns.me then
			return a == ns.me
		end
		return a < b
	end)
	return list
end

-- The blessing I am to give this member: a per-player one first, else the
-- one for their class. 0 for none.
function ns.MyBlessingFor(m)
	local per = ns.normal[ns.me] and ns.normal[ns.me][m.class]
	local b = per and per[m.name]
	if not b then
		b = ns.Row(ns.me)[m.class] or 0
	end
	if ns.BLESSINGS[b] then
		return b
	end
	return 0
end

-- For other addons (BuffNag): the blessing I owe a unit, by the
-- assignments, also alone. Returns the normal and the Greater spell name;
-- false when I owe it none; nil when Blessings has no say (not a paladin,
-- test mode, an unknown or unreadable unit), so the caller decides on its
-- own.
BlessingsAPI = {}
function BlessingsAPI.BlessingFor(unit)
	if not (ns.isPaladin and ns.me) or ns.testMode or not unit then
		return nil
	end
	local name = ns.Key(Safe(GetUnitName, nil, unit, true))
	local ok, _, class = pcall(UnitClass, unit)
	local classId = ok and class and not IsSecret(class) and ns.CLASS_ID[class]
	if not (name and classId) then
		return nil
	end
	local b = ns.MyBlessingFor({ name = name, class = classId })
	if b == 0 then
		return false
	end
	if not ns.spellName[b] then
		return nil
	end
	return ns.spellName[b], ns.greaterName[b]
end

ns.spellName = {} -- blessing -> normal spell name
ns.greaterName = {} -- blessing -> greater spell name
ns.icon = {} -- blessing -> icon of the normal spell
ns.greaterIcon = {}

function ns.LoadSpellNames()
	for b, info in pairs(ns.BLESSINGS) do
		local normal = C_Spell.GetSpellInfo(info.normal[1])
		local greater = C_Spell.GetSpellInfo(info.greater[1])
		ns.spellName[b] = normal and normal.name
		ns.icon[b] = normal and normal.iconID
		ns.greaterName[b] = greater and greater.name
		ns.greaterIcon[b] = greater and greater.iconID
	end
end

-- Reads my blessing on one member into m.expires (seconds since GetTime's
-- zero, math.huge when it has no end, nil when missing) and m.read.
function ns.ReadMember(m, now)
	local b = ns.MyBlessingFor(m)
	m.blessing = b
	if b == 0 then
		m.expires, m.read = nil, true
		return
	end
	local want, wantGreater = ns.spellName[b], ns.greaterName[b]
	local found, readable = nil, true
	local ok = pcall(function()
		for i = 1, 40 do
			local aura = C_UnitAuras.GetAuraDataByIndex(m.unit, i, "HELPFUL|PLAYER")
			if not aura then
				break
			end
			local name = aura.name
			if IsSecret(name) then
				readable = false
				return
			end
			if name == want or name == wantGreater then
				local e = aura.expirationTime
				if IsSecret(e) then
					readable = false
					return
				end
				found = (e and e > 0) and e or math.huge
				return
			end
		end
	end)
	local mem = ns.memory[m.name]
	if ok and readable then
		m.expires, m.read = found, true
		if found then
			ns.memory[m.name] = { blessing = b, expires = found }
		else
			ns.memory[m.name] = nil
		end
	else
		m.read = false
		if mem and mem.blessing == b and mem.expires > now then
			m.expires = mem.expires
		else
			m.expires = nil
		end
	end
end

-- Notes a cast of mine on a member (or a whole class for a Greater one) so
-- hidden auras still count down from it.
function ns.NoteCast(blessing, name, class, now)
	local function Note(m)
		if ns.MyBlessingFor(m) == blessing then
			ns.memory[m.name] = { blessing = blessing, expires = now + ns.DURATION }
			m.expires = now + ns.DURATION
		end
	end
	if class then
		for _, m in ipairs(ns.byClass[class] or {}) do
			Note(m)
		end
	else
		for _, m in ipairs(ns.members) do
			if m.name == name then
				Note(m)
			end
		end
	end
end

-- Range, life and connection of one member, for casting decisions.
function ns.ReadReach(m)
	local spell = ns.spellName[m.blessing ~= 0 and m.blessing or 3] or ns.spellName[2]
	m.dead = Safe(UnitIsDeadOrGhost, false, m.unit)
	-- Blessings fall off on death. Forget the remembered one, so a player
	-- who is resurrected or soulstoned mid-fight shows as missing even while
	-- the game hides auras (UnitIsDeadOrGhost is never secret: API docs).
	if m.dead then
		ns.memory[m.name] = nil
		m.expires = nil
	end
	m.offline = not Safe(UnitIsConnected, true, m.unit)
	if m.unit == "player" then
		m.near = true
	else
		local r = spell and Safe(C_Spell.IsSpellInRange, nil, spell, m.unit)
		m.near = (r == true or r == 1)
	end
	m.castable = m.near and not m.dead and not m.offline
end

-- How a member stands: "missing", "low", "ok" or "none" (no blessing of mine).
function ns.State(m, now)
	if not m.blessing or m.blessing == 0 then
		return "none"
	end
	if not m.expires or m.expires <= now then
		return "missing"
	end
	if m.expires - now < ns.LOW then
		return "low"
	end
	return "ok"
end

-- Sort key: missing before low before ok; then least time left.
local ORDER = { missing = 1, low = 2, ok = 3, none = 4 }
local function Before(a, b, now)
	if (a.dead or false) ~= (b.dead or false) then
		return not a.dead -- the dead last
	end
	local sa, sb = ns.State(a, now), ns.State(b, now)
	if sa ~= sb then
		return ORDER[sa] < ORDER[sb]
	end
	local ea, eb = a.expires or 0, b.expires or 0
	if ea ~= eb then
		return ea < eb
	end
	return a.name < b.name
end

-- What a class row shows and casts.
-- Returns a summary table:
--   blessing      the class blessing (the most common one of mine there)
--   members       sorted, neediest first
--   need          how many are missing or low
--   missing       how many are missing
--   soonest       least time left over those that have it (or nil)
--   normal        { spell, unit } for one target, or nil
--   greater       { spell, unit } for the class, or nil
function ns.ClassSummary(class, now, haveSymbol)
	local list = {}
	local counts = {}
	for _, m in ipairs(ns.byClass[class] or {}) do
		if m.blessing and m.blessing ~= 0 then
			list[#list + 1] = m
			counts[m.blessing] = (counts[m.blessing] or 0) + 1
		end
	end
	if #list == 0 then
		return nil
	end
	table.sort(list, function(a, b)
		return Before(a, b, now)
	end)
	local s = { members = list, need = 0, missing = 0, class = class }
	local best = 0
	for b, n in pairs(counts) do
		if n > best or (n == best and b < (s.blessing or 99)) then
			s.blessing, best = b, n
		end
	end
	s.dead = 0
	for _, m in ipairs(list) do
		local st = ns.State(m, now)
		-- The dead need nothing until they are up again: not counted, not red.
		if m.dead then
			s.dead = s.dead + 1
		elseif st == "missing" then
			s.missing = s.missing + 1
			s.need = s.need + 1
		elseif st == "low" then
			s.need = s.need + 1
		end
		if m.expires and m.expires > now and (not s.soonest or m.expires < s.soonest) then
			s.soonest = m.expires
		end
	end
	-- One target: the neediest member I can reach; when nobody needs it, the
	-- one with the least time left, so a click still refreshes someone.
	for _, m in ipairs(list) do
		if m.castable then
			s.normal = { spell = ns.spellName[m.blessing], unit = m.unit, name = m.name, blessing = m.blessing }
			break
		end
	end
	-- The whole class: a Greater Blessing on a reachable member, when known
	-- and a Symbol of Kings is in the bags.
	if haveSymbol and s.blessing and ns.knowsGreater and ns.knowsGreater[s.blessing] then
		for _, m in ipairs(list) do
			if m.castable and m.blessing == s.blessing then
				s.greater = { spell = ns.greaterName[s.blessing], unit = m.unit, name = m.name, blessing = s.blessing }
				break
			end
		end
	end
	return s
end

-- The one cast that matters most across all classes, for the Next button:
-- a missing blessing before a running-out one; a Greater Blessing when two
-- or more of that class need it. nil when nobody reachable needs anything.
function ns.NextCast(summaries, now)
	local pick, pickState, pickExpires
	for _, s in ipairs(summaries) do
		local target = s.normal
		if target then
			local m
			for _, x in ipairs(s.members) do
				if x.unit == target.unit then
					m = x
					break
				end
			end
			local st = ns.State(m, now)
			if st == "missing" or st == "low" then
				local e = m.expires or 0
				if not pick or ORDER[st] < ORDER[pickState] or (st == pickState and e < pickExpires) then
					pick, pickState, pickExpires = s, st, e
				end
			end
		end
	end
	if not pick then
		return nil
	end
	if pick.greater and pick.need >= 2 then
		return pick.greater, true, pick
	end
	return pick.normal, false, pick
end
