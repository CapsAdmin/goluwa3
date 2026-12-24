local Visual = import("goluwa/entities/components/visual.lua")
local AABB = import("goluwa/structs/aabb.lua")
local nearby = {}
local FIRST_REACH = 4
local LAST_REACH = 65536

local function visit(visual, query)
	if visual.Owner:GetTransient() then return end

	local aabb = visual:GetWorldAABB()
	local dx = math.max(aabb.min_x - query.x, 0, query.x - aabb.max_x)
	local dy = math.max(aabb.min_y - query.y, 0, query.y - aabb.max_y)
	local dz = math.max(aabb.min_z - query.z, 0, query.z - aabb.max_z)
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

	if distance <= query.reach then
		table.insert(query.found, {entity = visual.Owner, distance = distance})
	end
end

local function by_distance(a, b)
	return a.distance < b.distance
end

-- looks further and further until enough is within reach
function nearby.Collect(position, max_count)
	local query = {x = position.x, y = position.y, z = position.z, reach = FIRST_REACH}

	while true do
		query.found = {}
		local reach = query.reach
		Visual.Library.VisitBox(
			AABB(
				query.x - reach,
				query.y - reach,
				query.z - reach,
				query.x + reach,
				query.y + reach,
				query.z + reach
			),
			visit,
			query
		)

		if #query.found >= max_count or reach == math.huge then break end

		query.reach = reach < LAST_REACH and reach * 4 or math.huge
	end

	table.sort(query.found, by_distance)

	for i = #query.found, max_count + 1, -1 do
		query.found[i] = nil
	end

	return query.found
end

return nearby
