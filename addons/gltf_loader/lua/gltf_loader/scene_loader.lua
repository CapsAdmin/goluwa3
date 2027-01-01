local ffi = require("ffi")
local gltf = import("goluwa/codecs/gltf.lua")
local ktx2 = import("goluwa/codecs/ktx2.lua")
local Vec4 = import("goluwa/structs/vec4.lua")
local tasks = import("goluwa/tasks.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Texture = import("goluwa/render/texture.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Entity = import("goluwa/entities/entity.lua")
local media = import("goluwa/render3d/media/media.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local fs = import("goluwa/filesystem/fs.lua")
local cluster_stream = import("goluwa/render3d/scene/cluster_stream.lua")
local bake_scene = import("goluwa/render3d/model/cluster_stream/bake_scene.lua")
local gltf_scene_loader = {}

local function decompose_node_matrix(m)
	local sx = math.sqrt(m.m00 * m.m00 + m.m01 * m.m01 + m.m02 * m.m02)
	local sy = math.sqrt(m.m10 * m.m10 + m.m11 * m.m11 + m.m12 * m.m12)
	local sz = math.sqrt(m.m20 * m.m20 + m.m21 * m.m21 + m.m22 * m.m22)
	local det = m.m00 * (
			m.m11 * m.m22 - m.m12 * m.m21
		) - m.m01 * (
			m.m10 * m.m22 - m.m12 * m.m20
		) + m.m02 * (
			m.m10 * m.m21 - m.m11 * m.m20
		)

	if det < 0 then sz = -sz end

	local r00, r01, r02 = m.m00 / sx, m.m01 / sx, m.m02 / sx
	local r10, r11, r12 = m.m10 / sy, m.m11 / sy, m.m12 / sy
	local r20, r21, r22 = m.m20 / sz, m.m21 / sz, m.m22 / sz
	local trace = r00 + r11 + r22
	local x, y, z, w

	if trace > 0 then
		local s = math.sqrt(trace + 1) * 2
		w = 0.25 * s
		x = (r12 - r21) / s
		y = (r20 - r02) / s
		z = (r01 - r10) / s
	elseif r00 > r11 and r00 > r22 then
		local s = math.sqrt(1 + r00 - r11 - r22) * 2
		w = (r12 - r21) / s
		x = 0.25 * s
		y = (r01 + r10) / s
		z = (r02 + r20) / s
	elseif r11 > r22 then
		local s = math.sqrt(1 + r11 - r00 - r22) * 2
		w = (r20 - r02) / s
		x = (r01 + r10) / s
		y = 0.25 * s
		z = (r12 + r21) / s
	else
		local s = math.sqrt(1 + r22 - r00 - r11) * 2
		w = (r01 - r10) / s
		x = (r02 + r20) / s
		y = (r12 + r21) / s
		z = 0.25 * s
	end

	return Vec3(m.m30, m.m31, m.m32), Quat(x, y, z, w), Vec3(sx, sy, sz)
end

local function set_node_transform(transform, node)
	if node.matrix then
		local m = Matrix44()
		m.m00, m.m01, m.m02, m.m03 = node.matrix[1], node.matrix[2], node.matrix[3], node.matrix[4]
		m.m10, m.m11, m.m12, m.m13 = node.matrix[5], node.matrix[6], node.matrix[7], node.matrix[8]
		m.m20, m.m21, m.m22, m.m23 = node.matrix[9], node.matrix[10], node.matrix[11], node.matrix[12]
		m.m30, m.m31, m.m32, m.m33 = node.matrix[13], node.matrix[14], node.matrix[15], node.matrix[16]
		local position, rotation, scale = decompose_node_matrix(m)
		transform:SetPosition(position)
		transform:SetRotation(rotation)
		transform:SetScale(scale)
	else
		local t, r, s = node.translation, node.rotation, node.scale
		transform:SetPosition(Vec3(t[1], t[2], t[3]))
		transform:SetRotation(Quat(r[1], r[2], r[3], r[4]))
		transform:SetScale(Vec3(s[1], s[2], s[3]))
	end
end

local build_vertex_data = import("goluwa/render3d/model/gltf_vertices.lua").Build
local MAX_SAMPLED_MIP_LOD = 4
local KEEP_PACKED_INDEX_COUNT = 4096 * 3

local function translate_gltf_sampler(sampler_info)
	local min_filter = "linear"
	local mag_filter = "linear"
	local wrap_s = "repeat"
	local wrap_t = "repeat"

	if sampler_info then
		if
			sampler_info.minFilter == 9728 or
			sampler_info.minFilter == 9984 or
			sampler_info.minFilter == 9986
		then
			min_filter = "nearest"
		end

		if sampler_info.magFilter == 9728 then mag_filter = "nearest" end

		if sampler_info.wrapS == 33071 then
			wrap_s = "clamp_to_edge"
		elseif sampler_info.wrapS == 33648 then
			wrap_s = "mirrored_repeat"
		end

		if sampler_info.wrapT == 33071 then
			wrap_t = "clamp_to_edge"
		elseif sampler_info.wrapT == 33648 then
			wrap_t = "mirrored_repeat"
		end
	end

	return {
		min_filter = min_filter,
		mag_filter = mag_filter,
		wrap_s = wrap_s,
		wrap_t = wrap_t,
		mipmap_mode = "linear",
		max_lod = MAX_SAMPLED_MIP_LOD,
	}
end

local function load_texture(gltf_data, texture_ref, srgb, view)
	if not texture_ref then return nil end

	local texture_info = gltf_data.textures[texture_ref.index + 1]

	if not texture_info then
		print("WARNING: invalid glTF texture index:", texture_ref.index)
		return Texture.GetFallback()
	end

	local image_info = gltf_data.images[texture_info.source + 1]

	if not image_info or not image_info.path then
		print("WARNING: invalid glTF image source:", texture_info.source)
		return Texture.GetFallback()
	end

	local sampler_info = texture_info.sampler and
		gltf_data.raw.samplers and
		gltf_data.raw.samplers[texture_info.sampler + 1]
	local path = image_info.path
	local block_compressed = path:ends_with(".dds") or path:ends_with(".ktx2")
	local texture = Texture.New{
		path = path,
		cache_key = gltf_data.path .. ":" .. texture_ref.index .. (view and ":swizzled" or ""),
		format = not block_compressed and "r8g8b8a8_unorm" or nil,
		srgb = srgb,
		mip_map_levels = "auto",
		sampler = translate_gltf_sampler(sampler_info),
		stream = true,
		view = view,
	}
	tasks.Wait()
	return texture
end

-- a red/green texture cannot hold glTF metallic in blue, so two channel sources carry roughness in red, metallic in green
local TWO_CHANNEL_METALLIC_ROUGHNESS = {component_r = "zero", component_g = "r", component_b = "g", component_a = "one"}
local TWO_CHANNEL_FORMATS = {bc5_unorm_block = true, bc5_snorm_block = true}

local function is_two_channel(gltf_data, texture_ref)
	if not texture_ref then return false end

	local texture_info = gltf_data.textures[texture_ref.index + 1]
	local image_info = texture_info and gltf_data.images[texture_info.source + 1]

	if not (image_info and image_info.path and image_info.path:ends_with(".ktx2")) then
		return false
	end

	local header = ktx2.ReadFileHeader(image_info.path)
	return header ~= nil and TWO_CHANNEL_FORMATS[header.format] == true
end

local function apply_texture_transform(config, texture_ref)
	local transform = texture_ref and texture_ref.transform

	if not transform then return end

	local c, s = math.cos(transform.rotation), math.sin(transform.rotation)
	local sx, sy = transform.scale[1], transform.scale[2]
	local u = Vec4(c * sx, s * sy, transform.offset[1], 0)
	local v = Vec4(-s * sx, c * sy, transform.offset[2], 0)
	config.BaseTextureTransformU, config.BaseTextureTransformV = u, v
	config.BumpTransformU, config.BumpTransformV = u, v
end

local spec_gloss_push_constant_t = ffi.typeof("int[1]")

local function shade_spec_gloss_to_metallic_roughness(metallic_roughness_texture, spec_gloss_texture)
	metallic_roughness_texture:Shade(
		[[
			float4 spec_gloss_sample = sample_texture(TEXTURE(spec_gloss.source_tex), uv);
			float roughness = clamp(1.0 - spec_gloss_sample.a, 0.0, 1.0);
			float max_c = max(spec_gloss_sample.r, max(spec_gloss_sample.g, spec_gloss_sample.b));
			float min_c = min(spec_gloss_sample.r, min(spec_gloss_sample.g, spec_gloss_sample.b));
			float saturation = max_c > 0.0 ? (max_c - min_c) / max_c : 0.0;
			float metallic = saturation > 0.1 ? max_c : 0.0;
			return float4(0.0, roughness, metallic, 1.0);
		]],
		{
			textures = {spec_gloss_texture},
			custom_declarations = [[
				struct SpecGlossPush {
					int source_tex;
				};
[vk::push_constant] ConstantBuffer<SpecGlossPush> spec_gloss;
			]],
			push_constants = {
				size = ffi.sizeof(spec_gloss_push_constant_t),
				get_data = function(pipeline)
					return spec_gloss_push_constant_t(pipeline:GetTextureIndex(spec_gloss_texture))
				end,
			},
		}
	)
end

local function build_metallic_roughness_from_spec_gloss(gltf_data, texture_ref)
	local spec_gloss_texture = load_texture(gltf_data, texture_ref)

	if not spec_gloss_texture or type(spec_gloss_texture.Shade) ~= "function" then
		return nil
	end

	local metallic_roughness_texture = Texture.New{
		width = spec_gloss_texture:GetWidth(),
		height = spec_gloss_texture:GetHeight(),
		format = "r8g8b8a8_unorm",
		mip_map_levels = spec_gloss_texture:GetMipMapLevels() > 1 and "auto" or 1,
		image = {
			usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
		},
	}
	shade_spec_gloss_to_metallic_roughness(metallic_roughness_texture, spec_gloss_texture)
	return metallic_roughness_texture
end

local function build_material(gltf_data, material_index)
	local info = gltf_data.materials[material_index + 1]
	local config = {
		Name = info.name,
		DoubleSided = info.double_sided,
		AlphaMode = info.alpha_mode,
		AlphaCutoff = info.alpha_cutoff,
	}
	local spec_gloss = info.pbr_specular_glossiness
	local pbr = info.pbr_metallic_roughness

	if spec_gloss then
		local diffuse = spec_gloss.diffuse_factor or {1, 1, 1, 1}
		config.ColorMultiplier = Color(diffuse[1], diffuse[2], diffuse[3], diffuse[4] or 1)
		config.AlbedoTexture = load_texture(gltf_data, spec_gloss.diffuse_texture, true)

		if spec_gloss.specular_glossiness_texture then
			config.MetallicRoughnessTexture = build_metallic_roughness_from_spec_gloss(gltf_data, spec_gloss.specular_glossiness_texture)
		end

		if config.MetallicRoughnessTexture then
			config.RoughnessMultiplier = 1
			config.MetallicMultiplier = 1
		else
			config.RoughnessMultiplier = 1 - (spec_gloss.glossiness_factor or 1)
			local specular = spec_gloss.specular_factor or {0, 0, 0}
			local max_c = math.max(specular[1], specular[2], specular[3])
			local min_c = math.min(specular[1], specular[2], specular[3])
			local saturation = max_c > 0 and (max_c - min_c) / max_c or 0
			config.MetallicMultiplier = saturation > 0.1 and max_c or 0
		end
	elseif pbr then
		local base_color = pbr.base_color_factor or {1, 1, 1, 1}
		config.ColorMultiplier = Color(base_color[1], base_color[2], base_color[3], base_color[4] or 1)
		config.MetallicMultiplier = pbr.metallic_factor or 1
		config.RoughnessMultiplier = pbr.roughness_factor or 1
		config.AlbedoTexture = load_texture(gltf_data, pbr.base_color_texture, true)
		apply_texture_transform(config, pbr.base_color_texture)
		config.MetallicRoughnessTexture = load_texture(
			gltf_data,
			pbr.metallic_roughness_texture,
			false,
			is_two_channel(gltf_data, pbr.metallic_roughness_texture) and
				TWO_CHANNEL_METALLIC_ROUGHNESS or
				nil
		)
	else
		config.ColorMultiplier = Color(1, 1, 1, 1)
		config.MetallicMultiplier = 0
		config.RoughnessMultiplier = 0.5
	end

	if info.normal_texture then
		config.NormalTexture = load_texture(gltf_data, info.normal_texture)
		config.NormalMapMultiplier = info.normal_texture.scale or 1
	end

	if info.emissive_texture then
		config.EmissiveTexture = load_texture(gltf_data, info.emissive_texture, true)
		config.EmissiveTextureIsColor = true
	end

	local emissive = info.emissive_factor or {0, 0, 0}

	if
		not info.emissive_texture and
		(
			emissive[1] > 0 or
			emissive[2] > 0 or
			emissive[3] > 0
		)
	then
		config.EmissiveTexture = Texture.GetWhite()
		config.EmissiveTextureIsColor = true
	end

	local strength = info.emissive_strength or 1
	config.EmissiveMultiplier = Color(emissive[1] * strength, emissive[2] * strength, emissive[3] * strength, 1)

	if info.specular_factor then config.SpecularMultiplier = info.specular_factor end

	if info.unlit then config.Unlit = true end

	if info.clearcoat_factor then
		config.Clearcoat = info.clearcoat_factor
		config.ClearcoatRoughness = info.clearcoat_roughness_factor
	end

	if info.transmission_factor and info.transmission_factor > 0 then
		config.Refraction = info.transmission_factor
		config.IndexOfRefraction = info.ior or 1.5
		config.AbbeNumber = (info.dispersion or 0) > 0 and 20 / info.dispersion or 0
		config.RefractionThickness = (info.thickness_factor or 0) > 0 and -1 or 0

		if info.attenuation_color and info.attenuation_distance then
			config.Medium = media.GetAbsorbing(info.attenuation_color, info.attenuation_distance)
		end
	end

	return Material.New(config)
end

local function build_streamed_primitive(cache_path, material)
	local geometry = cluster_stream.LoadGeometry(cache_path)
	local vertices, vertex_count, indices, index_count = cluster_stream.BuildFallback(geometry, cluster_stream.GetFallbackLevel(geometry))
	local header = geometry.header
	local poly = Polygon3D.New()
	poly:UploadVertexArray(
		vertices,
		vertex_count,
		indices,
		index_count,
		false,
		nil,
		AABB(
			header.aabb_min[0],
			header.aabb_min[1],
			header.aabb_min[2],
			header.aabb_max[0],
			header.aabb_max[1],
			header.aabb_max[2]
		),
		"uint32_t"
	)
	poly.cluster_geometry = geometry
	return {polygon3d = poly, material = material}
end

local function get_material(gltf_data, materials, index)
	if not index then return nil end

	local material = materials[index + 1]

	if not material then
		material = build_material(gltf_data, index)
		materials[index + 1] = material
	end

	return material
end

-- mirrored is for nodes whose world matrix mirrors, which turns the winding around once more
local function build_mesh_primitives(gltf_data, mesh_index, materials, options, mirrored)
	local primitives = {}
	local raw_mesh = gltf_data.raw.meshes[mesh_index]

	if options.cluster_cache then
		local all_baked = true

		for i, raw_primitive in ipairs(raw_mesh.primitives) do
			local cache_path = bake_scene.GetCachePath(options.cluster_cache, gltf_data, mesh_index, i)

			if fs.exists(cache_path) then
				primitives[#primitives + 1] = build_streamed_primitive(cache_path, get_material(gltf_data, materials, raw_primitive.material))
			else
				all_baked = false
				options.skipped_primitives = (options.skipped_primitives or 0) + 1
			end
		end

		if all_baked or options.only_baked then return primitives end

		primitives = {}
	end

	local mesh = gltf_data.meshes[mesh_index]

	for i, primitive in ipairs(mesh.primitives) do
		if primitive.mode ~= "triangles" then
			print("WARNING: skipping non-triangle glTF primitive mode:", primitive.mode)

			goto continue
		end

		local vertices, vertex_count, aabb = build_vertex_data(
			primitive,
			primitive.material ~= nil and
				gltf.MaterialNeedsVFlip(gltf_data, primitive.material)
		)

		if not vertices then
			print(
				"WARNING: failed to build vertex data for mesh",
				mesh.name,
				"primitive",
				i,
				":",
				vertex_count
			)

			goto continue
		end

		local source, index_count, index_type = nil, vertex_count, "uint32_t"

		if primitive.indices then
			source = primitive.indices.data
			index_count = primitive.indices.count
			index_type = primitive.indices.component_type == "uint32_t" and "uint32_t" or "uint16_t"
		end

		local index_data = ffi.new(index_type .. "[?]", index_count)
		local second, third = 2, 1

		if mirrored then second, third = 1, 2 end

		for k = 0, index_count - 3, 3 do
			if source then
				index_data[k], index_data[k + 1], index_data[k + 2] = source[k], source[k + second], source[k + third]
			else
				index_data[k], index_data[k + 1], index_data[k + 2] = k, k + second, k + third
			end
		end

		local poly = Polygon3D.New()
		poly:UploadVertexArray(
			vertices,
			vertex_count,
			index_data,
			index_count,
			index_count >= KEEP_PACKED_INDEX_COUNT,
			nil,
			aabb,
			index_type
		)
		primitives[#primitives + 1] = {
			polygon3d = poly,
			material = get_material(gltf_data, materials, primitive.material),
		}

		::continue::
	end

	return primitives
end

local function is_mirrored(transform)
	local m = transform:GetWorldMatrix()
	return m.m00 * (
			m.m11 * m.m22 - m.m12 * m.m21
		) - m.m01 * (
			m.m10 * m.m22 - m.m12 * m.m20
		) + m.m02 * (
			m.m10 * m.m21 - m.m11 * m.m20
		) < 0
end

local function spawn_gpu_instanced_primitives(node_entity, node, get_primitives, mesh_name)
	local instancing = node.gpu_instancing
	local count = (
			instancing.translation and
			instancing.translation.count
		)
		or
		(
			instancing.rotation and
			instancing.rotation.count
		)
		or
		(
			instancing.scale and
			instancing.scale.count
		)
		or
		0

	for i = 0, count - 1 do
		local instance_entity = Entity.New{Name = mesh_name .. "_instance_" .. i, Parent = node_entity}
		local transform = instance_entity:AddComponent("transform")

		if instancing.translation then
			local d = instancing.translation.data
			transform:SetPosition(Vec3(d[i * 3 + 0], d[i * 3 + 1], d[i * 3 + 2]))
		end

		if instancing.rotation then
			local d = instancing.rotation.data
			transform:SetRotation(Quat(d[i * 4 + 0], d[i * 4 + 1], d[i * 4 + 2], d[i * 4 + 3]))
		end

		if instancing.scale then
			local d = instancing.scale.data
			transform:SetScale(Vec3(d[i * 3 + 0], d[i * 3 + 1], d[i * 3 + 2]))
		end

		local visual = instance_entity:AddComponent("visual")

		for prim_index, primitive in ipairs(get_primitives(is_mirrored(transform))) do
			visual:CreatePrimitiveEntity(
				primitive.polygon3d,
				primitive.material,
				mesh_name .. "_instance_" .. i .. "_" .. prim_index
			)
		end

		if i % 256 == 255 then tasks.Wait() end
	end
end

local function add_light_component(entity, info)
	local color = info.color or {1, 1, 1}
	local config = {
		Color = Color(color[1], color[2], color[3], 1),
		Range = info.range or 0,
	}
	local intensity = info.intensity or 1

	if info.type == "directional" then
		weather.SetSunRotation(entity.transform:GetWorldMatrix():GetRotation())
		return
	end

	config.Lumen = 4 * math.pi * intensity

	if info.type == "spot" then
		local spot = info.spot or {}
		config.OuterCone = math.deg(spot.outerConeAngle or math.pi / 4)
		config.InnerCone = math.deg(spot.innerConeAngle or 0)
		entity:AddComponent("light_spot", config)
	else
		entity:AddComponent("light_point", config)
	end
end

local function create_node_entities(gltf_data)
	local node_to_entity = {}

	for node_index, node in ipairs(gltf_data.nodes) do
		local entity = Entity.New{Name = node.name or ("node_" .. node_index)}
		set_node_transform(entity:AddComponent("transform"), node)
		node_to_entity[node_index] = entity
	end

	for node_index, node in ipairs(gltf_data.nodes) do
		if node.children then
			local entity = node_to_entity[node_index]

			for _, child_index in ipairs(node.children) do
				node_to_entity[child_index + 1]:SetParent(entity)
			end
		end
	end

	return node_to_entity
end

local function collect_reachable_nodes(gltf_data, root_node_indices)
	local reachable = {}

	local function mark(node_index)
		if reachable[node_index] then return end

		reachable[node_index] = true
		local node = gltf_data.nodes[node_index + 1]

		if node.children then
			for _, child_index in ipairs(node.children) do
				mark(child_index)
			end
		end
	end

	for _, node_index in ipairs(root_node_indices) do
		mark(node_index)
	end

	return reachable
end

gltf_scene_loader.build_cache = gltf_scene_loader.build_cache or {}

function gltf_scene_loader.Load(path, options)
	options = options or {}
	local cached = gltf_scene_loader.build_cache[path]
	local gltf_data, materials, mesh_primitives

	if cached then
		gltf_data, materials, mesh_primitives = cached.gltf_data, cached.materials, cached.mesh_primitives
	else
		local err
		gltf_data, err = gltf.Load(path, {lazy_meshes = true})

		if not gltf_data then return nil, err end

		materials, mesh_primitives = {}, {}
		gltf_scene_loader.build_cache[path] = {
			gltf_data = gltf_data,
			materials = materials,
			mesh_primitives = mesh_primitives,
		}
	end

	if options.cluster_cache == nil and options.name then
		local directory = cluster_stream.GetCacheDirectory(options.name)

		if fs.is_directory(directory) then
			options.cluster_cache = directory

			if options.only_baked == nil then options.only_baked = true end
		end
	end

	local scene = gltf_data.scenes[gltf_data.scene + 1]
	local root_node_indices = scene and scene.nodes or {}
	local reachable

	if options.only_node_name then
		local only_node_indices = {}

		for node_index, node in ipairs(gltf_data.nodes) do
			if node.name == options.only_node_name then
				only_node_indices[#only_node_indices + 1] = node_index - 1
			end
		end

		if not only_node_indices[1] then
			return nil, "no node named " .. options.only_node_name
		end

		reachable = collect_reachable_nodes(gltf_data, only_node_indices)
	else
		reachable = collect_reachable_nodes(gltf_data, root_node_indices)
	end

	local node_to_entity = create_node_entities(gltf_data)

	for node_index, node in ipairs(gltf_data.nodes) do
		if node.mesh ~= nil and reachable[node_index - 1] then
			local mesh_index = node.mesh + 1
			local mesh = gltf_data.meshes[mesh_index]

			local function get_primitives(mirrored)
				local key = mirrored and -mesh_index or mesh_index

				if not mesh_primitives[key] then
					mesh_primitives[key] = build_mesh_primitives(gltf_data, mesh_index, materials, options, mirrored)
					tasks.Wait()
				end

				return mesh_primitives[key]
			end

			local entity = node_to_entity[node_index]

			if node.gpu_instancing then
				spawn_gpu_instanced_primitives(entity, node, get_primitives, mesh.name or "mesh")
			else
				local visual = entity:AddComponent("visual")

				for prim_index, primitive in ipairs(get_primitives(is_mirrored(entity.transform))) do
					visual:CreatePrimitiveEntity(
						primitive.polygon3d,
						primitive.material,
						(mesh.name or "mesh") .. "_" .. prim_index
					)
				end
			end
		end
	end

	if options.skipped_primitives then
		logf(
			"gltf %s: %d primitives have no cluster stream bake in %s and were skipped\n",
			path,
			options.skipped_primitives,
			options.cluster_cache
		)
	end

	local root_entity = Entity.New{Name = options.name or path, Parent = options.parent}
	root_entity:AddComponent("transform")

	for _, root_node_index in ipairs(root_node_indices) do
		node_to_entity[root_node_index + 1]:SetParent(root_entity)
	end

	for node_index, node in ipairs(gltf_data.nodes) do
		if node.light ~= nil and reachable[node_index - 1] then
			add_light_component(node_to_entity[node_index], gltf_data.lights[node.light + 1])
		end
	end

	for node_index, node in ipairs(gltf_data.nodes) do
		if node.camera ~= nil and reachable[node_index - 1] then
			node_to_entity[node_index]:AddComponent("spawn_point", {Group = "start"})
		end
	end

	return root_entity, gltf_data
end

return gltf_scene_loader
