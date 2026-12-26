-- Chain.lua: a guide made on the spot to one or more quests, through every
-- quest they need first (/fg chain). ForeverData works out the quests and
-- their order (ForeverData.Chain); this turns that into a guide.
--
-- The plan is made once, when asked for, a few milliseconds a frame, and
-- kept with the character (ForeverGuideCharDB.chain): starting the guide
-- at login reads what was kept and makes nothing. One chain guide at a
-- time; a new one takes its place.
local _, ns = ...

local Registry = ns.Registry
local Engine = ns.Engine

local Chain = {}
ns.Chain = Chain

local KEY = "chain"
local GROUP = "Quest chain"
-- The spots kept for one step: the arrow goes to the nearest.
local SPOTS = 12
-- Work steps one after another within this much of a map (0-100) of each
-- other are one step, as a guide writer would make them.
local NEAR = 8
-- Milliseconds of work a frame while the plan is made.
local BUDGET = 4

local function data()
    local FD = _G.ForeverData
    if FD and FD.RequireContract and FD.RequireContract(1) and FD.Chain then
        return FD
    end
end

---------------------------------------------------------------------------
-- The guide in the guide list
---------------------------------------------------------------------------
local function guideOf(chain)
    return {
        format = "chain",
        key = KEY,
        id = KEY,
        name = chain.name,
        group = GROUP,
        version = 0,
        signature = chain.made,
        chain = chain,
    }
end

ns.Listen("Loaded", function()
    if type(ns.char.chain) == "table" and type(ns.char.chain.steps) == "table" then
        Registry.Put(guideOf(ns.char.chain))
    end
end)

---------------------------------------------------------------------------
-- Kept plan -> guide steps (Engine.lua's model, see ParserRXP.lua)
---------------------------------------------------------------------------
local function points(s)
    local out = {}
    for _, p in ipairs(s.points or {}) do
        out[#out + 1] = { map = p[1], x = p[2], y = p[3] }
    end
    return out
end

local function append(list, more)
    for _, v in ipairs(more) do
        list[#list + 1] = v
    end
end

-- What a kept step is near enough to share a guide step with: the same
-- quest giver, or work in the same place.
local function groupOf(s)
    if s.kind == "work" then
        if s.inside then
            return "inside:" .. s.inside
        elseif s.need then
            return "need:" .. s.need -- a place of its own: the arrow goes to it
        elseif s.nowhere then
            return "nowhere"
        end
        return "work"
    end
    if s.thing then
        return "talk:" .. s.thing[1] .. s.thing[2]
    end
    return "talk:" .. s.quest
end

local function close(a, b)
    local p, q = a.points and a.points[1], b.points and b.points[1]
    return p and q and p[1] == q[1] and math.abs(p[2] - q[2]) <= NEAR and math.abs(p[3] - q[3]) <= NEAR or false
end

-- In an instance the quests to take come before the work in there, and one
-- of them may be what its last boss drops: the work of the quests brought
-- along is shown beside them from the start (a sticky step), and what comes
-- after that work waits for it (requires).
local function beside(steps)
    local out = {}
    local i, waitFor = 1, nil
    local function put(step)
        step.requires = not step.sticky and waitFor or nil
        out[#out + 1] = step
    end
    while i <= #steps do
        local j = i
        while steps[i].inside and steps[j + 1] and steps[j + 1].inside == steps[i].inside do
            j = j + 1
        end
        local first, work = i, nil
        while first <= j and not steps[first].work do
            first = first + 1
        end
        if steps[i].inside and first > i and first <= j then
            local here = {}
            for n = i, first - 1 do
                for _, el in ipairs(steps[n].elements) do
                    if el.kind == "accept" then
                        here[el.quest] = true
                    end
                end
            end
            -- The work step, in two when some of it is of quests taken here.
            local brought, own = {}, {}
            for _, el in ipairs(steps[first].elements) do
                local list = el.quest and here[el.quest] and own or brought
                list[#list + 1] = el
            end
            local any = false
            for _, el in ipairs(brought) do
                any = any or el.obj
            end
            if any then
                work = { elements = brought, points = steps[first].points, title = steps[first].title, sticky = true }
                put(work)
                local index = #out
                for n = i, first - 1 do
                    put(steps[n])
                    out[#out].requires = nil
                end
                waitFor = index
                if #own > 0 then
                    steps[first].elements = own
                    put(steps[first])
                    out[#out].requires = nil
                end
                for n = first + 1, j do
                    put(steps[n])
                end
            end
        end
        if not work then
            for n = i, j do
                put(steps[n])
            end
        end
        i = j + 1
    end
    return out
end

function Chain.Steps(g)
    local steps = {}
    local level = UnitLevel("player") or 1
    local current, currentGroup, currentKept
    for _, s in ipairs(g.chain.steps) do
        local group = groupOf(s)
        local join = current and group == currentGroup and not s.item
            and (group ~= "work" or close(currentKept, s))
        if not join then
            current = { elements = {}, points = {}, targets = s.kind ~= "work" and s.thingName and { s.thingName } or nil }
            current.inside, current.work = s.inside, s.kind == "work"
            steps[#steps + 1] = current
            currentGroup, currentKept = group, s
        end
        local elements = current.elements
        if s.kind == "accept" then
            if s.item then
                elements[#elements + 1] = { kind = "text",
                    text = ("%s gives %s, which starts the quest"):format(s.thingName or "A creature", s.itemName or "an item") }
            end
            elements[#elements + 1] = { kind = "accept", obj = true, quest = s.quest, text = "Accept *quest*" }
            if s.level and s.level > level then
                elements[#elements + 1] = { kind = "text", text = ("From level %d"):format(s.level) }
            end
        elseif s.kind == "work" then
            -- In an instance: one list of all there is to do, named after it.
            current.title = s.inside
            if s.need then
                elements[#elements + 1] = { kind = "collect", obj = true, item = s.need, count = s.count or 1,
                    quest = s.quest, text = s.from and ("%s from %s"):format(s.needName or "An item", s.from) or nil }
            else
                elements[#elements + 1] = { kind = "complete", obj = true, quest = s.quest, fallback = s.what,
                    names = s.names, always = s.inside ~= nil or nil }
            end
        else
            elements[#elements + 1] = { kind = "turnin", obj = true, quest = s.quest, text = "Turn in *quest*" }
        end
        -- How, why nowhere, who must be dead first: once a step.
        if s.note and not (current.notes and current.notes[s.note]) then
            current.notes = current.notes or {}
            current.notes[s.note] = true
            elements[#elements + 1] = { kind = "text", text = s.note, quest = s.quest }
        end
        append(current.points, points(s))
    end
    -- What to have before going in is said from the start.
    for _, line in ipairs(steps[1] and g.chain.bring or {}) do
        table.insert(steps[1].elements, { kind = "text", text = line })
    end
    for _, step in ipairs(steps) do
        if #step.points == 0 then
            step.points = nil
        end
    end
    return beside(steps)
end

---------------------------------------------------------------------------
-- Making a plan
---------------------------------------------------------------------------
local function thingName(FD, thing)
    if not thing then
        return nil
    end
    local t = thing.kind == "npc" and FD.Npc(thing.id) or thing.kind == "object" and FD.Object(thing.id)
    return t and t.name or nil
end

-- What a quest asks, in words, for a step whose quest is not in the log
-- yet: all of it, or the objectives only (indexes into FD.Quest's) of a
-- step that is a part of its work. Also the names as a list.
local function objectiveNames(FD, quest, only)
    local q = FD.Quest(quest)
    local names, seen = {}, {}
    local list = q and q.objectives or {}
    if only then
        local picked = {}
        for _, i in ipairs(only) do
            picked[#picked + 1] = list[i]
        end
        list = picked
    end
    for _, o in ipairs(list) do
        local name = o.text
        if not name then
            local t = o.kind == "npc" and FD.Npc(o.credit or o.id) or o.kind == "object" and FD.Object(o.id)
                or o.kind == "item" and FD.Item(o.id)
            name = t and t.name
        end
        if name and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return #names > 0 and table.concat(names, ", ") or (q and q.name) or ("quest " .. quest), names
end

-- A plan step as it is kept: names read now, so the guide needs nothing
-- of ForeverData's when it starts.
local function keep(FD, s)
    local kept = { kind = s.kind, quest = s.quest, level = s.level, need = s.need, count = s.need and s.count or nil,
        note = s.note, nowhere = s.kind == "work" and #(s.spots or {}) == 0 or nil }
    if s.thing then
        kept.thing = { s.thing.kind, s.thing.id }
        kept.thingName = thingName(FD, s.thing)
    end
    if s.item then
        kept.item = s.item
        local item = FD.Item(s.item)
        kept.itemName = item and item.name
    end
    if s.inside then
        local zone = FD.Zone(s.inside)
        kept.inside = zone and zone.name or tostring(s.inside)
    end
    if s.need then
        local item = FD.Item(s.need)
        kept.needName = item and item.name
        -- Who has it, when it is one creature or thing.
        local one = s.thing
        for _, p in ipairs(s.spots or {}) do
            if one and p.thing and (p.thing.kind ~= one.kind or p.thing.id ~= one.id) then
                one = nil
            end
        end
        kept.from = thingName(FD, one)
    end
    if s.kind == "work" then
        local names
        kept.what, names = objectiveNames(FD, s.quest, s.objectives)
        -- A part of the work: done when these are, matched by name in
        -- the quest log (the game's order of objectives is not known).
        if s.objectives and #names > 0 then
            kept.names = names
        end
    end
    -- The spot the order went by first, then the others, spread.
    local list = {}
    if s.map and s.x then
        list[1] = { s.map, s.x, s.y }
    elseif s.inside then
        -- In an instance, which has no places on a map the arrow can use:
        -- the way there is to its entrance. A wing (Dire Maul - West) has
        -- none of its own: its instance's.
        local zone = FD.Zone(s.inside)
        local doors = zone and zone.entrances
        if (not doors or #doors == 0) and zone and zone.parent then
            local parent = FD.Zone(zone.parent)
            doors = parent and parent.entrances
        end
        for _, e in ipairs(doors or {}) do
            list[#list + 1] = { e.map, e.x, e.y }
        end
    end
    local spots = s.spots or {}
    local room = SPOTS - #list
    local stride = math.max(1, #spots / room)
    local i = 1
    while i <= #spots and #list < SPOTS do
        local p = spots[math.floor(i)]
        if p.map and p.x and not (p.map == s.map and p.x == s.x and p.y == s.y) then
            list[#list + 1] = { p.map, p.x, p.y }
        end
        i = i + stride
    end
    if #list > 0 then
        kept.points = list
    end
    return kept
end

local WHY = {
    done = "is handed in already",
    unknown = "is not in ForeverData",
    side = "is for the other side",
    race = "is not for your race",
    class = "is not for your class",
    gone = "is no longer offered (a quest that closes it is done)",
    choice = "needs one of several quests first, none of which you can take",
    giver = "has no known quest giver",
    city = "is given in the other side's capital",
    before = "needs a quest you cannot take, or one with no known quest giver",
    ender = "has no known place to hand it in",
    loop = "waits for itself in the data; its steps come last",
}

local function questName(FD, id)
    local q = FD.Quest(id)
    return (q and q.name or "quest") .. " (" .. id .. ")"
end

local busy

-- Run fn(pause) in a coroutine, BUDGET milliseconds a frame; then done(ok,
-- result or error).
local function sliced(fn, done)
    local co = coroutine.create(fn)
    local started = 0
    local function pause()
        if debugprofilestop() - started > BUDGET then
            coroutine.yield()
        end
    end
    local function step()
        started = debugprofilestop()
        local ok, result = coroutine.resume(co, pause)
        if not ok then
            return done(false, result)
        end
        if coroutine.status(co) == "dead" then
            return done(true, result)
        end
        C_Timer.After(0, step)
    end
    step()
end

-- Can the character take this quest, as far as side, race and class go?
local function fits(q, side, race, class)
    if q.side and q.side ~= side then
        return false
    end
    if race and q.races and #q.races > 0 then
        local listed = false
        for _, r in ipairs(q.races) do
            listed = listed or r == race
        end
        if not listed then
            return false
        end
    end
    if class and q.classes and q.classes ~= 0 and math.floor(q.classes / 2 ^ (class - 1)) % 2 == 0 then
        return false
    end
    return true
end

-- What follows a quest when ForeverData has no "next" for it: the quests
-- that need it done (requiresAll), every quest looked through once, a
-- slice at a time, and kept.
local followers

local function followersOf(FD, id, pause)
    if not followers then
        local by = {}
        for i, other in ipairs(FD.IDs("quest")) do
            local q = FD.Quest(other)
            for _, r in ipairs(q and q.requiresAll or {}) do
                by[r] = by[r] or {}
                table.insert(by[r], other)
            end
            if i % 50 == 0 then
                pause()
            end
        end
        followers = by
    end
    return followers[id] or {}
end

-- The last quest of the line this one leads to, for this character: its
-- "next", or else the one quest it can take that needs it. Where the line
-- forks (two or more such quests), it ends.
function Chain.EndOf(FD, id, pause, side, race, class)
    local seen = { [id] = true }
    while true do
        local q = FD.Quest(id)
        local after = q and q.next and FD.Quest(q.next) and fits(FD.Quest(q.next), side, race, class) and q.next
        if not after then
            local own = {}
            for _, other in ipairs(followersOf(FD, id, pause)) do
                local o = FD.Quest(other)
                if o and not o.repeatable and fits(o, side, race, class) then
                    own[#own + 1] = other
                end
            end
            after = #own == 1 and own[1]
        end
        if not after or seen[after] then
            return id
        end
        id = after
        seen[id] = true
    end
end

-- The dungeon (or raid) a name is: the instances the search finds, the
-- one of that name first ("Deadmines" finds The Deadmines too). Then its
-- quests, its wings' too (FD.QuestsOf "zone": the quests filed under it),
-- those this character can take and has not handed in. Nil and the
-- nearest names when no instance is called that.
local function dungeonQuests(FD, text, pause, side, race, class)
    local found
    -- By area ID (the Journal's buttons): that instance or wing.
    local id = tonumber(text:match("^%d+$"))
    local z = id and FD.Zone(id)
    if z and (z.instance == "dungeon" or z.instance == "raid") then
        found = z
    end
    local rows = found and {} or FD.Search(text, 20, { "zone" }, { pause = pause })
    local want = text:lower():gsub("^the%s+", "")
    for _, r in ipairs(rows) do
        local z = FD.Zone(r.id)
        if z and (z.instance == "dungeon" or z.instance == "raid") then
            local name = (r.name or ""):lower():gsub("^the%s+", "")
            if name == want then
                found = z
                break
            end
            found = found or z
        end
    end
    if not found then
        local near = {}
        for i = 1, math.min(5, #rows) do
            near[#near + 1] = rows[i].name
        end
        return nil, near
    end
    local ids, seen = {}, {}
    local done = C_QuestLog.IsQuestFlaggedCompleted
    for _, area in ipairs(FD.Subzones(found.id)) do
        for _, row in ipairs(FD.QuestsOf("zone", area)) do
            local q = not seen[row.quest] and FD.Quest(row.quest)
            seen[row.quest] = true
            if q and not q.repeatable and fits(q, side, race, class) and not done(row.quest) then
                ids[#ids + 1] = row.quest
            end
        end
        pause()
    end
    return ids, found.name
end

-- The quests named by the words after /fg chain: IDs, or names (several
-- with ";" between them). Names are looked up with ForeverData's search:
-- the quests of that name the character can take (a quest has a version
-- for each side, or class), or when it can take none, all of them, so
-- the chain says why.
local function lookUp(FD, words, pause, toEnd)
    local ids, missing, dungeons = {}, {}, {}
    local side = (UnitFactionGroup("player") or ""):lower()
    local race, class = select(3, UnitRace("player")), select(3, UnitClass("player"))
    for part in words:gmatch("[^;]+") do
        -- Quest links (shift-clicked into the chat line) are their IDs.
        for id in part:gmatch("|Hquest:(%d+)") do
            ids[#ids + 1] = tonumber(id)
        end
        part = part:gsub("|H.-|h.-|h", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        part = ns.Text.trim(part)
        local dungeon = part:match("^[Dd][Uu][Nn][Gg][Ee][Oo][Nn]%s+(.+)$")
        if dungeon then
            local found, name = dungeonQuests(FD, dungeon, pause, side, race, class)
            if found then
                dungeons[#dungeons + 1] = { name = name, quests = #found, first = #ids + 1 }
                for _, id in ipairs(found) do
                    ids[#ids + 1] = id
                end
            else
                missing[#missing + 1] = { dungeon, name, dungeon = true }
            end
        elseif part:match("^[%d%s,]+$") then
            for id in part:gmatch("%d+") do
                ids[#ids + 1] = tonumber(id)
            end
        elseif part ~= "" then
            local rows = FD.Search(part, 50, { "quest" }, { pause = pause })
            local named, own = {}, {}
            for _, r in ipairs(rows) do
                local q = r.name and r.name:lower() == part:lower() and FD.Quest(r.id)
                if q and not q.repeatable then
                    named[#named + 1] = r.id
                    if fits(q, side, race, class) then
                        own[#own + 1] = r.id
                    end
                end
            end
            for _, id in ipairs(#own > 0 and own or named) do
                ids[#ids + 1] = id
            end
            if #named == 0 then
                local near = {}
                for i = 1, math.min(5, #rows) do
                    near[#near + 1] = ("%s (%d)"):format(rows[i].name, rows[i].id)
                end
                missing[#missing + 1] = { part, near }
            end
        end
    end
    -- From the quest log's menu: the end of each quest's line (the
    -- chain's earlier targets are ends already and stay as they are).
    if toEnd then
        for i = toEnd, #ids do
            ids[i] = Chain.EndOf(FD, ids[i], pause, side, race, class)
        end
    end
    -- Each quest once (an added quest may be in the chain already).
    local once, seen = {}, {}
    for _, id in ipairs(ids) do
        if not seen[id] then
            seen[id] = true
            once[#once + 1] = id
        end
    end
    return once, missing, dungeons
end

local function where()
    local map = C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then
        return nil
    end
    local x, y = pos:GetXY()
    return x and y and { map = map, x = x * 100, y = y * 100 } or nil
end

local function make(FD, words, pause, toEnd)
    local ids, missing, dungeons = lookUp(FD, words, pause, toEnd)
    if #ids == 0 then
        return { missing = missing, dungeons = dungeons }
    end
    local QL = C_QuestLog
    local plan = FD.Chain(ids, {
        side = UnitFactionGroup("player"),
        race = select(3, UnitRace("player")),
        class = select(3, UnitClass("player")),
        done = QL.IsQuestFlaggedCompleted,
        taken = QL.IsOnQuest,
        from = where(),
        -- A dungeon's quests: those nobody is known to give would stop the
        -- guide, and are said instead.
        startable = #dungeons > 0 or nil,
        pause = pause,
    })
    -- What to have before going in, in words: with the counts where the
    -- quest's own text has them.
    local bring = {}
    for i, b in ipairs(plan and plan.bring or {}) do
        local q, names = FD.Quest(b.quest), {}
        for n, item in ipairs(b.items) do
            local known = FD.Item(item)
            names[n] = known and known.name or ("item " .. item)
        end
        bring[i] = ("Have with you for %s: %s"):format(q.name, table.concat(names, ", "))
        if q.text and q.text ~= "" and not q.text:find("%$") then
            bring[i] = ("%s (%s)"):format(bring[i], (q.text:gsub("%s+", " ")))
        end
    end
    local steps = {}
    for i, s in ipairs(plan and plan.steps or {}) do
        steps[i] = keep(FD, s)
        if i % 20 == 0 then
            pause()
        end
    end
    local first = FD.Quest(ids[1])
    local name = "To " .. (first and first.name or ("quest " .. ids[1]))
    if #ids > 1 then
        name = ("%s and %d more"):format(name, #ids - 1)
    end
    -- Begun with a dungeon: named after it.
    local d = dungeons[1]
    if d and d.first == 1 and d.quests > 0 then
        name = d.name .. " quests"
        if #ids > d.quests then
            name = ("%s and %d more"):format(name, #ids - d.quests)
        end
    end
    return {
        bring = #bring > 0 and bring or nil,
        targets = plan and plan.targets or ids, missing = missing, dungeons = dungeons, name = name,
        steps = steps, quests = plan and #plan.quests or 0, problems = plan and plan.problems or {},
    }
end

local function report(FD, result)
    for _, d in ipairs(result.dungeons or {}) do
        if d.quests == 0 then
            ns.Print(("no quests left for you in %s."):format(d.name))
        end
    end
    for _, m in ipairs(result.missing or {}) do
        if m.dungeon then
            if #m[2] > 0 then
                ns.Print(("no dungeon called \"%s\". Closest: %s."):format(m[1], table.concat(m[2], ", ")))
            else
                ns.Print(("no dungeon called \"%s\"."):format(m[1]))
            end
        elseif #m[2] > 0 then
            ns.Print(("no quest called \"%s\" for you. Closest: %s."):format(m[1], table.concat(m[2], ", ")))
        else
            ns.Print(("no quest called \"%s\"."):format(m[1]))
        end
    end
    for _, p in ipairs(result.problems or {}) do
        ns.Print(("%s %s."):format(questName(FD, p.quest), WHY[p.why] or p.why))
    end
end

---------------------------------------------------------------------------
-- Back to the guide the chain was started from
---------------------------------------------------------------------------
-- The guide that ran when a chain started is kept (ForeverGuideCharDB.
-- chainReturn); when the chain is done or cleared, it goes on from where
-- it was left. Its progress was kept meanwhile like any guide's.
local function back()
    local key = ns.char.chainReturn
    ns.char.chainReturn = nil
    local g = key and key ~= KEY and Registry.Get(key)
    if not g then
        return false
    end
    ns.Print("back to " .. g.name .. ".")
    C_Timer.After(0, function()
        Engine:Start(key)
    end)
    return true
end

-- The kept targets not handed in yet: made again, the chain is the way
-- to what is left (a dungeon's quests are done one by one).
local function notDone(targets)
    local out = {}
    for _, id in ipairs(targets) do
        if not C_QuestLog.IsQuestFlaggedCompleted(id) then
            out[#out + 1] = id
        end
    end
    return out
end

-- Whether a chain is kept (for other addons' "add to the chain").
function Chain.Kept()
    return type(ns.char) == "table" and type(ns.char.chain) == "table" and ns.char.chain.targets ~= nil
end

-- Called by Engine:Finished for the chain guide: true when it went back.
function Chain.Finished()
    return back()
end

-- /fg chain <quests>: make the guide and start it. Without quests: make
-- the current chain guide again from where the character is now.
-- /fg chain add <quests>: the current chain's quests and these.
-- "dungeon <name>" in place of a quest: the quests of that dungeon.
-- toEnd (the quest log's menu): the given quests stand for the ends of
-- their lines.
function Chain.Command(words, toEnd)
    local FD = data()
    if not FD then
        ns.Print("quest chains need ForeverData.")
        return
    end
    words = ns.Text.trim(words or "")
    if words == "clear" then
        local running = Engine:Current() and Engine:Current().key == KEY
        if running then
            Engine:Stop()
        end
        ns.char.chain = nil
        ns.char.progress[KEY] = nil
        Registry.Remove(KEY)
        ns.Print("quest chain cleared.")
        if running then
            back()
        else
            ns.char.chainReturn = nil
        end
        return
    end
    -- toEnd becomes the index of the first quest it is for.
    toEnd = toEnd and 1 or nil
    local more = words:match("^[Aa][Dd][Dd]%s+(.+)$")
    if more then
        local old = ns.char.chain
        words = more
        if old and old.targets then
            words = table.concat(notDone(old.targets), " ") .. ";" .. more
            toEnd = toEnd and #notDone(old.targets) + 1
        end
    end
    if words == "" then
        local old = ns.char.chain
        if not (old and old.targets) then
            ns.Print("usage: /fg chain <quest name or ID>  (several: separate them with ;)  |  /fg chain add <quest>  |  /fg chain dungeon <name>  |  /fg chain clear")
            return
        end
        words = table.concat(notDone(old.targets), " ")
        if words == "" then
            ns.Print("every quest of the chain is handed in.")
            return
        end
    end
    if busy then
        ns.Print("still working out the last chain.")
        return
    end
    busy = true
    sliced(function(pause)
        return make(FD, words, pause, toEnd)
    end, function(ok, result)
        busy = nil
        if not ok then
            ns.Print("could not work out the chain: " .. tostring(result))
            return
        end
        report(FD, result)
        if not result.steps or #result.steps == 0 then
            if result.targets then
                ns.Print("nothing to do for that.")
            end
            return
        end
        local chain = {
            targets = result.targets, name = result.name, steps = result.steps, bring = result.bring,
            made = (GetServerTime and GetServerTime()) or math.floor(GetTime()),
        }
        -- The guide to go back to: the one running now, unless that is
        -- the chain itself (made again or added to), whose is kept.
        local current = Engine:Current()
        if not (current and current.key == KEY) then
            ns.char.chainReturn = current and current.key or nil
        end
        ns.char.chain = chain
        Registry.Put(guideOf(chain))
        ns.Print(("%s: %d quests, %d steps."):format(chain.name, result.quests, #chain.steps))
        for _, line in ipairs(chain.bring or {}) do
            ns.Print(line)
        end
        Engine:Start(KEY, true)
    end)
end

---------------------------------------------------------------------------
-- The quest log's right-click menu
---------------------------------------------------------------------------
-- The game's own menu, added to by the way it offers addons (Menu.
-- ModifyMenu); only read from: the title button's questID.
local function questMenu(owner, root)
    local id = owner and owner.questID
    local FD = data()
    if type(id) ~= "number" or id <= 0 or not FD then
        return
    end
    if root.CreateDivider then
        root:CreateDivider()
    end
    -- Where the line ends takes a look through every quest (see EndOf),
    -- too long for a click: it is worked out with the plan, sliced.
    root:CreateButton("Quest chain to the end of this line", function()
        Chain.Command(tostring(id), true)
    end)
    if ns.char.chain and ns.char.chain.targets then
        root:CreateButton("Add the end of this line to the quest chain", function()
            Chain.Command("add " .. id, true)
        end)
    end
end

if _G.Menu and _G.Menu.ModifyMenu then
    _G.Menu.ModifyMenu("MENU_QUEST_MAP_LOG_TITLE", questMenu)
end

-- For the harness: forget the followers index, so it is built again.
function Chain.ResetFollowers()
    followers = nil
end
