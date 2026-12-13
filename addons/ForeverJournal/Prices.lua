-- ForeverJournal, prices: what Auctionator says about an item, and whether
-- a price is a good one. One reading for every part of the Journal, where
-- CraftProfit, SellAdvice and its buy check each had their own. No frames
-- here, so this file runs outside the game too.
--
-- - Now: Auctionator's last seen lowest buyout. Vendor: what a vendor asks
--   (Auctionator's vendor cache). Age: days since Auctionator saw it.
-- - History: Auctionator's kept days (21 by default), each day's lowest
--   asking price and how many were listed, with the median of those lows,
--   this week against last week (price and supply), and the rest below.
--   Auctionator keeps asking prices only, no sales.
-- - Verdict: a price ranked among the kept daily lows. Buying, cheaper than
--   two thirds of the days is a good price and dearer than two thirds is
--   dear. Selling is the mirror: dearer than two thirds is a good time to
--   sell, cheaper than two thirds says wait. A rank, not a percentage off
--   the median: one lone cheap or dear day moves it by one day only. This
--   is the buy check's rule (CraftProfit's Buy.lua), the one seen working in
--   game; it replaces "cheap/dear today" and "low/high today" (80 % and
--   120 % of the median) and "rising/falling".
-- - SellEach: what one brings at auction after the house's 5 % cut: the
--   lower of Now and the median, so one high asking price left on the
--   house does not count as the going rate.

local _, ns = ...

local Prices = {}
ns.Prices = Prices

Prices.CUT = 0.95 -- the auction house keeps 5 %
Prices.MIN_DAYS = 3 -- days with a price before there is a verdict at all
Prices.WEEK_DAYS = 3 -- days with a price each week needs for a trend

-- What a verdict says, by its key.
Prices.WORDS = {
	good = "Good price", usual = "Usual price", dear = "Dear", -- buying
	sell = "Good time to sell", wait = "Wait", -- selling ("usual" as buying)
}

local function Api()
	return Auctionator and Auctionator.API and Auctionator.API.v1
end

function Prices.Ready()
	return Api() ~= nil
end

-- A number from Auctionator's API, or nil. zero is whether 0 is an answer
-- (an age of 0 days is; a price of 0 is not).
local function Call(name, id, zero)
	local api = Api()
	if not api or type(api[name]) ~= "function" or not id then
		return nil
	end
	local ok, value = pcall(api[name], "ForeverJournal", id)
	if not ok or type(value) ~= "number" then
		return nil
	end
	if value > 0 or (zero and value == 0) then
		return value
	end
	return nil
end

function Prices.Now(id) return Call("GetAuctionPriceByItemID", id) end
function Prices.Vendor(id) return Call("GetVendorPriceByItemID", id) end
function Prices.Age(id) return Call("GetAuctionAgeByItemID", id, true) end

-- The median of a list of numbers; sorts a copy, nil for none.
function Prices.Median(values)
	if #values == 0 then
		return nil
	end
	local sorted = {}
	for i, v in ipairs(values) do
		sorted[i] = v
	end
	table.sort(sorted)
	local middle = (#sorted + 1) / 2
	return (sorted[math.floor(middle)] + sorted[math.ceil(middle)]) / 2
end

local function Mean(values)
	if #values == 0 then
		return nil
	end
	local sum = 0
	for _, v in ipairs(values) do
		sum = sum + v
	end
	return sum / #values
end

-- Today as Auctionator counts days, or nil when it cannot be worked out.
function Prices.Today()
	local day0 = Auctionator and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
	if type(day0) ~= "number" or not time then
		return nil
	end
	return math.floor((time() - day0) / 86400)
end

-- Auctionator's kept days, newest first, as it gives them. Not part of its
-- API: guarded.
local function Days(id)
	local database = Auctionator and Auctionator.Database
	if not database or type(database.GetPriceHistory) ~= "function" then
		return nil
	end
	local ok, days = pcall(database.GetPriceHistory, database, tostring(id))
	return ok and type(days) == "table" and days or nil
end

local kept = {} -- itemID -> History's answer (false for none), until Forget

-- What Auctionator kept for one item, or nil without a day with a price:
--   days      { { day, low, listed, date }, ... } oldest first
--   lows      each day's lowest price, oldest first
--   median, min, max   of those lows
--   last      the newest day's lowest price
--   listed    the median of how many were listed a day; listedLast the newest
--   priceTrend   this week's median low against last week's, -0.1 for 10 %
--                down; nil unless each week has WEEK_DAYS days with a price
--   supplyTrend  the same for the mean listed a day
-- Weeks are calendar days as Auctionator counts them (today and the six
-- before, then the seven before those), so scans you skipped do not
-- stretch the span, and whole weeks cancel weekday swings.
function Prices.History(id)
	local known = kept[id]
	if known ~= nil then
		return known or nil
	end
	local raw = Days(id)
	local stats = raw and { id = id, days = {}, lows = {} }
	local listed = {}
	local week = { { lows = {}, listed = {} }, { lows = {}, listed = {} } } -- this week, last week
	local today = Prices.Today()
	for i = #(raw or {}), 1, -1 do -- oldest first
		local day = raw[i]
		if type(day) == "table" and type(day.minSeen) == "number" and day.minSeen > 0 then
			local rawDay = tonumber(day.rawDay)
			local available = type(day.available) == "number" and day.available or nil
			stats.days[#stats.days + 1] = { day = rawDay, low = day.minSeen, listed = available, date = day.date }
			stats.lows[#stats.lows + 1] = day.minSeen
			listed[#listed + 1] = available
			local age = today and rawDay and today - rawDay
			local bucket = age and age >= 0 and week[math.floor(age / 7) + 1]
			if bucket then
				bucket.lows[#bucket.lows + 1] = day.minSeen
				bucket.listed[#bucket.listed + 1] = available
			end
		end
	end
	if not stats or #stats.lows == 0 then
		kept[id] = false
		return nil
	end
	local lows = stats.lows
	stats.median = Prices.Median(lows)
	stats.min, stats.max = math.min(unpack(lows)), math.max(unpack(lows))
	stats.last = lows[#lows]
	stats.listed = Prices.Median(listed)
	stats.listedLast = stats.days[#stats.days].listed
	if #week[1].lows >= Prices.WEEK_DAYS and #week[2].lows >= Prices.WEEK_DAYS then
		local now, before = Prices.Median(week[1].lows), Prices.Median(week[2].lows)
		stats.priceTrend = before > 0 and now / before - 1 or nil
		local supplyNow, supplyBefore = Mean(week[1].listed), Mean(week[2].listed)
		stats.supplyTrend = supplyNow and supplyBefore and supplyBefore > 0 and supplyNow / supplyBefore - 1 or nil
	end
	kept[id] = stats
	return stats
end

-- Drop what was read, after Auctionator's prices change (a scan).
function Prices.Forget()
	kept = {}
end

-- The verdict on a price of one: side "buy" gives "good", "usual" or
-- "dear", side "sell" gives "sell", "usual" or "wait"; then how many kept
-- days were cheaper and how many dearer. nil with fewer than MIN_DAYS days,
-- or no price. Prices.WORDS says each key in words.
function Prices.Verdict(stats, price, side)
	if not stats or not price or price <= 0 or #stats.lows < Prices.MIN_DAYS then
		return nil
	end
	local cheaper, dearer = 0, 0
	for _, low in ipairs(stats.lows) do
		if low < price then
			cheaper = cheaper + 1
		elseif low > price then
			dearer = dearer + 1
		end
	end
	local n = #stats.lows
	local verdict = "usual"
	if dearer * 3 >= n * 2 then
		verdict = side == "sell" and "wait" or "good"
	elseif cheaper * 3 >= n * 2 then
		verdict = side == "sell" and "sell" or "dear"
	end
	return verdict, cheaper, dearer
end

-- What one brings at auction after the cut, or nil without a price.
function Prices.SellEach(id)
	local now = Prices.Now(id)
	local stats = Prices.History(id)
	local median = stats and stats.median
	local price = now and median and math.min(now, median) or now
	return price and price * Prices.CUT or nil
end
