-- Drops torn off the thrown edge of the simulated breakers (render3d/water/breaker_lip.lua). They are born on the gpu
-- from the same shape the water pass draws, with the speed the water at that place of the sheet has
local event = import("goluwa/event.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local shaders = import("goluwa/render3d/vfx/particle_shaders.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water = import("goluwa/render3d/water/water.lua")
local breaker_lip = import("goluwa/render3d/water/breaker_lip.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local Color = import("goluwa/structs/color.lua")
-- drops tried for in a second, those that find no thrown edge are never born
local RATE = 45000
local MAX_PARTICLES = 32768
-- how far to either side along the shore the camera's drops are born
local RANGE = 60
shaders.Register(
	"surf_lip_drops",
	{
		Sprite = "Sprite",
		Params = {
			{Name = "Sprite", Type = "texture", Default = "surf_drop"},
			-- the buffer's address in four 16 bit pieces, low first
			{Name = "lip_address", Type = "color", Default = {0, 0, 0, 0}},
			-- the patch's corner and its axis along the shore
			{Name = "lip_patch", Type = "color", Default = {0, 0, 1, 0}},
			-- the patch's width, strips, sea level, the water's time
			{Name = "lip_info", Type = "color", Default = {1, 2, 0, 0}},
			{Name = "lip_eye", Type = "vec3", Default = {0, 0, 0}},
		},
		Source = "#define FRONTS " .. breaker_lip.FRONTS .. "\n" .. breaker_lip.GetShapeGLSL() .. [[
struct SurfLips_t { float4 c[]; }; typealias SurfLips = Ptr<SurfLips_t>;

void spawn(emitters_t e, uint index, uint generation, inout Particle p) {
	float3 a = pcg3d_unorm(uint3(index, generation, 40503u));
	float3 b = pcg3d_unorm(uint3(index, generation, 9277u));
	float3 c = pcg3d_unorm(uint3(index, generation, 51749u));
	float age = p.age;
	float life = lerp(0.3, 0.9, c.x);
	p.life = 0.0;

	float extent = lip_info.x;
	int strips = int(lip_info.y);
	float time = lip_info.w;
	float2 axis = lip_patch.zw;
	float2 toward = float2(-axis.y, axis.x);
	uint64_t address = uint64_t(lip_address.x) | (uint64_t(lip_address.y) << 16) | (uint64_t(lip_address.z) << 32) | (uint64_t(lip_address.w) << 48);
	float eye_u = dot(lip_eye.xz - lip_patch.xy, axis);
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
	p.position = float3(place.x, lip_info.z + height, place.y) + (pcg3d_unorm(uint3(index, generation, 733u)) - 0.5) * 0.1 + p.velocity * age;
	// many fine drops and a few big ones
	float big = pcg3d_unorm(uint3(index, generation, 2221u)).x;
	p.width = 0.004 + 0.008 * big + 0.022 * big * big * big * big * big * big * big * big;
	p.sprite.w = p.width;
	// the water it falls back into
	p.sprite.z = lip_info.z + front.y - front.z;
	p.life = life;
}

void update(emitters_t e, uint index, float dt, float t, inout Particle p) {
	if (p.velocity.y < 0.0 && p.position.y < p.sprite.z) p.life = 0.0;

	// never much thinner than a pixel, or it flickers
	p.width = max(p.sprite.w, distance(p.position, lip_eye) * 0.0012);
}

float visibility(emitters_t e, uint index, float t, Particle p) {
	// what was widened to be seen covers that much less
	// the big ones are loose water, seen through
	return sqrt(p.sprite.w / max(p.width, p.sprite.w)) * lerp(1.0, 0.55, smoothstep(0.012, 0.03, p.sprite.w)) * (1.0 - smoothstep(0.6, 1.0, t));
}
]],
	}
)

if RENDER_3D and import("goluwa/render/render.lua").IsInitialized() then
	import("goluwa/render3d/vfx/particles.lua").Recompile()
end

local emitter

local function create()
	return vfx.CreateEmitter(
		"surf_lip_drops",
		{
			Shader = "surf_lip_drops",
			ShaderParams = {},
			Rate = RATE,
			MaxParticles = MAX_PARTICLES,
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

event.AddListener("Update", "surf_spray", function()
	local buffer, strips, min_x, min_z, axis_x, axis_z, extent = nearshore_world.GetLips()

	if not buffer then
		if emitter and emitter:IsValid() then
			emitter.particle_emitter_gpu:SetPlaying(false)
		end

		return
	end

	if not (emitter and emitter:IsValid()) then emitter = create() end

	local address = buffer:GetDeviceAddress()
	local pieces = {}

	for i = 1, 4 do
		pieces[i] = tonumber(address % 65536ULL)
		address = address / 65536ULL
	end

	local eye = render3d.GetCamera():GetPosition()
	local component = emitter.particle_emitter_gpu
	component:SetPlaying(true)
	component.ShaderParams = {
		lip_address = pieces,
		lip_patch = {min_x, min_z, axis_x, axis_z},
		lip_info = {extent, strips, render3d.GetOceanLevel(), water.GetSurfaceTime()},
		lip_eye = {eye.x, eye.y, eye.z},
	}
end)
