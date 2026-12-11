-- The buff bar: what I cast, on whom, and who needs it.
--
--   [icon] Kings -> Belle                 12m    <- Next: the most urgent cast
--   |[icon] Belle  Grom  Thrall           52m    <- one line per class
--   |[icon] Ana  Mira                   2 need
--
-- Every member of the class is named, coloured by their state: red when my
-- blessing is missing, yellow when it runs out within 5 minutes, green when
-- it is fine; out of range, dead or offline names are dimmed. Left-click a
-- line: a Greater Blessing on the class when known and a Symbol of Kings is
-- in the bags, else the normal one on the neediest member in range.
-- Right-click: always the normal one. Each name is a button of its own:
-- a click blesses that player with the normal blessing, also in combat
-- (for a battle res or a soulstone mid-fight). Secure attributes change
-- only out of combat; in combat the lines and names keep their targets and
-- order and only recolour.
local _, ns = ...

local WIDTH, NEXT_HEIGHT, ROW_HEIGHT, GAP = 232, 30, 22, 2
local NAMES_LEFT = 5 + (ROW_HEIGHT - 2) + 4 -- after the icon
local RIGHT_RESERVE = 52 -- room for "2 need" / "58m"
local NAME_PAD = 6

local COLORS = {
	missing = { 1, 0.25, 0.2 },
	low = { 1, 0.82, 0.2 },
	ok = { 0.35, 0.9, 0.35 },
	far = { 0.5, 0.5, 0.5 },
}
local TINT = {
	missing = { 0.55, 0.08, 0.06, 0.55 },
	low = { 0.5, 0.38, 0.05, 0.45 },
	ok = { 0.05, 0.22, 0.05, 0.35 },
}

local bar, nextButton, title
local rows = {}
local pendingLayout = false

local function Hex(c)
	return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
end

function ns.FormatLeft(seconds)
	if not seconds then
		return ""
	end
	if seconds == math.huge then
		return ""
	end
	if seconds >= 60 then
		return string.format("%dm", math.floor(seconds / 60))
	end
	return string.format("%ds", math.max(0, math.floor(seconds)))
end

local function ClassColor(class)
	local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[ns.CLASSES[class]]
	if c then
		return c.r, c.g, c.b
	end
	return 0.8, 0.8, 0.8
end

local function SetCast(button, index, cast)
	if cast and cast.spell and not ns.testMode then
		button:SetAttribute("type" .. index, "spell")
		button:SetAttribute("spell" .. index, cast.spell)
		button:SetAttribute("unit" .. index, cast.unit)
	else
		button:SetAttribute("type" .. index, nil)
		button:SetAttribute("spell" .. index, nil)
		button:SetAttribute("unit" .. index, nil)
	end
end

local function SavePosition()
	local point, _, relPoint, x, y = bar:GetPoint(1)
	ns.db.bar = { point = point, relPoint = relPoint, x = x, y = y }
end

local function MakeIcon(parent, size)
	local icon = parent:CreateTexture(nil, "ARTWORK")
	icon:SetSize(size, size)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	return icon
end

-- Remembers what a click is about to cast, so a successful cast can be
-- counted even when the game hides the aura afterwards.
-- In test mode the buttons have no secure action; this pretends the cast.
local function TestClick(self, mouseButton, down)
	if ns.testMode and not down then
		ns.TestCast(self.casts, mouseButton)
	end
end

local function NoteClick(self, mouseButton)
	local cast
	if self.casts then
		cast = (mouseButton == "RightButton") and self.casts.normal or self.casts.left
	end
	if cast then
		ns.lastClick = { at = GetTime(), cast = cast, class = cast.greater and self.casts.class or nil }
	end
end

-- The mouse wheel on a class line: my blessing for that class, up for the
-- next one I know, down for the previous; with shift, for every class.
-- Sent like the window's wheel, once the wheel settles.
function ns.BarWheel(class, delta, shift)
	local changed = ns.CellWheel({ paladin = ns.me, class = class }, delta, shift, true)
	if changed then
		ns.Update()
	end
	return changed
end

local function RowWheeled(self, delta)
	if self.summary then
		ns.BarWheel(self.summary.class, delta, IsShiftKeyDown())
	end
end

local function RowTooltip(self)
	local s = self.summary
	if not s then
		return
	end
	local now = GetTime()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local r, g, b = ClassColor(s.class)
	GameTooltip:AddLine(ns.CLASSES[s.class]:sub(1, 1) .. ns.CLASSES[s.class]:sub(2):lower(), r, g, b)
	for _, m in ipairs(s.members) do
		local st = ns.State(m, now)
		local c = COLORS[st] or COLORS.far
		local left = m.expires and m.expires > now and ns.FormatLeft(m.expires - now) or "missing"
		local where = m.offline and "offline" or m.dead and "dead" or (not m.near) and "out of range" or ""
		if not m.read then
			where = (where ~= "" and (where .. ", ") or "") .. "not readable now"
		end
		local blessing = ns.SHORT[m.blessing] or "?"
		GameTooltip:AddDoubleLine(m.short .. "  " .. "|cffaaaaaa" .. blessing .. "|r", left .. (where ~= "" and ("  |cff888888" .. where .. "|r") or ""), c[1], c[2], c[3], 1, 1, 1)
	end
	GameTooltip:AddLine(" ")
	if self.casts and self.casts.left then
		GameTooltip:AddLine("Left-click: " .. self.casts.left.spell .. (self.casts.left.greater and "" or (" on " .. ns.FirstName(self.casts.left.name))), 0.8, 0.8, 0.8)
	end
	if self.casts and self.casts.normal then
		GameTooltip:AddLine("Right-click: " .. self.casts.normal.spell .. " on " .. ns.FirstName(self.casts.normal.name), 0.8, 0.8, 0.8)
	end
	if not (self.casts and (self.casts.left or self.casts.normal)) then
		GameTooltip:AddLine("Nobody of this class is in range.", 0.8, 0.8, 0.8)
	end
	GameTooltip:AddLine("Scroll: another blessing for this class. Shift: every class.", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- The colour of a member's name: red missing, yellow running out, green
-- fine; grey when dead; dimmed when I cannot reach them.
function ns.NameColor(m, now)
	if m.dead then
		return Hex(COLORS.far)
	end
	local st = ns.State(m, now)
	local c = COLORS[st] or COLORS.far
	if not m.castable and st ~= "ok" then
		c = { c[1] * 0.55, c[2] * 0.55, c[3] * 0.55 }
	end
	return Hex(c)
end

local function NameTooltip(self)
	local m = self.member
	if not m then
		return
	end
	local now = GetTime()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(m.name, ClassColor(m.class))
	local st = ns.State(m, now)
	local c = COLORS[st] or COLORS.far
	local left = m.expires and m.expires > now and ns.FormatLeft(m.expires - now) or "missing"
	GameTooltip:AddDoubleLine(ns.SHORT[m.blessing] or "?", left, 0.8, 0.8, 0.8, c[1], c[2], c[3])
	if m.dead then
		GameTooltip:AddLine("Dead", 0.6, 0.6, 0.6)
	elseif not m.near then
		GameTooltip:AddLine("Out of range", 0.6, 0.6, 0.6)
	end
	local cast = self.casts and self.casts.left
	if cast then
		GameTooltip:AddLine("Click: " .. cast.spell .. " on " .. m.short .. ", also in combat.", 0.8, 0.8, 0.8, true)
	end
	GameTooltip:Show()
end

local function NameWheeled(self, delta)
	local row = self:GetParent()
	if row and row.summary then
		ns.BarWheel(row.summary.class, delta, IsShiftKeyDown())
	end
end

local function MakeName(row, j)
	local b = CreateFrame("Button", row:GetName() .. "Name" .. j, row, "SecureActionButtonTemplate")
	b:SetHeight(ROW_HEIGHT - 4)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetAttribute("useOnKeyDown", false)
	b:SetFrameLevel(row:GetFrameLevel() + 2)
	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.text:SetPoint("LEFT", NAME_PAD / 2, 0)
	b.text:SetJustifyH("LEFT")
	b.text:SetWordWrap(false)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.15)
	b:SetScript("PreClick", NoteClick)
	b:SetScript("PostClick", TestClick)
	b:SetScript("OnEnter", NameTooltip)
	b:SetScript("OnLeave", GameTooltip_Hide)
	b:EnableMouseWheel(true)
	b:SetScript("OnMouseWheel", NameWheeled)
	b:Hide()
	row.nameButtons[j] = b
	return b
end

-- Out of combat: one button per member, neediest first, as many as fit;
-- the rest as "+N".
local function LayoutNames(row, s)
	local x, avail = NAMES_LEFT, WIDTH - RIGHT_RESERVE
	local shown = 0
	for j, m in ipairs(s.members) do
		local b = row.nameButtons[j] or MakeName(row, j)
		b.text:SetText(m.short)
		local w = b.text:GetStringWidth() + NAME_PAD
		local more = #s.members - j
		if x + w > avail - (more > 0 and 22 or 0) and j > 1 then
			break
		end
		b:ClearAllPoints()
		b:SetPoint("LEFT", row, "LEFT", x, 0)
		b:SetWidth(w)
		b.member = m
		local cast = ns.spellName[m.blessing] and { spell = ns.spellName[m.blessing], unit = m.unit, name = m.name, blessing = m.blessing } or nil
		b.casts = { left = cast, normal = cast }
		SetCast(b, 1, cast)
		SetCast(b, 2, cast)
		b:Show()
		x = x + w
		shown = j
	end
	for j = shown + 1, #row.nameButtons do
		local b = row.nameButtons[j]
		b.member, b.casts = nil, nil
		SetCast(b, 1, nil)
		SetCast(b, 2, nil)
		b:Hide()
	end
	row.names:ClearAllPoints()
	row.names:SetPoint("LEFT", row, "LEFT", x + 2, 0)
	row.names:SetText(shown < #s.members and ("|cffaaaaaa+" .. (#s.members - shown) .. "|r") or "")
end

-- Any time, also in combat: recolour the names on their buttons. A button
-- keeps its member through combat; its colour follows that member's state.
local function ColorNames(row, s, now)
	local byName = {}
	for _, m in ipairs(s.members) do
		byName[m.name] = m
	end
	for _, b in ipairs(row.nameButtons) do
		if b:IsShown() and b.member then
			local m = byName[b.member.name] or b.member
			b.member = m
			b.text:SetText(ns.NameColor(m, now) .. m.short .. "|r")
		end
	end
end

local function MakeRow(i)
	local row = CreateFrame("Button", "BlessingsRow" .. i, bar, "SecureActionButtonTemplate")
	row:SetSize(WIDTH, ROW_HEIGHT)
	row:RegisterForClicks("AnyDown", "AnyUp")
	row:SetAttribute("useOnKeyDown", false)
	row.tint = row:CreateTexture(nil, "BACKGROUND")
	row.tint:SetAllPoints()
	row.tint:SetColorTexture(0, 0, 0, 0.4)
	row.strip = row:CreateTexture(nil, "BORDER")
	row.strip:SetPoint("TOPLEFT")
	row.strip:SetPoint("BOTTOMLEFT")
	row.strip:SetWidth(3)
	row.icon = MakeIcon(row, ROW_HEIGHT - 2)
	row.icon:SetPoint("LEFT", 5, 0)
	row.right = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.right:SetPoint("RIGHT", -5, 0)
	row.right:SetJustifyH("RIGHT")
	-- "+N" after the name buttons when not all fit.
	row.names = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.names:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
	row.nameButtons = {}
	local hl = row:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	row:SetScript("PreClick", NoteClick)
	row:SetScript("PostClick", TestClick)
	row:SetScript("OnEnter", RowTooltip)
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", RowWheeled)
	row:SetScript("OnLeave", GameTooltip_Hide)
	row:Hide()
	rows[i] = row
	return row
end

local function NextTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local cast = self.casts and self.casts.left
	if cast then
		GameTooltip:AddLine(cast.spell, 1, 1, 1)
		GameTooltip:AddLine(cast.greater and ("Every " .. ns.CLASSES[self.casts.class]:lower() .. ", through " .. ns.FirstName(cast.name)) or ("On " .. cast.name), 0.8, 0.8, 0.8)
	else
		GameTooltip:AddLine("Nobody in range needs a blessing of yours.", 0.8, 0.8, 0.8)
	end
	GameTooltip:AddLine("Key binding: Options > Key Bindings > AddOns > Blessings.", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- A borderless background with round corners: the damage meter's own art
-- ("damagemeters-background": black, a soft 6 px edge, round bottom
-- corners), cut into nine pieces. Its top fades out under the meter's
-- header, so the top corners and edge are its bottom ones flipped.
local PANEL_ATLAS, CROP = "damagemeters-background", 12

local function Panel(frame, size)
	local panel = { pieces = {} }
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(PANEL_ATLAS)
	local file = info and (info.file or info.filename)
	if not (file and info.width and info.width > 2 * CROP and info.height > 3 * CROP) then
		-- No such art: a plain square background.
		local t = frame:CreateTexture(nil, "BACKGROUND")
		t:SetAllPoints()
		t:SetColorTexture(1, 1, 1)
		panel.pieces[1] = t
		return panel
	end
	local du = (info.rightTexCoord - info.leftTexCoord) / info.width
	local dv = (info.bottomTexCoord - info.topTexCoord) / info.height
	local u0, u3 = info.leftTexCoord, info.rightTexCoord
	local u1, u2 = u0 + CROP * du, u3 - CROP * du
	local v3 = info.bottomTexCoord
	local v2 = v3 - CROP * dv -- the bottom edge: v2..v3
	local vm = v2 - CROP * dv -- a solid stretch above it, for the sides
	local function Piece(l, r, t, b)
		local tex = frame:CreateTexture(nil, "BACKGROUND")
		tex:SetTexture(file)
		tex:SetTexCoord(l, r, t, b)
		panel.pieces[#panel.pieces + 1] = tex
		return tex
	end
	local tl = Piece(u0, u1, v3, v2)
	tl:SetSize(size, size)
	tl:SetPoint("TOPLEFT")
	local tr = Piece(u2, u3, v3, v2)
	tr:SetSize(size, size)
	tr:SetPoint("TOPRIGHT")
	local bl = Piece(u0, u1, v2, v3)
	bl:SetSize(size, size)
	bl:SetPoint("BOTTOMLEFT")
	local br = Piece(u2, u3, v2, v3)
	br:SetSize(size, size)
	br:SetPoint("BOTTOMRIGHT")
	local top = Piece(u1, u2, v3, v2)
	top:SetPoint("TOPLEFT", tl, "TOPRIGHT")
	top:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
	local bottom = Piece(u1, u2, v2, v3)
	bottom:SetPoint("TOPLEFT", bl, "TOPRIGHT")
	bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
	local left = Piece(u0, u1, vm, v2)
	left:SetPoint("TOPLEFT", tl, "BOTTOMLEFT")
	left:SetPoint("BOTTOMRIGHT", bl, "TOPRIGHT")
	local right = Piece(u2, u3, vm, v2)
	right:SetPoint("TOPLEFT", tr, "BOTTOMLEFT")
	right:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
	local middle = Piece(u1, u2, vm, v2)
	middle:SetPoint("TOPLEFT", tl, "BOTTOMRIGHT")
	middle:SetPoint("BOTTOMRIGHT", br, "TOPLEFT")
	return panel
end

local function TintPanel(panel, r, g, b, a)
	for _, t in ipairs(panel.pieces) do
		t:SetVertexColor(r, g, b)
		t:SetAlpha(a)
	end
end

function ns.CreateBar()
	bar = CreateFrame("Frame", "BlessingsBar", UIParent)
	bar:SetSize(WIDTH + 8, NEXT_HEIGHT + 8)
	bar.panel = Panel(bar, CROP)
	TintPanel(bar.panel, 0, 0, 0, 0.5)
	bar:SetClampedToScreen(true)
	bar:SetMovable(true)
	local pos = ns.db.bar
	if pos and pos.point then
		bar:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
	else
		bar:SetPoint("LEFT", UIParent, "LEFT", 240, 80)
	end

	-- A handle above the bar while it is unlocked.
	title = CreateFrame("Frame", nil, bar)
	title:SetSize(WIDTH + 8, 16)
	title:SetPoint("BOTTOM", bar, "TOP", 0, 2)
	title.panel = Panel(title, CROP / 2)
	TintPanel(title.panel, 0.2, 0.4, 0.8, 0.7)
	title.text = title:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title.text:SetPoint("CENTER")
	title.text:SetText("Blessings: drag to move, right-click to lock")
	title:EnableMouse(true)
	title:RegisterForDrag("LeftButton")
	title:SetScript("OnDragStart", function()
		if not InCombatLockdown() then
			bar:StartMoving()
		end
	end)
	title:SetScript("OnDragStop", function()
		bar:StopMovingOrSizing()
		SavePosition()
	end)
	title:SetScript("OnMouseUp", function(_, mouseButton)
		if mouseButton == "RightButton" then
			ns.SetLocked(true)
		end
	end)

	nextButton = CreateFrame("Button", "BlessingsNext", bar, "SecureActionButtonTemplate")
	nextButton:SetSize(WIDTH, NEXT_HEIGHT)
	nextButton:SetPoint("TOP", bar, "TOP", 0, -4)
	nextButton:RegisterForClicks("AnyDown", "AnyUp")
	nextButton:SetAttribute("useOnKeyDown", false)
	nextButton.tint = nextButton:CreateTexture(nil, "BACKGROUND")
	nextButton.tint:SetAllPoints()
	nextButton.tint:SetColorTexture(0, 0, 0, 0.4)
	nextButton.icon = MakeIcon(nextButton, NEXT_HEIGHT - 4)
	nextButton.icon:SetPoint("LEFT", 3, 0)
	nextButton.right = nextButton:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	nextButton.right:SetPoint("RIGHT", -6, 0)
	nextButton.text = nextButton:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	nextButton.text:SetPoint("LEFT", nextButton.icon, "RIGHT", 6, 0)
	nextButton.text:SetPoint("RIGHT", nextButton.right, "LEFT", -4, 0)
	nextButton.text:SetJustifyH("LEFT")
	nextButton.text:SetWordWrap(false)
	local hl = nextButton:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	nextButton:SetScript("PreClick", NoteClick)
	nextButton:SetScript("PostClick", TestClick)
	nextButton:SetScript("OnEnter", NextTooltip)
	nextButton:SetScript("OnLeave", GameTooltip_Hide)

	for i = 1, ns.NUM_CLASSES do
		MakeRow(i)
	end
	ns.SetLocked(ns.db.locked)
end

function ns.SetLocked(locked)
	ns.db.locked = locked and true or false
	ns.RefreshTitle()
end

-- The handle shows while unlocked, and always in test mode, saying so.
function ns.RefreshTitle()
	if not title then
		return
	end
	title:SetShown(ns.testMode or not ns.db.locked)
	title.text:SetText(ns.testMode and "Blessings TEST: clicks pretend; /bless test ends it" or "Blessings: drag to move, right-click to lock")
	TintPanel(title.panel, ns.testMode and 0.7 or 0.2, ns.testMode and 0.45 or 0.4, ns.testMode and 0.1 or 0.8, 0.7)
end


function ns.ResetBar()
	if not bar or InCombatLockdown() then
		return
	end
	ns.db.bar = nil
	bar:ClearAllPoints()
	bar:SetPoint("LEFT", UIParent, "LEFT", 240, 80)
end

function ns.RightText(s, now)
	if s.need > 0 then
		return Hex(s.missing > 0 and COLORS.missing or COLORS.low) .. s.need .. " need|r"
	end
	if s.soonest then
		return ns.FormatLeft(s.soonest - now)
	end
	return (s.dead or 0) > 0 and (Hex(COLORS.far) .. "dead|r") or ""
end

local function Worst(s)
	if s.missing > 0 then
		return "missing"
	elseif s.need > 0 then
		return "low"
	end
	return "ok"
end

-- Redraws the bar from the summaries; moves secure attributes and the set
-- of shown lines only out of combat.
function ns.DrawBar(summaries, nextCast, nextIsGreater, nextSummary, now)
	if not bar then
		return
	end
	-- Only in a group: alone there is nobody to coordinate with.
	local shown = ns.testMode or (ns.isPaladin and not ns.db.hidden and IsInGroup())
	if not InCombatLockdown() then
		bar:SetShown(shown)
	end
	if not shown then
		return
	end
	local secure = not InCombatLockdown()

	-- Next.
	if nextCast then
		local b = nextCast.blessing
		nextButton.icon:SetTexture(nextIsGreater and ns.greaterIcon[b] or ns.icon[b])
		local who = nextIsGreater and ("all " .. ns.CLASSES[nextSummary.class]:lower() .. "s") or ns.FirstName(nextCast.name)
		nextButton.text:SetText((ns.SHORT[b] or "?") .. " |cffffffff-> " .. who .. "|r")
		local st = Worst(nextSummary)
		nextButton.tint:SetColorTexture(unpack(TINT[st]))
		nextButton.right:SetText(ns.RightText(nextSummary, now))
	else
		nextButton.icon:SetTexture(ns.icon[3] or 135995)
		nextButton.text:SetText("|cff66dd66All blessed|r")
		nextButton.tint:SetColorTexture(0, 0, 0, 0.4)
		local soonest
		for _, s in ipairs(summaries) do
			if s.soonest and (not soonest or s.soonest < soonest) then
				soonest = s.soonest
			end
		end
		nextButton.right:SetText(soonest and ns.FormatLeft(soonest - now) or "")
	end
	if secure then
		local cast = nextCast and { spell = nextCast.spell, unit = nextCast.unit, name = nextCast.name, blessing = nextCast.blessing, greater = nextIsGreater } or nil
		nextButton.casts = { left = cast, normal = cast, class = nextSummary and nextSummary.class }
		SetCast(nextButton, 1, cast)
		SetCast(nextButton, 2, cast)
	end

	-- Lines.
	local count = 0
	if secure then
		for i, s in ipairs(summaries) do
			local row = rows[i]
			row.summary = s
			local left
			if s.greater then
				left = { spell = s.greater.spell, unit = s.greater.unit, name = s.greater.name, blessing = s.greater.blessing, greater = true }
			else
				left = s.normal
			end
			row.casts = { left = left, normal = s.normal, class = s.class }
			SetCast(row, 1, left)
			SetCast(row, 2, s.normal)
			LayoutNames(row, s)
			row:ClearAllPoints()
			row:SetPoint("TOP", nextButton, "BOTTOM", 0, -GAP - (i - 1) * (ROW_HEIGHT + GAP))
			row:Show()
			count = i
		end
		for i = count + 1, #rows do
			rows[i].summary = nil
			for _, b in ipairs(rows[i].nameButtons) do
				b.member, b.casts = nil, nil
				SetCast(b, 1, nil)
				SetCast(b, 2, nil)
			end
			rows[i]:Hide()
		end
		bar:SetHeight(8 + NEXT_HEIGHT + count * (ROW_HEIGHT + GAP))
		pendingLayout = false
	else
		-- In combat: recolour the lines that are already there.
		for _, row in ipairs(rows) do
			local fresh
			if row.summary then
				for _, s in ipairs(summaries) do
					if s.class == row.summary.class then
						fresh = s
					end
				end
				row.summary = fresh or row.summary
			end
		end
		pendingLayout = true
	end
	for _, row in ipairs(rows) do
		local s = row.summary
		if s and row:IsShown() then
			local r, g, b = ClassColor(s.class)
			row.strip:SetColorTexture(r, g, b, 1)
			row.icon:SetTexture((s.greater and ns.greaterIcon[s.blessing]) or ns.icon[s.blessing])
			ColorNames(row, s, now)
			row.right:SetText(ns.RightText(s, now))
			row.tint:SetColorTexture(unpack(TINT[Worst(s)]))
		end
	end
	if GameTooltip:IsShown() then
		local owner = GameTooltip:GetOwner()
		for _, row in ipairs(rows) do
			if owner == row then
				RowTooltip(row)
			end
			for _, b in ipairs(row.nameButtons) do
				if owner == b then
					NameTooltip(b)
				end
			end
		end
	end
end

function ns.LayoutPending()
	return pendingLayout
end
