local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local foliage = import("lua/foliage/foliage.lua")
local anchors = import("lua/foliage/anchors.lua")
local props = import("lua/props/props.lua")
import("lua/saved_views.lua").SetScene()

if _G.tree_attachments then _G.tree_attachments:Remove() end

local root = Entity.New{Name = "tree_attachments", Parent = Entity.World}
root:AddComponent("transform")
_G.tree_attachments = root
local UP = Vec3(0, 1, 0)
shapes.Box{
	Name = "tree_attachments_ground",
	Parent = root,
	Position = Vec3(0, -0.5, 0),
	Size = Vec3(60, 1, 60),
	Material = Material.FromConfig{Color = Color(0.32, 0.3, 0.27, 1), Roughness = 0.9, Metallic = 0},
	RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
}

local function place(path, position, yaw, scale)
	local ent = Entity.New{Name = path, Parent = root}
	local transform = ent:AddComponent("transform")
	transform:SetPosition(position)
	transform:SetRotation(QuatFromAxis(math.rad(yaw or 0), UP))

	if scale then transform:SetScale(Vec3(scale, scale, scale)) end

	ent:AddComponent("visual"):SetModelPath(path)
	return ent
end

local trees = {}

local function tree(name, generator, config, position, yaw, scale, lights)
	local path = foliage.RegisterModel("models/foliage/trees/tree_attachments_" .. name .. ".lua", generator, config)
	place(path, position, yaw, scale)

	if lights then
		local merged = table.merge({tree = {generator, config}}, lights)
		place(
			foliage.RegisterModel(
				"models/foliage/lights/tree_attachments_" .. name .. ".lua",
				"tree_lights",
				merged
			),
			position,
			yaw,
			scale
		)
	end

	local info = {
		anchors = foliage.Build(generator, config).anchors,
		position = position,
		yaw = math.rad(yaw or 0),
		scale = scale or 1,
	}
	trees[name] = info
	return info
end

-- a point on the trunk `s` meters up the axis, on the side facing the world point `toward`
local function trunk_point(info, s, toward, standoff)
	local c, sn = math.cos(info.yaw), math.sin(info.yaw)
	local dx, dz = toward.x - info.position.x, toward.z - info.position.z
	local lx, lz = dx * c - dz * sn, dx * sn + dz * c
	local point, center, radius = anchors.TrunkPoint(info.anchors.trunk, s / info.scale, lx, lz, standoff)

	local function world(v)
		return Vec3(
			info.position.x + (v.x * c + v.z * sn) * info.scale,
			info.position.y + v.y * info.scale,
			info.position.z + (-v.x * sn + v.z * c) * info.scale
		)
	end

	return world(point), world(center), radius * info.scale
end

local oak = tree(
	"oak",
	"oak",
	{seed = 5},
	Vec3(0, 0, 0),
	0,
	nil,
	{seed = 5, material = "fairy_bulb_warm"}
)
local banyan = tree(
	"banyan",
	"banyan",
	{seed = 3},
	Vec3(15, 0, 3),
	40,
	nil,
	{
		seed = 3,
		material = "fairy_bulb_cool",
		top = 3.4,
		wire_length = 110,
		pitch = 0.26,
	}
)
local whitewash = tree(
	"whitewash",
	"oak",
	{seed = 7, whitewash = foliage.presets.trees.oak_whitewash.config.whitewash},
	Vec3(-7, 0, 6),
	0,
	0.66
)
local poles = {{-8, 0, -6}, {6, 0, -7}, {20, 0, -6}}
local drops = {}

for _, entry in ipairs{{oak, 1, 3.2}, {oak, 2, 2.6}, {banyan, 3, 3.6}, {whitewash, 1, 2.4}} do
	local info, pole, height = entry[1], entry[2], entry[3]
	local _, center, radius = trunk_point(info, height, Vec3(poles[pole][1], 0, poles[pole][3]))
	drops[#drops + 1] = {pole, center.x, center.y, center.z, {center.x, center.z, radius}}
end

place(
	props.RegisterModel(
		"models/props/street/tree_attachments_power.lua",
		"power_line",
		{
			seed = 11,
			points = poles,
			drops = drops,
			drop_cables = {2, 3},
			cables = 14,
			meters = {2, 5},
			bundle = {10, 20},
			flyers = {1, 3},
			lamp = 0.5,
			face = -1,
			age = 0.6,
		}
	),
	Vec3(0, 0, 0)
)

do
	local a = trunk_point(oak, 3.4, whitewash.position, 0.01)
	local b = trunk_point(whitewash, 2.9, oak.position, 0.01)
	place(
		props.RegisterModel(
			"models/props/street/tree_attachments_flags.lua",
			"flag_string",
			{seed = 2, points = {{a.x, a.y, a.z}, {b.x, b.y, b.z}}, sag = 0.1}
		),
		Vec3(0, 0, 0)
	)
end

do
	local camera_side = Vec3(4, 0, 12)
	local point, center = trunk_point(banyan, 1.6, camera_side, 0.02)
	local out = (point - center)
	out.y = 0
	out = out:GetNormalized()
	place(
		props.RegisterModel(
			"models/props/signs/tree_attachments_sign.lua",
			"sign",
			{
				shape = "rect",
				size = {0.42, 0.3},
				radius = 0.02,
				color = {0.95, 0.85, 0.2},
				age = 0.5,
				layers = {
					{text = "BÁN NƯỚC", y = 0.06, size = 0.06, color = {0.75, 0.08, 0.05}},
					{text = "0912 345 678", y = -0.06, size = 0.045, color = {0.1, 0.1, 0.1}},
				},
			}
		),
		point,
		math.deg(math.atan2(out.x, out.z))
	)
end

weather.SetSunDirection(Vec3(-0.4, 0.7, -0.6):GetNormalized())
weather.SetWind(Vec3(2, 0, 0.6))
local cam = render3d.GetCamera()
cam:SetPosition(Vec3(4, 2.2, 14))
cam:SetAngles(Deg3(-4, 180, 0))
return root
