local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local bays = import("lua/props/house/bays.lua")
local ornament = import("lua/props/house/ornament.lua")
local roofs = import("lua/props/house/roofs.lua")
local entrance = import("lua/props/house/entrance.lua")
-- the solid core of the upper floors starts this far behind the street front, so loggias and windows have room in front of it
local CORE = 1.3
local RETURN = 0.3
local LIGHT = {
	"plaster_cream",
	"plaster_yellow",
	"plaster_white",
	"plaster_blue",
	"plaster_pink",
	"plaster_green",
	"plaster_sky",
	"plaster_turquoise",
	"plaster_rose",
	"plaster_lilac",
}
local WALLS = {
	"plaster_cream",
	"plaster_yellow",
	"plaster_white",
	"plaster_grey",
	"plaster_blue",
	"plaster_pink",
	"plaster_green",
	"plaster_ochre",
	"plaster_sky",
	"plaster_turquoise",
	"plaster_rose",
	"plaster_lilac",
}
local FRAMES = {
	"metal_painted_white",
	"metal_painted_white",
	"metal_painted_white",
	"metal_matte_black",
	"metal_matte_black",
	"metal_matte_black",
	"wood_varnished",
	"wood_varnished",
	"accent",
}
local ACCENT_FRAMES = {"metal_painted_teal", "metal_painted_blue", "metal_painted_green"}
local GLASS = {"glass_dark", "glass_dark", "glass_dark", "glass_blue"}
local HOODS = {"none", "none", "none", "tile", "slab"}
-- what each style picks from when the config leaves a key false: lists repeat entries to weight them, numbers are chances
local STYLES = {
	plain = {
		floors = {3, 6},
		roofs = {
			"flat",
			"flat",
			"gable",
			"setback",
			"frame",
			"terrace",
			"hat",
			"setback_gable",
			"canopy",
			"cage",
		},
		walls = WALLS,
		sides = {"plaster_raw", "plaster_raw", "walls"},
		window = {"grid"},
		railing = {"bars", "bars", "wall", "screen", "square"},
		fronts = {"window", "balcony", "balcony", "loggia"},
		openings = {"single", "single", "twin", "door_window"},
		uniform = 0.4,
		overhang = {0.4, 0.4, 1},
		strip = 0.15,
	},
	french = {
		floors = {4, 7},
		roofs = {"terrace", "flat", "setback", "hip", "pediment"},
		walls = {"plaster_white", "plaster_cream", "plaster_yellow", "plaster_pink"},
		trims = {"plaster_white", "plaster_cream"},
		window = {"french"},
		railing = {"baluster"},
		fronts = {"window", "balcony", "balcony", "loggia", "loggia"},
		openings = {"single", "single", "arched"},
		uniform = 0.5,
		overhang = {0.5, 0.4, 1},
		ornament = {surrounds = 1, pilasters = 1, cornices = 1, dentils = 0.3},
	},
	neoclassic = {
		floors = {4, 6},
		roofs = {"pediment", "pediment", "flat", "terrace"},
		hoods = {"none", "none", "slab"},
		walls = {"plaster_cream", "plaster_yellow", "plaster_white", "plaster_pink"},
		trims = {"plaster_white", "plaster_cream"},
		accents = {"plaster_terracotta", "plaster_ochre", "plaster_white"},
		window = {"french"},
		railing = {"baluster", "baluster", "iron"},
		fronts = {"bow", "bow", "balcony", "loggia"},
		openings = {"arched", "arched", "single"},
		uniform = 0.7,
		overhang = {0.6, 0.4, 0.9},
		ornament = {columns = 0.8, dentils = 0.8, cornices = 1, surrounds = 0.5, pilasters = 0.3},
	},
	box = {
		floors = {4, 6},
		roofs = {"hat", "hat", "flat", "setback", "canopy"},
		hoods = {"none", "slab"},
		walls = {
			"plaster_blue",
			"plaster_grey",
			"plaster_white",
			"plaster_green",
			"plaster_cream",
		},
		trims = {"plaster_slate", "plaster_white", "plaster_grey"},
		window = {"grid"},
		railing = {"square", "square", "bars"},
		fronts = {"balcony"},
		openings = {"door_window", "door_window", "single"},
		uniform = 0.9,
		overhang = {0.5, 0.3, 0.8},
	},
	tower = {
		floors = {4, 6},
		roofs = {"flat", "terrace", "frame", "setback_gable", "cage"},
		walls = {"plaster_yellow", "plaster_cream", "plaster_ochre", "plaster_white"},
		accents = {"plaster_ochre", "plaster_terracotta", "plaster_white", "plaster_brown"},
		window = {"grid"},
		railing = {"bars", "iron", "wall"},
		fronts = {"window", "balcony", "loggia"},
		openings = {"single", "twin"},
		uniform = 0.3,
		overhang = {0.3, 0.3, 0.6},
		strip = 1,
		ornament = {frame = 0.8},
	},
	brick = {
		floors = {3, 5},
		roofs = {"frame", "frame", "flat", "hip", "gable"},
		walls = {"cladding_brick"},
		trims = {"plaster_teal", "plaster_white", "plaster_green"},
		accents = {"plaster_teal", "plaster_green", "plaster_white"},
		sides = {"plaster_raw"},
		window = {"grid", "french"},
		railing = {"wall", "bars", "iron"},
		fronts = {"window", "balcony", "balcony"},
		openings = {"single", "twin"},
		uniform = 0.5,
		overhang = {0.4, 0.4, 0.8},
		ornament = {piers = 1, cornices = 0.6, ground_piers = 0.5},
	},
	spire = {
		floors = {4, 6},
		roofs = {"spire"},
		walls = LIGHT,
		window = {"grid", "french"},
		railing = {"bars", "baluster", "iron"},
		fronts = {"window", "balcony", "loggia"},
		openings = {"single", "single", "door_window"},
		uniform = 0.3,
		overhang = {0.3, 0.3, 0.6},
		strip = 0.3,
		ornament = {surrounds = 0.5, cornices = 0.5},
	},
	aframe = {
		floors = {2, 4},
		roofs = {"aframe"},
		walls = LIGHT,
		window = {"grid", "french"},
		railing = {"bars", "iron"},
		fronts = {"window", "balcony"},
		openings = {"single", "twin"},
		uniform = 0.5,
		overhang = {0.3, 0.3, 0.6},
	},
	glass = {
		floors = {5, 7},
		roofs = {"frame", "flat", "terrace"},
		walls = {"plaster_grey", "plaster_white"},
		window = {"sliding"},
		railing = {"glass"},
		fronts = {"curtain"},
		openings = {"single"},
		uniform = 1,
		overhang = {0.5, 0.4, 0.8},
	},
	old = {
		floors = {3, 5},
		roofs = {"hip", "gable", "flat", "cage"},
		walls = {"plaster_yellow", "plaster_ochre", "plaster_cream", "plaster_green"},
		frames = {"wood_varnished", "wood_varnished", "metal_painted_green", "metal_painted_teal"},
		hoods = {"tile", "tile", "slab", "none"},
		window = {"grid"},
		railing = {"screen", "screen", "wall"},
		fronts = {"window", "balcony", "balcony", "balcony", "loggia"},
		openings = {"single", "twin"},
		uniform = 0.3,
		overhang = {0.2, 0.3, 0.6},
		ornament = {eaves = 1},
	},
	iron = {
		floors = {4, 6},
		roofs = {"flat", "terrace", "setback"},
		walls = WALLS,
		frames = {"wood_varnished", "metal_matte_black"},
		window = {"french"},
		railing = {"iron"},
		fronts = {"window", "balcony", "balcony", "loggia"},
		openings = {"single", "twin"},
		uniform = 0.5,
		overhang = {0.6, 0.4, 1},
		ornament = {surrounds = 1, shutters = 1, cornices = 1},
	},
}
local ENTRANCES = {
	"steps",
	"steps",
	"steps_gap",
	"steps_gap",
	"ramp_steps",
	"ramp_steps",
	"apron",
	"platform",
}
local FINISHES = {
	{{"terrazzo_white", 1}},
	{{"granite_light", 1}},
	{{"granite_black", 1}},
	{{"granite_pink", 1}},
	{{"tile_red", 1}},
	{{"granite_black", 0.3}, {"tile_red", 0.4}, {"granite_black", 0.3}},
	{
		{"granite_black", 0.28},
		{"terrazzo_yellow", 0.04},
		{"tile_red", 0.36},
		{"terrazzo_yellow", 0.04},
		{"granite_black", 0.28},
	},
	{{"tile_red", 0.3}, {"granite_black", 0.4}, {"tile_red", 0.3}},
}
local ORNAMENT = {
	"surrounds",
	"shutters",
	"pilasters",
	"cornices",
	"columns",
	"dentils",
	"frame",
	"eaves",
	"piers",
	"ground_piers",
}

-- fills every key the config leaves false from the style; every pick is drawn either way so overriding one keeps the others
local function resolve(config, rng)
	local style = assert(STYLES[config.style], "unknown house style " .. tostring(config.style))
	local c = table.shallow_copy(config)
	local pick = rng:Fork("style")
	local floors = pick:Int(style.floors[1], style.floors[2])
	local roof = pick:Choose(style.roofs)
	local material = pick:Choose(style.walls)
	local trim = pick:Choose(style.trims or {"plaster_white"})
	local accent = pick:Choose(style.accents or {"trim"})
	local side = pick:Choose(style.sides or {"plaster_raw", "plaster_raw", "walls"})
	local window = pick:Choose(style.window)
	local railing = pick:Choose(style.railing)
	local openings = pick:Choose(style.openings)
	local overhang = pick:Next() < style.overhang[1] and
		pick:Range(style.overhang[2], style.overhang[3]) or
		0
	local strip = pick:Next() < (style.strip or 0) and "stair" or "none"
	local uniform = pick:Next() < style.uniform and pick:Choose(style.fronts)
	c.floors = c.floors or floors
	c.roof = c.roof or roof
	c.material = c.material or material
	c.trim_material = c.trim_material or trim
	c.accent_material = c.accent_material or accent == "trim" and c.trim_material or accent
	c.side_material = c.side_material or side == "walls" and c.material or side
	c.window = c.window or window
	c.railing = c.railing or railing
	c.openings = c.openings or openings
	c.overhang = c.overhang or overhang
	c.strip = c.strip or strip
	local look = rng:Fork("look")
	local frames = look:Choose(style.frames or FRAMES)
	local accent_frames = look:Choose(ACCENT_FRAMES)
	local glass = look:Choose(GLASS)
	local hood = look:Choose(style.hoods or HOODS)
	c.frame_material = c.frame_material or frames == "accent" and accent_frames or frames
	c.glass_material = c.glass_material or glass
	c.hood = c.hood or hood
	local door = rng:Fork("entrance_style")
	local entrance_kind = door:Choose(ENTRANCES)
	local finish = door:Choose(FINISHES)

	if c.ramp == 0 and entrance_kind == "steps_gap" then entrance_kind = "steps" end

	c.entrance = c.entrance or entrance_kind
	c.step_finish = c.step_finish or finish

	if not c.fronts then
		c.fronts = {}

		for k = 1, c.floors - 1 do
			c.fronts[k] = uniform or pick:Choose(style.fronts)
		end
	end

	c.ornament = {}

	for _, name in ipairs(ORNAMENT) do
		c.ornament[name] = pick:Next() < (style.ornament and style.ornament[name] or 0)
	end

	return c
end

props.AddGenerator(
	"tube_house",
	{
		category = "building",
		defaults = {
			age = 0,
			style = "plain",
			width = 4.2,
			depth = 12,
			floors = false,
			ground = 4.2,
			opening = 2.9,
			floor_height = 3.3,
			overhang = false,
			plinth = 0.3,
			steps = 2,
			ramp = 1.1,
			pier = 0.3,
			wall = 0.2,
			balcony = 0.8,
			fronts = false,
			window = false,
			railing = false,
			openings = false,
			strip = false,
			leaves = 3,
			louvers = 0.4,
			parapet = 0.9,
			roof = false,
			sign = true,
			entrance = false,
			step_finish = false,
			material = false,
			trim_material = false,
			accent_material = false,
			side_material = false,
			frame_material = false,
			alu_material = "aluminium_white",
			glass_material = false,
			curtain_material = "glass_curtain",
			canopy_material = "glass_roof_blue",
			hood = false,
			rail_material = "metal_polished",
			iron_material = "metal_iron_black",
			tile_material = "roof_tiles_red",
			sheet_material = "metal_sheet_zinc",
			floor_material = "terrazzo_white",
			sign_material = "plastic_red",
			tile = 2,
		},
		build = function(config, rng)
			config = resolve(config, rng)
			local materials = {
				walls = config.material,
				sides = config.side_material,
				trim = config.trim_material,
				accent = config.accent_material,
				frames = config.frame_material,
				alu = config.alu_material,
				panes = config.glass_material,
				curtain = config.curtain_material,
				canopy = config.canopy_material,
				rails = config.rail_material,
				iron = config.iron_material,
				tiles = config.tile_material,
				sheet = config.sheet_material,
				floor = config.floor_material,
				sign = config.sign_material,
			}
			local order = {
				"walls",
				"sides",
				"trim",
				"accent",
				"frames",
				"alu",
				"panes",
				"curtain",
				"canopy",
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
			local layout = rng:Fork("layout")
			local h = {
				config = config,
				rng = rng,
				m = m,
				collision = Collision.New(),
				Mesh = function(material)
					local key = "finish:" .. material

					if not m[key] then
						m[key] = MeshBuilder.New()
						order[#order + 1] = key
						materials[key] = material
					end

					return m[key]
				end,
				W = W,
				D = D,
				CORE = CORE,
				pier = pier,
				tw = tw,
				inner = inner,
				G = G,
				fh = fh,
				floors = config.floors,
				top = top,
				zf = zf,
				railing = config.railing,
				window = config.window,
				hood = config.hood,
				ornament = config.ornament,
				slabs = {},
				stair_side = layout:Sign(),
			}
			local collision = h.collision
			local anchors = {ledges = {}, lights = {}, pipes = {}, railings = {}, louvers = {}, sheets = {}}
			h.anchors = anchors

			for _, side in ipairs{-1, 1} do
				local x = side * (W / 2 - pier / 2)
				local upper = h.ornament.piers and m.accent or m.walls
				local lower = (h.ornament.piers or h.ornament.ground_piers) and m.accent or m.walls
				lower:Box(x, G / 2, RETURN / 2, pier, G, RETURN, 0.01, tile)
				m.sides:Box(x, G / 2, (RETURN + D) / 2, pier, G, D - RETURN, 0.01, tile)
				upper:Box(x, (G + top) / 2, (zf + RETURN) / 2, pier, top - G, RETURN - zf, 0.01, tile)
				m.sides:Box(x, (G + top) / 2, (RETURN + D) / 2, pier, top - G, D - RETURN, 0.01, tile)
				collision:Box(x, top / 2, D / 2, pier, top, D)

				if zf < 0 then
					collision:Box(x, (G + top) / 2, zf / 2, pier, top - G, -zf)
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
			anchors.entrance = entrance.Add(h, config.entrance, config.step_finish)
			local y0, y1 = config.opening + 0.06, G - 0.1
			anchors.sign = {y0 = y0, y1 = y1, width = W - 0.1, z = -0.1}

			if config.sign then
				m.sign:Box(0, (y0 + y1) / 2, -0.05, W - 0.1, y1 - y0, 0.1, 0.01, 1)
				collision:Box(0, (y0 + y1) / 2, -0.05, W - 0.1, y1 - y0, 0.1)
			end

			m.walls:Box(0, (G + top) / 2, (CORE + D) / 2, inner, top - G, D - CORE, 0, tile)
			m.sides:Box(0, top / 2, D + 0.01, W, top, 0.02, 0, tile)
			collision:Box(0, (G + top) / 2, (zf + D) / 2, inner, top - G, D - zf)
			local main = {x0 = -inner / 2, x1 = inner / 2, e0 = -W / 2, e1 = W / 2}
			local columns = {main}

			if config.strip == "stair" then
				local width = math.min(1.1, inner * 0.28)
				local fin = 0.2
				local strip

				if h.stair_side < 0 then
					strip = {
						x0 = -inner / 2,
						x1 = -inner / 2 + width,
						e0 = -inner / 2,
						e1 = -inner / 2 + width,
					}
					main.x0, main.e0 = strip.x1 + fin, strip.x1 + fin
				else
					strip = {x0 = inner / 2 - width, x1 = inner / 2, e0 = inner / 2 - width, e1 = inner / 2}
					main.x1, main.e1 = strip.x0 - fin, strip.x0 - fin
				end

				local x = h.stair_side * (inner / 2 - width - fin / 2)
				m.walls:Box(x, (G + top) / 2, (zf + CORE) / 2, fin, top - G, CORE - zf, 0.005, tile)
				columns[2] = strip
				strip.strip = true
			else
				assert(config.strip == "none", "unknown strip " .. tostring(config.strip))
			end

			local floors = rng:Fork("floors")
			local first_bay

			for k = 1, config.floors - 1 do
				local front = config.fronts[k]
				first_bay = first_bay or front

				for _, col in ipairs(columns) do
					if col.strip then
						bays.Add(h, {front = "slot"}, col, k, floors)
					else
						bays.Add(h, {front = front, openings = config.openings}, col, k, floors)
					end
				end
			end

			for k = 0, 2 do
				local x = (k - 1) * (W - 0.8) / 2

				if first_bay == "balcony" or first_bay == "bow" then
					anchors.lights[#anchors.lights + 1] = {x, G + 0.075, zf - config.balcony - 0.04}
				else
					anchors.lights[#anchors.lights + 1] = {x, G + 0.2, zf - 0.08}
				end
			end

			if h.ornament.pilasters then ornament.Pilasters(h) end

			if h.ornament.cornices then ornament.Cornices(h) end

			if h.ornament.columns then ornament.Columns(h) end

			if h.ornament.dentils then ornament.Dentils(h) end

			if h.ornament.frame then ornament.Frame(h, main, 0.35) end

			for _, side in ipairs{-1, 1} do
				local x = side * (W / 2 - pier / 2)
				anchors.pipes[#anchors.pipes + 1] = {
					{x, top, zf - 0.08},
					{x, G - 0.3, zf - 0.08},
					{x, G - 0.6, -0.08},
					{x, 0.05, -0.08},
				}
			end

			anchors.roof = roofs.Add(h, config.roof)
			anchors.layout = {
				floors = config.floors,
				top = top,
				ground = G,
				opening = config.opening,
				plinth = plinth,
				pier = pier,
				inner = inner,
				width = W,
				projection = config.overhang + config.balcony,
			}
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
props.AddPreset(
	"building",
	"house_cream",
	"tube_house",
	{seed = 1, floors = 4, roof = "flat", material = "plaster_cream"}
)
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
props.AddPreset("building", "house_neoclassic", "tube_house", {seed = 8, style = "neoclassic"})
props.AddPreset("building", "house_box", "tube_house", {seed = 9, style = "box"})
props.AddPreset("building", "house_tower", "tube_house", {seed = 10, style = "tower"})
props.AddPreset("building", "house_brick", "tube_house", {seed = 11, style = "brick"})
props.AddPreset(
	"building",
	"house_spire",
	"tube_house",
	{seed = 12, style = "spire", width = 3.6}
)
props.AddPreset(
	"building",
	"house_aframe",
	"tube_house",
	{seed = 13, style = "aframe", width = 5}
)
