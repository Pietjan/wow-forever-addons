-- ForeverJournal, ways in: the old addons' commands, and a Journal button
-- where the work is.
--
-- Commands, each only while the addon it was moved from is not loaded (so
-- a command is never answered twice), registered at login:
--   /profit, /craftprofit   Gold, Craft            (was CraftProfit)
--   /farmlist               Gold, Farm             (CraftProfit's; /farm
--                                                   is ForeverWalk's farm stops)
--   /crates                 Gold, Crates           (CraftProfit)
--   /sell, /selllist        Gold, Sell             (SellAdvice)
--   /upgrades               Gear                   (ForeverUpgrades;
--                                                   /upgradearrow is Gear/Arrow.lua's)
--   /altnag [days|hours|forget ...]   Characters    (AltNag)
--   /find, /foreversearch [text|time] Search       (ForeverSearch)
--   /loot                   Dungeons (new)
-- Buttons, shown only there:
--   on the auction house: the Journal on Gold with the plan unfolded
--   on a profession window: the Journal on Craft, that profession
-- The places of both buttons are guesses until seen in game.

local _, ns = ...
local W = {}
ns.WaysIn = W

local function Loaded(name)
	local api = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
	return api and api(name) and true or false
end

local function Gold(sub)
	return function()
		ns.Open("gold")
		if sub and ns.goldPane then
			ns.goldPane.SelectSub(sub)
		end
	end
end

-- Each: the addon it was moved from (nil: new), its key, its words, what it does.
local COMMANDS = {
	{ "CraftProfit", "JOURNALPROFIT", { "/profit", "/craftprofit" }, Gold("craft") },
	{ "CraftProfit", "JOURNALFARM", { "/farmlist" }, Gold("farm") },
	{ "CraftProfit", "JOURNALCRATES", { "/crates" }, Gold("crates") },
	{ "SellAdvice", "JOURNALSELL", { "/sell", "/selllist" }, Gold("sell") },
	{ "ForeverUpgrades", "JOURNALUPGRADES", { "/upgrades" }, function() ns.Open("gear") end },
	{ "AltNag", "JOURNALALTNAG", { "/altnag" }, function(message)
		if not (message and message:match("%S") and ns.Chars.Command(message)) then
			ns.Open("characters")
		end
	end },
	{ "ForeverSearch", "JOURNALFIND", { "/find", "/foreversearch" }, function(message)
		local text = (message or ""):match("^%s*(.-)%s*$")
		if text == "time" then
			SlashCmdList.FOREVERJOURNAL("time")
		elseif text == "" and ns.Shown() and ns.db.window.tab == "search" then
			ns.Close()
		else
			ns.OpenSearch(text)
		end
	end },
	{ nil, "JOURNALLOOT", { "/loot" }, function() ns.Open("dungeons") end },
}

-- The commands whose old addon is not loaded; the keys registered.
function W.Commands()
	local done = {}
	for _, c in ipairs(COMMANDS) do
		local from, key, words, fn = c[1], c[2], c[3], c[4]
		if not (from and Loaded(from)) then
			for i, word in ipairs(words) do
				_G["SLASH_" .. key .. i] = word
			end
			SlashCmdList[key] = fn
			done[#done + 1] = key
		end
	end
	return done
end

local function Button(parent, tip, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(80, 22)
	b:SetText("Journal")
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(tip, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return b
end

-- The auction house is open: its button, made once.
function W.AuctionHouseShown()
	local house = AuctionHouseFrame
	if not house or W.houseButton then
		return
	end
	W.houseButton = Button(house, "Gold in the Journal: the plan and its shopping list, and what to sell.", function()
		ns.Open("gold")
		if ns.goldPane then
			ns.goldPane.ShowPlan()
		end
	end)
	W.houseButton:SetPoint("TOPRIGHT", house, "TOPRIGHT", -70, -1)
end

-- A profession window opened (TRADE_SKILL_SHOW): its button, made once the
-- window is there (the game may load it on this same event).
function W.ProfessionShown()
	if W.professionButton then
		return
	end
	C_Timer.After(0, function()
		local frame = ProfessionsFrame or TradeSkillFrame
		if not frame or W.professionButton then
			return
		end
		W.professionButton = Button(frame, "This profession's recipes in the Journal's Craft list, with their profit.", function()
			local T = C_TradeSkillUI
			local base = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
			ns.Open("gold")
			if ns.goldPane then
				ns.goldPane.ShowProfession(base and base.professionName)
			end
		end)
		W.professionButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -70, -1)
	end)
end
