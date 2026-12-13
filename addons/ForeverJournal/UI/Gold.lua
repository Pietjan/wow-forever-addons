-- ForeverJournal, the Gold tab: what was CraftProfit's window, /farm,
-- /crates and SellAdvice's /sell list, as four sub-tabs over one table, and
-- the plan (what was CraftProfit's plan pane) fixed on the right, where it
-- stays whichever sub-tab is shown.
--
--   Craft    recipes of your characters, most profit first. Known, Could
--            learn (a trainer would teach it now) or All; one profession
--            or all. The header search box filters by name.
--   Farm     goods to gather and sell, most per item first; up to your
--            level or all
--   Crates   Waylaid Crates, least gold per Favor first; "Plan owned"
--            plans every crate your characters own
--   Sell     what your characters own that is worth selling, and how
--
-- Craft and Sell can be narrowed to one character from the Characters tab
-- (pane.ForCharacter): its recipes, or what it holds and what that is
-- worth. A button by the status line shows the name and clears it.
--
-- Every column sorts; + and - (or the row's right-click menu) plan crafts
-- and crates. Lists are made a few milliseconds a frame (Work.lua), so the
-- window never stalls while one is made.

local _, ns = ...

local PLAN_WIDTH = 300
local PLAN_TOP = 120 -- the side pane's title and the summary, over the plan's list
local GREY = "|cff999999"

local Money, Short = ns.Money.Coins, ns.Money.Short

local function Signed(copper)
	if not copper then
		return nil
	end
	return (copper >= 0 and "|cff40c040" or "|cffff4040") .. Short(copper) .. "|r"
end

local function ItemName(id)
	local name = C_Item.GetItemInfo(id)
	return name or ("item " .. id)
end

local function ItemLink(id)
	local _, link = C_Item.GetItemInfo(id)
	return link
end

local function Percent(value)
	return value and ns.ItemTooltip.Percent(value) or nil
end

local function VerdictText(verdict)
	if verdict == "vendor" then
		return "Vendor"
	end
	local words, colour = ns.ItemTooltip.Verdict(verdict)
	if not words then
		return nil
	end
	return ("|cff%02x%02x%02x%s|r"):format(colour[1] * 255, colour[2] * 255, colour[3] * 255, words)
end

local function Matches(text, name)
	return text == "" or (name or ""):lower():find(text, 1, true) ~= nil
end

-- Tooltips ----------------------------------------------------------------------

local function Line(tooltip, left, right)
	tooltip:AddDoubleLine(left, right, 0.6, 0.6, 0.6, 1, 1, 1)
end

local function CraftTooltip(owner, row)
	local G = ns.Gold
	local tooltip = ns.ItemTooltip.Begin(owner, row.recipe.item, row.item and row.item.link)
	tooltip:AddLine(" ")
	tooltip:AddLine(("%s, known by %s"):format(row.profession, table.concat(row.who, ", ")), 0.6, 0.6, 0.6, true)
	local learnCost
	if row.train then
		learnCost = row.train.cost
		tooltip:AddLine(("Trainer: skill %d%s"):format(row.train.skill, learnCost and learnCost > 0 and (", " .. Money(learnCost)) or ""), 0.6, 0.6, 0.6)
	elseif row.pattern then
		local pattern = row.pattern
		learnCost = pattern.cost
		local from = pattern.vendor and ("%s%s"):format(pattern.vendor, pattern.limited and ", limited stock" or "") or pattern.from
		tooltip:AddLine(("%s: skill %d, %s (%s)"):format(ItemName(pattern.item), pattern.skill, Money(learnCost), from), 0.6, 0.6, 0.6)
	end
	if learnCost and learnCost > 0 and row.profit and row.profit > 0 then
		local crafts = math.ceil(learnCost / row.profit)
		tooltip:AddLine(("Pays back after %d craft%s"):format(crafts, crafts == 1 and "" or "s"), 0.25, 0.75, 0.25)
	end
	tooltip:AddLine(" ")
	for _, part in ipairs(row.parts) do
		local from = part.from == "craft" and ("craft (%s)"):format(part.maker.who) or part.from
		local right = part.unit and ("%s  %s%s|r"):format(Money(part.unit * part.n), GREY, from) or "|cffff8040no price|r"
		tooltip:AddDoubleLine(("%d x %s"):format(part.n, ItemName(part.id)), right, 1, 1, 1, 1, 1, 1)
	end
	tooltip:AddLine(" ")
	if row.value then
		local makes = row.makes == 1 and "" or (" (makes %g)"):format(row.makes)
		Line(tooltip, "Brings after the 5% cut" .. makes, Money(row.value))
	end
	Line(tooltip, "Materials", Money(row.cost))
	if row.profit then
		Line(tooltip, "Profit", Signed(row.profit))
	end
	ns.ItemTooltip.Add(tooltip, row.recipe.item, "sell", { craft = true })
	tooltip:Show()
	return G
end

local function FarmTooltip(owner, row)
	local tooltip = ns.ItemTooltip.Begin(owner, row.id)
	tooltip:AddLine(" ")
	Line(tooltip, "Brings one, after the 5% cut", Money(row.auction))
	Line(tooltip, "Vendor pays", Money(row.vendor or 0))
	if row.supplyTrend then
		Line(tooltip, "Supply, this week on last", Percent(row.supplyTrend))
	else
		tooltip:AddLine(("No trend: each week needs %d days of prices."):format(ns.Prices.WEEK_DAYS), 0.6, 0.6, 0.6)
	end
	ns.ItemTooltip.Add(tooltip, row.id, "sell")
	tooltip:Show()
end

local function Way(option)
	if option.from == "craft" then
		return ("craft (%s)"):format(option.maker.who)
	end
	return option.from or ""
end

local function CrateTooltip(owner, row)
	local tooltip = ns.ItemTooltip.Begin(owner, row.id)
	tooltip:AddLine(" ")
	if not row.usable then
		tooltip:AddLine(("Needs level %d to fill (this character is %d)."):format(row.crate.level, UnitLevel("player")), 1, 0.25, 0.25)
	end
	tooltip:AddLine("Fill with any one bundle:", 1, 0.82, 0)
	for _, option in ipairs(row.options) do
		local left = ("%s%d x %s"):format(option == row.bundle and "> " or "  ", option.n, ItemName(option.id))
		local right = "|cffff8040no price|r"
		if option.cost then
			right = ("%s  %s%s|r"):format(Money(option.cost), GREY, Way(option))
			if option.per then
				right = right .. ("  %s/Favor"):format(Money(option.per))
			end
		end
		tooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
	end
	local best = row.bundle or row.options[1]
	if best then
		tooltip:AddLine(" ")
		Line(tooltip, ("Makes %s"):format(ItemName(best.sealed)), best.favor and (best.favor .. " Favor") or "Favor unknown")
		if not best.sealedSeen then
			tooltip:AddLine("Which sealed crate is a guess by the crate's quality until you fill one.", 1, 0.5, 0.25, true)
		end
		if not best.favorSeen then
			tooltip:AddLine("Favor is wowhead's until you hand one in.", 0.6, 0.6, 0.6, true)
		end
	end
	ns.ItemTooltip.Add(tooltip, row.id, "buy", { crates = true })
	tooltip:Show()
end

local function SellTooltip(owner, row)
	local S = ns.Sell
	local tooltip = ns.ItemTooltip.Begin(owner, row.id, row.link)
	tooltip:AddLine(" ")
	tooltip:AddLine(("All %d%s"):format(row.count, row.bound and ", bound" or ""), 1, 0.82, 0)
	for i, option in ipairs(row.options) do
		local colour = i == 1 and "|cff40c040" or "|cffffffff"
		tooltip:AddDoubleLine(colour .. S.OptionLabel(option) .. "|r", Money(option.value * row.count), 1, 1, 1, 1, 1, 1)
	end
	for _, key in ipairs(S.KEYS) do
		if row.missing[key] then
			Line(tooltip, S.LABEL[key], row.missing[key])
		end
	end
	tooltip:AddLine(" ")
	for _, place in ipairs(row.places) do
		tooltip:AddDoubleLine(place, row.at[place], 1, 1, 1, 1, 1, 1)
	end
	ns.ItemTooltip.Add(tooltip, row.id, "sell", { sell = true, own = true })
	tooltip:Show()
end

-- The four lists ------------------------------------------------------------------

local SUBS = {}

SUBS[1] = {
	key = "craft", label = "Craft", job = function() return ns.Gold.Collect() end,
	keep = function(row, text, pane)
		local profession = ns.db.gold.profession
		return Matches(text, row.name) and (profession == nil or row.profession == profession)
	end,
	spec = {
		columns = {
			{ key = "name", label = "Item", width = 200, value = function(r) return r.name end },
			{ key = "profit", label = "Profit", width = 80, justify = "RIGHT", down = true, value = function(r) return r.profit end, text = function(r) return Signed(r.profit) end },
			{ key = "value", label = "Brings", width = 75, justify = "RIGHT", down = true, value = function(r) return r.value end, text = function(r) return r.value and Short(r.value) end },
			{ key = "cost", label = "Materials", width = 75, justify = "RIGHT", down = true, value = function(r) return r.cost end, text = function(r) return Short(r.cost) end },
			{ key = "listed", label = "Listed", width = 50, justify = "RIGHT", down = true, value = function(r) return r.market and r.market.listed end },
			{ key = "who", label = "Known by", width = 110, value = function(r) return table.concat(r.who, ", ") end,
				text = function(r) return r.missing and ("|cffff8040no price: %s|r"):format(ItemName(r.missing)) or table.concat(r.who, ", ") end },
		},
		icon = function(r) return r.icon end,
		name = function(r) return r.name end,
		link = function(r) return r.item and r.item.link or ItemLink(r.recipe.item) end,
		tooltip = CraftTooltip,
		dim = function(r) return not r.learned or r.profit == nil end,
		same = function(a, b) return a.id == b.id end,
		plan = {
			count = function(r) return ns.Gold.Planned(r.id) end,
			add = function(r, d) ns.Gold.Plan(r.id, d) end,
		},
		empty = function()
			if not ns.Gold.Ready() then
				return "Auctionator is not loaded: there are no prices."
			end
			return "No recipes. Open a profession window on each character once, so the Journal knows its recipes."
		end,
	},
}

SUBS[2] = {
	key = "farm", label = "Farm", job = function() return ns.Gold.FarmRows(ns.db.gold.farmAll) end,
	keep = function(row, text) return Matches(text, row.name) end,
	spec = {
		columns = {
			{ key = "name", label = "Item", width = 200, value = function(r) return r.name end },
			{ key = "each", label = "Each", width = 75, justify = "RIGHT", down = true, value = function(r) return r.each end, text = function(r) return Short(r.each) end },
			{ key = "median", label = "Usual", width = 75, justify = "RIGHT", down = true, value = function(r) return r.median end, text = function(r) return Short(r.median) end },
			{ key = "listed", label = "Listed", width = 50, justify = "RIGHT", down = true, value = function(r) return r.listed end },
			{ key = "trend", label = "Week", width = 55, justify = "RIGHT", down = true, value = function(r) return r.priceTrend end, text = function(r) return Percent(r.priceTrend) end },
			{ key = "level", label = "Level", width = 45, justify = "RIGHT", value = function(r) return r.level end },
			{ key = "verdict", label = "Now", width = 110, value = function(r) return r.verdict and (r.verdict == "vendor" and "Vendor" or ns.Prices.WORDS[r.verdict]) end, text = function(r) return VerdictText(r.verdict) end },
		},
		icon = function(r) return C_Item.GetItemIconByID(r.id) end,
		name = function(r) return r.name end,
		link = function(r) return ItemLink(r.id) end,
		tooltip = FarmTooltip,
		same = function(a, b) return a.id == b.id end,
		empty = function() return "No goods with at least six days of prices. Scan the auction house with Auctionator now and then." end,
	},
}

SUBS[3] = {
	key = "crates", label = "Crates", job = function() return ns.Gold.CrateRows() end,
	keep = function(row, text) return Matches(text, row.crate.name) end,
	spec = {
		columns = {
			{ key = "name", label = "Crate", width = 200, value = function(r) return r.crate.name end },
			{ key = "per", label = "Per Favor", width = 75, justify = "RIGHT", value = function(r) return r.available and r.per or nil end, text = function(r) return r.per and Short(r.per) end },
			{ key = "favor", label = "Favor", width = 45, justify = "RIGHT", down = true, value = function(r) return r.favor end },
			{ key = "fill", label = "Fill", width = 75, justify = "RIGHT", value = function(r) return r.fill end, text = function(r) return r.fill and Short(r.fill) end },
			{ key = "price", label = "Crate", width = 75, justify = "RIGHT", value = function(r) return r.price end, text = function(r) return r.price and Short(r.price) or (GREY .. "none|r") end },
			{ key = "owned", label = "Own", width = 40, justify = "RIGHT", down = true, value = function(r) return r.owned end },
			{ key = "level", label = "Level", width = 45, justify = "RIGHT", value = function(r) return r.crate.level end },
		},
		icon = function(r) return C_Item.GetItemIconByID(r.id) end,
		name = function(r) return (r.crate.name:gsub("^Waylaid Crate: ", "")) end,
		link = function(r) return ItemLink(r.id) end,
		tooltip = CrateTooltip,
		dim = function(r) return not r.available end,
		same = function(a, b) return a.id == b.id end,
		plan = {
			count = function(r) return ns.Gold.CratesPlanned(r.id) end,
			add = function(r, d) ns.Gold.PlanCrate(r.id, d) end,
			can = function(r) return r.usable end,
		},
		empty = function() return "No crates." end,
	},
}

SUBS[4] = {
	key = "sell", label = "Sell", job = function() return ns.Sell.Build() end,
	keep = function(row, text) return Matches(text, row.name) end,
	spec = {
		columns = {
			{ key = "name", label = "Item", width = 200, value = function(r) return r.name end },
			{ key = "count", label = "Count", width = 45, justify = "RIGHT", down = true, value = function(r) return r.count end },
			{ key = "advice", label = "Best", width = 130, value = function(r) return r.advice end },
			{ key = "value", label = "Worth", width = 75, justify = "RIGHT", down = true, value = function(r) return r.value end, text = function(r) return Short(r.value) end },
			{ key = "verdict", label = "Now", width = 110, value = function(r) return r.trend and r.trend.verdict and ns.Prices.WORDS[r.trend.verdict] end, text = function(r) return VerdictText(r.trend and r.trend.verdict) end },
		},
		icon = function(r) return r.icon end,
		name = function(r) return r.name end,
		link = function(r) return r.link end,
		tooltip = SellTooltip,
		same = function(a, b) return a.key == b.key end,
		empty = function() return "Nothing worth selling, or Syndicator has not seen your bags yet." end,
	},
}

-- The plan ------------------------------------------------------------------------

local function MakePlan(pane)
	local G = ns.Gold
	-- The side pane; its buttons in the strip under it.
	local plan = pane.split.right
	local side = ns.Style.SidePane(plan)
	side.title:SetText("Plan")
	plan.side = side

	plan.summary = plan:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	side.Below(plan.summary, 6)
	plan.summary:SetJustifyH("LEFT")
	plan.summary:SetSpacing(2)

	plan.list = ns.Table(plan, {
		columns = {
			{ key = "name", label = "Material", width = 130, value = function(m) return ItemName(m.id) end },
			{ key = "need", label = "Need", width = 40, justify = "RIGHT", down = true, value = function(m) return m.need end },
			{ key = "have", label = "Have", width = 40, justify = "RIGHT", down = true, value = function(m) return m.have end },
			{ key = "spend", label = "Buy", width = 70, justify = "RIGHT", down = true, value = function(m) return m.spend end,
				text = function(m)
					if m.from == "craft" then
						return m.crafts > 0 and ("craft %dx"):format(m.crafts) or (GREY .. "have|r")
					end
					if m.buy == 0 then
						return GREY .. "have|r"
					end
					return m.spend and Short(m.spend) or "|cffff8040no price|r"
				end },
		},
		icon = function(m) return C_Item.GetItemIconByID(m.id) end,
		name = function(m) return ItemName(m.id) end,
		link = function(m) return ItemLink(m.id) end,
		tooltip = function(owner, m)
			local tooltip = ns.ItemTooltip.Begin(owner, m.id)
			if m.from == "craft" then
				tooltip:AddLine(" ")
				tooltip:AddLine(("Craft %d (%s), you have %d"):format(m.crafts, m.maker.who, m.have), 1, 0.82, 0)
			elseif m.buy > 0 then
				tooltip:AddLine(" ")
				tooltip:AddLine(("Buy %d from %s, you have %d"):format(m.buy, m.from or "?", m.have), 1, 0.82, 0)
			end
			ns.ItemTooltip.Add(tooltip, m.id, "buy", { craft = true })
			tooltip:Show()
		end,
		dim = function(m) return (m.from == "craft" and m.crafts == 0) or (m.from ~= "craft" and m.buy == 0) end,
		same = function(a, b) return a.id == b.id end,
		empty = function() return "Nothing planned. Plan crafts, crates and gear from the auction house with + in the lists." end,
	})
	ns.Style.Fill(plan.list.frame, plan, PLAN_TOP)

	local clear = CreateFrame("Button", nil, plan, "UIPanelButtonTemplate")
	clear:SetSize(80, 22)
	ns.Style.InStrip(clear, pane, "RIGHT", 2)
	clear:SetText("Clear")
	clear:SetScript("OnClick", G.ClearPlan)
	local shop = CreateFrame("Button", nil, plan, "UIPanelButtonTemplate")
	shop:SetSize(130, 22)
	shop:SetPoint("RIGHT", clear, "LEFT", -6, 0)
	shop:SetText("Shopping list")
	shop:SetScript("OnClick", function()
		local _, text = G.ShoppingList()
		print("|cffffd100Journal|r: " .. text)
	end)

	function plan.Fill(list, total)
		local lines = {}
		if total.crafts > 0 then
			lines[#lines + 1] = ("%d craft%s, profit %s%s"):format(total.crafts, total.crafts == 1 and "" or "s", Signed(total.profit),
				total.unpriced > 0 and (" (%d not priced)"):format(total.unpriced) or "")
		end
		if total.crates > 0 then
			lines[#lines + 1] = ("%d crate%s, %d Favor%s"):format(total.crates, total.crates == 1 and "" or "s", total.favor,
				total.unfilled > 0 and (" (%d not priced)"):format(total.unfilled) or "")
		end
		if total.gear > 0 then
			lines[#lines + 1] = ("%d piece%s of gear"):format(total.gear, total.gear == 1 and "" or "s")
		end
		if total.spend > 0 then
			lines[#lines + 1] = ("Spend %s%s"):format(Money(total.spend), total.vendor > 0 and (" (%s at vendors)"):format(Short(total.vendor)) or "")
		end
		plan.summary:SetText(table.concat(lines, "\n"))
		plan.list:SetRows(list)
		local any = #list > 0
		shop:SetEnabled(any)
		clear:SetEnabled(any)
	end
	return plan
end

-- The tab -------------------------------------------------------------------------

local function Make(pane)
	ns.goldPane = pane
	local G = ns.Gold
	local db = ns.db.gold
	local current, built, total = nil, {}, {}
	local stale = false

	local status = ns.Style.Status(pane)

	-- The lists in the left pane, the plan in the side pane.
	local listInset = pane.split.left

	local plan = MakePlan(pane)

	-- One character's recipes or things only, set from the Characters tab;
	-- not kept over a reload.
	local only
	local onlyButton = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
	onlyButton:SetHeight(20)
	ns.Style.InStrip(onlyButton, pane, "LEFT", 2)
	onlyButton:Hide()

	-- Does a row belong to the character? Craft: it knows the recipe; under
	-- Could learn and All also when a trainer or pattern would teach it.
	-- Sell: some of it is in its bags, bank or mail.
	local function Mine(sub, row)
		if not only then
			return true
		end
		if sub.key == "craft" then
			local known = (db.show or "known") == "known"
			for _, who in ipairs(row.who or {}) do
				if who == only then
					return true
				elseif not known and (who:find(only .. " (learn at", 1, true) == 1 or who:find(only .. " (pattern", 1, true) == 1) then
					return true
				end
			end
			return false
		elseif sub.key == "sell" then
			for _, place in ipairs(row.places or {}) do
				if place:find(only .. " ", 1, true) == 1 then
					return true
				end
			end
			return false
		end
		return true
	end

	-- What of a Sell row the character holds, and what that brings.
	local function Held(row)
		local n = 0
		for place, count in pairs(row.at or {}) do
			if place:find(only .. " ", 1, true) == 1 then
				n = n + count
			end
		end
		return n, row.count > 0 and math.floor(row.value * n / row.count) or 0
	end

	local function Folded()
		return ns.db.window.planFolded
	end

	-- Rows shown: the built list, through the search box and the filters.
	local wanted -- a recipe to select once Craft is shown (ShowRecipe)
	local function Show()
		local sub = current
		local text = (pane.searchText or ""):lower()
		local rows = {}
		for _, row in ipairs(built[sub.key] or {}) do
			if sub.keep(row, text, pane) and Mine(sub, row) then
				rows[#rows + 1] = row
			end
		end
		sub.table:SetRows(rows)
		if wanted and sub.key == "craft" then
			local id = wanted
			wanted = nil
			if not sub.table:Reveal(function(r) return r.id == id end) then
				status:SetText("That recipe's item binds when picked up: it is not listed.")
				return
			end
		end
		local narrowed = only and (sub.key == "craft" or sub.key == "sell")
		onlyButton:SetShown(narrowed and true or false)
		status:ClearAllPoints()
		if narrowed then
			status:SetPoint("LEFT", onlyButton, "RIGHT", 8, 0)
		else
			status:SetPoint("LEFT", pane, "BOTTOMLEFT", 6, ns.Style.STRIP_Y)
		end
		local note
		if sub.key == "sell" and total.sell and only then
			local worth = 0
			for _, row in ipairs(rows) do
				local _, value = Held(row)
				worth = worth + value
			end
			note = ("%d items, %s's worth %s"):format(#rows, only, Money(worth))
		elseif sub.key == "sell" and total.sell then
			local worth = 0
			for _, v in pairs(total.sell.totals) do worth = worth + v end
			note = ("%d items, worth %s"):format(#rows, Money(worth))
			if total.sell.waiting > 0 then
				note = note .. (" (%d still loading)"):format(total.sell.waiting)
			end
		else
			note = ("%d shown"):format(#rows)
		end
		status:SetText(note)
	end

	local function Build()
		local sub = current
		status:SetText("Working...")
		ns.Work.Start("gold", sub.job, function(list, totals, waiting)
			built[sub.key] = list or {}
			if sub.key == "sell" then
				total.sell = { totals = totals or {}, waiting = waiting or 0 }
			end
			if current == sub then
				Show()
			end
		end)
	end

	local function BuildPlan()
		ns.Work.Start("plan", function() return G.Materials() end, plan.Fill)
	end

	-- The controls each list has over it.
	local controls = {}
	local function Control(key, frame)
		controls[key] = controls[key] or {}
		table.insert(controls[key], frame)
		frame:Hide()
		return frame
	end

	local labels = {}
	for i, sub in ipairs(SUBS) do
		labels[i] = sub.label
		sub.spec.room = ns.Style.FOLD_ROOM -- the fold arrow over the names' right end
		sub.table = ns.Table(pane, sub.spec)
		-- The column names' line level with the plan's title line.
		ns.Style.Fill(sub.table.frame, listInset, ns.Style.LIST_TOP)
		sub.table.frame:Hide()
	end
	local tabs = ns.Style.SubTabs(pane, labels, function(i) pane.SelectSub(SUBS[i].key) end)
	-- The list's controls in the band, after the sub-tabs.
	local function AfterTabs(frame)
		frame:SetPoint("LEFT", tabs[#tabs], "RIGHT", 14, 0)
	end

	-- Craft: which recipes, which profession.
	local show = Control("craft", CreateFrame("DropdownButton", nil, pane, "WowStyle1DropdownTemplate"))
	show:SetWidth(120)
	AfterTabs(show)
	local SHOW = { { "known", "Known" }, { "learnable", "Could learn" }, { "all", "All recipes" } }
	show:SetupMenu(function(_, root)
		for _, entry in ipairs(SHOW) do
			root:CreateRadio(entry[2], function() return db.show == entry[1] end, function()
				db.show = entry[1]
				G.Invalidate()
			end)
		end
	end)
	local profession = Control("craft", CreateFrame("DropdownButton", nil, pane, "WowStyle1DropdownTemplate"))
	profession:SetWidth(140)
	profession:SetPoint("LEFT", show, "RIGHT", 8, 0)
	profession:SetupMenu(function(_, root)
		root:CreateRadio("All professions", function() return db.profession == nil end, function()
			db.profession = nil
			Show()
		end)
		local seen, names = {}, {}
		for _, row in ipairs(built.craft or {}) do
			if not seen[row.profession] then
				seen[row.profession] = true
				names[#names + 1] = row.profession
			end
		end
		table.sort(names)
		for _, name in ipairs(names) do
			root:CreateRadio(name, function() return db.profession == name end, function()
				db.profession = name
				Show()
			end)
		end
	end)

	-- Farm: up to your level, or all.
	local farm = Control("farm", CreateFrame("DropdownButton", nil, pane, "WowStyle1DropdownTemplate"))
	farm:SetWidth(150)
	AfterTabs(farm)
	farm:SetupMenu(function(_, root)
		root:CreateRadio("Up to my level", function() return not db.farmAll end, function()
			db.farmAll = nil
			Build()
		end)
		root:CreateRadio("All levels", function() return db.farmAll end, function()
			db.farmAll = true
			Build()
		end)
	end)

	-- Crates: plan every crate owned.
	local owned = Control("crates", CreateFrame("Button", nil, pane, "UIPanelButtonTemplate"))
	owned:SetSize(110, 22)
	AfterTabs(owned)
	owned:SetText("Plan owned")
	owned:SetScript("OnClick", G.PlanOwnedCrates)

	-- Fold the plan away, for a wider list: the side pane's arrow.
	local function Layout()
		pane.split:SetRight(not Folded() and PLAN_WIDTH or nil)
	end
	local function ToggleFold()
		ns.db.window.planFolded = not Folded() or nil
		Layout()
		if not Folded() then
			BuildPlan()
		end
	end
	ns.Style.Fold(pane.split, ToggleFold)
	Layout()

	function pane.SelectSub(key)
		for i, sub in ipairs(SUBS) do
			local on = sub.key == key
			if on then
				current = sub
				PanelTemplates_SetTab(pane, i)
			end
			sub.table.frame:SetShown(on)
			for _, frame in ipairs(controls[sub.key] or {}) do
				frame:SetShown(on)
			end
		end
		ns.db.window.sub = current.key
		if built[current.key] then
			Show()
		else
			Build()
		end
	end

	function pane.Search()
		Show()
	end

	-- ShowRecipe shows Craft with that recipe selected (a Search page's
	-- link): the text and the character and profession filters let go of,
	-- so it is in the list.
	function pane.ShowRecipe(id)
		wanted = id
		pane.searchText = nil
		ns.SearchBox():SetText("")
		only = nil
		ns.db.gold.profession = nil
		if not current or current.key ~= "craft" then
			pane.SelectSub("craft")
		elseif built.craft then
			Show()
		end
	end

	-- ShowPlan unfolds the plan (the auction house's Journal button).
	function pane.ShowPlan()
		if Folded() then
			ToggleFold()
		end
	end

	-- ShowProfession shows Craft for one profession (by the name the game
	-- gives it; nil for all), everyone's (a profession window's Journal
	-- button).
	function pane.ShowProfession(name)
		ns.db.gold.profession = name
		pane.searchText = nil
		ns.SearchBox():SetText("")
		only = nil
		if not current or current.key ~= "craft" then
			pane.SelectSub("craft")
		elseif built.craft then
			Show()
		end
	end

	-- Craft or Sell for one character (its first name), or nil for all.
	function pane.ForCharacter(name, key)
		only = name
		if name then
			onlyButton:SetText(("Only %s  |cffff4040x|r"):format(name))
			onlyButton:SetWidth(onlyButton:GetTextWidth() + 24)
		end
		if key and key ~= (current and current.key) then
			pane.SelectSub(key)
		elseif current and built[current.key] then
			Show()
		end
	end
	onlyButton:SetScript("OnClick", function() pane.ForCharacter(nil) end)
	onlyButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(("Craft and Sell show only %s's recipes and things."):format(only or ""), 1, 1, 1, true)
		GameTooltip:AddLine("Click to show every character's again.", 0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	onlyButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- Something changed (prices, bags, the plan, a new recipe): made again.
	function pane.Refresh()
		built = {}
		total = {}
		Build()
		if not Folded() then
			BuildPlan()
		end
	end

	function pane.Opened()
		if stale then
			stale = false
			pane.Refresh()
		end
	end

	-- Prices, bags or recipes changed: made again now if shown, else when
	-- next opened.
	G.Changed = function()
		if pane:IsVisible() then
			pane.Refresh()
		else
			stale = true
		end
	end
	-- Only the plan changed: the plan made again, the list drawn again for
	-- its counts.
	G.PlanChanged = function()
		if not pane:IsVisible() then
			stale = true -- planned from another tab (Gear): made again on opening
			return
		end
		if current and built[current.key] then
			current.table:Draw()
		end
		if not Folded() then
			BuildPlan()
		end
	end
	local start = ns.db.window.sub
	pane.SelectSub(start == "farm" and "farm" or start == "crates" and "crates" or start == "sell" and "sell" or "craft")
	if not Folded() then
		BuildPlan()
	end
end

ns.Tab("gold", Make)
