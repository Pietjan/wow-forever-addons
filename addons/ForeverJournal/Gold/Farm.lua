-- ForeverJournal, Gold: the farm list, raw goods worth gathering or looting
-- to sell, most per item first. Moved from CraftProfit's Farm.lua without
-- its window (the Gold tab's Farm draws it). What changed:
-- - The history is Prices.lua's, read the same way (same median, week
--   trends and listed counts; checked on real data).
-- - Each is Prices.SellEach: the lower of Auctionator's last seen price
--   and the median, less the cut. /farm took the newest day's lowest price
--   instead of the last seen one; they differ when a day had more than one
--   scan.
-- - "rising" and "falling" are gone: the week trend shows as a number with
--   an arrow, and the verdict is the Journal's one word for a price, for
--   selling (Prices.Verdict): a good time to sell, or wait.
--
-- The goods: CraftData.lua's farmable list (trade goods no recipe makes:
-- cloth, leather and hides, ore and stone, meat and fish, herbs,
-- elementals), each with at least MIN_DAYS days of Auctionator's price
-- history. What sells is not known (Auctionator keeps asking prices, not
-- sales), so demand is read from the history:
--   each     what one brings at auction, or the vendor price when that is more
--   listed   how many were up in the newest scan
--   price    this week against last week (Prices.History's priceTrend)
--   supply   the same weeks: how many were listed a day
--   verdict  "vendor" when the vendor pays more, else the price now ranked
--            among the kept days, for selling

local _, root = ...
local ns = root.Gold

local MIN_DAYS = 6 -- days with a price before a good is listed at all
local ABOVE = 10 -- "My level": item levels above yours still listed

-- One farmable good, or nil with too little history.
function ns.FarmRow(id, info)
	local P = root.Prices
	local stats = P.History(id)
	if not stats or #stats.lows < MIN_DAYS then
		return nil
	end
	local kind, level, sell, quality, name = info[1], info[2], info[3], info[4], info[5]
	local row = {
		id = id, name = name, kind = kind, level = level, quality = quality, vendor = sell,
		median = stats.median, listed = stats.listedLast, days = #stats.lows,
		auction = P.SellEach(id) or stats.median * P.CUT,
		priceTrend = stats.priceTrend, supplyTrend = stats.supplyTrend,
	}
	row.each = math.max(row.auction, sell or 0)
	if sell and sell > row.auction then
		row.verdict = "vendor"
	else
		row.verdict = P.Verdict(stats, P.Now(id) or stats.last, "sell")
	end
	return row
end

-- Every good worth listing, most per item first: all, or those up to ABOVE
-- item levels over the character's level.
function ns.FarmRows(all)
	local list = {}
	local cap = (UnitLevel and UnitLevel("player") or 60) + ABOVE
	for id, info in pairs(ns.farmable or {}) do
		root.Work.Pause()
		if all or info[2] <= cap then
			local row = ns.FarmRow(id, info)
			if row then
				list[#list + 1] = row
			end
		end
	end
	table.sort(list, function(a, b)
		if a.each ~= b.each then
			return a.each > b.each
		end
		return a.name < b.name
	end)
	return list
end
