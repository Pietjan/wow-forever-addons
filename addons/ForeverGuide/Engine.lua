-- Engine.lua: which steps of the guide are current, and what they show.
--
-- Progress is a set of finished step numbers. On every refresh the steps
-- are walked from the first unfinished one:
--   * a step whose conditions rule it out is passed over (RestedXP: for
--     good; WoW-Pro: until the conditions change),
--   * a sticky step joins the active list and the walk goes on,
--   * the first ordinary step with something left to do is the main step
--     and ends the walk.
-- The result is Engine.view (what the tracker draws), Engine.nav (where
-- the arrow and the map pin go), Engine.marks (places only marked on the
-- maps) and Engine.quests (what to track).
local _, ns = ...

local State = ns.State
local Maps = ns.Maps
local Registry = ns.Registry

local Engine = { view = { blocks = {} }, quests = {}, arrivals = {} }
ns.Engine = Engine

local guide, steps, prog

local floor, min = math.floor, math.min

---------------------------------------------------------------------------
-- Element tests: is this part of a step done?
---------------------------------------------------------------------------
local function check(el, fn)
    local list = el.quests
    if not list then
        return fn(el.quest)
    end
    if el.all then
        for i = 1, #list do
            if not fn(list[i]) then
                return false
            end
        end
        return true
    end
    for i = 1, #list do
        if fn(list[i]) then
            return true
        end
    end
    return false
end

local function itemsDone(items)
    for i = 1, #items do
        if State.ItemCount(items[i][1]) < items[i][2] then
            return false
        end
    end
    return true
end

local function zoneTexts()
    return (GetZoneText() or ""):lower(), (GetSubZoneText() or ""):lower(), (GetMinimapZoneText() or ""):lower()
end

local function inArea(areaID)
    local name = areaID and C_Map.GetAreaInfo(areaID)
    if not name then
        return false
    end
    name = name:lower()
    local zone, sub, mini = zoneTexts()
    return name == zone or name == sub or name == mini
end

local tests = {}

-- A quest that is left out (State.Passed) counts as done in every step
-- that is about it.
local function acceptedOrPassed(quest)
    return State.Accepted(quest) or State.Passed(quest)
end

local function turnedInOrPassed(quest)
    return State.TurnedIn(quest) or State.Passed(quest)
end

function tests.accept(el)
    return check(el, acceptedOrPassed)
end

function tests.turnin(el)
    if check(el, turnedInOrPassed) then
        return true
    end
    return el.ifOnQuest and not check(el, State.OnQuest) or false
end

function tests.complete(el)
    local function one(quest)
        if State.Passed(quest) then
            return true
        end
        -- Objectives named (a part of a quest chain's work): the ones the
        -- quest log words so; the whole quest when it words none so.
        local objectives = el.objectives or (el.names and State.NamedObjectives(quest, el.names))
        if objectives then
            for i = 1, #objectives do
                if not State.ObjectiveDone(quest, objectives[i]) then
                    return false
                end
            end
            return true
        elseif el.objective then
            return State.ObjectiveDone(quest, el.objective, el.atLeast)
        end
        return State.TurnedIn(quest) or State.ReadyToTurnIn(quest) or State.Passed(quest)
    end
    if check(el, one) then
        return true
    end
    if el.items and itemsDone(el.items) then
        return true
    end
    return el.ifOnQuest and not check(el, State.OnQuest) or false
end

function tests.collect(el)
    if el.quest and turnedInOrPassed(el.quest) then
        return true
    end
    -- An item that starts a quest is gone once the quest is accepted, so
    -- having the quest counts as having collected it. The same goes for a
    -- quest whose objectives are all done. This is RXPGuides' own rule.
    if el.quest and ((el.forQuest and State.OnQuest(el.quest)) or State.ReadyToTurnIn(el.quest)) then
        return true
    end
    if el.items then
        return itemsDone(el.items)
    end
    return State.ItemCount(el.item) >= el.count
end

function tests.xp(el)
    return State.Reached(el.level, el.xp)
end

function tests.train(el)
    return State.KnowsSpell(el.spell) == el.known
end

function tests.skill(el)
    local rank = State.Skill(el.skill)
    if not rank then
        return false -- cannot be read on this client: left to the player
    end
    return (rank >= el.level) == not el.below
end

function tests.zone(el)
    return C_Map.GetBestMapForUnit("player") == el.map
end

function tests.area(el)
    return inArea(el.area)
end

function tests.place(el)
    local zone, sub, mini = zoneTexts()
    for _, name in pairs(el.names) do
        if name == zone or name == sub or name == mini then
            return true
        end
    end
    return false
end

function tests.abandon(el)
    return not State.OnQuest(el.quest)
end

function tests.destroy(el)
    return State.ItemCount(el.item) == 0
end

function tests.equip(el)
    return GetInventoryItemID("player", el.slot) == el.item
end

function tests.aura(el)
    return State.HasAura(el.spell) == el.want
end

---------------------------------------------------------------------------
-- Conditions: true means "leave this step out"
---------------------------------------------------------------------------
local conds = {}

local function anyQuest(list, fn)
    for i = 1, #list do
        if fn(list[i]) then
            return true
        end
    end
    return false
end

local function allQuests(list, fn)
    for i = 1, #list do
        if not fn(list[i]) then
            return false
        end
    end
    return true
end

function conds.xp(c)
    return State.Reached(c.level, c.xp) == not c.below
end

function conds.above(c)
    return UnitLevel("player") > c.level
end

function conds.belowLevel(c)
    return UnitLevel("player") < c.level
end

function conds.onQuest(c)
    return anyQuest(c.quests, State.OnQuest) ~= c.want
end

function conds.questReady(c)
    return State.ReadyToTurnIn(c.quest) ~= c.want
end

function conds.turnedIn(c)
    if c.want then
        return not anyQuest(c.quests, State.TurnedIn)
    end
    return allQuests(c.quests, State.TurnedIn)
end

function conds.inMap(c)
    local map = C_Map.GetBestMapForUnit("player")
    if not map then
        return false
    end
    local found = false
    for i = 1, #c.maps do
        found = found or c.maps[i] == map
    end
    return found == c.want
end

function conds.inArea(c)
    return inArea(c.area) == c.want
end

function conds.money(c)
    if GetMoney() >= c.copper then
        return c.more
    end
    return not c.more
end

function conds.items(c)
    local count = 0
    for i = 1, #c.items do
        count = count + State.ItemCount(c.items[i])
    end
    local ok = (c.eq and count == c.total)
        or (c.op == ">" and count > c.total)
        or (c.op == "<" and count < c.total)
        or (c.op == "" and not c.eq and count >= c.total)
    return not ok
end

function conds.equipped(c)
    return GetInventoryItemID("player", c.slot) == c.item
end

function conds.spell(c)
    return State.KnowsSpell(c.spell) == c.known
end

function conds.skill(c)
    local rank = State.Skill(c.skill)
    if not rank then
        return false
    end
    return (rank >= c.level) == not c.below
end

function conds.bound(c)
    local name = c.area and C_Map.GetAreaInfo(c.area)
    if not name then
        return false
    end
    return (name == GetBindLocation()) == c.want
end

function conds.cooldown(c)
    local left = State.CooldownLeft(c.what, c.id)
    if not left then
        return false
    end
    if c.less then
        return left < c.seconds
    end
    return left > c.seconds
end

function conds.aura(c)
    local has = State.HasAura(c.spell)
    if has == nil then
        return false
    end
    return has == c.want
end

function conds.itemStat(c)
    local stat
    if c.stat == "QUALITY" then
        stat = GetInventoryItemQuality and GetInventoryItemQuality("player", c.slot)
    else
        local link = GetInventoryItemLink("player", c.slot)
        if link and c.stat == "LEVEL" then
            stat = C_Item.GetDetailedItemLevelInfo and C_Item.GetDetailedItemLevelInfo(link)
        elseif link then
            local stats = C_Item.GetItemStats and C_Item.GetItemStats(link)
            stat = stats and stats[c.stat]
        end
    end
    if type(stat) ~= "number" or type(c.total) ~= "number" then
        return false
    end
    stat = floor(stat * 10 + 0.5) / 10
    local ok = (c.op == ">" and c.total < stat) or (c.op == "<" and c.total > stat) or (c.op == "" and c.total == stat)
    return not ok
end

-- WoW-Pro
function conds.allTurnedIn(c)
    return allQuests(c.quests, State.TurnedIn)
end

function conds.pre(c)
    if c.all then
        return not allQuests(c.quests, State.TurnedIn)
    end
    return not anyQuest(c.quests, State.TurnedIn)
end

local function available(quest)
    return not State.TurnedIn(quest) and not State.OnQuest(quest)
end

function conds.available(c)
    if c.all then
        return not allQuests(c.quests, available)
    end
    return not anyQuest(c.quests, available)
end

local function inLog(quest)
    if quest < 0 then
        return not State.OnQuest(-quest)
    end
    return State.OnQuest(quest)
end

function conds.active(c)
    if c.all then
        return not allQuests(c.quests, inLog)
    end
    return not anyQuest(c.quests, inLog)
end

function conds.lead(c)
    return anyQuest(c.quests, State.Accepted)
end

function conds.optional(c)
    if c.item then
        return State.ItemCount(c.item) == 0
    end
    if c.quests then
        return not anyQuest(c.quests, State.OnQuest)
    end
    return true
end

function conds.inZone(c)
    local zone, sub, mini = zoneTexts()
    local map = C_Map.GetBestMapForUnit("player")
    local found = false
    for i = 1, #c.zones do
        local z = c.zones[i]
        if z.name and (z.name == zone or z.name == sub or z.name == mini) then
            found = true
        elseif z.id and (z.id == map or inArea(z.id)) then
            found = true
        end
    end
    return found == c.want
end

function conds.taxi(c)
    return State.KnowsTaxi(c.name) == c.want
end

-- A RestedXP step "hearth to X" is written to drop out when the
-- hearthstone is set somewhere else. The guide binds it in an earlier
-- guide, so a character who joins later never gets home: the step goes, and
-- with it the only word that the next work is in X. For that character the
-- step stays, as a trip to X that ends on arrival. Returns the area of X.
--
-- A hearth step that does not say where the stone should be goes by the
-- steps before it that bind it (step.homes, set when the guide starts):
-- with the stone in none of those places, using it leads somewhere the
-- guide does not mean, so that step too is a trip, to the last of them.
local function detour(step)
    if not step or not guide or guide.format ~= "rxp" then
        return nil
    end
    if step.homes then
        local bound = GetBindLocation()
        for i = 1, #step.homes do
            if C_Map.GetAreaInfo(step.homes[i]) == bound then
                return nil
            end
        end
        local last = step.homes[#step.homes]
        return C_Map.GetAreaInfo(last) and last or nil
    end
    if not step.conds then
        return nil
    end
    if step.hearth == nil then
        step.hearth = false
        for _, el in ipairs(step.elements) do
            if el.kind == "latch" and el.on == "hearth" then
                step.hearth = true
            end
        end
    end
    if not step.hearth then
        return nil
    end
    for i = 1, #step.conds do
        local c = step.conds[i]
        if c.kind == "bound" and c.want == false and conds.bound(c) then
            return c.area
        end
    end
    return nil
end

-- The hearthstone a guide counts on from before it began: its first
-- hearth step comes before any step that binds the stone, and says where it
-- should be bound. Returns that step's index and the area, for RestedXP
-- guides that name the area; nil when the guide binds it itself first.
local function expectedBind()
    if guide.format ~= "rxp" then
        return nil
    end
    for index, step in ipairs(steps) do
        for _, el in ipairs(step.elements) do
            if el.kind == "latch" and el.on == "bind" then
                return nil
            elseif el.kind == "latch" and el.on == "hearth" then
                for _, c in ipairs(step.conds or {}) do
                    if c.kind == "bound" and c.want == false and c.area and C_Map.GetAreaInfo(c.area) then
                        return index, c.area
                    end
                end
                return nil
            end
        end
    end
    return nil
end

-- Gives every hearth step that does not say where the hearthstone should
-- be the places the guide has bound it before that step (step.homes).
local function markHomes()
    if guide.format ~= "rxp" then
        return
    end
    local homes = {}
    for _, step in ipairs(steps) do
        local binds, hearths, own, area = false, false, false, nil
        for _, el in ipairs(step.elements) do
            binds = binds or (el.kind == "latch" and el.on == "bind")
            hearths = hearths or (el.kind == "latch" and el.on == "hearth")
        end
        for _, c in ipairs(step.conds or {}) do
            if c.kind == "bound" and c.area then
                area = c.area
                own = own or c.want == false
            end
        end
        if hearths and not own and #homes > 0 then
            step.homes = { unpack(homes) }
        end
        if binds and area then
            homes[#homes + 1] = area
        end
    end
end

-- The zone a step is in, when that is not where the character is: its
-- name, for a line under the step. Nil when any of its places is on the
-- character's map, or on the zone a cave or building the character is in
-- belongs to.
local function elsewhere(step)
    local here = C_Map.GetBestMapForUnit("player")
    if not here or not step or not step.points then
        return nil
    end
    local function parent(map)
        local info = C_Map.GetMapInfo(map)
        -- A zone inside a zone (a city) is a place of its own.
        return info and info.mapType ~= 3 and info.parentMapID or nil
    end
    local other
    for _, p in ipairs(step.points) do
        if p.map and Maps.Resolve(p) then
            if p.map == here or parent(here) == p.map or parent(p.map) == here then
                return nil
            end
            other = other or p.map
        end
    end
    return other and Maps.Name(other) or nil
end

local function skipped(step)
    local list = step.conds
    if list then
        local trip = detour(step)
        for i = 1, #list do
            local c = list[i]
            local test = conds[c.kind]
            if test and test(c) then
                -- Bound elsewhere: no reason to drop the step, unless the
                -- character is there already.
                if not (trip and c.kind == "bound" and not inArea(trip)) then
                    return true
                end
            end
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Steps
---------------------------------------------------------------------------
local orphan -- below, with the pickups

local function elementDone(index, j, el)
    if el.kind == "latch" and el.on == "hearth" and index > 0 then
        -- The hearthstone does not go there: only arriving counts.
        local trip = detour(steps[index])
        if trip then
            return inArea(trip)
        end
    end
    if prog.latch[index * 100 + j] then
        return true
    end
    local test = tests[el.kind]
    if test and test(el) then
        return true
    end
    -- A quest that was never accepted cannot be handed in.
    return el.kind == "turnin" and index > 0 and orphan(index, el) or false
end

local function hasObjectives(step)
    for _, el in ipairs(step.elements) do
        if el.obj then
            return true
        end
    end
    return false
end

local function complete(index, step)
    for j, el in ipairs(step.elements) do
        if el.obj and not elementDone(index, j, el) then
            return false
        end
    end
    return true
end

-- A step that only takes the character somewhere.
local TRAVEL = { arrive = true, zone = true, area = true, place = true }

local function isTravel(step)
    if step.travel == nil then
        local any, travel = false, true
        for _, el in ipairs(step.elements) do
            if el.obj then
                any = true
                if not (TRAVEL[el.kind] or (el.kind == "latch" and (el.on == "fly" or el.on == "hearth"))) then
                    travel = false
                end
            end
        end
        step.travel = any and travel
    end
    return step.travel
end

-- Does the step name a place the arrow points at by itself (not a ",0"
-- place, an optional one, or a route that only leads somewhere)?
local function pointed(step)
    for _, p in ipairs(step.points or {}) do
        if not p.noArrow and not p.low and not p.route then
            return true
        end
    end
    return false
end

-- Is travel step `index` a trip to work that is finished already? It is
-- when the steps between it and the next trip all are; a trip that is
-- followed by another trip goes by what that one leads to.
local function pointless(index)
    local found = false
    for j = index + 1, #steps do
        local step = steps[j]
        if step.sticky or not hasObjectives(step) then
            -- rides along, or only talks: says nothing about the trip
        elseif isTravel(step) then
            if found then
                return true
            end
        elseif prog.done[j] or complete(j, step) then
            found = true
        elseif skipped(step) then
            -- RestedXP drops such a step for good. WoW-Pro may bring it
            -- back, so there it neither proves nor disproves the trip.
            found = found or guide.format == "rxp"
        else
            return false
        end
    end
    return found
end

local function markDone(index, quiet)
    if prog.done[index] then
        return
    end
    prog.done[index] = true
    if not quiet then
        local hist = prog.hist
        hist[#hist + 1] = index
        if #hist > 40 then
            table.remove(hist, 1)
        end
    end
end

local function parse(g)
    if g.format == "chain" then
        return ns.Chain.Steps(g)
    end
    if g.format == "rxp" then
        return ns.ParserRXP.Parse(g.text)
    end
    g.map = g.map or Maps.Find(g.zone)
    return ns.ParserWoWPro.Parse(g)
end

---------------------------------------------------------------------------
-- Pickups: a quest a step works on that the character never accepted
---------------------------------------------------------------------------
-- A guide may leave the accepting to another guide of its series (a Tauren
-- takes the first Crossroads quests at the end of the Mulgore guide), and
-- a step can be ticked off by hand. Either way the character can stand
-- before "kill these" without the quest. The pickup then comes first: a
-- step made from the step, in this guide or another of the series, that
-- accepts the quest.
--
-- A pickup shows in two places: at a step that works on the quest's
-- objectives, and earlier, whenever the character or the current step is
-- near the quest giver and steps still to come need the quest, so the
-- character is not sent back for it. A hand-in of a quest that was never
-- accepted is passed over once it is reached, unless its giver is right
-- there.
local NEAR = 250 -- yards between a step and a quest giver that count as "there"

-- The quest of an objective that cannot be worked on yet.
local function unaccepted(el)
    if el.kind ~= "complete" or el.ifOnQuest then
        return nil
    end
    local declined = prog.declined
    local function open(quest)
        return not (State.Accepted(quest) or State.Passed(quest) or (declined and declined[quest]))
            and State.CanAccept(quest)
    end
    if el.quests then
        for i = 1, #el.quests do
            if not open(el.quests[i]) then
                return nil
            end
        end
        return el.quests[1]
    end
    return el.quest and open(el.quest) and el.quest or nil
end

-- Adds the quests step `index` still needs accepted to `into` (a list that
-- is also a set). True when the step has nothing else left to do.
local function lacking(index, step, into)
    local any, only = false, true
    for j, el in ipairs(step.elements) do
        if el.obj and not elementDone(index, j, el) then
            local quest = unaccepted(el)
            if quest then
                any = true
                if not into[quest] then
                    into[quest] = true
                    into[#into + 1] = quest
                end
            else
                only = false
            end
        end
    end
    return any and only
end

-- Is the element an accept (or, with kind "turnin", a hand-in) of the quest?
local function about(el, kind, quest)
    if el.kind ~= kind then
        return false
    end
    if el.quest == quest then
        return true
    end
    for _, other in ipairs(el.quests or {}) do
        if other == quest then
            return true
        end
    end
    return false
end

-- Per guide: quest -> the step that accepts it, the step that hands it in,
-- and the (first) step that does its objectives.
local sources = {}

local function indexSources(list)
    local out = { accept = {}, turnin = {}, complete = {} }
    local function put(into, quest, step)
        if not into[quest] or (step.points and not into[quest].points) then
            into[quest] = step
        end
    end
    for _, step in ipairs(list) do
        for _, el in ipairs(step.elements) do
            local into = out[el.kind]
            if into then
                if el.quest then
                    put(into, el.quest, step)
                end
                for _, quest in ipairs(el.quests or {}) do
                    put(into, quest, step)
                end
            end
        end
    end
    return out
end

-- The step, in this guide or another of its series, that accepts
-- ("accept"), hands in ("turnin") or does the objectives of ("complete")
-- the quest.
local function source(kind, quest)
    local own = sources[guide.key]
    if not own then
        own = indexSources(steps)
        sources[guide.key] = own
    end
    if own[kind][quest] then
        return own[kind][quest]
    end
    for _, other in ipairs(Registry.list) do
        if other ~= guide and other.format == guide.format and other.group == guide.group then
            local known = sources[other.key]
            if not known then
                local ok, parsed = pcall(parse, other)
                known = ok and type(parsed) == "table" and indexSources(parsed) or { accept = {}, turnin = {}, complete = {} }
                sources[other.key] = known
            end
            if known[kind][quest] then
                return known[kind][quest]
            end
        end
    end
    return nil
end

local function giver(quest)
    return source("accept", quest)
end

-- A step of our own for one quest, made from the step that accepts it or
-- hands it in: where it is, who to talk to, what the guide says there, and
-- that one accept or hand-in.
local borrowed = { accept = {}, turnin = {}, complete = {} }
local OWN = { accept = "Accept *quest*", turnin = "Turn in *quest*" }

-- A borrowed step is about its one quest, so that quest's element counts
-- there even where the step it comes from only shows it (.disablecheckbox).
local function counted(el)
    if el.obj then
        return el
    end
    local copy = {}
    for k, v in pairs(el) do
        copy[k] = v
    end
    copy.obj = true
    return copy
end

local function borrow(kind, quest)
    local step = borrowed[kind][quest]
    if not step then
        step = { elements = {}, pickup = quest }
        local from = source(kind, quest)
        local own
        if from then
            step.points, step.loop, step.targets = from.points, from.loop, from.targets
            step.title, step.titleIsObjective = from.title, from.titleIsObjective
            for _, el in ipairs(from.elements) do
                if el.kind == "text" and not el.obj then
                    step.elements[#step.elements + 1] = el
                elseif not own and about(el, kind, quest) then
                    own = counted(el)
                end
            end
        end
        step.elements[#step.elements + 1] = own or { kind = kind, obj = true, quest = quest, text = OWN[kind] }
        borrowed[kind][quest] = step
    end
    return step
end

local function pickupStep(quest)
    return borrow("accept", quest)
end

-- A step of our own for the work of one quest, between its pickup and its
-- hand-in: made from the first step, in this guide or another of its
-- series, that does its objectives. Where that is, and every objective of
-- this quest it lists; what it says in words only when the step is about
-- this quest alone. With no such step: the quest's objectives as the log
-- has them, and no place.
local function workStep(quest)
    local step = borrowed.complete[quest]
    if not step then
        step = { elements = {}, pickup = quest }
        local from = source("complete", quest)
        if from then
            step.points, step.loop, step.targets = from.points, from.loop, from.targets
            local alone = true
            for _, el in ipairs(from.elements) do
                if el.obj and not about(el, "complete", quest) then
                    alone = false
                end
            end
            for _, el in ipairs(from.elements) do
                if about(el, "complete", quest) then
                    step.elements[#step.elements + 1] = counted(el)
                elseif alone and el.kind == "text" and not el.obj then
                    step.elements[#step.elements + 1] = el
                end
            end
        else
            step.elements[1] = { kind = "complete", obj = true, quest = quest }
        end
        borrowed.complete[quest] = step
    end
    return step
end

-- Is any point of the one step within NEAR yards of a point of the other?
local function near(a, b)
    if not (a and b and a.points and b.points) then
        return false
    end
    for _, p in ipairs(a.points) do
        if Maps.Resolve(p) then
            for _, q in ipairs(b.points) do
                if Maps.Resolve(q) and p.inst == q.inst then
                    local dx, dy = p.wx - q.wx, p.wy - q.wy
                    if dx * dx + dy * dy <= NEAR * NEAR then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Is the quest one a pickup can be shown for?
local function eligible(quest)
    return not (State.Accepted(quest) or State.Passed(quest) or prog.declined[quest]) and State.CanAccept(quest)
end

-- Where the character stands, in the form of a step with one point.
local here = { points = { { resolved = true } } }

local function standing()
    local inst, x, y = Maps.Player()
    if not inst then
        return nil -- in an instance, or the position is not known
    end
    local p = here.points[1]
    p.inst, p.wx, p.wy = inst, x, y
    return here
end

-- Could the quest be picked up from where the character or step `at` is?
local function offered(quest, at)
    if not eligible(quest) then
        return false
    end
    local from = giver(quest)
    return near(from, at) or near(from, standing())
end

-- Per quest: the steps of this guide that work on it or hand it in, and
-- the steps that accept it; `wantedList` has the quests in guide order.
-- Built once per start.
local wanted, wantedList

-- A hand-in of a quest that is not in the log and was never done, at a
-- step that is not near its giver: there is nothing to hand in.
function orphan(index, el)
    if el.quests then
        for i = 1, #el.quests do
            if State.Accepted(el.quests[i]) then
                return false
            end
        end
    elseif not el.quest or State.Accepted(el.quest) then
        return false
    end
    local quest = el.quests and el.quests[1] or el.quest
    -- A step of this guide that is still to accept it comes first.
    local w = wanted and wanted[quest]
    for _, at in ipairs(w and w.accepts or {}) do
        if not prog.done[at] and not skipped(steps[at]) then
            return false
        end
    end
    return not offered(quest, steps[index])
end

local function buildWanted()
    wanted, wantedList = {}, {}
    local function entry(quest)
        local w = wanted[quest]
        if not w then
            w = { uses = {}, accepts = {}, turnins = {} }
            wanted[quest] = w
            wantedList[#wantedList + 1] = quest
        end
        return w
    end
    for index, step in ipairs(steps) do
        for _, el in ipairs(step.elements) do
            local list = el.kind == "accept" and "accepts"
                or ((el.kind == "turnin" or el.kind == "complete") and el.obj and not el.ifOnQuest and "uses")
            if list then
                local function note(quest)
                    local w = entry(quest)
                    w[list][#w[list] + 1] = index
                    if el.kind == "turnin" then
                        w.turnins[#w.turnins + 1] = index
                    end
                end
                if el.quest then
                    note(el.quest)
                end
                for _, quest in ipairs(el.quests or {}) do
                    note(quest)
                end
            end
        end
    end
end

local function open(index)
    return not prog.done[index] and not skipped(steps[index])
end

-- Block ids: a pickup is minus its quest, a borrowed hand-in is that
-- minus HANDIN. prog.declined uses the same numbers, positive.
local HANDIN = 1000000
-- The block that says where the guide expects the hearthstone: id -BIND,
-- and BIND in prog.declined once it is ticked off.
local BIND = 2000000

local function anyOpen(list)
    for _, index in ipairs(list or {}) do
        if open(index) then
            return true
        end
    end
    return false
end

-- A quest that cannot be accepted yet: adds what has to happen first to
-- `accepts` (quests to pick up) and `handins` (quests in the log to hand
-- in), following the prerequisites back. Only what this guide has no step
-- of its own for: the rest it gets to by itself.
local function chain(quest, accepts, handins, depth)
    if depth > 4 then
        return
    end
    local need = State.Needs(quest)
    local first = {}
    for _, other in ipairs(need.all or {}) do
        if not State.TurnedIn(other) then
            first[#first + 1] = other
        end
    end
    if need.any then
        local done, pick = false, nil
        for _, other in ipairs(need.any) do
            done = done or State.TurnedIn(other)
            -- One of them is enough: the one in the log, else one a guide accepts.
            if State.OnQuest(other) then
                pick = other
            elseif not pick and giver(other) then
                pick = other
            end
        end
        if not done then
            first[#first + 1] = pick or need.any[1]
        end
    end
    for _, other in ipairs(first) do
        local w = wanted[other]
        if State.OnQuest(other) then
            if not (w and anyOpen(w.turnins)) and not prog.declined[HANDIN + other] then
                handins[#handins + 1] = other
            end
        elseif not (w and #w.accepts > 0) and not State.Passed(other) and not prog.declined[other] then
            if State.CanAccept(other) then
                accepts[#accepts + 1] = other
            else
                chain(other, accepts, handins, depth + 1)
            end
        end
    end
end

-- Adds to `into` the quests to pick up, and to `hand` the quests to hand
-- in, that steps still to come need and this guide has no step for (for
-- this character: another guide of the series has it), when the giver is
-- near step `at`, near the character, or near the giver of a quest that is
-- offered already: the whole village, not only the corner of it the step
-- happens to be at. A needed quest that cannot be accepted yet brings what
-- it needs first (chain). A quest the guide does have an accept step for
-- is left to that step, also when it was passed over.
local function passing(at, into, hand)
    local around = { at }
    around[#around + 1] = standing() -- nothing when the position is unknown
    for _, quest in ipairs(into) do
        around[#around + 1] = giver(quest)
    end
    local waiting, seen = {}, {}
    local function wait(kind, quest)
        local key = kind .. quest
        local list = kind == "accept" and into or hand
        local from = not seen[key] and not list[quest] and source(kind, quest)
        seen[key] = true
        if from and from.points then
            waiting[#waiting + 1] = { kind = kind, quest = quest, from = from, list = list }
        end
    end
    local accepts, handins = {}, {}
    for _, quest in ipairs(wantedList) do
        local w = wanted[quest]
        if not State.Accepted(quest) and not State.Passed(quest) and not prog.declined[quest] then
            if #w.accepts == 0 and anyOpen(w.uses) then
                if State.CanAccept(quest) then
                    accepts[#accepts + 1] = quest
                else
                    chain(quest, accepts, handins, 1)
                end
            elseif anyOpen(w.accepts) and not State.CanAccept(quest) then
                -- A step of the guide is to accept it, and what it needs first is missing.
                chain(quest, accepts, handins, 1)
            end
        end
    end
    for _, quest in ipairs(accepts) do
        wait("accept", quest)
    end
    for _, quest in ipairs(handins) do
        wait("turnin", quest)
    end
    local grew = true
    while grew do
        grew = false
        for n = #waiting, 1, -1 do
            local w = waiting[n]
            for _, place in ipairs(around) do
                if near(w.from, place) then
                    w.list[w.quest] = true
                    w.list[#w.list + 1] = w.quest
                    around[#around + 1] = w.from
                    table.remove(waiting, n)
                    grew = true
                    break
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- What the tracker shows
---------------------------------------------------------------------------
local LABELS = {
    accept = "New quest", turnin = "Turn in", collect = "Collect", arrive = "Travel",
    zone = "Travel", area = "Travel", place = "Travel", xp = "Level up", train = "Training",
    manual = "Guide", abandon = "Abandon quest", destroy = "Clean up", equip = "Equip", aura = "Buff",
    fly = "Flight master", fp = "Flight path", hearth = "Hearthstone", bind = "Innkeeper",
    vendor = "Vendor", trainer = "Trainer", stable = "Stable master", bank = "Bank",
    death = "Spirit healer", cast = "Cast", skill = "Skill",
}
local NAMED = { accept = true, turnin = true, fly = true, fp = true, bind = true, vendor = true,
    trainer = true, stable = true, bank = true, train = true }

local function questName(id)
    return State.QuestTitle(id) or ("quest " .. id)
end

local function firstQuest(el)
    if el.quests then
        for i = 1, #el.quests do
            if State.OnQuest(el.quests[i]) then
                return el.quests[i]
            end
        end
        return el.quests[1]
    end
    return el.quest
end

local function title(index, step)
    if step.title then
        return step.title
    end
    if index > 0 and detour(step) then
        return LABELS.area
    end
    for _, el in ipairs(step.elements) do
        if el.obj then
            local kind = el.kind == "latch" and (el.on:match("^cast") and "cast" or el.on) or el.kind
            if kind == "complete" then
                return questName(firstQuest(el))
            end
            local target = step.targets and step.targets[1]
            if target and NAMED[kind] then
                return (target:gsub("::%d+", ""))
            end
            return LABELS[kind] or "Guide"
        end
    end
    local target = step.targets and step.targets[1]
    if target then
        return (target:gsub("::%d+", ""))
    end
    return step.sticky and "On the way" or "Guide"
end

local DEFAULTS = {
    arrive = "Go to the marked location", zone = "Travel to the zone", area = "Travel to the area",
    manual = "Continue", destroy = "Destroy the item", equip = "Equip the item", aura = "Get the buff",
}

-- A quest objective as the game words it, without its count ("3/8 Feather"
-- or "Feather: 3/8" becomes "Feather").
local function withoutCount(text)
    local bare = text:gsub("^%s*%d+/%d+%s+", "")
    bare = bare:gsub("%s*:?%s*%d+/%d+%s*$", "")
    return bare ~= "" and bare or text
end

local function addLines(lines, index, j, el, step)
    local key = "e" .. j
    local done = el.obj and elementDone(index, j, el) or false
    local kind = el.kind
    local text = el.text
    local dynamic = false

    if kind == "latch" and el.on == "hearth" and index > 0 then
        local trip = detour(step)
        if trip then
            text = ("Travel to %s (your hearthstone is set elsewhere)"):format(C_Map.GetAreaInfo(trip))
        end
    end
    if kind == "turnin" and index > 0 and done and not tests.turnin(el) then
        return -- a hand-in of a quest that was never accepted: nothing to show
    end
    if kind == "accept" or kind == "turnin" or kind == "abandon" then
        if text and text:find("*quest*", 1, true) then
            local name = questName(firstQuest(el))
            text = text:gsub("%*quest%*", function() return name end)
        end
    elseif kind == "complete" then
        local quest = firstQuest(el)
        local objectives = State.Objectives(quest)
        if objectives and #objectives > 0 then
            local wanted = el.objectives or (el.objective and { el.objective })
                or (el.names and State.NamedObjectives(quest, el.names))
            local shownAny = false
            for n, o in ipairs(objectives) do
                local use = not wanted
                if wanted then
                    for _, w in ipairs(wanted) do
                        use = use or w == n
                    end
                end
                if use and o.text and o.text ~= "" then
                    -- The guide tracks the quests of its steps, so the count is
                    -- right below in the Quests section, kept current by the
                    -- game. It stays here when that section does not show it:
                    -- watching is off, or the guide sets a lower target, or
                    -- wants the list whole (a dungeon's: el.always).
                    local line = o.text
                    local plain = ns.db.watches and not el.atLeast and not el.always
                    if plain then
                        line = withoutCount(line)
                    end
                    -- `plain`: says nothing the Quests section does not (see buildBlock).
                    lines[#lines + 1] = { key = key .. "." .. n, text = line, done = done or o.finished or false, obj = el.obj, plain = plain or nil }
                    shownAny = true
                end
            end
            if shownAny then
                return
            end
        end
        text = el.fallback or text or questName(quest)
    elseif kind == "collect" then
        local items = el.items or { { el.item, el.count } }
        for n, item in ipairs(items) do
            local have = State.ItemCount(item[1])
            local name = State.ItemName(item[1]) or "item"
            local line = ("%d/%d %s"):format(min(have, item[2]), item[2], name)
            if text and n == 1 and not step.titleIsObjective then
                line = ("%s (%d/%d)"):format(text, min(have, item[2]), item[2])
            end
            lines[#lines + 1] = { key = key .. "." .. n, text = line, done = done or have >= item[2], obj = el.obj }
        end
        return
    elseif kind == "xp" then
        if not text then
            text = ("Reach level %d"):format(el.level)
            if el.xp and el.xp < 0 then
                text = ("Get within %d experience of level %d"):format(-el.xp, el.level)
            end
            dynamic = true
        end
    elseif kind == "skill" then
        if not text then
            text = ("Get %s %s %d"):format(el.skill, el.below and "below" or "to", el.level)
        end
    elseif kind == "train" then
        if not text then
            text = "Train " .. (State.SpellName(el.spell) or "the new ability")
        end
    end

    text = text or DEFAULTS[kind]
    if not text or text == "" then
        return
    end
    -- A WoW-Pro step is named after its objective; do not say it twice.
    if step.titleIsObjective and el.obj and not dynamic and kind ~= "text" then
        return
    end
    lines[#lines + 1] = { key = key, text = text, done = done, obj = el.obj }
end

local function buildBlock(index, isMain, step)
    step = step or steps[index]
    if step.hidden then
        return nil
    end
    local block = { id = index, main = isMain, lines = {}, title = title(index, step) }
    -- "Talk to Grull Hawkwind" under the header "Grull Hawkwind" says nothing.
    local echo = "talk to " .. block.title:lower()
    for j, el in ipairs(step.elements) do
        local plain = el.kind == "text" and el.text and ns.Text.Plain(el.text):lower():gsub("%.$", "")
        if plain ~= echo then
            addLines(block.lines, index, j, el, step)
        end
    end
    -- A step that says what to do in words needs no bare objective names
    -- under it: those, with their counts, are in the Quests section. A step
    -- without words keeps them, or it would be a title and nothing else.
    local worded = false
    for _, line in ipairs(block.lines) do
        if not line.obj and line.text and line.text ~= "" then
            worded = true
            break
        end
    end
    if worded then
        for i = #block.lines, 1, -1 do
            if block.lines[i].plain then
                table.remove(block.lines, i)
            end
        end
    end
    return block
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
local function emptyView(titleText, line)
    Engine.view = { blocks = { { id = 0, placeholder = true, title = titleText, lines = { { key = "e1", text = line } } } } }
    Engine.view.lead = Engine.view.blocks[1]
    Engine.shown = {}
    Engine.nav = nil
    Engine.marks = {}
    Engine.quests = {}
    Engine.arrivals = {}
    Engine.pickups = {}
    Engine.handins = {}
end

local refreshing = false

local INSTANCES = { party = true, raid = true, pvp = true, arena = true, scenario = true }

local function inInstance()
    if not IsInInstance then
        return false
    end
    local inside, kind = IsInInstance()
    return inside and INSTANCES[kind] or false
end

local refresh

-- A mistake in one guide step must not freeze the guide: report it once
-- and carry on at the next refresh.
local reported = {}
-- From a loading screen until the game has the quest log again: nothing is
-- judged, as a step ticked off by mistake stays ticked.
local loading = false

function Engine:Refresh()
    if refreshing or loading or not ns.char then
        return
    end
    -- Whether there are quests in the log, for the next loading screen.
    local _, quests = State.LogLoaded()
    if quests then
        ns.char.log = quests > 0
    end
    local ok, err = pcall(refresh)
    refreshing = false
    if not ok and not reported[err] then
        reported[err] = true
        ns.Print("problem in this guide step: " .. tostring(err))
    end
end

function refresh()
    if not guide then
        emptyView("Leveling guide", "Click to choose a guide")
        Engine.view.name = "Guide"
        Engine.signature = nil
        ns.Fire("Updated")
        return
    end
    -- Paused, by hand or by walking into a dungeon: the guide keeps its
    -- place and leaves the tracker, the quest watches, the arrow and the
    -- pin alone.
    local inside = inInstance()
    if not inside then
        Engine.override = nil
    end
    -- A quest chain goes into the dungeons its quests are in: it carries on.
    local why = ns.char.paused and "paused"
        or (inside and ns.db.pauseInDungeon and not Engine.override and guide.format ~= "chain" and "instance")
    if why then
        if Engine.signature ~= why then
            emptyView("Paused", why == "paused" and "Click to continue" or "Continues when you leave. Click to continue now")
            Engine.view.name = guide.name
            Engine.view.paused = true
            Engine.signature = why
            ns.Fire("Updated")
        end
        return
    end
    refreshing = true

    local done = prog.done
    local count = #steps
    local active = {}
    local main

    while prog.base <= count and done[prog.base] do
        prog.base = prog.base + 1
    end

    for index = prog.base, count do
        if not done[index] then
            local step = steps[index]
            if skipped(step) then
                if guide.format == "rxp" then
                    markDone(index, true)
                end
            elseif step.sticky then
                local finished
                if step.with then
                    finished = done[step.with] or (hasObjectives(step) and complete(index, step))
                elseif guide.format == "rxp" and step.completewith and not hasObjectives(step) then
                    finished = true
                else
                    finished = complete(index, step)
                end
                if finished then
                    markDone(index)
                else
                    active[#active + 1] = index
                end
            elseif complete(index, step) then
                markDone(index)
            elseif isTravel(step) and pointless(index) then
                markDone(index, true)
            else
                main = index
                break
            end
        end
    end

    -- Sticky steps that end together with a step that just finished.
    for n = #active, 1, -1 do
        local step = steps[active[n]]
        if step.with and done[step.with] then
            markDone(active[n])
            table.remove(active, n)
        end
    end
    while prog.base <= count and done[prog.base] do
        prog.base = prog.base + 1
    end

    -- A step may wait for a sticky step before it.
    local blocked = false
    if main then
        local need = steps[main].requires
        if need and need < main and not done[need] then
            for _, index in ipairs(active) do
                blocked = blocked or index == need
            end
        end
    end

    if not main and #active == 0 then
        return Engine:Finished()
    end

    local view = { blocks = {}, name = guide.name, step = main or count, count = count }
    local quests, arrivals = {}, {}
    -- In the guide's order: the steps to do on the way come before the
    -- main step they lead to.
    local shown = {}
    for _, index in ipairs(active) do
        shown[#shown + 1] = index
    end
    if main and not blocked then
        shown[#shown + 1] = main
    end

    -- Quests these steps work on that were never accepted: their pickups
    -- come before the step, and a step with nothing else to do waits for
    -- them. `order` keeps every step's place, also of one that waits;
    -- `owner` is the step a pickup is for.
    local lack = {}
    local order, owner, waits = {}, {}, {}
    for n, index in ipairs(shown) do
        order[n] = index
        local had = #lack
        if lacking(index, steps[index], lack) then
            waits[index] = true
        end
        for k = had + 1, #lack do
            owner[lack[k]] = index
        end
    end
    for n = #shown, 1, -1 do
        if waits[shown[n]] then
            table.remove(shown, n)
        end
    end
    -- And the quests later steps need whose giver the main step is near.
    -- With the quests in the log that have to be handed in on the way.
    local hand = {}
    if main then
        passing(steps[main], lack, hand)
    end
    table.sort(lack)
    table.sort(hand)

    -- The guide hearths to a place it never binds: say so up front, while
    -- there is time to set the stone there. Gone once it is bound there,
    -- ticked off, or the hearth step is behind us.
    local notice
    if Engine.bindArea and not done[Engine.bindStep] and not prog.declined[BIND] then
        local place = C_Map.GetAreaInfo(Engine.bindArea)
        if place and place ~= GetBindLocation() then
            notice = {
                id = -BIND, main = false, title = LABELS.hearth,
                lines = { { key = "e1", text = "This guide expects your hearthstone in " .. place, obj = true, done = false } },
            }
            view.blocks[#view.blocks + 1] = notice
        end
    end

    -- Where a pickup or hand-in is drawn: on top when it is right where
    -- the character stands, else directly above the step it is for (the
    -- main step, for what later steps need), so the list reads in the order
    -- things are done. `first` is the one "skip" goes by.
    local nav
    -- Places the shown steps only mark (",0": look out here), drawn on the
    -- maps; the arrow never goes to them.
    local marks = {}
    local spot = standing()
    local inOrder = {}
    for _, index in ipairs(order) do
        inOrder[index] = true
    end
    local top, above, after, first = {}, {}, {}, nil
    -- Says where a step is when that is another zone than the character's.
    local function locate(block, step)
        local zone = block and elsewhere(step)
        if zone then
            table.insert(block.lines, 1, { key = "where", text = "In " .. zone })
        end
    end
    local function place(block, step, at)
        first = first or block
        locate(block, step)
        local list = after
        if spot and near(step, spot) then
            list = top
        elseif at and inOrder[at] then
            above[at] = above[at] or {}
            list = above[at]
        end
        list[#list + 1] = block
    end
    for _, quest in ipairs(lack) do
        local step = pickupStep(quest)
        local block = buildBlock(-quest, false, step)
        place(block, step, owner[quest] or main)
        if step.points and not nav then
            nav = { points = step.points, loop = step.loop, step = -quest, title = block.title }
        end
    end
    for _, quest in ipairs(hand) do
        -- In the log but not done: its work first, the hand-in once it is ready.
        local step = State.ReadyToTurnIn(quest) and borrow("turnin", quest) or workStep(quest)
        local block = buildBlock(-(HANDIN + quest), false, step)
        place(block, step, main)
        quests[quest] = true
        if step.points and not nav then
            nav = { points = step.points, loop = step.loop, step = -(HANDIN + quest), title = block.title }
        end
    end
    local detour = nav ~= nil
    local led = false -- a trip on the way has the arrow
    for _, block in ipairs(top) do
        view.blocks[#view.blocks + 1] = block
    end
    -- The block that "skip" and the header glow go by: a pickup or hand-in
    -- on the way, else the main step, else whatever is drawn first. Never
    -- the hearthstone notice, which has its own tick box.
    view.lead = first

    for n, index in ipairs(order) do
        for _, block in ipairs(above[index] or {}) do
            view.blocks[#view.blocks + 1] = block
        end
        local step = steps[index]
        local block = not waits[index] and buildBlock(index, index == main) or nil
        if block then
            locate(block, step)
            view.blocks[#view.blocks + 1] = block
            for _, p in ipairs(step.points or {}) do
                if p.noArrow then
                    marks[#marks + 1] = p
                end
            end
            if index == main and not view.lead then
                view.lead = block
            end
        end
        if waits[index] then
            step = { elements = {} } -- waits for its pickup: nothing of its own counts yet
        end
        for j, el in ipairs(step.elements) do
            if el.kind == "turnin" or el.kind == "complete" or (el.kind == "collect" and el.quest) then
                if el.quests then
                    for _, quest in ipairs(el.quests) do
                        quests[quest] = true
                    end
                elseif el.quest then
                    quests[el.quest] = true
                end
            end
            if el.point and el.obj and not elementDone(index, j, el) then
                arrivals[#arrivals + 1] = { point = el.point, key = index * 100 + j }
            end
        end
        -- Where the arrow goes: the first step on the way that it can point
        -- at (a trip, or an NPC to talk to first), in the guide's order;
        -- else the main step; else whatever is on the way and has a place.
        -- A step whose places are all ",0" (look out for it while passing)
        -- does not lead: the arrow would have nowhere to point.
        if step.points and not detour and not led then
            local trip = index ~= main and (isTravel(step) or pointed(step))
            if trip or index == main or not nav then
                nav = { points = step.points, loop = step.loop, step = index, title = block and block.title or title(index, step) }
                led = trip
            end
        end
    end
    for _, block in ipairs(after) do
        view.blocks[#view.blocks + 1] = block
    end
    if #view.blocks == (notice and 1 or 0) then
        view.blocks[#view.blocks + 1] = { id = 0, title = "On the way", lines = { { key = "e1", text = "Follow the arrow" } } }
    end

    view.lead = view.lead or view.blocks[notice and 2 or 1] or view.blocks[1]

    Engine.view = view
    Engine.shown = shown
    Engine.nav = nav
    Engine.marks = marks
    Engine.quests = quests
    Engine.arrivals = arrivals
    Engine.pickups = lack
    Engine.handins = hand
    refreshing = false

    -- Tell the others only when something they show has changed.
    local parts = { view.name, view.step }
    for _, block in ipairs(view.blocks) do
        parts[#parts + 1] = block.id
        parts[#parts + 1] = block.title
        for _, line in ipairs(block.lines) do
            parts[#parts + 1] = line.done and "x" or "-"
            parts[#parts + 1] = line.text
        end
    end
    local sum = 0
    for quest in pairs(quests) do
        sum = sum + quest
    end
    parts[#parts + 1] = sum
    parts[#parts + 1] = nav and tostring(nav.points) or ""
    local signature = table.concat(parts, "\031")
    if signature ~= Engine.signature then
        Engine.signature = signature
        ns.Fire("Updated")
    end
end

function Engine:Finished()
    local finished = guide
    ns.Fire("Finished", finished)
    -- A quest chain done: back to the guide it was started from.
    if finished.key == "chain" and ns.Chain and ns.Chain.Finished() then
        return
    end
    local nextGuide = Registry.Next(finished)
    if nextGuide and ns.db.autoNext then
        ns.Print(("%s is done. Next: %s"):format(finished.name, nextGuide.name))
        C_Timer.After(0, function()
            Engine:Start(nextGuide.key, false, true)
        end)
        return
    end
    emptyView("Guide complete", nextGuide and ("Click for " .. nextGuide.name) or "Click to choose another")
    Engine.view.name = finished.name
    Engine.view.finished = true
    Engine.view.nextKey = nextGuide and nextGuide.key
    Engine.signature = nil
    ns.Fire("Updated")
end

local pending = false

function Engine:Queue()
    if pending then
        return
    end
    pending = true
    C_Timer.After(0.1, function()
        pending = false
        Engine:Refresh()
    end)
end

---------------------------------------------------------------------------
-- Starting and steering
---------------------------------------------------------------------------
-- On a first start, pass over everything before the first quest step that
-- is still open, so a character that is already under way lands in place.
-- With no quest step open it lands right after the guide's last quest
-- step: what closes a guide (the trip home, the hearthstone) has nothing to
-- do with quests and is judged step by step like any other.
local function fastForward()
    local last = 0
    for index, step in ipairs(steps) do
        for _, el in ipairs(step.elements) do
            local kind = el.kind
            if el.obj and (kind == "accept" or kind == "turnin" or kind == "complete") then
                last = index
                if not skipped(step) and not tests[kind](el) then
                    return index
                end
            end
        end
    end
    return last + 1
end

-- `follow`: the guide starts because the one before it has just finished.
-- The character is at its beginning, so nothing is passed over: its bank,
-- vendor and travel steps are for this character too.
function Engine:Start(key, restart, follow)
    local g = Registry.Get(key)
    if not g then
        return false
    end
    local ok, result = pcall(parse, g)
    if not ok or type(result) ~= "table" then
        ns.Print("could not read the guide " .. g.name .. ": " .. tostring(result))
        return false
    end
    guide, steps = g, result
    Engine.steps = steps
    -- A quest chain is the way to its quests: none of it is too low to do.
    State.keepAll = g.format == "chain"

    if ns.char.guide ~= key or restart then
        ns.char.paused = nil
    end
    ns.char.guide = key

    local signature = ("%s:%d:%s"):format(tostring(g.signature or 0), #steps, ns.db.group and "g" or "s")
    prog = ns.char.progress[key]
    if restart or not prog or prog.signature ~= signature then
        prog = { done = {}, latch = {}, hist = {}, declined = {}, base = 1, signature = signature }
        ns.char.progress[key] = prog
        local first = follow and 1 or fastForward()
        for index = 1, first - 1 do
            prog.done[index] = true
        end
        prog.base = first
    end
    prog.hist = prog.hist or {}
    prog.declined = prog.declined or {}
    borrowed = { accept = {}, turnin = {}, complete = {} }
    buildWanted()
    markHomes()
    Engine.bindStep, Engine.bindArea = expectedBind()
    Engine.guide = guide
    Engine:Refresh()
    return true
end

function Engine:Stop()
    guide, steps, prog = nil, nil, nil
    State.keepAll = nil
    Engine.guide = nil
    ns.char.guide = nil
    ns.char.paused = nil
    Engine:Refresh()
end

-- Set the guide aside for a dungeon or some questing with friends. What
-- was done meanwhile is seen when it continues.
--
-- Pausing and continuing redraw the tracker, the arrow and the map, so in
-- a fight they wait until it is over (the gate in Core.lua). Both use one
-- key: the last of the two asked for is the one that happens.
local function pause()
    if guide and not ns.char.paused then
        ns.char.paused = true
        Engine:Refresh()
    end
end

local function resume()
    if guide and Engine.view.paused then
        if not ns.char.paused then
            -- Paused by the dungeon: carry on in here until we leave.
            Engine.override = true
        end
        ns.char.paused = nil
        Engine:Refresh()
    end
end

function Engine:Pause()
    if not ns.AfterCombat("pause", pause) then
        ns.Print("pauses when the fight is over.")
    end
end

function Engine:Resume()
    if not ns.AfterCombat("pause", resume) then
        ns.Print("continues when the fight is over.")
    end
end

function Engine:Paused()
    return guide ~= nil and (ns.char.paused == true or Engine.view.paused == true)
end

-- Every quest a step that is still to come has to do with.
function Engine:RemainingQuests()
    local out = {}
    if not guide or Engine.view.finished then
        return out
    end
    for index = prog.base, #steps do
        if not prog.done[index] then
            for _, el in ipairs(steps[index].elements) do
                if el.quest then
                    out[math.abs(el.quest)] = true
                end
                for _, quest in ipairs(el.quests or {}) do
                    out[math.abs(quest)] = true
                end
            end
        end
    end
    return out
end

-- Do the current steps ask to accept ("accept") or hand in ("turnin")
-- this quest?
function Engine:Wants(kind, quest)
    if not guide or not quest or Engine.view.paused then
        return false
    end
    if kind == "accept" and Engine.pickups and Engine.pickups[quest] then
        return true
    end
    if kind == "turnin" and Engine.handins and Engine.handins[quest] then
        return true
    end
    for _, index in ipairs(Engine.shown or {}) do
        for _, el in ipairs(steps[index].elements) do
            if el.kind == kind then
                if el.quest == quest then
                    return true
                end
                for _, other in ipairs(el.quests or {}) do
                    if other == quest then
                        return true
                    end
                end
            end
        end
    end
    return false
end

function Engine:Current()
    return guide
end

-- Finish a step by hand (the check button on its block). On a pickup
-- (a negative number, the quest) it means: carry on without that quest.
function Engine:CompleteStep(index)
    if guide and index < 0 then
        prog.declined[-index] = true
        prog.hist[#prog.hist + 1] = index
        Engine:Refresh()
    elseif guide and steps[index] then
        markDone(index)
        Engine:Refresh()
    end
end

-- Every step of the guide, in order, for the step viewer: the block the
-- tracker would draw for it and where it stands ("current", "done",
-- "left out" for a step the guide passed over, "open" for what is to come).
function Engine:Outline()
    local list = {}
    if not guide then
        return list
    end
    local current = {}
    for _, index in ipairs(Engine.shown or {}) do
        current[index] = true
    end
    for index, step in ipairs(steps) do
        local block = buildBlock(index, false)
        if block then
            if current[index] then
                block.state = "current"
            elseif prog.done[index] then
                block.state = skipped(step) and "left out" or "done"
            else
                block.state = "open"
            end
            list[#list + 1] = block
        end
    end
    return list
end

-- Would step `index` stay open once it is reopened, or would the next
-- refresh finish it again? Asked with the step's own marks set aside; the
-- rules are those of Engine:Refresh.
local function staysOpen(index)
    local step = steps[index]
    if not step or step.hidden or skipped(step) then
        return false
    end
    local wasDone = prog.done[index]
    local kept = {}
    for j = 1, #step.elements do
        kept[j] = prog.latch[index * 100 + j]
        prog.latch[index * 100 + j] = nil
    end
    prog.done[index] = nil
    local open
    if step.sticky then
        if step.with then
            open = not (prog.done[step.with] or (hasObjectives(step) and complete(index, step)))
        elseif guide.format == "rxp" and step.completewith and not hasObjectives(step) then
            open = false
        else
            open = not complete(index, step)
        end
    else
        open = not complete(index, step) and not (isTravel(step) and pointless(index))
    end
    prog.done[index] = wasDone
    for j = 1, #step.elements do
        prog.latch[index * 100 + j] = kept[j]
    end
    return open
end

-- The step "Previous step" goes to: the last finished one that stays open,
-- and its place in the history. Steps that would close again at once (the
-- quest is handed in, the spell is known) are passed over.
local function backTarget()
    local hist = prog.hist
    for n = #hist, 1, -1 do
        local index = hist[n]
        if index < 0 then
            if prog.declined[-index] then
                return index, n
            end
        elseif staysOpen(index) then
            return index, n
        end
    end
    -- Nothing remembered that helps: the previous step in the guide.
    local index = (Engine.view and Engine.view.step or prog.base) - 1
    while index >= 1 and steps[index].hidden do
        index = index - 1
    end
    if index >= 1 and prog.done[index] and staysOpen(index) then
        return index
    end
end

function Engine:CanGoBack()
    return guide ~= nil and backTarget() ~= nil
end

-- Reopen the step that was finished last and stays open.
function Engine:Back()
    if not guide then
        return
    end
    local index, at = backTarget()
    if not index then
        return
    end
    if at then
        for n = #prog.hist, at, -1 do
            prog.hist[n] = nil
        end
    end
    if index < 0 then
        prog.declined[-index] = nil
        return Engine:Refresh()
    end
    prog.done[index] = nil
    for j = 1, #steps[index].elements do
        prog.latch[index * 100 + j] = nil
    end
    prog.base = min(prog.base, index)
    Engine:Refresh()
end

-- An element that waits for something to happen.
function Engine:LatchKey(key)
    if prog and not prog.latch[key] then
        prog.latch[key] = true
        Engine:Queue()
    end
end

function Engine:Latch(name)
    if not guide then
        return
    end
    local hit = false
    local function try(index)
        for j, el in ipairs(steps[index].elements) do
            if el.kind == "latch" and el.on == name and not prog.latch[index * 100 + j] then
                prog.latch[index * 100 + j] = true
                hit = true
            end
        end
    end
    for _, block in ipairs(Engine.view.blocks) do
        if block.id > 0 then
            try(block.id)
        end
    end
    if hit then
        Engine:Queue()
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function queue()
    Engine:Queue()
end

for _, event in ipairs({
    "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "BAG_UPDATE_DELAYED",
    "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED_INDOORS",
    "PLAYER_MONEY", "SPELLS_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "QUEST_DATA_LOAD_RESULT",
    "GET_ITEM_INFO_RECEIVED", "SKILL_LINES_CHANGED", "HEARTHSTONE_BOUND",
}) do
    ns.On(event, queue)
end

local function latcher(name)
    return function()
        Engine:Latch(name)
    end
end

ns.On("HEARTHSTONE_BOUND", latcher("bind"))
ns.On("MERCHANT_CLOSED", latcher("vendor"))
ns.On("TRAINER_CLOSED", latcher("trainer"))
ns.On("PET_STABLE_CLOSED", latcher("stable"))
ns.On("BANKFRAME_CLOSED", latcher("bank"))
ns.On("PLAYER_UNGHOST", latcher("death"))
ns.On("TAXIMAP_OPENED", latcher("fp"))
ns.On("UI_INFO_MESSAGE", function(_, _, message)
    if message == ERR_NEWTAXIPATH then
        Engine:Latch("fp")
    end
end)
ns.On("PLAYER_CONTROL_LOST", function()
    C_Timer.After(1, function()
        if UnitOnTaxi("player") then
            Engine:Latch("fly")
        end
    end)
end)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
    if unit ~= "player" or type(spellID) ~= "number" then
        return
    end
    if issecretvalue and issecretvalue(spellID) then
        return
    end
    if spellID == 8690 or spellID == 556 then
        Engine:Latch("hearth")
    end
    Engine:Latch("cast:" .. spellID)
end)

-- Cooldowns and buffs have no cheap event; look again now and then.
C_Timer.NewTicker(3, function()
    if guide and ns.Quiet() then
        Engine:Queue()
    end
end)

ns.Listen("Setting", function(key)
    if key == "group" and guide then
        Engine:Start(guide.key)
    elseif key == "skipLow" or key == "pauseInDungeon" then
        Engine:Queue()
    end
end)

-- How long an empty quest log is waited for, in seconds: long for a
-- character that had quests, short for one never looked at. One that had
-- none is not waited for.
local LOG_WAIT, LOG_WAIT_NEW = 60, 5
local LOG_POLL = 0.25
local loadedAt

local function begin()
    loading = false
    if not Engine.started then
        Engine.started = true
        if not (ns.char.guide and Engine:Start(ns.char.guide)) then
            ns.char.guide = nil
            Engine:Refresh()
        end
    else
        Engine:Queue()
    end
end

local function awaitLog()
    if not loading then
        return
    end
    local had = ns.char.log
    local wait = had and LOG_WAIT or had == nil and LOG_WAIT_NEW or 0
    if State.LogLoaded() or GetTime() - loadedAt >= wait then
        begin()
    else
        C_Timer.After(LOG_POLL, awaitLog)
    end
end

ns.On("PLAYER_LEAVING_WORLD", function()
    loading = true
end)
ns.On("PLAYER_ENTERING_WORLD", function()
    loading = true
    loadedAt = GetTime()
    awaitLog()
end)
