-- Offline checks for the Journal's Search tab (UI/Search.lua), generated
-- from scripts/foreversearch-window-test.lua (2026-12-13): the game's
-- frames, textures, text, tooltip, timers and events stood in for, the
-- Journal's window (UI/Journal.lua) with Search, its data side and the
-- Dungeons data loaded on ForeverData's real data, Gold and Characters
-- stood in for by tabs that record what they are asked to show; driven as
-- a player would (open, type, hover, click, wait frames). It checks what
-- the tab does, not how it looks: sizes and art are only as the code asks.
--   lua5.1 scripts/foreverjournal-search-window-test.lua
local failures = 0
local function check(name, ok, detail)
	if not ok then
		failures = failures + 1
		io.write("FAIL " .. name .. (detail ~= nil and (": " .. tostring(detail)) or "") .. "\n")
	end
end

-- The game: widgets -------------------------------------------------------------
--
-- A widget keeps what is set on it and answers what is asked of it; a
-- method it does not know does nothing (the look: fonts, colours, layers).

local widgets = {}
local Widget = {}
local function NewWidget(kind, parent, name)
	local w = setmetatable({ kind = kind, parent = parent, shown = true, scripts = {}, points = {}, width = 0, height = 0, events = {} }, Widget)
	widgets[#widgets + 1] = w
	if name then
		_G[name] = w
	end
	return w
end
Widget.__index = function(_, key)
	local m = rawget(Widget, key)
	if m then
		return m
	end
	-- A method (Capitalised) it does not know does nothing; a field it
	-- does not have is nil.
	if type(key) == "string" and key:match("^%u") then
		return function() end
	end
	return nil
end
function Widget:SetScript(name, fn) self.scripts[name] = fn end
function Widget:GetScript(name) return self.scripts[name] end
function Widget:HookScript(name, fn)
	local before = self.scripts[name]
	self.scripts[name] = function(...)
		if before then before(...) end
		fn(...)
	end
end
function Widget:Run(name, ...)
	local fn = self.scripts[name]
	if fn then
		return fn(self, ...)
	end
end
function Widget:Show()
	if not self.shown then
		self.shown = true
		self:Run("OnShow")
	end
end
function Widget:Hide()
	if self.shown then
		self.shown = false
		self:Run("OnHide")
	end
end
function Widget:SetShown(v) if v then self:Show() else self:Hide() end end
function Widget:IsShown() return self.shown end
function Widget:IsVisible()
	local w = self
	while w do
		if not w.shown then return false end
		w = w.parent
	end
	return true
end
function Widget:GetParent() return self.parent end
function Widget:SetParent(p) self.parent = p end
function Widget:SetText(t) self.text = t end
function Widget:GetText() return self.text or "" end
function Widget:SetSize(w, h) self.width, self.height = w, h end
function Widget:SetWidth(w) self.width = w end
function Widget:SetHeight(h) self.height = h end
function Widget:GetWidth() return self.width end
function Widget:GetHeight() return self.height end
function Widget:SetPoint(...) self.points[#self.points + 1] = { ... } end
function Widget:ClearAllPoints() self.points = {} end
-- Text is 6 wide a character, as one sees it: codes and links nothing, an
-- icon one character.
local function Visible(text)
	text = text:gsub("|A.-|a", "#"):gsub("|T.-|t", "#"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", "")
	return (text:gsub("[\128-\191]", ""))
end
function Widget:GetStringWidth() return #Visible(self.text or "") * 6 end
function Widget:GetStringHeight() return 12 end
function Widget:GetContentHeight()
	local lines = 0
	for line in string.gmatch((self.text or "") .. "\n", "(.-)\n") do
		lines = lines + math.max(1, self.width > 0 and math.ceil(#Visible(line) * 6 / self.width) or 1)
	end
	return lines * 12
end
function Widget:CreateTexture() return NewWidget("Texture", self) end
function Widget:CreateFontString() return NewWidget("FontString", self) end
function Widget:CreateMaskTexture() return NewWidget("MaskTexture", self) end
function Widget:SetAtlas(name) self.atlas, self.file = name, nil end
function Widget:GetAtlas() return self.atlas end
function Widget:SetTexture(file) self.file, self.atlas = file, nil end
function Widget:SetTexCoord(...) self.coords = { ... } end
function Widget:AddMaskTexture(m)
	self.masks = self.masks or {}
	self.masks[#self.masks + 1] = m
end
function Widget:EnableMouse(on) self.mouse = on end
function Widget:SetTextColor(r, g, b) self.colour = { r, g, b } end
function Widget:IsMouseOver() return self.mouseOver == true end
function Widget:RegisterEvent(e) self.events[e] = true end
function Widget:UnregisterEvent(e) self.events[e] = nil end
function Widget:SetFocus() self.focus = true end
function Widget:ClearFocus() self.focus = false end

function Widget:HighlightText() end
function Widget:GetFrameLevel() return self.level or 1 end
function Widget:SetFrameLevel(l) self.level = l end
function Widget:SetCursorPosition() end
function CreateFrame(kind, name, parent, template)
	local w = NewWidget(kind, parent, name)
	w.template = template
	if template == "DefaultPanelTemplate" or template == "PortraitFrameTemplate" then
		w.TitleContainer = { TitleText = NewWidget("FontString", w) }
	end
	return w
end
-- The Journal's tabs (the game's PanelTemplates): which is selected.
function PanelTemplates_SetTab(frame, i) frame.selectedTab = i end
function PanelTemplates_TabResize() end
function PanelTemplates_SetNumTabs() end
function PanelTemplates_DisableTab() end
UIParent = NewWidget("Frame")

-- The tooltip: its owner, what it shows, whether it is shown.
GameTooltip = NewWidget("GameTooltip")
GameTooltip.shown = false
function GameTooltip:SetOwner(owner) self.owner, self.item, self.lines = owner, nil, {} end
function GameTooltip:GetOwner() return self.owner end
function GameTooltip:SetItemByID(id) self.item = id end
function GameTooltip:SetText(t) self.lines = { t } end
function GameTooltip:AddLine(t) self.lines[#self.lines + 1] = t end
function GameTooltip:Hide()
	self.shown = false
	self.owner = nil
end

-- Time, frames, timers and events.
local now = 100
function GetTime() return now end
function debugprofilestop() return os.clock() * 1000 end
local timers = {}
C_Timer = { After = function(seconds, fn) timers[#timers + 1] = { at = now + seconds, fn = fn } end }
local function Frames(n)
	for _ = 1, n or 1 do
		now = now + 1 / 60
		local due = {}
		for i = #timers, 1, -1 do
			if timers[i].at <= now then
				due[#due + 1] = table.remove(timers, i)
			end
		end
		for i = #due, 1, -1 do
			due[i].fn()
		end
		for _, w in ipairs(widgets) do
			if w.shown and w.scripts.OnUpdate then
				w.scripts.OnUpdate(w, 1 / 60)
			end
		end
	end
end
local function Fire(event, ...)
	for _, w in ipairs(widgets) do
		if w.events[event] and w.scripts.OnEvent then
			w.scripts.OnEvent(w, event, ...)
		end
	end
end

-- The rest of the game the window asks of.
local printed = {}
function print(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
	printed[#printed + 1] = table.concat(parts, " ")
end
function geterrorhandler() return function(e) error(e, 2) end end
function issecretvalue() return false end
SlashCmdList = {}
tinsert, tremove, wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
UISpecialFrames = {}
ITEM_QUALITY_COLORS = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, hex = "|cffffffff" } end })
GameFontNormal, GameFontNormalSmall, GameFontHighlightLarge, GameFontHighlightSmall, GameFontDisableLarge, GameFontDisableSmall = {}, {}, {}, {}, {}, {}
function UnitFactionGroup() return "Horde" end
function UnitLevel() return 12 end
function UnitSex() return 2 end
function UnitName() return "Tester" end
function UnitClass() return "Hunter" end
function UnitRace() return "Orc" end
function IsShiftKeyDown() return false end
function IsInInstance() return false, "none" end
function GetRealZoneText() return "Durotar" end
function SetPortraitTextureFromCreatureDisplayID() end
function BreakUpLargeNumbers(n)
	local s = tostring(n)
	while true do
		local k
		s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2")
		if k == 0 then return s end
	end
end
function CreateVector2D(x, y) return { x = x, y = y } end
-- Standing in Razor Hill, Durotar 53.0, 42.0; each game map its own
-- continent, 1000 yards across.
C_Map = {
	GetBestMapForUnit = function() return 1411 end,
	GetPlayerMapPosition = function() return { x = 0.53, y = 0.42 } end,
	GetWorldPosFromMapPos = function(map, v) return map, { x = v.x * 1000, y = v.y * 1000 } end,
}
-- Atlases the client has (the ones the window asks for); a -c60 name only
-- for Forever's own Skyborne art.
local function Atlas(name)
	local known = name:match("^UI%-HUD%-CoolDownManager%-") or name:match("^UI%-HUD%-UnitFrame%-SmallCircle%-")
		or (name:match("^classicon%-") and not name:match("%-c60$")) or name == "Calendar_Quest"
		or (name:match("^raceicon%-") and (not name:match("%-c60$") or name:match("skyborne")))
	if not known then
		return nil
	end
	return { file = "atlas/" .. name, leftTexCoord = 0.25, rightTexCoord = 0.5, topTexCoord = 0, bottomTexCoord = 0.25 }
end
C_Texture = { GetAtlasInfo = Atlas }
C_Item = {
	GetItemIconByID = function() return 134400 end,
	GetItemInfo = function(id) return "item " .. id end,
	RequestLoadItemDataByID = function() end,
}
-- An item's tooltip: its name, then a line, with a data instance to
-- redraw on.
C_TooltipInfo = {
	GetItemByID = function(id)
		return { dataInstanceID = 7000 + id, lines = { { leftText = "item " .. id, type = 22 }, { leftText = "Trade Goods", type = 0 } } }
	end,
}

-- The quests this character has turned in.
local questsDone = {}
C_QuestLog = { IsQuestFlaggedCompleted = function(id) return questsDone[id] == true end }

-- The game writes money with its coin icons.
function GetCoinTextureString(copper)
	return copper .. "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
end

-- Key bindings: the working set, how often it was saved, and combat.
local keys, saves, bindingSet, inCombat = {}, {}, 1, false
function GetCurrentBindingSet() return bindingSet end
function GetBindingAction(key) return keys[key] or "" end
function GetBindingKey(action)
	for key, a in pairs(keys) do if a == action then return key end end
end
function SetBinding(key, action)
	if inCombat then error("SetBinding in combat") end
	keys[key] = action
	return true
end
function SaveBindings(set) saves[#saves + 1] = set end
function InCombatLockdown() return inCombat end
function UnitGUID() return "Player-1-00000001" end

-- The addons ---------------------------------------------------------------------

local data = {}
for _, f in ipairs({ "Meta", "Items", "Npcs", "Objects", "Quests", "Zones", "Loot", "Spawns", "Vendors", "Trainers", "Levels", "Worth", "Recipes" }) do
	assert(loadfile("addons/ForeverData/Data/" .. f .. ".lua"))("ForeverData", data)
end
assert(loadfile("addons/ForeverData/Core.lua"))("ForeverData", data)
local root = { db = { window = {} } }
root.Work = { Stop = function() end, Pause = function() end, Busy = function() return false end }
assert(loadfile("addons/ForeverJournal/UI/Style.lua"))("ForeverJournal", root)
assert(loadfile("addons/ForeverJournal/UI/Table.lua"))("ForeverJournal", root)
assert(loadfile("addons/ForeverJournal/UI/Journal.lua"))("ForeverJournal", root)
assert(loadfile("addons/ForeverJournal/Search/Find.lua"))("ForeverJournal", root)
assert(loadfile("addons/ForeverJournal/Dungeons/Loot.lua"))("ForeverJournal", root)
assert(loadfile("addons/ForeverJournal/UI/Search.lua"))("ForeverJournal", root)
local ns = root.Search
-- The other tabs, standing in: what each was asked to show.
local asked = {}
root.Tab("gold", function(pane)
	root.goldPane = pane
	pane.SelectSub = function(key) asked[#asked + 1] = "gold " .. key end
	pane.ShowRecipe = function(id) asked[#asked + 1] = "recipe " .. id end
end)
root.Tab("dungeons", function(pane)
	root.dungeonsPane = pane
	pane.ShowInstance = function(area, boss) asked[#asked + 1] = "instance " .. area .. " " .. tostring(boss) end
end)
root.Tab("characters", function(pane)
	root.charactersPane = pane
	pane.ShowCharacter = function(name) asked[#asked + 1] = "character " .. name end
end)
-- Gold knows one recipe of yours: Tester's Bolt of Linen Cloth (2996).
root.Gold = { db = {}, MakersOf = function(id) return id == 2996 and { { id = 2963, who = "Tester" } } or nil end }
-- Core.lua's wiring, standing in: login, and items and tooltip data coming.
local core = CreateFrame("Frame")
core:RegisterEvent("GET_ITEM_INFO_RECEIVED")
core:RegisterEvent("TOOLTIP_DATA_UPDATE")
core:SetScript("OnEvent", function(_, event, arg) root.SearchItemData(event, arg) end)
root.SearchLogin()
Frames(200) -- the search lists, built in slices after login

-- Finding the window's parts: the bar's edit box, the page's text blocks.
local function Find(test)
	for _, w in ipairs(widgets) do
		if test(w) then return w end
	end
end
local function All(test)
	local out = {}
	for _, w in ipairs(widgets) do
		if test(w) then out[#out + 1] = w end
	end
	return out
end
local function Within(w, root)
	while w do
		if w == root then return true end
		w = w.parent
	end
	return false
end

-- Driving it -----------------------------------------------------------------

root.OpenSearch()
local box = Find(function(w) return w.kind == "EditBox" end)
check("opened: the Journal on Search, its box", box ~= nil and root.db.window.tab == "search" and box.focus == true)
do
	-- The look (UI/Style.lua): an inset for the finds, one for the page;
	-- the page in the game's ScrollFrameTemplate; no hand-made panels.
	local old = 0
	for _, w in ipairs(widgets) do
		if w.template == "BackdropTemplate" or w.template == "UIPanelScrollFrameTemplate" then old = old + 1 end
	end
	check("Search: the finds in the left pane, the page in the side pane", root.searchPane.split.width == 580, root.searchPane.split.width)
	check("Search: no backdrops, no old scroll frame", old == 0, old)
	local scroll = Find(function(w) return w.kind == "ScrollFrame" and w.template == "ScrollFrameTemplate" end)
	check("Search: the page scrolls in ScrollFrameTemplate", scroll ~= nil)
end
local content = Find(function(w) return w.kind == "Frame" and w.parent and w.parent.kind == "ScrollFrame" end)
check("the page's content frame", content ~= nil)

local function Type(text)
	box:SetText(text)
	box:Run("OnTextChanged", true)
	Frames(60)
end
-- The page's text, shown blocks top to bottom.
local function PageText()
	local out = {}
	for _, w in ipairs(widgets) do
		if w.kind == "SimpleHTML" and w:IsVisible() and Within(w, content) then
			out[#out + 1] = w.text or ""
		end
	end
	return table.concat(out, "\n")
end
local function PageHas(needle) return string.find(PageText(), needle, 1, true) ~= nil end
-- The page's text block holding a link, to hover or click it.
local function LinkBlock(link)
	for _, w in ipairs(widgets) do
		if w.kind == "SimpleHTML" and w:IsVisible() and Within(w, content) and string.find(w.text or "", "|H" .. link .. "|h", 1, true) then
			return w
		end
	end
end

-- A word that gives each find a chance shows it on the right of the find.
Type("npc: drops:silk-cloth")
Frames(200)
check("a find's chance on its right", Find(function(w)
	return w.kind == "FontString" and w:IsVisible() and type(w.text) == "string" and (w.text:find("^%d+%%$") or w.text == "<1%")
		and w.parent and w.parent.find ~= nil
end) ~= nil)
Type("linen cloth")
check("no chance for a plain search", Find(function(w)
	return w.kind == "FontString" and w:IsVisible() and type(w.text) == "string" and w.text:find("^%d+%%$") ~= nil
		and w.parent and w.parent.find ~= nil
end) == nil)

-- A search shows its finds and the first one's page.
Type("linen cloth")
check("search: the page of the first find", PageHas("Linen Cloth"), PageText():sub(1, 200))

-- Tooltips: an item link's tooltip goes when another page comes, and stays
-- when the same page is drawn again (its tooltip data came in).
Type("quest: from the wreckage")
check("quest page shown", PageHas("From The Wreckage"), PageText():sub(1, 200))
check("a quest not turned in says nothing of it", not PageHas("Completed"), PageText():sub(1, 200))
-- A quest this character has turned in says so under its name.
questsDone[825] = true
Type("linen cloth")
Type("quest: from the wreckage")
check("a turned-in quest's page says Completed", PageHas("Quest 825|r   |TInterface\\RaidFrame\\ReadyCheck-Ready:0|t |cff40ff40Completed|r"), PageText():sub(1, 200))
questsDone[825] = nil
Type("linen cloth")
Type("quest: from the wreckage")
-- The reward is a tile now (the quest log's look): hovering shows its
-- tooltip, clicking opens its page.
local reward = Find(function(w) return w.item == 4928 and w:IsVisible() and Within(w, content) end)
check("the quest's reward is a tile on its page", reward ~= nil)
if reward then
	reward:Run("OnEnter")
	check("hovering the reward shows its tooltip", GameTooltip.shown and GameTooltip.item == 4928 and GameTooltip.owner == reward)
	reward:Run("OnMouseUp", "LeftButton")
	Frames(30)
	check("the reward's page", PageHas("Sandrunner Wristguards"), PageText():sub(1, 200))
	check("going to the reward's page closes its tooltip", not GameTooltip.shown, GameTooltip.item)
end

-- An item page is drawn again when its tooltip data comes in: a link on it
-- being hovered keeps its tooltip. (Bolt of Linen Cloth's page links
-- Tightly Sealed Trunk.)
Type("bolt of linen cloth")
check("an item page shown", PageHas("Bolt of Linen Cloth"), PageText():sub(1, 200))
local trunk = LinkBlock("fsearch:item:20708")
check("it links another item", trunk ~= nil)
if trunk then
	trunk:Run("OnHyperlinkEnter", "fsearch:item:20708")
	check("hovering it shows its tooltip", GameTooltip.shown and GameTooltip.item == 20708)
	local before = 0
	for _, w in ipairs(widgets) do if w.kind == "SimpleHTML" then before = before + 1 end end
	Fire("TOOLTIP_DATA_UPDATE", 7000 + 2996)
	Frames(5)
	check("the page was drawn again", ns.timings.page and ns.timings.page.what == "Bolt of Linen Cloth")
	check("a redraw of the same page keeps the tooltip", GameTooltip.shown and GameTooltip.item == 20708)
end

-- Prices on a page with the game's coin icons: Rough Arrow's vendors.
Type("rough arrow")
check("a vendor's price with coin icons, lowered onto the line", PageHas("10|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:-2|t"), PageText():sub(1, 300))

-- Reward tiles: Raptor Horns gives five Raptor Punch and a cloak, two to a
-- row; Centaur Bracers lets choose one of three, and gives experience.
local function Tiles()
	local out = {}
	for _, w in ipairs(widgets) do
		if w.kind == "Frame" and w.count and w:IsVisible() and Within(w, content) then out[#out + 1] = w end
	end
	return out
end
Type("quest: raptor horns")
local tiles = Tiles()
local punch, cloak
for _, t in ipairs(tiles) do
	if t.item == 5342 then punch = t elseif t.item == 5343 then cloak = t end
end
check("rewards: a tile per item", punch ~= nil and cloak ~= nil, #tiles)
if punch and cloak then
	-- Plain icons since the Journal's look (UI/Style.lua): no mask, no ring.
	check("a tile: the item's icon, plain, its count", punch.icon.file == 134400 and punch.icon.masks == nil
		and punch.count.text == "5" and cloak.count.text == "", punch.count.text)
	check("a tile: the item's name", punch.name.text == "Raptor Punch", punch.name.text)
	local px, cx = punch.points[#punch.points][4], cloak.points[#cloak.points][4]
	local py, cy = punch.points[#punch.points][5], cloak.points[#cloak.points][5]
	check("two to a row", py == cy and px ~= cx, tostring(px) .. "," .. tostring(py) .. " " .. tostring(cx) .. "," .. tostring(cy))
	check("tiles set in from the left, under their heading", px == 8, px)
	check("the second column inside the page, clear of the first", cx >= px + punch.width and cx + cloak.width <= content.width,
		cx .. " + " .. cloak.width .. " in " .. content.width)
end
Type("quest: centaur bracers")
local xp
local choices = 0
for _, t in ipairs(Tiles()) do
	if t.icon.file == 894556 then xp = t elseif t.item then choices = choices + 1 end
end
check("three tiles to choose from", choices == 3, choices)
check("an experience tile, the amount at the quest's level", xp and xp.name.text == "1,250", xp and xp.name.text)

-- Reputation as a reward tile: the reputation icon, green for a gain, red
-- for a loss; hovering it shows no item's tooltip, clicking goes nowhere.
local function RepTile()
	for _, t in ipairs(Tiles()) do
		if t.icon.file == 236681 then return t end
	end
end
Type("quest: melding of influences")
local gain = RepTile()
check("a reputation tile", gain ~= nil and gain.name.text == "+150 Undercity", gain and gain.name.text)
if gain then
	check("a gain is green", gain.name.colour and gain.name.colour[2] == 1 and gain.name.colour[1] < 0.5)
	GameTooltip:Hide()
	gain:Run("OnEnter")
	check("a reputation tile has no item tooltip", not GameTooltip.shown)
	gain:Run("OnMouseUp", "LeftButton")
	Frames(5)
	check("clicking it stays on the page", PageHas("Melding of Influences"))
end
local loss
for id in pairs(data.quests) do
	for _, r in ipairs(ForeverData.Quest(id).reputation) do
		if r.value < 0 and (not loss or id < loss) then loss = id end
	end
end
if loss then
	Type("quest: " .. string.lower(ForeverData.Quest(loss).name))
	local red
	for _, t in ipairs(Tiles()) do
		if t.icon.file == 236681 and t.name.text:find("^%-") then red = t end
	end
	check("a loss is red", red and red.name.colour[1] == 1 and red.name.colour[2] < 0.5, ForeverData.Quest(loss).name)
end

-- Hovering a find shows its page only once the mouse rests.
Type("linen")
local rows = All(function(w) return w.kind == "Button" and w.scripts.OnEnter and w.parent and w.parent.kind == "Frame" and w.find end)
check("finds in rows", #rows >= 2, #rows)
if #rows >= 2 then
	local first = PageText()
	rows[2]:Run("OnEnter")
	Frames(1)
	check("passing over a row does not build its page", PageText() == first)
	Frames(12)
	check("resting on it does", PageText() ~= first and PageHas(rows[2].find.name), rows[2].find.name)
end

-- Crests and icons: a druid quest for Tauren, its side's crest, the class
-- and race icons, each a search for its kind.
Type("quest: a lesson to learn")
local function Shown(test)
	return All(function(w) return w:IsVisible() and Within(w, content) and test(w) end)
end
local crests = Shown(function(w) return w.kind == "Texture" and w.atlas and w.atlas:match("SmallCircle") end)
check("the Horde crest", #crests == 1 and crests[1].atlas:match("Horde"), #crests)
local function Art(w) return w.file or w.atlas or "" end
local icons = Shown(function(w) return w.kind == "Texture" and (Art(w):match("classicon") or Art(w):match("raceicon")) end)
check("a class and a race icon", #icons == 2, #icons)
for _, icon in ipairs(icons) do
	local art = Art(icon)
	check("icon set by file and region, not atlas: SetAtlas drops the mask (" .. art .. ")", icon.atlas == nil and icon.coords ~= nil)
	check("icon plain, no mask (" .. art .. ")", icon.masks == nil)
	check("race portrait cropped, class art whole (" .. art .. ")", icon.coords and
		(art:match("raceicon") and icon.coords[1] > 0.25 or art:match("classicon") and icon.coords[1] == 0.25), icon.coords and icon.coords[1])
end
local badges = Shown(function(w) return w.kind == "Frame" and w.query end)
local queries = {}
for _, b in ipairs(badges) do queries[#queries + 1] = b.query end
table.sort(queries)
check("icons and crest search their kind", table.concat(queries, "; ") == "quest: class:druid; quest: race:tauren; quest: side:horde", table.concat(queries, "; "))
local druid = Find(function(w) return w.query == "quest: class:druid" end)
if druid then
	druid:Run("OnEnter")
	check("hovering an icon names what a click finds", GameTooltip.shown and GameTooltip.lines[1] == "Druid quests", GameTooltip.lines and GameTooltip.lines[1])
	druid:Run("OnLeave")
	druid:Run("OnMouseUp", "LeftButton")
	check("clicking it searches", box:GetText() == "quest: class:druid", box:GetText())
end

-- A profession quest: the profession's icon (a file, its border cropped,
-- masked), a search for its quests; the reputation icon names what it
-- needs and searches nothing.
Type("quest: goblin engineering")
local eng = Find(function(w) return w.kind == "Frame" and w.query == "quest: skill:engineering" and w:IsVisible() end)
check("the Engineering icon on Goblin Engineering's page", eng ~= nil)
if eng then
	check("its art is the profession's icon file, plain", eng.icon.file == 136243 and eng.icon.masks == nil
		and eng.icon.coords and eng.icon.coords[1] > 0, eng.icon.file)
	eng:Run("OnMouseUp", "LeftButton")
	check("clicking it searches the profession's quests", box:GetText() == "quest: skill:engineering", box:GetText())
end
Type("quest: " .. string.lower(ForeverData.Quest(8584).name))
local rep = Find(function(w) return w.kind == "Frame" and w.label == "Reputation needed" and w:IsVisible() end)
check("the reputation icon on a page that needs a standing", rep ~= nil, PageText():sub(1, 120))
if rep then
	check("its art is the reputation icon", rep.icon.file == 236681, rep.icon.file)
	rep:Run("OnEnter")
	check("hovering it names the standing needed, no click to search", GameTooltip.shown and GameTooltip.lines[2]
		and GameTooltip.lines[2]:find("^Neutral with") and GameTooltip.lines[3] == nil, table.concat(GameTooltip.lines or {}, " / "))
	rep:Run("OnLeave")
	local before = box:GetText()
	rep:Run("OnMouseUp", "LeftButton")
	check("clicking it searches nothing", box:GetText() == before, box:GetText())
end
-- A list entry is one line: beside a short number it has the width but for
-- the number's, and what does not fit is cut off with "...", its links whole.
do
	local function entry(name, place) return "  |Hfsearch:npc:15206|h|cff66bbff" .. name .. "|r|h|cff9d9d9d · |Hfsearch:way:npc:15206:400:1:1|h" .. place .. "|h|r" end
	local fits, long = entry("Lesser Anubisath Warbringer", "Thousand Needle"), entry("Lesser Anubisath Warbringer", "Excavation Site: Wetlands and more, past the dig and over the hill")
	local wide = entry("Lesser Anubisath Warbringer", "Thousand Needles, the Flats, by the racing track and the lake")
	local real = ns.Details
	ns.Details = function()
		return { "Drops from (3):", { fits, "25%" }, { long, "25%" }, { wide, "12g 34s 56c and more" }, { fits, "" } }
	end
	Type("npc: herod")
	ns.Details = real
	local rows = {}
	for _, w in ipairs(widgets) do
		if w.kind == "SimpleHTML" and w:IsVisible() and Within(w, content) and (w.text or ""):find("Anubisath", 1, true) then rows[#rows + 1] = w end
	end
	check("list entries: the four", #rows == 4, #rows)
	if #rows == 4 then
		local heights = {}
		for _, w in ipairs(rows) do heights[#heights + 1] = w.height end
		check("list entries: one line each", table.concat(heights, " ") == "12 12 12 12", table.concat(heights, " "))
		check("list entries: what fits beside its number is whole", rows[1].text == fits, rows[1].text)
		check("list entries: what does not is cut off", rows[2].text:find("· |Hfsearch:way:npc:15206:400:1:1|hExca[^|]*%.%.%.|h|r$") ~= nil, rows[2].text)
		check("list entries: no more than needed", (#Visible(rows[2].text) + 1) * 6 > rows[2].width - 2, #Visible(rows[2].text) .. " in " .. rows[2].width)
		check("list entries: the name's link is whole", rows[2].text:find("|Hfsearch:npc:15206|h|cff66bbffLesser Anubisath Warbringer|r|h", 1, true) ~= nil, rows[2].text)
		check("list entries: a wide number keeps its column", rows[3].width == 580 - 44 - 76 - 8 and rows[3].text:find("...", 1, true) ~= nil, rows[3].width)
		check("list entries: no number, the whole width", rows[4].width == 580 - 44 and rows[4].text == fits, rows[4].width)
	end
end
-- A slow page shows its heading at once and fills in over frames; no frame
-- longer than the budget allows.
Type("zone: durotar")
check("a zone page, built", PageHas("Durotar") and PageHas("Search in"), PageText():sub(1, 200))
check("/journal time knows the last page", ns.timings and ns.timings.page and ns.timings.page.frames >= 1)
SlashCmdList.FOREVERJOURNAL("time")
check("/journal time prints both", printed[#printed - 1] and printed[#printed - 1]:find("last search") and printed[#printed]:find("last page"),
	printed[#printed])

-- The Journal around Search ---------------------------------------------------------

local function Tab() return root.db.window.tab end
local function Last() return asked[#asked] end
local function TabRows()
	return All(function(w) return w.kind == "Button" and w:IsVisible() and w.find ~= nil and w.find.kind == "tab" end)
end
local function Click(link)
	local block = LinkBlock(link)
	check("link there: " .. link, block ~= nil, PageText():sub(1, 300))
	if block then
		block:Run("OnHyperlinkClick", link)
	end
end

-- A tab's name offers that tab first; Enter opens it.
Type("crates")
local tabRows = TabRows()
check("tab name: Open Crates first", #tabRows == 1 and tabRows[1].find.name == "Open Crates" and tabRows[1].name.text == "Open Crates",
	#tabRows)
box:Run("OnEnterPressed")
check("tab name: Enter opens Gold on Crates", Tab() == "gold" and Last() == "gold crates", Tab() .. " " .. tostring(Last()))
root.Open("search")
Type("cra")
check("tab name: three letters offer each it starts", #TabRows() == 2, #TabRows())
Type("cr")
check("tab name: not under three letters", #TabRows() == 0, #TabRows())
Type("linen cloth")
check("tab name: not in a longer search", #TabRows() == 0, #TabRows())
Type("alts")
local alts = TabRows()[1]
if alts then
	alts:Run("OnClick")
end
check("tab name: a click opens it", Tab() == "characters", Tab())
root.Open("search")

-- Escape clears the text; a second closes the Journal. Ctrl-K toggles.
Type("linen cloth")
box:Run("OnEscapePressed")
check("escape: clears the text", box:GetText() == "" and root.Shown(), box:GetText())
box:Run("OnEscapePressed")
check("escape: again closes the Journal", not root.Shown())
ForeverJournal_Search()
check("ctrl-k: opens on Search", root.Shown() and Tab() == "search" and box.focus == true)
ForeverJournal_Search()
check("ctrl-k: again closes", not root.Shown())
root.Open("gold")
ForeverJournal_Search()
check("ctrl-k: from another tab goes to Search", root.Shown() and Tab() == "search")

-- Pages link into the tabs: an instance, a boss, a recipe of yours.
local D = root.Dungeons
check("dungeons: ready on the real data", D.Ready())
local index = D.Index()
check("dungeons: Scarlet Monastery shows its first wing", index.zone[796] ~= nil and index.zone[796] ~= 796, index.zone[796])
Type("zone: ragefire chasm")
check("instance page: links to Dungeons", PageHas("[Loot in Dungeons]"), PageText():sub(1, 200))
Click("fsearch:tab:dungeons:2437")
check("instance page: opens Dungeons on it", Tab() == "dungeons" and Last() == "instance 2437 nil", tostring(Last()))
root.Open("search")
Type("npc: taragaman")
check("boss page: links to its drops", PageHas("[Drops in Dungeons]"), PageText():sub(1, 200))
Click("fsearch:tab:dungeons:2437:11520")
check("boss page: opens Dungeons on its boss", Last() == "instance 2437 Taragaman the Hungerer", tostring(Last()))
root.Open("search")
Type("npc: kobold vermin")
check("a creature in no instance: no link", not PageHas("in Dungeons"), PageText():sub(1, 200))
Type("item: bolt of linen cloth")
check("item you craft: links to Craft", PageHas("[Craft in Gold]") and PageHas("Tester"), PageText():sub(1, 200))
Click("fsearch:tab:craft:2963")
check("item you craft: opens Gold on the recipe", Tab() == "gold" and Last() == "recipe 2963", tostring(Last()))
root.Open("search")
Type("item: linen cloth")
check("item you do not craft: no link", not PageHas("[Craft in Gold]"))
check("a link into a tab is no search link", root.FollowInto("fsearch:find:linen") == false)
root.FollowInto("fsearch:tab:characters:Gorack")
check("a name opens Characters on it", Tab() == "characters" and Last() == "character Gorack", tostring(Last()))

-- Quest and dungeon pages offer ForeverGuide's quest chain (stood in for:
-- it records the /fg chain words it is given).
root.Open("search")
Type("quest: tome of twilight")
check("chain: no buttons without ForeverGuide", PageHas("Tome of Twilight") and not PageHas("[Quest chain"), PageText():sub(1, 200))
local chainAsked, chainKept = {}, false
ForeverGuide = { Chain = {
	Command = function(words) chainAsked[#chainAsked + 1] = words end,
	Kept = function() return chainKept end,
} }
Type("linen cloth")
Type("quest: tome of twilight")
check("chain: a quest's page offers a chain to it", PageHas("[Quest chain to this]") and not PageHas("[Add to quest chain]"),
	PageText():sub(1, 200))
Click("fsearch:chain:quest:94972")
check("chain: the click makes the chain to it", chainAsked[#chainAsked] == "94972", chainAsked[#chainAsked])
check("chain: and stays on the page", Tab() == "search" and PageHas("Tome of Twilight"))
chainKept = true
Type("linen cloth")
Type("quest: tome of twilight")
check("chain: with a chain kept, also add", PageHas("[Add to quest chain]"), PageText():sub(1, 200))
Click("fsearch:chain:add:quest:94972")
check("chain: add", chainAsked[#chainAsked] == "add 94972", chainAsked[#chainAsked])
questsDone[94972] = true
Type("linen cloth")
Type("quest: tome of twilight")
check("chain: none for a quest handed in", not PageHas("[Quest chain") and not PageHas("[Add to quest chain]"), PageText():sub(1, 200))
questsDone[94972] = nil
Type("zone: ragefire chasm")
check("chain: a dungeon's page offers its quests", PageHas("[Quest chain: its quests]") and PageHas("[Add to quest chain]")
	and PageHas("[Loot in Dungeons]"), PageText():sub(1, 300))
Click("fsearch:chain:dungeon:2437")
check("chain: the dungeon's quests, by its ID", chainAsked[#chainAsked] == "dungeon 2437", chainAsked[#chainAsked])
Click("fsearch:chain:add:dungeon:2437")
check("chain: add the dungeon's", chainAsked[#chainAsked] == "add dungeon 2437", chainAsked[#chainAsked])
Type("zone: durotar")
check("chain: none for a zone that is no instance", PageHas("Durotar") and not PageHas("[Quest chain") and not PageHas("[Add to quest chain]"),
	PageText():sub(1, 200))
Type("item: linen cloth")
check("chain: none for an item", not PageHas("[Quest chain") and not PageHas("[Add to quest chain]"))

-- The real Dungeons tab's quest chain buttons, in a pane made as Journal.lua
-- makes one (the tab itself is stood in for above).
do
	local make
	local tab = root.Tab
	root.Tab = function(_, m) make = m end
	assert(loadfile("addons/ForeverJournal/UI/Dungeons.lua"))("ForeverJournal", root)
	root.Tab = tab
	local standIn = root.dungeonsPane
	root.Work.Start = function() end -- the drops are not what this looks at
	ForeverGuide = nil
	local pane = CreateFrame("Frame", nil, UIParent)
	pane.split = root.Style.Split(pane)
	make(pane)
	pane.Opened()
	check("dungeons tab: no chain buttons without ForeverGuide", not pane.chainButton:IsShown() and not pane.addButton:IsShown())
	chainKept = false
	ForeverGuide = { Chain = {
		Command = function(words) chainAsked[#chainAsked + 1] = words end,
		Kept = function() return chainKept end,
	} }
	pane.ShowInstance(2437)
	check("dungeons tab: on Ragefire Chasm", pane.instanceTable.selected and pane.instanceTable.selected.area == 2437)
	check("dungeons tab: a quest chain button, no add without a chain", pane.chainButton:IsShown() and not pane.addButton:IsShown())
	pane.chainButton:Run("OnClick")
	check("dungeons tab: the instance's quests", chainAsked[#chainAsked] == "dungeon 2437", chainAsked[#chainAsked])
	chainKept = true
	Frames(70) -- the button looks again a second later
	check("dungeons tab: add once a chain is kept", pane.addButton:IsShown())
	pane.ShowInstance(796001)
	pane.addButton:Run("OnClick")
	check("dungeons tab: a wing by its own area", chainAsked[#chainAsked] == "add dungeon 796001", chainAsked[#chainAsked])
	pane.chainButton:Run("OnEnter")
	root.dungeonsPane = standIn
end
ForeverGuide = nil

-- A row's Open page: the page on Search, Back returns to the tab.
local kind, id = root.TablePage({ link = function() return "|cffffffff|Hitem:2589::::::::12:::::|h[Linen Cloth]|h|r" end }, {})
check("open page: an item row's from its link", kind == "item" and id == 2589, tostring(kind) .. " " .. tostring(id))
check("open page: a row of no item has none", root.TablePage({ link = function() return nil end }, {}) == nil)
check("open page: spec.page wins", root.TablePage({ page = function() return "zone", 2437 end }, {}) == "zone")
root.Open("dungeons")
root.OpenPage("item", 2589)
check("open page: on Search", Tab() == "search" and PageHas("Linen Cloth"), Tab())
check("open page: Back names the tab", PageHas("< Back to Dungeons"), PageText():sub(1, 120))
Click("fsearch:back")
check("open page: Back returns to the tab", Tab() == "dungeons", Tab())
-- Opened while a search is under way: the page stays when it comes in.
root.Open("search")
box:SetText("linen cloth bolt")
box:Run("OnTextChanged", true)
root.Open("characters")
root.Open("search")
box:SetText("rough arrow")
box:Run("OnTextChanged", true)
root.Open("characters")
root.OpenPage("item", 2589)
Frames(60)
check("open page: the search under it leaves it", PageHas("< Back to Characters") and PageHas("Linen Cloth"), PageText():sub(1, 120))

-- The default keys: Ctrl-J the Journal, Ctrl-K Search, once each.
do
	local function Login(bound, given, set)
		keys, saves, bindingSet = bound, {}, set or 1
		root.db.keyGiven = given
		return root.BindDefaultKey()
	end
	check("key: bound when free", Login({}, nil) and keys["CTRL-K"] == "FOREVERJOURNAL_SEARCH" and keys["CTRL-J"] == "FOREVERJOURNAL_TOGGLE"
		and #saves == 1 and saves[1] == 1, #saves)
	local given = root.db.keyGiven
	Login({}, given)
	check("key: taken off stays off", keys["CTRL-K"] == nil and keys["CTRL-J"] == nil and #saves == 0)
	Login({ ["CTRL-K"] = "FOREVERSEARCH_TOGGLE" }, nil)
	check("key: not over ForeverSearch's Ctrl-K", keys["CTRL-K"] == "FOREVERSEARCH_TOGGLE" and keys["CTRL-J"] == "FOREVERJOURNAL_TOGGLE")
	Login({ ["ALT-F"] = "FOREVERJOURNAL_SEARCH" }, nil)
	check("key: not beside another you chose", keys["CTRL-K"] == nil)
	-- Given the Journal's key before Search had one: Search's is tried still.
	Login({ ["CTRL-J"] = "FOREVERJOURNAL_TOGGLE" }, { account = "CTRL-J" })
	check("key: Search's tried after the Journal's was", keys["CTRL-K"] == "FOREVERJOURNAL_SEARCH" and #saves == 1)
	inCombat = true
	check("key: not in combat", Login({}, nil) == false and keys["CTRL-K"] == nil)
	inCombat = false
	local xml = assert(io.open("addons/ForeverJournal/Bindings.xml")):read("*a")
	check("key: the actions are in Bindings.xml", xml:find('name="FOREVERJOURNAL_SEARCH"', 1, true) ~= nil
		and xml:find('name="FOREVERJOURNAL_TOGGLE"', 1, true) ~= nil)
end

if failures > 0 then
	io.write(failures .. " failed\n")
	os.exit(1)
end
io.write("ok\n")
