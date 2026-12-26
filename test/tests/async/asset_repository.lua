local T = import("test/environment.lua")
local asset_repository = import("goluwa/asset_repository.lua")
local resource = import("goluwa/resource.lua")
local http = import("goluwa/sockets/http.lua")
local crypto = import("goluwa/crypto.lua")
local fs = import("goluwa/filesystem/fs.lua")
local json = import("goluwa/codecs/json.lua")
local vfs = import("goluwa/vfs.lua")
local DIRECTORY = vfs.GetStorageDirectory("temp") .. "asset_repository_test/"
local FILES = DIRECTORY .. "files/"

local function hash(data)
	return crypto.SHA1Hex("blob " .. #data .. "\0" .. data)
end

-- a github with these commits, {path = content} each. Returns what was asked of it
local function with_github(commits, callback)
	local requests = {}
	local old, old_repository, old_providers = http.DownloadSocket, resource.repository, resource.providers
	resource.providers = {}
	http.DownloadSocket = function(url, on_finish, on_error)
		requests[#requests + 1] = url
		local commit = url:match("/trees/(%w+)%?")

		if commit then
			if not commits[commit] then return on_error("no network") end

			local tree = {}

			for path, data in pairs(commits[commit]) do
				tree[#tree + 1] = {type = "blob", path = path, sha = hash(data), size = #data}
			end

			return on_finish(json.encode{tree = tree, truncated = false})
		end

		local commit, path = url:match("/test/(%w+)/(.+)$")
		local data = commits[commit][path:gsub("%%20", " ")]
		on_finish(commits.broken and data .. "!" or data)
	end
	local ok, err = xpcall(callback, debug.traceback, requests)
	http.DownloadSocket, resource.repository, resource.providers = old, old_repository, old_providers
	vfs.Unmount("os:" .. FILES)
	fs.remove_directory_recursive(DIRECTORY:sub(1, -2))

	if not ok then error(err, 0) end
end

local function use(commit)
	resource.SetRepository(asset_repository.New{Repository = "some/test", Commit = commit, Directory = DIRECTORY})
end

-- what is in the file, or nil and the reason
local function get(path)
	local content, reason

	resource.Download(path):Then(function(found)
		content = fs.read_file(found)
	end):Catch(function(err)
		reason = err
	end)

	T.WaitUntil(function()
		return content or reason
	end, 5)

	return content, reason
end

T.Test("a file of the asset repository is downloaded once, and found by its path after that", function()
	with_github({a = {["test_assets/a file.txt"] = "one"}}, function(requests)
		use("a")
		T(get("test_assets/a file.txt"))["=="]("one")
		T(#requests)["=="](2)
		T(vfs.Read("test_assets/a file.txt"))["=="]("one")
		-- also after a restart
		use("a")
		T(get("test_assets/a file.txt"))["=="]("one")
		T(#requests)["=="](2)
		local content, reason = get("test_assets/other.txt")
		T(content)["=="](nil)
		T(reason:find("is not in some/test", nil, true) ~= nil)["=="](true)
		T(#requests)["=="](2)
	end)
end)

T.Test("another commit only downloads what is different, and without a network the old file is used", function()
	local commits = {
		a = {["test_assets/same.txt"] = "same", ["test_assets/new.txt"] = "old"},
		b = {["test_assets/same.txt"] = "same", ["test_assets/new.txt"] = "new"},
	}

	with_github(commits, function(requests)
		use("a")
		get("test_assets/same.txt")
		get("test_assets/new.txt")
		use("offline")
		T(get("test_assets/new.txt"))["=="]("old")
		use("b")
		local before = #requests
		T(get("test_assets/new.txt"))["=="]("new")
		T(get("test_assets/same.txt"))["=="]("same")
		-- the list and the one file
		T(#requests - before)["=="](2)
	end)
end)

T.Test("a downloaded asset with another hash is not kept", function()
	with_github({a = {["test_assets/a.txt"] = "one"}, broken = true}, function()
		use("a")
		local content, reason = get("test_assets/a.txt")
		T(content)["=="](nil)
		T(reason:find("hash", nil, true) ~= nil)["=="](true)
		T(vfs.IsFile("test_assets/a.txt"))["=="](false)
	end)
end)

T.Test("a file in an addon goes before that of the asset repository", function()
	with_github({a = {["test_assets/a.txt"] = "downloaded"}}, function(requests)
		local addon = vfs.GetStorageDirectory("temp") .. "asset_repository_test_addon/"
		fs.create_directory_recursive(addon .. "test_assets")
		fs.write_file(addon .. "test_assets/a.txt", "from the addon")
		vfs.Mount("os:" .. addon)
		use("a")
		T(get("test_assets/a.txt"))["=="]("from the addon")
		T(#requests)["=="](0)
		vfs.Unmount("os:" .. addon)
		fs.remove_directory_recursive(addon:sub(1, -2))
	end)
end)
