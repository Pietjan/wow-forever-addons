-- ForeverJournal, work in slices: a list that takes long to build (every
-- recipe of every character priced, everything your characters own judged)
-- is built a few milliseconds a frame, so the game never stalls while the
-- Journal works. CraftProfit and SellList built theirs in one go.
--
-- Work.Start(key, fn, done) runs fn as a job: fn calls Work.Pause() in its
-- loops, which gives the frame back once the job's share of BUDGET is
-- used. done(...) is called with what fn returns. Starting a job under a key
-- already at work drops the old one. Outside a job Pause does nothing, so
-- the same code runs whole when called plainly (the tests, a click).

local _, ns = ...

local Work = {}
ns.Work = Work

Work.BUDGET = 4 -- milliseconds a frame for all jobs together

local jobs = {} -- key -> { co, done }
local order = {} -- keys, oldest first
local current -- the coroutine being resumed
local sliceEnd

local function Clock()
	if debugprofilestop then
		return debugprofilestop()
	end
	return os.clock() * 1000
end

function Work.Pause()
	if current and coroutine.running() == current and Clock() >= sliceEnd then
		coroutine.yield()
	end
end

-- Run every job for its share of a frame; true while any is left.
function Work.Step()
	if #order == 0 then
		return false
	end
	local share = Work.BUDGET / #order
	for _, key in ipairs({ unpack(order) }) do
		local job = jobs[key]
		if job then
			current, sliceEnd = job.co, Clock() + share
			local results = { coroutine.resume(job.co) }
			local ok, result = results[1], results[2]
			current = nil
			if not ok then
				Work.Stop(key)
				if geterrorhandler then
					geterrorhandler()(result)
				else
					error(result)
				end
			elseif coroutine.status(job.co) == "dead" then
				Work.Stop(key)
				if job.done then
					job.done(unpack(results, 2, table.maxn(results)))
				end
			end
		end
	end
	return #order > 0
end

local driver
local function Drive()
	if not driver and CreateFrame then
		driver = CreateFrame("Frame")
		driver:SetScript("OnUpdate", function(self)
			if not Work.Step() then
				self:Hide()
			end
		end)
	end
	if driver then
		driver:Show()
	end
end

function Work.Start(key, fn, done)
	Work.Stop(key)
	jobs[key] = { co = coroutine.create(fn), done = done }
	order[#order + 1] = key
	Drive()
end

function Work.Stop(key)
	if jobs[key] then
		jobs[key] = nil
		for i, k in ipairs(order) do
			if k == key then
				table.remove(order, i)
				break
			end
		end
	end
end

function Work.Busy(key)
	return jobs[key] ~= nil
end
