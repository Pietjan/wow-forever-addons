-- CraftProfit, Waylaid Crates: which crates to fill, and with what, for
-- Merchant's Favor at the least gold. /crates shows or hides the window.
--
-- A Waylaid Crate is filled with any one bundle from its list (CrateData.lua,
-- from the client tables) and becomes a sealed crate; the trade
-- representative (Dokimi, Marcy Baker) gives Merchant's Favor for it.
--
-- One row per crate kind, least gold per Favor first:
--   own      crates of this kind all your characters own (Syndicator)
--   listed   how many were up in Auctionator's last scan
--   crate    its auction price. A crate you own counts at that price too:
--            filling it means not selling it
--   bundle   the cheapest bundle to fill it, each item at its cheapest way as
--            in the list: auction, vendor, or crafted by one of your
--            characters (bolts, bars, parts)
--   Favor    what its sealed crate brings
--   per Favor  (crate + bundle) / Favor
--
-- A crate needs a level to use it, so to fill it (10, 20 for Expert, 35
-- for Artisan). Kinds above this character's level are greyed out at the
-- bottom with the level they need, and cannot be planned.
--
-- Click a row to plan one more crate of that kind, right-click one fewer;
-- "Plan owned" plans every crate you own that this character can fill. Planned crates go into the
-- Materials pane with the crafts: the crates still to buy, and the bundle
-- items, crafted where that is cheaper. Its shopping list holds both.
--
-- Not in the client, so learned in game:
-- - Which sealed crate a crate becomes. Until you fill one, the guess is by
--   the crate's quality: raw goods (white) make the 5/10/15/20 Favor crates,
--   crafted goods (green) the 10/20/30/40 ones. When a crate leaves your
--   bags and a sealed crate arrives, that is kept (per bundle used) and used
--   from then on. Rows on a guess say so.
-- - The Favor itself: wowhead's numbers to start; each turn-in of a sealed
--   crate keeps what your Merchant's Favor went up by.

local ADDON, ns = ...

local FAVOR = 3402 -- Merchant's Favor
local WIDTH, HEIGHT = 800, 520
local ROW = 20
local LIST_TOP, LIST_BOTTOM = 52, 40
local COLUMNS = { -- left edge, width
	name = { 30, 170 },
	own = { 202, 34 },
	listed = { 240, 40 },
	crate = { 284, 66 },
	bundle = { 356, 180 },
	fill = { 540, 66 },
	favor = { 610, 40 },
	per = { 654, 0 },
}

-- Sealed crate's turn-in quest -> the sealed crate (wowhead's quest pages).
local SEALED_QUEST = {
	[91899] = 248765, [91900] = 248766, [91901] = 248767, [91902] = 248768, [91903] = 248769,
	[91904] = 248770, [91905] = 248771, [91906] = 248772, [91907] = 248773,
}

-- Whether this character is high enough to fill the crate.
function ns.CrateUsable(id)
	local level = UnitLevel and UnitLevel("player") or 0
	return level >= (ns.crates[id].level or 0)
end

local window
local buttons = {}
local offset = 0
local list = {}

local function Store()
	local db = ns.db.crates or {}
	ns.db.crates = db
	db.favor = db.favor or {} -- sealed crate -> Favor seen at a turn-in
	db.seen = db.seen or {} -- crate -> { [bundle item] = sealed crate it made }
	return db
end

-- The sealed crate a crate becomes with this bundle, and whether that was seen.
function ns.CrateSealed(id, bundleItem)
	local crate = ns.crates[id]
	local seen = ns.db and ns.db.crates and ns.db.crates.seen[id]
	if seen then
		if seen[bundleItem] then
			return seen[bundleItem], true
		end
		-- Another bundle was seen: take it when every one seen agrees.
		local only
		for _, sealed in pairs(seen) do
			if only and only ~= sealed then
				only = false
				break
			end
			only = only == nil and sealed or only
		end
		if only then
			return only, true
		end
	end
	return crate.sealed, false
end

function ns.SealedFavor(sealed)
	local seen = ns.db and ns.db.crates and ns.db.crates.favor[sealed]
	if seen then
		return seen, true
	end
	return ns.sealedFavor[sealed], false
end

-- One crate kind priced: its bundles each with what they cost and bring,
-- and the cheapest per Favor as row.bundle.
function ns.CrateRow(id)
	local crate = ns.crates[id]
	local m = ns.Market(id)
	local row = { id = id, crate = crate, market = m, price = m.now, owned = ns.Owned(id) or 0, options = {} }
	for _, b in ipairs(crate.bundles) do
		local item, n = b[1], b[2]
		local way = ns.ItemCost(item)
		local sealed, sealedSeen = ns.CrateSealed(id, item)
		local favor, favorSeen = ns.SealedFavor(sealed)
		local option = { id = item, n = n, sealed = sealed, sealedSeen = sealedSeen, favor = favor, favorSeen = favorSeen }
		if way then
			option.unit, option.from, option.maker = way.unit, way.from, way.maker
			option.cost = way.unit * n
			if favor and favor > 0 then
				option.per = ((row.price or 0) + option.cost) / favor
			end
		end
		row.options[#row.options + 1] = option
		if option.per and (not row.bundle or option.per < row.bundle.per) then
			row.bundle = option
		end
	end
	local best = row.bundle
	if best then
		row.favor, row.fill, row.per = best.favor, best.cost, best.per
	end
	-- Can you fill one: your level, and owned or listed at auction.
	row.usable = ns.CrateUsable(id)
	row.available = row.usable and (row.owned > 0 or row.price ~= nil)
	return row
end

local function Better(a, b)
	local x, y = a.available and a.per or nil, b.available and b.per or nil
	if (x ~= nil) ~= (y ~= nil) then
		return x ~= nil
	end
	if x and x ~= y then
		return x < y
	end
	return a.crate.name < b.crate.name
end

function ns.CrateRows()
	ns.FreshPrices()
	local rows = {}
	for id in pairs(ns.crates) do
		rows[#rows + 1] = ns.CrateRow(id)
	end
	table.sort(rows, Better)
	return rows
end

-- Planning --------------------------------------------------------------------------

function ns.CratesPlanned(id)
	return ns.db and ns.db.cratePlan and ns.db.cratePlan[id] or 0
end

function ns.PlanCrate(id, delta)
	if delta > 0 and not ns.CrateUsable(id) then
		return
	end
	ns.db.cratePlan = ns.db.cratePlan or {}
	local count = math.max(0, (ns.db.cratePlan[id] or 0) + delta)
	ns.db.cratePlan[id] = count > 0 and count or nil
	if next(ns.db.cratePlan) == nil then
		ns.db.cratePlan = nil
	end
	ns.PlanChanged()
end

-- Every crate you own, each kind filled with its cheapest bundle.
function ns.PlanOwnedCrates()
	local plan = {}
	for id in pairs(ns.crates) do
		local owned = ns.Owned(id) or 0
		if owned > 0 and ns.CrateUsable(id) then
			plan[id] = owned
		end
	end
	ns.db.cratePlan = next(plan) and plan or nil
	ns.PlanChanged()
end

-- For the Materials pane: { crate = id, count, bundle = { id, n }, favor }
-- per planned kind; the bundle is nil when no bundle has a price.
function ns.PlannedCrates()
	local out = {}
	for id, count in pairs(ns.db.cratePlan or {}) do
		if ns.crates[id] then
			local row = ns.CrateRow(id)
			out[#out + 1] = { crate = id, count = count, bundle = row.bundle, favor = row.favor }
		end
	end
	table.sort(out, function(a, b) return a.crate < b.crate end)
	return out
end

-- Learning what the client does not say ----------------------------------------------

local count = C_Item and C_Item.GetItemCount or GetItemCount

-- Items worth watching in the bags: crates, sealed crates and bundle items.
local watched
local function Watched()
	if watched then
		return watched
	end
	watched = {}
	for id, crate in pairs(ns.crates) do
		watched[id] = true
		watched[crate.sealed] = true
		for _, b in ipairs(crate.bundles) do
			watched[b[1]] = true
		end
	end
	for _, sealed in pairs(SEALED_QUEST) do
		watched[sealed] = true
	end
	return watched
end

local bags -- item -> count in the bags, at the last look
local gone -- a crate that left the bags with no sealed crate yet: { id, counts before, at }
local PAIR = 5 -- seconds a crate leaving and a sealed crate coming may lie apart

local function Counts()
	local now = {}
	for id in pairs(Watched()) do
		now[id] = count(id) or 0
	end
	return now
end

local function Changed(before, now, ids, by)
	local found
	for id in pairs(ids) do
		if now[id] - before[id] == by then
			if found then
				return nil, true -- two at once: not a fill
			end
			found = id
		end
	end
	return found
end

local sealedSet
local function Sealed()
	if not sealedSet then
		sealedSet = {}
		for _, sealed in pairs(SEALED_QUEST) do
			sealedSet[sealed] = true
		end
	end
	return sealedSet
end

-- The bags changed: a crate gone and a sealed crate come (in one update or
-- within a few seconds) is a fill. The bundle is the one of its items that
-- went down by the bundle's amount.
function ns.CratesBagsChanged()
	local now, before = Counts(), bags
	bags = now
	if not before then
		return
	end
	local at = GetTime()
	local crate, many = Changed(before, now, ns.crates, -1)
	local sealed, manySealed = Changed(before, now, Sealed(), 1)
	if many or manySealed then
		gone = nil
		return
	end
	if crate then
		gone = { id = crate, before = before, at = at }
	end
	if gone and at - gone.at > PAIR then
		gone = nil
	end
	if not sealed or not gone then
		return
	end
	local id, counts = gone.id, gone.before
	gone = nil
	local used
	for _, b in ipairs(ns.crates[id].bundles) do
		if counts[b[1]] - now[b[1]] == b[2] then
			used = b[1]
		end
	end
	local seen = Store().seen
	seen[id] = seen[id] or {}
	seen[id][used or 0] = sealed
	ns.Invalidate()
end

local favorBefore -- Merchant's Favor when a sealed crate's quest was shown complete

local function Favor()
	local info = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(FAVOR)
	return info and info.quantity
end

function ns.CratesQuestComplete()
	local quest = GetQuestID and GetQuestID()
	favorBefore = quest and SEALED_QUEST[quest] and { quest = quest, favor = Favor() } or nil
end

-- The quest was handed in: what the Favor went up by, once the game says.
function ns.CratesQuestTurnedIn(quest)
	local before = favorBefore
	favorBefore = nil
	if not before or before.quest ~= quest or not before.favor then
		return
	end
	C_Timer.After(1, function()
		local after = Favor()
		if after and after > before.favor then
			Store().favor[SEALED_QUEST[quest]] = after - before.favor
			ns.Invalidate()
		end
	end)
end

-- The window ---------------------------------------------------------------------------

local function Money(copper)
	return ns.Money(copper)
end

local function ItemName(id)
	return C_Item.GetItemInfo(id) or ("item " .. id)
end

local function Short(name)
	return (name:gsub("^Waylaid Crate: ", ""))
end

local function Way(option)
	if option.from == "craft" then
		return ("craft (%s)"):format(option.maker.who)
	end
	return option.from or ""
end

local function RowTooltip(self)
	local row = self.row
	if not row then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local _, link = C_Item.GetItemInfo(row.id)
	if link then
		GameTooltip:SetHyperlink(link)
	else
		GameTooltip:AddLine(row.crate.name, 1, 1, 1)
	end
	GameTooltip:AddLine(" ")
	local m = row.market
	GameTooltip:AddDoubleLine("Crate at auction", m.now and Money(m.now) or "none listed", 1, 0.82, 0, 1, 1, 1)
	if m.median then
		GameTooltip:AddDoubleLine(("  median of %d day%s"):format(m.days, m.days == 1 and "" or "s"), Money(m.median), 0.6, 0.6, 0.6, 0.6, 0.6, 0.6)
	end
	if m.age and m.age > 0 then
		GameTooltip:AddDoubleLine("  price is", ("%d day%s old"):format(m.age, m.age == 1 and "" or "s"), 0.6, 0.6, 0.6, 1, 0.5, 0.25)
	end
	GameTooltip:AddDoubleLine("You own", row.owned, 1, 0.82, 0, 1, 1, 1)
	if not row.usable then
		GameTooltip:AddLine(("Needs level %d to fill (this character is %d)."):format(row.crate.level, UnitLevel("player")), 1, 0.25, 0.25)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Fill with any one bundle:", 1, 0.82, 0)
	for _, option in ipairs(row.options) do
		local left = ("%s%d x %s"):format(option == row.bundle and "> " or "  ", option.n, ItemName(option.id))
		local right
		if option.cost then
			right = ("%s  |cff999999%s|r"):format(Money(option.cost), Way(option))
			if option.per then
				right = right .. ("  %s/Favor"):format(Money(option.per))
			end
		else
			right = "|cffff8040no price|r"
		end
		GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
	end
	local best = row.bundle or row.options[1]
	if best then
		GameTooltip:AddLine(" ")
		GameTooltip:AddDoubleLine(("Makes %s"):format(ItemName(best.sealed)), best.favor and (best.favor .. " Favor") or "Favor unknown", 1, 0.82, 0, 1, 1, 1)
		if not best.sealedSeen then
			GameTooltip:AddLine("Which sealed crate is a guess by the crate's quality until you fill one.", 1, 0.5, 0.25, true)
		end
		if not best.favorSeen then
			GameTooltip:AddLine("Favor is wowhead's until you hand one in.", 0.6, 0.6, 0.6, true)
		end
	end
	GameTooltip:AddLine(" ")
	if row.usable then
		GameTooltip:AddLine("Click: plan one more crate. Right-click: one fewer.", 0.6, 0.6, 0.6)
	else
		GameTooltip:AddLine("Right-click: one fewer.", 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

local function RowClick(self, button)
	if not self.row then
		return
	end
	ns.PlanCrate(self.row.id, button == "RightButton" and -1 or 1)
end

local function Text(button, column, justify)
	local text = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	local at = COLUMNS[column]
	text:SetPoint("LEFT", at[1], 0)
	if at[2] > 0 then
		text:SetWidth(at[2])
	else
		text:SetPoint("RIGHT", 0, 0)
	end
	text:SetJustifyH(justify or "LEFT")
	text:SetWordWrap(false)
	button[column] = text
end

local function MakeRow(index)
	local button = CreateFrame("Button", nil, window)
	button:SetHeight(ROW)
	button:SetPoint("TOPLEFT", 10, -LIST_TOP - (index - 1) * ROW)
	button:SetPoint("RIGHT", -14, 0)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:SetScript("OnClick", RowClick)
	button:SetScript("OnEnter", RowTooltip)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.12)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(16, 16)
	button.icon:SetPoint("LEFT", 8, 0)
	for _, column in ipairs({ "name", "bundle" }) do
		Text(button, column)
	end
	for _, column in ipairs({ "own", "listed", "crate", "fill", "favor", "per" }) do
		Text(button, column, "RIGHT")
	end
	return button
end

local GREY = "|cff808080"

local function FillRow(button, row)
	button.row = row
	button.icon:SetTexture((C_Item.GetItemIconByID and C_Item.GetItemIconByID(row.id)) or 134400)
	local name = Short(row.crate.name)
	if not row.available then
		name = GREY .. name .. "|r"
	end
	local planned = ns.CratesPlanned(row.id)
	button.name:SetText(planned > 0 and ("|cffffd100%dx|r %s"):format(planned, name) or name)
	button.own:SetText(row.owned > 0 and row.owned or "")
	button.listed:SetText(row.market.listed and tostring(row.market.listed) or "")
	button.crate:SetText(row.price and Money(row.price) or (GREY .. "none|r"))
	local best = row.bundle
	if not row.usable then
		button.bundle:SetText(("|cffff4040needs level %d|r"):format(row.crate.level))
		button.fill:SetText(best and (GREY .. Money(best.cost) .. "|r") or "")
		button.favor:SetText(best and (GREY .. (best.favor or "?") .. "|r") or "")
		button.per:SetText(best and (GREY .. Money(best.per) .. "|r") or "")
	elseif best then
		local guess = best.sealedSeen and "" or "|cffff8040*|r"
		button.bundle:SetText(("%d x %s |cff999999%s|r"):format(best.n, ItemName(best.id), Way(best)))
		button.fill:SetText(Money(best.cost))
		button.favor:SetText((best.favor or "?") .. guess)
		button.per:SetText(row.available and Money(best.per) or (GREY .. Money(best.per) .. "|r"))
	else
		button.bundle:SetText("|cffff8040no bundle has a price|r")
		button.fill:SetText("")
		button.favor:SetText("")
		button.per:SetText("")
	end
	button:Show()
end

local function VisibleRows()
	return math.max(1, math.floor((window:GetHeight() - LIST_TOP - LIST_BOTTOM) / ROW))
end

local function Status()
	if not ns.Ready() then
		return "Needs Auctionator."
	end
	local crates, favor, cost, guessed = 0, 0, 0, 0
	for _, row in ipairs(list) do
		if row.owned > 0 and row.bundle and row.usable then
			crates = crates + row.owned
			favor = favor + row.owned * row.bundle.favor
			cost = cost + row.owned * row.bundle.cost
		end
		if row.bundle and not row.bundle.sealedSeen then
			guessed = guessed + 1
		end
	end
	local text = crates > 0 and ("Your %d crate%s: %d Favor, bundles %s."):format(crates, crates == 1 and "" or "s", favor, Money(cost)) or "You own no Waylaid Crates."
	if guessed > 0 then
		text = text .. (" |cffff8040*|r %d kind%s on a guessed sealed crate."):format(guessed, guessed == 1 and "" or "s")
	end
	return text
end

local function Draw()
	list = ns.Ready() and ns.CrateRows() or {}
	local visible = VisibleRows()
	offset = math.max(0, math.min(offset, #list - visible))
	for index = 1, math.max(visible, #buttons) do
		local row = index <= visible and list[offset + index] or nil
		if row then
			buttons[index] = buttons[index] or MakeRow(index)
			FillRow(buttons[index], row)
		elseif buttons[index] then
			buttons[index].row = nil
			buttons[index]:Hide()
		end
	end
	local track = visible * ROW
	if #list > visible then
		window.thumb:SetHeight(math.max(12, track * visible / #list))
		window.thumb:SetPoint("TOPRIGHT", -6, -LIST_TOP - (track - window.thumb:GetHeight()) * offset / (#list - visible))
		window.thumb:Show()
	else
		window.thumb:Hide()
	end
	window.status:SetText(Status())
end

local function Header(column, label, justify)
	local text = window:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	local at = COLUMNS[column]
	text:SetPoint("TOPLEFT", 10 + at[1], -LIST_TOP + 16)
	if at[2] > 0 then
		text:SetWidth(at[2])
	end
	text:SetJustifyH(justify or "LEFT")
	text:SetText(label)
end

local function Button(label, width, onClick)
	local button = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(label)
	button:SetScript("OnClick", onClick)
	return button
end

local function MakeWindow()
	window = CreateFrame("Frame", "CraftProfitCratesFrame", UIParent, "DefaultPanelTemplate")
	window:SetSize(WIDTH, HEIGHT)
	window:SetFrameStrata("MEDIUM")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:EnableMouse(true)
	window:SetMovable(true)
	if ForeverSnap then ForeverSnap.Register(window) end
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relative, x, y = self:GetPoint(1)
		Store().point = { point, relative, x, y }
	end)
	local at = Store().point
	if type(at) == "table" and at[1] then
		window:SetPoint(at[1], UIParent, at[2], at[3], at[4])
	else
		window:SetPoint("CENTER")
	end
	window:Hide()
	window.TitleContainer.TitleText:SetText("Waylaid Crates")
	if type(UISpecialFrames) == "table" then
		tinsert(UISpecialFrames, "CraftProfitCratesFrame")
	end
	local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 1, 1)

	Header("name", "Crate")
	Header("own", "Own", "RIGHT")
	Header("listed", "Listed", "RIGHT")
	Header("crate", "Crate", "RIGHT")
	Header("bundle", "Cheapest bundle")
	Header("fill", "Bundle", "RIGHT")
	Header("favor", "Favor", "RIGHT")
	Header("per", "Per Favor")

	window.thumb = window:CreateTexture(nil, "ARTWORK")
	window.thumb:SetWidth(4)
	window.thumb:SetColorTexture(1, 0.82, 0, 0.6)

	local materials = Button("Materials", 90, function()
		ns.TogglePlan(window, ns.Money)
	end)
	materials:SetPoint("BOTTOMRIGHT", -12, 8)
	local owned = Button("Plan owned", 96, ns.PlanOwnedCrates)
	owned:SetPoint("RIGHT", materials, "LEFT", -4, 0)
	owned:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Plan every Waylaid Crate your characters own, each with its cheapest bundle. Crafts stay planned.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	owned:SetScript("OnLeave", function() GameTooltip:Hide() end)

	window.status = window:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	window.status:SetPoint("BOTTOMLEFT", 12, 14)
	window.status:SetPoint("RIGHT", owned, "LEFT", -8, 0)
	window.status:SetJustifyH("LEFT")
	window.status:SetWordWrap(false)

	window:EnableMouseWheel(true)
	window:SetScript("OnMouseWheel", function(_, delta)
		offset = offset - delta * 3
		Draw()
	end)
	window:SetScript("OnShow", Draw)
end

function ns.CratesShown()
	return window ~= nil and window:IsShown()
end

-- Prices, plans and bags change what the window shows.
local changed = ns.Changed
function ns.Changed()
	if changed then
		changed()
	end
	if ns.CratesShown() then
		Draw()
	end
end

SLASH_CRAFTPROFITCRATES1 = "/crates"
SlashCmdList.CRAFTPROFITCRATES = function()
	if not ns.db then
		return
	end
	if not window then
		MakeWindow()
	end
	window:SetShown(not window:IsShown())
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("QUEST_COMPLETE")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:SetScript("OnEvent", function(_, event, arg)
	if event == "PLAYER_LOGIN" or event == "BAG_UPDATE_DELAYED" then
		ns.CratesBagsChanged()
	elseif event == "QUEST_COMPLETE" then
		ns.CratesQuestComplete()
	elseif event == "QUEST_TURNED_IN" then
		ns.CratesQuestTurnedIn(arg)
	elseif event == "PLAYER_LEVEL_UP" then
		C_Timer.After(0.5, ns.Invalidate) -- UnitLevel may lag the event
	end
end)
