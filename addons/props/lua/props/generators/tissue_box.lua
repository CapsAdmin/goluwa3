local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local household = import("lua/props/household.lua")
local sin, cos, pi = math.sin, math.cos, math.pi

props.AddGenerator(
	"tissue_box",
	{
		category = "household",
		defaults = {
			age = 0,
			size = 0.125,
			height = 0.095,
			lid = 0.028,
			wall = 0.004,
			opening = {0.075, 0.03},
			mass = 0.15,
			material = "rattan_yellow",
			lid_material = "rattan_yellow_twill",
			trim_material = "wood_varnished",
			bead_material = "plastic_red",
			tile = 0.1,
		},
		build = function(config)
			local body, lid, trim = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local s, h, t = config.size, config.height, config.wall
			local inner = s - 0.006
			local body_h = h - config.lid + 0.012

			for _, side in ipairs{-1, 1} do
				body:Box(side * (inner / 2 - t / 2), body_h / 2, 0, t, body_h, inner, 0.001, config.tile)
				body:Box(
					0,
					body_h / 2,
					side * (inner / 2 - t / 2),
					inner - 2 * t,
					body_h,
					t,
					0.001,
					config.tile
				)
			end

			body:Box(0, t / 2, 0, inner - 2 * t, t, inner - 2 * t, 0, config.tile)
			local half = s / 2
			local o = config.opening
			local slot = household.RoundedSlot(-o[1] / 2, -o[2] / 2, o[1] / 2, o[2] / 2, 4)

			lid:Slab(
				{MeshBuilder.Subdivide(furniture.RoundedRect(half, half, 0.006, 3), 0.02), slot},
				t,
				function(u, v, w)
					return u, h - w, v
				end,
				config.tile
			)

			local skirt = config.lid

			for _, side in ipairs{-1, 1} do
				lid:Box(side * (half - t / 2), h - skirt / 2, 0, t, skirt, s, 0.001, config.tile)
				lid:Box(0, h - skirt / 2, side * (half - t / 2), s - 2 * t, skirt, t, 0.001, config.tile)
			end

			local function frame(y, size, radius)
				local path = {}

				for _, p in ipairs(furniture.RoundedRect(size, size, 0.008, 3)) do
					path[#path + 1] = {p[1], y, p[2], radius, 0, 0, 1}
				end

				path[#path + 1] = path[1]
				trim:Tube(path, {sides = 6, u_repeat = 1, v_length = 0.1})
			end

			frame(h - 0.001, half + 0.001, 0.0025)
			frame(h - skirt, half + 0.001, 0.0025)
			frame(0.0025, inner / 2 + 0.001, 0.0025)
			local slot_ring = {}

			for _, p in ipairs(slot) do
				slot_ring[#slot_ring + 1] = {p[1], h + 0.001, p[2], 0.003, 0, 0, 1}
			end

			slot_ring[#slot_ring + 1] = slot_ring[1]
			trim:Tube(slot_ring, {sides = 6, u_repeat = 1, v_length = 0.1})
			local loop = {}

			for i = 0, 12 do
				local phi = i / 12 * pi
				loop[#loop + 1] = {
					cos(phi) * 0.006,
					h - skirt + 0.008 - sin(phi) * 0.02,
					half + 0.003,
					0.0012,
					0,
					0,
					1,
				}
			end

			trim:Tube(loop, {sides = 5, u_repeat = 1, v_length = 0.1})
			local bead = MeshBuilder.New()
			local first = bead:Lathe({{0, -0.006}, {0.004, -0.0045}, {0.006, 0}, {0.004, 0.0045}, {0, 0.006}}, 12, 0.1)
			bead:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, h - skirt - 0.014, half + 0.008})
			collision:Box(0, body_h / 2, 0, inner, body_h, inner)
			collision:Box(0, h - skirt / 2, 0, s, skirt, s)
			return {
				{
					mesh = body:Build{name = "props_tissue_box", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = lid:Build{name = "props_tissue_box_lid", static = true},
					material = props.GetMaterial(config.lid_material, config.age),
				},
				{
					mesh = trim:Build{name = "props_tissue_box_trim", static = true},
					material = props.GetMaterial(config.trim_material, config.age),
				},
				{
					mesh = bead:Build{name = "props_tissue_box_bead", static = true},
					material = props.GetMaterial(config.bead_material, config.age),
				},
				physics = collision:Build(household.BodySettings(config.mass, "wood_box")),
			}
		end,
	}
)
props.AddPreset("household", "tissue_box_rattan", "tissue_box", {seed = 1})
