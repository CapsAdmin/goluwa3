local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local signs = import("lua/props/signs.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
local WHITE = {0.97, 0.97, 0.95}

local function graphic(layers, kind, x, y, r, color)
	if kind == "cup" then
		layers[#layers + 1] = {
			shape = "line",
			points = {x + r * 0.1, y + r * 0.5, x + r * 0.45, y + r * 1.25},
			width = r * 0.08,
			color = WHITE,
		}
		layers[#layers + 1] = {
			shape = "polygon",
			x = x,
			y = y,
			points = {-r * 0.55, r * 0.55, r * 0.55, r * 0.55, r * 0.4, -r * 0.9, -r * 0.4, -r * 0.9},
			color = {0.9, 0.95, 0.95},
		}
		layers[#layers + 1] = {
			shape = "polygon",
			x = x,
			y = y,
			points = {-r * 0.5, r * 0.3, r * 0.5, r * 0.3, r * 0.38, -r * 0.84, -r * 0.38, -r * 0.84},
			color = color,
		}
		layers[#layers + 1] = {
			shape = "circle",
			x = x + r * 0.5,
			y = y + r * 0.5,
			radius = r * 0.28,
			color = {0.55, 0.8, 0.2},
		}
		layers[#layers + 1] = {
			shape = "circle",
			x = x + r * 0.5,
			y = y + r * 0.5,
			radius = r * 0.2,
			color = {0.85, 0.95, 0.5},
		}
	else
		layers[#layers + 1] = {shape = "circle", x = x, y = y, radius = r, color = WHITE}
		layers[#layers + 1] = {
			shape = "ring",
			x = x,
			y = y,
			radius = r * 0.82,
			width = r * 0.04,
			color = {0.85, 0.85, 0.82},
		}

		for k = 0, 5 do
			local angle = k / 6 * pi * 2 + 0.4
			local d = k == 0 and 0 or r * 0.38
			layers[#layers + 1] = {
				shape = "circle",
				x = x + cos(angle) * d,
				y = y + sin(angle) * d,
				radius = r * (0.26 - k * 0.012),
				color = {color[1] * (0.85 + k * 0.04), color[2] * (0.85 + k * 0.04), color[3]},
			}
		end
	end
end

local function panel(width, height, menu, font, side)
	local layers = {}
	local band = height * 0.16
	layers[#layers + 1] = {
		shape = "rect",
		x = 0,
		y = -height / 2 + band / 2,
		w = width,
		h = band,
		color = menu.accent,
	}

	if side then
		local r = math.min(width * 0.28, height * 0.14)
		local item = menu.items[1]
		graphic(layers, item.graphic, 0, height / 2 - r * 1.3, r, item.color)
		local lines = height - band - r * 2.8
		local size = math.min(lines / (#menu.items * 1.8), width * 0.12)

		for i, entry in ipairs(menu.items) do
			layers[#layers + 1] = {
				text = entry.text,
				x = 0,
				y = height / 2 - r * 2.7 - size * 1.8 * (i - 0.5),
				size = size,
				fit = width * 0.85,
				color = menu.ink,
				font = font,
			}
		end
	else
		layers[#layers + 1] = {
			text = menu.phone,
			x = 0,
			y = -height / 2 + band / 2,
			size = band * 0.4,
			fit = width * 0.9,
			color = WHITE,
			font = font,
		}
		local title_size = math.min(height * 0.17, width * 0.13)
		layers[#layers + 1] = {
			text = menu.title,
			x = 0,
			y = height / 2 - height * 0.17,
			size = title_size,
			fit = width * 0.9,
			color = menu.ink,
			outline = {width = title_size * 0.06, color = menu.outline},
			font = font,
		}
		local count = math.min(#menu.items, 3)
		local room = height - band - height * 0.3
		local r = math.min(room * 0.3, width / (count * 2.8))
		local label = math.min(room * 0.11, width / count * 0.12)

		for i = 1, count do
			local item = menu.items[i]
			local x = (i - (count + 1) / 2) * width / count
			local y = -height / 2 + band + room * 0.55
			graphic(layers, item.graphic, x, y, r, item.color)
			layers[#layers + 1] = {
				text = item.text,
				x = x,
				y = y - r - label * 0.9,
				size = label,
				fit = width / count * 0.9,
				color = menu.ink,
				font = font,
			}
		end
	end

	return {
		shape = "rect",
		size = {width, height},
		color = menu.background,
		layers = layers,
		density = 512,
	}
end

props.AddGenerator(
	"food_stall",
	{
		category = "street",
		defaults = {
			age = 0,
			width = 1.1,
			depth = 0.55,
			counter = 0.85,
			base = "cabinet",
			case = 0,
			case_height = 0.32,
			header = 0,
			roof = "none",
			roof_height = 2.1,
			wheel = 0.05,
			menu = {
				title = "TRÀ CHANH",
				items = {
					{text = "TRÀ TẮC", graphic = "cup", color = {0.9, 0.5, 0.1}},
					{text = "NƯỚC MÍA", graphic = "cup", color = {0.85, 0.8, 0.45}},
				},
				phone = "SHIP HÀNG: 0912.345.678",
				background = {0.98, 0.9, 0.2},
				accent = {0.1, 0.55, 0.2},
				ink = {0.8, 0.08, 0.06},
				outline = {1, 1, 1},
			},
			font = false,
			steel_material = "metal_polished",
			frame_material = "aluminium_white",
			glass_material = "glass_clear",
			roof_material = "metal_sheet_blue",
			wheel_material = "rubber_black",
			mass = 40,
			tile = 0.25,
		},
		build = function(config)
			local builders, order = {}, {}

			local function part(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local collision = Collision.New()
			local steel, frame = part(config.steel_material), part(config.frame_material)
			local w, d, top, tile = config.width, config.depth, config.counter, config.tile
			local hx, hz = w / 2, d / 2
			local r = config.wheel
			local floor = r * 2 + 0.025
			local wheels = part(config.wheel_material)

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					local x, z = sx * (hx - 0.07), sz * (hz - 0.07)
					local first = wheels.vertex_count
					wheels:Lathe({{r * 0.6, -0.015}, {r, -0.012}, {r, 0.012}, {r * 0.6, 0.015}}, 16, tile)
					wheels:Transform(first, {0, 1, 0}, {1, 0, 0}, {0, 0, -1}, {x, r, z})
					steel:Box(
						x,
						(r * 0.2 + 0.01 + floor - 0.014) / 2,
						z,
						0.04,
						floor - 0.024 - r * 0.2,
						0.012,
						0.002,
						tile
					)
					steel:Box(x, floor - 0.007, z, 0.06, 0.016, 0.06, 0.002, tile)
					collision:Box(x, (floor) / 2, z, 0.05, floor, 0.05)
				end
			end

			local font = config.font or nil
			local menu = config.menu
			local post = 0.025

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					steel:Box(
						sx * (hx - post / 2),
						(floor + top) / 2,
						sz * (hz - post / 2),
						post,
						top - floor,
						post,
						0.003,
						tile
					)
				end
			end

			steel:Box(0, floor + 0.01, 0, w, 0.02, d, 0.004, tile)
			steel:Box(0, top - 0.01, 0, w + 0.04, 0.02, d + 0.04, 0.006, tile)
			local print_top = top - 0.03
			local print_bottom = config.base == "cabinet" and floor + 0.03 or floor + (top - floor) * 0.3

			if config.base == "frame" then
				steel:Box(0, floor + (top - floor) * 0.22, 0, w - post, 0.015, d - post, 0.003, tile)
			else
				frame:Box(
					0,
					(print_bottom + print_top) / 2,
					hz - 0.004,
					w - post * 2,
					print_top - print_bottom,
					0.006,
					0.002,
					tile
				)
			end

			local height = print_top - print_bottom
			local faces = {
				{
					w - post * 2,
					function(u, v, t)
						return hx - post - u * (w - post * 2), print_top - v * height, -hz - t
					end,
					false,
				},
				{
					d - post * 2,
					function(u, v, t)
						return hx + t, print_top - v * height, hz - post - u * (d - post * 2)
					end,
					true,
				},
				{
					d - post * 2,
					function(u, v, t)
						return -hx - t, print_top - v * height, -hz + post + u * (d - post * 2)
					end,
					true,
				},
			}

			for _, face in ipairs(faces) do
				local material = signs.Material(panel(face[1], height, menu, font, face[3]))
				local id = tostring(material)

				if not builders[id] then
					builders[id] = MeshBuilder.New()
					order[#order + 1] = id
					builders[id].material = material
				end

				builders[id]:Slab(
					{{{0, 0}, {1, 0}, {1, 1}, {0, 1}}},
					0.002,
					function(u, v, t)
						return face[2](u, v, t - 0.004)
					end,
					1
				)
			end

			collision:Box(0, (floor + top) / 2, 0, w, top - floor, d)

			if config.case > 0 then
				local glass = part(config.glass_material)
				local case_top = top + config.case * config.case_height
				local inset = 0.03
				local cx, cz = hx - inset, hz - inset

				for _, sx in ipairs{-1, 1} do
					for _, sz in ipairs{-1, 1} do
						frame:Box(
							sx * (cx - 0.01),
							(top + case_top) / 2,
							sz * (cz - 0.01),
							0.02,
							case_top - top,
							0.02,
							0.002,
							tile
						)
					end
				end

				for tier = 0, config.case do
					local y = top + tier * config.case_height
					frame:Box(0, y + 0.01, -cz + 0.01, cx * 2, 0.02, 0.02, 0.002, tile)
					frame:Box(0, y + 0.01, cz - 0.01, cx * 2, 0.02, 0.02, 0.002, tile)
					frame:Box(-cx + 0.01, y + 0.01, 0, 0.02, 0.02, cz * 2, 0.002, tile)
					frame:Box(cx - 0.01, y + 0.01, 0, 0.02, 0.02, cz * 2, 0.002, tile)

					if tier > 0 and tier < config.case then
						glass:Box(0, y + 0.01, 0, cx * 2 - 0.04, 0.006, cz * 2 - 0.04, 0, tile)
					end

					if tier < config.case then
						local mid = y + config.case_height / 2 + 0.01
						local span = config.case_height - 0.02
						glass:Box(0, mid, -cz + 0.01, cx * 2 - 0.04, span, 0.004, 0, tile)
						glass:Box(0, mid, cz - 0.01, cx * 2 - 0.04, span, 0.004, 0, tile)
						glass:Box(-cx + 0.01, mid, 0, 0.004, span, cz * 2 - 0.04, 0, tile)
						glass:Box(cx - 0.01, mid, 0, 0.004, span, cz * 2 - 0.04, 0, tile)
					end
				end

				if config.header > 0 then
					local band = config.header
					local bottom = case_top + 0.01
					local sides = {
						{
							cx * 2,
							function(u, v, t)
								return cx - u * cx * 2, bottom + band - v * band, -cz - t
							end,
						},
						{
							cz * 2,
							function(u, v, t)
								return cx + t, bottom + band - v * band, cz - u * cz * 2
							end,
						},
						{
							cz * 2,
							function(u, v, t)
								return -cx - t, bottom + band - v * band, -cz + u * cz * 2
							end,
						},
					}

					for _, side in ipairs(sides) do
						local material = signs.Material{
							shape = "rect",
							size = {side[1], band},
							color = menu.background,
							density = 512,
							layers = {
								{
									text = menu.title,
									size = band * 0.5,
									fit = side[1] * 0.9,
									color = menu.ink,
									outline = {width = band * 0.03, color = menu.outline},
									font = font,
								},
							},
						}
						local id = tostring(material)
						builders[id] = MeshBuilder.New()
						builders[id].material = material
						order[#order + 1] = id

						builders[id]:Slab(
							{{{0, 0}, {1, 0}, {1, 1}, {0, 1}}},
							0.004,
							function(u, v, t)
								return side[2](u, v, t - 0.001)
							end,
							1
						)
					end

					frame:Box(0, bottom + band / 2, cz, cx * 2, band, 0.004, 0.001, tile)
					case_top = bottom + band - 0.011
				end

				frame:Box(0, case_top + 0.015, 0, cx * 2 + 0.01, 0.01, cz * 2 + 0.01, 0.002, tile)
				collision:Box(0, (top + case_top) / 2, 0, cx * 2, case_top - top, cz * 2)

				if config.roof == "visor" then
					local material = signs.Material{
						shape = "rect",
						size = {w * 0.9, 0.22},
						color = menu.accent,
						density = 512,
						layers = {{text = menu.title, size = 0.09, fit = w * 0.8, color = WHITE, font = font}},
					}
					local id = tostring(material)
					builders[id] = MeshBuilder.New()
					builders[id].material = material
					order[#order + 1] = id
					local lean = math.rad(25)

					builders[id]:Slab(
						{{{0, 0}, {1, 0}, {1, 1}, {0, 1}}},
						0.004,
						function(u, v, t)
							local along = (1 - v) * 0.22
							return w * 0.45 - u * w * 0.9,
							case_top + 0.02 + along * cos(lean),
							-cz + 0.04 - along * sin(lean) - t
						end,
						1
					)
				end
			end

			local roof_width, roof_surface

			if config.roof == "sheet" then
				local high, low = config.roof_height, config.roof_height - 0.18

				for _, sx in ipairs{-1, 1} do
					for _, sz in ipairs{-1, 1} do
						local y = sz < 0 and low or high
						steel:Tube(
							{
								{
									sx * (
										hx - 0.03
									),
									top,
									sz * (
										hz - 0.03
									),
									0.013,
								},
								{
									sx * (
										hx - 0.03
									),
									y,
									sz * (
										hz - 0.03
									),
									0.013,
								},
							},
							{sides = 10, v_length = tile}
						)
						collision:Tube(
							{sx * (hx - 0.03), top, sz * (hz - 0.03)},
							{sx * (hx - 0.03), y, sz * (hz - 0.03)},
							0.013
						)
					end
				end

				local over = 0.18
				local rw, rd = w + over * 2, d + over * 2
				roof_width = rw

				function roof_surface(a, b)
					local x = (a - 0.5) * rw
					local z = (0.5 - b) * rd
					local y = low + (high - low) * (z + rd / 2) / rd + 0.012
					return x, y, z, x, z
				end

				collision:Box(0, (high + low) / 2 + 0.01, 0, rw, high - low + 0.02, rd)
			end

			local parts = {}

			for _, id in ipairs(order) do
				local builder = builders[id]

				if not builder:IsEmpty() then
					parts[#parts + 1] = {
						mesh = builder:Build{name = "props_food_stall", static = true},
						material = builder.material or props.GetMaterial(id, config.age),
					}
				end
			end

			if roof_surface then
				props.AddCorrugatedSheet(
					parts,
					"props_food_stall_roof",
					config.roof_material,
					config.age,
					roof_width,
					roof_surface
				)
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.7,
				Restitution = 0.1,
				SurfaceType = "metal",
			}
			return parts
		end,
	}
)
props.AddPreset(
	"street",
	"stall_tra_chanh",
	"food_stall",
	{seed = 1, base = "frame", width = 1.0, depth = 0.5, counter = 0.8}
)
props.AddPreset(
	"street",
	"stall_banh_mi",
	"food_stall",
	{
		seed = 2,
		case = 2,
		case_height = 0.3,
		header = 0.1,
		width = 0.8,
		depth = 0.5,
		counter = 0.9,
		menu = {
			title = "BÁNH MÌ PATE HÀ NỘI",
			items = {
				{text = "BÁNH MÌ PATE", graphic = "plate", color = {0.8, 0.55, 0.25}},
				{text = "XÔI THỊT", graphic = "plate", color = {0.95, 0.9, 0.75}},
				{text = "XÔI RUỐC", graphic = "plate", color = {0.85, 0.6, 0.3}},
			},
			phone = "NHẬN SHIP HÀNG: 0965.133.396",
			background = {0.97, 0.55, 0.12},
			accent = {0.85, 0.2, 0.08},
			ink = {0.95, 0.98, 0.95},
			outline = {0.6, 0.15, 0.05},
		},
	}
)
props.AddPreset(
	"street",
	"stall_ga_ran",
	"food_stall",
	{
		seed = 4,
		case = 1,
		roof = "visor",
		width = 1,
		depth = 0.55,
		menu = {
			title = "GÀ RÁN",
			items = {
				{text = "GÀ RÁN", graphic = "plate", color = {0.85, 0.55, 0.15}},
				{text = "KHOAI TÂY CHIÊN", graphic = "plate", color = {0.98, 0.85, 0.3}},
			},
			phone = "SHIP HÀNG: 0984.396.329",
			background = {0.07, 0.07, 0.08},
			accent = {0.85, 0.1, 0.08},
			ink = {0.99, 0.85, 0.2},
			outline = {0.07, 0.07, 0.08},
		},
	}
)
props.AddPreset(
	"street",
	"stall_an_vat",
	"food_stall",
	{
		seed = 3,
		roof = "sheet",
		width = 1.4,
		depth = 0.7,
		counter = 0.9,
		menu = {
			title = "ĐỒ ĂN VẶT",
			items = {
				{text = "XIÊN NƯỚNG", graphic = "plate", color = {0.7, 0.35, 0.15}},
				{text = "NEM CHUA RÁN", graphic = "plate", color = {0.9, 0.55, 0.25}},
				{text = "MỲ CAY", graphic = "plate", color = {0.9, 0.25, 0.1}},
			},
			phone = "SHIP HÀNG: 0904.123.456",
			background = {0.82, 0.1, 0.08},
			accent = {0.98, 0.85, 0.15},
			ink = {0.99, 0.95, 0.85},
			outline = {0.5, 0.05, 0.03},
		},
	}
)
return {}
