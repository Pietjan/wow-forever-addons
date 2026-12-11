-- The assignment window: one row per class in the group, one column per
-- paladin.
--
--   Blessings                      Ana    Cy
--   > Warrior (3)                  [K]    [M]
--   v Druid (2)                    [K]    [M]1
--       Leaf                        .     [W]
--       Bark                        .      .
--
-- A class cell is that paladin's blessing for the class: left-click for
-- the next blessing they know, right-click for the previous one, shift to
-- set it for every class. The arrow opens the class's members: a member
-- cell is a per-player override ("Might on all druids, Wisdom on the
-- healer"); "." means the member follows the class. The number on a class
-- cell counts its overrides. A red edge marks a class or member that gets
-- the same blessing from two paladins. Cells you may not change (another
-- paladin's, unless you lead or they allow it) are grey and do nothing.
--
-- Overrides go out as PallyPower's NASSIGN, so PallyPower users get them.
-- Without a group every class is listed, to set up ahead.
local _, ns = ...

-- Sized to fit the Cooldown Manager's settings page (about 352 wide):
-- names, six paladin columns and a scroll bar.
local CELL, COLUMN, LABEL, PAD, LINE = 26, 36, 120, 10, 28
local MAX_PALADINS = 6
local SCROLLBAR = 16
local BODY_WIDTH = LABEL + MAX_PALADINS * COLUMN + SCROLLBAR
local FOOT = 74 -- note, checkbox and buttons under the list
local MAX_WINDOW_LINES = 14

local frame, body, scroll, content
local columns = {} -- column headers
local lines = {} -- pooled lines
local open = {} -- class -> true when its members are shown

local function CanEdit(name)
	return ns.MayAssign(ns.me, name)
end

local function ClassLabel(class)
	local c = ns.CLASSES[class]
	return c:sub(1, 1) .. c:sub(2):lower()
end

-- The blessings a paladin knows.
local function Known(name)
	local ranks = (ns.pallys[name] and ns.pallys[name].ranks) or {}
	local list = {}
	for b = 1, ns.NUM_BLESSINGS do
		if ranks[b] then
			list[#list + 1] = b
		end
	end
	return list
end

-- The next value in a cycle, by "delta" steps, starting from "current".
local function Step(list, current, delta)
	local at = 1
	for i, v in ipairs(list) do
		if v == current then
			at = i
		end
	end
	return list[(at - 1 + delta) % #list + 1]
end

-- Sending edits. A click goes out at once; mouse-wheel steps go out once
-- the wheel has been still for a moment, only the last value per cell (or
-- per whole column), in the order they were last changed.
local WHEEL_SETTLE = 0.4
local wheeling = false
local pending = {} -- ordered list of { key, msg }
local flushAt

local function Flush()
	if not flushAt or GetTime() < flushAt then
		return
	end
	flushAt = nil
	for _, item in ipairs(pending) do
		ns.Send(item.msg)
	end
	wipe(pending)
end

local function GridSend(key, msg)
	if not wheeling then
		ns.Send(msg)
		return
	end
	for i, item in ipairs(pending) do
		if item.key == key then
			table.remove(pending, i)
			break
		end
	end
	-- A whole-column change replaces that paladin's single cells.
	if key:find("^all:") then
		local paladin = key:sub(5)
		for i = #pending, 1, -1 do
			if pending[i].key:find("^cell:" .. paladin:gsub("%p", "%%%0") .. ":") then
				table.remove(pending, i)
			end
		end
	end
	pending[#pending + 1] = { key = key, msg = msg }
	flushAt = GetTime() + WHEEL_SETTLE
	C_Timer.After(WHEEL_SETTLE + 0.05, Flush)
end

function ns.Override(paladin, class, target)
	local per = ns.normal[paladin] and ns.normal[paladin][class]
	return per and per[target]
end

-- How many overrides a paladin has on members of a class now in the group.
local function OverrideCount(paladin, class)
	local n = 0
	for _, m in ipairs(ns.byClass[class] or {}) do
		if ns.Override(paladin, class, m.name) then
			n = n + 1
		end
	end
	return n
end

-- Sets (or with 0/nil removes) a per-player override and sends it.
function ns.SetOverride(paladin, class, target, blessing)
	if blessing == 0 then
		blessing = nil
	end
	ns.normal[paladin] = ns.normal[paladin] or {}
	ns.normal[paladin][class] = ns.normal[paladin][class] or {}
	ns.normal[paladin][class][target] = blessing
	GridSend("over:" .. paladin .. ":" .. class .. ":" .. target,
		string.format("NASSIGN %s %d %s %d", ns.Wire(paladin), class, ns.Wire(target), blessing or 0))
	ns.AssignmentsChanged(paladin)
end

-- A click on a class cell. Returns true when it changed something.
-- "skipNone": cycle only through blessings (the bar uses that, so a line
-- never disappears under the pointer).
function ns.ClassCellClick(paladin, class, mouseButton, shift, skipNone)
	if not CanEdit(paladin) then
		return false
	end
	local choices = skipNone and {} or { 0 }
	for _, b in ipairs(Known(paladin)) do
		choices[#choices + 1] = b
	end
	if #choices == 0 then
		return false
	end
	local row = ns.Row(paladin)
	local value = Step(choices, row[class] or 0, mouseButton == "RightButton" and -1 or 1)
	if shift then
		for c = 1, ns.NUM_CLASSES do
			row[c] = value
		end
		GridSend("all:" .. paladin, string.format("MASSIGN %s %d", paladin, value))
	else
		row[class] = value
		GridSend("cell:" .. paladin .. ":" .. class, ns.EncodeAssign(paladin, class, value))
	end
	ns.AssignmentsChanged(paladin)
	return true
end

-- A click on a member cell: follows the class, then each other blessing
-- the paladin knows. Returns true when it changed something.
function ns.MemberCellClick(paladin, class, target, mouseButton)
	if not CanEdit(paladin) then
		return false
	end
	local classBlessing = ns.Row(paladin)[class] or 0
	local choices = { 0 }
	for _, b in ipairs(Known(paladin)) do
		if b ~= classBlessing then
			choices[#choices + 1] = b
		end
	end
	local value = Step(choices, ns.Override(paladin, class, target) or 0, mouseButton == "RightButton" and -1 or 1)
	ns.SetOverride(paladin, class, target, value)
	return true
end

-- What each paladin gives a member: their override, else their class blessing.
local function Effective(paladin, class, target)
	local b = ns.Override(paladin, class, target)
	if not b then
		b = ns.Row(paladin)[class] or 0
	end
	return b
end

-- Members who get the same blessing from two paladins: { [name] = { [b] = true } }.
local function MemberConflicts(names, class)
	local out = {}
	for _, m in ipairs(ns.byClass[class] or {}) do
		local seen = {}
		for _, p in ipairs(names) do
			local b = Effective(p, class, m.name)
			if b ~= 0 then
				if seen[b] then
					out[m.name] = out[m.name] or {}
					out[m.name][b] = true
				end
				seen[b] = true
			end
		end
	end
	return out
end
ns.MemberConflicts = MemberConflicts

-- Tooltips -----------------------------------------------------------------

local function CellTooltip(self)
	local paladin, class, target = self.paladin, self.class, self.target
	if not paladin then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local who = target and ns.FirstName(target) or (ClassLabel(class) .. "s")
	GameTooltip:AddLine(ns.FirstName(paladin) .. " -> " .. who, 1, 1, 1)
	if target then
		local over = ns.Override(paladin, class, target)
		local classB = ns.Row(paladin)[class] or 0
		if over then
			GameTooltip:AddLine((ns.spellName[over] or ("blessing " .. over)) .. " (override)", 0.9, 0.8, 0.5)
			GameTooltip:AddLine("The class gets " .. (classB == 0 and "nothing" or ns.SHORT[classB] or classB) .. ".", 0.7, 0.7, 0.7)
		else
			GameTooltip:AddLine("Follows the class: " .. (classB == 0 and "nothing" or ns.SHORT[classB] or classB), 0.7, 0.7, 0.7)
		end
		if CanEdit(paladin) then
			GameTooltip:AddLine("Click or scroll: another blessing for this player only.", 0.6, 0.6, 0.6)
			GameTooltip:AddLine("Shift-scroll: this paladin's blessing for every class.", 0.6, 0.6, 0.6)
			GameTooltip:AddLine("A Greater Blessing on the class replaces it: recast it after.", 0.6, 0.6, 0.6, true)
		end
	else
		local b = ns.Row(paladin)[class] or 0
		GameTooltip:AddLine(b == 0 and "No blessing" or (ns.spellName[b] or ("blessing " .. b)), 0.9, 0.8, 0.5)
		local n = OverrideCount(paladin, class)
		if n > 0 then
			GameTooltip:AddLine(n .. " player" .. (n == 1 and "" or "s") .. " with an override (open the row).", 0.7, 0.7, 0.7)
		end
		if CanEdit(paladin) then
			GameTooltip:AddLine("Click or scroll: next/previous. Shift: every class.", 0.6, 0.6, 0.6)
		end
	end
	if not CanEdit(paladin) then
		GameTooltip:AddLine("Only " .. ns.FirstName(paladin) .. " or the group leader can change this.", 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

local function PaladinTooltip(self)
	local name = self.paladin
	if not name then
		return
	end
	local p = ns.pallys[name] or {}
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:AddLine(name, 1, 1, 1)
	for b = 1, ns.NUM_BLESSINGS do
		local r = p.ranks and p.ranks[b]
		GameTooltip:AddDoubleLine(ns.SHORT[b], r and ("rank " .. r) or "not known", 0.8, 0.8, 0.8, 1, 1, 1)
	end
	GameTooltip:AddDoubleLine("Symbols of Kings", tostring(p.symbols or "?"), 0.8, 0.8, 0.8, 1, 1, 1)
	GameTooltip:AddDoubleLine("Others may assign", p.free and "yes" or "no", 0.8, 0.8, 0.8, 1, 1, 1)
	GameTooltip:Show()
end

-- Building -----------------------------------------------------------------

local function CellClicked(self, mouseButton)
	if self.target then
		ns.MemberCellClick(self.paladin, self.class, self.target, mouseButton)
	else
		ns.ClassCellClick(self.paladin, self.class, mouseButton, IsShiftKeyDown())
	end
end

-- The mouse wheel on a cell: up for the next blessing, down for the
-- previous; with shift, that paladin's whole column (every class).
function ns.CellWheel(cell, delta, shift, skipNone)
	local button = delta > 0 and "LeftButton" or "RightButton"
	wheeling = true
	local ok, changed = pcall(function()
		if shift then
			return ns.ClassCellClick(cell.paladin, cell.class, button, true, skipNone)
		elseif cell.target then
			return ns.MemberCellClick(cell.paladin, cell.class, cell.target, button)
		end
		return ns.ClassCellClick(cell.paladin, cell.class, button, false, skipNone)
	end)
	wheeling = false
	if GameTooltip:GetOwner() == cell then
		CellTooltip(cell)
	end
	return ok and changed
end

local function CellWheeled(self, delta)
	if self.paladin then
		ns.CellWheel(self, delta, IsShiftKeyDown())
	end
end

local function MakeCell(line, i)
	local cell = CreateFrame("Button", nil, line)
	cell:SetSize(CELL, CELL)
	cell:SetPoint("LEFT", line, "LEFT", LABEL + (i - 1) * COLUMN + (COLUMN - CELL) / 2, 0)
	cell:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	cell.bg = cell:CreateTexture(nil, "BACKGROUND")
	cell.bg:SetAllPoints()
	cell.bg:SetColorTexture(0, 0, 0, 0.5)
	cell.edge = cell:CreateTexture(nil, "BORDER")
	cell.edge:SetPoint("TOPLEFT", -1, 1)
	cell.edge:SetPoint("BOTTOMRIGHT", 1, -1)
	cell.edge:SetColorTexture(1, 0.15, 0.1, 1)
	cell.icon = cell:CreateTexture(nil, "ARTWORK")
	cell.icon:SetAllPoints()
	cell.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	cell.dot = cell:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	cell.dot:SetPoint("CENTER", 0, 3)
	cell.count = cell:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	cell.count:SetPoint("BOTTOMRIGHT", 2, -1)
	local hl = cell:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.15)
	cell:SetScript("OnClick", CellClicked)
	-- Over a cell the wheel cycles it; over the names it scrolls the list.
	cell:EnableMouseWheel(true)
	cell:SetScript("OnMouseWheel", CellWheeled)
	cell:SetScript("OnEnter", CellTooltip)
	cell:SetScript("OnLeave", GameTooltip_Hide)
	return cell
end

local function MakeLine(i)
	local line = CreateFrame("Frame", nil, content)
	line:SetSize(LABEL + MAX_PALADINS * COLUMN, LINE)
	line:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * LINE)
	line.bg = line:CreateTexture(nil, "BACKGROUND")
	line.bg:SetAllPoints()
	line.arrow = CreateFrame("Button", nil, line)
	line.arrow:SetSize(LABEL, LINE)
	line.arrow:SetPoint("LEFT")
	line.arrow.icon = line.arrow:CreateTexture(nil, "ARTWORK")
	line.arrow.icon:SetSize(14, 14)
	line.arrow.icon:SetPoint("LEFT", 2, 0)
	line.classIcon = line.arrow:CreateTexture(nil, "ARTWORK")
	line.classIcon:SetSize(18, 18)
	line.classIcon:SetPoint("LEFT", 18, 0)
	line.classIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	line.label = line.arrow:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	line.label:SetPoint("LEFT", 40, 0)
	line.label:SetPoint("RIGHT", -2, 0)
	line.label:SetJustifyH("LEFT")
	line.label:SetWordWrap(false)
	line.arrow:SetScript("OnClick", function(self)
		local class = self:GetParent().class
		if class and not self:GetParent().target then
			open[class] = not open[class]
			ns.DrawGrid()
		end
	end)
	line.cells = {}
	for c = 1, MAX_PALADINS do
		line.cells[c] = MakeCell(line, c)
	end
	lines[i] = line
	return line
end

-- The window's contents ("body") live either in the /bless window or on
-- the Blessings tab of the Cooldown Manager's settings (Tab.lua); one set
-- of frames, moved to whichever shows it.
function ns.CreateGrid()
	frame = CreateFrame("Frame", "BlessingsGrid", UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(BODY_WIDTH + PAD * 2, 300)
	frame:SetPoint("CENTER")
	frame:SetFrameStrata("DIALOG")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:Hide()
	tinsert(UISpecialFrames, "BlessingsGrid")
	frame.TitleText:SetText("Blessings")

	body = CreateFrame("Frame", "BlessingsGridBody", frame)

	-- Paladin names over their columns.
	for c = 1, MAX_PALADINS do
		local head = CreateFrame("Button", nil, body)
		head:SetSize(COLUMN, 18)
		head:SetPoint("TOPLEFT", body, "TOPLEFT", LABEL + (c - 1) * COLUMN, 0)
		head.text = head:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		head.text:SetAllPoints()
		head.text:SetWordWrap(false)
		head:SetScript("OnEnter", PaladinTooltip)
		head:SetScript("OnLeave", GameTooltip_Hide)
		columns[c] = head
	end

	-- The class lines scroll; the buttons stay at the bottom.
	local okScroll = pcall(function()
		scroll = CreateFrame("ScrollFrame", nil, body, "ScrollFrameTemplate")
	end)
	if not okScroll or not scroll then
		scroll = CreateFrame("ScrollFrame", nil, body)
		scroll:EnableMouseWheel(true)
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = math.max(0, self:GetScrollChild():GetHeight() - self:GetHeight())
			self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * LINE)))
		end)
	end
	scroll:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -20)
	scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SCROLLBAR, FOOT)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(LABEL + MAX_PALADINS * COLUMN, LINE)
	scroll:SetScrollChild(content)

	local function Button(text, width, onClick, tip)
		local b = CreateFrame("Button", nil, body, "UIPanelButtonTemplate")
		b:SetSize(width, 22)
		b:SetText(text)
		b:SetScript("OnClick", onClick)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(tip, 1, 1, 1, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		return b
	end
	body.auto = Button("Auto-assign", 92, function()
		ns.RunAutoAssign(true)
	end, "Split Might, Wisdom and Kings between the paladins you may assign: Kings from one paladin to everyone, the best Might and Wisdom where each class wants it. Overrides stay.")
	body.auto:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 2)
	body.clear = Button("Clear", 56, function()
		ns.ClearMine()
	end, "Clear the rows and overrides you may change. As group leader, everyone's.")
	body.clear:SetPoint("LEFT", body.auto, "RIGHT", 4, 0)
	body.refresh = Button("Refresh", 64, function()
		ns.Send("REQ")
		ns.SendSelf()
	end, "Ask every paladin for their blessings again.")
	body.refresh:SetPoint("LEFT", body.clear, "RIGHT", 4, 0)

	body.free = CreateFrame("CheckButton", nil, body, "UICheckButtonTemplate")
	body.free:SetSize(22, 22)
	body.free:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 28)
	body.free.label = body.free:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	body.free.label:SetPoint("LEFT", body.free, "RIGHT", 0, 1)
	body.free.label:SetText("Others may assign me")
	body.free:SetScript("OnClick", function(self)
		ns.SetFree(self:GetChecked())
	end)

	body.note = body:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	body.note:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 54)
	body.note:SetPoint("RIGHT", body, "RIGHT", 0, 0)
	body.note:SetJustifyH("LEFT")

	ns.AttachGrid(frame)
end

-- Moves the contents into "host": the /bless window, or the settings tab's page.
function ns.AttachGrid(host)
	if not body then
		return
	end
	body:SetParent(host)
	body:ClearAllPoints()
	if host == frame then
		body:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -30)
		body:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 8)
	else
		body:SetAllPoints(host)
	end
	body:Show()
	ns.gridHost = host
end

function ns.GridVisible()
	if not body or not ns.gridHost or not ns.gridHost:IsShown() then
		return false
	end
	return ns.gridHost ~= frame or frame:IsShown()
end

function ns.HideGridWindow()
	if frame then
		frame:Hide()
	end
end

function ns.ToggleGrid()
	if not frame then
		return
	end
	if frame:IsShown() then
		frame:Hide()
		return
	end
	if ns.CloseTabPage then
		ns.CloseTabPage()
	end
	ns.AttachGrid(frame)
	frame:Show()
	ns.DrawGrid()
end

-- The lines to show: { class = c } for a class, { class = c, member = m } under it.
function ns.GridLines()
	local list = {}
	local inGroup = #ns.members > 1
	for class = 1, ns.NUM_CLASSES do
		local members = ns.byClass[class] or {}
		if not inGroup or #members > 0 then
			list[#list + 1] = { class = class }
			if open[class] then
				for _, m in ipairs(members) do
					list[#list + 1] = { class = class, member = m }
				end
			end
		end
	end
	return list
end

function ns.SetGridOpen(class, value)
	open[class] = value and true or nil
end

local function DrawCell(cell, paladin, class, target, conflict)
	cell.paladin, cell.class, cell.target = paladin, class, target
	cell:SetShown(paladin ~= nil)
	if not paladin then
		return
	end
	local editable = CanEdit(paladin)
	local b, follows
	if target then
		b = ns.Override(paladin, class, target)
		follows = not b
	else
		b = ns.Row(paladin)[class] or 0
	end
	if follows then
		cell.icon:SetTexture(nil)
		cell.dot:SetText(".")
	else
		cell.icon:SetTexture((b and b ~= 0) and (ns.icon[b] or 134400) or nil)
		cell.dot:SetText("")
	end
	cell.icon:SetDesaturated(not editable)
	cell.icon:SetAlpha(editable and 1 or 0.6)
	cell.edge:SetShown(conflict and true or false)
	local n = (not target) and OverrideCount(paladin, class) or 0
	cell.count:SetText(n > 0 and tostring(n) or "")
end

function ns.DrawGrid()
	if not ns.GridVisible() then
		return
	end
	local names = ns.GroupPaladins()
	for c, head in ipairs(columns) do
		local name = names[c]
		head.paladin = name
		head:SetShown(name ~= nil)
		if name then
			head.text:SetText(ns.FirstName(name))
			head.text:SetTextColor(0.96, 0.55, 0.73)
		end
	end
	local conflicts = ns.Conflicts(names)
	local list = ns.GridLines()
	local memberConflicts = {}
	for i, item in ipairs(list) do
		local line = lines[i] or MakeLine(i)
		line:Show()
		line.class = item.class
		local r, g, b = 1, 1, 1
		local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[ns.CLASSES[item.class]]
		if color then
			r, g, b = color.r, color.g, color.b
		end
		if item.member then
			local m = item.member
			line.target = m.name
			memberConflicts[item.class] = memberConflicts[item.class] or MemberConflicts(names, item.class)
			line.bg:SetColorTexture(0, 0, 0, 0.15)
			line.arrow.icon:SetTexture(nil)
			line.classIcon:SetTexture(nil)
			line.label:SetText("    " .. m.short)
			line.label:SetTextColor(r * 0.85, g * 0.85, b * 0.85)
			local mc = memberConflicts[item.class][m.name]
			for c, cell in ipairs(line.cells) do
				local p = names[c]
				DrawCell(cell, p, item.class, m.name, p and mc and mc[Effective(p, item.class, m.name)])
			end
		else
			line.target = nil
			line.bg:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.04 or 0.0)
			line.arrow.icon:SetTexture(open[item.class] and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
			line.classIcon:SetTexture(ns.CLASS_ICONS[item.class])
			local n = ns.byClass[item.class] and #ns.byClass[item.class] or 0
			line.label:SetText(ClassLabel(item.class) .. (n > 0 and ("  |cffaaaaaa(" .. n .. ")|r") or ""))
			line.label:SetTextColor(r, g, b)
			for c, cell in ipairs(line.cells) do
				local p = names[c]
				local cb = p and ns.Row(p)[item.class]
				DrawCell(cell, p, item.class, nil, p and cb and cb ~= 0 and conflicts[item.class] and conflicts[item.class][cb])
			end
		end
	end
	for i = #list + 1, #lines do
		lines[i]:Hide()
	end
	content:SetHeight(math.max(LINE, #list * LINE))
	if ns.gridHost == frame then
		frame:SetSize(BODY_WIDTH + PAD * 2, 30 + 20 + math.min(#list, MAX_WINDOW_LINES) * LINE + FOOT + 12)
	end
	body.free:SetChecked(ns.pallys[ns.me] and ns.pallys[ns.me].free or false)
	body.free:SetShown(ns.isPaladin)
	local note
	if #names == 0 then
		note = "No paladins seen yet. PallyPower and Blessings users show up here."
	elseif ns.leaders[ns.me] then
		note = "You lead the group: you may change every paladin. + opens a class: per-player overrides."
	else
		note = "Click or scroll a cell to change it; shift: the whole column. + opens a class."
	end
	if ns.testMode then
		note = "|cffffaa33TEST|r: made-up paladins and raid; edits stay in the test. " .. note
	end
	body.note:SetText(note)
end
