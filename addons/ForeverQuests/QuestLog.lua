-- QuestLog.lua: a green check in front of a quest's track checkbox in the
-- map's quest log, when the quest is ready to hand in.
--
-- The rows are the game's (QuestLogTitleTemplate): pooled, and set up
-- again for whichever quest on every QuestLogQuests_Update. A check is a
-- texture of our own on such a row, kept in a table of ours. Nothing is
-- written to a row and nothing of it is moved; it is only read, after the
-- game is done with the list.

local SIZE = 16
local GAP = 2
-- The quest tracker's check of a finished objective. Forever has its own
-- drawing of much of the game's art, named with -c60.
local ART = "ui-questtracker-tracker-check"

local checks = {} -- row -> our check on it
local art

local function Art()
	if not art then
		local own = ART .. "-c60"
		art = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(own) and own or ART
	end
	return art
end

-- In front of the checkbox, or of what the game has put in front of it:
-- the quest's type as an icon or in words, the storyline icon.
local function Before(row)
	for _, key in ipairs({ "TagText", "StorylineTexture", "TagTexture" }) do
		local region = row[key]
		if region and region:IsShown() then
			return region
		end
	end
	return row.Checkbox
end

local function Update()
	local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
	if not pool or not pool.EnumerateActive then
		return
	end
	for row in pool:EnumerateActive() do
		local questID = row.questID
		local check = checks[row]
		if questID and row.Checkbox and C_QuestLog.IsComplete(questID) then
			if not check then
				check = row:CreateTexture(nil, "OVERLAY")
				check:SetSize(SIZE, SIZE)
				check:SetAtlas(Art())
				checks[row] = check
			end
			check:ClearAllPoints()
			check:SetPoint("RIGHT", Before(row), "LEFT", -GAP, 0)
			check:Show()
		elseif check then
			check:Hide()
		end
	end
end

local hooked = false

local function Hook()
	if hooked or type(QuestLogQuests_Update) ~= "function" then
		return
	end
	hooked = true
	hooksecurefunc("QuestLogQuests_Update", Update)
	Update()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED") -- the quest log's code may come later
events:SetScript("OnEvent", Hook)
