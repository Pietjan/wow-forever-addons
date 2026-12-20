-- ForeverJournal, the Dungeons tab: as the game's Encounter Journal, three
-- lists side by side: instance, then boss, then what it drops.
--
--   [Dungeons] [Raids]  [x] Near my level             Drops: [All      v]
--   Wailing Caverns  17 | Lady Anacondra      | Item  Chance  From  Upgrade  Own  Price
--   ...                 | ...                 |
--                       | Others in here      |
--
-- - Instances by the dungeon finder's level; Near my level keeps those
--   whose creatures are within a few levels of yours. An instance with
--   wings is listed as its wings.
-- - Bosses in the game's order, then "Others in here": the instance's
--   other creatures with loot. An encounter of a group ("The Seven") has
--   no drops of its own: its creatures' are under Others.
-- - Drops: All; For me (gear your class can use, and everything that is
--   not gear); Upgrades (scores above what you wear, from ForeverUpgrades,
--   at your level or the item's when that is higher: "+2.1 at 34").
-- - Opens on the instance you are in. The header search box filters drops
--   by name.

local _, ns = ...

local LIST_ROOM = 20 -- a list's scroll bar and its edges
local DROPS_TOP = 52 -- the side pane's title, over the drops
local INSTANCE_WIDTH, BOSS_WIDTH = 190, 190
local GREY, GREEN = "|cff999999", "|cff40ff40"
local SHOW = { { "all", "All drops" }, { "mine", "For me" }, { "upgrades", "Upgrades" } }

local function Percent(chance)
	if not chance then
		return ""
	elseif chance >= 10 then
		return ("%d%%"):format(math.floor(chance + 0.5))
	elseif chance >= 1 then
		return ("%.1f%%"):format(chance)
	end
	return ("%.2f%%"):format(chance)
end

local function Make(pane)
	local D = ns.Dungeons
	ns.db.dungeons = ns.db.dungeons or {}
	local db = ns.db.dungeons
	db.kind = db.kind or "dungeons"
	db.show = db.show or "all"

	local instances, bosses, drops = {}, {}, {}
	local instance, boss
	local waiting = {} -- items the game is still fetching, for the marks

	local status = ns.Style.Status(pane)

	local function MyLevel()
		return UnitLevel("player") or 1
	end

	-- What ForeverUpgrades says of a drop: usable, gain, at (the level it was
	-- scored at, when above yours); nil while the game fetches it.
	local function Judge(entry)
		local _, _, _, equipLoc = C_Item.GetItemInfoInstant(entry.id)
		entry.gear = equipLoc ~= nil and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" and equipLoc ~= "INVTYPE_BAG"
		entry.usable, entry.gain, entry.at = nil, nil, nil
		if not entry.gear then
			entry.usable, entry.judged = true, true
			return
		end
		local arrow = _G.UpgradeArrow
		if not (arrow and arrow.Evaluate) then
			entry.judged = true
			return
		end
		local item = ForeverData.Item(entry.id)
		local at = math.max(MyLevel(), item and item.requiredLevel or 1)
		local result = arrow.Evaluate("item:" .. entry.id, at)
		if not result then
			waiting[entry.id] = true
			if C_Item.RequestLoadItemDataByID then
				C_Item.RequestLoadItemDataByID(entry.id)
			end
			entry.judged = false
			return
		end
		entry.judged = true
		entry.usable = result.score ~= nil
		if result.upgrade then
			entry.gain = result.empty and (result.score or 0) or ((result.score or 0) - (result.against or 0))
			entry.at = at > MyLevel() and at or nil
		end
	end

	local function Keep(entry, text)
		if text ~= "" and not entry.name:lower():find(text, 1, true) then
			return false
		end
		if db.show == "mine" then
			return entry.usable ~= false
		elseif db.show == "upgrades" then
			return entry.gain ~= nil
		end
		return true
	end

	local dropTable = ns.Table(pane, {
		columns = {
			{ key = "name", label = "Item", width = 160, value = function(r) return r.name end },
			{ key = "chance", label = "Chance", width = 50, justify = "RIGHT", down = true, value = function(r) return r.chance end,
				text = function(r) return Percent(r.chance) end },
			{ key = "from", label = "From", width = 85, value = function(r) return r.fromName end,
				text = function(r) return r.count > 1 and (r.fromName .. GREY .. (" +%d|r"):format(r.count - 1)) or r.fromName end },
			{ key = "gain", label = "Upgrade", width = 70, justify = "RIGHT", down = true, value = function(r) return r.gain end,
				text = function(r)
					if not r.gain then
						return r.gear and r.usable == false and (GREY .. "can't use|r") or ""
					end
					return GREEN .. ("+%.1f"):format(r.gain) .. "|r" .. (r.at and (GREY .. (" at %d|r"):format(r.at)) or "")
				end },
			{ key = "own", label = "Own", width = 40, justify = "RIGHT", down = true,
				value = function(r) local n = ns.Owned.Count(r.id) return n > 0 and n or nil end },
			{ key = "price", label = "Price", width = 70, justify = "RIGHT", down = true, value = function(r) return ns.Prices.Now(r.id) end,
				text = function(r) local p = ns.Prices.Now(r.id) return p and ns.Money.Short(p) end },
		},
		icon = function(r) return C_Item.GetItemIconByID and C_Item.GetItemIconByID(r.id) end,
		name = function(r)
			local colour = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[r.quality or 1]
			return colour and colour.hex and (colour.hex .. r.name .. "|r") or r.name
		end,
		dim = function(r) return r.gear and r.usable == false end,
		link = function(r) return select(2, C_Item.GetItemInfo(r.id)) end,
		same = function(a, b) return a.id == b.id end,
		tooltip = function(owner, r)
			local tooltip = ns.ItemTooltip.Begin(owner, r.id)
			tooltip:AddLine(" ")
			tooltip:AddLine(("%s from %s%s"):format(Percent(r.chance), r.fromName,
				r.count > 1 and (" (and %d more here)"):format(r.count - 1) or ""), 1, 0.82, 0)
			if r.gain then
				tooltip:AddLine(("An upgrade: +%.1f%s."):format(r.gain, r.at and (" once you are level %d"):format(r.at) or ""), 0.25, 1, 0.25)
			end
			tooltip:Show()
		end,
		empty = function()
			if not boss then
				return "Pick a boss."
			elseif #boss.npcs == 0 then
				return "A group of creatures: their loot is under Others in here."
			elseif ns.Work.Busy("dungeon") then
				return "Working..."
			elseif #drops > 0 then
				return "None of these drops is shown with this filter."
			end
			return "Nothing known to drop, besides world drops."
		end,
	})

	-- ForeverGuide's quest chain: the instance's quests (a wing's own),
	-- in the strip under the drops. Add is there when a chain is kept.
	local chainButton = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
	chainButton:SetSize(110, 22)
	chainButton:SetText("Quest chain")
	ns.Style.InStrip(chainButton, pane, "RIGHT", 2)
	local addButton = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
	addButton:SetSize(110, 22)
	addButton:SetText("Add to chain")
	addButton:SetPoint("RIGHT", chainButton, "LEFT", -4, 0)

	local function ShowChain()
		local chain = ns.Chains and ns.Chains()
		chainButton:SetShown(chain ~= nil and instance ~= nil)
		addButton:SetShown(chain ~= nil and instance ~= nil and chain.Kept ~= nil and chain.Kept() == true)
	end
	local function Ask(add)
		local chain = ns.Chains and ns.Chains()
		if chain and instance then
			-- ForeverGuide says in chat what it made, or why not.
			chain.Command((add and "add " or "") .. "dungeon " .. instance.area)
			-- The chain is made over a few frames: Add shows once it is kept.
			C_Timer.After(1, ShowChain)
		end
	end
	chainButton:SetScript("OnClick", function() Ask(false) end)
	addButton:SetScript("OnClick", function() Ask(true) end)
	local function ChainTip(owner, text)
		owner:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(text, 1, 1, 1)
			GameTooltip:AddLine(("The quests of %s you can take, through every quest they need first (ForeverGuide)."):format(
				instance and instance.name or "this instance"), 0.6, 0.6, 0.6, true)
			GameTooltip:Show()
		end)
		owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	ChainTip(chainButton, "Quest chain")
	ChainTip(addButton, "Add to the quest chain")
	ShowChain()

	local side -- the side pane's title (below)
	local function ShowDrops()
		local text = (pane.searchText or ""):lower()
		local rows = {}
		for _, entry in ipairs(drops) do
			if Keep(entry, text) then
				rows[#rows + 1] = entry
			end
		end
		dropTable:SetRows(rows)
		ShowChain()
		if side then
			side.title:SetText(boss and boss.name or instance and instance.name or "")
			side.subtitle:SetText(boss and instance and instance.name or "")
		end
		if instance then
			status:SetText(("%s: %d of %d drops shown"):format(boss and boss.name or instance.name, #rows, #drops))
		end
	end

	local function BuildDrops()
		drops = {}
		ShowDrops()
		if not boss or #boss.npcs == 0 then
			return
		end
		local wanted = boss
		ns.Work.Start("dungeon", function()
			local list = D.Drops(wanted)
			for _, entry in ipairs(list) do
				Judge(entry)
				ns.Work.Pause()
			end
			return list
		end, function(list)
			if boss == wanted then
				drops = list or {}
				ShowDrops()
			end
		end)
	end

	local bossTable = ns.Table(pane, {
		columns = { { key = "name", label = "Boss", width = BOSS_WIDTH } },
		name = function(r) return r.others and (GREY .. r.name .. "|r") or r.name end,
		dim = function(r) return #r.npcs == 0 end,
		same = function(a, b) return a.name == b.name end,
		select = function(r)
			boss = r
			db.boss = r.name
			BuildDrops()
		end,
		tooltip = function(owner, r)
			GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
			GameTooltip:AddLine(r.name, 1, 1, 1)
			if r.others then
				GameTooltip:AddLine(("%d other creatures with loot stand in here."):format(#r.npcs), 0.6, 0.6, 0.6, true)
			elseif #r.npcs == 0 then
				GameTooltip:AddLine("A group of creatures, or a boss no source places here: its loot is under Others in here.", 0.6, 0.6, 0.6, true)
			else
				for _, id in ipairs(r.npcs) do
					local n = ForeverData.Npc(id)
					if n then
						GameTooltip:AddLine(("%s, level %s"):format(n.name, n.maxLevel or "?"), 0.6, 0.6, 0.6)
					end
				end
			end
			GameTooltip:Show()
		end,
	})

	local function SelectBoss(name)
		boss = nil
		for _, r in ipairs(bosses) do
			if r.name == name then
				boss = r
			end
		end
		boss = boss or bosses[1]
		bossTable.selected = boss
		bossTable:SetRows(bosses)
		db.boss = boss and boss.name or nil
		BuildDrops()
	end

	local instanceTable = ns.Table(pane, {
		columns = {
			{ key = "name", label = "Instance", width = INSTANCE_WIDTH - 45, value = function(r) return r.name end },
			{ key = "level", label = "Level", width = 45, justify = "RIGHT", value = function(r) return r.finder or r.low end },
		},
		name = function(r) return r.name end,
		same = function(a, b) return a.area == b.area end,
		select = function(r)
			instance = r
			db.area = r.area
			bosses = D.Bosses(r.area)
			SelectBoss(nil)
		end,
		tooltip = function(owner, r)
			GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
			GameTooltip:AddLine(r.name, 1, 1, 1)
			if r.whole then
				GameTooltip:AddLine("A wing of " .. r.whole, 0.6, 0.6, 0.6)
			end
			if r.finder then
				GameTooltip:AddLine(("The dungeon finder's level: %d"):format(r.finder), 0.6, 0.6, 0.6)
			end
			if r.low then
				GameTooltip:AddLine(("Creatures: level %d-%d"):format(r.low, r.high), 0.6, 0.6, 0.6)
			end
			GameTooltip:Show()
		end,
		empty = function()
			if not ForeverData then
				return "Needs ForeverData."
			end
			return db.near and "None near your level. Untick Near my level." or "None."
		end,
	})
	-- The left pane: instances and the instance's bosses side by side; the
	-- side pane: the boss's drops under its name.
	local left = INSTANCE_WIDTH + LIST_ROOM + 4 + BOSS_WIDTH + LIST_ROOM
	pane.split:SetRight(ns.Style.CONTENT_WIDTH - left - ns.Style.GAP)
	local region = pane.split.left
	instanceTable.frame:SetPoint("TOPLEFT", region, "TOPLEFT", ns.Style.PAD, -ns.Style.PAD - ns.Style.LIST_TOP)
	instanceTable.frame:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT", ns.Style.PAD, ns.Style.PAD)
	instanceTable.frame:SetWidth(INSTANCE_WIDTH + LIST_ROOM - 2 * ns.Style.PAD)
	bossTable.frame:SetPoint("TOPLEFT", instanceTable.frame, "TOPRIGHT", 4 + 2 * ns.Style.PAD, 0)
	bossTable.frame:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", -ns.Style.PAD, ns.Style.PAD)
	side = ns.Style.SidePane(pane.split.right)
	ns.Style.Fill(dropTable.frame, pane.split.right, DROPS_TOP)

	-- Instances of the kind shown, the one picked kept when it still is.
	local function ShowInstances(want)
		local list = {}
		local level = MyLevel()
		for _, r in ipairs(D.Instances()) do
			if r.raid == (db.kind == "raids") and (not db.near or D.Near(r, level) or r.area == want) then
				list[#list + 1] = r
			end
		end
		instances = list
		local pick
		for _, r in ipairs(list) do
			if r.area == (want or db.area) then
				pick = r
			end
		end
		pick = pick or list[1]
		instanceTable.selected = pick
		instanceTable:SetRows(list)
		instance = pick
		if pick then
			db.area = pick.area
			bosses = D.Bosses(pick.area)
			SelectBoss(db.boss)
		else
			bosses, boss, drops = {}, nil, {}
			bossTable:SetRows(bosses)
			ShowDrops()
			status:SetText("")
		end
	end

	-- In the band: dungeons or raids, near my level, which drops.
	local KINDS = { "dungeons", "raids" }
	local kinds = ns.Style.SubTabs(pane, { "Dungeons", "Raids" }, function(i)
		db.kind = KINDS[i]
		PanelTemplates_SetTab(pane, i)
		ShowInstances()
	end)
	PanelTemplates_SetTab(pane, db.kind == "raids" and 2 or 1)

	local near = ns.Style.Check(pane)
	near:SetPoint("LEFT", kinds[#kinds], "RIGHT", 14, 0)
	near.Text:SetText("Near my level")
	near:SetChecked(db.near and true or false)
	near:SetScript("OnClick", function(self)
		db.near = self:GetChecked() and true or nil
		ShowInstances()
	end)

	local show = CreateFrame("DropdownButton", nil, pane, "WowStyle1DropdownTemplate")
	show:SetWidth(130)
	ns.Style.InBandRight(show, pane)
	show:SetupMenu(function(_, rootMenu)
		for _, entry in ipairs(SHOW) do
			rootMenu:CreateRadio(entry[2], function() return db.show == entry[1] end, function()
				db.show = entry[1]
				ShowDrops()
			end)
		end
	end)
	pane.show = show

	function pane.Search()
		ShowDrops()
	end

	-- Opening: on the instance you are in, if any.
	function pane.Opened()
		local here = D.Here(D.Instances())
		if here then
			db.kind = here.raid and "raids" or "dungeons"
			PanelTemplates_SetTab(pane, here.raid and 2 or 1)
			if here.area ~= db.area then
				db.boss = nil
			end
		end
		ShowInstances(here and here.area)
	end

	-- Gear, level or weights changed: the marks again.
	function pane.Refresh()
		if boss then
			BuildDrops()
		end
	end

	-- An item the marks waited for has come.
	function D.Answered(id)
		if not waiting[id] then
			return false
		end
		waiting[id] = nil
		if not pane:IsVisible() then
			return false
		end
		if not D.redrawSoon then
			D.redrawSoon = true
			C_Timer.After(0.3, function()
				D.redrawSoon = false
				if pane:IsVisible() and not ns.Work.Busy("dungeon") then
					for _, entry in ipairs(drops) do
						if entry.judged == false then
							Judge(entry)
						end
					end
					ShowDrops()
				end
			end)
		end
		return true
	end

	-- ShowInstance shows an instance, and a boss of it by name (a Search
	-- page's link), whatever the kind and level filters.
	function pane.ShowInstance(area, bossName)
		pane.searchText = nil
		ns.SearchBox():SetText("")
		for _, r in ipairs(D.Instances()) do
			if r.area == area then
				db.kind = r.raid and "raids" or "dungeons"
				PanelTemplates_SetTab(pane, r.raid and 2 or 1)
			end
		end
		if area ~= db.area then
			db.boss = nil
		end
		db.boss = bossName or db.boss
		ShowInstances(area)
		instanceTable:Reveal(function(r) return r.area == area end)
		if boss then
			bossTable:Reveal(function(r) return r.name == boss.name end)
		end
	end

	ns.dungeonsPane = pane
	pane.instanceTable, pane.bossTable, pane.dropTable, pane.near, pane.status = instanceTable, bossTable, dropTable, near, status
	pane.chainButton, pane.addButton = chainButton, addButton
	if not D.Ready() then
		status:SetText("Needs ForeverData (a version with dungeon encounters).")
	end
	-- The Journal calls pane.Opened next, and on every opening after.
end

ns.Tab("dungeons", Make)
