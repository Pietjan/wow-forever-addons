-- Offline checks for ForeverPlates' bar colours (ThreatColor.lua): a
-- stand-in game whose CompactUnitFrame_UpdateHealthColor paints Blizzard's
-- threat colour on every enemy, players too, as the forever branch does
-- (ShouldUseThreatHealthBarColor comes before the class colour), the
-- addon's files loaded as the game does, and the colour left on the bar.
-- Covers enemy players in class colour (in a fight, out of one, secret
-- class), enemy NPCs still in threat colours, and what stays Blizzard's;
-- in a dungeon or raid, bosses purple, rares (lieutenants) pink and mana
-- users (casters) blue.
-- How the colours look in game is not checked.
--   lua5.1 scripts/foreverplates-threat-test.lua
local dir = "addons/ForeverPlates/"
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

-- The game -------------------------------------------------------------------

local SECRET = setmetatable({}, { __tostring = function() return "secret" end })
function issecretvalue(v) return v == SECRET end

DEFAULT_CHAT_FRAME = { AddMessage = function() end }
SlashCmdList = {}
C_Timer = { After = function(_, fn) fn() end, NewTicker = function() return { Cancel = function() end } end }
PlayerUtil = { IsPlayerEffectivelyTank = function() return false end }

function CreateColor(r, g, b, a)
	return { r = r, g = g, b = b, a = a, GetRGB = function(self) return self.r, self.g, self.b end }
end
local CLASS = { WARRIOR = CreateColor(0.78, 0.61, 0.43), MAGE = CreateColor(0.25, 0.78, 0.92) }
local SECRET_COLOR = CreateColor(0.5, 0.25, 0.125) -- what the game hands back for a secret class
C_ClassColor = {
	GetClassColor = function(class)
		if class == SECRET then return SECRET_COLOR end
		return CLASS[class]
	end,
}

-- Units by token: what the API answers for each.
local units = {}
local function u(unit) return units[unit] or {} end
function UnitExists(unit) return units[unit] ~= nil end
function UnitCanAttack(_, unit) return u(unit).enemy == true end
function UnitIsPlayer(unit) return u(unit).player end
function UnitClass(unit) return nil, u(unit).class end
function UnitIsDead() return false end
function UnitIsTapDenied() return false end
function UnitAffectingCombat(unit) return u(unit).combat == true end
function UnitThreatSituation(who, unit) return who == "player" and u(unit).threat or nil end
function UnitThreatLeadSituation(who, unit) return who == "player" and u(unit).threat or nil end
function UnitDetailedThreatSituation() return false end
function UnitIsUnit() return false end
function UnitSelectionColor() return 1, 0, 0 end
function IsInRaid() return false end
function GetNumSubgroupMembers() return 0 end
function GetNumGroupMembers() return 0 end
function UnitGroupRolesAssigned() return "NONE" end
local instance = "none"
function IsInInstance() return instance ~= "none", instance end
function UnitPowerType(unit) return u(unit).power or 1 end
function UnitPowerMax(unit) local m = u(unit).pool; if m == nil then return 100 end return m end
function UnitName() return SECRET end -- as in Ragefire Chasm: nothing may read it
function UnitClassification(unit) return u(unit).rank or "elite" end
function UnitLevel(unit) return u(unit).level or 15 end
function UnitIsBossMob(unit) return u(unit).bossMob or false end

local frames = {}
local function NewFrame()
	local f = { events = {}, scripts = {} }
	setmetatable(f, { __index = function() return function() end end })
	f.RegisterEvent = function(self, e) self.events[e] = true end
	f.RegisterUnitEvent = function(self, e) self.events[e] = true end
	f.UnregisterEvent = function(self, e) self.events[e] = nil end
	f.SetScript = function(self, what, fn) self.scripts[what] = fn end
	frames[#frames + 1] = f
	return f
end
function CreateFrame() return NewFrame() end
function hooksecurefunc(name, fn)
	local original = _G[name]
	_G[name] = function(...)
		local r = original(...)
		fn(...)
		return r
	end
end

local function fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then
			f.scripts.OnEvent(f, event, ...)
		end
	end
end

-- Blizzard's colours: red for threat 3, orange 2, yellow 1, otherwise its own.
local BLIZZARD_THREAT = { [1] = { 1, 1, 0.47 }, [2] = { 1, 0.6, 0 }, [3] = { 1, 0, 0 } }
local function Blizzard(frame)
	local threat = u(frame.unit).threat
	local c = (not issecretvalue(threat) and BLIZZARD_THREAT[threat]) or { 0.2, 0.2, 1 }
	frame.healthBar:SetStatusBarColor(c[1], c[2], c[3])
end

local plates = {}
C_NamePlate = {
	GetNamePlateForUnit = function(unit) return plates[unit] end,
	GetNamePlates = function()
		local list = {}
		for _, p in pairs(plates) do list[#list + 1] = p end
		return list
	end,
}

local function NewPlate(unit)
	local bar = {}
	bar.SetStatusBarColor = function(self, r, g, b) self.color = { r, g, b } end
	local plate = { UnitFrame = { unit = unit, healthBar = bar, optionTable = {} } }
	plates[unit] = plate
	return plate
end

-- The addon ------------------------------------------------------------------

local function load(threatOn, where)
	frames, plates, units = {}, {}, {}
	instance = where or "none"
	CompactUnitFrame_UpdateHealthColor = Blizzard
	ForeverPlatesDB = threatOn == false and { threat = { enabled = false } } or nil
	local ns = { RegisterSettings = function() end }
	for _, file in ipairs({ "Core.lua", "ThreatColor.lua" }) do
		assert(loadfile(dir .. file))("ForeverPlates", ns)
	end
	fire("ADDON_LOADED", "ForeverPlates")
	fire("PLAYER_LOGIN")
end

-- Blizzard updates the bar (and the addon's hook runs after it).
local function update(unit, fields)
	units[unit] = fields
	local plate = plates[unit] or NewPlate(unit)
	CompactUnitFrame_UpdateHealthColor(plate.UnitFrame)
	return plate.UnitFrame.healthBar.color
end

local function near(a, b) return math.abs(a - b) < 0.001 end
local function colourIs(t, got, want)
	local ok = got and near(got[1], want[1]) and near(got[2], want[2]) and near(got[3], want[3])
	check(t, ok, got and ("%.2f %.2f %.2f"):format(got[1], got[2], got[3]) or "no colour")
end
local function rgb(c) return { c.r, c.g, c.b } end

-- Cases ----------------------------------------------------------------------

local function enemyPlayer(fields, want)
	return function(t)
		load()
		colourIs(t, update("nameplate1", fields), want)
	end
end

local function threatColours(fields, want)
	return function(t)
		load()
		colourIs(t, update("nameplate1", fields), want)
	end
end

local function featureOff(fields, want)
	return function(t)
		load(false)
		colourIs(t, update("nameplate1", fields), want)
	end
end

local function playerThenNpc(t)
	load()
	update("nameplate1", { enemy = true, player = true, class = "MAGE", combat = true, threat = 3 })
	colourIs(t .. ", player first", plates.nameplate1.UnitFrame.healthBar.color, rgb(CLASS.MAGE))
	-- the plate is reused for an NPC that has you on its list
	colourIs(t .. ", NPC next", update("nameplate1", { enemy = true, player = false, combat = true, threat = 3 }), { 1, 0.1, 0.1 })
end

local PURPLE, PINK, BLUE = { 0.64, 0.21, 0.93 }, { 1, 0.24, 0.71 }, { 10 / 255, 212 / 255, 1 }
local RED = { 1, 0.1, 0.1 }

local function inDungeon(fields, want, where, killOrderFirst)
	return function(t)
		load(nil, where or "party")
		ForeverPlatesDB.threat.killOrderFirst = killOrderFirst or false
		fields.enemy = fields.enemy ~= false
		colourIs(t, update("nameplate1", fields), want)
	end
end

local function dungeonRolesOff(t)
	load(nil, "party")
	ForeverPlatesDB.threat.dungeonRoles = false
	colourIs(t, update("nameplate1", { enemy = true, combat = true, threat = 3, power = 0, rank = "rare" }), RED)
end

local function run(name, case)
	case(name)
end

run("enemy player in a fight with threat on you: class colour",
	enemyPlayer({ enemy = true, player = true, class = "WARRIOR", combat = true, threat = 3 }, rgb(CLASS.WARRIOR)))
run("enemy player out of a fight: class colour",
	enemyPlayer({ enemy = true, player = true, class = "MAGE", combat = false }, rgb(CLASS.MAGE)))
run("enemy player with a secret class: the game's colour",
	enemyPlayer({ enemy = true, player = true, class = SECRET, combat = true, threat = 2 }, rgb(SECRET_COLOR)))
run("enemy player with no class colour: Blizzard's",
	enemyPlayer({ enemy = true, player = true, class = "NONE", combat = true, threat = 2 }, { 1, 0.6, 0 }))
run("enemy NPC with threat on you: threat red",
	threatColours({ enemy = true, player = false, combat = true, threat = 3 }, { 1, 0.1, 0.1 }))
run("enemy NPC, no threat: green",
	threatColours({ enemy = true, player = false, combat = true, threat = 0 }, { 0.2, 0.8, 0.2 }))
run("secret UnitIsPlayer: threat rules, no error",
	threatColours({ enemy = true, player = SECRET, combat = false }, { 0.2, 0.2, 1 }))
run("friendly player: Blizzard's",
	threatColours({ enemy = false, player = true, class = "MAGE", combat = true }, { 0.2, 0.2, 1 }))
run("threat colours off: enemy player keeps Blizzard's",
	featureOff({ enemy = true, player = true, class = "MAGE", combat = true, threat = 3 }, { 1, 0, 0 }))
run("plate reused from player to NPC", playerThenNpc)

run("dungeon: in your fight the threat colour takes over a caster (default)",
	inDungeon({ combat = true, threat = 3, power = 0 }, RED))
run("dungeon: in your fight the threat colour takes over a boss (default)",
	inDungeon({ combat = true, threat = 0, power = 0, bossMob = true }, { 0.2, 0.8, 0.2 }))
run("dungeon: kill order over threat: caster stays blue in your fight",
	inDungeon({ combat = true, threat = 3, power = 0 }, BLUE, nil, true))
run("dungeon: kill order over threat: no kill-order colour, threat red",
	inDungeon({ combat = true, threat = 3, power = 1 }, RED, nil, true))
run("dungeon: caster fighting someone else (not your fight), blue",
	inDungeon({ combat = true, power = 0 }, BLUE))
run("dungeon: caster out of a fight, blue",
	inDungeon({ combat = false, power = 0 }, BLUE))
run("dungeon: secret max mana (as in Ragefire Chasm): caster, blue",
	inDungeon({ combat = true, power = 0, pool = SECRET }, BLUE))
run("dungeon: mana type with an empty pool keeps threat colours",
	inDungeon({ combat = true, threat = 3, power = 0, pool = 0 }, RED))
run("dungeon: no mana keeps threat colours",
	inDungeon({ combat = true, threat = 3, power = 1 }, RED))
run("dungeon: secret power type keeps threat colours",
	inDungeon({ combat = true, threat = 3, power = SECRET }, RED))
run("dungeon: plain elite trash keeps threat colours",
	inDungeon({ combat = true, threat = 3, power = 1, rank = "elite", level = 15 }, RED))
run("dungeon: rare is a lieutenant, pink",
	inDungeon({ combat = false, power = 1, rank = "rare" }, PINK))
run("dungeon: rare elite with mana is a lieutenant before a caster",
	inDungeon({ combat = true, power = 0, rank = "rareelite" }, PINK))
run("dungeon: boss mob (elite like the trash), purple",
	inDungeon({ combat = false, power = 0, rank = "elite", level = 16, bossMob = true }, PURPLE))
run("dungeon: worldboss, purple",
	inDungeon({ combat = true, power = 1, rank = "worldboss" }, PURPLE))
run("dungeon: skull level, purple",
	inDungeon({ combat = true, power = 1, level = -1 }, PURPLE))
run("dungeon: secret boss flag and classification fall through to caster",
	inDungeon({ combat = true, power = 0, rank = SECRET, bossMob = SECRET, level = SECRET }, BLUE))
run("dungeon: enemy player still class colour",
	inDungeon({ player = true, class = "MAGE", combat = true, power = 0, rank = "rare" }, rgb(CLASS.MAGE)))
run("dungeon: friendly NPC untouched",
	inDungeon({ enemy = false, power = 0, rank = "rare" }, { 0.2, 0.2, 1 }))
run("open world: caster keeps threat colours",
	inDungeon({ combat = true, threat = 3, power = 0 }, RED, "none"))
run("raid: boss, purple",
	inDungeon({ combat = false, power = 0, bossMob = true }, PURPLE, "raid"))
run("raid: caster, blue",
	inDungeon({ combat = false, power = 0 }, BLUE, "raid"))
run("battleground: caster keeps threat colours",
	inDungeon({ combat = true, threat = 3, power = 0 }, RED, "pvp"))
run("dungeon colours off: threat colours", dungeonRolesOff)

io.write(("foreverplates-threat: %d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
