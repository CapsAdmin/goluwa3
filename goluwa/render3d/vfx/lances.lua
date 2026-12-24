local ffi = require("ffi")
local event = import("goluwa/event.lua")
local list = import("goluwa/list.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local exposure_compensation = import("goluwa/render3d/translucent/exposure_compensation.lua")
-- a shaft that something pours through along a curve: a strip that faces the camera and is worked out in metres along and
-- across it, so what flows in it is as fine on a long one as on a short one
local lances = {}
lances.name = "lances"
lances.MAX = 24
lances.POINTS = 48
lances.DEFAULTS = {
	Color = {0.5, 0.8, 1},
	-- where it is thin and torn
	EndColor = {0.2, 0.4, 1},
	Brightness = 1,
	-- half the width of the core in metres
	Core = 0.035,
	-- metres a second it pours
	Speed = 16,
	-- threads that wind around it, how many times in a metre (radians), how fast they turn and how far out they are, in cores
	Strands = 3,
	Twist = 5,
	Spin = 9,
	Orbit = 2,
	-- the torn sleeve around the core: how much of it, how fine
	Sheath = 0.6,
	Grain = 1,
	-- metres it is thrown aside by
	Rough = 0.012,
	-- 1 swallows light instead, with only its edges lit
	Dark = 0,
	-- metres: above 0 in square blocks this large
	Blocks = 0,
	-- corners instead of a smooth curve through its points
	Sharp = false,
}
local POINTS = lances.POINTS
local float_array = ffi.typeof("float[?]")
local get_time = system.GetElapsedTime
local active = {}
local META = {}
META.__index = META

-- set all of its points and alpha every frame, and Release it
function lances.Acquire(config)
	if #active >= lances.MAX then return end

	local object = setmetatable(
		{
			config = table.merge(table.shallow_copy(lances.DEFAULTS), config),
			-- x, y, z and how far along it that is
			points = float_array(POINTS * 4),
			alpha = 0,
			start = get_time() - math.random() * 50,
		},
		META
	)
	active[#active + 1] = object
	return object
end

-- index from 0 to POINTS - 1. The first one is at start metres of what flows through it
function META:SetPoint(index, x, y, z, start)
	local points, k = self.points, index * 4
	points[k], points[k + 1], points[k + 2] = x, y, z

	if index == 0 then
		points[3] = start or 0
	else
		local dx, dy, dz = x - points[k - 4], y - points[k - 3], z - points[k - 2]
		points[k + 3] = points[k - 1] + math.sqrt(dx * dx + dy * dy + dz * dz)
	end
end

function META:Release()
	list.remove_value(active, self)
end

function lances.IsActive()
	return active[1] ~= nil and render3d.IsPassEnabled("translucent")
end

event.AddListener("PreDraw3DTranslucent", "lances", function()
	if lances.IsActive() then render3d.ExtendTranslucentDepthRange(0.1, 300) end
end)

local draw_block = {
	Name = "lance_draw",
	Block = {
		render3d.camera_block,
		post_source.pre_exposure_block,
		{"b0_tex", "int"},
		{"moments_tex", "int"},
		{"depth_range", "uint64_t"},
		{"depth_limits", "vec4"},
		{"depth_tex", "int"},
		{"output_size", "vec2"},
		{"points", "vec4", lances.MAX * POINTS},
		-- its age, and whether it has corners
		{"state", "vec4", lances.MAX},
		-- the two colors with how bright and how dark
		{"color", "vec4", lances.MAX},
		{"color_end", "vec4", lances.MAX},
		{"flow", "vec4", lances.MAX},
		{"strands", "vec4", lances.MAX},
		{"sleeve", "vec4", lances.MAX},
	},
	Write = function(self, block)
		local b0, moments = translucent_moments.GetTextures()
		block.b0_tex = self:GetTextureIndex(b0)
		block.moments_tex = self:GetTextureIndex(moments)
		translucent_moments.WriteDepthRange(block)
		block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
		local size = render.GetRenderImageSize()
		block.output_size[0], block.output_size[1] = size.x, size.y
		local now = get_time()

		local function set(target, x, y, z, w)
			target[0], target[1], target[2], target[3] = x, y, z, w
		end

		for i, lance in ipairs(active) do
			local slot = i - 1
			local c = lance.config
			ffi.copy(block.points[slot * POINTS], lance.points, POINTS * 16)
			set(block.state[slot], now - lance.start, c.Sharp and 1 or 0, 0, 0)
			set(block.color[slot], c.Color[1], c.Color[2], c.Color[3], c.Brightness * lance.alpha)
			set(block.color_end[slot], c.EndColor[1], c.EndColor[2], c.EndColor[3], c.Dark * lance.alpha)
			set(block.flow[slot], c.Core, c.Speed, c.Rough, c.Blocks)
			set(block.strands[slot], c.Strands, c.Twist, c.Spin, c.Orbit)
			set(block.sleeve[slot], c.Sheath, c.Grain, 0, 0)
		end

		return block
	end,
	UploadScope = "frame",
}
-- pieces the curve is drawn in, and one more at both ends for the glow around them
local STEPS = (POINTS - 1) * 3
local common_glsl = [[
	// half the width of the strip, in cores
	static const float LANCE_WIDTH = 8.0;
	static const int LANCE_POINTS = ]] .. POINTS .. [[;
	static const int LANCE_STEPS = ]] .. STEPS .. [[;
]]

function lances.Draw(pipeline, cmd)
	if not pipeline then return end

	pipeline:UploadConstants()
	cmd:Draw((STEPS + 3) * 2, #active, 0, 0)
end

function lances.BuildPasses()
	return {
		{
			Name = "lances_accumulate",
			DrawInPrerender = false,
			DontCreateFramebuffers = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"color", "rgba"}},
				{"r16g16b16a16_sfloat", {"motion", "rgba"}},
				{"r16g16b16a16_sfloat", {"additive", "rgba"}},
				{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
			},
			DepthFormat = gbuffer_layout.DEPTH_FORMAT,
			Topology = "triangle_strip",
			Vertex = {
				Outputs = {{"position", "vec3"}, {"uv", "vec2"}, {"slot", "float"}},
				UniformBuffers = {draw_block},
				Shader = common_glsl .. [[
					// where it is after so many points
					float4 lance_at(int slot, float t) {
						t = clamp(t, 0.0, float(LANCE_POINTS - 1));
						int i = min(int(t), LANCE_POINTS - 2);
						float f = t - float(i);
						int base = slot * LANCE_POINTS;
						float4 b = lance_draw.points[base + i];
						float4 c = lance_draw.points[base + i + 1];

						if (lance_draw.state[slot].y > 0.5) return lerp(b, c, f);

						float4 a = i > 0 ? lance_draw.points[base + i - 1] : b * 2.0 - c;
						float4 d = i < LANCE_POINTS - 2 ? lance_draw.points[base + i + 2] : c * 2.0 - b;
						return 0.5 * (2.0 * b + (c - a) * f + (2.0 * a - 5.0 * b + 4.0 * c - d) * f * f + (3.0 * b - a - 3.0 * c + d) * f * f * f);
					}

					void main() {
						int slot = int(instance_id);
						int row = int(vertex_id) >> 1;
						float side = float(vertex_id & 1) * 2.0 - 1.0;
						float wide = lance_draw.flow[slot].x * LANCE_WIDTH;
						float t = float(clamp(row - 1, 0, LANCE_STEPS)) / float(LANCE_STEPS) * float(LANCE_POINTS - 1);
						float4 at = lance_at(slot, t);
						float3 way = lance_at(slot, t + 0.35).xyz - lance_at(slot, t - 0.35).xyz;
						way = dot(way, way) < 1e-10 ? float3(0.0, 1.0, 0.0) : normalize(way);
						float past = row == 0 ? -wide : row == LANCE_STEPS + 2 ? wide : 0.0;
						float3 position = at.xyz + way * past;
						float3 across = cross(way, lance_draw.camera_position - position);
						across = length(across) < 1e-5 ? float3x3(lance_draw.inv_view)[0] : normalize(across);
						position += across * side * wide;
						out_position = position;
						out_uv = float2(at.w + past, side * wide);
						out_slot = float(instance_id);
						clip_position = mul(float4(position, 1.0), mul(lance_draw.view, lance_draw.projection));
					}
				]],
			},
			Fragment = {
				UniformBuffers = {draw_block},
				Shader = post_source.GetPreExposureGLSL("lance_draw") .. exposure_compensation.GetGLSL() .. translucent_moments.GLSL .. render3d.GetEmissiveGLSL() .. common_glsl .. [[
					float lance_hash(float2 p) {
						uint h = uint(int(p.x)) * 747796405u + uint(int(p.y)) * 2891336453u + 1013904223u;
						h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
						return float((h >> 22u) ^ h) / 4294967295.0;
					}

					float lance_noise(float2 p) {
						float2 i = floor(p);
						float2 f = p - i;
						f = f * f * (3.0 - 2.0 * f);
						return lerp(
							lerp(lance_hash(i), lance_hash(i + float2(1.0, 0.0)), f.x),
							lerp(lance_hash(i + float2(0.0, 1.0)), lance_hash(i + float2(1.0, 1.0)), f.x),
							f.y
						);
					}

					void main() {
						int slot = int(in_slot + 0.5);
						float4 color = lance_draw.color[slot];
						float4 color_end = lance_draw.color_end[slot];
						float4 flow = lance_draw.flow[slot];
						float4 strands = lance_draw.strands[slot];
						float4 sleeve = lance_draw.sleeve[slot];
						float time = lance_draw.state[slot].x;
						float start = lance_draw.points[slot * LANCE_POINTS].w;
						float size = lance_draw.points[slot * LANCE_POINTS + LANCE_POINTS - 1].w;
						float s = in_uv.x;
						float y = in_uv.y;
						float split = 0.0;

						if (flow.w > 0.0) {
							// rows of blocks that slip along it, each by its own
							float row = floor(y / flow.w);
							s += (lance_hash(float2(row, floor(time * 14.0))) - 0.5) * flow.w * 14.0;
							s = (floor(s / flow.w) + 0.5) * flow.w;
							y = (row + 0.5) * flow.w;
							split = lance_hash(float2(floor(s * 2.0), row + floor(time * 20.0)));
						}

						float open = smoothstep(0.0, 0.7, s);
						float q = s - time * flow.y;
						// lumps of it that go by
						float lump = lance_noise(float2(q * 0.8, 21.0));
						float swell = lerp(0.4, 1.0, open) * (0.65 + 0.8 * lump * lump + 0.1 * sin(s * 3.1 - time * 24.0) + 0.6 * exp(-max(size - s, 0.0) * 5.0));
						float w = flow.x * swell;
						y -= ((lance_noise(float2(q * 1.3, 3.0)) - 0.5) + (lance_noise(float2(q * 5.0, 9.0)) - 0.5) * 0.4) * 2.0 * flow.z * open;
						// round at both ends
						float past = max(max(start - s, s - size), 0.0);
						float r = length(float2(y, past)) / w;
						float px = distance(in_position, lance_draw.camera_position) * 2.0 / (abs(lance_draw.projection[1][1]) * lance_draw.output_size.y) / w;
						float core = exp(-r * r);
						float hot = exp(-r * r * 9.0);
						// what is torn off it, drawn out along the way it goes
						float g = sleeve.y;
						float torn = lance_noise(float2(q * 2.3 * g, y / flow.x * 0.9 * g)) * 0.6 + lance_noise(float2(q * 6.1 * g + 40.0, y / flow.x * 2.1 * g)) * 0.4;
						float sheath = smoothstep(0.0, 0.3, torn * 1.15 - r * 0.2 - 0.12) * smoothstep(5.2, 1.0, r) * sleeve.x;
						float threads = 0.0;
						int count = int(strands.x + 0.5);

						for (int i = 0; i < count; i++) {
							float turn = s * strands.y - time * strands.z + float(i) / strands.x * 6.2831853;
							float reach = strands.w * (0.8 + 0.4 * lance_noise(float2(q * 0.8, float(i) * 7.0))) * open;
							float d = y / w - sin(turn) * reach;
							float thin = 0.2 + 0.1 * cos(turn);
							float wide = max(thin, px * 0.7);
							threads += exp(-d * d / (wide * wide)) * thin / wide * (0.55 + 0.45 * cos(turn)) * step(past, 0.0);
						}

						float halo = exp(-r * 0.75) * 0.16;
						float pulse = 0.6 + 0.8 * lump * lump;
						float dark = color_end.a;
						// only a thin line in the middle burns white, the rest keeps a color deeper than that of the light it gives
						float3 white = lerp(color.rgb, float3(1.0), 0.75);
						float3 deep = color.rgb * color.rgb;
						float3 light = white * hot * 0.9 + deep * core * 0.45 + color.rgb * threads * 0.4 + lerp(color_end.rgb, deep, saturate(torn * 1.6 - r * 0.15)) * sheath * 0.35;
						light = light * pulse + deep * halo;

						if (flow.w > 0.0) {
							// where its channels come apart
							float3 channel = split < 0.12 ? float3(1.0, 0.1, 0.1) : split < 0.24 ? float3(0.1, 1.0, 0.2) : split < 0.36 ? float3(0.15, 0.25, 1.0) : float3(1.0);
							light *= split > 0.9 ? float3(0.0) : channel;
						}

						// the edge of what swallows light is all that is seen of it
						float body = saturate(core * 1.6 + sheath * 1.4 + threads * 0.8);
						float rim = body * (1.0 - body) * 4.0;
						light = lerp(light, color.rgb * (rim * 0.5 + halo * 0.8), min(dark, 1.0));
						float shade = body * dark * 0.97;
						// no line where it goes into a wall
						int2 depth_size = texture_size(TEXTURE(lance_draw.depth_tex), 0);
						float2 uv = frag_position.xy / lance_draw.output_size;
						float depth = fetch_texel(TEXTURE(lance_draw.depth_tex), clamp(int2(uv * float2(depth_size)), int2(0), depth_size - 1), 0).r;
						float away = distance(in_position, lance_draw.camera_position);
						float soft = smoothstep(0.1, 0.6, away) * smoothstep(LANCE_WIDTH, LANCE_WIDTH * 0.6, abs(in_uv.y) / flow.x);

						if (depth > 0.0) {
							float4 view_pos = mul(float4(uv * 2.0 - 1.0, depth, 1.0), lance_draw.inv_projection);
							soft *= smoothstep(-0.02, 0.12, length(view_pos.xyz / view_pos.w) - away);
						}

						light *= soft * color.a;
						shade *= soft;

						if (max(light.r, max(light.g, light.b)) < 1e-5 && shade <= 0.001) discard;

						int2 pixel = int2(frag_position.xy);
						float transmittance = moments_transmittance(
							fetch_texel(TEXTURE(lance_draw.b0_tex), pixel, 0).r,
							fetch_texel(TEXTURE(lance_draw.moments_tex), pixel, 0),
							moments_warp_depth(away, moments_depth_warp(lance_draw.depth_range, lance_draw.depth_limits))
						);
						float3 emission = min(light * EMISSIVE_REFERENCE_LUMINANCE, float3(EMISSIVE_MAX_LUMINANCE)) * get_pre_exposure() * effect_exposure_gain(lance_draw.pre_exposure_tex, 1.1);
						set_color(float4(0.0));
						set_motion(float4(0.0));
						set_additive(float4(min(emission, float3(65504.0)), 0.0) * transmittance);
						set_modulate(float4(float3(1.0 - saturate(shade) * transmittance), 1.0));
					}
				]],
			},
			CullMode = "none",
			Blend = true,
			SrcColorBlendFactor = "one",
			DstColorBlendFactor = "one",
			ColorBlendOp = "add",
			SrcAlphaBlendFactor = "one",
			DstAlphaBlendFactor = "one",
			AlphaBlendOp = "add",
			ColorBlend = {
				attachments = {
					{},
					translucent_moments.ADDITIVE,
					translucent_moments.ADDITIVE,
					translucent_moments.MULTIPLY,
				},
			},
			DepthTest = true,
			DepthWrite = false,
			DepthCompareOp = "greater_or_equal",
		},
	}
end

return lances
