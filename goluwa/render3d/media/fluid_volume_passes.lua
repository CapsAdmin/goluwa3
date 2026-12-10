local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local medium_lighting = import("goluwa/render3d/media/medium_lighting.lua")
local fluid_volumes = import("goluwa/render3d/media/fluid_volumes.lua")
local fluid_volume_passes = {}
fluid_volume_passes.MAX_STEPS = 96
fluid_volume_passes.STEP_CELLS = 0.75
local LOCAL_LIGHT_LIMIT = 4
local BINDING_LIGHT_GRID = 7
fluid_volume_passes.BINDING_RECORDS = 16
local view = {}

local function ensure_view_textures()
	local size = render3d.GetRenderSize()

	if view.width == size.x and view.height == size.y then return view end

	for _, key in ipairs{"scatter", "transmittance"} do
		if view[key] then view[key]:Remove() end

		view[key] = Texture.New{
			width = size.x,
			height = size.y,
			format = "r16g16b16a16_sfloat",
			image = {usage = {"storage", "sampled"}},
			sampler = {
				min_filter = "nearest",
				mag_filter = "nearest",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		view[key]:SetDebugName("fluid view " .. key)
	end

	view.width = size.x
	view.height = size.y
	return view
end

function fluid_volume_passes.GetViewTextures()
	ensure_view_textures()
	return view.scatter, view.transmittance
end

local function atlas_descriptor(key)
	return function()
		local texture = fluid_volumes.GetAtlas()[key]
		return {
			texture:GetView(),
			texture.sampler or
			render.CreateSampler(texture:GetSamplerConfig()),
		}
	end
end

function fluid_volume_passes.GetSampledImages()
	return {
		{
			Name = "fluid_slot_depth_atlas",
			Type = "sampler3D",
			GetDescriptor = atlas_descriptor("slot_depth"),
		},
		{
			Name = "fluid_slot_visibility_atlas",
			Type = "sampler3D",
			GetDescriptor = atlas_descriptor("slot_visibility"),
		},
		{
			Name = "fluid_fields_atlas",
			Type = "sampler3D",
			GetDescriptor = function()
				local atlas = fluid_volumes.GetAtlas()
				return {
					atlas.fields:GetView(),
					atlas.fields.sampler or
					render.CreateSampler(atlas.fields:GetSamplerConfig()),
				}
			end,
		},
		{
			Name = "fluid_light_atlas",
			Type = "sampler3D",
			GetDescriptor = function()
				local atlas = fluid_volumes.GetAtlas()
				return {
					atlas.light:GetView(),
					atlas.light.sampler or
					render.CreateSampler(atlas.light:GetSamplerConfig()),
				}
			end,
		},
	}
end

function fluid_volume_passes.BindRecords(self, desc)
	local buffer = fluid_volumes.GetRecordBuffer()
	self:UpdateDescriptorSet(
		"storage_buffer",
		desc,
		fluid_volume_passes.BINDING_RECORDS,
		0,
		buffer,
		buffer:GetSize()
	)
end

function fluid_volume_passes.GetDeclarationGLSL()
	return fluid_volumes.GetDeclarationGLSL(fluid_volume_passes.BINDING_RECORDS)
end

fluid_volume_passes.simulate = {
	Name = "fluid_volumes_simulate",
	TimingGroup = "fluid volumes",
	ComputePass = true,
	OnDraw = function(self, cmd)
		fluid_volumes.Simulate(cmd)
	end,
}
local sampled_images = fluid_volume_passes.GetSampledImages()
list.insert(
	sampled_images,
	{
		Name = "froxel_gi",
		Type = "sampler3D",
		GetDescriptor = function()
			froxel_fog.EnsureResources()
			return {froxel_fog.froxels.gi:GetView(), froxel_fog.froxels.gi_sampler}
		end,
	}
)
list.insert(
	sampled_images,
	{
		Name = "froxel_gi_emitter",
		Type = "sampler3D",
		GetDescriptor = function()
			froxel_fog.EnsureResources()
			return {froxel_fog.froxels.gi_emitter:GetView(), froxel_fog.froxels.gi_emitter_sampler}
		end,
	}
)
fluid_volume_passes.view = {
	Name = "fluid_volumes_view",
	TimingGroup = "fluid volumes",
	ComputePass = true,
	StorageImages = {
		{
			Name = "out_scatter",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "fragment",
			GetTexture = function()
				return ensure_view_textures().scatter
			end,
		},
		{
			Name = "out_transmittance",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "fragment",
			GetTexture = function()
				return ensure_view_textures().transmittance
			end,
		},
	},
	SampledImages = sampled_images,
	UniformBuffers = {
		{
			Name = "fluid_data",
			Block = {
				render3d.camera_block,
				gbuffer_layout.block,
				post_source.pre_exposure_block,
				{"froxel_size", "vec2"},
				{"frame", "int"},
				{"water_distance_tex", "int"},
				{"lights", "uint64_t"},
				{"light_count", "int"},
				{"shadows", scene_lights.BuildShadowsBlockLayout()},
				medium_lighting.GetFroxelLightBlockField(),
				atmosphere.GetBlockLayout(),
			},
			Write = function(self, block)
				block.froxel_size[0] = froxel_fog.froxels.width
				block.froxel_size[1] = froxel_fog.froxels.height
				block.frame = system.GetFrameNumber()

				if
					render3d.IsWaterEnabled() and
					render3d.IsPassEnabled("water") and
					render3d.pipelines.water.framebuffers
				then
					block.water_distance_tex = self:GetTextureIndex(
						render3d.pipelines.water:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("water_distance")
					)
				else
					block.water_distance_tex = -1
				end

				medium_lighting.WriteLightsBlock(self, block)
				return block
			end,
		},
	},
	StorageBuffers = {
		{binding_index = BINDING_LIGHT_GRID},
		{binding_index = fluid_volume_passes.BINDING_RECORDS},
	},
	OnPreDraw = function(self, cmd, frame, desc)
		froxel_fog.EnsureResources()
		light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
		fluid_volume_passes.BindRecords(self, desc)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		if not fluid_volumes.HasRaymarched() then return end

		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, view.width, view.height, 1, desc, self.dynamic_offsets)
	end,
	CustomDeclarations = [[
	]] .. light_grid.GetGLSL(BINDING_LIGHT_GRID) .. fluid_volume_passes.GetDeclarationGLSL(),
	Shader = glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("fluid_data") .. screen_reconstruct.GetViewDepthGLSL("fluid_data") .. post_source.GetPreExposureGLSL("fluid_data") .. scene_lights.GetLightGLSLCode() .. medium_lighting.GetSunHelpersGLSL("fluid_data") .. atmosphere.GetGLSLDefines("fluid_data", "get_current_primary_sun_illuminance()") .. atmosphere.GetAerialPerspectiveGLSLCode() .. fluid_volumes.GetGLSL() .. [[
		float get_medium_light_visibility(int i, lights_t light, float3 world_pos, float3 L) {
			return 1.0;
		}
	]] .. medium_lighting.GetFroxelLightGLSL("fluid_data") .. medium_lighting.GetLocalLightsGLSL(
			"fluid_data",
			LOCAL_LIGHT_LIMIT,
			{
				visibility = false,
				emitters = true,
				name = "get_fluid_light_scattering",
				params = "float g, fluid_record fv, float4 slot_depth, float4 slot_visibility",
				attenuation = "fluid_light_slot_transmittance(fv, slot_depth, slot_visibility, i)",
			}
		) .. froxel_fog.GetSliceGLSL("fluid_data") .. froxel_fog.GetViewDirGLSL("fluid_data") .. [[
		#define FLUID_MAX_STEPS ]] .. fluid_volume_passes.MAX_STEPS .. [[

		#define FLUID_STEP_CELLS ]] .. string.format("%.4f", fluid_volume_passes.STEP_CELLS) .. [[

		groupshared float3 shared_sky_ambient;

		float3 fluid_ambient(float2 uv, float view_depth) {
			int3 size = textureSize(froxel_gi, 0);
			int3 id = int3(int2(uv * fluid_data.froxel_size) >> 1, int(froxel_slice_coord(view_depth)));
			id = clamp(id, int3(0), size - 1);
			float4 gi = texelFetch(froxel_gi, id, 0);
			float open_sky = gi.a < 0.0 ? 1.0 : gi.a;
			float3 probe = gi.a < 0.0 ? shared_sky_ambient : gi.rgb;
			return lerp(probe, shared_sky_ambient, open_sky) + texelFetch(froxel_gi_emitter, id, 0).rgb;
		}

		void main() {
			if (gl_LocalInvocationIndex == 0u) {
				shared_sky_ambient = ATMOSPHERE_ENABLED != 0 ? get_ground_fog_sky_ambient(get_atmosphere_camera_origin(fluid_data.camera_position.xyz)) : float3(0.0);
			}

			barrier();

			int2 id = int2(gl_GlobalInvocationID.xy);
			int2 size = imageSize(out_scatter);

			if (any((id >= size))) return;

			float2 uv = (float2(id) + 0.5) / float2(size);
			float3 view_dir = get_view_dir(uv);
			float ray_scale = length(view_dir);
			float3 ray_dir = normalize(mat3(fluid_data.inv_view) * view_dir);
			float3 origin = fluid_data.camera_position.xyz;
			int2 depth_size = textureSize(TEXTURE(fluid_data.depth_tex), 0);
			float depth = gbuffer_depth(clamp(int2(uv * float2(depth_size)), int2(0), depth_size - 1));
			float hit = depth > 0.0 ? get_view_depth(uv, depth) * ray_scale : 1e30;

			if (fluid_data.water_distance_tex != -1) {
				float air_distance = textureLod(TEXTURE(fluid_data.water_distance_tex), uv, 0.0).b;

				if (air_distance >= 0.0) hit = min(hit, air_distance);
			}

			float entries[]] .. fluid_volumes.MAX_VOLUMES .. [[];
			float exits[]] .. fluid_volumes.MAX_VOLUMES .. [[];
			int order[]] .. fluid_volumes.MAX_VOLUMES .. [[];
			int count = 0;

			for (int i = 0; i < fluid_counts.x; i++) {
				fluid_record v = fluid_records[i];

				if (v.mode != FLUID_MODE_RAYMARCH) continue;

				float t0;
				float t1;

				if (!medium_box_intersect(v.to_local, -v.half_size, v.half_size, origin, ray_dir, t0, t1)) continue;

				t0 = max(t0, 0.0);
				t1 = min(t1, hit);

				if (t1 <= t0) continue;

				int k = count;

				while (k > 0 && entries[k - 1] > t0) {
					entries[k] = entries[k - 1];
					exits[k] = exits[k - 1];
					order[k] = order[k - 1];
					k--;
				}

				entries[k] = t0;
				exits[k] = t1;
				order[k] = i;
				count++;
			}

			if (count == 0) {
				imageStore(out_scatter, id, float4(0.0, 0.0, 0.0, -1.0));
				imageStore(out_transmittance, id, float4(1.0));
				return;
			}

			float3 sun_dir = get_current_primary_sun_direction();
			float mu = dot(ray_dir, sun_dir);
			float3 sun = float3(0.0);

			if (ATMOSPHERE_ENABLED != 0) {
				float3 point = get_atmosphere_camera_origin(origin + ray_dir * entries[0]);
				sun = ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR * sample_transmittance_lut(point, sun_dir) * get_ground_fog_sun_transmittance(point, sun_dir);
			}

			uint3 h = pcg3d(uint3(id, uint(fluid_data.frame)));
			float jitter = pcg_unorm(h.x);
			float3 scattered = float3(0.0);
			float3 transmittance = float3(1.0);
			float depth_sum = 0.0;
			float weight_sum = 0.0;

			for (int k = 0; k < count; k++) {
				int index = order[k];
				fluid_record v = fluid_records[index];
				float t0 = entries[k];
				float t1 = exits[k];
				int steps = clamp(int(ceil((t1 - t0) / (v.cell * FLUID_STEP_CELLS))), 4, FLUID_MAX_STEPS);
				float dt = (t1 - t0) / float(steps);
				float3 local_origin = (v.to_local * float4(origin, 1.0)).xyz;
				float3 local_dir = (v.to_local * float4(ray_dir, 0.0)).xyz;
				float3 ambient = fluid_ambient(uv, 0.5 * (t0 + t1) / ray_scale);
				float3 volume_sun = sun * fluid_sun_transmittance(origin + ray_dir * (0.5 * (t0 + t1)), sun_dir, index, -1);
				float3 extinction_unit = v.absorption + v.scattering;

				for (int s = 0; s < steps; s++) {
					float t = t0 + (float(s) + jitter) * dt;
					float3 local = local_origin + local_dir * t;
					float3 uvw = fluid_atlas_uvw(v, local);
					float4 f = textureLod(fluid_fields_atlas, uvw, 0.0);
					float edge = fluid_edge(v, local);
					float smoke = f.x * edge;
					float flame = f.w * edge;
					float3 extinction = smoke * extinction_unit + flame * v.flame_absorption;

					if (max(extinction.x, max(extinction.y, extinction.z)) < 1e-5) continue;

					float4 l = textureLod(fluid_light_atlas, uvw, 0.0);
					float4 slot_depth = textureLod(fluid_slot_depth_atlas, uvw, 0.0);
					float4 slot_visibility = textureLod(fluid_slot_visibility_atlas, uvw, 0.0);
					float3 world = origin + ray_dir * t;
					float3 lit = volume_sun * l.z * v.sun_scattering * fluid_sun_phase(v, l, mu) + ambient * fluid_ambient_transmittance(v, l) + get_fluid_light_scattering(ray_dir, world, v.g, v, slot_depth, slot_visibility);
					float3 source = smoke * v.scattering * lit + (smoke * v.absorption + flame * v.flame_absorption) * fluid_emission(f.y);
					float3 step_transmittance = exp(-extinction * dt);
					scattered += transmittance * (source - source * step_transmittance) / max(extinction, float3(1e-6));
					float before = dot(transmittance, float3(1.0 / 3.0));
					transmittance *= step_transmittance;
					float weight = before - dot(transmittance, float3(1.0 / 3.0));
					depth_sum += weight * t;
					weight_sum += weight;
				}

				if (max(transmittance.x, max(transmittance.y, transmittance.z)) < 0.002) break;
			}

			float fluid_depth = weight_sum > 1e-5 ? depth_sum / weight_sum : -1.0;
			imageStore(out_scatter, id, float4(min(scattered * get_pre_exposure(), float3(65000.0)), fluid_depth));
			imageStore(out_transmittance, id, float4(transmittance, 1.0));
		}
	]],
}
return fluid_volume_passes
