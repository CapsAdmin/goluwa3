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

local function upload(name, submesh)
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

	startup.Begin("ut2004 bsp")

	if level.model then
		local bsp = model.Read(pkg, level.model)
		local submeshes = model.BuildSubmeshes(bsp, function(ref)
			local desc = get_material_desc(pkg, ref)

			if desc then return desc.usize, desc.vsize end

			return ut_material.DEFAULT_SIZE, ut_material.DEFAULT_SIZE
		end)
		local entity = Entity.New{Name = "BSP", Parent = root}
		entity:AddComponent("transform")
		local visual = entity:AddComponent("visual")

		for i, submesh in ipairs(submeshes) do
			local desc = get_material_desc(pkg, submesh.material)

			if not (desc and ut_material.IsInvisible(desc)) then
				visual:CreatePrimitiveEntity(
					upload("BSP_" .. i, submesh),
					get_material(desc, submesh.two_sided),
					"BSP_" .. i
				)
			end
		end
	end

	startup.End("ut2004 bsp")
	startup.Begin("ut2004 static meshes")
	local meshes = {}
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
			local mesh_pkg, mesh_export, missing_name = game.ResolveObject(pkg, props.StaticMesh)

			if mesh_export then
				local mesh = meshes[mesh_export]

				if mesh == nil then
					local ok, result = pcall(static_mesh.Read, mesh_pkg, mesh_export)

					if ok then
						mesh = result
						mesh.descs = {}

						for i, ref in ipairs(mesh.materials) do
							mesh.descs[i] = get_material_desc(mesh_pkg, ref)
						end
					else
						logf(
							"ut2004: failed to read static mesh %s: %s\n",
							mesh_export.object_name,
							tostring(result)
						)
						mesh = false
					end

					meshes[mesh_export] = mesh
				end

				if mesh then
					local transform = units.ToEngineTransform(units.ActorTransform(props))
					local mirror = transform.scale.x < 0
					local key = mirror and "mirrored_submeshes" or "submeshes"

					if not mesh[key] then
						mesh[key] = static_mesh.BuildSubmeshes(mesh, mirror)

						for _, submesh in ipairs(mesh[key]) do
							submesh.polygon3d = upload(mesh.name, submesh)
							submesh.vertices = nil
							submesh.indices = nil
						end

						tasks.Wait()
					end

					if mirror then transform.scale.x = -transform.scale.x end

					local skins = props.Skins and pkg:ReadObjectArray(props.Skins) or {}
					local entity = Entity.New{Name = export.object_name, Parent = meshes_folder}
					local entity_transform = entity:AddComponent("transform")
					entity_transform:SetPosition(transform.position)
					entity_transform:SetRotation(transform.rotation)
					entity_transform:SetScale(transform.scale)
					local visual = entity:AddComponent("visual")

					for i, submesh in ipairs(mesh[key]) do
						local slot = submesh.material_index
						local desc = skins[slot] and
							skins[slot] ~= 0 and
							get_material_desc(pkg, skins[slot]) or
							mesh.descs[slot]

						if not (desc and ut_material.IsInvisible(desc)) then
							visual:CreatePrimitiveEntity(
								submesh.polygon3d,
								get_material(desc, false),
								export.object_name .. "_" .. i
							)
						end
					end
				end
			elseif missing_name then
				missing[missing_name] = true
			end
		elseif class == "TerrainInfo" then
			startup.Begin("ut2004 terrain")
			local ok, err = pcall(function()
				local chunks = terrain.BuildChunks(terrain.Read(pkg, export))
				local entity = Entity.New{Name = export.object_name, Parent = root}
				entity:AddComponent("transform")
				local visual = entity:AddComponent("visual")

				for i, chunk in ipairs(chunks) do
					visual:CreatePrimitiveEntity(
						upload(export.object_name .. "_" .. i, chunk),
						chunk.material,
						export.object_name .. "_" .. i
					)
				end
			end)

			if not ok then
				logf("ut2004: failed to build terrain %s: %s\n", export.object_name, tostring(err))
			end

			startup.End("ut2004 terrain")
		elseif class == "PlayerStart" then
			player_starts[#player_starts + 1] = props
		elseif is_light(export, props) then
			if props.LightEffect == LE_SUNLIGHT or class == "Sunlight" then
				sun = sun or props
			else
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
