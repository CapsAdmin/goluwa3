-- Drops torn off the thrown edge of the simulated breakers (render3d/water/breaker_lip.lua), and drops flung up where
-- the simulated water strikes a rock (render3d/water/nearshore.lua). They are born on the gpu from the same shape the
-- water pass draws and the same water, with the speed it has there. Bodies slamming into the water throw a crown of
-- the same drops, and a jet as the hole they leave closes (render3d/water/impacts.lua). Where the face of a bore turns
-- over (render3d/water/bore_face.lua) water is squeezed out of the roller in tongues that tear and fall back, with
-- strands and drops that fly on, after the spray of local_stuff/swash (src/render/spray/sim.wgsl)
local event = import("goluwa/event.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local shaders = import("goluwa/render3d/vfx/particle_shaders.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water = import("goluwa/render3d/water/water.lua")
local breaker_lip = import("goluwa/render3d/water/breaker_lip.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local bore_face = import("goluwa/render3d/water/bore_face.lua")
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
-- particles of a tongue: its parcels of torn water first, then what is flicked off it
local TONGUE = 8
local PARCELS = 5
-- slots handed out in a second: a tongue takes TONGUE of them, and most go unused where little breaks
local ROLLER_RATE = 120000
shaders.Register(
	"surf_roller_spray",
	{
		Sprite = "Sprite",
		Params = {
			{Name = "Sprite", Type = "texture", Default = "surf_veil"},
			-- the list's address in four 16 bit pieces, low first
			{Name = "roller_address", Type = "color", Default = {0, 0, 0, 0}},
			{Name = "roller_wind", Type = "vec2", Default = {0, 0}},
			{Name = "roller_eye", Type = "vec3", Default = {0, 0, 0}},
			-- the water's time, and how much is thrown for what the surf gives (1 as much as the breaking calls for)
			{Name = "roller_info", Type = "vec2", Default = {0, 1}},
		},
		Source = wind_field.GetGLSL() .. [[
struct RollerList_t { uint d[]; }; typealias RollerList = Ptr<RollerList_t>;
struct RollerCells_t { float4 c[]; }; typealias RollerCells = Ptr<RollerCells_t>;

static const uint ROLLER_TONGUE = ]] .. TONGUE .. [[u;
static const uint ROLLER_PARCELS = ]] .. PARCELS .. [[u;

// from its address in four 16 bit pieces
RollerList roller_list(float4 pieces) {
	return RollerList(uint64_t(pieces.x) | (uint64_t(pieces.y) << 16) | (uint64_t(pieces.z) << 32) | (uint64_t(pieces.w) << 48));
}

// the level of the drawn water at a place in one of the surf's two patches, in the world; false where the patch is not
bool roller_patch_level(RollerList list, uint at, float2 place, out float level) {
	level = -1e5;
	int size = int(list.d[at]);
	uint64_t cells = uint64_t(list.d[at + 1u]) | (uint64_t(list.d[at + 2u]) << 32);

	if (size <= 0 || cells == 0u) return false;

	float2 rel = place - float2(asfloat(list.d[at + 3u]), asfloat(list.d[at + 4u]));
	float2 axis = float2(asfloat(list.d[at + 5u]), asfloat(list.d[at + 6u]));
	float cell = asfloat(list.d[at + 8u]);
	float2 local = float2(dot(rel, axis), dot(rel, float2(-axis.y, axis.x)));
	float rim = asfloat(list.d[at + 9u]);

	if (min(min(local.x, local.y), float(size) * cell - max(local.x, local.y)) <= rim) return false;

	float2 f = clamp(local / cell - 0.5, float2(0.0), float2(float(size) - 1.001));
	int2 i = int2(floor(f));
	f -= float2(i);
	RollerCells c = RollerCells(cells);
	int row = i.y * size + i.x;
	level = lerp(lerp(c.c[row].w, c.c[row + 1].w, f.x), lerp(c.c[row + size].w, c.c[row + size + 1].w, f.x), f.y) + asfloat(list.d[at + 7u]);
	return true;
}

// the same from whichever patch is drawn there: the finer one first. Far below where there is no surf
float roller_level(RollerList list, float3 position) {
	float level;

	if (roller_patch_level(list, 32u, position.xz, level)) return level;

	roller_patch_level(list, 16u, position.xz, level);
	return level;
}

float3 roller_ball(uint3 seed) {
	float3 r = pcg3d_unorm(seed);
	float y = r.x * 2.0 - 1.0;
	float a = r.y * 6.2831853;
	return float3(cos(a) * sqrt(1.0 - y * y), y, sin(a) * sqrt(1.0 - y * y)) * pow(r.z, 0.3333);
}

// which of a tongue's particles this is, and whether it is torn water (or a drop flicked off it)
uint roller_part(emitters_t e, uint index) {
	return (index - uint(e.first)) % ROLLER_TONGUE;
}

// the rate the air takes a ball of water along at, 1/s: the usual drag of a sphere
float roller_drag(float speed, float radius) {
	float re = max(2.0 * radius * speed / 1.5e-5, 0.05);
	float cd = max(24.0 / re * (1.0 + 0.15 * pow(re, 0.687)), 0.45);
	return 0.375 * cd * (1.2 / 1025.0) * speed / radius;
}

// how many tongues a second one of the list's blocks throws: so many a square metre for how hard it breaks, fewer far
// away where fewer and larger pieces do
float roller_thrown(RollerList list, uint at, float3 eye, float gain) {
	float jump = min(asfloat(list.d[at + 3u]), 1.2);
	float strength = asfloat(list.d[at + 7u]);
	float span = asfloat(list.d[at + 11u]);
	float3 away = eye - float3(asfloat(list.d[at]), asfloat(list.d[at + 2u]), asfloat(list.d[at + 1u]));
	float power = strength * smoothstep(0.08, 0.85, strength) * smoothstep(0.035, 0.22, jump) * smoothstep(0.006, 0.07, asfloat(list.d[at + 10u]));
	return gain * 650.0 * power / (1.0 + dot(away, away) / 200.0) * span * span;
}

void spawn(emitters_t e, uint index, uint generation, inout Particle p) {
	float age = p.age;
	p.life = 0.0;
	RollerList list = roller_list(roller_address);
	uint count = min(list.d[0], ]] .. bore_face.LISTED .. [[u);

	if (count == 0u) return;

	// the tongue this is part of: all of its particles agree on where it leaves the water and how
	uint tongue = (index - uint(e.first)) / ROLLER_TONGUE;
	uint part = roller_part(e, index);
	float3 a = pcg3d_unorm(uint3(tongue, generation, 60013u));
	float3 b = pcg3d_unorm(uint3(tongue, generation, 60017u));
	float3 c = pcg3d_unorm(uint3(tongue, generation, 60029u));
	float3 d = pcg3d_unorm(uint3(tongue, generation, 60037u));
	// which block: a few are drawn and one of them taken by how much it throws, so that where more is called for than
	// there are particles they go where the most is thrown, near the eye, and not evenly over a breaker far away
	uint at = 0u;
	float sum = 0.0;
	float tongues = 0.0;

	for (uint k = 0u; k < 6u; k++) {
		float3 pick = pcg3d_unorm(uint3(tongue, generation, 60101u + k));
		uint one = ]] .. bore_face.LIST_HEAD .. [[u + min(uint(pick.x * float(count)), count - 1u) * ]] .. bore_face.LIST_ENTRY .. [[u;
		float thrown = roller_thrown(list, one, roller_eye, roller_info.y);
		sum += thrown;

		if (pick.y * sum < thrown) {
			at = one;
			tongues = thrown;
		}
	}

	// all the blocks together call for about count * sum / 6 tongues a second; a tongue's slots come by so many times
	if (tongues <= 0.0 || b.x * ]] .. ROLLER_RATE / TONGUE .. [[.0 > float(count) * sum / 6.0) return;

	float2 middle = float2(asfloat(list.d[at]), asfloat(list.d[at + 1u]));
	float jump = min(asfloat(list.d[at + 3u]), 1.2);
	float2 run = float2(asfloat(list.d[at + 4u]), asfloat(list.d[at + 5u]));
	float front = asfloat(list.d[at + 6u]);
	float strength = asfloat(list.d[at + 7u]);
	float span = asfloat(list.d[at + 11u]);
	// somewhere in the block, on the water as it is drawn there
	float2 place = middle + (run * (a.y - 0.5) + float2(-run.y, run.x) * (a.z - 0.5)) * span;
	float level = roller_level(list, float3(place.x, 0.0, place.y));

	if (level < -1e4) return;

	float3 foot = float3(place.x, level, place.y);
	float dist = distance(roller_eye, foot);
	float coarse = 1.0 + 0.05 * dist;
	float drive = sqrt(9.81 * jump);
	float3 carrier = float3(run.x, 0.0, run.y) * front;
	// the tongues peel off the top of the foam, a centimetre or so over the water, narrower as the jump runs out
	float3 lip = foot + float3(0.0, 0.014 * min(strength, 1.0), 0.0);
	float width = min(0.055, 0.2 * jump) * coarse * lerp(0.4, 1.2, b.y);
	// most of it falls over the foot in short low arcs, only a tip now and then clears the crest
	float turn = sqrt(-2.0 * log(1.0 - b.z * 0.9999)) * cos(6.2831853 * c.x) * 0.4;
	float2 way = float2(run.x * cos(turn) - run.y * sin(turn), run.x * sin(turn) + run.y * cos(turn));
	float up = drive * lerp(0.20, 1.05, pow(c.y, 2.5)) + 0.10;
	float3 kick = float3(way.x, 0.0, way.y) * drive * lerp(0.25, 0.75, c.z) + float3(0.0, up, 0.0);
	float speed = length(kick);
	float3 r = pcg3d_unorm(uint3(index, generation, 60041u));
	float3 r2 = pcg3d_unorm(uint3(index, generation, 60047u));
	float3 velocity;
	float3 position;

	if (part < ROLLER_PARCELS) {
		// its parcels leave together, the fast ones thin and the slow ones broad, so they draw out into a pointed tongue
		// that tears and falls back. All of them go along with the roller
		uint parts = 4u + min(uint(d.x * 3.0), 2u);

		if (part >= min(parts, ROLLER_PARCELS)) return;

		float k = (float(part) + r.x) / float(min(parts, ROLLER_PARCELS));
		float3 v = kick * lerp(0.28, 1.0, k) + roller_ball(uint3(index, generation, 60053u)) * 0.05 * speed;
		float w = width * lerp(1.0, 0.30, pow(k, 0.8)) * lerp(0.8, 1.2, r.y);
		position = lip + roller_ball(uint3(index, generation, 60059u)) * float3(0.8, 0.1, 0.8) * width * (1.0 - k);
		// it is seen from the roller it comes off: it is drawn along the way it leaves that, so the roller's own speed is
		// kept apart, in the bits the particle has left over
		velocity = v;
		uint2 kept = uint2(clamp((carrier.xz + 16.0) * 256.0, float2(0.0), float2(8191.0)));
		p.spare = (p.spare & 15u) | (kept.x << 4) | (kept.y << 18);
		p.sprite.w = 2.0 * w;
		p.life = 0.13 + 0.14 * length(v) * lerp(0.7, 1.15, r.z);
	} else {
		// strands and drops that fly further than the water they come from
		if (float(part - ROLLER_PARCELS) >= floor(d.y * 4.0)) return;

		velocity = (carrier + kick * 1.1) * lerp(0.75, 1.3, r.x) + roller_ball(uint3(index, generation, 60053u)) * 0.18 * speed;
		position = lip + roller_ball(uint3(index, generation, 60059u)) * 0.02;
		// many fine drops and a few big ones
		float size = 0.0019 * sqrt(coarse) * clamp(exp(0.55 * sqrt(-2.0 * log(1.0 - r2.x * 0.9999)) * cos(6.2831853 * r2.y) - 0.15), 0.22, 3.6);
		p.sprite.w = 2.0 * size;
		p.life = 0.8;
	}

	p.velocity = velocity;
	p.position = position + (velocity + (part < ROLLER_PARCELS ? carrier : float3(0.0))) * age - float3(0.0, 4.905 * age * age, 0.0);
	p.velocity.y -= 9.81 * age;
	p.age = age;
	p.width = p.sprite.w;
}

void update(emitters_t e, uint index, float dt, float t, inout Particle p) {
	bool torn = roller_part(e, index) < ROLLER_PARCELS;
	float level = roller_level(roller_list(roller_address), p.position);
	// the wind near the water is slower, and gusts
	float3 air = wind_at(p.position, float3(roller_wind.x, 0.0, roller_wind.y), roller_info.x) * clamp(0.35 + 0.22 * log(1.0 + max(p.position.y - level, 0.0) * 12.0), 0.35, 1.2);
	air.y = 0.0;
	// what torn water has from the roller it came off is kept apart from the way it left it
	float3 carried = torn ? float3(float((p.spare >> 4) & 16383u) / 256.0 - 16.0, 0.0, float(p.spare >> 18) / 256.0 - 16.0) : float3(0.0);
	float rel = length(p.velocity + carried - air);

	if (torn) {
		// torn water meets far more air than a ball of its weight, and widens a little as the air pulls at it
		float k = 0.9 + 0.35 * rel;
		p.velocity = (p.velocity + carried + k * air * dt) / (1.0 + k * dt) - carried;
		p.position += carried * dt;
		p.sprite.w += 0.03 * rel * dt;
		p.width = p.sprite.w;
		// it is drawn out along its way: twice as long as it is wide to begin with, and longer the faster it left
		float3 seed = pcg3d_unorm(uint3(index, p.user.x, 60061u));
		float left = max(p.life - 0.13, 0.0) / 0.13;
		float long_way = p.width * lerp(1.6, 2.6, seed.x) + 0.26 * left * p.age;
		p.sprite.x = max(long_way - p.width, 0.0) / max(length(p.velocity), 0.3);
		// one of three scraps, as far torn as it is old
		p.sprite.z = floor(seed.y * 2.999) * 8.0 + min(floor(t * 8.0), 7.0);

		// back in the water it is gone
		if (p.velocity.y < 0.0 && p.position.y < level - 0.15 * p.width) p.life = 0.0;
	} else {
		float size = 0.5 * p.sprite.w;
		float k = roller_drag(rel, size);
		p.velocity = (p.velocity + k * air * dt) / (1.0 + k * dt);
		// never much thinner than a pixel, or it flickers
		p.width = max(p.sprite.w, distance(p.position, roller_eye) * 0.0012);
		p.sprite.x = 0.008;
		p.sprite.z = 24.0;

		if (p.velocity.y < 0.0 && p.position.y < level) p.life = 0.0;
	}
}

float visibility(emitters_t e, uint index, float t, Particle p) {
	if (roller_part(e, index) < ROLLER_PARCELS) {
		// it comes up out of the water over a few frames and goes back into it; the corners of what is drawn may still
		// stick out when its middle is under
		float level = roller_level(roller_list(roller_address), p.position);
		return smoothstep(0.0, 0.045, p.age) * smoothstep(-0.3, 0.8, (p.position.y - level) / max(0.5 * p.width, 1e-3));
	}

	// what was widened to be seen covers that much less
	return sqrt(p.sprite.w / max(p.width, p.sprite.w)) * (1.0 - smoothstep(0.7, 1.0, t));
}

void shade(emitters_t e, uint index, float t, inout Particle p) {
	if (roller_part(e, index) >= ROLLER_PARCELS) return;

	// torn water full of air is no mist: it is milky lumps, lit on the side the sun is on as foam is, with the light
	// wrapping round them, and glowing where the sun is behind them
	float3 sun_dir = get_current_primary_sun_direction();
	float3 sun = ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR * sample_transmittance_lut(get_atmosphere_camera_origin(p.position), sun_dir) * get_particle_sun_visibility(p.position, sun_dir);
	float3 to_eye = normalize(particle_data.camera_position - p.position);
	float3 facing = normalize(to_eye + float3(0.0, 0.5, 0.0));
	float lit = saturate((dot(facing, sun_dir) + 0.6) / 1.6);
	float through = saturate(-dot(to_eye, sun_dir));
	p.radiance = 0.86 * (sun * 0.31831 * (0.45 + 0.65 * lit + 1.6 * through * through) + get_particle_irradiance(p.position, facing) * (0.60 + 0.35 * facing.y));
}
]],
	}
)

if RENDER_3D and import("goluwa/render/render.lua").IsInitialized() then
	import("goluwa/render3d/vfx/particles.lua").Recompile()
end

local emitters = {}
-- a splash is over in a fraction of a second and throws thousands of drops in it. Every particle slot is handed out in
-- turn as the rate spawns, drop or not, so a slot is taken again after MAX / RATE seconds while the emitter plays: it only
-- plays while something is throwing water, and has room for its drops to come down before it wraps
local RATES = {water_splash_drops = 40000, surf_roller_spray = ROLLER_RATE}
-- torn water lasts under a second: its slots come round again after that long
local MAXES = {water_splash_drops = 65536, surf_roller_spray = 98304}
-- what else differs from the drops: torn water is slowed by the air as the shader says, and does not twinkle
local OTHER = {surf_roller_spray = {Drag = {0, 0}, Sparkle = 0}}

local function create(name)
	local config = {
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

	for key, value in pairs(OTHER[name] or {}) do
		config[key] = value
	end

	return vfx.CreateEmitter(name, config)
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
	local rollers = spray and spray.rollers
	drive(
		"surf_roller_spray",
		rollers and
			{
				roller_address = address_pieces(rollers),
				roller_wind = {wind.x, wind.z},
				roller_eye = {eye.x, eye.y, eye.z},
				roller_info = {time, 1},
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
