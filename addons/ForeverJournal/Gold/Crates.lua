-- ForeverJournal, Gold: Waylaid Crates, which crates to fill, and with
-- what, for Merchant's Favor at the least gold. Moved from CraftProfit's
-- Crates.lua without its window (the Gold tab's Crates draws it); the
-- events are wired in Core.lua.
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
-- A row's + plans one more crate of that kind, its - one fewer; "Plan
-- owned" plans every crate you own that this character can fill. Planned
-- crates go into the plan with the crafts: the crates still to buy, and the
-- bundle items, crafted where that is cheaper. Its shopping list holds both.
--
-- Not in the client, so learned in game:
-- - Which sealed crate a crate becomes. Until you fill one, the guess is by
--   the crate's quality: raw goods (white) make the 5/10/15/20 Favor crates,
--   crafted goods (green) the 10/20/30/40 ones. When a crate leaves your
--   bags and a sealed crate arrives, that is kept (per bundle used) and used
--   from then on. Rows on a guess say so.
-- - The Favor itself: wowhead's numbers to start; each turn-in of a sealed
--   crate keeps what your Merchant's Favor went up by.

local ADDON, root = ...
local ns = root.Gold

local FAVOR = 3402 -- Merchant's Favor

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
		root.Work.Pause()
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

-- For the plan: { crate = id, count, bundle = { id, n }, favor }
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

