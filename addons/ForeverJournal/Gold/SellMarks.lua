-- ForeverJournal, Gold: what to sell, outside the Journal. Moved from
-- SellAdvice/SellAdvice.lua (2026-12-13), on Gold/Sell.lua's Options (the
-- same verdicts as the Sell list):
--
-- - The tooltip: one line saying what brings the most for an item:
--   disenchanting, smelting, an essence in its other form, the vendor or
--   the auction house, for the stack the tooltip is about. Hold Alt for
--   every option, why one has no value, and the disenchant materials with
--   their prices. Only when there was a choice: one option and no other
--   weighed says nothing.
-- - Quest choices: the one worth the most gets a gold coin on its icon.
-- - Cheapest to drop: when the bags are full, the bag item worth least for
--   its whole stack gets a red cross in Baganator. Grey items first; with
--   no grey left, any item but quest items, bags, tools, fishing poles and
--   soulbound weapons or armour (Sell.NeverJunk). Items worth nothing
--   anywhere are left alone: they are usually special (keys, shards, the
--   hearthstone).
--
-- Changed from SellAdvice: money is the Journal's (Money.Coins), the Alt
-- heading says Journal, the Baganator widget keeps SellAdvice's id
-- ("selladvice_drop") so where you placed the cross stays, and the events
-- come from Core.lua. While SellAdvice is loaded this file does nothing:
-- its line, coin and cross are the ones shown.
--
-- Tooltip contents can be secret in combat; a secret value is skipped.

local _, root = ...
local S = root.Sell
local Marks = {}
root.SellMarks = Marks

local function Loaded(name)
	local api = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
	return api and api(name) and true or false
end

-- True when SellAdvice is loaded: it shows all of this itself.
function Marks.StandAside()
	return Loaded("SellAdvice")
end

local IsSecret = issecretvalue or function() return false end
local function Plain(v)
	if v == nil or IsSecret(v) then
		return nil
	end
	return v
end

local function Money(copper)
	return root.Money.Coins(copper)
end

local function ItemName(itemID)
	return C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
end

-- The tooltip ----------------------------------------------------------------------

local GREY = 0.6

-- Alt held: every option with its value or why it has none, and the
-- disenchant materials with their amounts and prices.
local function AddDetails(tooltip, options, missing, parts, level, count)
	tooltip:AddLine("Sell" .. (level and (" (item level " .. level .. ")") or "") .. (count > 1 and (" x" .. count) or ""), 1, 0.82, 0)
	for i, option in ipairs(options) do
		local color = i == 1 and "|cff40c040" or "|cffffffff"
		tooltip:AddDoubleLine(color .. S.OptionLabel(option) .. "|r", Money(option.value * count), 1, 1, 1, 1, 1, 1)
		for _, need in ipairs(option.needs or {}) do
			local itemID, amount, price = unpack(need)
			tooltip:AddDoubleLine(("  less %g x %s"):format(amount, ItemName(itemID)),
				Money(amount * price) .. " (" .. Money(price) .. " each)", GREY, GREY, GREY, GREY, GREY, GREY)
		end
	end
	for _, key in ipairs(S.KEYS) do
		if missing[key] then
			tooltip:AddDoubleLine(S.LABEL[key], missing[key], GREY, GREY, GREY, GREY, GREY, GREY)
		end
	end
	if parts then
		for _, part in ipairs(parts) do
			local itemID, amount, price = unpack(part)
			tooltip:AddDoubleLine(("  %.2f x %s"):format(amount, ItemName(itemID)),
				price > 0 and Money(amount * price) .. " (" .. Money(price) .. " each)" or "no price",
				GREY, GREY, GREY, GREY, GREY, GREY)
		end
	end
end

function Marks.AddAdvice(tooltip, data)
	if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
		return
	end
	local ok, _, link = pcall(tooltip.GetItem, tooltip)
	link = ok and Plain(link)
	if type(link) ~= "string" then
		return
	end
	-- On a recipe the tooltip's hyperlink is the crafted item's, while its
	-- ID is the recipe's (Auctionator works around the same thing): price
	-- the recipe.
	local id = data and Plain(data.id)
	if type(id) == "number" and C_Item.GetItemInfoInstant(link) ~= id then
		local _, recipeLink = C_Item.GetItemInfo(id)
		if not recipeLink then
			return -- not cached yet; the tooltip refreshes once it is
		end
		link = Plain(recipeLink)
	end
	local options, missing, parts, level, count, ruledOut = S.Options(link, data)
	if not options then
		return -- not cached yet; the tooltip refreshes once it is
	end
	if IsAltKeyDown() then
		AddDetails(tooltip, options, missing, parts, level, count)
		return
	end
	-- One option and no other was weighed: nothing to choose between. An
	-- auction that was ruled out for its deposit was a choice, so say what won.
	if #options < 1 or (#options < 2 and not ruledOut) then
		return
	end
	local best = options[1]
	local label = S.OptionLabel(best)
	if not S.CanDo(best) then
		label = label .. (best.key == "smelt" and " (on a miner)" or " (on an enchanter)")
	end
	tooltip:AddDoubleLine("|cff40c040" .. label .. "|r", Money(best.value * count), 1, 1, 1, 1, 1, 1)
end

-- Quest choices -------------------------------------------------------------

-- A gold coin on the quest choice worth the most: the best of vendor,
-- auction and disenchant for each. Textures are kept in our own table; no
-- field is written on Blizzard's reward buttons.
local coins = {}
local retrying = false

function Marks.UpdateQuestChoices()
	local info = QuestInfoFrame
	local rewardsFrame = info and info.rewardsFrame
	local buttons = rewardsFrame and rewardsFrame.RewardButtons
	if type(buttons) ~= "table" then
		return
	end
	local best, bestValue, choices, pending = nil, 0, 0, false
	for _, button in ipairs(buttons) do
		if button:IsShown() and button.objectType == "item" and button.type == "choice" then
			choices = choices + 1
			local link
			if info.questLog then
				link = GetQuestLogItemLink("choice", button:GetID())
			else
				link = GetQuestItemLink("choice", button:GetID())
			end
			local options = link and S.Options(link)
			if link and not options then
				pending = true
			end
			local value = options and options[1] and options[1].value or 0
			if value > bestValue then
				best, bestValue = button, value
			end
		end
	end
	if choices < 2 then
		best = nil -- nothing to choose between
	end
	for _, button in ipairs(buttons) do
		local coin = coins[button]
		if button == best and not coin then
			coin = button:CreateTexture(nil, "OVERLAY", nil, 7)
			coin:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
			coin:SetSize(16, 16)
			coin:SetPoint("TOPLEFT", button.Icon or button.icon or button, "TOPLEFT", -3, 3)
			coins[button] = coin
		end
		if coin then
			coin:SetShown(button == best)
		end
	end
	if pending and not retrying then
		retrying = true
		C_Timer.After(0.5, function()
			retrying = false
			pcall(Marks.UpdateQuestChoices)
		end)
	end
end

-- Cheapest to drop ------------------------------------------------------------

local FIRST_BAG, LAST_BAG = 0, NUM_BAG_SLOTS or 4
local cheapest -- { bag, slot } or nil
local rescanning = false

-- True when no general bag has a free slot (a herb or soul bag's free slots
-- do not take loot of other kinds).
local function BagsFull()
	for bag = FIRST_BAG, LAST_BAG do
		local free, family = C_Container.GetContainerNumFreeSlots(bag)
		if Plain(free) and free > 0 and Plain(family) == 0 then
			return false
		end
	end
	return true
end

-- The cheapest item to drop, and whether some item was not cached yet.
function Marks.FindCheapest()
	if not BagsFull() then
		return nil, false
	end
	local best = { [true] = nil, [false] = nil } -- grey -> { bag, slot, value }
	local pending = false
	for bag = FIRST_BAG, LAST_BAG do
		for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local link = info and Plain(info.hyperlink)
			if link then
				local _, _, quality, _, _, _, _, _, _, _, _, classID, subclassID, bindType = C_Item.GetItemInfo(link)
				local itemID = C_Item.GetItemInfoInstant(link)
				local bound = Plain(info.isBound) == true
				if not quality then
					pending = true
				elseif not S.NeverJunk(itemID, classID, subclassID, bindType, bound) then
					local options = S.Options(link, nil, { count = Plain(info.stackCount) or 1, bound = bound })
					if not options then
						pending = true
					elseif options[1] then
						local value = options[1].value * (Plain(info.stackCount) or 1)
						local grey = quality == 0
						if not best[grey] or value < best[grey][3] then
							best[grey] = { bag, slot, value }
						end
					end
				end
			end
		end
	end
	return best[true] or best[false], pending
end

-- Rescan looks for the cheapest again (bags changed, an item came).
function Marks.Rescan()
	if Marks.StandAside() then
		return
	end
	local ok, found, pending = pcall(Marks.FindCheapest)
	if not ok then
		found, pending = nil, false
	end
	local changed = (found and found[1]) ~= (cheapest and cheapest[1]) or (found and found[2]) ~= (cheapest and cheapest[2])
	cheapest = found
	if changed and Baganator and Baganator.API and Baganator.API.RequestItemButtonsRefresh then
		Baganator.API.RequestItemButtonsRefresh({ Baganator.Constants.RefreshReason.ItemWidgets })
	end
	if pending and not rescanning then
		rescanning = true
		C_Timer.After(0.5, function()
			rescanning = false
			Marks.Rescan()
		end)
	end
end

function Marks.Cheapest()
	return cheapest
end

local function RegisterBaganator()
	if not (Baganator and Baganator.API and Baganator.API.RegisterCornerWidget) then
		return
	end
	Baganator.API.RegisterCornerWidget("Cheapest to drop (Journal)", "selladvice_drop", function(cross, details)
		local location = details.itemLocation
		return cheapest ~= nil and location ~= nil
			and location.bagID == cheapest[1] and location.slotIndex == cheapest[2]
	end, function(itemButton)
		local cross = itemButton:CreateTexture(nil, "OVERLAY")
		cross:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
		cross:SetSize(16, 16)
		return cross
	end, { corner = "top_left", priority = 1 })
end

-- Wiring (Core.lua) --------------------------------------------------------------

-- At login: the tooltip line, the quest coin and the Baganator cross, unless
-- SellAdvice is there to show its own.
function Marks.Login()
	if Marks.StandAside() then
		return
	end
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			pcall(Marks.AddAdvice, tooltip, data)
		end)
	end
	if QuestInfo_Display then
		hooksecurefunc("QuestInfo_Display", function()
			pcall(Marks.UpdateQuestChoices)
		end)
	end
	pcall(RegisterBaganator)
	Marks.Rescan()
end
