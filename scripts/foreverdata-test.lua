-- Offline checks for ForeverData: loads the addon's files as the game
-- does (each chunk gets the addon's name and namespace), then calls its API.
--   lua5.1 scripts/foreverdata-test.lua            fixture data only
--   lua5.1 scripts/foreverdata-test.lua real       the generated Data/ too
local dir = "addons/ForeverData/"
local failures = 0

local function check(name, ok, detail)
	if not ok then
		failures = failures + 1
		print("FAIL " .. name .. (detail and (": " .. tostring(detail)) or ""))
	end
end

local function load(files, ns)
	for _, file in ipairs(files) do
		local chunk = assert(loadfile(dir .. file))
		chunk("ForeverData", ns)
	end
end

-- Loot and the drop index as the generator packs them (wow-forever-data's
-- pack.go), from the text they stand for: rows "item,method,chance,sample,
-- basis[,amount]" joined by ";", and refs "n2505,o1731".
local function b91(v, width)
	local out = ""
	for _ = 1, width do
		local d = v % 91
		v = (v - d) / 91
		out = string.char(d + (d > 56 and 36 or 35)) .. out
	end
	return out
end
local function widthOf(v)
	return v < 91 and 1 or v < 8281 and 2 or v < 753571 and 3 or 4
end
local function packedLoot(text)
	local order, groups = {}, {}
	for row in (text .. ";"):gmatch("(.-);") do
		local item, method, chance, sample, basis, amount = row:match("^(%d+),(%a),([%d.]*),(%d*),(%a),?(.*)$")
		item, sample = tonumber(item), tonumber(sample) or 0
		local value
		if chance ~= "" then
			value = sample > 0 and math.floor(tonumber(chance) / 100 * sample + 0.5) or math.floor(tonumber(chance) * 1000 + 0.5)
		end
		local low, high = amount:match("^(%d+)%-(%d+)$")
		if not low and amount ~= "" then low, high = amount, amount end
		local width, wide = value and widthOf(value) or 0, widthOf(item) > 3
		local key = table.concat({ method, basis, sample, width, low and "a" or "", wide and "w" or "" }, ":")
		if not groups[key] then
			groups[key] = { head = method .. basis .. b91(width + (low and 4 or 0) + (wide and 8 or 0), 1) .. b91(sample, 4), rows = {} }
			order[#order + 1] = key
		end
		local rows = groups[key].rows
		rows[#rows + 1] = b91(item, wide and 4 or 3) .. (value and b91(value, width) or "") .. (low and b91(tonumber(low), 2) .. b91(tonumber(high), 2) or "")
	end
	local out = {}
	for _, key in ipairs(order) do
		out[#out + 1] = groups[key].head .. b91(#groups[key].rows, 2) .. table.concat(groups[key].rows)
	end
	return table.concat(out)
end
local function packedRefs(text)
	local order, groups = {}, {}
	for kind, id in text:gmatch("(%a)(%d+)") do
		id = tonumber(id)
		local width = math.max(3, widthOf(id))
		local key = kind .. width
		if not groups[key] then
			groups[key] = { head = kind .. b91(width, 1), ids = {}, width = width }
			order[#order + 1] = key
		end
		groups[key].ids[#groups[key].ids + 1] = b91(id, width)
	end
	local out = {}
	for _, key in ipairs(order) do
		out[#out + 1] = groups[key].head .. b91(#groups[key].ids, 2) .. table.concat(groups[key].ids)
	end
	return table.concat(out)
end

-- A quest's line with only the fields given, of its 35: {[13] = "n1"}.
local function questLine(fields)
	local out = {}
	for i = 1, 35 do
		out[i] = fields[i] or ""
	end
	return table.concat(out, "|")
end

-- Fixture: the formats as `forever addon` writes them.
local function fixture()
	ForeverData = nil
	local ns = {
		meta = { contract = 1, layout = 2, sources = { client = "1.60.1.71037" } },
		items = { [8167] = "Turtle Scale|1|7|6|39|0|1", [288824] = "Arcanist Leggings|||||||0", [2589] = "Linen Cloth|1|7|5|5|0|1" },
		npcs = {
			[2505] = "Saltwater Snapjaw||49|50|0|nn", [54] = "Corina Steele|Weaponsmith|10|10|0|fh", [1] = "No Faction|||||--",
			-- A helper, and a creature whose model happens to be 1.
			[10902] = "Andorhal Tower One||1|1|0|ff||7804||1", [10903] = "Tower Guard||1|1|0|ff||1|",
		},
		objects = { [1731] = "Copper Vein|3" },
		quests = {
			[17] = "|42|||0", [92479] = "A Scribbled Letter|1|1|1",
			-- A slime; two miners that count as creature 15885; a ball and
			-- chain; a standing. Two of them worded otherwise than named.
			[273] = questLine({ [2] = "15", [13] = "n3928,n1379=15885,n2057=15885,o1721,f72:3000", [35] = "o1721:Rescue Drull, now: quick;n3928:Slimes" }),
		},
		places = {
			[62] = "e|||331:bamv|Scout through the Fargodeep Mine",
			[667] = "e|||45:8vmq|Defend Shakes O'Breen\nx||n3928,o113531||Use the cannon",
			[735] = "x|2||45:2s5k325u;2557:|",
		},
		zones = { [47] = "The Hinterlands|", [2257] = "Deeprun Tram|" },
		loot = {
			n = {
				-- The Snapjaw: skinned, dropped with amounts and counted,
				-- seen without a chance, a chance without a count.
				[2505] = packedLoot("2589,d,,,v;8167,d,0.679,6189,f,1-2;8167,k,50,4822,f;4306,d,25,,c;753571,d,1.616,6189,f"),
				-- Items 93 and 25212 are "#$%" and "&'(" packed; item 8466,
				-- "$%&", is in neither row, only across the two.
				[777] = packedLoot("93,d,,,v;25212,d,,,v"),
			},
			o = { [1731] = packedLoot("2770,c,100,,c,3") },
		},
		drops = { [8167] = packedRefs("n2505"), [2770] = packedRefs("o1731"), [8466] = packedRefs("n777"), [93] = packedRefs("n777,o7983211,a47") },
		listed = { [3913] = "n2530,o1586", [3713] = "n2397@h,n2381@a,o5" },
		spawns = { n = { [2505] = "47:kokm;2257:", [3928] = "331:aaaa;45:aaaabbbbcccc;2257:" } },
		-- A rider with two ways in one zone and one in another.
		paths = { [12864] = "331:lufgn4eeqacw;331:2s5k325u;17:0a0kb903" },
		vendors = { [4355] = "2399,1650,,1,6;256733,45,3402,," },
		trainers = { [2385] = "2399,197,10,,50" },
		recipes = { [10508] = "|165|8167|205|8167:12,2589:2", [10500] = "Scaly Thing|165|288924|180|8167:8", [10510] = "Enchant Turtle|333||205|8167:1", [10511] = "Aaa|333|||8167:3", [10512] = "|165|288824|150|2589:4,8167:1|5,6" },
		uses = { [8167] = "10508,10510,10500,10511", [2589] = "10508" },
		made = { [288824] = "10500,10512" },
	}
	load({ "Core.lua" }, ns)
	return ForeverData
end

local FD = fixture()
check("contract", FD.RequireContract(1) and not FD.RequireContract(2))

-- Data files of another version than Core.lua, as an install cut short
-- leaves them: loot and its index as text, as they were written before
-- they were packed, and no layout said. Nothing is read as if it fitted,
-- nothing breaks, and it is said once at login.
do
	local saved, told, login = ForeverData, {}, nil
	local realPrint = print
	function CreateFrame()
		return { RegisterEvent = function() end, SetScript = function(_, _, fn) login = fn end }
	end
	print = function(text) told[#told + 1] = text end
	ForeverData = nil
	local other = {
		meta = { contract = 1, sources = {} },
		items = { [8167] = "Turtle Scale|1|7|6|35|||" },
		npcs = { [2505] = "Saltwater Snapjaw||35|36|0|hh|||" },
		loot = { n = { [2505] = "8167,k,50.5,4822,f;8167,d,0.679,6189,f,1-2;2589,d,,,v", [3] = "", [4] = "df", [5] = "df$##%&$" .. "###" } },
		drops = { [8167] = "n2505", [1] = "n", [2] = "n$", [3] = "n&$%###" },
	}
	load({ "Core.lua" }, other)
	local old = ForeverData
	local ok, problem = pcall(function()
		assert(#old.Loot("npc", 2505) == 0, "text loot was read as rows")
		assert(#old.Loot("npc", 3) == 0 and #old.Loot("npc", 4) == 0 and #old.Loot("npc", 5) == 0, "a cut-off group gave rows")
		assert(#old.Drops(8167) == 0 and old.DropCount(8167) == 0, "a text drop index was read as refs")
		for item = 1, 3 do
			assert(#old.Drops(item) == 0 and old.DropCount(item) == 0, "a cut-off drop index gave refs")
		end
		assert(old.HasLoot("npc", 2505) == true and #old.Search("turtle") == 1)
	end)
	check("another layout: loot it cannot read is none, and nothing breaks", ok, problem)
	check("another layout: the contract is not met, so readers stand down", old.RequireContract(1) == false and old.meta.layout == nil)
	check("another layout: nothing said before login, once at login", #told == 0 and type(login) == "function")
	if login then login() end
	check("another layout: what to do is said", #told == 1 and told[1]:find("Install ForeverData again", 1, true) ~= nil, told[1])
	print, CreateFrame, ForeverData = realPrint, nil, saved
end
local it = FD.Item(8167)
check("item", it and it.name == "Turtle Scale" and it.quality == 1 and it.itemLevel == 39 and it.available)
check("item not available", FD.Item(288824).available == false and FD.Item(288824).quality == nil)
check("item cached", FD.Item(8167) == it)
check("unknown item", FD.Item(1) == nil)
local n = FD.Npc(54)
check("npc", n.name == "Corina Steele" and n.title == "Weaponsmith" and n.alliance == "friendly" and n.horde == "hostile" and n.rank == 0)
check("neutral npc", FD.Npc(2505).alliance == "neutral" and FD.Npc(2505).horde == "neutral" and FD.Npc(2505).title == nil)
check("npc without a faction", FD.Npc(1).alliance == nil and FD.Npc(1).horde == nil)
check("a helper creature is marked, others are not", FD.Npc(10902).helper == true and FD.Npc(10903).helper == false and FD.Npc(2505).helper == false
	and FD.Npc(10903).display == 1)
check("search leaves a helper out, not its neighbour", #FD.Search("andorhal") == 0 and #FD.Search("tower") == 1 and FD.Search("tower")[1].id == 10903)
check("quest without a name", FD.Quest(17).name == nil and FD.Quest(17).level == 42 and FD.Quest(17).new == false)
check("new quest", FD.Quest(92479).new)
local loot = FD.Loot("npc", 2505)
check("loot rows, the likeliest first", #loot == 5 and loot[1].method == "skinning" and loot[1].chance == 50 and loot[1].sample == 4822 and loot[1].basis == "forever"
	and loot[2].item == 4306 and loot[3].item == 753571 and loot[4].item == 8167 and loot[5].item == 2589, #loot)
check("loot counted in a sample: the chance to three decimals", loot[4].chance == 0.679 and loot[4].sample == 6189 and loot[3].chance == 1.616)
check("loot with a chance and no sample; an item of four digits", loot[2].chance == 25 and loot[2].sample == nil and loot[2].basis == "classic" and loot[3].item == 753571)
check("loot seen, no chance: last", loot[5].chance == nil and loot[5].basis == "seen" and loot[5].item == 2589 and loot[5].sample == nil)
check("loot amounts: none, a range", loot[1].low == nil and loot[1].high == nil and loot[4].low == 1 and loot[4].high == 2 and loot[5].high == nil)
check("loot amounts: always the same", FD.Loot("object", 1731)[1].low == 3 and FD.Loot("object", 1731)[1].high == 3)
check("no loot", #FD.Loot("npc", 54) == 0 and #FD.Loot("nope", 1) == 0)
local used = FD.UsedIn(8167)
check("used in: by skill, then name, unknown first", #used == 4 and used[1].name == "Aaa" and used[1].skill == nil and used[2].spell == 10500
	and used[3].spell == 10510 and used[4].spell == 10508, #used)
check("used in: a name of its own", used[2].name == "Scaly Thing" and used[2].item == 288924 and used[2].count == 8 and used[2].skill == 180 and used[2].skillLine == 165)
check("used in: the made item's name", used[4].name == "Turtle Scale" and used[4].item == 8167 and used[4].count == 12)
check("used in: an enchantment makes none", used[3].item == nil and used[3].name == "Enchant Turtle" and used[3].skillLine == 333)
check("used in: another reagent of it, none", FD.UsedIn(2589)[1].count == 2 and #FD.UsedIn(1) == 0)
local made = FD.CreatedBy(288824)
check("created by: lowest skill first, the item's name for a nameless recipe", #made == 2 and made[1].spell == 10512 and made[1].skill == 150
	and made[1].name == "Arcanist Leggings" and made[2].name == "Scaly Thing" and made[2].skillLine == 165, made[1] and made[1].name)
check("created by: reagents in order, patterns", made[1].reagents[1].item == 2589 and made[1].reagents[1].count == 4 and made[1].reagents[2].item == 8167
	and #made[1].patterns == 2 and made[1].patterns[2] == 6 and #made[2].patterns == 0)
check("created by: nothing", #FD.CreatedBy(8167) == 0)
local drops = FD.Drops(8167)
check("drops: each row of the item in a source's loot", #drops == 2 and drops[1].kind == "npc" and drops[1].id == 2505 and drops[1].chance == 0.679
	and drops[1].sample == 6189 and drops[1].method == "drop" and drops[2].chance == 50 and drops[2].method == "skinning", #drops)
check("drops amounts", drops[2].high == nil and drops[1].low == 1 and drops[1].high == 2 and FD.Drops(2770)[1].high == 3)
check("drops: an item's digits across two rows are no row of it", #FD.Drops(8466) == 0 and #FD.Drops(93) == 1 and FD.Drops(93)[1].basis == "seen"
	and #FD.Drops(25212) == 0)
check("drops: an item of four digits", #FD.Drops(753571) == 0 and FD.DropCount(93) == 3)
check("drops from an object", FD.Drops(2770)[1].kind == "object" and FD.Drops(2770)[1].basis == "classic")
check("drop count: without decoding, none for what nothing gives", FD.DropCount(8167) == 1 and FD.DropCount(3913) == 0 and FD.DropCount(nil) == 0)
local named = FD.Listed(3913)
check("listed: what a source names and no loot bears out", #named == 2 and named[1].kind == "npc" and named[1].id == 2530
	and named[2].kind == "object" and named[2].id == 1586)
check("listed: none for another item, shared", #FD.Listed(8167) == 0 and #FD.Listed(nil) == 0 and FD.Listed(3913) == named and #FD.Drops(3913) == 0)
local spices = FD.Listed(3713)
check("listed: one side's only, and either's", #spices == 3 and spices[1].id == 2397 and spices[1].side == "horde" and spices[2].id == 2381
	and spices[2].side == "alliance" and spices[3].kind == "object" and spices[3].side == nil and named[1].side == nil, spices[1] and spices[1].side)
local sp = FD.Spawns("npc", 2505)
check("spawns", #sp == 2 and sp[1].zone == 47 and sp[1].x == 74.4 and sp[1].y == 74.2, sp[1] and (sp[1].x .. "," .. sp[1].y))
check("spawn without a map", sp[2].zone == 2257 and sp[2].x == nil)
local ways = FD.Paths(12864)
check("paths: a part a path, two in one zone", #ways == 3 and ways[1].zone == 331 and ways[2].zone == 331 and ways[3].zone == 17, #ways)
check("paths: the points in walking order", #ways[1].points == 3 and ways[1].points[1].x == 78.6 and ways[1].points[1].y == 55.6
	and ways[1].points[3].x == 94.6 and ways[1].points[3].y == 46.4 and #ways[2].points == 2 and ways[3].points[2].x == 40.5 and ways[3].points[2].y == 0.3)
check("paths: none for one that stands still, shared", #FD.Paths(2505) == 0 and #FD.Paths(nil) == 0 and FD.Paths(12864) == ways)
-- What a quest asks beyond its targets' names, and where else it sends one.
local asked = FD.Quest(273).objectives
check("objectives: a plain creature", #asked == 5 and asked[1].kind == "npc" and asked[1].id == 3928 and asked[1].credit == nil, #asked)
check("objectives: creatures that count as another", asked[2].id == 1379 and asked[2].credit == 15885 and asked[3].id == 2057 and asked[3].credit == 15885
	and asked[2].kind == "npc")
check("objectives: own wording, its commas and colons kept", asked[4].kind == "object" and asked[4].id == 1721 and asked[4].text == "Rescue Drull, now: quick"
	and asked[1].text == "Slimes", asked[4].text)
check("objectives: no wording for the others", asked[2].text == nil and asked[5].kind == "faction" and asked[5].standing == 3000 and asked[5].text == nil)
check("objectives: a quest without any", #FD.Quest(17).objectives == 0)
local places = FD.Places(62)
check("places: a spot that completes a quest", #places == 1 and places[1].kind == "explore" and places[1].text == "Scout through the Fargodeep Mine"
	and places[1].objective == nil and #places[1].things == 0 and #places[1].spots == 1
	and places[1].spots[1].zone == 331 and places[1].spots[1].x == 40.6 and places[1].spots[1].y == 82.3)
places = FD.Places(667)
check("places: a spot, then a step at things", #places == 2 and places[1].kind == "explore" and places[2].kind == "extra" and places[2].text == "Use the cannon"
	and #places[2].spots == 0 and #places[2].things == 2 and places[2].things[1].kind == "npc" and places[2].things[1].id == 3928
	and places[2].things[2].kind == "object" and places[2].things[2].id == 113531)
places = FD.Places(735)
check("places: a step's objective, spots in two zones, one without a map, no text", #places == 1 and places[1].objective == 2 and places[1].text == nil
	and #places[1].spots == 3 and places[1].spots[1].x == 10 and places[1].spots[2].y == 21 and places[1].spots[3].zone == 2557 and places[1].spots[3].x == nil)
check("places: none, and cached", #FD.Places(273) == 0 and #FD.Places(nil) == 0 and FD.Places(62) == FD.Places(62))
local stands = FD.ZonesOf("npc", 3928)
check("zones of: most spots first, then as packed", #stands == 3 and stands[1] == 45 and stands[2] == 331 and stands[3] == 2257, table.concat(stands, ","))
check("zones of: a zone without a map counts", FD.ZonesOf("npc", 2505)[1] == 47 and FD.ZonesOf("npc", 2505)[2] == 2257)
check("zones of: nothing known, and a kind that stands nowhere", #FD.ZonesOf("npc", 1) == 0 and #FD.ZonesOf("item", 8167) == 0 and #FD.ZonesOf("npc", nil) == 0)
local all = FD.IDs("item")
check("ids: every item once", (function()
	local copy = {}
	for i, id in ipairs(all) do copy[i] = id end
	table.sort(copy)
	return table.concat(copy, ",") == "2589,8167,288824"
end)(), table.concat(all, ","))
check("ids: other kinds, an unknown kind, shared", #FD.IDs("npc") == 5 and #FD.IDs("zone") == 2 and #FD.IDs("quest") == 3 and #FD.IDs("spell") == 0
	and #FD.IDs(nil) == 0 and FD.IDs("item") == all)
local v = FD.Vendors(4355)
check("vendors", #v == 2 and v[1].price == 1650 and v[1].stock == 1 and v[1].standing == 6 and v[1].currency == nil)
check("vendor in a currency", v[2].currency == 3402 and v[2].price == 45 and v[2].stock == nil)
check("trainers", FD.Trainers(2385)[1].skill == 10 and FD.Trainers(2385)[1].level == nil and FD.Trainers(2385)[1].cost == 50)
local hits = FD.Search("scale")
check("search", #hits == 1 and hits[1].kind == "item" and hits[1].id == 8167)
hits = FD.Search("LINEN")
check("search any case", #hits == 1 and hits[1].name == "Linen Cloth")
check("search: inside a word only from 3 letters", #FD.Search("ne") == 0 and #FD.Search("ine") > 0)
hits = FD.Search("", 3, nil, { filter = function() return true end })
check("search limit", #hits == 3)
check("search prefix first", FD.Search("s")[1].name:sub(1, 1):lower() == "s")
check("search: a typo", FD.Search("tutrle")[1] and FD.Search("tutrle")[1].name == "Turtle Scale")
check("search: letters in order", FD.Search("trtl scl")[1] and FD.Search("trtl scl")[1].name == "Turtle Scale")
check("search: every word must match", #FD.Search("turtle cloth") == 0 and #FD.Search("lnen clth") == 1)
check("search: a word start beats the inside", (function()
	local r = FD.Search("scal")
	return r[1] and r[1].name == "Turtle Scale"
end)())
check("search: a prefix beats a word start", FD.Search("salt")[1].name == "Saltwater Snapjaw" and FD.Search("snap")[1].name == "Saltwater Snapjaw")
local function ids(rows)
	local out = {}
	for _, r in ipairs(rows) do out[#out + 1] = r.kind .. r.id end
	table.sort(out)
	return table.concat(out, " ")
end
check("filter: quality keeps items of at least it", ids(FD.Search("", nil, nil, { quality = 1 })) == "item2589 item8167", ids(FD.Search("", nil, nil, { quality = 1 })))
check("filter: quality leaves other kinds out", ids(FD.Search("saltwater", nil, nil, { quality = 0 })) == "")
check("filter: level, items by required level (none is 0)", ids(FD.Search("", nil, { "item" }, { level = { 0, 0 } })) == "item2589 item288824 item8167")
check("filter: level, creatures by range", ids(FD.Search("", nil, nil, { level = { 50, 55 } })) == "npc2505", ids(FD.Search("", nil, nil, { level = { 50, 55 } })))
check("filter: level, quests by level", ids(FD.Search("", nil, { "quest" }, { level = { 1, 1 } })) == "quest92479")
check("filter: zone keeps what stands there and what it gives", ids(FD.Search("", nil, nil, { zone = 47 })) == "item8167 npc2505"
	and ids(FD.Search("", nil, nil, { zone = 12 })) == "", ids(FD.Search("", nil, nil, { zone = 47 })))
check("filter: a function", ids(FD.Search("", nil, nil, { filter = function(kind) return kind == "zone" end })) == "zone2257 zone47",
	ids(FD.Search("", nil, nil, { filter = function(kind) return kind == "zone" end })))
check("filter: no text and no filter finds nothing", #FD.Search("") == 0)
FD = fixture()
check("distinct: one row a kind and name", (function()
	local ns2 = { meta = { contract = 1 }, objects = { [1] = "Fire|8", [2] = "Fire|8", [3] = "Fire|8", [4] = "Torch|8" } }
	ForeverData = nil
	load({ "Core.lua" }, ns2)
	local r = ForeverData.Search("", 2, nil, { distinct = true, filter = function() return true end })
	local ok = #r == 2 and r[1].name == "Fire" and #r[1].ids == 3 and r[2].name == "Torch"
	ForeverData = FD
	return ok
end)())
check("search by kind", #FD.Search("copper", nil, { "npc" }) == 0 and #FD.Search("copper", nil, { "object" }) == 1)

if arg[1] == "real" then
	ForeverData = nil
	local ns = {}
	collectgarbage("collect")
	local before, start = collectgarbage("count"), os.clock()
	load({ "Data/Meta.lua", "Data/Items.lua", "Data/Npcs.lua", "Data/Objects.lua", "Data/Quests.lua", "Data/Zones.lua",
		"Data/Loot.lua", "Data/Spawns.lua", "Data/Vendors.lua", "Data/Trainers.lua", "Core.lua" }, ns)
	collectgarbage("collect")
	print(string.format("real data: loaded in %.2f s, %.1f MB in memory", os.clock() - start, (collectgarbage("count") - before) / 1024))
	FD = ForeverData
	check("real contract", FD.RequireContract(1))
	check("real Turtle Scale", FD.Item(8167).name == "Turtle Scale")
	local best
	for _, d in ipairs(FD.Drops(8167)) do
		if d.kind == "npc" and d.id == 2505 and d.method == "drop" then best = d end
	end
	check("real Snapjaw drop", best and best.chance == 0.679 and best.sample == 6189 and best.basis == "forever", best and best.chance)
	start = os.clock()
	local found = FD.Search("copper")
	print(string.format("first search: %.2f s, %d hits, first %s %s", os.clock() - start, #found, found[1] and found[1].kind, found[1] and found[1].name))
	start = os.clock()
	FD.Search("turtle")
	print(string.format("next search: %.3f s", os.clock() - start))
	check("real spawns", #FD.Spawns("npc", 2505) > 10)
	-- The Warsong Outrider rides the road to Azshara and back up it; the
	-- Scout stands still. Each stretch of the road is there once: the round
	-- is some 38 long (in percent of the map), the road half of that.
	local road = FD.Paths(12864)
	local long, onRoad = 0, true
	for _, stretch in ipairs(road) do
		onRoad = onRoad and stretch.zone == 331
		for i, p in ipairs(stretch.points) do
			onRoad = onRoad and p.x > 78 and p.x < 95 and p.y > 46 and p.y < 56
			if i > 1 then
				local q = stretch.points[i - 1]
				long = long + math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2)
			end
		end
	end
	check("real path: the Outrider's road, each stretch of it once", #road == 2 and onRoad and long > 18 and long < 21, #road .. " stretches, " .. long .. " long")
	check("real path: none for the Scout", #FD.Paths(12862) == 0 and #FD.Spawns("npc", 12862) == 1)
	-- What the import could not place before: Mistress Natalia Mar'alith and
	-- the crystal beside her stand a little south of where Silithus's map
	-- ends, and are put on its edge.
	local natalia, crystal = FD.Spawns("npc", 15215), FD.Spawns("object", 180453)
	check("real spots just off a zone's map: on its edge", #natalia >= 1 and natalia[1].zone == 1377 and natalia[1].y == 100 and #crystal == 1
		and crystal[1].zone == 1377 and crystal[1].y == 100, natalia[1] and natalia[1].y)
	-- CMaNGOS's ways for creatures QuestieDB has none for, and no chance
	-- above a hundred in any loot.
	local walkers, most = 0, 0
	for _, id in ipairs(FD.IDs("npc")) do
		if #FD.Paths(id) > 0 then walkers = walkers + 1 end
		for _, row in ipairs(FD.Loot("npc", id)) do
			if row.chance and row.chance > most then most = row.chance end
		end
	end
	check("real paths: of over a thousand creatures", walkers > 1000, walkers)
	check("real loot: no chance above a hundred", most == 100, most)
	-- A quest's starters by side: Theldurin the Lost (687).
	local theldurin = {}
	for _, ref in ipairs(FD.Quest(687).starts) do theldurin[ref.id] = ref.side or "both" end
	check("real sides: a quest started by one creature for each side", theldurin[2786] == "alliance" and theldurin[2787] == "horde")
	local handed = FD.Listed(16764)
	check("real hand-over: the Scout gives the Scout Update, and sells nothing", #handed == 1 and handed[1].kind == "npc" and handed[1].id == 12862
		and #FD.Vendors(16764) == 0 and FD.DropCount(16764) == 0, #handed)
	-- QuestieDB's places, wording and kill credit, as shipped: The Fargodeep
	-- Mine, Death From Below, The Rescue, Resupplying the Excavation.
	local mine = FD.Places(62)[1]
	check("real place: a mine to scout", mine and #FD.Places(62) == 1 and mine.kind == "explore" and mine.text == "Scout through the Fargodeep Mine"
		and #mine.spots == 1 and mine.spots[1].zone == 12 and mine.spots[1].x == 40.6 and mine.spots[1].y == 82.3, mine and mine.text)
	local defend, cannon = FD.Places(667)[1], FD.Places(667)[2]
	check("real place: someone to defend, then a cannon to use", defend and cannon and defend.kind == "explore" and defend.spots[1].zone == 45
		and cannon.kind == "extra" and cannon.text == "Use the cannon" and cannon.objective == nil
		and #cannon.things == 1 and cannon.things[1].kind == "object" and cannon.things[1].id == 113531 and FD.Object(113531).name == "Cannon")
	local placed, whole = 0, true
	for id in pairs(ns.places) do
		for _, place in ipairs(FD.Places(id)) do
			placed = placed + 1
			whole = whole and FD.Quest(id) ~= nil and (place.kind == "explore" or place.kind == "extra")
				and (place.text ~= nil or #place.things > 0 or #place.spots > 0)
			for _, thing in ipairs(place.things) do
				whole = whole and (thing.kind == "npc" and FD.Npc(thing.id) or thing.kind == "object" and FD.Object(thing.id)) ~= nil
			end
			for _, spot in ipairs(place.spots) do
				whole = whole and FD.Zone(spot.zone) ~= nil
			end
		end
	end
	check("real places: each of a quest, with something to it, its things and zones known", whole and placed > 200, placed)
	local drull, togthar = FD.Quest(498).objectives[1], FD.Quest(498).objectives[2]
	check("real objectives: their own wording", drull.kind == "object" and drull.id == 1721 and drull.text == "Rescue Drull"
		and togthar.id == 1722 and togthar.text == "Rescue Tog'thar", drull.text)
	local counted = {}
	for _, o in ipairs(FD.Quest(273).objectives) do counted[o.id] = o.credit end
	check("real objectives: two creatures count as a third, which is not shipped", counted[1379] == 15885 and counted[2057] == 15885 and FD.Npc(15885) == nil)
	-- A standing to reach: The Root of All Evil, exalted with Timbermaw Hold.
	local standing
	for _, o in ipairs(FD.Quest(8481).objectives) do
		if o.kind == "faction" then standing = o end
	end
	check("real objectives: a standing to reach", standing and standing.id == 576 and standing.standing == 42000
		and FD.Faction(576) == "Timbermaw Hold", standing and standing.standing)
	-- Saving Yenniku asks for a Filled Soul Gem: QuestieDB names Yenniku, on
	-- whom a Soul Gem is used; no loot of his has it.
	local yenniku, dropped = false, false
	for _, ref in ipairs(FD.Listed(3913)) do
		if ref.kind == "npc" and ref.id == 2530 then yenniku = true end
	end
	for _, d in ipairs(FD.Drops(3913)) do
		if d.kind == "npc" and d.id == 2530 then dropped = true end
	end
	check("real listed: Yenniku for the Filled Soul Gem, not as loot", yenniku and not dropped)
	local both = 0
	for item, s in pairs(ns.listed) do
		local given = {}
		for _, d in ipairs(FD.Drops(item)) do given[d.kind .. d.id] = true end
		for _, ref in ipairs(FD.Listed(item)) do
			if given[ref.kind .. ref.id] or not (ref.kind == "npc" and FD.Npc(ref.id) or ref.kind == "object" and FD.Object(ref.id)) then both = both + 1 end
		end
	end
	check("real listed: never what the loot has, always a thing known", both == 0, both)
	-- Silk Cloth: as many as FD.Drops has givers, each counted once.
	local silk, once = {}, 0
	for _, d in ipairs(FD.Drops(4306)) do
		if not silk[d.kind .. d.id] then silk[d.kind .. d.id] = true; once = once + 1 end
	end
	check("real drop count: every giver once", FD.DropCount(4306) == once and once > 500, FD.DropCount(4306) .. " " .. once)
	-- Helpers: Trigger Guse (14026) is in the data for its quest and not
	-- found by name; a boss nobody can target before its event still is.
	local function finds(query, id)
		for _, r in ipairs(FD.Search(query, 20, { "npc" })) do
			if r.id == id then return true end
		end
		return false
	end
	check("real helper: marked, and not found by name", FD.Npc(14026) and FD.Npc(14026).helper == true and not finds("trigger guse", 14026) and #FD.Spawns("npc", 14026) > 0)
	check("real: a boss with loot of its own is no helper and is found", FD.Npc(9816) and FD.Npc(9816).helper == false and finds("pyroguard emberseer", 9816))
	-- What only QuestieDB lists an object as holding is no loot: the Large
	-- Solid Chest's 1,379 items are gone, a quest's own object is listed.
	check("real: QuestieDB's chest list is no loot", not FD.HasLoot("object", 153462) and FD.Object(153462) == nil)
	local items = 0
	for _ in pairs(ns.items) do items = items + 1 end
	check("real ids: every item", #FD.IDs("item") == items and items > 20000, #FD.IDs("item"))
	check("real zones of: Kobold Vermin in Elwynn Forest", FD.ZonesOf("npc", 6)[1] == 12 and #FD.ZonesOf("npc", 6) == 1)
	check("real portrait model", FD.Npc(2505).display == 5027 and FD.Npc(11520).display == 7970, FD.Npc(2505).display)
	-- In steps, as ForeverSearch runs it: the same answer, in many steps.
	-- It yields after every so many names looked at, a typed word's search
	-- (the index is gone through 512 names at a time) as one by filter alone.
	local function inSteps(text, options)
		local steps = 0
		local co = coroutine.create(function() return FD.Search(text, 20, nil, options) end)
		local ok, stepped
		repeat
			ok, stepped = coroutine.resume(co)
			steps = steps + 1
		until coroutine.status(co) == "dead"
		options.yieldEvery = nil
		local whole = FD.Search(text, 20, nil, options)
		local same = ok and #stepped == #whole
		for i = 1, #whole do
			same = same and stepped[i].id == whole[i].id and stepped[i].kind == whole[i].kind
		end
		return same, steps
	end
	local same, steps = inSteps("tutrle scale", { yieldEvery = 3000 })
	check("real search in steps: a typo", same and steps > 10, steps)
	same, steps = inSteps("", { yieldEvery = 3000, quality = 4 })
	check("real search in steps: every name, by a filter alone", same and steps > 5, steps)

	-- Quests: who starts and ends them, what they ask, what they give.
	local q = FD.Quest(7)
	check("quest: side", q.side == "alliance", q.side)
	check("quest: starts and ends at Marshal McBride", q.starts[1].kind == "npc" and q.starts[1].id == 197 and q.ends[1].id == 197)
	check("quest: kill Kobold Vermin", q.objectives[1].kind == "npc" and q.objectives[1].id == 6)
	check("quest: reputation with Stormwind", q.reputation[1].faction == 72 and q.reputation[1].value == 100 and FD.Faction(72) == "Stormwind")
	check("quest: chain", q.requiresOne[1] == 783 and q.next == 15)
	check("quest: text", q.text and q.text:find("Kobold Vermin", 1, true) ~= nil, q.text)
	check("quest: started by an item", FD.Quest(2).starts[1].kind == "item" and FD.Quest(2).starts[1].id == 16305)
	check("quest: Horde", FD.Quest(2).side == "horde")
	local roles = {}
	for _, r in ipairs(FD.QuestsOf("npc", 197)) do roles[r.role .. r.quest] = true end
	check("quests of Marshal McBride", roles.start7 and roles.end7)
	roles = {}
	for _, r in ipairs(FD.QuestsOf("item", 16305)) do roles[r.role .. r.quest] = true end
	check("quests of Sharptalon's Claw", roles.start2)
	check("class names", FD.ClassName(1) == "Warrior" and FD.ClassName(11) == "Druid")
	check("profession names", FD.SkillName(164) == "Blacksmithing")
	local sells = {}
	for _, id in ipairs(FD.Sells(54)) do sells[id] = true end
	check("a vendor sells", next(sells) ~= nil)
	local subs = {}
	for _, z in ipairs(FD.Subzones(12)) do subs[z] = true end
	check("Elwynn's subzones: Northshire Valley, Northshire Abbey under it", subs[12] and subs[9] and subs[24])
	check("has loot", FD.HasLoot("npc", 2505) and not FD.HasLoot("npc", 197))
	local inElwynn = {}
	for _, r in ipairs(FD.Search("", 500, { "quest" }, { zone = { 12 } })) do inElwynn[r.id] = true end
	check("quests in a zone, its subzones' too", inElwynn[7] and inElwynn[5805], inElwynn[7])
end

check("instances: a dungeon, a zone; no raid, none open yet", FD.Zone(2677) == nil and FD.Zone(1581).instance == "dungeon"
	and FD.Zone(12).instance == nil)
do
	-- World drops: an item given everywhere, rarely, is no zone's loot.
	local data = {}
	for _, f in ipairs({ "Meta", "Items", "Npcs", "Objects", "Quests", "Zones", "Loot", "Spawns", "Vendors", "Trainers", "Levels", "Worth", "Recipes" }) do
		assert(loadfile("addons/ForeverData/Data/" .. f .. ".lua"))("ForeverData", data)
	end
	assert(loadfile("addons/ForeverData/Core.lua"))("ForeverData", data)
	local real = ForeverData
	local function inZone(name, zone)
		for _, r in ipairs(real.Search(name, 20, { "item" }, { zone = zone })) do
			if r.name == name then return true end
		end
		return false
	end
	check("widespread: Fiery War Axe is", real.Item(870).widespread == true and real.Item(16305).widespread ~= true)
	check("world drop: not Scarlet Monastery's loot", not inZone("Fiery War Axe", 796))
	check("world drop: its own set still is", inZone("Scarlet Chestpiece", 796))
	check("world drop: Silk Cloth, common there, still is", inZone("Silk Cloth", 796))
	check("world drop: a boss drop still is", inZone("Ravager", 796))
	-- Scarlet Monastery's wings: Graveyard, Library, Armory, Cathedral.
	local GRAVEYARD, LIBRARY, ARMORY, CATHEDRAL = 796001, 796002, 796003, 796004
	local function list(t) return table.concat(t, " ") end
	check("wings: the four", list(real.Wings(796)) == "796001 796002 796003 796004", list(real.Wings(796)))
	check("wings: none of a zone or another dungeon", #real.Wings(12) == 0 and #real.Wings(1581) == 0 and #real.Wings(ARMORY) == 0)
	check("wings: dungeons in the whole", real.Zone(ARMORY).instance == "dungeon" and real.Zone(ARMORY).parent == 796)
	local function stands(id)
		local t = {}
		for _, s in ipairs(real.Spawns("npc", id)) do t[#t + 1] = s.zone end
		return list(t)
	end
	for _, b in ipairs({
		{ 3983, "Vishas", GRAVEYARD }, { 4543, "Thalnos", GRAVEYARD }, { 3974, "Loksey", LIBRARY }, { 6487, "Doan", LIBRARY },
		{ 3975, "Herod", ARMORY }, { 4542, "Fairbanks", CATHEDRAL }, { 3976, "Mograine", CATHEDRAL }, { 3977, "Whitemane", CATHEDRAL },
		{ 6490, "Azshir, at no spot", GRAVEYARD }, { 6575, "Trainee, at no spot", ARMORY },
	}) do
		check("wings: " .. b[2], stands(b[1]) == tostring(b[3]), stands(b[1]))
	end
	-- Dire Maul's three and the Spire's two.
	local EAST, WEST, NORTH, LOWER, UPPER = 2557001, 2557002, 2557003, 1583001, 1583002
	check("wings: Dire Maul's, the Spire's", list(real.Wings(2557)) == "2557001 2557002 2557003" and list(real.Wings(1583)) == "1583001 1583002",
		list(real.Wings(2557)) .. " / " .. list(real.Wings(1583)))
	local bosses = { [EAST] = { 11490, 13280, 14327, 11492, 14354, 16097 }, [WEST] = { 11488, 11487, 11496, 11489, 11486, 14506 },
		[NORTH] = { 14326, 14322, 14321, 14323, 14325, 14324, 11501 }, [LOWER] = { 9196, 9236, 9237, 10596, 10584, 9736, 10268, 10220, 9568 },
		[UPPER] = { 9816, 10429, 10430, 10363, 16042 } }
	local placed, named = 0, {}
	for wing, ids in pairs(bosses) do
		for _, id in ipairs(ids) do
			local n = real.Npc(id)
			placed, named[id] = placed + 1, true
			check("wings: " .. tostring(n and n.name) .. ", a boss, in its wing", n and stands(id) == tostring(wing), stands(id))
		end
	end
	-- Every boss of the two is in the list above, so none is left in the whole.
	for _, whole in ipairs({ 2557, 1583 }) do
		for _, r in ipairs(real.Search("", 1000, { "npc" }, { zone = whole, filter = function(_, id) return real.Npc(id).boss == true end })) do
			check("wings: " .. r.name .. " (" .. r.id .. ") is in a wing", not (" " .. stands(r.id) .. " "):find(" " .. whole .. " ", 1, true), stands(r.id))
		end
	end
	check("wings: a Rookery Egg above", real.Spawns("object", 175124)[1].zone == UPPER and #real.Spawns("object", 175124) == 1)
	check("wings: one of two wings in both", stands(4295) == "796003 796004", stands(4295))
	check("wings: a boss drop in its wing only", inZone("Ravager", ARMORY) and not inZone("Ravager", LIBRARY))
	check("wings: a world drop not a wing's", not inZone("Fiery War Axe", ARMORY))
	check("wings: Silk Cloth, common there, is", inZone("Silk Cloth", ARMORY))
	local function questsIn(zone)
		local t = {}
		for _, r in ipairs(real.Search("", 50, { "quest" }, { zone = zone })) do t[#t + 1] = r.id end
		table.sort(t)
		return list(t)
	end
	check("wings: the whole has its quests", questsIn(796) == "1048 1049 1050 1051 1053 1113 1160 96800", questsIn(796))
	check("wings: Herod's quests in the Armory", (" " .. questsIn(ARMORY) .. " "):find(" 1048 ") and (" " .. questsIn(ARMORY) .. " "):find(" 1053 "), questsIn(ARMORY))
	check("wings: no Armory quest in a wing it has nothing in", not questsIn(GRAVEYARD):find("1048"), questsIn(GRAVEYARD))
	check("wings: Mythology of the Titans in the Library", questsIn(LIBRARY):find("1050") and not questsIn(ARMORY):find("1050"), questsIn(LIBRARY))
	check("wings: Vorrel's Revenge in the Graveyard", questsIn(GRAVEYARD):find("1051") ~= nil, questsIn(GRAVEYARD))
	-- Quests filed under the area outside, of the dungeon's or its map's name.
	check("outside: Razorfen Kraul has its six", questsIn(491) == "1101 1102 1109 1142 1144 1221", questsIn(491))
	check("outside: The Barrens keep them", (" " .. questsIn(1717) .. " "):find(" 1101 ") ~= nil, questsIn(1717))
	check("outside: the Sunken Temple's, by its map's name", questsIn(1477) == "1445 1446 1475 3373 3380 3446 3447 3528 8733", questsIn(1477))
	check("outside: with those filed inside", (" " .. questsIn(721) .. " "):find(" 2904 ") and (" " .. questsIn(721) .. " "):find(" 80324 "), questsIn(721))
	check("outside: one filed there is still of its zone", real.Quest(1101).zone == 1717)
	-- What a kill is worth, in the open world only.
	local kobold, boar = real.Worth(40), real.Worth(3098)
	check("worth: Kobold Miner, counted in Forever, items and coin", kobold and kobold.basis == "forever" and kobold.items > 5 and kobold.items < 60
		and kobold.coin > 2 and kobold.coin < 20, kobold and kobold.items .. " " .. kobold.coin)
	check("worth: a Mottled Boar, no coin", boar and boar.coin == 0 and boar.items > 0 and boar.basis == "classic_table", boar and boar.coin)
	check("worth: none for a dungeon's only (Scarlet Monk, a boss), an unknown one", real.Worth(4540) == nil and real.Worth(3975) == nil and real.Worth(1) == nil)
	local every, some = {}, 0
	for _, r in ipairs(real.Search("", 1000, { "npc" }, { zone = 796 })) do every[r.id] = true end
	local all = true
	for _, wing in ipairs(real.Wings(796)) do
		for _, r in ipairs(real.Search("", 1000, { "npc" }, { zone = wing })) do
			some = some + 1
			all = all and every[r.id] == true
		end
	end
	check("wings: the whole finds all a wing does", all and some > 40, some)
	local low, high = real.ZoneLevels(796)
	local gLow = real.ZoneLevels(GRAVEYARD)
	local _, cHigh = real.ZoneLevels(CATHEDRAL)
	check("wings: the whole's levels span its wings'", low and low >= gLow and low <= gLow + 3 and high <= cHigh,
		("%s-%s %s %s"):format(tostring(low), tostring(high), tostring(gLow), tostring(cHigh)))
end
-- The search lists built ahead, and placeholder names left out as the
-- generator marked them.
-- (Searches above built them already: here it only has to say so.)
local slices = 0
repeat
	slices = slices + 1
until ForeverData.PrepareSearch(0.002, os.clock) or slices > 10000
check("search prepared", ForeverData.PrepareSearch(0.002, os.clock) == true, slices)
check("placeholders not found", (function()
	for _, q in ipairs({ "UNUSED", "doodad", "PH" }) do
		for _, r in ipairs(ForeverData.Search(q, 30)) do
			if r.name:find("UNUSED") or r.name:find("^[Dd]oodad") or r.name:find("^%[") then return false end
		end
	end
	return true
end)())

-- Misspelled: names with a word one typo off, through the word index;
-- letters in order (Leatherworking for "leathr") only when there are none.
local function names(q, n)
	local out = {}
	for i, r in ipairs(ForeverData.Search(q, n or 30)) do out[i] = r.name end
	return out
end
local function has(list, name)
	for _, n in ipairs(list) do if n == name then return true end end
	return false
end
check("typo: rough arow is Rough Arrow", names("rough arow")[1] == "Rough Arrow", table.concat(names("rough arow", 3), "; "))
check("typo: linnen finds Linen Cloth", has(names("linnen", 3), "Linen Cloth"), table.concat(names("linnen", 3), "; "))
check("typo: no letters-in-order hits beside typo hits", has(names("leathr"), "Thick Leather") and not has(names("leathr"), "Leatherworking"))
check("letters in order when nothing else: trtl", #ForeverData.Search("trtl", 5) > 0)

-- Zone levels come with the data (Data/Levels.lua), worked out by the
-- generator as ForeverSearch did in game: The Deadmines 18-20.
local low, high, shipped = ForeverData.ZoneLevels(1581)
check("zone levels shipped", shipped == true and low == 18 and high == 20, tostring(low) .. "-" .. tostring(high))
-- The dungeon finder's level beside them (Data/Levels.lua's third field).
check("finder level of a dungeon with a range", ForeverData.FinderLevel(1581) == 16, tostring(ForeverData.FinderLevel(1581)))
-- The Hall of Thanes: too few creatures with a known level for a range. (Ruins
-- of Lordaeron was this example until the recorder saw its creatures' levels.)
local rLow, rHigh, rShipped = ForeverData.ZoneLevels(16919)
check("finder level only: no range", rLow == nil and rHigh == nil and rShipped == true and ForeverData.FinderLevel(16919) == 13,
	tostring(rLow) .. " " .. tostring(ForeverData.FinderLevel(16919)))
check("a whole the finder lists by its wings: its lowest wing's", ForeverData.FinderLevel(2557) == 54, tostring(ForeverData.FinderLevel(2557)))
check("no finder level for a zone", ForeverData.FinderLevel(40) == nil)

-- A word's 's aside, and a word not typed out yet: one typo off either.
local function quests(q)
	local out = {}
	for i, r in ipairs(ForeverData.Search(q, 30, { "quest" })) do out[i] = r.name end
	return out
end
local function list(q) return table.concat(quests(q), "; ") end
check("typo: rocknut is Rocknot's, only", list("rocknut") == "Rocknot's Ale", list("rocknut"))
check("typo: rocknu, half typed, is Rocknot's, only", list("rocknu") == "Rocknot's Ale", list("rocknu"))
check("typo: both words of a name, one half typed", list("rocknut al") == "Rocknot's Ale" and list("rocknu ale") == "Rocknot's Ale", list("rocknut al") .. " / " .. list("rocknu ale"))
local function items(q)
	local out = {}
	for i, r in ipairs(ForeverData.Search(q, 30, { "item" })) do out[i] = r.name end
	return out
end
check("typo: a short word's 's aside (adext, Adept's Cloak)", has(items("adext"), "Adept's Cloak"), table.concat(items("adext"), "; "))
check("typo: half typed under 6 letters is letters in order (ancbo)", has(items("ancbo"), "Ancestral Boots"), table.concat(items("ancbo"), "; "))
check("typo: a word after the same letters inside another (scaxp, Bloodscalp Scalp)", has(items("scaxp"), "Bloodscalp Scalp"), table.concat(items("scaxp"), "; "))
check("typo: a whole word one typo off comes before one that starts so", has(names("leathr"), "Thick Leather") and not has(names("leathr"), "Leatherworking"))

-- Quest chains (Chain.lua), on the real data with the walking routes (the
-- world's boxes the order measures by): ForeverData loaded whole, by its
-- .toc, as the game loads it.
do
	local function read(path)
		local f = assert(io.open(path))
		local text = f:read("*a")
		f:close()
		return text
	end
	ForeverData = nil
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
	check("chain: there", type(FD.Chain) == "function")
	local HORDE_PRIEST = { side = "horde", race = 5, class = 5 }
	local function with(extra)
		local o = {}
		for k, v in pairs(HORDE_PRIEST) do o[k] = v end
		for k, v in pairs(extra or {}) do o[k] = v end
		return o
	end
	local function set(list)
		local out = {}
		for _, id in ipairs(list) do out[id] = true end
		return function(id) return out[id] == true end
	end
	local function kinds(plan, quest)
		local out = {}
		for _, s in ipairs(plan.steps) do
			if s.quest == quest then out[#out + 1] = s.kind end
		end
		return table.concat(out, ",")
	end
	local function whys(plan)
		local out = {}
		for _, p in ipairs(plan.problems) do out[#out + 1] = p.quest .. ":" .. p.why end
		return table.concat(out, " ")
	end
	local function firstStep(plan) local s = plan.steps[1]; return s and (s.kind .. " " .. s.quest) or "none" end

	-- Krol'dok Stronghold's Tome of Twilight: 20 quests before it, all in
	-- Riverglades (seen in the data 2026-12-13).
	local TOME = 94972
	local plan = FD.Chain({ TOME }, with({ from = { map = 1454, x = 50, y = 50 } }))
	check("chain: Tome of Twilight's 21 quests", plan and #plan.quests == 21 and #plan.problems == 0,
		plan and (#plan.quests .. " quests; " .. whys(plan)))
	local at, ok, why = {}, true, nil
	for i, s in ipairs(plan.steps) do at[s.kind .. s.quest] = i end
	for _, quest in ipairs(plan.quests) do
		local q = FD.Quest(quest)
		local accept, turnin = at["accept" .. quest], at["turnin" .. quest]
		if not (accept and turnin and accept < turnin and (not at["work" .. quest] or (accept < at["work" .. quest] and at["work" .. quest] < turnin))) then
			ok, why = false, quest .. " takes, works and hands in out of turn"
		end
		for _, list in ipairs({ q.requiresAll, q.requiresOne }) do
			for _, before in ipairs(list) do
				if at["turnin" .. before] and accept and at["turnin" .. before] > accept then
					ok, why = false, quest .. " taken before " .. before .. " is handed in"
				end
			end
		end
	end
	check("chain: each quest after what it needs, taken, done, handed in in turn", ok, why)
	local placed = true
	for _, s in ipairs(plan.steps) do
		if s.kind ~= "work" and not (s.zone == 16591 and s.map == 2548 and s.x and s.y and s.thing) then placed = false end
	end
	check("chain: every giver and ender placed in Riverglades", placed)
	local last = plan.steps[#plan.steps]
	local tomeWork = plan.steps[at["work" .. TOME]]
	check("chain: ends handing in the target", last.kind == "turnin" and last.quest == TOME)
	check("chain: the Tome is got inside Krol'dok Stronghold", tomeWork.inside ~= nil and tomeWork.x == nil
		and FD.Zone(tomeWork.inside).name == "Krol'dok Stronghold", tomeWork.inside)
	check("chain: a step's spots are where it can be done", #tomeWork.spots > 0 and #tomeWork.spots <= 40)

	-- What the character has done and has in its log.
	local doneTen = {}
	for i = 1, 10 do doneTen[i] = plan.quests[i] end
	local rest = FD.Chain({ TOME }, with({ done = set(doneTen) }))
	check("chain: done quests are left out", #rest.quests == 11 and kinds(rest, doneTen[1]) == "", #rest.quests)
	local IT_IS_TIME = 95278
	local taken = FD.Chain({ TOME }, with({ taken = set({ IT_IS_TIME }) }))
	check("chain: a quest in the log needs nothing first, and is not taken again",
		#taken.quests == 2 and kinds(taken, IT_IS_TIME) == "turnin", #taken.quests .. " " .. kinds(taken, IT_IS_TIME))
	local handed = FD.Chain({ TOME }, with({ done = set({ TOME }) }))
	check("chain: a target handed in already", #handed.steps == 0 and whys(handed) == TOME .. ":done", whys(handed))

	-- Who the character is.
	local alliance = FD.Chain({ TOME }, with({ side = "Alliance" }))
	check("chain: the other side's quest", #alliance.steps == 0 and whys(alliance) == TOME .. ":side", whys(alliance))
	local warlocks = FD.Chain({ 9012 }, HORDE_PRIEST)
	check("chain: another class's quest (Saving the Best for Last, warlocks)", whys(warlocks) == "9012:class", whys(warlocks))
	-- Bodley's Unfortunate Fate needs one of 18 Anthion's Parting Words, one
	-- for each side and class: the Horde priest's.
	local bodley = FD.Chain({ 8960 }, HORDE_PRIEST)
	local parting
	for _, quest in ipairs(bodley.quests) do
		if FD.Quest(quest).name == "Anthion's Parting Words" then parting = parting and -1 or quest end
	end
	local pq = parting and parting > 0 and FD.Quest(parting)
	check("chain: of one-of quests, the one this character can take", pq and pq.side == "horde" and math.floor(pq.classes / 16) % 2 == 1,
		tostring(parting))
	local doneOther = FD.Chain({ 8960 }, with({ done = set({ 84190 }) }))
	check("chain: of one-of quests, one done is enough", kinds(doneOther, parting or 0) == "" and #doneOther.quests == 1,
		#doneOther.quests)

	-- An item that starts a quest: Sharptalon's Claw, from Sharptalon (after
	-- The Ashenvale Hunt, which QuestieDB has it need).
	local claw = FD.Chain({ 2 }, HORDE_PRIEST)
	local take = {}
	for _, s in ipairs(claw.steps) do
		if s.quest == 2 and s.kind == "accept" then take = s end
	end
	check("chain: a quest an item starts is taken where the item drops", take.kind == "accept" and take.item == 16305
		and take.thing and take.thing.kind == "npc" and FD.Npc(take.thing.id).name == "Sharptalon",
		take.thing and take.thing.id)

	-- The order goes by where the character stands: Vile Familiars
	-- (Durotar) or Tome of Twilight (Riverglades) first.
	local both = { TOME, 792 }
	local fromDurotar = FD.Chain(both, with({ from = { map = 1411, x = 52, y = 68 } }))
	local fromRiverglades = FD.Chain(both, with({ from = { map = 2548, x = 59, y = 45 } }))
	check("chain: from Durotar, Durotar's quest first", firstStep(fromDurotar) == "accept 792", firstStep(fromDurotar))
	check("chain: from Riverglades, Riverglades' first", firstStep(fromRiverglades) == "accept 93786", firstStep(fromRiverglades))

	-- Instances are gone into by their entrances (seen in the data
	-- 2026-12-13: the Drowned City's from QuestieDB, the Stockade's two
	-- from the client).
	local drowned = FD.Zone(16550).entrances
	check("entrances: the Drowned City's, in Stranglethorn", drowned and #drowned == 1 and drowned[1].map == 1434
		and drowned[1].x == 21.2 and drowned[1].y == 27.8)
	check("entrances: two", #(FD.Zone(717).entrances or {}) == 2)
	check("entrances: none for a zone", FD.Zone(12).entrances == nil)
	-- With a quest of each taken, the dungeon whose entrance is nearer to
	-- where one starts comes first: Krol'dok's in Riverglades, the Drowned
	-- City's in Stranglethorn.
	local IDOL = 96774
	local dungeons = { TOME, IDOL }
	local takenBoth = set(dungeons)
	local fromStv = FD.Chain(dungeons, with({ taken = takenBoth, from = { map = 1434, x = 25, y = 30 } }))
	local fromRivers = FD.Chain(dungeons, with({ taken = takenBoth, from = { map = 2548, x = 40, y = 40 } }))
	check("entrances: from Stranglethorn, the Drowned City first", firstStep(fromStv) == "work " .. IDOL, firstStep(fromStv))
	check("entrances: from Riverglades, Krol'dok first", firstStep(fromRivers) == "work " .. TOME, firstStep(fromRivers))
	-- The Drowned City's five Horde quests: everything that leads to them
	-- first, then all five inside in one go, then the hand-ins.
	local five = FD.Chain({ 95775, 95776, 95789, 95791, IDOL }, with({ from = { map = 1454, x = 50, y = 50 } }))
	local first, last, accepts, insideRun = nil, nil, 0, true
	for i, s in ipairs(five.steps) do
		if s.inside == 16550 then
			first, last = first or i, i
		end
	end
	for i, s in ipairs(five.steps) do
		if i > first and i < last and s.inside ~= 16550 then insideRun = false end
		if s.kind ~= "turnin" and i > last then insideRun = false end
		if s.kind == "accept" and i < first then accepts = accepts + 1 end
	end
	check("entrances: the Drowned City in one run", first and last - first == 4 and insideRun, first and (first .. "-" .. last))
	check("entrances: every quest taken before going in", accepts == #five.quests, accepts .. " of " .. #five.quests)

	-- The work comes in slices, and no list is no plan.
	local pauses = 0
	local many = {}
	for _, id in ipairs(FD.IDs("quest")) do
		local q = FD.Quest(id)
		if q and q.side == "horde" and (q.level or 0) >= 55 then many[#many + 1] = id end
	end
	table.sort(many)
	local start = os.clock()
	local big = FD.Chain(many, with({ pause = function() pauses = pauses + 1 end }))
	print(string.format("chain: %d targets, %d quests, %d steps in %.0f ms, %d pauses; Tome of Twilight's in %.1f ms",
		#many, #big.quests, #big.steps, (os.clock() - start) * 1000, pauses, (function()
			local t = os.clock()
			FD.Chain({ TOME }, HORDE_PRIEST)
			return (os.clock() - t) * 1000
		end)()))
	check("chain: paused while it works", pauses > 10, pauses)
	check("chain: no list, no plan", FD.Chain({}) == nil and FD.Chain(nil) == nil)
end

if failures > 0 then
	print(failures .. " failed")
	os.exit(1)
end
print("ok")
