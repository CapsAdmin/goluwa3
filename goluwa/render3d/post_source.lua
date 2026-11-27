local glsl_common = import("goluwa/render3d/glsl_common.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local ambient_occlusion = import("goluwa/render3d/ambient_occlusion.lua")
local air_grid = import("goluwa/render3d/air_grid.lua")
local gbuffer_inspect = import("goluwa/render3d/gbuffer_inspect.lua")
local path_trace = import("goluwa/render3d/path_trace.lua")
local dlss = import("goluwa/render3d/dlss.lua")
local post_source = {}

function post_source.GetOpaqueSceneFramebuffer()
	if render3d.IsWaterEnabled() then
		if render3d.IsPassEnabled("water") then
			local current_idx = system.GetFrameNumber() % 2 + 1

			if render3d.pipelines.water_resolve.framebuffers then
				return render3d.pipelines.water_resolve:GetFramebuffer(current_idx)
			end

			if render3d.pipelines.water.framebuffers then
				return render3d.pipelines.water:GetFramebuffer(current_idx)
			end
		end
	end

	if not render3d.HasPass("lighting") then return nil end

	if not render3d.IsPassEnabled("lighting") then
		return render3d.pipelines.lighting_albedo:GetFramebuffer(1)
	end

	return render3d.pipelines.lighting:GetFramebuffer(1)
end

function post_source.GetOpaqueSceneTexture()
	local framebuffer = post_source.GetOpaqueSceneFramebuffer()
	return framebuffer and framebuffer:GetAttachment("color") or nil
end

function post_source.GetFogSourceFramebuffer()
	if render3d.IsPassEnabled("volumetric_fog") then
		return render3d.pipelines.volumetric_fog:GetFramebuffer()
	end

	return post_source.GetOpaqueSceneFramebuffer()
end

function post_source.GetFogSourceTexture()
	return post_source.GetFogSourceFramebuffer():GetAttachment("color")
end

function post_source.IsMirageActive()
	return render3d.HasPass("mirage") and
		render3d.IsPassEnabled("mirage") and
		render3d.pipelines.mirage.is_enabled()
end

function post_source.GetMirageHeatTexture()
	return render3d.pipelines.mirage_heat:GetFramebuffer():GetAttachment("heat")
end

function post_source.GetMirageFramebuffer()
	if post_source.IsMirageActive() then
		return render3d.pipelines.mirage:GetFramebuffer()
	end

	return post_source.GetFogSourceFramebuffer()
end

function post_source.GetMirageTexture()
	return post_source.GetMirageFramebuffer():GetAttachment("color")
end

function post_source.GetFoggedOpaqueSceneFramebuffer()
	if
		render3d.IsPassEnabled("camera_medium") and
		render3d.pipelines.camera_medium.is_enabled()
	then
		return render3d.pipelines.camera_medium:GetFramebuffer()
	end

	return post_source.GetMirageFramebuffer()
end

function post_source.GetFoggedOpaqueSceneTexture()
	local framebuffer = post_source.GetFoggedOpaqueSceneFramebuffer()
	return framebuffer and framebuffer:GetAttachment("color") or nil
end

function post_source.GetRawSceneSourceTexture()
	return post_source.GetFoggedOpaqueSceneTexture()
end

function post_source.GetDebugTexture()
	if gbuffer_inspect.IsFullScreen() then
		return render3d.pipelines.gbuffer_inspect:GetFramebuffer():GetAttachment("color")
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
	return import("goluwa/render3d/screen_fields.lua").IsActive()
end

function post_source.GetEffectLayerTexture()
	return render3d.pipelines.effects_post_layer:GetFramebuffer():GetAttachment("color")
end

local function get_anti_aliased_scene_texture(self)
	if
		self.name ~= "easu" and
		render3d.pipelines.easu and
		render3d.pipelines.easu.is_enabled()
	then
		if render3d.pipelines.easu_sharpen.is_enabled() then
			return render3d.pipelines.easu_sharpen:GetFramebuffer():GetAttachment("color")
		end

		return render3d.pipelines.easu:GetFramebuffer():GetAttachment("color")
	end

	if
		self.name ~= "dlss" and
		(
			render3d.IsAntiAliasingEnabled("dlss") or
			render3d.IsAntiAliasingEnabled("dlss_rr")
		)
		and
		not dlss.show_input:Get()
	then
		return render3d.pipelines.dlss:GetFramebuffer():GetAttachment("color")
	end

	if self.name ~= "taa" and render3d.IsAntiAliasingEnabled("taa") then
		if render3d.pipelines.taa_sharpen.is_enabled() then
			return render3d.pipelines.taa_sharpen:GetFramebuffer():GetAttachment("color")
		end

		return render3d.pipelines.taa:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("color")
	end

	if
		render3d.IsAntiAliasingEnabled("edge_aa") or
		render3d.IsAntiAliasingEnabled("edge_aa_t")
	then
		return render3d.pipelines.edge_aa:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("color")
	end

	if render3d.IsAntiAliasingEnabled("ssaa") then
		return render3d.pipelines.ssaa:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("color")
	end

	if render3d.IsAntiAliasingEnabled("fxaa") then
		return render3d.pipelines.fxaa:GetFramebuffer():GetAttachment("color")
	end

	return post_source.GetRawSceneSourceTexture()
end

function post_source.GetPreUpscaleSceneTexture()
	return get_anti_aliased_scene_texture({name = "easu"})
end

function post_source.GetAntiAliasedSceneTexture()
	return get_anti_aliased_scene_texture({name = "effects_post"})
end

function post_source.GetBloomSceneTexture()
	if render3d.IsAntiAliasingEnabled("taa") then
		return render3d.pipelines.taa:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment("linear_color")
	end

	return post_source.GetAntiAliasedSceneTexture()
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

function post_source.GetSceneSourceTexture(self)
	if self.name == "blit_compute" or self.name == "blit_scene" then
		local debug_texture = post_source.GetDebugTexture()

		if debug_texture then return debug_texture end
	end

	if
		self.name ~= "taa" and
		self.name ~= "dlss" and
		self.name ~= "dof" and
		self.name ~= "motion_blur" and
		self.name ~= "screen_fields" and
		post_source.GetScreenFieldsTexture()
	then
		return post_source.GetScreenFieldsTexture()
	end

	if
		self.name ~= "taa" and
		self.name ~= "dlss" and
		self.name ~= "dof" and
		self.name ~= "motion_blur" and
		self.name ~= "mirage_shimmer" and
		post_source.IsMirageActive() and
		render3d.IsPassEnabled("mirage_shimmer")
	then
		return render3d.pipelines.mirage_shimmer:GetFramebuffer():GetAttachment("color")
	end

	if
		self.name ~= "taa" and
		self.name ~= "dlss" and
		self.name ~= "dof" and
		self.name ~= "motion_blur" and
		render3d.IsPassEnabled("motion_blur") and
		render3d.motion_blur_enabled:Get()
	then
		return render3d.pipelines.motion_blur:GetFramebuffer():GetAttachment("color")
	end

	if
		self.name ~= "taa" and
		self.name ~= "dlss" and
		self.name ~= "dof" and
		render3d.IsPassEnabled("dof") and
		render3d.dof_enabled:Get()
	then
		return render3d.pipelines.dof:GetFramebuffer():GetAttachment("color")
	end

	if self.name ~= "taa" and self.name ~= "dlss" and post_source.IsEffectLayerActive() then
		return render3d.pipelines.effects_post:GetFramebuffer():GetAttachment("color")
	end

	return get_anti_aliased_scene_texture(self)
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

function post_source.GetPreExposureFromExposureGLSL()
	return [[
		float pre_exposure_from_exposure(float exposure) {
			return exposure > 0.0 ? exposure / ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[ : 1.0;
		}
	]]
end

function post_source.GetPreExposureGLSL(block_name)
	return post_source.GetPreExposureFromExposureGLSL() .. [[
		float read_pre_exposure(int texture_index) {
			return texture_index == -1 ? 1.0 : pre_exposure_from_exposure(texture(TEXTURE(texture_index), vec2(0.5)).r);
		}

		float get_pre_exposure() {
			return read_pre_exposure(]] .. block_name .. [[.pre_exposure_tex);
		}

		float get_exposure() {
			return get_pre_exposure() * ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[;
		}

		float get_previous_pre_exposure() {
			return read_pre_exposure(]] .. block_name .. [[.prev_pre_exposure_tex);
		}
	]]
end

function post_source.GetCompressGLSL()
	return glsl_common.GetLuminanceGLSL() .. [[
		vec3 rgb_to_ycocg(vec3 c) {
			return vec3(
				0.25 * c.r + 0.5 * c.g + 0.25 * c.b,
				0.5 * c.r - 0.5 * c.b,
				-0.25 * c.r + 0.5 * c.g - 0.25 * c.b
			);
		}

		vec3 ycocg_to_rgb(vec3 c) {
			return vec3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
		}

		vec3 compress(vec3 c, float exposure) {
			c *= exposure;
			return rgb_to_ycocg(c / (1.0 + luminance(c)));
		}

		vec3 decompress(vec3 c, float exposure) {
			vec3 rgb = max(ycocg_to_rgb(c), vec3(0.0));
			return rgb / max(1.0 - luminance(rgb), 1e-6) / exposure;
		}
	]]
end

function post_source.WriteSceneSourceTexture(self, block, key)
	local texture = post_source.GetSceneSourceTexture(self)

	if not texture then
		block[key] = -1
		return
	end

	block[key] = self:GetTextureIndex(texture)
end

return post_source
