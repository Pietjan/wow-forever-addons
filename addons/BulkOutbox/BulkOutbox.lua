-- BulkOutbox, the window: a frame of the addon's own to the right of the
-- mail frame, as tall as it is, open with the Send Mail tab. One part per
-- character, with what goes to it and a Send button of its own; what has
-- nowhere to go is at the end.
--
--   click        tick or untick the item (one that goes nowhere: choose who)
--   Right-click  choose who gets it, or go back to the suggestion; who gets
--                all of its kind; add a character by name, or remove one
--
-- Blizzard's mail frames are only read and anchored to; the hooks are
-- post-hooks on their show and hide. The rows are made once and filled in
-- again on every change, so the list does not jump or blink.

local ADDON, ns = ...

local WIDTH = 400
local ROW = 20
local LIST_TOP, LIST_BOTTOM = 32, 64

local window
local rows = {} -- the row buttons, made as the height asks for them
local list = {} -- { head = key or false, name, class, part } or { item = item }
local offset = 0
local closed, wasAtMailbox = false, false

local function ClassColour(class, text)
	local colour = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	return colour and colour.WrapTextInColorCode and colour:WrapTextInColorCode(text) or text
end

local function BuildList(plan)
	list = {}
	local function Part(key, name, class)
		local head = { head = key, name = name, class = class, part = key and plan[key] }
		for _, item in ipairs(ns.items) do
			if (item.to or false) == key then
				if head then
					list[#list + 1], head = head, nil
				end
				list[#list + 1] = { item = item }
			end
		end
	end
	for _, other in ipairs(ns.known and ns.known.others or {}) do
		Part(other.key, other.name, other.class)
	end
	Part(false, "Stays with you")
end

local function RowTooltip(self)
	local item = self.item
	if not item then
		return
	end
	local stack = item.stacks[1]
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetBagItem(stack.bag, stack.slot)
	GameTooltip:AddLine(item.to and "Click to tick or untick. Right-click to choose who gets it."
		or "Click to choose who gets it.", 0.5, 0.8, 1, true)
	GameTooltip:Show()
end

-- "All Cloth goes to"; nil for what has no kind to give (white gear).
local TRADE_GOODS, OTHER_GOODS = 7, 11
local function KindTitle(item)
	local kind = ns.KindOf(item)
	if kind == "gear" then
		return "All unbound gear goes to"
	elseif not kind then
		return nil
	end
	local class, sub = C_Item.GetItemClassInfo(item.class), C_Item.GetItemSubClassInfo(item.class, item.subclass)
	local name = class or "of this kind"
	if sub and sub ~= class then
		local plain = item.class == TRADE_GOODS and item.subclass ~= OTHER_GOODS
		name = plain and sub or (name .. ": " .. sub)
	end
	return ("All %s goes to"):format(name)
end

local function Choose(button, item)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	-- A click in the menu, unless a run has begun since it was opened.
	local function Do(fn, ...)
		local args = { ... }
		return function()
			if not ns.Running() and ns.known then
				fn(args[1], args[2])
				ns.Refresh()
			end
		end
	end
	MenuUtil.CreateContextMenu(button, function(_, root)
		root:CreateTitle(item.name)
		local typed = {}
		for _, other in ipairs(ns.known.others) do
			root:CreateButton(ClassColour(other.class, other.name), Do(ns.SetTo, item.id, other.key))
			if other.typed then
				typed[#typed + 1] = other
			end
		end
		root:CreateButton("Another character...", function()
			ns.AskName(item, window, function(name)
				if ns.Running() or not ns.known then
					return "Not while mail is being sent."
				end
				local key, wrong = ns.AddTyped(name)
				if key then
					ns.SetTo(item.id, key)
					ns.Refresh()
				end
				return wrong
			end)
		end)

		root:CreateDivider()
		local title, kind = KindTitle(item), ns.KindOf(item)
		if title then
			local whole = root:CreateButton(title)
			local function Pick(name, key)
				whole:CreateRadio(name, function() return ns.known.given[kind] == key end, Do(ns.GiveKind, kind, key))
			end
			Pick("As suggested", nil)
			Pick(ns.NameOf(ns.known.me) .. " (stays here)", ns.known.me)
			for _, other in ipairs(ns.known.others) do
				Pick(ClassColour(other.class, other.name), other.key)
			end
		end
		if #typed > 0 then
			local remove = root:CreateButton("Remove a character")
			for _, other in ipairs(typed) do
				remove:CreateButton(other.name, Do(ns.RemoveTyped, other.key))
			end
		end
		if ns.IsChanged(item.id) then
			root:CreateButton("Back to the suggestion", Do(ns.Forget, item.id))
		end
	end)
end

local function RowClick(self, mouse)
	local item = self.item
	if not item or ns.Running() then
		return
	end
	if mouse == "RightButton" or not item.to then
		Choose(self, item)
	else
		ns.SetTick(item.id, not item.ticked)
		ns.Refresh()
	end
end

local function MakeRow(index)
	local button = CreateFrame("Button", nil, window)
	button:SetHeight(ROW)
	button:SetPoint("TOPLEFT", 8, -LIST_TOP - (index - 1) * ROW)
	button:SetPoint("RIGHT", -12, 0)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:SetScript("OnClick", RowClick)
	button:SetScript("OnEnter", RowTooltip)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)

	button.light = button:CreateTexture(nil, "HIGHLIGHT")
	button.light:SetAllPoints()
	button.light:SetColorTexture(1, 1, 1, 0.12)
	button.band = button:CreateTexture(nil, "BACKGROUND")
	button.band:SetAllPoints()
	button.band:SetColorTexture(1, 0.82, 0, 0.12)

	button.box = button:CreateTexture(nil, "ARTWORK")
	button.box:SetSize(18, 18)
	button.box:SetPoint("LEFT", 8, 0)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(16, 16)
	button.icon:SetPoint("LEFT", 28, 0)

	local function Cell(font, x, width, justify)
		local cell = button:CreateFontString(nil, "ARTWORK", font)
		cell:SetPoint("LEFT", x, 0)
		cell:SetWidth(width)
		cell:SetJustifyH(justify)
		cell:SetWordWrap(false)
		return cell
	end
	button.name = Cell("GameFontHighlightSmall", 50, 170, "LEFT")
	button.count = Cell("GameFontHighlightSmall", 222, 36, "RIGHT")
	button.why = Cell("GameFontDisableSmall", 266, 110, "LEFT")
	button.title = Cell("GameFontNormal", 4, 160, "LEFT")
	button.sum = Cell("GameFontHighlightSmall", 168, 130, "RIGHT")

	button.send = CreateFrame("Button", nil, button, "UIPanelButtonTemplate")
	button.send:SetSize(64, 18)
	button.send:SetPoint("RIGHT", -4, 0)
	button.send:SetText("Send")
	button.send:SetScript("OnClick", function()
		if button.head then
			ns.Start(button.head)
		end
	end)
	return button
end

local function Plural(n, one, many)
	return ("%d %s"):format(n, n == 1 and one or many)
end

local function FillRow(button, row)
	local item = row.item
	button.item, button.head = item, row.head or nil
	for _, part in ipairs({ "light", "box", "icon", "name", "count", "why" }) do
		button[part]:SetShown(item ~= nil)
	end
	for _, part in ipairs({ "band", "title", "sum" }) do
		button[part]:SetShown(item == nil)
	end
	button.send:SetShown(item == nil and row.head ~= false)
	if item then
		button.box:SetTexture(item.ticked and "Interface\\Buttons\\UI-CheckBox-Check" or "Interface\\Buttons\\UI-CheckBox-Up")
		button.box:SetShown(item.to ~= nil)
		button.icon:SetTexture(item.icon)
		local colour = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[item.quality]
		button.name:SetText(colour and colour.hex and (colour.hex .. item.name .. "|r") or item.name)
		button.count:SetText(item.count)
		button.why:SetText(item.why)
		local alpha = item.ticked and 1 or 0.55
		button.icon:SetAlpha(alpha)
		button.name:SetAlpha(alpha)
		button.count:SetAlpha(alpha)
	else
		button.title:SetText(ClassColour(row.class, row.name))
		button.sum:SetText(row.part and (Plural(row.part.stacks, "stack", "stacks") .. ", " .. Plural(row.part.mails, "mail", "mails")) or "")
		button.send:SetEnabled(row.part ~= nil and not ns.Running())
	end
	button:Show()
end

local function VisibleRows()
	return math.max(1, math.floor((window:GetHeight() - LIST_TOP - LIST_BOTTOM) / ROW))
end

local function Draw()
	local plan, mails = ns.Plan()
	BuildList(plan)
	local visible = VisibleRows()
	offset = math.max(0, math.min(offset, #list - visible))
	for index = 1, math.max(visible, #rows) do
		local row = index <= visible and list[offset + index] or nil
		if row then
			rows[index] = rows[index] or MakeRow(index)
			FillRow(rows[index], row)
		elseif rows[index] then
			rows[index].item, rows[index].head = nil, nil
			rows[index]:Hide()
		end
	end

	-- Where the listed part sits in the whole list.
	local track = visible * ROW
	if #list > visible then
		window.thumb:SetHeight(math.max(12, track * visible / #list))
		window.thumb:SetPoint("TOPRIGHT", -5, -LIST_TOP - (track - window.thumb:GetHeight()) * offset / (#list - visible))
		window.thumb:Show()
	else
		window.thumb:Hide()
	end

	local running = ns.Running()
	if running then
		window.status:SetText(ns.Progress())
	elseif ns.status ~= "" then
		window.status:SetText(ns.status)
	elseif not ns.known then
		window.status:SetText("Syndicator has not read your characters yet.")
	elseif #list == 0 then
		window.status:SetText("Nothing in your bags can be mailed.")
	elseif mails == 0 then
		window.status:SetText("Nothing is ticked.")
	else
		window.status:SetText("Click ticks, Right-click chooses who gets it.")
	end
	window.sendAll:SetText(mails > 0 and ("Send All (%s)"):format(Plural(mails, "mail", "mails")) or "Send All")
	window.sendAll:SetEnabled(not running and mails > 0)
	window.cancel:SetShown(running)
end

local function MakeButton(text, width, onClick)
	local button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(text)
	button:SetScript("OnClick", onClick)
	return button
end

local function MakeWindow()
	window = CreateFrame("Frame", "BulkOutboxFrame", UIParent, "DefaultPanelTemplate")
	window:SetWidth(WIDTH)
	window:SetFrameStrata("MEDIUM")
	window:SetToplevel(true)
	window:EnableMouse(true)
	window:Hide()
	window.TitleContainer.TitleText:SetText(ADDON)
	window:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, 0)
	window:SetPoint("BOTTOMLEFT", MailFrame, "BOTTOMRIGHT", 4, 0)

	local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 1, 1)
	close:SetScript("OnClick", function()
		closed = true
		ns.Changed()
	end)

	window.thumb = window:CreateTexture(nil, "ARTWORK")
	window.thumb:SetWidth(4)
	window.thumb:SetColorTexture(1, 0.82, 0, 0.6)

	-- Two lines: what a run could not send is said here in full.
	window.status = window:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	window.status:SetPoint("BOTTOMLEFT", 12, 34)
	window.status:SetPoint("RIGHT", -12, 0)
	window.status:SetHeight(26)
	window.status:SetJustifyH("LEFT")

	window.sendAll = MakeButton("Send All", 150, function() ns.Start() end)
	window.sendAll:SetPoint("BOTTOMLEFT", 10, 10)
	window.cancel = MakeButton("Cancel", 70, function() ns.Stop("Cancelled.") end)
	window.cancel:SetPoint("BOTTOMRIGHT", -10, 10)

	window:EnableMouseWheel(true)
	window:SetScript("OnMouseWheel", function(_, delta)
		offset = offset - delta * 3
		Draw()
	end)
	window:SetScript("OnSizeChanged", Draw)
	window:SetScript("OnHide", function()
		ns.Stop("Stopped: the list was closed.")
	end)

	-- Follow the Send Mail tab. Post-hooks: Blizzard's own handlers run
	-- first and untouched.
	SendMailFrame:HookScript("OnShow", ns.Changed)
	SendMailFrame:HookScript("OnHide", ns.Changed)
end

function ns.Changed()
	if ns.atMailbox and not wasAtMailbox then
		closed, offset = false, 0
	end
	wasAtMailbox = ns.atMailbox
	if not window then
		if not (ns.atMailbox and MailFrame and SendMailFrame) then
			return
		end
		MakeWindow()
	end
	if not (ns.atMailbox and not closed and SendMailFrame:IsVisible()) then
		window:Hide()
		return
	end
	window:Show()
	Draw()
end

SLASH_BULKOUTBOX1 = "/bulkoutbox"
SlashCmdList.BULKOUTBOX = function()
	if not ns.atMailbox then
		print(ADDON .. ": only at a mailbox, on the Send Mail tab.")
		return
	end
	closed = not closed
	ns.Changed()
end
