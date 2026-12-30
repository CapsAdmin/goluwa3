-- how large a character is on the stage (stage.lua), over what it wears: how tall it is, its shoulders, an arm and a leg from joint to joint, and as a
-- tape around the chest, the waist and the hips would say. In centimeters of a person, as the ruler next to it
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local biped = import("lua/biped.lua")
local stage_measure = {}
-- the bones that are measured around, without the arms and the head
local TRUNK = {
	"body",
	"waist",
	"spine",
	"chest",
	"back",
	"clavicle_l",
	"clavicle_r",
	"thigh_l",
	"thigh_r",
}
local HEAD = {"head"}
local LINES = {
	{text = "shoulders", "upperarm_l", "upperarm_r"},
	{text = "arm", "upperarm_l", "forearm_l", "hand_l"},
	{text = "leg", "thigh_r", "calf_r", "foot_r"},
}
-- under the arms, as those are left out. Where a tape is put, as a share of the way from the pelvis to between the shoulders, and whether it is where it is the longest there
local TAPES = {
	{text = "chest", from = 0.5, to = 0.74, is_longest = true},
	{text = "waist", from = 0.18, to = 0.5},
	{text = "hips", from = -0.28, to = 0.15, is_longest = true},
}
local LOWEST, HIGHEST, SLICES = -0.28, 0.74, 48
-- what is measured moves while an animation plays
local INTERVAL = 0.2
local measured, measured_at, measured_rig, measured_version

local function get_flags(rig, names)
	local out = {}

	for _, name in ipairs(names) do
		if biped.HasBone(rig, name) then
			out[rig.bone_indices[biped.GetBoneName(rig, name):lower()]] = true
		end
	end

	return out
end

-- the bone that a vertex is on the most
local function get_bone(skin, vertex)
	local o = vertex * 4
	local best = o

	for i = o + 1, o + 3 do
		if skin.BoneWeights[i] > skin.BoneWeights[best] then best = i end
	end

	return skin.BoneIndices[best]
end

-- the corners of a tape around points, {x, y}, and how long it is
local function get_tape(points)
	if #points < 3 then return end

	table.sort(points, function(a, b)
		if a[1] ~= b[1] then return a[1] < b[1] end

		return a[2] < b[2]
	end)

	local hull = {}

	local function add(point, first)
		while #hull > first do
			local a, b = hull[#hull - 1], hull[#hull]

			if (b[1] - a[1]) * (point[2] - a[2]) - (b[2] - a[2]) * (point[1] - a[1]) > 0 then
				break
			end

			hull[#hull] = nil
		end

		hull[#hull + 1] = point
	end

	for i = 1, #points do
		add(points[i], 1)
	end

	local first = #hull

	for i = #points - 1, 1, -1 do
		add(points[i], first)
	end

	local length = 0

	for i = 2, #hull do
		length = length + math.sqrt((hull[i][1] - hull[i - 1][1]) ^ 2 + (hull[i][2] - hull[i - 1][2]) ^ 2)
	end

	return hull, length
end

local function each_mesh(owner, rig, callback)
	local entities = {owner}

	for _, child in ipairs(owner:GetChildrenList()) do
		entities[#entities + 1] = child
	end

	for _, entity in ipairs(entities) do
		local visual = entity.visual

		if visual and visual.Visible and not visual.Loading then
			for _, primitive in ipairs(visual.ModelPrimitives) do
				local mesh = primitive:IsValid() and not primitive.Hidden and primitive.Polygon3D

				-- those of clothes have a rig of their own with the same bones
				if
					mesh and
					mesh.SkinRig and
					mesh.Skin and
					mesh.SkinSource and
					mesh.SkinRig.skeleton.BoneCount >= rig.skeleton.BoneCount
				then
					callback(mesh)
				end
			end
		end
	end
end

local function measure(owner, rig)
	local function get(name)
		return Vec3(rig:GetBonePosition(biped.GetBoneName(rig, name)))
	end

	local out = {}

	for _, line in ipairs(LINES) do
		local points, length = {}, 0

		for i, name in ipairs(line) do
			if not biped.HasBone(rig, name) then
				points = nil

				break
			end

			points[i] = get(name)

			if i > 1 then length = length + (points[i] - points[i - 1]):GetLength() end
		end

		if points then
			out[#out + 1] = {text = line.text, points = points, length = length}
		end
	end

	if not (biped.HasBone(rig, "body") and biped.HasBone(rig, "back")) then
		return out
	end

	local low = get("body")
	local up = get("back") - low
	local long = up:GetLength()
	up = up / long
	local ahead = Vec3(0, 0, 1) - up * up.z
	ahead = ahead:GetNormalized()
	local side = up:GetCross(ahead)
	local slices = {}

	for i = 0, SLICES do
		slices[i] = {}
	end

	local step = (HIGHEST - LOWEST) * long / SLICES
	local start = LOWEST * long
	local top = -math.huge
	local x, y, h = {}, {}, {}

	each_mesh(owner, rig, function(mesh)
		local positions, indices, count = raycast.GetPosed(mesh)

		if not positions then return end

		local skin = mesh.Skin
		local bones = mesh.SkinRig
		local trunk, head = get_flags(bones, TRUNK), get_flags(bones, HEAD)
		local is_trunk, is_head = {}, {}

		for i = 1, count * 3 do
			local vertex = indices[i] - 1

			if is_trunk[vertex] == nil then
				local bone = get_bone(skin, vertex)
				is_trunk[vertex], is_head[vertex] = trunk[bone] or false, head[bone] or false

				if is_head[vertex] then top = math.max(top, positions[vertex * 3 + 1]) end
			end
		end

		for triangle = 0, count - 1 do
			local is_in = true

			for i = 1, 3 do
				local vertex = indices[triangle * 3 + i] - 1

				if not is_trunk[vertex] then
					is_in = false

					break
				end

				local px = positions[vertex * 3] - low.x
				local py = positions[vertex * 3 + 1] - low.y
				local pz = positions[vertex * 3 + 2] - low.z
				x[i] = px * side.x + py * side.y + pz * side.z
				y[i] = px * ahead.x + py * ahead.y + pz * ahead.z
				h[i] = (px * up.x + py * up.y + pz * up.z - start) / step
			end

			if is_in then
				local first = math.max(math.ceil(math.min(h[1], h[2], h[3])), 0)
				local last = math.min(math.floor(math.max(h[1], h[2], h[3])), SLICES)

				for slice = first, last do
					for i = 1, 3 do
						local j = i % 3 + 1

						if (h[i] < slice) ~= (h[j] < slice) then
							local t = (slice - h[i]) / (h[j] - h[i])
							table.insert(slices[slice], {x[i] + (x[j] - x[i]) * t, y[i] + (y[j] - y[i]) * t})
						end
					end
				end
			end
		end
	end)

	for _, tape in ipairs(TAPES) do
		local best, best_length, best_slice

		for slice = 0, SLICES do
			local share = LOWEST + (HIGHEST - LOWEST) * slice / SLICES

			if share >= tape.from and share <= tape.to then
				local hull, length = get_tape(slices[slice])

				if
					hull and
					(
						not best or
						tape.is_longest and
						length > best_length or
						not tape.is_longest and
						length < best_length
					)
				then
					best, best_length, best_slice = hull, length, slice
				end
			end
		end

		if best then
			local points = {}
			local middle = low + up * (start + best_slice * step)

			for i, point in ipairs(best) do
				points[i] = middle + side * point[1] + ahead * point[2]
			end

			out[#out + 1] = {text = tape.text, points = points, length = best_length, is_tape = true}
		end
	end

	if top > 0 then
		-- next to the arm
		local beside = get("upperarm_r")
		local far = beside.x + (beside.x > low.x and 0.35 or -0.35)
		out[#out + 1] = {
			text = "height",
			points = {Vec3(far, 0, low.z), Vec3(far, top, low.z)},
			length = top,
		}
	end

	return out
end

-- a list of {text, points in the world, centimeters, is_tape}. scale is how large a meter of a person is in the world
function stage_measure.Get(owner, scale)
	local rig = owner.animator and owner.animator:GetRig()

	if not rig then return {} end

	local now = system.GetElapsedTime()

	if
		not measured or
		measured_rig ~= rig or
		measured_version ~= rig.version and
		now - measured_at > INTERVAL
	then
		measured, measured_at, measured_rig, measured_version = measure(owner, rig), now, rig, rig.version
	end

	local world = owner.transform:GetWorldMatrix()
	local to_world = Vec3(world:TransformVectorUnpacked(0, 1, 0)) - Vec3(world:TransformVectorUnpacked(0, 0, 0))
	local size = to_world:GetLength() / scale * 100
	local out = {}

	for i, entry in ipairs(measured) do
		local points = {}

		for j, point in ipairs(entry.points) do
			points[j] = Vec3(world:TransformVectorUnpacked(point.x, point.y, point.z))
		end

		out[i] = {
			text = entry.text,
			points = points,
			centimeters = entry.length * size,
			is_tape = entry.is_tape,
		}
	end

	return out
end

return stage_measure
