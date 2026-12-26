local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local http = import("goluwa/sockets/http.lua")
local crypto = import("goluwa/crypto.lua")
local json = import("goluwa/codecs/json.lua")
local system = import("goluwa/system.lua")
-- files that are downloaded from a git repository on github when they are needed. Which ones there are and what they
-- hash to comes from git itself, so all there is to keep up to date is the commit. resource.lua asks this for what is
-- not found locally: a checkout of the repository in addons/ goes first, and nothing is downloaded then
local asset_repository = {
	Default = {
		Repository = "CapsAdmin/goluwa-assets",
		Commit = "9fd6928b3c2922076d54fe9013b5a8505f94dd99",
	},
}
local META = {}
META.__index = META
-- how long to not ask again after it did not answer
local RETRY = 30
local PARALLEL = 8

-- info: Repository, Commit, and Directory for where the files go
function asset_repository.New(info)
	local directory = info.Directory or vfs.GetStorageDirectory("shared") .. "assets/"
	local self = setmetatable(
		{
			Repository = info.Repository,
			Commit = info.Commit,
			Directory = directory .. "files/",
			index_path = directory .. "index.txt",
			waiting = nil,
			pending = {},
		},
		META
	)
	assert(fs.create_directory_recursive(self.Directory))
	-- behind the addons
	vfs.Mount("os:" .. self.Directory)
	local commit, files = self:read_index()

	if commit == self.Commit then
		self:set_files(files)
	else
		self.old_files = files
	end

	return self
end

-- the first line is the commit, then a line for each file: its hash, its size and its path
function META:read_index()
	local file = io.open(self.index_path, "rb")

	if not file then return end

	local commit = file:read("*l")
	local files = {}

	for line in file:lines() do
		local hash, size, path = line:match("^(%x+) (%d+) (.+)$")

		if hash then files[path] = {hash = hash, size = tonumber(size)} end
	end

	file:close()
	return commit, files
end

local function write(path, data)
	assert(fs.create_directory_recursive(path:match("^(.+)/")))
	-- whole or not at all
	local file = assert(io.open(path .. ".part", "wb"))
	file:write(data)
	file:close()
	os.remove(path)
	assert(os.rename(path .. ".part", path))
end

function META:set_files(files)
	self.Files = files
	self.lower = {}

	for path in pairs(files) do
		self.lower[path:lower()] = path
	end
end

-- takes over the files of the commit, and removes those of the last one that are different now
function META:update_index(files)
	for path, old in pairs(self.old_files or {}) do
		if not files[path] or files[path].hash ~= old.hash then
			os.remove(self.Directory .. path)
		end
	end

	self.old_files = nil
	local lines = {}

	for path, info in pairs(files) do
		lines[#lines + 1] = info.hash .. " " .. info.size .. " " .. path
	end

	table.sort(lines)
	table.insert(lines, 1, self.Commit)
	write(self.index_path, table.concat(lines, "\n") .. "\n")
	self:set_files(files)
	vfs.ClearCallCache()
end

local function parse_tree(body)
	local tree = json.decode(body)

	if type(tree) ~= "table" or type(tree.tree) ~= "table" then
		error("this is not a list of files")
	end

	if tree.truncated then error("there are too many files to list") end

	local files = {}

	for _, entry in ipairs(tree.tree) do
		-- what a file name cannot be on every system is left out, and so is what would end up somewhere else
		if
			entry.type == "blob" and
			not (
				"/" .. entry.path .. "/"
			):find("/%.%.?/")
			and
			not entry.path:find("[%c\\:]")
		then
			files[entry.path] = {hash = entry.sha, size = entry.size}
		end
	end

	return files
end

-- calls callback(error) when it is known which files there are, the error is nil if it went well
function META:WhenReady(callback)
	if self.Files then return callback() end

	if self.failed and system.GetTime() - self.failed_at < RETRY then
		return callback(self.failed)
	end

	if self.waiting then
		self.waiting[#self.waiting + 1] = callback
		return
	end

	self.waiting = {callback}

	local function done(err)
		local waiting = self.waiting
		self.waiting = nil
		self.failed, self.failed_at = err, system.GetTime()

		for _, callback in ipairs(waiting) do
			callback(err)
		end
	end

	http.DownloadSocket("https://api.github.com/repos/" .. self.Repository .. "/git/trees/" .. self.Commit .. "?recursive=1", function(body)
		local ok, err = pcall(function()
			self:update_index(parse_tree(body))
		end)
		done(
			not ok and
				"could not list the files of " .. self.Repository .. ": " .. tostring(err)
				or
				nil
		)
	end, function(reason)
		done("could not list the files of " .. self.Repository .. ": " .. tostring(reason))
	end)
end

-- the path as it is in the repository, nil if it has no such file. Only after WhenReady
function META:Find(path)
	if not self.Files then return end

	if self.Files[path] then return path end

	return self.lower[path:lower()]
end

-- is a file one that was downloaded here
function META:IsInside(absolute_path)
	return absolute_path:sub(1, #self.Directory) == self.Directory
end

local function encode(path)
	return (path:gsub("[^%w%-%._~/]", function(c)
		return ("%%%02X"):format(c:byte())
	end))
end

local function get_hash(data)
	-- as git does it
	return crypto.SHA1Hex("blob " .. #data .. "\0" .. data)
end

-- calls on_success(absolute path, whether it was downloaded just now) or on_error(reason)
function META:Get(path, on_success, on_error)
	self:WhenReady(function(err)
		if err then return on_error(err) end

		local found = self:Find(path)

		if not found then
			return on_error(path .. " is not in " .. self.Repository)
		end

		local absolute_path = self.Directory .. found

		if fs.is_file(absolute_path) then return on_success(absolute_path, false) end

		local pending = self.pending[found]

		if pending then
			pending[#pending + 1] = {on_success, on_error}
			return
		end

		self.pending[found] = {{on_success, on_error}}

		local function done(err)
			local pending = self.pending[found]
			self.pending[found] = nil

			for _, callbacks in ipairs(pending) do
				if err then callbacks[2](err) else callbacks[1](absolute_path, true) end
			end
		end

		http.DownloadSocket("https://raw.githubusercontent.com/" .. self.Repository .. "/" .. self.Commit .. "/" .. encode(found), function(body)
			if get_hash(body) ~= self.Files[found].hash then
				return done(found .. " is not what it should be, its hash is different")
			end

			local ok, err = pcall(write, absolute_path, body)
			vfs.ClearCallCache()
			done(not ok and tostring(err) or nil)
		end, function(reason)
			done("could not download " .. found .. ": " .. tostring(reason))
		end)
	end)
end

-- downloads all that is not there yet, also not in an addon. on_done(how many files, how many bytes, errors)
function META:GetAll(on_done, on_progress)
	self:WhenReady(function(err)
		if err then return on_done(0, 0, {err}) end

		local todo, bytes, errors = {}, 0, {}

		for path, info in pairs(self.Files) do
			if not vfs.GetAbsolutePath(path) then
				todo[#todo + 1] = path
				bytes = bytes + info.size
			end
		end

		table.sort(todo)
		local at, finished = 0, 0

		if not todo[1] then return on_done(0, 0, errors) end

		local function next_file()
			at = at + 1
			local path = todo[at]

			if not path then return end

			local function done(err)
				finished = finished + 1

				if err then errors[#errors + 1] = err end

				if on_progress then on_progress(finished, #todo) end

				if finished == #todo then
					on_done(#todo - #errors, bytes, errors)
				else
					next_file()
				end
			end

			self:Get(path, function()
				done()
			end, done)
		end

		for _ = 1, math.min(PARALLEL, #todo) do
			next_file()
		end
	end)
end

return asset_repository
