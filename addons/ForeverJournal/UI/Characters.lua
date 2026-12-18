-- ForeverJournal, the Characters tab: every character on the account in one
-- table, and below it the one you click.
--
--   Name  Level  Rested  Gold  Professions  Cooldowns  Mail  Bags
--
-- - Level shows once the character has logged in with the Journal: no
--   other record keeps it.
-- - Rested: the rested pool now, in a share of the level (the game's bar
--   shows up to 150%, Well Rested more), green when full. Worked out from
--   the last read (Characters/Rest.lua).
-- - Professions: the main ones with skill / cap, highest first; cooking,
--   first aid and fishing are in the details.
-- - Cooldowns: how many are ready, else when the next one is.
-- - Mail: how many run out within the warning days, red when the game
--   deletes one of them then.
-- - Bags: free slots in the backpack and bags.
--
-- Click a row: its rested experience, professions, cooldowns and mail below, and buttons that
-- open Gold's Craft or Sell list for just that character. The line at the
-- bottom adds up the account.

local _, ns = ...

local DETAIL_WIDTH = 300 -- the side pane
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

local function Percent(share)
	return ("%d%%"):format(math.floor(share * 100 + 0.5))
end

local function RestText(row)
	local r = row.rest
	if not r or r.top then
		return ""
	end
	return r.full and Colour(GREEN, Percent(r.share)) or Percent(r.share)
end

local function RestLines(row, now)
	local C, r = ns.Chars, row.rest
	if not r then
		return { Colour(GREY, "Not read yet: log in once with the Journal.") }
	end
	local lines = {}
	if r.top then
		lines[1] = "Highest level: no rested experience."
	else
		if r.full then
			lines[1] = Colour(GREEN, ("%s of a level (%d XP), full"):format(Percent(r.share), r.amount))
		else
			lines[1] = ("%s of a level (%d XP), full (%s) in %s"):format(Percent(r.share), r.amount, Percent(r.capShare), C.Span(r.fullAt - now))
		end
		lines[2] = r.resting and "In an inn or city: the full rate." or "Out in the world: a quarter of the rate."
	end
	if r.rank == nil then
		lines[#lines + 1] = Colour(GREY, "Well Rested: rank not read yet.")
	elseif r.rank == 0 then
		lines[#lines + 1] = "Well Rested: not learned."
	else
		local faster, bigger = C.WellRestedBonus(r.rank)
		lines[#lines + 1] = ("Well Rested rank %d: %d%% faster, cap %d%% higher."):format(r.rank, faster, bigger)
	end
	local check = r.check
	if check and not r.top then
		lines[#lines + 1] = Colour(GREY, ("At the last login, %s away: worked out +%d XP, the game had +%d."):format(
			C.Span(check.hours * 3600), check.expected - check.from, check.seen - check.from))
	end
	return lines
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
		details.title:SetText(ClassColoured(row))
		details.bags:SetText(row.level and ("Level %d"):format(row.level) or "")
		details.rested:SetText(table.concat(RestLines(row, now), "\n"))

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
		if row.slots then
			-- An empty font string's GetText is nil in game (seen 2026-12-13).
			local had = details.bags:GetText() or ""
			details.bags:SetText(had .. (had ~= "" and ", " or "") .. ("%d of %d bag slots free"):format(row.free, row.slots))
		end
	end

	local list = ns.Table(pane, {
		columns = {
			{ key = "name", label = "Name", width = 140, value = function(r) return r.name end, text = ClassColoured },
			{ key = "level", label = "Level", width = 40, justify = "RIGHT", down = true, value = function(r) return r.level end },
			{ key = "rested", label = "Rested", width = 50, justify = "RIGHT", down = true,
				value = function(r) return r.rest and not r.rest.top and r.rest.share or nil end, text = RestText },
			{ key = "money", label = "Gold", width = 85, justify = "RIGHT", down = true, value = function(r) return r.money end,
				text = function(r) return r.money and ns.Money.Short(r.money) end },
			{ key = "professions", label = "Professions", width = 150, down = true,
				value = function(r) local m = Main(r)[1] return m and m.skill end, text = ProfessionsText },
			{ key = "cooldowns", label = "Cooldowns", width = 70,
				value = function(r) return r.ready > 0 and -r.ready or (r.nextReady and r.nextReady - now) end,
				text = function(r) return CooldownText(r, now) end },
			{ key = "mail", label = "Mail", width = 70, value = function(r) return r.firstSoon end, text = function(r) return MailText(r, now) end },
			{ key = "bags", label = "Bags", width = 45, justify = "RIGHT", value = function(r) return r.free end,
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
	-- The roster in the left pane; the clicked character in the side pane,
	-- as the character window's: its name and level, then a section each
	-- for rested experience, professions, cooldowns and mail; its lists' buttons in the strip.
	pane.split:SetRight(DETAIL_WIDTH)
	ns.Style.Fill(list.frame, pane.split.left, ns.Style.LIST_TOP)

	details = {}
	local frame = CreateFrame("Frame", nil, pane.split.right)
	frame:SetAllPoints()
	details.frame = frame
	local side = ns.Style.SidePane(frame)
	details.title = side.title
	details.bags = side.subtitle

	local above = side.line
	local function Section(label)
		local bar = ns.Style.Category(frame, label)
		bar:SetPoint("TOP", above, "BOTTOM", 0, -8)
		bar:SetPoint("LEFT", 4, 0)
		bar:SetPoint("RIGHT", -4, 0)
		local text = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		text:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 10, -4)
		text:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
		text:SetJustifyH("LEFT")
		text:SetJustifyV("TOP")
		text:SetSpacing(2)
		above = text
		return text
	end
	details.rested = Section("Rested")
	details.professions = Section("Professions")
	details.cooldowns = Section("Cooldowns")
	details.mail = Section("Mail running out")

	local sell = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	sell:SetSize(110, 22)
	sell:SetText("Sell list")
	ns.Style.InStrip(sell, pane, "RIGHT", 2)
	sell:SetScript("OnClick", function()
		if selected then
			ns.Open("gold")
			ns.goldPane.ForCharacter(selected.first, "sell")
		end
	end)
	local craft = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	craft:SetSize(110, 22)
	craft:SetText("Craft list")
	craft:SetPoint("RIGHT", sell, "LEFT", -6, 0)
	craft:SetScript("OnClick", function()
		if selected then
			ns.Open("gold")
			ns.goldPane.ForCharacter(selected.first, "craft")
		end
	end)
	details.craft, details.sell = craft, sell

	details.hint = pane.split.right:CreateFontString(nil, "ARTWORK", "GameFontDisable")
	details.hint:SetPoint("LEFT", 20, 30)
	details.hint:SetPoint("RIGHT", -20, 30)
	details.hint:SetJustifyH("CENTER")
	details.hint:SetText("Click a character for its rested experience, professions, cooldowns and mail.")

	totals = ns.Style.Status(pane)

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
