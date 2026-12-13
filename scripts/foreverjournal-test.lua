-- Offline checks for ForeverJournal's shared code: Money, Prices, Owned and
-- the wiring in Core.lua.
--
--   lua5.1 scripts/foreverjournal-test.lua        on stand-ins only
--   lua5.1 scripts/foreverjournal-test.lua real   also on your own saved
--       Auctionator and Syndicator data, read through Auctionator's and
--       Syndicator's own code from the game's AddOns folder, and compared
--       item by item with the code ForeverJournal replaces (CraftProfit's
--       Market, Buy check and Farm list; ForeverSearch's owned count).
--       Differences that are the point of the change are counted and
--       printed, not failed.
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local function same(name, got, want)
	check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want)))
end

local function near(a, b)
	if a == nil or b == nil then
		return a == b
	end
	return math.abs(a - b) <= 1e-9 * math.max(1, math.abs(a), math.abs(b))
end

local DIR = "addons/ForeverJournal/"

local function Load()
	local ns = {}
	for _, f in ipairs({ "Money", "Prices", "Owned" }) do
		assert(loadfile(DIR .. f .. ".lua"))("ForeverJournal", ns)
	end
	return ns
end

-- Money ------------------------------------------------------------------------

do
	local ns = Load()
	local M = ns.Money
	GetCoinTextureString, C_CurrencyInfo = nil, nil
	same("Short 0", M.Short(0), "0")
	same("Short rounds to 0", M.Short(0.4), "0")
	same("Short no minus zero", M.Short(-0.4), "0")
	same("Short copper", M.Short(7), "7c")
	same("Short silver", M.Short(503), "5s 03c")
	same("Short gold", M.Short(120500), "12g 05s")
	same("Short whole gold", M.Short(10000), "1g 00s")
	same("Short below zero", M.Short(-120500), "-12g 05s")
	same("Short rounds", M.Short(99.6), "1s 00c")
	same("Coins in letters", M.Coins(123456), "12g 34s 56c")
	same("Coins in letters, copper", M.Coins(5), "5c")
	GetCoinTextureString = function(c) return "C" .. c end
	same("Coins by the game", M.Coins(123456), "C123456")
	same("Coins below zero", M.Coins(-5), "-C5")
	GetCoinTextureString = function() error("boom") end
	same("Coins when the game fails", M.Coins(503), "5s 03c")
	GetCoinTextureString = nil
end

-- Prices on a stand-in Auctionator -----------------------------------------------

local TODAY = 2500
local HISTORY = {}
local NOW, AGE, VENDOR = {}, {}, {}

local function StandIn()
	time = function() return TODAY * 86400 + 3600 end
	Auctionator = {
		Constants = { SCAN_DAY_0 = 0 },
		API = { v1 = {
			GetAuctionPriceByItemID = function(_, id) return NOW[id] end,
			GetAuctionAgeByItemID = function(_, id) return AGE[id] end,
			GetVendorPriceByItemID = function(_, id) return VENDOR[id] end,
		} },
		Database = { GetPriceHistory = function(_, key)
			local h = HISTORY[key]
			if h == "error" then error("boom") end
			return h or {}
		end },
	}
end

-- days: { {age, low, listed}, ... } newest first, as Auctionator gives them.
local function Days(list)
	local out = {}
	for _, d in ipairs(list) do
		out[#out + 1] = { rawDay = TODAY - d[1], minSeen = d[2], available = d[3], date = "day " .. d[1] }
	end
	return out
end

do
	StandIn()
	local ns = Load()
	local P = ns.Prices
	same("Prices ready", P.Ready(), true)

	-- Item 1: 14 days; this week 100..160 (10 listed a day), last week
	-- 170..230 (20 a day).
	local list = {}
	for age = 0, 13 do
		list[#list + 1] = { age, 100 + age * 10, age < 7 and 10 or 20 }
	end
	HISTORY["1"] = Days(list)
	local s = P.History(1)
	check("history", s ~= nil)
	same("days", #s.days, 14)
	same("oldest first", s.days[1].low, 230)
	same("newest last", s.days[14].low, 100)
	same("day keeps its date", s.days[14].date, "day 0")
	same("median", s.median, 165)
	same("min", s.min, 100)
	same("max", s.max, 230)
	same("last", s.last, 100)
	same("listed median", s.listed, 15)
	same("listed last", s.listedLast, 10)
	check("price trend", near(s.priceTrend, 130 / 200 - 1), s.priceTrend)
	check("supply trend", near(s.supplyTrend, -0.5), s.supplyTrend)

	-- The verdict: 14 days, two thirds is 9.33, so 10 days on one side.
	local function verdict(price, side)
		local v, cheaper, dearer = P.Verdict(s, price, side)
		return tostring(v) .. " " .. tostring(cheaper) .. "/" .. tostring(dearer)
	end
	same("buy below every day", verdict(95), "good 0/14")
	same("buy above every day", verdict(240), "dear 14/0")
	same("buy at the median", verdict(165), "usual 7/7")
	same("buy, dearer than 10 days", verdict(135), "good 4/10")
	same("buy, dearer than 9 days", verdict(145), "usual 5/9")
	same("buy, cheaper than 10 days", verdict(195), "dear 10/4")
	same("buy, a day at that price counts neither way", verdict(140), "usual 4/9")
	same("sell above every day", verdict(240, "sell"), "sell 14/0")
	same("sell below every day", verdict(95, "sell"), "wait 0/14")
	same("sell at the median", verdict(165, "sell"), "usual 7/7")
	same("no price, no verdict", P.Verdict(s, nil), nil)
	same("zero price, no verdict", P.Verdict(s, 0), nil)
	same("no history, no verdict", P.Verdict(nil, 100), nil)
	same("words", P.WORDS.sell, "Good time to sell")

	-- Item 2: two days only, one without a price, one at 0.
	HISTORY["2"] = Days({ { 0, 50, 3 }, { 1, 0, 4 }, { 2, nil, 1 }, { 3, 70 } })
	local s2 = P.History(2)
	same("days without a price skipped", #s2.days, 2)
	same("median of two", s2.median, 60)
	same("listed when a day has none", s2.listed, 3)
	same("too few days, no verdict", P.Verdict(s2, 10), nil)
	same("too few days, no trend", s2.priceTrend, nil)

	-- Item 3: a week trend needs three days each week.
	HISTORY["3"] = Days({ { 0, 10 }, { 1, 10 }, { 2, 10 }, { 7, 20 }, { 8, 20 } })
	same("two days last week, no trend", P.History(3).priceTrend, nil)
	same("no listed numbers, no supply", P.History(3).listed, nil)

	-- Days from the future (a clock set back) count in no week.
	HISTORY["4"] = Days({ { -1, 10 }, { 0, 10 }, { 1, 10 }, { 2, 10 }, { 7, 20 }, { 8, 20 }, { 9, 20 } })
	check("future day in no week", near(P.History(4).priceTrend, -0.5), P.History(4).priceTrend)

	same("no days", P.History(5), nil)
	HISTORY["6"] = "error"
	same("Auctionator fails", P.History(6), nil)

	-- Kept until Forget.
	HISTORY["1"] = Days({ { 0, 999 } })
	same("kept", P.History(1).median, 165)
	HISTORY["5"] = Days({ { 0, 40 } })
	same("none is kept too", P.History(5), nil)
	P.Forget()
	same("read again after Forget", P.History(1).median, 999)
	same("none read again after Forget", P.History(5).median, 40)

	-- Now, Age, Vendor.
	NOW[1], AGE[1], VENDOR[1] = 120, 0, 30
	same("now", P.Now(1), 120)
	same("age 0 is an answer", P.Age(1), 0)
	same("vendor", P.Vendor(1), 30)
	NOW[7] = 0
	same("a price of 0 is none", P.Now(7), nil)
	Auctionator.API.v1.GetAuctionPriceByItemID = function() error("boom") end
	same("API fails", P.Now(1), nil)
	Auctionator.API.v1.GetAuctionPriceByItemID = function(_, id) return NOW[id] end

	-- SellEach: the lower of now and the median, less the cut.
	HISTORY["1"] = Days(list)
	P.Forget()
	same("sell each, now lower", P.SellEach(1), 120 * 0.95)
	NOW[1] = 200
	same("sell each, median lower", P.SellEach(1), 165 * 0.95)
	NOW[8] = 50
	same("sell each, no history", P.SellEach(8), 50 * 0.95)
	same("sell each, no price", P.SellEach(9), nil)

	-- No Auctionator.
	Auctionator = nil
	P.Forget()
	same("not ready", P.Ready(), false)
	same("no now", P.Now(1), nil)
	same("no history", P.History(1), nil)
	same("no today", P.Today(), nil)
end

-- Owned on a stand-in Syndicator ---------------------------------------------------

local LINEN, SWORD, SILK = 2589, 7000, 4306
local CHARACTERS

local function Syndi()
	CHARACTERS = {
		["Decayla Vesper-PvE"] = {
			bags = { { { itemID = LINEN, itemCount = 20 }, { itemID = LINEN, itemCount = 5 }, {} }, {} },
			bank = { { { itemID = LINEN, itemCount = 1 } } },
			bankTabs = { { slots = { { itemID = LINEN, itemCount = 2 } } } },
			mail = { { itemID = LINEN, itemCount = 3 } },
			equipped = { { itemID = SWORD, itemCount = 1 }, {} },
		},
		["Nora Morse-PvE"] = { bags = { { { itemID = LINEN, itemCount = 4 }, { itemID = SILK } } } },
		["Alt Hidden-PvE"] = { details = { hidden = true }, bags = { { { itemID = LINEN, itemCount = 100 } } } },
	}
	Syndicator = { API = {
		GetAllCharacters = function()
			local out = {}
			for k in pairs(CHARACTERS) do out[#out + 1] = k end
			return out
		end,
		GetByCharacterFullName = function(k) return CHARACTERS[k] end,
		GetWarband = function() return { bank = { { slots = { { itemID = LINEN, itemCount = 7 } } } } } end,
	} }
end

do
	Syndi()
	local ns = Load()
	local O = ns.Owned
	same("first name", O.FirstName("Decayla Vesper-PvE"), "Decayla")
	same("first name, one word", O.FirstName("Gorack-PvE Horde"), "Gorack")
	same("first name, no realm", O.FirstName("Nora Morse"), "Nora")
	same("owned ready", O.Ready(), true)
	local total, who, where, worn = O.Count(LINEN)
	same("total", total, 42)
	same("Decayla", who.Decayla, 31)
	same("Nora", who.Nora, 4)
	same("warband", who.Warband, 7)
	same("hidden left out", who.Alt, nil)
	same("in bags", where.bags, 29)
	same("in bank and tabs", where.bank, 3)
	same("in mail", where.mail, 3)
	same("in warband bank", where.warband, 7)
	same("linen worn", worn, 0)
	same("a stack without a count is one", (O.Count(SILK)), 1)
	local swordTotal, _, _, swordWorn = O.Count(SWORD)
	same("worn not owned", swordTotal, 0)
	same("worn counted apart", swordWorn, 1)
	same("who wears it", select(5, O.Count(SWORD)).Decayla, 1)
	same("none of it", (O.Count(1)), 0)
	local linenSlots = 0
	for _, slot in ipairs(O.Slots()) do
		if slot.item.itemID == LINEN then
			linenSlots = linenSlots + 1
		end
		check("no worn slot", slot.where ~= "worn", slot.item.itemID)
	end
	same("stacks", linenSlots, 7)

	CHARACTERS["Nora Morse-PvE"].bags[1][1].itemCount = 40
	same("kept until Forget", (O.Count(LINEN)), 42)
	O.Forget()
	same("read again after Forget", (O.Count(LINEN)), 78)

	Syndicator.API.GetAllCharacters = function() error("boom") end
	O.Forget()
	same("Syndicator fails: warband only", (O.Count(LINEN)), 7)

	Syndicator = nil
	O.Forget()
	same("no Syndicator: not ready", O.Ready(), false)
	same("no Syndicator: no count", O.Count(LINEN), nil)
	same("no Syndicator: no stacks", #O.Slots(), 0)
end

-- Core: the wiring ----------------------------------------------------------------

do
	StandIn()
	Syndi()
	local frames = {}
	CreateFrame = function()
		local f = { events = {}, scripts = {} }
		function f:RegisterEvent(e) self.events[e] = true end
		function f:SetScript(name, fn) self.scripts[name] = fn end
		frames[#frames + 1] = f
		return f
	end
	local callbacks, dbUpdate = {}, nil
	Syndicator.CallbackRegistry = { RegisterCallback = function(_, event, fn, owner) callbacks[event] = { fn, owner } end }
	Auctionator.API.v1.RegisterForDBUpdate = function(caller, fn) dbUpdate = { caller, fn } end
	-- Every file, in the .toc's order: Core wires what the others define.
	SlashCmdList, StaticPopupDialogs = {}, {}
	GetItemCount, GetTime = function() return 0 end, function() return 0 end
	UnitName, UnitClass, UnitLevel = function() return "Belle" end, function() return "Warrior", "WARRIOR", 1 end, function() return 60 end
	GetNormalizedRealmName, GetServerTime = function() return "PvE" end, function() return 1800000000 end
	C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
	-- ForeverUpgrades loaded: the Journal's arrow (Gear/Arrow.lua) stands
	-- aside, frame and all.
	UpgradeArrow = { OnChange = function() end }
	local ns = {}
	for line in io.lines(DIR .. "ForeverJournal.toc") do
		local file = line:match("^([%w/]+%.lua)$")
		if file then
			assert(loadfile(DIR .. file))("ForeverJournal", ns)
		end
	end
	same("one frame at load", #frames, 1)
	check("waits for login", frames[1].events.PLAYER_LOGIN)
	frames[1].scripts.OnEvent(frames[1], "ADDON_LOADED", "ForeverJournal")
	check("saved data made", type(ForeverJournalDB) == "table" and type(ForeverJournalDB.gold) == "table" and type(ForeverJournalDB.characters) == "table")
	frames[1].scripts.OnEvent(frames[1], "PLAYER_LOGIN")
	check("bags callback", callbacks.BagCacheUpdate ~= nil)
	check("mail callback", callbacks.MailCacheUpdate ~= nil)
	check("price callback", dbUpdate ~= nil)
	same("price callback caller", dbUpdate and dbUpdate[1], "ForeverJournal")

	same("before a change", (ns.Owned.Count(LINEN)), 42)
	CHARACTERS["Nora Morse-PvE"].bags[1][1].itemCount = 40
	callbacks.BagCacheUpdate[1](callbacks.BagCacheUpdate[2], "Nora Morse-PvE")
	same("bags change read", (ns.Owned.Count(LINEN)), 78)

	HISTORY["1"] = Days({ { 0, 10 }, { 1, 10 }, { 2, 10 } })
	same("before a scan", ns.Prices.History(1).median, 10)
	HISTORY["1"] = Days({ { 0, 30 } })
	dbUpdate[2]()
	same("scan read", ns.Prices.History(1).median, 30)
	CreateFrame, SlashCmdList, ForeverJournalDB, GetItemCount, GetTime, StaticPopupDialogs, UpgradeArrow = nil, nil, nil, nil, nil, nil, nil
end

-- Real data, beside the old code --------------------------------------------------

local GAME = "/mnt/c/Program Files (x86)/World of Warcraft/_forever_/"
local SV = GAME .. "WTF/Account/PIETJAN/SavedVariables/"
local ADDONS = GAME .. "Interface/AddOns/"

local function Exists(path)
	local f = io.open(path, "rb")
	if f then f:close() end
	return f ~= nil
end

-- A stand-in that answers anything: a frame, a function, a field. Lets
-- addon files that build windows at load run outside the game.
local Anything = setmetatable({}, {})
getmetatable(Anything).__index = function() return Anything end
getmetatable(Anything).__call = function() return Anything end

local function LoadOld(path, env, ns)
	local chunk = assert(loadfile(path))
	setfenv(chunk, env)
	chunk("Old", ns)
end

local function Real()
	if not (Exists(SV .. "Auctionator.lua") and Exists(SV .. "Syndicator.lua") and Exists(ADDONS .. "Auctionator/Source/Database/Mixin.lua")) then
		print("real: the game's saved data or Auctionator is not there; skipped")
		return
	end
	-- Auctionator, from its own files.
	dofile(SV .. "Auctionator.lua")
	local CBOR = dofile(ADDONS .. "Auctionator/Libs/LibCBOR/LibCBOR.lua")
	local db = {}
	for _, part in ipairs(AUCTIONATOR_PRICE_DATABASE["PvE Horde"]) do
		for k, v in pairs(CBOR.decode(part)) do db[k] = v end
	end
	time = os.time
	GetKeysArray = function(t) local out = {} for k in pairs(t) do out[#out + 1] = k end return out end
	LibStub = function() return CBOR end
	Auctionator = {
		Constants = { SCAN_DAY_0 = os.time({ year = 2020, month = 1, day = 1, hour = 0 }) },
		Config = { Options = { PRICE_HISTORY_DAYS = "price_history_days" }, Get = function() return 21 end },
		Utilities = { PrettyDate = function(t) return os.date("%Y-%m-%d", t) end, TableKeys = GetKeysArray },
		API = { v1 = {}, InternalVerifyID = function() end, ComposeError = function(_, m) error(m) end },
	}
	dofile(ADDONS .. "Auctionator/Source/Database/Mixin.lua")
	for _, f in ipairs({ "GetAuctionPrice", "GetVendorPrice", "GetAuctionAge" }) do
		dofile(ADDONS .. "Auctionator/Source/API/v1/" .. f .. ".lua")
	end
	Auctionator.Database = setmetatable({}, { __index = Auctionator.DatabaseMixin })
	Auctionator.Database:Init(db)

	-- Syndicator, from its own files.
	dofile(SV .. "Syndicator.lua")
	Syndicator = { API = {} }
	C_Container = {}
	assert(loadfile(ADDONS .. "Syndicator/API/Main.lua"))("Syndicator", { Constants = {} })
	C_Container = nil

	local ns = Load()
	local P, O = ns.Prices, ns.Owned
	-- The buy panel's code (Gold/Buy.lua) on these prices; it makes no
	-- frame until the auction house opens.
	assert(loadfile(DIR .. "Gold/Buy.lua"))("ForeverJournal", ns)

	-- The old code: CraftProfit's Data, Core, Farm and Buy, as loaded in game.
	local env = setmetatable({}, { __index = function(_, k)
		local v = _G[k]
		if v ~= nil then return v end
		if type(k) == "string" and k:match("^%u") then return Anything end
	end })
	env.GetMoneyString = false -- money as plain copper, as the Journal's is written in the panel check
	local old = {}
	for _, f in ipairs({ "Data", "Core", "Farm", "Buy" }) do
		LoadOld("addons/CraftProfit/" .. f .. ".lua", env, old)
	end

	-- Gold, for the panel's cheaper way to get an item, stood in by
	-- CraftProfit's own ItemCost (the Journal's is checked against it in
	-- foreverjournal-gold-test.lua real).
	ns.Gold = { db = {}, ItemCost = function(id) return old.ItemCost(id) end }
	local ids = {}
	for key in pairs(db) do
		if key:match("^%d+$") then ids[#ids + 1] = tonumber(key) end
	end
	table.sort(ids)
	local withHistory, verdicts, verdictDiff, statDiff, marketDiff, sellDiff = 0, 0, 0, 0, 0, 0
	-- The buy panel's lines (Gold/Buy.lua against CraftProfit's), money
	-- written plainly on both sides so only what they say is compared.
	local panels, panelDiff, firstPanelDiff = 0, 0, nil
	local coins = ns.Money.Coins
	local function Text(lines)
		local out = {}
		for i, l in ipairs(lines) do out[i] = l[1] .. "@" .. table.concat(l[2], ",") end
		return table.concat(out, " / ")
	end
	for _, id in ipairs(ids) do
		local s, b = P.History(id), old.BuyStats(id)
		if (s == nil) ~= (b == nil) then
			statDiff = statDiff + 1
		elseif s then
			withHistory = withHistory + 1
			local ok = #s.lows == #b.lows and near(s.median, b.median) and s.min == b.min and s.max == b.max
				and near(s.listed, b.listed) and near(s.priceTrend, b.priceTrend)
			for i = 1, #s.lows do
				ok = ok and s.lows[i] == b.lows[i]
			end
			if not ok then
				statDiff = statDiff + 1
			end
			for _, price in ipairs({ P.Now(id), s.median * 0.9, s.median, s.median * 1.1, s.min, s.max }) do
				if price and price > 0 then
					verdicts = verdicts + 1
					local v, c, d = P.Verdict(s, price, "buy")
					local ov, oc, od = old.BuyVerdict(b, price)
					if v ~= ov or c ~= oc or d ~= od then
						verdictDiff = verdictDiff + 1
					end
					for _, listed in ipairs({ false, 3 }) do
						panels = panels + 1
						ns.Money.Coins = function(c) return tostring(c) end
						local a = Text(ns.Buy.Lines(ns.Buy.Stats(id), price, listed or nil))
						ns.Money.Coins = coins
						local o = Text(old.BuyLines(b, price, listed or nil))
						if a ~= o then
							panelDiff = panelDiff + 1
							firstPanelDiff = firstPanelDiff or (o .. "  ||  " .. a)
						end
					end
				end
			end
		end
		local m = old.Market(id)
		if not (near(m.median, s and s.median) and m.days == (s and #s.lows or 0) and m.now == P.Now(id)
			and m.vendor == P.Vendor(id) and m.age == P.Age(id) and m.listed == (s and s.listedLast)) then
			marketDiff = marketDiff + 1
		end
		local sell = P.SellEach(id)
		if not near(sell, m.sell and m.sell * 0.95) then
			sellDiff = sellDiff + 1
		end
	end
	check("real: items with a price history", withHistory > 1000, withHistory)
	same("real: history as Buy.lua reads it, items that differ", statDiff, 0)
	same("real: buy verdicts that differ from Buy.lua's (of " .. verdicts .. ")", verdictDiff, 0)
	same("real: buy panels whose lines differ from CraftProfit's (of " .. panels .. ")", panelDiff, 0)
	if firstPanelDiff then print("real: first differing panel: " .. firstPanelDiff) end
	same("real: now, vendor, age, median, days, listed as CraftProfit's Market reads them, items that differ", marketDiff, 0)
	same("real: what one sells for, as CraftProfit's Market, items that differ", sellDiff, 0)

	-- Farm: same median and week trends; its price and supply are counted.
	local farm, farmDiff, supplyDiff, priceDiff = 0, 0, 0, 0
	for id, info in pairs(old.farmable or {}) do
		local row, s = old.FarmRow(id, info), P.History(id)
		if row then
			farm = farm + 1
			if not (s and near(row.median, s.median) and row.last == s.last and row.days == #s.lows
				and near(row.priceTrend, s.priceTrend) and row.listed == s.listedLast) then
				farmDiff = farmDiff + 1
			end
			if not near(row.supplyTrend, s and s.supplyTrend) then
				supplyDiff = supplyDiff + 1
			end
			if not near(row.auction, P.SellEach(id)) then
				priceDiff = priceDiff + 1
			end
		end
	end
	check("real: farm goods compared", farm > 50, farm)
	same("real: farm median, last, days, price trend, listed, goods that differ", farmDiff, 0)
	print(("real: %d items with history, %d verdicts compared"):format(withHistory, verdicts))
	print(("real: farm goods whose supply trend differs from /farm's: %d of %d (/farm counts a day without a listed number as 0)"):format(supplyDiff, farm))
	print(("real: farm goods whose sell price differs from /farm's: %d of %d (/farm takes the newest day's low, the Journal Auctionator's last seen price)"):format(priceDiff, farm))

	-- Owned against ForeverSearch's count, which left the warband bank out.
	local data = {}
	for _, f in ipairs({ "Meta", "Items", "Npcs", "Objects", "Quests", "Zones", "Loot", "Spawns", "Vendors", "Trainers", "Levels", "Worth", "Recipes" }) do
		assert(loadfile("addons/ForeverData/Data/" .. f .. ".lua"))("ForeverData", data)
	end
	assert(loadfile("addons/ForeverData/Core.lua"))("ForeverData", data)
	local search = {}
	assert(loadfile("addons/ForeverSearch/Core.lua"))("ForeverSearch", search)
	local items, ownDiff, whoDiff = {}, 0, 0
	for _, slot in ipairs(O.Slots()) do
		items[slot.item.itemID] = true
	end
	local count, warband = 0, 0
	for id in pairs(items) do
		count = count + 1
		local total, who, where = O.Count(id)
		local oldTotal, oldWho = search.Owned(id)
		if total - (where.warband or 0) ~= oldTotal then
			ownDiff = ownDiff + 1
		end
		warband = warband + (where.warband or 0)
		local byFirst = {}
		for name, n in pairs(oldWho) do
			local first = O.FirstName(name)
			byFirst[first] = (byFirst[first] or 0) + n
		end
		for first, n in pairs(who) do
			if first ~= "Warband" and byFirst[first] ~= n then whoDiff = whoDiff + 1 end
		end
	end
	check("real: owned items", count > 100, count)
	same("real: owned totals (warband bank aside) that differ from ForeverSearch's", ownDiff, 0)
	same("real: owned per character that differ from ForeverSearch's", whoDiff, 0)
	print(("real: %d items owned; %d in the warband bank, which ForeverSearch did not count"):format(count, warband))
end

if arg and arg[1] == "real" then
	Real()
end

print(("foreverjournal: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
