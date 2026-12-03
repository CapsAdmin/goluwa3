local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local railings = import("lua/props/house/railings.lua")
local windows = import("lua/props/house/windows.lua")
local roofs = import("lua/props/house/roofs.lua")
local sin, cos, pi, floor = math.sin, math.cos, math.pi, math.floor
-- the solid core of the upper floors starts this far behind the street front, so loggias and windows have room in front of it
local CORE = 1.3
local STYLES = {
	plain = {window = "grid", railing = "bars", loggias = 0.15},
	french = {
		window = "french",
		railing = "baluster",
		surrounds = true,
		pilasters = true,
		cornices = true,
		loggias = 0.35,
	},
	glass = {window = "sliding", railing = "glass", curtain = true, loggias = 0},
	old = {window = "grid", railing = "screen", eaves = true, loggias = 0.1},
	iron = {
		window = "french",
		railing = "iron",
		surrounds = true,
		shutters = true,
		cornices = true,
		loggias = 0.25,
	},
}
props.AddGenerator(
	"tube_house",
	{
		category = "building",
		defaults = {
			age = 0,
			style = "plain",
			width = 4.2,
			depth = 12,
			floors = 4,
			ground = 4.2,
			opening = 2.9,
			floor_height = 3.3,
			overhang = 0,
			plinth = 0.3,
			steps = 2,
			ramp = 1.1,
			pier = 0.3,
			wall = 0.2,
			balcony = 0.8,
			balconies = 0.7,
			window = false,
			railing = false,
			leaves = 3,
			louvers = 0.4,
			parapet = 0.9,
			roof = "flat",
			sign = true,
			material = "plaster_cream",
			trim_material = "plaster_white",
			frame_material = "wood_varnished",
			alu_material = "aluminium_white",
			glass_material = "glass_dark",
			curtain_material = "glass_curtain",
			rail_material = "metal_polished",
			iron_material = "metal_iron_black",
			tile_material = "roof_tiles_red",
			sheet_material = "metal_sheet_zinc",
			floor_material = "terrazzo_white",
			sign_material = "plastic_red",
			tile = 2,
		},
		build = function(config, rng)
			local style = assert(STYLES[config.style], "unknown house style " .. tostring(config.style))
			local materials = {
				walls = config.material,
				trim = config.trim_material,
				frames = config.frame_material,
				alu = config.alu_material,
				panes = config.glass_material,
				curtain = config.curtain_material,
				rails = config.rail_material,
				iron = config.iron_material,
				tiles = config.tile_material,
				sheet = config.sheet_material,
				floor = config.floor_material,
				sign = config.sign_material,
			}
			local order = {
				"walls",
				"trim",
				"frames",
				"alu",
				"panes",
				"curtain",
				"rails",
				"iron",
				"tiles",
				"sheet",
				"floor",
				"sign",
			}
			local m = {}

			for _, name in ipairs(order) do
				m[name] = MeshBuilder.New()
			end

			local W, D, pier, tw, tile = config.width, config.depth, config.pier, config.wall, config.tile
			local G, fh, plinth = config.ground, config.floor_height, config.plinth
			local top = G + (config.floors - 1) * fh
			local inner = W - 2 * pier
			local zf = -config.overhang
			local h = {
				config = config,
				rng = rng,
				m = m,
				collision = Collision.New(),
				W = W,
				D = D,
				pier = pier,
				tw = tw,
				inner = inner,
				G = G,
				fh = fh,
				top = top,
				zf = zf,
				railing = config.railing or style.railing,
			}
			local collision = h.collision
			local anchors = {ledges = {}, lights = {}, pipes = {}, railings = {}, louvers = {}, sheets = {}}
			h.anchors = anchors

			for _, side in ipairs{-1, 1} do
				m.walls:Box(side * (W / 2 - pier / 2), top / 2, D / 2, pier, top, D, 0.01, tile)
				collision:Box(side * (W / 2 - pier / 2), top / 2, D / 2, pier, top, D)

				if zf < 0 then
					m.walls:Box(side * (W / 2 - pier / 2), (G + top) / 2, zf / 2, pier, top - G, -zf, 0.01, tile)
					collision:Box(side * (W / 2 - pier / 2), (G + top) / 2, zf / 2, pier, top - G, -zf)
				end
			end

			if zf < 0 then
				m.walls:Box(0, G - 0.12, zf / 2, W, 0.24, -zf, 0.01, tile)
				m.trim:Box(0, G - 0.12, zf - 0.02, W + 0.04, 0.26, 0.04, 0.005, tile)
				collision:Box(0, G - 0.12, zf / 2, W, 0.24, -zf)
			end

			m.floor:Box(0, plinth / 2, D / 2, inner, plinth, D, 0, tile)
			collision:Box(0, plinth / 2, D / 2, inner, plinth, D)
			m.walls:Box(0, (config.opening + G) / 2, tw / 2, inner, G - config.opening, tw, 0.005, tile)
			m.walls:Box(0, G - 0.15, (D + tw) / 2, inner, 0.3, D - tw, 0, tile)
			m.walls:Box(0, (plinth + G) / 2, D - 0.15, inner, G - plinth, 0.3, 0, tile)
			collision:Box(0, (config.opening + G) / 2, D / 2, inner, G - config.opening, D)
			collision:Box(0, (plinth + G) / 2, D - 0.15, inner, G - plinth, 0.3)
			local step_h = plinth / config.steps
			local left, right = -inner / 2, inner / 2 - config.ramp

			for k = 1, config.steps do
				local z = -(config.steps - k + 0.5) * 0.3
				m.floor:Box((left + right) / 2, k * step_h / 2, z, right - left, k * step_h, 0.3, 0.004, tile)
				collision:Box((left + right) / 2, k * step_h / 2, z, right - left, k * step_h, 0.3)
			end

			local y0, y1 = config.opening + 0.06, G - 0.1
			anchors.sign = {y0 = y0, y1 = y1, width = W - 0.1, z = -0.1}

			if config.sign then
				m.sign:Box(0, (y0 + y1) / 2, -0.05, W - 0.1, y1 - y0, 0.1, 0.01, 1)
				collision:Box(0, (y0 + y1) / 2, -0.05, W - 0.1, y1 - y0, 0.1)
			end

			m.walls:Box(0, (G + top) / 2, (CORE + D) / 2, inner, top - G, D - CORE, 0, tile)
			collision:Box(0, (G + top) / 2, (zf + D) / 2, inner, top - G, D - zf)

			if style.curtain then
				m.curtain:Box(0, (G + top) / 2, zf + 0.05, inner, top - G, 0.03, 0, 1)
				m.walls:Box(
					0,
					(G + top) / 2,
					(zf + 0.07 + CORE) / 2,
					inner,
					top - G,
					CORE - zf - 0.07,
					0,
					tile
				)
				local columns = math.max(2, floor(inner / 1.1 + 0.5))

				for i = 0, columns do
					m.alu:Box(
						-inner / 2 + i * inner / columns,
						(G + top) / 2,
						zf + 0.02,
						0.06,
						top - G,
						0.06,
						0.004,
						0.5
					)
				end

				for k = 0, config.floors - 1 do
					local y = G + k * fh

					for _, offset in ipairs{0, 1.05} do
						if y + offset < top then
							m.alu:Box(0, y + offset, zf + 0.02, inner, offset == 0 and 0.12 or 0.05, 0.06, 0.004, 0.5)
						end
					end
				end
			end

			local floors = rng:Fork("floors")
			local first_bay

			for k = 1, config.floors - 1 do
				local fy = G + (k - 1) * fh
				local bay = "window"
				local roll = floors:Next()

				if style.curtain then
					bay = "curtain"
				elseif roll < style.loggias then
					bay = "loggia"
				elseif floors:Next() < config.balconies then
					bay = "balcony"
				end

				first_bay = first_bay or bay
				local louvered = floors:Next() < config.louvers
				local kind = config.window or style.window

				if bay ~= "curtain" then
					local B = config.balcony
					local zw = bay == "loggia" and zf + B or zf
					local open = bay ~= "window" or kind == "french"
					local margin = open and 0.25 or 0.5

					if style.shutters or style.surrounds then margin = math.max(margin, 0.45) end

					local sill = open and 0.15 or 0.9
					local head = kind == "french" and 2.6 or 2.5
					local width = inner - 2 * margin

					if style.shutters then width = math.min(width, inner * 0.45) end

					local side_margin = (inner - width) / 2
					m.walls:Box(0, fy + sill / 2, zw + tw / 2, inner, sill, tw, 0, tile)
					m.walls:Box(0, fy + (head + fh) / 2, zw + tw / 2, inner, fh - head, tw, 0, tile)

					for _, side in ipairs{-1, 1} do
						m.walls:Box(
							side * (inner / 2 - side_margin / 2),
							fy + (sill + head) / 2,
							zw + tw / 2,
							side_margin,
							head - sill,
							tw,
							0,
							tile
						)
					end

					if zw + tw < CORE then
						m.walls:Box(0, fy + fh / 2, (zw + tw + CORE) / 2, inner, fh, CORE - zw - tw, 0, tile)
					end

					windows.Add(h, kind, fy, sill, head, width, zw + tw * 0.6, louvered)

					if style.surrounds then
						windows.Surround(h, fy, sill, head, width, zw, style.shutters)
					end

					if bay == "balcony" then
						m.walls:Box(0, fy + 0.075, zf - B / 2, W, 0.15, B, 0.01, tile)
						m.trim:Box(0, fy + 0.075, zf - B - 0.02, W + 0.04, 0.17, 0.04, 0.005, tile)
						collision:Box(0, fy + 0.075, zf - B / 2, W, 0.15, B)
						railings.Add(h, h.railing, fy + 0.15, zf - B + 0.05, W - 0.04, B - 0.05)
						anchors.ledges[#anchors.ledges + 1] = {floors:Sign() * (inner / 2 - 0.55), fy + 0.15, zf, k, "balcony"}
					elseif bay == "loggia" then
						m.walls:Box(0, fy + 0.075, (zf + zw) / 2, inner, 0.15, zw - zf, 0, tile)
						m.walls:Box(0, fy + fh - 0.12, (zf + zw) / 2, inner, 0.24, zw - zf, 0, tile)
						railings.Add(h, h.railing, fy + 0.15, zf + 0.05, inner, 0)
						anchors.ledges[#anchors.ledges + 1] = {floors:Sign() * (inner / 2 - 0.55), fy + 0.15, zw, k, "loggia"}
					else
						m.trim:Box(0, fy + 0.08, zf - 0.04, W, 0.16, 0.08, 0.01, tile)

						if not style.surrounds then
							m.trim:Box(0, fy + sill - 0.03, zf - 0.05, width + 0.16, 0.06, 0.1, 0.005, tile)
						end

						anchors.ledges[#anchors.ledges + 1] = {floors:Sign() * (inner / 2 - 0.45), fy + 0.35, zf, k, "wall"}
					end

					if style.eaves and floors:Next() < 0.75 then
						local reach = (bay == "balcony" and B or 0) + 0.55
						local ey = fy + fh - 0.05

						m.tiles:Slab(
							{{{-W / 2 - 0.08, 0}, {W / 2 + 0.08, 0}, {W / 2 + 0.08, 1}, {-W / 2 - 0.08, 1}}},
							0.04,
							function(u, v, w)
								return u, ey - v * reach * 0.45 + w, zf - v * reach
							end,
							1.5
						)

						m.walls:Box(0, ey + 0.02, zf - 0.05, W + 0.16, 0.08, 0.12, 0.005, tile)
					end
				else
					anchors.ledges[#anchors.ledges + 1] = {floors:Sign() * (inner / 2 - 0.45), fy + 0.4, zf, k, "wall"}
				end

				if style.cornices then
					m.trim:Box(0, fy + fh - 0.06, zf - 0.06, W + 0.12, 0.12, 0.12, 0.01, tile)
					m.trim:Box(0, fy + fh - 0.16, zf - 0.03, W + 0.06, 0.08, 0.06, 0.01, tile)
				end
			end

			for k = 0, 2 do
				local x = (k - 1) * (W - 0.8) / 2

				if first_bay == "balcony" then
					anchors.lights[#anchors.lights + 1] = {x, G + 0.075, zf - config.balcony - 0.04}
				else
					anchors.lights[#anchors.lights + 1] = {x, G + 0.2, zf - 0.08}
				end
			end

			if style.pilasters then
				for _, side in ipairs{-1, 1} do
					local x = side * (W / 2 - pier / 2)
					m.trim:Box(x, (G + top) / 2, zf - 0.04, pier + 0.06, top - G, 0.08, 0.01, tile)

					for k = 0, config.floors - 1 do
						m.trim:Box(x, G + k * fh + 0.08, zf - 0.07, pier + 0.14, 0.16, 0.14, 0.01, tile)
					end
				end
			end

			for _, side in ipairs{-1, 1} do
				anchors.pipes[#anchors.pipes + 1] = {
					{side * (
						W / 2 - pier / 2
					), top, zf - 0.08},
					{side * (
						W / 2 - pier / 2
					), G - 0.3, zf - 0.08},
					{side * (
						W / 2 - pier / 2
					), G - 0.6, -0.08},
					{side * (
						W / 2 - pier / 2
					), 0.05, -0.08},
				}
			end

			anchors.roof = roofs.Add(h, config.roof)
			local parts = {}

			for _, name in ipairs(order) do
				if not m[name]:IsEmpty() then
					parts[#parts + 1] = {
						mesh = m[name]:Build{name = "props_tube_house", static = true},
						material = props.GetMaterial(materials[name], config.age),
					}
				end
			end

			parts.anchors = anchors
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
		style = "old",
		material = "plaster_yellow",
		roof = "gable",
		floors = 4,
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
props.AddPreset(
	"building",
	"house_french",
	"tube_house",
	{
		seed = 4,
		style = "french",
		floors = 6,
		overhang = 0.6,
		roof = "terrace",
		material = "plaster_white",
		trim_material = "plaster_cream",
	}
)
props.AddPreset(
	"building",
	"house_glass",
	"tube_house",
	{
		seed = 5,
		style = "glass",
		floors = 7,
		overhang = 0.4,
		roof = "frame",
		material = "plaster_grey",
	}
)
props.AddPreset(
	"building",
	"house_old_hip",
	"tube_house",
	{
		seed = 6,
		style = "old",
		floors = 5,
		roof = "hip",
		material = "plaster_yellow",
		balconies = 0.9,
		age = 0.75,
	}
)
props.AddPreset(
	"building",
	"house_iron",
	"tube_house",
	{
		seed = 7,
		style = "iron",
		floors = 5,
		overhang = 0.8,
		material = "plaster_cream",
		age = 0.5,
	}
)
props.AddGenerator(
	"drain_pipe",
	{
		category = "building",
		hangs = true,
		defaults = {
			age = 0,
			points = {{0, 3, 0}, {0, 0.05, 0}},
			radius = 0.045,
			material = "plastic_white",
			bracket_material = "metal_rusty",
		},
		build = function(config)
			local pipe, brackets = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local path = MeshBuilder.RoundCorners(config.points, 0.15, 4)

			for _, p in ipairs(path) do
				p[4], p[5], p[6], p[7] = config.radius, 0, 0, 1
			end

			pipe:Tube(path, {sides = 10, v_length = 0.5})

			for i = 2, #config.points do
				local a, b = config.points[i - 1], config.points[i]
				local length = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
				collision:Tube(a, b, config.radius)

				for t = 0.5 / math.max(1, floor(length / 1.5)), 1, 1 / math.max(1, floor(length / 1.5)) do
					local x, y, z = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
					brackets:Box(x, y, z, config.radius * 2.6, 0.03, config.radius * 2.6, 0.004, 0.3)
				end
			end

			local last = config.points[#config.points]
			local first = pipe.vertex_count
			pipe:Lathe(
				{
					{config.radius * 1.3, 0.12},
					{config.radius * 1.3, 0},
					{config.radius * 0.8, -0.02},
				},
				10,
				0.5
			)
			pipe:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {last[1], last[2], last[3]})
			return {
				{
					mesh = pipe:Build{name = "props_drain_pipe", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = brackets:Build{name = "props_drain_pipe_brackets", static = true},
					material = props.GetMaterial(config.bracket_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "plastic",
				},
			}
		end,
	}
)
props.AddPreset("building", "drain_pipe", "drain_pipe", {seed = 1})
props.AddGenerator(
	"sign_light",
	{
		category = "building",
		hangs = true,
		defaults = {
			age = 0,
			reach = 0.45,
			drop = 25,
			material = "metal_iron_black",
			lens_material = "lamp_lens",
		},
		build = function(config)
			local body, lens = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			body:Box(0, 0, -0.01, 0.08, 0.12, 0.02, 0.003, 0.3)
			local tip = {0, 0.06, -config.reach}
			body:Tube(
				{{0, 0, -0.02, 0.012, 0, 0, 1}, {tip[1], tip[2], tip[3], 0.012, 0, 0, 1}},
				{sides = 6, v_length = 0.5}
			)
			local a = math.rad(config.drop)
			local ay, az = {0, cos(a), sin(a)}, {0, -sin(a), cos(a)}
			local first = body.vertex_count
			body:Box(0, 0, -0.05, 0.16, 0.06, 0.1, 0.01, 0.3)
			body:Transform(first, {1, 0, 0}, ay, az, tip)
			first = lens.vertex_count
			lens:Box(0, -0.032, -0.05, 0.13, 0.006, 0.08, 0.002, 0.3)
			lens:Transform(first, {1, 0, 0}, ay, az, tip)
			collision:Tube({0, 0, -0.02}, tip, 0.03)
			return {
				{
					mesh = body:Build{name = "props_sign_light", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = lens:Build{name = "props_sign_light_lens", static = true},
					material = props.GetMaterial(config.lens_material, config.age),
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
props.AddPreset("building", "sign_light", "sign_light", {seed = 1})
return {}
