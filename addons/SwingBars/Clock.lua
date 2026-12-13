-- One hand's swing clock: when the last swing landed and how long until the
-- next. Times are GetTime() seconds; nothing here touches the game, so the
-- offline test drives it with made-up times.
--
-- The game says when a swing lands (PLAYER_SWING, with the time to the next
-- one). Between swings two things move the next one:
-- - haste coming or going mid-swing (Flurry, an enrage, a slow): the part of
--   the swing already done stays done and the rest runs at the new speed.
--   That is how later WoW servers scale a running swing; whether Forever's
--   does is not yet seen in game, and the next PLAYER_SWING sets the clock
--   right either way. The default bars ignore haste until the next swing.
-- - a weapon swap: a whole new swing from that moment, as the default bars
--   do it.
-- Once the time is up and no swing came (out of range, facing away, a cast
-- holding it), the clock says so instead of starting over.

local _, ns = ...

local Clock = {}
Clock.__index = Clock

function ns.NewClock()
	return setmetatable({}, Clock)
end

-- A swing landed at `now`; the next is `duration` seconds away.
function Clock:Swing(now, duration)
	if type(duration) ~= "number" or duration <= 0 then
		return
	end
	self.start, self.duration = now, duration
end

-- The weapon's speed is now `duration` a swing. False when nothing moved.
function Clock:Rescale(now, duration)
	if not self.start or type(duration) ~= "number" or duration <= 0 then
		return false
	end
	if math.abs(duration - self.duration) < 0.001 then
		return false
	end
	local done = math.min((now - self.start) / self.duration, 1)
	self.start = now - done * duration
	self.duration = duration
	return true
end

-- A weapon swap: a whole swing from `now`, if a swing was being timed.
function Clock:Restart(now, duration)
	if self.start then
		self:Swing(now, duration or self.duration)
	end
end

function Clock:Clear()
	self.start, self.duration = nil, nil
end

function Clock:Known()
	return self.start ~= nil
end

-- How far the swing is: the part done (0 to 1), seconds left, and whether
-- it is due (the time is up and no swing has come yet). Nil when no swing
-- has been seen.
function Clock:Progress(now)
	if not self.start then
		return nil
	end
	local left = self.start + self.duration - now
	if left <= 0 then
		return 1, 0, true
	end
	return 1 - left / self.duration, left, false
end
