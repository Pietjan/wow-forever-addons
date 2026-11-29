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

-- Work that can take long (reading a quest with hundreds of givers, merging
-- thousands of dots) is not done in one go: it is queued and done by
-- ns.Work, a little each frame. A job is a coroutine that calls pause every
-- so often; pause lets go of the frame when its time is up.
local jobs = {} -- { co, failed }: failed is called if the job breaks
local sliceEnds = 0
local clock = debugprofilestop and function() return debugprofilestop() / 1000 end or os.clock

local function pause()
	if clock() >= sliceEnds then
		coroutine.yield()
	end
end

local function Queue(fn, failed)
	jobs[#jobs + 1] = { co = coroutine.create(fn), failed = failed }
end

function ns.HasWork()
	return jobs[1] ~= nil
end

-- Does queued work for at most `seconds`, from the oldest. Says whether any
-- job was finished, so that the maps know to draw again, and whether a quest
-- was read among them (ns.BuildLater), so that the list of quests shown is
-- made again.
local readQuest = false

function ns.Work(seconds)
	sliceEnds = clock() + seconds
	local finished = false
	while jobs[1] and clock() < sliceEnds do
		local job = jobs[1]
		local ok, problem = coroutine.resume(job.co)
		if not ok then
			ns.Print("could not finish some work: " .. tostring(problem))
			if job.failed then
				job.failed()
			end
		end
		if coroutine.status(job.co) == "dead" then
			table.remove(jobs, 1)
			finished = true
		end
	end
	local read = readQuest
	readQuest = false
	return finished, read
end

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
-- set of paths, for both targets. With byMap and walkers given, into those
-- instead: quest.turnInPaths, of who the quest is handed in to.
local function AddPaths(quest, npcID, target, byMap, walkers)
	byMap, walkers = byMap or quest.paths, walkers or quest.walkers
	local known = walkers[npcID]
	if known then
		for _, path in ipairs(known) do
			path.targets[#path.targets + 1] = target
		end
		return
	end
	known = {}
	walkers[npcID] = known
	for _, path in ipairs(FD.Paths(npcID)) do
		local uiMap = UiMapOfArea(path.zone)
		if uiMap and #path.points > 1 then
			local points = {}
			for i, point in ipairs(path.points) do
				points[2 * i - 1], points[2 * i] = point.x / 100, point.y / 100
			end
			local entry = { points = points, targets = { target } }
			known[#known + 1] = entry
			local list = byMap[uiMap]
			if not list then
				list = {}
				byMap[uiMap] = list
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

-- Whether a starter, ender or source is the player's to go to: one that
-- ForeverData has for one side only (ref.side) is not the other side's.
-- Theldurin the Lost is handed in elsewhere for the Horde than for the
-- Alliance. Before the game says which side the player is on, any is.
local mySide

local function Mine(ref)
	if not ref.side then
		return true
	end
	if not mySide then
		local side = UnitFactionGroup and UnitFactionGroup("player")
		mySide = type(side) == "string" and string.lower(side) or nil
	end
	return mySide == nil or ref.side == mySide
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

-- Who hands an item over: it is what another quest gives, so where that
-- quest is handed in is where the item is got. Signed Field Duty Papers
-- are the reward of a quest of Captain Blackanvil's; each Warsong update
-- of one of the creature's that gives it. Not the quest itself, and not a
-- quest of the other side: the Alliance has its papers signed by another.
local function HandOvers(itemID, questID, side)
	local out = {}
	for _, row in ipairs(FD.QuestsOf("item", itemID)) do
		local other = row.role == "reward" and row.quest ~= questID and FD.Quest(row.quest)
		if other and not (side and other.side and other.side ~= side) then
			for _, ref in ipairs(other.ends or {}) do
				if (ref.kind == "npc" or ref.kind == "object") and Mine(ref) then
					out[#out + 1] = ref
				end
			end
		end
	end
	return out
end

-- The creatures and objects to go to for an item, each once: those that
-- give it (a beast that both drops and is skinned for it is one place to
-- go), those QuestieDB names besides, which nothing counted bears out
-- (FD.Listed: Yenniku, for the Filled Soul Gem; the Warsong Scout, who hands
-- over an update for a report), and those that hand it over.
local function Givers(itemID, handOvers, look)
	local out, seen = {}, {}
	local function add(ref)
		local key = ref.kind .. ref.id
		if (ref.kind == "npc" or ref.kind == "object") and not seen[key] then
			seen[key] = true
			out[#out + 1] = ref
		end
	end
	for _, drop in ipairs(FD.Drops(itemID, look)) do
		add(drop)
	end
	for _, ref in ipairs(FD.Listed(itemID)) do
		if Mine(ref) then
			add(ref)
		end
	end
	for _, ref in ipairs(handOvers) do
		add(ref)
	end
	return out
end

-- Who sells an item: where to go for one nothing gives (Enriched Manna
-- Biscuits, at three vendors). Many vendors say as little as many givers
-- do (Coarse Thread, at over a hundred).
local function Sellers(itemID, many)
	local out = {}
	for _, offer in ipairs(FD.Vendors(itemID)) do
		if offer.npc then
			out[#out + 1] = { kind = "npc", id = offer.npc }
		end
	end
	if #out > many then
		return {}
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

-- look, if given, is called between the things a quest sends one to: a job
-- reading it for ns.BuildLater pauses there.
local function Build(questID, look)
	local quest = { questID = questID, byMap = {}, count = 0, targets = {}, turnIns = {}, paths = {}, walkers = {}, turnInPaths = {}, turnInWalkers = {},
		merged = { o = {}, t = {} }, openKey = "" }
	local known = FD.Quest(questID)
	if not known then
		return quest
	end
	-- Where to hand the quest in: the spots of the creatures and objects
	-- that end it, and the way of one that walks.
	for _, ref in ipairs(known.ends) do
		if (ref.kind == "npc" or ref.kind == "object") and Mine(ref) then
			local target = { quest = quest, source = Name(ref.kind, ref.id), open = true, turnIn = true }
			AddSpots(quest, FD.Spawns(ref.kind, ref.id), target, quest.turnIns)
			if ref.kind == "npc" then
				AddPaths(quest, ref.id, target, quest.turnInPaths, quest.turnInWalkers)
			end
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
			if look then
				look()
			end
		elseif objective.kind == "item" then
			local item = FD.Item(objective.id)
			local label = objective.text or (item and item.name)
			local questItem = item and item.class == QUEST_ITEM
			local handOvers = HandOvers(objective.id, questID, known.side)
			-- Counted before any of them is read: reading a Star Ruby's
			-- givers to draw none of them took 8 ms.
			if questItem or FD.DropCount(objective.id) + #FD.Listed(objective.id) + #handOvers <= MANY_GIVERS then
				local givers = Givers(objective.id, handOvers, look)
				if #givers == 0 then
					givers = Sellers(objective.id, questItem and math.huge or MANY_GIVERS)
				end
				for _, giver in ipairs(givers) do
					AddThing(quest, giver.kind, giver.id, Target(quest, label, Name(giver.kind, giver.id)))
					if look then
						look()
					end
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
			if look then
				look()
			end
		end
	end
	return quest
end

local function Unknown(questID)
	return { questID = questID, byMap = {}, count = 0, targets = {}, turnIns = {}, paths = {}, walkers = {}, turnInPaths = {}, turnInWalkers = {},
		merged = { o = {}, t = {} }, openKey = "" }
end

function ns.Quest(questID)
	local quest = ns.quests[questID]
	if not quest then
		local ok, result = pcall(Build, questID)
		if not ok then
			ns.Print("could not read quest " .. questID .. " from ForeverData: " .. tostring(result))
			result = Unknown(questID)
		end
		quest = result
		ns.quests[questID] = quest
	end
	return quest
end

-- A quest that has been read, or nil; and reading one a little each frame
-- instead of at once (ns.Quest): the worst takes some 25 ms. ns.Work says
-- when one is done.
function ns.Built(questID)
	return ns.quests[questID]
end

local reading = {}

function ns.BuildLater(questID)
	if ns.quests[questID] or reading[questID] then
		return
	end
	reading[questID] = true
	Queue(function()
		-- Read at once in the meantime (ns.Quest): nothing left to do.
		if not ns.quests[questID] then
			ns.quests[questID] = Build(questID, pause)
		end
		reading[questID] = nil
		readQuest = true
	end, function()
		ns.quests[questID] = ns.quests[questID] or Unknown(questID)
		reading[questID] = nil
		readQuest = true
	end)
end

-- Whether we have dots to show for this quest at all; without, the game's
-- own quest area stays.
-- Asked of a quest not read yet, it is read a little each frame and taken
-- to have dots until then, as most do: the game's area for it does not
-- flash up while it is read.
function ns.HasMarkers(questID)
	if not ns.ready then
		return ns.ready
	end
	local quest = ns.quests[questID]
	if not quest then
		ns.BuildLater(questID)
		return true
	end
	return quest.count > 0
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
	-- Which targets are open, as one string: the dots worked out for a
	-- quest stand until this changes (ns.Dots), not until its progress does.
	local open = {}
	for i, target in ipairs(quest.targets) do
		open[i] = target.open and "1" or "0"
	end
	quest.openKey = table.concat(open)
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
local PAUSE_EVERY = 64 -- points between two looks at the clock (see pause)
local floor = math.floor

-- One pass. A group is looked up by the cell it lies in, a number made of
-- its two cell coordinates, in its own quest's cells: no strings are built.
-- Which targets a group has is kept as a set beside the list, since a quest
-- item can have hundreds of givers.
local function MergePass(groups, cellX, cellY, pause)
	local grid, merged, changed = {}, {}, false
	for i = 1, #groups do
		local group = groups[i]
		local ux, uy = group.x / cellX, group.y / cellY -- in cells; reach is 1
		local gx, gy = floor(ux), floor(uy)
		local quest = group.target.quest
		local cells = grid[quest]
		if not cells then
			cells = {}
			grid[quest] = cells
		end
		local best, bestDistance = nil, 1
		for dx = -1, 1 do
			local row = (gx + dx) * 65536 + gy
			for dy = -1, 1 do
				local bucket = cells[row + dy]
				if bucket then
					for j = 1, #bucket do
						local other = bucket[j]
						local ox, oy = other.x / cellX - ux, other.y / cellY - uy
						local distance = ox * ox + oy * oy
						if distance < bestDistance then
							best, bestDistance = other, distance
						end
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
			local has, targets = best.has, best.targets
			for _, target in ipairs(group.targets) do
				if not has[target] then
					has[target] = true
					targets[#targets + 1] = target
				end
			end
		else
			local key = gx * 65536 + gy
			local bucket = cells[key]
			if not bucket then
				bucket = {}
				cells[key] = bucket
			end
			bucket[#bucket + 1] = group
			merged[#merged + 1] = group
		end
		if pause and i % PAUSE_EVERY == 0 then
			pause()
		end
	end
	return merged, changed
end

-- pause, if given, is called every few hundred points, so that a caller
-- with a frame to keep can stop there and go on in the next (ns.Dots).
function ns.Cluster(points, cellX, cellY, pause)
	local groups = {}
	for i, point in ipairs(points) do
		groups[i] = { x = point.x, y = point.y, n = 1, target = point.target, spot = point.spot, targets = { point.target }, has = { [point.target] = true } }
		if pause and i % PAUSE_EVERY == 0 then
			pause()
		end
	end
	for _ = 1, MAX_PASSES do
		local changed
		groups, changed = MergePass(groups, cellX, cellY, pause)
		if not changed then
			break
		end
	end
	return groups
end

-- The dots to draw on a map: those of the shown quests, merged for a zoom.
--
-- Working them out can take long: a quest item with hundreds of givers has
-- thousands of spawn points (the worst has 5,600 on one map, some 15 ms
-- here). So it is done once for a quest, a map, a zoom and the targets
-- then open, and kept: a quest's progress going from 3 to 4 changes nothing.
-- What is not small is not done at once either. It is queued and done by
-- ns.Work a little each frame; until it is ready a quest shows the dots it
-- had (of another zoom), or none yet.
local SMALL = 300 -- spawn points of a quest that are merged at once

-- A quest's open points that fall on a map, as ns.PointsOn lists them.
local function QuestPoints(byMap, mapID, look)
	local list, seen = {}, 0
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
				seen = seen + 1
				if look and seen % PAUSE_EVERY == 0 then
					look()
				end
			end
		end
	end
	return list
end

local function Size(byMap)
	local n = 0
	for _, spots in pairs(byMap) do
		n = n + #spots
	end
	return n
end

-- The merged dots on a map for cells of cellX by cellY (map units), and
-- whether some are still being worked out.
--
-- view names who asks ("map", "minimap"): each keeps its own, since each
-- merges for its own cells. With one kept for both, a quest with many
-- points was worked out for one, then the other, and so on without end,
-- its dots jumping between the two (seen with Rocket Car Parts).
function ns.Dots(mapID, cellX, cellY, view)
	local out, waiting = {}, false
	if not mapID then
		return out, waiting
	end
	view = view or "map"
	local function add(quest, kind, byMap, open)
		local byView = quest.merged[kind][view]
		if not byView then
			byView = {}
			quest.merged[kind][view] = byView
		end
		local entry = byView[mapID]
		if not entry then
			entry = {}
			byView[mapID] = entry
		end
		local key = open .. "@" .. cellX .. "x" .. cellY
		if entry.key ~= key and entry.wanted ~= key then
			if Size(byMap) <= SMALL then
				entry.key, entry.wanted = key, nil
				entry.dots = ns.Cluster(QuestPoints(byMap, mapID), cellX, cellY)
			else
				entry.wanted = key
				Queue(function()
					-- Asked for otherwise since (another zoom): not this one.
					if entry.wanted ~= key then
						return
					end
					local dots = ns.Cluster(QuestPoints(byMap, mapID, pause), cellX, cellY, pause)
					if entry.wanted == key then
						entry.key, entry.dots, entry.wanted = key, dots, nil
					end
				end)
			end
		end
		waiting = waiting or entry.wanted ~= nil
		for _, dot in ipairs(entry.dots or {}) do
			out[#out + 1] = dot
		end
	end
	for _, quest in ipairs(ns.active or {}) do
		add(quest, "o", quest.byMap, quest.openKey)
	end
	for _, quest in ipairs(ns.turnInQuests or {}) do
		add(quest, "t", quest.turnIns, "")
	end
	return out, waiting
end

-- The ways the active quests' creatures walk that touch a map, for the
-- trail: { points = { x1, y1, ... } on that map, color, minX, maxX, minY,
-- maxY }, cached until the next rebuild. A path all of whose targets are
-- done is left out, as their dots are. Of a complete quest (ns.complete),
-- the way of who it is handed in to.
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
	local sources = {}
	for _, quest in ipairs(ns.active or {}) do
		sources[#sources + 1] = { quest, quest.paths }
	end
	for _, quest in ipairs(ns.complete or {}) do
		sources[#sources + 1] = { quest, quest.turnInPaths }
	end
	for _, source in ipairs(sources) do
		local quest = source[1]
		for fromMap, paths in pairs(source[2]) do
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
