-- Events, my own state, automatic assignment and slash commands.
--
-- Automatic assignment (no click needed):
--   * the group leader's Blessings splits everything whenever the set of
--     paladins changes, as does a paladin on their own;
--   * any other paladin fills their own empty row with what nobody gives
--     yet, and redoes that fill when the paladins change, until they edit
--     the row by hand.
-- Assignments always go out as PallyPower messages.
local addonName, ns = ...

local IsSecret = issecretvalue or function() return false end

ns.knowsGreater = {}
ns.isPaladin = false

local dirty = {} -- unit -> true when its auras changed
local allDirty = true
local rosterDirty = true
local autoAt -- GetTime() when automatic assignment should run
local lastSignature
local REFRESH = 0.5

local function Print(fmt, ...)
	DEFAULT_CHAT_FRAME:AddMessage("|cfff58cbaBlessings|r: " .. string.format(fmt, ...))
end
ns.Print = Print

local function IsKnown(id)
	if C_SpellBook and C_SpellBook.IsSpellKnown then
		local ok, known = pcall(C_SpellBook.IsSpellKnown, id)
		return ok and known == true
	end
	return IsSpellKnown and IsSpellKnown(id) or false
end

local function Symbols()
	local ok, n = pcall(C_Item.GetItemCount, ns.SYMBOL_OF_KINGS)
	if ok and type(n) == "number" and not IsSecret(n) then
		return n
	end
	return 0
end

local function SaveMyRow()
	if ns.testMode then
		return
	end
	local row = ns.Row(ns.me)
	ns.char.row = {}
	for c = 1, ns.NUM_CLASSES do
		ns.char.row[c] = row[c]
	end
	-- My per-player overrides: { [class] = { [target] = blessing } }.
	ns.char.normal = {}
	for class, targets in pairs(ns.normal[ns.me] or {}) do
		for target, b in pairs(targets) do
			ns.char.normal[class] = ns.char.normal[class] or {}
			ns.char.normal[class][target] = b
		end
	end
end

-- Who I am, by full name ("First Last"). The surname is not always there at
-- load, so this runs again when entering the world; my row moves with it.
local function SetMe()
	local name = ns.Key(GetUnitName("player", true)) or ns.Key(UnitName("player"))
	if not name or name == ns.me then
		return
	end
	local old = ns.me
	ns.me = name
	if old then
		ns.assign[name] = ns.assign[old]
		ns.pallys[name] = ns.pallys[old]
		ns.normal[name] = ns.normal[old]
		ns.assign[old], ns.pallys[old], ns.normal[old] = nil, nil, nil
	end
end

function ns.ScanSpells()
	local _, class = UnitClass("player")
	ns.isPaladin = (class == "PALADIN")
	if not ns.isPaladin then
		ns.pallys[ns.me] = nil
		return
	end
	local p = ns.pallys[ns.me] or {}
	p.ranks = {}
	for b = 1, ns.NUM_BLESSINGS do
		p.ranks[b] = ns.KnownRank(b, IsKnown)
		ns.knowsGreater[b] = ns.KnowsGreater(b, IsKnown)
	end
	p.free = ns.char.free and true or false
	p.symbols = Symbols()
	ns.pallys[ns.me] = p
end

-- My state to the group, or to one paladin who asked.
function ns.SendSelf(target)
	if not ns.Channel() then
		return
	end
	if ns.leaders[ns.me] then
		ns.Send("PPLEADER " .. ns.me)
	end
	if not ns.isPaladin or not ns.pallys[ns.me] then
		return
	end
	local p = ns.pallys[ns.me]
	ns.Send(ns.EncodeSelf(p.ranks, ns.Row(ns.me)), target)
	ns.Send(ns.EncodeASelf(), target)
	for _, msg in ipairs(ns.EncodeNAssign(ns.me)) do
		ns.Send(msg, target)
	end
	ns.Send(ns.EncodeFree(p.free, p.symbols), target)
end

function ns.SetFree(free)
	ns.char.free = free and true or false
	if ns.pallys[ns.me] then
		ns.pallys[ns.me].free = ns.char.free
		ns.Send(ns.EncodeFree(ns.char.free, ns.pallys[ns.me].symbols))
	end
end

-- Called when a row changed here (a click in the grid).
function ns.AssignmentsChanged(name)
	if name == ns.me then
		ns.char.autoFilled = false
		SaveMyRow()
	end
	allDirty = true
	ns.DrawGrid()
end

local function Signature(names)
	return table.concat(names, ",")
end

-- Splits the blessings. "manual" when the button was pressed: then any
-- row I may change is redone; otherwise only what the rules at the top
-- allow. Changed rows go out as PASSIGN.
function ns.RunAutoAssign(manual)
	local names = ns.GroupPaladins()
	if #names == 0 then
		if manual then
			Print("no paladins in the group yet.")
		end
		return
	end
	local mine, all = {}, true
	for _, name in ipairs(names) do
		if ns.MayAssign(ns.me, name) then
			mine[#mine + 1] = name
		else
			all = false
		end
	end
	if #mine == 0 then
		return
	end
	local changed = {}
	if all then
		local rows = ns.AutoAssign(names)
		for name, row in pairs(rows) do
			local cur = ns.Row(name)
			for c = 1, ns.NUM_CLASSES do
				if cur[c] ~= row[c] then
					cur[c] = row[c]
					changed[name] = true
				end
			end
		end
	else
		-- Only some rows are mine to change: fill those around the others.
		for _, name in ipairs(mine) do
			local before = table.concat(ns.Row(name), ",")
			ns.ClearPaladin(name)
			ns.FillOwnRow(name, names)
			if table.concat(ns.Row(name), ",") ~= before then
				changed[name] = true
			end
		end
	end
	for _, name in ipairs(names) do
		if changed[name] then
			ns.Send(ns.EncodePAssign(name, ns.Row(name)))
		end
	end
	if changed[ns.me] or (manual and ns.MayAssign(ns.me, ns.me)) then
		SaveMyRow()
		ns.char.autoFilled = not manual
	end
	lastSignature = Signature(names)
	allDirty = true
	ns.DrawGrid()
	if manual then
		Print("assigned %d paladin%s.", #mine, #mine == 1 and "" or "s")
	end
end

-- The automatic part, run a little after the paladins changed so their
-- SELF messages have arrived.
local function AutoAssignIfDue()
	local names = ns.GroupPaladins()
	local signature = Signature(names)
	if signature == lastSignature or #names == 0 then
		return
	end
	local leads = UnitIsGroupLeader and UnitIsGroupLeader("player") or false
	if IsSecret(leads) then
		leads = false
	end
	if leads or (#names == 1 and names[1] == ns.me) then
		ns.RunAutoAssign(false)
		return
	end
	lastSignature = signature
	if not ns.isPaladin then
		return
	end
	local row, empty = ns.Row(ns.me), true
	for c = 1, ns.NUM_CLASSES do
		if row[c] ~= 0 then
			empty = false
		end
	end
	if empty or ns.char.autoFilled then
		ns.ClearPaladin(ns.me)
		if ns.FillOwnRow(ns.me, names) then
			ns.char.autoFilled = true
			SaveMyRow()
			ns.Send(ns.EncodePAssign(ns.me, ns.Row(ns.me)))
			allDirty = true
			ns.DrawGrid()
		end
	end
end

function ns.ClearMine()
	local names = ns.GroupPaladins()
	for _, name in ipairs(names) do
		if ns.MayAssign(ns.me, name) then
			-- PASSIGN does not touch overrides: remove each one by name.
			for class, targets in pairs(ns.normal[name] or {}) do
				for target in pairs(targets) do
					ns.Send(string.format("NASSIGN %s %d %s 0", ns.Wire(name), class, ns.Wire(target)))
				end
			end
			ns.ClearPaladin(name)
			ns.Send(ns.EncodePAssign(name, ns.Row(name)))
		end
	end
	SaveMyRow()
	ns.char.autoFilled = false
	allDirty = true
	ns.DrawGrid()
end

-- Drops paladins who left the group.
local function PruneLeavers()
	local present = {}
	for _, m in ipairs(ns.members) do
		present[m.name] = true
	end
	for name in pairs(ns.pallys) do
		if name ~= ns.me and not present[name] then
			ns.pallys[name] = nil
			ns.assign[name] = nil
			ns.normal[name] = nil
		end
	end
end

-- The bar, recomputed: auras of units that changed, reach of everyone.
local function Update()
	local now = GetTime()
	if ns.testMode then
		ns.TestRead(now)
	elseif rosterDirty then
		rosterDirty = false
		ns.ScanRoster()
		PruneLeavers()
		allDirty = true
		autoAt = now + 3
		ns.DrawGrid()
	end
	if autoAt and now >= autoAt and not ns.testMode then
		autoAt = nil
		AutoAssignIfDue()
	end
	if not ns.isPaladin and not ns.testMode then
		ns.DrawBar({}, nil, nil, nil, now)
		return
	end
	for _, m in ipairs(ns.testMode and {} or ns.members) do
		if allDirty or dirty[m.unit] or m.blessing ~= ns.MyBlessingFor(m) then
			ns.ReadMember(m, now)
		end
		ns.ReadReach(m)
	end
	allDirty = false
	wipe(dirty)
	local haveSymbol = ns.testMode or Symbols() > 0
	local summaries = {}
	for c = 1, ns.NUM_CLASSES do
		local s = ns.ClassSummary(c, now, haveSymbol)
		if s then
			summaries[#summaries + 1] = s
		end
	end
	local cast, greater, summary = ns.NextCast(summaries, now)
	ns.DrawBar(summaries, cast, greater, summary, now)
end
ns.Update = Update

function ns.MarkAllDirty()
	allDirty = true
end

local BLESSING_OF = {} -- spell ID -> blessing
for b, info in pairs(ns.BLESSINGS) do
	for _, id in ipairs(info.normal) do
		BLESSING_OF[id] = b
	end
	for _, id in ipairs(info.greater) do
		BLESSING_OF[id] = b
	end
end

local events = CreateFrame("Frame")
local handlers = {}

function handlers.ADDON_LOADED(name)
	if name ~= addonName then
		return
	end
	BlessingsDB = BlessingsDB or {}
	BlessingsCharDB = BlessingsCharDB or {}
	ns.db, ns.char = BlessingsDB, BlessingsCharDB
	C_ChatInfo.RegisterAddonMessagePrefix(ns.PREFIX)
end

function handlers.PLAYER_LOGIN()
	SetMe()
	local row = ns.Row(ns.me)
	for c = 1, ns.NUM_CLASSES do
		row[c] = (ns.char.row and ns.char.row[c]) or 0
	end
	for class, targets in pairs(ns.char.normal or {}) do
		for target, b in pairs(targets) do
			ns.normal[ns.me] = ns.normal[ns.me] or {}
			ns.normal[ns.me][class] = ns.normal[ns.me][class] or {}
			ns.normal[ns.me][class][target] = b
		end
	end
	ns.LoadSpellNames()
	ns.ScanSpells()
	ns.CreateBar()
	ns.CreateGrid()
	local elapsed = 0
	events:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed >= REFRESH then
			elapsed = 0
			Update()
		end
	end)
end

function handlers.PLAYER_ENTERING_WORLD()
	SetMe()
	ns.LoadSpellNames()
	ns.ScanSpells()
	rosterDirty = true
	C_Timer.After(2, function()
		ns.SendSelf()
		ns.Send("REQ")
	end)
end

function handlers.GROUP_JOINED()
	rosterDirty = true
	C_Timer.After(2, function()
		ns.ScanRoster()
		ns.SendSelf()
		ns.Send("REQ")
	end)
end

function handlers.GROUP_LEFT()
	for name in pairs(ns.pallys) do
		if name ~= ns.me then
			ns.pallys[name], ns.assign[name], ns.normal[name] = nil, nil, nil
		end
	end
	lastSignature = nil
	rosterDirty = true
end

function handlers.GROUP_ROSTER_UPDATE()
	local wasLeader = ns.leaders[ns.me]
	rosterDirty = true
	ns.ScanRoster()
	if ns.leaders[ns.me] and not wasLeader then
		ns.Send("PPLEADER " .. ns.me)
	end
end

function handlers.SPELLS_CHANGED()
	if not ns.me then
		return
	end
	local before = ns.pallys[ns.me] and ns.EncodeSelf(ns.pallys[ns.me].ranks, {}) or ""
	ns.ScanSpells()
	local after = ns.pallys[ns.me] and ns.EncodeSelf(ns.pallys[ns.me].ranks, {}) or ""
	if before ~= after then
		ns.LoadSpellNames()
		ns.SendSelf()
		allDirty = true
	end
end

function handlers.BAG_UPDATE_DELAYED()
	local p = ns.pallys[ns.me]
	if p then
		local n = Symbols()
		if n ~= p.symbols then
			p.symbols = n
			ns.Send(ns.EncodeFree(p.free, n))
		end
	end
end

function handlers.CHAT_MSG_ADDON(prefix, message, distribution, source)
	if prefix ~= ns.PREFIX or ns.testMode or IsSecret(message) or IsSecret(source) then
		return
	end
	if distribution ~= "PARTY" and distribution ~= "RAID" and distribution ~= "INSTANCE_CHAT" and distribution ~= "WHISPER" then
		return
	end
	local sender = ns.Key(source)
	local function Mine()
		local parts = { table.concat(ns.Row(ns.me), ",") }
		for class, targets in pairs(ns.normal[ns.me] or {}) do
			for target, b in pairs(targets) do
				parts[#parts + 1] = class .. target .. b
			end
		end
		table.sort(parts)
		return table.concat(parts, ";")
	end
	local before = ns.me and Mine()
	local result = ns.Parse(sender, message)
	if result == "req" then
		if IsInRaid() and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
			ns.SendSelf()
		else
			ns.SendSelf(sender)
		end
	elseif result == "state" then
		-- Someone who may (the leader, or anyone while I allow it) changed
		-- my row: keep it, and never refill it on my own.
		if ns.me and Mine() ~= before then
			ns.char.autoFilled = false
			SaveMyRow()
		end
		allDirty = true
		autoAt = autoAt or (GetTime() + 3)
		ns.DrawGrid()
	end
end

function handlers.UNIT_AURA(unit)
	-- The unit can be secret in a fight (SecretWhenAurasRestricted), and a
	-- secret cannot be a table key: read everyone then.
	if IsSecret(unit) then
		allDirty = true
		return
	end
	dirty[unit] = true
end

function handlers.UNIT_SPELLCAST_SUCCEEDED(unit, _, spellID)
	if unit ~= "player" or IsSecret(spellID) then
		return
	end
	local b = BLESSING_OF[spellID]
	local click = ns.lastClick
	if b and click and click.cast.blessing == b and GetTime() - click.at < 5 then
		ns.NoteCast(b, click.cast.name, click.class, GetTime())
		ns.lastClick = nil
	end
	allDirty = true
end

function handlers.PLAYER_REGEN_ENABLED()
	allDirty = true
	Update()
end

events:SetScript("OnEvent", function(_, event, ...)
	handlers[event](...)
end)
for event in pairs(handlers) do
	events:RegisterEvent(event)
end

BINDING_HEADER_BLESSINGS = "Blessings"
_G["BINDING_NAME_CLICK BlessingsNext:LeftButton"] = "Cast the next blessing"

SLASH_BLESSINGS1 = "/bless"
SLASH_BLESSINGS2 = "/blessings"
SlashCmdList.BLESSINGS = function(msg)
	local cmd = (msg or ""):lower():match("^%s*(%S*)")
	if cmd == "" then
		ns.ToggleGrid()
	elseif cmd == "bar" then
		if InCombatLockdown() then
			Print("not in combat.")
			return
		end
		ns.db.hidden = not ns.db.hidden
		Update()
	elseif cmd == "lock" then
		ns.SetLocked(true)
	elseif cmd == "unlock" then
		ns.SetLocked(false)
	elseif cmd == "reset" then
		ns.ResetBar()
	elseif cmd == "auto" then
		ns.RunAutoAssign(true)
	elseif cmd == "test" then
		if ns.testMode then
			ns.StopTest()
		else
			ns.StartTest()
		end
	elseif cmd == "debug" then
		Print("me %s, paladin %s, channel %s, queue %d", tostring(ns.me), tostring(ns.isPaladin), tostring(ns.Channel()), ns.QueueLength())
		for name, p in pairs(ns.pallys) do
			local ranks = {}
			for b = 1, ns.NUM_BLESSINGS do
				ranks[#ranks + 1] = ns.SHORT[b] .. " " .. tostring(p.ranks and p.ranks[b] or "-")
			end
			Print("  %s: %s; row %s; free %s; symbols %s%s", name, table.concat(ranks, ", "), table.concat(ns.Row(name), ""),
				tostring(p.free), tostring(p.symbols), ns.leaders[name] and "; leads" or "")
		end
		local now = GetTime()
		for _, m in ipairs(ns.members) do
			Print("  %s %s: %s, %s, %s", m.unit, m.short, ns.SHORT[m.blessing] or "none", ns.State(m, now),
				m.read and "read" or "hidden")
		end
	else
		Print("/bless: assignment window. /bless bar: show or hide the bar. /bless lock|unlock|reset: the bar's place. /bless auto: split blessings now. /bless test: a made-up raid to try it. /bless debug.")
	end
end
