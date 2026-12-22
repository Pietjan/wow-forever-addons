-- Offline checks for ForeverJournal's Gold tab: its logic (recipes and
-- their profit, the plan and its materials, Waylaid Crates, the farm list,
-- what to sell) and its window.
--
--   lua5.1 scripts/foreverjournal-gold-test.lua        on stand-ins only
--   lua5.1 scripts/foreverjournal-gold-test.lua real   also on your own saved
--       data (CraftProfitDB, Auctionator's prices, Syndicator's bags), with
--       the code Gold was moved from (CraftProfit, SellAdvice) run beside it
--       on the same data and compared row by row. Auctionator and
--       Syndicator are their own code from the game's AddOns folder.
--
-- Item facts (name, quality, sell price) come from a stand-in for the game,
-- the same one for the old code and the new: what the game says of an item
-- in Forever is not checked here.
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

local function same(name, got, want)
	check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want)))
end

local function near(a, b)
	if a == nil or b == nil then
		return a == b
	end
	return math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a), math.abs(b))
end

local GAME = "/mnt/c/Program Files (x86)/World of Warcraft/_forever_/"
local SV = GAME .. "WTF/Account/PIETJAN/SavedVariables/"
local ADDONS = GAME .. "Interface/AddOns/"

local function Exists(path)
	local f = io.open(path, "rb")
	if f then f:close() end
	return f ~= nil
end

local function Copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in pairs(value) do out[k] = Copy(v) end
	return out
end

-- The Journal's files in its .toc's order, up to (not with) the first
-- that is not logic, into a fresh namespace.
local function LoadJournal(upTo)
	local ns = {}
	for line in io.lines("addons/ForeverJournal/ForeverJournal.toc") do
		local file = line:match("^([%w/]+%.lua)$")
		if file then
			if upTo and file == upTo then break end
			assert(loadfile("addons/ForeverJournal/" .. file))("ForeverJournal", ns)
		end
	end
	return ns
end

-- A stand-in that answers anything: a frame, a function, a field. Lets
-- old addon files that build windows at load run outside the game.
local Anything = setmetatable({}, {})
getmetatable(Anything).__index = function() return Anything end
getmetatable(Anything).__call = function() return Anything end

local function OldEnv()
	-- Lower-case game functions the old files call at load; the rest
	-- (issecretvalue and the like) must stay nil, as code tests for them.
	return setmetatable({ hooksecurefunc = function() end, tinsert = table.insert, GetMoneyString = false }, { __index = function(_, k)
		local v = _G[k]
		if v ~= nil then return v end
		if type(k) == "string" and k:match("^%u") then return Anything end
	end })
end

local function LoadOld(dir, files, env)
	local ns = {}
	for _, f in ipairs(files) do
		local chunk = assert(loadfile(dir .. f .. ".lua"))
		setfenv(chunk, env)
		chunk("Old", ns)
	end
	return ns
end


-- Stand-ins ----------------------------------------------------------------------
-- A stand-in game: Auctionator's prices and shopping list, Syndicator's bags,
-- Merchant's Favor, timers, frames and key bindings. The Journal's files load
-- in the .toc's order with the real crate data. What the game's functions
-- return in Forever is the stand-in's guess. The crate checks are
-- CraftProfit's (scripts/craftprofit-crates-test.lua), run on the Journal.

local DIR = "addons/ForeverJournal/"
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
function Widget:GetText()
	-- In game an empty font string gives nil (seen 2026-12-13); an edit box "".
	if self.kind == "FontString" and (self.text == nil or self.text == "") then return nil end
	return self.text or ""
end
function Widget:SetSize(w, h) self.width, self.height = w, h end
function Widget:GetHeight() return self.height end
function Widget:SetHeight(h) self.height = h end
function Widget:CreateTexture()
	local t = NewWidget("Texture", self)
	self.textures = self.textures or {}
	self.textures[#self.textures + 1] = t
	return t
end
function Widget:CreateFontString() return NewWidget("FontString", self) end
function Widget:RegisterEvent(e) self.events[e] = true end
function Widget:GetParent() return self.parent end
function Widget:SetParent(p) self.parent = p end
function Widget:ClearAllPoints() self.points, self.point = {}, nil end
function Widget:SetPoint(...)
	self.point = { ... }
	self.points = self.points or {}
	self.points[#self.points + 1] = self.point
end
function Widget:SetEnabled(v) self.enabled = v and true or false end
function Widget:SetDesaturated(v) self.desaturated = v end
function Widget:SetTexture(t) self.texture = t end
function Widget:IsVisible()
	local f = self
	while f do
		if not f.shown then return false end
		f = f.parent
	end
	return true
end
function Widget:HookScript(name, fn)
	local old = self.scripts[name]
	self.scripts[name] = function(...) if old then old(...) end return fn(...) end
end
function Widget:SetupMenu(fn) self.menuFn = fn end
function Widget:SetID(i) self.id = i end
function Widget:SetAlpha(a) self.alpha = a end
function Widget:GetTextWidth() return #tostring(self.text or "") * 6 end
function Widget:GetStringWidth() return #tostring(self.text or "") * 6 end
function Widget:SetWidth(w) self.width = w end
function Widget:GetWidth() return self.width end
function Widget:SetChecked(v) self.checked = v end
function Widget:GetFrameLevel() return self.level or 1 end
function Widget:SetFrameLevel(l) self.level = l end
function Widget:SetTexCoord(...) self.coords = { ... } end
function Widget:SetAtlas(a) self.atlas = a end
function Widget:SetNormalAtlas(a) self.normal = self.normal or NewWidget("Texture", self); self.normal.atlas = a end
function Widget:GetNormalTexture() return self.normal end
function Widget:SetHighlightAtlas(a, mode) self.highlightAtlas, self.highlightMode = a, mode end
function Widget:SetBlendMode(m) self.blend = m end
function Widget:RegisterCallback(event, fn, owner) self.callbacks = self.callbacks or {}; self.callbacks[event] = { fn, owner } end
function Widget:SetScrollPercentage(v) self.share = v end
function Widget:SetVisibleExtentPercentage(v) self.visibleShare = v end
function Widget:SetPanExtentPercentage(v) self.pan = v end
function Widget:GetChecked() return self.checked end

local function Plain(text)
	return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end


-- Stand-in game helpers for the window.
local function Helpers(g)
	-- Opens the Journal on Gold, sub-tab key, and lets the lists finish.
	function g.openGold(key)
		g.env.SlashCmdList.FOREVERJOURNAL("gold")
		-- The game sizes lists from their anchors; here each is 22 rows.
		for _, f in ipairs(g.frames) do
			if f.scripts.OnSizeChanged then
				f.height = 20 + 20 * 22
			end
		end
		g.work()
		local pane = g.root.goldPane
		if key then
			pane.SelectSub(key)
			g.work()
		end
		return pane
	end
	-- The shown row button of the current list for item id.
	function g.rowButton(pane, id)
		for _, f in ipairs(g.frames) do
			if f.cells and f.data and f:IsVisible() and f.parent.parent == pane and f.data.id == id then return f end
		end
	end
	function g.visibleRows()
		local out = {}
		for _, f in ipairs(g.frames) do
			if f.cells and f.data and f:IsVisible() and f.parent.parent == g.root.goldPane then out[#out + 1] = f end
		end
		table.sort(out, function(a, b) return a.point[5] > b.point[5] end)
		return out
	end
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
	local g = { level = opts.level or 60, frames = {}, timers = {}, now = 100, bags = opts.bags or {}, favor = 100, quest = nil, lists = {},
		clock = 0, bindings = {}, worn = opts.worn or {} }
	local env = setmetatable({}, { __index = _G })
	env._G = env
	env.GetTime = function() return g.now end
	env.issecretvalue = opts.issecretvalue
	env.UnitName = function() return "Belle" end
	env.UnitLevel = function() return g.level end
	env.GetNormalizedRealmName = function() return "PvE" end
	env.UIParent = NewWidget("Frame")
	env.GameTooltip = NewWidget("GameTooltip")
	env.GameTooltip.lines = {}
	function env.GameTooltip:SetOwner() self.lines = {} end
	function env.GameTooltip:AddLine(t) self.lines[#self.lines + 1] = Plain(t) end
	function env.GameTooltip:AddDoubleLine(a, b) self.lines[#self.lines + 1] = Plain(a) .. " | " .. Plain(b) end
	function env.GameTooltip:NumLines() return #self.lines end
	env.UISpecialFrames = {}
	env.StaticPopupDialogs = {}
	env.tinsert = table.insert
	env.SlashCmdList = {}
	env.IsModifiedClick = function() return false end
	env.hooksecurefunc = function() end
	env.ITEM_QUALITY_COLORS = {}
	env.ScrollBarMixin = { Event = { OnScroll = "OnScroll" } }
	env.CreateFrame = function(kind, name, parent, template)
		local f = NewWidget(kind, parent)
		f.template = template
		if template == "UICheckButtonTemplate" then
			f.Text = NewWidget("FontString", f)
		end
		if template and template:match("TabButtonTemplate") then
			rawset(parent, "Tabs", rawget(parent, "Tabs") or {})
			table.insert(rawget(parent, "Tabs"), f)
		end
		if template and (template:match("PanelTemplate") or template:match("PortraitFrame")) then
			f.TitleContainer = { TitleText = NewWidget("FontString", f) }
		end
		g.frames[#g.frames + 1] = f
		if name then env[name] = f end
		return f
	end
	g.tickers = {}
	env.C_Timer = {
		After = function(_, fn) g.timers[#g.timers + 1] = fn end,
		NewTicker = function(_, fn)
			local ticker = { fn = fn }
			function ticker:Cancel() self.cancelled = true end
			g.tickers[#g.tickers + 1] = ticker
			return ticker
		end,
	}
	env.C_Item = {
		GetItemInfo = function(id) local n = names[id]; if n then return n, "|Hitem:" .. id .. "|h[" .. n .. "]|h", 1, nil, nil, nil, nil, nil, nil, 134400, nil, nil, nil, 0 end end,
		GetItemIconByID = function() return 134400 end,
		GetItemCount = function(id) return g.bags[id] or 0 end,
		RequestLoadItemDataByID = function() end,
	}
	env.C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { quantity = g.favor } end end }
	-- Gear (opts.gear: id -> { name, slot, level }), as the game describes it.
	local gear = opts.gear or {}
	local itemInfo = env.C_Item.GetItemInfo
	env.C_Item.GetItemInfo = function(id)
		local piece = gear[id]
		if piece then
			return piece[1], "|Hitem:" .. id .. "|h[" .. piece[1] .. "]|h", 2, piece[3] or 20, 1, nil, nil, 1, piece[2], 100 + id % 100, 500, 4, 0, 2
		end
		return itemInfo(id)
	end
	env.C_Item.GetItemInfoInstant = function(id)
		local piece = gear[id]
		return id, nil, nil, piece and piece[2], nil, piece and 4 or nil
	end
	env.C_Item.DoesItemExistByID = function() return true end
	env.C_Item.GetItemStats = function() return {} end
	env.GetInventoryItemLink = function(_, slot) return g.worn[slot] end
	env.GetInventoryItemTexture = function(_, slot) return g.worn[slot] and 200 + slot end
	env.UnitClass = function() return "Shaman", "SHAMAN", 7 end
	env.UnitRace = function() return "Orc", "Orc", 2 end
	env.UnitFactionGroup = function() return "Horde" end
	env.tContains = function(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end
	-- No arrow given: an empty one, as when the Journal's own (Gear/Arrow.lua)
	-- did not load; the arrow's file then stands aside, as it does for
	-- ForeverUpgrades'.
	env.UpgradeArrow = opts.arrow or {}
	env.ForeverData = opts.fd
	env.GetQuestID = function() return g.quest end
	local prices = opts.prices or {}
	env.Auctionator = {
		API = { v1 = {
			GetAuctionPriceByItemID = function(_, id) return prices[id] end,
			GetVendorPriceByItemID = function() return nil end,
			GetAuctionAgeByItemID = function() return 0 end,
			RegisterForDBUpdate = function(_, fn) g.dbUpdate = fn end,
			ConvertToSearchString = function(_, term) return term.searchString .. ";" .. term.quantity end,
			CreateShoppingList = function(_, name, terms) g.lists[name] = terms end,
		} },
		Database = { GetPriceHistory = function(_, id) return (opts.history or {})[tonumber(id)] or {} end },
	}
	local owned = opts.owned or {}
	local bag = {}
	for id, n in pairs(owned) do
		bag[#bag + 1] = { itemID = id, itemCount = n, itemLink = "|Hitem:" .. id .. "|h[" .. (names[id] or id) .. "]|h" }
	end
	-- opts.chars: more of Syndicator's characters, key -> its record.
	local chars = { ["Belle-PvE"] = { bags = { bag }, bank = {}, mail = {}, equipped = {}, details = {} } }
	for key, record in pairs(opts.chars or {}) do chars[key] = record end
	env.Syndicator = { API = {
		GetAllCharacters = function()
			local keys = {}
			for key in pairs(chars) do keys[#keys + 1] = key end
			table.sort(keys)
			return keys
		end,
		GetByCharacterFullName = function(key) return chars[key] end,
	} }
	g.server = 1800000000
	env.GetServerTime = function() return g.server end
	env.AltNagDB = opts.altnag

	env.debugprofilestop = function() g.clock = g.clock + 1 return g.clock end
	env.GetCurrentBindingSet = function() return 1 end
	env.InCombatLockdown = function() return false end
	env.GetBindingAction = function(key) return g.bindings[key] end
	env.GetBindingKey = function(action) for k, a in pairs(g.bindings) do if a == action then return k end end end
	env.SetBinding = function(key, action) g.bindings[key] = action return true end
	env.SaveBindings = function() g.saved = true end
	env.UnitGUID = function() return "Player-1" end
	env.IsShiftKeyDown = function() return g.shift end
	env.ChatFrameUtil = { InsertLink = function(link) g.linked = link return true end }
	env.MenuUtil = { CreateContextMenu = function(owner, build)
		local root = { items = {} }
		function root:CreateButton(text, fn) self.items[#self.items + 1] = { text = text, fn = fn } end
		build(owner, root)
		g.menu = root.items
	end }
	env.PanelTemplates_SetNumTabs = function(frame, n) frame.numTabs = n end
	env.PanelTemplates_SetTab = function(frame, i) frame.selectedTab = i end
	env.PanelTemplates_TabResize = function() end
	env.PanelTemplates_DisableTab = function(frame, i) frame.Tabs[i].isDisabled = true end

	local ns = {}
	for line in io.lines(DIR .. "ForeverJournal.toc") do
		local file = line:match("^([%w/]+%.lua)$")
		if file then
			local chunk = assert(loadfile(DIR .. file))
			setfenv(chunk, env)
			chunk("ForeverJournal", ns)
		end
	end
	local db = opts.saved or {}
	if opts.recipes then
		db.characters = { ["Belle-PvE"] = { professions = { Tailoring = { skill = 100, recipes = {
			[BOLT_RECIPE] = { learned = true, item = BOLT, min = 1, max = 1, name = "Bolt of Linen Cloth", reagents = { { ids = { LINEN }, n = 2 } } },
		} } } } }
	end
	env.CraftProfitDB = db
	-- Work's driver: frames' OnUpdate until no job is left, the clock
	-- moving 1 ms each time it is read.
	function g.work(limit)
		local frames = 0
		while ns.Work.Busy("gold") or ns.Work.Busy("plan") or ns.Work.Busy("dungeon") do
			frames = frames + 1
			for _, f in ipairs(g.frames) do f:Run("OnUpdate", 0.016) end
			if frames > (limit or 100000) then break end
		end
		return frames
	end
	-- The Gear finder's ticker, until its pass is done.
	function g.gearWork()
		local turns = 0
		repeat
			local live = false
			if ns.Work.Busy("gearScan") then
				live = true
				for _, f in ipairs(g.frames) do f:Run("OnUpdate", 0.016) end
			end
			for _, ticker in ipairs(g.tickers) do
				if not ticker.cancelled then
					live = true
					ticker.fn()
				end
			end
			turns = turns + 1
		until not live or turns > 1000
	end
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
	g.fire("ADDON_LOADED", "ForeverJournal")
	g.fire("PLAYER_LOGIN")
	g.timersRun()
	g.env, g.root, g.ns, g.db = env, ns, ns.Gold, ns.Gold.db
	Helpers(g)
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

run("record: professions the character no longer has are dropped", function()
	local g = game({ recipes = true })
	local book = g.root.Gold.db.characters["Belle-PvE"].professions
	book.Herbalism = { skill = 21, max = 75, recipes = {} }
	book.Cooking = { skill = 1, max = 75, recipes = {} }
	book["Something Forever"] = { skill = 5, recipes = {} } -- a name without a known skill line
	-- Nothing answers: the skills may not be loaded, nothing dropped.
	local lines = {}
	g.env.C_SkillInfo = { GetSkillLineInfoByID = function(id) return lines[id] end }
	g.fire("SKILL_LINES_CHANGED")
	check("no skill answers: all kept", book.Herbalism and book.Cooking and book.Tailoring)
	-- Tailoring and Cooking learned, Herbalism not.
	lines[197], lines[185] = { name = "Tailoring" }, { name = "Cooking" }
	g.fire("SKILL_LINES_CHANGED")
	check("dropped Herbalism gone, the learned ones and the unknown name kept", book.Herbalism == nil and book.Cooking ~= nil
		and book.Tailoring ~= nil and book["Something Forever"] ~= nil)
	-- At login, a little after entering the world.
	book.Herbalism = { skill = 21, max = 75, recipes = {} }
	g.fire("PLAYER_ENTERING_WORLD")
	check("entering the world: not at once", book.Herbalism ~= nil)
	g.timersRun()
	check("entering the world: dropped a moment later", book.Herbalism == nil)
	-- Another character's record is left alone.
	g.root.Gold.db.characters["Nora-PvE"] = { professions = { Herbalism = { skill = 300, recipes = {} } } }
	g.fire("SKILL_LINES_CHANGED")
	check("another character's professions kept", g.root.Gold.db.characters["Nora-PvE"].professions.Herbalism ~= nil)
end)

run("vendor recipes: kept with the vendor's name, or without when the game hides it", function()
	local SECRET = {}
	local function visit(npc)
		local g = game({ issecretvalue = function(v) return v == SECRET end })
		local gold = g.root.Gold
		local pattern
		for _, list in pairs(gold.patterns) do pattern = pattern or list[1] end
		g.env.UnitName = function(unit) if unit == "npc" then return npc end return "Belle" end
		g.env.GetMerchantNumItems = function() return 1 end
		g.env.GetMerchantItemID = function() return pattern end
		g.env.GetMerchantItemInfo = function() return "Pattern", nil, 500, 1, 1, true, nil, false end
		gold.RecordMerchant()
		return gold.db.vendor[pattern]
	end
	local known, hidden, none = visit("Mahu"), visit(SECRET), visit(nil)
	same("named vendor", known and known.vendor, "Mahu")
	same("hidden name", hidden and hidden.vendor, "a vendor")
	same("hidden name: the price is kept", hidden and hidden.cost, 500)
	same("no name", none and none.vendor, "a vendor")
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

	local n = g.ns.ShoppingList()
	local terms = table.concat(g.lists.ForeverJournal or {}, ",")
	check("shopping list: 3 items", n == 3, terms)
	check("shopping list has the crates", terms:find("Waylaid Crate: Apprentice Fabrics;2", 1, true), terms)
	check("shopping list has linen, not bolts", terms:find("Linen Cloth;80", 1, true) and not terms:find("Bolt", 1, true), terms)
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
	local pane = g.openGold("crates")
	local line = g.rowButton(pane, EXPERT_ORE)
	check("expert row dimmed", line and line.icon.desaturated, line and tostring(line.icon.desaturated))
	check("its + is off", line and line.plus.enabled == false)
	line:Run("OnEnter")
	local tip = table.concat(g.env.GameTooltip.lines, "\n")
	check("tooltip says the level", tip:find("Needs level 20 to fill (this character is 15).", 1, true), tip)
	-- Level up to 20: Expert becomes plannable.
	g.level = 20
	g.fire("PLAYER_LEVEL_UP", 20)
	g.timersRun()
	check("after level-up usable", row(g.ns.CrateRows(), EXPERT_ORE).usable)
	g.ns.PlanCrate(EXPERT_ORE, 1)
	check("and plannable", g.db.cratePlan[EXPERT_ORE] == 1)
end)


run("journal: saved data copied from CraftProfit once", function()
	local g = game({ prices = PRICES, saved = { show = "learnable", plan = { [7] = 2 } } })
	check("copied", g.db.copiedFrom == "CraftProfit" and g.db.show == "learnable" and g.db.plan[7] == 2)
	local journal = g.env.ForeverJournalDB
	g.env.CraftProfitDB = { show = "all" }
	g.fire("ADDON_LOADED", "ForeverJournal")
	check("not copied again", g.root.Gold.db.show == "learnable", g.root.Gold.db.show)
	check("same table", g.env.ForeverJournalDB == journal)
end)

run("journal: Ctrl-J only when free", function()
	local g = game({ prices = PRICES })
	g.fire("PLAYER_ENTERING_WORLD")
	g.timersRun()
	check("bound", g.bindings["CTRL-J"] == "FOREVERJOURNAL_TOGGLE", g.bindings["CTRL-J"])
	local h = game({ prices = PRICES })
	h.bindings["CTRL-J"] = "SOMETHING"
	h.fire("PLAYER_ENTERING_WORLD")
	h.timersRun()
	check("taken key left alone", h.bindings["CTRL-J"] == "SOMETHING")
	h.bindings["CTRL-J"] = nil
	h.fire("PLAYER_ENTERING_WORLD")
	h.timersRun()
	check("asked once: a key you cleared stays clear", h.bindings["CTRL-J"] == nil)
	-- An older default key tried before: Ctrl-J is tried once more.
	local k = game({ prices = PRICES })
	k.root.db.keyGiven = { account = "CTRL-L" }
	k.fire("PLAYER_ENTERING_WORLD")
	k.timersRun()
	check("new default key tried after the old", k.bindings["CTRL-J"] == "FOREVERJOURNAL_TOGGLE", k.bindings["CTRL-J"])
end)

run("journal: window, tabs, Craft list, plan", function()
	local g = game({ prices = PRICES, recipes = true })
	local pane = g.openGold()
	local window = g.env.ForeverJournalFrame
	check("window shown", window and window:IsShown())
	check("five tabs", window.numTabs == 5 and #window.Tabs == 5, window.numTabs)
	check("Gold selected", window.selectedTab == 2, window.selectedTab)
	check("every tab built: none off", not window.Tabs[1].isDisabled and not window.Tabs[2].isDisabled)
	check("four sub-tabs, Craft first", pane.numTabs == 4 and pane.selectedTab == 1)
	local bolt = g.rowButton(pane, BOLT_RECIPE)
	check("bolt row", bolt ~= nil)
	check("bolt profit text", bolt and Plain(bolt.cells[2].text) == "2s 05c", bolt and Plain(bolt.cells[2].text))
	bolt.plus:Run("OnClick")
	g.work()
	check("+ plans one", g.db.plan and g.db.plan[BOLT_RECIPE] == 1)
	check("name shows planned", Plain(bolt.cells[1].text):find("^1x Bolt of Linen Cloth"), Plain(bolt.cells[1].text))
	local linen
	for _, f in ipairs(g.frames) do
		if f.cells and f.data and f.data.id == LINEN and f.data.need then linen = f end
	end
	check("plan lists linen to buy", linen and linen.data.need == 2 and linen.data.buy == 2, linen and linen.data.need)
	bolt:Run("OnClick", "RightButton")
	local menu = {}
	for _, item in ipairs(g.menu or {}) do menu[#menu + 1] = item.text end
	check("menu", table.concat(menu, ",") == "Open page,Link in chat,Plan one more,Plan one fewer", table.concat(menu, ","))
	g.menu[4].fn()
	check("menu unplans", g.db.plan == nil)
	g.shift = true
	bolt:Run("OnClick", "LeftButton")
	g.shift = false
	check("shift-click links", g.linked and g.linked:find("Bolt of Linen Cloth", 1, true), g.linked)
	bolt:Run("OnClick", "LeftButton")
	check("click selects", bolt.selected:IsShown())
	bolt:Run("OnEnter")
	local tip = table.concat(g.env.GameTooltip.lines, "\n")
	check("tooltip: parts and profit", tip:find("2 x Linen Cloth", 1, true) and tip:find("Profit", 1, true), tip)
	pane.searchText = "zzz"
	pane.Search()
	check("search filters", #g.visibleRows() == 0, #g.visibleRows())
	pane.searchText = "bolt"
	pane.Search()
	check("search finds", #g.visibleRows() == 1, #g.visibleRows())
end)

run("journal: Crates sub-tab", function()
	local g = game({ prices = PRICES, recipes = true, owned = { [APPRENTICE_HERBS] = 1 } })
	local pane = g.openGold("crates")
	check("Crates selected", pane.selectedTab == 3, pane.selectedTab)
	local rows = g.visibleRows()
	check("first row is fabrics", rows[1] and rows[1].data.id == APPRENTICE_FABRICS, rows[1] and rows[1].data.id)
	check("per Favor", rows[1] and Plain(rows[1].cells[2].text) == "5s 90c", rows[1] and Plain(rows[1].cells[2].text))
	rows[1].plus:Run("OnClick")
	check("+ plans a crate", g.db.cratePlan[APPRENTICE_FABRICS] == 1)
	rows[1]:Run("OnEnter")
	local tip = table.concat(g.env.GameTooltip.lines, "\n")
	check("tooltip lists bundles", tip:find("> 20 x Bolt of Linen Cloth", 1, true) and tip:find("2 x Cured Light Hide", 1, true), tip)
	check("tooltip says guess", tip:find("guess", 1, true), tip)
	g.ns.PlanOwnedCrates()
	check("plan owned", g.db.cratePlan[APPRENTICE_HERBS] == 1)
end)

run("table: sorting by a header, again reverses, no value last", function()
	local g = game({ prices = PRICES })
	local parent = g.env.CreateFrame("Frame")
	local t = g.root.Table(parent, {
		columns = {
			{ key = "name", label = "Name", width = 100, value = function(r) return r.name end },
			{ key = "n", label = "N", width = 50, down = true, value = function(r) return r.n end },
		},
		name = function(r) return r.name end,
	})
	t.frame:SetHeight(20 + 20 * 10)
	t:SetRows({ { name = "b", n = 5 }, { name = "C", n = nil }, { name = "a", n = 10 } })
	local function order()
		local out = {}
		for _, r in ipairs(t.ordered) do out[#out + 1] = r.name end
		return table.concat(out)
	end
	check("own order first", order() == "bCa", order())
	-- room: the column names (and rows) keep that much clear at the right.
	local roomy = g.root.Table(parent, { columns = {
		{ key = "name", label = "Name", width = 100 }, { key = "n", label = "N", width = 50 },
	}, room = 12, name = function(r) return r.name end })
	check("room: the last column 12 further in", roomy.headers[2].points[1][4] == t.headers[2].points[1][4] - 12,
		roomy.headers[2].points[1][4] .. " " .. t.headers[2].points[1][4])
	t.headers[2]:Run("OnClick")
	check("most first", order() == "abC", order())
	t.headers[2]:Run("OnClick")
	check("reversed, no value still last", order() == "baC", order())
	t.headers[1]:Run("OnClick")
	check("names, case ignored", order() == "abC", order())
	-- The arrow is the scroll bar's chevron: up for least first.
	check("header marks the sort: the arrow on Name, least first", t.headers[1].text.text == "Name" and t.headers[1].arrow.shown
		and tostring(t.headers[1].arrow.atlas):find("arrow%-top") ~= nil and not t.headers[2].arrow.shown, t.headers[1].arrow.atlas)
	t.headers[1]:Run("OnClick")
	check("header marks the sort: down for most first", tostring(t.headers[1].arrow.atlas):find("arrow%-bottom") ~= nil, t.headers[1].arrow.atlas)
	-- Columns from the right; the name stretches from the left edge to the
	-- next column, so a wider list gives the name the room.
	local name, second = t.headers[1].points, t.headers[2].points
	check("the name column: from the left edge to the next column", #name == 2 and name[2][1] == "LEFT"
		and name[1][1] == "TOPRIGHT" and second[1][1] == "TOPRIGHT" and name[1][4] == second[1][4] - t.columns[2].width,
		name[1][4] .. " " .. second[1][4])
	t.frame:Run("OnMouseWheel", -1)
	check("wheel cannot scroll past a list that fits", t.offset == 0, t.offset)
end)


-- Gear ---------------------------------------------------------------------------

local ROBE, BOOTS, OLD_BOOTS, BELT = 9001, 9002, 9003, 9004
local GEAR = { [ROBE] = { "Stand-in Robe", "INVTYPE_ROBE" }, [BOOTS] = { "Stand-in Boots", "INVTYPE_FEET" },
	[OLD_BOOTS] = { "Old Boots", "INVTYPE_FEET" }, [BELT] = { "Stand-in Belt", "INVTYPE_WAIST" } }

-- ForeverData, as far as Gear asks it: three pieces from a vendor, a belt
-- with no known source.
local function GearData()
	local items = {}
	for id, piece in pairs(GEAR) do items[id] = { id = id, name = piece[1], class = 4, requiredLevel = 1 } end
	return {
		RequireContract = function() return true end,
		IDs = function() return { ROBE, BOOTS, OLD_BOOTS, BELT } end,
		Item = function(id) return items[id] end,
		Vendors = function(id) return id ~= BELT and { { npc = 1 } } or {} end,
		Drops = function() return {} end,
		QuestsOf = function() return {} end,
		ZonesOf = function() return { 14 } end,
		Npc = function() return { name = "Vendor Vic", minLevel = 30 } end,
		Zone = function() return { name = "Durotar" } end,
		Quest = function() end,
		Object = function() end,
	}
end

-- UpgradeArrow, as far as Gear asks it: the robe gains 3, the boots 1.5
-- over the old boots worn, which gain nothing.
local function Arrow()
	local score = { [ROBE] = 5, [BOOTS] = 3.5, [OLD_BOOTS] = 2, [BELT] = 1 }
	local against = { [ROBE] = 2, [BOOTS] = 2, [OLD_BOOTS] = 2, [BELT] = 2 }
	local arrow = {}
	function arrow.Evaluate(link)
		local id = tonumber(link:match("item:(%d+)"))
		return { score = score[id], against = against[id], upgrade = score[id] > against[id] }
	end
	function arrow.OnChange(fn) arrow.changed = fn end
	function arrow.Spec() return "ele", "Elemental", "damage", "Damage", false end
	function arrow.Specs() return { { id = "ele", name = "Elemental", role = "damage", roleName = "Damage" } } end
	function arrow.SpecSet() return nil end
	function arrow.Sets() return {} end
	function arrow.Weights() return {} end
	function arrow.Roles() return { { key = "damage", name = "Damage" } } end
	local styles = { { key = "any", name = "Any" }, { key = "shield", name = "One-hander and shield" },
		{ key = "twohand", name = "Two-hander" }, { key = "dual", name = "Dual wield" } }
	local style = styles[1]
	function arrow.Styles() return styles end
	function arrow.Style() return style.key, style.name end
	function arrow.SetStyle(_, key)
		for _, s in ipairs(styles) do
			if s.key == key then
				style = s
				return true
			end
		end
		return nil, "no such weapon style"
	end
	return arrow
end

local function GearGame(opts)
	opts.gear, opts.fd, opts.arrow = GEAR, GearData(), Arrow()
	opts.worn = { [8] = "|Hitem:" .. OLD_BOOTS .. "|h[Old Boots]|h" }
	local g = game(opts)
	function g.openGear()
		g.env.SlashCmdList.FOREVERJOURNAL("gear")
		for _, f in ipairs(g.frames) do
			if f.scripts.OnSizeChanged then f.height = 20 + 20 * 22 end
		end
		g.gearWork()
		g.root.gearPane.Refresh()
		return g.root.gearPane
	end
	function g.gearRows()
		local out = {}
		for _, f in ipairs(g.frames) do
			if f.cells and f.data and f:IsVisible() and f.parent.parent == g.root.gearPane then out[#out + 1] = f end
		end
		return out
	end
	function g.tile(group)
		for _, f in ipairs(g.frames) do
			if f.group == group and f.best and f:IsVisible() then return f end
		end
	end
	return g
end

run("gear: without scoring the tab says what it needs", function()
	local g = game({ prices = PRICES })
	g.env.SlashCmdList.FOREVERJOURNAL("gear")
	local window = g.env.ForeverJournalFrame
	check("Gear selected", window.selectedTab == 3, window.selectedTab)
	check("needs", g.root.Gear.Needs() == "Gear scoring (Gear/Arrow.lua) did not load.", g.root.Gear.Needs())
	local needs = g.root.gearPane.needs
	check("shown in the tab", needs.shown and needs.text == "Gear scoring (Gear/Arrow.lua) did not load.", needs.text)
end)

run("gear: slots, best upgrade, slot list", function()
	local g = GearGame({ prices = PRICES })
	local pane = g.openGear()
	check("pass done", g.root.Gear.phase == "done", g.root.Gear.phase)
	local chest, feet, waist = g.tile("Chest"), g.tile("Feet"), g.tile("Waist")
	check("chest tile: the robe, +3.0", chest and chest.name.text:find("Stand-in Robe", 1, true) and Plain(chest.gain.text) == "+3.0", chest and Plain(chest.gain.text))
	check("feet tile: worn icon and +1.5", feet and feet.worn[1].texture == 208 and Plain(feet.gain.text) == "+1.5", feet and Plain(feet.gain.text))
	check("waist: no known source, so nothing: dimmed", waist and Plain(waist.gain.text) == "-" and waist.alpha == 0.55, waist and Plain(waist.gain.text))
	feet:Run("OnClick")
	local rows = g.gearRows()
	check("feet list: the boots only", #rows == 1 and rows[1].data.id == BOOTS, #rows)
	check("three columns, no per gold", rows[1] and #rows[1].cells == 3, rows[1] and #rows[1].cells)
	check("its source", rows[1] and Plain(rows[1].cells[3].text) == "Vendor: Vendor Vic, Durotar", rows[1] and Plain(rows[1].cells[3].text))
	check("slot kept", g.root.db.window.gearSlot == "Feet")
	check("no + or - outside the auction house list", rows[1] and rows[1].plus == nil and rows[1].minus == nil)
	-- The slots in the character window's order, top to bottom; an open
	-- slot's upgrades under its header.
	local order = {}
	local function Top(f) return f.points[1][5] end -- TOPLEFT, list, TOPLEFT, x, y
	local shown = {}
	for _, f in ipairs(g.frames) do
		if (f.group and f.best or f.cells and f.data) and f:IsVisible() and f.parent.parent == pane then shown[#shown + 1] = f end
	end
	table.sort(shown, function(a, b) return Top(a) > Top(b) end)
	for _, f in ipairs(shown) do order[#order + 1] = f.cells and ("  " .. f.data.name) or f.group end
	same("slots in order, Feet open with its boots", table.concat(order, ","),
		"Head,Neck,Shoulder,Back,Chest,Wrist,Hands,Waist,Legs,Feet,  Stand-in Boots,Finger,Trinket,Weapon,Off hand,Ranged")
	check("an open slot shows -, a folded one +", tostring(feet.state.atlas):find("minus") and tostring(chest.state.atlas):find("plus"),
		tostring(feet.state.atlas))

	-- Clicking an upgrade: the side pane shows it.
	rows[1]:Run("OnClick", "LeftButton")
	local d = pane.details
	check("side pane: the upgrade's name, its slot, its points", Plain(d.ways.text) == "Vendor: Vendor Vic, Durotar"
		and rows[1].selected:IsShown() and not d.hint:IsShown(), Plain(d.ways.text))
	check("side pane: no plan buttons outside the auction house list", not d.plan:IsShown())
	rows[1]:Run("OnEnter")
	local tip = table.concat(g.env.GameTooltip.lines, "\n")
	check("tooltip: points and where from", tip:find("Upgrade +1.5", 1, true) and tip:find("Vendor: Vendor Vic, Durotar", 1, true), tip)

	-- Folding the slot again: its upgrades go.
	feet:Run("OnClick")
	check("Feet folded: no upgrade rows", #g.gearRows() == 0 and tostring(feet.state.atlas):find("plus") ~= nil, #g.gearRows())
	-- The search box finds upgrades in every slot, folded or not.
	pane.searchText = "robe"
	pane.Search()
	local found = g.gearRows()
	check("search: the robe, from the folded Chest", #found == 1 and found[1].data.id == ROBE, #found)
	pane.searchText = nil
	pane.Search()
end)

-- The look (UI/Style.lua): the game's templates, one row art, the game's
-- scroll bar, the weights where the slot's list is. The other tabs' insets
-- are checked in their own tests.
run("look: window, insets, rows, scroll bar, weights", function()
	local g = GearGame({ prices = PRICES, recipes = true })
	local pane = g.openGold("craft")
	local window = g.env.ForeverJournalFrame
	check("the window is the game's portrait frame", window and window.template == "PortraitFrameTemplate", window and window.template)
	check("Gold: the character window's panes, the plan in the side pane", pane.split.width == 300
		and tostring(pane.split.leftArt.atlas):find("general%-bg") ~= nil and tostring(pane.split.rightArt.atlas):find("stat%-bg") ~= nil
		and pane.split.right:IsShown() and pane.split.divider:IsShown(), pane.split.width)
	-- The band is a row of its own: the panes, their divider and the line
	-- between start under it; the fold arrow is in it.
	local function Y(region, point)
		for _, p in ipairs(region.points or {}) do
			if p[1] == point then return p[5] end
		end
	end
	local fold = pane.split.fold.points[1]
	local search = window.search
	check("search box: the dropdowns' height and text holder art", search.height == 25 and search.holder.atlas == "common-dropdown-textholder"
		and search.holder.points[1][2] == -8 and search.holder.points[2][3] == -9, tostring(search.height))
	check("band: the panes and the divider start under it", Y(pane.split.leftArt, "TOPLEFT") == 4
		and Y(pane.split.divider, "TOP") == 4 and pane.split.edge ~= nil,
		tostring(Y(pane.split.leftArt, "TOPLEFT")) .. " " .. tostring(Y(pane.split.divider, "TOP")))
	-- The fold arrow in the left pane's top right corner, over the column
	-- names' right end, which the list keeps clear.
	check("fold arrow: at the left pane's right, on the column names", fold[1] == "TOPRIGHT" and fold[2] == pane.split.left
		and fold[3] == "TOPRIGHT" and fold[5] == -1, fold[1] .. " " .. tostring(fold[5]))
	-- The lists start a little down: the names' line level with the plan's
	-- title line.
	local listTop, planTop
	for _, f in ipairs(g.frames) do
		local list = f.arrow and f.text and f.parent -- a column name's list
		local at = list and list.points and list.points[1]
		if at and at[2] == pane.split.left then listTop = at[5] end
		if at and at[2] == pane.split.right then planTop = at[5] end
	end
	check("Gold: the list 16 down, the plan's list under its summary", listTop == -19 and planTop == -123, tostring(listTop) .. " " .. tostring(planTop))
	-- The strip is a row of its own too: the panes and the divider end
	-- above it, at a line.
	check("strip: the panes and the divider end over it, a line between", Y(pane.split.leftArt, "BOTTOMRIGHT") == -4
		and Y(pane.split.divider, "BOTTOM") == -4 and pane.split.bottomEdge ~= nil,
		tostring(Y(pane.split.leftArt, "BOTTOMRIGHT")) .. " " .. tostring(Y(pane.split.divider, "BOTTOM")))
	-- The sub-tabs stand on the panes' top line, in a row, over the line,
	-- their names lifted into the middle of their art.
	local tabs = rawget(pane, "Tabs")
	local first, second = tabs[1].points[1], tabs[2].points[1]
	check("sub-tabs: on the panes' top line, side by side, over the line", first[1] == "BOTTOMLEFT" and first[2] == pane and first[5] == 4
		and second[1] == "LEFT" and second[2] == tabs[1] and tabs[1].level > pane.split.edge.parent.level
		and tabs[1].deselectedTextY == 0 and tabs[1].selectedTextY == -4, first[5])
	-- The arrow folds the side pane away and back.
	pane.split.fold:Run("OnClick")
	check("fold: the side pane away, the left pane to the edge", pane.split.width == nil and not pane.split.right:IsShown()
		and not pane.split.divider:IsShown() and g.env.ForeverJournalDB.window.planFolded == true)
	pane.split.fold:Run("OnClick")
	check("fold again: the plan back", pane.split.width == 300 and pane.split.right:IsShown())

	-- A list's rows: the auction house's art.
	local row
	for _, f in ipairs(g.frames) do
		if f.cells and f:IsVisible() and f.parent.parent == pane then row = f break end
	end
	check("a row: the stats' band, the reputation list's light under the mouse and on the chosen row",
		row and tostring(row.band.atlas):find("line%-bounce") ~= nil
		and tostring(row.lit[2].atlas):find("linemouseover%-middle") ~= nil and row.lit[2].alpha == 0.1
		and tostring(row.selected[2].atlas):find("linemouseover%-middle") ~= nil and row.selected[2].alpha == 0.2,
		row and row.band and row.band.atlas)

	-- The lines: under the column names and along the list's bottom, both
	-- ends on that edge (not across the middle).
	local lines = {}
	for _, f in ipairs(row.parent.textures or {}) do
		if tostring(f.atlas):find("scrollline%-long") then lines[#lines + 1] = f end
	end
	local function On(line, edge, y)
		local a, b = line.points and line.points[1], line.points and line.points[2]
		return a and b and a[1] == "LEFT" and a[3] == edge .. "LEFT" and a[5] == y and b[1] == "RIGHT" and b[3] == edge .. "RIGHT" and b[5] == y
	end
	check("lines: one under the names, one along the bottom", #lines == 2 and On(lines[1], "TOP", -20) and On(lines[2], "BOTTOM", 0), #lines)

	-- The scroll bar: shown when the rows do not fit; moving it scrolls.
	local many = {}
	for i = 1, 60 do many[i] = { id = 100000 + i, name = ("Row %02d"):format(i) } end
	local list = g.root.Table(g.env.CreateFrame("Frame"), { columns = { { key = "name", label = "Name", width = 100, value = function(r) return r.name end } },
		name = function(r) return r.name end })
	list.frame.height = 20 + 20 * 10
	list:SetRows(many)
	check("bar shown: 60 rows, 10 fit", list.bar.shown and math.abs((list.bar.visibleShare or 0) - 10 / 60) < 1e-9, list.bar.visibleShare)
	local cb = list.bar.callbacks and list.bar.callbacks.OnScroll
	check("bar: moving it is listened to", cb ~= nil)
	if cb then
		cb[1](cb[2], 0.5)
		check("bar moved halfway: the list too", list.offset == 25, list.offset)
	end
	list.frame:Run("OnMouseWheel", -1)
	check("the wheel moves the bar with the list", list.offset == 28 and math.abs((list.bar.share or 0) - 28 / 50) < 1e-9, list.bar.share)
	list:SetRows({ many[1], many[2] })
	check("bar hidden when all rows fit", not list.bar.shown)

	-- Gear: its two insets; the weights take the slot list's place.
	local gear = g.openGear()
	check("Gear: the slots in the left pane, the chosen upgrade in the side pane", gear.split.width == 300, gear.split.width)
	local weightsButton
	for _, f in ipairs(g.frames) do
		if f.template == "UIPanelButtonTemplate" and f.text == "Weights" and f:IsVisible() then weightsButton = f end
	end
	check("Gear: a Weights button", weightsButton ~= nil)
	if not weightsButton then return end
	g.tile("Feet"):Run("OnClick")
	local function ListShown() return #g.gearRows() > 0 end
	check("before: the slot's list shown", ListShown())
	weightsButton:Run("OnClick")
	local weights
	for _, f in ipairs(g.frames) do
		if f.owner == gear and f.lines then weights = f end
	end
	check("Weights: an inset in the tab, shown", weights ~= nil and weights:IsShown())
	check("Weights: in the side pane instead of the upgrade, the list kept", not gear.details:IsShown() and ListShown())
	check("Weights: the title says the spec", weights and weights.title and tostring(weights.title.text):find("weights", 1, true) ~= nil,
		weights and weights.title and weights.title.text)
	weightsButton:Run("OnClick")
	check("Weights again: the upgrade's side pane back", gear.details:IsShown() and not weights:IsShown())
end)

run("gear: the auction house list plans gear on Gold's plan", function()
	local prices = { [ROBE] = 20000, [BOOTS] = 990000 }
	for k, v in pairs(PRICES) do prices[k] = v end
	local g = GearGame({ prices = prices })
	g.openGear()
	g.root.Gear.ShowAuction(true)
	g.gearWork()
	g.root.gearPane.Refresh()
	local chest = g.tile("Chest")
	check("chest tile in points per gold", chest and Plain(chest.gain.text) == "1.50/g", chest and Plain(chest.gain.text))
	check("boots over the cap: not listed", Plain(g.tile("Feet").gain.text) == "-", Plain(g.tile("Feet").gain.text))
	chest:Run("OnClick")
	local rows = g.gearRows()
	check("robe row with its price", rows[1] and rows[1].data.id == ROBE and Plain(rows[1].cells[4].text) == "2g 00s", rows[1] and Plain(rows[1].cells[4].text))
	check("per gold column", rows[1] and Plain(rows[1].cells[3].text) == "1.50", rows[1] and Plain(rows[1].cells[3].text))
	check("only the auction house list's rows shown", #rows == 1, #rows)
	rows[1].plus:Run("OnClick")
	check("planned", g.db.gearPlan and g.db.gearPlan[ROBE] == 1)
	check("row shows it", Plain(rows[1].cells[1].text):find("^1x Stand%-in Robe"), Plain(rows[1].cells[1].text))
	local list, total = g.ns.Materials()
	local robe
	for _, m in ipairs(list) do if m.id == ROBE then robe = m end end
	check("plan: one piece of gear, to buy at auction", total.gear == 1 and robe and robe.buy == 1 and robe.spend == 20000, robe and robe.spend)
	g.ns.ClearPlan()
	check("clear takes it off", g.db.gearPlan == nil)
end)

run("work: a long job is spread over frames", function()
	local g = game({ prices = PRICES })
	local W = g.root.Work
	local done
	W.Start("test", function()
		for _ = 1, 50 do W.Pause() end
		return "a", "b"
	end, function(x, y) done = x .. y end)
	local frames = 0
	while W.Busy("test") and frames < 1000 do
		frames = frames + 1
		for _, f in ipairs(g.frames) do f:Run("OnUpdate", 0.016) end
	end
	check("more than one frame", frames > 1, frames)
	check("every result handed on", done == "ab", done)
end)

-- Dungeons --------------------------------------------------------------------------

-- ForeverData, as far as Dungeons asks it: Wailing Caverns with a boss (the
-- robe, a world-drop belt) and a group encounter, a creature besides (the
-- boots); a raid; Scarlet Monastery as one wing.
local function DungeonData()
	local fd = GearData()
	local zones = {
		[718] = { name = "Wailing Caverns", instance = "dungeon" }, [2159] = { name = "Onyxia's Lair", instance = "raid" },
		[796] = { name = "Scarlet Monastery", instance = "dungeon" }, [796003] = { name = "Scarlet Monastery - Armory", instance = "dungeon", parent = 796 },
	}
	local items = {
		[ROBE] = { id = ROBE, name = "Stand-in Robe", quality = 3, available = true, requiredLevel = 18 },
		[BOOTS] = { id = BOOTS, name = "Stand-in Boots", quality = 2, available = true, requiredLevel = 1 },
		[BELT] = { id = BELT, name = "Stand-in Belt", quality = 2, available = true, widespread = true },
		[LINEN] = { id = LINEN, name = "Linen Cloth", quality = 1, available = true },
	}
	local loot = {
		[1] = { { item = ROBE, method = "drop", chance = 15 }, { item = BELT, method = "drop", chance = 2 }, { item = LINEN, method = "skinning", chance = 50 } },
		[2] = { { item = BOOTS, method = "drop", chance = 2.5 }, { item = LINEN, method = "drop", chance = 20 } },
		[3] = { { item = BOOTS, method = "drop", chance = 4 } },
	}
	local npcs = { [1] = "Lady Anacondra", [2] = "Deviate Ravager", [3] = "Herod" }
	fd.Encounters = function(area)
		if area == 718 then return { { name = "Lady Anacondra", npcs = { 1 } }, { name = "The Group", npcs = {} } }, true end
		if area == 796003 then return { { name = "Herod", npcs = { 3 } } }, true end
		if area == 2159 then return { { name = "Onyxia", npcs = {} } }, true end
		return {}, true
	end
	fd.Inside = function(area)
		if area == 718 then return { 1, 2 }, true end
		if area == 796003 then return { 3 }, true end
		return {}, true
	end
	fd.IDs = function(kind) if kind == "zone" then return { 718, 2159, 796, 796003 } end return { ROBE, BOOTS, OLD_BOOTS, BELT } end
	fd.Zone = function(id) return zones[id] end
	fd.Wings = function(id) return id == 796 and { 796003 } or {} end
	fd.ZoneLevels = function(id) if id == 718 then return 19, 21, true end if id == 796003 then return 36, 38, true end return nil, nil, true end
	fd.FinderLevel = function(id) return ({ [718] = 17, [2159] = 60 })[id] end
	fd.Npc = function(id) return { name = npcs[id] or "Vendor Vic", maxLevel = 20, minLevel = 30 } end
	fd.Loot = function(_, id) return loot[id] or {} end
	fd.Item = function(id) return items[id] end
	return fd
end


run("dungeons: instances, bosses in order, drops and filters", function()
	local g = game({ prices = PRICES, gear = GEAR, fd = DungeonData(), arrow = Arrow(), level = 20 })
	g.env.SlashCmdList.FOREVERJOURNAL("dungeons")
	for _, f in ipairs(g.frames) do
		if f.scripts.OnSizeChanged then f.height = 20 + 20 * 22 end
	end
	local pane = g.root.dungeonsPane
	pane.Opened()
	g.work()
	check("Dungeons tab shown", pane and pane:IsVisible() and g.env.ForeverJournalFrame.selectedTab == 4, g.env.ForeverJournalFrame.selectedTab)
	check("Dungeons: instances and bosses in the left pane, drops in the side pane", pane.split.width == 1076 - 424 - 16
		and pane.dropTable.frame.point[2] == pane.split.right, pane.split.width)
	-- The instances (and the bosses beside them) 16 down, the drops under
	-- the side pane's title.
	local instTop, dropTop
	for _, f in ipairs(g.frames) do
		local list = f.arrow and f.text and f.parent
		local at = list and list.points and list.points[1]
		if at and at[2] == pane.split.left then instTop = at[5] end
		if at and at[2] == pane.split.right then dropTop = at[5] end
	end
	check("Dungeons: the instances 16 down, the drops under the title", instTop == -19 and dropTop == -55,
		tostring(instTop) .. " " .. tostring(dropTop))
	local function rows(t)
		local out = {}
		for _, b in ipairs(t.buttons) do
			if b.data and b.shown then out[#out + 1] = Plain(b.cells[1].text) end
		end
		return table.concat(out, ", ")
	end
	same("dungeons by level, a wing for its whole", rows(pane.instanceTable), "Wailing Caverns, Scarlet Monastery - Armory")
	same("bosses in order, then the others", rows(pane.bossTable), "Lady Anacondra, The Group, Others in here")
	same("the first boss's drops: no world drop, no skinning", rows(pane.dropTable), "Stand-in Robe")
	local robe = pane.dropTable.buttons[1]
	same("robe row", table.concat({ Plain(robe.cells[2].text), Plain(robe.cells[3].text), Plain(robe.cells[4].text) }, " | "), "15% | Lady Anacondra | +3.0")
	-- The group: none of its own.
	pane.bossTable.buttons[2]:Run("OnClick", "LeftButton")
	g.work()
	check("a group has none", rows(pane.dropTable) == "" and pane.dropTable.empty.shown and Plain(pane.dropTable.empty.text):find("Others in here", 1, true), Plain(pane.dropTable.empty.text))
	pane.bossTable.buttons[3]:Run("OnClick", "LeftButton")
	g.work()
	same("others: the boots and linen, most likely first", rows(pane.dropTable), "Linen Cloth, Stand-in Boots")
	-- Upgrades only.
	g.env.ForeverJournalDB.dungeons.show = "upgrades"
	pane.Search()
	same("upgrades only", rows(pane.dropTable), "Stand-in Boots")
	g.env.ForeverJournalDB.dungeons.show = "all"
	pane.searchText = "linen"
	pane.Search()
	same("search filters drops", rows(pane.dropTable), "Linen Cloth")
	pane.searchText = ""
	-- Near my level: at 20 Wailing Caverns, not the Armory.
	pane.near:SetChecked(true)
	pane.near:Run("OnClick")
	g.work()
	same("near my level", rows(pane.instanceTable), "Wailing Caverns")
	-- Raids.
	local raids
	for _, f in ipairs(g.frames) do
		if f.parent == pane and f.template == "PanelTopTabButtonTemplate" and f.text == "Raids" then raids = f end
	end
	pane.near:SetChecked(false)
	pane.near:Run("OnClick")
	raids:Run("OnClick")
	g.work()
	same("raids", rows(pane.instanceTable), "Onyxia's Lair")
	check("kept", g.env.ForeverJournalDB.dungeons.kind == "raids" and g.env.ForeverJournalDB.dungeons.area == 2159)

	-- Where Search's pages link to: an instance with wings its first wing,
	-- a boss its encounter, another creature the others.
	local index = g.root.Dungeons.Index()
	check("index: Scarlet Monastery is its wing", index.zone[796] == 796003 and index.zone[796003] == 796003 and index.zone[2159] == 2159)
	check("index: Herod's encounter", index.npc[3] and index.npc[3].area == 796003 and index.npc[3].boss == "Herod")
	check("index: a creature besides is under the others", index.npc[2] and index.npc[2].boss == "Others in here")
	-- A Search page's link: Dungeons on the Armory's Herod, from Raids and
	-- with Near my level ticked (at 20 the Armory is not near).
	pane.near:SetChecked(true)
	pane.near:Run("OnClick")
	g.work()
	pane.searchText = "robe"
	pane.ShowInstance(796003, "Herod")
	g.work()
	local db = g.env.ForeverJournalDB.dungeons
	check("a link: back on Dungeons", db.kind == "dungeons" and pane.selectedTab == 1, db.kind)
	same("a link: listed though not near", rows(pane.instanceTable), "Wailing Caverns, Scarlet Monastery - Armory")
	check("a link: the instance and boss selected", pane.instanceTable.selected and pane.instanceTable.selected.area == 796003
		and pane.bossTable.selected and pane.bossTable.selected.name == "Herod")
	same("a link: the boss's drops, the text let go", rows(pane.dropTable), "Stand-in Boots")
end)

-- Sell marks ----------------------------------------------------------------------
--
-- Gold/SellMarks.lua outside the Journal, on stand-in options (Sell.Options
-- is checked against SellAdvice's on your real data below): the cheapest to
-- drop when the bags are full, the coin on the quest choice worth most, and
-- nothing at all while SellAdvice is loaded.

run("sell marks: cheapest to drop, the quest coin, SellAdvice first", function()
	local g = game({ prices = PRICES })
	local E, M, S = g.env, g.root.SellMarks, g.root.Sell
	-- What each item brings, for one; grey quality 0; 4 a quest item.
	local VALUE, GREY_ITEM, QUEST = { [1] = 10, [2] = 50, [3] = 20, [4] = 1, [5] = 7 }, { [2] = true, [3] = true }, { [4] = true }
	S.Options = function(link)
		local id = tonumber(link:match("item:(%d+)"))
		return { { key = "vendor", value = VALUE[id] } }
	end
	-- The backpack, four slots, full; bag 1 a herb bag with one free slot.
	local bags = { [0] = { { 1, 5 }, { 2, 1 }, { 3, 1 }, { 4, 1 } } }
	local free = { [0] = { 0, 0 }, [1] = { 1, 1 } }
	E.C_Container = {
		GetContainerNumFreeSlots = function(bag) local f = free[bag] or { 0, 0 }; return f[1], f[2] end,
		GetContainerNumSlots = function(bag) return bags[bag] and #bags[bag] or 0 end,
		GetContainerItemInfo = function(bag, slot)
			local item = bags[bag] and bags[bag][slot]
			return item and { hyperlink = "|Hitem:" .. item[1] .. "|h", stackCount = item[2], isBound = false }
		end,
	}
	E.C_Item.GetItemInfoInstant = function(link) return tonumber(tostring(link):match("item:(%d+)")) end
	local itemInfo = E.C_Item.GetItemInfo
	E.C_Item.GetItemInfo = function(link)
		local id = tonumber(tostring(link):match("item:(%d+)"))
		if VALUE[id] then
			return "Item " .. id, link, GREY_ITEM[id] and 0 or 1, nil, nil, nil, nil, nil, nil, nil, nil, QUEST[id] and 12 or 7, 0, 0
		end
		return itemInfo(link)
	end
	local refreshed = 0
	E.Baganator = { API = { RequestItemButtonsRefresh = function() refreshed = refreshed + 1 end,
		RegisterCornerWidget = function(label, id) E.widget = { label = label, id = id } end },
		Constants = { RefreshReason = {} } }

	-- SellAdvice loaded: nothing, not even the tooltip line.
	local postCalls, hooked = 0, 0
	E.TooltipDataProcessor = { AddTooltipPostCall = function() postCalls = postCalls + 1 end }
	E.Enum = { TooltipDataType = { Item = 0 } }
	E.QuestInfo_Display = function() end
	E.hooksecurefunc = function() hooked = hooked + 1 end
	E.C_AddOns = { IsAddOnLoaded = function(name) return name == "SellAdvice" end }
	M.Login()
	check("SellAdvice loaded: no line, coin or cross of ours", postCalls == 0 and hooked == 0 and E.widget == nil and M.Cheapest() == nil)

	E.C_AddOns = { IsAddOnLoaded = function() return false end }
	M.Login()
	check("on our own: the tooltip line and the quest hook", postCalls == 1 and hooked == 1)
	check("the cross keeps SellAdvice's Baganator id", E.widget and E.widget.id == "selladvice_drop", E.widget and E.widget.id)
	free[1] = { 1, 0 } -- a general bag's free slot
	M.Rescan()
	check("bags not full: no cross", M.Cheapest() == nil)
	free[1] = { 1, 1 } -- only the herb bag's
	M.Rescan()
	local c = M.Cheapest()
	check("full: the grey worth least, its stack", c and c[1] == 0 and c[2] == 3, c and (c[1] .. ":" .. c[2]))
	check("Baganator told", refreshed >= 1, refreshed)
	bags[0][2], bags[0][3] = { 5, 1 }, { 5, 3 } -- no grey left
	M.Rescan()
	c = M.Cheapest()
	check("no grey: the least for its whole stack, never the quest item", c and c[1] == 0 and c[2] == 2, c and (c[1] .. ":" .. c[2]))

	-- The quest coin: on the choice worth most, only among two or more. A
	-- button's textures are recorded as the marks make them.
	local buttons, made = {}, {}
	for i, id in ipairs({ 1, 2, 3 }) do
		local b = E.CreateFrame("Button")
		b.objectType, b.type, b.item = "item", "choice", id
		b.GetID = function() return i end
		b.CreateTexture = function(self)
			local t = NewWidget("Texture", self)
			made[i] = t
			return t
		end
		buttons[i] = b
	end
	E.QuestInfoFrame = { rewardsFrame = { RewardButtons = buttons } }
	E.GetQuestItemLink = function(_, i) return "|Hitem:" .. buttons[i].item .. "|h" end
	M.UpdateQuestChoices()
	check("quest coin: on the choice worth most", made[2] and made[2].shown and made[2].texture == "Interface\\MoneyFrame\\UI-GoldIcon"
		and not made[1] and not made[3])
	buttons[2]:Hide()
	M.UpdateQuestChoices()
	check("quest coin: moves to the best still shown", made[3] and made[3].shown and not made[2].shown)
	buttons[1]:Hide()
	M.UpdateQuestChoices()
	check("quest coin: none for a single choice", not made[3].shown)
end)

-- Ways in -------------------------------------------------------------------------
--
-- UI/WaysIn.lua: the old commands while their addon is gone, the Journal
-- buttons on the auction house and a profession window; Gold's ShowPlan and
-- ShowProfession behind them; the Journal's sections in the game's tooltip
-- with Alt; the buy panel standing aside for CraftProfit.

run("ways in: old commands, the buttons, the Alt tooltip", function()
	local g = game({ prices = PRICES, recipes = true })
	local E, J = g.env, g.root
	local loaded = {}
	E.C_AddOns = { IsAddOnLoaded = function(name) return loaded[name] == true end }

	-- With CraftProfit loaded its commands stay its own. (Login registered
	-- them all, before anything was loaded here: taken off first.)
	for key in pairs(E.SlashCmdList) do
		if key:match("^JOURNAL%u") then E.SlashCmdList[key] = nil end
	end
	loaded.CraftProfit = true
	local keys = J.WaysIn.Commands()
	check("CraftProfit there: /profit not taken", E.SlashCmdList.JOURNALPROFIT == nil and E.SlashCmdList.JOURNALCRATES == nil
		and E.SlashCmdList.JOURNALSELL ~= nil, table.concat(keys, ","))
	loaded.CraftProfit = nil
	J.WaysIn.Commands()
	check("the words", E.SLASH_JOURNALPROFIT1 == "/profit" and E.SLASH_JOURNALFARM1 == "/farmlist" and E.SLASH_JOURNALLOOT1 == "/loot"
		and E.SLASH_JOURNALFIND1 == "/find" and E.SLASH_JOURNALALTNAG1 == "/altnag")
	check("no /farm: that is ForeverWalk's", E.SLASH_JOURNALFARM2 == nil)

	local window
	local function Tab() return g.env.ForeverJournalDB.window.tab end
	E.SlashCmdList.JOURNALCRATES("")
	g.work()
	window = E.ForeverJournalFrame
	check("/crates: Gold on Crates", Tab() == "gold" and J.goldPane.selectedTab == 3, J.goldPane.selectedTab)
	E.SlashCmdList.JOURNALSELL("")
	g.work()
	check("/sell: Gold on Sell", J.goldPane.selectedTab == 4)
	E.SlashCmdList.JOURNALUPGRADES("")
	check("/upgrades: Gear", Tab() == "gear", Tab())
	E.SlashCmdList.JOURNALLOOT("")
	check("/loot: Dungeons", Tab() == "dungeons", Tab())
	E.SlashCmdList.JOURNALALTNAG("days 3")
	check("/altnag days 3: the warning days", J.Chars.db.warnDays == 3, J.Chars.db.warnDays)
	E.SlashCmdList.JOURNALALTNAG("")
	check("/altnag: Characters", Tab() == "characters", Tab())
	E.SlashCmdList.JOURNALFIND("linen")
	check("/find linen: Search, the text in", Tab() == "search" and J.SearchBox():GetText() ~= nil, Tab())
	E.SlashCmdList.JOURNALFIND("")
	check("/find again: closes", not window:IsShown())

	-- The auction house's button: Gold with the plan unfolded.
	J.Open("gold")
	g.work()
	g.env.ForeverJournalDB.window.planFolded = true
	E.AuctionHouseFrame = NewWidget("Frame")
	J.WaysIn.AuctionHouseShown()
	local house = J.WaysIn.houseButton
	check("auction house: a Journal button on it", house and house.parent == E.AuctionHouseFrame and house.text == "Journal")
	J.Open("gear")
	house:Run("OnClick")
	g.work()
	check("auction house button: Gold, the plan unfolded", Tab() == "gold" and not g.env.ForeverJournalDB.window.planFolded)
	J.WaysIn.AuctionHouseShown()
	check("made once", J.WaysIn.houseButton == house)

	-- A profession window's button: Craft for that profession.
	E.ProfessionsFrame = NewWidget("Frame")
	E.C_TradeSkillUI = { GetBaseProfessionInfo = function() return { professionName = "Tailoring" } end }
	J.WaysIn.ProfessionShown()
	g.timersRun()
	local prof = J.WaysIn.professionButton
	check("profession window: a Journal button on it", prof and prof.parent == E.ProfessionsFrame)
	J.Open("characters")
	J.goldPane.SelectSub("sell")
	g.work()
	prof:Run("OnClick")
	g.work()
	check("profession button: Craft, Tailoring only", Tab() == "gold" and J.goldPane.selectedTab == 1
		and g.env.ForeverJournalDB.gold.profession == "Tailoring", tostring(g.env.ForeverJournalDB.gold.profession))
	check("profession button: Bolt of Linen Cloth listed", #g.visibleRows() == 1, #g.visibleRows())
	J.goldPane.ShowProfession("Alchemy")
	check("another profession: none of Belle's", #g.visibleRows() == 0, #g.visibleRows())
	J.goldPane.ShowProfession(nil)

	-- The game's tooltip with Alt: the Journal's sections, not the sell one.
	local alt = false
	E.IsAltKeyDown = function() return alt end
	E.GameTooltip.lines = {}
	J.ItemTooltip.AddGame(E.GameTooltip, { id = LINEN })
	check("no Alt: nothing of the Journal's", #E.GameTooltip.lines == 0, #E.GameTooltip.lines)
	alt = true
	J.ItemTooltip.AddGame(E.GameTooltip, { id = LINEN })
	local text = table.concat(E.GameTooltip.lines, "\n")
	check("Alt: the price and crate sections", text:find("Auction now | 40c", 1, true) and text:find("Fills Apprentice Textiles | 40 for one", 1, true), text)
	check("Alt: no sell section (the sell line's workings say it)", not text:find("Best for one", 1, true), text)
	E.GameTooltip.lines = {}
	J.ItemTooltip.AddGame(NewWidget("GameTooltip"), { id = LINEN })
	check("another tooltip: nothing", #E.GameTooltip.lines == 0)

	-- Auctionator's buy views: the panel, unless CraftProfit adds its own.
	local function BuyFrame()
		local f = NewWidget("Frame")
		f.DetailsContainer = { BuyButton = NewWidget("Button") }
		return f
	end
	E.C_Timer.After = function(_, fn) fn() end
	loaded.CraftProfit = true
	E.AuctionatorBuyCommodityFrame = BuyFrame()
	J.Buy.AuctionHouseShown()
	check("buy view: CraftProfit's panel, not ours", E.AuctionatorBuyCommodityFrame.journalBuyPanel == nil)
	loaded.CraftProfit = nil
	J.Buy.AuctionHouseShown()
	check("buy view: ours without CraftProfit", E.AuctionatorBuyCommodityFrame.journalBuyPanel ~= nil)
end)

-- Characters ------------------------------------------------------------------------

run("characters: by name, level 1 last", function()
	local function Char(name, level)
		return { name = name, class = "SHAMAN", level = level, known = {}, cooldowns = {} }
	end
	local g = game({ prices = PRICES, recipes = true, altnag = { warnDays = 5, chars = {
		["Will-PvE"] = Char("Will", 1), ["Abby-PvE"] = Char("Abby", 1), ["Nora-PvE"] = Char("Nora", 27),
		["Lou-PvE"] = Char("Lou", nil), ["Zed-PvE"] = Char("Zed", 2),
	} } })
	local names = {}
	for _, r in ipairs(g.root.Chars.Roster(1800000000)) do names[#names + 1] = r.name end
	same("by name, level 1 after the others, a level not known among them", table.concat(names, ","), "Belle,Lou,Nora,Zed,Abby,Will")

	g.env.SlashCmdList.FOREVERJOURNAL("characters")
	for _, f in ipairs(g.frames) do
		if f.scripts.OnSizeChanged then f.height = 20 + 20 * 22 end
	end
	local pane = g.root.charactersPane
	pane.Refresh()
	local drawn = {}
	for _, f in ipairs(g.frames) do
		if f.cells and f.data and f:IsVisible() and f.parent.parent == pane then drawn[#drawn + 1] = f.data.name end
	end
	same("the tab draws that order", table.concat(drawn, ","), "Belle,Lou,Nora,Zed,Abby,Will")
end)

run("characters: roster from every record, details, Craft for one character", function()
	local DAY = 86400
	local now = 1800000000
	local backpack = { { itemID = LINEN, itemCount = 3 }, {}, {}, {} }
	local g = game({ prices = PRICES, recipes = true,
		chars = {
			["Nora Morse-PvE"] = { money = 6500000, bags = { backpack, { {}, {} } }, details = { character = "Nora Morse", className = "SHAMAN" } },
			["Hidden Alt-PvE"] = { money = 1, bags = {}, details = { character = "Hidden Alt", className = "MAGE", hidden = true } },
		},
		altnag = { warnDays = 5, chars = {
			["Nora Morse-PvE"] = { name = "Nora Morse", class = "SHAMAN", level = 42, known = {},
				-- Logged out 8 h ago in an inn with 5000 rested, Well Rested 5/5: 6200 now.
				rest = { at = now - 8 * 3600, amount = 5000, max = 20000, resting = true, rank = 5, level = 42 },
				cooldowns = { Mooncloth = { used = true, readyAt = now - 10, skill = 197 }, Transmute = { used = true, readyAt = now + 3 * 3600, skill = 171 } },
				mail = { read = now - 3600, hidden = 0, letters = 0, list = {
					{ from = "Belle", subject = "", money = 0, cod = 0, expires = now + 2 * DAY, deletes = true, items = { { id = LINEN, n = 5, name = "Linen Cloth", q = 1 } } },
					{ from = "Auction House", subject = "", money = 1234, cod = 0, expires = now + 20 * DAY, deletes = false, items = {} },
				} } },
			["Hidden Alt-PvE"] = { name = "Hidden Alt", known = {}, cooldowns = { Mooncloth = { used = true, readyAt = now } } },
		} } })
	local J = g.root
	check("copied from AltNag once", g.env.ForeverJournalDB.characters.copiedFrom == "AltNag" and J.Chars.db.chars["Nora Morse-PvE"].level == 42)
	check("Belle's level kept at login", J.Chars.db.chars["Belle-PvE"] and J.Chars.db.chars["Belle-PvE"].level == 60)

	local rows = J.Chars.Roster(now)
	local names = {}
	for _, r in ipairs(rows) do names[#names + 1] = r.name end
	same("roster: hidden left out, Belle once (Syndicator's key and the Journal's merged)", table.concat(names, ","), "Belle,Nora Morse")
	local nora = rows[2]
	check("nora: level, gold, bags", nora.level == 42 and nora.money == 6500000 and nora.free == 5 and nora.slots == 6, ("%s %s %s/%s"):format(tostring(nora.level), tostring(nora.money), tostring(nora.free), tostring(nora.slots)))
	check("nora: one ready, the next in 3 h", nora.ready == 1 and nora.nextReady == now + 3 * 3600)
	check("nora: one mail running out, deleted", nora.soon == 1 and nora.deletes and nora.firstSoon == now + 2 * DAY)
	check("belle: Tailoring from the recipe record", rows[1].professions[1] and rows[1].professions[1].name == "Tailoring" and rows[1].professions[1].skill == 100)

	g.server = now
	g.env.SlashCmdList.FOREVERJOURNAL("characters")
	for _, f in ipairs(g.frames) do
		if f.scripts.OnSizeChanged then f.height = 20 + 20 * 22 end
	end
	local pane = J.charactersPane
	pane.Refresh()
	check("Characters tab shown", pane and pane:IsVisible() and g.env.ForeverJournalFrame.selectedTab == 5)
	check("Characters: the roster in the left pane, the details in the side pane", pane.split.width == 300, pane.split.width)
	local rosterTop
	for _, f in ipairs(g.frames) do
		local list = f.arrow and f.text and f.parent
		local at = list and list.points and list.points[1]
		if at and at[2] == pane.split.left then rosterTop = at[5] end
	end
	check("Characters: the roster 16 down, as Gold's lists", rosterTop == -19, tostring(rosterTop))
	local buttons = {}
	for _, f in ipairs(g.frames) do
		if f.cells and f.data and f:IsVisible() and f.parent.parent == pane then buttons[f.data.name] = f end
	end
	local b = buttons["Nora Morse"]
	same("nora row", b and table.concat({ Plain(b.cells[2].text), Plain(b.cells[3].text), Plain(b.cells[4].text), Plain(b.cells[6].text),
		Plain(b.cells[7].text), Plain(b.cells[8].text) }, " | "), "42 | 31% | 650g 00s | 1 ready | 1 in 2 d 0 h | 5 free")
	same("belle at the highest level: no rested", Plain(buttons["Belle"].cells[3].text), "")
	local totals = Plain(pane.totals.text)
	same("totals line", totals, "2 characters, 650g 00s, 1 cooldown ready, 1 mail runs out within 5 days (1 character)")
	b:Run("OnClick", "LeftButton")
	local d = pane.details
	local texts = { d.title.text, d.bags.text, d.rested.text, d.professions.text, d.cooldowns.text, d.mail.text }
	same("details: rested", Plain(d.rested.text), "31% of a level (6200 XP), full (180%) in 8 d 6 h\nIn an inn or city: the full rate.\nWell Rested rank 5: 20% faster, cap 20% higher.")
	for i, t in ipairs(texts) do texts[i] = Plain(t) end
	check("details shown", d.frame:IsVisible())
	local all = table.concat(texts, "\n")
	check("details: cooldowns", all:find("Mooncloth  ready", 1, true) and all:find("Transmute  in 3 h 0 m", 1, true), all)
	check("details: mail", all:find("Linen Cloth x5  in 2 d 0 h, deleted", 1, true) and not all:find("Auction House", 1, true)
		and all:find("2 with items or gold, mailbox read 1 h 0 m ago", 1, true), all)
	check("details: level and bags under the name", Plain(d.bags.text) == "Level 42, 5 of 6 bag slots free", d.bags.text)

	-- Craft for one character: Belle knows Bolt of Linen Cloth, Nora nothing.
	-- Bags known, level not (Fearonica in game, 2026-12-13): the subtitle
	-- is empty first, then only the bags.
	J.Chars.db.chars["Nora Morse-PvE"].level = nil
	pane.Refresh()
	b:Run("OnClick", "LeftButton")
	check("details: no level, only the bags", Plain(d.bags.text or "") == "5 of 6 bag slots free", tostring(d.bags.text))
	buttons.Belle:Run("OnClick", "LeftButton")
	local craft
	for _, f in ipairs(g.frames) do
		if f.text == "Craft list" and f:IsVisible() then craft = f end
	end
	craft:Run("OnClick")
	g.work()
	local gold = g.root.goldPane
	check("Craft list opens Gold on Craft", g.env.ForeverJournalFrame.selectedTab == 2 and gold.selectedTab == 1)
	check("Belle's recipes", #g.visibleRows() == 1, #g.visibleRows())
	gold.ForCharacter("Nora", "craft")
	check("Nora knows none", #g.visibleRows() == 0, #g.visibleRows())
	local only
	for _, f in ipairs(g.frames) do
		if f.parent == gold and f.template == "UIPanelButtonTemplate" and Plain(f.text):find("^Only ") then only = f end
	end
	check("the Only button names her", only and only.shown and Plain(only.text) == "Only Nora  x", only and Plain(only.text))
	only:Run("OnClick")
	check("clearing shows all again", #g.visibleRows() == 1 and not only.shown, #g.visibleRows())

	-- A Search page's link to the recipe: from Farm, narrowed to Nora, the
	-- text set: Craft, everyone's, the recipe selected.
	local recipe = g.visibleRows()[1].data.id
	gold.ForCharacter("Nora", "craft")
	gold.searchText = "nothing like it"
	gold.SelectSub("farm")
	g.work()
	gold.ShowRecipe(recipe)
	g.work()
	local shown = g.visibleRows()
	check("a recipe link: Craft, the recipe selected", gold.selectedTab == 1 and #shown == 1 and shown[1].data.id == recipe
		and shown[1].selected:IsShown() and not only.shown, #shown)

	-- A Search page's link to a character: Characters, that one selected.
	J.Open("characters")
	pane.searchText = "nobody"
	pane.ShowCharacter("Nora")
	check("a name link: Nora selected", Plain(pane.details.title.text):find("Nora Morse", 1, true) ~= nil, Plain(pane.details.title.text))
end)

-- Real data, beside the old code ------------------------------------------------

local function Real()
	if not (Exists(SV .. "CraftProfit.lua") and Exists(SV .. "Auctionator.lua") and Exists(SV .. "Syndicator.lua")) then
		print("real: the game's saved data is not there; skipped")
		return
	end

	-- Game data for the stand-in: ForeverData's items.
	local data = {}
	for _, f in ipairs({ "Meta", "Items" }) do
		assert(loadfile("addons/ForeverData/Data/" .. f .. ".lua"))("ForeverData", data)
	end
	assert(loadfile("addons/ForeverData/Core.lua"))("ForeverData", data)
	local FD = ForeverData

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

	-- The game, as far as both need it.
	local function LinkOf(id, name, quality)
		return ("|cff%s|Hitem:%d::::::::60:::::::|h[%s]|h|r"):format(quality and quality >= 2 and "1eff00" or "ffffff", id, name)
	end
	local function IdOf(x)
		if type(x) == "number" then return x end
		return tonumber(tostring(x):match("item:(%d+)"))
	end
	local CRAFT = {}
	C_Item = {
		GetItemInfo = function(x)
			local id = IdOf(x)
			local item = id and FD.Item(id)
			if not item then return nil end
			local sell = (id * 7919) % 5000 -- made up, the same for old and new
			local bind = CRAFT.bind and CRAFT.bind[id] or nil
			return item.name, LinkOf(id, item.name, item.quality), item.quality, item.itemLevel or 1, item.requiredLevel or 1,
				nil, nil, 20, nil, id, sell, item.class, item.subclass, bind
		end,
		GetItemInfoInstant = function(x)
			local id = IdOf(x)
			local item = id and FD.Item(id)
			return id, nil, nil, nil, id, item and item.class, item and item.subclass
		end,
		GetItemNameByID = function(id) local item = FD.Item(id) return item and item.name end,
		GetItemIconByID = function(id) return id end,
		RequestLoadItemDataByID = function() end,
	}
	C_CurrencyInfo = { GetCoinTextureString = function(c) return ("%dg %ds %dc"):format(math.floor(c / 10000), math.floor(c / 100) % 100, c % 100) end }
	UnitLevel = function() return 60 end
	UnitName = function() return "Decayla" end
	IsPlayerSpell = function() return false end
	GetNormalizedRealmName = function() return "" end
	strsplit = function(sep, s)
		local out = {}
		for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
		return unpack(out)
	end

	-- Syndicator, from its own files, with its item summaries (the old Plan
	-- counted through them).
	dofile(SV .. "Syndicator.lua")
	Syndicator = { API = {} }
	local synd = { Constants = {}, Config = { Get = function() return false end, Options = {} },
		CallbackRegistry = { RegisterCallback = function() end } }
	C_Container = {}
	assert(loadfile(ADDONS .. "Syndicator/API/Main.lua"))("Syndicator", synd)
	C_Container = nil
	synd.Utilities = {
		GetItemKey = function(link) return "item:" .. IdOf(link) end,
		GetItemKeyByItemID = function(id) return "item:" .. id end,
		GetConnectedRealms = function() return { "PvE" } end,
	}
	Enum = setmetatable({ ItemClass = {}, ItemReagentSubclass = {} }, { __index = function() return Anything end })
	UnitFactionGroup = function() return "Horde" end
	FindInTableIf = function(t, fn) for k, v in pairs(t) do if fn(v) then return k, v end end end
	debugprofilestop = function() return os.clock() * 1000 end
	Mixin = function(o, ...) for _, m in ipairs({ ... }) do for k, v in pairs(m) do o[k] = v end end return o end
	assert(loadfile(ADDONS .. "Syndicator/Tracking/ItemSummaries.lua"))("Syndicator", synd)
	synd.ItemSummaries = Mixin({}, SyndicatorItemSummariesMixin)
	synd.ItemSummaries:OnLoad()

	-- The saved data.
	dofile(SV .. "CraftProfit.lua")
	local saved = CraftProfitDB

	CRAFT.bind = saved.bind
	local frames = {}
	CreateFrame = function()
		local f = Anything
		frames[#frames + 1] = f
		return f
	end

	-- New: the Journal, its gold data copied from CraftProfitDB as at login.
	SlashCmdList, StaticPopupDialogs = {}, {}
	local J = LoadJournal("Core.lua")
	assert(loadfile("addons/ForeverJournal/Core.lua"))("ForeverJournal", J)
	local journalDB = {}
	local gold, copied = J.GoldData(journalDB, Copy(saved))
	same("real: CraftProfit's data copied the first time", copied, true)
	local _, again = J.GoldData(journalDB, Copy(saved))
	same("real: and only the first time", again, false)
	same("real: characters copied", next(gold.characters) ~= nil, true)
	J.Gold.db = gold
	local G = J.Gold

	-- Old: CraftProfit and SellAdvice, on their own copies.
	local env = OldEnv()
	local old = LoadOld("addons/CraftProfit/", { "Data", "CrateData", "Core", "Window", "Plan", "Farm", "Buy", "Crates" }, env)
	old.db = Copy(saved)
	old.db.show = old.db.show or "known"
	-- SellAdvice's tooltip line is its own, given to the game's tooltip
	-- processor at load: caught here.
	local sellEnv, oldTip = OldEnv(), nil
	sellEnv.TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) oldTip = fn end }
	local oldSell = LoadOld("addons/SellAdvice/", { "Data", "SellAdvice" }, sellEnv)

	-- Recipes: every row, for each of Known, Could learn and All.
	for _, show in ipairs({ "known", "learnable", "all" }) do
		old.db.show, gold.show = show, show
		local t0 = os.clock()
		local a = old.Collect()
		local t1 = os.clock()
		local b = G.Collect()
		local t2 = os.clock()
		same("real: " .. show .. ": recipes", #b, #a)
		-- By recipe: rows without a price and of one name come in table
		-- order in CraftProfit, so their places are not compared.
		local byId = {}
		for _, x in ipairs(a) do byId[x.id] = x end
		local diff, order = 0, 0
		for i, y in ipairs(b) do
			local x = byId[y.id]
			if not (x and near(x.profit, y.profit) and near(x.cost, y.cost) and near(x.value, y.value)
				and table.concat(x.who, ",") == table.concat(y.who, ",") and x.missing == y.missing and x.learnable == y.learnable) then
				diff = diff + 1
			end
			if y.profit and a[i].id ~= y.id then order = order + 1 end
		end
		same("real: " .. show .. ": priced rows out of CraftProfit's order", order, 0)
		same("real: " .. show .. ": rows that differ from CraftProfit's", diff, 0)
		print(("real: %s: %d recipes; CraftProfit %.0f ms, Journal %.0f ms (in one go here; in game a few ms a frame)"):format(show, #b, (t1 - t0) * 1000, (t2 - t1) * 1000))
	end

	-- Made a slice a frame, as the window makes it: the longest slice.
	for _, show in ipairs({ "known", "all" }) do
		gold.show = show
		local rows
		J.Work.Start("measure", function() return G.Collect() end, function(r) rows = r end)
		local frames, longest = 0, 0
		while J.Work.Busy("measure") do
			local t0 = os.clock()
			J.Work.Step()
			longest = math.max(longest, (os.clock() - t0) * 1000)
			frames = frames + 1
		end
		check("real: " .. show .. ": made in slices", rows and #rows > 0 and frames > 1, frames)
		check("real: " .. show .. ": no slice over 8 ms", longest <= 8, longest)
		print(("real: %s: made over %d frames, longest slice %.1f ms (budget %d ms)"):format(show, frames, longest, J.Work.BUDGET))
	end
	for _, job in ipairs({ { "farm", function() return G.FarmRows(true) end }, { "crates", G.CrateRows }, { "sell", J.Sell.Build } }) do
		J.Work.Start("measure", job[2])
		local frames, longest = 0, 0
		while J.Work.Busy("measure") do
			local t0 = os.clock()
			J.Work.Step()
			longest = math.max(longest, (os.clock() - t0) * 1000)
			frames = frames + 1
		end
		check("real: " .. job[1] .. ": no slice over 8 ms", longest <= 8, longest)
		print(("real: %s: made over %d frames, longest slice %.1f ms"):format(job[1], frames, longest))
	end

	-- The plan: the five best crafts twice, two crate kinds.
	old.db.show, gold.show = "known", "known"
	local rows = G.Collect()
	old.db.plan, gold.plan = {}, {}
	for i = 1, math.min(5, #rows) do
		old.db.plan[rows[i].id], gold.plan[rows[i].id] = 2, 2
	end
	local crates = {}
	for id in pairs(G.crates) do crates[#crates + 1] = id end
	table.sort(crates)
	old.db.cratePlan, gold.cratePlan = { [crates[1]] = 1, [crates[5]] = 2 }, { [crates[1]] = 1, [crates[5]] = 2 }
	old.FreshPrices()
	G.FreshPrices()
	local a, at = old.Materials()
	local b, bt = G.Materials()
	same("real: plan: materials", #b, #a)
	local diff = 0
	for i = 1, math.max(#a, #b) do
		local x, y = a[i], b[i]
		if not (x and y and x.id == y.id and x.need == y.need and x.have == y.have and x.buy == y.buy and x.from == y.from
			and x.crafts == y.crafts and near(x.spend, y.spend) and near(x.unit, y.unit)) then
			diff = diff + 1
		end
	end
	same("real: plan: material lines that differ from CraftProfit's", diff, 0)
	for _, k in ipairs({ "crafts", "profit", "unpriced", "spend", "vendor", "crates", "favor", "unfilled" }) do
		check("real: plan total " .. k, near(at[k], bt[k]), tostring(at[k]) .. " vs " .. tostring(bt[k]))
	end
	local owned, ownDiff = 0, 0
	for _, m in ipairs(b) do
		owned = owned + 1
		if old.Owned(m.id) ~= G.Owned(m.id) then ownDiff = ownDiff + 1 end
	end
	same("real: plan: owned counts that differ from Syndicator's own count (of " .. owned .. ")", ownDiff, 0)
	local everything, allDiff = {}, 0
	for _, slot in ipairs(J.Owned.Slots()) do everything[slot.item.itemID] = true end
	owned = 0
	for id in pairs(everything) do
		owned = owned + 1
		if old.Owned(id) ~= G.Owned(id) then allDiff = allDiff + 1 end
	end
	same("real: every item owned: counts that differ from Syndicator's own count (of " .. owned .. ")", allDiff, 0)

	-- Crates.
	local oc, nc = old.CrateRows(), G.CrateRows()
	same("real: crate kinds", #nc, #oc)
	diff = 0
	for i = 1, math.max(#oc, #nc) do
		local x, y = oc[i], nc[i]
		if not (x and y and x.id == y.id and near(x.per, y.per) and x.owned == y.owned and x.price == y.price
			and (x.bundle and x.bundle.id) == (y.bundle and y.bundle.id) and x.available == y.available) then
			diff = diff + 1
		end
	end
	same("real: crate rows that differ from CraftProfit's", diff, 0)

	-- Farm: what /farm listed, against the Journal's list.
	local farmDiff, eachDiff, n = 0, 0, 0
	for _, y in ipairs(G.FarmRows(true)) do
		n = n + 1
		local x = old.FarmRow(y.id, G.farmable[y.id])
		if not (x and near(x.median, y.median) and x.listed == y.listed and x.days == y.days
			and near(x.priceTrend, y.priceTrend) and near(x.supplyTrend, y.supplyTrend)) then
			farmDiff = farmDiff + 1
		end
		if not (x and near(x.each, y.each)) then eachDiff = eachDiff + 1 end
	end
	check("real: farm goods", n > 50, n)
	same("real: farm goods whose history differs from /farm's", farmDiff, 0)
	print(("real: farm: %d goods; each differs from /farm's for %d (the newest day's low against Auctionator's last seen price)"):format(n, eachDiff))

	-- Sell: SellAdvice's options for every stack your characters own.
	local stacks, optDiff = 0, 0
	for _, slot in ipairs(J.Owned.Slots()) do
		local link = slot.item.itemLink
		if link then
			stacks = stacks + 1
			local s1 = { count = slot.item.itemCount or 1, bound = slot.item.isBound }
			local o1, m1 = oldSell.Options(link, nil, s1)
			local o2, m2 = J.Sell.Options(link, nil, s1)
			local ok = (o1 == nil) == (o2 == nil)
			for i = 1, math.max(o1 and #o1 or 0, o2 and #o2 or 0) do
				ok = ok and o1[i] and o2[i] and o1[i].key == o2[i].key and o1[i].value == o2[i].value
			end
			for _, k in ipairs(oldSell.KEYS or {}) do
				ok = ok and (m1 and m1[k]) == (m2 and m2[k])
			end
			if not ok then optDiff = optDiff + 1 end
		end
	end
	check("real: stacks owned", stacks > 100, stacks)
	same("real: stacks whose sell options differ from SellAdvice's (of " .. stacks .. ")", optDiff, 0)

	-- The tooltip line, and with Alt the workings: SellAdvice's and the
	-- Journal's (Gold/SellMarks.lua) say the same of every item owned. The
	-- money is each one's own format, so the left-hand texts are compared;
	-- the amounts are the options', compared above. The Alt heading says
	-- Sell for SellAdvice.
	local function Lines(fn, link, alt)
		local lines = {}
		local tip = {
			GetItem = function() return "Item", link end,
			AddLine = function(_, t) lines[#lines + 1] = t end,
			AddDoubleLine = function(_, l) lines[#lines + 1] = l end,
		}
		local saved, savedAlt = GameTooltip, IsAltKeyDown
		GameTooltip, IsAltKeyDown = tip, function() return alt end
		sellEnv.GameTooltip, sellEnv.IsAltKeyDown = tip, IsAltKeyDown
		fn(tip, nil)
		GameTooltip, IsAltKeyDown = saved, savedAlt
		local out = table.concat(lines, "\n")
		return (out:gsub("^SellAdvice", "Sell"))
	end
	check("real: SellAdvice's tooltip line caught", oldTip ~= nil)
	local tipDiff, tipLines, firstDiff = 0, 0, nil
	for _, slot in ipairs(J.Owned.Slots()) do
		local link = slot.item.itemLink
		if link and oldTip then
			for _, alt in ipairs({ false, true }) do
				local a, b = Lines(oldTip, link, alt), Lines(J.SellMarks.AddAdvice, link, alt)
				if b ~= "" then tipLines = tipLines + 1 end
				if a ~= b then
					tipDiff = tipDiff + 1
					firstDiff = firstDiff or (a .. " | " .. b)
				end
			end
		end
	end
	check("real: tooltips with a sell line", tipLines > 100, tipLines)
	print(("real: sell tooltip: %d of %d owned stacks, Alt and not, have lines; all as SellAdvice's"):format(tipLines, stacks * 2))
	same("real: tooltips whose sell lines differ from SellAdvice's", tipDiff, 0)
	if firstDiff then print("real: first differing: " .. firstDiff) end
	local list, totals, waiting = J.Sell.Build()
	check("real: sell list", #list > 10, #list)
	print(("real: sell list: %d stacks of items the stand-in game does not know, left waiting"):format(waiting))
	local sum = 0
	for _, v in pairs(totals) do sum = sum + v end
	print(("real: sell list: %d items, worth %s"):format(#list, J.Money.Short(sum)))

	-- Characters: the roster from the real records, against what each
	-- record holds on its own.
	if Exists(SV .. "AltNag.lua") then
		dofile(SV .. "AltNag.lua")
		J.Chars.Init((J.CharactersData({}, AltNagDB)))
		local now = os.time()
		local rows = J.Chars.Roster(now)
		local byName = {}
		for _, r in ipairs(rows) do byName[r.name] = r end
		local shown, missing = 0, {}
		for key, c in pairs(SYNDICATOR_DATA.Characters) do
			if not c.details.hidden then
				shown = shown + 1
				local r = byName[c.details.character]
				if not (r and r.money == c.money and r.class == c.details.className) then missing[#missing + 1] = key end
			end
		end
		same("real: characters: one row per Syndicator character, gold and class as it has them (of " .. shown .. ")", #missing, 0)
		same("real: characters: no row besides Syndicator's", #rows, shown)
		local cooldowns, mails, rowsCd, rowsMail = 0, 0, 0, 0
		for key, c in pairs(AltNagDB.chars) do
			for _, cd in pairs(c.cooldowns or {}) do if cd.used then cooldowns = cooldowns + 1 end end
			mails = mails + (c.mail and #c.mail.list or 0) + #(c.sent or {})
		end
		for _, r in ipairs(rows) do
			rowsCd = rowsCd + #r.cooldowns
			if r.box and r.box.source ~= "syndicator" then rowsMail = rowsMail + #r.mails end
		end
		same("real: characters: AltNag's used cooldowns all shown", rowsCd, cooldowns)
		same("real: characters: AltNag's read mail all shown", rowsMail, mails)
		local professions, rowProfessions = 0, 0
		for _, book in pairs(J.Gold.db.characters or {}) do
			for _ in pairs(book.professions or {}) do professions = professions + 1 end
		end
		for _, r in ipairs(rows) do rowProfessions = rowProfessions + #r.professions end
		same("real: characters: every profession of the recipe record shown", rowProfessions, professions)
		local t = J.Chars.Totals(rows)
		for _, r in ipairs(rows) do
			print(("real: characters: %-16s %-8s %3s  %-10s %2s ready  %2s mail soon  %3s free  %s"):format(r.name, r.class or "?", tostring(r.level or "-"),
				r.money and J.Money.Short(r.money) or "-", r.ready, r.soon, tostring(r.free or "-"), (function()
					local p = {}
					for _, x in ipairs(r.professions) do p[#p + 1] = x.name .. " " .. x.skill .. (x.max and ("/" .. x.max) or "") end
					return table.concat(p, ", ")
				end)()))
		end
		print(("real: characters: %d, %s, %d ready, %d mails soon on %d"):format(#rows, J.Money.Short(t.money), t.ready, t.soon, t.soonChars))
	end
end

if arg and arg[1] == "real" then
	Real()
end

print(("foreverjournal-gold: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
