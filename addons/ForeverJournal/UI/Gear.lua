-- ForeverJournal, the Gear tab: what was ForeverUpgrades' /upgrades
-- window, laid out by slot instead of as one long list.
--
--   the toolbar     the spec scored with (Automatic follows your group),
--                   Weights (the pane beside the Journal: role, set,
--                   weights, New / Rename / Delete / Defaults), the level
--                   to list for (empty: yours), the auction house list and
--                   its cap, and whether to list gear of no known source
--   the slots       in two columns and the weapons along the bottom, as
--                   the character window has them: what you wear, the best
--                   upgrade and its points (per gold in the auction house
--                   list). A slot with nothing to gain is dimmed.
--   a slot, clicked the panel on the right lists all of its upgrades, best
--                   first, with where each comes from. In the auction house
--                   list + and - plan a piece to buy: it goes on Gold's
--                   plan and its shopping list.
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

local TILE_W, TILE_H = 226, 46
local TOOLBAR = 32
local SIDE = 470 -- the slot panel's left edge
local WAYS_IN_TIP = 8

-- Weights pane, as ForeverUpgrades had it.
local PANE = 370
local SLIDER = 150
local ROLE_MENU = 140
local ROLE_BUTTON = 76
local ROLE_LINE = 30
local SET_LINE = 28
local WEIGHTS_TOP = 58 + SET_LINE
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

-- The tooltip of an upgrade: the game's, then how much and where from.
local function EntryTooltip(owner, entry)
	local E = ns.Gear
	local tooltip = ns.ItemTooltip.Begin(owner, entry.id, entry.link)
	tooltip:AddLine(" ")
	tooltip:AddLine(entry.empty and "Fills an empty slot" or ("Upgrade +%.1f"):format(entry.gain), 0.25, 0.75, 0.25)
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
	local line = CreateFrame("Frame", nil, pane)
	line:SetHeight(WEIGHT_ROW)
	line:SetPoint("TOPLEFT", 14, -WEIGHTS_TOP - (index - 1) * WEIGHT_ROW)
	line:SetPoint("RIGHT", -12, 0)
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

local function PaneButton(pane, text, right, onClick, tip)
	local button = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
	button:SetSize(ROLE_BUTTON, 22)
	button:SetPoint("BOTTOMRIGHT", -12 - right * (ROLE_BUTTON + 4), 12)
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

local function PaneHeight()
	return WEIGHTS_TOP + #UpgradeArrow.Weights() * WEIGHT_ROW + 42
end

-- Beside the Journal, as tall as its weights ask (more than the window).
local function MakePane(window)
	local pane = CreateFrame("Frame", nil, window, "DefaultPanelTemplate")
	pane:SetSize(PANE, PaneHeight())
	pane:SetPoint("TOPLEFT", window, "TOPRIGHT", -2, 0)
	pane:EnableMouse(true)
	pane:Hide()
	pane.lines = {}

	local close = CreateFrame("Button", nil, pane, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 1, 1)
	close:SetScript("OnClick", function() pane:Hide() end)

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
	pane.TitleContainer.TitleText:SetText((entry and entry.name or "?") .. " weights")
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
	local window = pane:GetParent()
	local selected = ns.db.window.gearSlot or "Head"
	local lists = {} -- group -> its upgrades, best first

	local status = pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	status:SetPoint("BOTTOMLEFT", 6, 4)
	status:SetPoint("RIGHT", pane, "LEFT", SIDE - 12, 0)
	status:SetJustifyH("LEFT")
	status:SetWordWrap(false)

	local needs = pane:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	needs:SetPoint("CENTER")
	needs:Hide()
	pane.needs = needs

	-- The toolbar --------------------------------------------------------------

	local bar = CreateFrame("Frame", nil, pane)
	bar:SetPoint("TOPLEFT")
	bar:SetPoint("TOPRIGHT")
	bar:SetHeight(TOOLBAR)

	local spec = CreateFrame("DropdownButton", nil, bar, "WowStyle1DropdownTemplate")
	spec:SetWidth(190)
	spec:SetPoint("TOPLEFT", 4, -2)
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
	local weights
	weightsButton:SetScript("OnClick", function()
		weights = weights or MakePane(window)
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

	local auction = CreateFrame("CheckButton", nil, bar, "UICheckButtonTemplate")
	auction:SetSize(24, 24)
	auction:SetPoint("LEFT", level, "RIGHT", 16, 0)
	local caption = auction.Text or auction.text
	if caption then
		caption:SetText("Auction house, at most")
		caption:SetFontObject("GameFontHighlightSmall")
	end
	auction:SetScript("OnClick", function(self)
		E.ShowAuction(self:GetChecked())
	end)
	local cap = CreateFrame("EditBox", nil, bar, "InputBoxTemplate")
	cap:SetSize(44, 20)
	cap:SetPoint("LEFT", auction, "RIGHT", 140, 0)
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
	local gold = bar:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	gold:SetPoint("LEFT", cap, "RIGHT", 4, 0)
	gold:SetText("g")

	local unknown = CreateFrame("CheckButton", nil, bar, "UICheckButtonTemplate")
	unknown:SetSize(24, 24)
	unknown:SetPoint("LEFT", gold, "RIGHT", 16, 0)
	caption = unknown.Text or unknown.text
	if caption then
		caption:SetText("No known source too")
		caption:SetFontObject("GameFontHighlightSmall")
	end
	unknown:SetScript("OnClick", function(self)
		E.ShowUnknown(self:GetChecked())
	end)

	-- The slots ------------------------------------------------------------------

	local tiles = {}
	local function Tile(group, x, y)
		local tile = CreateFrame("Button", nil, pane)
		tile:SetSize(TILE_W, TILE_H)
		tile:SetPoint("TOPLEFT", x, -(TOOLBAR + 6) - y)
		tile:RegisterForClicks("LeftButtonUp")
		tile:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		tile.group = group
		tile.lit = tile:CreateTexture(nil, "BACKGROUND")
		tile.lit:SetAllPoints()
		tile.lit:SetColorTexture(1, 0.82, 0, 0.12)
		tile.label = tile:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		tile.label:SetPoint("TOPLEFT", 4, -3)
		tile.label:SetText(LABEL[group] or group)
		tile.worn = {}
		for i, slot in ipairs(SLOTS[group]) do
			local icon = tile:CreateTexture(nil, "ARTWORK")
			icon:SetSize(24, 24)
			icon:SetPoint("BOTTOMLEFT", 4 + (i - 1) * 26, 3)
			icon.slot = slot
			tile.worn[i] = icon
		end
		tile.arrow = tile:CreateFontString(nil, "ARTWORK", "GameFontDisable")
		tile.arrow:SetPoint("BOTTOMLEFT", 60, 8)
		tile.arrow:SetText(">")
		tile.best = tile:CreateTexture(nil, "ARTWORK")
		tile.best:SetSize(24, 24)
		tile.best:SetPoint("BOTTOMLEFT", 74, 3)
		tile.gain = tile:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		tile.gain:SetPoint("BOTTOMRIGHT", -6, 8)
		tile.gain:SetJustifyH("RIGHT")
		tile.name = tile:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		tile.name:SetPoint("LEFT", tile.best, "RIGHT", 6, 0)
		tile.name:SetPoint("RIGHT", tile.gain, "LEFT", -6, 0)
		tile.name:SetJustifyH("LEFT")
		tile.name:SetWordWrap(false)
		tile:SetScript("OnClick", function()
			selected = group
			ns.db.window.gearSlot = group
			Draw()
		end)
		tile:SetScript("OnEnter", function(self)
			local best = lists[group] and lists[group][1]
			if best then
				EntryTooltip(self, best)
			else
				local link = GetInventoryItemLink("player", SLOTS[group][1])
				if link then
					GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
					GameTooltip:SetHyperlink(link)
					GameTooltip:AddLine(" ")
					GameTooltip:AddLine("Nothing you could get now beats it.", 0.6, 0.6, 0.6)
					GameTooltip:Show()
				end
			end
		end)
		tile:SetScript("OnLeave", function() GameTooltip:Hide() end)
		tiles[group] = tile
		return tile
	end
	for i, group in ipairs(LEFT) do
		Tile(group, 4, (i - 1) * TILE_H)
	end
	for i, group in ipairs(RIGHT) do
		Tile(group, 8 + TILE_W, (i - 1) * TILE_H)
	end
	-- The weapons under the columns, as wide as the other slots: main and
	-- off hand side by side, ranged under the main hand.
	for i, group in ipairs(BOTTOM) do
		Tile(group, i == 2 and (8 + TILE_W) or 4, (#LEFT + (i == 3 and 1 or 0)) * TILE_H + 12)
	end

	-- The slot panel --------------------------------------------------------------

	local title = pane:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOPLEFT", SIDE, -(TOOLBAR + 6))

	-- Two lists, one shown: the usual one (points, where from), and the
	-- auction house list (points, per gold, price, and + / - to plan).
	local name = { key = "name", label = "Item", value = function(e) return e.name end }
	local function Column(base, width)
		local column = {}
		for k, v in pairs(base) do column[k] = v end
		column.width = width
		return column
	end
	local points = { key = "gain", label = "Points", justify = "RIGHT", down = true, value = function(e) return e.empty and math.huge or e.gain end, text = Gain }
	local function Spec(columns, plan)
		return {
			columns = columns,
			icon = function(e) return e.icon end,
			name = function(e) return Coloured(e) end,
			link = function(e) return e.link end,
			tooltip = EntryTooltip,
			same = function(a, b) return a.id == b.id end,
			plan = plan,
			empty = function()
				if E.phase ~= "done" then
					return ""
				end
				return db.auction and "Nothing on the auction house under the cap beats what you wear here."
					or "Nothing you could get now beats what you wear here."
			end,
		}
	end
	local usual = ns.Table(pane, Spec({
		Column(name, 200),
		Column(points, 70),
		{ key = "source", label = "From", width = 200, value = function(e) return #e.ways > 0 and E.Describe(e.ways[1]) or nil end,
			text = function(e) return #e.ways == 0 and (GREY .. "Source unknown|r") or E.Headline(e) end },
	}))
	local auctioned = ns.Table(pane, Spec({
		Column(name, 200),
		Column(points, 60),
		{ key = "per", label = "Per gold", width = 70, justify = "RIGHT", down = true,
			value = function(e) return e.perGold end, text = function(e) return e.perGold and ("%.2f"):format(e.perGold) end },
		{ key = "price", label = "Price", width = 80, justify = "RIGHT", value = function(e) return e.price end,
			text = function(e) return e.price and ns.Money.Short(e.price) end },
	}, {
		count = function(e) return G.GearPlanned(e.id) end,
		add = function(e, d)
			G.PlanGear(e.id, d)
			Draw()
		end,
		can = function(e) return e.price ~= nil end,
	}))
	for _, t in ipairs({ usual, auctioned }) do
		t.frame:SetPoint("TOPLEFT", SIDE - 6, -(TOOLBAR + 24))
		t.frame:SetPoint("BOTTOMRIGHT", 0, 20)
	end
	local list = usual
	-- The list for the mode: the auction house one when it is ticked and
	-- Auctionator is there.
	local function Pick()
		local want = (db.auction and E.HasPrices()) and auctioned or usual
		if want ~= list then
			list.frame:Hide()
			list = want
		end
		return list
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

	-- The slot's upgrades, through the header search box.
	local function Shown()
		local text = (pane.searchText or ""):lower()
		if text == "" then
			return lists[selected]
		end
		local rows = {}
		for _, entry in ipairs(lists[selected] or {}) do
			if entry.name:lower():find(text, 1, true) then
				rows[#rows + 1] = entry
			end
		end
		return rows
	end

	local specDrawn
	function Draw()
		local missing = E.Needs()
		needs:SetShown(missing ~= nil)
		bar:SetShown(missing == nil)
		Pick()
		usual.frame:SetShown(missing == nil and list == usual)
		auctioned.frame:SetShown(missing == nil and list == auctioned)
		title:SetShown(missing == nil)
		for _, tile in pairs(tiles) do
			tile:SetShown(missing == nil)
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

		-- The toolbar.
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
		unknown:SetChecked(db.unknown and true or false)
		if not level:HasFocus() then
			ShowLevel()
		end
		if not cap:HasFocus() then
			ShowCap()
		end
		if weights then
			DrawWeights(weights)
			if weights:IsShown() then
				weightsButton:LockHighlight()
			else
				weightsButton:UnlockHighlight()
			end
		end

		-- The slots.
		for group, tile in pairs(tiles) do
			for _, icon in ipairs(tile.worn) do
				icon:SetTexture(GetInventoryItemTexture("player", icon.slot))
			end
			local best = lists[group][1]
			tile.best:SetTexture(best and best.icon or nil)
			tile.arrow:SetShown(best ~= nil)
			if best then
				tile.name:SetText(Coloured(best))
				tile.gain:SetText(best.perGold and ("%s%.2f/g|r"):format(GREEN, best.perGold) or Gain(best))
				tile:SetAlpha(1)
			else
				tile.name:SetText("")
				tile.gain:SetText(GREY .. "-|r")
				tile:SetAlpha(0.55)
			end
			tile.lit:SetShown(group == selected)
		end

		-- The slot's upgrades.
		local count = #lists[selected]
		title:SetText(("%s  |cffffffff%s|r"):format(LABEL[selected] or selected, count > 0 and Count(count, "upgrade") or ""))
		list:SetRows(Shown())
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

	-- The header search box: the slot's upgrades by name.
	function pane.Search()
		list:SetRows(Shown())
	end
end

ns.Tab("gear", Make)
