-- Offline checks for SoulShardMax on a stand-in game: bags with shards, the
-- cap set by /ssm <n> and what /ssm deletes, without chat lines.
-- One /ssm deleting several shards was seen in game on 2026-12-01.
--   lua5.1 scripts/soulshardmax-test.lua
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local SHARD = 6265

-- A fresh game: bags[bag] = { family = n, slots = { [slot] = item or false } }.
local function game(bags, saved)
	local g = { chat = {}, deleted = {} }
	local cursor
	local env = setmetatable({}, { __index = _G })
	env.NUM_BAG_SLOTS = 4
	env.bit = { band = function(a, b) return (a % (2 * b) >= b) and b or 0 end }
	env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) g.chat[#g.chat + 1] = m end }
	env.C_Container = {
		GetContainerNumFreeSlots = function(bag) return 0, bags[bag] and bags[bag].family or 0 end,
		GetContainerNumSlots = function(bag) return bags[bag] and #bags[bag].slots or 0 end,
		GetContainerItemInfo = function(bag, slot)
			local it = bags[bag] and bags[bag].slots[slot]
			return it or nil
		end,
		PickupContainerItem = function(bag, slot)
			cursor = { bag = bag, slot = slot, item = bags[bag].slots[slot] }
		end,
	}
	env.GetCursorInfo = function()
		if cursor and cursor.item then return "item", cursor.item.itemID end
	end
	env.ClearCursor = function() cursor = nil end
	env.DeleteCursorItem = function()
		bags[cursor.bag].slots[cursor.slot] = false
		g.deleted[#g.deleted + 1] = cursor.bag .. ":" .. cursor.slot
		cursor = nil
	end
	local handler
	env.CreateFrame = function()
		return {
			RegisterEvent = function() end,
			UnregisterEvent = function() end,
			SetScript = function(self, _, fn) handler = function(...) fn(self, ...) end end,
		}
	end
	env.SlashCmdList = {}
	env.SoulShardMaxDB = saved
	local chunk = assert(loadfile("addons/SoulShardMax/SoulShardMax.lua"))
	setfenv(chunk, env)
	chunk("SoulShardMax", {})
	handler("ADDON_LOADED", "SoulShardMax")
	g.env = env
	g.fire = function(...) handler(...) end
	g.slash = function(msg) env.SlashCmdList.SOULSHARDMAX(msg) end
	g.last = function() return g.chat[#g.chat] or "" end
	return g
end

local function shard(n) return { itemID = SHARD, stackCount = n or 1 } end
local function shards(n)
	local s = {}
	for i = 1, n do s[i] = shard() end
	return s
end

local function run(name, fn)
	local ok, err = pcall(fn)
	check(name, ok, err)
end

local function deletesDownTo(cap, have, wantDeleted)
	return function()
		local g = game({ [0] = { family = 0, slots = shards(have) } })
		g.slash(tostring(cap))
		g.slash("")
		check("deleted count", #g.deleted == wantDeleted, #g.deleted)
		check("saved cap", g.env.SoulShardMaxDB.max == cap, g.env.SoulShardMaxDB.max)
	end
end
run("12 shards, cap 10", deletesDownTo(10, 12, 2))
run("5 shards, cap 10", deletesDownTo(10, 5, 0))
run("cap 0 keeps all", deletesDownTo(0, 12, 0))

run("default cap is 10", function()
	local g = game({ [0] = { family = 0, slots = shards(11) } })
	check("default", g.env.SoulShardMaxDB.max == 10)
end)

run("loose shards go before the soul bag's", function()
	local g = game({
		[0] = { family = 0, slots = shards(2) },
		[1] = { family = 4, slots = shards(10) },
	})
	g.slash("")
	check("two deleted", #g.deleted == 2, #g.deleted)
	check("from the backpack", g.deleted[1]:sub(1, 2) == "0:" and g.deleted[2]:sub(1, 2) == "0:", table.concat(g.deleted, " "))
end)

run("locked and other items are left", function()
	local g = game({ [0] = { family = 0, slots = {
		{ itemID = SHARD, stackCount = 1, isLocked = true }, { itemID = 4306, stackCount = 1 }, false,
		shard(), shard(), shard(), shard(), shard(), shard(), shard(), shard(), shard(), shard(),
	} } })
	g.slash("")
	check("one deleted, not the locked one", #g.deleted == 1 and g.deleted[1] ~= "0:1", table.concat(g.deleted, " "))
end)

run("deleting is silent", function()
	local bags = { [0] = { family = 0, slots = shards(12) } }
	local g = game(bags)
	g.slash("")
	check("deleting says nothing", #g.chat == 0, g.last())
	g.slash("")
	check("nothing to delete says nothing", #g.chat == 0, g.last())
end)

run("bad argument prints help", function()
	local g = game({})
	g.slash("abc")
	check("help", g.last():find("/ssm <number>"), g.last())
	check("cap unchanged", g.env.SoulShardMaxDB.max == 10)
end)

io.write(("soulshardmax: %d checks, %d failed\n"):format(checks, failures))
if failures > 0 then os.exit(1) end
