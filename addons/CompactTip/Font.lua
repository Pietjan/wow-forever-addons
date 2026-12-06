-- CompactTip: the tooltip body in Arial Narrow, the heading left in Friz
-- Quadrata.
--
-- The game draws a tooltip's first line with the font object
-- GameTooltipHeaderText and every other line with GameTooltipText (or
-- GameTooltipTextSmall for small lines). Setting a new font on a font object
-- changes every font string that uses it, so this changes the body lines of
-- every tooltip and leaves the heading as it is. Outside tooltips these two
-- objects are only used by tooltip-style frames (map quest offers, the
-- auction house buy tooltip, widget lines in tooltips).
--
-- Arial Narrow is narrower than Friz Quadrata at the same size, so the sizes
-- here are a point larger than the game's (12 and 10).

local FONT = "Fonts\\ARIALN.TTF"
local BODY_SIZE = 13
local SMALL_SIZE = 11
local FLAGS = "" -- "OUTLINE" or "THICKOUTLINE" for heavier text
-- Extra pixels between the lines of a wrapped description, so a paragraph
-- is not tighter than the separate lines above it.
local SPACING = 2
-- A solid black shadow one pixel down and right makes the thin face read
-- heavier and stays sharp, where an outline smears at this size.
local SHADOW_X, SHADOW_Y = 1, -1

for _, font in ipairs({
	{ GameTooltipText, BODY_SIZE },
	{ GameTooltipTextSmall, SMALL_SIZE },
}) do
	local object, size = font[1], font[2]
	object:SetFont(FONT, size, FLAGS)
	object:SetSpacing(SPACING)
	object:SetShadowColor(0, 0, 0, 1)
	object:SetShadowOffset(SHADOW_X, SHADOW_Y)
end

-- Extra pixels above some lines: the line under the title, and the line
-- the quest lines start on in a unit tooltip (CompactTip.lua notes which).
--
-- The game places every line under the one before and sizes the tooltip
-- itself. After every Show this puts back any line it moved for an earlier
-- tooltip (the game reuses its lines), measures how far the last line sits
-- above the tooltip's bottom edge, moves the lines down and grows the
-- tooltip by however much that gap shrank, so the bottom margin stays what
-- the game gave this tooltip.
-- Not known: whether the game counts a moved line in its own height when a
-- tooltip is shown again. If it does, tooltips get the gap too much room at
-- the bottom, and the SetHeight below has to go.
local TITLE_GAP = 4
local QUEST_GAP = 4

local _, ns = ...

local IsSecret = issecretvalue or function()
	return false
end

-- A line 2 that is blank or starts with a line break already leaves a gap
-- of the game's own: a recipe's line 2 is "\nSoothing Turtle Bisque", seen
-- in game 2026-12-06. No more is added under the title then.
local function OwnGap(line)
	local text = line:GetText()
	return IsSecret(text) or not text or not text:find("%S") or text:find("^%s*\n")
end

-- Any of these may be secret: tooltip anchors read back through GetPoint
-- are secret on world-cursor tooltips (BugGrabber, 2026-12-06: point,
-- relativePoint and x came back secret and SetPoint refused them).
local function Readable(...)
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		if value == nil or IsSecret(value) then
			return false
		end
	end
	return true
end

-- A line's anchor as the game set it, stored the first time it can be read
-- whole and unmoved; only these stored values are ever passed to SetPoint.
local function Anchor(state, line, above)
	local anchor = state.anchor[line]
	if anchor then
		return anchor
	end
	local point, relative, relativePoint, x, y = line:GetPoint(1)
	if not Readable(point, relative, relativePoint, x, y) or relative ~= above then
		return nil
	end
	anchor = { point = point, relative = relative, relativePoint = relativePoint, x = x, y = y }
	state.anchor[line] = anchor
	return anchor
end

local function Space(tooltip, state)
	local name = tooltip:GetName()
	-- Lines moved for an earlier tooltip go back to the game's offset.
	for line in pairs(state.moved) do
		local a = state.anchor[line]
		line:SetPoint(a.point, a.relative, a.relativePoint, a.x, a.y)
	end
	wipe(state.moved)

	local count = tooltip:NumLines()
	local gaps = {}
	if count >= 2 and not OwnGap(_G[name .. "TextLeft2"]) then
		gaps[2] = TITLE_GAP
	end
	local quest = tooltip == GameTooltip and ns.questStart
	if quest and quest >= 2 and quest <= count then
		gaps[quest] = math.max(gaps[quest] or 0, QUEST_GAP)
	end
	if not next(gaps) then
		return
	end

	local last = _G[name .. "TextLeft" .. count]
	local bottom, before = tooltip:GetBottom(), last and last:GetBottom()
	if not Readable(bottom, before) then
		return
	end
	for index, gap in pairs(gaps) do
		local line, above = _G[name .. "TextLeft" .. index], _G[name .. "TextLeft" .. (index - 1)]
		local a = line and line:IsShown() and Anchor(state, line, above)
		if a then
			line:SetPoint(a.point, a.relative, a.relativePoint, a.x, a.y - gap)
			state.moved[line] = true
		end
	end
	local after, height = last:GetBottom(), tooltip:GetHeight()
	if Readable(after, height) and before - after > 0.5 then
		tooltip:SetHeight(height + before - after)
	end
end

-- The compare tooltips (ShoppingTooltip1/2, and ItemRefShoppingTooltip1/2
-- beside a clicked link) are frames of their own.
for _, name in ipairs({
	"GameTooltip",
	"ItemRefTooltip",
	"ShoppingTooltip1",
	"ShoppingTooltip2",
	"ItemRefShoppingTooltip1",
	"ItemRefShoppingTooltip2",
}) do
	local tooltip = _G[name]
	if tooltip then
		local state = { anchor = {}, moved = {} }
		hooksecurefunc(tooltip, "Show", function(self)
			Space(self, state)
		end)
	end
end
