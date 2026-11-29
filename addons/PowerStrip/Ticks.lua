-- PowerStrip's clock: when the next energy or mana tick comes, and how far
-- into the five seconds after a mana spell you are. No game calls in here;
-- PowerStrip.lua feeds it times and events, scripts/powerstrip-test.lua
-- checks it.
--
-- In a fight your power is a secret value: an addon may not compare it, so
-- it cannot see a gain as a gain. What it can see is that the power
-- changed (an event) and that you cast a spell (another event). A change
-- with no cast just before or just after it is taken for a tick. Ticks
-- come every TICK seconds, so a tick is believed only after two gaps in a
-- row that are a whole number of ticks long; until then, and on a client
-- whose regen does not come in ticks, Progress says nothing. Out of a
-- fight the values can be read, and a change that is a loss is never a
-- tick.

local _, ns = ...

local TICK = 2 -- seconds between ticks
local RULE = 5 -- seconds after a mana spell before mana comes back
local FIT = 0.15 -- how far off a whole number of ticks a gap may be
local CAST_WINDOW = 0.25 -- a change this close to a cast is the cast's cost
local SAME = 0.3 -- changes closer together than this are one tick
local NEEDED = 2 -- fitting gaps in a row before a tick is believed
local MISSES = 2 -- misfits in a row before a believed tick is dropped

local Ticks = {}
Ticks.__index = Ticks
Ticks.TICK, Ticks.RULE, Ticks.CAST_WINDOW = TICK, RULE, CAST_WINDOW

function ns.NewTicks()
	return setmetatable({ fits = 0, misses = 0 }, Ticks)
end

-- A spell of yours went off. costsMana starts the five seconds.
function Ticks:Cast(now, costsMana)
	self.lastCast = now
	if self.pending and now - self.pending < CAST_WINDOW then
		self.pending = nil -- that change was this spell's cost
	end
	if costsMana then
		self:Spent(now)
	end
end

-- Mana went down (seen out of a fight, with or without a cast).
function Ticks:Spent(now)
	self.ruleStart = now
end

-- The power changed. gained: true or false when the values could be read,
-- nil when they were secret.
function Ticks:Changed(now, gained)
	if gained == false then
		return
	end
	if self.lastCast and now - self.lastCast < CAST_WINDOW then
		return
	end
	if gained == nil then
		-- Wait a moment: the cast that caused it may only now be on its way.
		self.pending = self.pending or now
		return
	end
	self:Candidate(now)
end

function Ticks:Resolve(now)
	if self.pending and now - self.pending >= CAST_WINDOW then
		local at = self.pending
		self.pending = nil
		self:Candidate(at)
	end
end

function Ticks:Candidate(at)
	local last = self.last
	if last and at - last < SAME then
		return
	end
	if not last then
		self.last = at
		return
	end
	local gap = at - last
	local n = math.floor(gap / TICK + 0.5)
	if n >= 1 and math.abs(gap - n * TICK) <= FIT then
		self.fits = self.fits + 1
		self.misses = 0
		self.last = at
	elseif self.fits >= NEEDED then
		-- A believed tick and a change off its beat (a potion, a talent):
		-- keep the beat unless it keeps happening.
		self.misses = self.misses + 1
		if self.misses >= MISSES then
			self.fits, self.misses, self.last = 0, 0, at
		end
	else
		self.fits, self.last = 0, at
	end
end

function Ticks:Believed()
	return self.fits >= NEEDED
end

-- What to draw at time now: "rule" and how far into the five seconds,
-- "tick" and how far to the next tick (0 to 1), or nil.
function Ticks:Progress(now, mana)
	self:Resolve(now)
	if mana and self.ruleStart and now - self.ruleStart < RULE then
		return "rule", (now - self.ruleStart) / RULE
	end
	if self:Believed() then
		return "tick", ((now - self.last) % TICK) / TICK
	end
end
