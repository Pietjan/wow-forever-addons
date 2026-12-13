-- ForeverJournal, Gold: the plan. The crafts and Waylaid Crates you mean
-- to make and fill, and the materials to buy for them. Moved from
-- CraftProfit's Plan.lua without its pane (the Gold tab draws the plan);
-- what changed: what you own comes from Owned.lua, and the shopping list
-- is Auctionator's "ForeverJournal".
--
-- One line per material, most to spend first:
--   need    for every planned craft together
--   have    what all your characters own (bags, bank, mail, the warband
--           bank); none counted without Syndicator
--   buy     need less have
--   each    the cheapest way to get one, as in the list: auction or vendor
--
-- Make or buy: a material one of your characters can craft for less than
-- it costs to buy is crafted ("craft 3 (Belle)", after what you own), and
-- its own materials are listed in turn; Buy is empty on such a line. The
-- shopping list then holds the materials for it, not the material itself.

local ADDON, root = ...
local ns = root.Gold

local LIST_NAME = "ForeverJournal"

function ns.Planned(id)
	return ns.db and ns.db.plan and ns.db.plan[id] or 0
end

local function FindRecipe(id)
	local found
	ns.EachBook(function(_, _, entry)
		found = found or entry.recipes and entry.recipes[id]
	end)
	return found
end

-- How many of an item all your characters own (Owned.lua), or nil without
-- Syndicator. CraftProfit asked Syndicator's GetInventoryInfoByItemID; the
-- count is the same (for every item owned, checked on real data by scripts/foreverjournal-gold-test.lua).
function ns.Owned(itemID)
	return (root.Owned.Count(itemID))
end

function ns.Materials()
	local need, way = {}, {} -- itemID -> how many; itemID -> its cheapest way (ns.ItemCost)
	local total = { crafts = 0, profit = 0, unpriced = 0, spend = 0, vendor = 0, crates = 0, favor = 0, unfilled = 0, gear = 0 }
	local function Need(id, amount, slotWay)
		need[id] = (need[id] or 0) + amount
		if way[id] == nil then
			way[id] = slotWay or ns.ItemCost(id) or false
		end
	end
	for id, count in pairs(ns.db.plan or {}) do
		root.Work.Pause()
		local recipe = FindRecipe(id)
		if recipe then
			total.crafts = total.crafts + count
			local row = ns.Evaluate(recipe)
			if row.profit then
				total.profit = total.profit + row.profit * count
			else
				total.unpriced = total.unpriced + count
			end
			for i, slot in ipairs(recipe.reagents) do
				Need(row.parts[i].id, slot.n * count)
			end
		end
	end

	-- Planned Waylaid Crates (Crates.lua): the crates, and each one's cheapest bundle.
	for _, planned in ipairs(ns.PlannedCrates and ns.PlannedCrates() or {}) do
		total.crates = total.crates + planned.count
		Need(planned.crate, planned.count)
		if planned.bundle then
			total.favor = total.favor + planned.favor * planned.count
			Need(planned.bundle.id, planned.bundle.n * planned.count)
		else
			total.unfilled = total.unfilled + planned.count
		end
	end

	-- Gear to buy, planned from the Gear tab's auction house list.
	for id, count in pairs(ns.db.gearPlan or {}) do
		total.gear = total.gear + count
		Need(id, count)
	end

	-- Materials to craft, each after every material that uses it: its depth
	-- is the longest chain of crafted materials above it.
	local depth = {}
	local function Walk(id, d, path)
		if path[id] or (depth[id] or -1) >= d then
			return
		end
		depth[id] = d
		local w = way[id]
		if w == nil then
			w = ns.ItemCost(id) or false
			way[id] = w
		end
		if w and w.from == "craft" then
			path[id] = true
			for _, slot in ipairs(w.maker.recipe.reagents) do
				local _, _, which = ns.UnitCost(slot.ids)
				Walk(which, d + 1, path)
			end
			path[id] = nil
		end
	end
	for id in pairs(need) do
		Walk(id, 0, {})
	end
	local crafted = {}
	for id, d in pairs(depth) do
		if way[id] and way[id].from == "craft" then
			crafted[#crafted + 1] = id
		end
	end
	table.sort(crafted, function(a, b)
		if depth[a] ~= depth[b] then
			return depth[a] < depth[b]
		end
		return a < b
	end)
	local have, make = {}, {}
	for _, id in ipairs(crafted) do
		if need[id] then
			have[id] = ns.Owned(id) or 0
			local recipe = way[id].maker.recipe
			local missing = math.max(0, need[id] - have[id])
			local crafts = math.ceil(missing / ((recipe.min + recipe.max) / 2))
			make[id] = crafts
			for _, slot in ipairs(recipe.reagents) do
				if crafts > 0 then
					local _, _, which = ns.UnitCost(slot.ids)
					Need(which, slot.n * crafts)
				end
			end
		end
	end

	local list = {}
	for id, amount in pairs(need) do
		local w = way[id] or nil
		local material = { id = id, need = amount, unit = w and w.unit, from = w and w.from, maker = w and w.maker, depth = depth[id] or 0 }
		material.have = have[id] or ns.Owned(id) or 0
		material.market = ns.Market(id)
		if material.from == "craft" then
			material.crafts = make[id] or 0
			material.buy = 0
		else
			material.buy = math.max(0, amount - material.have)
			if material.unit then
				material.spend = material.buy * material.unit
				total.spend = total.spend + material.spend
				if material.from == "vendor" then
					total.vendor = total.vendor + material.spend
				end
			end
		end
		local m = material.market
		material.ratio = material.from == "auction" and m.now and m.median and m.median > 0 and m.now / m.median or nil
		list[#list + 1] = material
	end
	-- Crafted materials first, in the order they are made (deepest first),
	-- then what to buy, most to spend first.
	table.sort(list, function(a, b)
		local ca, cb = a.from == "craft", b.from == "craft"
		if ca ~= cb then
			return ca
		end
		if ca and a.depth ~= b.depth then
			return a.depth > b.depth
		end
		local x, y = a.spend or -1, b.spend or -1
		if x ~= y then
			return x > y
		end
		return a.id < b.id
	end)
	return list, total
end

-- Auctionator's shopping list ----------------------------------------------------

function ns.ShoppingList()
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if not api or not api.CreateShoppingList or not api.ConvertToSearchString then
		return nil, "Auctionator has no shopping list API."
	end
	local terms, unnamed = {}, 0
	for _, material in ipairs((ns.Materials())) do
		if material.buy > 0 and material.from == "auction" then
			local name = C_Item.GetItemInfo(material.id)
			if name then
				local ok, term = pcall(api.ConvertToSearchString, ADDON, { searchString = name, isExact = true, quantity = material.buy })
				if ok and type(term) == "string" then
					terms[#terms + 1] = term
				end
			else
				unnamed = unnamed + 1
			end
		end
	end
	if #terms == 0 then
		return nil, unnamed > 0 and "Item names not loaded yet; try again." or "Nothing to buy at auction."
	end
	local ok = pcall(api.CreateShoppingList, ADDON, LIST_NAME, terms)
	if not ok then
		return nil, "Auctionator would not make the list."
	end
	local text = ("Shopping list \"%s\": %d material%s."):format(LIST_NAME, #terms, #terms == 1 and "" or "s")
	if unnamed > 0 then
		text = text .. (" %d not loaded, left out."):format(unnamed)
	end
	return #terms, text
end

function ns.Plan(id, delta)
	ns.db.plan = ns.db.plan or {}
	local count = math.max(0, (ns.db.plan[id] or 0) + delta)
	ns.db.plan[id] = count > 0 and count or nil
	if next(ns.db.plan) == nil then
		ns.db.plan = nil
	end
	ns.PlanChanged()
end

-- Clear empties the plan, crafts and crates.
-- Gear planned to buy (the Gear tab, auction house list).
function ns.GearPlanned(id)
	return ns.db and ns.db.gearPlan and ns.db.gearPlan[id] or 0
end

function ns.PlanGear(id, delta)
	ns.db.gearPlan = ns.db.gearPlan or {}
	local count = math.max(0, (ns.db.gearPlan[id] or 0) + delta)
	ns.db.gearPlan[id] = count > 0 and count or nil
	if next(ns.db.gearPlan) == nil then
		ns.db.gearPlan = nil
	end
	ns.PlanChanged()
end

function ns.ClearPlan()
	ns.db.plan, ns.db.cratePlan, ns.db.gearPlan = nil, nil, nil
	ns.PlanChanged()
end

function ns.PlanChanged()
	if ns.Changed then
		ns.Changed()
	end
end
