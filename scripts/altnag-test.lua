-- Offline checks for AltNag on a stand-in game: the server clock and
-- GetTime, spell and item cooldowns, the profession window, the mailbox,
-- sending mail, Syndicator's record, chat, timers and the window's frames.
-- The addon's three files are loaded as the game loads them and driven by
-- events, slash commands and clicks. Nothing here is the real game: what
-- the game's functions return in Forever is the stand-in's guess (see the
-- report in the addon's commit for what is seen in game).
--   lua5.1 scripts/altnag-test.lua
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

local DAY = 86400
local MOONCLOTH, ARCANITE, AIR_TO_FIRE, IRON_TO_GOLD = 18560, 17187, 17559, 11479
local SALT_SHAKER, SALT_SPELL = 15846, 19566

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
function Widget:SetWidth(w) self.width = w end
function Widget:SetHeight(h) self.height = h end
function Widget:GetHeight() return self.height end
function Widget:CreateTexture() return NewWidget("Texture", self) end
function Widget:CreateFontString() return NewWidget("FontString", self) end
function Widget:SetTexture(file) self.file = file end
function Widget:RegisterEvent(e) self.events[e] = true end
function Widget:UnregisterEvent(e) self.events[e] = nil end

-- Text as one reads it: colour codes out.
local function Plain(text)
	return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- A fresh game for one character. opts:
--   first, surname, class; known = { [spell] = true }; saved = AltNagDB from before;
--   syndicator = { [key] = { mail = {...}, details = {...} } }
local function game(opts)
	local g = { chat = {}, timers = {}, now = 1800000000, uptime = 5000, spellCD = {}, itemCD = {}, owned = {},
		known = opts.known or {}, combat = false, inbox = nil, send = { items = {}, money = 0, cod = 0 },
		recipes = nil, frames = {} }
	local env = setmetatable({}, { __index = _G })
	env._G = env -- in the game, _G is the addon's globals
	env.date = os.date
	env.GetServerTime = function() return g.now end
	env.time = function() return g.now end
	env.GetTime = function() return g.uptime end
	env.UnitName = function() return opts.first or "Decayla", opts.surname == nil and "Vesper" or opts.surname end
	env.UnitClass = function() return "Priest", opts.class or "PRIEST" end
	env.RegionalUniqueNamesEnabled = function() return true end
	env.Enum = { GameRule = { PvPRuleset = 1, RPRuleset = 2, HardcoreRuleset = 3 } }
	env.C_GameRules = { IsGameRuleActive = function() return false end }
	env.Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } }
	env.InCombatLockdown = function() return g.combat end
	env.C_Secrets = { ShouldCooldownsBeSecret = function() return g.combat end }
	env.IsPlayerSpell = function(spell) return g.known[spell] == true end
	env.C_Spell = {
		GetSpellCooldown = function(spell)
			if g.combat then error("secret") end
			local cd = g.spellCD[spell]
			return { startTime = cd and cd[1] or 0, duration = cd and cd[2] or 0, isEnabled = true }
		end,
		GetSpellTexture = function(spell) return "spell" .. spell end,
	}
	env.C_Container = { GetItemCooldown = function(item)
		local cd = g.itemCD[item]
		return cd and cd[1] or 0, cd and cd[2] or 0, 1
	end }
	env.C_Item = {
		GetItemCount = function(item) return g.owned[item] or 0 end,
		GetItemIconByID = function(item) return "item" .. item end,
	}
	env.C_TradeSkillUI = {
		GetRecipeInfo = function(spell)
			if g.recipes and g.recipes[spell] then return { learned = true } end
		end,
		GetRecipeCooldown = function(spell) return g.recipes and g.recipes[spell] or nil end,
	}
	-- The mailbox: g.inbox = { total = n, mails = { { sender, subject, money, cod, daysLeft, items, returned, deletes } } }
	env.GetInboxNumItems = function()
		if not g.inbox then return 0, 0 end
		return #g.inbox.mails, g.inbox.total or #g.inbox.mails
	end
	env.GetInboxHeaderInfo = function(i)
		local m = g.inbox.mails[i]
		return "pkg", "stat", m.sender, m.subject, m.money or 0, m.cod or 0, m.daysLeft, #(m.items or {}), false, m.returned or false, false, true, false
	end
	env.HasInboxItem = function(i, slot) return g.inbox.mails[i].items and g.inbox.mails[i].items[slot] ~= nil end
	env.GetInboxItem = function(i, slot)
		local it = g.inbox.mails[i].items[slot]
		return it.name, it.id, "icon" .. it.id, it.n, it.q or 1
	end
	env.InboxItemCanDelete = function(i) return g.inbox.mails[i].deletes == true end
	env.GetSendMailItem = function(slot)
		local it = g.send.items[slot]
		if it then return it.name, it.id, "icon" .. it.id, it.n, 1 end
	end
	env.GetSendMailMoney = function() return g.send.money end
	env.GetSendMailCOD = function() return g.send.cod end
	env.SendMail = function() end
	env.hooksecurefunc = function(name, fn)
		local before = env[name]
		env[name] = function(...) before(...); fn(...) end
	end
	env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) g.chat[#g.chat + 1] = Plain(m) end }
	env.C_Timer = {
		After = function(delay, fn) g.timers[#g.timers + 1] = { at = g.uptime + delay, fn = fn } end,
		NewTicker = function(every, fn) g.timers[#g.timers + 1] = { at = g.uptime + every, fn = fn, every = every } end,
	}
	env.RAID_CLASS_COLORS = { PRIEST = { colorStr = "ffffffff" }, SHAMAN = { colorStr = "ff0070dd" } }
	env.ITEM_QUALITY_COLORS = { [1] = { hex = "|cffffffff" } }
	env.GetMoneyString = function(c) return ("%dc"):format(c) end
	env.UISpecialFrames = {}
	env.UIParent = NewWidget("Frame")
	env.GameTooltip = NewWidget("GameTooltip")
	function env.GameTooltip:SetOwner(owner) self.owner, self.lines = owner, {} end
	function env.GameTooltip:SetText(t) self.lines = { Plain(t) } end
	function env.GameTooltip:AddLine(t) self.lines[#self.lines + 1] = Plain(t) end
	function env.GameTooltip:AddDoubleLine(a, b) self.lines[#self.lines + 1] = Plain(a) .. " | " .. Plain(b) end
	env.CreateFrame = function(kind, name, parent, template)
		local w = NewWidget(kind, parent)
		if template == "DefaultPanelTemplate" then
			w.TitleContainer = { TitleText = NewWidget("FontString", w) }
		end
		g.frames[#g.frames + 1] = w
		if name then env[name] = w end
		return w
	end
	-- Resting and the game's alert popups: AltNag's queue, each popup set up
	-- on a stand-in frame and kept in g.toasts.
	g.resting, g.toasts, g.queues = opts.resting or false, {}, {}
	env.IsResting = function() return g.resting end
	if not opts.noAlerts then
		env.AlertFrame = { AddQueuedAlertFrameSubSystem = function(_, template, setUp, maxShown, maxQueued)
			local q = { template = template, maxShown = maxShown, maxQueued = maxQueued }
			function q:AddAlert(toast)
				local f = NewWidget("ContainedAlertFrame")
				f.Icon, f.Title, f.Name = NewWidget("Texture", f), NewWidget("FontString", f), NewWidget("FontString", f)
				setUp(f, toast)
				g.toasts[#g.toasts + 1] = { title = Plain(f.Title.text), name = Plain(f.Name.text), icon = f.Icon.file, frame = f }
				return true
			end
			g.queues[#g.queues + 1] = q
			return q
		end }
	end
	env.AlertFrame_OnClick = function(self, button)
		if button == "RightButton" then
			self.closed = true
			return true
		end
		return false
	end
	env.SOUNDKIT = { UI_PROFESSIONS_NEW_RECIPE_LEARNED_TOAST = 1 }
	env.PlaySound = function(id) g.sound = id end
	env.SlashCmdList = {}
	env.AltNagDB = opts.saved
	if opts.syndicator then
		env.Syndicator = { API = {
			GetAllCharacters = function()
				local keys = {}
				for key in pairs(opts.syndicator) do keys[#keys + 1] = key end
				table.sort(keys)
				return keys
			end,
			GetByCharacterFullName = function(key) return opts.syndicator[key] end,
		} }
	end

	local ns = {}
	for _, file in ipairs({ "Data.lua", "Core.lua", "Window.lua", "Toast.lua" }) do
		local chunk = assert(loadfile("addons/AltNag/" .. file))
		setfenv(chunk, env)
		chunk("AltNag", ns)
	end
	local events = g.frames[1] -- Core's event frame, the first frame made
	g.env, g.ns = env, ns
	g.fire = function(event, ...) events:Run("OnEvent", event, ...) end
	g.slash = function(msg) env.SlashCmdList.ALTNAG(msg or "") end
	g.last = function() return g.chat[#g.chat] or "" end
	-- Time passes: the server clock and GetTime move together; timers due run.
	g.wait = function(seconds)
		local target = g.uptime + seconds
		while true do
			table.sort(g.timers, function(a, b) return a.at < b.at end)
			local t = g.timers[1]
			if not t or t.at > target then break end
			table.remove(g.timers, 1)
			g.now = g.now + (t.at - g.uptime)
			g.uptime = t.at
			if t.every then g.timers[#g.timers + 1] = { at = t.at + t.every, fn = t.fn, every = t.every } end
			t.fn()
		end
		g.now = g.now + (target - g.uptime)
		g.uptime = target
	end
	g.login = function()
		g.fire("ADDON_LOADED", "AltNag")
		g.fire("PLAYER_LOGIN")
		g.fire("PLAYER_ENTERING_WORLD", true, false)
	end
	g.db = function() return env.AltNagDB end
	g.me = function() return env.AltNagDB.chars[ns.me] end
	-- Mailbox: open it, the game answers with an inbox update.
	g.openMail = function(inbox)
		g.inbox = inbox
		g.fire("MAIL_SHOW")
		g.fire("MAIL_INBOX_UPDATE")
		g.wait(1)
	end
	-- The window's rows as text, one line each.
	g.rows = function()
		local out = {}
		for _, w in ipairs(g.frames) do
			if w.kind == "Button" and w.item and w.shown then
				if w.title.shown then
					out[#out + 1] = Plain(w.title.text)
				else
					local c = w.cells
					out[#out + 1] = table.concat({ Plain(c.who.text), Plain(c.what.text), Plain(c.from.text), Plain(c.left.text), Plain(c["then"].text) }, " | ")
				end
			end
		end
		return out
	end
	g.row = function(pattern)
		for _, w in ipairs(g.frames) do
			if w.kind == "Button" and w.item and w.shown and not w.title.shown then
				local c = w.cells
				local line = table.concat({ Plain(c.who.text), Plain(c.what.text), Plain(c.from.text), Plain(c.left.text), Plain(c["then"].text) }, " | ")
				if line:find(pattern) then return w, line end
			end
		end
	end
	return g
end

-- A deep copy, as SavedVariables would give it back at the next login.
local function copy(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do out[k] = copy(v) end
	return out
end

local function has(lines, pattern)
	for _, line in ipairs(lines) do
		if line:find(pattern) then return true end
	end
	return false
end

-- Cooldowns ---------------------------------------------------------------------

local function keysCharacterAsSyndicator(first, surname, want)
	return function()
		local g = game({ first = first, surname = surname })
		g.login()
		check("key " .. want, g.ns.me == want, g.ns.me)
		check("name " .. want, g.me().name == want:gsub("%-.*", ""), g.me().name)
	end
end
run("key with surname", keysCharacterAsSyndicator("Decayla", "Vesper", "Decayla Vesper-PvE"))
run("key without surname", keysCharacterAsSyndicator("Bob", "", "Bob-PvE"))

local function readyIn(spell, row, startAgo, duration, wantLeft)
	return function()
		local g = game({ known = { [spell] = true } })
		g.spellCD[spell] = { g.uptime - startAgo, duration }
		g.login()
		g.wait(3)
		local cd = g.me().cooldowns[row]
		check(row .. " row", cd ~= nil)
		local left = cd and cd.readyAt - g.now
		check(row .. " left " .. wantLeft, left and math.abs(left - wantLeft) <= 1, left)
		check(row .. " used", cd and cd.used == true)
	end
end
run("mooncloth running", readyIn(MOONCLOTH, "Mooncloth", 3600, 342000, 342000 - 3600 - 3))
run("cooldown begun before boot, wrapped", readyIn(MOONCLOTH, "Mooncloth", 10000 - 2 ^ 32 / 1000, 342000, 342000 - 10000 - 3))
run("cooldown begun before boot, negative start", readyIn(MOONCLOTH, "Mooncloth", 10000, 342000, 342000 - 10000 - 3))

local function knownButNotUsed()
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.login()
		g.wait(3)
		local cd = g.me().cooldowns.Mooncloth
		check("known row", cd ~= nil)
		check("known row ready", cd and cd.readyAt <= g.now)
		check("known row not used", cd and not cd.used)
		g.wait(10)
		check("not told at login", not has(g.chat, "Mooncloth"), g.last())
	end
end
run("known, never used", knownButNotUsed())

local function globalCooldownIsNoCooldown()
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.spellCD[MOONCLOTH] = { g.uptime, 1.5 }
		g.login()
		g.wait(3)
		local cd = g.me().cooldowns.Mooncloth
		check("gcd ready", cd and cd.readyAt <= g.now and not cd.used)
	end
end
run("global cooldown", globalCooldownIsNoCooldown())

local function unknownRecipesHaveNoRow()
	return function()
		local g = game({})
		g.login()
		g.wait(3)
		check("no rows", next(g.me().cooldowns) == nil)
	end
end
run("nothing known", unknownRecipesHaveNoRow())

local function transmutesAreOneRow()
	return function()
		local g = game({ known = { [ARCANITE] = true, [AIR_TO_FIRE] = true, [IRON_TO_GOLD] = true } })
		g.spellCD[ARCANITE] = { g.uptime - 100, 82800 }
		g.spellCD[AIR_TO_FIRE] = { g.uptime - 100, 82800 }
		g.login()
		g.wait(3)
		local rows = g.me().cooldowns
		check("transmute row", rows.Transmute ~= nil)
		check("transmute left", rows.Transmute and math.abs(rows.Transmute.readyAt - g.now - (82800 - 103)) <= 1, rows.Transmute and rows.Transmute.readyAt - g.now)
		check("iron to gold own row", rows["Transmute: Iron to Gold"] ~= nil)
		check("iron to gold ready", rows["Transmute: Iron to Gold"] and rows["Transmute: Iron to Gold"].readyAt <= g.now)
		local n = 0
		for _ in pairs(rows) do n = n + 1 end
		check("two rows", n == 2, n)
	end
end
run("transmutes share a row", transmutesAreOneRow())

local function nothingReadInCombat()
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.combat = true
		g.login()
		g.wait(3)
		check("no read in combat", next(g.me().cooldowns) == nil)
		g.combat = false
		g.fire("PLAYER_REGEN_ENABLED")
		g.wait(2)
		check("read after combat", g.me().cooldowns.Mooncloth ~= nil)
	end
end
run("combat", nothingReadInCombat())

local function castIsGuessedUntilGameSays(gameShows)
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.login()
		g.wait(3)
		g.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", MOONCLOTH)
		local cd = g.me().cooldowns.Mooncloth
		check("guess set", cd.source == "cast" and cd.used == true)
		check("guess length", cd.readyAt - g.now == 342000, cd.readyAt - g.now)
		if gameShows then
			g.spellCD[MOONCLOTH] = { g.uptime, 345600 } -- the server's own length
		end
		g.wait(3)
		cd = g.me().cooldowns.Mooncloth
		if gameShows then
			check("game overrules guess", cd.source == "game" and math.abs(cd.readyAt - g.now - (345600 - 3)) <= 1, cd.readyAt - g.now)
		else
			check("guess stands while the game shows nothing", cd.source == "cast" and cd.readyAt > g.now)
		end
	end
end
run("cast, game shows the cooldown", castIsGuessedUntilGameSays(true))
run("cast, game shows nothing", castIsGuessedUntilGameSays(false))

local function professionWindowOverrulesGuess()
	return function()
		local g = game({ known = {} })
		g.login()
		g.wait(3)
		g.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", MOONCLOTH)
		check("guess", g.me().cooldowns.Mooncloth.source == "cast")
		-- The window says: learned, no cooldown (GetRecipeCooldown gives nil).
		g.recipes = { [MOONCLOTH] = false }
		g.env.C_TradeSkillUI.GetRecipeInfo = function(spell) if spell == MOONCLOTH then return { learned = true } end end
		g.env.C_TradeSkillUI.GetRecipeCooldown = function() return nil end
		g.fire("TRADE_SKILL_LIST_UPDATE")
		g.wait(1)
		local cd = g.me().cooldowns.Mooncloth
		check("window says ready", cd.readyAt <= g.now and cd.source == "window", cd.readyAt - g.now)
		check("window marks known", g.me().known[MOONCLOTH] == true)
		-- And a cooldown the window has while the spell API has none.
		g.env.C_TradeSkillUI.GetRecipeCooldown = function() return 7200 end
		g.fire("TRADE_SKILL_LIST_UPDATE")
		g.wait(1)
		cd = g.me().cooldowns.Mooncloth
		check("window cooldown", math.abs(cd.readyAt - g.now - 7200) <= 1 and cd.used, cd.readyAt - g.now)
		-- The spell cooldown, blind to it here, says 0 later: the window's time stands.
		g.fire("SPELL_UPDATE_COOLDOWN")
		g.wait(2)
		cd = g.me().cooldowns.Mooncloth
		check("window time stands", math.abs(cd.readyAt - g.now - 7198) <= 1 and cd.source == "window", cd.readyAt - g.now)
	end
end
run("profession window", professionWindowOverrulesGuess())

local function itemCooldown(owned, running, wantRow)
	return function()
		local g = game({})
		if owned then g.owned[SALT_SHAKER] = 1 end
		if running then g.itemCD[SALT_SHAKER] = { g.uptime - 60, 255600 } end
		g.login()
		g.wait(3)
		local cd = g.me().cooldowns["Salt Shaker"]
		check("salt shaker row " .. tostring(wantRow), (cd ~= nil) == wantRow)
		if cd and running then
			check("salt shaker left", math.abs(cd.readyAt - g.now - (255600 - 63)) <= 1, cd.readyAt - g.now)
		end
	end
end
run("item owned, ready", itemCooldown(true, false, true))
run("item owned, running", itemCooldown(true, true, true))
run("item not owned", itemCooldown(false, false, false))

local function itemRowGoesWithItem()
	return function()
		local g = game({})
		g.owned[SALT_SHAKER] = 1
		g.login()
		g.wait(3)
		g.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", SALT_SPELL)
		check("item cast guess", g.me().cooldowns["Salt Shaker"].source == "cast")
		g.owned[SALT_SHAKER] = nil
		g.fire("BAG_UPDATE_COOLDOWN")
		g.wait(2)
		check("row kept while running", g.me().cooldowns["Salt Shaker"] ~= nil)
		g.wait(255600)
		g.fire("BAG_UPDATE_COOLDOWN")
		g.wait(2)
		check("row gone once over and the item is gone", g.me().cooldowns["Salt Shaker"] == nil)
	end
end
run("item row goes with the item", itemRowGoesWithItem())

-- Telling ----------------------------------------------------------------------

local function tellsOnceWhenReady()
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.spellCD[MOONCLOTH] = { g.uptime - 342000 + 100, 342000 } -- 100 s left
		g.login()
		g.wait(12)
		check("not ready at login", not has(g.chat, "^AltNag: ready: "), g.last())
		check("ready soon at login", has(g.chat, "^AltNag: ready within 24 h: Mooncloth %(Decayla Vesper%) in 1 m%.$"), g.last())
		g.spellCD[MOONCLOTH] = nil
		g.wait(120)
		check("told when ready", has(g.chat, "^AltNag: ready now: Mooncloth %(Decayla Vesper%)%.$"), g.last())
		local n = #g.chat
		g.wait(300)
		check("told once", #g.chat == n, g.last())
	end
end
run("ready while playing", tellsOnceWhenReady())

local function noticeAtNextLogin()
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.spellCD[MOONCLOTH] = { g.uptime - 100, 342000 }
		g.login()
		g.wait(4)
		-- Log out; four days later Belle logs in.
		local saved = copy(g.db())
		local b = game({ first = "Belle", surname = "Dozer", class = "WARRIOR", saved = saved })
		b.now = g.now + 4 * DAY
		b.login()
		b.wait(9)
		check("quiet in the first seconds", #b.chat == 0, b.last())
		b.wait(2)
		check("ready at login", has(b.chat, "^AltNag: ready: Mooncloth %(Decayla Vesper%)%.$"), b.last())
		local n = #b.chat
		b.wait(120)
		check("not again from the tick", #b.chat == n, b.last())
	end
end
run("login notice", noticeAtNextLogin())

-- Mail -------------------------------------------------------------------------

local INBOX = {
	total = 57,
	mails = {
		{ sender = "Auction House", subject = "Auction successful: Copper Ore", money = 12345, daysLeft = 2.5, deletes = true },
		{ sender = "Belle Dozer", subject = "bars", daysLeft = 20, items = { { name = "Copper Bar", id = 2840, n = 20 }, { name = "Tin Bar", id = 3576, n = 5 } } },
		{ sender = "Someone", subject = "hello", daysLeft = 10 }, -- a letter: nothing to lose
		{ sender = "Belle Dozer", subject = "returned", daysLeft = 1.25, returned = true, deletes = true, items = { { name = "Linen Cloth", id = 2589, n = 1 } } },
	},
}

local function readsTheInbox()
	return function()
		local g = game({})
		g.login()
		g.openMail(INBOX)
		local box = g.me().mail
		check("mail read", box ~= nil)
		check("mails with something", box and #box.list == 3, box and #box.list)
		check("letters counted", box and box.letters == 1, box and box.letters)
		check("hidden counted", box and box.hidden == 53, box and box.hidden)
		local ah = box.list[1]
		check("ah money", ah.money == 12345 and #ah.items == 0)
		check("ah deleted", ah.deletes == true)
		check("ah expires", math.abs(ah.expires - (g.now - 1) - 2.5 * DAY) <= 1, ah.expires - g.now)
		local bars = box.list[2]
		check("items", #bars.items == 2 and bars.items[1].id == 2840 and bars.items[1].n == 20)
		check("returned on expiry", bars.deletes == false)
		check("returned flag", box.list[3].returned == true and box.list[3].deletes == true)
		g.fire("MAIL_CLOSED")
		g.inbox = nil -- the game lets go of the inbox
		g.fire("MAIL_INBOX_UPDATE")
		g.wait(1)
		check("not read after close", #g.me().mail.list == 3)
	end
end
run("inbox", readsTheInbox())

local function notReadAwayFromMailbox()
	return function()
		local g = game({})
		g.login()
		g.inbox = INBOX
		g.fire("MAIL_INBOX_UPDATE")
		g.wait(1)
		check("no read away from a mailbox", g.me().mail == nil)
	end
end
run("away from the mailbox", notReadAwayFromMailbox())

local function noticeNamesMailRunningOut(warnDays, wantText)
	return function()
		local g = game({})
		g.login()
		g.openMail(INBOX)
		if warnDays then g.slash("days " .. warnDays) end
		local saved = copy(g.db())
		local b = game({ first = "Belle", surname = "Dozer", saved = saved })
		b.now = g.now + 3600
		b.login()
		b.wait(11)
		if wantText then
			check("mail notice " .. wantText, has(b.chat, wantText), b.last())
		else
			check("no mail notice", not has(b.chat, "mail running out"), b.last())
		end
	end
end
run("mail notice", noticeNamesMailRunningOut(nil, "^AltNag: mail running out within 5 days: Decayla Vesper 2 %(first in 1 d 4 h, deleted%)%. /altnag for the list%.$"))
run("mail notice, 1 day", noticeNamesMailRunningOut("1", nil))

local function remembersSentMail(recipient, cod, fail, wantExpiresDays)
	return function()
		local saved
		do -- Will Fedd has logged in once.
			local w = game({ first = "Will", surname = "Fedd", class = "SHAMAN" })
			w.login()
			saved = copy(w.db())
		end
		local g = game({ saved = saved })
		g.login()
		g.send = { items = { { name = "Silk Cloth", id = 4306, n = 20 } }, money = 0, cod = cod or 0 }
		g.env.SendMail(recipient, "silk", "")
		g.fire(fail and "MAIL_FAILED" or "MAIL_SEND_SUCCESS")
		local will = g.db().chars["Will Fedd-PvE"]
		if wantExpiresDays then
			check("sent kept " .. recipient, will.sent and #will.sent == 1)
			local mail = will.sent and will.sent[1]
			check("sent expires", mail and mail.expires - g.now == wantExpiresDays * DAY, mail and mail.expires - g.now)
			check("sent from", mail and mail.from == "Decayla Vesper" and mail.items[1].id == 4306)
			-- Will opens the mailbox: what is in it replaces what was sent.
			local w = game({ first = "Will", surname = "Fedd", saved = copy(g.db()) })
			w.login()
			w.openMail({ mails = { { sender = "Decayla Vesper", subject = "silk", daysLeft = 30, items = { { name = "Silk Cloth", id = 4306, n = 20 } } } } })
			check("sent cleared at the mailbox", w.me().sent == nil and #w.me().mail.list == 1)
		else
			check("nothing kept " .. recipient, will.sent == nil)
		end
	end
end
run("sent to own character", remembersSentMail("will fedd", 0, false, 30))
run("sent with region suffix", remembersSentMail("Will Fedd-PvE", 0, false, 30))
run("sent C.O.D.", remembersSentMail("Will Fedd", 500, false, 3))
run("send failed", remembersSentMail("Will Fedd", 0, true, nil))
run("sent to someone else", remembersSentMail("Random Person", 0, false, nil))

local SYNDICATOR = {
	["Rea Gents-PvE"] = {
		details = { className = "SHAMAN" },
		mail = {
			{ itemID = 2589, itemCount = 20, itemLink = "|cffffffff|Hitem:2589|h[Linen Cloth]|h|r", quality = 1, expirationTime = 1800000000 + 3 * DAY },
			{ itemID = 2592, itemCount = 10, itemLink = "|cffffffff|Hitem:2592|h[Wool Cloth]|h|r", quality = 1, expirationTime = 1800000000 + 3 * DAY },
			{ itemID = 4306, itemCount = 5, itemLink = "|cffffffff|Hitem:4306|h[Silk Cloth]|h|r", quality = 1, expirationTime = 1800000000 + 20 * DAY },
		},
	},
	["Decayla Vesper-PvE"] = { details = { className = "PRIEST" }, mail = {} },
}

local function syndicatorStandsInUntilRead()
	return function()
		local g = game({ syndicator = SYNDICATOR })
		g.login()
		local rea
		for _, entry in ipairs(g.ns.Characters()) do
			if entry.key == "Rea Gents-PvE" then rea = entry end
		end
		check("rea from syndicator", rea ~= nil and rea.box.source == "syndicator")
		check("rea two mails", rea and #rea.mails == 2, rea and #rea.mails)
		check("rea class", rea and rea.class == "SHAMAN")
		local first = rea and rea.mails[1]
		check("rea item names", first and first.items[1].name == "Linen Cloth" and #first.items == 2)
		check("rea fate unknown", first and first.deletes == nil)
		g.wait(11)
		check("notice from syndicator", has(g.chat, "Rea Gents 1 %(first in 2 d 23 h%)"), g.last())
		-- Rea opens her mailbox: AltNag's own reading replaces Syndicator's.
		local r = game({ first = "Rea", surname = "Gents", class = "SHAMAN", saved = copy(g.db()), syndicator = SYNDICATOR })
		r.login()
		r.openMail({ mails = { { sender = "Auction House", subject = "x", money = 5, daysLeft = 9, deletes = true } } })
		for _, entry in ipairs(r.ns.Characters()) do
			if entry.key == "Rea Gents-PvE" then rea = entry end
		end
		check("own reading wins", rea.box.source == "read" and #rea.mails == 1 and rea.mails[1].money == 5)
	end
end
run("syndicator", syndicatorStandsInUntilRead())

-- Window -----------------------------------------------------------------------

local function windowLists()
	return function()
		local g = game({ known = { [MOONCLOTH] = true }, syndicator = SYNDICATOR })
		g.spellCD[MOONCLOTH] = { g.uptime - 100, 342000 }
		g.login()
		g.wait(3)
		g.openMail(INBOX)
		g.slash("")
		local rows = g.rows()
		check("window shown", g.env.AltNagFrame and g.env.AltNagFrame.shown)
		check("cooldown head", rows[1] == "Profession cooldowns", rows[1])
		check("cooldown row", has(rows, "^Decayla Vesper | Mooncloth | Tailoring | 3 d 22 h | $"), table.concat(rows, "\n"))
		check("mail head", has(rows, "^Mail running out within 5 days$"))
		check("returned mail row", has(rows, "^Decayla Vesper | Linen Cloth | Belle Dozer | 1 d 5 h | deleted$"), table.concat(rows, "\n"))
		check("money row", has(rows, "^Decayla Vesper | 12345c | Auction House | 2 d 11 h | deleted$"), table.concat(rows, "\n"))
		check("syndicator mail row", has(rows, "^Rea Gents | Linen Cloth x20 %+1 more | %? | 2 d 23 h | %?$"), table.concat(rows, "\n"))
		check("20-day mail not listed", not has(rows, "Copper Bar"))
		check("mailbox rows", has(rows, "^Decayla Vesper | 3 mails, 12345c | read just now | 1 d 5 h | %+53 hidden$"), table.concat(rows, "\n"))
		check("syndicator mailbox row", has(rows, "^Rea Gents | 2 mails | Syndicator | 2 d 23 h | $"), table.concat(rows, "\n"))

		local button = g.row("Linen Cloth | Belle Dozer")
		button:Run("OnEnter")
		local tip = g.env.GameTooltip.lines
		check("mail tooltip item", tip[1] == "Linen Cloth", tip[1])
		check("mail tooltip fate", has(tip, "^The game deletes it then"), table.concat(tip, "\n"))
		check("mail tooltip box", has(tip, "In Decayla Vesper's mailbox"))
		button = g.row("mails, 12345c")
		button:Run("OnEnter")
		tip = g.env.GameTooltip.lines
		check("box tooltip hidden", has(tip, "53 more mails the game did not show"), table.concat(tip, "\n"))
		check("box tooltip lists", has(tip, "Copper Bar x20 %+1 more | 19 d 23 h  returned"), table.concat(tip, "\n"))

		button = g.row("Mooncloth")
		button:Run("OnClick", "RightButton")
		check("right-click drops the row", g.me().cooldowns.Mooncloth == nil and not g.row("Mooncloth"))
		g.slash("")
		check("window hidden", not g.env.AltNagFrame.shown)
	end
end
run("window", windowLists())

local function windowWhenEmpty()
	return function()
		local g = game({})
		g.login()
		g.slash("")
		local rows = g.rows()
		check("empty parts", has(rows, "^None seen yet") and has(rows, "^Nothing runs out that soon") and has(rows, "^None read yet"), table.concat(rows, "\n"))
	end
end
run("window empty", windowWhenEmpty())

local function forgetsCharacter(name, wantGone)
	return function()
		local w = game({ first = "Will", surname = "Fedd" })
		w.login()
		local g = game({ saved = copy(w.db()) })
		g.login()
		g.slash("forget " .. name)
		check("forget " .. name, (g.db().chars["Will Fedd-PvE"] == nil) == wantGone, g.last())
	end
end
run("forget", forgetsCharacter("will fedd", true))
run("forget unknown", forgetsCharacter("nobody", false))

-- Popups while resting ----------------------------------------------------------

local function toastTexts(g)
	local out = {}
	for _, t in ipairs(g.toasts) do out[#out + 1] = t.title .. " / " .. t.name:gsub("\n", " / ") end
	return out
end

-- Decayla: Mooncloth used and ready, and her inbox with two mails running out.
local function readyDecayla(opts)
	opts = opts or {}
	local g = game({ known = { [MOONCLOTH] = true }, resting = opts.resting, noAlerts = opts.noAlerts })
	g.spellCD[MOONCLOTH] = { g.uptime - 100, 342000 }
	g.login()
	g.wait(3)
	g.openMail(INBOX)
	local saved = copy(g.db())
	saved.chars["Decayla Vesper-PvE"].cooldowns.Mooncloth.readyAt = g.now - 60
	local d = game({ known = { [MOONCLOTH] = true }, resting = opts.resting, noAlerts = opts.noAlerts, saved = saved })
	d.now = g.now
	return d
end

local function popsAtLoginWhenResting(resting, want)
	return function()
		local g = readyDecayla({ resting = resting })
		g.login()
		g.wait(9)
		check("no popups before the notice", #g.toasts == 0, #g.toasts)
		g.wait(2)
		local texts = toastTexts(g)
		check("popups " .. tostring(resting), #texts == want, table.concat(texts, "\n"))
		if want > 0 then
			check("cooldown popup", texts[1] == "Ready on Decayla Vesper / Mooncloth", texts[1])
			check("cooldown icon", g.toasts[1].icon == "spell" .. MOONCLOTH, g.toasts[1].icon)
			check("mail popup", texts[2] == "Mail will be deleted / Decayla Vesper / 2 mails, first in 1 d 5 h", texts[2])
			check("mail icon", g.toasts[2].icon == "Interface\\Icons\\INV_Letter_15")
			check("the game's recipe template", g.queues[1].template == "NewRecipeLearnedAlertFrameTemplate")
			check("one queue", #g.queues == 1, #g.queues)
			check("sound", g.sound == 1)
		end
		check("chat lines still there", has(g.chat, "^AltNag: ready: Mooncloth") and has(g.chat, "^AltNag: mail running out"), table.concat(g.chat, "\n"))
	end
end
run("popups at login, resting", popsAtLoginWhenResting(true, 2))
run("no popups at login, not resting", popsAtLoginWhenResting(false, 0))

local function popsWhenRestStarts()
	return function()
		local g = readyDecayla()
		g.login()
		g.wait(11)
		check("none outside", #g.toasts == 0)
		g.resting = true
		g.fire("PLAYER_UPDATE_RESTING")
		g.wait(2)
		check("both on entering rest", #g.toasts == 2, table.concat(toastTexts(g), "\n"))
		-- Out of the inn and back in within the hour: no repeat.
		g.resting = false
		g.fire("PLAYER_UPDATE_RESTING")
		g.wait(60)
		g.resting = true
		g.fire("PLAYER_UPDATE_RESTING")
		g.wait(2)
		check("no repeat within the hour", #g.toasts == 2, #g.toasts)
		-- Back in after an hour: again.
		g.resting = false
		g.fire("PLAYER_UPDATE_RESTING")
		g.wait(3600)
		g.resting = true
		g.fire("PLAYER_UPDATE_RESTING")
		g.wait(2)
		check("again after an hour", #g.toasts == 4, #g.toasts)
	end
end
run("popups as resting starts", popsWhenRestStarts())

local function restingBeforeNoticeWaits()
	return function()
		local g = readyDecayla()
		g.login()
		g.resting = true
		g.fire("PLAYER_UPDATE_RESTING")
		g.wait(5)
		check("nothing before the notice", #g.toasts == 0, #g.toasts)
		g.wait(6)
		check("with the notice", #g.toasts == 2, #g.toasts)
	end
end
run("resting before the notice", restingBeforeNoticeWaits())

local function popsWhenReadyWhileResting(resting)
	return function()
		local g = game({ known = { [MOONCLOTH] = true }, resting = resting })
		g.spellCD[MOONCLOTH] = { g.uptime - 342000 + 100, 342000 } -- 100 s left
		g.login()
		g.wait(12)
		-- At login only the heads-up: ready in a minute.
		check("heads-up popup " .. tostring(resting), #g.toasts == (resting and 1 or 0), #g.toasts)
		check("heads-up text", not resting or g.toasts[1].title == "Ready in 1 m", g.toasts[1] and g.toasts[1].title)
		g.spellCD[MOONCLOTH] = nil
		g.wait(120)
		check("chat when ready", has(g.chat, "ready now: Mooncloth"), g.last())
		check("popup when ready " .. tostring(resting), #g.toasts == (resting and 2 or 0), #g.toasts)
		check("ready text", not resting or g.toasts[2].title == "Ready on Decayla Vesper", g.toasts[2] and g.toasts[2].title)
	end
end
run("ready while resting", popsWhenReadyWhileResting(true))
run("ready while not resting", popsWhenReadyWhileResting(false))

local function noPopupsInCombat()
	return function()
		local g = readyDecayla({ resting = true })
		g.login()
		g.wait(3)
		g.combat = true
		g.wait(8)
		check("none in combat", #g.toasts == 0, #g.toasts)
	end
end
run("combat", noPopupsInCombat())

local function clicksOnPopup()
	return function()
		local g = readyDecayla({ resting = true })
		g.login()
		g.wait(11)
		local f = g.toasts[1].frame
		f:Run("OnClick", "RightButton", false)
		check("right-click closes", f.closed == true and not (g.env.AltNagFrame and g.env.AltNagFrame.shown))
		f:Run("OnClick", "LeftButton", false)
		check("left-click opens the list", g.env.AltNagFrame and g.env.AltNagFrame.shown)
		f:Run("OnClick", "LeftButton", false)
		check("stays open", g.env.AltNagFrame.shown)
	end
end
run("popup clicks", clicksOnPopup())

local function withoutAlertFrame()
	return function()
		local g = readyDecayla({ resting = true, noAlerts = true })
		g.login()
		g.wait(11)
		check("chat without popups", has(g.chat, "^AltNag: ready: Mooncloth"), g.last())
	end
end
run("no AlertFrame", withoutAlertFrame())

-- Ready soon ---------------------------------------------------------------------

-- Decayla's Mooncloth comes ready in `left` seconds, with `hours` set (nil: the default).
local function readySoon(left, hours, resting, wantLine, wantPopup)
	return function()
		local g = game({ known = { [MOONCLOTH] = true } })
		g.spellCD[MOONCLOTH] = { g.uptime - 342000 + left, 342000 }
		g.login()
		g.wait(3)
		if hours then g.slash("hours " .. hours) end
		local saved = copy(g.db())
		local b = game({ first = "Belle", surname = "Dozer", saved = saved, resting = resting })
		b.now = g.now
		b.login()
		b.wait(11)
		if wantLine then
			check("soon line " .. wantLine, has(b.chat, wantLine), table.concat(b.chat, "\n"))
		else
			check("no soon line", not has(b.chat, "ready within"), table.concat(b.chat, "\n"))
		end
		local texts = toastTexts(b)
		if wantPopup then
			check("soon popup " .. wantPopup, has(texts, wantPopup), table.concat(texts, "\n"))
		else
			check("no soon popup", #texts == 0, table.concat(texts, "\n"))
		end
	end
end
run("ready in 18 h", readySoon(18 * 3600 + 14, nil, true,
	"^AltNag: ready within 24 h: Mooncloth %(Decayla Vesper%) in 18 h 0 m%.$",
	"^Ready in 18 h 0 m / Mooncloth / Decayla Vesper$"))
run("ready in 30 h", readySoon(30 * 3600 + 14, nil, true, nil, nil))
run("ready in 30 h, hours 48", readySoon(30 * 3600 + 14, "48", true, "^AltNag: ready within 48 h: Mooncloth %(Decayla Vesper%) in 1 d 6 h%.$", "^Ready in 1 d 6 h / "))
run("hours 0 turns it off", readySoon(3 * 3600, "0", true, nil, nil))
run("soon, not resting", readySoon(18 * 3600 + 14, nil, false, "ready within 24 h", nil))

local function soonestFirst()
	return function()
		local g = game({ known = { [MOONCLOTH] = true, [ARCANITE] = true } })
		g.spellCD[MOONCLOTH] = { g.uptime - 342000 + 20 * 3600, 342000 }
		g.spellCD[ARCANITE] = { g.uptime - 169200 + 2 * 3600, 169200 }
		g.login()
		g.wait(11)
		check("soonest first", has(g.chat, "^AltNag: ready within 24 h: Transmute %(Decayla Vesper%) in 1 h 59 m, Mooncloth %(Decayla Vesper%) in 19 h 59 m%.$"), g.last())
	end
end
run("soonest first", soonestFirst())

local function hoursSetting(arg, want, wantSaid)
	return function()
		local g = game({})
		g.login()
		g.slash("hours " .. arg)
		check("hours " .. arg, g.db().soonHours == want, g.db().soonHours)
		check("said " .. arg, has(g.chat, wantSaid), g.last())
	end
end
run("hours 12", hoursSetting("12", 12, "from 12 hours before"))
run("hours 0", hoursSetting("0", 0, "only once they are ready"))
run("hours capped", hoursSetting("999", 240, "from 240 hours before"))

io.write(("%d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
