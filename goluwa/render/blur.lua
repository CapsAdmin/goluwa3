local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local blur = {}
blur.EDGE = {mirror = 0, clamp = 1, wrap = 2, zero = 3}
blur.MAX_FAR = 8
blur.FAR_CUTOFF = 4
local DESCRIPTOR_RING = 256
local STORAGE_FORMATS = {
	r16g16b16a16_sfloat = "rgba16f",
	b10g11r11_ufloat_pack32 = "r11f_g11f_b10f",
	r32g32b32a32_sfloat = "rgba32f",
	r32g32_sfloat = "rg32f",
	r16g16_sfloat = "rg16f",
	r32_sfloat = "r32f",
	r16_sfloat = "r16f",
}
blur.GLSL = [[
	#ifndef BLUR_EDGE
	#define BLUR_EDGE 0
	#endif

	vec2 blur_edge_position(vec2 p, vec2 exact) {
	#if BLUR_EDGE == 0
		vec2 q = p + 0.5;
		q -= 2.0 * exact * floor(q / (2.0 * exact));
		return min(q, 2.0 * exact - q) - 0.5;
	#elif BLUR_EDGE == 2
		return p - exact * floor((p + 0.5) / exact);
	#else
		return p;
	#endif
	}

	vec4 blur_read(sampler2D tex, float lod, vec2 p, vec2 exact) {
		vec4 c = textureLod(tex, (blur_edge_position(p, exact) + 0.5) / vec2(textureSize(tex, int(lod))), lod);
	#if BLUR_EDGE == 3
		vec2 inside = clamp(min(p + 1.0, exact - p), 0.0, 1.0);
		c *= inside.x * inside.y;
	#endif
		return c;
	}

	vec4 blur_read_bspline(sampler2D tex, float lod, vec2 p, vec2 exact) {
		vec2 base = floor(p);
		vec2 t = p - base;
		vec2 t2 = t * t;
		vec2 t3 = t2 * t;
		vec2 w0 = (1.0 - 3.0 * t + 3.0 * t2 - t3) / 6.0;
		vec2 w1 = (3.0 * t3 - 6.0 * t2 + 4.0) / 6.0;
		vec2 w2 = (-3.0 * t3 + 3.0 * t2 + 3.0 * t + 1.0) / 6.0;
		vec2 w3 = t3 / 6.0;
		vec2 g0 = w0 + w1;
		vec2 g1 = w2 + w3;
		vec2 p0 = base - 1.0 + w1 / g0;
		vec2 p1 = base + 1.0 + w3 / g1;
		return g0.y * (g0.x * blur_read(tex, lod, vec2(p0.x, p0.y), exact) + g1.x * blur_read(tex, lod, vec2(p1.x, p0.y), exact)) +
			g1.y * (g0.x * blur_read(tex, lod, vec2(p0.x, p1.y), exact) + g1.x * blur_read(tex, lod, vec2(p1.x, p1.y), exact));
	}

	const float BLUR_BSPLINE_NEAR_OFFSET = 0.1030534;
	const float BLUR_BSPLINE_FAR_OFFSET = 1.0081967;
	const float BLUR_BSPLINE_NEAR_WEIGHT = 0.6822917;

	vec4 blur_upsample(sampler2D tex, float lod, ivec2 fine, vec2 exact) {
		vec2 odd = vec2(fine & 1);
		vec2 base = vec2(fine >> 1);
		vec2 p0 = base + mix(vec2(-BLUR_BSPLINE_FAR_OFFSET), vec2(-BLUR_BSPLINE_NEAR_OFFSET), odd);
		vec2 p1 = base + mix(vec2(BLUR_BSPLINE_NEAR_OFFSET), vec2(BLUR_BSPLINE_FAR_OFFSET), odd);
		vec2 g0 = mix(vec2(1.0 - BLUR_BSPLINE_NEAR_WEIGHT), vec2(BLUR_BSPLINE_NEAR_WEIGHT), odd);
		vec2 g1 = 1.0 - g0;
		return g0.y * (g0.x * blur_read(tex, lod, vec2(p0.x, p0.y), exact) + g1.x * blur_read(tex, lod, vec2(p1.x, p0.y), exact)) +
			g1.y * (g0.x * blur_read(tex, lod, vec2(p0.x, p1.y), exact) + g1.x * blur_read(tex, lod, vec2(p1.x, p1.y), exact));
	}

	vec4 blur_downsample(sampler2D tex, float lod, ivec2 coarse, vec2 exact) {
		vec2 c = 2.0 * vec2(coarse) + 0.5;
		return 0.25 * (
			blur_read(tex, lod, c + vec2(-0.75, -0.75), exact) +
			blur_read(tex, lod, c + vec2(0.75, -0.75), exact) +
			blur_read(tex, lod, c + vec2(-0.75, 0.75), exact) +
			blur_read(tex, lod, c + vec2(0.75, 0.75), exact)
		);
	}

	vec4 blur_gaussian(sampler2D tex, float lod, vec2 p, vec2 exact, vec2 axis, float sigma, float cutoff) {
		int taps = int(ceil(cutoff * sigma));
		float scale = -0.5 / (sigma * sigma);
		vec4 sum = blur_read(tex, lod, p, exact);
		float total = 1.0;

		for (int j = 1; j <= taps; j += 2) {
			float w0 = exp(scale * float(j * j));
			float w1 = j < taps ? exp(scale * float((j + 1) * (j + 1))) : 0.0;
			float w = w0 + w1;
			float o = float(j) + w1 / w;
			sum += w * (blur_read(tex, lod, p - o * axis, exact) + blur_read(tex, lod, p + o * axis, exact));
			total += 2.0 * w;
		}

		return sum / total;
	}

		float blur_read_variance(float level) {
		float area = exp2(2.0 * level);
		return 0.25 * (area - 1.0) + area / 3.0;
	}

	vec4 blur_sample_sigma(sampler2D tex, vec2 uv, float sigma, vec2 size) {
		float max_level = float(textureQueryLevels(tex) - 1);
		float variance = sigma * sigma;

		if (variance < 1.0 / 3.0) return mix(textureLod(tex, uv, 0.0), blur_read_bspline(tex, 0.0, uv * size - 0.5, size), variance * 3.0);

		float level = clamp(floor(0.5 * log2((variance + 0.25) * 12.0 / 7.0)), 0.0, max(max_level - 1.0, 0.0));
		float next = min(level + 1.0, max_level);
		float v0 = blur_read_variance(level);
		float v1 = blur_read_variance(next);
		float t = next > level ? clamp((variance - v0) / (v1 - v0), 0.0, 1.0) : 0.0;
		vec2 e0 = size / exp2(level);
		vec4 c = blur_read_bspline(tex, level, uv * e0 - 0.5, e0);

		if (t <= 0.0) return c;

		vec2 e1 = size / exp2(next);
		return mix(c, blur_read_bspline(tex, next, uv * e1 - 0.5, e1), t);
	}

	vec3 blur_quantize_r11g11b10(vec3 value) {
		value = clamp(value, 0.0, 65024.0);
		const uvec3 half_ulp = uvec3(1u << 16u, 1u << 16u, 1u << 17u);
		const uvec3 kept = ~uvec3((1u << 17u) - 1u, (1u << 17u) - 1u, (1u << 18u) - 1u);
		vec3 normal = uintBitsToFloat((floatBitsToUint(value) + half_ulp) & kept);
		vec3 denormal = floor(value * vec3(1048576.0, 1048576.0, 524288.0) + 0.5) * vec3(1.0 / 1048576.0, 1.0 / 1048576.0, 1.0 / 524288.0);
		return mix(denormal, normal, greaterThanEqual(value, vec3(6.103515625e-5)));
	}
]]

function blur.GetEdgeDefine(edge)
	return "#define BLUR_EDGE " .. assert(blur.EDGE[edge], "unknown blur edge mode " .. tostring(edge)) .. "\n"
end

function blur.GetDownsampleVariance(level)
	return 0.25 * (4 ^ level - 1)
end

function blur.GetReadSigma(level)
	return math.sqrt(blur.GetDownsampleVariance(level) + 4 ^ level / 3)
end

function blur.GetCascadeSigma(level)
	return math.sqrt(25 / 36 * (4 ^ level - 1))
end

function blur.GetFarSigma(levels, texels)
	return math.sqrt(blur.GetCascadeSigma(levels) ^ 2 + (texels * 2 ^ levels) ^ 2)
end

function blur.GetFarTexels(index)
	return 0.834 * 2 ^ index
end

function blur.GetLevelCount(width, height, min_size)
	local levels = 0
	local short_side = math.min(width, height)
	local mips = math.floor(math.log(math.max(math.ceil(width / 2), math.ceil(height / 2))) / math.log(2)) + 1

	while levels < mips and math.ceil(short_side / 2 ^ (levels + 1)) >= min_size do
		levels = levels + 1
	end

	return levels
end

do
	local function mixture_mass(exponent, s0, s1)
		s1 = math.min(s1, 60)

		if s1 <= s0 then return 0 end

		local intervals = 32
		local u0 = math.log(s0)
		local step = (math.log(s1) - u0) / intervals
		local sum = 0

		for i = 0, intervals do
			local u = u0 + i * step
			local simpson = (i == 0 or i == intervals) and 1 or i % 2 == 1 and 4 or 2
			sum = sum + simpson * math.exp((exponent + 1) * u - math.exp(u))
		end

		return sum * step / 3
	end

	function blur.FitPowerLaw(sigmas, r0, falloff, dimensions, out)
		out = out or {}
		local exponent = 0.5 * falloff - (dimensions == 2 and 2 or 1.5)
		local total = 0

		local function s_of(sigma)
			return sigma > 0 and r0 * r0 / (2 * sigma * sigma) or math.huge
		end

		for i = 1, #sigmas do
			local low = i == 1 and 0 or math.sqrt(sigmas[i - 1] * sigmas[i])
			local high = i < #sigmas and math.sqrt(sigmas[i] * sigmas[i + 1]) or sigmas[i] * math.sqrt(2)
			out[i] = mixture_mass(exponent, math.max(s_of(high), 1e-30), s_of(low))
			total = total + out[i]
		end

		for i = 1, #sigmas do
			out[i] = out[i] / total
		end

		return out
	end
end

do
	local MEDIAN_RADIUS = math.sqrt(2 * math.log(2))

	function blur.GetRadialBands(sigmas, low_out, high_out)
		low_out, high_out = low_out or {}, high_out or {}

		for i = 1, #sigmas do
			local median = sigmas[i] * MEDIAN_RADIUS
			low_out[i] = i == 1 and 0 or math.sqrt(sigmas[i - 1] * sigmas[i]) * MEDIAN_RADIUS
			high_out[i] = i < #sigmas and
				math.sqrt(sigmas[i] * sigmas[i + 1]) * MEDIAN_RADIUS or
				median * math.sqrt(2)
		end

		return low_out, high_out
	end
end

local pipelines = {}

local function next_slot(pipeline)
	pipeline.blur_slot = (pipeline.blur_slot or 0) % DESCRIPTOR_RING + 1
	return pipeline.blur_slot
end

local function bind_sampled(pipeline, slot, name, view, sampler, layout)
	pipeline:UpdateDescriptorSet(
		"combined_image_sampler",
		slot,
		pipeline:GetBindingIndex(name),
		0,
		view,
		sampler,
		pipeline.pipeline:GetFallbackView(),
		pipeline.pipeline:GetFallbackSampler(),
		layout or "general"
	)
end

local function bind_storage(pipeline, slot, name, view)
	pipeline:UpdateDescriptorSet("storage_image", slot, pipeline:GetBindingIndex(name), 0, view)
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
end

local function get_pipeline(kind, format, edge, build)
	local key = kind .. " " .. format .. " " .. edge
	pipelines[key] = pipelines[key] or
		build(
			STORAGE_FORMATS[format] or error("blur: no storage format for " .. format),
			blur.GetEdgeDefine(edge)
		)
	return pipelines[key]
end

local function store_glsl(format)
	if format == "b10g11r11_ufloat_pack32" then
		return "#define BLUR_STORE(v) vec4(blur_quantize_r11g11b10(v.rgb), 1.0)\n"
	end

	return "#define BLUR_STORE(v) v\n"
end

local function get_down_pipeline(format, edge)
	return get_pipeline(
		"down",
		format,
		edge,
		function(storage_format, edge_define)
			return EasyPipelineCompute.New{
				Name = "blur_down",
				DescriptorSetCount = DESCRIPTOR_RING,
				StorageImages = {{Name = "out_level", Format = storage_format, Access = "writeonly"}},
				SampledImages = {{Name = "source"}},
				Block = {{"lod", "float"}, {"exact", "vec2"}},
				Write = function(self, block)
					block.lod = self.blur_lod
					block.exact[0] = self.blur_exact_x
					block.exact[1] = self.blur_exact_y
					return block
				end,
				Shader = edge_define .. store_glsl(format) .. blur.GLSL .. [[
				void main() {
					ivec2 p = ivec2(gl_GlobalInvocationID.xy);

					if (any(greaterThanEqual(p, imageSize(out_level)))) return;

					imageStore(out_level, p, BLUR_STORE(blur_downsample(source, compute.lod, p, compute.exact)));
				}
			]],
			}
		end
	)
end

local function get_up_pipeline(format, edge)
	return get_pipeline(
		"up",
		format,
		edge,
		function(storage_format, edge_define)
			return EasyPipelineCompute.New{
				Name = "blur_up",
				DescriptorSetCount = DESCRIPTOR_RING,
				StorageImages = {{Name = "out_level", Format = storage_format, Access = "writeonly"}},
				SampledImages = {{Name = "level_tex"}, {Name = "coarse_tex"}, {Name = "weights_tex"}},
				Block = {
					{"weight", "vec4"},
					{"coarse_exact", "vec2"},
					{"level_lod", "float"},
					{"coarse_lod", "float"},
					{"weight_index", "int"},
				},
				Write = function(self, block)
					for i = 0, 3 do
						block.weight[i] = self.blur_weight[i + 1] or 0
					end

					block.coarse_exact[0] = self.blur_exact_x
					block.coarse_exact[1] = self.blur_exact_y
					block.level_lod = self.blur_level_lod
					block.coarse_lod = self.blur_coarse_lod
					block.weight_index = self.blur_weight_index
					return block
				end,
				Shader = edge_define .. store_glsl(format) .. blur.GLSL .. [[
				void main() {
					ivec2 p = ivec2(gl_GlobalInvocationID.xy);

					if (any(greaterThanEqual(p, imageSize(out_level)))) return;

					vec4 weight = compute.weight_index >= 0 ? compute.weight * texelFetch(weights_tex, ivec2(compute.weight_index, 0), 0) : compute.weight;
					vec4 result = weight * texelFetch(level_tex, p, int(compute.level_lod)) + blur_upsample(coarse_tex, compute.coarse_lod, p, compute.coarse_exact);
					imageStore(out_level, p, BLUR_STORE(result));
				}
			]],
			}
		end
	)
end

local function get_copy_pipeline(format)
	return get_pipeline(
		"copy",
		format,
		"clamp",
		function(storage_format)
			return EasyPipelineCompute.New{
				Name = "blur_copy",
				DescriptorSetCount = DESCRIPTOR_RING,
				StorageImages = {{Name = "out_level", Format = storage_format, Access = "writeonly"}},
				SampledImages = {{Name = "source"}},
				Shader = store_glsl(format) .. [[
					void main() {
						ivec2 p = ivec2(gl_GlobalInvocationID.xy);

						if (any(greaterThanEqual(p, imageSize(out_level)))) return;

						imageStore(out_level, p, BLUR_STORE(texelFetch(source, p, 0)));
					}
				]],
			}
		end
	)
end

local far_block = {
	{"far", "vec4", blur.MAX_FAR},
	{"weight", "vec4"},
	{"exact", "vec2"},
	{"lod", "float"},
	{"cutoff", "float"},
	{"count", "int"},
	{"level_width", "int"},
	{"weight_index", "int"},
}

local function write_far(self, block)
	local far = self.blur_far

	for k = 1, blur.MAX_FAR do
		local entry = far[k]

		for c = 0, 3 do
			block.far[k - 1][c] = entry and entry[c + 1] or 0
		end
	end

	for i = 0, 3 do
		block.weight[i] = self.blur_weight[i + 1] or 0
	end

	block.exact[0] = self.blur_exact_x
	block.exact[1] = self.blur_exact_y
	block.lod = self.blur_lod
	block.cutoff = blur.FAR_CUTOFF
	block.count = #far
	block.level_width = self.blur_level_width
	block.weight_index = self.blur_weight_index
	return block
end

local function get_far_pipelines(format, edge)
	return get_pipeline(
		"far",
		format,
		edge,
		function(storage_format, edge_define)
			return {
				h = EasyPipelineCompute.New{
					Name = "blur_far_h",
					DescriptorSetCount = DESCRIPTOR_RING,
					StorageImages = {{Name = "out_far", Format = "rgba16f", Access = "writeonly"}},
					SampledImages = {{Name = "level_tex"}},
					UniformBuffers = {{Name = "far_data", Block = far_block, Write = write_far}},
					Shader = edge_define .. blur.GLSL .. [[
					void main() {
						ivec2 p = ivec2(gl_GlobalInvocationID.xy);
						int k = p.x / far_data.level_width;
						int x = p.x - k * far_data.level_width;

						if (k >= far_data.count || p.y >= imageSize(out_far).y) return;

						imageStore(out_far, p, blur_gaussian(level_tex, far_data.lod, vec2(x, p.y), far_data.exact, vec2(1.0, 0.0), far_data.far[k].a, far_data.cutoff));
					}
				]],
				},
				v = EasyPipelineCompute.New{
					Name = "blur_far_v",
					DescriptorSetCount = DESCRIPTOR_RING,
					StorageImages = {{Name = "out_level", Format = storage_format, Access = "writeonly"}},
					SampledImages = {{Name = "level_tex"}, {Name = "far_tex"}, {Name = "weights_tex"}},
					UniformBuffers = {{Name = "far_data", Block = far_block, Write = write_far}},
					Shader = "#define BLUR_EDGE_OUTER " .. blur.EDGE[edge] .. "\n#define BLUR_EDGE 1\n" .. store_glsl(format) .. blur.GLSL .. [[
					vec2 far_edge_y(float y, float exact) {
					#if BLUR_EDGE_OUTER == 0
						float q = y + 0.5;
						q -= 2.0 * exact * floor(q / (2.0 * exact));
						return vec2(min(q, 2.0 * exact - q) - 0.5, 1.0);
					#elif BLUR_EDGE_OUTER == 2
						return vec2(y - exact * floor((y + 0.5) / exact), 1.0);
					#elif BLUR_EDGE_OUTER == 3
						return vec2(y, clamp(min(y + 1.0, exact - y), 0.0, 1.0));
					#else
						return vec2(y, 1.0);
					#endif
					}

					vec4 far_read(float x, float y) {
						vec2 e = far_edge_y(y, far_data.exact.y);
						return e.y * textureLod(far_tex, (vec2(x, e.x) + 0.5) / vec2(textureSize(far_tex, 0)), 0.0);
					}

					void main() {
						ivec2 p = ivec2(gl_GlobalInvocationID.xy);

						if (any(greaterThanEqual(p, imageSize(out_level)))) return;

						bool textured = far_data.weight_index >= 0;
						vec4 result = far_data.weight * (textured ? texelFetch(weights_tex, ivec2(far_data.weight_index, 0), 0) : vec4(1.0)) * texelFetch(level_tex, p, int(far_data.lod));

						for (int k = 0; k < far_data.count; k++) {
							float sigma = far_data.far[k].a;
							int taps = int(ceil(far_data.cutoff * sigma));
							float scale = -0.5 / (sigma * sigma);
							float x = float(p.x + k * far_data.level_width);
							vec4 sum = far_read(x, float(p.y));
							float total = 1.0;

							for (int j = 1; j <= taps; j += 2) {
								float w0 = exp(scale * float(j * j));
								float w1 = j < taps ? exp(scale * float((j + 1) * (j + 1))) : 0.0;
								float w = w0 + w1;
								float o = float(j) + w1 / w;
								sum += w * (far_read(x, float(p.y) - o) + far_read(x, float(p.y) + o));
								total += 2.0 * w;
							}

							vec3 weight = far_data.far[k].rgb * (textured ? texelFetch(weights_tex, ivec2(far_data.weight_index + 1 + k, 0), 0).rgb : vec3(1.0));
							result += vec4(weight, 0.0) * sum / total;
						}

						imageStore(out_level, p, BLUR_STORE(result));
					}
				]],
				},
			}
		end
	)
end

local function get_gaussian_pipeline(format, edge)
	return get_pipeline(
		"gaussian",
		format,
		edge,
		function(storage_format, edge_define)
			return EasyPipelineCompute.New{
				Name = "blur_gaussian",
				DescriptorSetCount = DESCRIPTOR_RING,
				StorageImages = {{Name = "out_tex", Format = storage_format, Access = "writeonly"}},
				SampledImages = {{Name = "source"}},
				Block = {
					{"axis", "vec2"},
					{"exact", "vec2"},
					{"sigma", "float"},
					{"lod", "float"},
				},
				Write = function(self, block)
					block.axis[0] = self.blur_axis_x
					block.axis[1] = self.blur_axis_y
					block.exact[0] = self.blur_exact_x
					block.exact[1] = self.blur_exact_y
					block.sigma = self.blur_sigma
					block.lod = self.blur_lod
					return block
				end,
				Shader = edge_define .. store_glsl(format) .. blur.GLSL .. [[
				void main() {
					ivec2 p = ivec2(gl_GlobalInvocationID.xy);

					if (any(greaterThanEqual(p, imageSize(out_tex)))) return;

					imageStore(out_tex, p, BLUR_STORE(blur_gaussian(source, compute.lod, vec2(p), compute.exact, compute.axis, compute.sigma, ]] .. blur.FAR_CUTOFF .. [[.0)));
				}
			]],
			}
		end
	)
end

local function make_sampler(edge)
	local wrap = edge == "wrap" and "repeat" or "clamp_to_edge"
	return render.CreateSampler{
		min_filter = "linear",
		mag_filter = "linear",
		mipmap_mode = "nearest",
		wrap_s = wrap,
		wrap_t = wrap,
	}
end

local function make_chain(name, width, height, levels, format, edge)
	local texture = Texture.New{
		width = width,
		height = height,
		format = format,
		mip_map_levels = levels,
		sampled_layout = "general",
		image = {
			usage = {"sampled", "storage", "transfer_src", "transfer_dst"},
			properties = "device_local",
		},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "nearest",
			wrap_s = edge == "wrap" and "repeat" or "clamp_to_edge",
			wrap_t = edge == "wrap" and "repeat" or "clamp_to_edge",
		},
	}
	texture:SetDebugName(name)
	local image = texture:GetImage()
	local views = {}

	for mip = 0, levels - 1 do
		views[mip + 1] = image:CreateView{format = format, base_mip_level = mip, level_count = 1, aspect = "color"}
		views[mip + 1]:SetDebugName(name .. " mip " .. mip)
	end

	image:TransitionLayout(image.layout or "undefined", "general")
	image.layout = "general"
	return texture, views
end

local Pyramid = {}
Pyramid.__index = Pyramid

function blur.Pyramid(config)
	return setmetatable(
		{
			name = config.name or "blur pyramid",
			format = config.format or "r16g16b16a16_sfloat",
			edge = config.edge or "mirror",
			min_size = config.min_size or 32,
			max_levels = config.levels,
			first = config.include_source and 0 or 1,
			width = 0,
			height = 0,
			levels = 0,
		},
		Pyramid
	)
end

function Pyramid:Resize(width, height)
	if self.width == width and self.height == height then return false end

	self:Remove()
	self.width, self.height = width, height
	self.levels = blur.GetLevelCount(width, height, self.min_size)

	if self.max_levels then self.levels = math.min(self.levels, self.max_levels) end

	assert(
		self.levels >= 1,
		"blur.Pyramid: " .. width .. "x" .. height .. " is too small for one level"
	)
	self.sampler = make_sampler(self.edge)
	self.texture, self.views = make_chain(
		self.name,
		self.first == 0 and width or math.ceil(width / 2),
		self.first == 0 and height or math.ceil(height / 2),
		self.levels + 1 - self.first,
		self.format,
		self.edge
	)
	return true
end

function Pyramid:Remove()
	if self.texture then self.texture:Remove() end

	if self.cascade then self.cascade:Remove() end

	if self.far_texture then self.far_texture:Remove() end

	self.texture, self.cascade, self.far_texture = nil, nil, nil
end

function Pyramid:GetLevelCount()
	return self.levels
end

function Pyramid:GetExact(level)
	return self.width / 2 ^ level, self.height / 2 ^ level
end

function Pyramid:GetMip(level)
	return level - self.first
end

function Pyramid:GetLevelSize(level)
	local w, h = self.texture:GetWidth(), self.texture:GetHeight()
	return math.max(math.floor(w / 2 ^ (level - self.first)), 1),
	math.max(math.floor(h / 2 ^ (level - self.first)), 1)
end

function Pyramid:GetTexture()
	return self.texture
end

function Pyramid:GetStorageView(level)
	return self.views[level - self.first + 1]
end

function Pyramid:GetLevelDescriptor(level)
	return {self:GetStorageView(level), self.sampler, "general"}
end

function Pyramid:GetCascadeDescriptor(level)
	return {self.cascade_views[level], self.sampler, "general"}
end

function Pyramid:GetCascadeTexture()
	return self.cascade
end

function Pyramid:Downsample(cmd, first_level)
	local pipeline = get_down_pipeline(self.format, self.edge)

	for level = first_level + 1, self.levels do
		local slot = next_slot(pipeline)
		pipeline.blur_lod = self:GetMip(level - 1)
		pipeline.blur_exact_x, pipeline.blur_exact_y = self:GetExact(level - 1)
		bind_sampled(pipeline, slot, "source", self.texture:GetView(), self.sampler)
		bind_storage(pipeline, slot, "out_level", self:GetStorageView(level))
		local w, h = self:GetLevelSize(level)
		pipeline:DispatchForSize(cmd, w, h, 1, slot)
		barrier(cmd)
	end
end

function Pyramid:Build(cmd, source)
	local pipeline = self.first == 0 and
		get_copy_pipeline(self.format) or
		get_down_pipeline(self.format, self.edge)
	local slot = next_slot(pipeline)
	pipeline.blur_lod = 0
	pipeline.blur_exact_x, pipeline.blur_exact_y = self.width, self.height
	bind_sampled(pipeline, slot, "source", source:GetView(), self.sampler, source.sampled_layout)
	bind_storage(pipeline, slot, "out_level", self.views[1])
	local w, h = self:GetLevelSize(self.first)
	pipeline:DispatchForSize(cmd, w, h, 1, slot)
	barrier(cmd)
	self:Downsample(cmd, self.first)
end

function Pyramid:GetFarSigmas(reach, out)
	out = out or {}

	for k = 1, blur.MAX_FAR do
		out[k] = nil
	end

	local count = 0

	repeat
		count = count + 1
		out[count] = blur.GetFarSigma(self.levels, blur.GetFarTexels(count))	
	until count == blur.MAX_FAR or out[count] >= reach

	return out
end

function Pyramid:GetSigmas(reach, out)
	out = out or {}
	local far = self:GetFarSigmas(reach)

	for i = 1, self.levels + blur.MAX_FAR do
		out[i] = nil
	end

	for level = 1, self.levels do
		out[level] = blur.GetCascadeSigma(level)
	end

	for k, sigma in ipairs(far) do
		out[self.levels + k] = sigma
	end

	return out
end

do
	local far_entries = {}

	function Pyramid:Cascade(cmd, weights, weights_texture)
		assert(self.first == 1, "blur.Pyramid:Cascade needs a pyramid without the source level")

		if not self.cascade then
			self.cascade, self.cascade_views = make_chain(
				self.name .. " cascade",
				self.texture:GetWidth(),
				self.texture:GetHeight(),
				self.levels,
				self.format,
				self.edge
			)
		end

		local levels = self.levels
		local far_count = #weights - levels
		local level_width, level_height = self:GetLevelSize(levels)
		local exact_x, exact_y = self:GetExact(levels)
		assert(
			far_count >= 1,
			"blur.Pyramid:Cascade needs a weight for at least one far gaussian"
		)

		do
			if not self.far_texture or self.far_texture:GetWidth() ~= level_width * far_count then
				if self.far_texture then self.far_texture:Remove() end

				self.far_texture = make_chain(
					self.name .. " far",
					level_width * far_count,
					level_height,
					1,
					"r16g16b16a16_sfloat",
					"clamp"
				)
			end

			for k = 1, far_count do
				local entry = far_entries[k] or {}
				far_entries[k] = entry
				local w = weights[levels + k]
				entry[1], entry[2], entry[3] = w[1], w[2], w[3]
				entry[4] = blur.GetFarTexels(k)
			end

			for k = far_count + 1, #far_entries do
				far_entries[k] = nil
			end

			local far = get_far_pipelines(self.format, self.edge)
			local weights_view = weights_texture and weights_texture:GetView() or self.texture:GetView()
			local weights_layout = weights_texture and weights_texture.sampled_layout or "general"
			far.h.blur_far = far_entries
			far.h.blur_weight = weights[levels]
			far.h.blur_exact_x, far.h.blur_exact_y = exact_x, exact_y
			far.h.blur_lod = levels - 1
			far.h.blur_level_width = level_width
			far.h.blur_weight_index = -1
			local slot = next_slot(far.h)
			bind_sampled(far.h, slot, "level_tex", self.texture:GetView(), self.sampler)
			bind_storage(far.h, slot, "out_far", self.far_texture:GetView())
			far.h:DispatchForSize(cmd, level_width * far_count, level_height, 1, slot)
			barrier(cmd)
			far.v.blur_far = far_entries
			far.v.blur_weight = weights[levels]
			far.v.blur_exact_x, far.v.blur_exact_y = exact_x, exact_y
			far.v.blur_lod = levels - 1
			far.v.blur_level_width = level_width
			far.v.blur_weight_index = weights_texture and levels or -1
			slot = next_slot(far.v)
			bind_sampled(far.v, slot, "level_tex", self.texture:GetView(), self.sampler)
			bind_sampled(far.v, slot, "far_tex", self.far_texture:GetView(), self.sampler)
			bind_sampled(far.v, slot, "weights_tex", weights_view, self.sampler, weights_layout)
			bind_storage(far.v, slot, "out_level", self.cascade_views[levels])
			far.v:DispatchForSize(cmd, level_width, level_height, 1, slot)
			barrier(cmd)
		end

		local up = get_up_pipeline(self.format, self.edge)
		local weights_view = weights_texture and weights_texture:GetView() or self.texture:GetView()
		local weights_layout = weights_texture and weights_texture.sampled_layout or "general"

		for level = levels - 1, 1, -1 do
			local slot = next_slot(up)
			up.blur_weight = weights[level]
			up.blur_level_lod = level - 1
			up.blur_coarse_lod = level
			up.blur_weight_index = weights_texture and level or -1
			up.blur_exact_x, up.blur_exact_y = self:GetExact(level + 1)
			bind_sampled(up, slot, "level_tex", self.texture:GetView(), self.sampler)
			bind_sampled(up, slot, "coarse_tex", self.cascade:GetView(), self.sampler)
			bind_sampled(up, slot, "weights_tex", weights_view, self.sampler, weights_layout)
			bind_storage(up, slot, "out_level", self.cascade_views[level])
			local w, h = self:GetLevelSize(level)
			up:DispatchForSize(cmd, w, h, 1, slot)
			barrier(cmd)
		end
	end
end

function blur.Gaussian(cmd, source, scratch, target, sigma, edge, format)
	local pipeline = get_gaussian_pipeline(format or source:GetFormat(), edge or "mirror")
	local sampler = make_sampler(edge or "mirror")
	local w, h = source:GetWidth(), source:GetHeight()

	for pass = 1, 2 do
		local slot = next_slot(pipeline)
		pipeline.blur_axis_x, pipeline.blur_axis_y = pass == 1 and 1 or 0, pass == 2 and 1 or 0
		pipeline.blur_exact_x, pipeline.blur_exact_y = w, h
		pipeline.blur_sigma = sigma
		pipeline.blur_lod = 0
		bind_sampled(
			pipeline,
			slot,
			"source",
			(pass == 1 and source or scratch):GetView(),
			sampler,
			pass == 1 and source.sampled_layout or "general"
		)
		bind_storage(pipeline, slot, "out_tex", (pass == 1 and scratch or target):GetView())
		pipeline:DispatchForSize(cmd, w, h, 1, slot)
		barrier(cmd)
	end
end

blur.MakeChain = make_chain
blur.NextSlot = next_slot
blur.BindSampled = bind_sampled
blur.BindStorage = bind_storage
blur.Barrier = barrier
blur.DESCRIPTOR_RING = DESCRIPTOR_RING
return blur
