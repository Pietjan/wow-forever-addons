-- Threat numbers (/fplates numbers): your threat on an enemy as a
-- percentage, right of its nameplate's health bar, or right of the level
-- box while that shows (OnShow/OnHide hooked on it, as Enemy targets does
-- with the cast bar), or right of the crowd-control icons (a charge's stun,
-- say) while there are any. Blizzard puts those icons in the plate's
-- AurasFrame.CrowdControlListFrame, right of the level box or bar; an icon
-- is a child of that list only while it shows (released icons lose their
-- parent), so the list's child count says whether there are any, without
-- measuring anything. Only in a party or raid, or with a pet out: alone,
-- every mob is on you and the numbers say nothing.
--
-- The number is the one Blizzard puts on the target frame (Options >
-- Combat, numeric threat), worked out the same way in
-- UnitFrame_UpdateThreatIndicator: while it is not on you, your threat as
-- a percentage of the threat of whoever it is on (melee pull it from them
-- at 110, ranged at 130); while it is on you, UnitThreatPercentageOfLead
-- (undocumented; by its name your threat against whoever is second, not
-- checked in game). No number when it is 0 or nil (you are not on its
-- list), and none on "minus" mobs, as Blizzard does.
--
-- Threat values are secret to addon code on bosses (and wherever else the
-- game says ShouldUnitThreatValuesBeSecret). The number cannot be looked at
-- then, but SetFormattedText takes a secret number and the game writes it.
-- Whether it is on you may be secret too: then the plate has both numbers
-- and SetAlphaFromBoolean lets the game show the right one. A secret 0
-- cannot be told from any other number, so on bosses a 0% can show.
--
-- As a tank (the role of Threat colours), the numbers in view are compared
-- and the lowest is written in orange, the others in grey: the enemy to
-- work on. Both kinds of number are read as one scale, lower meaning a
-- weaker hold; that rests on the reading of UnitThreatPercentageOfLead
-- above. It takes two numbers to compare, and a secret number cannot be
-- compared, so those stay white. An enemy that does not have you on its
-- list has no number and is never picked: its bar colour says so.
--
-- Like Enemy targets, the text is a FontString on a frame of this file's
-- own, parented to the nameplate; nothing on the plate is written or
-- measured. Updates come from the threat events of nameplate units and a
-- 0.5 s sweep.

local _, ns = ...
local IsSecret, Shared, IsTank = ns.IsSecret, ns.Shared, ns.IsTank

local SWEEP = 0.5
local SIZE = 0.85 -- of the nameplate name's height, as Enemy targets
local FORMAT = "%.0f%%"
-- Number colours. PLAIN is the nameplate font's own: SystemFont_NamePlate
-- names no colour, so white.
local PLAIN = { 1.00, 1.00, 1.00 }
local FOCUS = { 1.00, 0.50, 0.00 } -- as a tank: the lowest number in view
local REST = { 0.60, 0.60, 0.60 } -- as a tank: the others

-- The recorder (see Recorder below): how many logins it keeps, how many
-- sample lines per login, a line every so many sweeps, plates per line.
local SESSIONS, SAMPLES, SAMPLE_EVERY, SAMPLE_PLATES = 6, 60, 4, 8
local ERRORS = 5 -- different errors kept per login

local feature
local labels = {} -- nameplate -> our frame
local lastError -- the last error caught, for /fplates numbers
local ticker
local session -- this login's entry in the record

local function Note(err)
	lastError = tostring(err)
	if not session then
		return
	end
	local errors = session.errors
	if errors[lastError] then
		errors[lastError] = errors[lastError] + 1
	elseif session.errorKinds < ERRORS then
		errors[lastError] = 1
		session.errorKinds = session.errorKinds + 1
	end
end

local function ApplyFont(frame)
	local object, height = ns.NamePlateFont()
	local key = object .. ":" .. tostring(height)
	if frame.fontKey == key then
		return
	end
	frame.fontKey = key
	frame.tint = nil -- a new font object may bring its own colour: tint again
	for _, text in ipairs({ frame.behind, frame.ahead }) do
		text:SetFontObject(object)
		if type(height) == "number" and height > 0 then
			text:SetTextHeight(height * SIZE)
		end
	end
end

local function LabelFor(plate)
	local frame = labels[plate]
	if frame then
		return frame
	end
	frame = CreateFrame("Frame", nil, plate)
	frame:SetSize(1, 1)
	local okLevel, level = pcall(plate.GetFrameLevel, plate)
	if okLevel and type(level) == "number" and not IsSecret(level) then
		frame:SetFrameLevel(level + 110)
	end
	-- behind: your share of the threat of whoever it is on; ahead: your lead
	-- while it is on you. Only one shows.
	local behind = frame:CreateFontString(nil, "OVERLAY", "SystemFont_NamePlate")
	local ahead = frame:CreateFontString(nil, "OVERLAY", "SystemFont_NamePlate")
	local unitFrame = plate.UnitFrame
	local health = unitFrame and unitFrame.HealthBarsContainer
	local level = unitFrame and unitFrame.PlayerLevelDiffFrame
	local auras = unitFrame and unitFrame.AurasFrame
	frame.cc = auras and auras.CrowdControlListFrame
	local levelShown = false

	-- Right of the crowd-control icons while there are any, else right of
	-- the level box while it shows, else right of the health bar.
	local function Anchor()
		for _, text in ipairs({ behind, ahead }) do
			text:ClearAllPoints()
			if frame.ccShown then
				text:SetPoint("LEFT", frame.cc, "RIGHT", 3, 0)
			elseif levelShown and level then
				text:SetPoint("LEFT", level, "RIGHT", 3, 0)
			elseif health then
				-- More room than beside the level box: the bar's border art
				-- reaches past its container.
				text:SetPoint("LEFT", health, "RIGHT", 6, 0)
			else
				text:SetPoint("LEFT", plate, "RIGHT", 0, 0)
			end
		end
	end
	for _, text in ipairs({ behind, ahead }) do
		text:SetJustifyH("LEFT")
		text:SetWordWrap(false)
	end
	frame.Anchor = Anchor
	Anchor()
	if level then
		-- HookScript runs after Blizzard's own handler and only moves our
		-- text. Guarded: should Forever refuse it, the text stays beside
		-- the health bar.
		local okHook, err = pcall(function()
			level:HookScript("OnShow", function() levelShown = true; Anchor() end)
			level:HookScript("OnHide", function() levelShown = false; Anchor() end)
		end)
		if not okHook then
			Note(err)
		end
		local okShown, shown = pcall(level.IsShown, level)
		if okShown and not IsSecret(shown) and shown == true then
			levelShown = true
			Anchor()
		end
	end
	frame.behind, frame.ahead = behind, ahead
	frame:Hide()
	labels[plate] = frame
	return frame
end

-- Move the numbers beside the crowd-control icons when they come or go.
local function FollowIcons(frame)
	local cc = frame.cc
	local any = false
	if cc then
		local okShown, shown = pcall(cc.IsShown, cc)
		local okCount, count = pcall(cc.GetNumChildren, cc)
		any = okShown and okCount and not IsSecret(shown) and not IsSecret(count)
			and shown == true and type(count) == "number" and count > 0
	end
	if frame.ccShown ~= any then
		frame.ccShown = any
		frame.Anchor()
	end
end

-- Fill one plate's numbers; false when there is nothing to show. The second
-- value is the number shown, for comparing plates; nil when it is secret.
-- For the recorder: frame.mark says whether it is on you (T, F, or S for
-- secret) and frame.secretNumber whether the number could not be read.
local function Fill(frame, unit)
	frame.mark, frame.secretNumber = nil, false
	ApplyFont(frame)
	FollowIcons(frame)
	if not Shared() then
		return false
	end
	if not UnitExists(unit) or not UnitCanAttack("player", unit) or UnitIsDead(unit) then
		return false
	end
	local class = UnitClassification(unit)
	if not IsSecret(class) and class == "minus" then
		return false
	end
	local isTanking, _, _, raw = UnitDetailedThreatSituation("player", unit)
	if isTanking == nil then
		return false -- not on its threat list
	end
	local behind, ahead = frame.behind, frame.ahead
	if IsSecret(isTanking) then
		frame.mark, frame.secretNumber = "S", true
		-- The game picks which of the two is visible.
		behind:SetFormattedText(FORMAT, raw)
		ahead:SetFormattedText(FORMAT, UnitThreatPercentageOfLead("player", unit))
		ahead:SetAlphaFromBoolean(isTanking)
		behind:SetAlphaFromBoolean(isTanking, 0, 255)
		return true
	end
	frame.mark = isTanking and "T" or "F"
	local display = isTanking and UnitThreatPercentageOfLead("player", unit) or raw
	if not IsSecret(display) and (not display or display == 0) then
		return false
	end
	behind:SetFormattedText(FORMAT, display)
	behind:SetAlpha(1)
	ahead:SetAlpha(0)
	if IsSecret(display) then
		frame.secretNumber = true
		return true
	end
	return true, display
end

local function Tint(frame, colour)
	if frame.tint == colour then
		return
	end
	frame.tint = colour
	frame.behind:SetTextColor(colour[1], colour[2], colour[3])
	frame.ahead:SetTextColor(colour[1], colour[2], colour[3])
end

-- Whether a number still has the colour it was given; true when that
-- cannot be told.
local function Kept(frame, colour)
	local ok, r, g, b = pcall(frame.behind.GetTextColor, frame.behind)
	if not ok or IsSecret(r) or type(r) ~= "number" then
		return true
	end
	return math.abs(r - colour[1]) < 0.02 and math.abs(g - colour[2]) < 0.02 and math.abs(b - colour[3]) < 0.02
end

-- Colour the numbers in view: as a tank with two or more to compare, the
-- lowest in FOCUS (every plate that ties for it) and the others in REST.
-- With verify (the sweep), a number whose colour was changed behind our
-- back is counted for the recorder and coloured again. Returns whether you
-- count as tank and the lowest number, nil when none is picked.
local function Rank(verify)
	local tank = IsTank()
	local low
	if tank then
		local count = 0
		for _, frame in pairs(labels) do
			local value = frame.value
			if value then
				count = count + 1
				if not low or value < low then
					low = value
				end
			end
		end
		if count < 2 then
			low = nil
		end
	end
	for _, frame in pairs(labels) do
		local value = frame.value
		local colour = (not low or not value) and PLAIN or value == low and FOCUS or REST
		if verify and frame.showing and frame.tint == colour and not Kept(frame, colour) then
			frame.tint = nil
			if session then
				session.lost = session.lost + 1
			end
		end
		Tint(frame, colour)
	end
	return tank, low
end

local function Clear(frame)
	frame.value = nil
	frame.showing = false
	frame:Hide()
end

-- One plate's number, not yet compared with the others.
local function Refresh(unit)
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if not plate then
		return
	end
	local okFrame, frame = pcall(LabelFor, plate)
	if not okFrame then
		Note(frame)
		return
	end
	local ok, shown, value = pcall(Fill, frame, unit)
	if not ok then
		Note(shown)
	end
	local visible = ok and shown == true
	frame.unit = unit
	frame.showing = visible
	frame.value = visible and value or nil
	frame:SetShown(visible)
end

-- Recorder -------------------------------------------------------------------
-- What the sweeps saw, kept with the settings (ForeverPlatesDB.numbers.record)
-- so a fight can be looked at afterwards without typing anything in it: the
-- saved file is written at /reload and at logout. One entry per login or
-- reload that saw a number, the last SESSIONS of them. An entry counts,
-- over every sweep with a number in view: the sweeps, those with you as
-- tank, those with two or more numbers, the numbers, the ones that could be
-- read, the secret ones, the sweeps with an orange pick, and colours found
-- changed. Every SAMPLE_EVERYth sweep with two or more numbers also leaves
-- a line with what each plate gave: on you, the raw percentage, the lead,
-- your raw threat, the highest raw threat of anyone else in your group,
-- whether the game says the values are restricted, and the colour given.

-- A value for a sample line: "S" for a secret one, "-" for none.
local function Text(value, format)
	if IsSecret(value) then
		return "S"
	elseif value == nil then
		return "-"
	elseif type(value) == "number" then
		return (format or "%.0f"):format(value)
	end
	return tostring(value)
end

-- The highest raw threat on an enemy among your pet and your group, without
-- you; "S" when one of them is secret.
local function TopOther(unit)
	local top, secret
	local function look(member)
		if not UnitExists(member) then
			return
		end
		local isMe = UnitIsUnit(member, "player")
		if not IsSecret(isMe) and isMe then
			return
		end
		local _, _, _, _, value = UnitDetailedThreatSituation(member, unit)
		if IsSecret(value) then
			secret = true
		elseif type(value) == "number" and (not top or value > top) then
			top = value
		end
	end
	look("pet")
	local raid = IsInRaid()
	local count = raid and GetNumGroupMembers() or GetNumSubgroupMembers()
	for i = 1, count do
		look((raid and "raid" or "party") .. i)
		look((raid and "raidpet" or "partypet") .. i)
	end
	return secret and "S" or top
end

local function SampleLine(tank, low)
	local name, kind = GetInstanceInfo()
	local parts = { ("%s %s/%s tank=%s low=%s"):format(date("%H:%M:%S"), Text(name), Text(kind), tostring(tank), Text(low, "%.1f")) }
	for _, frame in pairs(labels) do
		if frame.showing and frame.unit then
			local unit = frame.unit
			local _, _, _, raw, mine = UnitDetailedThreatSituation("player", unit)
			local restricted = "?"
			if C_Secrets and C_Secrets.ShouldUnitThreatValuesBeSecret then
				local ok, answer = pcall(C_Secrets.ShouldUnitThreatValuesBeSecret, "player", unit)
				restricted = ok and Text(answer) or "error"
			end
			parts[#parts + 1] = ("on=%s raw=%s lead=%s mine=%s other=%s restricted=%s colour=%s"):format(
				frame.mark or "-", Text(raw, "%.1f"), Text(UnitThreatPercentageOfLead("player", unit), "%.1f"),
				Text(mine), Text(TopOther(unit)), restricted,
				frame.tint == FOCUS and "orange" or frame.tint == REST and "grey" or "white")
			if #parts > SAMPLE_PLATES then
				break
			end
		end
	end
	return table.concat(parts, " | ")
end

-- Count one sweep, and leave a sample line when it is time for one.
local function Record(tank, low)
	if not session then
		return
	end
	local numbers, readable, secretOnYou, secretNumber = 0, 0, 0, 0
	for _, frame in pairs(labels) do
		if frame.showing then
			numbers = numbers + 1
			readable = readable + (frame.value and 1 or 0)
			secretOnYou = secretOnYou + (frame.mark == "S" and 1 or 0)
			secretNumber = secretNumber + (frame.secretNumber and 1 or 0)
		end
	end
	if numbers == 0 then
		return
	end
	session.sweeps = session.sweeps + 1
	session.tank = session.tank + (tank and 1 or 0)
	session.numbers = session.numbers + numbers
	session.readable = session.readable + readable
	session.secretOnYou = session.secretOnYou + secretOnYou
	session.secretNumber = session.secretNumber + secretNumber
	session.picked = session.picked + (low and 1 or 0)
	if numbers < 2 then
		return
	end
	session.multi = session.multi + 1
	if #session.samples < SAMPLES and (session.multi - 1) % SAMPLE_EVERY == 0 then
		local ok, line = pcall(SampleLine, tank, low)
		session.samples[#session.samples + 1] = ok and line or ("error: " .. tostring(line))
	end
end

-- A fresh entry for this login; entries that saw nothing make room first.
local function NewSession()
	local record = feature.db.record
	if type(record) ~= "table" then
		record = {}
		feature.db.record = record
	end
	for i = #record, 1, -1 do
		if (record[i].sweeps or 0) == 0 then
			table.remove(record, i)
		end
	end
	while #record >= SESSIONS do
		table.remove(record, 1)
	end
	session = {
		started = date("%Y-%m-%d %H:%M:%S"),
		sweeps = 0, tank = 0, multi = 0, numbers = 0, readable = 0, secretOnYou = 0, secretNumber = 0,
		picked = 0, lost = 0, errors = {}, errorKinds = 0, samples = {},
	}
	record[#record + 1] = session
end

-- The newest entry that saw a number, in one line.
local function RecordLine()
	local record = feature.db.record or {}
	for i = #record, 1, -1 do
		local s = record[i]
		if (s.sweeps or 0) > 0 then
			return ("record since %s: %d sweeps (%d as tank, %d with two or more numbers), %d numbers (%d readable, %d secret), orange picked in %d sweeps, colour lost %d times, %d sample lines"):format(
				s.started, s.sweeps, s.tank, s.multi, s.numbers, s.readable, s.secretNumber, s.picked, s.lost, #s.samples)
		end
	end
	return "record: no number seen yet"
end

local function Update(unit)
	Refresh(unit)
	Rank()
end

-- With sweep, the ticker's turn: colours are checked and the turn recorded.
local function UpdateAll(sweep)
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		local unit = plate.UnitFrame and plate.UnitFrame.unit
		if type(unit) == "string" and not IsSecret(unit) then
			Refresh(unit)
		elseif labels[plate] then
			Clear(labels[plate])
		end
	end
	local tank, low = Rank(sweep)
	if sweep then
		Record(tank, low)
	end
end

local function Sweep()
	UpdateAll(true)
end

-- /fplates numbers: what the feature sees on your target.
local function Report()
	local Say = ns.Print
	Say("Threat numbers " .. (feature.db.enabled and "on" or "off; /fplates numbers on")
		.. (Shared() and "" or " (shown only in a group or with a pet out)"))
	Say(RecordLine())
	if UnitExists("target") and UnitCanAttack("player", "target") then
		local ok, isTanking, status, scaled, raw = pcall(UnitDetailedThreatSituation, "player", "target")
		local okLead, lead = pcall(UnitThreatPercentageOfLead, "player", "target")
		local function show(v)
			return IsSecret(v) and "secret" or tostring(v)
		end
		Say(("target: on you %s, status %s, scaled %s%%, raw %s%%, lead %s%%"):format(
			ok and show(isTanking) or "error", ok and show(status) or "?", ok and show(scaled) or "?",
			ok and show(raw) or "?", okLead and show(lead) or "error"))
	end
	Say("last error: " .. (lastError or "none"))
end

feature = ns.Feature({
	key = "numbers",
	title = "Threat numbers",
	tooltip = "In a group or with a pet out, your threat on each enemy as a percentage, right of its health bar, level box and crowd-control icons: the number Blizzard shows on the target frame. As a tank, the lowest number in view is orange and the others grey: the enemy to work on.",
	defaults = { enabled = true },
	events = {
		"NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE",
		"UNIT_AURA", "GROUP_ROSTER_UPDATE",
	},
	unitEvents = { { "UNIT_PET", "player" } },
	Command = Report,
})

function feature.Start()
	NewSession()
	ticker = C_Timer.NewTicker(SWEEP, Sweep)
	UpdateAll()
end

function feature.Stop()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	for _, frame in pairs(labels) do
		Clear(frame)
	end
end

function feature.OnEvent(event, unit)
	if event == "NAME_PLATE_UNIT_REMOVED" then
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		if plate and labels[plate] then
			Clear(labels[plate])
			Rank()
		end
	elseif type(unit) == "string" and not IsSecret(unit) and unit:find("^nameplate") then
		Update(unit)
	elseif event ~= "UNIT_AURA" then
		-- Your threat situation, your group or your pet: any plate may change.
		UpdateAll()
	end
end
