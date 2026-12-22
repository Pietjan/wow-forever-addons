-- Offline checks for Blessings on a stand-in game: the PallyPower messages
-- it sends and accepts, the automatic split, who needs a blessing, what the
-- bar's secure buttons cast, and hidden auras in combat.
--
-- When PallyPower's own source sits in scratchpad/blessings/PallyPower
-- (gh repo clone AznamirWoW/PallyPower there; not committed, other people's
-- code), its real PallyPower.lua is loaded too and the two addons trade
-- messages both ways.
--   lua5.1 scripts/blessings-test.lua
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local function run(name, fn)
	local ok, err = pcall(fn)
	check(name, ok, err)
end

local function eq(name, got, want)
	check(name, got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
end

-- Secret values: issecretvalue says yes to these.
local SECRET = setmetatable({}, { __tostring = function() return "<secret>" end })

local SPELL_NAMES = {}
for _, id in ipairs({ 19742, 19850, 19852, 19853, 19854, 25290 }) do SPELL_NAMES[id] = "Blessing of Wisdom" end
for _, id in ipairs({ 19740, 19834, 19835, 19836, 19837, 19838, 25291 }) do SPELL_NAMES[id] = "Blessing of Might" end
SPELL_NAMES[20217] = "Blessing of Kings"
for _, id in ipairs({ 25894, 25918 }) do SPELL_NAMES[id] = "Greater Blessing of Wisdom" end
for _, id in ipairs({ 25782, 25916 }) do SPELL_NAMES[id] = "Greater Blessing of Might" end
SPELL_NAMES[25898] = "Greater Blessing of Kings"
local SPELL_ID = {}
for id, name in pairs(SPELL_NAMES) do
	if not SPELL_ID[name] or id > SPELL_ID[name] then SPELL_ID[name] = id end
end

local ALL_KNOWN = {}
for id in pairs(SPELL_NAMES) do ALL_KNOWN[id] = true end
local NO_GREATER = {}
for id, name in pairs(SPELL_NAMES) do
	if not name:find("^Greater") then NO_GREATER[id] = true end
end

-- Frames: anything not listed does nothing.
local function Mock(g, name)
	local f = { attrs = {}, scripts = {}, shown = false, name = name }
	local methods = {
		SetAttribute = function(self, k, v)
			if g.combat then g.combatAttr = g.combatAttr + 1 end
			self.attrs[k] = v
		end,
		GetAttribute = function(self, k) return self.attrs[k] end,
		Show = function(self) self.shown = true end,
		Hide = function(self) self.shown = false end,
		SetShown = function(self, v) self.shown = v and true or false end,
		IsShown = function(self) return self.shown end,
		SetScript = function(self, k, fn) self.scripts[k] = fn end,
		GetScript = function(self, k) return self.scripts[k] end,
		CreateTexture = function() return Mock(g) end,
		CreateFontString = function() return Mock(g) end,
		SetText = function(self, t) self.text = t end,
		GetName = function(self) return self.name end,
		-- About 6 px a letter, colour codes left out.
		GetStringWidth = function(self)
			local plain = (self.text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			return #plain * 6
		end,
		SetWidth = function(self, w) self.width = w end,
		SetPoint = function(self, point, rel, relPoint, x) self.anchor, self.x = rel, x end,
		GetText = function(self) return self.text end,
		SetTexture = function(self, t) self.texture = t end,
		SetTexCoord = function(self, l, r, t, b) self.coord = { l, r, t, b } end,
		SetAlpha = function(self, v) self.alpha = v end,
		GetChecked = function(self) return self.checked end,
		GetPoint = function() return "CENTER", nil, "CENTER", 0, 0 end,
		GetFrameLevel = function() return 1 end,
		GetOwner = function() return nil end,
		RegisterEvent = function(self, e)
			g.registered[e] = g.registered[e] or {}
			table.insert(g.registered[e], self)
		end,
		SetParent = function(self, p) self.parent = p end,
		GetParent = function(self) return self.parent end,
		SetChecked = function(self, v) self.checked = v end,
		HookScript = function(self, k, fn)
			local old = self.scripts[k]
			self.scripts[k] = function(...) if old then old(...) end fn(...) end
		end,
		SetCustomOnMouseUpHandler = function(self, fn) self.mouseUp = fn end,
		ClearAllPoints = function(self) if g.combat then g.combatMoves = (g.combatMoves or 0) + 1 end end,
	}
	-- Unknown methods (capitalised) do nothing; unknown fields are nil.
	return setmetatable(f, { __index = function(_, k)
		if methods[k] then return methods[k] end
		if k:match("^%u") then return function() end end
	end })
end

-- A stand-in game with Blessings loaded. opts:
--   me        full name, class "PALADIN" unless meClass
--   members   list of { unit, name, class, leader }
--   raid      true for raid units
--   known     spell ID -> true
--   symbols   Symbols of Kings in bags
local function Game(opts)
	local g = { now = 1000, combat = false, combatAttr = 0, sent = {}, timers = {}, frames = {}, registered = {},
		auras = {}, range = {}, known = opts.known or ALL_KNOWN, symbols = opts.symbols or 0, chat = {} }
	local units = {}
	for _, m in ipairs(opts.members) do units[m.unit] = m end
	if opts.raid then units.player = opts.members[1] end
	g.units = units
	local env = setmetatable({}, { __index = _G })
	env.issecretvalue = function(v) return v == SECRET end
	env.GetTime = function() return g.now end
	-- damagemeters-background in build 71346: atlas 3658 (512x256), member at 1,1 .. 155,149.
	env.C_Texture = { GetAtlasInfo = function(name)
		if name == "damagemeters-background" and not opts.noPanelArt then
			return { file = 7499559, width = 154, height = 148,
				leftTexCoord = 1 / 512, rightTexCoord = 155 / 512, topTexCoord = 1 / 256, bottomTexCoord = 149 / 256 }
		end
	end }
	env.C_Spell = {
		GetSpellInfo = function(id) return SPELL_NAMES[id] and { name = SPELL_NAMES[id], iconID = id } or nil end,
		IsSpellInRange = function(_, unit) return g.range[unit] end,
	}
	env.C_SpellBook = { IsSpellKnown = function(id) return g.known[id] and true or false end }
	env.C_Item = { GetItemCount = function() return g.symbols end }
	env.C_UnitAuras = {
		GetAuraDataByIndex = function(unit, i, filter)
			assert(filter == "HELPFUL|PLAYER", "filter " .. tostring(filter))
			local list = g.auras[unit]
			return list and list[i]
		end,
	}
	env.C_ChatInfo = {
		RegisterAddonMessagePrefix = function() end,
		SendAddonMessage = function(prefix, msg, channel, target)
			g.sent[#g.sent + 1] = { prefix = prefix, msg = msg, channel = channel, target = target }
			return 0
		end,
	}
	env.C_Timer = { After = function(d, fn) g.timers[#g.timers + 1] = { at = g.now + d, fn = fn } end }
	env.LE_PARTY_CATEGORY_INSTANCE = 2
	env.IsInRaid = function() return opts.raid or false end
	env.IsInGroup = function(cat)
		if cat == 2 then return false end
		return #opts.members > 1
	end
	env.UnitExists = function(unit) return units[unit] ~= nil end
	env.GetUnitName = function(unit) return units[unit] and units[unit].name end
	env.UnitName = function(unit)
		local n = units[unit] and units[unit].name
		return n and n:match("^(%S+)"), n and n:match(" (%S+)$")
	end
	env.UnitClass = function(unit)
		local c = units[unit] and units[unit].class
		return c and (c:sub(1, 1) .. c:sub(2):lower()), c
	end
	env.UnitIsGroupLeader = function(unit) return units[unit] and units[unit].leader or false end
	env.GetRaidRosterInfo = function(i)
		local m = units["raid" .. i]
		if m then return m.name, m.leader and 2 or 0 end
	end
	env.UnitIsDeadOrGhost = function(unit) return units[unit] and units[unit].dead or false end
	env.UnitIsConnected = function() return true end
	env.Ambiguate = function(name) return (name:gsub("%-PvE$", "")) end
	env.InCombatLockdown = function() return g.combat end
	env.IsShiftKeyDown = function() return false end
	env.RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1 } end })
	env.GameTooltip = Mock(g)
	env.GameTooltip_Hide = function() end
	env._G = env
	env.UIParent = Mock(g)
	env.UIParent.shown = true
	env.hooksecurefunc = function(t, name, fn)
		local old = t[name]
		t[name] = function(...) local r = old and old(...) fn(...) return r end
	end
	if opts.settings then
		-- The Cooldown Manager's settings window, with its three tabs.
		local s = Mock(g, "CooldownViewerSettings")
		s.SpellsTab, s.AurasTab, s.GroupBuffsTab = Mock(g), Mock(g), Mock(g)
		s.TabButtons = { s.SpellsTab, s.AurasTab, s.GroupBuffsTab }
		s.CooldownScroll, s.GroupBuffFilter = Mock(g), Mock(g)
		s.CooldownScroll.shown = true
		s.displayMode = "spells"
		s.SetDisplayMode = function(self, mode) self.displayMode = mode end
		env.CooldownViewerSettings = s
		g.settings = s
		if opts.buffnag then
			env.BuffNagSettingsTab = Mock(g, "BuffNagSettingsTab")
			env.BuffNagSettingsPanel = Mock(g, "BuffNagSettingsPanel")
		end
		if opts.cooldownnag then
			env.CooldownNagSettingsTab = Mock(g, "CooldownNagSettingsTab")
			env.CooldownNagSettingsPanel = Mock(g, "CooldownNagSettingsPanel")
		end
	end
	env.UISpecialFrames = {}
	env.tinsert = table.insert
	env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
	env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) g.chat[#g.chat + 1] = m end }
	env.SlashCmdList = {}
	env.unpack = unpack
	env.CreateFrame = function(_, name, parent, template)
		local f = Mock(g, name)
		f.parent = parent
		if template == "CooldownViewerSettingsTabTemplate" then f.Icon = Mock(g) end
		if name then env[name] = f end
		if template == "BasicFrameTemplateWithInset" then f.TitleText = Mock(g) end
		if name then g.frames[name] = f end
		return f
	end
	env.BlessingsDB = opts.db
	env.BlessingsCharDB = opts.char
	g.env = env

	local ns = {}
	for _, file in ipairs({ "Data", "Sync", "Assign", "Needs", "Bar", "Grid", "Test", "Core", "Tab" }) do
		local chunk = assert(loadfile("addons/Blessings/" .. file .. ".lua"))
		setfenv(chunk, env)
		chunk("Blessings", ns)
	end
	g.ns = ns
	g.fire = function(event, ...)
		for _, f in ipairs(g.registered[event] or {}) do
			f.scripts.OnEvent(f, event, ...)
		end
	end
	g.runTimers = function()
		local due = g.timers
		g.timers = {}
		for _, t in ipairs(due) do t.fn() end
	end
	g.update = function() ns.Update() end
	-- Messages sent since the last call.
	g.take = function()
		g.runTimers()
		local out = g.sent
		g.sent = {}
		return out
	end
	g.fire("ADDON_LOADED", "Blessings")
	g.fire("PLAYER_LOGIN")
	return g
end

local function party(list)
	local members = {}
	for i, m in ipairs(list) do
		members[i] = { unit = i == 1 and "player" or ("party" .. (i - 1)), name = m[1], class = m[2], leader = m[3] }
	end
	return members
end

local function aura(name, left, now)
	return { name = name, expirationTime = now + left, duration = 3600 }
end

local function msgs(sent)
	local out = {}
	for _, s in ipairs(sent) do out[#out + 1] = s.msg end
	return out
end

local function has(list, want)
	for _, v in ipairs(list) do
		if v == want then return true end
	end
	return false
end

local function joined(list) return table.concat(list, " | ") end

local function rowString(ns, name) return table.concat(ns.Row(name), "") end

-- Sync format -------------------------------------------------------------

local function sendsSelfAs(known, symbols, want)
	return function()
		local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Bo Stone", "WARRIOR" } }), known = known, symbols = symbols })
		g.ns.Row("Ana Light")[1] = 3
		g.ns.Row("Ana Light")[9] = 1
		g.take()
		g.ns.SendSelf()
		local sent = msgs(g.take())
		for _, line in ipairs(want) do
			check("sends " .. line, has(sent, line), joined(sent))
		end
	end
end

run("self message, all ranks", sendsSelfAs(ALL_KNOWN, 4, {
	"SELF 607010nnnnnn@3nnnnnnn1", "ASELF nnnnnnnnnnnnnn@0", "FREEASSIGN NO | SYMCOUNT 4 | COOLDOWNS:n:n:n:n" }))
run("self message, low level", sendsSelfAs({ [19740] = true, [19834] = true }, 0, {
	"SELF nn20nnnnnnnn@3nnnnnnn1" }))

local function acceptsFrom(sender, leader, msg, paladin, want)
	return function()
		local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN", leader == "Cy Dawn" }, { "Di Moon", "PALADIN", leader == "Di Moon" } }) })
		g.update()
		g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 607010nnnnnn@nnnnnnnnn", "PARTY", "Cy Dawn-PvE")
		g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 607010nnnnnn@nnnnnnnnn", "PARTY", "Di Moon-PvE")
		g.fire("CHAT_MSG_ADDON", "PLPWR", msg, "PARTY", sender .. "-PvE")
		eq(msg .. " from " .. sender .. " -> " .. paladin, rowString(g.ns, paladin), want)
	end
end

run("own ASSIGN", acceptsFrom("Cy Dawn", nil, "ASSIGN Cy Dawn 7 1", "Cy Dawn", "000000100"))
run("ASSIGN for another, not leader", acceptsFrom("Cy Dawn", nil, "ASSIGN Di Moon 7 1", "Di Moon", "000000000"))
run("ASSIGN for another, leader", acceptsFrom("Cy Dawn", "Cy Dawn", "ASSIGN Di Moon 7 1", "Di Moon", "000000100"))
run("PASSIGN for me, leader", acceptsFrom("Di Moon", "Di Moon", "PASSIGN Ana Light@32n1n2n3n", "Ana Light", "320102030"))
run("MASSIGN own", acceptsFrom("Cy Dawn", nil, "MASSIGN Cy Dawn 3", "Cy Dawn", "333333333"))

run("NASSIGN with surnames", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN" }, { "Bo Stone", "WARRIOR" } }) })
	g.update()
	g.fire("CHAT_MSG_ADDON", "PLPWR", "NASSIGN Cy_Dawn 1 Bo_Stone 2@Cy_Dawn 3 Ed_Wood 1", "PARTY", "Cy Dawn")
	eq("per-player Bo", g.ns.normal["Cy Dawn"][1]["Bo Stone"], 2)
	eq("per-player Ed", g.ns.normal["Cy Dawn"][3]["Ed Wood"], 1)
end)

run("CLEAR from leader clears everyone", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN", true } }) })
	g.update()
	g.ns.Row("Ana Light")[1] = 3
	g.fire("CHAT_MSG_ADDON", "PLPWR", "CLEAR", "PARTY", "Cy Dawn")
	eq("my row cleared", rowString(g.ns, "Ana Light"), "000000000")
	eq("saved row too", table.concat(g.env.BlessingsCharDB.row, ""), "000000000")
end)

run("REQ is answered by whisper", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN" } }) })
	g.update()
	g.take()
	g.fire("CHAT_MSG_ADDON", "PLPWR", "REQ", "PARTY", "Cy Dawn-PvE")
	local sent = g.take()
	check("answered", #sent >= 3, #sent)
	eq("by whisper", sent[1] and sent[1].channel, "WHISPER")
	eq("to sender", sent[1] and sent[1].target, "Cy Dawn")
end)

-- Automatic split -----------------------------------------------------------

local function splits(paladins, want)
	return function()
		local g = Game({ members = party({ { "Ana Light", "PALADIN" } }) })
		local names = {}
		for name, ranks in pairs(paladins) do
			g.ns.pallys[name] = { ranks = ranks }
			names[#names + 1] = name
		end
		local rows = g.ns.AutoAssign(names)
		for name, row in pairs(want) do
			eq("row of " .. name, table.concat(rows[name], ""), row)
		end
		local conflicts = 0
		for _ in pairs(g.ns.Conflicts(names)) do conflicts = conflicts + 1 end
		eq("no class gets a blessing twice", conflicts, 0)
	end
end

-- Classes: Warrior Rogue Priest Druid Paladin Hunter Mage Warlock Shaman
run("one paladin", splits({ ["Ana Light"] = { 6, 7, 1 } }, { ["Ana Light"] = "323333333" }))
run("one paladin without Kings", splits({ ["Ana Light"] = { 2, 3 } }, { ["Ana Light"] = "221111111" }))
run("two paladins: Kings to the weaker", splits({ ["Ana Light"] = { 6, 7, 1 }, ["Cy Dawn"] = { 2, 2, 1 } },
	{ ["Cy Dawn"] = "333333333", ["Ana Light"] = "221111111" }))
run("three paladins", splits({ ["Ana Light"] = { 6, 7, 1 }, ["Cy Dawn"] = { 2, 2, 1 }, ["Di Moon"] = { 5, 7, 1 } },
	{ ["Cy Dawn"] = "333333333", ["Ana Light"] = "221111111", ["Di Moon"] = "000222002" }))

run("leader splits on its own", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN", true }, { "Cy Dawn", "PALADIN" }, { "Bo Stone", "WARRIOR" } }) })
	g.update()
	g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 202010nnnnnn@nnnnnnnnn", "PARTY", "Cy Dawn")
	g.take()
	g.now = g.now + 5
	g.update()
	local sent = msgs(g.take())
	check("sends Cy's row", has(sent, "PASSIGN Cy Dawn@333333333"), joined(sent))
	check("sends my row", has(sent, "PASSIGN Ana Light@221111111"), joined(sent))
end)

run("non-leader fills only its own row, around a PallyPower row", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN", true }, { "Bo Stone", "WARRIOR" } }) })
	g.update()
	g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 202010nnnnnn@333333333", "PARTY", "Cy Dawn")
	g.take()
	g.now = g.now + 5
	g.update()
	local sent = msgs(g.take())
	eq("Cy untouched", rowString(g.ns, "Cy Dawn"), "333333333")
	eq("mine filled", rowString(g.ns, "Ana Light"), "221111111")
	check("sends only mine", has(sent, "PASSIGN Ana Light@221111111") and not has(sent, "PASSIGN Cy Dawn@333333333"), joined(sent))
	-- The leader then sets my row by hand: it stays when paladins change.
	g.fire("CHAT_MSG_ADDON", "PLPWR", "PASSIGN Ana Light@111111111", "PARTY", "Cy Dawn")
	g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 101010nnnnnn@nnnnnnnnn", "PARTY", "Di Moon")
	g.units.party3 = { unit = "party3", name = "Di Moon", class = "PALADIN" }
	g.fire("GROUP_ROSTER_UPDATE")
	g.now = g.now + 5
	g.update()
	eq("leader's row kept", rowString(g.ns, "Ana Light"), "111111111")
end)

-- Who needs it, and the bar ---------------------------------------------------

local function needsGame(symbols, known)
	local g = Game({
		members = party({ { "Ana Light", "PALADIN" }, { "Bo Stone", "WARRIOR" }, { "Ru Quick", "ROGUE" }, { "Pi Kind", "PRIEST" }, { "Ma Frost", "MAGE" } }),
		symbols = symbols, known = known, char = { row = { 3, 2, 3, 3, 3, 3, 3, 3, 3 } },
	})
	g.range = { party1 = true, party2 = true, party3 = true, party4 = false }
	local now = g.now
	g.auras.player = { aura("Blessing of Kings", 3000, now) }
	g.auras.party1 = { aura("Blessing of Kings", 3000, now) }
	g.auras.party2 = { aura("Blessing of Wisdom", 3000, now) } -- wrong one: needs Might
	g.auras.party3 = { aura("Blessing of Kings", 120, now) }
	g.auras.party4 = {}
	g.ns.char.autoFilled = false
	g.update()
	return g
end

-- The names on a line, as shown: the text of each shown name button.
local function rowNames(row)
	local out = {}
	for _, b in ipairs(row.nameButtons or {}) do
		if b.shown then out[#out + 1] = b.text.text end
	end
	return table.concat(out, " ")
end

local function nameButton(row, short)
	for _, b in ipairs(row.nameButtons or {}) do
		if b.shown and b.member and b.member.short == short then return b end
	end
end

run("states per member", function()
	local g = needsGame(0)
	local ns, now = g.ns, g.now
	local byName = {}
	for _, m in ipairs(ns.members) do byName[m.short] = m end
	eq("warrior ok", ns.State(byName.Bo, now), "ok")
	eq("rogue missing (has the wrong blessing)", ns.State(byName.Ru, now), "missing")
	eq("priest low", ns.State(byName.Pi, now), "low")
	eq("mage missing", ns.State(byName.Ma, now), "missing")
	eq("mage out of range", byName.Ma.castable, false)
end)

run("next cast: missing and in range first", function()
	local g = needsGame(0)
	local next = g.frames.BlessingsNext
	eq("spell", next.attrs.spell1, "Blessing of Might")
	eq("unit", next.attrs.unit1, "party2")
end)

run("class lines cast on the neediest in range", function()
	local g = needsGame(0)
	local byClass = {}
	for i = 1, 9 do
		local row = g.frames["BlessingsRow" .. i]
		if row.shown and row.summary then byClass[row.summary.class] = row end
	end
	eq("mage line: nobody in range, nothing to cast", byClass[7].attrs.type1, nil)
	eq("priest line casts Kings", byClass[3].attrs.spell1, "Blessing of Kings")
	eq("priest line target", byClass[3].attrs.unit1, "party3")
	eq("priest name shows yellow", rowNames(byClass[3]), "|cffffd133Pi|r")
	eq("warrior right text", byClass[1].right.text, "50m")
	eq("rogue right text", byClass[2].right.text, "|cffff3f331 need|r")
end)

run("greater blessing with a symbol", function()
	local g = needsGame(2)
	local row
	for i = 1, 9 do
		local r = g.frames["BlessingsRow" .. i]
		if r.summary and r.summary.class == 3 then row = r end
	end
	eq("left-click is greater", row.attrs.spell1, "Greater Blessing of Kings")
	eq("right-click stays normal", row.attrs.spell2, "Blessing of Kings")
end)

run("greater blessing without a symbol", function()
	local g = needsGame(0)
	for i = 1, 9 do
		local r = g.frames["BlessingsRow" .. i]
		if r.summary then
			check("no greater without symbol", not tostring(r.attrs.spell1):find("Greater"), r.attrs.spell1)
		end
	end
end)

local function barRow(g, class)
	for i = 1, 9 do
		local r = g.frames["BlessingsRow" .. i]
		if r.shown and r.summary and r.summary.class == class then return r end
	end
end

local function settleBar(g)
	g.now = g.now + 1
	g.runTimers()
	return msgs(g.take())
end

run("bar wheel: cycles my blessing for the class, never to none", function()
	local g = needsGame(0)
	g.take()
	local row = barRow(g, 1) -- warriors: Kings, Bo has it
	eq("warriors fine", row.right.text, "50m")
	local seen = {}
	for _ = 1, 3 do
		row.scripts.OnMouseWheel(row, 1)
		seen[#seen + 1] = g.ns.Row("Ana Light")[1]
	end
	eq("Kings -> Wisdom -> Might -> Kings", table.concat(seen, ","), "1,2,3")
	row.scripts.OnMouseWheel(row, -1)
	eq("down: back to Might", g.ns.Row("Ana Light")[1], 2)
	row = barRow(g, 1)
	check("line still there", row ~= nil)
	eq("Bo now needs Might", row.right.text, "|cffff3f331 need|r")
	eq("line casts Might", row.attrs.spell1, "Blessing of Might")
	eq("one message, last value", joined(settleBar(g)), "ASSIGN Ana Light 1 2")
end)

run("bar wheel: shift sets every class", function()
	local g = needsGame(0)
	g.take()
	g.ns.BarWheel(3, -1, true) -- priests Kings, down: Might, for every class
	eq("every class", rowString(g.ns, "Ana Light"), "222222222")
	eq("sent", joined(settleBar(g)), "MASSIGN Ana Light 2")
end)

run("bar wheel: a paladin who knows no blessing changes nothing", function()
	local g = needsGame(0, {})
	g.take()
	eq("refused", g.ns.BarWheel(1, 1, false), false)
	eq("nothing sent", #settleBar(g), 0)
end)

run("dead: not counted, not red, name grey", function()
	local g = needsGame(0)
	g.units.party2.dead = true -- the rogue, whose Might is missing
	g.update()
	local row = barRow(g, 2)
	eq("no need", row.summary.need, 0)
	eq("right text", row.right.text, "|cff7f7f7fdead|r")
	eq("name grey", rowNames(row), "|cff7f7f7fRu|r")
	check("Next skips the dead rogue", g.frames.BlessingsNext.attrs.unit1 ~= "party2", g.frames.BlessingsNext.attrs.unit1)
end)

run("names: each is a button that blesses that player", function()
	local g = needsGame(0)
	local row = barRow(g, 3)
	local pi = nameButton(row, "Pi")
	check("Pi has a button", pi ~= nil)
	eq("spell", pi.attrs.spell1, "Blessing of Kings")
	eq("unit", pi.attrs.unit1, "party3")
	eq("right-click the same", pi.attrs.spell2, "Blessing of Kings")
	local ru = nameButton(barRow(g, 2), "Ru")
	eq("rogue's own blessing", ru.attrs.spell1, "Blessing of Might")
end)

run("names: too many for the line end in +N", function()
	local members = { { unit = "raid1", name = "Ana Light", class = "PALADIN" } }
	for i = 2, 9 do
		members[i] = { unit = "raid" .. i, name = "Warriorname" .. i .. " Long", class = "WARRIOR" }
	end
	local g = Game({ members = members, raid = true, char = { row = { 3, 2, 3, 3, 3, 3, 3, 3, 3 } } })
	for i = 1, 9 do g.range["raid" .. i] = true end
	g.update()
	local row = barRow(g, 1)
	local shown = 0
	for _, b in ipairs(row.nameButtons) do if b.shown then shown = shown + 1 end end
	check("some shown, not all", shown > 0 and shown < 8, shown)
	eq("rest as +N", row.names.text, "|cffaaaaaa+" .. (8 - shown) .. "|r")
	local last = row.nameButtons[shown]
	check("buttons stay left of the right-hand text", last.x + last.width <= 232 - 52, last.x + last.width)
end)

run("battle res mid-fight: missing again, name still blesses them", function()
	local g = needsGame(0)
	local function member(_, short)
		for _, m in ipairs(g.ns.members) do
			if m.short == short then return m end
		end
	end
	local row = barRow(g, 1)
	local bo = nameButton(row, "Bo")
	g.combat, g.combatAttr, g.combatMoves = true, 0, 0
	-- Auras hidden in combat; Bo's blessing is remembered.
	for _, u in ipairs({ "player", "party1", "party2", "party3", "party4" }) do
		g.auras[u] = { { name = SECRET, expirationTime = SECRET } }
		g.fire("UNIT_AURA", u)
	end
	g.update()
	eq("Bo fine from memory", g.ns.State(member(g, "Bo"), g.now), "ok")
	-- Bo dies: the blessing falls off.
	g.units.party1.dead = true
	g.now = g.now + 10
	g.update()
	eq("Bo dead: grey", bo.text.text, "|cff7f7f7fBo|r")
	eq("line not red while dead", row.summary.need, 0)
	-- Battle res: alive, blessing gone, auras still hidden.
	g.units.party1.dead = false
	g.now = g.now + 10
	g.update()
	eq("Bo missing after the res", g.ns.State(member(g, "Bo"), g.now), "missing")
	eq("Bo red", bo.text.text, "|cffff3f33Bo|r")
	eq("same button, same target", bo.attrs.unit1, "party1")
	eq("blesses with Kings", bo.attrs.spell1, "Blessing of Kings")
	-- Click his name and the cast succeeds: fine again, though auras are hidden.
	bo.scripts.PreClick(bo, "LeftButton")
	g.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", SPELL_ID["Blessing of Kings"])
	g.update()
	eq("Bo fine after my cast", g.ns.State(member(g, "Bo"), g.now), "ok")
	eq("no secure changes in combat", g.combatAttr, 0)
	eq("nothing moved in combat", g.combatMoves, 0)
end)

run("bar background: the damage meter's art, round corners, no border", function()
	local g = needsGame(0)
	local pieces = g.frames.BlessingsBar.panel.pieces
	eq("nine pieces", #pieces, 9)
	local function px(c) -- texcoords back to pixels of the art
		return string.format("%g,%g,%g,%g", c[1] * 512 - 1, c[2] * 512 - 1, c[3] * 256 - 1, c[4] * 256 - 1)
	end
	eq("top-left: bottom-left corner flipped", px(pieces[1].coord), "0,12,148,136")
	eq("bottom-left corner", px(pieces[3].coord), "0,12,136,148")
	eq("bottom-right corner", px(pieces[4].coord), "142,154,136,148")
	eq("middle: solid part", px(pieces[9].coord), "12,142,124,136")
	eq("file", pieces[1].texture, 7499559)
	eq("black, 50%", pieces[5].alpha, 0.5)
end)

run("bar: hidden alone, shown in a group, changes wait for combat to end", function()
	local members = { { unit = "player", name = "Ana Light", class = "PALADIN" } }
	local g = Game({ members = members })
	g.update()
	eq("alone: hidden", g.frames.BlessingsBar.shown, false)
	members[2] = { unit = "party1", name = "Bo Stone", class = "WARRIOR" }
	g.units.party1 = members[2]
	g.fire("GROUP_ROSTER_UPDATE")
	g.update()
	eq("grouped: shown", g.frames.BlessingsBar.shown, true)
	g.combat = true
	members[2] = nil
	g.units.party1 = nil
	g.fire("GROUP_ROSTER_UPDATE")
	g.update()
	eq("left in combat: still shown", g.frames.BlessingsBar.shown, true)
	g.combat = false
	g.fire("PLAYER_REGEN_ENABLED")
	eq("after combat: hidden", g.frames.BlessingsBar.shown, false)
end)

run("bar: test mode shows it alone", function()
	local g = Game({ members = { { unit = "player", name = "Ana Light", class = "PALADIN" } } })
	g.update()
	g.env.SlashCmdList.BLESSINGS("test")
	g.update()
	eq("shown", g.frames.BlessingsBar.shown, true)
end)

run("BlessingsAPI: the blessing I owe a unit, for BuffNag", function()
	local g = needsGame(0)
	local api = g.env.BlessingsAPI
	local n, gr = api.BlessingFor("party1") -- warrior: Kings in my row
	eq("warrior", n, "Blessing of Kings")
	eq("greater", gr, "Greater Blessing of Kings")
	eq("rogue: Might", (api.BlessingFor("party2")), "Blessing of Might")
	g.ns.SetOverride("Ana Light", 2, "Ru Quick", 1)
	eq("override wins", (api.BlessingFor("party2")), "Blessing of Wisdom")
	g.ns.Row("Ana Light")[1] = 0
	eq("none from me", api.BlessingFor("party1"), false)
	eq("no such unit", api.BlessingFor("party9"), nil)
end)

run("BlessingsAPI: alone it still answers; in test mode no say", function()
	local g = Game({ members = { { unit = "player", name = "Ana Light", class = "PALADIN" } }, char = { row = { 3, 3, 3, 3, 3, 3, 3, 3, 3 } } })
	g.update()
	eq("alone: my Kings", (g.env.BlessingsAPI.BlessingFor("player")), "Blessing of Kings")
	local g2 = needsGame(0)
	g2.env.SlashCmdList.BLESSINGS("test")
	eq("test mode", g2.env.BlessingsAPI.BlessingFor("party1"), nil)
end)

run("bar background: without the art, a plain one", function()
	local g = Game({ members = { { unit = "player", name = "Ana Light", class = "PALADIN" } }, noPanelArt = true })
	g.update()
	eq("one piece", #g.frames.BlessingsBar.panel.pieces, 1)
end)

run("hidden auras in combat keep counting, no secure changes", function()
	local g = needsGame(0)
	g.combat = true
	g.combatAttr = 0
	g.now = g.now + 100
	g.auras.party1 = { { name = SECRET, expirationTime = SECRET } }
	g.fire("UNIT_AURA", "party1")
	g.update()
	local warrior
	for _, m in ipairs(g.ns.members) do if m.short == "Bo" then warrior = m end end
	eq("warrior still ok from memory", g.ns.State(warrior, g.now), "ok")
	eq("warrior not read", warrior.read, false)
	eq("no attribute changes in combat", g.combatAttr, 0)
	g.now = g.now + 3000
	g.update()
	eq("memory runs out", g.ns.State(warrior, g.now), "missing")
end)

run("a buff event that hides its unit: everyone is read again", function()
	local g = needsGame(0)
	local warrior
	for _, m in ipairs(g.ns.members) do if m.short == "Bo" then warrior = m end end
	eq("warrior ok first", g.ns.State(warrior, g.now), "ok")
	g.auras.party1 = {}
	g.fire("UNIT_AURA", SECRET)
	g.update()
	eq("the lost blessing is seen", g.ns.State(warrior, g.now), "missing")
end)

run("own cast counts while auras are hidden", function()
	local g = needsGame(0)
	g.combat = true
	local next = g.frames.BlessingsNext
	next.scripts.PreClick(next, "LeftButton")
	g.auras.party2 = { { name = SECRET, expirationTime = SECRET } }
	g.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", SPELL_ID["Blessing of Might"])
	g.fire("UNIT_AURA", "party2")
	g.update()
	local rogue
	for _, m in ipairs(g.ns.members) do if m.short == "Ru" then rogue = m end end
	eq("rogue ok after my cast", g.ns.State(rogue, g.now), "ok")
end)

local function gridGame(leader)
	local g = Game({ members = party({ { "Ana Light", "PALADIN", leader }, { "Cy Dawn", "PALADIN" },
		{ "Leaf Green", "DRUID" }, { "Bark Oak", "DRUID" } }) })
	g.update()
	g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 202010nnnnnn@333333333", "PARTY", "Cy Dawn")
	g.ns.Row("Ana Light")[1] = 2
	g.ns.Row("Ana Light")[4] = 2
	g.ns.ToggleGrid()
	g.take()
	return g
end

local function classClick(leader, paladin, class, mouseButton, shift, wantRow, wantSent)
	return function()
		local g = gridGame(leader)
		g.ns.ClassCellClick(paladin, class, mouseButton, shift)
		eq("row of " .. paladin, rowString(g.ns, paladin), wantRow)
		eq("sent", joined(msgs(g.take())), wantSent)
	end
end

run("grid: my class cell, left-click", classClick(false, "Ana Light", 1, "LeftButton", false, "300200000", "ASSIGN Ana Light 1 3"))
run("grid: my class cell, right-click", classClick(false, "Ana Light", 1, "RightButton", false, "100200000", "ASSIGN Ana Light 1 1"))
run("grid: my class cell, shift", classClick(false, "Ana Light", 1, "LeftButton", true, "333333333", "MASSIGN Ana Light 3"))
run("grid: another's class cell, not leader", classClick(false, "Cy Dawn", 2, "LeftButton", false, "333333333", ""))
run("grid: another's class cell, leader", classClick(true, "Cy Dawn", 2, "LeftButton", false, "303333333", "ASSIGN Cy Dawn 2 0"))

run("grid: class rows only for classes in the group, members when opened", function()
	local g = gridGame(false)
	local function shape()
		local out = {}
		for _, item in ipairs(g.ns.GridLines()) do
			out[#out + 1] = item.member and ("  " .. item.member.short) or tostring(item.class)
		end
		return table.concat(out, ",")
	end
	eq("closed", shape(), "4,5")
	g.ns.SetGridOpen(4, true)
	eq("druids open", shape(), "4,  Leaf,  Bark,5")
end)

-- Mouse wheel on cells. Wheel steps go out after the wheel settles.
local function settle(g)
	g.now = g.now + 1
	g.runTimers() -- the settle timer queues the messages
	return msgs(g.take()) -- the queue sends them
end

run("wheel: up cycles my class cell, one message after a burst", function()
	local g = gridGame(false)
	local cell = { paladin = "Ana Light", class = 1 }
	g.ns.CellWheel(cell, 1, false) -- Might -> Kings
	eq("updated at once", g.ns.Row("Ana Light")[1], 3)
	eq("nothing sent yet", #g.sent, 0)
	g.ns.CellWheel(cell, 1, false) -- Kings -> none
	g.ns.CellWheel(cell, 1, false) -- none -> Wisdom
	eq("value", g.ns.Row("Ana Light")[1], 1)
	eq("one message, last value", joined(settle(g)), "ASSIGN Ana Light 1 1")
end)

run("wheel: down goes back", function()
	local g = gridGame(false)
	g.ns.CellWheel({ paladin = "Ana Light", class = 1 }, -1, false) -- Might -> Wisdom
	eq("value", g.ns.Row("Ana Light")[1], 1)
	eq("sent", joined(settle(g)), "ASSIGN Ana Light 1 1")
end)

run("wheel: shift sets the whole column, replacing waiting cells", function()
	local g = gridGame(false)
	g.ns.CellWheel({ paladin = "Ana Light", class = 4 }, 1, false) -- druids: Might -> Kings
	g.ns.CellWheel({ paladin = "Ana Light", class = 4, target = "Leaf Green" }, 1, true) -- shift on a member cell: Kings -> none
	eq("every class", rowString(g.ns, "Ana Light"), "000000000")
	eq("only the column goes out", joined(settle(g)), "MASSIGN Ana Light 0")
	g.ns.CellWheel({ paladin = "Ana Light", class = 1 }, -1, true) -- shift, down: none -> Kings
	eq("every class, back", rowString(g.ns, "Ana Light"), "333333333")
	eq("sent", joined(settle(g)), "MASSIGN Ana Light 3")
end)

run("wheel: member cell cycles the override", function()
	local g = gridGame(false)
	local cell = { paladin = "Ana Light", class = 4, target = "Leaf Green" }
	g.ns.CellWheel(cell, 1, false) -- follows -> Wisdom
	g.ns.CellWheel(cell, 1, false) -- Wisdom -> Kings
	eq("override", g.ns.Override("Ana Light", 4, "Leaf Green"), 3)
	eq("one message", joined(settle(g)), "NASSIGN Ana_Light 4 Leaf_Green 3")
end)

run("wheel: another paladin's cell, not leader, does nothing", function()
	local g = gridGame(false)
	eq("refused", g.ns.CellWheel({ paladin = "Cy Dawn", class = 2 }, 1, false), false)
	eq("refused with shift", g.ns.CellWheel({ paladin = "Cy Dawn", class = 2 }, 1, true), false)
	eq("row", rowString(g.ns, "Cy Dawn"), "333333333")
	eq("nothing sent", #settle(g), 0)
end)

run("wheel: a click after it still goes out at once", function()
	local g = gridGame(false)
	g.ns.CellWheel({ paladin = "Ana Light", class = 1 }, 1, false)
	g.ns.ClassCellClick("Ana Light", 2, "LeftButton", false)
	eq("click sent", g.sent[1] and g.sent[1].msg, nil) -- sent through the queue: runs on the next timer
	local sent = settle(g)
	check("click went out", has(sent, "ASSIGN Ana Light 2 1"), joined(sent))
	check("wheel went out", has(sent, "ASSIGN Ana Light 1 3"), joined(sent))
end)

run("override: Might on druids, Wisdom on the healer", function()
	local g = gridGame(false)
	-- Follows the class -> Wisdom (Might is the class blessing, so skipped).
	g.ns.MemberCellClick("Ana Light", 4, "Leaf Green", "LeftButton")
	eq("override set", g.ns.Override("Ana Light", 4, "Leaf Green"), 1)
	eq("sent", joined(msgs(g.take())), "NASSIGN Ana_Light 4 Leaf_Green 1")
	eq("saved", g.env.BlessingsCharDB.normal[4]["Leaf Green"], 1)
	-- What the bar casts on each druid.
	g.range = { party1 = true, party2 = true, party3 = true }
	g.update()
	local by = {}
	for _, m in ipairs(g.ns.members) do by[m.short] = m end
	eq("healer gets Wisdom", by.Leaf.blessing, 1)
	eq("other druid gets Might", by.Bark.blessing, 2)
	-- Next click: Kings; then back to following the class.
	g.ns.MemberCellClick("Ana Light", 4, "Leaf Green", "LeftButton")
	eq("then Kings", g.ns.Override("Ana Light", 4, "Leaf Green"), 3)
	g.ns.MemberCellClick("Ana Light", 4, "Leaf Green", "LeftButton")
	eq("then follows the class", g.ns.Override("Ana Light", 4, "Leaf Green"), nil)
	eq("removal sent", msgs(g.take())[2], "NASSIGN Ana_Light 4 Leaf_Green 0")
end)

run("override: kept across a reload", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Leaf Green", "DRUID" } }),
		char = { row = { 0, 0, 0, 2, 0, 0, 0, 0, 0 }, normal = { [4] = { ["Leaf Green"] = 1 } } } })
	g.update()
	eq("restored", g.ns.Override("Ana Light", 4, "Leaf Green"), 1)
	g.take()
	g.ns.SendSelf()
	check("sent with my state", has(msgs(g.take()), "NASSIGN Ana_Light 4 Leaf_Green 1"))
end)

run("override: another paladin's, not leader", function()
	local g = gridGame(false)
	eq("refused", g.ns.MemberCellClick("Cy Dawn", 4, "Leaf Green", "LeftButton"), false)
	eq("nothing sent", #g.take(), 0)
end)

run("override: same blessing from two paladins is marked", function()
	local g = gridGame(false)
	-- Cy gives druids Kings; my override gives Leaf Kings too.
	g.ns.SetOverride("Ana Light", 4, "Leaf Green", 3)
	local c = g.ns.MemberConflicts(g.ns.GroupPaladins(), 4)
	check("Leaf has two Kings", c["Leaf Green"] and c["Leaf Green"][3], c["Leaf Green"])
	eq("Bark fine", c["Bark Oak"], nil)
end)

run("clear removes overrides for PallyPower too", function()
	local g = gridGame(false)
	g.ns.SetOverride("Ana Light", 4, "Leaf Green", 1)
	g.take()
	g.ns.ClearMine()
	local sent = msgs(g.take())
	check("override removed by name", has(sent, "NASSIGN Ana_Light 4 Leaf_Green 0"), joined(sent))
	check("row cleared", has(sent, "PASSIGN Ana Light@nnnnnnnnn"), joined(sent))
	eq("saved overrides gone", next(g.env.BlessingsCharDB.normal), nil)
end)

run("leader's override for me is kept and saved", function()
	local g = gridGame(false)
	g.ns.leaders["Cy Dawn"] = true
	g.fire("CHAT_MSG_ADDON", "PLPWR", "NASSIGN Ana_Light 4 Bark_Oak 3", "PARTY", "Cy Dawn")
	eq("override", g.ns.Override("Ana Light", 4, "Bark Oak"), 3)
	eq("saved", g.env.BlessingsCharDB.normal[4]["Bark Oak"], 3)
end)

local function debugRuns(members)
	return function()
		local g = Game({ members = members })
		g.update()
		g.env.SlashCmdList.BLESSINGS("debug")
		check("printed", #g.chat > 0, #g.chat)
	end
end

run("/bless debug, solo", debugRuns(party({ { "Ana Light", "PALADIN" } })))
run("/bless debug, in a party", debugRuns(party({ { "Ana Light", "PALADIN" }, { "Bo Stone", "WARRIOR" } })))
for _, cmd in ipairs({ "", "bar", "lock", "unlock", "reset", "auto", "help" }) do
	run("/bless " .. cmd .. ", solo", function()
		local g = Game({ members = party({ { "Ana Light", "PALADIN" } }) })
		g.update()
		g.env.SlashCmdList.BLESSINGS(cmd)
	end)
end

-- Test mode ---------------------------------------------------------------------

local function testGame(class)
	local g = Game({ members = party({ { "Ana Light", class or "PALADIN" }, { "Real Pal", "PALADIN" } }),
		char = { row = { 3, 3, 3, 3, 3, 3, 3, 3, 3 } } })
	g.update()
	g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 101010nnnnnn@222222222", "PARTY", "Real Pal")
	g.take()
	g.env.SlashCmdList.BLESSINGS("test")
	return g
end

local function shownRows(g)
	local out = {}
	for i = 1, 9 do
		local r = g.frames["BlessingsRow" .. i]
		if r.shown and r.summary then out[#out + 1] = r end
	end
	return out
end

local function member(g, short)
	for _, m in ipairs(g.ns.members) do
		if m.short == short then return m end
	end
end

run("test mode: a made-up raid, nothing cast, nothing sent", function()
	local g = testGame()
	eq("members", #g.ns.members, 11)
	eq("bar shown", g.frames.BlessingsBar.shown, true)
	check("several class lines", #shownRows(g) >= 7, #shownRows(g))
	for _, r in ipairs(shownRows(g)) do
		eq("no secure cast on a line", r.attrs.type1, nil)
	end
	eq("no secure cast on Next", g.frames.BlessingsNext.attrs.type1, nil)
	check("Next has a target", g.frames.BlessingsNext.casts.left ~= nil)
	eq("states: Grom low", g.ns.State(member(g, "Grom"), g.now), "low")
	eq("states: Ru missing", g.ns.State(member(g, "Ru"), g.now), "missing")
	eq("states: Ma out of range", member(g, "Ma").castable, false)
	eq("Bark has the Might override", member(g, "Bark").blessing, 2)
	eq("nothing sent", #g.take(), 0)
end)

run("test mode: a click pretends the cast", function()
	local g = testGame()
	local next = g.frames.BlessingsNext
	local target = next.casts.left
	next.scripts.PostClick(next, "LeftButton", true) -- the down half does nothing
	next.scripts.PostClick(next, "LeftButton", false)
	local m
	for _, x in ipairs(g.ns.members) do
		if x.unit == target.unit or (target.greater and x.class == next.casts.class) then m = x end
	end
	eq("now fine", g.ns.State(m, g.now), "ok")
	eq("nothing sent", #g.take(), 0)
end)

run("test mode: a Greater Blessing over an override leaves that player needing it", function()
	local g = testGame()
	local druids
	for _, r in ipairs(shownRows(g)) do
		if r.summary.class == 4 then druids = r end
	end
	check("druid line casts greater", druids.casts.left and druids.casts.left.greater, druids.casts.left and druids.casts.left.spell)
	druids.scripts.PostClick(druids, "LeftButton", false)
	eq("Leaf fine", g.ns.State(member(g, "Leaf"), g.now), "ok")
	eq("Bark (override) needs Might again", g.ns.State(member(g, "Bark"), g.now), "missing")
end)

run("test mode: window edits stay in the test, real state comes back", function()
	local g = testGame()
	g.ns.ClassCellClick("Cy Dawn", 1, "LeftButton", false)
	g.ns.MemberCellClick("Ana Light", 4, "Leaf Green", "LeftButton")
	g.fire("CHAT_MSG_ADDON", "PLPWR", "ASSIGN Real Pal 1 3", "PARTY", "Real Pal")
	eq("nothing sent", #g.take(), 0)
	eq("saved row untouched", table.concat(g.env.BlessingsCharDB.row, ""), "333333333")
	eq("saved overrides untouched", g.env.BlessingsCharDB.normal, nil)
	g.env.SlashCmdList.BLESSINGS("test")
	eq("test over", g.ns.testMode, false)
	eq("my row back", rowString(g.ns, "Ana Light"), "333333333")
	eq("other paladin back", rowString(g.ns, "Real Pal"), "222222222")
	eq("made-up paladin gone", g.ns.pallys["Cy Dawn"], nil)
	eq("real members back", #g.ns.members, 2)
	local sent = msgs(g.take())
	check("asks the group again", has(sent, "REQ"), joined(sent))
	eq("bar lines cast again", g.frames.BlessingsNext.attrs.type1 ~= nil or shownRows(g)[1].attrs.type1 ~= nil, true)
end)

run("test mode works on a non-paladin, and ends hidden", function()
	local g = testGame("WARRIOR")
	eq("bar shown", g.frames.BlessingsBar.shown, true)
	g.env.SlashCmdList.BLESSINGS("test")
	g.update()
	eq("bar hidden again", g.frames.BlessingsBar.shown, false)
end)

run("dead: test mode's warlock line is not red", function()
	local g = testGame()
	local row = barRow(g, 8)
	eq("no need", row.summary.need, 0)
	eq("right text", row.right.text, "|cff7f7f7fdead|r")
end)

run("test mode: not started in combat", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" } }) })
	g.update()
	g.combat = true
	g.env.SlashCmdList.BLESSINGS("test")
	eq("not started", g.ns.testMode, nil)
end)

-- The tab in the Cooldown Manager's settings ---------------------------------------

local function tabGame(buffnag, cooldownnag)
	local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Bo Stone", "WARRIOR" } }), settings = true,
		buffnag = buffnag, cooldownnag = cooldownnag })
	g.update()
	g.settings.shown = true
	if g.settings.scripts.OnShow then g.settings.scripts.OnShow(g.settings) end
	return g
end

local function openTab(g)
	local tab = g.frames.BlessingsSettingsTab
	g.frames.BlessingsGridBody.note.text = nil
	tab.mouseUp(tab, "LeftButton", true)
end

run("tab: made under the game's tabs, game's tab list untouched", function()
	local g = tabGame(false)
	local tab = g.frames.BlessingsSettingsTab
	check("tab made", tab ~= nil)
	eq("under Group Buffs", tab.anchor, g.settings.GroupBuffsTab)
	eq("not in the game's tab list", #g.settings.TabButtons, 3)
	check("parent is our holder", tab.parent == g.frames.BlessingsSettingsTabHolder)
end)

run("tab: opens the assignments on the settings page", function()
	local g = tabGame(false)
	openTab(g)
	local page = g.frames.BlessingsSettingsPanel
	eq("page shown", page.shown, true)
	eq("our tab checked", g.frames.BlessingsSettingsTab.checked, true)
	eq("game tab unchecked", g.settings.SpellsTab.checked, false)
	eq("game page hidden", g.settings.CooldownScroll.shown, false)
	check("contents on the page", g.frames.BlessingsGridBody.parent == page)
	check("drawn", g.frames.BlessingsGridBody.note.text ~= nil)
end)

run("tab: a game tab takes the page back", function()
	local g = tabGame(false)
	openTab(g)
	g.settings:SetDisplayMode("auras")
	eq("page hidden", g.frames.BlessingsSettingsPanel.shown, false)
	eq("our tab unchecked", g.frames.BlessingsSettingsTab.checked, false)
	eq("game page back", g.settings.CooldownScroll.shown, true)
end)

run("tab: closing the settings hides our page", function()
	local g = tabGame(false)
	openTab(g)
	g.settings.shown = false
	g.settings.scripts.OnHide(g.settings)
	eq("page hidden", g.frames.BlessingsSettingsPanel.shown, false)
end)

run("tab: /bless while the page is open moves it to the window", function()
	local g = tabGame(false)
	openTab(g)
	g.env.SlashCmdList.BLESSINGS("")
	eq("window shown", g.frames.BlessingsGrid.shown, true)
	eq("page closed", g.frames.BlessingsSettingsPanel.shown, false)
	check("contents in the window", g.frames.BlessingsGridBody.parent == g.frames.BlessingsGrid)
	-- And back: the tab takes them again, closing the window.
	openTab(g)
	eq("window hidden", g.frames.BlessingsGrid.shown, false)
	check("contents on the page", g.frames.BlessingsGridBody.parent == g.frames.BlessingsSettingsPanel)
end)

run("tab: with BuffNag, under its tab, one page at a time", function()
	local g = tabGame(true)
	local tab = g.frames.BlessingsSettingsTab
	eq("under BuffNag's tab", tab.anchor, g.env.BuffNagSettingsTab)
	g.env.BuffNagSettingsPanel.shown = true
	g.env.BuffNagSettingsTab.checked = true
	openTab(g)
	eq("BuffNag's page hidden", g.env.BuffNagSettingsPanel.shown, false)
	eq("BuffNag's tab unchecked", g.env.BuffNagSettingsTab.checked, false)
	-- BuffNag's page opened: ours goes away.
	g.env.BuffNagSettingsPanel.shown = true
	g.env.BuffNagSettingsPanel.scripts.OnShow(g.env.BuffNagSettingsPanel)
	eq("our page hidden", g.frames.BlessingsSettingsPanel.shown, false)
	eq("our tab unchecked", tab.checked, false)
end)

run("tab: with BuffNag and CooldownNag, under CooldownNag's, one page at a time", function()
	local g = tabGame(true, true)
	local tab = g.frames.BlessingsSettingsTab
	eq("under CooldownNag's tab, not on it", tab.anchor, g.env.CooldownNagSettingsTab)
	g.env.CooldownNagSettingsPanel.shown = true
	g.env.CooldownNagSettingsTab.checked = true
	g.env.BuffNagSettingsPanel.shown = true
	openTab(g)
	eq("CooldownNag's page hidden", g.env.CooldownNagSettingsPanel.shown, false)
	eq("CooldownNag's tab unchecked", g.env.CooldownNagSettingsTab.checked, false)
	eq("BuffNag's page hidden", g.env.BuffNagSettingsPanel.shown, false)
	-- CooldownNag's page opened: ours goes away.
	g.env.CooldownNagSettingsPanel.shown = true
	g.env.CooldownNagSettingsPanel.scripts.OnShow(g.env.CooldownNagSettingsPanel)
	eq("our page hidden", g.frames.BlessingsSettingsPanel.shown, false)
	eq("our tab unchecked", tab.checked, false)
end)

run("tab: with CooldownNag only, under its tab", function()
	local g = tabGame(false, true)
	eq("under CooldownNag's tab", g.frames.BlessingsSettingsTab.anchor, g.env.CooldownNagSettingsTab)
end)

run("tab: CooldownNag's tab made after ours, ours moves under it", function()
	local g = tabGame(false, false)
	eq("first under Group Buffs", g.frames.BlessingsSettingsTab.anchor, g.settings.GroupBuffsTab)
	g.env.CooldownNagSettingsTab = Mock(g, "CooldownNagSettingsTab")
	g.settings.scripts.OnShow(g.settings)
	eq("then under CooldownNag's", g.frames.BlessingsSettingsTab.anchor, g.env.CooldownNagSettingsTab)
end)

run("tab: made when the Cooldown Manager loads after login", function()
	local g = Game({ members = party({ { "Ana Light", "PALADIN" } }) })
	check("no tab yet", g.frames.BlessingsSettingsTab == nil)
	local s = { TabButtons = {}, GroupBuffsTab = {} }
	setmetatable(s, getmetatable(g.env.UIParent))
	s.attrs, s.scripts = {}, {}
	g.env.CooldownViewerSettings = s
	g.fire("ADDON_LOADED", "Blizzard_CooldownViewer")
	check("tab made", g.frames.BlessingsSettingsTab ~= nil)
end)

run("not a paladin: no bar, no SELF", function()
	local g = Game({ members = party({ { "Bo Stone", "WARRIOR", true }, { "Cy Dawn", "PALADIN" } }) })
	g.update()
	g.take()
	g.ns.SendSelf()
	local sent = msgs(g.take())
	eq("bar hidden", g.frames.BlessingsBar.shown, false)
	check("only PPLEADER", #sent == 1 and sent[1] == "PPLEADER Bo Stone", joined(sent))
end)

run("time per update, 40-man raid", function()
	local members = {}
	local classes = { "WARRIOR", "ROGUE", "PRIEST", "DRUID", "PALADIN", "HUNTER", "MAGE", "WARLOCK", "SHAMAN" }
	for i = 1, 40 do
		members[i] = { unit = "raid" .. i, name = (i == 1 and "Ana" or ("P" .. i)) .. " Light", class = i == 1 and "PALADIN" or classes[(i % 9) + 1] }
	end
	local g = Game({ members = members, raid = true, char = { row = { 3, 2, 3, 3, 3, 3, 3, 3, 3 } } })
	for i = 1, 40 do
		g.range["raid" .. i] = true
		g.auras["raid" .. i] = { aura("Some Other Buff", 600, g.now), aura("Blessing of Kings", 1000 + i, g.now) }
	end
	g.update()
	local t = os.clock()
	for _ = 1, 100 do
		g.ns.Update()
		g.fire("UNIT_AURA", "raid5")
	end
	local ms = (os.clock() - t) * 1000 / 100
	io.write(string.format("update, 40 members: %.3f ms (offline, lua5.1)\n", ms))
	check("update under 2 ms offline", ms < 2, ms)
end)

-- With PallyPower's own code ---------------------------------------------------

local PP_DIR = "scratchpad/blessings/PallyPower/"
local function PallyPowerGame(me)
	local sent = {}
	local env = setmetatable({}, { __index = _G })
	local function Loose()
		return setmetatable({}, { __index = function() return function() return Loose() end end, __call = function() return Loose() end })
	end
	env._G = env
	-- Forever's project ID is none of the Classic ones (PallyPower's Compat.lua treats
	-- that as Forever); the constants are the client's (Blizzard_FrameXML).
	env.WOW_PROJECT_MAINLINE, env.WOW_PROJECT_CLASSIC, env.WOW_PROJECT_BURNING_CRUSADE_CLASSIC = 1, 2, 5
	env.WOW_PROJECT_WRATH_CLASSIC, env.WOW_PROJECT_ID = 11, 99
	env.PP_IS_FOREVER = true
	env.MAX_PARTY_MEMBERS, env.MAX_RAID_MEMBERS = 4, 40
	env.issecretvalue = function() return false end
	env.LibStub = function(lib)
		if lib == "AceAddon-3.0" then
			return { NewAddon = function(_, name)
				return setmetatable({ name = name }, { __index = function() return function() end end })
			end }
		elseif lib == "AceLocale-3.0" then
			return { GetLocale = function() return setmetatable({}, { __index = function(_, k) return k end }) end }
		end
		return Loose()
	end
	env.UnitName = function() return me:match("^(%S+)") end
	env.GetUnitName = function() return me end
	env.GetSpellInfo = function(id) return SPELL_NAMES[id], nil, id end
	env.C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
	env.C_AddOns = { GetAddOnMetadata = function() return "test" end }
	env.C_Timer = { After = function(_, fn) fn() end }
	env.ChatThrottleLib = { SendAddonMessage = function(_, _, _, msg) sent[#sent + 1] = msg end }
	env.GetNumGroupMembers = function() return 2 end
	env.IsInRaid = function() return false end
	env.IsInGroup = function() return true end
	env.IsInInstance = function() return false end
	env.LE_PARTY_CATEGORY_INSTANCE = 2
	env.GetItemCount = function() return 3 end
	env.IsSpellKnown = function(id) return ALL_KNOWN[id] or false end
	env.GetSpellSubtext = function() return "" end
	env.GetTime = function() return 1000 end
	env.string = setmetatable({ trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end }, { __index = string })
	env.format, env.min, env.floor, env.tinsert, env.tremove = string.format, math.min, math.floor, table.insert, table.remove
	env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
	env.strsplit = function(sep, s)
		local out = {}
		for piece in (s .. sep):gmatch("(.-)" .. sep:gsub("%%", "%%%%")) do out[#out + 1] = piece end
		return unpack(out)
	end
	-- PallyPower.lua makes the addon; PallyPowerValues.lua fills it.
	local chunk = assert(loadfile(PP_DIR .. "PallyPower.lua"))
	setfenv(chunk, env)
	chunk()
	local values = assert(loadfile(PP_DIR .. "PallyPowerValues.lua"))
	setfenv(values, env)
	values()
	local PP = env.PallyPower
	PP.UpdateLayout = function() end
	PP.player = me
	PP.realm = "PvE"
	-- File locals reached through ParseMessage / SendSelf.
	local function upvalue(fn, want)
		local i = 1
		while true do
			local name, value = debug.getupvalue(fn, i)
			if not name then return nil end
			if name == want then return value, i end
			i = i + 1
		end
	end
	local function setUp(fn, want, v)
		local _, i = upvalue(fn, want)
		debug.setupvalue(fn, i, v)
	end
	setUp(PP.ParseMessage, "initialized", true)
	return {
		PP = PP, env = env, sent = sent,
		allPallys = function() return upvalue(PP.ParseMessage, "AllPallys") end,
		leaders = function() return upvalue(PP.CheckLeader, "leaders") end,
		setUp = setUp,
	}
end

local havePP = io.open(PP_DIR .. "PallyPower.lua") ~= nil
if not havePP then
	io.write("skipped: PallyPower's source is not in " .. PP_DIR .. "\n")
else
	run("PallyPower reads our SELF, ASELF, FREEASSIGN", function()
		local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN" } }), symbols = 2 })
		g.ns.Row("Ana Light")[2] = 2
		g.ns.Row("Ana Light")[3] = 1
		g.take()
		g.ns.SendSelf()
		local pp = PallyPowerGame("Cy Dawn")
		for _, m in ipairs(g.take()) do
			pp.PP:ParseMessage("Ana Light", m.msg)
		end
		local a = pp.env.PallyPower_Assignments["Ana Light"]
		eq("PallyPower row", a and table.concat(a, ""), "021000000")
		local p = pp.allPallys()["Ana Light"]
		eq("Wisdom rank", p and p[1] and p[1].rank, 6)
		eq("Might rank", p and p[2] and p[2].rank, 7)
		eq("Kings rank", p and p[3] and p[3].rank, 1)
		eq("no Salvation", p and p[4], nil)
		check("aura table present", p and type(p.AuraInfo) == "table" and next(p.AuraInfo) == nil)
		eq("free assign", p and p.freeassign, false)
		eq("symbols", p and tonumber(p.symbols), 2)
	end)

	run("PallyPower takes our leader's PASSIGN and ASSIGN", function()
		local g = Game({ members = party({ { "Ana Light", "PALADIN", true }, { "Cy Dawn", "PALADIN" } }) })
		g.update()
		local pp = PallyPowerGame("Cy Dawn")
		pp.leaders()["Ana Light"] = true
		g.fire("CHAT_MSG_ADDON", "PLPWR", "SELF 202010nnnnnn@nnnnnnnnn", "PARTY", "Cy Dawn")
		g.take()
		g.now = g.now + 5
		g.update()
		for _, m in ipairs(g.take()) do
			pp.PP:ParseMessage("Ana Light", m.msg)
		end
		eq("Cy's row in PallyPower", table.concat(pp.env.PallyPower_Assignments["Cy Dawn"] or {}, ""), "333333333")
		-- A click in our grid.
		g.ns.Row("Cy Dawn")[7] = 0
		g.ns.Send(g.ns.EncodeAssign("Cy Dawn", 7, 0))
		for _, m in ipairs(g.take()) do
			pp.PP:ParseMessage("Ana Light", m.msg)
		end
		eq("cell cleared in PallyPower", pp.env.PallyPower_Assignments["Cy Dawn"][7], 0)
		-- A per-player override, then its removal.
		g.ns.SetOverride("Cy Dawn", 4, "Leaf Green", 1)
		for _, m in ipairs(g.take()) do
			pp.PP:ParseMessage("Ana Light", m.msg)
		end
		local per = pp.env.PallyPower_NormalAssignments["Cy Dawn"]
		eq("override in PallyPower", per and per[4] and per[4]["Leaf Green"], 1)
		g.ns.SetOverride("Cy Dawn", 4, "Leaf Green", 0)
		for _, m in ipairs(g.take()) do
			pp.PP:ParseMessage("Ana Light", m.msg)
		end
		eq("override removed in PallyPower", per[4]["Leaf Green"], nil)
	end)

	run("we read PallyPower's own SendSelf", function()
		local pp = PallyPowerGame("Cy Dawn")
		pp.setUp(pp.PP.SendSelf, "initialized", true)
		pp.setUp(pp.PP.SendSelf, "isPally", true)
		pp.allPallys()["Cy Dawn"] = { [1] = { rank = 5, talent = 0 }, [2] = { rank = 7, talent = 0 }, [3] = { rank = 1, talent = 0 },
			AuraInfo = {}, CooldownInfo = {} }
		pp.env.PallyPower_Assignments["Cy Dawn"] = { 2, 2, 1, 1, 1, 1, 1, 1, 1 }
		pp.env.PallyPower_NormalAssignments["Cy Dawn"] = { [1] = { ["Bo Stone"] = 3 } }
		pp.PP.opt = { freeassign = true }
		pp.PP:SendSelf()
		local g = Game({ members = party({ { "Ana Light", "PALADIN" }, { "Cy Dawn", "PALADIN" }, { "Bo Stone", "WARRIOR" } }) })
		g.update()
		for _, msg in ipairs(pp.sent) do
			g.fire("CHAT_MSG_ADDON", "PLPWR", msg, "PARTY", "Cy Dawn-PvE")
		end
		eq("row", rowString(g.ns, "Cy Dawn"), "221111111")
		local p = g.ns.pallys["Cy Dawn"]
		eq("Wisdom rank", p and p.ranks[1], 5)
		eq("Might rank", p and p.ranks[2], 7)
		eq("free assign", p and p.free, true)
		eq("symbols", p and p.symbols, 3)
		eq("per-player Kings on Bo", g.ns.normal["Cy Dawn"] and g.ns.normal["Cy Dawn"][1]["Bo Stone"], 3)
		check("may assign Cy (free)", g.ns.MayAssign("Ana Light", "Cy Dawn"))
		io.write("PallyPower sent: " .. joined(pp.sent) .. "\n")
	end)
end

io.write(string.format("%d checks, %d failed\n", checks, failures))
os.exit(failures == 0 and 0 or 1)
