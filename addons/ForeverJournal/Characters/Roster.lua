-- ForeverJournal, Characters: one row per character on the account, from
-- what each record keeps of it.
--
--   Syndicator   class, gold, bags (free slots), and who is hidden
--   Track.lua    level (kept at login: no other record has it), profession
--                cooldowns, mail that runs out
--   Rest.lua     rested experience, worked out to now
--   Gold         professions with skill and cap (CraftProfit's record,
--                moved in), kept by first name only
--
-- Characters are matched by first name ("Decayla" of "Decayla Vesper-PvE"):
-- the recipe record has no more than that. A character Syndicator hides is
-- left out.

local _, root = ...
local ns = root.Chars or {}
root.Chars = ns

local DAY = 86400
-- Syndicator's bags: 1 the backpack, 2 to 5 the bags. 6 is the reagent bag
-- (it holds only reagents), 7 has 4 slots on every character, also one
-- with no bags: taken to be the keyring. Free slots are counted in 1 to 5.
local BAGS = 5

local function FirstName(key)
	return root.Owned.FirstName(key)
end

local function Syndicator()
	local api = _G.Syndicator and _G.Syndicator.API
	if api and api.GetAllCharacters and api.GetByCharacterFullName then
		return api
	end
end

-- Free slots in the backpack and bags, and how many there are.
local function Bags(data)
	local free, slots = 0, 0
	for i = 1, BAGS do
		for _, item in ipairs(type(data.bags) == "table" and data.bags[i] or {}) do
			slots = slots + 1
			if not item.itemID then
				free = free + 1
			end
		end
	end
	return free, slots
end

-- A character's professions from the recipe record, by first name:
-- { { name, skill, max }, ... }, highest skill first; gathering and
-- secondary skills too.
local function Professions(first)
	local gold = root.Gold and root.Gold.db
	local out = {}
	for key, book in pairs(gold and gold.characters or {}) do
		if FirstName(key) == first then
			for name, entry in pairs(book.professions or {}) do
				out[#out + 1] = { name = name, skill = entry.skill or 0, max = entry.max }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.skill ~= b.skill then
			return a.skill > b.skill
		end
		return a.name < b.name
	end)
	return out
end

-- Every character: { key, name, first, class, level, rest, money, free, slots,
-- professions, cooldowns = { { row, cd } }, ready, nextReady, mails,
-- soon, firstSoon, deletes }. now: the server's time.
function ns.Roster(now)
	now = now or ns.Now()
	local warn = now + ns.WarnDays() * DAY
	local rows, byFirst = {}, {}
	local function Row(key)
		local first = FirstName(key)
		local row = byFirst[first]
		if not row then
			row = { key = key, first = first, name = first, professions = Professions(first), cooldowns = {}, mails = {},
				ready = 0, soon = 0, deletes = false }
			byFirst[first] = row
			rows[#rows + 1] = row
		end
		return row
	end

	local api = Syndicator()
	local hidden = {}
	if api then
		local ok, keys = pcall(api.GetAllCharacters)
		for _, key in ipairs(ok and type(keys) == "table" and keys or {}) do
			local got, data = pcall(api.GetByCharacterFullName, key)
			if got and type(data) == "table" then
				local details = type(data.details) == "table" and data.details or {}
				if details.hidden then
					hidden[FirstName(key)] = true
				else
					local row = Row(key)
					row.key = key
					row.name = details.character or ns.NameOf(key)
					row.class = details.className
					row.money = type(data.money) == "number" and data.money or nil
					row.free, row.slots = Bags(data)
				end
			end
		end
	end

	-- The cooldown and mail record (with Syndicator's mail for mailboxes it
	-- has not read), and the level it keeps.
	for _, entry in ipairs(ns.db and ns.Characters() or {}) do
		local first = FirstName(entry.key)
		if not hidden[first] then
			local row = Row(entry.key)
			row.class = row.class or entry.class
			local char = ns.db.chars[entry.key]
			row.level = char and char.level or row.level
			row.rest = char and ns.RestOf and ns.RestOf(char, now) or row.rest
			for name, cd in pairs(entry.cooldowns) do
				if cd.used then
					row.cooldowns[#row.cooldowns + 1] = { row = name, cd = cd }
					if (cd.readyAt or 0) <= now then
						row.ready = row.ready + 1
					elseif not row.nextReady or cd.readyAt < row.nextReady then
						row.nextReady = cd.readyAt
					end
				end
			end
			table.sort(row.cooldowns, function(a, b)
				if (a.cd.readyAt or 0) ~= (b.cd.readyAt or 0) then
					return (a.cd.readyAt or 0) < (b.cd.readyAt or 0)
				end
				return a.row < b.row
			end)
			row.box = entry.box
			for _, mail in ipairs(entry.mails) do
				row.mails[#row.mails + 1] = mail
				if mail.expires > now and mail.expires <= warn then
					row.soon = row.soon + 1
					row.firstSoon = math.min(row.firstSoon or mail.expires, mail.expires)
					row.deletes = row.deletes or mail.deletes == true
				end
			end
			table.sort(row.mails, function(a, b) return a.expires < b.expires end)
		end
	end

	-- Characters only the recipe record knows.
	local gold = root.Gold and root.Gold.db
	for key in pairs(gold and gold.characters or {}) do
		if not hidden[FirstName(key)] then
			Row(key)
		end
	end

	-- By name, the level-1 characters (bank alts) after the others.
	table.sort(rows, function(a, b)
		local x, y = a.level == 1, b.level == 1
		if x ~= y then
			return y
		end
		return a.name < b.name
	end)
	return rows
end

-- The account: gold, cooldowns ready, mail running out within the warning
-- days (and how many characters it is on).
function ns.Totals(rows)
	local total = { money = 0, ready = 0, soon = 0, soonChars = 0 }
	for _, row in ipairs(rows) do
		total.money = total.money + (row.money or 0)
		total.ready = total.ready + row.ready
		total.soon = total.soon + row.soon
		if row.soon > 0 then
			total.soonChars = total.soonChars + 1
		end
	end
	return total
end
