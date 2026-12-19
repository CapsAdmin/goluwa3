local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local bridge = import("goluwa/render3d/scene/bridge.lua")
local objects = import("goluwa/objects/objects.lua")
local materials = import("goluwa/render3d/scene/materials.lua")
local quality = import("goluwa/render3d/core/quality.lua")
local event = import("goluwa/event.lua")
local radiance = {}
pvars.StartGroup("Lighting", "ReSTIR GI", {store = false, prefix = "radiance_"})

local function recreate_framebuffers()
	local pipelines = render3d.pipelines

	if not pipelines or not pipelines.radiance_temporal then return end

	for _, name in ipairs{
		"radiance_pick",
		"radiance_rays",
		"radiance_trace",
		"radiance_hit_shade",
		"radiance_candidates",
		"radiance_specular_emitters",
		"radiance_specular_emitters_spatial",
		"radiance_temporal",
		"radiance_spatial",
		"radiance_accumulate",
		"radiance_filter_0",
		"radiance_filter",
	} do
		pipelines[name]:RecreateFramebuffers()
	end
end

event.AddListener("AntiAliasingModeChanged", "radiance_height", recreate_framebuffers)

event.AddListener("RenderQualityChanged", "radiance_height", function()
	if radiance.height:Get() == -1 then recreate_framebuffers() end
end)

radiance.height = pvars.Setup2{
	key = "radiance_height",
	default = -1,
	integer = true,
	help = "the most rows the gi reservoirs are kept, resampled and denoised at, whatever the window size: the gi runs at the render size divided by the smallest whole number that fits, so a gi pixel stands for a block of 1x1, 2x2, 3x3... screen pixels. -1 follows r_quality (high 720, medium 540, low 360). below full a gi pixel stands for one of the screen pixels under it and loses its history where those pixels are different surfaces (foliage). radiance_rays sets how many of them trace. with r_aa dlss_rr the gi runs at the render size",
	callback = function(value)
		assert(value == -1 or value > 0, "radiance_height must be -1 or more than 0")
		recreate_framebuffers()
	end,
}
radiance.reflection_roughness = pvars.Setup2{
	key = "radiance_reflection_roughness",
	default = 0.3,
	help = "below full gi resolution, surfaces smoother than this perceptual roughness trace their reflection per screen pixel and accumulate it along the reflected image, so glossy edges do not take the reflection of the surface next to them. 0 upsamples every reflection from the gi resolution",
}
radiance.specular_emitter_roughness = pvars.Setup2{
	key = "radiance_specular_emitter_roughness",
	default = 0.2,
	help = "perceptual roughness from which the specular rays leave emissive surfaces to emitter samples (the light tree, as the diffuse rays sample them), each weighed by the specular lobe. a ray finds a small emitter rarely, and a sample reaches it directly",
}
radiance.emitter_cutoff = pvars.Setup2{
	key = "radiance_emitter_cutoff",
	default = 64,
	help = "a diffuse ray draws emitter samples with the probability bound / (this x the light its pixel already has, direct and indirect), at most 1, and counts the ones it draws that much more, so the mean holds. the bound sums the top of the light tree and overstates emitters near their boxes many times, so useful values are well above 1: in daylight most pixels skip the light tree, at night they still draw it near lamps. 0 always draws them",
}
radiance.RAY_SHARES = {every = 1, half = 2, quarter = 4}
radiance.rays = pvars.Setup2{
	key = "radiance_rays",
	default = "half",
	enums = {"every", "half", "quarter"},
	help = "which gi pixels trace a new ray each frame: every one, half of them (a checkerboard) or one of each 2x2 (a different one every frame). the others keep their reservoir and take this frame's new samples from their neighbours, so every pixel has a history of its own surface at a fraction of the rays. blocks of 16x16 gi pixels that radiance_rays_smooth, radiance_rays_disocclusion or radiance_rays_edges pick trace every pixel. with r_aa dlss_rr every pixel traces",
}
radiance.rays_smooth = pvars.Setup2{
	key = "radiance_rays_smooth",
	default = 0.3,
	help = "below every ray, a block of gi pixels with a surface smoother than this perceptual roughness traces every pixel, so clear reflections get a ray per pixel each frame. 0 is off",
}
radiance.rays_disocclusion = pvars.Setup2{
	key = "radiance_rays_disocclusion",
	default = true,
	help = "below every ray, a block of gi pixels where one has no history (just disoccluded or off screen last frame) traces every pixel until it has a few frames",
}
radiance.rays_edges = pvars.Setup2{
	key = "radiance_rays_edges",
	default = 0.05,
	help = "below every ray, a block of gi pixels where more than this share of its 2x2 quads straddle surfaces (edges, foliage, thin things) traces every pixel. 0 is off",
}
radiance.temporal = pvars.Setup2{
	key = "radiance_temporal",
	default = true,
	help = "each pixel's reservoir keeps its sample from last frame and resamples it against this frame's, so a rare bright sample (sky through a small opening, a hidden emitter) lasts several frames instead of flashing as a firefly. a moving pixel keeps a shorter history so samples are not dragged into streaks. radiance_rays half and quarter need it: a pixel that did not trace has no sample of its own hemisphere without it and the shade comes out dark",
}
radiance.max_history = pvars.Setup2{
	key = "radiance_max_history",
	default = 8,
	integer = true,
	min = 1,
	max = 100,
	help = "the most frames of samples a reservoir stands for. more is less noise and a slower answer when the light changes",
}
radiance.permutation = pvars.Setup2{
	key = "radiance_permutation",
	default = false,
	help = "each frame every pixel takes its old reservoir from a neighbour (the same swap for the whole screen), so a lucky bright sample wanders instead of staying a blotch for its whole history. it brings fireflies back (a swapped sample is weighed at a receiver it was not found from) and the motion scaled history already keeps moving samples from streaking",
}
radiance.boiling_filter = pvars.Setup2{
	key = "radiance_boiling_filter",
	default = 40,
	min = 0,
	max = 100,
	help = "a reservoir whose light is more than this many times the mean of its 8x8 pixel group drops its history for this frame's sample. it darkens shade lit through small gaps, where the few reservoirs that found the gap are rightly far brighter than the rest. 0 is off",
}
radiance.guided = pvars.Setup2{
	key = "radiance_guided",
	default = 0.5,
	min = 0,
	max = 0.95,
	help = "share of the gi rays aimed instead of drawn by the cosine, weighted by the mix of all densities so it stays unbiased: at the bright sample last frame's reservoir of the pixel or a neighbour holds (sky through a small opening, a sunlit patch). such light is found that much more often instead of as rare bright samples that the reuse spreads into blotches",
}
radiance.spatial = pvars.Setup2{
	key = "radiance_spatial",
	default = true,
	help = "each pixel also resamples the reservoirs of pixels around it on the same surface, reconnecting their hit points to its own position. off under r_aa dlss_rr, where it flickers more for the same mean",
}
radiance.spatial_samples = pvars.Setup2{
	key = "radiance_spatial_samples",
	default = 2,
	integer = true,
	min = 1,
	max = 16,
	help = "neighbouring reservoirs each pixel resamples",
}
radiance.spatial_radius = pvars.Setup2{
	key = "radiance_spatial_radius",
	default = 32,
	min = 2,
	max = 64,
	help = "radius in gi pixels the neighbours are picked from",
}
radiance.visibility = pvars.Setup2{
	key = "radiance_visibility",
	default = true,
	help = "a neighbour's hit point is only taken after a ray from this pixel reaches it. off, light from behind nearby walls and corners leaks in and contact shadows fade",
}
radiance.temporal_search = pvars.Setup2{
	key = "radiance_temporal_search",
	default = true,
	help = "when none of the 4 texels last frame's position falls between holds this pixel's surface (thin things like fences and leaves under the jitter, edges that moved), the reservoir and the denoiser take their history from the texel around them that does instead of giving it up",
}
radiance.disocclusion_samples = pvars.Setup2{
	key = "radiance_disocclusion_samples",
	default = 8,
	integer = true,
	help = "neighbouring reservoirs a just disoccluded pixel resamples instead of radiance_spatial_samples. such a pixel has only its own fresh sample and the denoiser has nothing to average yet. a pixel that moves fast keeps a short history and stays at radiance_spatial_samples, or any camera turn would cost the pass several times over",
}
radiance.spatial_retries = pvars.Setup2{
	key = "radiance_spatial_retries",
	default = 3,
	integer = true,
	help = "times a spatial neighbour that lies on another surface or has no reservoir is drawn again, each time from half the radius. in foliage and beside thin geometry most neighbours are otherwise wasted",
}
radiance.specular_reuse = pvars.Setup2{
	key = "radiance_specular_reuse",
	default = true,
	help = "the reflection ray's hits are clamped against fireflies, and the light the clamp cuts off comes from the pixel's gi reservoir instead (its sample weighed by the specular lobe), which find small bright things (an emitter, a sunlit patch at low exposure) far more often than the ray. rough reflections of them keep their full brightness without the ray's speckle, and only that part follows a light change as slowly as the diffuse gi. off, the clamped light is dropped and those reflections read darker",
}
radiance.specular_tracking = pvars.Setup2{
	key = "radiance_specular_tracking",
	default = true,
	help = "a smooth surface's reflection history is read where last frame showed the reflected point (its image behind the surface at the hit distance), not where the surface was, so glossy reflections keep their history while the camera moves. off, it follows the surface and is cut by how far the view turns",
}
radiance.validation = pvars.Setup2{
	key = "radiance_validation",
	default = false,
	help = "every 4th frame a pixel traces again to the hit point its reservoir holds and drops the history if the hit is gone or its light changed more than 4x, which resets the denoiser around it. it darkens light seen through gaps (canopies): the retrace cannot start where the sample was found, and the samples it loses are the bright ones. off, a changed light is followed within radiance_max_history frames",
}
radiance.accumulation = pvars.Setup2{
	key = "radiance_accumulation",
	default = 16,
	integer = true,
	min = 1,
	max = 100000,
	help = "most frames the denoiser averages. with temporal and spatial reuse and the filter off and a still camera a very large number accumulates a reference",
}
radiance.edge_accumulation = pvars.Setup2{
	key = "radiance_edge_accumulation",
	default = 64,
	integer = true,
	help = "most frames the denoiser averages beside an edge or on a thin thing, where the spatial filter stops at the other surface and averages little. it goes from radiance_accumulation to this as more of the pixels around lie on other surfaces. lights that change still cut it",
}
radiance.sticky_pick = pvars.Setup2{
	key = "radiance_sticky_pick",
	default = true,
	help = "below full resolution a gi pixel whose usual screen pixel moved onto another surface under the taa jitter or motion (leaves, bars, thin edges) keeps a screen pixel of its block that still shows the surface it stood for, and never stands for the sky where its block shows a surface. where its face still changes (faces meeting at its point, bars a pixel apart) the denoiser keeps the other face's history for a few frames. without it those pixels restart their history and blink dark",
}
radiance.light_change = pvars.Setup2{
	key = "radiance_light_change",
	default = 0.25,
	min = 0,
	max = 10,
	help = "when the sun or moon changes in a frame by more than this (its relative change in illuminance plus how far its direction moved), the denoiser keeps only a few frames of history everywhere for a moment. exponential averaging otherwise takes as many history lengths to follow a drop as the drop has orders of magnitude (day to night is seconds). 0 is off",
}
radiance.filter = pvars.Setup2{
	key = "radiance_filter",
	default = true,
	help = "the denoiser's spatial filter: two passes of sparse taps turned per pixel and frame, stopped by plane and normal, and on settled pixels by a light difference beyond their noise (radiance_filter_luminance). the second pass reaches twice as far and stops at smaller plane and normal changes",
}
radiance.filter_radius = pvars.Setup2{
	key = "radiance_filter_radius",
	default = 16,
	help = "gi pixels the first filter pass reaches for a pixel with one frame of history, shrinking with the square root of its history length",
	callback = function(value)
		assert(value > 0, "radiance_filter_radius must be above 0")
	end,
}
radiance.ray_clamp = pvars.Setup2{
	key = "radiance_ray_clamp",
	default = 8,
	help = "most exposed light one gi ray brings into the reservoirs (1 is about display white): a rare very bright find (a distant small emitter, a glint) is cut down to it instead of standing out of its neighbours and being spread into a disc by the reuse and the filter. biased: it darkens light that arrives only in rare bright rays (small gaps, small emitters). 0 is off",
	callback = function(value)
		assert(value >= 0, "radiance_ray_clamp must be 0 or more")
	end,
}
radiance.filter_luminance = pvars.Setup2{
	key = "radiance_filter_luminance",
	default = 4,
	help = "how many standard deviations of its temporal noise a settled pixel's neighbour may differ by in light and still be blurred in. lower keeps the soft shadows of small things sharper and leaves more noise. pixels with under 4 frames of history blur by plane and normal only",
}
radiance.debug = pvars.Setup2{
	key = "radiance_debug",
	default = false,
	help = "shows the gi irradiance the lighting gets instead of the lit scene",
}
pvars.EndGroup()

do
	local LIGHT_CHANGE_FRAMES = 60
	local LIGHT_CHANGE_HISTORY = 4
	local LIGHT_JUMP = 0.5
	local jump_frame = -1
	local last_frame = -1
	local cap = math.huge
	local fast_until = -1
	local reference
	local last_sun

	function radiance.GetHistoryCap()
		local frame = system.GetFrameNumber()

		if frame == last_frame then return cap end

		last_frame = frame
		local lights = render3d.GetLights()
		local direction = directional_shadows.GetPrimarySunDirection(lights)
		local illuminance = directional_shadows.GetPrimarySunIlluminance(lights) * math.smoothstep(-0.08, 0.02, direction.y)
		local threshold = radiance.light_change:Get()
		-- measured from the last change it reacted to: a sun moved slowly changes too little in any one frame to
		-- count. once it stops, whatever it moved since counts too
		local moved = not reference
		local stopped = last_sun and
			last_sun.illuminance == illuminance and
			last_sun.direction == direction

		-- a change this large in one frame is a cut (the time of day was set, the sun switched off), not a sun that moves
		if
			last_sun and
			math.abs(illuminance - last_sun.illuminance) / math.max(illuminance, last_sun.illuminance, 1e-3) + (
					direction - last_sun.direction
				):GetLength() > LIGHT_JUMP
		then
			jump_frame = frame
		end

		last_sun = last_sun or {}
		last_sun.illuminance = illuminance
		last_sun.direction = direction:Copy()

		if reference and threshold > 0 then
			local change = math.abs(illuminance - reference.illuminance) / math.max(illuminance, reference.illuminance, 1e-3) + (
					direction - reference.direction
				):GetLength()

			if change > threshold or stopped and change > 0 then
				fast_until = frame + LIGHT_CHANGE_FRAMES
				moved = true
			end
		end

		if moved then
			reference = reference or {}
			reference.illuminance = illuminance
			reference.direction = direction:Copy()
		end

		cap = frame <= fast_until and LIGHT_CHANGE_HISTORY or math.huge
		return cap
	end

	-- the frame the sun or moon last changed by enough to count, for the caches: what they hold from before it is of another lighting
	function radiance.GetLightChangeFrame()
		radiance.GetHistoryCap()
		return fast_until - LIGHT_CHANGE_FRAMES
	end

	-- the frame of the last cut in the sun's light: nothing a cache holds from before it is worth showing
	function radiance.GetLightJumpFrame()
		radiance.GetHistoryCap()
		return jump_frame
	end
end

do
	local CHANGE_FRAMES = 60
	radiance.MAX_CHANGED_LIGHTS = 8
	local tracked = setmetatable({}, {__mode = "k"})
	local active = setmetatable({}, {__mode = "k"})
	local changed = {}
	local last_frame = -1
	local changed_visuals
	local seen_emitter_version, seen_object_version = -1, -1

	local function track(key, x, y, z, size, intensity, frame)
		local t = tracked[key]

		if not t then
			t = {path = {}}
			tracked[key] = t
		end

		if
			t.x and
			(
				math.abs(x - t.x) + math.abs(y - t.y) + math.abs(z - t.z) > 1e-3 or
				math.abs(intensity - t.intensity) > 0.02 * math.max(intensity, t.intensity)
			)
		then
			t.until_frame = frame + CHANGE_FRAMES
			t.changed_frame = frame
			t.path[#t.path + 1] = {frame = frame, x = t.x, y = t.y, z = t.z, intensity = t.intensity}
		end

		t.x, t.y, t.z, t.intensity = x, y, z, intensity

		while t.path[1] and t.path[1].frame < frame - CHANGE_FRAMES do
			table.remove(t.path, 1)
		end

		if not t.until_frame or t.until_frame < frame then
			active[key] = nil
			return
		end

		active[key] = true
		local lo_x, lo_y, lo_z, hi_x, hi_y, hi_z, strongest = x, y, z, x, y, z, intensity

		for _, p in ipairs(t.path) do
			lo_x, lo_y, lo_z = math.min(lo_x, p.x), math.min(lo_y, p.y), math.min(lo_z, p.z)
			hi_x, hi_y, hi_z = math.max(hi_x, p.x), math.max(hi_y, p.y), math.max(hi_z, p.z)
			strongest = math.max(strongest, p.intensity)
		end

		changed[#changed + 1] = {
			x = (lo_x + hi_x) * 0.5,
			y = (lo_y + hi_y) * 0.5,
			z = (lo_z + hi_z) * 0.5,
			radius = 0.5 * math.sqrt((hi_x - lo_x) ^ 2 + (hi_y - lo_y) ^ 2 + (hi_z - lo_z) ^ 2) + size,
			intensity = strongest,
			age = frame - t.changed_frame,
		}
	end

	local function by_intensity(a, b)
		return a.intensity > b.intensity
	end

	local function track_visual(visual, frame)
		local aabb = visual.Visible and visual:GetWorldAABB()

		if not aabb then return end

		local luminance = 0

		for _, item in ipairs(visual.scene_instances) do
			if item.material:GetEmitsLight() and not item.material:GetEmissiveLight() then
				local r, g, b = materials.GetEmissive(item.material)
				luminance = math.max(luminance, 0.2126 * r + 0.7152 * g + 0.0722 * b)
			end
		end

		if luminance == 0 then return end

		local sx, sy, sz = aabb.max_x - aabb.min_x, aabb.max_y - aabb.min_y, aabb.max_z - aabb.min_z
		track(
			visual,
			(aabb.min_x + aabb.max_x) * 0.5,
			(aabb.min_y + aabb.max_y) * 0.5,
			(aabb.min_z + aabb.max_z) * 0.5,
			0.5 * math.sqrt(sx * sx + sy * sy + sz * sz),
			luminance * render3d.EMISSIVE_REFERENCE_LUMINANCE * math.max(sx * sy, sy * sz, sx * sz),
			frame
		)
	end

	function radiance.GetChangedLights()
		local frame = system.GetFrameNumber()

		if frame == last_frame then return changed end

		last_frame = frame
		table.clear(changed)
		changed_visuals = changed_visuals or bridge.CreateVisualQueue()
		local emissive = bridge.GetEmissiveVisuals()

		if
			bridge.emitter_version ~= seen_emitter_version or
			objects.version_counter ~= seen_object_version
		then
			seen_emitter_version, seen_object_version = bridge.emitter_version, objects.version_counter

			for visual in pairs(emissive) do
				track_visual(visual, frame)
			end
		else
			for visual in pairs(changed_visuals) do
				if emissive[visual] then track_visual(visual, frame) end
			end

			for key in pairs(active) do
				if emissive[key] and not changed_visuals[key] then track_visual(key, frame) end
			end
		end

		table.clear(changed_visuals)
		table.sort(changed, by_intensity)

		for i = #changed, radiance.MAX_CHANGED_LIGHTS + 1, -1 do
			changed[i] = nil
		end

		return changed
	end
end

-- ray reconstruction wants independent noise in every pixel: every pixel traces and the gi runs at the render size
function radiance.GetRayShare()
	if render3d.GetAntiAliasingMode() == "dlss_rr" then return 1 end

	return radiance.RAY_SHARES[radiance.rays:Get()]
end

function radiance.GetHeightCap()
	local height = radiance.height:Get()
	return height == -1 and quality.Get().gi_height or height
end

function radiance.GetScale()
	if render3d.GetAntiAliasingMode() == "dlss_rr" then return 1 end

	return 1 / math.ceil(render3d.GetInternalRenderSize().y / radiance.GetHeightCap())
end

do
	local reset_frame = 0

	function radiance.ResetHistory()
		reset_frame = system.GetFrameNumber()
	end

	function radiance.GetResetFrame()
		return reset_frame
	end
end

-- until the air grid is built the gi rays read light through walls, and the screen keeps that light
event.AddListener("AirGridReady", "radiance", function()
	radiance.ResetHistory()
end)

function radiance.IsDebugGI()
	return radiance.debug:Get()
end

function radiance.GetOutputTexture(index)
	return render3d.pipelines.radiance_filter:GetFramebuffer(1):GetAttachment(index)
end

function radiance.GetSpecularTexture()
	return radiance.GetOutputTexture(3)
end

-- the reservoirs' flags of this frame: RESTIR_FLAG_LIGHT_CHANGED (64) marks a pixel that sees a light that changed in the last second
function radiance.GetFlagsTexture()
	return render3d.pipelines.radiance_temporal:GetFramebuffer(system.GetFrameNumber() % 2 + 1):GetAttachment(3)
end

function radiance.IsReflectionActive()
	return radiance.GetScale() < 1 and radiance.reflection_roughness:Get() > 0
end

function radiance.GetReflectionTexture()
	if not radiance.IsReflectionActive() then return nil end

	return render3d.pipelines.radiance_reflection_filter:GetFramebuffer(1):GetAttachment(1)
end

return radiance
