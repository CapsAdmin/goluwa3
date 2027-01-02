local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local Texture = import("goluwa/render/texture.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec4 = import("goluwa/structs/vec4.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
local froxel_media_light = import("goluwa/render3d/media/froxel_media_light.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local froxel_lights = {}
local BINDING_SCENE = 8
local BINDING_EMITTERS = 13
local SCENE_BINDINGS = {scene = BINDING_SCENE, hit = 30, materials = 11, light_grid = 12}
pvars.StartGroup("Environment", "Fog", {store = false, prefix = "fog_"})
froxel_lights.enabled = pvars.Setup2{
	key = "fog_lights",
	default = true,
	help = "local lights and emitters light the fog in the froxel grid with ray traced shadows instead of by the froxels' own light loops: every local light exactly in each froxel and frame, the emitters by ReSTIR (an emitter and a point on it per froxel, reused over frames). needs ray queries",
}
froxel_lights.divisor = pvars.Setup2{
	key = "fog_lights_divisor",
	default = 2,
	integer = true,
	help = "froxel columns per reservoir across and down: 1 keeps a reservoir in every froxel (four times the cost and memory of 2)",
	callback = function(value)
		assert(value > 0, "fog_lights_divisor must be more than 0")
	end,
}
froxel_lights.history = pvars.Setup2{
	key = "fog_lights_history",
	default = 1,
	help = "most frames a froxel reservoir's history counts for against a fresh one: a long history keeps neighbouring froxels' samples correlated for many frames, which the averaging cannot hide and shows as slow boiling",
	callback = function(value)
		assert(
			value > 0 and value <= 15,
			"fog_lights_history must be more than 0 and at most 15, the reservoir keeps it in 4 bits"
		)
	end,
}
froxel_lights.accumulate = pvars.Setup2{
	key = "fog_lights_accumulate",
	default = 128,
	help = "most frames a froxel's emitter light is averaged over in world space, shortened where its light changed (a moving or turning light); local lights are exact each frame and not averaged",
	callback = function(value)
		assert(value >= 1, "fog_lights_accumulate must be at least 1")
	end,
}
froxel_lights.response = pvars.Setup2{
	key = "fog_lights_response",
	default = 10,
	help = "how strongly a froxel's averaged light forgets where last frame's sample changed: the new light weighs this many times the change. low leaves a trail behind a moving light (an average that takes in only the change lags a light that changes the same every frame by about its whole value), high lets the noise of the change itself cut the average short and the fog boils",
	callback = function(value)
		assert(value > 0, "fog_lights_response must be more than 0")
	end,
}
froxel_lights.filter = pvars.Setup2{
	key = "fog_lights_filter",
	default = 8,
	integer = true,
	help = "steps each way a froxel's light is filtered along the line to its light: a shaft's edge and a spot's cone run along that line and do not blur, and each step's light is carried to the froxel by the exact unshadowed light of that light at both points (its falloff, cone, phase and the medium), so only how much gets through is averaged. 0 turns the filter off",
}
froxel_lights.halo = pvars.Setup2{
	key = "fog_lights_halo",
	default = true,
	help = "the froxel lights' light that scattered forward on its way to the camera reaches it from near where it came from: a glow around lights in dense fog, spread over the screen by the fog's phase. with fog_lights_multiple_scattering spread it holds only the turns the spread volume's cells are too coarse for; made for spread or off, the octaves were fitted with part of it in them",
}
froxel_lights.spread_size = pvars.Setup2{
	key = "fog_lights_spread_size",
	default = 64,
	integer = true,
	help = "cells a side of the world space volume around the camera the spread multiple scattering lives in",
	callback = function(value)
		assert(value > 1, "fog_lights_spread_size must be more than 1")
	end,
}
froxel_lights.spread_extent = pvars.Setup2{
	key = "fog_lights_spread_extent",
	default = 192,
	help = "meters a side of the world space volume around the camera the spread multiple scattering lives in: scattered light from fog beyond it is not gathered",
	callback = function(value)
		assert(value > 0, "fog_lights_spread_extent must be more than 0")
	end,
}
froxel_lights.spread_shells = pvars.Setup2{
	key = "fog_lights_spread_shells",
	default = 7,
	integer = true,
	help = "shells around a froxel the spread multiple scattering gathers from, each twice as far as the last: how far scattered light carries",
	callback = function(value)
		assert(value > 0, "fog_lights_spread_shells must be more than 0")
	end,
}
froxel_lights.spread_directions = pvars.Setup2{
	key = "fog_lights_spread_directions",
	default = 4,
	integer = true,
	help = "directions per shell the spread multiple scattering samples per froxel and frame, turned at random every frame and averaged over frames: fewer is cheaper and noisier",
	callback = function(value)
		assert(value > 0, "fog_lights_spread_directions must be more than 0")
	end,
}
froxel_lights.emitter_candidates = pvars.Setup2{
	key = "fog_lights_emitter_candidates",
	default = 4,
	integer = true,
	help = "fresh emitter candidates a froxel draws per frame",
	callback = function(value)
		assert(value > 0, "fog_lights_emitter_candidates must be more than 0")
	end,
}
froxel_lights.emitter_clusters = pvars.Setup2{
	key = "fog_lights_emitter_clusters",
	default = true,
	help = "a froxel takes a group of emitters that is small seen from it (the letters of a sign, the bulbs of a string) as one source with their summed light, instead of one emitter of them at random: far less noise from many small emitters, a little less exact where they are not flat or not all facing one way",
}
froxel_lights.emitters_visibility = pvars.Setup2{
	key = "fog_lights_emitters_visibility",
	default = 2000,
	help = "the fog samples emitters only in air that is no clearer than this many meters of visibility (the ground fog's or the haze's, whichever is less): in clearer air their light in it does not show",
}
froxel_lights.multiple_scattering = pvars.Setup2{
	key = "fog_lights_multiple_scattering",
	default = "spread",
	enums = {"off", "octaves", "spread"},
	help = "how local lights and emitters light the ground fog by light that scattered more than once. octaves: weaker isotropic copies of the single scattering with less extinction along the path to the light and the camera, fitted to the path traced reference (no glow inside shadow, no halo spread between pixels). spread: a world space volume of scattered light around the camera and where it flows, gathered from the fog around each cell each frame by the fog's phase, one more scattering per frame (glow reaches into shadow and around the light, also from fog out of view; follows changes over a few frames)",
}
pvars.EndGroup()
local state = {}
local ATLAS_COLUMNS = froxel_media_light.COLUMNS

-- the emitters the froxel lights sample: none in clear air, where the air cache holds their light for every medium
function froxel_lights.GetEmitterCount()
	-- air this clear shows nothing of the emitters' light in it, and sampling them per froxel costs the same as in fog
	if
		math.min(atmosphere.GetAerosolVisibility(), atmosphere.GetGroundFogVisibility()) > froxel_lights.emitters_visibility:Get()
	then
		return 0
	end

	return scene_emitters.GetActiveCount()
end

function froxel_lights.IsSupported()
	return render.GetDevice().ray_query_supported
end

function froxel_lights.IsActive()
	return froxel_lights.enabled:Get() and froxel_lights.IsSupported()
end

function froxel_lights.HasHalo()
	return froxel_lights.IsActive() and froxel_lights.halo:Get()
end

local froxels = froxel_fog.froxels

function froxel_lights.EnsureResources()
	froxel_fog.EnsureResources()
	local divisor = froxel_lights.divisor:Get()

	if state.generation == froxels.generation and state.divisor == divisor then
		return state
	end

	local width = math.ceil(froxels.width / divisor)
	local height = math.ceil(froxels.height / divisor)

	for _, info in ipairs{
		{"reservoir1", "r32g32b32a32_uint", "nearest"},
		{"reservoir2", "r32g32b32a32_uint", "nearest"},
		{"emitter_light1", "r16g16b16a16_sfloat", "linear"},
		{"emitter_light2", "r16g16b16a16_sfloat", "linear"},
		{"light", "r16g16b16a16_sfloat", "linear"},
		{"local_light", "r16g16b16a16_sfloat", "nearest"},
		{"incident1", "r16g16b16a16_sfloat", "nearest"},
		{"incident2", "r16g16b16a16_sfloat", "nearest"},
		{"direction1", "r16g16b16a16_sfloat", "nearest"},
		{"direction2", "r16g16b16a16_sfloat", "nearest"},
		{"local_incident", "r16g16b16a16_sfloat", "nearest"},
		{"local_direction", "r16g16b16a16_sfloat", "nearest"},
		{"totals1", "r32g32_sfloat", "nearest"},
		{"totals2", "r32g32_sfloat", "nearest"},
	} do
		if state[info[1]] then state[info[1]]:Remove() end

		state[info[1]] = Texture.New{
			width = width,
			height = height,
			format = info[2],
			image = {
				image_type = "3d",
				depth = froxel_fog.SLICES,
				usage = {"storage", "sampled"},
			},
			view = {view_type = "3d"},
			sampler = {
				min_filter = info[3],
				mag_filter = info[3],
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
				wrap_r = "clamp_to_edge",
			},
		}
		state[info[1]]:SetDebugName("froxel lights " .. info[1])
	end

	for _, info in ipairs{
		{"visibility", "r16g16_sfloat"},
		{"incident_atlas", "r16g16b16a16_sfloat"},
		{"local_atlas", "r16g16b16a16_sfloat"},
		{"direction_atlas", "r16g16b16a16_sfloat"},
	} do
		if state[info[1]] then state[info[1]]:Remove() end

		state[info[1]] = Texture.New{
			width = width * ATLAS_COLUMNS,
			height = height * math.ceil(froxel_fog.SLICES / ATLAS_COLUMNS),
			format = info[2],
			image = {usage = {"storage", "sampled"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		state[info[1]]:SetDebugName("froxel lights " .. info[1])
	end

	state.sampler = render.CreateSampler(state.emitter_light1:GetSamplerConfig())
	state.generation = froxels.generation
	state.divisor = divisor
	state.frames = 0
	return state
end

-- light accumulated over frames, the frames it holds in alpha
function froxel_lights.GetHistoryDescriptor(key, previous)
	froxel_lights.EnsureResources()
	local index = system.GetFrameNumber() % 2 + 1

	if previous then index = 3 - index end

	return {state[key .. index]:GetView(), state.sampler}
end

-- the light the froxel fog adds, filtered along the line to each froxel's light, premultiplied by the frames it holds
function froxel_lights.GetLightDescriptor()
	froxel_lights.EnsureResources()
	return {state.light:GetView(), state.sampler}
end

local function current_index()
	return system.GetFrameNumber() % 2 + 1
end

local function previous_index()
	return 3 - current_index()
end

-- the froxel points without the TAA jitter, this frame's and last frame's: the engine's previous projection carries this frame's jitter (for motion vectors), so last frame's jittered point cannot be rebuilt from it, and a point at a shadow edge would flip and read as a change. last frame's inverse view is the one written then, not inverted on the gpu: a still camera has to rebuild last frame's points to the bit, or the light compared there differs by rounding and reads as a change
local write_unjittered_projections

do
	local frame_written = -1
	local current = Matrix44()
	local previous = Matrix44()
	local current_inv_view = Matrix44()
	local previous_inv_view = Matrix44()

	function write_unjittered_projections(block)
		local frame = system.GetFrameNumber()

		if frame_written ~= frame then
			previous, current = current, previous
			previous_inv_view, current_inv_view = current_inv_view, previous_inv_view
			render3d.GetCamera():BuildUnjitteredProjectionMatrix():GetInverse(current)
			render3d.GetCamera():BuildViewMatrix():GetInverse(current_inv_view)

			if frame_written == -1 or render3d.IsCameraCut() then
				render3d.GetCamera():BuildUnjitteredProjectionMatrix():GetInverse(previous)
				render3d.GetCamera():BuildViewMatrix():GetInverse(previous_inv_view)
			end

			frame_written = frame
		end

		current:CopyToFloatPointer(block.unjittered_inv_projection)
		previous:CopyToFloatPointer(block.prev_unjittered_inv_projection)
		previous_inv_view:CopyToFloatPointer(block.prev_inv_view)
	end
end

-- the world space volume of multiply scattered light around the camera, snapped to its cells so it does not swim
local spread = {}

local function update_spread_grid()
	local size = froxel_lights.spread_size:Get()
	local extent = froxel_lights.spread_extent:Get()
	local cell = extent / size

	if spread.size ~= size then
		for _, key in ipairs{
			"field1",
			"field2",
			"single1",
			"single2",
			"toward1",
			"toward2",
			"single_toward1",
			"single_toward2",
			"walls_pos1",
			"walls_pos2",
			"walls_neg1",
			"walls_neg2",
		} do
			if spread[key] then spread[key]:Remove() end

			spread[key] = Texture.New{
				width = size * size,
				height = size,
				format = "r16g16b16a16_sfloat",
				image = {usage = {"storage", "sampled"}},
				sampler = {
					min_filter = "linear",
					mag_filter = "linear",
					wrap_s = "clamp_to_edge",
					wrap_t = "clamp_to_edge",
				},
			}
			spread[key]:SetDebugName("froxel lights spread " .. key)
		end

		-- whether any cell held light, a word for each of the two textures
		spread.lit = spread.lit or
			render.CreateBuffer{
				byte_size = 8,
				buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
				memory_property = {"device_local"},
				label = "froxel lights spread lit",
			}
		spread.size = size
		spread.frames = 0
		spread.grid = nil
	end

	local camera = render3d.GetCamera():GetPosition()
	spread.prev_grid = spread.grid
	spread.grid = Vec4(
		math.floor(camera.x / cell + 0.5) * cell - extent / 2,
		math.floor(camera.y / cell + 0.5) * cell - extent / 2,
		math.floor(camera.z / cell + 0.5) * cell - extent / 2,
		cell
	)

	if not spread.prev_grid or spread.prev_grid.w ~= cell then
		spread.prev_grid = spread.grid
	end
end

local function uniform(get_emitter_count)
	return {
		Name = "froxel_lights_data",
		Block = {
			render3d.camera_block,
			render3d.prev_camera_block,
			post_source.pre_exposure_block,
			{"frame", "int"},
			{"emitter_count", "int"},
			{"emitter_candidates", "int"},
			{"emitter_clusters", "int"},
			{"multiple_scattering", "int"},
			{"froxel_size", "vec2"},
			{"history_valid", "int"},
			{"history", "float"},
			{"divisor", "float"},
			{"accumulate", "float"},
			{"response", "float"},
			{"filter_steps", "int"},
			{"spread_shells", "int"},
			{"spread_directions", "int"},
			{"spread_size", "int"},
			{"spread_history", "int"},
			{"spread_lit", "uint64_t"},
			{"spread_lit_index", "int"},
			{"spread_grid", "vec4"},
			{"spread_prev_grid", "vec4"},
			{"unjittered_inv_projection", "mat4"},
			{"prev_unjittered_inv_projection", "mat4"},
			{"prev_inv_view", "mat4"},
			scene_hits.block,
			atmosphere.GetBlockLayout(),
			{"primary_sun_illuminance", "float"},
			{"env_tex", "int"},
		},
		Write = function(self, block)
			block.frame = system.GetFrameNumber() % 65536
			block.emitter_count = get_emitter_count()
			block.emitter_candidates = froxel_lights.emitter_candidates:Get()
			block.emitter_clusters = froxel_lights.emitter_clusters:Get() and 1 or 0
			block.multiple_scattering = froxel_lights.multiple_scattering:Get() == "octaves" and 1 or 0
			block.froxel_size[0] = froxels.width
			block.froxel_size[1] = froxels.height
			block.history = froxel_lights.history:Get()
			block.divisor = state.divisor or froxel_lights.divisor:Get()
			block.accumulate = froxel_lights.accumulate:Get()
			block.response = froxel_lights.response:Get()
			block.filter_steps = froxel_lights.filter:Get()
			block.spread_shells = froxel_lights.spread_shells:Get()
			block.spread_directions = froxel_lights.spread_directions:Get()
			block.spread_size = spread.size or 1
			-- the volumes alternate between two textures, valid once both were written
			block.spread_history = (spread.frames or 0) >= 2 and render3d.ShouldUseLastFrameHistory() and 1 or 0
			block.spread_lit = spread.lit and spread.lit:GetDeviceAddress() or 0
			block.spread_lit_index = system.GetFrameNumber() % 2
			local grid = spread.grid or Vec4(0, 0, 0, 1)
			local prev = spread.prev_grid or grid
			block.spread_grid[0], block.spread_grid[1], block.spread_grid[2], block.spread_grid[3] = grid.x, grid.y, grid.z, grid.w
			block.spread_prev_grid[0], block.spread_prev_grid[1], block.spread_prev_grid[2], block.spread_prev_grid[3] = prev.x, prev.y, prev.z, prev.w
			write_unjittered_projections(block)
			-- history alternates between two textures, so it is valid once both were written: the other one is uninitialized memory before that, and a NaN there never leaves the history
			block.history_valid = (state.frames or 0) >= 2 and render3d.ShouldUseLastFrameHistory() and 1 or 0
			local lights = render3d.GetLights()
			atmosphere.WriteBlock(
				self,
				block,
				render3d.GetCamera():GetPosition(),
				directional_shadows.GetPrimarySunDirection(lights)
			)
			block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
			block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
			return block
		end,
	}
end

local function pre_draw(self, cmd, frame, desc)
	froxel_lights.EnsureResources()
	scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
	local emitters = scene_emitters.BuildActive(cmd)
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
	froxel_fog.BindVolume(self, desc)
end

local function descriptor_sets()
	local sets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute")
	sets[#sets + 1] = {
		type = "combined_image_sampler",
		binding_index = 0,
		set_index = 2,
		args = froxel_fog.GetVolumeDescriptor,
	}
	return sets
end

local DECLARATIONS = scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS) .. [[
	[vk::binding(0, 2)] Sampler3D froxel_volume;
]]
local COMMON_GLSL = glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. glsl_common.GetPhaseGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ibl.GetEnvironmentGLSLCode() .. "#define SCENE_HIT_SKY_RAYS 1\n#define SCENE_HIT_EMISSION false\n" .. string.format("#define SCENE_HIT_MASK 0x%02X\n", scene_instances.MASK_SURFACES) .. post_source.GetPreExposureGLSL("froxel_lights_data") .. atmosphere.GetGLSLDefines("froxel_lights_data", "froxel_lights_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("froxel_lights_data") .. ray_materials.GetShadowRayGLSL() .. scene_emitters.GetGLSL() .. froxel_fog.GetSliceGLSL("froxel_lights_data") .. froxel_fog.GetViewDirGLSL("froxel_lights_data") .. froxel_fog.GetGLSL("froxel_lights_data") .. [[
	#define FROXEL_LIGHTS_EMITTER 0x80000000u
	#define FROXEL_LIGHTS_CLUSTER 0x40000000u
	#define FROXEL_LIGHTS_EMPTY 0xFFFFFFFFu
	#define FROXEL_LIGHTS_EMITTER_RADIUS 0.05

	struct fog_sample {
		float t;
		uint code;
		float2 uv;
	};

	static uint fog_rng;

	float fog_random() {
		fog_rng = fog_rng * 747796405u + 2891336453u;
		uint w = ((fog_rng >> ((fog_rng >> 28u) + 4u)) ^ fog_rng) * 277803737u;
		return float((w >> 22u) ^ w) * (1.0 / 4294967296.0);
	}

	void fog_media(float3 x, out float3 fog_s, out float3 mie_s, out float3 rayleigh_s, out float3 air_extinction) {
		float3 point = get_atmosphere_camera_origin(x);
		float per_meter = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER;
		float density_m = mie_density(point);
		float density_r = rayleigh_density(point);
		fog_s = get_ground_fog_lit_scatter(point, float3(per_meter));
		mie_s = MIE_BETA * density_m * per_meter;
		rayleigh_s = RAYLEIGH_BETA * density_r * per_meter;
		air_extinction = (MIE_BETA_EXT * density_m + RAYLEIGH_BETA * density_r) * per_meter;
	}

	float3 fog_phase(float mu, float3 fog_s, float3 mie_s, float3 rayleigh_s) {
		return fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + mie_s * mie_phase(mu) + rayleigh_s * phase_rayleigh(mu);
	}

	// from this frame's camera, whichever ray the point lies on: history pixels are evaluated on last frame's rays
	float fog_camera_transmittance(float3 x) {
		float4 clip = mul(float4(x, 1.0), mul(froxel_lights_data.view, froxel_lights_data.projection));

		if (!(clip.w > 0.0)) return 1.0;

		float3 transmittance;
		get_volumetric_fog(clamp(clip.xy / clip.w * 0.5 + 0.5, float2(0.0), float2(1.0)), distance(x, froxel_lights_data.camera_position.xyz), transmittance);
		// a point behind what this view sees reads froxels marked unknown (-1): a negative target turns the MIS weights into gains and a sample's weight grows without bound as it spreads
		return clamp(dot(transmittance, float3(1.0 / 3.0)), 0.0, 1.0);
	}

	// light arriving at x from the sample's light, before the medium, the phase and visibility; shadow_target is where a shadow ray goes
	bool fog_light(fog_sample s, float3 x, out float3 radiance, out float3 L, out float dist, out float3 shadow_target) {
		radiance = float3(0.0);
		L = float3(0.0, 1.0, 0.0);
		dist = 0.0;
		shadow_target = x;

		if (s.code == FROXEL_LIGHTS_EMPTY) return false;

		if ((s.code & FROXEL_LIGHTS_CLUSTER) != 0u) {
			radiance = emitter_node_light(s.code & ~(FROXEL_LIGHTS_EMITTER | FROXEL_LIGHTS_CLUSTER), s.uv, x, FROXEL_LIGHTS_EMITTER_RADIUS, L, dist, shadow_target);
			return dot(radiance, radiance) > 0.0;
		}

		if ((s.code & FROXEL_LIGHTS_EMITTER) != 0u) {
			int e = int(s.code & ~FROXEL_LIGHTS_EMITTER);

			if (e >= froxel_lights_data.emitter_count) return false;

			uint instance = emitter_instance(e);
			uint triangle_id = emitter_triangle(e);
			scene_triangle tri = scene_hit_tri(instance, triangle_id & ~EMITTER_DOUBLE_SIDED);
			float3 point = emitter_point(tri, s.uv);
			float3 to_point = point - x;
			float dist2 = dot(to_point, to_point);
			dist = sqrt(dist2);
			L = to_point / max(dist, 1e-6);
			float facing = dot(tri.normal, L);

			if ((triangle_id & EMITTER_DOUBLE_SIDED) != 0u) facing = abs(facing);

			if (facing <= 0.0) return false;

			ray_material material = ray_materials[tri.material];
			radiance = ray_hit_emission(tri, ray_material_albedo(material, point), point, instance, triangle_id & ~EMITTER_DOUBLE_SIDED, L) * facing / max(dist2, FROXEL_LIGHTS_EMITTER_RADIUS * FROXEL_LIGHTS_EMITTER_RADIUS);
			shadow_target = point;
			return true;
		}

		if (int(s.code) >= froxel_lights_data.light_count) return false;

		lights_t light = scene_light(froxel_lights_data.lights, int(s.code));

		if (get_light_type(light) == 0) return false;

		float attenuation;

		if (!get_light_vector_and_attenuation(light, x, L, attenuation) || attenuation <= 0.0) return false;

		float core_falloff = get_light_falloff(light, length(light.position.xyz - x));
		attenuation *= core_falloff / max(core_falloff + light.falloff.w * light.falloff.w, 0.0001);
		radiance = light.color.rgb * light.color.a * attenuation;
		dist = dot(light.position.xyz - x, L);
		// a point on the side of the source sphere that faces x: a point on its far side lies inside whatever the light is mounted in
		float3 toward = -L;
		float3 T = normalize(cross(abs(toward.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0), toward));
		float3 B = cross(toward, T);
		float r = sqrt(s.uv.x);
		float phi = 6.28318530718 * s.uv.y;
		shadow_target = light.position.xyz + (T * (r * cos(phi)) + B * (r * sin(phi)) + toward * sqrt(max(1.0 - r * r, 0.0))) * light.direction.w;
		return true;
	}

	static const int FROXEL_LIGHTS_OCTAVES = 3;
	static const float FROXEL_LIGHTS_OCTAVE_SCATTER = 0.43;
	static const float FROXEL_LIGHTS_OCTAVE_EXTINCTION = 0.579;
	static const float FROXEL_LIGHTS_OCTAVE_THICKNESS = 0.936;

	// fixed steps, not jittered: the reuse weights need a sample's target to be the same each time it is evaluated
	float3 fog_layer_depth(float3 x, float3 L, float dist) {
		const int STEPS = 8;
		float depth = 0.0;

		for (int i = 0; i < STEPS; i++) {
			depth += ground_fog_mean_extinction(get_atmosphere_camera_origin(x + L * (dist * (float(i) + 0.5) / float(STEPS))));
		}

		return depth * dist / float(STEPS) * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER * GROUND_FOG_TINT;
	}

	// what reaches x of the light toward shadow_target: nothing past an opaque surface, the tint of the glass on the way
	float3 fog_light_through(float3 x, float3 shadow_target) {
		float3 to_target = shadow_target - x;
		float target_dist = length(to_target);

		if (target_dist <= 1e-4) return float3(1.0);

		float3 L = to_target / target_dist;
		float reach = max(target_dist - max(0.01, target_dist * 0.002), 0.0);

		if (!ray_shadow_visible(x, L, reach, ]] .. string.format("0x%02Xu", scene_instances.MASK_LIGHT_BODY) .. [[, false)) return float3(0.0);

		return froxel_lights_data.light_transmittance != 0 ? get_optical_tint_ray(x, L, reach, false, false) : float3(1.0);
	}

	struct fog_evaluation {
		float3 incident;
		float3 inscatter;
		float3 L;
		float3 shadow_target;
	};

	// the sample's light arriving at x (incident) and, with_inscatter, what x scatters of it toward a camera looking along dir as it leaves x, both unshadowed: the camera transmittance only enters the multiple scattering octaves, whose extinction is scaled over the whole path
	fog_evaluation fog_evaluate(float3 x, fog_sample s, bool with_inscatter, float3 dir) {
		fog_evaluation e;
		e.incident = float3(0.0);
		e.inscatter = float3(0.0);
		float3 radiance;
		float dist;

		if (!fog_light(s, x, radiance, e.L, dist, e.shadow_target)) return e;

		float3 fog_s;
		float3 mie_s;
		float3 rayleigh_s;
		float3 air_extinction;
		fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
		float3 fog_depth = fog_layer_depth(x, e.L, dist);
		float3 light_transmittance = exp(-air_extinction * dist - fog_depth) * get_medium_volume_tint(x, e.L, dist, true, false, false);
		e.incident = radiance * light_transmittance;

		if (!with_inscatter) return e;

		float camera_transmittance = fog_camera_transmittance(x);
		float mu = dot(dir, e.L);
		float3 fog_part = fog_s * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) * light_transmittance;

		if (froxel_lights_data.multiple_scattering != 0 && dot(fog_s, fog_s) > 0.0) {
			float3 path_transmittance = light_transmittance * camera_transmittance;
			float3 thickness = pow(1.0 - exp(-fog_depth) * camera_transmittance, float3(FROXEL_LIGHTS_OCTAVE_THICKNESS));
			float a = FROXEL_LIGHTS_OCTAVE_SCATTER;
			float b = FROXEL_LIGHTS_OCTAVE_EXTINCTION;

			for (int n = 1; n < FROXEL_LIGHTS_OCTAVES; n++) {
				fog_part += a / (4.0 * PI) * thickness * fog_s * pow(path_transmittance, float3(b)) / max(camera_transmittance, 1e-4);
				a *= FROXEL_LIGHTS_OCTAVE_SCATTER;
				b *= FROXEL_LIGHTS_OCTAVE_EXTINCTION;
			}
		}

		e.inscatter = radiance * ((mie_s * mie_phase(mu) + rayleigh_s * phase_rayleigh(mu)) * light_transmittance + fog_part);
		return e;
	}

		// all local lights in x's light grid cell, unshadowed
		float fog_local_lights(float3 dir, float3 x, float3 fog_s, float3 mie_s, float3 rayleigh_s) {
			float sum = 0.0;
			int light_cell = light_grid_cell(x);

			for (int word = 0; word < light_grid_words(froxel_lights_data.light_count); word++) {
				uint bits = light_grid_word(light_cell, word, froxel_lights_data.light_count);

				while (bits != 0u) {
					int i = word * 32 + firstbitlow(bits);
					bits &= bits - 1u;
					float3 radiance;
					float3 L;
					float dist;
					float3 shadow_target;

					if (fog_light(fog_sample(0.0, uint(i), float2(0.5)), x, radiance, L, dist, shadow_target)) sum += luminance(radiance * fog_phase(dot(dir, L), fog_s, mie_s, rayleigh_s));
				}
			}

			return sum;
		}

		float fog_emitter_area(int e) {
			scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
			return max(0.5 * length(cross(tri.e1, tri.e2)), 1e-12);
		}


]]
local FROXEL_GLSL = [[
		// s.t is the share of the froxel's depth its point sat at: near a surface the point is pulled in front of it, and last frame's point has to be rebuilt where it was
		struct froxel_reservoir {
			fog_sample s;
			float W;
			float M;
			float p;
		};

		// the light's uv is kept at 10 bits, so a candidate is quantized before its target is evaluated: the same sample gives the same target every frame
		float2 froxel_quantize(float2 uv) {
			return (floor(clamp(uv, float2(0.0), float2(0.99999)) * 1024.0) + 0.5) / 1024.0;
		}

		uint4 froxel_pack(froxel_reservoir r) {
			uint2 q = uint2(r.s.uv * 1024.0);
			uint depth_share = uint(round(clamp(r.s.t, 0.0, 1.0) * 255.0));
			return uint4(r.s.code, q.x | (q.y << 10u) | (uint(min(r.M, 15.0)) << 20u) | (depth_share << 24u), asuint(r.W), asuint(r.p));
		}

		froxel_reservoir froxel_unpack(uint4 a) {
			froxel_reservoir r;
			r.s = fog_sample(float(a.y >> 24u) / 255.0, a.x, (float2(a.y & 1023u, (a.y >> 10u) & 1023u) + 0.5) / 1024.0);
			r.M = float((a.y >> 20u) & 15u);
			r.W = asfloat(a.z);
			r.p = asfloat(a.w);
			return r;
		}

		bool froxel_stream(inout froxel_reservoir r, inout float w_sum, fog_sample s, float w) {
			if (!(w > 0.0)) return false;

			w_sum += w;

			if (fog_random() * w_sum < w) {
				r.s = s;
				return true;
			}

			return false;
		}

		static const int FROXEL_LIGHTS_LOCAL_SAMPLES = 4;
		static const float FROXEL_LIGHTS_SAMPLE_ANGLE = 0.4;

		float3 froxel_jitter(int3 cell, uint frame) {
			uint3 h = pcg3d(uint3(uint2(cell.xy), uint(cell.z) + frame * 128u));
			return float3(h & 0xffffu) / 65535.0 - 0.5;
		}

		float3 froxel_view_dir(float2 uv, float4x4 inv_projection) {
			float4 p = mul(float4(uv * 2.0 - 1.0, 0.0, 1.0), inv_projection);
			return p.xyz / -p.z;
		}

		// the grid's own size, not the froxels': the textures span the screen at ceil(froxels / divisor) cells, and every lookup by screen position reads them that way
		float2 froxel_uv(int3 cell, float3 jitter) {
			return (float2(cell.xy) + 0.5 + jitter.xy) / ceil(froxel_lights_data.froxel_size / froxel_lights_data.divisor);
		}

		// an emitter sample's light arriving at x before any medium scatters it: the reservoirs pick and reuse by this, so the fog's in-scatter and the light other media take from it both follow from the same sample, and dividing a phase back out of a weight never spikes where the fog scatters little
		float3 froxel_incident(float3 x, fog_sample s, bool shadowed, out float3 L) {
			fog_evaluation e = fog_evaluate(x, s, false, float3(0.0));
			L = e.L;
			return shadowed && dot(e.incident, e.incident) > 0.0 ? e.incident * fog_light_through(x, e.shadow_target) : e.incident;
		}

		float3 froxel_incident(float3 x, fog_sample s, bool shadowed) {
			float3 L;
			return froxel_incident(x, s, shadowed, L);
		}


]]
-- a reservoir per froxel at half the grid's width and height: fresh candidates at its world position, pairwise MIS with last frame's reservoir at the same place (shadowed targets), then its light
froxel_lights.pass = {
	Name = "froxel_lights",
	ComputePass = true,
	IsEnabled = froxel_lights.IsActive,
	StorageImages = {
		{
			Name = "history_a",
			Format = "rgba32ui",
			Access = "readonly",
			Type = "uimage3D",
			DstStage = "compute",
			GetTexture = function()
				return state["reservoir" .. previous_index()]
			end,
		},
		{
			Name = "out_a",
			Format = "rgba32ui",
			Access = "writeonly",
			Type = "uimage3D",
			DstStage = "compute",
			GetTexture = function()
				return state["reservoir" .. current_index()]
			end,
		},
		{
			Name = "out_light",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state["emitter_light" .. current_index()]
			end,
		},
		{
			Name = "out_incident",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state["incident" .. current_index()]
			end,
		},
		{
			Name = "out_direction",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state["direction" .. current_index()]
			end,
		},
		{
			Name = "out_local_incident",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state.local_incident
			end,
		},
		{
			Name = "out_local_direction",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state.local_direction
			end,
		},
		{
			Name = "out_local",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state.local_light
			end,
		},
		{
			Name = "out_sum",
			Format = "rg32f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state["totals" .. current_index()]
			end,
		},
	},
	SampledImages = {
		{
			Name = "tile_depth",
			GetDescriptor = function()
				return {froxels.depth:GetView(), froxels.depth_sampler}
			end,
		},
		{
			Name = "history_light",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("emitter_light", true)
			end,
		},
		{
			Name = "history_incident",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("incident", true)
			end,
		},
		{
			Name = "history_direction",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("direction", true)
			end,
		},
		{
			Name = "history_sum",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("totals", true)
			end,
		},
	},
	UniformBuffers = {
		uniform(froxel_lights.GetEmitterCount),
		scene_hits.GetGIUniformBuffer(),
	},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = pre_draw,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(
			cmd,
			state.emitter_light1:GetWidth(),
			state.emitter_light1:GetHeight(),
			froxel_fog.SLICES,
			desc,
			self.dynamic_offsets
		)
		state.frames = state.frames + 1
	end,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. FROXEL_GLSL .. [[
		void main() {
			int3 cell = int3(thread_id);
			int3 size = image_size(out_a);

			if (any((cell >= size))) return;

			uint frame = uint(froxel_lights_data.frame);
			uint3 h = pcg3d(uint3(uint2(cell.xy), uint(cell.z) + frame * 128u + 7u));
			fog_rng = h.x ^ h.y ^ h.z;
			float3 jitter = froxel_jitter(cell, frame);
			float2 uv = froxel_uv(cell, jitter);
			int2 column = clamp(int2(uv * froxel_lights_data.froxel_size), int2(0), int2(froxel_lights_data.froxel_size) - 1);
			float surface = fetch_texel(tile_depth, column, 0).r;
			froxel_reservoir c = froxel_reservoir(fog_sample(1.0, FROXEL_LIGHTS_EMPTY, float2(0.5)), 0.0, 0.0, 0.0);

			if (froxel_slice_depth(float(cell.z) - 2.0) > surface * 1.1) {
				out_a[cell] = froxel_pack(c);
				out_light[cell] = float4(0.0);
				out_local[cell] = float4(0.0, 0.0, 0.0, -1.0);
				out_local_incident[cell] = float4(0.0);
				out_local_direction[cell] = float4(0.0);
				out_incident[cell] = float4(0.0);
				out_direction[cell] = float4(0.0);
				out_sum[cell] = float4(0.0, asfloat(FROXEL_LIGHTS_EMPTY), 0.0, 0.0);
				return;
			}

			float3 origin = froxel_lights_data.camera_position.xyz;
			float3 view_dir = froxel_view_dir(uv, froxel_lights_data.unjittered_inv_projection);
			float slice_depth = froxel_slice_depth(float(cell.z) + 0.5 + jitter.z);
			float depth_share = round(min(froxel_surface_limit(surface) / slice_depth, 1.0) * 255.0) / 255.0;
			float3 x = (mul(float4(view_dir * slice_depth * depth_share, 1.0), froxel_lights_data.inv_view)).xyz;
			float3 dir = normalize(x - origin);
			float segment_near = froxel_slice_depth(float(cell.z)) * length(view_dir);
			float segment_far = min(froxel_slice_depth(float(cell.z + 1)), froxel_surface_limit(surface)) * length(view_dir);
			float3 fog_s;
			float3 mie_s;
			float3 rayleigh_s;
			float3 air_extinction;
			fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
			float scatter = luminance(fog_s + mie_s + rayleigh_s);
			float w_sum = 0.0;
			float chosen_target = 0.0;
			int count = froxel_lights_data.emitter_candidates;
			// local lights are few per cell: each is evaluated with its own shadow ray, so a froxel that forgot its history after a light moved shows that light at once, where a random pick among them shows whichever it drew (often one that is shadowed here) and the froxel goes dark for a frame
			float3 local_light = float3(0.0);
			float local_unshadowed = 0.0;
			// the local lights' light arriving here before any medium scatters it and before the shadow test, and where it comes from: other media take it times the visibility the filter smooths
			float3 local_incident = float3(0.0);
			float3 local_direction = float3(0.0);
			uint dominant = FROXEL_LIGHTS_EMPTY;
			float dominant_light = 0.0;

			if (scatter > 0.0) {
				int light_cell = light_grid_cell(x);

				for (int word = 0; word < light_grid_words(froxel_lights_data.light_count); word++) {
					uint bits = light_grid_word(light_cell, word, froxel_lights_data.light_count);

					while (bits != 0u) {
						int i = word * 32 + firstbitlow(bits);
						bits &= bits - 1u;
						fog_sample ls = fog_sample(1.0, uint(i), float2(fog_random(), fog_random()));
						// the froxel's mean along its depth, by points drawn with the density of the light's own falloff 1 / (h^2 + r^2 + (t - along)^2) (equi-angular): the falloff cancels, and a point drawn close to the light no longer spikes the froxel
						lights_t source = scene_light(froxel_lights_data.lights, i);
						bool equiangular = segment_far > segment_near && source.falloff.y == 0.0 && source.falloff.z == 1.0;
						float along = dot(source.position.xyz - origin, dir);
						float3 off_axis = source.position.xyz - origin - dir * along;
						float h = sqrt(dot(off_axis, off_axis) + max(source.falloff.x, 1e-8));
						float angle_near = atan((segment_near - along) / h);
						float angle_far = atan((segment_far - along) / h);
						// more where the direction to the light turns a lot across the froxel: its phase, profile and shadows change along it
						int samples = equiangular ? clamp(int(ceil((angle_far - angle_near) / FROXEL_LIGHTS_SAMPLE_ANGLE)), 1, FROXEL_LIGHTS_LOCAL_SAMPLES) : 1;
						float3 f = float3(0.0);
						float3 f_unshadowed = float3(0.0);
						float stratum = fog_random();

						float3 arriving = float3(0.0);
						float3 arriving_L = float3(0.0);

						// the last pass evaluates the light arriving at x itself: one call site, so fog_evaluate and the shadow ray are inlined once
						[loop]
						for (int k = 0; k <= samples; k++) {
							bool at_x = k == samples;

							if (at_x && dot(f_unshadowed, f_unshadowed) <= 0.0) break;

							float3 sample_x = x;
							float sample_weight = 1.0;

							if (!at_x && equiangular) {
								float t = along + h * tan(lerp(angle_near, angle_far, (float(k) + stratum) / float(samples)));
								sample_x = origin + dir * t;
								sample_weight = (angle_far - angle_near) * (h * h + (t - along) * (t - along)) / (h * (segment_far - segment_near));
							}

							fog_evaluation e = fog_evaluate(sample_x, ls, !at_x, normalize(sample_x - origin));

							if (at_x) {
								arriving = e.incident;
								arriving_L = e.L;
								break;
							}

							float3 sample_f = e.inscatter * sample_weight / float(samples);

							if (dot(sample_f, sample_f) <= 0.0) continue;

							f_unshadowed += sample_f;
							f += sample_f * fog_light_through(sample_x, e.shadow_target);
						}

						if (dot(f_unshadowed, f_unshadowed) <= 0.0) continue;

						local_unshadowed += luminance(f_unshadowed);
						local_incident += arriving;
						local_direction += arriving_L * luminance(arriving);

						if (dot(f, f) <= 0.0) continue;

						local_light += f;

						if (luminance(f) > dominant_light) {
							dominant_light = luminance(f);
							dominant = uint(i);
						}
					}
				}

				for (int k = 0; k < (froxel_lights_data.emitter_count > 0 ? count : 0); k++) {
					fog_sample s;
					s.t = 1.0;
					s.uv = float2(fog_random(), fog_random());
					float tree_pdf;
					uint cluster;
					int e = emitter_tree_walk(fog_random(), fog_rng, fog_random() < 0.5, x, float3(0.0), FROXEL_LIGHTS_EMITTER_RADIUS, froxel_lights_data.emitter_clusters != 0, tree_pdf, cluster);

					if ((e < 0 && cluster == 0u) || !(tree_pdf > 0.0)) continue;

					float source_pdf = tree_pdf;

					if (cluster != 0u) {
						s.code = cluster | FROXEL_LIGHTS_EMITTER | FROXEL_LIGHTS_CLUSTER;
						s.uv = froxel_quantize(s.uv);
					} else {
						if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

						s.code = uint(e) | FROXEL_LIGHTS_EMITTER;
						s.uv = froxel_quantize(s.uv);
						source_pdf /= fog_emitter_area(e);
					}

					float target = luminance(fog_evaluate(x, s, false, dir).incident);

					if (froxel_stream(c, w_sum, s, target / (float(count) * source_pdf))) chosen_target = target;
				}
			}

			c.M = 1.0;
			froxel_reservoir hr = c;
			float3 prev_x = x;
			bool reuse = false;

			if (froxel_lights_data.history_valid != 0) {
				float4 clip = mul(float4(x, 1.0), mul(froxel_lights_data.prev_view, froxel_lights_data.prev_projection));
				float3 previous = float3((clip.xy / clip.w * 0.5 + 0.5) * float2(size.xy), froxel_slice_coord(clip.w));
				int3 q = int3(floor(previous));

				if (clip.w > 0.0 && all((q >= int3(0))) && all((q < size))) {
					hr = froxel_unpack(history_a[q]);
					// where the history reservoir sat last frame: its cell's jittered point seen by the previous camera
					float3 prev_jitter = froxel_jitter(q, (frame + 65535u) % 65536u);
					prev_x = (mul(float4(froxel_view_dir(froxel_uv(q, prev_jitter), froxel_lights_data.prev_unjittered_inv_projection) * froxel_slice_depth(float(q.z) + 0.5 + prev_jitter.z) * hr.s.t, 1.0), froxel_lights_data.prev_inv_view)).xyz;
					// last frame's sample is reused only where this frame would draw the same kind: a cluster here where it was a single emitter (or the other way round) covers the same light twice
					bool same_kind = froxel_lights_data.emitter_clusters == 0 || hr.s.code == FROXEL_LIGHTS_EMPTY || ((hr.s.code & FROXEL_LIGHTS_CLUSTER) != 0u ? emitter_is_cluster(hr.s.code & ~(FROXEL_LIGHTS_EMITTER | FROXEL_LIGHTS_CLUSTER), x) : emitter_cluster(int(hr.s.code & ~FROXEL_LIGHTS_EMITTER), x) == 0u);
					reuse = hr.s.code != FROXEL_LIGHTS_EMPTY && hr.M > 0.0 && same_kind;
				}
			}

			// the chosen sample at x, the history sample at x and the chosen sample at the history's point, through one call site so fog_evaluate and the shadow ray are inlined once
			fog_evaluation chosen_e;
			fog_evaluation history_e;
			chosen_e.incident = float3(0.0);
			chosen_e.inscatter = float3(0.0);
			chosen_e.L = float3(0.0);
			chosen_e.shadow_target = x;
			history_e = chosen_e;
			float3 chosen_incident = float3(0.0);
			float3 incident_h = float3(0.0);
			float ph_c = 0.0;

			[loop]
			for (int job = 0; job < 3; job++) {
				if (job == 0 && !(chosen_target > 0.0)) continue;

				if (job > 0 && !reuse) break;

				if (job == 2 && !(c.p > 0.0)) break;

				float3 at = job == 2 ? prev_x : x;
				fog_evaluation e = fog_evaluate(at, job == 1 ? hr.s : c.s, job < 2, dir);
				float3 incident = dot(e.incident, e.incident) > 0.0 ? e.incident * fog_light_through(at, e.shadow_target) : e.incident;

				if (job == 0) {
					chosen_e = e;
					chosen_incident = incident;
					c.p = luminance(incident);
					c.W = c.p > 0.0 ? w_sum / chosen_target : 0.0;
				} else if (job == 1) {
					history_e = e;
					incident_h = incident;
				} else {
					ph_c = luminance(incident);
				}
			}

			froxel_reservoir out_res = c;
			float change = 0.0;
			bool picked_history = false;

			if (reuse) {
				hr.M = min(hr.M, froxel_lights_data.history);
				float pc_h = luminance(incident_h);
				// how much the sample's emitter changed: its power, and how far it moved against how far it is, the light falling off with the square of the distance. the sample's own point is not evaluated again: a swaying bulb turns its triangles and an animated screen changes its texels while the light they give here stays the same
				int history_emitter = int(hr.s.code & ~FROXEL_LIGHTS_EMITTER);

				if ((hr.s.code & FROXEL_LIGHTS_CLUSTER) != 0u) {
					change = max(change, emitter_node_change(hr.s.code & ~(FROXEL_LIGHTS_EMITTER | FROXEL_LIGHTS_CLUSTER)));
				} else if (history_emitter < froxel_lights_data.emitter_count) {
					change = max(change, emitter_power_change(history_emitter, x) + 2.0 * emitter_moved(history_emitter) / max(distance(emitter_centroid(history_emitter), x), FROXEL_LIGHTS_EMITTER_RADIUS));
				}
				float m_h = hr.M * hr.p / max(hr.M * hr.p + c.M * pc_h, 1e-30);
				float m_c = c.p > 0.0 ? c.M * c.p / max(hr.M * ph_c + c.M * c.p, 1e-30) : 0.0;
				w_sum = 0.0;
				out_res.s = c.s;
				chosen_target = c.p;
				froxel_stream(out_res, w_sum, c.s, m_c * c.p * c.W);

				if (froxel_stream(out_res, w_sum, hr.s, m_h * pc_h * hr.W)) {
					chosen_target = pc_h;
					chosen_incident = incident_h;
					picked_history = true;
				}

				out_res.W = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;
				out_res.p = chosen_target;
				out_res.M = c.M + hr.M;
			}

			// the emitters' light arriving here before any medium scatters it, and where it comes from (summed directions weighed by it), for other media to apply their own phase to; the fog's in-scatter from the same sample
			fog_evaluation picked = picked_history ? history_e : chosen_e;
			float3 incident = chosen_incident * out_res.W;
			float3 light = luminance(chosen_incident) > 0.0 ? picked.inscatter * out_res.W : float3(0.0);
			float3 incident_direction = luminance(incident) > 0.0 ? picked.L * luminance(incident) : float3(0.0);

			if (any(isnan(light)) || any(isinf(light))) light = float3(0.0);

			if (any(isnan(incident)) || any(isinf(incident)) || any(isnan(incident_direction))) {
				incident = float3(0.0);
				incident_direction = float3(0.0);
			}

			if (any(isnan(local_light)) || any(isinf(local_light))) local_light = float3(0.0);

			if (any(isnan(local_incident)) || any(isinf(local_incident)) || any(isnan(local_direction))) {
				local_incident = float3(0.0);
				local_direction = float3(0.0);
			}

			float frames = 1.0;
			// reprojected from the froxel's centre, not its jittered point: a still camera then reads the history texel itself, where a jittered lookup blends its neighbours in every frame and blurs the light more with every frame it is kept. the centre is pulled in front of the surface like the froxel's point: behind it, a moving camera reprojects it into last frame's froxels hidden behind the surface, which hold no history, and the froxel starts over every frame
			float2 centre_uv = froxel_uv(cell, float3(0.0));
			float centre_depth = min(froxel_slice_depth(float(cell.z) + 0.5), froxel_surface_limit(surface));
			float3 centre = (mul(float4(froxel_view_dir(centre_uv, froxel_lights_data.unjittered_inv_projection) * centre_depth, 1.0), froxel_lights_data.inv_view)).xyz;
			// all local lights at the centre, unshadowed, against what they gave there last frame, read where the history is read: a moving or turning light shows whichever light the reservoir holds, where the sample alone misses a light it did not pick or that was shadowed
			float3 centre_fog_s;
			float3 centre_mie_s;
			float3 centre_rayleigh_s;
			float3 centre_air_extinction;
			fog_media(centre, centre_fog_s, centre_mie_s, centre_rayleigh_s, centre_air_extinction);
			float lights_centre = fog_local_lights(normalize(centre - froxel_lights_data.inv_view[3].xyz), centre, centre_fog_s, centre_mie_s, centre_rayleigh_s); 

			if (froxel_lights_data.history_valid != 0) {
				float4 clip = mul(float4(centre, 1.0), mul(froxel_lights_data.prev_view, froxel_lights_data.prev_projection));
				float3 previous = float3(clip.xy / clip.w * 0.5 + 0.5, froxel_slice_coord(clip.w) / FROXEL_SLICES);

				if (clip.w > 0.0 && all((previous >= float3(0.0))) && all((previous <= float3(1.0)))) {
					// the cells around weighed by position only, and the fewest frames among them: weighed by their frames, a cell that just forgot a moved light is outvoted by neighbours that still hold it, and the old light flows back in
					float3 history_coord = previous * float3(size) - 0.5;
					int3 history_base = int3(floor(history_coord));
					float3 history_f = history_coord - float3(history_base);
					float3 history_light_sum = float3(0.0);
					float3 history_incident_sum = float3(0.0);
					float3 history_direction_sum = float3(0.0);
					float history_weight = 0.0;
					float history_frames = 1e9;

					for (int i = 0; i < 8; i++) {
						int3 corner = int3(i & 1, (i >> 1) & 1, i >> 2);
						float4 h = fetch_texel(history_light, clamp(history_base + corner, int3(0), size - 1), 0);

						if (!(h.a > 0.0)) continue;

						float3 w3 = lerp(1.0 - history_f, history_f, float3(corner));
						float w = w3.x * w3.y * w3.z;

						if (!(w > 0.01)) continue;

						history_light_sum += h.rgb * w;
						history_incident_sum += fetch_texel(history_incident, clamp(history_base + corner, int3(0), size - 1), 0).rgb * w;
						history_direction_sum += fetch_texel(history_direction, clamp(history_base + corner, int3(0), size - 1), 0).xyz * w;
						history_weight += w;
						history_frames = min(history_frames, h.a);
					}

					if (history_weight > 1e-4) {
						float3 history = history_light_sum / history_weight;
						// the nearest of last frame's cells at its own centre, now and then: across a cone's or a shaft's edge last frame's totals interpolated to this point differ from the total here, and a moving camera would read as a changing light
						int3 nearest = clamp(int3(floor(history_coord + 0.5)), int3(0), size - 1);
						float4x4 prev_inv_view = froxel_lights_data.prev_inv_view;
						float3 nearest_point = (mul(float4(froxel_view_dir(froxel_uv(nearest, float3(0.0)), froxel_lights_data.prev_unjittered_inv_projection) * fetch_texel(history_sum, nearest, 0).b, 1.0), prev_inv_view)).xyz;
						float3 nearest_fog_s;
						float3 nearest_mie_s;
						float3 nearest_rayleigh_s;
						float3 nearest_air_extinction;
						fog_media(nearest_point, nearest_fog_s, nearest_mie_s, nearest_rayleigh_s, nearest_air_extinction);
						float lights_now = fog_local_lights(normalize(nearest_point - prev_inv_view[3].xyz), nearest_point, nearest_fog_s, nearest_mie_s, nearest_rayleigh_s); 
						float lights_then = fetch_texel(history_sum, nearest, 0).r;
						// measured against the light this froxel holds, not the total: a bright light that is mostly shadowed here (a lamp inside its housing) would otherwise hide a beam that moved
						change = max(change, abs(lights_now - lights_then) / max(max(luminance(history), luminance(light)) + luminance(local_light), 1e-30));
						frames = max(min(min(history_frames + 1.0, froxel_lights_data.accumulate), 1.0 / (froxel_lights_data.response * change)), 1.0);
						light = lerp(history, light, 1.0 / frames);
						incident = lerp(history_incident_sum / history_weight, incident, 1.0 / frames);
						incident_direction = lerp(history_direction_sum / history_weight, incident_direction, 1.0 / frames);
					}
				}
			}

			out_res.s.t = depth_share;
			out_a[cell] = froxel_pack(out_res);
			// the history holds the emitters' light only: the local lights are exact each frame and a moving one is never carried over
			out_light[cell] = float4(min(light, float3(65000.0)), frames);
			out_incident[cell] = float4(min(incident, float3(65000.0)), 0.0);
			out_direction[cell] = float4(clamp(incident_direction, float3(-65000.0), float3(65000.0)), 0.0);
			// how much of the local lights' light gets here past the scene, for the other media in the froxels; a froxel without local light lets all of it through
			out_local_incident[cell] = float4(min(local_incident, float3(65000.0)), 0.0);
			out_local_direction[cell] = float4(clamp(local_direction, float3(-65000.0), float3(65000.0)), 0.0);
			out_local[cell] = float4(min(local_light, float3(65000.0)), local_unshadowed > 0.0 ? clamp(luminance(local_light) / local_unshadowed, 0.0, 1.0) : 1.0);
			out_sum[cell] = float4(lights_centre, asfloat(dominant), centre_depth, 0.0);
		}
	]],
}
-- filters each froxel's light along the line to its reservoir's light: how much of the light gets through stays the same along that line until something blocks it, so a shaft keeps its edge
froxel_lights.filter_pass = {
	Name = "froxel_lights_filter",
	ComputePass = true,
	IsEnabled = froxel_lights.IsActive,
	StorageImages = {
		{
			Name = "in_a",
			Format = "rgba32ui",
			Access = "readonly",
			Type = "uimage3D",
			DstStage = "compute",
			GetTexture = function()
				return state["reservoir" .. current_index()]
			end,
		},
		{
			Name = "out_filtered",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image3D",
			DstStage = "compute",
			GetTexture = function()
				return state.light
			end,
		},
		{
			Name = "out_visibility",
			Format = "rg16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return state.visibility
			end,
		},
		{
			Name = "out_incident_atlas",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return state.incident_atlas
			end,
		},
		{
			Name = "out_local_atlas",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return state.local_atlas
			end,
		},
		{
			Name = "out_direction_atlas",
			Format = "rgba16f",
			Access = "writeonly",
			Type = "image2D",
			DstStage = "fragment",
			GetTexture = function()
				return state.direction_atlas
			end,
		},
	},
	SampledImages = {
		{
			Name = "light_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("emitter_light", false)
			end,
		},
		{
			Name = "local_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				froxel_lights.EnsureResources()
				return {state.local_light:GetView(), state.sampler}
			end,
		},
		{
			Name = "incident_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("incident", false)
			end,
		},
		{
			Name = "direction_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("direction", false)
			end,
		},
		{
			Name = "local_incident_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				froxel_lights.EnsureResources()
				return {state.local_incident:GetView(), state.sampler}
			end,
		},
		{
			Name = "local_direction_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				froxel_lights.EnsureResources()
				return {state.local_direction:GetView(), state.sampler}
			end,
		},
		{
			Name = "sum_volume",
			Type = "sampler3D",
			GetDescriptor = function()
				return froxel_lights.GetHistoryDescriptor("totals", false)
			end,
		},
	},
	UniformBuffers = {
		uniform(froxel_lights.GetEmitterCount),
		scene_hits.GetGIUniformBuffer(),
	},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = pre_draw,
	OnDraw = function(self, cmd, fb, frame, desc)
		self:UploadConstants()
		self.pipeline:DispatchForSize(
			cmd,
			state.light:GetWidth(),
			state.light:GetHeight(),
			froxel_fog.SLICES,
			desc,
			self.dynamic_offsets
		)
		froxel_media_light.Publish(
			state.visibility,
			state.incident_atlas,
			state.local_atlas,
			state.direction_atlas,
			state.light:GetWidth(),
			state.light:GetHeight(),
			froxel_lights.GetEmitterCount()
		)
	end,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. FROXEL_GLSL .. "static const int ATLAS_COLUMNS = " .. ATLAS_COLUMNS .. ";\n" .. [[
		// what other media read, valid in g and premultiplied by it: a lookup that blends in cells behind a surface reads less valid, not darker. the local lights' light is taken times the visibility, which the filter smooths along the light
		void write_media_light(int3 cell, int2 atlas, float visibility) {
			float valid = visibility >= 0.0 ? 1.0 : 0.0;
			float through = max(visibility, 0.0);
			out_visibility[atlas] = float4(through * valid, valid, 0.0, 0.0);
			out_incident_atlas[atlas] = float4(fetch_texel(incident_volume, cell, 0).rgb * valid, 0.0);
			out_local_atlas[atlas] = float4(fetch_texel(local_incident_volume, cell, 0).rgb * through * valid, 0.0);
			out_direction_atlas[atlas] = float4((fetch_texel(direction_volume, cell, 0).xyz + fetch_texel(local_direction_volume, cell, 0).xyz * through) * valid, 0.0);
		}

		void main() {
			int3 cell = int3(thread_id);
			int3 size = image_size(out_filtered);

			if (any((cell >= size))) return;

			float4 shadowed = fetch_texel(light_volume, cell, 0);
			float4 local_here = fetch_texel(local_volume, cell, 0);
			shadowed.rgb += local_here.rgb;
			int2 atlas = int2(cell.z % ATLAS_COLUMNS, cell.z / ATLAS_COLUMNS) * size.xy + cell.xy;
			write_media_light(cell, atlas, local_here.a);
			froxel_reservoir r = froxel_unpack(in_a[cell]);
			uint dominant = asuint(fetch_texel(sum_volume, cell, 0).g);

			// the line to the light that gives most here: the brightest local light, or the reservoir's emitter where none reaches
			if (dominant != FROXEL_LIGHTS_EMPTY) r.s.code = dominant;
			float2 uv = froxel_uv(cell, float3(0.0));
			float3 view_dir = froxel_view_dir(uv, froxel_lights_data.unjittered_inv_projection);
			float depth = froxel_slice_depth(float(cell.z) + 0.5) * r.s.t;
			float3 origin = froxel_lights_data.camera_position.xyz;
			float3 x = (mul(float4(view_dir * depth, 1.0), froxel_lights_data.inv_view)).xyz;
			float3 radiance;
			float3 L;
			float dist;
			float3 shadow_target;

			if (froxel_lights_data.filter_steps <= 0 || !(shadowed.a > 0.0) || !fog_light(r.s, x, radiance, L, dist, shadow_target)) {
				out_filtered[cell] = float4(shadowed.rgb * shadowed.a, shadowed.a);
				return;
			}

			float3 fog_s;
			float3 mie_s;
			float3 rayleigh_s;
			float3 air_extinction;
			fog_media(x, fog_s, mie_s, rayleigh_s, air_extinction);
			// the light's own falloff, cone and phase at a point on the line, with the medium's extinction taken as here: smooth and exact, it carries a step's shadowed light to this froxel
			float extinction = luminance(air_extinction + fog_s / max(luminance(GROUND_FOG_ALBEDO), 1e-3));
			float here = luminance(radiance * fog_phase(dot(normalize(x - origin), L), fog_s, mie_s, rayleigh_s));

			if (!(here > 0.0)) {
				out_filtered[cell] = float4(shadowed.rgb * shadowed.a, shadowed.a);
				return;
			}

			// one froxel's width at this depth, the step along the line
			float step_length = max(length(froxel_view_dir(froxel_uv(cell + int3(1, 0, 0), float3(0.0)), froxel_lights_data.unjittered_inv_projection) - view_dir) * depth, 1e-3);
			float4x4 view_projection = mul(froxel_lights_data.view, froxel_lights_data.projection);
			float taps = float(froxel_lights_data.filter_steps);
			float3 sum_shadowed = shadowed.rgb;
			float sum_exact = here;
			float sum_visibility = max(local_here.a, 0.0);
			float visibility_weight = local_here.a >= 0.0 ? 1.0 : 0.0;
			float lit_here = clamp(local_here.a, 0.0, 1.0);

			for (int k = 1; k <= froxel_lights_data.filter_steps; k++) {
				float w_step = exp(-2.0 * float(k * k) / (taps * taps));

				for (int side = -1; side <= 1; side += 2) {
					float t = float(k * side) * step_length;

					if (t > 0.9 * dist) continue;

					// the line is only clear up to an occluder: toward the light from a lit froxel nothing blocks, away from a shadowed one the same occluder blocks; taking both sides pulls the lit side of a wall in through it
					float w = w_step * (side > 0 ? lit_here : 1.0 - lit_here);

					if (!(w > 0.0)) continue;

					float3 p = x + L * t;
					float4 clip = mul(float4(p, 1.0), view_projection);

					if (!(clip.w > 0.0)) continue;

					float3 coord = float3(clip.xy / clip.w * 0.5 + 0.5, froxel_slice_coord(clip.w) / FROXEL_SLICES);

					if (any((coord < float3(0.0))) || any((coord > float3(1.0)))) continue;

					// the nearest cell, not a blend: cells behind a surface hold no light, and a blend that takes them in darkens the steps near geometry while the exact light beside them does not
					int3 tap = clamp(int3(coord * float3(size)), int3(0), size - 1);
					float4 a = fetch_texel(light_volume, tap, 0);
					float4 local_tap = fetch_texel(local_volume, tap, 0);
					a.rgb += local_tap.rgb;

					if (local_tap.a >= 0.0 && dominant != FROXEL_LIGHTS_EMPTY) {
						sum_visibility += local_tap.a * w;
						visibility_weight += w;
					}
					float3 p_radiance;
					float3 p_L;
					float p_dist;
					float3 p_target;

					if (!(a.a > 0.0) || !fog_light(r.s, p, p_radiance, p_L, p_dist, p_target)) continue;

					float3 p_fog_s;
					float3 p_mie_s;
					float3 p_rayleigh_s;
					float3 p_air_extinction;
					fog_media(p, p_fog_s, p_mie_s, p_rayleigh_s, p_air_extinction);
					float exact = luminance(p_radiance * fog_phase(dot(normalize(p - origin), p_L), p_fog_s, p_mie_s, p_rayleigh_s)) * exp(extinction * t);

					if (!(exact > 0.0)) continue;

					sum_shadowed += a.rgb * w;
					sum_exact += exact * w;
				}
			}

			// within a few froxels of its light the light changes across one froxel: the froxel's light is its mean over the froxel and no longer matches the exact light at its point
			float filter_share = smoothstep(4.0, 16.0, dist / step_length);

			// an emitter's light here is averaged over the whole emitter, and near it the one point the reservoir holds is no measure of that: the ratio to its exact light spikes. a cluster's light is already its emitters' light together, and only small seen from here
			if ((r.s.code & (FROXEL_LIGHTS_EMITTER | FROXEL_LIGHTS_CLUSTER)) == FROXEL_LIGHTS_EMITTER) filter_share *= smoothstep(4.0, 16.0, dist / sqrt(fog_emitter_area(int(r.s.code & ~FROXEL_LIGHTS_EMITTER))));

			float3 light = lerp(shadowed.rgb, sum_shadowed * (here / sum_exact), filter_share);

			if (any(isnan(light)) || any(isinf(light))) light = shadowed.rgb;

			out_filtered[cell] = float4(min(light * shadowed.a, float3(65000.0)), shadowed.a);

			if (visibility_weight > 0.0) write_media_light(cell, atlas, sum_visibility / visibility_weight);
		}
	]],
}

-- the radius of the sphere as large as a spread cell: light scattered within it is spread evenly over the cell
function froxel_lights.GetSpreadCellRadius()
	return (
			3 / (
				4 * math.pi
			)
		) ^ (
			1 / 3
		) * froxel_lights.spread_extent:Get() / froxel_lights.spread_size:Get()
end

function froxel_lights.IsSpreading()
	return froxel_lights.IsActive() and froxel_lights.multiple_scattering:Get() == "spread"
end

-- the light that scattered more than once arriving at each froxel, before any medium scatters it again
local function spread_image(name, key, previous)
	return {
		Name = name,
		Format = "rgba16f",
		Access = "writeonly",
		Type = "image2D",
		DstStage = "fragment",
		GetTexture = function()
			return spread[key .. current_index()]
		end,
	}
end

local function spread_history(name, key)
	return {
		Name = name,
		Type = "sampler2D",
		GetDescriptor = function()
			local texture = spread[key .. previous_index()]
			return {texture:GetView(), state.sampler}
		end,
	}
end

-- multiple scattering in a world space volume around the camera, so the fog beside and behind the camera scatters into it too. per cell: the once scattered light (every local light exactly with a shadow ray, one emitter sample averaged over frames), and the light the fog scatters around it gathered from world space shells R, 2R, 4R ... in directions turned at random each frame, from last frame's volume: one more scattering per frame
froxel_lights.spread_pass = {
	Name = "froxel_lights_spread",
	ComputePass = true,
	IsEnabled = froxel_lights.IsSpreading,
	StorageImages = {
		spread_image("out_field", "field"),
		spread_image("out_single", "single"),
		spread_image("out_toward", "toward"),
		spread_image("out_single_toward", "single_toward"),
		spread_image("out_walls_pos", "walls_pos"),
		spread_image("out_walls_neg", "walls_neg"),
	},
	SampledImages = {
		spread_history("field_history", "field"),
		spread_history("single_history", "single"),
		spread_history("toward_history", "toward"),
		spread_history("single_toward_history", "single_toward"),
		spread_history("walls_pos_history", "walls_pos"),
		spread_history("walls_neg_history", "walls_neg"),
	},
	UniformBuffers = {
		uniform(froxel_lights.GetEmitterCount),
		scene_hits.GetGIUniformBuffer(),
	},
	DescriptorSets = descriptor_sets(),
	StorageBuffers = {{binding_index = BINDING_EMITTERS}},
	OnPreDraw = function(self, cmd, frame, desc)
		update_spread_grid()
		pre_draw(self, cmd, frame, desc)
	end,
	OnDraw = function(self, cmd, fb, frame, desc)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "transfer", memoryBarrier = true}
		cmd:FillBuffer(spread.lit, system.GetFrameNumber() % 2 * 4, 4, 0)
		cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
		self:UploadConstants()
		self.pipeline:DispatchForSize(cmd, spread.size, spread.size, spread.size, desc, self.dynamic_offsets)
		spread.frames = spread.frames + 1
		froxel_media_light.PublishSpread(
			spread["field" .. current_index()],
			spread["toward" .. current_index()],
			spread["walls_pos" .. current_index()],
			spread["walls_neg" .. current_index()],
			spread.grid,
			spread.size
		)
	end,
	CustomDeclarations = DECLARATIONS,
	Shader = COMMON_GLSL .. FROXEL_GLSL .. [[
		struct SpreadLit_t { uint w[]; }; typealias SpreadLit = Ptr<SpreadLit_t>;

		// the fog's scattering and extinction per meter at p
		void spread_medium(float3 p, out float scatter, out float extinction) {
			float3 fog_s;
			float3 mie_s;
			float3 rayleigh_s;
			float3 air_extinction;
			fog_media(p, fog_s, mie_s, rayleigh_s, air_extinction);
			scatter = luminance(fog_s + mie_s + rayleigh_s);
			extinction = luminance(air_extinction) + ground_fog_mean_extinction(get_atmosphere_camera_origin(p)) * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER * luminance(GROUND_FOG_TINT);
		}

		// 4 pi times the Henyey-Greenstein phase that sends light of this spread of directions on toward the cell it was gathered from, which lies opposite direction: the light's own lobe and the fog's phase combined by multiplying their g
		float spread_phase(float3 light, float3 toward, float3 direction) {
			float length_toward = length(toward);

			if (length_toward <= 0.0) return 1.0;

			float one_sided = clamp(length_toward / max(luminance(light), 1e-30), 0.0, 1.0);
			return 4.0 * PI * phase_henyey_greenstein(dot(direction, toward / length_toward), GROUND_FOG_MIE_G * one_sided);
		}

]] .. froxel_media_light.SPREAD_WALLS_GLSL .. [[
		// last frame's volume at a world point, its slices side by side; false outside it. the cells are stored times how much of them lies outside the scene's surfaces, which the field's alpha holds, and divided by it here: a cell inside the ground would pull the fog above it toward its nothing
		bool spread_sample(float4 grid, float3 p, out float4 single, out float3 single_toward, out float3 field, out float3 toward, out float open) {
			float n = float(froxel_lights_data.spread_size);
			float3 c = (p - grid.xyz) / grid.w;
			single = float4(0.0);
			single_toward = float3(0.0);
			field = float3(0.0);
			toward = float3(0.0);
			open = 0.0;

			if (any((c < float3(0.0))) || any((c > float3(n)))) return false;

			c = clamp(c, float3(0.5), float3(n - 0.5));
			float z0 = floor(c.z - 0.5);
			float z1 = min(z0 + 1.0, n - 1.0);
			float2 size = float2(n * n, n);
			float2 uv0 = float2(z0 * n + c.x, c.y) / size;
			float2 uv1 = float2(z1 * n + c.x, c.y) / size;
			float t = clamp(c.z - 0.5 - z0, 0.0, 1.0);
			float4 field_open = lerp(field_history.SampleLevel(uv0, 0.0), field_history.SampleLevel(uv1, 0.0), t);
			single = lerp(single_history.SampleLevel(uv0, 0.0), single_history.SampleLevel(uv1, 0.0), t);
			// the memory these lookups read is what the pass takes its time for: where none of the cells holds light there is nothing for walls to part and no direction
			bool lit = dot(single.rgb, single.rgb) + dot(field_open.rgb, field_open.rgb) > 0.0;
			float4 toward0 = float4(0.0);
			float4 toward1 = float4(0.0);

			if (lit) {
				toward0 = toward_history.SampleLevel(uv0, 0.0);
				toward1 = toward_history.SampleLevel(uv1, 0.0);
			}

			if (lit && spread_walls_clear(toward0, toward1)) {
				single_toward = lerp(single_toward_history.SampleLevel(uv0, 0.0).xyz, single_toward_history.SampleLevel(uv1, 0.0).xyz, t);
				toward = lerp(toward0.xyz, toward1.xyz, t);
			} else if (lit) {
				// a wall runs between the cells around the point: each counts only if it reaches the point
				float3 base = floor(c - 0.5);
				float3 f = c - 0.5 - base;
				field_open = float4(0.0);
				single = float4(0.0);

				for (int i = 0; i < 8; i++) {
					float3 corner = float3(float(i & 1), float((i >> 1) & 1), float(i >> 2));
					float3 cell = min(base + corner, float3(n - 1.0));
					float2 uv = float2(cell.z * n + cell.x + 0.5, cell.y + 0.5) / size;
					float3 w3 = lerp(1.0 - f, f, corner);
					float w = w3.x * w3.y * w3.z * spread_wall_weight(walls_pos_history.SampleLevel(uv, 0.0).xyz, walls_neg_history.SampleLevel(uv, 0.0).xyz, f - corner);

					if (w <= 0.0) continue;

					field_open += field_history.SampleLevel(uv, 0.0) * w;
					single += single_history.SampleLevel(uv, 0.0) * w;
					single_toward += single_toward_history.SampleLevel(uv, 0.0).xyz * w;
					toward += toward_history.SampleLevel(uv, 0.0).xyz * w;
				}
			}

			open = field_open.a;

			if (!(field_open.a > 1e-3)) {
				single = float4(0.0);
				single_toward = float3(0.0);
				toward = float3(0.0);
				return true;
			}

			single.rgb /= field_open.a;
			single_toward /= field_open.a;
			field = field_open.rgb / field_open.a;
			toward /= field_open.a;
			return true;
		}

		void main() {
			int3 cell = int3(thread_id);
			int n = froxel_lights_data.spread_size;

			if (any((cell >= int3(n)))) return;

			uint3 h = pcg3d(uint3(uint2(cell.xy), uint(cell.z) + uint(froxel_lights_data.frame) * 128u + 57u));
			fog_rng = h.x ^ h.y ^ h.z;
			float4 grid = froxel_lights_data.spread_grid;
			float4 prev_grid = froxel_lights_data.spread_prev_grid;
			float3 x = grid.xyz + (float3(cell) + 0.5) * grid.w;
			int2 texel = int2(cell.z * n + cell.x, cell.y);
			bool history = froxel_lights_data.spread_history != 0;
			float scatter_x;
			float extinction_x;
			spread_medium(x, scatter_x, extinction_x);
			// the once scattered light at a random point in the cell, averaged over frames: the cell's mean, where its centre alone misjudges a light's 1 / r^2 peak inside it
			float3 point = x + (float3(fog_random(), fog_random(), fog_random()) - 0.5) * grid.w;
			// every local light exactly, shadowed, and where it comes from summed by its luminance
			float3 single_toward = float3(0.0);
			float3 local = float3(0.0);
			int light_cell = light_grid_cell(point);

			for (int word = 0; word < light_grid_words(froxel_lights_data.light_count); word++) {
				uint bits = light_grid_word(light_cell, word, froxel_lights_data.light_count);

				while (bits != 0u) {
					int i = word * 32 + firstbitlow(bits);
					bits &= bits - 1u;
					float3 L;
					float3 incident = froxel_incident(point, fog_sample(1.0, uint(i), float2(fog_random(), fog_random())), true, L);
					local += incident;
					single_toward += L * luminance(incident);
				}
			}

			// one emitter sample
			float3 emitter = float3(0.0);

			if (froxel_lights_data.emitter_count > 0) {
				fog_sample s;
				s.t = 1.0;
				s.uv = float2(fog_random(), fog_random());

				if (s.uv.x + s.uv.y > 1.0) s.uv = 1.0 - s.uv;

				float tree_pdf;
				int e = emitter_tree_pick(fog_random(), fog_rng, fog_random() < 0.5, point, float3(0.0), FROXEL_LIGHTS_EMITTER_RADIUS, tree_pdf);

				if (e >= 0 && tree_pdf > 0.0) {
					s.code = uint(e) | FROXEL_LIGHTS_EMITTER;
					float3 L;
					emitter = froxel_incident(point, s, true, L) * fog_emitter_area(e) / tree_pdf;
					single_toward += L * luminance(emitter);
				}
			}

			float3 single = local + emitter;

			if (any(isnan(single)) || any(isinf(single)) || any(isnan(single_toward)) || any(isinf(single_toward))) {
				single = float3(0.0);
				single_toward = float3(0.0);
			}

			float frames = 1.0;
			// without history nothing is read into these, and the field below takes previous_field either way
			float4 previous_single = float4(0.0);
			float3 previous_single_toward = float3(0.0);
			float3 previous_field = float3(0.0);
			float3 previous_toward = float3(0.0);
			float previous_open = 0.0;
			bool had_field = history && spread_sample(prev_grid, x, previous_single, previous_single_toward, previous_field, previous_toward, previous_open);

			if (had_field && previous_single.a > 0.0) {
				frames = min(previous_single.a + 1.0, froxel_lights_data.accumulate);
				single = lerp(previous_single.rgb, single, 1.0 / frames);
				single_toward = lerp(previous_single_toward, single_toward, 1.0 / frames);
			}

			// whether the cell's centre lies inside the scene's surfaces: one of two opposite rays meets a surface from behind. averaged over frames into how open the cell is
			float3 probe = normalize(float3(fog_random(), fog_random(), fog_random()) * 2.0 - 1.0 + 1e-4);
			float open = scene_hit_inside(x, probe, grid.w * float(n)) || scene_hit_inside(x, -probe, grid.w * float(n)) ? 0.0 : 1.0;
			// its own light over a sphere of its volume: the integral of exp(-extinction * r) / (4 pi r^2) over it is (1 - exp(-extinction * R)) / extinction
			float radius = pow(3.0 / (4.0 * PI), 1.0 / 3.0) * grid.w;
			float3 field = (single + previous_field) * scatter_x * (extinction_x > 1e-9 ? (1.0 - exp(-extinction_x * radius)) / extinction_x : radius);
			float3 axis = normalize(float3(fog_random(), fog_random(), fog_random()) * 2.0 - 1.0 + 1e-4);
			float angle = 6.28318530718 * fog_random();
			float3x3 turn = cos(angle) * float3x3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0) + sin(angle) * float3x3(0.0, axis.z, -axis.y, -axis.z, 0.0, axis.x, axis.y, -axis.x, 0.0) + (1.0 - cos(angle)) * outer_product(axis, axis);
			float directions = float(froxel_lights_data.spread_directions);
			float inner = radius;
			// where the gathered light comes from, summed by its luminance: light spreading out from a lamp keeps flowing away from it, and the fog's forward phase sends far more of it on than sideways
			float3 toward = float3(0.0);

			// nothing to gather where no cell held light last frame
			int shells = history && SpreadLit(froxel_lights_data.spread_lit).w[1 - froxel_lights_data.spread_lit_index] != 0u ? froxel_lights_data.spread_shells : 0;

			for (int shell = 0; shell < shells; shell++) {
				float outer = inner * 2.0;

				for (int i = 0; i < froxel_lights_data.spread_directions; i++) {
					float z = 1.0 - (2.0 * float(i) + 1.0) / directions;
					float phi = 2.39996323 * float(i + shell * 7);
					float3 direction = mul(float3(sqrt(max(1.0 - z * z, 0.0)) * float2(cos(phi), sin(phi)), z), turn);
					float r = lerp(inner, outer, fog_random());
					float3 y = x + direction * r;
					float4 single_y;
					float3 single_toward_y;
					float3 field_y;
					float3 toward_y;
					float open_y;

					if (!spread_sample(prev_grid, y, single_y, single_toward_y, field_y, toward_y, open_y)) continue;

					// dark fog gathers nothing, whatever stands in between
					if (!(dot(single_y.rgb, single_y.rgb) + dot(field_y, field_y) > 0.0)) continue;

					// surfaces block scattered light too: without this the fog under the ground gathers through it and scatters back up
					if (!scene_hit_visible(x, direction, r)) continue;

					float scatter_y;
					float extinction_y;
					spread_medium(y, scatter_y, extinction_y);
					// y scatters its light on toward x by the fog's phase, the light's spread of directions at y taken as a Henyey-Greenstein lobe as one sided as it is
					float3 gathered = (single_y.rgb * spread_phase(single_y.rgb, single_toward_y, direction) + field_y * spread_phase(field_y, toward_y, direction)) * scatter_y * (outer - inner) / directions * exp(-0.5 * (extinction_x + extinction_y) * r);
					field += gathered;
					toward += direction * luminance(gathered);
				}

				inner = outer;
			}

			if (any(isnan(field)) || any(isinf(field)) || any(isnan(toward)) || any(isinf(toward))) {
				field = float3(0.0);
				toward = float3(0.0);
			}

			// the random shells averaged over frames; the volume it converges to is the same
			if (had_field) {
				field = lerp(previous_field, field, 0.25);
				toward = lerp(previous_toward, toward, 0.25);
				open = lerp(previous_open, open, 0.25);
			}

			// how far the first surface is from the centre along each axis, in cells: what a lookup between cells leaves this one out by
			float3 walls_pos = float3(scene_hit_distance(x, float3(1.0, 0.0, 0.0), grid.w), scene_hit_distance(x, float3(0.0, 1.0, 0.0), grid.w), scene_hit_distance(x, float3(0.0, 0.0, 1.0), grid.w)) / grid.w;
			float3 walls_neg = float3(scene_hit_distance(x, float3(-1.0, 0.0, 0.0), grid.w), scene_hit_distance(x, float3(0.0, -1.0, 0.0), grid.w), scene_hit_distance(x, float3(0.0, 0.0, -1.0), grid.w)) / grid.w;
			out_walls_pos[texel] = float4(walls_pos, 0.0);
			out_walls_neg[texel] = float4(walls_neg, 0.0);
			if (dot(field, field) + dot(single, single) > 0.0) SpreadLit(froxel_lights_data.spread_lit).w[froxel_lights_data.spread_lit_index] = 1u;

			out_field[texel] = float4(min(field, float3(65000.0)) * open, open);
			out_toward[texel] = float4(clamp(toward, float3(-65000.0), float3(65000.0)) * open, spread_no_walls(walls_pos, walls_neg));
			out_single[texel] = float4(min(single, float3(65000.0)) * open, frames);
			out_single_toward[texel] = float4(clamp(single_toward, float3(-65000.0), float3(65000.0)) * open, 0.0);
		}
	]],
}
-- what another pass needs to trace the same lights and media, such as media_reference
froxel_lights.shared = {
	uniform = uniform,
	pre_draw = pre_draw,
	descriptor_sets = descriptor_sets,
	declarations = DECLARATIONS,
	glsl = COMMON_GLSL,
	emitters_binding = BINDING_EMITTERS,
}
return froxel_lights
