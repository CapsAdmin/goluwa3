local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"folding_table",
	{
		category = "furniture",
		defaults = {
			age = 0,
			length = 1.2,
			width = 0.62,
			height = 0.62,
			apron = 0.035,
			sheet = 0.0012,
			corner_cap = 0.07,
			tube = 0.016,
			bar = 0.0095,
			top_spread = 0.17,
			foot_spread = 0.34,
			knee = 0.13,
			foot_lift = 0.035,
			rib_spacing = 0.3,
			top_material = "metal_polished",
			frame_material = "metal_polished",
			foot_material = "rubber_black",
			tile = 0.5,
		},
		build = function(config)
			local top, frame, feet = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local hl, hw, h = config.length / 2, config.width / 2, config.height
			local sheet, apron = config.sheet, config.apron
			top:Box(0, h - sheet / 2, 0, config.length, sheet, config.width, 0.0006, config.tile)

			for _, s in ipairs{-1, 1} do
				top:Box(
					s * (hl - sheet / 2),
					h - apron / 2,
					0,
					sheet,
					apron,
					config.width,
					0,
					config.tile
				)
				top:Box(
					0,
					h - apron / 2,
					s * (hw - sheet / 2),
					config.length,
					apron,
					sheet,
					0,
					config.tile
				)
				top:Box(
					s * (hl - 0.008),
					h - apron + sheet / 2,
					0,
					0.016,
					sheet,
					config.width,
					0,
					config.tile
				)
				top:Box(
					0,
					h - apron + sheet / 2,
					s * (hw - 0.008),
					config.length,
					sheet,
					0.016,
					0,
					config.tile
				)
				top:Box(
					0,
					h - (apron + sheet) / 2,
					s * hw * 0.35,
					config.length - 0.02,
					apron - sheet + 0.001,
					0.025,
					0.001,
					config.tile
				)
			end

			local ribs = math.max(1, math.floor(config.length / config.rib_spacing))

			for i = 1, ribs - 1 do
				local x = -hl + i * config.length / ribs
				top:Box(
					x,
					h - (apron + sheet) / 2,
					0,
					0.025,
					apron - sheet + 0.001,
					config.width - 0.02,
					0.001,
					config.tile
				)
			end

			local cap = config.corner_cap

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					local first = top:Extrude({{0, 0}, {-sx * cap, 0}, {0, -sz * cap}}, 0.003, 0.001, config.tile)
					top:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {sx * (hl + 0.002), h, sz * (hw + 0.002)})
					top:Box(
						sx * (hl + 0.001),
						h - apron / 2,
						sz * (hw - 0.025),
						0.004,
						apron + 0.004,
						0.05,
						0.001,
						config.tile
					)
					top:Box(
						sx * (hl - 0.025),
						h - apron / 2,
						sz * (hw + 0.001),
						0.05,
						apron + 0.004,
						0.004,
						0.001,
						config.tile
					)
				end
			end

			local r = config.tube
			local attach = h - apron - r
			local za, zb = hw - 0.09, hw - 0.09 + 2 * r + 0.004
			local x_top, x_foot = config.top_spread, config.foot_spread

			local function pipe(mesh, path, radius, sides, cap_end)
				local ring = {}

				for i, p in ipairs(path) do
					ring[i] = {p[1], p[2], p[3], radius, 0, 0, 1}
				end

				mesh:Tube(ring, {sides = sides, u_repeat = 1, v_length = config.tile, cap = cap_end})
			end

			local function leg_x(top_x, foot_x, y)
				local k = (attach - y) / (attach - config.knee)
				return top_x + (foot_x - top_x) * k * (attach - config.knee) / attach
			end

			local function leg(top_x, foot_x, z)
				local knee_x = leg_x(top_x, foot_x, config.knee)
				local foot_x2 = knee_x + (foot_x - top_x) * 0.18
				return {
					{top_x, attach, z},
					{knee_x, config.knee, z},
					{foot_x2, config.knee * 0.5, z},
					{foot_x2, config.foot_lift, z},
				},
				foot_x2
			end

			local left, foot_a = leg(x_top, -x_foot, -za)
			local arch_path = {}

			for i = #left, 1, -1 do
				arch_path[#arch_path + 1] = left[i]
			end

			for i = 1, 11 do
				local theta = i / 12 * pi
				arch_path[#arch_path + 1] = {x_top + sin(theta) * za * 0.9, attach, -cos(theta) * za}
			end

			for _, p in ipairs((leg(x_top, -x_foot, za))) do
				arch_path[#arch_path + 1] = p
			end

			pipe(frame, MeshBuilder.RoundCorners(arch_path, 0.07, 6), r, 12, false)
			local collision = Collision.New()
			collision:Box(0, h - apron / 2, 0, config.length, apron, config.width)
			collision:Path(left, r)
			collision:Path((leg(x_top, -x_foot, za)), r)
			local arch_hull = {}

			for i = 0, 6 do
				local theta = i / 6 * pi
				local x, z = x_top + sin(theta) * za * 0.9, -cos(theta) * za
				arch_hull[#arch_hull + 1] = {x, attach - r, z}
				arch_hull[#arch_hull + 1] = {x, attach + r, z}
			end

			collision:Points(arch_hull)
			local foot_b

			for _, sz in ipairs{-1, 1} do
				local points
				points, foot_b = leg(-x_top, x_foot, sz * zb)
				pipe(frame, MeshBuilder.RoundCorners(points, 0.07, 6), r, 12, false)
				collision:Path(points, r)
				frame:Box(
					-x_top,
					(attach + h - sheet / 2) / 2,
					sz * zb,
					0.05,
					h - sheet / 2 - attach,
					0.045,
					0.002,
					config.tile
				)
			end

			for _, y in ipairs{config.knee + 0.02, config.knee + 0.1} do
				local x = leg_x(-x_top, x_foot, y)
				pipe(frame, {{x, y, -zb}, {x, y, zb}}, config.bar, 10, false)
				collision:Tube({x, y, -zb}, {x, y, zb}, config.bar)
			end

			local xa = leg_x(x_top, -x_foot, config.knee + 0.05)
			pipe(
				frame,
				{{xa, config.knee + 0.05, -za}, {xa, config.knee + 0.05, za}},
				config.bar,
				10,
				false
			)
			local cross_y = attach * (1 - x_top / (x_top + x_foot))

			for _, sz in ipairs{-1, 1} do
				pipe(
					frame,
					{{0, cross_y, sz * (za - r)}, {0, cross_y, sz * (zb + r + 0.004)}},
					0.006,
					8,
					true
				)
			end

			local fr, fh = r + 0.003, config.foot_lift + 0.012

			for _, foot in ipairs{{foot_a, -za}, {foot_a, za}, {foot_b, -zb}, {foot_b, zb}} do
				local first = feet:Lathe(
					{
						{0, 0},
						{fr - 0.003, 0},
						{fr, 0.003},
						{fr, fh - 0.004},
						{fr - 0.004, fh},
						{r - 0.001, fh},
					},
					12,
					config.tile
				)
				feet:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {foot[1], 0, foot[2]})
				collision:Tube({foot[1], 0, foot[2]}, {foot[1], fh, foot[2]}, fr)
			end

			return {
				{
					mesh = top:Build{name = "props_table_top", static = true},
					material = props.GetMaterial(config.top_material, config.age),
				},
				{
					mesh = frame:Build{name = "props_table_frame", static = true},
					material = props.GetMaterial(config.frame_material, config.age),
				},
				{
					mesh = feet:Build{name = "props_table_feet", static = true},
					material = props.GetMaterial(config.foot_material, config.age),
				},
				physics = collision:Build{
					Mass = 7.5 * config.length,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddPreset("furniture", "table_inox_120", "folding_table", {seed = 1})
props.AddPreset(
	"furniture",
	"table_inox_140",
	"folding_table",
	{seed = 2, length = 1.4, width = 0.7}
)
