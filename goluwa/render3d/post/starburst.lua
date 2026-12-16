local engine = import("goluwa/render3d/post/filters/engine.lua")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local pvars = import("goluwa/cli/pvars.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local eye_glare = import("goluwa/render3d/post/eye_glare.lua")
local eye_psf = import("goluwa/render3d/post/eye_psf.lua")
local Texture = import("goluwa/render/texture.lua")
local lens = import("goluwa/render3d/post/lens.lua")
local lens_flare = import("goluwa/render3d/post/lens_flare.lua")
local TILE_SCALE = 1 / 16
local SPREAD_WINDOW = 16
local COMPACT_SPREAD = 6
local MAX_DEGREES = 10
local HISTORY_WEIGHT = 0.9
local SPREAD_ENTRIES = lens_flare.STAR_SPREAD_ENTRIES
local SPREAD_MIN_DEGREES = lens_flare.STAR_SPREAD_MIN_DEGREES
local SPREAD_MAX_DEGREES = lens_flare.STAR_SPREAD_MAX_DEGREES
local textures

local function get_shape()
	return engine.star_rays:Get("shape")
end

-- the lens whose sunstar is drawn
local function get_lens()
	if get_shape() ~= "lens" then return nil end

	return lens_flare.GetLens()
end

local function get_textures()
	local built = get_lens()

	if built then return lens_flare.GetStarTextures() end

	if textures then return textures end

	local function make(width, height, format, data)
		return Texture.New{
			width = width,
			height = height,
			format = format,
			buffer = data,
			image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "repeat",
				wrap_t = "clamp_to_edge",
			},
		}
	end

	textures = {
		modulation = make(
			eye_psf.ANGLES,
			eye_psf.RADII,
			"r32_sfloat",
			eye_psf.BuildModulation(eye_psf.BuildSpectrum())
		),
		spread = make(
			SPREAD_ENTRIES,
			1,
			"r32g32b32a32_sfloat",
			eye_psf.BuildSpreadTable(SPREAD_ENTRIES, SPREAD_MIN_DEGREES, SPREAD_MAX_DEGREES)
		),
	}
	return textures
end

function render3d.IsStarburstEnabled()
	if not engine.star_rays:IsOn() then return false end

	return get_shape() ~= "lens" or lens_flare.GetLens() ~= nil
end

local is_enabled = render3d.IsStarburstEnabled

local function get_tile_texture(attachment)
	return function()
		local pipeline = render3d.pipelines.starburst_tiles
		return pipeline and
			pipeline.framebuffers and
			pipeline:GetFramebuffer():GetAttachment(attachment) or
			nil
	end
end

local last_frame, last_width, last_height = -1, 0, 0
local ratios = {}

for i, wavelength in ipairs(eye_glare.CHANNEL_WAVELENGTH) do
	ratios[i] = string.format("%.6f", wavelength / eye_glare.REFERENCE_WAVELENGTH)
end

return {
	{
		Name = "starburst_tiles",
		IsEnabled = is_enabled,
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"star_tile_sum", "rgba"}},
			{"r32g32b32a32_sfloat", {"star_tile_centroid", "rgba"}},
		},
		FramebufferCount = 1,
		Scale = TILE_SCALE,
		StorageImages = {
			{
				Name = "out_sum",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "star_tile_sum",
				DstStage = "compute",
			},
			{
				Name = "out_centroid",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "star_tile_centroid",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{
				Name = "source_tex",
				GetDescriptor = function()
					return render3d.GetBloomLevelDescriptor(1)
				end,
			},
			{
				Name = "background_tex",
				GetDescriptor = function()
					return render3d.GetBloomLevelDescriptor(4)
				end,
			},
		},
		Block = {{"unused", "int"}},
		Shader = [[
															static const float2 SPREAD_WINDOW = float2(]] .. SPREAD_WINDOW .. [[.0);
			static const float COMPACT_SPREAD = ]] .. COMPACT_SPREAD .. [[.0;
		]] .. compute_helpers.GetScreenHelpersGLSL() .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_sum);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 source_size = texture_size(source_tex, 0);
				float2 per_tile = float2(source_size) / float2(size);
				float2 middle = (float2(pos) + 0.5) * per_tile;
				int2 low = max(int2(floor(middle - SPREAD_WINDOW)), int2(0));
				int2 high = min(int2(ceil(middle + SPREAD_WINDOW)), source_size);
				float3 sum = float3(0.0);
				float weight = 0.0;
				float2 weighted_position = float2(0.0);
				float spread_weight = 0.0;
				float2 spread_first = float2(0.0);
				float spread_second = 0.0;

				for (int y = low.y; y < high.y; y++) {
					for (int x = low.x; x < high.x; x++) {
						float2 at = float2(x, y) + 0.5;
						float3 excess = max(fetch_texel(source_tex, int2(x, y), 0).rgb - background_tex.SampleLevel(at / float2(source_size), 0.0).rgb, float3(0.0));
						float l = luminance(excess);

						if (l <= 0.0) continue;

						float2 relative = at - middle;
						spread_weight += l;
						spread_first += l * relative;
						spread_second += l * dot(relative, relative);
						float2 tent = max(1.0 - abs(relative) / per_tile, float2(0.0));
						float share = tent.x * tent.y;
						sum += excess * share;
						weight += l * share;
						weighted_position += l * share * at / float2(source_size);
					}
				}

				float spread = 0.0;

				if (spread_weight > 0.0) {
					float2 mean = spread_first / spread_weight;
					spread = sqrt(max(spread_second / spread_weight - dot(mean, mean), 0.0));
				}

				float compact = 1.0 - smoothstep(COMPACT_SPREAD, 2.0 * COMPACT_SPREAD, spread);
				sum *= compact;
				weight *= compact;
				out_sum[pos] = float4(sum, weight);
				out_centroid[pos] = float4(weight > 0.0 ? weighted_position / (weight / compact) : float2(0.0), weight, spread);
			}
		]],
	},
	{
		Name = "starburst",
		IsEnabled = is_enabled,
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"starburst", "rgba"}}},
		FramebufferCount = 2,
		Scale = 0.5,
		StorageImages = {
			{
				Name = "out_star",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "starburst",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "tile_sum_tex", GetTexture = get_tile_texture(1)},
			{Name = "tile_centroid_tex", GetTexture = get_tile_texture(2)},
			{
				Name = "modulation_tex",
				GetTexture = function()
					return get_textures().modulation
				end,
			},
			{
				Name = "spread_tex",
				GetTexture = function()
					return get_textures().spread
				end,
			},
			{
				Name = "exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture()
				end,
			},
			{
				Name = "prev_exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture(true)
				end,
			},
			{
				Name = "history_tex",
				GetTexture = function()
					return render3d.pipelines.starburst:GetFramebuffer((system.GetFrameNumber() + 1) % 2 + 1):GetAttachment("starburst")
				end,
			},
			{
				Name = "lens_source_position_tex",
				GetTexture = function()
					return (lens_flare.GetSourceTextures())
				end,
			},
			{
				Name = "lens_source_energy_tex",
				GetTexture = function()
					return select(2, lens_flare.GetSourceTextures())
				end,
			},
			{
				Name = "dirt_modulation_tex",
				GetTexture = function()
					local dirt = get_lens() and lens_flare.GetDirtTextures()
					return dirt and dirt.modulation
				end,
			},
			{
				Name = "dirt_spread_tex",
				GetTexture = function()
					local dirt = get_lens() and lens_flare.GetDirtTextures()
					return dirt and dirt.spread
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "star_data",
				Block = {
					render3d.camera_block,
					render3d.prev_camera_block,
					exposure_model.camera_block,
					lens.block,
					{"history_weight", "float"},
					{"pixels_per_degree", "float"},
					{"pixels_per_mm", "float"},
					{"lens", "int"},
					{"strength", "float"},
					{"has_sources", "int"},
					{"has_dirt", "int"},
					{"points", "int"},
					{"length_pixels", "float"},
					{"rotation", "float"},
				},
				Write = function(self, block)
					local frame = system.GetFrameNumber()
					local size = render.GetRenderImageSize()
					block.history_weight = render3d.IsTemporalAntiAliasingEnabled() and
						last_frame == frame - 1 and
						last_width == size.x and
						last_height == size.y and
						HISTORY_WEIGHT or
						0
					last_frame, last_width, last_height = frame, size.x, size.y
					block.pixels_per_degree = exposure_model.GetPixelsPerDegree(size.y) / 2
					block.strength = engine.star_rays:Get("amount")
					local points = get_shape() == "points"
					block.points = points and math.floor(engine.star_rays:Get("points") + 0.5) or 0
					-- the rays are drawn at half the size of the picture
					block.length_pixels = engine.star_rays:Get("length") * size.y / 1080 / 2
					block.rotation = math.rad(engine.star_rays:Get("rotation"))
					exposure_model.WriteCameraBlock(block)
					local built = get_lens()
					block.lens = built and 1 or 0
					block.has_sources = built and lens_flare.GetSourceTextures() and 1 or 0
					block.has_dirt = built and lens_flare.GetDirtTextures() and 1 or 0

					if built then
						lens_flare.WriteLensBlock(self, block, built)
						block.pixels_per_mm = 0.5 * size:GetLength() / 2 / built.image_radius
					end

					return block
				end,
			},
		},
		Shader = [[
																											static const float3 CHANNEL_RATIO = float3(]] .. table.concat(ratios, ", ") .. [[);
			static const float MAX_DEGREES = ]] .. MAX_DEGREES .. [[.0;
			static const float PUPIL_REFERENCE_MM = ]] .. string.format("%.3f", eye_psf.PUPIL_DIAMETER * 1000) .. [[;
			static const float SPREAD_LOG_MIN = ]] .. string.format("%.6f", math.log(SPREAD_MIN_DEGREES)) .. [[;
			static const float SPREAD_LOG_RANGE = ]] .. string.format("%.6f", math.log(SPREAD_MAX_DEGREES) - math.log(SPREAD_MIN_DEGREES)) .. [[;
			static const float PSF_LOG_MIN = ]] .. string.format("%.6f", math.log(eye_psf.MIN_DEGREES)) .. [[;
			static const float PSF_LOG_RANGE = ]] .. string.format("%.6f", math.log(eye_psf.GetMaxDegrees()) - math.log(eye_psf.MIN_DEGREES)) .. [[;
			static const float SOURCE_THRESHOLD = 4.0;
			static const float TURN_STILL_PIXELS = 0.35;
			#define TRAVEL_STILL_METERS (0.004 * star_data.view_scale)
			static const float2 JITTER_SIGN = float2(-1.0, -1.0);
			static const float LENS_REFERENCE_MM = ]] .. string.format("%.3f", eye_psf.PUPIL_DIAMETER * 1000) .. [[;
			static const float LENS_ANCHOR_DEGREES = ]] .. string.format("%.6f", lens.GetStarAnchorDegrees()) .. [[;
			static const float LENS_FAR_DEGREES = ]] .. string.format("%.3f", lens.STAR_FAR_DEGREES) .. [[;
			static const int LENS_SOURCES = ]] .. lens_flare.SOURCES .. [[;
														]] .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. screen_reconstruct.GetViewRayFromUVGLSL("star_data") .. exposure_model.GetCameraSettingsGLSL("star_data") .. lens.GetGLSL("star_data") .. [[
			static float dirt_degrees_per_pixel;

			float3 dirt_star(float2 offset) {
				float degrees = length(offset) * dirt_degrees_per_pixel;
				float angle = atan2(offset.y, offset.x) / 6.2831853 + 0.5;
				float3 spread = sample_texture(dirt_spread_tex, float2((log(degrees) - SPREAD_LOG_MIN) / SPREAD_LOG_RANGE, 0.5)).rgb;
				float3 scaled_log = log(min(degrees / CHANNEL_RATIO, float3(LENS_ANCHOR_DEGREES)));
				float3 modulation = float3(
					sample_texture(dirt_modulation_tex, float2(angle, (scaled_log.r - PSF_LOG_MIN) / PSF_LOG_RANGE)).r,
					sample_texture(dirt_modulation_tex, float2(angle, (scaled_log.g - PSF_LOG_MIN) / PSF_LOG_RANGE)).r,
					sample_texture(dirt_modulation_tex, float2(angle, (scaled_log.b - PSF_LOG_MIN) / PSF_LOG_RANGE)).r
				);
				return pow(radians(dirt_degrees_per_pixel), 2.0) * spread * max(modulation - 1.0, float3(0.0));
			}

			// a star filter's share of the light, in one ray two pixels wide that fades to nothing at its end
			static const float POINT_SHARE = 0.15;

			float point_star(float2 offset) {
				float length_pixels = star_data.length_pixels;
				float radius = length(offset);

				if (radius >= length_pixels) return 0.0;

				float spacing = 6.2831853 / float(star_data.points);
				float turned = atan2(offset.y, offset.x) - star_data.rotation;
				float away = abs(turned - spacing * floor(turned / spacing + 0.5));

				if (away >= 1.5707963) return 0.0;

				float across = radius * sin(away);
				return POINT_SHARE * exp(-across * across) * (1.0 - radius / length_pixels) * smoothstep(1.0, 3.0, radius) / length_pixels;
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_star);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float log_pre_exposure = log2(pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r));
				float exposure = sample_texture(exposure_tex, float2(0.5)).r / exp2(log_pre_exposure);
				float adapting_log10 = (sample_texture(exposure_tex, float2(0.5)).b - 3.0) * 0.30103;
				float modulation_scale = (4.9 - 3.0 * tanh(0.4 * (adapting_log10 + 1.0))) / PUPIL_REFERENCE_MM;
				float degrees_per_pixel = 1.0 / star_data.pixels_per_degree;
				float4 ramp = float4(0.2, 0.8, 0.7 * MAX_DEGREES, MAX_DEGREES);
				float modulation_max = 1e9;
				float strength = star_data.strength;
				float blade_strength = 1.0;

				if (star_data.lens != 0) {
					float n = camera_settings(sample_texture(exposure_tex, float2(0.5)).r).y;
					modulation_scale = 1.0;
					degrees_per_pixel = degrees(1.0 / (star_data.pixels_per_mm * LENS_REFERENCE_MM * lens_aperture(n)));
					ramp = float4(2.0 * degrees_per_pixel, 6.0 * degrees_per_pixel, 0.5 * LENS_ANCHOR_DEGREES, 0.7 * LENS_ANCHOR_DEGREES);
					modulation_max = LENS_ANCHOR_DEGREES;
					dirt_degrees_per_pixel = degrees(1.0 / (star_data.pixels_per_mm * star_data.lens_effective_focal));

					if (star_data.lens_curvature < 1.0) blade_strength = (1.0 - lens_curvature_at(n)) / (1.0 - star_data.lens_curvature);
				}

				int2 tiles = texture_size(tile_sum_tex, 0);
				float2 per_tile = float2(size) / float2(tiles);
				int2 home = int2(float2(pos) / per_tile);
				float reach_pixels = star_data.points > 0 ? star_data.length_pixels : ramp.w / degrees_per_pixel;
				int reach = int(ceil(reach_pixels / min(per_tile.x, per_tile.y)));
				float solid_angle = pow(radians(degrees_per_pixel), 2.0);
				float3 star = float3(0.0);

				for (int ty = -reach; ty <= reach; ty++) {
					for (int tx = -reach; tx <= reach; tx++) {
						int2 tile = home + int2(tx, ty);

						if (any((tile < int2(0))) || any((tile >= tiles))) continue;

						float4 tile_sum = fetch_texel(tile_sum_tex, tile, 0);

						if (tile_sum.a * exposure < SOURCE_THRESHOLD) continue;

						float4 tile_center = fetch_texel(tile_centroid_tex, tile, 0);
						float2 offset = float2(pos) + 0.5 - (tile_center.xy * float2(size) + JITTER_SIGN * 0.5 * star_data.jitter);

						if (star_data.points > 0) {
							star += tile_sum.rgb * point_star(offset);
							continue;
						}

						float degrees = length(offset) * degrees_per_pixel;
						float fade = smoothstep(ramp.x, ramp.y, degrees) * (1.0 - smoothstep(ramp.z, ramp.w, degrees));

						if (star_data.lens != 0) fade /= max(tile_center.w, 1.0);

						if (fade <= 0.0) continue;

						float angle = atan2(offset.y, offset.x) / 6.2831853 + 0.5;
						float3 spread = sample_texture(spread_tex, float2((log(degrees) - SPREAD_LOG_MIN) / SPREAD_LOG_RANGE, 0.5)).rgb;
						float3 scaled_log = log(min(degrees * modulation_scale / CHANNEL_RATIO, float3(modulation_max)));
						float3 modulation = float3(
							sample_texture(modulation_tex, float2(angle, (scaled_log.r - PSF_LOG_MIN) / PSF_LOG_RANGE)).r,
							sample_texture(modulation_tex, float2(angle, (scaled_log.g - PSF_LOG_MIN) / PSF_LOG_RANGE)).r,
							sample_texture(modulation_tex, float2(angle, (scaled_log.b - PSF_LOG_MIN) / PSF_LOG_RANGE)).r
						);
						star += tile_sum.rgb * solid_angle * spread * max(modulation - 1.0, float3(0.0)) * fade * blade_strength;

						if (star_data.has_dirt != 0) star += tile_sum.rgb * dirt_star(offset) * fade;
					}
				}

				if (star_data.lens != 0 && star_data.has_sources != 0) {
					for (int s = 0; s < LENS_SOURCES; s++) {
						float3 energy = fetch_texel(lens_source_energy_tex, int2(s, 0), 0).rgb;

						if (luminance(energy) * exposure < SOURCE_THRESHOLD) continue;

						float4 source = fetch_texel(lens_source_position_tex, int2(s, 0), 0);
						float2 offset = float2(pos) + 0.5 - (source.xy * float2(size) + JITTER_SIGN * 0.5 * star_data.jitter);
						float degrees = length(offset) * degrees_per_pixel;
						float fade = smoothstep(ramp.z, ramp.w, degrees) * (1.0 - smoothstep(0.7 * LENS_FAR_DEGREES, LENS_FAR_DEGREES, degrees)) / max(source.z, 1.0);

						if (fade <= 0.0) continue;

						float angle = atan2(offset.y, offset.x) / 6.2831853 + 0.5;
						float3 spread = sample_texture(spread_tex, float2((log(degrees) - SPREAD_LOG_MIN) / SPREAD_LOG_RANGE, 0.5)).rgb;
						float3 scaled_log = log(min(degrees / CHANNEL_RATIO, float3(modulation_max)));
						float3 modulation = float3(
							sample_texture(modulation_tex, float2(angle, (scaled_log.r - PSF_LOG_MIN) / PSF_LOG_RANGE)).r,
							sample_texture(modulation_tex, float2(angle, (scaled_log.g - PSF_LOG_MIN) / PSF_LOG_RANGE)).r,
							sample_texture(modulation_tex, float2(angle, (scaled_log.b - PSF_LOG_MIN) / PSF_LOG_RANGE)).r
						);
						star += energy * solid_angle * spread * max(modulation - 1.0, float3(0.0)) * fade * blade_strength;

						if (star_data.has_dirt != 0) star += energy * dirt_star(offset) * fade;
					}
				}

				star *= strength;

				if (star_data.history_weight > 0.0) {
					float4 previous_clip = mul(float4(get_view_ray((float2(pos) + 0.5) / float2(size)), 1.0), mul(float4x4(float3x3(star_data.prev_view)), star_data.prev_projection));
					float2 previous_uv = previous_clip.xy / previous_clip.w * 0.5 + 0.5;

					if (previous_clip.w > 0.0 && all((previous_uv >= float2(0.0))) && all((previous_uv <= float2(1.0)))) {
						float2 uv = (float2(pos) + 0.5) / float2(size);
						float turned = length((uv - previous_uv) * float2(size));
						float travelled = length(matrix_inverse(star_data.prev_view)[3].xyz - star_data.inv_view[3].xyz);
						float still = (1.0 - smoothstep(TURN_STILL_PIXELS, 4.0 * TURN_STILL_PIXELS, turned)) * (1.0 - smoothstep(TRAVEL_STILL_METERS, 8.0 * TRAVEL_STILL_METERS, travelled));
						float4 history = sample_texture(history_tex, edge_clamp_uv(previous_uv, texture_size(history_tex, 0)));
						star = lerp(star, history.rgb * exp2(log_pre_exposure - history.a), star_data.history_weight * still);
					}
				}

				out_star[pos] = float4(star, log_pre_exposure);
			}
		]],
	},
}
