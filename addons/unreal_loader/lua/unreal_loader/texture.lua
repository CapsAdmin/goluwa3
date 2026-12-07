local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local tasks = import("goluwa/tasks.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local texture_decode = import("lua/unreal_loader/texture_decode.lua")
local package = import("lua/unreal_loader/package.lua")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local unreal_texture = {}
unreal_texture.CacheDirectory = "storage/cache/unreal_textures/"
unreal_texture.MAX_RESIDENT = 24
unreal_texture.MAX_PENDING = 16
local KINDS = {
	TC_Normalmap = "normal",
	TC_Grayscale = "linear",
	TC_Alpha = "linear",
	TC_Masks = "linear",
	TC_DistanceFieldFont = "linear",
	TC_VectorDisplacementmap = "linear",
	TC_Displacementmap = "linear",
}
local SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "repeat",
	wrap_t = "repeat",
}

function unreal_texture.GetKind(props)
	local compression = props.CompressionSettings and
		tostring(props.CompressionSettings):match("TC_%w+")

	if compression and KINDS[compression] then return KINDS[compression] end

	if props.SRGB == false then return "linear" end

	return "srgb"
end

function unreal_texture.Describe(pkg, export)
	local props = pkg:ReadExport(export)
	local source = props.Source

	if type(source) ~= "table" or not source.SizeX then return nil end

	return {
		key = pkg.path .. ":" .. export.object_name,
		pkg = pkg,
		export = export,
		name = export.object_name,
		kind = unreal_texture.GetKind(props),
		width = source.SizeX,
		height = source.SizeY,
		id = tostring(source.Id or pkg.path) .. ":" .. source.SizeX .. "x" .. source.SizeY,
	}
end

function unreal_texture.ReadSourcePayload(pkg, export)
	local props = pkg:ReadExport(export)
	local source = props.Source
	local info = {
		format = tostring(source.Format):match("TSF_%w+"),
		width = source.SizeX,
		height = source.SizeY,
		png = source.bPNGCompressed or tostring(source.CompressionFormat):find("PNG") ~= nil,
		swizzle = "rgba",
		kind = "raw",
	}

	if pkg.ue5_version > 0 then
		local largest

		for _, payload in ipairs(pkg:GetPayloads()) do
			if not largest or payload.raw_size > largest.raw_size then largest = payload end
		end

		if not largest then error(pkg.path .. ": texture has no source payload") end

		info.container = "buffer"
		return info, pkg:GetPayloadBytes(largest)
	end

	local buf = pkg:GetExportReader(export)
	buf:ReadU16()
	local bulk = pkg:ReadBulkData(buf)

	if bulk.empty then error(pkg.path .. ": texture source is empty") end

	info.container = bit.band(bulk.flags, package.BULKDATA_SERIALIZE_COMPRESSED_ZLIB) ~= 0 and
		"zlib" or
		"none"
	return info, pkg.data:sub(bulk.offset + 1, bulk.offset + bulk.size_on_disk)
end

local pending = {}
local pending_count = 0
local resident = {}
local resident_order = {}

function unreal_texture.Prefetch(source)
	if resident[source.key] or pending[source.key] then return true end

	if pending_count >= unreal_texture.MAX_PENDING then return false end

	local info, payload = unreal_texture.ReadSourcePayload(source.pkg, source.export)
	local input = texture_decode.Encode(info, payload)
	pending[source.key] = thread_pool.Run(texture_decode.thread_job, input, #input)
	pending_count = pending_count + 1
	return true
end

local function touch(key)
	for i, existing in ipairs(resident_order) do
		if existing == key then
			table.remove(resident_order, i)

			break
		end
	end

	resident_order[#resident_order + 1] = key
end

function unreal_texture.GetSourceTexture(source)
	local texture = resident[source.key]

	if texture then
		touch(source.key)
		return texture
	end

	unreal_texture.Prefetch(source)
	local job = pending[source.key]

	if not job then
		unreal_texture.Prefetch(source)
		job = assert(pending[source.key])
	end

	pending[source.key] = nil
	pending_count = pending_count - 1
	local meta, blob = job:Await()
	texture = Texture.New{
		width = meta.width,
		height = meta.height,
		format = "r8g8b8a8_unorm",
		buffer = ffi.cast("uint8_t *", blob.ptr),
		mip_map_levels = "auto",
		sampler = SAMPLER,
	}

	while not texture:IsReady() do
		tasks.Wait()
	end

	resident[source.key] = texture
	touch(source.key)

	while #resident_order > unreal_texture.MAX_RESIDENT do
		local key = table.remove(resident_order, 1)
		resident[key]:Remove()
		resident[key] = nil
	end

	return texture
end

do
	local ENCODINGS = {
		srgb = {format = "bc7", kind = "srgb", srgb = true},
		linear = {format = "bc7", kind = "linear"},
		normal = {format = "bc5", kind = "normal"},
	}
	local runtime = {}

	local function cache_file(source)
		return unreal_texture.CacheDirectory .. source.name:gsub("[^%w]+", "_"):sub(-60) .. "_" .. source.kind .. "_" .. crypto.CRC32(source.id .. source.kind) .. ".dds"
	end

	function unreal_texture.NeedsCompress(source)
		return not fs.exists(cache_file(source))
	end

	-- the source as a block compressed texture for materials that sample it at runtime
	function unreal_texture.GetRuntimeTexture(source)
		if runtime[source.key] then return runtime[source.key] end

		local file = cache_file(source)
		local encoding = ENCODINGS[source.kind]

		if not fs.exists(file) then
			local dds = texture_compress.Recompress{
				sources = {{texture = unreal_texture.GetSourceTexture(source)}},
				format = encoding.format,
				kind = encoding.kind,
				wrap = true,
			}
			assert(fs.create_directory_recursive(unreal_texture.CacheDirectory))
			assert(fs.write_file(file, dds))
		end

		runtime[source.key] = Texture.New{path = file, srgb = encoding.srgb or false, stream = true}
		return runtime[source.key]
	end
end

function unreal_texture.Release()
	for _, job in pairs(pending) do
		job:Await()
	end

	pending = {}
	pending_count = 0

	for key, texture in pairs(resident) do
		texture:Remove()
	end

	resident = {}
	resident_order = {}
end

return unreal_texture
