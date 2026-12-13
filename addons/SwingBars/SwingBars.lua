-- SwingBars: your auto attack swings as bars just under PowerStrip's
-- strip, dressed as its twin: 220 x 7, the cast bar's dark background and
-- thin bronze frame (ui-castingbar-background/-frame-c60), filled with the
-- game's swing-timer stone (ui-swingtimerbar-filling-*), the seconds left
-- to the bar's left. The user picked this look from a mock-up beside
-- PowerStrip (2026-12-13, option A of scratchpad/mockups/swingslim.html);
-- the first build, 11 high in the swing timer's own frame, was too bulky
-- next to it. The game says when a swing lands (PLAYER_SWING, with the
-- time to the next one) and whether the target is in reach (C_SwingTimer);
-- Clock.lua keeps the time in between.
--
-- What it does that the game's own bars (Blizzard_SwingTimer) do not:
-- - Bars show while you auto attack or shoot, and while a swing is still
--   running after you stop; not for the whole fight whether you swing or
--   not. The ranged bar only while Auto Shot or Shoot repeats. They
--   stack: what is not used leaves no gap.
-- - A swing that is due but has not come (out of reach, facing away, a
--   cast holding it) keeps its bar full, where the game's empties it and
--   looks the same as a swing that just landed.
-- - Out of reach turns the bar red at once, not only once a swing ends.
-- - Haste gained or lost mid-swing moves the running swing (Clock.lua).
-- - A queued Heroic Strike, Cleave, Maul or Raptor Strike (Data.lua) shows
--   its icon at the main-hand bar's end and turns the bar gold.
-- - A red band at the bar's end as wide as your latency: queue a next-swing
--   ability before the fill reaches it, or it may wait a swing.
--
-- No off-hand bar (the user, 2026-12-13): nothing you press waits for the
-- off-hand swing; Heroic Strike and the like go off on the main hand's.
--
-- At its first login it turns the game's own swing timer off (Options >
-- Gameplay > Advanced Options > Swing Timer gives it back); after that the
-- setting is yours.
--
-- /swing unlocks the bars to drag (both show, running), /swing again
-- locks them, /swing reset puts them back under PowerStrip.

local ADDON_NAME, ns = ...

local WIDTH = 220 -- PowerStrip's width, so the two line up
local HEIGHT = 7 -- PowerStrip's
local DEFAULT_POINT = { "CENTER", 0, -163 } -- without PowerStrip: where it would hang under its default -150
local GAP = 6 -- between bars, and under PowerStrip: 2 of bronze each and 2 clear
-- Number and icon stand taller than the 7-high bar (the user, 2026-12-13:
-- 8 and 11 were too small); bars stack 13 apart, so a 12 number on each
-- does not touch the next.
local TEXT_SIZE = 12
local TEXT_GAP = 10 -- from the number's right edge to the bar
local ICON_SIZE = 16
local ICON_MASK, ICON_RING = "UI-HUD-CoolDownManager-Mask", "UI-HUD-CoolDownManager-IconOverlay"
local NET_EVERY = 5 -- seconds between latency reads
local LATENCY_MAX = 0.5 -- of the bar, at most

local PLAIN = { 1, 1, 1 }
local FAR = { 1, 0.3, 0.25 }
local QUEUED = { 1, 0.78, 0.35 }
local LATENCY = { 0.85, 0.1, 0.05, 0.5 }
local FAR_TEXT = { 1, 0.35, 0.3 }

local MAIN, RANGED = 0, 2
if Enum and Enum.PlayerSwingType then
	MAIN = Enum.PlayerSwingType.MainHand or MAIN
	RANGED = Enum.PlayerSwingType.Ranged or RANGED
end
local ATTACK = 6603

-- The cast bar's art, as PowerStrip draws it: a 213 x 15 frame round a
-- 209 x 11 fill, so the frame reaches 2 out on every side and the
-- background 1 (211 x 13); corners cut 4 and 3 units keep their shape on a
-- lower bar. The cuts are counted in these sizes, whatever size
-- GetAtlasInfo reports.
local FRAME = { atlas = "ui-castingbar-frame", w = 213, h = 15, out = 2, cut = 4 }
-- The background art is opaque mid grey-brown (76/71/64 on average,
-- measured from the c60-2x art); the user wanted it darker (2026-12-13),
-- so it is shaded to about 27/25/22, keeping its grain. PowerStrip's is
-- left as it is.
local BACK = { atlas = "ui-castingbar-background", w = 211, h = 13, out = 1, cut = 3, shade = 0.35 }
local PLAIN_FILL = "Interface\\TargetingFrame\\UI-StatusBar"

local ROWS = {
	{ type = MAIN, height = HEIGHT, fill = "ui-swingtimerbar-filling-mainhand", text = true, latency = true, preview = 2.6 },
	{ type = RANGED, height = HEIGHT, fill = "ui-swingtimerbar-filling-ranged", text = true, latency = true, preview = 3.0 },
}

local db
local unlocked = false
local melee = false -- auto attack is on
local repeating = false -- Auto Shot or Shoot is on
local far = {} -- swing type -> the target is out of its reach
local known = {} -- next-swing spells this character knows
local queued -- the next-swing spell waiting for the swing, or nil
local latency, lastNet = 0, nil -- world latency in seconds, when read

local function Print(text, ...)
	print("|cff33ff99SwingBars|r: " .. text:format(...))
end

local function Secret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

local function Plain(value)
	if Secret(value) then
		return nil
	end
	return value
end

------------------------------------------------------------------------------
-- The bars
------------------------------------------------------------------------------

local block = CreateFrame("Frame", "SwingBarsFrame", UIParent)
block:SetSize(WIDTH, ROWS[1].height)
-- Where the bars go until dragged: hung under PowerStrip's strip, so they
-- follow it wherever it is moved (the first build sat at -172 while the
-- user's strip is saved at -174: on top of each other). Without PowerStrip,
-- under the middle of the screen. Asked again at login, once every addon
-- has loaded and PowerStrip has put its strip in its saved place.
local function PlaceDefault()
	block:ClearAllPoints()
	if PowerStripFrame then
		block:SetPoint("TOP", PowerStripFrame, "BOTTOM", 0, -GAP)
	else
		block:SetPoint(DEFAULT_POINT[1], UIParent, DEFAULT_POINT[1], DEFAULT_POINT[2], DEFAULT_POINT[3])
	end
end
PlaceDefault()
block:SetMovable(true)
block:SetClampedToScreen(true)
block:RegisterForDrag("LeftButton")
block:EnableMouse(false)
if ForeverSnap then ForeverSnap.Register(block) end
block:Hide()

-- Forever's own variant first (name-c60), then the plain name.
local function Atlas(name)
	if not (C_Texture and C_Texture.GetAtlasInfo) then
		return nil
	end
	for _, n in ipairs({ name .. "-c60", name }) do
		local info = C_Texture.GetAtlasInfo(n)
		if info and (info.file or info.filename) then
			return n, info
		end
	end
end

-- Whether the game has an atlas by exactly this name.
local function HasAtlas(name)
	local ok, info = pcall(function()
		return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	end)
	return ok and info ~= nil
end

-- An atlas drawn in nine pieces round `parent`, reaching `art.out` past it;
-- corners `art.cut` units square keep their shape, sides and middle
-- stretch; `art.shade` darkens it. False when the game has no such atlas.
local function NineSlice(parent, layer, art)
	local _, info = Atlas(art.atlas)
	if not info then
		return false
	end
	local file = info.file or info.filename
	local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
	local cx, cy = (r - l) * art.cut / art.w, (b - t) * art.cut / art.h
	local u = { l, l + cx, r - cx, r }
	local v = { t, t + cy, b - cy, b }
	local out, cut = art.out, art.cut
	local function Piece(col, row)
		local tex = parent:CreateTexture(nil, layer)
		tex:SetTexture(file)
		tex:SetTexCoord(u[col], u[col + 1], v[row], v[row + 1])
		if art.shade then
			tex:SetVertexColor(art.shade, art.shade, art.shade)
		end
		return tex
	end
	local tl, tr, bl, br = Piece(1, 1), Piece(3, 1), Piece(1, 3), Piece(3, 3)
	for _, c in ipairs({ tl, tr, bl, br }) do
		c:SetSize(cut, cut)
	end
	tl:SetPoint("TOPLEFT", parent, "TOPLEFT", -out, out)
	tr:SetPoint("TOPRIGHT", parent, "TOPRIGHT", out, out)
	bl:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -out, -out)
	br:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", out, -out)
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

local function NewRow(spec)
	local row = { type = spec.type, height = spec.height, preview = spec.preview, clock = ns.NewClock() }
	local f = CreateFrame("Frame", nil, block)
	f:SetSize(WIDTH, spec.height)
	f:Hide()
	row.frame = f

	if not NineSlice(f, "BACKGROUND", BACK) then
		local back = f:CreateTexture(nil, "BACKGROUND")
		back:SetPoint("TOPLEFT", -1, 1)
		back:SetPoint("BOTTOMRIGHT", 1, -1)
		back:SetColorTexture(0, 0, 0, 0.75)
	end

	local bar = CreateFrame("StatusBar", nil, f)
	bar:SetAllPoints()
	local fill = Atlas(spec.fill)
	bar:SetStatusBarTexture(fill or PLAIN_FILL)
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(0)
	row.bar = bar

	-- Latency: over the fill's end, under the bronze.
	if spec.latency then
		local band = bar:CreateTexture(nil, "OVERLAY")
		band:SetPoint("TOPRIGHT")
		band:SetPoint("BOTTOMRIGHT")
		band:SetColorTexture(LATENCY[1], LATENCY[2], LATENCY[3], LATENCY[4])
		band:SetWidth(1)
		band:Hide()
		row.band = band
	end

	-- The bronze frame over the fill's ends; its middle is clear.
	local edge = CreateFrame("Frame", nil, f)
	edge:SetAllPoints()
	edge:SetFrameLevel(bar:GetFrameLevel() + 1)
	NineSlice(edge, "ARTWORK", FRAME)

	local top = CreateFrame("Frame", nil, f)
	top:SetAllPoints()
	top:SetFrameLevel(bar:GetFrameLevel() + 2)

	-- No pip on the fill's end (the user had the game's removed, 2026-12-13).

	if spec.text then
		local text = top:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		local file, _, flags = text:GetFont()
		if file then
			text:SetFont(file, TEXT_SIZE, flags)
		end
		text:SetPoint("RIGHT", f, "LEFT", -TEXT_GAP, 0)
		text:SetJustifyH("RIGHT")
		row.text = text
	end

	-- The queued next-swing spell, just past the main bar's end, dressed as
	-- CombatScroll, BuffNag and LootFeed dress theirs (the user asked for
	-- the same, 2026-12-13): the Cooldown Manager's rounded mask and border
	-- ring over the uncropped picture, the ring reaching a fifth of the
	-- icon past it across and a unit less up and down. A cropped picture
	-- with a thin dark edge stands in on a client without those atlases.
	if spec.type == MAIN then
		local rounded = HasAtlas(ICON_MASK) and HasAtlas(ICON_RING)
		local reach = rounded and ICON_SIZE * 0.2 or 1
		local holder = CreateFrame("Frame", nil, top)
		holder:SetSize(ICON_SIZE, ICON_SIZE)
		-- The ring clears the bar's bronze by 2.
		holder:SetPoint("LEFT", f, "RIGHT", FRAME.out + 2 + reach, 0)
		local icon = holder:CreateTexture(nil, "ARTWORK")
		icon:SetAllPoints()
		if rounded then
			local mask = holder:CreateMaskTexture()
			mask:SetAtlas(ICON_MASK)
			mask:SetAllPoints(icon)
			icon:AddMaskTexture(mask)
			local ring = holder:CreateTexture(nil, "OVERLAY")
			ring:SetAtlas(ICON_RING)
			ring:SetPoint("TOPLEFT", icon, "TOPLEFT", -reach, reach - 1)
			ring:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", reach, -(reach - 1))
			row.ring = ring
		else
			icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			local edge = holder:CreateTexture(nil, "BACKGROUND")
			edge:SetColorTexture(0, 0, 0, 1)
			edge:SetPoint("TOPLEFT", icon, "TOPLEFT", -1, 1)
			edge:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
			row.edge = edge
		end
		holder:Hide()
		row.icon, row.iconFrame = icon, holder
	end
	return row
end

for i, spec in ipairs(ROWS) do
	ROWS[i] = NewRow(spec)
end
local rowOf = {}
for _, row in ipairs(ROWS) do
	rowOf[row.type] = row
end

local handle = block:CreateTexture(nil, "BACKGROUND", nil, -1)
handle:SetPoint("TOPLEFT", -4, 6)
handle:SetPoint("BOTTOMRIGHT", 4, -6)
handle:SetColorTexture(0.1, 0.8, 0.2, 0.8)
handle:Hide()
block:SetHitRectInsets(-4, -4, -6, -6)

local label = block:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
label:SetPoint("BOTTOM", handle, "TOP", 0, 4)
label:SetText("SwingBars: drag to move, /swing to lock")
label:Hide()

------------------------------------------------------------------------------
-- What shows
------------------------------------------------------------------------------

local function Away()
	return Plain(UnitIsDeadOrGhost("player")) or Plain(UnitOnTaxi("player"))
end

-- Whether a bar shows: while its hand is in use, and while a swing of it is
-- still running.
local function Wanted(row, now)
	if unlocked then
		return true
	end
	if Away() then
		return false
	end
	local _, _, due = row.clock:Progress(now)
	local running = due == false
	if row.type == RANGED then
		-- Only once a ranged swing was seen: if the game sends none for
		-- some weapon, an always-full bar would say nothing.
		return running or (repeating and row.clock:Known())
	end
	return melee or running
end

local function ApplyLook(row)
	local isFar = far[row.type] and not unlocked
	local showQueued = row.icon and (queued or (unlocked and known[1]))
	local c = isFar and FAR or (showQueued and QUEUED) or PLAIN
	row.bar:SetStatusBarColor(c[1], c[2], c[3])
	if row.text then
		local t = isFar and FAR_TEXT or PLAIN
		row.text:SetTextColor(t[1], t[2], t[3])
	end
	if row.icon then
		if showQueued then
			row.icon:SetTexture(C_Spell.GetSpellTexture(showQueued))
		end
		row.iconFrame:SetShown(showQueued and true or false)
	end
end

local function ApplyLooks()
	for _, row in ipairs(ROWS) do
		ApplyLook(row)
	end
end

-- Shown bars stack down from the first one's place.
local function Layout(now)
	local y, any = 0, false
	for _, row in ipairs(ROWS) do
		row.wanted = Wanted(row, now)
		if row.wanted then
			row.frame:ClearAllPoints()
			row.frame:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -y)
			row.frame:Show()
			y = y + row.height + GAP
			any = true
		else
			row.frame:Hide()
		end
	end
	block:SetShown(any)
end

local function Draw(row, now)
	local p, left, due
	if unlocked and not (melee or repeating) then
		-- A swing every `preview` seconds, so the bars can be seen moving.
		left = row.preview - now % row.preview
		p, due = 1 - left / row.preview, false
	else
		p, left, due = row.clock:Progress(now)
		if not p then
			p, left, due = 1, 0, true -- nothing seen yet: ready to swing
		end
	end
	row.bar:SetValue(p)
	if row.text then
		if due then
			row.text:SetText("")
		else
			row.text:SetFormattedText("%.1f", left)
		end
	end
	if row.band then
		local duration = row.clock.duration or row.preview
		local share = math.min(latency / duration, LATENCY_MAX)
		local width = WIDTH * share
		if width < 1 then
			row.band:Hide()
		else
			if width ~= row.bandWidth then
				row.band:SetWidth(width)
				row.bandWidth = width
			end
			row.band:Show()
		end
	end
end

local function ReadLatency(now)
	lastNet = now
	local _, _, _, world = GetNetStats()
	world = Plain(world)
	if type(world) == "number" and world >= 0 then
		latency = world / 1000
	end
end

block:SetScript("OnUpdate", function()
	local now = GetTime()
	if not lastNet or now - lastNet >= NET_EVERY then
		ReadLatency(now)
	end
	for _, row in ipairs(ROWS) do
		if Wanted(row, now) ~= row.wanted then
			Layout(now)
			break
		end
	end
	for _, row in ipairs(ROWS) do
		if row.wanted then
			Draw(row, now)
		end
	end
end)

local function Refresh()
	Layout(GetTime())
end

------------------------------------------------------------------------------
-- What the game says
------------------------------------------------------------------------------

-- Weapon speeds as plain numbers, nil where the game keeps them secret.
local function Speeds()
	local main, _, ranged = UnitAttackSpeed("player")
	return Plain(main), Plain(ranged)
end

-- Range events come only for swing types asked for. Asked again whenever
-- it matters, since the game's own bars switch it off for theirs.
local function EnableRange()
	if not (C_SwingTimer and C_SwingTimer.EnableRangeCheck) then
		return
	end
	for _, row in ipairs(ROWS) do
		pcall(C_SwingTimer.EnableRangeCheck, row.type, true)
	end
end

local function AskRange()
	if not (C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange) then
		return
	end
	for _, row in ipairs(ROWS) do
		local ok, inRange = pcall(C_SwingTimer.IsTargetWithinSwingRange, row.type)
		-- Nil is "could not tell", which must not count as out of reach.
		far[row.type] = ok and Plain(inRange) == false
	end
	ApplyLooks()
end

local function UpdateKnown()
	known = {}
	for _, id in ipairs(ns.nextSwing or {}) do
		local ok, yes = pcall(C_SpellBook.IsSpellKnown, id)
		if ok and Plain(yes) == true then
			known[#known + 1] = id
		end
	end
end

local function UpdateQueued()
	local found
	for _, id in ipairs(known) do
		local ok, current = pcall(C_Spell.IsCurrentSpell, id)
		if ok and Plain(current) == true then
			found = id
			break
		end
	end
	if found ~= queued then
		queued = found
		ApplyLook(rowOf[MAIN])
	end
end

local function TurnOffDefault()
	if db.defaultTurnedOff then
		return
	end
	db.defaultTurnedOff = true
	if GetCVarBool and GetCVarBool("showSwingTimer") then
		if C_CVar and C_CVar.SetCVar then
			C_CVar.SetCVar("showSwingTimer", "0")
		else
			SetCVar("showSwingTimer", "0")
		end
		Print("turned the game's own swing timer off; Options > Gameplay > Advanced Options > Swing Timer brings it back.")
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_SWING")
events:RegisterEvent("PLAYER_SWING_RANGE_UPDATE")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_ENTER_COMBAT") -- auto attack on
events:RegisterEvent("PLAYER_LEAVE_COMBAT") -- and off
events:RegisterEvent("START_AUTOREPEAT_SPELL")
events:RegisterEvent("STOP_AUTOREPEAT_SPELL")
events:RegisterEvent("WEAPON_SLOT_CHANGED")
events:RegisterEvent("CURRENT_SPELL_CAST_CHANGED")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("CVAR_UPDATE")
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("PLAYER_ALIVE")
events:RegisterEvent("PLAYER_UNGHOST")
events:RegisterEvent("PLAYER_CONTROL_LOST") -- a flight path starts
events:RegisterEvent("PLAYER_CONTROL_GAINED")
events:RegisterUnitEvent("UNIT_ATTACK_SPEED", "player")

events:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
	local now = GetTime()
	if event == "PLAYER_SWING" then
		local kind = arg2
		local row = rowOf[kind]
		-- The length is not documented as ever secret; should it be, the
		-- last plain one stands in.
		local duration = Plain(arg1) or (row and row.clock.duration)
		if row and duration then
			row.clock:Swing(now, duration)
			Refresh()
		end
		UpdateQueued()
	elseif event == "PLAYER_SWING_RANGE_UPDATE" then
		local kind, inRange, checked = arg1, Plain(arg2), Plain(arg3)
		far[kind] = checked == true and inRange == false
		if rowOf[kind] then
			ApplyLook(rowOf[kind])
		end
	elseif event == "UNIT_ATTACK_SPEED" then
		local main, ranged = Speeds()
		rowOf[MAIN].clock:Rescale(now, main)
		rowOf[RANGED].clock:Rescale(now, ranged)
	elseif event == "WEAPON_SLOT_CHANGED" then
		-- A swap starts a running swing over at the new weapon's speed, as
		-- the game's own bars do; one already due stays due.
		local main, ranged = Speeds()
		local speeds = { [MAIN] = main, [RANGED] = ranged }
		for _, row in ipairs(ROWS) do
			local _, _, due = row.clock:Progress(now)
			if due == false then
				row.clock:Restart(now, speeds[row.type])
			end
		end
		EnableRange()
		Refresh()
	elseif event == "PLAYER_ENTER_COMBAT" or event == "PLAYER_LEAVE_COMBAT" then
		melee = event == "PLAYER_ENTER_COMBAT"
		if melee then
			EnableRange()
			AskRange()
		end
		Refresh()
	elseif event == "START_AUTOREPEAT_SPELL" or event == "STOP_AUTOREPEAT_SPELL" then
		repeating = event == "START_AUTOREPEAT_SPELL"
		if repeating then
			EnableRange()
			AskRange()
		end
		Refresh()
	elseif event == "PLAYER_TARGET_CHANGED" then
		EnableRange()
		AskRange()
	elseif event == "CURRENT_SPELL_CAST_CHANGED" then
		UpdateQueued()
	elseif event == "SPELLS_CHANGED" then
		UpdateKnown()
		UpdateQueued()
	elseif event == "CVAR_UPDATE" then
		if arg1 == "showSwingTimer" then
			EnableRange()
		end
	elseif event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			SwingBarsDB = SwingBarsDB or {}
			db = SwingBarsDB
			if db.point then
				block:ClearAllPoints()
				block:SetPoint(db.point[1], UIParent, db.point[1], db.point[2], db.point[3])
			end
		end
	elseif event == "PLAYER_LOGIN" then
		if not db.point then
			PlaceDefault()
		end
		TurnOffDefault()
	elseif event == "PLAYER_ENTERING_WORLD" then
		local ok, attacking = pcall(C_Spell.IsCurrentSpell, ATTACK)
		melee = ok and Plain(attacking) == true
		UpdateKnown()
		UpdateQueued()
		EnableRange()
		AskRange()
		Refresh()
	else
		Refresh() -- dead, alive, on or off a flight path
	end
end)

------------------------------------------------------------------------------
-- Moving
------------------------------------------------------------------------------

block:SetScript("OnDragStart", function()
	block:StartMoving()
end)
block:SetScript("OnDragStop", function()
	block:StopMovingOrSizing()
	local point, _, _, x, y = block:GetPoint(1)
	db.point = { point, x, y }
end)

local function SetUnlocked(on)
	unlocked = on
	block:EnableMouse(on)
	handle:SetShown(on)
	label:SetShown(on)
	ApplyLooks()
	Refresh()
end

SLASH_SWINGBARS1 = "/swing"
SLASH_SWINGBARS2 = "/swingbars"
SlashCmdList.SWINGBARS = function(msg)
	msg = (msg or ""):lower():match("^%s*(.-)%s*$")
	if msg == "reset" then
		db.point = nil
		PlaceDefault()
		Print("back in its place.")
	elseif InCombatLockdown() then
		Print("not in a fight.")
	else
		SetUnlocked(not unlocked)
		Print(unlocked and "unlocked: drag the bars, /swing to lock." or "locked.")
	end
end

ns.block, ns.rows = block, rowOf
