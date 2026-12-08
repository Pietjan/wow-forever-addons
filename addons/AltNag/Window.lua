-- AltNag, the window (/altnag), in three parts one under the other:
--
--   Profession cooldowns  a row per character and cooldown, the soonest ready first
--   Mail running out      each mail with an item or money that runs out within
--                         the warning days, or ran out since the mailbox was
--                         read; the soonest first, with what the game does then
--   Mailboxes             a row per character: its mails with items or money,
--                         the first to run out, when the mailbox was read
--
-- Hover a row for the details. Right-click a cooldown row to drop it; it
-- comes back when the game shows that cooldown again. Drag to move.

local ADDON, ns = ...

local DAY = 86400
local WIDTH, HEIGHT = 610, 440
local ROW = 18
local LIST_TOP, LIST_BOTTOM = 30, 34
local COLUMNS = {
	{ key = "who", x = 32, width = 112, justify = "LEFT" },
	{ key = "what", x = 148, width = 196, justify = "LEFT" },
	{ key = "from", x = 348, width = 104, justify = "LEFT" },
	{ key = "left", x = 456, width = 70, justify = "RIGHT" },
	{ key = "then", x = 532, width = 62, justify = "LEFT" },
}
local MAILBOX_ICON = "Interface\\Icons\\INV_Letter_15"
local MONEY_ICON = "Interface\\Icons\\INV_Misc_Coin_01"
local GREY, GREEN, RED, YELLOW = "ff808080", "ff40ff40", "ffff4040", "ffffd100"

local window
local rows = {} -- the row buttons, made as the height asks for them
local list = {} -- what is listed
local offset = 0

local function Colour(hex, text)
	return "|c" .. hex .. text .. "|r"
end

local function ClassName(char)
	local colours = RAID_CLASS_COLORS
	local colour = char.class and colours and colours[char.class]
	if colour and colour.colorStr then
		return Colour(colour.colorStr, char.name)
	end
	return char.name
end

local function ItemText(item)
	local colours = ITEM_QUALITY_COLORS
	local colour = colours and colours[item.q]
	local name = item.name ~= "" and item.name or ("item " .. item.id)
	if colour and colour.hex then
		name = colour.hex .. name .. "|r"
	end
	if item.n > 1 then
		name = name .. " x" .. item.n
	end
	return name
end

local function Money(copper)
	if GetMoneyString then
		return GetMoneyString(copper)
	end
	return ("%dg %ds %dc"):format(math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

local function When(at)
	return date("%a %d %b %H:%M", at)
end

local function Ago(at, now)
	if not at then
		return "never"
	end
	if now - at < 60 then
		return "just now"
	end
	return ns.Span(now - at) .. " ago"
end

local function MailWhat(mail)
	local first = mail.items[1]
	if first then
		local text = ItemText(first)
		if #mail.items > 1 then
			text = text .. Colour(GREY, (" +%d more"):format(#mail.items - 1))
		end
		return text
	end
	return Money(mail.money)
end

local function MailFrom(mail)
	if mail.sent then
		return "you (" .. mail.from .. ")"
	elseif mail.syndicator then
		return Colour(GREY, "?")
	end
	return mail.from ~= "" and mail.from or UNKNOWN or "?"
end

local function Fate(mail)
	if mail.deletes == true then
		return Colour(RED, "deleted"), "The game deletes it then, with what is in it."
	elseif mail.deletes == false then
		return Colour(GREY, "returned"), "The game returns it to its sender then."
	end
	return Colour(GREY, "?"), "Deleted or returned then: not known (Syndicator's record)."
end

-- The list ------------------------------------------------------------------

local function Build()
	local now = ns.Now()
	local warn = now + ns.WarnDays() * DAY
	local cooldowns, mails, boxes = {}, {}, {}
	for _, char in ipairs(ns.Characters()) do
		for row, cd in pairs(char.cooldowns) do
			cooldowns[#cooldowns + 1] = { kind = "cd", char = char, row = row, cd = cd, at = cd.readyAt or 0 }
		end
		local n, money, first = 0, 0, nil
		for _, mail in ipairs(char.mails) do
			n = n + 1
			money = money + mail.money
			if mail.expires > now then
				first = math.min(first or mail.expires, mail.expires)
			end
			if mail.expires <= warn then
				mails[#mails + 1] = { kind = "mail", char = char, mail = mail, at = mail.expires }
			end
		end
		if n > 0 or char.box.source then
			boxes[#boxes + 1] = { kind = "box", char = char, n = n, money = money, first = first, at = first or math.huge }
		end
	end
	local function ByTime(a, b)
		if a.at ~= b.at then
			return a.at < b.at
		end
		if a.char.name ~= b.char.name then
			return a.char.name < b.char.name
		end
		return (a.row or "") < (b.row or "")
	end
	table.sort(cooldowns, ByTime)
	table.sort(mails, ByTime)
	table.sort(boxes, ByTime)

	list = {}
	local function Part(title, items, none)
		list[#list + 1] = { kind = "head", text = title }
		for _, item in ipairs(items) do
			list[#list + 1] = item
		end
		if #items == 0 then
			list[#list + 1] = { kind = "none", text = none }
		end
	end
	Part("Profession cooldowns", cooldowns, "None seen yet: a character's are read when it logs in.")
	Part(("Mail running out within %d days"):format(ns.WarnDays()), mails, "Nothing runs out that soon.")
	Part("Mailboxes", boxes, "None read yet: a character's mail is read when it opens its mailbox.")
	return now
end

-- Rows ----------------------------------------------------------------------

local function CooldownTooltip(item, now)
	local cd = item.cd
	GameTooltip:SetText(item.row, 1, 1, 1)
	local skill = cd.skill and ns.skills[cd.skill]
	if skill then
		GameTooltip:AddLine(skill, 0.8, 0.8, 0.8)
	end
	GameTooltip:AddLine(item.char.name, 1, 0.82, 0)
	if (cd.readyAt or 0) <= now then
		GameTooltip:AddLine("Ready.", 0.25, 1, 0.25)
	else
		GameTooltip:AddLine(("Ready in %s, %s."):format(ns.Span(cd.readyAt - now), When(cd.readyAt)), 1, 1, 1)
	end
	if cd.source == "cast" then
		GameTooltip:AddLine("Counted from the craft: the game showed no cooldown for it.", 1, 0.82, 0, true)
	elseif cd.source == "window" then
		GameTooltip:AddLine("As the profession window had it.", 0.6, 0.6, 0.6, true)
	end
	if not cd.used then
		GameTooltip:AddLine("Not seen running yet, so AltNag does not tell you when it is ready.", 0.6, 0.6, 0.6, true)
	end
	GameTooltip:AddLine("Read " .. Ago(cd.read, now) .. ".", 0.6, 0.6, 0.6)
	GameTooltip:AddLine("Right-click to drop this row.", 0.6, 0.6, 0.6)
end

local function MailTooltip(item, now)
	local mail = item.mail
	if #mail.items > 0 then
		GameTooltip:SetText(ItemText(mail.items[1]), 1, 1, 1)
		for i = 2, #mail.items do
			GameTooltip:AddLine(ItemText(mail.items[i]), 1, 1, 1)
		end
		if mail.money > 0 then
			GameTooltip:AddLine(Money(mail.money), 1, 1, 1)
		end
	else
		GameTooltip:SetText(Money(mail.money), 1, 1, 1)
	end
	if mail.cod > 0 then
		GameTooltip:AddLine("C.O.D. " .. Money(mail.cod), 1, 0.25, 0.25)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("In " .. item.char.name .. "'s mailbox", 1, 0.82, 0)
	if mail.from ~= "" then
		GameTooltip:AddLine("From " .. mail.from, 1, 1, 1)
	end
	if mail.subject ~= "" then
		GameTooltip:AddLine(mail.subject, 0.8, 0.8, 0.8, true)
	end
	if mail.expires <= now then
		GameTooltip:AddLine("Ran out " .. When(mail.expires) .. ".", 1, 0.25, 0.25)
	else
		GameTooltip:AddLine(("Runs out in %s, %s."):format(ns.Span(mail.expires - now), When(mail.expires)), 1, 1, 1)
	end
	local _, fate = Fate(mail)
	GameTooltip:AddLine(fate, mail.deletes and 1 or 0.6, mail.deletes and 0.25 or 0.6, mail.deletes and 0.25 or 0.6, true)
	if mail.sent then
		GameTooltip:AddLine("Sent " .. When(mail.at) .. "; not seen in the mailbox yet.", 0.6, 0.6, 0.6, true)
	elseif mail.syndicator then
		GameTooltip:AddLine("From Syndicator's record: AltNag has not read this mailbox yet.", 0.6, 0.6, 0.6, true)
	elseif item.char.box.read then
		GameTooltip:AddLine("Mailbox read " .. Ago(item.char.box.read, now) .. ".", 0.6, 0.6, 0.6)
	end
end

local function BoxTooltip(item, now)
	local char, box = item.char, item.char.box
	GameTooltip:SetText(char.name .. "'s mailbox", 1, 1, 1)
	if box.source == "read" then
		GameTooltip:AddLine("Read " .. Ago(box.read, now) .. "; mail that came after is not known.", 0.6, 0.6, 0.6, true)
	elseif box.source == "syndicator" then
		GameTooltip:AddLine("Not read by AltNag yet; this is Syndicator's record (items only).", 0.6, 0.6, 0.6, true)
	else
		GameTooltip:AddLine("Not read yet; only mail your characters sent here is known.", 0.6, 0.6, 0.6, true)
	end
	if (box.hidden or 0) > 0 then
		GameTooltip:AddLine(("%d more mails the game did not show (it shows 50): take some to see them."):format(box.hidden), 1, 0.82, 0, true)
	end
	local mails = {}
	for _, mail in ipairs(char.mails) do
		mails[#mails + 1] = mail
	end
	table.sort(mails, function(a, b) return a.expires < b.expires end)
	local MAX = 15
	if #mails > 0 then
		GameTooltip:AddLine(" ")
	end
	for i = 1, math.min(MAX, #mails) do
		local mail = mails[i]
		local left = mail.expires <= now and Colour(RED, "ran out") or ns.Span(mail.expires - now)
		GameTooltip:AddDoubleLine(MailWhat(mail), left .. "  " .. (Fate(mail)), 1, 1, 1, 1, 1, 1)
	end
	if #mails > MAX then
		GameTooltip:AddLine(("and %d more"):format(#mails - MAX), 0.6, 0.6, 0.6)
	end
end

local function RowTooltip(self)
	local item = self.item
	if not item or item.kind == "head" or item.kind == "none" then
		return
	end
	local now = ns.Now()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	if item.kind == "cd" then
		CooldownTooltip(item, now)
	elseif item.kind == "mail" then
		MailTooltip(item, now)
	else
		BoxTooltip(item, now)
	end
	GameTooltip:Show()
end

local function RowClick(self, button)
	local item = self.item
	if button == "RightButton" and item and item.kind == "cd" then
		ns.ForgetCooldown(item.char.key, item.row)
	end
end

local function MakeRow(index)
	local button = CreateFrame("Button", nil, window)
	button:SetHeight(ROW)
	button:SetPoint("TOPLEFT", 8, -LIST_TOP - (index - 1) * ROW)
	button:SetPoint("RIGHT", -12, 0)
	button:RegisterForClicks("RightButtonUp")
	button:SetScript("OnClick", RowClick)
	button:SetScript("OnEnter", RowTooltip)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)

	button.highlight = button:CreateTexture(nil, "HIGHLIGHT")
	button.highlight:SetAllPoints()
	button.highlight:SetColorTexture(1, 1, 1, 0.12)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(16, 16)
	button.icon:SetPoint("LEFT", 4, 0)
	button.title = button:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	button.title:SetPoint("LEFT", 4, 0)
	button.title:SetPoint("RIGHT", -4, 0)
	button.title:SetJustifyH("LEFT")
	button.title:SetWordWrap(false)

	button.cells = {}
	for _, column in ipairs(COLUMNS) do
		local cell = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		cell:SetPoint("LEFT", column.x - 8, 0)
		cell:SetWidth(column.width)
		cell:SetJustifyH(column.justify)
		cell:SetWordWrap(false)
		button.cells[column.key] = cell
	end
	return button
end

local function Fill(button, item, now)
	button.item = item
	local cells = button.cells
	local text = { who = "", what = "", from = "", left = "", ["then"] = "" }
	local icon, title = nil, nil

	if item.kind == "head" then
		title = item.text
	elseif item.kind == "none" then
		title = Colour(GREY, item.text)
	elseif item.kind == "cd" then
		local cd = item.cd
		icon = (cd.spell and C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(cd.spell))
			or (cd.item and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(cd.item))
		text.who = ClassName(item.char)
		text.what = item.row
		text.from = Colour(GREY, cd.skill and ns.skills[cd.skill] or "")
		if (cd.readyAt or 0) <= now then
			text.left = Colour(GREEN, "Ready")
		else
			text.left = (cd.source == "cast" and "~" or "") .. ns.Span(cd.readyAt - now)
		end
	elseif item.kind == "mail" then
		local mail = item.mail
		icon = mail.items[1] and mail.items[1].icon or MONEY_ICON
		text.who = ClassName(item.char)
		text.what = MailWhat(mail)
		text.from = MailFrom(mail)
		if mail.expires <= now then
			text.left = Colour(RED, "ran out")
		else
			text.left = Colour(mail.deletes and RED or YELLOW, ns.Span(mail.expires - now))
		end
		text["then"] = (Fate(mail))
	else
		local box = item.char.box
		icon = MAILBOX_ICON
		text.who = ClassName(item.char)
		text.what = ("%d mail%s"):format(item.n, item.n == 1 and "" or "s")
		if item.money > 0 then
			text.what = text.what .. ", " .. Money(item.money)
		end
		if box.source == "read" then
			text.from = Colour(GREY, "read " .. Ago(box.read, now))
		elseif box.source == "syndicator" then
			text.from = Colour(GREY, "Syndicator")
		else
			text.from = Colour(GREY, "not read yet")
		end
		text.left = item.first and ns.Span(item.first - now) or ""
		if (box.hidden or 0) > 0 then
			text["then"] = Colour(YELLOW, ("+%d hidden"):format(box.hidden))
		end
	end

	button.title:SetText(title or "")
	button.title:SetShown(title ~= nil)
	button.icon:SetTexture(icon)
	button.icon:SetShown(icon ~= nil)
	for key, cell in pairs(cells) do
		cell:SetText(text[key])
	end
	button:Show()
end

local function VisibleRows()
	return math.max(1, math.floor((window:GetHeight() - LIST_TOP - LIST_BOTTOM) / ROW))
end

local function Draw()
	local now = Build()
	local visible = VisibleRows()
	offset = math.max(0, math.min(offset, #list - visible))
	for index = 1, math.max(visible, #rows) do
		local item = index <= visible and list[offset + index] or nil
		if item then
			rows[index] = rows[index] or MakeRow(index)
			Fill(rows[index], item, now)
		elseif rows[index] then
			rows[index].item = nil
			rows[index]:Hide()
		end
	end

	local track = visible * ROW
	if #list > visible then
		window.thumb:SetHeight(math.max(12, track * visible / #list))
		window.thumb:ClearAllPoints()
		window.thumb:SetPoint("TOPRIGHT", -5, -LIST_TOP - (track - window.thumb:GetHeight()) * offset / (#list - visible))
		window.thumb:Show()
	else
		window.thumb:Hide()
	end
	window.status:SetText(("Told ahead: mail %d days (/altnag days <n>), cooldowns %d hours (/altnag hours <n>). Cooldowns are read when a character logs in, mail when it opens its mailbox."):format(ns.WarnDays(), ns.SoonHours()))
end
ns.Draw = Draw

local function MakeWindow()
	window = CreateFrame("Frame", "AltNagFrame", UIParent, "DefaultPanelTemplate")
	window:SetSize(WIDTH, HEIGHT)
	window:SetPoint("CENTER")
	window:SetFrameStrata("MEDIUM")
	window:SetToplevel(true)
	window:EnableMouse(true)
	window:SetMovable(true)
	window:SetClampedToScreen(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", window.StopMovingOrSizing)
	window:Hide()
	if window.TitleContainer and window.TitleContainer.TitleText then
		window.TitleContainer.TitleText:SetText(ADDON .. ": cooldowns and mail of all your characters")
	end
	if UISpecialFrames then
		table.insert(UISpecialFrames, "AltNagFrame")
	end

	local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 1, 1)
	close:SetScript("OnClick", function() window:Hide() end)

	window.thumb = window:CreateTexture(nil, "ARTWORK")
	window.thumb:SetWidth(4)
	window.thumb:SetColorTexture(1, 0.82, 0, 0.6)

	window.status = window:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	window.status:SetPoint("BOTTOMLEFT", 12, 8)
	window.status:SetPoint("RIGHT", -12, 0)
	window.status:SetHeight(24)
	window.status:SetJustifyH("LEFT")
	window.status:SetJustifyV("MIDDLE")
	window.status:SetTextColor(0.6, 0.6, 0.6)

	window:EnableMouseWheel(true)
	window:SetScript("OnMouseWheel", function(_, delta)
		offset = offset - delta * 3
		Draw()
	end)
	window:SetScript("OnShow", Draw)
end

function ns.Toggle()
	if not window then
		MakeWindow()
	end
	if window:IsShown() then
		window:Hide()
	else
		offset = 0
		window:Show()
	end
end

function ns.Show()
	if not window then
		MakeWindow()
	end
	if not window:IsShown() then
		offset = 0
		window:Show()
	end
end

function ns.Changed()
	if window and window:IsShown() then
		Draw()
	end
end
