-- Purgeable buffs (/fplates purge): every Magic buff on an enemy, as a row of
-- icons left of its health bar: what Purge or Dispel Magic can take off;
-- then, nearest the bar, the buffs Blizzard's own list would have shown.
--
-- Why: Blizzard's own buff list on an enemy plate (AurasFrame.BuffListFrame)
-- keeps only buffs that are stealable or that C_Spell.IsSpellImportant
-- marks, and at most two (Blizzard_NamePlateAuras.lua, AddAura). Renew and
-- the like never show there. While this is on, that list is made invisible
-- (SetAlpha 0) on enemy plates and this row takes its place; it comes back
-- on friendly plates and when this is switched off.
--
-- How, within Forever's rules: one aura container per plate
-- (CustomAuraContainerTemplate, as in TargetDebuffs), on the plate's unit,
-- with the filter "HELPFUL" and the candidate filter includeDispelTypes =
-- { Magic = true }. Dispel-type filters are applied on any unit, unlike
-- spell-ID filters (AuraContainerUtil.DoesAuraPassCandidateFilters, build
-- 1.60.1.71346). A second group keeps what Blizzard's list showed: the
-- filter "HELPFUL|IMPORTANT" (AuraUtil.AuraFilters.Important: "helpful auras
-- that show on enemy nameplates even if non-stealable"), with Magic left
-- out: groups pick their auras on their own, so a Magic important buff would
-- show twice. Stealable buffs are Magic, so the first group has them.
-- Groups are laid out in the order they are added. Blizzard's secure code fills, lays out and shows the icons;
-- this file never sees aura data, so secret auras in a fight do not matter.
--
-- Placement: the row hangs by its right edge from a frame of our own, so it
-- grows leftwards. That frame sits where Blizzard's buff list starts (left
-- of the elite/rare mark), or left of Quest enemies' "!" while that shows:
-- the container's width is secret, so the "!" cannot follow the row and the
-- row follows the "!" instead. QuestTarget.lua calls ns.QuestMarkMoved.
--
-- Nothing is written into Blizzard's fields and no Blizzard layout function
-- is called (see Core.lua); the only call on a Blizzard frame is SetAlpha
-- on the buff list, which Blizzard itself never sets.

local _, ns = ...
local IsSecret = ns.IsSecret

local ICON = 25 -- NamePlateConstants.AURA_ITEM_HEIGHT
local SPACING = 0 -- Blizzard's lists have no padding
local MAX_BUFFS = 4
local GAP = 3 -- between the row and the bar's left end
local MAX_IMPORTANT = 2 -- Blizzard's buff list: maxAuraItemsDisplayed

local feature
local plateOfUnit = {} -- nameplate unit token -> nameplate frame, while shown
local rows = {} -- nameplate frame -> { anchor = frame, container = AuraContainer }
local hidden = {} -- nameplate frame -> true while Blizzard's buff list is invisible

local function BuffList(plate)
	local auras = plate.UnitFrame and plate.UnitFrame.AurasFrame
	return auras and auras.BuffListFrame
end

local function IsShownSafe(frame)
	local ok, shown = pcall(frame.IsShown, frame)
	return ok and not IsSecret(shown) and shown == true
end

-- An enemy you can attack; false when that cannot be read.
local function IsEnemy(unit)
	local ok, enemy = pcall(UnitCanAttack, "player", unit)
	return ok and not IsSecret(enemy) and enemy == true
end

-- QuestTarget asks this to leave the invisible list out of its anchoring.
function ns.BuffListHidden(plate)
	return hidden[plate] == true
end

local function ReanchorQuestMark(plate)
	local mark = ns.questIndicators and ns.questIndicators[plate]
	if mark and mark.Anchor then
		mark.Anchor()
	end
end

local function SetBlizzardHidden(plate, hide)
	local list = BuffList(plate)
	if not list or (hidden[plate] == true) == hide then
		return
	end
	if pcall(list.SetAlpha, list, hide and 0 or 1) then
		hidden[plate] = hide or nil
		ReanchorQuestMark(plate)
	end
end

-- Where the row's right edge goes; see the header.
local function Place(plate)
	local row = rows[plate]
	if not row then
		return
	end
	local anchor = row.anchor
	anchor:ClearAllPoints()
	local quest = ns.questIndicators and ns.questIndicators[plate]
	local list = BuffList(plate)
	local unitFrame = plate.UnitFrame
	local bar = unitFrame and unitFrame.HealthBarsContainer
	if quest and IsShownSafe(quest) then
		-- The "!" is thin in a square texture: overlap its clear edge.
		-- (Offsets are in the row's own scale.)
		anchor:SetPoint("RIGHT", quest, "LEFT", 4, 0)
	elseif list then
		-- 3 px clear of where Blizzard's list starts: there the icon's frame
		-- (6 px wider than the icon) touched the bar (screenshot 2026-12-20).
		anchor:SetPoint("RIGHT", list, "RIGHT", -GAP, 0)
	elseif bar then
		anchor:SetPoint("RIGHT", bar, "LEFT", -4, 0)
	else
		anchor:SetPoint("RIGHT", plate, "LEFT", 0, 0)
	end
end
ns.QuestMarkMoved = Place

-- Called by the container for every button it creates, before it locks the
-- button down; the regions must be its descendants. Blizzard's own plate
-- aura icon (NameplateAuraItemTemplate, Blizzard_NamePlateAuras.xml, build
-- 1.60.1.71346): rounded icon mask and the cooldown manager's frame. The
-- rest is the Debuff look (Debuffs.lua) on the plate's debuffs: time left
-- centred along the bottom in its font, stacks centred on the top edge, no
-- swipe.
--
-- Blizzard hides the countdown on auras longer than a minute. The duration
-- is secret here, so the cooldown's own numbers are off and the game writes
-- the countdown into a text of ours instead, coloured through a curve on the
-- aura's total duration: see-through above 60 s, white up to it (BuffDrop
-- does the same on the time left). Should the game refuse the curve or the
-- formatter, the cooldown's numbers come back: shown always beats never.
local LONG_AURA = 60 -- seconds; NamePlateAuraItemMixin:SetAura

local function LongAuraCurve()
	local curve = C_CurveUtil.CreateColorCurve()
	curve:SetType(Enum.LuaCurveType.Step)
	curve:AddPoint(0, CreateColor(1, 1, 1, 1))
	curve:AddPoint(LONG_AURA + 0.001, CreateColor(1, 1, 1, 0))
	return curve
end

-- Whole seconds, rounded up as the cooldown's countdown counts: "45".
local function SecondsFormatter()
	local f = C_StringUtil.CreateNumericRuleFormatter()
	f:SetBreakpoints({
		{ threshold = 0, step = 1, rounding = Enum.NumericRuleFormatRounding.Up, format = "%d" },
	})
	return f
end

-- `above` is a frame over the cooldown. Font and place are the Debuff look's
-- (its named font, created in Debuffs.lua, which loads first): spanning the
-- icon's width, nudged 2 px right, 1 px up from the bottom.
local function CountdownText(button, above)
	local text = above:CreateFontString(nil, "OVERLAY")
	text:SetFontObject("ForeverPlatesDebuffTime")
	text:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -2, 1)
	text:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 6, 1)
	text:SetJustifyH("CENTER")
	text:SetWordWrap(false)
	button:SetDurationText(text, {
		textFormatter = SecondsFormatter(),
		textColor = { curve = LongAuraCurve(), property = Enum.DurationTextBindingProperty.TotalDuration },
	})
end

local function InitButton(button)
	button:SetSize(ICON, ICON)
	button:EnableMouse(false) -- clicks go through to the plate

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	local mask = button:CreateMaskTexture(nil, "ARTWORK")
	mask:SetAtlas("UI-HUD-CoolDownManager-Mask")
	mask:SetAllPoints()
	icon:AddMaskTexture(mask)
	button:SetIcon(icon)

	local overlay = button:CreateTexture(nil, "OVERLAY")
	overlay:SetAtlas("UI-HUD-CoolDownManager-IconOverlay")
	overlay:SetPoint("TOPLEFT", -6, 5)
	overlay:SetPoint("BOTTOMRIGHT", 6, -5)

	local cooldown = CreateFrame("Cooldown", nil, button)
	cooldown:SetAllPoints()
	-- No swipe, and so no edge either (as the Debuff look has it): the
	-- cooldown only drives the timing; the countdown is the text below.
	cooldown:SetDrawSwipe(false)
	cooldown:SetDrawEdge(false)
	cooldown:SetUseAuraDisplayTime(true)
	button:SetDurationCooldown(cooldown)

	local countFrame = CreateFrame("Frame", nil, button)
	countFrame:SetAllPoints()
	countFrame:SetFrameLevel(cooldown:GetFrameLevel() + 1)
	-- Stacks as the Debuff look has them: centred on the top edge.
	local count = countFrame:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	count:SetPoint("LEFT", button, "TOPLEFT", -2, 0)
	count:SetPoint("RIGHT", button, "TOPRIGHT", 6, 0)
	count:SetJustifyH("CENTER")
	count:SetWordWrap(false)
	button:SetApplicationCount(count)

	local ok, err = pcall(CountdownText, button, countFrame)
	cooldown:SetHideCountdownNumbers(ok)
	if not ok and not feature.textWarned then
		feature.textWarned = true
		ns.Print(("Purgeable buffs: countdown shown on long buffs too (%s)"):format(tostring(err)))
	end

	-- On whole pixels, as Debuffs.lua does for the debuff icons, so the frame
	-- stays on the icon. Last: it covers the regions made above.
	local snapped, snapErr = pcall(PixelUtil.SetRoundLayoutToNearestPixelRecursively, button, true)
	if not snapped and not feature.snapWarned then
		feature.snapWarned = true
		ns.Print(("Purgeable buffs: icons not rounded to pixels (%s)"):format(tostring(snapErr)))
	end
end

-- Blizzard's icon size: 25 px times the aura scale option times the plate
-- size's aura scale (NamePlateAurasMixin:UpdateAuraScale, read from the
-- same CVars and constants, never from a plate). Applied to our own anchor
-- frame, so the whole row scales.
local function AuraScale()
	local option = tonumber(GetCVar(NamePlateConstants.AURA_SCALE_CVAR)) or 1
	local scales = NamePlateConstants.NAME_PLATE_SCALES
	local size = tonumber(GetCVar(NamePlateConstants.SIZE_CVAR))
	local data = size and scales[size] or scales[Enum.NamePlateSize.Medium]
	return option * (data and data.aura or 1)
end

local function ApplyScale()
	local ok, scale = pcall(AuraScale)
	if not ok or type(scale) ~= "number" or scale <= 0 then
		scale = 1
	end
	for _, row in pairs(rows) do
		row.anchor:SetScale(scale)
	end
	return scale
end

local function CreateRow(plate, unit)
	local anchor = CreateFrame("Frame", nil, plate)
	anchor:SetSize(ICON, ICON)
	anchor:SetFrameLevel(plate:GetFrameLevel() + 10)
	local ok, scale = pcall(AuraScale)
	anchor:SetScale(ok and type(scale) == "number" and scale > 0 and scale or 1)
	local container = CreateFrame("AuraContainer", nil, anchor, "CustomAuraContainerTemplate")
	container:SetPoint("RIGHT", anchor, "RIGHT", 0, 0)
	local icons = MAX_BUFFS + MAX_IMPORTANT
	container:SetFlowLayoutMaximumLineSize(icons * ICON + (icons - 1) * SPACING) -- one line
	container:SetUnit(unit)
	local layout = {
		elementSpacing = SPACING,
		lineSpacing = SPACING,
		groupSpacing = SPACING,
		groupLineSpacing = SPACING,
		elementWidth = ICON,
		elementHeight = ICON,
	}
	container:AddAuraGroup("Magic", "HELPFUL", {
		maxFrameCount = MAX_BUFFS,
		initializeFrame = InitButton,
		candidateFilters = { includeDispelTypes = { Magic = true } },
		layout = layout,
	})
	-- On its own: should the game refuse this filter, the Magic row stays.
	local ok, err = pcall(container.AddAuraGroup, container, "Important", "HELPFUL|IMPORTANT", {
		maxFrameCount = MAX_IMPORTANT,
		initializeFrame = InitButton,
		candidateFilters = { excludeDispelTypes = { Magic = true } },
		layout = layout,
	})
	if not ok and not feature.importantWarned then
		feature.importantWarned = true
		ns.Print(("Purgeable buffs: important buffs left out (%s)"):format(tostring(err)))
	end
	return { anchor = anchor, container = container }
end

local function Report(err)
	if not feature.warned then
		feature.warned = true
		ns.Print(("Purgeable buffs: %s"):format(tostring(err)))
	end
end

local function Attach(plate, unit)
	local unitFrame = plate and plate.UnitFrame
	if not unitFrame or unitFrame:IsForbidden() then
		return
	end
	local row = rows[plate]
	if not IsEnemy(unit) then
		if row then
			row.anchor:Hide()
		end
		SetBlizzardHidden(plate, false)
		return
	end
	if not row then
		local ok, made = pcall(CreateRow, plate, unit)
		if not ok then
			Report(made)
			return
		end
		row = made
		rows[plate] = row
	end
	-- Plates are reused: the same token can be another enemy by now, and the
	-- container only refreshes by itself when the token changes.
	row.container:SetUnit(unit)
	row.container:UpdateAllAuras()
	row.anchor:Show()
	Place(plate)
	SetBlizzardHidden(plate, true)
end

feature = ns.Feature({
	key = "purge",
	title = "Purgeable buffs",
	tooltip = "Every Magic buff on an enemy shows left of its health bar (what Purge or Dispel Magic can take off), followed by the other buffs Blizzard's own list would show; that list is hidden.",
	defaults = { enabled = true },
	events = { "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "CVAR_UPDATE" },
})

-- Plates already in view when it is switched on.
function feature.Start()
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		local unit = plate.UnitFrame and plate.UnitFrame.unit
		if type(unit) == "string" and not IsSecret(unit) and unit:find("^nameplate") then
			plateOfUnit[unit] = plate
			Attach(plate, unit)
		end
	end
end

function feature.Stop()
	wipe(plateOfUnit)
	for _, row in pairs(rows) do
		row.anchor:Hide()
	end
	for plate in pairs(hidden) do
		SetBlizzardHidden(plate, false)
	end
end

function feature.OnEvent(event, unit)
	if event == "CVAR_UPDATE" then
		if unit == NamePlateConstants.AURA_SCALE_CVAR or unit == NamePlateConstants.SIZE_CVAR then
			ApplyScale()
		end
		return
	end
	if type(unit) ~= "string" or IsSecret(unit) then
		return
	end
	if event == "NAME_PLATE_UNIT_ADDED" then
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		plateOfUnit[unit] = plate
		if plate then
			Attach(plate, unit)
		end
	else
		local plate = plateOfUnit[unit]
		plateOfUnit[unit] = nil
		local row = plate and rows[plate]
		if row then
			row.anchor:Hide() -- the container stops listening while hidden
		end
	end
end
