local screen_reconstruct = {}

function screen_reconstruct.GetWorldPosGLSL(block_name, options)
	options = options or {}
	local function_name = options.function_name or "get_world_pos"
	local uv_expr = options.uv_expr or "in_uv"
	local depth_name = options.depth_name or "depth"
	return (
		[[
			float3 %s(float %s) {
				float4 clip_pos = float4(%s * 2.0 - 1.0, %s, 1.0);
				float4 view_pos = mul(clip_pos, %s.inv_projection);
				view_pos /= view_pos.w;
				return (mul(view_pos, %s.inv_view)).xyz;
			}
	]]
	):format(function_name, depth_name, uv_expr, depth_name, block_name, block_name)
end

function screen_reconstruct.GetWorldPosFromUVGLSL(block_name, options)
	options = options or {}
	local function_name = options.function_name or "get_world_pos"
	local uv_name = options.uv_name or "uv"
	local depth_name = options.depth_name or "depth"
	return (
		[[
			float3 %s(float2 %s, float %s) {
				float4 clip_pos = float4(%s * 2.0 - 1.0, %s, 1.0);
				float4 view_pos = mul(clip_pos, %s.inv_projection);
				view_pos /= view_pos.w;
				return (mul(view_pos, %s.inv_view)).xyz;
			}
	]]
	):format(function_name, uv_name, depth_name, uv_name, depth_name, block_name, block_name)
end

function screen_reconstruct.GetViewPosGLSL(block_name)
	return (
		[[
			float3 get_view_pos(float2 uv, float depth) {
				float4 view_pos = mul(float4(uv * 2.0 - 1.0, depth, 1.0), %s.inv_projection);
				return view_pos.xyz / view_pos.w;
			}
	]]
	):format(block_name)
end

function screen_reconstruct.GetViewDepthGLSL(block_name)
	return (
		[[
			float get_view_depth(float2 uv, float depth) {
				float4 view_pos = mul(float4(uv * 2.0 - 1.0, depth, 1.0), %s.inv_projection);
				return -view_pos.z / view_pos.w;
			}
	]]
	):format(block_name)
end

function screen_reconstruct.GetWorldRayGLSL(block_name, options)
	options = options or {}
	local function_name = options.function_name or "get_world_ray"
	local uv_expr = options.uv_expr or "in_uv"
	return (
		[[
			float3 %s() {
				float4 clip_pos = float4(%s * 2.0 - 1.0, 0.0, 1.0);
				float4 view_pos = mul(clip_pos, %s.inv_projection);
				view_pos /= view_pos.w;
				return normalize(mul(view_pos.xyz, float3x3(%s.inv_view)));
			}
	]]
	):format(function_name, uv_expr, block_name, block_name)
end

function screen_reconstruct.GetViewRayFromUVGLSL(block_name, options)
	options = options or {}
	local function_name = options.function_name or "get_view_ray"
	local uv_name = options.uv_name or "uv"
	return (
		[[
			float3 %s(float2 %s) {
				float4 near_clip_pos = float4(%s * 2.0 - 1.0, 1.0, 1.0);
				float4 far_clip_pos = float4(%s * 2.0 - 1.0, 0.0, 1.0);
				float4 near_view_pos = mul(near_clip_pos, %s.inv_projection);
				float4 far_view_pos = mul(far_clip_pos, %s.inv_projection);
				near_view_pos /= near_view_pos.w;
				far_view_pos /= far_view_pos.w;
				float3 view_dir = far_view_pos.xyz - near_view_pos.xyz;
				return normalize(mul(view_dir, float3x3(%s.inv_view)));
			}
	]]
	):format(function_name, uv_name, uv_name, uv_name, block_name, block_name, block_name)
end

function screen_reconstruct.GetGeometricNormalGLSL(block_name, options)
	options = options or {}
	local function_name = options.function_name or "get_geometric_normal"
	local world_pos_function = options.world_pos_function or "get_world_pos_at"
	return (
		[[
			float3 %s(int2 p, float3 world_pos, float depth, float3 V) {
				float3 fallback = normalize(gbuffer_geometric_normal(p));
				fallback = dot(fallback, V) < 0.0 ? -fallback : fallback;
				int2 depth_size = texture_size(TEXTURE(%s.depth_tex), 0);
				int2 max_p = depth_size - 1;
				float2 texel = 1.0 / float2(depth_size);
				float3 steps[2];

				for (int axis = 0; axis < 2; axis++) {
					int2 o = axis == 0 ? int2(1, 0) : int2(0, 1);
					int2 p1 = clamp(p + o, int2(0), max_p);
					int2 n1 = clamp(p - o, int2(0), max_p);
					float d1 = fetch_texel(TEXTURE(%s.depth_tex), p1, 0).r;
					float d2 = fetch_texel(TEXTURE(%s.depth_tex), clamp(p + 2 * o, int2(0), max_p), 0).r;
					float e1 = fetch_texel(TEXTURE(%s.depth_tex), n1, 0).r;
					float e2 = fetch_texel(TEXTURE(%s.depth_tex), clamp(p - 2 * o, int2(0), max_p), 0).r;
					float positive_error = abs(2.0 * d1 - d2 - depth);
					float negative_error = abs(2.0 * e1 - e2 - depth);
					bool positive = positive_error < negative_error;

					if (min(positive_error, negative_error) > 0.25 * abs((positive ? d1 : e1) - depth) + 4e-7 * depth) return fallback;

					steps[axis] = positive ?
						%s((float2(p1) + 0.5) * texel, d1) - world_pos :
						world_pos - %s((float2(n1) + 0.5) * texel, e1);
				}

				float3 n = cross(steps[0], steps[1]);
				float len_sq = dot(n, n);

				if (len_sq < 1e-20) return fallback;

				n *= rsqrt(len_sq);
				n = dot(n, V) < 0.0 ? -n : n;
				return dot(n, fallback) < 0.5 ? fallback : n;
			}
	]]
	):format(
		function_name,
		block_name,
		block_name,
		block_name,
		block_name,
		block_name,
		world_pos_function,
		world_pos_function
	)
end

return screen_reconstruct
