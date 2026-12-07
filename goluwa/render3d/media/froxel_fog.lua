local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local quality = import("goluwa/render3d/core/quality.lua")
local pvars = import("goluwa/cli/pvars.lua")
local froxel_fog = {}
pvars.StartGroup("Environment", "Fog", {store = false, prefix = "fog_"})
froxel_fog.tile = pvars.Setup2{
	key = "fog_froxel_tile",
	default = 0,
	help = "render pixels per froxel column, 0 takes the quality preset (froxel_tile) and keeps the grid within 480x270",
	callback = function(value)
		assert(value >= 0, "fog_froxel_tile must not be negative")
	end,
}
froxel_fog.slices = pvars.Setup2{
	key = "fog_froxel_slices",
	default = 96,
	integer = true,
	help = "depth slices of the froxel grid. built into the shaders, so it is read when the passes are made: set it with GOLUWA_PVARS",
	callback = function(value)
		assert(value > 0, "fog_froxel_slices must be more than 0")
	end,
}
froxel_fog.history = pvars.Setup2{
	key = "fog_froxel_history",
	default = 0.97,
	help = "how much of last frame's froxel light each froxel keeps at 60 fps, clamped to its neighbours: every froxel is lit at a random point inside it each frame, and with a short history the fog boils where its light changes inside one froxel",
	callback = function(value)
		assert(value >= 0 and value < 1, "fog_froxel_history must be at least 0 and less than 1")
	end,
}
froxel_fog.droplet_spread = pvars.Setup2{
	key = "fog_droplet_spread",
	default = true,
	help = "the light of surfaces seen through fog that the droplets' narrow forward peak turned on the way reaches the camera from around where it left, a disc that widens with the fog's optical depth: distant lights and signs blur into glows instead of staying sharp. it reshapes the light that gets through, the total stays the transmittance",
}
pvars.EndGroup()
froxel_fog.MAX_WIDTH = 480
froxel_fog.MAX_HEIGHT = 270
froxel_fog.SLICES = froxel_fog.slices:Get()
froxel_fog.FAR = 100000
-- rows below level 0's height the halo pyramid's levels past the first need: the ceiled heights sum to a little more than it
froxel_fog.HALO_PYRAMID_MARGIN = 16
froxel_fog.DEPTH_KNEE = 2
local froxels = {width = 0, height = 0, current = 1, generation = 0}
froxel_fog.froxels = froxels

function froxel_fog.EnsureResources()
	local size = render.GetRenderImageSize()
	local tile = froxel_fog.tile:Get()

	if tile == 0 then
		tile = math.max(quality.Get().froxel_tile, size.x / froxel_fog.MAX_WIDTH, size.y / froxel_fog.MAX_HEIGHT)
	end

	local width = math.ceil(size.x / tile)
	local height = math.ceil(size.y / tile)

	if froxels.width == width and froxels.height == height then return froxels end

	for _, key in ipairs{"raw", "scatter1", "scatter2"} do
		if froxels[key] then froxels[key]:Remove() end

		local depth = key == "raw" and 2 * froxel_fog.SLICES or froxel_fog.SLICES
		froxels[key] = Texture.New{
			width = width,
			height = height,
			format = "r16g16b16a16_sfloat",
			image = {
				image_type = "3d",
				depth = depth,
				usage = {"storage", "sampled"},
			},
			view = {view_type = "3d"},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
				wrap_r = "clamp_to_edge",
			},
		}
		froxels[key]:SetDebugName("render3d froxels " .. key)
		froxels[key .. "_sampler"] = render.CreateSampler(froxels[key]:GetSamplerConfig())
	end

	-- the halo: forward scattered light from the froxel lights per froxel column, and a pyramid of box averages of it laid out like a mip chain (level 1 right of level 0, each further level below the last)
	for _, info in ipairs{
		{"halo", width, height},
		{"halo_resolved", width, height},
		{
			"halo_pyramid",
			width + math.ceil(width / 2),
			height + froxel_fog.HALO_PYRAMID_MARGIN,
		},
		{"droplet", width, height},
		{"droplet_resolved", width, height},
		{
			"droplet_pyramid",
			width + math.ceil(width / 2),
			height + froxel_fog.HALO_PYRAMID_MARGIN,
		},
	} do
		if froxels[info[1]] then froxels[info[1]]:Remove() end

		froxels[info[1]] = Texture.New{
			width = info[2],
			height = info[3],
			format = "r16g16b16a16_sfloat",
			image = {usage = {"storage", "sampled"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		froxels[info[1]]:SetDebugName("render3d froxels " .. info[1])
	end

	if froxels.scatter_distance then froxels.scatter_distance:Remove() end

	froxels.scatter_distance = Texture.New{
		width = width,
		height = height,
		format = "r16_sfloat",
		image = {usage = {"storage", "sampled"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	froxels.scatter_distance:SetDebugName("render3d froxels scatter_distance")

	if froxels.depth then froxels.depth:Remove() end

	froxels.depth = Texture.New{
		width = width,
		height = height,
		format = "r32_sfloat",
		image = {usage = {"storage", "sampled"}},
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	froxels.depth:SetDebugName("render3d froxels depth")
	froxels.depth_sampler = render.CreateSampler(froxels.depth:GetSamplerConfig())

	if froxels.gi_direct then froxels.gi_direct:Remove() end

	froxels.gi_direct = Texture.New{
		width = width,
		height = height,
		format = "b10g11r11_ufloat_pack32",
		image = {
			image_type = "3d",
			depth = froxel_fog.SLICES,
			usage = {"storage", "sampled"},
		},
		view = {view_type = "3d"},
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
			wrap_r = "clamp_to_edge",
		},
	}
	froxels.gi_direct:SetDebugName("render3d froxels gi_direct")
	froxels.gi_direct_sampler = render.CreateSampler(froxels.gi_direct:GetSamplerConfig())

	for _, key in ipairs{"gi", "gi_emitter", "gi_local", "gi_sun_tint"} do
		if froxels[key] then froxels[key]:Remove() end

		froxels[key] = Texture.New{
			width = math.ceil(width / 2),
			height = math.ceil(height / 2),
			format = "r16g16b16a16_sfloat",
			image = {
				image_type = "3d",
				depth = froxel_fog.SLICES,
				usage = {"storage", "sampled"},
			},
			view = {view_type = "3d"},
			sampler = {
				min_filter = "nearest",
				mag_filter = "nearest",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
				wrap_r = "clamp_to_edge",
			},
		}
		froxels[key]:SetDebugName("render3d froxels " .. key)
		froxels[key .. "_sampler"] = render.CreateSampler(froxels[key]:GetSamplerConfig())
	end

	froxels.integrated = froxels.raw
	froxels.integrated_sampler = froxels.raw_sampler
	froxels.width = width
	froxels.height = height
	froxels.history_valid = false
	froxels.generation = froxels.generation + 1
	return froxels
end

function froxel_fog.GetScatterTexture(index)
	local key = "scatter" .. index
	return froxels[key], froxels[key .. "_sampler"]
end

function froxel_fog.GetVolumeDescriptor()
	froxel_fog.EnsureResources()
	return {froxels.integrated:GetView(), froxels.integrated_sampler}
end

function froxel_fog.BindVolume(pipeline, frame)
	froxel_fog.EnsureResources()

	if not pipeline.pipeline.descriptor_sets[frame] then frame = 1 end

	pipeline.froxel_generations = pipeline.froxel_generations or {}

	if pipeline.froxel_generations[frame] == froxels.generation then return end

	pipeline.froxel_generations[frame] = froxels.generation
	pipeline:UpdateDescriptorSet("combined_image_sampler", frame, 0, 2, froxels.integrated)
end

function froxel_fog.GetSliceGLSL(block)
	return (
		(
			[[
	const float FROXEL_SLICES = %d.0;
	const float FROXEL_FAR = %.1f;
	#define FROXEL_DEPTH_KNEE (%.1f * @@BLOCK@@.view_scale)

	float froxel_slice_depth(float s) {
		return FROXEL_DEPTH_KNEE * (pow(1.0 + FROXEL_FAR / FROXEL_DEPTH_KNEE, s / FROXEL_SLICES) - 1.0);
	}

	float froxel_slice_coord(float depth) {
		return FROXEL_SLICES * log(1.0 + depth / FROXEL_DEPTH_KNEE) / log(1.0 + FROXEL_FAR / FROXEL_DEPTH_KNEE);
	}

	float froxel_surface_limit(float surface_depth) {
		float s = froxel_slice_coord(surface_depth);
		return max(surface_depth - max(0.5 * (froxel_slice_depth(s + 1.0) - froxel_slice_depth(s)) , 0.05 * @@BLOCK@@.view_scale), 0.0);
	}
]]
		):format(froxel_fog.SLICES, froxel_fog.FAR, froxel_fog.DEPTH_KNEE):gsub("@@BLOCK@@", block)
	)
end

function froxel_fog.GetViewDirGLSL(block)
	return [[

		vec3 get_view_dir(vec2 uv) {
			vec4 p = ]] .. block .. [[.inv_projection * vec4(uv * 2.0 - 1.0, 0.0, 1.0);
			return p.xyz / -p.z;
		}
	]]
end

function froxel_fog.GetPointGLSL(block)
	return screen_reconstruct.GetViewDepthGLSL(block) .. [[

		float froxel_point(ivec3 id, vec2 uv, float depth, out bool covered) {
			float surface_depth = texelFetch(tile_depth, id.xy, 0).r;
			float air_distance = ]] .. block .. [[.water_distance_tex != -1 ? textureLod(TEXTURE(]] .. block .. [[.water_distance_tex), uv, 0.0).b : -1.0;

			if (air_distance >= 0.0) surface_depth = min(surface_depth, air_distance / length(get_view_dir(uv)));

			covered = froxel_slice_depth(float(id.z) - 2.0) > surface_depth * 1.1;
			return min(depth, froxel_surface_limit(surface_depth));
		}
	]]
end

function froxel_fog.GetGLSL(block)
	return [[

		void froxel_sample(vec2 uv, float s, out vec4 front, out vec4 back) {
			float z = clamp(s - 0.5, 0.5, FROXEL_SLICES - 0.5);
			float front_z = z / (2.0 * FROXEL_SLICES);
			float back_z = (FROXEL_SLICES + z) / (2.0 * FROXEL_SLICES);
			vec2 size = vec2(textureSize(froxel_volume, 0).xy);
			vec2 p = uv * size - 0.5;
			vec2 base = floor(p);
			vec2 f = p - base;
			front = vec4(0.0);
			back = vec4(0.0);
			float total = 0.0;

			for (int i = 0; i < 4; i++) {
				vec2 corner = vec2(i & 1, i >> 1);
				vec2 column = (clamp(base + corner, vec2(0.0), size - 1.0) + 0.5) / size;
				vec4 f_sample = textureLod(froxel_volume, vec3(column, front_z), 0.0);
				vec2 w2 = mix(1.0 - f, f, corner);
				float weight = w2.x * w2.y * f_sample.a;
				front += f_sample * weight;
				back += textureLod(froxel_volume, vec3(column, back_z), 0.0) * weight;
				total += weight;
			}

			if (total > 1e-3) {
				front /= total;
				back /= total;
			} else {
				front = textureLod(froxel_volume, vec3(uv, front_z), 0.0);
				back = textureLod(froxel_volume, vec3(uv, back_z), 0.0);
			}
		}

		vec3 get_volumetric_fog(vec2 uv, float hit_distance, out vec3 transmittance) {
			vec3 view_dir = get_view_dir(uv);
			float ray_scale = length(view_dir);
			float s = froxel_slice_coord(hit_distance < 0.0 ? FROXEL_FAR : min(hit_distance / ray_scale, FROXEL_FAR));
			float near = clamp(s, 0.0, 1.0);
			vec4 front, back;
			froxel_sample(uv, s, front, back);
			transmittance = mix(vec3(1.0), back.rgb, near);
			return front.rgb * near;
		}

		float get_fog_layer_transmittance(vec2 uv, float hit_distance) {
			float ray_scale = length(get_view_dir(uv));
			float s = froxel_slice_coord(hit_distance < 0.0 ? FROXEL_FAR : min(hit_distance / ray_scale, FROXEL_FAR));
			vec4 front, back;
			froxel_sample(uv, s, front, back);
			return mix(1.0, back.a, clamp(s, 0.0, 1.0));
		}
	]]
end

-- a cubic B-spline read of a rectangle inside an atlas, in four bilinear taps: bilinear alone shows a coarse texture's texels as squares. p is in the rectangle's texels
froxel_fog.BSPLINE_GLSL = [[
	vec4 texture_bspline(int tex, vec2 p, vec2 origin, vec2 rect_size, vec2 atlas_size) {
		p -= 0.5;
		vec2 base = floor(p);
		vec2 f = p - base;
		vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
		vec2 w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
		vec2 w3 = f * f * f / 6.0;
		vec2 w2 = 1.0 - w0 - w1 - w3;
		vec2 s0 = w0 + w1;
		vec2 s1 = w2 + w3;
		vec2 t0 = origin + clamp(base - 0.5 + w1 / s0, vec2(0.5), rect_size - 0.5);
		vec2 t1 = origin + clamp(base + 1.5 + w3 / s1, vec2(0.5), rect_size - 0.5);
		return textureLod(TEXTURE(tex), vec2(t0.x, t0.y) / atlas_size, 0.0) * s0.x * s0.y + textureLod(TEXTURE(tex), vec2(t1.x, t0.y) / atlas_size, 0.0) * s1.x * s0.y + textureLod(TEXTURE(tex), vec2(t0.x, t1.y) / atlas_size, 0.0) * s0.x * s1.y + textureLod(TEXTURE(tex), vec2(t1.x, t1.y) / atlas_size, 0.0) * s1.x * s1.y;
	}
]]
froxel_fog.halo_block = {{"halo_tex", "int"}, {"droplet_tex", "int"}, {"halo_size", "vec2"}}

function froxel_fog.WriteHaloBlock(self, block, halo_shown, droplet_shown)
	block.halo_tex = halo_shown and self:GetTextureIndex(froxels.halo_resolved) or -1
	block.droplet_tex = droplet_shown and self:GetTextureIndex(froxels.droplet_resolved) or -1
	block.halo_size[0] = froxels.width
	block.halo_size[1] = froxels.height
end

-- the light the fog scattered forward around bright things on its way to the camera (the froxel lights' halo), and the light of the surfaces behind that the droplets' narrow forward peak spread around them, resolved per screen position
function froxel_fog.GetHaloGLSL(block)
	return froxel_fog.BSPLINE_GLSL .. (
			[[
		vec3 froxel_halo(vec2 uv) {
			if (@@BLOCK@@.halo_tex < 0) return vec3(0.0);

			return texture_bspline(@@BLOCK@@.halo_tex, uv * @@BLOCK@@.halo_size, vec2(0.0), @@BLOCK@@.halo_size, @@BLOCK@@.halo_size).rgb;
		}

		vec3 froxel_droplet(vec2 uv) {
			if (@@BLOCK@@.droplet_tex < 0) return vec3(0.0);

			return texture_bspline(@@BLOCK@@.droplet_tex, uv * @@BLOCK@@.halo_size, vec2(0.0), @@BLOCK@@.halo_size, @@BLOCK@@.halo_size).rgb;
		}
	]]
		):gsub("@@BLOCK@@", block)
end

return froxel_fog
