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
local local_adaptation = import("goluwa/render3d/post/local_adaptation.lua")
local scopes = import("goluwa/render3d/post/scopes.lua")
local afterimage = import("goluwa/render3d/post/afterimage.lua")
local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local lens = import("goluwa/render3d/post/lens.lua")
local bloom = import("goluwa/render3d/post/bloom.lua")
local blur = import("goluwa/render/blur.lua")
local assets = import("goluwa/assets.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local hdr_output = import("goluwa/render/hdr_output.lua")
local LOG_EXPOSURE_AT_EV0 = exposure_model.LOG_EXPOSURE_AT_EV0
pvars.StartGroup("Post", "Camera effects", {store = false})
local grain_enabled = pvars.Setup2{
	key = "r_grain",
	default = false,
	help = "film grain that grows with the ISO the camera would pick for the exposure",
}
pvars.EndGroup()
pvars.StartGroup("Post", "Eye effects", {store = false})
local eye_noise = pvars.Setup2{
	key = "r_eye_noise",
	default = 0.25,
	min = 0,
	max = 8,
	help = "in eye mode the retina's own noise, the grain of a dark adapted eye: a floor of grey grain even in black plus photon noise that grows with the brightness shown, fading out as the eye adapts to brighter light (gone above a few cd/m2). It is relative to the picture shown, not the scene's absolute luminance, so it is seen. it is tinted purple, as the dark adapted eye sees it. 0 is off, 0.25 the default, 1 is a clear grain (about 2 of 255 frame to frame in a dark scene), 8 is heavy",
}
local eye_defocus = pvars.Setup2{
	key = "r_eye_chromatic_defocus",
	default = true,
	help = "in eye mode the eye focuses green, so red and blue are slightly out of focus by the pupil's size, which blurs saturated lights at night",
}
pvars.EndGroup()
pvars.StartGroup("Post", "Display", {store = false})
local tonemapper = pvars.Setup2{
	key = "r_tonemapper",
	default = "neutral",
	enums = tonemappers.names,
	help = "the curve that maps the exposed scene to the display. neutral keeps the exposed colour as it is and only rolls the highlights off to the display's peak, the others are looks. slog3 and logc encode the scene like that camera (curve and wide gamut) and hand it to the look up table (r_grade_lut) as the display transform; without a table the encoded image itself is shown, the flat grey look of log footage. On HDR outputs that image is placed at paper white, with no highlights above it",
}
local chart_enabled = pvars.Setup2{
	key = "r_test_chart",
	default = false,
	help = "replace the scene with a reference chart (a 24 patch colour chart, a grey ramp in stops around 18% grey and saturated hues) as exact scene values, before the tonemapper, to judge tonemappers, encoders and tables",
}

function render3d.GetTonemapperIndex()
	return tonemappers.indices[tonemapper:Get()]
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
	return post_source.GetDebugTexture() or render3d.GetSceneColor("blit")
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
local WHITE_BALANCE_GLSL = [[

	float2 illuminant_xy(float t) {
		t = clamp(t, 2000.0, 25000.0);
		float x;
		float y;

		if (t < 4000.0) {
			x = -0.2661239e9 / (t * t * t) - 0.2343589e6 / (t * t) + 0.8776956e3 / t + 0.179910;
			y = t < 2222.0 ?
				-1.1063814 * x * x * x - 1.34811020 * x * x + 2.18555832 * x - 0.20219683 :
				-0.9549476 * x * x * x - 1.37418593 * x * x + 2.09137015 * x - 0.16748867;
		} else {
			x = t < 7000.0 ?
				-4.6070e9 / (t * t * t) + 2.9678e6 / (t * t) + 0.09911e3 / t + 0.244063 :
				-2.0064e9 / (t * t * t) + 1.9018e6 / (t * t) + 0.24748e3 / t + 0.237040;
			y = -3.0 * x * x + 2.87 * x - 0.275;
		}

		return float2(x, y);
	}

	static const float3x3 SRGB_TO_XYZ = float3x3(
		0.4124564, 0.2126729, 0.0193339,
		0.3575761, 0.7151522, 0.1191920,
		0.1804375, 0.0721750, 0.9503041
	);
	static const float3x3 XYZ_TO_SRGB = float3x3(
		3.2404542, -0.9692660, 0.0556434,
		-1.5371385, 1.8760108, -0.2040259,
		-0.4985314, 0.0415560, 1.0572252
	);

	float3x3 white_balance_matrix(float2 xy) {
		const float3x3 bradford = float3x3(
			0.8951, -0.7502, 0.0389,
			0.2664, 1.7135, -0.0685,
			-0.1614, 0.0367, 1.0296
		);
		const float3x3 bradford_inverse = float3x3(
			0.9869929, 0.4323053, -0.0085287,
			-0.1470543, 0.5183603, 0.0400428,
			0.1599627, 0.0492912, 0.9684867
		);
		float3 source = mul(float3(xy.x / xy.y, 1.0, (1.0 - xy.x - xy.y) / xy.y), bradford);
		float3 target = mul(float3(0.95047, 1.0, 1.08883), bradford);
		float3 gain = target / source;
		float3x3 adapt = mul(bradford, mul(float3x3(gain.x, 0.0, 0.0, 0.0, gain.y, 0.0, 0.0, 0.0, gain.z), bradford_inverse));
		return mul(SRGB_TO_XYZ, mul(adapt, XYZ_TO_SRGB));
	}

	float2 rgb_to_xy(float3 rgb) {
		float3 xyz = mul(rgb, SRGB_TO_XYZ);
		return xyz.xy / max(xyz.x + xyz.y + xyz.z, 1e-6);
	}
]]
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

		if (!(prev.r > 0.0) || compute.snap != 0) prev.b = metered_ev;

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
		float adapted_k = 1.0 - exp(-compute.dt / (metered_ev < prev.b ? compute.tau_darken : compute.tau_brighten));
		out_exposure[int2(0, 0)] = float4(exp2(log_prev + (log_target - log_prev) * k), metered_ev, prev.b + (metered_ev - prev.b) * adapted_k, prev.a + (lift - prev.a) * adapted_k);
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
		strength[channel] = totals and math.min(totals[channel + 1] * render3d.bloom_strength:Get(), 1) or 0
	end
end

local glare_pass

local function get_star_texture()
	if not render3d.IsStarburstEnabled() then return nil end

	local pipeline = render3d.pipelines.starburst

	if not pipeline or not pipeline.framebuffers then return nil end

	return pipeline:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("starburst")
end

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
		{Name = "star_tex", GetTexture = get_star_texture},
		{Name = "ghost_tex", GetTexture = lens_flare.GetGhostTexture},
		{Name = "traced_ghost_tex", GetTexture = lens_flare.GetTracedGhostTexture},
		{Name = "lens_bloom_tex", GetTexture = lens_flare.GetBloomWeightsTexture},
	},
	Block = {
		{"bloom_strength", "vec4"},
		{"bloom_exact", "vec2"},
		{"has_star", "int"},
		{"has_ghosts", "int"},
		{"has_traced_ghosts", "int"},
		{"lens_bloom", "int"},
		{"bloom_scale", "float"},
		{"floor", "float"},
	},
	Write = function(self, block)
		write_bloom_strength(block.bloom_strength)
		block.bloom_exact[0], block.bloom_exact[1] = render3d.GetBloomGlowExact()
		block.floor = render3d.GetBloomFloor()
		block.has_star = get_star_texture() and 1 or 0
		block.has_ghosts = lens_flare.GetGhostTexture() and 1 or 0
		block.has_traced_ghosts = lens_flare.GetTracedGhostTexture() and 1 or 0
		block.lens_bloom = lens_flare.GetBloomWeightsTexture() and 1 or 0
		block.bloom_scale = render3d.bloom_strength:Get()
		return block
	end,
	Shader = [[
																	]] .. blur.GetEdgeDefine("mirror") .. blur.GLSL .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. [[
		void main() {
			int2 pos = get_screen_pos();
			int2 size = image_size(out_glare);

			if (!is_screen_pos_in_bounds(pos, size)) return;

			float2 uv = get_screen_uv(pos, size);
			float exposure = sample_texture(exposure_tex, float2(0.5)).r / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);
			float3 strength = compute.lens_bloom != 0 ? min(fetch_texel(lens_bloom_tex, int2(0, 0), 0).rgb * compute.bloom_scale, float3(1.0)) : compute.bloom_strength.rgb;
			float3 glare = blur_read_bspline(bloom_tex, 0.0, uv * compute.bloom_exact - 0.5, compute.bloom_exact).rgb * strength * exposure;

			if (compute.floor > 0.0) glare *= glare / (glare + compute.floor);

			if (compute.has_star != 0) glare += sample_texture(star_tex, edge_clamp_uv(uv, texture_size(star_tex, 0))).rgb * exposure;

			if (compute.has_ghosts != 0) glare += sample_texture(ghost_tex, edge_clamp_uv(uv, texture_size(ghost_tex, 0))).rgb * exposure;

			if (compute.has_traced_ghosts != 0) glare += sample_texture(traced_ghost_tex, edge_clamp_uv(uv, texture_size(traced_ghost_tex, 0))).rgb * exposure;

			out_glare[pos] = float4(glare, 1.0);
		}
	]],
}

local function get_glare_texture()
	return render3d.pipelines.glare:GetFramebuffer():GetAttachment("glare")
end

local compute_shader = [[
															static const float LENS_WARP_ENTRIES = ]] .. lens.WARP_ENTRIES .. [[.0;
	static const float2 LENS_VIGNETTE_SIZE = float2(]] .. lens.VIGNETTE_FIELDS .. [[.0, ]] .. lens.VIGNETTE_APERTURES .. [[.0);
	]] .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. glsl_common.GetBlueNoiseGLSL() .. compute_helpers.GetColorHelpersGLSL() .. grade.GetGLSL("compute", true, true, 18) .. scopes.GetGLSL("compute", 19) .. test_chart.GetGLSL() .. afterimage.GetApplyGLSL() .. WHITE_BALANCE_GLSL .. local_adaptation.GetApplyGLSL("compute") .. [[

	static float effective_paper_white;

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

	// a video camera's narrow range: each channel rolls into a hard ceiling on its own, and what gets near it loses its
	// color, so a sky brighter than what the exposure is set for turns white
	float3 camera_response(float3 exposed, float saturation) {
		const float knee = 0.55;
		float3 x = max(exposed, float3(0.0));
		float3 shoulder = knee + (1.0 - knee) * (1.0 - exp(-(x - knee) / (1.0 - knee)));
		float3 developed = saturate(select(x > knee, shoulder * 1.04, x));
		float peak = max(x.r, max(x.g, x.b));
		float grey = dot(developed, float3(0.2126, 0.7152, 0.0722));
		float kept = saturation * (1.0 - smoothstep(0.55, 1.5, peak));

		return saturate(lerp(float3(grey), developed, kept));
	}

	]] .. ROD_RESPONSE_GLSL .. render3d.bloom_threshold_glsl .. [[

	]] .. exposure_model.GetCameraSettingsGLSL("compute") .. lens.GetGLSL("lens_data") .. [[

	uint pcg_hash(uint v) {
		uint state = v * 747796405u + 2891336453u;
		uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
		return (word >> 22u) ^ word;
	}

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
		float2 glare_uv = uv;
		float lens_field = length((uv - 0.5) * float2(size)) / (0.5 * length(float2(size)));
		float4 scene;

		if (compute.debug_passthrough == 0 && lens_data.lens_warp != 0) {
			float3 ratio = sample_texture(lens_warp_tex, float2((lens_field * (LENS_WARP_ENTRIES - 1.0) + 0.5) / LENS_WARP_ENTRIES, 0.5)).rgb;

			ratio *= exp2((lens_data.lens_distortion - 1.0) * log2(ratio.g));

			ratio = ratio.g * exp2(lens_data.lens_lateral_color * log2(ratio / ratio.g));

			glare_uv = 0.5 + (uv - 0.5) * ratio.g;
			scene = sample_texture(source_tex, glare_uv);
			scene.r = sample_texture(source_tex, 0.5 + (uv - 0.5) * ratio.r).r;
			scene.b = sample_texture(source_tex, 0.5 + (uv - 0.5) * ratio.b).b;
		} else {
			scene = sample_texture(source_tex, uv);
		}

		float vignette = 1.0;

		if (compute.debug_passthrough == 0 && lens_data.lens_vignette != 0 && compute.has_exposure_tex != 0) {
			float n = lens_aperture(camera_settings(sample_texture(exposure_tex, float2(0.5)).r).y);
			float aperture = clamp(log2(n / lens_data.lens_aperture_min) / log2(LENS_APERTURE_MAX / lens_data.lens_aperture_min), 0.0, 1.0);
			float ideal_field = length((glare_uv - 0.5) * float2(size)) / (0.5 * length(float2(size)));
			vignette = sample_texture(lens_vignette_tex, (float2(min(ideal_field, 1.0), aperture) * (LENS_VIGNETTE_SIZE - 1.0) + 0.5) / LENS_VIGNETTE_SIZE).r;
			vignette *= sample_texture(lens_warp_tex, float2((min(lens_field, 1.0) * (LENS_WARP_ENTRIES - 1.0) + 0.5) / LENS_WARP_ENTRIES, 0.5)).a;
		}

		float3 col = scene.rgb * vignette;
		float glare_keep = compute.has_fields != 0 ? scene.a : 1.0;

		if (compute.debug_passthrough == 0 && compute.eye_defocus != 0 && compute.has_exposure_tex != 0) {
			float pupil_mm = 4.9 - 3.0 * tanh(0.4 * (log((exp2(sample_texture(exposure_tex, float2(0.5)).b - 3.0))) * 0.4342945 + 1.0));
			float2 radius = 0.5 * pupil_mm * 1e-3 * float2(0.35, 0.9) * (180.0 / 3.14159265) * compute.pixels_per_degree;
			float2 texel = 1.0 / float2(texture_size(source_tex, 0));
			float2 sum = float2(col.r, col.b);
			float angle_offset = 6.2831853 * frac(52.9829189 * frac(dot(float2(pos), float2(0.06711056, 0.00583715))));

			if (max(radius.x, radius.y) > 0.3) {
				for (int i = 0; i < 8; i++) {
					float f = (float(i) + 0.5) / 8.0;
					float angle = 2.39996323 * float(i) + angle_offset;
					float2 offset = float2(cos(angle), sin(angle)) * sqrt(f) * texel;
					sum += float2(
						sample_texture(source_tex, clamp(uv + offset * radius.x, 0.5 * texel, 1.0 - 0.5 * texel)).r,
						sample_texture(source_tex, clamp(uv + offset * radius.y, 0.5 * texel, 1.0 - 0.5 * texel)).b
					);
				}

				col.r = sum.x / 9.0;
				col.b = sum.y / 9.0;
			}
		}

		if (compute.debug_passthrough == 0 && compute.white_balance_on != 0) {
			float2 illuminant = float2(0.3127, 0.3290);

			if (compute.white_balance > 0.0) {
				illuminant = illuminant_xy(compute.white_balance);
				illuminant.y += compute.white_balance_tint * 0.02;
			} else {
				float4 estimate = sample_texture(white_balance_tex, float2(0.5));

				if (estimate.z > 0.5) illuminant = estimate.xy;
			}

			col = max(mul(col, white_balance_matrix(illuminant)), float3(0.0));
		}
		float exposure = compute.has_exposure_tex != 0 ? sample_texture(exposure_tex, float2(0.5)).r : exp2(]] .. LOG_EXPOSURE_AT_EV0 .. [[ - 10.0);
		float pre_exposure = pre_exposure_from_exposure(compute.has_exposure_tex != 0 ? sample_texture(prev_exposure_tex, float2(0.5)).r : 0.0);
		exposure /= pre_exposure;

		float adapted_ev = compute.has_exposure_tex != 0 ? sample_texture(exposure_tex, float2(0.5)).b : 10.0;
		float display_scale = pow(min(exp2(adapted_ev - 3.0) / 64.0, 1.0), compute.viewer_adaptation);
		effective_paper_white = compute.hdr_paper_white * display_scale;
		float pixel_log10 = log(max(luminance(col) / pre_exposure, 1e-9)) * 0.4342945;
		float cones = smoothstep(compute.night_vision_log10_threshold - 1.5, compute.night_vision_log10_threshold + 1.5, max((adapted_ev - 3.0) * 0.30103, pixel_log10));

		if (compute.debug_passthrough == 0 && compute.has_bloom_tex != 0) {
			float3 bloomed = scene.rgb * vignette * bloom_threshold_weight(scene.rgb, exposure, compute.bloom_threshold);
			float3 bloom_share = lens_data.lens_bloom != 0 ? min(fetch_texel(lens_bloom_tex, int2(0, 0), 0).rgb * lens_data.bloom_scale, float3(1.0)) : compute.bloom_strength.rgb;
			col = max(col - bloom_share * bloomed + sample_texture(glare_tex, glare_uv).rgb * glare_keep / exposure, float3(0.0));
		}

		if (compute.debug_passthrough == 0 && compute.local_adaptation != 0) col = apply_local_adaptation(col, uv, exposure);

		if (compute.debug_passthrough == 0 && compute.has_afterimage != 0) col = apply_afterimage(col, texture_catmull_rom(afterimage_tex, uv).rgb, texture_catmull_rom(afterimage_bleach_tex, uv).rgb, texture_catmull_rom(afterimage_source_tex, uv), exposure, compute.afterimage_intensity);

		if (compute.debug_passthrough == 0) col = lerp(col, float3(dot(max(col, float3(0.0)), ROD_RESPONSE)), (1.0 - cones) * compute.night_vision);

		if (compute.debug_passthrough == 0 && compute.eye_noise > 0.0) {
			float shown = max(luminance(col) * exposure, 0.0);
			float dark_adapted = 1.0 - smoothstep(-2.0, 0.5, (adapted_ev - 3.0) * 0.30103);
			uint h = pcg_hash(uint(pos.x / 2) + pcg_hash(uint(pos.y / 2) + pcg_hash(uint(compute.frame) + 7919u)));
			float noise = float(h & 0xffffu) / 65535.0 + float(h >> 16) / 65535.0 - 1.0;
			float deviation = compute.eye_noise * dark_adapted * (0.0025 + 0.015 * sqrt(shown));
			col = max(col + float3(0.75, 0.35, 1.0) * (noise * deviation / max(exposure * display_scale, 1e-6)), float3(0.0));
		}

		if (compute.debug_passthrough == 0 && compute.grain != 0 && compute.has_exposure_tex != 0) {
			float iso = camera_settings(sample_texture(exposure_tex, float2(0.5)).r).x;
			uint h = pcg_hash(uint(pos.x) + pcg_hash(uint(pos.y) + pcg_hash(uint(compute.frame))));
			float grain = float(h & 0xffffu) / 65535.0 + float(h >> 16) / 65535.0 - 1.0;
			col *= 1.0 + 0.006 * sqrt(max(iso / 100.0 - 1.0, 0.0)) * grain;
		}

		if (compute.debug_passthrough == 0 && compute.has_exposure_tex != 0) {
			float lift = sample_texture(exposure_tex, float2(0.5)).a;
			float shown = max(luminance(col) * exposure, 0.0);
			col *= lift * (1.0 + shown) / (1.0 + lift * shown);
		}

		if (compute.test_chart != 0) col = test_chart(uv) / exposure;

		if (compute.output_mode == 0) {
			if (compute.debug_passthrough != 0) {
				col = clamp(col, 0.0, 1.0);
			} else if (compute.camera_on != 0) {
				col = grade_display(camera_response(col * exposure * compute.camera_gain, compute.camera_saturation)) * display_scale;
			} else if (compute.tonemapper >= 5) {
				float3 exposed = col * exposure;
				col = grade_display_log(clamp(log_encode(exposed, compute.tonemapper), 0.0, 1.0), clamp(tonemap(exposed, 4), 0.0, 1.0)) * display_scale;
			} else {
				col = grade_display(clamp(tonemap(col * exposure, compute.tonemapper), 0.0, 1.0)) * display_scale;
			}

			scope_waveform(LinearToSRGB(max(col, float3(0.0))), pos, size);
			col = SRGBToLinear(dither(LinearToSRGB(col), blue_noise(pos), compute.dither_steps));

			if (compute.requires_manual_gamma == 1) col = LinearToSRGB(col);
		} else {
			float3 nits;

			if (compute.debug_passthrough != 0) {
				nits = clamp(col, 0.0, 1.0) * compute.hdr_paper_white;
			} else if (compute.camera_on != 0) {
				nits = grade_display(camera_response(col * exposure * compute.camera_gain, compute.camera_saturation)) * effective_paper_white;
			} else if (compute.tonemapper >= 5) {
				float3 exposed = col * exposure;
				nits = grade_display_log(clamp(log_encode(exposed, compute.tonemapper), 0.0, 1.0), clamp(tonemap(exposed, 4), 0.0, 1.0)) * effective_paper_white;
			} else {
				nits = grade_display_hdr(tonemap_hdr(col * exposure, compute.hdr_peak / effective_paper_white, compute.tonemapper)) * effective_paper_white;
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
		return not exposure_model.IsEye() and exposure_model.Get("camera.white_balance") == 0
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
local r = {
	exposure_feedback_pass,
	white_balance_feedback_pass,
}

for _, pass in ipairs(lens_flare.psf_passes) do
	r[#r + 1] = pass
end

for _, pass in ipairs(lens_flare.bloom_passes) do
	r[#r + 1] = pass
end

for _, pass in ipairs(bloom.passes) do
	r[#r + 1] = pass
end

for _, pass in ipairs(lens_flare.passes) do
	r[#r + 1] = pass
end

for _, pass in ipairs(import("goluwa/render3d/post/starburst.lua")) do
	r[#r + 1] = pass
end

r[#r + 1] = glare_pass

for _, pass in ipairs(afterimage.passes) do
	r[#r + 1] = pass
end

for _, pass in ipairs(import("goluwa/render3d/post/local_adaptation_pipelines.lua")) do
	r[#r + 1] = pass
end

for _, pass in ipairs{
	{
		Name = "blit_compute",
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		StorageBuffers = {{binding_index = 18}, {binding_index = 19}},
		OnPreDraw = function(self, cmd, frame, desc)
			local buffer = grade.GetHistogramBuffer()
			self:UpdateDescriptorSet("storage_buffer", desc, 18, 0, buffer, buffer:GetSize())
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
				Name = "glare_tex",
				GetTexture = get_glare_texture,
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
			{Name = "white_balance_tex", GetTexture = get_white_balance_texture},
			{
				Name = "afterimage_tex",
				GetTexture = function()
					return afterimage.GetTexture(1)
				end,
			},
			{
				Name = "afterimage_bleach_tex",
				GetTexture = function()
					return afterimage.GetTexture(2)
				end,
			},
			{
				Name = "afterimage_source_tex",
				GetTexture = function()
					return afterimage.GetTexture(3)
				end,
			},
			{Name = "grade_lut_3d_tex", GetTexture = grade.GetLutTexture3D},
			{Name = "grade_lut_1d_tex", GetTexture = grade.GetLutTexture1D},
			{
				Name = "lens_warp_tex",
				GetTexture = function()
					local built = lens_flare.GetLens()
					return built and lens_flare.GetTextures(built).warp
				end,
			},
			{
				Name = "lens_vignette_tex",
				GetTexture = function()
					local built = lens_flare.GetLens()
					return built and lens_flare.GetTextures(built).vignette
				end,
			},
			{Name = "lens_bloom_tex", GetTexture = lens_flare.GetBloomWeightsTexture},
			{Name = "grade_curve_tex", GetTexture = grade.GetCurveTexture},
			{
				Name = "local_grid_tex",
				GetTexture = function()
					local pipeline = render3d.pipelines.local_adaptation_blur
					return pipeline and
						pipeline.framebuffers and
						pipeline:GetFramebuffer():GetAttachment("grid") or
						nil
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "lens_data",
				Block = {
					lens.block,
					{"lens_warp", "int"},
					{"lens_distortion", "float"},
					{"lens_lateral_color", "float"},
					{"lens_vignette", "int"},
					{"lens_bloom", "int"},
					{"bloom_scale", "float"},
				},
				Write = function(self, block)
					local built = lens_flare.GetLens()

					if built then lens_flare.WriteLensBlock(self, block, built) end

					block.lens_distortion = built and lens.Get("lens.distortion") or 0
					block.lens_lateral_color = built and lens.Get("lens.lateral_color") or 0
					block.lens_warp = built and
						(
							block.lens_distortion ~= 0 or
							block.lens_lateral_color ~= 0
						)
						and
						1 or
						0
					block.lens_vignette = built and lens.Get("lens.vignetting") and 1 or 0
					block.lens_bloom = lens_flare.GetBloomWeightsTexture() and 1 or 0
					block.bloom_scale = render3d.bloom_strength:Get()
					return block
				end,
			},
		},
		Block = {
			{"has_source_tex", "int"},
			{"has_fields", "int"},
			{"has_afterimage", "int"},
			{"afterimage_intensity", "float"},
			{"frame", "int"},
			{"has_bloom_tex", "int"},
			{"requires_manual_gamma", "int"},
			{"output_mode", "int"},
			{"hdr_paper_white", "float"},
			{"hdr_white", "float"},
			{"viewer_adaptation", "float"},
			{"hdr_peak", "float"},
			{"dither_steps", "float"},
			{"camera_on", "int"},
			{"camera_gain", "float"},
			{"camera_saturation", "float"},
			{"has_exposure_tex", "int"},
			{"tonemapper", "int"},
			{"test_chart", "int"},
			{"bloom_strength", "vec4"},
			{"bloom_threshold", "float"},
			{"night_vision", "float"},
			{"night_vision_log10_threshold", "float"},
			{"debug_passthrough", "int"},
			{"white_balance_on", "int"},
			{"white_balance", "float"},
			{"white_balance_tint", "float"},
			{"grain", "int"},
			{"eye_noise", "float"},
			{"eye_defocus", "int"},
			{"pixels_per_degree", "float"},
			exposure_model.camera_block,
			local_adaptation.block,
			grade.block,
			scopes.block,
		},
		Write = function(self, block)
			block.has_source_tex = get_scene_source_texture() and 1 or 0
			block.has_fields = post_source.GetScreenFieldsTexture() and 1 or 0
			block.has_afterimage = afterimage.GetTexture(1) and 1 or 0
			block.afterimage_intensity = exposure_model.Get("eye.afterimage_intensity")
			block.frame = system.GetFrameNumber()
			block.has_bloom_tex = bloom.IsActive() and 1 or 0
			block.has_exposure_tex = get_exposure_feedback_texture() and 1 or 0
			block.requires_manual_gamma = render.target:RequiresManualGamma() and 1 or 0
			block.output_mode = render.target:GetColorSpace() == "extended_srgb_linear_ext" and
				1 or
				render.target:GetColorSpace() == "hdr10_st2084_ext" and
				2 or
				0
			block.hdr_paper_white = hdr_paper_white:Get()
			block.hdr_white = hdr_output.GetWhiteNits()
			block.viewer_adaptation = exposure_model.IsEye() and exposure_model.Get("eye.viewer_adaptation") or 0
			block.hdr_peak = hdr_peak:Get()
			local bits = render.target:GetColorBits()

			if bits >= 16 then bits = render.target:IsHDR() and 10 or 8 end

			block.dither_steps = dither:Get() and 2 ^ bits - 1 or 0
			block.tonemapper = render3d.GetTonemapperIndex()
			block.test_chart = chart_enabled:Get() and 1 or 0
			local camera_stops, camera_saturation = filters.GetCamera()
			block.camera_on = camera_stops and 1 or 0
			block.camera_gain = 2 ^ (camera_stops or 0)
			block.camera_saturation = camera_saturation or 1
			write_bloom_strength(block.bloom_strength)
			block.bloom_threshold = render3d.GetBloomThreshold()
			block.night_vision = exposure_model.IsEye() and exposure_model.Get("eye.night_vision") and 1 or 0
			block.night_vision_log10_threshold = math.log(exposure_model.Get("eye.night_vision_threshold")) / math.log(10)
			block.debug_passthrough = post_source.GetDebugTexture() and 1 or 0
			block.white_balance_on = not exposure_model.IsEye() and 1 or 0
			block.white_balance = exposure_model.Get("camera.white_balance")
			block.white_balance_tint = exposure_model.Get("camera.white_balance_tint")
			block.grain = grain_enabled:Get() and 1 or 0
			block.eye_noise = exposure_model.IsEye() and eye_noise:Get() or 0
			block.eye_defocus = exposure_model.IsEye() and eye_defocus:Get() and 1 or 0
			block.pixels_per_degree = exposure_model.GetPixelsPerDegree(render.GetRenderImageSize().y)
			exposure_model.WriteCameraBlock(block)
			local pipeline = render3d.pipelines.local_adaptation_blur
			local_adaptation.WriteBlock(
				block,
				block.has_exposure_tex == 1 and
					local_adaptation.IsEnabled() and
					pipeline and
					pipeline.framebuffers ~= nil
			)
			grade.WriteBlock(block)
			scopes.WriteBlock(block)

			if block.debug_passthrough == 1 then
				block.has_bloom_tex = 0
				block.night_vision = 0
				block.white_balance_on = 0
				block.grade_on = 0
				block.local_adaptation = 0
				block.lut_mode = 0
			end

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
	Pipelines = r,
}
