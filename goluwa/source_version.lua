local fs = import("goluwa/filesystem/fs.lua")
local vfs = import("goluwa/vfs.lua")
local crypto = import("goluwa/crypto.lua")
local source_version = {}
local files = {}
local versions = {}

local function get_file(path)
	if not files[path] then
		local text = assert(
			path:sub(1, 4) == "lua/" and
				vfs.Read(path) or
				fs.read_file(path) or
				vfs.Read(path),
			path
		)
		local imports = {}
		local start = text:find("import(\"lua/", 1, true)

		while start do
			local imported = text:match("^import%(\"(lua/[^\"]+)\"%)", start)

			if imported then
				local namespace, file = imported:match("^lua/([^/]+)/([^/]+)%.lua$")

				if not namespace or namespace ~= file then imports[#imports + 1] = imported end
			end

			start = text:find("import(\"lua/", start + 1, true)
		end

		files[path] = {crc = crypto.CRC32(text), imports = imports}
	end

	return files[path]
end

local function collect(path, out, ignored)
	if out[path] or ignored and ignored[path] then return end

	local file = get_file(path)
	out[path] = file.crc

	for _, imported in ipairs(file.imports) do
		collect(imported, out, ignored)
	end
end

-- a number for what is in these files and in those of lua/ that they import. ignored is a list of those that do not count, nor what only they import
function source_version.Get(paths, ignored)
	local key = table.concat(paths, "\0")

	if ignored then key = key .. "\0\0" .. table.concat(ignored, "\0") end

	if not versions[key] then
		local crcs, is_ignored = {}, {}

		for _, path in ipairs(ignored or {}) do
			is_ignored[path] = true
		end

		for _, path in ipairs(paths) do
			collect(path, crcs, is_ignored)
		end

		local sorted = {}

		for path, crc in pairs(crcs) do
			sorted[#sorted + 1] = path .. "=" .. crc
		end

		table.sort(sorted)
		versions[key] = crypto.CRC32(table.concat(sorted, "\0"))
	end

	return versions[key]
end

-- text that is different when one of these files of the vfs is another one, by size and date, for those that are too large to read for this
function source_version.GetOfAssets(paths)
	local out = {}

	for i, path in ipairs(paths) do
		local attributes = fs.get_attributes(assert(vfs.GetAbsolutePath(path), path))
		out[i] = path .. " " .. attributes.size .. " " .. attributes.last_modified
	end

	return table.concat(out, "\n")
end

-- to call when a file was written while the engine runs
function source_version.Forget(path)
	files[path] = nil
	versions = {}
end

-- the path of the file of a function, for Get
function source_version.GetPath(func)
	local path = import.SourceToPath(debug.getinfo(func, "S").source)
	local root = fs.get_current_directory():gsub("/*$", "/")

	-- other threads load the same files by their whole path
	if path and path:sub(1, #root) == root then return path:sub(#root + 1) end

	return path
end

function source_version.GetCaller(level)
	return source_version.GetPath(debug.getinfo(level + 1, "f").func)
end

return source_version
