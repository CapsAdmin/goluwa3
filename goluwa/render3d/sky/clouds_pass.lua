local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local VIEW_DISTANCE = 10000000
local TRACE_BLEND = 0.5

local function is_active()
	return clouds.IsActive()
end

local noise_samplers = {
	{
		Name = "cloud_base_noise",
		Type = "sampler3D",
		GetDescriptor = function()
			local t = clouds.EnsureResources()
			return {t.base_noise:GetView(), t.base_noise_sampler}
		end,
	},
	{
		Name = "cloud_detail_noise",
		Type = "sampler3D",
		GetDescriptor = function()
			local t = clouds.EnsureResources()
			return {t.detail_noise:GetView(), t.detail_noise_sampler}
		end,
	},
}
local NOISE_DECLARATIONS = [[
]]

local function cloud_block(extra)
	local block = {
		render3d.camera_block,
		atmosphere.GetBlockLayout(),
		clouds.GetBlockLayout(),
	}

	for _, field in ipairs(extra or {}) do
		block[#block + 1] = field
	end

	return block
end

local function write_cloud_block(self, block)
	atmosphere.WriteBlock(
		self,
		block,
		render3d.GetCamera():GetPosition(),
		directional_shadows.GetPrimarySunDirection(render3d.GetLights())
	)
	block.atmosphere_cloud_sky_texture_index = -1
	clouds.WriteBlock(self, block)
end

local function cloud_glsl()
	return atmosphere.GetGLSLDefines("cloud_data", "cloud_data.atmosphere_sun_disc_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. clouds.GetGLSL("cloud_data") .. [[

		float cloud_ign(float2 pixel, int frame) {
			pixel += 5.588238 * float(frame % 64);
			return frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
		}
	]]
end

local function scene_distance_glsl(block)
	return froxel_fog.GetViewDirGLSL(block) .. screen_reconstruct.GetViewDepthGLSL(block) .. [[
		float cloud_scene_distance(int2 pixel) {
			float2 uv = (float2(pixel) + 0.5) / ]] .. block .. [[.view_size;
			float2 full_size = float2(textureSize(TEXTURE(]] .. block .. [[.depth_tex), 0));
			float depth = 1.0;

			for (int i = 0; i < ]] .. clouds.VIEW_DIVISOR * clouds.VIEW_DIVISOR .. [[; i++) {
				float2 full_uv = (float2(pixel * ]] .. clouds.VIEW_DIVISOR .. [[ + int2(i % ]] .. clouds.VIEW_DIVISOR .. [[, i / ]] .. clouds.VIEW_DIVISOR .. [[)) + 0.5) / (]] .. block .. [[.view_size * ]] .. clouds.VIEW_DIVISOR .. [[.0);
				depth = min(depth, textureLod(TEXTURE(]] .. block .. [[.depth_tex), min(full_uv, 1.0 - 0.5 / full_size), 0.0).r);
			}

			return depth > 0.0 ? get_view_depth(uv, depth) * length(get_view_dir(uv)) : ]] .. string.format("%.1f", VIEW_DISTANCE) .. [[;
		}

		bool cloud_same_scene(float a, float b) {
			return abs(a - b) <= 0.1 * max(a, b);
		}
	]]
end

local noise_pass = {
	Name = "clouds_noise",
	ComputePass = true,
	ComputeInput = true,
	LocalSize = {x = 4, y = 4, z = 4},
	IsEnabled = function()
		return is_active() and not clouds.EnsureResources().noise_ready
	end,
	StorageImages = {
		{
			Name = "out_base",
			Format = "rgba8",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return clouds.EnsureResources().base_noise_storage
			end,
		},
		{
			Name = "out_detail",
			Format = "rgba8",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return clouds.EnsureResources().detail_noise_storage
			end,
		},
		{
			Name = "out_weather",
			Format = "rgba8",
			Access = "writeonly",
			DstStage = "compute",
			GetTexture = function()
				return clouds.EnsureResources().weather
			end,
		},
		{
			Name = "out_region",
			Format = "rgba8",
			Access = "writeonly",
			DstStage = "compute",
			GetTexture = function()
				return clouds.EnsureResources().region
			end,
		},
	},
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		local size = clouds.BASE_NOISE_SIZE
		self.pipeline:DispatchForSize(cmd, size, size, size, desc, self.dynamic_offsets)
		clouds.textures.noise_ready = true
	end,
	Shader = clouds.NOISE_GLSL .. [[
		static const int BASE_SIZE = ]] .. clouds.BASE_NOISE_SIZE .. [[;
		static const int DETAIL_SIZE = ]] .. clouds.DETAIL_NOISE_SIZE .. [[;
		static const int WEATHER_SIZE = ]] .. clouds.WEATHER_SIZE .. [[;
		static const int REGION_SIZE = ]] .. clouds.REGION_SIZE .. [[;
		static const float SHAPE_PERIOD = ]] .. clouds.SHAPE_PERIOD .. [[.0;

		float worley_channel(float3 p, int freq, uint seed) {
			return saturate((cloud_worley_fbm(p, int3(freq), seed) - 0.32) / 0.32);
		}

		void main() {
			int3 id = int3(gl_GlobalInvocationID);

			if (any((id >= int3(BASE_SIZE)))) return;

			{
				float3 p = (float3(id) + 0.5) / float(BASE_SIZE);
				float perlin = saturate(0.5 + 0.8 * cloud_perlin_fbm(p, int3(4), 6, 0u));
				float worley = cloud_worley_fbm(p, int3(4), 10u);
				float perlin_worley = saturate(remap(perlin, worley - 1.0, 1.0, 0.0, 1.0));
				float small_perlin = saturate(0.5 + 0.8 * cloud_perlin_fbm(p, int3(8), 5, 160u));
				float small_worley = cloud_worley_fbm(p, int3(8), 170u);
				float small = saturate(remap(small_perlin, small_worley - 1.0, 1.0, 0.0, 1.0));
				float cells = worley_channel(p, 8, 20u);
				imageStore(out_base, id, float4(
					saturate((perlin_worley - 0.54) / 0.26),
					cells,
					cells * 0.625 + worley_channel(p, 16, 30u) * 0.25 + worley_channel(p, 32, 40u) * 0.125,
					saturate((small - 0.54) / 0.26)
				));
			}

			if (all((id < int3(DETAIL_SIZE)))) {
				float3 p = (float3(id) + 0.5) / float(DETAIL_SIZE);
				imageStore(out_detail, id, float4(
					worley_channel(p, 2, 50u),
					worley_channel(p, 4, 60u),
					worley_channel(p, 8, 70u),
					1.0
				));
			}

			int tiles = WEATHER_SIZE / BASE_SIZE;

			if (id.z < tiles * tiles) {
				int2 pixel = id.xy + int2(id.z % tiles, id.z / tiles) * BASE_SIZE;
				float3 p = float3((float2(pixel) + 0.5) / float(WEATHER_SIZE), 0.0);
				float patches = saturate(0.5 + 0.9 * cloud_perlin_fbm(p, int3(3, 3, 1), 5, 80u));
				float cells = cloud_worley_fbm(p, int3(6, 6, 1), 90u);
				float coverage = saturate(lerp(patches, cells, 0.35) * 1.15 - 0.075);
				float height = saturate(0.5 + 0.9 * cloud_perlin_fbm(p, int3(5, 5, 1), 3, 100u));
				float3 warp = float3(
					cloud_perlin_fbm(p, int3(3, 3, 1), 3, 110u),
					cloud_perlin_fbm(p, int3(3, 3, 1), 3, 120u),
					0.0
				) * 0.06;
				float fibres = saturate(0.5 + 1.1 * cloud_perlin_fbm(p + warp, int3(3, 28, 1), 4, 130u));
				float veil = saturate(0.5 + 1.0 * cloud_perlin_fbm(p, int3(4, 4, 1), 3, 140u));
				float base = saturate(0.5 + 1.1 * cloud_perlin_fbm(p, int3(8, 8, 1), 3, 150u));
				imageStore(out_weather, pixel, float4(coverage, height, fibres * lerp(0.4, 1.0, veil), base));
			}

			int region_tiles = REGION_SIZE / BASE_SIZE;

			if (id.z < region_tiles * region_tiles) {
				int2 pixel = id.xy + int2(id.z % region_tiles, id.z / region_tiles) * BASE_SIZE;
				float2 p = (float2(pixel) + 0.5) / float(REGION_SIZE);
				// cells in tiles of the shape noise: the slice moves over 3 (unlike a sideways warp it keeps vertical columns of the noise vertical), the rest over 4 to 24
				float slice = cloud_region_noise(p, SHAPE_PERIOD / 3.0, 1u) * 1.5;
				float small = smoothstep(-0.2, 0.2, cloud_region_noise(p, SHAPE_PERIOD / 12.0, 2u) + 0.5 * cloud_region_noise(p, SHAPE_PERIOD / 6.0, 3u));
				float coverage = (cloud_region_noise(p, SHAPE_PERIOD / 24.0, 4u) + 0.6 * cloud_region_noise(p, SHAPE_PERIOD / 12.0, 5u) + 0.35 * cloud_region_noise(p, SHAPE_PERIOD / 6.0, 6u)) * 2.3;
				float shallow = smoothstep(-0.25, 0.25, cloud_region_noise(p, SHAPE_PERIOD / 8.0, 7u) + 0.5 * cloud_region_noise(p, SHAPE_PERIOD / 4.0, 8u));
				imageStore(out_region, pixel, float4(slice * 0.25 + 0.5, small, coverage * 0.25 + 0.5, shallow));
			}
		}
	]],
}
local shadow_pass = {
	Name = "clouds_shadow",
	ComputePass = true,
	ComputeInput = true,
	IsEnabled = is_active,
	StorageImages = {
		{
			Name = "out_shadow",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "fragment",
			GetTexture = function()
				return clouds.EnsureResources().shadow
			end,
		},
	},
	SampledImages = noise_samplers,
	UniformBuffers = {
		{
			Name = "cloud_data",
			Block = cloud_block{
				{"shadow_right", "vec4"},
				{"shadow_up", "vec4"},
				{"shadow_dir", "vec4"},
				{"shadow_center", "vec4"},
			},
			Write = function(self, block)
				write_cloud_block(self, block)
				local frame = clouds.UpdateShadowFrame(render3d.GetCamera():GetPosition())
				frame.right:CopyToFloatPointer(block.shadow_right)
				block.shadow_right[3] = clouds.SHADOW_EXTENT
				frame.up:CopyToFloatPointer(block.shadow_up)
				frame.dir:CopyToFloatPointer(block.shadow_dir)
				block.shadow_dir[3] = frame.distance
				frame.center:CopyToFloatPointer(block.shadow_center)
				return block
			end,
		},
	},
	OnPreDraw = function(self, cmd)
		clouds.GenerateNoiseMips(cmd)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, clouds.SHADOW_SIZE, clouds.SHADOW_SIZE, 1, desc, self.dynamic_offsets)
		clouds.textures.shadow_ready = true
	end,
	CustomDeclarations = [[
	]] .. NOISE_DECLARATIONS,
	Shader = cloud_glsl() .. [[
		void main() {
			int2 id = int2(gl_GlobalInvocationID.xy);
			int2 size = imageSize(out_shadow);

			if (any((id >= size))) return;

			float2 uv = (float2(id) + 0.5) / float2(size) - 0.5;
			float3 dir = cloud_data.shadow_dir.xyz;
			float distance = cloud_data.shadow_dir.w;
			float3 origin = cloud_data.shadow_center.xyz + (cloud_data.shadow_right.xyz * uv.x + cloud_data.shadow_up.xyz * uv.y) * cloud_data.shadow_right.w + dir * distance;
			float front;
			float back;
			float od = cloud_march_optical_depth(origin, -dir, distance * 1.5, 0.5, front, back);

			if (od <= 0.0) {
				imageStore(out_shadow, id, float4(0.0));
				return;
			}

			imageStore(out_shadow, id, float4(front * 0.001, od / max(back - front, 1.0), od, 0.0));
		}
	]],
}
local rain_pass = {
	Name = "clouds_rain",
	ComputePass = true,
	ComputeInput = true,
	IsEnabled = clouds.IsRainActive,
	StorageImages = {
		{
			Name = "out_rain",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "all_commands",
			GetTexture = function()
				return clouds.EnsureResources().rain
			end,
		},
	},
	SampledImages = noise_samplers,
	UniformBuffers = {
		{
			Name = "cloud_data",
			Block = cloud_block{
				{"rain_area", "vec4"},
				{"rain_dir", "vec4"},
				{"rain_depth", "vec4"},
			},
			Write = function(self, block)
				write_cloud_block(self, block)
				local frame = clouds.UpdateRainFrame(render3d.GetCamera():GetPosition())
				block.rain_area[0] = frame.min_x
				block.rain_area[1] = frame.min_z
				block.rain_area[2] = clouds.RAIN_EXTENT
				block.rain_area[3] = frame.ground
				frame.dir:CopyToFloatPointer(block.rain_dir)
				block.rain_dir[3] = frame.length
				block.rain_depth[0] = clouds.RAIN_DEPTH_MIN
				block.rain_depth[1] = clouds.RAIN_DEPTH_FULL
				block.rain_depth[2] = atmosphere.SEA_LEVEL_HEIGHT + frame.top * atmosphere.METERS_TO_UNITS
				return block
			end,
		},
	},
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, clouds.RAIN_SIZE, clouds.RAIN_SIZE, 1, desc, self.dynamic_offsets)
		clouds.textures.rain_ready = true
	end,
	CustomDeclarations = NOISE_DECLARATIONS,
	Shader = cloud_glsl() .. [[
		// drops of different sizes fall at different speeds and the wind parts them, so a shower's edge is soft
		static const float RAIN_SPREAD_TEXELS = 1.5;

		void main() {
			int2 id = int2(gl_GlobalInvocationID.xy);
			int2 size = imageSize(out_rain);

			if (any((id >= size))) return;

			float2 xz = cloud_data.rain_area.xy + (float2(id) + 0.5) / float2(size) * cloud_data.rain_area.z;
			float3 dir = cloud_data.rain_dir.xyz;
			float spread = cloud_data.rain_area.z / float(size.x) * RAIN_SPREAD_TEXELS;
			float share = 0.0;
			float base = 0.0;

			for (int i = 0; i < 5; i++) {
				float2 offset = i == 0 ? float2(0.0) : float2(i == 1 ? 1.0 : i == 2 ? -1.0 : 0.0, i == 3 ? 1.0 : i == 4 ? -1.0 : 0.0) * spread;
				float3 origin = float3(xz.x + offset.x, cloud_data.rain_area.w, xz.y + offset.y);
				float front;
				float back;
				float s = smoothstep(cloud_data.rain_depth.x, cloud_data.rain_depth.y, cloud_march_optical_depth(origin, dir, cloud_data.rain_dir.w, 0.5, front, back));

				if (s > 0.0) {
					share += s;
					base += s * cloud_altitude(cloud_ray(origin, dir), front) * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
				}
			}

			imageStore(out_rain, id, float4(share / 5.0, share > 0.0 ? min(base / share, cloud_data.rain_depth.z) : cloud_data.rain_depth.z, 0.0, 0.0));
		}
	]],
}
local sky_pass = {
	Name = "clouds_sky",
	ComputePass = true,
	IsEnabled = is_active,
	StorageImages = {
		{
			Name = "out_sky",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "fragment",
			GetTexture = function()
				return clouds.EnsureResources().sky
			end,
		},
	},
	SampledImages = noise_samplers,
	UniformBuffers = {
		{
			Name = "cloud_data",
			Block = cloud_block(),
			Write = function(self, block)
				write_cloud_block(self, block)
				return block
			end,
		},
	},
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, clouds.SKY_WIDTH, clouds.SKY_HEIGHT, 1, desc, self.dynamic_offsets)
		clouds.textures.sky_ready = true
	end,
	CustomDeclarations = [[
	]] .. NOISE_DECLARATIONS,
	Shader = cloud_glsl() .. [[
		void main() {
			int2 id = int2(gl_GlobalInvocationID.xy);
			int2 size = imageSize(out_sky);

			if (any((id >= size))) return;

			float2 uv = (float2(id) + 0.5) / float2(size);
			float azimuth = (uv.x - 0.5) * 2.0 * PI;
			float s = (uv.y - 0.5) * 2.0;
			float elevation = sign(s) * s * s * 0.5 * PI;
			float3 dir = float3(cos(azimuth) * cos(elevation), sin(elevation), sin(azimuth) * cos(elevation));
			float3 origin = cloud_data.camera_position.xyz;
			float depth;
			float4 c = cloud_march(origin, dir, ]] .. string.format("%.1f", VIEW_DISTANCE) .. [[, cloud_ign(float2(id), cloud_data.cloud_frame), 0.5, depth);

			if (c.a >= 1.0) {
				imageStore(out_sky, id, float4(0.0, 0.0, 0.0, 1.0));
				return;
			}

			float3 air_transmittance;
			float3 air = integrate_scattering(get_atmosphere_camera_origin(origin), dir, 0.0, depth * 0.001, ATMOSPHERE_SKY_SUN_DIRECTION, 8, float2(1.0), 1.0, air_transmittance);
			imageStore(out_sky, id, float4(((1.0 - c.a) * air + air_transmittance * c.rgb) * CLOUD_RADIANCE_SCALE, c.a));
		}
	]],
}
local trace_pass = {
	Name = "clouds_trace",
	ComputePass = true,
	IsEnabled = is_active,
	StorageImages = {
		{
			Name = "out_trace",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "compute",
			GetTexture = function()
				return clouds.EnsureViewResources(render3d.GetRenderSize()).trace
			end,
		},
		{
			Name = "out_depth",
			Format = "rg32f",
			Access = "writeonly",
			DstStage = "compute",
			GetTexture = function()
				return clouds.EnsureViewResources(render3d.GetRenderSize()).trace_depth
			end,
		},
	},
	SampledImages = noise_samplers,
	UniformBuffers = {
		{
			Name = "cloud_data",
			Block = cloud_block{
				gbuffer_layout.block,
				{"view_size", "vec2"},
				{"trace_offset", "ivec2"},
			},
			Write = function(self, block)
				write_cloud_block(self, block)
				local t = clouds.textures
				block.view_size[0] = t.view_width
				block.view_size[1] = t.view_height
				local k = (clouds.frame or 0) % 4
				block.trace_offset[0] = (k == 1 or k == 2) and 1 or 0
				block.trace_offset[1] = (k == 1 or k == 3) and 1 or 0
				return block
			end,
		},
	},
	OnPreDraw = function()
		clouds.frame = (clouds.frame or 0) + 1
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		local t = clouds.textures
		self.pipeline:DispatchForSize(cmd, t.trace_width, t.trace_height, 1, desc, self.dynamic_offsets)
	end,
	CustomDeclarations = [[
	]] .. NOISE_DECLARATIONS,
	Shader = cloud_glsl() .. scene_distance_glsl("cloud_data") .. [[
		void main() {
			int2 id = int2(gl_GlobalInvocationID.xy);

			if (any((id >= imageSize(out_trace)))) return;

			int2 pixel = min(id * 2 + cloud_data.trace_offset, int2(cloud_data.view_size) - 1);
			float2 uv = (float2(pixel) + 0.5) / cloud_data.view_size;
			float3 dir = normalize(mat3(cloud_data.inv_view) * get_view_dir(uv));
			float t_max = cloud_scene_distance(pixel);
			float cloud_depth;
			float4 c = cloud_march(cloud_data.camera_position.xyz, dir, t_max, cloud_ign(float2(id), cloud_data.cloud_frame), 1.0, cloud_depth);
			imageStore(out_trace, id, float4(c.rgb * CLOUD_RADIANCE_SCALE, c.a));
			imageStore(out_depth, id, float4(cloud_depth, t_max, 0.0, 0.0));
		}
	]],
}
local reconstruct_pass = {
	Name = "clouds_reconstruct",
	ComputePass = true,
	IsEnabled = is_active,
	StorageImages = {
		{
			Name = "out_view",
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = "fragment",
			GetTexture = function()
				local t = clouds.textures
				return t["view" .. t.view_current]
			end,
		},
		{
			Name = "out_depth",
			Format = "rg32f",
			Access = "writeonly",
			DstStage = "fragment",
			GetTexture = function()
				local t = clouds.textures
				return t["view_depth" .. t.view_current]
			end,
		},
	},
	UniformBuffers = {
		{
			Name = "reconstruct_data",
			Block = {
				render3d.camera_block,
				render3d.prev_camera_block,
				gbuffer_layout.block,
				{"view_size", "vec2"},
				{"trace_offset", "ivec2"},
				{"trace_tex", "int"},
				{"trace_depth_tex", "int"},
				{"history_tex", "int"},
				{"history_depth_tex", "int"},
				{"history_valid", "int"},
				{"trace_blend", "float"},
			},
			Write = function(self, block)
				local t = clouds.textures
				block.view_size[0] = t.view_width
				block.view_size[1] = t.view_height
				local k = (clouds.frame or 0) % 4
				block.trace_offset[0] = (k == 1 or k == 2) and 1 or 0
				block.trace_offset[1] = (k == 1 or k == 3) and 1 or 0
				block.trace_tex = self:GetTextureIndex(t.trace)
				block.trace_depth_tex = self:GetTextureIndex(t.trace_depth)
				local previous = 3 - t.view_current
				block.history_valid = t.view_valid and 1 or 0
				block.history_tex = t.view_valid and self:GetTextureIndex(t["view" .. previous]) or -1
				block.history_depth_tex = t.view_valid and self:GetTextureIndex(t["view_depth" .. previous]) or -1
				block.trace_blend = TRACE_BLEND
				return block
			end,
		},
	},
	OnPreDraw = function()
		local t = clouds.textures
		t.view_current = 3 - t.view_current
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		local t = clouds.textures
		self.pipeline:DispatchForSize(cmd, t.view_width, t.view_height, 1, desc, self.dynamic_offsets)
		t.view_valid = true
	end,
	Shader = scene_distance_glsl("reconstruct_data") .. [[
		float4 sample_history(float2 uv) {
			float2 size = reconstruct_data.view_size;
			float2 position = uv * size;
			float2 center = floor(position - 0.5) + 0.5;
			float2 f = position - center;
			float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
			float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
			float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
			float2 w3 = f * f * (-0.5 + 0.5 * f);
			float2 w12 = w1 + w2;
			float2 tc0 = (center - 1.0) / size;
			float2 tc3 = (center + 2.0) / size;
			float2 tc12 = (center + w2 / w12) / size;
			float4 result =
				textureLod(TEXTURE(reconstruct_data.history_tex), float2(tc12.x, tc0.y), 0.0) * (w12.x * w0.y) +
				textureLod(TEXTURE(reconstruct_data.history_tex), float2(tc0.x, tc12.y), 0.0) * (w0.x * w12.y) +
				textureLod(TEXTURE(reconstruct_data.history_tex), tc12, 0.0) * (w12.x * w12.y) +
				textureLod(TEXTURE(reconstruct_data.history_tex), float2(tc3.x, tc12.y), 0.0) * (w3.x * w12.y) +
				textureLod(TEXTURE(reconstruct_data.history_tex), float2(tc12.x, tc3.y), 0.0) * (w12.x * w3.y);
			return max(result / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y), float4(0.0));
		}

		void main() {
			int2 pixel = int2(gl_GlobalInvocationID.xy);
			int2 size = int2(reconstruct_data.view_size);

			if (any((pixel >= size))) return;

			int2 trace_size = textureSize(TEXTURE(reconstruct_data.trace_tex), 0);
			int2 trace_id = min(pixel / 2, trace_size - 1);
			bool traced = all(equal(pixel & 1, reconstruct_data.trace_offset));
			float scene = cloud_scene_distance(pixel);
			float4 low = float4(1e30);
			float4 high = float4(-1e30);
			float4 sum = float4(0.0);
			float depth_sum = 0.0;
			float weight_sum = 0.0;
			float4 nearest = float4(0.0, 0.0, 0.0, 1.0);
			float2 nearest_depth = float2(scene, 1e30);

			for (int i = 0; i < 9; i++) {
				int2 id = clamp(trace_id + int2(i % 3, i / 3) - 1, int2(0), trace_size - 1);
				float4 v = texelFetch(TEXTURE(reconstruct_data.trace_tex), id, 0);
				float2 d = texelFetch(TEXTURE(reconstruct_data.trace_depth_tex), id, 0).rg;
				float mismatch = abs(d.y - scene) / max(d.y, scene);

				if (mismatch < nearest_depth.y) {
					nearest = v;
					nearest_depth = float2(d.x, mismatch);
				}

				if (!cloud_same_scene(d.y, scene)) continue;

				low = min(low, v);
				high = max(high, v);
				float2 offset = abs(float2(min(id * 2 + reconstruct_data.trace_offset, size - 1) - pixel));
				float w = max(1.0 - offset.x * 0.5, 0.001) * max(1.0 - offset.y * 0.5, 0.001);
				sum += v * w;
				depth_sum += d.x * w;
				weight_sum += w;
			}

			float4 current = nearest;
			float current_depth = nearest_depth.x;

			if (traced) {
				current = texelFetch(TEXTURE(reconstruct_data.trace_tex), trace_id, 0);
				current_depth = texelFetch(TEXTURE(reconstruct_data.trace_depth_tex), trace_id, 0).r;
			} else if (weight_sum > 0.0) {
				current = sum / weight_sum;
				current_depth = depth_sum / weight_sum;
			}

			if (weight_sum == 0.0) {
				low = current;
				high = current;
			}

			float4 result = current;
			float result_depth = current_depth;

			if (reconstruct_data.history_valid != 0) {
				float2 uv = (float2(pixel) + 0.5) / reconstruct_data.view_size;
				float3 world = reconstruct_data.camera_position.xyz + normalize(mat3(reconstruct_data.inv_view) * get_view_dir(uv)) * current_depth;
				float4 clip = reconstruct_data.prev_projection * reconstruct_data.prev_view * float4(world, 1.0);
				float2 previous = clip.xy / clip.w * 0.5 + 0.5;

				if (clip.w > 0.0 && all((previous >= float2(0.0))) && all((previous <= float2(1.0)))) {
					float4 history_scene = textureGather(TEXTURE(reconstruct_data.history_depth_tex), previous, 1);

					if (cloud_same_scene(history_scene.x, scene) && cloud_same_scene(history_scene.y, scene) && cloud_same_scene(history_scene.z, scene) && cloud_same_scene(history_scene.w, scene)) {
						float4 history = sample_history(previous);
						float history_depth = textureLod(TEXTURE(reconstruct_data.history_depth_tex), previous, 0.0).r;

						if (traced) {
							result = lerp(clamp(history, low, high), current, reconstruct_data.trace_blend);
						} else {
							result = clamp(history, low - 0.05 * (high - low), high + 0.05 * (high - low));
							result_depth = history_depth;
						}
					}
				}
			}

			imageStore(out_view, pixel, result);
			imageStore(out_depth, pixel, float4(result_depth, scene, 0.0, 0.0));
		}
	]],
}
return RenderPass.RegisterPass{
	Name = "clouds",
	Pipelines = {noise_pass, shadow_pass, rain_pass, sky_pass, trace_pass, reconstruct_pass},
}
