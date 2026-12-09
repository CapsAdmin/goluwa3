local pvars = import("goluwa/cli/pvars.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local particles = import("goluwa/render3d/vfx/particles.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local precipitation = {}
precipitation.name = "precipitation"
precipitation.rain_rate = 0
precipitation.snow_rate = 0
local MARSHALL_PALMER_N0 = 8000
local RAIN_MIN_DIAMETER = 1
local RAIN_MAX_DIAMETER = 6
local SNOW_MIN_MELTED_DIAMETER = 0.5
local SNOW_MAX_MELTED_DIAMETER = 3.8
local SNOW_DENSITY_SCALE = 0.17
-- a flake is drawn where it is big enough to see, about a pixel or more: within a box this many metres wide per
-- millimetre of its diameter around the camera (at most the precipitation box); farther ones are in the haze
local SNOW_BOX_PER_MM = 2.7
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
-- a splash throws a few droplets of its own sizes along their own arcs, most low and slow, a few higher; the splashes of a
-- group of slots share one impact point and window of time
local SPLASH_GROUP = 6
local SPLASH_WINDOW = 0.2
local SPLASH_BOX = 40
local SPLASH_HEADROOM = 2
local SPLASH_STANDS_FOR = 4
local MAX_SPLASH_DROPLETS = 131072
-- one drawn per this many real droplets, so their number follows the rain rate up to the cap at a downpour
local SPLASH_DRAWN_PER = 140
-- drips off the edges of roofs and overhangs: looked for around the camera in a square this wide, an edge is where the
-- surface the rain meets drops this much within DRIP_REACH; a drip is let go at most this often per try at full rain
local DRIP_POOL = 65536
local DRIP_BOX = 30
local DRIP_REACH = 0.3
local DRIP_DROP = 0.6
local DRIP_CHANCE = 0.5
-- an edge in rain runs in strands of drops one after another, so a drawn drip is a wide streak standing for a few
local DRIP_STRAND = 8
local DRIP_EXPOSURE = 0.08
-- water gathers and drips from the same points along an edge, this far apart, so the drops line up into strands; a
-- slot that found one keeps dripping from it for DRIP_STAY seconds, a drop every DRIP_INTERVAL at full rain
local DRIP_SPACING = 0.2
local DRIP_STAY = {15, 30}
local DRIP_INTERVAL = {0.1, 0.5}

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

	local scale = render3d.GetSnappedViewScale()
	local physical = precipitation.GetRainImpactRate(SPLASH_MIN_DIAMETER) * SPLASH_WINDOW * SPLASH_GROUP * math.pi * (
			SPLASH_BOX * scale / 2
		) ^ 2 * SPLASH_HEADROOM
	-- each drawn droplet stands for a few, lit like the rain
	return math.min(math.ceil(physical / SPLASH_DRAWN_PER), MAX_SPLASH_DROPLETS),
	SPLASH_STANDS_FOR
end

-- the flakes drawn: every one inside its own box, which grows with its size up to the precipitation box. returns how
-- many that is, the box width per millimetre of diameter (smaller when they would not all fit), the melted diameter
-- where the box stops growing, and the share of flakes below it
local function get_snow_population()
	local n0, lambda = get_snow_distribution()
	local scale = render3d.GetSnappedViewScale()
	local box = BOX_SIZE * scale
	local size_per_melted = (1 + surface_weather.GetSnowWetness()) / math.sqrt(SNOW_DENSITY_SCALE)
	local _, max = get_scaled(0, MAX_SNOWFLAKES)
	local per_mm = SNOW_BOX_PER_MM * scale
	local near, far, cap

	for _ = 1, 4 do
		cap = math.min(
			math.max((box / (per_mm * size_per_melted)) ^ (2 / 3), SNOW_MIN_MELTED_DIAMETER),
			SNOW_MAX_MELTED_DIAMETER
		)
		near = 0
		local steps = 64
		local step = (cap - SNOW_MIN_MELTED_DIAMETER) / steps

		for i = 0, steps - 1 do
			local melted = SNOW_MIN_MELTED_DIAMETER + (i + 0.5) * step
			near = near + n0 * math.exp(-lambda * melted) * (
					per_mm * size_per_melted * melted ^ 1.5
				) ^ 3 * step
		end

		far = n0 * box ^ 3 * (
				math.exp(-lambda * cap) - math.exp(-lambda * SNOW_MAX_MELTED_DIAMETER)
			) / lambda

		if near + far <= max then break end

		per_mm = per_mm * (max / (near + far)) ^ (1 / 3)
	end

	return near + far, per_mm, cap, near / math.max(near + far, 1e-9)
end

function precipitation.GetSnowflakeCount()
	if precipitation.snow_rate <= 0 then return 0, 0 end

	local _, max = get_scaled(0, MAX_SNOWFLAKES)
	-- a flake is opaque, so one drawn flake cannot stand for several by being more opaque: each is one flake
	return math.min(math.ceil((get_snow_population())), max), 1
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
	streak_opacity = 0.2,
	streak_fade = 0.8,
	streak_ripple = 0.35,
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
	streak_opacity = 0.2,
	streak_fade = 0.6,
	streak_ripple = 0.0,
	max_count = MAX_SPLASH_DROPLETS,
	medium = "rain",
	after_aa = true,
	streak_time = EXPOSURE_TIME * 2,
	fade_near = 0.5,
	fade_far = SPLASH_BOX * 0.5,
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
		{"time", "float"},
	},
	WriteBlock = function(self, block)
		atmosphere.GetWind():CopyToFloatPointer(block.wind)
		block.time = system.GetElapsedTime() % 4096
		return block
	end,
	declarations = get_common_glsl() .. [[
		#define SPLASH_BOX (]] .. string.format("%.1f", SPLASH_BOX) .. [[ * particle_data.view_scale)
		const uint SPLASH_GROUP = ]] .. SPLASH_GROUP .. [[u;
		const float SPLASH_WINDOW = ]] .. string.format("%.3f", SPLASH_WINDOW) .. [[;
		const float SPLASH_HEADROOM = ]] .. string.format("%.1f", SPLASH_HEADROOM) .. [[;
	]],
	spawn = [[
		// the group's splash in this window of time: where it hit, whether the rain there makes one
		uint group = index / SPLASH_GROUP;
		float phase = pcg3d_unorm(uvec3(group, 0u, 397u)).x;
		float clock = rain_splash_data.time / SPLASH_WINDOW + phase;
		uint window = uint(floor(clock));
		float since = fract(clock) * SPLASH_WINDOW;
		vec3 e = pcg3d_unorm(uvec3(group, window, 401u));
		float radius = SPLASH_BOX * 0.5;
		// a disc around the camera, thinning toward its rim so it ends where nothing is left to fade
		vec2 disc = vec2(cos(e.y * 6.2832), sin(e.y * 6.2832)) * sqrt(e.x) * radius;
		vec3 surface;
		bool found = precipitation_surface(particle_data.camera_position + vec3(disc.x, 10.0 * particle_data.view_scale, disc.y), surface);
		vec3 beside;
		// only flat ground throws droplets up: slanted rain also meets walls, where they would hang in the air
		bool level = found && precipitation_surface(particle_data.camera_position + vec3(disc.x + 0.05, 10.0 * particle_data.view_scale, disc.y), beside) && abs(beside.y - surface.y) < 0.03;
		vec3 point = get_atmosphere_camera_origin(surface);
		float share = level ? rain_column(point).x * rain_motion(point) * (1.0 - smoothstep(0.25, 1.0, length(disc) / radius)) : 0.0;
		bool splash = e.z * SPLASH_HEADROOM < share;
		// this droplet's own throw: mostly low and slow, now and then a high one, any way round
		vec3 d = pcg3d_unorm(uvec3(index, window, 419u));
		vec3 d2 = pcg3d_unorm(uvec3(index, window, 421u));
		float up = 0.35 + 1.1 * d.x * d.x * d.x;
		float out_speed = 0.15 + 0.9 * d.y * d.y;
		vec3 thrown = vec3(cos(d.z * 6.2832) * out_speed, up, sin(d.z * 6.2832) * out_speed) + rain_splash_data.wind * 0.05;
		vec3 start = surface + vec3(0.0, 0.003, 0.0) + vec3(d2.y - 0.5, 0.0, d2.z - 0.5) * 0.02;
		p.position = start + thrown * since - vec3(0.0, 4.905 * since * since, 0.0);
		p.velocity = thrown - vec3(0.0, 9.81 * since, 0.0);
		p.width = splash ? mix(0.0008, 0.003, d2.x * d2.x) : 0.0;
		p.life = max(SPLASH_WINDOW - since, 0.01);
		p.user.y = floatBitsToUint(surface.y);
	]],
	update = [[
		p.velocity.y -= 9.81 * dt;
		p.position += p.velocity * dt;
	]],
	visibility = [[
		// a droplet that fell back is gone until its group's next splash
		return p.width > 0.0 && p.position.y > uintBitsToFloat(p.user.y) ? 1.0 : 0.0;
	]],
}
precipitation.drip = particles.Register{
	name = "rain_drip",
	streak_opacity = 0.25,
	streak_fade = 0.7,
	streak_ripple = 0.4,
	max_count = DRIP_POOL,
	medium = "rain",
	after_aa = true,
	streak_time = DRIP_EXPOSURE,
	fade_near = 0.3,
	fade_far = DRIP_BOX * 0.5,
	depth_near = 0.3,
	depth_far = DRIP_BOX,
	IsActive = function()
		return enabled:Get() and atmosphere.IsEnabled() and precipitation.rain_rate > 0
	end,
	GetCount = function()
		return DRIP_POOL, DRIP_STRAND
	end,
	block = {
		{"wind", "vec3"},
		{"chance", "float"},
	},
	WriteBlock = function(self, block)
		atmosphere.GetWind():CopyToFloatPointer(block.wind)
		block.chance = DRIP_CHANCE * (1 - math.exp(-precipitation.rain_rate / 10))
		return block
	end,
	declarations = get_common_glsl() .. [[
		#define DRIP_BOX (]] .. string.format("%.1f", DRIP_BOX) .. [[ * particle_data.view_scale)
		const float DRIP_REACH = ]] .. string.format("%.2f", DRIP_REACH) .. [[;
		const float DRIP_DROP = ]] .. string.format("%.2f", DRIP_DROP) .. [[;
		const float DRIP_SPACING = ]] .. string.format("%.2f", DRIP_SPACING) .. [[;
		const vec2 DRIP_WIDTH = vec2(0.005, 0.011);
		const vec2 DRIP_STAY = vec2(]] .. string.format("%.1f, %.1f", DRIP_STAY[1], DRIP_STAY[2]) .. [[);
		const vec2 DRIP_INTERVAL = vec2(]] .. string.format("%.2f, %.2f", DRIP_INTERVAL[1], DRIP_INTERVAL[2]) .. [[);

		// the lip the slot drips from is kept in sprite.xzw (sprite.y stays 0, it marks sprite particles), the age it lets
		// go of the next drop at in user.z and the height of the ground the drops land on in user.y: with slanted rain the
		// shelter map counts the fall under the lip as sheltered, so its collision would never see them land
		void drip_release(inout Particle p, uint index, float share) {
			float r = pcg3d_unorm(uvec3(index, floatBitsToUint(p.age), 521u)).x;
			p.position = vec3(p.sprite.x, p.sprite.z, p.sprite.w);
			p.velocity = vec3(0.0, -0.2, 0.0);
			float strength = (p.width - DRIP_WIDTH.x) / (DRIP_WIDTH.y - DRIP_WIDTH.x);
			p.user.z = floatBitsToUint(p.age + mix(DRIP_INTERVAL.x, DRIP_INTERVAL.y, r) / max(rain_drip_data.chance * share * (0.1 + 1.5 * strength), 0.02));
		}

		float drip_height(vec3 pos) {
			vec3 s;
			precipitation_surface(pos, s);
			return s.y;
		}
	]],
	spawn = [[
		vec3 r = pcg3d_unorm(uvec3(index, generation, 503u));
		vec3 r2 = pcg3d_unorm(uvec3(index, generation, 509u));
		vec3 above = particle_data.camera_position + vec3((r.x - 0.5) * DRIP_BOX, 10.0 * particle_data.view_scale, (r.y - 0.5) * DRIP_BOX);
		vec3 dir = vec3(cos(r.z * 6.2832), 0.0, sin(r.z * 6.2832));
		vec3 top;
		vec3 out_surface;
		vec3 inner;
		// a lip is flat just inside it: with slanted rain the map also sees walls, whose height changes everywhere
		bool edge = precipitation_surface(above, top) && precipitation_surface(above + dir * DRIP_REACH, out_surface) && top.y - out_surface.y > DRIP_DROP && precipitation_surface(above - dir * 0.1, inner) && abs(inner.y - top.y) < 0.05;
		float lo = 0.0;
		float hi = DRIP_REACH;
		vec3 last = top;

		if (edge) {
			for (int i = 0; i < 5; i++) {
				float mid = 0.5 * (lo + hi);
				vec3 s;
				precipitation_surface(above + dir * mid, s);

				if (top.y - s.y > DRIP_DROP) {
					hi = mid;
				} else {
					lo = mid;
					last = s;
				}
			}
		}

		// the surface the rain meets lies along its slant, not under the column the lookup started from: the lip is that
		// last hit on the roof, nudged off it
		vec3 lip = last + dir * 0.02;
		float strength = 0.0;

		if (edge) {
			// the edge's own direction from the heights around the lip, then the nearest drip point along it
			vec3 inside = above + dir * (lo - 0.02);
			vec2 slope = vec2(drip_height(inside + vec3(0.1, 0.0, 0.0)) - drip_height(inside - vec3(0.1, 0.0, 0.0)), drip_height(inside + vec3(0.0, 0.0, 0.1)) - drip_height(inside - vec3(0.0, 0.0, 0.1)));
			vec2 outward = length(slope) > 1e-3 ? -normalize(slope) : dir.xz;
			vec2 along_dir = vec2(-outward.y, outward.x);
			float along = dot(lip.xz, along_dir);
			// water gathers unevenly: each stretch of edge has its drip point somewhere in it, and how strongly it drips
			// (some steadily, most now and then, some not at all) is kept in the drop's width, so it lasts the slot's stay
			float cell = floor(along / DRIP_SPACING);
			vec3 h = pcg3d_unorm(uvec3(ivec3(int(cell), int(floor(dot(lip.xz, outward) / 0.3)), int(floor(lip.y / 0.3)))));
			lip.xz += along_dir * ((cell + 0.1 + 0.8 * h.x) * DRIP_SPACING - along);
			strength = h.z < 0.35 ? 0.0 : h.y * h.y;
		}
		vec3 point = get_atmosphere_camera_origin(lip);
		float share = rain_column(point).x * rain_motion(point);
		edge = edge && strength > 0.0 && r2.x < rain_drip_data.chance * share;
		p.sprite = vec4(lip.x, 0.0, lip.y - 0.03, lip.z);
		p.user.y = floatBitsToUint(out_surface.y);
		p.width = edge ? mix(DRIP_WIDTH.x, DRIP_WIDTH.y, strength) : 0.0;
		p.life = edge ? mix(DRIP_STAY.x, DRIP_STAY.y, r2.z) : mix(0.02, 0.1, r2.z);

		if (edge) drip_release(p, index, share);
	]],
	update = [[
		if (p.width <= 0.0) return;

		if (p.age < uintBitsToFloat(p.user.z)) {
			p.position = vec3(p.sprite.x, p.sprite.z, p.sprite.w);
			p.velocity = vec3(0.0);
			particle_previous = p.position;
			return;
		}

		// a falling drop reaches its terminal speed and the wind takes it along
		p.velocity.y = max(p.velocity.y - 9.81 * dt, -8.5);
		p.velocity.xz = mix(p.velocity.xz, rain_drip_data.wind.xz, 1.0 - exp(-dt * 0.4));
		p.position += p.velocity * dt;

		if (p.position.y <= uintBitsToFloat(p.user.y)) {
			vec3 lip = get_atmosphere_camera_origin(vec3(p.sprite.x, p.sprite.z, p.sprite.w));
			drip_release(p, index, rain_column(lip).x * rain_motion(lip));
			particle_previous = p.position;
		}
	]],
	visibility = [[
		return p.width > 0.0 && p.age >= uintBitsToFloat(p.user.z) ? 1.0 : 0.0;
	]],
}
precipitation.snow = particles.Register{
	name = "snow",
	max_count = MAX_SNOWFLAKES,
	medium = "snow",
	after_aa = true,
	streak_time = EXPOSURE_TIME * 0.5,
	streak_softness = 3,
	-- an opaque flake drawn this much wider than it is, so the soft profile peaks at about full cover instead of
	-- clipping into a hard edge: 1 / sqrt of the profile's mean over a round end (pi / 16 at softness 3)
	streak_spread = 2.26,
	fade_time = 0.3,
	fade_near = 0.4,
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
		{"box_per_mm", "float"},
		{"cap_melted", "float"},
		{"near_share", "float"},
	},
	WriteBlock = function(self, block)
		block.lambda = select(2, get_snow_distribution())
		local _, per_mm, cap, near_share = get_snow_population()
		block.box_per_mm = per_mm
		block.cap_melted = cap
		block.near_share = near_share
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

		float get_snow_box(float width) {
			return min(PRECIPITATION_BOX, snow_data.box_per_mm * width * 1000.0);
		}

		// the melted diameter of a drawn flake: flakes are drawn within a box whose volume grows as their melted diameter
		// to the 4.5, so below the cap that weights the exponential size spectrum into a gamma of shape 5.5 (five
		// exponentials and half a squared normal), and above it the spectrum stays as it is
		float sample_snow_melted(uint index, uint generation) {
			vec3 pick = pcg3d_unorm(uvec3(index, generation, 307u));

			if (pick.x >= snow_data.near_share) {
				float span = 1.0 - exp(-snow_data.lambda * (SNOW_MAX_MELTED_DIAMETER - snow_data.cap_melted));
				return snow_data.cap_melted - log(max(1.0 - pick.y * span, 1e-7)) / snow_data.lambda;
			}

			for (uint k = 0u; k < 8u; k++) {
				vec3 a = pcg3d_unorm(uvec3(index, generation, 311u + k * 3u));
				vec3 b = pcg3d_unorm(uvec3(index, generation, 312u + k * 3u));
				float z = sqrt(-2.0 * log(max(b.x, 1e-7))) * cos(6.2831853 * b.y);
				float melted = (-log(max(a.x * a.y * a.z, 1e-30)) - log(max(b.z * pick.z, 1e-30)) + 0.5 * z * z) / snow_data.lambda;

				if (melted >= SNOW_MIN_MELTED_DIAMETER && melted <= snow_data.cap_melted) return melted;

				pick.z = fract(pick.z * 7.31 + 0.137);
			}

			return mix(SNOW_MIN_MELTED_DIAMETER, snow_data.cap_melted, pick.y);
		}
		// the eddies a flake falls through, too small for the wind field: this wide, this fast in still air and this share
		// of the wind's speed faster in wind, turning over at this rate per second
		const float SNOW_EDDY_SCALE = 1.5;
		const float SNOW_EDDY_SPEED = 0.15;
		const float SNOW_EDDY_GUST = 0.3;
		const float SNOW_EDDY_EVOLUTION = 0.5;
		const float SNOW_EDDY_GRADIENT_RMS = ]] .. string.format("%.3f", wind_field.GRADIENT_RMS) .. [[;
		const float SNOW_EDDY_VALUE_RMS = ]] .. string.format("%.3f", wind_field.VALUE_RMS) .. [[;

		struct SnowSway {
			float angular;
			float amplitude;
			float phase;
			float irregular;
		};

		// big flakes are loose aggregates that catch the air: they fall slower and sway wider, slower and less regularly
		float get_snow_looseness(float diameter) {
			return smoothstep(4.0, 15.0, diameter);
		}

		SnowSway get_snow_sway(uint index, uint generation, float diameter) {
			vec3 r = pcg3d_unorm(uvec3(index, generation, 53u));
			vec3 r2 = pcg3d_unorm(uvec3(index, generation, 211u));
			float loose = get_snow_looseness(diameter);
			return SnowSway(mix(2.0, 5.0, r2.y) * mix(1.0, 0.5, loose), mix(0.03, 0.2, r2.z) * mix(1.0, 2.5, loose) * (1.0 - 0.5 * snow_data.wetness), r.x * 61.0, mix(0.15, 0.6, loose) * r.y);
		}

		vec3 get_snow_sway_offset(SnowSway s, float t) {
			float w = s.angular;
			return s.amplitude * vec3(sin(w * t + s.phase) + s.irregular * sin(2.7 * w * t + 2.0 * s.phase), 0.0, cos(0.7 * w * t + s.phase) + s.irregular * cos(1.9 * w * t + 3.0 * s.phase));
		}

		vec3 get_snow_sway_velocity(SnowSway s, float t) {
			float w = s.angular;
			return s.amplitude * w * vec3(cos(w * t + s.phase) + 2.7 * s.irregular * cos(2.7 * w * t + 2.0 * s.phase), 0.0, -0.7 * sin(0.7 * w * t + s.phase) - 1.9 * s.irregular * sin(1.9 * w * t + 3.0 * s.phase));
		}

		vec3 get_snow_eddy(vec3 p) {
			float speed = SNOW_EDDY_SPEED + SNOW_EDDY_GUST * length(snow_data.wind.xz);
			vec3 q = (p - snow_data.wind * snow_data.wind_time) / SNOW_EDDY_SCALE;
			float t = snow_data.wind_time * SNOW_EDDY_EVOLUTION;
			vec3 a = wind_field_noise(vec3(q.x, q.z, t + q.y * 0.5));
			vec3 b = wind_field_noise(vec3(q.z + 17.3, q.x - 4.1, t + 9.7 + q.y * 0.5));
			return speed * vec3(a.z / SNOW_EDDY_GRADIENT_RMS, 0.5 * (b.x - 0.5) / SNOW_EDDY_VALUE_RMS, -a.y / SNOW_EDDY_GRADIENT_RMS);
		}

		// flakes of one size still fall at different speeds (their shape, how rimed they are), by fall
		vec3 get_snow_velocity(float diameter, float fall, vec3 position) {
			return wind_at(position, snow_data.wind, snow_data.wind_time) + get_snow_eddy(position) - vec3(0.0, 0.8 * fall * pow(diameter, 0.16) * (1.0 + snow_data.wetness) * mix(1.0, 0.65, get_snow_looseness(diameter)), 0.0);
		}
	]],
	spawn = [[
		vec3 r = pcg3d_unorm(uvec3(index, generation, 53u));
		vec3 r2 = pcg3d_unorm(uvec3(index, generation, 211u));
		float melted = sample_snow_melted(index, generation);
		float diameter = sqrt(melted * melted * melted / SNOW_DENSITY_SCALE) * (1.0 + snow_data.wetness);
		p.width = diameter * 0.001;
		p.position = particle_data.camera_position + (r - 0.5) * get_snow_box(p.width);
		p.velocity = get_snow_velocity(diameter, mix(0.8, 1.25, pcg3d_unorm(uvec3(index, generation, 97u)).x), p.position);
		p.life = mix(12.0, 24.0, r2.y);
	]],
	update = [[

		if (p.user.y == 1u) {
			p.velocity = vec3(0.0);

			if (p.age - uintBitsToFloat(p.user.z) >= SNOW_LAND_TIME) p.life = 0.0;

			return;
		}

		SnowSway sway = get_snow_sway(index, p.user.x, p.width * 1000.0);
		vec3 velocity = get_snow_velocity(p.width * 1000.0, mix(0.8, 1.25, pcg3d_unorm(uvec3(index, p.user.x, 97u)).x), p.position);
		vec3 moved = p.position + velocity * dt + get_snow_sway_offset(sway, p.age) - get_snow_sway_offset(sway, p.age - dt);
		float box = get_snow_box(p.width);
		p.position = particle_data.camera_position + (fract((moved - particle_data.camera_position) / box + 0.5) - 0.5) * box;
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

		float box = get_snow_box(p.width);
		float within = 1.0 - smoothstep(0.35 * box, 0.5 * box, distance(p.position, particle_data.camera_position));
		// flakes drift with the eddies about this far sideways per metre they fall, and sway about the base radius, so
		// they reach some way in under a shelter
		float spread = (SNOW_EDDY_SPEED + SNOW_EDDY_GUST * length(snow_data.wind.xz)) / 0.9;
		return within * particle_shelter_open(p.position, spread, 0.2, fract(float(index) * 0.6180339));
	]],
}
return precipitation
