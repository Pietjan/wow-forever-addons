-- AltNag, the popups: while resting, what needs doing also shows as the
-- game's own alert popups, the "New Recipe Learned" kind, stacked with the
-- game's other popups and moved with them (ToastAnchor). One per ready
-- cooldown, one per cooldown that comes ready within the "soon" hours, and
-- one per character with mail running out within the warning days ("Mail
-- will be deleted" when the game deletes one of them).
--
-- When: as you start resting (entering an inn or a city, or logging in
-- there), for all that is due; while resting, for each cooldown as it comes
-- ready. The same thing does not pop up again within the hour, so walking in
-- and out of an inn does not repeat them. Never in combat.
--
-- Click a popup for the list; right-click closes it; hovering holds it.
--
-- How: a queue of AltNag's own on the game's AlertFrame
-- (AlertFrame:AddQueuedAlertFrameSubSystem), made the first time a popup is
-- due, with the game's NewRecipeLearnedAlertFrameTemplate. The popups are
-- AltNag's frames; nothing of the game's own popups is changed.

local _, ns = ...

local TEMPLATE = "NewRecipeLearnedAlertFrameTemplate"
local AGAIN = 3600 -- seconds before the same thing pops up again
local MAX_SHOWN, MAX_QUEUED = 3, 12
local MAILBOX_ICON = "Interface\\Icons\\INV_Letter_15"
local ROUND = "Interface\\CharacterFrame\\TempPortraitAlphaMask" -- the template's round icon, as the game sets it

local queue -- nil: not made yet; false: the game would not make it
local popped = {} -- thing -> when it last popped up, this session

local function Click(self, button, down)
	-- Right-click: the game's own handler closes it.
	if AlertFrame_OnClick and AlertFrame_OnClick(self, button, down) then
		return
	end
	if ns.Show then
		ns.Show()
	end
end

local function SetUp(frame, toast)
	frame.Icon:SetTexture(toast.icon)
	if frame.Icon.SetMask then
		frame.Icon:SetMask(ROUND)
	end
	frame.Title:SetText(toast.title)
	frame.Name:SetText(toast.name)
	frame:SetScript("OnClick", Click)
	if PlaySound and SOUNDKIT and SOUNDKIT.UI_PROFESSIONS_NEW_RECIPE_LEARNED_TOAST then
		PlaySound(SOUNDKIT.UI_PROFESSIONS_NEW_RECIPE_LEARNED_TOAST)
	end
end

local function Queue()
	if queue == nil then
		queue = false
		if AlertFrame and AlertFrame.AddQueuedAlertFrameSubSystem then
			local ok, made = pcall(AlertFrame.AddQueuedAlertFrameSubSystem, AlertFrame, TEMPLATE, SetUp, MAX_SHOWN, MAX_QUEUED)
			if ok and type(made) == "table" and made.AddAlert then
				queue = made
			end
		end
	end
	return queue or nil
end

local function CanShow()
	return IsResting and IsResting() and not (InCombatLockdown and InCombatLockdown())
end

local function Pop(id, toast, now)
	if popped[id] and now - popped[id] < AGAIN then
		return
	end
	local q = Queue()
	if not q then
		return
	end
	local ok, added = pcall(q.AddAlert, q, toast)
	if ok and added ~= false then
		popped[id] = now
	end
end

local function CooldownToast(r)
	local cd = r.cd
	local icon = (cd.spell and C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(cd.spell))
		or (cd.item and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(cd.item))
	return { icon = icon, title = "Ready on " .. r.name, name = r.row }
end

local function ComingToast(c, now)
	local toast = CooldownToast(c)
	toast.title = "Ready in " .. ns.Span(c.cd.readyAt - now)
	toast.name = c.row .. "\n" .. c.name
	return toast
end

local function MailToast(s, now)
	return {
		icon = MAILBOX_ICON,
		title = s.deletes and "|cffff4040Mail will be deleted|r" or "Mail running out",
		name = ("%s\n%d mail%s, first in %s"):format(s.name, s.n, s.n == 1 and "" or "s", ns.Span(s.first - now)),
	}
end

-- Resting has begun (or the login notice ran while resting): all that is due.
function ns.RestStarted()
	if not ns.db or not CanShow() then
		return
	end
	local now = ns.Now()
	local ready, soon, coming = ns.Due(now)
	for _, r in ipairs(ready) do
		Pop("cd:" .. r.key .. ":" .. r.row, CooldownToast(r), now)
	end
	for _, c in ipairs(coming) do
		Pop("soon:" .. c.key .. ":" .. c.row, ComingToast(c, now), now)
	end
	for _, s in ipairs(soon) do
		Pop("mail:" .. s.key, MailToast(s, now), now)
	end
end

-- Cooldowns that have just come ready ({ key, name, row, cd }), while resting.
function ns.ToastReady(list)
	if not CanShow() then
		return
	end
	local now = ns.Now()
	for _, r in ipairs(list) do
		Pop("cd:" .. r.key .. ":" .. r.row, CooldownToast(r), now)
	end
end
