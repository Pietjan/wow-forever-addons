-- BulkOutbox, the rules: which of your characters an item should go to, and
-- whether it is ticked. No frames here.
--
-- What is known of your characters:
--
--   Syndicator       every character, and what each one holds
--   BulkOutboxDB     level and professions, written down at each login
--   ForeverJournal   the same two, for characters that have not logged in
--                    since BulkOutbox was installed
--   names you typed  characters on another account, or someone else's: only
--                    the name is known, so nothing is suggested for them
--
-- A bank alt is a character below level 10. A bank alt is the home of a
-- kind of item (cloth, herbs, meat: the game's class and subclass) when
-- that kind is a main part of what it holds: a quarter of its stacks or
-- more. An alt that holds a little of everything is thereby nobody's
-- specialist for the odd piece of leather it was sent once. The game's
-- "other" kinds have no home: they put gems with spices and poultices.
--
-- An item goes to, first match:
--
--   1. who you chose for it on this character
--   2. who you gave its whole kind to (one choice for all your characters);
--      gear that is not bound, green or better, is one kind
--   3. green gear that is not bound: your best enchanter
--   4. the bank alt that holds most of it, if it is the home of its kind
--   5. your best crafter of that kind, if the kind has no home
--   6. the bank alt that holds most of it
--   7. the home of its kind
--
-- Ticked without being asked: materials and green gear, and pages and the
-- like that a bank alt already collects. Not ticked: the kinds a profession
-- of this character works with (cloth for a tailor; not every item some
-- recipe asks one of, or a blacksmith would keep linen), what a quest in the log asks for, and everything
-- else (potions, food, recipes, blue and better gear...), which you may be
-- carrying for yourself. Giving a kind to someone changes who gets it, not
-- this.
-- A tick or a character you change is remembered per character.

local _, ns = ...
local IsSecret = issecretvalue or function() return false end

local BANK_BELOW = 10 -- a character under this level is a bank alt
local HOME_SHARE = 0.25 -- of an alt's stacks, to be the home of a kind

local WEAPON, ARMOR, TRADE_GOODS, QUEST = 2, 4, 7, 12
local UNCOMMON = 2
-- Worn, but nothing a disenchanter can use.
local NOT_GEAR = { [""] = true, INVTYPE_NON_EQUIP = true, INVTYPE_NON_EQUIP_IGNORE = true, INVTYPE_BODY = true,
	INVTYPE_TABARD = true, INVTYPE_BAG = true, INVTYPE_QUIVER = true, INVTYPE_AMMO = true }

local ENCHANTING = 333
-- The professions that make things out of materials. Gathering is not here:
-- a miner's ore is there to be sent. Nor are cooking and first aid, which
-- every character can have.
local CRAFTS = {
	[171] = "Alchemy", [164] = "Blacksmithing", [ENCHANTING] = "Enchanting",
	[202] = "Engineering", [165] = "Leatherworking", [197] = "Tailoring",
}
-- The crafts a kind of trade goods is for, by subclass: parts, cloth,
-- leather, metal and stone, herbs, enchanting. The first is who it is sent
-- to when it has no home.
local CRAFTS_OF = { [1] = { 202 }, [5] = { 197 }, [6] = { 165 }, [7] = { 164, 202 }, [9] = { 171 }, [12] = { ENCHANTING } }

local function Table(v) return type(v) == "table" and v or {} end

local function NameOf(key)
	return (key:gsub("%-[^%-]*$", ""))
end
ns.NameOf = NameOf

local function Api()
	local api = Syndicator and Syndicator.API
	if api and api.GetAllCharacters and api.GetByCharacterFullName then
		return api
	end
end

-- This character's key, as Syndicator writes it ("Belle Dozer-PvE"); nil
-- until Syndicator knows it, a moment after login.
function ns.Me()
	local api = Api()
	local key = api and api.GetCurrentCharacter and api.GetCurrentCharacter()
	return type(key) == "string" and key or nil
end

function ns.Load()
	BulkOutboxDB = Table(BulkOutboxDB)
	BulkOutboxDB.chars = Table(BulkOutboxDB.chars)
	BulkOutboxDB.typed = Table(BulkOutboxDB.typed) -- { [key] = { faction } }
	ns.db = BulkOutboxDB
end

local function Char(key)
	local char = Table(ns.db.chars[key])
	ns.db.chars[key] = char
	char.tick, char.to = Table(char.tick), Table(char.to)
	char.kinds = Table(char.kinds) -- { [kind] = true }: what you gave it
	return char
end

-- Writes down this character's level and crafts. A skill it has not
-- learned answers nothing. When no skill answers at all, not even one
-- every character can have, they may not be loaded yet: the crafts written
-- down before stand.
function ns.RecordSelf()
	local me = ns.Me()
	if not me then
		return
	end
	local char = Char(me)
	local level = UnitLevel("player")
	if type(level) == "number" and not IsSecret(level) and level > 0 then
		char.level = level
	end
	local skills = C_SkillInfo
	if not (skills and skills.GetSkillLineInfoByID) then
		return
	end
	local crafts = {}
	for line in pairs(CRAFTS) do
		local found = skills.GetSkillLineInfoByID(line)
		if type(found) == "table" then
			crafts[line] = type(found.rank) == "number" and found.rank or 0
		end
	end
	if next(crafts) or (skills.GetNumSkillLines and skills.GetNumSkillLines() > 0) then
		char.crafts = crafts
	end
end

local function Level(key)
	local own = Table(ns.db.chars[key]).level
	if own then
		return own
	end
	local journal = Table(Table(ForeverJournalDB).characters)
	return Table(Table(journal.chars)[key]).level
end

-- { [skill line] = skill } of a character. ForeverJournal keeps them by
-- first name ("Belle-") and by the profession's name.
local function Crafts(key)
	local own = Table(ns.db.chars[key]).crafts
	if own then
		return own
	end
	local out = {}
	local first = NameOf(key):match("^%S+")
	for other, book in pairs(Table(Table(Table(ForeverJournalDB).gold).characters)) do
		if NameOf(other):match("^%S+") == first then
			for line, name in pairs(CRAFTS) do
				local entry = Table(Table(book).professions)[name]
				if entry then
					out[line] = Table(entry).skill or 0
				end
			end
		end
	end
	return out
end

local function Kind(class, subclass)
	return class * 1000 + subclass
end
-- Consumables and trade goods filed under "other", and all miscellaneous.
local function Mixed(kind)
	return kind == Kind(0, 8) or kind == Kind(TRADE_GOODS, 11) or kind >= Kind(15, 0)
end

-- The kind of an item that can be given to a character as a whole: "gear"
-- for all that is worn, green or better; nil for other gear.
local function KindOf(item)
	if item.class == WEAPON or item.class == ARMOR then
		return item.quality >= UNCOMMON and not NOT_GEAR[item.equip or ""] and "gear" or nil
	end
	return Kind(item.class, item.subclass)
end
ns.KindOf = KindOf

-- Reads what every character holds. ns.known:
--   me, crafts      this character
--   others          { { key, name, class, typed } } to send to, by name
--   exists          { [key] = true } of the same
--   holds           { [itemID] = { [bank alt] = count } }
--   homes           { [kind] = bank alt }
--   given           { [kind] = character you gave it to }, this one included
--   crafter         { [skill line] = character with the most skill }, this
--                   one included
function ns.Learn()
	local me = ns.Me()
	if not me then
		ns.known = nil
		return
	end
	local known = { me = me, crafts = Crafts(me), others = {}, exists = {}, holds = {}, homes = {}, given = {}, crafter = {} }
	ns.known = known
	local api = Api()
	local realm = me:match("%-([^%-]*)$")
	local mine = Table(api.GetByCharacterFullName(me))
	local faction = Table(mine.details).faction
	local keys = { me }
	for _, key in ipairs(api.GetAllCharacters()) do
		local data = Table(api.GetByCharacterFullName(key))
		local details = Table(data.details)
		local hidden = details.hidden or Table(details.show).inventory == false
		local reachable = key:match("%-([^%-]*)$") == realm
			and (not faction or not details.faction or details.faction == faction)
		if key ~= me and reachable and not hidden then
			keys[#keys + 1] = key
			known.exists[key] = true
			known.others[#known.others + 1] = { key = key, name = NameOf(key), class = details.className }
		end
	end
	known.realm, known.faction = realm, faction
	for key, typed in pairs(ns.db.typed) do
		local theirs = Table(typed).faction
		if key ~= me and not known.exists[key] and key:match("%-([^%-]*)$") == realm
			and (not faction or not theirs or theirs == faction) then
			known.exists[key] = true
			known.others[#known.others + 1] = { key = key, name = NameOf(key), typed = true }
		end
	end
	table.sort(keys)
	table.sort(known.others, function(a, b) return a.name < b.name end)
	for key, char in pairs(ns.db.chars) do
		if key == me or known.exists[key] then
			for kind in pairs(Table(Table(char).kinds)) do
				known.given[kind] = key
			end
		end
	end

	local most = {} -- [skill line] = skill of known.crafter
	for _, key in ipairs(keys) do
		for line, skill in pairs(Crafts(key)) do
			if not most[line] or skill > most[line] then
				most[line], known.crafter[line] = skill, key
			end
		end
	end

	local stacksOf = {} -- [kind] = stacks at its home
	for _, key in ipairs(keys) do
		if key ~= me and (Level(key) or BANK_BELOW) < BANK_BELOW then
			local data = Table(api.GetByCharacterFullName(key))
			local kinds, total = {}, 0
			local function Add(list)
				for _, item in pairs(Table(list)) do
					local id = type(item) == "table" and item.itemID
					if id and not item.isBound then
						local holders = known.holds[id] or {}
						known.holds[id] = holders
						holders[key] = (holders[key] or 0) + (item.itemCount or 1)
						local _, _, _, _, _, class, subclass = C_Item.GetItemInfoInstant(id)
						if class then
							local kind = Kind(class, subclass or 0)
							kinds[kind] = (kinds[kind] or 0) + 1
							total = total + 1
						end
					end
				end
			end
			for _, bag in pairs(Table(data.bags)) do Add(bag) end
			for _, bag in pairs(Table(data.bank)) do Add(bag) end
			for _, tab in pairs(Table(data.bankTabs)) do Add(Table(tab).slots) end
			Add(data.mail)
			for kind, stacks in pairs(kinds) do
				if not Mixed(kind) and stacks / total >= HOME_SHARE and stacks > (stacksOf[kind] or 0) then
					stacksOf[kind], known.homes[kind] = stacks, key
				end
			end
		end
	end
end

-- The names of the items quests in the log ask for, finished or not: a
-- finished one still has to be handed in.
function ns.QuestItems()
	local names = {}
	local log = C_QuestLog
	if not (log and log.GetNumQuestLogEntries and log.GetInfo and log.GetQuestObjectives) then
		return names
	end
	for i = 1, (log.GetNumQuestLogEntries()) do
		local quest = log.GetInfo(i)
		if quest and not quest.isHeader and quest.questID then
			for _, objective in ipairs(log.GetQuestObjectives(quest.questID) or {}) do
				local text = objective.text
				if objective.type == "item" and type(text) == "string" and not IsSecret(text) then
					-- "3/10 Raptor Flesh" or "Raptor Flesh: 3/10"
					text = text:gsub("^%d+%s*/%s*%d+%s+", ""):gsub("%s*:%s*%d+%s*/%s*%d+%s*$", "")
					names[text] = true
				end
			end
		end
	end
	return names
end

local function MostOf(holders)
	local best
	for key, count in pairs(holders or {}) do
		if not best or count > holders[best] or (count == holders[best] and key < best) then
			best = key
		end
	end
	return best
end

-- The craft of this character that works with the item's kind.
local function MyCraft(lines)
	for _, line in ipairs(lines or {}) do
		if ns.known.crafts[line] then
			return CRAFTS[line]
		end
	end
end

-- item: { id, name, class, subclass, quality, equip }. Gives the key to send
-- it to (nil: none), whether it is ticked, and why, in a few words.
function ns.Suggest(item, questItems)
	local known = ns.known
	local whole = KindOf(item)
	local given = whole and known.given[whole]
	local green = whole == "gear" and item.quality == UNCOMMON
	if given == known.me then
		return nil, false, "kept here"
	elseif given and whole == "gear" then
		return given, green, "gets all gear"
	elseif green then
		local enchanter = known.crafter[ENCHANTING]
		if enchanter == known.me then
			return nil, false, "yours to disenchant"
		elseif enchanter then
			return enchanter, true, "to disenchant"
		end
		return nil, false, ""
	end

	local kind = Kind(item.class, item.subclass)
	local holders = known.holds[item.id]
	local holder, home = MostOf(holders), known.homes[kind]
	local lines = item.class == TRADE_GOODS and CRAFTS_OF[item.subclass] or nil
	local crafter = lines and known.crafter[lines[1]]
	local to, why
	if given then
		to, why = given, "gets this kind"
	elseif holder and known.homes[kind] == holder then
		to, why = holder, ("holds %d"):format(holders[holder])
	elseif crafter and crafter ~= known.me and not home then
		to, why = crafter, "for " .. CRAFTS[lines[1]]
	elseif holder then
		to, why = holder, ("holds %d"):format(holders[holder])
	elseif home then
		to, why = home, "keeps this kind"
	end

	local craft = MyCraft(lines)
	if craft then
		return to, false, "your " .. craft
	elseif questItems and questItems[item.name] then
		return to, false, "for a quest"
	end
	local ticked = to ~= nil and (item.class == TRADE_GOODS or (item.class == QUEST and (holder or given) ~= nil))
	return to, ticked, why or ""
end

-- The same after what you changed on this character.
function ns.Decide(item, questItems)
	local to, ticked, why = ns.Suggest(item, questItems)
	local char = Char(ns.known.me)
	local chosen = char.to[item.id]
	if chosen and ns.known.exists[chosen] then
		if chosen ~= to then
			why = "your choice"
		end
		to = chosen
	end
	if char.tick[item.id] ~= nil then
		ticked = char.tick[item.id]
	end
	return to, ticked and to ~= nil, why
end

function ns.SetTick(itemID, on)
	Char(ns.known.me).tick[itemID] = on
end

-- Choosing who gets an item is asking for it to be sent.
function ns.SetTo(itemID, key)
	local char = Char(ns.known.me)
	char.to[itemID], char.tick[itemID] = key, true
end

function ns.Forget(itemID)
	local char = Char(ns.known.me)
	char.to[itemID], char.tick[itemID] = nil, nil
end

function ns.IsChanged(itemID)
	local char = Char(ns.known.me)
	return char.to[itemID] ~= nil or char.tick[itemID] ~= nil
end

-- Gives a whole kind to one character, for all of yours; nil takes it back.
function ns.GiveKind(kind, key)
	for other in pairs(ns.db.chars) do
		if other == ns.known.me or ns.known.exists[other] then
			Char(other).kinds[kind] = nil
		end
	end
	if key then
		Char(key).kinds[kind] = true
	end
	ns.Learn()
end

-- Adds a character Syndicator does not know, by name. Gives its key; or nil
-- and what is wrong with the name. One that is listed already is not added
-- again.
function ns.AddTyped(text)
	local known = ns.known
	local name = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
	if name:find("-", 1, true) then
		return nil, "Only characters on this realm can get your mail: type the name without a realm."
	elseif #name < 2 or name:find("[^%a%s'\128-\255]") then
		return nil, "That is not a character's name."
	end
	name = name:gsub("%f[^%s%z]%l", string.upper)
	if name:lower() == NameOf(known.me):lower() then
		return nil, "That is this character."
	end
	for _, other in ipairs(known.others) do
		if other.name:lower() == name:lower() then
			return other.key
		end
	end
	local key = name .. "-" .. known.realm
	ns.db.typed[key] = { faction = known.faction }
	ns.Learn()
	return key
end

-- Takes a typed character off the list, with all that was chosen for it.
function ns.RemoveTyped(key)
	ns.db.typed[key] = nil
	ns.Learn()
	if ns.known.exists[key] then
		return -- Syndicator knows it by now: it stays, as one of yours
	end
	for other in pairs(ns.db.chars) do
		local char = Char(other)
		for itemID, to in pairs(char.to) do
			if to == key then
				char.to[itemID], char.tick[itemID] = nil, nil
			end
		end
	end
	Char(key).kinds = {}
	ns.Learn()
end
