local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local particles = import("goluwa/render3d/vfx/particles.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local wind_debug = {}
local TRACERS = 8192
local TRACER_BOX = 60
local TRACER_STREAK = 0.3
local ARROW_GRID = 15
local ARROW_SPACING = 4
local ARROW_SECONDS = 0.6
pvars.StartGroup("Environment", "Wind", {store = false, prefix = "wind_"})
local mode = pvars.Setup2{
	key = "wind_debug",
	default = "off",
	enums = {"off", "tracers", "arrows", "both"},
	help = "show the wind field around the camera: tracers are streaks carried by the wind on the gpu, arrows a grid of what the cpu samples (the distance moved in 0.6 seconds). both are coloured by speed against the mean wind, blue slower, white the mean, red faster",
}
pvars.EndGroup()

local function shows(what)
	local value = mode:Get()
	return value == what or value == "both"
end

wind_debug.tracers = particles.Register{
	name = "wind_tracers",
	max_count = TRACERS,
	medium = "fog",
	lit = false,
	after_aa = true,
	streak_time = TRACER_STREAK,
	fade_time = 0.5,
	fade_near = 1,
	fade_far = TRACER_BOX * 0.5,
	depth_near = 0.3,
	depth_far = TRACER_BOX,
	IsActive = function()
		return shows("tracers")
	end,
	GetCount = function()
		return TRACERS, 30
	end,
	block = {
		{"mean", "vec3"},
		{"time", "float"},
	},
	WriteBlock = function(self, block)
		atmosphere.GetWind():CopyToFloatPointer(block.mean)
		block.time = atmosphere.GetWindTime()
		return block
	end,
	declarations = wind_field.GetGLSL() .. post_source.GetPreExposureGLSL("particle_data") .. [[
		static const float WIND_TRACER_BOX = ]] .. string.format("%.1f", TRACER_BOX) .. [[;
	]],
	spawn = [[
		float3 r = pcg3d_unorm(uint3(index, generation, 29u));
		float3 r2 = pcg3d_unorm(uint3(index, generation, 83u));
		p.position = particle_data.camera_position + float3(r.x - 0.5, r.y * 0.3 - 0.05, r.z - 0.5) * WIND_TRACER_BOX;
		p.width = 0.04;
		p.velocity = wind_at(p.position, wind_tracers_data.mean, wind_tracers_data.time);
		p.life = lerp(3.0, 6.0, r2.x);
	]],
	update = [[
		p.velocity = wind_at(p.position, wind_tracers_data.mean, wind_tracers_data.time);
		p.position += p.velocity * dt;
		float2 offset = p.position.xz - particle_data.camera_position.xz;
		float2 wrapped = (frac(offset / WIND_TRACER_BOX + 0.5) - 0.5) * WIND_TRACER_BOX;

		if (any((abs(wrapped - offset) > float2(0.01)))) {
			p.position.xz = particle_data.camera_position.xz + wrapped;
			particle_previous = p.position;
		}
	]],
	shade = [[
		float mean = max(length(wind_tracers_data.mean), 1e-3);
		float ratio = length(p.velocity) / mean;
		float3 color = ratio < 1.0 ? lerp(float3(0.1, 0.35, 1.0), float3(1.0), saturate(ratio * 2.0 - 1.0)) : lerp(float3(1.0), float3(1.0, 0.15, 0.05), saturate((ratio - 1.0) * 2.0));
		p.radiance = color * (0.6 / get_exposure());
	]],
}

do
	local function speed_color(ratio)
		if ratio < 1 then
			local t = math.clamp(ratio * 2 - 1, 0, 1)
			return Color(math.lerp(t, 0.1, 1), math.lerp(t, 0.35, 1), 1, 1)
		end

		local t = math.clamp((ratio - 1) * 2, 0, 1)
		return Color(1, math.lerp(t, 1, 0.15), math.lerp(t, 1, 0.05), 1)
	end

	event.AddListener("Update", "wind_debug", function()
		if not shows("arrows") then return end

		local camera = render3d.GetCamera():GetPosition()
		local mean = atmosphere.GetWind()
		local mean_speed = math.max(mean:GetLength(), 1e-3)
		local time = atmosphere.GetWindTime()
		local half = (ARROW_GRID - 1) / 2
		local base_x = math.floor(camera.x / ARROW_SPACING + 0.5) * ARROW_SPACING
		local base_z = math.floor(camera.z / ARROW_SPACING + 0.5) * ARROW_SPACING
		local y = camera.y - 1

		for i = 0, ARROW_GRID - 1 do
			for j = 0, ARROW_GRID - 1 do
				local x = base_x + (i - half) * ARROW_SPACING
				local z = base_z + (j - half) * ARROW_SPACING
				local vx, vy, vz = wind_field.Sample(x, y, z, time, mean)
				local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
				debug_draw.DrawLine{
					id = "wind_arrow_" .. i .. "_" .. j,
					from = Vec3(x, y, z),
					to = Vec3(x + vx * ARROW_SECONDS, y + vy * ARROW_SECONDS, z + vz * ARROW_SECONDS),
					color = speed_color(speed / mean_speed),
					width = 0.06,
					beam = true,
					time = 0.1,
				}
			end
		end
	end)
end

return wind_debug
