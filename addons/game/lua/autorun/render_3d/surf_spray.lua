-- Drops torn off the thrown edge of the simulated breakers (render3d/water/breaker_lip.lua), and drops flung up where
-- the simulated water strikes a rock (render3d/water/nearshore.lua). They are born on the gpu from the same shape the
-- water pass draws and the same water, with the speed it has there. Bodies slamming into the water throw a crown of
-- the same drops, and a jet as the hole they leave closes (render3d/water/impacts.lua)
local event = import("goluwa/event.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local shaders = import("goluwa/render3d/vfx/particle_shaders.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water = import("goluwa/render3d/water/water.lua")
local breaker_lip = import("goluwa/render3d/water/breaker_lip.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local water_impacts = import("goluwa/render3d/water/impacts.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local Color = import("goluwa/structs/color.lua")
-- drops tried for in a second, those that find no thrown edge are never born
local RATE = 18000
local MAX_PARTICLES = 32768
-- how far to either side along the shore the camera's drops are born
local RANGE = 60
local DROP_GLSL = [[
void update(emitters_t e, uint index, float dt, float t, inout Particle p) {
	// taken along by the gusting wind, the fine ones readily and the big ones hardly
	float3 air = wind_at(p.position, float3(spray_wind.x, 0.0, spray_wind.y), spray_info.w);
	p.velocity.xz = lerp(p.velocity.xz, air.xz, 1.0 - exp(-dt * 0.008 / p.sprite.w));
	if (p.velocity.y < 0.0 && p.position.y < p.sprite.z) p.life = 0.0;

	// never much thinner than a pixel, or it flickers
	p.width = max(p.sprite.w, distance(p.position, spray_eye) * 0.0012);
}

float visibility(emitters_t e, uint index, float t, Particle p) {
	// what was widened to be seen covers that much less
	// the big ones are loose water, seen through
	return sqrt(p.sprite.w / max(p.width, p.sprite.w)) * lerp(1.0, 0.55, smoothstep(0.012, 0.03, p.sprite.w)) * (1.0 - smoothstep(0.6, 1.0, t));
}
]]
shaders.Register(
	"surf_lip_drops",
	{
		Sprite = "Sprite",
		Params = {
			{Name = "Sprite", Type = "texture", Default = "surf_drop"},
			-- the buffer's address in four 16 bit pieces, low first
			{Name = "lip_address", Type = "color", Default = {0, 0, 0, 0}},
			-- the patch's corner and the angle of its axis along the shore
			{Name = "lip_patch", Type = "vec3", Default = {0, 0, 0}},
			-- the patch's width, sea level, strips, the water's time
			{Name = "spray_info", Type = "color", Default = {1, 0, 2, 0}},
			{Name = "spray_wind", Type = "vec2", Default = {0, 0}},
			{Name = "spray_eye", Type = "vec3", Default = {0, 0, 0}},
		},
		Source = wind_field.GetGLSL() .. breaker_lip.GetShapeGLSL() .. [[
struct SurfLips_t { float4 c[]; }; typealias SurfLips = Ptr<SurfLips_t>;

void spawn(emitters_t e, uint index, uint generation, inout Particle p) {
	float3 a = pcg3d_unorm(uint3(index, generation, 40503u));
	float3 b = pcg3d_unorm(uint3(index, generation, 9277u));
	float3 c = pcg3d_unorm(uint3(index, generation, 51749u));
	float age = p.age;
	float life = lerp(0.3, 0.9, c.x);
	p.life = 0.0;

	float extent = spray_info.x;
	int strips = int(spray_info.z);
	float time = spray_info.w;
	float2 axis = float2(cos(lip_patch.z), sin(lip_patch.z));
	float2 toward = float2(-axis.y, axis.x);
	uint64_t address = uint64_t(lip_address.x) | (uint64_t(lip_address.y) << 16) | (uint64_t(lip_address.z) << 32) | (uint64_t(lip_address.w) << 48);
	float eye_u = dot(spray_eye.xz - lip_patch.xy, axis);
	float u = 0.0;
	int k = 0;
	float4 front = float4(0.0);
	bool found = false;

	// a few places are tried, most of the shore having no thrown edge at any one time
	for (uint attempt = 0u; attempt < 5u && !found; attempt++) {
		float3 r = attempt == 0u ? a : pcg3d_unorm(uint3(index, generation, 90001u + attempt));
		// thicker the nearer along the shore
		float side = r.x * 2.0 - 1.0;
		u = eye_u + side * lerp(abs(side), 1.0, 0.2) * ]] .. RANGE .. [[.0;

		if (u < 0.0 || u >= extent) continue;

		k = min(int(r.y * float(FRONTS)), FRONTS - 1);
		float g = u / (extent / float(strips)) - 0.5;
		int i = clamp(int(floor(g)), 0, strips - 2);
		float4 near = SurfLips(address).c[i * FRONTS + k];
		float4 next = SurfLips(address).c[(i + 1) * FRONTS + k];
		for (int j = 0; j < FRONTS; j++) {
			float4 other = SurfLips(address).c[(i + 1) * FRONTS + j];

			if (near.z > 0.0 && other.z > 0.0 && (next.z <= 0.0 || abs(other.x - near.x) < abs(next.x - near.x))) next = other;
		}

		if (near.z <= 0.0 || next.z <= 0.0 || abs(near.x - next.x) > 1.0) continue;

		front = lerp(near, next, saturate(g - float(i)));
		// most where the sheet is in full flight, and in clumps that come and go along it
		float clump = value_noise2(float2(u * 2.3, time * 4.0 + float(k) * 9.0));
		found = pcg3d_unorm(uint3(index, generation, 70001u + attempt)).x < smoothstep(0.1, 0.8, front.w) * smoothstep(0.3, 0.75, clump);
	}

	if (!found) return;

	float radius, reach;
	lip_shape(u, k, front.z, front.w, time, radius, reach);
	float end = max(reach, LIP_BACK + 0.05);
	// mostly off the very edge, some from all over the crest
	float angle = lerp(max(LIP_BACK + 0.3, end * 0.3), end, sqrt(b.x));
	float v = front.x + radius * sin(angle) * LIP_STRETCH;
	float height = front.y - radius + radius * cos(angle);
	float2 tangent = normalize(float2(cos(angle) * LIP_STRETCH, -sin(angle)));
	float speed = sqrt(9.81 * max(front.z * 2.0, 0.2));
	// neighbours born together leave together, as strands
	float3 strand = pcg3d_unorm(uint3(uint(u * 4.0), uint(time * 7.0), uint(k))) - 0.5;
	float ahead = speed * (0.55 + tangent.x * lerp(0.15, 0.7, b.y)) + strand.x * 0.8 + (c.y - 0.5) * 0.5;
	float up = speed * tangent.y * lerp(0.1, 0.5, b.y) + lerp(0.1, 1.1, c.z * c.z) + strand.y * 0.8;
	float along = strand.z * 0.7 + (a.z - 0.5) * 0.5;

	p.velocity = float3(axis.x * along + toward.x * ahead, up, axis.y * along + toward.y * ahead);
	float2 place = lip_patch.xy + axis * u + toward * v;
	p.position = float3(place.x, spray_info.y + height, place.y) + (pcg3d_unorm(uint3(index, generation, 733u)) - 0.5) * 0.1 + p.velocity * age;
	// many fine drops and a few big ones
	float big = pcg3d_unorm(uint3(index, generation, 2221u)).x;
	p.width = 0.004 + 0.008 * big + 0.022 * big * big * big * big * big * big * big * big;
	p.sprite.w = p.width;
	// the water it falls back into
	p.sprite.z = spray_info.y + front.y - front.z;
	p.life = life;
}

]] .. DROP_GLSL,
	}
)
shaders.Register(
	"surf_rock_drops",
	{
		Sprite = "Sprite",
		Params = {
			{Name = "Sprite", Type = "texture", Default = "surf_drop"},
			-- the buffer's address in four 16 bit pieces, low first
			{Name = "hit_address", Type = "color", Default = {0, 0, 0, 0}},
			-- the patch's corner and the angle of its axis along the shore
			{Name = "hit_patch", Type = "vec3", Default = {0, 0, 0}},
			-- the size of a cell, the number along a side, what lifts its heights into the world, the water's time
			{Name = "spray_info", Type = "color", Default = {1, 1, 0, 0}},
			{Name = "spray_wind", Type = "vec2", Default = {0, 0}},
			{Name = "spray_eye", Type = "vec3", Default = {0, 0, 0}},
		},
		Source = wind_field.GetGLSL() .. [[
struct SurfHits_t { float4 c[]; }; typealias SurfHits = Ptr<SurfHits_t>;
struct SurfHitList_t { uint d[]; }; typealias SurfHitList = Ptr<SurfHitList_t>;

uint64_t surf_address(float4 pieces) {
	return uint64_t(pieces.x) | (uint64_t(pieces.y) << 16) | (uint64_t(pieces.z) << 32) | (uint64_t(pieces.w) << 48);
}

void spawn(emitters_t e, uint index, uint generation, inout Particle p) {
	float3 a = pcg3d_unorm(uint3(index, generation, 6007u));
	float3 b = pcg3d_unorm(uint3(index, generation, 27103u));
	float3 c = pcg3d_unorm(uint3(index, generation, 88001u));
	float age = p.age;
	p.life = 0.0;
	int size = int(spray_info.y);
	uint64_t address = surf_address(hit_address);
	SurfHitList list = SurfHitList(address + uint64_t(size) * uint64_t(size) * 16u);
	uint count = min(list.d[0], ]] .. nearshore.MAX_HITS .. [[u);

	if (count == 0u) return;

	// a single struck rock must not get all the drops there are for a whole shore of them
	if (a.x > min(float(count) / 80.0, 1.0)) return;

	float cell = spray_info.x;
	float2 axis = float2(cos(hit_patch.z), sin(hit_patch.z));
	float2 toward = float2(-axis.y, axis.x);
	float4 hit = float4(0.0);
	float2 place = float2(0.0);
	bool found = false;

	// a few of the struck cells are tried for one that is near
	for (uint attempt = 0u; attempt < 4u && !found; attempt++) {
		float3 r = pcg3d_unorm(uint3(index, generation, 30011u + attempt));
		uint at = list.d[4u + min(uint(r.x * float(count)), count - 1u)];
		hit = SurfHits(address).c[at];
		float2 local = (float2(float(at % uint(size)), float(at / uint(size))) + r.yz) * cell;
		place = hit_patch.xy + axis * local.x + toward * local.y;
		found = distance(place, spray_eye.xz) < ]] .. RANGE .. [[.0 && b.x < hit.x;
	}

	if (!found) return;

	float speed = clamp(length(hit.zw), 0.5, 4.0);
	float2 into = hit.zw / max(length(hit.zw), 1e-3);
	float2 onward = axis * into.x + toward * into.y;
	float2 side = float2(-onward.y, onward.x);
	// straight up for the most part: some over the rock, some thrown back off it
	float up = speed * lerp(0.8, 2.6, c.y * c.y) + 1.0;
	float ahead = speed * (c.z - 0.55) * 0.9;
	float along = (b.y - 0.5) * (0.6 + speed * 0.5);
	float2 flat = onward * ahead + side * along;
	p.velocity = float3(flat.x, up, flat.y);
	p.position = float3(place.x, hit.y + spray_info.z + b.z * 0.3, place.y) + p.velocity * age;
	// a slab of water broken up on stone comes apart coarser than a lip in the air does
	float big = pcg3d_unorm(uint3(index, generation, 4409u)).x;
	p.width = 0.007 + 0.014 * big + 0.04 * big * big * big * big * big * big;
	p.sprite.w = p.width;
	// the water it falls back into
	p.sprite.z = hit.y + spray_info.z - 0.05;
	p.life = lerp(0.5, 1.2, c.x);
}
]] .. DROP_GLSL,
	}
)
shaders.Register(
	"water_splash_drops",
	{
		Sprite = "Sprite",
		Params = {
			{Name = "Sprite", Type = "texture", Default = "surf_drop"},
			-- the buffer's address in four 16 bit pieces, low first
			{Name = "impact_address", Type = "color", Default = {0, 0, 0, 0}},
			-- the impacts' clock now, the newest slot, how many of the newest can still throw drops, the water's time
			{Name = "impact_info", Type = "color", Default = {0, 0, 0, 0}},
			{Name = "spray_wind", Type = "vec2", Default = {0, 0}},
			{Name = "spray_eye", Type = "vec3", Default = {0, 0, 0}},
		},
		Source = wind_field.GetGLSL() .. [[
struct SplashImpacts_t { float4 c[]; }; typealias SplashImpacts = Ptr<SplashImpacts_t>;
// the drops only read the water's time from it
#define spray_info float4(0.0, 0.0, 0.0, impact_info.w)

// how long after a body strikes the water its crown and its jet are thrown, seconds (impacts.lua throws its clumps as
// the crown is thrown: keep the two alike)
static const float CROWN_TIME = 0.2;
static const float JET_START = 0.2;
static const float JET_END = 0.45;

void spawn(emitters_t e, uint index, uint generation, inout Particle p) {
	float3 a = pcg3d_unorm(uint3(index, generation, 1213u));
	float3 b = pcg3d_unorm(uint3(index, generation, 50417u));
	float3 c = pcg3d_unorm(uint3(index, generation, 77003u));
	float age = p.age;
	p.life = 0.0;
	int count = int(impact_info.z);

	if (count <= 0) return;

	uint64_t address = uint64_t(impact_address.x) | (uint64_t(impact_address.y) << 16) | (uint64_t(impact_address.z) << 32) | (uint64_t(impact_address.w) << 48);
	// the newest few, which are still throwing water
	int slot = (int(impact_info.y) - min(int(a.x * float(count)), count - 1) + ]] .. water_impacts.MAX .. [[) % ]] .. water_impacts.MAX .. [[;
	float4 c0 = SplashImpacts(address).c[slot * ]] .. water_impacts.STRIDE .. [[];
	float4 c1 = SplashImpacts(address).c[slot * ]] .. water_impacts.STRIDE .. [[ + 1];
	float4 c2 = SplashImpacts(address).c[slot * ]] .. water_impacts.STRIDE .. [[ + 2];
	float4 bounds = SplashImpacts(address).c[slot * ]] .. water_impacts.STRIDE .. [[ + 3];
	float t = impact_info.x - c0.w;
	float spray = c2.w;
	float strong = smoothstep(1.0, 3.0, spray);

	if (spray <= 0.0 || t < 0.0 || t > JET_END) return;
	if (distance(c0.xyz, spray_eye) > 120.0) return;

	float radius = c1.y;
	float3 body = c2.xyz;
	float down = max(-body.y, 0.0);
	float2 drift = body.xz;
	bool jet = t > JET_START;

	// the jet only rises from a slam hard enough to leave a cavity behind
	if (jet && (spray < 0.6 || down < 2.5)) return;

	// a bigger slam throws more
	if (b.x > min(spray * (jet ? 0.2 : 0.5), 1.0)) return;

	float angle = a.y * 6.28318530718;
	float2 out_dir = float2(cos(angle), sin(angle));
	float2 place;

	if (jet) {
		// up out of the middle as the cavity closes, about as high as it was deep
		float rise = sqrt(2.0 * 9.81 * radius * lerp(0.6, 2.2, c.y * c.y)) + down * 0.25;
		place = c0.xz + out_dir * radius * 0.25 * sqrt(a.z);
		p.velocity = float3(out_dir.x * rise * 0.12 * b.y + drift.x * 0.2, rise * lerp(0.7, 1.0, b.z), out_dir.y * rise * 0.12 * b.y + drift.y * 0.2);
	} else {
		// a sheet thrown up and out from around the body's waterline, fastest at first
		float early = 1.0 - t / CROWN_TIME;
		float speed = (down + length(drift) * 0.5) * lerp(0.25, 0.85, c.y) * lerp(0.6, 1.0, early) + 0.6;
		float elevation = lerp(0.75, 1.25, b.y);
		// a body moving along the surface throws most of it ahead and to the sides
		float2 heading = length(drift) > 0.5 ? normalize(drift) : float2(0.0);
		float bias = 1.0 + dot(out_dir, heading) * 0.6;
		place = c0.xz + out_dir * radius * lerp(0.9, 1.3, a.z);
		float2 flat = out_dir * speed * cos(elevation) * bias + drift * 0.3;
		p.velocity = float3(flat.x, speed * sin(elevation) * bias, flat.y);
	}

	p.position = float3(place.x, c0.y + 0.02, place.y) + p.velocity * age;
	// a sheet torn apart comes down as coarse drops and clumps, the bigger the slam the coarser
	float big = c.z;
	p.width = (0.005 + 0.012 * big + 0.045 * big * big * big * big * big * big) * clamp(sqrt(radius / 0.3), 0.6, 1.6);
	p.sprite.w = p.width;
	// the water it falls back into, where it comes down over the water; past a pool's edge it falls on (and there is no
	// ground to stop it, its life ends it)
	float plane = c0.y - 0.03;
	float rise = p.velocity.y;
	float fall = (rise + sqrt(rise * rise + 2.0 * 9.81 * max(p.position.y - plane, 0.0))) / 9.81;
	float2 landing = p.position.xz + p.velocity.xz * fall;
	bool over_water = all(landing >= bounds.xy) && all(landing <= bounds.zw);
	p.sprite.z = over_water ? plane : -1e5;
	// a harder slam throws drops higher and for longer; over the water a drop lives at least until it is back down, so it
	// is not faded out on the way
	p.life = lerp(1.2, 2.5, c.x) * (1.0 + 1.5 * strong);
	if (over_water) p.life = max(p.life, min(fall * 1.8, 10.0));
}
]] .. DROP_GLSL,
	}
)

if RENDER_3D and import("goluwa/render/render.lua").IsInitialized() then
	import("goluwa/render3d/vfx/particles.lua").Recompile()
end

local emitters = {}
-- a splash is over in a fraction of a second and throws thousands of drops in it. Every particle slot is handed out in
-- turn as the rate spawns, drop or not, so a slot is taken again after MAX / RATE seconds while the emitter plays: it only
-- plays while something is throwing water, and has room for its drops to come down before it wraps
local RATES = {water_splash_drops = 40000}
local MAXES = {water_splash_drops = 65536}

local function create(name)
	return vfx.CreateEmitter(
		name,
		{
			Shader = name,
			ShaderParams = {},
			Rate = RATES[name] or RATE,
			MaxParticles = MAXES[name] or MAX_PARTICLES,
			Size = {Keys = {{0, 1}, {1, 1}}},
			-- white water sends back more light than one drop of it would
			Color = {Keys = {{0, Color(1.7, 1.8, 1.85, 0.9)}, {1, Color(1.6, 1.65, 1.7, 0.75)}}},
			GravityScale = 1,
			Drag = {0.3, 1.4},
			Stretch = 0.016,
			Sparkle = 0.6,
			-- bright against the sun
			PhaseG = 0.6,
			Lit = true,
			Collision = "none",
		}
	)
end

-- run one kind of drop with these params, or stop it where there are none
local function drive(name, params)
	local emitter = emitters[name]

	if not params then
		if emitter and emitter:IsValid() then
			emitter.particle_emitter_gpu:SetPlaying(false)
		end

		return
	end

	if not (emitter and emitter:IsValid()) then
		emitter = create(name)
		emitters[name] = emitter
	end

	local component = emitter.particle_emitter_gpu
	component:SetPlaying(true)
	component.ShaderParams = params
end

local function address_pieces(buffer)
	local address = buffer:GetDeviceAddress()
	local pieces = {}

	for i = 1, 4 do
		pieces[i] = tonumber(address % 65536ULL)
		address = address / 65536ULL
	end

	return pieces
end

event.AddListener("Update", "surf_spray", function()
	local eye = render3d.GetCamera():GetPosition()
	local spray = nearshore_world.GetSpray()
	local lips, hits = spray and spray.lips, spray and spray.hits
	local wind = atmosphere.GetWind()
	local time = water.GetSurfaceTime()
	drive(
		"surf_lip_drops",
		lips and
			{
				lip_address = address_pieces(lips.buffer),
				lip_patch = {lips.min_x, lips.min_z, math.atan2(lips.axis_z, lips.axis_x)},
				spray_info = {lips.extent, render3d.GetOceanLevel(), lips.strips, time},
				spray_wind = {wind.x, wind.z},
				spray_eye = {eye.x, eye.y, eye.z},
			}
	)
	local impact_buffer = water_impacts.GetBuffer()
	local live = impact_buffer and water_impacts.GetSprayCount(0.5) or 0
	local impact_clock, newest = water_impacts.GetClock()
	drive(
		"water_splash_drops",
		live > 0 and
			water_impacts.IsSpraying(0.5) and
			{
				impact_address = address_pieces(impact_buffer),
				impact_info = {impact_clock, newest, live, time},
				spray_wind = {wind.x, wind.z},
				spray_eye = {eye.x, eye.y, eye.z},
			}
	)
	drive(
		"surf_rock_drops",
		hits and
			{
				hit_address = address_pieces(hits.buffer),
				hit_patch = {hits.min_x, hits.min_z, math.atan2(hits.axis_z, hits.axis_x)},
				spray_info = {hits.cell, hits.size, hits.lift, time},
				spray_wind = {wind.x, wind.z},
				spray_eye = {eye.x, eye.y, eye.z},
			}
	)
end)
