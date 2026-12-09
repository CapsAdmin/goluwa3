local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local dds = import("goluwa/codecs/dds.lua")
local game = import("lua/ut2004_loader/game.lua")
local package = import("lua/ut2004_loader/package.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
local thumbnail = {}
thumbnail.CACHE_DIRECTORY = "storage/cache/ut2004_thumbnails/"
local DXGI_FORMATS = {
	bc1_rgba_unorm_block = "BC1_UNORM",
	bc2_unorm_block = "BC2_UNORM",
	bc3_unorm_block = "BC3_UNORM",
	r8g8b8a8_unorm = "R8G8B8A8_UNORM",
}

-- a screenshot reference is a texture, or a MaterialSequence (a slideshow) or modifier around one
local function find_texture(pkg, export)
	for _ = 1, 8 do
		if not export then return end

		if export.class_name == "Texture" then return pkg, export end

		local props = pkg:ReadExport(export)
		local index

		if export.class_name == "MaterialSequence" then
			local item = props.SequenceItems and pkg:ReadStructArray(props.SequenceItems)[1]
			index = item and item.Material
		else
			index = props.Material
		end

		pkg, export = game.ResolveObject(pkg, index)
	end
end

-- a cache record's "Package.Group.Name", where the game also finds "Package.Name" without its group
local function find_reference(reference, map_pkg)
	local package_name, object_path = reference:match("^([^.]+)%.(.+)$")
	local pkg = map_pkg and
		package_name:lower() == map_pkg.name:lower()
		and
		map_pkg or
		game.LoadPackage(package_name)

	if not pkg then return end

	return find_texture(
		pkg,
		pkg:FindExportByPath(object_path) or
			not object_path:find(".", nil, true) and
			pkg:FindExport(object_path)
	)
end

local function find_screenshot(map, map_pkg)
	local record = game.GetCacheRecords().maps[map.name:lower()]

	if record and record.ScreenShot then
		local pkg, export = find_reference(record.ScreenShot, map_pkg)

		if export then return pkg, export end
	end

	local level_info = map_pkg:FindExports("LevelInfo")[1]
	local index = level_info and map_pkg:ReadExport(level_info).Screenshot

	if index then return find_texture(game.ResolveObject(map_pkg, index)) end
end

local function write_dds(path, pkg, export)
	local decoded = ut_texture.Decode(pkg, export)
	local data, size = decoded.data, decoded.mip_info[1].size

	-- the game draws screenshots opaque and some have an empty alpha channel
	if decoded.block_size == 16 then
		for i = 0, size - 1, 16 do
			ffi.fill(data + i, 8, 0xFF)
		end
	elseif not decoded.is_compressed then
		for i = 3, size - 1, 4 do
			data[i] = 0xFF
		end
	end

	assert(fs.create_directory_recursive(thumbnail.CACHE_DIRECTORY))
	assert(
		fs.write_file(
			path,
			dds.Encode(
				DXGI_FORMATS[decoded.format],
				decoded.width,
				decoded.height,
				{ffi.string(data, size)}
			)
		)
	)
	return path
end

-- the path of the map's screenshot as a dds file, written on first use
function thumbnail.Get(map)
	local path = thumbnail.CACHE_DIRECTORY .. map.name:lower() .. ".dds"

	if fs.exists(path) then return path end

	local pkg, export = find_screenshot(map, package.Open(map.path))

	if export then return write_dds(path, pkg, export) end
end

-- the game type's own picture (UT2004Thumbnails), for a group of maps
function thumbnail.GetCategory(game_type)
	local path = thumbnail.CACHE_DIRECTORY .. "category_" .. game_type.GameAcronym:lower() .. ".dds"

	if fs.exists(path) then return path end

	local pkg, export = find_reference(game_type.Screenshot)

	if export then return write_dds(path, pkg, export) end
end

return thumbnail
