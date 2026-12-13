-- ForeverJournal, the look: one set of pieces every tab is built from, all
-- of them Forever's own, as its character window (Reputation, Skills,
-- Currency) and profession windows draw them. Forever drew its own art for
-- these (the atlases ending -c60); nothing here picks a colour.
--
-- The window (UI/Journal.lua, PortraitFrameTemplate):
--
--   title bar   the portrait, "Journal", the close button
--   band        a row of its own under the title, across the whole
--               window, the same in every tab: the tab's sub-tabs
--               hanging on the panes' top edge, its controls
--               (Style.InBand), the arrow that folds the side pane away,
--               the search box at the right
--   panes       between band and strip, a line at each edge: a tab is one
--               pane (the character window's left art) or two
--               (Style.Split: the left art and the side pane's art, the
--               carved divider between)
--   content     the pane (the frame a tab builds in), between band and strip
--   strip       a row of its own under the panes, across the whole
--               window: the tab's status line (Style.Status) and its
--               buttons (Style.InStrip)
--   tabs        under the window, the game's bottom tabs
--
-- In a list: gold column names with the scroll bar's chevron for the sort,
-- plain rows with every other one banded as the character window's stats,
-- the reputation list's soft light on the row under the mouse and the
-- chosen one, the lines over and under the list, the game's thin scroll
-- bar. The side pane: a centred title and subtitle over a line, sections
-- under the character window's title bars (Style.Category).

local _, ns = ...
local Style = {}
ns.Style = Style

-- Where the band and the strip are, from the pane (the content).
Style.BAND_LEFT = 52 -- right of the portrait
Style.BAND_Y = 9 -- a band control's bottom over the content's top
Style.SEARCH_WIDTH = 200 -- the search box, at the band's right
Style.BAND_RIGHT = -(Style.SEARCH_WIDTH + 18) -- the band's right end, before the search box
Style.STRIP_Y = -17 -- the strip's middle under the content's bottom
Style.PAD = 3 -- inside a region's edge
Style.GAP = 16 -- between the two panes, the divider in its middle
Style.WIDTH = 1100 -- the window's
Style.CONTENT_WIDTH = Style.WIDTH - 24 -- the content's (UI/Journal.lua: 12 in from each side)

-- How far the pane art reaches past the content: up to the band's bottom,
-- down to the strip's top (band and strip are the window's own, over and
-- under the panes), out to the window's sides (UI/Journal.lua places the
-- content 12 in, 60 down, 30 up from the bottom).
local REACH_TOP, REACH_BOTTOM, REACH_SIDE = 4, -4, 10
-- The sub-tabs: all as wide, standing on the panes' top line.
local SUB_TAB_WIDTH = 96

-- The art, by name: Forever's -c60 drawing where it has one.
local LEFT_ART = "ui-character-info-general-bg"
local RIGHT_ART = "ui-character-info-stat-bg"
local DIVIDER = "common-framedivider"
local LINE = "ui-character-info-scrollline-long"
local SHORT_LINE = "ui-character-info-scrollline"
local BAND = "ui-character-info-line-bounce"
local TITLE_BAR = "ui-character-info-title"
local GROUP_BAR = "common-button-list-collapseexpand"
local GEAR_SLOT = "ui-character-info-gearslot"
local LIGHT_SIDE = "charactercreate-customize-dropdown-linemouseover-side"
local LIGHT_MIDDLE = "charactercreate-customize-dropdown-linemouseover-middle"
local CHECKBOX = "checkbox-minimal"
local CHECKMARK = "checkmark-minimal"
local SORT_UP = "minimal-scrollbar-small-arrow-top"
local SORT_DOWN = "minimal-scrollbar-small-arrow-bottom"
-- The reputation list's light: white, this strong.
local HOVER_ALPHA, SELECTED_ALPHA = 0.10, 0.20

-- Name is the atlas to draw: Forever's -c60 one when the game has it.
local function Name(name)
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name .. "-c60") then
		return name .. "-c60"
	end
	return name
end
Style.AtlasName = Name

local function Art(texture, name, useSize)
	texture:SetAtlas(Name(name), useSize)
end

-- Three textures in layer of frame: an atlas cut into its two ends (cap
-- wide each) and the middle stretched, so the ends keep their shape at any
-- width. Without the atlas's place in its file, the whole art stretched.
local function ThreeSlice(frame, layer, name, cap)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(Name(name))
	if not (info and info.file and info.width and info.width > 2 * cap) then
		local whole = frame:CreateTexture(nil, layer)
		Art(whole, name)
		whole:SetAllPoints()
		return { whole }
	end
	local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
	local cut = (r - l) * cap / info.width
	local parts = {}
	for i, coords in ipairs({ { l, l + cut }, { l + cut, r - cut }, { r - cut, r } }) do
		local part = frame:CreateTexture(nil, layer)
		part:SetTexture(info.file)
		part:SetTexCoord(coords[1], coords[2], t, b)
		parts[i] = part
	end
	parts[1]:SetPoint("TOPLEFT")
	parts[1]:SetPoint("BOTTOMLEFT")
	parts[1]:SetWidth(cap)
	parts[3]:SetPoint("TOPRIGHT")
	parts[3]:SetPoint("BOTTOMRIGHT")
	parts[3]:SetWidth(cap)
	parts[2]:SetPoint("TOPLEFT", parts[1], "TOPRIGHT")
	parts[2]:SetPoint("BOTTOMRIGHT", parts[3], "BOTTOMLEFT")
	return parts
end

-- The reputation list's light over a row: a rounded white bar, in layer
-- ("HIGHLIGHT" shows it only under the mouse), alpha strong. The parts in
-- a table, with Show, Hide, SetShown and IsShown.
local function Light(frame, layer, alpha)
	local left = frame:CreateTexture(nil, layer)
	Art(left, LIGHT_SIDE)
	left:SetWidth(6)
	left:SetPoint("TOPLEFT")
	left:SetPoint("BOTTOMLEFT")
	local right = frame:CreateTexture(nil, layer)
	Art(right, LIGHT_SIDE)
	right:SetTexCoord(1, 0, 0, 1)
	right:SetWidth(6)
	right:SetPoint("TOPRIGHT")
	right:SetPoint("BOTTOMRIGHT")
	local middle = frame:CreateTexture(nil, layer)
	Art(middle, LIGHT_MIDDLE)
	middle:SetPoint("TOPLEFT", left, "TOPRIGHT")
	middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
	local light = { left, middle, right }
	for _, part in ipairs(light) do
		part:SetAlpha(alpha)
	end
	function light:SetShown(on)
		for _, part in ipairs(self) do
			part:SetShown(on)
		end
	end
	function light:Show() self:SetShown(true) end
	function light:Hide() self:SetShown(false) end
	function light:IsShown() return self[2]:IsShown() end
	return light
end

-- Light gives frame the reputation list's light, as a row has it: "hover"
-- in the highlight layer (only under the mouse), or "selected", shown by
-- its owner (light:SetShown).
function Style.Light(frame, layer, kind)
	return Light(frame, layer, kind == "selected" and SELECTED_ALPHA or HOVER_ALPHA)
end

-- The panes ---------------------------------------------------------------------

-- Split draws a tab's panes on its content (pane): the left art alone, or
-- with rightWidth the side pane's art at the right, rightWidth wide, and
-- the divider between. Returns split: split.left and split.right are the
-- two regions of the content to build in; split:SetRight(width) folds the
-- side pane away (nil) or shows it again.
function Style.Split(pane, rightWidth)
	local split = { pane = pane }
	split.left = CreateFrame("Frame", nil, pane)
	split.leftArt = pane:CreateTexture(nil, "BACKGROUND", nil, -8)
	Art(split.leftArt, LEFT_ART)
	split.right = CreateFrame("Frame", nil, pane)
	split.right:SetPoint("TOPRIGHT")
	split.right:SetPoint("BOTTOMRIGHT")
	split.rightArt = pane:CreateTexture(nil, "BACKGROUND", nil, -8)
	Art(split.rightArt, RIGHT_ART)
	split.rightArt:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", REACH_SIDE, REACH_BOTTOM)
	-- The divider over the window's edge art, as the character window has it.
	split.divider = CreateFrame("Frame", nil, pane)
	split.divider:SetWidth(11)
	split.divider:SetFrameLevel(pane:GetFrameLevel() + 20)
	local line = split.divider:CreateTexture(nil, "OVERLAY")
	Art(line, DIVIDER)
	line:SetAllPoints()
	-- The lines between the band and the panes and between the panes and
	-- the strip, over the divider's ends.
	local function Edge(where, y)
		local edge = CreateFrame("Frame", nil, pane)
		edge:SetFrameLevel(pane:GetFrameLevel() + 22)
		edge:SetHeight(8)
		edge:SetPoint("LEFT", pane, where .. "LEFT", -REACH_SIDE, y)
		edge:SetPoint("RIGHT", pane, where .. "RIGHT", REACH_SIDE, y)
		local line = edge:CreateTexture(nil, "OVERLAY")
		Art(line, LINE)
		line:SetAllPoints()
		return line
	end
	split.edge = Edge("TOP", REACH_TOP)
	split.bottomEdge = Edge("BOTTOM", REACH_BOTTOM)

	function split:SetRight(width)
		self.width = width
		self.left:ClearAllPoints()
		self.left:SetPoint("TOPLEFT")
		self.leftArt:ClearAllPoints()
		self.leftArt:SetPoint("TOPLEFT", pane, "TOPLEFT", -REACH_SIDE, REACH_TOP)
		if width then
			local x = -(width + Style.GAP / 2)
			self.left:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -(width + Style.GAP), 0)
			self.right:SetWidth(width)
			self.divider:ClearAllPoints()
			self.divider:SetPoint("TOP", pane, "TOPRIGHT", x, REACH_TOP)
			self.divider:SetPoint("BOTTOM", pane, "BOTTOMRIGHT", x, REACH_BOTTOM)
			self.leftArt:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", x, REACH_BOTTOM)
			self.rightArt:ClearAllPoints()
			self.rightArt:SetPoint("TOPLEFT", pane, "TOPRIGHT", x, REACH_TOP)
			self.rightArt:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", REACH_SIDE, REACH_BOTTOM)
		else
			self.left:SetPoint("BOTTOMRIGHT")
			self.leftArt:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", REACH_SIDE, REACH_BOTTOM)
		end
		self.right:SetShown(width ~= nil)
		self.rightArt:SetShown(width ~= nil)
		self.divider:SetShown(width ~= nil)
		if self.fold then
			self.fold:Draw()
		end
	end
	split:SetRight(rightWidth)
	return split
end

-- Fold puts the character window's arrow in the left pane's top right
-- corner, as that window has it: over the right end of a list's column
-- names (a list there keeps Style.FOLD_ROOM clear). It folds the side pane
-- away and back.
-- Room over a left pane's list: its column names' line level with the
-- side pane's title line (seen in game: that line ~39 under the panes'
-- top; a list's names end PAD + 20 under its top).
Style.LIST_TOP = 16
Style.FOLD_ROOM = 12 -- past the scroll bar's column onClick(open)
-- with whether the side pane should show; the tab calls split:SetRight.
function Style.Fold(split, onClick)
	local button = CreateFrame("Button", nil, split.pane)
	button:SetSize(22, 22)
	button:SetFrameLevel(split.pane:GetFrameLevel() + 21)
	button:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	function button:Draw()
		local art = split.width ~= nil and "PrevPage" or "NextPage"
		self:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. art .. "-Up")
		self:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. art .. "-Down")
		self:ClearAllPoints()
		self:SetPoint("TOPRIGHT", split.left, "TOPRIGHT", -1, -1)
	end
	button:SetScript("OnClick", function()
		onClick(split.width == nil)
	end)
	split.fold = button
	button:Draw()
	return button
end

-- Fill anchors frame to fill region, inside its edge; top: room left over it.
function Style.Fill(frame, region, top)
	frame:SetPoint("TOPLEFT", region, "TOPLEFT", Style.PAD, -Style.PAD - (top or 0))
	frame:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", -Style.PAD, Style.PAD)
end

-- Band and strip --------------------------------------------------------------

-- A control in the band, x from its left (after the portrait).
function Style.InBand(frame, pane, x)
	frame:SetPoint("BOTTOMLEFT", pane, "TOPLEFT", Style.BAND_LEFT + (x or 0), Style.BAND_Y)
end

-- A control in the band, x from its right (before the search box).
function Style.InBandRight(frame, pane, x)
	frame:SetPoint("BOTTOMRIGHT", pane, "TOPRIGHT", Style.BAND_RIGHT - (x or 0), Style.BAND_Y)
end

-- The tab's status line, in the strip.
function Style.Status(pane)
	local status = pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	status:SetPoint("LEFT", pane, "BOTTOMLEFT", 6, Style.STRIP_Y)
	status:SetJustifyH("LEFT")
	return status
end

-- A button in the strip: side "LEFT" or "RIGHT", x in from that side.
function Style.InStrip(frame, pane, side, x)
	if side == "RIGHT" then
		frame:SetPoint("RIGHT", pane, "BOTTOMRIGHT", -(x or 0), Style.STRIP_Y)
	else
		frame:SetPoint("LEFT", pane, "BOTTOMLEFT", x or 0, Style.STRIP_Y)
	end
end

-- Sub-tabs in the band: one for each label, all as wide, standing on the
-- panes' top line (over it), the first at the band's left; onClick(i).
-- Returns the buttons; the pane keeps which is selected
-- (PanelTemplates_SetTab(pane, i)).
function Style.SubTabs(pane, labels, onClick)
	local buttons = {}
	for i, label in ipairs(labels) do
		local button = CreateFrame("Button", nil, pane, "PanelTopTabButtonTemplate")
		button:SetID(i)
		button:SetFrameLevel(pane:GetFrameLevel() + 23)
		-- The game puts a top tab's name low, for tabs whose foot is hidden
		-- in the panel under them; these stand on its edge: the name in the
		-- middle of the tab's art (PanelTemplates_SelectTab and DeselectTab
		-- read these).
		button.deselectedTextY = 0 -- seen in game: -3 and -7 put it too high
		button.selectedTextY = -4
		button:SetText(label)
		PanelTemplates_TabResize(button, 0, SUB_TAB_WIDTH)
		if i == 1 then
			button:SetPoint("BOTTOMLEFT", pane, "TOPLEFT", Style.BAND_LEFT, REACH_TOP)
		else
			button:SetPoint("LEFT", buttons[i - 1], "RIGHT", 4, 0)
		end
		button:SetScript("OnClick", function() onClick(i) end)
		buttons[i] = button
	end
	PanelTemplates_SetNumTabs(pane, #labels)
	return buttons
end

-- Controls -----------------------------------------------------------------------

-- A check box as the character window's (At War, Show as Experience Bar):
-- the minimal box, the gold mark, its label (check.Text) at its right.
function Style.Check(parent, label)
	local check = CreateFrame("CheckButton", nil, parent)
	check:SetSize(22, 22)
	local box = check:CreateTexture(nil, "BACKGROUND")
	Art(box, CHECKBOX)
	box:SetAllPoints()
	local mark = check:CreateTexture(nil, "ARTWORK")
	Art(mark, CHECKMARK)
	mark:SetAllPoints()
	check:SetCheckedTexture(mark)
	local lit = check:CreateTexture(nil, "HIGHLIGHT")
	Art(lit, CHECKBOX)
	lit:SetAllPoints()
	lit:SetBlendMode("ADD")
	lit:SetAlpha(0.3)
	check.Text = check:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	check.Text:SetPoint("LEFT", check, "RIGHT", 4, 0)
	if label then
		check.Text:SetText(label)
	end
	return check
end

-- The side pane --------------------------------------------------------------------

-- SidePane gives region the character window's side pane top: a centred
-- title (side.title) and subtitle (side.subtitle) over a short line.
-- side.Below(frame, gap) anchors frame's top under the line, full width.
function Style.SidePane(region)
	local side = {}
	side.title = region:CreateFontString(nil, "ARTWORK", "GameFontNormalMed3")
	side.title:SetPoint("TOPLEFT", 8, -10)
	side.title:SetPoint("TOPRIGHT", -8, -10)
	side.title:SetJustifyH("CENTER")
	side.title:SetWordWrap(false)
	side.subtitle = region:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	side.subtitle:SetPoint("TOPLEFT", side.title, "BOTTOMLEFT", 0, -3)
	side.subtitle:SetPoint("TOPRIGHT", side.title, "BOTTOMRIGHT", 0, -3)
	side.subtitle:SetJustifyH("CENTER")
	side.subtitle:SetWordWrap(false)
	side.line = region:CreateTexture(nil, "BORDER")
	Art(side.line, SHORT_LINE, true)
	side.line:SetPoint("TOP", side.subtitle, "BOTTOM", 0, -4)
	function side.Below(frame, gap)
		frame:SetPoint("TOP", side.line, "BOTTOM", 0, -(gap or 6))
		frame:SetPoint("LEFT", region, "LEFT", Style.PAD, 0)
		frame:SetPoint("RIGHT", region, "RIGHT", -Style.PAD, 0)
	end
	return side
end

-- A section's title bar, as the character window's General and Primary
-- Attributes: the ornate bar, the name centred (bar.text). Width from its
-- anchors.
function Style.Category(parent, label)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(28)
	ThreeSlice(bar, "BACKGROUND", TITLE_BAR, 16)
	bar.text = bar:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	bar.text:SetPoint("CENTER", 0, 1)
	bar.text:SetText(label or "")
	return bar
end

-- A group's header in a list, as the reputation list's (Horde,
-- Steamwheedle Cartel): the bar, lit under the mouse, + or - at its right
-- (Style.SetOpen). Width from its anchors.
function Style.GroupHeader(parent)
	local header = CreateFrame("Button", nil, parent)
	header:SetHeight(26)
	ThreeSlice(header, "BACKGROUND", GROUP_BAR, 8)
	for _, part in ipairs(ThreeSlice(header, "HIGHLIGHT", GROUP_BAR, 8)) do
		part:SetBlendMode("ADD")
		part:SetAlpha(0.3)
	end
	header.state = header:CreateTexture(nil, "BORDER")
	header.state:SetPoint("RIGHT", -8, -1)
	return header
end

-- Shows + (folded) or - (open) on a group's header.
function Style.SetOpen(header, open)
	Art(header.state, open and "common-button-list-minus" or "common-button-list-plus", true)
	header.open = open
end

-- An item's icon in the character window's gear slot frame, size big;
-- slot.icon is the picture.
function Style.GearSlot(parent, size)
	local slot = CreateFrame("Frame", nil, parent)
	slot:SetSize(size, size)
	local art = slot:CreateTexture(nil, "BACKGROUND")
	Art(art, GEAR_SLOT)
	art:SetAllPoints()
	slot.icon = slot:CreateTexture(nil, "ARTWORK")
	slot.icon:SetPoint("CENTER")
	slot.icon:SetSize(size * 0.62, size * 0.62)
	slot.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	return slot
end

-- A line as the reputation list has over and under its rows, across
-- frame's edge where ("TOP" or "BOTTOM"), y down from it.
function Style.Line(frame, where, y)
	local line = frame:CreateTexture(nil, "OVERLAY")
	Art(line, LINE)
	line:SetHeight(8)
	-- Both ends on the edge (a LEFT/RIGHT anchor alone would put the line
	-- across the frame's middle): the line's middle on it.
	line:SetPoint("LEFT", frame, where .. "LEFT", 0, y or 0)
	line:SetPoint("RIGHT", frame, where .. "RIGHT", 0, y or 0)
	return line
end

-- Lists -----------------------------------------------------------------------------

-- A list row's art: the band (on every other row, Style.Stripe), the
-- light under the mouse, the light on the chosen row (button.selected;
-- shown by the list).
function Style.Row(button)
	button.band = button:CreateTexture(nil, "BACKGROUND")
	Art(button.band, BAND)
	button.band:SetAllPoints()
	button.band:SetAlpha(0.6)
	button.lit = Light(button, "HIGHLIGHT", HOVER_ALPHA)
	button.selected = Light(button, "BORDER", SELECTED_ALPHA)
	button.selected:Hide()
end

-- The band for the row's place in the list: on every other row, as the
-- character window's stats.
function Style.Stripe(button, index)
	if button.band then
		button.band:SetShown(index % 2 == 0)
	end
end

-- A column header: its name in gold (header.text), clicked to sort, the
-- scroll bar's chevron for the way it is sorted (Style.SortArrow).
function Style.Header(parent, width, height, justify, inset)
	local header = CreateFrame("Button", nil, parent)
	header:SetSize(width, height)
	header.text = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	header.text:SetWordWrap(false)
	header.justify = justify or "LEFT"
	header.text:SetJustifyH(header.justify)
	if header.justify == "RIGHT" then
		header.text:SetPoint("LEFT", 4, 0)
		header.text:SetPoint("RIGHT", -6, 0)
	else
		header.text:SetPoint("LEFT", inset or 6, 0)
		header.text:SetPoint("RIGHT", -16, 0)
	end
	header.arrow = header:CreateTexture(nil, "ARTWORK")
	header.arrow:SetSize(12, 8)
	header.arrow:Hide()
	header.lit = Light(header, "HIGHLIGHT", HOVER_ALPHA)
	return header
end

-- The sort arrow: "up" (least first), "down" (most first), or nil for a
-- column the list is not sorted by. After the name (before it in a
-- right-aligned column).
function Style.SortArrow(header, way)
	header.arrow:SetShown(way ~= nil)
	header.sortWay = way
	if not way then
		return
	end
	Art(header.arrow, way == "up" and SORT_UP or SORT_DOWN)
	header.arrow:ClearAllPoints()
	local width = math.min(header.text:GetStringWidth() or 0, header:GetWidth() - 22)
	if header.justify == "RIGHT" then
		header.arrow:SetPoint("RIGHT", header.text, "RIGHT", -(width + 3), 0)
	else
		header.arrow:SetPoint("LEFT", header.text, "LEFT", width + 3, 0)
	end
end

-- The game's thin scroll bar, for a list that draws its own rows:
-- onScroll(share) when it is moved (0 the top, 1 the end); bar.Set(offset,
-- visible, count) when the list moved. Hidden while all rows fit.
function Style.ScrollBar(parent, onScroll)
	local bar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
	local setting = false
	if bar.RegisterCallback and ScrollBarMixin and ScrollBarMixin.Event then
		bar:RegisterCallback(ScrollBarMixin.Event.OnScroll, function(_, share)
			if not setting then
				onScroll(share)
			end
		end, bar)
	end
	function bar.Set(offset, visible, count)
		local range = count - visible
		if range <= 0 then
			bar:Hide()
			return
		end
		bar:Show()
		setting = true
		if bar.SetVisibleExtentPercentage then
			bar:SetVisibleExtentPercentage(visible / count)
			bar:SetPanExtentPercentage(1 / range)
			bar:SetScrollPercentage(offset / range, true)
		end
		setting = false
	end
	bar:Hide()
	return bar
end
