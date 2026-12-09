-- Offline checks for CraftProfit's Waylaid Crates (/crates) on a stand-in
-- game: Auctionator's prices and shopping list, Syndicator's counts, the
-- bags, Merchant's Favor, timers and frames. The addon's files are loaded in
-- the .toc's order, with the real crate data (CrateData.lua). Nothing here
-- is the real game: what its functions return in Forever is the stand-in's
-- guess.
--   lua5.1 scripts/craftprofit-crates-test.lua
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local function run(name, fn)
	local ok, err = pcall(fn)
	check(name, ok, err)
end

local DIR = "addons/CraftProfit/"
local APPRENTICE_HERBS, APPRENTICE_FABRICS, APPRENTICE_ORE, ARTISAN_PARTS = 248682, 248702, 248683, 248713
local SILVERLEAF, PEACEBLOOM, LINEN, BOLT, CURED_LIGHT_HIDE = 765, 2447, 2589, 2996, 4231
local SEALED_RAW_1, SEALED_MADE_1 = 248765, 248770
local BOLT_RECIPE = 2963

-- Frames: a widget keeps what is set on it; a method it does not know does nothing.
local Widget = {}
Widget.__index = function(_, key)
	local m = rawget(Widget, key)
	if m then return m end
	if type(key) == "string" and key:match("^%u") then return function() end end
	return nil
end
local function NewWidget(kind, parent)
	return setmetatable({ kind = kind, parent = parent, shown = true, scripts = {}, events = {}, width = 0, height = 0 }, Widget)
end
function Widget:SetScript(name, fn) self.scripts[name] = fn end
function Widget:Run(name, ...) local fn = self.scripts[name]; if fn then return fn(self, ...) end end
function Widget:Show() if not self.shown then self.shown = true; self:Run("OnShow") end end
function Widget:Hide() if self.shown then self.shown = false; self:Run("OnHide") end end
function Widget:SetShown(v) if v then self:Show() else self:Hide() end end
function Widget:IsShown() return self.shown end
function Widget:SetText(t) self.text = t end
function Widget:GetText() return self.text or "" end
function Widget:SetSize(w, h) self.width, self.height = w, h end
function Widget:GetHeight() return self.height end
function Widget:SetHeight(h) self.height = h end
function Widget:CreateTexture() return NewWidget("Texture", self) end
function Widget:CreateFontString() return NewWidget("FontString", self) end
function Widget:RegisterEvent(e) self.events[e] = true end
function Widget:GetParent() return self.parent end
function Widget:SetParent(p) self.parent = p end
function Widget:SetPoint(...) self.point = { ... } end

local function Plain(text)
	return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local names = {
	[SILVERLEAF] = "Silverleaf", [PEACEBLOOM] = "Peacebloom", [LINEN] = "Linen Cloth", [BOLT] = "Bolt of Linen Cloth",
	[CURED_LIGHT_HIDE] = "Cured Light Hide", [APPRENTICE_HERBS] = "Waylaid Crate: Apprentice Herbs",
	[APPRENTICE_FABRICS] = "Waylaid Crate: Apprentice Fabrics", [APPRENTICE_ORE] = "Waylaid Crate: Apprentice Ore",
	[SEALED_RAW_1] = "Sealed Apprentice Crate", [SEALED_MADE_1] = "Sealed Apprentice Crate",
}

-- A fresh game. opts: prices = { [item] = copper }, owned = { [item] = n } (Syndicator),
-- bags = { [item] = n }, level (60), saved = CraftProfitDB, recipes = true for a tailor with Bolt of Linen Cloth.
local function game(opts)
	local g = { level = opts.level or 60, frames = {}, timers = {}, now = 100, bags = opts.bags or {}, favor = 100, quest = nil, lists = {} }
	local env = setmetatable({}, { __index = _G })
	env._G = env
	env.GetTime = function() return g.now end
	env.UnitName = function() return "Belle" end
	env.UnitLevel = function() return g.level end
	env.GetNormalizedRealmName = function() return "PvE" end
	env.UIParent = NewWidget("Frame")
	env.GameTooltip = NewWidget("GameTooltip")
	env.GameTooltip.lines = {}
	function env.GameTooltip:SetOwner() self.lines = {} end
	function env.GameTooltip:AddLine(t) self.lines[#self.lines + 1] = Plain(t) end
	function env.GameTooltip:AddDoubleLine(a, b) self.lines[#self.lines + 1] = Plain(a) .. " | " .. Plain(b) end
	env.UISpecialFrames = {}
	env.tinsert = table.insert
	env.SlashCmdList = {}
	env.IsModifiedClick = function() return false end
	env.hooksecurefunc = function() end
	env.ITEM_QUALITY_COLORS = {}
	env.CreateFrame = function(kind, name, parent, template)
		local f = NewWidget(kind, parent)
		if template and template:match("PanelTemplate") then
			f.TitleContainer = { TitleText = NewWidget("FontString", f) }
		end
		g.frames[#g.frames + 1] = f
		if name then env[name] = f end
		return f
	end
	env.C_Timer = { After = function(_, fn) g.timers[#g.timers + 1] = fn end }
	env.C_Item = {
		GetItemInfo = function(id) local n = names[id]; if n then return n, "|Hitem:" .. id .. "|h[" .. n .. "]|h", 1, nil, nil, nil, nil, nil, nil, 134400, nil, nil, nil, 0 end end,
		GetItemIconByID = function() return 134400 end,
		GetItemCount = function(id) return g.bags[id] or 0 end,
		RequestLoadItemDataByID = function() end,
	}
	env.C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { quantity = g.favor } end end }
	env.GetQuestID = function() return g.quest end
	local prices = opts.prices or {}
	env.Auctionator = {
		API = { v1 = {
			GetAuctionPriceByItemID = function(_, id) return prices[id] end,
			GetVendorPriceByItemID = function() return nil end,
			GetAuctionAgeByItemID = function() return 0 end,
			RegisterForDBUpdate = function() end,
			ConvertToSearchString = function(_, term) return term.searchString .. ";" .. term.quantity end,
			CreateShoppingList = function(_, name, terms) g.lists[name] = terms end,
		} },
		Database = { GetPriceHistory = function() return {} end },
	}
	local owned = opts.owned or {}
	env.Syndicator = { API = { GetInventoryInfoByItemID = function(id)
		return { characters = { { bags = owned[id] or 0, bank = 0, mail = 0 } }, warband = {} }
	end } }

	local ns = {}
	for _, file in ipairs({ "Data.lua", "CrateData.lua", "Core.lua", "Window.lua", "Plan.lua", "Farm.lua", "Buy.lua", "Crates.lua" }) do
		local chunk = assert(loadfile(DIR .. file))
		setfenv(chunk, env)
		chunk("CraftProfit", ns)
	end
	local db = opts.saved or {}
	if opts.recipes then
		db.characters = { ["Belle-PvE"] = { professions = { Tailoring = { skill = 100, recipes = {
			[BOLT_RECIPE] = { learned = true, item = BOLT, min = 1, max = 1, name = "Bolt of Linen Cloth", reagents = { { ids = { LINEN }, n = 2 } } },
		} } } } }
	end
	env.CraftProfitDB = db
	function g.fire(event, ...)
		for _, f in ipairs(g.frames) do
			if f.events[event] then f:Run("OnEvent", event, ...) end
		end
	end
	function g.timersRun()
		local list = g.timers
		g.timers = {}
		for _, fn in ipairs(list) do fn() end
	end
	g.fire("ADDON_LOADED", "CraftProfit")
	g.fire("PLAYER_LOGIN")
	g.timersRun()
	g.env, g.ns, g.db = env, ns, env.CraftProfitDB
	return g
end

local function row(rows, id)
	for i, r in ipairs(rows) do
		if r.id == id then return r, i end
	end
end

local PRICES = {
	[APPRENTICE_HERBS] = 3248, [APPRENTICE_FABRICS] = 4300,
	[SILVERLEAF] = 5, [PEACEBLOOM] = 10, [LINEN] = 40, [BOLT] = 300, [CURED_LIGHT_HIDE] = 2000,
}

run("crate data: every crate has bundles and a sealed crate with Favor", function()
	local g = game({ prices = PRICES })
	local n = 0
	for id, crate in pairs(g.ns.crates) do
		n = n + 1
		check("bundles " .. id, #crate.bundles >= 2, #crate.bundles)
		check("favor " .. id, g.ns.sealedFavor[crate.sealed] ~= nil, crate.sealed)
	end
	check("30 crates", n == 30, n)
	check("herbs bundle", g.ns.crates[APPRENTICE_HERBS].bundles[2][1] == SILVERLEAF and g.ns.crates[APPRENTICE_HERBS].bundles[2][2] == 20)
end)

run("ranking: cheapest bundle, crafting counted, gold per Favor", function()
	local g = game({ prices = PRICES, recipes = true })
	local rows = g.ns.CrateRows()
	local herbs, hi = row(rows, APPRENTICE_HERBS)
	check("herbs: silverleaf", herbs.bundle.id == SILVERLEAF, herbs.bundle.id)
	check("herbs: 5 Favor (guess: raw family)", herbs.favor == 5 and not herbs.bundle.sealedSeen, herbs.favor)
	check("herbs per Favor", math.abs(herbs.per - (3248 + 100) / 5) < 1e-6, herbs.per)
	local fabrics, fi = row(rows, APPRENTICE_FABRICS)
	check("fabrics: crafted bolts beat hides", fabrics.bundle.id == BOLT and fabrics.bundle.from == "craft", fabrics.bundle.id .. " " .. tostring(fabrics.bundle.from))
	check("fabrics: 20 bolts at 2 linen each", fabrics.fill == 20 * 2 * 40, fabrics.fill)
	check("fabrics: 10 Favor (guess: crafted family)", fabrics.favor == 10, fabrics.favor)
	check("fabrics per Favor", math.abs(fabrics.per - (4300 + 1600) / 10) < 1e-6, fabrics.per)
	check("fabrics before herbs", fi < hi, fi .. " " .. hi)
	check("cheapest two first", fi == 1 and hi == 2, fi .. " " .. hi)
	local ore = row(rows, APPRENTICE_ORE)
	check("ore: no crate price, none owned: unavailable", not ore.available)
end)

run("without the recipe the bolts are bought", function()
	local g = game({ prices = PRICES })
	local fabrics = row(g.ns.CrateRows(), APPRENTICE_FABRICS)
	check("hide bundle is cheaper than 20 bought bolts", fabrics.bundle.id == CURED_LIGHT_HIDE, fabrics.bundle.id)
end)

run("owned crate without an auction price is still available", function()
	local g = game({ prices = { [COPPER or 2770] = 3 }, owned = { [APPRENTICE_ORE] = 2 } })
	local ore = row(g.ns.CrateRows(), APPRENTICE_ORE)
	check("available", ore.available)
	check("per Favor from the bundle alone", ore.per and math.abs(ore.per - 20 * 3 / 5) < 1e-6, ore.per)
end)

run("plan owned and the Materials pane", function()
	local g = game({ prices = PRICES, recipes = true, owned = { [APPRENTICE_HERBS] = 3, [SILVERLEAF] = 15 } })
	g.ns.PlanOwnedCrates()
	check("plan holds 3 herb crates", g.db.cratePlan and g.db.cratePlan[APPRENTICE_HERBS] == 3)
	g.ns.PlanCrate(APPRENTICE_FABRICS, 1)
	g.ns.PlanCrate(APPRENTICE_FABRICS, 1)
	local list, total = g.ns.Materials()
	local by = {}
	for _, m in ipairs(list) do by[m.id] = m end
	check("5 crates, 15 + 20 Favor", total.crates == 5 and total.favor == 35, total.crates .. " " .. total.favor)
	check("herb crates owned: buy none", by[APPRENTICE_HERBS] and by[APPRENTICE_HERBS].buy == 0)
	check("fabric crates: buy 2", by[APPRENTICE_FABRICS] and by[APPRENTICE_FABRICS].buy == 2)
	check("silverleaf: need 60, buy 45", by[SILVERLEAF] and by[SILVERLEAF].need == 60 and by[SILVERLEAF].buy == 45)
	check("bolts crafted 40", by[BOLT] and by[BOLT].from == "craft" and by[BOLT].crafts == 40)
	check("linen for the bolts: 80", by[LINEN] and by[LINEN].need == 80 and by[LINEN].buy == 80)
	local expected = 2 * 4300 + 45 * 5 + 80 * 40
	check("spend", total.spend == expected, total.spend .. " vs " .. expected)

	-- The shopping list, from the pane opened beside /crates.
	g.env.SlashCmdList.CRAFTPROFITCRATES()
	local window = g.env.CraftProfitCratesFrame
	check("window shown", window and window:IsShown())
	g.ns.TogglePlan(window, g.ns.Money)
	local n = g.ns.ShoppingList()
	local terms = table.concat(g.lists.CraftProfit or {}, ",")
	check("shopping list: 3 items", n == 3, terms)
	check("shopping list has the crates", terms:find("Waylaid Crate: Apprentice Fabrics;2", 1, true), terms)
	check("shopping list has linen, not bolts", terms:find("Linen Cloth;80", 1, true) and not terms:find("Bolt", 1, true), terms)
end)

run("window: rows, clicks, tooltip, status", function()
	local g = game({ prices = PRICES, recipes = true, owned = { [APPRENTICE_HERBS] = 1 } })
	g.env.SlashCmdList.CRAFTPROFITCRATES()
	local window = g.env.CraftProfitCratesFrame
	local first
	for _, f in ipairs(g.frames) do
		if f.kind == "Button" and f.row and not first then first = f end
	end
	check("a row button", first ~= nil)
	check("first row is fabrics", first.row.id == APPRENTICE_FABRICS, first.row.id)
	check("bundle text", Plain(first.bundle.text):find("20 x Bolt of Linen Cloth craft %(Belle%)"), Plain(first.bundle.text))
	check("guess star", Plain(first.favor.text) == "10*", Plain(first.favor.text))
	first:Run("OnClick", "LeftButton")
	check("click plans one", g.db.cratePlan[APPRENTICE_FABRICS] == 1)
	check("name shows planned", Plain(first.name.text):find("^1x Apprentice Fabrics"), Plain(first.name.text))
	first:Run("OnClick", "RightButton")
	check("right-click unplans", g.db.cratePlan == nil)
	first:Run("OnEnter")
	local tip = table.concat(g.env.GameTooltip.lines, "\n")
	check("tooltip lists bundles", tip:find("> 20 x Bolt of Linen Cloth", 1, true) and tip:find("2 x Cured Light Hide", 1, true), tip)
	check("tooltip says guess", tip:find("guess", 1, true), tip)
	check("status counts the owned crate", Plain(window.status.text):find("Your 1 crate: 5 Favor"), Plain(window.status.text))
end)

run("learning: a fill keeps which sealed crate it made", function()
	local g = game({ prices = PRICES, bags = { [APPRENTICE_FABRICS] = 2, [BOLT] = 25 } })
	g.fire("BAG_UPDATE_DELAYED")
	-- Crate and bolts go in one update, the sealed crate comes in the next.
	g.bags[APPRENTICE_FABRICS], g.bags[BOLT] = 1, 5
	g.now = 101
	g.fire("BAG_UPDATE_DELAYED")
	check("nothing kept before the sealed crate", not (g.db.crates and g.db.crates.seen[APPRENTICE_FABRICS]))
	g.bags[SEALED_RAW_1] = 1
	g.now = 102
	g.fire("BAG_UPDATE_DELAYED")
	local seen = g.db.crates and g.db.crates.seen[APPRENTICE_FABRICS]
	check("kept per bundle", seen and seen[BOLT] == SEALED_RAW_1)
	local sealed, known = g.ns.CrateSealed(APPRENTICE_FABRICS, CURED_LIGHT_HIDE)
	check("other bundle follows the one seen", sealed == SEALED_RAW_1 and known)
	local fabrics = row(g.ns.CrateRows(), APPRENTICE_FABRICS)
	check("row uses it: 5 Favor", fabrics.favor == 5 and fabrics.bundle.sealedSeen, fabrics.favor)
end)

run("learning: a sealed crate long after the crate left is not a fill", function()
	local g = game({ prices = PRICES, bags = { [APPRENTICE_FABRICS] = 1 } })
	g.fire("BAG_UPDATE_DELAYED")
	g.bags[APPRENTICE_FABRICS] = 0
	g.fire("BAG_UPDATE_DELAYED")
	g.now = g.now + 60
	g.bags[SEALED_MADE_1] = 1
	g.fire("BAG_UPDATE_DELAYED")
	check("nothing kept", not (g.db.crates and g.db.crates.seen[APPRENTICE_FABRICS]))
end)

run("learning: two crate kinds leaving at once is not a fill", function()
	local g = game({ prices = PRICES, bags = { [APPRENTICE_FABRICS] = 1, [APPRENTICE_HERBS] = 1 } })
	g.fire("BAG_UPDATE_DELAYED")
	g.bags[APPRENTICE_FABRICS], g.bags[APPRENTICE_HERBS], g.bags[SEALED_MADE_1] = 0, 0, 1
	g.fire("BAG_UPDATE_DELAYED")
	check("nothing kept", not (g.db.crates and next(g.db.crates.seen or {})))
end)

run("learning: Favor from a turn-in", function()
	local g = game({ prices = PRICES })
	g.quest = 91899
	g.fire("QUEST_COMPLETE")
	g.favor = 107
	g.fire("QUEST_TURNED_IN", 91899)
	g.timersRun()
	check("kept 7 for the sealed crate", g.db.crates and g.db.crates.favor[SEALED_RAW_1] == 7)
	local herbs = row(g.ns.CrateRows(), APPRENTICE_HERBS)
	check("row uses it", herbs.favor == 7 and herbs.bundle.favorSeen, herbs.favor)
	-- Another quest's turn-in does not count.
	g.quest = 12345
	g.fire("QUEST_COMPLETE")
	g.favor = 200
	g.fire("QUEST_TURNED_IN", 12345)
	g.timersRun()
	check("other quest ignored", g.db.crates.favor[SEALED_RAW_1] == 7)
end)

run("level: crates above the character's level are not planned", function()
	local EXPERT_ORE, ARTISAN_ORE = 248692, 248697
	local prices = { [APPRENTICE_HERBS] = 3248, [SILVERLEAF] = 5, [EXPERT_ORE] = 20, [2776] = 100, [ARTISAN_ORE] = 7, [7911] = 50 }
	local g = game({ level = 15, prices = prices, owned = { [APPRENTICE_HERBS] = 1, [EXPERT_ORE] = 2, [ARTISAN_ORE] = 3 } })
	check("data: Expert needs 20, Artisan 35, Apprentice 10",
		g.ns.crates[EXPERT_ORE].level == 20 and g.ns.crates[ARTISAN_ORE].level == 35 and g.ns.crates[APPRENTICE_HERBS].level == 10)
	local rows = g.ns.CrateRows()
	local expert, ei = row(rows, EXPERT_ORE)
	local herbs, hi = row(rows, APPRENTICE_HERBS)
	check("expert unusable and unavailable", not expert.usable and not expert.available)
	check("herbs usable", herbs.usable and herbs.available)
	check("usable first though dearer per Favor", hi < ei and herbs.per > expert.per, hi .. " " .. ei)
	g.ns.PlanOwnedCrates()
	check("plan owned: only the herbs", g.db.cratePlan and g.db.cratePlan[APPRENTICE_HERBS] == 1
		and not g.db.cratePlan[EXPERT_ORE] and not g.db.cratePlan[ARTISAN_ORE])
	g.ns.PlanCrate(ARTISAN_ORE, 1)
	check("click does not plan it", not g.db.cratePlan[ARTISAN_ORE])
	g.env.SlashCmdList.CRAFTPROFITCRATES()
	local line
	for _, f in ipairs(g.frames) do
		if f.kind == "Button" and f.row and f.row.id == EXPERT_ORE then line = f end
	end
	check("row says the level", line and Plain(line.bundle.text) == "needs level 20", line and Plain(line.bundle.text))
	line:Run("OnEnter")
	local tip = table.concat(g.env.GameTooltip.lines, "\n")
	check("tooltip says the level", tip:find("Needs level 20 to fill (this character is 15).", 1, true), tip)
	check("status counts only the usable crate", Plain(g.env.CraftProfitCratesFrame.status.text):find("Your 1 crate: 5 Favor"), Plain(g.env.CraftProfitCratesFrame.status.text))
	-- Level up to 20: Expert becomes plannable.
	g.level = 20
	g.fire("PLAYER_LEVEL_UP", 20)
	g.timersRun()
	check("after level-up usable", row(g.ns.CrateRows(), EXPERT_ORE).usable)
	g.ns.PlanCrate(EXPERT_ORE, 1)
	check("and plannable", g.db.cratePlan[EXPERT_ORE] == 1)
end)

io.write(("%d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
