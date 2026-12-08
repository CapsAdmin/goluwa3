local pvars = import("goluwa/cli/pvars.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local particles = import("goluwa/render3d/vfx/particles.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local precipitation = {}
precipitation.name = "precipitation"
precipitation.rain_rate = 0
precipitation.snow_rate = 0
local MARSHALL_PALMER_N0 = 8000
local RAIN_MIN_DIAMETER = 1
local RAIN_MAX_DIAMETER = 6
local SNOW_MIN_MELTED_DIAMETER = 0.5
local SNOW_MAX_MELTED_DIAMETER = 3
local SNOW_DENSITY_SCALE = 0.17
local BOX_SIZE = 20
local MAX_RAIN_DROPS = 524288
-- light rain draws this many drops (each standing for many), heavier rain more in proportion to its real count, so a
-- downpour looks denser and not only heavier per streak: one drawn per this many real drops
local RAIN_DRAWN_FLOOR = 131072
local RAIN_DRAWN_PER = 16
local MAX_SNOWFLAKES = 131072
local EXPOSURE_TIME = 1 / 60
-- the droplets splashes throw up: drops this large splash, each throws this many droplets this fast, around the camera
-- in a square this wide; a droplet is spawned where its column's rain rate (rain map, rain_motion) says, so this many
-- times more are kept ready than the mean needs
local SPLASH_MIN_DIAMETER = 1
local SPLASH_DROPLETS = 4
local SPLASH_SPEED = {0.8, 2.0}
local SPLASH_BOX = 24
local SPLASH_HEADROOM = 2
local SPLASH_STANDS_FOR = 4
local SPLASH_GLINT = 6
local MAX_SPLASH_DROPLETS = 65536

function precipitation.SetRain(mm_per_hour)
	precipitation.rain_rate = mm_per_hour
end

function precipitation.GetRain()
	return precipitation.rain_rate
end

function precipitation.SetSnow(mm_per_hour)
	precipitation.snow_rate = mm_per_hour
end

function precipitation.GetSnow()
	return precipitation.snow_rate
end

local function get_rain_lambda()
	return 4.1 * precipitation.rain_rate ^ -0.21
end

local function get_snow_distribution()
	local rate = precipitation.snow_rate
	return 3800 * rate ^ -0.87, 2.55 * rate ^ -0.48
end

local max_particles

local function next_power_of_two(count)
	return 2 ^ math.ceil(math.log(math.max(count, 1), 2))
end

local function get_scaled(physical, base_max)
	local scale = render3d.GetSnappedViewScale()
	return physical * scale ^ 3,
	math.min(base_max * scale ^ 3, math.max(max_particles:Get(), base_max))
end

local function get_drawn(physical, max)
	if physical <= 0 then return 0, 0 end

	local drawn = math.min(math.ceil(physical), max)
	return drawn, physical / drawn
end

function precipitation.GetRainDropCount()
	if precipitation.rain_rate <= 0 then return 0, 0 end

	local lambda = get_rain_lambda()
	local physical, max = get_scaled(
		MARSHALL_PALMER_N0 / lambda * math.exp(-lambda * RAIN_MIN_DIAMETER) * BOX_SIZE ^ 3,
		MAX_RAIN_DROPS
	)
	local scale = render3d.GetSnappedViewScale() ^ 3
	local drawn = math.min(
		math.max(physical / RAIN_DRAWN_PER, math.min(physical, RAIN_DRAWN_FLOOR * scale)),
		max
	)
	return math.ceil(drawn), physical / math.ceil(drawn)
end

function precipitation.GetRainImpactRate(min_diameter)
	if precipitation.rain_rate <= 0 then return 0 end

	local lambda = get_rain_lambda()
	local k = lambda + 0.6
	return MARSHALL_PALMER_N0 * (
			9.65 / lambda * (
				math.exp(-lambda * min_diameter) - math.exp(-lambda * RAIN_MAX_DIAMETER)
			) - 10.3 / k * (
				math.exp(-k * min_diameter) - math.exp(-k * RAIN_MAX_DIAMETER)
			)
		)
end

function precipitation.GetSplashDropletCount()
	if precipitation.rain_rate <= 0 then return 0, 0 end

	local rise = (SPLASH_SPEED[1] + SPLASH_SPEED[2]) / 2
	local airborne = 2 * rise / 9.81
	local scale = render3d.GetSnappedViewScale()
	local physical = precipitation.GetRainImpactRate(SPLASH_MIN_DIAMETER) * SPLASH_DROPLETS * airborne * math.pi * (
			SPLASH_BOX * scale / 2
		) ^ 2 * SPLASH_HEADROOM
	-- each drawn droplet stands for a few, lit as the glint its curved surface throws back (SPLASH_GLINT), never darker
	-- than the rain haze it is in
	return (get_drawn(physical, MAX_SPLASH_DROPLETS)), SPLASH_STANDS_FOR
end

function precipitation.GetSnowflakeCount()
	if precipitation.snow_rate <= 0 then return 0, 0 end

	local n0, lambda = get_snow_distribution()
	return get_drawn(
		get_scaled(
			n0 / lambda * math.exp(-lambda * SNOW_MIN_MELTED_DIAMETER) * BOX_SIZE ^ 3,
			MAX_SNOWFLAKES
		)
	)
end

function precipitation.GetExtinction()
	local extinction = 0

	if precipitation.rain_rate > 0 then
		extinction = extinction + 1.076 * precipitation.rain_rate ^ 0.67 / (10 / math.log(10))
	end

	if precipitation.snow_rate > 0 then
		local n0, lambda = get_snow_distribution()
		local size_scale = 1 + surface_weather.GetSnowWetness()
		extinction = extinction + 3 * math.pi * n0 * size_scale ^ 2 / (
				SNOW_DENSITY_SCALE * lambda ^ 4
			) * 1e-3
	end

	return extinction
end

pvars.StartGroup("Environment", "Precipitation", {store = false, prefix = "feature_"})
local enabled = pvars.Setup2{
	key = "r_feature_precipitation",
	default = true,
	friendly = "precipitation",
	help = "falling rain and snow around the camera",
}
max_particles = pvars.Setup2{
	key = "r_precipitation_max_particles",
	default = 2097152,
	help = "most rain drops or snow flakes drawn at once. the box around a camera that is scaled up holds more of them (the density stays the same), past this each one is drawn heavier instead",
}
pvars.EndGroup()

function precipitation.IsActive()
	return enabled:Get() and
		atmosphere.IsEnabled() and
		(
			precipitation.rain_rate > 0 or
			precipitation.snow_rate > 0
		)
end

local function get_common_glsl()
	return [[
		#ifndef PRECIPITATION_COMMON
		#define PRECIPITATION_COMMON
		#define PRECIPITATION_BOX (]] .. string.format("%.1f", BOX_SIZE) .. [[ * particle_data.view_scale)

		vec3 wrap_into_camera_box(vec3 position) {
			vec3 camera = particle_data.camera_position;
			return camera + (fract((position - camera) / PRECIPITATION_BOX + 0.5) - 0.5) * PRECIPITATION_BOX;
		}

		vec3 get_camera_box_position(vec3 unorm) {
			return particle_data.camera_position + (unorm - 0.5) * PRECIPITATION_BOX;
		}

		// the first surface the rain meets under pos, along the fall (the shelter map)
		bool precipitation_surface(vec3 pos, out vec3 surface) {
			surface = pos;

			if (particle_data.shelter_texture == -1) return false;

			mat4 m = particle_data.shelter_matrix;
			vec4 light_space_pos = m * vec4(pos, 1.0);
			vec3 coords = light_space_pos.xyz / light_space_pos.w;
			coords.xy = coords.xy * 0.5 + 0.5;

			if (any(lessThan(coords.xy, vec2(0.0))) || any(greaterThan(coords.xy, vec2(1.0)))) return false;

			// unfiltered: at a roof edge a filtered depth blends the roof with the ground below it into a height in the air
			ivec2 size = textureSize(TEXTURE(particle_data.shelter_texture), 0);
			float stored = texelFetch(TEXTURE(particle_data.shelter_texture), min(ivec2(coords.xy * vec2(size)), size - 1), 0).r;
			vec3 gradient = vec3(m[0].z, m[1].z, m[2].z);
			surface = pos - gradient * ((coords.z - stored) / dot(gradient, gradient));
			return true;
		}
		#endif
	]]
end

precipitation.rain = particles.Register{
	name = "rain",
	max_count = MAX_RAIN_DROPS,
	medium = "rain",
	after_aa = true,
	streak_time = EXPOSURE_TIME,
	fade_time = 0.3,
	fade_near = 1,
	fade_far = BOX_SIZE * 0.5,
	depth_near = 0.3,
	depth_far = BOX_SIZE,
	IsActive = function()
		return enabled:Get() and atmosphere.IsEnabled() and precipitation.rain_rate > 0
	end,
	GetCount = precipitation.GetRainDropCount,
	GetPoolCount = function()
		return next_power_of_two((precipitation.GetRainDropCount()))
	end,
	block = {
		{"lambda", "float"},
		{"wind", "vec3"},
		{"wind_time", "float"},
	},
	WriteBlock = function(self, block)
		block.lambda = get_rain_lambda()
		atmosphere.GetWind():CopyToFloatPointer(block.wind)
		block.wind_time = atmosphere.GetWindTime()
		return block
	end,
	declarations = get_common_glsl() .. wind_field.GetGLSL() .. [[
		const float RAIN_MIN_DIAMETER = ]] .. string.format("%.2f", RAIN_MIN_DIAMETER) .. [[;
		const float RAIN_MAX_DIAMETER = ]] .. string.format("%.2f", RAIN_MAX_DIAMETER) .. [[;

		vec3 get_rain_velocity(float diameter, vec3 position) {
			return wind_at(position, rain_data.wind, rain_data.wind_time) - vec3(0.0, 9.65 - 10.3 * exp(-0.6 * diameter), 0.0);
		}
	]],
	spawn = [[
		vec3 r = pcg3d_unorm(uvec3(index, generation, 17u));
		vec3 r2 = pcg3d_unorm(uvec3(index, generation, 101u));
		float diameter = min(RAIN_MIN_DIAMETER - log(max(r2.x, 1e-7)) / rain_data.lambda, RAIN_MAX_DIAMETER);
		p.width = diameter * 0.001;
		p.position = get_camera_box_position(r);
		p.velocity = get_rain_velocity(diameter, p.position);
		p.life = mix(8.0, 16.0, r2.y);
	]],
	update = [[

		p.velocity = get_rain_velocity(p.width * 1000.0, p.position);
		vec3 moved = p.position + p.velocity * dt;
		p.position = wrap_into_camera_box(moved);

		if (distance(moved, p.position) > 0.01) particle_previous = p.position;
	]],
	collision = "shelter_map",
	collide = "p.life = 0.0;",
	visibility = [[

		vec3 point = get_atmosphere_camera_origin(p.position);
		vec2 column = rain_column(point);

		if (pcg3d_unorm(uvec3(index, 0u, 311u)).x >= column.x * rain_motion(point) || length(point) - PLANET_RADIUS > column.y) return 0.0;

		vec3 surface;
		vec3 normal;
		return particle_probe_shelter_map(p.position, surface, normal) ? 0.0 : 1.0;
	]],
}
precipitation.splash = particles.Register{
	name = "rain_splash",
	max_count = MAX_SPLASH_DROPLETS,
	medium = "rain",
	after_aa = true,
	streak_time = EXPOSURE_TIME * 2,
	fade_near = 0.5,
	fade_far = SPLASH_BOX * 0.5 * 1.2,
	depth_near = 0.3,
	depth_far = SPLASH_BOX,
	IsActive = function()
		return enabled:Get() and atmosphere.IsEnabled() and precipitation.rain_rate > 0
	end,
	GetCount = precipitation.GetSplashDropletCount,
	GetPoolCount = function()
		return next_power_of_two((precipitation.GetSplashDropletCount()))
	end,
	block = {
		{"wind", "vec3"},
	},
	WriteBlock = function(self, block)
		atmosphere.GetWind():CopyToFloatPointer(block.wind)
		return block
	end,
	declarations = get_common_glsl() .. [[
		#define SPLASH_BOX (]] .. string.format("%.1f", SPLASH_BOX) .. [[ * particle_data.view_scale)
		const vec2 SPLASH_SPEED = vec2(]] .. string.format("%.2f, %.2f", SPLASH_SPEED[1], SPLASH_SPEED[2]) .. [[);
		const float SPLASH_HEADROOM = ]] .. string.format("%.1f", SPLASH_HEADROOM) .. [[;
	]],
	spawn = [[
		vec3 r = pcg3d_unorm(uvec3(index, generation, 401u));
		vec3 r2 = pcg3d_unorm(uvec3(index, generation, 409u));
		vec3 surface;
		// a disc around the camera, so the edge where they fade out is the same distance every way
		vec2 disc = vec2(cos(r.y * 6.2832), sin(r.y * 6.2832)) * sqrt(r.x) * SPLASH_BOX * 0.5;
		bool found = precipitation_surface(particle_data.camera_position + vec3(disc.x, 10.0 * particle_data.view_scale, disc.y), surface);
		vec3 point = get_atmosphere_camera_origin(surface);
		vec3 beside;
		// only flat ground throws droplets up: slanted rain also meets walls, where they would hang in the air
		bool level = found && precipitation_surface(particle_data.camera_position + vec3(disc.x + 0.05, 10.0 * particle_data.view_scale, disc.y), beside) && abs(beside.y - surface.y) < 0.03;
		float share = level ? rain_column(point).x * rain_motion(point) : 0.0;
		float up = mix(SPLASH_SPEED.x, SPLASH_SPEED.y, r2.x);
		float angle = r2.y * 6.2832;
		p.position = surface + vec3(0.0, 0.005, 0.0);
		p.width = mix(0.0015, 0.003, r2.z) * float(r.z * SPLASH_HEADROOM < share);
		p.velocity = vec3(cos(angle), 0.0, sin(angle)) * up * 0.6 + vec3(0.0, up, 0.0) + rain_splash_data.wind * 0.1;
		p.life = 2.0 * up / 9.81;
	]],
	update = [[
		p.velocity.y -= 9.81 * dt;
		p.position += p.velocity * dt;
	]],
	visibility = [[
		return p.width > 0.0 ? 1.0 : 0.0;
	]],
	shade = "p.radiance = p.light * " .. string.format("%.1f", SPLASH_GLINT) .. ";",
}
precipitation.snow = particles.Register{
	name = "snow",
	max_count = MAX_SNOWFLAKES,
	medium = "snow",
	streak_time = EXPOSURE_TIME,
	fade_time = 0.3,
	fade_near = 1,
	fade_far = BOX_SIZE * 0.5,
	depth_near = 0.3,
	depth_far = BOX_SIZE,
	IsActive = function()
		return enabled:Get() and atmosphere.IsEnabled() and precipitation.snow_rate > 0
	end,
	GetCount = precipitation.GetSnowflakeCount,
	GetPoolCount = function()
		return next_power_of_two((precipitation.GetSnowflakeCount()))
	end,
	block = {
		{"lambda", "float"},
		{"wetness", "float"},
		{"wind", "vec3"},
		{"wind_time", "float"},
	},
	WriteBlock = function(self, block)
		block.lambda = select(2, get_snow_distribution())
		block.wetness = surface_weather.GetSnowWetness()
		atmosphere.GetWind():CopyToFloatPointer(block.wind)
		block.wind_time = atmosphere.GetWindTime()
		return block
	end,
	declarations = get_common_glsl() .. wind_field.GetGLSL() .. [[
		const float SNOW_MIN_MELTED_DIAMETER = ]] .. string.format("%.2f", SNOW_MIN_MELTED_DIAMETER) .. [[;
		const float SNOW_MAX_MELTED_DIAMETER = ]] .. string.format("%.2f", SNOW_MAX_MELTED_DIAMETER) .. [[;
		const float SNOW_LAND_TIME = 1.5;
		const float SNOW_DENSITY_SCALE = ]] .. string.format("%.3f", SNOW_DENSITY_SCALE) .. [[;

		struct SnowSway {
			float angular;
			float amplitude;
			float phase;
		};

		SnowSway get_snow_sway(uint index, uint generation) {
			vec3 r = pcg3d_unorm(uvec3(index, generation, 53u));
			vec3 r2 = pcg3d_unorm(uvec3(index, generation, 211u));
			return SnowSway(mix(2.0, 5.0, r2.y), mix(0.03, 0.2, r2.z) * (1.0 - 0.5 * snow_data.wetness), r.x * 61.0);
		}

		vec3 get_snow_sway_offset(SnowSway s, float t) {
			return s.amplitude * vec3(sin(s.angular * t + s.phase), 0.0, cos(s.angular * 0.7 * t + s.phase));
		}

		vec3 get_snow_sway_velocity(SnowSway s, float t) {
			return s.amplitude * s.angular * vec3(cos(s.angular * t + s.phase), 0.0, -0.7 * sin(s.angular * 0.7 * t + s.phase));
		}

		vec3 get_snow_velocity(float diameter, vec3 position) {
			return wind_at(position, snow_data.wind, snow_data.wind_time) - vec3(0.0, 0.8 * pow(diameter, 0.16) * (1.0 + snow_data.wetness), 0.0);
		}
	]],
	spawn = [[
		vec3 r = pcg3d_unorm(uvec3(index, generation, 53u));
		vec3 r2 = pcg3d_unorm(uvec3(index, generation, 211u));
		float melted = min(SNOW_MIN_MELTED_DIAMETER - log(max(r2.x, 1e-7)) / snow_data.lambda, SNOW_MAX_MELTED_DIAMETER);
		float diameter = sqrt(melted * melted * melted / SNOW_DENSITY_SCALE) * (1.0 + snow_data.wetness);
		p.width = diameter * 0.001;
		p.position = get_camera_box_position(r);
		p.velocity = get_snow_velocity(diameter, p.position);
		p.life = mix(12.0, 24.0, r2.y);
	]],
	update = [[

		if (p.user.y == 1u) {
			p.velocity = vec3(0.0);

			if (p.age - uintBitsToFloat(p.user.z) >= SNOW_LAND_TIME) p.life = 0.0;

			return;
		}

		SnowSway sway = get_snow_sway(index, p.user.x);
		vec3 velocity = get_snow_velocity(p.width * 1000.0, p.position);
		vec3 moved = p.position + velocity * dt + get_snow_sway_offset(sway, p.age) - get_snow_sway_offset(sway, p.age - dt);
		p.position = wrap_into_camera_box(moved);
		p.velocity = velocity + get_snow_sway_velocity(sway, p.age);

		if (distance(moved, p.position) > 0.01) particle_previous = p.position;
	]],
	collision = "shelter_map",
	collide = [[
		particle_stick(p, hit, normal);
		p.user.y = 1u;
		p.user.z = floatBitsToUint(p.age);
	]],
	visibility = [[

		if (p.user.y == 1u) return 1.0 - smoothstep(0.0, SNOW_LAND_TIME, p.age - uintBitsToFloat(p.user.z));

		vec3 surface;
		vec3 normal;
		return particle_probe_shelter_map(p.position, surface, normal) ? 0.0 : 1.0;
	]],
}
return precipitation
