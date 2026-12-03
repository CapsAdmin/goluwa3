local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local building = import("lua/props/building.lua")
local floor = math.floor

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
				building.Pipe(lattice, {x, y0, 0.005}, {x + step, y1, 0.005}, 0.004, 4)
				building.Pipe(lattice, {x, y1, 0.035}, {x + step, y0, 0.035}, 0.004, 4)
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
		building.Pipe(handles, {x, kick + 0.6, -0.04}, {x, kick + 1.3, -0.04}, 0.012, 8)

		for _, y in ipairs{kick + 0.65, kick + 1.25} do
			building.Pipe(handles, {x, y, -0.04}, {x, y, 0.0}, 0.008, 6)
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
