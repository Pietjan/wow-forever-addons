-- Offline checks for SwingBars: Clock.lua on made-up times, then the
-- addon's files loaded on a stand-in game and its events fired, checking
-- which bars show (main hand and ranged; no off hand), where they stack, how full they are, their colours, the
-- queued icon, the latency band and the default timer turned off once. How
-- it looks (art, sizes on screen) is not checked here.
--   lua5.1 scripts/swingbars-test.lua
local dir = "addons/SwingBars/"
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local function near(a, b)
	return type(a) == "number" and math.abs(a - b) < 1e-6
end

-- Each case its own closure, run by name.
local function run(name, fn)
	local ok, err = pcall(fn)
	check(name, ok, err)
end

-- Clock.lua alone ---------------------------------------------------------------

local cns = {}
assert(loadfile(dir .. "Clock.lua"))("SwingBars", cns)

local function clockAt(swingAt, duration)
	local c = cns.NewClock()
	c:Swing(swingAt, duration)
	return c
end

local function progressIs(swingAt, duration, now, wantDone, wantLeft, wantDue)
	return function()
		local p, left, due = clockAt(swingAt, duration):Progress(now)
		check("done at " .. now, near(p, wantDone), p)
		check("left at " .. now, near(left, wantLeft), left)
		check("due at " .. now, due == wantDue, due)
	end
end
run("half way", progressIs(10, 2, 11, 0.5, 1, false))
run("just swung", progressIs(10, 2, 10, 0, 2, false))
run("due at the end", progressIs(10, 2, 12, 1, 0, true))
run("still due long after", progressIs(10, 2, 30, 1, 0, true))

run("nothing seen", function()
	local c = cns.NewClock()
	check("no progress", c:Progress(5) == nil)
	check("not known", not c:Known())
	c:Swing(5, 0)
	c:Swing(5, nil)
	check("no swing from a bad length", c:Progress(5) == nil)
end)

local function rescaleKeepsDone(from, to, at, wantLeft)
	return function()
		local c = clockAt(10, from)
		check("moved", c:Rescale(at, to) == true)
		local p, left = c:Progress(at)
		check("part done kept", near(p, (at - 10) / from), p)
		check("rest at the new speed", near(left, wantLeft), left)
	end
end
run("haste mid-swing", rescaleKeepsDone(2, 1.5, 11, 0.75))
run("slow mid-swing", rescaleKeepsDone(2, 3, 10.5, 2.25))

run("haste when due stays due", function()
	local c = clockAt(10, 2)
	c:Rescale(13, 1.5)
	local p, _, due = c:Progress(13)
	check("full", near(p, 1), p)
	check("due", due == true)
end)

run("same speed is no change", function()
	local c = clockAt(10, 2)
	check("not moved", c:Rescale(11, 2) == false)
	check("unknown clock not moved", cns.NewClock():Rescale(11, 1.5) == false)
	check("bad speed not moved", c:Rescale(11, nil) == false)
end)

run("restart", function()
	local c = clockAt(10, 2)
	c:Restart(11, 3)
	local p, left = c:Progress(11)
	check("from the start", near(p, 0) and near(left, 3), left)
	local idle = cns.NewClock()
	idle:Restart(11, 3)
	check("nothing to restart", not idle:Known())
end)

-- The addon on a stand-in game ----------------------------------------------------

function print() end
SlashCmdList = {}
Enum = { PlayerSwingType = { MainHand = 0, OffHand = 1, Ranged = 2 } }
local MAIN, OFF, RANGED = 0, 1, 2

local now = 100
local fighting = false
local SECRET = setmetatable({}, {
	__lt = function() error("compared a secret") end,
	__le = function() error("compared a secret") end,
	__sub = function() error("did sums with a secret") end,
	__div = function() error("did sums with a secret") end,
})
function issecretvalue(v) return v == SECRET end
function GetTime() return now end
function InCombatLockdown() return fighting end
local dead, onTaxi = false, false
function UnitIsDeadOrGhost() return dead end
function UnitOnTaxi() return onTaxi end
local speeds = { 2.0, nil, nil }
function UnitAttackSpeed() return speeds[1], speeds[2], speeds[3] end
local netWorld = 0
function GetNetStats() return 1, 1, 30, netWorld end

local cvars = { showSwingTimer = true }
function GetCVarBool(name) return cvars[name] end
local cvarSets = 0
C_CVar = { SetCVar = function(name, value) cvarSets = cvarSets + 1; cvars[name] = value == "1" end }

local rangeAsked = {}
local inReach = { [MAIN] = true, [OFF] = true, [RANGED] = nil }
C_SwingTimer = {
	EnableRangeCheck = function(kind, on) rangeAsked[kind] = on end,
	IsTargetWithinSwingRange = function(kind) return inReach[kind] end,
}
local knows = { [78] = true, [284] = true }
local current = {}
C_SpellBook = { IsSpellKnown = function(id) return knows[id] == true end }
C_Spell = {
	IsCurrentSpell = function(id) return current[id] == true end,
	GetSpellTexture = function(id) return 1000 + id end,
}

-- Atlases as the game serves them (UiTextureAtlasElement/Member, build
-- 1.60.1.71346): the cast bar's frame and background have -c60 names, the
-- swing timer's fills only their own.
local ATLASES = {
	["ui-castingbar-frame-c60"] = {},
	["ui-castingbar-background-c60"] = {},
	["ui-swingtimerbar-frame"] = {},
	["ui-swingtimerbar-background"] = {},
	["ui-swingtimerbar-filling-mainhand"] = {},
	["ui-swingtimerbar-filling-offhand"] = {},
	["ui-swingtimerbar-filling-ranged"] = {},
	["UI-HUD-CoolDownManager-Mask"] = {},
	["UI-HUD-CoolDownManager-IconOverlay"] = {},
}
for name, info in pairs(ATLASES) do
	-- Width as a 2x member reports it, to show the cuts do not use it.
	info.file, info.width, info.height = name, 426, 30
	info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord = 0, 0.5, 0, 0.25
end
C_Texture = { GetAtlasInfo = function(name) return ATLASES[name] end }
local cutPieces = {}
local atlasNames = {} -- every atlas a texture was given

local function Object()
	return setmetatable({}, { __index = function() return function() end end })
end

local function Texture()
	local t = Object()
	t.shown = true
	t.Show = function(self) self.shown = true end
	t.Hide = function(self) self.shown = false end
	t.SetShown = function(self, on) self.shown = on and true or false end
	t.SetColorTexture = function(self, r, g, b) self.color = { r, g, b } end
	t.SetAtlas = function(self, name) self.atlas = name; atlasNames[#atlasNames + 1] = name end
	t.AddMaskTexture = function(self, mask) self.mask = mask end
	t.SetTexture = function(self, tex) self.texture = tex end
	t.SetWidth = function(self, w) self.width = w end
	t.SetText = function(self, s) self.text = s end
	t.SetFormattedText = function(self, f, ...) self.text = f:format(...) end
	t.SetTextColor = function(self, r, g, b) self.textColor = { r, g, b } end
	t.SetTexCoord = function(self, l, r, top, b)
		cutPieces[#cutPieces + 1] = { l, r, top, b, self.texture, tex = self }
		self.coords = { l, r, top, b }
	end
	t.SetVertexColor = function(self, r, g, b) self.vertex = { r, g, b } end
	t.SetPoint = function(self, point, rel, relPoint, x, y) self.anchor = { point, rel, relPoint, x, y } end
	t.GetFont = function() return "Fonts\\FRIZQT__.TTF", 10, "" end
	t.SetFont = function(self, file, size) self.font = { file, size } end
	t.SetSize = function(self, w, h) self.size = { w, h } end
	return t
end

local frames = {}
function CreateFrame(kind, name)
	local f = Object()
	f.kind = kind
	f.scripts = {}
	f.shown = true
	f.SetScript = function(self, what, fn) self.scripts[what] = fn end
	f.Show = function(self) self.shown = true end
	f.Hide = function(self) self.shown = false end
	f.SetShown = function(self, on) self.shown = on and true or false end
	f.GetFrameLevel = function() return 1 end
	f.ClearAllPoints = function(self) self.y = nil; self.anchor = nil end
	f.SetPoint = function(self, point, rel, relPoint, x, y)
		self.y = y
		self.anchor = { point, rel, relPoint, x, y }
	end
	f.SetStatusBarTexture = function(self, tex) self.fill = tex; self.fillTex = Texture() end
	f.GetStatusBarTexture = function(self) return self.fillTex end
	f.SetValue = function(self, v) self.value = v end
	f.SetStatusBarColor = function(self, r, g, b) self.fillColor = { r, g, b } end
	f.CreateTexture = function() return Texture() end
	f.CreateMaskTexture = function() return Texture() end
	f.SetSize = function(self, w, h) self.size = { w, h } end
	f.CreateFontString = function() return Texture() end
	f.GetPoint = function() return "CENTER", nil, "CENTER", 12, -200 end
	frames[#frames + 1] = f
	if name then _G[name] = f end
	return f
end
UIParent = Object()

local ns = {}
for _, file in ipairs({ "Data.lua", "Clock.lua", "SwingBars.lua" }) do
	assert(loadfile(dir .. file))("SwingBars", ns)
end
local events
for _, f in ipairs(frames) do
	if f.scripts.OnEvent then events = f end
end
local function fire(...) events.scripts.OnEvent(events, ...) end
local function frame() if ns.block.shown then ns.block.scripts.OnUpdate(ns.block) end end
local main, ranged = ns.rows[MAIN], ns.rows[RANGED]
local function shows(row) return ns.block.shown and row.frame.shown end
local function colour(row) return row.bar.fillColor end
local function red(row) local c = colour(row); return c and c[1] == 1 and c[2] < 0.5 end
local function white(row) local c = colour(row); return c and c[1] == 1 and c[2] == 1 and c[3] == 1 end
local function gold(row) local c = colour(row); return c and c[1] == 1 and c[2] > 0.5 and c[3] < 0.5 end

check("Data.lua lists next-swing spells", type(ns.nextSwing) == "table" and #ns.nextSwing > 0)
check("main and ranged bars", main and ranged)
check("no off-hand bar", ns.rows[OFF] == nil)
check("bars filled with the game's swing art", main.bar.fill == "ui-swingtimerbar-filling-mainhand"
	and ranged.bar.fill == "ui-swingtimerbar-filling-ranged", main.bar.fill)
local pipAtlas = false
for _, name in ipairs(atlasNames) do
	if name:find("pip") then pipAtlas = name end
end
check("no pip on the fill's end", main.pip == nil and ranged.pip == nil and not pipAtlas, pipAtlas)
check("background and frame cut in nine per bar", #cutPieces == 2 * 18, #cutPieces)
check("the cast bar's background, as PowerStrip's", cutPieces[1] and cutPieces[1][5] == "ui-castingbar-background-c60",
	cutPieces[1] and cutPieces[1][5])
-- The frame is the second nine of a bar: corner 4 units of 213 wide, 4 of
-- 15 high, in a texcoord span of 0.5 by 0.25.
local corner = cutPieces[10]
check("the cast bar's frame, as PowerStrip's", corner and corner[5] == "ui-castingbar-frame-c60", corner and corner[5])
local function shade(piece) local v = rawget(piece.tex, "vertex"); return v and v[1] end
local backShaded, frameShaded = true, false
for i = 1, 9 do
	local v = shade(cutPieces[i])
	if not (v and near(v, 0.35)) then backShaded = false end
	if shade(cutPieces[9 + i]) then frameShaded = true end
end
check("background shaded darker, every piece", backShaded, shade(cutPieces[1]))
check("frame not shaded", not frameShaded)
check("frame corner cut 4 units", corner and near(corner[2], 0.5 * 4 / 213) and near(corner[4], 0.25 * 4 / 15),
	corner and (corner[2] .. " " .. corner[4]))
local function anchored(f, point, rel, relPoint, x, y)
	local a = f.anchor
	return a ~= nil and a[1] == point and a[2] == rel and a[3] == relPoint and a[4] == x and a[5] == y
end
check("number left of the bar", anchored(main.text, "RIGHT", main.frame, "LEFT", -10, 0))
local font = rawget(main.text, "font")
check("number larger than the bar", font and font[2] == 12, font and font[2])
local iconSize = main.iconFrame and rawget(main.iconFrame, "size")
check("queued icon larger than the bar", iconSize and iconSize[1] == 16 and iconSize[2] == 16, iconSize and iconSize[1])
local mask = rawget(main.icon, "mask")
check("icon rounded by the Cooldown Manager's mask", mask and mask.atlas == "UI-HUD-CoolDownManager-Mask", mask and mask.atlas)
check("icon ringed by its border", main.ring and main.ring.atlas == "UI-HUD-CoolDownManager-IconOverlay")
check("picture not cropped under the mask", rawget(main.icon, "coords") == nil)
check("ring clears the bar's bronze", main.iconFrame and anchored(main.iconFrame, "LEFT", main.frame, "RIGHT", 2 + 2 + 16 * 0.2, 0))
check("without PowerStrip: under the middle", anchored(ns.block, "CENTER", UIParent, "CENTER", 0, -163))

PowerStripFrame = {} -- PowerStrip loads after us: its strip is there by login

fire("ADDON_LOADED", "SwingBars")
fire("PLAYER_LOGIN")
check("hung under PowerStrip's strip at login", anchored(ns.block, "TOP", PowerStripFrame, "BOTTOM", 0, -6))
check("default timer turned off", cvars.showSwingTimer == false and cvarSets == 1, cvarSets)
cvars.showSwingTimer = true -- the user turns it back on
fire("PLAYER_LOGIN")
check("default timer left alone after that", cvars.showSwingTimer == true and cvarSets == 1, cvarSets)
fire("PLAYER_ENTERING_WORLD")
check("range asked for main hand and ranged", rangeAsked[MAIN] and rangeAsked[RANGED])
check("hidden while not attacking", not ns.block.shown)

run("attack on: main bar ready", function()
	fire("PLAYER_ENTER_COMBAT")
	frame()
	check("main shown", shows(main))
	check("main at the top", main.frame.y == 0, main.frame.y)
	check("no ranged bar", not shows(ranged))
	check("full before the first swing", main.bar.value == 1, main.bar.value)
	check("no time while due", main.text.text == "", main.text.text)
end)

run("a swing lands", function()
	fire("PLAYER_SWING", 2.0, MAIN)
	now = 101
	frame()
	check("half full", near(main.bar.value, 0.5), main.bar.value)
	check("time left", main.text.text == "1.0", main.text.text)
end)

run("haste mid-swing", function()
	speeds[1] = 1.5
	fire("UNIT_ATTACK_SPEED", "player")
	frame()
	check("still half full", near(main.bar.value, 0.5), main.bar.value)
	check("rest faster", main.text.text == "0.8", main.text.text) -- 0.75
	now = 101.75
	frame()
	check("due at the faster time", main.bar.value == 1 and main.text.text == "", main.text.text)
end)

run("secret speed moves nothing", function()
	fire("PLAYER_SWING", 1.5, MAIN)
	speeds[1] = SECRET
	fire("UNIT_ATTACK_SPEED", "player")
	now = 102.5
	frame()
	check("as before", near(main.bar.value, 0.5), main.bar.value)
	speeds[1] = 1.5
end)

run("secret swing length: the last one stands in", function()
	now = 103
	fire("PLAYER_SWING", SECRET, MAIN)
	now = 103.75
	frame()
	check("half of 1.5", near(main.bar.value, 0.5), main.bar.value)
end)

run("out of reach", function()
	check("plain bar", white(main))
	fire("PLAYER_SWING_RANGE_UPDATE", MAIN, false, true)
	check("red at once, mid-swing", red(main))
	check("red time", main.text.textColor and main.text.textColor[2] < 0.5)
	fire("PLAYER_SWING_RANGE_UPDATE", MAIN, true, true)
	check("plain again in reach", white(main))
	fire("PLAYER_SWING_RANGE_UPDATE", MAIN, false, false)
	check("no check is not out of reach", white(main))
	inReach[MAIN] = false
	fire("PLAYER_TARGET_CHANGED")
	check("asked on a new target", red(main))
	inReach[MAIN] = nil
	fire("PLAYER_TARGET_CHANGED")
	check("could not tell is not out of reach", white(main))
	inReach[MAIN] = true
end)

run("Heroic Strike queued", function()
	current[284] = true
	fire("CURRENT_SPELL_CAST_CHANGED", false)
	check("icon shown", main.iconFrame.shown)
	check("its icon", main.icon.texture == 1284, main.icon.texture)
	check("bar gold", gold(main))
	fire("PLAYER_SWING_RANGE_UPDATE", MAIN, false, true)
	check("out of reach wins over queued", red(main))
	fire("PLAYER_SWING_RANGE_UPDATE", MAIN, true, true)
	current[284] = nil
	now = 105
	fire("PLAYER_SWING", 1.5, MAIN)
	check("gone after the swing", not main.iconFrame.shown and white(main))
	current[11567] = true -- a rank this character does not know
	fire("CURRENT_SPELL_CAST_CHANGED", false)
	check("unknown ranks not asked", not main.iconFrame.shown)
	current[11567] = nil
end)

run("latency band", function()
	netWorld = 150
	now = 106 -- more than 5 s after the first read
	frame()
	check("band shown", main.band.shown)
	check("as wide as the latency's share of the swing", near(main.band.width, 220 * 0.15 / 1.5), main.band.width)
	netWorld = 5000
	now = 112
	frame()
	check("never past half the bar", near(main.band.width, 110), main.band.width)
	netWorld = 0
	now = 118
	frame()
	check("none at no latency", not main.band.shown)
end)

run("dual wield: off-hand swings change nothing", function()
	speeds[2] = 1.8
	local shown = {}
	for _, f in ipairs(frames) do shown[f] = f.shown end
	fire("PLAYER_SWING", 1.8, OFF)
	fire("PLAYER_SWING_RANGE_UPDATE", OFF, false, true)
	speeds[1] = 1.4
	fire("UNIT_ATTACK_SPEED", "player")
	now = 118.9
	frame()
	check("main untouched", main.bar.value == 1 and white(main), main.bar.value)
	local same = true
	for _, f in ipairs(frames) do if shown[f] ~= f.shown then same = false end end
	check("no frame shown or hidden", same)
	speeds[1], speeds[2] = 1.5, nil
end)

run("weapon swap", function()
	now = 120
	fire("PLAYER_SWING", 2.0, MAIN)
	now = 121
	speeds[1] = 3.0
	fire("WEAPON_SLOT_CHANGED")
	frame()
	check("running swing starts over", main.bar.value == 0 and main.text.text == "3.0", main.text.text)
	now = 125
	frame()
	speeds[1] = 2.0
	fire("WEAPON_SLOT_CHANGED")
	frame()
	check("due swing stays due", main.bar.value == 1, main.bar.value)
end)

run("attack off: the running swing finishes, then hides", function()
	now = 130
	fire("PLAYER_SWING", 2.0, MAIN)
	fire("PLAYER_LEAVE_COMBAT")
	now = 131
	frame()
	check("still shown mid-swing", shows(main))
	now = 132.1
	frame()
	check("hidden once due", not ns.block.shown)
end)

run("ranged", function()
	speeds[3] = 2.8
	fire("START_AUTOREPEAT_SPELL")
	frame()
	check("not before a ranged swing is seen", not ns.block.shown)
	fire("PLAYER_SWING", 2.8, RANGED)
	frame()
	check("shown on the shot", shows(ranged))
	check("at the top with no melee", ranged.frame.y == 0, ranged.frame.y)
	fire("PLAYER_ENTER_COMBAT")
	frame()
	check("under the main bar when both", shows(main) and ranged.frame.y == -(7 + 6), ranged.frame.y)
	fire("PLAYER_LEAVE_COMBAT")
	fire("STOP_AUTOREPEAT_SPELL")
	now = 140
	frame()
	check("all gone", not ns.block.shown)
	fire("START_AUTOREPEAT_SPELL")
	frame()
	check("next time shown at once, ready", shows(ranged) and ranged.bar.value == 1)
	fire("STOP_AUTOREPEAT_SPELL")
	speeds[3] = nil
end)

run("dead or flying", function()
	fire("PLAYER_ENTER_COMBAT")
	dead = true
	fire("PLAYER_DEAD")
	check("hidden while dead", not ns.block.shown)
	dead = false
	fire("PLAYER_ALIVE")
	check("back", shows(main))
	onTaxi = true
	fire("PLAYER_CONTROL_LOST")
	check("hidden on a flight path", not ns.block.shown)
	onTaxi = false
	fire("PLAYER_CONTROL_GAINED")
	fire("PLAYER_LEAVE_COMBAT")
end)

run("unlocked", function()
	now = 200
	fire("PLAYER_SWING_RANGE_UPDATE", MAIN, false, true)
	SlashCmdList.SWINGBARS("")
	frame()
	check("both shown", shows(main) and shows(ranged))
	check("stacked", main.frame.y == 0 and ranged.frame.y == -(7 + 6), ranged.frame.y)
	check("not red while placing", white(main) == false and gold(main))
	check("a known next-swing icon as a sample", main.iconFrame.shown and main.icon.texture == 1078, main.icon.texture)
	local before = main.bar.value
	now = 200.5
	frame()
	check("the sample moves", main.bar.value ~= before, main.bar.value)
	fighting = true
	SlashCmdList.SWINGBARS("")
	check("not locked or unlocked in a fight", main.frame.shown and ns.block.shown)
	fighting = false
	SlashCmdList.SWINGBARS("")
	frame()
	check("hidden again when locked", not ns.block.shown)
	check("red again when locked", red(main))
end)

run("dragged, saved, reset", function()
	ns.block.scripts.OnDragStop(ns.block)
	check("place saved", SwingBarsDB.point and SwingBarsDB.point[1] == "CENTER" and SwingBarsDB.point[3] == -200)
	fire("ADDON_LOADED", "SwingBars") -- the next login
	fire("PLAYER_LOGIN")
	check("saved place kept at login", anchored(ns.block, "CENTER", UIParent, "CENTER", 12, -200))
	SlashCmdList.SWINGBARS("reset")
	check("reset: under PowerStrip again", SwingBarsDB.point == nil
		and anchored(ns.block, "TOP", PowerStripFrame, "BOTTOM", 0, -6))
end)

run("no Cooldown Manager art: cropped icon with a dark edge", function()
	ATLASES["UI-HUD-CoolDownManager-Mask"], ATLASES["UI-HUD-CoolDownManager-IconOverlay"] = nil, nil
	local other = {}
	for _, file in ipairs({ "Data.lua", "Clock.lua", "SwingBars.lua" }) do
		assert(loadfile(dir .. file))("SwingBars", other)
	end
	local row = other.rows[MAIN]
	local coords = rawget(row.icon, "coords")
	check("cropped", coords and near(coords[1], 0.08) and near(coords[2], 0.92), coords and coords[1])
	check("dark edge", row.edge and row.edge.color and row.edge.color[1] == 0)
	check("no ring, no mask", row.ring == nil and rawget(row.icon, "mask") == nil)
	check("edge clears the bar's bronze", anchored(row.iconFrame, "LEFT", row.frame, "RIGHT", 2 + 2 + 1, 0))
end)

io.write(("%d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
