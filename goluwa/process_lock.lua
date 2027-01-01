-- for processes that would otherwise make the same file together (test workers, a client and its server): the first takes
-- a lock directory next to the file and the others wait for the file. in it is a directory named after the process, so
-- that the lock of one that crashed or was killed is broken at once
local fs = import("goluwa/filesystem/fs.lua")
local process = import("goluwa/bindings/process.lua")
local threads = import("goluwa/bindings/threads.lua")
local process_lock = {}
-- longer than anything takes that is done under a lock, a ray tracing pipeline can take the driver two minutes
local STALE_SECONDS = 600
local POLL_MILLISECONDS = 10
local BREAK_MILLISECONDS = 500

local function get_owner(lock)
	return lock .. "/" .. process.get_current():get_id()
end

local function break_abandoned(lock)
	local attributes = fs.get_attributes(lock)

	if not attributes then return end

	local abandoned = os.time() - attributes.last_modified > STALE_SECONDS

	for _, name in ipairs(fs.get_files(lock) or {}) do
		local pid = tonumber(name)

		if abandoned or (pid and not process.from_id(pid)) then
			fs.remove_directory(lock .. "/" .. name)
			abandoned = true
		end
	end

	if abandoned then fs.remove_directory(lock) end
end

-- waits until the lock of path is taken, or until load returns something, whatever comes first. returns whether it was
-- taken, which then has to be released, and how many milliseconds it waited, followed by what load returned
function process_lock.Acquire(path, load)
	local lock = path .. ".lock"
	local waited = 0

	while true do
		local taken = fs.create_directory(lock)

		if taken then fs.create_directory(get_owner(lock)) end

		-- also when it was taken, as it may just have been made
		local a, b = load()

		if a then
			if taken then process_lock.Release(path) end

			return false, waited, a, b
		end

		if taken then return true, waited end

		if waited % BREAK_MILLISECONDS == 0 then break_abandoned(lock) end

		threads.sleep(POLL_MILLISECONDS)
		waited = waited + POLL_MILLISECONDS
	end
end

function process_lock.Release(path)
	local lock = path .. ".lock"
	fs.remove_directory(get_owner(lock))
	fs.remove_directory(lock)
end

return process_lock
