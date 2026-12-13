-- ForeverJournal, the item tooltip: one set of lines about an item, the
-- same wherever the Journal shows that item. Each old window had its own
-- (CraftProfit's rows, /farm, /crates, /sell), and none showed what the
-- others knew. In the game's own tooltip (bags, links) they come with Alt
-- held, after the sell line's workings (Gold/SellMarks.lua) and the
-- upgrade line's (Gear/Arrow.lua); there the sell section is left out, as
-- the sell line's workings say it.
--
-- After the game's tooltip and what the row itself is about, in order:
--   Price   Auctionator's price now, the usual price (the median of the
--           kept daily lows) and over how many days, this week against
--           last, and the verdict, for buying or for selling (Prices.lua)
--   Sell    what brings the most for one: disenchant, smelt, vendor or
--           auction (Gold/Sell.lua)
--   Craft   recipes of your characters that make it, with their profit
--   Crates  the Waylaid Crates it fills, and how many fill one
--   Own     how many your characters own, by character
-- A section with nothing to say is left out; a row leaves out the section
-- it is already about.

local _, ns = ...

local ItemTooltip = {}
ns.ItemTooltip = ItemTooltip

local GOLD = { 1, 0.82, 0 }
local GREY = { 0.6, 0.6, 0.6 }
local WHITE = { 1, 1, 1 }
local GREEN = { 0.25, 0.75, 0.25 }
local RED = { 1, 0.3, 0.25 }

local function Money(copper)
	return ns.Money.Coins(copper)
end

local function Pair(tooltip, left, right, lc, rc)
	lc, rc = lc or GREY, rc or WHITE
	tooltip:AddDoubleLine(left, right, lc[1], lc[2], lc[3], rc[1], rc[2], rc[3])
end

-- "+12%" or "-8%".
function ItemTooltip.Percent(value)
	return ("%+d%%"):format(math.floor(value * 100 + (value >= 0 and 0.5 or -0.5)))
end

local VERDICT_COLOUR = { good = GREEN, sell = GREEN, dear = RED, wait = RED, usual = WHITE }

-- The verdict as words with its colour, e.g. "Good time to sell".
function ItemTooltip.Verdict(verdict)
	if not verdict then
		return nil
	end
	return ns.Prices.WORDS[verdict], VERDICT_COLOUR[verdict] or WHITE
end

local function Price(tooltip, id, side)
	local P = ns.Prices
	local now, stats, age = P.Now(id), P.History(id), P.Age(id)
	if not now and not stats then
		return false
	end
	Pair(tooltip, "Auction now", now and (Money(now) .. (age and age > 0 and ("  |cffff8040%d day%s old|r"):format(age, age == 1 and "" or "s") or "")) or "none", GOLD)
	if stats then
		Pair(tooltip, ("  usual, %d day%s"):format(#stats.lows, #stats.lows == 1 and "" or "s"), Money(stats.median))
		if stats.priceTrend then
			local t = stats.priceTrend
			Pair(tooltip, "  this week on last", ItemTooltip.Percent(t), GREY, t >= 0.1 and GREEN or t <= -0.1 and RED or WHITE)
		end
		if stats.listedLast then
			Pair(tooltip, "  listed in the last scan", stats.listedLast)
		end
		local verdict = now and P.Verdict(stats, now, side)
		local words, colour = ItemTooltip.Verdict(verdict)
		if words then
			tooltip:AddLine((side == "sell" and "Selling now: " or "Buying now: ") .. words, colour[1], colour[2], colour[3])
		end
	end
	return true
end

local function Sell(tooltip, id)
	local S = ns.Sell
	local _, link = C_Item.GetItemInfo(id)
	if not link or not S then
		return false
	end
	local options = S.Options(link, nil, { count = 1 })
	local best = options and options[1]
	if not best then
		return false
	end
	local label = S.OptionLabel(best)
	if not S.CanDo(best) then
		label = label .. (best.key == "smelt" and " (on a miner)" or " (on an enchanter)")
	end
	Pair(tooltip, "Best for one: " .. label, Money(best.value), GOLD)
	return true
end

local function Craft(tooltip, id)
	local G = ns.Gold
	local any = false
	for _, row in ipairs(G and G.rows or {}) do
		if row.recipe and row.recipe.item == id and row.learned then
			local right = row.profit and ((row.profit >= 0 and "|cff40c040" or "|cffff4040-") .. Money(row.profit) .. "|r profit") or "no price"
			Pair(tooltip, "Craft (" .. table.concat(row.who, ", ") .. ")", right, GOLD)
			any = true
		end
	end
	return any
end

local function Crates(tooltip, id)
	local G = ns.Gold
	local any = false
	for crateID, crate in pairs(G and G.crates or {}) do
		for _, bundle in ipairs(crate.bundles) do
			if bundle[1] == id then
				Pair(tooltip, "Fills " .. crate.name:gsub("^Waylaid Crate: ", ""), bundle[2] .. " for one", GOLD)
				any = true
			end
		end
	end
	return any
end

local function Own(tooltip, id)
	local total, who = ns.Owned.Count(id)
	if not total or total == 0 then
		return false
	end
	local names = {}
	for name, n in pairs(who) do
		names[#names + 1] = ("%s %d"):format(name, n)
	end
	table.sort(names)
	Pair(tooltip, "You own " .. total, table.concat(names, ", "), GOLD)
	return true
end

local SECTIONS = {
	{ "price", Price }, { "sell", Sell }, { "craft", Craft }, { "crates", Crates }, { "own", Own },
}

-- The sections about item id, after a blank line, leaving out those named
-- in skip ({ sell = true }). side: "buy" or "sell", for the price verdict.
function ItemTooltip.Add(tooltip, id, side, skip)
	if not id then
		return
	end
	local first = true
	for _, section in ipairs(SECTIONS) do
		if not (skip and skip[section[1]]) then
			local mark = tooltip:NumLines()
			if first then
				tooltip:AddLine(" ")
			end
			local added = section[2](tooltip, id, side or "sell")
			if added then
				first = false
			elseif first and tooltip:NumLines() > mark then
				-- Nothing came after the blank line: it stays, harmless, but
				-- the next section must not add another.
				first = false
			end
		end
	end
end

-- The game's tooltip for an item, at owner. While the Journal makes it,
-- the game tooltip's own Alt sections (Login) stay out: the Journal adds
-- its own after.
local making = false
function ItemTooltip.Begin(owner, id, link)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	link = link or (id and select(2, C_Item.GetItemInfo(id)))
	making = true
	if link then
		GameTooltip:SetHyperlink(link)
	elseif id then
		GameTooltip:SetHyperlink("item:" .. id)
	end
	making = false
	return GameTooltip
end

local IsSecret = issecretvalue or function() return false end

-- The sections for the game's own item tooltip, with Alt held.
function ItemTooltip.AddGame(tooltip, data)
	if making or tooltip ~= GameTooltip or not (IsAltKeyDown and IsAltKeyDown()) then
		return
	end
	local id = data and data.id
	if type(id) ~= "number" or IsSecret(id) then
		return
	end
	ItemTooltip.Add(tooltip, id, "sell", { sell = true })
end

-- At login (Core.lua): into the game's item tooltip.
function ItemTooltip.Login()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			pcall(ItemTooltip.AddGame, tooltip, data)
		end)
	end
end
