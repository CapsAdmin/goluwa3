local ffi = require("ffi")
local startup = import("goluwa/startup.lua")
local render3d = {}
import.loaded["goluwa/render3d/render3d.lua"] = render3d
local render = import("goluwa/render/render.lua")
local EasyPipelineGraphics = import("goluwa/render/easy_pipeline_graphics.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local event = import("goluwa/event.lua")
local readiness = import("goluwa/readiness.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Rect = import("goluwa/structs/rect.lua")
local Camera3D = import("goluwa/render3d/core/camera3d.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local pipeline_manifest = import("goluwa/render/pipeline_manifest.lua")
local gbuffer_inspect = import("goluwa/render3d/gbuffer/inspect.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local envprobe = import("goluwa/render3d/lighting/envprobe.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local shader_features = import("goluwa/render3d/gbuffer/shader_features.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local skinning = import("goluwa/render3d/animation/skinning.lua")
local gpu_culling = import("goluwa/render3d/gbuffer/gpu_culling.lua")
local water = import("goluwa/render3d/water/water.lua")
local fluid = import("goluwa/physics/fluid.lua")
local light_components = import("goluwa/entities/components/light.lua")
local dlss = import("goluwa/render3d/aa/dlss.lua")
local ngx = import("goluwa/bindings/ngx.lua")
local radiance = import("goluwa/render3d/raytraced/radiance.lua")
local wireframe

local function is_gbuffer_pipeline(pipeline)
	return pipeline.name:find("^gbuffer") and not pipeline.name:find("^gbuffer_inspect")
end

local function apply_wireframe(pipeline)
	pipeline.pipeline:SetPolygonMode(wireframe:Get() and "line" or "fill")
end

pvars.StartGroup("Rendering", "Debug", {store = false})
wireframe = pvars.Setup2{
	key = "r_wireframe",
	default = false,
	help = "draw the geometry of the gbuffer as lines, to see the triangles of the scene",
	callback = function()
		for bundle in pairs(render3d.bundles) do
			for _, pipeline in ipairs(bundle.pipelines_i) do
				if is_gbuffer_pipeline(pipeline) then apply_wireframe(pipeline) end
			end
		end
	end,
}
pvars.EndGroup()

local function create_pipeline(config, resolution)
	local pre_render = config.PreRender
	local post_draw = config.PostDraw
	local draw_in_prerender = config.DrawInPrerender
	local is_enabled = config.IsEnabled
	local present_texture = config.PresentTexture
	local queue = config.Queue
	local compute_input = config.ComputeInput
	local visibility = config.Visibility
	local visibility_bits = config.VisibilityBits
	local needs_water = config.NeedsWater
	local needs_ocean = config.NeedsOcean
	local compute_pass = config.ComputePass
	config.ComputePass = nil
	config.PreRender = nil
	config.PostDraw = nil
	config.DrawInPrerender = nil
	config.IsEnabled = nil
	config.PresentTexture = nil
	config.Queue = nil
	config.ComputeInput = nil
	config.Resolution = nil
	config.Fallback = nil
	config.Visibility = nil
	config.VisibilityBits = nil
	config.NeedsWater = nil
	config.NeedsOcean = nil
	config.LazyFramebuffers = true
	local pipeline = compute_pass and
		EasyPipelineCompute.New(config) or
		EasyPipelineGraphics.New(config)
	pipeline.name = config.Name

	if is_gbuffer_pipeline(pipeline) and wireframe:Get() then
		apply_wireframe(pipeline)
	end

	pipeline.pre_render = pre_render
	pipeline.post_draw = post_draw
	pipeline.draw_in_prerender = draw_in_prerender ~= false
	pipeline.is_enabled = is_enabled
	pipeline.present_texture = present_texture
	pipeline.queue = queue
	pipeline.compute_input = compute_input
	pipeline.resolution = resolution
	pipeline.visibility = visibility
	pipeline.visibility_bits = visibility_bits
	pipeline.needs_water = needs_water == true
	pipeline.needs_ocean = needs_ocean == true
	return pipeline
end

local function remove_pipeline_bundle(bundle)
	if not bundle or not bundle.pipelines_i then return end

	for i = 1, #bundle.pipelines_i do
		local pipeline = bundle.pipelines_i[i]

		if pipeline then pipeline:Remove() end
	end

	table.clear(bundle.pipelines)
	table.clear(bundle.pipelines_i)
end

function render3d.GetGPUCulling()
	return gpu_culling
end

pvars.StartGroup("Rendering", "Normals", {store = false, prefix = "normal_map_"})
local normal_map_strength = pvars.Setup2{
	key = "r_normal_map_strength",
	default = 1.0,
	min = 0,
	max = 4,
	help = "scales how far normal maps tilt the surface normal, 0 is the vertex normal only",
}
pvars.EndGroup()
render3d.camera_block = {
	{"inv_view", "mat4"},
	{"inv_projection", "mat4"},
	{"view", "mat4"},
	{"projection", "mat4"},
	{"render_size", "vec2"},
	{"jitter", "vec2"},
	{"camera_position", "vec3"},
	{"normal_map_strength", "float"},
	{"terrain_only", "int"},
	{"noise_phase", "float"},
	{"view_scale", "float"},
	{"mip_bias", "float"},
}

function render3d.WriteCameraBlock(self, block)
	local camera = render3d.GetCamera()
	local view = camera:BuildViewMatrix()
	local projection = camera:BuildProjectionMatrix()
	view:GetInverse():CopyToFloatPointer(block.inv_view)
	projection:GetInverse():CopyToFloatPointer(block.inv_projection)
	view:CopyToFloatPointer(block.view)
	projection:CopyToFloatPointer(block.projection)
	local size = render3d.GetRenderSize()
	block.render_size[0] = size.x
	block.render_size[1] = size.y
	local viewport = camera:GetViewport()
	block.jitter[0] = camera:GetJitter().x * size.x / viewport.w
	block.jitter[1] = camera:GetJitter().y * size.y / viewport.h
	camera:GetPosition():CopyToFloatPointer(block.camera_position)
	block.normal_map_strength = normal_map_strength:Get()
	block.terrain_only = gbuffer_inspect.IsTerrainOnly() and 1 or 0
	block.noise_phase = render3d.GetNoisePhase()
	block.view_scale = camera:GetScale()
	block.mip_bias = render3d.GetMaterialMipBias()
	return block
end

render3d.camera_block.Write = render3d.WriteCameraBlock

function render3d.GetMaterialMipBias()
	local bias = math.log(render3d.GetRenderSize().y / render.GetRenderImageSize().y) / math.log(2)

	if render3d.IsJitteredAntiAliasingEnabled() then return bias - 1 end

	return bias
end

render3d.previous_jitter = Vec2(0, 0)
render3d.prev_camera_block = {
	{"prev_view", "mat4"},
	{"prev_projection", "mat4"},
}

function render3d.WritePreviousCameraBlock(self, block)
	local camera = render3d.GetCamera()
	local view = render3d.GetPreviousViewMatrix() or camera:BuildViewMatrix()
	local projection = render3d.GetPreviousProjectionMatrix() or camera:BuildProjectionMatrix()
	view:CopyToFloatPointer(block.prev_view)
	projection:CopyToFloatPointer(block.prev_projection)
	return block
end

render3d.prev_camera_block.Write = render3d.WritePreviousCameraBlock
render3d.common_block = {
	{"time", "float"},
}

function render3d.WriteCommonBlock(self, block)
	block.time = system.GetElapsedTime()
	return block
end

render3d.common_block.Write = render3d.WriteCommonBlock
pvars.StartGroup("Rendering", "G-buffer", {store = false})
render3d.velocity_enabled = pvars.Setup2{
	key = "velocity_buffer",
	default = true,
	friendly = "velocity buffer",
	help = "consumers follow moving surfaces, off they reproject through the previous camera only",
}
pvars.EndGroup()
render3d.EMISSIVE_REFERENCE_LUMINANCE = 2000.0
render3d.EMISSIVE_MAX_LUMINANCE = 64512.0 * 256.0
render3d.SUBSURFACE_MIN_ALBEDO = 0.05

function render3d.GetEmissiveGLSL()
	return (
		"#ifndef EMISSIVE_REFERENCE_LUMINANCE\n#define EMISSIVE_REFERENCE_LUMINANCE %.1f\n#define EMISSIVE_MAX_LUMINANCE %.1f\n#endif\n"
	):format(render3d.EMISSIVE_REFERENCE_LUMINANCE, render3d.EMISSIVE_MAX_LUMINANCE)
end

render3d.last_frame_block = {
	{"last_frame_tex", "int"},
}

function render3d.WriteLastFrameBlock(self, block)
	if not render3d.ShouldUseLastFrameHistory() then
		block.last_frame_tex = -1
		return block
	end

	if not render3d.IsPassEnabled("lighting") then
		block.last_frame_tex = -1
		return block
	end

	local prev_idx = (system.GetFrameNumber() + 1) % 2 + 1
	block.last_frame_tex = self:GetTextureIndex(render3d.pipelines.lighting:GetFramebuffer(prev_idx):GetAttachment("color"))
	return block
end

render3d.last_frame_block.Write = render3d.WriteLastFrameBlock

function render3d.GetActiveRenderContext()
	return render3d.active_render_context
end

local function context_value(field, fallback)
	local context = render3d.GetActiveRenderContext()

	if context and context[field] ~= nil then return context[field] end

	return fallback
end

local function context_bool(field, fallback)
	local context = render3d.GetActiveRenderContext()

	if context and context[field] ~= nil then return context[field] == true end

	return fallback
end

function render3d.GetRenderSize()
	local context = render3d.GetActiveRenderContext()

	if context and context.render_size then return context.render_size end

	return render3d.GetInternalRenderSize()
end

function render3d.GetDrawGeometry()
	return context_value("draw_geometry", nil)
end

function render3d.IsSkyTransparent()
	return context_bool("transparent_sky", false)
end

function render3d.AreLightsOverridden()
	return context_value("lights", nil) ~= nil
end

function render3d.GetEnvironment()
	return context_value("environment", nil)
end

function render3d.IsSkyFromProbe()
	local environment = render3d.GetEnvironment()
	return environment ~= nil and environment:GetSourceTexture() == nil
end

function render3d.ShouldUseLastFrameHistory()
	return context_bool("allow_last_frame_history", true)
end

function render3d.ShouldUseEnvProbes()
	return context_bool("allow_envprobe", true)
end

function render3d.ShouldUseProbeReflections()
	return context_bool("allow_probe_reflections", render3d.ShouldUseEnvProbes())
end

function render3d.CutCamera()
	render3d.camera_cut_frame = system.GetFrameNumber()
end

function render3d.IsCameraCut()
	return render3d.camera_cut_frame == system.GetFrameNumber()
end

-- for a change that has no motion vectors to follow it (geometry reshaped in place): the anti-aliasing starts
-- over from this frame, which shows as aliasing for a few frames instead of the old picture smeared over the new
function render3d.DropAAHistory()
	render3d.aa_history_drop_frame = system.GetFrameNumber()
end

function render3d.IsAAHistoryDropped()
	return render3d.IsCameraCut() or
		render3d.aa_history_drop_frame == system.GetFrameNumber()
end

function render3d.GetPreviousViewMatrix()
	local context = render3d.GetActiveRenderContext()

	if context and context.prev_view_matrix ~= nil then
		return context.prev_view_matrix
	end

	if render3d.IsCameraCut() then return render3d.GetCamera():BuildViewMatrix() end

	return render3d.prev_view_matrix
end

do
	local jittered = Matrix44()

	function render3d.GetPreviousProjectionMatrix()
		local context = render3d.GetActiveRenderContext()

		if context and context.prev_projection_matrix ~= nil then
			return context.prev_projection_matrix
		end

		local camera = render3d.GetCamera()
		local previous = render3d.IsCameraCut() and
			camera:BuildUnjitteredProjectionMatrix() or
			render3d.prev_projection_matrix
		return previous:GetMultiplied(camera:GetJitterMatrix(), jittered)
	end
end

function render3d.IsPipelineEnabled(name)
	local context = render3d.GetActiveRenderContext()
	local pipeline_flags = context and context.pipeline_flags or nil

	if pipeline_flags and pipeline_flags[name] ~= nil then
		return pipeline_flags[name] == true
	end

	return true
end

function render3d.PushRenderContext(context)
	render3d.render_context_stack = render3d.render_context_stack or {}
	table.insert(
		render3d.render_context_stack,
		{
			pipelines = render3d.pipelines,
			pipelines_i = render3d.pipelines_i,
			context = render3d.active_render_context,
		}
	)
	render3d.active_render_context = context

	if context then
		if context.pipelines then render3d.pipelines = context.pipelines end

		if context.pipelines_i then render3d.pipelines_i = context.pipelines_i end

		if context.camera then render3d.PushCamera(context.camera) end
	end

	return context
end

function render3d.PopRenderContext()
	render3d.render_context_stack = render3d.render_context_stack or {}
	local state = table.remove(render3d.render_context_stack)

	if not state then return nil end

	local popped = render3d.active_render_context

	if popped and popped.camera then render3d.PopCamera() end

	render3d.pipelines = state.pipelines
	render3d.pipelines_i = state.pipelines_i
	render3d.active_render_context = state.context
	return render3d.active_render_context
end

function render3d.WithRenderContext(context, callback)
	render3d.PushRenderContext(context)
	local ok, a, b, c, d = xpcall(callback, debug.traceback)
	render3d.PopRenderContext()

	if not ok then error(a, 0) end

	return a, b, c, d
end

local default_pass_paths = {
	"goluwa/render3d/lighting/light_grid_pass.lua",
	"goluwa/render3d/media/air_grid_pass.lua",
	"goluwa/render3d/surfaces/surface_cache_pass.lua",
	"goluwa/render3d/weather/runoff_pass.lua",
	"goluwa/render3d/lighting/sky_occlusion_pass.lua",
	"goluwa/render3d/gbuffer/pass.lua",
	"goluwa/render3d/sky/aurora_pass.lua",
	"goluwa/render3d/sky/clouds_pass.lua",
	"goluwa/render3d/shadows/terrain_shadow_pass.lua",
	"goluwa/render3d/lighting/ambient_occlusion_pass.lua",
	"goluwa/render3d/raytraced/world_cache_pass.lua",
	"goluwa/render3d/raytraced/radiance_pass.lua",
	"goluwa/render3d/media/fluid_volumes_pass.lua",
	"goluwa/render3d/shadows/ray_shadows_pass.lua",
	"goluwa/render3d/raytraced/caustics_pass.lua",
	"goluwa/render3d/lighting/pass.lua",
	"goluwa/render3d/raytraced/path_trace_pass.lua",
	"goluwa/render3d/lighting/subsurface_pass.lua",
	"goluwa/render3d/water/pass.lua",
	"goluwa/render3d/media/volumetric_fog_pass.lua",
	"goluwa/render3d/media/depth_fog_pass.lua",
	"goluwa/render3d/media/depth_fog_pass.lua",
	"goluwa/render3d/media/mirage_pass.lua",
	"goluwa/render3d/media/camera_medium_pass.lua",
	"goluwa/render3d/aa/dlss_layers_pass.lua",
	"goluwa/render3d/vfx/particles_pass.lua",
	"goluwa/render3d/translucent/pass.lua",
	"goluwa/render3d/gbuffer/forward_overlay_pass.lua",
	"goluwa/render3d/aa/edge_aa_pass.lua",
	"goluwa/render3d/aa/taa_pass.lua",
	"goluwa/render3d/aa/dlss_pass.lua",
	"goluwa/render3d/aa/ssaa_pass.lua",
	"goluwa/render3d/aa/fxaa_pass.lua",
	"goluwa/render3d/aa/easu_pass.lua",
	"goluwa/render3d/post/effects_post_pass.lua",
	"goluwa/render3d/media/mirage_shimmer_pass.lua",
	"goluwa/render3d/post/screen_fields_pass.lua",
	"goluwa/render3d/post/corruption_pass.lua",
	"goluwa/render3d/lighting/ambient_occlusion_debug_pass.lua",
	"goluwa/render3d/scene/emitters_debug_pass.lua",
	"goluwa/render3d/raytraced/world_cache_debug_pass.lua",
	"goluwa/render3d/gbuffer/inspect_pass.lua",
	"goluwa/render3d/post/blit_pass.lua",
	"goluwa/render3d/post/filters_pass.lua",
}
render3d.default_pass_paths = default_pass_paths
render3d.bundles = render3d.bundles or table.weak("k")
render3d.bundle_of_pipelines = render3d.bundle_of_pipelines or table.weak("k")
local bundle_of_pipelines = render3d.bundle_of_pipelines
local get_sorted_passes

do
	local registered_passes = table.weak("k")

	local function register_pass_pipelines(pass)
		if registered_passes[pass] then return end

		registered_passes[pass] = true

		for _, source_config in ipairs(list.flatten(pass:GetPipelines())) do
			pipeline_registry.Register{
				Name = source_config.Name,
				Group = "render3d " .. pass:GetName(),
				Create = function()
					return create_pipeline(table.copy(source_config))
				end,
			}
		end
	end

	function get_sorted_passes()
		local names = {}

		for i, path in ipairs(default_pass_paths) do
			names[i] = import(path):GetName()
		end

		local sorted = RenderPass.GetSorted(names)

		for _, pass in ipairs(sorted) do
			register_pass_pipelines(pass)
		end

		return sorted
	end
end

render3d.GetSortedPasses = get_sorted_passes

local function rebuild_default_bundles()
	for bundle in pairs(render3d.bundles) do
		if not bundle.options.passes then
			local ok, err = pcall(render3d.RebuildPipelineBundleAsync, bundle)

			if not ok then logn("failed to rebuild pipelines: ", err) end
		end
	end
end

event.AddListener("Render3DPassToggled", "render3d_optional_passes", function(name, value, initial)
	if not initial and RenderPass.Get(name):GetOptional() then
		rebuild_default_bundles()
	end
end)

function render3d.IsBundlePassEnabled(bundle, name)
	local pass = bundle.passes[name]
	return pass ~= nil and pass:IsActive()
end

function render3d.HasPass(name)
	return bundle_of_pipelines[render3d.pipelines].passes[name] ~= nil
end

function render3d.GetSceneColorFramebuffer(name, inclusive)
	local bundle = bundle_of_pipelines[render3d.pipelines]
	local sorted = render3d.sorted_passes
	local start

	for i = #sorted, 1, -1 do
		if sorted[i].Name == name then
			start = inclusive and i or i - 1

			break
		end
	end

	if not start then
		error("render3d.GetSceneColorFramebuffer: unknown pass " .. name, 2)
	end

	for i = start, 1, -1 do
		local pass = sorted[i]

		if pass.SceneColorFramebuffer and bundle.passes[pass.Name] then
			local framebuffer = pass:SceneColorFramebuffer()

			if framebuffer then return framebuffer end
		end
	end
end

function render3d.GetSceneColor(name, inclusive)
	local framebuffer = render3d.GetSceneColorFramebuffer(name, inclusive)
	return framebuffer and framebuffer:GetAttachment("color")
end

function render3d.IsPassEnabled(name)
	return render3d.IsBundlePassEnabled(bundle_of_pipelines[render3d.pipelines], name) and
		render3d.IsPipelineEnabled(name)
end

pvars.StartGroup("Post", "Anti-aliasing", {store = false})
local anti_aliasing = pvars.Setup2{
	key = "r_aa",
	default = "taa",
	enums = {
		"auto",
		"taa",
		"dlss",
		"dlss_rr",
		"edge_aa",
		"edge_aa_t",
		"fxaa",
		"ssaa",
		"none",
	},
	help = "auto is dlss_rr when NVIDIA's ray reconstruction is available (it downloads the libraries on first use, see r_dlss_download), then dlss, otherwise taa. taa resolves jittered frames over time, dlss is nvidia dlss super resolution (anti-aliasing and upscaling by a network, nvidia gpus only), dlss_rr is dlss ray reconstruction (the network also denoises, it takes albedo and normal guides beside the color), edge_aa smooths detected edges by their shape, edge_aa_t is edge_aa with two jittered frames averaged on top, fxaa blurs along high contrast edges, ssaa averages jittered frames while the camera is still, as a reference",
}
local upscale_height = pvars.Setup2{
	key = "r_upscale_height",
	default = -1,
	integer = true,
	help = "the height in pixels the 3d scene is rendered at before it is upscaled to the window, the width follows the window's aspect. taa upscales temporally (fsr3), dlss and dlss_rr with DLSS, the other anti-aliasing modes spatially (fsr1's easu). -1, or a height at or above the window's, renders at the window size, except under dlss_rr, which renders at the gi's height (radiance_height)",
	callback = function(value)
		assert(value == -1 or value > 0, "r_upscale_height must be -1 or more than 0")
	end,
}
local upscale_output_height = pvars.Setup2{
	key = "r_upscale_output_height",
	default = -1,
	integer = true,
	help = "the height in pixels taa upscales the 3d scene to, which the effects after it and the tonemapper also run at. the picture is stretched from there to the window, softer but cheaper: what these cost goes by their pixels. -1, or a height at or above the window's, is the window's size",
	callback = function(value)
		assert(value == -1 or value > 0, "r_upscale_output_height must be -1 or more than 0")
	end,
}
pvars.EndGroup()

do
	local cached = Vec2(0, 0)
	local settled_size
	local pending_size
	local pending_frames = 0

	-- a window being dragged or maximized changes size every frame, and rebuilding every internal target each time
	-- keeps the old sets alive until their frames finish, so the scene follows the window once its size holds
	function render3d.UpdateSettledWindowSize()
		local size = render.GetRenderImageSize()

		if not settled_size or size.x == settled_size.x and size.y == settled_size.y then
			settled_size = settled_size or size:Copy()
			pending_size = nil
			return
		end

		if pending_size and size.x == pending_size.x and size.y == pending_size.y then
			pending_frames = pending_frames + 1

			if pending_frames >= 3 then
				settled_size = size:Copy()
				pending_size = nil
			end
		else
			pending_size = size:Copy()
			pending_frames = 1
		end
	end

	function render3d.GetInternalRenderSize()
		local size = settled_size or render.GetRenderImageSize()
		local height = upscale_height:Get()

		-- ray reconstruction needs the gi per pixel, so the scene renders at the gi's height and DLSS upscales
		if height == -1 and render3d.GetAntiAliasingMode() == "dlss_rr" then
			height = radiance.GetHeightCap()
		end

		if height == -1 or height >= size.y then return size end

		local width = math.max(1, math.floor(size.x * height / size.y + 0.5))

		if cached.x ~= width or cached.y ~= height then cached = Vec2(width, height) end

		return cached
	end
end

do
	local cached = Vec2(0, 0)

	-- what taa and everything after it run at, up to the last copy to the window
	function render3d.GetUpscaledSize()
		local size = render.GetRenderImageSize()
		local height = upscale_output_height:Get()

		if height == -1 or height >= size.y or render3d.GetAntiAliasingMode() ~= "taa" then
			return size
		end

		height = math.max(height, render3d.GetInternalRenderSize().y)

		if height >= size.y then return size end

		local width = math.max(1, math.floor(size.x * height / size.y + 0.5))

		if cached.x ~= width or cached.y ~= height then cached = Vec2(width, height) end

		return cached
	end
end

function render3d.IsUpscaling()
	local internal = render3d.GetRenderSize()
	local output = render.GetRenderImageSize()
	return internal.x ~= output.x or internal.y ~= output.y
end

do
	local pass_of_mode = {dlss_rr = "dlss"}

	local function resolve_anti_aliasing_mode()
		local mode = anti_aliasing:Get()

		if mode ~= "auto" then return mode end

		if not render3d.HasPass("dlss") then return "taa" end

		if dlss.IsAvailable(ngx.Feature.RayReconstruction) then return "dlss_rr" end

		if dlss.IsAvailable(ngx.Feature.SuperSampling) then return "dlss" end

		return "taa"
	end

	local resolved_mode = anti_aliasing:Get() == "auto" and "taa" or anti_aliasing:Get()

	-- once per frame before any pass records, so a change can rebuild framebuffers (the gi resolution follows ray reconstruction)
	function render3d.UpdateAntiAliasingMode()
		local mode = resolve_anti_aliasing_mode()

		if mode == resolved_mode then return end

		resolved_mode = mode
		event.Call("AntiAliasingModeChanged", mode)
	end

	function render3d.GetAntiAliasingMode()
		return resolved_mode
	end

	function render3d.IsAntiAliasingEnabled(mode)
		if render3d.GetAntiAliasingMode() ~= mode then return false end

		if mode == "edge_aa_t" then
			return render3d.IsPassEnabled("edge_aa") and render3d.IsPassEnabled("taa")
		end

		return render3d.IsPassEnabled(pass_of_mode[mode] or mode)
	end
end

function render3d.GetNoisePhase()
	if render3d.IsAntiAliasingEnabled("edge_aa_t") then
		return system.GetFrameNumber() % 2 * 0.5
	end

	if render3d.IsTemporalAntiAliasingEnabled() then
		return system.GetFrameNumber() % 16 * 0.618034
	end

	return 0
end

function render3d.GetTemporalFrame()
	if render3d.IsTemporalAntiAliasingEnabled() then
		return system.GetFrameNumber()
	end

	return 0
end

function render3d.IsDenoisingBypassed()
	return render3d.IsAntiAliasingEnabled("dlss_rr")
end

function render3d.IsJitteredAntiAliasingEnabled()
	return render3d.IsAntiAliasingEnabled("taa") or
		render3d.IsAntiAliasingEnabled("dlss") or
		render3d.IsAntiAliasingEnabled("dlss_rr")
end

function render3d.IsTemporalAntiAliasingEnabled()
	return render3d.IsJitteredAntiAliasingEnabled() or
		render3d.IsAntiAliasingEnabled("edge_aa_t") or
		render3d.IsAntiAliasingEnabled("ssaa")
end

local variant_builders = {}

local function create_pipeline_variant(bundle, name, variant)
	local builder = variant_builders[name]
	local config = builder.build(variant)
	config.Name = name .. "[" .. builder.label(variant) .. "]"
	local pipeline = create_pipeline(config)
	pipeline_manifest.SetRecipe(config.Name, {kind = "variant", builder = name, key = builder.save(variant)})
	bundle.variants[name][variant] = pipeline
	bundle.pipelines_i[#bundle.pipelines_i + 1] = pipeline
	bundle.pipelines[config.Name] = pipeline
	return pipeline
end

local function fill_pipeline_bundle(bundle)
	local options = bundle.options
	local framebuffer_size = options.framebuffer_size
	local filter = options.filter
	local include_names = options.include_names
	local exclude_names = options.exclude_names or {}
	local sorted = get_sorted_passes()
	render3d.sorted_passes = sorted
	local output_pass_names = {}
	bundle.variants = {}

	for _, pass in ipairs(sorted) do
		if pass:GetName() == "taa" or output_pass_names.taa then
			output_pass_names[pass:GetName()] = true
		end
	end

	local passes = options.passes

	if passes then
		local present = {}

		for _, pass in ipairs(passes) do
			present[pass:GetName()] = true
		end

		for _, pass in ipairs(passes) do
			for _, name in ipairs(pass:GetRequires()) do
				if not present[name] then
					error(
						"render pass " .. pass:GetName() .. " requires the " .. name .. " pass, which is not in the bundle",
						2
					)
				end
			end
		end
	else
		local built = {}

		for _, pass in ipairs(sorted) do
			if pass:ShouldBuild() then built[pass:GetName()] = true end
		end

		local dropped = true

		while dropped do
			dropped = false

			for _, pass in ipairs(sorted) do
				if built[pass:GetName()] then
					for _, name in ipairs(pass:GetRequires()) do
						if not built[name] then
							built[pass:GetName()] = nil
							dropped = true

							break
						end
					end
				end
			end
		end

		passes = {}

		for _, pass in ipairs(sorted) do
			if built[pass:GetName()] then passes[#passes + 1] = pass end
		end
	end

	for _, pass in ipairs(passes) do
		local pass_name = pass:GetName()

		for _, source_config in ipairs(list.flatten(pass:GetPipelines())) do
			local name = source_config.Name

			if
				not exclude_names[name] and
				(
					not include_names or
					include_names[name]
				)
				and
				(
					not filter or
					filter(name, source_config) ~= false
				)
			then
				local config = table.copy(source_config)
				local is_enabled = config.IsEnabled
				local is_fallback = config.Fallback == true
				config.TimingGroup = config.TimingGroup or
					(
						pass:GetGroup() ~= "" and
						pass:GetGroup()
					)
					or
					nil

				if is_fallback then
					config.IsEnabled = function()
						return not pass:IsActive() and (not is_enabled or is_enabled())
					end
				else
					config.IsEnabled = function()
						return pass:IsActive() and pass:ShouldDraw() and (not is_enabled or is_enabled())
					end
				end

				if framebuffer_size and not config.FramebufferSize then
					config.FramebufferSize = {
						x = framebuffer_size.x,
						y = framebuffer_size.y,
					}
				end

				local resolution

				if not config.FramebufferSize then
					resolution = config.Resolution or output_pass_names[pass_name] and "upscaled" or "internal"
					config.FramebufferSize = resolution == "upscaled" and
						render3d.GetUpscaledSize or
						render3d.GetInternalRenderSize
				end

				local pipeline = create_pipeline(config, resolution)
				bundle.pipelines_i[#bundle.pipelines_i + 1] = pipeline
				bundle.pipelines[name] = pipeline
				bundle.passes[pass_name] = pass
			end
		end
	end

	for name, builder in pairs(variant_builders) do
		if
			not exclude_names[name] and
			(
				not include_names or
				include_names[name]
			)
			and
			(
				not filter or
				filter(name, builder) ~= false
			)
		then
			bundle.variants[name] = {}

			for _, variant in ipairs(builder.prewarm) do
				create_pipeline_variant(bundle, name, variant)
			end
		end
	end
end

local function adopt_pipeline_variants(bundle, fresh)
	for name, fresh_variants in pairs(fresh.variants) do
		for variant, old in pairs(bundle.variants[name] or {}) do
			if not fresh_variants[variant] then
				list.remove_value(bundle.pipelines_i, old)
				bundle.pipelines[old.name] = nil
				old:Remove()
			end
		end

		bundle.variants[name] = fresh_variants
	end
end

function render3d.RegisterPipelineVariants(name, builder)
	assert(builder.save and builder.load, "pipeline variants of " .. name .. " need save and load")
	variant_builders[name] = builder
end

pipeline_registry.RegisterRecipeKind("variant", function(recipe)
	local builder = variant_builders[recipe.builder]

	if
		not builder or
		not render3d.pipelines or
		not render3d.HasPipelineVariants(recipe.builder)
	then
		return nil
	end

	local variant = builder.load(recipe.key)

	if variant == nil then return nil end

	return function()
		return render3d.GetPipelineVariant(recipe.builder, variant)
	end
end)

function render3d.HasPipelineVariants(name)
	return bundle_of_pipelines[render3d.pipelines].variants[name] ~= nil
end

function render3d.GetPipelineVariants(name)
	return bundle_of_pipelines[render3d.pipelines].variants[name]
end

function render3d.GetPipelineVariant(name, variant)
	local bundle = bundle_of_pipelines[render3d.pipelines]
	return bundle.variants[name][variant] or create_pipeline_variant(bundle, name, variant)
end

do
	local BUILD_SHARE = 0.25
	local build_frame = -1
	local build_seconds = 0

	-- writing a pipeline's source takes milliseconds of this thread before other threads compile it, so a pipeline that
	-- something else can stand in for is built through this: nil once building took its share of the frame
	function render3d.BuildInShare(build, ...)
		local frame = system.GetFrameNumber()

		if frame ~= build_frame then
			build_frame = frame
			build_seconds = 0
		end

		if build_seconds > system.GetUnscaledFrameTime() * BUILD_SHARE then return end

		local start = system.GetTime()
		local pipeline = build(...)
		build_seconds = build_seconds + system.GetTime() - start
		return pipeline
	end
end

-- the variant once it has compiled, nil until then
function render3d.RequestPipelineVariant(name, variant)
	local bundle = bundle_of_pipelines[render3d.pipelines]
	local pipeline = bundle.variants[name][variant] or
		render3d.BuildInShare(create_pipeline_variant, bundle, name, variant)

	if pipeline and render3d.IsPipelineReady(pipeline) then return pipeline end
end

function render3d.IsPipelineReady(pipeline)
	return not pipeline.pipeline or pipeline.pipeline.pipeline:IsReady()
end

function render3d.GetPipelineError(pipeline)
	return pipeline.pipeline and pipeline.pipeline.pipeline:GetError()
end

function render3d.CreatePipelineBundle(options)
	local bundle = {
		pipelines = {},
		pipelines_i = {},
		passes = {},
		options = options or {},
	}
	local ok, err = xpcall(fill_pipeline_bundle, debug.traceback, bundle)

	if not ok then
		remove_pipeline_bundle(bundle)
		error(err, 0)
	end

	bundle_of_pipelines[bundle.pipelines] = bundle
	render3d.bundles[bundle] = true
	return bundle
end

local pending_rebuilds = {}

readiness.AddSource("pipelines rebuilding", function()
	return pending_rebuilds[1] ~= nil
end)

local function build_whole_bundle(bundle)
	for i = #pending_rebuilds, 1, -1 do
		local entry = pending_rebuilds[i]

		if entry.bundle == bundle and entry.whole then
			table.remove(pending_rebuilds, i)
			remove_pipeline_bundle(entry.fresh)
		end
	end

	local fresh = {
		pipelines = {},
		pipelines_i = {},
		passes = {},
		options = bundle.options,
	}
	local ok, err = xpcall(fill_pipeline_bundle, debug.traceback, fresh)

	if not ok then
		remove_pipeline_bundle(fresh)
		error(err, 0)
	end

	return fresh
end

local function adopt_whole_bundle(bundle, fresh)
	render.GetDevice():WaitIdle()
	remove_pipeline_bundle(bundle)
	table.clear(bundle.passes)

	for name, pass in pairs(fresh.passes) do
		bundle.passes[name] = pass
	end

	for name, pipeline in pairs(fresh.pipelines) do
		bundle.pipelines[name] = pipeline
	end

	for i, pipeline in ipairs(fresh.pipelines_i) do
		bundle.pipelines_i[i] = pipeline
	end

	bundle.variants = fresh.variants
	collectgarbage()
end

function render3d.RebuildPipelineBundle(bundle)
	adopt_whole_bundle(bundle, build_whole_bundle(bundle))
end

-- as text, to compare by
local function get_resolution_size(resolution)
	local size = resolution == "upscaled" and
		render3d.GetUpscaledSize() or
		render3d.GetInternalRenderSize()
	return size.x .. "x" .. size.y
end

local function recreate_framebuffers(bundle, resolution)
	for _, pipeline in ipairs(bundle.pipelines_i) do
		if pipeline.resolution == resolution and pipeline.framebuffers then
			pipeline:RecreateFramebuffers()
		end
	end
end

function render3d.RebuildPipelineBundleAsync(bundle)
	local fresh = build_whole_bundle(bundle)
	pending_rebuilds[#pending_rebuilds + 1] = {
		bundle = bundle,
		fresh = fresh,
		whole = true,
		sizes = {
			internal = get_resolution_size("internal"),
			upscaled = get_resolution_size("upscaled"),
		},
	}
end

function render3d.ReloadPasses(paths)
	for _, path in ipairs(paths) do
		if import.loaded[path] then
			import.loaded[path] = nil
			import(path)
		end
	end

	for bundle in pairs(render3d.bundles) do
		local ok, err = pcall(render3d.RebuildPipelineBundleAsync, bundle)

		if not ok then logn("failed to rebuild pipelines: ", err) end
	end
end

function render3d.RebuildPipeline(bundle, name)
	local options = table.shallow_copy(bundle.options)
	options.include_names = {[name] = true}
	local fresh = {pipelines = {}, pipelines_i = {}, passes = {}, options = options}
	local ok, err = xpcall(fill_pipeline_bundle, debug.traceback, fresh)

	if not ok then
		remove_pipeline_bundle(fresh)
		error(err, 0)
	end

	local pipeline = fresh.pipelines[name]
	local old = bundle.pipelines[name]

	if not pipeline or not old then
		remove_pipeline_bundle(fresh)
		return
	end

	local compiled, compile_err = pcall(pipeline.Wait, pipeline)

	if not compiled then
		remove_pipeline_bundle(fresh)
		error(compile_err, 0)
	end

	render.GetDevice():WaitIdle()

	for i, other in ipairs(bundle.pipelines_i) do
		if other == old then bundle.pipelines_i[i] = pipeline end
	end

	bundle.pipelines[name] = pipeline
	old:Remove()
end

do
	local pending = pending_rebuilds

	function render3d.RebuildPipelinesAsync(bundle, names, on_done)
		local include_names = {}

		for _, name in ipairs(names) do
			include_names[name] = true
		end

		local options = table.shallow_copy(bundle.options)
		options.include_names = include_names
		local fresh = {pipelines = {}, pipelines_i = {}, passes = {}, options = options}
		local ok, err = xpcall(fill_pipeline_bundle, debug.traceback, fresh)

		if not ok then
			remove_pipeline_bundle(fresh)
			error(err, 0)
		end

		pending[#pending + 1] = {bundle = bundle, fresh = fresh, on_done = on_done}
	end

	function render3d.IsRebuildingPipelines(bundle)
		for _, entry in ipairs(pending) do
			if entry.bundle == bundle then return true end
		end

		return false
	end

	local function adopt_ready_rebuilds()
		for i = #pending, 1, -1 do
			local entry = pending[i]
			local ready = true
			local err

			for _, pipeline in ipairs(entry.fresh.pipelines_i) do
				err = render3d.GetPipelineError(pipeline)

				if err then
					logn("failed to rebuild pipeline ", pipeline.name, ": ", err)

					break
				end

				if not render3d.IsPipelineReady(pipeline) then ready = false end
			end

			if err then
				table.remove(pending, i)
				remove_pipeline_bundle(entry.fresh)

				if entry.on_done then entry.on_done(err) end
			elseif ready then
				table.remove(pending, i)
				local bundle, fresh = entry.bundle, entry.fresh

				if entry.whole and render3d.bundles[bundle] then
					adopt_whole_bundle(bundle, fresh)

					for resolution, old_size in pairs(entry.sizes) do
						if old_size ~= get_resolution_size(resolution) then
							recreate_framebuffers(bundle, resolution)
						end
					end
				elseif render3d.bundles[bundle] then
					render.GetDevice():WaitIdle()

					for name, pipeline in pairs(fresh.pipelines) do
						local old = bundle.pipelines[name]

						if old then
							for index, other in ipairs(bundle.pipelines_i) do
								if other == old then bundle.pipelines_i[index] = pipeline end
							end

							old:Remove()
						else
							bundle.pipelines_i[#bundle.pipelines_i + 1] = pipeline
						end

						bundle.pipelines[name] = pipeline
					end

					adopt_pipeline_variants(bundle, fresh)
				else
					remove_pipeline_bundle(fresh)
				end

				if entry.on_done then entry.on_done() end
			end
		end
	end

	event.AddListener("Update", "render3d_async_pipelines", adopt_ready_rebuilds)

	function render3d.FinishPipelineRebuilds()
		for _, entry in ipairs(pending) do
			for _, pipeline in ipairs(entry.fresh.pipelines_i) do
				pipeline:Wait()
			end
		end

		adopt_ready_rebuilds()
	end
end

event.AddListener("ModulesReloaded", "render3d_pipelines", function(paths)
	for _, path in ipairs(paths) do
		local module = import.loaded[path]

		if type(module) == "table" and module.Type == "render3d_pass" then
			for bundle in pairs(render3d.bundles) do
				local ok, err = pcall(render3d.RebuildPipelineBundle, bundle)

				if not ok then logn("failed to rebuild pipelines: ", err) end
			end

			return
		end
	end
end)

function render3d.RemovePipelineBundle(bundle)
	render3d.bundles[bundle] = nil
	remove_pipeline_bundle(bundle)
end

do
	local last = {}

	local function update(resolution)
		local size = get_resolution_size(resolution)

		if size == last[resolution] then return false end

		local first = not last[resolution]
		last[resolution] = size

		if first then return false end

		for bundle in pairs(render3d.bundles) do
			recreate_framebuffers(bundle, resolution)
		end

		return true
	end

	function render3d.UpdateInternalRenderSize()
		update("upscaled")

		if update("internal") then
			event.Call("Render3DInternalSizeChanged", render3d.GetInternalRenderSize())
		end
	end
end

function render3d.RunPipelineBundle(bundle, cmd, context)
	if not bundle or not bundle.pipelines_i then return end

	local active_context = context or {}
	active_context.pipelines = bundle.pipelines
	active_context.pipelines_i = bundle.pipelines_i

	render3d.WithRenderContext(active_context, function()
		for _, pipeline in ipairs(bundle.pipelines_i) do
			pipeline:ResetFrameUploads()

			if
				pipeline.draw_in_prerender and
				render3d.IsPipelineEnabled(pipeline.name) and
				(
					not pipeline.is_enabled or
					pipeline.is_enabled()
				)
			then
				pipeline:Draw(cmd)
			end
		end
	end)
end

function render3d.Initialize(config)
	render3d.initializing = true

	if render3d.main_pipeline_bundle then
		render3d.RemovePipelineBundle(render3d.main_pipeline_bundle)
	end

	render3d.main_pipeline_bundle = render3d.CreatePipelineBundle(config and {passes = config.passes})
	render3d.pipelines = render3d.main_pipeline_bundle.pipelines
	render3d.pipelines_i = render3d.main_pipeline_bundle.pipelines_i
	local size = render.GetRenderImageSize()
	render3d.camera:SetViewport(Rect(0, 0, size.x, size.y))
	render3d.GetMainCamera():SetJitter(Vec2(0, 0))
	local startup_pass_names = table.weak("k")
	local Visual = import("goluwa/entities/components/visual.lua").Library

	local function is_pass_drawn(pipeline, water_needed, ocean_enabled)
		return pipeline.name ~= "blit" and
			pipeline.draw_in_prerender and
			(
				not pipeline.is_enabled or
				pipeline.is_enabled()
			)
			and
			not (
				pipeline.needs_water and
				not water_needed
			)
			and
			not (
				pipeline.needs_ocean and
				not ocean_enabled
			)
	end

	local function draw_pass(pipeline)
		local pass_started = startup.Start()
		pipeline:Draw()
		event.Call("Render3DPassDrawn", pipeline, pipeline.name == "gbuffer" and "raster" or "draw")

		if not startup.ready_time then
			local pass_name = startup_pass_names[pipeline]

			if not pass_name then
				pass_name = "render pass: " .. pipeline.name
				startup_pass_names[pipeline] = pass_name
			end

			startup.Add(pass_name, pass_started)
		end

		if pipeline.name == "gbuffer" then
			local visibility = import("goluwa/render3d/gbuffer/visibility.lua")

			if visibility.enabled then
				visibility.Resolve(render.GetCommandBuffer(), pipeline:GetFramebuffer())
			end

			import("goluwa/render3d/surfaces/projected_decals.lua").Resolve(render.GetCommandBuffer(), pipeline:GetFramebuffer())
			event.Call("Render3DPassDrawn", pipeline, "resolve")
			gpu_culling.PrepareMainViewHiZ(render.GetCommandBuffer())
		end
	end

	event.AddListener(
		"PreFrame",
		"render3d_scene",
		function()
			Visual.UpdateScene()
		end,
		{priority = 100}
	)

	event.AddListener("PreRenderPass", "render3d", function()
		if not render3d.pipelines.gbuffer then return end

		local pre_render_started = startup.Start()
		render3d.UpdateAntiAliasingMode()
		render3d.UpdateSettledWindowSize()
		render3d.UpdateInternalRenderSize()

		for _, pipeline in ipairs(render3d.pipelines_i) do
			if pipeline.pre_render then pipeline:pre_render() end
		end

		skinning.Dispatch(render.GetCommandBuffer())

		if not startup.ready_time then
			startup.Add("render pass: pre_render hooks, skinning", pre_render_started)
		end

		Visual.UpdateScene()
		local camera = render3d.GetCamera()
		local view_projection = camera:BuildViewMatrix() * camera:BuildUnjitteredProjectionMatrix()
		cluster_lod.SetView(view_projection, camera:GetPosition(), render.GetRenderImageSize().y)
		scene_rt.Update(render.GetCommandBuffer())
		import("goluwa/render3d/lighting/scene_lights.lua").Update(render.GetCommandBuffer())

		if not (render3d.camera_stack and #render3d.camera_stack > 1) then
			scene_draw.frustum_planes = scene_draw.frustum_planes or ffi.new("float[24]")
			gpu_culling.ExtractFrustumPlanes(view_projection, scene_draw.frustum_planes, 1)
			scene_draw.Cull(
				render.GetCommandBuffer(),
				view_projection,
				scene_draw.frustum_planes,
				camera:GetPosition(),
				render.GetRenderImageSize().y,
				gpu_culling.culling_enabled
			)
		end

		local ocean_enabled = render3d.IsOceanEnabled()
		local water_needed = render3d.IsWaterEnabled()
		local last_compute

		if render.HasComputeQueue() then
			for i, pipeline in ipairs(render3d.pipelines_i) do
				if
					pipeline.queue == "compute" and
					is_pass_drawn(pipeline, water_needed, ocean_enabled)
				then
					last_compute = i
				end
			end
		end

		if last_compute then
			for _, pipeline in ipairs(render3d.pipelines_i) do
				if pipeline.compute_input and is_pass_drawn(pipeline, water_needed, ocean_enabled) then
					draw_pass(pipeline)
				end
			end

			render.BeginCompute()
		end

		for i, pipeline in ipairs(render3d.pipelines_i) do
			if
				not (
					last_compute and
					pipeline.compute_input
				) and
				is_pass_drawn(pipeline, water_needed, ocean_enabled)
			then
				if last_compute and i > last_compute and render.IsComputing() then
					render.JoinCompute()
				end

				if last_compute and pipeline.queue == "compute" then
					render.PushCommandBuffer(render.BeginCompute())
					draw_pass(pipeline)
					render.PopCommandBuffer()
				else
					draw_pass(pipeline)
				end
			end
		end

		if last_compute then render.JoinCompute() end
	end)

	event.AddListener("Draw", "render3d", function(dt)
		render3d.Draw(dt)
	end)

	event.AddListener("WindowFramebufferResized", "render3d", function(wnd, size)
		if render.target:IsValid() and render.target.config.offscreen then return end

		render3d.camera:SetViewport(Rect(0, 0, size.x, size.y))
	end)

	gpu_culling.Initialize()
	import("goluwa/render3d/aa/frame_generation.lua")
	render3d.initializing = false
	import("goluwa/render3d/model/loader.lua")
	event.Call("Render3DInitialized")
	render3d.ready = true
end

function render3d.IsReady()
	return render3d.ready == true
end

function render3d.Shutdown()
	if render3d.main_pipeline_bundle then
		render3d.RemovePipelineBundle(render3d.main_pipeline_bundle)
		render3d.main_pipeline_bundle = nil
	end

	render3d.pipelines = {}
	render3d.pipelines_i = {}
	gpu_culling.Shutdown()
	render.GetDevice():WaitIdle()
end

function render3d.ResetState()
	render3d.main_camera = Camera3D.New()
	render3d.camera = render3d.main_camera
	render3d.camera_stack = {render3d.camera}
	render3d.world_matrix = Matrix44()
	render3d.prev_world_matrix = render3d.world_matrix
	render3d.prev_view_matrix = Matrix44()
	render3d.prev_projection_matrix = Matrix44()
	render3d.current_material = render3d.GetDefaultMaterial()
	render3d.current_polygon3d = nil
	render3d.forward_overlay_clip_plane_enabled = false
	render3d.forward_overlay_clip_plane_origin = Vec3(0, 0, 0)
	render3d.forward_overlay_clip_plane_normal = Vec3(0, 0, 1)
	render3d.environment_texture = nil
	render3d.ocean_enabled = true
	render3d.ocean_level = nil
end

-- where on the screen, in its pixels, the finished picture is drawn, scaled to fit. nil is all of it
function render3d.SetPresentRect(x, y, w, h)
	render3d.present_rect = x and w >= 1 and h >= 1 and {x = x, y = y, w = w, h = h} or nil
end

function render3d.GetPresentRect()
	return render3d.present_rect
end

function render3d.Draw(dt)
	if not render3d.pipelines.blit then return end

	local cmd = render.GetCommandBuffer()

	if not render.target:GetFramePacer() then
		render3d.pipelines[render3d.IsPassEnabled("blit") and "blit" or "blit_scene"]:Draw(cmd)
	end

	for _, pipeline in ipairs(render3d.pipelines_i) do
		if pipeline.post_draw then pipeline:post_draw(cmd, dt) end
	end

	local render_camera = render3d.GetCamera()
	render3d.prev_view_matrix = render_camera:BuildViewMatrix():Copy()
	render3d.prev_projection_matrix = render_camera:BuildUnjitteredProjectionMatrix():Copy()
	render3d.prev_elapsed_time = system.GetElapsedTime()
end

function render3d.GetPreviousElapsedTime()
	return render3d.prev_elapsed_time or system.GetElapsedTime()
end

local function get_material_upload_key(material)
	material = material or render3d.GetDefaultMaterial()
	return material.upload_cache_key or material
end

local CLASSIC_GBUFFER_FEATURES = shader_features.ALL - shader_features.OVERLAYS - shader_features.REFRACTION - shader_features.SOLID

function render3d.UploadGBufferConstants()
	local material = render3d.GetMaterial()
	local name

	if material:WritesFragmentDepth() then
		name = material:HasVertexAnimation() and
			"gbuffer_anim_height_map" or
			"gbuffer_height_map"
	else
		name = material:HasVertexAnimation() and "gbuffer_anim" or "gbuffer"
	end

	scene_draw.GetClassicPipeline(name, material, CLASSIC_GBUFFER_FEATURES):UploadConstantsBound()
	render.GetCommandBuffer():SetCullMode(material:GetCullMode())
end

function render3d.UploadTranslucentConstants(thickness)
	render3d.translucent_thickness = thickness
	scene_draw.GetClassicPipeline(
		render3d.translucent_pipeline,
		render3d.GetMaterial(),
		render3d.translucent_features,
		true
	):UploadConstantsBound()
	render.GetCommandBuffer():SetCullMode(render3d.GetMaterial():GetCullMode())
end

function render3d.RequestRefractionSource()
	render3d.refraction_source_requested = true
end

-- nothing, until something asks for more each frame. Hairs that are there in the first one read it before that
render3d.translucent_depth_near = math.huge
render3d.translucent_depth_far = 0

function render3d.ExtendTranslucentDepthRange(near, far)
	render3d.translucent_depth_near = math.min(render3d.translucent_depth_near, near)
	render3d.translucent_depth_far = math.max(render3d.translucent_depth_far, far)
end

function render3d.UploadInstancedGBufferConstants()
	local material = render3d.GetMaterial()
	scene_draw.GetClassicPipeline(
		material:WritesFragmentDepth() and
			"gbuffer_instanced_height_map" or
			"gbuffer_instanced",
		material,
		CLASSIC_GBUFFER_FEATURES
	):UploadConstantsBound()
	render.GetCommandBuffer():SetCullMode(material:GetCullMode())
end

function render3d.UploadForwardOverlayConstants()
	local cmd = render.GetCommandBuffer()
	local material = render3d.GetMaterial()
	render3d.pipelines.forward_overlay:UploadConstantsBound()
	cmd:SetCullMode(material:GetCullMode())
	cmd:SetDepthWriteEnable(not material:GetBlendEnabled())
	cmd:SetColorBlendEnable(0, material:GetBlendEnabled())
	cmd:SetColorBlendEquation(0, material:GetBlendEquation())
end

do
	render3d.main_camera = render3d.main_camera or Camera3D.New()
	render3d.camera = render3d.camera or render3d.main_camera
	render3d.camera_stack = render3d.camera_stack or {render3d.camera}
	render3d.world_matrix = render3d.world_matrix or Matrix44()
	render3d.prev_world_matrix = render3d.prev_world_matrix or render3d.world_matrix
	render3d.prev_view_matrix = render3d.prev_view_matrix or Matrix44()
	render3d.prev_projection_matrix = render3d.prev_projection_matrix or Matrix44()

	function render3d.GetCamera()
		return render3d.camera
	end

	function render3d.GetMainCamera()
		return render3d.main_camera
	end

	do
		local snapped = 1
		local SNAP_OCTAVES = 0.5
		local SNAP_HYSTERESIS = 0.35

		function render3d.GetViewScale()
			return render3d.main_camera:GetScale()
		end

		function render3d.GetSnappedViewScale()
			return snapped
		end

		event.AddListener("Update", "render3d_view_scale", function()
			local octaves = math.log(render3d.GetViewScale(), 2)

			if math.abs(octaves - math.log(snapped, 2)) > SNAP_HYSTERESIS then
				snapped = 2 ^ (math.floor(octaves / SNAP_OCTAVES + 0.5) * SNAP_OCTAVES)
				event.Call("ViewScaleChanged", snapped)
			end
		end)
	end

	function render3d.PushCamera(camera)
		table.insert(render3d.camera_stack, render3d.camera)
		render3d.camera = camera or Camera3D.New()
		return render3d.camera
	end

	function render3d.PopCamera()
		local camera = table.remove(render3d.camera_stack)

		if camera then render3d.camera = camera end

		return render3d.camera
	end

	function render3d.SetWorldMatrix(world, prev_world)
		render3d.world_matrix = world
		render3d.prev_world_matrix = prev_world or world
	end

	function render3d.GetWorldMatrix()
		return render3d.world_matrix
	end

	function render3d.GetPreviousWorldMatrix()
		return render3d.prev_world_matrix or render3d.world_matrix
	end

	local pv_cached = Matrix44()
	local pvm_cached = Matrix44()

	function render3d.GetProjectionViewMatrix()
		local camera = render3d.GetCamera()
		camera:BuildViewMatrix():GetMultiplied(camera:BuildProjectionMatrix(), pv_cached)
		return pv_cached
	end

	function render3d.GetProjectionViewWorldMatrix()
		local camera = render3d.GetCamera()
		render3d.world_matrix:GetMultiplied(camera:BuildViewMatrix(), pvm_cached)
		pvm_cached:GetMultiplied(camera:BuildProjectionMatrix(), pvm_cached)
		return pvm_cached
	end

	local pvm_unjittered_cached = Matrix44()

	function render3d.GetUnjitteredProjectionViewWorldMatrix()
		local camera = render3d.GetCamera()
		render3d.world_matrix:GetMultiplied(camera:BuildViewMatrix(), pvm_unjittered_cached)
		pvm_unjittered_cached:GetMultiplied(camera:BuildUnjitteredProjectionMatrix(), pvm_unjittered_cached)
		return pvm_unjittered_cached
	end

	local frustum_planes = {}
	local frustum_frame = -1
	local unjittered_pv = Matrix44()

	function render3d.GetFrustumPlanes()
		local frame = system.GetFrameNumber()

		if frustum_frame == frame then return frustum_planes end

		local camera = render3d.GetCamera()
		local m = camera:BuildViewMatrix():GetMultiplied(camera:BuildUnjitteredProjectionMatrix(), unjittered_pv)
		local x0, x1, x2, x3 = m.m00, m.m10, m.m20, m.m30
		local y0, y1, y2, y3 = m.m01, m.m11, m.m21, m.m31
		local planes = frustum_planes
		planes[0], planes[1], planes[2], planes[3] = m.m03 + x0, m.m13 + x1, m.m23 + x2, m.m33 + x3
		planes[4], planes[5], planes[6], planes[7] = m.m03 - x0, m.m13 - x1, m.m23 - x2, m.m33 - x3
		planes[8], planes[9], planes[10], planes[11] = m.m03 + y0, m.m13 + y1, m.m23 + y2, m.m33 + y3
		planes[12], planes[13], planes[14], planes[15] = m.m03 - y0, m.m13 - y1, m.m23 - y2, m.m33 - y3
		planes[16], planes[17], planes[18], planes[19] = m.m02, m.m12, m.m22, m.m32
		planes[20], planes[21], planes[22], planes[23] = m.m03 - m.m02, m.m13 - m.m12, m.m23 - m.m22, m.m33 - m.m32

		for i = 0, 20, 4 do
			local a, b, c = planes[i], planes[i + 1], planes[i + 2]
			local len = math.sqrt(a * a + b * b + c * c)

			if len > 0 then
				local inv_len = 1.0 / len
				planes[i] = a * inv_len
				planes[i + 1] = b * inv_len
				planes[i + 2] = c * inv_len
				planes[i + 3] = planes[i + 3] * inv_len
			end
		end

		frustum_frame = frame
		return frustum_planes
	end

	function render3d.SphereInFrustum(x, y, z, radius)
		if not gpu_culling.culling_enabled then return true end

		local planes = render3d.GetFrustumPlanes()

		for i = 0, 20, 4 do
			if planes[i] * x + planes[i + 1] * y + planes[i + 2] * z + planes[i + 3] < -radius then
				return false
			end
		end

		return true
	end
end

function render3d.GetLights()
	return context_value("lights", nil) or light_components.GetInstances()
end

function render3d.SetMaterial(mat)
	render3d.current_material = mat
end

function render3d.GetMaterial()
	return render3d.current_material or render3d.GetDefaultMaterial()
end

function render3d.GetMaterialUploadKey()
	return get_material_upload_key(render3d.GetMaterial())
end

function render3d.SetCurrentPolygon3D(poly)
	render3d.current_polygon3d = poly
end

function render3d.GetCurrentPolygon3D()
	return render3d.current_polygon3d
end

function render3d.SetForwardOverlayClipPlane(origin, normal)
	if origin and normal then
		render3d.forward_overlay_clip_plane_enabled = true
		render3d.forward_overlay_clip_plane_origin = origin
		render3d.forward_overlay_clip_plane_normal = normal
		return
	end

	render3d.forward_overlay_clip_plane_enabled = false

	if not render3d.forward_overlay_clip_plane_origin then
		render3d.forward_overlay_clip_plane_origin = Vec3(0, 0, 0)
	end

	if not render3d.forward_overlay_clip_plane_normal then
		render3d.forward_overlay_clip_plane_normal = Vec3(0, 0, 1)
	end
end

function render3d.IsForwardOverlayClipPlaneEnabled()
	return render3d.forward_overlay_clip_plane_enabled == true
end

function render3d.GetForwardOverlayClipPlaneOrigin()
	return render3d.forward_overlay_clip_plane_origin or Vec3(0, 0, 0)
end

function render3d.GetForwardOverlayClipPlaneNormal()
	return render3d.forward_overlay_clip_plane_normal or Vec3(0, 0, 1)
end

do
	local default = Material.New()

	function render3d.GetDefaultMaterial()
		return default
	end
end

function render3d.SetEnvironmentTexture(texture, irradiance_texture)
	render3d.environment_texture = texture
	render3d.environment_irradiance_texture = irradiance_texture
end

function render3d.GetEnvironmentTexture()
	local environment = render3d.GetEnvironment()

	if environment then return environment:GetSpecularTexture() end

	return render3d.environment_texture
end

function render3d.GetEnvironmentIrradianceTexture()
	local environment = render3d.GetEnvironment()

	if environment then return environment:GetIrradianceTexture() end

	return render3d.environment_irradiance_texture
end

function render3d.SetOceanEnabled(enabled)
	render3d.ocean_enabled = enabled ~= false
end

function render3d.IsOceanEnabled()
	return context_bool("ocean_enabled", render3d.ocean_enabled == true)
end

function fluid.ocean_provider()
	if render3d.IsOceanEnabled() then return render3d.GetOceanLevel() end
end

function render3d.IsWaterEnabled()
	return render3d.IsOceanEnabled() or water.HasVolumes()
end

function render3d.SetOceanLevel(level)
	render3d.ocean_level = level
end

function render3d.GetOceanLevelOverride()
	return render3d.ocean_level
end

function render3d.GetOceanLevel()
	if render3d.ocean_level ~= nil then return render3d.ocean_level end

	return atmosphere.GetOceanLevel()
end

return render3d
