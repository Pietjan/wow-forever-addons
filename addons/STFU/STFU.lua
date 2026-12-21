-- STFU: drops the chat lines other players' quest addons post, the game's
-- "already on that quest" line when someone shares a quest you have, and
-- what addons print to chat at login and reload (see the end of the file).
--
-- Each addon starts its lines with a raid-icon token and its name, sent as
-- plain text (the token is drawn as an icon only when the line is shown):
--   Questie  (Modules/QuestieAnnounce.lua)  "{rt1} Questie: ", frFR "{rt1} Questie : ",
--            ruRU "{звезда} Questie: "; party, raid and instance chat
--   RestedXP (Communications.lua)           "{rt3} RestedXP Guides: ", zhCN "{rt3} RestedXP 指南: ";
--            party, guild, and an emote when solo
--   Polestar (Quests/PartyChat.lua)         "{rt1} Polestar: ", frFR "{rt1} Polestar : ",
--            ruRU "{звезда} Polestar: "; party and instance chat
--
-- A message event filter returning true drops the line. Blizzard skips
-- filters while the line's text is secret (boss fights, PvP), so a line sent
-- during one still shows; nothing in addon code can read it then.

local _, ns = ...

-- After the "{token}" and spaces: the name, then a colon within a few bytes
-- ("Questie:", "Questie :", "RestedXP Guides:", "RestedXP 指南:").
local NAMES = { "Questie", "RestedXP", "Polestar" }

local EVENTS = {
	"CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
	"CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
	"CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
	"CHAT_MSG_GUILD", "CHAT_MSG_EMOTE",
}

local IsSecret = issecretvalue or function() return false end

-- True when msg is one of those addons' lines.
function ns.IsAddonSpam(msg)
	if type(msg) ~= "string" or IsSecret(msg) then return false end
	local rest = msg:match("^{[^}]+}%s*(.*)$")
	if not rest then return false end
	for _, name in ipairs(NAMES) do
		local colon = rest:sub(1, #name) == name and rest:find(":", #name + 1, true)
		if colon and colon - #name <= 17 then return true end
	end
	return false
end

local function filter(_, _, msg)
	if ns.IsAddonSpam(msg) then return true end
	return false
end

local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
if add then
	for _, event in ipairs(EVENTS) do add(event, filter) end
end

---------------------------------------------------------------------------
-- Quest shares you already have
--
-- When someone shares a quest you are already on, the game puts a system
-- line in chat: ERR_QUEST_PUSH_ONQUEST_TO_RECIPIENT_S, enUS
--   %s's attempt to share quest "%s" failed. You are already on that quest.
-- No Blizzard Lua prints it, so it comes as CHAT_MSG_SYSTEM. The pattern is
-- built from the game's own string, so it follows the client's language.

local ONQUEST = ERR_QUEST_PUSH_ONQUEST_TO_RECIPIENT_S
	or "%s's attempt to share quest \"%s\" failed. You are already on that quest."

local function ToPattern(format)
	local parts = {}
	-- "%s" or a numbered "%1$s", as some languages write it
	for piece in (format .. "%s"):gmatch("(.-)%%%d*%$?s") do
		parts[#parts + 1] = piece:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
	end
	return "^" .. table.concat(parts, ".+") .. "$"
end

local onQuestPattern = ToPattern(ONQUEST)

-- True when msg is the game telling you a shared quest is already in your log.
function ns.IsAlreadyOnQuest(msg)
	if type(msg) ~= "string" or IsSecret(msg) then return false end
	return msg:find(onQuestPattern) ~= nil
end

if add then
	add("CHAT_MSG_SYSTEM", function(_, _, msg)
		return ns.IsAlreadyOnQuest(msg)
	end)
end

---------------------------------------------------------------------------
-- Addon lines at login and reload
--
-- The game's own lines reach a chat frame through its event handler, which
-- passes the chat type's id after the colour: AddMessage(text, r, g, b, id).
-- print() and addons' own DEFAULT_CHAT_FRAME:AddMessage(text[, r, g, b])
-- pass none. From the moment STFU loads until WINDOW seconds after the
-- loading screen of a login or reload, a line without an id is taken out
-- again as soon as it is added (a post-hook on AddMessage, then the
-- frame's RemoveMessagesByPredicate, both left for addons by Blizzard).
-- Lines added before STFU loaded (addons earlier in the load order) are
-- swept once when it loads. BackFillMessage is not hooked, so history put
-- back by a chat addon (ForeverChat does it at PLAYER_ENTERING_WORLD) stays.

local WINDOW = 5
local quiet = true

-- An addon line: no number after the colour.
local function IsAddonLine(msg, _, _, _, id)
	return type(id) ~= "number" and not IsSecret(msg)
end
ns.IsAddonLine = IsAddonLine

local function Sweep(frame)
	pcall(frame.RemoveMessagesByPredicate, frame, IsAddonLine)
end

-- Spoken's own lines, at any time. With colour codes taken out they start
-- "Spoken: ", "Spoken Places: ", "Spoken Quests: ", "Spoken Readables: ",
-- "Spoken Gossip: " and the like, or "[Spoken <icon>] " (its feedback
-- invitation, sent 10 seconds after the loading screen). Its replies to
-- its own slash commands that carry no such prefix stay.
function ns.IsSpokenLine(msg)
	if type(msg) ~= "string" or IsSecret(msg) then return false end
	local plain = msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return plain == "Spoken" or plain:find("^%[?Spoken[%s:%]]") ~= nil
end

local function OnAddMessage(frame, msg, r, g, b, id)
	if type(id) == "number" or IsSecret(msg) or type(msg) ~= "string" then return end
	if not (quiet or ns.IsSpokenLine(msg)) then return end
	pcall(frame.RemoveMessagesByPredicate, frame, function(text, _, _, _, lineID)
		return type(lineID) ~= "number" and not IsSecret(text) and text == msg
	end)
end

for i = 1, NUM_CHAT_WINDOWS or 10 do
	local frame = _G["ChatFrame" .. i]
	if frame and type(frame.RemoveMessagesByPredicate) == "function" then
		Sweep(frame)
		hooksecurefunc(frame, "AddMessage", OnAddMessage)
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(self, _, isLogin, isReload)
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	if isLogin or isReload then
		C_Timer.After(WINDOW, function() quiet = false end)
	else
		quiet = false
	end
end)
