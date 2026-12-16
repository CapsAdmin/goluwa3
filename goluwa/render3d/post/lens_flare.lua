local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local exposure_model = import("goluwa/render3d/post/exposure.lua")
local eye_psf = import("goluwa/render3d/post/eye_psf.lua")
local eye_glare = import("goluwa/render3d/post/eye_glare.lua")
local engine = import("goluwa/render3d/post/filters/engine.lua")
local lens = import("goluwa/render3d/post/lens.lua")
local Texture = import("goluwa/render/texture.lua")
local ffi = require("ffi")
local TILE_SCALE = 1 / 32
local SOURCES = 16
local SELECT_THREADS = 256
local SOURCE_BINS = 64
local SOURCE_MIN_LOG2 = 4
local SOURCE_BIN_STOPS = 0.75
local STAR_SPREAD_ENTRIES = 256
local STAR_SPREAD_MIN_DEGREES = 0.05
local STAR_SPREAD_MAX_DEGREES = 30
local TRACE_ROWS = lens.TRACE_SOURCES * lens.MAX_GHOSTS * 3
local TRACE_QUADS = (lens.TRACE_GRID - 1) * (lens.TRACE_GRID - 1)
local MIN_CELL_PIXELS = 0.25
local MAX_INSTANCES = SOURCES * lens.MAX_GHOSTS
local INSTANCE_TEXELS = 4
local VISIBLE_IRRADIANCE = 1e-4
local PRIMITIVES_PER_ROW = 512
local PRIMITIVE_ROWS = 64
local PSF_THREADS = 256
local BLOOM_MAX_GAUSSIANS = 24
local BLOOM_MIN_PIXELS = 1.5
local lens_flare = {}
lens_flare.SOURCES = SOURCES
lens_flare.BLOOM_MAX_GAUSSIANS = BLOOM_MAX_GAUSSIANS
lens_flare.STAR_SPREAD_ENTRIES = STAR_SPREAD_ENTRIES
lens_flare.STAR_SPREAD_MIN_DEGREES = STAR_SPREAD_MIN_DEGREES
lens_flare.STAR_SPREAD_MAX_DEGREES = STAR_SPREAD_MAX_DEGREES

function lens_flare.GetEffectiveFocalLength(built)
	local size = render.GetRenderImageSize()
	return lens.GetFrameHalfHeight(built, size.x, size.y) / math.tan(render3d.GetCamera():GetFOV() / 2)
end

function lens_flare.WriteLensBlock(self, block, built)
	lens.WriteBlock(block, built, self:GetTextureIndex(lens_flare.GetTextures(built).aperture))
	block.lens_effective_focal = lens_flare.GetEffectiveFocalLength(built)
	return block
end

function lens_flare.GetLens()
	return lens.GetBuilt()
end

local function make_texture(width, height, format, data, wrap_s)
	return Texture.New{
		width = width,
		height = height,
		format = format,
		buffer = data,
		image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = wrap_s or "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

do
	local optics_textures = setmetatable({}, {__mode = "k"})
	local aperture = {}

	function lens_flare.GetTextures(built)
		local optics = getmetatable(built).__index
		local found = optics_textures[optics]

		if not found then
			found = {
				ghosts = make_texture(lens.GHOST_TEXELS, lens.MAX_GHOSTS, "r32g32b32a32_sfloat", optics.ghost_data),
				surfaces = make_texture(3, optics.table_height, "r32g32b32a32_sfloat", optics.table_data),
				warp = make_texture(lens.WARP_ENTRIES, 1, "r32g32b32a32_sfloat", optics.warp),
				chief = make_texture(lens.VIGNETTE_FIELDS, 1, "r32_sfloat", optics.vignette_chief),
			}
			optics_textures[optics] = found
		end

		if aperture.built ~= built then
			if aperture.texture then
				aperture.texture:Upload{width = lens.APERTURE_ENTRIES, height = 1, buffer = built.polygon}
			else
				aperture.texture = make_texture(lens.APERTURE_ENTRIES, 1, "r32_sfloat", built.polygon, "repeat")
				aperture.vignette = make_texture(
					lens.VIGNETTE_FIELDS,
					lens.VIGNETTE_APERTURES,
					"r32_sfloat",
					ffi.new("float[?]", lens.VIGNETTE_FIELDS * lens.VIGNETTE_APERTURES)
				)
			end

			aperture.built = built
			aperture.vignette_ready = false
		end

		found.aperture = aperture.texture
		found.vignette = aperture.vignette
		return found
	end

	function lens_flare.IsVignetteReady(built)
		lens_flare.GetTextures(built)
		return aperture.vignette_ready
	end

	function lens_flare.MarkVignetteReady()
		aperture.vignette_ready = true
	end

	local psf = {}

	local function get_targets(kind)
		local targets = psf[kind]

		if targets then return targets end

		targets = {
			modulation = make_texture(
				eye_psf.ANGLES,
				eye_psf.RADII,
				"r32_sfloat",
				ffi.new("float[?]", eye_psf.ANGLES * eye_psf.RADII),
				"repeat"
			),
			spread = make_texture(
				STAR_SPREAD_ENTRIES,
				1,
				"r32g32b32a32_sfloat",
				ffi.new("float[?]", STAR_SPREAD_ENTRIES * 4)
			),
		}
		psf[kind] = targets
		return targets
	end

	function lens_flare.GetStarTextures()
		return get_targets("star")
	end

	local function get_dirt_key()
		local dust, scratches = lens.Get("lens.dust"), lens.Get("lens.scratches")

		if dust <= 0 and scratches <= 0 then return nil end

		return lens.Get("lens.seed") .. "/" .. dust .. "/" .. scratches
	end

	function lens_flare.GetDirtTextures()
		if not get_dirt_key() then return nil end

		return get_targets("dirt")
	end

	function lens_flare.GetPSFTexture(name)
		local found = psf[name]

		if found then return found end

		if name == "field" then
			found = make_texture(eye_psf.GRID, eye_psf.GRID, "r32g32_sfloat")
		elseif name == "row_energy" then
			found = make_texture(eye_psf.GRID, 1, "r32_sfloat")
		elseif name == "raw" then
			found = make_texture(eye_psf.ANGLES, eye_psf.RADII, "r32_sfloat")
		elseif name == "ring_means" then
			found = make_texture(eye_psf.RADII, 1, "r32_sfloat")
		elseif name == "primitives" then
			found = make_texture(
				PRIMITIVES_PER_ROW * 2,
				PRIMITIVE_ROWS,
				"r32g32b32a32_sfloat",
				ffi.new("float[?]", PRIMITIVES_PER_ROW * 2 * PRIMITIVE_ROWS * 4)
			)
		end

		psf[name] = found
		return found
	end

	local job_serial, job

	function lens_flare.GetPSFJob()
		if job_serial == render.frame_serial then return job end

		job_serial = render.frame_serial
		job = nil
		local built = lens_flare.GetLens()

		if not built then return nil end

		local star = get_targets("star")

		if star.key ~= built.aperture_key then
			job = {kind = "star", key = built.aperture_key, built = built, targets = star}
			return job
		end

		local dirt_key = get_dirt_key()
		local dirt = dirt_key and get_targets("dirt")

		if dirt and dirt.key ~= dirt_key then
			local data, count = lens.BuildDirtPrimitives(lens.Get("lens.seed"), lens.Get("lens.dust"), lens.Get("lens.scratches"))
			count = math.min(count, PRIMITIVES_PER_ROW * PRIMITIVE_ROWS)
			local padded = ffi.new("float[?]", PRIMITIVES_PER_ROW * 2 * PRIMITIVE_ROWS * 4)
			ffi.copy(padded, data, count * 8 * 4)
			lens_flare.GetPSFTexture("primitives"):Upload{
				width = PRIMITIVES_PER_ROW * 2,
				height = PRIMITIVE_ROWS,
				buffer = padded,
			}
			job = {kind = "dirt", key = dirt_key, targets = dirt, count = count}
		end

		return job
	end
end

local function is_ghosts_enabled()
	return lens_flare.GetLens() ~= nil and lens.Get("lens.ghosts")
end

local function is_traced_enabled()
	return is_ghosts_enabled() and lens.Get("lens.ray_traced_ghosts")
end

local function is_sources_enabled()
	if not lens_flare.GetLens() then return false end

	local rays = import("goluwa/render3d/post/filters/engine.lua").star_rays
	return lens.Get("lens.ghosts") or rays:IsOn() and rays:Get("shape") == "lens"
end

local function get_attachment(name, attachment)
	return function()
		local pipeline = render3d.pipelines[name]
		return pipeline and
			pipeline.framebuffers and
			pipeline:GetFramebuffer():GetAttachment(attachment) or
			nil
	end
end

function lens_flare.GetGhostTexture()
	if not is_ghosts_enabled() then return nil end

	return get_attachment("lens_ghosts", 1)()
end

function lens_flare.GetTracedGhostTexture()
	if not is_traced_enabled() then return nil end

	return get_attachment("lens_ghost_raster", 1)()
end

function lens_flare.GetSourceTextures()
	if not is_sources_enabled() then return nil end

	return get_attachment("lens_sources", 1)(), get_attachment("lens_sources", 2)()
end

local function get_exposure_texture()
	return post_source.GetExposureTexture()
end

local function get_lens_texture(name)
	return function()
		local built = lens_flare.GetLens()
		return built and lens_flare.GetTextures(built)[name]
	end
end

local function write_lens_block(self, block)
	exposure_model.WriteCameraBlock(block)
	lens_flare.WriteLensBlock(self, block, lens_flare.GetLens())
	block.ghost_intensity = lens.Get("lens.ghost_intensity")
	block.traced = is_traced_enabled() and 1 or 0
	return block
end

local lens_data_block = {
	render3d.camera_block,
	exposure_model.camera_block,
	lens.block,
	{"ghost_intensity", "float"},
	{"traced", "int"},
}
local RAY_GLSL = [[
			static const float3 CHANNEL_WAVELENGTH = float3(]] .. table.concat(eye_glare.CHANNEL_WAVELENGTH, ".0, ") .. [[.0);
			static const float DESIGN_WAVELENGTH = ]] .. string.format("%.1f", lens.DESIGN_WAVELENGTH) .. [[;
			static const float BAND_HALF_WIDTH = 20.0;
			static int surface_count;
			static int channel;
			static float4 coating0;
			static float4 coating1;
			static float3 ray_p;
			static float3 ray_d;
			static float3 ray_n;
			static float transmission;
			static float clearance;
			static float2 stop_q;
			static bool stop_seen;
			static bool alive;
			static float stop_radius;

			float4 surface_shape(int k) {
				return fetch_texel(surface_tex, int2(0, k - 1), 0);
			}

			float2 surface_decenter(int k) {
				return fetch_texel(surface_tex, int2(2, k - 1), 0).xy;
			}

			float medium_index(int k) {
				return k == 0 ? 1.0 : fetch_texel(surface_tex, int2(1, k - 1), 0)[channel];
			}

			bool is_coated(int k) {
				return fetch_texel(surface_tex, int2(1, k - 1), 0).w > 0.5;
			}

			float2 complex_div(float2 a, float2 b) {
				return float2(a.x * b.x + a.y * b.y, a.y * b.x - a.x * b.y) / dot(b, b);
			}

			float stack_reflectance(float sin_air, float n_glass, float wavelength, bool p_polarized) {
				float cos_air = sqrt(max(1.0 - sin_air * sin_air, 1e-8));
				float eta_air = p_polarized ? 1.0 / cos_air : cos_air;
				float2 m11 = float2(1.0, 0.0);
				float2 m12 = float2(0.0);
				float2 m21 = float2(0.0);
				float2 m22 = float2(1.0, 0.0);
				int layers = int(coating1.w + 0.5);

				for (int l = 0; l < layers; l++) {
					float2 layer = l == 0 ? coating0.xy : (l == 1 ? coating0.zw : coating1.xy);
					float cos_layer = sqrt(max(1.0 - sin_air * sin_air / (layer.x * layer.x), 1e-8));
					float eta = p_polarized ? layer.x / cos_layer : layer.x * cos_layer;
					float phase = 6.2831853 * layer.y * DESIGN_WAVELENGTH / wavelength * cos_layer;
					float c = cos(phase);
					float s = sin(phase);
					float2 a11 = m11 * c + float2(-m12.y, m12.x) * (eta * s);
					float2 a12 = float2(-m11.y, m11.x) * (s / eta) + m12 * c;
					float2 a21 = m21 * c + float2(-m22.y, m22.x) * (eta * s);
					float2 a22 = float2(-m21.y, m21.x) * (s / eta) + m22 * c;
					m11 = a11;
					m12 = a12;
					m21 = a21;
					m22 = a22;
				}

				float cos_glass = sqrt(max(1.0 - sin_air * sin_air / (n_glass * n_glass), 1e-8));
				float eta_glass = p_polarized ? n_glass / cos_glass : n_glass * cos_glass;
				float2 b = m11 + m12 * eta_glass;
				float2 c = m21 + m22 * eta_glass;
				float2 r = complex_div(eta_air * b - c, eta_air * b + c);
				return dot(r, r);
			}

			float interface_reflectance(int k, float n1, float n2, float cos_i) {
				float sin_i = sqrt(max(1.0 - cos_i * cos_i, 0.0));

				if (is_coated(k)) {
					float sin_air = n1 * sin_i;

					if (sin_air >= 1.0) return 1.0;

					float n_glass = max(n1, n2);
					float wavelength = CHANNEL_WAVELENGTH[channel];
					return 0.25 * (
						stack_reflectance(sin_air, n_glass, wavelength - BAND_HALF_WIDTH, false) +
						stack_reflectance(sin_air, n_glass, wavelength - BAND_HALF_WIDTH, true) +
						stack_reflectance(sin_air, n_glass, wavelength + BAND_HALF_WIDTH, false) +
						stack_reflectance(sin_air, n_glass, wavelength + BAND_HALF_WIDTH, true)
					);
				}

				float sin_t = n1 / n2 * sin_i;

				if (sin_t >= 1.0) return 1.0;

				float cos_t = sqrt(1.0 - sin_t * sin_t);
				float rs = (n1 * cos_i - n2 * cos_t) / (n1 * cos_i + n2 * cos_t);
				float rp = (n1 * cos_t - n2 * cos_i) / (n1 * cos_t + n2 * cos_i);
				return 0.5 * (rs * rs + rp * rp);
			}

			void hit_surface(int k) {
				float4 shape = surface_shape(k);
				float2 decenter = surface_decenter(k);

				if (shape.x == 0.0) {
					ray_p += (shape.y - ray_p.z) / ray_d.z * ray_d;
					ray_n = float3(0.0, 0.0, ray_d.z > 0.0 ? -1.0 : 1.0);
				} else {
					float3 center = float3(decenter, shape.y + shape.x);
					float3 oc = ray_p - center;
					float b = dot(oc, ray_d);
					float disc = b * b - (dot(oc, oc) - shape.x * shape.x);

					if (disc < 0.0) {
						alive = false;
						return;
					}

					float t = -b - sqrt(disc);

					if ((ray_p.z + t * ray_d.z - center.z) * shape.x >= 0.0) t = -b + sqrt(disc);

					ray_p += t * ray_d;
					ray_n = (ray_p - center) / shape.x;

					if (dot(ray_n, ray_d) > 0.0) ray_n = -ray_n;
				}

				float r = length(ray_p.xy - decenter);

				if (shape.w > 1.5) return;

				if (shape.w > 0.5) {
					if (!stop_seen) {
						stop_seen = true;
						stop_q = -ray_p.xy / stop_radius;
					} else {
						clearance = min(clearance, (stop_radius - r) / stop_radius);
					}
				} else {
					clearance = min(clearance, (shape.z - r) / shape.z);
				}
			}

			void refract_at(int k, float n1, float n2) {
				hit_surface(k);

				if (!alive || surface_shape(k).w > 1.5 || n1 == n2) return;

				float cos_i = -dot(ray_n, ray_d);
				transmission *= 1.0 - interface_reflectance(k, n1, n2, cos_i);
				float eta = n1 / n2;
				float k2 = 1.0 - eta * eta * (1.0 - cos_i * cos_i);

				if (k2 < 0.0) {
					alive = false;
					return;
				}

				ray_d = normalize(eta * ray_d + (eta * cos_i - sqrt(k2)) * ray_n);
			}

			void reflect_at(int k, float n1, float n2) {
				hit_surface(k);

				if (!alive) return;

				transmission *= surface_shape(k).w > 1.5 ? fetch_texel(surface_tex, int2(1, k - 1), 0)[channel] : interface_reflectance(k, n1, n2, -dot(ray_n, ray_d));
				ray_d = reflect(ray_d, ray_n);
			}

]]

local function write_target_size(block)
	local target = render3d.pipelines.lens_ghosts:GetFramebuffer():GetAttachment(1)
	block.target_size[0] = target:GetWidth()
	block.target_size[1] = target:GetHeight()
end

local raster_block = {
	Name = "raster_data",
	Block = {
		lens_data_block,
		{"target_size", "vec2"},
		{"position_tex", "int"},
		{"stop_tex", "int"},
		{"energy_tex", "int"},
		{"source_position_tex", "int"},
		{"ghost_tex", "int"},
		{"exposure_tex", "int"},
	},
	Write = function(self, block)
		write_lens_block(self, block)
		write_target_size(block)
		block.position_tex = self:GetTextureIndex(get_attachment("lens_ghost_trace", 1)())
		block.stop_tex = self:GetTextureIndex(get_attachment("lens_ghost_trace", 2)())
		block.energy_tex = self:GetTextureIndex(get_attachment("lens_sources", 2)())
		block.source_position_tex = self:GetTextureIndex(get_attachment("lens_sources", 1)())
		block.ghost_tex = self:GetTextureIndex(lens_flare.GetTextures(lens_flare.GetLens()).ghosts)
		block.exposure_tex = self:GetTextureIndex(get_exposure_texture())
		return block
	end,
}
local trace_glsl = [[
	static const int GRID = ]] .. lens.TRACE_GRID .. [[;
	static const int MAX_GHOSTS = ]] .. lens.MAX_GHOSTS .. [[;
	static const int TRACE_SOURCES = ]] .. lens.TRACE_SOURCES .. [[;
	static const float TRACE_EXTENT = ]] .. string.format("%.3f", lens.TRACE_EXTENT) .. [[;
	static const float TRACE_MIN_RADIUS = ]] .. string.format("%.3f", lens.TRACE_MIN_RADIUS) .. [[;
	static const float2 JITTER_SIGN = float2(-1.0, -1.0);

	bool ghost_is_traced(int source, float scale, float stop_pixels, int traced, float diffraction_order) {
		return traced != 0 && diffraction_order < 0.5 && source < TRACE_SOURCES && abs(scale) * stop_pixels >= TRACE_MIN_RADIUS;
	}
]]

function lens_flare.GetBloomWeightsTexture()
	-- the eye's glare takes the lens's place
	if not lens_flare.GetLens() or engine.eye_glare:IsOn() then return nil end

	return get_attachment("lens_bloom_weights", 1)()
end

local function psf_texture(name)
	return function()
		return lens_flare.GetPSFTexture(name)
	end
end

local function psf_target(name)
	return function()
		return lens_flare.GetPSFJob().targets[name]
	end
end

local function psf_pass(config)
	local groups = config.groups
	local finish = config.finish
	config.groups = nil
	config.finish = nil
	config.TimingGroup = "lens psf"
	config.ComputePass = true
	config.ColorFormat = {{"r32_sfloat", {config.Name, "r"}}}
	config.FramebufferCount = 1
	config.FramebufferSize = {x = 1, y = 1}
	config.LocalSize = config.LocalSize or {x = PSF_THREADS, y = 1, z = 1}
	config.IsEnabled = config.IsEnabled or function()
		return lens_flare.GetPSFJob() ~= nil
	end
	config.Block = config.Block or {{"unused", "int"}}
	config.Write = config.Write or function(self, block)
		return block
	end
	config.OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		local x, y = groups()
		self.pipeline:Dispatch(cmd, x, y, 1, desc, self.dynamic_offsets)

		if finish then finish() end
	end
	return config
end

local PSF_GLSL = [[
	static const int N = ]] .. eye_psf.GRID .. [[;
	static const uint LOG_N = ]] .. math.floor(math.log(eye_psf.GRID) / math.log(2) + 0.5) .. [[u;
	static const int THREADS = ]] .. PSF_THREADS .. [[;
	static const int ANGLES = ]] .. eye_psf.ANGLES .. [[;
	static const int RADII = ]] .. eye_psf.RADII .. [[;
	static const float LOG_MIN = ]] .. string.format("%.9f", math.log(eye_psf.MIN_DEGREES)) .. [[;
	static const float RING_STEP = ]] .. string.format(
		"%.9f",
		(math.log(eye_psf.GetMaxDegrees()) - math.log(eye_psf.MIN_DEGREES)) / eye_psf.RADII
	) .. [[;
	static const float DEGREES_PER_TEXEL = ]] .. string.format("%.12f", eye_psf.GetDegreesPerTexel()) .. [[;
]]

local function fft_pass(name, columns)
	return psf_pass{
		Name = name,
		groups = function()
			return eye_psf.GRID, 1
		end,
		StorageImages = {
			{
				Name = "field",
				Format = "rg32f",
				GetTexture = psf_texture("field"),
				DstStage = "compute",
			},
			{
				Name = "row_energy",
				Format = "r32f",
				GetTexture = psf_texture("row_energy"),
				DstStage = "compute",
			},
		},
		Shader = [[
									static const bool COLUMNS = ]] .. tostring(columns) .. [[;
			groupshared float2 data[]] .. eye_psf.GRID .. [[];
		]] .. PSF_GLSL .. [[
			void main() {
				int line = int(workgroup_id.x);
				int t = int(workgroup_thread_id.x);

				for (int e = t; e < N; e += THREADS) {
					int2 p = COLUMNS ? int2(line, e) : int2(e, line);
					float2 v = field[p].xy;

					if (!COLUMNS && ((p.x + p.y) & 1) != 0) v = -v;

					data[int(reversebits(uint(e)) >> (32u - LOG_N))] = v;
				}

				GroupMemoryBarrierWithGroupSync();

				if (!COLUMNS && t == 0) {
					float sum = 0.0;

					for (int e = 0; e < N; e++) sum += dot(data[e], data[e]);

					row_energy[int2(line, 0)] = float4(sum);
				}

				GroupMemoryBarrierWithGroupSync();

				for (uint s = 0u; s < LOG_N; s++) {
					int half_size = 1 << s;

					for (int k = t; k < N / 2; k += THREADS) {
						int j = k & (half_size - 1);
						int i0 = ((k >> s) << (s + 1u)) + j;
						int i1 = i0 + half_size;
						float angle = -3.14159265358979 * float(j) / float(half_size);
						float2 w = float2(cos(angle), sin(angle));
						float2 a = data[i0];
						float2 b = data[i1];
						float2 wb = float2(w.x * b.x - w.y * b.y, w.x * b.y + w.y * b.x);
						data[i0] = a + wb;
						data[i1] = a - wb;
					}

					GroupMemoryBarrierWithGroupSync();
				}

				for (int e = t; e < N; e += THREADS) {
					field[COLUMNS ? int2(line, e) : int2(e, line)] = float4(data[e], 0.0, 0.0);
				}
			}
		]],
	}
end

lens_flare.psf_passes = {
	psf_pass{
		Name = "lens_vignette",
		LocalSize = {x = 8, y = 8, z = 1},
		IsEnabled = function()
			local built = lens_flare.GetLens()
			return built ~= nil and not lens_flare.IsVignetteReady(built)
		end,
		groups = function()
			return math.ceil(lens.VIGNETTE_FIELDS / 8),
			math.ceil(lens.VIGNETTE_APERTURES / 8)
		end,
		finish = lens_flare.MarkVignetteReady,
		StorageImages = {
			{
				Name = "out_vignette",
				Format = "r32f",
				Access = "writeonly",
				GetTexture = function()
					return lens_flare.GetTextures(lens_flare.GetLens()).vignette
				end,
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "surface_tex", GetTexture = get_lens_texture("surfaces")},
			{Name = "chief_tex", GetTexture = get_lens_texture("chief")},
		},
		UniformBuffers = {
			{
				Name = "vignette_data",
				Block = {lens.block},
				Write = function(self, block)
					return lens_flare.WriteLensBlock(self, block, lens_flare.GetLens())
				end,
			},
		},
		Shader = [[
												static const int2 SIZE = int2(]] .. lens.VIGNETTE_FIELDS .. [[, ]] .. lens.VIGNETTE_APERTURES .. [[);
			static const int GRID = 24;
			static const float EXTENT = 1.6;
		]] .. lens.GetGLSL("vignette_data") .. RAY_GLSL .. [[
			static float slope;

			void start_ray(float2 entrance) {
				ray_p = float3(entrance - float2(slope, 0.0), -1.0);
				ray_d = normalize(float3(slope, 0.0, 1.0));
				transmission = 1.0;
				clearance = 1.0;
				stop_q = float2(0.0);
				stop_seen = false;
				alive = true;
			}

			bool stop_point(float2 entrance, out float2 point) {
				start_ray(entrance);

				for (int k = 1; k <= surface_count && alive && !stop_seen; k++) refract_at(k, medium_index(k - 1), medium_index(k));

				point = -stop_q * stop_radius;
				return alive && stop_seen;
			}

			void main() {
				int2 pos = int2(thread_id.xy);

				if (pos.x >= SIZE.x || pos.y >= SIZE.y) return;

				float n = vignette_data.lens_aperture_min * pow(LENS_APERTURE_MAX / vignette_data.lens_aperture_min, float(pos.y) / float(SIZE.y - 1));
				float curvature = lens_curvature_at(n);
				stop_radius = lens_stop_radius(n);
				channel = 1;
				surface_count = texture_size(surface_tex, 0).y - 1;
				coating0 = fetch_texel(surface_tex, int2(0, surface_count), 0);
				coating1 = fetch_texel(surface_tex, int2(1, surface_count), 0);
				slope = float(pos.x) / float(SIZE.x - 1) * vignette_data.lens_corner_tan;
				float2 chief = float2(fetch_texel(chief_tex, int2(pos.x, 0), 0).r, 0.0);
				float step_size = 0.01 * stop_radius / abs(vignette_data.lens_main_a1);
				float2 center, along_x, along_y;
				float2 jacobian = float2(vignette_data.lens_main_a1);
				float2 stop_center = float2(0.0);

				if (stop_point(chief, center) && stop_point(chief + float2(step_size, 0.0), along_x) && stop_point(chief + float2(0.0, step_size), along_y)) {
					jacobian = float2(along_x.x - center.x, along_y.y - center.y) / step_size;
					stop_center = center;
				}
				float inside = 0.0;
				float passed = 0.0;

				for (int gy = 0; gy < GRID; gy++) {
					for (int gx = 0; gx < GRID; gx++) {
						float2 a = ((float2(gx, gy) + 0.5) / float(GRID) * 2.0 - 1.0) * EXTENT;

						if (lens_shape_distance(a, curvature) > 0.0) continue;

						inside += 1.0;
						start_ray(chief + (a * stop_radius - stop_center) / jacobian);

						for (int k = 1; k <= surface_count && alive; k++) refract_at(k, medium_index(k - 1), medium_index(k));

						if (alive && stop_seen && clearance >= 0.0 && lens_shape_distance(-stop_q, curvature) <= 0.0) passed += 1.0;
					}
				}

				out_vignette[pos] = float4(passed / max(inside, 1.0));
			}
		]],
	},
	psf_pass{
		Name = "lens_psf_field",
		LocalSize = {x = 8, y = 8, z = 1},
		groups = function()
			return eye_psf.GRID / 8, eye_psf.GRID / 8
		end,
		StorageImages = {
			{
				Name = "field",
				Format = "rg32f",
				Access = "writeonly",
				GetTexture = psf_texture("field"),
				DstStage = "compute",
			},
		},
		Block = {
			{"aperture", "int"},
			{"aperture_tex", "int"},
			{"curvature", "float"},
			{"scale", "float"},
			{"radius", "float"},
		},
		Write = function(self, block)
			local job = lens_flare.GetPSFJob()
			block.aperture = job.kind == "star" and 1 or 0

			if job.kind == "star" then
				local built = job.built
				block.aperture_tex = self:GetTextureIndex(lens_flare.GetTextures(built).aperture)
				block.curvature = built.curvature
				block.scale = math.sqrt(math.pi / lens.GetShapeArea(built, built.curvature))
				block.radius = eye_psf.PUPIL_DIAMETER / 2 / eye_psf.SAMPLE_SPACING
			end

			return block
		end,
		Shader = [[
					]] .. PSF_GLSL .. [[
			void main() {
				int2 pos = int2(thread_id.xy);
				float value = 1.0;

				if (compute.aperture != 0) {
					value = 0.0;

					for (int sy = 0; sy < 2; sy++) {
						for (int sx = 0; sx < 2; sx++) {
							float2 q = (float2(pos) + float2(sx, sy) * 0.5 - 0.25 - float(N / 2)) / compute.radius;

							if (dot(q, q) > 2.6) continue;

							float polygon = sample_texture(TEXTURE(compute.aperture_tex), float2(atan2(q.y, q.x) / 6.2831853, 0.5)).r;

							if (length(q) <= compute.scale * lerp(polygon, 1.0, compute.curvature)) value += 0.25;
						}
					}
				}

				field[pos] = float4(value, 0.0, 0.0, 0.0);
			}
		]],
	},
	psf_pass{
		Name = "lens_psf_dirt",
		IsEnabled = function()
			local job = lens_flare.GetPSFJob()
			return job ~= nil and job.kind == "dirt" and job.count > 0
		end,
		groups = function()
			return lens_flare.GetPSFJob().count, 1
		end,
		StorageImages = {
			{
				Name = "field",
				Format = "rg32f",
				GetTexture = psf_texture("field"),
				DstStage = "compute",
			},
		},
		SampledImages = {{Name = "primitives", GetTexture = psf_texture("primitives")}},
		Shader = [[
									static const int PER_ROW = ]] .. PRIMITIVES_PER_ROW .. [[;
		]] .. PSF_GLSL .. [[
			void main() {
				int index = int(workgroup_id.x);
				int2 base = int2((index % PER_ROW) * 2, index / PER_ROW);
				float4 a = fetch_texel(primitives, base, 0);
				float4 b = fetch_texel(primitives, base + int2(1, 0), 0);
				bool line = a.x > 0.5;
				float2 start = a.yz;
				float2 end_point = line ? start + b.xy * a.w : start;
				float reach = line ? b.z : a.w;
				int2 low = int2(floor(min(start, end_point) - reach - 1.0));
				int2 high = int2(ceil(max(start, end_point) + reach + 1.0));
				int width = high.x - low.x + 1;
				int count = width * (high.y - low.y + 1);

				for (int i = int(workgroup_thread_id.x); i < count; i += THREADS) {
					int2 texel = low + int2(i % width, i / width);
					float2 d = float2(texel) - start;
					float along = dot(d, b.xy);
					bool inside = line ? abs(d.x * b.y - d.y * b.x) < 0.5 * b.z && along >= 0.0 && along <= a.w : dot(d, d) <= a.w * a.w;

					if (!inside) continue;

					int2 wrapped = (texel + int2(4 * N)) % N;
					float current = field[wrapped].r;
					field[wrapped] = float4(line ? current * b.w : 0.0, 0.0, 0.0, 0.0);
				}
			}
		]],
	},
	fft_pass("lens_psf_rows", false),
	fft_pass("lens_psf_columns", true),
	psf_pass{
		Name = "lens_psf_polar",
		LocalSize = {x = 8, y = 8, z = 1},
		groups = function()
			return eye_psf.ANGLES / 8, math.ceil(eye_psf.RADII / 8)
		end,
		StorageImages = {
			{
				Name = "raw",
				Format = "r32f",
				Access = "writeonly",
				GetTexture = psf_texture("raw"),
				DstStage = "compute",
			},
			{
				Name = "field",
				Format = "rg32f",
				Access = "readonly",
				GetTexture = psf_texture("field"),
				DstStage = "compute",
			},
		},
		Shader = [[
								]] .. PSF_GLSL .. [[
			float power_at(int x, int y) {
				float2 v = field[int2(x, y)].xy;
				return dot(v, v);
			}

			void main() {
				int2 pos = int2(thread_id.xy);

				if (pos.y >= RADII) return;

				float value = 0.0;

				for (int radial = 0; radial < 4; radial++) {
					float texels = exp(LOG_MIN + (float(pos.y) + (float(radial) + 0.5) / 4.0) * RING_STEP) / DEGREES_PER_TEXEL;

					for (int sub = 0; sub < 4; sub++) {
						float angle = (float(pos.x) + (float(sub) + 0.5) / 4.0) / float(ANGLES) * 6.2831853;
						float2 f = float2(N / 2) + float2(cos(angle), sin(angle)) * texels;
						int2 c = int2(floor(f));
						float2 t = f - float2(c);
						value += lerp(
							lerp(power_at(c.x, c.y), power_at(c.x + 1, c.y), t.x),
							lerp(power_at(c.x, c.y + 1), power_at(c.x + 1, c.y + 1), t.x),
							t.y
						);
					}
				}

				raw[pos] = float4(value);
			}
		]],
	},
	psf_pass{
		Name = "lens_psf_rings",
		groups = function()
			return eye_psf.RADII, 1
		end,
		StorageImages = {
			{
				Name = "modulation",
				Format = "r32f",
				Access = "writeonly",
				GetTexture = psf_target("modulation"),
				DstStage = "compute",
			},
			{
				Name = "raw",
				Format = "r32f",
				Access = "readonly",
				GetTexture = psf_texture("raw"),
				DstStage = "compute",
			},
			{
				Name = "ring_means",
				Format = "r32f",
				Access = "writeonly",
				GetTexture = psf_texture("ring_means"),
				DstStage = "compute",
			},
		},
		Shader = [[
												static const float PREFILTER_DEGREES = ]] .. string.format("%.6f", lens.STAR_PREFILTER_DEGREES) .. [[;
			groupshared float prefix[]] .. (
				eye_psf.ANGLES + 1
			) .. [[];
		]] .. PSF_GLSL .. [[
			float window_sum(int start, int count, float total) {
				int s = start + ANGLES;
				int e = s + count;
				return float(e / ANGLES) * total + prefix[e % ANGLES] - float(s / ANGLES) * total - prefix[s % ANGLES];
			}

			void main() {
				int ring = int(workgroup_id.x);
				int t = int(workgroup_thread_id.x);

				if (t == 0) {
					prefix[0] = 0.0;

					for (int i = 0; i < ANGLES; i++) prefix[i + 1] = prefix[i] + raw[int2(i, ring)].r;
				}

				GroupMemoryBarrierWithGroupSync();

				float total = prefix[ANGLES];
				float mean = total / float(ANGLES);
				float degrees = exp(LOG_MIN + (float(ring) + 0.5) * RING_STEP);
				int width = clamp(int(floor(PREFILTER_DEGREES * float(ANGLES) / (6.2831853 * degrees) + 0.5)), 1, ANGLES);

				for (int angle = t; angle < ANGLES; angle += THREADS) {
					float value = window_sum(angle - width / 2, width, total) / float(width);
					modulation[int2(angle, ring)] = float4(mean > 0.0 ? value / mean : 1.0);
				}

				if (t == 0) ring_means[int2(ring, 0)] = float4(mean / 16.0);
			}
		]],
	},
	psf_pass{
		Name = "lens_psf_spread",
		groups = function()
			return 1, 1
		end,
		finish = function()
			local job = lens_flare.GetPSFJob()
			job.targets.key = job.key
		end,
		StorageImages = {
			{
				Name = "spread",
				Format = "rgba32f",
				Access = "writeonly",
				GetTexture = psf_target("spread"),
				DstStage = "compute",
			},
			{
				Name = "ring_means",
				Format = "r32f",
				Access = "readonly",
				GetTexture = psf_texture("ring_means"),
				DstStage = "compute",
			},
			{
				Name = "row_energy",
				Format = "r32f",
				Access = "readonly",
				GetTexture = psf_texture("row_energy"),
				DstStage = "compute",
			},
		},
		Shader = [[
												static const int ENTRIES = ]] .. STAR_SPREAD_ENTRIES .. [[;
			static const float SPREAD_LOG_MIN = ]] .. string.format("%.9f", math.log(STAR_SPREAD_MIN_DEGREES)) .. [[;
			static const float SPREAD_LOG_RANGE = ]] .. string.format("%.9f", math.log(STAR_SPREAD_MAX_DEGREES) - math.log(STAR_SPREAD_MIN_DEGREES)) .. [[;
			static const float ANCHOR = ]] .. string.format("%.6f", lens.GetStarAnchorDegrees()) .. [[;
			static const float TEXEL_RADIANS = ]] .. string.format("%.12e", math.rad(eye_psf.GetDegreesPerTexel())) .. [[;
			static const float3 CHANNEL_RATIO = float3(]] .. string.format(
				"%.6f, %.6f, %.6f",
				eye_glare.CHANNEL_WAVELENGTH[1] / eye_glare.REFERENCE_WAVELENGTH,
				eye_glare.CHANNEL_WAVELENGTH[2] / eye_glare.REFERENCE_WAVELENGTH,
				eye_glare.CHANNEL_WAVELENGTH[3] / eye_glare.REFERENCE_WAVELENGTH
			) .. [[);
			groupshared float total;
		]] .. PSF_GLSL .. [[
			float ring_mean(float degrees) {
				float ring = (log(degrees) - LOG_MIN) / RING_STEP - 0.5;

				if (ring <= 0.0) return ring_means[int2(0, 0)].r;

				int low = min(int(floor(ring)), RADII - 2);
				return lerp(ring_means[int2(low, 0)].r, ring_means[int2(low + 1, 0)].r, ring - float(low));
			}

			void main() {
				int i = int(workgroup_thread_id.x);

				if (i == 0) {
					float sum = 0.0;

					for (int r = 0; r < N; r++) sum += row_energy[int2(r, 0)].r;

					total = sum * float(N) * float(N);
				}

				GroupMemoryBarrierWithGroupSync();

				if (i >= ENTRIES) return;

				float degrees = exp(SPREAD_LOG_MIN + (float(i) + 0.5) / float(ENTRIES) * SPREAD_LOG_RANGE);
				float3 value;

				for (int c = 0; c < 3; c++) {
					float ratio = CHANNEL_RATIO[c];
					float scaled = degrees / ratio;
					float mean = scaled <= ANCHOR ? ring_mean(scaled) : ring_mean(ANCHOR) * pow(ANCHOR / scaled, 3.0);
					value[c] = mean / (total * TEXEL_RADIANS * TEXEL_RADIANS) / (ratio * ratio);
				}

				spread[int2(i, 0)] = float4(value, 0.0);
			}
		]],
	},
}
lens_flare.bloom_passes = {
	{
		Name = "lens_bloom_weights",
		TimingGroup = "bloom",
		IsEnabled = function()
			return lens_flare.GetLens() ~= nil
		end,
		ComputePass = true,
		ColorFormat = {{"r32g32b32a32_sfloat", {"lens_bloom_weights", "rgba"}}},
		FramebufferCount = 1,
		FramebufferSize = {x = BLOOM_MAX_GAUSSIANS + 1, y = 1},
		LocalSize = {x = 1, y = 1, z = 1},
		StorageImages = {
			{
				Name = "out_weights",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_bloom_weights",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "exposure_tex", GetTexture = get_exposure_texture},
			{
				Name = "diffraction_tex",
				GetTexture = function()
					return lens_flare.GetStarTextures().spread
				end,
			},
			{
				Name = "dirt_tex",
				GetTexture = function()
					local dirt = lens_flare.GetDirtTextures()
					return dirt and dirt.spread
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "bloom_lens",
				Block = {
					exposure_model.camera_block,
					lens.block,
					{"window_size", "vec2"},
					{"has_dirt", "int"},
					{"smear", "float"},
					{"band_count", "int"},
					{"bands", "vec4", BLOOM_MAX_GAUSSIANS},
				},
				Write = function(self, block)
					exposure_model.WriteCameraBlock(block)
					lens_flare.WriteLensBlock(self, block, lens_flare.GetLens())
					local size = render.GetRenderImageSize()
					block.window_size[0] = size.x
					block.window_size[1] = size.y
					block.has_dirt = lens_flare.GetDirtTextures() and 1 or 0
					block.smear = lens.Get("lens.smear")
					local _, lows, highs = render3d.GetBloomBands()
					block.band_count = #lows

					for i = 1, #lows do
						block.bands[i - 1][0] = lows[i]
						block.bands[i - 1][1] = highs[i]
					end

					return block
				end,
			},
		},
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:Dispatch(cmd, 1, 1, 1, desc, self.dynamic_offsets)
		end,
		Shader = [[
															static const int MAX_GAUSSIANS = ]] .. BLOOM_MAX_GAUSSIANS .. [[;
			static const int STEPS = 24;
			static const float MIN_PIXELS = ]] .. string.format("%.3f", BLOOM_MIN_PIXELS) .. [[;
			static const float REFERENCE_MM = ]] .. string.format("%.3f", eye_psf.PUPIL_DIAMETER * 1000) .. [[;
			static const float SPREAD_LOG_MIN = ]] .. string.format("%.6f", math.log(STAR_SPREAD_MIN_DEGREES)) .. [[;
			static const float SPREAD_LOG_RANGE = ]] .. string.format("%.6f", math.log(STAR_SPREAD_MAX_DEGREES) - math.log(STAR_SPREAD_MIN_DEGREES)) .. [[;
			static const float3 CHANNEL_WAVELENGTH = float3(]] .. table.concat(eye_glare.CHANNEL_WAVELENGTH, ".0, ") .. [[.0);
			static const float SMEAR_CORRELATION = ]] .. string.format("%.9f", lens.SMEAR_CORRELATION) .. [[;
		]] .. exposure_model.GetCameraSettingsGLSL("bloom_lens") .. lens.GetGLSL("bloom_lens") .. [[
			float3 spread_at(Sampler2D tex, float degrees) {
				float t = (log(degrees) - SPREAD_LOG_MIN) / SPREAD_LOG_RANGE;

				if (t >= 1.0) return float3(0.0);

				return sample_texture(tex, float2(clamp(t, 0.0, 1.0), 0.5)).rgb;
			}

			void main() {
				float n = lens_aperture(camera_settings(sample_texture(exposure_tex, float2(0.5)).r).y);
				float reference_scale = bloom_lens.lens_effective_focal / n / REFERENCE_MM;
				float pixels_per_degree = 0.5 * length(bloom_lens.window_size) / bloom_lens.lens_image_radius * bloom_lens.lens_effective_focal * 0.01745329;
				float smear_share = 1.0 - exp(-bloom_lens.smear * bloom_lens.smear);
				float3 smear_sigma = CHANNEL_WAVELENGTH * 1e-9 / (6.2831853 * SMEAR_CORRELATION) * 1.41421356 * max(bloom_lens.smear, 1.0);
				float3 energy[MAX_GAUSSIANS];
				float3 total = float3(0.0);

				for (int i = 0; i < bloom_lens.band_count; i++) {
					float low = log2(max(bloom_lens.bands[i].x, MIN_PIXELS) / pixels_per_degree);
					float high = log2(bloom_lens.bands[i].y / pixels_per_degree);
					float3 sum = float3(0.0);

					for (int s = 0; s < STEPS && high > low; s++) {
						float d = exp2(low + (float(s) + 0.5) * (high - low) / float(STEPS));
						float r = radians(d);
						float3 spread = spread_at(diffraction_tex, d * reference_scale) * reference_scale * reference_scale;

						if (bloom_lens.has_dirt != 0) spread += spread_at(dirt_tex, d);

						spread += smear_share * exp(-r * r / (2.0 * smear_sigma * smear_sigma)) / (6.2831853 * smear_sigma * smear_sigma);
						sum += spread * 6.2831853 * r * r * (high - low) / float(STEPS) * 0.69314718;
					}

					energy[i] = sum;
					total += sum;
				}

				out_weights[int2(0, 0)] = float4(total, 1.0);

				for (int i = 0; i < bloom_lens.band_count; i++) out_weights[int2(i + 1, 0)] = float4(energy[i] / max(total, float3(1e-12)), 1.0);
			}
		]],
	},
}
lens_flare.passes = {
	{
		Name = "lens_tiles",
		TimingGroup = "bloom",
		IsEnabled = is_sources_enabled,
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"lens_tile_sum", "rgba"}},
			{"r32g32b32a32_sfloat", {"lens_tile_centroid", "rgba"}},
		},
		FramebufferCount = 1,
		Scale = TILE_SCALE,
		StorageImages = {
			{
				Name = "out_sum",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_tile_sum",
				DstStage = "compute",
			},
			{
				Name = "out_centroid",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_tile_centroid",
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
		},
		Block = {{"unused", "int"}},
		Shader = [[
											]] .. compute_helpers.GetScreenHelpersGLSL() .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_sum);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 source_size = texture_size(source_tex, 0);
				float2 per_tile = float2(source_size) / float2(size);
				float2 middle = (float2(pos) + 0.5) * per_tile;
				int2 low = max(int2(floor(middle - per_tile)), int2(0));
				int2 high = min(int2(ceil(middle + per_tile)), source_size);
				float3 sum = float3(0.0);
				float weight = 0.0;
				float2 first = float2(0.0);
				float second = 0.0;

				for (int y = low.y; y < high.y; y++) {
					for (int x = low.x; x < high.x; x++) {
						float2 at = float2(x, y) + 0.5;
						float3 color = fetch_texel(source_tex, int2(x, y), 0).rgb;
						float2 tent = max(1.0 - abs(at - middle) / per_tile, float2(0.0));
						float share = tent.x * tent.y;
						float l = luminance(color) * share;
						sum += color * share;
						weight += l;
						first += l * at;
						second += l * dot(at, at);
					}
				}

				float2 mean = weight > 0.0 ? first / weight : float2(0.0);
				float spread = weight > 0.0 ? sqrt(max(second / weight - dot(mean, mean), 0.0)) : 0.0;
				out_sum[pos] = float4(sum, weight);
				out_centroid[pos] = float4(mean / float2(source_size), weight, spread);
			}
		]],
	},
	{
		Name = "lens_sources",
		TimingGroup = "bloom",
		IsEnabled = is_sources_enabled,
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"lens_source_position", "rgba"}},
			{"r32g32b32a32_sfloat", {"lens_source_energy", "rgba"}},
		},
		FramebufferCount = 1,
		FramebufferSize = {x = SOURCES, y = 1},
		LocalSize = {x = SELECT_THREADS, y = 1, z = 1},
		StorageImages = {
			{
				Name = "out_position",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_source_position",
				DstStage = {"compute", "vertex"},
			},
			{
				Name = "out_energy",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_source_energy",
				DstStage = {"compute", "vertex"},
			},
		},
		SampledImages = {
			{Name = "tile_sum_tex", GetTexture = get_attachment("lens_tiles", 1)},
			{Name = "tile_centroid_tex", GetTexture = get_attachment("lens_tiles", 2)},
			{Name = "exposure_tex", GetTexture = get_exposure_texture},
			{
				Name = "prev_exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture(true)
				end,
			},
		},
		Block = {{"unused", "int"}},
		Shader = [[
																					static const int SOURCES = ]] .. SOURCES .. [[;
			static const int THREADS = ]] .. SELECT_THREADS .. [[;
			static const int BINS = ]] .. SOURCE_BINS .. [[;
			groupshared uint histogram[BINS];
			groupshared int threshold_bin;
			groupshared uint count;
			groupshared float4 found_position[SOURCES];
			groupshared float4 found_energy[SOURCES];
		]] .. post_source.GetPreExposureFromExposureGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. [[
			int source_bin(float exposed) {
				if (exposed <= 0.0) return -1;

				return min(int(floor((log2(exposed) - ]] .. string.format("%.1f", SOURCE_MIN_LOG2) .. [[) / ]] .. string.format("%.3f", SOURCE_BIN_STOPS) .. [[)), BINS - 1);
			}

			void main() {
				int id = int(workgroup_thread_index);
				int2 tiles = texture_size(tile_sum_tex, 0);
				int total = tiles.x * tiles.y;
				float exposure = sample_texture(exposure_tex, float2(0.5)).r / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);

				for (int b = id; b < BINS; b += THREADS) histogram[b] = 0u;

				if (id == 0) count = 0u;

				GroupMemoryBarrierWithGroupSync();

				for (int n = id; n < total; n += THREADS) {
					int bin = source_bin(fetch_texel(tile_sum_tex, int2(n % tiles.x, n / tiles.x), 0).a * exposure);

					if (bin >= 0) atomic_add(histogram[bin], 1u);
				}

				GroupMemoryBarrierWithGroupSync();

				if (id == 0) {
					uint taken = 0u;
					int threshold = BINS;

					for (int b = BINS - 1; b >= 0; b--) {
						if (taken + histogram[b] > uint(SOURCES)) break;

						taken += histogram[b];
						threshold = b;
					}

					threshold_bin = threshold;
				}

				GroupMemoryBarrierWithGroupSync();

				for (int n = id; n < total; n += THREADS) {
					int2 tile = int2(n % tiles.x, n / tiles.x);
					float4 sum = fetch_texel(tile_sum_tex, tile, 0);

					if (source_bin(sum.a * exposure) >= threshold_bin) {
						int slot = int(atomic_add(count, 1u));
						float4 tile_center = fetch_texel(tile_centroid_tex, tile, 0);
						found_position[slot] = float4(tile_center.xy, tile_center.w, 1.0);
						found_energy[slot] = float4(sum.rgb, sum.a);
					}
				}

				GroupMemoryBarrierWithGroupSync();

				if (id == 0) {
					int found = int(count);

					for (int a = 1; a < found; a++) {
						float4 position = found_position[a];
						float4 energy = found_energy[a];
						int b = a - 1;

						while (b >= 0 && found_energy[b].a < energy.a) {
							found_position[b + 1] = found_position[b];
							found_energy[b + 1] = found_energy[b];
							b--;
						}

						found_position[b + 1] = position;
						found_energy[b + 1] = energy;
					}

					float2 merge_distance = 1.0 / float2(tiles);
					int kept = 0;

					for (int a = 0; a < found; a++) {
						int into = -1;

						for (int b = 0; b < kept; b++) {
							if (all((abs(found_position[b].xy - found_position[a].xy) < merge_distance))) {
								into = b;
								break;
							}
						}

						if (into >= 0) {
							found_energy[into] += found_energy[a];
						} else {
							found_position[kept] = found_position[a];
							found_energy[kept] = found_energy[a];
							kept++;
						}
					}

					count = uint(kept);
				}

				GroupMemoryBarrierWithGroupSync();

				for (int slot = id; slot < SOURCES; slot += THREADS) {
					bool used = slot < int(count);
					out_position[int2(slot, 0)] = used ? found_position[slot] : float4(0.0);
					out_energy[int2(slot, 0)] = used ? float4(found_energy[slot].rgb, 1.0) : float4(0.0);
				}
			}
		]],
	},
	{
		Name = "lens_ghost_instances",
		TimingGroup = "bloom",
		IsEnabled = is_ghosts_enabled,
		ComputePass = true,
		ColorFormat = {{"r32g32b32a32_sfloat", {"lens_instances", "rgba"}}},
		FramebufferCount = 1,
		FramebufferSize = {x = INSTANCE_TEXELS, y = MAX_INSTANCES + 1},
		LocalSize = {x = SELECT_THREADS, y = 1, z = 1},
		StorageImages = {
			{
				Name = "out_instances",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_instances",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "source_position_tex", GetTexture = get_attachment("lens_sources", 1)},
			{Name = "source_energy_tex", GetTexture = get_attachment("lens_sources", 2)},
			{Name = "ghost_tex", GetTexture = get_lens_texture("ghosts")},
			{Name = "exposure_tex", GetTexture = get_exposure_texture},
			{
				Name = "prev_exposure_tex",
				GetTexture = function()
					return post_source.GetExposureTexture(true)
				end,
			},
		},
		UniformBuffers = {
			{
				Name = "instance_data",
				Block = {lens_data_block, {"target_size", "vec2"}},
				Write = function(self, block)
					write_lens_block(self, block)
					write_target_size(block)
					return block
				end,
			},
		},
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:Dispatch(cmd, 1, 1, 1, desc, self.dynamic_offsets)
		end,
		Shader = [[
																					static const int SOURCES = ]] .. SOURCES .. [[;
			static const int THREADS = ]] .. SELECT_THREADS .. [[;
			static const float VISIBLE_IRRADIANCE = ]] .. string.format("%.6f", VISIBLE_IRRADIANCE) .. [[;
			groupshared uint count;
		]] .. post_source.GetPreExposureFromExposureGLSL() .. exposure_model.GetCameraSettingsGLSL("instance_data") .. lens.GetGLSL("instance_data") .. trace_glsl .. [[
			void main() {
				int id = int(workgroup_thread_index);

				if (id == 0) count = 0u;

				GroupMemoryBarrierWithGroupSync();

				float2 size = instance_data.target_size;
				float exposure = sample_texture(exposure_tex, float2(0.5)).r / pre_exposure_from_exposure(sample_texture(prev_exposure_tex, float2(0.5)).r);
				float n = camera_settings(sample_texture(exposure_tex, float2(0.5)).r).y;
				float pixels_per_mm = 0.5 * length(size) / instance_data.lens_image_radius;
				float stop_pixels = lens_stop_radius(n) * pixels_per_mm;

				for (int index = id; index < SOURCES * MAX_GHOSTS; index += THREADS) {
					int s = index / MAX_GHOSTS;
					int g = index % MAX_GHOSTS;

					if (g >= instance_data.lens_ghost_count) continue;

					float3 energy = fetch_texel(source_energy_tex, int2(s, 0), 0).rgb;

					if (energy.r + energy.g + energy.b <= 0.0) continue;

					float3 center = fetch_texel(ghost_tex, int2(0, g), 0).rgb;
					float3 scale = fetch_texel(ghost_tex, int2(1, g), 0).rgb;

					float4 offsets = fetch_texel(ghost_tex, int2(6, g), 0) * pixels_per_mm;
					float4 extra = fetch_texel(ghost_tex, int2(7, g), 0);

					if (ghost_is_traced(s, scale.g, stop_pixels, instance_data.traced, extra.z)) continue;

					float4 position = fetch_texel(source_position_tex, int2(s, 0), 0);
					float2 source = position.xy * size + JITTER_SIGN * 0.5 * instance_data.jitter - 0.5 * size;
					float3 blur = max(abs(center) * position.z, float3(1.0));
					float3 radius = sqrt(scale * scale * stop_pixels * stop_pixels + 0.25 * blur * blur);
					float3 irradiance = energy * fetch_texel(ghost_tex, int2(2, g), 0).rgb * instance_data.ghost_intensity / (3.14159265 * radius * radius);

					if (max(irradiance.r, max(irradiance.g, irradiance.b)) * exposure < VISIBLE_IRRADIANCE) continue;

					int slot = int(atomic_add(count, 1u)) + 1;
					float reach = max(radius.r, max(radius.g, radius.b)) * 1.75 + max(blur.r, max(blur.g, blur.b)) + 1.0;
					out_instances[int2(0, slot)] = float4(center.r * source + offsets.xy, center.g * source + offsets.zw);
					out_instances[int2(1, slot)] = float4(center.b * source + extra.xy * pixels_per_mm, source / pixels_per_mm);
					out_instances[int2(2, slot)] = float4(sign(scale) * radius, float(g));
					out_instances[int2(3, slot)] = float4(irradiance, reach);
				}

				GroupMemoryBarrierWithGroupSync();

				if (id == 0) out_instances[int2(0, 0)] = float4(float(count), max(stop_pixels, 1e-3), 0.0, 0.0);

				if (id < 3) out_instances[int2(id + 1, 0)] = float4(0.0);
			}
		]],
	},
	{
		Name = "lens_ghosts",
		TimingGroup = "bloom",
		IsEnabled = is_ghosts_enabled,
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"lens_ghosts", "rgba"}}},
		FramebufferCount = 1,
		Scale = 0.5,
		StorageImages = {
			{
				Name = "out_ghosts",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "lens_ghosts",
				DstStage = "compute",
			},
		},
		SampledImages = {
			{Name = "instance_tex", GetTexture = get_attachment("lens_ghost_instances", 1)},
			{Name = "ghost_tex", GetTexture = get_lens_texture("ghosts")},
			{Name = "exposure_tex", GetTexture = get_exposure_texture},
		},
		UniformBuffers = {
			{
				Name = "ghost_data",
				Block = lens_data_block,
				Write = write_lens_block,
			},
		},
		Shader = [[
														]] .. compute_helpers.GetScreenHelpersGLSL() .. exposure_model.GetCameraSettingsGLSL("ghost_data") .. lens.GetGLSL("ghost_data") .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_ghosts);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				float n = camera_settings(sample_texture(exposure_tex, float2(0.5)).r).y;
				float stop_radius = lens_stop_radius(n);
				float curvature = lens_curvature_at(n);
				float4 header = fetch_texel(instance_tex, int2(0, 0), 0);
				int count = int(header.x + 0.5);
				float stop_pixels = header.y;
				float2 from_center = float2(pos) + 0.5 - 0.5 * float2(size);
				float3 sum = float3(0.0);

				for (int i = 1; i <= count; i++) {
					float4 centers = fetch_texel(instance_tex, int2(0, i), 0);
					float4 brightness = fetch_texel(instance_tex, int2(3, i), 0);

					if (length(from_center - centers.zw) > brightness.w) continue;

					float4 rest = fetch_texel(instance_tex, int2(1, i), 0);
					float4 radius = fetch_texel(instance_tex, int2(2, i), 0);
					int g = int(radius.w + 0.5);
					float4 disks0 = fetch_texel(ghost_tex, int2(3, g), 0);
					float4 disks1 = fetch_texel(ghost_tex, int2(4, g), 0);
					float2 field_mm = rest.zw;
					float2 ghost_centers[3] = float2[3](centers.xy, centers.zw, rest.xy);

					for (int c = 0; c < 3; c++) {
						float r = abs(radius[c]);
						float softness = max(r - abs(fetch_texel(ghost_tex, int2(1, g), 0)[c]) * stop_pixels, 0.0) * 2.0 + 1.0;
						float2 q = (from_center - ghost_centers[c]) / radius[c];
						float d = lens_shape_distance(q, curvature);
						d = max(d, lens_disk_distance(q, field_mm, disks0.xy, stop_radius));
						d = max(d, lens_disk_distance(q, field_mm, disks0.zw, stop_radius));
						d = max(d, lens_disk_distance(q, field_mm, disks1.xy, stop_radius));
						d = max(d, lens_disk_distance(q, field_mm, disks1.zw, stop_radius));
						sum[c] += clamp(0.5 - d * r / softness, 0.0, 1.0) * brightness[c];
					}
				}

				out_ghosts[pos] = float4(sum, 1.0);
			}
		]],
	},
	{
		Name = "lens_ghost_trace",
		TimingGroup = "bloom",
		IsEnabled = is_traced_enabled,
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"lens_trace_position", "rgba"}},
			{"r32g32b32a32_sfloat", {"lens_trace_stop", "rgba"}},
		},
		FramebufferCount = 1,
		FramebufferSize = {x = lens.TRACE_GRID * lens.TRACE_GRID, y = TRACE_ROWS},
		LocalSize = {x = 64, y = 1, z = 1},
		StorageImages = {
			{
				Name = "out_position",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_trace_position",
				DstStage = "vertex_shader",
			},
			{
				Name = "out_stop",
				Format = "rgba32f",
				Access = "writeonly",
				Attachment = "lens_trace_stop",
				DstStage = "vertex_shader",
			},
		},
		SampledImages = {
			{Name = "source_position_tex", GetTexture = get_attachment("lens_sources", 1)},
			{Name = "source_energy_tex", GetTexture = get_attachment("lens_sources", 2)},
			{Name = "ghost_tex", GetTexture = get_lens_texture("ghosts")},
			{Name = "surface_tex", GetTexture = get_lens_texture("surfaces")},
			{Name = "exposure_tex", GetTexture = get_exposure_texture},
			{Name = "warp_tex", GetTexture = get_lens_texture("warp")},
		},
		UniformBuffers = {
			{
				Name = "trace_data",
				Block = {lens_data_block, {"target_size", "vec2"}},
				Write = function(self, block)
					write_lens_block(self, block)
					write_target_size(block)
					return block
				end,
			},
		},
		Shader = [[
																											static const float WARP_ENTRIES = ]] .. lens.WARP_ENTRIES .. [[.0;
		]] .. exposure_model.GetCameraSettingsGLSL("trace_data") .. lens.GetGLSL("trace_data") .. trace_glsl .. [[
		]] .. RAY_GLSL .. [[

			void main() {
				int2 pos = int2(thread_id.xy);
				int2 size = image_size(out_position);

				if (pos.x >= size.x || pos.y >= size.y) return;

				int row = pos.y;
				channel = row % 3;
				int ghost = (row / 3) % MAX_GHOSTS;
				int source = row / (3 * MAX_GHOSTS);
				out_stop[pos] = float4(0.0);
				float3 energy = fetch_texel(source_energy_tex, int2(source, 0), 0).rgb;
				float n = camera_settings(sample_texture(exposure_tex, float2(0.5)).r).y;
				stop_radius = lens_stop_radius(n);
				float2 target_size = trace_data.target_size;
				float pixels_per_mm = 0.5 * length(target_size) / trace_data.lens_image_radius;

				if (ghost >= trace_data.lens_ghost_count || energy.r + energy.g + energy.b <= 0.0 || !ghost_is_traced(source, fetch_texel(ghost_tex, int2(1, ghost), 0).g, stop_radius * pixels_per_mm, trace_data.traced, fetch_texel(ghost_tex, int2(7, ghost), 0).z)) {
					out_position[pos] = float4(0.0, 0.0, 0.0, -1.0);
					return;
				}

				surface_count = texture_size(surface_tex, 0).y - 1;
				coating0 = fetch_texel(surface_tex, int2(0, surface_count), 0);
				coating1 = fetch_texel(surface_tex, int2(1, surface_count), 0);
				float4 path = fetch_texel(ghost_tex, int2(5, ghost), 0);
				int i = int(path.x + 0.5);
				int j = int(path.y + 0.5);
				float2 source_px = fetch_texel(source_position_tex, int2(source, 0), 0).xy * target_size + JITTER_SIGN * 0.5 * trace_data.jitter - 0.5 * target_size;
				float2 slope = (-source_px / pixels_per_mm - fetch_texel(surface_tex, int2(2, surface_count), 0).xy) / trace_data.lens_focal;
				float2 grid = float2(pos.x % GRID, pos.x / GRID) / float(GRID - 1) * 2.0 - 1.0;
				float2 entrance = (grid * TRACE_EXTENT * stop_radius - path.w * slope) / path.z;
				ray_p = float3(entrance - slope, -1.0);
				ray_d = normalize(float3(slope, 1.0));
				transmission = 1.0;
				clearance = 1.0;
				stop_q = float2(0.0);
				stop_seen = false;
				alive = true;

				for (int k = 1; k < j && alive; k++) refract_at(k, medium_index(k - 1), medium_index(k));

				if (alive) reflect_at(j, medium_index(j - 1), medium_index(j));

				for (int k = j - 1; k > i && alive; k--) refract_at(k, medium_index(k), medium_index(k - 1));

				if (alive) reflect_at(i, medium_index(i), medium_index(i - 1));

				for (int k = i + 1; k <= surface_count && alive; k++) refract_at(k, medium_index(k - 1), medium_index(k));

				if (!alive || ray_d.z <= 0.0) {
					out_position[pos] = float4(0.0, 0.0, 0.0, -1.0);
					return;
				}

				ray_p += (trace_data.lens_sensor_z - ray_p.z) / ray_d.z * ray_d;
				float actual = length(ray_p.xy) / trace_data.lens_actual_radius;
				float ratio = sample_texture(warp_tex, float2((min(actual, 1.0) * (WARP_ENTRIES - 1.0) + 0.5) / WARP_ENTRIES, 0.5)).g;
				float2 ideal = -ray_p.xy / max(length(ray_p.xy), 1e-9) * actual * ratio * 0.5 * length(target_size);
				out_position[pos] = float4(ideal + 0.5 * target_size, transmission, clearance);
				out_stop[pos] = float4(stop_q, 0.0, 0.0);
			}
		]],
	},
	{
		Name = "lens_ghost_raster",
		TimingGroup = "bloom",
		IsEnabled = is_traced_enabled,
		ColorFormat = {{"r16g16b16a16_sfloat", {"lens_traced", "rgba"}}},
		FramebufferCount = 1,
		Scale = 0.5,
		Vertex = {
			Outputs = {
				{"stop", "vec2"},
				{"clearance", "float"},
				{"intensity", "vec3"},
			},
			UniformBuffers = {raster_block},
			Shader = [[
				static const int GRID = ]] .. lens.TRACE_GRID .. [[;
				static const int MAX_GHOSTS = ]] .. lens.MAX_GHOSTS .. [[;
				static const float TRACE_EXTENT = ]] .. string.format("%.3f", lens.TRACE_EXTENT) .. [[;
				static const float MIN_CELL_PIXELS = ]] .. string.format("%.3f", MIN_CELL_PIXELS) .. [[;
				static const int2 CORNERS[6] = int2[6](int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1));

				float4 traced_vertex(int2 g) {
					return fetch_texel(TEXTURE(raster_data.position_tex), int2(g.x + g.y * GRID, instance_id), 0);
				}

				float2 neighbour_position(int2 g, float4 self_vertex) {
					if (any((g < int2(0))) || any((g >= int2(GRID)))) return self_vertex.xy;

					float4 v = traced_vertex(g);
					return v.w < -0.5 ? self_vertex.xy : v.xy;
				}

				void main() {
					int quad = vertex_id / 6;
					int2 cell = int2(quad % (GRID - 1), quad / (GRID - 1));
					int2 g = cell + CORNERS[vertex_id % 6];
					float4 v = traced_vertex(g);
					bool quad_alive = v.w > -0.5 && traced_vertex(cell).w > -0.5 && traced_vertex(cell + int2(1, 0)).w > -0.5 && traced_vertex(cell + int2(0, 1)).w > -0.5 && traced_vertex(cell + int2(1, 1)).w > -0.5;

					if (!quad_alive) {
						clip_position = float4(2.0, 2.0, 2.0, 1.0);
						out_stop = float2(0.0);
						out_clearance = -1.0;
						out_intensity = float3(0.0);
						return;
					}

					float2 dx = neighbour_position(g + int2(1, 0), v) - neighbour_position(g - int2(1, 0), v);
					float2 dy = neighbour_position(g + int2(0, 1), v) - neighbour_position(g - int2(0, 1), v);
					float span_x = float(min(g.x + 1, GRID - 1) - max(g.x - 1, 0));
					float span_y = float(min(g.y + 1, GRID - 1) - max(g.y - 1, 0));
					int channel = instance_id % 3;
					int source = instance_id / (3 * MAX_GHOSTS);
					int ghost = (instance_id / 3) % MAX_GHOSTS;
					int first_channel = instance_id - channel;
					float dispersion = distance(
						fetch_texel(TEXTURE(raster_data.position_tex), int2(g.x + g.y * GRID, first_channel), 0).xy,
						fetch_texel(TEXTURE(raster_data.position_tex), int2(g.x + g.y * GRID, first_channel + 2), 0).xy
					);
					float extent = abs(fetch_texel(TEXTURE(raster_data.ghost_tex), int2(0, ghost), 0).g) * fetch_texel(TEXTURE(raster_data.source_position_tex), int2(source, 0), 0).z;
					float smear = max(0.5 * dispersion, 2.0 * extent);
					float cell_pixels = max(abs(dx.x * dy.y - dx.y * dy.x) / (span_x * span_y), max(MIN_CELL_PIXELS, smear * smear));
					float cell_share = pow(2.0 * TRACE_EXTENT / float(GRID - 1), 2.0) / 3.14159265;
					float energy = fetch_texel(TEXTURE(raster_data.energy_tex), int2(source, 0), 0)[channel];
					float3 intensity = float3(0.0);
					intensity[channel] = energy * v.z * cell_share / cell_pixels * raster_data.ghost_intensity;
					float2 target = float2(raster_data.target_size);
					clip_position = float4(v.xy / target * 2.0 - 1.0, 0.0, 1.0);
					out_stop = fetch_texel(TEXTURE(raster_data.stop_tex), int2(g.x + g.y * GRID, instance_id), 0).xy;
					out_clearance = v.w;
					out_intensity = intensity;
				}
			]],
		},
		Fragment = {
			UniformBuffers = {raster_block},
			Shader = exposure_model.GetCameraSettingsGLSL("raster_data") .. lens.GetGLSL("raster_data") .. [[
				void main() {
					float n = camera_settings(sample_texture(TEXTURE(raster_data.exposure_tex), float2(0.5)).r).y;
					float d = lens_shape_distance(in_stop, lens_curvature_at(n));
					float aperture = clamp(0.5 - d / max(fwidth(d), 1e-4), 0.0, 1.0);
					float clear = clamp(0.5 + in_clearance / max(fwidth(in_clearance), 1e-5), 0.0, 1.0);
					set_lens_traced(float4(in_intensity * aperture * clear, 0.0));
				}
			]],
		},
		OnDraw = function(self, cmd)
			self:UploadConstants()
			cmd:Draw(TRACE_QUADS * 6, TRACE_ROWS, 0, 0)
		end,
		CullMode = "none",
		DepthTest = false,
		DepthWrite = false,
		Blend = true,
		SrcColorBlendFactor = "one",
		DstColorBlendFactor = "one",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "one",
		DstAlphaBlendFactor = "one",
		AlphaBlendOp = "add",
	},
}
return lens_flare
