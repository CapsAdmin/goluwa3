local Entity = import("goluwa/entities/entity.lua")
local scene = import("goluwa/entities/scene.lua")
local tasks = import("goluwa/tasks.lua")
local startup = import("goluwa/startup.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Color = import("goluwa/structs/color.lua")
local game = import("lua/ut2004_loader/game.lua")
local units = import("lua/ut2004_loader/units.lua")
local model = import("lua/ut2004_loader/model.lua")
local static_mesh = import("lua/ut2004_loader/static_mesh.lua")
local terrain = import("lua/ut2004_loader/terrain.lua")
local sky = import("lua/ut2004_loader/sky.lua")
local backdrop = import("lua/ut2004_loader/backdrop.lua")
local collision = import("lua/ut2004_loader/collision.lua")
local ut_material = import("lua/ut2004_loader/material.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
local ut_scene = {}
ut_scene.LUX_PER_BRIGHTNESS = 500
local KEEP_PACKED_INDEX_COUNT = 3 * 4096
local DT_STATIC_MESH = 8
local LT_NONE = 0
local LE_SPOTLIGHT = 12
local LE_SUNLIGHT = 20
local LIGHT_DEFAULTS = {
	LightBrightness = 64,
	LightRadius = 64,
	LightHue = 0,
	LightSaturation = 255,
	LightCone = 128,
}

local function upload(name, submesh, emits)
	local poly = Polygon3D.New()
	poly:SetName(name)
	poly:UploadVertexArray(
		submesh.vertices,
		submesh.vertex_count,
		submesh.indices,
		submesh.index_count,
		emits or submesh.index_count >= KEEP_PACKED_INDEX_COUNT,
		nil,
		AABB(
			submesh.min[1],
			submesh.min[2],
			submesh.min[3],
			submesh.max[1],
			submesh.max[2],
			submesh.max[3]
		),
		"uint32_t"
	)
	return poly
end

-- the actors of a level, the export list in ULevel after its properties
function ut_scene.ReadLevel(pkg)
	local level = assert(pkg:FindExports("Level")[1], pkg.path .. ": no Level export")
	local r = pkg:SeekData(level)
	local count = r:I32()
	r:I32()
	local actors = {}

	for i = 1, count do
		local index = r:Compact()

		if index > 0 then actors[#actors + 1] = pkg.exports[index] end
	end

	r:FString()
	r:FString()
	r:FString()
	r:FString()
	r:Array(r.FString)
	r:I32()
	r:I32()
	return {actors = actors, model = pkg.exports[r:Compact()]}
end

local function light_color(props)
	local hue = props.LightHue or LIGHT_DEFAULTS.LightHue
	local saturation = props.LightSaturation or LIGHT_DEFAULTS.LightSaturation
	return Color.FromHSV(hue / 255, 1 - saturation / 255, 1)
end

local function is_light(export, props)
	if props.LightType == LT_NONE then return false end

	return export.class_name:ends_with("Light") or
		export.class_name == "Spotlight" or
		props.LightType ~= nil and
		props.LightBrightness ~= nil
end

function ut_scene.Load(map, options)
	options = options or {}
	startup.Begin("ut2004 level parse")
	local pkg = assert(game.LoadPackage(map.name))
	local level = ut_scene.ReadLevel(pkg)
	local bsp = level.model and model.Read(pkg, level.model)
	local terrains = {}

	for _, export in ipairs(level.actors) do
		if export.class_name == "TerrainInfo" then
			local ok, data = pcall(terrain.Read, pkg, export)

			if ok then
				terrains[#terrains + 1] = {export = export, data = data}
			else
				logf("ut2004: failed to read terrain %s: %s\n", export.object_name, tostring(data))
			end
		end
	end

	startup.End("ut2004 level parse")
	scene.Clear()
	local root = Entity.New{Name = map.name, Parent = options.parent}
	root:AddComponent("transform")
	local material_descs = {}
	local materials = {}
	local missing = {}

	local function get_material_desc(owner_pkg, ref)
		local material_pkg, material_export, missing_name = game.ResolveObject(owner_pkg, ref)

		if not material_export then
			if missing_name then missing[missing_name] = true end

			return nil
		end

		local key = material_pkg.path .. ":" .. material_export.index

		if material_descs[key] == nil then
			local ok, desc = pcall(ut_material.Describe, material_pkg, material_export)

			if not ok then
				logf(
					"ut2004: failed to read material %s: %s\n",
					material_export.object_name,
					tostring(desc)
				)
			end

			desc = ok and desc or false

			if desc then desc.key = key end

			material_descs[key] = desc
		end

		return material_descs[key] or nil
	end

	local function get_material(desc, two_sided)
		if not desc then return nil end

		local key = desc.key .. (two_sided and ":2" or "")

		if materials[key] == nil then
			local ok, material = pcall(ut_material.Build, two_sided and table.merge(table.copy(desc), {two_sided = true}) or desc)

			if not ok then
				logf("ut2004: failed to build material %s: %s\n", desc.name, tostring(material))
			end

			materials[key] = ok and material or false
			tasks.Wait()
		end

		return materials[key] or nil
	end

	local meshes = {}

	local function get_mesh(props)
		local mesh_pkg, mesh_export, missing_name = game.ResolveObject(pkg, props.StaticMesh)

		if not mesh_export then
			if missing_name then missing[missing_name] = true end

			return nil
		end

		if meshes[mesh_export] == nil then
			local ok, mesh = pcall(static_mesh.Read, mesh_pkg, mesh_export)

			if ok then
				mesh.descs = {}

				for i, ref in ipairs(mesh.materials) do
					mesh.descs[i] = get_material_desc(mesh_pkg, ref)
				end
			else
				logf(
					"ut2004: failed to read static mesh %s: %s\n",
					mesh_export.object_name,
					tostring(mesh)
				)
			end

			meshes[mesh_export] = ok and mesh or false
		end

		return meshes[mesh_export] or nil
	end

	-- a skin replaces the mesh's material in its slot
	local function get_section_desc(props, mesh, slot)
		local skins = props.Skins and pkg:ReadObjectArray(props.Skins) or {}
		return skins[slot] and
			skins[slot] ~= 0 and
			get_material_desc(pkg, skins[slot]) or
			mesh.descs[slot]
	end

	local sky_placements, sky_zones = sky.Find(
		pkg,
		level.actors,
		bsp,
		terrains,
		{
			material = function(ref)
				local desc = get_material_desc(pkg, ref)
				return desc ~= nil and sky.IsAtmosphere(desc)
			end,
			bounds = function(export, props)
				local mesh = get_mesh(props)

				if not mesh then return nil end

				local m = units.ActorTransform(props)
				local min, max = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

				for corner = 0, 7 do
					local x = bit.band(corner, 1) == 0 and mesh.min[1] or mesh.max[1]
					local y = bit.band(corner, 2) == 0 and mesh.min[2] or mesh.max[2]
					local z = bit.band(corner, 4) == 0 and mesh.min[3] or mesh.max[3]

					for c = 1, 3 do
						local v = x * m[1][c] + y * m[2][c] + z * m[3][c] + m[4][c]
						min[c], max[c] = math.min(min[c], v), math.max(max[c], v)
					end
				end

				return min, max
			end,
			actor = function(export, props)
				local mesh = get_mesh(props)

				if not mesh then return false end

				for slot in ipairs(mesh.sections) do
					local desc = get_section_desc(props, mesh, slot)

					if not (desc and sky.IsAtmosphere(desc)) then return true end
				end

				return false
			end,
		}
	)
	local backdrops = {}

	for zone, placement in pairs(sky_placements) do
		backdrops[zone] = backdrop.New(placement)
	end

	ut_scene.backdrops = backdrops
	startup.Begin("ut2004 bsp")

	if bsp then
		local submeshes, backdrop_polygons = model.BuildSubmeshes(
			bsp,
			function(ref)
				local desc = get_material_desc(pkg, ref)

				if desc then return desc.usize, desc.vsize end

				return ut_material.DEFAULT_SIZE, ut_material.DEFAULT_SIZE
			end,
			sky_placements
		)

		for _, polygon in ipairs(backdrop_polygons) do
			backdrops[polygon.zone]:AddPolygon(get_material_desc(pkg, polygon.material), polygon)
		end

		local entity = Entity.New{Name = "BSP", Parent = root}
		entity:AddComponent("transform")
		local visual = entity:AddComponent("visual")

		for i, submesh in ipairs(submeshes) do
			local desc = get_material_desc(pkg, submesh.material)

			if not (desc and ut_material.IsInvisible(desc)) then
				visual:CreatePrimitiveEntity(
					upload("BSP_" .. i, submesh, desc and ut_material.Emits(desc)),
					get_material(desc, submesh.two_sided),
					"BSP_" .. i
				)
			end
		end
	end

	startup.End("ut2004 bsp")
	startup.Begin("ut2004 collision")
	local collision_folder = Entity.New{Name = "Collision", Parent = root}
	collision_folder:AddComponent("transform")

	local function add_collider(name, shape, position, rotation, sky)
		local entity = Entity.New{Name = name, Parent = collision_folder}
		local entity_transform = entity:AddComponent("transform")

		if position then
			entity_transform:SetPosition(position)
			entity_transform:SetRotation(rotation)
		end

		entity:AddComponent(
			"rigid_body",
			{
				Shape = shape,
				MotionType = "static",
				WorldGeometry = true,
				Sky = sky == true,
				Friction = collision.FRICTION,
			}
		)
	end

	local cells = {}

	if bsp then collision.AddModel(cells, bsp) end

	for _, export in ipairs(level.actors) do
		if export.class_name:find("BlockingVolume", 1, true) then
			local props = pkg:ReadExport(export)
			local brush_pkg, brush_export = game.ResolveObject(pkg, props.Brush or 0)

			if brush_export then
				local ok, err = pcall(function()
					collision.AddModel(cells, model.Read(brush_pkg, brush_export), units.ActorTransform(props))
				end)

				if not ok then
					logf(
						"ut2004: failed to read blocking volume %s: %s\n",
						export.object_name,
						tostring(err)
					)
				end
			end
		end
	end

	for i, cell in ipairs(cells) do
		add_collider("BSP_" .. i, collision.GetCellShape(cell), nil, nil, cell.sky)
	end

	startup.End("ut2004 collision")
	startup.Begin("ut2004 terrain")

	for _, entry in ipairs(terrains) do
		local name = entry.export.object_name
		local placement = sky_placements[sky_zones[entry.export]]
		local ok, chunks = pcall(terrain.BuildChunks, entry.data, placement)

		if ok then
			local entity = Entity.New{Name = name, Parent = root}
			entity:AddComponent("transform")
			local visual = entity:AddComponent("visual")

			for i, chunk in ipairs(chunks) do
				visual:CreatePrimitiveEntity(upload(name .. "_" .. i, chunk), chunk.material, name .. "_" .. i)

				if not placement then
					add_collider(name .. "_" .. i, collision.GetChunkShape(chunk))
				end
			end
		else
			logf("ut2004: failed to build terrain %s: %s\n", name, tostring(chunks))
		end
	end

	startup.End("ut2004 terrain")
	startup.Begin("ut2004 static meshes")
	local meshes_folder = Entity.New{Name = "StaticMeshes", Parent = root}
	meshes_folder:AddComponent("transform")
	local lights = {}
	local player_starts = {}
	local sun

	for _, export in ipairs(level.actors) do
		local props = pkg:ReadExport(export)
		local class = export.class_name

		if
			props.StaticMesh and
			not props.bHidden and
			(
				class:find("StaticMesh") or
				class == "Mover" or
				props.DrawType == DT_STATIC_MESH
			)
		then
			local mesh = get_mesh(props)

			if mesh then
				local placement = sky_placements[sky_zones[export]]
				local actor_matrix = units.ActorTransform(props)
				local transform = units.ToEngineTransform(placement and placement:TransformMatrix(actor_matrix) or actor_matrix)
				local mirror = transform.scale.x < 0
				local key = mirror and "mirrored_submeshes" or "submeshes"

				if not mesh[key] then
					mesh[key] = static_mesh.BuildSubmeshes(mesh, mirror)

					for _, submesh in ipairs(mesh[key]) do
						local desc = get_section_desc(props, mesh, submesh.material_index)
						submesh.polygon3d = upload(mesh.name, submesh, desc and ut_material.Emits(desc))
						submesh.vertices = nil
						submesh.indices = nil
					end

					tasks.Wait()
				end

				if not placement and collision.ActorBlocks(props) then
					local shape = collision.GetMeshShape(mesh, transform.scale)

					if shape then
						add_collider(export.object_name, shape, transform.position, transform.rotation)
					end
				end

				if mirror then transform.scale.x = -transform.scale.x end

				local entity = Entity.New{Name = export.object_name, Parent = meshes_folder}
				local entity_transform = entity:AddComponent("transform")
				entity_transform:SetPosition(transform.position)
				entity_transform:SetRotation(transform.rotation)
				entity_transform:SetScale(transform.scale)
				local visual = entity:AddComponent("visual")

				for i, submesh in ipairs(mesh[key]) do
					local slot = submesh.material_index
					local desc = get_section_desc(props, mesh, slot)

					if placement and desc and sky.IsAtmosphere(desc) then
						backdrops[placement.zone]:AddMeshSection(
							desc,
							mesh,
							static_mesh.GetSectionTriangles(mesh, mesh.sections[slot]),
							actor_matrix
						)
					elseif not (desc and ut_material.IsInvisible(desc)) then
						visual:CreatePrimitiveEntity(
							submesh.polygon3d,
							get_material(desc, false),
							export.object_name .. "_" .. i
						)
					end
				end
			end
		elseif class == "PlayerStart" then
			player_starts[#player_starts + 1] = props
		elseif is_light(export, props) then
			if props.LightEffect == LE_SUNLIGHT or class == "Sunlight" then
				sun = sun or props
			elseif not sky_zones[export] then
				lights[#lights + 1] = {export = export, props = props}
			end
		end
	end

	startup.End("ut2004 static meshes")

	for name in pairs(missing) do
		logf("ut2004: missing %s\n", name)
	end

	for i, props in ipairs(player_starts) do
		local transform = units.ToEngineTransform(units.ActorTransform(props))
		local entity = Entity.New{Name = "PlayerStart_" .. i, Parent = root}
		local entity_transform = entity:AddComponent("transform")
		entity_transform:SetPosition(transform.position)
		entity_transform:SetRotation(transform.rotation)
		entity:AddComponent("spawn_point", {Group = "start"})
	end

	if RENDER_3D then
		local lights_folder = Entity.New{Name = "Lights", Parent = root}
		lights_folder:AddComponent("transform")

		for _, light in ipairs(lights) do
			local props = light.props
			local transform = units.ToEngineTransform(units.ActorTransform{Location = props.Location, Rotation = props.Rotation})
			local entity = Entity.New{Name = light.export.object_name, Parent = lights_folder}
			local entity_transform = entity:AddComponent("transform")
			entity_transform:SetPosition(transform.position)
			entity_transform:SetRotation(transform.rotation)
			local color = light_color(props)
			local brightness = (props.LightBrightness or LIGHT_DEFAULTS.LightBrightness) / 255
			local range = 25 * ((props.LightRadius or LIGHT_DEFAULTS.LightRadius) + 1) * units.SCALE
			local config = {
				Color = color,
				Lumen = math.pi * range ^ 2 * brightness * ut_scene.LUX_PER_BRIGHTNESS * color:GetLuminance(),
				Range = range,
				SourceRadius = 0.05,
			}

			if light.export.class_name == "Spotlight" or props.LightEffect == LE_SPOTLIGHT then
				config.OuterCone = (props.LightCone or LIGHT_DEFAULTS.LightCone) / 255 * 90
				config.InnerCone = config.OuterCone * 0.8
				entity:AddComponent("light_spot", config)
			else
				entity:AddComponent("light_point", config)
			end
		end

		if sun then
			local forward = units.RotatorAxes(sun.Rotation or {pitch = 0, yaw = 0, roll = 0})
			weather.SetSunDirection(units.ToEngine(-forward[1], -forward[2], -forward[3]):GetNormalized())
		end
	end

	ut_texture.ClearCache()
	return root
end

return ut_scene
