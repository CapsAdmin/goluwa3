local ffi = require("ffi")
local buffer = require("string.buffer")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local source_version = import("goluwa/source_version.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
-- keeps what takes long to make for a body and is the same for everybody who has it on disk: tables of numbers, strings, arrays of ffi and
-- meshes, in which one thing can be at several places. Finished bodies are kept by the library (render3d/procedural/library.lua)
local part_cache = {}
local DIRECTORY = "storage/cache/body_parts/"
-- to change when what is written looks different
local FORMAT = 1

local function get_array(value)
	local kind = tostring(ffi.typeof(value)):match("^ctype<([%w_ ]-) ?%[[%d?]+%]>$")

	if not kind then error("cannot keep " .. tostring(value), 0) end

	return kind, ffi.sizeof(value) / ffi.sizeof(kind)
end

-- known has what to write in place of a value, by the value
local function pack(value, known)
	local kind = type(value)

	if kind == "number" or kind == "string" or kind == "boolean" then
		return value
	end

	if known[value] then return {known[value]} end

	if kind == "cdata" then
		local name, count = get_array(value)
		known.count = known.count + 1
		known[value] = known.count
		return {known.count, "array", name, count, ffi.string(value, ffi.sizeof(value))}
	end

	if kind ~= "table" then error("cannot keep a " .. kind, 0) end

	known.count = known.count + 1
	known[value] = known.count
	local id = known.count

	if value.UploadVertexArray then
		local packed = value.packed
		return {
			id,
			"mesh",
			ffi.string(packed.vertices, packed.vertex_count * vertex_layout.Stride),
			packed.vertex_count,
			ffi.string(packed.indices, ffi.sizeof(packed.indices)),
			packed.index_count,
			value:GetName(),
			value:GetLODLevel(),
			value:GetLODDistance(),
			value:GetLODKeep(),
			value.Skin and
			pack(value.Skin, known) or
			false,
		}
	end

	if getmetatable(value) then error("cannot keep an object", 0) end

	local keys, values = {}, {}

	for key, other in pairs(value) do
		if type(key) ~= "number" and type(key) ~= "string" then
			error("cannot keep a key that is a " .. type(key), 0)
		end

		keys[#keys + 1], values[#values + 1] = key, pack(other, known)
	end

	return {id, "table", keys, values}
end

-- known has the values by what stands for them
local function unpack_value(value, known)
	if type(value) ~= "table" then return value end

	local id, kind = value[1], value[2]

	if not kind then return known[id] end

	if kind == "array" then
		local out = ffi.new(value[3] .. "[?]", value[4])
		ffi.copy(out, value[5], #value[5])
		known[id] = out
		return out
	end

	if kind == "mesh" then
		local vertices = vertex_layout.ArrayType(value[4])
		ffi.copy(vertices, value[3], #value[3])
		local indices = ffi.new(#value[5] == value[6] * 2 and "uint16_t[?]" or "uint32_t[?]", value[6])
		ffi.copy(indices, value[5], #value[5])
		local mesh = Polygon3D.New()
		known[id] = mesh
		mesh:UploadVertexArray(vertices, value[4], indices, value[6], true)
		mesh:SetName(value[7])
		mesh:SetLODLevel(value[8])
		mesh:SetLODDistance(value[9])
		mesh:SetLODKeep(value[10])
		mesh.Skin = value[11] and unpack_value(value[11], known) or nil
		return mesh
	end

	local out = {}
	known[id] = out

	for i, key in ipairs(value[3]) do
		out[key] = unpack_value(value[4][i], known)
	end

	return out
end

-- deletes all but the newest
local function prune(directory, keep)
	local files = {}

	for _, name in ipairs(fs.get_files(directory) or {}) do
		local attributes = fs.get_attributes(directory .. name)
		files[#files + 1] = {path = directory .. name, time = attributes and attributes.last_modified or 0}
	end

	table.sort(files, function(a, b)
		return a.time > b.time
	end)

	for i = keep + 1, #files do
		fs.remove_file(files[i].path)
	end
end

-- a number for what is in arrays of ffi
function part_cache.GetHash(...)
	local hashes = {}

	for i, array in ipairs{...} do
		hashes[i] = crypto.CRC32(ffi.string(array, ffi.sizeof(array)))
	end

	return table.concat(hashes, " ")
end

-- what make() returns, a table, or that of an earlier time with the same key when the files in info.sources and what they import are still the same.
-- info: sources, ignored are those that are not looked into, as the key has what comes out of them, keep is how many there can be on disk,
-- and outside has what is only named and not written, as {[name] = value}
function part_cache.Get(kind, key, info, make)
	local directory = DIRECTORY .. kind .. "/"
	local path = directory .. crypto.SHA1Hex(FORMAT .. "\n" .. source_version.Get(info.sources, info.ignored) .. "\n" .. key)
	local data = fs.read_file(path)

	if data then
		local known = {}

		for name, value in pairs(info.outside or {}) do
			known[name] = value
		end

		local ok, value = pcall(function()
			return unpack_value(buffer.decode(data), known)
		end)

		if ok and type(value) == "table" then return value end
	end

	local value = make()
	local known = {count = 0}

	for name, other in pairs(info.outside or {}) do
		known[other] = name
	end

	local ok, packed = pcall(pack, value, known)

	if ok then
		assert(fs.create_directory_recursive(directory))
		assert(fs.write_file(path, buffer.encode(packed)))
		prune(directory, info.keep)
	else
		logf("[body] %s is not kept and will be made again: %s\n", kind, packed)
	end

	return value
end

return part_cache
