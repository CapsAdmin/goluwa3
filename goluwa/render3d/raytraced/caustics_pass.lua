local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local surface_lighting = import("goluwa/render3d/lighting/surface_lighting.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local caustics = import("goluwa/render3d/raytraced/caustics.lua")

if not optical_rays.RAY_QUERY then
	return RenderPass.RegisterPass{
		Name = "caustics",
		Optional = true,
		Requires = {"lighting"},
		Pipelines = {},
	}
end

local PHOTON_LOCAL_SIZE = {x = 64, y = 1, z = 1}
local PHOTON_ROW = 65536
local BINDING_RAW = 2
local BINDING_LIGHT_GRID = 5
local SCENE_BINDINGS = {scene = 6, hit = 30, materials = 8}

local function attachment(name, framebuffer, index)
	return render3d.pipelines[name]:GetFramebuffer(framebuffer):GetAttachment(index)
end

local function raw_buffer(cmd)
	local size = render3d.GetRenderSize()
	return caustics.GetBuffer("screen", cmd, size.x, size.y)
end

local function bind_raw(self, cmd, frame, desc)
	local buffer = raw_buffer(cmd)
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_RAW, 0, buffer, buffer:GetSize())
end

local function dispatch_after_raw(self, cmd, fb, frame, desc)
	caustics.Barrier(cmd, "screen")
	self:UploadConstants()
	self.pipeline:DispatchForSize(cmd, fb.width, fb.height, 1, desc, self.dynamic_offsets)
end

local function is_enabled()
	return caustics.HasCasters()
end

local function filter_pass(name, vertical)
	return {
		Name = name,
		ComputePass = true,
		IsEnabled = is_enabled,
		ColorFormat = vertical and
			{{"r16g16b16a16_sfloat", {name, "rgba"}}} or
			{
				{"r16g16b16a16_sfloat", {name .. "_narrow", "rgba"}},
				{"r16g16b16a16_sfloat", {name .. "_wide", "rgba"}},
			},
		FramebufferCount = 1,
		StorageImages = vertical and
			{
				{
					Name = "out_caustics",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = name,
					DstStage = "compute",
				},
			} or
			{
				{
					Name = "out_narrow",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = name .. "_narrow",
					DstStage = "compute",
				},
				{
					Name = "out_wide",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = name .. "_wide",
					DstStage = "compute",
				},
			},
		StorageBuffers = {{binding_index = BINDING_RAW}},
		OnPreDraw = bind_raw,
		OnDraw = dispatch_after_raw,
		UniformBuffers = {
			{
				Name = "filter_data",
				Block = {
					gbuffer_layout.block,
					render3d.camera_block,
					{"narrow_tex", "int"},
					{"wide_tex", "int"},
					{"radius", "int"},
					{"photons", "float"},
				},
				Write = function(self, block)
					block.narrow_tex = vertical and self:GetTextureIndex(attachment("caustics_filter_h", 1, 1)) or -1
					block.wide_tex = vertical and self:GetTextureIndex(attachment("caustics_filter_h", 1, 2)) or -1
					block.radius = caustics.filter_radius:Get()
					block.photons = caustics.filter_photons:Get()
					return block
				end,
			},
		},
		CustomDeclarations = (
				vertical and
				[[
		]] or
				[[
		]]
			) .. caustics.GetBufferDeclarationGLSL(BINDING_RAW),
		Shader = compute_helpers.GetScreenHelpersGLSL() .. glsl_common.GetEdgeWeightsGLSL() .. gbuffer_layout.GetDecodeGLSL("filter_data") .. screen_reconstruct.GetWorldPosFromUVGLSL("filter_data") .. [[
			#define VERTICAL ]] .. (
				vertical and
				"1" or
				"0"
			) .. [[

			#define FIXED_POINT ]] .. string.format("%.1f", caustics.FIXED_POINT) .. [[

			#define NARROW_SIGMA 1.0

			void main() {
				int2 pos = get_screen_pos();
				#if VERTICAL
				int2 size = imageSize(out_caustics);
				#else
				int2 size = imageSize(out_narrow);
				#endif

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float depth = gbuffer_depth(pos);
				float4 narrow = float4(0.0);
				float4 wide = float4(0.0);
				float narrow_total = 0.0;
				float wide_total = 0.0;

				if (depth > 0.0) {
					float3 P = get_world_pos((float2(pos) + 0.5) / float2(size), depth);
					float3 N = gbuffer_normal(pos);
					float plane_tolerance = 0.01 * filter_data.view_scale + 0.005 * distance(P, filter_data.camera_position.xyz);
					int radius = max(filter_data.radius, 2);
					float wide_sigma = float(radius) * 0.5;

					for (int i = -radius; i <= radius; i++) {
						int2 q = pos + (VERTICAL != 0 ? int2(0, i) : int2(i, 0));

						if (any((q < int2(0))) || any((q >= size))) continue;

						float w = 1.0;

						if (i != 0) {
							float q_depth = gbuffer_depth(q);

							if (q_depth <= 0.0) continue;

							float3 Q = get_world_pos((float2(q) + 0.5) / float2(size), q_depth);
							w = edge_plane_weight(N, P, Q, plane_tolerance) * edge_normal_weight(N, gbuffer_normal(q), 8.0);
						}

						float x = float(i * i);
						float w_narrow = w * exp(-0.5 * x / (NARROW_SIGMA * NARROW_SIGMA));
						float w_wide = w * exp(-0.5 * x / (wide_sigma * wide_sigma));
						#if VERTICAL
						float4 q_narrow = texelFetch(TEXTURE(filter_data.narrow_tex), q, 0);
						float4 q_wide = texelFetch(TEXTURE(filter_data.wide_tex), q, 0);
						#else
						uint index = uint(q.y * size.x + q.x) * 4u;
						float4 q_narrow = float4(float3(caustic_raw[index], caustic_raw[index + 1u], caustic_raw[index + 2u]) / FIXED_POINT, float(caustic_raw[index + 3u]));
						float4 q_wide = q_narrow;
						#endif
						narrow += float4(q_narrow.rgb, q_narrow.a) * w_narrow;
						wide += float4(q_wide.rgb, q_wide.a) * w_wide;
						narrow_total += w_narrow;
						wide_total += w_wide;
					}
				}

				narrow.rgb = narrow_total > 0.0 ? narrow.rgb / narrow_total : float3(0.0);
				wide.rgb = wide_total > 0.0 ? wide.rgb / wide_total : float3(0.0);
				#if VERTICAL
				uint index = uint(pos.y * size.x + pos.x) * 4u;
				caustic_raw[index] = 0u;
				caustic_raw[index + 1u] = 0u;
				caustic_raw[index + 2u] = 0u;
				caustic_raw[index + 3u] = 0u;
				imageStore(out_caustics, pos, float4(lerp(wide.rgb, narrow.rgb, smoothstep(0.25 * filter_data.photons, filter_data.photons, narrow.a)), wide.a));
				#else
				imageStore(out_narrow, pos, narrow);
				imageStore(out_wide, pos, wide);
				#endif
			}
		]],
	}
end

return RenderPass.RegisterPass{
	Name = "caustics",
	Optional = true,
	Requires = {"lighting"},
	Pipelines = {
		{
			Name = "caustics_photons",
			ComputePass = true,
			IsEnabled = is_enabled,
			LocalSize = PHOTON_LOCAL_SIZE,
			StorageBuffers = {{binding_index = BINDING_LIGHT_GRID}, {binding_index = BINDING_RAW}},
			DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
			OnPreDraw = function(self, cmd, frame, desc)
				light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
				scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
				bind_raw(self, cmd, frame, desc)

				if caustics.world:Get() then caustics.GetWorldGrid(cmd) end
			end,
			OnDraw = function(self, cmd, fb, frame, desc)
				caustics.Barrier(cmd, "screen")

				if caustics.world:Get() then caustics.Barrier(cmd, "world") end

				self:UploadConstants()

				if self.photon_count > 0 then
					self.pipeline:DispatchForSize(
						cmd,
						PHOTON_ROW,
						math.ceil(self.photon_count / PHOTON_ROW),
						1,
						desc,
						self.dynamic_offsets
					)
				end
			end,
			SampledImages = {
				{
					Name = "light_oct_map",
					Type = "sampler2DArray",
					GetTexture = function()
						return light_occlusion.GetOcclusionTexture()
					end,
				},
			},
			UniformBuffers = {
				{
					Name = "lighting_data",
					Block = {surface_lighting.block, gbuffer_layout.block, caustics.block},
					Write = function(self, block)
						self.photon_count = caustics.WriteBlock(self, block, caustics.photons:Get())
						return block
					end,
				},
			},
			CustomDeclarations = light_grid.GetGLSL(BINDING_LIGHT_GRID) .. optical_rays.GetDeclarationGLSL(SCENE_BINDINGS) .. caustics.GetBufferDeclarationGLSL(BINDING_RAW),
			Shader = compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("lighting_data") .. "\n" .. optical_rays.GetGLSL() .. ray_materials.GetAlphaTestGLSL() .. surface_lighting.GetGLSL("lighting_data", true) .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data", {function_name = "get_world_pos_at"}) .. caustics.GetGLSL("lighting_data") .. [[
			bool caustic_land(float3 P, float3 Ng, float3 incoming, float3 flux) {
				caustic_world_add(P, Ng, flux * get_pre_exposure());
				int2 pixel = caustic_screen_pixel(P, Ng);

				if (pixel.x < 0) return false;

				caustic_add(uint(pixel.y) * uint(lighting_data.render_size.x) + uint(pixel.x), flux / caustic_pixel_area(P, Ng) * get_pre_exposure());
				return true;
			}

			void main() {
				uint id = gl_GlobalInvocationID.y * ]] .. PHOTON_ROW .. [[u + gl_GlobalInvocationID.x;

				uint4 seed = pcg4d(uint4(id, uint(lighting_data.caustic_frame), 0x2545F491u, 0x9E3779B9u));
				caustic_rng = seed.x ^ seed.w;
				caustic_run(id, lighting_data.caustic_bounces, lighting_data.caustic_dispersion_spread, lighting_data.view_scale);
			}
		]],
		},
		{
			Name = "caustics_world",
			ComputePass = true,
			IsEnabled = function()
				return is_enabled() and caustics.world:Get()
			end,
			LocalSize = PHOTON_LOCAL_SIZE,
			OnDraw = function(self, cmd, fb, frame, desc)
				caustics.GetWorldGrid(cmd)
				caustics.Barrier(cmd, "world")
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, caustics.WORLD_ENTRIES, 1, 1, desc, self.dynamic_offsets)
				caustics.Barrier(
					cmd,
					"world",
					{
						"compute",
						"fragment",
						render.GetDevice().ray_tracing_supported and
						"ray_tracing_shader_khr" or
						nil,
					}
				)
			end,
			UniformBuffers = {
				{
					Name = "world_data",
					Block = {caustics.world_block, post_source.pre_exposure_block, {"history", "float"}},
					Write = function(self, block)
						block.caustic_world_grid = caustics.GetWorldGridAddress()
						block.history = caustics.world_history:Get()
						return block
					end,
				},
			},
			Shader = post_source.GetPreExposureGLSL("world_data") .. caustics.GetWorldGLSL("world_data") .. [[
			void main() {
				uint id = gl_GlobalInvocationID.x;

				if (id >= CAUSTIC_WORLD_ENTRIES) return;

				CausticWorldGrid grid = CausticWorldGrid(world_data.caustic_world_grid);
				uint slot = id * 8u;

				if (grid.v[slot] == 0u) return;

				float3 irradiance = float3(grid.v[slot + 1u], grid.v[slot + 2u], grid.v[slot + 3u]) / (CAUSTIC_WORLD_FIXED_POINT * get_pre_exposure());
				float frames = min(float(grid.v[slot + 7u]) + 1.0, world_data.history);
				float3 smoothed = lerp(float3(asfloat(grid.v[slot + 4u]), asfloat(grid.v[slot + 5u]), asfloat(grid.v[slot + 6u])), irradiance, 1.0 / frames);

				if (max(max(smoothed.r, smoothed.g), smoothed.b) < 1e-4) {
					for (uint i = 0u; i < 8u; i++) grid.v[slot + i] = 0u;

					return;
				}

				grid.v[slot + 1u] = 0u;
				grid.v[slot + 2u] = 0u;
				grid.v[slot + 3u] = 0u;
				grid.v[slot + 4u] = asuint(smoothed.r);
				grid.v[slot + 5u] = asuint(smoothed.g);
				grid.v[slot + 6u] = asuint(smoothed.b);
				grid.v[slot + 7u] = uint(frames);
			}
		]],
		},
		filter_pass("caustics_filter_h", false),
		filter_pass("caustics_filter_v", true),
		{
			Name = "caustics",
			ComputePass = true,
			IsEnabled = is_enabled,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"caustics", "rgba"}},
				{"r16g16b16a16_sfloat", {"caustics_geometry", "rgba"}},
			},
			FramebufferCount = 2,
			StorageImages = {
				{
					Name = "out_caustics",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "caustics",
					DstStage = "compute",
				},
				{
					Name = "out_geometry",
					Format = "rgba16f",
					Access = "writeonly",
					Attachment = "caustics_geometry",
					DstStage = "compute",
				},
			},
			UniformBuffers = {
				{
					Name = "accumulate_data",
					Block = {
						gbuffer_layout.block,
						render3d.camera_block,
						post_source.pre_exposure_block,
						{"current_tex", "int"},
						{"history_tex", "int"},
						{"history_geometry_tex", "int"},
						{"max_history", "float"},
						{"photons", "float"},
					},
					Write = function(self, block)
						block.current_tex = self:GetTextureIndex(attachment("caustics_filter_v", 1, 1))
						block.max_history = caustics.GetHistory()
						block.photons = caustics.filter_photons:Get()
						local frame = system.GetFrameNumber()

						if self.history_framebuffers ~= self.framebuffers then
							self.history_framebuffers = self.framebuffers
							self.history_reset_frame = frame
						end

						if
							frame > self.history_reset_frame and
							render3d.ShouldUseLastFrameHistory() and
							not render3d.IsDenoisingBypassed()
						then
							local history = self:GetFramebuffer((frame + 1) % 2 + 1)
							block.history_tex = self:GetTextureIndex(history:GetAttachment("caustics"))
							block.history_geometry_tex = self:GetTextureIndex(history:GetAttachment("caustics_geometry"))
						else
							block.history_tex = -1
							block.history_geometry_tex = -1
						end

						return block
					end,
				},
			},
			Shader = compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("accumulate_data") .. post_source.GetPreExposureGLSL("accumulate_data") .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = imageSize(out_caustics);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float4 current_sample = texelFetch(TEXTURE(accumulate_data.current_tex), pos, 0);
				float3 current = current_sample.rgb;
				float2 uv = get_screen_uv(pos, size);
				float depth = gbuffer_depth(pos);
				float3 N = gbuffer_normal(pos);
				float view_depth = 0.0;

				if (depth > 0.0) {
					float4 view = accumulate_data.inv_projection * float4(uv * 2.0 - 1.0, depth, 1.0);
					view_depth = -view.z / view.w;
				}

				float history_length = 0.0;
				float3 history = current;

				if (accumulate_data.history_tex != -1 && accumulate_data.velocity_tex != -1 && depth > 0.0) {
					float4 motion = texture(TEXTURE(accumulate_data.velocity_tex), uv);
					float2 history_pixel = (uv - motion.xy) * float2(size) - 0.5;
					int2 base = int2(floor(history_pixel));
					float2 f = history_pixel - float2(base);
					float depth_tolerance = 0.05 * motion.z + 0.02 * accumulate_data.view_scale;
					float total = 0.0;
					float4 sum = float4(0.0);

					for (int tap = 0; tap < 4; tap++) {
						int2 offset = int2(tap & 1, tap >> 1);
						int2 texel = base + offset;

						if (any((texel < int2(0))) || any((texel >= size))) continue;

						float4 geometry = texelFetch(TEXTURE(accumulate_data.history_geometry_tex), texel, 0);

						if (geometry.x <= 0.0 || abs(geometry.x - motion.z) > depth_tolerance) continue;

						float w = (offset.x == 0 ? 1.0 - f.x : f.x) * (offset.y == 0 ? 1.0 - f.y : f.y) * smoothstep(0.8, 0.95, dot(oct_decode(geometry.yz), N));
						sum += texelFetch(TEXTURE(accumulate_data.history_tex), texel, 0) * w;
						total += w;
					}

					if (total > 1e-3) {
						history = sum.rgb / total * (get_pre_exposure() / max(get_previous_pre_exposure(), 1e-12));
						history_length = sum.a / total;
					}
				}

				float3 mean = float3(0.0);
				float3 mean_squared = float3(0.0);

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float3 value = texelFetch(TEXTURE(accumulate_data.current_tex), clamp(pos + int2(x, y), int2(0), size - 1), 0).rgb;
						mean += value;
						mean_squared += value * value;
					}
				}

				mean /= 9.0;
				// a few photons are noise, not motion: clamping them to their neighbours keeps the history from ever averaging them
				float dense = smoothstep(accumulate_data.photons, 4.0 * accumulate_data.photons, current_sample.a);
				float3 spread = (1.5 * sqrt(max(mean_squared / 9.0 - mean * mean, float3(0.0))) + 0.1 * mean + 1e-4) * lerp(1e4, 1.0, dense);
				float3 clamped = clamp(history, mean - spread, mean + spread);

				if (clamped != history) history_length = min(history_length, 2.0);

				history_length = min(history_length + 1.0, accumulate_data.max_history * lerp(4.0, 1.0, dense));
				float3 result = lerp(clamped, current, 1.0 / history_length);
				imageStore(out_caustics, pos, float4(max(result, float3(0.0)), history_length));
				imageStore(out_geometry, pos, float4(view_depth, oct_encode(N), 0.0));
			}
		]],
		},
	},
}
