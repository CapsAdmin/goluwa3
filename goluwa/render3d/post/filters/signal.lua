-- the plain operations a camera, a tape and a screen are all made of
local filters = import("goluwa/render3d/post/filters.lua")
filters.Register{
	Name = "softness",
	Label = "Softness",
	Category = "Signal",
	Domain = "both",
	Help = "blur, of a lens or a recording",
	Params = {
		{
			key = "horizontal",
			default = 2,
			min = 0,
			max = 8,
			help = "pixels of a 1080 line picture",
		},
		{
			key = "vertical",
			default = 0,
			min = 0,
			max = 8,
			help = "pixels of a 1080 line picture",
		},
	},
	Passes = (function()
		local passes = {}

		for i, axis in ipairs{
			{name = "horizontal", direction = "float2(1.0, 0.0)", read = "read_input"},
			{name = "vertical", direction = "float2(0.0, 1.0)", read = "read_previous"},
		} do
			passes[i] = {
				Name = axis.name,
				Shader = [[
					float3 filter_pixel(float2 uv) {
						float radius = params.]] .. axis.name .. [[ * filter_data.output_size.y / 1080.0;

						if (radius < 0.01) return ]] .. axis.read .. [[(uv);

						float2 step_size = ]] .. axis.direction .. [[ / filter_data.output_size * radius * 0.5;
						float3 color = float3(0.0);
						float total = 0.0;

						for (int i = -4; i <= 4; i++) {
							float weight = exp(-float(i * i) / 6.0);
							color += weight * ]] .. axis.read .. [[(uv + step_size * float(i));
							total += weight;
						}

						return color / total;
					}
				]],
			}
		end

		return passes
	end)(),
}
filters.Register{
	Name = "sharpen",
	Label = "Edge boost",
	Category = "Signal",
	Help = "a camera's or player's sharpening, halos beside edges",
	Params = {
		{
			key = "amount",
			default = 0.6,
			min = 0,
			max = 2,
			help = "how much the edges are lifted",
		},
		{
			key = "width",
			default = 2,
			min = 1,
			max = 6,
			help = "width of the halo in pixels of a 1080 line picture",
		},
	},
	Passes = {
		{
			Name = "boost",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 offset = float2(params.width * filter_data.output_size.y / 1080.0 / filter_data.output_size.x, 0.0);
					float3 yiq = rgb_to_yiq(read_input(uv));
					float around = 0.5 * (rgb_to_yiq(read_input(uv - offset)).x + rgb_to_yiq(read_input(uv + offset)).x);
					yiq.x += (yiq.x - around) * params.amount;

					return saturate(yiq_to_rgb(yiq));
				}
			]],
		},
	},
}
filters.Register{
	Name = "noise_reduction",
	Label = "Noise reduction",
	Category = "Signal",
	Help = "a phone's noise reduction: fine texture smoothed flat like watercolour, edges kept",
	Params = {
		{
			key = "amount",
			default = 0.5,
			min = 0,
			max = 1,
			help = "how strong a difference is still taken for noise",
		},
		{
			key = "size",
			default = 1.5,
			min = 0.5,
			max = 4,
			help = "how far it smooths, in pixels of a 1080 line picture",
		},
		{
			key = "follows_iso",
			default = false,
			help = "as a phone's: a quarter of the amount at ISO 100, all of it from ISO 800",
		},
	},
	Block = function()
		return {import("goluwa/render3d/post/exposure.lua").camera_block}
	end,
	Write = function(block)
		import("goluwa/render3d/post/exposure.lua").WriteCameraBlock(block)
	end,
	Passes = {
		{
			Name = "fine",
			Shader = function()
				return import("goluwa/render3d/post/exposure.lua").GetCameraSettingsGLSL("filter_data") .. [[
				float3 filter_pixel(float2 uv) {
					float2 step_size = params.size * filter_data.output_size.y / 1080.0 / filter_data.output_size * 1.0;
					float3 center = rgb_to_yiq(read_input(uv));
					float amount = params.amount;
					
					if (params.follows_iso != 0) {
						float iso = filter_data.exposure_tex == -1 ? 100.0 : camera_settings(sample_texture(TEXTURE(filter_data.exposure_tex), float2(0.5)).r).x;
						amount *= saturate(0.25 + 0.25 * log2(max(iso / 100.0, 1.0)));
					}
					
					float sigma = 0.02 + 0.2 * amount;
					float3 sum = center;
					float total = 1.0;

					for (int y = -2; y <= 2; y++) {
						for (int x = -2; x <= 2; x++) {
							if (x == 0 && y == 0) continue;

							float3 yiq = rgb_to_yiq(read_input(uv + step_size * float2(x, y)));
							float3 difference = yiq - center;
							// what differs by more than noise does is an edge, and is left out
							float weight = exp(-float(x * x + y * y) / 8.0 - dot(difference, difference) / (sigma * sigma));
							sum += yiq * weight;
							total += weight;
						}
					}

					return yiq_to_rgb(sum / total);
				}
			]]
			end,
		},
		{
			Name = "wide",
			Shader = function()
				return import("goluwa/render3d/post/exposure.lua").GetCameraSettingsGLSL("filter_data") .. [[
				float3 filter_pixel(float2 uv) {
					float2 step_size = params.size * filter_data.output_size.y / 1080.0 / filter_data.output_size * 2.0;
					float3 center = rgb_to_yiq(read_previous(uv));
					float amount = params.amount;
					
					if (params.follows_iso != 0) {
						float iso = filter_data.exposure_tex == -1 ? 100.0 : camera_settings(sample_texture(TEXTURE(filter_data.exposure_tex), float2(0.5)).r).x;
						amount *= saturate(0.25 + 0.25 * log2(max(iso / 100.0, 1.0)));
					}
					
					float sigma = 0.02 + 0.2 * amount;
					float3 sum = center;
					float total = 1.0;

					for (int y = -2; y <= 2; y++) {
						for (int x = -2; x <= 2; x++) {
							if (x == 0 && y == 0) continue;

							float3 yiq = rgb_to_yiq(read_previous(uv + step_size * float2(x, y)));
							float3 difference = yiq - center;
							// what differs by more than noise does is an edge, and is left out
							float weight = exp(-float(x * x + y * y) / 8.0 - dot(difference, difference) / (sigma * sigma));
							sum += yiq * weight;
							total += weight;
						}
					}

					return yiq_to_rgb(sum / total);
				}
			]]
			end,
		},
	},
}
filters.Register{
	Name = "grain",
	Label = "Grain",
	Category = "Signal",
	Domain = "both",
	Help = "noise, of a sensor or a tape",
	Params = {
		{
			key = "amount",
			default = 0.25,
			min = 0,
			max = 4,
			help = "strength of the noise",
		},
		{key = "size", default = 1, min = 1, max = 4, help = "size of a grain in pixels"},
		{key = "color", default = false, help = "each channel on its own"},
		{
			key = "follows_iso",
			default = false,
			help = "as a sensor's: none at ISO 100, more the higher the exposure has to push it",
		},
	},
	Block = function()
		return {import("goluwa/render3d/post/exposure.lua").camera_block}
	end,
	Write = function(block)
		import("goluwa/render3d/post/exposure.lua").WriteCameraBlock(block)
	end,
	Passes = {
		{
			Name = "noise",
			Shader = function()
				return import("goluwa/render3d/post/exposure.lua").GetCameraSettingsGLSL("filter_data") .. [[
				float3 filter_pixel(float2 uv) {
					float2 pixel = floor(uv * filter_data.output_size / max(params.size, 1.0));
					float frame = floor(filter_data.time * 60.0);
					float3 noise = float3(filter_hash(float3(pixel, frame))) - 0.5;

					if (params.color != 0) {
						noise.y = filter_hash(float3(pixel, frame + 17.0)) - 0.5;
						noise.z = filter_hash(float3(pixel, frame + 31.0)) - 0.5;
					}

					float3 color = read_input(uv);
					float amount = params.amount;

					if (params.follows_iso != 0) {
						float iso = filter_data.exposure_tex == -1 ? 100.0 : camera_settings(sample_texture(TEXTURE(filter_data.exposure_tex), float2(0.5)).r).x;
						amount *= 0.07 * sqrt(max(iso / 100.0 - 1.0, 0.0));
					}

					if (filter_data.hdr != 0) return color * max(1.0 + noise * amount * 0.5, float3(0.0));

					return saturate(color + noise * amount * 0.15);
				}
			]]
			end,
		},
	},
}
filters.Register{
	Name = "vignette",
	Label = "Vignette",
	Category = "Lens",
	Domain = "both",
	Help = "darker corners",
	Params = {
		{
			key = "amount",
			default = 0.4,
			min = 0,
			max = 1,
			help = "how dark the corners get",
		},
	},
	Passes = {
		{
			Name = "darken",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 p = uv * 2.0 - 1.0;

					return read_input(uv) * (1.0 - params.amount * 0.6 * pow(saturate(dot(p, p) * 0.5), 1.5));
				}
			]],
		},
	},
}
filters.Register{
	Name = "curvature",
	Label = "Curvature",
	Category = "Lens",
	Domain = "both",
	Help = "the bulge of a wide lens or a television's glass",
	Params = {{key = "amount", default = 0.4, min = 0, max = 1, help = "how much it bulges"}},
	Passes = {
		{
			Name = "bend",
			Shader = [[
				float3 filter_pixel(float2 uv) {
					float2 p = uv * 2.0 - 1.0;
					p *= 1.0 + params.amount * float2(0.05 * p.y * p.y, 0.08 * p.x * p.x);
					p *= 1.0 - params.amount * 0.02;
					float2 edge = saturate((1.0 - abs(p)) * filter_data.output_size * 0.5);

					return read_input(p * 0.5 + 0.5) * edge.x * edge.y;
				}
			]],
		},
	},
}
