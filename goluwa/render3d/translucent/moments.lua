local render3d = import("goluwa/render3d/render3d.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local translucent_moments = {}
translucent_moments.GLSL = [[
	#ifndef TRANSLUCENT_MOMENTS_GLSL
	#define TRANSLUCENT_MOMENTS_GLSL
	struct TranslucentDepthRange_t { uint bits[2]; }; typealias TranslucentDepthRange = Ptr<TranslucentDepthRange_t>;

	float2 moments_depth_warp(uint64_t range, float4 limits) {
		float near = limits.x;
		float far = limits.y;

		if (range != 0ul) {
			TranslucentDepthRange gpu = TranslucentDepthRange(range);
			near = min(near, asfloat(gpu.bits[0]));
			far = max(far, asfloat(gpu.bits[1]));
		}

		near = clamp(near, limits.z, limits.w);
		far = max(min(far, limits.w), near * 1.01);
		float scale = 2.0 / (log(far) - log(near));
		return float2(scale, -log(near) * scale - 1.0);
	}

	float moments_warp_depth(float distance, float2 warp) {
		return clamp(log(max(distance, 1e-4)) * warp.x + warp.y, -1.0, 1.0);
	}

	float moments_transmittance(float b0, float4 moments, float depth) {
		if (b0 < 0.00100050033) return 1.0;

		float4 b = lerp(moments / b0, float4(0.0, 0.375, 0.0, 0.375), 5e-7);
		float L21D11 = fma(-b.x, b.y, b.z);
		float D11 = fma(-b.x, b.x, b.y);
		float inv_D11 = 1.0 / D11;
		float L21 = L21D11 * inv_D11;
		float D22 = fma(-L21D11, L21, fma(-b.y, b.y, b.w));
		float3 c = float3(1.0, depth, depth * depth);
		c.y -= b.x;
		c.z -= b.y + L21 * c.y;
		c.y *= inv_D11;
		c.z /= D22;
		c.y -= L21 * c.z;
		c.x -= dot(c.yz, b.xy);
		float p = c.y / c.z;
		float q = c.x / c.z;
		float r = sqrt(p * p * 0.25 - q);
		float3 z = float3(depth, -p * 0.5 - r, -p * 0.5 + r);
		float3 f = float3(0.25, z.y < z.x ? 1.0 : 0.0, z.z < z.x ? 1.0 : 0.0);
		float f01 = (f.y - f.x) / (z.y - z.x);
		float f12 = (f.z - f.y) / (z.z - z.y);
		float f012 = (f12 - f01) / (z.z - z.x);
		float p0 = f01 - f012 * z.y;
		float p1 = p0 - f012 * z.x;
		p0 = f.x - p0 * z.x;
		return clamp(exp(-b0 * (p0 + b.x * p1 + b.y * f012)), 0.0, 1.0);
	}
	#endif
]]

function translucent_moments.WriteDepthRange(block)
	local camera = render3d.GetCamera()
	block.depth_range = scene_draw.GetTranslucentRangeAddress()
	block.depth_limits[0] = render3d.translucent_depth_near
	block.depth_limits[1] = render3d.translucent_depth_far
	block.depth_limits[2] = camera:GetNearZ()
	block.depth_limits[3] = camera:GetFarZ()
end

function translucent_moments.HasWork()
	return render3d.translucent_depth_far > 0 or
		scene_draw.GetTranslucentRangeAddress() ~= 0
end

function translucent_moments.GetTextures()
	local fb = render3d.pipelines.translucent_moments:GetFramebuffer()
	return fb:GetAttachment("b0"), fb:GetAttachment("moments")
end

translucent_moments.ADDITIVE = {
	blend = true,
	src_color_blend_factor = "one",
	dst_color_blend_factor = "one",
	color_blend_op = "add",
	src_alpha_blend_factor = "one",
	dst_alpha_blend_factor = "one",
	alpha_blend_op = "add",
}
translucent_moments.MULTIPLY = {
	blend = true,
	src_color_blend_factor = "zero",
	dst_color_blend_factor = "src_color",
	color_blend_op = "add",
	src_alpha_blend_factor = "zero",
	dst_alpha_blend_factor = "one",
	alpha_blend_op = "add",
}
return translucent_moments
