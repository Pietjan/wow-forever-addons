-- ForeverJournal, the window: the game's PortraitFrameTemplate filled with
-- Forever's character window panes, a tab for each part along its bottom
-- (the game's PanelTabButtonTemplate), a search box at the right of the
-- band under its title. Where each tab puts its things: UI/Style.lua.
--
-- Ctrl-J opens it where you left it; Ctrl-K opens it on Search. /journal
-- does the same as Ctrl-J; "/journal gold" opens it on Gold, "/journal
-- search linen" searches. It never opens itself or changes tab on its own.
--
-- The tabs are listed here, in order. A tab file gives its builder with
-- ns.Tab(key, make): make(pane) builds the pane the first time the tab is
-- shown, and may give pane.Opened(), pane.Search(text) and pane.Refresh().
-- pane.split is its panes (Style.Split): one, until the tab gives the side
-- pane a width (pane.split:SetRight).
-- A tab with no builder yet is shown greyed out.

local ADDON, ns = ...

local WIDTH, HEIGHT = ns.Style.WIDTH, 580
local PORTRAIT = "Interface\\Icons\\INV_Misc_Book_09"

local window
local tabs, byKey = {}, {}

for i, entry in ipairs({ { "search", "Search" }, { "gold", "Gold" }, { "gear", "Gear" }, { "dungeons", "Dungeons" }, { "characters", "Characters" } }) do
	local tab = { key = entry[1], label = entry[2], index = i }
	tabs[i] = tab
	byKey[tab.key] = tab
end

function ns.Tab(key, make)
	byKey[key].make = make
end

function ns.TabLabel(key)
	return byKey[key] and byKey[key].label or key
end

function ns.Shown()
	return window ~= nil and window:IsShown()
end

local function Save()
	local point, _, relative, x, y = window:GetPoint(1)
	ns.db.window.point = { point, relative, x, y }
end

local function Place()
	window:ClearAllPoints()
	local at = ns.db.window.point
	if type(at) == "table" and at[1] then
		window:SetPoint(at[1], UIParent, at[2], at[3], at[4])
	else
		window:SetPoint("CENTER")
	end
end

-- Beside the auction house while it is open, without moving the place it
-- is kept at; back there when the auction house closes.
local docked = false
function ns.Dock(on)
	if not window then
		return
	end
	local house = AuctionHouseFrame
	if on and house and house:IsShown() then
		window:ClearAllPoints()
		window:SetPoint("TOPLEFT", house, "TOPRIGHT", 8, 0)
		docked = true
	elseif docked then
		docked = false
		Place()
	end
end

local function Select(key)
	local tab = byKey[key] or tabs[1]
	if not tab.make then
		return
	end
	ns.db.window.tab = tab.key
	for _, other in ipairs(tabs) do
		if other.pane then
			other.pane:SetShown(other == tab)
		end
	end
	if not tab.pane then
		-- The content: the band over it and the strip under it are the
		-- pane's too (UI/Style.lua).
		local pane = CreateFrame("Frame", nil, window)
		pane:SetPoint("TOPLEFT", 12, -60)
		pane:SetPoint("BOTTOMRIGHT", -12, 30)
		pane.split = ns.Style.Split(pane)
		tab.pane = pane
		tab.make(pane)
	end
	tab.pane:Show()
	PanelTemplates_SetTab(window, tab.index)
	-- The tab's own text in the box first: Opened may change it (Search's
	-- in:<instance>).
	window.search:SetText(tab.pane.searchText or "")
	if tab.pane.Opened then
		tab.pane.Opened()
	end
end
ns.Select = Select

-- Something a tab shows changed: the shown tab draws again.
function ns.Changed()
	if not ns.Shown() then
		return
	end
	local tab = byKey[ns.db.window.tab]
	if tab and tab.pane and tab.pane.Refresh then
		tab.pane.Refresh()
	end
end

local function Make()
	window = CreateFrame("Frame", "ForeverJournalFrame", UIParent, "PortraitFrameTemplate")
	window:SetSize(WIDTH, HEIGHT)
	window:SetFrameStrata("MEDIUM")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:EnableMouse(true)
	window:SetMovable(true)
	if ForeverSnap then ForeverSnap.Register(window) end -- snaps to the screen and our other frames
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		docked = false
		Save()
	end)
	Place()
	window:Hide()
	window.TitleContainer.TitleText:SetText("Journal")
	if window.SetPortraitToAsset then
		window:SetPortraitToAsset(PORTRAIT)
	end
	tinsert(UISpecialFrames, "ForeverJournalFrame") -- Escape closes it
	window:SetScript("OnHide", function()
		ns.Work.Stop("gold")
		ns.Work.Stop("plan")
		ns.Work.Stop("dungeon")
	end)

	-- The search box: what it filters depends on the tab.
	-- Dressed as the band's dropdowns (WowStyle1DropdownTemplate): their
	-- height, their text holder art at their edges, not the search box's
	-- thin border.
	local search = CreateFrame("EditBox", nil, window, "SearchBoxTemplate")
	search:SetSize(ns.Style.SEARCH_WIDTH, 25)
	for _, key in ipairs({ "Left", "Middle", "Right" }) do
		if type(search[key]) == "table" then search[key]:Hide() end
	end
	search.holder = search:CreateTexture(nil, "BACKGROUND")
	search.holder:SetAtlas("common-dropdown-textholder")
	search.holder:SetPoint("TOPLEFT", -8, 7)
	search.holder:SetPoint("BOTTOMRIGHT", 8, -9)
	search:SetPoint("BOTTOMRIGHT", window, "TOPRIGHT", -16, -60 + ns.Style.BAND_Y)
	search:SetAutoFocus(false)
	search:HookScript("OnTextChanged", function(box, user)
		local tab = byKey[ns.db.window.tab]
		if user and tab and tab.pane and tab.pane.Search then
			tab.pane.searchText = box:GetText()
			tab.pane.Search(box:GetText())
		end
	end)
	window.search = search
	-- The template's clear button sets the text as code does, which the
	-- hook above lets pass: the shown tab is told here.
	if search.clearButton then
		search.clearButton:HookScript("OnClick", function()
			local tab = byKey[ns.db.window.tab]
			if tab and tab.pane and tab.pane.Search then
				tab.pane.searchText = ""
				tab.pane.Search("")
			end
		end)
	end
	-- The keys in the box go to the shown tab when it takes them
	-- (pane.Key(key): true when it did); Escape otherwise lets go of the box.
	local function Pane()
		local tab = byKey[ns.db.window.tab]
		return tab and tab.pane
	end
	search:SetScript("OnArrowPressed", function(_, key)
		local pane = Pane()
		if pane and pane.Key then pane.Key(key) end
	end)
	search:SetScript("OnEnterPressed", function(box)
		local pane = Pane()
		if not (pane and pane.Key and pane.Key("ENTER")) then box:ClearFocus() end
	end)
	search:SetScript("OnTabPressed", function()
		local pane = Pane()
		if pane and pane.Key then pane.Key("TAB") end
	end)
	search:SetScript("OnEscapePressed", function(box)
		local pane = Pane()
		if not (pane and pane.Key and pane.Key("ESCAPE")) then box:ClearFocus() end
	end)

	for i, tab in ipairs(tabs) do
		local button = CreateFrame("Button", nil, window, "PanelTabButtonTemplate")
		button:SetID(i)
		button:SetText(tab.label)
		if i == 1 then
			button:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 20, 2)
		end
		button:SetScript("OnClick", function() Select(tab.key) end)
		PanelTemplates_TabResize(button, 0)
		if not tab.make then
			button:SetMotionScriptsWhileDisabled(true)
			button:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:AddLine(tab.label, 1, 1, 1)
				GameTooltip:AddLine("Not in the Journal yet.", 0.6, 0.6, 0.6)
				GameTooltip:Show()
			end)
			button:SetScript("OnLeave", function() GameTooltip:Hide() end)
		end
		tab.button = button
	end
	PanelTemplates_SetNumTabs(window, #tabs)
	for i, tab in ipairs(tabs) do
		if not tab.make then
			PanelTemplates_DisableTab(window, i)
		end
	end
end

-- Opens the Journal on tab key, or where it was left.
function ns.Open(key)
	if not window then
		Make()
	end
	local tab = byKey[key or ns.db.window.tab]
	if not (tab and tab.make) then
		tab = byKey.gold
	end
	window:Show()
	Select(tab.key)
	ns.Dock(true)
end

function ns.Close()
	if window then
		window:Hide()
	end
end

-- The header's search box, once the window is made.
function ns.SearchBox()
	return window and window.search
end

-- Opens the Journal on Search, with text searched when given, the cursor in
-- the box.
function ns.OpenSearch(text)
	ns.Open("search")
	local pane = byKey.search.pane
	if pane and pane.SearchFor and text and text ~= "" then
		pane.SearchFor(text)
	end
	window.search:SetFocus()
end

function ns.Toggle(key)
	if ns.Shown() and (key == nil or key == ns.db.window.tab) then
		window:Hide()
	else
		ns.Open(key)
	end
end

-- Key binding and slash command ------------------------------------------------

BINDING_HEADER_FOREVERJOURNAL = "ForeverJournal"
BINDING_NAME_FOREVERJOURNAL_TOGGLE = "Open or close the Journal"
function ForeverJournal_Toggle()
	ns.Toggle()
end
BINDING_NAME_FOREVERJOURNAL_SEARCH = "Search in the Journal"
function ForeverJournal_Search()
	if ns.Shown() and ns.db.window.tab == "search" then
		ns.Close()
	else
		ns.OpenSearch()
	end
end

-- Default keys: Ctrl-J the Journal, Ctrl-K Search. Ctrl-K stays
-- ForeverSearch's while it is installed (it has the key, so it is not free).
local KEYS = { { key = "CTRL-J", action = "FOREVERJOURNAL_TOGGLE" }, { key = "CTRL-K", action = "FOREVERJOURNAL_SEARCH" } }

-- Each default key, once per binding set, and only when nothing has the
-- key and the action has no key yet: a key you bound or cleared is left
-- alone. The game gives Ctrl-J to the social window, so there it stays
-- unbound until you bind it. What is kept is the key tried, so a changed
-- default key is tried once more. (The Journal's own key is kept as
-- given[whose], as it was before Search had one.)
function ns.BindDefaultKey()
	local given = ns.db.keyGiven or {}
	ns.db.keyGiven = given
	local set = GetCurrentBindingSet()
	local whose = set == 2 and UnitGUID("player") or "account"
	local saved = false
	for i, k in ipairs(KEYS) do
		local slot = i == 1 and whose or (whose .. "|" .. k.action)
		if given[slot] ~= k.key then
			if InCombatLockdown() then
				return false
			end
			given[slot] = k.key
			local action = GetBindingAction(k.key)
			if not GetBindingKey(k.action) and (action == nil or action == "") and SetBinding(k.key, k.action) then
				saved = true
			end
		end
	end
	if saved then
		SaveBindings(set)
	end
	return true
end

SLASH_FOREVERJOURNAL1 = "/journal"
SlashCmdList.FOREVERJOURNAL = function(message)
	local key = (message or ""):lower():match("^%s*(%S*)")
	if key == "" then
		ns.Toggle()
	elseif key == "time" then
		-- What the last search and page cost.
		local search, page = ns.SearchTimes()
		print("|cffffd100Journal|r: " .. search)
		print("|cffffd100Journal|r: " .. page)
	elseif key == "search" then
		ns.OpenSearch((message or ""):match("^%s*%S+%s*(.-)%s*$"))
	elseif byKey[key] then
		ns.Toggle(key)
	elseif not ns.Chars.Command(message) then
		print("|cffffd100Journal|r: /journal, or /journal gold, gear or characters. Characters: /journal days <n> (mail told about that many days ahead), /journal hours <n> (cooldowns that many hours ahead, 0 for only when ready), /journal forget <name>.")
	end
end
