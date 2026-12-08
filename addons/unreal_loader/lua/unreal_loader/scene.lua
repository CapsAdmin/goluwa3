local Entity = import("goluwa/entities/entity.lua")
local scene = import("goluwa/entities/scene.lua")
local tasks = import("goluwa/tasks.lua")
local startup = import("goluwa/startup.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Color = import("goluwa/structs/color.lua")
local project = import("lua/unreal_loader/project.lua")
local level = import("lua/unreal_loader/level.lua")
local static_mesh = import("lua/unreal_loader/static_mesh.lua")
local unreal_material = import("lua/unreal_loader/material.lua")
local unreal_texture = import("lua/unreal_loader/texture.lua")
local units = import("lua/unreal_loader/units.lua")
local landscape = import("lua/unreal_loader/landscape.lua")
local Material = import("goluwa/render3d/material/material.lua")
local unreal_scene = {}
local LANDSCAPE_STEP = 2
local KEEP_PACKED_INDEX_COUNT = 3 * 4096
local POINT_LIGHT_DEFAULTS = {
	Intensity = 5000,
	AttenuationRadius = 1000,
	SourceRadius = 0,
	InnerConeAngle = 0,
	OuterConeAngle = 44,
}

local function get_mesh_slots(mesh_pkg, mesh_props)
	local slots = {}

	for i, slot in ipairs(mesh_props.StaticMaterials or {}) do
		slots[i] = slot and
			slot.MaterialInterface and
			{pkg = mesh_pkg, ref = slot.MaterialInterface}
	end

	if not slots[1] then
		for i, ref in ipairs(mesh_props.Materials or {}) do
			slots[i] = {pkg = mesh_pkg, ref = ref}
		end
	end

	return slots
end

local function upload_submesh(name, submesh)
	local poly = Polygon3D.New()
	poly:SetName(name)
	poly:UploadVertexArray(
		submesh.vertices,
		submesh.vertex_count,
		submesh.indices,
		submesh.index_count,
		submesh.index_count >= KEEP_PACKED_INDEX_COUNT,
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
	submesh.polygon3d = poly
	submesh.vertices = nil
	submesh.indices = nil
end

local function upload_submeshes(name, raw, mirror)
	local submeshes = static_mesh.BuildSubmeshes(raw, mirror)

	for _, submesh in ipairs(submeshes) do
		upload_submesh(name, submesh)
	end

	return submeshes
end

local function add_light(parent, light)
	local props = light.props
	local transform = units.ToEngineTransform(light.world)
	local entity = Entity.New{Name = light.name, Parent = parent}
	local entity_transform = entity:AddComponent("transform")
	entity_transform:SetPosition(transform.position)
	entity_transform:SetRotation(transform.rotation)
	local c = props.LightColor or {r = 1, g = 1, b = 1}
	local color = Color(c.r, c.g, c.b, 1)
	local intensity = props.Intensity or POINT_LIGHT_DEFAULTS.Intensity
	local radius = props.AttenuationRadius or POINT_LIGHT_DEFAULTS.AttenuationRadius
	local range = radius * units.SCALE
	local lumen = intensity

	if props.bUseInverseSquaredFalloff == false then
		-- the legacy falloff lights intensity * falloff lux (no distance term), matched to an inverse square light halfway out
		lumen = intensity * 4 * math.pi * (
				range / 2
			) ^ 2 * 0.75 ^ (
				props.LightFalloffExponent or
				8
			)
	end

	local config = {
		Color = color,
		Lumen = lumen * color:GetLuminance(),
		Range = range,
		SourceRadius = math.max((props.SourceRadius or 0) * units.SCALE, 0.02),
	}

	if light.type == "spot" then
		config.OuterCone = props.OuterConeAngle or POINT_LIGHT_DEFAULTS.OuterConeAngle
		config.InnerCone = math.min(props.InnerConeAngle or POINT_LIGHT_DEFAULTS.InnerConeAngle, config.OuterCone)
		entity:AddComponent("light_spot", config)
	else
		entity:AddComponent("light_point", config)

		if props.CastShadows ~= false then
			entity:AddComponent("shadow_map_point", {NearPlane = 0.05, FarPlane = range})
		end
	end

	return entity
end

function unreal_scene.Load(map, options)
	options = options or {}
	local proj = project.Get(map.root)
	startup.Begin("unreal level parse")
	local pkg = proj:LoadPackage(
		map.path:match("Content/(.+)%.umap$") and
			"/Game/" .. map.path:match("Content/(.+)%.umap$")
	)
	local data = level.Collect(proj, pkg)
	startup.End("unreal level parse")
	scene.Clear()
	local root = Entity.New{Name = map.id, Parent = options.parent}
	root:AddComponent("transform")
	local meshes = {}
	local material_descs = {}
	local missing = {}

	local function describe_material(ref)
		if not ref then return nil end

		local material_pkg, material_export = proj:ResolveObject(ref.pkg, ref.ref)

		if not material_export then return nil end

		if material_descs[material_export] == nil then
			local ok, desc = pcall(unreal_material.Describe, proj, material_pkg, material_export)

			if not ok then
				logf(
					"unreal: failed to read material %s: %s\n",
					material_export.object_name,
					tostring(desc)
				)
			end

			material_descs[material_export] = ok and desc or false
		end

		return material_export
	end

	for _, component in ipairs(data.landscapes) do
		component.resolved_material = describe_material(component.material)
	end

	for _, decal in ipairs(data.decals) do
		decal.resolved_material = describe_material(decal.material)
	end

	startup.Begin("unreal meshes")

	for _, component in ipairs(data.meshes) do
		local mesh_pkg, mesh_export, missing_name = proj:ResolveObject(component.mesh.pkg, component.mesh.ref)

		if mesh_export then
			local mesh = meshes[mesh_export]

			if mesh == nil then
				local ok, raw, err = pcall(static_mesh.ReadRaw, mesh_pkg, mesh_export)
				local submeshes

				if ok and raw then
					ok, submeshes = pcall(upload_submeshes, mesh_export.object_name, raw)
				else
					submeshes = ok and err or raw
					ok = false
				end

				if ok then
					mesh = {
						name = mesh_export.object_name,
						raw = raw,
						submeshes = submeshes,
						slots = get_mesh_slots(mesh_pkg, mesh_pkg:ReadExport(mesh_export)),
					}
				else
					logf(
						"unreal: failed to build mesh %s: %s\n",
						mesh_export.object_name,
						tostring(submeshes)
					)
					mesh = false
				end

				meshes[mesh_export] = mesh
				tasks.Wait()
			end

			component.resolved_mesh = mesh or nil

			if mesh then
				component.resolved_materials = {}

				for i = 1, math.max(#mesh.slots, #component.materials) do
					component.resolved_materials[i] = describe_material(component.materials[i] or mesh.slots[i])
				end
			end
		elseif missing_name then
			missing[missing_name] = true
		end
	end

	startup.End("unreal meshes")

	for name in pairs(missing) do
		logf("unreal: missing package %s\n", name)
	end

	startup.Begin("unreal materials")
	local bake_queue = {}

	for _, desc in pairs(material_descs) do
		if desc and unreal_material.NeedsBake(desc) then
			bake_queue[#bake_queue + 1] = desc
		end
	end

	table.sort(bake_queue, function(a, b)
		return a.name < b.name
	end)

	for i, desc in ipairs(bake_queue) do
		for j = i, #bake_queue do
			if not unreal_material.Prefetch(bake_queue[j]) then break end
		end

		local ok, err = pcall(unreal_material.Bake, desc)

		if not ok then
			logf("unreal: failed to bake material %s: %s\n", desc.name, tostring(err))
			desc.outputs = {}
		end

		tasks.Wait()
	end

	unreal_texture.Release()
	local materials = {}

	for material_export, desc in pairs(material_descs) do
		if desc then
			local ok, material = pcall(unreal_material.Build, desc)

			if ok then
				materials[material_export] = material
			else
				logf("unreal: failed to build material %s: %s\n", desc.name, tostring(material))
			end
		end
	end

	if pkg.ue5_version == 0 then
		local lighting = {}

		for _, component in ipairs(data.meshes) do
			if component.emissive_lighting then
				for _, material_export in pairs(component.resolved_materials or {}) do
					lighting[material_export] = true
				end
			end
		end

		for _, component in ipairs(data.landscapes) do
			if component.emissive_lighting and component.resolved_material then
				lighting[component.resolved_material] = true
			end
		end

		for material_export, material in pairs(materials) do
			if not lighting[material_export] then material:SetEmitsLight(false) end
		end
	end

	startup.End("unreal materials")
	startup.Begin("unreal spawn")
	local meshes_folder = Entity.New{Name = "Meshes", Parent = root}
	meshes_folder:AddComponent("transform")
	local spawned = 0

	local function spawn(component, world, name)
		local transform = units.ToEngineTransform(world)
		local entity = Entity.New{Name = name, Parent = meshes_folder}
		local entity_transform = entity:AddComponent("transform")
		entity_transform:SetPosition(transform.position)
		entity_transform:SetRotation(transform.rotation)
		local mesh = component.resolved_mesh
		local submeshes = mesh.submeshes

		if transform.scale.x < 0 then
			mesh.mirrored_submeshes = mesh.mirrored_submeshes or upload_submeshes(mesh.name, mesh.raw, true)
			submeshes = mesh.mirrored_submeshes
			transform.scale.x = -transform.scale.x
		end

		entity_transform:SetScale(transform.scale)
		local visual = entity:AddComponent("visual")

		for i, submesh in ipairs(submeshes) do
			local material_export = component.resolved_materials[submesh.material_index + 1]
			visual:CreatePrimitiveEntity(
				submesh.polygon3d,
				material_export and materials[material_export] or nil,
				name .. "_" .. i
			)
		end

		spawned = spawned + 1

		if spawned % 256 == 0 then tasks.Wait() end
	end

	for _, component in ipairs(data.meshes) do
		if component.resolved_mesh then
			if component.instances then
				for i, world in ipairs(component.instances) do
					spawn(component, world, component.actor .. "_" .. i)
				end
			else
				spawn(component, component.world, component.actor or component.name)
			end
		end
	end

	if data.landscapes[1] then
		local landscapes_folder = Entity.New{Name = "Landscape", Parent = root}
		landscapes_folder:AddComponent("transform")

		for _, component in ipairs(data.landscapes) do
			local heightmap_pkg, heightmap_export = proj:ResolveObject(component.heightmap.pkg, component.heightmap.ref)

			if heightmap_export then
				local ok, grid = pcall(
					landscape.BuildGrid,
					component,
					heightmap_pkg,
					heightmap_export,
					options.landscape_step or LANDSCAPE_STEP
				)

				if ok then
					upload_submesh(component.name, grid)
					local transform = units.ToEngineTransform(component.world)
					local entity = Entity.New{Name = component.name, Parent = landscapes_folder}
					local entity_transform = entity:AddComponent("transform")
					entity_transform:SetPosition(transform.position)
					entity_transform:SetRotation(transform.rotation)
					entity_transform:SetScale(transform.scale)
					entity:AddComponent("visual"):CreatePrimitiveEntity(
						grid.polygon3d,
						component.resolved_material and materials[component.resolved_material] or nil,
						component.name
					)
				else
					logf("unreal: failed to build landscape %s: %s\n", component.name, tostring(grid))
				end

				tasks.Wait()
			end
		end
	end

	if data.decals[1] then
		local decals_folder = Entity.New{Name = "Decals", Parent = root}
		decals_folder:AddComponent("transform")

		for _, decal in ipairs(data.decals) do
			local material = decal.resolved_material and materials[decal.resolved_material]

			if material then
				local path = "unreal/" .. map.id .. "/" .. decal.resolved_material.object_name .. ".decal"
				Material.RegisterOverride(path, material)
				local transform = units.ToEngineTransform(decal.world)
				local entity = Entity.New{Name = decal.name, Parent = decals_folder}
				local entity_transform = entity:AddComponent("transform")
				entity_transform:SetPosition(transform.position)
				entity_transform:SetRotation(transform.rotation)
				entity_transform:SetScale(transform.scale)
				entity:AddComponent(
					"decal",
					{Projection = "objects", Material = path, SortPriority = decal.sort_order}
				)
			end
		end
	end

	for i, world in ipairs(data.player_starts) do
		local transform = units.ToEngineTransform(world)
		local entity = Entity.New{Name = "PlayerStart_" .. i, Parent = root}
		local entity_transform = entity:AddComponent("transform")
		entity_transform:SetPosition(transform.position)
		entity_transform:SetRotation(transform.rotation)
		entity:AddComponent("spawn_point", {Group = "start"})
	end

	if RENDER_3D then
		local lights_folder = Entity.New{Name = "Lights", Parent = root}
		lights_folder:AddComponent("transform")

		for _, light in ipairs(data.lights) do
			add_light(lights_folder, light)
		end

		if data.sun then
			local forward = data.sun.world[1]
			local direction = units.ToEngine(-forward[1], -forward[2], -forward[3]):GetNormalized()
			weather.SetSunDirection(direction)
		end
	end

	startup.End("unreal spawn")
	return root, data
end

return unreal_scene
