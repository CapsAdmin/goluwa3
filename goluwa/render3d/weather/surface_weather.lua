local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local assets = import("goluwa/assets.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local runoff = import("goluwa/render3d/weather/runoff.lua")
local sky_columns = import("goluwa/render3d/weather/sky_columns.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local surface_features = import("goluwa/render3d/gbuffer/surface_features.lua")
local surface_weather = {}
surface_weather.wetness = 0
surface_weather.snow_depth = 0
surface_weather.rain_rate = 0
surface_weather.precipitation_direction = Vec3(0, 1, 0)
surface_weather.precipitation_spread = 0.2
surface_weather.SNOW_MATERIAL = "materials/examples/snow.lua"
surface_weather.SNOW_TEXTURE_SIZE = 2.4
surface_weather.snow_material = nil
surface_weather.RAIN_MATERIAL = "materials/examples/rain.lua"
surface_weather.rain_material = nil
surface_weather.FILM_CLEARCOAT = 1
surface_weather.FILM_ROUGHNESS = 0.08
surface_weather.SNOW_FULL_COVER_DEPTH = 0.05
-- snow holds on slopes up to the hold slope, which grows with how cohesive it is (its wetness, from dry powder to
-- sticky snow near melting), thinning out over the last SNOW_HOLD_FADE before it
surface_weather.DRY_SNOW_HOLD_SLOPE = math.rad(50)
surface_weather.WET_SNOW_HOLD_SLOPE = math.rad(65)
surface_weather.SNOW_HOLD_FADE = math.rad(25)
-- how steep snow stands where it has no support beside it (height over width), by how cohesive it is
surface_weather.DRY_SNOW_RISE = 1
surface_weather.WET_SNOW_RISE = 4
-- snow gathers into clumps between the leaves of a card that faces up, filling it fully from this depth
surface_weather.SNOW_CLUMP_DEPTH = 0.1
-- snow sifts into what shelters it (the top of a crown) over about this depth below its top
surface_weather.RAIN_FULL_RATE = 8
surface_weather.rain_impact_rate = 0
surface_weather.splash_rate = 0
surface_weather.AGITATION_MIN_DIAMETER = 0.5
surface_weather.SPLASH_MIN_DIAMETER = 3
surface_weather.ground_dust = 0
surface_weather.puddles = 0
surface_weather.block = {
	{"sky_columns", "uint64_t"},
	{"surface_wetness", "float"},
	{"surface_puddles", "float"},
	runoff.block,
	{"surface_snow_depth", "float"},
	{"surface_snow_wetness", "float"},
	{"surface_snow_hold_up", "float"},
	{"surface_snow_full_up", "float"},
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

function surface_weather.GetSnowRise()
	return math.lerp(
		surface_weather.GetSnowWetness(),
		surface_weather.DRY_SNOW_RISE,
		surface_weather.WET_SNOW_RISE
	)
end

function surface_weather.GetSnowHoldSlope()
	return math.lerp(
		surface_weather.GetSnowWetness(),
		surface_weather.DRY_SNOW_HOLD_SLOPE,
		surface_weather.WET_SNOW_HOLD_SLOPE
	)
end

function surface_weather.WriteBlock(self, block)
	block.sky_columns = sky_columns.GetAddress()
	block.surface_wetness = surface_weather.GetWetness()
	block.surface_puddles = atmosphere.IsEnabled() and surface_weather.puddles or 0
	runoff.WriteBlock(block)
	block.surface_snow_depth = atmosphere.IsEnabled() and surface_weather.snow_depth or 0
	block.surface_snow_wetness = surface_weather.GetSnowWetness()
	local hold_slope = surface_weather.GetSnowHoldSlope()
	block.surface_snow_hold_up = math.cos(hold_slope)
	block.surface_snow_full_up = math.cos(hold_slope - surface_weather.SNOW_HOLD_FADE)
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
	-- a film of rain a few tenths of a millimetre thick runs down a wall this fast (laminar, g h^2 / 3 nu)
	local FLOW_SPEED = 0.3
	local FLOW_PERIOD = 1.6
	local AGITATION_STREAK = 0.25
	local SPLASH_CELL = 0.15
	local SPLASH_LAYERS = 2
	local SPLASH_LIFETIME = 0.8
	local SPLASH_RADIUS = SPLASH_CELL
	local SPLASH_WIDTH = 0.03
	local SPLASH_SLOPE = 0.3
	-- a drop's crown: droplets thrown up in a ring that spreads this far over the first share of the splash's life
	local CROWN_RADIUS = 0.025
	local CROWN_SHARE = 0.12
	-- the bubble a drop leaves on standing water, and how white bubbles and crowns look
	local BUBBLE_RADIUS = 0.006
	local FOAM_ALBEDO = 0.65
	-- heavy rain beats the water rough at every scale, so it loses its mirror: the roughness it reaches and the rain
	-- rate (mm/h) that gets it most of the way
	local BEATEN_ROUGHNESS = 0.35
	local BEATEN_RATE = 40
	surface_weather.rain_surface_block = {
		{"rain_time", "float"},
		{"rain_agitation", "float"},
		{"splash_chance", "float"},
		{"splash_alpha", "float"},
		{"foam_mean", "float"},
		{"rain_surface_rate", "float"},
		{"rain_surface_rect", "vec4"},
		{"rain_surface_wind", "vec3"},
		{"rain_surface_map", "int"},
		{"rain_surface_camera", "vec3"},
		{"rain_surface_wind_time", "float"},
		{"rain_surface_top", "float"},
		runoff.block,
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
		block.foam_mean = math.min(
			chance * SPLASH_LAYERS * math.pi * (
					BUBBLE_RADIUS * BUBBLE_RADIUS / 3 + 2 * CROWN_RADIUS * 0.5 * SPLASH_WIDTH * 0.25 * CROWN_SHARE
				) / (
					SPLASH_CELL * SPLASH_CELL
				),
			1
		)
		local rain_map = atmosphere.GetRainMap()
		block.rain_surface_map = rain_map and self:GetTextureIndex(rain_map.texture) or -1
		block.rain_surface_rect[0] = rain_map and rain_map.min_x or 0
		block.rain_surface_rect[1] = rain_map and rain_map.min_z or 0
		block.rain_surface_rect[2] = rain_map and rain_map.inv_size or 0
		block.rain_surface_rect[3] = rain_map and rain_map.mean or 1
		block.rain_surface_top = atmosphere.GetPrecipitationTopAltitude()
		block.rain_surface_rate = surface_weather.rain_rate
		atmosphere.GetWind():CopyToFloatPointer(block.rain_surface_wind)
		block.rain_surface_wind_time = atmosphere.GetWindTime()
		local camera = render3d.GetCamera():GetPosition()
		block.rain_surface_camera[0] = camera.x * atmosphere.METERS_TO_UNITS
		block.rain_surface_camera[1] = atmosphere.PLANET_RADIUS + atmosphere.SEA_LEVEL_HEIGHT + camera.y * atmosphere.METERS_TO_UNITS
		block.rain_surface_camera[2] = camera.z * atmosphere.METERS_TO_UNITS
		runoff.WriteBlock(block)
	end

	function surface_weather.GetRainSurfaceGLSL(block_name)
		return (
			wind_field.GetGLSL() .. runoff.GetGLSL(block_name) .. atmosphere.GetRainGLSL(
				"surface_",
				"1.0",
				"BLOCK.rain_surface_top",
				"BLOCK.rain_surface_map",
				"BLOCK.rain_surface_rect"
			) .. atmosphere.GetRainMotionGLSL(
				"surface_",
				"BLOCK.rain_surface_wind",
				"BLOCK.rain_surface_wind_time",
				"BLOCK.rain_surface_camera"
			) .. (
				[[
			static const float METERS_TO_UNITS = ]] .. string.format("%.9g", atmosphere.METERS_TO_UNITS) .. [[;
			static const float RAIN_SURFACE_GROUND = ]] .. string.format("%.9g", atmosphere.PLANET_RADIUS + atmosphere.SEA_LEVEL_HEIGHT) .. [[;
			static const float AGITATION_SIZE = %f;
			static const float AGITATION_SPEED = %f;
			static const float FLOW_SPEED = %f;
			static const float FLOW_PERIOD = %f;
			static const float AGITATION_STREAK = %f;
			static const float SPLASH_CELL = %f;
			static const int SPLASH_LAYERS = %d;
			static const float SPLASH_LIFETIME = %f;
			static const float SPLASH_RADIUS = %f;
			static const float SPLASH_WIDTH = %f;
			static const float SPLASH_SLOPE = %f;
			static const float SPLASH_CRESTS = 3.0 * 3.14159265;
			static const float CROWN_RADIUS = %f;
			static const float CROWN_SHARE = %f;
			static const float BUBBLE_RADIUS = %f;
			static const float FOAM_ALBEDO = %f;
			static const float BEATEN_ROUGHNESS = %f;
			static const float BEATEN_RATE = %f;

			float3 rain_hash(float3 p) {
				p = frac(p * float3(0.1031, 0.1030, 0.0973));
				p += dot(p, p.yxz + 33.33);
				return frac((p.xxy + p.yxx) * p.zyx);
			}

			float4 rain_noise(float3 x) {
				float3 i = floor(x);
				float3 f = frac(x);
				float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
				float3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
				float3 ga = rain_hash(i) * 2.0 - 1.0;
				float3 gb = rain_hash(i + float3(1.0, 0.0, 0.0)) * 2.0 - 1.0;
				float3 gc = rain_hash(i + float3(0.0, 1.0, 0.0)) * 2.0 - 1.0;
				float3 gd = rain_hash(i + float3(1.0, 1.0, 0.0)) * 2.0 - 1.0;
				float3 ge = rain_hash(i + float3(0.0, 0.0, 1.0)) * 2.0 - 1.0;
				float3 gf = rain_hash(i + float3(1.0, 0.0, 1.0)) * 2.0 - 1.0;
				float3 gg = rain_hash(i + float3(0.0, 1.0, 1.0)) * 2.0 - 1.0;
				float3 gh = rain_hash(i + float3(1.0, 1.0, 1.0)) * 2.0 - 1.0;
				float va = dot(ga, f);
				float vb = dot(gb, f - float3(1.0, 0.0, 0.0));
				float vc = dot(gc, f - float3(0.0, 1.0, 0.0));
				float vd = dot(gd, f - float3(1.0, 1.0, 0.0));
				float ve = dot(ge, f - float3(0.0, 0.0, 1.0));
				float vf = dot(gf, f - float3(1.0, 0.0, 1.0));
				float vg = dot(gg, f - float3(0.0, 1.0, 1.0));
				float vh = dot(gh, f - float3(1.0, 1.0, 1.0));
				return float4(
					va + u.x * (vb - va) + u.y * (vc - va) + u.z * (ve - va) + u.x * u.y * (va - vb - vc + vd) + u.y * u.z * (va - vc - ve + vg) + u.z * u.x * (va - vb - ve + vf) + (-va + vb + vc - vd + ve - vf - vg + vh) * u.x * u.y * u.z,
					ga + u.x * (gb - ga) + u.y * (gc - ga) + u.z * (ge - ga) + u.x * u.y * (ga - gb - gc + gd) + u.y * u.z * (ga - gc - ge + gg) + u.z * u.x * (ga - gb - ge + gf) + (-ga + gb + gc - gd + ge - gf - gg + gh) * u.x * u.y * u.z +
					du * (float3(vb, vc, ve) - va + u.yzx * float3(va - vb - vc + vd, va - vc - ve + vg, va - vb - ve + vf) + u.zxy * float3(va - vb - ve + vf, va - vb - vc + vd, va - vc - ve + vg) + u.yzx * u.zxy * (-va + vb + vc - vd + ve - vf - vg + vh))
				);
			}

			float3 get_rain_agitation_slope(float3 p, float3 N, float3 drift) {
				float3 scale = float3(1.0, AGITATION_STREAK, 1.0) / AGITATION_SIZE;
				float3 gradient = float3(0.0);
				float weight_sum = 0.0;

				for (int copy = 0; copy < 2; copy++) {
					float cycle = frac(BLOCK.rain_time / FLOW_PERIOD + float(copy) * 0.5);
					float weight = 1.0 - abs(cycle * 2.0 - 1.0);
					float t = cycle * FLOW_PERIOD;
					float3 moved = p - drift * t - N * (AGITATION_SPEED * AGITATION_SIZE * t);
					float3 q = moved * scale + float3(float(copy) * 31.7 + floor(BLOCK.rain_time / FLOW_PERIOD + float(copy) * 0.5) * 7.3);
					gradient += (rain_noise(q).yzw + 0.6 * rain_noise(q * 2.3 + 17.1).yzw) * weight;
					weight_sum += weight * weight;
				}

				return gradient * rsqrt(max(weight_sum, 1e-4)) * float3(1.0, AGITATION_STREAK, 1.0) * BLOCK.rain_agitation;
			}

			// the share of the rain rate falling at a point on the ground: under the clouds that rain, moved in sheets and
			// streaks by the wind (rain_motion, the same as the rain in the air)
			float get_rain_surface_rate(float3 world_pos) {
				float3 point = float3(world_pos.x * METERS_TO_UNITS, RAIN_SURFACE_GROUND + world_pos.y * METERS_TO_UNITS, world_pos.z * METERS_TO_UNITS);
				return surface_rain_column(point).x * surface_rain_motion(point);
			}

			// the slope of the rings a splash leaves and in z its foam: the crown of droplets and the bubble
			// on running water a splash drifts with it, so the cells are searched around where splashes halfway through
			// their life came from
			float3 get_rain_splash(float2 p, float chance, float2 velocity) {
				float2 slope = float2(0.0);
				float foam = 0.0;

				for (int layer = 0; layer < SPLASH_LAYERS; layer++) {
					float2 q = p / SPLASH_CELL + float2(float(layer) * 0.37, float(layer) * 0.71);
					float2 cell = floor(q - velocity * (0.5 * SPLASH_LIFETIME / SPLASH_CELL));

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							float2 c = cell + float2(x, y);
							float t = BLOCK.rain_time / SPLASH_LIFETIME + rain_hash(float3(c, float(layer))).x;
							float3 drop = rain_hash(float3(c + floor(t) * 17.13, float(layer) + 7.0));

							if (drop.z >= chance) continue;

							float age = frac(t);
							float2 delta = (q - c - drop.xy) * SPLASH_CELL - velocity * (age * SPLASH_LIFETIME);
							float d = length(delta);

							if (d < 1e-5) continue;

							// drops differ in size, hit at a slant and break the water unevenly: each splash gets its own
							// size and a wobble of its rings around it, and its crown throws a few separate droplets
							float3 shape = rain_hash(float3(c + floor(t) * 5.71, float(layer) + 13.0));
							float size = 0.5 + shape.x;
							float angle = atan2(delta.y, delta.x);
							float wobble = 1.0 + 0.18 * sin(3.0 * angle + shape.y * 6.2832) + 0.1 * sin(5.0 * angle + shape.z * 6.2832);
							float ring = d / (wobble * size);
							// the crown breaks into a few clumps of droplets and the bubbles have ragged edges: noise over the
							// splash, never a regular pattern
							float2 local = delta / size;
							float clumps = smoothstep(0.15, 0.45, rain_noise(float3(local * 90.0, shape.z * 53.0)).x);
							float crown = (ring - min(age / CROWN_SHARE, 1.0) * CROWN_RADIUS) / (SPLASH_WIDTH * 0.6);
							foam = max(foam, max(1.0 - abs(crown), 0.0) * clumps * (1.0 - smoothstep(0.3 * CROWN_SHARE, CROWN_SHARE, age)));

							if (frac(drop.z * 13.7) < 0.3) {
								float pick = frac(drop.z * 7.31);
								float bubble = BUBBLE_RADIUS * size * (0.3 + 1.4 * pick * pick * pick);
								float ragged = d * (1.0 + 0.35 * rain_noise(float3(delta / bubble * 1.5, shape.y * 29.0)).x);
								foam = max(foam, (1.0 - smoothstep(0.6 * bubble, bubble, ragged)) * (1.0 - age) * (0.5 + 0.5 * shape.x));
							}

							float r = (ring - age * SPLASH_RADIUS) / SPLASH_WIDTH;

							if (abs(r) >= 1.0) continue;

							float w = 1.0 - r * r;
							float wave = SPLASH_CRESTS * cos(SPLASH_CRESTS * r) * w * w - 4.0 * r * w * sin(SPLASH_CRESTS * r);
							float fade = (1.0 - age) * (1.0 - age);
							slope += delta / d * (wave / SPLASH_CRESTS * fade * SPLASH_SLOPE * size);
						}
					}
				}

				return float3(slope, foam);
			}

			// runoff running over a surface: low waves across the flow, carried at its speed. two copies of the pattern, each
			// moved for one period and faded out as the other fades in, so a flow that varies from place to place does not
			// stretch it. the noise stays in world space; only the slope along the flow is kept, which turns it into waves
			// across it. in rain the water also carries the bubbles drops beat into it, flecks gathered in patches; foam is
			// how much of the surface they cover where resolved is 1 and their mean elsewhere
			float3 get_runoff_ripple_slope(float3 p, float2 velocity, float bubbles, float resolved, out float foam) {
				float2 along = velocity / length(velocity);
				float gradient = 0.0;
				float weight_sum = 0.0;
				foam = 0.0;

				for (int copy = 0; copy < 2; copy++) {
					float cycle = frac(BLOCK.rain_time / RUNOFF_RIPPLE_PERIOD + float(copy) * 0.5);
					float weight = 1.0 - abs(cycle * 2.0 - 1.0);
					float2 moved = p.xz - velocity * (cycle * RUNOFF_RIPPLE_PERIOD);
					float seed = float(copy) * 31.7 + floor(BLOCK.rain_time / RUNOFF_RIPPLE_PERIOD + float(copy) * 0.5) * 7.3;
					float3 q = float3(moved / RUNOFF_RIPPLE_LENGTH, seed);
					float3 n = rain_noise(q).yzw + 0.5 * rain_noise(q * 2.1 + 11.3).yzw;
					gradient += dot(n.xy, along) * weight;

					if (bubbles > 0.0 && resolved > 0.0) {
						float patches = smoothstep(0.0, 0.2, rain_noise(float3(moved / RUNOFF_FOAM_PATCH, seed + 5.3)).x);
						float flecks = smoothstep(0.32 - 0.2 * bubbles, 0.42 - 0.2 * bubbles, rain_noise(float3(moved / RUNOFF_FOAM_FLECK, seed * 3.1)).x);
						foam += flecks * patches * weight;
					}

					weight_sum += weight * weight;
				}

				foam = lerp(RUNOFF_FOAM_MEAN * bubbles, foam, resolved);
				gradient *= rsqrt(max(weight_sum, 1e-4)) * RUNOFF_RIPPLE_SLOPE;
				return float3(along.x, 0.0, along.y) * gradient;
			}

			// bends and roughens the water coat for falling rain and returns how much of the surface is foam
			float apply_rain_surface(float3 world_pos, float footprint, float rain, inout float3 coat_N, inout float coat_alpha) {
				if (rain <= 0.0) return 0.0;

				float3 N = coat_N;
				float3 slope = float3(0.0);
				float spread = 0.0;
				float foam = 0.0;
				float3 water = N.y > 0.5 ? get_runoff_water(world_pos, N) : float3(0.0);
				float flowing = get_runoff_flowing(water);

				if (flowing > 0.0) {
					float flow_resolved = 1.0 - smoothstep(RUNOFF_RIPPLE_LENGTH * 0.3, RUNOFF_RIPPLE_LENGTH, footprint);
					float bubbles = BLOCK.rain_agitation > 0.0 ? sqrt(get_rain_surface_rate(world_pos) * BLOCK.rain_surface_rate / RUNOFF_FOAM_RATE) : 0.0;
					float runoff_foam;
					slope += get_runoff_ripple_slope(world_pos, water.yz, min(bubbles, 1.0), 1.0 - smoothstep(RUNOFF_FOAM_FLECK * 0.3, RUNOFF_FOAM_FLECK, footprint), runoff_foam) * (flowing * flow_resolved);
					foam = runoff_foam * flowing;
					spread += RUNOFF_RIPPLE_SLOPE * flowing * (1.0 - flow_resolved);
				}

				if (BLOCK.rain_agitation > 0.0) {
					float rate = get_rain_surface_rate(world_pos);
					float agitation = sqrt(rate);
					float resolved = 1.0 - smoothstep(AGITATION_SIZE * 0.3, AGITATION_SIZE, footprint);

					if (resolved > 0.0) {
						// the film runs downhill, and where the runoff gathers enough water it moves with that
						float3 drift = lerp((N * N.y - float3(0.0, 1.0, 0.0)) * FLOW_SPEED, float3(water.y, 0.0, water.z), flowing);
						slope += get_rain_agitation_slope(world_pos, N, drift - N * dot(drift, N)) * (resolved * agitation);
					}

					spread += BLOCK.rain_agitation * agitation * (1.0 - resolved);

					float flatness = max(smoothstep(0.9, 0.98, N.y), flowing);

					float chance = min(BLOCK.splash_chance * rate, 1.0);

					if (chance > 0.0 && flatness > 0.0) {
						float splash_foam = 0.0;
						float splash_resolved = 1.0 - smoothstep(SPLASH_WIDTH * 0.3, SPLASH_WIDTH, footprint);

						if (splash_resolved > 0.0) {
							float3 splash = get_rain_splash(world_pos.xz, chance, flowing > 0.0 ? water.yz : float2(0.0));
							slope += float3(splash.x, 0.0, splash.y) * (flatness * splash_resolved);
							splash_foam = splash.z * splash_resolved;
						}

						foam = max(foam, (splash_foam + BLOCK.foam_mean * rate * (1.0 - splash_resolved)) * flatness * rain);

						spread = length(float2(spread, BLOCK.splash_alpha * agitation * flatness * (1.0 - splash_resolved)));
					}

					float beaten = BEATEN_ROUGHNESS * (1.0 - exp(-BLOCK.rain_surface_rate * rate / BEATEN_RATE)) * flatness;
					spread = length(float2(spread, beaten));
				}

				slope -= N * dot(slope, N);
				coat_N = normalize(N - slope * rain);
				spread *= rain;
				coat_alpha = lerp(min(sqrt(coat_alpha * coat_alpha + spread * spread), 1.0), 1.0, foam);
				return foam;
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
				SPLASH_SLOPE,
				CROWN_RADIUS,
				CROWN_SHARE,
				BUBBLE_RADIUS,
				FOAM_ALBEDO,
				BEATEN_ROUGHNESS,
				BEATEN_RATE
			)
		):gsub("BLOCK%.", block_name .. "."),
		nil
	end
end

function surface_weather.GetGLSL(block_name)
	return surface_features.GetSurfaceGLSL() .. [[

		static const float SNOW_FULL_COVER_DEPTH = ]] .. (
			"%f"
		):format(surface_weather.SNOW_FULL_COVER_DEPTH) .. [[;
		static const float RAIN_POOL_SLOPE = 0.98;
		// puddles: water stands on ground this flat; the depression field's broad scale (m) and the film over the water
		static const float2 PUDDLE_SLOPE = float2(0.96, 0.995);
		static const float PUDDLE_SCALE = 4.0;
		// at full puddles about this much of open flat ground is under water
		static const float PUDDLE_MOST = 0.7;
		static const float PUDDLE_ROUGHNESS = 0.02;
		static const float PUDDLE_RIM = 0.12;

		float grime_cover(float amount, float m, float soft);
		float grime_fbm(float3 p);
		float4 grime_detail(float3 P, float3 N);

		// how low a point of flat ground lies, 0..1, the lowest filling first: broad undulation no flat surface is free of,
		// the stains of the grime detail mask for ragged shores and the cavity the grime cache found (w.hollow)
		float get_puddle_depression(float3 P, float3 N, float hollow) {
			// the noise bunches around its middle; stretched so the share under water follows the amount
			float broad = grime_fbm(float3(P.x, 0.0, P.z) / PUDDLE_SCALE + 3.3);
			float shore = grime_detail(P, N).x;
			return clamp(0.5 + (broad - 0.5) * 3.2 + (shore - 0.5) * 0.25 + hollow * 0.5, 0.0, 1.0);
		}
		static const float RAIN_RUNOFF_SLOPE = 0.7;
		static const float RAIN_RUNOFF_FILM = 0.35;
		static const float RAIN_RUNOFF_ROUGHNESS = 0.3;

		static float surface_snow_force = 0.0;
		// how far the snow was pressed down where it is (0 to 1): packed snow is denser, smoother and a little grey
		static float surface_snow_packed = 0.0;

]] .. sky_columns.GetGLSL() .. [[

		// whether the snow volume's mesh of cascade level gives way at p to another cascade's, dithered over the band
		// where they hand over (the antialiasing blends it)
		bool snow_volume_handed_over(float3 p, int level) {
			float2 share = sky_columns_share(]] .. block_name .. [[.sky_columns, p, level);

			if (all((share >= float2(1.0)))) return false;

			float2 pixel = frag_position.xy + 5.588238 * float(]] .. block_name .. [[.surface_frame);
			float dither = frac(52.9829189 * frac(dot(pixel, float2(0.06711056, 0.00583715))));
			return dither >= share.x || dither < 1.0 - share.y;
		}

		// the share of the falling rain or snow that reaches a point on a surface facing normal: what the sky columns
		// traced (a soft edge under a shelter, a share less through each piece of vegetation above), and all of it facing
		// the fall beyond them
		float get_precipitation_exposure(float3 world_pos, float3 normal) {
			float facing = smoothstep(-0.3, 0.2, dot(normal, ]] .. block_name .. [[.precipitation_direction));
			float traced;

			if (facing > 0.0 && sky_columns_exposure(]] .. block_name .. [[.sky_columns, world_pos, normal, traced)) return facing * traced;

			return facing;
		}

		float2 snow_gradient(float2 cell) {
			uint2 v = uint2(int2(cell) + 32768) * uint2(1664525u, 1013904223u);
			v.x += v.y * 1664525u;
			v.y += v.x * 1664525u;
			v ^= v >> 16u;
			v.x += v.y * 1664525u;
			float angle = float(v.x) * (6.2831853 / 4294967296.0);
			return float2(cos(angle), sin(angle));
		}

		float snow_noise(float2 p) {
			float2 i = floor(p);
			float2 f = frac(p);
			float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
			return lerp(
				lerp(dot(snow_gradient(i), f), dot(snow_gradient(i + float2(1.0, 0.0)), f - float2(1.0, 0.0)), u.x),
				lerp(dot(snow_gradient(i + float2(0.0, 1.0)), f - float2(0.0, 1.0)), dot(snow_gradient(i + float2(1.0, 1.0)), f - float2(1.0, 1.0)), u.x),
				u.y
			);
		}

		// the height is folded in, or the patches would run in streaks straight down steep snow
		float snow_patches(float3 world) {
			float2 p = world.xz + world.y * float2(0.7, -0.5);
			const float2x2 ROTATE = float2x2(0.8, 0.6, -0.6, 0.8);
			float n = snow_noise(p * 0.5) * 0.55;
			p = mul(p, ROTATE);
			n += snow_noise(p * 1.9) * 0.3;
			p = mul(p, ROTATE);
			n += snow_noise(p * 7.3) * 0.15;
			return clamp(n + 0.5, 0.0, 1.0);
		}

		// how much snow a point of a cut out card (leaves) could clump (0 to 1): on cards that face up and get snow
		float snow_leaf_amount(float3 world_pos, float3 normal) {
			float snow_depth = ]] .. block_name .. [[.surface_snow_depth;

			if (snow_depth <= 0.0) return 0.0;

			float3 up_normal = normal.y < 0.0 ? -normal : normal;
			float exposure = get_precipitation_exposure(world_pos, up_normal);
			return clamp(snow_depth / ]] .. string.format("%.3f", surface_weather.SNOW_CLUMP_DEPTH) .. [[, 0.0, 1.0) * exposure * smoothstep(0.1, 0.6, up_normal.y);
		}

		// whether snow clumps over a point of a card that could clump amount there and is as leafy as density around it
		// (0 to 1): clumps fill the gaps between leaves, never the card's empty corners
		float snow_leaf_clump(float3 world_pos, float amount, float density) {
			float noise = snow_patches(world_pos * 6.0);
			return smoothstep(noise, noise + 0.05, amount * min(density * 3.0, 1.0) - 0.1);
		}

		void apply_surface_wetness(inout Surface s, inout SurfaceWeather w, float wet) {
			if (wet <= w.wet) return;

			float darkest = lerp(1.0, 0.2, w.porosity);
			s.albedo *= lerp(1.0, darkest, wet) / lerp(1.0, darkest, w.wet);
			w.wet = wet;
			float pooling = smoothstep(RAIN_RUNOFF_SLOPE, RAIN_POOL_SLOPE, s.geometric_N.y);
			float film_roughness = lerp(RAIN_RUNOFF_ROUGHNESS, ]] .. block_name .. [[.rain_clearcoat_roughness, pooling);
			add_surface_film(w, wet * ]] .. block_name .. [[.rain_clearcoat * lerp(RAIN_RUNOFF_FILM, 1.0, pooling), film_roughness * film_roughness);
		}

		float apply_surface_weather(inout Surface s, inout SurfaceWeather w) {
			float wetness = ]] .. block_name .. [[.surface_wetness;
			float snow_depth = ]] .. block_name .. [[.surface_snow_depth;
			w.snow = 0.0;
			w.wet = 0.0;
			w.film = 0.0;
			w.film_alpha = 1.0;
			w.rain = 0.0;

			if (wetness <= 0.0 && snow_depth <= 0.0 && ]] .. block_name .. [[.surface_puddles <= 0.0 && ]] .. block_name .. [[.runoff_cells == 0ul) return 0.0;

			float exposure = get_precipitation_exposure(s.world_pos, s.geometric_N);

			if (wetness > 0.0) {
				apply_surface_wetness(s, w, wetness * exposure * w.wet_scale);
				w.rain = exposure;
			}

			// how much stands where the wetness allows: a dry place holds no puddles, whatever the amount
			float puddles = ]] .. block_name .. [[.surface_puddles * min(wetness, 1.0) * exposure * smoothstep(PUDDLE_SLOPE.x, PUDDLE_SLOPE.y, s.geometric_N.y);
			// the runoff's water where this surface is the ground it ran over: standing deep enough it covers the surface
			float3 runoff = s.geometric_N.y > 0.5 ? get_runoff_water(s.world_pos, s.geometric_N) : float3(0.0);
			// scaled by the wetness, so the slider takes the water away as it takes the wetness
			float running = smoothstep(RUNOFF_FILM.x, RUNOFF_FILM.y, runoff.x) * min(wetness, 1.0);
			// the waves running over it move against the history the antialiasing keeps
			s.reactive = max(s.reactive, RUNOFF_REACTIVE * running * get_runoff_flowing(runoff));

			if (puddles > 0.0 || running > 0.0) {
				float m = puddles > 0.0 ? get_puddle_depression(s.world_pos, s.geometric_N, w.hollow) : 0.0;
				float water = max(puddles > 0.0 ? grime_cover(puddles * PUDDLE_MOST, m, 0.04) : 0.0, running);
				float rim = max(puddles > 0.0 ? grime_cover(min(puddles * PUDDLE_MOST + PUDDLE_RIM, 1.0), m, 0.15) : 0.0, smoothstep(0.0, RUNOFF_FILM.y, runoff.x));
				apply_surface_wetness(s, w, max(rim, water));
				// standing water fills over the surface's own relief and mirrors
				s.N = normalize(lerp(s.N, s.geometric_N, water));
				add_surface_film(w, water, PUDDLE_ROUGHNESS * PUDDLE_ROUGHNESS);
				w.rain = max(w.rain, water);
			}

			if (snow_depth <= 0.0) return 0.0;

			float patches = snow_patches(s.world_pos);
			float hold = smoothstep(]] .. block_name .. [[.surface_snow_hold_up, ]] .. block_name .. [[.surface_snow_full_up, s.geometric_N.y + (patches - 0.5) * 0.3);
			float snow_exposure = get_precipitation_exposure(s.world_pos, s.geometric_N);
			float amount = snow_depth / SNOW_FULL_COVER_DEPTH * snow_exposure * w.snow_scale - (1.0 - clamp(s.N.y, 0.0, 1.0)) * 0.3;
			float cover = max(smoothstep(patches * 0.7, patches * 0.7 + 0.3, amount) * hold, surface_snow_force);

			if (cover <= 0.0) return 0.0;

			float snow_wetness = ]] .. block_name .. [[.surface_snow_wetness;
			float3 snow_albedo = float3(0.9);
			float snow_roughness = 0.75;
			float3 snow_normal = s.geometric_N;

			if (]] .. block_name .. [[.snow_albedo_tex >= 0) {
				// the textures are laid from above, so on steep snow (a print's wall, a ridge's side) they would stretch
				// into streaks: there they fade to their average
				float2 uv = float2(s.world_pos.x, -s.world_pos.z) * ]] .. block_name .. [[.snow_texture_scale;
				float flat_w = smoothstep(0.35, 0.75, s.geometric_N.y);
				snow_albedo = lerp(TEXTURE(]] .. block_name .. [[.snow_albedo_tex).SampleLevel(uv, 16.0).rgb, sample_texture(TEXTURE(]] .. block_name .. [[.snow_albedo_tex), uv).rgb, flat_w);
				snow_roughness = lerp(TEXTURE(]] .. block_name .. [[.snow_roughness_tex).SampleLevel(uv, 16.0).r, sample_texture(TEXTURE(]] .. block_name .. [[.snow_roughness_tex), uv).r, flat_w);
				float3 t = sample_texture(TEXTURE(]] .. block_name .. [[.snow_normal_tex), uv).rgb * 2.0 - 1.0;
				snow_normal = normalize(lerp(s.geometric_N, normalize(float3(t.x, t.z, -t.y) + s.geometric_N - float3(0.0, 1.0, 0.0)), flat_w));
			}

			snow_albedo *= lerp(1.0, 0.6 / 0.9, snow_wetness) * lerp(1.0, 0.85, surface_snow_packed);
			snow_roughness *= lerp(1.0, 0.55 / 0.75, snow_wetness) * lerp(1.0, 0.7, surface_snow_packed);
			snow_normal = normalize(lerp(snow_normal, s.geometric_N, surface_snow_packed * 0.6));
			s.albedo = lerp(s.albedo, snow_albedo, cover);
			s.roughness_alpha = lerp(s.roughness_alpha, snow_roughness * snow_roughness, cover);
			s.metallic *= 1.0 - cover;
			s.N = normalize(lerp(s.N, snow_normal, cover));
			w.rain *= 1.0 - cover;
			w.snow = cover;
			return cover;
		}
	]]
end

return surface_weather
