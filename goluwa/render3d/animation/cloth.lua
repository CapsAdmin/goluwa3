local ffi = require("ffi")
local solver = import("goluwa/render3d/cloth/solver.lua")
local Cloth = {}
Cloth.__index = Cloth
Cloth.SUBSTEP = 1 / 120
Cloth.ITERATIONS = 3
Cloth.DAMPING = 8
Cloth.BEND_COMPLIANCE = 6e-4
Cloth.GRAVITY_SCALE = 1.6
Cloth.COLLISION_MARGIN = 0.01
Cloth.AIR_DRAG = 0.15
Cloth.FRICTION = 0.3
local Doubles = ffi.typeof("double[?]")
local descriptions = setmetatable({}, {__mode = "k"})

local function get_description(desc)
	if descriptions[desc] then return descriptions[desc] end

	local count = desc.count
	local rest, inv_mass, attraction, gravity, bone = {}, {}, {}, {}, {}
	local constraints = {}

	for node = 0, count - 1 do
		rest[node * 3 + 1], rest[node * 3 + 2], rest[node * 3 + 3] = 0, 0, 0
		inv_mass[node + 1] = desc.inv_mass[node]
		attraction[node + 1] = desc.attraction[node]
		gravity[node + 1] = desc.gravity[node] * Cloth.GRAVITY_SCALE
		bone[node + 1] = desc.node_bone[node]
	end

	for rod = 0, desc.rod_count - 1 do
		local o = #constraints
		constraints[o + 1], constraints[o + 2] = desc.rod_nodes[rod * 2], desc.rod_nodes[rod * 2 + 1]
		constraints[o + 3], constraints[o + 4] = desc.rod_limits[rod * 2], desc.rod_limits[rod * 2 + 1]
		constraints[o + 5] = 0
	end

	for bend = 0, desc.bend_count - 1 do
		local o = #constraints
		constraints[o + 1], constraints[o + 2] = desc.bend_nodes[bend * 2], desc.bend_nodes[bend * 2 + 1]
		constraints[o + 3], constraints[o + 4] = desc.bend_rest[bend], desc.bend_rest[bend]
		constraints[o + 5] = Cloth.BEND_COMPLIANCE
	end

	local description = solver.NewDescription{
		particles = count,
		rest = rest,
		inv_mass = inv_mass,
		attraction = attraction,
		gravity = gravity,
		bone = bone,
		constraints = constraints,
		substep = Cloth.SUBSTEP,
		iterations = Cloth.ITERATIONS,
		damping = Cloth.DAMPING,
		pressure = Cloth.AIR_DRAG,
		thickness = Cloth.COLLISION_MARGIN,
		friction = Cloth.FRICTION,
		turbulence = 0.3,
		toward_target = true,
	}
	descriptions[desc] = description
	return description
end

function Cloth.New(skeleton)
	local desc = skeleton.Cloth
	local count = desc.count
	local capsule_floats = math.max(desc.capsule_count * 8, 1)
	local self = setmetatable(
		{
			desc = desc,
			skeleton = skeleton,
			instance = solver.NewInstance(get_description(desc)),
			target = Doubles(count * 3),
			target_previous = Doubles(count * 3),
			target_start = Doubles(count * 3),
			capsules = Doubles(capsule_floats),
			capsules_previous = Doubles(capsule_floats),
			bind_rotation = ffi.new("float[?]", skeleton.BoneCount * 9),
			bounds = {min_x = 0, min_y = 0, min_z = 0, max_x = 0, max_y = 0, max_z = 0},
		},
		Cloth
	)
	local bind = skeleton.BindLocal
	local rotation = self.bind_rotation

	for node = 0, count - 1 do
		local bone = desc.node_bone[node]

		if bone >= 0 and desc.inv_mass[node] > 0 then
			local x, y, z, w = bind[bone * 7 + 3], bind[bone * 7 + 4], bind[bone * 7 + 5], bind[bone * 7 + 6]
			local o = bone * 9
			rotation[o], rotation[o + 1], rotation[o + 2] = 1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)
			rotation[o + 3], rotation[o + 4], rotation[o + 5] = 2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)
			rotation[o + 6], rotation[o + 7], rotation[o + 8] = 2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)
		end
	end

	return self
end

function Cloth:Advance(dt, matrix, owner)
	self.owner = owner
	self.instance:Advance(dt, matrix)
end

function Cloth:Remove()
	self.instance:Remove()
end

function Cloth:GetInstance()
	return self.instance
end

local function compute_targets(desc, world, target)
	local target_start, target_bone, target_offset, target_alpha = desc.target_start, desc.target_bone, desc.target_offset, desc.target_alpha

	for node = 0, desc.count - 1 do
		local x, y, z, total = 0, 0, 0, 0

		for k = target_start[node], target_start[node + 1] - 1 do
			local w = target_bone[k] * 12
			local ox, oy, oz = target_offset[k * 3], target_offset[k * 3 + 1], target_offset[k * 3 + 2]
			local alpha = target_alpha[k]
			x = x + (
					world[w] * ox + world[w + 1] * oy + world[w + 2] * oz + world[w + 3]
				) * alpha
			y = y + (
					world[w + 4] * ox + world[w + 5] * oy + world[w + 6] * oz + world[w + 7]
				) * alpha
			z = z + (
					world[w + 8] * ox + world[w + 9] * oy + world[w + 10] * oz + world[w + 11]
				) * alpha
			total = total + alpha
		end

		if total > 0 then
			target[node * 3], target[node * 3 + 1], target[node * 3 + 2] = x / total, y / total, z / total
		end
	end
end

-- the gpu adds each cloth bone's simulated offset from its target to these matrices before skinning
function Cloth:Apply(rig)
	local instance = self.instance

	if not instance.initialized and instance.dt == 0 then return end

	local desc, target = self.desc, self.target
	local count = desc.count
	local inv_mass = desc.inv_mass
	local world, matrices = rig.world, rig.matrices
	compute_targets(desc, world, target)
	local capsules = self.capsules

	for c = 0, desc.capsule_count - 1 do
		local w = desc.capsule_bone[c] * 12
		local o = c * 8

		for end_point = 0, 1 do
			local px, py, pz = desc.capsule_points[c * 6 + end_point * 3],
			desc.capsule_points[c * 6 + end_point * 3 + 1],
			desc.capsule_points[c * 6 + end_point * 3 + 2]
			capsules[o + end_point * 3] = world[w] * px + world[w + 1] * py + world[w + 2] * pz + world[w + 3]
			capsules[o + end_point * 3 + 1] = world[w + 4] * px + world[w + 5] * py + world[w + 6] * pz + world[w + 7]
			capsules[o + end_point * 3 + 2] = world[w + 8] * px + world[w + 9] * py + world[w + 10] * pz + world[w + 11]
		end

		capsules[o + 6], capsules[o + 7] = desc.capsule_radius[c * 2], desc.capsule_radius[c * 2 + 1]
	end

	local t = instance:Prepare()
	local target_start, target_previous, capsules_previous = self.target_start, self.target_previous, self.capsules_previous

	if instance.reset then
		ffi.copy(target_start, target, count * 24)
		ffi.copy(capsules_previous, capsules, desc.capsule_count * 64)
	else
		for node = 0, count * 3 - 3, 3 do
			local x, y, z = target_previous[node], target_previous[node + 1], target_previous[node + 2]
			target_start[node], target_start[node + 1], target_start[node + 2] = t[0] * x + t[1] * y + t[2] * z + t[3],
			t[4] * x + t[5] * y + t[6] * z + t[7],
			t[8] * x + t[9] * y + t[10] * z + t[11]
		end

		for k = 0, desc.capsule_count * 8 - 8, 8 do
			for e = k, k + 3, 3 do
				local x, y, z = capsules_previous[e], capsules_previous[e + 1], capsules_previous[e + 2]
				capsules_previous[e], capsules_previous[e + 1], capsules_previous[e + 2] = t[0] * x + t[1] * y + t[2] * z + t[3],
				t[4] * x + t[5] * y + t[6] * z + t[7],
				t[8] * x + t[9] * y + t[10] * z + t[11]
			end
		end
	end

	instance.targets_start = target_start
	instance.targets_end = target
	local colliders = instance:GetColliders()

	for c = 0, math.min(desc.capsule_count, solver.MAX_COLLIDERS) - 1 do
		local o = c * 8
		solver.WriteCapsule(
			colliders,
			c * 28,
			capsules_previous[o],
			capsules_previous[o + 1],
			capsules_previous[o + 2],
			capsules_previous[o + 3],
			capsules_previous[o + 4],
			capsules_previous[o + 5],
			capsules[o],
			capsules[o + 1],
			capsules[o + 2],
			capsules[o + 3],
			capsules[o + 4],
			capsules[o + 5],
			capsules[o + 6],
			capsules[o + 7]
		)
	end

	local min_x, min_y, min_z, max_x, max_y, max_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for node = 0, count * 3 - 3, 3 do
		local x, y, z = target[node], target[node + 1], target[node + 2]

		if x < min_x then min_x = x end

		if y < min_y then min_y = y end

		if z < min_z then min_z = z end

		if x > max_x then max_x = x end

		if y > max_y then max_y = y end

		if z > max_z then max_z = z end
	end

	local m = instance.next_matrix
	local cx, cy, cz = (min_x + max_x) * 0.5, (min_y + max_y) * 0.5, (min_z + max_z) * 0.5
	local wx = m[0] * cx + m[1] * cy + m[2] * cz + m[3]
	local wy = m[4] * cx + m[5] * cy + m[6] * cz + m[7]
	local wz = m[8] * cx + m[9] * cy + m[10] * cz + m[11]
	local reach = math.sqrt((max_x - min_x) ^ 2 + (max_y - min_y) ^ 2 + (max_z - min_z) ^ 2) * 0.5 * math.sqrt(m[0] * m[0] + m[4] * m[4] + m[8] * m[8])
	local bounds = self.bounds
	bounds.min_x, bounds.min_y, bounds.min_z = wx - reach, wy - reach, wz - reach
	bounds.max_x, bounds.max_y, bounds.max_z = wx + reach, wy + reach, wz + reach
	instance:SetColliderCount(
		solver.CollectBodies(instance, math.min(desc.capsule_count, solver.MAX_COLLIDERS), bounds, self.owner)
	)
	-- where the last step leaves them
	local done = instance.blend_end

	for k = 0, count * 3 - 1 do
		target_previous[k] = target_start[k] + (target[k] - target_start[k]) * done
	end

	for k = 0, desc.capsule_count * 8 - 1 do
		capsules_previous[k] = capsules_previous[k] + (capsules[k] - capsules_previous[k]) * done
	end

	local parents, bind_rotation, inverse_bind, node_bone = self.skeleton.parents, self.bind_rotation, self.skeleton.InverseBind, desc.node_bone

	for node = 0, count - 1 do
		local bone = node_bone[node]

		if bone >= 0 and inv_mass[node] > 0 then
			local p = parents[bone] * 12
			local r = bone * 9
			local w = bone * 12
			local a00, a01, a02 = world[p], world[p + 1], world[p + 2]
			local a10, a11, a12 = world[p + 4], world[p + 5], world[p + 6]
			local a20, a21, a22 = world[p + 8], world[p + 9], world[p + 10]
			local r00, r01, r02, r10, r11, r12, r20, r21, r22 = bind_rotation[r],
			bind_rotation[r + 1],
			bind_rotation[r + 2],
			bind_rotation[r + 3],
			bind_rotation[r + 4],
			bind_rotation[r + 5],
			bind_rotation[r + 6],
			bind_rotation[r + 7],
			bind_rotation[r + 8]
			local o = node * 3
			world[w], world[w + 1], world[w + 2], world[w + 3] = a00 * r00 + a01 * r10 + a02 * r20,
			a00 * r01 + a01 * r11 + a02 * r21,
			a00 * r02 + a01 * r12 + a02 * r22,
			target[o]
			world[w + 4], world[w + 5], world[w + 6], world[w + 7] = a10 * r00 + a11 * r10 + a12 * r20,
			a10 * r01 + a11 * r11 + a12 * r21,
			a10 * r02 + a11 * r12 + a12 * r22,
			target[o + 1]
			world[w + 8], world[w + 9], world[w + 10], world[w + 11] = a20 * r00 + a21 * r10 + a22 * r20,
			a20 * r01 + a21 * r11 + a22 * r21,
			a20 * r02 + a21 * r12 + a22 * r22,
			target[o + 2]
			local m00, m01, m02, m03 = world[w], world[w + 1], world[w + 2], world[w + 3]
			local m10, m11, m12, m13 = world[w + 4], world[w + 5], world[w + 6], world[w + 7]
			local m20, m21, m22, m23 = world[w + 8], world[w + 9], world[w + 10], world[w + 11]
			local b00, b01, b02, b03 = inverse_bind[w], inverse_bind[w + 1], inverse_bind[w + 2], inverse_bind[w + 3]
			local b10, b11, b12, b13 = inverse_bind[w + 4], inverse_bind[w + 5], inverse_bind[w + 6], inverse_bind[w + 7]
			local b20, b21, b22, b23 = inverse_bind[w + 8], inverse_bind[w + 9], inverse_bind[w + 10], inverse_bind[w + 11]
			matrices[w] = m00 * b00 + m01 * b10 + m02 * b20
			matrices[w + 1] = m00 * b01 + m01 * b11 + m02 * b21
			matrices[w + 2] = m00 * b02 + m01 * b12 + m02 * b22
			matrices[w + 3] = m00 * b03 + m01 * b13 + m02 * b23 + m03
			matrices[w + 4] = m10 * b00 + m11 * b10 + m12 * b20
			matrices[w + 5] = m10 * b01 + m11 * b11 + m12 * b21
			matrices[w + 6] = m10 * b02 + m11 * b12 + m12 * b22
			matrices[w + 7] = m10 * b03 + m11 * b13 + m12 * b23 + m13
			matrices[w + 8] = m20 * b00 + m21 * b10 + m22 * b20
			matrices[w + 9] = m20 * b01 + m21 * b11 + m22 * b21
			matrices[w + 10] = m20 * b02 + m21 * b12 + m22 * b22
			matrices[w + 11] = m20 * b03 + m21 * b13 + m22 * b23 + m23
		end
	end

	solver.Queue(instance)
end

return Cloth
