local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local render = import("goluwa/render/render.lua")
local assets = import("goluwa/assets.lua")
local system = import("goluwa/system.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_hit = import("goluwa/render3d/scene/hit.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local surface_features = import("goluwa/render3d/gbuffer/surface_features.lua")
local sheen = import("goluwa/render3d/material/features/sheen.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local radiance = import("goluwa/render3d/raytraced/radiance.lua")
local shared_block = import("goluwa/render3d/core/shared_block.lua")
local BINDING_EMITTERS = 13
local SCENE_BINDINGS = {scene = 10, hit = 30, materials = 11, light_grid = 12}
-- decals float a hair above the surface they decorate, rays from that surface would hit their undersides
-- surfaces, and for the rays that look at what is seen in a mirror also the sea drawn as a mesh, which lighting from it
-- would only shadow with itself
local NO_DECALS_GLSL = string.format(
	"static uint radiance_hit_mask = 0x%02Xu;\n#define RADIANCE_REFLECTION_MASK 0x%02Xu\n#define SCENE_HIT_MASK radiance_hit_mask\n",
	scene_instances.MASK_SURFACES,
	bit.bor(scene_instances.MASK_SURFACES, scene_instances.MASK_LIGHT_BODY)
)

local function attachment(pipeline_name, framebuffer, index)
	return render3d.pipelines[pipeline_name]:GetFramebuffer(framebuffer):GetAttachment(index)
end

local FILTER_ITERATIONS = 2

local function filter_name(iteration)
	return iteration == FILTER_ITERATIONS - 1 and
		"radiance_filter" or
		"radiance_filter_" .. iteration
end

local function write_restir_filter(self, block, filter_iteration)
	if not filter_iteration then return end

	local current = system.GetFrameNumber() % 2 + 1
	block.filter_step = 2 ^ filter_iteration
	block.filter_source_tex = self:GetTextureIndex(
		filter_iteration == 0 and
			attachment("radiance_accumulate", current, 1) or
			attachment(filter_name(filter_iteration - 1), 1, 1)
	)
	block.filter_specular_source_tex = self:GetTextureIndex(
		filter_iteration == 0 and
			attachment("radiance_accumulate", current, 4) or
			attachment(filter_name(filter_iteration - 1), 1, 3)
	)
end

local function write_restir(self, block, trace)
	local frame = system.GetFrameNumber()
	surface_weather.WriteRainSurfaceBlock(self, block)
	local current = frame % 2 + 1
	local previous = (frame + 1) % 2 + 1
	block.blue_noise_tex = self:GetTextureIndex(
		assert(
			assets.GetTexture("textures/render/blue_noise.lua"),
			"the blue noise texture is not registered"
		)
	)
	block.frame = frame % 65536
	block.specular_hit_motion = render3d.IsDenoisingBypassed() and 1 or 0
	block.raster_address = scene_instances.GetRasterTable():GetAddress()
	local trace_pipeline = render3d.pipelines.radiance_temporal
	local accumulate_pipeline = render3d.pipelines.radiance_accumulate

	if
		trace_pipeline.restir_framebuffers ~= trace_pipeline.framebuffers or
		accumulate_pipeline.restir_framebuffers ~= accumulate_pipeline.framebuffers
	then
		trace_pipeline.restir_framebuffers = trace_pipeline.framebuffers
		accumulate_pipeline.restir_framebuffers = accumulate_pipeline.framebuffers
		radiance.ResetHistory()
	end

	block.history_valid = render3d.ShouldUseLastFrameHistory() and
		frame > radiance.GetResetFrame()
		and
		1 or
		0
	local camera = render3d.GetCamera()
	local viewport = camera:GetViewport()
	block.jitter_shift[0] = (render3d.previous_jitter.x - camera:GetJitter().x) / viewport.w
	block.jitter_shift[1] = (render3d.previous_jitter.y - camera:GetJitter().y) / viewport.h
	local prev_view = render3d.GetPreviousViewMatrix() or camera:BuildViewMatrix()
	local prev_projection = render3d.GetPreviousProjectionMatrix() or camera:BuildProjectionMatrix()
	prev_view:CopyToFloatPointer(block.prev_view)
	prev_projection:CopyToFloatPointer(block.prev_projection)
	block.temporal = radiance.temporal:Get() and not render3d.IsDenoisingBypassed() and 1 or 0
	block.max_history = radiance.max_history:Get()
	block.permutation = radiance.permutation:Get() and 1 or 0
	block.history_cap = radiance.GetHistoryCap()
	local changed = radiance.GetChangedLights()
	block.changed_light_count = #changed
	block.light_frame = frame
	block.lights_changed = scene_lights.HasRecentChange() and 1 or 0

	for i, light in ipairs(changed) do
		block.changed_lights[i - 1][0] = light.x
		block.changed_lights[i - 1][1] = light.y
		block.changed_lights[i - 1][2] = light.z
		block.changed_lights[i - 1][3] = light.radius
		block.changed_light_intensities[i - 1][0] = light.intensity
		block.changed_light_intensities[i - 1][1] = light.age
	end

	block.filter_radius = radiance.filter_radius:Get()
	block.ray_clamp = radiance.ray_clamp:Get()
	block.filter_luminance = radiance.filter_luminance:Get()
	block.guided = radiance.guided:Get()
	block.ray_share = radiance.GetRayShare()
	block.traced_tex = self:GetTextureIndex(attachment("radiance_rays", 1, 1))
	block.rays_smooth = radiance.rays_smooth:Get()
	block.rays_disocclusion = radiance.rays_disocclusion:Get() and 1 or 0
	block.rays_edges = radiance.rays_edges:Get()
	block.boiling_filter = radiance.boiling_filter:Get()
	block.spatial = radiance.spatial:Get() and not render3d.IsDenoisingBypassed() and 1 or 0
	block.spatial_samples = radiance.spatial_samples:Get()
	block.spatial_radius = radiance.spatial_radius:Get()
	block.visibility = radiance.visibility:Get() and 1 or 0
	block.temporal_search = radiance.temporal_search:Get() and 1 or 0
	block.disocclusion_samples = radiance.disocclusion_samples:Get()
	block.spatial_retries = radiance.spatial_retries:Get()
	block.validation = radiance.validation:Get() and 1 or 0
	block.accumulation = render3d.IsDenoisingBypassed() and 1 or radiance.accumulation:Get()
	block.edge_accumulation = render3d.IsDenoisingBypassed() and 1 or radiance.edge_accumulation:Get()
	block.sticky_pick = radiance.sticky_pick:Get() and 1 or 0
	block.pick_tex = radiance.GetScale() < 1 and
		self:GetTextureIndex(attachment("radiance_pick", 1, 1)) or
		-1
	assert(block.edge_accumulation > 0, "radiance_edge_accumulation must be above 0")
	block.filter_enabled = radiance.filter:Get() and not render3d.IsDenoisingBypassed() and 1 or 0
	block.reservoir_a_tex = self:GetTextureIndex(attachment("radiance_temporal", current, 1))
	block.reservoir_b_tex = self:GetTextureIndex(attachment("radiance_temporal", current, 2))
	block.reservoir_c_tex = self:GetTextureIndex(attachment("radiance_temporal", current, 3))
	block.geometry_tex = self:GetTextureIndex(attachment("radiance_temporal", current, 4))
	block.receiver_tex = self:GetTextureIndex(attachment("radiance_temporal", current, 5))
	-- the history is last frame's spatial output, read before the spatial pass rewrites it: a sample one pixel found spreads to its neighbours and stays
	block.history_a_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 2))
	block.history_b_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 3))
	block.history_c_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 4))
	block.history_geometry_tex = self:GetTextureIndex(attachment("radiance_temporal", previous, 4))
	block.history_geometric_normal_tex = self:GetTextureIndex(attachment("radiance_temporal", previous, 6))
	block.history_receiver_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 5))
	block.candidate_a_tex = self:GetTextureIndex(attachment("radiance_candidates", 1, 1))
	block.candidate_b_tex = self:GetTextureIndex(attachment("radiance_candidates", 1, 2))
	block.candidate_c_tex = self:GetTextureIndex(attachment("radiance_candidates", 1, 3))
	block.raw_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 1))
	block.raw_effective_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 6))
	block.accum_tex = self:GetTextureIndex(attachment("radiance_accumulate", current, 1))
	block.accum_moments_tex = self:GetTextureIndex(attachment("radiance_accumulate", current, 2))
	block.accum_history_tex = self:GetTextureIndex(attachment("radiance_accumulate", previous, 1))
	block.accum_history_moments_tex = self:GetTextureIndex(attachment("radiance_accumulate", previous, 2))
	block.accum_history_irradiance_tex = self:GetTextureIndex(attachment("radiance_accumulate", previous, 3))
	block.raw_specular_tex = self:GetTextureIndex(attachment("radiance_spatial", 1, 7))
	block.candidate_specular_tex = self:GetTextureIndex(attachment("radiance_candidates", 1, 4))
	block.specular_reuse = radiance.specular_reuse:Get() and 1 or 0
	block.accum_history_specular_tex = self:GetTextureIndex(attachment("radiance_accumulate", previous, 4))
	block.accum_tracking_tex = self:GetTextureIndex(attachment("radiance_accumulate", current, 5))
	block.accum_history_tracking_tex = self:GetTextureIndex(attachment("radiance_accumulate", previous, 5))
	block.candidate_hit_tex = self:GetTextureIndex(attachment("radiance_candidates", 1, 5))
	block.specular_tracking = radiance.specular_tracking:Get() and 1 or 0
	block.specular_emitter_roughness = radiance.specular_emitter_roughness:Get()
	block.reflection_roughness = radiance.reflection_roughness:Get()

	if radiance.IsReflectionActive() then
		block.reflection_raw_tex = self:GetTextureIndex(attachment("radiance_reflection_trace", 1, 1))
		block.reflection_hit_tex = self:GetTextureIndex(attachment("radiance_reflection_trace", 1, 2))
		block.reflection_accum_tex = self:GetTextureIndex(attachment("radiance_reflection_accumulate", current, 1))
		block.reflection_state_tex = self:GetTextureIndex(attachment("radiance_reflection_accumulate", current, 2))
		block.reflection_history_tex = self:GetTextureIndex(attachment("radiance_reflection_accumulate", previous, 1))
		block.reflection_history_state_tex = self:GetTextureIndex(attachment("radiance_reflection_accumulate", previous, 2))
	else
		block.reflection_raw_tex = -1
		block.reflection_hit_tex = -1
		block.reflection_accum_tex = -1
		block.reflection_state_tex = -1
		block.reflection_history_tex = -1
		block.reflection_history_state_tex = -1
	end

	block.emitter_cutoff = radiance.emitter_cutoff:Get()
	local direct = render3d.pipelines.lighting_direct
	block.direct_light_tex = direct and self:GetTextureIndex(direct:GetFramebuffer(1):GetAttachment(2)) or -1
	block.specular_history_a_tex = self:GetTextureIndex(attachment("radiance_specular_emitters_spatial", previous, 1))
	block.specular_history_b_tex = self:GetTextureIndex(attachment("radiance_specular_emitters_spatial", previous, 2))
	block.specular_history_c_tex = self:GetTextureIndex(attachment("radiance_specular_emitters_spatial", previous, 3))
	block.specular_emitters_a_tex = self:GetTextureIndex(attachment("radiance_specular_emitters", 1, 1))
	block.specular_emitters_b_tex = self:GetTextureIndex(attachment("radiance_specular_emitters", 1, 2))
	block.specular_emitters_c_tex = self:GetTextureIndex(attachment("radiance_specular_emitters", 1, 3))
	block.brdf_lut_tex = self:GetTextureIndex(
		assert(
			assets.GetTexture("textures/render/brdf_lut.lua"),
			"the brdf lut texture is not registered"
		)
	)

	if trace then
		local lights = render3d.GetLights()
		atmosphere.WriteBlock(
			self,
			block,
			camera:GetPosition(),
			directional_shadows.GetPrimarySunDirection(lights)
		)
		block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
		block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
	end

	return block
end

local write_shared_restir = {
	[true] = shared_block.Writer(function(self, block)
		return write_restir(self, block, true)
	end),
	[false] = shared_block.Writer(function(self, block)
		return write_restir(self, block, false)
	end),
}

local function restir_uniform(trace, filter_iteration)
	local layout = {
		render3d.camera_block,
		gbuffer_layout.block,
		surface_weather.rain_surface_block,
		post_source.pre_exposure_block,
		{"blue_noise_tex", "int"},
		{"frame", "int"},
		{"history_valid", "int"},
		{"jitter_shift", "vec2"},
		{"prev_view", "mat4"},
		{"prev_projection", "mat4"},
		{"temporal", "int"},
		{"max_history", "float"},
		{"permutation", "int"},
		{"history_cap", "float"},
		{"changed_light_count", "int"},
		{"light_frame", "int"},
		{"lights_changed", "int"},
		{"changed_lights", "vec4", radiance.MAX_CHANGED_LIGHTS},
		{"changed_light_intensities", "vec4", radiance.MAX_CHANGED_LIGHTS},
		{"filter_radius", "float"},
		{"ray_clamp", "float"},
		{"filter_luminance", "float"},
		{"filter_source_tex", "int"},
		{"filter_specular_source_tex", "int"},
		{"filter_step", "int"},
		{"guided", "float"},
		{"ray_share", "int"},
		{"traced_tex", "int"},
		{"rays_smooth", "float"},
		{"rays_disocclusion", "int"},
		{"rays_edges", "float"},
		{"boiling_filter", "float"},
		{"spatial", "int"},
		{"spatial_samples", "int"},
		{"spatial_radius", "float"},
		{"visibility", "int"},
		{"temporal_search", "int"},
		{"disocclusion_samples", "int"},
		{"spatial_retries", "int"},
		{"validation", "int"},
		{"accumulation", "float"},
		{"edge_accumulation", "float"},
		{"sticky_pick", "int"},
		{"pick_tex", "int"},
		{"filter_enabled", "int"},
		{"reservoir_a_tex", "int"},
		{"reservoir_b_tex", "int"},
		{"reservoir_c_tex", "int"},
		{"geometry_tex", "int"},
		{"history_a_tex", "int"},
		{"history_b_tex", "int"},
		{"history_c_tex", "int"},
		{"history_geometry_tex", "int"},
		{"history_geometric_normal_tex", "int"},
		{"history_receiver_tex", "int"},
		{"receiver_tex", "int"},
		{"candidate_a_tex", "int"},
		{"candidate_b_tex", "int"},
		{"candidate_c_tex", "int"},
		{"raw_tex", "int"},
		{"raw_effective_tex", "int"},
		{"accum_tex", "int"},
		{"accum_moments_tex", "int"},
		{"accum_history_tex", "int"},
		{"accum_history_moments_tex", "int"},
		{"accum_history_irradiance_tex", "int"},
		{"raw_specular_tex", "int"},
		{"candidate_specular_tex", "int"},
		{"specular_reuse", "int"},
		{"accum_history_specular_tex", "int"},
		{"accum_tracking_tex", "int"},
		{"accum_history_tracking_tex", "int"},
		{"candidate_hit_tex", "int"},
		{"specular_tracking", "int"},
		{"brdf_lut_tex", "int"},
		{"specular_emitter_roughness", "float"},
		{"reflection_roughness", "float"},
		{"reflection_raw_tex", "int"},
		{"reflection_hit_tex", "int"},
		{"reflection_accum_tex", "int"},
		{"reflection_state_tex", "int"},
		{"reflection_history_tex", "int"},
		{"reflection_history_state_tex", "int"},
		{"emitter_cutoff", "float"},
		{"direct_light_tex", "int"},
		{"specular_history_a_tex", "int"},
		{"specular_history_b_tex", "int"},
		{"specular_history_c_tex", "int"},
		{"specular_emitters_a_tex", "int"},
		{"specular_emitters_b_tex", "int"},
		{"specular_emitters_c_tex", "int"},
		{"specular_hit_motion", "int"},
		{"raster_address", "uint64_t"},
	}

	if trace then
		layout[#layout + 1] = scene_hits.block
		layout[#layout + 1] = atmosphere.GetBlockLayout()
		layout[#layout + 1] = {"primary_sun_illuminance", "float"}
		layout[#layout + 1] = {"env_tex", "int"}
	end

	return {
		Name = "restir_data",
		Block = layout,
		Write = function(self, block)
			write_shared_restir[trace and true or false](self, block)
			write_restir_filter(self, block, filter_iteration)
			return block
		end,
	}
end

local function output(name, format, attachment, access)
	return {
		Name = name,
		Format = format,
		Access = access,
		Attachment = attachment,
		DstStage = "compute",
	}
end

local SURFACE_GLSL = glsl_common.GetConstantsGLSL() .. glsl_common.GetHashGLSL() .. glsl_common.GetEdgeWeightsGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("restir_data") .. surface_features.GetReflectionRoughnessGLSL() .. ibl.GetReflectionQuadGLSL() .. screen_reconstruct.GetWorldPosFromUVGLSL("restir_data") .. screen_reconstruct.GetGeometricNormalGLSL("restir_data", {world_pos_function = "get_world_pos"}) .. [[

	#define RESTIR_PI 3.14159265359
	#define RESTIR_EMPTY 0
	#define RESTIR_SURFACE 1
	#define RESTIR_SKY 2
	#define RESTIR_EMITTER 3
	#define restir_is_point(kind) (((kind) & 1) != 0)
	#define RESTIR_FLAG_MISS 4
	#define RESTIR_FLAG_CHANGED 8
	#define RESTIR_FLAG_TRACED 16
	// the ray was drawn from a mix with the probe guide: only cosine rays count toward the sky visibility, scaled by their share
	#define RESTIR_FLAG_GUIDE_MIX 32
	#define RESTIR_FLAG_LIGHT_CHANGED 64
	#define RESTIR_CHANGE_AGE_LIMIT 15.0
	#define RESTIR_NO_CHANGE 1e9
	#define RESTIR_CHANGED_HISTORY 4.0
	#define RESTIR_SKY_DEPTH 65504.0
	#define RESTIR_CONE_ONE_MINUS_COS 0.00125
	#define RESTIR_CONE_MIN_PEAK 8.0
	#define RESTIR_CONE_NEIGHBOUR_RADIUS 8.0

	float radiance_store_scale(int exposure_tex) {
		float exposure = exposure_tex == -1 ? 0.0 : sample_texture(TEXTURE(exposure_tex), float2(0.5)).r;
		return exposure > 0.0 ? exposure / ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
	}

	float3 radiance_store(float3 L) {
		return min(L * radiance_store_scale(restir_data.pre_exposure_tex), float3(65000.0));
	}

	float3 radiance_load(float3 stored) {
		return stored / radiance_store_scale(restir_data.pre_exposure_tex);
	}

	float3 radiance_load_history(float3 stored) {
		return stored / radiance_store_scale(restir_data.prev_pre_exposure_tex);
	}

	// how far a specular history may stray from this frame's neighbourhood of single rays: a reflected thing that moved leaves the history behind, but a rough lobe is its own noise and a clamp to a neighbourhood of heavy tailed samples darkens it, so only a smooth surface holds its history
	float3 radiance_specular_history_spread(float3 mean, float3 mean_squared, float perceptual_roughness) {
		float3 spread = 3.0 * sqrt(max(mean_squared - mean * mean, float3(0.0))) + 0.05 * mean + 1e-3;
		return lerp(spread, float3(1e30), smoothstep(0.1, 0.3, perceptual_roughness));
	}

	struct restir_sample {
		float3 x;
		float3 n;
		float3 L;
		int kind;
		float3 id;
	};

	float3 restir_stored_x(restir_sample s) {
		return s.kind == RESTIR_EMITTER ? s.id : s.x;
	}

	// an emitter sample's contribution weight crosses frames per area of the emitter, which a moving emitter keeps, and is turned into solid angle at its receiver from where the emitter is now: kept per solid angle, a sample whose emitter moved closer keeps its old weight under a larger target and flares
	float restir_emitter_area_factor(restir_sample s, float3 receiver) {
		float3 to_receiver = receiver - s.x;
		float d2 = dot(to_receiver, to_receiver);
		return abs(dot(s.n, to_receiver)) * rsqrt(max(d2, 1e-12)) / max(d2, 1e-12);
	}

	float3 restir_emitter_id(uint instance, uint primitive, float2 uv, bool flipped) {
		uint2 q = uint2(clamp(uv, 0.0, 1.0) * 2047.0 + 0.5);
		return float3(float(instance), float(primitive), float(q.x | (q.y << 11u) | (flipped ? 1u << 22u : 0u)));
	}

	float3 restir_previous_view_ray(float2 uv);
	float4 restir_history_plane(float3 N, float3 previous_point);
	float restir_history_tolerance(float prev_depth, int2 size);
	bool restir_history_matches(int2 q, int2 size, float3 G, float4 plane, float tolerance);

	// whether the surface screen pixel q shows is the one gi pixel pos stood for last frame
	bool restir_pick_holds_history(int2 q, int2 pos, int2 size, int2 gsize) {
		float q_depth = gbuffer_depth(q);

		if (q_depth <= 0.0 || restir_data.velocity_tex == -1) return false;

		float2 uv = (float2(q) + 0.5) / float2(gsize);
		float3 motion = sample_texture(TEXTURE(restir_data.velocity_tex), uv).rgb;

		if (motion.z <= 1e-5) return false;

		float3 Q = get_world_pos(uv, q_depth);
		float3 G = normalize(gbuffer_geometric_normal(q));

		if (dot(G, restir_data.camera_position - Q) < 0.0) G = -G;

		float4 plane = restir_history_plane(G, restir_previous_view_ray(uv - motion.xy) * motion.z);
		return restir_history_matches(int2(floor(((float2(pos) + 0.5) / float2(size) - motion.xy) * float2(size))), size, G, plane, restir_history_tolerance(motion.z, size));
	}

	// below full resolution a gi pixel takes the screen pixel whose jittered sample lands nearest its centre: any other pick (rotating, or the nearest surface) shows another surface every frame under the taa jitter at edges and on thin things, never keeps its history and flickers
	int2 restir_gbuffer_pos(int2 pos, int2 size, int2 gsize) {
		int2 first = reflection_floor_div(pos * gsize, size);
		int2 span = max(reflection_floor_div((pos + 1) * gsize, size) - first, int2(1));

		if (all(span == int2(1))) return min(first, gsize - 1);

		#ifndef RESTIR_PICK_PASS
		int picked = int(fetch_texel(TEXTURE(restir_data.pick_tex), pos, 0).r + 0.5);
		return min(first + int2(picked & 255, picked >> 8), gsize - 1);
		#endif

		int2 last = min(first + span, gsize) - 1;
		float2 target = (float2(pos) + 0.5) * float2(gsize) / float2(size);
		int2 nearest = clamp(int2(floor(target + restir_data.jitter)), first, last);

		if (restir_data.sticky_pick == 0) return nearest;

		bool history = restir_data.history_valid != 0;
		bool nearest_surface = gbuffer_depth(nearest) > 0.0;

		if (nearest_surface && history && restir_pick_holds_history(nearest, pos, size, gsize)) return nearest;

		// a pixel of the block that still shows last frame's surface, else the nearest one with a surface: a gi pixel standing for the sky lights nothing and loses the history of the thing in front
		int2 kept = nearest;
		float kept_distance = 1e30;
		int2 surface = nearest;
		float surface_distance = 1e30;

		for (int y = first.y; y <= last.y; y++) {
			for (int x = first.x; x <= last.x; x++) {
				int2 q = int2(x, y);

				if (all(q == nearest) || gbuffer_depth(q) <= 0.0) continue;

				float2 offset = float2(q) + 0.5 - restir_data.jitter - target;
				float distance = dot(offset, offset);

				if (distance < surface_distance) {
					surface = q;
					surface_distance = distance;
				}

				if (history && distance < kept_distance && restir_pick_holds_history(q, pos, size, gsize)) {
					kept = q;
					kept_distance = distance;
				}
			}
		}

		if (kept_distance < 1e30) return kept;

		return nearest_surface ? nearest : surface;
	}

	float3 restir_geometric_normal(int2 gpos, float3 P) {
		float3 G = normalize(gbuffer_geometric_normal(gpos));
		return dot(G, restir_data.camera_position - P) < 0.0 ? -G : G;
	}

	bool restir_surface(int2 pos, int2 size, out int2 gpos, out float3 P, out float3 N, out float view_depth, out float depth) {
		int2 gsize = texture_size(TEXTURE(restir_data.depth_tex), 0);
		gpos = restir_gbuffer_pos(pos, size, gsize);
		depth = gbuffer_depth(gpos);
		P = float3(0.0);
		N = float3(0.0);
		view_depth = RESTIR_SKY_DEPTH;

		if (depth <= 0.0) return false;

		P = get_world_pos((float2(gpos) + 0.5) / float2(gsize), depth);
		N = normalize(gbuffer_normal(gpos));

		// below full resolution a gi pixel stands for its centre in the unjittered image (on the plane of the screen pixel it reads, with the normal there):
		// the screen pixel moves with the taa jitter, which a mirror shows as its reflection jumping at a resolution taa cannot resolve
		if (any(size != gsize)) {
			float2 centre = (float2(pos) + 0.5) * float2(gsize) / float2(size) + restir_data.jitter;
			float3 face = get_geometric_normal(gpos, P, depth, normalize(restir_data.camera_position - P));
			float3 G = restir_geometric_normal(gpos, P);
			float3 dir = get_world_pos(centre / float2(gsize), depth) - restir_data.camera_position;
			float3 pixel_P = P;
			float facing = dot(dir, face);

			if (abs(facing) > 1e-6 * length(dir)) {
				float t = dot(P - restir_data.camera_position, face) / facing;

				if (t > 0.5 && t < 2.0) P = restir_data.camera_position + dir * t;
			}

			int2 base = int2(floor(centre - 0.5));
			float2 f = centre - 0.5 - float2(base);
			float tolerance = 0.01 * distance(P, restir_data.camera_position);
			float3 sum = float3(0.0);
			int2 nearest = clamp(int2(floor(centre)), int2(0), gsize - 1);
			bool centre_on_plane = false;
			bool behind_other = false;

			for (int i = 0; i < 4; i++) {
				int2 q = clamp(base + int2(i & 1, i >> 1), int2(0), gsize - 1);
				float q_depth = gbuffer_depth(q);

				if (q_depth <= 0.0) continue;

				float3 Q = get_world_pos((float2(q) + 0.5) / float2(gsize), q_depth);
				float3 q_G = restir_geometric_normal(q, Q);

				if (abs(dot(Q - P, face)) > tolerance || dot(q_G, G) < 0.9) {
					behind_other = behind_other || dot(P - Q, q_G) < 0.0;
					continue;
				}

				centre_on_plane = centre_on_plane || all(q == nearest);
				sum += normalize(gbuffer_normal(q)) * (((i & 1) == 1 ? f.x : 1.0 - f.x) * ((i >> 1) == 1 ? f.y : 1.0 - f.y) + 1e-4);
			}

			if (dot(sum, sum) > 0.0) N = normalize(sum);

			// the pixel under the centre is on another surface (the other wall of an inside corner), or the plane carried there runs behind a neighbouring
			// surface (a sphere's tangent plane under the floor it sinks into): it is out of the room
			if (!centre_on_plane || behind_other) P = pixel_P;
		}

		view_depth = -(mul(float4(P, 1.0), restir_data.view)).z;
		return true;
	}

	#ifdef SCENE_HITS
	]] .. scene_hit.GetEscapeGLSL("scene_tlas") .. [[
	#endif
	]] .. scene_hit.GetEscapeStubGLSL() .. [[

	// a pixel at a crease reconstructs a hair behind one of its two planes, lift it off every neighbouring pixel's plane it lies on
	#ifdef SCENE_HITS
	bool trace_scene_hit(float3 origin, float3 dir, float t_min, float t_max, out float t, out uint instance, out uint primitive, out float2 barycentrics);
	#endif

	float3 restir_crease_ray_origin(int2 gpos, float3 P, float3 N, float view_depth, float depth, out bool crease) {
		float3 V = normalize(restir_data.camera_position - P);
		float offset = 0.01 * restir_data.view_scale + 0.001 * view_depth;
		float3 pull = get_geometric_normal(gpos, P, depth, V);
		int2 gsize = texture_size(TEXTURE(restir_data.depth_tex), 0);
		crease = false;

		for (int i = 0; i < 4; i++) {
			int2 q = clamp(gpos + int2(i == 0 ? 1 : i == 1 ? -1 : 0, i == 2 ? 1 : i == 3 ? -1 : 0), int2(0), gsize - 1);
			float q_depth = gbuffer_depth(q);

			if (q_depth <= 0.0) continue;

			float3 q_N = normalize(gbuffer_normal(q));

			// the other way around is the same plane seen from behind, and adding it up leaves nothing
			if (abs(dot(q_N, pull)) < 0.99 && abs(dot(P - get_world_pos((float2(q) + 0.5) / float2(gsize), q_depth), q_N)) < offset) {
				pull += q_N;
				crease = true;
			}
		}

		pull = normalize(pull);
		// a surface the pixel's own touches can be closer than the lift (a sphere resting on a floor), lifting past it starts the rays on its far side; a surface seen from behind is the pixel's own traced a little above it
		#ifdef SCENE_HITS
		float t;
		uint instance;
		uint primitive;
		float2 barycentrics;

		if (trace_scene_hit(P, pull, 0.1 * offset, offset, t, instance, primitive, barycentrics) && dot(scene_hit_tri(instance, primitive).normal, pull) > 0.0) offset = 0.5 * t;
		#endif

		return scene_escape_tessellation(P + pull * offset, pull, 0.1 * restir_data.view_scale);
	}

	float3 restir_ray_origin(int2 gpos, float3 P, float3 N, float view_depth, float depth) {
		bool crease;
		return restir_crease_ray_origin(gpos, P, N, view_depth, depth, crease);
	}

	restir_sample restir_load(int a_tex, int b_tex, int c_tex, int2 pos, bool history, out float W, out float M, out int flags) {
		float4 a = fetch_texel(TEXTURE(a_tex), pos, 0);
		float4 b = fetch_texel(TEXTURE(b_tex), pos, 0);
		b.rgb = history ? radiance_load_history(b.rgb) : radiance_load(b.rgb);
		float4 c = fetch_texel(TEXTURE(c_tex), pos, 0);
		flags = int(c.w + 0.5);
		W = a.w;
		M = b.w;

		if (!(W >= 0.0 && W < 1e30) || !(M >= 0.0) || any(isnan(b.rgb)) || any(isnan(a.xyz))) {
			W = 0.0;
			M = 0.0;
			flags = 0;
		}

		return restir_sample(a.xyz, c.xyz, max(b.rgb, float3(0.0)), flags & 3, a.xyz);
	}

	float restir_receiver_cosine(restir_sample s, float3 P, float3 N, out float3 dir, out float dist) {
		if (s.kind == RESTIR_SKY) {
			dir = s.x;
			dist = 1e30;
		} else {
			float3 to_sample = s.x - P;
			dist = length(to_sample);
			dir = to_sample / max(dist, 1e-6);

			if (!restir_is_point(s.kind) || dot(s.n, dir) >= 0.0) return 0.0;
		}

		return max(dot(N, dir), 0.0);
	}

	float restir_jacobian(restir_sample s, float3 R, float3 Q) {
		if (!restir_is_point(s.kind)) return 1.0;

		float3 to_r = R - s.x;
		float3 to_q = Q - s.x;
		float r2 = dot(to_r, to_r);
		float q2 = dot(to_q, to_q);
		float cos_r = dot(s.n, to_r) * rsqrt(max(r2, 1e-12));
		float cos_q = dot(s.n, to_q) * rsqrt(max(q2, 1e-12));

		if (cos_r <= 0.0 || cos_q <= 1e-4) return 0.0;

		return cos_r / cos_q * q2 / max(r2, 1e-12);
	}

	bool restir_pattern_traces(int2 pos) {
		if (restir_data.ray_share <= 1) return true;

		if (restir_data.ray_share == 2) return ((pos.x + pos.y + restir_data.frame) & 1) == 0;

		const int2 order[4] = int2[4](int2(0, 0), int2(1, 1), int2(1, 0), int2(0, 1));
		return all((pos & 1) == order[restir_data.frame & 3]);
	}

	bool restir_traces(int2 pos) {
		return restir_data.ray_share <= 1 || fetch_texel(TEXTURE(restir_data.traced_tex), pos, 0).r > 0.5;
	}

	float restir_random(int2 pos, uint stream) {
		return float(pcg3d(uint3(uint2(pos), (uint(restir_data.frame) << 8u) + stream)).x >> 8u) / 16777216.0;
	}

	// last frame's view space ray through an image position, scaled to a view depth of one
	float3 restir_previous_view_ray(float2 uv) {
		float2 ndc = uv * 2.0 - 1.0;
		return float3((ndc.x + restir_data.prev_projection[2][0]) / restir_data.prev_projection[0][0], (ndc.y + restir_data.prev_projection[2][1]) / restir_data.prev_projection[1][1], -1.0);
	}

	// how far a history texel lies off the pixel's plane (last frame's view space normal and offset): a surface seen at a grazing angle changes its depth by far more than the tolerance between the jittered or rotated points a texel stands for, but stays on its plane
	float restir_history_plane_distance(int2 q, int2 size, float4 plane, out float4 g) {
		int2 gsize = texture_size(TEXTURE(restir_data.depth_tex), 0);
		g = fetch_texel(TEXTURE(restir_data.history_geometry_tex), q, 0);
		return abs(dot(plane.xyz, restir_previous_view_ray((float2(q) + 0.5) / float2(size) + (all(size == gsize) ? -restir_data.jitter_shift : restir_data.jitter / float2(gsize))) * g.w) - plane.w);
	}

	// G is the geometric normal: a normal map makes neighbouring pixels of one surface look like different ones
	bool restir_history_matches(int2 q, int2 size, float3 G, float4 plane, float tolerance) {
		if (any((q < int2(0))) || any((q >= size))) return false;

		float4 g;
		float distance = restir_history_plane_distance(q, size, plane, g);
		float3 history_G = fetch_texel(TEXTURE(restir_data.history_geometric_normal_tex), q, 0).xyz;
		return dot(history_G, history_G) > 0.25 && distance <= tolerance && dot(history_G, G) >= 0.8;
	}

	float4 restir_history_plane(float3 N, float3 previous_point) {
		float3 normal = mul(N, float3x3(restir_data.prev_view));
		return float4(normal, dot(normal, previous_point));
	}

	// the plane distance a texel may be off by: the point it stands for is known to about a texel, plus a share of the depth
	float restir_history_tolerance(float prev_depth, int2 size) {
		return prev_depth * (0.01 + 4.0 * abs(restir_data.inv_projection[1][1]) / float(size.y)) + 0.01;
	}

	// the gi pixel's centre is reprojected, not the screen pixel it samples this frame, or a still view resamples its history bilinearly every frame and smears it. below full resolution that centre is fixed in the unjittered image, so the jitter between the frames is not added
	bool restir_history_taps(int2 pos, int2 gpos, float3 P, float3 G, int2 size, out int2 base, out float4 weights, out float4 plane, out float tolerance, out float moved, out float2 position) {
		weights = float4(0.0);
		base = int2(0);
		plane = float4(0.0);
		tolerance = 0.0;
		moved = 0.0;
		position = float2(-1.0);

		if (restir_data.history_valid == 0) return false;

		int2 gsize = texture_size(TEXTURE(restir_data.depth_tex), 0);
		float2 uv = (float2(gpos) + 0.5) / float2(gsize);
		float2 prev_uv;
		float prev_depth;

		if (restir_data.velocity_tex != -1) {
			float3 motion = sample_texture(TEXTURE(restir_data.velocity_tex), uv).rgb;
			prev_uv = uv - motion.xy;
			prev_depth = motion.z;
		} else {
			float4 prev_view_pos = mul(float4(P, 1.0), restir_data.prev_view);
			float4 prev_clip = mul(prev_view_pos, restir_data.prev_projection);

			if (prev_clip.w <= 1e-5) return false;

			prev_uv = prev_clip.xy / prev_clip.w * 0.5 + 0.5;
			prev_depth = -prev_view_pos.z;
		}

		if (prev_depth <= 1e-5) return false;

		plane = restir_history_plane(G, restir_previous_view_ray(prev_uv) * prev_depth);
		prev_uv += (all(size == gsize) ? restir_data.jitter_shift : float2(0.0)) + (float2(pos) + 0.5) / float2(size) - uv;

		if (any((prev_uv < float2(0.0))) || any((prev_uv > float2(1.0)))) return false;

		position = prev_uv * float2(size) - 0.5;
		moved = length(position - float2(pos));
		base = int2(floor(position));
		float2 f = position - float2(base);
		tolerance = restir_history_tolerance(prev_depth, size);

		for (int i = 0; i < 4; i++) {
			if (!restir_history_matches(base + int2(i & 1, i >> 1), size, G, plane, tolerance)) continue;

			weights[i] = ((i & 1) == 1 ? f.x : 1.0 - f.x) * ((i >> 1) == 1 ? f.y : 1.0 - f.y) + 1e-4;
		}

		return dot(weights, float4(1.0)) > 0.0;
	}

	// a thin thing (a fence, a leaf) under the jitter: the 4 texels around last frame's position hold what is behind it half the time, the nearest ring around them with a texel that holds this surface carries its history
	bool restir_history_search(float2 position, int2 size, float3 G, float4 plane, float tolerance, out int2 found) {
		found = int2(-1);

		if (restir_data.temporal_search == 0 || position.x <= -1.0) return false;

		int2 nearest = int2(floor(position + 0.5));

		for (int ring = 1; ring <= 2; ring++) {
			float best = 1e30;

			for (int y = -ring; y <= ring; y++) {
				for (int x = -ring; x <= ring; x++) {
					if (max(abs(x), abs(y)) != ring && ring > 1) continue;

					int2 q = nearest + int2(x, y);

					if (!restir_history_matches(q, size, G, plane, tolerance)) continue;

					float4 g;
					float error = restir_history_plane_distance(q, size, plane, g);

					if (error < best) {
						best = error;
						found = q;
					}
				}
			}

			if (found.x >= 0) return true;
		}

		return false;
	}
]]
local RESOLVE_GLSL = [[
	// frames since a light that moved, turned or changed in the last second last did so, the youngest of those the receiver sees (one ray toward it: the local lights in its light grid cell, and the emissive objects as a sphere around their recent path) and that give it more than a tenth of its last denoised gi; RESTIR_NO_CHANGE without one. history is held to that many frames, so the old light does not trail behind and the new one accumulates from the change on. the test must not read this frame's or a reservoir's noisy estimate, cutting the dark ones and keeping the bright ones brightens everything
	float restir_light_change_age(float3 origin, float gi_luminance) {
		float age = RESTIR_NO_CHANGE;

		for (int i = 0; i < restir_data.changed_light_count; i++) {
			if (restir_data.changed_light_intensities[i].y >= age) continue;

			float4 sphere = restir_data.changed_lights[i];
			float3 to_light = sphere.xyz - origin;
			float dist = length(to_light);
			float d = max(dist - sphere.w, 0.05 * restir_data.view_scale);

			if (restir_data.changed_light_intensities[i].x / (RESTIR_PI * d * d) <= 0.1 * gi_luminance) continue;

			if (dist <= sphere.w || scene_hit_visible(origin, to_light / dist, dist - sphere.w)) age = restir_data.changed_light_intensities[i].y;
		}

		if (restir_data.lights_changed == 0) return age;

		int light_cell = light_grid_cell(origin);

		for (int w = 0; w < light_grid_words(restir_data.light_count); w++) {
			uint light_bits = light_grid_word(light_cell, w, restir_data.light_count);

			while (light_bits != 0u) {
				int i = w * 32 + firstbitlow(light_bits);
				light_bits &= light_bits - 1u;
				lights_t light = scene_light(restir_data.lights, i);
				float light_age = float(restir_data.light_frame - light.slots.y);

				if (light_age >= age || light_age >= ]] .. scene_lights.CHANGE_FRAMES .. [[.0 || get_light_type(light) == 0) continue;

				float3 to_light = light.position.xyz - origin;
				float dist = length(to_light);
				float d = max(dist, 0.05 * restir_data.view_scale);

				if (luminance(light.color.rgb) * light.color.a * light.params.w / (RESTIR_PI * d * d) <= 0.1 * gi_luminance) continue;

				if (dist <= light.direction.w || scene_hit_visible(origin, to_light / dist, dist - light.direction.w)) age = light_age;
			}
		}

		return age;
	}

	// aimed at the sample's point lifted off its own surface
	bool restir_sample_visible(float3 origin, restir_sample s) {
		float3 to_sample = s.kind == RESTIR_SKY ? s.x * SCENE_HIT_MAX_DISTANCE : s.x + s.n * 0.01 * restir_data.view_scale - origin;
		float ray_length = length(to_sample);
		return scene_hit_visible(origin, to_sample / ray_length, s.kind == RESTIR_SKY ? ray_length : max(ray_length - 0.03 * restir_data.view_scale, 0.0));
	}

	restir_sample restir_resolve(restir_sample s) {
		if (s.kind != RESTIR_EMITTER) return s;

		// the instance and primitive were stored in an earlier frame, the id may have gone to another mesh since
		if (!scene_hit_exists(uint(s.id.x), uint(s.id.y))) return restir_sample(float3(0.0), float3(0.0), float3(0.0), RESTIR_EMPTY, float3(0.0));

		uint packed = uint(s.id.z);
		float2 uv = float2(float(packed & 2047u), float((packed >> 11u) & 2047u)) / 2047.0;
		scene_triangle tri = scene_hit_tri(uint(s.id.x), uint(s.id.y));
		s.x = tri.v0 + tri.e1 * uv.x + tri.e2 * uv.y;
		s.n = (packed & (1u << 22u)) != 0u ? tri.normal : -tri.normal;
		return s;
	}
]]
local TRACE_GLSL = "#define SCENE_HIT_SKY_RAYS 1\nstatic bool radiance_hit_emission = true;\n#define SCENE_HIT_EMISSION radiance_hit_emission\nstatic bool radiance_hit_bounce = true;\n#define SCENE_HIT_BOUNCE radiance_hit_bounce\nstatic bool radiance_hit_world_cache = false;\n#define SCENE_HIT_WORLD_CACHE radiance_hit_world_cache\nstatic bool radiance_hit_world_cache_indirect = false;\n#define SCENE_HIT_WORLD_CACHE_INDIRECT radiance_hit_world_cache_indirect\nstatic bool radiance_hit_world_cache_steady = false;\n#define SCENE_HIT_WORLD_CACHE_STEADY radiance_hit_world_cache_steady\n" .. NO_DECALS_GLSL .. glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. glsl_common.GetBlueNoiseGLSL() .. SURFACE_GLSL .. ibl.GetEnvironmentGLSLCode() .. post_source.GetPreExposureGLSL("restir_data") .. atmosphere.GetGLSLDefines("restir_data", "restir_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("restir_data") .. [[
			float3 restir_cosine_direction(float3 N, float2 xi) {
				float3 up = abs(N.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
				float3 T = normalize(cross(up, N));
				float3 B = cross(N, T);
				float phi = 6.28318530718 * xi.x;
				float r = sqrt(xi.y);
				return normalize(T * (r * cos(phi)) + B * (r * sin(phi)) + N * sqrt(max(1.0 - xi.y, 0.0)));
			}

			static float3 restir_hit_tint = float3(1.0);

			restir_sample restir_hit_sample(float3 origin, float3 dir, bool hit, float t, uint instance, uint primitive, float2 barycentrics, bool emitter, float3 shaded) {
				restir_sample s;

				if (!hit) {
					s = restir_sample(dir, float3(0.0), gi_sky(dir), RESTIR_SKY, float3(0.0));
					t = SCENE_HIT_MAX_DISTANCE;
				} else {
					scene_triangle tri = scene_hit_tri(instance, primitive);
					float3 hit_N = -tri.normal;

					if (dot(hit_N, dir) > 0.0) hit_N = -hit_N;

					float3 P = origin + dir * t;
					s = emitter ?
						restir_sample(P, hit_N, ray_hit_emission(tri, ray_material_albedo(ray_materials[tri.material], P), P, instance, primitive, dir), RESTIR_EMITTER, restir_emitter_id(instance, primitive, barycentrics, dot(hit_N, tri.normal) > 0.0)) :
						restir_sample(P, hit_N, shaded, RESTIR_SURFACE, float3(0.0));
				}

				restir_hit_tint = float3(1.0);

				if (restir_data.optical_tint != 0) {
					restir_hit_tint = get_optical_tint(origin, dir, t, hit);
					s.L *= restir_hit_tint;

					if (hit) s.L += optical_inscatter_lit(origin, dir, t, gi_fog_ambient(), gi_data.sun_radiance.rgb, normalize(gi_data.sun_direction.xyz), true, scene_hit_random(origin + dir * t, 0x51));

					s.L += gi_fog_local_inscatter(origin, dir, hit, t, scene_hit_random(origin + dir * (hit ? t : 1.0), 0x52));
				}

				s.L = min(max(s.L, float3(0.0)), float3(1e9));
				return s;
			}

			restir_sample restir_trace(float3 origin, float3 dir, bool emitter, out bool miss) {
				float t;
				uint instance;
				uint primitive;
				float2 barycentrics;
				scene_hit_coarse_alpha = true;
				miss = !trace_scene_hit(origin, dir, 0.0, SCENE_HIT_MAX_DISTANCE, t, instance, primitive, barycentrics);
				return restir_hit_sample(origin, dir, !miss, t, instance, primitive, barycentrics, emitter, miss || emitter ? float3(0.0) : shade_scene_hit(origin, dir, 1.0, t, instance, primitive, barycentrics));
			}
]] .. RESOLVE_GLSL
local SPECULAR_LOBE_GLSL = scene_hits.CONSTANTS_GLSL .. surface_weather.GetRainSurfaceGLSL("restir_data") .. ibl.GetBRDFGLSLCode() .. [[
	float radiance_specular_roughness(int2 gbuffer_pos, float3 world_pos, float footprint, inout float3 N) {
		float roughness = sqrt(gbuffer_roughness(gbuffer_pos));
		]] .. surface_features.GetReflectionGLSL() .. [[

		return roughness;
	}

	// the roughness and normal after the surface features that change the lobe (clearcoat, rain), the normal bent toward the view
	float radiance_specular_lobe_setup(int2 gpos, float3 P, float3 V, float3 geometric_N, float view_depth, inout float3 N) {
		float footprint = view_depth / sqrt(max(abs(dot(geometric_N, V)), 0.01)) * 2.0 * restir_data.inv_projection[1][1] / float(texture_size(TEXTURE(restir_data.depth_tex), 0).y);
		float roughness = radiance_specular_roughness(gpos, P, footprint, N);
		N = bend_normal_to_view(N, V);
		return roughness;
	}

	float radiance_specular_weight(float3 N, float3 V, float roughness, float3 L) {
		float a2 = max(roughness * roughness, 0.001);
		a2 *= a2;
		float NoV = max(dot(N, V), 1e-4);
		float NoL = max(dot(N, L), 1e-4);
		float lambda_v = 0.5 * (sqrt(1.0 + a2 * (1.0 - NoV * NoV) / (NoV * NoV)) - 1.0);
		float lambda_l = 0.5 * (sqrt(1.0 + a2 * (1.0 - NoL * NoL) / (NoL * NoL)) - 1.0);
		return (1.0 + lambda_v) / (1.0 + lambda_v + lambda_l);
	}

	// the luminance the ray's hits are clamped to against fireflies, in absolute units
	float radiance_specular_hit_limit() {
		return restir_data.pre_exposure_tex != -1 ? REFLECTION_MAX_HIT_LUMINANCE / max(get_exposure(), 1e-8) : 1e30;
	}

	// the share of frames a pixel's ray leaves emissive hits to an emitter sample instead of reading their emission
	float radiance_specular_emitter_share(float roughness) {
		return gi_data.emitter_count > 0 && roughness >= max(restir_data.specular_emitter_roughness, REFLECTION_MIRROR_THRESHOLD * 3.0) ? 1.0 - smoothstep(0.35, 0.6, roughness) : 0.0;
	}

	bool radiance_specular_samples_emitters(int2 pos, float roughness) {
		return restir_random(pos, 52u) < radiance_specular_emitter_share(roughness);
	}

	// the part of a reservoir sample's light the ray's clamp would have cut off its hit: sky is never clamped, and emission is not when the ray leaves it to its emitter sample
	float3 radiance_specular_clipped(restir_sample s, float limit, bool emission_sampled) {
		if (s.kind == RESTIR_SKY || (s.kind == RESTIR_EMITTER && emission_sampled)) return float3(0.0);

		float l = luminance(s.L);
		return l > limit ? s.L * (1.0 - limit / l) : float3(0.0);
	}

	// the mean of a ray's weight over the lobe (radiance_specular_finish), the integral of D G2 / (4 NoV)
	float radiance_specular_mean_weight(float3 N, float3 V, float roughness) {
		float2 dfg = TEXTURE(restir_data.brdf_lut_tex).SampleLevel(float2(max(dot(N, V), 1e-4), roughness), 0.0).rg;
		return lerp(1.0, dfg.x + dfg.y, smoothstep(REFLECTION_MIRROR_THRESHOLD, REFLECTION_MIRROR_THRESHOLD * 3.0, roughness));
	}

	// an estimate of the light over the lobe enters the ray's weighted sum scaled by this frame's ray weight over its mean: added unweighted it lands on a weight sum near zero wherever the rays leave the surface (a grazing view, where most of the lobe lies below), and the resolved light is a dot that never settles on foliage and wires
	float3 radiance_specular_weighted_estimate(float3 estimate, float ray_weight, float3 N, float3 V, float roughness) {
		return estimate * (ray_weight / max(radiance_specular_mean_weight(N, V, roughness), 1e-4));
	}

	// what a weighted ray averages to per solid angle of light: the visible normal density of the reflected direction times its masking weight, D G2 / (4 NoV)
	float radiance_specular_lobe(float3 N, float3 V, float roughness, float3 L) {
		if (dot(N, L) <= 0.0) return 0.0;

		float alpha = max(0.001, roughness * roughness);
		float NoV = max(dot(N, V), 1e-4);
		float G1 = 2.0 * NoV / (NoV + sqrt(alpha * alpha + (1.0 - alpha * alpha) * NoV * NoV));
		return G1 * D_GGXAlpha(alpha, max(dot(N, normalize(V + L)), 0.0)) / (4.0 * NoV) * radiance_specular_weight(N, V, roughness, L);
	}
]]

local function pass_pick()
	return {
		Name = "radiance_pick",
		ComputePass = true,
		IsEnabled = function()
			return radiance.GetScale() < 1
		end,
		ColorFormat = {{"r32_sfloat", {"restir_pick", "r", 1 / 16}}},
		FramebufferCount = 1,
		Scale = radiance.GetScale,
		StorageImages = {output("out_pick", "r32f", "restir_pick", "writeonly")},
		UniformBuffers = {restir_uniform(false)},
		Shader = "#define RESTIR_PICK_PASS\n" .. SURFACE_GLSL .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_pick);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gsize = texture_size(TEXTURE(restir_data.depth_tex), 0);
				int2 picked = restir_gbuffer_pos(pos, size, gsize) - reflection_floor_div(pos * gsize, size);
				out_pick[pos] = float4(float(picked.x + picked.y * 256));
			}
		]],
	}
end

local BINDING_HIT_LIST = 14
local BINDING_HIT_SUN = 24
local HIT_SUN_RECORD_BYTES = 32
local HIT_LIST_HEADER_BYTES = 16
local HIT_SHADE_LOCAL_SIZE = 64
-- the hit list is dispatched as rows of this many groups, one row can not hold a full resolution frame's hits
local HIT_SHADE_ROW_GROUPS = 4096
local HIT_LIST_RETIRE_FRAMES = 4
local hit_list = {capacity = 0, retired = {}}

local function get_hit_list(rays)
	for i = #hit_list.retired, 1, -1 do
		if hit_list.retired[i].frame <= render.frame_serial then
			hit_list.retired[i].buffer:Remove()
			table.remove(hit_list.retired, i)
		end
	end

	if hit_list.capacity < rays then
		if hit_list.buffer then
			list.insert(
				hit_list.retired,
				{buffer = hit_list.buffer, frame = render.frame_serial + HIT_LIST_RETIRE_FRAMES}
			)
			list.insert(
				hit_list.retired,
				{
					buffer = hit_list.sun,
					frame = render.frame_serial + HIT_LIST_RETIRE_FRAMES,
				}
			)
		end

		hit_list.capacity = rays
		hit_list.buffer = render.CreateBuffer{
			byte_size = HIT_LIST_HEADER_BYTES + rays * 4,
			buffer_usage = {"storage_buffer", "indirect_buffer", "transfer_dst"},
			memory_property = {"device_local"},
			label = "radiance_hit_list",
		}
		hit_list.sun = render.CreateBuffer{
			byte_size = rays * HIT_SUN_RECORD_BYTES,
			buffer_usage = {"storage_buffer"},
			memory_property = {"device_local"},
			label = "radiance_hit_sun",
		}
	end

	return hit_list.buffer
end

local function input(name, format, pipeline_name, attachment_name, access)
	return {
		Name = name,
		Format = format,
		Access = access,
		GetTexture = function()
			return attachment(pipeline_name, 1, attachment_name)
		end,
		DstStage = "compute",
	}
end

local TRACE_RECORDS = {"diffuse_origin", "diffuse_ray", "diffuse_hit", "specular_ray", "specular_hit"}

local function trace_record_images(access)
	local images = {}

	for i, name in ipairs(TRACE_RECORDS) do
		local image = access == "writeonly" and
			output(name, "rgba32ui", "restir_trace_" .. name, access) or
			input(name, "rgba32ui", "radiance_trace", "restir_trace_" .. name, access)
		image.Type = "uimage2D"
		images[i] = image
	end

	return images
end

local HIT_LIST_GLSL = string.format(
	[[
	struct RadianceHitList {
		uint count;
		uint groups_x;
		uint groups_y;
		uint groups_z;
		uint ids[];
	};
[vk::binding(%d, 0)] GLSLShaderStorageBuffer<RadianceHitList, Std430DataLayout> radiance_hit_list;
]],
	BINDING_HIT_LIST
)

local function hit_sun_glsl()
	return string.format(
		[[
	[vk::binding(%d, 0)] RWStructuredBuffer<uint4, Std430DataLayout> radiance_hit_sun;
]],
		BINDING_HIT_SUN
	)
end

local function bind_hit_list(self, desc)
	self:UpdateDescriptorSet(
		"storage_buffer",
		desc,
		BINDING_HIT_LIST,
		0,
		hit_list.buffer,
		hit_list.buffer:GetSize()
	)
	self:UpdateDescriptorSet(
		"storage_buffer",
		desc,
		BINDING_HIT_SUN,
		0,
		hit_list.sun,
		hit_list.sun:GetSize()
	)
end

local function dispatch_hit_list(self, cmd, fb, frame, desc)
	cmd:PipelineBarrier{
		srcStage = "compute",
		dstStage = {"compute", "draw_indirect"},
		memoryBarrier = true,
	}
	self:UploadConstants()
	self.pipeline:DispatchIndirect(cmd, hit_list.buffer, 4, desc, self.dynamic_offsets)
end

local BINDING_WORK_LIST = 25
local WORK_ROW_GROUPS = 4096
local WORK_BLOCK = 16
local work_list = {capacity = 0, retired = {}}

local function get_work_list(items)
	for i = #work_list.retired, 1, -1 do
		if work_list.retired[i].frame <= render.frame_serial then
			work_list.retired[i].buffer:Remove()
			table.remove(work_list.retired, i)
		end
	end

	if work_list.capacity < items then
		if work_list.buffer then
			list.insert(
				work_list.retired,
				{buffer = work_list.buffer, frame = render.frame_serial + HIT_LIST_RETIRE_FRAMES}
			)
		end

		work_list.capacity = items
		work_list.buffer = render.CreateBuffer{
			byte_size = HIT_LIST_HEADER_BYTES + items * 4,
			buffer_usage = {"storage_buffer", "indirect_buffer", "transfer_dst"},
			memory_property = {"device_local"},
			label = "radiance_work_list",
		}
	end

	return work_list.buffer
end

local WORK_LIST_GLSL = string.format(
	[[
	struct RadianceWorkList {
		uint count;
		uint groups_x;
		uint groups_y;
		uint groups_z;
		uint items[];
	};
[vk::binding(%d, 0)] GLSLShaderStorageBuffer<RadianceWorkList, Std430DataLayout> radiance_work_list;
]],
	BINDING_WORK_LIST
)
local WORK_POS_GLSL = string.format(
	[[
	bool restir_work_pos(out int2 pos) {
		pos = int2(-1);

		if (restir_data.ray_share <= 1) {
			pos = get_screen_pos();
			return true;
		}

		uint index = workgroup_id.y * workgroup_count.x + workgroup_id.x;

		if (index >= radiance_work_list.count) return false;

		uint item = radiance_work_list.items[index];
		int2 block = int2(int(item & 0xFFFu), int((item >> 12u) & 0xFFFu)) * %d;
		int sub = int((item >> 24u) & 3u);
		int2 local = int2(workgroup_thread_id.xy);

		if ((item & (1u << 28u)) != 0u) {
			pos = block + int2(sub & 1, sub >> 1) * 8 + local;
		} else if (restir_data.ray_share == 4) {
			const int2 order[4] = int2[4](int2(0, 0), int2(1, 1), int2(1, 0), int2(0, 1));
			pos = block + local * 2 + order[restir_data.frame & 3];
		} else {
			pos = block + int2(local.x * 2 + ((local.y + restir_data.frame) & 1), sub * 8 + local.y);
		}

		return true;
	}
]],
	WORK_BLOCK
)
local HIT_RECORD_GLSL = [[
	uint index = (workgroup_id.y * workgroup_count.x + workgroup_id.x) * ]] .. HIT_SHADE_LOCAL_SIZE .. [[u + workgroup_thread_id.x;

	if (index >= radiance_hit_list.count) return;

	uint id = radiance_hit_list.ids[index];
	int2 size = image_size(diffuse_origin);
	uint pixel = id >> 1u;
	int2 pos = int2(int(pixel % uint(size.x)), int(pixel / uint(size.x)));
	bool reflected = (id & 1u) != 0u;
	uint4 a = diffuse_origin[pos];
	uint4 b = reflected ? specular_ray[pos] : diffuse_ray[pos];
	uint4 c = diffuse_hit[pos];
	uint4 s = specular_hit[pos];
	float3 origin = asfloat(a.xyz);
	float2 offset_z_roughness = unpackHalf2x16ToFloat(s.z);

	if (reflected) origin += float3(unpackHalf2x16ToFloat(c.w), offset_z_roughness.x);

	uint flags = reflected ? s.w : a.w;
	uint instance = flags >> 8u;
	uint primitive = reflected ? s.x : c.x;
	float2 barycentrics = unpackUnorm2x16ToFloat(reflected ? s.y : c.y);
	float3 dir = asfloat(b.xyz);
	float t = asfloat(b.w);
	radiance_hit_emission = (flags & RADIANCE_RAY_EMISSION) != 0u;
	radiance_hit_bounce = (flags & RADIANCE_RAY_BOUNCE) != 0u;
	scene_hit_coarse_alpha = (flags & RADIANCE_RAY_COARSE_ALPHA) != 0u;
	radiance_hit_world_cache = (flags & RADIANCE_RAY_COARSE_ALPHA) != 0u;
	radiance_hit_world_cache_indirect = true;
]]
local TRACE_RECORD_GLSL = [[
		#define RADIANCE_RAY_HIT 1u
		#define RADIANCE_RAY_EMISSION 2u
		#define RADIANCE_RAY_BOUNCE 4u
		#define RADIANCE_RAY_COARSE_ALPHA 8u
		#define RADIANCE_RAY_DIFFUSE 32u
		#define RADIANCE_RAY_GUIDED 64u
		#define RADIANCE_RAY_GUIDE_MIX 128u
	]]

local function candidate_glsl(emitter_candidates)
	return TRACE_GLSL .. "#define EMITTER_CANDIDATES " .. emitter_candidates .. "\n" .. scene_emitters.GetGLSL() .. scene_emitters.GetLightGLSL() .. SPECULAR_LOBE_GLSL .. scene_hits.GetDirectionGLSL() .. [[

			struct radiance_specular_ray {
				float3 V;
				float3 N;
				float3 geometric_N;
				float3 R;
				float3 origin;
				float roughness;
				float environment_roughness;
				bool lobe_below;
				bool sample_emitters;
			};

			radiance_specular_ray radiance_specular_setup(int2 pos, int2 gpos, float3 P, float3 N, float view_depth, float depth) {
				radiance_specular_ray ray;
				ray.V = normalize(restir_data.camera_position - P);
				ray.geometric_N = get_geometric_normal(gpos, P, depth, ray.V);
				ray.N = N;
				ray.roughness = radiance_specular_lobe_setup(gpos, P, ray.V, ray.geometric_N, view_depth, ray.N);
				ray.R = reflection_direction(ray.N, ray.V, ray.roughness, float2(restir_random(pos, 50u), restir_random(pos, 51u)), ray.environment_roughness);
				ray.lobe_below = dot(ray.N, ray.R) <= 0.0;
				ray.R = reflection_above(ray.geometric_N, reflection_above(ray.N, ray.R, 0.001), 0.01);
				// an emitter sample reads low across a broad lobe, where the rays find the large emitters well: a pixel chooses one estimator of the two, so the mean holds
				ray.sample_emitters = radiance_specular_samples_emitters(pos, ray.roughness);
				return ray;
			}

			float3 radiance_specular_origin(float3 P, float3 geometric_N, float view_depth) {
				return scene_escape_tessellation(P + geometric_N * (0.0002 + 0.0001 * view_depth), geometric_N, 0.1 * restir_data.view_scale);
			}

			float4 radiance_specular_finish(radiance_specular_ray ray, float3 radiance, float hit_t) {
				radiance = scene_radiance_through_air(radiance, ray.origin, ray.R, hit_t, SCENE_HIT_MAX_DISTANCE, ray.roughness > REFLECTION_MIRROR_THRESHOLD * 3.0 ? scene_hit_random(ray.origin + ray.R * hit_t, 0x53) : -1.0);

				if (ray.roughness > REFLECTION_MIRROR_THRESHOLD && hit_t < SCENE_HIT_MAX_DISTANCE) {
					radiance = reflection_limit_hit(radiance, radiance_specular_hit_limit());
				}

				float ray_weight = lerp(1.0, ray.lobe_below ? 0.0 : radiance_specular_weight(ray.N, ray.V, ray.roughness, ray.R), smoothstep(REFLECTION_MIRROR_THRESHOLD, REFLECTION_MIRROR_THRESHOLD * 3.0, ray.roughness));
				radiance *= ray_weight;

				if (any(isnan(radiance)) || any(isinf(radiance))) {
					radiance = float3(0.0);
					ray_weight = 0.0;
				}

				return float4(radiance, ray_weight);
			}

]]
end

local function dispatch_per_pixel(self, cmd, fb, desc)
	get_work_list(1)
	self:UpdateDescriptorSet(
		"storage_buffer",
		desc,
		BINDING_WORK_LIST,
		0,
		work_list.buffer,
		work_list.buffer:GetSize()
	)
	self:UploadConstants()

	if radiance.GetRayShare() == 1 then
		self.pipeline:DispatchForSize(cmd, fb.width, fb.height, 1, desc, self.dynamic_offsets)
		return
	end

	cmd:PipelineBarrier{
		srcStage = "compute",
		dstStage = {"compute", "draw_indirect"},
		memoryBarrier = true,
	}
	self.pipeline:DispatchIndirect(cmd, work_list.buffer, 4, desc, self.dynamic_offsets)
end

local function bind_scene(self, cmd, frame, desc)
	scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
	local emitters = scene_emitters.BuildActive(cmd)
	self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
end

local function pass_rays()
	return {
		Name = "radiance_rays",
		ComputePass = true,
		IsEnabled = function()
			return radiance.GetRayShare() > 1
		end,
		ColorFormat = {{"r8_unorm", {"restir_traced", "r"}}},
		FramebufferCount = 1,
		Scale = radiance.GetScale,
		StorageImages = {output("out_traced", "r8", "restir_traced", "writeonly")},
		StorageBuffers = {{binding_index = BINDING_WORK_LIST}},
		UniformBuffers = {restir_uniform(false)},
		OnDraw = function(self, cmd, fb, frame, desc)
			local buffer = get_work_list(math.ceil(fb.width / WORK_BLOCK) * math.ceil(fb.height / WORK_BLOCK) * 4)
			cmd:PipelineBarrier{
				srcStage = {"compute", "draw_indirect"},
				dstStage = "transfer",
				memoryBarrier = true,
			}
			cmd:FillBuffer(buffer, 0, 12, 0)
			cmd:FillBuffer(buffer, 12, 4, 1)
			cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_WORK_LIST, 0, buffer, buffer:GetSize())
			self:UploadConstants()
			self.pipeline:DispatchForSize(
				cmd,
				math.ceil(fb.width / 2),
				math.ceil(fb.height / 2),
				1,
				desc,
				self.dynamic_offsets
			)
		end,
		CustomDeclarations = [[
		]] .. WORK_LIST_GLSL,
		Shader = SURFACE_GLSL .. [[
			#define RESTIR_SETTLED_HISTORY 4.0

			groupshared uint s_full;
			groupshared uint s_edges;
			groupshared uint s_any;

			void main() {
				int2 size = image_size(out_traced);
				int2 local = int2(workgroup_thread_id.xy);
				int2 block = int2(workgroup_id.xy);

				if (all(local == int2(0))) {
					s_full = 0u;
					s_edges = 0u;
					s_any = 0u;
				}

				GroupMemoryBarrierWithGroupSync();
				bool full = false;
				bool inside = true;
				bool surface[4];
				float3 points[4];
				float3 normals[4];

				for (int i = 0; i < 4; i++) {
					int2 pos = block * ]] .. WORK_BLOCK .. [[ + local * 2 + int2(i & 1, i >> 1);
					surface[i] = false;
					points[i] = float3(0.0);
					normals[i] = float3(0.0);

					if (!is_screen_pos_in_bounds(pos, size)) {
						inside = false;
						continue;
					}

					int2 gpos;
					float3 P;
					float3 N;
					float view_depth;
					float depth;

					if (!restir_surface(pos, size, gpos, P, N, view_depth, depth)) continue;

					float3 G = restir_geometric_normal(gpos, P);
					surface[i] = true;
					points[i] = P;
					normals[i] = G;

					if (gbuffer_reflection_roughness(gpos) < restir_data.rays_smooth) full = true;

					if (restir_data.rays_disocclusion != 0) {
						int2 base;
						float4 weights;
						float4 plane;
						float tolerance;
						float moved;
						float2 position;

						if (!restir_history_taps(pos, gpos, P, G, size, base, weights, plane, tolerance, moved, position) || fetch_texel(TEXTURE(restir_data.accum_history_moments_tex), clamp(int2(floor(position + 0.5)), int2(0), size - 1), 0).x < RESTIR_SETTLED_HISTORY) full = true;
					}
				}

				bool straddles = false;

				for (int i = 1; i < 4 && inside; i++) {
					float3 offset = points[i] - points[0];
					straddles = straddles || surface[i] != surface[0] || surface[0] && (dot(normals[i], normals[0]) < 0.9 || abs(dot(offset, normals[0])) > 0.1 * length(offset));
				}

				if (full) atomic_or(s_full, 1u);

				if (straddles) atomic_add(s_edges, 1u);

				if (surface[0] || surface[1] || surface[2] || surface[3]) atomic_or(s_any, 1u);

				GroupMemoryBarrierWithGroupSync();
				bool block_full = s_full != 0u || restir_data.rays_edges > 0.0 && float(s_edges) > restir_data.rays_edges * 64.0;

				for (int i = 0; i < 4; i++) {
					int2 pos = block * ]] .. WORK_BLOCK .. [[ + local * 2 + int2(i & 1, i >> 1);

					if (is_screen_pos_in_bounds(pos, size)) out_traced[pos] = float4(block_full || restir_pattern_traces(pos) ? 1.0 : 0.0);
				}

				if (any(local != int2(0)) || s_any == 0u) return;

				uint count = block_full ? 4u : (restir_data.ray_share == 4 ? 1u : 2u);
				uint slot = atomic_add(radiance_work_list.count, count);

				for (uint k = 0u; k < count; k++) {
					radiance_work_list.items[slot + k] = uint(block.x) | (uint(block.y) << 12u) | (k << 24u) | (block_full ? 1u << 28u : 0u);
				}

				atomic_max(radiance_work_list.groups_x, min(slot + count, ]] .. WORK_ROW_GROUPS .. [[u));
				atomic_max(radiance_work_list.groups_y, (slot + count - 1u) / ]] .. WORK_ROW_GROUPS .. [[u + 1u);
			}
		]],
	}
end

local function pass_trace()
	return {
		Name = "radiance_trace",
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_uint", {"restir_trace_diffuse_origin", "rgb"}},
			{"r32g32b32a32_uint", {"restir_trace_diffuse_ray", "rgb"}},
			{"r32g32b32a32_uint", {"restir_trace_diffuse_hit", "rgb"}},
			{"r32g32b32a32_uint", {"restir_trace_specular_ray", "rgb"}},
			{"r32g32b32a32_uint", {"restir_trace_specular_hit", "rgb"}},
		},
		FramebufferCount = 1,
		Scale = radiance.GetScale,
		StorageImages = trace_record_images("writeonly"),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {
			{binding_index = BINDING_EMITTERS},
			{binding_index = BINDING_HIT_LIST},
			{binding_index = BINDING_WORK_LIST},
		},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = bind_scene,
		OnDraw = function(self, cmd, fb, frame, desc)
			local buffer = get_hit_list(fb.width * fb.height * 2)
			cmd:PipelineBarrier{
				srcStage = {"compute", "draw_indirect"},
				dstStage = "transfer",
				memoryBarrier = true,
			}
			cmd:FillBuffer(buffer, 0, 12, 0)
			cmd:FillBuffer(buffer, 12, 4, 1)
			cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_HIT_LIST, 0, buffer, buffer:GetSize())
			dispatch_per_pixel(self, cmd, fb, desc)
		end,
		CustomDeclarations = TRACE_RECORD_GLSL .. HIT_LIST_GLSL .. WORK_LIST_GLSL .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = candidate_glsl(2) .. WORK_POS_GLSL .. [[
			void radiance_append_hit(int2 pos, int2 size, uint ray) {
				uint slot = atomic_add(radiance_hit_list.count, 1u);

				if ((slot % ]] .. HIT_SHADE_LOCAL_SIZE .. [[u) == 0u) {
					uint group = slot / ]] .. HIT_SHADE_LOCAL_SIZE .. [[u;
					atomic_max(radiance_hit_list.groups_x, min(group + 1u, ]] .. HIT_SHADE_ROW_GROUPS .. [[u));
					atomic_max(radiance_hit_list.groups_y, group / ]] .. HIT_SHADE_ROW_GROUPS .. [[u + 1u);
				}

				radiance_hit_list.ids[slot] = uint(pos.y * size.x + pos.x) * 2u + ray;
			}

			void main() {
				int2 size = image_size(diffuse_origin);
				int2 pos;

				if (!restir_work_pos(pos) || !is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth) || !scene_hits_ready()) return;

				bool crease;
				float3 origin = restir_crease_ray_origin(gpos, P, N, view_depth, depth, crease);
				float3 geometric_N = normalize(origin - P);
				uint frame = uint(restir_data.frame);
				float2 xi = float2(0.5);

				// the noise tile repeats every 64 pixels: each tile copy takes its own random shift per frame, or pixels a tile apart take the same ray every frame and their shared error never averages out
				if (restir_data.blue_noise_tex >= 0) {
					uint3 tile_hash = pcg3d(uint3(uint2(pos / texture_size(TEXTURE(restir_data.blue_noise_tex), 0)), frame));
					xi = frac(blue_noise_texel(TEXTURE(restir_data.blue_noise_tex), pos).rg + float2(pcg_unorm(tile_hash.x), pcg_unorm(tile_hash.y)));
				}

				float3 dir = restir_cosine_direction(N, xi);
				float3 cone_axes[2] = float3[2](N, N);
				float cone_peaks[2] = float[2](0.0, 0.0);

				if (restir_data.guided > 0.0 && restir_data.history_valid != 0) {
					int2 taps[2] = int2[2](pos, clamp(pos + int2((float2(restir_random(pos, 45u), restir_random(pos, 46u)) * 2.0 - 1.0) * RESTIR_CONE_NEIGHBOUR_RADIUS), int2(0), size - 1));

					for (int k = 0; k < 2; k++) {
						float h_W;
						float h_M;
						int h_flags;
						restir_sample h = restir_load(restir_data.history_a_tex, restir_data.history_b_tex, restir_data.history_c_tex, taps[k], true, h_W, h_M, h_flags);

						if ((h.kind == RESTIR_SURFACE || h.kind == RESTIR_SKY) && h_W > 0.0) {
							cone_axes[k] = h.kind == RESTIR_SKY ? h.x : normalize(h.x - origin);

							if (dot(cone_axes[k], N) > 0.0) cone_peaks[k] = clamp((RESTIR_PI / h_W - RESTIR_CONE_MIN_PEAK) / (3.0 * RESTIR_CONE_MIN_PEAK), 0.0, 1.0);
						}
					}
				}

				float peak = max(cone_peaks[0], cone_peaks[1]);
				float guided_share = peak > 0.0 ? restir_data.guided : 0.0;
				float own_share = guided_share * cone_peaks[0] / max(cone_peaks[0] + cone_peaks[1], 1e-6);
				float pick = restir_random(pos, 40u);
				bool guided = pick < guided_share;

				if (guided) {
					float3 cone_axis = pick < own_share ? cone_axes[0] : cone_axes[1];
					float phi = 6.28318530718 * restir_random(pos, 41u);
					// sampled a hair inside the cone the pdf tests, or a direction on its rim can round outside it and lose the cone's density
					float cos_theta = 1.0 - restir_random(pos, 42u) * RESTIR_CONE_ONE_MINUS_COS * 0.999;
					float sin_theta = sqrt(max(1.0 - cos_theta * cos_theta, 0.0));
					float3 up = abs(cone_axis.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
					float3 T = normalize(cross(up, cone_axis));
					dir = normalize(T * (sin_theta * cos(phi)) + cross(cone_axis, T) * (sin_theta * sin(phi)) + cone_axis * cos_theta);
				} else {
					float below = dot(dir, geometric_N);

					if (below < 0.01) dir = normalize(dir + geometric_N * (0.01 - 2.0 * below));
				}

				float ray_cosine = dot(N, dir);
				bool traces_diffuse = ray_cosine > 0.0 && dot(dir, geometric_N) > 0.0;
				uint flags = RADIANCE_RAY_BOUNCE | RADIANCE_RAY_COARSE_ALPHA | (gi_data.emitter_count == 0 ? RADIANCE_RAY_EMISSION : 0u) | (traces_diffuse ? RADIANCE_RAY_DIFFUSE : 0u) | (guided ? RADIANCE_RAY_GUIDED : 0u) | (guided_share > 0.0 ? RADIANCE_RAY_GUIDE_MIX : 0u);
				float t = SCENE_HIT_MAX_DISTANCE;
				uint instance = 0u;
				uint primitive = 0u;
				float2 barycentrics = float2(0.0);
				float pdf = 1.0;

				if (traces_diffuse) {
					scene_hit_coarse_alpha = true;

					bool diffuse_hit = trace_scene_hit(origin, dir, 0.0, SCENE_HIT_MAX_DISTANCE, t, instance, primitive, barycentrics);

					if (air_grid_ray_crosses_wall(origin, geometric_N, normalize(restir_data.camera_position - P), distance(restir_data.camera_position, P), dir, t)) {
						flags &= ~RADIANCE_RAY_DIFFUSE;
					} else if (diffuse_hit) {
						flags |= RADIANCE_RAY_HIT;
						radiance_append_hit(pos, size, 0u);
					}

					pdf = (1.0 - guided_share) * max(ray_cosine, 1e-4) / RESTIR_PI + ((dot(dir, cone_axes[0]) >= 1.0 - RESTIR_CONE_ONE_MINUS_COS ? own_share : 0.0) + (dot(dir, cone_axes[1]) >= 1.0 - RESTIR_CONE_ONE_MINUS_COS ? guided_share - own_share : 0.0)) / (6.28318530718 * RESTIR_CONE_ONE_MINUS_COS * 0.999);
				}

				diffuse_origin[pos] = uint4(asuint(origin), flags | (instance << 8u));
				diffuse_ray[pos] = uint4(asuint(dir), asuint(t));
				uint diffuse_primitive = primitive;
				uint diffuse_barycentrics = packUnorm2x16(barycentrics);

				radiance_specular_ray specular = radiance_specular_setup(pos, gpos, P, N, view_depth, depth);
				// a pixel at a crease sits a hair behind one of its planes, and a reflection traced from there sees the other side of it: it starts where the diffuse rays do, off every plane it lies on. elsewhere the lift stays a hair, so mirrors keep contact
				specular.origin = crease ? origin : radiance_specular_origin(P, specular.geometric_N, view_depth);
				flags = (specular.sample_emitters ? 0u : RADIANCE_RAY_EMISSION) | (specular.roughness > REFLECTION_MIRROR_THRESHOLD * 3.0 ? RADIANCE_RAY_COARSE_ALPHA : 0u);
				scene_hit_coarse_alpha = (flags & RADIANCE_RAY_COARSE_ALPHA) != 0u;
				t = SCENE_HIT_MAX_DISTANCE;

				radiance_hit_mask = RADIANCE_REFLECTION_MASK;
				bool specular_traced = trace_scene_hit(specular.origin, specular.R, 0.0, SCENE_HIT_MAX_DISTANCE, t, instance, primitive, barycentrics);
				radiance_hit_mask = RADIANCE_REFLECTION_MASK ^ 0x80u;

				// a miss stores no distance, a negative one marks a ray that went out through a wall the air grid sealed
				if (air_grid_ray_crosses_wall(specular.origin, specular.geometric_N, normalize(restir_data.camera_position - P), distance(restir_data.camera_position, P), specular.R, t)) {
					t = -1.0;
				} else if (specular_traced) {
					flags |= RADIANCE_RAY_HIT;
					radiance_append_hit(pos, size, 1u);
				}

				float3 specular_offset = specular.origin - origin;
				diffuse_hit[pos] = uint4(diffuse_primitive, diffuse_barycentrics, asuint(pdf), packHalf2x16(specular_offset.xy));
				specular_ray[pos] = uint4(asuint(specular.R), asuint(t));
				specular_hit[pos] = uint4(primitive, packUnorm2x16(barycentrics), packHalf2x16(float2(specular_offset.z, specular.environment_roughness)), flags | (instance << 8u));
			}
		]],
	}
end

local function pass_hit_shade()
	return {
		Name = "radiance_hit_shade",
		ComputePass = true,
		-- the shaded light goes straight into the candidates' outputs, which read it at their own pixel before they overwrite it
		LocalSize = {x = HIT_SHADE_LOCAL_SIZE, y = 1, z = 1},
		StorageImages = list.extend(
			trace_record_images("readonly"),
			{
				input(
					"out_b",
					"rgba16f",
					"radiance_candidates",
					"restir_candidate_radiance",
					"writeonly"
				),
				input("out_c", "rgba16f", "radiance_candidates", "restir_candidate_normal", "writeonly"),
				input(
					"out_d",
					"rgba16f",
					"radiance_candidates",
					"restir_candidate_specular",
					"writeonly"
				),
			}
		),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {
			{binding_index = BINDING_EMITTERS},
			{binding_index = BINDING_HIT_LIST},
			{binding_index = BINDING_HIT_SUN},
		},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = function(self, cmd, frame, desc)
			bind_scene(self, cmd, frame, desc)
			bind_hit_list(self, desc)
		end,
		OnDraw = dispatch_hit_list,
		CustomDeclarations = TRACE_RECORD_GLSL .. HIT_LIST_GLSL .. hit_sun_glsl() .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = "#define SCENE_HIT_DEFER_SUN_SHADOW\n" .. candidate_glsl(2) .. [[
			void main() {
				]] .. HIT_RECORD_GLSL .. [[
				float3 L = shade_scene_hit(origin, dir, reflected ? offset_z_roughness.y : 1.0, t, instance, primitive, barycentrics);
				float3 tint = float3(1.0);

				if (reflected) {
					out_d[pos] = float4(radiance_store(L), 0.0);
				} else {
					scene_triangle tri = scene_hit_tri(instance, primitive);
					out_b[pos] = float4(radiance_store(restir_hit_sample(origin, dir, true, t, instance, primitive, barycentrics, false, L).L), 0.0);
					out_c[pos] = float4(dot(tri.normal, dir) > 0.0 ? -tri.normal : tri.normal, 0.0);
					tint = restir_hit_tint;
				}

				float3 sun_offset = scene_hit_deferred_sun_origin - (origin + dir * t);
				radiance_hit_sun[index * 2u] = uint4(packHalf2x16(tint.rg), packHalf2x16(float2(tint.b, sun_offset.z)), packHalf2x16(sun_offset.xy), 0u);
				radiance_hit_sun[index * 2u + 1u] = uint4(asuint(scene_hit_deferred_sun), 0u);
			}
		]],
	}
end

local function pass_hit_sun_shadow()
	return {
		Name = "radiance_hit_sun_shadow",
		ComputePass = true,
		LocalSize = {x = HIT_SHADE_LOCAL_SIZE, y = 1, z = 1},
		StorageImages = list.extend(
			trace_record_images("readonly"),
			{
				input("out_b", "rgba16f", "radiance_candidates", "restir_candidate_radiance"),
				input("out_d", "rgba16f", "radiance_candidates", "restir_candidate_specular"),
			}
		),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {
			{binding_index = BINDING_EMITTERS},
			{binding_index = BINDING_HIT_LIST},
			{binding_index = BINDING_HIT_SUN},
		},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = function(self, cmd, frame, desc)
			bind_scene(self, cmd, frame, desc)
			bind_hit_list(self, desc)
		end,
		OnDraw = dispatch_hit_list,
		CustomDeclarations = TRACE_RECORD_GLSL .. HIT_LIST_GLSL .. hit_sun_glsl() .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = candidate_glsl(2) .. [[
			void main() {
				]] .. HIT_RECORD_GLSL .. [[
				float3 sun = asfloat(radiance_hit_sun[index * 2u + 1u].xyz);

				if (all(sun == float3(0.0))) return;

				uint4 r1 = radiance_hit_sun[index * 2u];
				float3 sun_origin = origin + dir * t + float3(unpackHalf2x16ToFloat(r1.z), unpackHalf2x16ToFloat(r1.y).y);

				if (!scene_hit_visible(sun_origin, normalize(gi_data.sun_direction.xyz), SCENE_HIT_MAX_DISTANCE)) return;

				if (reflected) {
					out_d[pos] = float4(radiance_store(radiance_load(out_d[pos].rgb) + sun), 0.0);
					return;
				}

				float3 tint = float3(unpackHalf2x16ToFloat(r1.x), unpackHalf2x16ToFloat(r1.y).x);
				out_b[pos] = float4(radiance_store(max(radiance_load(out_b[pos].rgb) + tint * sun, float3(0.0))), 0.0);
			}
		]],
	}
end

local function pass_candidates()
	return {
		Name = "radiance_candidates",
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"restir_candidate_position", "rgb", 0.01}},
			{
				"r16g16b16a16_sfloat",
				{"restir_candidate_radiance", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r16g16b16a16_sfloat", {"restir_candidate_normal", "rgb"}},
			{
				"r16g16b16a16_sfloat",
				{"restir_candidate_specular", "rgba", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r32g32_sfloat", {"restir_candidate_distance", "rg"}},
			{"r16g16b16a16_sfloat", {"restir_candidate_specular_motion", "rgb"}},
		},
		FramebufferCount = 1,
		Scale = radiance.GetScale,
		StorageImages = list.extend(
			{
				output("out_a", "rgba32f", "restir_candidate_position", "writeonly"),
				output("out_b", "rgba16f", "restir_candidate_radiance"),
				output("out_c", "rgba16f", "restir_candidate_normal"),
				output("out_d", "rgba16f", "restir_candidate_specular"),
				output("out_e", "rg32f", "restir_candidate_distance", "writeonly"),
				output("out_f", "rgba16f", "restir_candidate_specular_motion", "writeonly"),
			},
			trace_record_images("readonly")
		),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}, {binding_index = BINDING_WORK_LIST}},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = bind_scene,
		OnDraw = function(self, cmd, fb, frame, desc)
			cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
			dispatch_per_pixel(self, cmd, fb, desc)
		end,
		CustomDeclarations = [[
		]] .. TRACE_RECORD_GLSL .. WORK_LIST_GLSL .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = candidate_glsl(2) .. WORK_POS_GLSL .. [[
			struct RadianceRaster { float bounds[7]; uint flags; float prev[12]; float local_size[3]; float thickness; };
			struct RadianceRasterRows_t { RadianceRaster r[]; }; typealias RadianceRasterRows = Ptr<RadianceRasterRows_t>;

			void main() {
				int2 size = image_size(out_a);
				int2 pos;

				if (!restir_work_pos(pos) || !is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth) || !scene_hits_ready()) {
					out_a[pos] = float4(0.0);
					out_b[pos] = float4(0.0);
					out_c[pos] = float4(0.0);
					out_d[pos] = float4(0.0);
					out_e[pos] = float4(0.0);
					out_f[pos] = float4(0.0);
					return;
				}

				uint4 diffuse_a = diffuse_origin[pos];
				float3 origin = asfloat(diffuse_a.xyz);
				uint flags = diffuse_a.w & 0xFFu;
				uint frame = uint(restir_data.frame);
				bool miss = false;
				restir_sample chosen = restir_sample(float3(0.0), float3(0.0), float3(0.0), RESTIR_EMPTY, float3(0.0));
				float chosen_target = 0.0;
				float w_sum = 0.0;
				float diffuse_t = 0.0;
				int emitter_count = gi_data.emitter_count;
				int emitter_triangles[EMITTER_CANDIDATES];
				float emitter_weights[EMITTER_CANDIDATES];
				float emitter_share = 1.0;

				float history = luminance(radiance_load_history(fetch_texel(TEXTURE(restir_data.accum_history_tex), pos, 0).rgb));
				// one ray's light is capped in exposed units, so a rare very bright find (a distant small emitter, a glint) cannot stand out of its neighbours and be spread into a disc by the reuse and the filter. a pixel over white by itself is capped as many times over its own light, or its ordinary samples would be cut too
				float ray_cap = restir_data.ray_clamp * max(history * get_exposure(), 1.0);

				if (emitter_count > 0 && restir_data.emitter_cutoff > 0.0) {
					if (restir_data.direct_light_tex != -1) history += fetch_texel(TEXTURE(restir_data.direct_light_tex), gpos, 0).a / get_previous_pre_exposure();

					if (history > 0.0) {
						float bound = emitter_bound(origin, N, 0.05) / RESTIR_PI;
						emitter_share = bound / (restir_data.emitter_cutoff * history);

						// a sample counts for the skipped ones too: it is drawn often enough that this alone cannot lift it over the ray's cap, which would take the light away
						if (restir_data.ray_clamp > 0.0) emitter_share = max(emitter_share, bound * get_exposure() / ray_cap);

						emitter_share = min(emitter_share, 1.0);
					}
				}

				bool have_emitters = emitter_count > 0 && restir_random(pos, 53u) < emitter_share && emitter_candidates(uint(pos.y * size.x + pos.x), frame, origin, N, 0.05, emitter_triangles, emitter_weights);

				if ((flags & RADIANCE_RAY_DIFFUSE) != 0u) {
					uint4 diffuse_b = diffuse_ray[pos];
					uint4 diffuse_c = diffuse_hit[pos];
					float3 dir = asfloat(diffuse_b.xyz);
					float t = asfloat(diffuse_b.w);
					miss = (flags & RADIANCE_RAY_HIT) == 0u;
					diffuse_t = miss ? SCENE_HIT_MAX_DISTANCE : t;

					if (miss) {
						chosen = restir_hit_sample(origin, dir, false, t, 0u, 0u, float2(0.0), false, float3(0.0));
					} else {
						chosen = restir_sample(origin + dir * t, out_c[pos].xyz, radiance_load(out_b[pos].rgb), RESTIR_SURFACE, float3(0.0));
					}

					chosen_target = luminance(chosen.L) * max(dot(N, dir), 1e-4);
					w_sum = chosen_target / asfloat(diffuse_c.z);
				}

				miss = miss && (flags & RADIANCE_RAY_GUIDED) == 0u;
				radiance_specular_ray specular = radiance_specular_setup(pos, gpos, P, N, view_depth, depth);
				uint4 specular_d = specular_hit[pos];
				specular.origin = origin + float3(unpackHalf2x16ToFloat(diffuse_hit[pos].w), unpackHalf2x16ToFloat(specular_d.z).x);
				bool specular_found = (specular_d.w & RADIANCE_RAY_HIT) != 0u;
				float specular_t = specular_found ? asfloat(specular_ray[pos].w) : SCENE_HIT_MAX_DISTANCE;
				bool specular_blocked = !specular_found && asfloat(specular_ray[pos].w) < 0.0;
				float3 specular_L = specular_found ? radiance_load(out_d[pos].rgb) : specular_blocked ? float3(0.0) : sample_environment_specular_lod(restir_data.env_tex, specular.R, specular.N, specular.environment_roughness, specular.roughness > REFLECTION_MIRROR_THRESHOLD ? 1.0 : 0.0);
					if (have_emitters) {
							float sum = 0.0;

							for (int k = 0; k < EMITTER_CANDIDATES; k++) {
								sum += emitter_weights[k];
							}

							float pick = emitter_random(uint(pos.y * size.x + pos.x), frame, 0x5bd1e995u).x * sum;
							int chosen_k = EMITTER_CANDIDATES - 1;
							float running = 0.0;

							for (int k = 0; k < EMITTER_CANDIDATES; k++) {
								running += emitter_weights[k];

								if (pick < running) {
									chosen_k = k;
									break;
								}
							}

							int emitter = int(uint(emitter_triangles[chosen_k]) | (uint(chosen_k) << 26u));
							float weight = sum > 0.0 ? sum / float(EMITTER_CANDIDATES) : 0.0;
							float3 point = weight > 0.0 ? emitter_candidate_point(uint(pos.y * size.x + pos.x), frame, emitter) : origin;
						float3 to_point = point - origin;
						float dist = length(to_point);
						float3 L_dir = to_point / max(dist, 1e-6);
						float cosine = dot(N, L_dir);

						if (weight > 0.0 && cosine > 0.0 && dist > 0.02 * restir_data.view_scale && scene_hit_visible(origin, L_dir, dist - 0.02 * restir_data.view_scale)) {
							int e = int(uint(emitter) & 0x03FFFFFFu);
							scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
							ray_material material = ray_materials[tri.material];
							float3 emitter_N = -tri.normal;

							if (dot(emitter_N, L_dir) > 0.0) emitter_N = -emitter_N;

							float3 L = ray_hit_emission(tri, ray_material_albedo(material, point), point, emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED, L_dir);

							if (restir_data.light_transmittance != 0) L *= get_light_transmittance(origin, L_dir, dist, 0.0, true, false);

							float target = luminance(L) * cosine;
							float w = target * weight / (max(emitter_luminance(e, tri), 1e-6) * max(cosine, 1e-3) * emitter_share);

							if (w > 0.0 && !isinf(w)) {
								w_sum += w;

								if (restir_random(pos, 1u) * w_sum < w) {
									float2 uv = emitter_random(uint(pos.y * size.x + pos.x), frame, uint(emitter) >> 26u).yz;

									if (uv.x + uv.y > 1.0) uv = 1.0 - uv;

									chosen = restir_sample(point, emitter_N, L, RESTIR_EMITTER, restir_emitter_id(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED, uv, dot(emitter_N, tri.normal) > 0.0));
									chosen_target = target;
								}
							}
						}
					}

				// scaling the light, its target and the weight sum together keeps the reservoir's weight
				float ray_estimate = w_sum / RESTIR_PI * get_exposure();

				if (restir_data.ray_clamp > 0.0 && ray_estimate > ray_cap) {
					float kept = ray_cap / ray_estimate;
					chosen.L *= kept;
					chosen_target *= kept;
					w_sum *= kept;
				}

				out_a[pos] = float4(restir_stored_x(chosen), w_sum);
				out_b[pos] = float4(radiance_store(chosen.L), radiance_store(float3(chosen_target)).x);
				out_c[pos] = float4(chosen.n, float(chosen.kind | (miss ? RESTIR_FLAG_MISS : 0) | ((flags & RADIANCE_RAY_GUIDE_MIX) != 0u ? RESTIR_FLAG_GUIDE_MIX : 0)));
				float4 specular_result = radiance_specular_finish(specular, specular_L, specular_t);
				out_d[pos] = float4(radiance_store(specular_result.rgb), specular_result.a);
				out_e[pos] = float4(specular_t, diffuse_t, 0.0, 0.0);
				float3 specular_motion = float3(0.0);

				if (restir_data.specular_hit_motion != 0 && specular_found) {
					scene_tlas_instance current = scene_tlas_instances[specular_d.w >> 8u];
					RadianceRasterRows raster = RadianceRasterRows(restir_data.raster_address);
					float prev[12] = raster.r[specular_d.w >> 8u].prev;
					float3x3 rotation = float3x3(current.m[0], current.m[1], current.m[2], current.m[4], current.m[5], current.m[6], current.m[8], current.m[9], current.m[10]);
					float3 hit_point = specular.origin + asfloat(specular_ray[pos].xyz) * specular_t;
					float3 local_point = mul(matrix_inverse(rotation), hit_point - float3(current.m[3], current.m[7], current.m[11]));
					float3 prev_point = float3(
						dot(float3(prev[0], prev[1], prev[2]), local_point) + prev[3],
						dot(float3(prev[4], prev[5], prev[6]), local_point) + prev[7],
						dot(float3(prev[8], prev[9], prev[10]), local_point) + prev[11]
					);
					specular_motion = hit_point - prev_point;
				}

				out_f[pos] = float4(specular_motion, 0.0);
			}
		]],
	}
end

local SPECULAR_EMITTER_GLSL = [[
	#define SPECULAR_EMITTER_MAX 5
	#define SPECULAR_EMITTER_RADIUS 12.0

	struct specular_receiver {
		float3 P;
		float3 N;
		float3 V;
		float roughness;
		float M;
	};

	// the density radiance_specular_setup draws a ray's direction at, per solid angle
	float specular_lobe_pdf(specular_receiver r, float3 dir) {
		float a = max(0.001, r.roughness * r.roughness);
		float NoV = max(dot(r.N, r.V), 1e-4);
		float G1 = 2.0 * NoV / (NoV + sqrt(a * a + (1.0 - a * a) * NoV * NoV));
		return G1 * D_GGXAlpha(a, max(dot(r.N, normalize(r.V + dir)), 0.0)) / (4.0 * NoV);
	}

	// the light an emitter point sends through a receiver's lobe, per unit of the emitter's area: the rays are averaged unweighted over the visible normal distribution, so it enters at that density of its direction
	float3 specular_emitter_value(specular_receiver r, float3 x, float3 n, float3 L, out float target) {
		float3 to_x = x - r.P;
		float d2 = dot(to_x, to_x);
		float3 dir = to_x * rsqrt(max(d2, 1e-12));
		float cos_e = -dot(n, dir);
		target = 0.0;

		if (cos_e <= 0.0 || dot(r.N, dir) <= 0.0 || d2 <= 1e-8) return float3(0.0);

		float3 value = L * (specular_lobe_pdf(r, dir) * radiance_specular_weight(r.N, r.V, r.roughness, dir) * cos_e / d2);
		target = luminance(value);

		if (!(target > 0.0) || isinf(target)) {
			target = 0.0;
			return float3(0.0);
		}

		return value;
	}

	// generalized balance heuristic over the reservoirs of several receivers, confidence as the weight of each: every sample's target at every receiver. the first receiver is the one resampled for
	void specular_emitter_combine(int count, float3 ids[SPECULAR_EMITTER_MAX], float Ws[SPECULAR_EMITTER_MAX], specular_receiver receivers[SPECULAR_EMITTER_MAX], int2 pos, uint stream, out float3 picked_id, out float W, out float3 picked_value, out float3 picked_x, out float total_M) {
		float w_sum = 0.0;
		float picked_target = 0.0;
		picked_id = float3(0.0);
		picked_value = float3(0.0);
		picked_x = float3(0.0);
		total_M = 0.0;

		for (int i = 0; i < count; i++) {
			total_M += receivers[i].M;

			if (!(Ws[i] > 0.0) || !scene_hit_exists(uint(ids[i].x), uint(ids[i].y))) continue;

			restir_sample s = restir_resolve(restir_sample(float3(0.0), float3(0.0), float3(0.0), RESTIR_EMITTER, ids[i]));
			scene_triangle tri = scene_hit_tri(uint(ids[i].x), uint(ids[i].y));
			float3 L = ray_hit_emission(tri, ray_material_albedo(ray_materials[tri.material], s.x), s.x, uint(ids[i].x), uint(ids[i].y), normalize(s.x - receivers[0].P));
			float target_here;
			float3 value = specular_emitter_value(receivers[0], s.x, s.n, L, target_here);

			if (!(target_here > 0.0)) continue;

			float own = 0.0;
			float denominator = 0.0;

			for (int j = 0; j < count; j++) {
				float target_j;
				specular_emitter_value(receivers[j], s.x, s.n, L, target_j);
				denominator += receivers[j].M * target_j;

				if (j == i) own = receivers[j].M * target_j;
			}

			float w = denominator > 0.0 ? own / denominator * target_here * Ws[i] : 0.0;

			if (!(w > 0.0) || isinf(w)) continue;

			w_sum += w;

			if (restir_random(pos, stream + uint(i)) * w_sum < w) {
				picked_target = target_here;
				picked_value = value;
				picked_x = s.x;
				picked_id = ids[i];
			}
		}

		W = picked_target > 0.0 ? w_sum / picked_target : 0.0;
		total_M = min(total_M, restir_data.max_history);
	}
]]

local function specular_emitter_pass(config)
	return {
		Name = config.Name,
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {config.Name .. "_sample", "rgb"}},
			{"r32g32b32a32_sfloat", {config.Name .. "_receiver", "rgb", 0.01}},
			{"r16g16b16a16_sfloat", {config.Name .. "_normal", "rgb"}},
		},
		FramebufferCount = config.FramebufferCount,
		Scale = radiance.GetScale,
		StorageImages = list.extend(
			{
				output("out_sample", "rgba32f", config.Name .. "_sample", "writeonly"),
				output("out_receiver", "rgba32f", config.Name .. "_receiver", "writeonly"),
				output("out_normal", "rgba16f", config.Name .. "_normal", "writeonly"),
			},
			config.StorageImages
		),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}, {binding_index = BINDING_WORK_LIST}},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = bind_scene,
		OnDraw = function(self, cmd, fb, frame, desc)
			cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
			dispatch_per_pixel(self, cmd, fb, desc)
		end,
		CustomDeclarations = [[
		]] .. config.declarations .. WORK_LIST_GLSL .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = candidate_glsl(config.emitter_candidates) .. WORK_POS_GLSL .. SPECULAR_EMITTER_GLSL .. [[
			void main() {
				int2 size = image_size(out_sample);
				int2 pos;

				if (!restir_work_pos(pos) || !is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;
				radiance_specular_ray specular;
				bool receives = restir_surface(pos, size, gpos, P, N, view_depth, depth) && scene_hits_ready();

				if (receives) {
					specular = radiance_specular_setup(pos, gpos, P, N, view_depth, depth);
					receives = radiance_specular_emitter_share(specular.roughness) > 0.0;
				}

				if (!receives) {
					out_sample[pos] = float4(0.0);
					out_receiver[pos] = float4(0.0);
					out_normal[pos] = float4(0.0);
					return;
				}

				float3 origin = radiance_specular_origin(P, specular.geometric_N, view_depth);
				float3 ids[SPECULAR_EMITTER_MAX];
				float Ws[SPECULAR_EMITTER_MAX];
				specular_receiver receivers[SPECULAR_EMITTER_MAX];
				int count = 1;
				receivers[0] = specular_receiver(P, specular.N, specular.V, specular.roughness, 1.0);
				ids[0] = float3(0.0);
				Ws[0] = 0.0;
				]] .. config.gather .. [[

				float3 picked_id;
				float W;
				float3 picked_value;
				float3 picked_x;
				float total_M;
				specular_emitter_combine(count, ids, Ws, receivers, pos, ]] .. config.stream .. [[u, picked_id, W, picked_value, picked_x, total_M);
				]] .. config.finish .. [[
			}
		]],
	}
end

-- the pixel's emitter candidates: one picked by the tree, and the emitter its specular ray hit, weighed by both ways of finding them so a lobe's peak is never a rare tree pick. then resampled with last frame's reservoir where it reprojects
local function pass_specular_emitters()
	return specular_emitter_pass{
		Name = "radiance_specular_emitters",
		FramebufferCount = 1,
		emitter_candidates = 1,
		stream = 80,
		StorageImages = trace_record_images("readonly"),
		declarations = TRACE_RECORD_GLSL,
		gather = [[
				uint index = uint(pos.y * size.x + pos.x);
				uint frame = uint(restir_data.frame);
				float w_sum = 0.0;
				float chosen_target = 0.0;
				int triangles[EMITTER_CANDIDATES];
				float weights[EMITTER_CANDIDATES];
				uint4 lobe = specular_hit[pos];
				int lobe_emitter = !specular.lobe_below && (lobe.w & RADIANCE_RAY_HIT) != 0u ? emitter_of(lobe.w >> 8u, lobe.x) : -1;
				bool tree = emitter_candidates(index, frame, origin, specular.N, 0.05, triangles, weights);

				for (int k = 0; k <= EMITTER_CANDIDATES; k++) {
					int e;
					float2 uv;
					float tree_pdf;

					if (k == EMITTER_CANDIDATES) {
						if (lobe_emitter < 0) continue;

						e = lobe_emitter;
						uv = unpackUnorm2x16ToFloat(lobe.y);
						tree_pdf = emitter_tree_pdf(e, origin, specular.N, 0.05);
					} else {
						if (!tree || !(weights[k] > 0.0)) continue;

						e = triangles[k];
						uv = emitter_random(index, frame, uint(k)).yz;

						if (uv.x + uv.y > 1.0) uv = 1.0 - uv;

						tree_pdf = emitter_target(e, uv, origin, specular.N, 0.05) * emitter_power(e) / weights[k];
					}

					uint instance = emitter_instance(e);
					uint primitive = emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED;
					scene_triangle tri = scene_hit_tri(instance, primitive);
					float3 x = tri.v0 + tri.e1 * uv.x + tri.e2 * uv.y;
					float3 dir = normalize(x - origin);
					float3 n = dot(tri.normal, dir) > 0.0 ? -tri.normal : tri.normal;
					float3 L = ray_hit_emission(tri, ray_material_albedo(ray_materials[tri.material], x), x, instance, primitive, dir);
					float target;
					specular_emitter_value(receivers[0], x, n, L, target);
					float3 to_x = x - P;
					float d2 = dot(to_x, to_x);
					// balance heuristic over the tree's picks, uniform on the triangle, and the lobe's ray, both per unit of emitter area
					float source_pdf = float(EMITTER_CANDIDATES) * tree_pdf / (0.5 * length(cross(tri.e1, tri.e2))) + specular_lobe_pdf(receivers[0], to_x * rsqrt(d2)) * max(-dot(n, to_x), 0.0) * rsqrt(d2) / d2;
					float w = target / source_pdf;

					if (!(w > 0.0) || isinf(w)) continue;

					w_sum += w;

					if (emitter_random(index, frame, 0x68e31da4u + uint(k)).w * w_sum < w) {
						ids[0] = restir_emitter_id(instance, primitive, uv, dot(n, tri.normal) > 0.0);
						chosen_target = target;
					}
				}

				Ws[0] = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;

				int2 base;
				float4 tap_weights;
				float4 plane;
				float tolerance;
				float moved;
				float2 position;

				if (restir_data.history_valid != 0 && restir_history_taps(pos, gpos, P, restir_geometric_normal(gpos, P), size, base, tap_weights, plane, tolerance, moved, position)) {
					int2 q = clamp(int2(floor(position + 0.5)), int2(0), size - 1);
					float4 a = fetch_texel(TEXTURE(restir_data.specular_history_a_tex), q, 0);
					float4 b = fetch_texel(TEXTURE(restir_data.specular_history_b_tex), q, 0);
					float4 c = fetch_texel(TEXTURE(restir_data.specular_history_c_tex), q, 0);

					if (b.w > 0.0 && a.w >= 0.0 && dot(c.xyz, specular.N) >= 0.5) {
						float3 previous_camera = -(mul(restir_data.prev_view[3].xyz, transpose(float3x3(restir_data.prev_view))));
						ids[1] = a.xyz;
						Ws[1] = a.w;
						receivers[1] = specular_receiver(b.xyz, normalize(c.xyz), normalize(previous_camera - b.xyz), c.w, b.w);
						count = 2;
					}
				}
]],
		finish = [[
				out_sample[pos] = float4(picked_id, W);
				out_receiver[pos] = float4(P, total_M);
				out_normal[pos] = float4(specular.N, specular.roughness);
]],
	}
end

-- neighbours' reservoirs of this frame, then one shadow ray for the pick: a hidden one is not passed on. this is next frame's history
local function pass_specular_emitters_spatial()
	return specular_emitter_pass{
		Name = "radiance_specular_emitters_spatial",
		FramebufferCount = 2,
		emitter_candidates = 2,
		stream = 90,
		StorageImages = {
			input(
				"candidate_specular",
				"rgba16f",
				"radiance_candidates",
				"restir_candidate_specular"
			),
		},
		declarations = "",
		gather = [[
				float4 own = fetch_texel(TEXTURE(restir_data.specular_emitters_a_tex), pos, 0);
				ids[0] = own.xyz;
				Ws[0] = own.w;
				receivers[0].M = max(fetch_texel(TEXTURE(restir_data.specular_emitters_b_tex), pos, 0).w, 1.0);

				for (int t = 1; t < SPECULAR_EMITTER_MAX; t++) {
					int2 tap = pos + int2((float2(restir_random(pos, 60u + uint(t)), restir_random(pos, 70u + uint(t))) * 2.0 - 1.0) * SPECULAR_EMITTER_RADIUS);

					if (all(tap == pos) || any((tap < int2(0))) || any((tap >= size))) continue;

					float4 a = fetch_texel(TEXTURE(restir_data.specular_emitters_a_tex), tap, 0);
					float4 b = fetch_texel(TEXTURE(restir_data.specular_emitters_b_tex), tap, 0);
					float4 c = fetch_texel(TEXTURE(restir_data.specular_emitters_c_tex), tap, 0);

					if (!(b.w > 0.0) || !(a.w >= 0.0) || dot(c.xyz, specular.N) < 0.8 || abs(dot(b.xyz - P, specular.geometric_N)) > 0.05 * view_depth) continue;

					ids[count] = a.xyz;
					Ws[count] = a.w;
					receivers[count] = specular_receiver(b.xyz, normalize(c.xyz), normalize(restir_data.camera_position - b.xyz), c.w, b.w);
					count++;
				}
]],
		finish = [[
				float3 to_x = picked_x - origin;
				float dist = length(to_x);

				if (W > 0.0 && (dist <= 0.02 * restir_data.view_scale || dot(specular.geometric_N, to_x) <= 0.0 || !scene_hit_visible(origin, to_x / dist, dist - 0.02 * restir_data.view_scale))) W = 0.0;

				out_sample[pos] = float4(picked_id, W);
				out_receiver[pos] = float4(P, total_M);
				out_normal[pos] = float4(specular.N, specular.roughness);

				if (!specular.sample_emitters || !(W > 0.0)) return;

				float3 estimate = picked_value * W;

				if (restir_data.light_transmittance != 0) estimate *= get_light_transmittance(origin, to_x / dist, dist, 0.0, true, false);

				if (any(isnan(estimate)) || any(isinf(estimate))) return;

				float4 result = candidate_specular[pos];
				candidate_specular[pos] = float4(radiance_store(radiance_load(result.rgb) + radiance_specular_weighted_estimate(estimate, result.a, specular.N, specular.V, specular.roughness)), result.a);
]],
	}
end

local function pass_temporal()
	return {
		Name = "radiance_temporal",
		ComputePass = true,
		ColorFormat = {
			{"r32g32b32a32_sfloat", {"restir_reservoir_position", "rgb", 0.01}},
			{
				"r16g16b16a16_sfloat",
				{"restir_reservoir_radiance", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r16g16b16a16_sfloat", {"restir_reservoir_normal", "rgb"}},
			{"r16g16b16a16_sfloat", {"restir_geometry", "rgb"}},
			{"r32g32b32a32_sfloat", {"restir_receiver", "rgb", 0.01}},
			{"r16g16b16a16_sfloat", {"restir_geometric_normal", "rgb"}},
		},
		FramebufferCount = 2,
		Scale = radiance.GetScale,
		StorageImages = {
			output("out_a", "rgba32f", "restir_reservoir_position", "writeonly"),
			output("out_b", "rgba16f", "restir_reservoir_radiance", "writeonly"),
			output("out_c", "rgba16f", "restir_reservoir_normal", "writeonly"),
			output("out_geometry", "rgba16f", "restir_geometry", "writeonly"),
			output("out_receiver", "rgba32f", "restir_receiver", "writeonly"),
			output("out_geometric_normal", "rgba16f", "restir_geometric_normal", "writeonly"),
		},
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = function(self, cmd, frame, desc)
			scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
		end,
		CustomDeclarations = [[
		]] .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS),
		Shader = TRACE_GLSL .. [[

			groupshared float restir_group_contribution[64];

			void main() {
				radiance_hit_emission = gi_data.emitter_count == 0;
				int2 pos = get_screen_pos();
				int2 size = image_size(out_a);
				restir_sample chosen = restir_sample(float3(0.0), float3(0.0), float3(0.0), RESTIR_EMPTY, float3(0.0));
				restir_sample fresh = chosen;
				float W = 0.0;
				float fresh_W = 0.0;
				float M = 0.0;
				int flags = 0;
				bool had_history = false;
				float contribution = 0.0;
				float3 receiver = float3(0.0);
				bool kept = false;
				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;
				bool surface = is_screen_pos_in_bounds(pos, size) && restir_surface(pos, size, gpos, P, N, view_depth, depth) && scene_hits_ready();

				if (surface) {
					float3 G = restir_geometric_normal(gpos, P);
					uint frame = uint(restir_data.frame);
					bool traces = restir_traces(pos);
					bool miss = false;
					float chosen_target = 0.0;
					float w_sum = 0.0;

					int candidate_flags = 0;

					if (traces) {
						float4 candidate_a = fetch_texel(TEXTURE(restir_data.candidate_a_tex), pos, 0);
						float4 candidate_b = fetch_texel(TEXTURE(restir_data.candidate_b_tex), pos, 0);
						float4 candidate_c = fetch_texel(TEXTURE(restir_data.candidate_c_tex), pos, 0);
						candidate_flags = int(candidate_c.w + 0.5);
						chosen = restir_resolve(restir_sample(candidate_a.xyz, candidate_c.xyz, radiance_load(candidate_b.rgb), candidate_flags & 3, candidate_a.xyz));
						w_sum = candidate_a.w;
						chosen_target = radiance_load(float3(candidate_b.w)).x;
						miss = (candidate_flags & RESTIR_FLAG_MISS) != 0;
					}

					// the candidates weighed their sample from the lifted ray origin, history and neighbours weigh from the surface point: mixing the two targets darkens creases, where near hit points look different from each
					if (traces) {
						float3 fresh_dir;
						float fresh_dist;
						float target_here = luminance(chosen.L) * restir_receiver_cosine(chosen, P, N, fresh_dir, fresh_dist);
						w_sum = chosen_target > 0.0 ? w_sum * target_here / chosen_target : 0.0;
						chosen_target = target_here;
					}

					fresh = chosen;
					fresh_W = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;
					// a pixel that traced nothing this frame enters the resampling with no confidence, its history keeps all the weight
					M = traces ? 1.0 : 0.0;
					flags = traces ? RESTIR_FLAG_TRACED | (miss ? RESTIR_FLAG_MISS : 0) | (candidate_flags & RESTIR_FLAG_GUIDE_MIX) : 0;
					float change_age = restir_data.changed_light_count > 0 || restir_data.lights_changed != 0 ? restir_light_change_age(restir_ray_origin(gpos, P, N, view_depth, depth), luminance(radiance_load_history(fetch_texel(TEXTURE(restir_data.accum_history_tex), pos, 0).rgb))) : RESTIR_NO_CHANGE;
					bool light_changed = change_age < RESTIR_NO_CHANGE;

					// the age rides above the flags in the half float channel, which holds integers up to 2048 exactly
					if (light_changed) flags |= RESTIR_FLAG_LIGHT_CHANGED | (int(min(change_age, RESTIR_CHANGE_AGE_LIMIT)) << 7);
					int2 base;
					float4 weights;

					float4 plane;
					float tolerance;

					float moved;
					float2 position;

					bool history = restir_data.temporal != 0 && restir_history_taps(pos, gpos, P, G, size, base, weights, plane, tolerance, moved, position);
					int2 q = int2(0);

					if (history) {
						float pick = restir_random(pos, 2u) * dot(weights, float4(1.0));
						int tap = 3;

						for (int i = 0; i < 3; i++) {
							pick -= weights[i];

							if (pick < 0.0) {
								tap = i;
								break;
							}
						}

						while (tap > 0 && weights[tap] <= 0.0) tap--;

						q = base + int2(tap & 1, tap >> 1);
						// permutation sampling: the frame swaps reservoirs with a neighbour, so a lucky sample does not sit in one spot for its whole history
						int2 permuted = q ^ int2(int(frame) & 1, (int(frame) >> 1) & 1);

						// only with a new sample to weigh against: alone, a neighbour's hit point beside a crease enters with its full reconnection jacobian and sits there as a dot
						if (traces && restir_data.permutation != 0 && restir_history_matches(permuted, size, G, plane, tolerance)) q = permuted;
					} else if (restir_data.temporal != 0) {
						history = restir_history_search(position, size, G, plane, tolerance, q);
					}

					had_history = history;

					if (history) {
						float h_W;
						float h_M;
						int h_flags;
						restir_sample h = restir_resolve(restir_load(restir_data.history_a_tex, restir_data.history_b_tex, restir_data.history_c_tex, q, true, h_W, h_M, h_flags));
						// a sample carried along with the motion for its whole history draws a streak, so a moving pixel keeps a shorter one
						h_M = min(h_M, restir_data.max_history / (1.0 + moved));
						float3 h_dir;
						float h_dist;
						float h_cosine = restir_receiver_cosine(h, P, N, h_dir, h_dist);
						float3 h_receiver = fetch_texel(TEXTURE(restir_data.history_receiver_tex), q, 0).xyz;

						if (h.kind == RESTIR_EMITTER) h_W *= restir_emitter_area_factor(h, h_receiver);
						float3 h_normal = fetch_texel(TEXTURE(restir_data.history_geometry_tex), q, 0).xyz;

						if (restir_data.validation != 0 && h.kind != RESTIR_EMPTY && h_M > 1.0 && ((pos.x + pos.y * 2 + int(frame)) & 3) == 0) {
							// retraced from where the sample was found: from this frame's screen pixel it often lands on another leaf or edge and the history is thrown away
							bool h_miss;
							float3 h_origin = h_receiver + h_normal * (0.01 * restir_data.view_scale + 0.001 * view_depth);
							float3 to_h = h.kind == RESTIR_SKY ? h.x : normalize(h.x - h_origin);
							restir_sample retraced = restir_trace(h_origin, to_h, h.kind == RESTIR_EMITTER, h_miss);
							bool moved = retraced.kind != h.kind || (restir_is_point(h.kind) && distance(retraced.x, h.x) > 0.05 * distance(h.x, h_origin) + 0.02);
							float ratio = max(luminance(retraced.L), luminance(h.L)) / max(min(luminance(retraced.L), luminance(h.L)), 1e-6);

							if (ratio > 4.0) flags |= RESTIR_FLAG_CHANGED;

							if (moved || ratio > 4.0) h_M = 0.0;
						}

						float h_target = luminance(h.L) * h_cosine;

						// a sample keeps the light it was found with, and the bounces keep growing for a while after a light changed: the reservoirs stay fresh through all of it, the denoiser does the averaging
						if (light_changed || restir_data.history_cap < 1e9) h_M = min(h_M, 1.0);
						float h_jacobian = restir_jacobian(h, P, h_receiver);

						// on a frame without a new sample the reservoir and the receiver it was found from are kept as they are, so the next traced frame reconnects it once against a new sample to weigh it by. reconnecting it every frame without one lets the receiver's jitter multiply into W unchecked (dots at creases)
						if (!traces && h.kind != RESTIR_EMPTY && h_M > 0.0) {
							chosen = h;
							chosen_target = h_target;
							W = h_W;
							M = h_M;
							receiver = h_receiver;
							kept = true;
						} else if (h.kind != RESTIR_EMPTY && h_M > 0.0) {
							// balance heuristic weights, not sample counts: with the receiver jittering, counts let a hit point next to it ratchet its weight up
							float3 unused_dir;
							float unused_dist;
							float fresh_there = h_M * luminance(chosen.L) * restir_receiver_cosine(chosen, h_receiver, h_normal, unused_dir, unused_dist) * restir_jacobian(chosen, h_receiver, P);

							float fresh_target = M * chosen_target;
							w_sum *= fresh_target + fresh_there > 0.0 ? fresh_target / (fresh_target + fresh_there) : 1.0;

							if (h_target > 0.0 && h_jacobian > 0.0 && h_jacobian < 1e20) {
								float history_there = h_M * luminance(h.L) * restir_receiver_cosine(h, h_receiver, h_normal, unused_dir, unused_dist) / h_jacobian;
								float w = history_there / (M * h_target + history_there) * h_target * h_jacobian * h_W;
								w_sum += w;

								if (restir_random(pos, 3u) * w_sum < w) {
									chosen = h;
									chosen_target = h_target;
								}
							}

							M += h_M;
						}
					}

					if (!kept) W = chosen_target > 0.0 ? w_sum / chosen_target : 0.0;
					contribution = chosen_target * W;
				}

				// boiling filter: a reservoir far above its group is a sample the reuse blew up, it falls back to this frame's own sample
				float group_sum = 0.0;
				float group_count = 0.0;
				restir_group_contribution[workgroup_thread_index] = contribution;
				GroupMemoryBarrierWithGroupSync();

				for (int i = 0; i < 64; i++) {
					float c = restir_group_contribution[i];

					if (c > 0.0) {
						group_sum += c;
						group_count += 1.0;
					}
				}

				if (restir_data.boiling_filter > 0.0 && M > 1.0 && fresh.kind != RESTIR_EMPTY && contribution * group_count > restir_data.boiling_filter * group_sum) {
					chosen = fresh;
					W = fresh_W;
					M = 1.0;
				}

				if (!is_screen_pos_in_bounds(pos, size)) return;

				if (!surface) {
					out_a[pos] = float4(0.0);
					out_b[pos] = float4(0.0);
					out_c[pos] = float4(0.0);
					out_geometry[pos] = float4(0.0, 0.0, 0.0, RESTIR_SKY_DEPTH);
					out_receiver[pos] = float4(0.0);
					out_geometric_normal[pos] = float4(0.0);
					return;
				}

				out_a[pos] = float4(restir_stored_x(chosen), W);
				out_b[pos] = float4(radiance_store(chosen.L), M);
				out_c[pos] = float4(chosen.n, float(chosen.kind | flags));
				out_geometry[pos] = float4(N, view_depth);
				// w: whether the pixel had a history to resample, which a short one from moving fast still is
				out_receiver[pos] = float4(kept ? receiver : P, had_history ? 1.0 : 0.0);
				out_geometric_normal[pos] = float4(restir_geometric_normal(gpos, P), 0.0);
			}
		]],
	}
end

local function pass_spatial()
	return {
		Name = "radiance_spatial",
		ComputePass = true,
		ColorFormat = {
			{
				"r16g16b16a16_sfloat",
				{"restir_raw", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r32g32b32a32_sfloat", {"restir_spatial_position", "rgb", 0.01}},
			{
				"r16g16b16a16_sfloat",
				{"restir_spatial_radiance", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r16g16b16a16_sfloat", {"restir_spatial_normal", "rgb"}},
			{"r32g32b32a32_sfloat", {"restir_spatial_receiver", "rgb", 0.01}},
			{
				"r16g16b16a16_sfloat",
				{"restir_raw_effective", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{
				"r16g16b16a16_sfloat",
				{"restir_raw_specular", "rgba", post_source.PRE_EXPOSURE_HEADROOM},
			},
		},
		FramebufferCount = 1,
		Scale = radiance.GetScale,
		StorageImages = {
			output("out_raw", "rgba16f", "restir_raw", "writeonly"),
			output("out_a", "rgba32f", "restir_spatial_position", "writeonly"),
			output("out_b", "rgba16f", "restir_spatial_radiance", "writeonly"),
			output("out_c", "rgba16f", "restir_spatial_normal", "writeonly"),
			output("out_receiver", "rgba32f", "restir_spatial_receiver", "writeonly"),
			output("out_effective", "rgba16f", "restir_raw_effective", "writeonly"),
			output("out_specular", "rgba16f", "restir_raw_specular", "writeonly"),
		},
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = function(self, cmd, frame, desc)
			scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
		end,
		CustomDeclarations = [[
		]] .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS),
		Shader = NO_DECALS_GLSL .. glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. SURFACE_GLSL .. ibl.GetEnvironmentGLSLCode() .. post_source.GetPreExposureGLSL("restir_data") .. atmosphere.GetGLSLDefines("restir_data", "restir_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("restir_data") .. RESOLVE_GLSL .. SPECULAR_LOBE_GLSL .. sheen.common .. [[
			struct restir_diffuse {
				float3 albedo;
				float roughness;
				float3 sheen_color;
				float sheen;
				float sheen_roughness;
				float3 N;
				float3 V;
				float NoV;
			};

			// what the lighting multiplies the irradiance by: the diffuse layer's and the sheen's response to uniform light
			float3 restir_diffuse_response(restir_diffuse s) {
				float3 diffuse = EON_directional_albedo(s.albedo, s.roughness, s.NoV);

				if (s.sheen <= 0.0) return diffuse;

				float lobe_albedo = get_sheen_albedo(s.NoV, s.sheen_roughness);
				return diffuse * (1.0 - s.sheen * lobe_albedo) + s.sheen_color * lobe_albedo;
			}

			// the same for light from one direction
			float3 restir_diffuse_brdf(restir_diffuse s, float3 L, float NoL) {
				float3 diffuse = Fd_EON(s.albedo, s.roughness, NoL, s.NoV, dot(L, s.V));

				if (s.sheen <= 0.0) return diffuse;

				float below = 1.0 - s.sheen * max(get_sheen_albedo(s.NoV, s.sheen_roughness), get_sheen_albedo(NoL, s.sheen_roughness));
				return diffuse * max(below, 0.0) + s.sheen_color * (D_Charlie(s.sheen_roughness, saturate(dot(s.N, normalize(s.V + L)))) * V_Neubelt(s.NoV, NoL));
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_raw);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth)) {
					out_raw[pos] = float4(0.0, 0.0, 0.0, 1.0);
					out_effective[pos] = float4(0.0, 0.0, 0.0, 1.0);
					out_specular[pos] = float4(0.0);
					out_a[pos] = float4(0.0);
					out_b[pos] = float4(0.0);
					out_c[pos] = float4(0.0);
					out_receiver[pos] = float4(0.0);
					return;
				}

				float W;
				float M;
				int flags;
				restir_sample own = restir_resolve(restir_load(restir_data.reservoir_a_tex, restir_data.reservoir_b_tex, restir_data.reservoir_c_tex, pos, false, W, M, flags));
				float3 dir;
				float dist;
				float own_cosine = restir_receiver_cosine(own, P, N, dir, dist);
				float own_target = luminance(own.L) * own_cosine;
				float3 irradiance = own.L * (own_cosine * W);
				// the lighting multiplies the irradiance by the surface's response to uniform light, each sample knows where its light came from: backscatter toward the camera reflects up to twice that, and a sheen shines for the light from the side
				float3 V = normalize(restir_data.camera_position - P);
				restir_diffuse surface;
				surface.albedo = gbuffer_albedo(gpos);
				surface.roughness = gbuffer_diffuse_roughness(gpos);
				surface.sheen = gbuffer_sheen(gpos);
				surface.sheen_roughness = gbuffer_sheen_roughness(gpos);
				surface.sheen_color = surface.sheen * surface.albedo / max(max(surface.albedo.r, max(surface.albedo.g, surface.albedo.b)), 0.001);
				surface.N = N;
				surface.V = V;
				surface.NoV = max(dot(N, V), 1e-4);
				float3 response = max(restir_diffuse_response(surface), float3(1e-4));
				bool weigh = all((response > float3(1e-3)));
				float3 effective = weigh && own_cosine > 0.0 ? irradiance * restir_diffuse_brdf(surface, dir, own_cosine) * RESTIR_PI / response : irradiance;
				// the specular ray's hits are clamped against fireflies, and what the clamp cuts off comes from this pixel's reservoir instead: weighed by the lobe rather than the cosine it estimates the same light over the lobe, and drawn by light it finds the bright things that the ray hits rarely. clamped part plus cut part is the whole, so the mean holds without the ray's speckle. the neighbours would lower its noise a little, but carrying the lobe through their loop costs the pass a quarter of its occupancy
				float3 specular_N = N;
				float specular_roughness = 0.0;
				bool specular_clipped = false;
				float specular_limit = 1e30;
				bool specular_emission_sampled = false;

				if (restir_data.specular_reuse != 0 && (flags & RESTIR_FLAG_TRACED) != 0) {
					specular_roughness = radiance_specular_lobe_setup(gpos, P, V, get_geometric_normal(gpos, P, depth, V), view_depth, specular_N);
					specular_clipped = specular_roughness > REFLECTION_MIRROR_THRESHOLD;
					specular_limit = radiance_specular_hit_limit();
					specular_emission_sampled = radiance_specular_samples_emitters(pos, specular_roughness);
				}

				float3 specular_excess = specular_clipped && own_cosine > 0.0 ? radiance_specular_clipped(own, specular_limit, specular_emission_sampled) * (radiance_specular_lobe(specular_N, V, specular_roughness, dir) * W) : float3(0.0);
				restir_sample picked = own;
				float picked_target = own_target;
				float picked_sum = 0.0;
				float picked_M = M;
				bool picked_own = true;
				float picked_W = W;

				// pairwise mis: neighbours get little say over light only this pixel can find (the wall beside it in a crease)
				if (restir_data.spatial != 0 && scene_hits_ready()) {
					float3 origin = restir_ray_origin(gpos, P, N, view_depth, depth);
					float turn = restir_random(pos, 4u) * 6.28318530718;
					float plane_tolerance = 0.01 + 0.02 * view_depth;
					// a disoccluded pixel has only its own fresh sample and nothing for the denoiser to average, it reuses more neighbours. a moving one keeps a short history and does not: the whole screen moves and the pass would cost four times as much
					int count = fetch_texel(TEXTURE(restir_data.receiver_tex), pos, 0).w > 0.0 ? restir_data.spatial_samples : max(restir_data.spatial_samples, restir_data.disocclusion_samples);
					float k = float(count);
					float own_weight = 0.0;
					float valid = 0.0;
					float3 neighbours = float3(0.0);
					float3 effective_neighbours = float3(0.0);

					for (int i = 0; i < count; i++) {
						int2 q_gpos;
						float3 q_P;
						float3 q_N;
						float q_view_depth;
						float q_depth;
						float q_W;
						float q_M = 0.0;
						int q_flags;
						restir_sample s;
						int2 q = pos;

						// a neighbour on another surface or without a reservoir is a wasted sample (foliage, thin geometry): it is drawn again, closer. the choice depends only on the geometry, not on the samples, so the weights hold
						for (int attempt = 0; attempt <= restir_data.spatial_retries && q_M <= 0.0; attempt++) {
							float angle = turn + float(i) * 2.39996323;
							float radius = sqrt((float(i) + restir_random(pos, 64u + uint(i))) / k) * restir_data.spatial_radius;

							if (attempt > 0) {
								angle = restir_random(pos, 128u + uint(i * 4 + attempt)) * 6.28318530718;
								radius = sqrt(restir_random(pos, 192u + uint(i * 4 + attempt))) * restir_data.spatial_radius / float(1 << attempt);
							}

							q = pos + int2(round(float2(cos(angle), sin(angle)) * radius));

							if (any(q != pos) && all((q >= int2(0))) && all((q < size)) && restir_surface(q, size, q_gpos, q_P, q_N, q_view_depth, q_depth) && dot(N, q_N) >= 0.9 && abs(dot(N, q_P - P)) <= plane_tolerance) {
								s = restir_resolve(restir_load(restir_data.reservoir_a_tex, restir_data.reservoir_b_tex, restir_data.reservoir_c_tex, q, false, q_W, q_M, q_flags));
							}
						}

						if (q_M <= 0.0) {
							own_weight += 1.0;
							continue;
						}

						valid += 1.0;
						picked_M += q_M;

						float3 q_dir;
						float q_dist;
						float own_at_q = q_M * luminance(own.L) * restir_receiver_cosine(own, q_P, q_N, q_dir, q_dist) * restir_jacobian(own, q_P, P);

						// a neighbour that cannot see this pixel's sample could not have found it, crediting it anyway darkens light found through gaps (canopies)
						if (own_at_q > 0.0 && own_target > 0.0 && restir_data.visibility != 0 && !restir_sample_visible(restir_ray_origin(q_gpos, q_P, q_N, q_view_depth, q_depth), own)) own_at_q = 0.0;

						own_weight += own_target * M / k + own_at_q > 0.0 ? own_target * M / k / (own_target * M / k + own_at_q) : 1.0;
						float jacobian = restir_jacobian(s, P, q_P);
						float3 s_dir;
						float s_dist;
						float s_cosine = restir_receiver_cosine(s, P, N, s_dir, s_dist);

						if (!(jacobian > 0.0 && jacobian < 1e20) || s_cosine <= 0.0 || q_W <= 0.0 || luminance(s.L) <= 0.0) continue;

						if (restir_data.visibility != 0 && !restir_sample_visible(origin, s)) continue;

						float target_here = luminance(s.L) * s_cosine * M / k;
						float target_there = q_M * luminance(s.L) * restir_receiver_cosine(s, q_P, q_N, q_dir, q_dist) / jacobian;
						float weight = target_there / (target_here + target_there);
						float3 term = s.L * (weight * s_cosine * jacobian * q_W);
						neighbours += term;
						effective_neighbours += weigh ? term * restir_diffuse_brdf(surface, s_dir, s_cosine) * RESTIR_PI / response : term;
						float w = luminance(s.L) * s_cosine * weight * jacobian * q_W;
						picked_sum += w;

						if (restir_random(pos, 96u + uint(i)) * picked_sum < w) {
							picked = s;
							picked_target = luminance(s.L) * s_cosine;
							picked_own = false;
						}
					}

					float own_w = M > 0.0 ? own_target * W * own_weight : 0.0;
					picked_sum += own_w;

					if (picked_sum > 0.0 && restir_random(pos, 15u) * picked_sum < own_w) {
						picked = own;
						picked_target = own_target;
						picked_own = true;
					}

					picked_W = picked_target > 0.0 ? picked_sum / (M > 0.0 ? k : max(valid, 1.0)) / picked_target : 0.0;

					// with no reservoir of its own (not traced yet), the pairs with missing neighbours have no one to give their weight to
					irradiance = M > 0.0 ? (irradiance * own_weight + neighbours) / k : neighbours / max(valid, 1.0);
					effective = M > 0.0 ? (effective * own_weight + effective_neighbours) / k : effective_neighbours / max(valid, 1.0);
				}

				irradiance /= RESTIR_PI;
				effective /= RESTIR_PI;

				if (any(isnan(irradiance)) || any(isinf(irradiance))) irradiance = float3(0.0);

				if (any(isnan(effective)) || any(isinf(effective))) effective = float3(0.0);

				int sky_flags = flags;

				if ((flags & RESTIR_FLAG_TRACED) == 0) {
					const int2 order[4] = int2[4](int2(0, 0), int2(1, 1), int2(1, 0), int2(0, 1));
					int2 partner = restir_data.ray_share == 2 ? pos + int2(pos.x + 1 < size.x ? 1 : -1, 0) : (pos & ~1) + order[restir_data.frame & 3];
					sky_flags = int(fetch_texel(TEXTURE(restir_data.reservoir_c_tex), clamp(partner, int2(0), size - 1), 0).w + 0.5);
				}

				float sky = (sky_flags & RESTIR_FLAG_MISS) == 0 ? 0.0 : (sky_flags & RESTIR_FLAG_GUIDE_MIX) != 0 ? 1.0 / max(1.0 - restir_data.guided, 0.05) : 1.0;
				out_raw[pos] = float4(radiance_store(irradiance), sky);
				out_effective[pos] = float4(radiance_store(effective), sky);
				// the ray's weight stays the denominator: its weighted light and the reservoirs' estimate both average to the light over the lobe times that weight's mean
				float4 ray_specular = fetch_texel(TEXTURE(restir_data.candidate_specular_tex), pos, 0);
				ray_specular.rgb = radiance_load(ray_specular.rgb);

				if (!any(isnan(specular_excess)) && !any(isinf(specular_excess))) ray_specular.rgb += radiance_specular_weighted_estimate(specular_excess, ray_specular.a, specular_N, V, specular_roughness);

				out_specular[pos] = float4(radiance_store(ray_specular.rgb), ray_specular.a);

				if (!(picked_W >= 0.0 && picked_W < 1e30)) {
					picked_W = 0.0;
					picked_M = 0.0;
				}

				float3 picked_receiver = picked_own ? fetch_texel(TEXTURE(restir_data.receiver_tex), pos, 0).xyz : P;

				if (picked.kind == RESTIR_EMITTER) {
					float area_factor = restir_emitter_area_factor(picked, picked_receiver);
					picked_W = area_factor > 1e-6 ? picked_W / area_factor : 0.0;
				}

				out_a[pos] = float4(restir_stored_x(picked), picked_W);
				out_b[pos] = float4(radiance_store(picked.L), picked_M);
				out_c[pos] = float4(picked.n, float(picked.kind | (flags & ~3)));
				out_receiver[pos] = float4(picked_receiver, 0.0);
			}
		]],
	}
end

local function pass_accumulate()
	return {
		Name = "radiance_accumulate",
		ComputePass = true,
		ColorFormat = {
			{
				"r16g16b16a16_sfloat",
				{"restir_accumulated", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r16g16b16a16_sfloat", {"restir_history_length", "r", 1 / 16}},
			{
				"r16g16b16a16_sfloat",
				{"restir_accumulated_irradiance", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{
				"r16g16b16a16_sfloat",
				{"restir_accumulated_specular", "rgb", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r32g32b32a32_sfloat", {"restir_specular_tracking", "r", 0.1}},
		},
		FramebufferCount = 2,
		Scale = radiance.GetScale,
		StorageImages = {
			output("out_color", "rgba16f", "restir_accumulated", "writeonly"),
			output("out_moments", "rgba16f", "restir_history_length", "writeonly"),
			output("out_irradiance", "rgba16f", "restir_accumulated_irradiance", "writeonly"),
			output("out_specular", "rgba16f", "restir_accumulated_specular", "writeonly"),
			output("out_tracking", "rgba32f", "restir_specular_tracking", "writeonly"),
		},
		UniformBuffers = {restir_uniform(false)},
		Shader = SURFACE_GLSL .. [[
			// last frame's screen position of the point a distance along -V from P, scaled so a point at any distance (the sky) keeps its precision
			float2 radiance_previous_image_uv(float3 P, float3 V, float distance_behind, out float w) {
				float4x4 to_clip = mul(restir_data.prev_view, restir_data.prev_projection);
				float4 clip = (mul(float4(P, 1.0), to_clip)) / (1.0 + distance_behind) + (mul(float4(-V, 0.0), to_clip)) * (distance_behind / (1.0 + distance_behind));
				w = clip.w;
				return clip.xy / max(clip.w, 1e-9) * 0.5 + 0.5;
			}

			// how far, in pixels, the image at a hit distance moves on the screen between last frame and this one, relative to the surface
			float2 radiance_image_shift(float3 P, float3 V, float hit, int2 size) {
				float w_surface;
				float w_image;
				return (radiance_previous_image_uv(P, V, hit, w_image) - radiance_previous_image_uv(P, V, 0.0, w_surface)) * float2(size);
			}

			bool radiance_virtual_taps(float3 P, float3 N, float3 V, float hit, float dominance, float2 position, int2 size, float4 plane, out int2 base, out float4 weights) {
				base = int2(0);
				weights = float4(0.0);

				if (position.x <= -1.0 || !(hit > 0.0)) return false;

				float w_surface;
				float w_image;
				float2 delta = radiance_previous_image_uv(P, V, hit * dominance, w_image) - radiance_previous_image_uv(P, V, 0.0, w_surface);

				if (w_image <= 1e-9 || w_surface <= 1e-5) return false;

				float2 virtual_position = position + delta * float2(size);
				float3 previous_camera = -(mul(restir_data.prev_view[3].xyz, transpose(float3x3(restir_data.prev_view))));
				// the line from last frame's camera toward the image, as a direction for an image too far to place
				float behind = hit * dominance;
				float3 ray = (P - previous_camera) / (1.0 + behind) - V * (behind / (1.0 + behind));
				float facing = dot(ray, N);

				if (abs(facing) < 1e-6) return false;

				float3 Q = previous_camera + ray * (dot(P - previous_camera, N) / facing);
				float expected_depth = -(mul(float4(Q, 1.0), restir_data.prev_view)).z;

				if (expected_depth <= 1e-5) return false;

				base = int2(floor(virtual_position));
				float2 f = virtual_position - float2(base);

				for (int i = 0; i < 4; i++) {
					if (!restir_history_matches(base + int2(i & 1, i >> 1), size, N, plane, restir_history_tolerance(expected_depth, size))) continue;

					weights[i] = ((i & 1) == 1 ? f.x : 1.0 - f.x) * ((i >> 1) == 1 ? f.y : 1.0 - f.y) + 1e-4;
				}

				return dot(weights, float4(1.0)) > 0.0;
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth)) {
					out_color[pos] = float4(0.0, 0.0, 0.0, 1.0);
					out_moments[pos] = float4(0.0);
					out_irradiance[pos] = float4(0.0);
					out_specular[pos] = float4(0.0);
					out_tracking[pos] = float4(0.0);
					return;
				}

				float3 G = restir_geometric_normal(gpos, P);
				float4 current = fetch_texel(TEXTURE(restir_data.raw_effective_tex), pos, 0);
				current.rgb = radiance_load(current.rgb);
				float4 history = float4(0.0);
				float4 history_moments = float4(0.0);
				float3 history_irradiance = float3(0.0);
				float4 history_specular = float4(0.0);
				float4 history_tracking = float4(0.0);
				int2 base;
				float4 weights;

				float4 plane;
				float tolerance;

				float moved;
				float2 position;

				bool history_found = restir_history_taps(pos, gpos, P, G, size, base, weights, plane, tolerance, moved, position);

				if (!history_found && restir_history_search(position, size, G, plane, tolerance, base)) {
					weights = float4(1.0, 0.0, 0.0, 0.0);
					history_found = true;
				}

				// a pixel the jitter moves between faces that meet at its point (bar ends a pixel apart with the slab behind, a corner) finds none of its own face's history: a restart is one dark sample, so it keeps the other face's for a few frames, as taa blends the two in the lit image
				bool crossed = false;

				if (!history_found && restir_data.sticky_pick != 0 && position.x > -1.0) {
					int2 q = int2(floor(position + 0.5));

					if (all((q >= int2(0))) && all((q < size))) {
						int2 gsize = texture_size(TEXTURE(restir_data.depth_tex), 0);
						float4 g = fetch_texel(TEXTURE(restir_data.history_geometry_tex), q, 0);
						float3 previous_point = restir_previous_view_ray((float2(q) + 0.5) / float2(size) + (all(size == gsize) ? -restir_data.jitter_shift : restir_data.jitter / float2(gsize))) * g.w;

						if (g.w > 0.0 && distance(previous_point, (mul(float4(P, 1.0), restir_data.prev_view)).xyz) <= tolerance) {
							base = q;
							weights = float4(1.0, 0.0, 0.0, 0.0);
							history_found = true;
							crossed = true;
						}
					}
				}

				if (history_found) {
					float total = 0.0;

					for (int i = 0; i < 4; i++) {
						if (weights[i] <= 0.0) continue;

						int2 q = base + int2(i & 1, i >> 1);
						float4 value = fetch_texel(TEXTURE(restir_data.accum_history_tex), q, 0);
						value.rgb = radiance_load_history(value.rgb);
						float4 moments = fetch_texel(TEXTURE(restir_data.accum_history_moments_tex), q, 0);
						float3 plain = radiance_load_history(fetch_texel(TEXTURE(restir_data.accum_history_irradiance_tex), q, 0).rgb);
						float4 specular = fetch_texel(TEXTURE(restir_data.accum_history_specular_tex), q, 0);
						specular.rgb = radiance_load_history(specular.rgb);
						float4 tracking = fetch_texel(TEXTURE(restir_data.accum_history_tracking_tex), q, 0);

						if (any(isnan(value)) || any(isnan(moments)) || any(isnan(plain)) || any(isnan(specular)) || any(isnan(tracking))) continue;

						history += value * weights[i];
						history_irradiance += plain * weights[i];
						history_specular += specular * weights[i];
						history_tracking += tracking * weights[i];
						history_moments += moments * weights[i];
						total += weights[i];
					}

					if (total > 0.0) {
						history /= total;
						history_moments /= total;
						history_irradiance /= total;
						history_specular /= total;
						history_tracking /= total;
					}
				}

				float history_length = crossed ? min(history_moments.x, RESTIR_CHANGED_HISTORY) : history_moments.x;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						int2 q = clamp(pos + int2(x, y), int2(0), size - 1);

						if ((int(fetch_texel(TEXTURE(restir_data.reservoir_c_tex), q, 0).w + 0.5) & RESTIR_FLAG_CHANGED) != 0) history_length = min(history_length, 2.0);
					}
				}

				int change_flags = int(fetch_texel(TEXTURE(restir_data.reservoir_c_tex), pos, 0).w + 0.5);

				if ((change_flags & RESTIR_FLAG_LIGHT_CHANGED) != 0) history_length = min(history_length, max(float(change_flags >> 7), RESTIR_CHANGED_HISTORY - 1.0));

				float accumulation = restir_data.accumulation;

				// a moving pixel would smear its resampled history along the edge over the longer history
				if (history_found && moved < 2.0 && restir_data.edge_accumulation != accumulation) {
					const int2 ring[8] = int2[8](int2(-2, -2), int2(0, -2), int2(2, -2), int2(-2, 0), int2(2, 0), int2(-2, 2), int2(0, 2), int2(2, 2));
					int2 centre = int2(floor(position + 0.5));
					float inside = 0.0;
					float other = 0.0;

					for (int i = 0; i < 8; i++) {
						int2 q = centre + ring[i];

						if (any((q < int2(0))) || any((q >= size))) continue;

						inside += 1.0;

						if (!restir_history_matches(q, size, G, plane, tolerance)) other += 1.0;
					}

					accumulation = lerp(accumulation, restir_data.edge_accumulation, min(2.0 * other / max(inside, 1.0), 1.0) * smoothstep(2.0, 1.0, moved));
				}

				history_length = min(history_length + 1.0, min(accumulation, restir_data.history_cap));
				float alpha = 1.0 / history_length;
				// the luminance moments are kept pre-exposed like the light, last frame's under last frame's exposure
				float exposure_change = radiance_store_scale(restir_data.pre_exposure_tex) / radiance_store_scale(restir_data.prev_pre_exposure_tex);
				float stored_luminance = luminance(current.rgb) * radiance_store_scale(restir_data.pre_exposure_tex);
				float2 moments = lerp(history_moments.zw * float2(exposure_change, exposure_change * exposure_change), float2(stored_luminance, stored_luminance * stored_luminance), alpha);
				float3 previous_camera = -(mul(restir_data.prev_view[3].xyz, transpose(float3x3(restir_data.prev_view))));
				float view_turn = acos(clamp(dot(normalize(restir_data.camera_position - P), normalize(previous_camera - P)), -1.0, 1.0));
				float reflected_roughness = gbuffer_reflection_roughness(gpos);
				float lobe_width = max(reflected_roughness * reflected_roughness, 0.001);
				float specular_length = min(min(history_moments.y, view_turn > 0.0 ? 0.5 * lobe_width / view_turn : history_length) + 1.0, history_length);
				bool traced = (int(fetch_texel(TEXTURE(restir_data.reservoir_c_tex), pos, 0).w + 0.5) & RESTIR_FLAG_TRACED) != 0;
				float wander = (1.0 - exp2(-200.0 * lobe_width)) * pow(sqrt(lobe_width), 0.25);
				float surface_distance = distance(restir_data.camera_position, P);
				float raw_inverse = traced ? 1.0 / (surface_distance + max(fetch_texel(TEXTURE(restir_data.candidate_hit_tex), pos, 0).r, 0.0)) : 0.0;
				float4 ray_specular = fetch_texel(TEXTURE(restir_data.candidate_specular_tex), pos, 0);
				ray_specular.rgb = radiance_load(ray_specular.rgb);
				float raw_weight = traced ? luminance(ray_specular.rgb) + 1e-6 : 0.0;
				float history_inverse = history_tracking.y > 0.0 ? history_tracking.x / history_tracking.y : 0.0;
				float history_inverse_spread = history_tracking.y > 0.0 ? sqrt(max(history_tracking.z / history_tracking.y - history_inverse * history_inverse, 0.0)) : 0.0;
				float inverse = history_found && history_inverse > 0.0 ? (raw_inverse > 0.0 ? lerp(raw_inverse, history_inverse, wander) : history_inverse) : raw_inverse;
				float curvature = 0.0;
				float curved = 0.0;

				for (int i = 0; i < 4; i++) {
					int2 q = pos + int2(i == 0 ? 2 : (i == 1 ? -2 : 0), i == 2 ? 2 : (i == 3 ? -2 : 0));
					int2 q_gpos;
					float3 q_P;
					float3 q_N;
					float q_view_depth;
					float q_depth;

					if (any((q < int2(0))) || any((q >= size)) || !restir_surface(q, size, q_gpos, q_P, q_N, q_view_depth, q_depth)) continue;

					float3 d = q_P - P;
					float d2 = dot(d, d);

					if (!(d2 > 0.0) || abs(dot(G, d)) > 0.5 * sqrt(d2)) continue;

					curvature += dot(restir_geometric_normal(q_gpos, q_P) - G, d) / d2;
					curved += 1.0;
				}

				// a convex mirror shows a thing nearer its surface than a flat one does, hit / (1 + 2 curvature hit) behind it. the curvature is the vertex normals' (a normal map does not bend it), and a concave surface is taken as flat
				float bend = 2.0 * max(curvature / max(curved, 1.0), 0.0);
				float hit = inverse > 0.0 ? max(1.0 / inverse - surface_distance, 0.0) : 0.0;
				hit /= 1.0 + bend * hit;
				float dominance = (1.0 - lobe_width) * (sqrt(1.0 - lobe_width) + lobe_width);
				float3 V_view = normalize(restir_data.camera_position - P);
				int2 virtual_base;
				float4 virtual_weights;

				if (restir_data.specular_tracking != 0 && history_found && radiance_virtual_taps(P, G, V_view, hit, dominance, position, size, plane, virtual_base, virtual_weights)) {
					float4 virtual_specular = float4(0.0);
					float4 virtual_tracking = float4(0.0);
					float virtual_length = 0.0;
					float total = 0.0;

					for (int i = 0; i < 4; i++) {
						if (virtual_weights[i] <= 0.0) continue;

						int2 q = virtual_base + int2(i & 1, i >> 1);
						float4 specular = fetch_texel(TEXTURE(restir_data.accum_history_specular_tex), q, 0);
						specular.rgb = radiance_load_history(specular.rgb);
						float4 tracking = fetch_texel(TEXTURE(restir_data.accum_history_tracking_tex), q, 0);
						float tracked_length = fetch_texel(TEXTURE(restir_data.accum_history_moments_tex), q, 0).y;

						if (any(isnan(specular)) || any(isnan(tracking)) || isnan(tracked_length)) continue;

						virtual_specular += specular * virtual_weights[i];
						virtual_tracking += tracking * virtual_weights[i];
						virtual_length += tracked_length * virtual_weights[i];
						total += virtual_weights[i];
					}

					if (total > 0.0) {
						virtual_specular /= total;
						virtual_tracking /= total;
						virtual_length /= total;
						float virtual_inverse = virtual_tracking.y > 0.0 ? virtual_tracking.x / virtual_tracking.y : inverse;
						float confidence = lerp(1.0 - clamp(20.0 * abs(inverse - virtual_inverse) / max(max(inverse, virtual_inverse), 1e-12), 0.0, 1.0), 1.0, smoothstep(0.0, 0.5, wander));
						history_specular = virtual_specular;
						history_tracking = virtual_tracking;
						specular_length = min(lerp(1.0, virtual_length, confidence) + 1.0, history_length);
						float near_inverse = history_inverse + history_inverse_spread;
						float far_inverse = max(history_inverse - history_inverse_spread, 1e-9);
						float near_hit = max(1.0 / near_inverse - surface_distance, 0.0);
						float far_hit = max(1.0 / far_inverse - surface_distance, 0.0);
						float drift = length(radiance_image_shift(P, V_view, dominance * near_hit / (1.0 + bend * near_hit), size) - radiance_image_shift(P, V_view, dominance * far_hit / (1.0 + bend * far_hit), size));
						float footprint = hit * lobe_width / max(surface_distance + hit, 1e-6) / (2.0 * abs(restir_data.inv_projection[1][1]) / float(size.y));

						if (drift > 1e-3) specular_length = min(specular_length, max(0.5 * footprint / drift, 1.0) + 1.0);
					}
				}

				float4 accumulated = lerp(history, current, alpha);
				out_color[pos] = float4(radiance_store(accumulated.rgb), accumulated.a);
				out_moments[pos] = float4(history_length, specular_length, moments);
				float3 tracking = history_tracking.xyz;
				float3 raw_tracking = float3(raw_inverse * raw_weight, raw_weight, raw_inverse * raw_inverse * raw_weight);

				if (raw_inverse > 0.0) tracking = history_tracking.y > 0.0 ? lerp(history_tracking.xyz, raw_tracking, max(1.0 / specular_length, 0.1)) : raw_tracking;

				out_tracking[pos] = float4(tracking, history_tracking.w);
				out_irradiance[pos] = float4(radiance_store(lerp(history_irradiance, radiance_load(fetch_texel(TEXTURE(restir_data.raw_tex), pos, 0).rgb), alpha)), 1.0);
				float4 accumulated_specular = history_specular;

				if (traced) {
					float3 specular_mean = float3(0.0);
					float3 specular_squared = float3(0.0);

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							float3 value = radiance_load(fetch_texel(TEXTURE(restir_data.raw_specular_tex), clamp(pos + int2(x, y), int2(0), size - 1), 0).rgb);
							specular_mean += value;
							specular_squared += value * value;
						}
					}

					specular_mean /= 9.0;
					float3 specular_spread = radiance_specular_history_spread(specular_mean, specular_squared / 9.0, sqrt(lobe_width));
					float4 raw_specular = fetch_texel(TEXTURE(restir_data.raw_specular_tex), pos, 0);
					raw_specular.rgb = radiance_load(raw_specular.rgb);
					accumulated_specular = lerp(float4(clamp(history_specular.rgb, specular_mean - specular_spread, specular_mean + specular_spread), history_specular.a), raw_specular, 1.0 / specular_length);
				}

				out_specular[pos] = float4(radiance_store(accumulated_specular.rgb), accumulated_specular.a);
			}
		]],
	}
end

local function pass_filter(iteration)
	return {
		Name = filter_name(iteration),
		ComputePass = true,
		ColorFormat = {
			{
				"r16g16b16a16_sfloat",
				{filter_name(iteration), "rgb", 1 / post_source.UNEXPOSED_SDR_WHITE},
			},
			{"r16g16b16a16_sfloat", {filter_name(iteration) .. "_geometry", "rgb"}},
			{
				"r16g16b16a16_sfloat",
				{
					filter_name(iteration) .. "_specular",
					"rgb",
					1 / post_source.UNEXPOSED_SDR_WHITE,
				},
			},
		},
		FramebufferCount = 1,
		Scale = radiance.GetScale,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = filter_name(iteration),
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_geometry",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = filter_name(iteration) .. "_geometry",
				DstStage = {"compute", "fragment"},
			},
			{
				Name = "out_specular",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = filter_name(iteration) .. "_specular",
				DstStage = {"compute", "fragment"},
			},
		},
		UniformBuffers = {restir_uniform(false, iteration)},
		Shader = SURFACE_GLSL .. post_source.GetPreExposureGLSL("restir_data") .. [[
			#define RESTIR_FILTER_FIRST ]] .. (
				iteration == 0 and
				"1" or
				"0"
			) .. [[

			float4 restir_filter_specular(int2 q) {
				return fetch_texel(TEXTURE(restir_data.filter_specular_source_tex), q, 0);
			}

			float4 restir_filter_color(int2 q) {
				float4 color = fetch_texel(TEXTURE(restir_data.filter_source_tex), q, 0);

				#if RESTIR_FILTER_FIRST
				color.rgb = radiance_load(color.rgb);
				#endif

				return color;
			}

			static const float2 RESTIR_FILTER_TAPS[8] = float2[8](float2(-0.613, 0.617), float2(0.170, -0.040), float2(-0.299, 0.791), float2(0.645, 0.493), float2(-0.651, -0.717), float2(0.421, 0.027), float2(-0.817, 0.035), float2(0.977, -0.168));

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth)) {
					out_color[pos] = float4(0.0, 0.0, 0.0, 1.0);
					out_geometry[pos] = float4(0.0, 0.0, 0.0, RESTIR_SKY_DEPTH);
					out_specular[pos] = float4(0.0);
					return;
				}

				float4 center = restir_filter_color(pos);
				float4 specular = restir_filter_specular(pos);
				// a smooth surface keeps its reflection sharp: the specular is only averaged out as far as its lobe is wide
				float specular_reach = 9.0 * smoothstep(0.04, 0.6, gbuffer_reflection_roughness(gpos));
				float3 result = center.rgb;

				if (restir_data.filter_enabled != 0) {
					// a settled pixel blurs little and keeps its detail, a fresh one (disoccluded, light just changed) blurs wide. the taps turn every pixel and frame, so what one pass leaves moves around and averages out over time instead of printing a fixed pattern
					float4 moments = fetch_texel(TEXTURE(restir_data.accum_moments_tex), pos, 0);
					float frames = max(moments.x, 1.0);
					float center_luminance = luminance(center.rgb);
					// a settled pixel turns away neighbours further off its light than its noise, which keeps the soft shadows of small things. a pixel with a few frames has no noise estimate worth trusting and blurs by plane and normal only, or its own heavy tailed sample would turn every neighbour away and stay a blotch
					float luminance_tolerance = frames < 4.0 ? 1e30 : restir_data.filter_luminance * radiance_load(float3(sqrt(max(moments.w - moments.z * moments.z, 0.0) / frames))).x + 0.01 * center_luminance + 1e-6;
					float radius = restir_data.filter_radius * float(restir_data.filter_step) / sqrt(frames);
					float angle = 6.28318530718 * restir_random(pos, 91u + uint(restir_data.filter_step));
					float2x2 rotation = float2x2(cos(angle), sin(angle), -sin(angle), cos(angle));
					float plane_tolerance = edge_plane_tolerance(view_depth) / float(restir_data.filter_step);
					float normal_power = 16.0 * float(restir_data.filter_step * restir_data.filter_step);
					float4 specular_sum = specular;
					float specular_total = 1.0;
					float3 tap_values[8];
					float tap_weights[8];
					float3 geometric_sum = center.rgb;
					float geometric_total = 1.0;

					for (int i = 0; i < 8; i++) {
						tap_weights[i] = 0.0;
						float2 offset = mul(RESTIR_FILTER_TAPS[i], rotation) * radius;
						int2 q = pos + int2(round(offset));

						if (all(q == pos) || any((q < int2(0))) || any((q >= size))) continue;

						int2 q_gpos;
						float3 q_P;
						float3 q_N;
						float q_view_depth;
						float q_depth;

						if (!restir_surface(q, size, q_gpos, q_P, q_N, q_view_depth, q_depth)) continue;

						float4 value = restir_filter_color(q);
						float4 q_specular = restir_filter_specular(q);

						if (any(isnan(value)) || any(isnan(q_specular))) continue;

						float w = edge_plane_weight(N, P, q_P, plane_tolerance) * edge_normal_weight(N, q_N, normal_power);
						float specular_w = w * clamp(specular_reach - length(offset) + 1.0, 0.0, 1.0);
						specular_sum += q_specular * specular_w;
						specular_total += specular_w;
						tap_values[i] = value.rgb;
						tap_weights[i] = w;
						geometric_sum += value.rgb * w;
						geometric_total += w;
					}

					// the light is compared with the taps' mean on this surface, not with the pixel's own value: a pixel holding one rare bright sample would turn every neighbour away and stay a speckle, while across a shadow's edge most taps still differ from the mean and are turned away
					float mean_luminance = luminance(geometric_sum / geometric_total);
					float center_w = max(exp(-abs(center_luminance - mean_luminance) / luminance_tolerance), 0.05);
					float3 sum = center.rgb * center_w;
					float total = center_w;

					for (int i = 0; i < 8; i++) {
						if (tap_weights[i] <= 0.0) continue;

						float w = tap_weights[i] * exp(-abs(luminance(tap_values[i]) - mean_luminance) / luminance_tolerance);
						sum += tap_values[i] * w;
						total += w;
					}

					result = sum / total;
					specular = specular_sum / specular_total;
				}

				// the alpha is the accumulated sky visibility, carried through unfiltered
				out_color[pos] = min(float4(result, center.a), float4(65000.0));
				out_geometry[pos] = float4(N, view_depth);
				out_specular[pos] = min(specular, float4(65000.0));
			}
		]],
	}
end

local REFLECTION_RECORDS = {"reflection_ray", "reflection_dir", "reflection_surface"}
local reflection_list = {capacity = 0, retired = {}}

local function get_reflection_list(rays)
	for i = #reflection_list.retired, 1, -1 do
		if reflection_list.retired[i].frame <= render.frame_serial then
			reflection_list.retired[i].buffer:Remove()
			table.remove(reflection_list.retired, i)
		end
	end

	if reflection_list.capacity < rays then
		if reflection_list.buffer then
			list.insert(
				reflection_list.retired,
				{
					buffer = reflection_list.buffer,
					frame = render.frame_serial + HIT_LIST_RETIRE_FRAMES,
				}
			)
		end

		reflection_list.capacity = rays
		reflection_list.buffer = render.CreateBuffer{
			byte_size = HIT_LIST_HEADER_BYTES + rays * 4,
			buffer_usage = {"storage_buffer", "indirect_buffer", "transfer_dst"},
			memory_property = {"device_local"},
			label = "radiance_reflection_list",
		}
	end

	return reflection_list.buffer
end

local function reflection_record_images(access)
	local images = {}

	for i, name in ipairs(REFLECTION_RECORDS) do
		local image = access == "writeonly" and
			output(name, "rgba32ui", "restir_" .. name, access) or
			input(name, "rgba32ui", "radiance_reflection_trace", "restir_" .. name, access)
		image.Type = "uimage2D"
		images[i] = image
	end

	return images
end

local REFLECTION_RECORD_GLSL = [[
		#define REFLECTION_RAY_HIT 1u
		#define REFLECTION_RAY_SEALED 2u
		#define REFLECTION_RAY_LOBE_BELOW 4u
		#define REFLECTION_RAY_COARSE_ALPHA 8u
		#define REFLECTION_RAY_WORLD_CACHE 16u
	]]

local function pass_reflection_trace()
	return {
		Name = "radiance_reflection_trace",
		ComputePass = true,
		IsEnabled = radiance.IsReflectionActive,
		ColorFormat = {
			{
				"r16g16b16a16_sfloat",
				{"restir_reflection_raw", "rgba", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r32_sfloat", {"restir_reflection_hit", "r", 0.1}},
			{"r32g32b32a32_uint", {"restir_reflection_ray", "rgb"}},
			{"r32g32b32a32_uint", {"restir_reflection_dir", "rgb"}},
			{"r32g32b32a32_uint", {"restir_reflection_surface", "rgb"}},
		},
		FramebufferCount = 1,
		StorageImages = list.extend(
			{
				output("out_raw", "rgba16f", "restir_reflection_raw", "writeonly"),
				output("out_hit", "r32f", "restir_reflection_hit", "writeonly"),
			},
			reflection_record_images("writeonly")
		),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}, {binding_index = BINDING_HIT_LIST}},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = bind_scene,
		OnDraw = function(self, cmd, fb, frame, desc)
			local buffer = get_reflection_list(fb.width * fb.height)
			cmd:PipelineBarrier{
				srcStage = {"compute", "draw_indirect"},
				dstStage = "transfer",
				memoryBarrier = true,
			}
			cmd:FillBuffer(buffer, 0, 12, 0)
			cmd:FillBuffer(buffer, 12, 4, 1)
			cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_HIT_LIST, 0, buffer, buffer:GetSize())
			self:UploadConstants()
			self.pipeline:DispatchForSize(cmd, fb.width, fb.height, 1, desc, self.dynamic_offsets)
		end,
		CustomDeclarations = TRACE_RECORD_GLSL .. REFLECTION_RECORD_GLSL .. HIT_LIST_GLSL .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = candidate_glsl(2) .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_raw);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth) || gbuffer_reflection_roughness(gpos) >= restir_data.reflection_roughness || !scene_hits_ready()) {
					out_raw[pos] = float4(0.0);
					out_hit[pos] = float4(-1.0);
					return;
				}

				radiance_specular_ray specular = radiance_specular_setup(pos, gpos, P, N, view_depth, depth);
				bool crease;
				float3 origin = restir_crease_ray_origin(gpos, P, N, view_depth, depth, crease);
				specular.origin = crease ? origin : radiance_specular_origin(P, specular.geometric_N, view_depth);
				scene_hit_coarse_alpha = specular.roughness > REFLECTION_MIRROR_THRESHOLD * 3.0;
				float t = SCENE_HIT_MAX_DISTANCE;
				uint instance = 0u;
				uint primitive = 0u;
				float2 barycentrics = float2(0.0);
				radiance_hit_mask = RADIANCE_REFLECTION_MASK;
				bool found = trace_scene_hit(specular.origin, specular.R, 0.0, SCENE_HIT_MAX_DISTANCE, t, instance, primitive, barycentrics);
				uint flags = (specular.lobe_below ? REFLECTION_RAY_LOBE_BELOW : 0u) | (scene_hit_coarse_alpha ? REFLECTION_RAY_COARSE_ALPHA : 0u);

				// a rough reflection cannot tell a cell's light from the light shaded at the hit itself, a mirror can: it takes only the bounced light from the cell
				if (specular.roughness > lerp(0.12, 0.3, restir_random(pos, 0x57u))) flags |= REFLECTION_RAY_WORLD_CACHE;

				if (air_grid_ray_crosses_wall(specular.origin, specular.geometric_N, normalize(restir_data.camera_position - P), distance(restir_data.camera_position, P), specular.R, t)) {
					found = false;
					flags |= REFLECTION_RAY_SEALED;
				} else if (found) {
					flags |= REFLECTION_RAY_HIT;
				}

				out_hit[pos] = float4(found ? t : SCENE_HIT_MAX_DISTANCE);
				reflection_ray[pos] = uint4(asuint(specular.origin), flags | (instance << 8u));
				reflection_dir[pos] = uint4(asuint(specular.R), packHalf2x16(float2(specular.roughness, specular.environment_roughness)));
				reflection_surface[pos] = uint4(primitive, packUnorm2x16(barycentrics), packSnorm2x16(oct_encode(specular.N)), packSnorm2x16(oct_encode(specular.V)));
				uint slot = atomic_add(radiance_hit_list.count, 1u);

				if ((slot % ]] .. HIT_SHADE_LOCAL_SIZE .. [[u) == 0u) {
					uint group = slot / ]] .. HIT_SHADE_LOCAL_SIZE .. [[u;
					atomic_max(radiance_hit_list.groups_x, min(group + 1u, ]] .. HIT_SHADE_ROW_GROUPS .. [[u));
					atomic_max(radiance_hit_list.groups_y, group / ]] .. HIT_SHADE_ROW_GROUPS .. [[u + 1u);
				}

				radiance_hit_list.ids[slot] = uint(pos.y * size.x + pos.x);
			}
		]],
	}
end

local function pass_reflection_shade()
	return {
		Name = "radiance_reflection_shade",
		ComputePass = true,
		IsEnabled = radiance.IsReflectionActive,
		LocalSize = {x = HIT_SHADE_LOCAL_SIZE, y = 1, z = 1},
		StorageImages = list.extend(
			reflection_record_images("readonly"),
			{
				input(
					"out_raw",
					"rgba16f",
					"radiance_reflection_trace",
					"restir_reflection_raw",
					"writeonly"
				),
				input(
					"out_hit",
					"r32f",
					"radiance_reflection_trace",
					"restir_reflection_hit",
					"readonly"
				),
			}
		),
		DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
		StorageBuffers = {{binding_index = BINDING_EMITTERS}, {binding_index = BINDING_HIT_LIST}},
		UniformBuffers = {restir_uniform(true), scene_hits.GetGIUniformBuffer()},
		OnPreDraw = function(self, cmd, frame, desc)
			bind_scene(self, cmd, frame, desc)
			self:UpdateDescriptorSet(
				"storage_buffer",
				desc,
				BINDING_HIT_LIST,
				0,
				reflection_list.buffer,
				reflection_list.buffer:GetSize()
			)
		end,
		OnDraw = function(self, cmd, fb, frame, desc)
			cmd:PipelineBarrier{
				srcStage = "compute",
				dstStage = {"compute", "draw_indirect"},
				memoryBarrier = true,
			}
			self:UploadConstants()
			self.pipeline:DispatchIndirect(cmd, reflection_list.buffer, 4, desc, self.dynamic_offsets)
		end,
		CustomDeclarations = TRACE_RECORD_GLSL .. REFLECTION_RECORD_GLSL .. HIT_LIST_GLSL .. scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = candidate_glsl(2) .. [[
			void main() {
				uint index = (workgroup_id.y * workgroup_count.x + workgroup_id.x) * ]] .. HIT_SHADE_LOCAL_SIZE .. [[u + workgroup_thread_id.x;

				if (index >= radiance_hit_list.count) return;

				uint id = radiance_hit_list.ids[index];
				int2 size = image_size(out_raw);
				int2 pos = int2(int(id % uint(size.x)), int(id / uint(size.x)));
				uint4 a = reflection_ray[pos];
				uint4 b = reflection_dir[pos];
				uint4 c = reflection_surface[pos];
				uint flags = a.w;
				float2 roughness = unpackHalf2x16ToFloat(b.w);
				radiance_specular_ray specular;
				specular.origin = asfloat(a.xyz);
				specular.R = asfloat(b.xyz);
				specular.roughness = roughness.x;
				specular.environment_roughness = roughness.y;
				specular.N = oct_decode(unpackSnorm2x16ToFloat(c.z));
				specular.V = oct_decode(unpackSnorm2x16ToFloat(c.w));
				specular.geometric_N = specular.N;
				specular.lobe_below = (flags & REFLECTION_RAY_LOBE_BELOW) != 0u;
				specular.sample_emitters = false;
				radiance_hit_emission = true;
				radiance_hit_bounce = false;
				scene_hit_coarse_alpha = (flags & REFLECTION_RAY_COARSE_ALPHA) != 0u;
				radiance_hit_world_cache = (flags & REFLECTION_RAY_WORLD_CACHE) != 0u;
				radiance_hit_world_cache_indirect = true;
				radiance_hit_world_cache_steady = true;
				radiance_hit_mask = RADIANCE_REFLECTION_MASK ^ 0x80u;
				float t = out_hit[pos].r;
				float3 L = float3(0.0);

				if ((flags & REFLECTION_RAY_HIT) != 0u) {
					L = shade_scene_hit(specular.origin, specular.R, specular.environment_roughness, t, flags >> 8u, c.x, unpackUnorm2x16ToFloat(c.y));
				} else if ((flags & REFLECTION_RAY_SEALED) == 0u) {
					L = sample_environment_specular_lod(restir_data.env_tex, specular.R, specular.N, specular.environment_roughness, specular.roughness > REFLECTION_MIRROR_THRESHOLD ? 1.0 : 0.0);
				}

				float4 result = radiance_specular_finish(specular, L, t);
				out_raw[pos] = float4(radiance_store(result.rgb), result.a);
			}
		]],
	}
end

local function pass_reflection_accumulate()
	return {
		Name = "radiance_reflection_accumulate",
		ComputePass = true,
		IsEnabled = radiance.IsReflectionActive,
		ColorFormat = {
			{
				"r16g16b16a16_sfloat",
				{"restir_reflection_accumulated", "rgba", post_source.PRE_EXPOSURE_HEADROOM},
			},
			{"r16g16b16a16_sfloat", {"restir_reflection_state", "a", 1 / 32}},
		},
		FramebufferCount = 2,
		StorageImages = {
			output("out_color", "rgba16f", "restir_reflection_accumulated", "writeonly"),
			output("out_state", "rgba16f", "restir_reflection_state", "writeonly"),
		},
		UniformBuffers = {restir_uniform(false)},
		Shader = SURFACE_GLSL .. glsl_common.GetOctahedralGLSL() .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth) || gbuffer_reflection_roughness(gpos) >= restir_data.reflection_roughness) {
					out_color[pos] = float4(0.0);
					out_state[pos] = float4(0.0);
					return;
				}

				float roughness = gbuffer_reflection_roughness(gpos);
				float4 raw = fetch_texel(TEXTURE(restir_data.reflection_raw_tex), pos, 0);
				raw.rgb = radiance_load(raw.rgb);
				float3 m1 = float3(0.0);
				float3 m2 = float3(0.0);
				float count = 0.0;
				float tracked = 1e30;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						int2 q = clamp(pos + int2(x, y), int2(0), size - 1);
						float4 r = fetch_texel(TEXTURE(restir_data.reflection_raw_tex), q, 0);

						if (r.a > 1e-4) {
							float3 c = radiance_load(r.rgb) / r.a;
							m1 += c;
							m2 += c * c;
							count += 1.0;
						}

						float h = fetch_texel(TEXTURE(restir_data.reflection_hit_tex), q, 0).r;

						if (h > 0.0) tracked = min(tracked, h);
					}
				}

				float3 mean = m1 / max(count, 1.0);
				float3 spread = radiance_specular_history_spread(mean, m2 / max(count, 1.0), roughness);
				// the reflected image moves with the point a hit distance behind the surface, a rough lobe's less so
				float a = roughness * roughness;
				float behind = tracked < 1e30 ? tracked * (1.0 - a) * (sqrt(max(1.0 - a, 0.0)) + a) : 0.0;
				float3 V = normalize(restir_data.camera_position - P);
				float4x4 to_clip = mul(restir_data.prev_view, restir_data.prev_projection);
				float4 clip = (mul(float4(P, 1.0), to_clip)) / (1.0 + behind) + (mul(float4(-V, 0.0), to_clip)) * (behind / (1.0 + behind));
				float3 plane_point = (mul(float4(P, 1.0), restir_data.prev_view)).xyz;
				float3 plane_normal = mul(N, float3x3(restir_data.prev_view));
				float tolerance = edge_plane_tolerance(view_depth);
				float4 history = float4(0.0);
				float history_length = 0.0;
				float total = 0.0;

				if (restir_data.history_valid != 0 && clip.w > 1e-9) {
					float2 position = (clip.xy / clip.w * 0.5 + 0.5) * float2(size) - 0.5;
					int2 base = int2(floor(position));
					float2 f = position - float2(base);

					for (int i = 0; i < 4; i++) {
						int2 q = base + int2(i & 1, i >> 1);

						if (any((q < int2(0))) || any((q >= size))) continue;

						float4 state = fetch_texel(TEXTURE(restir_data.reflection_history_state_tex), q, 0);

						if (state.w <= 0.0 || dot(oct_decode(state.xy), N) < 0.9) continue;

						float3 previous_point = restir_previous_view_ray((float2(q) + 0.5) / float2(size) - restir_data.jitter_shift) * state.z;

						if (abs(dot(plane_normal, previous_point - plane_point)) > tolerance) continue;

						float w = ((i & 1) == 1 ? f.x : 1.0 - f.x) * ((i >> 1) == 1 ? f.y : 1.0 - f.y) + 1e-4;
						float4 value = fetch_texel(TEXTURE(restir_data.reflection_history_tex), q, 0);
						value.rgb = radiance_load_history(value.rgb);

						if (any(isnan(value))) continue;

						history += value * w;
						history_length += state.w * w;
						total += w;
					}
				}

				float4 result = raw;
				float frames = 1.0;

				if (total > 0.0) {
					history /= total;
					history_length /= total;
					frames = min(history_length + 1.0, lerp(4.0, 32.0, smoothstep(0.02, restir_data.reflection_roughness, roughness)));

					if (history.a > 1e-4 && count > 0.0) history.rgb = clamp(history.rgb / history.a, mean - spread, mean + spread) * history.a;

					result = raw.a > 1e-4 ? lerp(history, raw, 1.0 / frames) : history;
				}

				out_color[pos] = float4(radiance_store(result.rgb), result.a);
				out_state[pos] = float4(oct_encode(N), view_depth, frames);
			}
		]],
	}
end

local function pass_reflection_filter()
	return {
		Name = "radiance_reflection_filter",
		ComputePass = true,
		IsEnabled = radiance.IsReflectionActive,
		ColorFormat = {
			{
				"r16g16b16a16_sfloat",
				{"restir_reflection", "rgba", post_source.PRE_EXPOSURE_HEADROOM},
			},
		},
		FramebufferCount = 1,
		StorageImages = {output("out_color", "rgba16f", "restir_reflection", "writeonly")},
		UniformBuffers = {restir_uniform(false)},
		Shader = scene_hits.CONSTANTS_GLSL .. SURFACE_GLSL .. [[
			static const float2 REFLECTION_TAPS[8] = float2[8](float2(-0.613, 0.617), float2(0.170, -0.040), float2(-0.299, 0.791), float2(0.645, 0.493), float2(-0.651, -0.717), float2(0.421, 0.027), float2(-0.817, 0.035), float2(0.977, -0.168));

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int2 gpos;
				float3 P;
				float3 N;
				float view_depth;
				float depth;
				float roughness = 1.0;

				if (!restir_surface(pos, size, gpos, P, N, view_depth, depth) || (roughness = gbuffer_reflection_roughness(gpos)) >= restir_data.reflection_roughness) {
					out_color[pos] = float4(0.0);
					return;
				}

				float4 center = fetch_texel(TEXTURE(restir_data.reflection_accum_tex), pos, 0);
				float reach = smoothstep(REFLECTION_MIRROR_THRESHOLD, restir_data.reflection_roughness, roughness);

				if (reach <= 0.0) {
					out_color[pos] = center;
					return;
				}

				float frames = max(fetch_texel(TEXTURE(restir_data.reflection_state_tex), pos, 0).w, 1.0);
				float radius = 1.0 + 6.0 * reach / sqrt(frames);
				float angle = 6.28318530718 * restir_random(pos, 90u);
				float2x2 rotation = float2x2(cos(angle), sin(angle), -sin(angle), cos(angle));
				float tolerance = edge_plane_tolerance(view_depth);
				float4 sum = center;
				float total = 1.0;

				for (int i = 0; i < 8; i++) {
					int2 q = pos + int2(round(mul(REFLECTION_TAPS[i], rotation) * radius));

					if (all(q == pos) || any((q < int2(0))) || any((q >= size))) continue;

					int2 q_gpos;
					float3 q_P;
					float3 q_N;
					float q_view_depth;
					float q_depth;

					if (!restir_surface(q, size, q_gpos, q_P, q_N, q_view_depth, q_depth)) continue;

					float q_roughness = gbuffer_reflection_roughness(q_gpos);
					float4 value = fetch_texel(TEXTURE(restir_data.reflection_accum_tex), q, 0);

					if (value.a <= 1e-4 || any(isnan(value))) continue;

					float w = edge_plane_weight(N, P, q_P, tolerance) * edge_normal_weight(N, q_N, 32.0) * max(1.0 - abs(q_roughness - roughness) / max(0.5 * roughness, 0.02), 0.0);
					sum += value * w;
					total += w;
				}

				out_color[pos] = sum / total;
			}
		]],
	}
end

if not render.GetDevice().ray_query_supported then
	return RenderPass.RegisterPass{
		Name = "radiance",
		Group = "global illumination",
		Pipelines = {},
	}
end

return RenderPass.RegisterPass{
	Name = "radiance",
	Group = "global illumination",
	Pipelines = {
		pass_pick(),
		pass_rays(),
		pass_trace(),
		pass_hit_shade(),
		pass_hit_sun_shadow(),
		pass_candidates(),
		pass_specular_emitters(),
		pass_specular_emitters_spatial(),
		pass_temporal(),
		pass_spatial(),
		pass_accumulate(),
		pass_filter(0),
		pass_filter(1),
		pass_reflection_trace(),
		pass_reflection_shade(),
		pass_reflection_accumulate(),
		pass_reflection_filter(),
	},
}
