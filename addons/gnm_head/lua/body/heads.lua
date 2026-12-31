-- the heads of other models that a body can have instead of its own. They end in an open edge under the jaw, which the skin of
-- the neck is sewn onto. The mesh comes with the model that the clothes are worn on, here is what the neck has to know, and what else
-- belongs to the head wherever it is worn
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local heads = {}
-- what is on a head is attached to
heads.Bone = "ValveBiped.Bip01_Head1"
-- how what is made to face -z with y up, as hair and glasses, sits on the head bone
local UPRIGHT = Quat(-0.455, -0.455, 0.5413, 0.5413)
-- body: whose bones it is made for, bones: how the edge is shared between them, skin: the color of the body it belongs to,
-- model: the character it is from, body_mesh: what the material of the rest of that has in its name, which is not worn, skin_material:
-- that of the body, outfit: the one that has the build that goes with it, hair, eyelashes, eyebrows, beard: what is put on it (lua/hair), wrinkles: Wrinkles of its face_skin,
-- glasses: what is worn as an entity of its own, which can be moved in the character editor (heads.GetGlasses), model_glasses: what the
-- materials of those of the model have in their names, which are not worn, face: the material of the head, whose tone the body gets too (lua/skin_tones.lua), edge: the
-- vertices around it as the model is bound, from the front over the right side, as {x, y, z, the normal, the color of the face there}
heads.List = {
	breen = {
		body = "male",
		bones = {Neck1 = 0.5, Head1 = 0.5},
		skin = {0.47, 0.25, 0.17},
		face = "materials/models/breen/breen_face.vmt",
		model = "models/player/breen.mdl",
		body_mesh = "players_sheet",
		skin_material = "skin_breen",
		outfit = "tweed_suit",
		hair = {model = "models/hair/breen/swept_back.lua", rotation = UPRIGHT},
		eyelashes = "short",
		eyebrows = "breen",
		beard = "breen",
		edge = {
			{0.0400, 1.5670, 0.0024, 1.00, 0.03, -0.02, 0.68, 0.37, 0.25},
			{0.0327, 1.5686, 0.0198, 0.90, -0.31, 0.30, 0.60, 0.30, 0.21},
			{0.0323, 1.5728, 0.0311, 0.90, 0.02, 0.44, 0.41, 0.21, 0.16},
			{0.0222, 1.5812, 0.0422, 0.58, -0.27, 0.77, 0.47, 0.19, 0.15},
			{0.0116, 1.5886, 0.0521, 0.59, 0.10, 0.80, 0.42, 0.16, 0.12},
			{-0.0068, 1.5994, 0.0563, 0.25, -0.21, 0.95, 0.52, 0.21, 0.16},
			{-0.0096, 1.6027, 0.0596, 0.29, 0.11, 0.95, 0.63, 0.28, 0.22},
			{-0.0201, 1.6081, 0.0625, 0.06, 0.01, 1.00, 0.65, 0.29, 0.22},
			{-0.0293, 1.6142, 0.0627, 0.06, 0.27, 0.96, 0.60, 0.26, 0.20},
			{-0.0371, 1.6177, 0.0612, -0.18, 0.14, 0.97, 0.49, 0.21, 0.14},
			{-0.0456, 1.6228, 0.0573, -0.32, 0.36, 0.88, 0.44, 0.17, 0.12},
			{-0.0614, 1.6297, 0.0470, -0.51, 0.42, 0.75, 0.44, 0.16, 0.11},
			{-0.0747, 1.6348, 0.0315, -0.72, 0.45, 0.53, 0.42, 0.16, 0.11},
			{-0.0793, 1.6356, 0.0170, -0.91, 0.38, 0.18, 0.38, 0.14, 0.11},
			{-0.0802, 1.6355, 0.0023, -0.83, 0.56, -0.01, 0.41, 0.16, 0.12},
			{-0.0793, 1.6356, -0.0122, -0.90, 0.39, -0.21, 0.41, 0.16, 0.12},
			{-0.0745, 1.6335, -0.0263, -0.65, 0.61, -0.45, 0.40, 0.15, 0.11},
			{-0.0629, 1.6282, -0.0410, -0.45, 0.58, -0.68, 0.41, 0.15, 0.10},
			{-0.0492, 1.6221, -0.0521, -0.21, 0.44, -0.87, 0.49, 0.18, 0.14},
			{-0.0381, 1.6168, -0.0548, -0.06, 0.14, -0.99, 0.48, 0.20, 0.14},
			{-0.0298, 1.6117, -0.0539, 0.10, 0.24, -0.97, 0.57, 0.27, 0.19},
			{-0.0199, 1.6069, -0.0531, 0.02, 0.01, -1.00, 0.55, 0.23, 0.18},
			{-0.0102, 1.6024, -0.0519, 0.22, 0.12, -0.97, 0.64, 0.30, 0.23},
			{0.0008, 1.5965, -0.0495, 0.23, -0.17, -0.96, 0.55, 0.24, 0.17},
			{0.0116, 1.5886, -0.0450, 0.54, 0.06, -0.84, 0.41, 0.15, 0.11},
			{0.0222, 1.5812, -0.0356, 0.46, -0.40, -0.79, 0.36, 0.15, 0.12},
			{0.0323, 1.5728, -0.0251, 0.89, 0.02, -0.46, 0.40, 0.19, 0.14},
			{0.0327, 1.5686, -0.0117, 0.90, -0.32, -0.31, 0.57, 0.28, 0.19},
		},
	},
	kleiner = {
		body = "male",
		bones = {Neck1 = 0.55, Spine4 = 0.45},
		skin = {0.52, 0.23, 0.165},
		face = "materials/models/kleiner/walter_face.vmt",
		model = "models/player/kleiner.mdl",
		body_mesh = "players_sheet",
		skin_material = "skin_kleiner",
		outfit = "scientist",
		model_glasses = "glass",
		hair = {model = "models/hair/kleiner/layered_cut.lua", rotation = UPRIGHT},
		-- between the eyes, which are 2 mm to the left in the model, and as close as the brow and the nose let them
		glasses = {
			model = "models/glasses.lua",
			position = Vec3(0.0852, -0.0019, -0.0687),
			rotation = UPRIGHT,
		},
		edge = {
			{0.0426, 1.5247, 0.0081, 0.92, -0.18, 0.35, 0.55, 0.25, 0.19},
			{0.0364, 1.5259, 0.0157, 0.84, -0.17, 0.52, 0.55, 0.23, 0.18},
			{0.0294, 1.5315, 0.0310, 0.80, -0.10, 0.60, 0.55, 0.24, 0.16},
			{0.0200, 1.5359, 0.0420, 0.60, 0.09, 0.80, 0.56, 0.25, 0.16},
			{0.0149, 1.5375, 0.0440, 0.50, 0.11, 0.86, 0.55, 0.26, 0.17},
			{-0.0036, 1.5480, 0.0514, 0.36, 0.05, 0.93, 0.54, 0.24, 0.15},
			{-0.0214, 1.5532, 0.0541, 0.00, 0.02, 1.00, 0.59, 0.30, 0.20},
			{-0.0388, 1.5570, 0.0478, -0.44, -0.03, 0.90, 0.50, 0.22, 0.15},
			{-0.0484, 1.5577, 0.0380, -0.78, -0.04, 0.63, 0.47, 0.20, 0.15},
			{-0.0583, 1.5584, 0.0188, -0.94, -0.04, 0.34, 0.51, 0.22, 0.16},
			{-0.0606, 1.5727, -0.0025, -1.00, -0.05, -0.00, 0.55, 0.22, 0.16},
			{-0.0580, 1.5594, -0.0243, -0.94, -0.05, -0.35, 0.56, 0.25, 0.18},
			{-0.0484, 1.5588, -0.0429, -0.78, -0.03, -0.63, 0.49, 0.20, 0.15},
			{-0.0384, 1.5580, -0.0534, -0.33, -0.00, -0.95, 0.45, 0.19, 0.14},
			{-0.0214, 1.5544, -0.0583, 0.05, 0.05, -1.00, 0.52, 0.22, 0.16},
			{-0.0036, 1.5480, -0.0555, 0.33, 0.06, -0.94, 0.51, 0.21, 0.16},
			{0.0145, 1.5387, -0.0492, 0.51, 0.10, -0.85, 0.51, 0.21, 0.16},
			{0.0207, 1.5362, -0.0456, 0.62, 0.06, -0.78, 0.49, 0.21, 0.15},
			{0.0301, 1.5320, -0.0356, 0.77, -0.08, -0.63, 0.52, 0.22, 0.15},
			{0.0368, 1.5281, -0.0238, 0.88, -0.21, -0.43, 0.51, 0.21, 0.16},
			{0.0396, 1.5265, -0.0142, 0.90, -0.25, -0.34, 0.56, 0.25, 0.18},
			{0.0425, 1.5233, -0.0043, 0.95, -0.28, -0.17, 0.49, 0.22, 0.16},
		},
	},
	mossman = {
		body = "female",
		bones = {Neck1 = 0.7, Head1 = 0.3},
		skin = {0.5, 0.27, 0.185},
		face = "materials/models/mossman/mossman_face.vmt",
		model = "models/player/mossman.mdl",
		body_mesh = "players_sheet",
		skin_material = "skin_mossman",
		outfit = "sweater_jeans",
		wrinkles = 0.75,
		hair = {model = "models/hair/mossman/hair_bun.lua", rotation = UPRIGHT},
		eyelashes = "natural",
		eyebrows = "mossman",
		edge = {
			{0.0472, 1.5310, 0.0026, 1.00, 0.06, 0.00, 0.59, 0.28, 0.19},
			{0.0414, 1.5319, 0.0119, 0.78, -0.18, 0.60, 0.61, 0.31, 0.21},
			{0.0319, 1.5334, 0.0269, 0.73, 0.22, 0.65, 0.61, 0.29, 0.20},
			{0.0141, 1.5421, 0.0399, 0.58, 0.34, 0.74, 0.59, 0.28, 0.18},
			{-0.0041, 1.5515, 0.0462, 0.45, 0.48, 0.75, 0.57, 0.25, 0.16},
			{-0.0233, 1.5587, 0.0522, 0.06, 0.47, 0.88, 0.58, 0.27, 0.19},
			{-0.0502, 1.5636, 0.0378, -0.59, 0.39, 0.71, 0.49, 0.23, 0.15},
			{-0.0616, 1.5611, 0.0031, -0.98, 0.18, 0.06, 0.38, 0.16, 0.10},
			{-0.0487, 1.5636, -0.0348, -0.52, 0.54, -0.66, 0.46, 0.21, 0.13},
			{-0.0194, 1.5557, -0.0472, -0.11, 0.41, -0.91, 0.57, 0.29, 0.21},
			{0.0083, 1.5467, -0.0422, 0.54, 0.40, -0.74, 0.55, 0.27, 0.18},
			{0.0319, 1.5334, -0.0217, 0.76, 0.29, -0.58, 0.60, 0.28, 0.19},
			{0.0400, 1.5321, -0.0089, 0.78, -0.17, -0.60, 0.58, 0.28, 0.19},
		},
	},
}
local META = {}
META.__index = META
local TURN = math.pi * 2
-- the name of that of the body itself
heads.Own = "own"
local made = {}

-- nil for that of the body itself
function heads.Get(name)
	if not name or name == heads.Own then return end

	if made[name] then return made[name] end

	local info = heads.List[name] or error("unknown head " .. tostring(name), 0)
	local count, x, z = #info.edge, 0, 0

	for _, point in ipairs(info.edge) do
		x, z = x + point[1] / count, z + point[3] / count
	end

	-- the lowest it goes
	local low = math.huge

	for _, point in ipairs(info.edge) do
		low = math.min(low, point[2])
	end

	local self = setmetatable(
		{Body = info.body, Bones = info.bones, Low = low, x = x, z = z, points = {}},
		META
	)
	local before = -TURN

	for i, point in ipairs(info.edge) do
		local angle = self:GetAngle(point[1], point[3])

		-- the first is in front, on either side of 0
		if i == 1 and angle > math.pi then angle = angle - TURN end

		assert(angle > before, "the edge of a head has to go around once")
		before = angle
		self.points[i] = {
			angle = angle,
			position = {point[1], point[2], point[3]},
			normal = {point[4], point[5], point[6]},
			-- on top of that of the skin
			tint = {
				point[7] / info.skin[1],
				point[8] / info.skin[2],
				point[9] / info.skin[3],
			},
		}
	end

	made[name] = self
	return self
end

-- the glasses of a head as an entity of a prefab, nil for one without
function heads.GetGlasses(name, parent)
	local glasses = heads.List[name] and heads.List[name].glasses

	if not glasses then return end

	return {
		guid = "glasses",
		parent = parent,
		properties = {Name = "glasses"},
		components = {
			transform = {
				Attachment = heads.Bone,
				Position = glasses.position,
				Rotation = glasses.rotation,
			},
			model = {ModelPath = glasses.model},
		},
	}
end

-- the head bone out of body_skeleton.GetModelBones: where it is and its rotation
function heads.GetBone(bones)
	for _, bone in ipairs(bones) do
		if bone[1] == heads.Bone then
			return {
				position = {bone[3], bone[4], bone[5]},
				rotation = Quat(bone[6], bone[7], bone[8], bone[9]),
			}
		end
	end

	error("no head bone")
end

-- how what is made to face -z with y up sits on the head bone of one of our bodies, whose model faces x
function heads.GetUpright(bones)
	local half = math.sqrt(0.5)
	return heads.GetBone(bones).rotation:GetConjugated() * Quat(0, -half, 0, half)
end

-- what an outfit can have, the first is that of the body itself
function heads.GetNames()
	local names = {}

	for name in pairs(heads.List) do
		names[#names + 1] = name
	end

	table.sort(names)
	table.insert(names, 1, heads.Own)
	return names
end

-- around the middle of the neck, 0 in front, up to a whole turn over the right side
function META:GetAngle(x, z)
	return math.atan2(z - self.z, x - self.x) % TURN
end

local function mix(a, b, t)
	return {
		a[1] + (
			b[1] - a[1]
		) * t,
		a[2] + (
			b[2] - a[2]
		) * t,
		a[3] + (
			b[3] - a[3]
		) * t,
	}
end

-- the place on the edge that is seen from the middle of the neck in the direction of x and z, with position, normal and tint. It is on
-- the straight line between two of its vertices
function META:GetPlace(x, z)
	local points, angle = self.points, self:GetAngle(x, z)

	if angle < points[1].angle then angle = angle + TURN end

	if angle - TURN >= points[1].angle then angle = angle - TURN end

	local a, b = points[#points], points[1]

	for i = 2, #points do
		if angle < points[i].angle then
			a, b = points[i - 1], points[i]

			break
		end
	end

	local dx, dz = math.cos(angle), math.sin(angle)
	-- how far they are off that direction, on either side
	local from = (a.position[3] - self.z) * dx - (a.position[1] - self.x) * dz
	local to = (b.position[3] - self.z) * dx - (b.position[1] - self.x) * dz
	local t = math.max(math.min(from / (from - to), 1), 0)
	return {
		position = mix(a.position, b.position, t),
		normal = mix(a.normal, b.normal, t),
		tint = mix(a.tint, b.tint, t),
	}
end

-- the vertices of the edge between two directions that are less than half a turn apart, on the way from the first to the second
function META:GetBetween(from_x, from_z, to_x, to_z)
	local from = self:GetAngle(from_x, from_z)
	local way = (self:GetAngle(to_x, to_z) - from + math.pi) % TURN - math.pi
	local found = {}

	for _, point in ipairs(self.points) do
		local along = (point.angle - from + math.pi) % TURN - math.pi

		if along * way > 0 and math.abs(along) < math.abs(way) then
			found[#found + 1] = {along = math.abs(along), point = point}
		end
	end

	table.sort(found, function(a, b)
		return a.along < b.along
	end)

	for i, entry in ipairs(found) do
		found[i] = entry.point
	end

	return found
end

return heads
