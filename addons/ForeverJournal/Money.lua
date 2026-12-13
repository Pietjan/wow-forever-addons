-- ForeverJournal, money as text. Two forms, where the addons it replaces
-- had seven functions in three styles:
--
-- - Coins: as the game writes money, with its gold, silver and copper coin
--   icons (GetCoinTextureString); outside the game "12g 34s 56c". For
--   tooltips and pages, where there is room.
-- - Short: the two biggest units, the smaller with two digits so a column
--   lines up: "12g 05s", "5s 03c", "7c", "0". For table columns.
--
-- Amounts are rounded to whole copper; below zero gets a minus sign.

local _, ns = ...

local Money = {}
ns.Money = Money

local function Split(copper)
	local whole = math.floor(math.abs(copper) + 0.5)
	return copper < 0 and whole > 0 and "-" or "", whole
end

local function Letters(copper)
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	if g > 0 then
		return ("%dg %02ds %02dc"):format(g, s, c)
	elseif s > 0 then
		return ("%ds %02dc"):format(s, c)
	end
	return ("%dc"):format(c)
end

function Money.Coins(copper)
	local sign, whole = Split(copper)
	local coins = GetCoinTextureString or (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString)
	if coins then
		local ok, text = pcall(coins, whole)
		if ok and type(text) == "string" and text ~= "" then
			return sign .. text
		end
	end
	return sign .. Letters(whole)
end

function Money.Short(copper)
	local sign, whole = Split(copper)
	if whole == 0 then
		return "0"
	end
	local g, s, c = math.floor(whole / 10000), math.floor(whole / 100) % 100, whole % 100
	if g > 0 then
		return sign .. ("%dg %02ds"):format(g, s)
	elseif s > 0 then
		return sign .. ("%ds %02dc"):format(s, c)
	end
	return sign .. ("%dc"):format(c)
end
