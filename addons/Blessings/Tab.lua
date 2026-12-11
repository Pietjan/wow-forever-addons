-- The Blessings tab in the Cooldown Manager's settings: the assignment
-- window's contents on a page of that window.
--
-- Made as BuffNag makes its tab (seen working in game), for the same taint
-- reasons: nothing here writes into the game's own tables (the window's
-- fields, its tab list). The tab is built from the game's tab template for
-- the look but sits on a frame of ours, so the template does not add it to
-- the window's tab list; the window's pages are shown or hidden from hooks
-- that run after its own code.
--
-- BuffNag and CooldownNag add their own tabs the same way, CooldownNag's
-- under BuffNag's. This tab goes under the lowest of them, and opening any
-- of these pages hides the others.
local _, ns = ...

local settingsTab, page

-- The other tabs on that window, in the order they stack.
local OTHERS = {
	{ tab = "BuffNagSettingsTab", page = "BuffNagSettingsPanel" },
	{ tab = "CooldownNagSettingsTab", page = "CooldownNagSettingsPanel" },
}

local function ShowGamePages(settings)
	local mode = settings.displayMode
	if settings.CooldownScroll then
		settings.CooldownScroll:SetShown(mode ~= "groupBuffs")
	end
	if settings.GroupBuffFilter then
		settings.GroupBuffFilter:SetShown(mode == "groupBuffs")
	end
end

-- Puts the tab under the lowest tab already there.
local function Anchor(settings)
	local anchor
	for i = #OTHERS, 1, -1 do
		anchor = anchor or _G[OTHERS[i].tab]
	end
	anchor = anchor or settings.GroupBuffsTab or settings.AurasTab or settings.SpellsTab
	settingsTab:ClearAllPoints()
	if anchor then
		settingsTab:SetPoint("TOP", anchor, "BOTTOM", 0, -3)
	else
		settingsTab:SetPoint("TOPLEFT", settings, "TOPRIGHT", 0, -250)
	end
end

local function HidePage(settings)
	if page and page:IsShown() then
		page:Hide()
		settingsTab:SetChecked(false)
		if settings then
			ShowGamePages(settings)
		end
	end
end

function ns.ShowTabPage()
	local settings = CooldownViewerSettings
	if not (settings and page) then
		return
	end
	for _, tab in ipairs(settings.TabButtons or {}) do
		tab:SetChecked(false)
	end
	-- The other addons' pages and tabs, when they are installed.
	for _, other in ipairs(OTHERS) do
		if _G[other.page] then
			_G[other.page]:Hide()
		end
		if _G[other.tab] then
			_G[other.tab]:SetChecked(false)
		end
	end
	settingsTab:SetChecked(true)
	if settings.CooldownScroll then
		settings.CooldownScroll:Hide()
	end
	if settings.GroupBuffFilter then
		settings.GroupBuffFilter:Hide()
	end
	if CooldownViewerSettingsEditAlert then
		CooldownViewerSettingsEditAlert:Hide()
	end
	ns.HideGridWindow()
	ns.AttachGrid(page)
	page:Show()
	ns.DrawGrid()
end

-- /bless while the page is open: the contents move to the window, so the
-- settings go back to the game's own page.
function ns.CloseTabPage()
	HidePage(CooldownViewerSettings)
end

function ns.HookSettings()
	local settings = CooldownViewerSettings
	if not settings or settingsTab or not ns.AttachGrid then
		return
	end
	page = CreateFrame("Frame", "BlessingsSettingsPanel", settings)
	page:SetPoint("TOPLEFT", 17, -72)
	page:SetPoint("BOTTOMRIGHT", -30, 29)
	page:Hide()

	local holder = CreateFrame("Frame", "BlessingsSettingsTabHolder", settings)
	holder:SetSize(1, 1)
	holder:SetPoint("TOPLEFT")
	local ok = pcall(function()
		settingsTab = CreateFrame("Frame", "BlessingsSettingsTab", holder, "CooldownViewerSettingsTabTemplate")
	end)
	if not ok or not settingsTab then
		settingsTab = nil
		ns.Print("could not add a tab to the Cooldown Manager settings; /bless opens the window")
		return
	end
	settingsTab.tooltipText = "Blessings: who gives which blessing"
	settingsTab.Icon:SetSize(34, 34)
	local info = C_Spell.GetSpellInfo(20217) -- Blessing of Kings
	settingsTab.Icon:SetTexture(info and info.iconID or 135995)
	settingsTab.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	settingsTab:SetChecked(false)
	Anchor(settings)
	if settingsTab.SetCustomOnMouseUpHandler then
		settingsTab:SetCustomOnMouseUpHandler(function(_, button, upInside)
			if button == "LeftButton" and upInside then
				ns.ShowTabPage()
			end
		end)
	end

	-- A game tab clicked: its page back, ours away.
	hooksecurefunc(settings, "SetDisplayMode", function(self)
		if page:IsShown() then
			HidePage(self)
			for _, tab in ipairs(self.TabButtons or {}) do
				tab:SetChecked(tab.displayMode == self.displayMode)
			end
		end
	end)
	settings:HookScript("OnHide", function(self)
		HidePage(self)
	end)
	-- The others may make their tabs after ours: place ours again each
	-- time, and give way when one of their pages opens.
	local hooked = {}
	settings:HookScript("OnShow", function(self)
		Anchor(self)
		for _, other in ipairs(OTHERS) do
			local otherPage = _G[other.page]
			if otherPage and not hooked[other.page] then
				hooked[other.page] = true
				otherPage:HookScript("OnShow", function()
					HidePage(nil)
				end)
			end
		end
	end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, event, name)
	if event == "PLAYER_LOGIN" or name == "Blizzard_CooldownViewer" then
		ns.HookSettings()
	end
end)
