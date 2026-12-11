-- /bless test: a made-up raid in the bar and the assignment window, to see
-- and try both without a group. Nothing is cast and nothing is sent: a
-- click on the bar pretends the cast (the names turn green), and edits in
-- the window change only the made-up assignments. Your real assignments,
-- overrides and the group's state are set aside and come back when the
-- test ends (/bless test again). Incoming messages are ignored meanwhile;
-- the end of the test asks the group for everything again.
local _, ns = ...

local saved -- the real state while testing
local fake -- name -> { blessing, expires } of the made-up members

-- name, class, seconds of my blessing left (nil = missing), flags.
local PEOPLE = {
	{ "Cy Dawn", "PALADIN", 45 * 60 },
	{ "Bo Stone", "WARRIOR", 52 * 60 },
	{ "Grom Axe", "WARRIOR", 3 * 60 },
	{ "Ru Quick", "ROGUE", nil },
	{ "Leaf Green", "DRUID", 40 * 60 },
	{ "Bark Oak", "DRUID", nil },
	{ "Pi Kind", "PRIEST", 58 * 60 },
	{ "Ma Frost", "MAGE", nil, far = true },
	{ "Wil Shade", "WARLOCK", nil, dead = true },
	{ "Sha Totem", "SHAMAN", 5 * 60 + 20 },
}

local function Member(i, name, class)
	return { unit = "blessingstest" .. i, name = name, short = ns.FirstName(name), class = ns.CLASS_ID[class], read = true }
end

function ns.StartTest()
	if ns.testMode then
		return
	end
	if InCombatLockdown() then
		ns.Print("not in combat.")
		return
	end
	saved = {
		assign = ns.assign, normal = ns.normal, pallys = ns.pallys, leaders = ns.leaders,
		members = ns.members, byClass = ns.byClass, memory = ns.memory, knowsGreater = ns.knowsGreater,
	}
	ns.testMode = true
	ns.assign, ns.normal, ns.pallys, ns.leaders = {}, {}, {}, {}
	ns.members, ns.byClass, ns.memory, ns.knowsGreater = {}, {}, {}, { true, true, true }
	for c = 1, ns.NUM_CLASSES do
		ns.byClass[c] = {}
	end
	local now = GetTime()
	fake = {}
	local me = Member(0, ns.me, "PALADIN")
	ns.members[1] = me
	fake[ns.me] = { expires = now + 30 * 60 }
	for i, p in ipairs(PEOPLE) do
		local m = Member(i, p[1], p[2])
		m.near, m.dead = not p.far, p.dead or false
		ns.members[#ns.members + 1] = m
		fake[m.name] = { expires = p[3] and (now + p[3]) or nil }
	end
	for _, m in ipairs(ns.members) do
		table.insert(ns.byClass[m.class], m)
	end
	-- Two paladins, you lead: every cell can be changed.
	ns.pallys[ns.me] = { ranks = { 6, 7, 1 }, free = false, symbols = 20 }
	ns.pallys["Cy Dawn"] = { ranks = { 2, 2, 1 }, free = false, symbols = 4 }
	ns.leaders[ns.me] = true
	for name, row in pairs(ns.AutoAssign({ ns.me, "Cy Dawn" })) do
		ns.assign[name] = row
	end
	-- "Might on the feral": an override on one druid.
	ns.normal[ns.me] = { [ns.CLASS_ID.DRUID] = { ["Bark Oak"] = 2 } }
	for _, m in ipairs(ns.members) do
		fake[m.name].blessing = ns.MyBlessingFor(m)
	end
	ns.RefreshTitle()
	ns.Print("test: a made-up raid. Clicks pretend to cast; window edits stay in the test. /bless test ends it.")
	ns.Update()
	ns.DrawGrid()
end

function ns.StopTest()
	if not ns.testMode then
		return
	end
	if InCombatLockdown() then
		ns.Print("not in combat.")
		return
	end
	for k, v in pairs(saved) do
		ns[k] = v
	end
	saved, fake = nil, nil
	ns.testMode = false
	ns.RefreshTitle()
	ns.ScanRoster()
	ns.MarkAllDirty()
	ns.Update()
	ns.DrawGrid()
	ns.Send("REQ")
	ns.SendSelf()
	ns.Print("test ended.")
end

-- Stands in for reading auras and range: the made-up times, and an edit
-- in the window makes that member need the new blessing.
function ns.TestRead(now)
	for _, m in ipairs(ns.members) do
		local f = fake[m.name]
		local b = ns.MyBlessingFor(m)
		if f.blessing ~= b then
			f.blessing, f.expires = b, nil
		end
		m.blessing = b
		m.expires = f.expires
		m.read = true
		m.offline = false
		m.castable = m.near and not m.dead
	end
end

-- A click on the bar while testing: the cast it would have made.
function ns.TestCast(casts, mouseButton)
	local cast = casts and ((mouseButton == "RightButton") and casts.normal or casts.left)
	if not cast then
		return
	end
	local until_ = GetTime() + ns.DURATION
	for _, m in ipairs(ns.members) do
		local hit
		if cast.greater then
			hit = m.class == casts.class and m.castable
		else
			hit = m.unit == cast.unit
		end
		if hit then
			-- A Greater Blessing replaces an override's blessing too.
			fake[m.name].blessing = cast.blessing
			fake[m.name].expires = until_
		end
	end
	ns.Update()
end
