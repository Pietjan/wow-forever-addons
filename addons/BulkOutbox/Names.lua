-- BulkOutbox, the names it knows for a character typed by name: everyone in
-- your guild and communities and on your friends lists. No frames here.
--
-- Not the game's own completion (C_AutoComplete, the list under a chat or
-- mail box): it knows no communities and matches from the first letter only,
-- and its list is one frame shared with the chat box. Once an addon has used
-- that frame, the game may take a name picked in chat for the addon's text.
--
-- A community can have a thousand members, each asked for apart, so they are
-- read a few milliseconds a frame (ns.ReadNames) and names show as they come.
--
-- Left out: who is on another realm or the other side, who is in the menu
-- already, and members of a Battle.net community, where the game gives an
-- account's name and not a character's.

local _, ns = ...
local IsSecret = issecretvalue or function() return false end

local SLICE = 3 -- milliseconds a frame
local CLUB_CHARACTER, CLUB_GUILD = 1, 2
local SIDE = { [0] = "Horde", [1] = "Alliance" }

local names = {} -- { { name, lower, from } }
local seen = {} -- [lower] = true, of names and of who is left out
local reader -- the coroutine reading them, nil when done
local sliceEnd = 0
local focused = {} -- the clubs whose members the game was asked to load

local function Text(v)
	return type(v) == "string" and not IsSecret(v) and v ~= "" and v or nil
end

local function Pause()
	if debugprofilestop and debugprofilestop() >= sliceEnd then
		coroutine.yield()
	end
end

-- A realm as names carry it: "Living Flame" and "LivingFlame" are one.
local function Bare(realm)
	return (realm:gsub("[%s%-']", ""):lower())
end

local function Add(name, realm, side, from)
	name, realm = Text(name), Text(realm)
	if not name or name:find("|", 1, true) then -- "|K...|k": a name the game hides
		return
	end
	local first, suffix = name:match("^([^%-]+)%-(.+)$")
	if first then
		name, realm = first, suffix
	end
	local known = ns.known
	if realm and Bare(realm) ~= Bare(known.realm) or Text(side) and known.faction and side ~= known.faction then
		return
	end
	local lower = name:lower()
	if not seen[lower] then
		seen[lower] = true
		names[#names + 1] = { name = name, lower = lower, from = from }
	end
end

local function Friends()
	local list = C_FriendList
	for i = 1, list and list.GetNumFriends and list.GetNumFriends() or 0 do
		local info = list.GetFriendInfoByIndex(i)
		if info then
			Add(info.name, nil, nil, "friend")
		end
		Pause()
	end
	local bnet = C_BattleNet
	for i = 1, bnet and bnet.GetFriendNumGameAccounts and BNGetNumFriends and BNGetNumFriends() or 0 do
		for j = 1, bnet.GetFriendNumGameAccounts(i) or 0 do
			local info = bnet.GetFriendGameAccountInfo(i, j)
			-- Friends in another WoW have characters too.
			if info and info.characterName and (not WOW_PROJECT_ID or info.wowProjectID == WOW_PROJECT_ID) then
				Add(info.characterName, info.realmName, info.factionName, "friend")
			end
		end
		Pause()
	end
end

local function Guild()
	if not (IsInGuild and IsInGuild() and GetGuildRosterInfo) then
		return
	end
	for i = 1, (GetNumGuildMembers()) or 0 do
		Add((GetGuildRosterInfo(i)), nil, nil, "guild")
		Pause()
	end
end

local function Clubs()
	local api = C_Club
	if not (api and api.GetSubscribedClubs and (not api.IsEnabled or api.IsEnabled())) then
		return
	end
	local clubs = api.GetSubscribedClubs()
	for _, club in ipairs(not IsSecret(clubs) and clubs or {}) do
		if club.clubType == CLUB_CHARACTER or club.clubType == CLUB_GUILD then
			-- The game loads the members of a community when asked; then
			-- CLUB_MEMBERS_UPDATED comes and they are read again.
			if api.AreMembersReady and not api.AreMembersReady(club.clubId) and not focused[club.clubId] then
				focused[club.clubId] = true
				api.FocusMembers(club.clubId)
			end
			local from = club.clubType == CLUB_GUILD and "guild" or Text(club.name) or "community"
			local members = api.GetClubMembers(club.clubId)
			for _, id in ipairs(not IsSecret(members) and members or {}) do
				local info = api.GetMemberInfo(club.clubId, id)
				if info and not IsSecret(info) and not info.isSelf then
					Add(info.name, nil, SIDE[info.faction or -1], from)
				end
				Pause()
			end
		end
	end
end

-- Begins reading. again: only adds who is new, for when more has loaded.
function ns.FindNames(again)
	if not again then
		names, seen = {}, {}
		seen[ns.NameOf(ns.known.me):lower()] = true
		for _, other in ipairs(ns.known.others) do
			seen[other.name:lower()] = true
		end
	end
	reader = coroutine.create(function()
		-- One list failing must not cost the others.
		for _, read in ipairs({ Friends, Guild, Clubs }) do
			local part = coroutine.create(read)
			while coroutine.status(part) ~= "dead" do
				local ok, err = coroutine.resume(part)
				if not ok then
					ns.namesError = tostring(err)
				elseif coroutine.status(part) ~= "dead" then
					coroutine.yield()
				end
			end
		end
	end)
end

-- Reads for one frame. True while there is more to read.
function ns.ReadNames()
	if not reader then
		return false
	end
	sliceEnd = (debugprofilestop and debugprofilestop() or 0) + SLICE
	coroutine.resume(reader)
	if coroutine.status(reader) == "dead" then
		reader = nil
	end
	return reader ~= nil
end

function ns.LeaveNames()
	reader = nil
	for id in pairs(focused) do
		if C_Club.UnfocusMembers then
			C_Club.UnfocusMembers(id)
		end
	end
	focused = {}
end

-- How well a name fits what was typed: 1 it starts with it, 2 the surname
-- does, 3 it is somewhere in it, 4 every word typed is; nil not at all.
local function Fit(lower, text, words)
	local at = lower:find(text, 1, true)
	if at == 1 then
		return 1
	elseif at then
		return lower:find(" " .. text, 1, true) and 2 or 3
	end
	for _, word in ipairs(words) do
		if not lower:find(word, 1, true) then
			return nil
		end
	end
	return #words > 1 and 4 or nil
end

-- The best names for what was typed, at most so many, best first; and how
-- many there are.
function ns.MatchNames(text, most)
	text = text:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
	local best, total, words = {}, 0, {}
	if text == "" then
		return best, total
	end
	for word in text:gmatch("%S+") do
		words[#words + 1] = word
	end
	for _, entry in ipairs(names) do
		local fit = Fit(entry.lower, text, words)
		if fit then
			total = total + 1
			local at = #best + 1
			while at > 1 and (fit < best[at - 1].fit or fit == best[at - 1].fit and entry.lower < best[at - 1].lower) do
				at = at - 1
			end
			if at <= most then
				table.insert(best, at, { name = entry.name, lower = entry.lower, from = entry.from, fit = fit })
				best[most + 1] = nil
			end
		end
	end
	return best, total
end
