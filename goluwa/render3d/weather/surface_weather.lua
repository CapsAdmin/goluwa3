local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local assets = import("goluwa/assets.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local pvars = import("goluwa/cli/pvars.lua")
local surface_features = import("goluwa/render3d/gbuffer/surface_features.lua")
local surface_weather = {}
pvars.StartGroup("Environment", "Snow", {prefix = "snow_"})
local march_steps = pvars.Setup2{
	key = "snow_march_steps",
	default = 128,
	integer = true,
	min = 16,
	max = 256,
	help = "most steps a view ray takes through the snow over the shelter map. the cost is mostly far geometry behind deep snow, fewer steps are cheaper but let far drifts thin out and the rim of a drift scallop",
}
pvars.EndGroup()
surface_weather.wetness = 0
surface_weather.snow_depth = 0
surface_weather.rain_rate = 0
surface_weather.precipitation_direction = Vec3(0, 1, 0)
surface_weather.precipitation_spread = 0.2
surface_weather.shelter_map = nil
surface_weather.snow_map = nil
surface_weather.snow_near_tiles = nil
surface_weather.snow_far_tiles = nil
surface_weather.SNOW_MATERIAL = "materials/examples/snow.lua"
surface_weather.SNOW_TEXTURE_SIZE = 2.4
surface_weather.snow_material = nil
surface_weather.RAIN_MATERIAL = "materials/examples/rain.lua"
surface_weather.rain_material = nil
surface_weather.FILM_CLEARCOAT = 1
surface_weather.FILM_ROUGHNESS = 0.08
surface_weather.SNOW_FULL_COVER_DEPTH = 0.05
surface_weather.RAIN_FULL_RATE = 8
surface_weather.rain_impact_rate = 0
surface_weather.splash_rate = 0
surface_weather.AGITATION_MIN_DIAMETER = 0.5
surface_weather.SPLASH_MIN_DIAMETER = 3
surface_weather.ground_dust = 0
surface_weather.block = {
	{"surface_wetness", "float"},
	{"surface_snow_depth", "float"},
	{"surface_snow_wetness", "float"},
	{"shelter_texture", "int"},
	{"snow_map_texture", "int"},
	{"snow_march_steps", "int"},
	{"snow_near_tiles_texture", "int"},
	{"snow_far_tiles_texture", "int"},
	{"shelter_texel_size", "float"},
	{"precipitation_spread", "float"},
	{"surface_frame", "int"},
	{"snow_albedo_tex", "int"},
	{"snow_roughness_tex", "int"},
	{"snow_normal_tex", "int"},
	{"snow_texture_scale", "float"},
	{"rain_clearcoat", "float"},
	{"rain_clearcoat_roughness", "float"},
	{"ground_dust", "float"},
	{"precipitation_direction", "vec3"},
	{"shelter_matrix", "mat4"},
}

function surface_weather.GetWetness()
	if not atmosphere.IsEnabled() then return 0 end

	return math.min(
		math.max(surface_weather.wetness, surface_weather.rain_rate / surface_weather.RAIN_FULL_RATE),
		1
	)
end

function surface_weather.GetSnowCover()
	if not atmosphere.IsEnabled() then return 0 end

	return math.min(surface_weather.snow_depth / surface_weather.SNOW_FULL_COVER_DEPTH, 1)
end

function surface_weather.GetSnowWetness()
	return math.smoothstep(-2, 0.5, atmosphere.GetTemperature())
end

function surface_weather.WriteBlock(self, block)
	block.surface_wetness = surface_weather.GetWetness()
	block.surface_snow_depth = atmosphere.IsEnabled() and surface_weather.snow_depth or 0
	block.surface_snow_wetness = surface_weather.GetSnowWetness()
	block.snow_march_steps = march_steps:Get()
	local map = surface_weather.shelter_map

	if map and map:IsEnabled() and map:IsCascadeSampleable(1) then
		block.shelter_texture = self:GetTextureIndex(map:GetDepthTexture(1))
		block.snow_map_texture = surface_weather.snow_map and
			block.surface_snow_depth > 0 and
			self:GetTextureIndex(surface_weather.snow_map) or
			-1
		block.snow_near_tiles_texture = block.snow_map_texture ~= -1 and
			self:GetTextureIndex(surface_weather.snow_near_tiles) or
			-1
		block.snow_far_tiles_texture = block.snow_map_texture ~= -1 and
			self:GetTextureIndex(surface_weather.snow_far_tiles) or
			-1
		block.shelter_texel_size = map:GetCascadeTexelWorldSize(1)
		map:GetLightSpaceMatrix(1):CopyToFloatPointer(block.shelter_matrix)
	else
		block.shelter_texture = -1
		block.snow_map_texture = -1
	end

	block.precipitation_spread = surface_weather.precipitation_spread
	block.ground_dust = surface_weather.ground_dust
	block.surface_frame = system.GetFrameNumber() % 64

	if block.surface_snow_depth > 0 and surface_weather.snow_material == nil then
		surface_weather.snow_material = assets.Load(surface_weather.SNOW_MATERIAL) or false
	end

	local snow = surface_weather.snow_material

	if snow then
		block.snow_albedo_tex = self:GetTextureIndex(snow:GetAlbedoTexture())
		block.snow_roughness_tex = self:GetTextureIndex(snow:GetRoughnessTexture())
		block.snow_normal_tex = self:GetTextureIndex(snow:GetNormalTexture())
	else
		block.snow_albedo_tex = -1
	end

	block.snow_texture_scale = 1 / surface_weather.SNOW_TEXTURE_SIZE

	if block.surface_wetness > 0 and surface_weather.rain_material == nil then
		surface_weather.rain_material = assets.Load(surface_weather.RAIN_MATERIAL) or false
	end

	local rain = surface_weather.rain_material

	if rain then
		block.rain_clearcoat = rain:GetClearcoat()
		block.rain_clearcoat_roughness = rain:GetClearcoatRoughness()
	else
		block.rain_clearcoat = surface_weather.FILM_CLEARCOAT
		block.rain_clearcoat_roughness = surface_weather.FILM_ROUGHNESS
	end

	surface_weather.precipitation_direction:CopyToFloatPointer(block.precipitation_direction)
	return block
end

surface_weather.block.Write = surface_weather.WriteBlock

do
	local AGITATION_SIZE = 0.05
	local AGITATION_SLOPE = 0.06 * 1
	local AGITATION_SPEED = 30
	local FLOW_SPEED = 0.5 * 10
	local FLOW_PERIOD = 1.6
	local AGITATION_STREAK = 0.25
	local SPLASH_CELL = 0.15
	local SPLASH_LAYERS = 2
	local SPLASH_LIFETIME = 0.8
	local SPLASH_RADIUS = SPLASH_CELL
	local SPLASH_WIDTH = 0.03
	local SPLASH_SLOPE = 0.3
	surface_weather.rain_surface_block = {
		{"rain_time", "float"},
		{"rain_agitation", "float"},
		{"splash_chance", "float"},
		{"splash_alpha", "float"},
	}

	function surface_weather.WriteRainSurfaceBlock(self, block)
		block.rain_time = system.GetElapsedTime() % (SPLASH_LIFETIME * 4096)
		block.rain_agitation = AGITATION_SLOPE * math.sqrt(surface_weather.rain_impact_rate / 1000)
		local chance = math.min(surface_weather.splash_rate * SPLASH_LIFETIME * SPLASH_CELL * SPLASH_CELL / SPLASH_LAYERS, 1)
		block.splash_chance = chance
		local coverage = math.min(
			chance * SPLASH_LAYERS * math.pi * SPLASH_RADIUS * 2 * SPLASH_WIDTH / (
					SPLASH_CELL * SPLASH_CELL
				),
			1
		)
		block.splash_alpha = SPLASH_SLOPE * math.sqrt(coverage)
	end

	function surface_weather.GetRainSurfaceGLSL(block_name)
		return (
			(
				[[
			const float AGITATION_SIZE = %f;
			const float AGITATION_SPEED = %f;
			const float FLOW_SPEED = %f;
			const float FLOW_PERIOD = %f;
			const float AGITATION_STREAK = %f;
			const float SPLASH_CELL = %f;
			const int SPLASH_LAYERS = %d;
			const float SPLASH_LIFETIME = %f;
			const float SPLASH_RADIUS = %f;
			const float SPLASH_WIDTH = %f;
			const float SPLASH_SLOPE = %f;
			const float SPLASH_CRESTS = 3.0 * 3.14159265;

			vec3 rain_hash(vec3 p) {
				p = fract(p * vec3(0.1031, 0.1030, 0.0973));
				p += dot(p, p.yxz + 33.33);
				return fract((p.xxy + p.yxx) * p.zyx);
			}

			vec4 rain_noise(vec3 x) {
				vec3 i = floor(x);
				vec3 f = fract(x);
				vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
				vec3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
				vec3 ga = rain_hash(i) * 2.0 - 1.0;
				vec3 gb = rain_hash(i + vec3(1.0, 0.0, 0.0)) * 2.0 - 1.0;
				vec3 gc = rain_hash(i + vec3(0.0, 1.0, 0.0)) * 2.0 - 1.0;
				vec3 gd = rain_hash(i + vec3(1.0, 1.0, 0.0)) * 2.0 - 1.0;
				vec3 ge = rain_hash(i + vec3(0.0, 0.0, 1.0)) * 2.0 - 1.0;
				vec3 gf = rain_hash(i + vec3(1.0, 0.0, 1.0)) * 2.0 - 1.0;
				vec3 gg = rain_hash(i + vec3(0.0, 1.0, 1.0)) * 2.0 - 1.0;
				vec3 gh = rain_hash(i + vec3(1.0, 1.0, 1.0)) * 2.0 - 1.0;
				float va = dot(ga, f);
				float vb = dot(gb, f - vec3(1.0, 0.0, 0.0));
				float vc = dot(gc, f - vec3(0.0, 1.0, 0.0));
				float vd = dot(gd, f - vec3(1.0, 1.0, 0.0));
				float ve = dot(ge, f - vec3(0.0, 0.0, 1.0));
				float vf = dot(gf, f - vec3(1.0, 0.0, 1.0));
				float vg = dot(gg, f - vec3(0.0, 1.0, 1.0));
				float vh = dot(gh, f - vec3(1.0, 1.0, 1.0));
				return vec4(
					va + u.x * (vb - va) + u.y * (vc - va) + u.z * (ve - va) + u.x * u.y * (va - vb - vc + vd) + u.y * u.z * (va - vc - ve + vg) + u.z * u.x * (va - vb - ve + vf) + (-va + vb + vc - vd + ve - vf - vg + vh) * u.x * u.y * u.z,
					ga + u.x * (gb - ga) + u.y * (gc - ga) + u.z * (ge - ga) + u.x * u.y * (ga - gb - gc + gd) + u.y * u.z * (ga - gc - ge + gg) + u.z * u.x * (ga - gb - ge + gf) + (-ga + gb + gc - gd + ge - gf - gg + gh) * u.x * u.y * u.z +
					du * (vec3(vb, vc, ve) - va + u.yzx * vec3(va - vb - vc + vd, va - vc - ve + vg, va - vb - ve + vf) + u.zxy * vec3(va - vb - ve + vf, va - vb - vc + vd, va - vc - ve + vg) + u.yzx * u.zxy * (-va + vb + vc - vd + ve - vf - vg + vh))
				);
			}

			vec3 get_rain_agitation_slope(vec3 p, vec3 N) {
				vec3 scale = vec3(1.0, AGITATION_STREAK, 1.0) / AGITATION_SIZE;
				vec3 downhill = N * N.y - vec3(0.0, 1.0, 0.0);
				vec3 gradient = vec3(0.0);
				float weight_sum = 0.0;

				for (int copy = 0; copy < 2; copy++) {
					float cycle = fract(BLOCK.rain_time / FLOW_PERIOD + float(copy) * 0.5);
					float weight = 1.0 - abs(cycle * 2.0 - 1.0);
					float t = cycle * FLOW_PERIOD;
					vec3 moved = p - downhill * (FLOW_SPEED * t) - N * (AGITATION_SPEED * AGITATION_SIZE * t);
					vec3 q = moved * scale + vec3(float(copy) * 31.7 + floor(BLOCK.rain_time / FLOW_PERIOD + float(copy) * 0.5) * 7.3);
					gradient += (rain_noise(q).yzw + 0.6 * rain_noise(q * 2.3 + 17.1).yzw) * weight;
					weight_sum += weight * weight;
				}

				return gradient * inversesqrt(max(weight_sum, 1e-4)) * vec3(1.0, AGITATION_STREAK, 1.0) * BLOCK.rain_agitation;
			}

			vec2 get_rain_splash_slope(vec2 p) {
				vec2 slope = vec2(0.0);

				for (int layer = 0; layer < SPLASH_LAYERS; layer++) {
					vec2 q = p / SPLASH_CELL + vec2(float(layer) * 0.37, float(layer) * 0.71);
					vec2 cell = floor(q);

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							vec2 c = cell + vec2(x, y);
							float t = BLOCK.rain_time / SPLASH_LIFETIME + rain_hash(vec3(c, float(layer))).x;
							vec3 drop = rain_hash(vec3(c + floor(t) * 17.13, float(layer) + 7.0));

							if (drop.z >= BLOCK.splash_chance) continue;

							float age = fract(t);
							vec2 delta = (q - c - drop.xy) * SPLASH_CELL;
							float d = length(delta);
							float r = (d - age * SPLASH_RADIUS) / SPLASH_WIDTH;

							if (abs(r) >= 1.0 || d < 1e-5) continue;

							float w = 1.0 - r * r;
							float wave = SPLASH_CRESTS * cos(SPLASH_CRESTS * r) * w * w - 4.0 * r * w * sin(SPLASH_CRESTS * r);
							float fade = (1.0 - age) * (1.0 - age);
							slope += delta / d * (wave / SPLASH_CRESTS * fade * SPLASH_SLOPE);
						}
					}
				}

				return slope;
			}

			void apply_rain_surface(vec3 world_pos, float footprint, float rain, inout vec3 coat_N, inout float coat_alpha) {
				if (rain <= 0.0 || BLOCK.rain_agitation <= 0.0) return;

				vec3 N = coat_N;
				vec3 slope = vec3(0.0);
				float spread = 0.0;
				float resolved = 1.0 - smoothstep(AGITATION_SIZE * 0.3, AGITATION_SIZE, footprint);

				if (resolved > 0.0) {
					slope += get_rain_agitation_slope(world_pos, N) * resolved;
				}

				spread += BLOCK.rain_agitation * (1.0 - resolved);

				float flatness = smoothstep(0.9, 0.98, N.y);

				if (BLOCK.splash_chance > 0.0 && flatness > 0.0) {
					float splash_resolved = 1.0 - smoothstep(SPLASH_WIDTH * 0.3, SPLASH_WIDTH, footprint);

					if (splash_resolved > 0.0) {
						vec2 s = get_rain_splash_slope(world_pos.xz) * flatness * splash_resolved;
						slope += vec3(s.x, 0.0, s.y);
					}

					spread = length(vec2(spread, BLOCK.splash_alpha * flatness * (1.0 - splash_resolved)));
				}

				slope -= N * dot(slope, N);
				coat_N = normalize(N - slope * rain);
				spread *= rain;
				coat_alpha = min(sqrt(coat_alpha * coat_alpha + spread * spread), 1.0);
			}
		]]
			):format(
				AGITATION_SIZE,
				AGITATION_SPEED,
				FLOW_SPEED,
				FLOW_PERIOD,
				AGITATION_STREAK,
				SPLASH_CELL,
				SPLASH_LAYERS,
				SPLASH_LIFETIME,
				SPLASH_RADIUS,
				SPLASH_WIDTH,
				SPLASH_SLOPE
			):gsub("BLOCK%.", block_name .. ".")
		)
	end
end

function surface_weather.GetGLSL(block_name)
	return surface_features.GetSurfaceGLSL() .. [[

		const float SHELTER_MIN_HEIGHT = 0.3;
		const float SHELTER_BLUR = 0.3;
		const float SHELTER_MAX_BLUR = 8.0;
		const float SNOW_FULL_COVER_DEPTH = ]] .. (
			"%f"
		):format(surface_weather.SNOW_FULL_COVER_DEPTH) .. [[;
		const float RAIN_POOL_SLOPE = 0.98;
		const float RAIN_RUNOFF_SLOPE = 0.7;
		const float RAIN_RUNOFF_FILM = 0.35;
		const float RAIN_RUNOFF_ROUGHNESS = 0.3;
		const vec2 SHELTER_TAPS[4] = vec2[4](vec2(0.2, 0.55), vec2(-0.55, 0.2), vec2(-0.2, -0.55), vec2(0.55, -0.2));

		float surface_snow_force = 0.0;

		vec2 snow_map_sample(vec2 uv) {
			return textureLod(TEXTURE(]] .. block_name .. [[.snow_map_texture), uv, 0.0).rg;
		}

		// blending each texel's clamped inside distance instead of its snow top runs ledge outlines between texel centres;
		// the tolerance under the top is capped by the snow's thickness or steep faces turn white in texel sized patches
		float snow_texel_inside(vec2 s, float z, float bias, float jump) {
			return clamp(min(z - s.r, s.g + min(bias, s.g - s.r) - z), -jump, jump);
		}

		bool snow_map_inside(vec3 c, float bias, float jump) {
			ivec2 size = textureSize(TEXTURE(]] .. block_name .. [[.snow_map_texture), 0);
			vec2 f = c.xy * vec2(size) - 0.5;
			ivec2 i = clamp(ivec2(floor(f)), ivec2(0), size - 2);
			vec2 w = clamp(f - vec2(i), 0.0, 1.0);
			float i00 = snow_texel_inside(texelFetch(TEXTURE(]] .. block_name .. [[.snow_map_texture), i, 0).rg, c.z, bias, jump);
			float i10 = snow_texel_inside(texelFetch(TEXTURE(]] .. block_name .. [[.snow_map_texture), i + ivec2(1, 0), 0).rg, c.z, bias, jump);
			float i01 = snow_texel_inside(texelFetch(TEXTURE(]] .. block_name .. [[.snow_map_texture), i + ivec2(0, 1), 0).rg, c.z, bias, jump);
			float i11 = snow_texel_inside(texelFetch(TEXTURE(]] .. block_name .. [[.snow_map_texture), i + ivec2(1, 1), 0).rg, c.z, bias, jump);
			return mix(mix(i00, i10, w.x), mix(i01, i11, w.x), w.y) >= 0.0;
		}

		vec4 snow_bspline_weights(float t) {
			float t2 = t * t;
			float t3 = t2 * t;
			return vec4(1.0 - 3.0 * t + 3.0 * t2 - t3, 4.0 - 6.0 * t2 + 3.0 * t3, 1.0 + 3.0 * t + 3.0 * t2 - 3.0 * t3, t3) / 6.0;
		}

		bool snow_map_inside_smooth(vec3 c, float bias, float jump) {
			ivec2 size = textureSize(TEXTURE(]] .. block_name .. [[.snow_map_texture), 0);
			vec2 f = c.xy * vec2(size) - 0.5;
			ivec2 i = ivec2(floor(f));
			vec2 t = f - vec2(i);
			vec4 wx = snow_bspline_weights(t.x);
			vec4 wy = snow_bspline_weights(t.y);
			float sum = 0.0;

			for (int y = 0; y < 4; y++) {
				float row = 0.0;

				for (int x = 0; x < 4; x++) {
					ivec2 q = clamp(i + ivec2(x - 1, y - 1), ivec2(0), size - 1);
					row += wx[x] * snow_texel_inside(texelFetch(TEXTURE(]] .. block_name .. [[.snow_map_texture), q, 0).rg, c.z, bias, jump);
				}

				sum += wy[y] * row;
			}

			return sum >= 0.0;
		}

		bool snow_map_contains(vec3 p) {
			return all(greaterThanEqual(p.xy, vec2(0.0))) && all(lessThanEqual(p.xy, vec2(1.0)));
		}

		// marches the view ray towards the fragment through the snow lying on the topmost surface (the snow map, built from
		// the shelter map); a point is in snow when it lies between the snow top and the surface it lies on
		bool march_snow_cover(vec3 eye, inout vec3 world_pos, vec3 surface_normal, out vec3 normal) {
			normal = vec3(0.0, 1.0, 0.0);
			int tex = ]] .. block_name .. [[.snow_map_texture;
			float depth = ]] .. block_name .. [[.surface_snow_depth;

			if (tex == -1 || depth <= 0.0) return false;

			mat4 m = ]] .. block_name .. [[.shelter_matrix;
			vec3 row_x = vec3(m[0].x, m[1].x, m[2].x);
			vec3 row_y = vec3(m[0].y, m[1].y, m[2].y);
			vec3 row_z = vec3(m[0].z, m[1].z, m[2].z);
			float depth_per_meter = length(row_z);
			vec3 to_fragment = world_pos - eye;
			float t_end = length(to_fragment);
			vec3 dir = to_fragment / t_end;
			float rise = max(dot(-dir, -row_z / depth_per_meter), 0.02);
			float t_start = max(t_end - depth * 1.2 / rise, 0.0);
			vec3 start = (m * vec4(eye, 1.0)).xyz;
			vec3 b = (m * vec4(world_pos, 1.0)).xyz;
			start.xy = start.xy * 0.5 + 0.5;
			b.xy = b.xy * 0.5 + 0.5;

			// only the fragment itself may sit a texel's slope below the top surface it was rasterised into; any other point
			// that far under the top surface is under a ledge
			float up = max(dot(surface_normal, -row_z / depth_per_meter), 0.0);
			float bias = 0.05 * depth_per_meter;
			float jump = (0.1 + ]] .. block_name .. [[.shelter_texel_size) * depth_per_meter;
			float own_bias = (0.05 + ]] .. block_name .. [[.shelter_texel_size * 1.5 * sqrt(max(1.0 - up * up, 0.0)) / max(up, 0.2)) * depth_per_meter * step(0.2, up);
			vec3 ray = b - start;
			vec2 safe_ray = vec2(ray.x != 0.0 ? ray.x : 1e-9, ray.y != 0.0 ? ray.y : 1e-9);
			vec2 edge_a = (vec2(0.0) - start.xy) / safe_ray;
			vec2 edge_b = (vec2(1.0) - start.xy) / safe_ray;
			float f_in = max(max(min(edge_a.x, edge_b.x), min(edge_a.y, edge_b.y)), 0.0);
			float f_out = min(min(max(edge_a.x, edge_b.x), max(edge_a.y, edge_b.y)), 1.0);

			if (f_in > f_out) return false;

			float window = max(t_start / t_end, f_in);
			int steps = clamp(int((f_out - window) * t_end / (depth * 0.05)), 8, ]] .. block_name .. [[.snow_march_steps);
			float coarse_step = max(window - f_in, 0.0) / 48.0;
			float fine_step = max(f_out - window, 0.0) / float(steps);
			ivec2 near_size = textureSize(TEXTURE(]] .. block_name .. [[.snow_near_tiles_texture), 0);
			ivec2 far_size = textureSize(TEXTURE(]] .. block_name .. [[.snow_far_tiles_texture), 0);
			float f = f_in;
			float previous = f_in;
			float hit = -1.0;

			for (int i = 0; i < 400; i++) {
				vec3 p = mix(start, b, f);

				if (snow_map_contains(p)) {
					// a tile holds the highest snow top of its texels and a margin; a ray that stays above it over the tile cannot be in snow
					float skip_to = -1.0;

					for (int level = 0; level < 2; level++) {
						ivec2 tiles = level == 0 ? far_size : near_size;
						ivec2 tile = min(ivec2(p.xy * vec2(tiles)), tiles - 1);
						float top = texelFetch(TEXTURE(level == 0 ? ]] .. block_name .. [[.snow_far_tiles_texture : ]] .. block_name .. [[.snow_near_tiles_texture), tile, 0).r;

						if (p.z < top) {
							vec2 low = vec2(tile) / vec2(tiles);
							vec2 high = vec2(tile + 1) / vec2(tiles);
							vec2 exit_f = vec2(
								ray.x > 0.0 ? (high.x - p.x) / ray.x : ray.x < 0.0 ? (low.x - p.x) / ray.x : 1e9,
								ray.y > 0.0 ? (high.y - p.y) / ray.y : ray.y < 0.0 ? (low.y - p.y) / ray.y : 1e9
							);
							float next = f + min(exit_f.x, exit_f.y) + 1e-5;
							float lattice_step = next < window ? coarse_step : fine_step;
							float lattice_base = next < window ? f_in : window;
							next = min(lattice_base + ceil((next - lattice_base) / max(lattice_step, 1e-7)) * lattice_step, f_out);

							if (mix(start, b, next).z < top) {
								skip_to = next;
								break;
							}
						}
					}

					if (skip_to > f) {
						f = skip_to;
						previous = f;

						if (f >= f_out) break;

						continue;
					}
				}

				if (
					snow_map_contains(p) &&
					(f >= 1.0 ? snow_map_inside_smooth(b, max(bias, own_bias), jump) : snow_map_inside(p, bias, jump))
				) {
					hit = f;
					break;
				}

				if (f >= f_out) break;

				previous = f;
				f = min(f + (f < window ? coarse_step : fine_step), f_out);
			}

			if (hit < 0.0) return false;

			if (hit > 0.0) {
				float lo = previous;
				float hi = hit;

				for (int i = 0; i < 6; i++) {
					float mid = 0.5 * (lo + hi);
					if (snow_map_contains(mix(start, b, mid)) && snow_map_inside_smooth(mix(start, b, mid), bias, jump)) {
						hi = mid;
					} else {
						lo = mid;
					}
				}

				hit = hi;
			}

			vec3 c = mix(start, b, hit);
			world_pos = mix(eye, world_pos, hit);
			float e = 1.0 / float(textureSize(TEXTURE(tex), 0).x);
			float center = snow_map_sample(c.xy).r;
			float sl = snow_map_sample(c.xy - vec2(e, 0.0)).r;
			float sr = snow_map_sample(c.xy + vec2(e, 0.0)).r;
			float sd = snow_map_sample(c.xy - vec2(0.0, e)).r;
			float su = snow_map_sample(c.xy + vec2(0.0, e)).r;
			float w_l = sl < 1.5 ? 1.0 - smoothstep(0.5, 1.0, abs(sl - center) / jump) : 0.0;
			float w_r = sr < 1.5 ? 1.0 - smoothstep(0.5, 1.0, abs(sr - center) / jump) : 0.0;
			float w_d = sd < 1.5 ? 1.0 - smoothstep(0.5, 1.0, abs(sd - center) / jump) : 0.0;
			float w_u = su < 1.5 ? 1.0 - smoothstep(0.5, 1.0, abs(su - center) / jump) : 0.0;
			vec2 gradient = vec2(
				(w_r * (sr - center) + w_l * (center - sl)) / max(w_l + w_r, 1.0),
				(w_u * (su - center) + w_d * (center - sd)) / max(w_d + w_u, 1.0)
			) / e;
			normal = normalize(gradient.x * 0.5 * row_x + gradient.y * 0.5 * row_y - row_z);
			vec2 top = snow_map_sample(c.xy);
			surface_snow_force = smoothstep(0.0, SNOW_FULL_COVER_DEPTH, (top.g - top.r) / depth_per_meter);
			return true;
		}

		float get_precipitation_exposure(vec3 world_pos, vec3 normal) {
			vec3 dir = ]] .. block_name .. [[.precipitation_direction;
			float facing = smoothstep(-0.3, 0.2, dot(normal, dir));

			if (facing <= 0.0 || ]] .. block_name .. [[.shelter_texture == -1) return facing;

			mat4 m = ]] .. block_name .. [[.shelter_matrix;
			float texel = ]] .. block_name .. [[.shelter_texel_size;
			vec4 light_space_pos = m * vec4(world_pos + normal * texel * 1.5, 1.0);
			vec3 coords = light_space_pos.xyz / light_space_pos.w;
			coords.xy = coords.xy * 0.5 + 0.5;

			if (any(lessThan(coords, vec3(0.0))) || any(greaterThan(coords, vec3(1.0)))) return facing;

			vec3 row_x = vec3(m[0].x, m[1].x, m[2].x);
			vec3 row_y = vec3(m[0].y, m[1].y, m[2].y);
			vec3 row_z = vec3(m[0].z, m[1].z, m[2].z);
			float depth_per_meter = length(row_z);
			vec2 meters_to_uv = 1.0 / (texel * vec2(textureSize(TEXTURE(]] .. block_name .. [[.shelter_texture), 0)));
			vec3 g = vec3(dot(row_x, normal) / dot(row_x, row_x), dot(row_y, normal) / dot(row_y, row_y), dot(row_z, normal) / dot(row_z, row_z));
			vec2 slope = -2.0 * g.xy * meters_to_uv / (g.z * depth_per_meter);
			slope *= min(1.0, 4.0 / max(length(slope), 1e-6));
			float receiver = coords.z - (SHELTER_MIN_HEIGHT + length(slope) * texel) * depth_per_meter;
			vec2 pixel = gl_FragCoord.xy + 5.588238 * float(]] .. block_name .. [[.surface_frame);
			float angle = fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715)))) * 6.2831853;
			mat2 rotation = mat2(cos(angle), sin(angle), -sin(angle), cos(angle));
			float blocker = texelFetch(TEXTURE(]] .. block_name .. [[.shelter_texture), ivec2(coords.xy * vec2(textureSize(TEXTURE(]] .. block_name .. [[.shelter_texture), 0))), 0).r;

			if (blocker >= receiver) {
				float blocker_sum = 0.0;
				float blocker_count = 0.0;

				for (int i = 0; i < 4; i++) {
					vec2 offset = rotation * SHELTER_TAPS[i] * SHELTER_MAX_BLUR;
					vec4 depths = textureGather(TEXTURE(]] .. block_name .. [[.shelter_texture), coords.xy + offset * meters_to_uv, 0);
					vec4 blocked = vec4(lessThan(depths, vec4(receiver + dot(slope, offset) * depth_per_meter)));
					blocker_sum += dot(depths - dot(slope, offset) * depth_per_meter, blocked);
					blocker_count += dot(blocked, vec4(1.0));
				}

				if (blocker_count == 0.0) return facing;

				blocker = blocker_sum / blocker_count;
			}

			float blur = clamp(SHELTER_BLUR + (coords.z - blocker) / depth_per_meter * ]] .. block_name .. [[.precipitation_spread, SHELTER_BLUR, SHELTER_MAX_BLUR);
			float open = 0.0;

			for (int i = 0; i < 4; i++) {
				vec2 offset = rotation * SHELTER_TAPS[i] * blur;
				vec4 depths = textureGather(TEXTURE(]] .. block_name .. [[.shelter_texture), coords.xy + offset * meters_to_uv, 0);
				open += dot(vec4(greaterThanEqual(depths, vec4(receiver + dot(slope, offset) * depth_per_meter))), vec4(0.0625));
			}

			return facing * open;
		}

		vec2 snow_gradient(vec2 cell) {
			uvec2 v = uvec2(ivec2(cell) + 32768) * uvec2(1664525u, 1013904223u);
			v.x += v.y * 1664525u;
			v.y += v.x * 1664525u;
			v ^= v >> 16u;
			v.x += v.y * 1664525u;
			float angle = float(v.x) * (6.2831853 / 4294967296.0);
			return vec2(cos(angle), sin(angle));
		}

		float snow_noise(vec2 p) {
			vec2 i = floor(p);
			vec2 f = fract(p);
			vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
			return mix(
				mix(dot(snow_gradient(i), f), dot(snow_gradient(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0)), u.x),
				mix(dot(snow_gradient(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0)), dot(snow_gradient(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0)), u.x),
				u.y
			);
		}

		float snow_patches(vec2 p) {
			const mat2 ROTATE = mat2(0.8, 0.6, -0.6, 0.8);
			float n = snow_noise(p * 0.5) * 0.55;
			p = ROTATE * p;
			n += snow_noise(p * 1.9) * 0.3;
			p = ROTATE * p;
			n += snow_noise(p * 7.3) * 0.15;
			return clamp(n + 0.5, 0.0, 1.0);
		}

		void apply_surface_wetness(inout Surface s, inout SurfaceWeather w, float wet) {
			if (wet <= w.wet) return;

			float darkest = mix(1.0, 0.2, w.porosity);
			s.albedo *= mix(1.0, darkest, wet) / mix(1.0, darkest, w.wet);
			w.wet = wet;
			float pooling = smoothstep(RAIN_RUNOFF_SLOPE, RAIN_POOL_SLOPE, s.geometric_N.y);
			float film_roughness = mix(RAIN_RUNOFF_ROUGHNESS, ]] .. block_name .. [[.rain_clearcoat_roughness, pooling);
			add_surface_film(w, wet * ]] .. block_name .. [[.rain_clearcoat * mix(RAIN_RUNOFF_FILM, 1.0, pooling), film_roughness * film_roughness);
		}

		float apply_surface_weather(inout Surface s, inout SurfaceWeather w) {
			float wetness = ]] .. block_name .. [[.surface_wetness;
			float snow_depth = ]] .. block_name .. [[.surface_snow_depth;
			w.snow = 0.0;
			w.wet = 0.0;
			w.film = 0.0;
			w.film_alpha = 1.0;
			w.rain = 0.0;

			if (wetness <= 0.0 && snow_depth <= 0.0) return 0.0;

			float exposure = get_precipitation_exposure(s.world_pos, s.geometric_N);

			if (wetness > 0.0) {
				apply_surface_wetness(s, w, wetness * exposure * w.wet_scale);
				w.rain = exposure;
			}

			if (snow_depth <= 0.0) return 0.0;

			float patches = snow_patches(s.world_pos.xz);
			float hold = smoothstep(0.5, 0.87, s.geometric_N.y + (patches - 0.5) * 0.3);
			float amount = snow_depth / SNOW_FULL_COVER_DEPTH * exposure * w.snow_scale - (1.0 - clamp(s.N.y, 0.0, 1.0)) * 0.3;
			float cover = max(smoothstep(patches * 0.7, patches * 0.7 + 0.3, amount) * hold, surface_snow_force);

			if (cover <= 0.0) return 0.0;

			float snow_wetness = ]] .. block_name .. [[.surface_snow_wetness;
			vec3 snow_albedo = vec3(0.9);
			float snow_roughness = 0.75;
			vec3 snow_normal = s.geometric_N;

			if (]] .. block_name .. [[.snow_albedo_tex >= 0) {
				vec2 uv = vec2(s.world_pos.x, -s.world_pos.z) * ]] .. block_name .. [[.snow_texture_scale;
				snow_albedo = texture(TEXTURE(]] .. block_name .. [[.snow_albedo_tex), uv).rgb;
				snow_roughness = texture(TEXTURE(]] .. block_name .. [[.snow_roughness_tex), uv).r;
				vec3 t = texture(TEXTURE(]] .. block_name .. [[.snow_normal_tex), uv).rgb * 2.0 - 1.0;
				snow_normal = normalize(vec3(t.x, t.z, -t.y) + s.geometric_N - vec3(0.0, 1.0, 0.0));
			}

			snow_albedo *= mix(1.0, 0.6 / 0.9, snow_wetness);
			snow_roughness *= mix(1.0, 0.55 / 0.75, snow_wetness);
			s.albedo = mix(s.albedo, snow_albedo, cover);
			s.roughness_alpha = mix(s.roughness_alpha, snow_roughness * snow_roughness, cover);
			s.metallic *= 1.0 - cover;
			s.N = normalize(mix(s.N, snow_normal, cover));
			w.rain *= 1.0 - cover;
			w.snow = cover;
			return cover;
		}
	]]
end

return surface_weather
