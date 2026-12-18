-- the white water that hangs in the air over breaking surf. A box of voxels follows the camera over the nearshore
-- patch: the lips feed it where they break up and where they land, the wind carries it off and it thins out. The water
-- pass marches it like smoke, with noise for the detail the voxels are too coarse to hold
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local breaker_lip = import("goluwa/render3d/water/breaker_lip.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local water = import("goluwa/render3d/water/water.lua")
local water_impacts = import("goluwa/render3d/water/impacts.lua")
local surf_mist = {}
local VOXEL = 0.3
-- along the shore, towards it, up
local NU, NS, NY = 160, 192, 20
-- the lowest voxels, under sea level
local FLOOR = -0.6
local BYTES = NU * NS * NY * 4
-- the most of the density in each block of COARSE voxels a side, grown by one voxel so a sample between voxel centres
-- never reads more: the water pass's march steps over blocks with nothing in them in one go
local COARSE = 4
local CU, CS, CY = NU / COARSE, NS / COARSE, NY / COARSE
local advect, lighting, coarsen
-- the blocks' most, see COARSE
local coarse
local density, light
-- how much of the sky each voxel sees
local sky
-- the forward speed of what is in the air, held as density times speed so that it mixes the way the mist does
local motion
local current, last_time, ready = 1, nil, false
-- the voxel of the patch the box started at, and where the patch was
local last_box
local input = {}
-- how long after a splash its white water still goes up into the mist, seconds
local IMPACT_WINDOW = 2.5
-- how much of the wind's speed the cloud moves with: most of it is coarse drops that lag
local WIND_SHARE = 0.35
-- how far the wind has carried the cloud's detail, along the shore and towards it
local drift_u, drift_s = 0, 0
local enabled = true
local TYPES = [[
	#define MIST_NU ]] .. NU .. [[

	#define MIST_COARSE ]] .. COARSE .. [[

	#define MIST_CU ]] .. CU .. [[

	#define MIST_CS ]] .. CS .. [[

	#define MIST_CY ]] .. CY .. [[

	#define MIST_NS ]] .. NS .. [[

	#define MIST_NY ]] .. NY .. [[

	static const float MIST_VOXEL = ]] .. VOXEL .. [[;
	static const float MIST_FLOOR = ]] .. FLOOR .. [[;
	// how much light a metre of the thickest mist takes
	static const float MIST_EXTINCTION = 2.6;

	struct MistValues_t { float f[]; }; typealias MistValues = Ptr<MistValues_t>;

	// between the voxel centres around g, nothing outside the box
	float mist_sample(MistValues values, float3 g) {
		float3 q = g - 0.5;
		int3 base = int3(floor(q));
		float3 f = q - float3(base);
		float sum = 0.0;

		for (int corner = 0; corner < 8; corner++) {
			int3 o = int3(corner & 1, (corner >> 1) & 1, corner >> 2);
			int3 p = base + o;

			if (any(p < int3(0)) || p.x >= MIST_NU || p.y >= MIST_NS || p.z >= MIST_NY) continue;

			float3 w = lerp(1.0 - f, f, float3(o));
			sum += values.f[(p.z * MIST_NS + p.y) * MIST_NU + p.x] * w.x * w.y * w.z;
		}

		return sum;
	}
]]

local function create()
	local function buffer(label)
		return render.CreateBuffer{
			byte_size = BYTES,
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
			memory_property = {"device_local"},
			label = label,
		}
	end

	density = {buffer("surf mist a"), buffer("surf mist b")}
	motion = {buffer("surf mist motion a"), buffer("surf mist motion b")}
	light = buffer("surf mist light")
	coarse = render.CreateBuffer{
		byte_size = CU * CS * CY * 4,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = "surf mist coarse",
	}
	sky = buffer("surf mist sky")
	advect = EasyPipelineCompute.New{
		Name = "surf_mist_advect",
		LocalSize = {x = 8, y = 8, z = 1},
		Block = {
			{"source", "uint64_t"},
			{"target", "uint64_t"},
			{"motion_source", "uint64_t"},
			{"motion_target", "uint64_t"},
			{"lip_fronts", "uint64_t"},
			{"state", "uint64_t"},
			{"bed", "uint64_t"},
			{"hits", "uint64_t"},
			{"size", "int"},
			{"cell", "float"},
			{"sea_level", "float"},
			{"dt", "float"},
			{"time", "float"},
			-- the box's first voxel in the patch
			{"box_u", "int"},
			{"box_s", "int"},
			-- where a voxel was in the box of last time, in voxels
			{"shift_u", "float"},
			{"shift_s", "float"},
			{"keep", "int"},
			-- the world's wind and its clock, and where the patch is
			{"wind", "vec3"},
			{"wind_time", "float"},
			{"origin", "vec2"},
			{"axis", "vec2"},
			-- the splashes young enough to be throwing water up (render3d/water/impacts.lua)
			{"impacts", "uint64_t"},
			{"impact_time", "float"},
			{"impact_newest", "int"},
			{"impact_count", "int"},
			Write = function(self, block)
				local sim = input.sim
				local impact_buffer = water_impacts.GetBuffer()
				local impact_count = impact_buffer and water_impacts.GetSprayCount(IMPACT_WINDOW) or 0
				local impact_clock, newest = water_impacts.GetClock()
				block.impacts = impact_count > 0 and impact_buffer:GetDeviceAddress() or 0
				block.impact_time = impact_clock
				block.impact_newest = newest
				block.impact_count = impact_count
				block.source = density[3 - current]:GetDeviceAddress()
				block.target = density[current]:GetDeviceAddress()
				block.motion_source = motion[3 - current]:GetDeviceAddress()
				block.motion_target = motion[current]:GetDeviceAddress()
				block.lip_fronts = input.lips:GetDeviceAddress()
				block.state = sim:GetStateBuffer():GetDeviceAddress()
				block.bed = sim:GetBedBuffer():GetDeviceAddress()
				block.hits = sim:GetHitBuffer():GetDeviceAddress()
				block.size = sim.size
				block.cell = sim.cell
				block.sea_level = sim.sea_level
				block.dt = input.dt
				block.time = water.GetSurfaceTime()
				block.box_u, block.box_s = input.box_u, input.box_s
				block.shift_u, block.shift_s = input.shift_u, input.shift_s
				block.keep = input.keep
				atmosphere.GetWind():CopyToFloatPointer(block.wind)
				block.wind_time = atmosphere.GetWindTime()
				block.origin[0], block.origin[1] = sim.min_x, sim.min_z
				block.axis[0], block.axis[1] = sim.axis_x, sim.axis_z
			end,
		},
		Shader = TYPES .. glsl_common.GetNoiseGLSL() .. wind_field.GetGLSL() .. breaker_lip.GetShapeGLSL() .. [[
			struct Cells_t { float4 c[]; }; typealias Cells = Ptr<Cells_t>;

			// height of the water or the sand above sea level
			float level_at(float u, float s) {
				int x = clamp(int(u / compute.cell), 0, compute.size - 1);
				int y = clamp(int(s / compute.cell), 0, compute.size - 1);
				int i = y * compute.size + x;
				return MistValues(compute.bed).f[i] + max(Cells(compute.state).c[i].x, 0.0) - compute.sea_level;
			}

			// how much white water the fronts throw into the air at a place, per second, and that times how fast it is
			// thrown towards the shore
			float source_at(float u, float s, float y, out float lift, out float momentum) {
				lift = 0.0;
				momentum = 0.0;
				int strip = int(u / compute.cell);

				if (strip < 0 || strip >= compute.size) return 0.0;

				float total = 0.0;
				// the air is not fed evenly: it goes up in separate bursts along the crest
				float swell = value_noise2(float2(u * 0.27 + 3.0, compute.time * 0.6));
				float burst = value_noise2(float2(u * 1.3, compute.time * 1.6)) * 0.6 + value_noise2(float2(u * 4.3, compute.time * 3.3)) * 0.4;
				burst = smoothstep(0.3, 0.8, burst) * smoothstep(0.15, 0.85, swell);
				burst = burst * burst * 7.0 + 0.1;
				// how high it stands off the crest differs from burst to burst
				float tall = value_noise2(float2(u * 0.9 + 17.0, compute.time * 0.9));

				for (int k = 0; k < FRONTS; k++) {
					float4 front = Cells(compute.lip_fronts).c[strip * FRONTS + k];

					if (front.w <= 0.02 || front.z <= 0.2 || abs(s - front.x) > 7.0) continue;

					float radius, reach;
					lip_shape(u, k, front.z, front.w, compute.time, radius, reach);
					float big = smoothstep(0.3, 1.2, front.z);
					float foot = front.y - front.z;
					float2 p = float2(s, y);
					float before = total;
					// drawn off the outer part of the sheet, more the further it has curled
					float curl = smoothstep(0.7, 2.6, reach);
					float2 centre = float2(front.x, front.y - radius);
					float2 rel = float2((p.x - centre.x) / LIP_STRETCH, p.y - centre.y);
					float angle = clamp(atan2(rel.x, rel.y), LIP_BACK, max(reach, LIP_BACK + 0.05));
					float along = (angle - LIP_BACK) / max(reach - LIP_BACK, 0.05);
					float2 spot = centre + radius * float2(sin(angle) * LIP_STRETCH, cos(angle));
					float off = length(p - spot);
					float feather = smoothstep(lerp(0.9, 0.35, curl), 1.0, along) * (1.0 - smoothstep(0.15, 0.55, off));
					float torn = feather * front.w * lerp(2.0, 6.0, curl) * big * burst;
					total += torn;
					lift += torn * 0.4;
					// most of it bursts off the tip itself
					float2 end = centre + radius * float2(sin(reach) * LIP_STRETCH, cos(reach));
					end.y = max(end.y, foot + 0.3);
					float2 blob = (p - end - float2(radius * 0.15, 0.1)) / float2(0.35 + radius * 0.65, 0.3 + radius * 0.55);
					float tip_spray = max(1.0 - dot(blob, blob), 0.0) * smoothstep(0.15, 0.6, front.w) * smoothstep(0.3, 1.4, reach) * big * (0.35 + burst) * 3.5;
					total += tip_spray;
					lift += tip_spray * 0.35;
					// spray that stands off the crest as it throws
					float2 plume = (p - float2(front.x + radius * 0.3, front.y + 0.6 * tall)) / float2(0.35 + radius * 0.4, 0.2 + tall * 0.8);
					float spray = max(1.0 - dot(plume, plume), 0.0) * smoothstep(0.3, 0.9, front.w) * big * burst * burst * 0.8;
					total += spray;
					lift += spray;
					// a heap thrown up where it comes down
					float2 tip = centre + radius * float2(sin(reach) * LIP_STRETCH, cos(reach));
					float landing = 1.0 - smoothstep(foot + 0.1, foot + 0.1 + front.z * 0.6, tip.y);
					float2 heap = (p - float2(tip.x + 0.2, foot + front.z * 0.25)) / float2(0.3 + front.z * 0.55, 0.2 + front.z * 0.35);
					float thrown_up = max(1.0 - dot(heap, heap), 0.0) * landing * front.w * 6.0 * big * burst;
					total += thrown_up;
					lift += thrown_up * min(burst, 2.0) * 0.5;
					// and a front that has spent its lip goes on churning at the face
					float broken = smoothstep(0.02, 0.3, front.w) * (1.0 - smoothstep(0.45, 0.85, front.w));
					float2 churn = (p - float2(front.x + front.z * 0.7, foot + front.z * 0.35)) / float2(0.4 + front.z * 0.8, 0.2 + front.z * 0.4);
					total += max(1.0 - dot(churn, churn), 0.0) * broken * 4.0 * big * burst;
					// thrown a little faster than the wave itself runs
					momentum += (total - before) * sqrt(9.81 * max(front.z * 2.0, 0.2)) * 1.2;
				}

				return total;
			}

			// white water flung up where the sea strikes a rock, per second: a column over the cells that are struck, taller the
			// faster it came
			float splash_at(float u, float s, float y) {
				int2 cell = int2(int(u / compute.cell), int(s / compute.cell));
				float most = 0.0;

				for (int j = -1; j <= 1; j++) {
					for (int i = -1; i <= 1; i++) {
						int2 c = cell + int2(i, j) * 2;

						if (any(c < int2(0)) || any(c >= int2(compute.size))) continue;

						float4 hit = Cells(compute.hits).c[c.y * compute.size + c.x];

						if (hit.x <= 0.08) continue;

						float above = y - (hit.y - compute.sea_level);
						float height = clamp(dot(hit.zw, hit.zw) * 0.5, 0.6, 3.0);

						if (above < -0.2 || above > height) continue;

						float near = (i == 0 && j == 0) ? 1.0 : 0.6;
						most = max(most, hit.x * near * (1.0 - smoothstep(0.3, 1.0, above / height)));
					}
				}

				if (most <= 0.0) return 0.0;

				// in gouts
				float gout = value_noise2(float2(u * 1.9 + s * 0.7, compute.time * 2.6)) * 0.6 + value_noise2(float2(s * 3.7 - u, compute.time * 4.1)) * 0.4;
				return most * smoothstep(0.3, 0.7, gout) * 13.0;
			}

			struct MistImpacts_t { float4 c[]; }; typealias MistImpacts = Ptr<MistImpacts_t>;

			// white water a hard splash throws up, per second, as a struck rock does: a column over where it went in, as tall as
			// the water flies, while its drops are in the air
			float impact_splash_at(float u, float s, float y) {
				if (compute.impacts == 0) return 0.0;

				float2 toward = float2(-compute.axis.y, compute.axis.x);
				float2 ground = compute.origin + compute.axis * u + toward * s;
				float world_y = compute.sea_level + y;
				float total = 0.0;

				for (int n = 0; n < compute.impact_count; n++) {
					int i = (compute.impact_newest - n + ]] .. water_impacts.MAX .. [[) % ]] .. water_impacts.MAX .. [[;
					float4 c0 = MistImpacts(compute.impacts).c[i * ]] .. water_impacts.STRIDE .. [[];
					float4 c1 = MistImpacts(compute.impacts).c[i * ]] .. water_impacts.STRIDE .. [[ + 1];
					float4 c2 = MistImpacts(compute.impacts).c[i * ]] .. water_impacts.STRIDE .. [[ + 2];
					float t = compute.impact_time - c0.w;
					float spray = c2.w;

					if (spray < 1.0 || t <= 0.0 || t > ]] .. IMPACT_WINDOW .. [[) continue;

					float a = c1.y;
					float down = max(-c2.y, 0.0);
					float height = min(0.25 * down * down / 9.81 + a, 6.0);
					float above = world_y - c0.y;

					if (above < -0.2 || above > height) continue;

					float reach = a * (1.0 + 1.5 * sqrt(t));
					float r = length(ground - c0.xz);

					if (r > reach) continue;

					total += (spray - 0.8) * exp(-t / 0.6) * (1.0 - smoothstep(0.4, 1.0, r / reach)) * (1.0 - smoothstep(0.4, 1.0, above / height));
				}

				return total * 6.0;
			}

			void main() {
				int3 voxel = int3(thread_id);
				uint index = uint((voxel.z * MIST_NS + voxel.y) * MIST_NU + voxel.x);
				float u = (float(compute.box_u + voxel.x) + 0.5) * MIST_VOXEL;
				float s = (float(compute.box_s + voxel.y) + 0.5) * MIST_VOXEL;
				float y = MIST_FLOOR + (float(voxel.z) + 0.5) * MIST_VOXEL;
				float level = level_at(u, s);
				float lift = 0.0;
				float momentum = 0.0;
				float fed = source_at(u, s, y, lift, momentum);
				float splash = splash_at(u, s, y) + impact_splash_at(u, s, y);
				fed += splash;
				lift += splash * 0.5;
				float kept = 0.0;
				float carried = 0.0;

				if (compute.keep != 0) {
					// the air carries it along, settles it and stirs it
					float3 place = float3(u, s, y);
					float3 stir = float3(
						value_noise2(float2(place.y * 0.9 + compute.time * 0.5, place.z * 1.3)) - 0.5,
						value_noise2(float2(place.z * 1.1, place.x * 0.9 - compute.time * 0.4)) - 0.5,
						value_noise2(float2(place.x * 0.8 + 11.0, place.y * 0.8 + compute.time * 0.6)) - 0.5
					);
					float under = 0.0;
					float unused = 0.0;
					source_at(u, s, y - 0.5, under, unused);
					under += (splash_at(u, s, y - 0.5) + impact_splash_at(u, s, y - 0.5)) * 0.5;
					float3 here = float3(voxel) + 0.5 + float3(compute.shift_u, compute.shift_s, 0.0);
					// how fast what arrives here is going: looked for behind as well, or nothing would ever fly into clear air
					float3 behind = here - float3(0.0, 1.5, 0.0);
					float mass = mist_sample(MistValues(compute.source), here) + mist_sample(MistValues(compute.source), behind);
					float speed = mass > 0.002 ? (mist_sample(MistValues(compute.motion_source), here) + mist_sample(MistValues(compute.motion_source), behind)) / mass : 0.0;
					// the same gusts and swirls that rain and snow ride
					float2 toward = float2(-compute.axis.y, compute.axis.x);
					float2 ground = compute.origin + compute.axis * u + toward * s;
					float3 air = wind_at(float3(ground.x, compute.sea_level + y, ground.y), compute.wind, compute.wind_time) * ]] .. WIND_SHARE .. [[;
					float3 velocity = float3(dot(air.xz, compute.axis), dot(air.xz, toward) + speed, air.y - 0.7 + min(max(lift, under), 3.0) * 1.4) + stir * 2.0;
					float3 back = velocity * compute.dt / MIST_VOXEL;
					float3 from = here - back;
					float had = mist_sample(MistValues(compute.source), from);
					// thin mist goes fastest, so that it tears into shreds rather than fading as one
					kept = max(had * exp(-compute.dt / 1.7) - 0.06 * compute.dt, 0.0);
					// and the air slows it
					carried = had > 1e-5 ? mist_sample(MistValues(compute.motion_source), from) * (kept / had) * exp(-compute.dt / 1.5) : 0.0;
				}

				float unbounded = kept + fed * compute.dt;
				float value = min(unbounded, 1.0);
				float pushed = unbounded > 0.0 ? (carried + momentum * compute.dt) * (value / unbounded) : 0.0;

				// none of it under water
				value *= smoothstep(-0.25, 0.1, y - level);
				MistValues(compute.target).f[index] = value < 0.002 ? 0.0 : value;
				MistValues(compute.motion_target).f[index] = value < 0.002 ? 0.0 : pushed;
			}
		]],
	}
	coarsen = EasyPipelineCompute.New{
		Name = "surf_mist_coarse",
		LocalSize = {x = 8, y = 8, z = 1},
		Block = {
			{"source", "uint64_t"},
			{"target", "uint64_t"},
			Write = function(self, block)
				block.source = density[current]:GetDeviceAddress()
				block.target = coarse:GetDeviceAddress()
			end,
		},
		Shader = TYPES .. [[
			void main() {
				int3 cell = int3(thread_id);
				int3 low = max(cell * MIST_COARSE - 1, int3(0));
				int3 high = min(cell * MIST_COARSE + MIST_COARSE, int3(MIST_NU - 1, MIST_NS - 1, MIST_NY - 1));
				float most = 0.0;

				for (int z = low.z; z <= high.z; z++) {
					for (int y = low.y; y <= high.y; y++) {
						for (int x = low.x; x <= high.x; x++) {
							most = max(most, MistValues(compute.source).f[(z * MIST_NS + y) * MIST_NU + x]);
						}
					}
				}

				MistValues(compute.target).f[(cell.z * MIST_CS + cell.y) * MIST_CU + cell.x] = most;
			}
		]],
	}
	lighting = EasyPipelineCompute.New{
		Name = "surf_mist_light",
		LocalSize = {x = 8, y = 8, z = 1},
		Block = {
			{"source", "uint64_t"},
			{"target", "uint64_t"},
			{"sky", "uint64_t"},
			-- towards the sun: along the shore, towards it, up
			{"sun", "vec3"},
			Write = function(self, block)
				block.source = density[current]:GetDeviceAddress()
				block.target = light:GetDeviceAddress()
				block.sky = sky:GetDeviceAddress()
				block.sun[0], block.sun[1], block.sun[2] = input.sun_u, input.sun_s, input.sun_y
			end,
		},
		Shader = TYPES .. [[
			void main() {
				int3 voxel = int3(thread_id);
				uint index = uint((voxel.z * MIST_NS + voxel.y) * MIST_NU + voxel.x);
				float through = 1.0;
				float above = 1.0;

				if (MistValues(compute.source).f[index] > 0.0) {
					float depth = 0.0;
					float3 at = float3(voxel) + 0.5;

					for (int i = 0; i < 6; i++) {
						float3 p = at + compute.sun * (float(i) + 0.7) * 1.4;
						depth += mist_sample(MistValues(compute.source), p) * 1.4 * MIST_VOXEL;
					}

					through = exp(-depth * MIST_EXTINCTION);
					float overhead = 0.0;

					for (int i = 0; i < 5; i++) {
						overhead += mist_sample(MistValues(compute.source), at + float3(0.0, 0.0, (float(i) + 0.7) * 2.0)) * 2.0 * MIST_VOXEL;
					}

					above = exp(-overhead * MIST_EXTINCTION * 0.6);
				}

				MistValues(compute.target).f[index] = through;
				MistValues(compute.sky).f[index] = above;
			}
		]],
	}
end

function surf_mist.SetEnabled(value)
	enabled = value
	ready = ready and value
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

-- after breaker_lip.Update. camera is the position and forward direction in world x and z, sun the direction to it
function surf_mist.Update(cmd, sim, camera_x, camera_z, forward_x, forward_z, sun)
	local lips = breaker_lip.GetBuffer()

	if not enabled or not lips then return end

	if not advect then
		create()

		for _, buffer in ipairs{density[1], density[2], motion[1], motion[2]} do
			cmd:FillBuffer(buffer, 0, BYTES, 0)
		end

		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	end

	local dt = math.clamp(sim.time - (last_time or sim.time), 0, 0.05)
	-- world to patch: along the shore, and towards it
	local axis_x, axis_z = sim.axis_x, sim.axis_z

	local function to_patch(x, z)
		return x * axis_x + z * axis_z, z * axis_x - x * axis_z
	end

	local ahead_x, ahead_z = camera_x + forward_x * 22, camera_z + forward_z * 22
	local u, s = to_patch(ahead_x - sim.min_x, ahead_z - sim.min_z)
	local box_u = math.floor(u / VOXEL - NU / 2 + 0.5)
	local box_s = math.floor(s / VOXEL - NS / 2 + 0.5)

	-- it is left where it is until the view has moved a few metres
	if
		last_box and
		math.abs(box_u - last_box.u) < 16 and
		math.abs(box_s - last_box.s) < 16
	then
		box_u, box_s = last_box.u, last_box.s
	end

	local keep, shift_u, shift_s = 0, 0, 0

	if last_box and last_box.axis_x == axis_x and last_box.axis_z == axis_z then
		local moved_u, moved_s = to_patch(sim.min_x - last_box.min_x, sim.min_z - last_box.min_z)
		keep = 1
		shift_u = box_u - last_box.u + moved_u / VOXEL
		shift_s = box_s - last_box.s + moved_s / VOXEL
	end

	if last_time and dt == 0 and keep == 1 and shift_u == 0 and shift_s == 0 then
		return
	end

	last_time = sim.time
	last_box = {
		u = box_u,
		s = box_s,
		min_x = sim.min_x,
		min_z = sim.min_z,
		axis_x = axis_x,
		axis_z = axis_z,
	}
	-- the detail is carried faster in a gust and slower in a lull
	local mean = atmosphere.GetWind()
	local gust = 1 + wind_field.GUST * wind_field.GetGust(camera_x, camera_z, atmosphere.GetWindTime(), mean)
	local wind_u, wind_s = to_patch(mean.x, mean.z)
	drift_u = drift_u + wind_u * gust * WIND_SHARE * dt
	drift_s = drift_s + wind_s * gust * WIND_SHARE * dt
	input.sim = sim
	input.lips = lips
	input.dt = dt
	input.box_u, input.box_s = box_u, box_s
	input.shift_u, input.shift_s = shift_u, shift_s
	input.keep = keep
	input.sun_u, input.sun_s = to_patch(sun.x, sun.z)
	input.sun_y = sun.y
	local slot = render.GetCurrentFrame() or 1
	current = 3 - current
	gpu_timing.BeginScope(cmd, "surf mist")
	advect:Dispatch(cmd, NU / 8, NS / 8, NY, slot)
	barrier(cmd)
	coarsen:Dispatch(cmd, CU / 8, CS / 8, CY, slot)
	lighting:Dispatch(cmd, NU / 8, NS / 8, NY, slot)
	barrier(cmd)
	gpu_timing.EndScope(cmd, "surf mist")
	ready = true
end

function surf_mist.GetFields()
	return {
		{"mist_density", "uint64_t"},
		{"mist_light", "uint64_t"},
		{"mist_sky", "uint64_t"},
		{"mist_coarse", "uint64_t"},
		-- the box's corner in the patch (along the shore, towards it) and whether there is one
		{"mist_box", "vec4"},
		{"mist_drift", "vec4"},
	}
end

function surf_mist.WriteBlock(self, block)
	if not ready then
		block.mist_box[2] = 0
		return
	end

	block.mist_density = density[current]:GetDeviceAddress()
	block.mist_light = light:GetDeviceAddress()
	block.mist_sky = sky:GetDeviceAddress()
	block.mist_coarse = coarse:GetDeviceAddress()
	block.mist_box[0], block.mist_box[1] = last_box.u * VOXEL, last_box.s * VOXEL
	block.mist_box[2], block.mist_box[3] = 1, 0
	block.mist_drift[0], block.mist_drift[1] = drift_u, drift_s
	block.mist_drift[2], block.mist_drift[3] = 0, 0
end

-- for the water pass. To follow nearshore_world.GetGLSL and planet.GLSL
function surf_mist.GetGLSL(block_name)
	return (
		TYPES .. [[
		float mist_hash(int3 p) {
			uint3 q = uint3(p) * uint3(1597334673u, 3812015801u, 2798796415u);
			return float((q.x ^ q.y ^ q.z) * 1597334673u) * (1.0 / 4294967295.0);
		}

		float mist_noise(float3 p) {
			int3 i = int3(floor(p));
			float3 f = p - float3(i);
			f = f * f * (3.0 - 2.0 * f);
			float low = lerp(
				lerp(mist_hash(i), mist_hash(i + int3(1, 0, 0)), f.x),
				lerp(mist_hash(i + int3(0, 1, 0)), mist_hash(i + int3(1, 1, 0)), f.x),
				f.y
			);
			float high = lerp(
				lerp(mist_hash(i + int3(0, 0, 1)), mist_hash(i + int3(1, 0, 1)), f.x),
				lerp(mist_hash(i + int3(0, 1, 1)), mist_hash(i + int3(1, 1, 1)), f.x),
				f.y
			);
			return lerp(low, high, f.z);
		}

		// how much of the sun gets through the spray to a place at the water
		float surf_mist_shade(float3 position, float3 sun) {
			if ($B.mist_box.z <= 0.0 || $B.near_surface_tex < 0 || sun.y <= 0.0) return 1.0;

			float2 axis = $B.near_axis.xy;
			float3 from = float3(nearshore_local(position.xz), position.y + planet_drop(position.xz) - $B.near_axis.z);
			float3 toward = float3(dot(sun.xz, axis), dot(sun.xz, float2(-axis.y, axis.x)), sun.y);
			float3 low = float3($B.mist_box.xy, MIST_FLOOR);
			float2 reach = from.xy - low.xy;

			if (any((reach < float2(-4.0))) || reach.x > float(MIST_NU) * MIST_VOXEL + 4.0 || reach.y > float(MIST_NS) * MIST_VOXEL + 4.0) return 1.0;

			MistValues values = MistValues($B.mist_density);
			float depth = 0.0;

			for (int i = 0; i < 8; i++) {
				float t = 0.2 + float(i) * 0.55;
				depth += mist_sample(values, (from + toward * t - low) / MIST_VOXEL) * 0.55;
			}

			return exp(-depth * MIST_EXTINCTION * 0.8 * $B.near_axis.w);
		}

		// marches the box up to limit. sun_light and ambient light it; returns what it adds, and what of the background is left
		float3 trace_surf_mist(float3 origin, float3 ray, float limit, float jitter, float3 sun_light, float3 ambient, float3 sun, out float left, out float depth) {
			left = 1.0;
			depth = -1.0;

			if ($B.mist_box.z <= 0.0 || $B.near_surface_tex < 0) return float3(0.0);

			// the ray in the patch: along the shore, towards it, above sea level
			float2 axis = $B.near_axis.xy;
			float3 from = float3(nearshore_local(origin.xz), origin.y + planet_drop(origin.xz) - $B.near_axis.z);
			float3 speed = float3(dot(ray.xz, axis), dot(ray.xz, float2(-axis.y, axis.x)), ray.y);
			float3 low = float3($B.mist_box.xy, MIST_FLOOR);
			float3 size = float3(float(MIST_NU), float(MIST_NS), float(MIST_NY)) * MIST_VOXEL;
			float t = 0.0;
			float end = limit;

			for (int i = 0; i < 3; i++) {
				float inverse = 1.0 / (abs(speed[i]) > 1e-5 ? speed[i] : 1e-5);
				float a = (low[i] - from[i]) * inverse;
				float b = (low[i] + size[i] - from[i]) * inverse;
				t = max(t, min(a, b));
				end = min(end, max(a, b));
			}

			if (t >= end) return float3(0.0);

			float toward = dot(ray, sun);
			// scattered mostly onwards, so it glows against the sun
			// with a sharper part forward that rims it, and a little back
			float phase = ((1.0 - 0.56) / pow(1.56 - 1.5 * toward, 1.5) * 0.6 + (1.0 - 0.09) / pow(1.09 + 0.6 * toward, 1.5) * 0.4) * 0.25 / PI;
			float3 sun_step = float3(dot(sun.xz, $B.near_axis.xy), dot(sun.xz, float2(-$B.near_axis.y, $B.near_axis.x)), sun.y);
			float3 added = float3(0.0);
			float wrap = clamp((sun.y + 0.4) / 1.4, 0.0, 1.0) / PI;
			MistValues values = MistValues($B.mist_density);
			t += jitter * 0.2;
			// how much of the sun the rocks and the land let through to it, looked up again every metre or so of cloud
			float sunlit = 1.0;
			float sunlit_at = -1e9;

			MistValues coarse = MistValues($B.mist_coarse);

			for (int i = 0; i < 160 && t < end && left > 0.03; i++) {
				float step = 0.2 + t * 0.004;
				float3 p = from + speed * t;
				float3 g = (p - low) / MIST_VOXEL;
				int3 cell = clamp(int3(floor(g / float(MIST_COARSE))), int3(0), int3(MIST_CU - 1, MIST_CS - 1, MIST_CY - 1));

				// nothing in this block: on to where the ray leaves it, a little past, without a step taken
				if (coarse.f[(cell.z * MIST_CS + cell.y) * MIST_CU + cell.x] <= 0.004) {
					float leave = end;

					for (int axis = 0; axis < 3; axis++) {
						if (abs(speed[axis]) < 1e-5) continue;
						float side = (float(cell[axis] + (speed[axis] > 0.0 ? 1 : 0)) * float(MIST_COARSE)) * MIST_VOXEL + low[axis];
						leave = min(leave, (side - from[axis]) / speed[axis]);
					}

					t = max(leave, t) + 0.01;
					continue;
				}

				float value = mist_sample(values, g);

				if (value > 0.004) {
					// shreds and clots that drift with it
					float3 q = float3(p.x - $B.mist_drift.x, p.y - $B.mist_drift.y, p.z + 0.35 * $B.time);
					// pulled into wisps, so that no edge stays round
					q += (float3(mist_noise(q * 1.3 + 31.0), mist_noise(q * 1.3 + 47.0), mist_noise(q * 1.3 + 59.0)) - 0.5) * 0.9;
					float raw = value;
					// each size moving its own way, so that it churns instead of sliding past as one picture
					float noise = mist_noise(q * 1.7) * 0.45 + mist_noise(q * 4.9 + 17.0 + float3(0.7, -0.4, -1.1) * $B.time) * 0.33 + mist_noise(q * 14.0 + 5.0 + float3(-1.9, 1.3, -2.3) * $B.time) * 0.22;
					value = saturate((value * 1.3 - (1.0 - noise) * 1.2 + 0.25) * 2.6) * saturate(value * 6.0);
					// the fringe is grainy: clots of drops about the body of it
					value = max(value, smoothstep(0.7, 0.86, mist_noise(q * 19.0)) * smoothstep(0.015, 0.2, raw) * (1.0 - smoothstep(20.0, 45.0, t)) * 0.7);
					// no hard walls at the sides of the box
					float2 edge = min(g.xy, float2(float(MIST_NU), float(MIST_NS)) - g.xy);
					value *= smoothstep(0.0, 12.0, min(edge.x, edge.y)) * $B.near_axis.w;

					if (value > 0.0) {
						float lit = mist_sample(MistValues($B.mist_light), g);
						// drops too fine to see one by one: specks in the body of it
						float speck = smoothstep(0.72, 0.92, mist_noise(q * 31.0));
						// the puffs within it, too small for the voxels: what has more of them towards the sun is in their shade
						float puff = clamp((mist_noise(q * 2.2 + 5.0) - mist_noise((q + sun_step * 0.22) * 2.2 + 5.0)) * 2.2, -0.8, 0.8);
						float direct = lit * (1.0 + puff);
						float open_sky = mist_sample(MistValues($B.mist_sky), g);
						if (t - sunlit_at > 0.8) {
							sunlit = get_water_sun_visibility(origin + ray * t, sun);
							sunlit_at = t;
						}

						float3 color = sun_light * sunlit * (wrap * lerp(0.08, 1.35, saturate(direct)) + phase * direct + speck * lit * 0.12) + ambient * lerp(0.4, 1.05, open_sky);
						float keeps = exp(-value * MIST_EXTINCTION * step);
						added += left * (1.0 - keeps) * color * 0.92;
						left *= keeps;

						if (depth < 0.0 && left < 0.85) depth = t;
					}
				}

				t += step;
			}

			return added;
		}
	]]
	):gsub("%$B", block_name)
end

return surf_mist
