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
            elements[#elements + 1] = { kind = "complete", obj = true, quest = s.quest, fallback = s.what }
            if s.inside and not join then
                elements[#elements + 1] = { kind = "text", text = "In " .. s.inside }
            end
        else
            elements[#elements + 1] = { kind = "turnin", obj = true, quest = s.quest, text = "Turn in *quest*" }
        end
        append(current.points, points(s))
    end
    for _, step in ipairs(steps) do
        if #step.points == 0 then
            step.points = nil
        end
    end
    return steps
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

-- What a quest asks, in words, for a step whose quest is not in the log yet.
local function objectiveNames(FD, quest)
    local q = FD.Quest(quest)
    local names, seen = {}, {}
    for _, o in ipairs(q and q.objectives or {}) do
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
    return #names > 0 and table.concat(names, ", ") or (q and q.name) or ("quest " .. quest)
end

-- A plan step as it is kept: names read now, so the guide needs nothing
-- of ForeverData's when it starts.
local function keep(FD, s)
    local kept = { kind = s.kind, quest = s.quest, level = s.level }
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
    if s.kind == "work" then
        kept.what = objectiveNames(FD, s.quest)
    end
    -- The spot the order went by first, then the others, spread.
    local list = {}
    if s.map and s.x then
        list[1] = { s.map, s.x, s.y }
    elseif s.inside then
        -- In an instance, which has no places on a map the arrow can use:
        -- the way there is to its entrance.
        local zone = FD.Zone(s.inside)
        for _, e in ipairs(zone and zone.entrances or {}) do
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

-- The quests named by the words after /fg chain: IDs, or names (several
-- with ";" between them). Names are looked up with ForeverData's search:
-- the quests of that name the character can take (a quest has a version
-- for each side, or class), or when it can take none, all of them, so
-- the chain says why.
local function lookUp(FD, words, pause)
    local ids, missing = {}, {}
    local side = (UnitFactionGroup("player") or ""):lower()
    local race, class = select(3, UnitRace("player")), select(3, UnitClass("player"))
    for part in words:gmatch("[^;]+") do
        part = ns.Text.trim(part)
        if part:match("^[%d%s,]+$") then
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
    return ids, missing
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

local function make(FD, words, pause)
    local ids, missing = lookUp(FD, words, pause)
    if #ids == 0 then
        return { missing = missing }
    end
    local QL = C_QuestLog
    local plan = FD.Chain(ids, {
        side = UnitFactionGroup("player"),
        race = select(3, UnitRace("player")),
        class = select(3, UnitClass("player")),
        done = QL.IsQuestFlaggedCompleted,
        taken = QL.IsOnQuest,
        from = where(),
        pause = pause,
    })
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
    return {
        targets = ids, missing = missing, name = name,
        steps = steps, quests = plan and #plan.quests or 0, problems = plan and plan.problems or {},
    }
end

local function report(FD, result)
    for _, m in ipairs(result.missing or {}) do
        if #m[2] > 0 then
            ns.Print(("no quest called \"%s\" for you. Closest: %s."):format(m[1], table.concat(m[2], ", ")))
        else
            ns.Print(("no quest called \"%s\"."):format(m[1]))
        end
    end
    for _, p in ipairs(result.problems or {}) do
        ns.Print(("%s %s."):format(questName(FD, p.quest), WHY[p.why] or p.why))
    end
end

-- /fg chain <quests>: make the guide and start it. Without quests: make
-- the current chain guide again from where the character is now.
function Chain.Command(words)
    local FD = data()
    if not FD then
        ns.Print("quest chains need ForeverData.")
        return
    end
    words = ns.Text.trim(words or "")
    if words == "clear" then
        if Engine:Current() and Engine:Current().key == KEY then
            Engine:Stop()
        end
        ns.char.chain = nil
        ns.char.progress[KEY] = nil
        Registry.Remove(KEY)
        ns.Print("quest chain cleared.")
        return
    end
    if words == "" then
        local old = ns.char.chain
        if not (old and old.targets) then
            ns.Print("usage: /fg chain <quest name or ID>  (several: separate them with ;)  |  /fg chain clear")
            return
        end
        words = table.concat(old.targets, " ")
    end
    if busy then
        ns.Print("still working out the last chain.")
        return
    end
    busy = true
    sliced(function(pause)
        return make(FD, words, pause)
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
            targets = result.targets, name = result.name, steps = result.steps,
            made = (GetServerTime and GetServerTime()) or math.floor(GetTime()),
        }
        ns.char.chain = chain
        Registry.Put(guideOf(chain))
        ns.Print(("%s: %d quests, %d steps."):format(chain.name, result.quests, #chain.steps))
        Engine:Start(KEY, true)
    end)
end
