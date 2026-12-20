-- ForeverJournal, the Gear tab: what was ForeverUpgrades' /upgrades
-- window, laid out by slot instead of as one long list.
--
--   the band        the spec scored with (Automatic follows your group),
--                   Weights (shown in the side pane: role, set, weights;
--                   New / Rename / Delete / Defaults in the strip under
--                   them), the level to list for (empty: yours)
--   the list        as the reputation list: a header for each slot, in the
--                   character window's order, with what you wear, the best
--                   upgrade and its points (per gold in the auction house
--                   list); a slot with nothing to gain is dimmed. Clicked,
--                   a slot opens to all its upgrades, best first until a
--                   column name is clicked. Over it: Sources (which ways
--                   to get gear count, and gear of no known source),
--                   Weapons (the spec's weapon style), the auction house
--                   list and its cap. In the auction house list + and - plan a piece
--                   to buy: it goes on Gold's plan and its shopping list.
--   an upgrade,     the side pane shows it: points, price, every way to get
--     clicked       it; Plan one / Unplan in the auction house list.
--   the search box  upgrades by name, in every slot
--
-- The work is Gear/Finder.lua's; scoring and the specs are ForeverUpgrades'
-- (UpgradeArrow), shared with its bag arrows.

local _, ns = ...

local GREEN = "|cff40c040"
local GREY = "|cff808080"

-- Group -> the worn slots it shows. The columns and the bottom row.
local SLOTS = {
	Head = { 1 }, Neck = { 2 }, Shoulder = { 3 }, Back = { 15 }, Chest = { 5 }, Wrist = { 9 },
	Hands = { 10 }, Waist = { 6 }, Legs = { 7 }, Feet = { 8 }, Finger = { 11, 12 }, Trinket = { 13, 14 },
	Weapon = { 16 }, ["Off hand"] = { 17 }, Ranged = { 18 },
}
local LEFT = { "Head", "Neck", "Shoulder", "Back", "Chest", "Wrist" }
local RIGHT = { "Hands", "Waist", "Legs", "Feet", "Finger", "Trinket" }
local BOTTOM = { "Weapon", "Off hand", "Ranged" }
local LABEL = { Weapon = "Main hand" }

-- The slots, in the character window's order.
local ORDER = {}
for _, part in ipairs({ LEFT, RIGHT, BOTTOM }) do
	for _, group in ipairs(part) do
		ORDER[#ORDER + 1] = group
	end
end

local DETAIL_WIDTH = 300 -- the side pane: the chosen upgrade, or the weights
local FILTERS_H, COLUMNS_H = 28, 18 -- over the list: the filters, the column names
local HEADER_H, HEADER_GAP, ITEM_H = 26, 3, 20 -- a slot's header, the room over it, an upgrade's row
local ITEM_INDENT, ICON = 24, 16 -- an upgrade's icon, in from the header's edge
local BAR = 14 -- the scroll bar's room
local PLAN_ROOM = 42 -- + and - in the auction house list
local WAYS_IN_TIP = 8

-- The weights, as ForeverUpgrades had them.
local PANE = 370
local SLIDER = 150
local ROLE_MENU = 140
local ROLE_BUTTON = 76
local ROLE_LINE = 74 -- under the side pane's title
local SET_LINE = 28
local WEIGHTS_TOP = ROLE_LINE + SET_LINE + 28
local WEIGHT_ROW = 20

local function Gain(entry)
	if entry.empty then
		return GREEN .. "empty slot|r"
	end
	return (GREEN .. "+%.1f|r"):format(entry.gain)
end

local function Coloured(entry)
	local colour = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[entry.quality]
	return colour and colour.hex and (colour.hex .. entry.name .. "|r") or entry.name
end

-- What the gain is worth, and with which item of the other hand when it is
-- weighed as a pair against a two-hander.
local function GainLine(entry)
	local text = entry.empty and "Fills an empty slot" or ("Upgrade +%.1f"):format(entry.gain)
	if entry.with then
		text = text .. " with " .. Coloured(entry.with)
	elseif entry.against then
		text = text .. ", alone against your two-hander"
	end
	return text
end

-- The tooltip of an upgrade: the game's, then how much and where from.
local function EntryTooltip(owner, entry)
	local E = ns.Gear
	local tooltip = ns.ItemTooltip.Begin(owner, entry.id, entry.link)
	tooltip:AddLine(" ")
	tooltip:AddLine(GainLine(entry), 0.25, 0.75, 0.25)
	if entry.perGold then
		tooltip:AddLine(("%.2f points per gold"):format(entry.perGold), 0.25, 0.75, 0.25)
	end
	if #entry.ways == 0 then
		tooltip:AddLine("Source unknown", 0.6, 0.6, 0.6)
	end
	for i, way in ipairs(entry.ways) do
		if i > WAYS_IN_TIP then
			tooltip:AddLine(("and %d more"):format(#entry.ways - WAYS_IN_TIP), 0.6, 0.6, 0.6)
			break
		end
		tooltip:AddLine(E.Describe(way), 1, 0.82, 0, true)
	end
	ns.ItemTooltip.Add(tooltip, entry.id, "buy", { craft = true, crates = true })
	tooltip:Show()
end

-- The weights pane ---------------------------------------------------------------

local Draw -- the tab's

local function Number(value)
	return ("%g"):format(value)
end

local function Refused(err)
	print("|cffffd100Journal|r: " .. tostring(err) .. ".")
end

local function WeightTooltip(self)
	local weight = self.weight
	if not weight then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(weight.name, 1, 1, 1)
	GameTooltip:AddLine(("Points for one %s on an item."):format(weight.stat), 1, 0.82, 0, true)
	GameTooltip:AddLine(weight.value ~= weight.default and ("Your class's own: " .. Number(weight.default))
		or "This is your class's own.", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- A value as the slider's steps have it: 0.3, not 0.30000001.
local function OnStep(value, step)
	return tonumber(("%.4f"):format(math.floor(value / step + 0.5) * step))
end

-- The slider was moved by hand: where it stands is the new weight.
local function WeightSlid(line, value)
	local weight = line.weight
	if line.muted or not weight then
		return
	end
	value = OnStep(value, weight.step)
	if value ~= weight.value then
		UpgradeArrow.SetWeight(weight.stat, value) -- comes back through UpgradeArrow.OnChange
		Draw()
	end
end

local function MakeWeightLine(pane, index, weight)
	local line = CreateFrame("Frame", nil, pane.lineHolder)
	line:SetHeight(WEIGHT_ROW)
	line:SetPoint("TOPLEFT", 0, -(index - 1) * WEIGHT_ROW)
	line:SetPoint("RIGHT", 0, 0)
	pane.lineHolder:SetHeight(index * WEIGHT_ROW)
	line:EnableMouse(true)
	line:SetScript("OnEnter", WeightTooltip)
	line:SetScript("OnLeave", function() GameTooltip:Hide() end)

	line.name = line:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	line.name:SetPoint("LEFT", 0, 0)
	line.name:SetPoint("RIGHT", -62 - SLIDER, 0)
	line.name:SetJustifyH("LEFT")
	line.name:SetWordWrap(false)

	line.number = line:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	line.number:SetPoint("RIGHT", -2, 0)
	line.number:SetWidth(44)
	line.number:SetJustifyH("RIGHT")

	local slider = CreateFrame("Frame", nil, line, "MinimalSliderWithSteppersTemplate")
	slider:SetSize(SLIDER, 19)
	slider:SetPoint("RIGHT", line.number, "LEFT", -10, 0)
	slider:Init(0, 0, weight.max, math.floor(weight.max / weight.step + 0.5))
	slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, WeightSlid, line)
	line.slider = slider
	line.muted = false -- true while the slider is moved from here, not by hand

	pane.lines[index] = line
	return line
end

-- The spec scored with, as UpgradeArrow.Specs lists it.
local function Current()
	local id = UpgradeArrow.Spec()
	for _, entry in ipairs(UpgradeArrow.Specs()) do
		if entry.id == id then
			return entry
		end
	end
end

-- What a menu shows, as one string: when it changes, the menu is made again.
local function Signature()
	local id, _, _, _, fixed = UpgradeArrow.Spec()
	local parts = { tostring(id), tostring(fixed), tostring((UpgradeArrow.SpecSet())) }
	for _, set in ipairs(UpgradeArrow.Sets()) do
		parts[#parts + 1] = set.id .. "=" .. set.name
	end
	for _, entry in ipairs(UpgradeArrow.Specs()) do
		parts[#parts + 1] = entry.id .. "=" .. entry.name .. "/" .. entry.role
	end
	return table.concat(parts, ";")
end

local function Typed(dialog)
	local box = dialog.GetEditBox and dialog:GetEditBox() or dialog.editBox
	return box and box:GetText() or ""
end

-- data: { id = (the spec renamed), name = (its name) }, or {} for a new
-- one. True keeps the popup open: the name was refused.
local function Named(dialog, data)
	local ok, err
	if data and data.id then
		ok, err = UpgradeArrow.RenameSpec(data.id, Typed(dialog))
	else
		ok, err = UpgradeArrow.NewSpec(Typed(dialog))
	end
	if not ok then
		Refused(err)
		return true
	end
	Draw()
end

-- Only our entries are added to StaticPopupDialogs: assigning the table
-- itself would mark it as ours, and block the game's popups that lead to a
-- protected action.
StaticPopupDialogs.FOREVERJOURNAL_SPEC_NAME = {
	text = "%s",
	button1 = OKAY or "Okay",
	button2 = CANCEL or "Cancel",
	hasEditBox = true,
	maxLetters = 24,
	OnShow = function(dialog, data)
		local box = dialog.GetEditBox and dialog:GetEditBox() or dialog.editBox
		if box then
			box:SetText(data and data.name or "")
			box:HighlightText()
		end
	end,
	OnAccept = Named,
	EditBoxOnEnterPressed = function(box, data)
		local dialog = box:GetParent()
		if not Named(dialog, data) then
			dialog:Hide()
		end
	end,
	EditBoxOnEscapePressed = function(box)
		box:GetParent():Hide()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

StaticPopupDialogs.FOREVERJOURNAL_SPEC_DELETE = {
	text = "Delete the spec %s? It is gone for all your characters of this class.",
	button1 = DELETE or "Delete",
	button2 = CANCEL or "Cancel",
	OnAccept = function(_, data)
		local ok, err = UpgradeArrow.DeleteSpec(data.id)
		if not ok then
			Refused(err)
		end
		Draw()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

-- A button of the weights, in the strip under them.
local function PaneButton(pane, text, right, onClick, tip)
	local button = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
	button:SetSize(ROLE_BUTTON, 22)
	ns.Style.InStrip(button, pane.owner, "RIGHT", 2 + right * (ROLE_BUTTON + 4))
	button:SetText(text)
	button:SetScript("OnClick", onClick)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(text, 1, 1, 1)
		GameTooltip:AddLine(tip(), 1, 0.82, 0, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	if button.SetMotionScriptsWhileDisabled then
		button:SetMotionScriptsWhileDisabled(true) -- a disabled button still shows why
	end
	return button
end

-- The weights: in the side pane, shown instead of the slot's list (the
-- Weights button); the weights scroll, the spec's buttons are in the
-- strip under them.
local function MakePane(owner)
	local pane = CreateFrame("Frame", nil, owner)
	pane:SetAllPoints(owner.split.right)
	pane:Hide()
	pane.owner = owner
	pane.lines = {}

	local side = ns.Style.SidePane(pane)
	pane.title = side.title
	side.subtitle:SetText("Weights")

	local scroll = CreateFrame("ScrollFrame", nil, pane, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 14, -WEIGHTS_TOP)
	scroll:SetPoint("BOTTOMRIGHT", -24, 8)
	pane.lineHolder = CreateFrame("Frame", nil, scroll)
	pane.lineHolder:SetSize(PANE, 1)
	scroll:SetScrollChild(pane.lineHolder)
	scroll:SetScript("OnSizeChanged", function(self, width)
		pane.lineHolder:SetWidth(width)
	end)

	local label = pane:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	label:SetPoint("TOPLEFT", 14, -ROLE_LINE - 5)
	label:SetText("Role")
	local menu = CreateFrame("DropdownButton", nil, pane, "WowStyle1DropdownTemplate")
	menu:SetWidth(ROLE_MENU)
	menu:SetPoint("LEFT", label, "RIGHT", 10, 0)
	menu:SetupMenu(function(_, root)
		local entry = Current()
		for _, role in ipairs(UpgradeArrow.Roles()) do
			root:CreateRadio(role.name, function() return entry and entry.role == role.key end, function()
				local ok, err = UpgradeArrow.SetSpecRole(entry.id, role.key)
				if not ok then
					Refused(err)
				end
				Draw()
			end)
		end
	end)
	pane.roleMenu = menu
	local hint = pane:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("LEFT", menu, "RIGHT", 10, 0)
	hint:SetPoint("RIGHT", -12, 0)
	hint:SetJustifyH("LEFT")
	hint:SetText("Shared by the class")

	local setLabel = pane:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	setLabel:SetPoint("TOPLEFT", 14, -ROLE_LINE - SET_LINE - 5)
	setLabel:SetText("Against")
	local setMenu = CreateFrame("DropdownButton", nil, pane, "WowStyle1DropdownTemplate")
	setMenu:SetWidth(ROLE_MENU)
	setMenu:SetPoint("LEFT", setLabel, "RIGHT", 10, 0)
	setMenu:SetupMenu(function(_, root)
		local entry = Current()
		local function Pick(setID)
			return function()
				local ok, err = UpgradeArrow.SetSpecSet(entry.id, setID)
				if not ok then
					Refused(err)
				end
				Draw()
			end
		end
		root:CreateRadio("What you wear", function() return UpgradeArrow.SpecSet(entry.id) == nil end, Pick(nil))
		for _, set in ipairs(UpgradeArrow.Sets()) do
			root:CreateRadio(set.name, function() return UpgradeArrow.SpecSet(entry.id) == set.id end, Pick(set.id))
		end
	end)
	pane.setMenu = setMenu
	local setHint = pane:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	setHint:SetPoint("LEFT", setMenu, "RIGHT", 10, 0)
	setHint:SetPoint("RIGHT", -12, 0)
	setHint:SetJustifyH("LEFT")
	setHint:SetText("Equipment set, this character")

	pane.defaults = PaneButton(pane, "Defaults", 0, function()
		UpgradeArrow.ResetWeights()
		Draw()
	end, function()
		local entry = Current()
		return ("The weights of %s again."):format(entry and entry.base or "the class's own spec")
	end)
	pane.delete = PaneButton(pane, "Delete", 1, function()
		local entry = Current()
		if entry then
			StaticPopup_Show("FOREVERJOURNAL_SPEC_DELETE", entry.name, nil, { id = entry.id })
		end
	end, function()
		local entry = Current()
		if entry and entry.only then
			return ("%s is the only %s spec, and cannot be deleted."):format(entry.name, entry.roleName:lower())
		end
		return "Deletes this spec, for all your characters of the class."
	end)
	pane.rename = PaneButton(pane, "Rename", 2, function()
		local entry = Current()
		if entry then
			StaticPopup_Show("FOREVERJOURNAL_SPEC_NAME", "A new name for " .. entry.name .. ":", nil, { id = entry.id, name = entry.name })
		end
	end, function() return "A new name for this spec." end)
	pane.new = PaneButton(pane, "New", 3, function()
		local entry = Current()
		StaticPopup_Show("FOREVERJOURNAL_SPEC_NAME", "A name for the new spec, a copy of " .. (entry and entry.name or "this one") .. ":", nil, {})
	end, function() return "A copy of this spec, with its role and weights, to score with from then on." end)
	return pane
end

local function DrawWeights(pane)
	if not (pane and pane:IsShown()) then
		return
	end
	local entry = Current()
	pane.title:SetText((entry and entry.name or "?") .. " weights")
	local signature = Signature()
	if pane.drawn ~= signature then
		pane.drawn = signature
		pane.roleMenu:GenerateMenu()
		pane.setMenu:GenerateMenu()
		-- A role's only spec stays where it is; so does any spec of a class
		-- with one role.
		pane.roleMenu:SetEnabled(entry ~= nil and not entry.only and #UpgradeArrow.Roles() > 1)
	end
	pane.delete:SetEnabled(entry ~= nil and not entry.only)
	for i, weight in ipairs(UpgradeArrow.Weights()) do
		local line = pane.lines[i] or MakeWeightLine(pane, i, weight)
		line.weight = weight
		local at = OnStep(math.max(0, math.min(weight.value, weight.max)), weight.step)
		if OnStep(line.slider.Slider:GetValue(), weight.step) ~= at then
			line.muted = true
			line.slider:SetValue(at)
			line.muted = false
		end
		line.name:SetText((weight.value == 0 and GREY or "|cffffffff") .. weight.name .. "|r")
		line.number:SetText(Number(weight.value))
		if weight.value ~= weight.default then
			line.number:SetTextColor(0.25, 0.75, 0.25) -- yours, not the class's own
		else
			line.number:SetTextColor(1, 1, 1)
		end
	end
end

-- The spec menu ----------------------------------------------------------------

local function SpecPicked(id)
	UpgradeArrow.SetSpec(id or nil) -- comes back through UpgradeArrow.OnChange
	Draw()
end

-- Automatic, then the specs under their role's name.
local function SpecMenu(_, root)
	local _, _, _, _, fixed = UpgradeArrow.Spec()
	local picked = fixed and UpgradeArrow.Spec()
	root:CreateRadio("Automatic", function() return not picked end, SpecPicked, false)
	local heading
	for _, entry in ipairs(UpgradeArrow.Specs()) do
		if entry.roleName ~= heading then
			heading = entry.roleName
			if root.CreateTitle then
				root:CreateTitle(heading)
			end
		end
		root:CreateRadio(entry.name, function() return picked == entry.id end, SpecPicked, entry.id)
	end
end

-- The tab -------------------------------------------------------------------------

local function Count(number, word)
	return ("%d %s%s"):format(number, word, number == 1 and "" or "s")
end

local function Make(pane)
	ns.gearPane = pane
	local E = ns.Gear
	local G = ns.Gold
	local db = E.db
	local win = ns.db.window
	-- Which slots are open, kept: the slot last looked at to begin with.
	win.gearOpen = win.gearOpen or { [win.gearSlot or "Head"] = true }
	local open = win.gearOpen
	local lists = {} -- group -> its upgrades, best first
	local chosen -- the upgrade the side pane shows (its item id)
	local weights

	-- The panes: the slots and their upgrades at the left, as the
	-- reputation list has its factions; the chosen upgrade (or the
	-- weights) in the side pane.
	pane.split:SetRight(DETAIL_WIDTH)
	local left, right = pane.split.left, pane.split.right

	local status = ns.Style.Status(pane)
	status:SetPoint("RIGHT", left, "BOTTOMRIGHT", -6, ns.Style.STRIP_Y)
	status:SetWordWrap(false)

	local needs = pane:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	needs:SetPoint("CENTER")
	needs:Hide()
	pane.needs = needs

	-- The toolbar --------------------------------------------------------------

	-- In the band: the spec, its weights, the level.
	local bar = CreateFrame("Frame", nil, pane)
	bar:SetPoint("BOTTOMLEFT", pane, "TOPLEFT", ns.Style.BAND_LEFT, ns.Style.BAND_Y)
	bar:SetPoint("RIGHT", pane, "TOPRIGHT", ns.Style.BAND_RIGHT, 0)
	bar:SetHeight(24)
	-- Over the slots: which list, the auction house's cap.
	local filters = CreateFrame("Frame", nil, pane)
	filters:SetPoint("TOPLEFT", left, "TOPLEFT", 2, -2)
	filters:SetPoint("RIGHT", left, "RIGHT", -2, 0)
	filters:SetHeight(24)

	local spec = CreateFrame("DropdownButton", nil, bar, "WowStyle1DropdownTemplate")
	spec:SetWidth(190)
	spec:SetPoint("LEFT", 0, 0)
	spec:SetupMenu(SpecMenu)
	spec:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("Score with", 1, 1, 1)
		GameTooltip:AddLine("A spec, until you pick another; or Automatic: your role in the group, else the role ticked in the group finder, "
			.. "else damage, each with the spec last picked for it.", 1, 0.82, 0, true)
		GameTooltip:AddLine("The upgrade arrows and tooltips change with it.", 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	spec:HookScript("OnLeave", function() GameTooltip:Hide() end)

	local auto = bar:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	auto:SetPoint("LEFT", spec, "RIGHT", 6, 0)

	local weightsButton = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	weightsButton:SetSize(ROLE_BUTTON, 22)
	weightsButton:SetPoint("LEFT", spec, "RIGHT", 90, 0)
	weightsButton:SetText("Weights")
	weightsButton:SetScript("OnClick", function()
		weights = weights or MakePane(pane)
		weights:SetShown(not weights:IsShown())
		Draw()
	end)

	local levelText = bar:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	levelText:SetPoint("LEFT", weightsButton, "RIGHT", 16, 0)
	levelText:SetText("Level")
	local level = CreateFrame("EditBox", nil, bar, "InputBoxTemplate")
	level:SetSize(28, 20)
	level:SetPoint("LEFT", levelText, "RIGHT", 8, 0)
	level:SetAutoFocus(false)
	level:SetMaxLetters(2)
	level:SetNumeric(true)
	level:SetJustifyH("RIGHT")
	local function ShowLevel()
		level:SetText(E.Level() and tostring(E.Level()) or "")
	end
	local function TakeLevel(self)
		E.SetLevel(self:GetText())
		ShowLevel()
		self:ClearFocus()
	end
	level:SetScript("OnEnterPressed", TakeLevel)
	level:SetScript("OnEditFocusLost", TakeLevel)
	level:SetScript("OnEscapePressed", function(self)
		ShowLevel()
		self:ClearFocus()
	end)
	level:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Level", 1, 1, 1)
		GameTooltip:AddLine("Upgrades as if you were this level, against what you wear now. Empty for your own.", 1, 0.82, 0, true)
		GameTooltip:Show()
	end)
	level:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- Sources: which ways to get an item count, and gear of no known source.
	local sources = CreateFrame("DropdownButton", nil, filters, "WowStyle1DropdownTemplate")
	sources:SetWidth(120)
	sources:SetPoint("LEFT", 2, 0)
	sources:SetupMenu(function(_, root)
		for _, source in ipairs(E.SOURCES) do
			local box = root:CreateCheckbox(source.name, function() return E.SourceShown(source.key) end, function()
				E.ShowSource(source.key, not E.SourceShown(source.key))
			end)
			if source.note and box.SetTooltip then
				box:SetTooltip(function(tooltip)
					GameTooltip_SetTitle(tooltip, source.name)
					GameTooltip_AddNormalLine(tooltip, source.note)
				end)
			end
		end
		root:CreateCheckbox("No known source", function() return db.unknown and true or false end, function()
			E.ShowUnknown(not db.unknown)
		end)
	end)
	local function SourcesText()
		local shown = 0
		for _, source in ipairs(E.SOURCES) do
			shown = shown + (E.SourceShown(source.key) and 1 or 0)
		end
		if shown == #E.SOURCES then
			return db.unknown and "Sources: all" or "Sources"
		end
		return ("Sources: %d of %d"):format(shown, #E.SOURCES)
	end

	-- Weapons: the weapon style of the spec scored with.
	local SHORT_STYLE = { any = "Any", shield = "Shield", twohand = "Two-hander", dual = "Dual wield" }
	local weapons = CreateFrame("DropdownButton", nil, filters, "WowStyle1DropdownTemplate")
	weapons:SetWidth(150)
	weapons:SetPoint("LEFT", sources, "RIGHT", 6, 0)
	weapons:SetupMenu(function(_, root)
		for _, style in ipairs(UpgradeArrow.Styles()) do
			root:CreateRadio(style.name, function() return (UpgradeArrow.Style()) == style.key end, function()
				UpgradeArrow.SetStyle((UpgradeArrow.Spec()), style.key) -- comes back through UpgradeArrow.OnChange
				Draw()
			end)
		end
	end)
	weapons:HookScript("OnEnter", function(self)
		local _, name = UpgradeArrow.Spec()
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("Weapon style", 1, 1, 1)
		GameTooltip:AddLine("What " .. name .. " wants in its hands. Weapons of another style are never an upgrade for it.", 1, 0.82, 0, true)
		GameTooltip:AddLine("Part of the spec, shared by the class; the upgrade arrows and tooltips follow it.", 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	weapons:HookScript("OnLeave", function() GameTooltip:Hide() end)

	local auction = ns.Style.Check(filters)
	auction:SetPoint("LEFT", weapons, "RIGHT", 10, 0)
	local caption = auction.Text or auction.text
	if caption then
		caption:SetText("Auction house, at most")
		caption:SetFontObject("GameFontHighlightSmall")
	end
	auction:SetScript("OnClick", function(self)
		E.ShowAuction(self:GetChecked())
	end)
	local cap = CreateFrame("EditBox", nil, filters, "InputBoxTemplate")
	cap:SetSize(44, 20)
	cap:SetPoint("LEFT", auction, "RIGHT", 136, 0)
	cap:SetAutoFocus(false)
	cap:SetMaxLetters(6)
	cap:SetJustifyH("RIGHT")
	local function ShowCap()
		cap:SetText(("%g"):format(E.AuctionCap()))
	end
	local function TakeCap(self)
		E.SetAuctionCap((self:GetText():gsub(",", ".")))
		ShowCap()
		self:ClearFocus()
	end
	cap:SetScript("OnEnterPressed", TakeCap)
	cap:SetScript("OnEditFocusLost", TakeCap)
	cap:SetScript("OnEscapePressed", function(self)
		ShowCap()
		self:ClearFocus()
	end)
	local gold = filters:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	gold:SetPoint("LEFT", cap, "RIGHT", 4, 0)
	gold:SetText("g")



	-- The list's columns -------------------------------------------------------------

	-- An upgrade's row: its icon and name, then these at the right. In the
	-- auction house list also + and - to plan a piece to buy.
	local NAME = { key = "name", label = "Item", value = function(e) return e.name:lower() end }
	local POINTS = { key = "gain", label = "Points", width = 55, down = true,
		value = function(e) return e.empty and math.huge or e.gain end, text = Gain }
	local COLUMNS = {
		usual = {
			POINTS,
			{ key = "source", label = "From", width = 230, justify = "LEFT",
				value = function(e) return #e.ways > 0 and E.Describe(e.ways[1]) or nil end,
				text = function(e) return #e.ways == 0 and (GREY .. "Source unknown|r") or E.Headline(e) end },
		},
		auction = {
			POINTS,
			{ key = "per", label = "Per gold", width = 65, down = true,
				value = function(e) return e.perGold end, text = function(e) return e.perGold and ("%.2f"):format(e.perGold) end },
			{ key = "price", label = "Price", width = 75,
				value = function(e) return e.price end, text = function(e) return e.price and ns.Money.Short(e.price) end },
		},
	}
	local PLAN = {
		count = function(e) return G.GearPlanned(e.id) end,
		add = function(e, d)
			G.PlanGear(e.id, d)
			Draw()
		end,
		can = function(e) return e.price ~= nil end,
	}
	-- The row menu's (Open page, Link in chat, plan) for each list.
	local MENU = {
		usual = { link = function(e) return e.link end },
		auction = { link = function(e) return e.link end, plan = PLAN },
	}
	local mode = "usual"

	local function Column(key)
		if key == "name" then
			return NAME
		end
		for _, column in ipairs(COLUMNS[mode]) do
			if column.key == key then
				return column
			end
		end
	end

	-- A slot's upgrades in the order the column names say: best first
	-- until one is clicked; no value last either way.
	local function Sorted(entries)
		local sort = win.gearSort
		local column = sort and Column(sort.key)
		if not column then
			return entries
		end
		local out = {}
		for i, e in ipairs(entries) do out[i] = e end
		table.sort(out, function(a, b)
			local x, y = column.value(a), column.value(b)
			if x == nil or y == nil then
				if x == y then
					return E.Better(a, b)
				end
				return y == nil
			end
			if x == y then
				return E.Better(a, b)
			end
			if sort.descending then
				return x > y
			end
			return x < y
		end)
		return out
	end

	-- The list --------------------------------------------------------------------

	local list = CreateFrame("Frame", nil, pane)
	list:SetPoint("TOPLEFT", left, "TOPLEFT", ns.Style.PAD, -(FILTERS_H + COLUMNS_H))
	list:SetPoint("BOTTOMRIGHT", left, "BOTTOMRIGHT", -ns.Style.PAD, ns.Style.PAD)
	list:EnableMouseWheel(true)
	ns.Style.Line(list, "TOP")
	ns.Style.Line(list, "BOTTOM")
	pane.list = list

	-- The column names, one set for each list, sorting every slot's
	-- upgrades.
	local heads = {}
	for key, columns in pairs(COLUMNS) do
		local holder = CreateFrame("Frame", nil, pane)
		holder:SetPoint("TOPLEFT", left, "TOPLEFT", ns.Style.PAD, -FILTERS_H)
		holder:SetPoint("RIGHT", left, "RIGHT", -ns.Style.PAD - BAR, 0)
		holder:SetHeight(COLUMNS_H)
		holder.headers = {}
		local function Head(column, width, justify)
			local header = ns.Style.Header(holder, width, COLUMNS_H, justify)
			header.key = column.key
			header.text:SetText(column.label)
			header:SetScript("OnClick", function()
				local sort = win.gearSort
				if sort and sort.key == column.key then
					sort.descending = not sort.descending
				else
					win.gearSort = { key = column.key, descending = column.down and true or false }
				end
				Draw()
			end)
			holder.headers[#holder.headers + 1] = header
			return header
		end
		Head(NAME, 200, "LEFT"):SetPoint("LEFT", ITEM_INDENT + ICON + 4 - 6, 0)
		local x = key == "auction" and PLAN_ROOM or 4
		for c = #columns, 1, -1 do
			local column = columns[c]
			Head(column, column.width, column.justify or "RIGHT"):SetPoint("RIGHT", -x, 0)
			x = x + column.width
		end
		heads[key] = holder
	end

	local flat = {} -- what the list shows, top to bottom: { group, open } or { group, entry, index }
	local offset = 0 -- rows scrolled past
	local Layout -- below

	local function Height(i, first)
		if flat[i].entry then
			return ITEM_H
		end
		return HEADER_H + (first and 0 or HEADER_GAP)
	end

	-- The most rows the list can be scrolled past: the last ones fill it.
	local function MaxOffset()
		local room, used = list:GetHeight() or 0, 0
		for i = #flat, 1, -1 do
			used = used + Height(i, false)
			if used > room then
				return i
			end
		end
		return 0
	end

	local scrollBar = ns.Style.ScrollBar(list, function(share)
		offset = math.floor(share * MaxOffset() + 0.5)
		Layout()
	end)
	scrollBar:SetPoint("TOPRIGHT", list, "TOPRIGHT", -2, -4)
	scrollBar:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -2, 4)
	list:SetScript("OnMouseWheel", function(_, delta)
		offset = math.max(0, math.min(MaxOffset(), offset - delta * 3))
		Layout()
	end)
	list:SetScript("OnSizeChanged", function() Layout() end)

	-- A slot's header: the reputation list's bar with the slot's name,
	-- what you wear, its best upgrade and its points (per gold in the
	-- auction house list); + or - at the right. Clicked, it opens or folds.
	local headerRows = {}
	local function SlotHeader(n)
		local header = headerRows[n]
		if header then
			return header
		end
		header = ns.Style.GroupHeader(list)
		header.label = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLeft")
		header.label:SetPoint("LEFT", 10, 0)
		header.label:SetWidth(80)
		header.worn = {}
		for i = 1, 2 do
			local icon = header:CreateTexture(nil, "ARTWORK")
			icon:SetSize(18, 18)
			icon:SetPoint("LEFT", 92 + (i - 1) * 20, 0)
			header.worn[i] = icon
		end
		header.arrow = header:CreateFontString(nil, "ARTWORK", "GameFontDisable")
		header.arrow:SetPoint("LEFT", 136, 0)
		header.arrow:SetText(">")
		header.best = header:CreateTexture(nil, "ARTWORK")
		header.best:SetSize(18, 18)
		header.best:SetPoint("LEFT", 150, 0)
		header.gain = header:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		header.gain:SetPoint("RIGHT", -30, 0)
		header.gain:SetJustifyH("RIGHT")
		header.name = header:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		header.name:SetPoint("LEFT", header.best, "RIGHT", 6, 0)
		header.name:SetPoint("RIGHT", header.gain, "LEFT", -8, 0)
		header.name:SetJustifyH("LEFT")
		header.name:SetWordWrap(false)
		header:SetScript("OnClick", function(self)
			open[self.group] = not open[self.group] or nil
			win.gearSlot = self.group
			Draw()
		end)
		header:SetScript("OnEnter", function(self)
			local best = lists[self.group] and lists[self.group][1]
			if best then
				EntryTooltip(self, best)
			else
				local link = GetInventoryItemLink("player", SLOTS[self.group][1])
				if link then
					GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
					GameTooltip:SetHyperlink(link)
					GameTooltip:AddLine(" ")
					GameTooltip:AddLine("Nothing you could get now beats it.", 0.6, 0.6, 0.6)
					GameTooltip:Show()
				end
			end
		end)
		header:SetScript("OnLeave", function() GameTooltip:Hide() end)
		headerRows[n] = header
		return header
	end

	local function FillHeader(header, group, isOpen)
		header.group = group
		header.label:SetText(LABEL[group] or group)
		for i, icon in ipairs(header.worn) do
			local slot = SLOTS[group][i]
			icon.slot = slot
			icon:SetTexture(slot and GetInventoryItemTexture("player", slot) or nil)
			icon:SetShown(slot ~= nil)
		end
		local best = lists[group] and lists[group][1]
		header.best:SetTexture(best and best.icon or nil)
		header.arrow:SetShown(best ~= nil)
		if best then
			header.name:SetText(Coloured(best))
			header.gain:SetText(best.perGold and ("%s%.2f/g|r"):format(GREEN, best.perGold) or Gain(best))
			header:SetAlpha(1)
		else
			header.name:SetText("")
			header.gain:SetText(GREY .. "-|r")
			header:SetAlpha(0.55)
		end
		ns.Style.SetOpen(header, isOpen)
	end

	-- An upgrade's row, one set for each list: the character window's
	-- banded rows, its icon and name indented under the slot.
	local itemRows = { usual = {}, auction = {} }
	local function ItemRow(key, n)
		local row = itemRows[key][n]
		if row then
			return row
		end
		row = CreateFrame("Button", nil, list)
		row:SetHeight(ITEM_H)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		ns.Style.Row(row)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(ICON, ICON)
		row.icon:SetPoint("LEFT", ITEM_INDENT, 0)
		row.cells = {}
		local name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		name:SetJustifyH("LEFT")
		name:SetWordWrap(false)
		row.cells[1] = name
		local columns = COLUMNS[key]
		local x = key == "auction" and PLAN_ROOM or 4
		for c = #columns, 1, -1 do
			local column = columns[c]
			local cell = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
			cell:SetPoint("RIGHT", -x - 3, 0)
			cell:SetWidth(column.width - 6)
			cell:SetJustifyH(column.justify or "RIGHT")
			cell:SetWordWrap(false)
			row.cells[c + 1] = cell
			x = x + column.width
		end
		name:SetPoint("RIGHT", -x - 4, 0)
		if key == "auction" then
			row.minus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.minus:SetSize(18, 16)
			row.minus:SetText("-")
			row.minus:SetPoint("RIGHT", -2, 0)
			row.minus:SetScript("OnClick", function() PLAN.add(row.data, -1) end)
			row.plus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.plus:SetSize(18, 16)
			row.plus:SetText("+")
			row.plus:SetPoint("RIGHT", row.minus, "LEFT", -1, 0)
			row.plus:SetScript("OnClick", function() PLAN.add(row.data, 1) end)
		end
		row:SetScript("OnEnter", function(self)
			if self.data then
				EntryTooltip(self, self.data)
			end
		end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnClick", function(self, mouse)
			if not self.data then
				return
			end
			if mouse == "RightButton" then
				ns.TableMenu(MENU[key], self)
			elseif IsShiftKeyDown and IsShiftKeyDown() then
				ns.TableLink(self.data.link)
			else
				chosen = self.data.id
				Draw()
			end
		end)
		itemRows[key][n] = row
		return row
	end

	local function FillItem(row, entry, index)
		row.data = entry
		row.icon:SetTexture(entry.icon)
		local name = Coloured(entry)
		local planned = mode == "auction" and PLAN.count(entry) or 0
		if planned > 0 then
			name = ("|cffffd100%dx|r %s"):format(planned, name)
		end
		if entry.with then
			name = name .. GREY .. " + |r" .. Coloured(entry.with)
		end
		row.cells[1]:SetText(name)
		for c, column in ipairs(COLUMNS[mode]) do
			local value = column.text and column.text(entry) or column.value(entry)
			row.cells[c + 1]:SetText(value ~= nil and tostring(value) or "")
		end
		row.selected:SetShown(entry.id == chosen)
		ns.Style.Stripe(row, index)
		if row.plus then
			row.plus:SetEnabled(PLAN.can(entry) and true or false)
			row.minus:SetEnabled(planned > 0)
		end
	end

	-- Lays the rows out from offset down, as many as fit.
	function Layout()
		local room = list:GetHeight() or 0
		offset = math.max(0, math.min(offset, MaxOffset()))
		local headers, items = 0, 0
		local y, i = 0, offset + 1
		while i <= #flat do
			local h = Height(i, i == offset + 1)
			if y + h > room then
				break
			end
			local f = flat[i]
			local row
			if f.entry then
				items = items + 1
				row = ItemRow(mode, items)
				FillItem(row, f.entry, f.index)
			else
				headers = headers + 1
				row = SlotHeader(headers)
				FillHeader(row, f.group, f.open)
			end
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(y + h - (f.entry and ITEM_H or HEADER_H)))
			row:SetPoint("RIGHT", list, "RIGHT", -BAR, 0)
			row:Show()
			y = y + h
			i = i + 1
		end
		for n = headers + 1, #headerRows do
			headerRows[n]:Hide()
		end
		for key, rows in pairs(itemRows) do
			for n = (key == mode and items or 0) + 1, #rows do
				rows[n]:Hide()
				rows[n].data = nil
			end
		end
		scrollBar.Set(offset, #flat - MaxOffset(), #flat)
	end

	-- What the list shows: every slot, an open one with its upgrades.
	-- With text in the search box only the slots with a match, open, and
	-- only the matching upgrades.
	local function Flatten()
		flat = {}
		local text = (pane.searchText or ""):lower()
		for _, group in ipairs(ORDER) do
			local shown = {}
			for _, entry in ipairs(lists[group] or {}) do
				if text == "" or entry.name:lower():find(text, 1, true) then
					shown[#shown + 1] = entry
				end
			end
			if text == "" or #shown > 0 then
				local isOpen = open[group] or text ~= ""
				flat[#flat + 1] = { group = group, open = isOpen and true or false }
				if isOpen then
					for index, entry in ipairs(Sorted(shown)) do
						flat[#flat + 1] = { group = group, entry = entry, index = index }
					end
				end
			end
		end
	end

	-- The side pane: the chosen upgrade ------------------------------------------------

	local details = CreateFrame("Frame", nil, pane)
	details:SetAllPoints(right)
	pane.details = details
	local side = ns.Style.SidePane(details)
	local slot = ns.Style.GearSlot(details, 48)
	slot:SetPoint("TOP", side.line, "BOTTOM", 0, -10)
	slot:SetPoint("LEFT", details, "LEFT", 14, 0)
	slot:EnableMouse(true)
	slot:SetScript("OnEnter", function(self)
		if self.entry then
			EntryTooltip(self, self.entry)
		end
	end)
	slot:SetScript("OnLeave", function() GameTooltip:Hide() end)
	local gainText = details:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	gainText:SetPoint("TOPLEFT", slot, "TOPRIGHT", 10, -8)
	gainText:SetPoint("RIGHT", details, "RIGHT", -12, 0)
	gainText:SetJustifyH("LEFT")
	local priceText = details:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	priceText:SetPoint("TOPLEFT", gainText, "BOTTOMLEFT", 0, -4)
	priceText:SetPoint("RIGHT", details, "RIGHT", -12, 0)
	priceText:SetJustifyH("LEFT")
	local waysBar = ns.Style.Category(details, "Where to get it")
	waysBar:SetPoint("TOP", slot, "BOTTOM", 0, -10)
	waysBar:SetPoint("LEFT", details, "LEFT", 4, 0)
	waysBar:SetPoint("RIGHT", details, "RIGHT", -4, 0)
	local scroll = CreateFrame("ScrollFrame", nil, details, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", waysBar, "BOTTOMLEFT", 10, -6)
	scroll:SetPoint("BOTTOMRIGHT", details, "BOTTOMRIGHT", -24, 8)
	local holder = CreateFrame("Frame", nil, scroll)
	holder:SetSize(DETAIL_WIDTH - 40, 1)
	scroll:SetScrollChild(holder)
	scroll:SetScript("OnSizeChanged", function(_, width) holder:SetWidth(width) end)
	local waysText = holder:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	waysText:SetPoint("TOPLEFT")
	waysText:SetPoint("RIGHT")
	waysText:SetJustifyH("LEFT")
	waysText:SetJustifyV("TOP")
	waysText:SetSpacing(3)
	details.ways = waysText
	local hint = details:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	hint:SetPoint("LEFT", 20, 30)
	hint:SetPoint("RIGHT", -20, 30)
	hint:SetJustifyH("CENTER")
	hint:SetText("Click an upgrade for where to get it.")
	details.hint = hint
	-- Plan the piece to buy, in the strip under the side pane.
	local unplan = CreateFrame("Button", nil, details, "UIPanelButtonTemplate")
	unplan:SetSize(90, 22)
	unplan:SetText("Unplan")
	ns.Style.InStrip(unplan, pane, "RIGHT", 2)
	unplan:SetScript("OnClick", function() PLAN.add(slot.entry, -1) end)
	local plan = CreateFrame("Button", nil, details, "UIPanelButtonTemplate")
	plan:SetSize(90, 22)
	plan:SetText("Plan one")
	plan:SetPoint("RIGHT", unplan, "LEFT", -6, 0)
	plan:SetScript("OnClick", function() PLAN.add(slot.entry, 1) end)
	details.plan, details.unplan = plan, unplan
	local parts = { side.title, side.subtitle, slot, gainText, priceText, waysBar, scroll }

	local function Find(id)
		for _, group in ipairs(ORDER) do
			for _, entry in ipairs(lists[group] or {}) do
				if entry.id == id then
					return entry, group
				end
			end
		end
	end

	local function ShowDetails()
		local entry, group
		if chosen then
			entry, group = Find(chosen)
		end
		for _, part in ipairs(parts) do
			part:SetShown(entry ~= nil)
		end
		hint:SetShown(entry == nil)
		slot.entry = entry
		local planning = entry ~= nil and mode == "auction" and entry.price ~= nil
		plan:SetShown(planning)
		unplan:SetShown(planning)
		if not entry then
			return
		end
		side.title:SetText(Coloured(entry))
		side.subtitle:SetText(LABEL[group] or group)
		slot.icon:SetTexture(entry.icon)
		gainText:SetText(GainLine(entry))
		local price = {}
		if entry.perGold then
			price[#price + 1] = ("%.2f points per gold"):format(entry.perGold)
		end
		if entry.price then
			price[#price + 1] = ns.Money.Short(entry.price) .. " on the auction house"
		end
		local planned = PLAN.count(entry)
		if planned > 0 then
			price[#price + 1] = ("%d planned"):format(planned)
		end
		priceText:SetText(table.concat(price, ", "))
		local lines = {}
		for _, way in ipairs(entry.ways) do
			lines[#lines + 1] = E.Describe(way)
		end
		waysText:SetText(#lines > 0 and table.concat(lines, "\n") or (GREY .. "Source unknown|r"))
		holder:SetHeight(math.max(1, waysText:GetStringHeight() or 1))
		if planning then
			plan:SetEnabled(PLAN.can(entry) and true or false)
			unplan:SetEnabled(planned > 0)
		end
	end

	-- Drawing -----------------------------------------------------------------------

	local function Status(upgrades, slots)
		local progress = E.progress
		if E.phase == "scan" then
			return ("Reading the item list: %d%%"):format(progress.of > 0 and progress.at / progress.of * 100 or 0)
		elseif E.phase == "load" then
			return ("Going through %d items: %d done"):format(progress.of, progress.at)
		elseif E.phase ~= "done" then
			return ""
		end
		local _, setName = UpgradeArrow.SpecSet()
		local against = setName and ("your set " .. setName) or "what you wear"
		local text
		if db.auction and not E.HasPrices() then
			text = "Needs Auctionator, for auction house prices."
		elseif db.auction then
			text = upgrades == 0 and ("Nothing on the auction house at %s or less beats %s."):format(ns.Money.Short(E.AuctionCap() * 10000), against)
				or ("%s in %s at %s or less on the auction house."):format(Count(upgrades, "upgrade"), Count(slots, "slot"), ns.Money.Short(E.AuctionCap() * 10000))
		else
			text = upgrades == 0 and ("Nothing you could get now beats %s."):format(against)
				or ("%s in %s."):format(Count(upgrades, "upgrade"), Count(slots, "slot"))
		end
		if E.Level() then
			text = ("At level %d: %s"):format(E.Level(), text)
		end
		if progress.silent > 0 then
			text = text .. (" %s did not answer."):format(Count(progress.silent, "item"))
		end
		return text
	end

	local specDrawn
	function Draw()
		local missing = E.Needs()
		local weighting = weights ~= nil and weights:IsShown()
		needs:SetShown(missing ~= nil)
		bar:SetShown(missing == nil)
		filters:SetShown(missing == nil)
		list:SetShown(missing == nil)
		details:SetShown(missing == nil and not weighting)
		mode = (db.auction and E.HasPrices()) and "auction" or "usual"
		for key, holder in pairs(heads) do
			holder:SetShown(missing == nil and key == mode)
		end
		if missing then
			needs:SetText(missing)
			status:SetText("")
			return
		end

		E.Collect()
		local upgrades, slots = 0, 0
		lists = {}
		for _, group in ipairs(E.GROUPS) do
			local entries = E.results[group] or {}
			table.sort(entries, E.Better)
			lists[group] = entries
			if #entries > 0 then
				upgrades, slots = upgrades + #entries, slots + 1
			end
		end

		-- The band.
		local _, name, _, roleName, fixed = UpgradeArrow.Spec()
		auto:SetText(fixed and "" or "automatic")
		local signature = Signature()
		if specDrawn ~= signature then
			specDrawn = signature
			spec:GenerateMenu()
		end
		if spec.OverrideText then
			spec:OverrideText(name == roleName and name or (name .. " (" .. roleName .. ")"))
		end
		auction:SetChecked(db.auction and true or false)
		-- The auction house list has its own source; the filter is for the usual list.
		sources:SetEnabled(not db.auction)
		if sources.OverrideText then
			sources:OverrideText(SourcesText())
			weapons:OverrideText("Weapons: " .. SHORT_STYLE[(UpgradeArrow.Style())])
		end
		if not level:HasFocus() then
			ShowLevel()
		end
		if not cap:HasFocus() then
			ShowCap()
		end
		if weights then
			DrawWeights(weights)
			if weighting then
				weightsButton:LockHighlight()
			else
				weightsButton:UnlockHighlight()
			end
		end

		-- The column names: the arrow on the one sorted by.
		local sort = win.gearSort
		for _, header in ipairs(heads[mode].headers) do
			ns.Style.SortArrow(header, sort and sort.key == header.key and (sort.descending and "down" or "up") or nil)
		end

		Flatten()
		Layout()
		ShowDetails()
		status:SetText(Status(upgrades, slots))
	end

	E.Changed = function()
		if pane:IsVisible() then
			Draw()
		end
	end
	E.Shown = function()
		return pane:IsVisible()
	end

	function pane.Opened()
		E.Run()
		Draw()
	end

	function pane.Refresh()
		Draw()
	end

	-- The header search box: upgrades by name, in every slot.
	function pane.Search()
		offset = 0
		Flatten()
		Layout()
	end
end

ns.Tab("gear", Make)
