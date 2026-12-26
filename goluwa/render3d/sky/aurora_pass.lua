local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local Texture = import("goluwa/render/texture.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
-- draws the aurora (atmosphere.SetAurora) into a map of the sky above the horizon, an octahedron's upper half unfolded
-- into a square. A quarter of the map is drawn each frame and mixed into what is there, and every shader that sees
-- the sky reads it instead of marching through the curtains itself
local SIZE = 1024
local BLEND = 0.25
local drawn_config
local frame = 0

local function get_texture()
	if not atmosphere.aurora_texture then
		atmosphere.aurora_texture = Texture.New{
			width = SIZE,
			height = SIZE,
			format = "r16g16b16a16_sfloat",
			image = {usage = {"storage", "sampled"}},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		atmosphere.aurora_texture:SetDebugName("aurora")
	end

	return atmosphere.aurora_texture
end

return RenderPass.RegisterPass{
	Name = "aurora",
	Pipelines = {
		{
			Name = "aurora",
			ComputePass = true,
			IsEnabled = function()
				return atmosphere.IsEnabled() and atmosphere.GetAurora() ~= nil
			end,
			StorageImages = {
				{Name = "aurora_map", Format = "rgba16f", GetTexture = get_texture},
			},
			UniformBuffers = {
				{
					Name = "aurora_data",
					Block = {
						{"low", "vec4"},
						{"high", "vec4"},
						-- luminance, scale, coverage, angle
						{"look", "vec4"},
						{"phase", "float"},
						{"blend", "float"},
						{"frame", "int"},
					},
					Write = function(self, block)
						local config = atmosphere.GetAurora()

						if config ~= drawn_config then
							drawn_config = config
							frame = 0
						end

						local low, high = config.LowColor, config.HighColor
						block.low[0], block.low[1], block.low[2] = low.x, low.y, low.z
						block.low[3] = config.LowAltitude
						block.high[0], block.high[1], block.high[2] = high.x, high.y, high.z
						block.high[3] = config.HighAltitude
						block.look[0], block.look[1] = config.Luminance, config.Scale
						block.look[2], block.look[3] = config.Coverage, config.Angle
						block.phase = atmosphere.GetWindTime() * config.Speed
						-- all of the map is new after the first four frames
						block.blend = frame < 4 and 1 or BLEND
						block.frame = frame
						frame = frame + 1
						return block
					end,
				},
			},
			OnDraw = function(self, cmd, fb, frame_index, desc)
				self:UploadConstants()
				self.pipeline:DispatchForSize(cmd, SIZE / 2, SIZE / 2, 1, desc, self.dynamic_offsets)
			end,
			Shader = glsl_common.GetNoiseGLSL() .. [[
	static const float PLANET_RADIUS = ]] .. string.format("%.1f", atmosphere.PLANET_RADIUS) .. [[;

	float aurora_noise(float2 p) {
		float2 i = floor(p);
		float2 f = p - i;
		f = f * f * (3.0 - 2.0 * f);
		int2 c = int2(i);
		float a = pcg3d_unorm(uint3(uint2(c), 91u)).x;
		float b = pcg3d_unorm(uint3(uint2(c + int2(1, 0)), 91u)).x;
		float d = pcg3d_unorm(uint3(uint2(c + int2(0, 1)), 91u)).x;
		float e = pcg3d_unorm(uint3(uint2(c + int2(1, 1)), 91u)).x;
		return lerp(lerp(a, b, f.x), lerp(d, e, f.x), f.y);
	}

	// the mean of exp(-sharpness * |x|) from a to b
	float aurora_fold_mean(float a, float b, float sharpness) {
		if (abs(b - a) < 1e-4) return exp(-sharpness * abs(a));

		return (sign(b) * (1.0 - exp(-sharpness * abs(b))) - sign(a) * (1.0 - exp(-sharpness * abs(a)))) / (sharpness * (b - a));
	}

	// curtains that hang between two altitudes. They are folds of a slow noise, seen edge on where the noise crosses the
	// middle, with rays along them that a faster noise draws. A fold is thinner than a step, so what a step crosses of it
	// is integrated and its rays are read where it crosses
	float3 trace_aurora(float3 dir, int2 id) {
		if (dir.y < 0.01) return float3(0.0);

		static const int STEPS = 40;
		float low = aurora_data.low.w;
		float high = aurora_data.high.w;
		float phase = aurora_data.phase;
		float2 along = float2(cos(aurora_data.look.w), sin(aurora_data.look.w));
		float b = PLANET_RADIUS * dir.y;
		float3 sum = float3(0.0);
		float last_fold = 0.0;
		float last_along = 0.0;
		float last_height = 0.0;
		// where the steps meet shows as faint contour lines unless it differs between pixels and frames
		float shift = pcg3d_unorm(uint3(uint2(id), uint(aurora_data.frame))).x;

		for (int i = 0; i <= STEPS; i++) {
			// closer steps near the lower edge, where the light is
			float t = max(float(i) - shift, 0.0) / float(STEPS);
			float altitude = lerp(low, high, t * t);
			float reach = -b + sqrt(b * b + 2.0 * PLANET_RADIUS * altitude + altitude * altitude);
			float2 p = dir.xz * reach / aurora_data.look.y;
			p = float2(dot(p, along), dot(p, float2(-along.y, along.x))) + 512.0;
			float2 bend = float2(aurora_noise(p * float2(0.7, 0.9) + phase * 0.05), aurora_noise(p * float2(0.6, 0.8) + 37.0 - phase * 0.04));
			float2 q = p + (bend - 0.5) * 2.6;
			q.y += (aurora_noise(p * 3.1 + phase * 0.11) - 0.5) * 0.3;
			float fold = aurora_noise(q * float2(0.28, 1.15) + float2(phase * 0.03, 0.0)) * 2.0 - 1.0;

			if (i > 0) {
				float present = smoothstep(1.0 - aurora_data.look.z, 1.35 - aurora_data.look.z, aurora_noise(p * 0.45 + 11.0 + phase * 0.02) * 0.75 + bend.x * 0.25);

				if (present > 0.0) {
					float cross_at = last_fold * fold < 0.0 ? last_fold / (last_fold - fold) : (abs(fold) < abs(last_fold) ? 1.0 : 0.0);
					float x = lerp(last_along, q.x, cross_at);
					float h = lerp(last_height, t * t, cross_at);
					float rays = aurora_noise(float2(x * 9.0 + phase * 0.25, 3.0)) * 0.5 + aurora_noise(float2(x * 31.0 - phase * 0.4, 7.0)) * 0.3 + aurora_noise(float2(x * 83.0 + phase * 0.3, 13.0)) * 0.2;
					float curtain = aurora_fold_mean(last_fold, fold, 45.0) * 2.2 + aurora_fold_mean(last_fold, fold, 5.0) * 0.07;
					// rays that are brighter also reach higher
					float falloff = smoothstep(0.0, 0.02, h) * exp(-h * lerp(11.0, 1.2, smoothstep(0.15, 0.85, rays)));
					float weight = curtain * lerp(0.2, 1.8, rays * rays) * present * falloff * (t * t - last_height);
					sum += lerp(aurora_data.low.rgb, aurora_data.high.rgb, smoothstep(0.01, 0.4, h)) * weight;
				}
			}

			last_fold = fold;
			last_along = q.x;
			last_height = t * t;
		}

		// the path through the layer is longer near the horizon, but so is the air in front of it
		return sum * (aurora_data.look.x * 12.0 * smoothstep(0.01, 0.12, dir.y));
	}

	void main() {
		int2 half_id = int2(thread_id.xy);

		if (any(half_id >= image_size(aurora_map) / 2)) return;

		int part = aurora_data.frame & 3;
		int2 id = half_id * 2 + int2(part & 1, (part & 1) ^ (part >> 1));
		float2 q = (float2(id) + 0.5) / float2(image_size(aurora_map)) * 2.0 - 1.0;
		float2 p = float2(q.x + q.y, q.x - q.y) * 0.5;
		float3 dir = normalize(float3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y));
		aurora_map[id] = lerp(aurora_map[id], float4(trace_aurora(dir, id), 1.0), aurora_data.blend);
	}
			]],
		},
	},
}
