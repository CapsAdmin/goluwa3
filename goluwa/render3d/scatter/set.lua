local objects = import("goluwa/objects/objects.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local scatter_grass_mesh = import("goluwa/render3d/scatter/grass_mesh.lua")
local ScatterSet = objects.CreateTemplate("render3d_scatter_set")
ScatterSet.MAX_PROTOTYPES = 256
ScatterSet.version = 0
local next_uid = 0
local set_count = 0
local active = {}
local prototypes = {}
local DEFAULTS = {
	density = 1,
	max_distance = 80,
	full_density_distance = 10,
	distance_scale = 0,
	distance_response = 1,
	density_response = 1,
	conform = false,
	shadow = true,
	bvh = true,
	billboard = false,
	lod = false,
	cluster = {scale = 8, amount = 0},
	layers = {1, 1, 1, 1},
	slope = {0, 90, 10},
	altitude = {-1e9, 1e9, 5},
	scale = {1, 1},
	height = {1, 1},
	yaw = 360,
	align = 0,
	align_steep = 1,
	tilt = 0,
	sink = {0, 0},
	weathering = false,
	color = {
		surface = 0,
		saturation = 1,
		brightness = 0,
		variation = 0.1,
		tint = {{1, 1, 1}, {1, 1, 1}},
		tint_scale = 20,
		tint_amount = 0,
	},
}
local COLOR_KEYS = {
	surface = true,
	saturation = true,
	brightness = true,
	variation = true,
	tint = true,
	tint_scale = true,
	tint_amount = true,
}
local CLUSTER_KEYS = {scale = true, amount = true}
local LOD_KEYS = {distance = true, fade = true}
local WEATHERING_KEYS = {
	nook = true,
	crevice = true,
	open = true,
	moss = true,
	gap = true,
	age = true,
	sky = true,
	wall = true,
}

local function to_range(value, name)
	if type(value) == "number" then return {value, value} end

	assert(
		type(value) == "table" and
			type(value[1]) == "number" and
			type(value[2]) == "number",
		name .. " is a number or {min, max}"
	)
	return {value[1], value[2]}
end

local function check_keys(tbl, allowed, name)
	for key in pairs(tbl) do
		if not allowed[key] then
			error("unknown " .. name .. " key " .. tostring(key), 4)
		end
	end
end

local function normalize_prototype(definition, set_name, index)
	local name = set_name .. "." .. index
	assert(definition.model, name .. " has no model")

	for key in pairs(definition) do
		if
			key ~= "model" and
			key ~= "bending" and
			key ~= "max_instances" and
			key ~= "placed" and
			key ~= "material_override" and
			DEFAULTS[key] == nil
		then
			error("unknown prototype key " .. tostring(key) .. " in " .. name, 3)
		end
	end

	local function get(key)
		local value = definition[key]

		if value == nil then return DEFAULTS[key] end

		return value
	end

	local weathering = get("weathering")

	if weathering then check_keys(weathering, WEATHERING_KEYS, "weathering") end

	local cluster = get("cluster")
	check_keys(cluster, CLUSTER_KEYS, "cluster")
	local color = get("color")
	check_keys(color, COLOR_KEYS, "color")
	local scale = to_range(get("scale"), name .. ".scale")
	local height = to_range(get("height"), name .. ".height")
	local sink = to_range(get("sink"), name .. ".sink")
	local slope = get("slope")
	local altitude = get("altitude")
	local layers = get("layers")
	local tint = color.tint or DEFAULTS.color.tint

	local function field(tbl, key)
		if tbl[key] == nil then return DEFAULTS.color[key] end

		return tbl[key]
	end

	next_uid = next_uid + 1
	local proto = {
		uid = next_uid,
		name = name,
		model = definition.model,
		bending = definition.bending,
		placed = definition.placed or false,
		material_override = definition.material_override,
		state = "unloaded",
		parts = {},
		density = get("density"),
		max_instances = definition.max_instances,
		max_distance = get("max_distance"),
		full_density_distance = get("full_density_distance"),
		distance_scale = get("distance_scale"),
		distance_response = get("distance_response"),
		density_response = get("density_response"),
		conform = get("conform"),
		shadow = get("shadow"),
		bvh = get("bvh"),
		billboard_distance = 0,
		billboard_fade = 0.15,
		lod_distance = 0,
		cluster_scale = cluster.scale or DEFAULTS.cluster.scale,
		cluster_amount = cluster.amount or DEFAULTS.cluster.amount,
		layers = {layers[1], layers[2], layers[3], layers[4]},
		slope_min = math.rad(slope[1] or DEFAULTS.slope[1]),
		slope_max = math.rad(slope[2] or DEFAULTS.slope[2]),
		slope_fade = math.rad(slope[3] or DEFAULTS.slope[3]),
		altitude_min = altitude[1] or DEFAULTS.altitude[1],
		altitude_max = altitude[2] or DEFAULTS.altitude[2],
		altitude_fade = altitude[3] or DEFAULTS.altitude[3],
		scale_min = scale[1],
		scale_max = scale[2],
		height_min = height[1],
		height_max = height[2],
		yaw = math.rad(get("yaw")),
		align = get("align"),
		align_steep = get("align_steep"),
		tilt = math.rad(get("tilt")),
		sink_min = sink[1],
		sink_max = sink[2],
		color_surface = field(color, "surface"),
		color_saturation = field(color, "saturation"),
		color_brightness = field(color, "brightness"),
		color_variation = field(color, "variation"),
		tint_a = tint[1],
		tint_b = tint[2],
		tint_scale = field(color, "tint_scale"),
		tint_amount = field(color, "tint_amount"),
		-- only grows on weathered surfaces, as much as they have weathered past age, where they are: in a nook (a wall at
		-- least wall metres high close by), a low spot (gap: the ground around is higher), a crevice of the texture's relief,
		-- anywhere (open); scaled toward the material's Moss by moss and by how much sky it sees by sky
		weathering = weathering and
			{
				nook = weathering.nook or 0,
				crevice = weathering.crevice or 0,
				open = weathering.open or 0,
				moss = weathering.moss or 0,
				gap = weathering.gap or 0,
				age = weathering.age or 0,
				sky = weathering.sky or 0,
				wall = weathering.wall or 0,
			},
	}
	local billboard = get("billboard")

	if billboard then
		assert(
			type(proto.model) == "string",
			name .. " has a billboard but its model is not a path"
		)
		billboard = billboard == true and {} or billboard
		proto.billboard_radii = billboard.radii
		proto.billboard_distance = billboard.distance or (billboard.radii and 1) or 150
		proto.billboard_fade = billboard.fade or 0.15
		assert(
			proto.billboard_distance > 0 and
				proto.billboard_fade > 0 and
				proto.billboard_fade < 1,
			name .. ".billboard needs a distance and a fade between 0 and 1"
		)
	end

	local lod = get("lod")

	if lod then
		assert(not proto.placed, name .. " is placed and cannot have a lod")
		check_keys(lod, LOD_KEYS, "lod")
		proto.lod_distance = lod.distance
		proto.billboard_fade = lod.fade or proto.billboard_fade
		assert(
			proto.lod_distance and
				proto.lod_distance > 0 and
				proto.billboard_fade > 0 and
				proto.billboard_fade < 1,
			name .. ".lod needs a distance and a fade between 0 and 1"
		)
	end

	assert(proto.density > 0, name .. ".density must be above zero")
	assert(
		proto.max_instances == nil or proto.max_instances > 0,
		name .. ".max_instances must be above zero"
	)
	assert(
		proto.full_density_distance > 0 and proto.max_distance > 0,
		name .. " distances must be above zero"
	)

	if proto.lod_distance > 0 then
		next_uid = next_uid + 1
		local mid = table.shallow_copy(proto)
		mid.uid = next_uid
		mid.name = name .. ".lod"
		mid.parent = proto
		mid.state = "loading"
		mid.parts = {}
		mid.max_instances = nil
		mid.billboard_distance = 0
		mid.lod_distance = 0
		proto.mid = mid
	end

	return proto
end

ScatterSet:StartStorable()
ScatterSet:GetSet("DensityMultiplier", 1, {callback = "UpdateMultipliers"})
ScatterSet:GetSet("DistanceMultiplier", 1, {callback = "UpdateMultipliers"})
ScatterSet:EndStorable()
ScatterSet:GetSet("Prototypes", {}, {callback = "BuildPrototypes"})

function ScatterSet:OnConstruct()
	set_count = set_count + 1
	self.order = set_count
	self.protos = {}
end

local CONFIG_KEYS = {"Name", "DensityMultiplier", "DistanceMultiplier", "Prototypes"}
local named = setmetatable({}, {__mode = "v"})
local factories = {}

function ScatterSet.Get(name)
	return named[name] or (factories[name] and factories[name]())
end

-- a set made on first use, so it can be picked by name before anything loaded it
function ScatterSet.AddFactory(name, create)
	factories[name] = create
end

function ScatterSet.GetNames()
	local names = {}

	for name in pairs(factories) do
		names[#names + 1] = name
	end

	for name in pairs(named) do
		if not factories[name] then names[#names + 1] = name end
	end

	table.sort(names)
	return names
end

function ScatterSet.New(config)
	local self = ScatterSet:CreateObject()
	local known = {}

	for _, key in ipairs(CONFIG_KEYS) do
		known[key] = true

		if config[key] ~= nil then self["Set" .. key](self, config[key]) end
	end

	for key in pairs(config) do
		if not known[key] then error("unknown scatter set key " .. tostring(key), 2) end
	end

	if self.Name ~= "" then named[self.Name] = self end

	return self
end

local function apply_multipliers(set, proto)
	proto.distance_multiplier = 1 + (set.DistanceMultiplier - 1) * proto.distance_response
	proto.density_multiplier = 1 + (set.DensityMultiplier - 1) * proto.density_response
end

function ScatterSet:UpdateMultipliers()
	for _, proto in ipairs(self.protos) do
		apply_multipliers(self, proto)

		if proto.mid then apply_multipliers(self, proto.mid) end
	end
end

function ScatterSet:BuildPrototypes()
	local name = self.Name ~= "" and self.Name or "scatter_set"
	local built = {}

	for i, definition in ipairs(self.Prototypes) do
		built[i] = normalize_prototype(definition, name, i)
	end

	assert(built[1], "scatter set " .. name .. " has no prototypes")
	self.protos = built
	self.has_weathering = false
	self.only_weathering = true

	for _, proto in ipairs(built) do
		if proto.weathering then
			self.has_weathering = true
		else
			self.only_weathering = false
		end
	end

	for _, proto in ipairs(built) do
		proto.set = self
		apply_multipliers(self, proto)

		if proto.mid then
			proto.mid.set = self
			apply_multipliers(self, proto.mid)
		end
	end

	if active[self] then ScatterSet.Rebuild() end
end

function ScatterSet:OnRemove()
	if active[self] then
		active[self] = nil
		ScatterSet.Rebuild()
	end
end

local function finish_loading(proto, entries)
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
	proto.parts = {}
	local lod_parts
	local kept_parts = {}
	local lod_level = 0
	local override_slots, override_material

	if proto.material_override then
		override_slots, override_material = Material.GetOverrideFromPath(proto.material_override)
	end

	for _, entry in ipairs(entries) do
		local polygon = entry.mesh
		local mesh = polygon:GetMesh()
		local material = entry.material or render3d.GetDefaultMaterial()

		if override_slots then
			material = override_slots[polygon:GetMaterialSlot()] or material
		elseif override_material then
			material = override_material
		end

		if material:GetNoDraw() then
			goto continue
		elseif polygon:GetLODLevel() == 0 and not polygon:GetLODBillboard() and mesh:IsValid() then
			assert(mesh.index_buffer, proto.name .. " has a mesh without indices")
			local aabb = polygon:GetAABB()
			min_x, min_y, min_z = math.min(min_x, aabb.min_x),
			math.min(min_y, aabb.min_y),
			math.min(min_z, aabb.min_z)
			max_x, max_y, max_z = math.max(max_x, aabb.max_x),
			math.max(max_y, aabb.max_y),
			math.max(max_z, aabb.max_z)

			if proto.bending then material:SetBending(proto.bending) end

			proto.parts[#proto.parts + 1] = {mesh = mesh, polygon = polygon, material = material}

			if polygon:GetLODKeep() then
				kept_parts[#kept_parts + 1] = proto.parts[#proto.parts]
			end
		elseif mesh:IsValid() and not polygon:GetLODBillboard() and mesh.index_buffer then
			local level = polygon:GetLODLevel()

			if level > lod_level then
				lod_level = level
				lod_parts = {}
			end

			if level == lod_level then
				if proto.bending then material:SetBending(proto.bending) end

				lod_parts[#lod_parts + 1] = {mesh = mesh, polygon = polygon, material = material}
			end
		end

		::continue::
	end

	if not proto.parts[1] then
		proto.state = "failed"
		logf("scatter prototype %s has no meshes\n", proto.name)

		if proto.mid then proto.mid.state = "failed" end
	else
		proto.state = "ready"

		if lod_parts then list.extend(lod_parts, kept_parts) end

		if proto.mid then
			proto.mid.parts = lod_parts or {}
			proto.mid.state = lod_parts and "ready" or "failed"

			if not lod_parts then
				logf("scatter prototype %s asks for a lod but its model has none\n", proto.name)
			end
		end

		proto.height = math.max(max_y, 0.01)
		proto.footprint = 0.25 * ((max_x - min_x) + (max_z - min_z))
		proto.radius = math.sqrt(
			math.max(min_x * min_x, max_x * max_x) + math.max(min_y * min_y, max_y * max_y) + math.max(min_z * min_z, max_z * max_z)
		)
		proto.sphere = {
			(
				min_x + max_x
			) * 0.5,
			(
				min_y + max_y
			) * 0.5,
			(
				min_z + max_z
			) * 0.5,
			0.5 * math.sqrt((max_x - min_x) ^ 2 + (max_y - min_y) ^ 2 + (max_z - min_z) ^ 2),
		}

		if proto.mid then
			proto.mid.height = proto.height
			proto.mid.footprint = proto.footprint
			proto.mid.radius = proto.radius
			proto.mid.sphere = proto.sphere
		end

		if proto.billboard_radii then
			proto.billboard_distance = proto.billboard_radii * proto.radius
		end

		if proto.billboard_distance > 0 then
			import("goluwa/render3d/vfx/billboard.lua").Request(proto.model, nil, function(polygon, material)
				proto.billboard_part = {mesh = polygon:GetMesh(), polygon = polygon, material = material}
				ScatterSet.version = ScatterSet.version + 1
			end)
		end
	end

	ScatterSet.version = ScatterSet.version + 1
end

local function load_prototype(proto)
	proto.state = "loading"
	local source = proto.model

	if type(source) == "function" then source = source() end

	if type(source) == "string" then
		model_loader.LoadModel(
			source,
			function(entries)
				finish_loading(proto, entries)
			end,
			nil,
			function(err)
				proto.state = "failed"

				if proto.mid then proto.mid.state = "failed" end

				logf("scatter prototype %s failed to load %s: %s\n", proto.name, source, err)
				ScatterSet.version = ScatterSet.version + 1
			end
		)
	else
		finish_loading(proto, source)
	end
end

function ScatterSet.Rebuild()
	list.clear(prototypes)
	local sets = {}

	for set in pairs(active) do
		sets[#sets + 1] = set
	end

	table.sort(sets, function(a, b)
		return a.order < b.order
	end)

	for _, set in ipairs(sets) do
		for _, proto in ipairs(set.protos) do
			assert(#prototypes < ScatterSet.MAX_PROTOTYPES, "too many scatter prototypes in use")
			prototypes[#prototypes + 1] = proto
			proto.index = #prototypes - 1
		end
	end

	for _, set in ipairs(sets) do
		for _, proto in ipairs(set.protos) do
			if proto.mid then
				assert(#prototypes < ScatterSet.MAX_PROTOTYPES, "too many scatter prototypes in use")
				prototypes[#prototypes + 1] = proto.mid
				proto.mid.index = #prototypes - 1
			end
		end
	end

	ScatterSet.version = ScatterSet.version + 1

	for _, proto in ipairs(prototypes) do
		if proto.state == "unloaded" then load_prototype(proto) end
	end
end

function ScatterSet:Use()
	if not active[self] then
		active[self] = true
		ScatterSet.Rebuild()
	end

	return self
end

function ScatterSet.GetPrototypes()
	return prototypes
end

local TUFT_VARIANTS = {
	{blades = 14, height = 0.16, width = 0.016, radius = 0.1, lean = 1.2},
	{blades = 18, height = 0.28, width = 0.02, radius = 0.14, lean = 1.4},
	{blades = 22, height = 0.5, width = 0.026, radius = 0.2, lean = 1.6},
}
local grass

function ScatterSet.GetGrass()
	if grass then return grass end

	local variants = {}

	for i, variant in ipairs(TUFT_VARIANTS) do
		variants[i] = function()
			return scatter_grass_mesh.Build{
				blades = variant.blades,
				height = variant.height,
				width = variant.width,
				radius = variant.radius,
				lean = variant.lean,
				seed = i,
			}
		end
	end

	local color = {
		surface = 1,
		saturation = 1.4,
		brightness = 0.5,
		variation = 0.25,
		tint = {{1.35, 1.12, 0.6}, {1, 1, 1}},
		tint_scale = 25,
		tint_amount = 0.5,
	}
	grass = ScatterSet.New{
		Name = "grass",
		Prototypes = {
			{
				model = variants[1],
				density = 22,
				max_distance = 45,
				full_density_distance = 6,
				cluster = {scale = 6, amount = 0.5},
				slope = {0, 40, 10},
				scale = {0.7, 1.3},
				height = {0.8, 1.3},
				align = 1,
				tilt = 6,
				color = color,
			},
			{
				model = variants[2],
				density = 12,
				max_distance = 55,
				full_density_distance = 8,
				cluster = {scale = 9, amount = 0.6},
				slope = {0, 40, 10},
				scale = {0.7, 1.3},
				height = {0.8, 1.3},
				align = 1,
				tilt = 8,
				color = color,
			},
			{
				model = variants[3],
				density = 2,
				max_distance = 70,
				full_density_distance = 10,
				cluster = {scale = 14, amount = 0.8},
				slope = {0, 35, 10},
				scale = {0.7, 1.3},
				height = {0.8, 1.2},
				align = 0.3,
				tilt = 8,
				color = color,
			},
		},
	}
	return grass
end

ScatterSet.AddFactory("grass", ScatterSet.GetGrass)

do
	local weathering

	-- what grows on any weathered surface that has no set of its own: grass creeping along joints, small weeds out of
	-- cracks and the foot of
	-- walls, and dead leaves blown into corners and against walls
	function ScatterSet.GetWeathering()
		if weathering then return weathering end

		local scatter_litter_mesh = import("goluwa/render3d/scatter/litter_mesh.lua")
		local creeping = {}

		for i = 1, 3 do
			creeping[i] = function()
				return scatter_litter_mesh.BuildCreeping{blades = 6 + i * 4, length = 0.035 + i * 0.015, seed = 40 + i}
			end
		end

		local weeds = {}

		for i = 1, 4 do
			weeds[i] = function()
				return scatter_litter_mesh.BuildWeed{
					sprig = i > 2,
					leaves = i > 2 and 2 + i or 4 + i * 2,
					size = i > 2 and 0.018 + i * 0.004 or 0.008 + i * 0.005,
					seed = 50 + i,
				}
			end
		end

		local litter = {}

		for i = 1, 3 do
			litter[i] = function()
				return scatter_litter_mesh.Build{leaves = 2 + i * 2, radius = 0.05 + i * 0.04, seed = 60 + i}
			end
		end

		local pebbles = {}

		for i = 1, 3 do
			pebbles[i] = function()
				return scatter_litter_mesh.BuildPebbles{
					stones = 2 + i * 2,
					radius = 0.02 + i * 0.03,
					size = 0.012 + i * 0.008,
					seed = 70 + i,
				}
			end
		end

		-- litter drops anywhere people pass and drifts against walls and into gaps; one prototype per kind and how common
		local trash = {}

		for i, kind in ipairs{"butts", "carton", "film", "cup", "mask", "clamshell", "tissue"} do
			trash[i] = function()
				return scatter_litter_mesh.BuildTrash{kind = kind, seed = 100 + i}
			end
		end

		-- bigger growth needs years undisturbed: clumps of grass and broad rosettes, then tall grass and leggy weeds
		local clumps = {
			function()
				return scatter_grass_mesh.Build{blades = 28, height = 0.18, width = 0.006, radius = 0.05, lean = 0.6, seed = 81}
			end,
			function()
				return scatter_litter_mesh.BuildWeed{leaves = 11, size = 0.09, seed = 82}
			end,
			function()
				return scatter_litter_mesh.BuildWeed{leaves = 9, size = 0.06, seed = 83}
			end,
		}
		local tall = {
			function()
				return scatter_grass_mesh.Build{blades = 50, height = 0.5, width = 0.008, radius = 0.09, lean = 0.7, seed = 91}
			end,
			function()
				return scatter_litter_mesh.BuildWeed{sprig = true, leaves = 7, size = 0.38, seed = 92}
			end,
		}
		local green = {
			surface = 0,
			saturation = 1,
			variation = 0.3,
			tint = {{1.25, 1.1, 0.6}, {1, 1, 1}},
			tint_scale = 3,
			tint_amount = 0.5,
		}
		local prototypes = {}

		-- creeping grass needs a sharp joint and lies in it closely, so the tufts join into runs along it
		for i, model in ipairs(creeping) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({500, 250, 80})[i],
				max_distance = 18,
				full_density_distance = 4,
				cluster = {scale = 1.2, amount = 0.7},
				slope = {0, 30, 10},
				scale = {0.7, 1.3},
				align = 1,
				shadow = false,
				bvh = false,
				weathering = {crevice = 1, moss = 1, sky = 1},
				color = green,
			}
		end

		for i, model in ipairs(weeds) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({20, 10, 8, 5})[i],
				max_distance = 15,
				full_density_distance = 4,
				cluster = {scale = 2, amount = 0.6},
				slope = {0, 30, 10},
				scale = {0.7, 1.3},
				align = 1,
				shadow = false,
				bvh = false,
				weathering = {nook = 0.35, crevice = 0.8, gap = 0.5, moss = 1, sky = 1},
				color = green,
			}
		end

		for i, model in ipairs(litter) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({50, 20, 6})[i],
				max_distance = 20,
				full_density_distance = 4,
				cluster = {scale = 2, amount = 0.6},
				slope = {0, 35, 10},
				scale = {0.7, 1.3},
				align = 1,
				shadow = false,
				bvh = false,
				weathering = {nook = 1, crevice = 0.08, open = 0.015, gap = 0.5, sky = 0.5},
				color = {surface = 0, variation = 0.35},
			}
		end

		for i, model in ipairs(trash) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({6, 0.6, 0.8, 0.5, 0.3, 0.25, 0.6})[i],
				max_distance = 25,
				full_density_distance = 6,
				cluster = {scale = 4, amount = 0.4},
				slope = {0, 30, 10},
				scale = {0.85, 1.15},
				align = 1,
				shadow = true,
				bvh = false,
				weathering = {nook = 1, gap = 0.7, open = 0.15, age = 0.1},
				color = {surface = 0, saturation = 1.4, variation = 0.15},
			}
		end

		-- grit and crumbs of the surface itself roll into low spots and against walls
		for i, model in ipairs(pebbles) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({150, 60, 20})[i],
				max_distance = 15,
				full_density_distance = 4,
				cluster = {scale = 1.5, amount = 0.5},
				slope = {0, 35, 10},
				scale = {0.7, 1.4},
				yaw = 360,
				align = 1,
				shadow = false,
				bvh = false,
				weathering = {nook = 0.6, gap = 1, crevice = 0.2, open = 0.01},
				color = {surface = 0.3, variation = 0.3},
			}
		end

		-- at the foot of walls and curbs and in gaps wide enough to hold soil, never out in the open where feet go
		for i, model in ipairs(clumps) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({30, 15, 15})[i],
				max_distance = 30,
				full_density_distance = 6,
				cluster = {scale = 3, amount = 0.35},
				slope = {0, 30, 10},
				scale = {0.6, 1.3},
				height = {0.7, 1.3},
				align = 0.6,
				tilt = 8,
				shadow = true,
				bvh = false,
				weathering = {nook = 1, gap = 0.8, moss = 1, sky = 1, age = 0.45, wall = 0.08},
				color = green,
			}
		end

		for i, model in ipairs(tall) do
			prototypes[#prototypes + 1] = {
				model = model,
				density = ({10, 6})[i],
				max_distance = 40,
				full_density_distance = 8,
				cluster = {scale = 4, amount = 0.7},
				slope = {0, 30, 10},
				scale = {0.6, 1.3},
				height = {0.6, 1.4},
				align = 0.3,
				tilt = 10,
				shadow = true,
				bvh = false,
				weathering = {nook = 1, gap = 0.5, moss = 1, sky = 1, age = 0.75, wall = 0.25},
				color = green,
			}
		end

		weathering = ScatterSet.New{Name = "weathering", Prototypes = prototypes}
		return weathering
	end
end

ScatterSet.AddFactory("weathering", ScatterSet.GetWeathering)
return ScatterSet:Register()
