-- SoulShardMax: keeps Soul Shards at a cap. /ssm deletes the shards over it,
-- quietly. Deleting an item is a restricted call that needs a key press or
-- click, so it cannot happen on its own when a shard drops: typing /ssm (or
-- a macro or key bound to it) is that key press.
--
-- Shards outside a soul bag go first, so the soul bag keeps its own. A stack
-- larger than what is left to delete is left alone.

local ADDON_NAME = ...

local SOUL_SHARD = 6265
local SOUL_BAG_FAMILY = 0x4 -- the bag family bit of soul bags
local NUM_BAGS = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4

local DEFAULTS = {
	max = 10, -- 0 means no cap
}

local db

local function Print(msg, ...)
	if select("#", ...) > 0 then
		msg = msg:format(...)
	end
	DEFAULT_CHAT_FRAME:AddMessage("|cff9482c9SoulShardMax|r " .. msg)
end

local function IsSoulBag(bag)
	if bag == 0 then
		return false
	end
	local _, family = C_Container.GetContainerNumFreeSlots(bag)
	return type(family) == "number" and bit.band(family, SOUL_BAG_FAMILY) ~= 0
end

-- Every slot that holds shards, those outside soul bags first, each group
-- from the last bag and slot back.
local function ShardSlots()
	local loose, soul, total = {}, {}, 0
	for bag = NUM_BAGS, 0, -1 do
		local list = IsSoulBag(bag) and soul or loose
		for slot = C_Container.GetContainerNumSlots(bag) or 0, 1, -1 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID == SOUL_SHARD then
				local count = info.stackCount or 1
				total = total + count
				list[#list + 1] = { bag = bag, slot = slot, count = count, locked = info.isLocked }
			end
		end
	end
	for _, s in ipairs(soul) do
		loose[#loose + 1] = s
	end
	return loose, total
end

local function CountShards()
	local _, total = ShardSlots()
	return total
end

local function DeleteExtras()
	if db.max == 0 then
		Print("No cap set: /ssm <number> sets one.")
		return
	end
	if GetCursorInfo() then
		Print("Your cursor holds something: put it down first.")
		return
	end
	local slots, total = ShardSlots()
	local extra = total - db.max
	if extra <= 0 then
		return
	end
	local deleted = 0
	for _, s in ipairs(slots) do
		if extra - deleted <= 0 then
			break
		end
		if not s.locked and s.count <= extra - deleted then
			C_Container.PickupContainerItem(s.bag, s.slot)
			local kind, itemID = GetCursorInfo()
			if kind ~= "item" or itemID ~= SOUL_SHARD then
				ClearCursor()
				break
			end
			DeleteCursorItem()
			deleted = deleted + s.count
		end
	end
	if deleted < extra then
		Print("Deleted %d of %d extra shards; type /ssm again for the rest.", deleted, extra)
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, _, name)
	if name ~= ADDON_NAME then
		return
	end
	SoulShardMaxDB = SoulShardMaxDB or {}
	db = SoulShardMaxDB
	for k, v in pairs(DEFAULTS) do
		if db[k] == nil then
			db[k] = v
		end
	end
	self:UnregisterEvent("ADDON_LOADED")
end)

SLASH_SOULSHARDMAX1 = "/ssm"
SlashCmdList.SOULSHARDMAX = function(msg)
	msg = (msg or ""):match("^%s*(.-)%s*$")
	local n = tonumber(msg)
	if msg == "" then
		DeleteExtras()
	elseif n and n >= 0 and n == math.floor(n) then
		db.max = n
		if n == 0 then
			Print("No cap: shards are kept.")
		else
			Print("Cap set to %d shards (you have %d).", n, CountShards())
		end
	else
		Print("/ssm deletes shards over the cap (now %s); /ssm <number> sets the cap, 0 for none.",
			db.max == 0 and "none" or tostring(db.max))
	end
end
