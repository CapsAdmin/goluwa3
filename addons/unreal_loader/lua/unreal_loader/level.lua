local ffi = require("ffi")
local units = import("lua/unreal_loader/units.lua")
local level = {}
level.MESH_COMPONENTS = {
	StaticMeshComponent = true,
	InstancedStaticMeshComponent = true,
	HierarchicalInstancedStaticMeshComponent = true,
	FoliageInstancedStaticMeshComponent = true,
	InteractiveFoliageComponent = true,
}
level.LIGHT_COMPONENTS = {
	PointLightComponent = "point",
	SpotLightComponent = "spot",
	RectLightComponent = "rect",
}
level.LEVEL_STREAMING = {
	LevelStreamingKismet = true,
	LevelStreamingAlwaysLoaded = true,
	LevelStreamingDynamic = true,
}
local IDENTITY = units.MakeTransform({0, 0, 0}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {1, 1, 1})

function level.GetProperties(project, pkg, export, depth)
	depth = depth or 0
	local props = pkg:ReadExport(export)

	if export.merged_properties then return export.merged_properties end

	local merged = props
	local template_index = export.template_index

	if template_index and template_index ~= 0 and depth < 8 then
		local template_pkg, template_export = project:ResolveObject(pkg, template_index)

		if template_export and template_export ~= export then
			local ok, template_props = pcall(level.GetProperties, project, template_pkg, template_export, depth + 1)

			if ok and template_props then
				merged = {__sources = {}}

				for k, v in pairs(template_props) do
					if k ~= "__sources" then
						merged[k] = v
						merged.__sources[k] = template_props.__sources and
							template_props.__sources[k] or
							template_pkg
					end
				end

				for k, v in pairs(props) do
					merged[k] = v
					merged.__sources[k] = nil
				end
			end
		end
	end

	export.merged_properties = merged
	return merged
end

local function relative_transform(props)
	local location = props.RelativeLocation or {x = 0, y = 0, z = 0}
	local scale = props.RelativeScale3D or {x = 1, y = 1, z = 1}
	local axes

	if props.RelativeRotation then
		local r = props.RelativeRotation
		axes = {units.RotatorAxes(r.pitch, r.yaw, r.roll)}
	else
		axes = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}
	end

	return units.MakeTransform({location.x, location.y, location.z}, axes, {scale.x, scale.y, scale.z})
end

function level.GetComponentWorld(ctx, export)
	if export.world_transform then return export.world_transform end

	local props = level.GetProperties(ctx.project, ctx.pkg, export)
	local matrix = relative_transform(props)
	local parent = props.AttachParent

	if type(parent) == "number" and parent > 0 and ctx.pkg.exports[parent] ~= export then
		matrix = units.Multiply(matrix, level.GetComponentWorld(ctx, ctx.pkg.exports[parent]))
	else
		matrix = units.Multiply(matrix, ctx.level_transform)
	end

	export.world_transform = matrix
	return matrix
end

local function is_hidden(ctx, export, props)
	if props.bVisible == false or props.bHiddenInGame == true then return true end

	local actor = ctx.pkg:GetExportOuter(export)

	if actor then
		local actor_props = ctx.pkg:ReadExport(actor)

		if actor_props.bHidden == true then return true end
	end

	return false
end

local function resolve_ref(ctx, props, key, value)
	if type(value) ~= "number" or value == 0 then return nil end

	return {pkg = props.__sources and props.__sources[key] or ctx.pkg, ref = value}
end

local function find_instance_data(pkg, export)
	local buf, stop = pkg:GetExportReader(export)
	local start = buf:GetPosition()
	local base = buf:GetBuffer()

	for offset = stop - 8, start, -4 do
		local element_size = ffi.cast("const int32_t *", base + offset)[0]

		if element_size == 64 or element_size == 80 or element_size == 128 then
			local count = ffi.cast("const int32_t *", base + offset + 4)[0]

			if count > 0 and offset + 8 + count * element_size <= stop then
				local first = ffi.cast(element_size == 128 and "const double *" or "const float *", base + offset + 8)

				if first[3] == 0 and first[7] == 0 and first[11] == 0 and first[15] == 1 then
					local instances = {}

					for i = 0, count - 1 do
						local m = ffi.cast(
							element_size == 128 and "const double *" or "const float *",
							base + offset + 8 + i * element_size
						)
						instances[i + 1] = {
							{m[0], m[1], m[2]},
							{m[4], m[5], m[6]},
							{m[8], m[9], m[10]},
							{m[12], m[13], m[14]},
						}
					end

					return instances
				end
			end
		end
	end
end

function level.Collect(project, pkg, out, level_transform, visited)
	out = out or
		{
			meshes = {},
			lights = {},
			player_starts = {},
			sun = nil,
			fog = nil,
			sublevels = {},
			landscapes = {},
			decals = {},
		}
	visited = visited or {}

	if visited[pkg] then return out end

	visited[pkg] = true
	local ctx = {project = project, pkg = pkg, level_transform = level_transform or IDENTITY}

	for _, export in ipairs(pkg.exports) do
		local class_name = export.class_name

		if level.MESH_COMPONENTS[class_name] then
			local props = level.GetProperties(project, pkg, export)

			if props.StaticMesh and props.StaticMesh ~= 0 and not is_hidden(ctx, export, props) then
				local world = level.GetComponentWorld(ctx, export)
				local overrides = {}

				for i, material in ipairs(props.OverrideMaterials or {}) do
					overrides[i] = resolve_ref(ctx, props, "OverrideMaterials", material)
				end

				local entry = {
					name = export.object_name,
					emissive_lighting = props.bUseEmissiveForStaticLighting == true,
					actor = pkg:GetObjectName(export.outer_index),
					mesh = resolve_ref(ctx, props, "StaticMesh", props.StaticMesh),
					materials = overrides,
					world = world,
				}

				if class_name ~= "StaticMeshComponent" then
					local instances = find_instance_data(pkg, export)

					if instances then
						entry.instances = {}

						for i, instance in ipairs(instances) do
							entry.instances[i] = units.Multiply(instance, world)
						end
					end
				end

				out.meshes[#out.meshes + 1] = entry
			end
		elseif level.LIGHT_COMPONENTS[class_name] then
			local props = level.GetProperties(project, pkg, export)

			if
				props.bAffectsWorld ~= false and
				props.bVisible ~= false and
				(
					props.Intensity or
					1
				) > 0
			then
				out.lights[#out.lights + 1] = {
					type = level.LIGHT_COMPONENTS[class_name],
					name = pkg:GetObjectName(export.outer_index),
					world = level.GetComponentWorld(ctx, export),
					props = props,
				}
			end
		elseif class_name == "LandscapeComponent" then
			local props = level.GetProperties(project, pkg, export)

			if
				props.HeightmapTexture and
				props.HeightmapTexture ~= 0 and
				not is_hidden(ctx, export, props)
			then
				local material = props.MaterialInstances and props.MaterialInstances[1]
				out.landscapes[#out.landscapes + 1] = {
					name = export.object_name,
					emissive_lighting = props.bUseEmissiveForStaticLighting == true,
					world = level.GetComponentWorld(ctx, export),
					heightmap = resolve_ref(ctx, props, "HeightmapTexture", props.HeightmapTexture),
					scale_bias = props.HeightmapScaleBias,
					size_quads = props.ComponentSizeQuads,
					subsection_quads = props.SubsectionSizeQuads,
					subsections = props.NumSubsections or 1,
					material = material and
						material ~= 0 and
						resolve_ref(ctx, props, "MaterialInstances", material),
				}
			end
		elseif class_name == "DecalComponent" then
			local props = level.GetProperties(project, pkg, export)

			if
				props.DecalMaterial and
				props.DecalMaterial ~= 0 and
				not is_hidden(ctx, export, props)
			then
				local size = props.DecalSize or {x = 128, y = 256, z = 256}
				out.decals[#out.decals + 1] = {
					name = pkg:GetObjectName(export.outer_index),
					world = units.Multiply(
						units.MakeTransform({0, 0, 0}, {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {size.x, size.y, size.z}),
						level.GetComponentWorld(ctx, export)
					),
					material = resolve_ref(ctx, props, "DecalMaterial", props.DecalMaterial),
					sort_order = props.SortOrder or 0,
				}
			end
		elseif class_name == "DirectionalLightComponent" then
			local props = level.GetProperties(project, pkg, export)

			if props.bAffectsWorld ~= false and (not out.sun or props.bUsedAsAtmosphereSunLight) then
				out.sun = {world = level.GetComponentWorld(ctx, export), props = props}
			end
		elseif class_name == "PlayerStart" then
			local props = pkg:ReadExport(export)

			if type(props.RootComponent) == "number" and props.RootComponent > 0 then
				out.player_starts[#out.player_starts + 1] = level.GetComponentWorld(ctx, pkg.exports[props.RootComponent])
			end
		elseif class_name == "ExponentialHeightFogComponent" then
			out.fog = out.fog or
				{
					world = level.GetComponentWorld(ctx, export),
					props = level.GetProperties(project, pkg, export),
				}
		elseif level.LEVEL_STREAMING[class_name] then
			local props = pkg:ReadExport(export)
			local world_asset = props.WorldAsset
			local package_name = type(world_asset) == "table" and
				world_asset.path:match("^([^.]+)") or
				props.PackageName

			if package_name then
				out.sublevels[#out.sublevels + 1] = {package_name = package_name, props = props}
			end
		end
	end

	for _, sublevel in ipairs(out.sublevels) do
		if not sublevel.loaded then
			sublevel.loaded = true
			local sub_pkg = project:LoadPackage(sublevel.package_name)

			if sub_pkg then
				local transform = ctx.level_transform
				local t = sublevel.props.LevelTransform

				if type(t) == "table" and t.Translation then
					local q = t.Rotation or {x = 0, y = 0, z = 0, w = 1}
					local s = t.Scale3D or {x = 1, y = 1, z = 1}
					transform = units.Multiply(
						units.MakeTransform(
							{t.Translation.x, t.Translation.y, t.Translation.z},
							{units.QuatAxes(q.x, q.y, q.z, q.w)},
							{s.x, s.y, s.z}
						),
						transform
					)
				end

				level.Collect(project, sub_pkg, out, transform, visited)
			end
		end
	end

	return out
end

return level
