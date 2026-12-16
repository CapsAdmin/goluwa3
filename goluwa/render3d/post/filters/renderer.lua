-- How the renderer's effects run as steps of the chain: Prepare draws the effect's own passes (part of the blit render
-- pass, post/blit_pass.lua) on the picture the step got, and the step's Passes put their result into it. Everything
-- is imported when it is needed, the effects' modules import the step definitions that use this file.
local renderer = {}

local function get_filters()
	return import("goluwa/render3d/post/filters.lua")
end

local function get_render3d()
	return import("goluwa/render3d/render3d.lua")
end

local function get_exposure()
	return import("goluwa/render3d/post/exposure.lua")
end

local function run(cmd, name)
	local pipeline = get_render3d().pipelines[name]

	if pipeline and (not pipeline.is_enabled or pipeline.is_enabled()) then
		pipeline:Draw(cmd)
	end
end

local function get_attachment(name, attachment)
	local pipeline = get_render3d().pipelines[name]

	if not pipeline or not pipeline.framebuffers then return nil end

	return pipeline:GetFramebuffer():GetAttachment(attachment or "color")
end

local built_frame, built_input
local lens_frame

-- the blur pyramid of the picture the step got, which bloom, starburst, ghosts and afterimages read
local function build_pyramid(cmd)
	local frame = import("goluwa/system.lua").GetFrameNumber()
	local input = get_filters().GetPassInput()

	if built_frame == frame and built_input == input then return end

	built_frame, built_input = frame, input
	run(cmd, "bloom")
end

-- the lens's sources and ghosts, once a frame
local function build_lens(cmd)
	local frame = import("goluwa/system.lua").GetFrameNumber()
	build_pyramid(cmd)

	if lens_frame == frame then return end

	lens_frame = frame

	for _, pass in ipairs(import("goluwa/render3d/post/lens_flare.lua").passes) do
		run(cmd, pass.Name)
	end
end

-- the scene's alpha says how much of the light around a lamp a pixel takes only while screen fields wrote it
local function has_fields()
	return import("goluwa/render3d/core/post_source.lua").GetScreenFieldsTexture() and
		1 or
		0
end

local function write_fields(block)
	block.has_fields = has_fields()
end

local function apply(shader)
	return {{Name = "apply", Shader = shader}}
end

-- the step's picture is what the effect's last pass made
local function result(pipeline_name)
	return {
		Prepare = function(cmd)
			run(cmd, pipeline_name)
		end,
		Textures = {
			{
				Name = "result",
				Get = function()
					return get_attachment(pipeline_name)
				end,
			},
		},
		Passes = apply[[
			float3 filter_pixel(float2 uv) {
				if (filter_data.result_tex == -1) return read_input(uv);

				float4 color = sample_texture(TEXTURE(filter_data.result_tex), uv);
				filter_alpha = color.a;
				return color.rgb;
			}
		]],
	}
end

renderer.dof = result("dof")
renderer.dof.Order = 10
renderer.motion_blur = result("motion_blur")
renderer.motion_blur.Order = 20
renderer.motion_blur.Textures[1].Get = function()
	local reference = import("goluwa/render3d/post/motion_blur_reference.lua")
	return get_attachment(reference.IsSampling() and "motion_blur_reference" or "motion_blur_soften")
end
renderer.motion_blur.Prepare = function(cmd)
	local reference = import("goluwa/render3d/post/motion_blur_reference.lua")

	if reference.IsSampling() then
		run(cmd, "motion_blur_reference")
		return
	end

	run(cmd, "motion_blur_tiles")
	run(cmd, "motion_blur_neighbors")
	run(cmd, "motion_blur")
	run(cmd, "motion_blur_soften")
	-- after the blur, which reads what the last frame left
	run(cmd, "motion_blur_history")
end
renderer.lens = {
	Order = 30,
	Textures = {
		{
			Name = "warp",
			Get = function()
				local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
				local built = lens_flare.GetLens()
				return built and lens_flare.GetTextures(built).warp
			end,
		},
		{
			Name = "vignette",
			Get = function()
				local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
				local built = lens_flare.GetLens()
				return built and lens_flare.GetTextures(built).vignette
			end,
		},
	},
	Block = function()
		local lens = import("goluwa/render3d/post/lens.lua")
		return {
			lens.block,
			{"lens_warp", "int"},
			{"lens_distortion", "float"},
			{"lens_lateral_color", "float"},
			{"lens_vignette", "int"},
			get_exposure().camera_block,
		}
	end,
	Write = function(block, params, state, pipeline)
		local lens = import("goluwa/render3d/post/lens.lua")
		local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
		local built = lens_flare.GetLens()

		if built then lens_flare.WriteLensBlock(pipeline, block, built) end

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
		get_exposure().WriteCameraBlock(block)
	end,
	Passes = apply(function()
		local lens = import("goluwa/render3d/post/lens.lua")
		return [[
			static const float LENS_WARP_ENTRIES = ]] .. lens.WARP_ENTRIES .. [[.0;
			static const float2 LENS_VIGNETTE_SIZE = float2(]] .. lens.VIGNETTE_FIELDS .. [[.0, ]] .. lens.VIGNETTE_APERTURES .. [[.0);
		]] .. get_exposure().GetCameraSettingsGLSL("filter_data") .. lens.GetGLSL("filter_data") .. [[

			float3 filter_pixel(float2 uv) {
				float2 size = filter_data.input_size;
				float lens_field = length((uv - 0.5) * size) / (0.5 * length(size));
				float2 center_uv = uv;
				float4 color;

				if (filter_data.lens_warp != 0) {
					float3 ratio = sample_texture(TEXTURE(filter_data.warp_tex), float2((lens_field * (LENS_WARP_ENTRIES - 1.0) + 0.5) / LENS_WARP_ENTRIES, 0.5)).rgb;
					ratio *= exp2((filter_data.lens_distortion - 1.0) * log2(ratio.g));
					ratio = ratio.g * exp2(filter_data.lens_lateral_color * log2(ratio / ratio.g));
					center_uv = 0.5 + (uv - 0.5) * ratio.g;
					color = sample_texture(TEXTURE(filter_data.input_tex), center_uv);
					color.r = sample_texture(TEXTURE(filter_data.input_tex), 0.5 + (uv - 0.5) * ratio.r).r;
					color.b = sample_texture(TEXTURE(filter_data.input_tex), 0.5 + (uv - 0.5) * ratio.b).b;
				} else {
					color = sample_texture(TEXTURE(filter_data.input_tex), uv);
				}

				filter_alpha = color.a;

				if (filter_data.lens_vignette != 0 && filter_data.exposure_tex != -1) {
					float n = lens_aperture(camera_settings(sample_texture(TEXTURE(filter_data.exposure_tex), float2(0.5)).r).y);
					float aperture = clamp(log2(n / filter_data.lens_aperture_min) / log2(LENS_APERTURE_MAX / filter_data.lens_aperture_min), 0.0, 1.0);
					float ideal_field = length((center_uv - 0.5) * size) / (0.5 * length(size));
					float vignette = sample_texture(TEXTURE(filter_data.vignette_tex), (float2(min(ideal_field, 1.0), aperture) * (LENS_VIGNETTE_SIZE - 1.0) + 0.5) / LENS_VIGNETTE_SIZE).r;
					vignette *= sample_texture(TEXTURE(filter_data.warp_tex), float2((min(lens_field, 1.0) * (LENS_WARP_ENTRIES - 1.0) + 0.5) / LENS_WARP_ENTRIES, 0.5)).a;
					color.rgb *= vignette;
				}

				return color.rgb;
			}
		]]
	end),
}
renderer.chromatic_defocus = {
	Order = 40,
	Block = {{"pixels_per_degree", "float"}},
	Write = function(block)
		local size = import("goluwa/render/render.lua").GetRenderImageSize()
		block.pixels_per_degree = get_exposure().GetPixelsPerDegree(size.y)
	end,
	Passes = apply[[
		float3 filter_pixel(float2 uv) {
			float3 col = read_input(uv);
			float pupil_mm = 4.9 - 3.0 * tanh(0.4 * (log(exp2(scene_adapted_ev() - 3.0)) * 0.4342945 + 1.0));
			float2 radius = 0.5 * pupil_mm * 1e-3 * float2(0.35, 0.9) * (180.0 / 3.14159265) * filter_data.pixels_per_degree;

			if (max(radius.x, radius.y) <= 0.3) return col;

			float2 texel = 1.0 / filter_data.input_size;
			float2 sum = float2(col.r, col.b);
			float angle_offset = 6.2831853 * frac(52.9829189 * frac(dot(floor(uv * filter_data.output_size), float2(0.06711056, 0.00583715))));

			for (int i = 0; i < 8; i++) {
				float f = (float(i) + 0.5) / 8.0;
				float angle = 2.39996323 * float(i) + angle_offset;
				float2 offset = float2(cos(angle), sin(angle)) * sqrt(f) * texel;
				sum += float2(read_input(uv + offset * radius.x).r, read_input(uv + offset * radius.y).b);
			}

			col.r = sum.x / 9.0;
			col.b = sum.y / 9.0;
			return col;
		}
	]],
}
renderer.white_balance = {
	Order = 50,
	Textures = {
		{
			Name = "estimate",
			Get = function()
				return get_attachment("white_balance_feedback", "white_balance")
			end,
		},
	},
	Passes = apply(function()
		return import("goluwa/render3d/post/white_balance.lua").GLSL .. [[
			float3 filter_pixel(float2 uv) {
				float2 illuminant = float2(0.3127, 0.3290);

				if (params.white_balance > 0.0) {
					illuminant = illuminant_xy(params.white_balance);
					illuminant.y += params.white_balance_tint * 0.02;
				} else if (filter_data.estimate_tex != -1) {
					float4 estimate = sample_texture(TEXTURE(filter_data.estimate_tex), float2(0.5));

					if (estimate.z > 0.5) illuminant = estimate.xy;
				}

				return max(mul(read_input(uv), white_balance_matrix(illuminant)), float3(0.0));
			}
		]]
	end),
}

-- a bloom step's pyramid and glare are made from what its first pass wrote, the picture in linear light
local function prepare_bloom(cmd, step)
	local bloom = import("goluwa/render3d/post/bloom.lua")
	local values = step.values
	bloom.SetCurrent{
		strength = values.strength,
		threshold = values.threshold,
		floor = values.floor,
		radius = values.radius,
		display = step.stage == "post",
	}
	get_filters().SetPassInput(get_filters().GetPassTexture(step, "light"))
	-- the pyramid is this step's own, what draws after it makes its own again
	built_input = nil
	build_pyramid(cmd)
	run(cmd, "glare")
	built_input = nil
	bloom.SetCurrent(nil)
end

renderer.bloom = {
	Order = 60,
	Domain = "both",
	Repeatable = true,
	Extended = true,
	Textures = {
		{
			Name = "glare",
			Get = function()
				return get_attachment("glare", "glare")
			end,
		},
		{
			Name = "lens_bloom",
			Get = function(params)
				if params.radius > 0 then return nil end

				return import("goluwa/render3d/post/lens_flare.lua").GetBloomWeightsTexture()
			end,
		},
	},
	Block = {
		{"bloom_total", "vec4"},
		{"bloom_threshold", "float"},
		{"has_bloom", "int"},
		{"has_fields", "int"},
	},
	Write = function(block, params)
		local bloom = import("goluwa/render3d/post/bloom.lua")
		local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
		local totals = bloom.IsActive() and select(2, get_render3d().GetBloomWeights())

		for channel = 0, 2 do
			block.bloom_total[channel] = totals and math.min(totals[channel + 1] * params.strength, 1) or 0
		end

		block.bloom_threshold = lens_flare.GetLens() and 0 or params.threshold
		block.has_bloom = bloom.IsActive() and 1 or 0
		write_fields(block)
	end,
	Passes = {
		{
			Name = "light",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					return filter_data.hdr != 0 ? read_input(uv) : SRGBToLinear(read_input(uv));
				}
			]],
		},
		{
			Name = "apply",
			Prepare = prepare_bloom,
			Shader = function()
				return get_render3d().bloom_threshold_glsl .. [[
					float3 filter_pixel(float2 uv) {
						float4 scene = TEXTURE(filter_data.previous_tex).SampleLevel(uv, 0.0);
						float3 color = scene.rgb;

						if (filter_data.has_bloom != 0 && filter_data.glare_tex != -1) {
							// after the tonemapper the picture is what it is, 1 is white
							bool display = filter_data.hdr == 0;
							float exposure = display ? 1.0 : scene_exposure();
							float threshold = display ? 0.0 : filter_data.bloom_threshold;
							float keep = !display && filter_data.has_fields != 0 ? scene.a : 1.0;
							float3 bloomed = color * bloom_threshold_weight(color, exposure, threshold);
							float3 share = filter_data.lens_bloom_tex != -1 ? min(fetch_texel(TEXTURE(filter_data.lens_bloom_tex), int2(0, 0), 0).rgb * params.strength, float3(1.0)) : filter_data.bloom_total.rgb;
							color = max(color - share * bloomed + sample_texture(TEXTURE(filter_data.glare_tex), uv).rgb * keep / exposure, float3(0.0));
						}

						return filter_data.hdr != 0 ? color : LinearToSRGB(color);
					}
				]]
			end,
		},
	},
}

local function get_starburst_texture()
	local render3d = get_render3d()

	if not render3d.IsStarburstEnabled() then return nil end

	local pipeline = render3d.pipelines.starburst

	if not pipeline or not pipeline.framebuffers then return nil end

	local frame = import("goluwa/system.lua").GetFrameNumber()
	return pipeline:GetFramebuffer(frame % 2 + 1):GetAttachment("starburst")
end

local ADD_LIGHT = [[
	float glare_keep(float alpha) {
		return filter_data.has_fields != 0 ? alpha : 1.0;
	}

	float2 half_texel_clamp(float2 uv, int tex) {
		float2 half_texel = 0.5 / float2(texture_size(TEXTURE(tex), 0));
		return clamp(uv, half_texel, 1.0 - half_texel);
	}

	float3 add_light(float3 col, int tex, float2 uv, float keep) {
		if (tex == -1) return col;

		return col + sample_texture(TEXTURE(tex), half_texel_clamp(uv, tex)).rgb * keep;
	}
]]
renderer.lens_flare = {
	Order = 62,
	Block = {{"has_fields", "int"}},
	Write = write_fields,
	Prepare = function(cmd)
		build_lens(cmd)
	end,
	Textures = {
		{
			Name = "ghost",
			Get = function()
				return import("goluwa/render3d/post/lens_flare.lua").GetGhostTexture()
			end,
		},
		{
			Name = "traced_ghost",
			Get = function()
				return import("goluwa/render3d/post/lens_flare.lua").GetTracedGhostTexture()
			end,
		},
	},
	Passes = apply(
		ADD_LIGHT .. [[
		float3 filter_pixel(float2 uv) {
			float4 scene = sample_texture(TEXTURE(filter_data.input_tex), uv);
			float keep = glare_keep(scene.a);
			float3 col = add_light(scene.rgb, filter_data.ghost_tex, uv, keep);
			return add_light(col, filter_data.traced_ghost_tex, uv, keep);
		}
	]]
	),
}
renderer.star_rays = {
	Order = 64,
	Block = {{"has_fields", "int"}},
	Write = write_fields,
	Prepare = function(cmd)
		-- a lens's rays also need what its passes build, the far lights among it
		if get_filters().Get("star_rays"):Get("shape") == "lens" then
			if import("goluwa/render3d/post/lens_flare.lua").GetLens() then
				build_lens(cmd)
			end
		else
			build_pyramid(cmd)
		end

		run(cmd, "starburst_tiles")
		run(cmd, "starburst")
	end,
	Textures = {{Name = "star", Get = get_starburst_texture}},
	Passes = apply(
		ADD_LIGHT .. [[
		float3 filter_pixel(float2 uv) {
			float4 scene = sample_texture(TEXTURE(filter_data.input_tex), uv);
			return add_light(scene.rgb, filter_data.star_tex, uv, glare_keep(scene.a));
		}
	]]
	),
}
renderer.local_adaptation = {
	Order = 70,
	Prepare = function(cmd)
		run(cmd, "local_adaptation_grid")
		run(cmd, "local_adaptation_blur")
	end,
	Textures = {
		{
			Name = "grid",
			Get = function()
				return get_attachment("local_adaptation_blur", "grid")
			end,
		},
	},
	Block = function()
		return {import("goluwa/render3d/post/local_adaptation.lua").block}
	end,
	Write = function(block)
		local local_adaptation = import("goluwa/render3d/post/local_adaptation.lua")
		local_adaptation.WriteBlock(
			block,
			local_adaptation.IsEnabled() and
				get_attachment("local_adaptation_blur", "grid") ~= nil and
				import("goluwa/render3d/core/post_source.lua").GetExposureTexture() ~= nil
		)
	end,
	Passes = apply(function()
		return "#define local_grid_tex TEXTURE(filter_data.grid_tex)\n" .. import("goluwa/render3d/post/local_adaptation.lua").GetApplyGLSL("filter_data") .. [[
			float3 filter_pixel(float2 uv) {
				float3 col = read_input(uv);

				if (filter_data.local_adaptation == 0) return col;

				return apply_local_adaptation(col, uv, scene_exposure());
			}
		]]
	end),
}

local function afterimage_texture(attachment)
	return function()
		return import("goluwa/render3d/post/afterimage.lua").GetTexture(attachment)
	end
end

renderer.afterimage = {
	Order = 80,
	Prepare = function(cmd)
		build_pyramid(cmd)
		run(cmd, "afterimage")
		run(cmd, "afterimage_blur")
	end,
	Textures = {
		{Name = "excitation", Get = afterimage_texture(1)},
		{Name = "bleach", Get = afterimage_texture(2)},
		{Name = "source", Get = afterimage_texture(3)},
	},
	Passes = apply(function()
		return import("goluwa/render3d/core/compute_helpers.lua").GetCatmullRomGLSL() .. import("goluwa/render3d/post/afterimage.lua").GetApplyGLSL() .. [[
			float3 filter_pixel(float2 uv) {
				float3 col = read_input(uv);

				if (filter_data.excitation_tex == -1) return col;

				return apply_afterimage(col, texture_catmull_rom(TEXTURE(filter_data.excitation_tex), uv).rgb, texture_catmull_rom(TEXTURE(filter_data.bleach_tex), uv).rgb, texture_catmull_rom(TEXTURE(filter_data.source_tex), uv), scene_exposure(), params.afterimage_intensity);
			}
		]]
	end),
}
renderer.night_vision = {
	Order = 90,
	Passes = apply[[
		static const float3 ROD_RESPONSE = float3(0.0329, 0.7652, 0.2017);

		float3 filter_pixel(float2 uv) {
			float3 col = read_input(uv);
			float threshold = log(params.night_vision_threshold) * 0.4342945;
			float pixel_log10 = log(max(luminance(col) / scene_pre_exposure(), 1e-9)) * 0.4342945;
			float cones = smoothstep(threshold - 1.5, threshold + 1.5, max((scene_adapted_ev() - 3.0) * 0.30103, pixel_log10));
			return lerp(col, float3(dot(max(col, float3(0.0)), ROD_RESPONSE)), 1.0 - cones);
		}
	]],
}
local NOISE_GLSL = [[
	uint pcg_hash(uint v) {
		uint state = v * 747796405u + 2891336453u;
		uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
		return (word >> 22u) ^ word;
	}

	float triangle_noise(uint h) {
		return float(h & 0xffffu) / 65535.0 + float(h >> 16) / 65535.0 - 1.0;
	}
]]
renderer.retina_noise = {
	Order = 100,
	Block = {{"frame", "int"}, {"viewer_adaptation", "float"}},
	Write = function(block)
		block.frame = import("goluwa/system.lua").GetFrameNumber()
		block.viewer_adaptation = get_exposure().Get("eye.viewer_adaptation")
	end,
	Passes = apply(
		NOISE_GLSL .. [[
		float3 filter_pixel(float2 uv) {
			float3 col = read_input(uv);
			float exposure = scene_exposure();
			float adapted_ev = scene_adapted_ev();
			float display_scale = pow(min(exp2(adapted_ev - 3.0) / 64.0, 1.0), filter_data.viewer_adaptation);
			float shown = max(luminance(col) * exposure, 0.0);
			float dark_adapted = 1.0 - smoothstep(-2.0, 0.5, (adapted_ev - 3.0) * 0.30103);
			int2 pos = int2(uv * filter_data.output_size);
			uint h = pcg_hash(uint(pos.x / 2) + pcg_hash(uint(pos.y / 2) + pcg_hash(uint(filter_data.frame) + 7919u)));
			float deviation = params.amount * dark_adapted * (0.0025 + 0.015 * sqrt(shown));
			return max(col + float3(0.75, 0.35, 1.0) * (triangle_noise(h) * deviation / max(exposure * display_scale, 1e-6)), float3(0.0));
		}
	]]
	),
}
return renderer
