-- PowerStrip: your mana, rage or energy as a thin strip under the middle of
-- the screen, dressed as Forever's cast bar: its dark background and thin
-- bronze frame (ui-castingbar-background/-frame-c60), filled with the
-- player frame's own power art (ui-hud-unitframe-player-portraiton-bar-
-- <power>-c60). The user picked this look from a mock-up over a screenshot
-- (2026-11-29, 7 high; scratchpad/mockups/powerstrip.html). The cast bar's
-- own spark (its yellow pip) runs along the strip towards the next
-- energy or mana tick (see Ticks.lua for how ticks are found without being
-- able to read the power in a fight); for five seconds after a spell that
-- cost mana it runs blue instead, the time before mana comes back.
--
-- When it shows: never while you are dead or a ghost, or on a flight path.
-- Otherwise always in a fight, while your target is something you can
-- attack (before the pull), and while it is unlocked; out of all that only
-- while the power is not at rest (mana or energy below full, rage above
-- none). The power may be a secret value, so whether it is at rest is not
-- asked: the game turns the power into the strip's alpha through a curve
-- (0 at rest, 1 otherwise). The bar gets the power as it is, so this file
-- never does sums with it. The fill's end has no spark of its own (the
-- user, 2026-11-29: the glow there goes to the tick instead).
--
-- /powerstrip unlocks the strip to drag, /powerstrip again locks it,
-- /powerstrip reset puts it back.

local ADDON_NAME, ns = ...

local WIDTH, HEIGHT = 220, 7
local DEFAULT_POINT = { "CENTER", 0, -150 }
local SPARK_WIDTH, SPARK_HEIGHT = 6, 18 -- 5 x 12 first; the user wanted its glow further past the fill
local TICK_COLOR = { 1, 1, 1, 1 } -- the pip as it is: yellow
local RULE_COLOR = { 0.45, 0.75, 1, 0.9 }

local MANA, RAGE, ENERGY, RUNIC = 0, 1, 3, 6
if Enum and Enum.PowerType then
	MANA = Enum.PowerType.Mana or MANA
	RAGE = Enum.PowerType.Rage or RAGE
	ENERGY = Enum.PowerType.Energy or ENERGY
	RUNIC = Enum.PowerType.RunicPower or RUNIC
end
local EMPTY_AT_REST = { [RAGE] = true, [RUNIC] = true }
local TICKING = { [MANA] = true, [ENERGY] = true }
local FALLBACK_COLORS = {
	[MANA] = { 0, 0, 1 },
	[RAGE] = { 1, 0, 0 },
	[ENERGY] = { 1, 1, 0 },
}

-- The player frame's fill per power token; others get the plain bar in the
-- game's colour for that power.
local FILL_ATLAS = {
	MANA = "ui-hud-unitframe-player-portraiton-bar-mana",
	RAGE = "ui-hud-unitframe-player-portraiton-bar-rage",
	ENERGY = "ui-hud-unitframe-player-portraiton-bar-energy",
	FOCUS = "ui-hud-unitframe-player-portraiton-bar-focus",
	RUNIC_POWER = "ui-hud-unitframe-player-portraiton-bar-runicpower",
}
-- That art has an empty rim at each end: 4 of its 248 pixels (3 clear, 1
-- half-black; measured from the c60-2x art). Stretched over the strip that
-- left a gap of about 3.7 units at each end (seen in game 2026-11-29), so
-- the bar reaches out by the rim and the painted part meets the frame. The
-- cost: the first and last 1.6% of the power fall in the rim.
local FILL_RIM = 4 / 248
local PLAIN_FILL = "Interface\\TargetingFrame\\UI-StatusBar"
-- The cast bar's frame: 213 x 15 around a 209 x 11 fill, so 2 out on every
-- side; its rounded corners take 4 units, cut in nine so they keep their
-- shape on a lower bar. The background reaches 1 out.
local FRAME_ATLAS, FRAME_OUT, FRAME_CUT = "ui-castingbar-frame", 2, 4
local BACK_ATLAS, BACK_OUT, BACK_CUT = "ui-castingbar-background", 1, 3
-- That background is opaque mid grey-brown (76/71/64 on average, measured
-- from the c60-2x art); shaded to about 27/25/22, keeping its grain, as
-- SwingBars' (the user, 2026-12-13: darker works, do this one too).
local BACK_SHADE = 0.35

local SMOOTH = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut

local db
local unlocked = false
local powerType = MANA
local trackers = {} -- per power type: a druid's mana and energy tick apart
local readable = {} -- per power type: the last value that could be read

local function Print(text, ...)
	print("|cff33ff99PowerStrip|r: " .. text:format(...))
end

local function Secret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

local function Tracker(kind)
	local t = trackers[kind]
	if not t then
		t = ns.NewTicks()
		trackers[kind] = t
	end
	return t
end

------------------------------------------------------------------------------
-- The strip
------------------------------------------------------------------------------

local strip = CreateFrame("Frame", "PowerStripFrame", UIParent)
strip:SetSize(WIDTH, HEIGHT)
strip:SetPoint(DEFAULT_POINT[1], UIParent, DEFAULT_POINT[1], DEFAULT_POINT[2], DEFAULT_POINT[3])
strip:SetMovable(true)
strip:SetClampedToScreen(true)
strip:RegisterForDrag("LeftButton")
strip:EnableMouse(false)
if ForeverSnap then ForeverSnap.Register(strip) end
strip:Hide()

-- Forever's own variant first (name-c60), then the plain name.
local function Atlas(name)
	if not (C_Texture and C_Texture.GetAtlasInfo) then
		return nil
	end
	for _, n in ipairs({ name .. "-c60", name }) do
		local info = C_Texture.GetAtlasInfo(n)
		if info and (info.file or info.filename) and info.width and info.width > 0 then
			return n, info
		end
	end
end

-- An atlas drawn in nine pieces round the strip, reaching out units past
-- it; corners cut units square keep their shape, sides and middle stretch;
-- shade, if given, darkens it. False when the game has no such atlas.
local function NineSlice(parent, layer, sublevel, name, out, cut, shade)
	local _, info = Atlas(name)
	if not info then
		return false
	end
	local file = info.file or info.filename
	local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
	local cx, cy = (r - l) * cut / info.width, (b - t) * cut / info.height
	local u = { l, l + cx, r - cx, r }
	local v = { t, t + cy, b - cy, b }
	local function Piece(col, row)
		local tex = parent:CreateTexture(nil, layer, nil, sublevel)
		tex:SetTexture(file)
		tex:SetTexCoord(u[col], u[col + 1], v[row], v[row + 1])
		if shade then
			tex:SetVertexColor(shade, shade, shade)
		end
		return tex
	end
	local tl, tr, bl, br = Piece(1, 1), Piece(3, 1), Piece(1, 3), Piece(3, 3)
	for _, c in ipairs({ tl, tr, bl, br }) do
		c:SetSize(cut, cut)
	end
	tl:SetPoint("TOPLEFT", strip, "TOPLEFT", -out, out)
	tr:SetPoint("TOPRIGHT", strip, "TOPRIGHT", out, out)
	bl:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", -out, -out)
	br:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", out, -out)
	local top, bottom = Piece(2, 1), Piece(2, 3)
	top:SetPoint("TOPLEFT", tl, "TOPRIGHT"); top:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
	bottom:SetPoint("TOPLEFT", bl, "TOPRIGHT"); bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
	local left, right = Piece(1, 2), Piece(3, 2)
	left:SetPoint("TOPLEFT", tl, "BOTTOMLEFT"); left:SetPoint("BOTTOMRIGHT", bl, "TOPRIGHT")
	right:SetPoint("TOPLEFT", tr, "BOTTOMLEFT"); right:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
	local middle = Piece(2, 2)
	middle:SetPoint("TOPLEFT", tl, "BOTTOMRIGHT"); middle:SetPoint("BOTTOMRIGHT", br, "TOPLEFT")
	return true
end

if not NineSlice(strip, "BACKGROUND", 0, BACK_ATLAS, BACK_OUT, BACK_CUT, BACK_SHADE) then
	local back = strip:CreateTexture(nil, "BACKGROUND")
	back:SetPoint("TOPLEFT", -1, 1)
	back:SetPoint("BOTTOMRIGHT", 1, -1)
	back:SetColorTexture(0, 0, 0, 0.75)
end

local bar = CreateFrame("StatusBar", nil, strip)
local function PlaceBar(rim)
	local out = WIDTH * rim / (1 - 2 * rim)
	bar:ClearAllPoints()
	bar:SetPoint("TOPLEFT", strip, "TOPLEFT", -out, 0)
	bar:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", out, 0)
end
PlaceBar(0)
bar:SetStatusBarTexture(PLAIN_FILL)
bar:SetMinMaxValues(0, 1)
bar:SetValue(0)

local top = CreateFrame("Frame", nil, bar)
top:SetAllPoints()
top:SetFrameLevel(bar:GetFrameLevel() + 2)

-- The bronze frame over the fill's ends, under the spark. Its
-- middle is part of the art and is clear.
local edge = CreateFrame("Frame", nil, strip)
edge:SetAllPoints()
edge:SetFrameLevel(bar:GetFrameLevel() + 1)
NineSlice(edge, "ARTWORK", 0, FRAME_ATLAS, FRAME_OUT, FRAME_CUT)

-- The tick or five-second spark: the cast bar's pip (ui-castingbar-pip,
-- which Blizzard draws 6 x 16 on an 11-high fill; here its glow reaches
-- well past the bronze, at the user's ask 2026-11-29). The old glow on a
-- client without it.
local mark = top:CreateTexture(nil, "OVERLAY", nil, 1)
local pip = Atlas("ui-castingbar-pip")
if pip then
	mark:SetAtlas(pip)
	mark:SetSize(SPARK_WIDTH, SPARK_HEIGHT)
else
	mark:SetTexture("Interface\\CastingBar\\UI-CastingBar-Spark")
	mark:SetBlendMode("ADD")
	mark:SetSize(10, HEIGHT * 3)
end
mark:Hide()

local handle = strip:CreateTexture(nil, "BACKGROUND", nil, -1)
handle:SetPoint("TOPLEFT", -4, 8)
handle:SetPoint("BOTTOMRIGHT", 4, -8)
handle:SetColorTexture(0.1, 0.8, 0.2, 0.8)
handle:Hide()
strip:SetHitRectInsets(-4, -4, -8, -8)

local label = strip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
label:SetPoint("BOTTOM", handle, "TOP", 0, 4)
label:SetText("PowerStrip: drag to move, /powerstrip to lock")
label:Hide()

------------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------------

local function Color()
	local _, token = UnitPowerType("player")
	local info = PowerBarColor and (PowerBarColor[token] or PowerBarColor[powerType])
	if info and info.r then
		return info.r, info.g, info.b
	end
	local c = FALLBACK_COLORS[powerType] or FALLBACK_COLORS[MANA]
	return c[1], c[2], c[3]
end

local function UpdateType()
	local kind, token = UnitPowerType("player")
	powerType = kind or MANA
	local atlas = token and FILL_ATLAS[token] and Atlas(FILL_ATLAS[token])
	if atlas then
		bar:SetStatusBarTexture(atlas)
		bar:SetStatusBarColor(1, 1, 1)
		PlaceBar(FILL_RIM)
	else
		bar:SetStatusBarTexture(PLAIN_FILL)
		PlaceBar(0)
		bar:SetStatusBarColor(Color())
	end
end

local function UpdateValue()
	local value = UnitPower("player", powerType)
	bar:SetMinMaxValues(0, UnitPowerMax("player", powerType))
	if SMOOTH then
		bar:SetValue(value, SMOOTH)
	else
		bar:SetValue(value)
	end
end

-- Power as a fraction in, the strip's alpha out when nothing else keeps it
-- up: mana and energy rest at full, rage and runic power at none.
local restCurves = {}
pcall(function()
	local full = C_CurveUtil.CreateCurve()
	full:SetType(Enum.LuaCurveType.Step)
	full:AddPoint(0, 1)
	full:AddPoint(0.995, 0)
	local empty = C_CurveUtil.CreateCurve()
	empty:SetType(Enum.LuaCurveType.Step)
	empty:AddPoint(0, 0)
	empty:AddPoint(0.001, 1)
	restCurves.full, restCurves.empty = full, empty
end)

-- The same asked plainly, on a client without curves. Unknown (secret)
-- counts as not at rest, so the strip stays up.
local function AtRest()
	local value, max = UnitPower("player", powerType), UnitPowerMax("player", powerType)
	if Secret(value) or Secret(max) then
		return false
	end
	if max <= 0 then
		return true
	end
	if EMPTY_AT_REST[powerType] then
		return value <= 0
	end
	return value >= max
end

local function Plain(value)
	return not Secret(value) and value
end

local function Away()
	return Plain(UnitIsDeadOrGhost("player")) or Plain(UnitOnTaxi("player"))
end

local function AboutToFight()
	return Plain(UnitCanAttack("player", "target")) and not Plain(UnitIsDead("target"))
end

local function UpdateShown()
	if Away() and not unlocked then
		strip:Hide()
		return
	end
	strip:Show()
	if unlocked or UnitAffectingCombat("player") or AboutToFight() then
		strip:SetAlpha(1)
		return
	end
	local curve = EMPTY_AT_REST[powerType] and restCurves.empty or restCurves.full
	if curve then
		strip:SetAlpha(UnitPowerPercent("player", powerType, false, curve))
	else
		strip:SetAlpha(AtRest() and 0 or 1)
	end
end

local function UpdateAll()
	UpdateType()
	UpdateValue()
	UpdateShown()
end

strip:SetScript("OnUpdate", function()
	local kind, fraction
	if TICKING[powerType] then
		kind, fraction = Tracker(powerType):Progress(GetTime(), powerType == MANA)
	end
	if not kind then
		mark:Hide()
		return
	end
	local c = kind == "rule" and RULE_COLOR or TICK_COLOR
	-- Yellow tinted blue goes green: the five seconds' pip loses its colour
	-- first.
	mark:SetDesaturated(kind == "rule")
	mark:SetVertexColor(c[1], c[2], c[3], c[4])
	mark:ClearAllPoints()
	mark:SetPoint("CENTER", strip, "LEFT", fraction * strip:GetWidth(), 0)
	mark:Show()
end)

------------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------------

local function CostsMana(spellID)
	local ok, costs = pcall(C_Spell.GetSpellPowerCost, spellID)
	if not ok or type(costs) ~= "table" then
		return false
	end
	for _, info in ipairs(costs) do
		if info.type == MANA then
			local cost = info.cost
			-- A secret cost is taken as a cost: a free mana spell is rare.
			return Secret(cost) or (cost ~= nil and cost > 0)
		end
	end
	return false
end

-- The power changed: was it a gain? true/false, nil when secret, "same"
-- when it did not move.
local function Gained(kind)
	local value = UnitPower("player", kind)
	if Secret(value) then
		readable[kind] = nil
		return nil
	end
	local last = readable[kind]
	readable[kind] = value
	if last == nil then
		return nil
	end
	if value == last then
		return "same"
	end
	return value > last
end

local POWER_KINDS = { MANA = MANA, ENERGY = ENERGY, RAGE = RAGE, RUNIC_POWER = RUNIC }

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("PLAYER_ALIVE")
events:RegisterEvent("PLAYER_UNGHOST")
events:RegisterEvent("PLAYER_CONTROL_LOST") -- a flight path starts
events:RegisterEvent("PLAYER_CONTROL_GAINED")
events:RegisterUnitEvent("UNIT_FLAGS", "target") -- the target dies or turns hostile
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
events:RegisterUnitEvent("UNIT_MAXPOWER", "player")
events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")

events:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			PowerStripDB = PowerStripDB or {}
			db = PowerStripDB
			if db.point then
				strip:ClearAllPoints()
				strip:SetPoint(db.point[1], UIParent, db.point[1], db.point[2], db.point[3])
			end
		end
		return
	end
	if event == "UNIT_POWER_FREQUENT" then
		local kind = POWER_KINDS[arg2]
		if kind and TICKING[kind] then
			local now = GetTime()
			local gained = Gained(kind)
			if gained == "same" then
				gained = false
			elseif kind == MANA and gained == false then
				Tracker(MANA):Spent(now)
			end
			Tracker(kind):Changed(now, gained)
		end
		if kind == powerType then
			UpdateValue()
			UpdateShown()
		end
		return
	end
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		local now = GetTime()
		local mana = CostsMana(arg3)
		for kind in pairs(TICKING) do
			Tracker(kind):Cast(now, kind == MANA and mana)
		end
		return
	end
	UpdateAll()
	if event == "PLAYER_CONTROL_LOST" and C_Timer then
		C_Timer.After(0.5, UpdateShown) -- in case the taxi flag comes after the event
	end
end)

------------------------------------------------------------------------------
-- Moving
------------------------------------------------------------------------------

strip:SetScript("OnDragStart", function()
	strip:StartMoving()
end)
strip:SetScript("OnDragStop", function()
	strip:StopMovingOrSizing()
	local point, _, _, x, y = strip:GetPoint(1)
	db.point = { point, x, y }
end)

local function SetUnlocked(on)
	unlocked = on
	strip:EnableMouse(on)
	handle:SetShown(on)
	label:SetShown(on)
	UpdateShown()
end

SLASH_POWERSTRIP1 = "/powerstrip"
SlashCmdList.POWERSTRIP = function(msg)
	msg = (msg or ""):lower():match("^%s*(.-)%s*$")
	if msg == "reset" then
		db.point = nil
		strip:ClearAllPoints()
		strip:SetPoint(DEFAULT_POINT[1], UIParent, DEFAULT_POINT[1], DEFAULT_POINT[2], DEFAULT_POINT[3])
		Print("back in its place.")
	elseif InCombatLockdown() then
		Print("not in a fight.")
	else
		SetUnlocked(not unlocked)
		Print(unlocked and "unlocked: drag the strip, /powerstrip to lock." or "locked.")
	end
end

ns.strip, ns.mark, ns.Tracker = strip, mark, Tracker
