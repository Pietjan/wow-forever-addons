-- Debuff look (/fplates debuffs): the debuff icons on a nameplate in
-- TargetDebuffs' style: time left centred along the bottom of the icon,
-- stacks centred on its top edge, no cooldown swipe.
--
-- The icons are Blizzard's (NameplateAuraItemTemplate, Blizzard_NamePlates,
-- unchanged up to build 71139). On every aura change Blizzard releases all of
-- a plate's icons from one shared pool, hands them out again to the debuff,
-- buff and crowd-control lists in that order, and ends each list with
-- Layout(). Each list's Layout is post-hooked: icons in the debuff list get
-- this look, icons in the other two get Blizzard's back, since a pooled icon
-- can move from one list to another between refreshes.
--
-- The time is the game's own countdown on the icon's Cooldown (aura times
-- are secret, so no text of our own can show them): only its font and place
-- change. Blizzard still hides it for auras longer than a minute.
--
-- The icon and its frame are also laid out on whole pixels: Blizzard asks
-- that of a plate when it is made, but its icons come from the pool later,
-- and on screenshots (2026-12-23) the frame sat a pixel off the icon, now on
-- one side, now on the other. With the rounding they line up (seen in game
-- 2026-12-23).
--
-- Only methods are called on Blizzard's regions and nothing is measured or
-- written into Blizzard's fields (see Core.lua); what this file needs to
-- remember about an icon is kept in its own weak table.

local _, ns = ...
local IsSecret = ns.IsSecret

local feature
local hooked = setmetatable({}, { __mode = "k" }) -- list frames already hooked
local styled = setmetatable({}, { __mode = "k" }) -- icon -> Blizzard's countdown font, while restyled
local snapped = setmetatable({}, { __mode = "k" }) -- icons whose pixel rounding was turned on here

-- The countdown's font: TargetDebuffs' time text, NumberFontNormal with a
-- thick outline. A named font object, as SetCountdownFont takes a name.
local TIME_FONT = "ForeverPlatesDebuffTime"
do
	local font = CreateFont(TIME_FONT)
	local file, size = NumberFontNormal:GetFont()
	font:SetFont(file, size, "THICKOUTLINE")
end

-- Rounds the icon and everything in it (mask, frame, cooldown, texts) to
-- whole pixels, as NamePlateUnitFrameMixin:OnLoad does for the plate. On its
-- own pcall: should the game refuse it, the rest of the look stays.
local function Snap(icon, on)
	if (snapped[icon] == true) == on then
		return
	end
	local ok, err = pcall(PixelUtil.SetRoundLayoutToNearestPixelRecursively, icon, on)
	if ok then
		snapped[icon] = on or nil
	elseif not feature.snapWarned then
		feature.snapWarned = true
		ns.Print(("Debuff look: icons not rounded to pixels (%s)"):format(tostring(err)))
	end
end

-- TargetDebuffs' anchors: both strings span the icon's width so the text is
-- centred on the icon, nudged 2 px right (measured there in game).
local function Restyle(icon)
	local cooldown, count = icon.Cooldown, icon.CountFrame and icon.CountFrame.Count
	if not cooldown or not count then
		return
	end
	local time = cooldown:GetCountdownFontString()
	if styled[icon] == nil then
		styled[icon] = time and time:GetFontObject() or false
	end

	cooldown:SetDrawSwipe(false)
	cooldown:SetDrawEdge(false) -- Blizzard turns the edge on again with each aura
	cooldown:SetCountdownFont(TIME_FONT)
	if time then
		time:ClearAllPoints()
		time:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", -2, 1)
		time:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 6, 1)
		time:SetJustifyH("CENTER")
		time:SetWordWrap(false)
	end

	count:SetFontObject(NumberFontNormal)
	count:ClearAllPoints()
	count:SetPoint("LEFT", icon, "TOPLEFT", -2, 0)
	count:SetPoint("RIGHT", icon, "TOPRIGHT", 6, 0)
	count:SetJustifyH("CENTER")
	count:SetWordWrap(false)

	Snap(icon, true)
end

-- Blizzard's look, from NameplateAuraItemTemplate. The countdown's own
-- anchor is set by the game, not the template; centred on the cooldown is
-- taken to be it.
local function Unstyle(icon)
	local font = styled[icon]
	if font == nil then
		return
	end
	styled[icon] = nil
	local cooldown, count = icon.Cooldown, icon.CountFrame and icon.CountFrame.Count
	if not cooldown or not count then
		return
	end
	cooldown:SetDrawSwipe(true)
	cooldown:SetDrawEdge(true)
	local name = font and font:GetName()
	if name then
		cooldown:SetCountdownFont(name)
	end
	local time = cooldown:GetCountdownFontString()
	if time then
		time:ClearAllPoints()
		time:SetPoint("CENTER", cooldown, "CENTER")
	end

	count:SetFontObject(NumberFontNormalSmall)
	count:ClearAllPoints()
	count:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 3, -2)
	count:SetJustifyH("RIGHT")

	Snap(icon, false)
end

-- The icons a list holds now: released icons get SetParent(nil).
local function Each(list, fn)
	local ok, err = pcall(function()
		for _, icon in ipairs({ list:GetChildren() }) do
			fn(icon)
		end
	end)
	if not ok and not feature.warned then
		feature.warned = true
		ns.Print(("Debuff look: %s"):format(tostring(err)))
	end
end

local function HookList(list, fn)
	if not list or hooked[list] ~= nil then
		return
	end
	hooked[list] = pcall(hooksecurefunc, list, "Layout", function(self)
		if feature.db.enabled then
			Each(self, fn)
		end
	end)
end

local function Hook(plate)
	local frame = plate and plate.UnitFrame
	if not frame or frame:IsForbidden() then
		return
	end
	local auras = frame.AurasFrame
	if not auras then
		return
	end
	HookList(auras.DebuffListFrame, Restyle)
	HookList(auras.BuffListFrame, Unstyle)
	HookList(auras.CrowdControlListFrame, Unstyle)
	return auras
end

feature = ns.Feature({
	key = "debuffs",
	title = "Debuff look",
	tooltip = "Debuff icons on nameplates show their time at the bottom and their stacks at the top, without the cooldown swipe.",
	defaults = { enabled = true },
	events = { "NAME_PLATE_UNIT_ADDED" },
})

-- Plates already in view, hooked and restyled now rather than at their
-- next aura change.
function feature.Start()
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		local auras = Hook(plate)
		if auras and auras.DebuffListFrame then
			Each(auras.DebuffListFrame, Restyle)
		end
	end
end

function feature.Stop()
	for icon in pairs(styled) do
		pcall(Unstyle, icon)
	end
end

-- A plate can get its first debuffs before this sees it: restyle them now.
function feature.OnEvent(_, unit)
	if type(unit) == "string" and not IsSecret(unit) then
		local auras = Hook(C_NamePlate.GetNamePlateForUnit(unit))
		if auras and auras.DebuffListFrame then
			Each(auras.DebuffListFrame, Restyle)
		end
	end
end
