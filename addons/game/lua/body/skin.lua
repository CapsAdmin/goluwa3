local ffi = require("ffi")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local abs, sqrt, max, min = math.abs, math.sqrt, math.max, math.min
-- which bones the skin of the body follows: how much of each part a place belongs to, from the joints and planes
-- through them, evened out over the surface so that it stretches instead of folding
local skin = {}
local J = shape.Joints
-- of the body that is bound right now
local torso_distance
local FINGER_ROOT = 0.008

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function segment(x, y, z, a, b)
	local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
	local px, py, pz = x - a[1], y - a[2], z - a[3]
	local length = dx * dx + dy * dy + dz * dz
	local t = max(min((px * dx + py * dy + pz * dz) / length, 1), 0)
	px, py, pz = px - dx * t, py - dy * t, pz - dz * t
	return sqrt(px * px + py * py + pz * pz)
end

-- how far a point is past joint b of a chain a, b, c, square to the way it bends
local function past(x, y, z, a, b, c)
	local ax, ay, az = b[1] - a[1], b[2] - a[2], b[3] - a[3]
	local bx, by, bz = c[1] - b[1], c[2] - b[2], c[3] - b[3]
	local la, lb = sqrt(ax * ax + ay * ay + az * az), sqrt(bx * bx + by * by + bz * bz)
	local nx, ny, nz = ax / la + bx / lb, ay / la + by / lb, az / la + bz / lb
	return (
			(
				x - b[1]
			) * nx + (
				y - b[2]
			) * ny + (
				z - b[3]
			) * nz
		) / sqrt(nx * nx + ny * ny + nz * nz)
end

local function torso_weights(add, x, y, z, share, side)
	local head = smoothstep(-0.025, 0.03, (x + 0.02) * 0.6 + (y - 1.641) * 0.8)
	local steps = {
		{"Head1", head},
		{"Neck1", smoothstep(1.54, 1.6, y + (x + 0.06) * 0.35)},
		{"Spine4", smoothstep(1.34, 1.47, y)},
		{"Spine2", smoothstep(1.2, 1.31, y)},
		{"Spine1", smoothstep(1.11, 1.22, y)},
		{"Spine", smoothstep(1.0, 1.12, y)},
		{"Pelvis", 1},
	}
	local clavicle = smoothstep(0.065, 0.16, z) * smoothstep(1.34, 1.47, y) * (
			1 - steps[2][2]
		) * 0.85 * share
	add(side .. "Clavicle", clavicle)
	local left = share - clavicle

	for _, step in ipairs(steps) do
		add(step[1], left * step[2])
		left = left * (1 - step[2])
	end
end

local function hand_weights(add, x, y, z, share, side)
	local nearest, distance, second_distance = nil, math.huge, math.huge

	for _, finger in ipairs(shape.Fingers) do
		local j = finger.spread_joints
		local d = min(
				segment(x, y, z, j[1], j[2]),
				segment(x, y, z, j[2], j[3]),
				segment(x, y, z, j[3], j[4])
			) - finger.r

		if d < distance then nearest, distance = finger, d end
	end

	local j = nearest.spread_joints
	local w = J.wrist
	local thumb = nearest.bone == "Finger0"
	local first = thumb and
		smoothstep(-0.02, 0.016, past(x, y, z, w, j[1], j[2])) or
		smoothstep(-FINGER_ROOT, FINGER_ROOT, past(x, y, z, w, j[1], j[2]))
	local bend = thumb and 0.008 or 0.0065
	local second = first * smoothstep(-bend, bend, past(x, y, z, j[1], j[2], j[3]))
	local third = second * smoothstep(-bend, bend, past(x, y, z, j[2], j[3], j[4]))
	add(side .. "Hand", share * (1 - first))
	add(side .. nearest.bone, share * (first - second))
	add(side .. nearest.bone .. "1", share * (second - third))
	add(side .. nearest.bone .. "2", share * third)
end

local function place_weights(add, x, y, z)
	local side = z >= 0 and "R_" or "L_"
	z = abs(z)
	-- the arm is what is nearer to its line than to the trunk
	local arm = 0

	if y > 0.85 and z > 0.12 then
		local d = min(segment(x, y, z, J.shoulder, J.elbow), segment(x, y, z, J.elbow, J.wrist)) - 0.05
		arm = z > 0.3 and
			1 or
			smoothstep(-0.03, 0.05, torso_distance(x, y, z) - d) * smoothstep(0.135, 0.225, z + (1.4855 - y) * 0.25)
	end

	if arm > 0 then
		local fore = smoothstep(-0.032, 0.032, past(x, y, z, J.shoulder, J.elbow, J.wrist))
		local hand = smoothstep(-0.022, 0.018, past(x, y, z, J.elbow, J.wrist, shape.Fingers[2][1]))
		add(side .. "UpperArm", arm * (1 - fore))
		add(side .. "Forearm", arm * fore * (1 - hand))

		if hand > 0 then hand_weights(add, x, y, z, arm * hand, side) end
	end

	local rest = 1 - arm

	if rest <= 0 then return end

	-- below the fold from the crotch to the hip, more so at the outside
	local fold = ((J.hip[2] - y) + (z - J.hip[3]) * 0.45) / 1.0966
	local legs = smoothstep(-0.055, 0.075, fold) * rest

	if legs > 0 then
		local own = 0.5 + 0.5 * smoothstep(0, 0.03, z)
		local shin = smoothstep(-0.04, 0.04, past(x, y, z, J.hip, J.knee, J.ankle))
		-- the joint of the foot is in the ankle, its skin bends in front of it
		local foot = smoothstep(-0.025, 0.03, J.ankle[2] - y + (x - J.ankle[1]) * 0.45)
		local toes = smoothstep(-0.018, 0.018, x - 0.09)
		local other = side == "R_" and "L_" or "R_"
		add(side .. "Thigh", legs * own * (1 - shin))
		add(other .. "Thigh", legs * (1 - own) * (1 - shin))
		add(side .. "Calf", legs * shin * (1 - foot))
		add(side .. "Foot", legs * shin * foot * (1 - toes))
		add(side .. "Toe0", legs * shin * foot * toes)
	end

	if rest - legs > 0 then torso_weights(add, x, y, z, rest - legs, side) end
end

-- calls add(name of a bone, how much) for a place on a body, before that is evened out
function skin.AddWeights(shape_of, add, x, y, z)
	torso_distance = shape_of.TorsoDistance
	place_weights(add, x, y, z)
end

-- the different places of vertices to a tenth of a micrometer: the place of each vertex, and {x, y, z} of each place
local function get_places(mesh, count)
	local place_of, points, point_count = {}, {}, 0
	local size = 2 ^ math.ceil(math.log(count * 2 + 2) / math.log(2))
	-- where to find a place by its numbers, or at the next free one after that
	local slots, rounded = ffi.new("int32_t[?]", size), ffi.new("int32_t[?]", (count + 1) * 3)

	for i = 0, count - 1 do
		local x, y, z = mesh:GetPosition(i)
		local a, b, c = math.floor(x * 1e7 + 0.5), math.floor(y * 1e7 + 0.5), math.floor(z * 1e7 + 0.5)
		local slot = (a * 7919 + b * 104729 + c * 1299709) % size
		local found = slots[slot]

		while
			found ~= 0 and
			(
				rounded[found * 3] ~= a or
				rounded[found * 3 + 1] ~= b or
				rounded[found * 3 + 2] ~= c
			)
		do
			slot = (slot + 1) % size
			found = slots[slot]
		end

		if found == 0 then
			point_count = point_count + 1
			found = point_count
			slots[slot] = found
			rounded[found * 3], rounded[found * 3 + 1], rounded[found * 3 + 2] = a, b, c
			points[found] = {x, y, z}
		end

		place_of[i] = found
	end

	return place_of, points
end

-- weights for the vertices of a mesh builder, which it also folds back to how the skeleton is bound: the fingers were
-- spread. follow(place, add, x, y, z) can change which bones a place follows: place(add, x, y, z) is what the skin there
-- does. extra has the bones on top of those of the body, shape_of is the body, see bodies.lua. Returns what a polygon has as its Skin
function skin.Bind(mesh, smoothing, follow, extra, shape_of)
	torso_distance = shape_of.TorsoDistance
	local indices = body_skeleton.GetIndices(extra)
	local bones = 0

	for _ in pairs(indices) do
		bones = bones + 1
	end

	local count = mesh:GetVertexCount()
	-- vertices at one place are one, whatever their uv
	local place_of, points = get_places(mesh, count)
	local weights = ffi.new("float[?]", (#points + 1) * bones)
	local row

	local function add(name, weight)
		local o = row + assert(indices[name], name)
		weights[o] = weights[o] + weight
	end

	for p, point in ipairs(points) do
		row = p * bones

		if follow then
			follow(place_weights, add, point[1], point[2], point[3])
		else
			place_weights(add, point[1], point[2], point[3])
		end
	end

	-- a piece goes with few of the bones, the others are left out from here on
	local used = {}

	for bone = 0, bones - 1 do
		for p = 1, #points do
			if weights[p * bones + bone] ~= 0 then
				used[#used + 1] = bone

				break
			end
		end
	end

	do
		local few = ffi.new("float[?]", (#points + 1) * #used)

		for column, bone in ipairs(used) do
			for p = 1, #points do
				few[p * #used + column - 1] = weights[p * bones + bone]
			end
		end

		weights, bones = few, #used
	end

	local neighbours = {}

	for p = 1, #points do
		neighbours[p] = {}
	end

	for i = 0, mesh.index_count - 1, 3 do
		local a, b, c = place_of[mesh.indices[i]], place_of[mesh.indices[i + 1]], place_of[mesh.indices[i + 2]]
		neighbours[a][b], neighbours[b][a] = true, true
		neighbours[b][c], neighbours[c][b] = true, true
		neighbours[c][a], neighbours[a][c] = true, true
	end

	for p = 1, #points do
		local list = {}

		for other in pairs(neighbours[p]) do
			list[#list + 1] = other
		end

		table.sort(list)
		neighbours[p] = list
	end

	for _ = 1, smoothing do
		local out = ffi.new("float[?]", (#points + 1) * bones)

		for p = 1, #points do
			local list = neighbours[p]
			local share = 0.5 / max(#list, 1)

			for bone = 0, bones - 1 do
				local sum = 0

				for i = 1, #list do
					sum = sum + weights[list[i] * bones + bone]
				end

				out[p * bones + bone] = weights[p * bones + bone] * 0.5 + sum * share
			end
		end

		weights = out
	end

	-- what turns the fingers back, by bone
	local folded = {}

	for _, finger in ipairs(shape.Fingers) do
		for _, side in ipairs{"R_", "L_"} do
			for _, joint in ipairs{"", "1", "2"} do
				folded[indices[side .. finger.bone .. joint]] = finger
			end
		end
	end

	local bone_indices = ffi.new("uint8_t[?]", count * 4)
	local bone_weights = ffi.new("float[?]", count * 4)

	for i = 0, count - 1 do
		local o = place_of[i] * bones
		-- the three that count the most
		local a, b, c, most, second, third = 0, 0, 0, 0, 0, 0

		for column = 0, bones - 1 do
			local weight = weights[o + column]

			if weight > third then
				local bone = used[column + 1]

				if weight > most then
					a, b, c, most, second, third = bone, a, b, weight, most, second
				elseif weight > second then
					b, c, second, third = bone, b, weight, second
				else
					c, third = bone, weight
				end
			end
		end

		bone_indices[i * 4], bone_weights[i * 4] = a, most
		bone_indices[i * 4 + 1], bone_weights[i * 4 + 1] = b, second
		bone_indices[i * 4 + 2], bone_weights[i * 4 + 2] = c, third
		local total = most + second + third
		local x, y, z = mesh:GetPosition(i)
		local nx, ny, nz = mesh:GetNormal(i)
		local mirror = z < 0 and -1 or 1
		local px, py, pz, qx, qy, qz = 0, 0, 0, 0, 0, 0

		for slot = 0, 2 do
			local weight = bone_weights[i * 4 + slot] / total
			bone_weights[i * 4 + slot] = weight
			local finger = weight > 0 and folded[bone_indices[i * 4 + slot]]
			local bx, by, bz, cx, cy, cz = x, y, z, x + nx, y + ny, z + nz

			if finger then
				bx, by, bz = shape.Spread(finger, x, y, z * mirror, true)
				cx, cy, cz = shape.Spread(finger, x + nx, y + ny, (z + nz) * mirror, true)
				bz, cz = bz * mirror, cz * mirror
			end

			px, py, pz = px + bx * weight, py + by * weight, pz + bz * weight
			qx, qy, qz = qx + cx * weight, qy + cy * weight, qz + cz * weight
		end

		local scale = shape.Scale
		mesh:SetPosition(i, px * scale, py * scale, pz * scale)
		mesh:SetNormal(i, qx - px, qy - py, qz - pz)
	end

	return {BoneIndices = bone_indices, BoneWeights = bone_weights, Flexes = {}}
end

return skin
