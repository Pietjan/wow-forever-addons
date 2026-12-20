-- Offline checks for how the Journal's arrow (addons/ForeverJournal/Gear/Arrow.lua)
-- weighs one-handed weapons for a character who can dual wield: the hand it
-- does most in, the off hand's dps at half, what leaves your hands. Built on
-- the user's screenshot of 2026-12-20: a warrior (Arms/Fury) holding Outlaw
-- Sabre and Arctic Buckler was told Bronze Shortsword is "+48.2", weighed in
-- place of the buckler at full dps and listed under the main hand.
--   lua5.1 scripts/foreverjournal-hands-test.lua
local failures, checks = 0, 0
local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end
local function near(a, b)
	return type(a) == "number" and math.abs(a - b) < 0.05
end

-- The items, with the stats the game gave in the screenshot.
local ITEMS = {
	[1] = { "Outlaw Sabre", "INVTYPE_WEAPON", { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20.4, ITEM_MOD_ATTACK_POWER_SHORT = 16 } },
	[2] = { "Arctic Buckler", "INVTYPE_SHIELD", { RESISTANCE0_NAME = 642, ITEM_MOD_STAMINA_SHORT = 8, ITEM_MOD_SPIRIT_SHORT = 3 } },
	[3] = { "Bronze Shortsword", "INVTYPE_WEAPON", { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 12.2, ITEM_MOD_AGILITY_SHORT = 3 } },
	[4] = { "Better Sword", "INVTYPE_WEAPON", { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 25 } },
	[5] = { "Main Only Mace", "INVTYPE_WEAPONMAINHAND", { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 15 } },
	[6] = { "Big Axe", "INVTYPE_2HWEAPON", { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 30 } },
	[7] = { "Off Dagger", "INVTYPE_WEAPONOFFHAND", { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 16 } },
}
local function Link(id) return ("|Hitem:%d|h[%s]|h"):format(id, ITEMS[id][1]) end
local function IdOf(link) return link and tonumber(link:match("item:(%d+)")) end
local SABRE, BUCKLER, SHORT, BETTER, MACE, AXE, DAGGER = Link(1), Link(2), Link(3), Link(4), Link(5), Link(6), Link(7)

-- The game ---------------------------------------------------------------------
local worn = {} -- slot -> link
local dual = true
function CanDualWield() return dual end
function GetInventoryItemLink(_, slot) return worn[slot] end
function UnitClass() return "Warrior", "WARRIOR", 1 end
function UnitLevel() return 20 end
function UnitName() return "Tester" end
function GetRealmName() return "Realm" end
function UnitGroupRolesAssigned() return "NONE" end
function GetTime() return 0 end
function IsAltKeyDown() return false end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function hooksecurefunc() end
SlashCmdList = {}
Enum = { TooltipComparisonMethod = { WithBothHands = 2 }, TooltipDataType = { Item = 0 } }
C_Item = {
	GetItemInfo = function(link)
		local item = ITEMS[IdOf(link)]
		return item[1], link, 2, 20, 1, nil, nil, 1, item[2]
	end,
	GetItemInfoInstant = function(link) return IdOf(link) end,
	IsEquippableItem = function() return true end,
	GetItemStats = function(link) return ITEMS[IdOf(link)][3] end,
}
C_PlayerInfo = { CanUseItem = function() return true end }
-- Blizzard's comparison: what it offers, as in game (dual wielding: both hands).
C_TooltipComparison = { GetItemComparisonInfo = function(args)
	local loc = ITEMS[IdOf(args.hyperlink)][2]
	if loc == "INVTYPE_SHIELD" or loc == "INVTYPE_WEAPONOFFHAND" then
		return { method = 0, item = { hyperlink = worn[17] }, additionalItems = {} }
	end
	if loc == "INVTYPE_2HWEAPON" then
		return { method = 2, item = { hyperlink = worn[16] }, additionalItems = worn[17] and { { hyperlink = worn[17] } } or {} }
	end
	local others = {}
	if dual and loc == "INVTYPE_WEAPON" and worn[17] then
		others[1] = { hyperlink = worn[17] }
	end
	return { method = 0, item = { hyperlink = worn[16] }, additionalItems = others }
end }
local function Mock()
	return setmetatable({ scripts = {} }, { __index = function(_, k)
		if k == "SetScript" then return function(s, n, f) s.scripts[n] = f end end
		return function() end
	end })
end
UIParent, GameTooltip = Mock(), Mock()
local frames = {}
function CreateFrame()
	local f = Mock()
	frames[#frames + 1] = f
	return f
end
function print() end

assert(loadfile("addons/ForeverJournal/Gear/Arrow.lua"))("ForeverJournal", {})
for _, f in ipairs(frames) do
	if f.scripts.OnEvent then
		f.scripts.OnEvent(f, "ADDON_LOADED", "ForeverJournal")
	end
end
local events = frames[#frames]
for _, f in ipairs(frames) do
	if f.scripts.OnEvent then events = f end
end
-- Something worn changed: the arrow forgets its answers.
local function Wear(main, off)
	worn[16], worn[17] = main, off
	events.scripts.OnEvent(events, "PLAYER_EQUIPMENT_CHANGED")
end
local function Gain(r) return r and r.score and (r.score - (r.against or 0)) end

-- Arms/Fury: str 1, agi 0.8, sta 0.3, armor 0.02, ap 0.45, dps 5; spirit 0.
-- Sabre 109.2 in the main hand, 58.2 in the off hand; Buckler 15.24;
-- Shortsword 63.4 main, 32.9 off. Held now: 109.2 + 15.24 = 124.44.

Wear(SABRE, BUCKLER)
local r = UpgradeArrow.Evaluate(SHORT)
check("the screenshot: the Shortsword goes in the off hand", r and r.slot == 17, r and r.slot)
check("the screenshot: scored at half dps there", r and near(r.score, 32.9), r and r.score)
check("the screenshot: gain is Sabre + Shortsword against Sabre + Buckler (+17.7), not +48.2",
	near(Gain(r), 142.1 - 124.44), Gain(r))
check("the screenshot: the buckler is what leaves", r and r.againstLinks and #r.againstLinks == 1 and r.againstLinks[1] == BUCKLER)

r = UpgradeArrow.Evaluate(BETTER)
check("a better sword goes in the main hand, the Sabre moves to the off hand", r and r.slot == 16 and r.upgrade, r and r.slot)
check("its gain: 125 + 58.2 against 124.44", near(Gain(r), 125 + 58.2 - 124.44), Gain(r))
check("and the buckler is what leaves", r and r.againstLinks and r.againstLinks[1] == BUCKLER)

r = UpgradeArrow.Evaluate(MACE)
check("a main-hand-only mace stays in the main hand", r and r.slot == 16, r and r.slot)
check("it frees the Sabre for the off hand, the buckler leaves: 75 + 58.2 against 124.44",
	r and r.againstLinks[1] == BUCKLER and near(Gain(r), 75 + 58.2 - 124.44), Gain(r))

r = UpgradeArrow.Evaluate(DAGGER)
check("an off-hand-only dagger goes in the off hand, at half dps", r and r.slot == 17 and near(r.score, 40), r and r.score)
check("in place of the buckler: +24.8", near(Gain(r), 40 - 15.24), Gain(r))

Wear(SABRE, nil)
r = UpgradeArrow.Evaluate(SHORT)
check("off hand empty: the Shortsword fills it", r and r.empty and r.upgrade and r.slot == 17, r and r.slot)

Wear(SABRE, SHORT)
r = UpgradeArrow.Evaluate(SHORT)
check("one you already hold is no upgrade", r and not r.upgrade)
r = UpgradeArrow.Evaluate(BETTER)
check("two swords: a better one takes the main hand, the Shortsword leaves",
	r and r.slot == 16 and r.againstLinks[1] == SHORT and near(Gain(r), 125 + 58.2 - 109.2 - 32.9), Gain(r))

-- Holding a two-hander: Blizzard's comparison, as before.
Wear(AXE, nil)
r = UpgradeArrow.Evaluate(SHORT)
check("held two-hander: a one-hander is weighed against it alone, as before", r and r.slot == nil and near(r.against, 150), r and r.against)
check("held two-hander: the off-hand score is there for the Gear list's pairs", r and near(r.offScore, 32.9), r and r.offScore)

-- Weapon styles, on the spec scored with.
ITEMS[8] = { "Tower Shield", "INVTYPE_SHIELD", { RESISTANCE0_NAME = 1000 } }
ITEMS[9] = { "Orb", "INVTYPE_HOLDABLE", { ITEM_MOD_STRENGTH_SHORT = 50 } }
local TOWER, ORB = Link(8), Link(9)
local spec = UpgradeArrow.Spec()
local function Style(key)
	check("SetStyle " .. key, UpgradeArrow.SetStyle(spec, key) == true)
	Wear(SABRE, BUCKLER)
end
check("a spec starts with Any", UpgradeArrow.Style() == "any")
check("an unknown style is refused", UpgradeArrow.SetStyle(spec, "staff") == nil and UpgradeArrow.Style() == "any")

Style("shield")
r = UpgradeArrow.Evaluate(SHORT)
check("shield: a one-hander is weighed against the main hand alone, at full dps",
	r and r.slot == 16 and near(r.against, 109.2) and not r.upgrade, r and r.against)
r = UpgradeArrow.Evaluate(BETTER)
check("shield: a better sword, +15.8 over the Sabre", r and r.upgrade and near(Gain(r), 125 - 109.2), Gain(r))
r = UpgradeArrow.Evaluate(TOWER)
check("shield: a better shield against the buckler", r and r.upgrade and r.slot == 17 and near(Gain(r), 20 - 15.24), Gain(r))
for _, other in ipairs({ AXE, DAGGER, ORB }) do
	r = UpgradeArrow.Evaluate(other)
	check("shield: never an upgrade: " .. other, r and not r.upgrade and r.offStyle == "One-hander and shield")
end

Style("twohand")
r = UpgradeArrow.Evaluate(AXE)
check("two-hander: the axe against Sabre and buckler together", r and r.upgrade and near(r.against, 109.2 + 15.24), r and r.against)
for _, other in ipairs({ SHORT, BETTER, MACE, DAGGER, TOWER, ORB }) do
	r = UpgradeArrow.Evaluate(other)
	check("two-hander: never an upgrade: " .. other, r and not r.upgrade and r.offStyle)
end

Style("dual")
r = UpgradeArrow.Evaluate(SHORT)
check("dual wield: the Shortsword in the off hand, +17.7", r and r.slot == 17 and near(Gain(r), 142.1 - 124.44), Gain(r))
for _, other in ipairs({ AXE, TOWER, ORB }) do
	r = UpgradeArrow.Evaluate(other)
	check("dual wield: never an upgrade: " .. other, r and not r.upgrade and r.offStyle)
end
dual = false
Wear(SABRE, BUCKLER)
r = UpgradeArrow.Evaluate(SHORT)
check("dual wield before you can: a one-hander against the main hand alone", r and r.slot == 16 and near(r.against, 109.2), r and r.against)
dual = true

local id = UpgradeArrow.NewSpec("Copy")
check("a new spec takes the style it was copied from", id and UpgradeArrow.Style(id) == "dual")
UpgradeArrow.SetSpec(spec)
Style("any")
check("Any again: the spec keeps no style", ForeverJournalDB.upgrades.classes.WARRIOR.specs[spec].style == nil)
r = UpgradeArrow.Evaluate(SHORT)
check("Any again: as before, the Shortsword in the off hand", r and r.slot == 17 and near(Gain(r), 142.1 - 124.44), Gain(r))

-- No dual wield: Blizzard's comparison with the main hand, as before.
dual = false
Wear(SABRE, BUCKLER)
r = UpgradeArrow.Evaluate(SHORT)
check("no dual wield: weighed against the Sabre", r and r.slot == nil and near(r.against, 109.2) and not r.upgrade, r and r.against)

io.write(("foreverjournal-hands: %d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
