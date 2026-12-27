-- BulkOutbox, the box in which a character is typed by name, with the names
-- that fit under it (Names.lua). A frame of the addon's own, not one of the
-- game's dialogs: their text box brings the game's completion along.
--
--   Enter, Okay   takes the marked line; the last line is what was typed
--   Tab, arrows   mark another
--   click         takes that line
--   Escape        closes

local _, ns = ...

local WIDTH, ROW, ROWS = 340, 18, 8
local LIST_TOP = 104

local box -- the window
local item, onDone
local lines = {} -- { name, from, typed } on screen
local marked = 1
local reading = false -- names are still coming in

local function Mark(index)
	marked = index
	for i, row in ipairs(box.rows) do
		row.mark:SetShown(i == marked and lines[i] ~= nil)
	end
end

local function Trim(text)
	return ((text or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "))
end

-- Fills the list. keep: the mark stays on its name (more names have come
-- in), else it goes to the best one.
local function Fill(keep)
	local text = Trim(box.edit:GetText())
	local before = keep and lines[marked]
	local found, total = ns.MatchNames(text, ROWS - 1)
	lines = {}
	local exact = false
	for _, entry in ipairs(found) do
		lines[#lines + 1] = { name = entry.name, from = entry.from }
		exact = exact or entry.lower == text:lower()
	end
	if text ~= "" and not exact then
		lines[#lines + 1] = { name = text, typed = true }
	end
	for i, row in ipairs(box.rows) do
		local line = lines[i]
		row:SetShown(line ~= nil)
		if line then
			row.name:SetText(line.typed and ('"%s", as typed'):format((line.name:gsub("|", "||"))) or line.name)
			row.from:SetText(line.from or "")
		end
	end
	local at = 1
	for i, line in ipairs(lines) do
		if before and line.name == before.name and line.typed == before.typed then
			at = i
		end
	end
	Mark(at)
	if box.wrong then
		box.hint:SetText("|cffff5555" .. box.wrong .. "|r")
	elseif text == "" then
		box.hint:SetText("Part of a name is enough for your guild, communities and friends.")
	elseif total > #found then
		box.hint:SetText(("%d more: type on."):format(total - #found))
	elseif #found == 0 and reading then
		box.hint:SetText("Reading your guild, communities and friends...")
	elseif #found == 0 then
		box.hint:SetText("Not in your guild, communities or friends: check the spelling.")
	else
		box.hint:SetText("")
	end
end

local function Take(index)
	local line = lines[index]
	if not line then
		return
	end
	local wrong = onDone(line.name)
	if wrong then
		box.wrong = wrong
		Fill(true)
	else
		box:Hide()
	end
end

local function Step(by)
	if #lines > 0 then
		Mark((marked - 1 + by) % #lines + 1)
	end
end

local function MakeRow(index)
	local row = CreateFrame("Button", nil, box)
	row:SetHeight(ROW)
	row:SetPoint("TOPLEFT", 14, -LIST_TOP - (index - 1) * ROW)
	row:SetPoint("RIGHT", -14, 0)
	row.light = row:CreateTexture(nil, "HIGHLIGHT")
	row.light:SetAllPoints()
	row.light:SetColorTexture(1, 1, 1, 0.12)
	row.mark = row:CreateTexture(nil, "BACKGROUND")
	row.mark:SetAllPoints()
	row.mark:SetColorTexture(1, 0.82, 0, 0.25)
	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	row.name:SetPoint("LEFT", 6, 0)
	row.name:SetWidth(180)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.from = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	row.from:SetPoint("RIGHT", -6, 0)
	row.from:SetWidth(110)
	row.from:SetJustifyH("RIGHT")
	row.from:SetWordWrap(false)
	row:SetScript("OnClick", function() Take(index) end)
	return row
end

local function Make(parent)
	box = CreateFrame("Frame", "BulkOutboxNameFrame", parent, "DefaultPanelTemplate")
	box:Hide()
	box:SetSize(WIDTH, LIST_TOP + ROWS * ROW + 44)
	box:SetPoint("TOP", parent, "TOP", 0, -60)
	box:SetFrameStrata("DIALOG")
	box:SetToplevel(true)
	box:EnableMouse(true)
	box.TitleContainer.TitleText:SetText("Another character")

	box.question = box:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	box.question:SetPoint("TOPLEFT", 16, -34)
	box.question:SetPoint("RIGHT", -16, 0)
	box.question:SetJustifyH("LEFT")
	box.question:SetWordWrap(false)

	box.edit = CreateFrame("EditBox", nil, box, "InputBoxTemplate")
	box.edit:SetHeight(22)
	box.edit:SetPoint("TOPLEFT", 22, -52)
	box.edit:SetPoint("RIGHT", -16, 0)
	box.edit:SetAutoFocus(false)
	box.edit:SetMaxLetters(48)
	box.edit:SetAltArrowKeyMode(false)
	box.edit:SetScript("OnTextChanged", function()
		box.wrong = nil
		Fill()
	end)
	box.edit:SetScript("OnEnterPressed", function() Take(marked) end)
	box.edit:SetScript("OnEscapePressed", function() box:Hide() end)
	box.edit:SetScript("OnTabPressed", function() Step(IsShiftKeyDown() and -1 or 1) end)
	box.edit:SetScript("OnArrowPressed", function(_, key)
		if key == "UP" or key == "DOWN" then
			Step(key == "UP" and -1 or 1)
		end
	end)

	box.hint = box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	box.hint:SetPoint("TOPLEFT", 16, -78)
	box.hint:SetPoint("RIGHT", -16, 0)
	box.hint:SetHeight(24)
	box.hint:SetJustifyH("LEFT")

	box.rows = {}
	for i = 1, ROWS do
		box.rows[i] = MakeRow(i)
	end

	local function Button(text, onClick)
		local button = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
		button:SetSize(90, 22)
		button:SetText(text)
		button:SetScript("OnClick", onClick)
		return button
	end
	Button(OKAY or "Okay", function() Take(marked) end):SetPoint("BOTTOMRIGHT", box, "BOTTOM", -4, 12)
	Button(CANCEL or "Cancel", function() box:Hide() end):SetPoint("BOTTOMLEFT", box, "BOTTOM", 4, 12)

	-- The names are read while the box is open, and again when the game has
	-- loaded more of them.
	local more = false
	box:SetScript("OnShow", function()
		reading, more = true, false
		ns.FindNames()
		box:RegisterEvent("CLUB_MEMBERS_UPDATED")
		box:RegisterEvent("GUILD_ROSTER_UPDATE")
	end)
	box:SetScript("OnEvent", function() more = true end)
	box:SetScript("OnUpdate", function()
		if reading then
			reading = ns.ReadNames()
			Fill(true)
		elseif more then
			reading, more = true, false
			ns.FindNames(true)
		end
	end)
	box:SetScript("OnHide", function()
		reading = false
		box:UnregisterAllEvents()
		box:Hide() -- also when it went with the window it belongs to
		ns.LeaveNames()
	end)
end

-- Asks who gets an item. done(name) gives what is wrong with the name, or
-- nil when it was taken.
function ns.AskName(forItem, parent, done)
	if not box then
		Make(parent)
	end
	box:Hide()
	item, onDone, lines, box.wrong = forItem, done, {}, nil
	box.question:SetText(("Who should get %s?"):format(item.name))
	box:Show()
	box.edit:SetText("")
	Fill()
	box.edit:SetFocus()
end
