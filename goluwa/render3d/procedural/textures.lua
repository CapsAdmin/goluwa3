local ffi = require("ffi")
local assets = import("goluwa/assets.lua")
local Texture = import("goluwa/render/texture.lua")
local cutout_texture = import("goluwa/render/cutout_texture.lua")
local cutout_pixels = import("goluwa/render/cutout_pixels.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local codec = import("goluwa/codec.lua")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local source_version = import("goluwa/source_version.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local textures = {}
textures.kinds = {}
local COMMON = glsl_common.GetHashGLSL() .. [[
#define PI 3.14159265359
#define TAU 6.28318530718

struct Surface {
	vec3 albedo;
	float alpha;
	float height;
	float roughness;
	float transmission;
};

Surface surface(vec3 albedo, float alpha, float height, float roughness, float transmission) {
	Surface s;
	s.albedo = albedo;
	s.alpha = alpha;
	s.height = height;
	s.roughness = roughness;
	s.transmission = transmission;
	return s;
}

float hash1(ivec2 c) { return pcg_unorm(pcg3d(uvec3(uvec2(c), SEED)).x); }
vec2 hash2(ivec2 c) { return vec2(pcg3d(uvec3(uvec2(c), SEED)).xy >> 8u) * (1.0 / 16777216.0); }
float hash1(ivec3 c) { return pcg_unorm(pcg4d(uvec4(uvec3(c), SEED)).x); }
vec3 hash3(ivec3 c) { return vec3(pcg4d(uvec4(uvec3(c), SEED)).xyz >> 8u) * (1.0 / 16777216.0); }

float rand(int s, int n) { return pcg_unorm(pcg4d(uvec4(uint(s), uint(n), SEED, 40503u)).x); }

ivec2 wrap(ivec2 c, ivec2 period) { return ((c % period) + period) % period; }

vec2 grad2(ivec2 c) {
	float a = hash1(c) * TAU;
	return vec2(cos(a), sin(a));
}

float gnoise(vec2 p, ivec2 period) {
	vec2 i = floor(p);
	vec2 f = p - i;
	ivec2 c = ivec2(i);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = dot(grad2(wrap(c, period)), f);
	float b = dot(grad2(wrap(c + ivec2(1, 0), period)), f - vec2(1.0, 0.0));
	float d = dot(grad2(wrap(c + ivec2(0, 1), period)), f - vec2(0.0, 1.0));
	float e = dot(grad2(wrap(c + ivec2(1, 1), period)), f - vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(d, e, u.x), u.y) * 1.4142;
}

float gnoise(vec2 p) { return gnoise(p, ivec2(1 << 20)); }

float fbm(vec2 p, ivec2 period, int octaves) {
	float sum = 0.0;
	float amplitude = 0.5;
	float norm = 0.0;

	for (int i = 0; i < octaves; i++) {
		sum += gnoise(p + vec2(float(i * 17), float(i * 31)), period) * amplitude;
		norm += amplitude;
		p *= 2.0;
		period *= 2;
		amplitude *= 0.5;
	}

	return sum / norm;
}

float fbm(vec2 p, int octaves) { return fbm(p, ivec2(1 << 20), octaves); }

vec3 voronoi(vec2 p, ivec2 period, float jitter) {
	ivec2 c = ivec2(floor(p));
	vec2 f = p - vec2(c);
	float f1 = 8.0;
	float f2 = 8.0;
	float id = 0.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 o = ivec2(x, y);
			ivec2 cell = wrap(c + o, period);
			vec2 point = vec2(o) + 0.5 + (hash2(cell) - 0.5) * jitter;
			float d = length(point - f);

			if (d < f1) {
				f2 = f1;
				f1 = d;
				id = hash1(cell + ivec2(7, 13));
			} else if (d < f2) {
				f2 = d;
			}
		}
	}

	return vec3(f1, f2, id);
}

vec3 grad3(ivec3 c) {
	return normalize(hash3(c) * 2.0 - 1.0 + vec3(0.0001));
}

float gnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	ivec3 c = ivec3(i);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float n000 = dot(grad3(c), f);
	float n100 = dot(grad3(c + ivec3(1, 0, 0)), f - vec3(1, 0, 0));
	float n010 = dot(grad3(c + ivec3(0, 1, 0)), f - vec3(0, 1, 0));
	float n110 = dot(grad3(c + ivec3(1, 1, 0)), f - vec3(1, 1, 0));
	float n001 = dot(grad3(c + ivec3(0, 0, 1)), f - vec3(0, 0, 1));
	float n101 = dot(grad3(c + ivec3(1, 0, 1)), f - vec3(1, 0, 1));
	float n011 = dot(grad3(c + ivec3(0, 1, 1)), f - vec3(0, 1, 1));
	float n111 = dot(grad3(c + ivec3(1, 1, 1)), f - vec3(1, 1, 1));
	return mix(
		mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
		mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y),
		u.z
	) * 1.6;
}

float fbm3(vec3 p, int octaves) {
	float sum = 0.0;
	float amplitude = 0.5;
	float norm = 0.0;

	for (int i = 0; i < octaves; i++) {
		sum += gnoise3(p + vec3(float(i) * 17.3)) * amplitude;
		norm += amplitude;
		p *= 2.03;
		amplitude *= 0.5;
	}

	return sum / norm;
}

vec3 voronoi3(vec3 p) {
	ivec3 c = ivec3(floor(p));
	vec3 f = p - vec3(c);
	float f1 = 8.0;
	float f2 = 8.0;
	float id = 0.0;

	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec3 o = ivec3(x, y, z);
				vec3 point = vec3(o) + hash3(c + o);
				float d = length(point - f);

				if (d < f1) {
					f2 = f1;
					f1 = d;
					id = hash1(c + o + ivec3(11, 3, 5));
				} else if (d < f2) {
					f2 = d;
				}
			}
		}
	}

	return vec3(f1, f2, id);
}

vec2 segment(vec2 p, vec2 a, vec2 b) {
	vec2 ab = b - a;
	float t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-8), 0.0, 1.0);
	return vec2(length(p - a - ab * t), t);
}

vec2 bezier(vec2 a, vec2 b, vec2 c, float t) {
	return mix(mix(a, b, t), mix(b, c, t), t);
}

float coverage(float distance_in_pixels) {
	return clamp(distance_in_pixels + 0.5, 0.0, 1.0);
}

vec3 vary(vec3 color, float amount, float r) {
	return color * (1.0 + (r * 2.0 - 1.0) * amount);
}

struct Canvas {
	vec3 color;
	float alpha;
	float height;
	float roughness;
	float transmission;
};

Canvas canvas() {
	Canvas c;
	c.color = vec3(0.0);
	c.alpha = 0.0;
	c.height = 0.0;
	c.roughness = 0.0;
	c.transmission = 0.0;
	return c;
}

void paint(inout Canvas c, vec3 color, float cover, float height, float roughness, float transmission) {
	c.color = color * cover + c.color * (1.0 - cover);
	c.alpha = cover + c.alpha * (1.0 - cover);
	c.height = height * cover + c.height * (1.0 - cover);
	c.roughness = roughness * cover + c.roughness * (1.0 - cover);
	c.transmission = transmission * cover + c.transmission * (1.0 - cover);
}

Surface finish(Canvas c) {
	float a = max(c.alpha, 1e-4);
	return surface(c.color / a, c.alpha, c.height / a, c.roughness / a, c.transmission / a);
}
]]
local NORMAL = [[
#ifndef CUSTOM_NORMAL
vec3 surface_normal(vec2 uv) {
	vec2 e = 1.0 / SIZE;
	Surface s = surface_at(uv);
	Surface sx = surface_at(uv + vec2(e.x, 0.0));
	Surface sy = surface_at(uv + vec2(0.0, e.y));
	float hx = sx.alpha < 0.5 ? s.height : sx.height;
	float hy = sy.alpha < 0.5 ? s.height : sy.height;
	return normalize(vec3((s.height - hx) / e.x * BUMP, (s.height - hy) / e.y * BUMP, 1.0));
}
#endif
]]
local MAIN = {
	albedo = [[
vec4 shade(vec2 uv, vec3 dir) {
	Surface s = surface_at(uv);
	return vec4(max(s.albedo, vec3(0.0)), clamp(s.alpha, 0.0, 1.0));
}
]],
	normal = [[
vec4 shade(vec2 uv, vec3 dir) {
	return vec4(surface_normal(uv) * 0.5 + 0.5, 1.0);
}
]],
	-- green is how far each texel sits below its surroundings (grooves, joints, pits) at a fine and a broad radius, so
	-- grime and moss can settle into the relief at render time without the height map
	roughness = [[
vec4 shade(vec2 uv, vec3 dir) {
	Surface s = surface_at(uv);
	float cavity = 0.0;

	for (int ring = 0; ring < 2; ring++) {
		float radius = (ring == 0 ? 3.0 : 10.0) / SIZE.x;
		float around = 0.0;

		for (int i = 0; i < 4; i++) {
			float angle = float(i) * 1.5707963 + float(ring) * 0.7853982;
			around += surface_at(uv + vec2(cos(angle), sin(angle)) * radius).height;
		}

		cavity = max(cavity, (around / 4.0 - s.height) * BUMP / radius * 2.0);
	}

	return vec4(clamp(s.alpha > 0.0 ? s.roughness : ROUGHNESS, 0.0, 1.0), clamp(cavity, 0.0, 1.0), 0.0, 1.0);
}
]],
	height = [[
vec4 shade(vec2 uv, vec3 dir) {
	return vec4(vec3(clamp(surface_at(uv).height, 0.0, 1.0)), 1.0);
}
]],
	blend = [[
vec4 shade(vec2 uv, vec3 dir) {
	return vec4(blend_at(uv), 0.0, 1.0);
}
]],
	transmission = [[
vec4 shade(vec2 uv, vec3 dir) {
	return vec4(vec3(clamp(surface_at(uv).transmission, 0.0, 1.0)), 1.0);
}
]],
}
local KIND_SOURCES = {
	"goluwa/render3d/procedural/textures.lua",
	"goluwa/render3d/core/glsl_common.lua",
	"goluwa/render/cutout_texture.lua",
	"goluwa/render/cutout_pixels.lua",
	"goluwa/render/texture_compress.lua",
}

function textures.AddKind(name, kind)
	assert(kind.glsl and kind.defaults, name .. " needs glsl and defaults")
	kind.sources = {}

	for i, path in ipairs(KIND_SOURCES) do
		kind.sources[i] = path
	end

	kind.sources[#kind.sources + 1] = source_version.GetCaller(2)
	textures.kinds[name] = kind
end

local function srgb_to_linear(c)
	return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local BUILTIN_KEYS = {seed = true, width = true, height = true}

local function build_constants(kind_name, kind, config)
	local lines = {
		(
			"static const uint SEED = %uu;"
		):format(config.seed % 2147483648),
		(
			"static const vec2 SIZE = vec2(%d.0, %d.0);"
		):format(config.width, config.height),
	}
	local keys = {}

	for key in pairs(config) do
		if not BUILTIN_KEYS[key] then
			if kind.defaults[key] == nil then
				error(("unknown %s texture key %s"):format(kind_name, tostring(key)), 4)
			end

			keys[#keys + 1] = key
		end
	end

	table.sort(keys)

	for _, key in ipairs(keys) do
		local value = config[key]
		local name = key:upper()

		if key == "style" then
			lines[#lines + 1] = ("#define STYLE %d"):format(value)
		elseif type(value) == "table" then
			assert(#value == 3, kind_name .. "." .. key .. " is a color of 3 numbers")
			local r, g, b = value[1], value[2], value[3]

			if key:starts_with("color") then
				r, g, b = srgb_to_linear(r), srgb_to_linear(g), srgb_to_linear(b)
			end

			lines[#lines + 1] = ("static const vec3 %s = vec3(%.6f, %.6f, %.6f);"):format(name, r, g, b)
		elseif type(value) == "boolean" then
			lines[#lines + 1] = ("static const bool %s = %s;"):format(name, tostring(value))
		else
			lines[#lines + 1] = ("static const float %s = %.6f;"):format(name, value)
		end
	end

	return table.concat(lines, "\n") .. "\n"
end

function textures.Resolve(kind_name, config)
	local kind = assert(textures.kinds[kind_name], "unknown texture kind " .. tostring(kind_name))
	local out = {seed = 1, width = kind.width or 512, height = kind.height or 512}

	for key, value in pairs(kind.defaults) do
		out[key] = value
	end

	for key, value in pairs(config) do
		out[key] = value
	end

	return out, kind
end

do
	local function evaluate(condition, style)
		local expression = condition:gsub("STYLE", tostring(style)):gsub("||", " or "):gsub("&&", " and "):gsub("!=", "~=")
		return assert(loadstring("return " .. expression))()
	end

	local function is_style_condition(condition)
		return condition:find("STYLE", 1, true) and condition:find("^[%sSTYLE%d=!|&()]+$")
	end

	function textures.PruneStyle(glsl, style)
		local out, stack = {}, {}

		local function active()
			for i = 1, #stack do
				if not stack[i].active then return false end
			end

			return true
		end

		for line in (glsl .. "\n"):gmatch("(.-)\n") do
			local directive, rest = line:match("^%s*#(%a+)%s*(.-)%s*$")
			local top = stack[#stack]

			if directive == "if" and is_style_condition(rest) then
				local value = evaluate(rest, style)
				stack[#stack + 1] = {style = true, active = value, taken = value}
			elseif directive == "elif" and top and top.style then
				top.active = not top.taken and evaluate(rest, style)
				top.taken = top.taken or top.active
			elseif directive == "else" and top and top.style then
				top.active = not top.taken
				top.taken = true
			elseif directive == "endif" and top and top.style then
				stack[#stack] = nil
			else
				if directive == "endif" then stack[#stack] = nil end

				if active() then out[#out + 1] = line end

				if directive == "if" or directive == "ifdef" or directive == "ifndef" then
					stack[#stack + 1] = {style = false, active = true}
				end
			end
		end

		return table.concat(out, "\n")
	end
end

local function kind_source(kind, resolved)
	return resolved.style and textures.PruneStyle(kind.glsl, resolved.style) or kind.glsl
end

function textures.GetSource(kind_name, config)
	local resolved, kind = textures.Resolve(kind_name, config)
	return build_constants(kind_name, kind, resolved) .. COMMON .. kind_source(kind, resolved) .. NORMAL,
	resolved
end

do
	local REPEAT = {
		min_filter = "linear",
		mag_filter = "linear",
		mipmap_mode = "linear",
		wrap_s = "repeat",
		wrap_t = "repeat",
		anisotropy = 8,
	}
	local CLAMP = {
		min_filter = "linear",
		mag_filter = "linear",
		mipmap_mode = "linear",
		wrap_s = "clamp_to_edge",
		wrap_t = "clamp_to_edge",
		anisotropy = 8,
	}
	local CACHE_DIRECTORY = "storage/cache/procedural_textures/"
	local COMPRESSION = {
		albedo = {format = "bc7", kind = "srgb"},
		normal = {format = "bc5", kind = "normal"},
		roughness = {format = "bc5", kind = "linear"},
		transmission = {format = "bc7", kind = "linear"},
		blend = {format = "bc5", kind = "linear"},
		height = {format = "bc4", kind = "linear"},
		emissive = {format = "bc7", kind = "srgb"},
		metallic = {format = "bc5", kind = "linear"},
	}

	local function write_entry(directory, stem, path, data)
		assert(fs.create_directory_recursive(directory))

		for _, file in ipairs(fs.get_files(directory) or {}) do
			if file:sub(1, #stem + 1) == stem .. "_" then
				fs.remove_file(directory .. file)
			end
		end

		assert(fs.write_file(path, data))
	end

	local function entry_path(kind_name, kind, resolved, channel)
		local directory = CACHE_DIRECTORY .. kind_name .. "/"
		local stem = crypto.SHA1Hex(table.serialize_sorted(resolved) .. channel)
		return directory .. stem .. "_" .. source_version.Get(kind.sources) .. ".dds",
		directory,
		stem
	end

	local function draw_pixels(kind_name, kind, resolved, channel)
		local width, height = resolved.width, resolved.height
		local main = assert(MAIN[channel], "unknown texture channel " .. tostring(channel))
		local canvas = Texture.New{
			width = width,
			height = height,
			format = channel == "albedo" and "r8g8b8a8_srgb" or "r8g8b8a8_unorm",
			mip_map_levels = 1,
			sampler = CLAMP,
		}
		canvas:Shade(
			build_constants(kind_name, kind, resolved) .. COMMON .. kind_source(kind, resolved) .. NORMAL .. main
		)
		local downloaded = canvas:Download()
		canvas:Remove()
		local pixels = ffi.new("uint8_t[?]", width * height * 4)
		ffi.copy(pixels, downloaded.pixels, width * height * 4)
		return pixels
	end

	function textures.DrawPixels(kind_name, channel, config)
		local resolved, kind = textures.Resolve(kind_name, config)
		return draw_pixels(kind_name, kind, resolved, channel),
		resolved.width,
		resolved.height
	end

	local OUTLINE_VERTICES = 8
	local OUTLINE_PADDING = 4

	local function outline_path(kind_name, config)
		local resolved, kind = textures.Resolve(kind_name, config)
		assert(kind.cutout, kind_name .. " is not a cutout texture")
		local path, directory, stem = entry_path(kind_name, kind, resolved, "outline")
		return path:gsub("%.dds$", ".lua"), directory, stem, resolved, kind
	end

	function textures.GetOutlineVersion(kind_name, config)
		return (outline_path(kind_name, config))
	end

	function textures.GetOutline(kind_name, config)
		local path, directory, stem, resolved, kind = outline_path(kind_name, config)
		local data = fs.read_file(path)

		if data then return assert(codec.Decode("luadata", data)) end

		local outline = cutout_pixels.Outline(
			draw_pixels(kind_name, kind, resolved, "albedo"),
			resolved.width,
			resolved.height,
			resolved.width / (resolved.atlas or 1),
			OUTLINE_VERTICES,
			OUTLINE_PADDING
		)
		write_entry(directory, stem, path, codec.Encode("luadata", outline))
		return outline
	end

	function textures.BuildData(kind_name, channel, config)
		local resolved, kind = textures.Resolve(kind_name, config)
		assert(MAIN[channel], "unknown texture channel " .. tostring(channel))
		local width, height = resolved.width, resolved.height
		local cutout = kind.cutout and channel == "albedo"
		local compression = COMPRESSION[channel]
		local path, directory, stem = entry_path(kind_name, kind, resolved, channel)
		local data = fs.read_file(path)

		if not data then
			local pixels = draw_pixels(kind_name, kind, resolved, channel)

			if cutout then
				data = cutout_texture.Compress(pixels, width, height, {tile_width = width / (resolved.atlas or 1)})
			else
				data = texture_compress.Compress{
					pixels = pixels,
					width = width,
					height = height,
					format = compression.format,
					kind = compression.kind,
					wrap = kind.wrap,
				}
			end

			write_entry(directory, stem, path, data)
		end

		return data
	end

	-- textures drawn some other way than a kind's glsl (signs drawn with render2d): `draw()` returns {channel = rgba8
	-- pixels} and only runs when a channel of `key` is not cached for the current version of `sources`
	function textures.Cache(name, key, sources, channels, width, height, draw)
		local directory = CACHE_DIRECTORY .. name .. "/"
		local all_sources = {}

		for i, path in ipairs(KIND_SOURCES) do
			all_sources[i] = path
		end

		for _, path in ipairs(sources) do
			all_sources[#all_sources + 1] = path
		end

		local version = source_version.Get(all_sources)
		local out = {}
		local pixels

		for _, channel in ipairs(channels) do
			local stem = key .. "_" .. channel
			local path = directory .. stem .. "_" .. version .. ".dds"
			local srgb = COMPRESSION[channel].kind == "srgb"

			if fs.is_file(path) then
				out[channel] = Texture.New{path = path, srgb = srgb, sampler = CLAMP}
			else
				pixels = pixels or draw()
				local compression = COMPRESSION[channel]
				local data = texture_compress.Compress{
					pixels = assert(pixels[channel], "no " .. channel .. " pixels"),
					width = width,
					height = height,
					format = compression.format,
					kind = compression.kind,
					wrap = false,
				}
				write_entry(directory, stem, path, data)
				out[channel] = Texture.New{
					decoded = assert(codec.DecodeData("procedural.dds", data)),
					srgb = srgb,
					sampler = CLAMP,
				}
			end
		end

		return out
	end

	function textures.Build(kind_name, channel, config)
		local resolved, kind = textures.Resolve(kind_name, config)
		local path = entry_path(kind_name, kind, resolved, channel)
		local srgb, sampler = channel == "albedo", kind.wrap and REPEAT or CLAMP

		if fs.is_file(path) then
			return Texture.New{path = path, srgb = srgb, sampler = sampler}
		end

		return Texture.New{
			decoded = assert(codec.DecodeData("procedural.dds", textures.BuildData(kind_name, channel, config))),
			srgb = srgb,
			sampler = sampler,
		}
	end
end

function textures.Register(path, kind_name, channel, config)
	textures.Resolve(kind_name, config)

	assets.RegisterVirtualTexture(path, function(_, options)
		local request = options and options.config
		local merged = {}

		for key, value in pairs(config) do
			merged[key] = value
		end

		if request then
			for key, value in pairs(request) do
				if key ~= "srgb" then merged[key] = value end
			end
		end

		return textures.Build(kind_name, channel, merged)
	end)

	return path
end

return textures
