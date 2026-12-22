-- Offline check of BuffNag's paladin Blessing entry following the Blessings
-- addon (BlessingsAPI.BlessingFor), with its own picking as the fallback.
-- Loads the real BuffNag.lua into a stand-in game: every global it does
-- not get here is a do-nothing stub. Run: lua5.1 scripts/buffnag-blessings-test.lua

local checks, failed = 0, 0
local function eq(what, got, want)
	checks = checks + 1
	if got ~= want then
		failed = failed + 1
		print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want)))
	end
end

-- A stub that answers anything: indexing and calling give it back.
local Stub
Stub = setmetatable({}, { __index = function() return Stub end, __call = function() return Stub end })

local SECRET = {} -- issecretvalue says yes to it

local function Game()
	local g = { units = {}, auras = {}, range = {}, inGroup = true, now = 1000 }
	local env = setmetatable({}, { __index = function(_, k)
		local v = _G[k]
		if v ~= nil then return v end
		return Stub
	end })
	env._G = env
	env.GetTime = function() return g.now end
	env.issecretvalue = function(v) return v == SECRET end
	env.IsInRaid = function() return false end
	env.IsInGroup = function() return g.inGroup end
	env.InCombatLockdown = function() return false end
	env.UnitExists = function(u) return g.units[u] ~= nil end
	env.UnitIsPlayer = function(u) return g.units[u] ~= nil end
	env.UnitIsConnected = function() return true end
	env.UnitIsDeadOrGhost = function() return false end
	env.UnitName = function(u) return g.units[u] and g.units[u].name end
	env.UnitClass = function(u) return g.units[u] and g.units[u].class, g.units[u] and g.units[u].class end
	env.CreateFrame = function() return Stub end
	env.hooksecurefunc = function() end
	env.C_Spell = {
		IsSpellInRange = function(_, u) return g.range[u] ~= false end,
		GetSpellTexture = function(s) return "icon:" .. tostring(s) end,
		GetSpellName = function(id) return "spell" .. id end,
	}
	env.C_UnitAuras = { GetAuraDataByIndex = function(u, i)
		local list = g.auras[u] or {}
		local name = list[i]
		return name and { name = name, expirationTime = g.now + 1800, duration = 3600 } or nil
	end }
	local f = assert(io.open("addons/BuffNag/BuffNag.lua"))
	local src = f:read("*a")
	f:close()
	src = src .. [[

BuffNagTest = {
	Missing = Missing,
	SoulstoneTarget = SoulstoneTarget,
	Setup = function(d, c, k)
		db, cdb = d, c
		for name in pairs(k) do knownSpells[name] = true end
	end,
}
]]
	local chunk = assert(loadstring(src, "BuffNag.lua"))
	setfenv(chunk, env)
	chunk("BuffNag", {})
	g.env = env
	g.api = env.BuffNagTest
	g.api.Setup({ party = true }, { prefer = {} },
		{ ["Blessing of Kings"] = true, ["Blessing of Might"] = true, ["Blessing of Wisdom"] = true })
	return g
end

local ALL = {
	["Blessing of Kings"] = true, ["Blessing of Might"] = true, ["Blessing of Wisdom"] = true,
	["Greater Blessing of Kings"] = true, ["Greater Blessing of Might"] = true, ["Greater Blessing of Wisdom"] = true,
}
local function Entry()
	return { key = "spell:Blessing", name = "Blessing", kind = "aura", blessings = true, party = true,
		auraNames = ALL, castNames = { "Blessing of Kings", "Blessing of Might", "Blessing of Wisdom" }, unlessNames = {} }
end

local function Party(g)
	g.units.player = { name = "Ana", class = "PALADIN" }
	g.units.party1 = { name = "Bo", class = "WARRIOR" }
	g.units.party2 = { name = "Pi", class = "PRIEST" }
end

local function run(name, fn)
	local ok, err = pcall(fn)
	if not ok then
		failed = failed + 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end

run("without Blessings: its own pick, any blessing satisfies", function()
	local g = Game()
	Party(g)
	g.auras.player = { "Blessing of Might" }
	g.auras.party1 = { "Blessing of Wisdom" }
	local e = Entry()
	local missing = g.api.Missing(e, { party = true })
	eq("only the priest", table.concat(missing, ","), "party2")
	eq("cast its pick", e.fix.value, "Blessing of Kings")
	eq("not by Blessings", e.byBlessings, nil)
end)

run("with Blessings: the assigned blessing per unit", function()
	local g = Game()
	Party(g)
	g.env.BlessingsAPI = { BlessingFor = function(u)
		local c = g.units[u].class
		if c == "WARRIOR" then return "Blessing of Might", "Greater Blessing of Might" end
		if c == "PRIEST" then return "Blessing of Wisdom", "Greater Blessing of Wisdom" end
		return false -- the paladin: none from me
	end }
	g.auras.party1 = { "Blessing of Kings" } -- someone else's Kings: not mine to skip
	g.auras.party2 = { "Greater Blessing of Wisdom" }
	local e = Entry()
	local missing = g.api.Missing(e, { party = true })
	eq("the warrior only", table.concat(missing, ","), "party1")
	eq("cast Might on him", e.fix.value, "Blessing of Might")
	eq("by Blessings", e.byBlessings, true)
	g.auras.party1 = { "Blessing of Kings", "Blessing of Might" }
	eq("nothing missing", #g.api.Missing(e, { party = true }), 0)
end)

run("with Blessings answering nil for a unit: own handling for it", function()
	local g = Game()
	Party(g)
	g.env.BlessingsAPI = { BlessingFor = function(u)
		if g.units[u].class == "WARRIOR" then return "Blessing of Might", "Greater Blessing of Might" end
		return nil
	end }
	g.auras.party1 = { "Blessing of Might" }
	g.auras.party2 = { "Blessing of Kings" }
	local e = Entry()
	local missing = g.api.Missing(e, { party = true })
	eq("only me", table.concat(missing, ","), "player")
	eq("its own pick for me", e.fix.value, "Blessing of Kings")
end)

run("with Blessings: out of range for the assigned spell is skipped", function()
	local g = Game()
	Party(g)
	g.env.BlessingsAPI = { BlessingFor = function(u)
		if u == "player" then return false end
		return "Blessing of Might", "Greater Blessing of Might"
	end }
	g.range.party1 = false
	local missing = g.api.Missing(Entry(), { party = true })
	eq("the priest only", table.concat(missing, ","), "party2")
end)

run("a Blessings error falls back", function()
	local g = Game()
	Party(g)
	g.env.BlessingsAPI = { BlessingFor = function() error("boom") end }
	local e = Entry()
	eq("all three missing", #g.api.Missing(e, { party = true }), 3)
	eq("own pick", e.fix.value, "Blessing of Kings")
end)

run("soulstone: a hidden \"is this you\" is not a yes", function()
	local g = Game()
	g.env.UnitDistanceSquared = function() return 100, true end
	g.env.UnitGroupRolesAssigned = function() return "NONE" end
	g.units.player = { name = "Ana", class = "WARLOCK" }
	g.units.party1 = { name = "Bo", class = "WARRIOR" }
	g.env.UnitIsUnit = function() return SECRET end
	eq("nobody heals: on you", g.api.SoulstoneTarget({ "party1", "player" }), "player")
	g.units.party2 = { name = "Pi", class = "PRIEST" }
	eq("the priest still gets it", g.api.SoulstoneTarget({ "party1", "party2", "player" }), "party2")
	g.units.party2 = nil
	g.env.UnitIsUnit = function(a, b) return a == b end
	eq("readable: on you", g.api.SoulstoneTarget({ "party1", "player" }), "player")
end)

print(("%d checks, %d failed"):format(checks, failed))
os.exit(failed == 0 and 0 or 1)
