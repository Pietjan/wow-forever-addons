-- Offline checks for the Journal's Dungeons data on ForeverData's real data:
-- FD.Encounters and FD.Inside, and Dungeons/Loot.lua's instances, bosses
-- and drops, with how long a drops list works between two pauses.
--   lua5.1 scripts/foreverjournal-dungeons-test.lua
local failures, checks = 0, 0

local function check(name, ok, detail)
	checks = checks + 1
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

local function same(name, got, want)
	check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want)))
end

-- ForeverData, as the game loads it.
local fdns = {}
for _, file in ipairs({ "Data/Meta.lua", "Data/Items.lua", "Data/Npcs.lua", "Data/Objects.lua", "Data/Quests.lua", "Data/Zones.lua",
	"Data/Loot.lua", "Data/Spawns.lua", "Data/Levels.lua", "Core.lua" }) do
	assert(loadfile("addons/ForeverData/" .. file))("ForeverData", fdns)
end
local FD = ForeverData
check("contract", FD.RequireContract(1))

-- The Journal's file, with Work's pause timed.
local pauses, longest, last = 0, 0, os.clock()
local root = { Work = { Pause = function()
	local now = os.clock()
	longest = math.max(longest, now - last)
	pauses = pauses + 1
	last = now
end } }
assert(loadfile("addons/ForeverJournal/Dungeons/Loot.lua"))("ForeverJournal", root)
local D = root.Dungeons
check("ready", D.Ready())

local function names(list)
	local out = {}
	for i, e in ipairs(list) do out[i] = e.name end
	return table.concat(out, ", ")
end

-- Encounters, in the game's order -------------------------------------------------

local WC, BFD, SM, SCHOLO, BRD = 718, 719, 796, 2057, 1584
same("Wailing Caverns in the game's order", names(FD.Encounters(WC)),
	"Lady Anacondra, Lord Cobrahn, Kresh, Lord Pythas, Skum, Lord Serpentis, Verdan the Everliving, Mutanus the Devourer")
same("Blackfathom Deeps: the dungeon's, not Season of Discovery's", names(FD.Encounters(BFD)),
	"Ghamoo-ra, Lady Sarevess, Geilhast, Lorgus Jett, Old Serra'kis, Twilight Lord Kelris, Aku'mai")
for _, e in ipairs(FD.Encounters(BFD)) do
	for _, id in ipairs(e.npcs) do
		check("Blackfathom: " .. e.name .. " is a creature with loot (" .. id .. ")", FD.HasLoot("npc", id))
	end
end
local scholo = {}
for _, e in ipairs(FD.Encounters(SCHOLO)) do scholo[e.name] = e.npcs end
check("Kirtonos, by the start of his name", scholo.Kirtonos and #scholo.Kirtonos == 1 and FD.Npc(scholo.Kirtonos[1]).name == "Kirtonos the Herald")
check("Ras Frostwhisperer is Ras Frostwhisper", scholo["Ras Frostwhisperer"] and #scholo["Ras Frostwhisperer"] == 1
	and FD.Npc(scholo["Ras Frostwhisperer"][1]).name == "Ras Frostwhisper")
local seven
for _, e in ipairs(FD.Encounters(BRD)) do if e.name == "The Seven" then seven = e end end
check("a group encounter has no creature", seven and #seven.npcs == 0)

-- A wing's: its instance's whose creatures stand in it.
local wings = FD.Wings(SM)
same("Scarlet Monastery has four wings", #wings, 4)
local byWing = {}
for _, wing in ipairs(wings) do byWing[FD.Zone(wing).name] = names(FD.Encounters(wing)) end
same("Graveyard", byWing["Scarlet Monastery - Graveyard"], "Interrogator Vishas, Bloodmage Thalnos")
same("Library", byWing["Scarlet Monastery - Library"], "Houndmaster Loksey, Arcanist Doan")
same("Armory", byWing["Scarlet Monastery - Armory"], "Herod")
same("Cathedral", byWing["Scarlet Monastery - Cathedral"], "High Inquisitor Fairbanks, High Inquisitor Whitemane")

-- Instances -------------------------------------------------------------------------

local list = D.Instances()
local dungeons, raids = {}, {}
for _, r in ipairs(list) do
	if r.raid then raids[#raids + 1] = r else dungeons[#dungeons + 1] = r end
end
same("the lowest dungeon first", dungeons[1] and dungeons[1].name, "Ragefire Chasm")
local listed = {}
for _, r in ipairs(list) do listed[r.name] = r end
check("wings listed, not their whole", listed["Scarlet Monastery - Armory"] and not listed["Scarlet Monastery"]
	and listed["Lower Blackrock Spire"] and listed["Dire Maul - East"] and listed["Scarlet Monastery - Armory"].whole == "Scarlet Monastery")
same("raids: the open ones", names(raids), "Onyxia's Lair, Hyjal Summit, The Barrow Deeps")
for _, r in ipairs(list) do
	local prev = list[_ - 1]
	if prev and (prev.finder or prev.low) and (r.finder or r.low) then
		check("by the finder's level: " .. prev.name .. " before " .. r.name, (prev.finder or prev.low or 99) <= (r.finder or r.low or 99))
	end
end
check("near: Wailing Caverns at 20, not at 40", D.Near(listed["Wailing Caverns"], 20) and not D.Near(listed["Wailing Caverns"], 40))
io.write(("instances: %d dungeons and wings, %d raids\n"):format(#dungeons, #raids))

-- Where Search's pages link to (D.Index): made once, in one go, on the
-- first instance or creature page.
do
	local t0 = os.clock()
	local index = D.Index()
	local ms = (os.clock() - t0) * 1000
	local zones, npcs = 0, 0
	for _ in pairs(index.zone) do zones = zones + 1 end
	for _ in pairs(index.npc) do npcs = npcs + 1 end
	check("index: every listed instance", zones >= #list, zones)
	check("index: Scarlet Monastery shows a wing of it", listed["Scarlet Monastery - Armory"] and FD.Zone(index.zone[796]).parent == 796)
	check("index: Mutanus is a Wailing Caverns boss", index.npc[3654] and index.npc[3654].area == WC and index.npc[3654].boss == "Mutanus the Devourer",
		index.npc[3654] and index.npc[3654].boss)
	check("index: made once", D.Index() == index)
	io.write(("index: %d instances, %d creatures, %.1f ms\n"):format(zones, npcs, ms))
end

-- Bosses and drops -------------------------------------------------------------------

local bosses = D.Bosses(WC)
same("Wailing Caverns: 8 bosses and the others", #bosses, 9)
same("others last", bosses[9] and bosses[9].name, "Others in here")
local isBoss = {}
for i = 1, 8 do for _, id in ipairs(bosses[i].npcs) do isBoss[id] = true end end
local bossAmongOthers = false
for _, id in ipairs(bosses[9].npcs) do if isBoss[id] then bossAmongOthers = true end end
check("no boss among the others", not bossAmongOthers)

local mutanus = D.Drops(bosses[8])
check("Mutanus drops something", #mutanus > 0, #mutanus)
local bad
for _, e in ipairs(mutanus) do
	local item = FD.Item(e.id)
	if item.widespread or item.quality == 0 or not e.chance then bad = e.name end
end
check("no world drop, junk or unknown chance", bad == nil, bad)
for i = 2, #mutanus do
	check("most likely first", (mutanus[i - 1].chance or 0) >= (mutanus[i].chance or 0))
end
io.write(("Mutanus: %s\n"):format(names(mutanus)))

-- The biggest "others" list: work between two pauses.
local worst, worstName, worstMs, worstPause = 0, nil, 0, 0
for _, r in ipairs(list) do
	for _, b in ipairs(D.Bosses(r.area)) do
		pauses, longest, last = 0, 0, os.clock()
		local t0 = os.clock()
		local drops = D.Drops(b)
		local ms = (os.clock() - t0) * 1000
		if ms > worstMs then worst, worstName, worstMs = #drops, r.name .. " / " .. b.name, ms end
		worstPause = math.max(worstPause, longest * 1000)
	end
end
io.write(("drops: longest list %s (%d items) in %.1f ms; longest stretch between pauses %.1f ms\n"):format(worstName, worst, worstMs, worstPause))
check("no stretch between pauses over 4 ms", worstPause <= 4, ("%.1f ms"):format(worstPause))

io.write(("foreverjournal-dungeons: %d checks, %d failed\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
