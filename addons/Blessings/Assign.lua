-- Splitting blessings between the paladins of a group.
local _, ns = ...

local function SumRanks(ranks)
	return (ranks[1] or 0) + (ranks[2] or 0)
end

-- Rows for every paladin in "names" (ranks from ns.pallys): each class gets
-- its blessings in ns.PRIORITY order, each from a different paladin.
--   * Kings goes to one paladin for every class: the one with the weakest
--     Might and Wisdom, so the strongest ranks of those go where they count.
--   * Might and Wisdom go to the paladin with the highest rank of it that
--     is still free for that class; ties go to the paladin already giving
--     that blessing most, then by name, so the split stays stable.
-- Returns { [name] = { [class] = blessing } }.
function ns.AutoAssign(names)
	local list = {}
	for _, name in ipairs(names) do
		list[#list + 1] = name
	end
	table.sort(list)
	local rows, ranks = {}, {}
	for _, name in ipairs(list) do
		rows[name] = {}
		for c = 1, ns.NUM_CLASSES do
			rows[name][c] = 0
		end
		ranks[name] = (ns.pallys[name] and ns.pallys[name].ranks) or {}
	end

	local kings
	for _, name in ipairs(list) do
		if ranks[name][3] and (not kings or SumRanks(ranks[name]) < SumRanks(ranks[kings])) then
			kings = name
		end
	end
	-- One paladin alone gives each class its first blessing they know, so
	-- Kings is not reserved then.
	if #list < 2 then
		kings = nil
	end

	local giving = {} -- name -> blessing -> classes
	local function Count(name, b)
		return giving[name] and giving[name][b] or 0
	end
	local function Give(name, class, b)
		rows[name][class] = b
		giving[name] = giving[name] or {}
		giving[name][b] = Count(name, b) + 1
	end

	for class = 1, ns.NUM_CLASSES do
		local used = {}
		for _, b in ipairs(ns.PRIORITY[class]) do
			local pick
			if b == 3 and kings then
				if not used[kings] then
					pick = kings
				end
			else
				for _, name in ipairs(list) do
					local r = ranks[name][b]
					-- The Kings paladin is kept for Kings: every class wants it.
					if r and not used[name] and name ~= kings then
						if not pick then
							pick = name
						else
							local pr = ranks[pick][b]
							if r > pr or (r == pr and Count(name, b) > Count(pick, b)) then
								pick = name
							end
						end
					end
				end
			end
			if pick then
				used[pick] = true
				Give(pick, class, b)
			end
		end
	end
	return rows
end

-- Fills "name"'s empty row with what no other paladin gives a class yet,
-- for a paladin who may only set their own row. Returns true if it set
-- anything.
function ns.FillOwnRow(name, others)
	local row = ns.Row(name)
	for c = 1, ns.NUM_CLASSES do
		if row[c] ~= 0 then
			return false
		end
	end
	local ranks = (ns.pallys[name] and ns.pallys[name].ranks) or {}
	local any = false
	for class = 1, ns.NUM_CLASSES do
		local taken = {}
		for _, other in ipairs(others) do
			if other ~= name then
				local b = ns.Row(other)[class]
				if b and b ~= 0 then
					taken[b] = true
				end
			end
		end
		for _, b in ipairs(ns.PRIORITY[class]) do
			if ranks[b] and not taken[b] then
				row[class] = b
				any = true
				break
			end
		end
	end
	return any
end

-- Classes where two paladins give the same blessing: { [class] = { [b] = true } }.
function ns.Conflicts(names)
	local out = {}
	for class = 1, ns.NUM_CLASSES do
		local seen = {}
		for _, name in ipairs(names) do
			local b = ns.Row(name)[class]
			if b and b ~= 0 then
				if seen[b] then
					out[class] = out[class] or {}
					out[class][b] = true
				end
				seen[b] = true
			end
		end
	end
	return out
end
