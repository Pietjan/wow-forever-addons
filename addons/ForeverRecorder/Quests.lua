-- Quests: who offers a quest (QUEST_DETAIL) and who takes it in
-- (QUEST_COMPLETE), creature or object ("npc" is whatever you talk to),
-- and what it rewards: the items given, the items to choose from, money.
-- A quest started from an item has no one offering it: only its rewards.

local _, ns = ...

-- Rewards as lists, in the order the game gives them: {item, n} each.
-- (Until 0.3 these were maps of item = n, which kept no order; entries
-- saved then have rewards and choices instead of given and choose.)
-- An item the client has not loaded yet gives no link; its ID is then
-- taken from GetQuestItemInfo's sixth value (the item ID, as the game's
-- own Mainline quest panel reads it). The second value says whether every
-- slot was read: a slot with neither is left out.
local function Rewards(kind, count)
	local out = {}
	for i = 1, count or 0 do
		local ok, _, _, n, _, _, id = pcall(GetQuestItemInfo, kind, i)
		local item = ns.ItemID(ns.Read("quest reward", GetQuestItemLink, kind, i))
			or (ok and tonumber(ns.Plain(id)))
		if item then
			out[#out + 1] = { item = item, n = ok and tonumber(ns.Plain(n)) or 1 }
		end
	end
	return out, #out == (count or 0)
end

-- Whether a read list goes in place of the one saved: a whole read always
-- does, so a quest whose rewards changed is written anew; a read that
-- missed slots only when it holds more than what is saved, so a missing
-- link never takes an item out.
local function Better(list, whole, saved)
	if #list == 0 then
		return false
	end
	return whole or not saved or #list > #saved
end

function ns.ReadQuest(role)
	local id = ns.Read("quest id", GetQuestID)
	if not id or id == 0 then
		return
	end
	local q = ns.db.quests[id] or {}
	q.starts, q.ends = q.starts or {}, q.ends or {}
	ns.db.quests[id] = q
	local key = ns.Key(ns.Read("quest giver", UnitGUID, "npc"))
	if key then
		q[role][key] = true
		ns.Place(key)
	end
	local rewards, wholeRewards = Rewards("reward", ns.Read("quest rewards", GetNumQuestRewards))
	local choices, wholeChoices = Rewards("choice", ns.Read("quest choices", GetNumQuestChoices))
	if Better(rewards, wholeRewards, q.given) then
		q.given, q.rewards = rewards, nil
	end
	if Better(choices, wholeChoices, q.choose) then
		q.choose, q.choices = choices, nil
	end
	local money = ns.Read("quest money", GetRewardMoney)
	if money and money > 0 then
		q.money = money
	end
end

ns.On("QUEST_DETAIL", function()
	ns.ReadQuest("starts")
end)
ns.On("QUEST_COMPLETE", function()
	ns.ReadQuest("ends")
end)
