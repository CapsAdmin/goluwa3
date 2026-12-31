local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local system = import("goluwa/system.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local physics = import("goluwa/physics.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local solver = {}
solver.LOCAL_SIZE = 512
solver.PER_THREAD = 4
solver.MAX_PARTICLES = solver.LOCAL_SIZE * solver.PER_THREAD
solver.MAX_COLLIDERS = 32
solver.MAX_MESHES = 8
solver.MAX_JOBS = 512
solver.MAX_STEPS = 16
solver.RING = 4
solver.FRAME_BYTES = 8 * 1024 * 1024
solver.TELEPORT_DISTANCE = 2
-- in meters a second, what the owner moves faster than this the cloth goes along with
solver.MAX_OWNER_SPEED = 12
-- the two corners across an edge do not get closer than this share of how far apart they are at rest
local FOLD_LIMIT = 0.85
solver.BOX_ROUNDING = 0.02
solver.BODY_MARGIN = 0.25
local PARTICLE_WORDS = 10
local CONSTRAINT_WORDS = 5
local COLLIDER_FLOATS = 28
local MESH_WORDS = 8
local NONE = 0xFFFFFFFF
local FLAG_RESET = 1
local FLAG_TOWARD_TARGET = 2
-- what is drawn to its shape, and how it is slowed down, go along with the owner
local FLAG_GOES_ALONG = 4
-- what comes out is how each particle has moved and turned from its shape, for a mesh that is skinned (animation/worn_sheet.lua)
local FLAG_OFFSETS = 8
-- a rotation and an offset for each particle
local FRAME_BYTES = 32
local Job = ffi.typeof([[struct {
	uint32_t particles[2];
	uint32_t constraints[2];
	uint32_t colors[2];
	uint32_t adjacency[2];
	uint32_t outputs[2];
	uint32_t state[2];
	uint32_t targets[2];
	uint32_t colliders[2];
	uint32_t meshes[2];
	uint32_t matrices[2];
	float frame[12];
	float world[12];
	float to_model[9];
	float gravity[3];
	float wind[3];
	float wind_time;
	float ground_y;
	float turbulence;
	float substep;
	float damping;
	float blend_scale;
	float alpha;
	float pressure;
	float skin;
	float thickness;
	float friction;
	uint32_t particle_count;
	uint32_t color_count;
	uint32_t collider_count;
	uint32_t mesh_count;
	uint32_t steps;
	uint32_t iterations;
	uint32_t flags;
	uint32_t neighbours[2];
	uint32_t frames[2];
	uint32_t behind[2];
	float reach;
	float slide;
}]])
local JobPtr = ffi.typeof("$ *", Job)
local uint64_ptr = ffi.typeof("uint64_t *")
local Uints = ffi.typeof("uint32_t[?]")
local Floats = ffi.typeof("float[?]")
local Doubles = ffi.typeof("double[?]")
local FloatPtr = ffi.typeof("float *")
local UintPtr = ffi.typeof("uint32_t *")
local queue = {}
local queued_count = 0
local buffers
local pipeline
local job_base = 0

local function get_buffers()
	if buffers then return buffers end

	buffers = {
		jobs = render.CreateBuffer{
			byte_size = ffi.sizeof(Job) * solver.MAX_JOBS * solver.RING,
			buffer_usage = {"storage_buffer"},
			memory_property = {"host_visible", "host_coherent"},
			label = "cloth jobs",
		},
		frame = render.CreateBuffer{
			byte_size = solver.FRAME_BYTES * solver.RING,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "cloth frame data",
		},
	}
	buffers.job_data = ffi.cast(JobPtr, buffers.jobs:Map())
	buffers.frame_data = ffi.cast("uint8_t *", buffers.frame:Map())
	buffers.frame_address = buffers.frame:GetDeviceAddress()
	return buffers
end

local pipeline_entry = pipeline_registry.Register{
	Name = "cloth",
	Group = "cloth",
	Create = function()
		local LOCAL_SIZE, PER_THREAD = solver.LOCAL_SIZE, solver.PER_THREAD
		return EasyPipelineCompute.New{
			Name = "cloth",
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
			Block = {{"job_base", "int"}},
			Write = function(self, block)
				block.job_base = job_base
				return block
			end,
			Shader = [[
			#define LOCAL_SIZE ]] .. LOCAL_SIZE .. [[u
			#define PER_THREAD ]] .. PER_THREAD .. [[

			#define FOLD_LIMIT ]] .. FOLD_LIMIT .. [[

			#define MAX_PARTICLES ]] .. solver.MAX_PARTICLES .. [[

			#define NONE 0xFFFFFFFFu
			struct ClothParticle {
				float3 rest;
				float inv_mass;
				float pull;
				float gravity;
				int bone;
				uint adjacency_start;
				uint adjacency_count;
				float drag;
			};
			struct ClothConstraint {
				uint a;
				uint b;
				float min_distance;
				float max_distance;
				float compliance;
			};
			struct ClothOutput {
				uint particle;
				uint before;
				uint after;
				float sign;
			};
			struct ClothCollider {
				float3 a0;
				float3 b0;
				float3 a1;
				float3 b1;
				float3 axis_x;
				float3 axis_y;
				float3 axis_z;
				float3 half_extents;
				float radius_a;
				float radius_b;
				uint kind;
				float unused;
			};
			struct ClothMesh {
				uint2 bind;
				uint2 destination;
				uint2 previous;
				uint first_output;
				uint count_and_first;
			};
			struct ClothParticles_t { ClothParticle p[]; }; typealias ClothParticles = Ptr<ClothParticles_t>;
			struct ClothConstraints_t { ClothConstraint c[]; }; typealias ClothConstraints = Ptr<ClothConstraints_t>;
			struct ClothUints_t { uint v[]; }; typealias ClothUints = Ptr<ClothUints_t>;
			struct ClothPairs_t { uint2 v[]; }; typealias ClothPairs = Ptr<ClothPairs_t>;
			struct ClothOutputs_t { ClothOutput o[]; }; typealias ClothOutputs = Ptr<ClothOutputs_t>;
			struct ClothColliders_t { ClothCollider c[]; }; typealias ClothColliders = Ptr<ClothColliders_t>;
			struct ClothMeshes_t { ClothMesh m[]; }; typealias ClothMeshes = Ptr<ClothMeshes_t>;
			struct ClothFrames_t { float4 v[]; }; typealias ClothFrames = Ptr<ClothFrames_t>;
			struct ClothFloats_t { float v[]; }; typealias ClothFloats = Ptr<ClothFloats_t>;
			struct ClothBind_t { float v[]; }; typealias ClothBind = Ptr<ClothBind_t>;
			struct ClothDestination_t { float v[]; }; typealias ClothDestination = Ptr<ClothDestination_t>;
			struct ClothJob {
				uint2 particles;
				uint2 constraints;
				uint2 colors;
				uint2 adjacency;
				uint2 outputs;
				uint2 state;
				uint2 targets;
				uint2 colliders;
				uint2 meshes;
				uint2 matrices;
				float frame[12];
				float world[12];
				float to_model[9];
				float3 gravity;
				float3 wind;
				float wind_time;
				float ground_y;
				float turbulence;
				float substep;
				float damping;
				float blend_scale;
				float alpha;
				float pressure;
				float skin;
				float thickness;
				float friction;
				uint particle_count;
				uint color_count;
				uint collider_count;
				uint mesh_count;
				uint steps;
				uint iterations;
				uint flags;
				uint2 neighbours;
				uint2 frames;
				uint2 behind;
				float reach;
				float slide;
			};
			[vk::binding(0, 0)] StructuredBuffer<ClothJob, ScalarDataLayout> jobs;

			]] .. vertex_layout.BuildGlslAccessors("cloth_bind", "ClothBind") .. vertex_layout.BuildGlslAccessors("cloth_destination", "ClothDestination", true) .. wind_field.GetGLSL() .. [[

			groupshared float shared_x[MAX_PARTICLES];
			groupshared float shared_y[MAX_PARTICLES];
			groupshared float shared_z[MAX_PARTICLES];
			groupshared float shared_inv_mass[MAX_PARTICLES];

			float3 get_position(uint i) {
				return float3(shared_x[i], shared_y[i], shared_z[i]);
			}

			void set_position(uint i, float3 p) {
				shared_x[i] = p.x;
				shared_y[i] = p.y;
				shared_z[i] = p.z;
			}

			float3 load_vec3(ClothFloats f, uint i) {
				return float3(f.v[i * 3u], f.v[i * 3u + 1u], f.v[i * 3u + 2u]);
			}

			void store_vec3(ClothFloats f, uint i, float3 value) {
				f.v[i * 3u] = value.x;
				f.v[i * 3u + 1u] = value.y;
				f.v[i * 3u + 2u] = value.z;
			}

			float3 rotate_between(float3 from, float3 to, float3 v) {
				float3 axis = cross(from, to);
				float c = dot(from, to);
				return v * c + cross(axis, v) + axis * (dot(axis, v) / max(1.0 + c, 1e-4));
			}

			float4 rotation_between(float3 from, float3 to) {
				float w = 1.0 + dot(from, to);
				return w > 1e-4 ? normalize(float4(cross(from, to), w)) : float4(normalize(cross(from, abs(from.x) < 0.9 ? float3(1.0, 0.0, 0.0) : float3(0.0, 1.0, 0.0))), 0.0);
			}

			float3 rotate(float4 q, float3 v) {
				return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + v * q.w);
			}

			float3 surface_normal(ClothPairs adjacency, ClothParticle particle, uint index) {
				float3 p = get_position(index);
				float3 n = float3(0.0);

				for (uint k = particle.adjacency_start; k < particle.adjacency_start + particle.adjacency_count; k++) {
					uint2 pair = adjacency.v[k];
					n += cross(get_position(pair.x) - p, get_position(pair.y) - p);
				}

				return n;
			}

			float3 get_target(ClothJob job, ClothParticle particle, uint i, float blend) {
				if (all(job.targets == uint2(0u))) return particle.rest;

				ClothFloats targets = ClothFloats(packUint2x32(job.targets));
				return lerp(load_vec3(targets, i), load_vec3(targets, job.particle_count + i), blend);
			}

			float3 get_shape(ClothJob job, ClothParticle particle, uint i, float blend, bool goes_along, float3 start, float3 moved, uint step) {
				return goes_along ? start + moved * float(step) : get_target(job, particle, i, blend);
			}

			float3 get_wind(ClothJob job, float3 p, float time) {
				float3 wind = job.wind;
				float speed = length(wind);

				if (speed == 0.0) return float3(0.0);

				float3 world_position = float3(
					job.world[0] * p.x + job.world[1] * p.y + job.world[2] * p.z + job.world[3],
					job.world[4] * p.x + job.world[5] * p.y + job.world[6] * p.z + job.world[7],
					job.world[8] * p.x + job.world[9] * p.y + job.world[10] * p.z + job.world[11]
				);
				float3 q = (world_position - wind * time) * 0.7;
				float3 turbulence = float3(
					sin(q.y * 1.7 + time * 2.3) + sin(q.z * 2.9 - time * 3.1),
					sin(q.z * 1.3 + time * 1.9) + sin(q.x * 2.3 + time * 2.7),
					sin(q.x * 1.9 - time * 2.1) + sin(q.y * 2.7 + time * 3.3)
				) * float3(0.5, 0.15, 0.5);
				// the 10 m wind slowed to this height over the ground under the cloth
				float3 w = (wind_at(world_position, wind, time) + turbulence * (speed * job.turbulence)) * wind_height_factor(world_position.y - job.ground_y);
				return float3(
					job.to_model[0] * w.x + job.to_model[1] * w.y + job.to_model[2] * w.z,
					job.to_model[3] * w.x + job.to_model[4] * w.y + job.to_model[5] * w.z,
					job.to_model[6] * w.x + job.to_model[7] * w.y + job.to_model[8] * w.z
				);
			}

			void apply_friction(ClothJob job, float3 x, inout float3 previous, float3 moved, float3 normal) {
				float3 relative = x - previous - moved;
				previous += (relative - normal * dot(relative, normal)) * job.friction;
			}

			float3 collide(ClothJob job, ClothColliders colliders, float3 x, inout float3 previous, float3 target, float blend, float previous_blend, bool friction) {
				bool toward_target = (job.flags & 2u) != 0u;

				for (uint c = 0u; c < job.collider_count; c++) {
					ClothCollider collider = colliders.c[c];

					if (collider.kind == 0u) {
						float3 a = lerp(collider.a0, collider.a1, blend);
						float3 ab = lerp(collider.b0, collider.b1, blend) - a;
						float length_squared = dot(ab, ab);
						float t = length_squared > 0.0 ? clamp(dot(x - a, ab) / length_squared, 0.0, 1.0) : 0.0;
						float3 closest = a + ab * t;
						float radius = lerp(collider.radius_a, collider.radius_b, t) + job.thickness;
						float3 d = x - closest;
						float distance_squared = dot(d, d);

						if (distance_squared >= radius * radius) continue;

						if (toward_target) {
							float3 to_target = target - closest;
							float target_squared = dot(to_target, to_target);

							if (target_squared > 1e-12 && dot(to_target, d) < 0.0) {
								d = to_target;
								distance_squared = target_squared;
							}
						}

						if (distance_squared <= 1e-12) continue;

						float3 normal = d * rsqrt(distance_squared);
						x = closest + normal * radius;

						if (friction) {
							float3 pa = lerp(collider.a0, collider.a1, previous_blend);
							float3 pb = lerp(collider.b0, collider.b1, previous_blend);
							apply_friction(job, x, previous, closest - (pa + (pb - pa) * t), normal);
						}
					} else {
						float3 center = lerp(collider.a0, collider.a1, blend);
						float3 offset = x - center;
						float3 local_position = float3(dot(offset, collider.axis_x), dot(offset, collider.axis_y), dot(offset, collider.axis_z));
						float3 inner = max(collider.half_extents - collider.radius_a, float3(0.0));
						float rounding = collider.radius_a + job.thickness;
						float3 clamped = clamp(local_position, -inner, inner);
						float3 delta = local_position - clamped;
						float distance_squared = dot(delta, delta);
						float3 local_normal;

						if (distance_squared > 1e-12) {
							if (distance_squared >= rounding * rounding) continue;

							local_normal = delta * rsqrt(distance_squared);
							local_position = clamped + local_normal * rounding;
						} else {
							float3 gap = inner - abs(local_position);
							float3 side = float3(
								local_position.x >= 0.0 ? 1.0 : -1.0,
								local_position.y >= 0.0 ? 1.0 : -1.0,
								local_position.z >= 0.0 ? 1.0 : -1.0
							);

							if (gap.x <= gap.y && gap.x <= gap.z) {
								local_normal = float3(side.x, 0.0, 0.0);
								local_position.x = side.x * (inner.x + rounding);
							} else if (gap.y <= gap.z) {
								local_normal = float3(0.0, side.y, 0.0);
								local_position.y = side.y * (inner.y + rounding);
							} else {
								local_normal = float3(0.0, 0.0, side.z);
								local_position.z = side.z * (inner.z + rounding);
							}
						}

						x = center + collider.axis_x * local_position.x + collider.axis_y * local_position.y + collider.axis_z * local_position.z;

						if (friction) {
							float3 normal = collider.axis_x * local_normal.x + collider.axis_y * local_normal.y + collider.axis_z * local_normal.z;
							apply_friction(job, x, previous, center - lerp(collider.a0, collider.a1, previous_blend), normal);
						}
					}
				}

				return x;
			}

			// what lies on a body stays near its shape, and out of what is behind that
			float3 keep_near(ClothJob job, uint i, float3 x, inout float3 previous, float3 shape, float3 moved, bool friction) {
				float4 behind = ClothFrames(packUint2x32(job.behind)).v[i];
				float3 offset = x - shape;
				float height = dot(offset, behind.xyz);
				float3 along = offset - behind.xyz * height;
				float far = length(along);

				// folds that go further than that along it would go through each other
				if (far > job.slide) along *= job.slide / far;

				if (friction && height < -behind.w) apply_friction(job, x, previous, moved, behind.xyz);

				return shape + along + behind.xyz * clamp(height, -min(behind.w, job.reach), job.reach);
			}

			void main() {
				ClothJob job = jobs[uint(compute.job_base) + workgroup_id.x];
				uint tid = workgroup_thread_id.x;
				uint n = job.particle_count;
				ClothParticles particles = ClothParticles(packUint2x32(job.particles));
				ClothConstraints constraints = ClothConstraints(packUint2x32(job.constraints));
				ClothUints colors = ClothUints(packUint2x32(job.colors));
				ClothPairs adjacency = ClothPairs(packUint2x32(job.adjacency));
				ClothColliders colliders = ClothColliders(packUint2x32(job.colliders));
				ClothFloats state = ClothFloats(packUint2x32(job.state));
				bool reset = (job.flags & 1u) != 0u;
				float3 previous[PER_THREAD];
				float3 acceleration[PER_THREAD];
				float3 wind[PER_THREAD];
				// where the last step left it, what is pinned goes on from there
				float3 start[PER_THREAD];
				bool goes_along = (job.flags & 4u) != 0u;
				// the same for the shape that it is drawn to
				float3 shape_start[PER_THREAD];
				float3 shape_step[PER_THREAD];

				for (int j = 0; j < PER_THREAD; j++) {
					uint i = tid + uint(j) * LOCAL_SIZE;
					previous[j] = float3(0.0);
					start[j] = float3(0.0);
					shape_start[j] = float3(0.0);
					shape_step[j] = float3(0.0);

					if (i >= n) continue;

					float3 x;

					if (reset) {
						x = get_target(job, particles.p[i], i, 0.0);
						previous[j] = x;
					} else {
						x = load_vec3(state, i);
						float3 p = load_vec3(state, n + i);
						x = float3(
							job.frame[0] * x.x + job.frame[1] * x.y + job.frame[2] * x.z + job.frame[3],
							job.frame[4] * x.x + job.frame[5] * x.y + job.frame[6] * x.z + job.frame[7],
							job.frame[8] * x.x + job.frame[9] * x.y + job.frame[10] * x.z + job.frame[11]
						);
						previous[j] = float3(
							job.frame[0] * p.x + job.frame[1] * p.y + job.frame[2] * p.z + job.frame[3],
							job.frame[4] * p.x + job.frame[5] * p.y + job.frame[6] * p.z + job.frame[7],
							job.frame[8] * p.x + job.frame[9] * p.y + job.frame[10] * p.z + job.frame[11]
						);
					}

					start[j] = x;

					if (goes_along) {
						float3 shape = get_target(job, particles.p[i], i, 1.0);
						shape_start[j] = shape;

						if (!reset) {
							float3 s = load_vec3(state, n * 2u + i);
							shape_start[j] = float3(
								job.frame[0] * s.x + job.frame[1] * s.y + job.frame[2] * s.z + job.frame[3],
								job.frame[4] * s.x + job.frame[5] * s.y + job.frame[6] * s.z + job.frame[7],
								job.frame[8] * s.x + job.frame[9] * s.y + job.frame[10] * s.z + job.frame[11]
							);
						}

						shape_step[j] = (shape - shape_start[j]) * job.blend_scale;
						store_vec3(state, n * 2u + i, shape_start[j] + shape_step[j] * float(job.steps));
					}

					set_position(i, x);
					shared_inv_mass[i] = particles.p[i].inv_mass;
					wind[j] = get_wind(job, x, job.wind_time);
				}

				GroupMemoryBarrierWithGroupSync();
				bool lies_on = any(job.behind != uint2(0u));
				float h = job.substep;
				float inverse_h2 = 1.0 / (h * h);

				for (uint step = 1u; step <= job.steps; step++) {
					float blend = min(float(step) * job.blend_scale, 1.0);
					float previous_blend = min(float(step - 1u) * job.blend_scale, 1.0);

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;
						acceleration[j] = float3(0.0);

						if (i >= n) continue;

						ClothParticle particle = particles.p[i];

						if (particle.inv_mass <= 0.0) continue;

						float3 x = get_position(i);
						float3 relative = wind[j] - (x - previous[j]) / h;
						float speed = length(relative);
						float3 force;

						if (particle.adjacency_count > 0u) {
							float3 normal = surface_normal(adjacency, particle, i);
							float area = length(normal);
							normal = area > 0.0 ? normal / area : float3(0.0);
							float along = dot(relative, normal);
							force = speed * particle.drag * (normal * (along * job.pressure) + (relative - normal * along) * job.skin);
						} else {
							force = relative * (speed * job.pressure * particle.drag);
						}

						acceleration[j] = job.gravity * particle.gravity + force;
					}

					GroupMemoryBarrierWithGroupSync();

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;

						if (i >= n) continue;

						ClothParticle particle = particles.p[i];

						if (particle.inv_mass <= 0.0) {
							float3 target = lerp(start[j], get_target(job, particle, i, 1.0), blend);
							previous[j] = target;
							set_position(i, target);
							continue;
						}

						float3 x = get_position(i);
						float3 next = x + shape_step[j] + (x - previous[j] - shape_step[j]) * job.damping + acceleration[j] * (h * h);
						previous[j] = x;

						if (particle.pull > 0.0) next += (get_shape(job, particle, i, blend, goes_along, shape_start[j], shape_step[j], step) - next) * particle.pull;

						set_position(i, next);
					}

					GroupMemoryBarrierWithGroupSync();

					for (uint iteration = 0u; iteration < job.iterations; iteration++) {
						if (lies_on) {
							for (int j = 0; j < PER_THREAD; j++) {
								uint i = tid + uint(j) * LOCAL_SIZE;

								if (i >= n || particles.p[i].inv_mass <= 0.0) continue;

								set_position(i, keep_near(job, i, get_position(i), previous[j], shape_start[j] + shape_step[j] * float(step), shape_step[j], iteration == 0u));
							}

							GroupMemoryBarrierWithGroupSync();
						}

						if (job.collider_count > 0u) {
							for (int j = 0; j < PER_THREAD; j++) {
								uint i = tid + uint(j) * LOCAL_SIZE;

								if (i >= n) continue;

								ClothParticle particle = particles.p[i];

								if (particle.inv_mass <= 0.0) continue;

								set_position(i, collide(job, colliders, get_position(i), previous[j], get_shape(job, particle, i, blend, goes_along, shape_start[j], shape_step[j], step), blend, previous_blend, iteration == 0u));
							}

							GroupMemoryBarrierWithGroupSync();
						}

						for (uint color = 0u; color < job.color_count; color++) {
							uint end = colors.v[color + 1u];

							for (uint k = colors.v[color] + tid; k < end; k += LOCAL_SIZE) {
								ClothConstraint constraint = constraints.c[k];
								float wa = shared_inv_mass[constraint.a];
								float wb = shared_inv_mass[constraint.b];
								float3 pa = get_position(constraint.a);
								float3 pb = get_position(constraint.b);
								float3 d = pb - pa;
								float len = length(d);

								if (len < 1e-9) continue;

								float error = len - clamp(len, constraint.min_distance, constraint.max_distance);

								if (error == 0.0) continue;

								float s = error / (len * (wa + wb + constraint.compliance * inverse_h2));

								// what bends is soft, but only so far: a triangle that got folded onto the next one has all its edges as
								// long as they should be, and would stay there
								if (constraint.compliance > 0.0) s = min(s, (len - constraint.min_distance * FOLD_LIMIT) / (len * (wa + wb)));

								if (wa > 0.0) set_position(constraint.a, pa + d * (s * wa));

								if (wb > 0.0) set_position(constraint.b, pb - d * (s * wb));
							}

							GroupMemoryBarrierWithGroupSync();
						}
					}

					if (job.collider_count > 0u) {
						for (int j = 0; j < PER_THREAD; j++) {
							uint i = tid + uint(j) * LOCAL_SIZE;

							if (i >= n) continue;

							ClothParticle particle = particles.p[i];

							if (particle.inv_mass <= 0.0) continue;

							set_position(i, collide(job, colliders, get_position(i), previous[j], get_shape(job, particle, i, blend, goes_along, shape_start[j], shape_step[j], step), blend, previous_blend, false));
						}

						GroupMemoryBarrierWithGroupSync();
					}

					if (lies_on) {
						for (int j = 0; j < PER_THREAD; j++) {
							uint i = tid + uint(j) * LOCAL_SIZE;

							if (i >= n || particles.p[i].inv_mass <= 0.0) continue;

							set_position(i, keep_near(job, i, get_position(i), previous[j], shape_start[j] + shape_step[j] * float(step), shape_step[j], false));
						}

						GroupMemoryBarrierWithGroupSync();
					}
				}

				float3 rendered[PER_THREAD];

				for (int j = 0; j < PER_THREAD; j++) {
					uint i = tid + uint(j) * LOCAL_SIZE;
					rendered[j] = float3(0.0);

					if (i >= n) continue;

					float3 x = get_position(i);
					store_vec3(state, i, x);
					store_vec3(state, n + i, previous[j]);
					ClothParticle particle = particles.p[i];
					// the last step ended a bit before this frame, it is drawn where it has got to since
					rendered[j] = particle.inv_mass > 0.0 ? x + (x - previous[j]) * job.alpha : get_target(job, particle, i, 1.0);
				}

				GroupMemoryBarrierWithGroupSync();

				for (int j = 0; j < PER_THREAD; j++) {
					uint i = tid + uint(j) * LOCAL_SIZE;

					if (i < n) set_position(i, rendered[j]);
				}

				GroupMemoryBarrierWithGroupSync();

				if (any(job.matrices != uint2(0u))) {
					ClothFloats matrices = ClothFloats(packUint2x32(job.matrices));

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;

						if (i >= n) continue;

						ClothParticle particle = particles.p[i];

						if (particle.bone < 0 || particle.inv_mass <= 0.0) continue;

						float3 delta = rendered[j] - get_target(job, particle, i, 1.0);
						uint o = uint(particle.bone) * 12u;
						matrices.v[o + 3u] += delta.x;
						matrices.v[o + 7u] += delta.y;
						matrices.v[o + 11u] += delta.z;
					}
				}

				if ((job.flags & 8u) != 0u) {
					ClothFrames frames = ClothFrames(packUint2x32(job.frames));
					float3 turned[PER_THREAD];

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;
						turned[j] = float3(0.0);

						if (i >= n) continue;

						// seen from where its shape was at the last step, or it would shake as its shape goes on until this frame
						turned[j] = load_vec3(state, i) - (shape_start[j] + shape_step[j] * float(job.steps));
						set_position(i, get_target(job, particles.p[i], i, 1.0));
					}

					GroupMemoryBarrierWithGroupSync();
					float3 normals[PER_THREAD];

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;
						normals[j] = i < n ? normalize(surface_normal(adjacency, particles.p[i], i) + 1e-20) : float3(0.0);
					}

					GroupMemoryBarrierWithGroupSync();

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;

						if (i < n) set_position(i, get_position(i) + turned[j]);
					}

					GroupMemoryBarrierWithGroupSync();

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;

						if (i >= n) continue;

						frames.v[i * 2u] = rotation_between(normals[j], normalize(surface_normal(adjacency, particles.p[i], i) + 1e-20));
						frames.v[i * 2u + 1u] = float4(turned[j], 0.0);
					}
				} else if (any(job.frames != uint2(0u))) {
					ClothFrames frames = ClothFrames(packUint2x32(job.frames));
					ClothPairs neighbours = ClothPairs(packUint2x32(job.neighbours));

					for (int j = 0; j < PER_THREAD; j++) {
						uint i = tid + uint(j) * LOCAL_SIZE;

						if (i >= n) continue;

						uint2 pair = neighbours.v[i];
						float4 q = rotation_between(
							normalize(particles.p[pair.y].rest - particles.p[pair.x].rest),
							normalize(get_position(pair.y) - get_position(pair.x) + 1e-20)
						);
						frames.v[i * 2u] = q;
						frames.v[i * 2u + 1u] = float4(rendered[j] - rotate(q, particles.p[i].rest), 0.0);
					}
				}

				ClothOutputs outputs = ClothOutputs(packUint2x32(job.outputs));
				ClothMeshes meshes = ClothMeshes(packUint2x32(job.meshes));

				for (uint m = 0u; m < job.mesh_count; m++) {
					ClothMesh mesh = meshes.m[m];
					ClothBind bind = ClothBind(packUint2x32(mesh.bind));
					ClothDestination destination = ClothDestination(packUint2x32(mesh.destination));
					ClothFloats previous_positions = ClothFloats(packUint2x32(mesh.previous));
					uint count = mesh.count_and_first >> 1u;
					bool first = (mesh.count_and_first & 1u) != 0u;

					for (uint v = tid; v < count; v += LOCAL_SIZE) {
						ClothOutput output_vertex = outputs.o[mesh.first_output + v];
						float3 bind_normal = cloth_bind_normal(bind, v);
						float4 bind_tangent = cloth_bind_tangent(bind, v);
						float3 position;
						float3 normal;
						float3 tangent;

						if (output_vertex.before == NONE) {
							normal = normalize(surface_normal(adjacency, particles.p[output_vertex.particle], output_vertex.particle) + 1e-20) * output_vertex.sign;
							position = get_position(output_vertex.particle);
							tangent = rotate_between(bind_normal, normal, bind_tangent.xyz);
						} else {
							float3 rest_direction = normalize(particles.p[output_vertex.after].rest - particles.p[output_vertex.before].rest);
							float3 direction = normalize(get_position(output_vertex.after) - get_position(output_vertex.before) + 1e-20);
							position = get_position(output_vertex.particle) + rotate_between(rest_direction, direction, cloth_bind_position(bind, v) - particles.p[output_vertex.particle].rest);

							// it is this much of the way to the particle after it
							if (output_vertex.sign > 0.0) {
								float3 other = get_position(output_vertex.after) + rotate_between(rest_direction, direction, cloth_bind_position(bind, v) - particles.p[output_vertex.after].rest);
								position = lerp(position, other, output_vertex.sign);
							}

							normal = rotate_between(rest_direction, direction, bind_normal);
							tangent = rotate_between(rest_direction, direction, bind_tangent.xyz);
						}

						float3 before = first ? position : cloth_destination_position(destination, v);
						// the fourth is how much it is pressed together, which stays 0 here
						previous_positions.v[v * 4u] = before.x;
						previous_positions.v[v * 4u + 1u] = before.y;
						previous_positions.v[v * 4u + 2u] = before.z;
						cloth_destination_set_position(destination, v, position);
						cloth_destination_set_normal(destination, v, normal);
						cloth_destination_set_tangent(destination, v, float4(normalize(tangent + 1e-20), bind_tangent.w));
					}
				}
			}
		]],
		}
	end,
}

local function get_pipeline()
	if pipeline then return pipeline end

	pipeline = pipeline_entry:Create()
	return pipeline
end

do
	-- buffer references are assumed 16 byte aligned
	local function align(words)
		return math.ceil(words / 4) * 4
	end

	local function color_constraints(count, inv_mass, list)
		local used = {}
		local by_color = {}

		for k = 0, #list / CONSTRAINT_WORDS - 1 do
			local a, b = list[k * CONSTRAINT_WORDS + 1], list[k * CONSTRAINT_WORDS + 2]
			local used_a = inv_mass[a + 1] > 0 and used[a] or nil
			local used_b = inv_mass[b + 1] > 0 and used[b] or nil
			local color = 1

			while (used_a and used_a[color]) or (used_b and used_b[color]) do
				color = color + 1
			end

			if inv_mass[a + 1] > 0 then
				used[a] = used[a] or {}
				used[a][color] = true
			end

			if inv_mass[b + 1] > 0 then
				used[b] = used[b] or {}
				used[b][color] = true
			end

			by_color[color] = by_color[color] or {}
			local bucket = by_color[color]
			bucket[#bucket + 1] = k
		end

		return by_color
	end

	-- desc: particles = n, rest = {x, y, z, ...}, inv_mass, attraction, gravity, bone, drag (n each, all but inv_mass optional; drag scales the
	-- pressure and the skin),
	-- constraints = {a, b, min, max, compliance, ...}, triangles = {a, b, c, ...} (optional, makes surface normals),
	-- outputs = {{particle, before, after, sign, ...}, ...} one list per output mesh (sheet vertices have before = -1, and for others sign is how much of
	-- the way to after they are), substep, iterations, damping, pressure, skin, thickness, friction, turbulence, toward_target,
	-- neighbours = {before, after, ...} (optional, n of them: an instance has frames then, how each particle has moved and turned from how it was at rest),
	-- goes_along (attraction and damping are seen from the owner, and not from the world), rest_down (which way down was for the shape that attraction
	-- draws it to, that already hangs),
	-- offsets (an instance has frames, which are how each particle has moved and turned from its shape), reach and slide (how far from its shape a particle can get, out and along what is behind it,
	-- if the instance says what is behind each of them, in instance.behind)
	function solver.NewDescription(desc)
		local n = desc.particles
		assert(
			n > 0 and n <= solver.MAX_PARTICLES,
			"cloth has " .. n .. " particles, at most " .. solver.MAX_PARTICLES
		)
		local substep = desc.substep
		local inv_mass = desc.inv_mass
		local pairs_of = {}

		for i = 0, n - 1 do
			pairs_of[i] = {}
		end

		local triangles = desc.triangles or {}

		for t = 0, #triangles / 3 - 1 do
			local a, b, c = triangles[t * 3 + 1], triangles[t * 3 + 2], triangles[t * 3 + 3]
			local list = pairs_of[a]
			list[#list + 1] = b
			list[#list + 1] = c
			list = pairs_of[b]
			list[#list + 1] = c
			list[#list + 1] = a
			list = pairs_of[c]
			list[#list + 1] = a
			list[#list + 1] = b
		end

		local by_color = color_constraints(n, inv_mass, desc.constraints)
		local constraint_count = #desc.constraints / CONSTRAINT_WORDS
		local pair_count = #triangles * 2
		local output_count = 0

		for _, list in ipairs(desc.outputs or {}) do
			output_count = output_count + #list / 4
		end

		local color_count = #by_color
		local particle_offset = 0
		local constraint_offset = align(particle_offset + n * PARTICLE_WORDS)
		local color_offset = align(constraint_offset + constraint_count * CONSTRAINT_WORDS)
		local adjacency_offset = align(color_offset + color_count + 1)
		local output_offset = align(adjacency_offset + pair_count)
		local neighbour_offset = align(output_offset + output_count * 4)
		local words = neighbour_offset + (desc.neighbours and n * 2 or 0)
		local data = Uints(words)
		local floats = ffi.cast(FloatPtr, data)
		local pair_at = 0

		for i = 0, n - 1 do
			local o = particle_offset + i * PARTICLE_WORDS
			floats[o], floats[o + 1], floats[o + 2] = desc.rest[i * 3 + 1], desc.rest[i * 3 + 2], desc.rest[i * 3 + 3]
			floats[o + 3] = inv_mass[i + 1]
			floats[o + 4] = 1 - (1 - (desc.attraction and desc.attraction[i + 1] or 0)) ^ (substep * 60)
			floats[o + 5] = desc.gravity and desc.gravity[i + 1] or 9.81
			ffi.cast("int32_t *", data)[o + 6] = desc.bone and desc.bone[i + 1] or -1
			data[o + 7] = pair_at
			data[o + 8] = #pairs_of[i] / 2
			floats[o + 9] = desc.drag and desc.drag[i + 1] or 1
			pair_at = pair_at + #pairs_of[i] / 2
		end

		local pair_words = ffi.cast(UintPtr, data + adjacency_offset)
		local at = 0

		for i = 0, n - 1 do
			for _, other in ipairs(pairs_of[i]) do
				pair_words[at] = other
				at = at + 1
			end
		end

		local source = desc.constraints
		local k = 0

		for color = 1, color_count do
			data[color_offset + color - 1] = k

			for _, index in ipairs(by_color[color]) do
				local o = constraint_offset + k * CONSTRAINT_WORDS
				local s = index * CONSTRAINT_WORDS
				data[o], data[o + 1] = source[s + 1], source[s + 2]
				floats[o + 2], floats[o + 3], floats[o + 4] = source[s + 3], source[s + 4], source[s + 5]
				k = k + 1
			end
		end

		data[color_offset + color_count] = k
		local meshes = {}
		local first = 0

		for m, list in ipairs(desc.outputs or {}) do
			for v = 0, #list / 4 - 1 do
				local o = output_offset + (first + v) * 4
				data[o] = list[v * 4 + 1]
				data[o + 1] = list[v * 4 + 2] < 0 and NONE or list[v * 4 + 2]
				data[o + 2] = list[v * 4 + 3] < 0 and NONE or list[v * 4 + 3]
				floats[o + 3] = list[v * 4 + 4]
			end

			meshes[m] = {first = first, count = #list / 4}
			first = first + #list / 4
		end

		for i, other in ipairs(desc.neighbours or {}) do
			data[neighbour_offset + i - 1] = other
		end

		local buffer = render.CreateBuffer{
			byte_size = words * 4,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			data = data,
			label = "cloth description",
		}
		local address = buffer:GetDeviceAddress()
		return {
			buffer = buffer,
			particles = n,
			color_count = color_count,
			constraint_count = constraint_count,
			meshes = meshes,
			particles_address = address + particle_offset * 4,
			constraints_address = address + constraint_offset * 4,
			colors_address = address + color_offset * 4,
			adjacency_address = address + adjacency_offset * 4,
			outputs_address = address + output_offset * 4,
			neighbours_address = desc.neighbours and address + neighbour_offset * 4 or nil,
			goes_along = desc.goes_along or false,
			offsets = desc.offsets or false,
			reach = desc.reach or 0,
			slide = desc.slide or 0,
			rest_down = desc.rest_down,
			substep = substep,
			iterations = desc.iterations,
			damping = math.exp(-desc.damping * substep),
			pressure = desc.pressure,
			skin = desc.skin or 0,
			thickness = desc.thickness,
			friction = desc.friction,
			turbulence = desc.turbulence or 0,
			toward_target = desc.toward_target or false,
			rest_bounds = desc.rest_bounds,
		}
	end
end

do
	local Instance = {}
	Instance.__index = Instance

	function solver.NewInstance(description)
		local n = description.particles
		local state = render.CreateBuffer{
			byte_size = n * (description.goes_along and 36 or 24),
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "cloth state",
		}
		-- those of the last two frames it was simulated in
		local frames = (
				description.neighbours_address or
				description.offsets
			)
			and
			render.CreateBuffer{
				byte_size = n * FRAME_BYTES * 2,
				buffer_usage = {"storage_buffer", "shader_device_address"},
				memory_property = {"device_local"},
				label = "cloth frames",
			}
		return setmetatable(
			{
				description = description,
				state = state,
				state_address = state:GetDeviceAddress(),
				frames = frames or nil,
				frames_at = 0,
				current_matrix = Doubles(12),
				next_matrix = Doubles(12),
				frame = Doubles(12),
				to_model = Doubles(9),
				down = Doubles(3),
				colliders = Floats(solver.MAX_COLLIDERS * COLLIDER_FLOATS),
				collider_count = 0,
				meshes = {},
				dt = 0,
				accumulator = 0,
				steps = 0,
				blend_scale = 0,
				blend_end = 0,
				reset = true,
				initialized = false,
				removed = false,
			},
			Instance
		)
	end

	function Instance:Remove()
		self.removed = true
	end

	function Instance:Advance(dt, matrix)
		local m = self.next_matrix
		self.dt = self.dt + dt
		m[0], m[1], m[2], m[3] = matrix.m00, matrix.m10, matrix.m20, matrix.m30
		m[4], m[5], m[6], m[7] = matrix.m01, matrix.m11, matrix.m21, matrix.m31
		m[8], m[9], m[10], m[11] = matrix.m02, matrix.m12, matrix.m22, matrix.m32
	end

	function Instance:SetMeshes(meshes)
		self.meshes = meshes
	end

	-- the frame transform maps last frame's model space onto this frame's, so cloth keeps its world position while its owner moves
	function Instance:Prepare()
		local description = self.description
		local current, nxt, out = self.current_matrix, self.next_matrix, self.frame
		local a, b, c, d, e, f, g, h, i = nxt[0], nxt[1], nxt[2], nxt[4], nxt[5], nxt[6], nxt[8], nxt[9], nxt[10]
		local c00, c01, c02 = e * i - f * h, c * h - b * i, b * f - c * e
		local c10, c11, c12 = f * g - d * i, a * i - c * g, c * d - a * f
		local c20, c21, c22 = d * h - e * g, b * g - a * h, a * e - b * d
		local inverse_determinant = 1 / (a * c00 + b * c10 + c * c20)
		c00, c01, c02 = c00 * inverse_determinant, c01 * inverse_determinant, c02 * inverse_determinant
		c10, c11, c12 = c10 * inverse_determinant, c11 * inverse_determinant, c12 * inverse_determinant
		c20, c21, c22 = c20 * inverse_determinant, c21 * inverse_determinant, c22 * inverse_determinant
		local m = self.to_model
		m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8] = c00, c01, c02, c10, c11, c12, c20, c21, c22
		self.down[0], self.down[1], self.down[2] = -c01, -c11, -c21
		local passed = self.dt
		local dt = math.min(passed, 0.1)
		self.dt = 0

		if not self.initialized then
			self.initialized = true
			self.reset = true
			ffi.copy(current, nxt, 96)

			for k = 0, 11 do
				out[k] = (k == 0 or k == 5 or k == 10) and 1 or 0
			end

			self.steps = 0
			self.accumulator = 0
			self.blend_scale, self.blend_end = 0, 0
			return out
		end

		local tx, ty, tz = current[3] - nxt[3], current[7] - nxt[7], current[11] - nxt[11]
		local p00, p01, p02, p10, p11, p12, p20, p21, p22 = current[0],
		current[1],
		current[2],
		current[4],
		current[5],
		current[6],
		current[8],
		current[9],
		current[10]
		out[0], out[1], out[2] = c00 * p00 + c01 * p10 + c02 * p20,
		c00 * p01 + c01 * p11 + c02 * p21,
		c00 * p02 + c01 * p12 + c02 * p22
		out[4], out[5], out[6] = c10 * p00 + c11 * p10 + c12 * p20,
		c10 * p01 + c11 * p11 + c12 * p21,
		c10 * p02 + c11 * p12 + c12 * p22
		out[8], out[9], out[10] = c20 * p00 + c21 * p10 + c22 * p20,
		c20 * p01 + c21 * p11 + c22 * p21,
		c20 * p02 + c21 * p12 + c22 * p22
		out[3], out[7], out[11] = c00 * tx + c01 * ty + c02 * tz,
		c10 * tx + c11 * ty + c12 * tz,
		c20 * tx + c21 * ty + c22 * tz
		ffi.copy(current, nxt, 96)
		local substep = description.substep
		local start_time = self.accumulator
		local accumulator = start_time + dt
		local steps = math.min(math.floor(accumulator / substep), solver.MAX_STEPS)
		self.accumulator = steps == solver.MAX_STEPS and 0 or accumulator - steps * substep
		self.steps = steps
		-- the last step ended start_time before this frame, so that is where what the bones move is still at: the shader
		-- knows that of what is pinned, whoever writes other targets and capsules keeps where they are at blend_end
		self.blend_scale = steps > 0 and substep / accumulator or 0
		local share = 1

		if steps == solver.MAX_STEPS then
			-- a slow frame, or the time that it was not seen, is not simulated whole. What is pinned still goes all the way, and
			-- for the time that is left out the cloth goes along with its owner, or it cracks like a whip
			self.blend_scale = 1 / steps
			share = math.min(steps * substep / (start_time + passed), 1)
		end

		-- the same when its owner catches up after a slow frame, which can be most of a meter in one short one
		local moved = math.sqrt(out[3] * out[3] + out[7] * out[7] + out[11] * out[11])
		local limit = solver.MAX_OWNER_SPEED * passed

		if moved * share > solver.TELEPORT_DISTANCE then self.reset = true end

		if moved * share > limit then share = limit / moved end

		if share < 1 then
			for k = 0, 11 do
				local still = (k == 0 or k == 5 or k == 10) and 1 or 0
				out[k] = still + (out[k] - still) * share
			end
		end

		self.blend_end = steps * self.blend_scale
		return out
	end

	function Instance:Prewarm(seconds)
		self.prewarm = math.floor(seconds / self.description.substep)
	end

	-- the addresses of the frames of now and of the frame before it, nil until there are any
	function Instance:GetFrames()
		if not self.frames_serial then return end

		local address, size = self.frames:GetDeviceAddress(), self.description.particles * FRAME_BYTES
		local now = address + self.frames_at * size
		local moved = self.frames_serial == system.GetFrameNumber() and self.frames_follow
		return now, moved and address + (1 - self.frames_at) * size or now
	end

	function Instance:SetColliderCount(count)
		self.collider_count = count
	end

	function Instance:GetColliders()
		return self.colliders
	end

	function solver.Queue(instance)
		if instance.queued then return end

		instance.queued = true
		queued_count = queued_count + 1
		queue[queued_count] = instance
	end
end

do
	local function model_point(m, wx, wy, wz, px, py, pz)
		px, py, pz = px - wx, py - wy, pz - wz
		return m[0] * px + m[1] * py + m[2] * pz,
		m[3] * px + m[4] * py + m[5] * pz,
		m[6] * px + m[7] * py + m[8] * pz
	end

	local function write_collider(out, o, ax0, ay0, az0, bx0, by0, bz0, ax1, ay1, az1, bx1, by1, bz1, ra, rb)
		out[o], out[o + 1], out[o + 2] = ax0, ay0, az0
		out[o + 3], out[o + 4], out[o + 5] = bx0, by0, bz0
		out[o + 6], out[o + 7], out[o + 8] = ax1, ay1, az1
		out[o + 9], out[o + 10], out[o + 11] = bx1, by1, bz1
		out[o + 24], out[o + 25] = ra, rb
		ffi.cast(UintPtr, out)[o + 26] = 0
	end

	solver.WriteCapsule = write_collider
	local records = {}
	local record_frame = -1
	local frame_bodies = {}
	local frame_count = 0

	local function gather_bodies()
		local frame = system.GetFrameNumber()

		if record_frame == frame then return end

		record_frame = frame
		local bodies = RigidBody.GetMovableBodies()
		local alpha = physics.GetInterpolationAlpha()
		frame_count = 0

		for i = 1, #bodies do
			local body = bodies[i]
			local shape = body:GetShapeType()
			local record = records[body]

			if not record then
				record = {body = body, x = 0, y = 0, z = 0, px = 0, py = 0, pz = 0, frame = -1}
				records[body] = record
			end

			local position = body:GetInterpolatedPosition(alpha)
			local q = body:GetInterpolatedRotation(alpha)
			local qx, qy, qz, qw = q.x, q.y, q.z, q.w
			local r00, r01, r02 = 1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy - qz * qw), 2 * (qx * qz + qy * qw)
			local r10, r11, r12 = 2 * (qx * qy + qz * qw), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz - qx * qw)
			local r20, r21, r22 = 2 * (qx * qz - qy * qw), 2 * (qy * qz + qx * qw), 1 - 2 * (qx * qx + qy * qy)
			local half = body:GetHalfExtents()
			local bounds = body.LocalBounds
			local lx, ly, lz = 0, 0, 0

			if bounds then
				lx, ly, lz = (bounds.min.x + bounds.max.x) * 0.5,
				(bounds.min.y + bounds.max.y) * 0.5,
				(bounds.min.z + bounds.max.z) * 0.5
			end

			local cx = position.x + r00 * lx + r01 * ly + r02 * lz
			local cy = position.y + r10 * lx + r11 * ly + r12 * lz
			local cz = position.z + r20 * lx + r21 * ly + r22 * lz

			if record.frame ~= frame - 1 then
				record.px, record.py, record.pz = cx, cy, cz
			else
				record.px, record.py, record.pz = record.x, record.y, record.z
			end

			record.frame = frame
			record.x, record.y, record.z = cx, cy, cz
			record.axes = record.axes or Doubles(9)
			local axes = record.axes
			axes[0], axes[1], axes[2] = r00, r10, r20
			axes[3], axes[4], axes[5] = r01, r11, r21
			axes[6], axes[7], axes[8] = r02, r12, r22
			record.hx, record.hy, record.hz = half.x, half.y, half.z

			if shape == "sphere" then
				record.kind = 0
				record.radius = body:GetSphereRadius()
				record.segment = 0
			elseif shape == "capsule" then
				local capsule = body:GetPhysicsShape()
				record.kind = 0
				record.radius = capsule:GetRadius()
				record.segment = capsule:GetCylinderHeight() * 0.5
			else
				record.kind = 1
				record.radius = math.min(solver.BOX_ROUNDING, half.x, half.y, half.z)
			end

			record.reach = math.max(half.x, half.y, half.z) + solver.BODY_MARGIN
			frame_count = frame_count + 1
			frame_bodies[frame_count] = record
		end
	end

	-- world_bounds is the region the cloth can reach this frame, owner bodies are skipped so a character does not push its own cloth, and so are those that are parts of it
	function solver.CollectBodies(instance, start, world_bounds, owner)
		gather_bodies()
		local out = instance.colliders
		local count = start
		local m = instance.to_model
		local w = instance.next_matrix
		local wx, wy, wz = w[3], w[7], w[11]

		for i = 1, frame_count do
			if count >= solver.MAX_COLLIDERS then break end

			local record = frame_bodies[i]
			local reach = record.reach
			local x, y, z = record.x, record.y, record.z

			if
				x + reach > world_bounds.min_x and
				x - reach < world_bounds.max_x and
				y + reach > world_bounds.min_y and
				y - reach < world_bounds.max_y and
				z + reach > world_bounds.min_z and
				z - reach < world_bounds.max_z and
				record.body.Owner ~= owner and
				record.body.TraceOwner ~= owner
			then
				local o = count * COLLIDER_FLOATS
				local axes = record.axes
				local scale = 1 / math.sqrt(m[0] * m[0] + m[3] * m[3] + m[6] * m[6])

				if record.kind == 0 then
					local s = record.segment
					local ux, uy, uz = axes[3] * s, axes[4] * s, axes[5] * s
					local ax0, ay0, az0 = model_point(m, wx, wy, wz, record.px - ux, record.py - uy, record.pz - uz)
					local bx0, by0, bz0 = model_point(m, wx, wy, wz, record.px + ux, record.py + uy, record.pz + uz)
					local ax1, ay1, az1 = model_point(m, wx, wy, wz, x - ux, y - uy, z - uz)
					local bx1, by1, bz1 = model_point(m, wx, wy, wz, x + ux, y + uy, z + uz)
					local r = record.radius / scale
					write_collider(out, o, ax0, ay0, az0, bx0, by0, bz0, ax1, ay1, az1, bx1, by1, bz1, r, r)
				else
					local ax0, ay0, az0 = model_point(m, wx, wy, wz, record.px, record.py, record.pz)
					local ax1, ay1, az1 = model_point(m, wx, wy, wz, x, y, z)
					write_collider(out, o, ax0, ay0, az0, 0, 0, 0, ax1, ay1, az1, 0, 0, 0, record.radius / scale, 0)

					for axis = 0, 2 do
						local ex, ey, ez = axes[axis * 3], axes[axis * 3 + 1], axes[axis * 3 + 2]
						local mx, my, mz = m[0] * ex + m[1] * ey + m[2] * ez,
						m[3] * ex + m[4] * ey + m[5] * ez,
						m[6] * ex + m[7] * ey + m[8] * ez
						local length = math.sqrt(mx * mx + my * my + mz * mz)
						out[o + 12 + axis * 3], out[o + 13 + axis * 3], out[o + 14 + axis * 3] = mx / length, my / length, mz / length
					end

					out[o + 21], out[o + 22], out[o + 23] = record.hx / scale, record.hy / scale, record.hz / scale
					ffi.cast(UintPtr, out)[o + 26] = 1
				end

				count = count + 1
			end
		end

		return count
	end
end

local frame_used = 0

local function allocate(bytes)
	local offset = frame_used
	frame_used = frame_used + math.ceil(bytes / 16) * 16
	return offset
end

-- the matrices of a rig's cloth bones are offset on the gpu, so this runs between uploading the rig matrices and skinning
function solver.Dispatch(cmd, updated)
	if queued_count == 0 then return end

	local b = get_buffers()
	local ring = system.GetFrameNumber() % solver.RING
	job_base = ring * solver.MAX_JOBS
	local frame_base = ring * solver.FRAME_BYTES
	frame_used = 0
	local jobs = 0
	local wind = atmosphere.GetWind()
	local wind_time = atmosphere.GetWindTime()

	for q = 1, queued_count do
		local instance = queue[q]
		queue[q] = nil
		instance.queued = nil
		local description = instance.description
		local n = description.particles
		local target_bytes = (instance.targets_end and n * 24 or 0) + (instance.behind and n * 16 or 0)
		local collider_bytes = instance.collider_count * COLLIDER_FLOATS * 4
		local mesh_bytes = #instance.meshes * MESH_WORDS * 4

		if
			instance.removed or
			jobs >= solver.MAX_JOBS or
			frame_used + target_bytes + collider_bytes + mesh_bytes + 48 > solver.FRAME_BYTES
		then
			if not instance.removed and not solver.warned then
				solver.warned = true
				llog("cloth is full (%d jobs), the rest of the cloth does not move this frame", jobs)
			end

			goto continue
		end

		do
			local job = b.job_data[job_base + jobs]
			local address = b.frame_address + frame_base
			ffi.cast(uint64_ptr, job.particles)[0] = description.particles_address
			ffi.cast(uint64_ptr, job.constraints)[0] = description.constraints_address
			ffi.cast(uint64_ptr, job.colors)[0] = description.colors_address
			ffi.cast(uint64_ptr, job.adjacency)[0] = description.adjacency_address
			ffi.cast(uint64_ptr, job.outputs)[0] = description.outputs_address
			ffi.cast(uint64_ptr, job.state)[0] = instance.state_address

			if instance.targets_end then
				local offset = allocate(n * 24)
				local floats = ffi.cast(FloatPtr, b.frame_data + frame_base + offset)
				local start, finish = instance.targets_start, instance.targets_end

				for k = 0, n * 3 - 1 do
					floats[k] = start[k]
					floats[n * 3 + k] = finish[k]
				end

				ffi.cast(uint64_ptr, job.targets)[0] = address + offset
			else
				ffi.cast(uint64_ptr, job.targets)[0] = 0
			end

			if instance.behind then
				local offset = allocate(n * 16)
				ffi.copy(b.frame_data + frame_base + offset, instance.behind, n * 16)
				ffi.cast(uint64_ptr, job.behind)[0] = address + offset
			else
				ffi.cast(uint64_ptr, job.behind)[0] = 0
			end

			job.reach, job.slide = description.reach, description.slide

			if instance.collider_count > 0 then
				local offset = allocate(collider_bytes)
				ffi.copy(b.frame_data + frame_base + offset, instance.colliders, collider_bytes)
				ffi.cast(uint64_ptr, job.colliders)[0] = address + offset
			else
				ffi.cast(uint64_ptr, job.colliders)[0] = 0
			end

			if mesh_bytes > 0 then
				local offset = allocate(mesh_bytes)
				local words = ffi.cast(UintPtr, b.frame_data + frame_base + offset)

				for m, mesh in ipairs(instance.meshes) do
					local o = (m - 1) * MESH_WORDS
					ffi.cast(uint64_ptr, words + o)[0] = mesh.bind_address
					ffi.cast(uint64_ptr, words + o + 2)[0] = mesh.destination_address
					ffi.cast(uint64_ptr, words + o + 4)[0] = mesh.previous_address
					local range = description.meshes[m]
					words[o + 6] = range.first
					words[o + 7] = range.count * 2 + (mesh.written and 0 or 1)
					mesh.written = true
					updated[tonumber(mesh.destination_address)] = true
				end

				ffi.cast(uint64_ptr, job.meshes)[0] = address + offset
			else
				ffi.cast(uint64_ptr, job.meshes)[0] = 0
			end

			ffi.cast(uint64_ptr, job.matrices)[0] = instance.matrices_address or 0
			instance.matrices_address = nil
			local frame, current = instance.frame, instance.current_matrix

			for k = 0, 11 do
				job.frame[k] = frame[k]
				job.world[k] = current[k]
			end

			for k = 0, 8 do
				job.to_model[k] = instance.to_model[k]
			end

			local down, rest_down = instance.down, description.rest_down

			if rest_down then
				local size = math.sqrt(down[0] * down[0] + down[1] * down[1] + down[2] * down[2])
				job.gravity[0] = down[0] - rest_down[1] * size
				job.gravity[1] = down[1] - rest_down[2] * size
				job.gravity[2] = down[2] - rest_down[3] * size
			else
				job.gravity[0], job.gravity[1], job.gravity[2] = down[0], down[1], down[2]
			end

			job.wind[0], job.wind[1], job.wind[2] = wind.x, wind.y, wind.z
			job.wind_time = wind_time
			-- the ground under the cloth, or else its owner's origin
			job.ground_y = instance.ground_y or current[7]
			job.turbulence = description.turbulence
			job.substep = description.substep
			job.damping = description.damping
			job.pressure = description.pressure
			job.skin = description.skin
			job.thickness = description.thickness
			job.friction = description.friction
			job.particle_count = n
			job.color_count = description.color_count
			job.collider_count = instance.collider_count
			job.mesh_count = #instance.meshes
			job.iterations = description.iterations
			local steps = instance.steps
			job.blend_scale = instance.blend_scale

			if instance.prewarm then
				steps = steps + instance.prewarm
				job.blend_scale = 0
				instance.prewarm = nil
			end

			job.steps = steps
			job.alpha = instance.accumulator / description.substep
			job.flags = (
					instance.reset and
					FLAG_RESET or
					0
				) + (
					description.toward_target and
					FLAG_TOWARD_TARGET or
					0
				) + (
					description.goes_along and
					FLAG_GOES_ALONG or
					0
				) + (
					description.offsets and
					FLAG_OFFSETS or
					0
				)
			ffi.cast(uint64_ptr, job.neighbours)[0] = description.neighbours_address or 0

			if instance.frames then
				local serial = system.GetFrameNumber()
				instance.frames_follow = not instance.reset and instance.frames_serial == serial - 1
				instance.frames_serial = serial

				-- offsets are only read in the frame they are written in, and always at one place
				if not description.offsets then instance.frames_at = 1 - instance.frames_at end

				ffi.cast(uint64_ptr, job.frames)[0] = instance.frames:GetDeviceAddress() + instance.frames_at * n * FRAME_BYTES
			else
				ffi.cast(uint64_ptr, job.frames)[0] = 0
			end

			instance.reset = false
			jobs = jobs + 1
		end

		::continue::
	end

	queued_count = 0

	if jobs == 0 then return end

	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	gpu_timing.BeginScope(cmd, "cloth", "scene acceleration")
	get_pipeline():Dispatch(cmd, jobs, 1, 1)
	gpu_timing.EndScope(cmd, "cloth")
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

return solver
