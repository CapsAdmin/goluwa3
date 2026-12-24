local ffi = require("ffi")
-- a builtin LuaJIT cannot record ends the trace so the side traces of the traversal do not inherit the locals of its callers
local trace_break = import("goluwa/jit/tracebreak.lua")
local bvh = {}
bvh.DefaultLeafItemCount = bvh.DefaultLeafItemCount or 8
-- stands in for the inverse of a direction of 0: endless times nothing would not be a number
local PARALLEL = 1e30

-- one axis of ray.inv_direction
function bvh.GetInverse(direction)
	return direction ~= 0 and 1 / direction or PARALLEL
end

function bvh.RayAABBIntersection(ray, bounds)
	local tx1 = (bounds.min_x - ray.origin.x) * ray.inv_direction.x
	local tx2 = (bounds.max_x - ray.origin.x) * ray.inv_direction.x
	local tmin = math.min(tx1, tx2)
	local tmax = math.max(tx1, tx2)
	local ty1 = (bounds.min_y - ray.origin.y) * ray.inv_direction.y
	local ty2 = (bounds.max_y - ray.origin.y) * ray.inv_direction.y
	tmin = math.max(tmin, math.min(ty1, ty2))
	tmax = math.min(tmax, math.max(ty1, ty2))
	local tz1 = (bounds.min_z - ray.origin.z) * ray.inv_direction.z
	local tz2 = (bounds.max_z - ray.origin.z) * ray.inv_direction.z
	tmin = math.max(tmin, math.min(tz1, tz2))
	tmax = math.min(tmax, math.max(tz1, tz2))
	return tmax >= tmin and tmax >= 0 and tmin <= ray.max_distance, tmin, tmax
end

function bvh.AABBIntersects(a, b)
	if not (a and b) then return false end

	if a.min_x > b.max_x or b.min_x > a.max_x then return false end

	if a.min_y > b.max_y or b.min_y > a.max_y then return false end

	if a.min_z > b.max_z or b.min_z > a.max_z then return false end

	return true
end

local DoubleArray = ffi.typeof("double[?]")
local IntArray = ffi.typeof("int32_t[?]")
-- the centers of a node's items are sorted into this many slices per axis, and the node is split between two of them
local BIN_COUNT = 8
-- boxes without a finite size would make every split cost the same
local MAX_SIZE = 1e9
local bin_min_x, bin_min_y, bin_min_z = DoubleArray(BIN_COUNT), DoubleArray(BIN_COUNT), DoubleArray(BIN_COUNT)
local bin_max_x, bin_max_y, bin_max_z = DoubleArray(BIN_COUNT), DoubleArray(BIN_COUNT), DoubleArray(BIN_COUNT)
local bin_items = IntArray(BIN_COUNT)
local right_costs = DoubleArray(BIN_COUNT)

local function get_bin(center, low, scale)
	return math.min(math.floor((center - low) * scale), BIN_COUNT - 1)
end

local function get_cost(count, min_x, min_y, min_z, max_x, max_y, max_z)
	local x = math.max(math.min(max_x - min_x, MAX_SIZE), 0)
	local y = math.max(math.min(max_y - min_y, MAX_SIZE), 0)
	local z = math.max(math.min(max_z - min_z, MAX_SIZE), 0)
	return (x * y + y * z + z * x) * count
end

local function fill_bins(data, first, last, centers, low, scale)
	local order = data.order
	local min_x, min_y, min_z = data.min_x, data.min_y, data.min_z
	local max_x, max_y, max_z = data.max_x, data.max_y, data.max_z

	for bin = 0, BIN_COUNT - 1 do
		bin_items[bin] = 0
		bin_min_x[bin], bin_min_y[bin], bin_min_z[bin] = math.huge, math.huge, math.huge
		bin_max_x[bin], bin_max_y[bin], bin_max_z[bin] = -math.huge, -math.huge, -math.huge
	end

	for p = first, last do
		local i = order[p]
		local bin = get_bin(centers[i], low, scale)
		bin_items[bin] = bin_items[bin] + 1
		bin_min_x[bin] = math.min(bin_min_x[bin], min_x[i])
		bin_min_y[bin] = math.min(bin_min_y[bin], min_y[i])
		bin_min_z[bin] = math.min(bin_min_z[bin], min_z[i])
		bin_max_x[bin] = math.max(bin_max_x[bin], max_x[i])
		bin_max_y[bin] = math.max(bin_max_y[bin], max_y[i])
		bin_max_z[bin] = math.max(bin_max_z[bin], max_z[i])
	end
end

-- the cheapest place to cut the filled bins: how likely a ray is to enter each side (its surface) times the items it then has to look at
local function find_cheapest_cut()
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
	local count = 0

	for bin = BIN_COUNT - 1, 1, -1 do
		count = count + bin_items[bin]
		min_x, max_x = math.min(min_x, bin_min_x[bin]), math.max(max_x, bin_max_x[bin])
		min_y, max_y = math.min(min_y, bin_min_y[bin]), math.max(max_y, bin_max_y[bin])
		min_z, max_z = math.min(min_z, bin_min_z[bin]), math.max(max_z, bin_max_z[bin])
		right_costs[bin] = get_cost(count, min_x, min_y, min_z, max_x, max_y, max_z)
	end

	min_x, min_y, min_z = math.huge, math.huge, math.huge
	max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
	count = 0
	local best_cost, best_bin = math.huge, 0

	-- the first and the last bin are never empty, so neither side is
	for bin = 0, BIN_COUNT - 2 do
		count = count + bin_items[bin]
		min_x, max_x = math.min(min_x, bin_min_x[bin]), math.max(max_x, bin_max_x[bin])
		min_y, max_y = math.min(min_y, bin_min_y[bin]), math.max(max_y, bin_max_y[bin])
		min_z, max_z = math.min(min_z, bin_min_z[bin]), math.max(max_z, bin_max_z[bin])
		local cost = get_cost(count, min_x, min_y, min_z, max_x, max_y, max_z) + right_costs[bin + 1]

		if cost < best_cost then best_cost, best_bin = cost, bin end
	end

	return best_cost, best_bin
end

local function partition(order, first, last, centers, low, scale, cut)
	local i, j = first, last

	while i <= j do
		if get_bin(centers[order[i]], low, scale) <= cut then
			i = i + 1
		else
			order[i], order[j] = order[j], order[i]
			j = j - 1
		end
	end

	return j
end

local function build_node(data, first, last)
	local order = data.order
	local min_x_a, min_y_a, min_z_a = data.min_x, data.min_y, data.min_z
	local max_x_a, max_y_a, max_z_a = data.max_x, data.max_y, data.max_z
	local cx_a, cy_a, cz_a = data.cx, data.cy, data.cz
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
	local cmin_x, cmin_y, cmin_z = math.huge, math.huge, math.huge
	local cmax_x, cmax_y, cmax_z = -math.huge, -math.huge, -math.huge

	for p = first, last do
		local i = order[p]
		min_x, max_x = math.min(min_x, min_x_a[i]), math.max(max_x, max_x_a[i])
		min_y, max_y = math.min(min_y, min_y_a[i]), math.max(max_y, max_y_a[i])
		min_z, max_z = math.min(min_z, min_z_a[i]), math.max(max_z, max_z_a[i])
		cmin_x, cmax_x = math.min(cmin_x, cx_a[i]), math.max(cmax_x, cx_a[i])
		cmin_y, cmax_y = math.min(cmin_y, cy_a[i]), math.max(cmax_y, cy_a[i])
		cmin_z, cmax_z = math.min(cmin_z, cz_a[i]), math.max(cmax_z, cz_a[i])
	end

	local node = {
		aabb = {
			min_x = min_x,
			min_y = min_y,
			min_z = min_z,
			max_x = max_x,
			max_y = max_y,
			max_z = max_z,
		},
	}
	local count = last - first + 1

	if count > data.leaf_item_count then
		local best_cost, best_bin, best_centers, best_low, best_scale = math.huge

		for axis = 1, 3 do
			local centers, low, high = cx_a, cmin_x, cmax_x

			if axis == 2 then
				centers, low, high = cy_a, cmin_y, cmax_y
			elseif axis == 3 then
				centers, low, high = cz_a, cmin_z, cmax_z
			end

			if high > low then
				local scale = BIN_COUNT / (high - low)
				fill_bins(data, first, last, centers, low, scale)
				local cost, bin = find_cheapest_cut()

				if cost < best_cost then
					best_cost, best_bin, best_centers, best_low, best_scale = cost, bin, centers, low, scale
				end
			end
		end

		-- items that all have the same center cannot be told apart
		if best_centers then
			local mid = partition(order, first, last, best_centers, best_low, best_scale, best_bin)
			node.left = build_node(data, first, mid)
			node.right = build_node(data, mid + 1, last)
			return node
		end
	end

	node.first = first + 1
	node.last = last + 1
	return node
end

local function get_finite(center)
	if center ~= center then return 0 end

	return math.min(math.max(center, -MAX_SIZE), MAX_SIZE)
end

-- a tree over items with boxes, split where rays and boxes have the least to look at. sorts the items so that every leaf is a range of them
function bvh.Build(items, get_bounds, get_centroid, leaf_item_count)
	local count = items and #items or 0

	if count == 0 then return nil end

	local data = {
		leaf_item_count = leaf_item_count or bvh.DefaultLeafItemCount,
		order = IntArray(count),
		min_x = DoubleArray(count),
		min_y = DoubleArray(count),
		min_z = DoubleArray(count),
		max_x = DoubleArray(count),
		max_y = DoubleArray(count),
		max_z = DoubleArray(count),
		cx = DoubleArray(count),
		cy = DoubleArray(count),
		cz = DoubleArray(count),
	}

	for i = 0, count - 1 do
		local item = items[i + 1]
		local item_bounds = get_bounds(item)
		local cx, cy, cz = get_centroid(item)
		data.min_x[i], data.min_y[i], data.min_z[i] = item_bounds.min_x, item_bounds.min_y, item_bounds.min_z
		data.max_x[i], data.max_y[i], data.max_z[i] = item_bounds.max_x, item_bounds.max_y, item_bounds.max_z
		data.cx[i], data.cy[i], data.cz[i] = get_finite(cx), get_finite(cy), get_finite(cz)
		data.order[i] = i
	end

	local root = build_node(data, 0, count - 1)
	local ordered = {}

	for p = 0, count - 1 do
		ordered[p + 1] = items[data.order[p] + 1]
	end

	for i = 1, count do
		items[i] = ordered[i]
	end

	return {items = items, root = root}
end

function bvh.TraverseRay(ray, node, visit_leaf, context, closest_hit, closest_distance)
	closest_distance = closest_distance or math.huge
	local hit_node, node_tmin = bvh.RayAABBIntersection(ray, node.aabb)

	if not hit_node or node_tmin > closest_distance then
		return closest_hit, closest_distance
	end

	local node_stack = context and context.node_stack or {}
	local tmin_stack = context and context.tmin_stack or {}
	node_stack[1] = node
	tmin_stack[1] = node_tmin
	local stack_size = 1

	while stack_size > 0 do
		local current = node_stack[stack_size]
		local current_tmin = tmin_stack[stack_size]
		node_stack[stack_size] = nil
		tmin_stack[stack_size] = nil
		stack_size = stack_size - 1

		if current_tmin <= closest_distance then
			if current.first then
				closest_hit, closest_distance = visit_leaf(current, context, closest_hit, closest_distance)
			else
				local left = current.left
				local right = current.right
				local left_hit, left_tmin = bvh.RayAABBIntersection(ray, left.aabb)
				local right_hit, right_tmin = bvh.RayAABBIntersection(ray, right.aabb)

				if left_hit and left_tmin <= closest_distance then
					if right_hit and right_tmin <= closest_distance then
						if left_tmin <= right_tmin then
							stack_size = stack_size + 1
							node_stack[stack_size] = right
							tmin_stack[stack_size] = right_tmin
							stack_size = stack_size + 1
							node_stack[stack_size] = left
							tmin_stack[stack_size] = left_tmin
						else
							stack_size = stack_size + 1
							node_stack[stack_size] = left
							tmin_stack[stack_size] = left_tmin
							stack_size = stack_size + 1
							node_stack[stack_size] = right
							tmin_stack[stack_size] = right_tmin
						end
					else
						stack_size = stack_size + 1
						node_stack[stack_size] = left
						tmin_stack[stack_size] = left_tmin
					end
				elseif right_hit and right_tmin <= closest_distance then
					stack_size = stack_size + 1
					node_stack[stack_size] = right
					tmin_stack[stack_size] = right_tmin
				end
			end
		end
	end

	return closest_hit, closest_distance
end

function bvh.TraverseAABB(bounds, node, visit_leaf, context, result)
	if not (bounds and node and visit_leaf) then return result end

	trace_break()
	local intersects = bvh.AABBIntersects

	if not intersects(bounds, node.aabb) then return result end

	local node_stack = context and context.node_stack or {}
	node_stack[1] = node
	local stack_size = 1

	while stack_size > 0 do
		local current = node_stack[stack_size]
		node_stack[stack_size] = nil
		stack_size = stack_size - 1

		if current.first then
			result = visit_leaf(current, context, result)
		else
			local left = current.left
			local right = current.right

			if right then
				if intersects(bounds, right.aabb) then
					stack_size = stack_size + 1
					node_stack[stack_size] = right
				end
			end

			if left then
				if intersects(bounds, left.aabb) then
					stack_size = stack_size + 1
					node_stack[stack_size] = left
				end
			end
		end
	end

	return result
end

return bvh
