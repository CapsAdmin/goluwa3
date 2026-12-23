local engine = import("goluwa/render3d/post/filters/engine.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local tonemappers = import("goluwa/render3d/post/tonemappers.lua")
local test_chart = import("goluwa/render3d/post/test_chart.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local View = import("goluwa/render3d/core/view.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local grade = import("goluwa/render3d/post/grade.lua")
local scopes = import("goluwa/render3d/post/scopes.lua")
local afterimage = import("goluwa/render3d/post/afterimage.lua")
local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
local look = import("goluwa/render3d/post/look.lua")
local bloom = import("goluwa/render3d/post/bloom.lua")
local blur = import("goluwa/render/blur.lua")
local assets = import("goluwa/assets.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local hdr_output = import("goluwa/render/hdr_output.lua")
local LOG_EXPOSURE_AT_EV0 = exposure_model.LOG_EXPOSURE_AT_EV0
pvars.StartGroup("Post", "Display", {store = false})
local chart_enabled = pvars.Setup2{
	key = "r_test_chart",
	default = false,
	help = "replace the scene with a reference chart (a 24 patch colour chart, a grey ramp in stops around 18% grey and saturated hues) as exact scene values, before the tonemapper, to judge tonemappers, encoders and tables",
}

function render3d.GetTonemapperIndex()
	return tonemappers.indices[engine.tonemap:Get("curve")]
end

local update_hdr_metadata
local hdr_paper_white = pvars.Setup2{
	key = "r_hdr_paper_white",
	default = 200,
	min = 1,
	help = "nits SDR white is shown at in HDR output",
	callback = function(_, is_init)
		if not is_init then update_hdr_metadata() end
	end,
}
local hdr_peak = pvars.Setup2{
	key = "r_hdr_peak",
	default = hdr_output.GetEdrHeadroom() and hdr_output.GetEdrHeadroom() * 200 or 2000,
	min = 1,
	help = "nits of the brightest the display can show in HDR output (on macos the screen's extended range headroom times the paper white)",
	callback = function(_, is_init)
		if not is_init then update_hdr_metadata() end
	end,
}
local dither = pvars.Setup2{
	key = "r_dither",
	default = true,
	help = "dither the output to hide banding",
}
pvars.EndGroup()

function update_hdr_metadata()
	if not render.target:IsHDR() then return end

	local told = render.target:SetHDRMetadata{
		primaries = {{0.64, 0.33}, {0.30, 0.60}, {0.15, 0.06}, {0.3127, 0.3290}},
		max_luminance = hdr_peak:Get(),
		min_luminance = 0,
		max_content_light_level = hdr_peak:Get(),
		max_frame_average_light_level = hdr_paper_white:Get(),
	}
	logf(
		"[blit] HDR metadata %s: peak %d nits, paper white %d nits\n",
		told and "set" or "unavailable",
		hdr_peak:Get(),
		hdr_paper_white:Get()
	)
end

update_hdr_metadata()

local function get_scene_source_texture()
	local debug_texture = post_source.GetDebugTexture()

	if debug_texture then return debug_texture end

	local chain = look.GetPreFramebuffer()
	return chain and chain:GetAttachment("color") or render3d.GetSceneColor("blit")
end

local state = RenderPass.GetState("blit", {})

local function get_exposure_dt()
	local t = system.GetUnscaledElapsedTime()
	local dt = state.last_exposure_time and (t - state.last_exposure_time) or 1 / 60
	state.last_exposure_time = t
	return math.clamp(dt, 0.0, 0.1)
end

local function get_exposure_feedback_texture()
	return post_source.GetExposureTexture()
end

local function get_white_balance_texture()
	local pipeline = render3d.pipelines.white_balance_feedback

	if not pipeline or not pipeline.framebuffers then return nil end

	return pipeline:GetFramebuffer():GetAttachment("white_balance")
end

local function get_previous_exposure_texture()
	return post_source.GetExposureTexture(true)
end

local ROD_RESPONSE_GLSL = "static const float3 ROD_RESPONSE = float3(0.0329, 0.7652, 0.2017);\n"
local ADAPTATION_GLSL = [[
	static const float ADAPTATION_EV_MIN = -10.0;
	static const float ADAPTATION_EV_MAX = 22.0;
	static const float ADAPTATION_ANCHOR_EV = 15.0;
	static const float ADAPTATION_REFERENCE = 64.0;
	static const float MESOPIC_LOG10_MIN = -2.3;
	static const float MESOPIC_LOG10_MAX = 0.7;
	static const float SCOTOPIC_PER_PHOTOPIC_D65 = 2.3;

	float log10_of(float x) {
		return log2(x) * 0.30102999566;
	}

	float cone_threshold(float L) {
		float l = log10_of(L);

		if (l <= -2.6) return pow(10.0, -0.72);

		if (l >= 1.9) return pow(10.0, l - 1.255);

		return pow(10.0, pow(0.249 * l + 0.65, 2.7) - 0.72);
	}

	float rod_threshold(float L) {
		float l = log10_of(L);

		if (l <= -3.94) return pow(10.0, -2.86);

		if (l >= -1.44) return pow(10.0, l - 0.395);

		return pow(10.0, pow(0.405 * l + 1.6, 2.18) - 2.86);
	}

	float ward_response(float L) {
		return pow((1.219 + pow(50.0, 0.4)) / (1.219 + pow(L, 0.4)), 2.5) * L;
	}

	float eye_response(float photopic, float scotopic) {
		float cones = smoothstep(MESOPIC_LOG10_MIN, MESOPIC_LOG10_MAX, log10_of(photopic));
		return cones * photopic / cone_threshold(photopic) + (1.0 - cones) * scotopic / rod_threshold(scotopic);
	}

	float adaptation_raw(float ev, float scotopic_ratio) {
		float L = exp2(ev - 3.0);

		if (ev >= 9.0) return log2(ward_response(L) / ward_response(ADAPTATION_REFERENCE));

		return log2(eye_response(L, L * scotopic_ratio) / (ADAPTATION_REFERENCE / cone_threshold(ADAPTATION_REFERENCE)));
	}

	float adaptation_monotone(float ev, float scotopic_ratio) {
		float stops = adaptation_raw(ev, scotopic_ratio);

		for (float e = ev + 0.25; e <= ADAPTATION_EV_MAX; e += 0.25) stops = min(stops, adaptation_raw(e, scotopic_ratio));

		return stops;
	}

	float adaptation_stops(float ev, float scotopic_ratio) {
		return adaptation_monotone(clamp(ev, ADAPTATION_EV_MIN, ADAPTATION_EV_MAX), scotopic_ratio) - adaptation_monotone(ADAPTATION_ANCHOR_EV, scotopic_ratio);
	}

	float brightness_stops(float ev) {
		float key = 1.03 - 2.0 / (2.0 + log10_of(exp2(ev - 3.0) + 1.0));
		return max(log2(key / 0.18), 0.0);
	}
]]
local WHITE_BALANCE_GLSL = import("goluwa/render3d/post/white_balance.lua").GLSL
local exposure_feedback_shader = glsl_common.GetLuminanceGLSL() .. [[
				]] .. post_source.GetPreExposureFromExposureGLSL() .. [[

	#define BINS 128
	#define LOG_MIN -10.0
	#define LOG_MAX 22.0
	#define GRID_X 160
	#define GRID_Y 90

	groupshared uint bins[BINS];
	groupshared float clamp_luma;
	groupshared float partial_light[256];
	groupshared float partial_weight[256];
	groupshared float partial_log[256];
	groupshared float partial_log_scotopic[256];

	float log2_to_ev(float log_luma) {
		return log_luma + 3.0;
	}

	]] .. ROD_RESPONSE_GLSL .. ADAPTATION_GLSL .. [[

	float sample_luma(int n, float to_absolute, out float weight, out float scotopic) {
		float2 uv = (float2(n % GRID_X, n / GRID_X) + 0.5) / float2(GRID_X, GRID_Y);
		weight = 1.0 + 3.0 * (1.0 - smoothstep(0.2, 1.0, length(uv * 2.0 - 1.0)));
		float3 rgb = source_tex.SampleLevel(uv, 0.0).rgb * to_absolute;
		scotopic = SCOTOPIC_PER_PHOTOPIC_D65 * dot(rgb, ROD_RESPONSE);
		return luminance(rgb);
	}

	void main() {
		uint id = workgroup_thread_index;

		for (uint i = id; i < BINS; i += 256u) bins[i] = 0u;

		float to_absolute = 1.0 / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);
		GroupMemoryBarrierWithGroupSync();

		for (int n = int(id); n < GRID_X * GRID_Y; n += 256) {
			float weight;
			float scotopic;
			float luma = sample_luma(n, to_absolute, weight, scotopic);
			float bin = clamp((log2(max(luma, 1e-6)) - LOG_MIN) / (LOG_MAX - LOG_MIN) * float(BINS), 0.0, float(BINS - 1));
			atomic_add(bins[int(bin)], uint(weight));
		}

		GroupMemoryBarrierWithGroupSync();

		if (id == 0u) {
			float total = 0.0;

			for (int i = 0; i < BINS; i++) total += float(bins[i]);

			float cut = total * compute.high_percent;
			float running = 0.0;
			int top = BINS - 1;

			for (int i = 0; i < BINS; i++) {
				running += float(bins[i]);

				if (running >= cut) {
					top = i;
					break;
				}
			}

			clamp_luma = exp2(LOG_MIN + (float(top) + 1.0) / float(BINS) * (LOG_MAX - LOG_MIN));
		}

		GroupMemoryBarrierWithGroupSync();

		float light = 0.0;
		float light_weight = 0.0;
		float log_light = 0.0;
		float log_scotopic = 0.0;

		for (int n = int(id); n < GRID_X * GRID_Y; n += 256) {
			float weight;
			float scotopic;
			float luma = sample_luma(n, to_absolute, weight, scotopic);
			light += min(luma, clamp_luma) * weight;
			light_weight += weight;
			log_light += log2(max(luma, 1e-6));
			log_scotopic += log2(max(scotopic, 1e-6));
		}

		partial_light[id] = light;
		partial_weight[id] = light_weight;
		partial_log[id] = log_light;
		partial_log_scotopic[id] = log_scotopic;
		GroupMemoryBarrierWithGroupSync();

		if (id != 0u) return;

		float light_sum = 0.0;
		float weight_sum = 0.0;
		float log_sum = 0.0;
		float log_scotopic_sum = 0.0;

		for (int i = 0; i < 256; i++) {
			light_sum += partial_light[i];
			weight_sum += partial_weight[i];
			log_sum += partial_log[i];
			log_scotopic_sum += partial_log_scotopic[i];
		}

		float metered_ev = compute.eye != 0 ?
			log2_to_ev(log_sum / float(GRID_X * GRID_Y)) :
			log2_to_ev(log2(max(light_sum / max(weight_sum, 1.0), 1e-6)));
		float ev;
		float lift = 1.0;
		// what a viewer's eye is adapted to, the same whoever sets the exposure
		float viewer_ev = log2_to_ev(log_sum / float(GRID_X * GRID_Y));

		if (compute.eye != 0) {
			float adapting_ev = clamp(metered_ev, compute.min_ev, compute.max_ev);
			float scotopic_ratio = exp2((log_scotopic_sum - log_sum) / float(GRID_X * GRID_Y));
			ev = adapting_ev - adaptation_stops(adapting_ev, scotopic_ratio) - compute.compensation;
			lift = exp2(compute.brightness_boost * brightness_stops(adapting_ev));
		} else {
			ev = clamp(metered_ev - compute.compensation, compute.min_ev, compute.max_ev);
		}

		if (compute.lock != 0) ev = compute.lock_ev;

		float log_target = ]] .. LOG_EXPOSURE_AT_EV0 .. [[ - ev;
		float4 prev = sample_texture(prev_exposure_tex, float2(0.5));

		if (!(prev.r > 0.0) || compute.snap != 0) prev.b = viewer_ev;

		if (compute.hold != 0 && prev.r > 0.0) {
			out_exposure[int2(0, 0)] = float4(prev.r, metered_ev, prev.b, prev.a);
			return;
		}

		if (!(prev.r > 0.0) || compute.lock != 0 || compute.snap != 0) {
			prev.r = exp2(log_target);
			prev.a = lift;
		}

		float log_prev = log2(prev.r);
		float tau = log_target > log_prev ? compute.tau_darken : compute.tau_brighten;
		float k = 1.0 - exp(-compute.dt / tau);
		float adapted_k = 1.0 - exp(-compute.dt / (viewer_ev < prev.b ? compute.tau_darken : compute.tau_brighten));
		out_exposure[int2(0, 0)] = float4(exp2(log_prev + (log_target - log_prev) * k), metered_ev, prev.b + (viewer_ev - prev.b) * adapted_k, prev.a + (lift - prev.a) * adapted_k);
	}
]]
local exposure_feedback_pass = {
	Name = "exposure_feedback",
	ComputePass = true,
	ColorFormat = {
		{"r32g32b32a32_sfloat", {"exposure", "rgba"}},
		{"r32g32b32a32_sfloat", {"exposure_prev", "rgba"}},
	},
	FramebufferSize = {x = 1, y = 1},
	FramebufferCount = 1,
	LocalSize = {x = 16, y = 16, z = 1},
	StorageImages = {
		{
			Name = "out_exposure",
			Format = "rgba32f",
			Access = "writeonly",
			GetTexture = get_exposure_feedback_texture,
			DstStage = "compute",
		},
	},
	SampledImages = {
		{
			Name = "source_tex",
			GetTexture = function()
				return render3d.GetSceneColor("blit")
			end,
		},
		{
			Name = "prev_exposure_tex",
			GetTexture = function()
				return post_source.GetExposureTexture(true)
			end,
		},
	},
	Block = {
		{"dt", "float"},
		{"lock", "int"},
		{"lock_ev", "float"},
		{"hold", "int"},
		{"snap", "int"},
		{"compensation", "float"},
		{"eye", "int"},
		{"brightness_boost", "float"},
		{"min_ev", "float"},
		{"max_ev", "float"},
		{"high_percent", "float"},
		{"tau_brighten", "float"},
		{"tau_darken", "float"},
	},
	Write = function(self, block)
		local view = View.GetActive()
		local eye = exposure_model.IsEye()
		local lock = view and view.ExposureLock or exposure_model.GetManualEV()
		local meter = eye and exposure_model.eye or exposure_model.camera
		local min_ev, max_ev = exposure_model.GetRange()
		block.dt = get_exposure_dt()
		block.lock = lock and 1 or 0
		block.lock_ev = lock or 0
		block.hold = view and view.ExposureHold and 1 or 0
		block.snap = view and view.ExposureSnap and 1 or 0
		block.compensation = view and view.ExposureCompensation or exposure_model.GetCompensation()
		block.eye = eye and 1 or 0
		block.brightness_boost = exposure_model.Get("eye.brightness_boost")
		block.min_ev = min_ev
		block.max_ev = max_ev
		block.high_percent = meter.high_percent
		block.tau_brighten = meter.tau_brighten
		block.tau_darken = meter.tau_darken
		return block
	end,
	Shader = exposure_feedback_shader,
}

local function write_bloom_strength(strength)
	local totals = bloom.IsActive() and select(2, render3d.GetBloomWeights())

	for channel = 0, 2 do
		strength[channel] = totals and math.min(totals[channel + 1] * render3d.GetBloomStrength(), 1) or 0
	end
end

local glare_pass
glare_pass = {
	Name = "glare",
	TimingGroup = "bloom",
	ComputePass = true,
	ColorFormat = {{"r16g16b16a16_sfloat", {"glare", "rgba"}}},
	StorageImages = {
		{
			Name = "out_glare",
			Format = "rgba16f",
			Access = "writeonly",
			Attachment = "glare",
			DstStage = "compute",
		},
	},
	SampledImages = {
		{Name = "bloom_tex", GetDescriptor = render3d.GetBloomGlowDescriptor},
		{Name = "exposure_tex", GetTexture = get_exposure_feedback_texture},
		{Name = "prev_exposure_tex", GetTexture = get_previous_exposure_texture},
		{Name = "lens_bloom_tex", GetTexture = bloom.GetShapeTexture},
	},
	Block = {
		{"display", "int"},
		{"bloom_strength", "vec4"},
		{"bloom_exact", "vec2"},
		{"lens_bloom", "int"},
		{"bloom_scale", "float"},
		{"floor", "float"},
	},
	Write = function(self, block)
		write_bloom_strength(block.bloom_strength)
		block.bloom_exact[0], block.bloom_exact[1] = render3d.GetBloomGlowExact()
		block.floor = render3d.GetBloomFloor()
		block.lens_bloom = bloom.GetShapeTexture() and 1 or 0
		block.display = bloom.current and bloom.current.display and 1 or 0
		block.bloom_scale = render3d.GetBloomStrength()
		return block
	end,
	Shader = [[
																	]] .. blur.GetEdgeDefine("mirror") .. blur.GLSL .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. [[
		void main() {
			int2 pos = get_screen_pos();
			int2 size = image_size(out_glare);

			if (!is_screen_pos_in_bounds(pos, size)) return;

			float2 uv = get_screen_uv(pos, size);
			float exposure = compute.display != 0 ? 1.0 : sample_texture(exposure_tex, float2(0.5)).r / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);
			float3 strength = compute.lens_bloom != 0 ? min(fetch_texel(lens_bloom_tex, int2(0, 0), 0).rgb * compute.bloom_scale, float3(1.0)) : compute.bloom_strength.rgb;
			float3 glare = blur_read_bspline(bloom_tex, 0.0, uv * compute.bloom_exact - 0.5, compute.bloom_exact).rgb * strength * exposure;

			if (compute.floor > 0.0) glare *= glare / (glare + compute.floor);

			out_glare[pos] = float4(glare, 1.0);
		}
	]],
}
local compute_shader = [[
	]] .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. glsl_common.GetBlueNoiseGLSL() .. compute_helpers.GetColorHelpersGLSL() .. grade.GetLutGLSL("compute", "grade_lut_3d_tex", "grade_lut_1d_tex") .. scopes.GetGLSL("compute", 19) .. test_chart.GetGLSL() .. [[

	static float effective_paper_white;

	// a camera log: the table is the display transform, without one the log picture itself is shown
	float3 display_log(float3 encoded, float3 plain) {
		float3 x = saturate(encoded);

		if (compute.lut_mode != 0) x = grade_lut_log(encoded, LinearToSRGB(plain));

		return SRGBToLinear(saturate(x));
	}

	float3 tonemap_hdr(float3 x, float peak, int tonemapper) {
		x = max(x, float3(0.0));

		if (tonemapper == 3) {
			float paper_white = effective_paper_white / 100.0;
			return gt7(x * paper_white, peak * paper_white) / paper_white;
		}

		if (tonemapper >= 4) return neutral(x, peak);

		const float knee = 0.6;
		float m = max(x.r, max(x.g, x.b));

		if (m <= knee) return lerp(tonemap(x, tonemapper), x, smoothstep(0.25, 0.45, m));

		float range = peak - knee;
		float mapped = knee + range * (1.0 - exp(-(m - knee) / range));
		float compressed = 1.0 - mapped / m;
		return lerp(x * (mapped / m), float3(mapped), compressed * compressed);
	}

	]] .. exposure_model.GetCameraSettingsGLSL("compute") .. [[

	float3 blue_noise(int2 pos) {
		float3 noise = float3(blue_noise_texel(blue_noise_tex, pos).rg, blue_noise_texel(blue_noise_tex, pos + int2(37, 19)).r);
		return frac(noise + 0.61803398875 * float(compute.frame % 16));
	}

	void main() {
		int2 pos = get_screen_pos();
		int2 size = image_size(out_color);

		if (!is_screen_pos_in_bounds(pos, size)) return;

		if (compute.has_source_tex == 0) {
			out_color[pos] = float4(1.0, 0.0, 1.0, 1.0);
			return;
		}

		float2 uv = get_screen_uv(pos, size);
		float3 col = sample_texture(source_tex, uv).rgb;
		float exposure = compute.has_exposure_tex != 0 ? sample_texture(exposure_tex, float2(0.5)).r : exp2(]] .. LOG_EXPOSURE_AT_EV0 .. [[ - 10.0);
		float pre_exposure = pre_exposure_from_exposure(compute.has_exposure_tex != 0 ? sample_texture(prev_exposure_tex, float2(0.5)).r : 0.0);
		exposure /= pre_exposure;

		float adapted_ev = compute.has_exposure_tex != 0 ? sample_texture(exposure_tex, float2(0.5)).b : 10.0;
		float display_scale = pow(min(exp2(adapted_ev - 3.0) / 64.0, 1.0), compute.viewer_adaptation);
		effective_paper_white = compute.hdr_paper_white * display_scale;
		if (compute.debug_passthrough == 0 && compute.has_exposure_tex != 0) {
			float lift = sample_texture(exposure_tex, float2(0.5)).a;
			float shown = max(luminance(col) * exposure, 0.0);
			col *= lift * (1.0 + shown) / (1.0 + lift * shown);
		}

		if (compute.test_chart != 0) col = test_chart(uv) / exposure;

		if (compute.output_mode == 0) {
			if (compute.debug_passthrough != 0) {
				col = clamp(col, 0.0, 1.0);
			} else if (compute.tonemapper >= 5) {
				float3 exposed = col * exposure;
				col = display_log(log_encode(exposed, compute.tonemapper), saturate(tonemap(exposed, 4))) * display_scale;
			} else {
				col = saturate(tonemap(col * exposure, compute.tonemapper)) * display_scale;
			}

			scope_waveform(LinearToSRGB(max(col, float3(0.0))), pos, size);
			col = SRGBToLinear(dither(LinearToSRGB(col), blue_noise(pos), compute.dither_steps));

			if (compute.requires_manual_gamma == 1) col = LinearToSRGB(col);
		} else {
			float3 nits;

			if (compute.debug_passthrough != 0) {
				nits = clamp(col, 0.0, 1.0) * compute.hdr_paper_white;
			} else if (compute.tonemapper >= 5) {
				float3 exposed = col * exposure;
				nits = display_log(log_encode(exposed, compute.tonemapper), saturate(tonemap(exposed, 4))) * effective_paper_white;
			} else {
				nits = tonemap_hdr(col * exposure, compute.hdr_peak / effective_paper_white, compute.tonemapper) * effective_paper_white;
			}

			scope_waveform(LinearToSRGB(max(nits / compute.hdr_paper_white, float3(0.0))), pos, size);

			if (compute.output_mode == 1) {
				nits = pq_decode(dither(pq_encode(nits), blue_noise(pos), compute.dither_steps));
			} else {
				const float3x3 bt709_to_bt2020 = float3x3(
					0.6274, 0.0691, 0.0164,
					0.3293, 0.9195, 0.0880,
					0.0433, 0.0114, 0.8956
				);
				nits = mul(pq_decode(dither(pq_encode(mul(nits, bt709_to_bt2020)), blue_noise(pos), compute.dither_steps)), matrix_inverse(bt709_to_bt2020));
			}

			col = LinearToSRGB(nits / compute.hdr_white);
		}

		out_color[pos] = float4(col, 1.0);
	}
]]
local white_balance_feedback_shader = glsl_common.GetLuminanceGLSL() .. [[

			]] .. WHITE_BALANCE_GLSL .. [[

	#define GRID_X 160
	#define GRID_Y 90
	groupshared uint chroma_sum[3];
	groupshared uint chroma_weight;

	void main() {
		uint id = workgroup_thread_index;

		if (id < 3u) chroma_sum[id] = 0u;

		if (id == 0u) chroma_weight = 0u;

		GroupMemoryBarrierWithGroupSync();

		for (int n = int(id); n < GRID_X * GRID_Y; n += 256) {
			float2 uv = (float2(n % GRID_X, n / GRID_X) + 0.5) / float2(GRID_X, GRID_Y);
			float3 rgb = source_tex.SampleLevel(uv, 0.0).rgb;
			float3 chroma = clamp(rgb / max(luminance(rgb), 1e-9), float3(0.0), float3(4.0));
			float weight = 1.0 + 3.0 * (1.0 - smoothstep(0.2, 1.0, length(uv * 2.0 - 1.0)));
			atomic_add(chroma_sum[0], uint(chroma.r * weight * 64.0));
			atomic_add(chroma_sum[1], uint(chroma.g * weight * 64.0));
			atomic_add(chroma_sum[2], uint(chroma.b * weight * 64.0));
			atomic_add(chroma_weight, uint(weight * 64.0));
		}

		GroupMemoryBarrierWithGroupSync();

		if (id != 0u) return;

		float3 mean = float3(float(chroma_sum[0]), float(chroma_sum[1]), float(chroma_sum[2])) / max(float(chroma_weight), 1.0);
		float2 xy = rgb_to_xy(mean);
		xy.x = clamp(xy.x, 0.28, 0.44);
		float locus = -3.0 * xy.x * xy.x + 2.87 * xy.x - 0.275;
		xy.y = clamp(xy.y, locus - 0.02, locus + 0.02);
		float4 prev = white_balance_state[int2(0, 0)];
		float k = 1.0 - exp(-compute.dt / compute.tau);
		white_balance_state[int2(0, 0)] = float4(prev.z > 0.5 ? lerp(prev.xy, xy, k) : xy, 1.0, 1.0);
	}
]]
local white_balance_feedback_pass = {
	Name = "white_balance_feedback",
	ComputePass = true,
	IsEnabled = function()
		return exposure_model.Get("camera.white_balance") == 0
	end,
	ColorFormat = {{"r32g32b32a32_sfloat", {"white_balance", "rgba"}}},
	FramebufferSize = {x = 1, y = 1},
	FramebufferCount = 1,
	LocalSize = {x = 16, y = 16, z = 1},
	StorageImages = {
		{
			Name = "white_balance_state",
			Format = "rgba32f",
			GetTexture = get_white_balance_texture,
			DstStage = "compute",
		},
	},
	SampledImages = {
		{
			Name = "source_tex",
			GetTexture = function()
				-- the light in the scene, before anything the look does to it
				return render3d.GetSceneColor("blit")
			end,
		},
	},
	Block = {
		{"dt", "float"},
		{"tau", "float"},
	},
	Write = function(self, block)
		block.dt = math.clamp(system.GetUnscaledFrameTime(), 0, 0.1)
		block.tau = exposure_model.camera.tau_darken
		return block
	end,
	Shader = white_balance_feedback_shader,
}
local r = {}
local before_chain = {exposure_feedback_pass, white_balance_feedback_pass}
local run_by_steps = {glare_pass}

for _, pass in ipairs(lens_flare.psf_passes) do
	before_chain[#before_chain + 1] = pass
end

for _, pass in ipairs(lens_flare.bloom_passes) do
	before_chain[#before_chain + 1] = pass
end

for _, list_of_passes in ipairs{
	bloom.passes,
	lens_flare.passes,
	import("goluwa/render3d/post/starburst.lua"),
	afterimage.passes,
	import("goluwa/render3d/post/local_adaptation_pipelines.lua"),
	import("goluwa/render3d/post/dof_pass.lua"),
	import("goluwa/render3d/post/motion_blur_pass.lua"),
} do
	for _, pass in ipairs(list_of_passes) do
		run_by_steps[#run_by_steps + 1] = pass
	end
end

for _, pass in ipairs(run_by_steps) do
	pass.DrawInPrerender = false
end

-- exposure, white balance and the lens's textures, which the chain's steps read, then the chain's pre steps
for _, pass in ipairs(before_chain) do
	r[#r + 1] = pass
end

r[#r + 1] = {
	Name = "look_pre",
	ComputePass = true,
	PreRender = function()
		look.Update()
	end,
	OnDraw = function(self, cmd)
		look.Draw(cmd, "pre")
	end,
}

-- the effects' own passes, drawn by the step that uses them (filters/renderer.lua)
for _, pass in ipairs(run_by_steps) do
	r[#r + 1] = pass
end

for _, pass in ipairs{
	{
		Name = "blit_compute",
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		StorageBuffers = {{binding_index = 19}},
		OnPreDraw = function(self, cmd, frame, desc)
			local waveform = scopes.GetWaveformBuffer(cmd)
			self:UpdateDescriptorSet("storage_buffer", desc, 19, 0, waveform, waveform:GetSize())
		end,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "color",
				DstStage = {"compute", "fragment"},
			},
		},
		SampledImages = {
			{
				Name = "source_tex",
				GetTexture = get_scene_source_texture,
			},
			{
				Name = "exposure_tex",
				GetTexture = get_exposure_feedback_texture,
			},
			{
				Name = "prev_exposure_tex",
				GetTexture = get_previous_exposure_texture,
			},
			{
				Name = "blue_noise_tex",
				GetTexture = function()
					return assets.GetTexture("textures/render/blue_noise.lua")
				end,
			},
			{
				Name = "grade_lut_3d_tex",
				GetTexture = function()
					local entry = grade.GetLut(engine.tonemap:Get("lut"))
					return entry and entry.texture_3d
				end,
			},
			{
				Name = "grade_lut_1d_tex",
				GetTexture = function()
					local entry = grade.GetLut(engine.tonemap:Get("lut"))
					return entry and entry.texture_1d
				end,
			},
		},
		Block = {
			{"has_source_tex", "int"},
			{"frame", "int"},
			{"requires_manual_gamma", "int"},
			{"output_mode", "int"},
			{"hdr_paper_white", "float"},
			{"hdr_white", "float"},
			{"viewer_adaptation", "float"},
			{"hdr_peak", "float"},
			{"dither_steps", "float"},
			{"has_exposure_tex", "int"},
			{"tonemapper", "int"},
			{"test_chart", "int"},
			{"debug_passthrough", "int"},
			exposure_model.camera_block,
			grade.lut_block,
			scopes.block,
		},
		Write = function(self, block)
			block.has_source_tex = get_scene_source_texture() and 1 or 0
			block.frame = system.GetFrameNumber()
			block.has_exposure_tex = get_exposure_feedback_texture() and 1 or 0
			block.requires_manual_gamma = render.target:RequiresManualGamma() and 1 or 0
			block.output_mode = render.target:GetColorSpace() == "extended_srgb_linear_ext" and
				1 or
				render.target:GetColorSpace() == "hdr10_st2084_ext" and
				2 or
				0
			block.hdr_paper_white = hdr_paper_white:Get()
			block.hdr_white = hdr_output.GetWhiteNits()
			block.viewer_adaptation = exposure_model.Get("eye.viewer_adaptation")
			block.hdr_peak = hdr_peak:Get()
			local bits = render.target:GetColorBits()

			if bits >= 16 then bits = render.target:IsHDR() and 10 or 8 end

			block.dither_steps = dither:Get() and 2 ^ bits - 1 or 0
			block.tonemapper = render3d.GetTonemapperIndex()
			block.test_chart = chart_enabled:Get() and 1 or 0
			block.debug_passthrough = post_source.GetDebugTexture() and 1 or 0
			exposure_model.WriteCameraBlock(block)
			grade.WriteLutBlock(
				block,
				engine.tonemap:Get("lut"),
				engine.tonemap:Get("lut_strength"),
				engine.tonemap:Get("lut_space")
			)
			scopes.WriteBlock(block)

			if block.debug_passthrough == 1 then block.lut_mode = 0 end

			return block
		end,
		Shader = compute_shader,
	},
	scopes.resolve_pass,
	{
		Name = "blit",
		RasterizationSamples = function()
			return render.target.samples
		end,
		OnPreDraw = function(self)
			self._cached_blit_source_tex = -1

			for _, pipeline in ipairs(render3d.pipelines_i) do
				local texture = pipeline.present_texture and pipeline.present_texture()

				if texture then
					self._cached_blit_source_tex = self:GetTextureIndex(texture)
					return
				end
			end

			if not render3d.pipelines.blit_compute then return end

			local framebuffer = render3d.pipelines.blit_compute:GetFramebuffer()

			if not framebuffer then return end

			local texture = framebuffer:GetAttachment("color")

			if not texture then return end

			self._cached_blit_source_tex = self:GetTextureIndex(texture)
		end,
		OnDraw = function(self, cmd)
			local rect = render3d.GetPresentRect()

			if rect then
				cmd:SetViewport(rect.x, rect.y, rect.w, rect.h, 0, 1)
				cmd:SetScissor(rect.x, rect.y, rect.w, rect.h)
			end

			self:UploadConstants()
			cmd:Draw(3, 1, 0, 0)

			if rect then
				local size = render.GetRenderImageSize()
				cmd:SetViewport(0, 0, size.x, size.y, 0, 1)
				cmd:SetScissor(0, 0, size.x, size.y)
			end
		end,
		Fragment = {
			PushConstants = {
				{
					Name = "blit_present",
					Block = {
						{"source_tex", "int"},
					},
					Write = function(self, block)
						block.source_tex = self._cached_blit_source_tex or -1
						return block
					end,
				},
			},
			Shader = [[
				[vk::location(0)] out float4 frag_color;

				void main() {
					if (blit_present.source_tex == -1) {
						frag_color = float4(1.0, 0.0, 1.0, 1.0);
						return;
					}

					frag_color = sample_texture(TEXTURE(blit_present.source_tex), in_uv);
				}
			]],
		},
	},
	{
		Name = "blit_scene",
		Fallback = true,
		DrawInPrerender = false,
		RasterizationSamples = function()
			return render.target.samples
		end,
		OnPreDraw = function(self)
			self._scene_tex = self:GetTextureIndex(post_source.GetDebugTexture() or render3d.GetSceneColor("blit"))
		end,
		Fragment = {
			PushConstants = {
				{
					Name = "blit_present",
					Block = {
						{"source_tex", "int"},
						{"scale", "float"},
					},
					Write = function(self, block)
						block.source_tex = self._scene_tex
						block.scale = 1 / post_source.UNEXPOSED_SDR_WHITE
						return block
					end,
				},
			},
			Shader = [[
				[vk::location(0)] out float4 frag_color;

				void main() {
					frag_color = float4(sample_texture(TEXTURE(blit_present.source_tex), in_uv).rgb * blit_present.scale, 1.0);
				}
			]],
		},
	},
} do
	r[#r + 1] = pass
end

return RenderPass.RegisterPass{
	Name = "blit",
	Group = "post processing",
	After = {"effects_post", "mirage_shimmer", "screen_fields", "corruption"},
	Pipelines = r,
}
