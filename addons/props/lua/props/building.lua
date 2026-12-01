local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local building = {}
local sin, pi, floor = math.sin, math.pi, math.floor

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
	local curtain, trim = meshes.main, meshes.second
	local w, h = config.width, config.height
	local box = 0.3
	local open = config.open
	local bottom = (h - box) * open
	local pitch = config.rib

	curtain:Patch(floor((h - box - bottom) / pitch * 4), 1, function(v, u)
		local y = bottom + v * (h - box - bottom)
		local z = 0.008 * sin(y / pitch * pi * 2)
		return (u - 0.5) * (w - 0.08), y, z, (u - 0.5) * w / 0.5, y / 0.5
	end)

	trim:Box(0, bottom + 0.025, -0.01, w - 0.08, 0.05, 0.035, 0.004, 0.5)
	trim:Box(0, h - box / 2, -0.12, w + 0.04, box, 0.3, 0.01, 0.5)

	for _, side in ipairs{-1, 1} do
		trim:Box(side * (w / 2 - 0.025), (h - box) / 2, 0, 0.05, h - box, 0.08, 0.004, 0.5)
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
		defaults = {
			age = 0,
			style = "bars",
			width = 3.4,
			height = 2.9,
			leaves = 4,
			bar_spacing = 0.075,
			transom = 0.15,
			rib = 0.075,
			open = 0,
			material = "metal_polished",
			material2 = "wood_varnished",
			material3 = "metal_steel",
		},
		build = function(config)
			local meshes = {main = MeshBuilder.New(), second = MeshBuilder.New(), third = MeshBuilder.New()}
			STYLES[config.style](config, meshes)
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
props.AddGenerator(
	"tube_house",
	{
		category = "building",
		defaults = {
			age = 0,
			width = 4.2,
			depth = 12,
			floors = 4,
			ground = 4.2,
			opening = 2.9,
			floor_height = 3.3,
			plinth = 0.3,
			steps = 2,
			ramp = 1.1,
			pier = 0.3,
			wall = 0.2,
			balcony = 0.8,
			balconies = 0.7,
			railing = "bars",
			leaves = 3,
			louvers = 0.4,
			parapet = 0.9,
			roof = "flat",
			sign = true,
			material = "plaster_cream",
			trim_material = "plaster_white",
			frame_material = "wood_varnished",
			glass_material = "glass_dark",
			rail_material = "metal_polished",
			floor_material = "terrazzo_white",
			sign_material = "plastic_red",
			tile = 2,
		},
		build = function(config, rng)
			local walls, trim, frames, panes, rails, floor_mesh, sign = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local collision = Collision.New()
			local W, D, pier, tw, tile = config.width, config.depth, config.pier, config.wall, config.tile
			local G, fh, plinth = config.ground, config.floor_height, config.plinth
			local top = G + (config.floors - 1) * fh
			local inner = W - 2 * pier

			for _, side in ipairs{-1, 1} do
				walls:Box(side * (W / 2 - pier / 2), top / 2, D / 2, pier, top, D, 0.01, tile)
				collision:Box(side * (W / 2 - pier / 2), top / 2, D / 2, pier, top, D)
			end

			floor_mesh:Box(0, plinth / 2, D / 2, inner, plinth, D, 0, tile)
			collision:Box(0, plinth / 2, D / 2, inner, plinth, D)
			walls:Box(0, (config.opening + G) / 2, tw / 2, inner, G - config.opening, tw, 0.005, tile)
			walls:Box(0, G - 0.15, (D + tw) / 2, inner, 0.3, D - tw, 0, tile)
			walls:Box(0, (plinth + G) / 2, D - 0.15, inner, G - plinth, 0.3, 0, tile)
			collision:Box(0, (config.opening + G) / 2, D / 2, inner, G - config.opening, D)
			collision:Box(0, (plinth + G) / 2, D - 0.15, inner, G - plinth, 0.3)
			local step_h = plinth / config.steps
			local left, right = -inner / 2, inner / 2 - config.ramp

			for k = 1, config.steps do
				local z = -(config.steps - k + 0.5) * 0.3
				floor_mesh:Box((left + right) / 2, k * step_h / 2, z, right - left, k * step_h, 0.3, 0.004, tile)
				collision:Box((left + right) / 2, k * step_h / 2, z, right - left, k * step_h, 0.3)
			end

			if config.sign then
				local y0, y1 = config.opening + 0.06, G - 0.1
				sign:Box(0, (y0 + y1) / 2, -0.05, W - 0.1, y1 - y0, 0.1, 0.01, 1)
				collision:Box(0, (y0 + y1) / 2, -0.05, W - 0.1, y1 - y0, 0.1)
			end

			local function railing(y, z, width, depth)
				local height = 1
				local post = 0.04

				if config.railing == "wall" then
					walls:Box(0, y + height / 2, z, width, height, 0.1, 0.01, tile)
					trim:Box(0, y + height + 0.03, z, width + 0.04, 0.06, 0.16, 0.01, tile)

					for _, side in ipairs{-1, 1} do
						walls:Box(
							side * (width / 2 - 0.05),
							y + height / 2,
							z + depth / 2,
							0.1,
							height,
							depth,
							0.01,
							tile
						)
					end
				else
					pipe(rails, {-width / 2, y + height, z}, {width / 2, y + height, z}, 0.025, 8)
					rails:Box(0, y + 0.1, z, width, 0.03, 0.03, 0.003, 0.5)
					local count = floor(width / 0.11)

					for i = 0, count do
						local x = -width / 2 + 0.02 + i * (width - 0.04) / count
						local w = (i == 0 or i == count) and post or 0.016
						rails:Box(x, y + height / 2, z, w, height, w, 0.002, 0.5)
					end

					for _, side in ipairs{-1, 1} do
						local x = side * (width / 2 - 0.02)
						pipe(rails, {x, y + height, z}, {x, y + height, z + depth}, 0.02, 8)

						for i = 1, floor(depth / 0.11) do
							rails:Box(x, y + height / 2, z + i * 0.11, 0.016, height, 0.016, 0.002, 0.5)
						end
					end
				end

				collision:Box(0, y + height / 2, z, width, height, 0.06)
			end

			local function window(y0, sill, head, width, z, louvered)
				local x0 = -width / 2
				panes:Box(0, y0 + (sill + head) / 2, z + 0.03, width, head - sill, 0.02, 0, 1)
				local t = 0.06

				for _, y in ipairs{y0 + sill + t / 2, y0 + head - t / 2, y0 + head - 0.55} do
					frames:Box(0, y, z, width, t, 0.08, 0.005, 0.5)
				end

				local leaves = config.leaves

				for i = 0, leaves do
					frames:Box(
						x0 + t / 2 + i * (width - t) / leaves,
						y0 + (sill + head) / 2,
						z,
						t,
						head - sill,
						0.08,
						0.005,
						0.5
					)
				end

				if louvered then
					local leaf = (width - t) / leaves

					for i = 0, leaves - 1 do
						local x = x0 + t / 2 + (i + 0.5) * leaf

						for y = y0 + sill + t + 0.03, y0 + head - 0.55 - 0.05, 0.055 do
							frames:Box(x, y, z + 0.005, leaf - t, 0.012, 0.05, 0.002, 0.5)
						end
					end
				end
			end

			local floors = rng:Fork("floors")

			for k = 1, config.floors - 1 do
				local y0 = G + (k - 1) * fh
				local balcony = floors:Next() < config.balconies
				local margin = balcony and 0.25 or 0.5
				local sill = balcony and 0.15 or 0.9
				local head = 2.5
				walls:Box(0, y0 + sill / 2, tw / 2, inner, sill, tw, 0, tile)
				walls:Box(0, y0 + (head + fh) / 2, tw / 2, inner, fh - head, tw, 0, tile)

				for _, side in ipairs{-1, 1} do
					walls:Box(
						side * (inner / 2 - margin / 2),
						y0 + (sill + head) / 2,
						tw / 2,
						margin,
						head - sill,
						tw,
						0,
						tile
					)
				end

				window(y0, sill, head, inner - 2 * margin, tw * 0.6, floors:Next() < config.louvers)

				if balcony then
					local B = config.balcony
					walls:Box(0, y0 + 0.075, -B / 2, W, 0.15, B, 0.01, tile)
					trim:Box(0, y0 + 0.075, -B - 0.02, W + 0.04, 0.17, 0.04, 0.005, tile)
					collision:Box(0, y0 + 0.075, -B / 2, W, 0.15, B)
					railing(y0 + 0.15, -B + 0.05, W - 0.04, B - 0.05)
				else
					trim:Box(0, y0 + 0.08, -0.04, W, 0.16, 0.08, 0.01, tile)
					trim:Box(0, y0 + sill - 0.03, -0.05, inner - 2 * margin + 0.16, 0.06, 0.1, 0.005, tile)
				end
			end

			walls:Box(0, (G + top) / 2, (D + tw) / 2, inner, top - G, D - tw, 0, tile)
			collision:Box(0, (G + top) / 2, D / 2, inner, top - G, D)
			local par = config.parapet

			if config.roof == "setback" then
				local back = 2.6
				walls:Box(0, top + fh / 2, (back + D) / 2, W, fh, D - back, 0.01, tile)
				walls:Box(
					0,
					top + fh + 0.08,
					(back + D) / 2 - 0.3,
					W + 0.1,
					0.16,
					D - back + 0.6,
					0.01,
					tile
				)
				panes:Box(0, top + 1.25, back - 0.01, inner - 0.8, 2.2, 0.02, 0, 1)
				frames:Box(0, top + 2.38, back - 0.03, inner - 0.7, 0.06, 0.06, 0.005, 0.5)
				collision:Box(0, top + fh / 2, (back + D) / 2, W, fh, D - back)
				railing(top, 0.05, W - 0.04, back - 0.1)
			else
				walls:Box(0, top + par / 2, 0.075, W, par, 0.15, 0.01, tile)
				trim:Box(0, top + par + 0.03, 0.06, W + 0.06, 0.06, 0.2, 0.01, tile)

				for _, side in ipairs{-1, 1} do
					walls:Box(side * (W / 2 - 0.075), top + par / 2, D / 2, 0.15, par, D, 0.01, tile)
				end

				walls:Box(0, top + par / 2, D - 0.075, W, par, 0.15, 0.01, tile)
				collision:Box(0, top + par / 2, 0.075, W, par, 0.15)
				walls:Box(-W / 2 + 1.4, top + 1.3, D - 2.5, 2.2, 2.6, 3, 0.01, tile)

				if config.roof == "gable" then
					local rise = W * 0.3
					local outer = {{-W / 2 - 0.05, 0}, {W / 2 + 0.05, 0}, {0, rise}}
					local hole = {{-W / 2 + 0.35, 0.12}, {W / 2 - 0.35, 0.12}, {0, rise - 0.22}}

					trim:Slab(
						{outer, hole},
						0.12,
						function(u, v, w)
							return u, top + par + v, w - 0.06
						end,
						tile
					)

					walls:Slab({hole}, 0.2, function(u, v, w)
						return u, top + par + v, w
					end, tile)
				end
			end

			local parts = {}

			for _, entry in ipairs{
				{walls, config.material},
				{trim, config.trim_material},
				{frames, config.frame_material},
				{panes, config.glass_material},
				{rails, config.rail_material},
				{floor_mesh, config.floor_material},
				{sign, config.sign_material},
			} do
				if not entry[1]:IsEmpty() then
					parts[#parts + 1] = {
						mesh = entry[1]:Build{name = "props_tube_house", static = true},
						material = props.GetMaterial(entry[2], config.age),
					}
				end
			end

			parts.physics = collision:Build{
				MotionType = "static",
				CollisionMargin = furniture.MARGIN,
				Friction = 0.8,
				SurfaceType = "concrete",
			}
			return parts
		end,
	}
)
props.AddPreset("building", "house_cream", "tube_house", {seed = 1})
props.AddPreset(
	"building",
	"house_yellow_gable",
	"tube_house",
	{
		seed = 2,
		material = "plaster_yellow",
		roof = "gable",
		floors = 4,
		railing = "wall",
		sign = false,
		ramp = 0,
	}
)
props.AddPreset(
	"building",
	"house_grey_setback",
	"tube_house",
	{
		seed = 3,
		material = "plaster_grey",
		roof = "setback",
		floors = 5,
		frame_material = "aluminium_white",
		sign_material = "plastic_blue",
		age = 0.5,
	}
)

return building
