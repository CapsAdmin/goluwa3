local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local system = import("goluwa/system.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local cloth_solver = import("goluwa/render3d/cloth/solver.lua")
local weight_slopes = import("goluwa/render3d/animation/weight_slopes.lua")
local morph_data = import("goluwa/render3d/animation/morph_data.lua")
local lod = import("goluwa/render3d/model/lod.lua")
-- these need this file
local render3d, instances, strands
local skinning = {}
skinning.MAX_JOBS = 4096
skinning.MAX_MATRIX_FLOATS = 12 * 65536
skinning.RING = 4
-- what a rig has of its two eyes, see SkinEye in the shader
skinning.EYE_FLOATS = 24
-- how much cloth is pressed together, as a share of its length, before it shows, and the most that is drawn
skinning.PRESSED_FROM = 0.04
skinning.PRESSED_MOST = 0.3
local LOCAL_SIZE = 64
local ROW = 65535
local Job = ffi.typeof([[struct {
	uint32_t bind[2];
	uint32_t destination[2];
	uint32_t previous[2];
	uint32_t bones[2];
	uint32_t matrices[2];
	uint32_t morph_ranges[2];
	uint32_t morph_entries[2];
	uint32_t morph_weights[2];
	uint32_t slopes[2];
	uint32_t eyes[2];
	uint32_t sheet[2];
	uint32_t sheet_vertices[2];
	uint32_t count;
	uint32_t group_start;
	uint32_t first;
	float snap;
	float sheet_share;
	uint32_t unused;
}]])
local JobPtr = ffi.typeof("$ *", Job)
local uint64_ptr = ffi.typeof("uint64_t *")
local FloatPtr = ffi.typeof("float *")
local queue = {}
local queued_count = 0
local buffers = nil
local pipeline = nil
skinning.updated = {}
-- rigs with parts that were left out while they were posed, as no view showed their level of detail
local stale_rigs = {}
-- how much sooner a level is posed than it is shown, as a share of the distance it begins or ends at: the camera moves on after this, and
-- a part has no motion in the first frame it is posed again
skinning.LEVEL_MARGIN = 0.08
local job_base = 0
local frame_stamp = -1
local frame_jobs = 0
local frame_floats = 0
local job_count = 0
local group_count = 0

local function get_buffers()
	if buffers then return buffers end

	buffers = {
		jobs = render.CreateBuffer{
			byte_size = ffi.sizeof(Job) * skinning.MAX_JOBS * skinning.RING,
			buffer_usage = {"storage_buffer"},
			memory_property = {"host_visible", "host_coherent"},
			label = "skinning jobs",
		},
		matrices = render.CreateBuffer{
			byte_size = skinning.MAX_MATRIX_FLOATS * 4 * skinning.RING,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "skinning matrices",
		},
	}
	buffers.job_data = ffi.cast(JobPtr, buffers.jobs:Map())
	buffers.matrix_data = ffi.cast(FloatPtr, buffers.matrices:Map())
	buffers.matrix_address = buffers.matrices:GetDeviceAddress()
	return buffers
end

local skinning_pipeline = pipeline_registry.Register{
	Name = "skinning",
	Group = "animation",
	Create = function()
		return EasyPipelineCompute.New{
			Name = "skinning",
			DescriptorSetCount = 1,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			DescriptorSets = {
				{
					type = "storage_buffer",
					binding_index = 0,
					stageFlags = "compute",
					set_index = 0,
					args = function()
						local jobs = get_buffers().jobs
						return {jobs, jobs.size}
					end,
				},
			},
			Block = {{"job_base", "int"}, {"job_count", "int"}, {"group_count", "int"}},
			Write = function(self, block)
				block.job_base = job_base
				block.job_count = job_count
				block.group_count = group_count
				return block
			end,
			Shader = [[
			static const float PRESSED_FROM = ]] .. skinning.PRESSED_FROM .. [[;
			static const float PRESSED_MOST = ]] .. skinning.PRESSED_MOST .. [[;
			struct SkinBind_t { float v[]; }; typealias SkinBind = Ptr<SkinBind_t>;
			struct SkinDestination_t { float v[]; }; typealias SkinDestination = Ptr<SkinDestination_t>;
			struct SkinPrevious_t { float v[]; }; typealias SkinPrevious = Ptr<SkinPrevious_t>;
			struct SkinBone {
				// 16 bits for each of four, and the first weight is what the others leave
				uint2 indices;
				uint2 weights;
			};
			struct SkinBones_t { SkinBone b[]; }; typealias SkinBones = Ptr<SkinBones_t>;
			struct SkinMatrices_t { float m[]; }; typealias SkinMatrices = Ptr<SkinMatrices_t>;
			struct MorphRanges_t { uint2 r[]; }; typealias MorphRanges = Ptr<MorphRanges_t>;
			struct MorphEntry {
				float3 delta;
				float3 normal_delta;
				uint entry_side;
				// how far the skin is stretched there, or pressed together below 0
				float wrinkle;
			};
			struct MorphEntries_t { MorphEntry e[]; }; typealias MorphEntries = Ptr<MorphEntries_t>;
			struct MorphWeights_t { float w[]; }; typealias MorphWeights = Ptr<MorphWeights_t>;
			// four bones of 8 bits, how much it gives way as a half float, and three half floats for each bone (weight_slopes.lua)
			struct WeightSlopes_t { uint w[]; }; typealias WeightSlopes = Ptr<WeightSlopes_t>;
			// what is below the lids: where an eyeball is and its radius, where it looks and how high its cornea is, and where it looks
			// at rest and how far its cornea reaches (Rig:SetEyeAngles)
			struct SkinEye {
				float4 ball;
				float4 look;
				float4 rest;
			};
			struct SkinEyes_t { SkinEye e[]; }; typealias SkinEyes = Ptr<SkinEyes_t>;
			// how the points of a simulated cloth have turned and moved (worn_sheet.lua), and which three of them a vertex goes with:
			// their numbers, how much it moves at all, and how much of each, 16 bits each
			struct SheetFrames_t { float4 v[]; }; typealias SheetFrames = Ptr<SheetFrames_t>;
			struct SheetVertices_t { uint4 v[]; }; typealias SheetVertices = Ptr<SheetVertices_t>;
			struct SkinJob {
				uint2 bind;
				uint2 destination;
				uint2 previous;
				uint2 bones;
				uint2 matrices;
				uint2 morph_ranges;
				uint2 morph_entries;
				uint2 morph_weights;
				uint2 slopes;
				uint2 eyes;
				uint2 sheet;
				uint2 sheet_vertices;
				uint count;
				uint group_start;
				uint first;
				float snap;
				float sheet_share;
				uint unused;
			};
			[vk::binding(0, 0)] StructuredBuffer<SkinJob, ScalarDataLayout> jobs;

			]] .. vertex_layout.BuildGlslAccessors("skin_bind", "SkinBind") .. vertex_layout.BuildGlslAccessors("skin_destination", "SkinDestination", true) .. [[

			float4x3 skin_matrix(SkinMatrices matrices, uint bone) {
				uint o = bone * 12u;
				return transpose(float3x4(
					matrices.m[o], matrices.m[o + 1u], matrices.m[o + 2u], matrices.m[o + 3u],
					matrices.m[o + 4u], matrices.m[o + 5u], matrices.m[o + 6u], matrices.m[o + 7u],
					matrices.m[o + 8u], matrices.m[o + 9u], matrices.m[o + 10u], matrices.m[o + 11u]
				));
			}

			// how much shorter something of length 1 has become, or longer if below 0, as it is drawn: a little of it is only
			// the cloth giving way, and a lot of it goes into folds that are too large to draw
			float get_pressed(float squared) {
				float by = 1.0 - sqrt(max(squared, 0.0));

				if (by < 0.0) return by;

				return PRESSED_MOST * (1.0 - exp(-max(by - PRESSED_FROM, 0.0) / PRESSED_MOST));
			}

			// how much the cornea lifts the lids at a way out of the eye, in radii, and how that changes along the eyeball. The curve is
			// that of eye.GetCornea
			float4 get_lift(float3 way, float3 look, float height, float reach) {
				float c = clamp(dot(way, look), -1.0, 1.0);
				float x = acos(c) / reach;

				if (x >= 1.0) return float4(0.0);

				float rest = 1.0 - x * x;
				float3 toward = look - way * c;
				float size = length(toward);
				float slope = 6.0 * height * x * rest * rest / reach;
				return float4(size > 1e-4 ? toward / size * slope : float3(0.0), height * rest * rest * rest);
			}

			// the lids lie on the cornea, which goes along below them as the eye turns. They are made for one that looks straight ahead
			void lift_lids(SkinEye eye, inout float3 position, inout float3 normal) {
				float3 way = position - eye.ball.xyz;
				float radius = eye.ball.w;
				float far = length(way);

				if (far > radius * 1.6 || far < radius * 0.5) return;

				way /= far;
				float4 lift = get_lift(way, eye.look.xyz, eye.look.w, eye.rest.w) - get_lift(way, eye.rest.xyz, eye.look.w, eye.rest.w);

				if (lift.w <= 0.0) return;

				// what is further out hardly gives way
				lift *= 1.0 - smoothstep(0.12, 0.6, far / radius - 1.0);
				position += way * lift.w * radius;
				normal -= lift.xyz * max(dot(normal, way), 0.0);
			}

			void main() {
				uint flat_group = workgroup_id.y * ]] .. ROW .. [[u + workgroup_id.x;

				if (flat_group >= uint(compute.group_count)) return;

				uint low = 0u;
				uint high = uint(compute.job_count);

				while (high - low > 1u) {
					uint middle = (low + high) / 2u;

					if (jobs[uint(compute.job_base) + middle].group_start <= flat_group) low = middle; else high = middle;
				}

				SkinJob job = jobs[uint(compute.job_base) + low];
				uint i = (flat_group - job.group_start) * ]] .. LOCAL_SIZE .. [[u + workgroup_thread_id.x;

				if (i >= job.count) return;

				SkinBind bind = SkinBind(packUint2x32(job.bind));
				SkinDestination destination = SkinDestination(packUint2x32(job.destination));
				SkinBone bone = SkinBones(packUint2x32(job.bones)).b[i];
				SkinMatrices matrices = SkinMatrices(packUint2x32(job.matrices));
				float w1 = float(bone.weights.x >> 16u) / 65535.0;
				float w2 = float(bone.weights.y & 0xFFFFu) / 65535.0;
				float w3 = float(bone.weights.y >> 16u) / 65535.0;
				float4x3 m = skin_matrix(matrices, bone.indices.x & 0xFFFFu) * (1.0 - w1 - w2 - w3);

				if (w1 > 0.0) m += skin_matrix(matrices, bone.indices.x >> 16u) * w1;
				if (w2 > 0.0) m += skin_matrix(matrices, bone.indices.y & 0xFFFFu) * w2;
				if (w3 > 0.0) m += skin_matrix(matrices, bone.indices.y >> 16u) * w3;

				float3 position = skin_bind_position(bind, i);
				float3 normal = skin_bind_normal(bind, i);
				float3 tangent = skin_bind_tangent(bind, i).xyz;

				float wrinkle = 0.0;

				if (job.morph_ranges.x != 0u || job.morph_ranges.y != 0u) {
					uint2 range = MorphRanges(packUint2x32(job.morph_ranges)).r[i];
					MorphEntries entries = MorphEntries(packUint2x32(job.morph_entries));
					MorphWeights weights = MorphWeights(packUint2x32(job.morph_weights));

					for (uint k = range.x; k < range.x + range.y; k++) {
						MorphEntry entry = entries.e[k];
						uint index = entry.entry_side >> 8u;
						float w1 = weights.w[index * 2u];
						float w2 = weights.w[index * 2u + 1u];
						float w = w1 + (w2 - w1) * float(entry.entry_side & 255u) / 255.0;
						position += entry.delta * w;
						normal += entry.normal_delta * w;
						wrinkle += entry.wrinkle * w;
					}
				}

				if (any(job.eyes != uint2(0u))) {
					SkinEyes eyes = SkinEyes(packUint2x32(job.eyes));

					for (uint k = 0u; k < 2u; k++) lift_lids(eyes.e[k], position, normal);
				}

				float3 rest = position;
				position = mul(float4(position, 1.0), m);
				// one minus the other is what material/wrinkle_maps.lua takes, whatever the vertex color is
				uint pressed = packSnorm4x8(float4(wrinkle, -wrinkle, 0.0, 0.0));

				if (any(job.slopes != uint2(0u))) {
					WeightSlopes slopes = WeightSlopes(packUint2x32(job.slopes));
					float3 across = cross(normal, tangent) * skin_bind_tangent(bind, i).w;
					// what a step along the tangent and across it has become
					float3 u = mul(tangent, float3x3(m));
					float3 v = mul(across, float3x3(m));

					for (uint k = 0u; k < 4u; k++) {
						uint h = i * 16u + 4u + k * 3u;
						float3 slope;

						for (uint c = 0u; c < 3u; c++) slope[c] = unpackHalf2x16ToFloat(slopes.w[(h + c) >> 1u])[(h + c) & 1u];

						if (all(slope == float3(0.0))) continue;

						uint index = (slopes.w[i * 8u] >> (k * 8u)) & 0xFFu;
						float3 to = mul(float4(rest, 1.0), skin_matrix(matrices, index)) - position;
						u += to * dot(slope, tangent);
						v += to * dot(slope, across);
					}

					float uu = dot(u, u);
					float vv = dot(v, v);
					float uv = dot(u, v);
					float give = unpackHalf2x16ToFloat(slopes.w[i * 8u + 1u]).x;
					pressed = packSnorm4x8(float4(get_pressed(uu), get_pressed((uu + vv) * 0.5 + uv), get_pressed(vv), get_pressed((uu + vv) * 0.5 - uv)) * 2.0 * give);
				}

				normal = normalize(mul(normal, float3x3(m)) + 1e-20);
				tangent = normalize(mul(tangent, float3x3(m)) + 1e-20);

				if (job.sheet_share > 0.0) {
					uint4 near = SheetVertices(packUint2x32(job.sheet_vertices)).v[i];
					float share = float(near.y >> 16u) / 65535.0 * job.sheet_share;

					if (share > 0.0) {
						SheetFrames frames = SheetFrames(packUint2x32(job.sheet));
						uint3 points = uint3(near.x & 0xFFFFu, near.x >> 16u, near.y & 0xFFFFu);
						float3 shares = float3(float(near.z & 0xFFFFu), float(near.z >> 16u), float(near.w & 0xFFFFu)) / 65535.0;
						float4 q = float4(0.0, 0.0, 0.0, 1.0 - share);
						float3 moved = float3(0.0);

						for (uint k = 0u; k < 3u; k++) {
							q += frames.v[points[k] * 2u] * (shares[k] * share);
							moved += frames.v[points[k] * 2u + 1u].xyz * (shares[k] * share);
						}

						q = normalize(q);
						position += moved;
						normal += 2.0 * cross(q.xyz, cross(q.xyz, normal) + normal * q.w);
						tangent += 2.0 * cross(q.xyz, cross(q.xyz, tangent) + tangent * q.w);
					}
				}

				if (job.snap > 0.0) position = round(position / job.snap) * job.snap;

				float3 previous = job.first != 0u ? position : skin_destination_position(destination, i);
				SkinPrevious previous_positions = SkinPrevious(packUint2x32(job.previous));
				previous_positions.v[i * 4u] = previous.x;
				previous_positions.v[i * 4u + 1u] = previous.y;
				previous_positions.v[i * 4u + 2u] = previous.z;
				previous_positions.v[i * 4u + 3u] = asfloat(pressed);

				// lit in facets as well
				if (job.snap > 0.0) normal = normalize(lerp(normal, normalize(round(normal * 1.5)), min(job.snap * 12.0, 1.0)) + 1e-20);

				skin_destination_set_position(destination, i, position);
				skin_destination_set_normal(destination, i, normal);
				skin_destination_set_tangent(destination, i, float4(tangent, skin_destination_tangent(destination, i).w));
			}
		]],
		}
	end,
}

local function get_pipeline()
	if pipeline then return pipeline end

	pipeline = skinning_pipeline:Create()
	return pipeline
end

function skinning.GetBoneBuffer(skin, vertex_count)
	if skin.GpuBuffer then return skin.GpuBuffer end

	local data = ffi.new("uint16_t[?]", vertex_count * 8)
	local indices, weights = skin.BoneIndices, skin.BoneWeights

	for i = 0, vertex_count - 1 do
		for k = 0, 3 do
			data[i * 8 + k] = indices[i * 4 + k]
			data[i * 8 + 4 + k] = math.floor(math.max(math.min(weights[i * 4 + k], 1), 0) * 65535 + 0.5)
		end
	end

	skin.GpuBuffer = render.CreateBuffer{
		byte_size = vertex_count * 16,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		data = data,
		label = "skin bones",
	}
	return skin.GpuBuffer
end

-- how fast the weights change (weight_slopes.lua), nil for a skin that does not say so. With them the shader works out how
-- much each vertex is pressed together, which the vertex shader adds to the vertex color
function skinning.GetSlopeBuffer(skin, vertex_count)
	if not skin.WeightSlopes then return nil end

	skin.GpuSlopes = skin.GpuSlopes or
		render.CreateBuffer{
			byte_size = vertex_count * weight_slopes.STRIDE,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			data = skin.WeightSlopes,
			label = "skin weight slopes",
		}
	return skin.GpuSlopes
end

-- which points of a simulated cloth each vertex goes with (worn_sheet.lua), nil for a skin without one
function skinning.GetSheetBuffer(skin)
	local sheet = skin.Sheet

	if not sheet then return nil end

	skin.GpuSheet = skin.GpuSheet or
		render.CreateBuffer{
			byte_size = ffi.sizeof(sheet.Vertices),
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			data = sheet.Vertices,
			label = "skin sheet",
		}
	return skin.GpuSheet
end

-- how far the flexes move each vertex before the bones do, or nil if none does. morph_weights has two for each flex of the skin
local function get_moved(skin, morph_weights, count)
	local moved

	for i, flex in ipairs(skin.Flexes or {}) do
		local first, second = morph_weights[i * 2 - 2], morph_weights[i * 2 - 1]

		if first ~= 0 or second ~= 0 then
			moved = moved or ffi.new("float[?]", count * 3)
			local indices, deltas, sides = flex.Indices, flex.Deltas, flex.Sides

			for k = 0, flex.Count - 1 do
				local vertex = indices[k]

				if vertex < count then
					local weight = first + (second - first) * sides[k] / 255
					local o, d = vertex * 3, k * 6
					moved[o] = moved[o] + deltas[d] * weight
					moved[o + 1] = moved[o + 1] + deltas[d + 1] * weight
					moved[o + 2] = moved[o + 2] + deltas[d + 2] * weight
				end
			end
		end
	end

	return moved
end

function skinning.PosePositions(skin, matrices, polygon, count, out, morph_weights)
	local indices, weights = skin.BoneIndices, skin.BoneWeights
	local moved = morph_weights and get_moved(skin, morph_weights, count)

	for i = 0, count - 1 do
		local s = i * 4
		local x, y, z = polygon:GetVertexPosition(i + 1)

		if moved then
			x, y, z = x + moved[i * 3], y + moved[i * 3 + 1], z + moved[i * 3 + 2]
		end

		local w = weights[s]
		local o = indices[s] * 12
		local px = (matrices[o] * x + matrices[o + 1] * y + matrices[o + 2] * z + matrices[o + 3]) * w
		local py = (matrices[o + 4] * x + matrices[o + 5] * y + matrices[o + 6] * z + matrices[o + 7]) * w
		local pz = (matrices[o + 8] * x + matrices[o + 9] * y + matrices[o + 10] * z + matrices[o + 11]) * w

		if w < 0.9999 then
			for k = s + 1, s + 3 do
				w = weights[k]

				if w > 0 then
					o = indices[k] * 12
					px = px + (
							matrices[o] * x + matrices[o + 1] * y + matrices[o + 2] * z + matrices[o + 3]
						) * w
					py = py + (
							matrices[o + 4] * x + matrices[o + 5] * y + matrices[o + 6] * z + matrices[o + 7]
						) * w
					pz = pz + (
							matrices[o + 8] * x + matrices[o + 9] * y + matrices[o + 10] * z + matrices[o + 11]
						) * w
				end
			end
		end

		local d = i * 3
		out[d], out[d + 1], out[d + 2] = px, py, pz
	end
end

-- how many bytes are copied to the gpu before wait is called
local UPLOAD = 4 * 1024 * 1024

local function upload(data, bytes, label, wait)
	local buffer = render.CreateBuffer{
		byte_size = bytes,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		label = label,
	}
	local from, to = ffi.cast("const uint8_t *", data), ffi.cast("uint8_t *", buffer:Map())

	for at = 0, bytes - 1, UPLOAD do
		ffi.copy(to + at, from + at, math.min(UPLOAD, bytes - at))

		if wait then wait() end
	end

	buffer:Unmap()
	return buffer
end

-- for GetMorphData, from what morph_data.Build returned. wait is called now and then if there is one, and can let the game go on
function skinning.SetMorphData(skin, vertex_count, ranges, entries, total, wait)
	local ranges_buffer = upload(ranges, vertex_count * morph_data.RangeSize, "skin morph ranges", wait)
	local entries_buffer = upload(entries, total * morph_data.EntrySize, "skin morph entries", wait)
	skin.GpuMorph = {
		ranges = ranges_buffer,
		entries = entries_buffer,
		ranges_address = ranges_buffer:GetDeviceAddress(),
		entries_address = entries_buffer:GetDeviceAddress(),
		entry_count = #skin.Flexes,
	}
	return skin.GpuMorph
end

function skinning.GetMorphData(skin, vertex_count)
	if skin.GpuMorph ~= nil then return skin.GpuMorph end

	local flexes = skin.Flexes

	if not (flexes and flexes[1]) then
		skin.GpuMorph = false
		return false
	end

	local ranges, entries, total = morph_data.Build(flexes, vertex_count)
	return skinning.SetMorphData(skin, vertex_count, ranges, entries, total)
end

-- the vertices that strands grow on. Those are drawn by how large they are, whichever level of detail of the model is, so these always
-- have to be where they belong
local grown_on, grown_version = {}, nil

local function find_grown_on()
	if grown_version == strands.version then return end

	grown_version = strands.version
	table.clear(grown_on)

	for _, row in pairs(strands.rows) do
		local mesh = row.polygon3d.mesh

		if mesh and mesh.vertex_buffer then grown_on[mesh.vertex_buffer] = true end
	end
end

-- from which to which distance the parts of a rig are drawn, in radii of the model
local function find_ranges(rig, entries)
	rig.level_entries, rig.shown_version = entries, nil
	local ranges = {}

	for _, entry in ipairs(entries) do
		local mesh = entry.polygon3d.mesh
		local buffer = mesh and mesh.vertex_buffer

		if buffer then
			local range = ranges[buffer] or {near = math.huge, far = 0}
			ranges[buffer] = range
			local level = entry.lod_level or 0
			local is_last = level == (entry.lod_last or 0) or entry.lod_before_billboard
			range.near = math.min(range.near, level > 0 and entry.lod_near or 0)
			range.far = math.max(range.far, is_last and math.huge or entry.lod_far)
		end
	end

	for _, skinned in ipairs(rig.skinned) do
		local range = ranges[skinned.vertex_buffer]
		skinned.shown_from, skinned.shown_to = range and range.near or 0, range and range.far or math.huge
	end
end

-- which parts of a rig are of a level of detail that is seen from there, by the rules of the shaders that choose (scene/draw.lua and
-- scene/instances.lua). It is only about the distance, as shadows and rays also see what is not in the view
local function find_shown(rig, camera)
	local visual = rig.visual
	local box = visual and visual:IsValid() and visual.scene_aabb
	local skinned = rig.skinned

	if not box or lod.GetForcedLevel() >= 0 then
		rig.shown_version = nil

		for i = 1, #skinned do
			skinned[i].is_shown = true

			if skinned[i].has_old_weights then rig:UpdateWeights(skinned[i]) end
		end

		return
	end

	local entries = visual:GetLODRenderEntries()

	if rig.level_entries ~= entries then find_ranges(rig, entries) end

	local x = (box.min_x + box.max_x) * 0.5 - camera.x
	local y = (box.min_y + box.max_y) * 0.5 - camera.y
	local z = (box.min_z + box.max_z) * 0.5 - camera.z
	local ex, ey, ez = box.max_x - box.min_x, box.max_y - box.min_y, box.max_z - box.min_z
	local radius = math.sqrt(ex * ex + ey * ey + ez * ez) * 0.5
	local ratio = math.sqrt(x * x + y * y + z * z) / (math.max(radius, 0.001) * lod.GetScale())
	-- rays can see levels sooner or later than the camera
	local least, most = instances.GetTracedLODRange()
	local margin = lod.GetFadeWidth() + skinning.LEVEL_MARGIN
	least, most = ratio * least / (1 + margin), ratio * most / math.max(1 - margin, 0.01)

	-- the same ones as the last time, as neither end of it has passed one of theirs
	if
		rig.shown_version == grown_version and
		most >= rig.most_from and
		most < rig.most_to and
		least > rig.least_from and
		least <= rig.least_to
	then
		return
	end

	local most_from, most_to, least_from, least_to = -math.huge, math.huge, -math.huge, math.huge

	for i = 1, #skinned do
		local part = skinned[i]
		local from, to = part.shown_from, part.shown_to
		part.is_shown = from <= most and to >= least or grown_on[part.vertex_buffer] or false

		if part.is_shown and part.has_old_weights then rig:UpdateWeights(part) end

		if from <= most then
			most_from = math.max(most_from, from)
		else
			most_to = math.min(most_to, from)
		end

		if to >= least then
			least_to = math.min(least_to, to)
		else
			least_from = math.max(least_from, to)
		end
	end

	rig.shown_version = grown_version
	rig.most_from, rig.most_to, rig.least_from, rig.least_to = most_from, most_to, least_from, least_to
end

-- only_moved is for one that knows which of its skins have moved, by moved_bones, moved_flexes and moved_sheets
function skinning.Queue(rig, only_moved)
	if not only_moved then rig.moved_bones = true end

	if rig.skin_queued then return end

	rig.skin_queued = true
	queued_count = queued_count + 1
	queue[queued_count] = rig
end

local JOB_SIZE = ffi.sizeof(Job)
local JobArray = ffi.typeof("$[1]", Job)

-- what of the job of a skin is the same every time
local function get_job(skinned)
	local job = JobArray()
	ffi.cast(uint64_ptr, job[0].destination)[0] = skinned.destination_address
	ffi.cast(uint64_ptr, job[0].previous)[0] = skinned.previous_address
	ffi.cast(uint64_ptr, job[0].bones)[0] = skinned.bones_address
	ffi.cast(uint64_ptr, job[0].slopes)[0] = skinned.slopes_address or 0
	job[0].count = skinned.count
	skinned.job = job
	skinned.updated_key = tonumber(skinned.destination_address)
	skinned.group_count = math.ceil(skinned.count / LOCAL_SIZE)
	return job
end

-- the rigs that were posed since the last time, and of the others the parts that come into view
local function queue_stale(camera)
	find_grown_on()

	for i = 1, queued_count do
		find_shown(queue[i], camera)
	end

	for rig in pairs(stale_rigs) do
		if rig.removed then
			stale_rigs[rig] = nil
		elseif not rig.skin_queued then
			find_shown(rig, camera)

			for _, skinned in ipairs(rig.skinned) do
				if skinned.is_stale and skinned.is_shown then
					skinning.Queue(rig, true)

					break
				end
			end
		end
	end
end

function skinning.Dispatch(cmd)
	render3d = render3d or import("goluwa/render3d/render3d.lua")
	instances = instances or import("goluwa/render3d/scene/instances.lua")
	strands = strands or import("goluwa/render3d/strands/strands.lua")
	local frame = system.GetFrameNumber()

	if frame ~= frame_stamp then
		frame_stamp = frame
		frame_jobs = 0
		frame_floats = 0
		table.clear(skinning.updated)
	end

	queue_stale(render3d.GetCamera():GetPosition())

	if queued_count == 0 then
		cloth_solver.Dispatch(cmd, skinning.updated)
		return
	end

	local b = get_buffers()
	local ring = frame % skinning.RING
	job_base = ring * skinning.MAX_JOBS + frame_jobs
	local matrix_offset = ring * skinning.MAX_MATRIX_FLOATS + frame_floats
	local jobs = 0
	local floats = 0
	local groups = 0

	for i = 1, queued_count do
		local rig = queue[i]
		rig.skin_queued = nil

		if rig.removed then goto continue end

		local matrix_count = rig.skeleton.BoneCount * 12
		local weight_count = rig.morph_weight_count
		local eye_count = rig.eye_floats and skinning.EYE_FLOATS or 0

		if
			frame_floats + floats + matrix_count + weight_count + eye_count > skinning.MAX_MATRIX_FLOATS or
			frame_jobs + jobs + #rig.skinned > skinning.MAX_JOBS
		then
			if not skinning.warned then
				skinning.warned = true
				llog(
					"skinning is full (%d jobs, %d bone matrices), the rest of the animated models are not skinned",
					jobs,
					floats / 12
				)
			end
		else
			ffi.copy(b.matrix_data + matrix_offset + floats, rig.matrices, matrix_count * 4)
			local matrix_address = b.matrix_address + (matrix_offset + floats) * 4
			local weights_address = b.matrix_address + (matrix_offset + floats + matrix_count) * 4

			if rig.cloth then rig.cloth:GetInstance().matrices_address = matrix_address end

			if weight_count > 0 then
				ffi.copy(
					b.matrix_data + matrix_offset + floats + matrix_count,
					rig.morph_weights,
					weight_count * 4
				)
			end

			if eye_count > 0 then
				ffi.copy(
					b.matrix_data + matrix_offset + floats + matrix_count + weight_count,
					rig.eye_floats,
					eye_count * 4
				)
			end

			local sheets = rig.sheets
			local by_bones, by_flexes, by_sheets = rig.moved_bones, rig.moved_flexes, rig.moved_sheets
			local has_stale = false
			rig.moved_bones, rig.moved_flexes, rig.moved_sheets = false, false, false

			for _, skinned in ipairs(rig.skinned) do
				local is_moved = by_bones or
					by_flexes and
					skinned.morph ~= nil or
					by_sheets and
					skinned.sheet ~= nil or
					skinned.skinned_once == nil

				if not skinned.is_shown and skinned.skinned_once ~= nil then
					skinned.is_stale = skinned.is_stale or is_moved
					has_stale = has_stale or skinned.is_stale

					goto next_part
				end

				-- one that does not move anymore is skinned once more where it already is, or it goes on being blurred by how it moved last
				if not is_moved and not skinned.is_stale and not skinned.has_moved then
					goto next_part
				end

				if skinned.is_stale then
					skinned.is_stale, skinned.skinned_once = false, false
				end

				skinned.has_moved = is_moved
				local job = b.job_data[job_base + jobs]
				ffi.copy(job, skinned.job or get_job(skinned), JOB_SIZE)
				-- it can be somewhere else while a shape is changed (live_face.lua)
				ffi.cast(uint64_ptr, job.bind)[0] = skinned.bind_address
				ffi.cast(uint64_ptr, job.matrices)[0] = matrix_address
				ffi.cast(uint64_ptr, job.eyes)[0] = skinned.morph and
					eye_count > 0 and
					rig.eyes_turned and
					weights_address + weight_count * 4 or
					0

				if skinned.morph_active then
					ffi.cast(uint64_ptr, job.morph_ranges)[0] = skinned.morph.ranges_address
					ffi.cast(uint64_ptr, job.morph_entries)[0] = skinned.morph.entries_address
					ffi.cast(uint64_ptr, job.morph_weights)[0] = weights_address + skinned.weight_offset * 4
				end

				local frames = sheets and skinned.sheet and sheets:GetFrames(skinned.sheet)
				job.sheet_share = frames and sheets.share or 0
				ffi.cast(uint64_ptr, job.sheet)[0] = frames or 0
				ffi.cast(uint64_ptr, job.sheet_vertices)[0] = frames and skinned.sheet_vertices or 0
				skinning.updated[skinned.updated_key] = true
				job.group_start = groups
				job.first = skinned.skinned_once and 0 or 1
				job.snap = rig.snap
				skinned.skinned_once = true
				groups = groups + skinned.group_count
				jobs = jobs + 1

				::next_part::
			end

			stale_rigs[rig] = has_stale or nil
			floats = floats + matrix_count + weight_count + eye_count
		end

		::continue::
	end

	local settling = 0

	for i = 1, queued_count do
		local rig = queue[i]
		queue[i] = nil

		if rig.settling then
			rig.settling = nil

			if not rig.removed then
				settling = settling + 1
				queue[settling] = rig
				rig.skin_queued = true
			end
		end
	end

	queued_count = settling
	cloth_solver.Dispatch(cmd, skinning.updated)

	if jobs == 0 then return end

	frame_jobs = frame_jobs + jobs
	frame_floats = frame_floats + floats
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	job_count = jobs
	group_count = groups
	gpu_timing.BeginScope(cmd, "skinning", "scene acceleration")
	get_pipeline():Dispatch(cmd, math.min(groups, ROW), math.ceil(groups / ROW), 1, 1)
	gpu_timing.EndScope(cmd, "skinning")
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

return skinning
