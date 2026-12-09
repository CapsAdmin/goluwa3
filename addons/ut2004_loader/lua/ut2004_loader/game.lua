local fs = import("goluwa/filesystem/fs.lua")
local utf8 = import("goluwa/string/utf8.lua")
local steam = import("goluwa/steam/steam.lua")
local package = import("lua/ut2004_loader/package.lua")
local game = {}
game.APPID = 13230
game.PACKAGE_DIRS = {
	{dir = "maps", extension = ".ut2"},
	{dir = "Textures", extension = ".utx"},
	{dir = "StaticMeshes", extension = ".usx"},
	{dir = "System", extension = ".u"},
	{dir = "Animations", extension = ".ukx"},
	{dir = "Sounds", extension = ".uax"},
}
game.packages = game.packages or {}
local root
local package_files

function game.GetRoot()
	if root ~= nil then return root or nil end

	root = false

	for _, info in ipairs(steam.GetGames()) do
		if info.appid == game.APPID then
			root = info.game_dir

			break
		end
	end

	return root or nil
end

local function get_package_files()
	if package_files then return package_files end

	package_files = {}
	local dir = game.GetRoot()

	if not dir then return package_files end

	for _, entry in ipairs(game.PACKAGE_DIRS) do
		for _, file in ipairs(fs.get_files(dir .. entry.dir .. "/") or {}) do
			if file:lower():ends_with(entry.extension:lower()) then
				local name = file:sub(1, -#entry.extension - 1):lower()
				package_files[name] = package_files[name] or dir .. entry.dir .. "/" .. file
			end
		end
	end

	return package_files
end

function game.GetMaps()
	local maps = {}
	local dir = game.GetRoot()

	if not dir then return maps end

	for _, file in ipairs(fs.get_files(dir .. "maps/") or {}) do
		if file:lower():ends_with(".ut2") then
			maps[#maps + 1] = {name = file:sub(1, -5), path = dir .. "maps/" .. file}
		end
	end

	table.sort(maps, function(a, b)
		return a.name:lower() < b.name:lower()
	end)

	return maps
end

do
	local function parse_record(body)
		local record = {}
		local pos = 1

		while true do
			local key, value_pos = body:match("^,?(%w+)=()", pos)

			if not key then break end

			local value

			if body:sub(value_pos, value_pos) == "\"" then
				value, pos = body:match("^\"([^\"]*)\"()", value_pos)
			else
				value, pos = body:match("^([^,]*)()", value_pos)
			end

			record[key] = value
		end

		return record
	end

	local records

	-- the cache records the game's menus are built from (System/*.ucl): every map with its game type acronym
	-- and screenshot, and every game type with the map prefix it plays on
	function game.GetCacheRecords()
		if records then return records end

		records = {maps = {}, game_types = {}}
		local dir = game.GetRoot()

		if not dir then return records end

		for _, file in ipairs(fs.get_files(dir .. "System/") or {}) do
			if file:lower():ends_with(".ucl") then
				local data = assert(fs.read_file(dir .. "System/" .. file))

				if data:starts_with("\255\254") then data = utf8.from_utf16le(data:sub(3)) end

				for kind, body in data:gmatch("(%w+)=%(([^\r\n]*)%)") do
					local record = parse_record(body)

					if kind == "Map" and record.MapName then
						records.maps[record.MapName:lower()] = record
					elseif kind == "Game" and record.MapPrefix then
						local prefix = record.MapPrefix:upper()

						if not records.game_types[prefix] or record.GameAcronym:upper() == prefix then
							records.game_types[prefix] = record
						end
					end
				end
			end
		end

		return records
	end
end

function game.GetMapCategory(map)
	local record = game.GetCacheRecords().maps[map.name:lower()]
	local prefix = (record and record.Acronym or map.name:match("^(%a+)%-") or ""):upper()

	if prefix == "" then return end

	local game_type = game.GetCacheRecords().game_types[prefix]
	return game_type and game_type.FallbackName or prefix, game_type
end

function game.FindMap(name)
	local lower = name:lower():gsub("%.ut2$", "")

	for _, map in ipairs(game.GetMaps()) do
		if map.name:lower() == lower then return map end
	end
end

function game.LoadPackage(name)
	local key = name:lower()
	local cached = game.packages[key]

	if cached ~= nil then return cached or nil end

	local path = get_package_files()[key]

	if not path then
		game.packages[key] = false
		return nil
	end

	local pkg = package.Open(path)
	game.packages[key] = pkg
	return pkg
end

function game.ClearPackages()
	game.packages = {}
end

-- an object reference of pkg to the package and export that defines it
function game.ResolveObject(pkg, index)
	if index == nil or index == 0 then return nil end

	if index > 0 then return pkg, pkg.exports[index] end

	local import_entry = pkg.imports[-index]
	local outer = import_entry.outer_index
	local parts = {import_entry.object_name}

	while outer ~= 0 do
		local object = pkg:GetObject(outer)
		table.insert(parts, 1, object.object_name)
		outer = object.outer_index
	end

	local package_name = table.remove(parts, 1)

	if not parts[1] then return nil end

	local target = game.LoadPackage(package_name)

	if not target then return nil, nil, package_name end

	local export = target:FindExportByPath(table.concat(parts, "."), import_entry.class_name)

	if not export then
		return nil, nil, package_name .. "." .. table.concat(parts, ".")
	end

	return target, export
end

return game
