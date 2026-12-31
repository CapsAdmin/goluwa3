local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
-- the capsules that cloth hanging from a character lies on (goluwa/render3d/cloth/followers.lua), as wide as what is worn
local colliders = {}
local max, sqrt = math.max, math.sqrt
local PREFIX = "ValveBiped.Bip01_"
-- the trunk is wide and flat: capsules that lie across it, one for so many meters of its height
local SLICE = 0.055
-- how thick that is goes by what is this near to its middle
local MIDDLE = 0.045
-- which part of a limb says how thick its ends are
local END = 0.3
local TRUNK = {
	Pelvis = true,
	Spine = true,
	Spine1 = true,
	Spine2 = true,
	Spine4 = true,
	L_Clavicle = true,
	R_Clavicle = true,
}
-- from the joint of one bone to that of another
local LIMBS = {
	{"UpperArm", "Forearm"},
	{"Forearm", "Hand"},
	{"Thigh", "Calf"},
	{"Calf", "Foot"},
}
local HEAD = {forward = 0.015, low = 0.03, high = 0.09, radius = 0.09}
local SHOULDER_RADIUS = 0.05

-- sums of the vertices at one end of a limb: how far they are off its axis, how much that is, and how many there are. Also
-- from where to where they go from behind to the front, and how far to the side
local function new_end()
	return {0, 0, 0, 0, 0, low = math.huge, high = -math.huge, wide = 0}
end

-- the bones of a sum of weights, only those that count
local function get_bones(names, sums)
	local list, total = {}, 0

	for bone, weight in pairs(sums) do
		list[#list + 1] = {names[bone + 1], weight}
	end

	table.sort(list, function(a, b)
		return a[2] == b[2] and a[1] < b[1] or a[2] > b[2]
	end)

	list = {list[1], list[2], list[3], list[4]}

	for _, entry in ipairs(list) do
		total = total + entry[2]
	end

	for _, entry in ipairs(list) do
		entry[2] = entry[2] / total
	end

	return list
end

-- meshes are {mesh, above} of those the cloth can touch, where they are bound, and from which height on it does, body is the name of the one that wears them, extra are the bones
-- it has on top. The two points and radii of each capsule are in the size of the model
function colliders.Get(meshes, body, extra)
	local names, at = {}, {}

	for i, bone in ipairs(body_skeleton.GetModelBones(body, extra)) do
		names[i] = bone[1]
		at[bone[1]:gsub(PREFIX, "")] = {bone[3], bone[4], bone[5]}
	end

	local slice = SLICE * shape.Scale
	local bottom = at.R_Thigh[2] - slice
	local count = math.floor((at.R_UpperArm[2] - bottom) / slice)
	local slices, limbs, by_bone, out = {}, {}, {}, {}

	for i = 0, count do
		slices[i] = {
			low = math.huge,
			high = -math.huge,
			wide = 0,
			y = bottom + slice * i,
			left = {},
			right = {},
		}
	end

	for _, info in ipairs(LIMBS) do
		for _, side in ipairs{"L_", "R_"} do
			local a, b = at[side .. info[1]], at[side .. info[2]]
			local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
			local limb = {
				bone = PREFIX .. side .. info[1],
				a = a,
				dx = dx,
				dy = dy,
				dz = dz,
				ends = {new_end(), new_end()},
			}
			limbs[#limbs + 1] = limb
			by_bone[limb.bone] = limb
		end
	end

	for _, entry in ipairs(meshes) do
		local mesh, above = entry.mesh, entry.above
		local vertices, skin = mesh.packed.vertices, mesh.Skin

		for i = 0, mesh.packed.vertex_count - 1 do
			local p = vertices[i].position
			local x, y, z = p[0], p[1], p[2]
			-- the first of them counts the most
			local name = names[skin.BoneIndices[i * 4] + 1]
			local limb = by_bone[name]

			if y < above then limb, name = nil, "" end

			if limb then
				local a = limb.a
				local lx, ly, lz = x - a[1], y - a[2], z - a[3]
				local t = (
						lx * limb.dx + ly * limb.dy + lz * limb.dz
					) / (
						limb.dx ^ 2 + limb.dy ^ 2 + limb.dz ^ 2
					)
				local side = t >= 0 and t < END and limb.ends[1] or t > 1 - END and t <= 1 and limb.ends[2]

				if side then
					local ox, oy, oz = lx - limb.dx * t, ly - limb.dy * t, lz - limb.dz * t
					side[1], side[2], side[3] = side[1] + ox, side[2] + oy, side[3] + oz
					side[4], side[5] = side[4] + sqrt(ox * ox + oy * oy + oz * oz), side[5] + 1
					side.low, side.high, side.wide = math.min(side.low, ox), max(side.high, ox), max(side.wide, math.abs(z))
				end
			elseif TRUNK[name:gsub(PREFIX, "")] or name:find("^Skirt_") then
				local own = slices[math.floor((y - bottom) / slice + 0.5)]

				if own then
					-- a coat that is open is further out at its sides
					if math.abs(z) < MIDDLE then
						own.low, own.high = math.min(own.low, x), max(own.high, x)
					end

					own.wide = max(own.wide, math.abs(z))
					local sums = z < 0 and own.left or own.right

					for slot = i * 4, i * 4 + 3 do
						local weight = skin.BoneWeights[slot]

						if weight > 0 then
							local bone = skin.BoneIndices[slot]
							sums[bone] = (sums[bone] or 0) + weight
						end
					end
				end
			end
		end
	end

	for i = 0, count do
		local own = slices[i]

		if own.high > own.low and next(own.left) and next(own.right) then
			local radius, x = (own.high - own.low) / 2, (own.high + own.low) / 2
			local side = max(own.wide - radius, 0)
			out[#out + 1] = {
				{x, own.y, -side, bones = get_bones(names, own.left)},
				{x, own.y, side, bones = get_bones(names, own.right)},
				radius,
				radius,
			}
		end
	end

	for _, limb in ipairs(limbs) do
		local points, radii = {}, {}

		for i, info in ipairs(limb.ends) do
			local n = info[5]

			if n > 0 then
				local t, a = i - 1, limb.a
				local x, y, z = info[1] / n, a[2] + limb.dy * t + info[2] / n, a[3] + limb.dz * t + info[3] / n
				local radius = info[4] / n

				-- a skirt lies on these all around, so they are as deep as the leg and reach as far to the side
				if limb.bone:find("Thigh", 1, true) then
					radius, x = (info.high - info.low) / 2, (info.high + info.low) / 2
					z = max(info.wide - radius, 0) * (z < 0 and -1 or 1)
				end

				points[i] = {a[1] + limb.dx * t + x, y, z, bones = {{limb.bone, 1}}}
				radii[i] = radius
			end
		end

		-- what is not there has nothing to lie on
		if points[1] and points[2] then
			out[#out + 1] = {
				points[1],
				points[2],
				radii[1],
				radii[2],
			}
		end
	end

	local scale = shape.Scale

	for _, side in ipairs{"L_", "R_"} do
		out[#out + 1] = {
			{at.Neck1[1], at.Neck1[2], at.Neck1[3], bones = {{PREFIX .. "Neck1", 1}}},
			{
				at[side .. "UpperArm"][1],
				at[side .. "UpperArm"][2],
				at[side .. "UpperArm"][3],
				bones = {{PREFIX .. side .. "Clavicle", 1}},
			},
			SHOULDER_RADIUS * scale,
			SHOULDER_RADIUS * scale,
		}
	end

	local head, bones = at.Head1, {{PREFIX .. "Head1", 1}}
	out[#out + 1] = {
		{head[1] + HEAD.forward * scale, head[2] + HEAD.low * scale, 0, bones = bones},
		{head[1] + HEAD.forward * scale, head[2] + HEAD.high * scale, 0, bones = bones},
		HEAD.radius * scale,
		HEAD.radius * scale,
	}
	return out
end

return colliders
