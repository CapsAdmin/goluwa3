local event = import("goluwa/event.lua")
local commands = import("goluwa/cli/commands.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Camera3D = import("goluwa/render3d/core/camera3d.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local Texture = import("goluwa/render/texture.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Rect = import("goluwa/structs/rect.lua")
local system = import("goluwa/system.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local planet = import("goluwa/planet.lua")
local envprobe = {}

local function get_primary_sun(lights)
	lights = lights or render3d.GetLights()

	for _, light in ipairs(lights) do
		if light.Type == "light_sun" then return light end
	end

	return nil
end

envprobe.TYPE_ENVIRONMENT = "environment"
envprobe.TYPE_REFLECTION = "reflection"
envprobe.UPDATE_DYNAMIC = "dynamic"
envprobe.UPDATE_STATIC = "static"
envprobe.UPDATE_MANUAL = "manual"
envprobe.ENVIRONMENT_SIZE = 512
envprobe.REFLECTION_SIZE = 128
envprobe.IRRADIANCE_SIZE = 32
envprobe.IRRADIANCE_SOURCE_SIZE = 16
envprobe.FORMAT = "r16g16b16a16_sfloat"
envprobe.REFLECTION_RADIUS = envprobe.REFLECTION_RADIUS or 24
envprobe.REFLECTION_MIN_SPACING = envprobe.REFLECTION_MIN_SPACING or 4
envprobe.FACES_PER_FRAME = 1
envprobe.DYNAMIC_INTERVAL = envprobe.DYNAMIC_INTERVAL or 0.25
envprobe.SUN_CHANGE_DEGREES = envprobe.SUN_CHANGE_DEGREES or 1
envprobe.HORIZON_SUN_CHANGE_DEGREES = envprobe.HORIZON_SUN_CHANGE_DEGREES or 0.05
envprobe.SUN_CHANGE_DEGREES_PER_ELEVATION = envprobe.SUN_CHANGE_DEGREES_PER_ELEVATION or 0.025
envprobe.MAX_UPLOADED_PROBES = 64
envprobe.enabled = true
pvars.StartGroup("Lighting", "Environment probes", {store = false, prefix = "envprobe_"})
envprobe.reflection_probes_enabled = pvars.Setup2{
	key = "envprobe_reflection_probes",
	default = false,
	friendly = "reflection probes",
	help = "capture reflection probes",
	callback = function(value, is_init)
		if value and not is_init then envprobe.MarkAllReflectionProbesDirty() end
	end,
}
envprobe.auto_placement_enabled = pvars.Setup2{
	key = "envprobe_auto_placement",
	default = true,
	friendly = "auto placement",
	help = "place reflection probes on a grid around the camera",
	callback = function(value, is_init)
		if is_init then return end

		if value then
			envprobe.auto_last_update = 0
		else
			for key, probe in pairs(envprobe.auto_grid) do
				envprobe.RemoveReflectionProbe(probe)
				envprobe.auto_grid[key] = nil
			end
		end
	end,
}
pvars.EndGroup()
envprobe.capture_pipeline_flags = envprobe.capture_pipeline_flags or {
	reflections = false,
	water = true,
}
envprobe.AUTO_PLACEMENT_SPACING = 24
envprobe.AUTO_PLACEMENT_RADIUS_CELLS = 4
envprobe.AUTO_PLACEMENT_MIN_RADIUS = 24
envprobe.AUTO_PLACEMENT_TRACE_UP = 200
envprobe.AUTO_PLACEMENT_TRACE_DOWN = 400
envprobe.AUTO_PLACEMENT_GROUND_CLEARANCE = 2
envprobe.AUTO_PLACEMENT_INTERVAL = 1
envprobe.probes = envprobe.probes or {}
envprobe.auto_grid = envprobe.auto_grid or {}
envprobe.auto_last_update = envprobe.auto_last_update or 0
envprobe.current_probe = envprobe.current_probe or nil
envprobe.current_face = envprobe.current_face or 0
envprobe.inv_projection_view = envprobe.inv_projection_view or Matrix44()
local face_angles = {
	Deg3(0, -90 + 180, 0),
	Deg3(0, 90 + 180, 0),
	Deg3(90, 0 + 180, 0),
	Deg3(-90, 0 + 180, 0),
	Deg3(0, 0 + 180, 0),
	Deg3(0, 180 + 180, 0),
}

local function write_sky_vertex_constants(self, block)
	envprobe.inv_projection_view:CopyToFloatPointer(block.inv_projection_view)
	return block
end

local function equirect_dims(face_size)
	return face_size * 4, face_size * 2
end

local function transition_cube_to_shader_read(cmd, texture)
	if not texture then return end

	render.TransitionResourceTo(
		texture,
		"shader_read_only_optimal",
		{
			cmd = cmd,
			srcStage = "top_of_pipe",
			srcAccess = "none",
			dstStage = "fragment_shader",
			dstAccess = "shader_read",
			base_array_layer = 0,
			layer_count = 6,
			base_mip_level = 0,
			level_count = texture.mip_map_levels,
		}
	)
end

local function transition_2d_to_shader_read(cmd, texture)
	if not texture then return end

	render.TransitionResourceTo(
		texture,
		"shader_read_only_optimal",
		{
			cmd = cmd,
			srcStage = "top_of_pipe",
			srcAccess = "none",
			dstStage = "fragment_shader",
			dstAccess = "shader_read",
			base_array_layer = 0,
			layer_count = 1,
			base_mip_level = 0,
			level_count = texture.mip_map_levels,
		}
	)
end

local function initialize_probe_layouts(cmd, probe)
	if not probe then return end

	transition_cube_to_shader_read(cmd, probe.source_cubemap)
	transition_cube_to_shader_read(cmd, probe.depth_cubemap)
	transition_2d_to_shader_read(cmd, probe.color_equirect)
	transition_2d_to_shader_read(cmd, probe.irradiance_equirect)
	transition_2d_to_shader_read(cmd, probe.depth_equirect)
end

local function initialize_probe_layouts_now(probe)
	if not probe or not render.GetDevice() then return end

	local cmd = render.GetCommandBuffer()
	local own_cmd = false

	if not cmd then
		cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
		own_cmd = true
	end

	initialize_probe_layouts(cmd, probe)

	if own_cmd then
		cmd:End()
		render.SubmitAndWait(cmd)
		cmd:Remove()
	end
end

local function remove_views(views)
	if not views then return end

	for _, view in pairs(views) do
		view:Remove()
	end
end

local function remove_probe_resources(probe)
	remove_views(probe.source_face_views)
	remove_views(probe.depth_face_views)
	remove_views(probe.color_equirect_mip_views)

	if probe.irradiance_equirect_view then
		probe.irradiance_equirect_view:Remove()
	end

	if probe.depth_equirect_view then probe.depth_equirect_view:Remove() end

	for _, key in ipairs{
		"color_equirect",
		"irradiance_equirect",
		"depth_equirect",
		"source_cubemap",
		"depth_cubemap",
	} do
		if probe[key] then probe[key]:Remove() end

		probe[key] = nil
	end
end

local function create_cubemap(size, format, mip_map_levels, sampler)
	return Texture.New{
		width = size,
		height = size,
		format = format,
		mip_map_levels = mip_map_levels,
		sampler = sampler,
		image = {
			array_layers = 6,
			flags = {"cube_compatible"},
			usage = {"color_attachment", "sampled", "transfer_src", "transfer_dst"},
		},
		view = {
			view_type = "cube",
			layer_count = 6,
		},
	}
end

local function create_face_views(texture, mip_level)
	local views = {}

	for j = 0, 5 do
		views[j] = texture:GetImage():CreateView{
			view_type = "2d",
			base_array_layer = j,
			layer_count = 1,
			base_mip_level = mip_level or 0,
			level_count = 1,
		}
	end

	return views
end

local EQUIRECT_SAMPLER = {wrap_t = "clamp_to_edge"}

local function create_equirect(width, height, format, mip_map_levels, sampler)
	return Texture.New{
		width = width,
		height = height,
		format = format,
		mip_map_levels = mip_map_levels,
		sampler = sampler or EQUIRECT_SAMPLER,
	}
end

local function create_2d_view(texture, mip_level)
	return texture:GetImage():CreateView{
		view_type = "2d",
		base_mip_level = mip_level or 0,
		level_count = 1,
	}
end

local function create_mip_views_2d(texture, mip_count)
	local views = {}

	for m = 0, mip_count - 1 do
		views[m] = create_2d_view(texture, m)
	end

	return views
end

local DEPTH_SAMPLER = {min_filter = "linear", mag_filter = "linear", wrap_t = "clamp_to_edge"}

local function CreateProbeTextures(size, with_irradiance)
	local probe = {}
	probe.source_cubemap = create_cubemap(size, envprobe.FORMAT, "auto")
	probe.depth_cubemap = create_cubemap(size, "r32_sfloat", 1, DEPTH_SAMPLER)
	probe.source_face_views = create_face_views(probe.source_cubemap)
	probe.depth_face_views = create_face_views(probe.depth_cubemap)
	local color_w, color_h = equirect_dims(size)
	probe.color_equirect = create_equirect(color_w, color_h, envprobe.FORMAT, "auto")
	probe.color_equirect_mip_views = create_mip_views_2d(probe.color_equirect, probe.color_equirect.mip_map_levels)

	if with_irradiance then
		local irradiance_w, irradiance_h = equirect_dims(envprobe.IRRADIANCE_SIZE)
		probe.irradiance_equirect = create_equirect(irradiance_w, irradiance_h, envprobe.FORMAT, 1)
		probe.irradiance_equirect_view = create_2d_view(probe.irradiance_equirect)
	else
		local depth_w, depth_h = equirect_dims(size)
		probe.depth_equirect = create_equirect(depth_w, depth_h, "r32_sfloat", 1, DEPTH_SAMPLER)
		probe.depth_equirect_view = create_2d_view(probe.depth_equirect)
	end

	return probe
end

function envprobe.CreateEnvironmentProbe(position)
	local probe = CreateProbeTextures(envprobe.ENVIRONMENT_SIZE, true)
	probe.type = envprobe.TYPE_ENVIRONMENT
	probe.update_mode = envprobe.UPDATE_DYNAMIC
	probe.position = position or Vec3(0, 0, 0)
	probe.size = envprobe.ENVIRONMENT_SIZE
	probe.needs_update = true
	probe.last_rendered = 0
	envprobe.environment_probe = probe
	return probe
end

function envprobe.CreateProbe(size)
	local probe = CreateProbeTextures(size, true)
	probe.type = envprobe.TYPE_ENVIRONMENT
	probe.position = Vec3(0, 0, 0)
	probe.size = size
	return probe
end

function envprobe.RemoveProbe(probe)
	remove_probe_resources(probe)
end

function envprobe.CreateReflectionProbe(position, radius, update_mode)
	local probe = CreateProbeTextures(envprobe.REFLECTION_SIZE, false)
	probe.type = envprobe.TYPE_REFLECTION
	probe.update_mode = update_mode or envprobe.UPDATE_STATIC
	probe.position = position:Copy()
	probe.radius = radius or envprobe.REFLECTION_RADIUS
	probe.size = envprobe.REFLECTION_SIZE
	probe.needs_update = true
	probe.last_rendered = 0
	table.insert(envprobe.probes, probe)
	initialize_probe_layouts_now(probe)
	return probe
end

local function remove_from_auto_grid(probe)
	if not probe.auto_grid_key then return end

	if envprobe.auto_grid[probe.auto_grid_key] == probe then
		envprobe.auto_grid[probe.auto_grid_key] = nil
	end
end

function envprobe.RemoveReflectionProbe(probe)
	for i, other in ipairs(envprobe.probes) do
		if other == probe then
			table.remove(envprobe.probes, i)

			if envprobe.current_probe == probe then
				envprobe.current_probe = nil
				envprobe.current_face = 0
			end

			remove_from_auto_grid(probe)
			remove_probe_resources(probe)
			return true
		end
	end

	return false
end

function envprobe.ClearReflectionProbes()
	for _, probe in ipairs(envprobe.probes) do
		remove_probe_resources(probe)
	end

	envprobe.probes = {}
	envprobe.auto_grid = {}
	envprobe.current_probe = nil
	envprobe.current_face = 0
end

function envprobe.FindNearestReflectionProbe(position, max_distance)
	local nearest_probe
	local nearest_distance = math.huge

	for _, probe in ipairs(envprobe.probes) do
		local distance = (probe.position - position):GetLength()

		if distance < nearest_distance then
			nearest_distance = distance
			nearest_probe = probe
		end
	end

	if max_distance and nearest_distance > max_distance then
		return nil, nearest_distance
	end

	return nearest_probe, nearest_distance
end

function envprobe.EnsureReflectionProbe(position, radius, update_mode, min_spacing)
	min_spacing = min_spacing or envprobe.REFLECTION_MIN_SPACING
	local probe, distance = envprobe.FindNearestReflectionProbe(position, min_spacing)

	if probe then
		if radius and radius > (probe.radius or 0) then probe.radius = radius end

		if update_mode and probe.update_mode ~= update_mode then
			probe.update_mode = update_mode
			probe.needs_update = true
		end

		return probe, false, distance
	end

	return envprobe.CreateReflectionProbe(position, radius, update_mode),
	true,
	distance
end

local function auto_grid_key(cx, cz)
	return cx .. "," .. cz
end

local down = Vec3(0, -1, 0)

local function find_auto_placement_height(gx, gz, camera_y, spacing)
	local origin = Vec3(gx * spacing, camera_y + envprobe.AUTO_PLACEMENT_TRACE_UP, gz * spacing)
	local max_distance = envprobe.AUTO_PLACEMENT_TRACE_UP + envprobe.AUTO_PLACEMENT_TRACE_DOWN
	local hit = raycast.CastClosest(origin, down, max_distance)

	if hit then return hit.position.y + envprobe.AUTO_PLACEMENT_GROUND_CLEARANCE end

	return math.floor(camera_y / spacing + 0.5) * spacing
end

function envprobe.UpdateAutoPlacement(camera_position)
	if not envprobe.auto_placement_enabled:Get() then return end

	local now = system.GetTime()

	if now - envprobe.auto_last_update < envprobe.AUTO_PLACEMENT_INTERVAL then
		return
	end

	envprobe.auto_last_update = now
	local spacing = envprobe.AUTO_PLACEMENT_SPACING
	local radius_cells = envprobe.AUTO_PLACEMENT_RADIUS_CELLS
	local cx = math.floor(camera_position.x / spacing + 0.5)
	local cz = math.floor(camera_position.z / spacing + 0.5)
	local wanted = {}

	for x = -radius_cells, radius_cells do
		for z = -radius_cells, radius_cells do
			local gx, gz = cx + x, cz + z
			local key = auto_grid_key(gx, gz)
			wanted[key] = true

			if not envprobe.auto_grid[key] then
				local y = find_auto_placement_height(gx, gz, camera_position.y, spacing)
				local position = Vec3(gx * spacing, y, gz * spacing)
				local radius = math.max(spacing * 0.75, envprobe.AUTO_PLACEMENT_MIN_RADIUS)
				local probe = envprobe.CreateReflectionProbe(position, radius, envprobe.UPDATE_STATIC)
				probe.auto = true
				probe.auto_grid_key = key
				envprobe.auto_grid[key] = probe
			end
		end
	end

	for key, probe in pairs(envprobe.auto_grid) do
		if not wanted[key] then
			envprobe.RemoveReflectionProbe(probe)
			envprobe.auto_grid[key] = nil
		end
	end
end

local nearest_probe_sort_position

local function nearest_probe_comparator(a, b)
	return (
			a.position - nearest_probe_sort_position
		):GetLengthSquared() < (
			b.position - nearest_probe_sort_position
		):GetLengthSquared()
end

function envprobe.GetProbesNear(position, limit)
	limit = limit or envprobe.MAX_UPLOADED_PROBES
	local probes = envprobe.probes

	if #probes <= limit then return probes end

	local sorted = {}

	for i, probe in ipairs(probes) do
		sorted[i] = probe
	end

	nearest_probe_sort_position = position
	table.sort(sorted, nearest_probe_comparator)
	nearest_probe_sort_position = nil

	for i = #sorted, limit + 1, -1 do
		sorted[i] = nil
	end

	return sorted
end

function envprobe.GetProbeBlockLayout()
	return {
		{"probe_color_textures", "int", envprobe.MAX_UPLOADED_PROBES},
		{"probe_depth_textures", "int", envprobe.MAX_UPLOADED_PROBES},
		{"probe_positions", "vec4", envprobe.MAX_UPLOADED_PROBES},
		{"probe_count", "int"},
	}
end

function envprobe.WriteProbeBlock(self, block, camera_position)
	local max_probes = envprobe.MAX_UPLOADED_PROBES
	block.probe_count = 0

	for i = 0, max_probes - 1 do
		block.probe_color_textures[i] = -1
		block.probe_depth_textures[i] = -1
		block.probe_positions[i][0] = 0
		block.probe_positions[i][1] = 0
		block.probe_positions[i][2] = 0
		block.probe_positions[i][3] = 0
	end

	if
		not (
			envprobe.IsEnabled() and
			envprobe.reflection_probes_enabled:Get() and
			render3d.ShouldUseProbeReflections()
		)
	then
		return block
	end

	camera_position = camera_position or render3d.GetCamera():GetPosition()
	local probes = envprobe.GetProbesNear(camera_position, max_probes)
	block.probe_count = math.min(#probes, max_probes)

	for i = 0, max_probes - 1 do
		local probe = probes[i + 1]

		if probe then
			if probe.color_equirect then
				block.probe_color_textures[i] = self:GetTextureIndex(probe.color_equirect)
			end

			if probe.depth_equirect then
				block.probe_depth_textures[i] = self:GetTextureIndex(probe.depth_equirect)
			end

			block.probe_positions[i][0] = probe.position.x
			block.probe_positions[i][1] = probe.position.y
			block.probe_positions[i][2] = probe.position.z
			block.probe_positions[i][3] = probe.radius or envprobe.REFLECTION_RADIUS
		end
	end

	return block
end

function envprobe.MarkAllReflectionProbesDirty(update_mode)
	local marked = 0

	for _, probe in ipairs(envprobe.probes) do
		probe.needs_update = true

		if update_mode and probe.update_mode ~= update_mode then
			probe.update_mode = update_mode
		end

		marked = marked + 1
	end

	return marked
end

function envprobe.Initialize()
	envprobe.CreatePipelines()

	if envprobe.environment_probe and HOTRELOAD then
		remove_probe_resources(envprobe.environment_probe)
		envprobe.environment_probe = nil
	end

	if not envprobe.environment_probe then
		envprobe.CreateEnvironmentProbe(Vec3(0, 0, 0))
	end

	if not envprobe.camera then envprobe.camera = Camera3D.New() end

	envprobe.camera:SetFOV(math.rad(90))
	envprobe.camera:SetViewport(Rect(0, 0, envprobe.ENVIRONMENT_SIZE, envprobe.ENVIRONMENT_SIZE))
	envprobe.camera:SetNearZ(0.1)
	envprobe.camera:SetFarZ(1000)
	envprobe.environment_probe.needs_update = true
	render3d.SetEnvironmentTexture(envprobe.environment_probe.color_equirect, envprobe.environment_probe.irradiance_equirect)
	envprobe.MarkAllReflectionProbesDirty()
	envprobe.InitializeCubemapLayouts()
end

event.AddListener("Render3DInitialized", "envprobe", function()
	envprobe.Initialize()
end)

event.AddListener("SpawnProbe", "envprobe", function(position, radius, update_mode, min_spacing)
	envprobe.EnsureReflectionProbe(position, radius, update_mode or envprobe.UPDATE_STATIC, min_spacing)
end)

event.AddListener("Update", "envprobe_auto_placement", function()
	if not envprobe.enabled or not envprobe.reflection_probes_enabled:Get() then
		return
	end

	local camera = render3d.GetCamera()

	if not camera then return end

	envprobe.UpdateAutoPlacement(camera:GetPosition())
end)

function envprobe.InitializeCubemapLayouts()
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	initialize_probe_layouts(cmd, envprobe.environment_probe)

	for _, probe in ipairs(envprobe.probes) do
		initialize_probe_layouts(cmd, probe)
	end

	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
end

local fullscreen_direction_vertex = {
	PushConstants = {
		{
			Name = "vertex",
			Block = {
				{"inv_projection_view", "mat4"},
			},
			Write = write_sky_vertex_constants,
		},
	},
	CustomDeclarations = [[
		[vk::location(0)] out float3 out_direction;
	]],
	Shader = [[
		static float2 positions[3] = float2[](
			float2(-1.0, -1.0),
			float2( 3.0, -1.0),
			float2(-1.0,  3.0)
		);

		void main() {
			float2 pos = positions[vertex_id];
			clip_position = float4(pos, 1.0, 1.0);
			float4 world_pos = mul(float4(pos, 1.0, 1.0), vertex.inv_projection_view);
			out_direction = world_pos.xyz / world_pos.w;
		}
	]],
}

function envprobe.CreatePipelines()
	local EasyPipelineGraphics = import("goluwa/render/easy_pipeline_graphics.lua")

	for _, key in ipairs{
		"sky_pipeline",
		"environment_sky_pipeline",
		"prefilter_pipeline",
		"irradiance_pipeline",
		"capture_copy_pipeline",
		"capture_depth_pipeline",
		"equirect_depth_pipeline",
	} do
		local pipeline = envprobe[key]

		if pipeline then pipeline:Remove() end

		envprobe[key] = nil
	end

	if envprobe.capture_bundles then
		for _, bundle in pairs(envprobe.capture_bundles) do
			render3d.RemovePipelineBundle(bundle)
		end

		envprobe.capture_bundles = nil
	end

	local function get_probe_scale(probe)
		local sky = atmosphere.sky

		if probe ~= envprobe.environment_probe or not sky then return 1 end

		local peak = atmosphere.GetSunIlluminance() * atmosphere.GetTransmittance(sky.sun_direction):GetLuminance() / (
				math.pi * atmosphere.SUN_ANGULAR_RADIUS ^ 2
			)
		return 2 ^ math.ceil(math.log(math.max(peak / 30000, 1), 2))
	end

	local function write_sky_constants(self, block)
		local sun = get_primary_sun(render3d.GetLights())
		local sun_direction = directional_shadows.GetPrimarySunDirection(render3d.GetLights())
		sun_direction:CopyToFloatPointer(block.sun_direction)
		block.sun_direction[3] = 0
		block.sun_illuminance = sun and sun:GetPhotometricAmount() or atmosphere.GetSunIlluminance()
		envprobe.camera:GetPosition():CopyToFloatPointer(block.camera_position)
		atmosphere.WriteBlock(self, block, envprobe.camera:GetPosition(), sun_direction)
		return block
	end

	envprobe.sky_pipeline = EasyPipelineGraphics.New{
		Name = "envprobe_sky",
		ConstantPlacement = {
			mode = "auto",
			fallback = "uniform_buffer",
		},
		ColorFormat = {
			{envprobe.FORMAT, {"color", "rgba"}},
			{"r32_sfloat", {"linear_depth", "r"}},
		},
		RasterizationSamples = "1",
		Blend = false,
		ColorWriteMask = "rgba",
		Vertex = fullscreen_direction_vertex,
		Fragment = {
			Constants = {
				{
					Name = "fragment",
					Storage = "auto",
					Prefer = "push",
					Block = {
						{"sun_direction", "vec4"},
						{"camera_position", "vec4"},
						{"sun_illuminance", "float"},
						unpack(atmosphere.GetBlockLayout()),
					},
					Write = write_sky_constants,
				},
			},
			CustomDeclarations = [[
				[vk::location(0)] in float3 in_direction;
				]] .. atmosphere.GetGLSLDefines("fragment", "fragment.sun_illuminance") .. atmosphere.GetGLSLCode() .. [[
			]],
			Shader = [[

				void main() {
					float3 sky_color_output;
					]] .. atmosphere.GetGLSLMainCode(
					"in_direction",
					"fragment.sun_direction.xyz",
					"fragment.camera_position.xyz",
					{include_sun_disc = false}
				) .. [[
					float3 probe_ray_dir = normalize(in_direction);
					float3 probe_sun_dir = length(fragment.sun_direction.xyz) > 0.0001
						? normalize(fragment.sun_direction.xyz)
						: float3(0.0, 1.0, 0.0);

					// with the sky switched off there is no lit ground and no fog either
					if (ATMOSPHERE_ENABLED != 0 || ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX != -1) {
						if (probe_ray_dir.y < 0.0 && ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX == -1) {
							sky_color_output = get_ground_radiance(get_atmosphere_camera_origin(fragment.camera_position.xyz));
						}

						sky_color_output = apply_ground_fog_ray(
							sky_color_output,
							probe_ray_dir,
							probe_sun_dir,
							fragment.camera_position.xyz,
							-1.0,
							get_fog_sun_horizon_visibility(probe_sun_dir),
							float3(0.0),
							1.0
						);
					}

					sky_color_output = clamp(sky_color_output, float3(0.0), float3(65504.0));
					set_color(float4(sky_color_output, 1.0));
					set_linear_depth(1000.0);
				}
			]],
		},
		CullMode = "none",
		DepthTest = false,
		DepthWrite = false,
	}
	envprobe.environment_sky_pipeline = EasyPipelineGraphics.New{
		Name = "envprobe_environment_sky",
		ColorFormat = {
			{envprobe.FORMAT, {"color", "rgba"}},
			{"r32_sfloat", {"linear_depth", "r"}},
		},
		RasterizationSamples = "1",
		Blend = false,
		ColorWriteMask = "rgba",
		Vertex = fullscreen_direction_vertex,
		Fragment = {
			PushConstants = {
				{
					Name = "fragment",
					Block = {
						{"source_tex", "int"},
						{"intensity", "float"},
					},
					Write = function(self, block)
						local environment = envprobe.current_sky_probe.environment
						local source = environment:GetSourceTexture()
						block.source_tex = source and source:IsReady() and self:GetTextureIndex(source) or -1
						block.intensity = environment:GetIntensity()
						return block
					end,
				},
			},
			CustomDeclarations = [[
				[vk::location(0)] in float3 in_direction;
			]],
			Shader = [[

				float studio_box(float3 dir, float3 center, float inner, float outer) {
					return smoothstep(cos(outer), cos(inner), dot(dir, normalize(center)));
				}

				float3 studio_radiance(float3 dir) {
					float h = dir.y;
					float3 color = h >= 0.0
						? lerp(float3(0.2, 0.21, 0.23), float3(0.42, 0.44, 0.48), smoothstep(0.0, 1.0, h))
						: lerp(float3(0.16, 0.15, 0.14), float3(0.05, 0.05, 0.055), smoothstep(0.0, 0.8, -h));
					color += float3(11.0, 10.6, 10.0) * studio_box(dir, float3(-0.35, 0.95, 0.75), 0.22, 0.45);
					color += float3(1.6, 1.8, 2.2) * studio_box(dir, float3(0.95, 0.25, -0.35), 0.35, 0.7);
					color += float3(5.0, 5.0, 5.4) * studio_box(dir, float3(-0.2, 0.55, -1.0), 0.16, 0.38);
					return color;
				}

				void main() {
					float3 dir = normalize(in_direction);
					float3 color;

					if (fragment.source_tex != -1) {
						float2 uv = float2(atan2(dir.z, dir.x) / 6.28318530718 + 0.5, 0.5 - asin(clamp(dir.y, -1.0, 1.0)) / 3.14159265359);
						color = TEXTURE(fragment.source_tex).SampleLevel(uv, 0.0).rgb;
					} else {
						color = studio_radiance(dir);
					}

					set_color(float4(clamp(color * fragment.intensity, float3(0.0), float3(65504.0)), 1.0));
					set_linear_depth(1000.0);
				}
			]],
		},
		CullMode = "none",
		DepthTest = false,
		DepthWrite = false,
	}
	envprobe.capture_copy_pipeline = EasyPipelineGraphics.New{
		ColorFormat = {{envprobe.FORMAT, {"color", "rgba"}}},
		DontCreateFramebuffers = true,
		Fragment = {
			PushConstants = {
				{
					Name = "probe_capture_copy",
					Block = {
						{"source_tex", "int"},
					},
					Write = function(self, block)
						block.source_tex = self:GetTextureIndex(envprobe.current_capture_source_texture)
						return block
					end,
				},
			},
			Shader = [[

				void main() {
					if (probe_capture_copy.source_tex == -1) {
						set_color(float4(0.0, 0.0, 0.0, 1.0));
						return;
					}

					set_color(sample_texture(TEXTURE(probe_capture_copy.source_tex), in_uv));
				}
			]],
		},
	}
	envprobe.capture_depth_pipeline = EasyPipelineGraphics.New{
		ColorFormat = {{"r32_sfloat", {"linear_depth", "r"}}},
		DontCreateFramebuffers = true,
		Fragment = {
			UniformBuffers = {
				{
					Name = "probe_depth_data",
					Block = {
						render3d.camera_block,
						{"depth_tex", "int"},
					},
					Write = function(self, block)
						block.depth_tex = self:GetTextureIndex(envprobe.current_capture_depth_texture)
						return block
					end,
				},
			},
			Shader = [[

			]] .. screen_reconstruct.GetWorldPosFromUVGLSL("probe_depth_data") .. [[
				void main() {
					if (probe_depth_data.depth_tex == -1) {
						set_linear_depth(1000.0);
						return;
					}

					float depth = sample_texture(TEXTURE(probe_depth_data.depth_tex), in_uv).r;

					if (depth <= 0.0) {
						set_linear_depth(1000.0);
						return;
					}

					float3 world_pos = get_world_pos(in_uv, depth);
					float radial_depth = length(world_pos - probe_depth_data.camera_position.xyz);
					set_linear_depth(radial_depth);
				}
			]],
		},
	}
	envprobe.equirect_depth_pipeline = EasyPipelineGraphics.New{
		ColorFormat = {{"r32_sfloat", {"linear_depth", "r"}}},
		DontCreateFramebuffers = true,
		Fragment = {
			PushConstants = {
				{
					Name = "probe_equirect_depth",
					Block = {
						{"source_tex", "int"},
					},
					Write = function(self, block)
						local probe = envprobe.current_prefilter_probe
						block.source_tex = self:GetCubeMapTextureIndex(probe.depth_cubemap)
						return block
					end,
				},
			},
			CustomDeclarations = [[
			]] .. glsl_common.GetEquirectGLSL() .. [[
			]],
			Shader = [[

				void main() {
					if (probe_equirect_depth.source_tex == -1) {
						set_linear_depth(1000.0);
						return;
					}

					float3 dir = equirect_uv_to_dir(in_uv);
					float depth = sample_texture(CUBEMAP(probe_equirect_depth.source_tex), dir).r;
					set_linear_depth(depth);
				}
			]],
		},
	}
	envprobe.prefilter_pipeline = EasyPipelineGraphics.New{
		ConstantPlacement = {
			mode = "auto",
			fallback = "uniform_buffer",
		},
		ColorFormat = {{envprobe.FORMAT, {"color", "rgba"}}},
		RasterizationSamples = "1",
		Fragment = {
			Constants = {
				{
					Name = "fragment",
					Storage = "auto",
					Prefer = "push",
					Block = {
						{"roughness", "float"},
						{"input_texture_index", "int"},
						{"resolution", "float"},
						{"add_sun_disc", "int"},
						{"probe_scale", "float"},
						{"sun_direction", "vec4"},
						{"camera_position", "vec4"},
						{"sun_illuminance", "float"},
						unpack(atmosphere.GetBlockLayout()),
					},
					Write = function(self, block)
						local probe = envprobe.current_prefilter_probe
						block.roughness = envprobe.current_roughness or 0
						block.input_texture_index = self:GetCubeMapTextureIndex(probe.source_cubemap)
						block.resolution = probe.size
						block.add_sun_disc = probe == envprobe.environment_probe and 1 or 0
						block.probe_scale = get_probe_scale(probe)
						return write_sky_constants(self, block)
					end,
				},
			},
			CustomDeclarations = [[
			]] .. glsl_common.GetEquirectGLSL() .. ibl.GetBRDFGLSLCode() .. atmosphere.GetGLSLDefines("fragment", "fragment.sun_illuminance") .. atmosphere.GetGLSLCode() .. [[
			]],
			Shader = [[

				void main() {
					float3 N = equirect_uv_to_dir(in_uv);
					float3 R = N;
					float3 V = R;

					static const uint SAMPLE_COUNT = 512u;
					float totalWeight = 0.0;
					float3 prefilteredColor = float3(0.0);
					float roughness = clamp(fragment.roughness, 0.0, 1.0);

					if (roughness < 0.001) {
						prefilteredColor = CUBEMAP(fragment.input_texture_index).SampleLevel(N, 0.0).rgb;

						if (fragment.add_sun_disc != 0) {
							// the stored texels are looked up mirrored in x (correct_environment_lookup_dir), so the disc goes at the mirrored direction
							const float3 MIRROR = float3(-1.0, 1.0, 1.0);
							float3 texel_dir = equirect_uv_to_dir(in_uv) * MIRROR;
							prefilteredColor += get_celestial_discs(texel_dir, equirect_uv_to_dir(in_uv + ddx(in_uv)) * MIRROR - texel_dir, equirect_uv_to_dir(in_uv + ddy(in_uv)) * MIRROR - texel_dir, fragment.camera_position.xyz);
						}

						set_color(float4(min(prefilteredColor / fragment.probe_scale, float3(65504.0)), fragment.probe_scale));
						return;
					}

					for(uint i = 0u; i < SAMPLE_COUNT; ++i) {
						float2 Xi = Hammersley(i, SAMPLE_COUNT);
						float3 H  = ImportanceSampleGGX(Xi, N, roughness);
						float3 L  = normalize(2.0 * dot(V, H) * H - V);

						float NoL = max(dot(N, L), 0.0);
						if(NoL > 0.0) {
							float NoH = max(dot(N, H), 0.0);
							float VoH = max(dot(V, H), 0.0001);
							float D = D_GGXPerceptual(roughness, NoH);
							float pdf = max((D * NoH / (4.0 * VoH)), 0.0001);

							float resolution = fragment.resolution;
							float saSample = 1.0 / (float(SAMPLE_COUNT) * pdf);
							float saTexel  = 4.0 * PI / (6.0 * resolution * resolution);

							float mipBias = max(saSample / saTexel, 1.0);
							float lod = clamp(0.5 * log2(mipBias), 0.0, 8.0);

							float3 sampledColor = CUBEMAP(fragment.input_texture_index).SampleLevel(L, lod).rgb;
							sampledColor = min(sampledColor, float3(65504.0));

							prefilteredColor += sampledColor * NoL;
							totalWeight      += NoL;
						}
					}

					if (totalWeight > 0.0001) {
						prefilteredColor /= totalWeight;
					} else {
						prefilteredColor = CUBEMAP(fragment.input_texture_index).SampleLevel(N, 0.0).rgb;
					}

					prefilteredColor = clamp(prefilteredColor / fragment.probe_scale, float3(0.0), float3(65504.0));
					set_color(float4(prefilteredColor, fragment.probe_scale));
				}
			]],
		},
	}
	envprobe.irradiance_pipeline = EasyPipelineGraphics.New{
		ColorFormat = {{envprobe.FORMAT, {"color", "rgba"}}},
		RasterizationSamples = "1",
		Fragment = {
			PushConstants = {
				{
					Name = "fragment",
					Block = {
						{"input_texture_index", "int"},
						{"source_lod", "float"},
						{"probe_scale", "float"},
					},
					Write = function(self, block)
						local probe = envprobe.current_prefilter_probe
						block.input_texture_index = self:GetCubeMapTextureIndex(probe.source_cubemap)
						block.source_lod = math.max(math.log(probe.size / envprobe.IRRADIANCE_SOURCE_SIZE) / math.log(2), 0)
						block.probe_scale = get_probe_scale(probe)
						return block
					end,
				},
			},
			CustomDeclarations = [[
			]] .. glsl_common.GetEquirectGLSL() .. [[
				static const int IRRADIANCE_SOURCE_SIZE = ]] .. envprobe.IRRADIANCE_SOURCE_SIZE .. [[;
			]],
			Shader = [[

				float3 get_cube_texel_direction(int face, float2 uv) {
					if (face == 0) return float3(1.0, uv.y, uv.x);
					if (face == 1) return float3(-1.0, uv.y, uv.x);
					if (face == 2) return float3(uv.x, 1.0, uv.y);
					if (face == 3) return float3(uv.x, -1.0, uv.y);
					if (face == 4) return float3(uv.x, uv.y, 1.0);
					return float3(uv.x, uv.y, -1.0);
				}

				void main() {
					float3 N = equirect_uv_to_dir(in_uv);
					float3 irradiance = float3(0.0);
					float texel_size = 2.0 / float(IRRADIANCE_SOURCE_SIZE);

					for (int face = 0; face < 6; face++) {
						for (int y = 0; y < IRRADIANCE_SOURCE_SIZE; y++) {
							for (int x = 0; x < IRRADIANCE_SOURCE_SIZE; x++) {
								float2 uv = (float2(float(x), float(y)) + 0.5) * texel_size - 1.0;
								float3 texel_dir = get_cube_texel_direction(face, uv);
								float length_sq = dot(texel_dir, texel_dir);
								float NoL = dot(N, texel_dir) * rsqrt(length_sq);

								if (NoL <= 0.0) continue;

								float solid_angle = texel_size * texel_size / (length_sq * sqrt(length_sq));
								float3 radiance = min(CUBEMAP(fragment.input_texture_index).SampleLevel(texel_dir, fragment.source_lod).rgb, float3(65504.0));
								irradiance += radiance * (NoL * solid_angle);
							}
						}
					}

					set_color(float4(irradiance / (3.14159265359 * fragment.probe_scale), fragment.probe_scale));
				}
			]],
		},
	}
end

local pvm_cached = Matrix44()

function envprobe.GetProjectionViewWorldMatrix()
	render3d.GetWorldMatrix():GetMultiplied(envprobe.camera:BuildViewMatrix(), pvm_cached)
	pvm_cached:GetMultiplied(envprobe.camera:BuildProjectionMatrix(), pvm_cached)
	return pvm_cached
end

local function acquire_probe_command_buffer(cmd)
	if cmd then return cmd, false end

	cmd = render.GetCommandBuffer()

	if cmd then return cmd, false end

	cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	return cmd, true
end

local function submit_probe_command_buffer(cmd, own_cmd)
	if not own_cmd then return end

	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
end

local function get_probe_capture_bundle(size)
	envprobe.capture_bundles = envprobe.capture_bundles or {}
	local bundle = envprobe.capture_bundles[size]

	if bundle then return bundle end

	bundle = render3d.CreatePipelineBundle{
		framebuffer_size = {x = size, y = size},
		filter = function(name)
			return name:find("^gbuffer") ~= nil or name == "lighting" or name == "water"
		end,
	}
	envprobe.capture_bundles[size] = bundle
	return bundle
end

local function get_probe_capture_context()
	return {
		debug_mode = 1,
		allow_envprobe = false,
		allow_probe_reflections = false,
		allow_last_frame_history = false,
		pipeline_flags = {
			reflections = envprobe.capture_pipeline_flags.reflections == true,
			water = envprobe.capture_pipeline_flags.water ~= false,
		},
	}
end

local function get_probe_capture_source_texture(bundle)
	local current_idx = system.GetFrameNumber() % 2 + 1

	if
		envprobe.capture_pipeline_flags.water ~= false and
		render3d.IsBundlePassEnabled(bundle, "water") and
		bundle.pipelines.water.framebuffers
	then
		return bundle.pipelines.water:GetFramebuffer(current_idx):GetAttachment("color")
	end

	if render3d.IsBundlePassEnabled(bundle, "lighting") then
		return bundle.pipelines.lighting:GetFramebuffer(current_idx):GetAttachment("color")
	end

	return nil
end

local function get_probe_capture_depth_texture(bundle)
	if not render3d.IsBundlePassEnabled(bundle, "gbuffer") then return nil end

	local framebuffer = bundle.pipelines.gbuffer:GetFramebuffer()
	return framebuffer and framebuffer:GetDepthTexture() or nil
end

do
	local function has_body_moved(dir, last)
		local degrees = math.min(
			envprobe.SUN_CHANGE_DEGREES,
			envprobe.HORIZON_SUN_CHANGE_DEGREES + envprobe.SUN_CHANGE_DEGREES_PER_ELEVATION * math.abs(math.deg(math.asin(math.clamp(dir.y, -1, 1))))
		)
		return dir:GetDot(last) < math.cos(math.rad(degrees))
	end

	function envprobe.HasSkyChanged()
		local environment_map_version = atmosphere.GetEnvironmentMapVersion()

		if environment_map_version ~= envprobe.last_environment_map_version then
			envprobe.last_environment_map_version = environment_map_version
			return true
		end

		local sun = get_primary_sun(render3d.GetLights())

		if not sun then return false end

		local sky = atmosphere.GetSky()
		local sun_dir = sky and sky.sun_direction or sun.Owner.transform:GetRotation():GetBackward()
		local moon_dir = sky and sky.moon_direction or sun_dir
		local cloud_version = clouds.GetSkyVersion()

		if
			not envprobe.last_sun_direction or
			has_body_moved(sun_dir, envprobe.last_sun_direction) or
			has_body_moved(moon_dir, envprobe.last_moon_direction) or
			cloud_version ~= envprobe.last_cloud_version or
			atmosphere.IsEnabled() ~= envprobe.last_atmosphere_enabled
		then
			envprobe.last_sun_direction = sun_dir:Copy()
			envprobe.last_moon_direction = moon_dir:Copy()
			envprobe.last_cloud_version = cloud_version
			envprobe.last_atmosphere_enabled = atmosphere.IsEnabled()
			return true
		end

		return false
	end
end

function envprobe.ForceBake()
	envprobe.last_sun_direction = nil
end

local function transition_face(cmd, texture, face_idx, to_attachment)
	if to_attachment then
		render.TransitionResourceTo(
			texture,
			"color_attachment_optimal",
			{
				cmd = cmd,
				srcStage = "fragment_shader",
				srcAccess = "shader_read",
				dstStage = "color_attachment_output",
				dstAccess = "color_attachment_write",
				base_array_layer = face_idx,
				layer_count = 1,
				base_mip_level = 0,
				level_count = 1,
			}
		)
	else
		render.TransitionResourceFrom(
			texture,
			"shader_read_only_optimal",
			{
				cmd = cmd,
				srcStage = "color_attachment_output",
				srcAccess = "color_attachment_write",
				dstStage = "fragment_shader",
				dstAccess = "shader_read",
				base_array_layer = face_idx,
				layer_count = 1,
				base_mip_level = 0,
				level_count = 1,
			}
		)
	end
end

local function draw_fullscreen(cmd, pipeline, w, h)
	h = h or w
	cmd:SetViewport(0, 0, w, h)
	cmd:SetScissor(0, 0, w, h)
	cmd:SetCullMode("none")
	pipeline:UploadConstants()
	pipeline:Bind(cmd)
	cmd:Draw(3, 1, 0, 0)
end

function envprobe.RenderProbeFaces(cmd, probe, num_faces, render_geometry)
	if not envprobe.sky_pipeline then return end

	num_faces = num_faces or 1
	envprobe.current_sky_probe = probe
	render.PushCommandBuffer(cmd)
	local SIZE = probe.size
	envprobe.camera:SetPosition(probe.position)
	envprobe.camera:SetViewport(Rect(0, 0, SIZE, SIZE))

	for _ = 1, num_faces do
		local face_idx = envprobe.current_face
		envprobe.camera:SetAngles(face_angles[face_idx + 1])
		local proj = envprobe.camera:BuildProjectionMatrix()
		local view = envprobe.camera:BuildViewMatrix():Copy()
		view.m30, view.m31, view.m32 = 0, 0, 0
		local proj_view = view * proj
		proj_view:GetInverse(envprobe.inv_projection_view)

		if render_geometry then
			local bundle = get_probe_capture_bundle(SIZE)
			local capture_context = get_probe_capture_context()
			render3d.PushCamera(envprobe.camera)
			render3d.RunPipelineBundle(bundle, cmd, capture_context)
			envprobe.current_capture_source_texture = get_probe_capture_source_texture(bundle)
			envprobe.current_capture_depth_texture = get_probe_capture_depth_texture(bundle)
			transition_face(cmd, probe.source_cubemap, face_idx, true)
			transition_face(cmd, probe.depth_cubemap, face_idx, true)
			cmd:BeginRendering{
				color_attachments = {
					{
						color_image_view = probe.source_face_views[face_idx],
						clear_color = {0, 0, 0, 1},
						load_op = "clear",
						store_op = "store",
					},
				},
				w = SIZE,
				h = SIZE,
			}
			draw_fullscreen(cmd, envprobe.capture_copy_pipeline, SIZE)
			cmd:EndRendering()
			cmd:BeginRendering{
				color_attachments = {
					{
						color_image_view = probe.depth_face_views[face_idx],
						clear_color = {1000, 0, 0, 0},
						load_op = "clear",
						store_op = "store",
					},
				},
				w = SIZE,
				h = SIZE,
			}
			draw_fullscreen(cmd, envprobe.capture_depth_pipeline, SIZE)
			cmd:EndRendering()
			render3d.PopCamera()
		else
			transition_face(cmd, probe.source_cubemap, face_idx, true)
			transition_face(cmd, probe.depth_cubemap, face_idx, true)
			cmd:BeginRendering{
				color_attachments = {
					{
						color_image_view = probe.source_face_views[face_idx],
						clear_color = {0, 0, 0, 1},
						load_op = "clear",
						store_op = "store",
					},
					{
						color_image_view = probe.depth_face_views[face_idx],
						clear_color = {1000, 0, 0, 0},
						load_op = "clear",
						store_op = "store",
					},
				},
				w = SIZE,
				h = SIZE,
			}
			draw_fullscreen(
				cmd,
				probe.environment and envprobe.environment_sky_pipeline or envprobe.sky_pipeline,
				SIZE
			)
			cmd:EndRendering()
		end

		transition_face(cmd, probe.source_cubemap, face_idx, false)
		transition_face(cmd, probe.depth_cubemap, face_idx, false)
		envprobe.current_face = (envprobe.current_face + 1) % 6
	end

	render.PopCommandBuffer()
end

local function render_equirect(cmd, pipeline, texture, view, w, h, mip_level)
	mip_level = mip_level or 0
	render.TransitionResourceTo(
		texture,
		"color_attachment_optimal",
		{
			cmd = cmd,
			srcStage = "fragment_shader",
			srcAccess = "shader_read",
			dstStage = "color_attachment_output",
			dstAccess = "color_attachment_write",
			base_array_layer = 0,
			layer_count = 1,
			base_mip_level = mip_level,
			level_count = 1,
		}
	)
	cmd:BeginRendering{
		color_image_view = view,
		w = w,
		h = h,
		clear_color = {0, 0, 0, 1},
	}
	draw_fullscreen(cmd, pipeline, w, h)
	cmd:EndRendering()
	render.TransitionResourceFrom(
		texture,
		"shader_read_only_optimal",
		{
			cmd = cmd,
			srcStage = "color_attachment_output",
			srcAccess = "color_attachment_write",
			dstStage = "fragment_shader",
			dstAccess = "shader_read",
			base_array_layer = 0,
			layer_count = 1,
			base_mip_level = mip_level,
			level_count = 1,
		}
	)
end

local release_texture_index_later

do
	local pending = {}
	local pending_count = 0

	function release_texture_index_later(pipeline, texture)
		pending[pending_count + 1] = pipeline
		pending[pending_count + 2] = texture
		pending_count = pending_count + 2
	end

	event.AddListener(
		"PreRenderPass",
		"envprobe_release_texture_indices",
		function()
			for i = 1, pending_count, 2 do
				if pending[i]:IsValid() then pending[i]:ReleaseTextureIndex(pending[i + 1]) end

				pending[i] = nil
				pending[i + 1] = nil
			end

			pending_count = 0
		end,
		{priority = 1000}
	)
end

function envprobe.PrefilterProbe(cmd, probe)
	if not envprobe.prefilter_pipeline then return end

	render.PushCommandBuffer(cmd)
	local SIZE = probe.size
	local num_mips = probe.color_equirect.mip_map_levels
	envprobe.current_prefilter_probe = probe
	probe.source_cubemap:GenerateMipmaps("shader_read_only_optimal")
	local roughest_mip = math.max(math.min(ibl.GetPrefilterMipCount(SIZE), num_mips) - 1, 1)
	local base_w, base_h = equirect_dims(SIZE)

	for m = 0, num_mips - 1 do
		envprobe.current_roughness = math.min(m / roughest_mip, 1)
		local w = math.max(1, math.floor(base_w / (2 ^ m)))
		local h = math.max(1, math.floor(base_h / (2 ^ m)))
		render_equirect(
			cmd,
			envprobe.prefilter_pipeline,
			probe.color_equirect,
			probe.color_equirect_mip_views[m],
			w,
			h,
			m
		)
	end

	if probe.irradiance_equirect then
		local w, h = equirect_dims(envprobe.IRRADIANCE_SIZE)
		render_equirect(
			cmd,
			envprobe.irradiance_pipeline,
			probe.irradiance_equirect,
			probe.irradiance_equirect_view,
			w,
			h
		)
	end

	if probe.depth_equirect then
		local w, h = equirect_dims(SIZE)
		render_equirect(
			cmd,
			envprobe.equirect_depth_pipeline,
			probe.depth_equirect,
			probe.depth_equirect_view,
			w,
			h
		)
	end

	release_texture_index_later(envprobe.prefilter_pipeline, probe.source_cubemap)

	if probe.irradiance_equirect then
		release_texture_index_later(envprobe.irradiance_pipeline, probe.source_cubemap)
	end

	if probe.depth_equirect then
		release_texture_index_later(envprobe.equirect_depth_pipeline, probe.depth_cubemap)
	end

	render.PopCommandBuffer()
end

function envprobe.BakeProbe(cmd, probe)
	if not probe.layouts_initialized then
		initialize_probe_layouts(cmd, probe)
		probe.layouts_initialized = true
	end

	local saved_face = envprobe.current_face
	envprobe.current_face = 0
	envprobe.RenderProbeFaces(cmd, probe, 6, false)
	envprobe.PrefilterProbe(cmd, probe)
	envprobe.current_face = saved_face
end

function envprobe.UpdateEnvironmentProbe(cmd, sun_changed)
	if not envprobe.environment_probe then return end

	local env_probe = envprobe.environment_probe
	sun_changed = sun_changed == nil and envprobe.HasSkyChanged() or sun_changed

	if not sun_changed and not env_probe.needs_update then return end

	local own_cmd
	cmd, own_cmd = acquire_probe_command_buffer(cmd)
	envprobe.BakeProbe(cmd, env_probe)
	env_probe.needs_update = false
	env_probe.last_rendered = system.GetTime()
	submit_probe_command_buffer(cmd, own_cmd)
end

function envprobe.GetProbes()
	return envprobe.probes
end

function envprobe.SetEnabled(enabled)
	envprobe.enabled = enabled
end

function envprobe.IsEnabled()
	return envprobe.enabled
end

function envprobe.SetStarsTexture(texture)
	atmosphere.SetStarsTexture(texture)
end

function envprobe.GetStarsTexture()
	return atmosphere.GetStarsTexture()
end

local function is_probe_in_list(probe)
	for _, other in ipairs(envprobe.probes) do
		if other == probe then return true end
	end

	return false
end

local function select_probe_to_capture(now, camera_position)
	local current = envprobe.current_probe

	if current and envprobe.current_face > 0 and is_probe_in_list(current) then
		return current
	end

	local best
	local best_score = -math.huge

	for _, probe in ipairs(envprobe.probes) do
		local score

		if probe.needs_update then
			score = 1e9 - (probe.position - camera_position):GetLength()
		elseif
			probe.update_mode == envprobe.UPDATE_DYNAMIC and
			now - (
				probe.last_rendered or
				0
			) >= envprobe.DYNAMIC_INTERVAL
		then
			score = (
					now - (
						probe.last_rendered or
						0
					)
				) * 100 - (
					probe.position - camera_position
				):GetLength()
		end

		if score and score > best_score then
			best_score = score
			best = probe
		end
	end

	return best
end

do
	local ALTITUDE_STEP = 1.1
	local ALTITUDE_OFFSET = 10
	local ALTITUDE_REBAKE_INTERVAL = 0.25
	-- surfaces seen from a high camera lie far below it, so they are lit by the sky near the ground, not by the camera's
	local MAX_ALTITUDE = 4000
	local HORIZONTAL_STEP = 20000
	local log_step = math.log(ALTITUDE_STEP)

	function envprobe.UpdateEnvironmentAltitude()
		local probe = envprobe.environment_probe

		if not probe then return end

		local position = render3d.GetCamera():GetPosition()
		local height = math.min(math.max(position.y + planet.GetDrop(position.x, position.z), 0), MAX_ALTITUDE)
		local key = math.floor(math.log(1 + height / ALTITUDE_OFFSET) / log_step)
		local cell_x = math.floor(position.x / HORIZONTAL_STEP + 0.5)
		local cell_z = math.floor(position.z / HORIZONTAL_STEP + 0.5)

		if
			key == envprobe.environment_altitude_key and
			cell_x == envprobe.environment_cell_x and
			cell_z == envprobe.environment_cell_z
		then
			return
		end

		local now = system.GetTime()

		if
			envprobe.environment_altitude_key and
			now - probe.last_rendered < ALTITUDE_REBAKE_INTERVAL
		then
			return
		end

		envprobe.environment_altitude_key = key
		envprobe.environment_cell_x = cell_x
		envprobe.environment_cell_z = cell_z
		probe.position.x = cell_x * HORIZONTAL_STEP
		probe.position.z = cell_z * HORIZONTAL_STEP
		probe.position.y = ALTITUDE_OFFSET * (
				ALTITUDE_STEP ^ key - 1
			) - planet.GetDrop(probe.position.x, probe.position.z)
		probe.needs_update = true
	end
end

event.AddListener("PreRenderPass", "envprobe_update", function()
	if not envprobe.enabled then return end

	if not envprobe.sky_pipeline then return end

	envprobe.UpdateEnvironmentAltitude()
	local cmd, own_cmd = acquire_probe_command_buffer()
	local sun_changed = envprobe.HasSkyChanged()

	if sun_changed then envprobe.MarkAllReflectionProbesDirty() end

	envprobe.UpdateEnvironmentProbe(cmd, sun_changed)

	if envprobe.reflection_probes_enabled:Get() and #envprobe.probes > 0 then
		local now = system.GetTime()
		local probe = select_probe_to_capture(now, render3d.GetCamera():GetPosition())

		if probe then
			if probe ~= envprobe.current_probe then
				envprobe.current_probe = probe
				envprobe.current_face = 0
			end

			local faces = math.max(math.floor(envprobe.FACES_PER_FRAME), 1)
			faces = math.min(faces, 6 - envprobe.current_face)
			envprobe.RenderProbeFaces(cmd, probe, faces, true)

			if envprobe.current_face == 0 then
				envprobe.PrefilterProbe(cmd, probe)
				probe.needs_update = false
				probe.last_rendered = now
				envprobe.current_probe = nil
			end
		end
	end

	submit_probe_command_buffer(cmd, own_cmd)
end)

commands.Add("envprobe_spawn=number|nil,string|nil", function(radius, update_mode)
	if update_mode == "" then update_mode = nil end

	local position = render3d.GetCamera():GetPosition()
	local probe, created = envprobe.EnsureReflectionProbe(position, radius, update_mode or envprobe.UPDATE_STATIC)
	envprobe.reflection_probes_enabled:Set(true)
	logf(
		"[envprobe] %s reflection probe at (%.1f %.1f %.1f) radius %.1f\n",
		created and "spawned" or "reused",
		probe.position.x,
		probe.position.y,
		probe.position.z,
		probe.radius
	)
end)

commands.Add("envprobe_clear", function()
	envprobe.ClearReflectionProbes()
	logf("[envprobe] removed all reflection probes\n")
end)

commands.Add("envprobe_rebuild=string|nil", function(update_mode)
	if update_mode == "" then update_mode = nil end

	if update_mode then
		assert(
			update_mode == envprobe.UPDATE_STATIC or
				update_mode == envprobe.UPDATE_DYNAMIC or
				update_mode == envprobe.UPDATE_MANUAL,
			"envprobe_rebuild expects static, dynamic, or manual"
		)
	end

	local marked = envprobe.MarkAllReflectionProbesDirty(update_mode)
	logf(
		"[envprobe] marked %d reflection probes dirty%s\n",
		marked,
		update_mode and (" mode=" .. update_mode) or ""
	)
end)

if
	not render3d.initializing and
	render3d and
	render3d.pipelines and
	render3d.pipelines.gbuffer
then
	envprobe.Initialize()
end

return envprobe
