local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local railings = import("lua/props/house/railings.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local building = {}
local sin, cos, pi, floor = math.sin, math.cos, math.pi, math.floor

local function pipe(mesh, a, b, radius, sides)
	mesh:Tube(
		{
			{a[1], a[2], a[3], radius, 0, 0, 1},
			{b[1], b[2], b[3], radius, 0, 0, 1},
		},
		{sides = sides, u_repeat = 1, v_length = 0.5}
	)
end

local function bars(config, meshes)
	local frame, panel = meshes.main, meshes.second
	local w, h, t = config.width, config.height, 0.04
	local transom = h * config.transom
	local door_h = h - transom
	frame:Box(0, h - transom / 2, 0.03, w, transom, 0.05, 0.004, 0.5)
	panel:Box(0, h - transom / 2, 0.005, w - 0.08, transom - 0.08, 0.02, 0.003, 0.5)
	local leaves = config.leaves
	local leaf = w / leaves

	for k = 0, leaves do
		local x = -w / 2 + k * leaf
		frame:Box(x, door_h / 2, 0.03, t, door_h, t, 0.004, 0.5)
	end

	for _, y in ipairs{t / 2, door_h - t / 2, door_h * 0.3, door_h * 0.38} do
		frame:Box(0, y, 0.03, w, t, t, 0.004, 0.5)
	end

	local spacing = config.bar_spacing

	for k = 0, leaves - 1 do
		local x0 = -w / 2 + k * leaf + t / 2
		local count = floor((leaf - t) / spacing)
		local step = (leaf - t) / count

		for i = 1, count - 1 do
			local x = x0 + i * step
			frame:Box(x, door_h / 2, 0.03, 0.016, door_h - t, 0.016, 0.002, 0.5)
		end

		local y0, y1 = door_h * 0.3, door_h * 0.38

		for i = 0, count - 1, 2 do
			frame:Box(
				x0 + (i + 0.5) * step,
				(y0 + y1) / 2,
				0.03,
				step * 0.5,
				(y1 - y0) * 0.45,
				0.02,
				0.002,
				0.5
			)
		end
	end
end

local function shutter(config, meshes)
	local trim = meshes.second
	local w, h = config.width, config.height
	local box = 0.3
	local bottom = (h - box) * config.open
	trim:Box(0, bottom + 0.025, -0.01, w - 0.08, 0.05, 0.035, 0.004, 0.5)
	trim:Box(0, h - box / 2, -0.12, w + 0.04, box, 0.3, 0.01, 0.5)

	for _, side in ipairs{-1, 1} do
		trim:Box(side * (w / 2 - 0.025), (h - box) / 2, 0, 0.05, h - box, 0.08, 0.004, 0.5)
	end

	return h - box - bottom,
	function(s, t)
		local x, y = (t - 0.5) * (w - 0.08), bottom + s * (h - box - bottom)
		return x, y, 0, y, x
	end
end

local function scissor(config, meshes)
	local lattice = meshes.main
	local w, h = config.width, config.height
	local spacing = config.bar_spacing * 1.4
	local count = floor(w / spacing)
	local step = w / count
	local cell = step * 2.2
	local rows = floor(h / cell)
	local rise = h / rows
	lattice:Box(0, h - 0.03, 0.02, w, 0.06, 0.05, 0.004, 0.5)
	lattice:Box(0, 0.03, 0.02, w, 0.06, 0.05, 0.004, 0.5)

	for i = 0, count do
		local x = -w / 2 + i * step
		lattice:Box(x, h / 2, 0.02, 0.012, h - 0.1, 0.03, 0.002, 0.5)

		if i < count then
			for j = 0, rows - 1 do
				local y0, y1 = 0.06 + j * rise * (h - 0.12) / h, 0.06 + (j + 1) * rise * (h - 0.12) / h
				pipe(lattice, {x, y0, 0.005}, {x + step, y1, 0.005}, 0.004, 4)
				pipe(lattice, {x, y1, 0.035}, {x + step, y0, 0.035}, 0.004, 4)
			end
		end
	end

	meshes.second:Box(w / 2 - 0.04, h / 2, 0.06, 0.08, h - 0.12, 0.02, 0.003, 0.5)
end

local function glass(config, meshes)
	local frame, panes, handles = meshes.main, meshes.second, meshes.third
	local w, h, t = config.width, config.height, 0.05
	local transom = h * 0.78
	local kick = h * 0.14
	local side = w * 0.18
	local columns = {-w / 2, -w / 2 + side, 0, w / 2 - side, w / 2}

	for _, x in ipairs(columns) do
		frame:Box(x, h / 2, 0.025, t, h, 0.06, 0.004, 0.5)
	end

	for _, y in ipairs{t / 2, kick, transom, h - t / 2} do
		frame:Box(0, y, 0.025, w, t, 0.06, 0.004, 0.5)
	end

	for i = 1, #columns - 1 do
		local x0, x1 = columns[i], columns[i + 1]

		for _, span in ipairs{{t / 2, kick}, {kick, transom}, {transom, h - t / 2}} do
			panes:Box(
				(x0 + x1) / 2,
				(span[1] + span[2]) / 2,
				0.03,
				x1 - x0 - t,
				span[2] - span[1] - t,
				0.008,
				0,
				0.5
			)
		end
	end

	for _, x in ipairs{-0.08, 0.08} do
		pipe(handles, {x, kick + 0.6, -0.04}, {x, kick + 1.3, -0.04}, 0.012, 8)

		for _, y in ipairs{kick + 0.65, kick + 1.25} do
			pipe(handles, {x, y, -0.04}, {x, y, 0.0}, 0.008, 6)
		end
	end
end

local STYLES = {bars = bars, shutter = shutter, scissor = scissor, glass = glass}
props.AddGenerator(
	"shop_door",
	{
		category = "building",
		planar_card = function(config)
			return config.style == "bars" or config.style == "scissor"
		end,
		defaults = {
			age = 0,
			style = "bars",
			width = 3.4,
			height = 2.9,
			leaves = 4,
			bar_spacing = 0.075,
			transom = 0.15,
			open = 0,
			material = "metal_polished",
			material2 = "wood_varnished",
			material3 = "metal_steel",
		},
		build = function(config)
			local meshes = {main = MeshBuilder.New(), second = MeshBuilder.New(), third = MeshBuilder.New()}
			local sheet_width, sheet_surface = STYLES[config.style](config, meshes)
			local collision = Collision.New()
			local closed = config.style == "shutter" and (config.height - 0.3) * config.open or 0
			collision:Box(0, (closed + config.height) / 2, 0.03, config.width, config.height - closed, 0.06)

			if config.style == "shutter" then
				for _, side in ipairs{-1, 1} do
					collision:Box(
						side * (config.width / 2 - 0.025),
						config.height / 2,
						0,
						0.05,
						config.height,
						0.08
					)
				end
			end

			local parts = {}

			for _, entry in ipairs{
				{"main", config.material},
				{"second", config.material2},
				{"third", config.material3},
			} do
				local mesh = meshes[entry[1]]

				if not mesh:IsEmpty() then
					parts[#parts + 1] = {
						mesh = mesh:Build{name = "props_shop_door", static = true},
						material = props.GetMaterial(entry[2], config.age),
					}
				end
			end

			if sheet_surface then
				props.AddCorrugatedSheet(
					parts,
					"props_shop_door_shutter",
					config.material,
					config.age,
					sheet_width,
					sheet_surface
				)
			end

			parts.physics = collision:Build{
				MotionType = "static",
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				SurfaceType = config.style == "glass" and "glass" or "metal",
			}
			return parts
		end,
	}
)
props.AddPreset("building", "door_bars_inox", "shop_door", {seed = 1})
props.AddPreset(
	"building",
	"door_bars_painted",
	"shop_door",
	{
		seed = 2,
		material = "metal_painted_green",
		material2 = "wood_varnished",
		bar_spacing = 0.09,
		age = 0.5,
	}
)
props.AddPreset(
	"building",
	"door_shutter",
	"shop_door",
	{
		seed = 3,
		style = "shutter",
		material = "shutter_metal",
		material2 = "shutter_metal",
	}
)
props.AddPreset(
	"building",
	"door_shutter_half",
	"shop_door",
	{
		seed = 4,
		style = "shutter",
		material = "shutter_metal",
		material2 = "shutter_metal",
		open = 0.6,
	}
)
props.AddPreset(
	"building",
	"door_scissor",
	"shop_door",
	{
		seed = 5,
		style = "scissor",
		material = "metal_rusty",
		material2 = "metal_rusty",
		age = 0.75,
	}
)
props.AddPreset(
	"building",
	"door_glass",
	"shop_door",
	{
		seed = 6,
		style = "glass",
		material = "aluminium_white",
		material2 = "glass_dark",
		material3 = "metal_polished",
	}
)

local function wall_body(surface)
	return {
		MotionType = "static",
		CollisionMargin = furniture.MARGIN,
		Friction = 0.6,
		SurfaceType = surface,
	}
end

function props.AddCorrugatedSheet(parts, name, material, age, width, surface)
	local corrugation = assert(props.corrugations[material], material .. " has no corrugated variant")
	local depth, wavelength, tile = corrugation.depth, corrugation.wavelength, corrugation.tile

	local function flat_surface(s, t)
		local x, y, z, across, along = surface(s, t)

		if corrugation.axis == 0 then return x, y, z, across / tile, along / tile end

		return x, y, z, along / tile, across / tile
	end

	local sheet, flat = MeshBuilder.New(), MeshBuilder.New()
	local e = 1e-4

	sheet:Patch(floor(width / wavelength * 4 + 0.5), 4, function(s, t)
		local x, y, z, u, v = flat_surface(s, t)
		local ax, ay, az = flat_surface(math.min(s + e, 1), t)
		local bx, by, bz = flat_surface(math.max(s - e, 0), t)
		local cx, cy, cz = flat_surface(s, math.min(t + e, 1))
		local dx, dy, dz = flat_surface(s, math.max(t - e, 0))
		ax, ay, az, cx, cy, cz = ax - bx, ay - by, az - bz, cx - dx, cy - dy, cz - dz
		local nx, ny, nz = ay * cz - az * cy, az * cx - ax * cz, ax * cy - ay * cx
		local h = sin((corrugation.axis == 0 and u or v) * tile / wavelength * pi * 2) * depth / math.sqrt(nx * nx + ny * ny + nz * nz)
		return x + nx * h, y + ny * h, z + nz * h, u, v
	end)

	flat:Patch(1, 1, flat_surface)

	for _, part in ipairs(parts) do
		part.mesh:SetLODKeep(true)
	end

	parts[#parts + 1] = {
		mesh = sheet:Build{name = name, static = true},
		material = props.GetMaterial(material, age),
	}
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for _, part in ipairs(parts) do
		local aabb = part.mesh:GetAABB()
		min_x, min_y, min_z = math.min(min_x, aabb.min_x), math.min(min_y, aabb.min_y), math.min(min_z, aabb.min_z)
		max_x, max_y, max_z = math.max(max_x, aabb.max_x), math.max(max_y, aabb.max_y), math.max(max_z, aabb.max_z)
	end

	local radius = math.sqrt((max_x - min_x) ^ 2 + (max_y - min_y) ^ 2 + (max_z - min_z) ^ 2) / 2
	parts[#parts + 1] = {
		mesh = flat:Build{
			name = name .. "_flat",
			static = true,
			lod_level = 1,
			lod_distance = 2 * depth * cluster_lod.REFERENCE_PIXELS_PER_RADIAN / radius,
		},
		material = props.GetMaterial(material .. "_corrugated", age),
	}
	return parts
end

local function collect(entries, name, age)
	local parts = {}

	for _, entry in ipairs(entries) do
		if not entry[1]:IsEmpty() then
			parts[#parts + 1] = {
				mesh = entry[1]:Build{name = name, static = true},
				material = props.GetMaterial(entry[2], age),
			}
		end
	end

	return parts
end

props.AddGenerator(
	"ac_unit",
	{
		category = "building",
		defaults = {
			age = 0,
			width = 0.78,
			tall = 0.54,
			deep = 0.26,
			gap = 0.06,
			fan = 0.2,
			material = "plastic_white",
			grille_material = "metal_steel",
			bracket_material = "metal_rusty",
			pipe_material = "rubber_black",
		},
		build = function(config)
			local body, grille, brackets, pipes = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local w, h, d, gap = config.width, config.tall, config.deep, config.gap
			local y0, front = 0.06, -(gap + d)
			body:Box(0, y0 + h / 2, -gap - d / 2, w, h, d, 0.015, 0.3)
			collision:Box(0, y0 + h / 2, -gap - d / 2, w, h, d)
			local fx, fy, r = -w * 0.14, y0 + h / 2, config.fan
			local first = grille:Lathe({{r + 0.01, 0}, {r + 0.01, 0.012}, {0, 0.004}}, 24, 0.3)
			grille:Transform(first, {1, 0, 0}, {0, 0, -1}, {0, 1, 0}, {fx, fy, front - 0.001})

			for ring = 0.05, r, 0.035 do
				local loop = {}

				for i = 0, 24 do
					local angle = i / 24 * pi * 2
					loop[#loop + 1] = {fx + cos(angle) * ring, fy + sin(angle) * ring, front - 0.014, 0.0025, 0, 0, 1}
				end

				grille:Tube(loop, {sides = 4, u_repeat = 1, v_length = 0.3})
			end

			for _, angle in ipairs{0, pi / 2} do
				pipe(
					grille,
					{fx - cos(angle) * r, fy - sin(angle) * r, front - 0.014},
					{fx + cos(angle) * r, fy + sin(angle) * r, front - 0.014},
					0.003,
					4
				)
			end

			for y = y0 + 0.08, y0 + h - 0.08, 0.035 do
				grille:Box(w * 0.3, y, front - 0.004, w * 0.28, 0.012, 0.008, 0.002, 0.3)
			end

			for _, side in ipairs{-1, 1} do
				local x = side * w * 0.36
				brackets:Box(x, 0.2, -0.015, 0.035, 0.4, 0.03, 0.003, 0.3)
				brackets:Box(x, y0 - 0.015, -(gap + d + 0.04) / 2, 0.035, 0.03, gap + d + 0.04, 0.003, 0.3)
				pipe(brackets, {x, 0.36, -0.03}, {x, y0 - 0.015, -(gap + d) * 0.8}, 0.01, 4)
				collision:Box(x, y0 / 2, -(gap + d + 0.04) / 2, 0.035, y0, gap + d + 0.04)
			end

			local px = w / 2 + 0.04
			pipes:Tube(
				{
					{w / 2 - 0.02, y0 + 0.1, -gap - d * 0.3, 0.012, 0, 0, 1},
					{px, y0 + 0.1, -gap - d * 0.3, 0.012, 0, 0, 1},
					{px, y0 + 0.14, -gap * 0.5, 0.012, 0, 0, 1},
					{px, y0 + 0.5, -0.015, 0.012, 0, 0, 1},
					{px, y0 + 1.2, -0.015, 0.012, 0, 0, 1},
				},
				{sides = 6, u_repeat = 1, v_length = 0.3}
			)
			local parts = collect(
				{
					{body, config.material},
					{grille, config.grille_material},
					{brackets, config.bracket_material},
					{pipes, config.pipe_material},
				},
				"props_ac_unit",
				config.age
			)
			parts.physics = collision:Build(wall_body("plastic"))
			return parts
		end,
	}
)
props.AddGenerator(
	"water_tank",
	{
		category = "building",
		defaults = {
			age = 0,
			style = "horizontal",
			radius = 0.45,
			length = 1.5,
			stand = 0.25,
			material = "metal_polished",
			stand_material = "metal_rusty",
		},
		build = function(config)
			local tank, stand = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local R, L = config.radius, config.length
			local profile = {
				{0, 0},
				{R * 0.55, 0.03},
				{R * 0.9, 0.1},
				{R, 0.18},
				{R, L - 0.18},
				{R * 0.9, L - 0.1},
				{R * 0.55, L - 0.03},
				{0, L},
			}

			if config.style == "horizontal" then
				local cy = config.stand + R
				local first = tank:Lathe(profile, 32, 1)
				tank:Transform(first, {0, 1, 0}, {1, 0, 0}, {0, 0, -1}, {-L / 2, cy, 0})

				for _, x in ipairs{-L / 3, L / 3} do
					local loop = {}

					for i = 0, 32 do
						local angle = i / 32 * pi * 2
						loop[#loop + 1] = {x, cy + cos(angle) * (R + 0.006), sin(angle) * (R + 0.006), 0.012, 0, 0, 1}
					end

					tank:Tube(loop, {sides = 4, u_repeat = 1, v_length = 0.5})
					stand:Box(x, config.stand - 0.02, 0, 0.05, 0.05, R * 1.6, 0.004, 0.5)

					for _, z in ipairs{-R * 0.75, R * 0.75} do
						stand:Box(x, (config.stand - 0.02) / 2, z, 0.05, config.stand - 0.02, 0.05, 0.004, 0.5)
					end
				end

				first = tank:Lathe({{0.04, 0}, {0.04, 0.12}, {0.06, 0.12}, {0.06, 0.18}, {0, 0.18}}, 12, 0.3)
				tank:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {L * 0.2, cy + R - 0.02, 0})
				pipe(stand, {-L * 0.3, cy - R + 0.02, 0}, {-L * 0.3, 0.05, 0}, 0.02, 8)
				collision:Box(0, cy, 0, L, R * 2, R * 2)
				collision:Box(0, config.stand / 2, 0, L * 0.7, config.stand, R * 1.6)
			else
				local first = tank:Lathe(
					{
						{0, 0},
						{R * 0.97, 0},
						{R, 0.04},
						{R, L - 0.08},
						{R * 0.7, L},
						{0.18, L + 0.04},
						{0.18, L + 0.1},
						{0, L + 0.11},
					},
					32,
					1
				)
				tank:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, config.stand, 0})

				for _, y in ipairs{L * 0.3, L * 0.7} do
					local loop = {}

					for i = 0, 32 do
						local angle = i / 32 * pi * 2
						loop[#loop + 1] = {
							cos(angle) * (
								R + 0.006
							),
							config.stand + y,
							sin(angle) * (
								R + 0.006
							),
							0.012,
							0,
							0,
							1,
						}
					end

					tank:Tube(loop, {sides = 4, u_repeat = 1, v_length = 0.5})
				end

				for i = 0, 3 do
					local angle = i / 4 * pi * 2 + pi / 4
					local x, z = cos(angle) * R * 0.75, sin(angle) * R * 0.75
					stand:Box(x, config.stand / 2, z, 0.05, config.stand, 0.05, 0.004, 0.5)
				end

				stand:Box(0, config.stand - 0.025, 0, R * 1.3, 0.05, 0.05, 0.004, 0.5)
				stand:Box(0, config.stand - 0.025, 0, 0.05, 0.05, R * 1.3, 0.004, 0.5)
				collision:Box(0, config.stand + (L + 0.11) / 2, 0, R * 2, L + 0.11, R * 2)
				collision:Box(0, config.stand / 2, 0, R * 1.5, config.stand, R * 1.5)
			end

			local parts = collect(
				{{tank, config.material}, {stand, config.stand_material}},
				"props_water_tank",
				config.age
			)
			parts.physics = collision:Build(wall_body("metal"))
			return parts
		end,
	}
)
props.AddGenerator(
	"awning",
	{
		category = "building",
		defaults = {
			age = 0,
			style = "canvas",
			width = 3.6,
			projection = 1.6,
			slope = 0.6,
			valance = 0.25,
			front = 2.5,
			stripe = 0.3,
			material = "canvas_red",
			material2 = "canvas_white",
			frame_material = "aluminium_white",
		},
		build = function(config, rng)
			local fabric, fabric2, frame = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local W, P, S = config.width, config.projection, config.slope
			local edge = config.style == "canvas" and config.valance or config.front
			local back = edge + S
			local hull = {}

			for _, x in ipairs{-W / 2, W / 2} do
				for _, p in ipairs{{back, 0}, {edge, -P}} do
					hull[#hull + 1] = {x, p[1], p[2]}
					hull[#hull + 1] = {x, p[1] - 0.03, p[2]}
				end

				if config.style == "canvas" then hull[#hull + 1] = {x, 0, -P} end
			end

			collision:Points(hull)

			if config.style == "canvas" then
				local count = math.max(1, floor(W / config.stripe + 0.5))
				local stripe = W / count
				local sag = rng:Range(0.02, 0.05)

				for i = 0, count - 1 do
					local mesh = i % 2 == 0 and fabric or fabric2
					local x0 = -W / 2 + i * stripe

					mesh:Patch(2, 8, function(s, t)
						local x = x0 + s * stripe
						return x,
						back + (edge - back) * t - sag * math.sin(pi * t),
						-P * t,
						x / 1.5,
						t * P / 1.5
					end)

					mesh:Patch(2, 3, function(s, t)
						local x = x0 + s * stripe
						local scallop = 0.05 * math.abs(sin((x + W / 2) / stripe * pi))
						return x, edge - (edge - scallop) * t, -P, x / 1.5, t * edge / 1.5
					end)
				end

				frame:Box(0, back + 0.07, -0.07, W + 0.06, 0.14, 0.14, 0.02, 0.5)
				pipe(frame, {-W / 2, edge, -P + 0.02}, {W / 2, edge, -P + 0.02}, 0.02, 8)

				for _, side in ipairs{-1, 1} do
					local x = side * (W / 2 - 0.15)
					pipe(frame, {x, back - 0.7, -0.01}, {x, edge + 0.01, -P + 0.03}, 0.015, 6)
					frame:Box(x, back - 0.7, -0.02, 0.08, 0.12, 0.04, 0.005, 0.5)
				end
			else
				local count = math.max(2, floor(W / 1.2) + 1)

				for i = 0, count - 1 do
					local x = -W / 2 + 0.05 + i * (W - 0.1) / (count - 1)
					pipe(frame, {x, back - 0.035, 0}, {x, edge - 0.035, -P}, 0.025, 4)
				end

				pipe(frame, {-W / 2, edge - 0.06, -P + 0.03}, {W / 2, edge - 0.06, -P + 0.03}, 0.03, 4)

				for _, side in ipairs{-1, 1} do
					local x = side * (W / 2 - 0.05)
					pipe(frame, {x, 0, -P + 0.03}, {x, edge - 0.05, -P + 0.03}, 0.03, 8)
					collision:Tube({x, 0, -P + 0.03}, {x, edge - 0.05, -P + 0.03}, 0.03)
				end
			end

			local parts = collect(
				{
					{fabric, config.material},
					{
						fabric2,
						config.style == "canvas" and
						config.material2 or
						config.material,
					},
					{frame, config.frame_material},
				},
				"props_awning",
				config.age
			)

			if config.style == "sheet" then
				props.AddCorrugatedSheet(
					parts,
					"props_awning_sheet",
					config.material,
					config.age,
					W,
					function(s, t)
						local x = (s - 0.5) * W
						return x,
						back + (edge - back) * t,
						-P * t - 0.05 * t,
						x,
						t * P
					end
				)
			end

			parts.physics = collision:Build(wall_body(config.style == "canvas" and "carpet" or "metal"))
			return parts
		end,
	}
)
props.AddPreset("building", "ac_unit", "ac_unit", {seed = 1})
props.AddPreset(
	"building",
	"ac_unit_old",
	"ac_unit",
	{seed = 2, age = 1, width = 0.7, tall = 0.5}
)
props.AddPreset("building", "water_tank", "water_tank", {seed = 1})
props.AddPreset(
	"building",
	"water_tank_upright",
	"water_tank",
	{seed = 2, style = "vertical", radius = 0.5, length = 1.3, age = 0.5}
)
props.AddPreset("building", "awning_red_stripes", "awning", {seed = 1})
props.AddPreset(
	"building",
	"awning_green_stripes",
	"awning",
	{seed = 2, material = "canvas_green", age = 0.5, width = 3}
)
props.AddPreset(
	"building",
	"awning_sheet_red",
	"awning",
	{
		seed = 3,
		style = "sheet",
		projection = 2.6,
		slope = 0.5,
		material = "metal_sheet_red",
		frame_material = "metal_rusty",
		age = 0.5,
	}
)
props.AddPreset(
	"building",
	"awning_sheet_blue",
	"awning",
	{
		seed = 4,
		style = "sheet",
		projection = 2.2,
		material = "metal_sheet_blue",
		frame_material = "metal_painted_green",
		age = 0.25,
	}
)
props.AddGenerator(
	"railing_segment",
	{
		category = "building",
		planar_card = function()
			return true
		end,
		defaults = {age = 0, kind = "bars", length = 1.1, material = "metal_polished"},
		build = function(config)
			local mesh = MeshBuilder.New()
			railings.Metal(mesh, config.kind, -config.length / 2, 0, config.length / 2, 0, 0)
			local collision = Collision.New()
			collision:Box(0, railings.HEIGHT / 2, 0, config.length, railings.HEIGHT, 0.06)
			return {
				{
					mesh = mesh:Build{name = "props_railing_segment", static = true},
					material = props.GetMaterial(config.material, config.age),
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
props.AddPreset("building", "railing_segment", "railing_segment", {})
props.AddGenerator(
	"louver_panel",
	{
		category = "building",
		hangs = true,
		planar_card = function()
			return true
		end,
		defaults = {
			age = 0,
			count = 20,
			spacing = 0.055,
			slat = 0.012,
			depth = 0.05,
			material = "wood_varnished",
		},
		build = function(config)
			local mesh = MeshBuilder.New()

			for i = 0, config.count - 1 do
				mesh:Box(0, i * config.spacing, 0, 1, config.slat, config.depth, 0.002, 0.5)
			end

			local height = (config.count - 1) * config.spacing + config.slat
			local collision = Collision.New()
			collision:Box(0, height / 2 - config.slat / 2, 0, 1, height, config.depth)
			return {
				{
					mesh = mesh:Build{name = "props_louver_panel", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "wood_furniture",
				},
			}
		end,
	}
)
props.AddPreset("building", "louver_panel", "louver_panel", {})
props.AddGenerator(
	"corrugated_sheet",
	{
		category = "building",
		defaults = {age = 0, width = 3, length = 4, rise = 0.25, material = "metal_sheet_zinc"},
		build = function(config)
			local W, L, rise = config.width, config.length, config.rise
			local depth = props.corrugations[config.material].depth
			local parts = props.AddCorrugatedSheet(
				{},
				"props_corrugated_sheet",
				config.material,
				config.age,
				W,
				function(s, t)
					local x, z = (s - 0.5) * W, (0.5 - t) * L
					return x, depth + t * rise, z, x, z
				end
			)
			local collision = Collision.New()
			collision:Box(0, depth + rise / 2, 0, W, rise + 2 * depth, L)
			parts.physics = collision:Build{
				MotionType = "static",
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				SurfaceType = "metal",
			}
			return parts
		end,
	}
)
props.AddPreset("building", "corrugated_sheet", "corrugated_sheet", {})
return building
