-- ForeverJournal, Dungeons: what each dungeon and raid gives, boss by boss,
-- from ForeverData.
--
--   Instances  the dungeons and raids ForeverData ships (it ships what is
--              open), by the dungeon finder's level; an instance with wings
--              (Scarlet Monastery, Dire Maul, Blackrock Spire) as its wings
--   Bosses     the game's encounters in the game's order (FD.Encounters),
--              then "Others in here": every other creature with loot that
--              stands in it (FD.Inside)
--   Drops      what a boss gives, or the others: by item, its best chance,
--              and from whom. Left out: world drops (FD.Item's widespread:
--              given in five zones or more), junk (grey), and items not in
--              the game. Only what drops (not skinning or pickpocketing).

local _, root = ...
local ns = root.Dungeons or {}
root.Dungeons = ns

local FD

function ns.Ready()
	FD = _G.ForeverData
	if not (FD and FD.RequireContract and FD.RequireContract(1) and FD.Encounters) then
		FD = nil
		return false
	end
	local _, ok = FD.Encounters(0)
	if not ok then
		FD = nil -- data made before encounters were shipped
	end
	return FD ~= nil
end

-- Every instance to list: { area, name, raid, finder, low, high, whole },
-- whole the instance's name for a wing. Sorted by the finder's level, then
-- name.
function ns.Instances()
	local out = {}
	if not FD then
		return out
	end
	local function Add(area, z, whole)
		local low, high = FD.ZoneLevels(area)
		local encounters = FD.Encounters(area)
		local inside = FD.Inside(area)
		if #encounters > 0 or #inside > 0 then
			out[#out + 1] = { area = area, name = z.name, raid = z.instance == "raid", finder = FD.FinderLevel(area),
				low = low, high = high, whole = whole }
		end
	end
	for _, area in ipairs(FD.IDs("zone")) do
		local z = FD.Zone(area)
		if z and not z.parent and (z.instance == "dungeon" or z.instance == "raid") then
			local wings = FD.Wings(area)
			if #wings > 0 then
				for _, wing in ipairs(wings) do
					local w = FD.Zone(wing)
					Add(wing, { name = w.name, instance = z.instance }, z.name)
				end
			else
				Add(area, z)
			end
		end
	end
	table.sort(out, function(a, b)
		local x, y = a.finder or a.low or 99, b.finder or b.low or 99
		if x ~= y then
			return x < y
		end
		return a.name < b.name
	end)
	return out
end

-- Whether an instance suits level: what one fights there is within a few
-- levels of it.
function ns.Near(instance, level)
	local low = instance.low or (instance.finder and instance.finder + 2)
	local high = instance.high or (instance.finder and instance.finder + 4)
	if not low then
		return false
	end
	return level >= low - 4 and level <= high + 3
end

-- The bosses of an instance: { name, npcs }, then { name = "Others in
-- here", npcs, others = true } when other creatures with loot stand there.
function ns.Bosses(area)
	local out, bosses = {}, {}
	if not FD then
		return out
	end
	for _, e in ipairs(FD.Encounters(area)) do
		out[#out + 1] = { name = e.name, npcs = e.npcs }
		for _, id in ipairs(e.npcs) do
			bosses[id] = true
		end
	end
	local others = {}
	for _, id in ipairs(FD.Inside(area)) do
		if not bosses[id] then
			others[#others + 1] = id
		end
	end
	if #others > 0 then
		out[#out + 1] = { name = "Others in here", npcs = others, others = true }
	end
	return out
end

-- Index is where an instance and a creature are listed: zone[area] = the
-- area to show (an instance with wings: its first), npc[id] = { area,
-- boss } (a boss's name, or "Others in here"). Made once.
local index
function ns.Index()
	if index or not FD then
		return index or { zone = {}, npc = {} }
	end
	index = { zone = {}, npc = {} }
	for _, inst in ipairs(ns.Instances()) do
		index.zone[inst.area] = inst.area
		local z = FD.Zone(inst.area)
		if z and z.parent and not index.zone[z.parent] then
			index.zone[z.parent] = inst.area
		end
		for _, b in ipairs(ns.Bosses(inst.area)) do
			for _, id in ipairs(b.npcs) do
				local at = index.npc[id]
				if not at or (at.others and not b.others) then
					index.npc[id] = { area = inst.area, boss = b.name, others = b.others }
				end
			end
		end
	end
	return index
end

local function NpcName(id)
	local n = FD.Npc(id)
	return n and n.name or ("creature " .. id)
end

-- What a boss (or the others) drops: { id, name, quality, chance, from,
-- fromName, count }, count how many of the creatures give it. A Work.lua
-- job: it pauses between creatures.
function ns.Drops(boss)
	local byItem, list = {}, {}
	if not FD then
		return list
	end
	for _, npc in ipairs(boss.npcs) do
		for i, row in ipairs(FD.Loot("npc", npc)) do
			if i % 50 == 0 then
				root.Work.Pause()
			end
			if row.method == "drop" then
				local item = FD.Item(row.item)
				if item and item.available and not item.widespread and (item.quality or 1) > 0 then
					local entry = byItem[row.item]
					if not entry then
						entry = { id = row.item, name = item.name, quality = item.quality, chance = row.chance, from = npc, count = 0 }
						byItem[row.item] = entry
						list[#list + 1] = entry
					elseif (row.chance or 0) > (entry.chance or 0) then
						entry.chance, entry.from = row.chance, npc
					end
					entry.count = entry.count + 1
				end
			end
		end
		root.Work.Pause()
	end
	for _, entry in ipairs(list) do
		entry.fromName = NpcName(entry.from)
	end
	table.sort(list, function(a, b)
		if (a.chance or 0) ~= (b.chance or 0) then
			return (a.chance or 0) > (b.chance or 0)
		end
		return a.name < b.name
	end)
	return list
end

-- The instance you are in, among list: by the map you are on (a wing has
-- its own), else by the instance's name.
function ns.Here(list)
	if not (IsInInstance and IsInInstance()) then
		return nil
	end
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	if map and FD then
		for _, instance in ipairs(list) do
			local z = FD.Zone(instance.area)
			if z and z.map == map then
				return instance
			end
		end
	end
	local name = GetInstanceInfo and GetInstanceInfo()
	for _, instance in ipairs(list) do
		if instance.name == name or instance.whole == name then
			return instance
		end
	end
	return nil
end
