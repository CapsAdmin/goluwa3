local engine = import("goluwa/render3d/post/filters/engine.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local blur = import("goluwa/render/blur.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local eye_glare = import("goluwa/render3d/post/eye_glare.lua")
local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
local ENERGY_PER_OCTAVE = 0.0191 * math.log(2)
local MIN_DEGREES = 0.1
local MAX_DEGREES = 30
local bloom = {}
bloom.MAX_GAUSSIANS = lens_flare.BLOOM_MAX_GAUSSIANS

-- what the bloom step that is being drawn runs with: {strength, threshold, floor, radius, display}, display is after
-- the tonemapper. Without one the passes are for what else reads the pyramid
function bloom.SetCurrent(settings)
	bloom.current = settings
end

local function get_setting(key)
	if bloom.current then return bloom.current[key] end

	return engine.bloom:Get(key)
end

-- threshold and floor are in terms of the scene's light, and a lens scatters all of it
local function get_cut(key)
	if lens_flare.GetLens() or bloom.current and bloom.current.display then
		return 0
	end

	return get_setting(key)
end

function render3d.GetBloomThreshold()
	return get_cut("threshold")
end

function render3d.GetBloomFloor()
	return get_cut("floor")
end

function render3d.GetBloomStrength()
	return get_setting("strength")
end

-- the lens's or eye's shape, not for a glow of a given size
function bloom.GetShapeTexture()
	if bloom.current and bloom.current.radius > 0 then return nil end

	return lens_flare.GetBloomWeightsTexture()
end

render3d.bloom_threshold_glsl = [[
	float bloom_threshold_weight(float3 color, float exposure, float threshold) {
		if (threshold <= 0.0) return 1.0;

		float luma = luminance(color) * exposure;
		float knee = 0.5 * threshold;
		float soft = clamp(luma - threshold + knee, 0.0, 2.0 * knee);
		return max(soft * soft / (4.0 * knee), luma - threshold) / max(luma, 1e-6);
	}
]]
local pyramid = blur.Pyramid{name = "bloom", format = "b10g11r11_ufloat_pack32", edge = "mirror"}
bloom.pyramid = pyramid

local function get_source_size()
	-- the chain's steps are all the size of the picture it starts from
	local source = render3d.GetSceneColor("blit")

	if source then return source:GetWidth(), source:GetHeight() end

	local size = render.GetRenderImageSize()
	return size.x, size.y
end

local function ensure_size()
	pyramid:Resize(get_source_size())
end

function bloom.IsActive()
	return render3d.pipelines.bloom ~= nil and pyramid:GetCascadeTexture() ~= nil
end

function render3d.GetBloomLevelDescriptor(level)
	ensure_size()
	return pyramid:GetLevelDescriptor(math.min(level, pyramid:GetLevelCount()))
end

function render3d.GetBloomGlowDescriptor()
	if not bloom.IsActive() then return nil end

	return pyramid:GetCascadeDescriptor(1)
end

function render3d.GetBloomGlowExact()
	ensure_size()
	return pyramid:GetExact(1)
end

do
	local sigmas = {}
	local lows, highs = {}, {}
	local last_frame = -1

	function render3d.GetBloomBands()
		local frame = system.GetFrameNumber()

		if frame == last_frame then return sigmas, lows, highs end

		last_frame = frame
		ensure_size()
		local pixels_per_degree = exposure_model.GetPixelsPerDegree(render.GetRenderImageSize().y)
		pyramid:GetSigmas(MAX_DEGREES * pixels_per_degree, sigmas)
		assert(#sigmas <= bloom.MAX_GAUSSIANS)
		blur.GetRadialBands(sigmas, lows, highs)

		for i = #sigmas + 1, #lows do
			lows[i], highs[i] = nil, nil
		end

		return sigmas, lows, highs
	end
end

do
	local weights = {}
	local lens_weights = {}
	local totals = {0, 0, 0}
	local last_frame = -1

	function render3d.GetBloomWeights()
		local frame = system.GetFrameNumber()

		if frame == last_frame then return weights, totals end

		last_frame = frame
		local sigmas, lows, highs = render3d.GetBloomBands()
		local pixels_per_degree = exposure_model.GetPixelsPerDegree(render.GetRenderImageSize().y)
		local eye = engine.eye_glare:IsOn()
		local chromatic = eye and engine.eye_glare:Get("chromatic_halo")
		local sums = {0, 0, 0}

		for i = 1, #sigmas do
			local low = math.log(math.max(lows[i] / pixels_per_degree, MIN_DEGREES)) / math.log(2)
			local high = math.log(math.min(highs[i] / pixels_per_degree, MAX_DEGREES)) / math.log(2)
			local entry = weights[i] or {0, 0, 0, 0}
			weights[i] = entry

			for channel = 1, 3 do
				local weight = 0

				if high > low then
					if eye then
						weight = eye_glare.GetBandEnergy(
							low,
							high,
							chromatic and
								eye_glare.CHANNEL_WAVELENGTH[channel] / eye_glare.REFERENCE_WAVELENGTH or
								1
						)
					else
						weight = (high - low) * ENERGY_PER_OCTAVE
					end
				end

				entry[channel] = weight
				sums[channel] = sums[channel] + weight
			end
		end

		for i = #sigmas + 1, #weights do
			weights[i] = nil
		end

		for i = 1, #sigmas do
			for channel = 1, 3 do
				weights[i][channel] = weights[i][channel] / sums[channel]
			end
		end

		totals[1], totals[2], totals[3] = sums[1], sums[2], sums[3]
		return weights, totals
	end

	function bloom.GetLensWeights()
		local count = #render3d.GetBloomBands()

		for i = 1, count do
			lens_weights[i] = lens_weights[i] or {1, 1, 1, 0}
		end

		for i = count + 1, #lens_weights do
			lens_weights[i] = nil
		end

		return lens_weights
	end
end

-- the cascade weights of a glow of about radius pixels of a 1080 line picture, all of it in the levels around that
local function get_radius_weights(radius)
	local sigmas = render3d.GetBloomBands()
	local center = math.log(math.max(radius * render.GetRenderImageSize().y / 1080 / 2, 0.5)) / math.log(2)
	local weights, total = {}, 0

	for i = 1, #sigmas do
		local distance = math.log(sigmas[i]) / math.log(2) - center
		local weight = math.exp(-distance * distance)
		weights[i] = weight
		total = total + weight
	end

	for i = 1, #sigmas do
		local weight = weights[i] / total
		weights[i] = {weight, weight, weight, 0}
	end

	return weights
end

local prefilter
local prefilter_pipeline = pipeline_registry.Register{
	Name = "bloom_prefilter",
	Group = "post",
	Create = function()
		return EasyPipelineCompute.New{
			Name = "bloom_prefilter",
			DescriptorSetCount = blur.DESCRIPTOR_RING,
			StorageImages = {{Name = "out_level", Format = "r11f_g11f_b10f", Access = "writeonly"}},
			SampledImages = {
				{Name = "source_tex"},
				{Name = "linear_tex"},
				{Name = "layer_tex"},
				{Name = "base_tex"},
				{Name = "exposure_tex"},
				{Name = "prev_exposure_tex"},
			},
			Block = {
				{"exact", "vec2"},
				{"threshold", "float"},
				{"has_linear", "int"},
				{"has_layer", "int"},
				{"has_exposure", "int"},
			},
			Write = function(self, block)
				block.exact[0] = self.bloom_exact_x
				block.exact[1] = self.bloom_exact_y
				block.threshold = self.bloom_threshold
				block.has_linear = self.bloom_has_linear
				block.has_layer = self.bloom_has_layer
				block.has_exposure = self.bloom_has_exposure
				return block
			end,
			Shader = blur.GetEdgeDefine("mirror") .. glsl_common.GetLuminanceGLSL() .. post_source.GetPreExposureFromExposureGLSL() .. render3d.bloom_threshold_glsl .. blur.GLSL .. [[
			static float bloom_exposure;

			float4 bloom_fetch(float2 p) {
				float2 q = clamp(blur_edge_position(p, compute.exact), float2(0.0), compute.exact - 1.0);
				float2 uv = (q + 0.5) / float2(texture_size(source_tex, 0));
				float3 color = source_tex.SampleLevel(uv, 0.0).rgb;
				// what the compressed resolve lost, applied to the picture as the steps before this one left it
				if (compute.has_linear != 0) {
					float3 linear_light = linear_tex.SampleLevel(uv, 0.0).rgb;

					if (compute.has_layer != 0) linear_light += layer_tex.SampleLevel(uv, 0.0).rgb;

					color *= clamp((linear_light + 1e-6) / (base_tex.SampleLevel(uv, 0.0).rgb + 1e-6), float3(1.0 / 64.0), float3(64.0));
				}

				color *= bloom_threshold_weight(color, bloom_exposure, compute.threshold);
				return float4(any(isnan(color)) || any(isinf(color)) ? float3(0.0) : color, 1.0);
			}

			void main() {
				int2 p = int2(thread_id.xy);

				if (any((p >= image_size(out_level)))) return;

				bloom_exposure = compute.has_exposure != 0 ? sample_texture(exposure_tex, float2(0.5)).r / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r) : 1.0;
				float2 c = 2.0 * float2(p) + 0.5;
				float4 sum = 0.25 * (bloom_fetch(c + float2(-0.75, -0.75)) + bloom_fetch(c + float2(0.75, -0.75)) + bloom_fetch(c + float2(-0.75, 0.75)) + bloom_fetch(c + float2(0.75, 0.75)));
				out_level[p] = float4(blur_quantize_r11g11b10(sum.rgb), 1.0);
			}
		]],
		}
	end,
}

local function get_prefilter()
	if prefilter then return prefilter end

	prefilter = prefilter_pipeline:Create()
	return prefilter
end

local function bind_texture(pipeline, slot, name, texture)
	blur.BindSampled(pipeline, slot, name, texture:GetView(), pyramid.sampler, texture.sampled_layout)
end

function bloom.Draw(cmd)
	-- the picture the step that asked for the pyramid got
	local source = import("goluwa/render3d/post/filters.lua").GetPassInput()

	if not source then return end

	ensure_size()
	local pipeline = get_prefilter()
	local slot = blur.NextSlot(pipeline)
	local display = bloom.current and bloom.current.display
	local exposure = not display and post_source.GetExposureTexture() or nil
	pipeline.bloom_exact_x, pipeline.bloom_exact_y = pyramid.width, pyramid.height
	pipeline.bloom_threshold = exposure and render3d.GetBloomThreshold() or 0
	pipeline.bloom_has_exposure = exposure and 1 or 0
	local linear = not display and post_source.GetLinearResolveTexture() or nil
	local layer = not display and
		post_source.IsEffectLayerActive() and
		post_source.GetEffectLayerTexture()
	pipeline.bloom_has_linear = linear and 1 or 0
	pipeline.bloom_has_layer = layer and 1 or 0
	bind_texture(pipeline, slot, "linear_tex", linear or source)
	bind_texture(pipeline, slot, "layer_tex", layer or source)
	bind_texture(pipeline, slot, "base_tex", linear and render3d.GetSceneColor("blit") or source)
	bind_texture(pipeline, slot, "source_tex", source)
	bind_texture(pipeline, slot, "exposure_tex", exposure or source)
	bind_texture(
		pipeline,
		slot,
		"prev_exposure_tex",
		post_source.GetExposureTexture(true) or source
	)
	blur.BindStorage(pipeline, slot, "out_level", pyramid:GetStorageView(1))
	local w, h = pyramid:GetLevelSize(1)
	pipeline:DispatchForSize(cmd, w, h, 1, slot)
	blur.Barrier(cmd)
	pyramid:Downsample(cmd, 1)
	local lens_texture = bloom.GetShapeTexture()

	if bloom.current and bloom.current.radius > 0 then
		pyramid:Cascade(cmd, get_radius_weights(bloom.current.radius))
	elseif lens_texture then
		pyramid:Cascade(cmd, bloom.GetLensWeights(), lens_texture)
	else
		pyramid:Cascade(cmd, (render3d.GetBloomWeights()))
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = {"compute", "fragment"}, memoryBarrier = true}
end

bloom.passes = {
	{
		Name = "bloom",
		TimingGroup = "bloom",
		ComputePass = true,
		OnDraw = function(self, cmd)
			bloom.Draw(cmd)
		end,
	},
}
return bloom
