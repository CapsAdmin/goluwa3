local mtl_material = import("lua/crysis_loader/mtl_material.lua")
local cry_bending = import("lua/crysis_loader/bending.lua")
local Color = import("goluwa/structs/color.lua")
local Texture = import("goluwa/render/texture.lua")
local pvars = import("goluwa/cli/pvars.lua")
local ffi = require("ffi")
local terrain = {}
local relief = pvars.Setup2{
	key = "cry_terrain_relief",
	category = "Rendering",
	group = "Crysis",
	default = 0,
	help = "tessellated relief on Crysis terrain layers that have no height map, from their normal map integrated into heights (as the Source loader does for rock), times this. 0 is off, 1 is the relief the normals describe. Read when a level loads",
}
local height_multiplier = pvars.Setup2{
	key = "cry_terrain_height_scale",
	category = "Rendering",
	group = "Crysis",
	default = 1,
	help = "multiplies the tessellated relief of every Crysis terrain layer, the ones with Crysis' own height maps and the ones from cry_terrain_relief. Read when a level loads",
}
local get_relief_height_texture

do
	local codec = import("goluwa/codec.lua")
	local height_from_normals = import("goluwa/render/height_from_normals.lua")
	local cache = {}

	function get_relief_height_texture(normal_path)
		if cache[normal_path] == nil then
			local decoded = codec.DecodeFile(normal_path, "dds")
			local normals = Texture.New{decoded = decoded, srgb = false}
			local size = normals:GetWidth()

			if size == normals:GetHeight() and bit.band(size, size - 1) == 0 then
				local height, amount = height_from_normals.CreateHeightTexture(normals, 1 / 32, "cry_height|" .. normal_path)
				cache[normal_path] = {height = height, amount = amount}
			else
				cache[normal_path] = false
			end

			normals:Remove()
		end

		return cache[normal_path] or nil
	end
end

local get_or_create_cry_albedo_texture

do
	local AtlasNodeConstants = ffi.typeof("struct { int source; int x; int y; int span; }")
	local ATLAS_NODE_DECLARATIONS = [[
		struct CryAtlasNode {
			int source;
			int x;
			int y;
			int span;
		};
[vk::push_constant] ConstantBuffer<CryAtlasNode> atlas_node;
	]]
	local ATLAS_NODE_GLSL = [[
		static const float DIFFUSE_SCALE = ]] .. string.format("%.4f", mtl_material.DIFFUSE_SCALE) .. [[;
		static const float ALBEDO_SCALE = ]] .. string.format("%.4f", mtl_material.ALBEDO_SCALE) .. [[;
		float2 cell = uv * float(atlas_node.span) - float2(atlas_node.x, atlas_node.y);

		if (any((cell < float2(0.0))) || any((cell >= float2(1.0)))) SHADE_SKIP;

		float4 texel = sample_texture(TEXTURE(atlas_node.source), cell);
		float red = (texel.r + 0.001012) * (31.0 / 30.0);
		float3 color = float3(red, texel.g, 1.0 - red - texel.g) * 3.0 * texel.b;
		color = clamp(color * DIFFUSE_SCALE, 0.0, 1.0) * ALBEDO_SCALE;
		return float4(color, 1.0);
	]]
	local ATLAS_NODE_PLAIN_GLSL = [[
		static const float ALBEDO_SCALE = ]] .. string.format("%.4f", mtl_material.ALBEDO_SCALE) .. [[;
		float2 cell = uv * float(atlas_node.span) - float2(atlas_node.x, atlas_node.y);

		if (any((cell < float2(0.0))) || any((cell >= float2(1.0)))) SHADE_SKIP;

		float4 texel = sample_texture(TEXTURE(atlas_node.source), cell);
		return float4(texel.rgb * ALBEDO_SCALE, 1.0);
	]]
	local LINEAR_CLAMP = {
		min_filter = "linear",
		mag_filter = "linear",
		wrap_s = "clamp_to_edge",
		wrap_t = "clamp_to_edge",
	}

	function get_or_create_cry_albedo_texture(terrain)
		if terrain.albedo_texture and terrain.albedo_texture:IsValid() then
			return terrain.albedo_texture
		end

		local cover = terrain.cover
		local sector_size = cover.sector_size
		local data = ffi.cast("const uint8_t *", cover.data)
		local atlas = Texture.New{
			width = sector_size * 2 ^ cover.max_level,
			height = sector_size * 2 ^ cover.max_level,
			format = "r8g8b8a8_srgb",
			mip_map_levels = 1,
			image = {
				usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
			},
			sampler = LINEAR_CLAMP,
		}

		for i, node in ipairs(cover.nodes) do
			local source = Texture.New{
				decoded = {
					width = sector_size,
					height = sector_size,
					vulkan_format = "bc3_unorm_block",
					is_compressed = true,
					mip_count = 1,
					mip_info = {
						{
							width = sector_size,
							height = sector_size,
							depth = 1,
							size = cover.sector_bytes,
							offset = 0,
						},
					},
					data_size = cover.sector_bytes,
					data = data + node.offset,
				},
				mip_map_levels = 1,
				sampler = LINEAR_CLAMP,
			}
			local constants = AtlasNodeConstants(0, node.x, node.y, 2 ^ node.level)
			atlas:Shade(
				terrain.plain_cover_color and ATLAS_NODE_PLAIN_GLSL or ATLAS_NODE_GLSL,
				{
					textures = {source},
					load_op = i == 1 and "clear" or "load",
					custom_declarations = ATLAS_NODE_DECLARATIONS,
					push_constants = {
						size = ffi.sizeof(AtlasNodeConstants),
						get_data = function(pipeline)
							constants.source = pipeline:GetTextureIndex(source)
							return constants
						end,
					},
				}
			)
			source:Remove()
		end

		terrain.albedo_texture = atlas
		return atlas
	end
end

local function get_or_create_cry_terrain_layers(terrain)
	if terrain.detail_layers then return terrain.detail_layers end

	local Material = import("goluwa/render3d/material/material.lua")
	local layers = {}

	for i, surface_type in ipairs(terrain.surface_types) do
		if surface_type.detail_material_path then
			-- a surface material with exactly three sub materials draws them on the x, y and z dominant faces (SSurfaceType::GetMaterialOfProjection), otherwise one material covers every face
			local list = mtl_material.FromCryMTLList(surface_type.detail_material_path)
			local axes = {}

			for axis, material in ipairs(#list == 3 and list or {list[1], list[1], list[1]}) do
				local diffuse = material.cry_texture_maps and material.cry_texture_maps.Diffuse

				if diffuse then
					axes[axis] = {
						material = material,
						albedo = diffuse.resolved and
							Texture.New{path = diffuse.resolved, srgb = false} or
							material:GetAlbedoTexture(),
						scale = 1 / (surface_type.detail_scale_x * diffuse.tile_u),
						detail = (
								tonumber(material.cry_public_params.DetailTextureStrength) or
								1
							) * mtl_material.ALBEDO_SCALE,
					}
				end
			end

			local top = axes[3] or axes[1] or axes[2]

			if top then
				local side_x = axes[1] or top
				local side_z = axes[2] or top
				local material = top.material
				local detail_bump = material:GetDetailTexture()
				local height = material:HasHeightMap() and material:GetHeightTexture() or nil
				local height_scale = material:GetHeightScale()
				local normal_map = material.cry_texture_maps.Bumpmap or material.cry_texture_maps.Normalmap

				if not height and relief:Get() > 0 and normal_map and normal_map.resolved then
					local generated = get_relief_height_texture(normal_map.resolved)

					if generated then
						height = generated.height
						height_scale = generated.amount * relief:Get()
					end
				end

				layers[i] = {
					albedo = top.albedo,
					normal = material:GetNormalTexture(),
					albedo_side_x = side_x.albedo,
					normal_side_x = side_x.material:GetNormalTexture(),
					albedo_side_z = side_z.albedo,
					normal_side_z = side_z.material:GetNormalTexture(),
					height = height,
					height_scale = height_scale * height_multiplier:Get(),
					detail_bump = detail_bump,
					detail_bump_tiling = detail_bump and material:GetDetailTiling().x or nil,
					detail_bump_scale = detail_bump and material:GetDetailBumpScale() or nil,
					scale = top.scale,
					scale_side_x = side_x.scale,
					scale_side_z = side_z.scale,
					detail = top.detail,
					detail_side_x = side_x.detail,
					detail_side_z = side_z.detail,
					additive_detail = material:GetColorMultiplier():GetLuminance(),
					fade_distance = surface_type.project_axis == 2 and 128 or 2048,
					fade_distance_xy = #list == 3 and 2048 or nil,
					scatter = 0,
					roughness = 1,
					medium = material.cry_medium_density or 0,
					surface = material:GetSurfaceType(),
				}
			else
				wlog(
					"cry terrain detail material %s has no diffuse texture",
					surface_type.detail_material_path
				)
			end
		end
	end

	terrain.detail_layers = layers
	return layers
end

-- the terrain of a level in the data of the engine's heightmap source (see
-- terrain/heightmap_source.lua): the cover sectors become the color map, the surface types the layers.
-- The world of cry has x and z swapped and mirrored in the map, hence the uv.
function terrain.Translate(level_data)
	local terrain = level_data.terrain
	local has_layers = terrain.surface_indices ~= nil
	return {
		size = math.max(terrain.world_size or 0, 1),
		origin = {0, 0},
		uv = {0, -1, 1, 0},
		outside = "zero",
		max_height = terrain.heightmap_max_height,
		height = {
			width = terrain.height_sample_width,
			height = terrain.height_sample_height,
			samples = assert(terrain.height_samples),
		},
		color = get_or_create_cry_albedo_texture(terrain),
		indices = has_layers and
			{
				width = terrain.surface_slot_width,
				height = terrain.surface_slot_height,
				samples = terrain.surface_indices,
			} or
			nil,
		layers = has_layers and get_or_create_cry_terrain_layers(terrain) or nil,
		layer_blend = "passes",
		triplanar_sharpness = 16,
	}
end

-- returns parent when it added the component
function terrain.SpawnTerrain(level_data, parent)
	local source = level_data and level_data.terrain

	if not source or not source.height_data then return nil end

	local component = parent.terrain
	local spawned = component == nil
	component = component or parent:AddComponent("terrain")
	component:SetData(terrain.Translate(level_data))
	return spawned and parent or nil
end

function terrain.ApplyVegetationMaterialState(level_data)
	local Material = import("goluwa/render3d/material/material.lua")
	local terrain = level_data.terrain
	local prototypes = level_data.vegetation_prototypes

	if not prototypes then return end

	if terrain and terrain.cover then
		local texture = get_or_create_cry_albedo_texture(terrain)
		local uv = Color(0, -1 / terrain.world_size, 1 / terrain.world_size, 0)

		for _, prototype in ipairs(prototypes.list) do
			if prototype.use_terrain_color then
				for _, material_path in ipairs(prototype.material_paths) do
					for _, material in ipairs(mtl_material.FromCryMTLList(material_path)) do
						if material:GetGroundColorBlend() > 0 then
							material:SetGroundColorTexture(texture)
							material:SetGroundColorUV(uv)
						end
					end
				end
			end
		end
	end

	for _, prototype in ipairs(prototypes.list) do
		for _, material_path in ipairs(prototype.material_paths) do
			for _, material in ipairs(mtl_material.FromCryMTLList(material_path)) do
				material:SetBending(cry_bending.FromLevel(prototype))
			end
		end
	end
end

return terrain
