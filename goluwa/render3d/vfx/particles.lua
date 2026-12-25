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
local sky_columns = import("goluwa/render3d/weather/sky_columns.lua")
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
local COLLISION_MODES = {sky = 1, scene_depth = 2, rays = 3, per_particle = 4}
local PARTICLE_BYTES = 96
particles.MAX_SPRITE_TEXTURES = 64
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
			float3 position;
			float age;
			float3 velocity;
			float life;
			float3 radiance;
			float visibility;
			float3 light;
			float width;
			uint3 user;
			uint spare;
			float4 sprite;
		};

		struct ParticleBuffer_t { Particle p[]; }; typealias ParticleBuffer = Ptr<ParticleBuffer_t>;
		struct ParticleBufferRead_t { Particle p[]; }; typealias ParticleBufferRead = Ptr<ParticleBufferRead_t>;

		// a flake is a flat piece that tumbles: sprite.x is how far it has turned and sprite.z a random number that says
		// around what. It smears into a streak as it moves, is drawn after aa and does not fade in
		static const uint PARTICLE_FLAKE = 32u;

		void particle_make_flake(inout Particle p, float seed, float angle) {
			p.spare |= PARTICLE_FLAKE;
			p.sprite = float4(angle, 0.0, seed, p.sprite.w);
		}

		float3 particle_flake_turn(float3 v, float3 axis, float angle) {
			return v * cos(angle) + cross(axis, v) * sin(angle) + axis * dot(axis, v) * (1.0 - cos(angle));
		}

		// its two sides, half as long as it is wide and shorter
		void particle_flake_sides(Particle p, out float3 a, out float3 b) {
			float4 r = frac(p.sprite.z * float4(1.0, 97.13, 463.7, 1237.3));
			float2 z = r.xz * 2.0 - 1.0;
			float2 ring = sqrt(1.0 - z * z);
			float3 axis = float3(ring.x * cos(6.2831853 * r.y), z.x, ring.x * sin(6.2831853 * r.y));
			float3 side = float3(ring.y * cos(6.2831853 * r.w), z.y, ring.y * sin(6.2831853 * r.w));
			float3 other = normalize(cross(side, abs(side.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
			a = particle_flake_turn(side, axis, p.sprite.x) * p.width * 0.5;
			b = particle_flake_turn(other, axis, p.sprite.x) * p.width * 0.5 * lerp(0.35, 1.0, frac(p.sprite.z * 53.9));
		}

		// 1 when it is seen flat on, 0 on its edge
		float particle_flake_facing(Particle p, float3 camera) {
			float3 a;
			float3 b;
			particle_flake_sides(p, a, b);
			return abs(dot(normalize(cross(a, b)), normalize(p.position - camera)));
		}
	]]
end

function particles.GetCollisionGLSL()
	return sky_columns.GetGLSL() .. [[

		static float3 particle_previous;

		// whether pos lies under the topmost surface along the fall (the sky columns), and where the fall through it meets
		// that surface
		bool particle_probe_sky(float3 pos, out float3 surface, out float3 normal) {
			return sky_columns_surface(particle_data.sky_columns, pos, surface, normal) && surface.y > pos.y + 0.05;
		}

		// the share of particles falling with this spread (sideways metres per metre fallen) that reach pos through open
		// sky: the sky columns tested on a disc across the fall, as wide as the drift over the distance pos is below the
		// surface that shelters it plus base_radius, turned by seed
		float particle_sky_open(float3 pos, float spread, float base_radius, float seed) {
			float3 surface;
			float3 normal;

			if (!sky_columns_surface(particle_data.sky_columns, pos, surface, normal)) return 1.0;

			float radius = min(spread * max(surface.y - pos.y, 0.0) + base_radius, 8.0);
			float3 fall = particle_data.precipitation_direction;
			float3 side = normalize(cross(fall, abs(fall.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
			float3 other = cross(fall, side);
			float open = 0.0;

			for (int i = 0; i < 8; i++) {
				float r = sqrt((float(i) + 0.5) / 8.0) * radius;
				float angle = float(i) * 2.3999632 + seed * 6.2831853;
				open += particle_probe_sky(pos + (side * cos(angle) + other * sin(angle)) * r, surface, normal) ? 0.0 : 1.0;
			}

			return open / 8.0;
		}

		float3 particle_world_from_depth(float2 uv, float depth) {
			float4 view_pos = mul(float4(uv * 2.0 - 1.0, depth, 1.0), particle_data.inv_projection);
			return (mul(float4(view_pos.xyz / view_pos.w, 1.0), particle_data.inv_view)).xyz;
		}

		bool particle_trace_scene_depth(float3 a, float3 b, out float3 hit, out float3 normal) {
			float4 clip = mul(float4(b, 1.0), mul(particle_data.view, particle_data.projection));

			if (clip.w <= 0.0) return false;

			float2 uv = clip.xy / clip.w * 0.5 + 0.5;

			if (any((uv < float2(0.0))) || any((uv > float2(1.0)))) return false;

			int2 pixel = clamp(int2(uv * float2(texture_size(TEXTURE(particle_data.depth_tex), 0))), int2(0), texture_size(TEXTURE(particle_data.depth_tex), 0) - 1);
			float depth = gbuffer_depth(pixel);

			if (depth <= 0.0) return false;

			float surface_depth = get_view_depth(uv, depth);
			float before_depth = -(mul(float4(a, 1.0), particle_data.view)).z;

			if (clip.w <= surface_depth || before_depth > surface_depth || clip.w - surface_depth > max(max(0.3, surface_depth * 0.05), distance(a, b) * 1.5)) return false;

			hit = particle_world_from_depth(uv, depth);
			normal = gbuffer_normal(pixel);

			if (dot(normal, a - hit) < 0.0) normal = -normal;

			return true;
		}

		bool particle_trace_rays(float3 a, float3 b, float radius, out float3 hit, out float3 normal) {
			float3 step = b - a;
			float length_of_step = length(step);

			if (particle_data.bvh_ready == 0 || length_of_step < 1e-5) return false;

			scene_trace_hit result;

			if (!scene_trace(a, step / length_of_step, 0.0, length_of_step + radius, result)) return false;

			hit = result.position;
			normal = result.normal;
			return true;
		}

		bool particle_trace(int mode, float3 a, float3 b, float radius, out float3 hit, out float3 normal) {
			if (mode == 1) {
				float3 surface;
				float3 surface_normal;

				// only a step that crossed the surface hits it: one that drifts in under a roof from the side is not on it
				return !particle_probe_sky(a, surface, surface_normal) && particle_probe_sky(b, hit, normal) && distance(b, hit) <= distance(a, b) + 0.05;
			}

			if (mode == 2) return particle_trace_scene_depth(a, b, hit, normal);

			return particle_trace_rays(a, b, radius, hit, normal);
		}

		void particle_stick(inout Particle p, float3 hit, float3 normal) {
			p.position = hit + normal * p.width * 0.5;
			p.velocity = float3(0.0);
		}

		void particle_bounce(inout Particle p, float3 hit, float3 normal, float restitution, float friction) {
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

			void %s_collide(uint index, inout Particle p, float3 previous, float3 hit, float3 normal) {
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

		float3 get_particle_irradiance(float3 P, float3 N) {
			float3 environment = sample_environment_irradiance(particle_data.env_irradiance_tex, N);

			if (!gi_available() || !gi_in_volume(P)) return environment;

			float weight;
			float4 air = gi_sample_irradiance(P, N, N, weight);
			return weight > 0.0 ? medium_probe_ambient(P, air.rgb) : environment;
		}

		float get_particle_forward_fraction(float g) {
			if (abs(g) < 1e-4) return 0.5;

			return (1.0 - g * g) / (2.0 * g) * (1.0 / (1.0 - g) - 1.0 / sqrt(1.0 + g * g));
		}

		float3 get_particle_radiance(float3 P, float3 view_dir, float g) {
			float forward_fraction = get_particle_forward_fraction(g);
			float3 sun_dir = get_current_primary_sun_direction();
			float3 point = get_atmosphere_camera_origin(P);
			// the fluid volumes (smoke, gas) toward the sun, as every light path through the media sees them
			float3 sun = ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR * sample_transmittance_lut(point, sun_dir) * get_ground_fog_sun_transmittance(point, sun_dir) * get_particle_sun_visibility(P, sun_dir) * optical_range_tint(optical_ranges.z, optical_ranges.w, P, sun_dir, 1e4, true, false, false);
			float3 radiance = sun * phase_henyey_greenstein(dot(view_dir, sun_dir), g);
			// the environment and the gi store irradiance over pi, the radiance an even sky of it would have
			radiance += get_particle_irradiance(P, view_dir) * forward_fraction + get_particle_irradiance(P, -view_dir) * (1.0 - forward_fraction);
			return radiance + get_local_light_scattering(view_dir, P, g);
		}

		void main() {
			uint index = thread_id.x;
			uint system_index = thread_id.y;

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
				p = Particle(float3(0.0), 0.0, float3(0.0), 0.0, float3(0.0), 0.0, float3(0.0), 0.0, uint3(generation, 0u, 0u), 0u, float4(0.0));

				switch (system_index) {
					]] .. table.concat(spawns, "\n") .. [[
				}

				if (generation == 1u && system.scheduled == 0) p.age = pcg3d_unorm(uint3(index, system_index, 977u)).x * p.life;
			} else {
				p.age += dt;
				particle_previous = p.position;

				switch (system_index) {
					]] .. table.concat(updates, "\n") .. [[
				}

				float3 hit;
				float3 normal;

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

			if (system.fade_time > 0.0 && (p.spare & PARTICLE_FLAKE) == 0u) visibility *= smoothstep(0.0, system.fade_time, p.age) * smoothstep(0.0, system.fade_time, p.life - p.age);

			if (visibility > 0.0) {
				switch (system_index) {
					]] .. table.concat(visibilities, "\n") .. [[
				}
			}

			p.visibility = visibility;

			if (visibility > 0.0 && system.lit != 0 && (fresh || was_hidden || (index + uint(particle_data.frame)) % ]] .. particles.RELIGHT_INTERVAL .. [[u == 0u)) {
				float3 view_dir = (p.position - particle_data.camera_position) / max(distance_to_camera, 1e-4);
				float g = system.scatter_g;

				switch (system_index) {
					]] .. table.concat(phases, "\n") .. [[
				}

				float3 light = get_particle_radiance(p.position, view_dir, g) * system.albedo.rgb;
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
			Name = "gi_data",
			Block = gi.GetBlockLayout(),
			Write = gi.WriteBlock,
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
		{"post_projection", "mat4"},
		{"output_size", "vec2"},
		{"depth_tex", "int"},
		{"sprite_textures", "int", particles.MAX_SPRITE_TEXTURES},
		{"sprite_grids", "vec4", particles.MAX_SPRITE_TEXTURES},
		pools_and_systems,
	},
	Write = function(self, block)
		block.layer_active = post_source.IsEffectLayerActive() and 1 or 0
		render3d.GetCamera():BuildUnjitteredProjectionMatrix():CopyToFloatPointer(block.post_projection)
		local output_size = render.GetRenderImageSize()
		block.output_size[0] = output_size.x
		block.output_size[1] = output_size.y
		block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())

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
	return "static const int PARTICLE_LAYER = " .. layer .. ";\n" .. particles.GetParticleGLSL() .. [[
		float2 get_particle_screen_motion(float3 world_pos, float3 prev_world_pos) {
			float4 clip = mul(float4(world_pos, 1.0), mul(particle_draw.view, particle_draw.projection));
			float4 prev_clip = mul(float4(prev_world_pos, 1.0), mul(particle_draw.prev_view, particle_draw.prev_projection));

			if (clip.w <= 0.0001 || prev_clip.w <= 0.0001) return float2(0.0);

			return (clip.xy / clip.w - prev_clip.xy / prev_clip.w) * 0.5;
		}

		// the after aa layer is drawn at the output size after the temporal resolve, so its projection carries no jitter
		float4x4 get_particle_projection() {
			return PARTICLE_LAYER == 1 ? particle_draw.post_projection : particle_draw.projection;
		}

		void main() {
			int system_index = 0;

			while (system_index + 1 < particle_draw.system_count && instance_id >= particle_draw.systems[system_index + 1].first) system_index++;

			systems_t system = particle_draw.systems[system_index];
			Particle p = ParticleBufferRead(particle_draw.pools[system_index]).p[instance_id - system.first];

			bool flake = (p.spare & PARTICLE_FLAKE) != 0u;

			if (((system.after_aa != 0 || flake) && particle_draw.layer_active != 0) != (PARTICLE_LAYER == 1)) {
				clip_position = float4(2.0, 2.0, 2.0, 1.0);
				return;
			}

			if (p.visibility <= 0.0) {
				clip_position = float4(2.0, 2.0, 2.0, 1.0);
				return;
			}

			float3 camera = particle_draw.camera_position;
			float3 head = p.position;

			if (flake) {
				float3 to_flake = head - camera;
				float flake_distance = length(to_flake);
				float3 view_right = normalize(cross(to_flake, float3x3(particle_draw.inv_view)[1]));
				float3 view_up = normalize(cross(view_right, to_flake));
				float half_pixel = flake_distance / (abs(particle_draw.projection[1][1]) * (PARTICLE_LAYER == 1 ? particle_draw.output_size.y : particle_draw.render_size.y));
				float3 side_a;
				float3 side_b;
				particle_flake_sides(p, side_a, side_b);
				float2 a = float2(dot(side_a, view_right), dot(side_a, view_up));
				float2 b = float2(dot(side_b, view_right), dot(side_b, view_up));
				float seen_area = abs(a.x * b.y - a.y * b.x);
				float3 travel = p.velocity * min(system.streak_time, p.age);
				float2 smear = float2(dot(travel, view_right), dot(travel, view_up));
				float path = length(smear);
				float smeared = smoothstep(0.25, 1.5, path / max(p.width, 1e-6));

				// the box it sweeps on its way takes over from its own outline
				if (smeared > 0.0) {
					float2 way = smear / path;
					float2 over = float2(-way.y, way.x);
					float reach = abs(dot(a, way)) + abs(dot(b, way)) + path * 0.5;
					float across = abs(dot(a, over)) + abs(dot(b, over));

					if (abs(dot(b, way)) > abs(dot(a, way))) {
						float2 swapped = a;
						a = b;
						b = swapped;
					}

					if (dot(a, way) < 0.0) a = -a;

					if (dot(b, over) < 0.0) b = -b;

					a = lerp(a, way * reach, smeared);
					b = lerp(b, over * across, smeared);
				}

				if (dot(b, b) > dot(a, a)) {
					float2 swapped = a;
					a = b;
					b = swapped;
				}

				// never thinner than what the raster can catch, and dimmer by as much
				float least = half_pixel * 1.5;
				float longest = length(a);
				float2 along = longest > 1e-7 ? a / longest : float2(1.0, 0.0);
				float2 thin = float2(-along.y, along.x);
				float slant = dot(b, along);
				float thickness = abs(dot(b, thin));
				a = along * max(longest, least);
				b = along * slant + thin * max(thickness, least);
				float drawn_area = max(longest, least) * max(thickness, least);
				float2 corner_sign = float2(float(vertex_id & 1), float(vertex_id >> 1)) * 2.0 - 1.0;
				float2 offset = a * corner_sign.x + b * corner_sign.y - smear * 0.5 * smeared;
				float3 flake_position = head + view_right * offset.x + view_up * offset.y;
				out_position = flake_position;
				out_radiance = p.radiance;
				out_alpha = min(seen_area / drawn_area, 1.0) * system.coverage_scale * p.visibility;
				out_shape = float3(corner_sign, 2.0);
				out_motion = float2(0.0);
				out_sprite = float2(1.0, 1.0);
				out_streak = float4(0.0);
				clip_position = mul(float4(flake_position, 1.0), mul(particle_draw.view, get_particle_projection()));
				return;
			}

			if (abs(p.sprite.y) > 0.5) {
				float sprite_across = float(vertex_id & 1) * 2.0 - 1.0;
				float sprite_along = float(vertex_id >> 1) * 2.0 - 1.0;
				float3x3 view_basis = float3x3(particle_draw.inv_view);
				float3 sprite_position;

				if (p.sprite.y < 0.0) {
					float3 in_view_plane = p.velocity - view_basis[2] * dot(p.velocity, view_basis[2]);
					float flat_speed = length(in_view_plane);
					float3 streak_dir = flat_speed > 1e-4 ? in_view_plane / flat_speed : view_basis[1];
					// a streak is as long as it moves in sprite.x seconds, or sprite.x meters along the way it moves
					float streak_reach = (p.spare & 16u) != 0u ? p.sprite.x * flat_speed / max(length(p.velocity), 1e-4) : flat_speed * p.sprite.x;
					float streak_length = p.width + streak_reach;
					// one that is as long as it moves trails behind the particle, one with a length of its own reaches ahead of it
					float3 streak_center = head + streak_dir * (streak_length - p.width) * ((p.spare & 16u) != 0u ? 0.5 : -0.5);
					sprite_position = streak_center + streak_dir * sprite_along * streak_length * 0.5 + cross(view_basis[2], streak_dir) * sprite_across * p.width * 0.5;
				} else {
					float sprite_cos = cos(p.sprite.x);
					float sprite_sin = sin(p.sprite.x);
					float2 corner = float2(sprite_cos * sprite_across - sprite_sin * sprite_along, sprite_sin * sprite_across + sprite_cos * sprite_along);
					float3 sprite_right = (p.spare & 4u) != 0u ? float3(1.0, 0.0, 0.0) : view_basis[0];
					float3 sprite_up = (p.spare & 4u) != 0u ? float3(0.0, 0.0, 1.0) : view_basis[1];
					sprite_position = head + (sprite_right * corner.x + sprite_up * corner.y) * p.width * 0.5;
				}

				out_position = sprite_position;
				out_radiance = p.radiance;
				out_alpha = system.coverage_scale * p.visibility;
				out_shape = float3((p.spare & 2u) != 0u ? -sprite_across : sprite_across, sprite_along, (p.spare & 8u) != 0u ? -2.0 : -1.0);
				// a streak as long as it moves is its own motion blur: blurring it again smears it into a flat patch
				float moved = p.sprite.y < 0.0 && (p.spare & 16u) == 0u ? 0.0 : particle_draw.dt;
				out_motion = get_particle_screen_motion(sprite_position, sprite_position - p.velocity * moved);
				out_sprite = float2(abs(p.sprite.y) - 1.0, p.sprite.z);
				out_streak = float4(0.0);
				clip_position = mul(float4(sprite_position, 1.0), mul(particle_draw.view, get_particle_projection()));
				return;
			}

			float3 tail = head - p.velocity * min(system.streak_time, p.age);
			float3 to_particle = head - camera;
			float dist = length(to_particle);
			float width = p.width;
			float pixel = dist * 2.0 / (abs(particle_draw.projection[1][1]) * (PARTICLE_LAYER == 1 ? particle_draw.output_size.y : particle_draw.render_size.y));
			float drawn_width = max(width * system.streak_spread, pixel * 1.5);
			float3 axis = head - tail;
			float path = length(axis);
			float3 along_dir = path > 1e-6 ? axis / path : normalize(float3x3(particle_draw.inv_view)[0]);
			float3 side = normalize(cross(along_dir, to_particle));
			float core = path / (path + drawn_width);
			float profile_average = core * system.streak_core_mean + (1.0 - core) * system.streak_cap_mean;
			float alpha = width / (path + drawn_width) * (width / drawn_width) * system.coverage_scale * p.visibility;
			int corner = vertex_id;
			float across = float(corner & 1) * 2.0 - 1.0;
			float along = float(corner >> 1) * 2.0 - 1.0;
			float3 position = lerp(tail, head, along * 0.5 + 0.5) + along_dir * along * drawn_width * 0.5 + side * across * drawn_width * 0.5;
			out_position = position;
			out_radiance = p.radiance;
			out_alpha = alpha / profile_average;
			out_shape = float3(across, along, core);
			out_motion = get_particle_screen_motion(position, position - p.velocity * particle_draw.dt);
			out_sprite = float2(system.streak_softness, system.streak_opacity);
			// per particle: a seed, the streak's length in drop widths, how much its tail fades and how much it wobbles
			out_streak = float4(frac(float(instance_id) * 0.6180339), path / drawn_width, system.streak_fade, system.streak_ripple);
			clip_position = mul(float4(position, 1.0), mul(particle_draw.view, get_particle_projection()));
		}
	]]
end

local coverage_glsl = [[
	float4 get_particle_sprite() {
		int slot = int(in_sprite.x + 0.5);
		float4 grid_info = particle_draw.sprite_grids[slot];
		float2 grid = grid_info.xy;
		float frames = grid.x * grid.y;
		float2 uv = in_shape.xy * 0.5 + 0.5;

		if (grid_info.z > -0.5) {
			float frame = floored_mod(floor(in_sprite.y + 0.5), frames);
			float4 rect = fetch_texel(TEXTURE(int(grid_info.z + 0.5)), int2(int(frame), 0), 0);
			uv = lerp(rect.xy, rect.zw, uv);
		} else if (frames > 1.5) {
			float frame = floored_mod(floor(in_sprite.y + 0.5), frames);
			uv = (float2(floored_mod(frame, grid.x), floor(frame / grid.x)) + uv) / grid;
		}

		return sample_texture(TEXTURE(particle_draw.sprite_textures[slot]), uv);
	}

	float3 get_particle_tint() {
		return in_shape.z < -0.5 ? get_particle_sprite().rgb : float3(1.0);
	}

	// how much of what is behind a particle it hides: a clear drop passes most of it on, bent, and only adds its own light
	float get_particle_occlusion() {
		return in_shape.z < -0.5 ? 1.0 : in_sprite.y;
	}

	float get_particle_alpha() {
		if (in_shape.z < -0.5) {
			float4 sprite = get_particle_sprite();
			float sprite_alpha = in_shape.z < -1.5 ? max(sprite.r, max(sprite.g, sprite.b)) : sprite.a;
			return min(in_alpha * sprite_alpha, 1.0);
		}

		// a flake: flat, with an edge a pixel wide that takes no light from it
		if (in_shape.z > 1.5) {
			float2 step_size = max(fwidth(in_shape.xy), float2(1e-5));
			float2 edge = saturate((1.0 - abs(in_shape.xy)) / step_size);
			float2 mean = lerp(1.0 - step_size * 0.5, 0.5 / step_size, step(1.0, step_size));
			return min(in_alpha * edge.x * edge.y / (mean.x * mean.y), 1.0);
		}

		float end_distance = max(abs(in_shape.y) - in_shape.z, 0.0) / max(1.0 - in_shape.z, 1e-4);
		float across = in_shape.x;
		float shade = 1.0;

		// a drop smeared over the exposure: brightest at its head where it is now, thinning to the tail, and wobbling
		// along its length as it oscillates; both keep the streak's mean coverage
		if (in_streak.z > 0.0) {
			float t = in_shape.y * 0.5 + 0.5;
			shade *= lerp(1.0, 2.0 * t, in_streak.z);
		}

		if (in_streak.w > 0.0) {
			float cycles = in_streak.y / lerp(3.0, 7.0, in_streak.x);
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
						set_moments(float4(depth, depth2, depth2 * depth, depth2 * depth2) * absorbance);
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
						int2 pixel = int2(frag_position.xy);
						float transmittance = moments_transmittance(
							fetch_texel(TEXTURE(particle_draw.b0_tex), pixel, 0).r,
							fetch_texel(TEXTURE(particle_draw.moments_tex), pixel, 0),
							moments_warp_depth(distance(in_position, particle_draw.camera_position), moments_depth_warp(particle_draw.depth_range, particle_draw.depth_limits))
						);
						float alpha = get_particle_alpha();
						set_color(float4(min(in_radiance * get_particle_tint() * (alpha * get_pre_exposure()), float3(65504.0)), alpha * get_particle_occlusion()) * transmittance);
						set_motion(float4(in_motion, 1.0, 0.0) * transmittance);
						set_additive(float4(0.0));
						set_modulate(float4(1.0));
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
		if
			def.pool and
			(
				def.after_aa or
				def.HasAfterAA and
				def.HasAfterAA()
			)
			and
			def.IsActive()
		then
			return true
		end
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
						// the scene depth is at the render size, so the layer at the output size tests against it here
						float scene_depth = fetch_texel(TEXTURE(particle_draw.depth_tex), int2(frag_position.xy / particle_draw.output_size * float2(texture_size(TEXTURE(particle_draw.depth_tex), 0))), 0).r;

						if (frag_position.z < scene_depth) discard;

						float alpha = get_particle_alpha();
						set_color(float4(min(in_radiance * get_particle_tint() * (alpha * get_pre_exposure()), float3(65504.0)), alpha * get_particle_occlusion()));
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
			DepthTest = false,
			DepthWrite = false,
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
