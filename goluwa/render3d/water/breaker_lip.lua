-- the curling lip of a breaking wave. The simulation's water has one height at every spot, so it cannot fold over: a
-- compute pass finds the breaking fronts in it, strip by strip towards the shore, and the water pass traces a sheet
-- thrown from the crest of each
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local breaker_lip = {}
-- strips across the shore, as many as the simulation has cells along it at most, and fronts remembered in each
local STRIPS = 512
local FRONTS = 2
local BYTES = STRIPS * FRONTS * 16
local find, join
local found, fronts
local current, last_time, ready = 1, nil, false
-- where the patch was last time
local last_frame
local input = {}
local TYPES = [[
	#define STRIPS ]] .. STRIPS .. [[

	#define FRONTS ]] .. FRONTS .. [[

	struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;
	struct Floats_t { float f[]; }; typealias Floats = Ptr<Floats_t>;
]]

local function create()
	local function buffer(label)
		local out = render.CreateBuffer{
			byte_size = BYTES,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = label,
		}
		ffi.fill(out:Map(), BYTES)
		return out
	end

	found = {buffer("breaker fronts a"), buffer("breaker fronts b")}
	fronts = buffer("breaker lips")
	-- per strip: (distance towards the shore of the crest, its height above sea level, height of the face, age)
	find = EasyPipelineCompute.New{
		Name = "breaker_find",
		LocalSize = {x = 8, y = 1, z = 1},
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
			// the water level, or far below where the sand is all but bare
			float level_at(int x, int y) {
				int i = clamp(y, 0, compute.size - 1) * compute.size + x;
				float h = Cells(compute.state).c[i].x;
				return h > 0.02 ? Floats(compute.bed).f[i] + h - compute.sea_level : -100.0;
			}

			// how far the water drops within a metre towards the shore
			float drop_at(int x, int y) {
				int reach = max(int(0.5 / compute.cell), 1);
				float behind = level_at(x, y - reach);
				float ahead = level_at(x, y + reach);
				return behind > -50.0 && ahead > -50.0 ? behind - ahead : 0.0;
			}

			void main() {
				int x = int(thread_id.x);

				if (x >= compute.size || x >= STRIPS) return;

				float4 best[FRONTS];
				for (int k = 0; k < FRONTS; k++) best[k] = float4(0.0);
				int apart = int(4.0 / compute.cell);
				int near = int(1.5 / compute.cell);
				int margin = int(14.0 / compute.cell);
				float last = drop_at(x, margin - 1);
				float drop = drop_at(x, margin);

				for (int y = margin; y < compute.size - near * 2; y++) {
					float next = drop_at(x, y + 1);

					if (drop > 0.14 && drop >= last && drop > next) {
						// back up to where the top of the face levels off
						int crest = y;

						for (int i = 0; i < near && level_at(x, crest - 1) - level_at(x, crest) > 0.025; i++) crest--;

						float top = level_at(x, crest);
						float foot = top;

						for (int i = 1; i <= near * 2; i++) {
							float level = level_at(x, y + i);
							if (level > -50.0) foot = min(foot, level);
						}

						int i = y * compute.size + x;
						float4 water = Cells(compute.state).c[i];
						float height = top - foot;

						// only a front that runs at the shore
						if (height > 0.18 && water.z > 0.25 * water.x) {
							float4 front = float4((float(crest) + 0.5) * compute.cell, top, height, 0.0);
							int slot = -1;

							for (int k = 0; k < FRONTS; k++) {
								if (best[k].z > 0.0 && abs(best[k].x - front.x) < float(apart) * compute.cell) slot = k;
							}

							if (slot < 0) slot = best[0].z <= best[1].z ? 0 : 1;

							if (height > best[slot].z) best[slot] = front;
						}
					}

					last = drop;
					drop = next;
				}

				Cells previous = Cells(compute.previous);

				for (int k = 0; k < FRONTS; k++) {
					float4 front = best[k];

					if (front.z > 0.0) {
						// the same front as last time, if one here or beside was about where this one would have come from
						float travelled = sqrt(9.81 * max(front.z * 2.0, 0.2)) * compute.dt;
						float age = 0.0;

						int was_x = x + int(round(compute.moved_along / compute.cell));

						for (int s = max(was_x - 2, 0); s <= min(was_x + 2, compute.size - 1); s++) {
							for (int j = 0; j < FRONTS; j++) {
								float4 was = previous.c[s * FRONTS + j];

								if (was.z > 0.0 && abs(front.x + compute.moved_shore - was.x - travelled) < 1.0) age = max(age, was.w + compute.dt);
							}
						}

						front.w = age;
					}

					Cells(compute.target).c[x * FRONTS + k] = front;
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
			Write = function(self, block)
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

				for (int k = 0; k < FRONTS; k++) {
					float4 own = x < compute.size ? source.c[x * FRONTS + k] : float4(0.0);
					float4 result = float4(0.0);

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
								float4 other = source.c[s * FRONTS + j];

								if (other.z <= 0.0 || abs(other.x - own.x) > 0.6 + 0.12 * abs(float(d)) * compute.cell / 0.25) continue;

								sum += other.xyz * weight;
								// thrown as the front forms, spent a couple of seconds on
								thrown += smoothstep(0.0, 0.45, other.w) * (1.0 - smoothstep(1.8, 3.2, other.w)) * weight;
								weights += weight;
								break;
							}
						}

						if (weights > 0.0) {
							result = float4(sum / weights, thrown / weights * smoothstep(0.35, 0.85, weights / total) * side);
						}
					}

					Cells(compute.target).c[x * FRONTS + k] = result;
				}
			}
		]],
	}
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

function breaker_lip.Update(cmd, sim)
	if not find then create() end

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
	find:Dispatch(cmd, STRIPS / 8, 1, 1, slot)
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
		TYPES .. [[
		static const float LIP_STRETCH = 1.35;
		static const float LIP_BACK = -0.4;
		static const float LIP_MAX_DISTANCE = 75.0;

		struct LipHit {
			float t;
			float3 normal;
			// how far along the sheet, from its root to its tip
			float along;
			float thickness;
			float amount;
			float2 local;
		};

		// the fronts of one slot at a place along the shore
		float4 lip_front(float u, int k) {
			float g = u / ($B.near_rect.z / float($B.lip_size)) - 0.5;
			int i = clamp(int(floor(g)), 0, $B.lip_size - 2);
			float4 a = Cells($B.lip_fronts).c[i * FRONTS + k];
			float4 b = Cells($B.lip_fronts).c[(i + 1) * FRONTS + k];

			if (a.z <= 0.0) return float4(b.xyz, 0.0);
			if (b.z <= 0.0 || abs(a.x - b.x) > 1.0) return float4(a.xyz, a.w * (1.0 - saturate(g - float(i))));

			return lerp(a, b, saturate(g - float(i)));
		}

		// distance from a place (along the shore, towards it, above sea level) to the sheets of the fronts there
		float lip_distance(float3 p, inout LipHit hit) {
			float nearest = 1.2;

			for (int k = 0; k < FRONTS; k++) {
				float4 front = lip_front(p.x, k);

				if (front.w <= 0.02) continue;

				// some stretches throw far and some hardly at all
				float section = value_noise2(float2(p.x * 0.28 + float(k) * 7.0, $B.time * 0.12));
				float radius = clamp(front.z * 0.8, 0.15, 0.75) * lerp(0.65, 1.25, value_noise2(float2(p.x * 0.55, 31.0 + float(k) * 5.0)));
				// ragged along the shore
				float ragged = value_noise2(float2(p.x * 1.6, float(k) * 13.0 + $B.time * 1.3)) * 0.65 + value_noise2(float2(p.x * 5.0, $B.time * 3.0)) * 0.35;
				float reach = front.w * lerp(0.55, 1.3, ragged) * lerp(0.35, 1.0, smoothstep(0.25, 0.65, section)) * 2.9;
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
				float distance = length(rel - spot) - thickness;

				if (distance < nearest) {
					nearest = distance;
					float2 out_of = normalize(rel - spot + 1e-5);
					float2 toward = float2(-$B.near_axis.y, $B.near_axis.x) * (out_of.x / LIP_STRETCH);
					hit.normal = normalize(float3(toward.x, out_of.y, toward.y));
					hit.along = along;
					hit.thickness = thickness;
					hit.amount = front.w;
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
			float3 low = float3(0.0, 14.0, -1.5);
			float3 high = float3($B.near_rect.z, $B.near_rect.z, 2.0);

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
