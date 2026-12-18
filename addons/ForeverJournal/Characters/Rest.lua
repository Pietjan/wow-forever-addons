-- ForeverJournal, Characters: rested experience of every character, also
-- while it is logged out.
--
-- What is read, for the character that is logged in: the rested pool
-- (GetXPExhaustion), the level's experience (UnitXPMax), whether it is
-- resting (IsResting: an inn or a city), and the rank of the Legacy talent
-- Well Rested. Read a few seconds after the loading screen, when any of
-- these change, and at logout, each with the server's time.
--
-- Between reads the pool is worked out, never read: logged out, the game
-- says nothing. The rule is Classic's, not yet checked in Forever:
--   - resting, 5% of the level's experience every 8 hours; elsewhere a
--     quarter of that;
--   - the pool stops at 150% of the level.
-- Well Rested (spell 1225478, node 110301 in the Legacy Adventure tree
-- 1188, 5 ranks; client build 1.60.1.71542) reads "accumulates 20% faster
-- and your rested experience cap is increased by 20%". The game's tooltip
-- says 20% at rank 5/5 (seen by the user 2026-12-18), so 20% is the whole
-- talent: taken as 4% a rank. Lower ranks are not seen; the cap is taken
-- as multiplied, 150% x 1.2 = 180% at 5/5, also not seen.
--
-- So it can be checked: at each login, what the rule said the pool would
-- be is kept beside what the game then said (char.restCheck), and the
-- side pane shows both.

local ADDON, root = ...
local ns = root.Chars or {}
root.Chars = ns

local IsSecret = issecretvalue or function() return false end

local SHARE = 0.05 -- of a level's experience, every BUBBLE seconds while resting
local BUBBLE = 8 * 3600
local AWAY = 0.25 -- the rate outside an inn or city
local CAP = 1.5 -- levels
local WELL_SPELL, WELL_NODE, WELL_FULL, WELL_RANKS = 1225478, 110301, 20, 5
local ADVENTURE_TREE = 1188 -- Constants.LegacyConsts.LEGACY_TREE_ADVENTURE_ID in 1.60.1
local READ_DELAY = 3

ns.WELL_SPELL = WELL_SPELL

local function Num(v)
	if type(v) == "number" and not IsSecret(v) then
		return v
	end
	return nil
end

local function Call(fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local ok, a, b, c = pcall(fn, ...)
	if ok then
		return a, b, c
	end
end

-- Well Rested's rank on this character: 0 when not learned, nil when the
-- game did not say.
function ns.WellRestedRank()
	local T = C_Traits
	if not T then
		return nil
	end
	local consts = Constants and Constants.LegacyConsts
	local tree = consts and Num(consts.LEGACY_TREE_ADVENTURE_ID) or ADVENTURE_TREE
	local config = Num(Call(T.GetConfigIDByTreeID, tree))
	if not config then
		return nil
	end
	local info = Call(T.GetNodeInfo, config, WELL_NODE)
	if type(info) ~= "table" then
		return nil
	end
	return Num(info.activeRank) or Num(info.currentRank) or Num(info.ranksPurchased)
end

-- How much faster rested experience comes, and how much higher its cap
-- is, in percent, for a rank of Well Rested.
function ns.WellRestedBonus(rank)
	local step = math.min(rank or 0, WELL_RANKS) * WELL_FULL / WELL_RANKS
	return step, step
end

local function Changed()
	if ns.Changed then
		ns.Changed()
	end
end

-- The pool as the rule has it at `now`, from a record r:
-- { amount, cap, max, fullAt (nil when full), perHour }.
local function Grown(r, now)
	local faster, bigger = ns.WellRestedBonus(r.rank)
	local cap = math.floor(r.max * CAP * (1 + bigger / 100) + 0.5)
	local perSecond = r.max * SHARE / BUBBLE * (r.resting and 1 or AWAY) * (1 + faster / 100)
	local grown = r.amount + math.max(0, now - r.at) * perSecond
	-- Never below what the game last said, if the rule's cap is too low.
	local amount = math.max(r.amount, math.min(cap, grown))
	local fullAt
	if amount < cap then
		fullAt = now + math.ceil((cap - amount) / perSecond)
	end
	return { amount = math.floor(amount), cap = cap, max = r.max, fullAt = fullAt, perHour = perSecond * 3600 }
end

-- A character's rested pool at `now`, or nil when it has never been read:
-- { amount, cap, max, share, capShare, full, fullAt, resting, rank, at }
-- (share and capShare in levels: 0.85 is 85% of a level); { top = true }
-- at the highest level.
function ns.RestOf(char, now)
	local r = char and char.rest
	if type(r) ~= "table" then
		return nil
	end
	if r.top then
		return { top = true, rank = r.rank, at = r.at }
	end
	if not (r.max and r.max > 0 and r.amount and r.at) then
		return nil
	end
	local g = Grown(r, now)
	return {
		amount = g.amount, cap = g.cap, max = g.max, share = g.amount / g.max, capShare = g.cap / g.max,
		full = g.fullAt == nil, fullAt = g.fullAt, resting = r.resting, rank = r.rank, at = r.at,
		level = r.level, check = char.restCheck,
	}
end

-- Reads this character's rested pool. The first read after a login is
-- kept beside what the rule said it would be (char.restCheck).
function ns.ReadRest()
	if not ns.db or not ns.me then
		return
	end
	local login = ns.restLogin
	local char, now = ns.Char(ns.me), ns.Now()
	local level = Num(UnitLevel and UnitLevel("player")) or 0
	local top = Num(GetMaxPlayerLevel and Call(GetMaxPlayerLevel)) or 60
	local old = type(char.rest) == "table" and char.rest or {}
	local rank = ns.WellRestedRank()
	if rank == nil then
		rank = old.rank -- not said now: what was read before stands
	end
	if level <= 0 then
		return
	end
	if level >= top then
		char.rest = { at = now, top = true, rank = rank, level = level }
		Changed()
		return
	end
	local max = Num(UnitXPMax and UnitXPMax("player"))
	if not max or max <= 0 then
		return
	end
	local amount = Num(GetXPExhaustion and GetXPExhaustion()) or 0
	if login and not old.top and old.max and old.at and old.level == level and now - old.at >= 3600 then
		local was = Grown(old, now)
		char.restCheck = {
			at = now, hours = (now - old.at) / 3600, resting = old.resting, rank = old.rank, max = max,
			from = old.amount, expected = was.amount, seen = amount,
		}
	end
	ns.restLogin = nil
	char.rest = {
		at = now, amount = amount, max = max, xp = Num(UnitXP and UnitXP("player")), level = level,
		resting = (IsResting and IsResting()) == true, rank = rank,
	}
	Changed()
end

ns.REST_EVENTS = { UPDATE_EXHAUSTION = true, PLAYER_UPDATE_RESTING = true, PLAYER_XP_UPDATE = true, PLAYER_LOGOUT = true }

-- Track.lua's OnEvent hands these on, with PLAYER_LOGIN,
-- PLAYER_ENTERING_WORLD and PLAYER_LEVEL_UP.
function ns.RestEvent(event)
	if event == "PLAYER_LOGIN" then
		ns.restLogin = true
	elseif event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(READ_DELAY, function() ns.ReadRest() end)
	elseif event == "PLAYER_LOGOUT" then
		ns.ReadRest()
	elseif event == "PLAYER_LEVEL_UP" or ns.REST_EVENTS[event] then
		ns.Later(ns.ReadRest, 1)
	end
end
