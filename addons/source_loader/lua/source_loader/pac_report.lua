local vfs = import("goluwa/vfs.lua")
local pac_outfit = import("lua/source_loader/pac_outfit.lua")
-- how much of pac3's example outfits the converter handles: pac_report.Print(path to pac3's examples.lua).
-- Run with: luajit glw lua 'import("addons/source_loader/lua/source_loader/pac_report.lua").Print(PATH) os.exit(0)'
-- (the lua command keeps the engine running after the code, and after an error in it, so end with os.exit)
local pac_report = {}
local env = {
	Vector = function(x, y, z)
		return {x = x or 0, y = y or 0, z = z or 0}
	end,
	Angle = function(p, y, r)
		return {p = p or 0, y = y or 0, r = r or 0}
	end,
	Color = function(r, g, b, a)
		return {r = r or 255, g = g or 255, b = b or 255, a = a or 255}
	end,
}

local function read(path)
	return assert(vfs.Read(path) or vfs.Read("os:" .. path), "cannot read " .. path):gsub("\r\n?", "\n")
end

-- the outfits of pac3's editor/client/examples.lua by name
function pac_report.LoadExamples(path)
	local func = assert(loadstring(read(path), "@" .. path))
	local pace = {}
	setfenv(func, setmetatable({pace = pace}, {__index = env}))
	func()
	return pace.example_outfits
end

-- the values pac3 declares as defaults for each property name, in any part class: GetSet("Name", default, ...)
function pac_report.LoadDefaults(directory)
	local defaults = {}

	local function add(path)
		local source = read(path)

		for name, at in source:gmatch("GetSet%(%s*\"([%w_]+)\"%s*,()") do
			local depth = 0
			local stop = at

			while stop <= #source do
				local char = source:sub(stop, stop)

				if char == "(" or char == "{" then
					depth = depth + 1
				elseif char == ")" or char == "}" then
					if depth == 0 then break end

					depth = depth - 1
				elseif char == "," and depth == 0 then
					break
				end

				stop = stop + 1
			end

			local func = loadstring("return " .. source:sub(at, stop - 1))

			if func then
				setfenv(func, env)
				local ok, value = pcall(func)

				if ok and value ~= nil then
					defaults[name] = defaults[name] or {}
					list.insert(defaults[name], value)
				end
			end
		end
	end

	local function walk(dir)
		for _, name in ipairs(vfs.Find("os:" .. dir) or {}) do
			local path = dir .. name

			if name:ends_with(".lua") then
				add(path)
			elseif vfs.IsDirectory("os:" .. path) then
				walk(path .. "/")
			end
		end
	end

	walk(directory)
	return defaults
end

local function count(tbl, key, amount)
	tbl[key] = (tbl[key] or 0) + (amount or 1)
end

local function sorted(tbl)
	local keys = {}

	for key in pairs(tbl) do
		keys[#keys + 1] = key
	end

	table.sort(keys, function(a, b)
		if tbl[a] ~= tbl[b] then return tbl[a] > tbl[b] end

		return a < b
	end)

	return keys
end

-- {Outfits = {{Name, Parts, Converted, Dropped, Lost}}, Classes = {class = {Parts, Converted, Dropped, Lost}},
-- Ignored = {"class.Property" = count}}
function pac_report.Build(examples, defaults)
	local result = {Outfits = {}, Classes = {}, Ignored = {}, Parts = 0, Converted = 0}

	for name, data in pairs(examples) do
		local outfit = {Name = name, Parts = 0, Converted = 0, Dropped = 0, Lost = 0, Whole = 0}

		for _, entry in ipairs(pac_outfit.Report(data, {Parent = "root", Model = "model", Defaults = defaults})) do
			local class = result.Classes[entry.Class] or
				{Parts = 0, Converted = 0, Dropped = 0, Lost = 0, Whole = 0}
			result.Classes[entry.Class] = class
			local key = entry.Status == "converted" and
				"Converted" or
				entry.Status == "dropped" and
				"Dropped" or
				"Lost"
			outfit.Parts = outfit.Parts + 1
			class.Parts = class.Parts + 1
			outfit[key] = outfit[key] + 1
			class[key] = class[key] + 1

			if entry.Status == "converted" and not entry.Ignored[1] then
				outfit.Whole = outfit.Whole + 1
				class.Whole = class.Whole + 1
			end

			for _, property in ipairs(entry.Ignored) do
				count(result.Ignored, entry.Class .. "." .. property)
			end
		end

		result.Parts = result.Parts + outfit.Parts
		result.Converted = result.Converted + outfit.Converted
		list.insert(result.Outfits, outfit)
	end

	table.sort(result.Outfits, function(a, b)
		local a_share, b_share = a.Whole / a.Parts, b.Whole / b.Parts

		if a_share ~= b_share then return a_share > b_share end

		return a.Name < b.Name
	end)

	return result
end

-- every outfit saved under a folder by its path below it, and the ones that could not be read with why
function pac_report.LoadFolder(directory)
	local outfits, failed = {}, {}

	local function walk(dir)
		for _, name in ipairs(vfs.Find("os:" .. dir) or {}) do
			local path = dir .. name

			if name:ends_with(".txt") then
				local ok, data = pcall(pac_outfit.Load, "os:" .. path)

				if ok and type(data) == "table" then
					outfits[path:sub(#directory + 1)] = data
				else
					failed[path:sub(#directory + 1)] = tostring(data)
				end
			elseif vfs.IsDirectory("os:" .. path) then
				walk(path .. "/")
			end
		end
	end

	walk(directory)
	return outfits, failed
end

-- path is pac3's examples.lua, or with pac3_core (pac3's core/client/ folder, for the defaults) a folder of outfits
function pac_report.Print(path, pac3_core)
	local defaults = pac_report.LoadDefaults(pac3_core or (path:match("^(.*/pac3/)") .. "core/client/"))
	local outfits, failed

	if path:ends_with("/") then
		outfits, failed = pac_report.LoadFolder(path)
	else
		outfits = pac_report.LoadExamples(path)
	end

	for name, why in pairs(failed or {}) do
		logf("could not read %s: %s\n", name, why)
	end

	local result = pac_report.Build(outfits, defaults)
	logf(
		"%d parts in %d outfits, %d converted\n\n",
		result.Parts,
		#result.Outfits,
		result.Converted
	)
	logf("%-32s %5s %5s %5s %5s %5s\n", "outfit", "parts", "whole", "part", "drop", "lost")

	for _, outfit in ipairs(result.Outfits) do
		logf(
			"%-32s %5d %5d %5d %5d %5d\n",
			outfit.Name,
			outfit.Parts,
			outfit.Whole,
			outfit.Converted - outfit.Whole,
			outfit.Dropped,
			outfit.Lost
		)
	end

	logf(
		"\n%-32s %5s %5s %5s %5s %5s\n",
		"class",
		"parts",
		"whole",
		"part",
		"drop",
		"lost"
	)
	local parts = {}

	for class, entry in pairs(result.Classes) do
		parts[class] = entry.Parts
	end

	for _, class in ipairs(sorted(parts)) do
		local entry = result.Classes[class]
		logf(
			"%-32s %5d %5d %5d %5d %5d\n",
			class,
			entry.Parts,
			entry.Whole,
			entry.Converted - entry.Whole,
			entry.Dropped,
			entry.Lost
		)
	end

	logf("\nproperties of converted parts that are not read (not at their default)\n")

	for _, key in ipairs(sorted(result.Ignored)) do
		logf("%5d  %s\n", result.Ignored[key], key)
	end

	return result
end

return pac_report
