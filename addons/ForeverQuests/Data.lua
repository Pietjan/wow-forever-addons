-- Where the objectives of a quest can be done, from ForeverData: the spots
-- of the creatures to kill, the objects to use and whatever gives the items
-- to collect, plus the places a quest sends one to besides (a mine to
-- scout, a cannon to use).
--
-- ForeverData gives spots by area with 0-100 coordinates on that zone's
-- map. Here they become uiMapID with 0-1 coordinates, the way the game's
-- map API counts.

local _, ns = ...

local FD = ForeverData

ns.quests = {} -- questID -> { questID, byMap = { [uiMapID] = { {x, y, target}, ... } }, count, turnIns, paths }

-- The game map an area's spots are on: its own, or that of the zone it
-- lies in.
local uiMapOf = {}

local function UiMapOfArea(areaID)
	local uiMap = uiMapOf[areaID]
	if uiMap == nil then
		uiMap = false
		local at = areaID
		for _ = 1, 8 do
			local zone = at and FD.Zone(at)
			if not zone then
				break
			end
			if zone.map then
				uiMap = zone.map
				break
			end
			at = zone.parent
		end
		uiMapOf[areaID] = uiMap
	end
	return uiMap or nil
end

-- spots: rows {zone, x, y} as FD.Spawns gives them. Into quest.byMap
-- (objectives) unless another byMap is given (quest.turnIns).
local function AddSpots(quest, spots, target, byMap)
	byMap = byMap or quest.byMap
	for _, spot in ipairs(spots) do
		-- No x and y: somewhere inside an instance.
		local uiMap = spot.x and spot.y and UiMapOfArea(spot.zone)
		if uiMap then
			local list = byMap[uiMap]
			if not list then
				list = {}
				byMap[uiMap] = list
			end
			list[#list + 1] = { spot.x / 100, spot.y / 100, target }
			if byMap == quest.byMap then
				quest.count = quest.count + 1
			end
		end
	end
end

-- The ways a creature walks (FD.Paths), for the trail: into quest.paths, by
-- map, each { points = { x1, y1, x2, y2, ... }, targets }, 0-1 on that map.
-- A creature asked for twice (it gives two of the quest's items) keeps one
-- set of paths, for both targets.
local function AddPaths(quest, npcID, target)
	local known = quest.walkers[npcID]
	if known then
		for _, path in ipairs(known) do
			path.targets[#path.targets + 1] = target
		end
		return
	end
	known = {}
	quest.walkers[npcID] = known
	for _, path in ipairs(FD.Paths(npcID)) do
		local uiMap = UiMapOfArea(path.zone)
		if uiMap and #path.points > 1 then
			local points = {}
			for i, point in ipairs(path.points) do
				points[2 * i - 1], points[2 * i] = point.x / 100, point.y / 100
			end
			local entry = { points = points, targets = { target } }
			known[#known + 1] = entry
			local list = quest.paths[uiMap]
			if not list then
				list = {}
				quest.paths[uiMap] = list
			end
			list[#list + 1] = entry
		end
	end
end

-- Where a creature or an object is: the dots where it stands and, for a
-- creature that walks, its way.
local function AddThing(quest, kind, id, target)
	AddSpots(quest, FD.Spawns(kind, id), target)
	if kind == "npc" then
		AddPaths(quest, id, target)
	end
end

-- label: what the game's objective text will contain, to read progress by.
-- source: what to go and find there, for the tooltip.
local function Target(quest, label, source)
	local target = { quest = quest, label = label, source = source or label, open = true }
	quest.targets[#quest.targets + 1] = target
	return target
end

local function Name(kind, id)
	local thing
	if kind == "npc" then
		thing = FD.Npc(id)
	elseif kind == "object" then
		thing = FD.Object(id)
	end
	return thing and thing.name
end

-- The creatures and objects to go to for an item, each once: those that
-- give it (a beast that both drops and is skinned for it is one place to
-- go), and those QuestieDB names besides, which nothing counted bears out
-- (FD.Listed: Yenniku, for the Filled Soul Gem; the Warsong Scout, who hands
-- over an update for a report).
local function Givers(itemID)
	local out, seen = {}, {}
	local function add(ref)
		local key = ref.kind .. ref.id
		if (ref.kind == "npc" or ref.kind == "object") and not seen[key] then
			seen[key] = true
			out[#out + 1] = ref
		end
	end
	for _, drop in ipairs(FD.Drops(itemID)) do
		add(drop)
	end
	for _, ref in ipairs(FD.Listed(itemID)) do
		add(ref)
	end
	return out
end

-- An item of the game's quest class is tied to its quest: where it is
-- given is where to go. Anything else a quest asks for is something one
-- brings (cloth, gems, potions, crafted gear): when many things give it,
-- dots on all of them say nothing (a Star Ruby has 1,300 givers), so it
-- gets dots only when few do (a Small Spider Leg).
local QUEST_ITEM = 12 -- Enum.ItemClass.Questitem
local MANY_GIVERS = 50

local function Build(questID)
	local quest = { questID = questID, byMap = {}, count = 0, targets = {}, turnIns = {}, paths = {}, walkers = {} }
	local known = FD.Quest(questID)
	if not known then
		return quest
	end
	-- Where to hand the quest in: the spots of the creatures and objects
	-- that end it.
	for _, ref in ipairs(known.ends) do
		if ref.kind == "npc" or ref.kind == "object" then
			AddSpots(quest, FD.Spawns(ref.kind, ref.id), { quest = quest, source = Name(ref.kind, ref.id), open = true, turnIn = true }, quest.turnIns)
		end
	end
	for _, objective in ipairs(known.objectives) do
		if objective.kind == "npc" or objective.kind == "object" then
			-- A creature to kill or an object to use. The quest log may word
			-- it otherwise than it is named, and a creature may count as
			-- another: then that one's name is what the quest log shows.
			local name = Name(objective.kind, objective.id)
			local label = objective.text or (objective.credit and Name("npc", objective.credit)) or name
			AddThing(quest, objective.kind, objective.id, Target(quest, label, name))
		elseif objective.kind == "item" then
			local item = FD.Item(objective.id)
			local label = objective.text or (item and item.name)
			-- Counted before any of them is read: reading a Star Ruby's
			-- givers to draw none of them took 8 ms.
			if (item and item.class == QUEST_ITEM) or FD.DropCount(objective.id) + #FD.Listed(objective.id) <= MANY_GIVERS then
				for _, giver in ipairs(Givers(objective.id)) do
					AddThing(quest, giver.kind, giver.id, Target(quest, label, Name(giver.kind, giver.id)))
				end
			end
		end
	end
	-- Where else it sends one: a spot to reach, or a step at spots of its
	-- own or at creatures and objects.
	for _, place in ipairs(FD.Places(questID)) do
		AddSpots(quest, place.spots, Target(quest, place.text))
		for _, thing in ipairs(place.things) do
			AddThing(quest, thing.kind, thing.id, Target(quest, place.text, Name(thing.kind, thing.id)))
		end
	end
	return quest
end

function ns.Quest(questID)
	local quest = ns.quests[questID]
	if not quest then
		local ok, result = pcall(Build, questID)
		if not ok then
			ns.Print("could not read quest " .. questID .. " from ForeverData: " .. tostring(result))
			result = { questID = questID, byMap = {}, count = 0, targets = {}, turnIns = {}, paths = {}, walkers = {} }
		end
		quest = result
		ns.quests[questID] = quest
	end
	return quest
end

-- Whether we have dots to show for this quest at all; without, the game's
-- own quest area stays.
function ns.HasMarkers(questID)
	return ns.ready and ns.Quest(questID).count > 0
end

-- Read progress from the game. A target whose objective the game reports
-- finished gets no dots; a target we cannot match to an objective keeps them.
function ns.UpdateProgress(quest)
	local objectives = C_QuestLog.GetQuestObjectives(quest.questID) or {}
	for _, target in ipairs(quest.targets) do
		target.open, target.progress = true, nil
		for _, objective in ipairs(objectives) do
			if target.label and objective.text and objective.text:find(target.label, 1, true) then
				target.open = not objective.finished
				target.progress = objective.text
				break
			end
		end
	end
end

-- Map positions: an affine transform from one uiMap's 0-1 space to
-- another's, measured once through world coordinates.
local transforms = {}

local function Project(fromMap, x, y, toMap)
	local continent, world = C_Map.GetWorldPosFromMapPos(fromMap, CreateVector2D(x, y))
	if not continent or not world then
		return
	end
	local _, position = C_Map.GetMapPosFromWorldPos(continent, world, toMap)
	if position then
		return position:GetXY()
	end
end

function ns.Transform(fromMap, toMap)
	if fromMap == toMap then
		return 1, 0, 1, 0
	end
	local key = fromMap .. ">" .. toMap
	local t = transforms[key]
	if t == nil then
		t = false
		local ok, x0, y0 = pcall(Project, fromMap, 0, 0, toMap)
		local ok1, x1, y1 = pcall(Project, fromMap, 1, 1, toMap)
		if ok and ok1 and x0 and x1 and x1 ~= x0 and y1 ~= y0 then
			t = { x1 - x0, x0, y1 - y0, y0 }
		end
		transforms[key] = t
	end
	if t then
		return t[1], t[2], t[3], t[4]
	end
end

-- Dots of the active (tracked) quests that fall on a map, cached until the
-- next rebuild.
local pointsOn = {}

function ns.PointsOn(mapID)
	if not mapID then
		return {}
	end
	local list = pointsOn[mapID]
	if list then
		return list
	end
	list = {}
	local sources = {}
	for _, quest in ipairs(ns.active or {}) do
		sources[#sources + 1] = quest.byMap
	end
	for _, quest in ipairs(ns.turnInQuests or {}) do
		sources[#sources + 1] = quest.turnIns
	end
	for _, byMap in ipairs(sources) do
		for fromMap, spots in pairs(byMap) do
			local ax, bx, ay, by = ns.Transform(fromMap, mapID)
			if ax then
				for _, spot in ipairs(spots) do
					local target = spot[3]
					if target.open then
						local x, y = spot[1] * ax + bx, spot[2] * ay + by
						if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
							list[#list + 1] = { x = x, y = y, target = target, spot = spot }
						end
					end
				end
			end
		end
	end
	pointsOn[mapID] = list
	return list
end

-- Merge points of one quest that lie closer together than cellX (across)
-- and cellY (down) map units, so no two dots of a quest overlap at the
-- current zoom. Each pass joins every group with the nearest earlier group
-- within reach; groups move to their members' average, which can bring
-- them within reach of another, so passes repeat until nothing changes.
-- A merged point keeps its first member's spot (the dot's identity) and
-- lists every target in it.
local MAX_PASSES = 6

local function MergePass(groups, cellX, cellY)
	local grid, merged, changed = {}, {}, false
	for _, group in ipairs(groups) do
		local ux, uy = group.x / cellX, group.y / cellY -- in cells; reach is 1
		local gx, gy = math.floor(ux), math.floor(uy)
		local quest = group.target.quest.questID
		local best, bestDistance = nil, 1
		for dx = -1, 1 do
			for dy = -1, 1 do
				local bucket = grid[quest .. ":" .. (gx + dx) .. ":" .. (gy + dy)]
				for _, other in ipairs(bucket or {}) do
					local distance = (other.x / cellX - ux) ^ 2 + (other.y / cellY - uy) ^ 2
					if distance < bestDistance then
						best, bestDistance = other, distance
					end
				end
			end
		end
		if best then
			changed = true
			local n = best.n + group.n
			best.x = (best.x * best.n + group.x * group.n) / n
			best.y = (best.y * best.n + group.y * group.n) / n
			best.n = n
			for _, target in ipairs(group.targets) do
				if not tContains(best.targets, target) then
					best.targets[#best.targets + 1] = target
				end
			end
		else
			local key = quest .. ":" .. gx .. ":" .. gy
			grid[key] = grid[key] or {}
			table.insert(grid[key], group)
			merged[#merged + 1] = group
		end
	end
	return merged, changed
end

function ns.Cluster(points, cellX, cellY)
	local groups = {}
	for i, point in ipairs(points) do
		groups[i] = { x = point.x, y = point.y, n = 1, target = point.target, spot = point.spot, targets = { point.target } }
	end
	for _ = 1, MAX_PASSES do
		local changed
		groups, changed = MergePass(groups, cellX, cellY)
		if not changed then
			break
		end
	end
	return groups
end

-- The ways the active quests' creatures walk that touch a map, for the
-- trail: { points = { x1, y1, ... } on that map, color, minX, maxX, minY,
-- maxY }, cached until the next rebuild. A path all of whose targets are
-- done is left out, as their dots are.
local pathsOn = {}

local function AnyOpen(targets)
	for _, target in ipairs(targets) do
		if target.open then
			return true
		end
	end
	return false
end

function ns.PathsOn(mapID)
	if not mapID then
		return {}
	end
	local list = pathsOn[mapID]
	if list then
		return list
	end
	list = {}
	for _, quest in ipairs(ns.active or {}) do
		for fromMap, paths in pairs(quest.paths) do
			local ax, bx, ay, by = ns.Transform(fromMap, mapID)
			if ax then
				for _, path in ipairs(paths) do
					if AnyOpen(path.targets) then
						local points = {}
						local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
						for i = 1, #path.points - 1, 2 do
							local x, y = path.points[i] * ax + bx, path.points[i + 1] * ay + by
							points[i], points[i + 1] = x, y
							minX, maxX = math.min(minX, x), math.max(maxX, x)
							minY, maxY = math.min(minY, y), math.max(maxY, y)
						end
						if maxX >= 0 and minX <= 1 and maxY >= 0 and minY <= 1 then
							list[#list + 1] = {
								points = points, color = quest.color or { 0.95, 0.95, 0.95 },
								minX = minX, maxX = maxX, minY = minY, maxY = maxY,
							}
						end
					end
				end
			end
		end
	end
	pathsOn[mapID] = list
	return list
end

function ns.ForgetPoints()
	wipe(pointsOn)
	wipe(pathsOn)
end
