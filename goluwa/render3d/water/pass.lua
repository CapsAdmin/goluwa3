local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local assets = import("goluwa/assets.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local screen_refraction = import("goluwa/render3d/translucent/screen_refraction.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local water = import("goluwa/render3d/water/water.lua")
local media = import("goluwa/render3d/media/media.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local medium_surface = import("goluwa/render3d/media/medium_surface.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local medium_lighting = import("goluwa/render3d/media/medium_lighting.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local ocean_fft = import("goluwa/render3d/water/ocean_fft.lua")
local water_field = import("goluwa/render3d/water/field.lua")
local surf = import("goluwa/render3d/water/surf.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local breaker_lip = import("goluwa/render3d/water/breaker_lip.lua")
local surf_mist = import("goluwa/render3d/water/surf_mist.lua")
local surf_foam = import("goluwa/render3d/water/surf_foam.lua")
local water_mesh = import("goluwa/render3d/water/mesh.lua")
local water_impacts = import("goluwa/render3d/water/impacts.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
-- what the pass lights and shades with looks at surfaces, which leaves out the sea drawn as a mesh
local SURFACES_ONLY_GLSL = -- ray queries call the clockwise triangles front facing, and the sea mesh is wound so that its top is the back
	"#define MESH_UP_IS_FRONT false\n" .. string.format("#define SCENE_HIT_MASK 0x%02X\n", instances.MASK_SURFACES) -- what a mirrored surface got by a bounce is its cell of the world cache, the long average of it: the air's probes
	-- around it show as blotches in the dim
	.. "#define SCENE_HIT_WORLD_CACHE_INDIRECT true\n#define SCENE_HIT_WORLD_CACHE_STEADY true\n"
local render = import("goluwa/render/render.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local path_trace = import("goluwa/render3d/raytraced/path_trace.lua")
local caustics = import("goluwa/render3d/raytraced/caustics.lua")
local RAY_QUERY = scene_hits.RAY_QUERY
local REFLECTION_BINDINGS = {scene = 5, hit = 30, materials = 7, light_grid = 9}
local BINDING_OPTICAL = 11
local pvars = import("goluwa/cli/pvars.lua")
local planet = import("goluwa/planet.lua")
local FEATURES = {}
pvars.StartGroup("Environment", "Water", {store = false, prefix = "water_"})

for _, feature in ipairs{
	{"caustics", "r_water_caustics", "the caustics on the floor under the water"},
	{
		"shafts",
		"r_water_shafts",
		"the sun shafts, light scattered towards the viewer under the surface",
	},
	{"ripples", "r_water_ripples", "the small ripples on top of the wave textures"},
	{
		"lights",
		"r_water_lights",
		"point lights glinting off the water and scattering in it",
	},
	{
		"reflection_trace",
		"r_water_reflection_trace",
		"traced and screen space reflections, off leaves the environment map",
	},
	{
		"shore_foam",
		"r_water_shore_foam",
		"the depth and slope samples that place foam along shores and around things, and the wet band above the water",
	},
	{
		"inscatter",
		"r_water_inscatter",
		"light scattered in the water between the surface and what is under it (shafts, sky and lights)",
	},
	{
		"refraction",
		"r_water_refraction",
		"the scene seen through the surface, the floor under the water",
	},
	{
		"sun_shadows",
		"r_water_sun_shadows",
		"shadows of the sun on the water, the floor under it and in the shafts",
	},
	{"shaft_caustics", "r_water_shaft_caustics", "the caustics in the light shafts"},
	{
		"ambient_gi",
		"r_water_ambient_gi",
		"the light from above that the global illumination gives the water, off is the sky's",
	},
	{
		"waves",
		"r_water_waves",
		"the waves, the ripples and the roughness they leave, off is a perfectly flat, smooth mirror surface",
	},
	{
		"roughness",
		"r_water_roughness",
		"the roughness the unresolved waves give the sea, off the waves are drawn with a mirror surface",
		false,
	},
	{
		"uniform_roughness",
		"r_water_uniform_roughness",
		"the roughness of the sea is what the nearest wave texture leaves unresolved everywhere, off it is what the textures that cover the pixel leave, which steps at the edge of each",
	},
} do
	FEATURES[#FEATURES + 1] = {
		bit = 2 ^ #FEATURES,
		pvar = pvars.Setup2{key = feature[2], default = feature[4] ~= false, help = feature[3]},
	}
end

local screenspace_roughness_pvar = pvars.Setup2{
	key = "r_water_screenspace_roughness",
	default = 1,
	min = 0,
	max = 1,
	help = "perceptual roughness below which the water's reflection is the screen first (the last frame, fog and all) and the rays only fill what the screen does not hold, the water's own reflection_screenspace_roughness. 0 is rays only, which have no fog and are blurred by the denoiser",
}
local reflection_planar_pvar = pvars.Setup2{
	key = "r_water_reflection_planar",
	default = true,
	help = "the water's reflection rays are sent as from a flat surface, which gives a clean image whatever the waves do, and that image is bent on the screen by how each pixel's surface tilts. not what light does, but without grain. off is the reference to compare it with: every pixel's rays go where its own surface sends them, spread as wide as it is rough, with nothing smoothed, limited or taken from the screen",
}
local reflection_blur_pvar = pvars.Setup2{
	key = "r_water_reflection_blur",
	default = 0.1,
	min = 0,
	max = 1,
	help = "how much of the width a rough water surface would spread its reflection over, on the screen, the bent reflection is smoothed over (12 pixels at most). 0 is not at all",
}
local shaft_samples_pvar = pvars.Setup2{
	key = "r_water_shaft_samples",
	default = 8,
	min = 1,
	max = 8,
	integer = true,
	help = "most samples along the view ray for the sun shafts under the surface (short paths take fewer), fewer is noisier shafts",
}
local trace_steps_pvar = pvars.Setup2{
	key = "r_water_trace_steps",
	default = 160,
	min = 24,
	max = 160,
	integer = true,
	help = "most steps of the trace for the sea's surface from above, too few miss the thin tops of steep waves at grazing angles",
}
local field_debug_pvar = pvars.Setup2{
	key = "r_water_field_debug",
	default = false,
	help = "colours the sea by the wave field from the depth around the camera: hue is the angle the waves turn towards the shore, dark is sheltered from the open sea, blue is where surf runs, red is whitewater, cyan is swash over the sand",
}
local reorder_pvar = pvars.Setup2{
	key = "r_water_reorder",
	default = true,
	help = "the water's reflection and refraction rays are traced from a ray generation shader and the threads are reordered by what they hit before it is shaded, off traces with ray queries in a compute shader. needs ray tracing invocation reorder, built into the shader",
}
pvars.EndGroup()
local WAVE_TEX_SIZE = 512
local WAVE_CASCADES = {
	{name = "ocean_waves_near", world_half = 64, foam_weight = 1, fft_count = 3},
	{name = "ocean_waves_mid", world_half = 256, foam_weight = 1, fft_count = 2},
	{name = "ocean_waves", world_half = 1024, foam_weight = 0.4, fft_count = 1},
}
local NEAR_TEXEL_SIZE = water.NEAR_TEXEL_SIZE
assert(NEAR_TEXEL_SIZE == WAVE_CASCADES[1].world_half * 2 / WAVE_TEX_SIZE)

local function get_cascade_texel_size(cascade)
	return cascade.world_half * 2 / WAVE_TEX_SIZE
end

local function write_cascade_origin(ptr, cascade)
	local snap = get_cascade_texel_size(cascade)
	local cam = render3d.GetCamera():GetPosition()
	ptr[0] = math.floor(cam.x / snap) * snap
	ptr[1] = math.floor(cam.z / snap) * snap
end

local passes = {}
local FOAM_BIAS = 1.00
local FOAM_SPREAD = 2.0
local FOAM_GAIN = 3.5
local FOAM_DECAY = 0.3
local SWASH_LEVEL_BIAS = 1
local FOAM_ADD = 1.2
local previous_origins = {}

local function get_foam_pipeline_name(cascade)
	return cascade.name .. "_foam"
end

local FFT_COMMON_GLSL = [[
	static const uint FFT_N = 256u;
	groupshared float2 fft_buf[2][256];

	float2 fft_mul(float2 a, float2 b) {
		return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x);
	}

	uint fft_inverse(uint tid) {
		uint src = 0u;

		for (uint ns = 1u; ns < FFT_N; ns <<= 1u) {
			uint dst = 1u - src;
			uint k = tid % ns;
			float2 v0 = fft_buf[src][tid];
			float2 v1 = fft_buf[src][tid + 128u];
			float angle = 6.28318530718 * float(k) / float(ns * 2u);
			v1 = fft_mul(v1, float2(cos(angle), sin(angle)));
			uint out_index = (tid / ns) * ns * 2u + k;
			fft_buf[dst][out_index] = v0 + v1;
			fft_buf[dst][out_index + ns] = v0 - v1;
			GroupMemoryBarrierWithGroupSync();
			src = dst;
		}

		return src;
	}
]]

for cascade_index, fft_cascade in ipairs(water.FFT_CASCADES) do
	local function textures()
		return ocean_fft.textures[cascade_index]
	end

	list.insert(
		passes,
		{
			Name = "ocean_fft_rows_" .. cascade_index,
			NeedsWater = true,
			ComputePass = true,
			LocalSize = {x = 128, y = 1, z = 1},
			StorageImages = {
				{
					Name = "in_h0",
					Format = "rgba32f",
					Access = "readonly",
					DstStage = "compute",
					GetTexture = function()
						ocean_fft.Update()
						return textures().h0
					end,
				},
				{
					Name = "in_omega",
					Format = "r32f",
					Access = "readonly",
					DstStage = "compute",
					GetTexture = function()
						return textures().omega
					end,
				},
				{
					Name = "out_temp0",
					Format = "rgba32f",
					Access = "writeonly",
					DstStage = "compute",
					GetTexture = function()
						return textures().temp0
					end,
				},
				{
					Name = "out_temp1",
					Format = "rgba32f",
					Access = "writeonly",
					DstStage = "compute",
					GetTexture = function()
						return textures().temp1
					end,
				},
			},
			UniformBuffers = {
				{
					Name = "fft_data",
					Block = {{"time_fraction", "float"}},
					Write = function(self, block)
						block.time_fraction = water.GetWaveTime() / water.WAVE_PERIOD
						return block
					end,
				},
			},
			OnDraw = function(self, cmd, fb, frame, desc)
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, 128 * water.FFT_SIZE, 1, 1, desc, self.dynamic_offsets)
			end,
			CustomDeclarations = [[
																			]] .. FFT_COMMON_GLSL,
			Shader = [[
				static const float TILE_SIZE = ]] .. fft_cascade.size .. [[;

				float2 times_i(float2 a) {
					return float2(-a.y, a.x);
				}

				void get_spectra(uint u, uint row, out float2 c[4]) {
					c[0] = float2(0.0);
					c[1] = float2(0.0);
					c[2] = float2(0.0);
					c[3] = float2(0.0);
					int2 id = int2(int(u), int(row));
					float omega_index = in_omega[id].x;

					if (omega_index == 0.0) return;

					float4 h0 = in_h0[id];
					int n = int(u) - (u >= 128u ? 256 : 0);
					int m = int(row) - (row >= 128u ? 256 : 0);
					float2 kv = float2(float(n), float(m)) * (6.28318530718 / TILE_SIZE);
					float k = length(kv);
					float2 dir = kv / k;
					float phase = 6.28318530718 * frac(omega_index * fft_data.time_fraction);
					float2 e = float2(cos(phase), sin(phase));
					float2 h = fft_mul(h0.xy, float2(e.x, -e.y)) + fft_mul(float2(h0.z, -h0.w), e);
					float2 ih = times_i(h);
					c[0] = ih * dir.x + times_i(ih * dir.y);
					c[1] = h + times_i(h * (-kv.x * dir.y));
					c[2] = ih * kv.x + times_i(ih * kv.y);
					c[3] = h * (-kv.x * dir.x) + times_i(h * (-kv.y * dir.y));
				}

				void main() {
					uint tid = workgroup_thread_id.x;
					uint row = workgroup_id.x;
					float2 a[4];
					float2 b[4];
					get_spectra(tid, row, a);
					get_spectra(tid + 128u, row, b);
					float2 low[4];
					float2 high[4];

					for (int f = 0; f < 4; f++) {
						fft_buf[0][tid] = a[f];
						fft_buf[0][tid + 128u] = b[f];
						GroupMemoryBarrierWithGroupSync();
						uint result = fft_inverse(tid);
						low[f] = fft_buf[result][tid];
						high[f] = fft_buf[result][tid + 128u];
						GroupMemoryBarrierWithGroupSync();
					}

					out_temp0[int2(int(tid), int(row))] = float4(low[0], low[1]);
					out_temp1[int2(int(tid), int(row))] = float4(low[2], low[3]);
					out_temp0[int2(int(tid + 128u), int(row))] = float4(high[0], high[1]);
					out_temp1[int2(int(tid + 128u), int(row))] = float4(high[2], high[3]);
				}
			]],
		}
	)
	list.insert(
		passes,
		{
			Name = "ocean_fft_columns_" .. cascade_index,
			NeedsWater = true,
			ComputePass = true,
			LocalSize = {x = 128, y = 1, z = 1},
			StorageImages = {
				{
					Name = "in_temp0",
					Format = "rgba32f",
					Access = "readonly",
					DstStage = "compute",
					GetTexture = function()
						return textures().temp0
					end,
				},
				{
					Name = "in_temp1",
					Format = "rgba32f",
					Access = "readonly",
					DstStage = "compute",
					GetTexture = function()
						return textures().temp1
					end,
				},
				{
					Name = "out_displacement",
					Format = "rgba16f",
					Access = "writeonly",
					DstStage = "fragment",
					GetTexture = function()
						return textures().displacement
					end,
				},
				{
					Name = "out_derivatives",
					Format = "rgba16f",
					Access = "writeonly",
					DstStage = "fragment",
					GetTexture = function()
						return textures().derivatives
					end,
				},
			},
			OnDraw = function(self, cmd, fb, frame, desc)
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, 128 * water.FFT_SIZE, 1, 1, desc, self.dynamic_offsets)
			end,
			CustomDeclarations = [[
																			]] .. FFT_COMMON_GLSL,
			Shader = [[
				void main() {
					uint tid = workgroup_thread_id.x;
					uint column = workgroup_id.x;
					int2 low_id = int2(int(column), int(tid));
					int2 high_id = int2(int(column), int(tid + 128u));
					float4 t0_low = in_temp0[low_id];
					float4 t1_low = in_temp1[low_id];
					float4 t0_high = in_temp0[high_id];
					float4 t1_high = in_temp1[high_id];
					float2 low[4] = float2[4](t0_low.xy, t0_low.zw, t1_low.xy, t1_low.zw);
					float2 high[4] = float2[4](t0_high.xy, t0_high.zw, t1_high.xy, t1_high.zw);
					float2 out_low[4];
					float2 out_high[4];

					for (int f = 0; f < 4; f++) {
						fft_buf[0][tid] = low[f];
						fft_buf[0][tid + 128u] = high[f];
						GroupMemoryBarrierWithGroupSync();
						uint result = fft_inverse(tid);
						out_low[f] = fft_buf[result][tid];
						out_high[f] = fft_buf[result][tid + 128u];
						GroupMemoryBarrierWithGroupSync();
					}

					out_displacement[low_id] = float4(out_low[0].x, out_low[1].x, out_low[0].y, out_low[1].y);
					out_derivatives[low_id] = float4(out_low[2].x, out_low[2].y, out_low[3].x, out_low[3].y);
					out_displacement[high_id] = float4(out_high[0].x, out_high[1].x, out_high[0].y, out_high[1].y);
					out_derivatives[high_id] = float4(out_high[2].x, out_high[2].y, out_high[3].x, out_high[3].y);
				}
			]],
		}
	)
end

local function are_ripples_needed()
	return water.HasVolumes() or
		render3d.IsOceanEnabled() and
		pvars.Get("r_water_ripples")
end

-- the unit ripple textures (water.RIPPLE_CASCADES): each holds two octaves as the real and imaginary parts of one
-- inverse transform, so six fields give both octaves' heights, slopes and second derivatives
for cascade_index, ripple_cascade in ipairs(water.RIPPLE_CASCADES) do
	local function textures()
		return ocean_fft.UpdateRipples()[cascade_index]
	end

	local function temp_images(access, prefix)
		local images = {}

		for i = 1, 3 do
			images[i] = {
				Name = prefix .. (i - 1),
				Format = "rgba32f",
				Access = access,
				DstStage = "compute",
				GetTexture = function()
					return textures().temp[i]
				end,
			}
		end

		return images
	end

	local row_images = {
		{
			Name = "in_h0",
			Format = "rgba32f",
			Access = "readonly",
			DstStage = "compute",
			GetTexture = function()
				return textures().h0
			end,
		},
		{
			Name = "in_omega",
			Format = "r32f",
			Access = "readonly",
			DstStage = "compute",
			GetTexture = function()
				return textures().omega
			end,
		},
	}
	list.extend(row_images, temp_images("writeonly", "out_temp"))
	list.insert(
		passes,
		{
			Name = "ripple_fft_rows_" .. cascade_index,
			IsEnabled = are_ripples_needed,
			ComputePass = true,
			LocalSize = {x = 128, y = 1, z = 1},
			StorageImages = row_images,
			UniformBuffers = {
				{
					Name = "fft_data",
					Block = {{"time_fraction", "float"}},
					Write = function(self, block)
						block.time_fraction = water.GetWaveTime() / water.WAVE_PERIOD
						return block
					end,
				},
			},
			OnDraw = function(self, cmd, fb, frame, desc)
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, 128 * water.FFT_SIZE, 1, 1, desc, self.dynamic_offsets)
			end,
			CustomDeclarations = [[
																			]] .. FFT_COMMON_GLSL,
			Shader = [[
				static const float TILE_SIZE = ]] .. ripple_cascade.size .. [[;

				float2 times_i(float2 a) {
					return float2(-a.y, a.x);
				}

				void get_spectra(uint u, uint row, out float2 c[6]) {
					for (int f = 0; f < 6; f++) c[f] = float2(0.0);
					int2 id = int2(int(u), int(row));
					float omega_index = in_omega[id].x;

					if (omega_index == 0.0) return;

					// the second octave's modes have a negative index
					bool second = omega_index < 0.0;
					float4 h0 = in_h0[id];
					int n = int(u) - (u >= 128u ? 256 : 0);
					int m = int(row) - (row >= 128u ? 256 : 0);
					float2 kv = float2(float(n), float(m)) * (6.28318530718 / TILE_SIZE);
					float phase = 6.28318530718 * frac(abs(omega_index) * fft_data.time_fraction);
					float2 e = float2(cos(phase), sin(phase));
					float2 h = fft_mul(h0.xy, float2(e.x, -e.y)) + fft_mul(float2(h0.z, -h0.w), e);
					float2 ih = times_i(h);
					float2 slope = ih * kv.x + times_i(ih * kv.y);
					float2 xx = h * (-kv.x * kv.x);
					float2 zz = h * (-kv.y * kv.y);
					float2 xz = h * (-kv.x * kv.y);

					if (second) {
						c[0] = times_i(h);
						c[2] = slope;
						c[4] = times_i(xx);
						c[5] = zz + times_i(xz);
					} else {
						c[0] = h;
						c[1] = slope;
						c[3] = xx + times_i(zz);
						c[4] = xz;
					}
				}

				void main() {
					uint tid = workgroup_thread_id.x;
					uint row = workgroup_id.x;
					float2 a[6];
					float2 b[6];
					get_spectra(tid, row, a);
					get_spectra(tid + 128u, row, b);
					float2 low[6];
					float2 high[6];

					for (int f = 0; f < 6; f++) {
						fft_buf[0][tid] = a[f];
						fft_buf[0][tid + 128u] = b[f];
						GroupMemoryBarrierWithGroupSync();
						uint result = fft_inverse(tid);
						low[f] = fft_buf[result][tid];
						high[f] = fft_buf[result][tid + 128u];
						GroupMemoryBarrierWithGroupSync();
					}

					int2 low_id = int2(int(tid), int(row));
					int2 high_id = int2(int(tid + 128u), int(row));
					out_temp0[low_id] = float4(low[0], low[1]);
					out_temp1[low_id] = float4(low[2], low[3]);
					out_temp2[low_id] = float4(low[4], low[5]);
					out_temp0[high_id] = float4(high[0], high[1]);
					out_temp1[high_id] = float4(high[2], high[3]);
					out_temp2[high_id] = float4(high[4], high[5]);
				}
			]],
		}
	)
	local column_images = temp_images("readonly", "in_temp")

	for i = 1, 3 do
		column_images[#column_images + 1] = {
			Name = "out_field" .. (i - 1),
			Format = "rgba16f",
			Access = "writeonly",
			DstStage = {"compute", "fragment"},
			GetTexture = function()
				return textures().out[i]
			end,
		}
	end

	list.insert(
		passes,
		{
			Name = "ripple_fft_columns_" .. cascade_index,
			IsEnabled = are_ripples_needed,
			ComputePass = true,
			LocalSize = {x = 128, y = 1, z = 1},
			StorageImages = column_images,
			OnDraw = function(self, cmd, fb, frame, desc)
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, 128 * water.FFT_SIZE, 1, 1, desc, self.dynamic_offsets)

				if cascade_index == #water.RIPPLE_CASCADES then
					ocean_fft.ripples_drawn = true
				end
			end,
			CustomDeclarations = [[
																			]] .. FFT_COMMON_GLSL,
			Shader = [[
				void main() {
					uint tid = workgroup_thread_id.x;
					uint column = workgroup_id.x;
					int2 low_id = int2(int(column), int(tid));
					int2 high_id = int2(int(column), int(tid + 128u));
					float4 t_low[3] = float4[3](in_temp0[low_id], in_temp1[low_id], in_temp2[low_id]);
					float4 t_high[3] = float4[3](in_temp0[high_id], in_temp1[high_id], in_temp2[high_id]);
					float2 out_low[6];
					float2 out_high[6];

					for (int f = 0; f < 6; f++) {
						fft_buf[0][tid] = (f % 2 == 0) ? t_low[f / 2].xy : t_low[f / 2].zw;
						fft_buf[0][tid + 128u] = (f % 2 == 0) ? t_high[f / 2].xy : t_high[f / 2].zw;
						GroupMemoryBarrierWithGroupSync();
						uint result = fft_inverse(tid);
						out_low[f] = fft_buf[result][tid];
						out_high[f] = fft_buf[result][tid + 128u];
						GroupMemoryBarrierWithGroupSync();
					}

					out_field0[low_id] = float4(out_low[0], out_low[1]);
					out_field1[low_id] = float4(out_low[2], out_low[3]);
					out_field2[low_id] = float4(out_low[4], out_low[5]);
					out_field0[high_id] = float4(out_high[0], out_high[1]);
					out_field1[high_id] = float4(out_high[2], out_high[3]);
					out_field2[high_id] = float4(out_high[4], out_high[5]);
				}
			]],
		}
	)
end

for _, cascade in ipairs(WAVE_CASCADES) do
	local function write_wave_block(self, block)
		block.time = water.GetWaveTime()
		local waves = water.GetOceanWaves()
		block.wave_choppiness = waves.choppiness
		write_cascade_origin(block.wave_origin, cascade)
		local params = water.GetOcean()
		block.foam_amount = water.GetWhitecapFactor(params.WindSpeed, params.SwellHeight, params.SwellWavelength) * params.Foam
		water_field.WriteBlock(self, block, params.ShoalDepth)
		surf.WriteBlock(self, block)
		water_impacts.WriteBlock(self, block)
		local fft_textures = ocean_fft.Update()

		for i = 1, #water.FFT_CASCADES do
			block.fft_tex[(i - 1) * 2] = self:GetTextureIndex(fft_textures[i].displacement)
			block.fft_tex[(i - 1) * 2 + 1] = self:GetTextureIndex(fft_textures[i].derivatives)
		end
	end

	local field_surface_glsl = [[
		static const float FIELD_TURN_STEP = 0.5235988;
		static const float SHELTER_DAMPING = 0.85;
		static const float SURF_FOAM = 1.2;
		static const float SURF_TAKEOVER = ]] .. surf.TAKEOVER .. [[;
		static const float SWASH_DRY_RATE = 0.02;
		static const float SWASH_LEVEL_BIAS = ]] .. SWASH_LEVEL_BIAS .. [[;

		void fft_surface_turned(float2 world_xz, float choppiness, float turn, out float height, out float2 slope, out float jacobian) {
			float2 axis = float2(cos(turn), sin(turn));
			float2 p = fft_undisplace(float2(axis.x * world_xz.x + axis.y * world_xz.y, -axis.y * world_xz.x + axis.x * world_xz.y), choppiness);
			float3 normal;
			fft_surface(p, choppiness, height, normal, jacobian);
			float2 local_slope = -normal.xz / normal.y;
			slope = float2(axis.x * local_slope.x - axis.y * local_slope.y, axis.y * local_slope.x + axis.x * local_slope.y);
		}

		void field_surface(float2 world_xz, float choppiness, out float height, out float2 slope, out float jacobian, out float shelter) {
			float2 field = water_field_waves(world_xz);
			shelter = field.y;
			float bin = field.x / FIELD_TURN_STEP;
			float low = floor(bin);
			float blend = bin - low;
			fft_surface_turned(world_xz, choppiness, low * FIELD_TURN_STEP, height, slope, jacobian);

			if (blend > 0.01) {
				float other_height;
				float2 other_slope;
				float other_jacobian;
				fft_surface_turned(world_xz, choppiness, (low + 1.0) * FIELD_TURN_STEP, other_height, other_slope, other_jacobian);
				float scale = 1.0 / sqrt((1.0 - blend) * (1.0 - blend) + blend * blend);
				height = lerp(height, other_height, blend) * scale;
				slope = lerp(slope, other_slope, blend) * scale;
				jacobian = 1.0 + (lerp(jacobian, other_jacobian, blend) - 1.0) * scale;
			}

			float open_sea = 1.0 - SHELTER_DAMPING * shelter;
			height *= open_sea;
			slope *= open_sea;
			jacobian = 1.0 + (jacobian - 1.0) * open_sea;
		}
	]]
	local fft_fields = {
		{"fft_tex", "int", #water.FFT_CASCADES * 2},
		{"wave_choppiness", "float"},
		{"foam_amount", "float"},
		water_field.GetFields(),
		surf.GetFields(),
		water_impacts.GetFields(),
	}
	-- rings from bodies in the water: only in the cascades fine enough to hold them
	local impact_texel = get_cascade_texel_size(cascade)
	local impact_glsl = water_impacts.GetGLSL("wave_block") .. [[
		static const bool IMPACTS = ]] .. tostring(impact_texel <= 1) .. [[;
		static const float IMPACT_TEXEL = ]] .. impact_texel .. [[;
	]]
	list.insert(
		passes,
		{
			Name = get_foam_pipeline_name(cascade),
			NeedsWater = true,
			NeedsOcean = true,
			ComputePass = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"foam", "rgba"}},
			},
			FramebufferSize = {x = WAVE_TEX_SIZE, y = WAVE_TEX_SIZE},
			FramebufferCount = 2,
			StorageImages = {{Attachment = "foam"}},
			UniformBuffers = {
				{
					Name = "wave_block",
					Block = {
						render3d.common_block,
						{"wave_origin", "vec2"},
						{"origin_shift", "vec2"},
						{"history_tex", "int"},
						{"history_valid", "float"},
						{"dt", "float"},
						unpack(fft_fields),
					},
					Write = function(self, block)
						write_wave_block(self, block)
						local frame = system.GetFrameNumber()
						local previous = previous_origins[cascade]
						local ox, oz = block.wave_origin[0], block.wave_origin[1]
						block.origin_shift[0] = previous and (ox - previous[1]) / (cascade.world_half * 2) or 0
						block.origin_shift[1] = previous and (oz - previous[2]) / (cascade.world_half * 2) or 0
						previous_origins[cascade] = {ox, oz}
						local pipeline = render3d.pipelines[get_foam_pipeline_name(cascade)]
						block.history_tex = self:GetTextureIndex(pipeline:GetFramebuffer((frame + 1) % 2 + 1):GetAttachment("foam"))
						block.history_valid = previous and 1 or 0
						block.dt = water.GetStepTime()
						return block
					end,
				},
			},
			Shader = ocean_fft.GetGLSL("wave_block", math.min(cascade.fft_count, 2)) .. [[
				static const float WAVE_TEX_WORLD_HALF = ]] .. cascade.world_half .. [[;
				static const float FOAM_BIAS = ]] .. FOAM_BIAS .. [[;
				static const float FOAM_WEIGHT = ]] .. cascade.foam_weight .. [[;
				static const float FOAM_GAIN = ]] .. FOAM_GAIN .. [[;
				static const float FOAM_DECAY = ]] .. FOAM_DECAY .. [[;
				static const float FOAM_ADD = ]] .. FOAM_ADD .. [[;
				static const float FOAM_SPREAD = ]] .. FOAM_SPREAD .. [[;
				]] .. glsl_common.GetNoiseGLSL() .. water_field.GetGLSL("wave_block") .. surf.GetGLSL("wave_block") .. field_surface_glsl .. impact_glsl .. [[

				void main() {
					if (!pass_init()) return;
					float2 world_xz = wave_block.wave_origin + (in_uv * 2.0 - 1.0) * WAVE_TEX_WORLD_HALF;
					float height;
					float2 slope;
					float jacobian;
					float shelter;
					field_surface(world_xz, wave_block.wave_choppiness, height, slope, jacobian, shelter);
					float depth = water_field_depth(world_xz);
					float surf_height;
					float2 surf_slope;
					float whitewater;
					float surf_presence;
					float swash_level;
					surf_wave(world_xz, depth, wave_block.time, shelter, surf_height, surf_slope, whitewater, surf_presence, swash_level);
					float breaking = water_field_breaking(height, depth) * FOAM_WEIGHT + whitewater * SURF_FOAM;
					float previous = 0.0;
					float previous_wet = 0.0;
					float2 history_uv = in_uv + wave_block.origin_shift;

					if (wave_block.history_valid > 0.5 && all((history_uv > float2(0.0))) && all((history_uv < float2(1.0)))) {
						float2 texel = float2(1.0 / ]] .. WAVE_TEX_SIZE .. [[.0);
						float spread = min(wave_block.dt * FOAM_SPREAD, 0.2);
						float around = TEXTURE(wave_block.history_tex).SampleLevel(history_uv + float2(texel.x, 0.0), 0.0).r
							+ TEXTURE(wave_block.history_tex).SampleLevel(history_uv - float2(texel.x, 0.0), 0.0).r
							+ TEXTURE(wave_block.history_tex).SampleLevel(history_uv + float2(0.0, texel.y), 0.0).r
							+ TEXTURE(wave_block.history_tex).SampleLevel(history_uv - float2(0.0, texel.y), 0.0).r;
						previous = lerp(TEXTURE(wave_block.history_tex).SampleLevel(history_uv, 0.0).r, around * 0.25, spread);
						if (!(previous >= 0.0 && previous < 16.0)) previous = 0.0;
						previous_wet = clamp(TEXTURE(wave_block.history_tex).SampleLevel(history_uv, 0.0).g, 0.0, 8.0);
					}

					float made = clamp((lerp(FOAM_BIAS - 0.15, FOAM_BIAS, wave_block.foam_amount) - jacobian) * FOAM_GAIN, 0.0, 1.0) * wave_block.foam_amount * FOAM_WEIGHT * water_field_damping(depth);

					if (IMPACTS && wave_block.impacts != 0) {
						float2 ring_slope;
						float crest;
						water_impacts(world_xz, true, 0.0, float2(IMPACT_TEXEL, 0.0), ring_slope, crest);
						// a ring too steep to stand breaks at its crest, and the water a body broke into is white
						made += (smoothstep(0.3, 0.7, crest) * 0.6 + water_impact_foam(world_xz, 0.35, 1.5)) * smoothstep(0.0, 0.3, depth);
					}

					float wet = max(previous_wet - wave_block.dt * SWASH_DRY_RATE, swash_level > 0.0 ? swash_level + SWASH_LEVEL_BIAS : 0.0);
					float foam = previous * exp(-FOAM_DECAY * (1.0 + previous) * wave_block.dt) + (made + breaking) * FOAM_ADD * wave_block.dt;
					set_foam(float4(foam, wet, 0.0, 1.0));
				}
				]],
		}
	)
	list.insert(
		passes,
		{
			Name = cascade.name,
			NeedsWater = true,
			NeedsOcean = true,
			ComputePass = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"wave_data", "rgba"}},
			},
			FramebufferSize = {x = WAVE_TEX_SIZE, y = WAVE_TEX_SIZE},
			StorageImages = {{Attachment = "wave_data"}},
			UniformBuffers = {
				{
					Name = "wave_block",
					Block = {
						render3d.common_block,
						{"wave_origin", "vec2"},
						{"foam_tex", "int"},
						unpack(fft_fields),
					},
					Write = function(self, block)
						write_wave_block(self, block)
						local pipeline = render3d.pipelines[get_foam_pipeline_name(cascade)]
						block.foam_tex = self:GetTextureIndex(pipeline:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("foam"))
						return block
					end,
				},
			},
			Shader = ocean_fft.GetGLSL("wave_block", cascade.fft_count) .. [[
				static const float WAVE_TEX_WORLD_HALF = ]] .. cascade.world_half .. [[;
				static const float FOAM_BIAS = ]] .. FOAM_BIAS .. [[;
				static const float FOAM_WEIGHT = ]] .. cascade.foam_weight .. [[;
				static const float FOAM_GAIN = ]] .. FOAM_GAIN .. [[;
				]] .. glsl_common.GetNoiseGLSL() .. water_field.GetGLSL("wave_block") .. surf.GetGLSL("wave_block") .. field_surface_glsl .. impact_glsl .. [[

				void main() {
					if (!pass_init()) return;
					float2 world_xz = wave_block.wave_origin + (in_uv * 2.0 - 1.0) * WAVE_TEX_WORLD_HALF;
					float height;
					float2 slope;
					float jacobian;
					float shelter;
					field_surface(world_xz, wave_block.wave_choppiness, height, slope, jacobian, shelter);
					float left_behind = TEXTURE(wave_block.foam_tex).SampleLevel(in_uv, 0.0).r;
					float depth = water_field_depth(world_xz);
					float fresh = clamp((lerp(FOAM_BIAS - 0.15, FOAM_BIAS, wave_block.foam_amount) - jacobian) * FOAM_GAIN, 0.0, 1.0) * wave_block.foam_amount * FOAM_WEIGHT * water_field_damping(depth);
					float surf_height;
					float2 surf_slope;
					float whitewater;
					float surf_presence;
					float swash_level;
					surf_wave(world_xz, depth, wave_block.time, shelter, surf_height, surf_slope, whitewater, surf_presence, swash_level);
					float damping = water_field_damping(depth) * water_field_height_scale(height, depth) * (1.0 - SURF_TAKEOVER * surf_presence);
					fresh += water_field_breaking(height, depth) * FOAM_WEIGHT + whitewater * SURF_FOAM * 0.25;
					float ring_height = 0.0;
					float2 ring_slope = float2(0.0);

					if (IMPACTS && wave_block.impacts != 0) {
						float crest;
						// shallow water has no room for them, and none are drawn on land
						float shallow = smoothstep(0.0, 0.3, depth);
						ring_height = water_impacts(world_xz, true, 0.0, float2(IMPACT_TEXEL, 0.0), ring_slope, crest) * shallow;
						ring_slope *= shallow;
					}

					set_wave_data(float4(height * damping + surf_height + ring_height, slope * damping + surf_slope + ring_slope, left_behind + fresh));
				}
				]],
		}
	)
end

local SEA_DRIFT = 0.7
local sea_offset = {x = 0, z = 0, time = 0, frame = -1}

local function write_ocean(self, block)
	local params = water.GetOcean()
	local waves = water.GetOceanWaves()
	block.ocean_enabled = render3d.IsOceanEnabled() and 1 or 0
	-- the sea as a mesh in the scene, when there is one, is where the surface is found
	block.mesh_instance, block.mesh_patch_instance, block.mesh_horizon_instance = water_mesh.GetInstanceIds()
	block.gi_tinted = (RAY_QUERY and ray_materials.HasVolumes()) and 1 or 0
	block.sun_tinted = (optical_rays.IsEnabled() and ray_materials.HasVolumes()) and 1 or 0
	block.ocean_level = render3d.GetOceanLevel()
	local medium = media.presets[params.Medium]
	block.ocean_absorption[0] = medium.Absorption.x
	block.ocean_absorption[1] = medium.Absorption.y
	block.ocean_absorption[2] = medium.Absorption.z
	block.ocean_absorption[3] = medium.IOR
	block.ocean_scattering[0] = medium.Scattering.x
	block.ocean_scattering[1] = medium.Scattering.y
	block.ocean_scattering[2] = medium.Scattering.z
	block.ocean_molecular[0] = medium.Molecular.x
	block.ocean_molecular[1] = medium.Molecular.y
	block.ocean_molecular[2] = medium.Molecular.z
	block.ocean_phase_g = medium.PhaseG
	block.ocean_scattering[3] = params.Foam
	block.ocean_wave_info[0] = waves.height_std * 3.5 + 0.05 + surf.GetHeightBound()
	block.ocean_wave_info[1] = params.Caustics
	block.ocean_wave_info[2] = waves.total_slope_variance
	block.ocean_wave_info[3] = medium.AbbeNumber

	for i = 1, 2 do
		local pipeline = render3d.pipelines[get_foam_pipeline_name(WAVE_CASCADES[i])]
		block.swash_wet_tex[i - 1] = pipeline and
			pipeline.framebuffers and
			self:GetTextureIndex(pipeline:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("foam")) or
			-1
	end

	for i, cascade in ipairs(WAVE_CASCADES) do
		local pipeline = render3d.pipelines[cascade.name]
		block.wave_tex[i - 1] = pipeline and
			pipeline.framebuffers and
			self:GetTextureIndex(pipeline:GetFramebuffer():GetAttachment("wave_data")) or
			-1
		write_cascade_origin(block.wave_origin[i - 1], cascade)
		block.wave_origin[i - 1][2] = cascade.world_half
		block.wave_origin[i - 1][3] = water.GetResolvedSlopeVariance(waves, get_cascade_texel_size(cascade))
	end

	local fft_textures = ocean_fft.Update()
	block.far_tex[0] = self:GetTextureIndex(fft_textures[1].displacement)
	block.far_tex[1] = self:GetTextureIndex(fft_textures[1].derivatives)
	block.wave_choppiness = waves.choppiness
	block.far_variance = block.wave_origin[#WAVE_CASCADES - 1][3]
	block.wave_step = math.sqrt(water.GRAVITY * waves.dominant_wavelength / (2 * math.pi)) * water.GetStepTime()
	block.detail_info[0] = math.cos(waves.wind_angle)
	block.detail_info[1] = math.sin(waves.wind_angle)
	-- what the ripple octaves draw over the sea's textures, and what those under the sea's own textures draw where the
	-- surf simulation stands in for them
	local drawn = 0
	local under_textures = 0

	for octave = 0, water.RIPPLE_OCTAVES - 1 do
		local variance = (waves.ripple_variance[octave] or 0) * params.RippleStrength

		if octave < water.OCEAN_RIPPLE_OCTAVE then
			under_textures = under_textures + variance
		else
			drawn = drawn + variance
		end

		if octave < 4 then
			block.ocean_ripples_low[octave] = variance
		else
			block.ocean_ripples_high[octave - 4] = variance
		end
	end

	block.detail_info[2] = drawn
	block.detail_info[3] = under_textures
	block.sea_info[0] = params.WindSpeed
	block.sea_info[1] = params.GustAmount
	block.sea_info[2] = params.SlickAmount
	block.sea_info[3] = params.StreakAmount
	local frame = system.GetFrameNumber()

	if frame ~= sea_offset.frame then
		local drift = params.WindSpeed * SEA_DRIFT * water.GetStepTime()
		sea_offset.x = sea_offset.x + math.cos(waves.wind_angle) * drift
		sea_offset.z = sea_offset.z + math.sin(waves.wind_angle) * drift
		sea_offset.time = sea_offset.time + water.GetStepTime()
		sea_offset.frame = frame
	end

	block.sea_offset[0] = sea_offset.x
	block.sea_offset[1] = sea_offset.z
	block.sea_offset[2] = sea_offset.time
end

list.insert(
	passes,
	{
		Name = "water",
		NeedsWater = true,
		ComputePass = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r32g32b32a32_sfloat", {"water_distance", "rgba"}},
			{"r16g16b16a16_sfloat", {"inscatter", "rgba"}},
			{"r16g16b16a16_sfloat", {"reflection", "rgba"}},
			{"r16g16b16a16_sfloat", {"reflection_spread", "rgba"}},
		},
		FramebufferCount = 2,
		RayGeneration = RAY_QUERY and scene_hits.GetRayGeneration(reorder_pvar:Get()) or nil,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "color",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_water_distance",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "water_distance",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_inscatter",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "inscatter",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_reflection",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "reflection",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_reflection_spread",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "reflection_spread",
				DstStage = {"compute", "fragment"},
			},
		},
		StorageBuffers = not RAY_QUERY and {{binding_index = BINDING_OPTICAL}} or nil,
		OnPreDraw = function(self, cmd, frame, desc)
			if RAY_QUERY then
				scene_hits.Bind(self, cmd, desc, REFLECTION_BINDINGS)
			else
				ray_materials.BindOpticalVolumes(self, desc, BINDING_OPTICAL)
			end
		end,
		DescriptorSets = RAY_QUERY and
			scene_hits.GetDescriptorSets(REFLECTION_BINDINGS, "compute") or
			nil,
		SampledImages = RAY_QUERY and
			{
				{
					Name = "light_oct_map",
					Type = "sampler2DArray",
					GetDescriptor = light_occlusion.GetOcclusionDescriptor,
				},
			} or
			nil,
		CustomDeclarations = [[
								]] .. (
				RAY_QUERY and
				scene_hits.GetDeclarationGLSL(REFLECTION_BINDINGS) or
				ray_materials.GetOpticalDeclarationsGLSL(BINDING_OPTICAL)
			),
		UniformBuffers = {
			{
				Name = "water_data",
				Block = {
					render3d.camera_block,
					render3d.common_block,
					gbuffer_layout.block,
					{"scene_tex", "int"},
					{"env_tex", "int"},
					{"env_irradiance_tex", "int"},
					{"blue_noise_tex", "int"},
					{"frame", "int"},
					{"features", "int"},
					{"shaft_samples", "int"},
					{"trace_steps", "int"},
					{"rough_rays", "int"},
					{"reflection_planar", "int"},
					{"last_frame_tex", "int"},
					{"last_distance_tex", "int"},
					{"direct_diffuse_tex", "int"},
					{"prev_view", "mat4"},
					{"prev_projection", "mat4"},
					{"reflection_roughness_cutoff", "float"},
					{"sun_direction", "vec3"},
					{"primary_sun_illuminance", "float"},
					{"primary_sun_color", "vec3"},
					{"ocean_enabled", "int"},
					{"mesh_instance", "int"},
					{"mesh_patch_instance", "int"},
					{"mesh_horizon_instance", "int"},
					{"gi_tinted", "int"},
					{"sun_tinted", "int"},
					{"photon_caustics", "int"},
					caustics.coverage_block,
					{"ocean_level", "float"},
					{"ocean_absorption", "vec4"},
					{"ocean_scattering", "vec4"},
					{"ocean_molecular", "vec3"},
					{"ocean_phase_g", "float"},
					{"ocean_wave_info", "vec4"},
					{"wave_tex", "int", #WAVE_CASCADES},
					{"wave_origin", "vec4", #WAVE_CASCADES},
					{"far_tex", "int", 2},
					{"wave_choppiness", "float"},
					{"far_variance", "float"},
					{"wave_step", "float"},
					{"detail_info", "vec4"},
					{"ocean_ripples_low", "vec4"},
					{"ocean_ripples_high", "vec4"},
					{"sea_info", "vec4"},
					{"sea_offset", "vec4"},
					{"field_debug", "int"},
					{"swash_wet_tex", "int", 2},
					water_field.GetFields(),
					surf.GetFields(),
					nearshore_world.GetFields(),
					breaker_lip.GetFields(),
					surf_mist.GetFields(),
					water_impacts.GetFields(),
					medium_surface.block,
					{"shadows", scene_lights.BuildShadowsBlockLayout()},
					medium_lighting.GetFroxelLightBlockField(),
					post_source.pre_exposure_block,
					RAY_QUERY and scene_hits.block or nil,
					RAY_QUERY and atmosphere.GetBlockLayout() or nil,
					RAY_QUERY and light_occlusion.GetBlockLayout() or nil,
				},
				Write = function(self, block)
					block.time = water.GetSurfaceTime()
					local current_idx = system.GetFrameNumber() % 2 + 1

					if not render3d.IsPassEnabled("lighting") then
						block.scene_tex = -1
						block.direct_diffuse_tex = -1
					else
						block.scene_tex = self:GetTextureIndex(render3d.pipelines.lighting:GetFramebuffer(current_idx):GetAttachment("color"))
						block.direct_diffuse_tex = self:GetTextureIndex(render3d.pipelines.lighting_direct:GetFramebuffer(1):GetAttachment("direct_diffuse"))
					end

					block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
					block.env_irradiance_tex = self:GetTextureIndex(render3d.GetEnvironmentIrradianceTexture())
					block.blue_noise_tex = self:GetTextureIndex(
						assert(
							assets.GetTexture("textures/render/blue_noise.lua"),
							"the blue noise texture is not registered"
						)
					)
					block.frame = system.GetFrameNumber() % 4096
					local features = 0

					for _, feature in ipairs(FEATURES) do
						if feature.pvar:Get() then features = features + feature.bit end
					end

					block.features = features
					block.shaft_samples = shaft_samples_pvar:Get()
					block.trace_steps = trace_steps_pvar:Get()
					block.rough_rays = math.max(1, math.floor(scene_hits.rough_rays:Get() / 4 + 0.5))
					block.reflection_planar = reflection_planar_pvar:Get() and 1 or 0
					block.last_frame_tex = render3d.ShouldUseLastFrameHistory() and
						render3d.IsPassEnabled("volumetric_fog") and
						self:GetTextureIndex(post_source.GetRawSceneSourceTexture()) or
						-1
					block.last_distance_tex = self:GetTextureIndex(
						render3d.pipelines.water:GetFramebuffer((system.GetFrameNumber() + 1) % 2 + 1):GetAttachment("water_distance")
					)
					local prev_view = render3d.GetPreviousViewMatrix() or render3d.GetCamera():BuildViewMatrix()
					local prev_projection = render3d.GetPreviousProjectionMatrix() or
						render3d.GetCamera():BuildProjectionMatrix()
					prev_view:CopyToFloatPointer(block.prev_view)
					prev_projection:CopyToFloatPointer(block.prev_projection)
					local _, gi_end = ibl.GetReflectionGIRange()
					block.reflection_roughness_cutoff = gi_end
					local lights = render3d.GetLights()
					directional_shadows.GetPrimarySunDirection(lights):CopyToFloatPointer(block.sun_direction)
					block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
					directional_shadows.GetPrimarySunColor(lights):CopyToFloatPointer(block.primary_sun_color)
					scene_lights.WriteShadowBlock(self, block.shadows, lights)
					medium_lighting.WriteFroxelLightBlock(self, block)
					write_ocean(self, block)
					water_field.WriteBlock(self, block, water.GetOcean().ShoalDepth)
					surf.WriteBlock(self, block)
					nearshore_world.WriteBlock(self, block)
					breaker_lip.WriteBlock(self, block)
					surf_mist.WriteBlock(self, block)
					water_impacts.WriteBlock(self, block)
					block.field_debug = field_debug_pvar:Get() and 1 or 0
					caustics.WriteCoverageBlock(block)
					block.photon_caustics = (
							optical_rays.IsEnabled() and
							(
								caustics.IsLit() or
								path_trace.AreCausticsShown()
							)
						)
						and
						1 or
						0

					if RAY_QUERY then
						light_occlusion.WriteOcclusionBlock(block)
						atmosphere.WriteBlock(
							self,
							block,
							render3d.GetCamera():GetPosition(),
							directional_shadows.GetPrimarySunDirection(render3d.GetLights())
						)
						block.reflection_screenspace_roughness = screenspace_roughness_pvar:Get()
					end

					return block
				end,
			},
			RAY_QUERY and scene_hits.GetGIUniformBuffer() or nil,
		},
		Shader = medium_common.GetGLSL() .. [[
			static int2 water_pixel;
			static float2 in_uv;

			void set_color(float4 color) {
				out_color[water_pixel] = color;
			}

			// a breaker's lip in front of whatever the pixel shows
			static float lip_distance_t = -1.0;
			static float lip_alpha = 0.0;
			static float3 lip_radiance = float3(0.0);
			// the white water in the air in front of all that
			static float3 mist_radiance = float3(0.0);
			static float mist_left = 1.0;
			static float mist_distance = -1.0;

			void set_water_distance(float4 distance) {
				if (lip_distance_t > 0.0 && lip_alpha > 0.5) {
					distance = float4(lip_distance_t, 0.0, lip_distance_t, max(distance.w, 1e30));
				}

				// mist in front of far water must not be hazed as if it were out there. Sky pixels are left as they are
				if (mist_distance > 0.0 && mist_distance < distance.x) {
					distance = float4(mist_distance, 0.0, mist_distance, max(distance.w, 1e30));
				}

				// the sky is added later, over this pixel: it is told how much of it the mist lets through
				if (distance.z < 0.0 && mist_left < 1.0) distance.y = mist_left;

				out_water_distance[water_pixel] = distance;
			}
			]] .. post_source.GetPreExposureGLSL("water_data") .. [[

			static const int WATER_CAUSTICS = 1;
			static const int WATER_SHAFTS = 2;
			static const int WATER_RIPPLES = 4;
			static const int WATER_LIGHTS = 8;
			static const int WATER_REFLECTION_TRACE = 16;
			static const int WATER_SHORE_FOAM = 32;
			static const int WATER_INSCATTER = 64;
			static const int WATER_REFRACTION = 128;
			static const int WATER_SUN_SHADOWS = 256;
			static const int WATER_SHAFT_CAUSTICS = 512;
			static const int WATER_AMBIENT_GI = 1024;
			static const int WATER_WAVES = 2048;
			static const int WATER_ROUGHNESS = 4096;
			static const int WATER_UNIFORM_ROUGHNESS = 8192;

			bool water_feature(int bit) {
				return (water_data.features & bit) != 0;
			}

			float3 get_scene_color(float2 uv) {
				if (water_data.scene_tex == -1) return float3(0.0);
				return sample_texture(TEXTURE(water_data.scene_tex), uv).rgb / get_pre_exposure();
			}


			static float waterline = 0.0;

			// the part of the colour water_resolve smooths on its own over pixels about as far away: the light the water
			// scatters towards the eye, sampled at one jittered point a pixel and smooth but for shadows, while the scene seen
			// through it stays sharp. Seen from below the whole surface is, whose reflections of the caustics alias at grazing
			// angles and whose traced rays are a sample or two a pixel
			static float3 view_inscatter_part = float3(0.0);
			// and the light a surface seen from above mirrors: a slightly rough one is a jittered ray a pixel, which
			// water_resolve smooths over the pixels around without touching the ripples' own shading or what is seen through
			static float3 view_reflection_part = float3(0.0);
			// how much of that light the surface sends on to the eye, which changes from one face of a ripple to the next
			// and is not smoothed: the smoothed light is weighed by the pixel's own
			static float view_reflection_share = 0.0;
			static bool view_reflection_known = false;
			// how the surface tilts there, towards the eye and across: pixels on another side of a ripple mirror another
			// place and are not smoothed into this one
			static float2 view_reflection_tilt = float2(0.0);
			// how many pixels a turn of the ray by one radian moves what it lands on, with how rough the surface is
			static float view_reflection_reach = 0.0;
			static float view_reflection_alpha = 0.0;

			void set_scene_color(float3 color, float alpha) {
				float3 part = view_inscatter_part;
				float3 mirrored = view_reflection_part;
				float mirrored_share = view_reflection_share;

				if (lip_distance_t > 0.0) {
					color = lerp(color, lip_radiance, lip_alpha);
					part *= 1.0 - lip_alpha;
					mirrored_share *= 1.0 - lip_alpha;
					alpha = max(alpha, lip_alpha > 0.5 ? 1.0 : alpha);
				}

				color = color * mist_left + mist_radiance;
				color *= 1.0 + waterline * 2.5;
				part *= mist_left * (1.0 + waterline * 2.5);
				set_color(float4(min(color * get_pre_exposure(), float3(65504.0)), alpha));
				out_inscatter[water_pixel] = float4(min(part * get_pre_exposure(), float3(65504.0)), clamp(view_reflection_tilt.y, -1.0, 1.0));
				mirrored_share *= mist_left * (1.0 + waterline * 2.5);
				out_reflection[water_pixel] = float4(min(mirrored * get_pre_exposure(), float3(65504.0)), view_reflection_known ? 2.0 + clamp(view_reflection_tilt.x, -1.0, 1.0) : 0.0);
				out_reflection_spread[water_pixel] = float4(view_reflection_reach, mirrored_share, view_reflection_alpha, float(water_data.reflection_planar));
			}

			#define WATER_NEAR_PLANE (0.1 * water_data.view_scale)
			static const float WATER_MAX_SLOPE = 1.5;
			static const float WATER_MULTIPLE_SCATTERING = 0.5;
			static const float WATER_CREST_GLOW = 20.0;
			float water_particle_backscatter(float g) {
				if (abs(g) < 1e-3) return 0.5;
				return (1.0 - g) / (2.0 * g) * ((1.0 + g) / sqrt(1.0 + g * g) - 1.0);
			}
			static const int WAVE_CASCADES = ]] .. #WAVE_CASCADES .. [[;
			static const float WAVE_TEXELS_PER_WAVELENGTH = ]] .. water.WAVE_TEXELS_PER_WAVELENGTH .. [[;
			static const float WATER_OPEN_DEPTH = 2000.0;
			static const float WATER_SCREENSPACE_DISTANCE = 20000.0;

			]] .. gbuffer_layout.GetDecodeGLSL("water_data") .. [[
			]] .. screen_reconstruct.GetWorldPosFromUVGLSL("water_data") .. [[
			]] .. screen_reconstruct.GetViewRayFromUVGLSL("water_data") .. [[
			]] .. screen_refraction.GetGLSL("water_data") .. [[

]] .. glsl_common.GetSunHorizonVisibilityGLSL() .. [[

			]] .. directional_shadows.GetMediumDirectionalShadowGLSL("water_data", "get_water_sun_visibility_shadowed") .. [[

			float get_water_sun_visibility(float3 p, float3 dir) {
				return water_feature(WATER_SUN_SHADOWS) ? get_water_sun_visibility_shadowed(p, dir) : 1.0;
			}

			]] .. planet.GLSL .. glsl_common.GetNoiseGLSL() .. glsl_common.GetFresnelGLSL() .. glsl_common.GetBlueNoiseGLSL() .. glsl_common.GetPhaseGLSL() .. ibl.GetBRDFGLSLCode() .. [[
			]] .. ibl.GetEnvironmentGLSLCode() .. (
				RAY_QUERY and
				render3d.GetEmissiveGLSL() .. atmosphere.GetGLSLDefines("water_data", "water_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. SURFACES_ONLY_GLSL .. scene_hits.GetGLSL("water_data") .. scene_hits.GetDirectionGLSL() .. light_occlusion.GetSamplingGLSL("water_data") .. scene_lights.GetPointShadowGLSL("water_data")
				or
				scene_hits.CONSTANTS_GLSL .. "static const float SUN_ANGULAR_RADIUS = " .. atmosphere.SUN_ANGULAR_RADIUS .. ";\n"
			) .. [[


			// the noise texture tiles over the screen: each tile is shifted by its own amount, or the grain it leaves repeats
			float2 blue_noise_tile_shift() {
				uint3 tile = pcg3d(uint3(uint2(water_pixel / texture_size(TEXTURE(water_data.blue_noise_tex), 0)), 0x9E3779B9u));
				return float2(pcg_unorm(tile.x), pcg_unorm(tile.y));
			}

			float get_blue_noise() {
				if (water_data.blue_noise_tex == -1) return 0.5;
				float n = blue_noise_texel(TEXTURE(water_data.blue_noise_tex), water_pixel).r;
				return frac(n + blue_noise_tile_shift().x + float(water_data.frame) * 0.61803398875);
			}

			float2 get_blue_noise2(int sample_index) {
				if (water_data.blue_noise_tex == -1) return float2(0.5);
				return blue_noise_r2(blue_noise_texel(TEXTURE(water_data.blue_noise_tex), water_pixel).rg + blue_noise_tile_shift(), float(water_data.frame * water_data.rough_rays + sample_index));
			}

			]] .. medium_surface.GetGLSL("water_data") .. water_field.GetGLSL("water_data") .. surf.GetGLSL("water_data") .. [[

			]] .. surf_foam.GetGLSL("water_data") .. water_impacts.GetGLSL("water_data") .. [[

			float get_pixel_footprint(float t, float cos_incidence) {
				float pixel_angle = 2.0 / (abs(water_data.projection[1][1]) * water_data.render_size.y);
				return t * pixel_angle / sqrt(max(abs(cos_incidence), 0.03));
			}

			float4 sample_wave_cascade(int cascade, float2 world_xz, out float coverage) {
				coverage = 0.0;
				int tex = water_data.wave_tex[cascade];
				if (tex == -1) return float4(0.0);
				float4 origin = water_data.wave_origin[cascade];
				float2 uv = (world_xz - origin.xy) * (0.5 / origin.z) + 0.5;
				float2 edge = abs(uv - 0.5) * 2.0;
				coverage = 1.0 - smoothstep(0.75, 0.97, max(edge.x, edge.y));
				if (coverage <= 0.0) return float4(0.0);
				return TEXTURE(tex).SampleLevel(uv, 0.0);
			}

			]] .. nearshore_world.GetGLSL("water_data") .. breaker_lip.GetGLSL("water_data") .. surf_mist.GetGLSL("water_data") .. [[

			// rings: whether the surface simulation near the shore gets the rings of bodies in the water, which the wave textures
			// carry and the simulation does not. They cost a walk of every live source, so only the surface's own shading asks
			// for them: the light under it (shafts, caustics, the sun's way down) and the march for the surface go without
			float4 get_wave_data(float2 world_xz, float footprint, bool rings, out float resolved_variance) {
				float4 data = float4(0.0);
				resolved_variance = 0.0;
				if (!water_feature(WATER_WAVES)) return data;
				{
					const float FAR_TILE = ]] .. water.FFT_CASCADES[1].size .. [[;
					float2 uv = world_xz / FAR_TILE + 0.5 / ]] .. water.FFT_SIZE .. [[.0;
					float2 shifted = world_xz - water_data.wave_choppiness * TEXTURE(water_data.far_tex[0]).SampleLevel(uv, 0.0).xz;
					uv = shifted / FAR_TILE + 0.5 / ]] .. water.FFT_SIZE .. [[.0;
					float texel = FAR_TILE / ]] .. water.FFT_SIZE .. [[.0;
					float lod = max(log2(footprint / texel), 0.0);
					float weight = medium_surface_resolve(texel * WAVE_TEXELS_PER_WAVELENGTH, footprint);
					float4 far_derivatives = TEXTURE(water_data.far_tex[1]).SampleLevel(uv, lod);
					data = float4(TEXTURE(water_data.far_tex[0]).SampleLevel(uv, lod).y, far_derivatives.xy / (1.0 + water_data.wave_choppiness * far_derivatives.zw), 0.0);
					data *= weight;
					resolved_variance = water_data.far_variance * weight;
				}

				for (int i = WAVE_CASCADES - 1; i >= 0; i--) {
					float coverage;
					float4 cascade = sample_wave_cascade(i, world_xz, coverage);
					float texel = water_data.wave_origin[i].z * 2.0 / ]] .. WAVE_TEX_SIZE .. [[.0;
					float weight = coverage * medium_surface_resolve(texel * WAVE_TEXELS_PER_WAVELENGTH, footprint);
					data = lerp(data, cascade, weight);
					resolved_variance = lerp(resolved_variance, water_data.wave_origin[i].w, weight);
				}

				// near the shore the simulation is the surface, without the sea's whitecaps
				float near = nearshore_weight(world_xz);

				if (near > 0.0) {
					float4 surface = nearshore_surface(world_xz);
					data = lerp(data, float4(surface.x, surface.y, surface.z, 0.0), near);
					resolved_variance *= 1.0 - near;

					if (rings && water_data.impacts != 0) {
						float2 ring_slope;
						float crest;
						float ring = water_impacts(world_xz, true, 0.0, float2(]] .. NEAR_TEXEL_SIZE .. [[, 0.0), ring_slope, crest);
						data.rgb += near * float3(ring, ring_slope);
					}
				}

				return data;
			}

			float get_water_surface_height(float2 world_xz) {
				float variance;
				return water_data.ocean_level - planet_drop(world_xz) + get_wave_data(world_xz, 0.0, false, variance).r;
			}

			float sea_noise(float2 p, float seed) {
				return value_noise2(p + float2(seed * 31.7, seed * 17.3));
			}

			// how much larger the sea's surface films are than a pond's
			static const float OCEAN_FILM_SIZE = 8.0;

			// the sea here: x how much rougher its finest ripples are than in the mean wind, y the gust (0.5 the mean),
			// z the surface film and w the streaks. The gusts are the world's wind field, so they run over the water as
			// they run through the trees, and local_speed is the sea's wind here
			float4 get_sea_detail(float2 xz, out float local_speed) {
				float4 info = water_data.sea_info;
				float world_speed = length(water_data.ripple_wind.xz);
				float ratio = world_speed > 0.1 ? medium_local_wind_speed(xz) / world_speed : 1.0;
				ratio = max(lerp(1.0, ratio, info.y), 0.0);
				local_speed = info.x * ratio;
				float gust = clamp(0.5 + (ratio - 1.0) * 1.5, 0.0, 1.0);
				float film = medium_ripple_film(xz, OCEAN_FILM_SIZE, info.x);
				float2 wind = water_data.detail_info.xy;
				float2 p = xz - water_data.sea_offset.xy;
				float along = dot(p, wind);
				float across = dot(p, float2(-wind.y, wind.x)) + (sea_noise(p / 230.0, 2.0) - 0.5) * 26.0;
				float fresh_wind = smoothstep(6.0, 12.0, info.x);
				float streak = smoothstep(0.66, 0.8, sea_noise(float2(along / 380.0, across / 11.0) + float2(0.13, 0.71), 4.0)) * smoothstep(0.4, 0.62, sea_noise(float2(along / 140.0, across / 40.0) + float2(0.51, 0.29), 5.0)) * fresh_wind * info.w;
				float mean = medium_surface_octave_variance(info.x, 0.0);
				float rough = mean > 0.0 ? sqrt(medium_surface_octave_variance(local_speed, film) / mean) : 1.0;
				rough *= 1.0 - streak / max(info.w, 1e-3) * 0.45;
				return float4(rough, gust, film, streak);
			}

			static float4 sea_state = float4(1.0, 0.5, 0.0, 0.0);

			static const int OCEAN_RIPPLE_OCTAVE = ]] .. water.OCEAN_RIPPLE_OCTAVE .. [[;

			// the ripple octaves finer than the sea's textures, from its spectrum, in the wind and under the film here,
			// and as much as near says those the textures hold as well, where the surf simulation stands in for them.
			// Returns the slope variance of those the footprint does not resolve
			float add_detail_ripples(float2 p, float footprint, float local_speed, float film, float near, bool want_hess, inout float2 grad, inout float3 hess) {
				if (!water_feature(WATER_RIPPLES) || !water_feature(WATER_WAVES)) return water_data.detail_info.z + water_data.detail_info.w * near;
				float4 low = water_data.ocean_ripples_low;

				for (int o = 0; o < OCEAN_RIPPLE_OCTAVE; o++) low[o] *= near;

				MediumRipples r = medium_surface_scaled_ripples(low, water_data.ocean_ripples_high, water_data.sea_info.x, local_speed, film, water_data.detail_info.xy);
				float height;
				float2 ripple_grad;
				float lost = medium_ripple_field(r, p, footprint, want_hess, height, ripple_grad, hess);
				grad += ripple_grad;
				return lost;
			}

			// the surface height where the simulation is all of it, which needs no waves
			float shore_surface_height(float2 world_xz) {
				if (nearshore_weight(world_xz) < 0.999) return get_water_surface_height(world_xz);

				return water_data.ocean_level - planet_drop(world_xz) + nearshore_surface(world_xz).x;
			}

			// over the surf simulation the mesh is only near the surface, a triangle's width from where the water ends on the sand.
			// The surface the simulation gives, per pixel, is searched for along the ray close to the mesh's hit, or close to
			// the ground the ray ends in where the mesh was not met, so that the water's edge is the simulation's own
			float refine_shore_surface(float3 ray_dir, float3 camera_origin, float scene_limit, float mesh_t, inout float3 hit_pos) {
				bool met = mesh_t > 0.0;
				float anchor_t = met ? mesh_t : scene_limit;

				if (anchor_t > 1.0e5) return mesh_t;

				float3 anchor = camera_origin + ray_dir * anchor_t;

				float near = nearshore_weight(anchor.xz);

				if (near <= 0.0) return mesh_t;

				// ground well above the sea is not wetted by it
				if (!met && anchor.y - (water_data.ocean_level - planet_drop(anchor.xz)) > 1.5) return mesh_t;

				// water deeper than a few waves has no edge to find
				if (met && nearshore_surface(anchor.xz).w > 0.6) return mesh_t;

				float reach = min(1.0 / max(abs(ray_dir.y), 0.03), 40.0);
				float t_lo = max(anchor_t - reach, 0.0);
				float t_hi = met ? anchor_t + reach : anchor_t;
				float3 p = camera_origin + ray_dir * t_lo;

				if (p.y - shore_surface_height(p.xz) <= 0.0) return mesh_t;

				float previous = t_lo;
				float found = -1.0;

				for (int i = 1; i <= 8; i++) {
					float t = lerp(t_lo, t_hi, float(i) / 8.0);
					p = camera_origin + ray_dir * t;

					if (p.y - shore_surface_height(p.xz) <= 0.0) {
						found = t;
						break;
					}

					previous = t;
				}

				// above the water all the way: it does not reach this far, which on the sand is where it ends
				if (found < 0.0) {
					return met ? -1.0 : mesh_t;
				}

				float tm = previous;
				float tx = found;

				for (int i = 0; i < 8; i++) {
					float tmid = 0.5 * (tm + tx);
					p = camera_origin + ray_dir * tmid;

					if (p.y - shore_surface_height(p.xz) > 0.0) {
						tm = tmid;
					} else {
						tx = tmid;
					}
				}

				float hit_t = 0.5 * (tm + tx);
				hit_pos = ray_dir * hit_t;
				return hit_t;
			}

			#ifdef SCENE_HITS
			// the sea as a mesh in the scene: where a ray first meets it, from either side, or -1. Only that instance is
			// looked at, whatever else the mask lets through
			float trace_water_mesh(float3 ray_dir, float3 camera_origin, float limit, bool from_below, out float3 hit_pos) {
				RayDesc ray;
				ray.Origin = camera_origin;
				ray.TMin = 0.0;
				ray.Direction = ray_dir;
				ray.TMax = min(limit, 1.0e7);
				RayQuery<RAY_FLAG_FORCE_NON_OPAQUE> query;
				query.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_NON_OPAQUE, 0x80, ray);

				while (query.Proceed()) {
					{
						int id = int(query.CandidateInstanceID());
						// the surface is met from above or from below, whichever side the ray starts on: a ray under the sea that
						// goes down meets the layers sunk out of the way, which are not the surface
						bool upward = query.CandidateTriangleFrontFace() == MESH_UP_IS_FRONT;
						if ((id == water_data.mesh_instance || id == water_data.mesh_patch_instance || id == water_data.mesh_horizon_instance) && upward != from_below) query.CommitNonOpaqueTriangleHit();
					}
				}

				hit_pos = float3(0.0);

				if (query.CommittedStatus() == COMMITTED_NOTHING) return -1.0;

				float t = query.CommittedRayT();
				hit_pos = ray_dir * t;
				return t;
			}

			// how far a ray that is inside the sea goes before it comes out through the mesh again, or -1: the way through a wave
			// to its other side. What it finds within the first few centimetres is the surface it set out from
			float trace_water_exit(float3 ray_dir, float3 origin, float limit) {
				RayDesc ray;
				ray.Origin = origin;
				ray.TMin = 0.05;
				ray.Direction = ray_dir;
				ray.TMax = limit;
				RayQuery<RAY_FLAG_FORCE_NON_OPAQUE> query;
				query.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_NON_OPAQUE, 0x80, ray);

				while (query.Proceed()) {
					int id = int(query.CandidateInstanceID());
					// only from the inside: a ray under the sea that goes down meets the layers sunk out of the way from above,
					// and those are not a surface it comes out through
					bool upward = query.CandidateTriangleFrontFace() == MESH_UP_IS_FRONT;

					if ((id == water_data.mesh_instance || id == water_data.mesh_patch_instance || id == water_data.mesh_horizon_instance) && !upward) query.CommitNonOpaqueTriangleHit();
				}

				return query.CommittedStatus() == COMMITTED_NOTHING ? -1.0 : query.CommittedRayT();
			}

			#else
			// water_data.mesh_instance is always -1 without ray queries
			float trace_water_mesh(float3 ray_dir, float3 camera_origin, float limit, bool from_below, out float3 hit_pos) {
				hit_pos = float3(0.0);
				return -1.0;
			}

			float trace_water_exit(float3 ray_dir, float3 origin, float limit) {
				return -1.0;
			}
			#endif

			float height_map_tracing(float3 ray_dir, float plane_t, float3 camera_origin, float scene_limit, out float3 hit_pos) {
				if (water_data.mesh_instance >= 0) {
					bool mesh_from_below = camera_origin.y - get_water_surface_height(camera_origin.xz) < 0.0;
					float mesh_t = trace_water_mesh(ray_dir, camera_origin, scene_limit, mesh_from_below, hit_pos);
					return refine_shore_surface(ray_dir, camera_origin, scene_limit, mesh_t, hit_pos);
				}

				float wave_bound = water_data.ocean_wave_info.x;

				if (water_data.wave_tex[0] == -1) {
					hit_pos = ray_dir * plane_t;
					return plane_t;
				}

				float camera_height = camera_origin.y - get_water_surface_height(camera_origin.xz);

				if (camera_height >= 0.0) {
					float2 top_hit = planet_sphere_intersect(camera_origin, ray_dir, water_data.ocean_level + wave_bound);
					float2 bottom_hit = planet_sphere_intersect(camera_origin, ray_dir, water_data.ocean_level - wave_bound);
					float t = max(top_hit.x, 0.0);
					float t_end = min(bottom_hit.x > 0.0 ? bottom_hit.x : top_hit.y, scene_limit);

					if (t >= t_end) return -1.0;

					float horizontal = sqrt(max(1.0 - ray_dir.y * ray_dir.y, 0.0));
					float approach = WATER_MAX_SLOPE * horizontal + max(-ray_dir.y, 0.0);
					float prev_t = t;
					bool crossed = false;
					bool reached_end = false;
					float last_h = 1.0;

					for (int i = 0; i < water_data.trace_steps; i++) {
						float3 p = ray_dir * t + camera_origin;
						float h = p.y - get_water_surface_height(p.xz);
						last_h = h;

						if (h < 0.0) {
							crossed = true;
							break;
						}

						if (t >= t_end) {
							reached_end = true;
							break;
						}

						prev_t = t;
						t = min(t + max(h / approach, 0.008 * t + 0.02), t_end);
					}

					if (!crossed && !reached_end) {
						hit_pos = ray_dir * t;
						return t;
					}

					if (!crossed) {
						float mean_t = planet_surface_t(camera_origin, ray_dir, water_data.ocean_level);

						if (last_h < wave_bound * 2.0 && mean_t > 0.0 && mean_t < scene_limit) {
							hit_pos = ray_dir * mean_t;
							return mean_t;
						}

						return -1.0;
					}

					float tm = prev_t;
					float tx = t;

					for (int i = 0; i < 14; i++) {
						float tmid = 0.5 * (tm + tx);
						float3 pmid = ray_dir * tmid + camera_origin;

						if (pmid.y - get_water_surface_height(pmid.xz) > 0.0) {
							tm = tmid;
						} else {
							tx = tmid;
						}
					}

					float hit_t = 0.5 * (tm + tx);
					hit_pos = ray_dir * hit_t;
					return hit_t;
				}

				float vertical_span = abs(camera_height) + wave_bound * 4.0;
				float search_radius = clamp(vertical_span / max(abs(ray_dir.y), 0.02), 8.0, 256.0);

				if (plane_t <= 0.0 && camera_height >= 0.0) {
					search_radius = min(search_radius, lerp(24.0, 64.0, smoothstep(0.0, wave_bound * 1.7, camera_height)));
				}

				if (plane_t > 0.0 && camera_height >= 0.0) {
					search_radius = clamp(wave_bound * 2.6 / max(abs(ray_dir.y), 0.002), 8.0, 8192.0);
				}

				float tm = max(plane_t - search_radius, 0.0);

				if (tm >= scene_limit) return -1.0;

				float tx = min(plane_t + search_radius, scene_limit);
				float start_t = tm;
				float start_h = 0.0;

				if (camera_height >= 0.0 && tm <= 0.0) {
					start_t = 0.0;
					start_h = camera_height;
				} else {
					float3 pstart = ray_dir * start_t;
					start_h = (pstart.y + camera_origin.y) - get_water_surface_height(pstart.xz + camera_origin.xz);
				}

				float prev_t = start_t;
				float prev_h = start_h;
				float3 pend = ray_dir * tx;
				float end_h = (pend.y + camera_origin.y) - get_water_surface_height(pend.xz + camera_origin.xz);
				int trace_samples = int(lerp(32.0, 96.0, 1.0 - smoothstep(0.08, 0.35, abs(ray_dir.y))));
				float trace_bias = lerp(1.15, 2.75, 1.0 - smoothstep(0.08, 0.35, abs(ray_dir.y)));
				bool found_bracket = false;

				for (int i = 1; i <= 96; i++) {
					if (i > trace_samples) break;
					float sample_frac = pow(float(i) / float(trace_samples), trace_bias);
					float sample_t = lerp(start_t, tx, sample_frac);
					float3 psample = ray_dir * sample_t;
					float sample_h = (psample.y + camera_origin.y) - get_water_surface_height(psample.xz + camera_origin.xz);

					if (sample_h * prev_h <= 0.00) {
						tm = prev_t;
						tx = sample_t;
						found_bracket = true;
						break;
					}

					prev_t = sample_t;
					prev_h = sample_h;
				}

				if (!found_bracket) {
					if (start_h * end_h > 0.0) {
						float mean_t = planet_surface_t(camera_origin, ray_dir, water_data.ocean_level);

						if (camera_height >= 0.0 && mean_t > 0.0 && mean_t < scene_limit) {
							hit_pos = ray_dir * mean_t;
							return mean_t;
						}

						return -1.0;
					}

					tm = start_t;
				}

				float3 pm = ray_dir * tm;
				float hm = (pm.y + camera_origin.y) - get_water_surface_height(pm.xz + camera_origin.xz);

				for (int i = 0; i < 14; i++) {
					float tmid = 0.5 * (tm + tx);
					float3 pmid = ray_dir * tmid;
					float hmid = (pmid.y + camera_origin.y) - get_water_surface_height(pmid.xz + camera_origin.xz);
					if (hmid * hm > 0.0) {
						tm = tmid;
						hm = hmid;
					} else {
						tx = tmid;
					}
				}

				float tfinal = 0.5 * (tm + tx);
				hit_pos = ray_dir * tfinal;
				return tfinal;
			}


			optical_volume water_record(int i) {
				return optical_volumes[optical_ranges.x + i];
			}

			float4x4 water_volume_to_local(int i) {
				return water_record(i).to_local;
			}

			float4 water_volume_shape(int i) {
				return float4(water_record(i).shape, water_record(i).surface_y);
			}

			float4 water_volume_absorption(int i) {
				return float4(water_record(i).absorption, water_record(i).ior);
			}

			float4 water_volume_scattering(int i) {
				return float4(water_record(i).scattering, water_record(i).roughness);
			}

			// how far the waves move the surface at most, the longest of them, how much of the wind's waves the volume takes, foam
			float4 water_volume_waves(int i) {
				return float4(water_record(i).wave, water_record(i).wave_length, water_record(i).wave_scale, water_record(i).foam);
			}

			float4 water_volume_flow(int i) {
				return float4(water_record(i).flow, water_record(i).caustics, water_record(i).abbe);
			}

			float4 water_volume_misc(int i) {
				return float4(water_record(i).closed, water_record(i).g, 0.0, 0.0);
			}

			bool intersect_volume(int i, float3 ray_origin, float3 ray_dir, out float t_entry, out float t_exit, out bool top) {
				return medium_volume_intersect(water_volume_to_local(i), water_volume_shape(i).xyz, 0.0, ray_origin, ray_dir, t_entry, t_exit, top);
			}

			float get_volume_exit(int i, float3 ray_origin, float3 ray_dir) {
				float t_entry;
				float t_exit;
				bool top;
				if (!intersect_volume(i, ray_origin, ray_dir, t_entry, t_exit, top)) return 0.0;
				return t_exit;
			}

			// how far past its sides and bottom a volume still counts a surface as its own: floors and walls are often built
			// flush with it, and a test without slack flips from pixel to pixel and frame to frame along them
			static const float VOLUME_SLACK = 0.05;

			bool is_inside_volume(int i, float3 p) {
				float4 shape = water_volume_shape(i);
				float3 local = (mul(float4(p, 1.0), water_volume_to_local(i))).xyz;
				return all((abs(local.xz) <= shape.xz + VOLUME_SLACK)) && local.y <= 0.0 && local.y >= -shape.y - VOLUME_SLACK;
			}

			MediumRipples get_volume_ripple_set(int i, float2 world_xz) {
				return medium_surface_volume_ripples(water_volume_waves(i).z, water_volume_waves(i).y, water_volume_flow(i).xy, world_xz);
			}

			// the slope variance of all the ripples a volume draws, before any are left to the roughness
			float get_volume_ripple_variance(int i, float2 world_xz) {
				MediumRipples r = get_volume_ripple_set(i, world_xz);
				return dot(r.low, float4(1.0)) + dot(r.high, float4(1.0)) + r.finer;
			}

			float get_volume_ripples(int i, float2 world_xz, float footprint, bool want_hess, out float2 grad, inout float3 hess) {
				float height;
				float lost = medium_ripple_field(get_volume_ripple_set(i, world_xz), world_xz, footprint, want_hess, height, grad, hess);
				float2 ring_slope;
				float crest;
				water_impacts(world_xz, false, water_volume_shape(i).w, float2(footprint, 0.0), ring_slope, crest);
				grad += ring_slope;
				return lost;
			}

			// the ripples that light the floor s (the depth times 1 - 1 / ior) below in a pattern, see medium_ripples_for_caustic
			void get_volume_caustic_ripples(int i, float2 world_xz, float footprint, float s, out float2 grad, inout float3 hess) {
				float height;
				medium_ripple_field(medium_ripples_for_caustic(get_volume_ripple_set(i, world_xz), s), world_xz, footprint, true, height, grad, hess);
				float2 ring_slope;
				float crest;
				water_impacts(world_xz, false, water_volume_shape(i).w, float2(footprint, 0.0), ring_slope, crest);
				grad += ring_slope;
			}

			static const int VOLUME_SURFACE_STEPS = 12;
			static const int VOLUME_SURFACE_REFINE = 5;

			// where a ray from above meets a volume's surface as its ripples move it: searched for through the slab they
			// can reach, from above it down to t_end. t_still is where the ray crosses the still surface, which stands
			// in where the ray finds no surface before t_end
			float find_volume_surface(int i, float3 origin, float3 dir, float t_still, float t_end, float footprint) {
				float bound = water_volume_waves(i).x;
				if (bound <= 1e-4 || dir.y > -1e-4 || !water_feature(WATER_WAVES)) return t_still;

				float surface_y = water_volume_shape(i).w;
				MediumRipples r = get_volume_ripple_set(i, (origin + dir * t_still).xz);
				float t0 = max((surface_y + bound - origin.y) / dir.y, 0.0);
				float t1 = min((surface_y - bound - origin.y) / dir.y, t_end);
				float3 p = origin + dir * t0;
				if (p.y - surface_y - medium_ripple_height(r, p.xz, footprint) <= 0.0) return t0;
				float before = t0;

				for (int s = 1; s <= VOLUME_SURFACE_STEPS; s++) {
					float t = lerp(t0, t1, float(s) / float(VOLUME_SURFACE_STEPS));
					p = origin + dir * t;

					if (p.y - surface_y - medium_ripple_height(r, p.xz, footprint) <= 0.0) {
						for (int b = 0; b < VOLUME_SURFACE_REFINE; b++) {
							float mid = 0.5 * (before + t);
							float3 q = origin + dir * mid;
							if (q.y - surface_y - medium_ripple_height(r, q.xz, footprint) > 0.0) before = mid; else t = mid;
						}

						return t;
					}

					before = t;
				}

				return t_still;
			}

			struct Water {
				int volume;
				float3 absorption;
				float3 particles;
				float3 molecular;
				float g;
				float ior;
				float abbe;
				float surface_y;
				float foam;
				float caustics;
				float roughness;
				float closed;
				float2 flow;
			};

			Water get_ocean_water(float3 world_pos) {
				Water w;
				w.volume = -1;
				w.absorption = water_data.ocean_absorption.rgb;
				w.particles = water_data.ocean_scattering.rgb;
				w.molecular = water_data.ocean_molecular;
				w.g = water_data.ocean_phase_g;
				w.ior = water_data.ocean_absorption.w;
				w.abbe = water_data.ocean_wave_info.w;
				w.surface_y = water_data.ocean_level - planet_drop(world_pos.xz);
				w.foam = water_data.ocean_scattering.w;
				w.caustics = water_data.ocean_wave_info.y;
				w.roughness = 0.0;
				w.closed = 0.0;
				w.flow = float2(0.0);
				return w;
			}

			Water get_volume_water(int i) {
				Water w;
				w.volume = i;
				w.absorption = water_volume_absorption(i).rgb;
				w.particles = water_volume_scattering(i).rgb;
				w.molecular = water_record(i).molecular;
				w.g = water_volume_misc(i).y;
				w.ior = water_volume_absorption(i).w;
				w.abbe = water_volume_flow(i).w;
				w.surface_y = water_volume_shape(i).w;
				w.foam = water_volume_waves(i).w;
				w.caustics = water_volume_flow(i).z;
				w.roughness = water_volume_scattering(i).w;
				w.closed = water_volume_misc(i).x;
				w.flow = water_volume_flow(i).xy;
				return w;
			}

			static const float VOLUME_EDGE_BLEND = 12.0;

			Water mix_water(Water a, Water b, float t) {
				Water w = b;
				w.absorption = lerp(a.absorption, b.absorption, t);
				w.particles = lerp(a.particles, b.particles, t);
				w.molecular = lerp(a.molecular, b.molecular, t);
				w.g = lerp(a.g, b.g, t);
				w.ior = lerp(a.ior, b.ior, t);
				w.abbe = lerp(a.abbe, b.abbe, t);
				w.foam = lerp(a.foam, b.foam, t);
				w.caustics = lerp(a.caustics, b.caustics, t);
				w.roughness = lerp(a.roughness, b.roughness, t);
				w.closed = lerp(a.closed, b.closed, t);
				w.flow = lerp(a.flow, b.flow, t);
				return w;
			}

			float3 get_extinction(Water w) {
				return w.absorption + w.molecular + w.particles;
			}

			float3 water_scatter(Water w, float mu) {
				return medium_scatter_phase(w.molecular, w.particles, w.g, mu);
			}

			float3 get_sun_illuminance() {
				float above_horizon = smoothstep(-0.02, 0.04, water_data.sun_direction.y);
				return water_data.primary_sun_color * (water_data.primary_sun_illuminance * above_horizon);
			}

			float3 get_underwater_sun_dir(Water w, out float transmission) {
				float3 sun = normalize(water_data.sun_direction);
				float cos_i = max(sun.y, 0.0);
				transmission = 1.0 - fresnel_dielectric(cos_i, 1.0 / w.ior);
				return normalize(float3(-sun.x / w.ior, -medium_refracted_cosine(cos_i, w.ior), -sun.z / w.ior));
			}

			float3 get_ambient_irradiance(float3 P) {
				float3 sky = sample_environment_irradiance(water_data.env_irradiance_tex, float3(0.0, 1.0, 0.0));
				#ifdef SCENE_HITS
				if (scene_hits_ready() && water_feature(WATER_AMBIENT_GI)) {
					float weight;
					float4 gi = gi_sample_irradiance(P, float3(0.0, 1.0, 0.0), float3(0.0, 1.0, 0.0), weight);
					if (weight > 0.0) return gi.rgb;
				}
				#endif
				return sky;
			}

			float3 integrate_attenuated(float3 sigma, float depth_start, float rate, float len, float mu) {
				float3 x = sigma * ((1.0 + rate / mu) * len);
				float3 first = exp(-sigma * (depth_start / mu));
				float3 last = exp(-sigma * (depth_start / mu) - x);
				float3 series = first * (1.0 - x * (0.5 - x / 6.0));
				bool3 near_zero = (abs(x) < float3(1e-3));
				return len * select(near_zero, series, (first - last) / select(near_zero, float3(1.0), x));
			}

			#define WATER_LIGHT_RANGE (40.0 * water_data.view_scale)
			static const int WATER_LIGHT_SAMPLES = 4;
			static const int WATER_LIGHT_MAX_PER_SAMPLE = 6;

			float3 get_caustic(Water w, float3 world_pos, float footprint, int newton_steps, float fade, bool detail);

			#ifdef SCENE_HITS
			]] .. medium_lighting.GetLocalLightsGLSL(
				"water_data",
				"WATER_LIGHT_MAX_PER_SAMPLE",
				{
					name = "get_water_local_light_scattering",
					params = "Water w, float3 sigma",
					phase = "water_scatter(w, mu)",
					attenuation = "exp(-sigma * (light.position.y > w.surface_y ? min(dist, max(w.surface_y - world_pos.y, 0.0) / max(L.y, 0.1)) : dist))",
				}
			) .. gi.GetMediumGLSL() .. medium_lighting.GetProbeAmbientGLSL("water_data") .. [[
			#endif


			float get_bent_sun_visibility(Water w, float3 p, float3 normal, float3 sun_dir, float depth, int rays, bool straight_fallback);

			float water_shaft_sample(Water w, float3 sun_dir, float shaft_focus, float3 p) {
				// the same way down as the sun on the floor, so the shafts' shadows line up with the floor's: one ray a sample,
				// the shaft's samples and frames average them
				float shaft = get_bent_sun_visibility(w, p, float3(0.0), sun_dir, max(w.surface_y - p.y, 0.0), 1, false);

				if (shaft_focus > 0.0 && shaft > 0.0) {
					shaft *= lerp(1.0, get_caustic(w, p, get_pixel_footprint(distance(p, water_data.camera_position.xyz), 1.0), 0, 3.0, false).g, shaft_focus);
				}

				return shaft;
			}

			]] .. medium_common.GetShaftGLSL{
				name = "water_shaft",
				params = "Water w, float3 sun_dir, float shaft_focus",
				sample = "float3(water_shaft_sample(w, sun_dir, shaft_focus, p))",
			} .. [[

			float3 get_water_inscatter(Water w, float3 origin, float3 dir, float len, float jitter, out float3 transmittance) {
				float3 sigma = get_extinction(w);
				transmittance = exp(-sigma * len);
				float depth_start = max(w.surface_y - origin.y, 0.0);
				float rate = -dir.y;
				float sun_transmission;
				float3 sun_dir = get_underwater_sun_dir(w, sun_transmission);
				float sun_mu = max(-sun_dir.y, 0.05);
				float3 sun_light = get_sun_illuminance() * sun_transmission;
				float visibility = 0.0;

				if (dot(sun_light, sun_light) > 0.0 && water_feature(WATER_SHAFTS)) {
					float shadow_len = min(len, 60.0 * water_data.view_scale);

					float shaft_focus = 1.0 - smoothstep(25.0 * water_data.view_scale, 140.0 * water_data.view_scale, distance(origin, water_data.camera_position.xyz));

					int shaft_samples = min(len < 2.0 ? 2 : (len < 8.0 ? 4 : 8), water_data.shaft_samples);

					visibility = water_shaft(w, sun_dir, shaft_focus, origin, dir, shadow_len, shaft_samples, jitter, float3(0.0)).x / max(shadow_len, 1e-4);
				}

				float3 backscatter = w.molecular * 0.5 + w.particles * water_particle_backscatter(w.g);
				float3 diffuse_scatter = backscatter * (WATER_MULTIPLE_SCATTERING * 0.33 * 4.0) / (w.absorption + backscatter) * sigma / PI;
				float3 sun_scatter = sun_light * visibility * (water_scatter(w, dot(-dir, sun_dir)) + diffuse_scatter) * integrate_attenuated(sigma, depth_start, rate, len, sun_mu);
				float particle_share = lerp(water_particle_backscatter(w.g), 1.0 - water_particle_backscatter(w.g), 0.5 + 0.5 * dir.y) / (2.0 * PI);
				float3 sky_phase = w.molecular / (4.0 * PI) + w.particles * particle_share;
				float3 ambient = sample_environment_irradiance(water_data.env_irradiance_tex, float3(0.0, 1.0, 0.0));

				#ifdef SCENE_HITS
				if (scene_hits_ready() && water_feature(WATER_AMBIENT_GI)) {
					float f = jitter;
					float3 ambient_point = origin + dir * (min(len, 60.0) * f * f);
					ambient = medium_probe_ambient(ambient_point, get_ambient_irradiance(ambient_point));
				}
				#endif

				// the irradiance is stored over pi: the sky's radiance, which fills the 2 pi steradians above, and over pi of the
				// illuminance the diffuse share takes like the sun's
				float3 sky_scatter = PI * ambient * (2.0 * sky_phase + diffuse_scatter) * integrate_attenuated(sigma, depth_start, rate, len, 0.75);
				float3 light_scatter = float3(0.0);

				#ifdef SCENE_HITS
				if (scene_hits_ready() && water_feature(WATER_LIGHTS)) {
					float light_len = min(len, WATER_LIGHT_RANGE);

					for (int i = 0; i < WATER_LIGHT_SAMPLES; i++) {
						float t = light_len * (float(i) + jitter) / float(WATER_LIGHT_SAMPLES);
						float3 point_light = get_water_local_light_scattering(dir, origin + dir * t, w, sigma);
						light_scatter += point_light * exp(-sigma * t) * (light_len / float(WATER_LIGHT_SAMPLES));
					}
				}
				#endif

				return sun_scatter + sky_scatter + light_scatter;
			}

			]] .. caustics.GetCoverageGLSL("water_data") .. [[

			static const float WET_DARKENING = 0.38;

			// whether the sun reaches p under the water along the way it really comes: bent down where it crosses the surface
			// and wobbled by the waves there, so the shadow of what stands over the water lands nearer than along the straight
			// line and its edge moves with the waves. sun_dir is the bent direction the light travels in.
			// A few rays a pixel, stratified and turned each frame for the antialiasing to average: each leaves from a point of
			// the sun's disc, and where it crosses the surface is spread by the ripples finer than the slope read here and the
			// surface's roughness, which bend each ray their own way
			static const int BENT_SUN_RAYS = 4;

			float get_bent_sun_visibility(Water w, float3 p, float3 normal, float3 sun_dir, float depth, int rays, bool straight_fallback) {
				float under = depth / max(-sun_dir.y, 0.05);
				float2 target = p.xz - sun_dir.xz * under;
				float2 center = target;
				float slope_spread = 0.0;

				if (depth > 0.0) {
					float filter_size = max(get_pixel_footprint(distance(p, water_data.camera_position.xyz), 1.0), depth * 0.012);
					float2 grad = float2(0.0);
					float3 hess = float3(0.0);
					float lost = 0.0;

					if (w.volume >= 0) {
						lost = get_volume_ripples(w.volume, target, filter_size, false, grad, hess);
					} else {
						float resolved;
						grad = get_wave_data(target, filter_size, false, resolved).gb;
						lost = max(water_data.ocean_wave_info.z - resolved, 0.0);
					}

					// the inverse of the caustic's mapping: light through xz lands at xz + s * slope, one fixed point step back
					float s = depth * (1.0 - 1.0 / w.ior);
					center = target - s * grad;
					// about two deviations of the slopes it does not resolve
					slope_spread = 2.0 * s * sqrt(w.roughness * w.roughness + lost);
				}

				float3 sun_center = normalize(water_data.sun_direction);
				float3 sun_t = normalize(cross(sun_center, abs(sun_center.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
				float3 sun_b = cross(sun_center, sun_t);
				float2 noise = get_blue_noise2(0);
				float visible = 0.0;

				for (int k = 0; k < rays; k++) {
					float stratum = (float(k) + noise.x) / float(rays);
					float angle = 6.28318530718 * (noise.y + float(k) * 0.38196601125);
					float2 disc = sqrt(stratum) * float2(cos(angle), sin(angle));
					float3 tilt = (sun_t * disc.x + sun_b * disc.y) * SUN_ANGULAR_RADIUS;
					float3 sun = normalize(sun_center + tilt);
					float spread_angle = 6.28318530718 * frac(noise.x + float(k) * 0.61803398875);
					float2 spread = sqrt(frac(noise.y + float(k) / float(rays))) * float2(cos(spread_angle), sin(spread_angle));
					// a ray from a point of the disc beside the sun's centre comes down beside the centre's under the water too
					float2 xz = center + tilt.xz * (under / w.ior) + spread * slope_spread;
					float3 surface = float3(xz.x, w.surface_y, xz.y);

					#ifdef SCENE_HITS
					if (scene_hits_ready() && water_feature(WATER_SUN_SHADOWS)) {
						float3 origin = p + normal * 0.02;
						float3 to_surface = surface - origin;
						float length_under = length(to_surface);

						if ((length_under <= 0.06 || scene_hit_visible(origin, to_surface / length_under, length_under - 0.05)) && scene_hit_visible(surface + float3(0.0, 0.01, 0.0), sun, SCENE_HIT_MAX_DISTANCE)) visible += 1.0;

						continue;
					}
					#endif

					// without rays only the shadow map is left, which sees nothing under the water from the surface: the straight
					// line keeps what stands in the water casting its shadow where asked
					return get_water_sun_visibility(surface, sun_center) * (straight_fallback ? get_water_sun_visibility(p + normal * 0.1, sun_center) : 1.0);
				}

				return visible / float(rays);
			}

			float3 relight_submerged(Water w, float2 uv, float3 scene_color, float3 world_pos, float3 caustic) {
				float depth = w.surface_y - world_pos.y;
				float soaked = depth > 0.0 ? 1.0 : 0.0;
				float near = w.volume < 0 ? nearshore_weight(world_pos.xz) : 0.0;

				// near the shore the water over the floor is the simulation's, above or below the sea's level. The floor there
				// was wetted as a material, so it is not darkened again here
				if (near > 0.0) {
					float film = nearshore_surface(world_pos.xz).w;
					depth = lerp(depth, film, near);
					soaked = lerp(soaked, smoothstep(0.0, 0.02, film), near);
				}

				if (soaked <= 0.0 || (w.volume >= 0 && water_data.photon_caustics != 0 && caustic_covered(int(water_data.caustic_sun.w), float3(0.0), world_pos))) return scene_color;
				float3 sigma = get_extinction(w);
				float sun_transmission;
				float3 sun_dir = get_underwater_sun_dir(w, sun_transmission);
				float3 normal = gbuffer_normal(uv);
				float porous = 1.0 - gbuffer_metallic(uv);
				float3 albedo = gbuffer_albedo(uv) * porous;
				float no_l = max(dot(normal, normalize(water_data.sun_direction)), 0.0);
				float shadow = get_water_sun_visibility(world_pos + normal * 0.1, water_data.sun_direction);
				depth = max(depth, 0.0);
				float3 sun_path = exp(-sigma * (depth / max(-sun_dir.y, 0.05)));
				float3 sky_path = exp(-sigma * (depth / 0.75));
				float3 sun_in_scene = water_data.sun_tinted != 0 ? sun_path : float3(1.0);
				float3 sun_diffuse = albedo / PI * get_sun_illuminance() * sun_in_scene;
				// the sun the lighting pass put in the pixel, along the straight line and through its own shadow
				float3 direct = min(sun_diffuse * (no_l * shadow), scene_color);

				// the scene was lit with the lighting pass's own sun shadow, sharper than the one above and not pushed off the
				// surface: where it took the sun away and the one above did not, what is left of the pixel is ambient light,
				// which must not be dimmed along the sun's path and patterned with its caustics
				if (water_data.direct_diffuse_tex >= 0) {
					int2 size = texture_size(TEXTURE(water_data.direct_diffuse_tex), 0);
					direct = min(direct, fetch_texel(TEXTURE(water_data.direct_diffuse_tex), clamp(int2(uv * float2(size)), int2(0), size - 1), 0).rgb / get_pre_exposure());
				}

				float3 rest = scene_color - direct;
				// and the sun that is there, bent at the surface: the light crossing a unit of surface spreads over the floor
				// the same as above it, and a wall takes it at the angle of the bent ray
				float bent_no_l = max(dot(normal, -sun_dir), 0.0) * max(normalize(water_data.sun_direction).y, 0.0) / max(-sun_dir.y, 0.05);
				float3 bent = sun_diffuse * bent_no_l * (bent_no_l > 0.0 ? get_bent_sun_visibility(w, world_pos, normal, sun_dir, depth, BENT_SUN_RAYS, true) : 0.0);
				return (bent * (water_data.sun_tinted != 0 ? float3(1.0) : sun_path) * (sun_transmission * caustic) + rest * (water_data.gi_tinted != 0 ? float3(1.0) : sky_path)) * lerp(1.0, WET_DARKENING, porous * soaked * (1.0 - near));
			}

			static const float WET_REACH = 0.6;

			// the height above the nearest water surface under a point, and that surface's wave height
			float2 get_height_above_water(float3 world_pos) {
				float2 above = float2(water_data.ocean_enabled != 0 ? world_pos.y + planet_drop(world_pos.xz) - water_data.ocean_level : 1e30, water_data.ocean_wave_info.x);

				for (int i = 0; i < optical_ranges.y; i++) {
					float3 local = (mul(float4(world_pos, 1.0), water_volume_to_local(i))).xyz;
					float4 shape = water_volume_shape(i);

					if (abs(local.x) <= shape.x + VOLUME_SLACK && abs(local.z) <= shape.z + VOLUME_SLACK && world_pos.y > shape.w - 1.0 && world_pos.y - shape.w < above.x) {
						above = float2(world_pos.y - shape.w, water_record(i).wave);
					}
				}

				return above;
			}

			static const float SWASH_LEVEL_BIAS = ]] .. SWASH_LEVEL_BIAS .. [[;

			float get_swash_wetness(float3 world_pos) {
				float level = 0.0;

				for (int i = 1; i >= 0; i--) {
					int tex = water_data.swash_wet_tex[i];
					if (tex < 0) continue;
					float4 origin = water_data.wave_origin[i];
					float2 uv = (world_pos.xz - origin.xy) * (0.5 / origin.z) + 0.5;
					float2 edge = abs(uv - 0.5) * 2.0;
					float coverage = 1.0 - smoothstep(0.75, 0.97, max(edge.x, edge.y));
					if (coverage <= 0.0) continue;
					level = lerp(level, TEXTURE(tex).SampleLevel(uv, 0.0).g, coverage);
				}

				if (level <= 0.0) return 0.0;

				return 1.0 - smoothstep(-0.02, 0.03, world_pos.y + planet_drop(world_pos.xz) - water_data.ocean_level - (level - SWASH_LEVEL_BIAS));
			}

			float get_wetness(float3 world_pos, float above, float wave) {
				float reach = (min(WET_REACH, 0.08 + wave * 2.0) + wave * 0.3) * lerp(0.75, 1.25, value_noise2(world_pos.xz * 0.5) * 0.6 + value_noise2(world_pos.xz * 1.1 + 5.3) * 0.4);
				// where the surf is simulated, sand beyond its patch is soaked no higher than the simulation reaches
				if (water_data.near_surface_tex >= 0) reach *= 0.55;
				return 1.0 - smoothstep(reach * 0.35, reach, above);
			}

			float3 apply_wetness(float2 uv, float3 color, float3 world_pos, float3 view_dir, float wetness, float film) {
				if (wetness <= 0.0) return color;
				float3 normal = gbuffer_normal(uv);
				color *= lerp(1.0, WET_DARKENING, wetness * (1.0 - gbuffer_metallic(uv)));
				float perceptual = lerp(0.45, 0.25, film);
				float alpha = perceptual * perceptual;
				float no_v = max(dot(normal, view_dir), 1e-3);
				float3 sun = normalize(water_data.sun_direction);
				float no_l = max(dot(normal, sun), 0.0);
				float3 half_dir = normalize(view_dir + sun);
				float sun_specular = no_l > 0.0 ? D_GGXAlpha(alpha, max(dot(normal, half_dir), 0.0)) * V_SmithGGXCorrelated(alpha, no_v, no_l) * fresnel_dielectric(max(dot(view_dir, half_dir), 0.0), 1.0 / 1.33) * no_l * get_water_sun_visibility(world_pos + normal * 0.05, sun) : 0.0;
				float3 sky_up = sample_environment_irradiance(water_data.env_irradiance_tex, float3(0.0, 1.0, 0.0));
				float3 ambient = get_ambient_irradiance(world_pos + normal * 0.1);
				float sky_openness = min(dot(ambient, float3(0.2126, 0.7152, 0.0722)) / max(dot(sky_up, float3(0.2126, 0.7152, 0.0722)), 1e-6), 1.0);
				float3 sky = sample_environment_specular(water_data.env_tex, reflect(-view_dir, normal), normal, perceptual) * fresnel_dielectric(no_v, 1.0 / 1.33) * sky_openness;
				return color + (sky + get_sun_illuminance() * sun_specular) * wetness * lerp(0.12, 1.0, film);
			}

			]] .. medium_surface.GetCausticGLSL(
				"water_data",
				{
					name = "water_caustic",
					params = "Water w",
					refilter = "(w.volume < 0)",
					gradient = [=[
if (w.volume >= 0) {
			get_volume_caustic_ripples(w.volume, xz, filter_size, s.g, grad, hess);
		} else {
			float e = filter_size;
			float variance;
			float2 gx = get_wave_data(xz + float2(e, 0.0), filter_size, false, variance).gb - get_wave_data(xz - float2(e, 0.0), filter_size, false, variance).gb;
			float2 gz = get_wave_data(xz + float2(0.0, e), filter_size, false, variance).gb - get_wave_data(xz - float2(0.0, e), filter_size, false, variance).gb;
			hess = float3(gx.x, gz.y, 0.5 * (gx.y + gz.x)) / (2.0 * e);
			if (detail) add_detail_ripples(xz, filter_size, water_data.sea_info.x, 0.0, nearshore_weight(xz), true, grad, hess);
		}]=],
				}
			) .. [[

			float3 get_caustic(Water w, float3 world_pos, float footprint, int newton_steps, float fade, bool detail) {
				if (w.caustics <= 0.0 || !water_feature(detail ? WATER_CAUSTICS : WATER_SHAFT_CAUSTICS) || (detail && w.volume >= 0 && water_data.photon_caustics != 0 && caustic_covered(int(water_data.caustic_sun.w), float3(0.0), world_pos))) return float3(1.0);
				float sun_transmission;
				float3 sun_dir = get_underwater_sun_dir(w, sun_transmission);
				float depth = max(w.surface_y - world_pos.y, 0.0);
				float near = w.volume < 0 ? nearshore_weight(world_pos.xz) : 0.0;
				if (near > 0.0) depth = lerp(depth, nearshore_surface(world_pos.xz).w, near);
				if (depth <= 0.0) return float3(1.0);
				return water_caustic(w, world_pos, footprint, newton_steps, fade, detail, depth, sun_dir, w.ior, w.abbe, w.caustics);
			}


			float3 get_last_frame_color(float3 world_pos, float2 uv) {
				if (water_data.last_frame_tex == -1) return get_scene_color(uv);

				float4 prev_clip = mul((mul(float4(world_pos, 1.0), water_data.prev_view)), water_data.prev_projection);

				if (prev_clip.w <= 1e-5) return get_scene_color(uv);

				float2 prev_uv = prev_clip.xy / prev_clip.w * 0.5 + 0.5;

				if (!screen_refraction_on_screen(prev_uv)) return get_scene_color(uv);

				// with water in front of it, a reflection would feed on itself and end up black or white
				if (TEXTURE(water_data.last_distance_tex).SampleLevel(prev_uv, 0.0).b >= 0.0) return get_scene_color(uv);

				return sample_texture(TEXTURE(water_data.last_frame_tex), prev_uv).rgb / get_previous_pre_exposure();
			}

			float scene_depth_at(float2 uv) {
				return TEXTURE(water_data.depth_tex).SampleLevel(uv, 0.0).r;
			}

			static const int WATER_SCREEN_WAY_TAPS = 32;

			bool trace_water_reflection(float3 origin, float3 dir, float jitter, out float2 hit_uv, out float hit_t, out float weight) {
				float previous = 0.0;
				hit_uv = float2(0.0);
				hit_t = 0.0;
				weight = 0.0;

				for (int i = 1; i <= 24; i++) {
					float f = (float(i) - jitter) / 24.0;
					float t = WATER_SCREENSPACE_DISTANCE * f * f;
					float3 p = screen_refraction_project(origin + dir * t);

					if (!screen_refraction_on_screen(p.xy)) return false;

					float depth = scene_depth_at(p.xy);

					if (depth > 0.0 && p.z <= depth) {
						float near = previous;
						float far = t;

						for (int j = 0; j < 6; j++) {
							float middle = (near + far) * 0.5;
							float3 pm = screen_refraction_project(origin + dir * middle);

							if (pm.z <= scene_depth_at(pm.xy)) {
								far = middle;
							} else {
								near = middle;
							}
						}

						float3 hit = screen_refraction_project(origin + dir * far);
						float3 ray_pos = origin + dir * far;
						float3 scene_pos = get_world_pos(hit.xy, scene_depth_at(hit.xy));

						if (length(scene_pos - ray_pos) > max(0.4, far * 0.04)) return false;

						// the steps are far apart: whatever stands between them and hides the way there, an overhang seen
						// from its front, is looked for along the line on the screen, where depth runs evenly. What is
						// behind it the screen does not hold
						float3 start = screen_refraction_project(origin);

						for (int k = 1; k < WATER_SCREEN_WAY_TAPS; k++) {
							float3 way = lerp(start, hit, (float(k) - jitter * 0.5) / float(WATER_SCREEN_WAY_TAPS));
							float way_depth = scene_depth_at(way.xy);

							if (way_depth > 0.0 && way.z < way_depth) {
								float3 front = get_world_pos(way.xy, way_depth);
								float3 behind = get_world_pos(way.xy, way.z);

								if (length(behind - front) > max(0.4, far * 0.04)) return false;
							}
						}

						float2 edge = min(hit.xy, 1.0 - hit.xy);
						hit_uv = hit.xy;
						hit_t = far;
						weight = smoothstep(0.0, 0.06, min(edge.x, edge.y));
						return true;
					}

					previous = t;
				}

				return false;
			}


			static float3 refl_env;
			static float3 refl_origin;
			static float3 refl_dir;
			static float3 refl_normal;
			static float3 refl_view;
			static float refl_perceptual;
			static float3 refl_screen_color;
			static float refl_screen_weight;
			static bool refl_rough;
			static int refl_rays;
			static float3 refl_sum;
			static float refl_hit_t;

			int prepare_reflection(float3 surface_pos, float3 view_dir, float3 reflection_dir, float3 normal, float alpha, float jitter) {
				refl_perceptual = sqrt(alpha);
				refl_env = sample_environment_specular(water_data.env_tex, reflection_dir, normal, refl_perceptual);
				refl_origin = surface_pos + normal * 0.02;
				refl_dir = reflection_dir;
				refl_normal = normal;
				refl_view = view_dir;
				refl_screen_color = float3(0.0);
				refl_screen_weight = 0.0;
				refl_rough = false;
				refl_rays = 0;
				refl_sum = float3(0.0);
				refl_hit_t = 1e4;

				if (!water_feature(WATER_REFLECTION_TRACE) || refl_perceptual > water_data.reflection_roughness_cutoff) return 0;

				bool rays_ready = false;
				bool screen_first = true;

				#ifdef SCENE_HITS
				rays_ready = scene_hits_ready();
				// the reference is rays alone
				screen_first = !rays_ready || (water_data.reflection_planar != 0 && reflection_screen_first(refl_perceptual));
				#endif

				float2 screen_uv;
				float screen_t;

				if (screen_first && refl_dir.y > -0.2 && trace_water_reflection(refl_origin, refl_dir, jitter, screen_uv, screen_t, refl_screen_weight)) {
					float3 hit_pos = get_world_pos(screen_uv, scene_depth_at(screen_uv));
					refl_screen_color = get_last_frame_color(hit_pos, screen_uv);
					refl_hit_t = screen_t;

				}

				#ifdef SCENE_HITS
				if (rays_ready && refl_screen_weight < 0.999) {
					// a flat surface's rays all go one way
					refl_rough = water_data.reflection_planar == 0 && refl_perceptual > REFLECTION_MIRROR_THRESHOLD;
					refl_rays = refl_rough ? reflection_ray_count(refl_perceptual, water_data.rough_rays) : 1;
				}
				#endif

				return refl_rays;
			}

			float3 resolve_reflection() {
				if (refl_rays > 0) {
					return lerp(refl_sum / float(refl_rays), refl_screen_color, refl_screen_weight);
				}

				return lerp(refl_env, refl_screen_color, refl_screen_weight);
			}

			float3 get_refracted_scene(Water w, float3 surface_pos, float3 ray_dir, float3 normal, float scene_distance, out float path_len, out float3 floor_pos, out float2 floor_uv, out bool has_floor) {
				path_len = WATER_OPEN_DEPTH;
				has_floor = false;
				floor_uv = in_uv;
				floor_pos = surface_pos;
				float3 channel_ior = screen_refraction_dispersed_ior(w.ior, w.abbe);
				float3 flat_dir = normalize(refract(ray_dir, float3(0.0, 1.0, 0.0), 1.0 / channel_ior.g));
				float3 bent_dir = refract(ray_dir, normal, 1.0 / channel_ior.g);
				if (dot(bent_dir, bent_dir) <= 0.0) bent_dir = flat_dir;
				float volume_exit = w.volume >= 0 ? lerp(WATER_OPEN_DEPTH, get_volume_exit(w.volume, surface_pos + flat_dir * 0.001, flat_dir), w.closed) : WATER_OPEN_DEPTH;

				if (scene_distance >= 1e29) {
					path_len = volume_exit;
					return w.volume >= 0 ? get_scene_color(in_uv) * w.closed : float3(0.0);
				}

				float3 straight = surface_pos + ray_dir * scene_distance;
				float3 bent = screen_refraction_project(straight + (normalize(bent_dir) - flat_dir) * scene_distance);

				if (bent.z > -1.0) {
					float2 uv = clamp(bent.xy, float2(0.001), float2(0.999));

					if (scene_depth_at(uv) <= screen_refraction_project(surface_pos).z) floor_uv = uv;
				}

				float depth = scene_depth_at(floor_uv);

				if (depth <= 0.0) {
					path_len = volume_exit;
					return w.volume >= 0 ? get_scene_color(floor_uv) * w.closed : float3(0.0);
				}

				float3 behind = get_scene_color(floor_uv);

				if (w.abbe > 0.0) {
					float surface_depth = screen_refraction_project(surface_pos).z;

					for (int channel = 0; channel < 3; channel += 2) {
						float3 channel_flat = normalize(refract(ray_dir, float3(0.0, 1.0, 0.0), 1.0 / channel_ior[channel]));
						float3 channel_bent = refract(ray_dir, normal, 1.0 / channel_ior[channel]);
						if (dot(channel_bent, channel_bent) <= 0.0) channel_bent = channel_flat;
						float3 projected = screen_refraction_project(straight + (normalize(channel_bent) - channel_flat) * scene_distance);
						float2 channel_uv = floor_uv;

						if (projected.z > -1.0) {
							float2 uv = clamp(projected.xy, float2(0.001), float2(0.999));
							if (scene_depth_at(uv) <= surface_depth) channel_uv = uv;
						}

						behind[channel] = get_scene_color(channel_uv)[channel];
					}
				}

				floor_pos = get_world_pos(floor_uv, depth);
				has_floor = w.volume < 0 || w.closed < 0.5 || is_inside_volume(w.volume, floor_pos);
				path_len = has_floor ? length(floor_pos - surface_pos) : volume_exit;
				return behind;
			}

			static float3 above_view_dir;
			static float above_scene_distance;
			static float above_no_v;
			static float above_fresnel;
			static float above_sky_visibility;
			static float3 above_behind;

			// the floor a pixel sees, lit by the sun through the waves (caustics, the sun's way down), is asked for in one of
			// three places a pixel goes through only one of (from above, from below up at the surface, from below at the floor),
			// and done once after them in shade_water_pixel: everything is inlined, and the caustic and the sun's way down are
			// large. relight_target says which result it is: 1 above_behind, 2 below_behind, 3 under_behind
			static int relight_target = 0;
			static float2 relight_uv;
			static float3 relight_color;
			static float3 relight_pos;
			static float relight_footprint;

			void request_relight(int target, float2 uv, float3 color, float3 pos, float footprint) {
				relight_target = target;
				relight_uv = uv;
				relight_color = color;
				relight_pos = pos;
				relight_footprint = footprint;
			}
			static float above_path_len;
			static float3 above_floor_pos;
			static bool above_has_floor;
			static float3 above_refracted_dir;
			static float above_footprint;

			int prepare_above(Water w, float3 surface_pos, float3 normal, float alpha, float3 ray_dir, float t, float scene_distance, float jitter) {
				above_view_dir = -ray_dir;
				above_scene_distance = scene_distance;
				above_no_v = max(dot(normal, above_view_dir), 1e-4);
				above_fresnel = fresnel_dielectric(above_no_v, 1.0 / w.ior);
				float3 reflection_dir = reflect(ray_dir, normal);
				above_sky_visibility = smoothstep(-0.15, 0.08, reflection_dir.y);
				if (reflection_dir.y < 0.0) reflection_dir = normalize(float3(reflection_dir.x, -reflection_dir.y * 0.3, reflection_dir.z));
				if (w.volume < 0) {
					float up = max(reflection_dir.y, 0.004) + alpha * (1.0 - max(reflection_dir.y, 0.0));
					reflection_dir = normalize(float3(reflection_dir.x, up, reflection_dir.z));
				}
				// as from a flat surface: water_resolve bends what that finds by the surface's tilt
				if (water_data.reflection_planar != 0) reflection_dir = reflect(ray_dir, float3(0.0, 1.0, 0.0));

				int rays = prepare_reflection(surface_pos, above_view_dir, reflection_dir, water_data.reflection_planar != 0 ? float3(0.0, 1.0, 0.0) : normal, alpha, jitter);
				float2 floor_uv = in_uv;
				above_behind = float3(0.0);
				above_path_len = WATER_OPEN_DEPTH;
				above_floor_pos = surface_pos;
				above_has_floor = false;

				if (above_refraction_footprint <= 0.0) above_refraction_normal = normal;
				if (water_feature(WATER_REFRACTION)) above_behind = get_refracted_scene(w, surface_pos, ray_dir, above_refraction_normal, scene_distance, above_path_len, above_floor_pos, floor_uv, above_has_floor);
				above_refracted_dir = above_has_floor && above_path_len > 1e-3 ? normalize(above_floor_pos - surface_pos) : normalize(refract(ray_dir, float3(0.0, 1.0, 0.0), 1.0 / w.ior));
				above_refracted_dir.y = min(above_refracted_dir.y, -0.02);
				above_refracted_dir = normalize(above_refracted_dir);
				above_footprint = get_pixel_footprint(t, ray_dir.y);

				// water is only as deep as the way out of it: a ray into the tip of a wave comes out through the other side of it,
				// and what it has gone through is a thin sheet, which lets the sky through
				if (w.volume < 0 && water_data.mesh_instance >= 0 && above_path_len > 1.0) {
					float3 bent = refract(ray_dir, normal, 1.0 / w.ior);
					float exit_t = dot(bent, bent) > 0.0 ? trace_water_exit(normalize(bent), surface_pos, 60.0) : -1.0;

					if (exit_t > 0.0) {
						// out through the far side of the wave, bent by that side's slope. Past the critical angle (Snell's window) nothing
						// gets out and what the eye sees is the water's own colour, so the path is left as it was
						float3 exit_xz = surface_pos + normalize(bent) * exit_t;
						float variance;
						float2 exit_slope = get_wave_data(exit_xz.xz, 0.0, false, variance).gb;
						float3 exit_up = normalize(float3(-exit_slope.x, 1.0, -exit_slope.y));
						float3 out_dir = refract(normalize(bent), -exit_up, w.ior);

						if (dot(out_dir, out_dir) > 0.0 && out_dir.y > 0.0) {
							above_path_len = exit_t;
							above_refracted_dir = normalize(bent);
							above_has_floor = false;
							above_behind = sample_environment_specular(water_data.env_tex, normalize(out_dir), float3(0.0, 1.0, 0.0), 0.05);
						}
					}
				}

				if (above_has_floor) {
					// the caustics are seen on the floor, further away and more on edge than the surface: a pixel there is wider
					float floor_footprint = max(above_footprint, get_pixel_footprint(t + above_path_len, above_refracted_dir.y));
					if (above_refraction_footprint > 0.0) floor_footprint *= 2.0;
					request_relight(1, floor_uv, above_behind, above_floor_pos, floor_footprint);
				}

				return rays;
			}


			static float above_unfiltered = 0.0;

			// the surface the floor is seen through. A ripple bends the way down by its slope and moves the point of the floor
			// seen by its slope times the way through the water, so short ripples over a long way move it from one pixel to the
			// next by more than they are long: the floor and its caustics come out as grain, where what the eye sees is them
			// blurred. Those ripples are left out of the refraction, like ripples shorter than a pixel are left out of the
			// surface. What is left moves the floor seen by up to about a pixel a pixel, so the caustics are filtered over two
			static float3 above_refraction_normal = float3(0.0, 1.0, 0.0);
			static float above_refraction_footprint = 0.0;

			]] .. surf_foam.GetShadeGLSL("water_data") .. [[

			float3 finish_above(Water w, float3 surface_pos, float3 normal, float alpha, float fold, float3 transmittance, float3 inscatter) {
				if (water_data.field_debug != 0 && w.volume < 0) {
					float2 field = water_field_waves(surface_pos.xz);
					float hue = field.x / 6.28318530718 + 0.5;
					float3 tint = clamp(abs(frac(hue + float3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
					tint = lerp(float3(1.0), tint, clamp(abs(field.x) * 2.0, 0.0, 1.0)) * (1.0 - 0.8 * field.y);
					float cell = max(4.0, above_footprint * 40.0);
					float2 center = (floor(surface_pos.xz / cell) + 0.5) * cell;
					float2 center_field = water_field_waves(center);
					float c = cos(center_field.x);
					float sn = sin(center_field.x);
					float2 dir = float2(c * water_data.field_wave_dir.x - sn * water_data.field_wave_dir.y, sn * water_data.field_wave_dir.x + c * water_data.field_wave_dir.y);
					float2 local_p = (surface_pos.xz - center) / cell;
					float2 along = float2(dot(local_p, dir), dot(local_p, float2(-dir.y, dir.x)));
					float shaft = step(abs(along.y), 0.04) * step(abs(along.x), 0.35);
					float head = step(0.15, along.x) * step(along.x, 0.4) * step(abs(along.y), (0.4 - along.x) * 0.8);
					tint = lerp(tint, float3(0.0), max(shaft, head));
					float surf_height;
					float2 surf_slope;
					float whitewater;
					float surf_presence;
					float swash_level;
					surf_wave(surface_pos.xz, water_field_depth(surface_pos.xz), water_data.time, field.y, surf_height, surf_slope, whitewater, surf_presence, swash_level);
					tint = lerp(tint, float3(0.1, 0.4, 1.0), surf_presence * 0.5);
					tint = lerp(tint, float3(1.0, 0.1, 0.0), clamp(whitewater, 0.0, 1.0));
					if (water_field_depth(surface_pos.xz) < 0.0) tint = float3(0.0, 1.0, 1.0);
					return tint * get_sun_illuminance() * 0.08;
				}

				float3 reflection = resolve_reflection() * lerp(0.3, 1.0, above_sky_visibility);
				float3 transmitted = above_behind * transmittance + inscatter;

				float3 sun = normalize(water_data.sun_direction);
				float shadow = get_water_sun_visibility(surface_pos, sun);
				float3 sun_light = get_sun_illuminance() * shadow;
				float no_l = max(dot(normal, sun), 0.0);
				float3 half_dir = normalize(above_view_dir + sun);
				float no_h = max(dot(normal, half_dir), 0.0);
				float glint_alpha = sqrt(alpha * alpha + SUN_ANGULAR_RADIUS * SUN_ANGULAR_RADIUS);
				float specular = D_GGXAlpha(glint_alpha, no_h) * V_SmithGGXCorrelated(glint_alpha, above_no_v, no_l) * fresnel_dielectric(max(dot(above_view_dir, half_dir), 0.0), 1.0 / w.ior);
				float3 color = lerp(transmitted, reflection, above_fresnel) + sun_light * (specular * no_l);
				view_reflection_part = reflection;
				view_reflection_share = above_fresnel;
				view_reflection_known = true;
				float2 toward = normalize(above_view_dir.xz + 1e-5);
				float2 tilt = -normal.xz / max(normal.y, 0.05);
				view_reflection_tilt = float2(dot(tilt, toward), dot(tilt, float2(-toward.y, toward.x)));
				float eye_distance = distance(surface_pos, water_data.camera_position.xyz);
				float pixel_angle = 2.0 / (abs(water_data.projection[1][1]) * water_data.render_size.y);
				view_reflection_reach = min(refl_hit_t / (eye_distance + refl_hit_t) / pixel_angle, 30000.0);
				view_reflection_alpha = alpha;

				#ifdef SCENE_HITS
				if (scene_hits_ready() && water_feature(WATER_LIGHTS)) {
					int light_cell = light_grid_cell(surface_pos);
					int light_count = water_data.light_count;
					int shaded = 0;
					float lamp_alpha = max(alpha, 0.02);

					for (int word = 0; word < light_grid_words(light_count) && shaded < WATER_LIGHT_MAX_PER_SAMPLE; word++) {
						uint light_bits = light_grid_word(light_cell, word, light_count);

						while (light_bits != 0u && shaded < WATER_LIGHT_MAX_PER_SAMPLE) {
							int li = word * 32 + firstbitlow(light_bits);
							light_bits &= light_bits - 1u;
							lights_t light = scene_light(water_data.lights, li);

							if (get_light_type(light) == 0) continue;

							float3 lamp_dir;
							float attenuation;

							if (!get_light_vector_and_attenuation(light, surface_pos, lamp_dir, attenuation)) continue;

							float lamp_no_l = dot(normal, lamp_dir);

							if (lamp_no_l <= 0.0) continue;

							float3 lamp_half = normalize(above_view_dir + lamp_dir);
							float lamp_specular = D_GGXAlpha(lamp_alpha, max(dot(normal, lamp_half), 0.0)) * V_SmithGGXCorrelated(lamp_alpha, above_no_v, lamp_no_l) * fresnel_dielectric(max(dot(above_view_dir, lamp_half), 0.0), 1.0 / w.ior);
							float3 lamp_light = light.color.rgb * light.color.a * attenuation * (lamp_specular * lamp_no_l);
							float lamp_visibility = get_medium_light_visibility(li, light, surface_pos, lamp_dir);

							if (lamp_visibility <= 0.0) continue;

							shaded++;
							color += lamp_light * lamp_visibility;
						}
					}
				}
				#endif

				if (w.volume < 0) {
					float sun_transmission;
					float3 sun_dir = get_underwater_sun_dir(w, sun_transmission);
					float crest = clamp((surface_pos.y - w.surface_y) / max(water_data.ocean_wave_info.x, 0.05), 0.0, 1.0);
					float3 sigma = get_extinction(w);
					float thickness = 1.5;
					color += (1.0 - above_fresnel) * sun_light * sun_transmission * water_scatter(w, dot(-above_refracted_dir, sun_dir)) * thickness * exp(-sigma * thickness) * crest * crest * 4.0;
					float2 view_side = normalize(above_view_dir.xz + 1e-5);
					float2 sun_side = normalize(sun.xz + 1e-5);
					float back = pow(clamp(dot(view_side, -sun_side) * 0.6 + 0.4, 0.0, 1.0), 2.5);
					float lit_crest = clamp(crest * 0.9 + 0.1, 0.0, 1.0) * (clamp((1.0 - normal.y) * 4.0, 0.0, 1.0) + 0.25);
					float3 isotropic = (w.molecular + w.particles) / (4.0 * PI);
					color += (1.0 - above_fresnel) * sun_light * sun_transmission * isotropic * thickness * exp(-sigma * thickness) * WATER_CREST_GLOW * back * lit_crest * smoothstep(0.0, 0.25, sun.y);
				}

				const float SHORE_CAST = 2.5;
				const float MAX_SHORE_SLOPE = 4.0;
				const float SHORE_FOAM_WIDTH = 6.0;
				float shore_distance = 1e3;
				float shore_depth = 1e3;
				float shore_fade = 1.0;
				float shore_blend = 1.0;
				float3 shore_floor = surface_pos;

				float water_top = w.volume < 0 ? max(surface_pos.y, w.surface_y) : w.surface_y;

				if (above_scene_distance < 1e29 && w.foam > 0.0 && water_feature(WATER_SHORE_FOAM)) {
					shore_floor = surface_pos - above_view_dir * above_scene_distance;
					float vertical = water_top - shore_floor.y;

					if (vertical < SHORE_CAST) {
						float2 texel = 14.0 / water_data.render_size;
						float2 inside = 0.5 / water_data.render_size;
						float slope = 0.0;
						float height_sum = vertical;

						for (int i = 0; i < 8; i++) {
							float angle = float(i) * 0.7853982;
							float2 uv = clamp(in_uv + float2(cos(angle), sin(angle)) * texel, inside, 1.0 - inside);
							float depth = scene_depth_at(uv);
							float3 neighbor = depth > 0.0 ? get_world_pos(uv, depth) : shore_floor;
							slope += min(abs(neighbor.y - shore_floor.y) / max(length(neighbor.xz - shore_floor.xz), 1e-3), MAX_SHORE_SLOPE) * 0.125;
							height_sum += max(water_top - neighbor.y, -0.05);
						}

						shore_depth = height_sum / 9.0;
						shore_distance = max(shore_depth, 0.0) / max(slope, 0.05);
						shore_blend = max(pow(smoothstep(0.0, 2.0, shore_distance), 1.5), smoothstep(0.05, 0.2, shore_depth));
					}

					shore_fade = 1.0 - smoothstep(SHORE_CAST * 0.5, SHORE_CAST, max(vertical, 0.0));
				}

				const float FOAM_SCALE = 3.0;
				float foam_footprint = above_footprint * FOAM_SCALE;
				float2 foam_xz = surface_pos.xz - w.flow * water_data.time;
				float2 foam_p = foam_xz * FOAM_SCALE;
				float3 pattern = foam_pattern(foam_p, water_data.time, foam_footprint);
				float coverage = clamp(fold * lerp(0.5, 1.5, sea_state.y) * w.foam, 0.0, 1.0);
				float threshold = 1.05 - coverage * 1.1;
				float cap_density = smoothstep(threshold - 0.25, threshold + 0.35, pattern.x) * smoothstep(0.0, 0.08, coverage);
				float shore_amount = clamp(w.foam * 3.5, 0.0, 1.0);
				float2 drift = float2(water_data.time * 0.05, -water_data.time * 0.03);
				float swash = sin(water_data.time * 0.6 + value_noise2(surface_pos.xz * 0.04) * 12.0);
				float wash_width = SHORE_FOAM_WIDTH * lerp(0.5, 1.5, value_noise2(surface_pos.xz * 0.09 + 3.1)) * (1.0 + 0.2 * swash);
				float reach = shore_distance / wash_width;
				float patches = value_noise2(foam_xz * 0.55 + drift) * 0.6 + value_noise2(foam_xz * 1.6 - drift) * 0.4;
				float shore_density = smoothstep(reach + 0.05, reach + 0.45, patches * 1.3 - 0.15) * (1.0 - smoothstep(0.9, 1.4, reach)) * (1.0 - 0.7 * clamp(reach, 0.0, 1.0)) * lerp(0.5, 0.9, value_noise2(foam_xz * 3.1 + drift * 2.0)) * shore_fade * shore_amount * smoothstep(0.0, 0.3, reach);
				float flow_density = 0.0;
				float speed = length(w.flow);

				if (speed > 0.05) {
					float2 along = w.flow / speed;
					float2 q = float2(dot(foam_xz, along), dot(foam_xz, float2(-along.y, along.x)));
					float streak = value_noise2(float2(q.x * 0.15, q.y * 0.9)) * 0.6 + value_noise2(float2(q.x * 0.4, q.y * 2.5) + 4.7) * 0.4;
					flow_density = smoothstep(0.5, 0.85, streak) * 0.45 * clamp(speed * 0.5, 0.0, 1.0) * shore_amount;
				}

				float density = max(max(cap_density, shore_density), flow_density) * max(smoothstep(0.0, 0.6, shore_distance), smoothstep(0.03, 0.12, shore_depth));
				float near = w.volume < 0 ? nearshore_weight(surface_pos.xz) : 0.0;
				density *= 1.0 - near;

				// where the simulation stands for the sea it has no foam history for what bodies broke up: it is drawn as it settles
				if (near > 0.0 && water_data.impacts != 0) {
					float churn = clamp(water_impact_foam(surface_pos.xz, 2.0, 8.0) * 0.4, 0.0, 1.0) * near;
					float churn_threshold = 1.05 - churn * 1.1;
					cap_density = max(cap_density, smoothstep(churn_threshold - 0.25, churn_threshold + 0.35, pattern.x) * smoothstep(0.0, 0.08, churn));
					density = max(density, cap_density);
				}

				if (shore_blend < 1.0) color = lerp(apply_wetness(in_uv, get_scene_color(in_uv), shore_floor, above_view_dir, 1.0 - near, smoothstep(0.05, 0.4, shore_depth) * 0.6), color, shore_blend);

				above_unfiltered = 1.0 - shore_blend;

				if (density > 0.0) {
					// the same foam as the surf's, wherever there is any: its density is what the sea state, the shore and the flow say
					float4 loose = surf_foam(foam_xz * 1.1, density, above_footprint * 1.1, water_data.time, above_footprint < 0.25, length(w.flow) > 0.05 ? normalize(w.flow) : water_data.near_axis.xy);
					// too far to be made out, it is only as much of the sea as the density says
					loose.x = lerp(loose.x, density * 0.7, smoothstep(0.15, 1.2, above_footprint));
					float3 foam_light = sun_light * (clamp((sun.y + 0.4) / 1.4, 0.0, 1.0) / PI) + get_ambient_irradiance(surface_pos + float3(0.0, 0.1, 0.0));
					color = lerp(color, foam_light * 0.8 * exp(-get_extinction(w) * 0.4), smoothstep(0.0, 1.0, max(cap_density, shore_density)) * 0.25 * shore_blend);
					float3 loose_white = foam_white(float3(0.0, 1.0, 0.0), loose.zw * 1.1, surface_pos, sun, sun_light, 1.0, 0.0, loose.y, color);
					color = lerp(color, loose_white * (0.92 + 0.15 * loose.x) * loose.y, foam_opacity(loose.x, loose.y));
					above_unfiltered = max(above_unfiltered, smoothstep(0.0, 0.1, density));
				}

				if (near > 0.0 || FOAM_STILL > 0.0) color = surf_foam_shade(color, surface_pos, near, sun, sun_light);

				// the shore and foam cover it
				view_reflection_share *= 1.0 - above_unfiltered;

				return color;
			}

			float3 get_submerged_light(Water w, float3 world_pos) {
				float sun_transmission;
				float3 sun_dir = get_underwater_sun_dir(w, sun_transmission);
				return sun_transmission * exp(-get_extinction(w) * (max(w.surface_y - world_pos.y, 0.0) / max(-sun_dir.y, 0.05)));
			}

			static bool below_surface;
			static float3 below_surface_pos;
			static float3 below_normal_up;
			static float3 below_ray_dir;
			static float3 below_fresnel;
			static float3 below_channel_ior;
			static bool below_refracts;
			static int below_primary;
			static float3 below_primary_dir;
			static float3 below_primary_above;
			static bool below_hit_scene;
			static bool below_scene_traced;
			static float3 below_reflect_dir;
			static float3 below_origin;
			static float below_len;
			static float3 below_behind;
			static float below_weight;
			static float3 under_behind;
			static float under_len;

			// refract() gives nothing at all past the critical angle, which the fresnel term can still count as light getting
			// through by a hair; normalizing that is NaN, which bloom spreads over the screen. Such light stays under the surface
			float3 refract_from_below(float3 ray_dir, float3 normal_up, float eta) {
				float3 bent = refract(ray_dir, -normal_up, eta);
				return dot(bent, bent) > 1e-6 ? normalize(bent) : reflect(ray_dir, -normal_up);
			}

			int prepare_below(Water w, float3 surface_pos, float3 normal_up, float3 ray_dir, float jitter) {
				below_surface_pos = surface_pos;
				below_normal_up = normal_up;
				below_ray_dir = ray_dir;
				float cos_i = dot(-normal_up, -ray_dir);
				below_channel_ior = screen_refraction_dispersed_ior(w.ior, w.abbe);
				below_fresnel = screen_refraction_fresnel(cos_i, below_channel_ior);
				below_refracts = below_fresnel.r < 1.0;
				below_primary = below_fresnel.g < 1.0 ? 1 : 0;
				below_primary_dir = below_refracts ? refract_from_below(ray_dir, normal_up, below_channel_ior[below_primary]) : normal_up;
				below_primary_above = sample_environment_specular(water_data.env_tex, below_primary_dir, normal_up, 0.05);
				below_hit_scene = false;
				below_reflect_dir = reflect(ray_dir, -normal_up);
				below_origin = surface_pos + below_reflect_dir * 0.02;
				below_len = w.volume >= 0 ? lerp(WATER_OPEN_DEPTH, get_volume_exit(w.volume, below_origin, below_reflect_dir) + 0.25, w.closed) : WATER_OPEN_DEPTH;
				below_behind = float3(0.0);
				float2 hit_uv;
				float hit_t;

				if (trace_water_reflection(below_origin, below_reflect_dir, jitter, hit_uv, hit_t, below_weight) && hit_t < below_len) {
					float3 scene_pos = get_world_pos(hit_uv, scene_depth_at(hit_uv));
					float footprint = get_pixel_footprint(length(scene_pos - water_data.camera_position.xyz), 1.0);
					request_relight(2, hit_uv, get_scene_color(hit_uv), scene_pos, footprint);
					below_len = hit_t;
				} else {
					below_weight = 0.0;
				}

				below_scene_traced = false;

				#ifdef SCENE_HITS
				below_scene_traced = scene_hits_ready();
				#endif

				return below_scene_traced ? 2 : 0;
			}

			float3 finish_below(Water w, float jitter, float3 transmittance, float3 inscatter) {
				if (!below_scene_traced && below_refracts) {
					float2 uv;
					float hit;

					if (screen_refraction_trace(below_surface_pos, below_surface_pos, below_primary_dir, 200.0, jitter, uv, hit) && hit < 200.0 && scene_depth_at(uv) > 0.0) {
						below_primary_above = get_scene_color(uv);
						below_hit_scene = true;
					}
				}

				float3 above = float3(0.0);

				if (below_refracts) {
					float3 sun = normalize(water_data.sun_direction);
					float3 sun_light = get_sun_illuminance() * get_water_sun_visibility(below_surface_pos, sun);

					if (w.abbe <= 0.0) {
						above = below_primary_above + sun_light * smoothstep(0.9995, 0.99995, dot(below_primary_dir, sun)) * 2000.0;
					} else {
						for (int c = 0; c < 3; c++) {
							if (below_fresnel[c] >= 1.0) continue;

							float3 refracted_dir = c == below_primary ? below_primary_dir : refract_from_below(below_ray_dir, below_normal_up, below_channel_ior[c]);
							float sky = below_hit_scene || c == below_primary ? below_primary_above[c] : sample_environment_specular(water_data.env_tex, refracted_dir, below_normal_up, 0.05)[c];
							above[c] = sky + sun_light[c] * smoothstep(0.9995, 0.99995, dot(refracted_dir, sun)) * 2000.0;
						}
					}
				}

				if (below_refracts) {
					float cos_crit = sqrt(max(1.0 - 1.0 / (w.ior * w.ior), 0.0));
					float cos_i = abs(dot(below_normal_up, below_ray_dir));
					float d = cos_i - cos_crit;
					float snell_rim = smoothstep(0.07, 0.0, d) * smoothstep(-0.015, 0.0, d);
					if (snell_rim > 0.0) {
						float2 horiz = normalize(float2(below_ray_dir.x, below_ray_dir.z) + 1e-5);
						float3 horizon_dir = normalize(float3(horiz.x, 0.025, horiz.y));
						float3 rim_color = sample_environment_specular(water_data.env_tex, horizon_dir, below_normal_up, 0.4);
						above += rim_color * snell_rim * 2.5;
					}
				}

				return lerp(above, below_behind * transmittance + inscatter, below_fresnel);
			}

			int prepare_underwater(Water w, float3 camera, float3 ray_dir, float surface_t, float3 surface_normal, float exit_t, float scene_t, float footprint_t, float3 scene_color, float3 scene_pos, float jitter, out float distance) {
				below_surface = surface_t > 0.0 && surface_t < scene_t;

				if (below_surface) {
					under_len = surface_t;
					distance = surface_t;
					return prepare_below(w, camera + ray_dir * surface_t, surface_normal, ray_dir, jitter);
				}

				// a floor or wall built flush with the volume's bottom or sides is as far as the way out of it, and which of the
				// two is nearer flips with depth precision and jitter: what is within the volume's slack is under the water
				if (scene_t < exit_t || (w.volume >= 0 && is_inside_volume(w.volume, scene_pos))) {
					under_len = scene_t;
					float footprint = get_pixel_footprint(footprint_t, 1.0);
					request_relight(3, in_uv, scene_color, scene_pos, footprint);
					distance = scene_t;
					return 0;
				}

				under_len = exit_t;
				under_behind = w.volume >= 0 ? scene_color : float3(0.0);
				distance = -1.0;
				return 0;
			}

			void get_ocean_surface(float2 xz, float footprint, out float3 normal, out float alpha, out float fold) {
				float3 unused_hess = float3(0.0);
				float resolved_variance;
				float4 wd = get_wave_data(xz, footprint, true, resolved_variance);
				float2 grad = wd.gb;
				float local_speed;
				sea_state = get_sea_detail(xz, local_speed);
				float near = water_data.ocean_enabled != 0 ? nearshore_weight(xz) : 0.0;
				float detail_lost = add_detail_ripples(xz, footprint, local_speed, sea_state.z, near, false, grad, unused_hess);
				{
					// the rings of bodies in the water finer than the near wave texture holds
					float2 ring_slope;
					float crest;
					water_impacts(xz, true, 0.0, float2(footprint, ]] .. NEAR_TEXEL_SIZE .. [[), ring_slope, crest);
					grad += ring_slope;
				}

				// what neither the textures nor the ripple octaves draw goes as roughly as the finest ripples, and what of
				// the octaves the footprint does not resolve as it is
				float unresolved = max(water_data.ocean_wave_info.z - (water_feature(WATER_UNIFORM_ROUGHNESS) ? water_data.wave_origin[0].w : resolved_variance) - water_data.detail_info.z - water_data.detail_info.w * near, 0.0) * sea_state.x * sea_state.x + detail_lost;
				if (!water_feature(WATER_WAVES)) unresolved = 0.0;
				alpha = water_feature(WATER_WAVES) && water_feature(WATER_ROUGHNESS) ? sqrt(max(unresolved, 4e-4)) : 0.001;
				normal = normalize(float3(-grad.x, 1.0, -grad.y));
				fold = wd.a;
			}

			// a thin sheet of water: it mirrors the sky, is lit through from behind and froths towards its tip
			void shade_breaker_lip(LipHit hit, float3 position, float3 ray_dir) {
				float footprint = get_pixel_footprint(hit.t, 1.0);
				// across the sheet and down it, the water running on towards the tip
				float2 flow = float2(hit.local.x, hit.local.y - water_data.time * 1.6);
				// ridges and ripples running with it
				float fine = 1.0 - smoothstep(0.03, 0.12, footprint);
				float3 bump = float3(
					value_noise2(flow * float2(7.0, 2.2)) - 0.5 + (value_noise2(flow * float2(19.0, 7.0) + 9.0) - 0.5) * 0.5 * fine,
					value_noise2(flow * float2(6.0, 2.6) + 17.0) - 0.5,
					value_noise2(flow * float2(8.0, 2.0) + 33.0) - 0.5 + (value_noise2(flow * float2(21.0, 6.0) + 41.0) - 0.5) * 0.5 * fine
				);
				float3 normal = normalize(hit.normal + bump * 0.55);

				if (dot(normal, ray_dir) > 0.0) normal = reflect(normal, ray_dir);

				float3 sun = normalize(water_data.sun_direction);
				float3 sun_light = get_sun_illuminance() * get_water_sun_visibility(position, sun);
				float3 ambient = get_ambient_irradiance(position);
				float fresnel = fresnel_dielectric(max(dot(normal, -ray_dir), 0.0), 1.0 / 1.333);
				float3 mirrored = reflect(ray_dir, normal);
				mirrored.y = abs(mirrored.y);
				float3 reflection = sample_environment_specular(water_data.env_tex, mirrored, normal, 0.08);
				float3 half_dir = normalize(sun - ray_dir);
				reflection += sun_light * pow(saturate(dot(normal, half_dir)), 400.0) * 8.0;
				float3 foam_light = sun_light * (clamp((sun.y + 0.4) / 1.4, 0.0, 1.0) / PI) + ambient;
				float through = pow(saturate(dot(ray_dir, sun) * 0.5 + 0.5), 4.0);
				// thick at the root and dark, thin and bright towards the tip
				float thin = smoothstep(0.1, 0.8, hit.along);
				float3 body = foam_light * lerp(float3(0.02, 0.11, 0.13), float3(0.08, 0.3, 0.27), thin) + sun_light * float3(0.008, 0.06, 0.05) * through;
				float cover = lerp(0.85, 0.5, thin);
				float total = max(fresnel + (1.0 - fresnel) * cover, 1e-3);
				float3 color = lerp(body, reflection, fresnel / total);
				float alpha = total;

				float2 lump = flow * float2(3.5, 1.3);
				float noise = value_noise2(lump) * 0.5 + value_noise2(lump * 2.9 + 5.0) * 0.3 + value_noise2(lump * 7.3 + 11.0) * 0.2;
				noise = lerp(noise, 0.5, smoothstep(0.05, 0.25, footprint));
				// streaks of foam drawn up the face, turning into a solid ragged band of white water at the thrown edge
				float froth = smoothstep(0.42, 0.62, noise + (hit.along - 0.56) * 1.3);
				// bubbles and drops within it: bright specks and darker gaps
				float grain = value_noise2(flow * float2(34.0, 15.0)) * 0.6 + value_noise2(flow * float2(71.0, 33.0) + 7.0) * 0.4;
				grain = lerp(grain, 0.5, smoothstep(0.015, 0.06, footprint));
				// lumps along the thrown edge catch the sun on one side
				float lump_lean = clamp((value_noise2(flow * float2(9.0, 5.0)) - value_noise2((flow + float2(0.0, 0.05)) * float2(9.0, 5.0))) * 4.0, -1.0, 1.0);
				// thrown water is thin enough to be lit through, so it is never far in its own shade
				float facing = saturate((dot(normal, sun) + 0.8) / 1.8 + lump_lean * 0.35);
				float3 white = (sun_light * (facing / PI) + ambient * 0.85) * lerp(0.45, 1.3, smoothstep(0.3, 0.72, grain)) + sun_light * 0.18 * through;
				white += sun_light * smoothstep(0.72, 0.9, grain) * 0.5;
				color = lerp(color, white, froth);
				alpha = lerp(alpha, lerp(0.6, 1.0, smoothstep(0.25, 0.65, grain)), froth);
				float3 veins = surf_foam(float2(flow.x * 1.5, flow.y * 0.7), 0.22, footprint * 1.5, water_data.time, false, float2(1.0, 0.0)).xyz;
				float vein = veins.x * (1.0 - froth) * smoothstep(0.1, 0.4, hit.along);
				color = lerp(color, foam_light * veins.y * 0.85, vein * 0.45);
				alpha = max(alpha, vein * 0.5);
				// the edge breaks into fingers and then into separate lumps
				float torn = value_noise2(float2(hit.local.x * 9.0, flow.y * 5.0)) * 0.45 + value_noise2(flow * float2(27.0, 19.0) + 3.0) * 0.55;
				torn = lerp(torn, 0.55, smoothstep(0.03, 0.12, footprint));
				float edge = smoothstep(0.78, 1.0, hit.along);
				alpha *= 1.0 - smoothstep(torn - 0.1, torn + 0.1, edge * 0.8);
				// the root runs into the crest without an edge
				alpha *= smoothstep(0.0, 0.28, hit.along);
				// the further it has curled the more of it has broken up into the air, which the mist takes over
				float above = position.y - get_water_surface_height(position.xz);
				float loose = max(
					smoothstep(0.0, 0.45, hit.along - lerp(0.95, 0.4, smoothstep(0.7, 2.6, hit.reach))),
					1.0 - smoothstep(0.1, 0.7, above)
				);
				float2 shred = flow * float2(5.0, 3.0);
				float shreds = value_noise2(shred) * 0.55 + value_noise2(shred * 2.7 + 13.0) * 0.3 + value_noise2(shred * 7.1 + 29.0) * 0.15;
				shreds = lerp(shreds, 0.5, smoothstep(0.08, 0.3, footprint));
				alpha *= 1.0 - smoothstep(shreds - 0.12, shreds + 0.12, loose * 1.15);

				lip_distance_t = hit.t;
				lip_alpha = alpha * smoothstep(0.02, 0.2, hit.amount) * (1.0 - smoothstep(75.0, 100.0, hit.t)) * nearshore_weight(position.xz);
				lip_radiance = color;
			}

			void write_passthrough(float3 scene_color) {
				set_scene_color(scene_color, -1.0);
				set_water_distance(float4(-1.0));
			}

			void shade_water_pixel() {
				float3 unused_hess = float3(0.0);
				float3 scene_color = get_scene_color(in_uv);

				if (water_data.scene_tex == -1 || (water_data.ocean_enabled == 0 && optical_ranges.y == 0)) {
					write_passthrough(scene_color);
					return;
				}

				float scene_depth = gbuffer_depth(in_uv);
				float3 ray_dir = get_view_ray(in_uv);
				float3 camera_origin = water_data.camera_position.xyz + ray_dir * WATER_NEAR_PLANE;

				float camera_datum_y = camera_origin.y + planet_drop(camera_origin.xz);
				bool near_surface = water_data.ocean_enabled != 0 && abs(camera_datum_y - water_data.ocean_level) < water_data.ocean_wave_info.x + 0.5;

				for (int i = 0; i < optical_ranges.y && !near_surface; i++) {
					float3 local = (mul(float4(camera_origin, 1.0), water_volume_to_local(i))).xyz;
					float4 shape = water_volume_shape(i);
					near_surface = abs(local.y) < 0.5 && abs(local.x) < shape.x + 0.5 && abs(local.z) < shape.z + 0.5;
				}

				float near_height = 1e3;

				if (near_surface) {
					if (water_data.ocean_enabled != 0) {
						near_height = camera_origin.y - get_water_surface_height(camera_origin.xz);
					}

					for (int i = 0; i < optical_ranges.y; i++) {
						float3 local = (mul(float4(camera_origin, 1.0), water_volume_to_local(i))).xyz;
						float4 shape = water_volume_shape(i);

						if (abs(local.x) < shape.x + 0.5 && abs(local.z) < shape.z + 0.5 && abs(local.y) < abs(near_height)) near_height = local.y;
					}
				}

				if (abs(near_height) < 0.1) {
					float wobble_time = water_data.time;
					float2 wobble_p = camera_origin.xz;
					float wobble = (value_noise2(wobble_p * 110.0 + float2(wobble_time * 0.7, -wobble_time * 0.4)) - 0.5) * 0.0035 + (value_noise2(wobble_p * 290.0 + float2(-wobble_time * 1.1, wobble_time * 0.6)) - 0.5) * 0.0012;
					float2 wobble_x = wobble_p + float2(0.002, 0.0);
					float2 wobble_z = wobble_p + float2(0.0, 0.002);
					float wobble_dx = (value_noise2(wobble_x * 110.0 + float2(wobble_time * 0.7, -wobble_time * 0.4)) - 0.5) * 0.0035 + (value_noise2(wobble_x * 290.0 + float2(-wobble_time * 1.1, wobble_time * 0.6)) - 0.5) * 0.0012;
					float wobble_dz = (value_noise2(wobble_z * 110.0 + float2(wobble_time * 0.7, -wobble_time * 0.4)) - 0.5) * 0.0035 + (value_noise2(wobble_z * 290.0 + float2(-wobble_time * 1.1, wobble_time * 0.6)) - 0.5) * 0.0012;
					float shift = wobble + (get_blue_noise() - 0.5) * 0.002;
					camera_origin.y += shift;
					near_height += shift;
					float film = exp(-near_height * near_height / (0.025 * 0.025));
					waterline = exp(-near_height * near_height / (0.012 * 0.012));
					ray_dir = normalize(ray_dir + float3(wobble_dx - wobble, 0.0, wobble_dz - wobble) / 0.002 * 0.20 * film);
				}
				float3 scene_pos = camera_origin + ray_dir * 1e30;
				float scene_t = 1e30;
				float jitter = get_blue_noise();

				if (scene_depth > 0.0) {
					scene_pos = get_world_pos(in_uv, scene_depth);
					scene_t = dot(scene_pos - camera_origin, ray_dir);
				}

				int volume = -1;
				float volume_entry = 1e30;
				float volume_exit = 0.0;
				bool volume_top = false;

				for (int i = 0; i < optical_ranges.y; i++) {
					float t_entry;
					float t_exit;
					bool top;

					if (intersect_volume(i, camera_origin, ray_dir, t_entry, t_exit, top)) {
						t_entry = max(t_entry, 0.0);

						if (t_entry < volume_entry && t_entry < scene_t) {
							volume = i;
							volume_entry = t_entry;
							volume_exit = t_exit;
							volume_top = top;
						}
					}
				}

				bool camera_under_ocean = false;
				float ocean_t = -1.0;
				float3 ocean_local_pos = float3(0.0);

				if (water_data.ocean_enabled != 0) {
					float wave_bound = water_data.ocean_wave_info.x;
					float camera_surface_delta = camera_origin.y - get_water_surface_height(camera_origin.xz);
					camera_under_ocean = camera_surface_delta < 0.0;
					float trace_plane_y = water_data.ocean_level + (camera_under_ocean ? -wave_bound : wave_bound);

					if (!camera_under_ocean && camera_datum_y < trace_plane_y) trace_plane_y = water_data.ocean_level;

					float plane_t = planet_surface_t(camera_origin, ray_dir, trace_plane_y);
					float trace_anchor_t = plane_t > 0.0 ? plane_t : -1.0;

					if (trace_anchor_t <= 0.0 && abs(camera_surface_delta) <= wave_bound * 1.7) {
						trace_anchor_t = 0.0;
					}

					if (camera_under_ocean && trace_anchor_t < 0.0) trace_anchor_t = ray_dir.y > 0.0 ? 0.0 : -1.0;

					if (!camera_under_ocean) trace_anchor_t = max(trace_anchor_t, 0.0);

					if (trace_anchor_t >= 0.0) {
						ocean_t = height_map_tracing(ray_dir, trace_anchor_t, camera_origin, camera_under_ocean ? 1e30 : scene_t, ocean_local_pos);
					}
				}

				if (water_data.ocean_enabled != 0 && !camera_under_ocean) {
					LipHit lip;

					if (trace_breaker_lip(camera_origin, ray_dir, min(scene_t, ocean_t > 0.0 ? ocean_t : 1e30), lip)) {
						shade_breaker_lip(lip, camera_origin + ray_dir * lip.t, ray_dir);
					}

					float mist_limit = min(scene_t, ocean_t > 0.0 ? ocean_t : 1e30);

					if (lip_distance_t > 0.0 && lip_alpha > 0.5) mist_limit = min(mist_limit, lip_distance_t);

					if (water_data.mist_box.z > 0.0) {
						float3 sun = normalize(water_data.sun_direction);
						float3 over = camera_origin + ray_dir * min(mist_limit, 30.0);
						float3 sun_light = get_sun_illuminance();
						float3 ambient = get_ambient_irradiance(over);
						mist_radiance = trace_surf_mist(camera_origin, ray_dir, mist_limit, jitter, sun_light, ambient, sun, mist_left, mist_distance);
					}
				}

				bool ocean_first = camera_under_ocean || (ocean_t > 0.0 && ocean_t < scene_t);
				float ocean_entry = camera_under_ocean ? 0.0 : ocean_t;

				bool volume_in_sea = false;

				if (volume >= 0 && water_data.ocean_enabled != 0) {
					volume_in_sea = abs(water_volume_shape(volume).w + planet_drop(camera_origin.xz) - water_data.ocean_level) < water_data.ocean_wave_info.x + 0.5;

					if (volume_in_sea && !volume_top && volume_entry > 0.0) volume = -1;
				}

				int shade_mode = 0;
				Water w;
				float3 under_camera = camera_origin;
				float under_scene_t = scene_t;
				bool side_entry = false;
				float surface_t = -1.0;
				float3 normal_up = float3(0.0, 1.0, 0.0);
				float exit_t = 0.0;
				float3 surface_pos = float3(0.0);
				float3 normal = float3(0.0, 1.0, 0.0);
				float alpha = 0.0;
				float fold = 0.0;
				float entry_t = 0.0;
				float wave_pixels = 1e30;

				if (volume >= 0 && (!ocean_first || volume_entry < ocean_entry || (volume_entry == 0.0 && !camera_under_ocean) || (volume_in_sea && volume_top && !camera_under_ocean))) {
					w = get_volume_water(volume);

					if (volume_entry <= 0.0) {
						surface_t = ray_dir.y > 1e-4 ? (w.surface_y - camera_origin.y) / ray_dir.y : -1.0;
						if (surface_t > volume_exit + 1e-3) surface_t = -1.0;

						if (surface_t > 0.0) {
							float3 p = camera_origin + ray_dir * surface_t;
							float2 grad;
							get_volume_ripples(volume, p.xz, get_pixel_footprint(surface_t, ray_dir.y), false, grad, unused_hess);
							normal_up = normalize(float3(-grad.x, 1.0, -grad.y));
						}

						exit_t = volume_exit;
						shade_mode = 1;
					} else if (!volume_top) {
						under_camera = camera_origin + ray_dir * volume_entry;
						under_scene_t = scene_t - volume_entry;
						exit_t = volume_exit - volume_entry;
						side_entry = true;
						shade_mode = 1;
					} else {
						float footprint = get_pixel_footprint(volume_entry, ray_dir.y);
						float surface_entry = find_volume_surface(volume, camera_origin, ray_dir, volume_entry, min(volume_exit, scene_t), footprint);
						surface_pos = camera_origin + ray_dir * surface_entry;
						float2 grad;
						float lost_variance = get_volume_ripples(volume, surface_pos.xz, footprint, false, grad, unused_hess);
						normal = normalize(float3(-grad.x, 1.0, -grad.y));
						alpha = sqrt(w.roughness * w.roughness + lost_variance);

						if (scene_t < 1e29 && water_feature(WATER_REFRACTION)) {
							// a ripple of slope sigma and wavelength L moves the floor by 2 pi sigma (1 - 1 / ior) path / L for every
							// metre of surface: it is kept while that is under about one, which with medium_surface_resolve's
							// fade from 4 down to 2 footprints is a footprint of about pi sigma (1 - 1 / ior) path / 2
							float path = max(scene_t - surface_entry, 0.0) * (1.0 - 1.0 / w.ior);
							float refraction_footprint = 1.5 * sqrt(get_volume_ripple_variance(volume, surface_pos.xz)) * path;

							if (refraction_footprint > footprint) {
								float2 refraction_grad;
								get_volume_ripples(volume, surface_pos.xz, refraction_footprint, false, refraction_grad, unused_hess);
								above_refraction_normal = normalize(float3(-refraction_grad.x, 1.0, -refraction_grad.y));
								above_refraction_footprint = refraction_footprint;
							}
						}

						if (volume_in_sea) {
							float3 local = (mul(float4(surface_pos, 1.0), water_volume_to_local(volume))).xyz;
							float4 shape = water_volume_shape(volume);
							float edge = min(shape.x - abs(local.x), shape.z - abs(local.z));
							float inside = smoothstep(0.0, min(VOLUME_EDGE_BLEND, 0.5 * min(shape.x, shape.z)), edge);

							if (inside < 1.0) {
								float3 sea_normal;
								float sea_alpha;
								float sea_fold;
								get_ocean_surface(surface_pos.xz, footprint, sea_normal, sea_alpha, sea_fold);
								w = mix_water(get_ocean_water(surface_pos), w, inside);
								normal = normalize(lerp(sea_normal, normal, inside));
								alpha = lerp(sea_alpha, alpha, inside);
								fold = sea_fold * (1.0 - inside);
							}
						}

						entry_t = surface_entry;
						shade_mode = 2;
					}
				} else {
					if (!ocean_first) {
						if (scene_depth > 0.0 && water_feature(WATER_SHORE_FOAM)) {
							float2 above_wave = get_height_above_water(scene_pos);
							float above = above_wave.x;
							if (above < 3.0) {
								float swash_wet = water_data.ocean_enabled != 0 ? get_swash_wetness(scene_pos) : 0.0;
								float wetness = max(get_wetness(scene_pos, above, above_wave.y), swash_wet);
								float film = (1.0 - smoothstep(0.0, 0.5, above)) * 0.5;
								float near = water_data.ocean_enabled != 0 ? nearshore_weight(scene_pos.xz) : 0.0;

								// the simulation's patch wets its sand in the g-buffer
								wetness *= 1.0 - near;
								film *= 1.0 - near;

								scene_color = apply_wetness(in_uv, scene_color, scene_pos, -ray_dir, wetness, film);
							}
						}

						write_passthrough(scene_color);
						return;
					}

					w = get_ocean_water(camera_under_ocean ? camera_origin : camera_origin + ocean_local_pos);

					if (camera_under_ocean) {
						surface_t = ocean_t > 0.0 ? ocean_t : -1.0;

						if (surface_t > 0.0) {
							float3 p = camera_origin + ocean_local_pos;
							float footprint = get_pixel_footprint(surface_t, ray_dir.y);
							float variance;
							float4 wd = get_wave_data(p.xz, footprint, true, variance);
							float2 grad = wd.gb;
							add_detail_ripples(p.xz, footprint, water_data.sea_info.x, 0.0, nearshore_weight(p.xz), false, grad, unused_hess);
							normal_up = planet_to_world(normalize(float3(-grad.x, 1.0, -grad.y)), planet_up(p));
						}

						exit_t = WATER_OPEN_DEPTH;
						shade_mode = 1;
					} else {
						surface_pos = camera_origin + ocean_local_pos;
						float3 surface_up = planet_up(surface_pos);
						float footprint = get_pixel_footprint(ocean_t, dot(ray_dir, surface_up));
						get_ocean_surface(surface_pos.xz, footprint, normal, alpha, fold);
						wave_pixels = water_data.wave_step / footprint;
						normal = planet_to_world(normal, surface_up);
						entry_t = ocean_t;
						shade_mode = 2;
					}
				}

				float distance = 0.0;
				relight_target = 0;
				int trace_count = shade_mode == 1 ?
					prepare_underwater(w, under_camera, ray_dir, surface_t, normal_up, exit_t, under_scene_t, scene_t, scene_color, scene_pos, jitter, distance) :
					prepare_above(w, surface_pos, normal, alpha, ray_dir, entry_t, scene_t < 1e29 ? max(scene_t - entry_t, 0.0) : 1e30, jitter);

				if (relight_target != 0) {
					float3 relit = relight_submerged(w, relight_uv, relight_color, relight_pos, get_caustic(w, relight_pos, relight_footprint, w.volume >= 0 ? 3 : 2, 1.0, true));
					if (relight_target == 1) above_behind = relit;
					else if (relight_target == 2) below_behind = relit;
					else under_behind = relit;
				}

				// every call site inlines the whole hit shading, gi lookup and inscatter, so all rays share one trace call and all segments one inscatter call
				#ifdef SCENE_HITS
				for (int ray = 0; ray < trace_count; ray++) {
					float3 origin = refl_origin;
					float3 dir = refl_dir;
					float3 n = refl_normal;
					float roughness = refl_perceptual;
					float max_t = SCENE_HIT_MAX_DISTANCE;

					if (shade_mode == 2) {
						if (refl_rough) {
							dir = reflection_above(refl_normal, reflection_direction(refl_normal, refl_view, refl_perceptual, get_blue_noise2(ray), roughness), 0.001);
							if (dir.y < 0.0) dir = normalize(float3(dir.x, -dir.y * 0.3, dir.z));
						}
					} else if (ray == 0) {
						if (!below_refracts) continue;

						origin = below_surface_pos + below_normal_up * 0.02;
						dir = below_primary_dir;
						n = below_normal_up;
						roughness = 0.05;
					} else {
						if (below_weight >= 0.999) continue;

						origin = below_origin;
						dir = below_reflect_dir;
						n = -below_reflect_dir;
						roughness = 0.0;
						max_t = below_len;
					}

					float traced_t;
					float3 traced = trace_scene_radiance(origin, dir, n, roughness, max_t, traced_t);

					if (shade_mode == 2) {
						if (ray == 0 && refl_screen_weight < 0.5) refl_hit_t = traced_t < SCENE_HIT_MAX_DISTANCE ? traced_t : 1e4;

						refl_sum += traced;
					} else if (ray == 0) {
						below_primary_above = traced;
						below_hit_scene = traced_t < SCENE_HIT_MAX_DISTANCE;
					} else if (traced_t < below_len) {
						below_behind = lerp(traced * get_submerged_light(w, below_origin + below_reflect_dir * traced_t), below_behind, below_weight);
						if (below_weight <= 0.0) below_len = traced_t;
					}
				}
				#endif

				int segments = shade_mode == 1 ? (below_surface ? 2 : 1) : (water_feature(WATER_INSCATTER) ? 1 : 0);
				float3 view_transmittance = float3(1.0);
				float3 view_inscatter = float3(0.0);
				float3 below_transmittance = float3(1.0);
				float3 below_inscatter = float3(0.0);

				for (int segment = 0; segment < segments; segment++) {
					bool reflected = segment == 1;
					float3 transmittance;
					float3 inscatter = get_water_inscatter(
						w,
						shade_mode == 2 ? surface_pos : reflected ? below_origin : under_camera,
						shade_mode == 2 ? above_refracted_dir : reflected ? below_reflect_dir : ray_dir,
						shade_mode == 2 ? above_path_len : reflected ? below_len : under_len,
						jitter,
						transmittance
					);

					if (reflected) {
						below_transmittance = transmittance;
						below_inscatter = inscatter;
					} else {
						view_transmittance = transmittance;
						view_inscatter = inscatter;
					}
				}

				if (shade_mode == 1) {
					if (below_surface) under_behind = finish_below(w, jitter, below_transmittance, below_inscatter);

					view_inscatter_part = below_surface ? under_behind * view_transmittance + view_inscatter : view_inscatter;
					set_scene_color(under_behind * view_transmittance + view_inscatter, 1.0);
					set_water_distance(side_entry ? float4(volume_entry, 0.0, volume_entry, 1e30) : float4(distance, 0.0, 0.0, 1e30));
					return;
				}

				set_scene_color(finish_above(w, surface_pos, normal, alpha, fold, view_transmittance, view_inscatter), 1.0);
				set_water_distance(float4(entry_t, 0.0, entry_t, wave_pixels));
			}

			void main() {
				water_pixel = int2(thread_id.xy);
				int2 size = image_size(out_color);

				if (any((water_pixel >= size))) return;

				in_uv = (float2(water_pixel) + 0.5) / float2(size);
				out_inscatter[water_pixel] = float4(0.0);
				out_reflection[water_pixel] = float4(0.0);
				out_reflection_spread[water_pixel] = float4(0.0);
				shade_water_pixel();
			}
		]],
	}
)
list.insert(
	passes,
	{
		Name = "water_resolve",
		ComputePass = true,
		StorageImages = {{Attachment = "color"}, {Attachment = "history_length"}},
		NeedsWater = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			-- how many frames each pixel has gathered
			{"r16_sfloat", {"history_length", "r"}},
		},
		FramebufferCount = 2,
		UniformBuffers = {
			{
				Name = "water_resolve_data",
				Block = {
					render3d.camera_block,
					{"current_water_tex", "int"},
					{"history_water_tex", "int"},
					{"history_length_tex", "int"},
					{"history_blend", "float"},
					{"current_water_distance_tex", "int"},
					{"current_inscatter_tex", "int"},
					{"current_reflection_tex", "int"},
					{"current_reflection_spread_tex", "int"},
					{"reflection_blur", "float"},
					{"prev_view", "mat4"},
					{"prev_projection", "mat4"},
					post_source.pre_exposure_block,
				},
				Write = function(self, block)
					if not render3d.pipelines.water.framebuffers then
						block.current_water_tex = -1
						block.current_water_distance_tex = -1
						block.current_inscatter_tex = -1
						block.current_reflection_tex = -1
						block.current_reflection_spread_tex = -1
					else
						local current_idx = system.GetFrameNumber() % 2 + 1
						local framebuffer = render3d.pipelines.water:GetFramebuffer(current_idx)
						block.current_water_tex = self:GetTextureIndex(framebuffer:GetAttachment("color"))
						block.current_water_distance_tex = self:GetTextureIndex(framebuffer:GetAttachment("water_distance"))
						block.current_inscatter_tex = self:GetTextureIndex(framebuffer:GetAttachment("inscatter"))
						block.current_reflection_tex = self:GetTextureIndex(framebuffer:GetAttachment("reflection"))
						block.current_reflection_spread_tex = self:GetTextureIndex(framebuffer:GetAttachment("reflection_spread"))
					end

					block.history_blend = render3d.IsTemporalAntiAliasingEnabled() and 0.7 or 0.9
					block.reflection_blur = reflection_blur_pvar:Get()

					if not render3d.pipelines.water_resolve.framebuffers then
						block.history_water_tex = -1
						block.history_length_tex = -1
					else
						local prev_idx = (system.GetFrameNumber() + 1) % 2 + 1
						block.history_water_tex = self:GetTextureIndex(render3d.pipelines.water_resolve:GetFramebuffer(prev_idx):GetAttachment("color"))
						block.history_length_tex = self:GetTextureIndex(render3d.pipelines.water_resolve:GetFramebuffer(prev_idx):GetAttachment("history_length"))
					end

					local prev_view = render3d.GetPreviousViewMatrix()
					local prev_projection = render3d.GetPreviousProjectionMatrix()

					if prev_view then
						prev_view:CopyToFloatPointer(block.prev_view)
					else
						render3d.GetCamera():BuildViewMatrix():CopyToFloatPointer(block.prev_view)
					end

					if prev_projection then
						prev_projection:CopyToFloatPointer(block.prev_projection)
					else
						render3d.GetCamera():BuildProjectionMatrix():CopyToFloatPointer(block.prev_projection)
					end

					return block
				end,
			},
		},
		Shader = [[
			float4 get_current_water(float2 uv) {
				if (water_resolve_data.current_water_tex == -1) return float4(0.0, 0.0, 0.0, -1.0);
				return sample_texture(TEXTURE(water_resolve_data.current_water_tex), uv);
			}

			float get_current_water_distance(float2 uv) {
				if (water_resolve_data.current_water_distance_tex == -1) return -1.0;
				return sample_texture(TEXTURE(water_resolve_data.current_water_distance_tex), uv).r;
			}

			]] .. scene_hits.CONSTANTS_GLSL .. [[

			static const int INSCATTER_FILTER_TAPS = 12;
			static const float INSCATTER_FILTER_RADIUS = 6.0;

			// the in-scatter of one jittered sample a pixel over a disc of pixels whose view rays end about as far away
			float3 get_filtered_inscatter(float center_distance) {
				int2 size = texture_size(TEXTURE(water_resolve_data.current_inscatter_tex), 0);
				int2 center_pixel = clamp(int2(in_uv * float2(size)), int2(0), size - 1);
				float3 center = fetch_texel(TEXTURE(water_resolve_data.current_inscatter_tex), center_pixel, 0).rgb;

				if (center_distance < 0.0) center_distance = 1e4;

				float spin = frac(sin(dot(pass_coord, float2(12.9898, 78.233))) * 43758.5453) * 6.28318530718;
				float3 sum = center;
				float total = 1.0;

				for (int i = 0; i < INSCATTER_FILTER_TAPS; i++) {
					float angle = spin + float(i) * 2.39996323;
					int2 tap = center_pixel + int2(round(float2(cos(angle), sin(angle)) * (INSCATTER_FILTER_RADIUS * sqrt((float(i) + 0.5) / float(INSCATTER_FILTER_TAPS)))));

					if (any((tap < int2(0))) || any((tap >= size))) continue;

					float tap_distance = fetch_texel(TEXTURE(water_resolve_data.current_water_distance_tex), tap, 0).r;

					if (tap_distance < 0.0) tap_distance = 1e4;

					float weight = exp(-abs(tap_distance - center_distance) / max(min(tap_distance, center_distance) * 0.05, 0.05));
					sum += fetch_texel(TEXTURE(water_resolve_data.current_inscatter_tex), tap, 0).rgb * weight;
					total += weight;
				}

				return sum / total - center;
			}

			static const float REFLECTION_BLUR_RADIUS = 12.0;
			static const int REFLECTION_BEND_TAPS = 8;
			static const float REFLECTION_BEND_MOST = 0.25;

			// the mirrored light of a flat surface, looked up where this pixel's own tilt sends its ray instead: twice the
			// tilt, as far on the screen as what the ray lands on is from the eye. Towards the eye is up the screen, across
			// is along it. A rough surface takes it from a disc there. What it changes by
			float3 get_bent_reflection(int2 center_pixel, int2 size, float4 landing) {
				float4 center = fetch_texel(TEXTURE(water_resolve_data.current_reflection_tex), center_pixel, 0);

				if (center.a <= 0.0) return float3(0.0);

				float2 tilt = float2(fetch_texel(TEXTURE(water_resolve_data.current_inscatter_tex), center_pixel, 0).a, center.a - 2.0);
				float most = REFLECTION_BEND_MOST * float(size.y);
				float reach = landing.x;
				float2 bend = float2(0.0);

				// how far depends on what is landed on, which is what lies there and not here: without looking again the
				// edge of a wall's reflection stays a straight line through the ripples
				for (int again = 0; again < 3; again++) {
					bend = 2.0 * reach * tilt * float2(1.0, -1.0);
					float far = length(bend);

					if (far > most) bend *= most / far;

					int2 there = clamp(int2(pass_coord + bend), int2(0), size - 1);
					float4 found = fetch_texel(TEXTURE(water_resolve_data.current_reflection_spread_tex), there, 0);

					if (found.a < 0.5) break;

					reach = min(reach, found.x);
				}

				float radius = min(landing.z * landing.x * water_resolve_data.reflection_blur, REFLECTION_BLUR_RADIUS);
				float spin = frac(sin(dot(pass_coord, float2(12.9898, 78.233))) * 43758.5453) * 6.28318530718;
				float3 sum = float3(0.0);
				float total = 0.0;

				// what lies that way may be no water: then it is looked for nearer
				for (int near = 0; near < 3 && total <= 0.0; near++) {
					float2 at = pass_coord + bend / float(1 << near);

					for (int i = 0; i < (radius < 0.5 ? 1 : REFLECTION_BEND_TAPS); i++) {
						float angle = spin + float(i) * 2.39996323;
						float2 tap = at + (radius < 0.5 ? float2(0.0) : float2(cos(angle), sin(angle)) * (radius * sqrt((float(i) + 0.5) / float(REFLECTION_BEND_TAPS))));
						int2 pixel = int2(floor(tap));

						if (any((pixel < int2(0))) || any((pixel >= size - 1))) continue;

						float2 f = frac(tap - 0.5);
						pixel = int2(floor(tap - 0.5));

						if (any((pixel < int2(0)))) continue;

						float4 a = fetch_texel(TEXTURE(water_resolve_data.current_reflection_tex), pixel, 0);
						float4 b = fetch_texel(TEXTURE(water_resolve_data.current_reflection_tex), pixel + int2(1, 0), 0);
						float4 c = fetch_texel(TEXTURE(water_resolve_data.current_reflection_tex), pixel + int2(0, 1), 0);
						float4 d = fetch_texel(TEXTURE(water_resolve_data.current_reflection_tex), pixel + int2(1, 1), 0);

						if (min(min(a.a, b.a), min(c.a, d.a)) <= 0.0) continue;

						sum += lerp(lerp(a.rgb, b.rgb, f.x), lerp(c.rgb, d.rgb, f.x), f.y);
						total += 1.0;
					}
				}

				if (total <= 0.0) return float3(0.0);

				return (sum / total - center.rgb) * landing.y;
			}

			// nothing for the reference, whose rays are shown as they come
			float3 get_filtered_reflection() {
				int2 size = texture_size(TEXTURE(water_resolve_data.current_reflection_tex), 0);
				int2 center_pixel = clamp(int2(in_uv * float2(size)), int2(0), size - 1);
				float4 landing = fetch_texel(TEXTURE(water_resolve_data.current_reflection_spread_tex), center_pixel, 0);

				if (landing.a < 0.5) return float3(0.0);

				return get_bent_reflection(center_pixel, size, landing);
			}

			]] .. post_source.GetPreExposureGLSL("water_resolve_data") .. [[

			float4 get_history_water(float2 uv) {
				if (water_resolve_data.history_water_tex == -1) return float4(0.0, 0.0, 0.0, -1.0);
				float4 history = sample_texture(TEXTURE(water_resolve_data.history_water_tex), uv);
				return float4(history.rgb * (get_pre_exposure() / get_previous_pre_exposure()), history.a);
			}


			]] .. screen_reconstruct.GetViewRayFromUVGLSL("water_resolve_data") .. [[

			void main() {
				if (!pass_init()) return;
				set_history_length(0.0);
				float4 current = get_current_water(in_uv);
				float current_distance = get_current_water_distance(in_uv);

				if (current.a >= 0.0 && water_resolve_data.current_inscatter_tex != -1) current.rgb = max(current.rgb + get_filtered_inscatter(current_distance), float3(0.0));

				if (current.a >= 0.0 && current_distance >= 0.0 && water_resolve_data.current_reflection_tex != -1) current.rgb = max(current.rgb + get_filtered_reflection(), float3(0.0));

				if (current.a < 0.0 || current_distance < 0.0 || water_resolve_data.history_water_tex == -1) {
					set_color(current);
					return;
				}

				float3 world_pos = water_resolve_data.camera_position.xyz + get_view_ray(in_uv) * current_distance;
				float4 prev_view_pos = mul(float4(world_pos, 1.0), water_resolve_data.prev_view);
				float4 prev_clip = mul(prev_view_pos, water_resolve_data.prev_projection);
				float2 prev_uv = (prev_clip.xy / prev_clip.w) * 0.5 + 0.5;

				if (prev_uv.x < 0.0 || prev_uv.x > 1.0 || prev_uv.y < 0.0 || prev_uv.y > 1.0) {
					set_color(current);
					return;
				}

				float4 history = get_history_water(prev_uv);

				if (history.a < 0.0) {
					set_color(current);
					return;
				}

				float3 m1 = float3(0.0);
				float3 m2 = float3(0.0);
				float sample_count = 0.0;
				float2 texel_size = 1.0 / float2(texture_size(TEXTURE(water_resolve_data.current_water_tex), 0));

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						float4 sample_color = get_current_water(in_uv + float2(x, y) * texel_size);
						if (sample_color.a < 0.0) continue;
						m1 += sample_color.rgb;
						m2 += sample_color.rgb * sample_color.rgb;
						sample_count += 1.0;
					}
				}

				if (sample_count < 4.0) {
					set_color(current);
					return;
				}

				m1 /= sample_count;
				m2 /= sample_count;

				float3 sigma = sqrt(max(float3(0.0), m2 - m1 * m1));
				float gamma = 1.25;
				float3 clamped_rgb = clamp(history.rgb, m1 - sigma * gamma, m1 + sigma * gamma);
				float clamp_diff = length(history.rgb - clamped_rgb) / max(max(m1.r, max(m1.g, m1.b)), 1e-4);
				// as many frames as the pixel has had so far: one just come into view, or whose history was turned down, starts over
				float most = 1.0 / (1.0 - water_resolve_data.history_blend);
				float kept = 1.0 - clamp(clamp_diff * 2.0, 0.0, 1.0);
				float frames = min(sample_texture(TEXTURE(water_resolve_data.history_length_tex), prev_uv).r + 1.0, most);
				float blend = (1.0 - 1.0 / frames) * kept;
				set_history_length(frames * kept);
				set_color(float4(lerp(current.rgb, clamped_rgb, blend), current.a));
			}
		]],
	}
)
return RenderPass.RegisterPass{
	Name = "water",
	Group = "water",
	SceneColorFramebuffer = function()
		if not render3d.IsWaterEnabled() or not render3d.IsPassEnabled("water") then
			return nil
		end

		local frame = system.GetFrameNumber() % 2 + 1

		if render3d.pipelines.water_resolve.framebuffers then
			return render3d.pipelines.water_resolve:GetFramebuffer(frame)
		end

		if render3d.pipelines.water.framebuffers then
			return render3d.pipelines.water:GetFramebuffer(frame)
		end
	end,
	Pipelines = passes,
}
