local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local props = import("lua/props/props.lua")
local furniture = {}
local sin, cos, sqrt, pi = math.sin, math.cos, math.sqrt, math.pi

function furniture.RoundedRect(half_x, half_z, radius, steps)
	local outline = {}

	for corner = 0, 3 do
		local sx = (corner == 0 or corner == 3) and 1 or -1
		local sz = corner < 2 and 1 or -1
		local start = corner * pi / 2

		for i = 0, steps do
			local angle = start + i / steps * pi / 2
			outline[#outline + 1] = {
				sx * (
					half_x - radius
				) + cos(angle) * radius,
				sz * (
					half_z - radius
				) + sin(angle) * radius,
			}
		end
	end

	return outline
end

function furniture.Leg(mesh, top, bottom, radius, sides, tile)
	mesh:Tube(
		{
			{top[1], top[2], top[3], radius, 0, 0, 1},
			{bottom[1], bottom[2], bottom[3], radius, 0, 0, 1},
		},
		{sides = sides, u_repeat = 1, v_length = tile, cap = true}
	)
end

props.AddGenerator(
	"plastic_stool",
	{
		category = "furniture",
		defaults = {
			height = 0.27,
			seat = 0.27,
			base = 0.33,
			seat_thickness = 0.02,
			wall = 0.012,
			leg = 0.3,
			arch = 0.62,
			corner = 0.035,
			columns = 24,
			material = "plastic_red",
			tile = 0.25,
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local uv = MeshBuilder.BoxUV(1 / config.tile, 0)
			local h = config.height - config.seat_thickness
			local top_half, base_half = config.seat / 2 - config.wall, config.base / 2
			local span = 1 - config.leg
			local columns = config.columns

			local function outer(side, s, y)
				local k = y / h
				local half = base_half + (top_half - base_half) * k
				local c, sn = cos(side * pi / 2), sin(side * pi / 2)
				local along, out = s * half, half
				return {c * out - sn * along, y, sn * out + c * along}
			end

			local function bottom(s)
				local a = math.abs(s)

				if a >= span then return 0 end

				return h * config.arch * sqrt(1 - (a / span) ^ 2)
			end

			for side = 0, 3 do
				local c, sn = cos(side * pi / 2), sin(side * pi / 2)
				local ox, oz = c * config.wall, sn * config.wall
				local prev_o_b, prev_o_t, prev_i_b, prev_i_t

				for i = 0, columns do
					local s = i / columns * 2 - 1
					local y0 = bottom(s)
					local o_b, o_t = outer(side, s, y0), outer(side, s, h)
					local i_b = {o_b[1] - ox, o_b[2], o_b[3] - oz}
					local i_t = {o_t[1] - ox, o_t[2], o_t[3] - oz}

					if prev_o_b then
						local mid = {(o_b[1] + prev_o_b[1]) / 2, (y0 + h) / 2, (o_b[3] + prev_o_b[3]) / 2}
						mesh:Polygon({prev_o_b, o_b, o_t, prev_o_t}, uv, {mid[1] - c, mid[2], mid[3] - sn})
						mesh:Polygon({prev_i_b, i_b, i_t, prev_i_t}, uv, {mid[1] + c, mid[2], mid[3] + sn})
						mesh:Polygon(
							{prev_o_b, o_b, i_b, prev_i_b},
							uv,
							{
								mid[1] - c * 0.5 * config.wall,
								math.max(prev_o_b[2], o_b[2]) + 0.05,
								mid[3] - sn * 0.5 * config.wall,
							}
						)
					end

					prev_o_b, prev_o_t, prev_i_b, prev_i_t = o_b, o_t, i_b, i_t
				end
			end

			local seat = furniture.RoundedRect(config.seat / 2, config.seat / 2, config.corner, 4)
			local first = mesh:Extrude(seat, config.seat_thickness, 0.004, config.tile)
			mesh:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, h, 0})
			return {
				{
					mesh = mesh:Build{name = "props_stool", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
props.AddGenerator(
	"street_table",
	{
		category = "furniture",
		defaults = {
			width = 0.7,
			depth = 0.7,
			height = 0.6,
			top_thickness = 0.025,
			leg_radius = 0.0125,
			inset = 0.05,
			rail = 0.12,
			stretcher = 0.15,
			top_material = "metal_steel",
			frame_material = "metal_steel",
			tile = 0.5,
		},
		build = function(config)
			local top, frame = MeshBuilder.New(), MeshBuilder.New()
			local h = config.height - config.top_thickness
			top:Box(
				0,
				h + config.top_thickness / 2,
				0,
				config.width,
				config.top_thickness,
				config.depth,
				0.004,
				config.tile
			)
			local hx, hz = config.width / 2 - config.inset, config.depth / 2 - config.inset
			local r = config.leg_radius
			local corners = {{hx, hz}, {-hx, hz}, {-hx, -hz}, {hx, -hz}}

			for i, a in ipairs(corners) do
				local b = corners[i % 4 + 1]
				furniture.Leg(frame, {a[1], h, a[2]}, {a[1], r, a[2]}, r, 10, config.tile)
				furniture.Leg(
					frame,
					{a[1], h - config.rail, a[2]},
					{b[1], h - config.rail, b[2]},
					r * 0.8,
					8,
					config.tile
				)

				if i % 2 == 1 then
					furniture.Leg(
						frame,
						{a[1], config.stretcher, a[2]},
						{b[1], config.stretcher, b[2]},
						r * 0.8,
						8,
						config.tile
					)
				end
			end

			return {
				{
					mesh = top:Build{name = "props_table_top", static = true},
					material = props.GetMaterial(config.top_material),
				},
				{
					mesh = frame:Build{name = "props_table_frame", static = true},
					material = props.GetMaterial(config.frame_material),
				},
			}
		end,
	}
)
props.AddGenerator(
	"bench",
	{
		category = "furniture",
		defaults = {
			length = 1.4,
			depth = 0.36,
			height = 0.45,
			planks = 3,
			gap = 0.012,
			plank_thickness = 0.028,
			leg = 0.05,
			overhang = 0.12,
			material = "wood_varnished",
			tile = 0.9,
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local h = config.height - config.plank_thickness
			local plank_depth = (config.depth - config.gap * (config.planks - 1)) / config.planks
			local leg = config.leg

			for i = 0, config.planks - 1 do
				local z = -config.depth / 2 + plank_depth / 2 + i * (plank_depth + config.gap)
				local sag = rng:Range(-0.002, 0.002)
				mesh:Box(
					rng:Range(-0.01, 0.01),
					h + config.plank_thickness / 2 + sag,
					z,
					config.length - rng:Range(0, 0.015),
					config.plank_thickness,
					plank_depth,
					0.003,
					config.tile
				)
			end

			local x = config.length / 2 - config.overhang
			local leg_z = config.depth / 2 - leg / 2 - 0.01

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					mesh:Box(sx * x, h / 2, sz * leg_z, leg, h, leg, 0.004, config.tile)
				end

				mesh:Box(
					sx * x,
					h - leg * 0.6,
					0,
					leg * 0.8,
					leg * 1.2,
					config.depth - 0.02,
					0.003,
					config.tile
				)
				mesh:Box(sx * x, 0.1, 0, leg * 0.6, leg * 0.8, leg_z * 2, 0.003, config.tile)
			end

			mesh:Box(0, 0.1, 0, x * 2, leg * 0.8, leg * 0.6, 0.003, config.tile)
			return {
				{
					mesh = mesh:Build{name = "props_bench", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
props.AddPreset("furniture", "stool_red_low", "plastic_stool", {seed = 1})
props.AddPreset(
	"furniture",
	"stool_blue_low",
	"plastic_stool",
	{seed = 2, material = "plastic_blue"}
)
props.AddPreset(
	"furniture",
	"stool_red_tall",
	"plastic_stool",
	{seed = 3, height = 0.45, seat = 0.29, base = 0.36, arch = 0.7}
)
props.AddPreset("furniture", "table_steel", "street_table", {seed = 1})
props.AddPreset(
	"furniture",
	"table_wood_top",
	"street_table",
	{
		seed = 2,
		width = 1.0,
		depth = 0.6,
		height = 0.72,
		top_material = "wood_varnished",
		frame_material = "metal_painted_green",
	}
)
props.AddPreset(
	"furniture",
	"table_plastic_low",
	"street_table",
	{
		seed = 3,
		height = 0.45,
		top_material = "plastic_white",
		frame_material = "metal_steel",
	}
)
props.AddPreset("furniture", "bench_wood", "bench", {seed = 1})
props.AddPreset(
	"furniture",
	"bench_weathered",
	"bench",
	{seed = 2, material = "wood_weathered", length = 1.8}
)
return furniture
