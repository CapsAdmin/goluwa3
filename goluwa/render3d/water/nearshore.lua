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
local FORCING_RING = 16
local BED_RING = 3
-- metres between the get_bed samples the seabed is built from
local BED_SPACING = 1
-- the coarse copy of the water the cpu reads, cells on a side, and how many frames can be in flight
local GRID_SIZE = 128
local GRID_RING = 4
local NO_WAVE = 1e9
-- edges 0 to 3: the sea's, the two sides, the landward one
local INWARD = {{0, 1}, {1, 0}, {-1, 0}, {0, -1}}
nearshore.GRID_SIZE = GRID_SIZE
-- foam is pieces floating on the water, counted into a grid finer than the flow to be drawn
local PARTICLE_SIDE = 1536
local SPLAT_SIZE = 3072
nearshore.SPLAT_SIZE = SPLAT_SIZE
-- cells where water is slamming into something that can be listed at once
-- the surface the water has over a cell, written once for everything that reads it: the drawn export, the grid physics floats
-- things in, and the gate on how far up the sand is wetted. Wet cells have their water. Dry ground keeps its water under
-- itself, as far down as the seabed can be off from the ground it stands for: it is sampled coarsely, and furniture and decks
-- are more or less than it says. Ground standing high above the sea is no beach but whatever stands on one, roofs and the
-- crowns of trees that the seabed counts as ground, and its water goes down to the sea, not up to float over what is really
-- there. Include it in any shader that needs the level
nearshore.DRY_GLSL = [[
	// how far under dry ground its water is kept
	static const float NEARSHORE_DRY_DROP = 0.8;

	// the water level of a cell: its bed and the depth of water on it (zero when dry), heights as the simulation has them
	float nearshore_level(float bed, float depth, float sea_level) {
		if (depth > 0.005) return bed + depth;

		float high = smoothstep(2.0, 3.0, bed - sea_level);
		return lerp(bed, sea_level, high) - NEARSHORE_DRY_DROP;
	}
]]
local MAX_HITS = 65536
nearshore.MAX_HITS = MAX_HITS
-- how long each layer of the water's travel runs before it starts over, seconds
nearshore.DRIFT_PERIOD = 4
-- how far in from its edge a patch inside another is still told what to do by it, metres
nearshore.NEST_RIM = 4

local function common_glsl(self)
	return [[
		#define SIZE ]] .. self.size .. [[

		#define CELL ]] .. string.format("%.6f", self.cell) .. [[

		static const float G = 9.81;
		static const float DRY = 1e-3;

		// cells are numbered along the shore (x) and towards it (y), this is where they are in the world
		#define TO_WORLD(m) (compute.origin + compute.axis * (m).x + float2(-compute.axis.y, compute.axis.x) * (m).y)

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

		// the roller on the face of a bore at a cell: how hard the face is turning over, and the velocity the front runs at
		float3 roller_at(int2 p) {
			if (compute.roller == 0) return float3(0.0);

			return Cells(compute.roller).c[cell_index(p)].xyz;
		}

		// how much of what floats on a face rides along with the front instead of with the water under it
		float roller_follow(float turning) {
			return 0.85 * smoothstep(0.0, 0.45, turning);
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

		// a patch can lie inside a coarser one with the same axis (its parent), which then says what its water does at the
		// rim: there is no sea of its own to feed it. Where a cell is in the parent's cells
		float2 parent_place(int2 p) {
			return (compute.parent_offset + (float2(p) + 0.5) * CELL) / compute.parent_cell - 0.5;
		}

		uint parent_index(int2 p) {
			p = clamp(p, int2(0), int2(compute.parent_size - 1));
			return uint(p.y * compute.parent_size + p.x);
		}

		// the parent's water at a cell, as depth over this patch's own bed and momentum: the same level, the same velocity
		float4 parent_water(int2 p) {
			float2 g = parent_place(p);
			int2 base = int2(floor(g));
			float2 f = g - floor(g);
			float level = 0.0;
			float wet = 0.0;
			float2 velocity = float2(0.0);

			for (int y = 0; y < 2; y++) {
				for (int x = 0; x < 2; x++) {
					uint j = parent_index(base + int2(x, y));
					float4 c = Cells(compute.parent_state).c[j];

					if (c.x <= DRY) continue;

					float w = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);
					level += (c.x + Floats(compute.parent_bed).f[j]) * w;
					velocity += get_velocity(c) * w;
					wet += w;
				}
			}

			if (wet <= 0.0) return float4(0.0);

			float h = max(level / wet - bed_at(p), 0.0);
			return h > DRY ? float4(h, h * velocity / wet, 0.0) : float4(0.0);
		}

		float4 parent_extra(int2 p) {
			return Cells(compute.parent_extra).c[parent_index(int2(floor(parent_place(p) + 0.5)))];
		}

		// how much the parent says at a cell: all of it at the edge, nothing a few metres in. All of it everywhere for a patch
		// that has just been put down
		float parent_weight(int2 p) {
			if (compute.parent_state == 0) return 0.0;
			if (compute.adopt != 0) return 1.0;

			int d = min(min(p.x, p.y), min(SIZE - 1 - p.x, SIZE - 1 - p.y));
			return 1.0 - smoothstep(0.0, 1.0, (float(d) * CELL - 0.5) / ]] .. string.format("%.2f", nearshore.NEST_RIM - 0.5) .. [[);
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
			{"restart", "int"},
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
			{"old_bed", "uint64_t"},
			{"origin", "vec2"},
			{"axis", "vec2"},
			{"old_origin", "vec2"},
			{"old_axis", "vec2"},
			{"hits", "uint64_t"},
			{"hit_list", "uint64_t"},
			{"reach", "float"},
			{"roller", "uint64_t"},
			{"parent_state", "uint64_t"},
			{"parent_bed", "uint64_t"},
			{"parent_extra", "uint64_t"},
			{"parent_offset", "vec2"},
			{"parent_size", "int"},
			{"parent_cell", "float"},
			{"adopt", "int"},
		},
		Write = function(_, block)
			local p = self.params
			block.source, block.target, block.initial = p.source, p.target, p.initial
			block.restart = p.restart or 0
			block.bed, block.forcing = p.bed, p.forcing
			block.extra_source, block.extra_target = p.extra_source, p.extra_target
			block.dt, block.sea_level = p.dt, self.sea_level
			block.time = self.time
			block.particles, block.splat = self.particles:GetDeviceAddress(), self.splat:GetDeviceAddress()
			block.frame = self.frame
			block.old_bed = p.old_bed or 0
			block.hits = self.hits:GetDeviceAddress()
			block.hit_list = block.hits + self.size * self.size * 16
			block.reach = self.reach or 1e3
			-- the faces of the bores as they were last drawn (bore_face.lua), where there are any
			block.roller = self.roller and self.roller:GetDeviceAddress() or 0
			-- the patch this one lies in, and where in it
			local parent = self.parent
			block.parent_state, block.parent_bed, block.parent_extra = 0, 0, 0

			if parent then
				block.parent_state = parent.state:GetDeviceAddress()
				block.parent_bed = parent.bed:GetDeviceAddress()
				block.parent_extra = parent.extra[parent.extra_current]:GetDeviceAddress()
				local dx, dz = self.min_x - parent.min_x, self.min_z - parent.min_z
				block.parent_offset[0] = dx * parent.axis_x + dz * parent.axis_z
				block.parent_offset[1] = dz * parent.axis_x - dx * parent.axis_z
				block.parent_size, block.parent_cell = parent.size, parent.cell
				block.adopt = self.adopt and 1 or 0
			end

			block.origin[0], block.origin[1] = self.min_x, self.min_z
			block.axis[0], block.axis[1] = self.axis_x, self.axis_z
			block.old_origin[0], block.old_origin[1] = self.old_min_x or self.min_x, self.old_min_z or self.min_z
			block.old_axis[0], block.old_axis[1] = self.old_axis_x or self.axis_x, self.old_axis_z or self.axis_z
			return block
		end,
		Shader = common_glsl(self) .. nearshore.DRY_GLSL .. body,
	}
end

local function create_pipelines(self)
	-- the patch moved or turned: carry the water across, and where there was none before continue the nearest water there
	-- was at the same level
	self.shift_water = new_pipeline(
		self,
		"shift",
		[[
		void main() {
			int2 p = int2(thread_id.xy);
			uint i = cell_index(p);
			float2 world = TO_WORLD((float2(p) + 0.5) * CELL);
			float2 old_side = float2(-compute.old_axis.y, compute.old_axis.x);
			float2 local = float2(dot(world - compute.old_origin, compute.old_axis), dot(world - compute.old_origin, old_side));
			int2 from = int2(floor(local / CELL));
			int2 near = clamp(from, int2(0), int2(SIZE - 1));
			uint j = cell_index(near);
			float4 state = Cells(compute.source).c[j];
			float4 extra = Cells(compute.extra_source).c[j];
			// momentum turns with the patch
			float2 side = float2(-compute.axis.y, compute.axis.x);
			float2 momentum = compute.old_axis * state.y + old_side * state.z;
			state.yz = float2(dot(momentum, compute.axis), dot(momentum, side));
			bool fresh = any((near != from));

			if (fresh) extra = float4(0.0, extra.y, 0.0, 0.0);

			// the level is kept over the new seabed
			float bed = bed_at(p);
			float old_bed = Floats(compute.old_bed).f[j];

			if (fresh || abs(bed - old_bed) > 0.01) {
				float h = max(compute.sea_level - bed, 0.0);

				if (state.x > DRY) h = max(old_bed + state.x - bed, 0.0);

				state = float4(h, state.x > DRY ? state.yz * min(h / state.x, 1.0) : float2(0.0), 0.0);
			}

			// what a patch inside another one newly covers has that one's water
			if (fresh && compute.parent_state != 0) {
				state = parent_water(p);
				extra = parent_extra(p);
				extra.z = 0.0;
			}

			Cells(compute.target).c[i] = state;
			Cells(compute.extra_target).c[i] = extra;
		}
	]]
	)
	-- how far the water at each spot has come, in two layers restarted in turn, so that what is drawn there (the holes
	-- and rags of the foam) rides along with it instead of lying still
	self.drift_step = new_pipeline(
		self,
		"drift",
		[[
		float4 drift_at(int2 p) {
			return Cells(compute.extra_source).c[cell_index(p)];
		}

		float4 drift_from(float2 from) {
			int2 base = int2(floor(from));
			float2 f = from - floor(from);
			return lerp(
				lerp(drift_at(base), drift_at(base + int2(1, 0)), f.x),
				lerp(drift_at(base + int2(0, 1)), drift_at(base + int2(1, 1)), f.x),
				f.y
			);
		}

		// how far a pattern that changes this much along x and along z has been drawn out: its longest over its shortest
		float drawn_out(float2 along_x, float2 along_z) {
			float det = along_x.x * along_z.y - along_z.x * along_x.y;
			float sum = dot(along_x, along_x) + dot(along_z, along_z);
			float root = sqrt(max(sum * sum - 4.0 * det * det, 0.0));
			float big = sqrt(max(0.5 * (sum + root), 1e-4));
			return big / max(sqrt(max(0.5 * (sum - root), 0.0)), 0.05 * big);
		}

		void main() {
			int2 p = int2(thread_id.xy);
			uint i = cell_index(p);
			float4 cell = Cells(compute.source).c[i];
			float2 moved = float2(0.0);

			if (cell.x > 0.005) {
				// the pattern moves as a raft: with the water smoothed over some decimetres, or what is drawn in it is
				// pulled out into threads wherever the flow shears. On the face of a bore it goes with the front
				int reach = max(int(0.36 / CELL + 0.5), 1);
				float3 sum = float3(0.0);

				for (int y = -reach; y <= reach; y++) {
					for (int x = -reach; x <= reach; x++) {
						float4 c = Cells(compute.source).c[cell_index(p + int2(x, y))];

						if (c.x <= 0.005) continue;

						float w = float((reach + 1 - abs(x)) * (reach + 1 - abs(y)));
						sum += float3(get_velocity(c), 1.0) * w;
					}
				}

				float2 velocity = lerp(get_velocity(cell), sum.xy / max(sum.z, 1e-4), 0.8);
				float3 roller = roller_at(p);
				moved = lerp(velocity, roller.yz, roller_follow(roller.x)) * compute.dt;
			}
			float2 from = float2(p) - moved / CELL;
			float4 drift = drift_from(from) + float4(moved, moved);

			// foam is a raft, not ink: where the flow has drawn a layer's pattern out past about two to one, the layer slips
			// over the water towards what is around it, instead of tearing into threads
			if (cell.x > 0.005) {
				float reach = max(0.094 * sqrt(compute.dt * 60.0), CELL);
				float4 beside[4];

				for (int k = 0; k < 4; k++) {
					float2 way = float2(float(k == 0) - float(k == 1), float(k == 2) - float(k == 3)) * reach / CELL;
					bool wet = Cells(compute.source).c[cell_index(int2(floor(float2(p) + way + 0.5)))].x > 0.005;
					beside[k] = wet ? drift_from(from + way) + float4(moved, moved) : drift;
				}

				float4 gx = (beside[0] - beside[1]) / (2.0 * reach);
				float4 gz = (beside[2] - beside[3]) / (2.0 * reach);
				float2 slip = 0.8 * smoothstep(float2(1.6), float2(3.0), float2(
					drawn_out(float2(1.0, 0.0) - gx.xy, float2(0.0, 1.0) - gz.xy),
					drawn_out(float2(1.0, 0.0) - gx.zw, float2(0.0, 1.0) - gz.zw)
				));
				drift += slip.xxyy * (0.25 * (beside[0] + beside[1] + beside[2] + beside[3]) - drift);
			}

			if ((compute.restart & 1) != 0) drift.xy = float2(0.0);
			if ((compute.restart & 2) != 0) drift.zw = float2(0.0);

			Cells(compute.extra_target).c[i] = drift;
		}
	]]
	)
	self.shift_drift = new_pipeline(
		self,
		"shift_drift",
		[[
		void main() {
			int2 p = int2(thread_id.xy);
			float2 world = TO_WORLD((float2(p) + 0.5) * CELL);
			float2 old_side = float2(-compute.old_axis.y, compute.old_axis.x);
			float2 local = float2(dot(world - compute.old_origin, compute.old_axis), dot(world - compute.old_origin, old_side));
			int2 from = int2(floor(local / CELL));
			float4 drift = float4(0.0);

			if (all((from >= int2(0))) && all((from < int2(SIZE)))) drift = Cells(compute.extra_source).c[cell_index(from)];

			// the travel turns with the patch
			float2 side = float2(-compute.axis.y, compute.axis.x);
			float2 a = compute.old_axis * drift.x + old_side * drift.y;
			float2 b = compute.old_axis * drift.z + old_side * drift.w;
			Cells(compute.extra_target).c[cell_index(p)] = float4(dot(a, compute.axis), dot(a, side), dot(b, compute.axis), dot(b, side));
		}
	]]
	)
	self.shift_foam = new_pipeline(
		self,
		"shift_particles",
		[[
		void main() {
			uint id = thread_id.y * ]] .. PARTICLE_SIDE .. [[ + thread_id.x;
			float4 particle = Cells(compute.target).c[id];
			float2 old_side = float2(-compute.old_axis.y, compute.old_axis.x);
			float2 world = compute.old_origin + compute.old_axis * particle.x + old_side * particle.y;
			float2 side = float2(-compute.axis.y, compute.axis.x);
			particle.xy = float2(dot(world - compute.origin, compute.axis), dot(world - compute.origin, side));

			if (any((particle.xy < float2(0.0))) || any((particle.xy > float2(float(SIZE) * CELL)))) particle.z = particle.w;

			Cells(compute.target).c[id] = particle;
		}
	]]
	)
	-- a coarse copy for the cpu: level, velocity in the world, depth, and how hard the water breaks
	self.summarize = new_pipeline(
		self,
		"summarize",
		[[
		void main() {
			int2 g = int2(thread_id.xy);
			int block = SIZE / ]] .. GRID_SIZE .. [[;
			int2 p = g * block + block / 2;
			uint i = cell_index(p);
			float4 c = Cells(compute.source).c[i];
			float2 v = c.x > 0.005 ? get_velocity(c) : float2(0.0);
			float2 side = float2(-compute.axis.y, compute.axis.x);
			float2 world = compute.axis * v.x + side * v.y;
			// the water that physics floats things in is where the drawn water is
			float level = nearshore_level(bed_at(p), c.x, compute.sea_level);
			float breaking = 0.0;

			for (int y = 0; y < block; y++) {
				for (int x = 0; x < block; x++) {
					breaking = max(breaking, Cells(compute.extra_source).c[cell_index(g * block + int2(x, y))].z);
				}
			}

			int at = (g.y * ]] .. GRID_SIZE .. [[ + g.x) * 2;
			Cells(compute.target).c[at] = float4(level - compute.sea_level, world.x, world.y, c.x);
			Cells(compute.target).c[at + 1] = float4(breaking, 0.0, 0.0, 0.0);
		}
	]]
	)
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
			float2 metres = TO_WORLD(float2(p) * CELL);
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

			// an open edge takes in the incoming wave and lets what the beach sends back leave: the incoming Riemann invariant
			// comes from the wave, the outgoing one from the water just inside. edge 0 faces the sea, 1 and 2 are the sides,
			// 3 is the landward one; an edge without waves (marked by a huge height) keeps its own water
			Floats waves = Floats(compute.forcing);
			int2 distance[4] = {int2(p.y, p.x), int2(p.x, p.y), int2(SIZE - 1 - p.x, p.y), int2(SIZE - 1 - p.y, p.x)};
			int2 inward[4] = {int2(0, 1), int2(1, 0), int2(-1, 0), int2(0, -1)};

			for (int edge = 0; edge < 4; edge++) {
				if (distance[edge].x >= EDGE) continue;

				float column = float(distance[edge].y) / float(SIZE - 1) * float(]] .. (
				FORCING_POINTS - 1
			) .. [[);
				int low = min(int(column), ]] .. (
				FORCING_POINTS - 2
			) .. [[);
				int at = (edge * ]] .. FORCING_POINTS .. [[ + low) * 2;
				float eta = waves.f[at];

				if (eta > 1e6 || waves.f[at + 2] > 1e6) continue;

				float t = column - float(low);
				eta = lerp(eta, waves.f[at + 2], t);
				float across = lerp(waves.f[at + 1], waves.f[at + 3], t);
				float depth = max(compute.sea_level - bed, 0.1);
				float2 n = float2(inward[edge]);
				float2 along = float2(abs(n.y), abs(n.x));
				int2 within = p + inward[edge] * (EDGE - distance[edge].x);
				float4 inner = Cells(compute.initial).c[cell_index(within)];
				float outgoing = dot(get_velocity(inner), n) - 2.0 * sqrt(G * inner.x);
				float incoming = 4.0 * sqrt(G * max(depth + eta, 0.0)) - 2.0 * sqrt(G * depth);
				float celerity = max((incoming - outgoing) * 0.25, 0.0);
				h = celerity * celerity / G;
				momentum = along * (h * across) + n * (h * 0.5 * (incoming + outgoing));
				break;
			}

			// inside another patch the rim is drawn to that one's water, the harder the nearer the edge
			float outer = parent_weight(p);

			if (outer > 0.0) {
				float4 water = parent_water(p);
				float pull = outer >= 0.999 ? 1.0 : 1.0 - exp(-compute.dt * 20.0 * outer / (1.0 - outer));
				h = lerp(h, water.x, pull);
				momentum = lerp(momentum, water.yz, pull);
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

		struct Hits_t { uint d[]; }; typealias Hits = Ptr<Hits_t>;

		// cells in half a metre, and in a quarter: what is measured over a way is measured over the same way however fine
		// the cells are
		static const int NEAR = max(int(0.5 / CELL + 0.5), 1);
		static const int SPAN = max(int(0.25 / CELL + 0.5), 1);

		// how hard the water here runs into something that stands in its way, a rock or a quay rising out of it within half a
		// metre, and which way. Sand slopes too gently to count, and water pours over what is under it
		float impact(int2 p, out float2 into) {
			float h = Cells(compute.source).c[cell_index(p)].x;
			float best = 0.0;
			into = float2(0.0);

			if (h < 0.03) return 0.0;

			float bed = bed_at(p);

			for (int k = 0; k < 4; k++) {
				// half a metre on
				int2 d = int2(int(k == 0) - int(k == 1), int(k == 2) - int(k == 3)) * NEAR;
				float wall = bed_at(p + d);
				float blocks = smoothstep(0.12, 0.4, wall - bed) * smoothstep(0.0, 0.12, wall - bed - h);

				if (blocks <= 0.0) continue;

				// how fast it is coming, a little way off: at the wall itself it has already stopped
				float4 coming = Cells(compute.source).c[cell_index(p - d)];
				float4 behind = Cells(compute.source).c[cell_index(p - d * 2)];
				float2 way = float2(d) / float(NEAR);
				float approach = max(dot(get_velocity(coming), way), dot(get_velocity(behind), way));
				float strength = blocks * smoothstep(0.3, 1.5, approach) * smoothstep(0.03, 0.2, coming.x);

				if (strength > best) {
					best = strength;
					into = way * approach;
				}
			}

			return best;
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
				float divergence = (velocity_at(p + int2(SPAN, 0)).x - velocity_at(p - int2(SPAN, 0)).x + velocity_at(p + int2(0, SPAN)).y - velocity_at(p - int2(0, SPAN)).y) / (2.0 * float(SPAN) * CELL);
				// a breaking front is ragged, not a ruled line
				float2 metres = TO_WORLD(float2(p) * CELL);
				float patchy = cell_noise(metres / 3.1 + float2(compute.time * 0.21, 0.0)) * 0.65 + cell_noise(metres / 0.9 - float2(0.0, compute.time * 0.6)) * 0.35;
				// how fast the surface is pushed up: a small bore is as sharp as a big one but takes in far less air
				float rising = smoothstep(0.25, 1.1, -divergence * h);
				float breaking = smoothstep(0.35, 1.5, -divergence) * smoothstep(0.02, 0.1, h) * rising * 3.0 * smoothstep(0.3, 0.75, patchy);
				// a bore takes its air in across the face that turns over, not in the cell or two the jump is held in: there
				// the roller makes the foam, and the flow's own closing only where no face is drawn
				float3 roller = roller_at(p);
				float turning = roller.x * smoothstep(0.005, 0.06, h);
				breaking *= 1.0 - smoothstep(0.0, 0.65, turning);
				foam = min(foam * exp(-compute.dt / 9.0) + breaking * compute.dt * 2.4, 1.0);
				// filled up to what the roller holds within a moment, however long the water keeps pace with it
				foam += max(min(turning, 1.0) * 0.45 - foam, 0.0) * (1.0 - exp(-compute.dt / 0.15));
				// the thin lip of a wave running up the sand is frothy
				float2 v = velocity_at(p);
				float lip = smoothstep(0.004, 0.012, h) * (1.0 - smoothstep(0.03, 0.08, h)) * smoothstep(0.25, 0.8, v.y);
				source = max(max(breaking, lip * 0.35 * patchy), turning * 2.2 * (0.55 + 0.45 * patchy));
				float carried = lerp(
					lerp(extra_at(base).w, extra_at(base + int2(1, 0)).w, f.x),
					lerp(extra_at(base + int2(0, 1)).w, extra_at(base + int2(1, 1)).w, f.x),
					f.y
				);
				turbulence = min(carried * exp(-compute.dt / 5.0) + (breaking + turning * 2.0) * compute.dt * 1.5, 1.0);
			} else {
				foam *= exp(-compute.dt / 9.0);
				turbulence = 0.0;
			}

			// a splash lasts a moment after the blow
			float4 last = Cells(compute.hits).c[i];
			float2 into;
			float struck = impact(p, into);
			float fading = last.x * exp(-compute.dt / 0.3);
			float4 hit = float4(fading, compute.sea_level + bed_at(p) + h, last.zw);

			if (struck >= fading) hit = float4(struck, hit.y, into);

			Cells(compute.hits).c[i] = hit;

			if (hit.x > 0.08) {
				uint at;
				InterlockedAdd(Hits(compute.hit_list).d[0], 1u, at);

				if (at < ]] .. MAX_HITS .. [[u) Hits(compute.hit_list).d[4u + at] = i;

				// and it leaves the water white about it
				foam = min(foam + struck * compute.dt * 0.5, 1.0);
				turbulence = min(turbulence + struck * compute.dt * 0.25, 1.0);
				source = max(source, struck * 0.25);
			}

			// water creeps sideways into the sand beside it, so an edge softens the longer it has been there, and the sand
			// drains and dries at its own pace from place to place
			float around = 0.25 * (extra_at(p + int2(1, 0)).y + extra_at(p - int2(1, 0)).y + extra_at(p + int2(0, 1)).y + extra_at(p - int2(0, 1)).y);
			wet = lerp(wet, around, min(0.004 * compute.dt / (CELL * CELL), 0.5));
			wet *= exp(-compute.dt / (10.0 + 24.0 * cell_noise(TO_WORLD(float2(p) * CELL) / 1.3 + 57.0)));
			// the sea only wets what its waves can reach: higher than that the sand dries quickly, however the wetness got there
			wet *= exp(-compute.dt * 4.0 * smoothstep(compute.reach, compute.reach * 1.5 + 0.3, bed_at(p) - compute.sea_level));
			// the thinnest film only damps the sand, a proper sheet soaks it
			wet = max(wet, smoothstep(0.001, 0.025, h));

			// and so are the foam and the wet sand, which come in from outside with the water
			float outer = parent_weight(p);

			if (outer > 0.0) {
				float4 around_it = parent_extra(p);
				foam = lerp(foam, around_it.x, outer);
				wet = lerp(wet, around_it.y, outer);
				turbulence = lerp(turbulence, around_it.w, outer);
			}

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
		float2 p = TO_WORLD(metres) / size;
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
				// the top of a roller runs over the water that comes back under it, and takes what floats there along
				float3 roller = roller_at(int2(particle.xy / CELL));
				float2 moving = lerp(half_way.yz * drag, roller.yz, roller_follow(roller.x) * (0.75 + 0.25 * cell_hash(int2(int(id), 9))));
				particle.xy += (moving + eddies(particle.xy) * stir) * compute.dt;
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

-- config: size (cells on a side), cell (metres), min_x, min_z (the corner at the sea's side), axis_x, axis_z (the way
-- along the shore, the sea lies at the side the patch starts from), sea_level,
-- get_bed(x, z) the ground height, get_wave(x, z, time) the incoming surface height above sea level and the water's
-- velocity along the edge
-- the incoming sea: long swell for the sets, a wind sea crossing it and short chop. significant height (m), periods (s),
-- spread of directions either side of straight ashore (degrees) and how many waves make each up
local BANDS = {
	{height = 0.34, shortest = 7, longest = 11, spread = 22, count = 14},
	{height = 0.2, shortest = 3.5, longest = 6, spread = 32, count = 18},
	{height = 0.09, shortest = 2, longest = 3, spread = 48, count = 16},
}
local EDGE_DEPTH = 3.6

-- a get_wave for the config, with the heights scaled
function nearshore.NewSwell(scale)
	scale = scale or 1
	local components = {}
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
					amplitude = band.height / 4 * math.sqrt(2 / band.count) * scale,
					omega = omega,
					kx = omega / celerity * math.sin(angle),
					kz = omega / celerity * math.cos(angle),
					sin = math.sin(angle),
					phase = random() * 2 * math.pi,
				}
			)
		end
	end

	local speed = math.sqrt(9.81 / EDGE_DEPTH)
	return function(x, z, time, nx, nz, depth, seaward)
		if seaward == false then return end

		local height, across = 0, 0

		for _, wave in ipairs(components) do
			local eta = wave.amplitude * math.cos(wave.kx * x + wave.kz * z - wave.omega * time + wave.phase)
			height = height + eta
			across = across + eta * speed * wave.sin
		end

		return height, across
	end
end

local function fill_bed(self, buffer)
	local size, cell = self.size, self.cell
	local points = math.floor(size * cell / BED_SPACING) + 2
	local lattice = ffi.new("float[?]", points * points)
	local ax, az = self.axis_x, self.axis_z

	for row = 0, points - 1 do
		for column = 0, points - 1 do
			local u, v = column * BED_SPACING, row * BED_SPACING
			lattice[row * points + column] = self.get_bed(self.min_x + ax * u - az * v, self.min_z + az * u + ax * v)
		end
	end

	local bed = self.bed_values

	for row = 0, size - 1 do
		local v = (row + 0.5) * cell / BED_SPACING
		local iv = math.floor(v)
		local fv = v - iv

		for column = 0, size - 1 do
			local u = (column + 0.5) * cell / BED_SPACING
			local iu = math.floor(u)
			local fu = u - iu
			local i = iv * points + iu
			local low = lattice[i] + (lattice[i + 1] - lattice[i]) * fu
			local high = lattice[i + points] + (lattice[i + points + 1] - lattice[i + points]) * fu
			bed[row * size + column] = low + (high - low) * fv
		end
	end

	buffer:CopyData(bed, size * size * 4)
end

function nearshore.New(config)
	local self = setmetatable(
		{
			size = config.size or 512,
			cell = config.cell or 0.25,
			min_x = config.min_x,
			min_z = config.min_z,
			axis_x = config.axis_x or 1,
			axis_z = config.axis_z or 0,
			sea_level = config.sea_level or 0,
			get_bed = config.get_bed,
			get_wave = config.get_wave,
			-- the patch this one lies in, with the same axis. It has to be stepped first
			parent = config.parent,
			adopt = config.parent ~= nil,
			-- the fastest wave crosses well under a cell in a step
			max_step = config.max_step or 0.04 * (config.cell or 0.25),
			time = config.time or 0,
			forcing_index = 1,
			extra_current = 1,
			params = {},
			needs_clear = true,
			frame = 0,
			waves = ffi.new("float[?]", FORCING_POINTS * 8),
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
	self.drift = {
		device_buffer(count * 16, "nearshore drift a"),
		device_buffer(count * 16, "nearshore drift b"),
	}
	self.drift_current = 1
	self.beds = {}

	for i = 1, BED_RING do
		self.beds[i] = host_buffer(count * 4, "nearshore bed")
	end

	self.bed_index = 1
	self.bed = self.beds[1]
	self.particles = device_buffer(PARTICLE_SIDE * PARTICLE_SIDE * 16, "nearshore foam particles")
	-- what strikes at every cell, then the list: how many, three words of nothing, the cells
	self.hits = device_buffer(count * 16 + (4 + MAX_HITS) * 4, "nearshore hits")
	self.splat = device_buffer(SPLAT_SIZE * SPLAT_SIZE * 4, "nearshore foam density")
	self.forcing = {}

	for i = 1, FORCING_RING do
		self.forcing[i] = host_buffer(FORCING_POINTS * 32, "nearshore forcing")
	end

	self.bed_values = ffi.new("float[?]", count)
	fill_bed(self, self.bed)
	self.grids = {}

	for i = 1, GRID_RING do
		-- cached, the cpu reads all of it every frame
		self.grids[i] = {
			buffer = render.CreateBuffer{
				byte_size = GRID_SIZE * GRID_SIZE * 32,
				buffer_usage = {"storage_buffer", "shader_device_address"},
				memory_property = {"host_visible", "host_coherent", "host_cached"},
				label = "nearshore grid",
			},
		}
	end

	self.grid_index = 1
	self.grid_copy = ffi.new("float[?]", GRID_SIZE * GRID_SIZE * 8)
	create_pipelines(self)
	self.carry = new_pipeline(self, "particles", PARTICLE_GLSL)
	return self
end

-- move or turn the patch, keeping its water and foam. get_bed covers the new square
function META:Reframe(cmd, min_x, min_z, axis_x, axis_z, get_bed)
	local old_bed = self.bed
	self.old_min_x, self.old_min_z = self.min_x, self.min_z
	self.old_axis_x, self.old_axis_z = self.axis_x, self.axis_z
	self.min_x, self.min_z, self.axis_x, self.axis_z = min_x, min_z, axis_x, axis_z
	self.bed_index = self.bed_index % BED_RING + 1
	self.bed = self.beds[self.bed_index]
	self.get_bed = get_bed
	fill_bed(self, self.bed)

	if self.needs_clear then return end

	local p = self.params
	local groups = self.size / GROUP
	p.bed, p.old_bed = self.bed:GetDeviceAddress(), old_bed:GetDeviceAddress()
	p.source = self.state:GetDeviceAddress()
	p.target = self.next_state:GetDeviceAddress()
	p.extra_source = self.extra[self.extra_current]:GetDeviceAddress()
	self.extra_current = 3 - self.extra_current
	p.extra_target = self.extra[self.extra_current]:GetDeviceAddress()
	p.initial, p.forcing, p.dt = 0, 0, 0
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.shift_water:Dispatch(cmd, groups, groups, 1)
	p.extra_source = self.drift[self.drift_current]:GetDeviceAddress()
	self.drift_current = 3 - self.drift_current
	p.extra_target = self.drift[self.drift_current]:GetDeviceAddress()
	self.shift_drift:Dispatch(cmd, groups, groups, 1)
	self.state, self.next_state = self.next_state, self.state
	p.target = self.particles:GetDeviceAddress()
	self.shift_foam:Dispatch(cmd, PARTICLE_SIDE / GROUP, PARTICLE_SIDE / GROUP, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

-- copy the water out for the cpu, and hand back the newest copy the gpu is sure to have finished: GRID_SIZE squared
-- pairs of (level, velocity x, velocity z, depth) and (breaking), with where the patch was then
function META:ReadGrid(cmd)
	self.grid_index = self.grid_index % GRID_RING + 1
	local grid = self.grids[self.grid_index]
	local ready = grid.min_x and
		{
			data = ffi.cast("float *", grid.buffer:Map()),
			min_x = grid.min_x,
			min_z = grid.min_z,
			axis_x = grid.axis_x,
			axis_z = grid.axis_z,
			extent = self.size * self.cell,
		}

	-- the oldest copy is read before it is overwritten
	if ready then
		ffi.copy(self.grid_copy, ready.data, GRID_SIZE * GRID_SIZE * 32)
		ready.data = self.grid_copy
	end

	local p = self.params
	p.bed = self.bed:GetDeviceAddress()
	p.source = self.state:GetDeviceAddress()
	p.extra_source = self.extra[self.extra_current]:GetDeviceAddress()
	p.target = grid.buffer:GetDeviceAddress()
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.summarize:Dispatch(cmd, GRID_SIZE / GROUP, GRID_SIZE / GROUP, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	grid.min_x, grid.min_z, grid.axis_x, grid.axis_z = self.min_x, self.min_z, self.axis_x, self.axis_z
	return ready or nil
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

function META:GetDriftBuffer()
	return self.drift[self.drift_current]
end

-- how much the first layer of travel counts now, the second has the rest
function META:GetDriftWeight()
	return 1 - math.abs(2 * ((self.time / nearshore.DRIFT_PERIOD) % 1) - 1)
end

-- per cell: how hard the water is striking something, the water's height, and which way it was going (in the patch) with
-- its speed. After those, the list of cells where it is: their number, three words of nothing, then the cells
function META:GetHitBuffer()
	return self.hits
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
		cmd:FillBuffer(self.hits, 0, self.hits:GetSize(), 0)

		for _, buffer in ipairs(self.drift) do
			cmd:FillBuffer(buffer, 0, buffer:GetSize(), 0)
		end

		self.needs_clear = false
	end

	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.time = self.time + dt
	self.forcing_index = self.forcing_index % FORCING_RING + 1
	local forcing = self.forcing[self.forcing_index]
	local waves = self.waves
	local size = self.size
	local extent = size * self.cell
	local ax, az = self.axis_x, self.axis_z

	for edge = 0, 3 do
		-- the way into the patch and the way along the edge, in its own frame
		local nu, nv = INWARD[edge + 1][1], INWARD[edge + 1][2]
		local nx, nz = ax * nu - az * nv, az * nu + ax * nv
		local tx, tz = ax * math.abs(nv) - az * math.abs(nu), az * math.abs(nv) + ax * math.abs(nu)

		for i = 0, FORCING_POINTS - 1 do
			local along = i / (FORCING_POINTS - 1) * extent
			local u = nv ~= 0 and along or (nu > 0 and 0 or extent)
			local v = nu ~= 0 and along or (nv > 0 and 0 or extent)
			local cell_u = math.clamp(math.floor(u / self.cell), 0, size - 1)
			local cell_v = math.clamp(math.floor(v / self.cell), 0, size - 1)
			local depth = self.sea_level - self.bed_values[cell_v * size + cell_u]
			local eta, vx, vz = self.get_wave(
				self.min_x + ax * u - az * v,
				self.min_z + az * u + ax * v,
				self.time,
				nx,
				nz,
				depth,
				edge == 0
			)
			local at = (edge * FORCING_POINTS + i) * 2

			if eta then
				waves[at], waves[at + 1] = eta, (vx or 0) * tx + (vz or 0) * tz
			else
				waves[at], waves[at + 1] = NO_WAVE, 0
			end
		end
	end

	do
		-- how high the sea can wet the land follows how high its waves are: the power of the ones coming in, slowly averaged
		local power, count = 0, 0

		for i = 0, FORCING_POINTS - 1 do
			local eta = waves[i * 2]

			if eta ~= NO_WAVE then power, count = power + eta * eta, count + 1 end
		end

		if count > 0 then
			power = power / count
			self.wave_power = self.wave_power and
				(
					self.wave_power + (
						power - self.wave_power
					) * (
						1 - math.exp(-dt / 30)
					)
				)
				or
				power
			-- about twice the wave height, and a little for the swash itself
			self.reach = 0.15 + 8 * math.sqrt(self.wave_power)
		end
	end

	forcing:CopyData(waves, FORCING_POINTS * 32)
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
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "transfer", memoryBarrier = true}
	cmd:FillBuffer(self.hits, self.size * self.size * 16, 16, 0)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.foam:Dispatch(cmd, groups, groups, 1)
	local foam_target = p.extra_target
	local period = nearshore.DRIFT_PERIOD
	p.restart = 0

	if math.floor(self.time / period) ~= math.floor((self.time - dt) / period) then
		p.restart = 1
	end

	if
		math.floor(self.time / period + 0.5) ~= math.floor((self.time - dt) / period + 0.5)
	then
		p.restart = p.restart + 2
	end

	p.extra_source = self.drift[self.drift_current]:GetDeviceAddress()
	self.drift_current = 3 - self.drift_current
	p.extra_target = self.drift[self.drift_current]:GetDeviceAddress()
	self.drift_step:Dispatch(cmd, groups, groups, 1)
	p.extra_target = foam_target
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	cmd:FillBuffer(self.splat, 0, self.splat:GetSize(), 0)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	self.frame = self.frame + 1
	p.target = self.particles:GetDeviceAddress()
	p.extra_source = p.extra_target
	self.carry:Dispatch(cmd, PARTICLE_SIDE / GROUP, PARTICLE_SIDE / GROUP, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	self.adopt = false
end

return nearshore
