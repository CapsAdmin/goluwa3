local T = import("test/environment.lua")
local box_grid = import("goluwa/physics/box_grid.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

local function touches(ray, box, limit)
	local near, far = 0, limit

	for _, axis in ipairs{"x", "y", "z"} do
		local origin, direction = ray.origin[axis], ray.direction[axis]
		local low, high = box["min_" .. axis], box["max_" .. axis]

		if direction == 0 then
			if origin < low or origin > high then return false end
		else
			local a, b = (low - origin) / direction, (high - origin) / direction
			near, far = math.max(near, math.min(a, b)), math.min(far, math.max(a, b))
		end
	end

	return near <= far
end

T.Test("box grid rays and boxes find every box they touch once, while boxes come and go", function()
	local seed = 77

	local function random(low, high)
		seed = seed * 16807 % 2147483647
		return low + (high - low) * seed / 2147483647
	end

	local grid = box_grid.New(8)
	local boxes = {}

	local function add(i)
		-- small ones, walls, one for the coarse cells and one for none
		local size = i == 1 and 5000 or i % 40 == 0 and 200 or i % 9 == 0 and 30 or 2
		local x, y, z = random(-150, 150), random(-60, 60), random(-150, 150)
		local bounds = {
			min_x = x,
			min_y = y,
			min_z = z,
			max_x = x + random(0, size),
			max_y = y + random(0, size),
			max_z = z + random(0, size),
		}
		boxes[i] = {bounds = bounds, handle = grid:Add(i, bounds)}
	end

	for i = 1, 600 do
		add(i)
	end

	local function visit(item, found, limit)
		found[item] = (found[item] or 0) + 1
		return limit
	end

	for step = 1, 300 do
		local direction = step % 10 == 0 and
			Vec3(0, -1, 0) or
			step % 10 == 1 and
			Vec3(1, 0, 0)
			or
			Vec3(random(-1, 1), random(-1, 1), random(-1, 1)):GetNormalized()
		local ray = {
			origin = Vec3(random(-200, 200), random(-80, 80), random(-200, 200)),
			direction = direction,
		}
		local limit = step % 3 == 0 and math.huge or random(1, 60)
		local found = {}
		grid:WalkRay(ray, limit, visit, found)

		for i, box in pairs(boxes) do
			if touches(ray, box.bounds, limit) then T(found[i])["=="](1) end
		end

		for i, count in pairs(found) do
			T(count)["=="](1)
			local b = boxes[i].bounds
			local grown = {
				min_x = b.min_x - 0.02,
				min_y = b.min_y - 0.02,
				min_z = b.min_z - 0.02,
				max_x = b.max_x + 0.02,
				max_y = b.max_y + 0.02,
				max_z = b.max_z + 0.02,
			}
			T(touches(ray, grown, limit + 0.1))["=="](true)
		end

		local reach = step % 20 == 0 and math.huge or random(0, 60)
		local origin = ray.origin
		local area = {
			min_x = origin.x - reach,
			min_y = origin.y - reach,
			min_z = origin.z - reach,
			max_x = origin.x + reach,
			max_y = origin.y + reach,
			max_z = origin.z + reach,
		}
		found = {}
		grid:WalkBox(area, visit, found)

		for i, box in pairs(boxes) do
			local b = box.bounds
			local gap = math.max(
				b.min_x - area.max_x,
				area.min_x - b.max_x,
				b.min_y - area.max_y,
				area.min_y - b.max_y,
				b.min_z - area.max_z,
				area.min_z - b.max_z
			)

			if gap <= 0 then T(found[i])["=="](1) end

			if gap > 0.02 then T(found[i])["=="](nil) end
		end

		local moved = 1 + math.floor(random(0, 599))
		grid:Remove(boxes[moved].handle)
		add(moved)
	end
end)
