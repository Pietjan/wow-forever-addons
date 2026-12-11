-- What the addon knows about Forever's blessings and classes.
--
-- Spell IDs are from the game's own tables (SkillLineAbility, SpellLevels,
-- SpellMisc, SpellReagents) for build 1.60.1.71346, checked 2026-12-11:
-- Forever paladins have Might, Wisdom and Kings as blessings for the whole
-- group (Salvation, Light and Sanctuary are not class spells there), every
-- one lasts 60 minutes, and the Greater versions (Might 52, Wisdom 54,
-- Kings 60) each use a Symbol of Kings.
local _, ns = ...

-- Messages to and from PallyPower go under its prefix, in its format.
ns.PREFIX = "PLPWR"

-- Blessing numbers are PallyPower's: 1 Wisdom, 2 Might, 3 Kings. Its other
-- numbers (4-7: Salvation, Light, Sanctuary, Sacrifice) do not exist on
-- Forever and are kept but never cast.
ns.BLESSINGS = {
	[1] = { key = "wisdom", normal = { 19742, 19850, 19852, 19853, 19854, 25290 }, greater = { 25894, 25918 } },
	[2] = { key = "might", normal = { 19740, 19834, 19835, 19836, 19837, 19838, 25291 }, greater = { 25782, 25916 } },
	[3] = { key = "kings", normal = { 20217 }, greater = { 25898 } },
}
ns.NUM_BLESSINGS = 3
ns.SHORT = { [1] = "Wisdom", [2] = "Might", [3] = "Kings" }

-- The reagent of every Greater Blessing on Forever.
ns.SYMBOL_OF_KINGS = 21177

-- Every blessing lasts this long on Forever.
ns.DURATION = 60 * 60
-- Below this a blessing counts as running out.
ns.LOW = 5 * 60

-- PallyPower's class slots on Forever: the Vanilla nine, Shaman in slot 9.
ns.CLASSES = { "WARRIOR", "ROGUE", "PRIEST", "DRUID", "PALADIN", "HUNTER", "MAGE", "WARLOCK", "SHAMAN" }
ns.NUM_CLASSES = #ns.CLASSES
ns.CLASS_ID = {}
for id, class in ipairs(ns.CLASSES) do
	ns.CLASS_ID[class] = id
end

-- Which blessings each class wants, best first. PallyPower's Vanilla
-- templates, cut to the three Forever has: Kings first, except Rogues,
-- who take Might first. Might is melee attack power only (its tooltip),
-- so it comes last for Hunters, Druids, Paladins and Shamans and not at
-- all for pure casters.
ns.PRIORITY = {
	[1] = { 3, 2 }, -- Warrior: Kings, Might
	[2] = { 2, 3 }, -- Rogue: Might, Kings
	[3] = { 3, 1 }, -- Priest: Kings, Wisdom
	[4] = { 3, 1, 2 }, -- Druid
	[5] = { 3, 1, 2 }, -- Paladin
	[6] = { 3, 1, 2 }, -- Hunter
	[7] = { 3, 1 }, -- Mage
	[8] = { 3, 1 }, -- Warlock
	[9] = { 3, 1, 2 }, -- Shaman
}

ns.CLASS_ICONS = {}
for id, class in ipairs(ns.CLASSES) do
	ns.CLASS_ICONS[id] = "Interface\\Icons\\ClassIcon_" .. class:sub(1, 1) .. class:sub(2):lower()
end

-- The highest rank of a blessing the player knows (1 = rank 1), and
-- whether a Greater one is known. Ranks are what PallyPower compares
-- when it splits blessings between paladins.
function ns.KnownRank(blessing, isKnown)
	local info = ns.BLESSINGS[blessing]
	if not info then
		return nil
	end
	local rank
	for i, id in ipairs(info.normal) do
		if isKnown(id) then
			rank = i
		end
	end
	return rank
end

function ns.KnowsGreater(blessing, isKnown)
	local info = ns.BLESSINGS[blessing]
	if not info then
		return false
	end
	for _, id in ipairs(info.greater) do
		if isKnown(id) then
			return true
		end
	end
	return false
end
