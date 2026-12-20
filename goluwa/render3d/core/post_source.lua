local pvars = import("goluwa/cli/pvars.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local ambient_occlusion = import("goluwa/render3d/lighting/ambient_occlusion.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local gbuffer_inspect = import("goluwa/render3d/gbuffer/inspect.lua")
local path_trace = import("goluwa/render3d/raytraced/path_trace.lua")
local post_source = {}

function post_source.IsMirageActive()
	return render3d.HasPass("mirage") and
		render3d.IsPassEnabled("mirage") and
		render3d.pipelines.mirage.is_enabled()
end

function post_source.GetMirageHeatTexture()
	return render3d.pipelines.mirage_heat:GetFramebuffer():GetAttachment("heat")
end

function post_source.GetOpaqueSceneTexture()
	return render3d.GetSceneColor("water", true)
end

function post_source.GetRawSceneSourceFramebuffer()
	return render3d.GetSceneColorFramebuffer("camera_medium", true)
end

function post_source.GetRawSceneSourceTexture()
	return render3d.GetSceneColor("camera_medium", true)
end

function post_source.GetDebugTexture()
	if gbuffer_inspect.IsFullScreen() then
		return render3d.pipelines.gbuffer_inspect:GetFramebuffer():GetAttachment("color")
	end

	if render3d.HasPass("emitters_debug") and pvars.Get("r_debug_emitters") ~= "off" then
		return render3d.pipelines.emitters_debug:GetFramebuffer():GetAttachment("color")
	end

	if render3d.HasPass("world_cache_debug") and pvars.Get("world_cache_debug") ~= "off" then
		return render3d.pipelines.world_cache_debug:GetFramebuffer():GetAttachment("color")
	end

	if air_grid.GetDebugView() ~= 0 and render3d.IsPassEnabled("air_grid") then
		return render3d.pipelines.air_grid_debug:GetFramebuffer():GetAttachment("color")
	end

	if
		ambient_occlusion.GetDebugView() ~= 0 and
		render3d.IsPassEnabled("ambient_occlusion_debug")
	then
		return render3d.pipelines.ambient_occlusion_debug:GetFramebuffer():GetAttachment("color")
	end

	return path_trace.GetDifferenceTexture()
end

function post_source.IsEffectLayerActive()
	return render3d.HasPass("effects_post") and render3d.pipelines.effects_post.is_enabled()
end

function post_source.IsScreenFieldsActive()
	return import("goluwa/render3d/post/screen_fields.lua").IsActive()
end

function post_source.GetEffectLayerTexture()
	return render3d.pipelines.effects_post_layer:GetFramebuffer():GetAttachment("color")
end

-- under taa, the resolve in linear light: the picture's resolve averages in a compressed space, where a source far
-- brighter than white loses its light. Without the effect layer, which is not in it
function post_source.GetLinearResolveTexture()
	if not render3d.IsAntiAliasingEnabled("taa") then return nil end

	return render3d.pipelines.taa:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("linear_color")
end

function post_source.GetBloomSceneTexture()
	return post_source.GetLinearResolveTexture() or render3d.GetSceneColor("effects_post")
end

function post_source.GetScreenFieldsTexture()
	if
		render3d.IsPassEnabled("screen_fields") and
		post_source.IsScreenFieldsActive() and
		render3d.pipelines.screen_fields.framebuffers
	then
		return render3d.pipelines.screen_fields:GetFramebuffer():GetAttachment("color")
	end
end

function post_source.GetExposureTexture(previous)
	if not render3d.IsPassEnabled("blit") then return nil end

	local pipeline = render3d.pipelines.exposure_feedback

	if not pipeline.framebuffers then return nil end

	local current = system.GetFrameNumber() % 2 == 0 and 1 or 2
	return pipeline:GetFramebuffer():GetAttachment(previous and 3 - current or current)
end

post_source.PRE_EXPOSURE_HEADROOM = 32
post_source.UNEXPOSED_SDR_WHITE = 10000
post_source.pre_exposure_block = {
	{"pre_exposure_tex", "int"},
	{"prev_pre_exposure_tex", "int"},
}

function post_source.WritePreExposureBlock(self, block)
	local current = post_source.GetExposureTexture(true)
	local previous = post_source.GetExposureTexture(false)
	block.pre_exposure_tex = current and self:GetTextureIndex(current) or -1
	block.prev_pre_exposure_tex = previous and self:GetTextureIndex(previous) or -1
	return block
end

post_source.pre_exposure_block.Write = post_source.WritePreExposureBlock

function post_source.GetPreExposureFromExposureGLSL()
	return [[
		float pre_exposure_from_exposure(float exposure) {
			return exposure > 0.0 ? exposure / ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
		}
	]]
end

function post_source.GetPreExposureGLSL(block_name)
	return "\n#ifndef GOLUWA_PRE_EXPOSURE\n#define GOLUWA_PRE_EXPOSURE\n" .. post_source.GetPreExposureFromExposureGLSL() .. [[
		float read_pre_exposure(int texture_index) {
			return texture_index == -1 ? 1.0 : pre_exposure_from_exposure(TEXTURE(texture_index).SampleLevel(float2(0.5), 0.0).r);
		}

		// read once per invocation: light loops ask for the exposure per light
		static float cached_pre_exposure = -1.0;
		static float cached_previous_pre_exposure = -1.0;

		float get_pre_exposure() {
			if (cached_pre_exposure < 0.0) cached_pre_exposure = read_pre_exposure(]] .. block_name .. [[.pre_exposure_tex);

			return cached_pre_exposure;
		}

		float get_exposure() {
			return get_pre_exposure() * ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[;
		}

		float get_previous_pre_exposure() {
			if (cached_previous_pre_exposure < 0.0) cached_previous_pre_exposure = read_pre_exposure(]] .. block_name .. [[.prev_pre_exposure_tex);

			return cached_previous_pre_exposure;
		}
	#endif
	]]
end

function post_source.GetCompressGLSL()
	return glsl_common.GetLuminanceGLSL() .. [[
		float3 rgb_to_ycocg(float3 c) {
			return float3(
				0.25 * c.r + 0.5 * c.g + 0.25 * c.b,
				0.5 * c.r - 0.5 * c.b,
				-0.25 * c.r + 0.5 * c.g - 0.25 * c.b
			);
		}

		float3 ycocg_to_rgb(float3 c) {
			return float3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
		}

		float3 compress(float3 c, float exposure) {
			c *= exposure;
			return rgb_to_ycocg(c / (1.0 + luminance(c)));
		}

		float3 decompress(float3 c, float exposure) {
			float3 rgb = max(ycocg_to_rgb(c), float3(0.0));
			return rgb / max(1.0 - luminance(rgb), 1e-6) / exposure;
		}
	]]
end

return post_source
