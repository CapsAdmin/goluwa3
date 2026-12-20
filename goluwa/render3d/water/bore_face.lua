-- the faces of bores. The simulation holds a broken wave as a step a cell or two wide, a wall of glass: here the steep
-- drops of the water are found per block of cells, the fronts among them picked out with how fast they run and how hard
-- they break, each carried back over the width its face should have, and the drawn surface redistributes the jump over
-- that face, with the roller that tumbles down it. Nothing of it goes back into the simulation, which never reads the
-- drawn surface. After the surf of local_stuff/swash (src/sim/surf.wgsl)
--
-- What it leaves for whoever draws or throws things off a breaker:
--   the surface texture   height above sea level, slope, depth: the drawn water
--   the face texture      per cell: how hard the face is turning over, how fast the front runs (m/s)
--   the roller texture    per block: the front's velocity and strength, each times the cover in w
--   the cells buffer      per cell: how hard the face is turning over, the front's velocity along the shore and
--                         towards it (m/s). The simulation sheds its foam from it (nearshore.lua)
--   the list              the blocks with a roller turning in them, in the world, for whatever throws water off one:
--                         see bore_face.GetList
--   what is heard         how much water breaks, runs over the sand and fizzes in each of eight directions round an ear:
--                         see bore_face.GetHeard
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local ffi = require("ffi")
local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local bore_face = {}
pvars.StartGroup("Environment", "Water", {store = false, prefix = "water_"})
local amount = pvars.Setup2{
	key = "r_water_bore_faces",
	default = 1,
	help = "how much of the face of a broken wave is redrawn from the step the simulation holds it as (0 leaves the step)",
}
pvars.EndGroup()
-- metres a block of the front map is across, about: fronts are found and followed per block
local BLOCK_METRES = 0.5
-- blocks a side of a tile, which says whether there is any front in it at all
local TILE = 8
-- the widest face, metres
local REACH = 3.0
-- the most blocks with a roller in them that are listed: 0.5 m each, some kilometres of breaking front
local LISTED = 16384
bore_face.LISTED = LISTED
-- uints of the list's head, and of each block listed after it
local LIST_HEAD, LIST_ENTRY = 48, 12
bore_face.LIST_HEAD, bore_face.LIST_ENTRY = LIST_HEAD, LIST_ENTRY
local list
-- what is heard of the surf: summed on the gpu, then copied to where the cpu reads it
local HEARD = 40
local heard_sum, heard_out
-- what is being drawn: the patch's own textures and buffers (see bore_face.New), the simulation, and the frame's numbers
local input = {}
local pipelines

local function make(width, format)
	return Texture.New{
		width = width,
		height = width,
		format = format,
		image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

-- patches drawn in the same frame each bind their own textures to the pipelines they share, so each has descriptor sets
-- of its own: a few of them at most
local slots = 0

local function next_slot()
	slots = slots % 4 + 1
	return slots
end

local function buffer(bytes, label)
	return render.CreateBuffer{
		byte_size = bytes,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = label,
	}
end

local COMMON = [[
	struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
	struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;
	struct Uints_t { uint d[]; }; typealias Uints = Ptr<Uints_t>;

	static const float G = 9.81;
	static const int TILE = ]] .. TILE .. [[;
	static const float REACH = ]] .. REACH .. [[;
	// water shallower than this neither stands as a front nor is one
	static const float FRONT_WET = 0.02;
	// only drops at least this steep count: swell and the rings about a thrown thing stay far below
	// a bore held in coarse cells is a ramp a few of them wide, in fine ones a step: what counts as steep follows
	#define COARSE saturate(compute.cell * 8.0 - 1.0)
	#define FRONT_SLOPE lerp(0.2, 0.1, COARSE)
	// most taps along a face
	static const int FRONT_TAPS = 20;

	int cell_index(int2 p) {
		p = clamp(p, int2(0), int2(compute.size - 1));
		return p.y * compute.size + p.x;
	}

	int block_index(int2 b) {
		b = clamp(b, int2(0), int2(compute.blocks - 1));
		return b.y * compute.blocks + b.x;
	}

	// a cell as the fronts see it: its level above the sea (the ground's where it is dry) and its depth
	float2 front_cell(int2 p) {
		float4 base = Cells(compute.base).c[cell_index(p)];
		return float2(base.z, base.y);
	}

	// the same between the cells, at a place counted in cells from the patch's corner
	float2 front_at(float2 g) {
		g -= 0.5;
		int2 at = int2(floor(g));
		float2 f = g - floor(g);
		return lerp(
			lerp(front_cell(at), front_cell(at + int2(1, 0)), f.x),
			lerp(front_cell(at + int2(0, 1)), front_cell(at + int2(1, 1)), f.x),
			f.y
		);
	}

	// how wide the face of a front of this height is: a short lip in the swash, and over water the roller spreads to a
	// mean slope of some twenty degrees
	float front_width(float height, float strength) {
		return clamp(lerp(1.5, 2.7, strength) * height + 0.05, 2.5 * compute.cell, REACH);
	}

	bool any_front_near(int2 b) {
		int2 tile = b / TILE;
		int side = (compute.blocks + TILE - 1) / TILE;

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				int2 t = tile + int2(x, y);

				if (any((t < int2(0))) || any((t >= int2(side)))) continue;
				if (Uints(compute.flags).d[t.y * side + t.x] != 0u) return true;
			}
		}

		return false;
	}

	// smooth to the second derivative, in four taps
	float4 smooth_sample(int tex, float2 uv) {
		float2 size = float2(compute.blocks);
		float2 p = uv * size - 0.5;
		float2 i = floor(p);
		float2 f = p - i;
		float2 f2 = f * f;
		float2 f3 = f2 * f;
		float2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
		float2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
		float2 w3 = f3 / 6.0;
		float2 w2 = 1.0 - w0 - w1 - w3;
		float2 g0 = w0 + w1;
		float2 g1 = w2 + w3;
		float2 a = (i - 0.5 + w1 / g0) / size;
		float2 c = (i + 1.5 + w3 / g1) / size;
		return (TEXTURE(tex).SampleLevel(float2(a.x, a.y), 0.0) * g0.x + TEXTURE(tex).SampleLevel(float2(c.x, a.y), 0.0) * g1.x) * g0.y
			+ (TEXTURE(tex).SampleLevel(float2(a.x, c.y), 0.0) * g0.x + TEXTURE(tex).SampleLevel(float2(c.x, c.y), 0.0) * g1.x) * g1.y;
	}
]]
local FIELDS = {
	{"state", "uint64_t"},
	{"bed", "uint64_t"},
	{"base", "uint64_t"},
	{"raw", "uint64_t"},
	{"found", "uint64_t"},
	{"flags", "uint64_t"},
	{"cells", "uint64_t"},
	{"size", "int"},
	{"blocks", "int"},
	{"block", "int"},
	{"reset", "int"},
	{"cell", "float"},
	{"sea_level", "float"},
	{"dt", "float"},
	{"time", "float"},
	{"amount", "float"},
	{"zone_before", "int"},
	{"roller_before", "int"},
	{"zone_now", "int"},
	{"roller_now", "int"},
	-- for the list: the buffer, the patch's corner and its axis along the shore in the world, what lifts a level above
	-- the sea into the world, the drawn surface, and which blocks are listed: all (0), those well inside a square (1) or
	-- those not (2), the square being corner, width and how far in "well inside" is
	{"list", "uint64_t"},
	{"frame", "vec4"},
	{"lift", "float"},
	{"surface_tex", "int"},
	{"listed", "int"},
	{"square", "vec4"},
	-- which of the list's two patches this is, and whether the list starts over with it
	{"list_patch", "int"},
	{"list_begin", "int"},
	-- for what is heard: the foam as it is drawn, the ear in the world (x, z), where it is summed and where the sums go
	-- for the cpu
	{"foam_tex", "int"},
	{"ear", "vec2"},
	{"heard_sum", "uint64_t"},
	{"heard_out", "uint64_t"},
}

local function write(self, block)
	local sim, patch = input.sim, input.patch
	block.state = sim:GetStateBuffer():GetDeviceAddress()
	block.bed = sim:GetBedBuffer():GetDeviceAddress()
	block.base = input.base:GetDeviceAddress()
	block.raw = patch.raw:GetDeviceAddress()
	block.found = patch.found:GetDeviceAddress()
	block.flags = patch.flags:GetDeviceAddress()
	block.cells = patch.buffer:GetDeviceAddress()
	block.size, block.blocks, block.block = patch.size, patch.blocks, patch.block_cells
	block.reset = input.reset and 1 or 0
	block.cell, block.sea_level = patch.cell, sim.sea_level
	block.dt, block.time = input.dt, sim.time % 1000
	block.amount = input.amount
	block.zone_before = self:GetTextureIndex(patch.zone[3 - patch.current])
	block.roller_before = self:GetTextureIndex(patch.rollers[3 - patch.current])
	block.zone_now = self:GetTextureIndex(patch.zone[patch.current])
	block.roller_now = self:GetTextureIndex(patch.rollers[patch.current])
	block.list = list and list:GetDeviceAddress() or 0
	block.frame[0], block.frame[1], block.frame[2], block.frame[3] = sim.min_x, sim.min_z, sim.axis_x, sim.axis_z
	block.lift = render3d.GetOceanLevel()
	block.surface_tex = input.surface and self:GetTextureIndex(input.surface) or -1
	local listing = input.listing
	block.listed = listing and listing.mode or 0
	block.list_patch = listing and listing.patch or 0
	block.list_begin = listing and listing.begin and 1 or 0
	local ear = listing and listing.ear

	if ear then
		block.foam_tex = self:GetTextureIndex(listing.foam)
		block.ear[0], block.ear[1] = ear[1], ear[2]
		block.heard_sum = heard_sum:GetDeviceAddress()
		block.heard_out = heard_out:GetDeviceAddress()
	end

	local square = listing and listing.square

	if square then
		block.square[0], block.square[1], block.square[2], block.square[3] = square[1], square[2], square[3], square[4]
	end
end

local function new_pipeline(name, images, body)
	local block = {Write = write}

	for i, field in ipairs(FIELDS) do
		block[i] = field
	end

	return EasyPipelineCompute.New{
		Name = "bore_" .. name,
		LocalSize = {x = 8, y = 8, z = 1},
		StorageImages = images,
		Block = block,
		Shader = COMMON .. body,
	}
end

local function create()
	pipelines = {}
	-- per block: the highest and the lowest level its steep drops of water have, the steepest of them, and the angle of the
	-- way down
	pipelines.blocks = new_pipeline(
		"blocks",
		nil,
		[[
		// two cells side by side along an axis. Only a steep drop from water counts: sand rising out of still water is no front
		void pair(inout float high, inout float low, inout float steep, inout float2 dir, float2 a, float2 b, float2 axis) {
			float d = b.x - a.x;
			float2 top = d > 0.0 ? b : a;

			if (top.y < FRONT_WET || abs(d) < FRONT_SLOPE * compute.cell) return;

			high = max(high, top.x);
			low = min(low, min(a.x, b.x));
			steep = max(steep, abs(d) / compute.cell);
			dir += axis * d * abs(d);
		}

		void main() {
			int2 b = int2(thread_id.xy);

			if (any((b >= int2(compute.blocks)))) return;

			float high = -1e4;
			float low = 1e4;
			float steep = 0.0;
			float2 dir = float2(0.0);

			for (int y = 0; y < compute.block; y++) {
				for (int x = 0; x < compute.block; x++) {
					int2 p = b * compute.block + int2(x, y);

					if (any((p >= int2(compute.size)))) continue;

					float2 c = front_cell(p);

					if (p.x < compute.size - 1) pair(high, low, steep, dir, c, front_cell(p + int2(1, 0)), float2(1.0, 0.0));
					if (p.y < compute.size - 1) pair(high, low, steep, dir, c, front_cell(p + int2(0, 1)), float2(0.0, 1.0));
				}
			}

			float4 result = float4(-1e4, 1e4, 0.0, 0.0);

			if (steep > 0.0) result = float4(high, low, steep, dot(dir, dir) > 0.0 ? atan2(-dir.y, -dir.x) : 0.0);

			Cells(compute.raw).c[block_index(b)] = result;
		}
	]]
	)
	-- per block, two cells: (height of the front, the way it runs, how fast), (how hard it breaks)
	pipelines.fronts = new_pipeline(
		"fronts",
		nil,
		[[
		// depth, velocity and level of the water at a place counted in cells
		void water_at(float2 g, out float depth, out float2 velocity, out float level) {
			g -= 0.5;
			int2 at = int2(floor(g));
			float2 f = g - floor(g);
			depth = 0.0;
			level = 0.0;
			velocity = float2(0.0);
			float wet = 0.0;

			for (int y = 0; y < 2; y++) {
				for (int x = 0; x < 2; x++) {
					int i = cell_index(at + int2(x, y));
					float4 c = Cells(compute.state).c[i];
					float w = (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);
					depth += c.x * w;
					level += (Floats(compute.bed).f[i] + c.x) * w;

					if (c.x > FRONT_WET) {
						velocity += c.yz / c.x * w;
						wet += w;
					}
				}
			}

			velocity /= max(wet, 1e-4);
		}

		// the water to either side of the jump, out of the cells the simulation smears it over: how fast the jump runs
		// (its speed against the high water, and that water's own) and how hard it breaks. Only water that closes on
		// water over a wet bed keeps a roller turning: none on a bank, a step that draws back or the edge running up the
		// sand
		float2 motion(int2 b, float2 dir, float height) {
			float2 centre = (float2(b) + 0.5) * float(compute.block);
			float2 offset = dir * float(compute.block + 1);
			float high_depth, low_depth, high_level, low_level;
			float2 high_velocity, low_velocity;
			water_at(centre - offset, high_depth, high_velocity, high_level);
			water_at(centre + offset, low_depth, low_velocity, low_level);
			float jump = min(height, max(high_level - low_level, 0.0));
			float h = max(high_depth, 0.01);
			float ahead = max(h - jump, 0.0);
			float speed = dot(high_velocity, dir) + sqrt(0.5 * G * ahead * (h + ahead) / h);
			// a shallow but fast backwash still feeds the collision: its velocity head counts, as far as the water left
			// over the bed can supply it
			float backwash = max(-dot(low_velocity, dir), 0.0);
			float feed = low_depth + min(2.0 * low_depth, backwash * backwash / (2.0 * G));
			float strength = smoothstep(0.05, 0.20, jump) * smoothstep(0.01, 0.07, feed) * smoothstep(0.12, 0.55, dot(high_velocity - low_velocity, dir)) * smoothstep(0.15, 0.7, speed);
			return float2(clamp(speed, 0.0, 8.0), strength);
		}

		float4 raw_at(int2 b) {
			if (any((b < int2(0))) || any((b >= int2(compute.blocks)))) return float4(-1e4, 1e4, 0.0, 0.0);

			return Cells(compute.raw).c[block_index(b)];
		}

		void main() {
			int2 b = int2(thread_id.xy);

			if (any((b >= int2(compute.blocks)))) return;

			// a front lies in a block where the water is steep. Its height is the drop from the block or the one behind it
			// to the block or the one ahead, so that a step across a border is measured whole
			float4 c = raw_at(b);
			float2 dir = float2(cos(c.w), sin(c.w));
			int2 toward = int2(round(dir * 1.2));
			float4 behind = raw_at(b - toward);
			float4 ahead = raw_at(b + toward);
			float height = smoothstep(lerp(0.35, 0.2, COARSE), lerp(0.9, 0.5, COARSE), c.z) * max(max(c.x, behind.x) - min(c.y, ahead.y) - 0.015, 0.0);
			float2 moving = float2(0.0);

			if (height > 0.05) moving = motion(b, dir, height);

			int i = block_index(b) * 2;
			Cells(compute.found).c[i] = float4(height, dir, moving.x);
			Cells(compute.found).c[i + 1] = float4(moving.y, 0.0, 0.0, 0.0);

			if (height > 0.004) {
				int2 tile = b / TILE;
				int side = (compute.blocks + TILE - 1) / TILE;
				atomic_or(Uints(compute.flags).d[tile.y * side + tile.x], 1u);
			}
		}
	]]
	)
	-- every front carried back over the width of its face and a little forward: the zone, (height, the way it runs) times
	-- the weight in w, and the roller, (velocity, strength) times the cover in w. Both times the weight so that reading
	-- between blocks and frames stays unbiased
	pipelines.spread = new_pipeline(
		"spread",
		{
			{Name = "out_zone", Format = "rgba16f"},
			{Name = "out_roller", Format = "rgba16f"},
		},
		[[
		void main() {
			int2 b = int2(thread_id.xy);

			if (any((b >= int2(compute.blocks)))) return;

			float2 uv = (float2(b) + 0.5) / float(compute.blocks);
			float fresh = compute.reset != 0 ? 1.0 : 1.0 - exp(-compute.dt / 0.048);

			if (!any_front_near(b)) {
				float4 before = float4(0.0);

				if (compute.reset == 0) before = TEXTURE(compute.zone_before).SampleLevel(uv, 0.0);

				out_zone[b] = before * (1.0 - fresh);
				out_roller[b] = float4(0.0);
				return;
			}

			float span = compute.cell * float(compute.block);
			int reach = min(int(ceil(REACH / span + 1.75)), TILE);
			float coverage = 0.0;
			float4 sum = float4(0.0);
			float3 moving = float3(0.0);

			for (int y = -reach; y <= reach; y++) {
				for (int x = -reach; x <= reach; x++) {
					int2 q = b + int2(x, y);

					if (any((q < int2(0))) || any((q >= int2(compute.blocks)))) continue;

					int j = block_index(q) * 2;
					float4 f = Cells(compute.found).c[j];

					if (f.x < 0.004) continue;

					// from the front's block to this one: behind it as far as its face is wide, ahead only to the next
					// block, so that the toe itself lies well inside
					float2 r = -float2(float(x), float(y)) * span;
					float strength = Cells(compute.found).c[j + 1].x;
					float width = front_width(f.x, strength);
					float w = (1.0 - smoothstep(width + 0.75 * span, width + 1.75 * span, length(r)))
						* (1.0 - smoothstep(0.75 * span, 1.75 * span, dot(r, f.yz)));
					// strong drops close by count for more, without one tall block setting the height and the way of a
					// whole stretch of crest and then losing it to another within a frame
					float weight = w * f.x * f.x / (1.0 + dot(r, r) / (span * span));
					coverage = max(coverage, w);
					sum += float4(f.xyz, 1.0) * weight;
					moving += float3(f.yz * f.w, strength) * weight;
				}
			}

			float inverse = 1.0 / max(sum.w, 1e-8);
			float3 next = moving * inverse;
			float4 before = float4(0.0);
			float4 prior = float4(0.0);

			// what was here goes along with the bore, even against the backwash. The shape needs only a few frames of
			// memory, the air a roller takes in builds and drains over a part of a turn
			if (compute.reset == 0) {
				float2 from = uv - next.xy * next.z * (compute.dt / span) / float(compute.blocks);
				before = TEXTURE(compute.zone_before).SampleLevel(from, 0.0);
				prior = TEXTURE(compute.roller_before).SampleLevel(from, 0.0);
			}

			float charge = compute.reset != 0 ? 1.0 : 1.0 - exp(-compute.dt / 0.12);
			out_zone[b] = lerp(before, sum * (coverage * inverse), fresh);
			out_roller[b] = lerp(prior, float4(next, 1.0) * coverage, charge);
		}
	]]
	)
	-- the list's head: how many blocks follow, and for each of its two patches where it lies and where the level of its
	-- drawn water is kept, for whoever wants to know when something lands
	pipelines.list_head = new_pipeline(
		"list_head",
		nil,
		[[
		void main() {
			if (any((thread_id.xy != uint2(0u)))) return;

			Uints head = Uints(compute.list);

			if (compute.list_begin != 0) {
				head.d[0] = 0u;
				head.d[16] = 0u;
				head.d[32] = 0u;
			}

			uint at = 16u + uint(compute.list_patch) * 16u;
			head.d[at] = uint(compute.size);
			head.d[at + 1u] = uint(compute.base & 0xffffffffUL);
			head.d[at + 2u] = uint(compute.base >> 32);
			head.d[at + 3u] = asuint(compute.frame.x);
			head.d[at + 4u] = asuint(compute.frame.y);
			head.d[at + 5u] = asuint(compute.frame.z);
			head.d[at + 6u] = asuint(compute.frame.w);
			head.d[at + 7u] = asuint(compute.lift);
			head.d[at + 8u] = asuint(compute.cell);
			head.d[at + 9u] = asuint(compute.listed == 1 ? compute.square.w : 0.0);
		}
	]]
	)
	-- what is heard starts over
	pipelines.heard_clear = new_pipeline(
		"heard_clear",
		nil,
		[[
		void main() {
			if (any((thread_id.xy != uint2(0u)))) return;

			for (uint i = 0u; i < ]] .. HEARD .. [[u; i++) Uints(compute.heard_sum).d[i] = i == 32u ? 0xffffffffu : 0u;
		}
	]]
	)
	-- every cell of water adds what it does to the two of eight directions it lies between, seen from the ear: breaking
	-- by how hard a roller turns in how much water how fast, running over the sand where a thin sheet is fast, fizzing by
	-- its foam, each less the further off; with the breaking the distance it is at. After the sensor of
	-- local_stuff/swash (src/sim/surfsense.wgsl)
	pipelines.heard = new_pipeline(
		"heard",
		nil,
		[[
		static const float ONE = 1048576.0;

		void add(uint slot, float v) {
			uint q = uint(clamp(v, 0.0, 1024.0) * ONE);
			uint was;

			if (q > 0u) InterlockedAdd(Uints(compute.heard_sum).d[slot], q, was);
		}

		void main() {
			int2 p = int2(thread_id.xy);

			if (any((p >= int2(compute.size)))) return;

			int i = cell_index(p);
			float4 s = Cells(compute.state).c[i];

			if (s.x < 0.001) return;

			float2 local = (float2(p) + 0.5) * compute.cell;
			float2 axis = compute.frame.zw;
			float2 d = compute.frame.xy + axis * local.x + float2(-axis.y, axis.x) * local.y - compute.ear;
			float r = length(d);

			// how near the water comes to the ear, in millimetres
			if (s.x > 0.02) {
				uint was;
				InterlockedMin(Uints(compute.heard_sum).d[32], uint(min(r, 4000.0) * 1000.0), was);
			}

			float area = compute.cell * compute.cell;
			float speed = min(length(s.yz) / max(s.x, 0.02), 12.0);
			float roller = saturate(Cells(compute.cells).c[i].x);
			float foam = TEXTURE(compute.foam_tex).SampleLevel(local / (compute.cell * float(compute.size)), 0.0).x;
			float breaking = roller * min(s.x, 0.6) * (0.35 + speed) * area / (1.0 + r * r / 20.0);
			float rush = smoothstep(0.25, 1.3, speed) * (1.0 - smoothstep(0.015, 0.12, s.x)) * area / (1.0 + r * r / 12.0);
			float fizz = min(foam, 1.5) * area / (1.0 + r * r / 8.0);
			float a = (atan2(d.y, d.x) / 6.2831853 + 1.0) * 8.0;
			float k = floor(a);
			float w = a - k;

			for (uint j = 0u; j < 2u; j++) {
				uint sector = (uint(k) + j) % 8u;
				float g = j == 1u ? w : 1.0 - w;
				add(sector * 4u, breaking * g);
				add(sector * 4u + 1u, rush * g);
				add(sector * 4u + 2u, fizz * g);
				add(sector * 4u + 3u, breaking * g * min(r, 60.0) / 16.0);
			}
		}
	]]
	)
	-- the sums go to where the cpu reads them, whole
	pipelines.heard_publish = new_pipeline(
		"heard_publish",
		nil,
		[[
		void main() {
			if (any((thread_id.xy != uint2(0u)))) return;

			for (uint i = 0u; i < ]] .. HEARD .. [[u; i++) Uints(compute.heard_out).d[i] = Uints(compute.heard_sum).d[i];

			// the way to the shore from the sea, for which side the open sea is on
			Uints(compute.heard_out).d[33] = asuint(-compute.frame.w);
			Uints(compute.heard_out).d[34] = asuint(compute.frame.z);
		}
	]]
	)
	-- every block a roller turns in is added to the list: where its middle is in the world and the water's level there,
	-- how high the jump is, the way the front runs and how fast, how hard it breaks, and the level a quarter of a metre
	-- behind and ahead of the middle with the depth
	pipelines.gather = new_pipeline(
		"gather",
		nil,
		[[
		float4 drawn_at(float2 local) {
			return TEXTURE(compute.surface_tex).SampleLevel(local / (compute.cell * float(compute.size)), 0.0);
		}

		void main() {
			int2 b = int2(thread_id.xy);

			if (any((b >= int2(compute.blocks)))) return;

			int j = block_index(b) * 2;
			float4 f = Cells(compute.found).c[j];
			float strength = Cells(compute.found).c[j + 1].x;

			if (f.x < 0.035 || strength < 0.05) return;

			float span = compute.cell * float(compute.block);
			float2 local = (float2(b) + 0.5) * span;
			float2 axis = compute.frame.zw;
			float2 side = float2(-axis.y, axis.x);
			float2 place = compute.frame.xy + axis * local.x + side * local.y;

			if (compute.listed != 0) {
				float2 rel = place - compute.square.xy;
				float2 m = float2(dot(rel, axis), dot(rel, side));
				bool inside = min(min(m.x, m.y), min(compute.square.z - m.x, compute.square.z - m.y)) > compute.square.w;

				if (inside != (compute.listed == 1)) return;
			}

			uint at;
			InterlockedAdd(Uints(compute.list).d[0], 1u, at);

			if (at >= ]] .. LISTED .. [[u) return;

			float4 middle = drawn_at(local);
			float4 behind = drawn_at(local - f.yz * 0.25);
			float4 ahead = drawn_at(local + f.yz * 0.25);
			float2 way = axis * f.y + side * f.z;
			uint e = ]] .. LIST_HEAD .. [[u + at * ]] .. LIST_ENTRY .. [[u;
			Uints out_list = Uints(compute.list);
			out_list.d[e] = asuint(place.x);
			out_list.d[e + 1u] = asuint(place.y);
			out_list.d[e + 2u] = asuint(middle.x + compute.lift);
			out_list.d[e + 3u] = asuint(f.x);
			out_list.d[e + 4u] = asuint(way.x);
			out_list.d[e + 5u] = asuint(way.y);
			out_list.d[e + 6u] = asuint(f.w);
			out_list.d[e + 7u] = asuint(strength);
			out_list.d[e + 8u] = asuint(behind.x + compute.lift);
			out_list.d[e + 9u] = asuint(ahead.x + compute.lift);
			out_list.d[e + 10u] = asuint(max(middle.w, behind.w));
			out_list.d[e + 11u] = asuint(span);
		}
	]]
	)
	-- the drawn surface with its faces and its slopes, and what the faces are doing
	pipelines.faces = new_pipeline(
		"faces",
		{
			{Name = "out_surface", Format = "rgba32f"},
			{Name = "out_face", Format = "rgba16f"},
		},
		[[
		float hash(float2 p) {
			int2 i = int2(floor(p));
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

		// the eddies the cells cannot hold, going along with the front: two layers out of step, each starting over on a
		// new piece of the pattern before it has been drawn out. Between -1 and 1
		float eddy(float2 p, float2 velocity, float time, float scale, float period) {
			float sum = 0.0;

			for (int i = 0; i < 2; i++) {
				float cycle = time / period + 0.5 * float(i);
				float epoch = floor(cycle);
				float phase = cycle - epoch;
				float2 q = (p - velocity * (phase - 0.5) * period) * scale;
				q += float2(hash(float2(epoch, 11.0 + float(i))), hash(float2(epoch, 23.0 + float(i)))) * 289.0;
				sum += (1.0 - abs(2.0 * phase - 1.0)) * (noise(q) * 2.0 - 1.0);
			}

			return sum;
		}

		// share of the height reached at a part of the way up the face from its toe: a short hollow foot, steepest a
		// quarter of the way up, then rounding off into the crest
		float profile(float t) {
			float s = saturate(t);
			return s * s * (10.0 + s * (-20.0 + s * (15.0 - 4.0 * s)));
		}

		// one cell of the drawn surface: its level above the sea, its depth, how hard the face turns over there and how
		// fast the front runs. The share of a stretch along the way the front runs that is still high water gives the
		// height on the face, and the roller spills some of that water forward
		float4 face(int2 p, out float2 run) {
			run = float2(0.0);
			float4 base = Cells(compute.base).c[cell_index(p)];
			float4 still = float4(base.x, base.y, 0.0, 0.0);

			if (base.y < 0.005 || compute.amount <= 0.0) return still;

			float2 uv = (float2(p) + 0.5) / float(compute.size);
			float4 zn = smooth_sample(compute.zone_now, uv);

			if (zn.w < 0.01) return still;

			float height = zn.x / zn.w;
			float2 facing = zn.yz / zn.w;
			// where fronts running different ways meet, the way is unsure: the surface is left alone
			float sure = smoothstep(0.35, 0.7, length(facing)) * smoothstep(0.004, 0.02, height);
			float2 dir = facing / max(length(facing), 1e-6);
			float4 rolling = smooth_sample(compute.roller_now, uv);
			run = rolling.xy / max(rolling.w, 0.01);
			float strength = rolling.z * sure * smoothstep(0.005, 0.06, base.y);
			float width = front_width(height, strength);
			// the aerated front reaches past the simulation's jump into the water it runs at
			float lead = width * 0.16 * strength;
			// taps a fixed way apart, the last over what is left of the width: a face that grows a little gets a little
			// more, never a whole tap at once
			float gap = max(1.2 * compute.cell, width / float(FRONT_TAPS));
			int taps = min(int(ceil(width / gap)), FRONT_TAPS);
			float2 own = float2(base.z, base.y);
			float2 sum = float2(0.0);
			float body = 0.0;
			float overturn = 0.0;
			float done = 0.0;
			float2 held = own;

			for (int k = 0; k < taps; k++) {
				float near = float(k) * gap;
				float far = min(near + gap, width);
				float distance = 0.5 * (near + far) - lead;
				float2 next = front_at(float2(p) + 0.5 + dir * (distance / compute.cell));
				// each drop carries a roller, fullest a third of the way up the face, whose leading slope takes in air first
				float t = near / width;
				float bell = (held.x - next.x) * (6.75 * t * (1.0 - t) * (1.0 - t));
				body += bell;
				overturn += bell * 1.4 * (1.0 - t);
				held = next;
				float reached = lerp(profile(far / width), smoothstep(0.0, width, far), 0.68 * strength);
				sum += (reached - done) * held;
				done = reached;
			}

			// the high side is cut back, with a soft start. On the low side only the leading part of a roller that runs
			// can raise the surface
			float fall = own.x - sum.x;
			float cut = fall > 0.0 ? (fall < 0.01 ? fall * fall / 0.02 : fall - 0.005) : 0.0;
			cut *= zn.w * sure;
			float core = strength * saturate(body / max(height, 0.05));
			float surge = 0.0;
			float chop = 0.0;

			if (core > 0.001) {
				float2 metres = (float2(p) + 0.5) * compute.cell;
				// where the jump is, from the first moment of the drops: the large surge is read there so that the whole
				// face bulges together, and only the shorter folds race down the slope and past the foot
				float centre = saturate(1.0 - overturn / (1.4 * max(body, 1e-5)));
				surge = eddy(metres + dir * (centre * width - lead), run, compute.time, 1.3, 0.95);
				chop = eddy(metres, run * 1.22, compute.time, 3.6, 0.4);
			}

			float spill = min(max(-fall, 0.0), core * height) * strength * smoothstep(0.0, 0.08, lead / width);
			float lift = spill + core * min(height, 0.6) * (0.13 + 0.20 * surge + 0.09 * chop);
			float intensity = strength * saturate(overturn / max(height, 0.05)) * max(1.0 + 0.55 * surge + 0.62 * chop, 0.0);
			float shift = (lift - cut) * compute.amount;
			return float4(base.x + shift, max(base.y + shift, 0.0), intensity, strength > 0.005 ? length(run) : 0.0);
		}

		void main() {
			int2 p = int2(thread_id.xy);

			if (any((p >= int2(compute.size)))) return;

			float2 run, unused;
			float4 here = face(p, run);
			float2 slope = float2(0.0);

			if (here.y > 0.005) {
				float4 east = face(p + int2(1, 0), unused);
				float4 west = face(p - int2(1, 0), unused);
				float4 south = face(p + int2(0, 1), unused);
				float4 north = face(p - int2(0, 1), unused);
				// the water's level where there is water, else this cell's own
				slope = float2(
					(east.y > 0.005 ? east.x : here.x) - (west.y > 0.005 ? west.x : here.x),
					(south.y > 0.005 ? south.x : here.x) - (north.y > 0.005 ? north.x : here.x)
				) / (2.0 * compute.cell);
			}

			out_surface[p] = float4(here.x, clamp(slope, float2(-1.0), float2(1.0)), here.y);
			out_face[p] = float4(here.z, here.w, 0.0, 0.0);
			Cells(compute.cells).c[cell_index(p)] = float4(here.z, here.z > 0.0 ? run : float2(0.0), 0.0);
			// the level as it is drawn, for what lands on it
			Cells(compute.base).c[cell_index(p)].w = here.x;
		}
	]]
	)
end

-- the textures and buffers for a patch of this many cells a side, each this many metres. Run fills in
--   face    the face texture
--   roller  the roller texture
--   cells   the cells buffer, once it holds something
function bore_face.New(side, metres)
	local block_cells = math.max(math.floor(BLOCK_METRES / metres + 0.5), 1)
	local blocks = math.ceil(side / block_cells)
	local tiles = math.ceil(blocks / TILE)
	local patch = {
		slot = next_slot(),
		size = side,
		cell = metres,
		block_cells = block_cells,
		blocks = blocks,
		raw = buffer(blocks * blocks * 16, "bore blocks"),
		found = buffer(blocks * blocks * 32, "bore fronts"),
		flags = buffer(tiles * tiles * 4, "bore tiles"),
		buffer = buffer(side * side * 16, "bore cells"),
		zone = {},
		rollers = {},
		current = 1,
		face = make(side, "r16g16b16a16_sfloat"),
	}

	for i = 1, 2 do
		patch.zone[i] = make(blocks, "r16g16b16a16_sfloat")
		patch.rollers[i] = make(blocks, "r16g16b16a16_sfloat")
	end

	return patch
end

local shared

-- one patch for whoever has only one: its textures are then bore_face.face, bore_face.roller and bore_face.cells
function bore_face.Prepare(side, metres)
	if shared and shared.size == side and shared.cell == metres then return end

	shared = bore_face.New(side, metres)
	bore_face.face, bore_face.roller, bore_face.cells = shared.face, nil, nil
end

local function shader_read(cmd, texture)
	render.TransitionResourceFrom(
		texture,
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

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
end

-- the blocks with a roller turning in them, as a buffer of uints, once a patch has been run with a listing. Uint 0: how
-- many blocks follow (never read more than bore_face.LISTED). From uint 16 and from 32 a patch each, the second the finer
-- one where there is one: its cells a side (0: no such patch), the address of its water before the faces (see
-- bore_face.Run; the fourth of each cell is the level as drawn, above the sea) in two halves, low first, then as floats
-- its corner in the world (x, z), its axis along the shore (x, z), what lifts a level above the sea into the world, the
-- width of a cell, and how far in from its edge it is the one that is drawn. From uint bore_face.LIST_HEAD on each block
-- takes bore_face.LIST_ENTRY, all floats: its middle in the world (x, z), the water's level there in the world, the height
-- of the jump, the way the front runs in the world (x, z), how fast (m/s), how hard it breaks, the level behind and ahead
-- of the middle by a quarter of a metre, the depth, and the block's width
function bore_face.GetList()
	return list
end

local ONE = 1048576
local heard = {shore = 1000, shoreward_x = 0, shoreward_z = 1}

for i = 1, 8 do
	heard[i] = {breaking = 0, rush = 0, foam = 0, distance = 20}
end

-- what is heard of the surf from the ear a patch was run with (listing.ear), a frame or two late: for each of eight
-- directions round it (the first along +x, the third along +z) how much water breaks, runs over the sand and fizzes, 1
-- being a knee high breaker three metres away, and how far off the breaking is (m); shore, how near water comes (m);
-- and the way from the sea to the shore (shoreward_x, shoreward_z). nil before anything was run
function bore_face.GetHeard()
	if not heard_out then return end

	local u = ffi.cast("uint32_t *", heard_out:Map())

	for i = 1, 8 do
		local at = (i - 1) * 4
		local sector = heard[i]
		local breaking = u[at] / ONE
		sector.breaking = breaking / 0.08
		sector.rush = u[at + 1] / ONE / 4
		sector.foam = u[at + 2] / ONE / 2.8

		if breaking > 1e-3 then sector.distance = u[at + 3] / ONE / breaking * 16 end
	end

	heard.shore = u[32] / 1000
	local f = ffi.cast("float *", u)
	heard.shoreward_x, heard.shoreward_z = f[33], f[34]
	return heard
end

-- draw the surface texture from base, a buffer of (level above the sea as it is drawn, depth, level above the sea with the
-- ground's own where it is dry) for each of the simulation's cells. patch is what New gave for it, or the shared one.
-- With listing the patch's rollers are added to the list: patch is which of the list's two this is (0, or 1 for the
-- finer), begin starts the list over, mode and square (corner x, z in the world, width, how far inside) keep it to the
-- blocks well inside a square (1) or not (2); with ear (x, z in the world) and foam (the patch's foam texture) what is
-- heard of the patch's water from there is summed too, see bore_face.GetHeard
function bore_face.Run(cmd, sim, base, surface, patch, listing)
	if not pipelines then create() end

	if listing and not list then
		list = buffer((LIST_HEAD + LISTED * LIST_ENTRY) * 4, "bore rollers")
		cmd:FillBuffer(list, 0, list:GetSize(), 0)
	end

	patch = patch or shared
	local frame = {min_x = sim.min_x, min_z = sim.min_z, axis_x = sim.axis_x, axis_z = sim.axis_z}
	local last = patch.last_frame
	-- a patch that has moved starts over: what is remembered lasts a few frames only
	local moved = not last or
		frame.min_x ~= last.min_x or
		frame.min_z ~= last.min_z or
		frame.axis_x ~= last.axis_x or
		frame.axis_z ~= last.axis_z

	if listing and listing.ear and not heard_out then
		heard_sum = buffer(HEARD * 4, "surf heard sums")
		heard_out = render.CreateBuffer{
			byte_size = HEARD * 4,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "surf heard",
		}
		ffi.fill(heard_out:Map(), HEARD * 4)
	end

	input.sim, input.base, input.patch = sim, base, patch
	input.surface, input.listing = surface, listing
	input.dt = math.clamp(sim.time - (patch.last_time or sim.time), 0, 0.1)
	input.reset = moved
	input.amount = tonumber(amount:Get()) or 1
	patch.last_time, patch.last_frame = sim.time, frame
	patch.current = 3 - patch.current
	local zone, roller = patch.zone[patch.current], patch.rollers[patch.current]
	local slot = (
			render.GetCurrentFrame() or
			1
		) + (
			patch.slot - 1
		) * math.max(render.GetSwapchainImageCount() or 1, 1)
	local groups = math.ceil(patch.blocks / 8)
	gpu_timing.BeginScope(cmd, "bore_face")
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "transfer", memoryBarrier = true}
	cmd:FillBuffer(patch.flags, 0, patch.flags:GetSize(), 0)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	pipelines.blocks:Dispatch(cmd, groups, groups, 1, slot)
	barrier(cmd)
	pipelines.fronts:Dispatch(cmd, groups, groups, 1, slot)
	barrier(cmd)
	pipelines.spread:BindStorageImage(cmd, slot, "out_zone", zone)
	pipelines.spread:BindStorageImage(cmd, slot, "out_roller", roller)
	pipelines.spread:Dispatch(cmd, groups, groups, 1, slot)
	shader_read(cmd, zone)
	shader_read(cmd, roller)
	pipelines.faces:BindStorageImage(cmd, slot, "out_surface", surface)
	pipelines.faces:BindStorageImage(cmd, slot, "out_face", patch.face)
	pipelines.faces:Dispatch(cmd, math.ceil(patch.size / 8), math.ceil(patch.size / 8), 1, slot)
	shader_read(cmd, surface)
	shader_read(cmd, patch.face)

	if listing then
		barrier(cmd)
		pipelines.list_head:Dispatch(cmd, 1, 1, 1, slot)
		barrier(cmd)
		pipelines.gather:Dispatch(cmd, groups, groups, 1, slot)
		barrier(cmd)

		if listing.ear then
			pipelines.heard_clear:Dispatch(cmd, 1, 1, 1, slot)
			barrier(cmd)
			pipelines.heard:Dispatch(cmd, math.ceil(patch.size / 8), math.ceil(patch.size / 8), 1, slot)
			barrier(cmd)
			pipelines.heard_publish:Dispatch(cmd, 1, 1, 1, slot)
			barrier(cmd)
		end
	end

	gpu_timing.EndScope(cmd, "bore_face")
	patch.roller = roller
	-- from now on it holds something
	patch.cells = patch.buffer

	if patch == shared then
		bore_face.roller, bore_face.cells = patch.roller, patch.cells
	end
end

return bore_face
