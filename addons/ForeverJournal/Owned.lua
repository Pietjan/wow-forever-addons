-- ForeverJournal, what your characters own: from Syndicator's record of
-- every character's bags, bank (and bank tabs), mail and what they wear,
-- and the warband bank. One reading for every part of the Journal, where
-- ForeverSearch, CraftProfit and SellAdvice each counted in their own way
-- (and did not agree: ForeverSearch left the warband bank out). No frames
-- here, so this file runs outside the game too.
--
-- - Counted as owned: bags, bank, bank tabs, mail, the warband bank.
--   Worn items are kept apart (worn), as are items up at the auction house
--   (not read at all): neither can be sold or used as a material as it is.
-- - Characters hidden in Syndicator are left out, as Syndicator's own
--   windows leave them out.
-- - Who: the character's first name ("Decayla Vesper-PvE" -> "Decayla"):
--   Forever's names are "First Surname", and first names are what the
--   columns have room for.
--
-- Everything is read once into an index and kept until Forget (Syndicator
-- says a bag or mailbox changed).

local _, ns = ...

local Owned = {}
ns.Owned = Owned

local function Api()
	return Syndicator and Syndicator.API
end

function Owned.Ready()
	local api = Api()
	return api ~= nil and type(api.GetAllCharacters) == "function" and type(api.GetByCharacterFullName) == "function"
end

-- "Decayla Vesper-PvE" -> "Decayla".
function Owned.FirstName(key)
	local name = tostring(key):gsub("%-.*$", "")
	return name:match("^(%S+)") or name
end

local index -- itemID -> { total, worn, who = { first = n }, where = { bags = n, ... }, wornBy = { first = n } }
local slots -- { { who, key, where, item } } for every item owned (not worn)

local function Read()
	index, slots = {}, {}
	local api = Api()
	if not Owned.Ready() then
		return
	end
	local function Add(who, key, where, item)
		if type(item) ~= "table" or type(item.itemID) ~= "number" then
			return
		end
		local n = type(item.itemCount) == "number" and item.itemCount or 1
		local entry = index[item.itemID]
		if not entry then
			entry = { total = 0, worn = 0, who = {}, where = {}, wornBy = {} }
			index[item.itemID] = entry
		end
		if where == "worn" then
			entry.worn = entry.worn + n
			entry.wornBy[who] = (entry.wornBy[who] or 0) + n
			return
		end
		entry.total = entry.total + n
		entry.who[who] = (entry.who[who] or 0) + n
		entry.where[where] = (entry.where[where] or 0) + n
		slots[#slots + 1] = { who = who, key = key, where = where, item = item }
	end
	local ok, names = pcall(api.GetAllCharacters)
	for _, key in ipairs(ok and type(names) == "table" and names or {}) do
		local c = api.GetByCharacterFullName(key)
		if type(c) == "table" and not (c.details and c.details.hidden) then
			local who = Owned.FirstName(key)
			for _, bag in ipairs(c.bags or {}) do
				for _, item in ipairs(bag) do Add(who, key, "bags", item) end
			end
			for _, bag in ipairs(c.bank or {}) do
				for _, item in ipairs(bag) do Add(who, key, "bank", item) end
			end
			for _, tab in ipairs(c.bankTabs or {}) do
				for _, item in ipairs(tab.slots or {}) do Add(who, key, "bank", item) end
			end
			for _, item in ipairs(c.mail or {}) do Add(who, key, "mail", item) end
			for _, item in ipairs(c.equipped or {}) do Add(who, key, "worn", item) end
		end
	end
	local warband = type(api.GetWarband) == "function" and api.GetWarband(1)
	for _, tab in ipairs(type(warband) == "table" and warband.bank or {}) do
		for _, item in ipairs(tab.slots or {}) do Add("Warband", nil, "warband", item) end
	end
end

local NONE = { total = 0, worn = 0, who = {}, where = {}, wornBy = {} }

-- How many of an item all your characters own: total, then { first name =
-- count }, { place = count } (bags, bank, mail, warband), how many are
-- worn and { first name = count } of who wears them. nil without
-- Syndicator.
function Owned.Count(itemID)
	if not Owned.Ready() then
		return nil
	end
	if not index then
		Read()
	end
	local entry = index[itemID] or NONE
	return entry.total, entry.who, entry.where, entry.worn, entry.wornBy
end

-- Every stack owned (not worn): { who, key, where, item } with item as
-- Syndicator keeps it (itemID, itemCount, itemLink, quality, isBound...).
-- Empty without Syndicator.
function Owned.Slots()
	if not index then
		Read()
	end
	return slots
end

-- Read again at the next question, after Syndicator says something changed.
function Owned.Forget()
	index, slots = nil, nil
end
