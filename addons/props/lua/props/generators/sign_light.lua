local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos = math.sin, math.cos
props.AddGenerator(
	"sign_light",
	{
		category = "building",
		hangs = true,
		defaults = {
			age = 0,
			reach = 0.45,
			drop = 25,
			material = "metal_iron_black",
			lens_material = "lamp_lens",
		},
		build = function(config)
			local body, lens = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			body:Box(0, 0, -0.01, 0.08, 0.12, 0.02, 0.003, 0.3)
			local tip = {0, 0.06, -config.reach}
			body:Tube(
				{{0, 0, -0.02, 0.012, 0, 0, 1}, {tip[1], tip[2], tip[3], 0.012, 0, 0, 1}},
				{sides = 6, v_length = 0.5}
			)
			local a = math.rad(config.drop)
			local ay, az = {0, cos(a), sin(a)}, {0, -sin(a), cos(a)}
			local first = body.vertex_count
			body:Box(0, 0, -0.05, 0.16, 0.06, 0.1, 0.01, 0.3)
			body:Transform(first, {1, 0, 0}, ay, az, tip)
			first = lens.vertex_count
			lens:Box(0, -0.032, -0.05, 0.13, 0.006, 0.08, 0.002, 0.3)
			lens:Transform(first, {1, 0, 0}, ay, az, tip)
			collision:Tube({0, 0, -0.02}, tip, 0.03)
			return {
				{
					mesh = body:Build{name = "props_sign_light", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = lens:Build{name = "props_sign_light_lens", static = true},
					material = props.GetMaterial(config.lens_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddPreset("building", "sign_light", "sign_light", {seed = 1})
