-- BuffNag: the Cooldown Manager shows a buff's icon while the buff is up.
-- This does the reverse: a bar of icons for the buffs you chose that are
-- missing, on you or on your party, with the minimap ping on a loop until
-- they are back. Click an icon to cast the buff on the first one lacking it.
--
-- It is configured from its own tab in the Cooldown Manager's settings
-- window (Escape > Options > Cooldown Manager, or /bn): the buffs on offer
-- are the ones the game lists for your class there, the group buffs it
-- knows, a food buff, a flask, elixirs, scrolls and weapon enchants (the
-- last four only when a fitting item is in the bags), a hunter's pet, a
-- warlock's soulstone (one on anyone in the group is enough) and
-- spellstone or firestone, and herb or mineral tracking when neither is on. Buffs are matched by name,
-- so any rank counts. The bar hides in combat, while resting, mounted, on a
-- flight path or dead.

local ADDON_NAME = ...

local IsSecret = issecretvalue or function() return false end

local DEFAULTS = { -- account wide: the bar and the sound
	party = true, -- also look at party members, for buffs marked for the party
	-- A buff counts as running out at this share of its duration left,
	-- but never more than soonMax seconds before the end nor less than
	-- soonMin; buffs of unknown duration use soonMax.
	soonShare = 0.1,
	soonMax = 120,
	soonMin = 30,
	sound = true, -- ping while something is missing
	petNag = "happy", -- "happy": feed the pet whenever it is not Happy; "content": only once Unhappy, Content shows quietly
	pingGap = 0.4, -- seconds between pings
	scale = 1,
	locked = false,
	pauseMinutes = 5, -- the bar's pause button: minutes, 0 for until resumed
	glow = "flash", -- "flash", "ants" or "off": the Cooldown Manager's alert effect on a missing buff
	glowColor = "gold", -- gold, cyan, red, green or blue
	expiringGlow = true, -- the Cooldown Manager's pandemic border on a buff that is running out
	point = { "CENTER", 0, 200 },
}

-- Class buffs used to seed a new character's choices, and to fill in what
-- the game's own lists leave out. "auras" are spells whose name on a unit
-- satisfies the buff; "know" spells, one of which has to be in the
-- spellbook; "cast" is tried in order on a click. "mana" skips units
-- without mana, "unless" excuses a unit (eating excuses missing food),
-- "pet" asks only while a live pet is out (Soul Link needs a demon).
-- "radius" is for a buff without a range, cast around yourself: the yards
-- it reaches, from the game's data. "lines" are buffs that satisfy it only
-- when their tooltip has the given text: a campfire's Camp Benefits
-- (1229741) lists each camp item it applies, and its First Aid Kit gives the
-- Stamina of Fortitude rank 5, which does not stack with Fortitude.
local SEEDS = {
	-- priest
	{ scope = "party", auras = { 1243, 21562 }, know = { 1243 }, cast = { 1243 }, lines = { [1229741] = "First Aid Kit:" } },
	{ scope = "party", auras = { 14752, 27681 }, know = { 14752 }, cast = { 14752 }, mana = true },
	{ scope = "party", auras = { 976, 27683 }, know = { 976 }, cast = { 976 }, default = false },
	{ scope = "self", auras = { 588 }, know = { 588 }, cast = { 588 } },
	{ scope = "self", auras = { 18137 }, know = { 18137 }, cast = { 18137 } }, -- Shadowguard (Troll)
	{ scope = "self", auras = { 2652 }, know = { 2652 }, cast = { 2652 } }, -- Touch of Weakness (Undead)
	-- mage
	{ scope = "party", auras = { 1459, 23028 }, know = { 1459 }, cast = { 1459 }, mana = true },
	{ scope = "self", label = "Armor", auras = { 168, 7302, 6117 }, know = { 168, 7302, 6117 }, cast = { 6117, 7302, 168 } },
	-- druid
	{ scope = "party", auras = { 1126, 21849 }, know = { 1126 }, cast = { 1126 } },
	{ scope = "self", auras = { 467 }, know = { 467 }, cast = { 467 }, default = false },
	{ scope = "self", auras = { 16864 }, know = { 16864 }, cast = { 16864 } },
	-- paladin
	{ scope = "party", label = "Blessing", auras = { 19740, 19742, 20217, 25782, 25894, 25898 }, know = { 19740, 19742, 20217 }, cast = { 20217, 19742, 19740 }, blessings = true },
	{ scope = "self", label = "Aura", auras = { 465, 7294, 19746, 19876, 19888, 19891, 20218 }, know = { 465, 7294 }, cast = { 465 } },
	{ scope = "self", auras = { 25780 }, know = { 25780 }, cast = { 25780 }, default = false },
	-- shaman
	{ scope = "self", auras = { 324, 408510 }, know = { 324, 408510 }, cast = { 324, 408510 } }, -- Lightning Shield, Water Shield (a talent in Forever)
	-- warlock
	{ scope = "self", label = "Demon Armor", auras = { 687, 706 }, know = { 687, 706 }, cast = { 706, 687 } },
	{ scope = "self", auras = { 19028, 25228 }, know = { 19028 }, cast = { 19028 }, pet = true }, -- Soul Link: cast 19028, the aura on warlock and demon is 25228
	-- warrior
	{ scope = "party", auras = { 6673 }, know = { 6673 }, cast = { 6673 }, default = false, radius = 20 },
	-- hunter
	{ scope = "self", label = "Aspect", auras = { 13165, 13163, 5118, 13159, 13161, 20043, 469145, 34074 }, know = { 13165, 13163, 5118 }, cast = { 13165, 13163 } },
	{ scope = "self", auras = { 19506 }, know = { 19506 }, cast = { 19506 } },
}

local WELL_FED, FOOD = 19705, 433
local FEED_PET, FEED_PET_EFFECT, PET_HAPPY = 6991, 1539, 3 -- happiness: 1 Unhappy, 2 Content, 3 Happy

-- Shaman weapon imbues, in order of preference. In Forever an imbue is an
-- enchant of its own kind (spell effect 360, not the temporary enchant's
-- 54), so a weapon can carry an imbue and a sharpening stone at once:
-- the imbue gets its own entry, apart from the weapon enchants.
local IMBUES = { 8232, 8024, 8033, 8017 } -- Windfury, Flametongue, Frostbrand, Rockbiter

-- A warlock's spellstone and firestone, from the game's data (build
-- 1.60.1.71309): each Create Spellstone or Create Firestone rank makes an
-- item, and using the item on the main hand puts an imbue on it for two
-- hours (spell effect 360, as a shaman's imbue, not a sharpening stone's
-- 54). So they are watched as an imbue, and are not among the weapon
-- enchants below. Either stone's imbue will do: which one is the player's
-- choice, remembered by "pick".
local WARLOCK_STONES = { -- each strongest first: { Create rank, the item it makes }
	{ pick = "spellstone", label = "Spellstone", { 17728, 13603 }, { 17727, 13602 }, { 2362, 5522 } }, -- Major, Greater, Spellstone
	{ pick = "firestone", label = "Firestone", { 17953, 13701 }, { 17952, 13700 }, { 17951, 13699 }, { 6366, 1254 } }, -- Major, Greater, Firestone, Lesser
}

-- A warlock's soulstone, from the game's data (build 1.60.1.71037): each
-- Create Soulstone rank makes an item, and using the item on someone puts
-- Soulstone Resurrection on them. The five items share one 30-minute
-- cooldown (category 831). One stone in the group is enough, whoever cast
-- it: with two warlocks in the group the second is not nagged.
local SOULSTONES = { -- strongest first: { Create Soulstone rank, the item it makes }
	{ 20757, 16896 }, -- Major
	{ 20756, 16895 }, -- Greater
	{ 20755, 16893 }, -- Soulstone
	{ 20752, 16892 }, -- Lesser
	{ 693, 5232 }, -- Minor
}
local SOULSTONE_AURAS = { 20707, 20762, 20763, 20764, 20765 } -- Soulstone Resurrection, one per item
local SOULSTONE_RANGE = 30 -- yards, the item's range
local HEALER_CLASSES = { PRIEST = 1, DRUID = 2, SHAMAN = 3, PALADIN = 4 } -- who gets the stone, without a healer role set

-- Items that put a temporary enchant on a weapon, from the game's data,
-- with the weapon subclasses each fits as a bit mask (0: any weapon).
local WEAPON_ITEMS = {
	-- sharpening stones: axes, swords, daggers, polearms
	[2862] = 33219, [287978] = 33219, [2863] = 33219, [2871] = 33219, [7964] = 33219, [12404] = 33219,
	[18262] = 42483, [287980] = 42483, [211845] = 42483, -- elemental and Blackfathom: also blunt
	[23122] = 1097203, -- Consecrated Sharpening Stone
	-- weightstones: maces, staves, fist weapons
	[3239] = 9264, [3240] = 9264, [3241] = 9264, [7965] = 9264, [12643] = 9264,
	-- oils: any weapon
	[20744] = 0, [20745] = 0, [20746] = 0, [287979] = 0, [20747] = 0, [20748] = 0, [20749] = 0, [20750] = 0, [23123] = 0,
	[3824] = 173555, [3829] = 173555, -- Shadow Oil, Frost Oil
	-- poisons
	[6947] = 173555, [6949] = 173555, [6950] = 173555, [8926] = 173555, [8927] = 173555, [8928] = 173555, [5654] = 173555,
	[2892] = 173555, [2893] = 173555, [8984] = 173555, [8985] = 173555, [20844] = 173555,
	[3775] = 173555, [3776] = 173555, [5237] = 173555, [6951] = 173555, [9186] = 173555,
	[10918] = 173555, [10920] = 173555, [10921] = 173555, [10922] = 173555,
	[217345] = 173555, [217346] = 173555, [217347] = 173555, [226374] = 173555, [234444] = 173555,
	-- scrolls of imbue: staves (1024), daggers (32768), swords (128)
	[277494] = 1024, [277487] = 1024, [277496] = 1024, [277497] = 1024, [277485] = 1024, [277500] = 1024, [277501] = 1024,
	[274947] = 1024, [277502] = 1024, [277495] = 1024, [277503] = 1024, [277486] = 1024,
	[275067] = 32768, [277488] = 32768, [277498] = 32768, [277489] = 128,
}
local NUM_BAGS = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4

-- Flasks and elixirs, from the game's data: item to the spell of the buff
-- it gives. Only one flask can be up at a time. Elixirs stack, but tiers
-- of one elixir replace each other, so each item names its family.
local FLASKS = {
	[13510] = 17626, -- Flask of the Titans
	[13511] = 17627, -- Flask of Distilled Wisdom
	[13512] = 17628, -- Flask of Supreme Power
	[13513] = 17629, -- Flask of Chromatic Resistance
	[274273] = 1293740, -- Flask of Natural Accuracy
	[274274] = 1293741, -- Flask of Natural Aggression
	[274275] = 1293742, -- Flask of Natural Precision
	[274276] = 1293743, -- Flask of Natural Swiftness
}
local ELIXIRS = {
	[9155] = { 11390, "Arcane Elixir" }, [13454] = { 17539, "Arcane Elixir" }, [217398] = { 439959, "Arcane Elixir" },
	[247754] = { 1245244, "Arcane Elixir" }, [250342] = { 1250971, "Arcane Elixir" },
	[250330] = { 1250922, "Cleric's Elixir" }, [250331] = { 1250924, "Cleric's Elixir" }, [250332] = { 1250925, "Cleric's Elixir" },
	[250333] = { 1250926, "Cleric's Elixir" },
	[2457] = { 2374, "Elixir of Agility" }, [3390] = { 3160, "Elixir of Agility" }, [8949] = { 11328, "Elixir of Agility" },
	[9187] = { 11334, "Elixir of Agility" },
	[13453] = { 17537, "Elixir of Brute Force" },
	[210708] = { 426606, "Elixir of Coalesced Regret" },
	[250328] = { 1250918, "Elixir of Cunning" },
	[3389] = { 3220, "Elixir of Defense" }, [5997] = { 673, "Elixir of Defense" }, [8951] = { 11349, "Elixir of Defense" },
	[13445] = { 11348, "Elixir of Defense" },
	[22192] = { 27653, "Elixir of Dodging" },
	[289334] = { 1328127, "Elixir of Endless Experience" }, [289084] = { 1327738, "Elixir of Endless Healing" },
	[289082] = { 1327736, "Elixir of Endless Intellect" }, [289321] = { 1328032, "Elixir of Endless Mana" },
	[289087] = { 1327753, "Elixir of Endless Opportunity" }, [289083] = { 1327737, "Elixir of Endless Power" },
	[289086] = { 1327751, "Elixir of Endless Rapidity" },
	[250350] = { 1250985, "Elixir of Ferocity" },
	[6373] = { 7844, "Elixir of Fire Power" },
	[247755] = { 1245249, "Elixir of Force" },
	[2458] = { 2378, "Elixir of Fortitude" }, [3825] = { 3593, "Elixir of Fortitude" }, [250334] = { 1250928, "Elixir of Fortitude" },
	[250335] = { 1250931, "Elixir of Fortitude" },
	[17708] = { 21920, "Elixir of Frost Power" },
	[21546] = { 1310077, "Elixir of Holy Power" },
	[9179] = { 11396, "Elixir of Intellect" }, [250353] = { 1250988, "Elixir of Intellect" }, [250354] = { 1250989, "Elixir of Intellect" },
	[250343] = { 1250972, "Elixir of Nature Power" },
	[3391] = { 3164, "Elixir of Ogre Strength" },
	[22193] = { 27652, "Elixir of Resistance" },
	[250338] = { 1250941, "Elixir of the Sages" }, [13447] = { 17535, "Elixir of the Sages" },
	[9264] = { 11474, "Elixir of Shadow Power" },
	[250344] = { 1250974, "Elixir of Spirit" }, [250345] = { 1250976, "Elixir of Spirit" }, [250346] = { 1250978, "Elixir of Spirit" },
	[250347] = { 1250979, "Elixir of Spirit" },
	[2454] = { 2367, "Elixir of Strength" }, [9206] = { 11405, "Elixir of Strength" }, [250349] = { 1250984, "Elixir of Strength" },
	[250336] = { 1250932, "Elixir of Wicked Regeneration" },
	[3383] = { 3166, "Elixir of Wisdom" },
	[250351] = { 1250986, "Elixir of the Grizzly" },
	[13452] = { 17538, "Elixir of the Mongoose" },
	[250337] = { 1250940, "Elixir of the Owl" },
	[250329] = { 1250920, "Elixir of the Phalanx" },
	[250348] = { 1250981, "Elixir of the Whale" },
	[20007] = { 24363, "Mageblood Elixir" }, [250339] = { 1250942, "Mageblood Elixir" }, [250340] = { 1250944, "Mageblood Elixir" },
	[250341] = { 1250948, "Mageblood Elixir" },
	[3382] = { 3219, "Troll's Blood Elixir" }, [3388] = { 3222, "Troll's Blood Elixir" }, [3826] = { 3223, "Troll's Blood Elixir" },
	[20004] = { 24361, "Troll's Blood Elixir" },
}
-- Scrolls, from the game's data: item to the spell of the buff it gives,
-- and its family (tiers of one scroll replace each other). A scroll is
-- taken not to stack with the cast class buffs of the same stat, so those
-- rule its family out while they are up; auras and totems do stack.
local SCROLLS = {
	[3012] = { 8115, "Agility" }, [1477] = { 8116, "Agility" }, [4425] = { 8117, "Agility" }, [10309] = { 12174, "Agility" },
	[955] = { 8096, "Intellect" }, [2290] = { 8097, "Intellect" }, [4419] = { 8098, "Intellect" }, [10308] = { 12176, "Intellect" },
	[3013] = { 8091, "Protection" }, [1478] = { 8094, "Protection" }, [4421] = { 8095, "Protection" }, [10305] = { 12175, "Protection" },
	[1181] = { 8112, "Spirit" }, [1712] = { 8113, "Spirit" }, [4424] = { 8114, "Spirit" }, [10306] = { 12177, "Spirit" },
	[1180] = { 8099, "Stamina" }, [1711] = { 8100, "Stamina" }, [4422] = { 8101, "Stamina" }, [10307] = { 12178, "Stamina" },
	[954] = { 8118, "Strength" }, [2289] = { 8119, "Strength" }, [4426] = { 8120, "Strength" }, [10310] = { 12179, "Strength" },
	[211954] = { 430949, "Arcane Accuracy" }, [211957] = { 430952, "Arcane Power" }, [211953] = { 430948, "Arcane Recovery" },
	[211955] = { 430950, "Arcane Protection - Fire" }, [211956] = { 430951, "Arcane Protection - Frost" },
	[289088] = { 1327754, "Endless Fortitude" },
}
local SCROLL_BLOCKERS = { -- family -> spells whose buff makes the scroll pointless
	Stamina = { 1243, 21562 }, -- Power Word: Fortitude, Prayer of Fortitude
	Intellect = { 1459, 23028 }, -- Arcane Intellect, Arcane Brilliance
	Spirit = { 14752, 27681 }, -- Divine Spirit, Prayer of Spirit
}
-- The scroll families worth reading, per class and role; any other scroll
-- in the bags is not asked for. Stamina, Spirit and Protection are worth
-- it to everyone. The
-- Forever scrolls, from their spells: Arcane Accuracy is spell hit, Arcane
-- Power spell crit (heals too), Arcane Recovery mana per 5 s. Arcane
-- Protection (fire, frost) is for a fight and never asked for. A hybrid's
-- damage role covers its melee and its caster spec, which a role cannot
-- tell apart.
local SCROLL_ANY = { Stamina = true, Spirit = true, Protection = true, ["Endless Fortitude"] = true }
-- Intellect is worth it to every class with mana, whatever its role.
local SCROLL_MANA = { PALADIN = true, HUNTER = true, SHAMAN = true, DRUID = true, MAGE = true, PRIEST = true, WARLOCK = true }
local CASTER_SCROLLS = { "Intellect", "Arcane Accuracy", "Arcane Power", "Arcane Recovery" }
local HEALER_SCROLLS = { "Intellect", "Arcane Power", "Arcane Recovery" }
local SCROLL_FIT = {
	WARRIOR = { DAMAGER = { "Strength", "Agility" }, TANK = { "Strength", "Agility" } },
	PALADIN = {
		DAMAGER = { "Strength", "Agility" },
		TANK = { "Strength", "Agility" },
		HEALER = { "Intellect", "Arcane Power", "Arcane Recovery" },
	},
	ROGUE = { DAMAGER = { "Agility", "Strength" } },
	HUNTER = { DAMAGER = { "Agility", "Intellect" } },
	SHAMAN = { DAMAGER = { "Strength", "Agility", "Intellect" }, HEALER = HEALER_SCROLLS },
	DRUID = {
		DAMAGER = { "Strength", "Agility", "Intellect" },
		TANK = { "Agility", "Strength" },
		HEALER = HEALER_SCROLLS,
	},
	MAGE = { DAMAGER = CASTER_SCROLLS },
	PRIEST = { DAMAGER = CASTER_SCROLLS, HEALER = HEALER_SCROLLS },
	WARLOCK = { DAMAGER = CASTER_SCROLLS },
}
local ROLE_ORDER = { "TANK", "HEALER", "DAMAGER" }
-- A damage role told apart by talents, for classes with a melee tree:
-- more points in the melee tree than in the other one is melee, fewer is
-- the other, as many (none) keeps the damage role's whole list. The third
-- tree does not count: a shaman takes Restoration for Water Shield while
-- going Enhancement. Each class's talents are one tree with its three old
-- trees side by side (TraitNode PosX bands below 4000, 4000-8000, above
-- 8000; build 1.60.1.71139), left to right as the class's trees always
-- were: Elemental, Enhancement, Restoration; Balance, Feral, Restoration;
-- Beast Mastery, Marksmanship, Survival. Survival is a melee tree in
-- Forever (Predator's Edge, Strider Kick, Lacerating Strikes), and a
-- hunter's Strength is melee attack power, 1 per point, none ranged (seen
-- in game 2026-12-06).
local SCROLL_SPLIT = {
	SHAMAN = { melee = 2, other = 1, MELEE = { "Strength", "Agility" },
		OTHER = { "Intellect", "Arcane Accuracy", "Arcane Power", "Arcane Recovery" } },
	DRUID = { melee = 2, other = 1, MELEE = { "Strength", "Agility" }, OTHER = CASTER_SCROLLS },
	HUNTER = { melee = 3, other = 2, MELEE = { "Agility", "Strength", "Intellect" }, OTHER = { "Agility", "Intellect" } },
}
local talentPoints -- points per old tree, { left, middle, right }; false when the game will not say; nil to ask again
-- Elixirs the game will not drink while a class buff of the same stat is
-- up ("A more powerful spell is already active"). Seen in game on
-- 2026-12-01: Elixir of Wisdom refused under Arcane Intellect. The client
-- data cannot tell which elixirs stack (Greater Intellect has the same
-- aura and stat), so only pairs seen in game go here.
local ELIXIR_BLOCKERS = { -- family -> spells whose buff makes the elixir pointless
	["Elixir of Wisdom"] = { 1459, 23028 }, -- Arcane Intellect, Arcane Brilliance
}
local FLASK_NAMES, ELIXIR_FAMILY_NAMES, SCROLL_FAMILY_NAMES, SCROLL_BLOCKER_NAMES, ELIXIR_BLOCKER_NAMES = {}, {}, {}, {}, {} -- resolved from the spells once their names load

-- Foods and drinks whose use leaves a Well Fed buff, from the game's data.
local FOODS = {
	[724] = true, [733] = true, [787] = true, [1017] = true, [1082] = true, [2680] = true, [2681] = true, [2682] = true, [2683] = true, [2684] = true,
	[2685] = true, [2687] = true, [2888] = true, [3220] = true, [3662] = true, [3663] = true, [3664] = true, [3665] = true, [3666] = true, [3726] = true,
	[3727] = true, [3728] = true, [3729] = true, [4457] = true, [4592] = true, [4593] = true, [4594] = true, [5095] = true, [5472] = true, [5474] = true,
	[5476] = true, [5477] = true, [5479] = true, [5480] = true, [5527] = true, [6038] = true, [6290] = true, [6316] = true, [6887] = true, [6888] = true,
	[6890] = true, [7806] = true, [7807] = true, [7808] = true, [8364] = true, [8957] = true, [10841] = true, [11584] = true, [12209] = true, [12210] = true,
	[12212] = true, [12213] = true, [12214] = true, [12215] = true, [12216] = true, [12218] = true, [12224] = true, [13851] = true, [13927] = true, [13928] = true,
	[13929] = true, [13930] = true, [13931] = true, [13932] = true, [13933] = true, [13934] = true, [13935] = true, [16971] = true, [17197] = true, [17198] = true,
	[17222] = true, [18045] = true, [18254] = true, [20074] = true, [20452] = true, [21072] = true, [21217] = true, [206177] = true, [238637] = true, [238638] = true,
	[238639] = true, [249865] = true, [249866] = true, [249867] = true, [249868] = true, [249869] = true, [249870] = true, [249871] = true, [249872] = true, [249873] = true,
	[249874] = true, [249875] = true, [249876] = true, [250065] = true, [250066] = true, [250067] = true, [250068] = true, [250069] = true, [250070] = true, [250071] = true,
	[250072] = true, [250073] = true, [250074] = true, [250075] = true, [250076] = true, [250077] = true, [250078] = true, [250079] = true, [250080] = true, [263509] = true,
	[263512] = true, [267341] = true, [268912] = true, [268913] = true, [274971] = true, [274976] = true, [286152] = true, [287973] = true, [287974] = true,
}
local EATING_SPELLS = { 21149 --[[ Egg Nog ]], 5004 --[[ Food ]], 1249906 --[[ Nutritious Drink ]], 1248377 --[[ Nutritious Food ]] }
local PARTY_UNITS = { "player", "party1", "party2", "party3", "party4" }
local MAIN_HAND, OFF_HAND = INVSLOT_MAINHAND or 16, INVSLOT_OFFHAND or 17
local WEAPON = (Enum.ItemClass and Enum.ItemClass.Weapon) or 2
local FISHING_POLE = (Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole) or 20
-- C_Item.GetWeaponEnchantInfo lists each kind of enchant on a weapon: the
-- game's Enum.ItemEnchantType (2 Temporary, 3 Imbue) and Enum.WeaponSlot.
local ENCHANT_TEMPORARY = (Enum.ItemEnchantType and Enum.ItemEnchantType.Temporary) or 2
local ENCHANT_IMBUE = (Enum.ItemEnchantType and Enum.ItemEnchantType.Imbue) or 3
local WEAPON_SLOT = {
	[MAIN_HAND] = (Enum.WeaponSlot and Enum.WeaponSlot.MainHand) or 0,
	[OFF_HAND] = (Enum.WeaponSlot and Enum.WeaponSlot.OffHand) or 1,
}
local ICON, GAP = 40, 6
local ICON_OUTSET = 0.5 -- the picture reaches this far under the border ring, so it fills the frame
local MAX_ICONS = 16
local QUESTION_MARK = 134400

local db, cdb -- account settings, this character's choices
local knownSpells = {} -- spell name -> true, from the spellbook
local catalog, catalogOrder = {}, {} -- key -> entry, in display order
local nagging = false
local refreshPending = false
local previewing = false
local pausedUntil = nil -- GetTime() at which a pause ends; math.huge for "until resumed"

local function Print(msg, ...)
	if select("#", ...) > 0 then
		msg = msg:format(...)
	end
	DEFAULT_CHAT_FRAME:AddMessage("|cff9999ffBuffNag|r " .. msg)
end

local function SpellName(spellID)
	local name
	if C_Spell and C_Spell.GetSpellName then
		name = C_Spell.GetSpellName(spellID)
	elseif GetSpellInfo then
		name = GetSpellInfo(spellID)
	end
	if name and not IsSecret(name) then
		return name
	end
end

local function SpellIcon(spellID)
	local ok, icon = pcall(function()
		if C_Spell and C_Spell.GetSpellTexture then
			return C_Spell.GetSpellTexture(spellID)
		elseif GetSpellTexture then
			return GetSpellTexture(spellID)
		end
	end)
	return ok and icon or QUESTION_MARK
end

------------------------------------------------------------------------------
-- The spellbook
------------------------------------------------------------------------------

local function ScanSpellbook()
	wipe(knownSpells)
	if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookItemInfo then
		local bank = (Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
		local spellType = (Enum.SpellBookItemType and Enum.SpellBookItemType.Spell) or 1
		for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
			local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
			if info then
				for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
					local item = C_SpellBook.GetSpellBookItemInfo(slot, bank)
					if item and item.itemType == spellType and item.name and not IsSecret(item.name) then
						knownSpells[item.name] = true
					end
				end
			end
		end
	elseif GetNumSpellTabs and GetSpellBookItemName then
		for tab = 1, GetNumSpellTabs() do
			local _, _, offset, count = GetSpellTabInfo(tab)
			for slot = offset + 1, offset + count do
				local name = GetSpellBookItemName(slot, "spell")
				if name then
					knownSpells[name] = true
				end
			end
		end
	end
end

-- Herbalism's and Mining's tracking spells. The client tables (build
-- 1.60.1.71309) list Find Herbs 2383 on Herbalism and Find Minerals 2580 on
-- Mining, with 8387 and 8388 of the same names superseding them there.
local GATHER_TRACKING = { [2383] = "herbs", [8387] = "herbs", [2580] = "minerals", [8388] = "minerals" }
local FIND_HERBS, FIND_MINERALS = 2383, 2580

-- The gathering tracking the character has, Find Herbs and Find Minerals,
-- from the minimap's own list, and whether one of them is on. Every other
-- row is left out: other tracking spells (a hunter's, Sense Demons, Find
-- Fish) and the minimap's filters for vendors, trainers and so on neither
-- nag nor count as on. Rows are known by spell ID, else by name. When the
-- game will not say, there is nothing to nag about.
local function TrackingSpells()
	local list, active = {}, false
	local herbs, minerals = SpellName(FIND_HERBS), SpellName(FIND_MINERALS)
	local ok = pcall(function()
		for index = 1, C_Minimap.GetNumTrackingTypes() do
			local info = C_Minimap.GetTrackingInfo(index)
			if type(info) == "table" and info.type == "spell" and info.name then
				local gather = GATHER_TRACKING[info.spellID]
					or (herbs and info.name == herbs and "herbs")
					or (minerals and info.name == minerals and "minerals")
				if gather then
					active = active or info.active == true
					list[#list + 1] = { kind = "tracking", value = info.name, icon = info.texture, text = info.name, index = index,
						gather = gather }
				end
			end
		end
	end)
	if not ok then
		return {}, false
	end
	local state = #list == 1 and ("Not tracking " .. list[1].gather) or "Not tracking herbs or minerals"
	for _, candidate in ipairs(list) do
		candidate.state = state
	end
	return list, active
end

------------------------------------------------------------------------------
-- The catalogue: everything that can be nagged about
------------------------------------------------------------------------------

-- An entry: key, name, icon, auraNames (set), castNames (list, in order of
-- preference), party (default for a new choice), kind ("aura", "food", "pet",
-- "weapon", "offhand", "imbue"), mana, pet (only with a live pet out), unlessNames, auraLines (aura name -> text its
-- tooltip must show to count, see SEEDS).

local function AddEntry(entry)
	local existing = catalog[entry.key]
	if existing then
		-- Same buff from another source: pool what they know.
		for name in pairs(entry.auraNames) do
			existing.auraNames[name] = true
		end
		for _, name in ipairs(entry.castNames) do
			if not tContains(existing.castNames, name) then
				existing.castNames[#existing.castNames + 1] = name
			end
		end
		existing.party = existing.party or entry.party
		existing.mana = existing.mana or entry.mana
		existing.pet = existing.pet or entry.pet
		return existing
	end
	catalog[entry.key] = entry
	catalogOrder[#catalogOrder + 1] = entry.key
	return entry
end

local function SpellEntry(spellID, party, source)
	local name = SpellName(spellID)
	if not name then
		return nil
	end
	return AddEntry({
		key = "spell:" .. name, name = name, icon = SpellIcon(spellID), kind = "aura", source = source,
		auraNames = { [name] = true }, castNames = { name }, party = party, unlessNames = {},
	})
end

local function BuildCatalog()
	wipe(catalog)
	wipe(catalogOrder)

	-- Group buffs the game lists for the class (the Cooldown Manager's
	-- Group Buffs tab): buffs for the party.
	if C_CooldownViewer and C_CooldownViewer.GetGroupBuffItems then
		local ok, items = pcall(C_CooldownViewer.GetGroupBuffItems)
		if ok and type(items) == "table" then
			for _, item in ipairs(items) do
				if item.isKnown and item.displaySpellID then
					local entry = SpellEntry(item.displaySpellID, true, "group")
					if entry and item.iconID then
						entry.icon = item.iconID
					end
				end
			end
		end
	end

	-- Buffs the Cooldown Manager can track for the class: buffs on you. The
	-- same lists hold the debuffs you put on targets; those are left out.
	local function IsBuffOnSelf(info)
		if info.selfAura then
			return true
		end
		local ok, helpful = pcall(function()
			if C_Spell and C_Spell.IsSpellHarmful and C_Spell.IsSpellHarmful(info.spellID) then
				return false
			end
			return C_Spell and C_Spell.IsSpellHelpful and C_Spell.IsSpellHelpful(info.spellID)
		end)
		return ok and helpful or false
	end
	if C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCategorySet and Enum.CooldownViewerCategory then
		local categories = Enum.CooldownViewerCategory
		for _, category in ipairs({ categories.TrackedBuff, categories.TrackedBar, categories.SpecAgnosticTracked, categories.EquipSlotTracked }) do
			if category then
				local ok, ids = pcall(C_CooldownViewer.GetCooldownViewerCategorySet, category, true)
				if ok and type(ids) == "table" then
					for _, cooldownID in ipairs(ids) do
						local okInfo, info = pcall(C_CooldownViewer.GetCooldownViewerCooldownInfo, cooldownID)
						if okInfo and info and info.isKnown and info.hasAura and not info.isInvisible and info.spellID and IsBuffOnSelf(info) then
							local entry = SpellEntry(info.spellID, false, "cdm")
							if entry then
								for _, linked in ipairs(info.linkedSpellIDs or {}) do
									local name = SpellName(linked)
									if name then
										entry.auraNames[name] = true
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- The seeds: anything above that they describe gets their extra
	-- knowledge (other names, mana); anything missing is added when the
	-- spellbook has the spell.
	for _, seed in ipairs(SEEDS) do
		local auraNames, castNames, known = {}, {}, false
		local auraLines = {}
		for id, text in pairs(seed.lines or {}) do
			local name = SpellName(id)
			if name then
				auraLines[name] = text
			end
		end
		for _, id in ipairs(seed.auras) do
			local name = SpellName(id)
			if name then
				auraNames[name] = true
			end
		end
		for _, id in ipairs(seed.cast) do
			local name = SpellName(id)
			if name and knownSpells[name] then
				castNames[#castNames + 1] = name
			end
		end
		for _, id in ipairs(seed.know) do
			local name = SpellName(id)
			if name and knownSpells[name] then
				known = true
			end
		end
		local matched
		for _, key in ipairs(catalogOrder) do
			local entry = catalog[key]
			for name in pairs(auraNames) do
				if entry.auraNames[name] then
					matched = entry
					break
				end
			end
			if matched then
				break
			end
		end
		if matched then
			for name in pairs(auraNames) do
				matched.auraNames[name] = true
			end
			for name, text in pairs(auraLines) do
				matched.auraLines = matched.auraLines or {}
				matched.auraLines[name] = text
			end
			for _, name in ipairs(castNames) do
				if not tContains(matched.castNames, name) then
					matched.castNames[#matched.castNames + 1] = name
				end
			end
			matched.mana = matched.mana or seed.mana
			matched.pet = matched.pet or seed.pet
			matched.radius = matched.radius or seed.radius
			matched.blessings = matched.blessings or seed.blessings
			matched.seedDefault = seed.default ~= false
			matched.party = matched.party or seed.scope == "party"
		elseif known then
			local firstName = seed.label or SpellName(seed.cast[1]) or SpellName(seed.auras[1])
			AddEntry({
				key = "spell:" .. firstName, name = firstName, icon = SpellIcon(seed.cast[1]), kind = "aura", source = "seed",
				auraNames = auraNames, auraLines = auraLines, castNames = castNames, party = seed.scope == "party", mana = seed.mana,
				pet = seed.pet, radius = seed.radius, unlessNames = {}, seedDefault = seed.default ~= false,
				blessings = seed.blessings,
			})
		end
	end

	-- Flask and elixir buff names, by family.
	wipe(FLASK_NAMES)
	for _, spellID in pairs(FLASKS) do
		local name = SpellName(spellID)
		if name then
			FLASK_NAMES[name] = true
		end
	end
	wipe(ELIXIR_FAMILY_NAMES)
	for _, elixir in pairs(ELIXIRS) do
		local name = SpellName(elixir[1])
		if name then
			ELIXIR_FAMILY_NAMES[elixir[2]] = ELIXIR_FAMILY_NAMES[elixir[2]] or {}
			ELIXIR_FAMILY_NAMES[elixir[2]][name] = true
		end
	end
	wipe(SCROLL_FAMILY_NAMES)
	for _, scroll in pairs(SCROLLS) do
		local name = SpellName(scroll[1])
		if name then
			SCROLL_FAMILY_NAMES[scroll[2]] = SCROLL_FAMILY_NAMES[scroll[2]] or {}
			SCROLL_FAMILY_NAMES[scroll[2]][name] = true
		end
	end
	for blockers, names in pairs({ [SCROLL_BLOCKERS] = SCROLL_BLOCKER_NAMES, [ELIXIR_BLOCKERS] = ELIXIR_BLOCKER_NAMES }) do
		wipe(names)
		for family, spells in pairs(blockers) do
			for _, spellID in ipairs(spells) do
				local name = SpellName(spellID)
				if name then
					names[family] = names[family] or {}
					names[family][name] = true
				end
			end
		end
	end

	-- Everyone: a food buff and the weapon enchants. Eating or drinking
	-- right now excuses the missing food buff.
	local wellFed = SpellName(WELL_FED) or "Well Fed"
	local eating = { [SpellName(FOOD) or "Food"] = true, [SpellName(430) or "Drink"] = true }
	for _, spellID in ipairs(EATING_SPELLS) do
		local name = SpellName(spellID)
		if name then
			eating[name] = true
		end
	end
	AddEntry({
		key = "food", name = wellFed, icon = SpellIcon(WELL_FED), kind = "food", source = "extra",
		auraNames = { [wellFed] = true }, castNames = {}, party = false, unlessNames = eating, seedDefault = true,
	})
	local function WeaponIcon(slot)
		local ok, icon = pcall(GetInventoryItemTexture, "player", slot)
		if ok and icon then
			return icon
		end
		local okItem, itemIcon = pcall(function()
			return C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(2862)
		end)
		return okItem and itemIcon or QUESTION_MARK
	end
	AddEntry({
		key = "flask", name = "Flask", icon = SpellIcon(17626), kind = "flask", source = "extra",
		auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
	})
	AddEntry({
		key = "elixir", name = "Elixirs", icon = SpellIcon(17538), kind = "elixir", source = "extra",
		auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
	})
	AddEntry({
		key = "scroll", name = "Scrolls", icon = SpellIcon(8099), kind = "scroll", source = "extra",
		auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
	})
	AddEntry({
		key = "weapon", name = "Weapon enchant", icon = WeaponIcon(MAIN_HAND), kind = "weapon", source = "extra",
		auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
	})
	AddEntry({
		key = "offhand", name = "Off-hand enchant", icon = WeaponIcon(OFF_HAND), kind = "offhand", source = "extra",
		auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
	})
	-- A shaman's imbue on the main hand: there once an imbue is known.
	for _, id in ipairs(IMBUES) do
		local name = SpellName(id)
		if name and knownSpells[name] then
			AddEntry({
				key = "imbue", name = "Weapon imbue", icon = SpellIcon(id), kind = "imbue", source = "extra",
				auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
			})
			break
		end
	end
	-- A warlock's spellstone or firestone on the main hand: there once the
	-- spell that makes one is known, and named after the stones that can be
	-- made. It is an imbue like a shaman's, and watched the same way.
	local stoneLabels, stoneIcon = {}, nil
	for _, stones in ipairs(WARLOCK_STONES) do
		for _, stone in ipairs(stones) do
			local name = SpellName(stone[1])
			if name and knownSpells[name] then
				stoneLabels[#stoneLabels + 1] = stones.label
				stoneIcon = stoneIcon or SpellIcon(stone[1])
				break
			end
		end
	end
	if #stoneLabels > 0 then
		AddEntry({
			key = "imbue", name = table.concat(stoneLabels, " or "), icon = stoneIcon, kind = "imbue", source = "extra",
			auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
		})
	end
	-- A hunter's pet wants feeding: there once Feed Pet is known. The pet
	-- is left alone while it is still chewing (Feed Pet Effect).
	local feedPet = SpellName(FEED_PET)
	if feedPet and knownSpells[feedPet] then
		local chewing = {}
		local effect = SpellName(FEED_PET_EFFECT)
		if effect then
			chewing[effect] = true
		end
		AddEntry({
			key = "pet", name = feedPet, icon = SpellIcon(FEED_PET), kind = "pet", source = "extra",
			auraNames = {}, castNames = {}, party = false, unlessNames = chewing, seedDefault = true, feedSpell = feedPet,
		})
	end
	-- A warlock's soulstone on someone in the group: there once Create
	-- Soulstone is known. Watched on the party by default: the stone is for
	-- whoever needs it most, not only for you.
	for _, stone in ipairs(SOULSTONES) do
		local name = SpellName(stone[1])
		if name and knownSpells[name] then
			local auraNames = {}
			for _, id in ipairs(SOULSTONE_AURAS) do
				local auraName = SpellName(id)
				if auraName then
					auraNames[auraName] = true
				end
			end
			AddEntry({
				key = "soulstone", name = SpellName(SOULSTONE_AURAS[1]) or "Soulstone", icon = SpellIcon(stone[1]), kind = "soulstone", source = "extra",
				auraNames = auraNames, castNames = {}, party = true, unlessNames = {}, seedDefault = true,
			})
			break
		end
	end
	-- Tracking on the minimap: there once the character has Find Herbs or Find Minerals.
	local tracking = TrackingSpells()
	if #tracking > 0 then
		AddEntry({
			key = "tracking", name = "Tracking", icon = tracking[1].icon or QUESTION_MARK, kind = "tracking", source = "extra",
			auraNames = {}, castNames = {}, party = false, unlessNames = {}, seedDefault = true,
		})
	end
end

-- A new character starts with the class buffs this file knows, food and
-- the weapon enchants.
-- Each default is offered once per character: added the first time it is
-- seen, and left alone afterwards, so removing one sticks.
local function SeedChoices()
	if not cdb.offered then
		cdb.offered = {}
		if cdb.seeded then
			-- Seeded by an earlier version: count everything it had as
			-- offered, except the entries added since.
			for _, key in ipairs(catalogOrder) do
				if key ~= "flask" and key ~= "elixir" and key ~= "pet" and key ~= "scroll" and key ~= "tracking" and key ~= "imbue" and key ~= "soulstone" then
					cdb.offered[key] = true
				end
			end
		end
	end
	cdb.seeded = true
	for _, key in ipairs(catalogOrder) do
		local entry = catalog[key]
		if entry.seedDefault and not cdb.offered[key] then
			cdb.offered[key] = true
			cdb.nag[key] = { party = entry.party }
		end
	end
end


-- Where a watched buff matters: everywhere, in instances (dungeons and
-- raids), or in raids only. A choice without a tier is from before tiers
-- and counts as "always".
local TIERS = {
	{ key = "always", label = "Always", help = "watched everywhere" },
	{ key = "dungeon", label = "Dungeons", help = "watched in dungeons and raids" },
	{ key = "raid", label = "Raids", help = "watched in raids" },
}
local TIER_INDEX = { always = 1, dungeon = 2, raid = 3 }
local function TierOf(choice)
	return (choice and TIER_INDEX[choice.tier]) and choice.tier or "always"
end
local function TierLabel(tier)
	return TIERS[TIER_INDEX[tier] or 1].label
end
local function TierActive(tier)
	if tier == "always" or not TIER_INDEX[tier] then
		return true
	end
	local ok, _, instanceType = pcall(IsInInstance)
	if not ok then
		return true
	end
	if tier == "raid" then
		return instanceType == "raid"
	end
	return instanceType == "party" or instanceType == "raid"
end

------------------------------------------------------------------------------
-- Looking at units
------------------------------------------------------------------------------

-- Seconds before the end at which a buff of this duration counts as
-- running out.
local function SoonFor(duration)
	if not duration or duration <= 0 then
		return db.soonMax
	end
	return math.max(db.soonMin, math.min(db.soonMax, duration * db.soonShare))
end

-- Whether the tooltip of a unit's index-th helpful aura has a line holding
-- the text (plain, not a pattern). Unreadable or secret text counts as no.
local function TooltipShows(unit, index, text)
	if not (text and C_TooltipInfo and C_TooltipInfo.GetUnitAura) then
		return false
	end
	local ok, data = pcall(C_TooltipInfo.GetUnitAura, unit, index, "HELPFUL")
	if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
		return false
	end
	for _, line in ipairs(data.lines) do
		local left = line.leftText
		if type(left) == "string" and not IsSecret(left) and left:find(text, 1, true) then
			return true
		end
	end
	return false
end

-- Whether a unit has one of the named buffs with enough time left; nil when
-- the game would not let us look. "soon" true applies the running-out
-- margin; false or 0 accepts any time left. The second value says whether
-- the buff is there at all, so a running-out buff can be told from none.
-- "lines" (aura name -> text) also accepts those auras when their tooltip
-- shows the text.
local function UnitHas(unit, names, soon, lines)
	if not next(names) then
		return false, false
	end
	local found, present = false, false
	local bestEnd, bestDuration -- of the matching buff with the most time left
	local function Note(left, expirationTime, duration)
		if left ~= math.huge and (not bestEnd or expirationTime > bestEnd) then
			bestEnd, bestDuration = expirationTime, duration
		end
	end
	local ok = pcall(function()
		local now = GetTime()
		if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
			for i = 1, 80 do
				local aura = C_UnitAuras.GetAuraDataByIndex(unit, i, "HELPFUL")
				if not aura then
					break
				end
				if names[aura.name] or TooltipShows(unit, i, lines and lines[aura.name]) then
					present = true
					local left = aura.expirationTime and aura.expirationTime > 0 and (aura.expirationTime - now) or math.huge
					Note(left, aura.expirationTime, aura.duration)
					local margin = (soon and soon ~= 0) and SoonFor(aura.duration) or 0
					if left > margin then
						found = true
						return
					end
				end
			end
		else
			for i = 1, 80 do
				local name, _, _, _, duration, expirationTime = UnitBuff(unit, i, "HELPFUL")
				if not name then
					break
				end
				if names[name] or TooltipShows(unit, i, lines and lines[name]) then
					present = true
					local left = expirationTime and expirationTime > 0 and (expirationTime - now) or math.huge
					Note(left, expirationTime, duration)
					local margin = (soon and soon ~= 0) and SoonFor(duration) or 0
					if left > margin then
						found = true
						return
					end
				end
			end
		end
	end)
	if not ok then
		return nil
	end
	return found, present, bestEnd, bestDuration
end

-- A live pet of the player's is out.
local function PetOut()
	local ok, out = pcall(function()
		return UnitExists("pet") and not UnitIsDeadOrGhost("pet")
	end)
	return ok and out
end

local function UnitUsable(unit)
	if unit == "player" then
		return true
	end
	local ok, usable = pcall(function()
		return UnitExists(unit) and UnitIsPlayer(unit) and UnitIsConnected(unit) and not UnitIsDeadOrGhost(unit)
	end)
	return ok and usable
end

-- One question to the game, nil when it will not answer: an error, or a
-- secret value, which cannot be tested.
local function Ask(fn, ...)
	local ok, first, second = pcall(fn, ...)
	if ok and not IsSecret(first) and not IsSecret(second) then
		return first, second
	end
end

local FOLLOW_DISTANCE = 4 -- CheckInteractDistance: within 28 yards

-- Whether a party member is close enough to be buffed with a spell. Far
-- ones are not nagged about: nothing can be done for them from here, and
-- the ticker brings them back once they come close. Asked of the spell
-- itself. A spell without a range (Battle Shout, cast around yourself)
-- cannot be asked: there the distance decides, against the buff's radius
-- when that is known, else against the follow distance. UnitInRange is
-- no help, its answer is secret. Only a yes counts: when the game will
-- not say, far it is.
local function UnitNear(unit, spellName, radius)
	if unit == "player" then
		return true
	end
	if spellName then
		local inRange
		if C_Spell and C_Spell.IsSpellInRange then
			inRange = Ask(C_Spell.IsSpellInRange, spellName, unit)
		elseif IsSpellInRange then
			inRange = Ask(IsSpellInRange, spellName, unit)
			if inRange ~= nil then
				inRange = inRange == 1 or inRange == true
			end
		end
		if inRange ~= nil then
			return inRange
		end
	end
	if radius and UnitDistanceSquared then
		local distance, checked = Ask(UnitDistanceSquared, unit)
		if checked and type(distance) == "number" then
			return distance <= radius * radius
		end
	end
	if CheckInteractDistance then
		return Ask(CheckInteractDistance, unit, FOLLOW_DISTANCE) == true
	end
	return false
end

local function UnitHasMana(unit)
	local ok, mana = pcall(function()
		return UnitPowerType(unit) == (Enum.PowerType and Enum.PowerType.Mana or 0)
	end)
	return ok and mana
end

local function ShortName(unit)
	if unit == "player" then
		return "you"
	end
	local ok, name = pcall(function()
		local name = UnitName(unit)
		local _, class = UnitClass(unit)
		local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
		if color then
			return ("|c%s%s|r"):format(color.colorStr or "ffffffff", name)
		end
		return name
	end)
	return ok and name or unit
end

-- Whether the weapon in a slot carries an enchant of the kind, and the
-- milliseconds it has left. Without the newer C_Item call there is only
-- the old one, which knows one enchant per hand: either kind then counts
-- as that one, as before the two were told apart.
local function WeaponEnchant(slot, enchantType)
	if C_Item and C_Item.GetWeaponEnchantInfo then
		for _, enchant in ipairs(C_Item.GetWeaponEnchantInfo(WEAPON_SLOT[slot])) do
			if enchant.enchantType == enchantType and enchant.hasEnchant then
				return true, enchant.timeLeft
			end
		end
		return false
	end
	local hasMain, mainExpires, _, _, hasOff, offExpires = GetWeaponEnchantInfo()
	if slot == MAIN_HAND then
		return hasMain, mainExpires
	end
	return hasOff, offExpires
end

-- A weapon (not a fishing pole) in the slot without an enchant of the kind.
local function WeaponMissing(slot, enchantType)
	local itemID = GetInventoryItemID("player", slot)
	if not itemID or IsSecret(itemID) then
		return false
	end
	local getInfo = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	local _, _, _, _, _, classID, subclassID = getInfo(itemID)
	if classID ~= WEAPON or subclassID == FISHING_POLE then
		return false
	end
	local ok, has, expires = pcall(WeaponEnchant, slot, enchantType)
	if not ok or IsSecret(has) or IsSecret(expires) then
		return false
	end
	if not has then
		return true, false
	end
	local low = expires ~= nil and expires > 0 and expires / 1000 <= db.soonMax
	return low, low, low and (GetTime() + expires / 1000) or nil -- missing; running out rather than absent; when it ends
end

local function ItemLook(itemID)
	local okIcon, icon = pcall(function()
		return C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID)
	end)
	local okName, name = pcall(function()
		return C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo(itemID) or GetItemInfo and GetItemInfo(itemID)
	end)
	return okIcon and icon or nil, okName and name or ("item " .. itemID)
end

-- An item the character is too low to use is no fix: a level 1 with both
-- Rough and Coarse Sharpening Stones can only apply the Rough one. The
-- required level is the game's (the fifth value of GetItemInfo); an item
-- the client has no data for yet is taken as usable.
local function TooHigh(itemID)
	local ok, _, _, _, _, minLevel = pcall(function()
		return (C_Item and C_Item.GetItemInfo or GetItemInfo)(itemID)
	end)
	if not ok or type(minLevel) ~= "number" or IsSecret(minLevel) then
		return false
	end
	local level = UnitLevel("player")
	return type(level) == "number" and not IsSecret(level) and minLevel > level
end

-- The item's level (the fourth value of GetItemInfo), 0 while the client
-- has no data for it.
local function ItemLevel(itemID)
	local ok, _, _, _, level = pcall(function()
		return (C_Item and C_Item.GetItemInfo or GetItemInfo)(itemID)
	end)
	if not ok or type(level) ~= "number" or IsSecret(level) then
		return 0
	end
	return level
end

-- Puts candidates in order of item level, highest first: the game gives
-- the stronger food the higher level. Equal levels keep their bag order.
local function ByItemLevel(list)
	for i, candidate in ipairs(list) do
		candidate.level, candidate.order = ItemLevel(candidate.value), i
	end
	table.sort(list, function(a, b)
		if a.level ~= b.level then
			return a.level > b.level
		end
		return a.order < b.order
	end)
	return list
end

-- Calls fn(itemID) for every item in the bags, until it returns true.
local function EachBagItem(fn)
	local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local itemAt = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
	if not (numSlots and itemAt) then
		return
	end
	for bag = 0, NUM_BAGS do
		for bagSlot = 1, numSlots(bag) or 0 do
			local itemID = itemAt(bag, bagSlot)
			if itemID and not IsSecret(itemID) and fn(itemID) then
				return
			end
		end
	end
end

-- A warlock's stones for the main hand, added to the list: for each kind
-- whose Create spell is known, the strongest one in the bags, or that
-- spell when there is none. Stones at hand come first, so that without a
-- choice made no Soul Shard is spent while a stone lies in the bags.
local function AddStoneCandidates(list)
	local inBags
	local creates = {}
	for _, stones in ipairs(WARLOCK_STONES) do
		local create
		for _, stone in ipairs(stones) do
			local name = SpellName(stone[1])
			if name and knownSpells[name] then
				create = { name = name, icon = SpellIcon(stone[1]) }
				break
			end
		end
		if create then
			if not inBags then
				inBags = {}
				EachBagItem(function(itemID)
					inBags[itemID] = true
				end)
			end
			local held
			for _, stone in ipairs(stones) do
				if inBags[stone[2]] then
					held = stone[2]
					break
				end
			end
			if held then
				local icon, name = ItemLook(held)
				list[#list + 1] = { kind = "item", value = held, icon = icon, text = name, slot = MAIN_HAND, pick = stones.pick }
			else
				-- Not usable without being short of mana: no Soul Shard.
				-- Shown greyed and quiet, like a spell there is no mana for.
				local okUsable, usable, short = pcall(C_Spell.IsSpellUsable, create.name)
				local noShard = okUsable and not IsSecret(usable) and not IsSecret(short) and usable == false and short == false
				local state = stones.label .. ", none in the bags"
				creates[#creates + 1] = { kind = "spell", value = create.name, icon = create.icon, text = create.name, pick = stones.pick,
					state = noShard and (state .. ", no Soul Shard") or state, quiet = noShard }
			end
		end
	end
	for _, candidate in ipairs(creates) do
		list[#list + 1] = candidate
	end
	return list
end

-- What puts an imbue on the main hand: the imbue spells a shaman knows, in
-- order of preference, or a warlock's stones.
local function ImbueCandidates()
	local list = {}
	for _, id in ipairs(IMBUES) do
		local name = SpellName(id)
		if name and knownSpells[name] then
			list[#list + 1] = { kind = "spell", value = name, icon = SpellIcon(id), text = name, slot = MAIN_HAND }
		end
	end
	return AddStoneCandidates(list)
end

-- What could go on the weapon in a slot: an item in the bags that fits
-- the weapon's type. Nothing to apply means nothing to nag about.
local function WeaponCandidates(slot)
	local list = {}
	local itemID = GetInventoryItemID("player", slot)
	if not itemID or IsSecret(itemID) then
		return list
	end
	local getInfo = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	local _, _, _, _, _, _, subclassID = getInfo(itemID)
	if not subclassID or IsSecret(subclassID) then
		return list
	end
	local bitOf = bit.lshift(1, subclassID)
	local seen = {}
	EachBagItem(function(bagItem)
		local mask = WEAPON_ITEMS[bagItem]
		if mask and not seen[bagItem] and (mask == 0 or bit.band(mask, bitOf) ~= 0) and not TooHigh(bagItem) then
			seen[bagItem] = true
			local icon, name = ItemLook(bagItem)
			list[#list + 1] = { kind = "item", value = bagItem, icon = icon, text = name, slot = slot }
		end
	end)
	return list
end

-- Well Fed missing, not eating, and food that gives it in the bags.
-- Remember when an entry's running-out buff ends, for the countdown.
local function NoteEnd(entry, endTime, duration)
	if endTime and (not entry.endsAt or endTime < entry.endsAt) then
		entry.endsAt, entry.endDuration = endTime, duration
	end
end

local function FoodCandidates(entry)
	local list = {}
	local enough, present, endTime, duration = UnitHas("player", entry.auraNames, true)
	entry.expiring = present and not enough
	NoteEnd(entry, endTime, duration)
	if enough ~= false or UnitHas("player", entry.unlessNames, 0) ~= false then
		return list
	end
	local seen = {}
	EachBagItem(function(itemID)
		if FOODS[itemID] and not seen[itemID] and not TooHigh(itemID) then
			seen[itemID] = true
			local icon, name = ItemLook(itemID)
			list[#list + 1] = { kind = "item", value = itemID, icon = icon, text = name, eat = true }
		end
	end)
	return ByItemLevel(list)
end

-- A hunter pet that is not as happy as wanted, and food in the bags that
-- it eats: the fix to feed it. The game says what the pet eats, diet and
-- level both.
local function PetCandidates(entry)
	local list = {}
	entry.expiring = false
	local ok, happiness, petName = pcall(function()
		local hasUI, isHunterPet = HasPetUI()
		if not (hasUI and isHunterPet) or not UnitExists("pet") or UnitIsDeadOrGhost("pet") then
			return nil
		end
		local level = C_PetInfo and C_PetInfo.GetPetHappiness and C_PetInfo.GetPetHappiness()
		if IsSecret(level) then
			return nil
		end
		return level, UnitName("pet")
	end)
	if not ok or not happiness or happiness >= PET_HAPPY then
		return list
	end
	if UnitHas("pet", entry.unlessNames, 0) ~= false then
		return list
	end
	-- Content, when only Unhappy is worth the sound: shown, but quietly.
	entry.expiring = db.petNag == "content" and happiness == PET_HAPPY - 1
	local state = ("%s is %s"):format(petName or "Pet", _G["PET_HAPPINESS" .. happiness] or "hungry")
	local canEat = C_PetInfo and C_PetInfo.CanPetEatItem
	if not canEat then
		return list
	end
	local seen = {}
	EachBagItem(function(itemID)
		if not seen[itemID] then
			seen[itemID] = true
			local okEat, eats = pcall(canEat, itemID)
			if okEat and eats then
				local icon, name = ItemLook(itemID)
				list[#list + 1] = { kind = "item", value = itemID, icon = icon, text = name, feed = entry.feedSpell, state = state }
			end
		end
	end)
	return list
end

-- No flask up (or nearly out) and one in the bags: the fix to drink.
local function FlaskCandidates(entry)
	local list = {}
	local enough, present, endTime, duration = UnitHas("player", FLASK_NAMES, true)
	entry.expiring = present and not enough
	NoteEnd(entry, endTime, duration)
	if enough ~= false then
		return list
	end
	local seen = {}
	EachBagItem(function(itemID)
		if FLASKS[itemID] and not seen[itemID] and not TooHigh(itemID) then
			seen[itemID] = true
			local icon, name = ItemLook(itemID)
			list[#list + 1] = { kind = "item", value = itemID, icon = icon, text = name }
		end
	end)
	return list
end

-- Elixir families in the bags whose buff is not up: the first to drink,
-- and how many there are.
-- Items in families (elixirs, scrolls): one candidate per family whose
-- buff is missing or running out, in bag order. A family with a blocking
-- buff up (a totem in a scroll's slot) is left alone.
local function FamilyCandidates(entry, items, familyNames, blockerNames, mark, fits)
	local list, families = {}, {}
	local allExpiring = true
	EachBagItem(function(itemID)
		local item = items[itemID]
		if item and not families[item[2]] and not TooHigh(itemID) and (not fits or fits[item[2]]) then
			local names = familyNames[item[2]]
			local blockers = blockerNames and blockerNames[item[2]]
			if blockers and UnitHas("player", blockers, 0) ~= false then
				names = nil
			end
			local enough, present, endTime, duration = UnitHas("player", names or {}, true)
			if names and enough == false then
				allExpiring = allExpiring and present
				if present then
					NoteEnd(entry, endTime, duration)
				end
				families[item[2]] = true
				local icon, name = ItemLook(itemID)
				local candidate = { kind = "item", value = itemID, icon = icon, text = name }
				if mark then
					candidate[mark] = true
				end
				list[#list + 1] = candidate
			end
		end
	end)
	entry.expiring = #list > 0 and allExpiring
	return list
end

-- No tracking spell on: the ones that could be turned on.
local function TrackingCandidates(entry)
	entry.expiring = false
	local list, active = TrackingSpells()
	if active then
		return {}
	end
	return list
end

local function ElixirCandidates(entry)
	return FamilyCandidates(entry, ELIXIRS, ELIXIR_FAMILY_NAMES, ELIXIR_BLOCKER_NAMES)
end

-- Your role for scrolls: the one you were given in your group, else the
-- one ticked in the group finder (tank before healer before damage), else
-- damage; only roles your class can fill count.
local function ScrollRole(roles)
	local ok, assigned = pcall(UnitGroupRolesAssigned, "player")
	if ok and type(assigned) == "string" and not IsSecret(assigned) and roles[assigned] then
		return assigned
	end
	local finder = C_LFGListRoles and C_LFGListRoles.GetRoles
	local okRoles, picked = false, nil
	if finder then
		okRoles, picked = pcall(finder)
	end
	if okRoles and type(picked) == "table" then
		local flags = { TANK = picked.tank, HEALER = picked.healer, DAMAGER = picked.dps }
		for _, role in ipairs(ROLE_ORDER) do
			if flags[role] and roles[role] then
				return role
			end
		end
	end
	return roles.DAMAGER and "DAMAGER" or next(roles)
end

-- Your talent points in each of the class's three old trees, or nil when
-- the game will not say. Counted from the active config's nodes by their
-- place (see SCROLL_SPLIT); seen in game 2026-12-06 on a warlock: 1 26 0.
-- Kept until talents or spells change.
local function TalentPoints()
	if talentPoints == nil then
		talentPoints = false
		pcall(function()
			local config = C_ClassTalents.GetActiveConfigID()
			local points = { 0, 0, 0 }
			for _, treeID in ipairs(C_Traits.GetConfigInfo(config).treeIDs) do
				for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
					local node = C_Traits.GetNodeInfo(config, nodeID)
					local x, ranks = node and node.posX, node and node.ranksPurchased
					if type(x) == "number" and type(ranks) == "number" and not IsSecret(x) and not IsSecret(ranks) then
						local band = x < 4000 and 1 or x < 8000 and 2 or 3
						points[band] = points[band] + ranks
					end
				end
			end
			talentPoints = points
		end)
	end
	return talentPoints or nil
end

-- The list for a role: a damage role narrowed by talents (SCROLL_SPLIT).
local function ScrollFamilies(class, roles, role)
	local split = role == "DAMAGER" and SCROLL_SPLIT[class]
	local points = split and TalentPoints()
	if points then
		if points[split.melee] > points[split.other] then
			return split.MELEE
		elseif points[split.other] > points[split.melee] then
			return split.OTHER
		end
	end
	return roles[role]
end

-- The scroll families that fit your class and role (family -> true), or
-- nil for a class not in the table: then every scroll does.
local function ScrollFits()
	local _, class = UnitClass("player")
	local roles = class and SCROLL_FIT[class]
	if not roles then
		return nil
	end
	local fits = {}
	for family in pairs(SCROLL_ANY) do
		fits[family] = true
	end
	if SCROLL_MANA[class] then
		fits.Intellect = true
	end
	for _, family in ipairs(ScrollFamilies(class, roles, ScrollRole(roles)) or {}) do
		fits[family] = true
	end
	return fits
end

local function ScrollCandidates(entry)
	return FamilyCandidates(entry, SCROLLS, SCROLL_FAMILY_NAMES, SCROLL_BLOCKER_NAMES, "read", ScrollFits())
end

-- The group to look at for a buff one member's worth is enough for: the
-- raid in a raid, else the party, or only you when the party is not
-- watched.
local function GroupUnits(party)
	if not party then
		return { "player" }
	end
	if IsInRaid and IsInRaid() then
		local units = {}
		local count = GetNumGroupMembers and GetNumGroupMembers() or 0
		for i = 1, (type(count) == "number" and not IsSecret(count)) and count or 0 do
			units[#units + 1] = "raid" .. i
		end
		return #units > 0 and units or { "player" }
	end
	return PARTY_UNITS
end

-- An item's running cooldown: its start and duration, or nil when it is
-- ready or the game will not say. The global cooldown (1.5 s or less)
-- does not count.
local function ItemCooldown(itemID)
	local getCooldown = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
	if not getCooldown then
		return nil
	end
	local ok, start, duration = pcall(getCooldown, itemID)
	if not ok or IsSecret(start) or IsSecret(duration) or type(start) ~= "number" or type(duration) ~= "number" then
		return nil
	end
	if start <= 0 or duration <= 1.5 or start + duration <= GetTime() then
		return nil
	end
	return start, duration
end

-- Seconds left on an item's cooldown, 0 when ready or when the game will
-- not say.
local function ItemCooldownLeft(itemID)
	local start, duration = ItemCooldown(itemID)
	return start and math.max(0, start + duration - GetTime()) or 0
end

-- Flasks and elixirs share one item cooldown (3 s, category 2593 in the
-- game's ItemEffect table). After one drink the next one's button shows
-- with that cooldown's swipe, dimmed and silent, until it can be drunk.
local function FixCooldown(entry)
	if not (entry.fix and entry.fix.kind == "item" and (entry.kind == "flask" or entry.kind == "elixir")) then
		return nil
	end
	return ItemCooldown(entry.fix.value)
end

-- Who the soulstone goes on: a healing class with the healer role, else a
-- healing class, else you. The role only counts on a class that can heal,
-- so a warrior set to healer gets nothing from it. Only those alive,
-- online and within the item's reach.
local function SoulstoneTarget(units)
	local best, bestRank
	for _, unit in ipairs(units) do
		if UnitUsable(unit) and UnitNear(unit, nil, SOULSTONE_RANGE) then
			local _, class = Ask(UnitClass, unit)
			local rank = class and HEALER_CLASSES[class]
			if rank then
				local role = UnitGroupRolesAssigned and Ask(UnitGroupRolesAssigned, unit)
				if role == "HEALER" then
					rank = 0
				end
			elseif UnitIsUnit("player", unit) then
				rank = 9
			end
			if rank and (not bestRank or rank < bestRank) then
				best, bestRank = unit, rank
			end
		end
	end
	return best or "player"
end

-- No soulstone on anyone in the group (or the only one running out): the
-- stone in the bags to put on someone, or Create Soulstone when there is
-- none. Anyone's soulstone counts, so of two warlocks only one has to
-- give one. While the stone's cooldown runs there is nothing to do.
local function SoulstoneCandidates(entry, choice)
	entry.expiring = false
	local units = GroupUnits(choice.party and db.party)
	local anyExpiring = false
	for _, unit in ipairs(units) do
		local exists = unit == "player" or Ask(UnitExists, unit)
		if exists then
			local has, present, endTime, duration = UnitHas(unit, entry.auraNames, true)
			if has then
				return {}
			elseif present then
				anyExpiring = true
				NoteEnd(entry, endTime, duration)
			end
		end
	end
	entry.expiring = anyExpiring
	local inBags = {}
	EachBagItem(function(itemID)
		inBags[itemID] = true
	end)
	local createName
	for _, stone in ipairs(SOULSTONES) do
		local spell, item = stone[1], stone[2]
		if ItemCooldownLeft(item) > 0 then
			return {}
		end
		if inBags[item] then
			local target = SoulstoneTarget(units)
			local icon, name = ItemLook(item)
			return { { kind = "item", value = item, icon = icon, text = name, target = target,
				state = anyExpiring and "Soulstone running out" or "No soulstone on anyone" } }
		end
		local name = SpellName(spell)
		if not createName and name and knownSpells[name] then
			createName = { name = name, icon = SpellIcon(spell) }
		end
	end
	if createName then
		-- Not usable without being short of mana: no Soul Shard. Shown
		-- greyed and quiet, like a spell there is no mana for.
		local okUsable, usable, short = pcall(C_Spell.IsSpellUsable, createName.name)
		local noShard = okUsable and not IsSecret(usable) and not IsSecret(short) and usable == false and short == false
		local state = anyExpiring and "Soulstone running out, none in the bags" or "No soulstone on anyone, none in the bags"
		return { { kind = "spell", value = createName.name, icon = createName.icon, text = createName.name,
			state = noShard and (state .. ", no Soul Shard") or state, quiet = noShard } }
	end
	return {}
end

-- The candidate to act on: the one the player picked for this entry by
-- right-clicking, when it is at hand, otherwise the first. A pick is
-- remembered by the candidate's value, or by its "pick" where the value
-- changes with what is in the bags (a warlock's stone, or the spell that
-- makes it).
local function Pick(entry, list)
	entry.candidates = list
	if #list == 0 then
		return nil, 0
	end
	local want = cdb.prefer[entry.key]
	for i, candidate in ipairs(list) do
		if (candidate.pick or candidate.value) == want then
			return candidate, i
		end
	end
	return list[1], 1
end

-- Right-click: the next candidate becomes the preferred one.
local function CycleCandidate(entry)
	local list = entry.candidates
	if not list or #list < 2 then
		return
	end
	local index = entry.fixIndex or 1
	local nextCandidate = list[index % #list + 1]
	cdb.prefer[entry.key] = nextCandidate.pick or nextCandidate.value
end

-- Moments when buffs are nobody's concern.
local function Idle()
	local ok, idle = pcall(function()
		return UnitIsDeadOrGhost("player") or (IsResting and IsResting()) or (IsMounted and IsMounted()) or UnitOnTaxi("player")
	end)
	return ok and idle
end

------------------------------------------------------------------------------
-- The sound
------------------------------------------------------------------------------

local function Ping()
	if not nagging then
		return
	end
	PlaySound(SOUNDKIT and SOUNDKIT.MAP_PING or 3175)
	C_Timer.After(db.pingGap, Ping)
end

local function StartNag()
	if nagging then
		return
	end
	nagging = true
	Ping()
end

local function StopNag()
	nagging = false
end

------------------------------------------------------------------------------
-- Icons in the Cooldown Manager's style
------------------------------------------------------------------------------

local function HasAtlas(name)
	local ok, info = pcall(function()
		return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	end)
	return ok and info ~= nil
end

-- The Cooldown Manager's own icon dressing: its rounded mask and border
-- overlay, uncropped, as in CooldownViewerBuffIconItemTemplate. A plain
-- dark edge stands in on a client without those atlases.
-- The border ring's reach past the icon, per icon size, as the Cooldown
-- Manager sets it for its three sizes.
local OVERLAY_REACH = { [50] = { 9, 8 }, [40] = { 8, 7 }, [30] = { 6, 5 } }

local function StyleIcon(button, size)
	size = size or ICON
	button:SetSize(size, size)
	local reach = OVERLAY_REACH[size] or { size * 0.2, size * 0.2 - 1 }
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", -ICON_OUTSET, ICON_OUTSET)
	icon:SetPoint("BOTTOMRIGHT", ICON_OUTSET, -ICON_OUTSET)
	button.Icon = icon
	if HasAtlas("UI-HUD-CoolDownManager-Mask") and HasAtlas("UI-HUD-CoolDownManager-IconOverlay") then
		local mask = button:CreateMaskTexture()
		mask:SetAtlas("UI-HUD-CoolDownManager-Mask")
		mask:SetPoint("TOPLEFT", -ICON_OUTSET, ICON_OUTSET)
		mask:SetPoint("BOTTOMRIGHT", ICON_OUTSET, -ICON_OUTSET)
		icon:AddMaskTexture(mask)
		local overlay = button:CreateTexture(nil, "OVERLAY")
		overlay:SetAtlas("UI-HUD-CoolDownManager-IconOverlay")
		overlay:SetPoint("TOPLEFT", -reach[1], reach[2])
		overlay:SetPoint("BOTTOMRIGHT", reach[1], -reach[2])
	else
		local edge = button:CreateTexture(nil, "BACKGROUND")
		edge:SetColorTexture(0, 0, 0, 0.9)
		edge:SetPoint("TOPLEFT", -1.5, 1.5)
		edge:SetPoint("BOTTOMRIGHT", 1.5, -1.5)
	end
	local count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	count:SetPoint("BOTTOMRIGHT", -2, 2)
	button.Count = count
	local party = button:CreateTexture(nil, "OVERLAY", nil, 2)
	party:SetSize(16, 16)
	party:SetPoint("TOPLEFT", -4, 4)
	if not pcall(party.SetAtlas, party, "socialqueuing-icon-group") then
		party:SetTexture("Interface\\FriendsFrame\\UI-Toast-FriendOnlineIcon")
	end
	party:Hide()
	button.Party = party
end

-- A soft pulsing glow around a bar icon, to catch the eye.

-- The Cooldown Manager's own effects, made from its templates: the
-- "visual alert" flash or marching ants (in the game's five colours) for
-- a missing buff, and its pandemic border for one that is running out.
local GLOW_TEMPLATES = {
	flash = { gold = "VisualAlertFlashBaseTemplate", cyan = "VisualAlertFlashCyanTemplate", red = "VisualAlertFlashRedTemplate",
		green = "VisualAlertFlashGreenTemplate", blue = "VisualAlertFlashBlueTemplate" },
	ants = { gold = "VisualAlertMarchingAntsBaseTemplate", cyan = "VisualAlertMarchingAntsCyanTemplate", red = "VisualAlertMarchingAntsRedTemplate",
		green = "VisualAlertMarchingAntsGreenTemplate", blue = "VisualAlertMarchingAntsBlueTemplate" },
}
local PANDEMIC_TEMPLATE = "CooldownPandemicFXTemplate"

local function GlowFrame(button, template)
	button.glows = button.glows or {}
	local frame = button.glows[template]
	if frame == nil then
		local ok, made = pcall(CreateFrame, "Frame", nil, button, template)
		if ok and made then
			frame = made
			if template == PANDEMIC_TEMPLATE then
				frame:SetPoint("TOPLEFT", button, "TOPLEFT", -6, 6)
				frame:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 6, -6)
			else
				-- Alerts normally live for two seconds and hand themselves
				-- back to the game's manager; ours stay as long as shown.
				if frame.SetManualRelease then
					frame:SetManualRelease(true)
				end
				frame:SetScript("OnUpdate", nil)
				-- The Cooldown Manager hangs these at -8,8 / 9,-9, half a
				-- pixel off centre; the art is symmetric, so centre it.
				frame:SetPoint("TOPLEFT", button, "TOPLEFT", -8, 8)
				frame:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 8, -8)
			end
			frame:SetFrameLevel(button:GetFrameLevel() + 2)
			frame:Hide()
		else
			frame = false
		end
		button.glows[template] = frame
	end
	return frame or nil
end

-- state: "missing", "expiring" or nil.
local function ShowGlow(button, state)
	local want
	if state == "expiring" and db.expiringGlow then
		want = PANDEMIC_TEMPLATE
	elseif state and db.glow ~= "off" then
		local styles = GLOW_TEMPLATES[db.glow] or GLOW_TEMPLATES.flash
		want = styles[db.glowColor] or styles.gold
	end
	for template, frame in pairs(button.glows or {}) do
		if frame and template ~= want then
			frame:Hide()
		end
	end
	if want then
		local frame = GlowFrame(button, want)
		if frame then
			frame:Show()
		end
	end
end

------------------------------------------------------------------------------
-- The bar
------------------------------------------------------------------------------

local bar = CreateFrame("Frame", "BuffNagBar", UIParent)
bar:SetSize(ICON, ICON)
bar:SetMovable(true)
if ForeverSnap then ForeverSnap.Register(bar) end -- snaps to the screen and our other frames
bar:SetClampedToScreen(true)
bar:Hide()

-- The bar is moved by its label only, never by the icons: a click on a
-- secure icon that moved the mouse a little turned into a drag, and the
-- icons then took no clicks until a reload or a zone change (seen in
-- game, 2026-12-11; the drag as the cause is the user's best guess).
local handle = CreateFrame("Frame", nil, bar)
handle:SetPoint("BOTTOM", bar, "TOP", 0, 4)
handle:EnableMouse(true)
handle:RegisterForDrag("LeftButton")
local label = handle:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
label:SetPoint("CENTER")
label:SetText("BuffNag: drag to move")
handle:SetSize(math.max(120, (tonumber(label:GetStringWidth()) or 0) + 8), 16)

local icons = {}

local SetPaused -- defined below; the bar's pause button needs it

-- A pause button at the bar's end, dressed like the icons but smaller,
-- so it does not read as a buff: a drawn pause glyph, with the pause
-- length on it. Right-click cycles the length.
local PAUSE_SIZE = 30
local PAUSE_CHOICES = { 5, 10, 30, 0 } -- minutes; 0: until resumed
local pauseButton = CreateFrame("Button", "BuffNagPauseButton", bar)
StyleIcon(pauseButton, PAUSE_SIZE)
pauseButton.Count:SetFontObject("NumberFontNormalSmall")
-- Hung off the bar's edge rather than inside it, so the bar's width, and
-- with it the centring, is the icons alone.
pauseButton:SetPoint("LEFT", bar, "RIGHT", GAP, 0)
pauseButton.Icon:SetColorTexture(0.12, 0.12, 0.14)
pauseButton.bars = {}
for i = -1, 1, 2 do
	local barTexture = pauseButton:CreateTexture(nil, "ARTWORK", nil, 1)
	barTexture:SetColorTexture(0.9, 0.9, 0.9)
	pauseButton.bars[#pauseButton.bars + 1] = { texture = barTexture, side = i }
end

-- The two bars of the glyph, in whole pixels and the same distance either
-- side of the centre, so they come out the same width on screen. Redone
-- when the bar's scale changes, as the pixel size changes with it.
local function LayoutPauseGlyph()
	local width = math.floor(PAUSE_SIZE * 0.14 + 0.5)
	local height = math.floor(PAUSE_SIZE * 0.45 + 0.5)
	local gap = width -- as wide as a bar, the usual pause proportions
	for _, entry in ipairs(pauseButton.bars) do
		local texture = entry.texture
		local x = entry.side > 0 and gap / 2 or -(gap / 2 + width)
		texture:ClearAllPoints()
		if PixelUtil and PixelUtil.SetSize and PixelUtil.SetPoint then
			PixelUtil.SetSize(texture, width, height)
			PixelUtil.SetPoint(texture, "LEFT", pauseButton, "CENTER", x, 0)
		else
			texture:SetSize(width, height)
			texture:SetPoint("LEFT", pauseButton, "CENTER", x, 0)
		end
	end
end
LayoutPauseGlyph()
pauseButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
pauseButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")

local function PauseLengthText()
	local minutes = db.pauseMinutes or 0
	return minutes > 0 and (minutes .. " min") or "until resumed"
end

local function RefreshPauseButton()
	local minutes = db.pauseMinutes or 0
	pauseButton.Count:SetText(minutes > 0 and (minutes .. "m") or "")
end

local function PauseTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:SetText("Pause BuffNag")
	GameTooltip:AddLine(("Click: pause %s. Right-click: change the length."):format(PauseLengthText()), 1, 1, 1, true)
	GameTooltip:Show()
end

pauseButton:SetScript("OnClick", function(self, mouseButton)
	if mouseButton == "RightButton" then
		local current = db.pauseMinutes or 0
		local index = 1
		for i, minutes in ipairs(PAUSE_CHOICES) do
			if minutes == current then
				index = i
			end
		end
		db.pauseMinutes = PAUSE_CHOICES[index % #PAUSE_CHOICES + 1]
		RefreshPauseButton()
		PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
		if GameTooltip:GetOwner() == self then
			PauseTooltip(self)
		end
	else
		local minutes = db.pauseMinutes or 0
		SetPaused(minutes > 0 and minutes or nil)
	end
end)
pauseButton:SetScript("OnEnter", PauseTooltip)
pauseButton:SetScript("OnLeave", GameTooltip_Hide)

local function SavePosition()
	local point, _, _, x, y = bar:GetPoint(1)
	db.point = { point, x, y }
end

local dragging = false

local function OnDragStart()
	if not db.locked and not InCombatLockdown() then
		dragging = true
		bar:StartMoving()
	end
end

local function OnDragStop()
	if not dragging then
		return
	end
	dragging = false
	bar:StopMovingOrSizing()
	SavePosition()
end

handle:SetScript("OnDragStart", OnDragStart)
handle:SetScript("OnDragStop", OnDragStop)
-- The bar hides when the last buff is up, or as combat starts: a drag
-- under way then gets no OnDragStop of its own.
handle:SetScript("OnHide", OnDragStop)

local Refresh -- defined below; the icons' right-click needs it
local Schedule -- defined below; Refresh wakes itself when an item is ready
local cooldownWake -- when the pending wake-up for an item cooldown fires

local function IconTooltip(button)
	if not button.entry then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_BOTTOM")
	GameTooltip:SetText(button.entry.name)
	if button.missingText then
		local prefix = (button.entry.kind == "pet" or button.entry.kind == "tracking" or button.entry.kind == "soulstone") and "" or "Missing: "
		GameTooltip:AddLine(prefix .. button.missingText, 1, 1, 1, true)
	end
	if button.applyText then
		GameTooltip:AddLine(button.applyText, 0.6, 0.6, 0.6)
	end
	if button.nextText then
		GameTooltip:AddLine(button.nextText, 0.6, 0.6, 0.6, true)
	end
	GameTooltip:Show()
end

local function BarIcon(i)
	if icons[i] then
		return icons[i]
	end
	local button = CreateFrame("Button", "BuffNagIcon" .. i, bar, "SecureActionButtonTemplate")
	StyleIcon(button)
	-- The countdown for a buff that is running out, as the Cooldown Manager
	-- draws its own: a reverse sweep with the remaining time on it.
	local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	cooldown:SetAllPoints()
	cooldown:SetReverse(true)
	cooldown:SetDrawEdge(false)
	cooldown:SetDrawBling(false)
	cooldown:SetHideCountdownNumbers(false)
	pcall(cooldown.SetSwipeTexture, cooldown, "Interface\\HUD\\UI-HUD-CoolDownManager-Icon-Swipe")
	pcall(cooldown.SetSwipeColor, cooldown, 0, 0, 0, 0.7)
	cooldown:SetFrameLevel(button:GetFrameLevel() + 1)
	cooldown:Hide()
	button.Cooldown = cooldown
	-- Texts above the sweep.
	local texts = CreateFrame("Frame", nil, button)
	texts:SetAllPoints()
	texts:SetFrameLevel(button:GetFrameLevel() + 3)
	button.Count:SetParent(texts)
	button.Count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
	button.Party:SetParent(texts)
	button.Party:ClearAllPoints()
	button.Party:SetPoint("TOPLEFT", button, "TOPLEFT", -4, 4)
	button:SetPoint("LEFT", bar, "LEFT", (i - 1) * (ICON + GAP), 0)
	button:RegisterForClicks("AnyDown", "AnyUp")
	-- The right button does nothing secure; it picks the next candidate.
	button:SetAttribute("type2", "none")
	button:SetScript("PostClick", function(self, mouseButton, down)
		if mouseButton == "RightButton" and not down and self.entry and not InCombatLockdown() then
			CycleCandidate(self.entry)
			PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
			Refresh()
			if GameTooltip:GetOwner() == self then
				IconTooltip(self)
			end
		elseif mouseButton == "LeftButton" and not down and self.entry and self.entry.fix and self.entry.fix.kind == "tracking" then
			-- Tracking is turned on the way the minimap's own menu does it.
			pcall(C_Minimap.SetTracking, self.entry.fix.index, true)
		end
	end)
	button:SetScript("OnEnter", IconTooltip)
	button:SetScript("OnLeave", GameTooltip_Hide)
	icons[i] = button
	return button
end

local function ApplyLayout()
	bar:SetScale(db.scale)
	bar:ClearAllPoints()
	bar:SetPoint(db.point[1], UIParent, db.point[1], db.point[2], db.point[3])
	handle:SetShown(not db.locked)
	LayoutPauseGlyph()
end

-- The units lacking an entry's buff.
local function Missing(entry, choice)
	local missing = {}
	entry.endsAt, entry.endDuration = nil, nil
	if entry.kind == "flask" or entry.kind == "elixir" or entry.kind == "scroll" or entry.kind == "food" or entry.kind == "pet" or entry.kind == "tracking" or entry.kind == "weapon" or entry.kind == "offhand" or entry.kind == "imbue" or entry.kind == "soulstone" then
		local list
		if entry.kind == "tracking" then
			list = TrackingCandidates(entry)
		elseif entry.kind == "flask" then
			list = FlaskCandidates(entry)
		elseif entry.kind == "elixir" then
			list = ElixirCandidates(entry)
		elseif entry.kind == "scroll" then
			list = ScrollCandidates(entry)
		elseif entry.kind == "food" then
			list = FoodCandidates(entry)
		elseif entry.kind == "pet" then
			list = PetCandidates(entry)
		elseif entry.kind == "soulstone" then
			list = SoulstoneCandidates(entry, choice)
		else
			local slot = entry.kind == "offhand" and OFF_HAND or MAIN_HAND
			local imbue = entry.kind == "imbue"
			local missingEnchant, expiring, endTime = WeaponMissing(slot, imbue and ENCHANT_IMBUE or ENCHANT_TEMPORARY)
			entry.expiring = expiring
			NoteEnd(entry, endTime, endTime and db.soonMax)
			list = missingEnchant and (imbue and ImbueCandidates() or WeaponCandidates(slot)) or {}
		end
		entry.fix, entry.fixIndex = Pick(entry, list)
		if entry.fix then
			if entry.kind == "elixir" or entry.kind == "scroll" then
				-- Every missing family counts, not just the one to use first.
				local labels = {}
				for i, candidate in ipairs(list) do
					labels[i] = candidate.text
				end
				entry.fix.count, entry.fix.list = #list, table.concat(labels, ", ")
			elseif entry.kind == "pet" or entry.kind == "tracking" or entry.kind == "soulstone" then
				entry.fix.count, entry.fix.list = 1, entry.fix.state
			else
				entry.fix.count, entry.fix.list = 1, entry.fix.state or entry.fix.text
			end
			missing[1] = "player"
		end
		return missing
	end
	-- A buff cast by spell: which spell, when there is a choice (Aspects,
	-- armours, Blessings).
	local list = {}
	for _, name in ipairs(entry.castNames) do
		if knownSpells[name] or (entry.game and #list == 0) then
			list[#list + 1] = { kind = "cast", value = name, icon = SpellIcon(name), text = name }
		end
	end
	entry.fix, entry.fixIndex = Pick(entry, list)
	local inRaid = IsInRaid and IsInRaid()
	local units = (choice.party and db.party and not inRaid) and PARTY_UNITS or { "player" }
	local allExpiring = true
	local castSpell = entry.fix and entry.fix.value
	if entry.pet and not PetOut() then
		units = {}
	end
	-- Paladin blessings follow the Blessings addon's assignments where it
	-- has a say: per unit the blessing I owe it (its normal or Greater
	-- version satisfies it), or none. Where it has none, as without it, the
	-- blessing picked here and any blessing on the unit will do.
	local blessingFor = entry.blessings and BlessingsAPI and BlessingsAPI.BlessingFor
	local firstSpell
	entry.byBlessings = nil
	for _, unit in ipairs(units) do
		local names, spell = entry.auraNames, castSpell
		if blessingFor then
			local ok, normal, greater = pcall(blessingFor, unit)
			if ok and (normal == false or type(normal) == "string") then
				entry.byBlessings = true
			end
			if ok and normal == false then
				names = nil -- I owe this unit no blessing
			elseif ok and type(normal) == "string" then
				names, spell = { [normal] = true }, normal
				if type(greater) == "string" then
					names[greater] = true
				end
			end
		end
		if names and UnitUsable(unit) and (not entry.mana or UnitHasMana(unit)) and UnitNear(unit, spell, entry.radius) then
			local has, present, endTime, duration = UnitHas(unit, names, true, entry.auraLines)
			if has == false and not UnitHas(unit, entry.unlessNames, 0) then
				missing[#missing + 1] = unit
				firstSpell = firstSpell or spell
				allExpiring = allExpiring and present
				if present then
					NoteEnd(entry, endTime, duration)
				end
			end
		end
	end
	-- The click casts on the first unit missing: its blessing.
	if blessingFor and firstSpell and firstSpell ~= castSpell then
		entry.fix = { kind = "cast", value = firstSpell, icon = SpellIcon(firstSpell), text = firstSpell }
	end
	entry.expiring = #missing > 0 and allExpiring
	return missing
end

-- A spell the player has not got the mana, rage or energy for right now.
-- Its icon still shows, greyed, and it does not sound: there is nothing to
-- do about it yet. The game says so itself (the second value of
-- C_Spell.IsSpellUsable); the bar is looked at again every few seconds, so
-- the icon wakes up once the power is there. Items are not judged here.
local function CannotAfford(spell)
	if not (spell and C_Spell and C_Spell.IsSpellUsable) then
		return false
	end
	local ok, _, short = pcall(C_Spell.IsSpellUsable, spell)
	return ok and not IsSecret(short) and short == true
end

function Refresh()
	refreshPending = false
	if InCombatLockdown() then
		return
	end
	if pausedUntil and GetTime() >= pausedUntil then
		pausedUntil = nil
		Print("resumed")
	end
	if (Idle() or pausedUntil) and not previewing then
		bar:Hide()
		StopNag()
		return
	end
	local count = 0
	local anyMissing = false -- gone, rather than still up and running out
	for _, key in ipairs(catalogOrder) do
		local entry, choice = catalog[key], cdb.nag[key]
		if choice and TierActive(TierOf(choice)) and count < MAX_ICONS then
			local missing = previewing and { "player" } or Missing(entry, choice)
			if #missing > 0 then
				count = count + 1
				local fixKind = entry.fix and entry.fix.kind
				local cdStart, cdDuration
				if not previewing then
					cdStart, cdDuration = FixCooldown(entry)
				end
				local short = not previewing and (((fixKind == "cast" or fixKind == "spell") and CannotAfford(entry.fix.value)) or (entry.fix and entry.fix.quiet) or cdStart ~= nil)
				if not entry.expiring and not short then
					anyMissing = true
				end
				local button = BarIcon(count)
				button.entry = entry
				button.Icon:SetDesaturated(short)
				local manyChoices = entry.candidates and #entry.candidates > 1
				button.Icon:SetTexture((entry.fix and (manyChoices or entry.fix.kind ~= "cast") and entry.fix.icon) or entry.icon or QUESTION_MARK)
				local shown = (entry.fix and entry.fix.count) or #missing
				button.Count:SetText(shown > 1 and tostring(shown) or "")
				button.Party:SetShown(choice.party and true or false)
				ShowGlow(button, (previewing or not entry.expiring) and "missing" or "expiring")
				if cdStart then
					button.Cooldown:SetReverse(false)
					button.Cooldown:SetCooldown(cdStart, cdDuration)
					button.Cooldown:Show()
					-- Wake the icon up as soon as the item is ready.
					local readyAt = cdStart + cdDuration
					if cooldownWake ~= readyAt then
						cooldownWake = readyAt
						C_Timer.After(math.max(0, readyAt - GetTime()) + 0.1, function()
							cooldownWake = nil
							if not InCombatLockdown() then
								Schedule(0)
							end
						end)
					end
				elseif entry.expiring and entry.endsAt and not previewing then
					local duration = (entry.endDuration and entry.endDuration > 0) and entry.endDuration or db.soonMax
					button.Cooldown:SetReverse(true)
					button.Cooldown:SetCooldown(entry.endsAt - duration, duration)
					button.Cooldown:Show()
				else
					button.Cooldown:Clear()
					button.Cooldown:Hide()
				end
				local names = {}
				local castUnit = missing[1]
				for i, unit in ipairs(missing) do
					names[i] = ShortName(unit)
				end
				button.missingText = (entry.fix and entry.fix.list) or table.concat(names, ", ")
				button.applyText = nil
				button.nextText = nil
				if manyChoices and not entry.byBlessings then -- Blessings picks per unit
					local nextCandidate = entry.candidates[(entry.fixIndex or 1) % #entry.candidates + 1]
					button.nextText = ("Right-click for the next of %d: %s."):format(#entry.candidates, nextCandidate.text)
				end
				if entry.fix and entry.fix.kind == "spell" then
					button:SetAttribute("type", "spell")
					button:SetAttribute("spell", entry.fix.value)
					button:SetAttribute("unit", "player")
					button.applyText = "Click to cast " .. entry.fix.text .. "."
				elseif entry.fix and entry.fix.kind == "item" then
					button:SetAttribute("type", "macro")
					if entry.fix.slot then
						button:SetAttribute("macrotext", ("/use item:%d\n/use %d"):format(entry.fix.value, entry.fix.slot))
						button.applyText = "Click to apply " .. entry.fix.text .. "."
					elseif entry.fix.feed then
						button:SetAttribute("macrotext", ("/cast %s\n/use item:%d"):format(entry.fix.feed, entry.fix.value))
						button.applyText = "Click to feed it " .. entry.fix.text .. "."
					elseif entry.fix.target then
						button:SetAttribute("macrotext", ("/use [@%s] item:%d"):format(entry.fix.target, entry.fix.value))
						button.applyText = ("Click to put %s on %s."):format(entry.fix.text, ShortName(entry.fix.target))
					else
						-- [@player]: a scroll otherwise goes on a friendly target
						button:SetAttribute("macrotext", ("/use [@player] item:%d"):format(entry.fix.value))
						button.applyText = (entry.fix.eat and "Click to eat " or entry.fix.read and "Click to read " or "Click to drink ") .. entry.fix.text .. "."
					end
				elseif entry.fix and entry.fix.kind == "cast" then
					button:SetAttribute("type", "spell")
					button:SetAttribute("spell", entry.fix.value)
					button:SetAttribute("unit", castUnit)
					button.applyText = ("Click to cast %s on %s."):format(entry.fix.text, ShortName(castUnit))
				elseif entry.fix and entry.fix.kind == "tracking" then
					button:SetAttribute("type", nil) -- no secure action: the click handler turns it on
					button.applyText = "Click to turn on " .. entry.fix.text .. "."
				else
					button:SetAttribute("type", nil)
				end
				button:Show()
			end
		end
	end
	for i = count + 1, #icons do
		icons[i]:Hide()
	end
	bar:SetWidth(math.max(ICON, count * (ICON + GAP) - GAP))
	RefreshPauseButton()
	pauseButton:SetShown(count > 0)
	bar:SetShown(count > 0)
	-- A buff that is only running out shows, but does not sound.
	if anyMissing and not previewing and db.sound then
		StartNag()
	else
		StopNag()
	end
end

function Schedule(delay)
	if refreshPending then
		return
	end
	refreshPending = true
	C_Timer.After(delay or 0.3, Refresh)
end

------------------------------------------------------------------------------
-- The tab in the Cooldown Manager's settings
------------------------------------------------------------------------------

local panel -- our page inside the settings window
local settingsTab
local COLUMNS = 7

-- Taint: nothing here may write into the game's own tables (the settings
-- window's fields, its tab list), or the game's code reading them later
-- runs tainted and its protected tables refuse it. The tab lives on a
-- frame of ours, the window's own state is only read, and the window's
-- pages are shown or hidden from hooks that run after its own code.

local function ShowGamePages(settings)
	local mode = settings.displayMode
	if settings.CooldownScroll then
		settings.CooldownScroll:SetShown(mode ~= "groupBuffs")
	end
	if settings.GroupBuffFilter then
		settings.GroupBuffFilter:SetShown(mode == "groupBuffs")
	end
end

local function ShowPanel()
	local settings = CooldownViewerSettings
	if not (settings and panel) then
		return
	end
	for _, tab in ipairs(settings.TabButtons or {}) do
		tab:SetChecked(false)
	end
	if settingsTab then
		settingsTab:SetChecked(true)
	end
	if settings.CooldownScroll then
		settings.CooldownScroll:Hide()
	end
	if settings.GroupBuffFilter then
		settings.GroupBuffFilter:Hide()
	end
	if CooldownViewerSettingsEditAlert then
		CooldownViewerSettingsEditAlert:Hide()
	end
	panel:Show()
end

local function BuildPanel(settings)
	panel = CreateFrame("Frame", "BuffNagSettingsPanel", settings)
	panel:SetPoint("TOPLEFT", 17, -72)
	panel:SetPoint("BOTTOMRIGHT", -30, 29)
	panel:Hide()

	-- Options along the top.
	local function Checkbox(text, x, y, get, set)
		local box = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
		box:SetSize(24, 24)
		box:SetPoint("TOPLEFT", x, y)
		local caption = box.Text or box.text
		if caption then
			caption:SetText(text)
			caption:SetFontObject("GameFontHighlightSmall")
		end
		box:SetScript("OnShow", function(self)
			self:SetChecked(get())
		end)
		box:SetScript("OnClick", function(self)
			set(self:GetChecked() and true or false)
			if not InCombatLockdown() then
				ApplyLayout()
				Refresh()
			end
		end)
		return box
	end
	Checkbox("Sound", 0, 0, function() return db.sound end, function(v) db.sound = v end)
	Checkbox("Party", 90, 0, function() return db.party end, function(v) db.party = v end)
	Checkbox("Glow", 180, 0, function() return db.glow ~= "off" end, function(v) db.glow = v and "flash" or "off" end)
	Checkbox("Lock bar", 0, -24, function() return db.locked end, function(v) db.locked = v end)
	Checkbox("Expiring border", 90, -24, function() return db.expiringGlow end, function(v) db.expiringGlow = v end)
	local test = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	test:SetSize(70, 22)
	test:SetPoint("TOPRIGHT", 0, -1)
	test:SetText("Show bar")
	test:SetScript("OnClick", function()
		previewing = not previewing
		test:SetText(previewing and "Hide bar" or "Show bar")
		if not InCombatLockdown() then
			Refresh()
		end
	end)

	local help = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", 4, -54)
	help:SetPoint("RIGHT", -4, 0)
	help:SetJustifyH("LEFT")
	help:SetText("Drag a buff into a section: watched everywhere, only in dungeons and raids, or only in raids. Click moves it between Always and Not Displayed; right-click a watched buff to also watch your party for it.")

	-- The two lists, in a scroll frame.
	local scroll
	local okScroll = pcall(function()
		scroll = CreateFrame("ScrollFrame", nil, panel, "ScrollFrameTemplate")
	end)
	if not okScroll or not scroll then
		scroll = CreateFrame("ScrollFrame", nil, panel)
		scroll:EnableMouseWheel(true)
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = math.max(0, self:GetScrollChild():GetHeight() - self:GetHeight())
			self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40)))
		end)
	end
	scroll:SetPoint("TOPLEFT", 0, -84)
	scroll:SetPoint("BOTTOMRIGHT", -16, 0)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(300, 1)
	scroll:SetScrollChild(content)
	panel.content = content

	-- Four sections, headed like the Cooldown Manager's own categories:
	-- one per tier, and the buffs not watched at all.
	local SECTIONS = {}
	for i, tier in ipairs(TIERS) do
		SECTIONS[i] = { tier = tier.key, label = tier.label }
	end
	SECTIONS[#SECTIONS + 1] = { tier = nil, label = "Not Displayed" }
	local sections = {}
	for i, def in ipairs(SECTIONS) do
		local section = CreateFrame("Frame", nil, content)
		section:SetPoint("LEFT", content, "LEFT", 0, 0)
		section:SetPoint("RIGHT", content, "RIGHT", 0, 0)
		section.tier = def.tier
		local header
		local okHeader = pcall(function()
			header = CreateFrame("Button", nil, section, "ListHeaderThreeSliceTemplate")
		end)
		if okHeader and header and header.Name then
			header:SetHeight(22)
			header.Name:SetText(def.label)
			header:SetScript("OnClick", nil)
			header:EnableMouse(false)
			-- Shown open, as the Cooldown Manager shows its categories.
			pcall(header.UpdateCollapsedState, header, false)
		else
			header = CreateFrame("Frame", nil, section)
			header:SetHeight(22)
			local text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			text:SetPoint("LEFT", 10, 0)
			text:SetText(def.label)
		end
		header:SetPoint("TOPLEFT", section, "TOPLEFT", 0, 0)
		header:SetPoint("TOPRIGHT", section, "TOPRIGHT", -4, 0)
		section.header = header
		-- Lit while a dragged buff hovers over it.
		local drop = section:CreateTexture(nil, "BACKGROUND")
		drop:SetColorTexture(1, 0.82, 0, 0.12)
		drop:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
		drop:SetPoint("BOTTOMRIGHT", section, "BOTTOMRIGHT", -4, 0)
		drop:Hide()
		section.drop = drop
		sections[i] = section
	end

	-- Dragging: a copy of the icon rides the cursor; letting go over a
	-- section puts the buff there.
	local ghost = CreateFrame("Frame", nil, UIParent)
	ghost:SetSize(ICON, ICON)
	ghost:SetFrameStrata("TOOLTIP")
	ghost.Icon = ghost:CreateTexture(nil, "ARTWORK")
	ghost.Icon:SetAllPoints()
	ghost:SetAlpha(0.85)
	ghost:Hide()
	local function SectionUnderCursor()
		if not scroll:IsMouseOver() then
			return nil
		end
		for _, section in ipairs(sections) do
			if section:IsMouseOver() then
				return section
			end
		end
		return nil
	end
	ghost:SetScript("OnUpdate", function(self)
		local x, y = GetCursorPosition()
		local scale = self:GetEffectiveScale()
		self:ClearAllPoints()
		self:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale)
		local over = SectionUnderCursor()
		for _, section in ipairs(sections) do
			section.drop:SetShown(section == over)
		end
	end)
	local function EndDrag(entry)
		ghost:Hide()
		for _, section in ipairs(sections) do
			section.drop:Hide()
		end
		local over = SectionUnderCursor()
		if not (over and entry) then
			return
		end
		local key = entry.key
		if over.tier then
			local choice = cdb.nag[key] or { party = entry.party }
			choice.tier = over.tier
			cdb.nag[key] = choice
		else
			cdb.nag[key] = nil
		end
		PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
		panel:Layout()
		if not InCombatLockdown() then
			Refresh()
		end
	end

	local buttons = {}
	local function PanelButton(i)
		if buttons[i] then
			return buttons[i]
		end
		local button = CreateFrame("Button", nil, content)
		StyleIcon(button)
		button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
		button:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.entry.name)
			local choice = cdb.nag[self.entry.key]
			if choice then
				local tier = TIERS[TIER_INDEX[TierOf(choice)]]
				GameTooltip:AddLine(("%s, %s."):format(choice.party and "Watched on you and your party" or "Watched on you", tier.help), 1, 1, 1, true)
				GameTooltip:AddLine("Drag to another section. Click to stop watching; right-click to toggle the party.", 0.6, 0.6, 0.6, true)
			else
				GameTooltip:AddLine("Drag into a section, or click to watch everywhere.", 0.6, 0.6, 0.6, true)
			end
			GameTooltip:Show()
		end)
		button:SetScript("OnLeave", GameTooltip_Hide)
		button:SetScript("OnClick", function(self, mouseButton)
			local key = self.entry.key
			if mouseButton == "RightButton" then
				if cdb.nag[key] then
					cdb.nag[key].party = not cdb.nag[key].party
				end
			elseif cdb.nag[key] then
				cdb.nag[key] = nil
			else
				cdb.nag[key] = { party = self.entry.party, tier = "always" }
			end
			PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
			panel:Layout()
			if not InCombatLockdown() then
				Refresh()
			end
		end)
		button:RegisterForDrag("LeftButton")
		button:SetScript("OnDragStart", function(self)
			ghost.Icon:SetTexture(self.entry.icon or QUESTION_MARK)
			ghost.entry = self.entry
			ghost:Show()
			GameTooltip_Hide()
		end)
		button:SetScript("OnDragStop", function(self)
			EndDrag(ghost.entry)
			ghost.entry = nil
		end)
		buttons[i] = button
		return button
	end

	function panel:Layout()
		local used = 0
		local y = 0
		local step = ICON + 8
		local function Fill(section, keys, dimmed)
			section:ClearAllPoints()
			section:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
			section:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, -y)
			local top = y
			y = y + 22 + 12
			for n, key in ipairs(keys) do
				used = used + 1
				local button = PanelButton(used)
				button.entry = catalog[key]
				button.Icon:SetTexture(button.entry.icon or QUESTION_MARK)
				local choice = cdb.nag[key]
				button.Party:SetShown(choice and choice.party and true or false)
				button.Icon:SetDesaturated(dimmed)
				local column, row = (n - 1) % COLUMNS, math.floor((n - 1) / COLUMNS)
				button:ClearAllPoints()
				button:SetPoint("TOPLEFT", content, "TOPLEFT", 12 + column * step, -(y + row * step))
				button:Show()
			end
			-- An empty section keeps a row's height, as somewhere to drop.
			y = y + math.max(1, math.ceil(#keys / COLUMNS)) * step + 8
			section:SetHeight(y - top)
		end
		local lists = {}
		for i = 1, #sections do
			lists[i] = {}
		end
		for _, key in ipairs(catalogOrder) do
			local choice = cdb.nag[key]
			local index = choice and TIER_INDEX[TierOf(choice)] or #sections
			lists[index][#lists[index] + 1] = key
		end
		for i, section in ipairs(sections) do
			Fill(section, lists[i], section.tier == nil)
		end
		for i = used + 1, #buttons do
			buttons[i]:Hide()
		end
		content:SetSize(math.max(300, scroll:GetWidth()), math.max(1, y))
	end

	panel:SetScript("OnShow", function(self)
		self:Layout()
	end)
	panel:SetScript("OnHide", function()
		if previewing then
			previewing = false
			test:SetText("Show bar")
			if not InCombatLockdown() then
				Refresh()
			end
		end
	end)
end

local function HookSettings()
	local settings = CooldownViewerSettings
	if not settings or settingsTab then
		return
	end
	BuildPanel(settings)

	-- The tab: made from the game's own tab template for the look, but
	-- parented to a frame of ours so the template does not add it to the
	-- window's tab list.
	local holder = CreateFrame("Frame", "BuffNagSettingsTabHolder", settings)
	holder:SetSize(1, 1)
	holder:SetPoint("TOPLEFT")
	local ok = pcall(function()
		settingsTab = CreateFrame("Frame", "BuffNagSettingsTab", holder, "CooldownViewerSettingsTabTemplate")
	end)
	if not ok or not settingsTab then
		settingsTab = nil
		Print("could not add a tab to the Cooldown Manager settings; use /bn to configure")
		return
	end
	settingsTab.tooltipText = "BuffNag: buffs to nag about when missing"
	local anchor = settings.GroupBuffsTab or settings.AurasTab or settings.SpellsTab
	if anchor then
		settingsTab:SetPoint("TOP", anchor, "BOTTOM", 0, -3)
	else
		settingsTab:SetPoint("TOPLEFT", settings, "TOPRIGHT", 0, -200)
	end
	settingsTab.Icon:SetSize(34, 34)
	local _, class = UnitClass("player")
	local atlas = class and ("classicon-" .. class:lower())
	if atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
		settingsTab.Icon:SetAtlas(atlas)
	elseif class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class] then
		settingsTab.Icon:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
		settingsTab.Icon:SetTexCoord(unpack(CLASS_ICON_TCOORDS[class]))
	else
		settingsTab.Icon:SetTexture(SpellIcon(1243))
		settingsTab.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	end
	settingsTab:SetChecked(false)
	if settingsTab.SetCustomOnMouseUpHandler then
		settingsTab:SetCustomOnMouseUpHandler(function(_, button, upInside)
			if button == "LeftButton" and upInside then
				ShowPanel()
			end
		end)
	end
	-- A click on one of the game's tabs runs SetDisplayMode, even when it
	-- is the tab that was already current and the game returns early: put
	-- its page back and ours away. Closing the window does the same, so it
	-- reopens on the game's page as usual.
	hooksecurefunc(settings, "SetDisplayMode", function(self)
		if panel:IsShown() then
			panel:Hide()
			settingsTab:SetChecked(false)
			ShowGamePages(self)
			for _, tab in ipairs(self.TabButtons or {}) do
				tab:SetChecked(tab.displayMode == self.displayMode)
			end
		end
	end)
	settings:HookScript("OnHide", function(self)
		if panel:IsShown() then
			panel:Hide()
			settingsTab:SetChecked(false)
			ShowGamePages(self)
		end
	end)
end

-- Opening the Cooldown Manager's window. ShowUIPanel from addon code
-- leaves the game's window manager holding tainted entries, and leaving
-- Edit Mode later reads them: ClearTarget() was refused and the party
-- frames failed (BugGrabber, 2026-12-04). So the window is only opened by
-- a click on a secure button that runs the game's own Cooldown Manager
-- command; our page is shown after it, from PostClick. The button is laid
-- over the "Open" button in our options, and taken off before combat,
-- when a protected button may not move.

local opener -- the secure button, while the game has the command
local openerRow -- the options row it covers, while that row is shown

local function ShowOurPage()
	HookSettings()
	if CooldownViewerSettings and CooldownViewerSettings:IsShown() then
		ShowPanel()
	end
end

local function PlaceOpener()
	if not opener or InCombatLockdown() then
		return
	end
	local row = openerRow
	if row and row.Button then
		opener:SetParent(row)
		opener:ClearAllPoints()
		opener:SetAllPoints(row.Button)
		opener:SetFrameLevel(row.Button:GetFrameLevel() + 2)
		opener:Show()
	else
		opener:Hide()
		opener:SetParent(UIParent)
	end
end

if CreateFrame and SLASH_COOLDOWNMANAGER1 then
	opener = CreateFrame("Button", "BuffNagOpenButton", UIParent, "SecureActionButtonTemplate,UIPanelButtonTemplate")
	opener:Hide()
	opener:RegisterForClicks("LeftButtonUp")
	opener:SetAttribute("useOnKeyDown", false)
	opener:SetAttribute("type", "macro")
	opener:SetAttribute("macrotext", SLASH_COOLDOWNMANAGER1)
	opener:SetText("Open")
	-- The command toggles the window: with it already open, only switch
	-- to our page. Blizzard_CooldownViewer registers the command only
	-- where the client has the feature.
	opener:SetScript("PreClick", function(self)
		if not InCombatLockdown() then
			local open = CooldownViewerSettings and CooldownViewerSettings:IsShown()
			local command = SlashCmdList and SlashCmdList.COOLDOWNMANAGER
			self:SetAttribute("type", (command and not open) and "macro" or nil)
			if not command and not open then
				Print("the game's Cooldown Manager command is missing; open its settings from Edit Mode, then the BuffNag tab")
			end
		end
	end)
	opener:SetScript("PostClick", function()
		ShowOurPage()
	end)
	opener:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Buffs to watch")
		GameTooltip:AddLine("Opens BuffNag's page in the Cooldown Manager's settings: which buffs to watch, and where.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	opener:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	local events = CreateFrame("Frame")
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	events:RegisterEvent("PLAYER_REGEN_ENABLED")
	events:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then
			-- Combat starts. Protected frames are said to be still movable
			-- in this event (not yet checked in Forever).
			opener:Hide()
			opener:SetParent(UIParent)
		else
			PlaceOpener()
		end
	end)
end

-- The "Open" row in our options: put the secure button over its button.
-- Runs from the settings list's InitFrame and Resetter, which the game
-- calls through securecallfunction.
local function AttachOpener(row)
	openerRow = row
	PlaceOpener()
end

local function DetachOpener(row)
	if openerRow == row then
		openerRow = nil
		PlaceOpener()
	end
end

-- /bn, and the options button when the secure one is not over it (in
-- combat, or without the game's command): no window is opened from here.
local function OpenSettings()
	if not CooldownViewerSettings then
		Print("the Cooldown Manager is not available on this client")
		return
	end
	if CooldownViewerSettings:IsShown() then
		ShowOurPage()
	elseif InCombatLockdown() then
		Print("the Cooldown Manager's settings cannot be opened in combat")
	elseif SLASH_COOLDOWNMANAGER1 then
		Print("open the Cooldown Manager's settings (%s, or Options > AddOns > BuffNag > Open), then the BuffNag tab", SLASH_COOLDOWNMANAGER1)
	else
		Print("open the Cooldown Manager's settings, then the BuffNag tab")
	end
end

------------------------------------------------------------------------------
-- Slash command
------------------------------------------------------------------------------

-- Pause the bar and the sound: for a while, or until resumed. A pause is
-- for this session only.
function SetPaused(minutes)
	if minutes == nil then
		pausedUntil = (pausedUntil == nil) and math.huge or nil -- toggle
	elseif minutes <= 0 then
		pausedUntil = nil
	else
		pausedUntil = GetTime() + minutes * 60
	end
	if pausedUntil == math.huge then
		Print("paused until resumed (/bn pause, or the key binding)")
	elseif pausedUntil then
		Print("paused for %g min", minutes)
	else
		Print("resumed")
	end
	if not InCombatLockdown() then
		Refresh()
	end
end

-- For the key binding (Bindings.xml).
function BuffNag_TogglePause()
	if db then
		SetPaused(nil)
	end
end

-- Settings: the slash command and the options window both go through these.

-- After a setting changed: the bar follows at once, or after combat.
local function Changed(quiet)
	if InCombatLockdown() then
		if not quiet then
			Print("changes apply after combat")
		end
	else
		ApplyLayout()
		Refresh()
	end
end

local function ResetPosition()
	db.point = { DEFAULTS.point[1], DEFAULTS.point[2], DEFAULTS.point[3] }
end

local function TogglePreview()
	previewing = not previewing
	Print("bar preview %s", previewing and "on" or "off")
end

------------------------------------------------------------------------------
-- The game's options window (Options > AddOns): the settings of the slash
-- command as check boxes, sliders and dropdowns. Optional: without the
-- game's settings API the slash command still does everything.
------------------------------------------------------------------------------

local function RegisterSettings()
	if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterProxySetting
		and Settings.CreateCheckbox and Settings.CreateSlider and Settings.CreateDropdown
		and Settings.RegisterInitializer and CreateSettingsButtonInitializer) then
		return
	end
	local category = Settings.RegisterVerticalLayoutCategory("BuffNag")

	local function Proxy(key, kind, name, default, get, set)
		if default == nil then
			default = DEFAULTS[key]
		end
		return Settings.RegisterProxySetting(category, "BuffNag_" .. key, kind, name, default,
			get or function() return db[key] end, set or function(value) db[key] = value end)
	end
	local function Checkbox(key, name, tooltip, default, get, set)
		Settings.CreateCheckbox(category, Proxy(key, Settings.VarType.Boolean, name, default, get, set), tooltip)
	end
	-- A slider hands over what its arithmetic gives (0.30000000000000004):
	-- store the step it stands on.
	local function Slider(key, name, tooltip, min, max, step, format, default, get, set)
		set = set or function(value) db[key] = value end
		local setting = Proxy(key, Settings.VarType.Number, name, default, get, function(value)
			set(tonumber(("%.4f"):format(min + math.floor((value - min) / step + 0.5) * step)))
		end)
		local options = Settings.CreateSliderOptions(min, max, step)
		options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, format)
		Settings.CreateSlider(category, setting, options, tooltip)
	end
	-- choices: { value, label, tooltip } each.
	local function Dropdown(key, name, tooltip, choices, default, get, set)
		local function Choices()
			local container = Settings.CreateControlTextContainer()
			for _, choice in ipairs(choices) do
				container:Add(choice[1], choice[2], choice[3])
			end
			return container:GetData()
		end
		Settings.CreateDropdown(category, Proxy(key, Settings.VarType.String, name, default, get, set), Choices, tooltip)
	end
	local function Button(name, text, click, tooltip)
		Settings.RegisterInitializer(category, CreateSettingsButtonInitializer(name, text, click, tooltip, true))
	end

	local function Apply(key)
		return function(value)
			db[key] = value
			Changed(true)
		end
	end
	local function Seconds(value)
		return ("%g s"):format(value)
	end
	local function Percent(value)
		return ("%d%%"):format(value + 0.5)
	end
	Checkbox("party", "Party members too", "Also looks at your party, for the buffs marked for the party.", nil, nil, Apply("party"))
	Checkbox("sound", "Ping while something is missing", nil, nil, nil, function(value)
		db.sound = value
		if not value then
			StopNag()
		end
		Changed(true)
	end)
	Slider("pingGap", "Time between pings", nil, 0.1, 10, 0.1, Seconds, nil, nil, Apply("pingGap"))
	Dropdown("glow", "Glow", "The Cooldown Manager's alert effect on a missing buff.", {
		{ "flash", "Flash" }, { "ants", "Marching ants" }, { "off", "None" },
	}, nil, nil, Apply("glow"))
	Dropdown("glowColor", "Glow colour", nil, {
		{ "gold", "Gold" }, { "cyan", "Cyan" }, { "red", "Red" }, { "green", "Green" }, { "blue", "Blue" },
	}, nil, nil, Apply("glowColor"))
	Checkbox("expiringGlow", "Border on a buff that is running out", nil, nil, nil, Apply("expiringGlow"))
	Slider("soonShare", "Running out: share of the duration left", "A buff counts as running out with this share of its duration left, within the two limits below.",
		0, 100, 1, Percent, DEFAULTS.soonShare * 100,
		function() return db.soonShare * 100 end,
		function(value)
			db.soonShare = value / 100
			Changed(true)
		end)
	Slider("soonMax", "Running out: at most", "Never earlier than this before the end. Buffs of unknown duration use this.", 0, 1800, 10, Seconds, nil, nil, Apply("soonMax"))
	Slider("soonMin", "Running out: at least", "Never later than this before the end; no more than the limit above.", 0, 1800, 10, Seconds, nil, nil, function(value)
		db.soonMin = math.min(value, db.soonMax)
		Changed(true)
	end)
	Dropdown("petNag", "Hunter pet", "When to ask for the pet to be fed.", {
		{ "happy", "Whenever it is not Happy" },
		{ "content", "Only once Unhappy", "Content shows quietly, without the sound." },
	}, nil, nil, Apply("petNag"))
	Slider("scale", "Bar size", nil, 0.5, 3, 0.05, function(value) return Percent(value * 100) end, nil, nil, Apply("scale"))
	Checkbox("locked", "Lock the bar", "Unlocked, the bar can be dragged by its label.", nil, nil, Apply("locked"))
	Button("Bar position", "Reset", function()
		ResetPosition()
		Changed(true)
	end, "Puts the bar back where it started.")
	Button("Bar preview", "Show or hide", function()
		TogglePreview()
		Changed(true)
	end, "Shows the bar with every watched buff on it, to place and size it.")
	-- Its button is covered by the secure opener (see AttachOpener).
	local open = CreateSettingsButtonInitializer("Buffs to watch", "Open", OpenSettings,
		"Opens BuffNag's page in the Cooldown Manager's settings: which buffs to watch, and where.", true)
	local initFrame, resetter = open.InitFrame, open.Resetter
	function open:InitFrame(frame)
		initFrame(self, frame)
		AttachOpener(frame)
	end
	function open:Resetter(frame)
		DetachOpener(frame)
		resetter(self, frame)
	end
	Settings.RegisterInitializer(category, open)

	Settings.RegisterAddOnCategory(category)
end

BINDING_HEADER_BUFFNAG = "BuffNag"
BINDING_NAME_BUFFNAG_TOGGLE_PAUSE = "Pause or resume the buff nagging"

SLASH_BUFFNAG1 = "/bn"
SLASH_BUFFNAG2 = "/buffnag"
SlashCmdList.BUFFNAG = function(msg)
	local word, rest = msg:lower():match("^%s*(%S*)%s*(%S*)")
	if word == "" or word == "config" or word == "options" then
		OpenSettings()
		return
	elseif word == "lock" or word == "unlock" then
		db.locked = word == "lock"
	elseif word == "party" then
		db.party = rest ~= "off"
	elseif word == "glow" then
		if rest == "flash" or rest == "ants" or rest == "off" then
			db.glow = rest
		elseif rest == "on" then
			db.glow = "flash"
		else
			Print("/bn glow flash|ants|off; /bn glowcolor gold|cyan|red|green|blue; /bn expiring on|off")
			return
		end
	elseif word == "glowcolor" then
		if GLOW_TEMPLATES.flash[rest] then
			db.glowColor = rest
		else
			Print("/bn glowcolor gold|cyan|red|green|blue")
			return
		end
	elseif word == "expiring" then
		db.expiringGlow = rest ~= "off"
	elseif word == "pet" then
		if rest == "happy" or rest == "content" then
			db.petNag = rest
		else
			Print("/bn pet happy (feed whenever the pet is not Happy) | content (sound only once Unhappy; Content shows quietly)")
			return
		end
	elseif word == "sound" then
		db.sound = rest ~= "off"
		if not db.sound then
			StopNag()
		end
	elseif word == "gap" then
		db.pingGap = math.max(0.1, math.min(10, tonumber(rest) or 0.4))
	elseif word == "soon" then
		db.soonMax = math.max(0, math.min(1800, tonumber(rest) or 120))
	elseif word == "soonmin" then
		db.soonMin = math.max(0, math.min(db.soonMax, tonumber(rest) or 30))
	elseif word == "soonshare" then
		db.soonShare = math.max(0, math.min(1, (tonumber(rest) or 10) / 100))
	elseif word == "scale" then
		db.scale = math.max(0.5, math.min(3, tonumber(rest) or 1))
	elseif word == "reset" then
		ResetPosition()
	elseif word == "debug" then
		Print("party %s, in raid: %s", db.party and "on" or "off", tostring(IsInRaid and IsInRaid() or false))
		if catalog.pet then
			local okPet, happiness, damage = pcall(function()
				return C_PetInfo.GetPetHappiness()
			end)
			local foods = {}
			local okDiet, diet = pcall(function()
				return C_PetInfo.GetPetFoodTypes()
			end)
			EachBagItem(function(itemID)
				local okEat, eats = pcall(function()
					return C_PetInfo.CanPetEatItem(itemID)
				end)
				if okEat and eats then
					local _, name = ItemLook(itemID)
					foods[#foods + 1] = name
				end
			end)
			Print("  pet %s: happiness %s (%s%% damage), eats %s; in bags: %s", tostring(UnitName("pet")),
				okPet and tostring(happiness) or "unreadable", okPet and tostring(damage) or "?",
				okDiet and type(diet) == "table" and table.concat(diet, ", ") or "?", #foods > 0 and table.concat(foods, ", ") or "nothing")
		end
		for _, unit in ipairs(PARTY_UNITS) do
			if UnitExists(unit) then
				local okAura, auraCount = pcall(function()
					local n = 0
					for i = 1, 80 do
						local aura = C_UnitAuras.GetAuraDataByIndex(unit, i, "HELPFUL")
						if not aura then
							break
						end
						local _ = aura.name .. "" -- errors if the name is secret
						n = n + 1
					end
					return n
				end)
				-- The game's own answers to what UnitNear asks, as they come.
				local function Answer(fn, ...)
					local ok, value = pcall(fn, ...)
					return not ok and "error" or IsSecret(value) and "secret" or tostring(value)
				end
				local distance, checked = Ask(UnitDistanceSquared, unit)
				Print("  %s (%s): usable %s, UnitInRange %s, distance %s, follow distance %s, buffs readable %s (%s)", unit, ShortName(unit),
					tostring(UnitUsable(unit)), Answer(UnitInRange, unit),
					(checked and type(distance) == "number") and ("%.0f yd"):format(math.sqrt(distance)) or "unknown",
					Answer(CheckInteractDistance, unit, FOLLOW_DISTANCE), tostring(okAura), tostring(auraCount))
				for _, key in ipairs(catalogOrder) do
					local entry, choice = catalog[key], cdb.nag[key]
					if choice and choice.party and entry.kind == "aura" then
						local has, present = UnitHas(unit, entry.auraNames, true, entry.auraLines)
						local spell = (entry.fix and entry.fix.value) or entry.castNames[1]
						Print("    %s: %s, %s in range %s, %s", entry.name, has == nil and "unreadable" or has and "ok" or present and "running out" or "missing",
							tostring(spell), spell and Answer(C_Spell.IsSpellInRange, spell, unit) or "not asked",
							UnitNear(unit, spell, entry.radius) and "near" or "far")
					end
				end
			end
		end
		return
	elseif word == "pause" then
		SetPaused(tonumber(rest))
		return
	elseif word == "resume" then
		SetPaused(0)
		return
	elseif word == "test" then
		TogglePreview()
	elseif word == "list" then
		Print("watching:")
		for _, key in ipairs(catalogOrder) do
			local choice = cdb.nag[key]
			if choice then
				Print("  %s%s, %s", catalog[key].name, choice.party and " (and party)" or "", TierLabel(TierOf(choice)):lower())
			end
		end
		return
	else
		Print("/bn opens the settings; /bn pause [minutes], /bn resume; /bn list; /bn lock|unlock; /bn party on|off; /bn sound on|off; /bn glow flash|ants|off; /bn glowcolor <colour>; /bn expiring on|off; /bn pet happy|content; /bn gap <seconds>; /bn soon <max seconds>; /bn soonmin <seconds>; /bn soonshare <percent>; /bn scale <n>; /bn test; /bn reset")
		return
	end
	Changed()
end

------------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------------

local function Rebuild()
	ScanSpellbook()
	BuildCatalog()
	SeedChoices()
	if panel and panel:IsShown() then
		panel:Layout()
	end
	if not InCombatLockdown() then
		Schedule()
	end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:RegisterEvent("PLAYER_REGEN_DISABLED")
loader:RegisterEvent("PLAYER_REGEN_ENABLED")
loader:RegisterEvent("GROUP_ROSTER_UPDATE")
loader:RegisterEvent("SPELLS_CHANGED")
loader:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
loader:RegisterEvent("PLAYER_ALIVE")
loader:RegisterEvent("PLAYER_UNGHOST")
loader:RegisterEvent("PLAYER_UPDATE_RESTING")
loader:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
loader:RegisterEvent("PLAYER_CONTROL_GAINED")
loader:RegisterEvent("BAG_UPDATE_DELAYED")
loader:RegisterEvent("MINIMAP_UPDATE_TRACKING")
pcall(loader.RegisterEvent, loader, "COOLDOWN_VIEWER_DATA_LOADED")
pcall(loader.RegisterEvent, loader, "TRAIT_CONFIG_UPDATED") -- talents changed
pcall(loader.RegisterEvent, loader, "PLAYER_TALENT_UPDATE")
pcall(loader.RegisterEvent, loader, "UNIT_HAPPINESS") -- hunter pet fed, or getting hungry
pcall(loader.RegisterUnitEvent, loader, "UNIT_PET", "player")
loader:RegisterUnitEvent("UNIT_AURA", "player", "party1", "party2", "party3", "party4")
loader:SetScript("OnEvent", function(self, event, arg)
	if event == "ADDON_LOADED" then
		if arg == ADDON_NAME then
			BuffNagDB = BuffNagDB or {}
			db = BuffNagDB
			db.off, db.pings = nil, nil -- from earlier versions
			if type(db.sound) == "number" then
				db.sound = db.sound > 0
			end
			db.soon = nil -- replaced by soonShare/soonMax/soonMin
			if not db.pauseDefaulted then
				db.pauseDefaulted = true
				db.pauseMinutes = 5 -- the earlier default was "until resumed"
			end
			if db.glow == true then
				db.glow = "flash"
			elseif db.glow == false then
				db.glow = "off"
			end
			for key, value in pairs(DEFAULTS) do
				if db[key] == nil then
					db[key] = type(value) == "table" and CopyTable(value) or value
				end
			end
			BuffNagCharDB = BuffNagCharDB or {}
			cdb = BuffNagCharDB
			cdb.nag = cdb.nag or {}
			cdb.prefer = cdb.prefer or {} -- entry key -> item or spell picked by right-click
			local ok, err = pcall(RegisterSettings)
			if not ok then
				Print("options panel unavailable (%s); use /bn instead", tostring(err))
			end
		elseif arg == "Blizzard_CooldownViewer" and db then
			HookSettings()
		end
	elseif event == "PLAYER_LOGIN" then
		Rebuild()
		ApplyLayout()
		HookSettings()
		-- Temporary weapon enchants and running-out buffs have no event of
		-- their own: look every few seconds.
		C_Timer.NewTicker(3, function()
			if not InCombatLockdown() then
				Schedule(0)
			end
		end)
	elseif event == "PLAYER_REGEN_DISABLED" then
		bar:Hide()
		StopNag()
	elseif event == "SPELLS_CHANGED" or event == "COOLDOWN_VIEWER_DATA_LOADED" then
		talentPoints = nil
		Rebuild()
	elseif event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_TALENT_UPDATE" then
		talentPoints = nil
		if not InCombatLockdown() then
			Schedule()
		end
	elseif event == "PLAYER_EQUIPMENT_CHANGED" then
		if arg == MAIN_HAND or arg == OFF_HAND then
			local weapon, offhand = catalog.weapon, catalog.offhand
			if weapon then
				weapon.icon = GetInventoryItemTexture("player", MAIN_HAND) or weapon.icon
			end
			if offhand then
				offhand.icon = GetInventoryItemTexture("player", OFF_HAND) or offhand.icon
			end
		end
		if not InCombatLockdown() then
			Schedule()
		end
	elseif not InCombatLockdown() then
		Schedule()
	end
end)
