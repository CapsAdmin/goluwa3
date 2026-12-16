local EasyPipelineGraphics = import("goluwa/render/easy_pipeline_graphics.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Texture = import("goluwa/render/texture.lua")
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local look = import("goluwa/render3d/post/look.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local optical_flow = import("goluwa/render3d/aa/optical_flow.lua")
local frame_generation = {}
local SLOTS_PER_FRAME = 32
local MAX_FRAMES = 9
local state = {
	history_valid = false,
	frames_since_reset = 0,
	reproject = Matrix44(),
	inv_projection = Matrix44(),
}
local compose_pipelines = {}
local use_optical_flow
local compute = {}
local resources = {}
-- shared by every frame interpolation pass; "fi" is the per frame uniform block, "compute" the per dispatch push constants
local FI_GLSL = [[
	static const float FI_EPSILON = 1e-3;
	static const uint PRIORITY_LOW_MAX = 31u;
	static const uint PRIORITY_HIGH_MAX = 1023u;
	static const uint PRIORITY_LOW_OFFSET = 16u;
	static const uint PRIORITY_HIGH_OFFSET = 21u;
	static const uint PRIMARY_BIT = 0x80000000u;
	static const int2 BILINEAR_OFFSETS[4] = int2[4](int2(0, 0), int2(1, 0), int2(0, 1), int2(1, 1));

	int2 render_size() {
		return int2(fi.render_size);
	}

	int2 display_size() {
		return int2(fi.display_size);
	}

	bool on_screen(int2 p, int2 size) {
		return all((uint2(p) < uint2(size)));
	}

	bool uv_inside(float2 uv) {
		return uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0;
	}

	float min_divided_by_max(float a, float b) {
		float m = max(a, b);
		return m != 0.0 ? min(a, b) / m : 0.0;
	}

	float luminance_of(float3 c) {
		return dot(c, float3(0.2126, 0.7152, 0.0722));
	}

	static int2 bilinear_base;
	static float4 bilinear_weights;

	void bilinear(float2 uv, int2 size) {
		float2 p = uv * float2(size) - 0.5;
		bilinear_base = int2(floor(p));
		float2 f = frac(p);
		bilinear_weights = float4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
	}

	float view_depth(float device_depth) {
		float4 p = mul(float4(0.0, 0.0, device_depth, 1.0), fi.inv_projection);
		return min(-p.z / p.w, 1e6);
	}

	uint2 pack_entry(bool primary, uint high, uint low, float2 mv) {
		uint priority = (primary ? PRIMARY_BIT : 0u) | ((high & PRIORITY_HIGH_MAX) << PRIORITY_HIGH_OFFSET) | ((low & PRIORITY_LOW_MAX) << PRIORITY_LOW_OFFSET);
		return uint2(priority | (packHalf2x16(float2(mv.x, 0.0)) & 0xFFFFu), priority | (packHalf2x16(float2(mv.y, 0.0)) & 0xFFFFu));
	}

	struct Entry {
		float2 mv;
		float high;
		float low;
		bool valid;
		bool primary;
		bool inpainted;
		bool neg_outside;
		bool pos_outside;
	};

	Entry unpack_entry(uint2 packed) {
		Entry e;
		e.high = float((packed.x >> PRIORITY_HIGH_OFFSET) & PRIORITY_HIGH_MAX) / float(PRIORITY_HIGH_MAX);
		e.low = float((packed.x >> PRIORITY_LOW_OFFSET) & PRIORITY_LOW_MAX) / float(PRIORITY_LOW_MAX);
		e.primary = (packed.x & PRIMARY_BIT) != 0u;
		e.valid = e.high > 0.0;

		if (e.valid && !e.primary) e.high = 1.0 - e.high;

		e.mv = float2(unpackHalf2x16ToFloat(packed.x).x, unpackHalf2x16ToFloat(packed.y).x);
		e.inpainted = false;
		e.neg_outside = false;
		e.pos_outside = false;
		return e;
	}
]]
local GAME_FIELD_GLSL = [[
	float4 mv_inpainting_level(float2 uv, int mip, int2 size) {
		bilinear(uv, size);
		float sum = 0.0;
		float4 color = float4(0.0);

		for (int i = 0; i < 4; i++) {
			int2 p = bilinear_base + BILINEAR_OFFSETS[i];

			if (on_screen(p, size)) {
				float4 s = fetch_texel(TEXTURE(fi.game_pyramid_tex), p, mip);
				float w = bilinear_weights[i] * float(s.z > 0.0) * s.z;
				sum += w;
				color += s * w;
			}
		}

		return color / (sum > 0.0 ? sum : 1.0);
	}

	Entry load_game_mv(float2 uv) {
		int2 p = clamp(int2(uv * float2(render_size())), int2(0), render_size() - 1);
		Entry e = unpack_entry(uint2(game_x[p].r, game_y[p].r));

		if (!e.valid) {
			int2 size = render_size();
			float4 v = float4(0.0);

			for (int mip = 0; mip < fi.game_pyramid_mips && v.w == 0.0; mip++) {
				size /= 2;
				v = mv_inpainting_level(uv, mip, size);
			}

			e.mv = v.xy;
			e.high = v.z;
			e.low = v.w;
			e.inpainted = true;
		}

		e.neg_outside = !uv_inside(uv - e.mv);
		e.pos_outside = !uv_inside(uv + e.mv);
		return e;
	}
]]
local OF_FIELD_GLSL = [[
	int2 of_size() {
		return int2(fi.of_size);
	}

	Entry sample_of_field(float2 uv) {
		int2 size = of_size();
		bilinear(uv, size);
		Entry e = unpack_entry(uint2(0u));
		float weight_sum = 0.0;

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (on_screen(q, size)) {
				float w = bilinear_weights[i];
				Entry s = unpack_entry(uint2(of_x[q].r, of_y[q].r));
				e.mv += s.mv * w;
				e.high += s.high * w;
				e.low += s.low * w;
				weight_sum += w;
			}
		}

		if (weight_sum > 0.0) {
			e.mv /= weight_sum;
			e.high /= weight_sum;
			e.low /= weight_sum;
		}

		e.neg_outside = !uv_inside(uv - e.mv);
		e.pos_outside = !uv_inside(uv + e.mv);
		return e;
	}

	float normalized_dot3(float3 a, float3 b) {
		float m = max(length(a), length(b));
		return m > 0.0 ? dot(a / m, b / m) : 1.0;
	}
]]
local FI_BLOCK = {
	{"reproject", "mat4"},
	{"inv_projection", "mat4"},
	{"render_size", "vec2"},
	{"display_size", "vec2"},
	{"view_scale", "float"},
	{"kfov", "float"},
	{"depth_tex", "int"},
	{"velocity_tex", "int"},
	{"scene_tex", "int"},
	{"history_tex", "int"},
	{"game_pyramid_tex", "int"},
	{"game_pyramid_mips", "int"},
	{"disocclusion_tex", "int"},
	{"color_pyramid_tex", "int"},
	{"color_pyramid_mips", "int"},
	{"of_size", "vec2"},
	{"of_scale", "vec2"},
	{"blurred_motion_tex", "int"},
}
local PUSH_BLOCK = {
	{"mode", "int"},
	{"mip", "int"},
	{"reset", "int"},
	{"optical_flow", "int"},
}

local function write_fi(self, block)
	state.reproject:CopyToFloatPointer(block.reproject)
	state.inv_projection:CopyToFloatPointer(block.inv_projection)
	block.render_size[0] = resources.render_width
	block.render_size[1] = resources.render_height
	block.display_size[0] = resources.display_width
	block.display_size[1] = resources.display_height
	block.view_scale = state.view_scale
	block.kfov = state.kfov
	block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
	block.velocity_tex = render3d.velocity_enabled:Get() and
		self:GetTextureIndex(gbuffer_layout.GetTexture("velocity")) or
		-1
	block.scene_tex = self:GetTextureIndex(state.scene)
	block.history_tex = self:GetTextureIndex(resources.history)
	block.game_pyramid_tex = self:GetTextureIndex(resources.game_pyramid)
	block.game_pyramid_mips = #resources.game_pyramid_views
	block.disocclusion_tex = self:GetTextureIndex(resources.disocclusion)
	block.color_pyramid_tex = self:GetTextureIndex(resources.color_pyramid)
	block.color_pyramid_mips = #resources.color_pyramid_views
	block.of_size[0] = resources.of_width
	block.of_size[1] = resources.of_height
	block.of_scale[0] = 1 / resources.display_width
	block.of_scale[1] = 1 / resources.display_height
	block.blurred_motion_tex = state.blurred_motion and self:GetTextureIndex(state.blurred_motion) or -1
	return block
end

local function write_push(self, block)
	block.mode = state.mode
	block.mip = state.mip
	block.reset = state.frames_since_reset == 1 and 1 or 0
	block.optical_flow = state.optical_flow and 1 or 0
	return block
end

local function get_compute(name, images, declarations, shader)
	if compute[name] then return compute[name] end

	compute[name] = EasyPipelineCompute.New{
		Name = "frame_generation_" .. name,
		DescriptorSetCount = MAX_FRAMES * SLOTS_PER_FRAME,
		StorageImages = images,
		UniformBuffers = {
			{Name = "fi", Block = FI_BLOCK, Write = write_fi},
		},
		Block = PUSH_BLOCK,
		Write = write_push,
		CustomDeclarations = declarations,
		Shader = FI_GLSL .. shader,
	}
	return compute[name]
end

local CLEAR_IMAGES = {
	{Name = "prev_depth", Format = "r32ui", Access = "writeonly", Type = "uimage2D"},
	{
		Name = "interp_depth",
		Format = "r32ui",
		Access = "writeonly",
		Type = "uimage2D",
	},
	{Name = "game_x", Format = "r32ui", Access = "writeonly", Type = "uimage2D"},
	{Name = "game_y", Format = "r32ui", Access = "writeonly", Type = "uimage2D"},
	{Name = "disocclusion", Format = "rg16f", Access = "writeonly"},
}
local CLEAR_DECLARATIONS = [[
]]
local CLEAR_SHADER = [[
	void main() {
		int2 p = int2(thread_id.xy);

		if (!on_screen(p, render_size())) return;

		prev_depth[p] = 0u;
		interp_depth[p] = 0u;
		game_x[p] = 0u;
		game_y[p] = 0u;
		disocclusion[p] = float4(0.0);
	}
]]
local DILATE_IMAGES = {
	{Name = "dilated_depth", Format = "r32f", Access = "writeonly"},
	{Name = "dilated_motion", Format = "rg16f", Access = "writeonly"},
	{Name = "prev_depth", Format = "r32ui", Type = "uimage2D"},
}
local DILATE_DECLARATIONS = [[
]]
local DILATE_SHADER = [[
	static const int2 NEIGHBOURS[9] = int2[9](int2(0, 0), int2(1, 0), int2(0, 1), int2(0, -1), int2(-1, 0), int2(-1, 1), int2(1, 1), int2(-1, -1), int2(1, -1));

	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = render_size();

		if (!on_screen(p, size)) return;

		float nearest = fetch_texel(TEXTURE(fi.depth_tex), p, 0).r;
		int2 nearest_pixel = p;

		for (int i = 1; i < 9; i++) {
			int2 q = p + NEIGHBOURS[i];

			if (on_screen(q, size)) {
				float d = fetch_texel(TEXTURE(fi.depth_tex), q, 0).r;

				if (d > nearest) {
					nearest = d;
					nearest_pixel = q;
				}
			}
		}

		float2 uv = (float2(nearest_pixel) + 0.5) / float2(size);
		float2 mv;

		if (nearest > 0.0 && fi.velocity_tex != -1) {
			mv = -fetch_texel(TEXTURE(fi.velocity_tex), nearest_pixel, 0).xy;
		} else {
			float4 prev_clip = mul(float4(uv * 2.0 - 1.0, nearest, 1.0), fi.reproject);
			mv = (prev_clip.xy / prev_clip.w * 0.5 + 0.5) - uv;
		}

		// a motion blur trail lies outside the moving silhouette, over pixels whose own vectors are the background's; the blur's weighted motion moves it with what left it
		if (fi.blurred_motion_tex != -1) {
			float2 blurred = -TEXTURE(fi.blurred_motion_tex).SampleLevel((float2(p) + 0.5) / float2(size), 0.0).xy;

			if (dot(blurred, blurred) > dot(mv, mv)) mv = blurred;
		}

		dilated_depth[p] = float4(nearest);
		dilated_motion[p] = float4(mv, 0.0, 0.0);
		float2 scatter_mv = mv * float(length(mv * display_size()) > 0.1);
		bilinear((float2(p) + 0.5) / float2(size) + scatter_mv, size);

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (bilinear_weights[i] > FI_EPSILON && on_screen(q, size)) image_atomic_max(prev_depth, q, asuint(nearest));
		}
	}
]]
local INTERP_DEPTH_IMAGES = {
	{Name = "dilated_depth", Format = "r32f", Access = "readonly"},
	{Name = "dilated_motion", Format = "rg16f", Access = "readonly"},
	{Name = "interp_depth", Format = "r32ui", Type = "uimage2D"},
}
local INTERP_DEPTH_DECLARATIONS = [[
]]
local INTERP_DEPTH_SHADER = [[
	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = render_size();

		if (!on_screen(p, size)) return;

		float depth = dilated_depth[p].r;
		bilinear((float2(p) + 0.5) / float2(size) + dilated_motion[p].xy * 0.5, size);

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (bilinear_weights[i] > FI_EPSILON && on_screen(q, size)) image_atomic_max(interp_depth, q, asuint(depth));
		}
	}
]]
local GAME_FIELD_IMAGES = {
	{Name = "dilated_depth", Format = "r32f", Access = "readonly"},
	{Name = "dilated_motion", Format = "rg16f", Access = "readonly"},
	{Name = "game_x", Format = "r32ui", Type = "uimage2D"},
	{Name = "game_y", Format = "r32ui", Type = "uimage2D"},
}
local GAME_FIELD_DECLARATIONS = [[
]]
local GAME_FIELD_SHADER = [[
	uint priority_from_view_depth(float meters) {
		meters = pow(meters, 0.33);
		return max(1u, uint((1.0 - meters / (1.0 + meters)) * float(PRIORITY_HIGH_MAX)));
	}

	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = render_size();

		if (!on_screen(p, size)) return;

		float2 uv = (float2(p) + 0.5) / float2(size);
		float depth = dilated_depth[p].r;
		float2 mv = dilated_motion[p].xy;
		float2 mv_half = mv * 0.5;
		float2 interpolated_uv = uv + mv_half;
		uint high_primary = priority_from_view_depth(view_depth(depth) / fi.view_scale);
		float prev_luma = 0.001 + luminance_of(TEXTURE(fi.history_tex).SampleLevel(uv + mv, 0.0).rgb);
		float curr_luma = 0.001 + luminance_of(TEXTURE(fi.scene_tex).SampleLevel(uv, 0.0).rgb);
		uint low = uint(round(min_divided_by_max(prev_luma, curr_luma) * float(PRIORITY_LOW_MAX))) * uint(uv_inside(uv + mv));
		uint2 primary = pack_entry(true, high_primary, low, mv_half);
		bilinear(interpolated_uv, size);

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (on_screen(q, size)) {
				image_atomic_max(game_x, q, primary.x);
				image_atomic_max(game_y, q, primary.y);
			}
		}

		if (length(mv_half * float2(size)) > FI_EPSILON) {
			bool write_secondary = true;
			uint primary_hits = 0u;
			float step_scale = length(1.0 / float2(size));
			float2 step_mv = normalize(mv);
			float break_distance = min(length(mv_half), length(float2(0.5)));

			for (float scale = step_scale; scale <= break_distance && write_secondary; scale += step_scale) {
				float2 secondary_uv = interpolated_uv - step_mv * scale;
				bilinear(secondary_uv, size);
				uint high_secondary = max(1u, PRIORITY_HIGH_MAX - high_primary);
				float2 to_center = normalize(float2(0.5) - secondary_uv);
				uint low_secondary = uint(max(0.0, dot(to_center, step_mv)) * float(PRIORITY_LOW_MAX));
				uint2 secondary = pack_entry(false, high_secondary, low_secondary, mv_half);
				int2 q = bilinear_base;
				write_secondary = on_screen(q, size);

				if (write_secondary) {
					uint existing = max(image_atomic_max(game_x, q, secondary.x), image_atomic_max(game_y, q, secondary.y));
					primary_hits += uint((existing & PRIMARY_BIT) != 0u);
					write_secondary = primary_hits <= 3u;
				}
			}
		}
	}
]]
local GAME_PYRAMID_IMAGES = {
	{Name = "game_x", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "game_y", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "source_mip", Format = "rgba16f", Access = "readonly"},
	{Name = "target_mip", Format = "rgba16f", Access = "writeonly"},
}
local GAME_PYRAMID_DECLARATIONS = [[
]]
local GAME_PYRAMID_SHADER = [[
	float4 load_source(int2 p) {
		if (compute.mode == 0) {
			if (!on_screen(p, render_size())) return float4(0.0);

			Entry e = unpack_entry(uint2(game_x[p].r, game_y[p].r));
			return float4(e.mv, e.high, e.low);
		}

		if (!on_screen(p, image_size(source_mip))) return float4(0.0);

		return source_mip[p];
	}

	void main() {
		int2 p = int2(thread_id.xy);

		if (!on_screen(p, image_size(target_mip))) return;

		float4 sum = float4(0.0);
		float weight = 0.0;

		for (int i = 0; i < 4; i++) {
			float4 s = load_source(p * 2 + BILINEAR_OFFSETS[i]);
			float w = float(s.z > 0.0);
			sum += s * w;
			weight += w;
		}

		target_mip[p] = sum / (weight > FI_EPSILON ? weight : 1.0);
	}
]]
local DISOCCLUSION_IMAGES = {
	{Name = "dilated_depth", Format = "r32f", Access = "readonly"},
	{Name = "prev_depth", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "interp_depth", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "game_x", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "game_y", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "disocclusion", Format = "rg16f", Access = "writeonly"},
}
local DISOCCLUSION_DECLARATIONS = [[
]]
local DISOCCLUSION_SHADER = GAME_FIELD_GLSL .. [[
	float estimated_depth(int index, int2 p) {
		return index == 0 ? asfloat(prev_depth[p].r) : dilated_depth[p].r;
	}

	float depth_clip(int index, float2 uv, float current_depth) {
		int2 size = render_size();
		float current_view = view_depth(current_depth);
		bilinear(uv, size);
		float depth = 0.0;
		float weight_sum = 0.0;

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];
			float w = bilinear_weights[i];

			if (on_screen(q, size) && w > FI_EPSILON) {
				float previous_view = view_depth(estimated_depth(index, q));
				float difference = current_view - previous_view;

				if (difference > 0.0) {
					float required_separation = 1.37e-05 * fi.kfov * length(float2(size)) * min(current_view, previous_view);
					depth += float(required_separation / difference >= 1.0) * w;
					weight_sum += w;
				}
			}
		}

		return weight_sum > 0.0 ? clamp(1.0 - depth / weight_sum, 0.0, 1.0) : 0.0;
	}

	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = render_size();

		if (!on_screen(p, size)) return;

		float depth = asfloat(interp_depth[p].r);
		float2 uv = (float2(p) + 0.5) / float2(size);
		Entry game = load_game_mv(uv);
		float2 mask = float2(1.0 - depth_clip(0, uv + game.mv, depth), 1.0 - depth_clip(1, uv - game.mv, depth));
		mask = float2((mask >= float2(FI_EPSILON)));
		mask.x = clamp(mask.x + float(!on_screen(int2((uv + game.mv * 2.0) * float2(size)), size)), 0.0, 1.0);
		mask.y = clamp(mask.y + float(!on_screen(int2((uv - game.mv * 2.0) * float2(size)), size)), 0.0, 1.0);
		disocclusion[p] = float4(mask, 0.0, 0.0);
	}
]]
local SETUP_IMAGES = {
	{Name = "counter", Format = "r32ui", Type = "uimage2D"},
	{Name = "of_x", Format = "r32ui", Access = "writeonly", Type = "uimage2D"},
	{Name = "of_y", Format = "r32ui", Access = "writeonly", Type = "uimage2D"},
	{Name = "scd_output", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
}
local SETUP_DECLARATIONS = [[
]]
local SETUP_SHADER = [[
	void main() {
		int2 p = int2(thread_id.xy);

		if (all(p == int2(0))) {
			bool scene_changed = compute.optical_flow != 0 && (scd_output[int2(1, 0)].r & 0xfu) != 0u;
			uint frames = compute.reset != 0 ? 1u : counter[int2(0)].r + 1u;
			counter[int2(0)] = scene_changed ? 0u : frames;
		}

		if (!on_screen(p, int2(fi.of_size))) return;

		of_x[p] = 0u;
		of_y[p] = 0u;
	}
]]
local OF_VECTOR_FIELD_IMAGES = {
	{Name = "flow", Format = "rg32i", Access = "readonly", Type = "iimage2D"},
	{Name = "of_x", Format = "r32ui", Type = "uimage2D"},
	{Name = "of_y", Format = "r32ui", Type = "uimage2D"},
}
local OF_VECTOR_FIELD_DECLARATIONS = [[
]]
local OF_VECTOR_FIELD_SHADER = [[
	float2 load_flow(int2 q) {
		return on_screen(q, image_size(flow)) ? float2(flow[q].xy) * fi.of_scale : float2(0.0);
	}

	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = int2(fi.of_size);

		if (!on_screen(p, size)) return;

		float2 average = float2(0.0);
		float weight_sum = 0.0;

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				float2 v = load_flow(p + int2(x, y));
				float len = length(v * display_size());
				float w = max(0.0, 512.0 - len) * float(len > 1.0);
				average += v * w;
				weight_sum += w;
			}
		}

		average /= max(weight_sum, 1e-30);
		float2 vector = float2(0.0);
		weight_sum = 0.0;

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				float2 v = load_flow(p + int2(x, y));
				float len = length(v * display_size());
				float w = pow(max(dot(average, v), 0.0), 1.25) * max(0.0, 512.0 - len) * float(len > 1.0);
				vector += v * w;
				weight_sum += w;
			}
		}

		if (weight_sum > FI_EPSILON) vector /= weight_sum;

		float2 uv = (float2(p) + 0.5) / float2(size);
		float2 mv_half = vector * 0.5;
		float prev_luma = 0.001 + luminance_of(TEXTURE(fi.history_tex).SampleLevel(uv + vector, 0.0).rgb);
		float curr_luma = 0.001 + luminance_of(TEXTURE(fi.scene_tex).SampleLevel(uv, 0.0).rgb);
		float velocity = length(vector * display_size());
		uint high = uint(velocity > 1.0) * uint(clamp(velocity / length(float2(display_size()) * 0.05), 0.0, 1.0) * float(PRIORITY_HIGH_MAX));

		if (high == 0u) return;

		uint low = uint(round(min_divided_by_max(prev_luma, curr_luma) * float(PRIORITY_LOW_MAX))) * uint(uv_inside(uv + vector));
		uint2 packed = pack_entry(true, high, low, mv_half);
		bilinear(uv + mv_half, size);

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (on_screen(q, size)) {
				image_atomic_max(of_x, q, packed.x);
				image_atomic_max(of_y, q, packed.y);
			}
		}
	}
]]
local INTERPOLATION_IMAGES = {
	{Name = "game_x", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "game_y", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "interpolated", Format = "rgba16f", Access = "writeonly"},
	{Name = "of_x", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "of_y", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
	{Name = "counter", Format = "r32ui", Access = "readonly", Type = "uimage2D"},
}
local INTERPOLATION_DECLARATIONS = [[
]]
local INTERPOLATION_SHADER = GAME_FIELD_GLSL .. OF_FIELD_GLSL .. [[
	float4 sample_source(bool current, float2 uv) {
		int2 size = display_size();
		bilinear(uv, size);
		float3 color = float3(0.0);
		float weight_sum = 0.0;

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (on_screen(q, size)) {
				float w = bilinear_weights[i];
				color += (current ? fetch_texel(TEXTURE(fi.scene_tex), q, 0).rgb : fetch_texel(TEXTURE(fi.history_tex), q, 0).rgb) * w;
				weight_sum += w;
			}
		}

		return float4(weight_sum != 0.0 ? color / weight_sum : float3(0.0), weight_sum);
	}

	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = display_size();

		if (!on_screen(p, size)) return;

		uint frames_since_reset = counter[int2(0)].r;

		if (frames_since_reset == 0u) {
			interpolated[p] = float4(fetch_texel(TEXTURE(fi.scene_tex), p, 0).rgb, 0.0);
			return;
		}

		float2 uv = (float2(p) + 0.5) / float2(size);
		Entry game = load_game_mv(uv);
		Entry of = sample_of_field(uv);
		float2 disocclusion = float2((clamp(TEXTURE(fi.disocclusion_tex).SampleLevel(uv, 0.0).xy, 0.0, 1.0) == float2(1.0)));
		float4 previous = sample_source(false, uv + game.mv);
		float4 current = sample_source(true, uv - game.mv);
		disocclusion.x *= float(!game.pos_outside);
		disocclusion.y *= float(!game.neg_outside);
		float inpainting = length(disocclusion) <= FI_EPSILON ? 1.0 : 0.0;
		float t = 0.5 + 0.5 * (1.0 - disocclusion.x) - 0.5 * (1.0 - disocclusion.y);
		float3 color = lerp(previous.rgb, current.rgb, clamp(t, 0.0, 1.0));

		if (previous.w == 0.0) {
			color = current.rgb;
		} else if (current.w == 0.0) {
			color = previous.rgb;
		}

		if (previous.w == 0.0 && current.w == 0.0) inpainting = 1.0;

		float4 previous_of = sample_source(false, uv + of.mv);
		float4 current_of = sample_source(true, uv - of.mv);
		float of_t = previous_of.w > 0.0 && current_of.w > 0.0 ? 0.5 : previous_of.w > 0.0 ? 0.0 : 1.0;
		float3 of_color = lerp(previous_of.rgb, current_of.rgb, of_t);
		float disoccluded = clamp(1.0 - min(disocclusion.x, disocclusion.y), 0.0, 1.0);
		float of_similarity = normalized_dot3(previous_of.rgb, current_of.rgb);
		float game_similarity = lerp(max(FI_EPSILON, normalized_dot3(previous.rgb, current.rgb)), 1.0, disoccluded);
		float game_bias = clamp(game_similarity / max(FI_EPSILON, of_similarity), 0.0, 1.0);
		game_bias = lerp(game_bias, 1.0, float(frames_since_reset < 10u || compute.optical_flow == 0));
		color = lerp(of_color, color, game_bias);
		interpolated[p] = float4(color, inpainting);
	}
]]
local COLOR_PYRAMID_IMAGES = {
	{Name = "interpolated", Format = "rgba16f", Access = "readonly"},
	{Name = "source_mip", Format = "rgba16f", Access = "readonly"},
	{Name = "target_mip", Format = "rgba16f", Access = "writeonly"},
}
local COLOR_PYRAMID_DECLARATIONS = [[
]]
local COLOR_PYRAMID_SHADER = [[
	float4 load_source(int2 p) {
		if (compute.mode == 0) {
			if (!on_screen(p, display_size())) return float4(0.0);

			float4 c = interpolated[p];
			return float4(c.rgb, clamp(1.0 - c.w, 0.0, 1.0));
		}

		if (!on_screen(p, image_size(source_mip))) return float4(0.0);

		return source_mip[p];
	}

	void main() {
		int2 p = int2(thread_id.xy);

		if (!on_screen(p, image_size(target_mip))) return;

		float4 v[4];
		float sum = 0.0;

		for (int i = 0; i < 4; i++) {
			v[i] = load_source(p * 2 + BILINEAR_OFFSETS[i]);
			sum += v[i].w;
		}

		target_mip[p] = sum == 0.0 ? float4(0.0) : (v[0] * v[0].w + v[1] * v[1].w + v[2] * v[2].w + v[3] * v[3].w) / sum;
	}
]]
local INPAINTING_IMAGES = {
	{Name = "interpolated", Format = "rgba16f"},
}
local INPAINTING_DECLARATIONS = [[
]]
local INPAINTING_SHADER = [[
	float4 inpainting_level(float2 uv, int mip, int2 size) {
		bilinear(uv, size);
		float4 color = float4(0.0);

		for (int i = 0; i < 4; i++) {
			int2 q = bilinear_base + BILINEAR_OFFSETS[i];

			if (on_screen(q, size)) {
				float4 s = fetch_texel(TEXTURE(fi.color_pyramid_tex), q, mip);
				float w = bilinear_weights[i] * float(s.w > 0.0);
				color += float4(s.rgb * w, w);
			}
		}

		return color;
	}

	void main() {
		int2 p = int2(thread_id.xy);
		int2 size = display_size();

		if (!on_screen(p, size)) return;

		float4 interpolated_color = interpolated[p];

		if (interpolated_color.w <= FI_EPSILON) return;

		float2 uv = (float2(p) + 0.5) / float2(size);
		float4 sum = float4(0.0);
		int2 mip_size = size;

		for (int mip = 0; mip < min(10, fi.color_pyramid_mips); mip++) {
			mip_size /= 2;
			float4 c = inpainting_level(uv, mip, mip_size);

			if (c.w > 0.0) sum += float4(c.rgb / c.w, 1.0) * pow(1.0 - float(mip) / 10.0, 3.0) * c.w;
		}

		float3 inpainted = sum.w > 0.0 ? sum.rgb / sum.w : interpolated_color.rgb;
		interpolated[p] = float4(lerp(interpolated_color.rgb, inpainted, interpolated_color.w), 1.0);
	}
]]

local function storage_texture(name, width, height, format, mips)
	local texture = Texture.New{
		width = width,
		height = height,
		format = format,
		mip_map_levels = mips or 1,
		image = {
			usage = {"storage", "sampled", "transfer_dst"},
			properties = "device_local",
		},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "nearest",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	texture:SetDebugName("frame generation " .. name)
	return texture
end

local function pyramid(name, width, height)
	width, height = math.max(1, math.floor(width / 2)), math.max(1, math.floor(height / 2))
	local mips = 1

	while math.max(math.floor(width / 2 ^ mips), math.floor(height / 2 ^ mips)) >= 1 do
		mips = mips + 1
	end

	local texture = storage_texture(name, width, height, "r16g16b16a16_sfloat", mips)
	local views = {}

	for mip = 0, mips - 1 do
		views[mip + 1] = texture:GetImage():CreateView{
			format = "r16g16b16a16_sfloat",
			base_mip_level = mip,
			level_count = 1,
			aspect = "color",
		}
	end

	return texture, views
end

local function ensure_resources(scene)
	local render_size = render3d.GetRenderSize()
	local display = scene:GetSize()

	if
		resources.render_width == render_size.x and
		resources.render_height == render_size.y and
		resources.display_width == display.x and
		resources.display_height == display.y
	then
		return
	end

	render.GetDevice():WaitIdle()

	for _, value in pairs(resources) do
		if type(value) == "table" and value.Remove then value:Remove() end
	end

	table.clear(resources)
	local rw, rh, dw, dh = render_size.x, render_size.y, display.x, display.y
	resources.render_width, resources.render_height = rw, rh
	resources.display_width, resources.display_height = dw, dh
	resources.dilated_depth = storage_texture("dilated depth", rw, rh, "r32_sfloat")
	resources.dilated_motion = storage_texture("dilated motion", rw, rh, "r16g16_sfloat")
	resources.prev_depth = storage_texture("previous depth", rw, rh, "r32_uint")
	resources.interp_depth = storage_texture("interpolated depth", rw, rh, "r32_uint")
	resources.game_x = storage_texture("game field x", rw, rh, "r32_uint")
	resources.game_y = storage_texture("game field y", rw, rh, "r32_uint")
	resources.disocclusion = storage_texture("disocclusion", rw, rh, "r16g16_sfloat")
	resources.game_pyramid, resources.game_pyramid_views = pyramid("game pyramid", rw, rh)
	resources.interpolated = storage_texture("interpolated", dw, dh, "r16g16b16a16_sfloat")
	resources.color_pyramid, resources.color_pyramid_views = pyramid("color pyramid", dw, dh)
	resources.history = storage_texture("history", dw, dh, scene:GetFormat())
	resources.of_width = math.max(1, math.floor(dw / optical_flow.BLOCK_SIZE))
	resources.of_height = math.max(1, math.floor(dh / optical_flow.BLOCK_SIZE))
	resources.of_x = storage_texture("optical flow field x", resources.of_width, resources.of_height, "r32_uint")
	resources.of_y = storage_texture("optical flow field y", resources.of_width, resources.of_height, "r32_uint")
	resources.counter = storage_texture("frames since reset", 1, 1, "r32_uint")
	state.history_valid = false
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
end

local function dispatch(cmd, name, slot, images, width, height)
	local pipeline = compute[name]

	for i, image in ipairs(images) do
		pipeline:UpdateDescriptorSet(
			"storage_image",
			slot,
			pipeline:GetBindingIndex(pipeline.config.StorageImages[i].Name),
			0,
			image.GetView and image:GetView() or image
		)
	end

	pipeline:UploadConstants()
	pipeline.pipeline:DispatchForSize(cmd, width, height, 1, slot, pipeline.dynamic_offsets)
	barrier(cmd)
end

local function build_pyramid(cmd, name, slot, views, first_images)
	local images = {}

	for i, image in ipairs(first_images) do
		images[i] = image
	end

	for mip = 1, #views do
		state.mode = mip == 1 and 0 or 1
		state.mip = mip - 1
		images[#first_images + 1] = views[math.max(mip - 1, 1)]
		images[#first_images + 2] = views[mip]
		local width = math.max(1, math.floor(resources[name .. "_width"] / 2 ^ mip))
		local height = math.max(1, math.floor(resources[name .. "_height"] / 2 ^ mip))
		dispatch(cmd, name, slot + mip, images, width, height)
	end

	state.mode, state.mip = 0, 0
end

local function interpolate(cmd, scene)
	get_compute("clear", CLEAR_IMAGES, CLEAR_DECLARATIONS, CLEAR_SHADER)
	get_compute("dilate", DILATE_IMAGES, DILATE_DECLARATIONS, DILATE_SHADER)
	get_compute(
		"interp_depth",
		INTERP_DEPTH_IMAGES,
		INTERP_DEPTH_DECLARATIONS,
		INTERP_DEPTH_SHADER
	)
	get_compute("game_field", GAME_FIELD_IMAGES, GAME_FIELD_DECLARATIONS, GAME_FIELD_SHADER)
	get_compute(
		"game_pyramid",
		GAME_PYRAMID_IMAGES,
		GAME_PYRAMID_DECLARATIONS,
		GAME_PYRAMID_SHADER
	)
	get_compute(
		"disocclusion",
		DISOCCLUSION_IMAGES,
		DISOCCLUSION_DECLARATIONS,
		DISOCCLUSION_SHADER
	)
	get_compute("setup", SETUP_IMAGES, SETUP_DECLARATIONS, SETUP_SHADER)
	get_compute(
		"of_vector_field",
		OF_VECTOR_FIELD_IMAGES,
		OF_VECTOR_FIELD_DECLARATIONS,
		OF_VECTOR_FIELD_SHADER
	)
	get_compute(
		"interpolation",
		INTERPOLATION_IMAGES,
		INTERPOLATION_DECLARATIONS,
		INTERPOLATION_SHADER
	)
	get_compute(
		"color_pyramid",
		COLOR_PYRAMID_IMAGES,
		COLOR_PYRAMID_DECLARATIONS,
		COLOR_PYRAMID_SHADER
	)
	get_compute("inpainting", INPAINTING_IMAGES, INPAINTING_DECLARATIONS, INPAINTING_SHADER)
	local r = resources
	local base = ((render.GetCurrentFrame() or 1) - 1) % MAX_FRAMES * SLOTS_PER_FRAME + 1
	local rw, rh, dw, dh = r.render_width, r.render_height, r.display_width, r.display_height
	r.game_pyramid_width, r.game_pyramid_height = rw, rh
	r.color_pyramid_width, r.color_pyramid_height = dw, dh

	for _, texture in ipairs{
		r.dilated_depth,
		r.dilated_motion,
		r.prev_depth,
		r.interp_depth,
		r.game_x,
		r.game_y,
		r.disocclusion,
		r.game_pyramid,
		r.interpolated,
		r.color_pyramid,
		r.counter,
		r.of_x,
		r.of_y,
		optical_flow.GetSceneChangeOutput(),
		optical_flow.GetFlow(),
	} do
		render.TransitionResourceToComputeStorage(texture, {cmd = cmd, srcStage = "all_commands", srcAccess = "memory_read"})
	end

	render.TransitionResourceToShaderRead(scene, {cmd = cmd, srcStage = "all_commands"})
	render.TransitionResourceToShaderRead(r.history, {cmd = cmd, srcStage = "all_commands"})
	state.blurred_motion = render3d.pipelines.motion_blur and
		render3d.pipelines.motion_blur.is_enabled() and
		render3d.pipelines.motion_blur:GetFramebuffer():GetAttachment("blurred_motion") or
		nil

	if state.blurred_motion then
		render.TransitionResourceToShaderRead(state.blurred_motion, {cmd = cmd, srcStage = "all_commands"})
	end

	render.TransitionResourceToShaderRead(gbuffer_layout.GetDepthTexture(), {cmd = cmd, srcStage = "all_commands"})

	if render3d.velocity_enabled:Get() then
		render.TransitionResourceToShaderRead(gbuffer_layout.GetTexture("velocity"), {cmd = cmd, srcStage = "all_commands"})
	end

	state.mode, state.mip = 0, 0
	dispatch(
		cmd,
		"setup",
		base,
		{r.counter, r.of_x, r.of_y, optical_flow.GetSceneChangeOutput()},
		r.of_width,
		r.of_height
	)

	if state.optical_flow then
		dispatch(
			cmd,
			"of_vector_field",
			base,
			{optical_flow.GetFlow(), r.of_x, r.of_y},
			r.of_width,
			r.of_height
		)
	end

	dispatch(
		cmd,
		"clear",
		base,
		{r.prev_depth, r.interp_depth, r.game_x, r.game_y, r.disocclusion},
		rw,
		rh
	)
	dispatch(cmd, "dilate", base, {r.dilated_depth, r.dilated_motion, r.prev_depth}, rw, rh)
	dispatch(
		cmd,
		"interp_depth",
		base,
		{r.dilated_depth, r.dilated_motion, r.interp_depth},
		rw,
		rh
	)
	dispatch(
		cmd,
		"game_field",
		base,
		{r.dilated_depth, r.dilated_motion, r.game_x, r.game_y},
		rw,
		rh
	)
	build_pyramid(cmd, "game_pyramid", base, r.game_pyramid_views, {r.game_x, r.game_y})
	-- the pyramid is read through the bindless set, whose descriptors expect a shader read layout
	render.TransitionResourceToShaderRead(r.game_pyramid, {cmd = cmd, srcStage = "compute", srcAccess = "shader_write"})
	dispatch(
		cmd,
		"disocclusion",
		base,
		{
			r.dilated_depth,
			r.prev_depth,
			r.interp_depth,
			r.game_x,
			r.game_y,
			r.disocclusion,
		},
		rw,
		rh
	)
	render.TransitionResourceToShaderRead(r.disocclusion, {cmd = cmd, srcStage = "compute", srcAccess = "shader_write"})
	dispatch(
		cmd,
		"interpolation",
		base,
		{r.game_x, r.game_y, r.interpolated, r.of_x, r.of_y, r.counter},
		dw,
		dh
	)
	build_pyramid(cmd, "color_pyramid", base + 16, r.color_pyramid_views, {r.interpolated})
	render.TransitionResourceToShaderRead(r.color_pyramid, {cmd = cmd, srcStage = "compute", srcAccess = "shader_write"})
	dispatch(cmd, "inpainting", base, {r.interpolated}, dw, dh)
	render.TransitionResourceToShaderRead(r.interpolated, {cmd = cmd, srcStage = "compute", srcAccess = "shader_write"})
end

local function get_compose_pipeline(format)
	if compose_pipelines[format] then return compose_pipelines[format] end

	compose_pipelines[format] = EasyPipelineGraphics.New{
		Name = "frame_generation_compose",
		DontCreateFramebuffers = true,
		ColorFormat = {{format, {"color", "rgba"}}},
		RasterizationSamples = "1",
		Blend = false,
		Fragment = {
			PushConstants = {
				{
					Name = "compose_data",
					Block = {
						{"scene_tex", "int"},
						{"ui_tex", "int"},
						{"rect", "vec4"},
					},
					Write = function(self, block)
						block.scene_tex = self:GetTextureIndex(state.compose_source)
						block.ui_tex = self:GetTextureIndex(state.ui)
						local rect = render3d.GetPresentRect()
						block.rect[0] = rect and rect.x or 0
						block.rect[1] = rect and rect.y or 0
						block.rect[2] = rect and rect.w or 0
						block.rect[3] = rect and rect.h or 0
						return block
					end,
				},
			},
			Shader = [[
				void main() {
					int2 pixel = int2(frag_position.xy);
					float3 scene = float3(0.0);

					if (compose_data.rect.z <= 0.0) {
						scene = fetch_texel(TEXTURE(compose_data.scene_tex), pixel, 0).rgb;
					} else {
						float2 at = (frag_position.xy - compose_data.rect.xy) / compose_data.rect.zw;

						if (at.x >= 0.0 && at.y >= 0.0 && at.x < 1.0 && at.y < 1.0) {
							scene = TEXTURE(compose_data.scene_tex).SampleLevel(at, 0.0).rgb;
						}
					}

					float4 ui = fetch_texel(TEXTURE(compose_data.ui_tex), pixel, 0);
					set_color(float4(scene * (1.0 - ui.a) + ui.rgb, 1.0));
				}
			]],
		},
	}
	return compose_pipelines[format]
end

local function compose(cmd, target, source)
	local size = target:GetSize()
	state.compose_source = source
	render.TransitionResourceTo(
		target:GetImage(),
		"color_attachment_optimal",
		{
			cmd = cmd,
			srcStage = "all_commands",
			srcAccess = "none",
			dstStage = "color_attachment_output",
			dstAccess = "color_attachment_write",
		}
	)
	cmd:BeginRendering{
		color_image_view = target:GetView(),
		w = size.x,
		h = size.y,
		load_op = "dont_care",
	}
	get_compose_pipeline(target:GetFormat()):Draw(cmd)
	cmd:EndRendering()
end

function frame_generation.Compose(cmd, ui, generated, real)
	local scene = look.GetOutputTexture() or
		render3d.pipelines.blit_compute:GetFramebuffer():GetAttachment("color")
	ensure_resources(scene)
	state.scene = scene
	state.ui = ui
	local present_generated = state.history_valid and not state.camera_cut

	if present_generated then
		state.frames_since_reset = state.frames_since_reset + 1
	else
		state.frames_since_reset = 0
	end

	gpu_timing.BeginScope(cmd, "frame_generation")
	render.TransitionResourceToShaderRead(scene, {cmd = cmd, srcStage = "all_commands"})
	state.optical_flow = use_optical_flow:Get()

	if state.optical_flow then
		optical_flow.Dispatch(cmd, scene, not present_generated)
	else
		optical_flow.EnsureResources(scene)
	end

	if present_generated then interpolate(cmd, scene) end

	gpu_timing.EndScope(cmd, "frame_generation")
	render.TransitionResourceToShaderRead(scene, {cmd = cmd, srcStage = "all_commands"})
	render.TransitionResourceToShaderRead(ui, {cmd = cmd, srcStage = "color_attachment_output"})

	if present_generated then compose(cmd, generated, resources.interpolated) end

	compose(cmd, real, scene)
	render.TransitionResourceTo(
		scene:GetImage(),
		"transfer_src_optimal",
		{cmd = cmd, srcStage = "all_commands", dstStage = "transfer"}
	)
	render.TransitionResourceTo(
		resources.history:GetImage(),
		"transfer_dst_optimal",
		{cmd = cmd, srcStage = "all_commands", dstStage = "transfer"}
	)
	local size = scene:GetSize()
	cmd:CopyImageToImage{
		src_image = scene:GetImage(),
		dst_image = resources.history:GetImage(),
		width = size.x,
		height = size.y,
	}
	state.history_valid = true
	state.scene = nil
	state.ui = nil
	return present_generated
end

-- the frame's matrices, taken before render3d replaces its previous camera with this frame's at the end of Draw
function frame_generation.CaptureCamera()
	local camera = render3d.GetCamera()
	local projection = camera:BuildProjectionMatrix()
	local inverse_projection = projection:GetInverse(state.inv_projection)
	local clip_to_world = inverse_projection:GetMultiplied(camera:BuildViewMatrix():GetInverse())
	local previous = render3d.GetPreviousViewMatrix():GetMultiplied(render3d.GetPreviousProjectionMatrix())
	clip_to_world:GetMultiplied(previous, state.reproject)
	state.view_scale = camera:GetScale()
	local tan_y = math.tan(camera:GetFOV() / 2)
	local viewport = camera:GetViewport()
	local tan_x = tan_y * viewport.w / viewport.h
	state.kfov = math.sqrt(1 + tan_x * tan_x + tan_y * tan_y)
	state.camera_cut = render3d.IsCameraCut()
end

event.AddListener("PreRenderPass", "frame_generation", function()
	if not render.target:GetFramePacer() or not render3d.IsReady() then return end

	frame_generation.CaptureCamera()
end)

function frame_generation.GetDebugTextures()
	return resources.history, resources.interpolated
end

function frame_generation.IsEnabled()
	return render.target:GetFramePacer() ~= nil
end

pvars.StartGroup("Rendering", "Frame generation", {store = false})
local enabled = pvars.Setup2{
	key = "r_frame_generation",
	default = false,
	help = "present a frame generated between every two rendered ones (fsr3's frame interpolation), paced to the middle of the rendered frame time by a present thread, which doubles the presented frame rate at the cost of half a rendered frame of latency. the 2d ui is drawn once per rendered frame on its own layer and composited over both",
	callback = function(value)
		if not render3d.IsReady() then return end

		state.history_valid = false
		render.target:SetFrameGeneration(value and frame_generation.Compose or nil)
	end,
}
use_optical_flow = pvars.Setup2{
	key = "r_frame_generation_optical_flow",
	default = true,
	help = "also follow motion the motion vectors miss (moving shadows and lighting, reflections, animated textures, particles) with fsr3's optical flow over the presented images. off saves its block matching and trusts the motion vectors everywhere",
}
pvars.EndGroup()

event.AddListener("Render3DInitialized", "frame_generation", function()
	if enabled:Get() then
		render.target:SetFrameGeneration(frame_generation.Compose)
	end
end)

return frame_generation
