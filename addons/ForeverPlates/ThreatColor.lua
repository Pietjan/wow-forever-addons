-- Threat colours (/fplates threat): the health bar of an enemy nameplate
-- shows your threat on it, green / yellow / orange / red, from the start of the fight.
--
-- Blizzard's own threat colour (Options > Nameplates, threat display) only
-- takes over once you are close to pulling, and only in a group; the rest
-- of the time the bar keeps its hostility colour, so most fights go from
-- red to a shade of red. Here, every enemy that is in combat gets a threat
-- colour, and the scale turns around with your role:
--
--   not a tank  green: no threat, yellow/orange: about to pull, red: it is on you,
--               amber: loose on another healer or damage dealer (only in a
--               group with an assigned tank)
--   tank        green: you hold it, yellow/orange: someone is catching up,
--               red: you lost it (or never had it), grey: another tank in
--               your group holds it (an off-tank or tank swap, not a loss)
--
-- These are the game's own threat states (UnitThreatSituation for others,
-- UnitThreatLeadSituation for tanks, as Blizzard uses them). Enemies out of
-- combat, tapped and dead units keep Blizzard's colour.
--
-- Enemy players get their class colour instead, in a fight or not.
-- Blizzard puts its own threat colour ahead of the class colour, for
-- players too (ShouldUseThreatHealthBarColor in CompactUnitFrame.lua), so
-- without this an enemy player's bar could show threat.
--
-- In a dungeon or raid, kill order: bosses purple, lieutenants pink,
-- casters blue, the first that fits. By default the threat colour wins
-- wherever it applies (your own fight), so kill order shows before the
-- pull and on enemies fighting others; with "Kill order over threat" it
-- wins in a fight too. The rules follow Coloured Enemy Nameplates (v156, its Forever
-- branch), with one addition:
--   boss        classification "worldboss" or level "??" (-1), or
--               UnitIsBossMob (Blizzard's Forever target frame gives such a
--               unit the boss portrait). Forever's dungeon bosses are none of
--               these: Taragaman (2026-12-07) read elite, level 16,
--               UnitIsBossMob false, and everything that would set him apart
--               is secret in instances. So in dungeons bosses stay uncoloured;
--               raid bosses at "??" are purple.
--   lieutenant  rare or rare elite. Nearly all Classic dungeon trash is elite,
--               so elite alone or a level rule says nothing.
--   caster      mana: UnitPowerType 0, with a mana pool above 0 where the
--               pool can be read.
-- Names, IDs and max mana are secret in instances (seen in Ragefire Chasm,
-- 2026-12-06: UnitName and UnitPowerMax secret, power type readable), so
-- nothing here reads a name. A secret answer counts as no.
--
-- Only your own fights are coloured. An enemy that has you on no threat
-- list is coloured when it is coming for you (its target is you: a body
-- pull before the first hit) or when your pet or someone in your group is
-- on its list. An enemy that strangers are fighting keeps Blizzard's colour.
--
-- Blizzard only recolours a bar when its own colour changes, and not always
-- when an enemy drops out of combat, so a bar this addon painted is put
-- back by hand once the enemy is no longer wanted: on the unit's flag and
-- threat events, when you leave combat, and on a slow sweep for what has
-- no event.
--
-- How: CompactUnitFrame_UpdateHealthColor is post-hooked, so the colour
-- goes on right after Blizzard sets its own, whenever it does (health,
-- threat, faction updates). Only SetStatusBarColor is called: no Blizzard
-- field is written and no Blizzard function is called, since on Forever
-- either one taints the nameplate (see Core.lua).
--
-- Threat state can be secret to addon code. Then the number cannot be
-- looked at, but whether you are tanking it can be turned into a colour by
-- the game (C_CurveUtil.EvaluateColorFromBoolean), so the bar drops to two
-- colours: green and red. If even that is refused, Blizzard's colour stays.
--
-- Grey and amber are asked from the group's side: the members with an
-- assigned role, and whether the threat API says each is tanking this
-- enemy. (The enemy's own target is identity-restricted on nameplates, so
-- its role cannot be read.) Secret answers are chained through
-- C_CurveUtil.EvaluateColorFromBoolean, so the game picks the colour.

local DEFAULTS = {
	enabled = true,
	role = "auto", -- "auto", "tank" or "dps"
	dungeonRoles = true, -- bosses purple, lieutenants pink, casters blue in dungeons and raids
	killOrderFirst = false, -- false: in your own fight the threat colour wins
}

local COLORS = {
	[0] = CreateColor(0.20, 0.80, 0.20, 1), -- green
	[1] = CreateColor(1.00, 0.85, 0.00, 1), -- yellow
	[2] = CreateColor(1.00, 0.50, 0.00, 1), -- orange
	[3] = CreateColor(1.00, 0.10, 0.10, 1), -- red
}
local BOSS = CreateColor(0.64, 0.21, 0.93, 1) -- vibrant purple
local LIEUTENANT = CreateColor(1.00, 0.24, 0.71, 1) -- vibrant pink
local CASTER = CreateColor(10 / 255, 212 / 255, 1.00, 1) -- light blue, Coloured Enemy Nameplates' Forever #0AD4FF
local GREY = CreateColor(0.55, 0.55, 0.55, 1) -- tank: another tank has it
local LOOSE = CreateColor(1.00, 0.70, 0.15, 1) -- healer/damage: it is on another healer or damage dealer

local _, ns = ...
local Print, IsSecret, IsTank, ClassColor = ns.Print, ns.IsSecret, ns.IsTank, ns.ClassColor

local feature
local db

-- Whether a nameplate's unit is one this addon colours.
local function Wanted(unit)
	return UnitExists(unit) and UnitCanAttack("player", unit) and not UnitIsPlayer(unit)
		and not UnitIsDead(unit) and not UnitIsTapDenied(unit) and UnitAffectingCombat(unit)
end

-- Whether a nameplate's unit is a player you can attack. A secret answer
-- counts as no: such a bar keeps the threat rules.
local function EnemyPlayer(unit)
	if not UnitExists(unit) or not UnitCanAttack("player", unit) then
		return false
	end
	local isPlayer = UnitIsPlayer(unit)
	return not IsSecret(isPlayer) and isPlayer == true
end

-- A value when it can be read, else nil.
local function Plain(value)
	if IsSecret(value) then
		return nil
	end
	return value
end

-- BOSS, LIEUTENANT, CASTER or nil for an enemy in a dungeon or raid (see
-- the top).
local function RoleColor(unit)
	local _, kind = IsInInstance()
	if (kind ~= "party" and kind ~= "raid") or not UnitExists(unit) or not UnitCanAttack("player", unit)
		or UnitIsDead(unit) or UnitIsTapDenied(unit) then
		return nil
	end
	local isPlayer = UnitIsPlayer(unit)
	if IsSecret(isPlayer) or isPlayer then
		return nil
	end
	local classification = Plain(UnitClassification(unit))
	if classification == "worldboss" or Plain(UnitLevel(unit)) == -1
		or (UnitIsBossMob and Plain(UnitIsBossMob(unit)) == true) then
		return BOSS
	end
	if classification == "rare" or classification == "rareelite" then
		return LIEUTENANT
	end
	if Plain(UnitPowerType(unit)) ~= 0 then -- 0 is mana (Enum.PowerType.Mana)
		return nil
	end
	local pool = Plain(UnitPowerMax(unit, 0))
	if pool and pool <= 0 then
		return nil
	end
	return CASTER
end

-- Threat state 0-3 on the green-to-red scale, or nil when the game keeps
-- it secret. The second value says whether you are on the enemy's threat
-- list at all; off the list the state is "no threat", which a tank should
-- fix.
local function State(unit, tank)
	local state
	if tank then
		state = UnitThreatLeadSituation("player", unit)
	else
		state = UnitThreatSituation("player", unit)
	end
	if IsSecret(state) then
		return nil, true
	end
	if state == nil then
		return tank and 3 or 0, false
	end
	return state, true
end

-- Whether the enemy's target is you: true, false, or a secret boolean that
-- only the game can turn into a colour (see Pick).
local function OnMe(unit)
	local target = unit .. "target"
	local exists = UnitExists(target)
	if not IsSecret(exists) and not exists then
		return false
	end
	return UnitIsUnit(target, "player")
end

-- Whether your pet or someone in your group is on the enemy's threat list.
local function GroupOnList(unit)
	local function listed(member)
		if not UnitExists(member) then
			return false
		end
		local state = UnitThreatSituation(member, unit)
		return IsSecret(state) or state ~= nil
	end
	if listed("pet") then
		return true
	end
	local raid = IsInRaid()
	local count = raid and GetNumGroupMembers() or GetNumSubgroupMembers()
	for i = 1, count do
		if listed((raid and "raid" or "party") .. i) or listed((raid and "raidpet" or "partypet") .. i) then
			return true
		end
	end
	return false
end

-- Blizzard's colour for an enemy nameplate, as CompactUnitFrame_UpdateHealthColor
-- works it out for a unit this addon colours (alive, attackable, not a player).
local function BaseColor(frame, unit)
	if UnitIsTapDenied(unit) then
		return CreateColor(0.9, 0.9, 0.9, 1)
	end
	local options = frame.optionTable
	local r, g, b = UnitSelectionColor(unit, type(options) == "table" and options.colorHealthWithExtendedColors or false)
	return CreateColor(r, g, b, 1)
end

-- ifTrue or ifFalse by a flag that may be secret.
local function Pick(flag, ifTrue, ifFalse)
	if IsSecret(flag) then
		return C_CurveUtil.EvaluateColorFromBoolean(flag, ifTrue, ifFalse)
	end
	return flag and ifTrue or ifFalse
end

-- The other members of your group with an assigned role: the tanks, or
-- the healers and damage dealers. Also says whether the group has any
-- assigned tank besides you (without one, nobody can be "loose").
local function Members(wantTanks)
	local found, anyTank = {}, false
	local raid = IsInRaid()
	local count = raid and GetNumGroupMembers() or GetNumSubgroupMembers()
	for i = 1, count do
		local member = (raid and "raid" or "party") .. i
		local isMe = UnitIsUnit(member, "player")
		if IsSecret(isMe) then
			isMe = false -- harmless: only asked about enemies that are not on you
		end
		if UnitExists(member) and not isMe then
			local role = UnitGroupRolesAssigned(member)
			if not IsSecret(role) then
				anyTank = anyTank or role == "TANK"
				if (wantTanks and role == "TANK") or (not wantTanks and (role == "HEALER" or role == "DAMAGER")) then
					found[#found + 1] = member
				end
			end
		end
	end
	return found, anyTank
end

-- ifHeld when one of these members is tanking the enemy, otherwise the
-- given colour. Secret answers are chained through the game, so this
-- works for any number of members in lockdown too.
local function HeldColor(members, unit, ifHeld, otherwise)
	local color = otherwise
	for _, member in ipairs(members) do
		local isTanking = UnitDetailedThreatSituation(member, unit)
		if IsSecret(isTanking) then
			color = C_CurveUtil.EvaluateColorFromBoolean(isTanking, ifHeld, color)
		elseif isTanking then
			return ifHeld
		end
	end
	return color
end

-- Tank: red ("not on you") becomes grey when another tank has it.
local function LostColor(unit)
	local ok, color = pcall(HeldColor, (Members(true)), unit, GREY, COLORS[3])
	return ok and color or COLORS[3]
end

-- Healer or damage: green ("not on you") becomes amber when it is loose on
-- another healer or damage dealer, in a group that has a tank.
local function SafeColor(unit)
	local ok, color = pcall(function()
		local others, anyTank = Members(false)
		if not anyTank then
			return COLORS[0]
		end
		return HeldColor(others, unit, LOOSE, COLORS[0])
	end)
	return ok and color or COLORS[0]
end

-- The colour when the threat state is secret: whether you are tanking it,
-- turned into a colour by the game.
local function SecretColor(unit, tank)
	local isTanking = UnitDetailedThreatSituation("player", unit)
	if tank then
		return C_CurveUtil.EvaluateColorFromBoolean(isTanking, COLORS[0], LostColor(unit))
	end
	return C_CurveUtil.EvaluateColorFromBoolean(isTanking, COLORS[3], SafeColor(unit))
end

local painted = setmetatable({}, { __mode = "k" }) -- unit frames whose bar carries our colour

-- Put Blizzard's colour back on a bar we painted. From the hook Blizzard
-- has just done that itself.
local function Release(frame, unit, fromHook)
	if not painted[frame] then
		return
	end
	painted[frame] = nil
	if fromHook or not frame.healthBar then
		return
	end
	pcall(function()
		if UnitExists(unit) then
			frame.healthBar:SetStatusBarColor(BaseColor(frame, unit):GetRGB())
		end
	end)
end

-- The colour for an enemy in combat, or nil when the fight is not yours.
local function ColorFor(frame, unit, tank)
	local state, listed = State(unit, tank)
	if state == nil then
		return SecretColor(unit, tank)
	end
	local onMe = OnMe(unit)
	local mine = tank and COLORS[0] or COLORS[3] -- the colour of "it is on you"
	if not listed then
		local group = GroupOnList(unit)
		if not group and not IsSecret(onMe) and not onMe then
			return nil
		end
		local other = group and (tank and LostColor(unit) or SafeColor(unit)) or BaseColor(frame, unit)
		return Pick(onMe, mine, other)
	end
	if tank then
		return state == 3 and LostColor(unit) or COLORS[state] or COLORS[3]
	elseif state == 0 then
		-- No threat to speak of, but it may be heading for you all the same.
		return Pick(onMe, mine, SafeColor(unit))
	end
	return COLORS[state] or COLORS[3]
end

local function Paint(frame, fromHook)
	local unit = frame.unit
	if type(unit) ~= "string" or IsSecret(unit) or not unit:find("^nameplate") then
		return
	end
	local healthBar = frame.healthBar
	if not healthBar then
		return
	end
	local okPlayer, player = pcall(EnemyPlayer, unit)
	if okPlayer and player then
		local okClass, color = pcall(ClassColor, unit)
		if okClass and color and pcall(function() healthBar:SetStatusBarColor(color:GetRGB()) end) then
			painted[frame] = true
		else
			Release(frame, unit, fromHook)
		end
		return
	end
	local role
	if db.dungeonRoles then
		local okRole, found = pcall(RoleColor, unit)
		role = okRole and found or nil
	end
	local threat
	if not (role and db.killOrderFirst) then
		local ok, wanted = pcall(Wanted, unit)
		if ok and wanted then
			local okColor, found = pcall(ColorFor, frame, unit, IsTank())
			threat = okColor and found or nil
		end
	end
	local color
	if db.killOrderFirst then
		color = role or threat
	else
		color = threat or role
	end
	if not color then
		Release(frame, unit, fromHook)
		return
	end
	if pcall(function() healthBar:SetStatusBarColor(color:GetRGB()) end) then
		painted[frame] = true
	end
end

local function PaintHook(frame)
	if db and db.enabled then
		Paint(frame, true)
	end
end

local function PaintAll()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then
		return
	end
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		if plate.UnitFrame then
			Paint(plate.UnitFrame)
		end
	end
end


-- Put Blizzard's colour back on every bar this painted.
local function ReleaseAll()
	for frame in pairs(painted) do
		Release(frame, frame.unit, false)
	end
end

local ROLES = { auto = true, tank = true, dps = true }

local function Command(msg)
	local word = (msg or ""):lower():match("^%s*(%S*)")
	if ROLES[word] then
		db.role = word
		if db.enabled then
			PaintAll()
		end
	elseif word ~= "" and word ~= "status" then
		Print("/fplates threat on|off | auto | tank | dps   -- which way the colours run")
	end
	Print(("Threat colours %s; role: %s (%s); green means %s"):format(db.enabled and "on" or "off", db.role,
		IsTank() and "tank" or "not a tank", IsTank() and "you hold threat" or "no threat on you"))
	local unit = UnitExists("target") and "target"
	if unit and UnitCanAttack("player", unit) then
		local ok, state, listed = pcall(State, unit, IsTank())
		local okMe, onMe = pcall(OnMe, unit)
		local okGroup, group = pcall(GroupOnList, unit)
		Print(("target: in combat %s, threat state %s, you are on its list %s, it targets you %s, pet or group on its list %s"):format(
			tostring(UnitAffectingCombat(unit)),
			not ok and "error" or state == nil and "secret" or tostring(state),
			not ok and "?" or tostring(listed),
			not okMe and "error" or IsSecret(onMe) and "secret" or tostring(onMe),
			not okGroup and "error" or tostring(group)))
		-- What the kill-order colour reads, off the target's own plate.
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		local token = plate and plate.UnitFrame and plate.UnitFrame.unit
		if type(token) == "string" and not IsSecret(token) then
			local function show(f, ...)
				local okV, v = pcall(f, ...)
				return not okV and ("error " .. tostring(v)) or IsSecret(v) and "secret" or tostring(v)
			end
			local okRole, role = pcall(RoleColor, token)
			Print(("kill order (%s): instance %s, classification %s, level %s, boss mob %s, power type %s, max mana %s, colour %s"):format(token,
				show(function() return select(2, IsInInstance()) end), show(UnitClassification, token),
				show(UnitLevel, token), show(UnitIsBossMob or function() return "missing" end, token),
				show(UnitPowerType, token), show(UnitPowerMax, token, 0),
				not okRole and ("error " .. tostring(role)) or role == BOSS and "boss purple"
					or role == LIEUTENANT and "lieutenant pink" or role == CASTER and "caster blue" or "none"))
		end
	end
end

-- Its page in the options window: the role.
local function Options(page, ui)
	ui.Dropdown("role", "Role", "Which way the nameplate colours run. Enemy targets uses it too, for the colour of YOU.", {
		{ "auto", "Automatic", "Tank when the game counts you as one." },
		{ "tank", "Tank", "Green means you hold threat." },
		{ "dps", "Healer or damage", "Green means no threat on you." },
	}, nil, nil, function(value)
		db.role = value
		if db.enabled then
			PaintAll()
		end
	end)
	ui.Checkbox("dungeonRoles", "Kill order in dungeons and raids",
		"In a dungeon or raid, bosses purple, rares pink and enemies with mana blue. In your own fight the threat colour takes over, unless the next option is on.",
		nil, nil, function(value)
			db.dungeonRoles = value
			if db.enabled then
				PaintAll()
			end
		end)
	ui.Checkbox("killOrderFirst", "Kill order over threat",
		"Keep the kill-order colour in a fight too, in place of the threat colour.",
		nil, nil, function(value)
			db.killOrderFirst = value
			if db.enabled then
				PaintAll()
			end
		end)
end

local ticker

feature = ns.Feature({
	key = "threat",
	title = "Threat colours",
	tooltip = "Enemy nameplate bars coloured by your threat: green, yellow, orange, red, the other way round for a tank. Enemy players in their class colour; in dungeons and raids, bosses purple, rares pink and casters blue.",
	defaults = DEFAULTS,
	events = {
		"PLAYER_ROLES_ASSIGNED", "GROUP_ROSTER_UPDATE", "UPDATE_SHAPESHIFT_FORM", "PLAYER_TALENT_UPDATE",
		"PLAYER_REGEN_ENABLED", "UNIT_FLAGS", "UNIT_THREAT_LIST_UPDATE", "UNIT_TARGET",
	},
	Command = Command,
	Options = Options,
})

function feature.OnLoad()
	db = feature.db
end

function feature.OnLogin()
	hooksecurefunc("CompactUnitFrame_UpdateHealthColor", PaintHook)
end

function feature.Start()
	PaintAll()
	-- An enemy changing target or leaving combat does not always come
	-- with an event for its nameplate.
	ticker = C_Timer.NewTicker(0.5, PaintAll)
end

function feature.Stop()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	ReleaseAll()
end

function feature.OnEvent(event, arg)
	if event == "UNIT_FLAGS" or event == "UNIT_THREAT_LIST_UPDATE" or event == "UNIT_TARGET" then
		if type(arg) == "string" and not IsSecret(arg) and arg:find("^nameplate") then
			local plate = C_NamePlate.GetNamePlateForUnit(arg)
			if plate and plate.UnitFrame then
				Paint(plate.UnitFrame)
			end
		end
	else
		PaintAll() -- the role may have changed
	end
end
