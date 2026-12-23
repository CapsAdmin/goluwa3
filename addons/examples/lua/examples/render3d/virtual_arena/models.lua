local Color = import("goluwa/structs/color.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local arena = import("goluwa/render3d/procedural/library.lua").New("virtual_arena")
local sin, cos, sqrt, pi = math.sin, math.cos, math.sqrt, math.pi
local TAU = pi * 2
local FLOOR_TILE = 8

local function flat_uv(x, _, z)
	return x, z
end

local function face_uv(x, y, z, nx, ny, nz)
	nx, ny, nz = math.abs(nx), math.abs(ny), math.abs(nz)

	if ny > nx and ny > nz then return x, z end

	if nx > nz then return z, y end

	return x, y
end

arena.textures.AddKind(
	"arena_floor",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			color = {0.33, 0.42, 0.52},
			roughness = 0.14,
			bump = 0.004,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float cloud = fbm(uv * 4.0, int2(4), 5) * 0.5 + 0.5;
	float grain = gnoise(uv * 256.0, int2(256)) * 0.5 + 0.5;
	return surface(COLOR * (0.88 + cloud * 0.2), 1.0, 0.5 + grain * 0.02, ROUGHNESS + cloud * 0.18, 0.0);
}
]],
	}
)
local floor_texture = {"arena_floor", {}}
arena.AddMaterial(
	"floor",
	{
		textures = {albedo = floor_texture, normal = floor_texture, roughness = floor_texture},
		material = {MetallicMultiplier = 0, SurfaceType = "concrete"},
	}
)

local function solid(name, color, roughness, metallic)
	arena.AddMaterial(
		name,
		{
			textures = {},
			material = {
				ColorMultiplier = color,
				RoughnessMultiplier = roughness,
				MetallicMultiplier = metallic or 0,
			},
		}
	)
end

-- luminance is in cd/m2. Only what is large enough to light the arena is an emitter for the global illumination,
-- the many thin lines are just seen
local function glow(name, color, luminance, emits, roughness)
	arena.AddMaterial(
		name,
		{
			textures = {},
			material = {
				ColorMultiplier = color,
				RoughnessMultiplier = roughness or 0.6,
				MetallicMultiplier = 0,
				AlbedoAlphaIsEmissive = true,
				EmissiveMultiplier = Color(
					1,
					1,
					1,
					luminance / (color:GetLuminance() * render3d.EMISSIVE_REFERENCE_LUMINANCE)
				),
				EmitsLight = emits or false,
			},
		}
	)
end

solid("skyline", Color(0.07, 0.11, 0.14, 1), 0.45)
solid("cube", Color(0.07, 0.17, 0.24, 1), 0.25)
glow("dome", Color(0.05, 0.22, 0.3, 1), 2.2, true)
glow("line", Color(0.45, 0.85, 0.9, 1), 50)
glow("pane", Color(0.05, 0.16, 0.32, 1), 2.5)
glow("triangle", Color(0.2, 0.75, 0.75, 1), 40)
glow("floor_line", Color(0.12, 0.4, 0.5, 1), 1.6, false, 0.12)
glow("floor_shard", Color(0.4, 0.9, 1, 1), 11, true, 0.12)
glow("window", Color(0.6, 1, 0.8, 1), 320, true)
glow("hex_dark", Color(0.04, 0.16, 0.36, 1), 1.2)
glow("hex_mid", Color(0.07, 0.3, 0.75, 1), 6)
glow("hex_bright", Color(0.15, 0.5, 1, 1), 34)

local function collect(name, entries)
	local parts = {}

	for _, entry in ipairs(entries) do
		if not entry[1]:IsEmpty() then
			parts[#parts + 1] = {
				mesh = entry[1]:Build{name = "virtual_arena_" .. name, static = true},
				material = arena.GetMaterial(entry[2]),
			}
		end
	end

	return parts
end

local function random_direction(rand)
	local y = rand:Range(-1, 1)
	local angle = rand:Range(0, TAU)
	local r = sqrt(1 - y * y)
	return {r * cos(angle), y, r * sin(angle)}
end

local function cross(a, b)
	return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end

local function normalize(a)
	local length = sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3])
	return {a[1] / length, a[2] / length, a[3] / length}
end

local function random_basis(rand)
	local x = random_direction(rand)
	local y = normalize(cross(x, math.abs(x[2]) < 0.9 and {0, 1, 0} or {1, 0, 0}))
	return x, y, cross(x, y)
end

arena.AddGenerator(
	"dome",
	{
		category = "arena",
		defaults = {radius = 110},
		build = function(config)
			local mesh = MeshBuilder.New()
			local profile = {}

			-- from the top down, which faces it inward
			for ring = 0, 32 do
				local angle = ring / 32 * pi
				profile[ring + 1] = {sin(angle) * config.radius, cos(angle) * config.radius}
			end

			mesh:Lathe(profile, 64, 4)
			return collect("dome", {{mesh, "dome"}})
		end,
	}
)

local function arc(mesh, cx, cz, radius, from, to, y, width)
	local steps = math.max(math.ceil((to - from) * radius / 0.15), 3)
	local previous

	for i = 0, steps do
		local t = i / steps
		local angle = from + (to - from) * t
		local half = width(t) / 2
		local c, s = cos(angle), sin(angle)
		local current = {
			{cx + c * (
				radius - half
			), y, cz + s * (
				radius - half
			)},
			{cx + c * (
				radius + half
			), y, cz + s * (
				radius + half
			)},
		}

		if previous then
			mesh:Polygon({previous[1], previous[2], current[2], current[1]}, flat_uv, {cx, y - 1, cz})
		end

		previous = current
	end
end

arena.AddGenerator(
	"floor",
	{
		category = "arena",
		defaults = {radius = 50, thickness = 1.5, bevel = 0.15, pattern = 0.5},
		build = function(config, rand)
			local top, side, lines, shards = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local radius, bevel = config.radius, config.bevel
			local rim, hull = {}, {}

			for i = 0, 127 do
				local angle = i / 128 * TAU
				rim[i + 1] = {cos(angle) * (radius - bevel), 0, sin(angle) * (radius - bevel)}
			end

			for i = 0, 63 do
				local angle = i / 64 * TAU
				hull[#hull + 1] = {cos(angle) * radius, 0, sin(angle) * radius}
				hull[#hull + 1] = {cos(angle) * radius, -config.thickness, sin(angle) * radius}
			end

			top:Polygon(
				rim,
				function(x, _, z)
					return x / FLOOR_TILE, z / FLOOR_TILE
				end,
				{0, -1, 0}
			)

			side:Lathe({{0, -config.thickness}, {radius, -config.thickness}}, 128, 2)
			side:Lathe({{radius, -config.thickness}, {radius, -bevel}}, 128, 2)
			side:Lathe({{radius, -bevel}, {radius - bevel, 0}}, 128, 2)

			local function line_width()
				return 0.05 * config.pattern
			end

			-- circles packed side by side, with broken bands along them and a flared joint wherever two of them touch
			local scale = config.pattern
			local r = 4.6 * scale
			local spacing = r * 2 + 0.5 * scale
			local reach = math.ceil(radius / spacing) + 1

			local function band(cx, cz, from, to, ring, width)
				arc(
					rand:Next() < 0.35 and shards or lines,
					cx,
					cz,
					ring,
					from,
					to,
					0.008,
					function(t)
						return (0.02 + width * math.min(t * 6, (1 - t) * 1.5, 1)) * scale
					end
				)
			end

			local function joint(cx, cz, angle)
				local ax, az = cos(angle), sin(angle)
				local mx, mz = cx + ax * spacing / 2, cz + az * spacing / 2

				if sqrt(mx * mx + mz * mz) > radius - 3 then return end

				local function point(along, across)
					return {mx + ax * across - az * along, 0.008, mz + az * across + ax * along}
				end

				local function half(along)
					return spacing / 2 - sqrt(r * r - along * along) - 0.06 * scale
				end

				for _, side in ipairs{-1, 1} do
					local mesh = rand:Next() < 0.45 and shards or lines

					for _, piece in ipairs{{0.06, 0.28}, {0.38, 0.62}, {0.72, 1.2}, {1.2, 1.7}} do
						local a, b = piece[1] * side * scale, piece[2] * side * scale
						local ha, hb = half(a), half(b)
						mesh:Polygon(
							{point(a, -ha), point(a, ha), point(b, hb), point(b, -hb)},
							flat_uv,
							{mx, -1, mz}
						)
					end
				end
			end

			for row = -reach, reach do
				for column = -reach, reach do
					local cx = (column + (row % 2) * 0.5) * spacing
					local cz = row * spacing * sqrt(3) / 2
					local distance = sqrt(cx * cx + cz * cz)

					if distance + r < radius - 1 then
						arc(lines, cx, cz, r, 0, TAU, 0.004, line_width)
						arc(lines, cx, cz, r * rand:Range(0.62, 0.8), 0, TAU, 0.004, line_width)

						for _ = 1, 4 do
							local from = rand:Range(0, TAU)
							band(
								cx,
								cz,
								from,
								from + rand:Range(0.15, 0.5),
								r - 0.14 * scale,
								rand:Range(0.06, 0.2)
							)
						end
					end

					for i = 0, 2 do
						joint(cx, cz, i / 3 * pi)
					end
				end
			end

			arc(lines, 0, 0, radius - 0.6, 0, TAU, 0.009, function()
				return 0.12
			end)

			local parts = collect(
				"floor",
				{
					{top, "floor"},
					{side, "skyline"},
					{lines, "floor_line"},
					{shards, "floor_shard"},
				}
			)
			local collision = Collision.New()
			collision:Points(hull)
			parts.physics = collision:Build{MotionType = "static", Friction = 0.8}
			return parts
		end,
	}
)
-- a piece of a ruined city's skyline: slabs of different heights with slanted tops
arena.AddGenerator(
	"skyline",
	{
		category = "fence",
		defaults = {
			width = 6.4,
			depth = 1.4,
			min_height = 1.6,
			max_height = 5,
			base = 0.3,
			slabs = 15,
			windows = 7,
		},
		build = function(config, rand)
			local dark, window = MeshBuilder.New(), MeshBuilder.New()
			local step = config.width / config.slabs

			for i = 1, config.slabs do
				local w = step * rand:Range(0.7, 1.7)
				local d = config.depth * rand:Range(0.25, 0.6)
				local x = -config.width / 2 + (i - 0.5) * step
				local z = rand:Range(-1, 1) * (config.depth - d) / 2
				local t = rand:Range(0, 1)
				local h = config.min_height + (config.max_height - config.min_height) * t * t
				local slant = rand:Next() < 0.6 and rand:Range(-0.7, 0.7) or 0
				local x0, x1, z0, z1, b = x - w / 2, x + w / 2, z - d / 2, z + d / 2, -config.base
				local h0, h1 = h - slant * w, h + slant * w
				local inside = {x, h / 2, z}
				dark:Polygon({{x0, h0, z0}, {x1, h1, z0}, {x1, h1, z1}, {x0, h0, z1}}, face_uv, inside)
				dark:Polygon({{x0, b, z0}, {x1, b, z0}, {x1, h1, z0}, {x0, h0, z0}}, face_uv, inside)
				dark:Polygon({{x0, b, z1}, {x1, b, z1}, {x1, h1, z1}, {x0, h0, z1}}, face_uv, inside)
				dark:Polygon({{x0, b, z0}, {x0, b, z1}, {x0, h0, z1}, {x0, h0, z0}}, face_uv, inside)
				dark:Polygon({{x1, b, z0}, {x1, b, z1}, {x1, h1, z1}, {x1, h1, z0}}, face_uv, inside)
			end

			for _ = 1, config.windows do
				local upright = rand:Next() < 0.25
				window:Box(
					rand:Range(-0.45, 0.45) * config.width,
					rand:Range(0.1, 0.7),
					config.depth * 0.5 + 0.03,
					upright and 0.05 or rand:Range(0.2, 0.9),
					upright and rand:Range(0.4, 1.2) or rand:Range(0.04, 0.12),
					0.05,
					0,
					1
				)
			end

			local parts = collect("skyline", {{dark, "skyline"}, {window, "window"}})
			local collision = Collision.New()
			collision:Box(0, config.max_height / 2, 0, config.width, config.max_height, config.depth)
			parts.physics = collision:Build{MotionType = "static", Friction = 0.6}
			return parts
		end,
	}
)

-- a cube with its corners cut off through the middles of its edges: a diamond is left of every face and a triangle of
-- every corner. All of its edges glow. `faces` is how much of it is there, a broken one has only some triangles left
local function cut_cube(meshes, rand, size, line, faces, center, ax, ay, az)
	local half = size / 2

	local function place(p)
		return {
			center[1] + (
				p[1] * ax[1] + p[2] * ay[1] + p[3] * az[1]
			) * half,
			center[2] + (
				p[1] * ax[2] + p[2] * ay[2] + p[3] * az[2]
			) * half,
			center[3] + (
				p[1] * ax[3] + p[2] * ay[3] + p[3] * az[3]
			) * half,
		}
	end

	local function face(points, mesh)
		local middle = {0, 0, 0}
		local count = #points

		for _, p in ipairs(points) do
			for i = 1, 3 do
				middle[i] = middle[i] + p[i] / count
			end
		end

		local reach = 0

		for i = 1, 3 do
			reach = reach + (points[1][i] - middle[i]) ^ 2
		end

		local shrink = 1 - math.min(line / (sqrt(reach) * half) * (count == 3 and 2 or 1.41), 0.6)
		local outer, inner = {}, {}

		for i, p in ipairs(points) do
			outer[i] = place(p)
			inner[i] = place{
				middle[1] + (
					p[1] - middle[1]
				) * shrink,
				middle[2] + (
					p[2] - middle[2]
				) * shrink,
				middle[3] + (
					p[3] - middle[3]
				) * shrink,
			}
		end

		-- a broken one is seen from behind as well
		local sides = faces < 1 and {0, 2} or {0}

		for _, side in ipairs(sides) do
			local inside = place{middle[1] * side, middle[2] * side, middle[3] * side}
			mesh:Polygon(inner, face_uv, inside)

			for i = 1, count do
				local j = i % count + 1
				meshes.line:Polygon({outer[i], outer[j], inner[j], inner[i]}, face_uv, inside)
			end
		end
	end

	if faces >= 1 or rand:Next() < faces then
		for _, s in ipairs{-1, 1} do
			face({{s, 1, 0}, {s, 0, 1}, {s, -1, 0}, {s, 0, -1}}, meshes.pane)
			face({{1, s, 0}, {0, s, 1}, {-1, s, 0}, {0, s, -1}}, meshes.pane)
			face({{1, 0, s}, {0, 1, s}, {-1, 0, s}, {0, -1, s}}, meshes.pane)
		end
	end

	for _, x in ipairs{-1, 1} do
		for _, y in ipairs{-1, 1} do
			for _, z in ipairs{-1, 1} do
				if faces >= 1 or rand:Next() < faces then
					face(
						{{x, y, 0}, {0, y, z}, {x, 0, z}},
						rand:Next() < 0.12 and meshes.triangle or meshes.corner
					)
				end
			end
		end
	end
end

local function cube_meshes()
	return {
		pane = MeshBuilder.New(),
		corner = MeshBuilder.New(),
		line = MeshBuilder.New(),
		triangle = MeshBuilder.New(),
	}
end

local function collect_cubes(name, meshes)
	return collect(
		name,
		{
			{meshes.pane, "pane"},
			{meshes.corner, "cube"},
			{meshes.line, "line"},
			{meshes.triangle, "triangle"},
		}
	)
end

-- loose cubes floating around each other
arena.AddGenerator(
	"cube_cluster",
	{
		category = "decoration",
		defaults = {
			count = 13,
			spread_x = 14,
			spread_y = 11,
			min_size = 0.6,
			max_size = 2.4,
			line = 0.04,
		},
		build = function(config, rand)
			local meshes = cube_meshes()

			for _ = 1, config.count do
				local t = rand:Range(0, 1)
				local direction = random_direction(rand)
				local distance = rand:Range(0.15, 1)
				local ax, ay, az = random_basis(rand)
				cut_cube(
					meshes,
					rand,
					config.min_size + (config.max_size - config.min_size) * t * t,
					config.line,
					rand:Next() < 0.7 and 1 or 0.3,
					{
						direction[1] * distance * config.spread_x,
						direction[2] * distance * config.spread_y,
						direction[3] * distance * config.spread_x,
					},
					ax,
					ay,
					az
				)
			end

			return collect_cubes("cube_cluster", meshes)
		end,
	}
)
-- cubes stacked into a tall curved wall that stands on the ground and falls apart toward its top and sides
arena.AddGenerator(
	"cube_wall",
	{
		category = "decoration",
		defaults = {columns = 11, rows = 15, cell = 1.75, bend = 0.09, line = 0.035},
		build = function(config, rand)
			local meshes = cube_meshes()
			local radius = config.cell / config.bend

			for column = 1, config.columns do
				local u = (column - 0.5) / config.columns * 2 - 1
				local top = config.rows * (1 - math.abs(u) ^ 3 * 0.5) * rand:Range(0.75, 1)

				for row = 1, config.rows do
					local whole = 1.25 - math.max(row / top, math.abs(u) ^ 2)
					local loose = math.max(0.45 - whole, 0)

					if rand:Range(0, 0.3) < whole then
						local angle = u * config.columns / 2 * config.bend
						local c, s = cos(angle), sin(angle)
						local x = s * radius + rand:Range(-1, 1) * loose * 3
						local y = (row - 0.5) * config.cell + rand:Range(-1, 1) * loose * 2
						local z = (1 - c) * radius + rand:Range(-1, 1) * loose * 4
						local tilt = rand:Range(-1, 1) * loose
						local ct, st = cos(tilt), sin(tilt)
						cut_cube(
							meshes,
							rand,
							config.cell * 0.97 * (1 - loose * 0.5),
							config.line,
							(loose == 0 and rand:Next() < 0.85) and 1 or 0.35,
							{x, y, z},
							{c * ct, st, s * ct},
							{-c * st, ct, -s * st},
							{-s, 0, c}
						)
					end
				end
			end

			return collect_cubes("cube_wall", meshes)
		end,
	}
)
-- a patch of lit hexagonal cells on the inside of the dome, curved with it, facing +z
arena.AddGenerator(
	"hex_patch",
	{
		category = "decoration",
		defaults = {cells = 5, radius = 1.9, dome_radius = 110},
		build = function(config, rand)
			local meshes = {MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()}
			local r = config.radius
			local hole_x, hole_y = r * rand:Range(-1.5, 1.5), r * rand:Range(-1, 1)

			for q = -config.cells, config.cells do
				for p = -config.cells, config.cells do
					local x, y = r * 1.5 * q, r * sqrt(3) * (p + q / 2)
					local distance = sqrt((x - hole_x) ^ 2 + (y - hole_y) ^ 2)
					local edge = sqrt(x * x + (y * 1.4) ^ 2) / (r * 1.5 * config.cells)

					if distance > r * 1.2 and edge < rand:Range(0.35, 1.05) then
						local z = config.dome_radius - sqrt(config.dome_radius ^ 2 - x * x - y * y) + rand:Range(0, 1)
						local pick = 1.05 - distance / (r * 1.5 * config.cells) + rand:Range(-0.22, 0.22)
						local mesh = pick > 0.82 and meshes[3] or pick > 0.5 and meshes[2] or meshes[1]
						local top, corners = {}, {}

						for i = 0, 5 do
							local c, s = cos(i / 6 * TAU), sin(i / 6 * TAU)
							top[i + 1] = {x + c * r * 0.78, y + s * r * 0.78, z + 0.6}
							corners[i + 1] = {x + c * r * 0.95, y + s * r * 0.95, z}
						end

						local inside = {x, y, z - 1}
						mesh:Polygon(top, face_uv, inside)

						for i = 1, 6 do
							local j = i % 6 + 1
							meshes[mesh == meshes[3] and 2 or 1]:Polygon({top[i], top[j], corners[j], corners[i]}, face_uv, inside)
						end
					end
				end
			end

			return collect(
				"hex_patch",
				{{meshes[1], "hex_dark"}, {meshes[2], "hex_mid"}, {meshes[3], "hex_bright"}}
			)
		end,
	}
)
arena.VARIANTS = 5

for i = 1, arena.VARIANTS do
	arena.AddPreset("fence", "skyline_" .. i, "skyline", {seed = i})
	arena.AddPreset("decoration", "cubes_" .. i, "cube_cluster", {seed = i})
	arena.AddPreset("decoration", "wall_" .. i, "cube_wall", {seed = i})
	arena.AddPreset("decoration", "hexagons_" .. i, "hex_patch", {seed = i})
end

arena.AddPreset("arena", "floor", "floor")
arena.AddPreset("arena", "dome", "dome")
arena.RegisterAll()
return arena
