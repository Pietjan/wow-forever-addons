-- Offline checks for STFU, loaded on a stand-in game: lines as Questie,
-- RestedXP and Polestar build them (from their sources) and ordinary chat
-- run through the registered filters; then a chat frame with lines from
-- addons, from the game's event handler (with a chat type id) and from a
-- chat addon's history, through load, the loading screen and the timer.
--   lua5.1 scripts/stfu-test.lua
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local filters = {}
ChatFrameUtil = {
	AddMessageEventFilter = function(event, fn)
		filters[event] = filters[event] or {}
		table.insert(filters[event], fn)
	end,
}
local secret = {}
issecretvalue = function(v) return secret[v] == true end

-- A chat frame as ScrollingMessageFrame keeps it: newest first.
local function NewChatFrame()
	local f = { lines = {} }
	function f:AddMessage(msg, r, g, b, ...)
		table.insert(self.lines, 1, { msg = msg, r = r, g = g, b = b, extra = { n = select("#", ...), ... } })
	end
	function f:BackFillMessage(msg, r, g, b, ...)
		table.insert(self.lines, { msg = msg, r = r, g = g, b = b, extra = { n = select("#", ...), ... } })
	end
	function f:RemoveMessagesByPredicate(pred)
		for i = #self.lines, 1, -1 do
			local l = self.lines[i]
			if pred(l.msg, l.r, l.g, l.b, unpack(l.extra, 1, l.extra.n)) then table.remove(self.lines, i) end
		end
	end
	function f:Has(msg)
		for _, l in ipairs(self.lines) do
			if l.msg == msg then return true end
		end
		return false
	end
	return f
end

function hooksecurefunc(t, name, fn)
	local orig = t[name]
	t[name] = function(...)
		local a, b, c, d, e = orig(...)
		fn(...)
		return a, b, c, d, e
	end
end

local eventFrames, timers = {}, {}
function CreateFrame()
	local f = { events = {} }
	function f:RegisterEvent(e) self.events[e] = true end
	function f:UnregisterEvent(e) self.events[e] = nil end
	function f:SetScript(_, fn) self.onEvent = fn end
	table.insert(eventFrames, f)
	return f
end
local function Fire(event, ...)
	for _, f in ipairs(eventFrames) do
		if f.events[event] then f.onEvent(f, event, ...) end
	end
end
C_Timer = { After = function(_, fn) table.insert(timers, fn) end }
local function RunTimers()
	local list = timers
	timers = {}
	for _, fn in ipairs(list) do fn() end
end

NUM_CHAT_WINDOWS = 2
ChatFrame1, ChatFrame2 = NewChatFrame(), NewChatFrame()
local chat = ChatFrame1
local SYSTEM = 1 -- a chat type id, as the event handler passes it
local function Print(msg) chat:AddMessage(msg) end -- Blizzard's print handler

-- Addons that loaded before STFU and printed at once.
Print("|cff33ff99Auctionator|r: loaded, v300.1")
chat:AddMessage("Baganator: type /bgr", 1, 1, 0)
chat:AddMessage("Welcome to World of Warcraft!", 1, 1, 0, SYSTEM)

local ns = {}
assert(loadfile("addons/STFU/STFU.lua"))("STFU", ns)

-- True when the line, sent on event, is dropped.
local function dropped(event, msg)
	for _, fn in ipairs(filters[event] or {}) do
		if fn(nil, event, msg, "Someone-PvE") then return true end
	end
	return false
end

local link = "|cffffff00|Hquest:783:1|h[A Threat Within]|h|r"
local item = "|cffffffff|Hitem:5179:0|h[Moss-twined Heart]|h|r"

local function hides(event, msg)
	return function() check("hides " .. event .. " " .. msg, dropped(event, msg)) end
end

local function shows(event, msg)
	return function() check("shows " .. event .. " " .. msg, not dropped(event, msg)) end
end

-- Questie: _GetAnnounceMarker() .. message
hides("CHAT_MSG_PARTY", "{rt1} Questie: Quest Accepted: " .. link)()
hides("CHAT_MSG_RAID", "{rt1} Questie: Kobold Vermin slain: 10/10 for " .. link .. "!")()
hides("CHAT_MSG_PARTY_LEADER", "{rt1} Questie : Quête Terminée: " .. link)()
hides("CHAT_MSG_INSTANCE_CHAT", "{звезда} Questie: Quest Completed: " .. link)()
hides("CHAT_MSG_RAID_LEADER", "{rt1} Questie: Picked up " .. item .. " which starts " .. link .. "!")()
-- RestedXP: BuildNotification "{rt3} %s: %s" with addon.title
hides("CHAT_MSG_PARTY", "{rt3} RestedXP Guides: I just leveled up to 12")()
hides("CHAT_MSG_GUILD", "{rt3} RestedXP Guides: I just leveled from 11 to 12 in 1h 3m")()
hides("CHAT_MSG_EMOTE", "{rt3} RestedXP Guides: I just leveled up to 12")()
hides("CHAT_MSG_PARTY", "{rt3} RestedXP 指南: Flying to Orgrimmar ETA 2m")()
-- Polestar: L["{rt1} Polestar: "] .. text
hides("CHAT_MSG_PARTY", "{rt1} Polestar: " .. link .. " is ready to turn in")()
hides("CHAT_MSG_INSTANCE_CHAT_LEADER", "{rt1} Polestar : " .. link .. " Plagued Hide 5/5")()
hides("CHAT_MSG_PARTY", "{звезда} Polestar: looted " .. item .. ", which starts " .. link)()

-- People talking
shows("CHAT_MSG_PARTY", "anyone have Questie: is it good?")()
shows("CHAT_MSG_PARTY", "{rt1} pull this one")()
shows("CHAT_MSG_PARTY", "{rt1} Questie is broken again, it says nothing")()
shows("CHAT_MSG_GUILD", "{rt8} Polestar or RestedXP, which is better")()
shows("CHAT_MSG_PARTY", "Questie: Quest Accepted: " .. link)()
shows("CHAT_MSG_SAY", "{rt1} Questie: Quest Accepted: " .. link)()

-- A secret line is never touched (and never read)
local s = "{rt1} Questie: Quest Accepted: secret"
secret[s] = true
shows("CHAT_MSG_PARTY", s)()

-- Quest shares you already have (enUS strings from GlobalStrings) ------------

local onQuest = "%s's attempt to share quest \"%s\" failed. You are already on that quest."
hides("CHAT_MSG_SYSTEM", onQuest:format("Ygram Tejeformas", "Going, Going, Guano!"))()
hides("CHAT_MSG_SYSTEM", onQuest:format("Shankos Galesong", "A Vengeful Fate"))()
hides("CHAT_MSG_SYSTEM", onQuest:format("Bob", "Why? (100%) [Part 1] - more."))()
shows("CHAT_MSG_SYSTEM", ("%s's attempt to share quest \"%s\" failed. You have completed that quest."):format("Bob", "A Vengeful Fate"))()
shows("CHAT_MSG_SYSTEM", ("%s's attempt to share quest \"%s\" failed. Your quest log is full."):format("Bob", "A Vengeful Fate"))()
shows("CHAT_MSG_SYSTEM", "Bob has joined the party.")()
shows("CHAT_MSG_PARTY", onQuest:format("Bob", "typed by a player in party chat"))()
local secretShare = onQuest:format("Bob", "secret")
secret[secretShare] = true
shows("CHAT_MSG_SYSTEM", secretShare)()

-- Login and reload --------------------------------------------------------

local function loginLines()
	check("earlier addon print swept at load", not chat:Has("|cff33ff99Auctionator|r: loaded, v300.1"))
	check("earlier addon line with colour swept at load", not chat:Has("Baganator: type /bgr"))
	check("game line before load kept", chat:Has("Welcome to World of Warcraft!"))

	Print("Questie v11.2 loaded")
	chat:AddMessage("Your guild's message of the day: raid at 8", 0.25, 1, 0.25, SYSTEM)
	ChatFrame2:AddMessage("SomeAddon: hello on the second window")
	check("print after load dropped", not chat:Has("Questie v11.2 loaded"))
	check("game line after load kept", chat:Has("Your guild's message of the day: raid at 8"))
	check("second window print dropped", not ChatFrame2:Has("SomeAddon: hello on the second window"))

	Fire("PLAYER_ENTERING_WORLD", false, true) -- a reload
	chat:BackFillMessage("[Guild] Bob: yesterday's line", 0.25, 1, 0.25)
	Print("RXP: guide loaded")
	check("history put back by a chat addon kept", chat:Has("[Guild] Bob: yesterday's line"))
	check("print during the window dropped", not chat:Has("RXP: guide loaded"))

	RunTimers()
	Print("CooldownNag usage: /cdnag")
	check("print after the window shown", chat:Has("CooldownNag usage: /cdnag"))
	Fire("PLAYER_ENTERING_WORLD", false, false) -- a zone change later
	Print("TrackSwap on")
	check("print after a zone change shown", chat:Has("TrackSwap on"))
end
loginLines()

-- Spoken, any time ------------------------------------------------------------

local function spokenHidden(msg)
	return function()
		Print(msg)
		check("Spoken line dropped: " .. msg, not chat:Has(msg))
	end
end

local function kept(msg, id)
	return function()
		chat:AddMessage(msg, 1, 1, 1, id)
		check("kept: " .. msg, chat:Has(msg))
	end
end

-- From Spoken's sources (Feedback.lua TAG, Spoken_Places PREFIX, ...)
spokenHidden("|cffffff00[|r|cffffd100Spoken|r |TInterface\\AddOns\\Spoken\\icon.tga:0:0:0:0|t|cffffff00]|r |cffa0a0ffRate the voices|r")()
spokenHidden("|cff66bbffSpoken Places|r: discovered \"Razor Hill\" -- queued")()
spokenHidden("|cff66bbffSpoken Quests:|r voice pack loaded")()
spokenHidden("|cFF00CCFFSpoken Gossip:|r text")()
spokenHidden("|cff80c0ffSpoken Readables|r: on")()
spokenHidden("|cffff5555Spoken|r: no face")()
spokenHidden("Spoken: Dialog volume set to 80%, apart from the other volume sliders")()
spokenHidden("|cFFFF4040Spoken Quests test failed: refused (play).|r")()
kept("Spokenly yours, CooldownNag")()
kept("BuffNag: Spoken word missing")()
kept("[Party] Bob: Spoken is great", SYSTEM)()

io.write(string.format("stfu: %d checks, %d failed\n", checks, failures))
if failures > 0 then os.exit(1) end
