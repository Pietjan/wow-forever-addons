-- Offline check that BuffNag's bar moves by its label only: the secure
-- icons and the bar take no drag, the label handle does, and a drag under
-- way ends (and is saved) when the bar hides. Loads the real BuffNag.lua
-- into a stand-in game whose frames record what is done to them.
-- Run: lua5.1 scripts/buffnag-drag-test.lua

local checks, failed = 0, 0
local function eq(what, got, want)
	checks = checks + 1
	if got ~= want then
		failed = failed + 1
		print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
	end
end

local Stub
Stub = setmetatable({}, { __index = function() return Stub end, __call = function() return Stub end })

-- A frame, texture or font string: remembers scripts, drag buttons,
-- shown state and calls; anything else answers with another fake.
local frames = {}
local Fake
local NUMBERS = { GetFrameLevel = 1, GetStringWidth = 100, GetWidth = 40, GetHeight = 40,
	GetScale = 1, GetEffectiveScale = 1, GetLeft = 0, GetBottom = 0 }
function Fake(kind, name, parent, template)
	local f = { kind = kind, name = name, parent = parent, template = template, scripts = {}, calls = {}, shown = true, drag = false }
	local methods = {
		SetScript = function(self, s, fn) self.scripts[s] = fn end,
		HookScript = function(self, s, fn) self.scripts[s] = fn end,
		GetScript = function(self, s) return self.scripts[s] end,
		RegisterForDrag = function(self, ...) self.drag = select("#", ...) > 0 and { ... } or false end,
		EnableMouse = function(self, on) self.mouse = on end,
		Show = function(self) self.shown = true end,
		Hide = function(self)
			local was = self.shown
			self.shown = false
			if was and self.scripts.OnHide then self.scripts.OnHide(self) end
			for _, child in ipairs(frames) do
				if child.parent == self and child.shown and child.scripts.OnHide then child.scripts.OnHide(child) end
			end
		end,
		SetShown = function(self, on) if on then self:Show() else self:Hide() end end,
		IsShown = function(self) return self.shown end,
		IsProtected = function() return false end,
		GetPoint = function() return "CENTER", nil, "CENTER", 10, 20 end,
		GetName = function(self) return self.name end,
		GetObjectType = function(self) return self.kind end,
	}
	return setmetatable(f, { __index = function(t, k)
		if methods[k] then return methods[k] end
		if NUMBERS[k] then return function() return NUMBERS[k] end end
		if k:match("^Create") then
			return function(self, ...)
				local child = Fake(k:sub(7), nil, self)
				frames[#frames + 1] = child
				return child
			end
		end
		return function(self, ...)
			t.calls[k] = (t.calls[k] or 0) + 1
		end
	end })
end

local env = setmetatable({}, { __index = function(_, k)
	local v = _G[k]
	if v ~= nil then return v end
	return Stub
end })
env._G = env
env.GetTime = function() return 1000 end
env.issecretvalue = function() return false end
env.InCombatLockdown = function() return false end
env.hooksecurefunc = function() end
env.ForeverSnap = nil
env.UIParent = Fake("Frame", "UIParent")
env.CreateFrame = function(kind, name, parent, template)
	local f = Fake(kind, name, parent, template)
	frames[#frames + 1] = f
	if name then env[name] = f end
	return f
end

local f = assert(io.open("addons/BuffNag/BuffNag.lua"))
local src = f:read("*a")
f:close()
src = src .. [[

BuffNagTest = {
	BarIcon = BarIcon, ApplyLayout = ApplyLayout, handle = handle, bar = bar,
	Setup = function(d) db = d end,
}
]]
local chunk = assert(loadstring(src, "BuffNag.lua"))
setfenv(chunk, env)
chunk("BuffNag", {})
local api = env.BuffNagTest
local db = { locked = false, scale = 1, point = { "CENTER", 0, 0 } }
api.Setup(db)

local icon = api.BarIcon(1)
eq("icon is a secure button", icon.template, "SecureActionButtonTemplate")
eq("icon takes no drag", icon.drag, false)
eq("icon has no drag start", icon.scripts.OnDragStart, nil)
eq("bar takes no drag", api.bar.drag, false)
eq("bar has no drag start", api.bar.scripts.OnDragStart, nil)
eq("handle hangs off the bar", api.handle.parent, api.bar)
eq("handle takes left drags", api.handle.drag and api.handle.drag[1], "LeftButton")
eq("handle takes the mouse", api.handle.mouse, true)

-- A drag on the handle, then the bar hides before the button comes up.
local stops = 0
api.bar.StopMovingOrSizing = function() stops = stops + 1 end
api.bar.StartMoving = function() end
api.bar:Show()
api.handle.scripts.OnDragStart(api.handle)
api.bar:Hide()
eq("hiding mid-drag ends the drag", stops, 1)
eq("and saves the place", db.point[2], 10)
api.handle.scripts.OnDragStop(api.handle)
eq("a late OnDragStop does nothing more", stops, 1)

-- Locked: the handle is hidden, and a hide with no drag does nothing.
db.locked = true
api.ApplyLayout()
eq("locked hides the handle", api.handle.shown, false)
eq("no stop without a drag", stops, 1)
db.locked = false
api.ApplyLayout()
eq("unlocked shows it", api.handle.shown, true)

print(("%d checks, %d failed"):format(checks, failed))
os.exit(failed == 0 and 0 or 1)
