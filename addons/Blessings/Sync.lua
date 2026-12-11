-- Sharing assignments with other paladins, in PallyPower's own messages so
-- PallyPower (Forever) users and Blessings users see one plan.
--
-- The format is PallyPower's (AznamirWoW/PallyPower, PallyPower.lua
-- SendSelf / ParseMessage, read 2026-12-11 at commit 0572841):
--   REQ                         ask everyone to send their state
--   SELF <6 x rank,talent>@<9 x blessing>   a paladin's ranks and own row
--   ASELF <7 x "nn">@0          auras (we have none; sent so PallyPower has the table)
--   ASSIGN <name> <class> <b>   one cell
--   PASSIGN <name>@<9 x b>      a whole row
--   MASSIGN <name> <b>          one blessing for every class
--   NASSIGN p c t b[@p c t b]   per-player blessing, names with "_" for the space
--   CLEAR [SKIP]                clear (the leader's: everyone's; else the free-assign ones)
--   FREEASSIGN YES|NO | SYMCOUNT n | COOLDOWNS:n:n:n:n
--   PPLEADER <name>             the sender leads the group
-- "n" means no blessing (0). Names are "First Last" on Forever.
local _, ns = ...

ns.pallys = {} -- name -> { ranks = { [b] = rank }, free = bool, symbols = n }
ns.assign = {} -- name -> { [class] = blessing }
ns.normal = {} -- name -> { [class] = { [target name] = blessing } }
ns.leaders = {} -- name -> true for the group leader and raid assistants

local IsSecret = issecretvalue or function() return false end

function ns.Wire(name)
	return (name:gsub(" ", "_"))
end

function ns.Unwire(name)
	return (name:gsub("_", " "))
end

-- A name the way PallyPower keys it: no realm when it is our own realm.
function ns.Key(name)
	if not name or IsSecret(name) then
		return nil
	end
	if Ambiguate then
		local ok, short = pcall(Ambiguate, name, "none")
		if ok and short and not IsSecret(short) then
			return short
		end
	end
	return name
end

function ns.Row(name)
	local row = ns.assign[name]
	if not row then
		row = {}
		for c = 1, ns.NUM_CLASSES do
			row[c] = 0
		end
		ns.assign[name] = row
	end
	return row
end

-- May "who" change the row of paladin "name"? The paladin themselves, the
-- group's leader or assistants, or anyone when that paladin allows it.
function ns.MayAssign(who, name)
	if who == name or ns.leaders[who] then
		return true
	end
	local p = ns.pallys[name]
	return p and p.free and true or false
end

-- Encoding --------------------------------------------------------------

local function Digits(row)
	local out = {}
	for c = 1, ns.NUM_CLASSES do
		local b = row and row[c] or 0
		out[c] = (b and b ~= 0) and tostring(b) or "n"
	end
	return table.concat(out)
end

function ns.EncodeSelf(ranks, row)
	local out = {}
	for b = 1, 6 do
		local rank = ranks[b]
		out[b] = rank and string.format("%x%x", rank, 0) or "nn"
	end
	return "SELF " .. table.concat(out) .. "@" .. Digits(row)
end

function ns.EncodeASelf()
	return "ASELF " .. string.rep("nn", 7) .. "@0"
end

function ns.EncodeFree(free, symbols)
	return string.format("FREEASSIGN %s | SYMCOUNT %d | COOLDOWNS:n:n:n:n", free and "YES" or "NO", symbols or 0)
end

function ns.EncodePAssign(name, row)
	return "PASSIGN " .. name .. "@" .. Digits(row)
end

function ns.EncodeAssign(name, class, blessing)
	return string.format("ASSIGN %s %d %d", name, class, blessing)
end

-- NASSIGN lines for one paladin, five per message as PallyPower sends them.
function ns.EncodeNAssign(name)
	local list = {}
	for class, targets in pairs(ns.normal[name] or {}) do
		for target, blessing in pairs(targets) do
			list[#list + 1] = string.format("%s %d %s %d", ns.Wire(name), class, ns.Wire(target), blessing)
		end
	end
	table.sort(list)
	local messages = {}
	for i = 1, #list, 5 do
		messages[#messages + 1] = "NASSIGN " .. table.concat(list, "@", i, math.min(i + 4, #list))
	end
	return messages
end

-- Parsing ---------------------------------------------------------------

local function ParseDigits(row, digits)
	for c = 1, ns.NUM_CLASSES do
		local ch = digits:sub(c, c)
		row[c] = tonumber(ch) or 0
	end
end

-- Handles one message from "sender" (already a key). Returns what changed:
-- "state" when assignments or paladins changed, "req" when someone asked
-- for our state, nil otherwise.
function ns.Parse(sender, msg)
	if type(msg) ~= "string" then
		return nil
	end
	local changed

	local leaderName = msg:match("^PPLEADER (.+)$")
	if leaderName then
		ns.leaderRunsSync = ns.leaders[ns.Key(leaderName)] and true or ns.leaderRunsSync
		return nil
	end

	if not sender or sender == ns.me then
		return nil
	end

	if msg == "REQ" then
		return "req"
	end

	local numbers, digits = msg:match("^SELF ([0-9a-fn]*)@([0-9n]*)")
	if numbers then
		local p = ns.pallys[sender] or {}
		p.ranks = {}
		for b = 1, 6 do
			local rank = numbers:sub((b - 1) * 2 + 1, (b - 1) * 2 + 1)
			if rank ~= "" and rank ~= "n" then
				p.ranks[b] = tonumber(rank, 16)
			end
		end
		ns.pallys[sender] = p
		ParseDigits(ns.Row(sender), digits)
		changed = "state"
	end

	local name, class, blessing = msg:match("^ASSIGN (.+) (%d+) (%d+)$")
	if name then
		name, class, blessing = ns.Key(name), tonumber(class), tonumber(blessing)
		if ns.MayAssign(sender, name) and class >= 1 and class <= ns.NUM_CLASSES then
			ns.Row(name)[class] = blessing
			changed = "state"
		end
	end

	local pname, pdigits = msg:match("^PASSIGN (.+)@([0-9n]*)$")
	if pname then
		pname = ns.Key(pname)
		if ns.MayAssign(sender, pname) then
			ParseDigits(ns.Row(pname), pdigits)
			changed = "state"
		end
	end

	local mname, mblessing = msg:match("^MASSIGN (.+) (%d+)$")
	if mname then
		mname = ns.Key(mname)
		if ns.MayAssign(sender, mname) then
			local row = ns.Row(mname)
			for c = 1, ns.NUM_CLASSES do
				row[c] = tonumber(mblessing)
			end
			changed = "state"
		end
	end

	if msg:find("^NASSIGN ") then
		for entry in msg:sub(9):gmatch("[^@]+") do
			local p, c, t, b = entry:match("^(%S+) (%d+) (%S+) (%d+)$")
			if p then
				p, t = ns.Key(ns.Unwire(p)), ns.Unwire(t)
				c, b = tonumber(c), tonumber(b)
				if ns.MayAssign(sender, p) then
					ns.normal[p] = ns.normal[p] or {}
					ns.normal[p][c] = ns.normal[p][c] or {}
					ns.normal[p][c][t] = (b ~= 0) and b or nil
					changed = "state"
				end
			end
		end
	end

	if msg:find("^CLEAR") then
		if ns.leaders[sender] then
			ns.ClearAll()
			changed = "state"
		elseif ns.pallys[ns.me] and ns.pallys[ns.me].free then
			ns.ClearPaladin(ns.me)
			changed = "state"
		end
	end

	if msg:find("FREEASSIGN YES") or msg:find("FREEASSIGN NO") then
		local p = ns.pallys[sender] or {}
		p.free = msg:find("FREEASSIGN YES") and true or false
		p.symbols = tonumber(msg:match("SYMCOUNT (%d+)")) or p.symbols
		ns.pallys[sender] = p
		changed = "state"
	end

	return changed
end

function ns.ClearPaladin(name)
	local row = ns.Row(name)
	for c = 1, ns.NUM_CLASSES do
		row[c] = 0
	end
	ns.normal[name] = nil
end

function ns.ClearAll()
	for name in pairs(ns.assign) do
		ns.ClearPaladin(name)
	end
	wipe(ns.normal)
end

-- Sending ---------------------------------------------------------------

local queue = {}
local pumping = false
local RETRY = { [3] = true, [8] = true, [11] = true } -- throttled, channel throttled, lockdown

function ns.Channel()
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
		return "INSTANCE_CHAT"
	elseif IsInRaid() then
		return "RAID"
	elseif IsInGroup() then
		return "PARTY"
	end
	return nil -- an explicit nil: tostring(ns.Channel()) needs a value
end

local function Pump()
	pumping = false
	local sent = 0
	while queue[1] and sent < 5 do
		local item = queue[1]
		local channel = item.target and "WHISPER" or ns.Channel()
		if not channel then
			wipe(queue)
			return
		end
		local ok, result = pcall(C_ChatInfo.SendAddonMessage, ns.PREFIX, item.msg, channel, item.target)
		if ok and RETRY[result] then
			break
		end
		table.remove(queue, 1)
		sent = sent + 1
	end
	if queue[1] then
		pumping = true
		C_Timer.After(1, Pump)
	end
end

-- Queues a message to the group, or a whisper to "target". The same message
-- already waiting is not queued twice.
function ns.Send(msg, target)
	if ns.testMode or not ns.Channel() then
		return
	end
	for _, item in ipairs(queue) do
		if item.msg == msg and item.target == target then
			return
		end
	end
	queue[#queue + 1] = { msg = msg, target = target }
	if not pumping then
		pumping = true
		C_Timer.After(0, Pump)
	end
end

function ns.QueueLength()
	return #queue
end
