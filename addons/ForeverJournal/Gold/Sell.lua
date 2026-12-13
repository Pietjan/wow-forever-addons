-- ForeverJournal, Gold: what to sell. For each item, what brings the most
-- for it: disenchanting, smelting, an essence in its other form, the
-- vendor or the auction house; and the list of everything your characters
-- own, best to sell first. Moved from SellAdvice: its Options (the
-- tooltip's verdict, so the list and SellAdvice's tooltip line agree) and
-- SellList's list, without the window (the Gold tab's Sell draws it).
-- What changed:
-- - What your characters own is Owned.lua's (the same stacks SellList read).
-- - The trend note ("low today" under 80 % of the median, "high today" over
--   120 %) is the Journal's verdict for selling now (Prices.Verdict).
-- - Money in the deposit reason is Money.Coins.
--
-- Options:
-- - Vendor: the item's sell price from the client.
-- - Auction: Auctionator's last scanned price, less the house's 5% cut.
--   Not for items that bind on pickup, are quest items, or are bound.
--   And only when it pays: what the stack brings over the next best option
--   has to be more than the deposit, which is lost when it does not sell.
-- - Disenchant: the average materials (SellData.lua) at Auctionator's
--   prices, less the cut. Characters without Disenchant see it too, marked
--   "on an enchanter", unless the item is bound.
-- - Essences: also the auction in their other form, three lesser for one
--   greater and back.
-- - Smelt: an ore smelted and the bars listed, less the other reagents.
--
-- The list: every character's bags, bank and mail, and the warband bank,
-- put together by item, bound and unbound apart. Left out: grey items
-- (always the vendor's), quest items, bags, tools, fishing poles, bound
-- weapons and armour, and items worth nothing.

local ADDON, root = ...
local ns = root.Sell or {}
root.Sell = ns

-- SellData.lua (SellAdvice's generated Data.lua) loads just before this
-- file and puts its tables on the addon's namespace; they are this module's.
ns.disenchant, ns.essences, ns.noDisenchant, ns.tools, ns.smelt =
	root.disenchant, root.essences, root.noDisenchant, root.tools, root.smelt
root.disenchant, root.essences, root.noDisenchant, root.tools, root.smelt = nil, nil, nil, nil, nil

local CUT = 0.95 -- the auction house keeps 5%
local DISENCHANT_SPELL = 13262

local function Money(copper)
	return root.Money.Coins(copper)
end

local IsSecret = issecretvalue or function() return false end


local function Plain(v)
	if v == nil or IsSecret(v) then
		return nil
	end
	return v
end

local function AuctionPrice(link)
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if not api then
		return nil
	end
	local ok, price
	if type(link) == "number" then
		ok, price = pcall(api.GetAuctionPriceByItemID, ADDON, link)
	else
		ok, price = pcall(api.GetAuctionPriceByItemLink, ADDON, link)
	end
	return ok and type(price) == "number" and price > 0 and price or nil
end

local function ItemName(itemID)
	return C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
end

local greaterOf = {}
for lesser, greater in pairs(ns.essences) do
	greaterOf[greater] = lesser
end

-- A disenchanting material's worth: its own price, or what it converts to.
local function MaterialPrice(itemID)
	local own = AuctionPrice(itemID) or 0
	local greater = ns.essences[itemID]
	if greater then
		return math.max(own, (AuctionPrice(greater) or 0) / 3)
	end
	local lesser = greaterOf[itemID]
	if lesser then
		return math.max(own, (AuctionPrice(lesser) or 0) * 3)
	end
	return own
end

-- An essence's other form: its item ID, how many of it `per` of this one
-- make, and the key of the option to list it that way.
local function OtherForm(itemID)
	if ns.essences[itemID] then
		return ns.essences[itemID], 1, 3, "greater"
	elseif greaterOf[itemID] then
		return greaterOf[itemID], 3, 1, "lesser"
	end
end

-- Average worth of disenchanting one item, after the cut, and the
-- materials it was worked out from ({ item ID, average amount, price });
-- nil and why not when there is no value.
-- The best smelting recipe for an item: per one of it, after the cut and
-- less the other reagents bought, and the option to list it that way; nil
-- and why not when no recipe has prices.
local function SmeltValue(itemID)
	local best, why = nil, nil
	for _, recipe in ipairs(ns.smelt[itemID] or {}) do
		local spell, bar, made, per, focus, others = unpack(recipe)
		local barPrice = AuctionPrice(bar)
		local cost, needs, unpriced = 0, {}, nil
		for i = 1, #others, 2 do
			local price = AuctionPrice(others[i])
			if not price then
				unpriced = others[i]
				break
			end
			cost = cost + others[i + 1] * price
			needs[#needs + 1] = { others[i], others[i + 1] / per, price }
		end
		if not barPrice then
			why = why or ("no price for " .. ItemName(bar))
		elseif unpriced then
			why = why or ("no price for " .. ItemName(unpriced))
		else
			local value = math.floor((barPrice * made * CUT - cost) / per)
			if not best or value > best.value then
				best = { key = "smelt", value = value, item = bar, makes = made, per = per, spell = spell, focus = focus or nil, needs = needs }
			end
		end
	end
	if best then
		return best
	end
	return nil, why
end

local function DisenchantValue(itemID, classID, quality, level)
	if ns.noDisenchant[itemID] then
		return nil, "cannot be disenchanted"
	end
	for _, entry in ipairs(ns.disenchant) do
		if entry[1] == classID and entry[2] == quality and level >= entry[3] and level <= entry[4] then
			local total, priced, parts = 0, false, {}
			local gives = entry[5]
			for i = 1, #gives, 2 do
				local price = MaterialPrice(gives[i])
				if price > 0 then
					priced = true
				end
				total = total + gives[i + 1] * price
				parts[#parts + 1] = { gives[i], gives[i + 1], price }
			end
			if not priced then
				return nil, "no material prices scanned", parts
			end
			return math.floor(total * CUT), nil, parts
		end
	end
	return nil, ("no bracket for item level %d"):format(level)
end

local function IsBound(data)
	local guid = data and Plain(data.guid)
	if not guid or not (C_Item.GetItemLocation and C_Item.IsBound) then
		return false
	end
	local ok, bound = pcall(function()
		local location = C_Item.GetItemLocation(guid)
		return location and location:IsValid() and C_Item.IsBound(location)
	end)
	return ok and bound == true
end

-- How many the tooltip is about: the stack in the bag, else one.
local function StackCount(data)
	local guid = data and Plain(data.guid)
	if not guid or not (C_Item.GetItemLocation and C_Item.GetStackCount) then
		return 1
	end
	local ok, count = pcall(function()
		local location = C_Item.GetItemLocation(guid)
		return location and location:IsValid() and C_Item.GetStackCount(location)
	end)
	count = ok and Plain(count)
	return type(count) == "number" and count >= 1 and count or 1
end

-- What listing `count` of an item costs up front, for the longest listing.
-- The game works it out (C_AuctionHouse.CalculateCommodityDeposit answers
-- away from the auction house too). Where it gives nothing, the rule that
-- its answers for a 5 copper item fit: 60% of the vendor price, at least
-- one copper.
local LONGEST = 3
local MIN_DEPOSIT = 1

local function Deposit(itemID, count, sellPrice)
	local calculate = C_AuctionHouse and C_AuctionHouse.CalculateCommodityDeposit
	if calculate and itemID then
		local ok, deposit = pcall(calculate, itemID, LONGEST, count)
		deposit = ok and Plain(deposit)
		if type(deposit) == "number" and deposit > 0 then
			return deposit
		end
	end
	return math.max(MIN_DEPOSIT, math.floor((sellPrice or 0) * count * 0.6))
end

local LABEL = { disenchant = "Disenchant", auction = "Auction", greater = "Convert to greater", lesser = "Convert to lesser", smelt = "Smelt", vendor = "Vendor" }
-- The options that are an auction listing: as it is, in its other form, or
-- smelted.
local LISTING = { auction = true, greater = true, lesser = true, smelt = true }
-- The order the options without a value are listed in.
local KEYS = { "disenchant", "auction", "greater", "lesser", "smelt", "vendor" }

-- An option's name: "Smelt into Dark Iron Bar (Black Forge)" for smelting,
-- else its label.
local function OptionLabel(option)
	if option.key == "smelt" then
		return "Smelt into " .. ItemName(option.item) .. (option.focus and (" (" .. option.focus .. ")") or "")
	end
	return LABEL[option.key]
end

-- Whether this character can do it: false for disenchanting without the
-- spell and smelting without the recipe.
local function CanDo(option)
	if option.key == "disenchant" then
		return IsPlayerSpell and IsPlayerSpell(DISENCHANT_SPELL) or false
	elseif option.key == "smelt" then
		return IsPlayerSpell and IsPlayerSpell(option.spell) or false
	end
	return true
end
-- What an item can bring: options sorted best first ({ key, value }, the
-- value for one item), why the others have no value, the disenchant
-- materials, the item level and how many the tooltip is about. Nil while
-- the item is not cached. `slot` ({ count, bound }) describes a bag slot
-- read from the container instead of from tooltip data.
local function Options(link, data, slot)
	local _, _, quality, level, _, _, _, _, _, _, sellPrice, classID, _, bindType = C_Item.GetItemInfo(link)
	if not quality then
		return nil
	end
	local itemID = C_Item.GetItemInfoInstant(link)
	local options, missing, parts = {}, {}, nil
	if sellPrice and sellPrice > 0 then
		options[#options + 1] = { key = "vendor", value = sellPrice }
	else
		missing.vendor = "cannot be sold"
	end
	-- 1 binds on pickup, 4 is a quest item.
	local bound = bindType == 1 or bindType == 4 or (slot and slot.bound) or IsBound(data)
	if bindType == 1 or bindType == 4 then
		missing.auction = bindType == 1 and "binds on pickup" or "quest item"
	elseif bound then
		missing.auction = "soulbound"
	else
		local price = AuctionPrice(link)
		if price then
			options[#options + 1] = { key = "auction", value = math.floor(price * CUT) }
		else
			missing.auction = Auctionator and "no price scanned" or "Auctionator not loaded"
		end
		-- An essence can be listed in its other form too.
		local other, makes, per, key = OtherForm(itemID)
		if other then
			local otherPrice = AuctionPrice(other)
			if otherPrice then
				options[#options + 1] = { key = key, value = math.floor(otherPrice * makes / per * CUT), item = other, makes = makes, per = per }
			else
				missing[key] = Auctionator and "no price scanned" or "Auctionator not loaded"
			end
		end
		-- Smelted, and the bars listed.
		if ns.smelt[itemID] then
			local smelt, why = SmeltValue(itemID)
			if smelt then
				options[#options + 1] = smelt
			else
				missing.smelt = Auctionator and why or "Auctionator not loaded"
			end
		end
	end
	local canDisenchant = IsPlayerSpell and IsPlayerSpell(DISENCHANT_SPELL)
	if bound and not canDisenchant then
		-- It cannot be sent to an enchanter.
		missing.disenchant = "bound, and you cannot disenchant"
	elseif (classID == 2 or classID == 4) and quality >= 2 and quality <= 4 and itemID then
		local value, why
		value, why, parts = DisenchantValue(itemID, classID, quality, level or 0)
		if value then
			options[#options + 1] = { key = "disenchant", value = value }
		else
			missing.disenchant = why
		end
	else
		missing.disenchant = "not uncommon+ armour or weapon"
	end
	table.sort(options, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		-- Level: an essence or ore stays as it is.
		return a.item == nil and b.item ~= nil
	end)
	-- The auction has to pay for its risk: a listing that does not sell
	-- costs the deposit. It is weighed against the best option that is not
	-- a listing; an essence's two listings do not rule each other out.
	local count = slot and slot.count or StackCount(data)
	local ruledOut = false
	while options[1] and LISTING[options[1].key] do
		local top, other = options[1], nil
		for i = 2, #options do
			if not LISTING[options[i].key] then
				other = options[i]
				break
			end
		end
		local otherValue = other and other.value or 0
		local gain = (top.value - otherValue) * count
		local deposit
		if top.item then
			-- Listed in its other form or smelted: that item's deposit, for
			-- as many as these make.
			local _, _, _, _, _, _, _, _, _, _, otherSell = C_Item.GetItemInfo(top.item)
			deposit = Deposit(top.item, math.max(1, math.floor(count * top.makes / top.per)), otherSell)
		else
			deposit = Deposit(itemID, count, sellPrice)
		end
		if gain > deposit then
			break
		end
		table.remove(options, 1)
		ruledOut = true
		missing[top.key] = ("%s more than %s, deposit %s"):format(Money(gain), otherValue > 0 and LABEL[other.key]:lower() or "nothing", Money(deposit))
	end
	return options, missing, parts, level, count, ruledOut
end

local function NeverJunk(itemID, classID, subclassID, bindType, bound)
	return classID == 12 or bindType == 4 -- quest
		or classID == 1 or classID == 11 -- bags and quivers
		or ns.tools[itemID]
		or (classID == 2 and subclassID == 20) -- fishing pole
		or ((classID == 2 or classID == 4) and bound)
end


-- The list -------------------------------------------------------------------------

local kept = {} -- key -> the row made last time (false: not listed), for items the game has dropped
local asked = {} -- itemID -> true while waiting for the game; false once it answered or had nothing: never asked again
local totals = {} -- advice key -> copper
local waiting = 0
local list = {}

-- The verdict on selling an item at auction now, for a listing option.
local function Trend(itemID)
	local P = root.Prices
	local stats = P.History(itemID)
	local now = P.Now(itemID)
	if not stats or not now then
		return nil
	end
	return { verdict = P.Verdict(stats, now, "sell"), now = now, median = stats.median, days = #stats.lows, trend = stats.priceTrend }
end

local function Owned()
	return root.Owned.Slots()
end

local function Better(a, b)
	if a.value ~= b.value then
		return a.value > b.value
	end
	return a.name < b.name
end

function ns.Build()
	local groups, order = {}, {}
	for _, owned in ipairs(Owned()) do
		local item = owned.item
		if item.itemLink then -- SellList read only stacks with a link
			local bound = item.isBound and true or false
			local key = item.itemID .. (bound and ":bound" or "")
			local group = groups[key]
			if not group then
				group = { key = key, id = item.itemID, link = item.itemLink, bound = bound, count = 0, places = {}, at = {} }
				groups[key] = group
				order[#order + 1] = group
			end
			local count = item.itemCount or 1
			group.count = group.count + count
			local place = owned.where == "warband" and "Warband bank" or (owned.who .. " " .. owned.where)
			if not group.at[place] then
				group.places[#group.places + 1] = place
				group.at[place] = 0
			end
			group.at[place] = group.at[place] + count
		end
	end

	list, totals, waiting = {}, {}, 0
	for _, group in ipairs(order) do
		root.Work.Pause()
		local name, _, quality, _, _, _, _, _, _, icon, _, classID, subclassID, bindType = C_Item.GetItemInfo(group.link)
		local row
		if not name then
			-- Not loaded: ask once, and show what it was last time.
			if asked[group.id] == nil then
				asked[group.id] = true
				if C_Item.RequestLoadItemDataByID then
					C_Item.RequestLoadItemDataByID(group.id)
				end
			end
			row = kept[group.key]
			if row == false then
				row = nil
			elseif row then
				row.count, row.places, row.at = group.count, group.places, group.at
				row.value = row.best.value * group.count
			else
				waiting = waiting + 1
			end
		elseif quality == 0 or NeverJunk(group.id, classID, subclassID, bindType, group.bound) then
			asked[group.id] = false
			kept[group.key] = false
		else
			asked[group.id] = false
			local options, missing = Options(group.link, nil, { count = group.count, bound = group.bound })
			if options and options[1] and options[1].value > 0 then
				local best = options[1]
				local advice = LABEL[best.key]
				if not CanDo(best) then
					advice = advice .. (best.key == "smelt" and " (miner)" or " (enchanter)")
				end
				row = {
					key = group.key, id = group.id, link = group.link, name = name, icon = icon, quality = quality,
					count = group.count, places = group.places, at = group.at, bound = group.bound,
					options = options, missing = missing, best = best, advice = advice,
					value = best.value * group.count,
					trend = LISTING[best.key] and Trend(best.item or group.id) or nil,
				}
			end
			kept[group.key] = row or false
		end
		if row then
			list[#list + 1] = row
			totals[row.best.key] = (totals[row.best.key] or 0) + row.value
		end
	end
	table.sort(list, Better)
	return list, totals, waiting
end


-- The game answered an item: true when it was one the list waits for.
function ns.Answered(id)
	if asked[id] then
		asked[id] = false
		return true
	end
	return false
end

ns.Options, ns.LABEL, ns.KEYS, ns.LISTING = Options, LABEL, KEYS, LISTING
ns.OptionLabel, ns.CanDo, ns.NeverJunk, ns.AuctionPrice = OptionLabel, CanDo, NeverJunk, AuctionPrice
ns.DISENCHANT_SPELL = DISENCHANT_SPELL
