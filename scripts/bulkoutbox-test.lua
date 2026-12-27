-- Offline checks for BulkOutbox on a stand-in game: bags, a letter that
-- holds 12 stacks, a mail server that answers after a delay and can refuse,
-- stay silent or want a click, Syndicator's record and the mail frames.
-- The addon's files are loaded as the game loads them and driven by events
-- and by clicks on its window. Nothing here is the real game: that an addon
-- may send several mails from one click is the stand-in's guess.
--   lua5.1 scripts/bulkoutbox-test.lua            the checks
--   lua5.1 scripts/bulkoutbox-test.lua control    with one rule broken at a
--                                                 time: each must be caught
local DIR = "addons/BulkOutbox/"
local say = print
local function slurp(name)
	local f = assert(io.open(DIR .. name)); local s = f:read("*a"); f:close(); return s
end
local FILES = { "Rules.lua", "Core.lua", "Names.lua", "NameBox.lua", "BulkOutbox.lua" }
local SOURCE = {}
for _, name in ipairs(FILES) do SOURCE[name] = slurp(name) end

-- itemID = { name, class, subclass, equip, quality }
local ITEMS = {
	[1] = { "Silk Cloth", 7, 5 }, [2] = { "Wool Cloth", 7, 5 }, [3] = { "Felcloth", 7, 5 },
	[10] = { "Peacebloom", 7, 9 }, [11] = { "Sungrass", 7, 9 }, [20] = { "Medium Leather", 7, 6 },
	[30] = { "Raptor Flesh", 7, 8 }, [31] = { "Stag Meat", 7, 8 }, [40] = { "Jade", 7, 11 }, [41] = { "Soothing Spices", 7, 11 },
	[50] = { "Healing Potion", 0, 1 }, [60] = { "Old Page", 12, 0 }, [61] = { "Odd Key", 12, 0 },
	[70] = { "Cuffs of Intellect", 4, 1, "INVTYPE_WRIST", 2 }, [71] = { "Green Shirt", 4, 0, "INVTYPE_BODY", 2 },
	[72] = { "White Sword", 2, 7, "INVTYPE_WEAPON", 1 }, [73] = { "Blue Axe", 2, 0, "INVTYPE_WEAPON", 3 }, [80] = { "Conjured Moss", 7, 9 }, [90] = { "Hearthstone", 15, 0 },
}

local S, frames, ns, menu, chosen, out

local methods = {}
local W = { __index = function(_, k)
	if methods[k] then return methods[k] end
	if type(k) == "string" and k:match("^%u") then return function() end end
end }
local function widget(kind, name, template, parent)
	local w = setmetatable({ events = {}, scripts = {}, kind = kind, shown = true, enabled = true, children = {}, parent = parent }, W)
	if type(parent) == "table" and rawget(parent, "children") then table.insert(parent.children, w) end
	if name then _G[name] = w end
	if template == "DefaultPanelTemplate" then w.TitleContainer = { TitleText = widget("FontString") } end
	frames[#frames + 1] = w
	return w
end
function methods:RegisterEvent(e) self.events[e] = true end
function methods:SetScript(n, f) self.scripts[n] = f end
function methods:UnregisterAllEvents() self.events = {} end
function methods:SetText(t) self.text = t; if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self, false) end end
function methods:GetText() return self.text end
function methods:Show() if not self.shown then self.shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end end
local function hidden(w) -- a frame that goes takes what is in it along
	if w.scripts.OnHide then w.scripts.OnHide(w) end
	for _, child in ipairs(w.children) do if child.shown then hidden(child) end end
end
function methods:Hide() if self.shown then self.shown = false; hidden(self) end end
function methods:IsVisible()
	local w = self
	while type(w) == "table" and rawget(w, "children") do
		if not w.shown then return false end
		w = w.parent
	end
	return true
end
function methods:SetShown(v) if v then self:Show() else self:Hide() end end
function methods:IsShown() return self.shown end
function methods:SetEnabled(v) self.enabled = v and true or false end
function methods:SetHeight(h) self.h = h end
function methods:GetHeight() return self.h or 900 end
function methods:CreateFontString() return widget("FontString") end
function methods:CreateTexture() return widget("Texture") end

-- A Blizzard frame: the listed reads work, anything else is written down.
local function strict(name, state)
	local hooks = {}
	local reads = {
		IsVisible = function() return state.shown end,
		HookScript = function(_, script, fn) hooks[#hooks + 1] = { script, fn } end,
		GetText = function() return state.text or "" end,
	}
	state.set = function(shown)
		state.shown = shown
		for _, hook in ipairs(hooks) do
			if hook[1] == (shown and "OnShow" or "OnHide") then hook[2]() end
		end
	end
	return setmetatable({}, {
		__index = function(_, k)
			if reads[k] then return reads[k] end
			S.violations[#S.violations + 1] = "read of " .. name .. "." .. tostring(k)
		end,
		__newindex = function(_, k) S.violations[#S.violations + 1] = "write to " .. name .. "." .. tostring(k) end,
	})
end

local function fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

local function at(bag, slot) return S.bags[bag] and S.bags[bag][slot] or nil end
local function broken(text) S.violations[#S.violations + 1] = text end

local function resolve(letter)
	local to = letter.to
	if S.silent[to] then return end
	S.letter = {}
	if S.refuse[to] then
		S.letter = letter.items -- a refused letter keeps its items
		fire("UI_ERROR_MESSAGE", 1, S.refuse[to]); fire("MAIL_FAILED")
		return
	end
	S.mails[#S.mails + 1] = letter
	S.money = S.money - letter.price
	fire("MAIL_SEND_SUCCESS")
	S.leaving = { at = S.now + S.bagDelay, items = letter.items }
end

local function tick(seconds)
	for _ = 1, math.floor(seconds / 0.05 + 0.5) do
		S.now = S.now + 0.05
		if S.leaving and S.now >= S.leaving.at then
			for _, stack in pairs(S.leaving.items) do S.bags[stack.bag][stack.slot] = nil end
			S.leaving = nil
			fire("BAG_UPDATE_DELAYED")
		end
		if S.pending and S.now >= S.pending.at then
			local letter = S.pending.letter
			S.pending = nil
			resolve(letter)
		end
		for _, f in ipairs(frames) do
			if f.scripts.OnUpdate and f:IsVisible() then f.scripts.OnUpdate(f, 0.05) end
		end
	end
end

local ME = "Belle Dozer-PvE"
-- { bank alt or character = { level, crafts, holds = { { id, count, times } } } }
local function account(extra)
	local chars = {
		[ME] = { level = 46, crafts = { Blacksmithing = 160 } },
		["Lynn Encloth-PvE"] = { level = 1, holds = { { 1, 20, 9 }, { 20, 5, 1 } } },
		["Poppy Fields-PvE"] = { level = 1, holds = { { 10, 20, 6 } } },
		["Rea Gents-PvE"] = { level = 1, holds = { { 31, 20, 9 }, { 40, 1, 1 }, { 20, 3, 1 }, { 60, 1, 1 }, { 1, 2, 1 } } },
		["Will Fedd-PvE"] = { level = 1, holds = { { 50, 5, 4 } } },
		["Minnie Ral-PvE"] = { level = 1, holds = { { 40, 4, 9 } } },
		["Nora Morse-PvE"] = { level = 27, crafts = { Leatherworking = 150 }, holds = { { 10, 200, 1 } } },
		["Decayla Vesper-PvE"] = { level = 40, crafts = { Tailoring = 237, Enchanting = 167 } },
		["Brynn Gidon-PvE"] = { level = 27, crafts = { Enchanting = 150 } },
		["Far Away-Other"] = { level = 1, holds = { { 1, 20, 90 } } },
		["Hidden One-PvE"] = { level = 1, hidden = true, holds = { { 1, 20, 90 } } },
	}
	for k, v in pairs(extra or {}) do chars[k] = v end
	return chars
end

-- A new game with these stacks in the bags: { id, count, bound =, locked = }.
local function fresh(stacks, opts, mutate)
	opts = opts or {}
	S = { now = 100, latency = 0.3, bagDelay = opts.bagDelay or 0.1, bags = { [0] = {}, {}, {}, {}, {}, {} }, letter = {}, cursor = nil, mails = {},
		money = opts.money or 100000, silent = {}, refuse = {}, violations = {}, sendTab = { shown = true }, body = {}, unmailable = { [80] = true }, clicks = false }
	for i, stack in ipairs(stacks) do
		S.bags[math.floor((i - 1) / 16)][(i - 1) % 16 + 1] = { id = stack[1], count = stack[2] or 1, bound = stack.bound, locked = stack.locked }
	end
	frames, menu, out = {}, nil, {}
	local me = opts.me or ME
	issecretvalue, NUM_TOTAL_EQUIPPED_BAG_SLOTS, ATTACHMENTS_MAX_SEND = nil, 5, 12
	ITEM_QUALITY_COLORS, RAID_CLASS_COLORS, SlashCmdList = {}, {}, {}
	GetTime = function() return S.now end
	date = function() return "2026-12-26 12:00:00" end
	print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
	C_Timer = { After = function(_, fn) fn() end }
	UnitLevel = function() return 46 end
	C_SkillInfo = nil
	C_QuestLog = {
		GetNumQuestLogEntries = function() return 2 end,
		GetInfo = function(i) return i == 1 and { isHeader = true } or { questID = 7 } end,
		GetQuestObjectives = function() return opts.quest and { { type = "item", text = opts.quest }, { type = "monster", text = "Silk Cloth: 1/3" } } or {} end,
	}
	C_Item = { GetItemInfoInstant = function(id)
		local item = ITEMS[id]
		return id, nil, nil, item[4] or "", "icon", item[2], item[3]
	end,
	GetItemClassInfo = function(class) return ({ [0] = "Consumable", [7] = "Trade Goods", [12] = "Quest", [15] = "Miscellaneous" })[class] end,
	GetItemSubClassInfo = function(class, sub) return ({ [1] = "Potion", [7005] = "Cloth", [7009] = "Herb", [7011] = "Other", [12000] = "Quest" })[class * 1000 + sub] end }
	C_Mail = { IsCommandPending = function() return S.pending ~= nil end }
	C_Container = {
		GetContainerNumSlots = function() return 16 end,
		GetContainerItemInfo = function(bag, slot)
			local stack = at(bag, slot)
			if not stack then return nil end
			local item = ITEMS[stack.id]
			return { itemID = stack.id, stackCount = stack.count, isBound = stack.bound or false, isLocked = (stack.locked or stack.inLetter) and true or false,
				itemName = item[1], quality = item[5] or 1, hyperlink = "[" .. item[1] .. "]" }
		end,
		PickupContainerItem = function(bag, slot)
			local stack = at(bag, slot)
			if not stack or stack.locked or stack.inLetter then return end
			S.cursor = { bag = bag, slot = slot, id = stack.id, count = stack.count }
		end,
		UseContainerItem = function() broken("used an item") end,
	}
	CursorHasItem = function() return S.cursor ~= nil end
	ClearCursor = function() S.cursor = nil end
	ClickSendMailItemButton = function(i, back)
		if back then
			local stack = S.letter[i]
			if stack then at(stack.bag, stack.slot).inLetter = nil; S.letter[i] = nil end
			return
		end
		if not S.sendTab.shown then broken("filled a letter away from the tab") end
		if S.cursor and not S.unmailable[S.cursor.id] then
			if S.letter[i] then broken("put an item on another") end
			at(S.cursor.bag, S.cursor.slot).inLetter = true
			S.letter[i], S.cursor = S.cursor, nil
		end
	end
	HasSendMailItem = function(i) return S.letter[i] ~= nil end
	GetSendMailItem = function(i)
		local stack = S.letter[i]
		if stack then return ITEMS[stack.id][1], stack.id, "icon", S.miscount or stack.count, 1 end
	end
	GetSendMailPrice = function() local n = 0; for _ in pairs(S.letter) do n = n + 1 end; return 30 * n end
	GetMoney = function() return S.money end
	SetSendMailMoney = function(v) S.sendMoney = v end
	SetSendMailCOD = function(v) S.cod = v end
	S.sendMoney, S.cod = 500, 500 -- left over from a letter of before
	SendMail = function(to, subject, body)
		if S.pending or S.leaving then broken("sent while the last mail was not done") end
		if S.sendMoney ~= 0 or S.cod ~= 0 then broken("gold or C.O.D. in the mail") end
		if #subject == 0 or #subject > 64 then broken("subject of " .. #subject) end
		if body ~= "" then broken("a body") end
		if S.clicks then
			if S.clicked then S.clicked = false else return fire("ADDON_ACTION_BLOCKED", "BulkOutbox", "SendMail()") end
		end
		local items = {}
		for i, stack in pairs(S.letter) do items[i] = stack end
		if not next(items) then broken("an empty mail") end
		S.pending = { at = S.now + S.latency, letter = { to = to, subject = subject, items = items, price = GetSendMailPrice() } }
	end
	MenuUtil = { CreateContextMenu = function(_, build)
		menu, chosen = {}, {}
		local function level(path) -- "Parent > Child"
			local node = { CreateTitle = function() end, CreateDivider = function() end }
			function node:CreateButton(text, fn) menu[path .. text] = fn or true; return level(path .. text .. " > ") end
			function node:CreateRadio(text, is, set) menu[path .. text] = set; if is() then chosen[#chosen + 1] = text end end
			return node
		end
		build(nil, level(""))
	end }
	-- The guild, a community and friends. S.clock runs on by S.cost for
	-- every member asked for.
	local people = opts.people or {}
	S.clock, S.cost, S.asked, S.focus = 0, opts.cost or 0, 0, {}
	debugprofilestop = function() return S.clock end
	WOW_PROJECT_ID = 9
	IsShiftKeyDown = function() return S.shift or false end
	IsInGuild = function() return people.guild ~= nil end
	GetNumGuildMembers = function() return #(people.guild or {}) end
	GetGuildRosterInfo = function(i) S.clock = S.clock + S.cost; return people.guild[i] end
	C_FriendList = { GetNumFriends = function() return #(people.friends or {}) end,
		GetFriendInfoByIndex = function(i) if people.brokenFriends then error("no friends list") end; return { name = people.friends[i] } end }
	BNGetNumFriends = function() return #(people.bnet or {}) end
	C_BattleNet = { GetFriendNumGameAccounts = function() return 1 end, GetFriendGameAccountInfo = function(i) return people.bnet[i] end }
	C_Club = { IsEnabled = function() return true end,
		GetSubscribedClubs = function() return people.clubs or {} end,
		AreMembersReady = function(id) return not people.clubs[id].loading end,
		FocusMembers = function(id) S.focus[id] = true end, UnfocusMembers = function(id) S.focus[id] = nil end,
		GetClubMembers = function(id) local t = {}; if not people.clubs[id].loading then for i = 1, #people.clubs[id].members do t[i] = i end end; return t end,
		GetMemberInfo = function(id, i) S.asked = S.asked + 1; S.clock = S.clock + S.cost; return people.clubs[id].members[i] end }
	CreateFrame = function(kind, name, parent, template) return widget(kind, name, template, parent) end
	UIParent, GameTooltip = widget("Frame"), widget("GameTooltip")
	MailFrame, SendMailFrame = strict("MailFrame", { shown = true }), strict("SendMailFrame", S.sendTab)
	SendMailBodyEditBox = strict("SendMailBodyEditBox", S.body)

	local chars = opts.account or account()
	SYNDICATOR = {}
	ForeverJournalDB = { characters = { chars = {} }, gold = { characters = {} } }
	for key, c in pairs(chars) do
		local mail = {}
		for _, h in ipairs(c.holds or {}) do
			for _ = 1, h[3] do mail[#mail + 1] = { itemID = h[1], itemCount = h[2] } end
		end
		SYNDICATOR[key] = { mail = mail, bags = { { {} } }, bank = {}, bankTabs = {}, details = { faction = "Horde", show = { inventory = not c.hidden } } }
		ForeverJournalDB.characters.chars[key] = { level = c.level }
		local professions = {}
		for name, skill in pairs(c.crafts or {}) do professions[name] = { skill = skill } end
		ForeverJournalDB.gold.characters[key:match("^%S+") .. "-"] = { professions = professions }
	end
	Syndicator = { API = {
		GetAllCharacters = function() local t = {}; for k in pairs(SYNDICATOR) do t[#t + 1] = k end; return t end,
		GetByCharacterFullName = function(k) return SYNDICATOR[k] end,
		GetCurrentCharacter = function() return me end,
	} }
	if not opts.keepDB then BulkOutboxDB = nil end
	BulkOutboxFrame = nil
	ns = {}
	for _, name in ipairs(FILES) do
		local source = SOURCE[name]
		if mutate and mutate.file == name then
			local a, b = source:find(mutate.from, 1, true)
			assert(a, "nothing to break: " .. mutate.from)
			source = source:sub(1, a - 1) .. mutate.to .. source:sub(b + 1)
		end
		assert(loadstring(source, name))("BulkOutbox", ns)
	end
	fire("ADDON_LOADED", "BulkOutbox"); fire("PLAYER_LOGIN"); fire("MAIL_SHOW")
end

local function item(name)
	for _, i in ipairs(ns.items) do if i.name == name then return i end end
end
local function rowOf(name)
	for _, f in ipairs(frames) do
		if f:IsVisible() and f.item and f.item.name == name then return f end
	end
	error("no row on screen for " .. name)
end
local function click(name, mouse) local row = rowOf(name); row.scripts.OnClick(row, mouse or "LeftButton") end
local function button(text)
	for _, f in ipairs(frames) do if f.kind == "Button" and f.text and f.text:find(text, 1, true) == 1 then return f end end
end
local function press(f) assert(f.enabled, "button is off: " .. tostring(f.text)); S.clicked = true; f.scripts.OnClick(f) end
local function finish()
	for _ = 1, 120 do
		if not ns.Running() then return true end
		tick(1)
	end
	return false
end
-- "Lynn Encloth: Silk Cloth x20, ...; ..." of what arrived.
local function arrived()
	local lines = {}
	for _, m in ipairs(S.mails) do
		local t = {}
		for i = 1, 12 do if m.items[i] then t[#t + 1] = ITEMS[m.items[i].id][1] .. " x" .. m.items[i].count end end
		lines[#lines + 1] = m.to .. ": " .. table.concat(t, ", ")
	end
	return table.concat(lines, "; ")
end

local function suite(mutate)
	local checks, failures, lines = 0, 0, {}
	local function check(name, ok, got)
		checks = checks + 1
		if not ok then
			failures = failures + 1
			lines[#lines + 1] = "FAIL " .. name .. (got ~= nil and (" -> " .. tostring(got)) or "")
		end
	end
	local function run(name, fn)
		local ok, err = pcall(fn)
		check(name .. ": no error", ok, err)
		check(name .. ": no rule broken", #S.violations == 0, table.concat(S.violations, "; "))
	end

	-- Where one item goes, and whether it is ticked.
	local function goes(id, to, ticked, why, opts)
		return function()
			fresh({ { id, 3 } }, opts, mutate)
			local i = item(ITEMS[id][1])
			check("goes to", i.to == (to and to .. "-PvE" or nil), i.to)
			check("ticked", i.ticked == ticked, i.ticked)
			check("why", i.why == why, i.why)
		end
	end
	run("cloth to who keeps cloth, not to a hidden or far one", goes(1, "Lynn Encloth", true, "holds 180"))
	run("cloth nobody has, by its kind", goes(2, "Lynn Encloth", true, "keeps this kind"))
	run("herb to the bank alt, not to a played character holding more", goes(10, "Poppy Fields", true, "holds 120"))
	run("leather has no home: the leatherworker", goes(20, "Nora Morse", true, "for Leatherworking"))
	run("a gem by who holds it", goes(40, "Minnie Ral", true, "holds 36"))
	run("spices are filed with gems, but do not go to who keeps gems", goes(41, nil, false, ""))
	run("a potion is suggested, not ticked", goes(50, "Will Fedd", false, "holds 20"))
	run("a page someone collects", goes(60, "Rea Gents", true, "holds 1"))
	run("an unknown key", goes(61, nil, false, ""))
	run("green gear to the best enchanter", goes(70, "Decayla Vesper", true, "to disenchant"))
	run("a shirt is not disenchanted", goes(71, nil, false, ""))
	run("white gear is not disenchanted", goes(72, nil, false, ""))
	run("a tailor keeps cloth", goes(3, "Lynn Encloth", false, "your Tailoring", { me = "Decayla Vesper-PvE" }))
	run("the enchanter keeps green gear", goes(70, nil, false, "yours to disenchant", { me = "Decayla Vesper-PvE" }))
	run("a lesser enchanter sends it", goes(70, "Decayla Vesper", true, "to disenchant", { me = "Brynn Gidon-PvE" }))
	run("the leatherworker keeps leather", goes(20, "Lynn Encloth", false, "your Leatherworking", { me = "Nora Morse-PvE" }))
	run("quest item, count last", goes(30, "Rea Gents", false, "for a quest", { quest = "Raptor Flesh: 3/10" }))
	run("quest item, count first", goes(30, "Rea Gents", false, "for a quest", { quest = "10/10 Raptor Flesh" }))
	run("meat no quest asks for", goes(30, "Rea Gents", true, "keeps this kind", { quest = "Stag Meat: 3/10" }))

	run("bound stacks are not listed", function()
		fresh({ { 1, 20, bound = true }, { 1, 5 }, { 90, 1, bound = true } }, nil, mutate)
		check("count", item("Silk Cloth").count == 5, item("Silk Cloth").count)
		check("hearthstone", item("Hearthstone") == nil)
	end)

	run("send all: every ticked thing, to the right one, in mails of 12", function()
		local stacks = {}
		for _ = 1, 14 do stacks[#stacks + 1] = { 1, 20 } end
		stacks[#stacks + 1] = { 2, 4 }; stacks[#stacks + 1] = { 1, 7, bound = true }
		stacks[#stacks + 1] = { 10, 9 }; stacks[#stacks + 1] = { 50, 5 }; stacks[#stacks + 1] = { 70, 1 }
		fresh(stacks, nil, mutate)
		local all = button("Send All")
		check("says 4 mails", all.text == "Send All (4 mails)", all.text)
		press(all)
		check("busy: the button is off", not all.enabled)
		check("ends", finish())
		local to, cloth = {}, 0
		for _, m in ipairs(S.mails) do
			to[#to + 1] = m.to
			for _, stack in pairs(m.items) do if stack.id == 1 then cloth = cloth + stack.count end end
		end
		check("mails", table.concat(to, ",") == "Decayla Vesper,Lynn Encloth,Lynn Encloth,Poppy Fields", table.concat(to, ","))
		check("all the cloth", cloth == 280, cloth)
		check("the potion stays", item("Healing Potion") ~= nil and #ns.items == 1, #ns.items)
		check("status", ns.status == "Sent 4 mails.", ns.status)
		check("subject", S.mails[1].subject == "Cuffs of Intellect" and S.mails[3].subject == "Silk Cloth and 1 more", S.mails[3].subject)
		check("trace", #BulkOutboxDB.runs == 1 and table.concat(BulkOutboxDB.runs[1].log, "\n"):find("send: 12 stacks to Lynn Encloth%-PvE, postage 360") ~= nil)
	end)

	run("one character's part only", function()
		fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
		for _, f in ipairs(frames) do
			if f.shown and f.head == "Poppy Fields-PvE" then press(f.send) break end
		end
		check("ends", finish())
		check("sent", arrived() == "Poppy Fields: Peacebloom x9", arrived())
	end)

	run("ticks and choices are remembered per character", function()
		fresh({ { 1, 20 }, { 10, 9 }, { 50, 5 }, { 61, 1 } }, nil, mutate)
		click("Silk Cloth")
		click("Healing Potion")
		click("Odd Key") -- goes nowhere: a click asks who
		check("menu: no self, hidden or far character", menu["Lynn Encloth"] and not menu["Belle Dozer"] and not menu["Hidden One"] and not menu["Far Away"])
		menu["Will Fedd"]()
		click("Peacebloom", "RightButton"); menu["Nora Morse"]()
		check("chosen", item("Peacebloom").to == "Nora Morse-PvE" and item("Peacebloom").why == "your choice", item("Peacebloom").why)
		fresh({ { 1, 20 }, { 10, 9 }, { 50, 5 }, { 61, 1 } }, { keepDB = true }, mutate)
		press(button("Send All"))
		check("ends", finish())
		check("sent", arrived() == "Nora Morse: Peacebloom x9; Will Fedd: Healing Potion x5, Odd Key x1", arrived())
		fresh({ { 10, 9 } }, { keepDB = true, me = "Brynn Gidon-PvE" }, mutate)
		check("another character is not touched by it", item("Peacebloom").to == "Poppy Fields-PvE", item("Peacebloom").to)
		fresh({ { 10, 9 } }, { keepDB = true }, mutate)
		click("Peacebloom", "RightButton"); menu["Back to the suggestion"]()
		check("back to the suggestion", item("Peacebloom").to == "Poppy Fields-PvE" and not ns.IsChanged(10), item("Peacebloom").to)
	end)

	-- The name box: what is typed in it, the lines under it, its keys.
	local function box() return BulkOutboxNameFrame end
	local function typed(text) box().edit:SetText(text) end
	local function key(name, arg) box().edit.scripts["On" .. name .. "Pressed"](box().edit, arg) end
	local function listed()
		local t = {}
		for _, row in ipairs(box().rows) do
			if row.shown then t[#t + 1] = (row.mark.shown and ">" or "") .. row.name.text .. (row.from.text ~= "" and " [" .. row.from.text .. "]" or "") end
		end
		return table.concat(t, ", ")
	end

	-- Opens an item's menu and picks a line of it.
	local function pick(name, line)
		click(name, "RightButton")
		assert(menu[line], "not in the menu of " .. name .. ": " .. line)()
	end

	run("a character by name: added once, for all of yours, sent to", function()
		fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
		pick("Peacebloom", "Another character...")
		check("asks about the item", box().shown and box().question.text == "Who should get Peacebloom?", box().question.text)
		tick(0.1)
		typed("  zed   otheracc ")
		check("only as typed", listed() == '>"zed otheracc", as typed', listed())
		key("Enter")
		check("closed", not box().shown)
		check("chosen", item("Peacebloom").to == "Zed Otheracc-PvE" and item("Peacebloom").ticked, item("Peacebloom").to)
		check("the rest as before", item("Silk Cloth").to == "Lynn Encloth-PvE", item("Silk Cloth").to)
		press(button("Send All"))
		check("ends", finish())
		check("sent", arrived() == "Lynn Encloth: Silk Cloth x20; Zed Otheracc: Peacebloom x9", arrived())
		fresh({ { 10, 9 } }, { keepDB = true, me = "Brynn Gidon-PvE" }, mutate)
		check("not chosen for another of yours", item("Peacebloom").to == "Poppy Fields-PvE", item("Peacebloom").to)
		pick("Peacebloom", "Zed Otheracc")
		check("but on its menu", item("Peacebloom").to == "Zed Otheracc-PvE", item("Peacebloom").to)
	end)

	run("names that are not taken", function()
		fresh({ { 10, 9 } }, nil, mutate)
		for _, wrong in ipairs({ "", " ", "Zed Other-Realm", "Zed2", "|cffZed", "belle dozer" }) do
			pick("Peacebloom", "Another character...")
			tick(0.1); typed(wrong); press(button("Okay"))
			local says = box().hint.text
			check("stays open: " .. wrong, box().shown and says ~= "", says)
			check("says why: " .. wrong, wrong:find("%S") == nil or (says:find("without a realm") ~= nil) == (wrong:find("-", 1, true) ~= nil) and says:find("ff5555") ~= nil, says)
			check("nobody added: " .. wrong, next(BulkOutboxDB.typed) == nil and not ns.IsChanged(10))
		end
		typed("nora morse"); key("Enter")
		check("one of yours is chosen, not added", item("Peacebloom").to == "Nora Morse-PvE" and next(BulkOutboxDB.typed) == nil, item("Peacebloom").to)
		pick("Peacebloom", "Another character...")
		check("the complaint is gone", box().hint.text:find("ff5555") == nil, box().hint.text)
		typed("Zo\195\171 D'Arc"); key("Enter")
		check("accents and an apostrophe", item("Peacebloom").to == "Zo\195\171 D'Arc-PvE", item("Peacebloom").to)
	end)

	run("a typed name is of one realm and side", function()
		fresh({ { 10, 9 } }, nil, mutate)
		ns.AddTyped("Zed Otheracc")
		BulkOutboxDB.typed["Ally Cat-PvE"] = { faction = "Alliance" }
		BulkOutboxDB.typed["Zed Elsewhere-Other"] = { faction = "Horde" }
		fresh({ { 10, 9 } }, { keepDB = true }, mutate)
		click("Peacebloom", "RightButton")
		check("listed", menu["Zed Otheracc"] and not menu["Ally Cat"] and not menu["Zed Elsewhere"])
	end)

	local PEOPLE = {
		guild = { "Zed Otheracc-PvE", "Ezra Zedlock-PvE", "Lynn Encloth-PvE", "Belle Dozer-PvE", "Amy Azedo-PvE" },
		friends = { "Zelda Friend", "Zed Otheracc" },
		bnet = { { characterName = "Bo Zedson", realmName = "PvE", factionName = "Horde", wowProjectID = 9 },
			{ characterName = "Al Zedally", realmName = "PvE", factionName = "Alliance", wowProjectID = 9 },
			{ characterName = "Ret Zedail", realmName = "PvE", factionName = "Horde", wowProjectID = 1 }, {} },
		clubs = {
			{ clubId = 1, clubType = 1, name = "Night Owls", members = { { name = "Mo Zedmond" }, { name = "Far Zedaway-Other" }, { name = "Ally Zed", faction = 1 },
				{ name = "Me Zed", isSelf = true }, { name = nil } } },
			{ clubId = 2, clubType = 0, name = "Battle.net", members = { { name = "|Kq1|k" }, { name = "Zed Tag" } } },
		},
	}
	run("names from guild, communities and friends", function()
		fresh({ { 10, 9 } }, { people = PEOPLE }, mutate)
		pick("Peacebloom", "Another character...")
		tick(0.2)
		check("nothing typed, nothing listed", listed() == "", listed())
		typed("ZED")
		check("first names, then surnames, then inside; where from; not mine, far, other side or accounts", listed() ==
			'>Zed Otheracc [friend], Bo Zedson [friend], Ezra Zedlock [guild], Mo Zedmond [Night Owls], Amy Azedo [guild], "ZED", as typed', listed())
		key("Tab"); key("Arrow", "DOWN")
		check("marks move down", listed():find(">Ezra", 1, true) ~= nil, listed())
		S.shift = true; key("Tab"); S.shift = false
		key("Arrow", "UP"); key("Arrow", "UP")
		check("and round to what was typed", listed():find('>"ZED"', 1, true) ~= nil, listed())
		typed("oth zed")
		check("both words, any order", listed() == '>Zed Otheracc [friend], "oth zed", as typed', listed())
		typed("zed otheracc")
		check("a whole name is not offered as typed", listed() == ">Zed Otheracc [friend]", listed())
		typed("mo zed")
		key("Enter")
		check("taken", not box().shown and item("Peacebloom").to == "Mo Zedmond-PvE", item("Peacebloom").to)
		pick("Peacebloom", "Another character...")
		tick(0.2); typed("zed")
		check("then it is in the menu, not in the list", listed():find("Mo Zedmond") == nil, listed())
		box().rows[2].scripts.OnClick(box().rows[2])
		check("clicked", item("Peacebloom").to == "Bo Zedson-PvE", item("Peacebloom").to)
		pick("Peacebloom", "Another character...")
		key("Escape")
		check("Escape closes", not box().shown)
	end)

	run("a list that fails does not cost the others", function()
		fresh({ { 10, 9 } }, { people = { guild = PEOPLE.guild, friends = { "Zelda Friend" }, brokenFriends = true } }, mutate)
		pick("Peacebloom", "Another character...")
		tick(0.2); typed("zed")
		check("guild", listed():find("Zed Otheracc [guild]", 1, true) ~= nil, listed())
	end)

	run("a community of 3000: read in slices, best names first", function()
		local members = {}
		for i = 1, 3000 do members[i] = { name = ("Aa%s Member"):format(string.char(97 + i % 26, 97 + math.floor(i / 26) % 26, 97 + math.floor(i / 676))) } end
		members[3000] = { name = "Zed Last" }
		fresh({ { 10, 9 } }, { cost = 0.1, people = { clubs = { { clubId = 1, clubType = 1, name = "Big", members = members } } } }, mutate)
		pick("Peacebloom", "Another character...")
		typed("zed")
		local worst, frames = 0, 0
		repeat
			local before = S.clock
			tick(0.05)
			worst, frames = math.max(worst, S.clock - before), frames + 1
		until S.clock == before or frames > 500
		check("no frame over 3.2 ms", worst <= 3.2 and frames > 50, worst .. " ms in " .. frames)
		check("the last one is there", listed():find(">Zed Last [Big]", 1, true) ~= nil or listed():find("Zed Last [Big]", 1, true) ~= nil, listed())
		typed("member")
		check("seven and what was typed", #box().rows == 8 and listed():find('"member", as typed', 1, true) ~= nil and box().hint.text == "2992 more: type on.", box().hint.text)
	end)

	run("a community the game has still to load", function()
		local clubs = { { clubId = 1, clubType = 1, name = "Slow", loading = true, members = { { name = "Zed Late" }, { name = "Zed Later" } } } }
		fresh({ { 10, 9 } }, { people = { clubs = clubs, friends = { "Zed Otheracc" } } }, mutate)
		pick("Peacebloom", "Another character...")
		tick(0.2); typed("zed")
		check("asked for", S.focus[1] and listed() == '>Zed Otheracc [friend], "zed", as typed', listed())
		clubs[1].loading = false
		fire("CLUB_MEMBERS_UPDATED", 1); tick(0.2)
		check("added, the mark stays", listed() == 'Zed Late [Slow], Zed Later [Slow], >Zed Otheracc [friend], "zed", as typed', listed())
		fire("MAIL_CLOSED")
		check("let go when the list closes", not box().shown and next(S.focus) == nil)
	end)

	run("a kind given to a character", function()
		local bags = { { 1, 20 }, { 2, 5 }, { 10, 9 }, { 50, 5 }, { 60, 1 } }
		fresh(bags, nil, mutate)
		ns.AddTyped("Zed Otheracc")
		click("Silk Cloth", "RightButton")
		check("as suggested at first", table.concat(chosen, ",") == "As suggested", table.concat(chosen, ","))
		pick("Silk Cloth", "All Cloth goes to > Zed Otheracc")
		pick("Healing Potion", "All Consumable: Potion goes to > Zed Otheracc")
		pick("Old Page", "All Quest goes to > Poppy Fields")
		check("all of the kind", item("Silk Cloth").to == "Zed Otheracc-PvE" and item("Wool Cloth").to == "Zed Otheracc-PvE" and item("Wool Cloth").ticked)
		check("why", item("Wool Cloth").why == "gets this kind", item("Wool Cloth").why)
		check("another kind is not", item("Peacebloom").to == "Poppy Fields-PvE", item("Peacebloom").to)
		check("a potion is still not ticked", item("Healing Potion").to == "Zed Otheracc-PvE" and not item("Healing Potion").ticked)
		check("a bank alt can have a kind too", item("Old Page").to == "Poppy Fields-PvE" and item("Old Page").ticked, item("Old Page").to)
		pick("Wool Cloth", "Nora Morse")
		check("one item apart", item("Wool Cloth").to == "Nora Morse-PvE" and item("Silk Cloth").to == "Zed Otheracc-PvE")
		fresh(bags, { keepDB = true, me = "Brynn Gidon-PvE" }, mutate)
		check("for all of yours", item("Silk Cloth").to == "Zed Otheracc-PvE", item("Silk Cloth").to)
		fresh({ { 3, 5 } }, { keepDB = true, me = "Decayla Vesper-PvE" }, mutate)
		check("a tailor still keeps cloth", not item("Felcloth").ticked and item("Felcloth").why == "your Tailoring", item("Felcloth").why)
		fresh(bags, { keepDB = true }, mutate)
		pick("Silk Cloth", "All Cloth goes to > Will Fedd")
		click("Silk Cloth", "RightButton")
		check("one at a time", table.concat(chosen, ",") == "Will Fedd" and item("Silk Cloth").to == "Will Fedd-PvE", table.concat(chosen, ","))
		pick("Silk Cloth", "All Cloth goes to > As suggested")
		check("taken back", item("Silk Cloth").to == "Lynn Encloth-PvE", item("Silk Cloth").to)
		pick("Silk Cloth", "All Cloth goes to > Belle Dozer (stays here)")
		check("kept here", item("Silk Cloth").to == nil and item("Silk Cloth").why == "kept here", item("Silk Cloth").to)
		fresh(bags, { keepDB = true, me = "Brynn Gidon-PvE" }, mutate)
		check("sent there from elsewhere", item("Silk Cloth").to == "Belle Dozer-PvE", item("Silk Cloth").to)
	end)

	run("unbound gear to a bank alt instead of the enchanter", function()
		local bags = { { 70, 1 }, { 73, 1 }, { 72, 1 }, { 71, 1 } }
		fresh(bags, nil, mutate)
		check("at first only green, to the enchanter", item("Cuffs of Intellect").to == "Decayla Vesper-PvE" and item("Blue Axe").to == nil, item("Blue Axe").to)
		pick("Cuffs of Intellect", "All unbound gear goes to > Rea Gents")
		check("green goes", item("Cuffs of Intellect").to == "Rea Gents-PvE" and item("Cuffs of Intellect").ticked and item("Cuffs of Intellect").why == "gets all gear", item("Cuffs of Intellect").why)
		check("blue is hers too, not ticked", item("Blue Axe").to == "Rea Gents-PvE" and not item("Blue Axe").ticked, item("Blue Axe").to)
		check("white and shirts are not gear", item("White Sword").to == nil and item("Green Shirt").to == nil)
		click("White Sword", "RightButton")
		for line in pairs(menu) do check("no kind on a white sword: " .. line, not line:find("goes to")) end
		fresh({ { 70, 1 } }, { keepDB = true, me = "Decayla Vesper-PvE" }, mutate)
		check("the enchanter sends it too", item("Cuffs of Intellect").to == "Rea Gents-PvE" and item("Cuffs of Intellect").ticked, item("Cuffs of Intellect").why)
		fresh({ { 70, 1 } }, { keepDB = true, me = "Rea Gents-PvE" }, mutate)
		check("the bank alt keeps it", item("Cuffs of Intellect").to == nil and item("Cuffs of Intellect").why == "kept here", item("Cuffs of Intellect").why)
		fresh(bags, { keepDB = true }, mutate)
		pick("Cuffs of Intellect", "Decayla Vesper")
		check("one piece to disenchant", item("Cuffs of Intellect").to == "Decayla Vesper-PvE" and item("Blue Axe").to == "Rea Gents-PvE")
	end)

	run("removing a typed character", function()
		fresh({ { 1, 20 }, { 50, 5 }, { 10, 9 } }, nil, mutate)
		click("Silk Cloth", "RightButton")
		check("nobody to remove yet", not menu["Remove a character"])
		ns.AddTyped("Zed Otheracc")
		pick("Silk Cloth", "All Cloth goes to > Zed Otheracc")
		pick("Healing Potion", "Zed Otheracc")
		pick("Peacebloom", "Nora Morse")
		click("Silk Cloth", "RightButton")
		check("only typed ones", menu["Remove a character > Zed Otheracc"] and not menu["Remove a character > Nora Morse"])
		menu["Remove a character > Zed Otheracc"]()
		check("cloth as before", item("Silk Cloth").to == "Lynn Encloth-PvE", item("Silk Cloth").to)
		check("the potion is not ticked for someone else", item("Healing Potion").to == "Will Fedd-PvE" and not item("Healing Potion").ticked)
		check("other choices stay", item("Peacebloom").to == "Nora Morse-PvE", item("Peacebloom").to)
		ns.AddTyped("Zed Otheracc")
		check("back without the kind", ns.known.given[7005] == nil)
	end)

	run("no change from a menu left open during a run", function()
		fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
		ns.AddTyped("Zed Otheracc")
		click("Silk Cloth", "RightButton")
		local give, remove = menu["All Cloth goes to > Zed Otheracc"], menu["Remove a character > Zed Otheracc"]
		menu["Another character..."]()
		press(button("Send All"))
		give(); remove(); typed("Some Body"); key("Enter")
		check("nothing changed", BulkOutboxDB.typed["Zed Otheracc-PvE"] and not BulkOutboxDB.typed["Some Body-PvE"] and ns.known.given[7005] == nil and box().shown and box().hint.text:find("Not while mail is being sent") ~= nil, box().hint.text)
		check("ends", finish())
		check("sent as it was", arrived() == "Lynn Encloth: Silk Cloth x20; Poppy Fields: Peacebloom x9", arrived())
	end)

	run("a saved file of version 1.0", function()
		BulkOutboxDB = { chars = { [ME] = { level = 46, crafts = {}, tick = {}, to = { [10] = "Nora Morse-PvE" } } }, runs = {} }
		fresh({ { 1, 20 }, { 10, 9 } }, { keepDB = true }, mutate)
		check("read", item("Peacebloom").to == "Nora Morse-PvE" and item("Silk Cloth").to == "Lynn Encloth-PvE")
	end)

	run("an item no letter takes", function()
		fresh({ { 80, 5 }, { 10, 9 }, { 80, 5 } }, nil, mutate)
		press(button("Send All"))
		check("ends", finish())
		check("the rest goes", arrived() == "Poppy Fields: Peacebloom x9", arrived())
		check("status", ns.status == "Sent 1 mail. Cannot be mailed: Conjured Moss.", ns.status)
		check("nothing on the cursor", S.cursor == nil)
	end)

	run("a refused mail: the others go, nothing is lost", function()
		fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
		S.refuse["Lynn Encloth"] = "That mailbox is full."
		press(button("Send All"))
		check("ends", finish())
		check("sent", arrived() == "Poppy Fields: Peacebloom x9", arrived())
		check("status", ns.status == "Sent 1 mail. Lynn Encloth: That mailbox is full.", ns.status)
		check("letter emptied", next(S.letter) == nil and not at(0, 1).inLetter)
	end)

	run("no answer: stop, do not send on", function()
		fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
		S.silent["Lynn Encloth"] = true
		press(button("Send All"))
		check("ends", finish())
		check("nothing after it", #S.mails == 0, arrived())
		check("status", ns.status:find("No answer about the mail to Lynn Encloth", 1, true) ~= nil, ns.status)
	end)

	run("the game wants a click for each mail", function()
		fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
		S.clicks = true
		press(button("Send All"))
		check("ends", finish())
		check("one went, and it says so", #S.mails == 1 and ns.status:find("^Sent 1 mail%. The game wants a click for each mail") ~= nil, ns.status)
		check("letter emptied", next(S.letter) == nil)
		press(button("Send All"))
		check("ends again", finish())
		check("the next click sends the rest", #S.mails == 2, arrived())
	end)

	run("sent stacks that are slow to leave the bags", function()
		fresh({ { 1, 20 }, { 10, 9 } }, { bagDelay = 1 }, mutate)
		press(button("Send All"))
		check("ends", finish())
		check("each once", arrived() == "Lynn Encloth: Silk Cloth x20; Poppy Fields: Peacebloom x9", arrived())
	end)

	run("no money for postage", function()
		fresh({ { 1, 20 } }, { money = 10 }, mutate)
		press(button("Send All"))
		check("ends", finish())
		check("nothing sent", #S.mails == 0 and next(S.letter) == nil and ns.status == "Sent 0 mails. Not enough money for postage.", ns.status)
	end)

	run("the letter shows something else", function()
		fresh({ { 1, 20 } }, nil, mutate)
		S.miscount = 7
		press(button("Send All"))
		check("ends", finish())
		check("nothing sent", #S.mails == 0 and next(S.letter) == nil, arrived())
	end)

	run("a locked stack stays", function()
		fresh({ { 1, 20, locked = true }, { 1, 5 } }, nil, mutate)
		press(button("Send All"))
		check("ends", finish())
		check("sent", arrived() == "Lynn Encloth: Silk Cloth x5" and ns.status:find("locked") ~= nil, ns.status)
	end)

	local function ownLetter(prepare)
		return function()
			fresh({ { 1, 20 }, { 50, 1 } }, nil, mutate)
			prepare()
			press(button("Send All"))
			check("does not start", not ns.Running() and #S.mails == 0 and ns.status:find("letter of your own") ~= nil, ns.status)
		end
	end
	run("your own items in the letter", ownLetter(function()
		C_Container.PickupContainerItem(0, 2); ClickSendMailItemButton(1)
	end))
	run("your own text in the letter", ownLetter(function() S.body.text = "Dear Bob" end))

	local function interrupted(stop, want)
		return function()
			fresh({ { 1, 20 }, { 10, 9 } }, nil, mutate)
			press(button("Send All"))
			tick(0.1)
			stop()
			check("stopped", not ns.Running())
			tick(20)
			check("only the one on its way", #S.mails == 1, arrived())
			check("status", ns.status:find(want, 1, true) ~= nil, ns.status)
		end
	end
	run("cancel", interrupted(function() press(button("Cancel")) end, "Sent 0 mails, and one more was on its way. Cancelled."))
	run("leaving the tab", interrupted(function() S.sendTab.set(false) end, "the list was closed"))
	run("closing the mailbox", interrupted(function() fire("MAIL_CLOSED") end, "Mailbox closed."))

	run("window", function()
		fresh({ { 1, 20 } }, nil, mutate)
		check("shown with the tab", BulkOutboxFrame.shown)
		S.sendTab.set(false)
		check("gone with it", not BulkOutboxFrame.shown)
		S.sendTab.set(true)
		SlashCmdList.BULKOUTBOX()
		check("/bulkoutbox hides", not BulkOutboxFrame.shown)
		SlashCmdList.BULKOUTBOX()
		check("/bulkoutbox shows", BulkOutboxFrame.shown)
		fire("MAIL_CLOSED")
		SlashCmdList.BULKOUTBOX()
		check("away from a mailbox it says so", out[1] ~= nil and out[1]:find("only at a mailbox") ~= nil, out[1])
	end)
	return checks, failures, lines
end

if arg[1] == "control" then
	local CORE, RULES = "Core.lua", "Rules.lua"
	local missed = 0
	for _, mutate in ipairs({
		{ file = CORE, from = "if id and not info.isBound then", to = "if id then" },
		{ file = CORE, from = "SetSendMailMoney(0)", to = "" },
		{ file = CORE, from = "if not Settled(mail.stacks) and now - mail.sent < SETTLE_TIMEOUT then", to = "if false then" },
		{ file = CORE, from = "run.skip[mail.to] = true", to = "" },
		{ file = CORE, from = 'return "wrong"', to = "" },
		{ file = CORE, from = "if price > GetMoney() then", to = "if false then" },
		{ file = CORE, from = "if not LetterEmpty() or", to = "if" },
		{ file = CORE, from = "elseif #stacks < SLOTS then", to = "else" },
		{ file = RULES, from = "if not Mixed(kind) and", to = "if" },
		{ file = RULES, from = "stacks / total >= HOME_SHARE", to = "true" },
		{ file = RULES, from = "key ~= me and reachable and not hidden", to = "key ~= me and reachable" },
		{ file = RULES, from = "return to, false, \"your \" .. craft", to = "return to, true, \"your \" .. craft" },
		{ file = RULES, from = "return given, green,", to = "return given, true," },
		{ file = RULES, from = "or theirs == faction", to = "or true" },
		{ file = RULES, from = "char.to[itemID], char.tick[itemID] = nil, nil\n\t\t\tend", to = "end" },
		{ file = RULES, from = "Char(other).kinds[kind] = nil", to = "" },
		{ file = RULES, from = 'if given == known.me then', to = "if false then" },
		{ file = RULES, from = 'if name:find("-", 1, true) then', to = "if false then" },
		{ file = "Names.lua", from = "Bare(realm) ~= Bare(known.realm)", to = "false" },
		{ file = "Names.lua", from = "and side ~= known.faction", to = "and false" },
		{ file = "Names.lua", from = "debugprofilestop() >= sliceEnd", to = "false" },
		{ file = "Names.lua", from = "lower:find(\" \" .. text, 1, true) and 2 or 3", to = "3" },
		{ file = "Names.lua", from = "seen[other.name:lower()] = true", to = "" },
		{ file = "Names.lua", from = "C_Club.UnfocusMembers(id)", to = "" },
		{ file = "Names.lua", from = "club.clubType == CLUB_CHARACTER or", to = "club.clubType == 0 or club.clubType == CLUB_CHARACTER or" },
		{ file = "NameBox.lua", from = "local before = keep and lines[marked]", to = "local before" },
		{ file = "BulkOutbox.lua", from = "if not ns.Running() and ns.known then", to = "if ns.known then" },
		{ file = "BulkOutbox.lua", from = 'ns.Stop("Stopped: the list was closed.")', to = "" },
	}) do
		local _, failures = suite(mutate)
		if failures == 0 then
			missed = missed + 1
			say("NOT CAUGHT " .. mutate.file .. ": " .. mutate.from)
		end
	end
	say(missed == 0 and "control: every broken rule was caught" or (missed .. " broken rules not caught"))
	os.exit(missed == 0 and 0 or 1)
end

local checks, failures, lines = suite()
for _, line in ipairs(lines) do say(line) end
say(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
