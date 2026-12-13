-- ForeverJournal, the table: one list widget for every table in the
-- Journal, so they all work alike.
--
--   a header      sorts by that column; again reverses it. The table's own
--                 order (most profit first, least gold per Favor first) is
--                 the order before any header is clicked, and breaks ties.
--   a row         hover: its tooltip. Click: selects it (lit). Shift-click:
--                 links its item in chat. Right-click: a small menu (link in
--                 chat; plan one more or one fewer where the row can be
--                 planned)
--   + and -       on rows that can be planned: one more, one fewer. The
--                 count planned shows before the name
--   the wheel     scrolls
--
-- Rows are made once, as many as fit, and filled again on every draw. They
-- look as the auction house's (UI/Style.lua): stripes, its hover and
-- selection light, its column headers with the sort arrow, the game's
-- thin scroll bar at the right.
--
-- ns.Table(parent, spec) makes one. spec:
--   columns   { { key, label, width, justify, value = fn(row) for sorting,
--               text = fn(row) shown (default: value as text), down = true
--               to sort most first on the first click }, ... }; the
--               first column is the name, with the row's icon before it
--   icon      fn(row) -> texture;  name fn(row) -> text (the first column)
--   link      fn(row) -> item link, for Shift-click and the menu
--   tooltip   fn(owner, row)
--   plan      { count = fn(row), add = fn(row, delta), can = fn(row) }, or nil
--   empty     fn() -> text shown when there are no rows
--   dim       fn(row) -> true to grey a row out (can't be used, not priced)
--   select    fn(row), called when a row is clicked (selected)
--   page      fn(row) -> kind, id: the row's page on the Search tab, for the
--             menu's Open page; by default an item row's (from link)
--   same      fn(a, b) -> true when a row of a new list is the selected one

local _, ns = ...

local ROW, HEADER = 20, 20
local ICON = 16
local BAR = 14 -- room at the right for the scroll bar
local PLAN_WIDTH = 40

local GREY = { 0.6, 0.6, 0.6 }

local Table = {}
Table.__index = Table

-- Where each column after the first ends, in from the rows' right edge:
-- they are laid from the right, the plan's + and - first, so the first
-- column (the name) takes whatever width the list has over theirs. room:
-- width kept clear at the right of the column names (and so of the rows),
-- for something placed over the list's top right corner.
local function Rights(columns, plan, room)
	local rights, x = {}, math.max(plan and PLAN_WIDTH or 0, room or 0)
	for c = #columns, 2, -1 do
		rights[c] = x
		x = x + columns[c].width
	end
	rights[1] = x
	return rights
end

local function Link(link)
	if not link then
		return
	end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		if not ChatFrameUtil.InsertLink(link) and ChatFrameUtil.OpenChat then
			ChatFrameUtil.OpenChat(link)
		end
	elseif ChatEdit_InsertLink and not ChatEdit_InsertLink(link) and ChatFrame_OpenChat then
		ChatFrame_OpenChat(link)
	end
end
ns.LinkInChat = Link

-- The order: by the sorted column's value, rows without one last, then the
-- table's own order.
function Table:Order()
	local column = self.sortKey and self.byKey[self.sortKey]
	local list = {}
	for i, row in ipairs(self.rows) do
		list[i] = { row = row, index = i, value = column and column.value and column.value(row) }
	end
	if column then
		local down = self.descending
		table.sort(list, function(a, b)
			local x, y = a.value, b.value
			if (x == nil) ~= (y == nil) then
				return x ~= nil
			end
			if x ~= nil and x ~= y then
				if type(x) == "string" then
					x, y = x:lower(), y:lower()
					if x == y then
						return a.index < b.index
					end
				end
				if down then
					return x > y
				end
				return x < y
			end
			return a.index < b.index
		end)
	end
	self.ordered = {}
	for i, entry in ipairs(list) do
		self.ordered[i] = entry.row
	end
end

function Table:SetRows(rows)
	self.rows = rows or {}
	if self.selected then
		local still = false
		for _, row in ipairs(self.rows) do
			if row == self.selected or (self.spec.same and self.spec.same(row, self.selected)) then
				self.selected, still = row, true
				break
			end
		end
		if not still then
			self.selected = nil
		end
	end
	self:Order()
	self:Draw()
end

-- Reveal selects the first row match(row) is true of and scrolls to it;
-- the row, or nil when none is shown.
function Table:Reveal(match)
	for i, row in ipairs(self.ordered) do
		if match(row) then
			self.selected = row
			local visible = self:Visible()
			if i <= self.offset or i > self.offset + visible then
				self.offset = math.max(0, i - math.ceil(visible / 2))
			end
			self:Draw()
			return row
		end
	end
end

function Table:SortBy(key)
	if self.sortKey == key then
		self.descending = not self.descending
	else
		local column = self.byKey[key]
		self.sortKey, self.descending = key, column.down == true
	end
	self:Order()
	self:Draw()
end

function Table:Visible()
	return math.max(1, math.floor((self.frame:GetHeight() - HEADER) / ROW))
end

local function Text(row, column)
	local value
	if column.text then
		value = column.text(row.data)
	elseif column.value then
		value = column.value(row.data)
	end
	return value ~= nil and tostring(value) or ""
end

function Table:Draw()
	local visible = self:Visible()
	local count = #self.ordered
	self.offset = math.max(0, math.min(self.offset, count - visible))
	for i = 1, math.max(visible, #self.buttons) do
		local button = self.buttons[i]
		local data = i <= visible and self.ordered[self.offset + i]
		if data and not button then
			button = self:MakeRow(i)
		end
		if button then
			button.data = data or nil
			if data then
				self:FillRow(button)
				button:Show()
			else
				button:Hide()
			end
		end
	end
	for _, header in ipairs(self.headers) do
		ns.Style.SortArrow(header, header.key == self.sortKey and (self.descending and "down" or "up") or nil)
	end
	self.empty:SetShown(count == 0)
	if count == 0 then
		self.empty:SetText(self.spec.empty and self.spec.empty() or "")
	end
	self.bar.Set(self.offset, visible, count)
end

function Table:FillRow(button)
	local row, spec = button.data, self.spec
	local dim = spec.dim and spec.dim(row)
	button.icon:SetTexture(spec.icon and spec.icon(row) or nil)
	local name = spec.name and spec.name(row) or ""
	local planned = spec.plan and spec.plan.count(row) or 0
	if planned > 0 then
		name = ("|cffffd100%dx|r %s"):format(planned, name)
	end
	button.cells[1]:SetText(name)
	for i = 2, #self.columns do
		button.cells[i]:SetText(Text(button, self.columns[i]))
	end
	local colour = dim and GREY or { 1, 1, 1 }
	for _, cell in ipairs(button.cells) do
		cell:SetTextColor(colour[1], colour[2], colour[3])
	end
	button.icon:SetDesaturated(dim and true or false)
	button.selected:SetShown(row == self.selected)
	ns.Style.Stripe(button, self.offset + button.index)
	if button.plus then
		local can = spec.plan.can == nil or spec.plan.can(row)
		button.plus:SetEnabled(can and true or false)
		button.minus:SetEnabled(planned > 0)
	end
end

-- Page is the kind and id of a row's page: spec.page's, or the item of
-- its link.
local function Page(spec, row)
	if spec.page then
		return spec.page(row)
	end
	local link = spec.link and spec.link(row)
	local id = type(link) == "string" and link:match("|Hitem:(%d+)")
	if id then
		return "item", tonumber(id)
	end
end
ns.TablePage = Page

local function Menu(self, button)
	local row, spec = button.data, self.spec
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(button, function(_, root)
		local kind, id = Page(spec, row)
		if kind and ns.OpenPage then
			root:CreateButton("Open page", function() ns.OpenPage(kind, id) end)
		end
		local link = spec.link and spec.link(row)
		if link then
			root:CreateButton("Link in chat", function() Link(link) end)
		end
		if spec.plan then
			local can = spec.plan.can == nil or spec.plan.can(row)
			if can then
				root:CreateButton("Plan one more", function() spec.plan.add(row, 1) end)
			end
			if spec.plan.count(row) > 0 then
				root:CreateButton("Plan one fewer", function() spec.plan.add(row, -1) end)
			end
		end
	end)
end

-- The row menu and Shift-click link for lists drawn elsewhere (Gear's):
-- spec as a list's, button.data the row.
function ns.TableMenu(spec, button)
	Menu({ spec = spec }, button)
end
ns.TableLink = Link

function Table:MakeRow(i)
	local spec = self.spec
	local button = CreateFrame("Button", nil, self.frame)
	button:SetHeight(ROW)
	button:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -HEADER - (i - 1) * ROW)
	button:SetPoint("RIGHT", self.frame, "RIGHT", -BAR, 0)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button.index = i
	ns.Style.Row(button)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(ICON, ICON)
	button.icon:SetPoint("LEFT", 2, 0)
	button.cells = {}
	local rights = Rights(self.columns, spec.plan, spec.room)
	for c, column in ipairs(self.columns) do
		local cell = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		cell:SetWordWrap(false)
		cell:SetJustifyH(column.justify or "LEFT")
		if c == 1 then
			cell:SetPoint("LEFT", ICON + 6, 0)
			cell:SetPoint("RIGHT", -rights[1] - 4, 0)
		else
			cell:SetPoint("RIGHT", -rights[c] - 6, 0)
			cell:SetWidth(column.width - 6)
		end
		button.cells[c] = cell
	end
	if spec.plan then
		button.minus = CreateFrame("Button", nil, button, "UIPanelButtonTemplate")
		button.minus:SetSize(18, 16)
		button.minus:SetText("-")
		button.minus:SetPoint("RIGHT", -2, 0)
		button.minus:SetScript("OnClick", function() spec.plan.add(button.data, -1) end)
		button.plus = CreateFrame("Button", nil, button, "UIPanelButtonTemplate")
		button.plus:SetSize(18, 16)
		button.plus:SetText("+")
		button.plus:SetPoint("RIGHT", button.minus, "LEFT", -1, 0)
		button.plus:SetScript("OnClick", function() spec.plan.add(button.data, 1) end)
	end
	button:SetScript("OnEnter", function(b)
		if b.data and spec.tooltip then
			spec.tooltip(b, b.data)
		end
	end)
	button:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)
	button:SetScript("OnClick", function(b, mouse)
		if not b.data then
			return
		end
		if mouse == "RightButton" then
			Menu(self, b)
		elseif IsShiftKeyDown and IsShiftKeyDown() then
			Link(spec.link and spec.link(b.data))
		else
			self.selected = b.data
			self:Draw()
			if spec.select then
				spec.select(b.data)
			end
		end
	end)
	self.buttons[i] = button
	return button
end

function ns.Table(parent, spec)
	local self = setmetatable({ spec = spec, columns = spec.columns, byKey = {}, rows = {}, ordered = {},
		buttons = {}, headers = {}, offset = 0 }, Table)
	local frame = CreateFrame("Frame", nil, parent)
	self.frame = frame
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function(_, delta)
		self.offset = self.offset - delta * 3
		self:Draw()
	end)
	frame:SetScript("OnSizeChanged", function() self:Draw() end)
	local rights = Rights(spec.columns, spec.plan, spec.room)
	for c, column in ipairs(spec.columns) do
		self.byKey[column.key] = column
		local header = ns.Style.Header(frame, column.width, HEADER - 1, column.justify, c == 1 and (ICON + 6) or nil)
		header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -BAR - rights[c], 0)
		if c == 1 then
			header:SetPoint("LEFT", frame, "LEFT", 0, 0)
		end
		header.key, header.label = column.key, column.label
		header.text:SetText(column.label)
		if column.value then
			header:SetScript("OnClick", function() self:SortBy(column.key) end)
		end
		self.headers[#self.headers + 1] = header
	end
	self.bar = ns.Style.ScrollBar(frame, function(share)
		local range = #self.ordered - self:Visible()
		self.offset = math.floor(share * math.max(range, 0) + 0.5)
		self:Draw()
	end)
	-- The lines under the names and under the rows, as the reputation list.
	ns.Style.Line(frame, "TOP", -HEADER)
	ns.Style.Line(frame, "BOTTOM")
	self.bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -HEADER - 2)
	self.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
	self.empty = frame:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	self.empty:SetPoint("TOPLEFT", 12, -HEADER - 12)
	self.empty:SetPoint("RIGHT", -12, 0)
	self.empty:SetJustifyH("LEFT")
	return self
end
