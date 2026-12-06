-- PlayerDebuffs: the debuffs on you and the debuffs on your pet, as two
-- free-standing rows of icons: yours on top, your pet's under it.
--
-- How, within Forever's rules: the aura container TargetDebuffs uses
-- (Blizzard_AuraContainer: the AuraContainer intrinsic with
-- CustomAuraContainerTemplate), one per row, on "player" and on "pet", each
-- with one "HARMFUL" group: every debuff, whoever cast it. Blizzard's secure
-- code reads the auras, sorts, lays out and shows the buttons; this file
-- only hands it the regions to draw into and never sees aura data. The
-- buttons look like TargetDebuffs' (stacks on top, time left as a number
-- underneath, border coloured by dispel type), plus the dispel type's
-- symbol on the top right corner as the game's own debuff buttons have it.
--
-- Hiding long debuffs (option, on by default): the game does not let an
-- addon drop a debuff by its spell on a unit you can help unless the spell
-- is never secret (AuraContainerUtil.CanApplyIdentityCandidateFilters);
-- Boosted Rest, the hour-long Camp Tent lockout, is secret (seen in game).
-- What is allowed is a longest duration (candidateFilters.maxDuration), so
-- the option hides every debuff of an hour or more. The container also
-- drops debuffs without a duration under that filter, by design.
--
-- No mouse interaction: every button has its mouse switched off as it is
-- created, so there are no tooltips and clicks go through to the world.
--
-- Layout: a container's size is secret and nothing of ours may be anchored
-- to it, so the pet row cannot hang from the player row. Instead both hang
-- by their top centre from frames of our own a fixed row apart, and the
-- player row is wide enough for all its buttons (one line, never wraps), so
-- the rows never overlap. Without a pet the pet row is empty.
--
-- Which way the rows grow follows where they are on the screen, by sixths
-- of its width, mirrored on both halves: in the outer sixth they grow away
-- from the screen's edge, in the two sixths nearer the middle towards the
-- edge (left to right: right, left, left | right, right, left). Only on the
-- screen's centre line, or within half an icon of it, they stay centred on
-- the anchor. Growing right means starting at the anchor's left edge,
-- growing left starting at its right edge. Each row resizes itself to
-- its icons after every layout (CustomAuraContainerFlowLayoutMixin's
-- OnLayoutComplete), so hanging it from the anchor by the matching point
-- (TOPLEFT, TOPRIGHT or TOP) keeps that edge or middle in place. The choice
-- is made at login and after every drag. The anchor is
-- invisible and ignores the mouse until /playerdebuffs unlocks it, which
-- shows one square per row; drag the top one. /playerdebuffs again locks it.

local ADDON_NAME = ...

local ICON = 30
local PET_ICON = 24 -- the pet's row is a little smaller
local SYMBOL = 12 -- the dispel type symbol on the corner of a 30 px icon; scaled with the icon
local SPACING = 3
local ROW_GAP = 14 -- between the rows: room for the stack count on the pet row's top border
local MAX_PLAYER = 16 -- one line: the player row never wraps into the pet row
local MAX_PET = 8
-- With the option on, debuffs lasting longer than this are hidden. Boosted
-- Rest lasts exactly 3600 s (SpellMisc/SpellDuration, build 1.60.1.71309)
-- and the container compares an aura's full duration, not the time left.
local MAX_DURATION = 3599
local DEFAULT_POINT = { "CENTER", 0, -220 }

local db
local rows = {} -- the two aura containers, player first
local SIDES = { -- per alignment: the point a row hangs by, and the way it grows
	left = { point = "TOPLEFT", grow = "Right" },
	center = { point = "TOP", grow = "Right" },
	right = { point = "TOPRIGHT", grow = "Left" },
}

-- Duration text in TotemBarTimes' style, without the unit for seconds:
-- "7", "4m", "2h". Minutes from 91 s and hours from 5401 s, rounded up, as
-- TotemBarTimes' seconds formatter does; seconds rounded down.
local function SecondsOnlyNumber()
	local f = C_StringUtil.CreateNumericRuleFormatter()
	local R = Enum.NumericRuleFormatRounding
	f:SetBreakpoints({
		{ threshold = 0, step = 1, rounding = R.Down, format = "%d" },
		{ threshold = 1 + 1.5 * SECONDS_PER_MIN, format = "%dm", components = { { div = SECONDS_PER_MIN, step = 1, rounding = R.Up } } },
		{ threshold = 1 + 1.5 * SECONDS_PER_HOUR, format = "%dh", components = { { div = SECONDS_PER_HOUR, step = 1, rounding = R.Up } } },
	})
	return f
end

-- The one TotemBarTimes uses ("7s"), kept as the fallback.
local function WithUnits()
	local f = C_StringUtil.CreateSecondsFormatter()
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(Enum.LuaCurveType.Step)
	curve:AddPoint(0, Enum.SecondsFormatterInterval.Seconds)
	curve:AddPoint(1 + 1.5 * SECONDS_PER_MIN, Enum.SecondsFormatterInterval.Minutes)
	curve:AddPoint(1 + 1.5 * SECONDS_PER_HOUR, Enum.SecondsFormatterInterval.Hours)
	f:SetDefaultAbbreviation(Enum.SecondsFormatterAbbreviation.OneLetter)
	f:SetRounding(Enum.SecondsFormatterRounding.Truncate)
	f:SetCanRoundUpLastUnit(true)
	f:SetMinInterval(Enum.SecondsFormatterInterval.Seconds)
	f:SetMaxIntervalCurve(curve)
	f:SetDesiredUnitCount(1)
	f:SetStripIntervalWhitespace(Enum.SecondsFormatterIntervalWhitespace.StripIgnoreLocale)
	return f
end

-- No Blizzard code uses the rule formatter, so it is written from the API
-- documentation only; if the game refuses it, keep "7s" and say so.
local formatter
do
	local ok, f = pcall(SecondsOnlyNumber)
	if ok then
		formatter = f
	else
		formatter = WithUnits()
		print("|cffff8000PlayerDebuffs:|r number-only seconds refused, showing \"7s\": " .. tostring(f))
	end
end

------------------------------------------------------------------------------
-- The anchors
------------------------------------------------------------------------------

local anchor = CreateFrame("Frame", "PlayerDebuffsAnchor", UIParent)
anchor:SetSize(ICON, ICON)
anchor:SetPoint(DEFAULT_POINT[1], UIParent, DEFAULT_POINT[1], DEFAULT_POINT[2], DEFAULT_POINT[3])
anchor:SetMovable(true)
if ForeverSnap then ForeverSnap.Register(anchor) end -- snaps to the screen and our other frames
anchor:SetClampedToScreen(true)
anchor:RegisterForDrag("LeftButton")
anchor:EnableMouse(false)

-- The pet row's anchor: a fixed row under the player's.
local petAnchor = CreateFrame("Frame", "PlayerDebuffsPetAnchor", anchor)
-- As wide as the player's anchor so the rows' edges line up when they grow
-- from an edge; as tall as a pet icon.
petAnchor:SetSize(ICON, PET_ICON)
petAnchor:SetPoint("TOP", anchor, "BOTTOM", 0, -ROW_GAP)

local function Handle(frame, r, g, b, text)
	local tex = frame:CreateTexture(nil, "BACKGROUND")
	tex:SetAllPoints()
	tex:SetColorTexture(r, g, b, 0.6)
	tex:Hide()
	local name = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	name:SetPoint("CENTER")
	name:SetText(text)
	name:Hide()
	return tex, name
end

local handle, handleText = Handle(anchor, 0.1, 0.8, 0.2, "you")
local petHandle, petHandleText = Handle(petAnchor, 0.2, 0.5, 0.9, "pet")

local label = anchor:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
label:SetPoint("BOTTOM", anchor, "TOP", 0, 6)
label:SetText("PlayerDebuffs: drag to move, /playerdebuffs to lock")
label:Hide()

-- Where the rows start, from the sixth of the screen the anchor's middle
-- is in: 1 grows right, 2-3 grow left, 4-5 grow right, 6 grows left; on the
-- centre line (within CENTER_SLACK) centred.
local BY_SIXTH = { "left", "right", "right", "left", "left", "right" }
local CENTER_SLACK = ICON / 2

local function Alignment()
	local x = anchor:GetCenter()
	local width = UIParent:GetWidth()
	if not x or not width or width <= 0 then
		return "center"
	end
	if math.abs(x - width / 2) <= CENTER_SLACK then
		return "center"
	end
	local sixth = math.min(6, math.max(1, math.floor(x / width * 6) + 1))
	return BY_SIXTH[sixth]
end

local pendingAlign = false
local ApplyFilters, RegisterSettings -- defined with the option, below
local events -- made below; for the wait on the end of combat

-- Hang both rows from their anchors by the point that fits the sixth of
-- the screen they are in, and grow them away from it. Should the game count
-- a container as protected in combat, wait for the end of combat.
local function AlignRows()
	for _, row in ipairs(rows) do
		if InCombatLockdown() and row:IsProtected() then
			pendingAlign = true
			events:RegisterEvent("PLAYER_REGEN_ENABLED")
			return
		end
	end
	local how = SIDES[Alignment()]
	for _, row in ipairs(rows) do
		local parent = row:GetParent()
		row:ClearAllPoints()
		row:SetPoint(how.point, parent, how.point, 0, 0)
		row:SetFlowLayoutAnchorPoint(how.point == "TOPRIGHT" and "TOPRIGHT" or "TOPLEFT")
		row:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection[how.grow], AnchorUtil.FlowDirection.Down)
	end
end

local function ApplyPosition()
	local point = db.point
	anchor:ClearAllPoints()
	anchor:SetPoint(point[1], UIParent, point[1], point[2], point[3])
	AlignRows()
end

local function SetUnlocked(unlocked)
	for _, region in ipairs({ handle, handleText, petHandle, petHandleText, label }) do
		region:SetShown(unlocked)
	end
	anchor:EnableMouse(unlocked)
end

anchor:SetScript("OnDragStart", function()
	anchor:StartMoving()
end)
anchor:SetScript("OnDragStop", function()
	anchor:StopMovingOrSizing()
	local point, _, _, x, y = anchor:GetPoint(1)
	db.point = { point, x, y }
	AlignRows()
end)

------------------------------------------------------------------------------
-- The rows
------------------------------------------------------------------------------

-- Called by the container for every button it creates, before it locks the
-- button down. The regions must be children of the button. The looks are
-- the game's own for a debuff: a square icon inside the UI-Debuff-Overlays
-- border, coloured by dispel type.
local function InitButton(button, size)
	button:SetSize(size, size)
	button:EnableMouse(false)

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	button:SetIcon(icon)

	-- Stacks, centred on the top border: the string's middle sits on the
	-- icon's top edge, drawn over the border (sublevel 7). Spans the icon's
	-- width with the same 2 px nudge right as the time text below.
	local count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal", 7)
	count:SetPoint("LEFT", button, "TOPLEFT", -2, 0)
	count:SetPoint("RIGHT", button, "TOPRIGHT", 6, 0)
	count:SetJustifyH("CENTER")
	count:SetWordWrap(false)
	button:SetApplicationCount(count) -- shown from two stacks up

	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Buttons\\UI-Debuff-Overlays")
	border:SetTexCoord(0.296875, 0.5703125, 0, 0.515625)
	border:SetPoint("TOPLEFT", -1, 1)
	border:SetPoint("BOTTOMRIGHT", 1, -1)
	button:AddDispelTypeTexture(border, {
		-- Keep the texture, colour it by dispel type: AuraUtil.SetAuraBorderColor.
		style = Enum.CustomAuraButtonDispelTypeTextureStyle.PreserveAsset,
		showWhenHarmful = true,
		showWhenHelpful = false,
		showWithoutDispelType = true,
	})

	-- The dispel type's symbol on the top right corner, as the game's own
	-- debuff buttons have it: AuraUtil.SetAuraDispelTypeIcon, which picks
	-- RaidFrame-Icon-Debuff<Type>. Hidden for a debuff without a type. Drawn
	-- over the border (sublevel 6, the stacks are 7).
	local symbol = button:CreateTexture(nil, "OVERLAY", nil, 6)
	symbol:SetSize(SYMBOL * size / ICON, SYMBOL * size / ICON)
	symbol:SetPoint("CENTER", button, "TOPRIGHT", -2, -2)
	button:AddDispelTypeTexture(symbol, {
		style = Enum.CustomAuraButtonDispelTypeTextureStyle.Icon,
		showWhenHarmful = true,
		showWhenHelpful = false,
		showWithoutDispelType = false,
	})

	-- Time left as text, centred along the bottom of the icon, no swipe:
	-- TotemBarTimes' look. It spans the icon's width so the text is centred
	-- on the icon whatever width the string itself gets. Moved 2 px right:
	-- measured in game, plain "7s" and the game's "12s" both drew ~2 px left
	-- of the icon's centre (the formatter adds no padding).
	local duration = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal", 7)
	duration:SetPoint("BOTTOMLEFT", -2, 1)
	duration:SetPoint("BOTTOMRIGHT", 6, 1)
	duration:SetJustifyH("CENTER")
	duration:SetWordWrap(false)
	local font, fontSize = duration:GetFont()
	duration:SetFont(font, fontSize, "THICKOUTLINE")
	button:SetDurationText(duration, { textFormatter = formatter })
end

local function Row(name, parent, unit, maxFrameCount, size)
	local container = CreateFrame("AuraContainer", name, parent, "CustomAuraContainerTemplate")
	container:SetPoint("TOP", parent, "TOP", 0, 0) -- until AlignRows picks the side
	container:SetFlowLayoutMaximumLineSize(maxFrameCount * size + (maxFrameCount - 1) * SPACING)
	container:SetUnit(unit)
	container:AddAuraGroup("Debuffs", "HARMFUL", {
		maxFrameCount = maxFrameCount,
		initializeFrame = function(button) InitButton(button, size) end,
		layout = {
			elementSpacing = SPACING,
			lineSpacing = SPACING,
			groupLineSpacing = SPACING,
			elementWidth = size,
			elementHeight = size,
		},
	})
	rows[#rows + 1] = container
	return container
end

Row("PlayerDebuffsPlayer", anchor, "player", MAX_PLAYER, ICON)
local petRow = Row("PlayerDebuffsPet", petAnchor, "pet", MAX_PET, PET_ICON)

------------------------------------------------------------------------------
-- The long-debuff option
------------------------------------------------------------------------------

local pendingFilters = false

-- Give both rows the filter that matches the option. Should the game count
-- a container as protected in combat, wait for the end of combat.
function ApplyFilters()
	for _, row in ipairs(rows) do
		if InCombatLockdown() and row:IsProtected() then
			pendingFilters = true
			events:RegisterEvent("PLAYER_REGEN_ENABLED")
			return
		end
	end
	local filters = db.hideLong and { maxDuration = MAX_DURATION } or nil
	for _, row in ipairs(rows) do
		row:SetAuraGroupCandidateFilters("Debuffs", filters)
	end
end

local function SetHideLong(value)
	db.hideLong = value and true or false
	ApplyFilters()
end

-- Options > AddOns > PlayerDebuffs. Without the game's settings API the
-- slash command still does it.
local settingsCategory

function RegisterSettings()
	if settingsCategory or not (Settings and Settings.RegisterVerticalLayoutCategory
		and Settings.RegisterProxySetting and Settings.CreateCheckbox and Settings.RegisterAddOnCategory) then
		return
	end
	local category = Settings.RegisterVerticalLayoutCategory("PlayerDebuffs")
	local setting = Settings.RegisterProxySetting(category, "PlayerDebuffs_hideLong", Settings.VarType.Boolean,
		"Hide debuffs of an hour or longer", true, function() return db.hideLong end, SetHideLong)
	Settings.CreateCheckbox(category, setting,
		"Hides Boosted Rest from a Camp Tent. The game only allows this by length, so it also hides every other debuff of an hour or more, and debuffs without a duration.")
	Settings.RegisterAddOnCategory(category)
	settingsCategory = category
end

------------------------------------------------------------------------------
-- Events and the slash command
------------------------------------------------------------------------------

events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
-- A new pet under the same token: ask for a full refresh, as the
-- container's own notes say to do; it does not listen for this itself.
events:RegisterUnitEvent("UNIT_PET", "player")
events:SetScript("OnEvent", function(_, event, arg)
	if event == "UNIT_PET" then
		petRow:UpdateAllAuras()
	elseif event == "PLAYER_REGEN_ENABLED" then
		events:UnregisterEvent(event)
		if pendingAlign then
			pendingAlign = false
			AlignRows()
		end
		if pendingFilters then
			pendingFilters = false
			ApplyFilters()
		end
	elseif arg == ADDON_NAME then
		PlayerDebuffsDB = PlayerDebuffsDB or {}
		db = PlayerDebuffsDB
		db.point = db.point or { DEFAULT_POINT[1], DEFAULT_POINT[2], DEFAULT_POINT[3] }
		if db.hideLong == nil then
			db.hideLong = true -- on unless turned off
		end
		ApplyPosition()
		ApplyFilters()
		RegisterSettings()
	end
end)

SLASH_PLAYERDEBUFFS1 = "/playerdebuffs"
SlashCmdList.PLAYERDEBUFFS = function(msg)
	local word = msg:lower():match("^%s*(%S*)")
	if word == "reset" then
		db.point = { DEFAULT_POINT[1], DEFAULT_POINT[2], DEFAULT_POINT[3] }
		ApplyPosition()
		return
	elseif word == "long" then
		SetHideLong(not db.hideLong)
		print(("|cffff8000PlayerDebuffs:|r debuffs of an hour or longer are %s."):format(db.hideLong and "hidden" or "shown"))
		return
	elseif word == "options" then
		if settingsCategory and Settings.OpenToCategory then
			Settings.OpenToCategory(settingsCategory:GetID())
		end
		return
	end
	SetUnlocked(not handle:IsShown())
end
