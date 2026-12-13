-- ForeverJournal, the Characters tab: every character on the account in one
-- table, and below it the one you click.
--
--   Name  Level  Gold  Professions  Cooldowns  Mail  Bags
--
-- - Level shows once the character has logged in with the Journal: no
--   other record keeps it.
-- - Professions: the main ones with skill / cap, highest first; cooking,
--   first aid and fishing are in the details.
-- - Cooldowns: how many are ready, else when the next one is.
-- - Mail: how many run out within the warning days, red when the game
--   deletes one of them then.
-- - Bags: free slots in the backpack and bags.
--
-- Click a row: its professions, cooldowns and mail below, and buttons that
-- open Gold's Craft or Sell list for just that character. The line at the
-- bottom adds up the account.

local _, ns = ...

local DETAIL_HEIGHT = 190
local LINES = 11 -- lines a details column shows before "and N more"
local SECONDARY = { Cooking = true, ["First Aid"] = true, Fishing = true }
local GREY, GREEN, RED, YELLOW = "ff808080", "ff40ff40", "ffff4040", "ffffd100"

local function Colour(hex, text)
	return "|c" .. hex .. text .. "|r"
end

local function ClassColoured(row)
	local colour = row.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[row.class]
	if colour and colour.colorStr then
		return Colour(colour.colorStr, row.name)
	end
	return row.name
end

local function Main(row)
	local out = {}
	for _, p in ipairs(row.professions) do
		if not SECONDARY[p.name] then
			out[#out + 1] = p
		end
	end
	return out
end

local function Skill(p)
	return p.max and ("%d/%d"):format(p.skill, p.max) or tostring(p.skill)
end

local function ProfessionsText(row)
	local parts = {}
	for _, p in ipairs(Main(row)) do
		parts[#parts + 1] = p.name .. " " .. Skill(p)
	end
	return table.concat(parts, ", ")
end

local function CooldownText(row, now)
	if row.ready > 0 then
		return Colour(GREEN, row.ready == 1 and "1 ready" or (row.ready .. " ready"))
	elseif row.nextReady then
		return "in " .. ns.Chars.Span(row.nextReady - now)
	end
	return ""
end

local function MailText(row, now)
	if row.soon == 0 then
		return ""
	end
	local text = ("%d in %s"):format(row.soon, ns.Chars.Span(row.firstSoon - now))
	return row.deletes and Colour(RED, text) or text
end

local function MailWhat(mail)
	local parts = {}
	for _, item in ipairs(mail.items or {}) do
		local colour = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[item.q]
		local name = item.name ~= "" and item.name or ("item " .. item.id)
		if colour and colour.hex then
			name = colour.hex .. name .. "|r"
		end
		parts[#parts + 1] = item.n > 1 and (name .. " x" .. item.n) or name
	end
	if (mail.money or 0) > 0 then
		parts[#parts + 1] = ns.Money.Short(mail.money)
	end
	return #parts > 0 and table.concat(parts, ", ") or "a letter"
end

-- What the game does to a mail when it runs out.
local function Fate(mail)
	if mail.deletes == true then
		return Colour(RED, "deleted")
	elseif mail.deletes == false then
		return "returned"
	end
	return Colour(GREY, "deleted or returned")
end

-- Lines, at most LINES of them.
local function Lines(list)
	if #list > LINES then
		local more = #list - (LINES - 1)
		local out = {}
		for i = 1, LINES - 1 do
			out[i] = list[i]
		end
		out[LINES] = Colour(GREY, ("and %d more"):format(more))
		list = out
	end
	return table.concat(list, "\n")
end

local function Make(pane)
	ns.charactersPane = pane
	local C = ns.Chars
	local rows, now = {}, 0
	local selected

	local details, totals

	local function ShowDetails()
		local row = selected
		details.frame:SetShown(row ~= nil)
		details.hint:SetShown(row == nil and #rows > 0)
		if not row then
			return
		end
		details.title:SetText(ClassColoured(row) .. (row.level and Colour(GREY, "  level " .. row.level) or ""))

		local lines = {}
		for _, p in ipairs(row.professions) do
			lines[#lines + 1] = ("%s  %s"):format(p.name, Colour(YELLOW, Skill(p)))
		end
		if #lines == 0 then
			lines[1] = Colour(GREY, "None known. Open each profession window on this character once.")
		end
		details.professions:SetText(Lines(lines))

		lines = {}
		for _, entry in ipairs(row.cooldowns) do
			local left = (entry.cd.readyAt or 0) - now
			lines[#lines + 1] = ("%s  %s"):format(entry.row, left <= 0 and Colour(GREEN, "ready") or ("in " .. C.Span(left)))
		end
		if #lines == 0 then
			lines[1] = Colour(GREY, "None seen. A cooldown shows once it has been used.")
		end
		details.cooldowns:SetText(Lines(lines))

		lines = {}
		local warn = now + C.WarnDays() * 86400
		local box = row.box or {}
		for _, mail in ipairs(row.mails) do
			if mail.expires <= warn then
				local when = mail.expires <= now and Colour(RED, "ran out") or ("in " .. C.Span(mail.expires - now))
				lines[#lines + 1] = ("%s  %s, %s"):format(MailWhat(mail), when, mail.sent and "sent by you" or Fate(mail))
			end
		end
		local head
		if box.source == "read" then
			head = ("%d with items or gold, mailbox read %s ago"):format(#row.mails, C.Span(now - (box.read or now)))
			if (box.hidden or 0) > 0 then
				head = head .. (", %d more not shown by the game"):format(box.hidden)
			end
		elseif box.source == "syndicator" then
			head = ("%d with items (Syndicator's record; mailbox not read with the Journal yet)"):format(#row.mails)
		else
			head = #row.mails > 0 and (#row.mails .. " sent here") or "Mailbox not read yet."
		end
		table.insert(lines, 1, Colour(GREY, head))
		if #lines == 1 and #row.mails > 0 then
			lines[2] = ("None runs out within %d days."):format(C.WarnDays())
		end
		details.mail:SetText(Lines(lines))
		details.bags:SetText(row.slots and ("Bags: %d of %d slots free"):format(row.free, row.slots) or "")
	end

	local list = ns.Table(pane, {
		columns = {
			{ key = "name", label = "Name", width = 150, value = function(r) return r.name end, text = ClassColoured },
			{ key = "level", label = "Level", width = 45, justify = "RIGHT", down = true, value = function(r) return r.level end },
			{ key = "money", label = "Gold", width = 95, justify = "RIGHT", down = true, value = function(r) return r.money end,
				text = function(r) return r.money and ns.Money.Short(r.money) end },
			{ key = "professions", label = "Professions", width = 330, down = true,
				value = function(r) local m = Main(r)[1] return m and m.skill end, text = ProfessionsText },
			{ key = "cooldowns", label = "Cooldowns", width = 110,
				value = function(r) return r.ready > 0 and -r.ready or (r.nextReady and r.nextReady - now) end,
				text = function(r) return CooldownText(r, now) end },
			{ key = "mail", label = "Mail", width = 110, value = function(r) return r.firstSoon end, text = function(r) return MailText(r, now) end },
			{ key = "bags", label = "Bags", width = 70, justify = "RIGHT", value = function(r) return r.free end,
				text = function(r) return r.free and (r.free .. " free") end },
		},
		name = ClassColoured,
		same = function(a, b) return a.first == b.first end,
		select = function(r)
			selected = r
			ShowDetails()
		end,
		empty = function()
			return "No characters yet. Syndicator lists them; without it each shows once it has logged in with the Journal."
		end,
	})
	list.frame:SetPoint("TOPLEFT", 0, 0)
	list.frame:SetPoint("BOTTOMRIGHT", 0, DETAIL_HEIGHT + 24)

	-- The details of the clicked character.
	details = {}
	local frame = CreateFrame("Frame", nil, pane)
	frame:SetPoint("TOPLEFT", list.frame, "BOTTOMLEFT", 0, -4)
	frame:SetPoint("BOTTOMRIGHT", 0, 22)
	details.frame = frame
	local line = frame:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.3)
	line:SetHeight(1)
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	details.title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	details.title:SetPoint("TOPLEFT", 4, -6)
	details.bags = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	details.bags:SetPoint("LEFT", details.title, "RIGHT", 16, 0)

	local function Column(label, x, width)
		local head = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		head:SetPoint("TOPLEFT", x, -26)
		head:SetText(label)
		local text = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		text:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -4)
		text:SetWidth(width)
		text:SetJustifyH("LEFT")
		text:SetJustifyV("TOP")
		text:SetSpacing(2)
		return text
	end
	details.professions = Column("Professions", 4, 200)
	details.cooldowns = Column("Cooldowns", 214, 230)
	details.mail = Column(("Mail running out"), 454, 486)

	local craft = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	craft:SetSize(110, 20)
	craft:SetText("Craft list")
	craft:SetPoint("TOPRIGHT", -114, -2)
	craft:SetScript("OnClick", function()
		if selected then
			ns.Open("gold")
			ns.goldPane.ForCharacter(selected.first, "craft")
		end
	end)
	local sell = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	sell:SetSize(110, 20)
	sell:SetText("Sell list")
	sell:SetPoint("TOPRIGHT", 0, -2)
	sell:SetScript("OnClick", function()
		if selected then
			ns.Open("gold")
			ns.goldPane.ForCharacter(selected.first, "sell")
		end
	end)
	details.craft, details.sell = craft, sell

	details.hint = pane:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	details.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -10)
	details.hint:SetText("Click a character for its professions, cooldowns and mail.")

	totals = pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	totals:SetPoint("BOTTOMLEFT", 6, 4)
	totals:SetJustifyH("LEFT")

	local function Matches(row, text)
		return text == "" or row.name:lower():find(text, 1, true) ~= nil
			or ProfessionsText(row):lower():find(text, 1, true) ~= nil
	end

	local function Show()
		local text = (pane.searchText or ""):lower()
		local shown = {}
		for _, row in ipairs(rows) do
			if Matches(row, text) then
				shown[#shown + 1] = row
			end
		end
		list:SetRows(shown)
		selected = list.selected
		ShowDetails()
		local t = C.Totals(rows)
		local parts = { ("%d characters, %s"):format(#rows, ns.Money.Short(t.money)) }
		parts[#parts + 1] = t.ready > 0 and Colour(GREEN, ("%d cooldown%s ready"):format(t.ready, t.ready == 1 and "" or "s"))
			or "no cooldown ready"
		if t.soon > 0 then
			parts[#parts + 1] = ("%d mail%s run%s out within %d days (%d character%s)"):format(t.soon, t.soon == 1 and "" or "s",
				t.soon == 1 and "s" or "", C.WarnDays(), t.soonChars, t.soonChars == 1 and "" or "s")
		end
		totals:SetText(table.concat(parts, ", "))
	end

	function pane.Refresh()
		now = C.Now()
		rows = C.db and C.Roster(now) or {}
		Show()
	end
	pane.Opened = pane.Refresh
	pane.Search = Show

	-- ShowCharacter selects a character by first name (a Search page's link).
	function pane.ShowCharacter(first)
		pane.searchText = nil
		ns.SearchBox():SetText("")
		Show()
		if list:Reveal(function(r) return r.first == first end) then
			selected = list.selected
			ShowDetails()
		end
	end
	pane.totals, pane.details = totals, details

	-- Cooldowns, mail or a level changed: drawn again while shown.
	C.Changed = function()
		if pane:IsVisible() then
			pane.Refresh()
		end
	end
	pane.Refresh()
end

ns.Tab("characters", Make)
