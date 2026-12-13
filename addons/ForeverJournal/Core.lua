-- ForeverJournal, the wiring: saved data, the events every part listens
-- to, and what was read from Syndicator and Auctionator kept (Owned.lua,
-- Prices.lua) until they say it changed.
--
-- Saved data, ForeverJournalDB:
--   gold    what CraftProfit kept in CraftProfitDB: every character's
--           recipes, what trainers and vendors asked, bind types, the plan,
--           crate facts learned in game, the list choices
--   window  where the Journal is and which tab it was on
--   upgrades ForeverUpgradesDB: specs and weights per class, each
--           character's picks (Gear/Arrow.lua)
--
-- The first time the Journal loads it copies CraftProfitDB into gold, once,
-- so recipes need not be read again from every profession window of every
-- character. CraftProfit keeps recording on its own until it is retired;
-- from then on the two are kept apart.

local ADDON, ns = ...

local GOLD_KEYS = { "characters", "bind", "trainer", "vendor", "show", "plan", "cratePlan", "crates", "farmAll" }

local function Copy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in pairs(value) do
		out[k] = Copy(v)
	end
	return out
end

-- Gear's saved settings, with ForeverUpgrades' window settings copied in
-- the first time (whether to list gear of no known source, the auction
-- house list and its cap); true when copied now.
function ns.GearData(db, old)
	local copied = false
	if not db.gear then
		db.gear = {}
		local window = type(old) == "table" and old.window
		if type(window) == "table" then
			db.gear.unknown, db.gear.auction, db.gear.auctionCap = window.unknown, window.auction, window.auctionCap
			db.gear.copiedFrom = "ForeverUpgrades"
			copied = true
		end
	end
	return db.gear, copied
end

-- The arrow's saved data (Gear/Arrow.lua): ForeverUpgradesDB copied in at
-- every login while ForeverUpgrades is loaded, as its arrow is the one in
-- use then and the Journal's does nothing; once it is gone the Journal's
-- copy is kept from there on. true when copied now.
function ns.UpgradesData(db, old)
	if type(old) ~= "table" then
		return db.upgrades, false
	end
	db.upgrades = Copy(old)
	db.upgrades.window = nil -- Gear's own (GearData)
	db.upgrades.copiedFrom = "ForeverUpgrades"
	return db.upgrades, true
end

-- Characters' saved data, with AltNag's copied in the first time (every
-- character's cooldowns and mail, and the warning days and hours); true
-- when copied now.
function ns.CharactersData(db, old)
	local copied = false
	if not db.characters then
		db.characters = {}
		if type(old) == "table" then
			db.characters.chars = Copy(old.chars)
			db.characters.warnDays, db.characters.soonHours = old.warnDays, old.soonHours
			db.characters.copiedFrom = "AltNag"
			copied = true
		end
	end
	return db.characters, copied
end

-- Gold's saved data, with CraftProfit's copied in the first time; true
-- when it was copied now.
function ns.GoldData(db, old)
	local copied = false
	if not db.gold then
		db.gold = {}
		if type(old) == "table" then
			for _, key in ipairs(GOLD_KEYS) do
				db.gold[key] = Copy(old[key])
			end
			db.gold.copiedFrom = "CraftProfit"
			copied = true
		end
	end
	local gold = db.gold
	gold.characters = gold.characters or {}
	gold.bind = gold.bind or {}
	gold.trainer = gold.trainer or {}
	gold.vendor = gold.vendor or {}
	-- "known", "learnable" or "all"; CraftProfit 1.1's checkbox meant "all".
	if gold.unlearned then
		gold.show, gold.unlearned = "all", nil
	end
	gold.show = gold.show or "known"
	return gold, copied
end

local function Ready()
	ForeverJournalDB = type(ForeverJournalDB) == "table" and ForeverJournalDB or {}
	local db = ForeverJournalDB
	ns.db = db
	ns.Gold.db = ns.GoldData(db, CraftProfitDB)
	db.window = db.window or {}
	ns.Gear.Init((ns.GearData(db, ForeverUpgradesDB)))
	ns.UpgradesData(db, ForeverUpgradesDB)
	ns.Chars.Init((ns.CharactersData(db, AltNagDB)))
end

-- Prices, bags or the plan changed: Gold's lists are made again when next
-- drawn.
local function PricesChanged()
	ns.Prices.Forget()
	ns.Gold.Invalidate()
end

local function BagsChanged()
	ns.Owned.Forget()
	ns.Gold.Invalidate()
end

local bindPending = false
local events = CreateFrame("Frame")
for _, event in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "GET_ITEM_INFO_RECEIVED",
	"TRAINER_SHOW", "TRAINER_UPDATE", "MERCHANT_SHOW", "BAG_UPDATE_DELAYED", "QUEST_COMPLETE", "QUEST_TURNED_IN", "PLAYER_LEVEL_UP",
	"PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "TOOLTIP_DATA_UPDATE",
	"SKILL_LINES_CHANGED" }) do
	events:RegisterEvent(event)
end
for _, event in ipairs(ns.Chars.EVENTS) do
	events:RegisterEvent(event)
end
events:SetScript("OnEvent", function(_, event, arg, arg2, arg3)
	local G = ns.Gold
	if event ~= "ADDON_LOADED" then
		ns.Chars.OnEvent(event, arg, arg2, arg3)
	end
	if event == "ADDON_LOADED" then
		if arg == ADDON then
			Ready()
		end
	elseif event == "PLAYER_LOGIN" then
		local registry = Syndicator and Syndicator.CallbackRegistry
		if registry and registry.RegisterCallback then
			pcall(registry.RegisterCallback, registry, "BagCacheUpdate", BagsChanged, events)
			pcall(registry.RegisterCallback, registry, "MailCacheUpdate", BagsChanged, events)
		end
		local api = Auctionator and Auctionator.API and Auctionator.API.v1
		if api and api.RegisterForDBUpdate then
			pcall(api.RegisterForDBUpdate, ADDON, PricesChanged)
		end
		G.CratesBagsChanged()
		ns.SearchLogin()
		ns.SellMarks.Login()
		ns.WaysIn.Commands()
		ns.ItemTooltip.Login()
		-- Gear, level or weights changed: the Dungeons tab's upgrade marks.
		if UpgradeArrow and UpgradeArrow.OnChange then
			UpgradeArrow.OnChange(function()
				local pane = ns.dungeonsPane
				if pane and pane:IsVisible() then
					pane.Refresh()
				end
			end)
		end
	elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
		G.Later(G.Record)
		if event == "TRADE_SKILL_SHOW" then
			ns.WaysIn.ProfessionShown()
		end
	elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
		G.Later(G.RecordTrainer)
	elseif event == "MERCHANT_SHOW" then
		G.Later(G.RecordMerchant)
	elseif event == "TOOLTIP_DATA_UPDATE" then
		ns.SearchItemData(event, arg)
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		ns.SearchItemData(event, arg)
		-- Only an item a list waits for, and only when it did load.
		local craft = G.Answered(arg, arg2)
		local sell = ns.Sell.Answered(arg)
		if ns.Dungeons.Answered and arg2 then
			ns.Dungeons.Answered(arg)
		end
		if (craft or sell) and ns.Shown and ns.Shown() then
			G.Later(G.Invalidate)
		end
	elseif event == "BAG_UPDATE_DELAYED" then
		G.CratesBagsChanged()
		ns.SellMarks.Rescan()
	elseif event == "QUEST_COMPLETE" then
		G.CratesQuestComplete()
	elseif event == "QUEST_TURNED_IN" then
		G.CratesQuestTurnedIn(arg)
		ns.Gear.QuestTurnedIn(arg)
	elseif event == "PLAYER_LEVEL_UP" then
		C_Timer.After(0.5, G.Invalidate) -- UnitLevel may lag the event
		ns.Gear.LevelUp(arg)
	elseif event == "SKILL_LINES_CHANGED" then
		-- A profession dropped (or the skills loaded): out of the record.
		if #G.DropUnlearned() > 0 then
			G.Later(G.Invalidate)
		end
	elseif event == "PLAYER_ENTERING_WORLD" then
		-- Professions dropped while the addon was not there.
		C_Timer.After(3, function()
			if #G.DropUnlearned() > 0 then
				G.Invalidate()
			end
		end)
		-- Ctrl-J, a little after login as ForeverSearch gives Ctrl-K: the
		-- bindings are not all loaded at once.
		C_Timer.After(5, function()
			bindPending = not ns.BindDefaultKey()
		end)
	elseif event == "PLAYER_REGEN_ENABLED" then
		if bindPending then
			bindPending = not ns.BindDefaultKey()
		end
	elseif event == "AUCTION_HOUSE_SHOW" then
		ns.Buy.AuctionHouseShown()
		ns.WaysIn.AuctionHouseShown()
		-- Only when the Journal is open: it never opens itself.
		ns.Dock(true)
	elseif event == "AUCTION_HOUSE_CLOSED" then
		ns.Dock(false)
		ns.Gear.AuctionClosed()
	end
end)
