-- the height of the ground as the scene has it, found by casting rays down into it, so that the surf meets whatever
-- stands in the water: terrain, rocks, quays. What lets light through (leaves) is passed by
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local scene_bed = {}
-- what stands this far above the sea is a wall to the water, what hangs higher is passed under
local CLEAR = 6
-- rays start here above the sea
local TOP = 80
local REACH = 120
-- what stands higher than this over the sea is looked under, and the clear height that makes it a roof and not a block
local LOW = 1.0
local ROOM = 2.0
-- over water a deck is looked under with much less than that: the water goes under it however low it stands
local ROOM_OVER_WATER = 0.5
-- open air this high over the sea, under what is seen from above, means the water goes under it
local WASH = 0.1
local MISS = -1e9
-- frames until the gpu is sure to be done
local LATENCY = 4
local BINDING_SCENE = 0
local pipeline, buffer, capacity, pending

function scene_bed.IsSupported()
	return render.GetDevice().ray_query_supported
end

function scene_bed.IsBusy()
	return pending ~= nil
end

local function create()
	pipeline = EasyPipelineCompute.New{
		Name = "scene_bed",
		LocalSize = {x = 8, y = 8, z = 1},
		DescriptorSets = {
			{
				type = "acceleration_structure_khr",
				binding_index = BINDING_SCENE,
				stageFlags = "compute",
				set_index = 0,
			},
		},
		Block = {
			{"target", "uint64_t"},
			{"origin", "vec2"},
			{"spacing", "float"},
			{"sea_level", "float"},
			{"count", "int"},
			Write = function(self, block)
				block.target = buffer:GetDeviceAddress()
				block.origin[0], block.origin[1] = pending.min_x, pending.min_z
				block.spacing = pending.spacing
				block.sea_level = pending.sea_level
				block.count = pending.count
			end,
		},
		Shader = [[
			[vk::binding(]] .. BINDING_SCENE .. [[, 0)] RaytracingAccelerationStructure scene_tlas;

			struct Heights_t { float f[]; }; typealias Heights = Ptr<Heights_t>;

			static const float CLEAR = ]] .. CLEAR .. [[.0;
			static const float TOP = ]] .. TOP .. [[.0;
			static const float REACH = ]] .. REACH .. [[.0;
			static const float LOW = ]] .. LOW .. [[;
			static const float ROOM = ]] .. ROOM .. [[;
			static const float ROOM_OVER_WATER = ]] .. ROOM_OVER_WATER .. [[;
			static const float WASH = ]] .. WASH .. [[;

			// the first solid thing along a ray: how far, and which side of it
			bool cast(float3 from, float3 dir, float reach, out float distance, out bool front) {
				RayDesc ray;
				ray.Origin = from;
				ray.TMin = 0.0;
				ray.Direction = dir;
				ray.TMax = reach;
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene_tlas, RAY_FLAG_CULL_NON_OPAQUE, ]] .. string.format("0x%02X", instances.MASK_SOLID) .. [[, ray);

				while (query.Proceed()) {}

				distance = 0.0;
				front = false;

				if (query.CommittedStatus() == COMMITTED_NOTHING) return false;

				distance = query.CommittedRayT();
				front = query.CommittedTriangleFrontFace();
				return true;
			}

			// whether the first face left on the way up is of something that was entered on the way there. A floor over open air
			// is left so. From inside the ground the first one left is the ground's own, which has no underside. All faces are
			// asked for, as of faces that touch (a floor on its joists) a closest hit finds only one
			bool is_open_below(float3 from, float reach, bool outside) {
				RayDesc ray;
				ray.Origin = from;
				ray.TMin = 0.0;
				ray.Direction = float3(0.0, 1.0, 0.0);
				ray.TMax = reach;
				RayQuery<RAY_FLAG_NONE> leaving;
				leaving.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_NON_OPAQUE, ]] .. string.format("0x%02X", instances.MASK_SOLID) .. [[, ray);
				float left = reach;
				uint left_instance = 0;

				while (leaving.Proceed()) {
					if (leaving.CandidateTriangleFrontFace() != outside && leaving.CandidateTriangleRayT() < left) {
						left = leaving.CandidateTriangleRayT();
						left_instance = leaving.CandidateInstanceIndex();
					}
				}

				if (left == reach) return true;

				ray.TMax = left;
				RayQuery<RAY_FLAG_NONE> entering;
				entering.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_NON_OPAQUE, ]] .. string.format("0x%02X", instances.MASK_SOLID) .. [[, ray);

				while (entering.Proceed()) {
					if (entering.CandidateTriangleFrontFace() == outside && entering.CandidateInstanceIndex() == left_instance) return true;
				}

				return false;
			}

			void main() {
				int2 p = int2(thread_id.xy);

				if (p.x >= compute.count || p.y >= compute.count) return;

				float2 xz = compute.origin + float2(p) * compute.spacing;
				float height = ]] .. string.format("%.1e", MISS) .. [[;
				float distance;
				bool outside;
				bool hangs = false;

				if (cast(float3(xz.x, compute.sea_level + TOP, xz.y), float3(0.0, -1.0, 0.0), REACH, distance, outside)) {
					height = compute.sea_level + TOP - distance;

					// a roof or the crown of a tree stands over open ground: from just under its surface a ray down that finds the
					// ground a man's height lower, from outside it, has passed under something, and the ground is what the water meets
					for (int layer = 0; layer < 3; layer++) {
						if (height < compute.sea_level + LOW) break;

						float under;
						bool lower_side;
						float3 start = float3(xz.x, height - 0.3, xz.y);

						if (!cast(start, float3(0.0, -1.0, 0.0), REACH, under, lower_side)) {
							// nothing solid below. Under the surface of ground that is so, but from the open air under a deck, which
							// looks up to the outside of it, there is no ground in the scene here at all, and the water is not kept off
							float above;
							bool above_side;
							hangs = cast(start, float3(0.0, 1.0, 0.0), 1.0, above, above_side) && above_side == outside;
							break;
						}

						// the way the first hit faced up is what outside means, whichever way the scene winds its triangles
						if (lower_side != outside) break;

						// a roof leaves a man's height over dry ground, a pier deck only has to stand clear of the water it is over
						bool over_water = start.y - under < compute.sea_level + 0.2;

						if (under + 0.3 < (over_water ? ROOM_OVER_WATER : ROOM)) break;

						height = start.y - under;
					}

					// looking under from the top stops in a floor thicker than the step below its surface (planks on joists, a beam),
					// and in what stands on a deck over water. So it is also looked from just over the sea: from open air there, the
					// ground is what is below, and from inside something solid it reaches no higher than the way out of it
					if (!hangs && height > compute.sea_level + WASH) {
						float3 from = float3(xz.x, compute.sea_level + WASH, xz.y);
						float other;
						bool side;

						if (cast(from, float3(0.0, 1.0, 0.0), TOP, other, side)) {
							if (side != outside) {
								height = min(height, from.y + other);
							} else if (is_open_below(from, TOP, outside)) {
								bool below = cast(from, float3(0.0, -1.0, 0.0), REACH, other, side) && side == outside;
								height = below ? from.y - other : ]] .. string.format("%.1e", MISS) .. [[;
							}
						}
					}

					if (hangs) height = ]] .. string.format("%.1e", MISS) .. [[;

					// something high up: either it stands there, or it hangs over what is below
					if (height > compute.sea_level + CLEAR && !hangs) {
						float3 from = float3(xz.x, compute.sea_level + CLEAR, xz.y);
						float other;
						bool side;
						// from inside a solid the way up meets the back of it
						bool inside = cast(from, float3(0.0, 1.0, 0.0), TOP, other, side) && side != outside;

						if (inside) {
							height = from.y;
						} else {
							// with nothing below either it is inside the ground, which has no underside
							height = cast(from, float3(0.0, -1.0, 0.0), REACH, other, side) ? from.y - other : from.y;
						}
					}
				}

				Heights(compute.target).f[p.y * compute.count + p.x] = height;
			}
		]],
	}
end

-- ask for the square at min_x, min_z with sides this long, sampled spacing apart. callback(get) comes a few frames
-- later, get(x, z) being the height there, or nil where nothing was hit
function scene_bed.Request(min_x, min_z, side, spacing, sea_level, callback)
	assert(not pending, "one at a time")
	pending = {
		min_x = min_x,
		min_z = min_z,
		spacing = spacing,
		sea_level = sea_level,
		count = math.ceil(side / spacing) + 1,
		callback = callback,
	}
end

local function finish()
	local request = pending
	pending = nil
	local count = request.count
	local data = ffi.new("float[?]", count * count)
	ffi.copy(data, buffer:Map(), count * count * 4)
	local min_x, min_z, spacing = request.min_x, request.min_z, request.spacing
	local floor, min, max = math.floor, math.min, math.max

	local function get(x, z)
		local u = min(max((x - min_x) / spacing, 0), count - 1.001)
		local v = min(max((z - min_z) / spacing, 0), count - 1.001)
		local i, j = floor(u), floor(v)
		local fx, fz = u - i, v - j
		local at = j * count + i
		local a, b, c, d = data[at], data[at + 1], data[at + count], data[at + count + 1]

		if a <= MISS or b <= MISS or c <= MISS or d <= MISS then
			local near = data[(fz < 0.5 and j or j + 1) * count + (fx < 0.5 and i or i + 1)]
			return near > MISS and near or nil
		end

		return (a * (1 - fx) + b * fx) * (1 - fz) + (c * (1 - fx) + d * fx) * fz
	end

	request.callback(get)
end

-- once a frame, outside a render pass
function scene_bed.Update(cmd)
	if not pending then return end

	if pending.wait then
		pending.wait = pending.wait - 1

		if pending.wait <= 0 then finish() end

		return
	end

	if not pipeline then create() end

	local bytes = pending.count * pending.count * 4

	if not capacity or capacity < bytes then
		capacity = bytes
		buffer = render.CreateBuffer{
			byte_size = bytes,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent", "host_cached"},
			label = "scene bed",
		}
	end

	local slot = render.GetCurrentFrame() or 1
	pipeline:UpdateDescriptorSet("acceleration_structure_khr", slot, BINDING_SCENE, 0, scene_rt.GetBuiltTLAS(cmd))
	local groups = math.ceil(pending.count / 8)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	pipeline:Dispatch(cmd, groups, groups, 1, slot)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	pending.wait = LATENCY
end

return scene_bed
