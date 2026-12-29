local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local codec = import("goluwa/codec.lua")
local tasks = import("goluwa/tasks.lua")
local Texture = import("goluwa/render/texture.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local vtex_c = import("lua/codecs/vtex_c.lua")
local texture_convert = {}
texture_convert.CacheDirectory = "storage/cache/source2_textures/"
-- 0 keeps the authored roughness, 1 is the roughness that matches the blur of alyx's prefiltered cubemaps
local ROUGHNESS_REMAP = 0.5
local EDITS = {
	normal = string.format(
		[[
		float4 edit(int2 position, int2 size, float4 texel) {
			float2 t = float2(texel.r + texel.g - 1.003922, texel.r - texel.g);
			float3 n = normalize(float3(t, 1.0 - abs(t.x) - abs(t.y)));
			n.y = -n.y;
			// alyx reflects prefiltered cubemaps whose mip at roughness r is as blurred as ggx at 1.43 r^2
			return float4(n.xy * 0.5 + 0.5, 0.0, lerp(texel.b, min(1.43 * texel.b * texel.b, 1.0), %.4f));
		}
	]],
		ROUGHNESS_REMAP
	),
	detail_normal = [[
		float4 edit(int2 position, int2 size, float4 texel) {
			float2 t = float2(texel.r + texel.g - 1.003922, texel.r - texel.g);
			float3 n = normalize(float3(t, 1.0 - abs(t.x) - abs(t.y)));
			n.y = -n.y;
			return float4(n.xy * 0.5 + 0.5, 0.0, 1.0);
		}
	]],
	tint_mask = [[
		float4 edit(int2 position, int2 size, float4 texel) {
			int2 mask_size = source_size(1);
			return float4(texel.rgb, fetch(1, position * mask_size / size).r);
		}
	]],
	-- the normals of hair in one texture and its roughness across and along the hairs in another: the one along them is what strands take
	hair = [[
		float4 edit(int2 position, int2 size, float4 texel) {
			float2 t = float2(texel.r + texel.g - 1.003922, texel.r - texel.g);
			float3 n = normalize(float3(t, 1.0 - abs(t.x) - abs(t.y)));
			return float4(n.x * 0.5 + 0.5, 0.5 - n.y * 0.5, 0.0, fetch(1, position * source_size(1) / size).g);
		}
	]],
	-- the shadow in the creases of skin (green), which the game takes from all diffuse light, less from red than from the rest
	skin = [[
		float4 edit(int2 position, int2 size, float4 texel) {
			float open = lerp(1.0, fetch(1, position * source_size(1) / size).g, %.4f);
			return float4(texel.rgb * pow(float3(open), float3(%.4f, %.4f, %.4f) / 2.2), 1.0);
		}
	]],
	-- the same for skin that is pressed together or stretched, whose shadow is a texture of one channel
	skin_wrinkled = [[
		float4 edit(int2 position, int2 size, float4 texel) {
			float open = lerp(1.0, fetch(1, position * source_size(1) / size).r, %.4f);
			return float4(texel.rgb * pow(float3(open), float3(%.4f, %.4f, %.4f) / 2.2), 1.0);
		}
	]],
	-- what is below the cornea of an eye: the normals and the roughness of the iris where it is, the slope of both is scaled
	eye = [[
		float3 decode(float4 texel, float strength) {
			float2 t = float2(texel.a + texel.g - 1.003922, texel.a - texel.g);
			float3 n = normalize(float3(t, 1.0 - abs(t.x) - abs(t.y)));
			return normalize(float3(n.x * strength, -n.y * strength, 1.0));
		}
		float4 edit(int2 position, int2 size, float4 texel) {
			float4 iris = fetch(1, position * source_size(1) / size);
			float mask = fetch(2, position * source_size(2) / size).r;
			float3 n = normalize(lerp(decode(texel, %.4f), decode(iris, %.4f), mask));
			return float4(n.xy * 0.5 + 0.5, 0.0, lerp(1.0, iris.r, mask));
		}
	]],
	channel = "float4 edit(int2 position, int2 size, float4 texel) { return texel; }",
	blend_mask = "float4 edit(int2 position, int2 size, float4 texel) { return float4(0.1, texel.r, 0.0, 0.0); }",
}
local CONFIGS = {
	normal = {format = "bc7", kind = "linear"},
	eye = {format = "bc7", kind = "linear"},
	hair = {format = "bc7", kind = "linear"},
	skin = {format = "bc7", kind = "srgb"},
	skin_wrinkled = {format = "bc7", kind = "srgb"},
	detail_normal = {format = "bc7", kind = "linear"},
	tint_mask = {format = "bc7", kind = "srgb"},
	blend_mask = {format = "bc7", kind = "linear"},
	alpha = {format = "bc4", kind = "linear", channel = 3, edit = "channel"},
	green = {format = "bc4", kind = "linear", channel = 1, edit = "channel"},
}
local MAX_PENDING = 24
local pending = {}
local pending_count = 0

-- numbers are what the edit has places for
local function get_edit(kind, numbers)
	local edit = EDITS[CONFIGS[kind].edit or kind]
	return numbers and edit:format(unpack(numbers)) or edit
end

local function get_cache_file(vtex_paths, kind, numbers)
	local edit = get_edit(kind, numbers)
	local name = vtex_paths[1]:gsub("[^%w]+", "_"):sub(-60)
	return texture_convert.CacheDirectory .. name .. "_" .. kind .. "_" .. crypto.CRC32(table.concat(vtex_paths, "|") .. kind .. edit) .. ".dds"
end

local function start_decode(vtex_path)
	local data = assert(vfs.Read(vtex_path))
	local entry = {job = thread_pool.Run(vtex_c.thread_job, data, #data)}
	pending[vtex_path] = entry
	pending_count = pending_count + 1
	return entry
end

local function take_decode(vtex_path)
	local entry = pending[vtex_path] or start_decode(vtex_path)
	pending[vtex_path] = nil
	pending_count = pending_count - 1
	-- Block, not tasks.Wait: a task wait lets whole frames render between the conversion's gpu submits
	entry.job:Block()
	assert(not entry.job.err, entry.job.err)
	return assert(codec.AttachBlob(entry.job.meta, entry.job.blob))
end

-- starts decoding the sources of a conversion on the worker threads so that convert finds them done
function texture_convert.Prefetch(vtex_paths, kind, numbers)
	if fs.exists(get_cache_file(vtex_paths, kind, numbers)) then return end

	for _, vtex_path in ipairs(vtex_paths) do
		if pending_count >= MAX_PENDING then return end

		if not pending[vtex_path] then start_decode(vtex_path) end
	end
end

local function convert(vtex_paths, kind, srgb, numbers)
	local config = CONFIGS[kind]
	local file = get_cache_file(vtex_paths, kind, numbers)

	if not fs.exists(file) then
		local sources, textures = {}, {}

		for i, vtex_path in ipairs(vtex_paths) do
			local info = take_decode(vtex_path)
			info.vulkan_format = info.vulkan_format:gsub("_srgb", "_unorm")
			textures[i] = Texture.New{decoded = info}
			sources[i] = {texture = textures[i]}
		end

		for _, texture in ipairs(textures) do
			while not texture:IsReady() do
				tasks.Wait()
			end
		end

		local dds = texture_compress.Recompress{
			sources = sources,
			edit = get_edit(kind, numbers),
			format = config.format,
			kind = config.kind,
			channel = config.channel,
		}

		for _, texture in ipairs(textures) do
			texture:Remove()
		end

		assert(fs.create_directory_recursive(texture_convert.CacheDirectory))
		assert(fs.write_file(file, dds))
	end

	return Texture.New{path = file, srgb = srgb or false, stream = true}
end

-- kind: "normal" (hemi octahedron rg and roughness in b to xy and roughness in a), "alpha" or
-- "green" (that channel as a single channel metalness texture), "blend_mask", "detail_normal"
function texture_convert.Get(vtex_path, kind)
	return convert({vtex_path}, kind)
end

-- the albedo with the tint mask in its alpha, which is what the engine's BlendTintByBaseAlpha reads
function texture_convert.GetTintedAlbedo(albedo_path, mask_path)
	return convert({albedo_path, mask_path}, "tint_mask", true)
end

-- the normals of hair with the roughness along it, of a F_ANISOTROPIC_GLOSS material
function texture_convert.GetHairNormal(paths)
	return convert(paths, "hair")
end

-- paths has the color and the masks, numbers how much of the shadow there is and the exponents of it for red, green and blue
function texture_convert.GetSkinAlbedo(paths, numbers)
	return convert(paths, "skin", true, numbers)
end

-- the same with a texture of one channel for the shadow
function texture_convert.GetWrinkledSkinAlbedo(paths, numbers)
	return convert(paths, "skin_wrinkled", true, numbers)
end

-- paths has those of the cornea and sclera, of the iris and the mask of that, strengths how far the slopes of the first two are scaled
function texture_convert.GetEyeNormal(paths, strengths)
	return convert(paths, "eye", false, strengths)
end

return texture_convert
