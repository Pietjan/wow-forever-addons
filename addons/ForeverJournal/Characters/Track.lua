-- ForeverJournal, Characters: profession cooldowns and mail that runs out,
-- for every character on the account. This file keeps the record and says
-- what needs doing; UI/Characters.lua draws it.
--
-- Moved from AltNag/Core.lua (2026-12-13). What changed:
-- - It lives in the Journal's namespace as ns.Chars; its saved data is
--   ForeverJournalDB.characters, copied once from AltNagDB.
-- - The popups while resting (AltNag's Toast.lua) are gone, as decided;
--   the login chat lines stay. While AltNag itself is loaded they are left
--   to it, so nothing is said twice.
-- - It also keeps each character's level, at login and level up: no other
--   record has it.
-- - Its events are wired in Core.lua (ns.Init, ns.OnEvent); /altnag stays
--   AltNag's until it is retired.
--
-- What is read, and when:
--
-- - Cooldowns, for the character that is logged in: a few seconds after
--   the loading screen, when cooldowns change out of combat, after a craft
--   with a cooldown, and in the profession window. The recipes and items
--   are the ones Data.lua lists (from the client tables). The game's own
--   numbers are used: C_Spell.GetSpellCooldown, the profession window's
--   C_TradeSkillUI.GetRecipeCooldown, C_Container.GetItemCooldown. A craft
--   seen to be made while the game shows no cooldown for it is put on the
--   client's length for it, until the game shows a cooldown or that time
--   passes. Nothing is read in combat, where the game keeps cooldowns secret.
-- - Mail, for the character at a mailbox: every mail with an item or money,
--   with when it runs out (GetInboxHeaderInfo's days left) and whether the
--   game deletes it then or returns it to its sender (InboxItemCanDelete).
--   The game shows at most 50 mails; how many more there are is kept.
-- - Mail one of your characters sends another: kept on the receiver as
--   "sent", 30 days (C.O.D. 3), until the receiver's mailbox is read.
-- - A character whose mailbox AltNag has not read yet: Syndicator's record
--   of its mail, when Syndicator is there (items and when they run out; not
--   the sender, money, or deleted or returned).
--
-- Times are kept as the server's clock (GetServerTime), so they hold while
-- a character is logged out.
--
-- What it says: a few seconds after login (past STFU's quiet start), which
-- cooldowns are ready, which come ready within the next 24 hours, and which
-- mail runs out within the warning days; and
-- while you play, each cooldown that comes ready. A cooldown is only told
-- about once it has been seen running: a recipe you never use stays quiet.

local ADDON, root = ...
local ns = root.Chars or {}
root.Chars = ns
-- CooldownData.lua loads before this file, onto the Journal's namespace.
ns.dataBuild, ns.skills, ns.spells, ns.items = root.dataBuild, root.skills, root.spells, root.items
root.dataBuild, root.skills, root.spells, root.items = nil, nil, nil, nil

local IsSecret = issecretvalue or function() return false end

local DAY = 86400
local SLOTS = ATTACHMENTS_MAX_RECEIVE or 16
local SEND_SLOTS = ATTACHMENTS_MAX_SEND or 12
local MAIL_DAYS, COD_DAYS = 30, 3
local WARN_DAYS = 5
local SOON_HOURS = 24 -- cooldowns are told about this long before they are ready; 0 for never
local NOTICE_DELAY = 10 -- seconds after the loading screen; STFU drops addon lines for the first 5
local READ_DELAY = 3 -- seconds after the loading screen, for the first cooldown read
local TICK = 30
local WRAP = 2 ^ 32 / 1000 -- GetTime wraps here; a cooldown begun before the computer started reads late

ns.db = nil
ns.me = nil -- this character's key, "First Surname-PvE" as Syndicator has it

local function Num(v)
	if type(v) == "number" and not IsSecret(v) then
		return v
	end
	return 0
end

local function Text(v)
	if type(v) == "string" and not IsSecret(v) then
		return v
	end
	return ""
end

function ns.Now()
	return GetServerTime and GetServerTime() or time()
end

local function Changed()
	if ns.Changed then
		ns.Changed()
	end
end

-- AltNag still loaded: it says all this itself.
function ns.Quiet()
	local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
	return loaded and loaded("AltNag") and true or false
end

-- An answer to a command: always said.
local function Tell(text)
	local frame = DEFAULT_CHAT_FRAME
	if frame then
		frame:AddMessage("|cffffd100Journal|r: " .. text)
	end
end

-- What needs doing: left to AltNag while it is loaded.
local function Say(text)
	if not ns.Quiet() then
		Tell(text)
	end
end
ns.Say = Say

-- "3 d 5 h", "4 h 10 m", "12 m".
function ns.Span(seconds)
	seconds = math.max(0, math.floor(seconds))
	local d, h, m = math.floor(seconds / DAY), math.floor(seconds % DAY / 3600), math.floor(seconds % 3600 / 60)
	if d > 0 then
		return ("%d d %d h"):format(d, h)
	elseif h > 0 then
		return ("%d h %d m"):format(h, m)
	end
	return ("%d m"):format(math.max(1, m))
end

function ns.WarnDays()
	return ns.db and ns.db.warnDays or WARN_DAYS
end

function ns.SoonHours()
	return ns.db and ns.db.soonHours or SOON_HOURS
end

-- Characters -----------------------------------------------------------------

-- The ruleset stands in for the realm where names are unique per region,
-- as Syndicator does it, so the keys of both match.
local function Ruleset()
	local rules, enum = C_GameRules, Enum and Enum.GameRule
	local function On(rule)
		if not (rules and rules.IsGameRuleActive and rule) then
			return false
		end
		local ok, active = pcall(rules.IsGameRuleActive, rule)
		return ok and active == true
	end
	if not enum then
		return "PvE"
	end
	local pvp, rp = On(enum.PvPRuleset), On(enum.RPRuleset)
	if pvp and rp then
		return "RPPvP"
	elseif pvp then
		return "PvP"
	elseif rp then
		return "RP"
	elseif On(enum.HardcoreRuleset) then
		return "HC"
	end
	return "PvE"
end

-- This character's key and name.
function ns.Who()
	local first, second = UnitName("player")
	local name, realm = Text(first), nil
	if RegionalUniqueNamesEnabled and RegionalUniqueNamesEnabled() then
		local separator = Constants and Constants.CharacterNameSeparatorConsts
			and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
		if Text(second) ~= "" then
			name = name .. separator .. second
		end
		realm = Ruleset()
	else
		realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or ""
	end
	return name .. "-" .. realm, name
end

-- The name part of a key.
function ns.NameOf(key)
	return (key:gsub("%-[^%-]*$", ""))
end

local function Char(key)
	local char = ns.db.chars[key]
	if not char then
		char = {}
		ns.db.chars[key] = char
	end
	char.name = char.name or ns.NameOf(key)
	char.cooldowns = char.cooldowns or {}
	char.known = char.known or {}
	return char
end
ns.Char = Char

local function Syndicator()
	local api = _G.Syndicator and _G.Syndicator.API
	if api and api.GetAllCharacters and api.GetByCharacterFullName then
		return api
	end
end

-- The key of one of your characters by the name a letter was sent to
-- ("will fedd", "Will Fedd-PvE"); nil for anyone else.
function ns.FindChar(recipient)
	local want = Text(recipient):gsub("%-.*$", ""):lower()
	if want == "" then
		return nil
	end
	for key, char in pairs(ns.db.chars) do
		if (char.name or ns.NameOf(key)):lower() == want then
			return key
		end
	end
	local api = Syndicator()
	if api then
		local ok, keys = pcall(api.GetAllCharacters)
		for _, key in ipairs(ok and type(keys) == "table" and keys or {}) do
			if ns.NameOf(key):lower() == want then
				return key
			end
		end
	end
	return nil
end

function ns.Forget(name)
	local key = ns.FindChar(name)
	if key and ns.db.chars[key] then
		ns.db.chars[key] = nil
		Changed()
		return key
	end
	return nil
end

-- Cooldowns ------------------------------------------------------------------

-- Seconds left of a cooldown that began at start and lasts duration (in
-- GetTime's seconds): 0 when there is none, nil when the game did not say.
local function Left(start, duration)
	if type(start) ~= "number" or type(duration) ~= "number" or IsSecret(start) or IsSecret(duration) then
		return nil
	end
	if start == 0 or duration < 60 then
		return 0 -- none, or only the global cooldown
	end
	-- A cooldown begun before the computer started has a start before 0,
	-- or one GetTime wrap later. Neither is seen in Forever yet.
	local now = GetTime()
	if start > now + 1 then
		start = start - WRAP
	end
	return math.max(0, start + duration - now)
end
ns.Left = Left

local function SpellLeft(spell)
	if not (C_Spell and C_Spell.GetSpellCooldown) then
		return nil
	end
	local ok, info = pcall(C_Spell.GetSpellCooldown, spell)
	if not ok or type(info) ~= "table" then
		return nil
	end
	return Left(info.startTime, info.duration)
end

local function ItemLeft(item)
	local get = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
	if not get then
		return nil
	end
	local ok, start, duration = pcall(get, item)
	if not ok then
		return nil
	end
	return Left(start, duration)
end

local function Owns(item)
	local count = C_Item and C_Item.GetItemCount or GetItemCount
	if not count then
		return false
	end
	local ok, n = pcall(count, item, true)
	return ok and Num(n) > 0
end

local function Knows(char, spell)
	if char.known[spell] then
		return true
	end
	for _, fn in ipairs({ IsPlayerSpell or false, IsSpellKnown or false }) do
		if fn then
			local ok, yes = pcall(fn, spell)
			if ok and yes == true then
				return true
			end
		end
	end
	return false
end

local function Secret()
	if InCombatLockdown and InCombatLockdown() then
		return true
	end
	if C_Secrets and C_Secrets.ShouldCooldownsBeSecret then
		local ok, secret = pcall(C_Secrets.ShouldCooldownsBeSecret)
		return ok and secret == true
	end
	return false
end

-- Reads this character's cooldowns. window[spell] holds what the profession
-- window said: seconds left, 0 for ready.
--
-- Each cooldown keeps where its time came from (source): "game" (the
-- spell or item cooldown), "window" (the profession window) or "cast" (a
-- craft seen made, on the client's length). A 0 from the spell or item
-- cooldown only clears a time that the same call gave: if it is blind to
-- profession cooldowns, what the window or a craft said stands until its
-- time passes.
function ns.ReadCooldowns(window)
	if not ns.db or not ns.me or Secret() then
		return
	end
	window = window or {}
	local char, now = Char(ns.me), ns.Now()
	local found = {}
	local function Add(row, fromGame, fromWindow, fields)
		local entry = found[row]
		if not entry then
			entry = fields
			found[row] = entry
		end
		if fromGame ~= nil then
			entry.game = math.max(entry.game or 0, fromGame)
		end
		if fromWindow ~= nil then
			entry.window = math.max(entry.window or 0, fromWindow)
		end
	end

	for spell, data in pairs(ns.spells) do
		local fromGame, fromWindow = SpellLeft(spell), window[spell]
		if Knows(char, spell) or (fromGame or 0) > 0 or fromWindow ~= nil then
			char.known[spell] = true
			Add(data[3], fromGame, fromWindow, { skill = data[1], spell = spell })
		end
	end
	for item, data in pairs(ns.items) do
		local fromGame = ItemLeft(item)
		if Owns(item) or (fromGame or 0) > 0 then
			Add(data[4], fromGame, nil, { skill = data[1], item = item })
		elseif char.cooldowns[data[4]] and (char.cooldowns[data[4]].readyAt or 0) <= now then
			char.cooldowns[data[4]] = nil -- the item is gone and its cooldown over
		end
	end

	for row, entry in pairs(found) do
		local cd = char.cooldowns[row] or {}
		char.cooldowns[row] = cd
		cd.skill = entry.skill
		cd.spell = entry.spell or (not entry.item and cd.spell) or nil
		cd.item = entry.item or (not entry.spell and cd.item) or nil
		cd.read = now
		local fromGame, fromWindow = entry.game, entry.window
		if (fromGame or 0) > 0 or (fromWindow or 0) > 0 then
			local left, source = fromGame or 0, "game"
			if (fromWindow or 0) > left then
				left, source = fromWindow, "window"
			end
			cd.readyAt, cd.source, cd.used, cd.told = now + math.floor(left + 0.5), source, true, nil
		elseif fromWindow == 0 then
			cd.readyAt, cd.source = math.min(cd.readyAt or now, now), "window"
		elseif fromGame == 0 then
			if (cd.readyAt or 0) <= now or cd.source == "game" or cd.source == nil then
				cd.readyAt, cd.source = math.min(cd.readyAt or now, now), "game"
			end
		else
			cd.readyAt = cd.readyAt or now -- nothing said: what was known stands
		end
	end
	Changed()
end

-- A craft with a cooldown was made (or a cooldown item used): put it on the
-- client's length now; the game's own number overrules this when it shows.
function ns.Cast(spell)
	if not ns.db or not ns.me or type(spell) ~= "number" or IsSecret(spell) then
		return false
	end
	local row, skill, length, item
	local data = ns.spells[spell]
	if data then
		row, skill, length = data[3], data[1], data[2]
	else
		for id, itemData in pairs(ns.items) do
			if itemData[3] == spell then
				row, skill, length, item = itemData[4], itemData[1], itemData[2], id
			end
		end
	end
	if not row then
		return false
	end
	local char, now = Char(ns.me), ns.Now()
	if data then
		char.known[spell] = true
	end
	local cd = char.cooldowns[row] or {}
	char.cooldowns[row] = cd
	cd.skill, cd.spell, cd.item = skill, data and spell or nil, item
	cd.readyAt, cd.source, cd.used, cd.told, cd.read = now + length, "cast", true, nil, now
	Changed()
	return true
end

-- The profession window is open: which of its recipes are learned, and
-- their cooldowns as the window has them.
function ns.ReadRecipes()
	local T = C_TradeSkillUI
	if not ns.db or not T or not T.GetRecipeInfo then
		return
	end
	for _, other in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }) do
		if T[other] then
			local ok, yes = pcall(T[other])
			if ok and yes then
				return -- someone else's recipes
			end
		end
	end
	local sure = {}
	for spell in pairs(ns.spells) do
		local ok, info = pcall(T.GetRecipeInfo, spell)
		if ok and type(info) == "table" and info.learned == true and T.GetRecipeCooldown then
			local ok2, cooldown = pcall(T.GetRecipeCooldown, spell)
			if ok2 and (cooldown == nil or (type(cooldown) == "number" and not IsSecret(cooldown))) then
				sure[spell] = cooldown or 0
			end
		end
	end
	ns.ReadCooldowns(sure)
end

function ns.ForgetCooldown(key, row)
	local char = ns.db.chars[key]
	if char and char.cooldowns[row] then
		char.cooldowns[row] = nil
		for spell, data in pairs(ns.spells) do
			if data[3] == row then
				char.known[spell] = nil
			end
		end
		Changed()
	end
end

-- Mail -----------------------------------------------------------------------

ns.atMailbox = false

local function MailItem(name, itemID, texture, count, quality)
	return { id = Num(itemID), n = math.max(1, Num(count)), name = Text(name), q = Num(quality), icon = texture }
end

function ns.ReadInbox()
	if not ns.db or not ns.me or not ns.atMailbox then
		return
	end
	local shown, total = GetInboxNumItems()
	shown, total = Num(shown), Num(total)
	local now = ns.Now()
	local list, letters = {}, 0
	for mail = 1, shown do
		local _, _, sender, subject, money, cod, daysLeft, itemCount, _, wasReturned, _, _, isGM = GetInboxHeaderInfo(mail)
		money, cod = Num(money), Num(cod)
		local items = {}
		if Num(itemCount) > 0 then
			for slot = 1, SLOTS do
				if not HasInboxItem or HasInboxItem(mail, slot) then
					local name, itemID, texture, count, quality = GetInboxItem(mail, slot)
					if Num(itemID) > 0 then
						items[#items + 1] = MailItem(name, itemID, texture, count, quality)
					end
				end
			end
		end
		if money > 0 or #items > 0 then
			local deletes
			if InboxItemCanDelete then
				local ok, yes = pcall(InboxItemCanDelete, mail)
				if ok and not IsSecret(yes) then
					deletes = yes and true or false
				end
			end
			list[#list + 1] = {
				from = Text(sender), subject = Text(subject), money = money, cod = cod,
				expires = now + math.floor(Num(daysLeft) * DAY), deletes = deletes,
				returned = wasReturned == true or nil, gm = isGM == true or nil, items = items,
			}
		else
			letters = letters + 1
		end
	end
	local char = Char(ns.me)
	char.mail = { read = now, list = list, hidden = math.max(0, total - shown), letters = letters }
	char.sent = nil -- what was sent here is in the inbox now, or among the hidden
	Changed()
end

-- A letter being sent, until the game says it went.
local sending

function ns.Sending(recipient, subject)
	sending = nil
	if not ns.db or not ns.me then
		return
	end
	local key = ns.FindChar(recipient)
	if not key or key == ns.me then
		return
	end
	local items = {}
	if GetSendMailItem then
		for slot = 1, SEND_SLOTS do
			local name, itemID, texture, count, quality = GetSendMailItem(slot)
			if Num(itemID) > 0 then
				items[#items + 1] = MailItem(name, itemID, texture, count, quality)
			end
		end
	end
	local money = Num(GetSendMailMoney and GetSendMailMoney())
	local cod = Num(GetSendMailCOD and GetSendMailCOD())
	if #items == 0 and money == 0 then
		return
	end
	local _, myName = ns.Who()
	sending = { key = key, mail = { from = myName, subject = Text(subject), money = money, cod = cod, items = items, sent = true, deletes = false } }
end

function ns.Sent()
	if not sending then
		return
	end
	local now = ns.Now()
	local mail = sending.mail
	mail.at = now
	mail.expires = now + (mail.cod > 0 and COD_DAYS or MAIL_DAYS) * DAY
	local char = Char(sending.key)
	char.sent = char.sent or {}
	char.sent[#char.sent + 1] = mail
	sending = nil
	Changed()
end

function ns.SendFailed()
	sending = nil
end

-- Syndicator's mail of a character: its items, each with when it runs out;
-- items that run out at the same second are taken to be one mail.
local function SyndicatorMail(key)
	local api = Syndicator()
	if not api then
		return nil
	end
	local ok, data = pcall(api.GetByCharacterFullName, key)
	if not ok or type(data) ~= "table" or type(data.mail) ~= "table" then
		return nil
	end
	local byTime, list = {}, {}
	for _, item in ipairs(data.mail) do
		local at = Num(item.expirationTime)
		if at > 0 and Num(item.itemID) > 0 then
			local mail = byTime[at]
			if not mail then
				mail = { from = "", subject = "", money = 0, cod = 0, expires = at, items = {}, syndicator = true }
				byTime[at] = mail
				list[#list + 1] = mail
			end
			local name = Text(item.itemLink):match("|h%[(.-)%]|h") or ""
			mail.items[#mail.items + 1] = MailItem(name, item.itemID, item.iconTexture, item.itemCount, item.quality)
		end
	end
	return list
end

-- Every character with something to show:
-- { key, name, class, cooldowns, mail = { read, hidden, letters, source }, mails }.
function ns.Characters()
	local out, seen = {}, {}
	local api = Syndicator()
	local function Class(key)
		if not api then
			return nil
		end
		local ok, data = pcall(api.GetByCharacterFullName, key)
		return ok and type(data) == "table" and type(data.details) == "table" and data.details.className or nil
	end
	local function Add(key, char)
		seen[key] = true
		local entry = { key = key, name = char and char.name or ns.NameOf(key), class = char and char.class or Class(key),
			cooldowns = char and char.cooldowns or {}, mails = {}, box = {} }
		if char and char.mail then
			entry.box = { read = char.mail.read, hidden = char.mail.hidden or 0, letters = char.mail.letters or 0, source = "read" }
			for _, mail in ipairs(char.mail.list or {}) do
				entry.mails[#entry.mails + 1] = mail
			end
		else
			local list = SyndicatorMail(key)
			if list then
				entry.box = { source = "syndicator" }
				for _, mail in ipairs(list) do
					entry.mails[#entry.mails + 1] = mail
				end
			end
		end
		for _, mail in ipairs(char and char.sent or {}) do
			entry.mails[#entry.mails + 1] = mail
		end
		out[#out + 1] = entry
	end
	for key, char in pairs(ns.db.chars) do
		Add(key, char)
	end
	if api then
		local ok, keys = pcall(api.GetAllCharacters)
		for _, key in ipairs(ok and type(keys) == "table" and keys or {}) do
			if not seen[key] then
				local list = SyndicatorMail(key)
				if list and #list > 0 then
					Add(key, nil)
				end
			end
		end
	end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

-- Telling --------------------------------------------------------------------

local function Ready(cd, now)
	return (cd.readyAt or 0) <= now
end

-- What needs doing now:
--   ready:  every used cooldown that is ready, { key, name, row, cd }, by character then row
--   soon:   per character with mail running out within the warning days,
--           { key, name, n, first, deletes }, the soonest first
--   coming: every used cooldown that comes ready within the "soon" hours,
--           { key, name, row, cd }, the soonest first
function ns.Due(now)
	local warn = now + ns.WarnDays() * DAY
	local within = now + ns.SoonHours() * 3600
	local ready, soon, coming = {}, {}, {}
	for _, entry in ipairs(ns.Characters()) do
		local rows = {}
		for row, cd in pairs(entry.cooldowns) do
			if cd.used and Ready(cd, now) then
				rows[#rows + 1] = row
			elseif cd.used and cd.readyAt <= within then
				coming[#coming + 1] = { key = entry.key, name = entry.name, row = row, cd = cd }
			end
		end
		table.sort(rows)
		for _, row in ipairs(rows) do
			ready[#ready + 1] = { key = entry.key, name = entry.name, row = row, cd = entry.cooldowns[row] }
		end
		local n, first, deletes = 0, nil, false
		for _, mail in ipairs(entry.mails) do
			if mail.expires > now and mail.expires <= warn then
				n = n + 1
				first = math.min(first or mail.expires, mail.expires)
				deletes = deletes or mail.deletes == true
			end
		end
		if n > 0 then
			soon[#soon + 1] = { key = entry.key, name = entry.name, n = n, first = first, deletes = deletes }
		end
	end
	table.sort(soon, function(a, b) return a.first < b.first end)
	table.sort(coming, function(a, b)
		if a.cd.readyAt ~= b.cd.readyAt then
			return a.cd.readyAt < b.cd.readyAt
		end
		return a.name .. a.row < b.name .. b.row
	end)
	return ready, soon, coming
end

-- At login: every used cooldown that is ready or comes ready within the
-- "soon" hours, and mail running out within the warning days, per
-- character.
function ns.Notice()
	if not ns.db then
		return
	end
	local now = ns.Now()
	local ready, soon, coming = ns.Due(now)
	local parts = {}
	for _, r in ipairs(ready) do
		r.cd.told = true
		parts[#parts + 1] = ("%s (%s)"):format(r.row, r.name)
	end
	if #parts > 0 then
		Say("ready: " .. table.concat(parts, ", ") .. ".")
	end
	parts = {}
	for _, c in ipairs(coming) do
		parts[#parts + 1] = ("%s (%s) in %s"):format(c.row, c.name, ns.Span(c.cd.readyAt - now))
	end
	if #parts > 0 then
		Say(("ready within %d h: %s."):format(ns.SoonHours(), table.concat(parts, ", ")))
	end
	parts = {}
	for _, s in ipairs(soon) do
		parts[#parts + 1] = ("%s %d (first in %s%s)"):format(s.name, s.n, ns.Span(s.first - now), s.deletes and ", |cffff4040deleted|r" or "")
	end
	if #parts > 0 then
		Say(("mail running out within %d days: %s. /journal characters for the list."):format(ns.WarnDays(), table.concat(parts, ", ")))
	end
	ns.started = true
end

-- While playing: each used cooldown that has just come ready, once.
function ns.Tick()
	if not ns.db then
		return
	end
	local now = ns.Now()
	local ready = {}
	for key, char in pairs(ns.db.chars) do
		for row, cd in pairs(char.cooldowns or {}) do
			if cd.used and not cd.told and Ready(cd, now) then
				cd.told = true
				ready[#ready + 1] = { key = key, name = char.name or ns.NameOf(key), row = row, cd = cd }
			end
		end
	end
	table.sort(ready, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.row < b.row
	end)
	if #ready > 0 then
		local parts = {}
		for _, r in ipairs(ready) do
			parts[#parts + 1] = ("%s (%s)"):format(r.row, r.name)
		end
		Say("ready now: " .. table.concat(parts, ", ") .. ".")
	end
	Changed()
end

-- Events ---------------------------------------------------------------------

local pending = {}
local function Later(fn, delay)
	if pending[fn] then
		return
	end
	pending[fn] = true
	C_Timer.After(delay or 0.2, function()
		pending[fn] = nil
		fn()
	end)
end
ns.Later = Later

-- The addon has loaded: its saved data.
function ns.Init(db)
	ns.db = db
	ns.db.chars = ns.db.chars or {}
end

-- This character's level, kept for the Characters list.
function ns.Level(level)
	if ns.db and ns.me then
		Char(ns.me).level = tonumber(level) or Num(UnitLevel("player"))
		Changed()
	end
end

ns.EVENTS = { "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "SPELL_UPDATE_COOLDOWN", "BAG_UPDATE_COOLDOWN", "PLAYER_REGEN_ENABLED",
	"UNIT_SPELLCAST_SUCCEEDED", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED",
	"MAIL_SEND_SUCCESS", "MAIL_FAILED", "PLAYER_LEVEL_UP",
	-- Rest.lua's:
	"UPDATE_EXHAUSTION", "PLAYER_UPDATE_RESTING", "PLAYER_XP_UPDATE", "PLAYER_LOGOUT" }

-- Core.lua's events frame hands these on.
function ns.OnEvent(event, arg1, arg2, arg3)
	if not ns.db then
		return
	end
	if ns.RestEvent then
		ns.RestEvent(event)
	end
	if event == "PLAYER_LOGIN" then
		local key, name = ns.Who()
		ns.me = key
		local char = Char(key)
		char.name = name
		char.class = select(2, UnitClass("player")) or char.class
		char.level = Num(UnitLevel("player"))
		if hooksecurefunc and SendMail then
			hooksecurefunc("SendMail", function(recipient, subject) ns.Sending(recipient, subject) end)
		end
		C_Timer.NewTicker(TICK, function() ns.Tick() end)
	elseif event == "PLAYER_LEVEL_UP" then
		ns.Level(arg1)
	elseif event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(READ_DELAY, function() ns.ReadCooldowns() end)
		if arg1 or arg2 then -- a login or a reload
			C_Timer.After(NOTICE_DELAY, function() ns.Notice() end)
		end
	elseif event == "SPELL_UPDATE_COOLDOWN" or event == "BAG_UPDATE_COOLDOWN" or event == "PLAYER_REGEN_ENABLED" then
		Later(ns.ReadCooldowns, 1)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if arg1 == "player" and ns.Cast(arg3) then
			C_Timer.After(2, function() ns.ReadCooldowns() end)
		end
	elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
		Later(ns.ReadRecipes, 0.5)
	elseif event == "MAIL_SHOW" then
		ns.atMailbox = true
	elseif event == "MAIL_INBOX_UPDATE" then
		Later(ns.ReadInbox)
	elseif event == "MAIL_CLOSED" then
		-- Not read here: the game may have let go of the inbox by now.
		ns.atMailbox = false
	elseif event == "MAIL_SEND_SUCCESS" then
		ns.Sent()
	elseif event == "MAIL_FAILED" then
		ns.SendFailed()
	end
end

-- /journal days <n>, hours <n>, forget <name> (AltNag's settings); false
-- for anything else.
function ns.Command(msg)
	if not ns.db then
		return false
	end
	msg = Text(msg):gsub("^%s+", ""):gsub("%s+$", "")
	local days = msg:match("^days%s+(%d+)$")
	local hours = msg:match("^hours%s+(%d+)$")
	local forget = msg:match("^forget%s+(.+)$")
	if days then
		ns.db.warnDays = math.max(1, math.min(30, tonumber(days)))
		Tell(("mail is told about from %d days before it runs out."):format(ns.db.warnDays))
		Changed()
	elseif hours then
		ns.db.soonHours = math.max(0, math.min(240, tonumber(hours)))
		if ns.db.soonHours == 0 then
			Tell("cooldowns are told about only once they are ready.")
		else
			Tell(("cooldowns are told about from %d hours before they are ready."):format(ns.db.soonHours))
		end
		Changed()
	elseif forget then
		local key = ns.Forget(forget)
		Tell(key and ("forgot %s."):format(ns.NameOf(key)) or ("no character called %s."):format(forget))
	else
		return false
	end
	return true
end
