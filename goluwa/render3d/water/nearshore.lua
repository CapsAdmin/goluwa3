local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
-- a shallow water simulation of a patch of coast (prototype): finite volumes with hydrostatic reconstruction (Audusse et
-- al 2004), minmod reconstruction and HLL fluxes, so still water stays still, the shore wets and dries and broken waves
-- travel as bores. there is no dispersion, so the seaward edge has to sit close to where the waves break
local nearshore = {}
local META = {}
META.__index = META
local GROUP = 8
local FORCING_POINTS = 129
local FORCING_RING = 3
-- foam is pieces floating on the water, counted into a grid finer than the flow to be drawn
local PARTICLE_SIDE = 1024
local SPLAT_SIZE = 2048
nearshore.SPLAT_SIZE = SPLAT_SIZE

local function common_glsl(self)
	return [[
		#define SIZE ]] .. self.size .. [[

		#define CELL ]] .. string.format("%.6f", self.cell) .. [[

		static const float G = 9.81;
		static const float DRY = 1e-3;

		struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
		struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;

		uint cell_index(int2 p) {
			p = clamp(p, int2(0), int2(SIZE - 1));
			return uint(p.y * SIZE + p.x);
		}

		float bed_at(int2 p) {
			return Floats(compute.bed).f[cell_index(p)];
		}

		float cell_hash(int2 p) {
			uint n = uint(p.x) * 1597334677u ^ uint(p.y) * 3812015801u;
			n = (n ^ (n >> 16u)) * 2246822519u;
			return float((n ^ (n >> 13u)) >> 8u) / 16777215.0;
		}

		float cell_noise(float2 p) {
			int2 i = int2(floor(p));
			float2 f = p - floor(p);
			f = f * f * (3.0 - 2.0 * f);
			return lerp(
				lerp(cell_hash(i), cell_hash(i + int2(1, 0)), f.x),
				lerp(cell_hash(i + int2(0, 1)), cell_hash(i + int2(1, 1)), f.x),
				f.y
			);
		}

		// bounded as the depth goes to zero
		float2 get_velocity(float4 c) {
			float h = c.x;
			if (h <= DRY) return float2(0.0);
			float h2 = h * h;
			float2 v = h * c.yz * 1.41421356 / sqrt(h2 * h2 + max(h2 * h2, 1e-8));
			float speed = length(v);
			return speed > 10.0 ? v * (10.0 / speed) : v;
		}
]]
end

local SOLVER_GLSL = [[
	// h, surface level, velocity across the face, velocity along it
	float4 primitive(int2 p, int axis) {
		float4 c = Cells(compute.source).c[cell_index(p)];
		float2 v = get_velocity(c);
		return float4(c.x, c.x + bed_at(p), axis == 0 ? v.x : v.y, axis == 0 ? v.y : v.x);
	}

	float4 minmod(float4 a, float4 b) {
		return 0.5 * (sign(a) + sign(b)) * min(abs(a), abs(b));
	}

	float4 limited_slope(float4 before, float4 at, float4 after) {
		// reconstruction across the waterline would invent water out of the slope of the sand
		if (min(before.x, min(at.x, after.x)) < 0.02) return float4(0.0);
		return minmod(at - before, after - at);
	}

	float3 physical_flux(float h, float un, float ut) {
		return float3(h * un, h * un * un + 0.5 * G * h * h, h * un * ut);
	}

	float3 hll(float hl, float ul, float vl, float hr, float ur, float vr) {
		if (hl <= DRY && hr <= DRY) return float3(0.0);

		float cl = sqrt(G * hl);
		float cr = sqrt(G * hr);
		float sl = hl <= DRY ? ur - 2.0 * cr : min(ul - cl, ur - cr);
		float sr = hr <= DRY ? ul + 2.0 * cl : max(ul + cl, ur + cr);

		if (sl >= 0.0) return physical_flux(hl, ul, vl);
		if (sr <= 0.0) return physical_flux(hr, ur, vr);

		float3 fl = physical_flux(hl, ul, vl);
		float3 fr = physical_flux(hr, ur, vr);
		float3 jump = float3(hr - hl, hr * ur - hl * ul, hr * vr - hl * vl);
		float3 flux = (sr * fl - sl * fr + sl * sr * jump) / (sr - sl);
		// the along-face momentum is carried by the water that crosses
		flux.z = flux.x * (flux.x > 0.0 ? vl : vr);
		return flux;
	}

	// the flux through the face between a cell's high side (minus) and the next cell's low side (plus), corrected for
	// the step in the bed; returns the flux as each of the two cells feels it
	void face(float4 minus, float4 plus, out float3 for_minus, out float3 for_plus) {
		float zm = minus.y - minus.x;
		float zp = plus.y - plus.x;
		float z = max(zm, zp);
		float hm = max(0.0, minus.y - z);
		float hp = max(0.0, plus.y - z);
		float3 flux = hll(hm, minus.z, minus.w, hp, plus.z, plus.w);
		for_minus = flux + float3(0.0, 0.5 * G * (minus.x * minus.x - hm * hm), 0.0);
		for_plus = flux + float3(0.0, 0.5 * G * (plus.x * plus.x - hp * hp), 0.0);
	}

	// change of (h, momentum across, momentum along) from the two faces of a cell on one axis
	float3 sweep(int2 p, int axis) {
		int2 step = axis == 0 ? int2(1, 0) : int2(0, 1);
		float4 q[5];

		for (int i = 0; i < 5; i++) q[i] = primitive(p + step * (i - 2), axis);

		float4 slope_before = limited_slope(q[0], q[1], q[2]);
		float4 slope = limited_slope(q[1], q[2], q[3]);
		float4 slope_after = limited_slope(q[2], q[3], q[4]);
		float4 low = q[2] - 0.5 * slope;
		float4 high = q[2] + 0.5 * slope;
		float3 unused;
		float3 in_flux;
		float3 out_flux;
		face(q[1] + 0.5 * slope_before, low, unused, in_flux);
		face(high, q[3] - 0.5 * slope_after, out_flux, unused);
		float source = -0.5 * G * (low.x + high.x) * ((high.y - high.x) - (low.y - low.x));
		return (in_flux - out_flux + float3(0.0, source, 0.0)) / CELL;
	}

	float3 rate(int2 p) {
		float3 x = sweep(p, 0);
		float3 z = sweep(p, 1);
		return float3(x.x + z.x, x.y + z.z, x.z + z.y);
	}

	float4 euler(int2 p) {
		float4 c = Cells(compute.source).c[cell_index(p)];
		float3 next = c.xyz + compute.dt * rate(p);
		next.x = max(next.x, 0.0);
		if (next.x <= DRY) next.yz = float2(0.0);
		return float4(next, 0.0);
	}
]]

local function new_pipeline(self, name, body)
	return EasyPipelineCompute.New{
		Name = "nearshore_" .. name,
		LocalSize = {x = GROUP, y = GROUP, z = 1},
		Block = {
			{"source", "uint64_t"},
			{"target", "uint64_t"},
			{"initial", "uint64_t"},
			{"bed", "uint64_t"},
			{"forcing", "uint64_t"},
			{"extra_source", "uint64_t"},
			{"extra_target", "uint64_t"},
			{"dt", "float"},
			{"sea_level", "float"},
			{"time", "float"},
			{"particles", "uint64_t"},
			{"splat", "uint64_t"},
			{"frame", "int"},
		},
		Write = function(_, block)
			local p = self.params
			block.source, block.target, block.initial = p.source, p.target, p.initial
			block.bed, block.forcing = p.bed, p.forcing
			block.extra_source, block.extra_target = p.extra_source, p.extra_target
			block.dt, block.sea_level = p.dt, self.sea_level
			block.time = self.time
			block.particles, block.splat = self.particles:GetDeviceAddress(), self.splat:GetDeviceAddress()
			block.frame = self.frame
			return block
		end,
		Shader = common_glsl(self) .. body,
	}
end

local function create_pipelines(self)
	-- the sea at rest
	self.still = new_pipeline(
		self,
		"still",
		[[
		void main() {
			int2 p = int2(thread_id.xy);
			uint i = cell_index(p);
			Cells(compute.target).c[i] = float4(max(compute.sea_level - bed_at(p), 0.0), 0.0, 0.0, 0.0);
			Cells(compute.extra_target).c[i] = float4(0.0);
		}
	]]
	)
	self.predict = new_pipeline(
		self,
		"predict",
		SOLVER_GLSL .. [[
		void main() {
			int2 p = int2(thread_id.xy);
			Cells(compute.target).c[cell_index(p)] = euler(p);
		}
	]]
	)
	self.correct = new_pipeline(
		self,
		"correct",
		SOLVER_GLSL .. [[
		static const float MANNING = 0.025;
		static const float INFILTRATION = 0.003;
		static const int EDGE = 2;

		void main() {
			int2 p = int2(thread_id.xy);
			uint i = cell_index(p);
			float4 initial = Cells(compute.initial).c[i];
			float4 predicted = euler(p);
			float3 state = 0.5 * (initial.xyz + predicted.xyz);
			float h = state.x;
			float bed = bed_at(p);

			// sand is uneven: how fast it drinks and how much it drags differ from place to place, which fingers the sheet
			float2 metres = float2(p) * CELL;
			float soft = cell_noise(metres / 2.3);
			float rough = cell_noise(metres / 0.8 + 31.0);

			// dry sand above the sea soaks up the thin sheet, so the backwash is shallower than the uprush
			if (bed > compute.sea_level && h < 0.08) h = max(h - INFILTRATION * (0.3 + 2.4 * soft * soft) * compute.dt, 0.0);

			float2 momentum = h > DRY ? state.yz : float2(0.0);

			if (h > DRY) {
				float speed = length(momentum) / h;
				float manning = MANNING * (0.5 + 1.4 * rough);
				momentum /= 1.0 + compute.dt * G * manning * manning * speed / pow(max(h, 0.01), 4.0 / 3.0);
			}

			// the seaward edge takes in the incoming wave and lets what the beach sends back leave: the incoming Riemann
			// invariant comes from the wave, the outgoing one from the water just inside
			if (p.y < EDGE) {
				float column = float(p.x) / float(SIZE - 1) * float(]] .. (
				FORCING_POINTS - 1
			) .. [[);
				int low = min(int(column), ]] .. (
				FORCING_POINTS - 2
			) .. [[);
				float t = column - float(low);
				Floats waves = Floats(compute.forcing);
				float eta = lerp(waves.f[low * 2], waves.f[low * 2 + 2], t);
				float across = lerp(waves.f[low * 2 + 1], waves.f[low * 2 + 3], t);
				float depth = max(compute.sea_level - bed, 0.1);
				float4 inner = Cells(compute.initial).c[cell_index(int2(p.x, EDGE))];
				float outgoing = get_velocity(inner).y - 2.0 * sqrt(G * inner.x);
				float incoming = 4.0 * sqrt(G * max(depth + eta, 0.0)) - 2.0 * sqrt(G * depth);
				float celerity = max((incoming - outgoing) * 0.25, 0.0);
				h = celerity * celerity / G;
				momentum = float2(h * across, h * 0.5 * (incoming + outgoing));
			}

			Cells(compute.target).c[i] = float4(h, momentum, 0.0);
		}
	]]
	)
	-- once per frame: foam is made where the flow converges (the face of a bore), rides the water and is left on the sand
	self.foam = new_pipeline(
		self,
		"foam",
		[[
		float4 extra_at(int2 p) {
			return Cells(compute.extra_source).c[cell_index(p)];
		}

		float2 velocity_at(int2 p) {
			return get_velocity(Cells(compute.source).c[cell_index(p)]);
		}

		void main() {
			int2 p = int2(thread_id.xy);
			uint i = cell_index(p);
			float h = Cells(compute.source).c[i].x;
			float4 extra = extra_at(p);
			float foam = extra.x;
			float wet = extra.y;
			float source = 0.0;
			float turbulence = extra.w;

			if (h > 0.005) {
				float2 from = float2(p) - velocity_at(p) * compute.dt / CELL;
				int2 base = int2(floor(from));
				float2 f = from - floor(from);
				foam = lerp(
					lerp(extra_at(base).x, extra_at(base + int2(1, 0)).x, f.x),
					lerp(extra_at(base + int2(0, 1)).x, extra_at(base + int2(1, 1)).x, f.x),
					f.y
				);
				float divergence = (velocity_at(p + int2(1, 0)).x - velocity_at(p - int2(1, 0)).x + velocity_at(p + int2(0, 1)).y - velocity_at(p - int2(0, 1)).y) / (2.0 * CELL);
				// a breaking front is ragged, not a ruled line
				float2 metres = float2(p) * CELL;
				float patchy = cell_noise(metres / 3.1 + float2(compute.time * 0.21, 0.0)) * 0.65 + cell_noise(metres / 0.9 - float2(0.0, compute.time * 0.6)) * 0.35;
				float breaking = smoothstep(0.35, 1.5, -divergence) * smoothstep(0.02, 0.1, h) * 3.0 * smoothstep(0.3, 0.75, patchy);
				foam = min(foam * exp(-compute.dt / 3.0) + breaking * compute.dt * 1.8, 1.0);
				source = breaking;
				float carried = lerp(
					lerp(extra_at(base).w, extra_at(base + int2(1, 0)).w, f.x),
					lerp(extra_at(base + int2(0, 1)).w, extra_at(base + int2(1, 1)).w, f.x),
					f.y
				);
				turbulence = min(carried * exp(-compute.dt / 5.0) + breaking * compute.dt * 1.5, 1.0);
			} else {
				foam *= exp(-compute.dt / 3.0);
				turbulence = 0.0;
			}

			// water creeps sideways into the sand beside it, so an edge softens the longer it has been there, and the sand
			// drains and dries at its own pace from place to place
			float around = 0.25 * (extra_at(p + int2(1, 0)).y + extra_at(p - int2(1, 0)).y + extra_at(p + int2(0, 1)).y + extra_at(p - int2(0, 1)).y);
			wet = lerp(wet, around, min(0.004 * compute.dt / (CELL * CELL), 0.5));
			wet *= exp(-compute.dt / (10.0 + 24.0 * cell_noise(float2(p) * CELL / 1.3 + 57.0)));
			// the thinnest film only damps the sand, a proper sheet soaks it
			wet = max(wet, smoothstep(0.001, 0.025, h));

			Cells(compute.extra_target).c[i] = float4(foam, wet, source, turbulence);
		}
	]]
	)
end

local PARTICLE_GLSL = [[
	#define SPLAT_SIZE ]] .. SPLAT_SIZE .. [[

	#define PARTICLE_SIDE ]] .. PARTICLE_SIDE .. [[

	struct Uints_t { uint d[]; }; typealias Uints = Ptr<Uints_t>;

	// depth and velocity between the cells, the velocity of the water that is there
	float3 flow_at(float2 metres) {
		float2 g = metres / CELL - 0.5;
		int2 base = int2(floor(g));
		float2 f = g - floor(g);
		float depth = 0.0;
		float wet = 0.0;
		float2 velocity = float2(0.0);

		for (int y = 0; y < 2; y++) {
			for (int x = 0; x < 2; x++) {
				float4 c = Cells(compute.source).c[cell_index(base + int2(x, y))];
				float w = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);
				depth += c.x * w;

				if (c.x > 0.004) {
					velocity += get_velocity(c) * w;
					wet += w;
				}
			}
		}

		return float3(depth, velocity / max(wet, 1e-4));
	}

	// noise that changes shape where it is instead of sliding past: one pattern fades into the next
	float churning(float2 p, float beat) {
		float epoch = floor(beat);
		float t = beat - epoch;
		t = t * t * (3.0 - 2.0 * t);
		float2 a = float2(cell_hash(int2(int(epoch), 11)), cell_hash(int2(int(epoch), 23))) * 289.0;
		float2 b = float2(cell_hash(int2(int(epoch) + 1, 11)), cell_hash(int2(int(epoch) + 1, 23))) * 289.0;
		return lerp(cell_noise(p + a), cell_noise(p + b), t);
	}

	float2 whirl(float2 metres, float size, float lifetime) {
		float2 p = metres / size;
		float beat = compute.time / lifetime + size;
		float e = 0.3;
		return float2(
			churning(p + float2(0.0, e), beat) - churning(p - float2(0.0, e), beat),
			churning(p - float2(e, 0.0), beat) - churning(p + float2(e, 0.0), beat)
		) / (2.0 * e);
	}

	// the whirls the flow grid cannot hold: they fold rafts into curls, pull them into threads and open holes
	float2 eddies(float2 metres) {
		return whirl(metres, 3.2, 3.5) * 0.45 + whirl(metres, 1.1, 1.8) * 0.3 + whirl(metres, 0.35, 0.9) * 0.14;
	}

	void count(int2 at, float weight) {
		if (any((at < int2(0))) || any((at >= int2(SPLAT_SIZE)))) return;
		atomic_add(Uints(compute.splat).d[at.y * SPLAT_SIZE + at.x], uint(weight * 256.0));
	}

	void main() {
		uint id = thread_id.y * PARTICLE_SIDE + thread_id.x;
		float4 particle = Cells(compute.target).c[id];
		int2 seed = int2(int(id), int(compute.frame));
		float extent = float(SIZE) * CELL;

		int group = int(id >> 5u);

		if (particle.z >= particle.w) {
			// a dead clump tries somewhere at random and comes alive if a wave is breaking there
			int2 clump = int2(group, int(compute.frame));
			float2 at = float2(cell_hash(clump), cell_hash(clump + int2(7919, 1))) * extent;
			float source = Cells(compute.extra_source).c[cell_index(int2(at / CELL))].z;

			if (cell_hash(clump + int2(104729, 2)) >= source * compute.dt * 65.0) return;

			float lasting = cell_hash(clump + int2(1299709, 3));
			float spread = cell_hash(clump + int2(15485863, 4));
			float size = 0.15 + 0.85 * spread * spread;
			float turn = 6.2831853 * cell_hash(seed);
			float2 thrown = float2(cos(turn), sin(turn)) * sqrt(cell_hash(seed + int2(32452843, 5))) * size;
			particle = float4(at + thrown, 0.0, 2.0 + 9.0 * lasting * lasting * lasting);
		} else {
			float3 here = flow_at(particle.xy);
			float age = compute.dt;

			if (here.x > 0.004) {
				float3 half_way = flow_at(particle.xy + here.yz * 0.5 * compute.dt);
				float turbulence = Cells(compute.extra_source).c[cell_index(int2(particle.xy / CELL))].w;
				float stir = smoothstep(0.01, 0.15, here.x) * (0.3 + 1.2 * turbulence + 0.15 * min(length(here.yz), 2.0));
				// each piece drags differently on the water, so a front smears out into trails
				float drag = 0.84 + 0.18 * cell_hash(int2(group, 5)) + 0.06 * cell_hash(int2(int(id), 5));
				particle.xy += (half_way.yz * drag + eddies(particle.xy) * stir) * compute.dt;
			} else {
				// left on the sand: stays where it is and pops
				age *= 2.0;
			}

			particle.z += age;

			if (any((particle.xy < float2(0.0))) || any((particle.xy > float2(extent)))) particle.z = particle.w;
		}

		Cells(compute.target).c[id] = particle;

		if (particle.z >= particle.w) return;

		float weight = smoothstep(0.0, 0.3, particle.z) * (1.0 - smoothstep(0.55, 1.0, particle.z / particle.w));
		float2 g = particle.xy / extent * float(SPLAT_SIZE) - 0.5;
		int2 base = int2(floor(g));
		float2 f = g - floor(g);
		count(base, weight * (1.0 - f.x) * (1.0 - f.y));
		count(base + int2(1, 0), weight * f.x * (1.0 - f.y));
		count(base + int2(0, 1), weight * (1.0 - f.x) * f.y);
		count(base + int2(1, 1), weight * f.x * f.y);
	}
]]

local function device_buffer(byte_size, label)
	return render.CreateBuffer{
		byte_size = byte_size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = label,
	}
end

local function host_buffer(byte_size, label)
	return render.CreateBuffer{
		byte_size = byte_size,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		label = label,
	}
end

-- copies the state into a buffer the cpu can read once the commands have run: four floats a cell (h, hu, hv, unused)
function META:RecordReadback(cmd)
	if not self.readback then
		self.readback = host_buffer(self.size * self.size * 16, "nearshore readback")
		self.copy = new_pipeline(
			self,
			"readback",
			[[
			void main() {
				int2 p = int2(thread_id.xy);
				uint i = cell_index(p);
				Cells(compute.target).c[i] = Cells(compute.source).c[i];
			}
		]]
		)
	end

	local p = self.params
	p.source = self.state:GetDeviceAddress()
	p.target = self.readback:GetDeviceAddress()
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.copy:Dispatch(cmd, self.size / GROUP, self.size / GROUP, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

function META:GetReadback()
	return ffi.cast("float *", self.readback:Map())
end

-- config: size (cells on a side), cell (metres), min_x, min_z (the sea is at min_z), sea_level,
-- get_bed(x, z) the ground height, get_wave(x, z, time) the incoming surface height above sea level and the water's
-- velocity along the edge
function nearshore.New(config)
	local self = setmetatable(
		{
			size = config.size or 512,
			cell = config.cell or 0.25,
			min_x = config.min_x,
			min_z = config.min_z,
			sea_level = config.sea_level or 0,
			get_bed = config.get_bed,
			get_wave = config.get_wave,
			max_step = config.max_step or 0.01,
			time = config.time or 0,
			forcing_index = 1,
			extra_current = 1,
			params = {},
			needs_clear = true,
			frame = 0,
		},
		META
	)
	local count = self.size * self.size
	self.state = device_buffer(count * 16, "nearshore state")
	self.predicted = device_buffer(count * 16, "nearshore predicted")
	self.next_state = device_buffer(count * 16, "nearshore next state")
	self.extra = {
		device_buffer(count * 16, "nearshore foam a"),
		device_buffer(count * 16, "nearshore foam b"),
	}
	self.bed = host_buffer(count * 4, "nearshore bed")
	self.particles = device_buffer(PARTICLE_SIDE * PARTICLE_SIDE * 16, "nearshore foam particles")
	self.splat = device_buffer(SPLAT_SIZE * SPLAT_SIZE * 4, "nearshore foam density")
	self.forcing = {}

	for i = 1, FORCING_RING do
		self.forcing[i] = host_buffer(FORCING_POINTS * 8, "nearshore forcing")
	end

	local bed = ffi.new("float[?]", count)

	for row = 0, self.size - 1 do
		for column = 0, self.size - 1 do
			bed[row * self.size + column] = self.get_bed(self.min_x + (column + 0.5) * self.cell, self.min_z + (row + 0.5) * self.cell)
		end
	end

	self.bed:CopyData(bed, count * 4)
	create_pipelines(self)
	self.carry = new_pipeline(self, "particles", PARTICLE_GLSL)
	return self
end

function META:GetStateBuffer()
	return self.state
end

function META:GetFoamBuffer()
	return self.extra[self.extra_current]
end

function META:GetSplatBuffer()
	return self.splat
end

function META:GetBedBuffer()
	return self.bed
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
end

function META:Update(cmd, dt)
	local p = self.params
	local groups = self.size / GROUP

	if self.needs_clear then
		p.bed = self.bed:GetDeviceAddress()
		p.target = self.state:GetDeviceAddress()
		p.extra_target = self.extra[self.extra_current]:GetDeviceAddress()
		p.source, p.initial, p.forcing, p.extra_source, p.dt = 0, 0, 0, 0, 0
		self.still:Dispatch(cmd, groups, groups, 1)
		cmd:FillBuffer(self.particles, 0, self.particles:GetSize(), 0)
		cmd:FillBuffer(self.splat, 0, self.splat:GetSize(), 0)
		self.needs_clear = false
	end

	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.time = self.time + dt
	self.forcing_index = self.forcing_index % FORCING_RING + 1
	local forcing = self.forcing[self.forcing_index]
	local waves = ffi.new("float[?]", FORCING_POINTS * 2)

	for i = 0, FORCING_POINTS - 1 do
		local x = self.min_x + i / (FORCING_POINTS - 1) * self.size * self.cell
		waves[i * 2], waves[i * 2 + 1] = self.get_wave(x, self.min_z, self.time)
	end

	forcing:CopyData(waves, FORCING_POINTS * 8)
	local substeps = math.max(math.ceil(dt / self.max_step), 1)
	p.dt = dt / substeps
	p.bed = self.bed:GetDeviceAddress()
	p.forcing = forcing:GetDeviceAddress()

	for _ = 1, substeps do
		p.source = self.state:GetDeviceAddress()
		p.target = self.predicted:GetDeviceAddress()
		p.initial = p.source
		p.extra_source, p.extra_target = 0, 0
		self.predict:Dispatch(cmd, groups, groups, 1)
		barrier(cmd)
		p.source = self.predicted:GetDeviceAddress()
		p.target = self.next_state:GetDeviceAddress()
		p.initial = self.state:GetDeviceAddress()
		self.correct:Dispatch(cmd, groups, groups, 1)
		barrier(cmd)
		self.state, self.next_state = self.next_state, self.state
	end

	p.source = self.state:GetDeviceAddress()
	p.dt = dt
	p.extra_source = self.extra[self.extra_current]:GetDeviceAddress()
	self.extra_current = 3 - self.extra_current
	p.extra_target = self.extra[self.extra_current]:GetDeviceAddress()
	self.foam:Dispatch(cmd, groups, groups, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	cmd:FillBuffer(self.splat, 0, self.splat:GetSize(), 0)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.frame = self.frame + 1
	p.target = self.particles:GetDeviceAddress()
	p.extra_source = p.extra_target
	self.carry:Dispatch(cmd, PARTICLE_SIDE / GROUP, PARTICLE_SIDE / GROUP, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

return nearshore
