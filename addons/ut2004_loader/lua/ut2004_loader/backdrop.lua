local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local compose = import("lua/ut2004_loader/compose.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
-- the atmosphere of a sky zone (sky.IsAtmosphere and the zone's walls) as triangles around its SkyZoneInfo,
-- drawn into a cubemap on request (the ut2004_sky_atmosphere command)
local backdrop = {}
backdrop.CUBE_SIZE = 512
backdrop.TEXTURE_LOD = 1
local META = {}
META.__index = META
local MAX_TEXTURES = 24
local TEXELS_PER_TRIANGLE = 5
local DATA_WIDTH = TEXELS_PER_TRIANGLE * 256
local MODES = {masked = 1, translucent = 2, alpha_texture = 2, additive = 3, modulate = 4}
local Constants = ffi.typeof("struct { int32_t triangles; int32_t count; int32_t textures[$]; }", MAX_TEXTURES)
local DECLARATIONS = string.format(
	"struct BackdropConstants { int triangles; int count; int textures[%d]; }; [vk::push_constant] ConstantBuffer<BackdropConstants> backdrop;\n",
	MAX_TEXTURES
)
local CUBE_GLSL = string.format(
	[[
	float4 fetch_triangle(int index, int k) {
		int texel = index * %d + k;
		return fetch_texel(TEXTURE(backdrop.triangles), int2(texel %% %d, texel / %d), 0);
	}

	float4 sample_hit(int index, float2 bary) {
		float4 p0 = fetch_triangle(index, 0);
		float4 uv01 = fetch_triangle(index, 3);
		float4 uv2 = fetch_triangle(index, 4);
		float2 uv = uv01.xy * (1.0 - bary.x - bary.y) + uv01.zw * bary.x + uv2.xy * bary.y;
		return TEXTURE(backdrop.textures[int(p0.w)]).SampleLevel(uv, %.1f);
	}

	float4 shade(float2 _uv, float3 c) {
		// the cube is z up like the source skyboxes the atmosphere samples, unreal is the same with y mirrored
		float3 dir = normalize(float3(c.x, -c.y, c.z));
		// the nearest opaque hit and the nearest translucent ones in front of it
		float opaque_t = 1e30;
		int opaque_index = -1;
		float2 opaque_bary = float2(0.0);
		float hit_t[4] = float[4](1e30, 1e30, 1e30, 1e30);
		int hit_index[4] = int[4](-1, -1, -1, -1);
		float2 hit_bary[4];

		for (int i = 0; i < backdrop.count; i++) {
			float3 a = fetch_triangle(i, 0).xyz;
			float3 e1 = fetch_triangle(i, 1).xyz - a;
			float3 e2 = fetch_triangle(i, 2).xyz - a;
			float3 p = cross(dir, e2);
			float det = dot(e1, p);

			if (abs(det) < 1e-9) continue;

			float inv = 1.0 / det;
			float3 s = -a;
			float u = dot(s, p) * inv;

			if (u < 0.0 || u > 1.0) continue;

			float3 q = cross(s, e1);
			float v = dot(dir, q) * inv;

			if (v < 0.0 || u + v > 1.0) continue;

			float t = dot(e2, q) * inv;

			if (t <= 0.0 || t >= opaque_t) continue;

			int mode = int(fetch_triangle(i, 1).w);

			if (mode == 1 && sample_hit(i, float2(u, v)).a < fetch_triangle(i, 2).w) continue;

			if (mode <= 1) {
				opaque_t = t;
				opaque_index = i;
				opaque_bary = float2(u, v);
				continue;
			}

			if (t >= hit_t[3]) continue;

			int slot = 3;

			while (slot > 0 && hit_t[slot - 1] > t) {
				hit_t[slot] = hit_t[slot - 1];
				hit_index[slot] = hit_index[slot - 1];
				hit_bary[slot] = hit_bary[slot - 1];
				slot--;
			}

			hit_t[slot] = t;
			hit_index[slot] = i;
			hit_bary[slot] = float2(u, v);
		}

		float3 color = opaque_index >= 0 ? sample_hit(opaque_index, opaque_bary).rgb : float3(0.0);

		for (int k = 3; k >= 0; k--) {
			if (hit_index[k] < 0 || hit_t[k] >= opaque_t) continue;

			float4 texel = sample_hit(hit_index[k], hit_bary[k]);
			int mode = int(fetch_triangle(hit_index[k], 1).w);

			if (mode == 2) {
				color = lerp(color, texel.rgb, texel.a);
			} else if (mode == 3) {
				color += texel.rgb;
			} else {
				color *= texel.rgb;
			}
		}

		return float4(color, 1.0);
	}
]],
	TEXELS_PER_TRIANGLE,
	DATA_WIDTH,
	DATA_WIDTH,
	backdrop.TEXTURE_LOD
)
local NEAREST = {
	min_filter = "nearest",
	mag_filter = "nearest",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}
local CUBE_SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
}
local ALPHA_FORMATS = {
	[ut_texture.FORMATS.RGBA8] = true,
	[ut_texture.FORMATS.DXT3] = true,
	[ut_texture.FORMATS.DXT5] = true,
}

-- sky layers (fog rings, horizon bands) often fade out by their texture's alpha without saying they blend
local function get_mode(desc)
	if MODES[desc.blending] then return MODES[desc.blending] end

	local props = desc.texture.pkg:ReadExport(desc.texture.export)
	return ALPHA_FORMATS[props.Format] and MODES.translucent or 0
end

function backdrop.New(placement)
	return setmetatable({placement = placement, triangles = {}}, META)
end

function META:AddTriangle(desc, a, b, c)
	if not desc or not desc.node then return end

	self.triangles[#self.triangles + 1] = {desc = desc, a, b, c}
end

-- a polygon from model.BuildSubmeshes's backdrop list, positions already relative to the sky camera
function META:AddPolygon(desc, polygon)
	local p, uv = polygon.positions, polygon.uvs

	local function vertex(k)
		return {p[k * 3 + 1], p[k * 3 + 2], p[k * 3 + 3], uv[k * 2 + 1], uv[k * 2 + 2]}
	end

	for k = 1, polygon.count - 2 do
		self:AddTriangle(desc, vertex(0), vertex(k), vertex(k + 1))
	end
end

-- the triangles of a static mesh section, through the actor's units.ActorTransform matrix
function META:AddMeshSection(desc, mesh, triangles, matrix)
	local src, uvs, o = mesh.vertices, mesh.uvs, self.placement.origin

	local function vertex(index)
		local x, y, z = src[index * 6], src[index * 6 + 1], src[index * 6 + 2]
		return {
			x * matrix[1][1] + y * matrix[2][1] + z * matrix[3][1] + matrix[4][1] - o[1],
			x * matrix[1][2] + y * matrix[2][2] + z * matrix[3][2] + matrix[4][2] - o[2],
			x * matrix[1][3] + y * matrix[2][3] + z * matrix[3][3] + matrix[4][3] - o[3],
			uvs and
			uvs[index * 2] or
			0,
			uvs and
			uvs[index * 2 + 1] or
			0,
		}
	end

	for i = 1, #triangles - 2, 3 do
		self:AddTriangle(desc, vertex(triangles[i]), vertex(triangles[i + 1]), vertex(triangles[i + 2]))
	end
end

function META:GetTriangleCount()
	return #self.triangles
end

-- the backdrop seen from its SkyZoneInfo as a z up cubemap, in the linear colours of its textures
function META:BuildCube(size)
	size = size or backdrop.CUBE_SIZE
	local count = #self.triangles
	assert(count > 0, "the sky zone has no painted sky")
	local textures, slots = {}, {}
	local rows = math.ceil(count * TEXELS_PER_TRIANGLE / DATA_WIDTH)
	local data = ffi.new("float[?]", DATA_WIDTH * rows * 4)

	for i, triangle in ipairs(self.triangles) do
		local desc = triangle.desc

		if slots[desc] == nil then
			assert(
				#textures < MAX_TEXTURES,
				"more than " .. MAX_TEXTURES .. " materials in the painted sky"
			)
			textures[#textures + 1] = compose.Outputs(desc, true).albedo or
				ut_texture.Load(desc.texture.pkg, desc.texture.export, true)
			slots[desc] = #textures - 1
		end

		local o = (i - 1) * TEXELS_PER_TRIANGLE * 4
		local a, b, c = triangle[1], triangle[2], triangle[3]
		data[o + 0], data[o + 1], data[o + 2], data[o + 3] = a[1], a[2], a[3], slots[desc]
		data[o + 4], data[o + 5], data[o + 6], data[o + 7] = b[1], b[2], b[3], get_mode(desc)
		data[o + 8], data[o + 9], data[o + 10], data[o + 11] = c[1], c[2], c[3], desc.alpha_cutoff or 0.5
		data[o + 12], data[o + 13], data[o + 14], data[o + 15] = a[4], a[5], b[4], b[5]
		data[o + 16], data[o + 17] = c[4], c[5]
	end

	local triangle_texture = Texture.New{
		width = DATA_WIDTH,
		height = rows,
		format = "r32g32b32a32_sfloat",
		buffer = data,
		mip_map_levels = 1,
		sampler = NEAREST,
	}
	local cube = Texture.New{
		width = size,
		height = size,
		format = "r16g16b16a16_sfloat",
		mip_map_levels = "auto",
		image = {
			array_layers = 6,
			flags = {"cube_compatible"},
			usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
		},
		view = {view_type = "cube", layer_count = 6},
		sampler = CUBE_SAMPLER,
	}
	local all = {triangle_texture, unpack(textures)}
	local constants = Constants()
	cube:Shade(
		CUBE_GLSL,
		{
			name = "ut2004_backdrop",
			textures = all,
			custom_declarations = DECLARATIONS,
			push_constants = {
				size = ffi.sizeof(Constants),
				get_data = function(pipeline)
					constants.triangles = pipeline:GetTextureIndex(triangle_texture)
					constants.count = count

					for i, texture in ipairs(textures) do
						constants.textures[i - 1] = pipeline:GetTextureIndex(texture)
					end

					return constants
				end,
			},
		}
	)
	triangle_texture:Remove()
	return cube
end

return backdrop
