-- BulkOutbox, the bags and the sending. Rules.lua says what goes where;
-- BulkOutbox.lua draws the window.
--
-- What sending in bulk has to get right, and how it is done here:
--
-- - One mail at a time. The next one is made only when the game has said
--   the last one went (MAIL_SEND_SUCCESS), no mail command is pending, and
--   the stacks that were in it are gone from the bags.
-- - Bag slots are never kept. The bags are read again before each mail, and
--   a stack is attached only if it is an unbound, unlocked stack of an item
--   that is ticked for this character at that moment.
-- - Items are put in the letter by picking them up and dropping them there,
--   never by "using" them: used away from a letter, a potion is drunk.
-- - Before a mail is sent, what the game says is in the letter is compared
--   with what was put there. Anything else in it, and nothing is sent.
-- - An item the game will not take in a letter (conjured, for one) is put
--   back and left alone for the rest of the run.
-- - No gold and no C.O.D. is ever sent: both are set to 0 for each mail.
-- - A mail that is refused is not tried again: that character is left out
--   for the rest of the run. One that is neither confirmed nor refused
--   stops the run, as it may still have gone.
-- - It does not start while the letter holds items or text of your own.
-- - Closing the mailbox, leaving the Send Mail tab or closing the list
--   stops the run. What was in the unsent letter goes back to the bags.
--
-- Every run leaves a trace in the saved variable BulkOutboxDB.runs, with
-- the seconds since it began. The last few are kept. It is there to read
-- when a run went wrong; nothing in the game shows it.

local ADDON, ns = ...
local IsSecret = issecretvalue or function() return false end

local SLOTS = ATTACHMENTS_MAX_SEND or 12
local LAST_BAG = NUM_TOTAL_EQUIPPED_BAG_SLOTS or 5 -- 5 is the reagent bag
local PAUSE = 0.15 -- between mails, as BulkInbox between takes
local ATTACH_TIMEOUT = 1 -- for the letter to show what was put in it
local SETTLE_TIMEOUT = 3 -- for sent stacks to leave the bags
local SEND_TIMEOUT = 15 -- no answer either way
local KEEP_RUNS = 20
local KEEP_LINES = 400 -- per run
local MAX_SUBJECT = 60

ns.atMailbox = false
ns.status = ""
ns.items = {} -- { id, name, link, icon, quality, count, stacks, to, ticked, why, ... }, by name

local run -- the sending in progress, nil when idle
local questItems = {}

local function Trace(text, ...)
	if run and #run.log < KEEP_LINES then
		run.log[#run.log + 1] = ("%.2f "):format(GetTime() - run.startedAt) .. text:format(...)
	end
end

local function Changed()
	if ns.Changed then
		ns.Changed()
	end
end

-- Reads the bags into ns.items: one entry per item, with its unbound stacks.
local function ReadBags()
	local items, byID = {}, {}
	if ns.atMailbox and ns.known then
		for bag = 0, LAST_BAG do
			for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
				local info = C_Container.GetContainerItemInfo(bag, slot)
				local id = info and info.itemID
				if id and not info.isBound then
					local item = byID[id]
					if not item then
						local _, _, _, equip, icon, class, subclass = C_Item.GetItemInfoInstant(id)
						local link = info.hyperlink
						local name = info.itemName or (type(link) == "string" and link:match("%[(.-)%]")) or ("item " .. id)
						item = {
							id = id, name = name, link = link, icon = info.iconFileID or icon, quality = info.quality or 1,
							class = class or 15, subclass = subclass or 0, equip = equip, count = 0, stacks = {},
						}
						byID[id] = item
						items[#items + 1] = item
					end
					local count = info.stackCount or 1
					item.count = item.count + count
					item.stacks[#item.stacks + 1] = { id = id, bag = bag, slot = slot, count = count, locked = info.isLocked }
				end
			end
		end
	end
	for _, item in ipairs(items) do
		item.to, item.ticked, item.why = ns.Decide(item, questItems)
	end
	table.sort(items, function(a, b)
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.id < b.id
	end)
	ns.items = items
	return items
end

-- What would be sent: { [key] = { items, stacks, mails } } and the total of mails.
function ns.Plan()
	local plan, mails = {}, 0
	for _, item in ipairs(ns.items) do
		if item.ticked then
			local part = plan[item.to] or { items = 0, stacks = 0, mails = 0 }
			plan[item.to] = part
			part.items = part.items + 1
			part.stacks = part.stacks + #item.stacks
		end
	end
	for _, part in pairs(plan) do
		part.mails = math.ceil(part.stacks / SLOTS)
		mails = mails + part.mails
	end
	return plan, mails
end

function ns.Running()
	return run ~= nil
end

-- "Sending mail 2 of 5 to Lynn Encloth..."
function ns.Progress()
	if not run then
		return ""
	elseif run.asking then
		return "The game asks you to confirm this mail."
	end
	return ("Sending mail %d of %d%s..."):format(math.min(run.sent + 1, run.mails), run.mails,
		run.mail and (" to " .. ns.NameOf(run.mail.to)) or "")
end

local function LetterEmpty()
	for i = 1, SLOTS do
		if HasSendMailItem(i) then
			return false
		end
	end
	return true
end

local function EmptyLetter()
	for i = 1, SLOTS do
		if HasSendMailItem(i) then
			ClickSendMailItemButton(i, true)
		end
	end
	if CursorHasItem() then
		ClearCursor()
	end
end

local driver = CreateFrame("Frame")

function ns.Stop(why)
	if not run then
		return
	end
	-- A mail that has been handed to the game is the game's; only a letter
	-- still being filled is emptied.
	if ns.atMailbox and not (run.mail and run.mail.sentAt) then
		EmptyLetter()
	end
	local parts = { ("Sent %d %s."):format(run.sent, run.sent == 1 and "mail" or "mails") }
	if run.mail and run.mail.sentAt and not run.mail.sent and not run.mail.refused then
		parts[1] = (parts[1]:gsub("%.$", ", and one more was on its way."))
	end
	if why then
		parts[#parts + 1] = why
	end
	for _, text in ipairs(run.refused) do
		parts[#parts + 1] = text
	end
	if #run.unmailable > 0 then
		parts[#parts + 1] = "Cannot be mailed: " .. table.concat(run.unmailable, ", ") .. "."
	end
	ns.status = table.concat(parts, " ")
	Trace("stop: %s", ns.status)
	run = nil
	driver:SetScript("OnUpdate", nil)
	ReadBags()
	Changed()
end

-- The next mail: who it is for and up to 12 stacks. Second value: true when
-- there is something to send that is still locked.
local function NextMail()
	local to, stacks, locked = nil, {}, false
	for _, other in ipairs(run.order) do
		if not run.skip[other] then
			for _, item in ipairs(ns.items) do
				if item.ticked and item.to == other and not run.failedItem[item.id] then
					for _, stack in ipairs(item.stacks) do
						if stack.locked then
							locked = true
						elseif #stacks < SLOTS then
							stack.name = item.name
							stacks[#stacks + 1] = stack
						end
					end
				end
			end
			if #stacks > 0 then
				to = other
				break
			end
		end
	end
	return to and { to = to, stacks = stacks } or nil, locked
end

local function Fail(item)
	if not run.failedItem[item.id] then
		run.failedItem[item.id] = true
		run.unmailable[#run.unmailable + 1] = item.name
		Trace("not taken in a letter: item %d %s", item.id, item.name)
	end
end

local function Fill(mail)
	local put = {}
	for _, stack in ipairs(mail.stacks) do
		if not run.failedItem[stack.id] then
			ClearCursor()
			C_Container.PickupContainerItem(stack.bag, stack.slot)
			local held = CursorHasItem()
			if held then
				ClickSendMailItemButton(#put + 1)
			end
			if not held or CursorHasItem() then -- the letter did not take it
				ClearCursor()
				Fail(stack)
			else
				put[#put + 1] = stack
			end
		end
	end
	mail.stacks = put
	mail.filledAt = GetTime()
end

-- Is what is in the letter what was put there? "ok", "wait" (something is
-- not in it yet) or "wrong".
local function Compare(mail)
	local answer = "ok"
	for i = 1, SLOTS do
		local stack = mail.stacks[i]
		if HasSendMailItem(i) then
			local _, id, _, count = GetSendMailItem(i)
			if not stack or id ~= stack.id or count ~= stack.count then
				return "wrong"
			end
		elseif stack then
			answer = "wait"
		end
	end
	return answer
end

local function Subject(mail)
	local first, kinds, seen = mail.stacks[1], 0, {}
	for _, stack in ipairs(mail.stacks) do
		if not seen[stack.id] then
			seen[stack.id] = true
			kinds = kinds + 1
		end
	end
	local more = kinds > 1 and (" and %d more"):format(kinds - 1) or ""
	return first.name:sub(1, MAX_SUBJECT - #more) .. more
end

local function Settled(stacks)
	for _, stack in ipairs(stacks) do
		local info = C_Container.GetContainerItemInfo(stack.bag, stack.slot)
		if info and info.itemID == stack.id then
			return false
		end
	end
	return true
end

local function Advance()
	if not run then
		return
	end
	if not ns.atMailbox then
		return ns.Stop("Mailbox closed.")
	end
	local now, mail = GetTime(), run.mail

	if mail and mail.sentAt then
		if mail.sent then
			if not Settled(mail.stacks) and now - mail.sent < SETTLE_TIMEOUT then
				return
			end
			run.mail, run.nextAt = nil, now + PAUSE
			ReadBags()
			Changed()
		elseif mail.refused then
			Trace("refused: %s", mail.refused)
			run.skip[mail.to] = true
			run.refused[#run.refused + 1] = ("%s: %s"):format(ns.NameOf(mail.to), mail.refused)
			run.mail, run.nextAt = nil, now + PAUSE
			EmptyLetter()
			ReadBags()
			Changed()
		elseif not run.asking and now - mail.sentAt > SEND_TIMEOUT then
			ns.Stop(("No answer about the mail to %s: look in its mailbox before sending again."):format(ns.NameOf(mail.to)))
		end
		return
	end
	if C_Mail.IsCommandPending() or now < run.nextAt then
		if now - run.nextAt > SEND_TIMEOUT then
			ns.Stop("The mail server is not answering.")
		end
		return
	end

	if not mail then
		ReadBags()
		local locked
		mail, locked = NextMail()
		if not mail then
			if locked and now - run.nextAt < SETTLE_TIMEOUT then
				return
			end
			return ns.Stop(locked and "Some items are locked by the game." or nil)
		end
		run.mail = mail
		Fill(mail)
		Changed()
	end
	local letter = Compare(mail)
	if letter == "wait" then
		if now - mail.filledAt < ATTACH_TIMEOUT then
			return
		end
		for i, stack in ipairs(mail.stacks) do
			if not HasSendMailItem(i) then
				Fail(stack)
			end
		end
	elseif letter == "wrong" then
		return ns.Stop("The letter holds something else than was put in it.")
	end
	if letter == "wait" or #mail.stacks == 0 then
		-- Without what it would not take, from the start.
		EmptyLetter()
		run.mail, run.nextAt = nil, now + PAUSE
		return
	end
	local price = GetSendMailPrice()
	if price > GetMoney() then
		return ns.Stop("Not enough money for postage.")
	end
	SetSendMailMoney(0)
	SetSendMailCOD(0)
	mail.sentAt = now
	Trace("send: %d stacks to %s, postage %d", #mail.stacks, mail.to, price)
	for i, stack in ipairs(mail.stacks) do
		Trace("  %d: item %d x%d %s", i, stack.id, stack.count, stack.name)
	end
	SendMail(ns.NameOf(mail.to), Subject(mail), "")
end

-- Sends everything ticked, or only what is ticked for one character.
function ns.Start(only)
	if run or not ns.atMailbox or not ns.known then
		return
	end
	ReadBags()
	local plan = ns.Plan()
	local order, mails = {}, 0
	for _, other in ipairs(ns.known.others) do
		if plan[other.key] and (not only or only == other.key) then
			order[#order + 1] = other.key
			mails = mails + plan[other.key].mails
		end
	end
	if #order == 0 then
		return
	end
	if not LetterEmpty() or (SendMailBodyEditBox and SendMailBodyEditBox:GetText() or "") ~= "" then
		ns.status = "There is a letter of your own in the Send Mail tab: send or empty it first."
		return Changed()
	elseif CursorHasItem() then
		ns.status = "Put down the item you are holding first."
		return Changed()
	end
	ns.status = ""
	run = {
		order = order, mails = mails, sent = 0, nextAt = GetTime(), startedAt = GetTime(),
		skip = {}, refused = {}, failedItem = {}, unmailable = {}, log = {},
	}
	ns.db.runs = type(ns.db.runs) == "table" and ns.db.runs or {}
	local runs = ns.db.runs
	runs[#runs + 1] = { date = date("%Y-%m-%d %H:%M:%S"), from = ns.known.me, log = run.log }
	while #runs > KEEP_RUNS do
		table.remove(runs, 1)
	end
	Trace("start: %d mails to %s", mails, table.concat(order, ", "))
	driver:SetScript("OnUpdate", Advance)
	Advance()
	Changed()
end

-- What is ticked, or who gets it, has changed.
function ns.Refresh()
	ReadBags()
	Changed()
end

local function Learn()
	ns.RecordSelf()
	ns.Learn()
	questItems = ns.QuestItems()
	ReadBags()
end

local function Text(v)
	return type(v) == "string" and not IsSecret(v) and v or nil
end

for _, event in ipairs({
	"ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD", "MAIL_SHOW", "MAIL_CLOSED",
	"MAIL_SEND_SUCCESS", "MAIL_FAILED", "UI_ERROR_MESSAGE", "BAG_UPDATE_DELAYED",
	"ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}) do
	driver:RegisterEvent(event)
end
-- Sent when the game wants a click of yours before a mail goes out (to a
-- stranger). Not certain that an addon may listen to them.
for _, event in ipairs({ "SECURE_TRANSFER_CONFIRM_SEND_MAIL", "SECURE_TRANSFER_CANCEL" }) do
	pcall(driver.RegisterEvent, driver, event)
end

driver:SetScript("OnEvent", function(_, event, first, second)
	local mail = run and run.mail
	local sending = mail and mail.sentAt and not mail.sent
	if event == "ADDON_LOADED" then
		if first == ADDON then
			ns.Load()
		end
	elseif event == "PLAYER_LOGIN" then
		C_Timer.After(5, ns.RecordSelf) -- once Syndicator and the skills are there
	elseif event == "PLAYER_LEVEL_UP" then
		C_Timer.After(1, ns.RecordSelf) -- UnitLevel lags behind the event
	elseif event == "MAIL_SHOW" then
		ns.atMailbox, ns.status = true, ""
		Learn()
		Changed()
	elseif event == "MAIL_CLOSED" or event == "PLAYER_ENTERING_WORLD" then
		-- MAIL_CLOSED is not certain to come when a loading screen takes
		-- the mailbox away, so entering the world counts as closing it.
		ns.atMailbox = false
		ns.Stop("Mailbox closed.")
		ReadBags()
		Changed()
	elseif event == "BAG_UPDATE_DELAYED" then
		if ns.atMailbox and not run then
			ReadBags()
			Changed()
		end
	elseif event == "MAIL_SEND_SUCCESS" then
		if sending then
			Trace("MAIL_SEND_SUCCESS")
			mail.sent = GetTime()
			run.asking = nil
			run.sent = run.sent + 1
			Changed()
		end
	elseif event == "UI_ERROR_MESSAGE" then
		if sending and Text(second) then
			Trace("UI_ERROR_MESSAGE %q", second)
			mail.error = second
		end
	elseif event == "MAIL_FAILED" then
		if sending then
			Trace("MAIL_FAILED")
			mail.refused = mail.error or "the game refused the mail."
		end
	elseif event == "SECURE_TRANSFER_CONFIRM_SEND_MAIL" then
		if sending then
			Trace(event)
			run.asking = true
			Changed()
		end
	elseif event == "SECURE_TRANSFER_CANCEL" then
		if sending and run.asking then
			Trace(event)
			run.asking = nil
			mail.refused = "not confirmed."
		end
	elseif run and first == ADDON then -- ADDON_ACTION_BLOCKED or _FORBIDDEN
		Trace("%s %s", event, tostring(second))
		if mail then
			mail.sentAt = nil -- it did not go: empty the letter
		end
		ns.Stop("The game wants a click for each mail: press Send again for the next one.")
	end
end)
