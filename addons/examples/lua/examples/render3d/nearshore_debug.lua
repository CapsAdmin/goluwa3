-- Debug view of the shallow water prototype (goluwa/render3d/water/nearshore.lua)
-- on the beach scene's sea floor. Panels: angled view, top-down around the
-- waterline (inland up) and a side cross-section through the middle.
--
--   luajit glw --3d lua addons/examples/lua/examples/render3d/nearshore_debug.lua
--
-- NEARSHORE_CAPTURE=<dir> writes numbered frames to <dir> and exits.
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local scene = import("addons/examples/lua/examples/render3d/beach_scene.lua")
local WIDTH, HEIGHT = 1280, 1080
local SIZE, CELL = 512, 0.25
local MIN_X, MIN_Z = -64, -80
-- the incoming sea: long swell for the sets, a wind sea crossing it and short chop. significant height (m), periods (s),
-- spread of directions either side of straight ashore (degrees) and how many waves make each up
local BANDS = {
	{height = 0.34, shortest = 7, longest = 11, spread = 22, count = 14},
	{height = 0.2, shortest = 3.5, longest = 6, spread = 32, count = 18},
	{height = 0.09, shortest = 2, longest = 3, spread = 48, count = 16},
}
local EDGE_DEPTH = 3.6
local WAVE_SCALE = tonumber(os.getenv("NEARSHORE_WAVES")) or 1
local components = {}

do
	local seed = 12345

	local function random()
		seed = (seed * 48271) % 2147483647
		return seed / 2147483647
	end

	local celerity = math.sqrt(9.81 * EDGE_DEPTH)

	for _, band in ipairs(BANDS) do
		for i = 1, band.count do
			local period = band.shortest + (band.longest - band.shortest) * (i - random()) / band.count
			local omega = 2 * math.pi / period
			local angle = math.rad(band.spread * (random() + random() - 1))
			table.insert(
				components,
				{
					amplitude = band.height / 4 * math.sqrt(2 / band.count) * WAVE_SCALE,
					omega = omega,
					kx = omega / celerity * math.sin(angle),
					kz = omega / celerity * math.cos(angle),
					sin = math.sin(angle),
					phase = random() * 2 * math.pi,
				}
			)
		end
	end
end

local function incoming_waves(x, z, time)
	local height, across = 0, 0
	local speed = math.sqrt(9.81 / EDGE_DEPTH)

	for _, wave in ipairs(components) do
		local eta = wave.amplitude * math.cos(wave.kx * x + wave.kz * z - wave.omega * time + wave.phase)
		height = height + eta
		across = across + eta * speed * wave.sin
	end

	return height, across
end

local function value(x, z, seed)
	local ix, iz = math.floor(x), math.floor(z)
	local fx, fz = x - ix, z - iz
	fx, fz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)

	local function hash(a, b)
		local n = math.sin(a * 127.1 + b * 311.7 + seed * 74.7) * 43758.5453
		return (n - math.floor(n)) * 2 - 1
	end

	local low = hash(ix, iz) + (hash(ix + 1, iz) - hash(ix, iz)) * fx
	local high = hash(ix, iz + 1) + (hash(ix + 1, iz + 1) - hash(ix, iz + 1)) * fx
	return low + (high - low) * fz
end

local function window(z, from, to, fade)
	local t = math.clamp(math.min(z - from, to - z) / fade, 0, 1)
	return t * t * (3 - 2 * t)
end

-- what waves do to a beach, added to the scene's plain ramp: a sandbar broken by rip channels, scalloped cusps at the
-- waterline and unevenness down to ripples
local function shaped_bed(x, z, height)
	local bar_at = -23 + 6 * value(x / 34, 0.5, 1) + 2 * value(x / 11, 0.5, 2)
	local bar = math.exp(-((z - bar_at) / 5) ^ 2) * 0.5 * math.clamp(0.75 + value(x / 19, 0.5, 3), 0, 1)
	-- cusps of uneven spacing and size, dying out along some stretches
	local along = x / 19 + 1.1 * value(x / 29, 0.5, 4) + 0.4 * value(x / 9, 0.5, 8)
	local cusps = math.sin(2 * math.pi * along) * 0.2 * math.clamp(0.45 + value(x / 27, 0.5, 9), 0, 1) * window(z + 3 * value(x / 13, 0.5, 10), -9, 17, 7)
	-- banks and hollows that bend the wave fronts on their way in
	local banks = value(x / 21 + 0.3 * value(x / 7, z / 7, 11), z / 15, 12) * 0.22 * window(z, -62, 2, 14)
	local hummocks = banks + value(x / 8, z / 6, 5) * 0.09 * window(z, -48, 30, 10)
	local lumps = value(x / 2.6, z / 2.2, 6) * 0.035 * window(z, -48, 30, 10)
	local ripples = math.sin((z + 0.7 * value(x / 1.8, z / 1.8, 7)) * 2 * math.pi / 1.3) * 0.012 * window(z, -40, 3, 5)
	return height + bar + cusps + hummocks + lumps + ripples
end

local capture_dir = os.getenv("NEARSHORE_CAPTURE")
local sim, pipeline, image, field
local params = {}

scene.terrain:RequestHeightField(MIN_X, MIN_Z, SIZE * CELL, SIZE + 1, function(result)
	field = result
end)

local function create()
	sim = nearshore.New{
		size = SIZE,
		cell = CELL,
		min_x = MIN_X,
		min_z = MIN_Z,
		time = 600,
		get_bed = function(x, z)
			return shaped_bed(x, z, field:GetHeight(x, z))
		end,
		get_wave = incoming_waves,
	}
	image = Texture.New{
		width = WIDTH,
		height = HEIGHT,
		format = "r8g8b8a8_unorm",
		image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
		sampler = {min_filter = "linear", mag_filter = "linear"},
	}
	pipeline = EasyPipelineCompute.New{
		Name = "nearshore_debug",
		LocalSize = {x = 8, y = 8, z = 1},
		StorageImages = {{Name = "out_image", Format = "rgba8"}},
		Block = {
			{"state", "uint64_t"},
			{"bed", "uint64_t"},
			{"extra", "uint64_t"},
			{"min_corner", "vec2"},
			{"splat", "uint64_t"},
			{"time", "float"},
		},
		Write = function(_, block)
			block.state, block.bed, block.extra = params.state, params.bed, params.extra
			block.splat = params.splat
			block.min_corner[0], block.min_corner[1] = MIN_X, MIN_Z
			block.time = sim.time % 1000
			return block
		end,
		Shader = [[
		#define SIZE ]] .. SIZE .. [[

		#define CELL ]] .. CELL .. [[

		#define WIDTH ]] .. WIDTH .. [[

		#define HEIGHT ]] .. HEIGHT .. [[

		#define SPLAT_SIZE ]] .. nearshore.SPLAT_SIZE .. [[

		struct Uints_t { uint d[]; }; typealias Uints = Ptr<Uints_t>;

		struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
		struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;

		static const float3 SUN = float3(-0.35, 0.65, -0.67);

		struct Point {
			float bed;
			float depth;
			float foam;
			float wet;
			float2 velocity;
		};

		uint cell_index(int2 p) {
			p = clamp(p, int2(0), int2(SIZE - 1));
			return uint(p.y * SIZE + p.x);
		}

		Point at_cell(int2 p) {
			uint i = cell_index(p);
			Point r;
			r.bed = Floats(compute.bed).f[i];
			float4 cell = Cells(compute.state).c[i];
			r.depth = cell.x;
			r.velocity = cell.x > 0.02 ? cell.yz / cell.x : float2(0.0);
			float4 extra = Cells(compute.extra).c[i];
			r.foam = extra.x;
			r.wet = extra.y;
			return r;
		}

		Point sample_point(float2 xz) {
			float2 g = (xz - compute.min_corner) / CELL - 0.5;
			int2 base = int2(floor(g));
			float2 f = g - floor(g);
			Point a = at_cell(base);
			Point b = at_cell(base + int2(1, 0));
			Point c = at_cell(base + int2(0, 1));
			Point d = at_cell(base + int2(1, 1));
			Point r;
			r.bed = lerp(lerp(a.bed, b.bed, f.x), lerp(c.bed, d.bed, f.x), f.y);
			r.depth = lerp(lerp(a.depth, b.depth, f.x), lerp(c.depth, d.depth, f.x), f.y);
			r.foam = lerp(lerp(a.foam, b.foam, f.x), lerp(c.foam, d.foam, f.x), f.y);
			r.wet = lerp(lerp(a.wet, b.wet, f.x), lerp(c.wet, d.wet, f.x), f.y);
			r.velocity = lerp(lerp(a.velocity, b.velocity, f.x), lerp(c.velocity, d.velocity, f.x), f.y);
			return r;
		}

		float surface(float2 xz) {
			Point p = sample_point(xz);
			return p.bed + p.depth;
		}

		float3 sky(float3 dir) {
			return lerp(float3(0.72, 0.78, 0.83), float3(0.28, 0.45, 0.72), saturate(dir.y * 2.5));
		}

		float hash(float2 p) {
			int2 i = int2(p);
			uint n = uint(i.x) * 1597334677u ^ uint(i.y) * 3812015801u;
			n = (n ^ (n >> 16u)) * 2246822519u;
			return float((n ^ (n >> 13u)) >> 8u) / 16777215.0;
		}

		float noise(float2 p) {
			float2 i = floor(p);
			float2 f = p - i;
			f = f * f * (3.0 - 2.0 * f);
			return lerp(
				lerp(hash(i), hash(i + float2(1.0, 0.0)), f.x),
				lerp(hash(i + float2(0.0, 1.0)), hash(i + float2(1.0, 1.0)), f.x),
				f.y
			);
		}

		// noise that changes shape where it is instead of sliding past
		float churning(float2 p, float beat) {
			float epoch = floor(beat);
			float t = beat - epoch;
			t = t * t * (3.0 - 2.0 * t);
			float2 a = float2(hash(float2(epoch, 11.0)), hash(float2(epoch, 23.0))) * 289.0;
			float2 b = float2(hash(float2(epoch + 1.0, 11.0)), hash(float2(epoch + 1.0, 23.0))) * 289.0;
			return lerp(noise(p + a), noise(p + b), t);
		}

		// short waves riding on the water: mostly standing chop with a little drift, each size its own way
		float ripple_height(float2 p, float time) {
			return churning(p / 1.9 + float2(0.05, -0.12) * time, time / 1.7) * 0.075
				+ churning(p / 0.75 + float2(-0.25, -0.2) * time, time / 0.9) * 0.035
				+ churning(p / 0.28 + float2(0.4, 0.15) * time, time / 0.5) * 0.012;
		}

		float counted(int2 at) {
			at = clamp(at, int2(0), int2(SPLAT_SIZE - 1));
			return float(Uints(compute.splat).d[at.y * SPLAT_SIZE + at.x]) / 256.0;
		}

		// foam pieces per grid square around a point
		float foam_density(float2 xz) {
			float2 g = (xz - compute.min_corner) / (SIZE * CELL) * float(SPLAT_SIZE) - 0.5;
			int2 base = int2(floor(g));
			float2 f = g - floor(g);
			return lerp(
				lerp(counted(base), counted(base + int2(1, 0)), f.x),
				lerp(counted(base + int2(0, 1)), counted(base + int2(1, 1)), f.x),
				f.y
			);
		}

		// what the water carries, drawn twice out of step so that it can flow forever without stretching apart
		void carried(float2 xz, float2 velocity, out float2 slope) {
			static const float PERIOD = 1.4;
			slope = float2(0.0);

			for (int i = 0; i < 2; i++) {
				float cycle = compute.time / PERIOD + 0.5 * float(i);
				float phase = cycle - floor(cycle);
				float weight = 1.0 - abs(2.0 * phase - 1.0);
				float2 p = xz - velocity * (phase - 0.5) * PERIOD + float(i) * float2(13.7, 7.3);
				float e = 0.08;
				float here = ripple_height(p, compute.time);
				slope += float2(ripple_height(p + float2(e, 0.0), compute.time) - here, ripple_height(p + float2(0.0, e), compute.time) - here) / e * weight;
			}
		}

		float4 spline(float t) {
			float u = 1.0 - t;
			return float4(u * u * u, 3.0 * t * t * t - 6.0 * t * t + 4.0, 3.0 * u * u * u - 6.0 * u * u + 4.0, t * t * t) / 6.0;
		}

		// how wet the sand looks: rounded over the cells, with an edge that wanders down to the size of a few grains
		float sand_wetness(float2 xz, float near) {
			float2 wander = float2(noise(xz / 0.6), noise(xz / 0.6 + 41.0)) - 0.5;
			wander += (float2(noise(xz / 0.17 + 13.0), noise(xz / 0.17 + 29.0)) - 0.5) * 0.35;
			float2 g = (xz + wander * 0.45 - compute.min_corner) / CELL - 0.5;
			int2 base = int2(floor(g));
			float4 wx = spline(g.x - floor(g.x));
			float4 wy = spline(g.y - floor(g.y));
			float wet = 0.0;

			for (int y = 0; y < 4; y++) {
				for (int x = 0; x < 4; x++) {
					int2 q = clamp(base + int2(x - 1, y - 1), int2(0), int2(SIZE - 1));
					wet += wx[x] * wy[y] * Cells(compute.extra).c[q.y * SIZE + q.x].y;
				}
			}

			float grain = (noise(xz / 0.07) - 0.5) * 0.11 * near;
			return smoothstep(0.08, 0.7, wet + grain * saturate(wet * 4.0) * saturate((1.0 - wet) * 4.0));
		}

		float3 shade(float2 xz, float3 view, float distance) {
			Point p = sample_point(xz);
			float e = CELL;
			float covered = smoothstep(0.002, 0.02, p.depth);
			float2 ripple;
			carried(xz, p.velocity, ripple);
			float near = 1.0 - smoothstep(25.0, 80.0, distance);
			// thin sheets are glassy, fast and foaming water is churned, gusts roughen patches of the rest
			float gust = noise(xz / 17.0 + float2(0.0, -compute.time * 0.12)) + noise(xz / 5.5) * 0.5;
			float churn = smoothstep(0.015, 0.3, p.depth) * (0.25 + 0.75 * gust + min(length(p.velocity), 3.0) * 0.2 + p.foam) * near;
			float2 bed_slope = float2(
				surface(xz + float2(e, 0.0)) - surface(xz - float2(e, 0.0)),
				surface(xz + float2(0.0, e)) - surface(xz - float2(0.0, e))
			) / (2.0 * e) + ripple * churn * covered;
			float3 normal = normalize(float3(-bed_slope.x, 1.0, -bed_slope.y));
			float sun = max(dot(normal, SUN), 0.0);
			float wet = sand_wetness(xz, near);
			float3 sand = lerp(float3(0.74, 0.64, 0.46), float3(0.42, 0.34, 0.23), wet);
			sand *= 0.88 + 0.16 * noise(xz / 3.7) + 0.1 * noise(xz / 0.9) + (noise(xz / 0.12) - 0.5) * 0.14 * near;
			float3 bed_color = sand * (0.55 + 0.55 * lerp(sun, SUN.y, covered));
			float3 through = exp(-p.depth * float3(1.1, 0.42, 0.34));
			float3 color = bed_color * through + float3(0.02, 0.16, 0.19) * (1.0 - through);
			float3 mirrored = reflect(-view, normal);
			mirrored.y = abs(mirrored.y);
			float fresnel = 0.02 + 0.98 * pow(1.0 - saturate(dot(normal, view)), 5.0);
			float shine = fresnel * max(covered, wet * wet * 0.7);
			color = lerp(color, sky(mirrored), shine);
			color += pow(max(dot(mirrored, SUN), 0.0), 300.0) * 1.5 * max(covered, wet * wet * 0.25);
			// the bubbles stirred in under a breaker turn the water milky
			color = lerp(color, float3(0.42, 0.58, 0.56), p.foam * 0.35 * covered);
			// far away the pieces are smaller than a pixel: average over more of them
			float spread = max(distance - 12.0, 0.0) * 0.006;
			float soften = max(spread, 0.05);
			float density = 0.4 * foam_density(xz) + 0.15 * (foam_density(xz + float2(soften, 0.0)) + foam_density(xz - float2(soften, 0.0)) + foam_density(xz + float2(0.0, soften)) + foam_density(xz - float2(0.0, soften)));

			float thickness = 1.0 - exp(-density * 0.34);
			float foam = smoothstep(0.0, 1.0, thickness) * 0.93;
			float3 white = float3(0.9, 0.92, 0.92) * (0.66 + 0.2 * sun + 0.16 * thickness);
			return lerp(color, white, foam);
		}

		bool inside(float2 xz) {
			float2 rel = xz - compute.min_corner;
			return all((rel > float2(0.5))) && all((rel < float2(SIZE * CELL - 0.5)));
		}

		float3 angled(float2 uv, float aspect) {
			float3 eye = float3(-13.0, 4.2, 10.0);
			float3 forward = normalize(float3(1.0, -0.3, -2.0) - eye);
			float3 right = normalize(cross(forward, float3(0.0, 1.0, 0.0)));
			float3 up = cross(right, forward);
			float2 s = (uv * 2.0 - 1.0) * float2(aspect, -1.0) * 0.45;
			float3 dir = normalize(forward + right * s.x + up * s.y);
			float t = 0.5;
			float previous = t;

			for (int i = 0; i < 600; i++) {
				float3 q = eye + dir * t;

				if (inside(q.xz) && q.y < surface(q.xz)) {
					for (int j = 0; j < 10; j++) {
						float mid = 0.5 * (previous + t);
						float3 m = eye + dir * mid;
						if (m.y < surface(m.xz)) t = mid;
						else previous = mid;
					}

					float3 hit = eye + dir * t;
					return lerp(shade(hit.xz, -dir, t), sky(float3(dir.x, 0.0, dir.z)), smoothstep(50.0, 140.0, t));
				}

				previous = t;
				t += max(0.08, t * 0.006);
				if (t > 160.0) break;
			}

			return sky(dir);
		}

		float3 top_down(float2 pixel) {
			float2 xz = float2(-20.0 + pixel.x / 32.0, 6.0 - pixel.y / 32.0);
			return shade(xz, float3(0.0, 1.0, 0.0), 8.0);
		}

		float3 section(float2 pixel) {
			float z = lerp(-40.0, 16.0, pixel.x / float(WIDTH));
			float y = lerp(1.4, -1.4, pixel.y / 200.0);
			Point p = sample_point(float2(0.0, z));

			if (y < p.bed) return float3(0.55, 0.45, 0.3) * (p.wet > 0.5 ? 0.75 : 1.0);
			if (y < p.bed + p.depth) return lerp(float3(0.1, 0.45, 0.6), float3(0.93), smoothstep(0.05, 0.8, p.foam));

			// the line of the sea at rest
			return abs(y) < 0.008 ? float3(0.6) : float3(0.1, 0.11, 0.13);
		}

		void main() {
			int2 pixel = int2(thread_id.xy);
			if (pixel.x >= WIDTH || pixel.y >= HEIGHT) return;
			float2 p = float2(pixel) + 0.5;
			float3 color;

			if (p.y < 480.0) color = angled(p / float2(WIDTH, 480.0), float(WIDTH) / 480.0);
			else if (p.y < 880.0) color = top_down(p - float2(0.0, 480.0));
			else color = section(p - float2(0.0, 880.0));

			if (abs(p.y - 480.0) < 1.0 || abs(p.y - 880.0) < 1.0) color = float3(0.0);

			out_image[pixel] = float4(color, 1.0);
		}
	]],
	}
end

local function draw(cmd)
	params.state = sim:GetStateBuffer():GetDeviceAddress()
	params.bed = sim:GetBedBuffer():GetDeviceAddress()
	params.extra = sim:GetFoamBuffer():GetDeviceAddress()
	params.splat = sim:GetSplatBuffer():GetDeviceAddress()
	local slot = render.GetCurrentFrame() or 1
	pipeline:BindStorageImage(cmd, slot, "out_image", image)
	pipeline:Dispatch(cmd, math.ceil(WIDTH / 8), math.ceil(HEIGHT / 8), 1, slot)
	render.TransitionResourceFrom(
		image,
		"shader_read_only_optimal",
		{
			cmd = cmd,
			srcStage = "compute",
			dstStage = "all_commands",
			srcAccess = "shader_write",
			dstAccess = "shader_read",
		}
	)
end

-- capture: run the beach in from rest, then keep every frame at 15 a second
local STEP = 1 / 15
local WARMUP = 45
local FRAMES = tonumber(os.getenv("NEARSHORE_FRAMES")) or 300
local elapsed, frame = 0, 0
local pending

local function report()
	local state = sim:GetReadback()
	local runup, deepest, fastest, bad = {}, 0, 0, 0
	local level, count = 0, 0

	for column = 0, SIZE - 1 do
		local furthest = MIN_Z

		for row = 0, SIZE - 1 do
			local i = (row * SIZE + column) * 4
			local h = state[i]

			if h ~= h or state[i + 1] ~= state[i + 1] then
				bad = bad + 1
			else
				deepest = math.max(deepest, h)

				-- the surface over the open water seaward of the shore
				if MIN_Z + (row + 0.5) * CELL < -20 then
					level = level + h + shaped_bed(
							MIN_X + (column + 0.5) * CELL,
							MIN_Z + (row + 0.5) * CELL,
							field:GetHeight(MIN_X + (column + 0.5) * CELL, MIN_Z + (row + 0.5) * CELL)
						)
					count = count + 1
				end

				if h > 0.02 then
					furthest = MIN_Z + (row + 0.5) * CELL
					fastest = math.max(fastest, math.sqrt(state[i + 1] ^ 2 + state[i + 2] ^ 2) / h)
				end
			end
		end

		runup[#runup + 1] = furthest
	end

	table.sort(runup)
	print(
		string.format(
			"frame %d: waterline z %.1f / %.1f / %.1f m (min/median/max), mean level %.3f m, deepest %.2f m, fastest %.2f m/s, bad cells %d",
			frame,
			runup[1],
			runup[math.floor(#runup / 2)],
			runup[#runup],
			level / count,
			deepest,
			fastest,
			bad
		)
	)
end

event.AddListener("PreRenderPass", "nearshore_debug", function()
	if not field then return end

	if not sim then create() end

	local cmd = render.GetCommandBuffer()

	if capture_dir then
		if elapsed < WARMUP then
			for _ = 1, 8 do
				sim:Update(cmd, STEP)
				elapsed = elapsed + STEP
			end

			return
		end

		if frame >= FRAMES then return end

		sim:Update(cmd, STEP)
		draw(cmd)

		if frame % 30 == 0 then sim:RecordReadback(cmd) end

		pending = frame
		frame = frame + 1
	else
		sim:Update(cmd, math.min(system.GetFrameTime(), 1 / 20))
		draw(cmd)
	end
end)

event.AddListener("Update", "nearshore_debug", function()
	if not capture_dir or not pending then return end

	image:SaveWithoutAlpha(string.format("%s/frame_%04d.png", capture_dir, pending))

	if pending % 30 == 0 then report() end

	if pending == FRAMES - 1 then system.ShutDown(0) end

	pending = nil
end)

event.AddListener("Draw2D", "nearshore_debug", function()
	if not image or capture_dir then return end

	local width, height = render2d.GetSize()
	local scale = math.min(width / WIDTH, height / HEIGHT)
	render2d.SetColor(1, 1, 1, 1)
	render2d.SetTexture(image)
	render2d.DrawRect(0, 0, WIDTH * scale, HEIGHT * scale)
end)
