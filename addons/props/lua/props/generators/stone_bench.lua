local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos = math.sin, math.cos

props.AddGenerator(
	"stone_bench",
	{
		category = "furniture",
		defaults = {
			age = 0,
			length = 1.3,
			depth = 0.38,
			seat_height = 0.42,
			seat_thickness = 0.045,
			lip = 0.062,
			lip_depth = 0.035,
			nose = 0.035,
			back_height = 0.27,
			back_thickness = 0.045,
			back_gap = 0.08,
			back_tilt = 12,
			ends = 0.24,
			stripe = 0.018,
			white_stripe = 0.022,
			legs = "curved",
			leg_inset = 0.2,
			leg_width = 0.06,
			leg_thickness = 0.065,
			flare = 0.045,
			flare_height = 0.14,
			main_material = "terrazzo_red",
			end_material = "terrazzo_yellow",
			stripe_material = "terrazzo_white",
			leg_material = "terrazzo_grey",
			mass = 120,
			tile = 0.6,
		},
		build = function(config)
			local builders, order = {}, {}

			local function builder(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local function arc(out, cx, cy, rx, ry, from, to, steps)
				for i = 0, steps do
					local angle = math.rad(from + (to - from) * i / steps)
					out[#out + 1] = {cx + cos(angle) * rx, cy + sin(angle) * ry}
				end
			end

			local half_depth = config.depth / 2
			local top = config.seat_height
			local t = config.seat_thickness
			local seat = {}
			arc(seat, -half_depth + 0.01, top - 0.01, 0.01, 0.01, 180, 90, 3)
			arc(
				seat,
				half_depth - config.nose,
				top - config.nose,
				config.nose,
				config.nose,
				90,
				0,
				8
			)
			arc(seat, half_depth - 0.012, top - config.lip + 0.012, 0.012, 0.012, 0, -90, 4)
			seat[#seat + 1] = {half_depth - config.lip_depth, top - config.lip}
			seat[#seat + 1] = {half_depth - config.lip_depth, top - t}
			seat[#seat + 1] = {-half_depth, top - t}
			local tilt = math.rad(config.back_tilt)
			local post_z = -half_depth

			local function post_front(y)
				return post_z - math.tan(tilt) * math.max(y - top, 0)
			end

			local up_z, up_y = -math.sin(tilt), math.cos(tilt)
			local front_z, front_y = math.cos(tilt), math.sin(tilt)
			local back_bottom = top + config.back_gap
			local origin_z = post_front(back_bottom) + front_z * config.back_thickness
			local origin_y = back_bottom + front_y * config.back_thickness
			local bt, bh = config.back_thickness, config.back_height
			local back = {{0, 0}}
			arc(back, -0.03, bh - 0.03, 0.03, 0.03, 0, 90, 6)
			arc(back, -bt + 0.008, bh - 0.008, 0.008, 0.008, 90, 180, 3)
			back[#back + 1] = {-bt, 0}

			local function back_map(x0)
				return function(u, v, w)
					return x0 + w,
					origin_y + front_y * u + up_y * v,
					origin_z + front_z * u + up_z * v
				end
			end

			local function seat_map(x0)
				return function(u, v, w)
					return x0 + w, v, u
				end
			end

			local half_length = config.length / 2
			local sections = {
				{config.ends, config.end_material},
				{config.stripe, config.main_material},
				{config.white_stripe, config.stripe_material},
				{
					config.length - 2 * (
						config.ends + config.stripe + config.white_stripe
					),
					config.main_material,
				},
				{config.white_stripe, config.stripe_material},
				{config.stripe, config.main_material},
				{config.ends, config.end_material},
			}
			local x = -half_length

			for i, section in ipairs(sections) do
				local options = {start_cap = i == 1, end_cap = i == #sections, u_offset = x + half_length}
				local mesh = builder(section[2])
				mesh:Slab({seat}, section[1], seat_map(x), config.tile, options)
				mesh:Slab({back}, section[1], back_map(x), config.tile, options)
				x = x + section[1]
			end

			local collision = Collision.New()

			local function outline_hull(outline, map, depth)
				local points = {}

				for _, p in ipairs(outline) do
					for _, w in ipairs{0, depth} do
						points[#points + 1] = {map(p[1], p[2], w)}
					end
				end

				collision:Points(points)
			end

			outline_hull(seat, seat_map(-half_length), config.length)
			outline_hull(back, back_map(-half_length), config.length)
			local legs = builder(config.leg_material)
			local w, lt = config.leg_width, config.leg_thickness
			local under = top - t
			local back_top_y = origin_y + up_y * bh - 0.03

			for _, side in ipairs{-1, 1} do
				local x0 = side * (half_length - config.leg_inset) - lt / 2

				local function map(u, v, depth)
					return x0 + depth, v, u
				end

				if config.legs == "curved" then
					local front_z = half_depth - config.lip_depth - 0.01
					local front = {{front_z - w, under}, {front_z - w, 0}}
					arc(
						front,
						front_z + config.flare,
						config.flare_height,
						config.flare,
						config.flare_height,
						270,
						180,
						6
					)
					front[#front + 1] = {front_z, under}
					legs:Slab({front}, lt, map, config.tile)
					outline_hull(front, map, lt)
					local rear = {
						{post_z, 0},
						{post_z, top},
						{post_front(back_top_y), back_top_y},
						{post_front(back_top_y) - w, back_top_y},
						{post_z - w, top},
					}
					arc(
						rear,
						post_z - w - config.flare,
						config.flare_height,
						config.flare,
						config.flare_height,
						0,
						-90,
						6
					)
					legs:Slab({rear}, lt, map, config.tile)
					local lower = {{post_z, 0}, {post_z, top}, {post_z - w, top}}

					for k = 6, #rear do
						lower[#lower + 1] = rear[k]
					end

					outline_hull(lower, map, lt)
					outline_hull({rear[2], rear[3], rear[4], rear[5]}, map, lt)
					collision:Box(x0 + lt / 2, under - 0.03, (post_z + front_z) / 2, lt, 0.06, front_z - post_z)
					legs:Box(
						x0 + lt / 2,
						under - 0.03,
						(post_z + front_z) / 2,
						lt,
						0.06,
						front_z - post_z,
						0.004,
						config.tile
					)
				else
					local front_z = half_depth - config.lip_depth - 0.05
					legs:Box(x0 + lt / 2, under / 2, front_z, lt, under, lt, 0.005, config.tile)
					collision:Box(x0 + lt / 2, under / 2, front_z, lt, under, lt)
					local rear = {
						{post_z, 0},
						{post_z, top},
						{post_front(back_top_y), back_top_y},
						{post_front(back_top_y) - lt, back_top_y},
						{post_z - lt, top},
						{post_z - lt, 0},
					}
					legs:Slab({rear}, lt, map, config.tile)
					outline_hull({rear[1], rear[2], rear[5], rear[6]}, map, lt)
					outline_hull({rear[2], rear[3], rear[4], rear[5]}, map, lt)
				end
			end

			local parts = {}

			for _, material in ipairs(order) do
				parts[#parts + 1] = {
					mesh = builders[material]:Build{name = "props_stone_bench", static = true},
					material = props.GetMaterial(material, config.age),
				}
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				Restitution = 0.1,
				SurfaceType = "concrete",
			}
			return parts
		end,
	}
)
props.AddPreset("furniture", "stone_bench_red", "stone_bench", {seed = 1})
props.AddPreset(
	"furniture",
	"stone_bench_green",
	"stone_bench",
	{seed = 2, main_material = "terrazzo_green"}
)
props.AddPreset(
	"furniture",
	"stone_bench_square",
	"stone_bench",
	{
		seed = 3,
		main_material = "terrazzo_green",
		end_material = "terrazzo_white",
		legs = "square",
		leg_material = "terrazzo_white",
	}
)
