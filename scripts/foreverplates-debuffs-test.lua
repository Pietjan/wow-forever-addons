-- Offline checks for ForeverPlates' debuff look (Debuffs.lua): a stand-in
-- nameplate whose aura lists share one icon pool and refresh the way
-- NamePlateAurasMixin.RefreshAuras does (release all, debuffs, buffs, crowd
-- control, each list ending in Layout), with the addon's files loaded as
-- the game does. Checks which icons get the look, that the cooldown edge
-- Blizzard turns on again with each aura stays off, that an icon moved to
-- the buff list gets Blizzard's look back, switching off and on, and that
-- the icon and its frame are rounded to pixels (with a copy of Blizzard's
-- PixelUtil function), the look staying when the game refuses that. Not
-- checked: how it looks in game, and whether the game keeps the countdown
-- where it is put.
--   lua5.1 scripts/foreverplates-debuffs-test.lua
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

DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) io.write("chat: " .. text .. "\n") end }
SlashCmdList = {}

local function NewFont(name)
	return { name = name, GetName = function(self) return self.name end,
		SetFont = function(self, ...) self.font = { ... } end,
		GetFont = function() return "Fonts\\ARIALN.TTF", 14 end }
end
local fonts = {}
function CreateFont(name)
	fonts[name] = NewFont(name)
	return fonts[name]
end
NumberFontNormal = NewFont("NumberFontNormal")
NumberFontNormalSmall = NewFont("NumberFontNormalSmall")
local GAME_COUNTDOWN_FONT = NewFont("GameCountdownFont")

-- Regions and frames: every method nobody needs does nothing.
local function Methods(t)
	setmetatable(t, { __index = function() return function() end end })
	return t
end

local refuseRounding = false
local function SetRound(self, on)
	if refuseRounding then error("refused") end
	self.rounded = on
end

-- Blizzard_SharedXML/PixelUtil.lua, build 71346.
PixelUtil = {}
function PixelUtil.SetRoundLayoutToNearestPixelRecursively(frame, enabled)
	frame:SetRoundLayoutToNearestPixel(enabled)
	for _, region in ipairs({ frame:GetRegions() }) do
		region:SetRoundLayoutToNearestPixel(enabled)
	end
	for _, child in ipairs({ frame:GetChildren() }) do
		PixelUtil.SetRoundLayoutToNearestPixelRecursively(child, enabled)
	end
end

local function NewRegion()
	local r = Methods({ points = {} })
	r.ClearAllPoints = function(self) self.points = {} end
	r.SetPoint = function(self, point, relative, relativePoint, x, y)
		table.insert(self.points, { point, relative, relativePoint, x, y })
	end
	r.SetJustifyH = function(self, j) self.justify = j end
	r.SetFontObject = function(self, f) self.fontObject = f end
	r.GetFontObject = function(self) return self.fontObject end
	r.SetRoundLayoutToNearestPixel = SetRound
	return r
end

local frames = {}
local function NewFrame(parent)
	local f = Methods({ events = {}, scripts = {}, parent = parent, shown = true })
	f.RegisterEvent = function(self, e) self.events[e] = true end
	f.UnregisterEvent = function(self, e) self.events[e] = nil end
	f.SetScript = function(self, what, fn) self.scripts[what] = fn end
	f.IsForbidden = function() return false end
	f.IsShown = function(self) return self.shown end
	f.SetParent = function(self, p) self.parent = p end
	f.SetRoundLayoutToNearestPixel = SetRound
	f.regions = {}
	f.GetRegions = function(self) return unpack(self.regions) end
	f.GetChildren = function(self)
		local list = {}
		for _, child in ipairs(frames) do
			if child.parent == self then list[#list + 1] = child end
		end
		return unpack(list)
	end
	frames[#frames + 1] = f
	return f
end
function CreateFrame(_, _, parent) return NewFrame(parent) end
function hooksecurefunc(t, name, fn)
	local original = t[name]
	t[name] = function(...)
		local r = original(...)
		fn(...)
		return r
	end
end

-- NameplateAuraItemTemplate: icon, Cooldown (swipe and edge on), and the
-- stack count bottom right in NumberFontNormalSmall.
local function NewIcon(pool)
	local icon = NewFrame(nil)
	local cooldown = NewFrame(icon)
	cooldown.swipe, cooldown.edge = true, true
	cooldown.countdown = NewRegion()
	cooldown.countdown.fontObject = GAME_COUNTDOWN_FONT
	cooldown.countdown:SetPoint("CENTER", cooldown, "CENTER")
	cooldown.SetDrawSwipe = function(self, on) self.swipe = on end
	cooldown.SetDrawEdge = function(self, on) self.edge = on end
	cooldown.GetCountdownFontString = function(self) return self.countdown end
	cooldown.SetCountdownFont = function(self, name)
		self.countdown.fontObject = fonts[name] or (name == "GameCountdownFont" and GAME_COUNTDOWN_FONT) or name
	end
	icon.Cooldown = cooldown
	icon.CountFrame = NewFrame(icon)
	local count = NewRegion()
	count.fontObject = NumberFontNormalSmall
	count:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 3, -2)
	count.justify = "RIGHT"
	icon.CountFrame.Count = count
	icon.regions = { NewRegion(), NewRegion(), NewRegion() } -- art, mask, frame
	icon.CountFrame.regions = { count }
	-- NamePlateAuraItemMixin.SetAura: CooldownFrame_Set turns the edge on.
	icon.SetAura = function(self) self.Cooldown.edge = true end
	pool[#pool + 1] = icon
	return icon
end

-- One nameplate as Blizzard_NamePlates.xml builds it (forever branch).
local function NewPlate()
	local plate = NewFrame()
	local unitFrame = NewFrame(plate)
	plate.UnitFrame = unitFrame
	local auras = NewFrame(unitFrame)
	unitFrame.AurasFrame = auras
	for _, key in ipairs({ "DebuffListFrame", "BuffListFrame", "CrowdControlListFrame" }) do
		auras[key] = NewFrame(auras)
		auras[key].Layout = function() end -- GridLayoutFrame's
	end
	auras.pool = {}
	return plate
end

-- NamePlateAurasMixin.RefreshAuras: release every icon, then hand them out
-- again in pool order to debuffs, buffs, crowd control, Layout after each.
local function refresh(plate, debuffs, buffs)
	local auras = plate.UnitFrame.AurasFrame
	for _, icon in ipairs(auras.pool) do
		icon.parent = nil
	end
	local used = 0
	local function fill(list, n)
		for _ = 1, n do
			used = used + 1
			local icon = auras.pool[used] or NewIcon(auras.pool)
			icon:SetAura()
			icon.parent = list
		end
		list:Layout()
	end
	fill(auras.DebuffListFrame, debuffs)
	fill(auras.BuffListFrame, buffs or 0)
	fill(auras.CrowdControlListFrame, 0)
end

local plates = {}
C_NamePlate = {
	GetNamePlateForUnit = function(unit) return plates[unit] end,
	GetNamePlates = function()
		local list = {}
		for _, plate in pairs(plates) do list[#list + 1] = plate end
		return list
	end,
}

local function fire(event, ...)
	for _, f in ipairs(frames) do
		if f.events[event] and f.scripts.OnEvent then
			f.scripts.OnEvent(f, event, ...)
		end
	end
end

-- The addon ------------------------------------------------------------------

local function load()
	frames, plates = {}, {}
	ForeverPlatesDB = nil
	local ns = { RegisterSettings = function() end }
	for _, file in ipairs({ "Core.lua", "Debuffs.lua" }) do
		assert(loadfile(dir .. file))("ForeverPlates", ns)
	end
	fire("ADDON_LOADED", "ForeverPlates")
	fire("PLAYER_LOGIN")
end

local function show(unit, plate)
	plate = plate or NewPlate()
	plates[unit] = plate
	fire("NAME_PLATE_UNIT_ADDED", unit)
	return plate
end

local function icons(plate, key)
	return { plate.UnitFrame.AurasFrame[key]:GetChildren() }
end

local function at(region, i)
	local p = region.points[i]
	return p and (p[1] .. ">" .. tostring(p[3])) or "none"
end

-- The icon, its art, mask and frame, its cooldown and its stack count.
local function rounded(icon)
	local n = 0
	for _, r in ipairs({ icon, icon.regions[1], icon.regions[2], icon.regions[3], icon.Cooldown, icon.CountFrame, icon.CountFrame.Count }) do
		if r.rounded == true then n = n + 1 end
	end
	return n
end

local function looksRestyled(t, icon)
	check(t .. ": rounded to pixels", rounded(icon) == (refuseRounding and 0 or 7), rounded(icon))
	local cd, time, count = icon.Cooldown, icon.Cooldown.countdown, icon.CountFrame.Count
	check(t .. ": no swipe", cd.swipe == false)
	check(t .. ": no edge", cd.edge == false)
	check(t .. ": time in the thick-outline font", time.fontObject == fonts.ForeverPlatesDebuffTime)
	check(t .. ": time along the bottom", at(time, 1) == "BOTTOMLEFT>BOTTOMLEFT" and at(time, 2) == "BOTTOMRIGHT>BOTTOMRIGHT"
		and time.points[1][2] == icon, at(time, 1) .. " " .. at(time, 2))
	check(t .. ": time centred", time.justify == "CENTER")
	check(t .. ": stacks on the top edge", at(count, 1) == "LEFT>TOPLEFT" and at(count, 2) == "RIGHT>TOPRIGHT",
		at(count, 1) .. " " .. at(count, 2))
	check(t .. ": stacks centred", count.justify == "CENTER")
	check(t .. ": stacks in NumberFontNormal", count.fontObject == NumberFontNormal)
end

local function looksBlizzard(t, icon)
	check(t .. ": not rounded", rounded(icon) == 0, rounded(icon))
	local cd, time, count = icon.Cooldown, icon.Cooldown.countdown, icon.CountFrame.Count
	check(t .. ": swipe", cd.swipe == true)
	check(t .. ": edge", cd.edge == true)
	check(t .. ": game's countdown font", time.fontObject == GAME_COUNTDOWN_FONT, time.fontObject and time.fontObject.name)
	check(t .. ": time centred on the cooldown", #time.points == 1 and at(time, 1) == "CENTER>CENTER", at(time, 1))
	check(t .. ": stacks bottom right", #count.points == 1 and at(count, 1) == "BOTTOMRIGHT>BOTTOMRIGHT", at(count, 1))
	check(t .. ": stacks right-justified", count.justify == "RIGHT")
	check(t .. ": stacks in NumberFontNormalSmall", count.fontObject == NumberFontNormalSmall)
end

-- Cases ----------------------------------------------------------------------

local function debuffsRestyled(t)
	load()
	local plate = show("nameplate1")
	refresh(plate, 2, 1)
	local debuffs = icons(plate, "DebuffListFrame")
	check(t .. ": two debuff icons", #debuffs == 2, #debuffs)
	for i, icon in ipairs(debuffs) do
		looksRestyled(t .. ", debuff " .. i, icon)
	end
	looksBlizzard(t .. ", the buff", icons(plate, "BuffListFrame")[1])
end

local function edgeStaysOff(t)
	load()
	local plate = show("nameplate1")
	refresh(plate, 1)
	refresh(plate, 1)
	looksRestyled(t, icons(plate, "DebuffListFrame")[1])
end

local function iconMovesToBuffs(t)
	-- Pool order: the icon that was a debuff is a buff after the debuff goes.
	load()
	local plate = show("nameplate1")
	refresh(plate, 1, 0)
	local icon = icons(plate, "DebuffListFrame")[1]
	refresh(plate, 0, 1)
	check(t .. ": same icon now a buff", icons(plate, "BuffListFrame")[1] == icon)
	looksBlizzard(t, icon)
	refresh(plate, 1, 0)
	looksRestyled(t .. ", a debuff again", icon)
end

local function debuffsAlreadyThere(t)
	load()
	local plate = NewPlate()
	refresh(plate, 1)
	show("nameplate1", plate)
	looksRestyled(t, icons(plate, "DebuffListFrame")[1])
end

local function switchedOffAndOn(t)
	load()
	local plate = show("nameplate1")
	refresh(plate, 1)
	local icon = icons(plate, "DebuffListFrame")[1]
	SlashCmdList.FOREVERPLATES("debuffs off")
	looksBlizzard(t .. ", off", icon)
	refresh(plate, 1)
	looksBlizzard(t .. ", off after a refresh", icon)
	SlashCmdList.FOREVERPLATES("debuffs on")
	looksRestyled(t .. ", on again", icon)
end

local function twoPlates(t)
	load()
	local a = show("nameplate1")
	local b = show("nameplate2")
	refresh(a, 1)
	refresh(b, 0, 1)
	looksRestyled(t .. ", debuffed plate", icons(a, "DebuffListFrame")[1])
	looksBlizzard(t .. ", buffed plate", icons(b, "BuffListFrame")[1])
end

local function roundingRefused(t)
	load()
	refuseRounding = true
	local plate = show("nameplate1")
	refresh(plate, 2)
	for i, icon in ipairs(icons(plate, "DebuffListFrame")) do
		looksRestyled(t .. ", debuff " .. i, icon)
	end
	refuseRounding = false
	refresh(plate, 2)
	looksRestyled(t .. ", allowed again", icons(plate, "DebuffListFrame")[1])
end

debuffsRestyled("debuffs restyled, buffs not")
edgeStaysOff("edge stays off after Blizzard turns it on")
iconMovesToBuffs("pooled icon moves between lists")
debuffsAlreadyThere("debuffs already there when the plate shows")
switchedOffAndOn("switched off and on")
twoPlates("two plates")
roundingRefused("the game refuses the rounding")

io.write(("%d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
