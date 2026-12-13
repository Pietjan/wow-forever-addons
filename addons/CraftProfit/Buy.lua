-- Is now a good time to buy? Price history in Auctionator's buy views.
--
-- Auctionator's Shopping tab opens a buy view for the item you picked: the
-- commodity view (stackables: cloth, herbs, ore) with Quantity, Unit Price
-- and Buy Now, or the item view (one auction each: gear, recipes). Under Buy
-- Now, or between the item's name and its auctions, this adds what
-- Auctionator's kept history says about the price you would pay:
--
-- - The verdict: the unit price for the quantity you chose, ranked among the
--   daily lowest prices Auctionator kept (21 days by default). Cheaper than
--   two thirds of those days is a good price, dearer than two thirds is
--   dear, the rest usual. A rank, not a percentage off the median: one
--   lone cheap or dear day moves it by one day only.
-- - Usual: the median of those daily lows, and how far the price is off it.
-- - A bar per day, oldest left, with a line at the price you would pay.
-- - This week against last week (Auctionator days), when each week has
--   WEEK_DAYS days with a price.
-- - How many are listed now against the median of what scans saw.
-- - Crafting it (a learned recipe of any of your characters, see Make or
--   buy in Core.lua) or a vendor, when that is cheaper than buying here.
--
-- A daily low is the lowest asking price seen in that day's scans, so a live
-- price is compared against the best of each day: a fair price is a little
-- above the usual, not at it. Asking prices only, no sales: Auctionator
-- keeps none.

local ADDON, ns = ...

local MIN_DAYS = 3 -- days with a price before there is a verdict at all
local WEEK_DAYS = 3 -- days with a price each week needs for a trend
local BARS = 21 -- Auctionator's default price_history_days

local GREEN = { 0.25, 1, 0.25 }
local RED = { 1, 0.3, 0.25 }
local WHITE = { 1, 1, 1 }
local GREY = { 0.6, 0.6, 0.6 }

local function Money(copper)
	copper = math.floor(copper + 0.5)
	if GetMoneyString then
		return GetMoneyString(copper, true)
	end
	return tostring(copper)
end

local function Percent(value)
	return ("%+d%%"):format(math.floor(value * 100 + (value >= 0 and 0.5 or -0.5)))
end

-- Today as Auctionator counts days, or nil when it cannot be worked out.
local function Today()
	local day0 = Auctionator and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
	if type(day0) ~= "number" then
		return nil
	end
	return math.floor((time() - day0) / 86400)
end

local function Copy(values)
	local out = {}
	for i, v in ipairs(values) do
		out[i] = v
	end
	return out
end

-- What Auctionator kept for one item, or nil without any day with a price:
-- { days = { { day, low, listed }, oldest first }, lows, median, min, max,
-- listed (median), priceTrend, craft = ItemCost's way when not auction }.
function ns.BuyStats(id)
	local history = ns.History and ns.History(id)
	if not history then
		return nil
	end
	local stats = { id = id, days = {}, lows = {} }
	local today = Today()
	local week = { {}, {} } -- this week's lows, last week's
	local listed = {}
	for i = #history, 1, -1 do -- Auctionator gives newest first
		local day = history[i]
		if type(day.minSeen) == "number" and day.minSeen > 0 then
			local raw = tonumber(day.rawDay)
			stats.days[#stats.days + 1] = { day = raw, low = day.minSeen, listed = day.available, date = day.date }
			stats.lows[#stats.lows + 1] = day.minSeen
			if type(day.available) == "number" then
				listed[#listed + 1] = day.available
			end
			local age = today and raw and today - raw
			local bucket = age and age >= 0 and week[math.floor(age / 7) + 1]
			if bucket then
				bucket[#bucket + 1] = day.minSeen
			end
		end
	end
	if #stats.lows == 0 then
		return nil
	end
	local sorted = Copy(stats.lows)
	stats.median = ns.Median(sorted) -- sorts it
	stats.min, stats.max = sorted[1], sorted[#sorted]
	stats.listed = #listed > 0 and ns.Median(listed) or nil
	if #week[1] >= WEEK_DAYS and #week[2] >= WEEK_DAYS then
		local now, before = ns.Median(week[1]), ns.Median(week[2])
		stats.priceTrend = before > 0 and now / before - 1 or nil
	end
	local ok, way = pcall(ns.ItemCost, id)
	if ok and way and way.from ~= "auction" then
		stats.craft = way
	end
	return stats
end

-- The verdict on paying `price` each: "good", "usual" or "dear" with the
-- number of days that were cheaper and dearer; nil with too few days.
function ns.BuyVerdict(stats, price)
	if not stats or not price or price <= 0 or #stats.lows < MIN_DAYS then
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
		verdict = "good"
	elseif cheaper * 3 >= n * 2 then
		verdict = "dear"
	end
	return verdict, cheaper, dearer
end

-- The lines under the verdict, each { text, colour }.
function ns.BuyLines(stats, price, listedNow)
	local lines = {}
	local function Add(text, colour)
		lines[#lines + 1] = { text, colour or WHITE }
	end
	if not stats then
		Add("No price history in Auctionator yet.", GREY)
		return lines
	end
	local n = #stats.lows
	local verdict, cheaper, dearer = ns.BuyVerdict(stats, price)
	if not price or price <= 0 then
		Add(("Usual %s"):format(Money(stats.median)))
	elseif not verdict then
		Add(("Only %d %s of prices: no verdict."):format(n, n == 1 and "day" or "days"), GREY)
	elseif verdict == "good" then
		Add(("Good price: cheaper than %d of %d days"):format(dearer, n), GREEN)
	elseif verdict == "dear" then
		Add(("Dear: dearer than %d of %d days"):format(cheaper, n), RED)
	else
		Add(("Usual price: dearer than %d of %d days"):format(cheaper, n))
	end
	if price and price > 0 then
		local off = price / stats.median - 1
		Add(("Usual %s, this is %s"):format(Money(stats.median), Percent(off)), off <= 0 and GREEN or off >= 0.1 and RED or WHITE)
	end
	Add(("%d days: %s to %s"):format(n, Money(stats.min), Money(stats.max)), GREY)
	if stats.priceTrend then
		local t = stats.priceTrend
		Add(("This week %s on last week"):format(Percent(t)), t >= 0.1 and RED or t <= -0.1 and GREEN or GREY)
	end
	if listedNow and stats.listed and stats.listed > 0 then
		local supply = listedNow / stats.listed - 1
		Add(("Listed %d, usually %d"):format(listedNow, math.floor(stats.listed + 0.5)),
			supply <= -0.3 and RED or supply >= 0.3 and GREEN or GREY)
	end
	if stats.craft and price and stats.craft.unit < price then
		if stats.craft.from == "craft" then
			Add(("Craft for %s each (%s)"):format(Money(stats.craft.unit), stats.craft.maker.who), GREEN)
		else
			Add(("A vendor sells it for %s"):format(Money(stats.craft.unit)), GREEN)
		end
	end
	return lines
end

-- The commodity view ----------------------------------------------------------

local LINES = 6
local BAR_GAP = 1

local function Colour(fs, colour)
	fs:SetTextColor(colour[1], colour[2], colour[3])
end

local function BarTooltip(self)
	local day = self.day
	if not day then
		return
	end
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine(day.date or "Day " .. tostring(day.day), 1, 1, 1)
	GameTooltip:AddLine("Lowest " .. Money(day.low), 1, 0.82, 0)
	if day.listed then
		GameTooltip:AddLine(("%d listed"):format(day.listed), 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

-- Bars scaled from 0 to a little over the dearest day or the price,
-- whichever is higher, so a line above every bar still shows.
local function DrawChart(chart, stats, price)
	local width, height = chart:GetWidth(), chart:GetHeight()
	if not stats or not width or width <= 0 then
		chart:Hide()
		return
	end
	chart:Show()
	local top = math.max(stats.max, price or 0) * 1.1
	local count = math.min(#stats.days, BARS)
	local first = #stats.days - count -- newest BARS days
	local slot = width / BARS
	for b, bar in ipairs(chart.bars) do
		local day = b <= count and stats.days[first + b]
		bar.day = day or nil
		if day then
			-- right-aligned: the newest day sits at the right edge
			local x = (BARS - count + b - 1) * slot
			bar:ClearAllPoints()
			bar:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x, 0)
			bar:SetSize(math.max(slot - BAR_GAP, 1), height)
			bar.fill:SetHeight(math.max(day.low / top * height, 1))
			local c = price and (day.low < price and RED or GREEN) or GREY
			bar.fill:SetColorTexture(c[1], c[2], c[3], 0.55)
			bar:Show()
		else
			bar:Hide()
		end
	end
	if price and price > 0 then
		chart.line:ClearAllPoints()
		chart.line:SetPoint("LEFT", chart, "BOTTOMLEFT", 0, price / top * height)
		chart.line:SetPoint("RIGHT", chart, "BOTTOMRIGHT", 0, price / top * height)
		chart.line:Show()
	else
		chart.line:Hide()
	end
end

-- The panel: the verdict and the usual price, a bar per day, then the rest.
-- Narrow (under Buy Now) stacks it all; wide (above the item view's table)
-- puts the rest beside the chart. The caller anchors it.
local function MakePanel(parent, wide)
	local panel = CreateFrame("Frame", nil, parent)
	panel.lines = {}
	local previous
	for i = 1, LINES do
		local fs = panel:CreateFontString(nil, "OVERLAY", i == 1 and "GameFontNormal" or "GameFontHighlightSmall")
		fs:SetJustifyH("LEFT")
		if i == 1 then
			fs:SetPoint("TOPLEFT")
		elseif i == 3 and wide then
			fs:SetPoint("TOPLEFT", panel.chart, "TOPRIGHT", 12, 0)
		elseif i == 3 then
			fs:SetPoint("TOPLEFT", panel.chart, "BOTTOMLEFT", 0, -4)
		else
			fs:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -3)
		end
		fs:SetPoint("RIGHT", panel, "RIGHT")
		panel.lines[i] = fs
		previous = fs
		if i == 2 then
			-- the chart: a bar per day under the first two lines
			local chart = CreateFrame("Frame", nil, panel)
			chart:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -5)
			chart:SetPoint("RIGHT", panel, wide and "CENTER" or "RIGHT")
			chart:SetHeight(36)
			local back = chart:CreateTexture(nil, "BACKGROUND")
			back:SetAllPoints()
			back:SetColorTexture(0, 0, 0, 0.35)
			chart.bars = {}
			for b = 1, BARS do
				local bar = CreateFrame("Frame", nil, chart)
				bar.fill = bar:CreateTexture(nil, "ARTWORK")
				bar.fill:SetPoint("BOTTOMLEFT")
				bar.fill:SetPoint("BOTTOMRIGHT")
				bar:SetScript("OnEnter", BarTooltip)
				bar:SetScript("OnLeave", GameTooltip_Hide)
				chart.bars[b] = bar
			end
			chart.line = chart:CreateTexture(nil, "OVERLAY")
			chart.line:SetHeight(1)
			chart.line:SetColorTexture(1, 0.82, 0, 0.9)
			-- drawn before the layout gave it a width: draw again once it has one
			chart:SetScript("OnSizeChanged", function()
				if panel.drawn then
					DrawChart(chart, panel.drawn.stats, panel.drawn.price)
				end
			end)
			panel.chart = chart
		end
	end
	return panel
end

local function Fill(panel, stats, price, listedNow)
	local lines = ns.BuyLines(stats, price, listedNow)
	for i, fs in ipairs(panel.lines) do
		local line = lines[i]
		fs:SetText(line and line[1] or "")
		if line then
			Colour(fs, line[2])
		end
	end
	panel.drawn = { stats = stats, price = price }
	DrawChart(panel.chart, stats, price)
end

-- Stats are worked out once per item shown (on Auctionator's ShowCommodityBuy),
-- not per quantity keystroke: UpdateView only ranks one price.
local function HookCommodity(frame)
	local container = frame.DetailsContainer
	if not container or not container.BuyButton or frame.craftProfitPanel then
		return
	end
	local panel = MakePanel(container)
	panel:SetPoint("TOPLEFT", container.BuyButton, "BOTTOMLEFT", -30, -10)
	panel:SetPoint("TOPRIGHT", container.BuyButton, "BOTTOMRIGHT", 30, -10)
	panel:SetHeight(150)
	frame.craftProfitPanel = panel
	local shownID, stats
	local function Update()
		local id = frame.expectedItemID
		if not id then
			return
		end
		if id ~= shownID then
			shownID, stats = id, ns.BuyStats(id)
		end
		local price, listed
		if frame.results and frame.selectedQuantity and frame.selectedQuantity > 0 and frame.GetPrices then
			price = frame:GetPrices()
			listed = frame.maxQuantity
		end
		Fill(panel, stats, price, listed)
	end
	hooksecurefunc(frame, "UpdateView", Update)
	-- a new scan in Auctionator: the next item shown reads the history again
	frame:HookScript("OnHide", function() shownID = nil end)
end

-- The item view ---------------------------------------------------------------
--
-- Gear and recipes: one auction each, in a table that fills the view. The
-- same panel goes in a strip between the item's name and the table, which
-- moves down to make room. Not a column beside it: the table's Buyout and
-- Bid columns are fixed at 145 each and would squash the rest. Ranked on
-- the cheapest buyout.

local STRIP = 92 -- the wide panel's height

-- The cheapest buyout and how many are listed, from the results the game
-- holds for this item.
local function Cheapest(itemKey)
	local AH = C_AuctionHouse
	if not AH or not AH.GetNumItemSearchResults then
		return nil
	end
	local best, listed = nil, 0
	for i = 1, AH.GetNumItemSearchResults(itemKey) or 0 do
		local info = AH.GetItemSearchResultInfo(itemKey, i)
		if info then
			listed = listed + (info.quantity or 1)
			local buyout = info.buyoutAmount
			if buyout and buyout > 0 and (not best or buyout < best) then
				best = buyout
			end
		end
	end
	return best, listed > 0 and listed or nil
end

local function HookItem(frame)
	if not frame.IconAndName or not frame.ResultsListing or frame.craftProfitPanel then
		return
	end
	local panel = MakePanel(frame, true)
	panel:SetPoint("TOPLEFT", frame.IconAndName, "BOTTOMLEFT", 10, 4)
	panel:SetPoint("RIGHT", frame, "RIGHT", -30, 0)
	panel:SetHeight(STRIP)
	frame.craftProfitPanel = panel
	-- Auctionator anchors the table 10 above the name's bottom; the table
	-- lays its columns out again each time it is shown
	frame.ResultsListing:ClearAllPoints()
	frame.ResultsListing:SetPoint("TOPLEFT", frame.IconAndName, "BOTTOMLEFT", 0, 10 - STRIP)
	frame.ResultsListing:SetPoint("BOTTOMRIGHT")
	local key, stats
	local function Update()
		if not key or not frame:IsShown() then
			return
		end
		local price, listed = Cheapest(key)
		Fill(panel, stats, price, listed)
	end
	hooksecurefunc(frame, "ReceiveEvent", function(_, event, rowData)
		if Auctionator.Buying and event == Auctionator.Buying.Events.ShowItemBuy and rowData and rowData.itemKey then
			key = rowData.itemKey
			stats = ns.BuyStats(key.itemID)
			Update()
		end
	end)
	local events = CreateFrame("Frame", nil, frame)
	events:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
	events:SetScript("OnEvent", Update)
end

-- Auctionator makes its buy views the first time the auction house opens.
local function Attach()
	if AuctionatorBuyCommodityFrame then
		HookCommodity(AuctionatorBuyCommodityFrame)
	end
	if AuctionatorBuyItemFrame then
		HookItem(AuctionatorBuyItemFrame)
	end
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("AUCTION_HOUSE_SHOW")
watcher:SetScript("OnEvent", function()
	Attach()
	C_Timer.After(0, Attach) -- in case Auctionator makes them after this handler
end)
