-- Walks the quest chain of every dungeon and raid step by step, as a
-- player would (FD.Chain on the real data), for several characters:
--   place    a step with no place to go says why (a note)
--   appears  who only appears after a kill comes after it, and it is said
--   needs    every item a quest needs first is a step of its own
--   inside   a dungeon's own quest is not worked at outside it when it can
--            be done in there
--   loop     no quest waits for itself
--   order    a quest that only leads to another comes before it, and what
--            RestedXP's guide takes before going in is taken before
--   again    nothing is left in the dungeon that could have been done while
--            in there, and nobody is left standing with something to give
--            or take who is gone back to later
--   goods    leather, bars and the like are bought or made: no place, but it
--            is said, and before going in when they are needed in there
--   inside2  what the data has outside that is in the dungeon is in there
--   city     nobody is sent to the other side's capital
--   trips    the dungeon and what lies at its entrance are visited no more
--            often than the quests' own waits force
-- It says nothing about whether the data is true in the game.
-- Run from the repo root: lua5.1 scripts/foreverdata-chain-walk-test.lua [-v] [ForeverData dir]
local verbose, dir = false, "addons/ForeverData/"
for _, a in ipairs(arg) do
	if a == "-v" then verbose = true else dir = a end
end
local function read(path)
	local f = assert(io.open(path))
	local t = f:read("*a")
	f:close()
	return t
end
local own = {}
for line in read(dir .. "ForeverData.toc"):gmatch("[^\r\n]+") do
	local file = line:gsub("\\", "/")
	if file:match("^[%w_/]+%.lua$") then
		assert(loadfile(dir .. file))("ForeverData", own)
	elseif file:match("^[%w_/]+%.xml$") then
		local folder = file:match("^(.*/)") or ""
		for script in read(dir .. file):gmatch('<Script file="([^"]+)"') do
			assert(loadfile(dir .. folder .. script))("ForeverData", own)
		end
	end
end
local FD = ForeverData

-- Who appears only once another is dead: {npc, after}. Kept here apart
-- from Chain.lua's own list, so that one dropped there is missed here.
local LATER = { [12238] = 12201, [13716] = 12225 }
-- And quests whose item is there once another quest's work is done.
local CALLED = { [6922] = 6921 }
local CLOSED = { alliance = { [1637] = true, [1638] = true, [1497] = true },
	horde = { [1519] = true, [1537] = true, [1657] = true } }
-- Plans that go in once more than the least that could be: the least is of
-- one line of quests, and these have two (the Seal of Ascension's or
-- Krastinov's, and the dungeon set's) that do not come out even.
local TRIPS = { [1583] = 1, [2057] = 1 }
-- Done inside, whatever the data says: {quest, instance}.
local INSIDE = { [92753] = 1581 }
-- A few that are goods and a few that are not, by name.
local GOODS = { ["Rugged Leather"] = true, ["Bolt of Runecloth"] = true, ["Rune Thread"] = true, ["Star Ruby"] = true,
	["Gold Bar"] = true, ["Truesilver Bar"] = true, ["Iron Bar"] = true, ["Thick Leather"] = true, ["Runecloth"] = true,
	["Mooncloth"] = true, ["Large Brilliant Shard"] = true, ["Silver Bar"] = true, ["Ogre Tannin"] = false, ["Dark Rune"] = false,
	["Volcanic Ash"] = false, ["Skin of Shadow"] = false }
-- Taken before the first work inside, by dungeon.
local BEFORE = { [721] = { 2962 } }
-- Work this near an entrance (yards) is part of a visit.
local NEAR = 600

local WHO = {
	{ "horde", 6, 1, 1454, "Tauren warrior" }, { "horde", 5, 5, 1454, "Undead priest" },
	{ "horde", 2, 9, 1454, "Orc warlock" }, { "horde", 6, 7, 1454, "Tauren shaman" },
	{ "alliance", 1, 2, 1453, "Human paladin" }, { "alliance", 4, 11, 1453, "Night elf druid" },
	{ "alliance", 3, 3, 1453, "Dwarf hunter" },
}

local function instanceOf(area)
	local z = area and FD.Zone(area)
	if z and z.instance then return area end
	local p = z and z.parent and FD.Zone(z.parent)
	return p and p.instance and z.parent or nil
end
-- The whole instance: a wing's parent.
local function whole(area)
	local z = FD.Zone(area)
	local p = z and z.parent and FD.Zone(z.parent)
	return p and p.instance and z.parent or area
end
local function world(map, x, y)
	local b = map and x and FD.Routes.Map(map)
	if b then return b.continent, b.top - y / 100 * b.height, b.left - x / 100 * b.width end
end
local function atDoor(s, inst, yards)
	yards = yards or NEAR
	local z = FD.Zone(inst)
	local c, wx, wy = world(s.map, s.x, s.y)
	for _, e in ipairs(z and z.entrances or {}) do
		local ec, ex, ey = world(e.map, e.x, e.y)
		if c and ec == c and (wx - ex) ^ 2 + (wy - ey) ^ 2 <= yards * yards then return true end
	end
	return false
end
-- The instance each quest is filed under.
local FILED = {}
for _, area in ipairs(FD.IDs("zone")) do
	if FD.Zone(area).instance then
		for _, row in ipairs(FD.QuestsOf("zone", area)) do FILED[row.quest] = FILED[row.quest] or whole(area) end
	end
end
local function siteOf(kind, s, inst, quest)
	if s.inside then return whole(s.inside) == inst end
	return kind == "work" and FILED[quest] == inst and s.map ~= nil and atDoor(s, inst) or false
end

local faults, plans, counts = {}, 0, {}
local function fault(kind, who, z, text)
	counts[kind] = (counts[kind] or 0) + 1
	local key = kind .. "  " .. z.name .. ": " .. text
	if not faults[key] then faults[#faults + 1] = key; faults[key] = {} end
	faults[key][#faults[key] + 1] = who[5]
end

local function check(area, who)
	local z, side, race, class = FD.Zone(area), who[1], who[2], who[3]
	local ids, filed = {}, {}
	for _, sub in ipairs(FD.Subzones(area)) do
		for _, row in ipairs(FD.QuestsOf("zone", sub)) do
			local q = FD.Quest(row.quest)
			local ok = q and not q.repeatable and (not q.side or q.side == side) and not filed[row.quest]
			if ok and #q.races > 0 then
				ok = false
				for _, r in ipairs(q.races) do ok = ok or r == race end
			end
			if ok and q.classes and q.classes ~= 0 then ok = math.floor(q.classes / 2 ^ (class - 1)) % 2 == 1 end
			if ok then ids[#ids + 1] = row.quest; filed[row.quest] = true end
		end
	end
	if #ids == 0 then return end
	local plan = FD.Chain(ids, { side = side, race = race, class = class, startable = true,
		from = { map = who[4], x = 50, y = 50 } })
	plans = plans + 1
	local inst = whole(area)
	local function name(id) return id .. " " .. FD.Quest(id).name end

	local taken, needed, killed, last = {}, {}, {}, {}
	local visits, here, best, bestIn = 0, false, {}, {}
	for i, s in ipairs(plan.steps) do
		if #s.spots == 0 and not s.note then fault("place", who, z, s.kind .. " " .. name(s.quest)) end
		-- Kills so far: a work step's creatures, by objective and by drop.
		if s.kind == "work" then
			for _, sp in ipairs(s.spots) do
				if sp.thing and sp.thing.kind == "npc" then killed[sp.thing.id] = true end
			end
			if s.need then needed[s.quest .. ":" .. s.need] = true end
		else
			for _, sp in ipairs(s.spots) do
				local after = sp.thing and sp.thing.kind == "npc" and LATER[sp.thing.id]
				if after then
					if not s.note then fault("appears", who, z, s.kind .. " " .. name(s.quest) .. ": not said") end
					for j = i + 1, #plan.steps do
						for _, o in ipairs(plan.steps[j].kind == "work" and plan.steps[j].spots or {}) do
							if o.thing and o.thing.id == after and not killed[after] then
								fault("appears", who, z, s.kind .. " " .. name(s.quest) .. ": before the kill")
								killed[after] = true
							end
						end
					end
				end
			end
		end
		if s.kind == "work" and filed[s.quest] and not s.inside and not s.need and s.x then
			for _, sp in ipairs(s.spots) do
				if sp.inside then fault("inside", who, z, name(s.quest)) break end
			end
			-- (spots inside left out of the step altogether are seen in "trips")
		end
		if INSIDE[s.quest] and s.kind == "work" and not (s.inside and whole(s.inside) == INSIDE[s.quest]) then
			fault("inside2", who, z, name(s.quest))
		end
		for n, o in ipairs(s.kind == "work" and not s.need and FD.Quest(s.quest).objectives or {}) do
			local mine = not s.objectives
			for _, k in ipairs(s.objectives or {}) do mine = mine or k == n end
			local item = mine and o.kind == "item" and FD.Item(o.id)
			local goods
			if item then goods = GOODS[item.name] end
			if goods and (#s.spots > 0 or not (s.note or ""):find(item.name, 1, true)) then
				fault("goods", who, z, name(s.quest) .. ": " .. item.name .. " has a place, or is not said")
			elseif goods == false and #s.spots == 0 then
				fault("goods", who, z, name(s.quest) .. ": " .. item.name .. " has no place")
			end
		end
		-- Trips.
		local at = s.map or s.inside
		if at then
			local now = siteOf(s.kind, s, inst, s.quest)
			if now and not here then visits = visits + 1; s.enters = visits end
			-- A step round the corner (a hand-in in the city the entrance is
			-- in) is not leaving.
			here = now or (here and not s.inside and atDoor(s, inst, 1500))
		end
		-- The visits the waits force: on the longest line of waits, how often
		-- a step that can only be done there follows one that cannot.
		local only, never = #s.spots > 0, #s.spots > 0
		for _, sp in ipairs(s.spots) do
			local a = siteOf(s.kind, sp, inst, s.quest)
			only, never = only and a, never and not a
		end
		local n, inn = 0, false
		local function from(j)
			if j and (best[j] > n or (best[j] == n and not bestIn[j])) then n, inn = best[j], bestIn[j] end
		end
		local mine = last[s.quest]
		if s.kind == "accept" then
			local q = FD.Quest(s.quest)
			for _, list in ipairs({ q.requiresAll, q.requiresOne }) do
				for _, r in pairs(list) do from(last[r] and last[r].turnin) end
			end
			from(last[q.fromQuest or 0] and last[q.fromQuest].accept)
			for _, id in ipairs(plan.quests) do
				local o = FD.Quest(id)
				if o.next == s.quest then from(last[id] and last[id].turnin) end
			end
		elseif s.kind == "work" then
			from(mine and mine.accept)
		else
			from(mine and mine.accept)
			for _, w in ipairs(mine and mine.works or {}) do from(w) end
		end
		if only and not inn then n, inn = n + 1, true elseif never then inn = false end
		best[i], bestIn[i] = n, inn
		last[s.quest] = last[s.quest] or { works = {} }
		if s.kind == "work" then table.insert(last[s.quest].works, i) else last[s.quest][s.kind] = i end
	end
	-- From when on each step could be done: after the last step it waits for.
	local steps = plan.steps
	local function spotAt(s) local c, x, y = world(s.map, s.x, s.y) return c, x, y end
	local function nearer(a, b, yards)
		local ac, ax, ay = spotAt(a)
		local bc, bx, by = spotAt(b)
		return ac ~= nil and ac == bc and (ax - bx) ^ 2 + (ay - by) ^ 2 <= yards * yards
	end
	local function near(a, b) return nearer(a, b, 50) end
	for i, s in ipairs(steps) do
		local ready, q, mine = 0, FD.Quest(s.quest), last[s.quest]
		local function after(j) if j and j < i then ready = math.max(ready, j) end end
		if s.kind == "accept" then
			for _, list in ipairs({ q.requiresAll, q.requiresOne }) do
				for _, r in ipairs(list) do after(last[r] and last[r].turnin) end
			end
			after(last[q.fromQuest or 0] and last[q.fromQuest].accept)
			for _, w in ipairs(CALLED[s.quest] and last[CALLED[s.quest]] and last[CALLED[s.quest]].works or {}) do after(w) end
			for _, id in ipairs(plan.quests) do if FD.Quest(id).next == s.quest then after(last[id].turnin) end end
			for _, id in ipairs(plan.quests) do -- it closes what is offered until it
				local o = FD.Quest(id)
				if o.untilQuest == s.quest or o.disabledBy == s.quest then after(last[id].accept) end
			end
		else
			after(mine.accept)
			for _, w in ipairs(mine.works) do
				if s.kind == "turnin" or steps[w].need then after(w) end
			end
		end
		for _, sp in ipairs(s.kind ~= "work" and s.spots or {}) do
			local kill = sp.thing and sp.thing.kind == "npc" and LATER[sp.thing.id]
			for j = 1, kill and i - 1 or 0 do
				for _, o in ipairs(steps[j].kind == "work" and steps[j].spots or {}) do
					if o.thing and o.thing.id == kill then after(j) end
				end
			end
		end
		if s.kind ~= "work" and s.x and #s.spots > 0 then
			local shut = true
			for _, sp in ipairs(s.spots) do shut = shut and CLOSED[side][sp.zone] and not atDoor(sp, FILED[s.quest] or inst) end
			if shut then fault("city", who, z, s.kind .. " " .. name(s.quest)) end
		end
		-- Was the place left with this ready?
		if s.inside or (s.kind ~= "work" and s.x) then
			local left = false
			local j = i - 1
			while j >= ready and j >= 1 do
				local o = steps[j]
				local same
				if s.inside then same = o.inside ~= nil and whole(o.inside) == whole(s.inside)
				else same = not o.inside and o.x ~= nil and near(o, s) end
				if same and left then
					fault("again", who, z, ("%s %s: was ready at %s %s"):format(s.kind, name(s.quest), o.kind, name(o.quest)))
					break
				end
				if same then break end
				-- (a neighbour's is not leaving)
				if o.inside or (o.x and not (not s.inside and nearer(o, s, 200))) then left = true end
				j = j - 1
			end
		end
		-- A quest at the entrance, ready before one went in, is taken then.
		if s.kind == "accept" and s.x and not s.inside and FILED[s.quest] == inst and atDoor(s, inst) then
			for j = ready + 1, i - 1 do
				if steps[j].inside and whole(steps[j].inside) == inst then
					fault("again", who, z, "accept " .. name(s.quest) .. ": at the entrance, taken after going in")
					break
				end
			end
		end
	end
	local forced = 0
	for _, n in ipairs(best) do forced = math.max(forced, n) end
	if visits > math.max(1, forced) + (TRIPS[inst] or 0) then fault("trips", who, z, visits .. " visits, " .. forced .. " forced") end
	for _, id in ipairs(plan.quests) do
		local q = FD.Quest(id)
		local given = {}
		for _, g in ipairs(q.given or {}) do given[g.item] = true end
		for _, o in ipairs(q.objectives) do if o.kind == "item" then given[o.id] = true end end
		for _, item in ipairs(q.needsItems or {}) do
			for _, d in ipairs(FD.Drops(item)) do
				if d.kind == "item" and given[d.id] then given[item] = true end
				for _, o in ipairs(q.objectives) do
					if o.kind == "npc" and d.kind == "npc" and o.id == d.id then given[item] = true end
				end
			end
			if not given[item] and FD.DropCount(item) > 0 and not needed[id .. ":" .. item] then
				fault("needs", who, z, name(id) .. ": " .. (FD.Item(item) and FD.Item(item).name or item))
			end
		end
	end
	for _, id in ipairs(plan.quests) do
		local to = FD.Quest(id).next
		if to and last[to] and last[to].accept and last[id].turnin and last[id].turnin > last[to].accept then
			fault("order", who, z, name(id) .. " after " .. name(to))
		end
	end
	for i, s in ipairs(plan.steps) do
		if s.kind == "work" and s.inside and whole(s.inside) == inst then
			for _, id in ipairs(BEFORE[inst] or {}) do
				if last[id] and last[id].accept > i then fault("order", who, z, name(id) .. " taken after going in") end
			end
			break
		end
	end
	for _, p in ipairs(plan.problems) do
		if p.why == "loop" then fault("loop", who, z, name(p.quest)) end
	end
	if verbose then
		for _, p in ipairs(plan.problems) do print("  left out / said: " .. name(p.quest) .. " " .. p.why) end
		print(("%s, %s: %d quests, %d steps, %d visits (%d forced)"):format(z.name, who[5], #plan.quests, #plan.steps, visits, forced))
		for i, s in ipairs(plan.steps) do
			local t = s.thing and (s.thing.kind == "npc" and FD.Npc(s.thing.id) or s.thing.kind == "object" and FD.Object(s.thing.id))
			print((s.enters and "  -- visit " .. s.enters .. "\n" or "") .. ("  %3d %-7s %-45s %s%s%s"):format(i, s.kind, name(s.quest) .. ((s.need or s.item) and " <" .. (FD.Item(s.need or s.item) or { name = "?" }).name .. ">" or ""),
				s.inside and "in " .. FD.Zone(s.inside).name or s.map and ("%s %.1f,%.1f"):format(s.zone and FD.Zone(s.zone).name or s.map, s.x or -1, s.y or -1) or "-",
				t and " " .. t.name or "", s.note and " | " .. s.note or ""))
		end
	end
end

for _, area in ipairs(FD.IDs("zone")) do
	local z = FD.Zone(area)
	if z.instance == "dungeon" or z.instance == "raid" then
		for _, who in ipairs(WHO) do check(area, who) end
	end
end
table.sort(faults)
for _, f in ipairs(faults) do print("FAIL " .. f .. "  (" .. table.concat(faults[f], ", ") .. ")") end
print(("%d plans walked, %d faults"):format(plans, #faults))
os.exit(#faults == 0 and 0 or 1)
