local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi

props.AddGenerator(
	"plastic_table",
	{
		category = "furniture",
		defaults = {
			age = 0,
			width = 0.635,
			depth = 0.435,
			height = 0.5,
			splay = 0.035,
			top_thickness = 0.005,
			wall = 0.004,
			corner = 0.03,
			apron = 0.045,
			leg_top = 0.075,
			leg_foot = 0.045,
			arch = 0.07,
			mass = 2.2,
			material = "plastic_periwinkle",
			top_material = "plastic_periwinkle_embossed",
			tile = 0.25,
		},
		build = function(config)
			local body, top = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local wall_top = config.height - config.top_thickness
			local r = config.corner
			local halves = {config.width / 2 - 0.004, config.depth / 2 - 0.004}

			local function half(axis, y)
				return halves[axis] + config.splay * (1 - y / wall_top)
			end

			local apron_bottom = wall_top - config.apron
			local maps, corners = {}, {}
			local offset = 0

			for side = 0, 3 do
				local c, sn = cos(side * pi / 2), sin(side * pi / 2)
				local normal_axis = side % 2 + 1
				local along_axis = 3 - normal_axis
				local length = (halves[along_axis] + config.splay / 2) - r

				local function map(u, v, w)
					local along = u * (half(along_axis, v) - r) / length
					local out = half(normal_axis, v) - w
					return c * out - sn * along, v, sn * out + c * along
				end

				local inner_top = -length + config.leg_top
				local inner_foot = -length + config.leg_foot
				local outline = {{-length, 0}, {inner_foot, 0}}
				local ar = config.arch

				for i = 0, 10 do
					local angle = pi - i / 10 * pi / 2
					outline[#outline + 1] = {inner_top + ar + cos(angle) * ar, apron_bottom - ar + sin(angle) * ar}
				end

				for i = 0, 10 do
					local angle = pi / 2 - i / 10 * pi / 2
					outline[#outline + 1] = {-inner_top - ar + cos(angle) * ar, apron_bottom - ar + sin(angle) * ar}
				end

				outline[#outline + 1] = {-inner_foot, 0}
				outline[#outline + 1] = {length, 0}
				outline[#outline + 1] = {length, wall_top}
				outline[#outline + 1] = {-length, wall_top}
				local step = wall_top / math.ceil(wall_top / 0.01)
				body:Slab(
					{MeshBuilder.Subdivide(outline, step * 1.0001)},
					config.wall,
					map,
					config.tile,
					{
						u_offset = offset + length,
						joined = function(a, b)
							return math.abs(a[1]) == length and math.abs(b[1]) == length
						end,
					}
				)
				collision:Region(map, -length, length, apron_bottom, wall_top, config.wall)
				local next_axis = along_axis
				local nc, ns = -sn, c

				local function corner(theta, y, w)
					local radius = r - w
					local dx, dz = c * cos(theta) + nc * sin(theta), sn * cos(theta) + ns * sin(theta)
					local a, b = half(normal_axis, y) - r, half(next_axis, y) - r
					return c * a + nc * b + dx * radius, y, sn * a + ns * b + dz * radius
				end

				maps[side], corners[side] = {map, length, inner_foot, inner_top}, corner
				local rows = math.floor(wall_top / step + 0.5)
				local arc = r * pi / 2

				for _, w in ipairs{0, config.wall} do
					body:Patch(rows, 12, function(t, s)
						local x, y, z = corner(s * pi / 2, t * wall_top, w)
						return x,
						y,
						z,
						(offset + 2 * length + s * arc) / config.tile,
						t * wall_top / config.tile
					end)
				end

				body:Patch(12, 1, function(s, t)
					local x, y, z = corner(s * pi / 2, 0, t * config.wall)
					return x, y, z, s * arc / config.tile, t * config.wall / config.tile
				end)

				offset = offset + 2 * length + arc
			end

			for side = 0, 3 do
				local here, nxt = maps[side], maps[(side + 1) % 4]
				local column = {}

				for _, y in ipairs{0, apron_bottom} do
					for _, w in ipairs{0, config.wall} do
						local foot_here = y == 0 and here[3] or here[4]
						local foot_next = y == 0 and nxt[3] or nxt[4]
						column[#column + 1] = {here[1](-foot_here, y, w)}
						column[#column + 1] = {here[1](here[2], y, w)}
						column[#column + 1] = {nxt[1](-nxt[2], y, w)}
						column[#column + 1] = {nxt[1](foot_next, y, w)}
						column[#column + 1] = {corners[side](pi / 4, y, w)}
					end
				end

				collision:Points(column)
			end

			local outline = MeshBuilder.Subdivide(furniture.RoundedRect(halves[1], halves[2], r, 8), 0.03)

			top:Slab(
				{outline},
				config.top_thickness,
				function(u, v, w)
					return u, config.height - w, v
				end,
				config.tile
			)

			collision:Box(
				0,
				config.height - config.top_thickness / 2,
				0,
				halves[1] * 2,
				config.top_thickness,
				halves[2] * 2
			)
			return {
				{
					mesh = body:Build{name = "props_plastic_table", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = top:Build{name = "props_plastic_table_top", static = true},
					material = props.GetMaterial(config.top_material, config.age),
				},
				physics = collision:Build{
					Mass = config.mass,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "plastic",
				},
			}
		end,
	}
)
props.AddPreset("furniture", "table_plastic_blue", "plastic_table", {seed = 1})
