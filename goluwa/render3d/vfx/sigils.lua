local event = import("goluwa/event.lua")
local list = import("goluwa/list.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local exposure_compensation = import("goluwa/render3d/translucent/exposure_compensation.lua")
-- magic circles drawn in light on whatever the ground is. Each is a box, and every pixel in it works out where on the plane
-- of the circle the surface behind it lies and what the figure is there: it is as sharp up close as far away, bends over
-- steps and slopes, and every part of it moves on its own
local sigils = {}
sigils.name = "sigils"
sigils.MAX = 12
-- how far above and below its plane the ground may be, for a radius of 1, and how high the light over the rim is, in metres
sigils.REACH = 0.3
sigils.CURTAIN = 0.75
local get_time = system.GetElapsedTime
local active = {}
local META = {}
META.__index = META

-- set the fields of what it returns whenever they change and Release it. color is linear {r, g, b}. Folds is how many
-- points the star has, Step how many of them each of its lines goes past and Twist (radians) how far the middle is turned
-- against them, which bends the lines. Reveal (0 to 1) is how much of it is written, Charge how far out from the middle it has
-- filled with light, Flare how much brighter it burns and Dissolve how much of it has come apart
function sigils.Acquire(config)
	if #active >= sigils.MAX then return end

	local object = setmetatable(
		{
			position = Vec3(),
			normal = Vec3(0, 1, 0),
			color = config.color,
			folds = config.folds or 7,
			step = config.step or 3,
			twist = config.twist or 0,
			radius = 1,
			alpha = 0,
			reveal = 1,
			charge = 1,
			flare = 0,
			dissolve = 0,
			seed = math.random() * 100,
			start = get_time(),
			-- it hangs in the air on its plane instead of lying on what is there
			floating = config.floating or false,
		},
		META
	)
	active[#active + 1] = object
	return object
end

function META:Release()
	list.remove_value(active, self)
end

function sigils.IsActive()
	return active[1] ~= nil and render3d.IsPassEnabled("translucent")
end

event.AddListener("PreDraw3DTranslucent", "sigils", function()
	if sigils.IsActive() then render3d.ExtendTranslucentDepthRange(0.1, 300) end
end)

local draw_block = {
	Name = "sigil_draw",
	Block = {
		render3d.camera_block,
		post_source.pre_exposure_block,
		{"b0_tex", "int"},
		{"moments_tex", "int"},
		{"depth_range", "uint64_t"},
		{"depth_limits", "vec4"},
		{"depth_tex", "int"},
		{"output_size", "vec2"},
		-- where and how large, the way up, the color and how much, the figure, what it is doing
		{"place", "vec4", sigils.MAX},
		{"up", "vec4", sigils.MAX},
		{"color", "vec4", sigils.MAX},
		{"figure", "vec4", sigils.MAX},
		{"state", "vec4", sigils.MAX},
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

		for i, sigil in ipairs(active) do
			local slot = i - 1
			local place, up, color = block.place[slot], block.up[slot], block.color[slot]
			local figure, state = block.figure[slot], block.state[slot]
			place[0], place[1], place[2], place[3] = sigil.position.x,
			sigil.position.y,
			sigil.position.z,
			sigil.floating and -sigil.radius or sigil.radius
			up[0], up[1], up[2], up[3] = sigil.normal.x, sigil.normal.y, sigil.normal.z, now - sigil.start
			color[0], color[1], color[2], color[3] = sigil.color[1], sigil.color[2], sigil.color[3], sigil.alpha
			figure[0], figure[1], figure[2], figure[3] = sigil.folds, sigil.step, sigil.twist, sigil.seed
			state[0], state[1], state[2], state[3] = sigil.reveal, sigil.charge, sigil.flare, sigil.dissolve
		end

		return block
	end,
	UploadScope = "frame",
}
local frame_glsl = [[
	static const float SIGIL_REACH = ]] .. sigils.REACH .. [[;
	static const float SIGIL_CURTAIN = ]] .. sigils.CURTAIN .. [[;

	// x and z of the plane, y is out of it
	float3x3 sigil_frame(float3 up) {
		float3 right = normalize(cross(abs(up.z) < 0.9 ? float3(0.0, 0.0, 1.0) : float3(1.0, 0.0, 0.0), up));
		return float3x3(right, up, cross(right, up));
	}
]]
local figure_glsl = [[
	static const float TAU = 6.2831853;

	float sigil_hash(float n) {
		uint h = uint(int(floor(n))) * 747796405u + 2891336453u;
		h = ((h >> ((h >> 28u) + 4u)) ^ h) * 277803737u;
		return float((h >> 22u) ^ h) / 4294967295.0;
	}

	float sigil_noise(float2 p) {
		float2 i = floor(p);
		float2 f = p - i;
		f = f * f * (3.0 - 2.0 * f);
		float n = i.x + i.y * 1619.0;
		return lerp(lerp(sigil_hash(n), sigil_hash(n + 1.0), f.x), lerp(sigil_hash(n + 1619.0), sigil_hash(n + 1620.0), f.x), f.y);
	}

	float2 sigil_turn(float2 p, float angle) {
		float c = cos(angle);
		float s = sin(angle);
		return float2(p.x * c - p.y * s, p.x * s + p.y * c);
	}

	// a line of half the width w at the distance d. One that is thinner than a pixel is dimmer instead
	float sigil_line(float d, float w, float px) {
		float wide = max(w, px * 0.6);
		return (1.0 - smoothstep(wide - px * 0.6, wide + px * 0.6, abs(d))) * saturate(w / wide);
	}

	float sigil_segment(float2 p, float2 a, float2 b, out float along) {
		float2 d = b - a;
		along = saturate(dot(p - a, d) / dot(d, d));
		return length(p - a - d * along);
	}

	// part of a circle with the middle at c, open towards the angle toward. A broad pen draws it, thick going down and
	// thin across
	float sigil_bowl(float2 q, float2 c, float radius, float toward, float gap, float px) {
		float2 at = q - c;
		float angle = atan2(at.y, at.x);
		float away = abs(frac((angle - toward) / TAU + 0.5) - 0.5) * TAU;
		float w = 0.03 + 0.075 * abs(sin(angle - 2.3));
		return sigil_line(length(at) - radius, w * smoothstep(gap - 0.1, gap + 0.5, away), px) * step(gap, away);
	}

	float sigil_stroke(float2 q, float2 a, float2 b, float from, float to, float px) {
		float along;
		float d = sigil_segment(q, a, b, along);
		return sigil_line(d, lerp(from, to, along), px);
	}

	// a letter: one of six bodies, one of five strokes through it and a mark over or under it
	float sigil_letter(float2 q, float n, float px) {
		int body = int(sigil_hash(n) * 6.99);
		int stroke = int(sigil_hash(n + 173.0) * 4.99);
		int mark = int(sigil_hash(n + 411.0) * 5.99);

		// between two words
		if (body == 6) return max(sigil_line(length(q * float2(1.0, 0.8)), 0.1, px), sigil_line(length(q) - 0.3, 0.025, px));

		float ink = 0.0;
		q.x += q.y * 0.12;

		if (body == 0) ink = sigil_bowl(q, float2(0.0, 0.0), 0.5, 0.0, 0.7, px);
		else if (body == 1) ink = max(sigil_bowl(q, float2(0.0, 0.32), 0.32, 3.9, 0.8, px), sigil_bowl(q, float2(0.0, -0.32), 0.34, 2.6, 0.9, px));
		else if (body == 2) ink = max(sigil_bowl(q, float2(-0.3, 0.0), 0.32, 1.57, 1.3, px), sigil_bowl(q, float2(0.3, 0.0), 0.32, 1.57, 1.3, px));
		else if (body == 3) ink = max(sigil_bowl(q, float2(0.05, 0.25), 0.34, -1.9, 0.9, px), sigil_stroke(q, float2(0.38, 0.2), float2(-0.35, -0.75), 0.09, 0.025, px));
		else if (body == 4) ink = max(sigil_bowl(q, float2(0.0, -0.15), 0.45, 1.57, 0.8, px), sigil_line(length(q - float2(0.0, 0.0)), 0.1, px));
		else ink = max(sigil_stroke(q, float2(-0.4, 0.6), float2(0.4, -0.6), 0.03, 0.1, px), sigil_bowl(q, float2(0.12, 0.28), 0.36, 3.4, 1.2, px));

		if (stroke == 0) ink = max(ink, sigil_stroke(q, float2(-0.05, 1.0), float2(-0.05, -1.0), 0.09, 0.02, px));
		else if (stroke == 1) ink = max(ink, sigil_stroke(q, float2(-0.52, 0.95), float2(-0.45, -0.55), 0.08, 0.03, px));
		else if (stroke == 2) ink = max(ink, sigil_bowl(q, float2(0.1, -0.75), 0.42, 1.8, 1.7, px));
		else if (stroke == 3) ink = max(ink, sigil_stroke(q, float2(-0.6, 0.05), float2(0.6, 0.15), 0.025, 0.06, px));

		if (mark == 0) ink = max(ink, sigil_line(length(q - float2(0.25, 0.95)), 0.09, px));
		else if (mark == 1) ink = max(ink, sigil_stroke(q, float2(-0.45, 0.88), float2(0.5, 1.0), 0.07, 0.02, px));
		else if (mark == 2) ink = max(ink, max(sigil_line(length(q - float2(-0.16, -0.98)), 0.075, px), sigil_line(length(q - float2(0.16, -0.98)), 0.075, px)));

		return ink;
	}

	// what is drawn at p, where the rim is at 1: x is ink, y the glow around it, z the haze inside
	float3 sigil_figure(float2 p, float px, float4 figure, float4 state, float time) {
		float folds = figure.x;
		float r = length(p);
		float a = atan2(p.y, p.x) + figure.w;
		float ink = 0.0;
		// how far the nearest of the large lines is
		float near = 1.0;
		// it is written by as many pens as it has points, all at once, the middle of it last
		float reveal = state.x;
		float pen = frac(a * folds / TAU);
		float written = smoothstep(0.0, 0.03, reveal * 1.06 - pen);

		// the rim: a stroke that swells between the points, with a hair on both sides
		{
			float swell = 0.5 + 0.5 * cos(a * folds + 3.14159);
			float w = 0.0022 + 0.0065 * swell * swell;
			ink += sigil_line(r - 0.962, w, px) * written;
			ink += sigil_line(r - 0.985, 0.0014, px) * 0.7 * written;
			ink += sigil_line(r - 0.932, 0.0014, px) * 0.8 * written;
			near = min(near, abs(r - 0.962) + (1.0 - written));
			// a pearl at every point and a scale between them
			float arc = (abs(frac(a * folds / TAU + 0.5) - 0.5)) * TAU / folds * 0.962;
			ink += sigil_line(length(float2(arc, r - 0.962)) - 0.0, 0.014, px) * written;
			float marks = folds * 12.0;
			float to_mark = abs(frac(a * marks / TAU + 0.5) - 0.5) * TAU / marks * r;
			float third = step(abs(frac(a * folds * 3.0 / TAU + 0.5) - 0.5), 0.1);
			ink += sigil_line(to_mark, 0.0012, px) * smoothstep(0.932, 0.93, r) * smoothstep(0.915 - third * 0.013, 0.917 - third * 0.013, r) * 0.6 * written;
		}

		// the writing goes around one way
		{
			float turned = a + time * 0.11;
			float letters = folds * 6.0;
			float u = turned * letters / TAU;
			float cell = floor(u);
			float2 q = float2((frac(u) - 0.5) * TAU / letters * 0.84, r - 0.842) / 0.036;
			float shown = saturate(reveal * 1.8 - 0.5 - sigil_hash(cell + 3.0) * 0.4) ;

			if (abs(q.y) < 1.4) ink += sigil_letter(q, fmod(cell + letters * 8.0, letters) + floor(figure.w), px / 0.036) * 0.85 * shown;

			ink += sigil_line(r - 0.786, 0.0016, px) * 0.75 * written;
		}

		// the star turns the other way
		float tip = 0.746;
		float2 straight = sigil_turn(p, -time * 0.07);
		float2 s = sigil_turn(straight, figure.z * (1.0 - min(r / tip, 1.0)));
		float node = 9.0;

		for (int i = 0; i < int(folds + 0.5); i++) {
			float to = (float(i) / folds) * TAU;
			node = min(node, length(straight - float2(cos(to), sin(to)) * tip));
		}

		float drawn = saturate(reveal * 1.7 - 0.45);
		float outside = smoothstep(0.044 - px, 0.044 + px, node);

		// the star is one ribbon, a line on both of its edges, that goes over and under itself in turns
		int count = min(int(folds + 0.5), 12);
		int skip = int(figure.y + 0.5);
		float across[12];
		float inner = tip * cos(TAU * 0.5 * figure.y / folds);
		static const float RIBBON = 0.0125;

		for (int i = 0; i < count; i++) {
			float middle = (float(i) + figure.y * 0.5) / folds * TAU;
			across[i] = dot(s, float2(cos(middle), sin(middle))) - inner;
		}

		for (int i = 0; i < count; i++) {
			float middle = (float(i) + figure.y * 0.5) / folds * TAU;
			float half_length = sqrt(max(tip * tip - inner * inner, 1e-4));
			float x = dot(s, float2(-sin(middle), cos(middle)));
			float along = x / half_length * 0.5 + 0.5;

			if (along < 0.0 || along > 1.0) continue;

			float d = abs(across[i]);
			float on = smoothstep(0.0, 0.05, drawn * 1.05 - along) * outside;

			for (int m = 1; m < skip; m++) {
				// this one is under the ones before it and over the ones after it, the other way around for every second
				int other = (m & 1) == 1 ? (i - m + count) % count : (i + m) % count;
				on *= smoothstep(RIBBON + 0.007, RIBBON + 0.007 + max(px, 0.002), abs(across[other]));
			}

			ink = max(ink, sigil_line(d - RIBBON, 0.0019, px) * on);
			ink = max(ink, sigil_line(d, 0.0011, px) * on * 0.45);
			near = min(near, max(d - RIBBON, 0.0) + 0.012 + (1.0 - on) * 0.2);
		}

		// a ring with a bead in it at every point
		ink = max(ink, sigil_line(node - 0.038, 0.0026, px) * drawn);
		ink = max(ink, sigil_line(node, 0.013, px) * drawn);
		near = min(near, abs(node - 0.038) + (1.0 - drawn) * 0.2);

		// a flower in the middle of the star, that turns with the writing
		{
			float size = tip * cos(3.14159 * figure.y / folds) * 0.93;
			float2 f = sigil_turn(p, time * 0.16);
			float b = atan2(f.y, f.x);
			float bloom = saturate(reveal * 2.2 - 1.1);
			bloom = bloom * bloom * (3.0 - 2.0 * bloom);
			float half_folds = folds * 0.5;
			ink = max(ink, sigil_line(r - size, 0.002, px) * bloom);

			for (int i = 0; i < 2; i++) {
				float reach = size * (i == 0 ? 0.97 : 0.62) * bloom + 1e-4;
				float turn = i == 0 ? 0.0 : 3.14159 / folds;
				float petal = reach * abs(cos((b + turn) * half_folds));
				float slope = reach * half_folds * sin((b + turn) * half_folds) / max(r, 0.01);
				float d = (r - petal) / sqrt(1.0 + slope * slope);
				ink = max(ink, sigil_line(d, i == 0 ? 0.0024 : 0.0015, px) * (i == 0 ? 0.9 : 0.6) * bloom);
				near = min(near, abs(d) + 0.01 + (1.0 - bloom));
			}

			ink = max(ink, sigil_line(r - 0.03, 0.0022, px) * bloom);
			ink = max(ink, sigil_line(r, 0.011, px) * bloom);
		}

		// it fills with light from the middle, and is due when that is at the rim
		float charge = state.y;
		float ragged = (sigil_noise(p / max(r, 0.01) * 2.5 + time) - 0.5) * 0.04;
		float lit = smoothstep(charge + 0.03, charge - 0.1, r + ragged);
		float front = exp(-abs(r + ragged - charge) * 26.0) * step(0.001, charge) * (1.0 - smoothstep(0.985, 1.0, charge));
		float bright = lerp(0.5, 1.0, lit) + front * 1.5;
		// a glint that runs along the lines
		bright *= 0.85 + 0.5 * pow(0.5 + 0.5 * sin(a * 2.0 - time * 2.6 + r * 5.0), 6.0);
		float glow = (exp(-near * 60.0) * 0.16 + exp(-near * 14.0) * 0.045) * bright;
		float inside = 1.0 - smoothstep(0.955, 0.965, r);
		float mist = sigil_noise(sigil_turn(p, time * 0.2 + r * 1.5) * 4.0 + figure.w) * sigil_noise(sigil_turn(p, -time * 0.3) * 7.0);
		float haze = inside * (exp(-(0.962 - r) * 8.0) * 0.1 * reveal * reveal + lit * (0.02 + mist * 0.09) + front * 0.13);
		// light that spills over the rim
		glow *= 1.0 - smoothstep(0.98, 1.1, r);
		return float3(saturate(ink) * bright, glow, haze);
	}
]]

function sigils.Draw(pipeline, cmd)
	if not pipeline then return end

	pipeline:UploadConstants()
	cmd:Draw(36, #active, 0, 0)
end

function sigils.BuildPasses()
	return {
		{
			Name = "sigils_accumulate",
			DrawInPrerender = false,
			DontCreateFramebuffers = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"color", "rgba"}},
				{"r16g16b16a16_sfloat", {"motion", "rgba"}},
				{"r16g16b16a16_sfloat", {"additive", "rgba"}},
				{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
			},
			DepthFormat = gbuffer_layout.DEPTH_FORMAT,
			Topology = "triangle_list",
			Vertex = {
				Outputs = {{"slot", "float"}},
				UniformBuffers = {draw_block},
				Shader = frame_glsl .. [[
					void main() {
						static const int CORNERS[36] = {
							0, 1, 3, 0, 3, 2, 4, 6, 7, 4, 7, 5,
							0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6,
							0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3
						};
						int corner = CORNERS[vertex_id];
						float4 place = sigil_draw.place[instance_id];
						place.w = abs(place.w);
						float3x3 frame = sigil_frame(sigil_draw.up[instance_id].xyz);
						float3 box = float3(float(corner & 1), float((corner >> 1) & 1), float((corner >> 2) & 1)) * 2.0 - 1.0;
						float reach = SIGIL_REACH * place.w;
						box *= float3(place.w * 1.12, 1.0, place.w * 1.12);
						box.y = box.y > 0.0 ? max(reach, SIGIL_CURTAIN) : -reach;
						float3 world = place.xyz + frame[0] * box.x + frame[1] * box.y + frame[2] * box.z;
						out_slot = float(instance_id);
						clip_position = mul(float4(world, 1.0), mul(sigil_draw.view, sigil_draw.projection));
					}
				]],
			},
			Fragment = {
				UniformBuffers = {draw_block},
				Shader = post_source.GetPreExposureGLSL("sigil_draw") .. exposure_compensation.GetGLSL() .. translucent_moments.GLSL .. render3d.GetEmissiveGLSL() .. frame_glsl .. figure_glsl .. [[
					float sigil_depth(float2 uv) {
						int2 size = texture_size(TEXTURE(sigil_draw.depth_tex), 0);
						return fetch_texel(TEXTURE(sigil_draw.depth_tex), clamp(int2(uv * float2(size)), int2(0), size - 1), 0).r;
					}

					float3 sigil_world(float2 uv, float depth) {
						float4 view_pos = mul(float4(uv * 2.0 - 1.0, max(depth, 1e-7), 1.0), sigil_draw.inv_projection);
						return mul(float4(view_pos.xyz / view_pos.w, 1.0), sigil_draw.inv_view).xyz;
					}

					void main() {
						int slot = int(in_slot + 0.5);
						float4 place = sigil_draw.place[slot];
						bool floating = place.w < 0.0;
						place.w = abs(place.w);
						float4 up = sigil_draw.up[slot];
						float4 color = sigil_draw.color[slot];
						float4 figure = sigil_draw.figure[slot];
						float4 state = sigil_draw.state[slot];
						float3x3 frame = sigil_frame(up.xyz);
						float2 uv = frag_position.xy / sigil_draw.output_size;
						float depth = sigil_depth(uv);
						float3 world = sigil_world(uv, depth);
						float3 eye = sigil_draw.camera_position;
						float3 ray = world - eye;
						float far = depth > 0.0 ? length(ray) : 1e6;
						ray = normalize(ray);
						float3 light = float3(0.0);
						float shade = 0.0;
						float3 white = lerp(color.rgb, float3(1.0), 0.45);

						if (floating) {
							float t = dot(place.xyz - eye, up.xyz) / (abs(dot(ray, up.xyz)) < 1e-4 ? 1e-4 : dot(ray, up.xyz));

							if (t < 0.05 || t > far) discard;

							far = t;
							world = eye + ray * t;
						}

						float3 rel = world - place.xyz;
						float3 local = float3(dot(rel, frame[0]), dot(rel, frame[1]), dot(rel, frame[2]));
						float reach = SIGIL_REACH * place.w;

						if ((floating || depth > 0.0) && abs(local.y) < reach && length(local.xz) < place.w * 1.12) {
							// the way the surface faces, from the closer neighbour on each axis so that edges stay edges
							float2 texel = 1.0 / float2(texture_size(TEXTURE(sigil_draw.depth_tex), 0));
							float3 x0 = world - sigil_world(uv - float2(texel.x, 0.0), sigil_depth(uv - float2(texel.x, 0.0)));
							float3 x1 = sigil_world(uv + float2(texel.x, 0.0), sigil_depth(uv + float2(texel.x, 0.0))) - world;
							float3 y0 = world - sigil_world(uv - float2(0.0, texel.y), sigil_depth(uv - float2(0.0, texel.y)));
							float3 y1 = sigil_world(uv + float2(0.0, texel.y), sigil_depth(uv + float2(0.0, texel.y))) - world;
							float3 dx = dot(x0, x0) < dot(x1, x1) ? x0 : x1;
							float3 dy = dot(y0, y0) < dot(y1, y1) ? y0 : y1;
							float3 normal = normalize(cross(dx, dy) + 1e-9);
							float facing = floating ? 1.0 : smoothstep(0.35, 0.65, abs(dot(normal, up.xyz)));
							float on = facing * (1.0 - smoothstep(0.7, 1.0, abs(local.y) / reach));
							float grazing = max(abs(dot(ray, up.xyz)), 0.08);
							float px = far * 2.0 / (abs(sigil_draw.projection[1][1]) * sigil_draw.output_size.y) / sqrt(grazing) / place.w;
							float2 p = local.xz / place.w;
							float3 drawn = sigil_figure(p, px, figure, state, up.w);
							float eaten = smoothstep(state.w * 1.2 - 0.2, state.w * 1.2, sigil_noise(p * 13.0 + figure.w) * 0.6 + sigil_noise(p * 37.0) * 0.4);
							drawn *= on * (state.w > 0.0 ? eaten : 1.0);
							// the lines burn, what is between them keeps its color
							light += white * drawn.x * (1.0 + state.z * 1.6) + color.rgb * (drawn.y * (1.0 + state.z) + drawn.z * (1.0 + state.z * 0.25));
							shade = saturate(drawn.x * 0.5 + (1.0 - smoothstep(0.9, 1.05, length(p))) * (floating ? 0.0 : 0.3) * state.x * on * (1.0 - state.w));
						}

						// a curtain of light that stands on the rim, seen through from both sides
						if (!floating) {
							float3 from = eye - place.xyz;
							float2 o = float2(dot(from, frame[0]), dot(from, frame[2])) / place.w;
							float2 d = float2(dot(ray, frame[0]), dot(ray, frame[2])) / place.w;
							float qa = max(dot(d, d), 1e-8);
							float qb = dot(o, d);
							float root = qb * qb - qa * (dot(o, o) - 0.962 * 0.962);

							if (root > 0.0) {
								root = sqrt(root);

								for (int i = 0; i < 2; i++) {
									float t = (-qb + (i == 0 ? -root : root)) / qa;

									if (t < 0.05 || t > far) continue;

									float height = dot(from + ray * t, up.xyz) / SIGIL_CURTAIN;

									if (height < 0.0 || height > 1.0) continue;

									float2 at = o + d * t;
									float2 unit = at / max(length(at), 1e-4);
									float rays = sigil_noise(unit * 4.0 + up.w * 0.4) * sigil_noise(unit * 13.0 - up.w * 0.5);
									float tall = min(0.25 + rays * 1.6, 1.0);
									float veil = pow(saturate(1.0 - height / tall), 2.0) * (0.35 + rays);
									light += color.rgb * veil * (0.07 + 0.16 * state.y + 0.35 * state.z) * state.x * (1.0 - state.w);
								}
							}
						}

						light *= color.a;

						if (max(light.r, max(light.g, light.b)) < 1e-5 && shade <= 0.0) discard;

						int2 pixel = int2(frag_position.xy);
						float transmittance = moments_transmittance(
							fetch_texel(TEXTURE(sigil_draw.b0_tex), pixel, 0).r,
							fetch_texel(TEXTURE(sigil_draw.moments_tex), pixel, 0),
							moments_warp_depth(min(far, 1000.0), moments_depth_warp(sigil_draw.depth_range, sigil_draw.depth_limits))
						);
						float3 emission = min(light * EMISSIVE_REFERENCE_LUMINANCE, float3(EMISSIVE_MAX_LUMINANCE)) * get_pre_exposure() * effect_exposure_gain(sigil_draw.pre_exposure_tex, 1.1);
						set_color(float4(0.0));
						set_motion(float4(0.0));
						set_additive(float4(min(emission, float3(65504.0)), 0.0) * transmittance);
						// the ground is a little darker inside, or the sun would wash the color out
						set_modulate(float4(float3(1.0 - shade * saturate(color.a) * transmittance), 1.0));
					}
				]],
			},
			-- the far side of the box, it is there from the inside as well
			CullMode = orientation.BACK_ONLY_CULL_MODE,
			FrontFace = orientation.FRONT_FACE,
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
			DepthTest = false,
			DepthWrite = false,
		},
	}
end

return sigils
