-- Switch off the quest areas the game paints over the map and minimap.
--
-- World map: Blizzard's single QuestBlobPin redraws on every selection
-- change. A post-hook on its Refresh wipes the drawing again and only puts
-- back areas of quests we have no dots for, so those keep some guidance.
--
-- Minimap: the engine draws the areas itself; all we can do is make them
-- fully transparent.

local _, ns = ...

local hooked = {}

local function RedrawBlobs(pin)
	pin:DrawNone()
	if not pin.mapAllowsBlobs or not GetCVarBool("questPOI") then
		return
	end
	local candidates = {
		not pin.focusedQuestID and pin.questID or nil,
		pin.highlightedQuestID,
		pin.focusedQuestID,
		POIButtonHighlightManager and POIButtonHighlightManager:GetQuestID() or nil,
	}
	for i = 1, 4 do
		local questID = candidates[i]
		if questID and questID > 0 and not ns.HasMarkers(questID) then
			pin:TryDrawQuest(questID)
		end
	end
end

function ns.HideMapAreas()
	if not WorldMapFrame or not WorldMapFrame.EnumeratePinsByTemplate then
		return
	end
	for pin in WorldMapFrame:EnumeratePinsByTemplate("QuestBlobPinTemplate") do
		if not hooked[pin] then
			hooked[pin] = true
			hooksecurefunc(pin, "Refresh", RedrawBlobs)
		end
		RedrawBlobs(pin)
	end
end

-- The glowing ring the game draws on the minimap at the focused quest's
-- place is no quest area: making the areas transparent does nothing to it.
-- It is one of the minimap's tracking filters, QuestPOIs, which the
-- tracking menu does not list and switches on again with "Uncheck all".
-- Found in game by switching things off one at a time; only this did it.
--
-- Whether a filter is on is read through whichever form of the API this
-- client has: newer ones return a table, older ones a list of values.
local function FilterIsOn(index)
	local info, _, active = C_Minimap.GetTrackingInfo(index)
	if type(info) == "table" then
		return info.active
	end
	return active
end

local markerWatch

local function HideMinimapMarker()
	local wanted = Enum and Enum.MinimapTrackingFilter and Enum.MinimapTrackingFilter.QuestPOIs
	if not (wanted and C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.GetTrackingFilter and C_Minimap.SetTracking) then
		return
	end
	-- Not in a fight: tracking is left alone there, as TrackSwap leaves it.
	-- The watch below comes back to it when the fight is over.
	if InCombatLockdown and InCombatLockdown() then
		return
	end
	for index = 1, C_Minimap.GetNumTrackingTypes() do
		local filter = C_Minimap.GetTrackingFilter(index)
		-- Only when it reads as on: switching it off tells us again
		-- through the watch, and must then find nothing left to do.
		if filter and filter.filterID == wanted and FilterIsOn(index) == true then
			pcall(C_Minimap.SetTracking, index, false)
		end
	end
end

function ns.HideMinimapAreas()
	for _, method in ipairs({ "SetQuestBlobInsideAlpha", "SetQuestBlobOutsideAlpha", "SetQuestBlobRingAlpha" }) do
		if Minimap[method] then
			pcall(Minimap[method], Minimap, 0)
		end
	end
	HideMinimapMarker()
	if not markerWatch then
		markerWatch = CreateFrame("Frame")
		markerWatch:RegisterEvent("MINIMAP_UPDATE_TRACKING") -- something switched tracking
		markerWatch:RegisterEvent("PLAYER_REGEN_ENABLED") -- a fight is over
		markerWatch:RegisterEvent("PLAYER_ENTERING_WORLD")
		markerWatch:SetScript("OnEvent", HideMinimapMarker)
	end
end

-- Blizzard's quest icons on the world map: the "..." in-progress icons go,
-- the dots take their place; a "?" turn-in icon shows only for a tracked,
-- open or hovered quest. The icons are
-- Blizzard's QuestPinTemplate pins, re-acquired on every refresh of the
-- quest data provider, so a post-hook on that refresh puts them out of
-- sight again.
--
-- Out of sight is fully transparent with the mouse off, never Hide or
-- Show. Those run the pin's own scripts (POIButtonMixin:OnHide, OnShow),
-- which take it from and add it to a list of the game's (EventRegistry,
-- "Supertracking.OnChanged") as us; the game reads its entry there when it
-- next places the pin, and its work then counts as ours: in a fight it is
-- refused the pin's mouse set-up ("Interface action failed because of an
-- AddOn"). Read in Blizzard's code 2026-11-28, as one of two ways the
-- saved error of that day can have come about; not shown in game which.

local hiddenIcons = {} -- pin -> true: out of sight since the last refresh
local hookedProviders = {}
-- pin -> { click, motion }: its mouse as the game had it, while we hold it
-- off. Kept over refreshes: a pin goes back into the game's pool as we
-- left it, and may come out for a quest whose icon shows.
local held = {}

local function MouseOff(pin)
	if not held[pin] then
		held[pin] = { pin:IsMouseClickEnabled(), pin:IsMouseMotionEnabled() }
		pin:EnableMouse(false)
	end
end

local function MouseBack(pin)
	local was = held[pin]
	if was then
		held[pin] = nil
		pin:SetMouseClickEnabled(was[1])
		pin:SetMouseMotionEnabled(was[2])
	end
end

-- Our own show/hide of an icon fades like the dots. Quest pins do not
-- manage their alpha themselves, so it is ours.
local FADE = 0.2 -- seconds
local fadingIcons = {} -- pin -> true fading in, false fading out
local fader = CreateFrame("Frame")

local function FadeIcons(_, elapsed)
	local step = elapsed / FADE
	for pin, fadeIn in pairs(fadingIcons) do
		local alpha = pin:GetAlpha() + (fadeIn and step or -step)
		if fadeIn and alpha >= 1 then
			pin:SetAlpha(1)
			fadingIcons[pin] = nil
		elseif not fadeIn and alpha <= 0 then
			pin:SetAlpha(0)
			fadingIcons[pin] = nil
		else
			pin:SetAlpha(alpha)
		end
	end
	if not next(fadingIcons) then
		fader:SetScript("OnUpdate", nil)
	end
end

-- The mouse goes with where the fade ends, at once: an icon on its way out
-- no longer answers it, one on its way in does.
local function FadeIcon(pin, fadeIn)
	if fadeIn then
		MouseBack(pin)
	else
		MouseOff(pin)
	end
	fadingIcons[pin] = fadeIn
	fader:SetScript("OnUpdate", FadeIcons)
end

-- After a refresh every pin is placed anew: put alphas back, stop all fades.
local function StopIconFades()
	for pin in pairs(fadingIcons) do
		pin:SetAlpha(1)
	end
	wipe(fadingIcons)
	fader:SetScript("OnUpdate", nil)
end

local function UpdateQuestIcons(instant)
	if not WorldMapFrame or not WorldMapFrame.EnumeratePinsByTemplate then
		return
	end
	for pin in WorldMapFrame:EnumeratePinsByTemplate("QuestPinTemplate") do
		local questID = pin.GetQuestID and pin:GetQuestID()
		local style = pin.GetStyle and pin:GetStyle()
		local hide = false
		if questID and ns.ready then
			if style == POIButtonUtil.Style.QuestInProgress then
				hide = true
			elseif style == POIButtonUtil.Style.QuestComplete then
				hide = not ns.ShowsTurnIn(questID)
			end
		end
		if hide then
			if not hiddenIcons[pin] then
				hiddenIcons[pin] = true
				if instant then
					fadingIcons[pin] = nil
					MouseOff(pin)
					pin:SetAlpha(0)
				else
					FadeIcon(pin, false)
				end
			end
		elseif hiddenIcons[pin] then
			hiddenIcons[pin] = nil
			FadeIcon(pin, true)
		elseif held[pin] then
			-- Left out of sight for another quest, placed again for this one.
			fadingIcons[pin] = nil
			MouseBack(pin)
			pin:SetAlpha(1)
		end
	end
end

-- Selecting a quest pings its icon's spot; with the icon hidden, hide the
-- ping too.
local function HidePing(provider)
	local ping = provider.pingPin
	if not ping or not ping.GetID then
		return
	end
	local idKey, id = ping:GetID()
	if idKey ~= "questID" then
		return
	end
	for pin in pairs(hiddenIcons) do
		if pin:GetQuestID() == id then
			ping:Hide()
			return
		end
	end
end

function ns.HideMapIcons()
	if not WorldMapFrame or type(WorldMapFrame.dataProviders) ~= "table" then
		return
	end
	for provider in pairs(WorldMapFrame.dataProviders) do
		if not hookedProviders[provider] and provider.AddQuest and provider.GetPinTemplate
			and provider:GetPinTemplate() == "QuestPinTemplate" then
			hookedProviders[provider] = true
			hooksecurefunc(provider, "RefreshAllData", function(self)
				wipe(hiddenIcons) -- every pin was released and placed again
				StopIconFades()
				UpdateQuestIcons(true)
				HidePing(self)
			end)
			if provider.PingQuestID then
				hooksecurefunc(provider, "PingQuestID", HidePing)
			end
		end
	end
	UpdateQuestIcons(false)
end

-- The minimap's hover tooltip still lists the quest areas under the cursor
-- although they are invisible: a quest title line followed by "- 4/5 ..."
-- objective lines. Blizzard fills it every frame through
-- GameTooltip:SetMinimapMouseover(); afterwards we rebuild it without those
-- lines (herbs, ore, people and the rest stay), or hide it if nothing is left.

local function QuestTitles()
	local titles = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader and info.title then
			titles[info.title] = true
		end
	end
	return titles
end

-- One tooltip line can hold several rows joined by line breaks; a quest
-- area is its title row plus the "- ..." rows after it.
local function StripRows(text, titles, dash, state)
	local kept = {}
	for row in (text .. "\n"):gmatch("(.-)\n") do
		local plain = row:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		if titles[plain] then
			state.inQuest, state.removed = true, true
		elseif state.inQuest and plain:sub(1, #dash) == dash then
			state.removed = true
		else
			state.inQuest = false
			kept[#kept + 1] = row
		end
	end
	return table.concat(kept, "\n")
end

local function StripQuestAreas(tooltip)
	if not ns.ready then
		return
	end
	local titles = QuestTitles()
	local dash = QUEST_DASH or "- "
	local state = { inQuest = false, removed = false }
	local keep = {}
	local raw = {}
	for i = 1, tooltip:NumLines() do
		local line = _G[tooltip:GetName() .. "TextLeft" .. i]
		local text = line and line:GetText()
		if text == nil or (issecretvalue and issecretvalue(text)) then
			return -- leave anything we cannot read alone
		end
		raw[#raw + 1] = text
		local rest = StripRows(text, titles, dash, state)
		if rest ~= "" then
			local r, g, b = line:GetTextColor()
			keep[#keep + 1] = { rest, r, g, b }
		end
	end
	ns.lastMinimapTip = raw
	if not state.removed then
		return
	end
	if #keep == 0 then
		tooltip:Hide()
		return
	end
	tooltip:ClearLines()
	for _, line in ipairs(keep) do
		tooltip:AddLine(line[1], line[2], line[3], line[4])
	end
	tooltip:Show()
end

function ns.HideMinimapAreaTooltips()
	if GameTooltip.SetMinimapMouseover then
		hooksecurefunc(GameTooltip, "SetMinimapMouseover", function(tooltip)
			pcall(StripQuestAreas, tooltip)
		end)
	end
end
