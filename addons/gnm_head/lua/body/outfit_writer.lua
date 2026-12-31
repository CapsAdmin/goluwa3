local data_files = import("goluwa/data_files.lua")
local files = import("lua/body/garment_files.lua")
local dressing = import("lua/body/dressing.lua")
local bodies = import("lua/body/bodies.lua")
local people = import("lua/body/people.lua")
-- writes what somebody was made into over a file of lua/body/outfits, which is what the built in outfits are
local outfit_writer = {}

-- what the file of an outfit would have to be for somebody to look like this without any changes. from is a component dressed_body or what is
-- saved of one. nil and why if there can be none
function outfit_writer.GetData(from)
	local outfit, _, changes = people.GetChanges(from)
	local data = data_files.IsName(outfit) and files.Outfits:TryRead(outfit)

	if not data then return nil, "there is no file of the outfit " .. outfit end

	changes = dressing.Clean(data, changes)
	local body = data.body or bodies.Default

	if changes.head then
		-- the build is that of the head then
		local changed = dressing.Change(data, changes)
		data.skin, data.build = changed.skin, changed.build
	else
		data.build = table.merge(data.build or {}, changes.build)
	end

	if data.build.body == body then data.build.body = nil end

	if next(changes.garments) then
		data.layers = dressing.Change(data, {garments = changes.garments}).layers
	end

	for _, garment in ipairs(data.layers) do
		if type(garment) == "table" then
			return nil,
			files.GetGarmentName(garment) .. " was changed, save it as a garment first (Construction)"
		end
	end

	return data
end

local function to_source(value)
	return (table.to_source(value, files.Outfits.KeyPriority):gsub("^return ", ""):gsub("\n$", ""))
end

-- the lines of the build with other numbers in them. What is new goes next to what is named alike
local function change_build(lines, first, last, build)
	local out, left = {}, table.copy(build)

	for i = first, last do
		local line = lines[i]
		local key, value, rest = line:match("^\t\t([%a_][%w_]*) = (.-),(%s*%-?%-?[^,\"]*)$")

		if not key then
			out[#out + 1] = {text = line}
		elseif left[key] ~= nil then
			local source = to_source(left[key])
			-- a number stays written as it was
			local is_same = value == source or tonumber(value) and tonumber(value) == left[key]
			out[#out + 1] = {
				key = key,
				text = is_same and line or "\t\t" .. key .. " = " .. source .. "," .. rest,
			}
			left[key] = nil
		end
	end

	local keys = {}

	for key in pairs(left) do
		keys[#keys + 1] = key
	end

	table.sort(keys)

	for _, key in ipairs(keys) do
		local group, at = key:match("^[^_]+"), 0

		for i, line in ipairs(out) do
			if line.key and line.key:match("^[^_]+") == group then at = i end
		end

		table.insert(
			out,
			at + 1,
			{key = key, text = "\t\t" .. key .. " = " .. to_source(left[key]) .. ","}
		)
	end

	for i, line in ipairs(out) do
		out[i] = line.text
	end

	return out
end

-- the source of an outfit made into that of other data, with only the lines changed that have to be, so that its comments stay
function outfit_writer.ChangeSource(source, data)
	local lines, out, done = {}, {}, {}

	for line in (source:gsub("\n$", "") .. "\n"):gmatch("(.-)\n") do
		lines[#lines + 1] = line
	end

	local old = assert(loadstring(source))()
	local i = 1

	while lines[i] do
		local key = lines[i]:match("^\t([%a_][%w_]*) = ")
		local last = i

		if key and lines[i]:find("{$") then
			while lines[last] and lines[last] ~= "\t}," do
				last = last + 1
			end
		end

		if lines[i] == "}" then
			for _, name in ipairs{"body", "build", "skin", "layers"} do
				if data[name] ~= nil and not done[name] then
					out[#out + 1] = "\t" .. name .. " = " .. to_source(data[name]):gsub("\n", "\n\t") .. ","
				end
			end
		end

		if not key or table.serialize_sorted{old[key]} == table.serialize_sorted{data[key]} then
			for n = i, math.min(last, #lines) do
				out[#out + 1] = lines[n]
			end
		elseif key == "build" and last > i then
			out[#out + 1] = lines[i]
			table.add(out, change_build(lines, i + 1, last - 1, data.build))
			out[#out + 1] = lines[last]
		elseif data[key] ~= nil then
			out[#out + 1] = "\t" .. key .. " = " .. to_source(data[key]):gsub("\n", "\n\t") .. ","
		end

		if key then done[key] = true end

		i = last + 1
	end

	local changed = table.concat(out, "\n") .. "\n"
	local chunk = loadstring(changed)
	local ok, result = pcall(chunk or error)

	-- one that is not written like the others is written anew
	if ok and table.serialize_sorted(result) == table.serialize_sorted(data) then
		return changed
	end

	return table.to_source(data, files.Outfits.KeyPriority)
end

-- makes the file of an outfit what somebody looks like, and all who wear it with it. Returns its path, or nil and why not
function outfit_writer.Write(name, from)
	local data, why = outfit_writer.GetData(from)

	if not data then return nil, why end

	local path = files.Outfits:Write(name, outfit_writer.ChangeSource(files.Outfits:ReadSource(name), data))
	import("lua/body/body.lua").OnClothesWritten({name}, {{files = files.Outfits, name = name}})
	return path
end

return outfit_writer
