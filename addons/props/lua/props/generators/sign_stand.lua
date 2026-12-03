local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local signs = import("lua/props/signs.lua")

local function pipe(mesh, a, b, radius, sides)
	mesh:Tube(
		{
			{a[1], a[2], a[3], radius, 0, 0, 1},
			{b[1], b[2], b[3], radius, 0, 0, 1},
		},
		{sides = sides, u_repeat = 1, v_length = 0.5, cap = true}
	)
end

props.AddGenerator(
	"sign_stand",
	{
		category = "furniture",
		defaults = {
			age = 0,
			width = 0.6,
			panel = 1.3,
			deep = 0.16,
			lift = 0.35,
			band = 0.35,
			face = false,
			mass = 9,
			material = "plastic_red",
			material2 = "canvas_yellow",
			frame_material = "aluminium_white",
			leg_material = "metal_steel",
		},
		build = function(config)
			local face, band, frame, legs = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local w, p, d, lift = config.width, config.panel, config.deep, config.lift
			local cy = lift + p / 2
			face:Box(0, cy, 0, w, p, d, 0.004, 1)
			local printed

			if config.face then
				printed = MeshBuilder.New()

				for _, side in ipairs{-1, 1} do
					printed:Slab(
						{{{0, 0}, {1, 0}, {1, 1}, {0, 1}}},
						0.001,
						function(u, v, t)
							return side * (u - 0.5) * w, lift + p - v * p, side * (d / 2 + 0.001 + t)
						end,
						1
					)
				end
			else
				band:Box(0, lift + p * 0.68, 0, w * 0.82, p * config.band, d + 0.004, 0.002, 1)
			end

			frame:Box(0, lift + p + 0.015, 0, w + 0.02, 0.03, d + 0.02, 0.005, 0.5)
			frame:Box(0, lift - 0.015, 0, w + 0.02, 0.03, d + 0.02, 0.005, 0.5)

			for _, side in ipairs{-1, 1} do
				frame:Box(side * (w / 2 + 0.005), cy, 0, 0.02, p, d + 0.02, 0.004, 0.5)
				local x = side * (w / 2 - 0.06)
				pipe(legs, {x, 0.03, 0}, {x, lift - 0.03, 0}, 0.015, 8)
				legs:Box(x, 0.015, 0, 0.04, 0.03, 0.5, 0.004, 0.5)
				collision:Box(x, 0.015, 0, 0.04, 0.03, 0.5)
			end

			legs:Box(0, lift * 0.45, 0, w - 0.12, 0.025, 0.025, 0.003, 0.5)
			collision:Box(0, (lift - 0.03 + lift + p + 0.03) / 2, 0, w + 0.02, p + 0.06, d + 0.02)
			collision:Box(0, lift * 0.45, 0, w - 0.12, lift * 0.9, 0.03)
			local parts = {}

			for _, entry in ipairs{
				{face, config.material},
				{band, config.material2},
				{frame, config.frame_material},
				{legs, config.leg_material},
			} do
				if not entry[1]:IsEmpty() then
					parts[#parts + 1] = {
						mesh = entry[1]:Build{name = "props_sign_stand", static = true},
						material = props.GetMaterial(entry[2], config.age),
					}
				end
			end

			if printed then
				local design = table.copy(config.face)
				design.size = {w, p}
				parts[#parts + 1] = {
					mesh = printed:Build{name = "props_sign_stand_face", static = true},
					material = signs.Material(design),
				}
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				Restitution = 0.1,
				SurfaceType = "metal",
			}
			return parts
		end,
	}
)
props.AddPreset("furniture", "sign_stand_red", "sign_stand", {seed = 1})
props.AddPreset(
	"furniture",
	"sign_stand_blue",
	"sign_stand",
	{
		seed = 2,
		material = "plastic_blue",
		material2 = "plastic_white",
		panel = 1.1,
		age = 0.5,
	}
)
