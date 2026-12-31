local data_files = import("goluwa/data_files.lua")
local files = import("lua/body/garment_files.lua")
-- whether a garment of somebody's own (garment_files.GetGarment) can be made. It can come from another player, so it is not only one that
-- makes sense but also one that does not take forever
local garment_check = {}
local MOST_VALUES, MOST_DEPTH, MOST_TEXT, FAR = 4000, 10, 400, 1000
-- the edge of a triangle in meters, of a shell and of the small things on it
local SMALLEST_SHELL, SMALLEST_CELL = 0.002, 0.0015
local REMEMBERED = 32
local known, order = {}, {}

-- returns why it cannot be
local function check(value, key, depth, count)
	count.values = count.values + 1

	if count.values > MOST_VALUES then return "it is too much" end

	local kind = type(value)

	if kind == "number" then
		if not (math.abs(value) <= FAR) then return key .. " is no size" end

		if key == "cell" and value < SMALLEST_CELL then
			return "its cells are too small"
		end
	elseif kind == "string" then
		if #value > MOST_TEXT then return key .. " is too long" end
	elseif kind == "table" then
		if depth > MOST_DEPTH or getmetatable(value) then return "it is too deep" end

		if
			value.kind == "shell" and
			not (
				tonumber(value.cell) and
				value.cell >= SMALLEST_SHELL
			)
		then
			return "its cells are too small"
		end

		for name, other in pairs(value) do
			if type(name) ~= "number" and type(name) ~= "string" then
				return "it has a key that is none"
			end

			local why = check(other, name, depth + 1, count)

			if why then return why end
		end
	elseif kind ~= "boolean" then
		return "it has a " .. kind
	end
end

-- returns why data can not be worn in a slot, or nil. Quick, as it is asked again with each change
function garment_check.GetProblem(data, slot)
	if type(data) ~= "table" or type(data.pieces) ~= "table" then
		return "it has no data"
	end

	if (data.slot or "top") ~= slot then return "it is not worn there" end

	return check(data, "garment", 0, {values = 0})
end

function garment_check.IsValid(garment, slot)
	return data_files.IsName(garment.base) and
		files.Garments:TryRead(garment.base) ~= nil and
		garment_check.GetProblem(garment.data, slot) == nil
end

-- the data of a garment, or that of the one it was made out of when it is none that can be made, on a body (bodies.lua)
function garment_check.GetUsable(garment, body)
	local key = body .. "\n" .. table.serialize_sorted(garment.data)

	if known[key] == nil then
		local ok, err = pcall(import("lua/body/garments.lua").Plan, {body = body, layers = {garment.data}})

		if not ok then
			logf("[body] an own %s can not be made: %s\n", garment.base, err)
		end

		known[key] = ok
		order[#order + 1] = key

		if #order > REMEMBERED then known[table.remove(order, 1)] = nil end
	end

	return known[key] and garment.data or files.Garments:Read(garment.base)
end

return garment_check
