-- Offline checks for PowerStrip: Ticks.lua's clock on made-up event
-- times, then the addon's files loaded on a stand-in game and its events
-- fired, checking when the strip shows and which mark it draws. How it
-- looks (size, colours, the spark's glow) is not checked here.
--   lua5.1 scripts/powerstrip-test.lua
local dir = "addons/PowerStrip/"
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local function near(a, b)
	return a ~= nil and math.abs(a - b) < 1e-6
end

-- Ticks.lua alone --------------------------------------------------------------

local tns = {}
assert(loadfile(dir .. "Ticks.lua"))("PowerStrip", tns)

-- Each case its own closure, run by name.
local function run(name, fn)
	local ok, err = pcall(fn)
	check(name, ok, err)
end

local function ticksOnBeat(secret)
	return function()
		local t = tns.NewTicks()
		local gained = (not secret) or nil
		t:Changed(10, gained)
		t:Progress(10.5) -- resolves a pending change
		check("one change is no beat", t:Progress(10.6) == nil)
		t:Changed(12.05, gained)
		t:Progress(12.4)
		check("one gap is no beat", t:Progress(12.5) == nil)
		t:Changed(16.0, gained) -- two ticks later
		local kind, f = t:Progress(17.0)
		check("two gaps make a beat", kind == "tick", kind)
		check("half way to the next tick", near(f, 0.5), f)
	end
end
run("readable ticks", ticksOnBeat(false))
run("secret ticks", ticksOnBeat(true))

run("a loss is no tick", function()
	local t = tns.NewTicks()
	for i = 0, 3 do t:Changed(10 + 2 * i, false) end
	check("losses only", t:Progress(17) == nil)
end)

run("a secret change at a cast is its cost", function()
	local t = tns.NewTicks()
	t:Changed(10, nil); t:Progress(10.3)
	t:Changed(12, nil); t:Progress(12.3)
	t:Changed(13.1, nil) -- the cost, the cast event after it
	t:Cast(13.2, false)
	t:Progress(13.5)
	t:Changed(14, nil)
	local kind = t:Progress(14.5)
	check("beat kept past the cast", kind == "tick", kind)
end)

run("a change just after a cast is its cost", function()
	local t = tns.NewTicks()
	t:Cast(11, false)
	t:Changed(11.1, nil)
	t:Progress(12)
	check("nothing pending", t.pending == nil and t.last == nil)
end)

run("steady regen is no beat", function()
	local t = tns.NewTicks()
	for i = 0, 40 do
		t:Changed(10 + i * 0.5, nil)
		t:Progress(10 + i * 0.5 + 0.3)
	end
	check("no tick on a half-second regen", t:Progress(31) == nil)
end)

run("one stray gain keeps the beat", function()
	local t = tns.NewTicks()
	for i = 0, 2 do t:Changed(10 + 2 * i, true) end
	t:Changed(15.0, true) -- a potion
	local kind, f = t:Progress(15.0)
	check("still ticking", kind == "tick", kind)
	check("on the old beat", near(f, 0.5), f)
end)

run("the five seconds after a mana spell", function()
	local t = tns.NewTicks()
	for i = 0, 2 do t:Changed(10 + 2 * i, true) end
	t:Cast(20, true)
	local kind, f = t:Progress(21, true)
	check("rule first", kind == "rule" and near(f, 0.2), kind)
	check("rule is mana only", (t:Progress(21, false)) == "tick")
	check("back to ticks after five", (t:Progress(25.1, true)) == "tick")
end)

-- The addon on a stand-in game ----------------------------------------------------

function print() end
SlashCmdList = {}
Enum = { PowerType = { Mana = 0, Rage = 1, Energy = 3, RunicPower = 6 }, LuaCurveType = { Step = 1 } }
-- Step curves as the game evaluates them: the value of the last point at or
-- below x.
C_CurveUtil = { CreateCurve = function()
	local c = { points = {} }
	function c:SetType() end
	function c:AddPoint(x, y) self.points[#self.points + 1] = { x, y } end
	function c:Evaluate(x)
		local y = self.points[1][2]
		for _, p in ipairs(self.points) do
			if x >= p[1] then y = p[2] end
		end
		return y
	end
	return c
end }
PowerBarColor = { MANA = { r = 0, g = 0, b = 1 }, ENERGY = { r = 1, g = 1, b = 0 } }

local now = 100
local fighting = false
local power = { type = 3, token = "ENERGY", value = 100, max = 100, secret = false }
local SECRET = setmetatable({}, { __lt = function() error("compared a secret") end, __le = function() error("compared a secret") end })
function GetTime() return now end
function InCombatLockdown() return fighting end
function UnitAffectingCombat() return fighting end
function UnitPowerType() return power.type, power.token end
function UnitPower() return power.secret and SECRET or power.value end
function UnitPowerMax() return power.secret and SECRET or power.max end
-- The game reads the power itself, secret or not; what comes out goes only
-- to SetAlpha here.
function UnitPowerPercent(_, _, _, curve)
	local f = power.max > 0 and power.value / power.max or 0
	return curve and curve:Evaluate(f) or f
end
local dead, onTaxi, target = false, false, nil
function UnitIsDeadOrGhost() return dead end
function UnitOnTaxi() return onTaxi end
function UnitCanAttack() return target == "enemy" end
function UnitIsDead() return false end
function issecretvalue(v) return v == SECRET end
-- Atlases: Forever's -c60 names, as the game serves them (sizes from the
-- client's UiTextureAtlasMember table).
local ATLASES = {
	["ui-castingbar-frame-c60"] = { width = 213, height = 15 },
	["ui-castingbar-background-c60"] = { width = 211, height = 13 },
	["ui-castingbar-pip-c60"] = { width = 6, height = 30 },
	["ui-hud-unitframe-player-portraiton-bar-mana-c60"] = { width = 124, height = 10 },
	["ui-hud-unitframe-player-portraiton-bar-energy-c60"] = { width = 124, height = 10 },
	["ui-hud-unitframe-player-portraiton-bar-rage-c60"] = { width = 124, height = 10 },
}
for _, info in pairs(ATLASES) do
	info.file, info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord = 1, 0, 0.5, 0, 0.25
end
C_Texture = { GetAtlasInfo = function(name) return ATLASES[name] end }
local cutPieces = {}
C_Spell = { GetSpellPowerCost = function(id) return id == 1 and { { type = 0, cost = 50 } } or nil end }

local function Object()
	return setmetatable({}, { __index = function() return function() end end })
end
local frames = {}
function CreateFrame(kind)
	local f = Object()
	f.scripts = {}
	f.shown = true
	f.SetScript = function(self, what, fn) self.scripts[what] = fn end
	f.Show = function(self) self.shown = true end
	f.SetAlpha = function(self, a) self.alpha = a end
	f.Hide = function(self) self.shown = false end
	f.SetShown = function(self, on) self.shown = on end
	f.GetWidth = function() return 220 end
	f.GetFrameLevel = function() return 1 end
	f.SetStatusBarTexture = function(self, tex) self.fill = tex end
	f.SetPoint = function(self, point, _, _, x) local p = rawget(self, "points") or {}; self.points = p; p[point] = x end
	f.SetStatusBarColor = function(self, r, g, b) self.fillColor = { r, g, b } end
	f.CreateTexture = function()
		local t = Object()
		t.shown = true
		t.Show = function(self) self.shown = true end
		t.Hide = function(self) self.shown = false end
		t.SetShown = function(self, on) self.shown = on end
		t.SetColorTexture = function(self, r, g, b) self.color = { r, g, b } end
		t.SetVertexColor = function(self, r, g, b) self.color = { r, g, b } end
		t.SetAtlas = function(self, name) self.atlas = name end
		t.SetDesaturated = function(self, on) self.grey = on end
		t.SetPoint = function(self, _, _, _, x) self.x = x end
		t.SetTexCoord = function(self, l, r, top, b)
			cutPieces[#cutPieces + 1] = { l, r, top, b, tex = self }
		end
		return t
	end
	f.CreateFontString = function()
		local t = Object()
		t.SetShown = function(self, on) self.shown = on end
		return t
	end
	frames[#frames + 1] = f
	return f
end
UIParent = Object()

local ns = {}
for _, file in ipairs({ "Ticks.lua", "PowerStrip.lua" }) do
	assert(loadfile(dir .. file))("PowerStrip", ns)
end
local events
for _, f in ipairs(frames) do
	if f.scripts.OnEvent then events = f end
end
local function fire(...) events.scripts.OnEvent(events, ...) end
local function frame() ns.strip.scripts.OnUpdate(ns.strip) end
local function visible()
	local a = rawget(ns.strip, "alpha")
	return ns.strip.shown and (a == nil or a > 0)
end

check("background and frame cut in nine each", #cutPieces == 18, #cutPieces)
-- The background is the first nine, the frame the second.
local backShaded, frameShaded = true, false
for i = 1, 9 do
	local b, f = rawget(cutPieces[i].tex, "color"), rawget(cutPieces[9 + i].tex, "color")
	if not (b and near(b[1], 0.35) and near(b[2], 0.35) and near(b[3], 0.35)) then backShaded = false end
	if f then frameShaded = true end
end
check("background shaded darker, every piece", backShaded)
check("frame not shaded", not frameShaded)
-- The frame's corner: 4 units of 213 wide in a texcoord span of 0.5.
local corner = cutPieces[10]
check("frame corner cut 4 units", corner and near(corner[2], 0.5 * 4 / 213) and near(corner[4], 0.25 * 4 / 15),
	corner and (corner[2] .. " " .. corner[4]))
local bar
for _, f in ipairs(frames) do
	if type(rawget(f, "fill")) == "string" then bar = f end
end

fire("ADDON_LOADED", "PowerStrip")
fire("PLAYER_ENTERING_WORLD")
check("energy fill from the player frame", bar.fill == "ui-hud-unitframe-player-portraiton-bar-energy-c60", bar.fill)
check("art fill reaches past its rim", bar.points and near(bar.points.TOPLEFT, -220 * 4 / 240)
	and near(bar.points.BOTTOMRIGHT, 220 * 4 / 240), bar.points and bar.points.TOPLEFT)
check("fill not tinted", bar.fillColor and bar.fillColor[1] == 1 and bar.fillColor[3] == 1)
check("hidden at full energy out of a fight", not visible())

fighting = true
fire("PLAYER_REGEN_DISABLED")
check("shown in a fight", visible())

-- In the fight the values are secret: ticks found by events alone.
power.secret = true
local ok, err = pcall(function()
	for i = 0, 2 do
		now = 110 + 2 * i
		fire("UNIT_POWER_FREQUENT", "player", "ENERGY")
		now = now + 0.3
		frame()
	end
	now = 115
	frame()
end)
check("no sums with secret power", ok, err)
check("tick mark shown", ns.mark.shown)
check("tick mark half way", near(ns.mark.x, 110), ns.mark.x)
check("tick is the cast bar's pip", rawget(ns.mark, "atlas") == "ui-castingbar-pip-c60", rawget(ns.mark, "atlas"))
check("tick pip in its own colour", ns.mark.grey == false)
check("tick mark white", ns.mark.color and ns.mark.color[1] == 1 and ns.mark.color[3] == 1)

-- A druid leaves cat form and casts a mana spell.
power.type, power.token = 0, "MANA"
fire("UNIT_DISPLAYPOWER", "player")
check("mana fill after the shift", bar.fill == "ui-hud-unitframe-player-portraiton-bar-mana-c60", bar.fill)
now = 120
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 1)
now = 122.5
frame()
check("blue mark after a mana spell", ns.mark.shown and ns.mark.color[1] < 1, ns.mark.color and ns.mark.color[1])
check("five seconds' pip greyed before the blue", ns.mark.grey == true)
check("blue mark half way", near(ns.mark.x, 110), ns.mark.x)

fighting = false
power.secret = false
power.value = 40
fire("PLAYER_REGEN_ENABLED")
check("shown out of a fight below full", visible())
power.value = 100
fire("UNIT_POWER_FREQUENT", "player", "MANA")
check("hidden again at full", not visible())

power.type, power.token, power.value = 1, "RAGE", 0
fire("UNIT_DISPLAYPOWER", "player")
check("hidden at no rage", not visible())
frame()
check("no mark for rage", not ns.mark.shown)
power.value = 20
fire("UNIT_POWER_FREQUENT", "player", "RAGE")
check("shown with rage", visible())

-- Rest asked of the game, not compared here: secret power out of a fight.
power.secret = true
fire("UNIT_POWER_FREQUENT", "player", "RAGE")
check("secret rage above none shows", visible())
power.value = 0
fire("UNIT_POWER_FREQUENT", "player", "RAGE")
check("secret rage at none hides", not visible())

target = "enemy"
fire("PLAYER_TARGET_CHANGED")
check("shown with an enemy targeted", visible())
target = nil
fire("PLAYER_TARGET_CHANGED")
check("hidden when the enemy is no longer targeted", not visible())

fighting = true
dead = true
fire("PLAYER_DEAD")
check("hidden while dead, even in a fight", not visible())
dead = false
fire("PLAYER_ALIVE")
check("back after a rez in a fight", visible())
fighting = false
onTaxi = true
power.value = 20
fire("PLAYER_CONTROL_LOST")
check("hidden on a flight path", not visible())
onTaxi = false
fire("PLAYER_CONTROL_GAINED")
check("back after the flight", visible())
power.secret = false

SlashCmdList.POWERSTRIP("")
power.value = 0
fire("UNIT_POWER_FREQUENT", "player", "RAGE")
check("shown while unlocked", visible())

io.write(("%d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
