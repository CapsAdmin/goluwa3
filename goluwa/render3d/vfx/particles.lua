local ffi = require("ffi")
local vk = import("goluwa/bindings/vk.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local medium_lighting = import("goluwa/render3d/media/medium_lighting.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local hit = import("goluwa/render3d/scene/hit.lua")
local rt = import("goluwa/render3d/scene/rt.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local media = import("goluwa/render3d/media/media.lua")
local exposure_compensation = import("goluwa/render3d/translucent/exposure_compensation.lua")
local particles = {}
particles.MAX_SYSTEMS = 8
particles.LOCAL_SIZE = 64
particles.RELIGHT_INTERVAL = 4
local LOCAL_LIGHT_LIMIT = 8
local BINDING_LIGHT_GRID = 4
local BINDING_TLAS = 20
local BINDING_HIT = 21
local BINDING_OPTICAL = BINDING_HIT + hit.BINDING_COUNT
local COLLISION_MODES = {shelter_map = 1, scene_depth = 2, rays = 3, per_particle = 4}
local PARTICLE_BYTES = 96
particles.MAX_SPRITE_TEXTURES = 16
particles.systems = {}
local sprite_textures = {}
local sprite_grids = {}

function particles.GetSpriteSlot(texture, columns, rows, rects)
	for index, other in ipairs(sprite_textures) do
		if other == texture then return index end
	end

	assert(
		#sprite_textures < particles.MAX_SPRITE_TEXTURES,
		"too many particle sprite textures"
	)
	sprite_textures[#sprite_textures + 1] = texture
	sprite_grids[#sprite_textures] = {columns, rows, rects}
	return #sprite_textures
end

local system_layout = {
	{"count", "int"},
	{"first", "int"},
	{"coverage_scale", "float"},
	{"streak_time", "float"},
	{"scatter_g", "float"},
	{"albedo", "vec4"},
	{"fade_time", "float"},
	{"fade_near", "float"},
	{"fade_far", "float"},
	{"collision", "int"},
	{"lit", "int"},
	{"scheduled", "int"},
	{"after_aa", "int"},
	{"streak_fade", "float"},
	{"streak_ripple", "float"},
	{"streak_opacity", "float"},
	{"streak_softness", "float"},
	{"streak_core_mean", "float"},
	{"streak_cap_mean", "float"},
	{"streak_spread", "float"},
}
local pools_and_systems = {
	{"pools", "uint64_t", particles.MAX_SYSTEMS},
	{"systems", system_layout, particles.MAX_SYSTEMS},
	{"system_count", "int"},
}

function particles.Register(def)
	local index = #particles.systems + 1

	for i, other in ipairs(particles.systems) do
		if other.name == def.name then
			index = i
			def.pool = other.pool

			break
		end
	end

	assert(index <= particles.MAX_SYSTEMS, "too many particle systems")
	def.scatter_g = media.presets[def.medium].PhaseG
	def.albedo = media.GetAlbedo(def.medium)
	def.block = def.block or {}
	def.declarations = def.declarations or ""
	def.visibility = def.visibility or "return 1.0;"
	def.fade_time = def.fade_time or 0
	def.fade_near = def.fade_near or 0
	def.fade_far = def.fade_far or 0
	def.depth_near = def.depth_near or 0.1
	def.depth_far = def.depth_far or 100
	def.collide = def.collide or ""
	def.collision_mode = def.collision_mode or "return 0;"
	def.shade = def.shade or (def.lit ~= false and "p.radiance = p.light;" or "")
	def.streak_softness = def.streak_softness or 1
	def.streak_spread = def.streak_spread or 1

	do
		local n = def.streak_softness
		local core, steps = 0, 256

		for i = 0, steps - 1 do
			local x = (i + 0.5) / steps
			core = core + (1 - x * x) ^ n / steps
		end

		def.streak_core_mean = core
		def.streak_cap_mean = math.pi / (4 * (n + 1))
	end

	particles.systems[index] = def
	return def
end

local retired_pools = {}

function particles.GetPool(def, cmd)
	local frame = system.GetFrameNumber()

	while retired_pools[1] and frame - retired_pools[1].frame > 8 do
		table.remove(retired_pools, 1)
	end

	local bytes = (def.GetPoolCount and def.GetPoolCount() or def.max_count) * PARTICLE_BYTES

	if def.pool and def.pool:GetSize() >= bytes then return def.pool end

	if def.pool then
		retired_pools[#retired_pools + 1] = {pool = def.pool, frame = frame}
	end

	def.pool = render.CreateBuffer{
		byte_size = bytes,
		buffer_usage = {"storage_buffer", "transfer_src", "transfer_dst", "shader_device_address"},
		memory_property = {"device_local"},
		label = "particles " .. def.name,
	}
	cmd:FillBuffer(def.pool, 0, def.pool:GetSize(), 0)
	cmd:PipelineBarrier{
		srcStage = "transfer",
		dstStage = "compute",
		bufferBarriers = {
			{
				buffer = def.pool,
				srcAccessMask = "transfer_write",
				dstAccessMask = "shader_write",
			},
		},
	}
	return def.pool
end

do
	local Record = ffi.typeof([[struct {
		float position[3];
		float age;
		float velocity[3];
		float life;
		float radiance[3];
		float visibility;
		float light[3];
		float width;
		uint32_t user[3];
		uint32_t spare;
		float sprite[4];
	}]])
	assert(ffi.sizeof(Record) == PARTICLE_BYTES)
	local RecordArray = ffi.typeof("$[?]", Record)
	local BufferCopy = ffi.typeof("$[1]", vk.VkBufferCopy)

	function particles.Download(def)
		local size = def.pool:GetSize()
		local readback = render.CreateBuffer{
			byte_size = size,
			buffer_usage = {"transfer_dst"},
			memory_property = {"host_visible", "host_coherent", "host_cached"},
			label = "particles readback",
		}
		local copy = BufferCopy()
		copy[0].size = size
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd.gpu_timing_disabled = true
		cmd:Begin()
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = "transfer",
			bufferBarriers = {
				{
					buffer = def.pool,
					srcAccessMask = "shader_write",
					dstAccessMask = "transfer_read",
				},
			},
		}
		cmd:CopyBuffer(def.pool, readback, copy, 1)
		cmd:End()
		render.SubmitAndWait(cmd)
		cmd:Remove()
		local out = RecordArray(size / PARTICLE_BYTES)
		ffi.copy(out, readback:Map(), size)
		readback:Remove()
		return out
	end
end

function particles.WriteSystems(block)
	local first = 0

	for i, def in ipairs(particles.systems) do
		local entry = block.systems[i - 1]
		local count, coverage_scale = 0, 1

		if def.IsActive() then count, coverage_scale = def.GetCount() end

		if def.pool then count = math.min(count, def.pool:GetSize() / PARTICLE_BYTES) end

		block.pools[i - 1] = def.pool and def.pool:GetDeviceAddress() or 0
		entry.count = count
		entry.first = first
		entry.coverage_scale = coverage_scale
		entry.streak_time = def.streak_time
		entry.scatter_g = def.scatter_g
		entry.albedo[0], entry.albedo[1], entry.albedo[2] = def.albedo.x, def.albedo.y, def.albedo.z
		entry.fade_time = def.fade_time
		entry.fade_near = def.fade_near * render3d.GetViewScale()
		entry.fade_far = def.fade_far * render3d.GetViewScale()
		entry.collision = def.collision and
			assert(COLLISION_MODES[def.collision], "unknown collision " .. def.collision) or
			0
		entry.lit = def.lit == false and 0 or 1
		entry.scheduled = def.should_spawn and 1 or 0
		entry.after_aa = def.after_aa and 1 or 0
		entry.streak_fade = def.streak_fade or 0
		entry.streak_ripple = def.streak_ripple or 0
		entry.streak_opacity = def.streak_opacity or 1
		entry.streak_softness = def.streak_softness
		entry.streak_core_mean = def.streak_core_mean
		entry.streak_cap_mean = def.streak_cap_mean
		entry.streak_spread = def.streak_spread
		first = first + count
	end

	block.system_count = #particles.systems
	return first
end

function particles.GetParticleGLSL()
	return [[

		struct Particle {
			vec3 position;
			float age;
			vec3 velocity;
			float life;
			vec3 radiance;
			float visibility;
			vec3 light;
			float width;
			uvec3 user;
			uint spare;
			vec4 sprite;
		};

		layout(buffer_reference, scalar) buffer ParticleBuffer { Particle p[]; };
		layout(buffer_reference, scalar) readonly buffer ParticleBufferRead { Particle p[]; };
	]]
end

function particles.GetCollisionGLSL()
	return [[

		vec3 particle_previous;

		bool particle_probe_shelter_map(vec3 pos, out vec3 surface, out vec3 normal) {
			surface = pos;
			normal = vec3(0.0, 1.0, 0.0);

			if (particle_data.shelter_texture == -1) return false;

			mat4 m = particle_data.shelter_matrix;
			vec4 light_space_pos = m * vec4(pos, 1.0);
			vec3 coords = light_space_pos.xyz / light_space_pos.w;
			coords.xy = coords.xy * 0.5 + 0.5;

			if (any(lessThan(coords, vec3(0.0))) || any(greaterThan(coords, vec3(1.0)))) return false;

			vec3 gradient = vec3(m[0].z, m[1].z, m[2].z);
			float stored = textureLod(TEXTURE(particle_data.shelter_texture), coords.xy, 0.0).r;

			if (stored >= coords.z - 0.05 * length(gradient)) return false;

			surface = pos - gradient * ((coords.z - stored) / dot(gradient, gradient));
			normal = -normalize(gradient);
			return true;
		}

		// the share of particles falling with this spread (sideways metres per metre fallen) that reach pos through open
		// sky: the shelter map tested on a disc across the fall, as wide as the drift over the distance pos is below the
		// surface that shelters it plus base_radius, turned by seed
		float particle_shelter_open(vec3 pos, float spread, float base_radius, float seed) {
			if (particle_data.shelter_texture == -1) return 1.0;

			mat4 m = particle_data.shelter_matrix;
			vec4 light_space_pos = m * vec4(pos, 1.0);
			vec3 coords = light_space_pos.xyz / light_space_pos.w;
			coords.xy = coords.xy * 0.5 + 0.5;

			if (any(lessThan(coords, vec3(0.0))) || any(greaterThan(coords, vec3(1.0)))) return 1.0;

			vec3 gradient = vec3(m[0].z, m[1].z, m[2].z);
			float per_meter = length(gradient);
			float below = (coords.z - textureLod(TEXTURE(particle_data.shelter_texture), coords.xy, 0.0).r) / per_meter;
			float radius = min(spread * max(below, 0.0) + base_radius, 8.0);
			vec3 fall = gradient / per_meter;
			vec3 side = normalize(cross(fall, abs(fall.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
			vec3 other = cross(fall, side);
			float open = 0.0;

			for (int i = 0; i < 8; i++) {
				float r = sqrt((float(i) + 0.5) / 8.0) * radius;
				float angle = float(i) * 2.3999632 + seed * 6.2831853;
				vec4 tap = m * vec4(pos + (side * cos(angle) + other * sin(angle)) * r, 1.0);
				vec2 uv = tap.xy / tap.w * 0.5 + 0.5;
				open += textureLod(TEXTURE(particle_data.shelter_texture), uv, 0.0).r >= coords.z - 0.05 * per_meter ? 1.0 : 0.0;
			}

			return open / 8.0;
		}

		vec3 particle_world_from_depth(vec2 uv, float depth) {
			vec4 view_pos = particle_data.inv_projection * vec4(uv * 2.0 - 1.0, depth, 1.0);
			return (particle_data.inv_view * vec4(view_pos.xyz / view_pos.w, 1.0)).xyz;
		}

		bool particle_trace_scene_depth(vec3 a, vec3 b, out vec3 hit, out vec3 normal) {
			vec4 clip = particle_data.projection * particle_data.view * vec4(b, 1.0);

			if (clip.w <= 0.0) return false;

			vec2 uv = clip.xy / clip.w * 0.5 + 0.5;

			if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return false;

			ivec2 pixel = clamp(ivec2(uv * vec2(textureSize(TEXTURE(particle_data.depth_tex), 0))), ivec2(0), textureSize(TEXTURE(particle_data.depth_tex), 0) - 1);
			float depth = gbuffer_depth(pixel);

			if (depth <= 0.0) return false;

			float surface_depth = get_view_depth(uv, depth);
			float before_depth = -(particle_data.view * vec4(a, 1.0)).z;

			if (clip.w <= surface_depth || before_depth > surface_depth || clip.w - surface_depth > max(max(0.3, surface_depth * 0.05), distance(a, b) * 1.5)) return false;

			hit = particle_world_from_depth(uv, depth);
			normal = gbuffer_normal(pixel);

			if (dot(normal, a - hit) < 0.0) normal = -normal;

			return true;
		}

		bool particle_trace_rays(vec3 a, vec3 b, float radius, out vec3 hit, out vec3 normal) {
			vec3 step = b - a;
			float length_of_step = length(step);

			if (particle_data.bvh_ready == 0 || length_of_step < 1e-5) return false;

			scene_trace_hit result;

			if (!scene_trace(a, step / length_of_step, 0.0, length_of_step + radius, result)) return false;

			hit = result.position;
			normal = result.normal;
			return true;
		}

		bool particle_trace(int mode, vec3 a, vec3 b, float radius, out vec3 hit, out vec3 normal) {
			if (mode == 1) {
				vec3 surface;
				vec3 surface_normal;

				// only a step that crossed the surface hits it: one that drifts in under a roof from the side is not on it
				return !particle_probe_shelter_map(a, surface, surface_normal) && particle_probe_shelter_map(b, hit, normal) && distance(b, hit) <= distance(a, b) + 0.05;
			}

			if (mode == 2) return particle_trace_scene_depth(a, b, hit, normal);

			return particle_trace_rays(a, b, radius, hit, normal);
		}

		void particle_stick(inout Particle p, vec3 hit, vec3 normal) {
			p.position = hit + normal * p.width * 0.5;
			p.velocity = vec3(0.0);
		}

		void particle_bounce(inout Particle p, vec3 hit, vec3 normal, float restitution, float friction) {
			float along = dot(p.velocity, normal);
			p.velocity = (p.velocity - along * normal) * (1.0 - friction) - along * restitution * normal;
			p.position = hit + normal * (p.width * 0.5 + 0.002);
		}
	]]
end

function particles.GetSimulationGLSL()
	local functions = {}
	local spawns = {}
	local updates = {}
	local visibilities = {}
	local collides = {}
	local shades = {}
	local should_spawns = {}
	local collision_modes = {}
	local phases = {}

	for i, def in ipairs(particles.systems) do
		functions[#functions + 1] = (
				def.GetDeclarations and
				def.GetDeclarations() or
				def.declarations
			) .. string.format(
				[[
			void %s_spawn(uint index, uint generation, inout Particle p) {
				%s
			}

			void %s_update(uint index, float dt, inout Particle p) {
				%s
			}

			float %s_visibility(uint index, Particle p) {
				%s
			}

			void %s_collide(uint index, inout Particle p, vec3 previous, vec3 hit, vec3 normal) {
				%s
			}

			void %s_shade(uint index, inout Particle p) {
				%s
			}

			bool %s_should_spawn(uint index) {
				%s
			}

			int %s_collision_mode(Particle p) {
				%s
			}

			float %s_phase(uint index, Particle p, float g) {
				%s
			}
		]],
				def.name,
				def.spawn,
				def.name,
				def.update,
				def.name,
				def.visibility,
				def.name,
				def.collide,
				def.name,
				def.shade,
				def.name,
				def.should_spawn or "return false;",
				def.name,
				def.collision_mode,
				def.name,
				def.phase or "return g;"
			)
		spawns[#spawns + 1] = string.format("case %du: %s_spawn(index, generation, p); break;", i - 1, def.name)
		updates[#updates + 1] = string.format("case %du: %s_update(index, dt, p); break;", i - 1, def.name)
		shades[#shades + 1] = string.format("case %du: %s_shade(index, p); break;", i - 1, def.name)
		should_spawns[#should_spawns + 1] = string.format("case %du: forced = %s_should_spawn(index); break;", i - 1, def.name)
		phases[#phases + 1] = string.format("case %du: g = %s_phase(index, p, g); break;", i - 1, def.name)
		collision_modes[#collision_modes + 1] = string.format("case %du: mode = %s_collision_mode(p); break;", i - 1, def.name)
		collides[#collides + 1] = string.format(
			"case %du: %s_collide(index, p, particle_previous, hit, normal); break;",
			i - 1,
			def.name
		)
		visibilities[#visibilities + 1] = string.format("case %du: visibility *= %s_visibility(index, p); break;", i - 1, def.name)
	end

	return particles.GetCollisionGLSL() .. table.concat(functions, "\n") .. [[

		vec3 get_particle_irradiance(vec3 P, vec3 N) {
			vec3 environment = sample_environment_irradiance(particle_data.env_irradiance_tex, N);

			if (!gi_available() || !gi_in_volume(P)) return environment;

			float weight;
			vec4 probes = gi_sample_irradiance(P, N, vec3(0.0), radiance_cache_data.radiance_cache_smooth_blend != 0, RADIANCE_CACHE_VISIBILITY_MIN_WEIGHT, weight);
			return mix(environment, medium_probe_ambient(P, probes.rgb), saturate(weight / ]] .. gi.MIN_WEIGHT .. [[));
		}

		float get_particle_forward_fraction(float g) {
			if (abs(g) < 1e-4) return 0.5;

			return (1.0 - g * g) / (2.0 * g) * (1.0 / (1.0 - g) - 1.0 / sqrt(1.0 + g * g));
		}

		vec3 get_particle_radiance(vec3 P, vec3 view_dir, float g) {
			float forward_fraction = get_particle_forward_fraction(g);
			vec3 sun_dir = get_current_primary_sun_direction();
			vec3 point = get_atmosphere_camera_origin(P);
			// the fluid volumes (smoke, gas) toward the sun, as every light path through the media sees them
			vec3 sun = ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR * sample_transmittance_lut(point, sun_dir) * get_ground_fog_sun_transmittance(point, sun_dir) * get_particle_sun_visibility(P, sun_dir) * optical_range_tint(optical_ranges.z, optical_ranges.w, P, sun_dir, 1e4, true, false, false);
			vec3 radiance = sun * phase_henyey_greenstein(dot(view_dir, sun_dir), g);
			// the environment and probes store irradiance over pi, the radiance an even sky of it would have
			radiance += get_particle_irradiance(P, view_dir) * forward_fraction + get_particle_irradiance(P, -view_dir) * (1.0 - forward_fraction);
			return radiance + get_local_light_scattering(view_dir, P, g);
		}

		void main() {
			uint index = gl_GlobalInvocationID.x;
			uint system_index = gl_GlobalInvocationID.y;

			if (system_index >= uint(particle_data.system_count)) return;

			systems_t system = particle_data.systems[system_index];

			if (index >= uint(system.count)) return;

			ParticleBuffer pool = ParticleBuffer(particle_data.pools[system_index]);
			Particle p = pool.p[index];
			bool was_hidden = p.visibility <= 0.0;
			bool alive = p.life > 0.0 && p.age < p.life;
			bool forced = false;

			if (system.scheduled != 0) {
				switch (system_index) {
					]] .. table.concat(should_spawns, "\n") .. [[
				}

				if (!alive && !forced) {
					if (p.visibility > 0.0) {
						p.visibility = 0.0;
						pool.p[index] = p;
					}

					return;
				}
			}

			bool fresh = !alive || forced;
			float dt = particle_data.dt;

			if (fresh) {
				uint generation = p.user.x + 1u;
				p = Particle(vec3(0.0), 0.0, vec3(0.0), 0.0, vec3(0.0), 0.0, vec3(0.0), 0.0, uvec3(generation, 0u, 0u), 0u, vec4(0.0));

				switch (system_index) {
					]] .. table.concat(spawns, "\n") .. [[
				}

				if (generation == 1u && system.scheduled == 0) p.age = pcg3d_unorm(uvec3(index, system_index, 977u)).x * p.life;
			} else {
				p.age += dt;
				particle_previous = p.position;

				switch (system_index) {
					]] .. table.concat(updates, "\n") .. [[
				}

				vec3 hit;
				vec3 normal;

				int mode = system.collision;

				if (mode == 4) {
					switch (system_index) {
						]] .. table.concat(collision_modes, "\n") .. [[
					}
				}

				if (mode != 0 && particle_trace(mode, particle_previous, p.position, p.width * 0.5, hit, normal)) {
					switch (system_index) {
						]] .. table.concat(collides, "\n") .. [[
					}
				}
			}

			float distance_to_camera = distance(p.position, particle_data.camera_position);
			float visibility = 1.0;

			if (system.fade_far > 0.0) visibility = (1.0 - smoothstep(0.7 * system.fade_far, system.fade_far, distance_to_camera)) * smoothstep(0.3 * system.fade_near, system.fade_near, distance_to_camera);

			if (system.fade_time > 0.0) visibility *= smoothstep(0.0, system.fade_time, p.age) * smoothstep(0.0, system.fade_time, p.life - p.age);

			if (visibility > 0.0) {
				switch (system_index) {
					]] .. table.concat(visibilities, "\n") .. [[
				}
			}

			p.visibility = visibility;

			if (visibility > 0.0 && system.lit != 0 && (fresh || was_hidden || (index + uint(particle_data.frame)) % ]] .. particles.RELIGHT_INTERVAL .. [[u == 0u)) {
				vec3 view_dir = (p.position - particle_data.camera_position) / max(distance_to_camera, 1e-4);
				float g = system.scatter_g;

				switch (system_index) {
					]] .. table.concat(phases, "\n") .. [[
				}

				vec3 light = get_particle_radiance(p.position, view_dir, g) * system.albedo.rgb;
				p.light = light;
			}

			if (visibility > 0.0) {
				switch (system_index) {
					]] .. table.concat(shades, "\n") .. [[
				}
			}

			pool.p[index] = p;
		}
	]]
end

function particles.BuildSimulationPasses()
	local bvh_ready = false
	local uniform_buffers = {
		{
			Name = "radiance_cache_data",
			Block = gi.GetProbeBlockLayout(),
			Write = gi.WriteProbeBlock,
		},
		{
			Name = "particle_data",
			Block = {
				render3d.camera_block,
				{"frame", "int"},
				{"dt", "float"},
				{"env_irradiance_tex", "int"},
				post_source.pre_exposure_block,
				{"lights", "uint64_t"},
				{"light_count", "int"},
				{"shadows", scene_lights.BuildShadowsBlockLayout()},
				medium_lighting.GetFroxelLightBlockField(),
				atmosphere.GetBlockLayout(),
				light_occlusion.GetBlockLayout(),
				surface_weather.block,
				gbuffer_layout.block,
				{"bvh_ready", "int"},
				pools_and_systems,
			},
			Write = function(self, block)
				block.frame = system.GetFrameNumber()
				block.dt = particles.GetStepTime()
				block.env_irradiance_tex = self:GetTextureIndex(render3d.GetEnvironmentIrradianceTexture())
				block.bvh_ready = bvh_ready and 1 or 0
				medium_lighting.WriteLightsBlock(self, block)
				light_occlusion.WriteOcclusionBlock(block)
				particles.WriteSystems(block)
				return block
			end,
		},
	}
	local before, after = {}, {}
	local pooled_before, pooled_after = {}, {}

	for i = 1, #particles.systems do
		before[i] = {srcAccessMask = "shader_read", dstAccessMask = "shader_write"}
		after[i] = {srcAccessMask = "shader_write", dstAccessMask = "shader_read"}
	end

	for i, def in ipairs(particles.systems) do
		uniform_buffers[#uniform_buffers + 1] = {
			Name = def.name .. "_data",
			Block = def.block,
			Write = def.WriteBlock,
		}
	end

	return {
		{
			Name = "particles_simulate",
			ComputePass = true,
			LocalSize = {x = particles.LOCAL_SIZE, y = 1, z = 1},
			SampledImages = {
				{
					Name = "light_oct_map",
					Type = "sampler2DArray",
					GetDescriptor = light_occlusion.GetOcclusionDescriptor,
				},
			},
			UniformBuffers = uniform_buffers,
			StorageBuffers = {
				{binding_index = BINDING_LIGHT_GRID},
				{binding_index = BINDING_OPTICAL},
			},
			DescriptorSets = hit.IsSupported() and
				hit.GetDescriptorSets(BINDING_HIT, "compute", BINDING_TLAS) or
				nil,
			OnPreDraw = function(self, cmd, frame, desc)
				light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
				ray_materials.BindOpticalVolumes(self, desc, BINDING_OPTICAL)
				local wants_rays = false

				for _, def in ipairs(particles.systems) do
					if def.IsActive() and (def.collision == "rays" or def.UsesRays and def.UsesRays()) then
						wants_rays = true
					end
				end

				bvh_ready = wants_rays and hit.IsSupported()

				if hit.IsSupported() then
					self:UpdateDescriptorSet("acceleration_structure_khr", desc, BINDING_TLAS, 0, rt.GetTLAS(cmd))
					hit.Bind(self, desc, BINDING_HIT)
				end

				for _, def in ipairs(particles.systems) do
					if def.IsActive() then particles.GetPool(def, cmd) end
				end
			end,
			OnDraw = function(self, cmd, fb, frame, desc)
				if not particles.IsActive() then return end

				local widest = 0
				table.clear(pooled_before)
				table.clear(pooled_after)

				for i, def in ipairs(particles.systems) do
					if def.pool then
						before[i].buffer = def.pool
						after[i].buffer = def.pool
						pooled_before[#pooled_before + 1] = before[i]
						pooled_after[#pooled_after + 1] = after[i]
					end

					if def.IsActive() then widest = math.max(widest, (def.GetCount())) end
				end

				cmd:PipelineBarrier{
					srcStage = {"vertex", "compute"},
					dstStage = "compute",
					bufferBarriers = pooled_before,
				}
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, widest, #particles.systems, 1, desc, self.dynamic_offsets)
				cmd:PipelineBarrier{
					srcStage = "compute",
					dstStage = {"vertex", "compute"},
					bufferBarriers = pooled_after,
				}
			end,
			CustomDeclarations = particles.GetParticleGLSL() .. light_grid.GetGLSL(BINDING_LIGHT_GRID) .. ray_materials.GetOpticalDeclarationsGLSL(BINDING_OPTICAL) .. (
					hit.IsSupported() and
					hit.GetSceneGLSL("particle_scene", BINDING_TLAS) .. hit.GetGLSL(BINDING_HIT)
					or
					""
				),
			Shader = glsl_common.GetHashGLSL() .. exposure_compensation.GetGLSL() .. glsl_common.GetPhaseGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ray_materials.GetOpticalTintGLSL() .. gbuffer_layout.GetDecodeGLSL("particle_data") .. screen_reconstruct.GetViewDepthGLSL("particle_data") .. (
					hit.IsSupported() and
					hit.GetTraceGLSL("particle_scene") or
					hit.GetStubTraceGLSL()
				) .. ibl.GetEnvironmentGLSLCode() .. gi.GetCommonGLSL() .. gi.GetMediumGLSL() .. light_occlusion.GetSamplingGLSL("particle_data") .. scene_lights.GetLightGLSLCode() .. medium_lighting.GetSunHelpersGLSL("particle_data") .. atmosphere.GetGLSLDefines("particle_data", "get_current_primary_sun_illuminance()") .. atmosphere.GetAerialPerspectiveGLSLCode() .. directional_shadows.GetMediumDirectionalShadowGLSL("particle_data", "get_particle_sun_visibility") .. scene_lights.GetPointShadowGLSL("particle_data") .. medium_lighting.GetLocalLightsGLSL("particle_data", LOCAL_LIGHT_LIMIT, {field = true}) .. medium_lighting.GetProbeAmbientGLSL("particle_data") .. particles.GetSimulationGLSL(),
		},
	}
end

function particles.GetStepTime()
	return math.clamp(system.GetElapsedTime() - render3d.GetPreviousElapsedTime(), 0, 0.1)
end

local draw_block = {
	Name = "particle_draw",
	Block = {
		render3d.camera_block,
		render3d.prev_camera_block,
		post_source.pre_exposure_block,
		{"b0_tex", "int"},
		{"moments_tex", "int"},
		{"depth_range", "uint64_t"},
		{"depth_limits", "vec4"},
		{"dt", "float"},
		{"layer_active", "int"},
		{"sprite_textures", "int", particles.MAX_SPRITE_TEXTURES},
		{"sprite_grids", "vec4", particles.MAX_SPRITE_TEXTURES},
		pools_and_systems,
	},
	Write = function(self, block)
		block.layer_active = post_source.IsEffectLayerActive() and 1 or 0

		for index, texture in ipairs(sprite_textures) do
			block.sprite_textures[index - 1] = self:GetTextureIndex(texture)
			block.sprite_grids[index - 1][0] = sprite_grids[index][1]
			block.sprite_grids[index - 1][1] = sprite_grids[index][2]
			block.sprite_grids[index - 1][2] = sprite_grids[index][3] and self:GetTextureIndex(sprite_grids[index][3]) or -1
		end

		local b0, moments = translucent_moments.GetTextures()
		block.b0_tex = self:GetTextureIndex(b0)
		block.moments_tex = self:GetTextureIndex(moments)
		translucent_moments.WriteDepthRange(block)
		block.dt = system.GetElapsedTime() - render3d.GetPreviousElapsedTime()
		particles.WriteSystems(block)
		return block
	end,
	UploadScope = "frame",
}
local vertex_outputs = {
	{"position", "vec3"},
	{"radiance", "vec3"},
	{"alpha", "float"},
	{"shape", "vec3"},
	{"motion", "vec2"},
	{"sprite", "vec2"},
	{"streak", "vec4"},
}

local function get_vertex_glsl(layer)
	return "const int PARTICLE_LAYER = " .. layer .. ";\n" .. particles.GetParticleGLSL() .. [[
		vec2 get_particle_screen_motion(vec3 world_pos, vec3 prev_world_pos) {
			vec4 clip = particle_draw.projection * particle_draw.view * vec4(world_pos, 1.0);
			vec4 prev_clip = particle_draw.prev_projection * particle_draw.prev_view * vec4(prev_world_pos, 1.0);

			if (clip.w <= 0.0001 || prev_clip.w <= 0.0001) return vec2(0.0);

			return (clip.xy / clip.w - prev_clip.xy / prev_clip.w) * 0.5;
		}

		void main() {
			int system_index = 0;

			while (system_index + 1 < particle_draw.system_count && gl_InstanceIndex >= particle_draw.systems[system_index + 1].first) system_index++;

			systems_t system = particle_draw.systems[system_index];
			Particle p = ParticleBufferRead(particle_draw.pools[system_index]).p[gl_InstanceIndex - system.first];

			if ((system.after_aa != 0 && particle_draw.layer_active != 0) != (PARTICLE_LAYER == 1)) {
				gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
				return;
			}

			if (p.visibility <= 0.0) {
				gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
				return;
			}

			vec3 camera = particle_draw.camera_position;
			vec3 head = p.position;

			if (abs(p.sprite.y) > 0.5) {
				float sprite_across = float(gl_VertexIndex & 1) * 2.0 - 1.0;
				float sprite_along = float(gl_VertexIndex >> 1) * 2.0 - 1.0;
				mat3 view_basis = mat3(particle_draw.inv_view);
				vec3 sprite_position;

				if (p.sprite.y < 0.0) {
					vec3 in_view_plane = p.velocity - view_basis[2] * dot(p.velocity, view_basis[2]);
					float flat_speed = length(in_view_plane);
					vec3 streak_dir = flat_speed > 1e-4 ? in_view_plane / flat_speed : view_basis[1];
					float streak_length = p.width + flat_speed * p.sprite.x;
					vec3 streak_center = head - streak_dir * (streak_length - p.width) * 0.5;
					sprite_position = streak_center + streak_dir * sprite_along * streak_length * 0.5 + cross(view_basis[2], streak_dir) * sprite_across * p.width * 0.5;
				} else {
					float sprite_cos = cos(p.sprite.x);
					float sprite_sin = sin(p.sprite.x);
					vec2 corner = vec2(sprite_cos * sprite_across - sprite_sin * sprite_along, sprite_sin * sprite_across + sprite_cos * sprite_along);
					vec3 sprite_right = (p.spare & 4u) != 0u ? vec3(1.0, 0.0, 0.0) : view_basis[0];
					vec3 sprite_up = (p.spare & 4u) != 0u ? vec3(0.0, 0.0, 1.0) : view_basis[1];
					sprite_position = head + (sprite_right * corner.x + sprite_up * corner.y) * p.width * 0.5;
				}

				out_position = sprite_position;
				out_radiance = p.radiance;
				out_alpha = system.coverage_scale * p.visibility;
				out_shape = vec3((p.spare & 2u) != 0u ? -sprite_across : sprite_across, sprite_along, (p.spare & 8u) != 0u ? -2.0 : -1.0);
				out_motion = get_particle_screen_motion(sprite_position, sprite_position - p.velocity * particle_draw.dt);
				out_sprite = vec2(abs(p.sprite.y) - 1.0, p.sprite.z);
				out_streak = vec4(0.0);
				gl_Position = particle_draw.projection * particle_draw.view * vec4(sprite_position, 1.0);
				return;
			}

			vec3 tail = head - p.velocity * min(system.streak_time, p.age);
			vec3 to_particle = head - camera;
			float dist = length(to_particle);
			float width = p.width;
			float pixel = dist * 2.0 / (abs(particle_draw.projection[1][1]) * particle_draw.render_size.y);
			float drawn_width = max(width * system.streak_spread, pixel * 1.5);
			vec3 axis = head - tail;
			float path = length(axis);
			vec3 along_dir = path > 1e-6 ? axis / path : normalize(mat3(particle_draw.inv_view)[0]);
			vec3 side = normalize(cross(along_dir, to_particle));
			float core = path / (path + drawn_width);
			float profile_average = core * system.streak_core_mean + (1.0 - core) * system.streak_cap_mean;
			float alpha = width / (path + drawn_width) * (width / drawn_width) * system.coverage_scale * p.visibility;
			int corner = gl_VertexIndex;
			float across = float(corner & 1) * 2.0 - 1.0;
			float along = float(corner >> 1) * 2.0 - 1.0;
			vec3 position = mix(tail, head, along * 0.5 + 0.5) + along_dir * along * drawn_width * 0.5 + side * across * drawn_width * 0.5;
			out_position = position;
			out_radiance = p.radiance;
			out_alpha = alpha / profile_average;
			out_shape = vec3(across, along, core);
			out_motion = get_particle_screen_motion(position, position - p.velocity * particle_draw.dt);
			out_sprite = vec2(system.streak_softness, system.streak_opacity);
			// per particle: a seed, the streak's length in drop widths, how much its tail fades and how much it wobbles
			out_streak = vec4(fract(float(gl_InstanceIndex) * 0.6180339), path / drawn_width, system.streak_fade, system.streak_ripple);
			gl_Position = particle_draw.projection * particle_draw.view * vec4(position, 1.0);
		}
	]]
end

local coverage_glsl = [[
	vec4 get_particle_sprite() {
		int slot = int(in_sprite.x + 0.5);
		vec4 grid_info = particle_draw.sprite_grids[slot];
		vec2 grid = grid_info.xy;
		float frames = grid.x * grid.y;
		vec2 uv = in_shape.xy * 0.5 + 0.5;

		if (grid_info.z > -0.5) {
			float frame = mod(floor(in_sprite.y + 0.5), frames);
			vec4 rect = texelFetch(TEXTURE(int(grid_info.z + 0.5)), ivec2(int(frame), 0), 0);
			uv = mix(rect.xy, rect.zw, uv);
		} else if (frames > 1.5) {
			float frame = mod(floor(in_sprite.y + 0.5), frames);
			uv = (vec2(mod(frame, grid.x), floor(frame / grid.x)) + uv) / grid;
		}

		return texture(TEXTURE(particle_draw.sprite_textures[slot]), uv);
	}

	vec3 get_particle_tint() {
		return in_shape.z < -0.5 ? get_particle_sprite().rgb : vec3(1.0);
	}

	// how much of what is behind a particle it hides: a clear drop passes most of it on, bent, and only adds its own light
	float get_particle_occlusion() {
		return in_shape.z < -0.5 ? 1.0 : in_sprite.y;
	}

	float get_particle_alpha() {
		if (in_shape.z < -0.5) {
			vec4 sprite = get_particle_sprite();
			float sprite_alpha = in_shape.z < -1.5 ? max(sprite.r, max(sprite.g, sprite.b)) : sprite.a;
			return min(in_alpha * sprite_alpha, 1.0);
		}

		float end_distance = max(abs(in_shape.y) - in_shape.z, 0.0) / max(1.0 - in_shape.z, 1e-4);
		float across = in_shape.x;
		float shade = 1.0;

		// a drop smeared over the exposure: brightest at its head where it is now, thinning to the tail, and wobbling
		// along its length as it oscillates; both keep the streak's mean coverage
		if (in_streak.z > 0.0) {
			float t = in_shape.y * 0.5 + 0.5;
			shade *= mix(1.0, 2.0 * t, in_streak.z);
		}

		if (in_streak.w > 0.0) {
			float cycles = in_streak.y / mix(3.0, 7.0, in_streak.x);
			float phase = (in_shape.y * 0.5 + 0.5) * cycles + in_streak.x * 17.0;
			float wobble = sin(phase * 6.2831853) * 0.6 + sin(phase * 2.71 * 6.2831853 + 1.3) * 0.4;
			shade *= 1.0 + in_streak.w * wobble;
			across *= 1.0 - 0.25 * in_streak.w * wobble;
		}

		// a profile raised to the softness fades to the edge instead of ending at a rim (in_sprite.x is free on a capsule)
		return min(in_alpha * shade * pow(max(1.0 - across * across - end_distance * end_distance, 0.0), in_sprite.x), 1.0);
	}
]]
particles.name = "particles"

function particles.IsActive()
	if
		not render3d.IsPassEnabled("particles") or
		not render3d.IsPassEnabled("translucent")
	then
		return false
	end

	for _, def in ipairs(particles.systems) do
		if def.IsActive() and def.pool then return true end
	end

	return false
end

function particles.Draw(pipeline, cmd)
	pipeline:UploadConstants()
	local total = 0

	for _, def in ipairs(particles.systems) do
		if def.IsActive() then total = total + (def.GetCount()) end
	end

	cmd:Draw(4, total, 0, 0)
end

function particles.BuildPasses()
	return {
		{
			Name = "particles_moments",
			DrawInPrerender = false,
			DontCreateFramebuffers = true,
			ColorFormat = {
				{"r32_sfloat", {"b0", "r"}},
				{"r32g32b32a32_sfloat", {"moments", "rgba"}},
			},
			DepthFormat = gbuffer_layout.DEPTH_FORMAT,
			Topology = "triangle_strip",
			Vertex = {
				Outputs = vertex_outputs,
				UniformBuffers = {draw_block},
				Shader = get_vertex_glsl(0),
			},
			Fragment = {
				UniformBuffers = {draw_block},
				Shader = translucent_moments.GLSL .. coverage_glsl .. [[
					void main() {
						float absorbance = -log(max(1.0 - get_particle_alpha() * get_particle_occlusion(), 1e-3));
						float depth = moments_warp_depth(distance(in_position, particle_draw.camera_position), moments_depth_warp(particle_draw.depth_range, particle_draw.depth_limits));
						float depth2 = depth * depth;
						set_b0(absorbance);
						set_moments(vec4(depth, depth2, depth2 * depth, depth2 * depth2) * absorbance);
					}
				]],
			},
			CullMode = "none",
			Blend = true,
			SrcColorBlendFactor = "one",
			DstColorBlendFactor = "one",
			ColorBlendOp = "add",
			SrcAlphaBlendFactor = "one",
			DstAlphaBlendFactor = "one",
			AlphaBlendOp = "add",
			ColorBlend = {attachments = {{}, translucent_moments.ADDITIVE}},
			DepthTest = true,
			DepthWrite = false,
			DepthCompareOp = "greater_or_equal",
		},
		{
			Name = "particles_accumulate",
			DrawInPrerender = false,
			DontCreateFramebuffers = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"color", "rgba"}},
				{"r16g16b16a16_sfloat", {"motion", "rgba"}},
				{"r16g16b16a16_sfloat", {"additive", "rgba"}},
				{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
			},
			DepthFormat = gbuffer_layout.DEPTH_FORMAT,
			Topology = "triangle_strip",
			Vertex = {
				Outputs = vertex_outputs,
				UniformBuffers = {draw_block},
				Shader = get_vertex_glsl(0),
			},
			Fragment = {
				UniformBuffers = {draw_block},
				Shader = post_source.GetPreExposureGLSL("particle_draw") .. translucent_moments.GLSL .. coverage_glsl .. [[
					void main() {
						ivec2 pixel = ivec2(gl_FragCoord.xy);
						float transmittance = moments_transmittance(
							texelFetch(TEXTURE(particle_draw.b0_tex), pixel, 0).r,
							texelFetch(TEXTURE(particle_draw.moments_tex), pixel, 0),
							moments_warp_depth(distance(in_position, particle_draw.camera_position), moments_depth_warp(particle_draw.depth_range, particle_draw.depth_limits))
						);
						float alpha = get_particle_alpha();
						set_color(vec4(min(in_radiance * get_particle_tint() * (alpha * get_pre_exposure()), vec3(65504.0)), alpha * get_particle_occlusion()) * transmittance);
						set_motion(vec4(in_motion, 1.0, 0.0) * transmittance);
						set_additive(vec4(0.0));
						set_modulate(vec4(1.0));
					}
				]],
			},
			CullMode = "none",
			Blend = true,
			SrcColorBlendFactor = "one",
			DstColorBlendFactor = "one",
			ColorBlendOp = "add",
			SrcAlphaBlendFactor = "one",
			DstAlphaBlendFactor = "one",
			AlphaBlendOp = "add",
			ColorBlend = {
				attachments = {
					{},
					translucent_moments.ADDITIVE,
					translucent_moments.ADDITIVE,
					translucent_moments.MULTIPLY,
				},
			},
			DepthTest = true,
			DepthWrite = false,
			DepthCompareOp = "greater_or_equal",
		},
	}
end

function particles.IsPostActive()
	if
		not render3d.IsPassEnabled("particles") or
		not render3d.IsPassEnabled("translucent")
	then
		return false
	end

	for _, def in ipairs(particles.systems) do
		if def.after_aa and def.IsActive() and def.pool then return true end
	end

	return false
end

function particles.BuildPostPasses()
	return {
		{
			Name = "particles_post",
			DrawInPrerender = false,
			DontCreateFramebuffers = true,
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			DepthFormat = gbuffer_layout.DEPTH_FORMAT,
			Topology = "triangle_strip",
			Vertex = {
				Outputs = vertex_outputs,
				UniformBuffers = {draw_block},
				Shader = get_vertex_glsl(1),
			},
			Fragment = {
				UniformBuffers = {draw_block},
				Shader = post_source.GetPreExposureGLSL("particle_draw") .. coverage_glsl .. [[
					void main() {
						float alpha = get_particle_alpha();
						set_color(vec4(min(in_radiance * get_particle_tint() * (alpha * get_pre_exposure()), vec3(65504.0)), alpha * get_particle_occlusion()));
					}
				]],
			},
			CullMode = "none",
			Blend = true,
			SrcColorBlendFactor = "one",
			DstColorBlendFactor = "one",
			ColorBlendOp = "add",
			SrcAlphaBlendFactor = "one",
			DstAlphaBlendFactor = "one",
			AlphaBlendOp = "add",
			DepthTest = true,
			DepthWrite = false,
			DepthCompareOp = "greater_or_equal",
		},
	}
end

function particles.Recompile()
	local path = "goluwa/render3d/vfx/particles_pass.lua"
	import.loaded[path] = nil
	import(path)

	for bundle in pairs(render3d.bundles) do
		render3d.RebuildPipeline(bundle, "particles_simulate")
	end
end

event.AddListener("PreDraw3DTranslucent", "particles", function()
	for _, def in ipairs(particles.systems) do
		if def.IsActive() and particles.IsActive() then
			render3d.ExtendTranslucentDepthRange(def.depth_near * render3d.GetViewScale(), def.depth_far * render3d.GetViewScale())
		end
	end
end)

return particles
