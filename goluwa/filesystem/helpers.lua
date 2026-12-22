local vfs = import("goluwa/filesystem/vfs.lua")
local file_path = import("goluwa/filesystem/path.lua")
local fs = import("goluwa/filesystem/fs.lua")
local mixed_case_path_cache = {}
local directory_case_cache = {}

do
	local old_clear_call_cache = vfs.ClearCallCache

	function vfs.ClearCallCache()
		old_clear_call_cache()
		table.clear(mixed_case_path_cache)
		table.clear(directory_case_cache)
	end
end

function vfs.CopyRecursively(from, to)
	assert(vfs.CreateDirectory(to))

	vfs.GetFilesRecursive(from .. "/", nil, function(_, _, path_info)
		local relative = path_info.full_path:sub(#from + #path_info.filesystem + 3)
		vfs.CopyFile(path_info.full_path, to .. "/" .. relative)
	end)
end

do
	local ttl = 2
	local last_clear = 0

	local function get_directory_names(dir)
		local entry = directory_case_cache[dir]

		if entry then return entry.names end

		local names = {}

		for _, name in ipairs(vfs.GetFiles{path = dir, no_sort = true}) do
			local lower = name:lower()
			local variants = names[lower]

			if not variants then
				variants = {}
				names[lower] = variants
			end

			if not list.has_value(variants, name) then variants[#variants + 1] = name end
		end

		directory_case_cache[dir] = {names = names}
		return names
	end

	local function find_variant(parts, directory, i)
		local variants = get_directory_names(directory)[parts[i]:lower()]

		if not variants then return end

		for _, name in ipairs(variants) do
			local next_path = directory .. name

			if i == #parts then
				if vfs.IsFile(next_path) then return next_path end
			else
				local found = find_variant(parts, next_path .. "/", i + 1)

				if found then return found end
			end
		end
	end

	function vfs.FindMixedCasePath(path)
		if type(path) ~= "string" then return nil end

		local now = os.time()

		if now - last_clear >= ttl then
			last_clear = now
			table.clear(mixed_case_path_cache)
			table.clear(directory_case_cache)
		end

		path = file_path.FixPathSlashes(path)
		local cached = mixed_case_path_cache[path]

		if cached ~= nil then return cached ~= false and cached or nil end

		if vfs.IsFile(path) then
			mixed_case_path_cache[path] = path
			return path
		end

		local root = path:match("^[^/]*:/") or path:match("^/") or ""
		local dir = root
		local rest = path:sub(#root + 1)
		local parts = {}

		for str in rest:gmatch("[^/]+") do
			parts[#parts + 1] = str
		end

		local found = find_variant(parts, dir, 1)

		if found then
			mixed_case_path_cache[path] = found
			return found
		end

		mixed_case_path_cache[path] = false
		return nil
	end
end

function vfs.Delete(path, a, b, c, d, e, f)
	assert(f == nil)
	local abs_path = vfs.GetAbsolutePath(path, a, b, c, d, e)

	if abs_path then
		local ok, err = os.remove(abs_path)

		-- what was asked about the file this frame no longer holds
		if ok then vfs.ClearCallCache() end

		return ok, err
	end

	local err = ("No such file or directory %q"):format(path)
	return nil, err
end

function vfs.Rename(path, name, ...)
	local abs_path = vfs.GetAbsolutePath(path, ...)

	if abs_path then
		local dst = abs_path:match("(.+/)") .. name

		if jit.os == "Windows" then if vfs.IsFile(dst) then vfs.Delete(dst) end end

		local ok, err = os.rename(abs_path, dst)
		vfs.ClearCallCache()
		return ok, err
	end

	local err = ("No such file or directory %q"):format(path)
	return nil, err
end

function vfs.SetAttribute(path, key, val)
	local abs_path, err = vfs.GetAbsolutePath(path)

	if not abs_path then return nil, err end

	local tbl = codec.LookupInFile("luadata", "vfs_file_attributes", abs_path) or {}
	tbl[key] = val
	codec.StoreInFile("luadata", "vfs_file_attributes", abs_path, tbl)
end

function vfs.GetAttributes(path)
	local abs_path, err = vfs.GetAbsolutePath(path)

	if not abs_path then return nil, err end

	local tbl = codec.LookupInFile("luadata", "vfs_file_attributes", abs_path) or {}
	return tbl
end

function vfs.GetAttribute(path, key)
	local store = vfs.GetAttributes(path)

	if store then return store[key] end
end

function vfs.CopyFile(from, to)
	local ok, err = vfs.CreateDirectoriesFromPath(file_path.GetFolderFromPath(to))

	if not ok then return ok, err end

	local content, err = vfs.Read(from)

	if not content then return content, err end

	return vfs.Write(to, content)
end

function vfs.CopyFileFileOnBoot(from, to)
	from = vfs.GetAbsolutePath(from)

	if not from then return nil, "source does not exist" end

	local ok, err = vfs.CreateDirectoriesFromPath(file_path.GetFolderFromPath(to:starts_with("os:") and to or ("os:" .. to)))

	if not ok then return ok, err end

	if not vfs.GetAbsolutePath(file_path.GetFolderFromPath(to)) then
		return nil, "destination directory does not exist"
	end

	if vfs.IsFile(to) then
		local path = "shared/copy_binaries_instructions"
		local str = vfs.Read(path) or ""

		for _, line in ipairs(str:split("\n")) do
			if line == (from .. ";" .. to) then return "deferred" end
		end

		str = str .. R(from) .. ";" .. R(to) .. "\n"
		vfs.Write(path, str)
		return "deferred"
	end

	if not ok then return ok, err end

	local content, err = vfs.Read(from)

	if not content then return content, err end

	return vfs.Write(to, content)
end

function vfs.LinkFile(from, to)
	from = vfs.GetAbsolutePath(from)

	if not from then return nil, "source does not exist" end

	local dir = file_path.GetFolderFromPath(to)
	dir = R(dir)

	if not dir then return nil, "destination directory does not exist" end

	local to = dir .. file_path.GetFileNameFromPath(to)

	if jit.os == "Linux" or jit.os == "OSX" then
		os.execute("ln -s '" .. from .. "' '" .. to .. "'")
	end

	if jit.os == "Windows" then
		os.execute("MKLINK /H \"" .. to:gsub("/", "\\") .. "\" \"" .. from:gsub("/", "\\") .. "\"")
	end
end

local function add_helper(name, func, mode, cb)
	vfs[name] = function(path, a, b, c, d, e, f)
		assert(f == nil)

		if cb then cb(path, a, b, c, d, e) end

		local file, err = vfs.Open(path, mode)

		if file then
			local args = {a, b, c, d, e}

			do
				local ret

				if codec then
					if name == "Write" then
						local ext = file_path.GetExtensionFromPath(path)

						if codec.GetLibrary(ext) then ret = {codec.Encode(ext, data)} end
					end
				end

				if not ret and event then
					ret = {event.Call("VFSPre" .. name, path, a, b, c, d, e)}
				end

				if ret and ret[1] ~= nil then
					for i, v in ipairs(args) do
						if ret[i] ~= nil then args[i] = ret[i] end
					end
				end
			end

			local res, err = file[func](file, unpack(args))
			file:Close()

			if res ~= nil then
				if event then
					local res_post, err_post = event.Call("VFSPost" .. name, path, res)

					if res_post ~= nil or err_post then return res_post, err_post end
				end

				if codec then
					if name == "Read" then
						local ext = file_path.GetExtensionFromPath(path)

						if codec.GetLibrary(ext) then
							local res, err = codec.Decode(ext, res)

							if not res then
								if not err then
									debug.trace()
									error("cannot return nil without error!")
								end

								return nil, err
							end

							return res
						end
					end
				end

				return res
			end

			if not err then
				debug.trace()
				error("cannot return nil without error!")
			end

			return nil, err
		end

		if not err then
			debug.trace()
			error("cannot return nil without error!")
		end

		return nil, err
	end
end

add_helper("Read", "ReadAll", "read")

add_helper(
	"Write",
	"WriteBytes",
	"write",
	function(path, content, on_change)
		path = path:gsub("(.+/)(.+)", function(folder, file_name)
			for _, char in ipairs{":", "%*", "%?", "\"", "<", ">", "|"} do
				file_name = file_name:gsub(char, "_il" .. char:byte() .. "_")
			end

			return folder .. file_name
		end)

		if type(on_change) == "function" and vfs.MonitorFile then
			vfs.MonitorFile(path, function(file_path)
				on_change(vfs.Read(file_path), file_path)
			end)

			on_change(content)
		end

		local found = false
		local fs = vfs.GetFileSystem("os")

		if fs then
			for _, dir in ipairs({"data", "cache", "shared"}) do
				if path:starts_with(dir .. "/") or path:starts_with("os:" .. dir .. "/") then
					if path:starts_with("os:") then path = path:sub(4) end

					path = path:sub(#(dir .. "/") + 1)
					local base = vfs.GetStorageDirectory(dir == "data" and "userdata" or dir)
					local dir = ""

					for folder in path:gmatch("(.-/)") do
						dir = dir .. folder
						fs:CreateFolder({full_path = base .. dir})
					end

					found = true

					break
				end
			end
		end

		if not found then vfs.CreateDirectoriesFromPath(path, true) end
	end
)

add_helper("GetLastModified", "GetLastModified", "read")
add_helper("GetLastAccessed", "GetLastAccessed", "read")
add_helper("GetSize", "GetSize", "read")

function vfs.CreateDirectory(path, force)
	if vfs.IsDirectory(path) then return true end

	local path_info = vfs.GetPathInfo(path, true)
	local dir_name = file_path.GetFolderNameFromPath(path_info.full_path) or path_info.full_path
	local parent_dir = file_path.GetParentFolderFromPath(path_info.full_path)
	local full_path = vfs.GetAbsolutePath(parent_dir, true)

	if not full_path then
		return nil, "directory " .. parent_dir .. " does not exist"
	end

	local path_info = vfs.GetPathInfo(path_info.filesystem .. ":" .. full_path)

	if path_info.filesystem == "unknown" then
		return nil, "filesystem must be explicit when creating directories"
	end

	path_info.full_path = path_info.full_path .. dir_name .. "/"
	return vfs.GetFileSystem(path_info.filesystem):CreateFolder(path_info, force)
end

function vfs.IsDirectory(path)
	if path == "" then return false end

	for _, data in ipairs(vfs.TranslatePath(path, true)) do
		if data.context:CacheCall("IsFolder", data.path_info) then return true end
	end

	return false
end

function vfs.IsFile(path)
	if path == "" then return false end

	for _, data in ipairs(vfs.TranslatePath(path)) do
		if data.context:CacheCall("IsFile", data.path_info) then return true end
	end

	return false
end

function vfs.IsFolderValid(path)
	if path == "" then return false, "path is nothing" end

	local path, err = vfs.GetAbsolutePath(path)

	if not path then return false, err end

	local path_info = vfs.GetPathInfo(path, true)
	local errors = ""

	for _, context in ipairs(vfs.GetFileSystems()) do
		if context:IsArchive(path_info) then
			local ok, err = context:IsFolderValid(path_info)

			if ok then return true end

			if err then errors = errors .. err .. "\n" end
		end
	end

	return false, errors
end

function vfs.Exists(path)
	return vfs.IsDirectory(path) or vfs.IsFile(path)
end
