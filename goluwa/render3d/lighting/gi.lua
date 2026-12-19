local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local indirect_look = import("goluwa/render3d/lighting/indirect_look.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local world_cache = import("goluwa/render3d/raytraced/world_cache.lua")
local air_cache = import("goluwa/render3d/raytraced/air_cache.lua")
local radiance = import("goluwa/render3d/raytraced/radiance.lua")
local gi = {}

function gi.IsPerPixel()
	return render3d.IsPassEnabled("radiance")
end

function gi.GetScreenTexture()
	if gi.IsPerPixel() then return radiance.GetOutputTexture(1) end

	return nil
end

function gi.GetScreenGeometryTexture()
	if gi.IsPerPixel() then return radiance.GetOutputTexture(2) end

	return nil
end

function gi.GetScreenSpecularTexture()
	if gi.IsPerPixel() then return radiance.GetSpecularTexture() end

	return nil
end

function gi.GetScreenReflectionTexture()
	if gi.IsPerPixel() then return radiance.GetReflectionTexture() end

	return nil
end

function gi.GetScreenLightChangeTexture()
	if gi.IsPerPixel() then return radiance.GetFlagsTexture() end

	return nil
end

function gi.GetScreenReflectionRoughness()
	return radiance.reflection_roughness:Get()
end

function gi.IsDebugGI()
	if gi.IsPerPixel() then return radiance.IsDebugGI() end

	return false
end

function gi.GetDebugOverlayTexture()
	if gi.GetMode() ~= "radiance_cache" then return nil end

	return radiance_cache.GetDebugOverlayTexture()
end

function gi.ResetHistory()
	world_cache.ResetHistory()
	air_cache.ResetHistory()
	radiance_cache.ResetHistory()
	radiance.ResetHistory()
end

function gi.GetProbeBlockLayout()
	local layout = table.copy(radiance_cache.GetProbeBlockLayout())
	layout[#layout + 1] = {"gi_mode", "int"}
	return layout
end

function gi.WriteProbeBlock(self, block)
	radiance_cache.WriteProbeBlock(self, block)
	local mode = gi.GetMode()
	block.gi_mode = gi.MODES[mode]

	if mode ~= "radiance_cache" then
		block.radiance_cache_cascade_count = 0
		block.radiance_cache_reset_mask = 0
		block.radiance_cache_update_mask = 0
		block.radiance_cache_rt_ready = render.GetDevice().ray_query_supported and 1 or 0
	end

	return block
end

function gi.GetCommonGLSL()
	return radiance_cache.GetCommonGLSL() .. [[

		#define GI_MODE_NONE 0
		#define GI_MODE_CACHE 1

		bool gi_available() {
			return radiance_cache_data.radiance_cache_cascade_count > 0 || air_cache_available();
		}

		bool gi_in_volume(float3 P) {
			return radiance_cache_in_volume(P) || air_cache_covers(P);
		}

		bool gi_covers(float3 P, float weight) {
			return weight > 0.0 || radiance_cache_data.gi_mode == GI_MODE_CACHE && radiance_cache_in_volume(P);
		}

		// the air cache first: the probes only where it has no cell
		float4 gi_sample_irradiance_pair(float3 P, float3 N, float3 L, float3 L2, float3 V, bool smooth_blend, float visibility_min_weight, out float weight, out float4 second) {
			float4 air;

			if (air_cache_irradiance(P + N * 0.05 * radiance_cache_data.radiance_cache_view_scale, L, air)) {
				weight = 1.0;
				second = air;

				if (any(L2 != L)) air_cache_irradiance(P + N * 0.05 * radiance_cache_data.radiance_cache_view_scale, L2, second);

				return air;
			}

			return radiance_cache_sample_irradiance_pair(P, N, L, L2, V, smooth_blend, visibility_min_weight, weight, second);
		}

		float4 gi_sample_irradiance(float3 P, float3 N, float3 V, bool smooth_blend, float visibility_min_weight, out float weight) {
			float4 second;
			return gi_sample_irradiance_pair(P, N, N, N, V, smooth_blend, visibility_min_weight, weight, second);
		}
	]]
end

function gi.GetMediumGLSL()
	return radiance_cache.GetMediumGLSL() .. [[

		float4 gi_sample_medium(float3 P, out float weight, out float3 local, out float3 emitters, out float3 emitters_toward) {
				return radiance_cache_sample_medium(P, weight, local, emitters, emitters_toward);
		}
	]]
end

return gi
