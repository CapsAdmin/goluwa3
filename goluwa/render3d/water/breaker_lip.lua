-- the curling lip of a breaking wave. The simulation's water has one height at every spot, so it cannot fold over: a
-- compute pass finds the breaking fronts in it, strip by strip towards the shore, and the water pass traces a sheet
-- thrown from the crest of each
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local breaker_lip = {}
-- strips across the shore, as many as the simulation has cells along it at most, and fronts remembered in each
local STRIPS = 768
-- and cells along a strip
local MOST_CELLS = 2048
local FRONTS = 3
breaker_lip.FRONTS = FRONTS
local BYTES = STRIPS * FRONTS * 16
-- what is followed from frame to frame carries twice that: how long it has been out of sight too
local FOUND_BYTES = BYTES * 2
local find, join
local found, fronts
local current, last_time, ready = 1, nil, false
-- where the patch was last time
local last_frame
local input = {}
local TYPES = [[
	#define STRIPS ]] .. STRIPS .. [[

	#define FRONTS ]] .. FRONTS .. [[

	// fronts looked at in a strip before the followed ones are picked
	#define SEEN 4

	struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
	struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;
]]
-- the cross-section of the sheet at a place along the shore, for the water pass that draws it and for whatever throws
-- things off its edge
local SHAPE_GLSL = [[
	static const float LIP_STRETCH = 1.35;
	static const float LIP_BACK = -0.4;

	// the radius of the arc and the angle it has been thrown to, for a face of this height
	void lip_shape(float u, int k, float face, float thrown, float time, out float radius, out float reach) {
		// some stretches throw far and some hardly at all
		float section = value_noise2(float2(u * 0.28 + float(k) * 7.0, time * 0.12));
		radius = clamp(face * 0.8, 0.15, 1.8) * lerp(0.65, 1.25, value_noise2(float2(u * 0.55, 31.0 + float(k) * 5.0)));
		// ragged along the shore, tearing into fingers where it is thrown furthest
		float ragged = value_noise2(float2(u * 1.6, float(k) * 13.0 + time * 0.45)) * 0.65 + value_noise2(float2(u * 5.0, time * 0.9)) * 0.35;
		float fingers = value_noise2(float2(u * 11.0, float(k) * 3.0 + time * 0.6));
		reach = thrown * (lerp(0.55, 1.3, ragged) + 0.35 * fingers * fingers) * lerp(0.35, 1.0, smoothstep(0.25, 0.65, section)) * 2.9;
	}
]]

function breaker_lip.GetShapeGLSL()
	return "#define FRONTS " .. FRONTS .. "\n" .. SHAPE_GLSL
end

local function create()
	local function buffer(label, size)
		local out = render.CreateBuffer{
			byte_size = size,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = label,
		}
		ffi.fill(out:Map(), size)
		return out
	end

	found = {
		buffer("breaker fronts a", FOUND_BYTES),
		buffer("breaker fronts b", FOUND_BYTES),
	}
	fronts = buffer("breaker lips", BYTES)
	-- per strip and front: (distance towards the shore of the crest, its height above sea level, height of the face, age),
	-- then how long it has been out of sight
	find = EasyPipelineCompute.New{
		Name = "breaker_find",
		LocalSize = {x = 64, y = 1, z = 1},
		Block = {
			{"state", "uint64_t"},
			{"bed", "uint64_t"},
			{"previous", "uint64_t"},
			{"target", "uint64_t"},
			{"size", "int"},
			{"cell", "float"},
			{"sea_level", "float"},
			{"dt", "float"},
			-- how far the patch has moved since, along the shore and towards it
			{"moved_along", "float"},
			{"moved_shore", "float"},
			Write = function(self, block)
				block.state = input.sim:GetStateBuffer():GetDeviceAddress()
				block.bed = input.sim:GetBedBuffer():GetDeviceAddress()
				block.previous = found[3 - current]:GetDeviceAddress()
				block.target = found[current]:GetDeviceAddress()
				block.size = input.sim.size
				block.cell = input.sim.cell
				block.sea_level = input.sim.sea_level
				block.dt = input.dt
				block.moved_along = input.moved_along
				block.moved_shore = input.moved_shore
			end,
		},
		Shader = TYPES .. [[
			// the water level along the strip, or far below where the sand is all but bare. a group reads its strip together: the search
			// is one thread's, which would wait for every cell in turn
			groupshared float strip_level[]] .. MOST_CELLS .. [[];

			void read_strip(int x) {
				for (int y = int(workgroup_thread_index); y < compute.size; y += 64) {
					int i = y * compute.size + x;
					float h = Cells(compute.state).c[i].x;
					strip_level[y] = h > 0.02 ? Floats(compute.bed).f[i] + h - compute.sea_level : -100.0;
				}

				GroupMemoryBarrierWithGroupSync();
			}

			float level_at(int y) {
				return strip_level[clamp(y, 0, compute.size - 1)];
			}

			// how far a front of this height gets in a step
			float travelled(float height) {
				return sqrt(9.81 * max(height * 2.0, 0.2)) * compute.dt;
			}

			// how far the water drops within a metre towards the shore
			float drop_at(int y) {
				int reach = max(int(0.5 / compute.cell), 1);
				float behind = level_at(y - reach);
				float ahead = level_at(y + reach);
				return behind > -50.0 && ahead > -50.0 ? behind - ahead : 0.0;
			}

			void main() {
				int x = int(workgroup_id.x);

				if (x >= compute.size) return;

				read_strip(x);

				if (workgroup_thread_index != 0u) return;

				// what can be seen this time: a front that is followed is held on to with far less than it takes to start one
				float4 seen[SEEN];
				bool strong[SEEN];
				bool taken[SEEN];

				for (int c = 0; c < SEEN; c++) {
					seen[c] = float4(0.0);
					strong[c] = false;
					taken[c] = false;
				}

				float apart = 4.0;
				int near = int(2.5 / compute.cell);
				int margin = int(14.0 / compute.cell);
				float last = drop_at(margin - 1);
				float drop = drop_at(margin);

				for (int y = margin; y < compute.size - near * 2; y++) {
					float next = drop_at(y + 1);

					if (drop > 0.08 && drop >= last && drop > next) {
						// back up to where the top of the face levels off
						int crest = y;

						for (int i = 0; i < near && level_at(crest - 1) - level_at(crest) > 0.025; i++) crest--;

						float top = level_at(crest);
						float foot = top;

						for (int i = 1; i <= near * 2; i++) {
							float level = level_at(y + i);
							if (level > -50.0) foot = min(foot, level);
						}

						int i = y * compute.size + x;
						float4 water = Cells(compute.state).c[i];
						float height = top - foot;

						// only a front that runs at the shore
						if (height > 0.1 && water.z > 0.1 * water.x) {
							float4 front = float4((float(crest) + 0.5) * compute.cell, top, height, 0.0);
							bool starts = drop > 0.14 && height > 0.18 && water.z > 0.25 * water.x;
							int slot = -1;

							for (int c = 0; c < SEEN; c++) {
								if (seen[c].z > 0.0 && abs(seen[c].x - front.x) < apart) slot = c;
							}

							if (slot < 0) {
								slot = 0;
								for (int c = 1; c < SEEN; c++) if (seen[c].z < seen[slot].z) slot = c;
							}

							if (height > seen[slot].z) {
								seen[slot] = front;
								strong[slot] = starts;
							}
						}
					}

					last = drop;
					drop = next;
				}

				Cells previous = Cells(compute.previous);
				int was_x = x + int(round(compute.moved_along / compute.cell));
				float4 result[FRONTS];
				float missed[FRONTS];
				float follow = 1.0 - exp(-6.0 * compute.dt);

				// the fronts already followed keep their places
				for (int k = 0; k < FRONTS; k++) {
					result[k] = float4(0.0);
					missed[k] = 0.0;

					if (was_x < 0 || was_x >= compute.size) continue;

					float4 was = previous.c[(was_x * FRONTS + k) * 2];

					if (was.z <= 0.0) continue;

					float expected = was.x - compute.moved_shore + travelled(was.z);
					int match = -1;
					float nearest = 1.5;

					for (int c = 0; c < SEEN; c++) {
						if (seen[c].z > 0.0 && !taken[c] && abs(seen[c].x - expected) < nearest) {
							match = c;
							nearest = abs(seen[c].x - expected);
						}
					}

					if (match >= 0) {
						taken[match] = true;
						result[k] = float4(lerp(float3(expected, was.y, was.z), seen[match].xyz, follow), was.w + compute.dt);
					} else {
						float gone = previous.c[(was_x * FRONTS + k) * 2 + 1].x + compute.dt;

						// out of sight for a moment: carried on as it was going
						if (gone < 0.7) {
							result[k] = float4(expected, was.y, was.z, was.w + compute.dt);
							missed[k] = gone;
						}
					}
				}

				// new ones take the places that are free, or one that a far smaller or an unseen front holds
				for (int c = 0; c < SEEN; c++) {
					if (!strong[c] || taken[c]) continue;

					bool followed = false;
					for (int k = 0; k < FRONTS; k++) followed = followed || (result[k].z > 0.0 && abs(result[k].x - seen[c].x) < apart);

					if (followed) continue;

					int slot = -1;

					for (int k = 0; k < FRONTS; k++) {
						if (slot < 0 && (result[k].z <= 0.0 || missed[k] > 0.0 || seen[c].z > result[k].z * 1.6)) slot = k;
					}

					if (slot < 0) continue;

					// as old as the same front is in the strips beside
					float age = 0.0;

					for (int s = max(was_x - 2, 0); s <= min(was_x + 2, compute.size - 1); s++) {
						for (int j = 0; j < FRONTS; j++) {
							float4 was = previous.c[(s * FRONTS + j) * 2];

							if (was.z > 0.0 && abs(seen[c].x + compute.moved_shore - was.x - travelled(was.z)) < 1.5) age = max(age, was.w + compute.dt);
						}
					}

					result[slot] = float4(seen[c].xyz, age);
					missed[slot] = 0.0;
				}

				for (int k = 0; k < FRONTS; k++) {
					Cells(compute.target).c[(x * FRONTS + k) * 2] = result[k];
					Cells(compute.target).c[(x * FRONTS + k) * 2 + 1] = float4(missed[k], 0.0, 0.0, 0.0);
				}
			}
		]],
	}
	-- per strip: (distance of the crest, its height, height of the face, how far the lip is thrown)
	join = EasyPipelineCompute.New{
		Name = "breaker_join",
		LocalSize = {x = 8, y = 1, z = 1},
		Block = {
			{"source", "uint64_t"},
			{"target", "uint64_t"},
			{"size", "int"},
			{"cell", "float"},
			{"dt", "float"},
			-- the lips of last time are where the strips are now
			{"keep", "int"},
			Write = function(self, block)
				block.dt = input.dt
				block.keep = (input.moved_along == 0 and input.moved_shore == 0) and 1 or 0
				block.source = found[current]:GetDeviceAddress()
				block.target = fronts:GetDeviceAddress()
				block.size = input.sim.size
				block.cell = input.sim.cell
			end,
		},
		Shader = TYPES .. [[
			void main() {
				int x = int(thread_id.x);

				if (x >= STRIPS) return;

				Cells source = Cells(compute.source);
				int reach = int(3.0 / compute.cell);
				// the sides of the patch give way to the open sea
				float side = smoothstep(4.0, 16.0, (float(min(x, compute.size - 1 - x)) + 0.5) * compute.cell);

				float4 results[FRONTS];

				for (int k = 0; k < FRONTS; k++) {
					float4 own = x < compute.size ? source.c[(x * FRONTS + k) * 2] : float4(0.0);
					float4 result = float4(0.0);

					// a front that is lost for a few strips and found again beyond them is one front
					if (own.z <= 0.0 && x < compute.size) {
						float4 left = float4(0.0);
						float4 right = float4(0.0);

						for (int d = 1; d <= reach * 2 && right.z <= 0.0; d++) {
							for (int j = 0; j < FRONTS; j++) {
								float4 before = x - d >= 0 ? source.c[((x - d) * FRONTS + (k + j) % FRONTS) * 2] : float4(0.0);
								float4 after = x + d < compute.size ? source.c[((x + d) * FRONTS + (k + j) % FRONTS) * 2] : float4(0.0);

								bool own_already = false;

								for (int o = 0; o < FRONTS; o++) {
									float4 mine = source.c[(x * FRONTS + o) * 2];
									own_already = own_already || (mine.z > 0.0 && abs(before.x - mine.x) <= 2.0);
								}

								if (left.z <= 0.0 && before.z > 0.0 && !own_already) left = before;
								if (left.z > 0.0 && right.z <= 0.0 && after.z > 0.0 && abs(after.x - left.x) < 1.5) right = after;
							}
						}

						if (left.z > 0.0 && right.z > 0.0) own = (left + right) * 0.5;
					}

					if (own.z > 0.0) {
						float3 sum = float3(0.0);
						float thrown = 0.0;
						float weights = 0.0;
						float total = 0.0;

						for (int d = -reach; d <= reach; d++) {
							float weight = exp(-4.0 * float(d * d) / float(reach * reach));
							total += weight;
							int s = x + d;

							if (s < 0 || s >= compute.size) continue;

							for (int j = 0; j < FRONTS; j++) {
								float4 other = source.c[(s * FRONTS + j) * 2];
								// one that has not been seen for a while stops counting, bit by bit
								float there = 1.0 - smoothstep(0.35, 0.7, source.c[(s * FRONTS + j) * 2 + 1].x);

								if (other.z <= 0.0 || abs(other.x - own.x) > 0.6 + 0.12 * abs(float(d)) * compute.cell / 0.25) continue;

								sum += other.xyz * weight;
								// thrown as the front forms, a tall one for longer, and after that the crest still tumbles over for as long as
								// the front stands
								float lasts = 1.5 + 1.5 * other.z;
								thrown += smoothstep(0.0, 0.45, other.w) * lerp(1.0, 0.4, smoothstep(lasts, lasts * 1.8, other.w)) * there * weight;
								weights += weight;
								break;
							}
						}

						if (weights > 0.0) {
							result = float4(sum / weights, thrown / weights * smoothstep(0.35, 0.85, weights / total) * side);
						}
					}

					results[k] = result;
				}

				// a lip comes and goes over a moment whatever the finder makes of a single step
				float4 old[FRONTS];
				bool used[FRONTS];
				float follow = 1.0 - exp(-8.0 * compute.dt);

				for (int k = 0; k < FRONTS; k++) {
					old[k] = Cells(compute.target).c[x * FRONTS + k];
					used[k] = false;
				}

				if (compute.keep != 0) {
					for (int k = 0; k < FRONTS; k++) {
						if (results[k].z <= 0.0) continue;

						float grown = 0.0;

						for (int j = 0; j < FRONTS; j++) {
							float expected = old[j].x + sqrt(9.81 * max(old[j].z * 2.0, 0.2)) * compute.dt;

							if (used[j] || old[j].z <= 0.0 || abs(results[k].x - expected) > 1.5) continue;

							used[j] = true;
							results[k].xyz = lerp(float3(expected, old[j].y, old[j].z), results[k].xyz, follow);
							grown = old[j].w;
							break;
						}

						results[k].w = grown + clamp(results[k].w - grown, -1.0 * compute.dt, 2.2 * compute.dt);
					}

					// what is no longer there dies away where it was heading
					for (int j = 0; j < FRONTS; j++) {
						if (used[j] || old[j].z <= 0.0 || old[j].w - compute.dt <= 0.02) continue;

						for (int k = 0; k < FRONTS; k++) {
							if (results[k].z > 0.0) continue;

							float expected = old[j].x + sqrt(9.81 * max(old[j].z * 2.0, 0.2)) * compute.dt;
							results[k] = float4(expected, old[j].y, old[j].z, old[j].w - compute.dt);
							break;
						}
					}
				}

				for (int k = 0; k < FRONTS; k++) Cells(compute.target).c[x * FRONTS + k] = results[k];
			}
		]],
	}
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

function breaker_lip.Update(cmd, sim)
	if not find then create() end

	assert(sim.size <= MOST_CELLS, "the breakers are not looked for in a patch of more cells")
	input.sim = sim
	input.dt = math.clamp(sim.time - (last_time or sim.time), 0, 0.1)
	input.moved_along, input.moved_shore = 0, 0

	if last_frame then
		local dx, dz = sim.min_x - last_frame.min_x, sim.min_z - last_frame.min_z

		if sim.axis_x == last_frame.axis_x and sim.axis_z == last_frame.axis_z then
			input.moved_along = dx * sim.axis_x + dz * sim.axis_z
			input.moved_shore = dz * sim.axis_x - dx * sim.axis_z
		end
	end

	-- standing time over a patch that stays put keeps the lips as they are
	if
		last_time and
		input.dt == 0 and
		input.moved_along == 0 and
		input.moved_shore == 0 and
		sim.axis_x == last_frame.axis_x and
		sim.axis_z == last_frame.axis_z
	then
		return
	end

	last_time = sim.time
	last_frame = {min_x = sim.min_x, min_z = sim.min_z, axis_x = sim.axis_x, axis_z = sim.axis_z}
	local slot = render.GetCurrentFrame() or 1
	current = 3 - current
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	find:Dispatch(cmd, STRIPS, 1, 1, slot)
	barrier(cmd)
	join:Dispatch(cmd, STRIPS / 8, 1, 1, slot)
	barrier(cmd)
	ready = true
end

-- the strips as the gpu last wrote them: STRIPS * FRONTS of (distance, height, face, thrown), for a look from the cpu
function breaker_lip.GetFronts()
	if not ready then return end

	return ffi.cast("float *", fronts:Map()), STRIPS, FRONTS
end

-- the buffer of thrown fronts and how many strips it holds across the patch
function breaker_lip.GetBuffer()
	if ready then return fronts, input.sim.size end
end

function breaker_lip.GetFields()
	return {{"lip_fronts", "uint64_t"}, {"lip_size", "int"}}
end

function breaker_lip.WriteBlock(self, block)
	if not ready then
		block.lip_size = 0
		return
	end

	block.lip_fronts = fronts:GetDeviceAddress()
	block.lip_size = input.sim.size
end

-- for the water pass: finds where a ray meets a lip. To follow nearshore_world.GetGLSL, planet.GLSL and the noise
function breaker_lip.GetGLSL(block_name)
	return (
		TYPES .. SHAPE_GLSL .. [[
		static const float LIP_MAX_DISTANCE = 100.0;

		struct LipHit {
			float t;
			float3 normal;
			// how far along the sheet, from its root to its tip
			float along;
			float thickness;
			float amount;
			// the angle it has been thrown to
			float reach;
			float2 local;
		};

		// the fronts of one slot at a place along the shore
		float4 lip_front(float u, int k) {
			float g = u / ($B.near_rect.z / float($B.lip_size)) - 0.5;
			int i = clamp(int(floor(g)), 0, $B.lip_size - 2);
			float4 a = Cells($B.lip_fronts).c[i * FRONTS + k];
			float4 b = Cells($B.lip_fronts).c[(i + 1) * FRONTS + k];
			// the strips beside need not hold one front in the same place among theirs
			for (int j = 0; j < FRONTS; j++) {
				float4 other = Cells($B.lip_fronts).c[(i + 1) * FRONTS + j];

				if (a.z > 0.0 && other.z > 0.0 && (b.z <= 0.0 || abs(other.x - a.x) < abs(b.x - a.x))) b = other;
			}

			if (a.z <= 0.0) return float4(b.xyz, 0.0);
			if (b.z <= 0.0 || abs(a.x - b.x) > 1.0) return float4(a.xyz, a.w * (1.0 - saturate(g - float(i))));

			return lerp(a, b, saturate(g - float(i)));
		}

		// white water on and about the faces of the fronts: (how much of it is solid, its shade, how much foam is drawn up
		// the face, how much boils where a lip lands).
		// A front that has spent its lip is broken and stays white, one that is coming down whitens the water it lands in
		float4 lip_whitewater(float2 world_xz, float height) {
			if ($B.lip_size <= 0 || $B.near_surface_tex < 0) return float4(0.0);

			float2 m = nearshore_local(world_xz);

			if (any((m <= float2(0.0))) || any((m >= float2($B.near_rect.z)))) return float4(0.0);

			float cover = 0.0;
			float shade = 1.0;
			float lace = 0.0;
			float landed = 0.0;

			for (int k = 0; k < FRONTS; k++) {
				float4 front = lip_front(m.x, k);
				float ahead = m.y - front.x;

				if (front.z <= 0.25 || abs(ahead) > 8.0) continue;

				// foam drawn up the face as it steepens, and left over its back
				float face = smoothstep(-2.5, -0.4, ahead) * (1.0 - smoothstep(front.z * 1.2 + 0.4, front.z * 2.0 + 1.6, ahead));
				lace = max(lace, face * smoothstep(0.25, 0.9, front.z) * lerp(0.1, 0.5, value_noise2(float2(m.x * 0.35, $B.time * 0.2 + float(k) * 9.0))));

				if (front.w > 0.3) {
					// where the tip comes down
					float radius, reach;
					lip_shape(m.x, k, front.z, front.w, $B.time, radius, reach);
					float foot = front.y - front.z;
					float landing = 1.0 - smoothstep(foot + 0.15, foot + 0.15 + front.z * 0.6, front.y - radius + radius * cos(reach));

					if (landing > 0.0) {
						float off = abs(ahead - LIP_STRETCH * radius * sin(reach) - 0.3) / (0.8 + front.z * 0.8);
						off += (value_noise2(float2(m.x * 1.3, ahead * 1.3 - $B.time * 1.7)) - 0.5) * 0.9;
						landed = max(landed, landing * smoothstep(0.3, 0.8, front.w) * (1.0 - smoothstep(0.2, 1.1, off)));
					}
				}

				float broken = smoothstep(0.02, 0.3, front.w) * (1.0 - smoothstep(0.45, 0.85, front.w)) * smoothstep(0.25, 0.7, front.z);

				if (broken <= 0.0) continue;

				// from just behind the crest down to the foot of the face, further in some places than others
				float toe = (front.z * 1.3 + 0.5) * lerp(0.6, 1.4, value_noise2(float2(m.x * 0.6, $B.time * 0.7)));
				float band = smoothstep(-0.9, -0.2, ahead) * (1.0 - smoothstep(toe * 0.5, toe, ahead));
				// by height as much as by distance, or the pattern is drawn out into a smear down a steep face
				float2 tumble = float2(m.x * 2.2 + height * 0.7, height * 2.6 + ahead * 0.8 + $B.time * 3.2);
				float lumps = value_noise2(tumble) * 0.65 + value_noise2(tumble * 3.1 + 7.0) * 0.35;
				float here = broken * band * smoothstep(0.28, 0.72, lumps + band * 0.18);

				if (here > cover) {
					cover = here;
					// heaps catch the light and the hollows between them do not
					shade = lerp(0.55, 1.2, smoothstep(0.3, 0.75, value_noise2(tumble * 2.3 + 19.0) * 0.6 + lumps * 0.4));
				}
			}

			return float4(cover, shade, lace, landed);
		}

		// distance from a place (along the shore, towards it, above sea level) to the sheets of the fronts there
		float lip_distance(float3 p, inout LipHit hit) {
			float nearest = 1.2;

			for (int k = 0; k < FRONTS; k++) {
				float4 front = lip_front(p.x, k);

				if (front.w <= 0.02) continue;

				float radius, reach;
				lip_shape(p.x, k, front.z, front.w, $B.time, radius, reach);
				float2 rel = float2((p.y - front.x) / LIP_STRETCH, p.z - (front.y - radius));
				float away = length(rel);

				if (away - radius * 1.5 > nearest) {
					nearest = min(nearest, away - radius * 1.5);
					continue;
				}

				float angle = atan2(rel.x, rel.y);
				float on = clamp(angle, LIP_BACK, max(reach, LIP_BACK + 0.05));
				float2 spot = radius * float2(sin(on), cos(on));
				float along = (on - LIP_BACK) / max(reach - LIP_BACK, 0.05);
				float thickness = lerp(0.3, 0.05, along) * radius * smoothstep(0.02, 0.25, front.w);
				// white water heaps up in lumps along the thrown edge
				float lumps = value_noise2(float2(p.x * 7.0, on * radius * 9.0 - $B.time * 5.0));
				thickness += lumps * lumps * 0.12 * radius * smoothstep(0.45, 0.85, along) * smoothstep(0.1, 0.5, front.w);
				float distance = length(rel - spot) - thickness;

				if (distance < nearest) {
					nearest = distance;
					float2 out_of = normalize(rel - spot + 1e-5);
					float2 toward = float2(-$B.near_axis.y, $B.near_axis.x) * (out_of.x / LIP_STRETCH);
					hit.normal = normalize(float3(toward.x, out_of.y, toward.y));
					hit.along = along;
					hit.thickness = thickness;
					hit.amount = front.w;
					hit.reach = reach;
					hit.local = float2(p.x, on * radius);
				}
			}

			return nearest;
		}

		bool trace_breaker_lip(float3 origin, float3 ray, float limit, out LipHit hit) {
			hit = (LipHit)0;

			if ($B.lip_size <= 0 || $B.near_surface_tex < 0) return false;

			// the ray in the patch: along the shore, towards it, above sea level
			float2 start = nearshore_local(origin.xz);
			float2 axis = $B.near_axis.xy;
			float2 step_xz = float2(dot(ray.xz, axis), dot(ray.xz, float2(-axis.y, axis.x)));
			float height = origin.y + planet_drop(origin.xz) - $B.near_axis.z;
			float t = 0.0;
			float end = min(limit, LIP_MAX_DISTANCE);

			// the lips are within a slab about sea level and inside the patch
			float3 from = float3(start, height);
			float3 speed = float3(step_xz, ray.y);
			float3 low = float3(0.0, 14.0, -2.5);
			float3 high = float3($B.near_rect.z, $B.near_rect.z, 4.5);

			for (int i = 0; i < 3; i++) {
				float inverse = 1.0 / (abs(speed[i]) > 1e-5 ? speed[i] : 1e-5);
				float a = (low[i] - from[i]) * inverse;
				float b = (high[i] - from[i]) * inverse;
				t = max(t, min(a, b));
				end = min(end, max(a, b));
			}

			for (int i = 0; i < 90 && t < end; i++) {
				float distance = lip_distance(from + speed * t, hit);

				if (distance < 0.004 + t * 0.0004) {
					hit.t = t;
					return true;
				}

				t += max(distance * 0.7, 0.012 + t * 0.001);
			}

			return false;
		}
	]]
	):gsub("%$B", block_name)
end

return breaker_lip
