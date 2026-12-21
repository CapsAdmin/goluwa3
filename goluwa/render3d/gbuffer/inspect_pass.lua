local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local gbuffer_inspect = import("goluwa/render3d/gbuffer/inspect.lua")
local entries = gbuffer_inspect.GetEntries()
local entry_glsl = {}
local target_glsl = {}

for _, entry in ipairs(entries) do
	entry_glsl[#entry_glsl + 1] = string.format("if (index == %d) return %s;", entry.index, entry.glsl)
end

local normal_indices = {}

for _, entry in ipairs(entries) do
	if entry.field and entry.field.kind == "octa" then
		normal_indices[#normal_indices + 1] = "index == " .. entry.index
	end
end

for i, target in ipairs(gbuffer_layout.targets) do
	target_glsl[#target_glsl + 1] = string.format(
		"if (index == %d) return gbuffer_fetch_nearest(GBUFFER.%s_tex, pixel);",
		i - 1,
		target.texture
	)
end

local shader = gbuffer_layout.GetDecodeGLSL("debug_data") .. (
		[[
	float gbuffer_view_distance(int2 pixel) {
		float depth = gbuffer_depth(pixel);
		float2 ndc = (float2(pixel) + 0.5) / debug_data.render_size * 2.0 - 1.0;
		float4 view_position = mul(float4(ndc, depth, 1.0), debug_data.inv_projection);
		return length(view_position.xyz / view_position.w);
	}

	float4 inspect_translucent_sample(int2 pixel) {
		if (debug_data.translucent_motion_tex == -1) return float4(0.0);

		return fetch_texel(TEXTURE(debug_data.translucent_motion_tex), pixel, 0);
	}

	float2 inspect_velocity(int2 pixel) {
		float2 motion = gbuffer_fetch_nearest(debug_data.velocity_tex, pixel).rg;
		float4 translucent = inspect_translucent_sample(pixel);

		if (translucent.b > 0.5) motion = translucent.rg / translucent.b;

		return motion;
	}

	float3 inspect_translucent_velocity(int2 pixel) {
		float4 translucent = inspect_translucent_sample(pixel);

		if (translucent.b <= 0.0) return float3(0.0);

		return float3(abs(translucent.rg / translucent.b) * 200.0, min(translucent.b, 1.0));
	}

	float3 inspect_entry(int index, int2 pixel) {
		if (index != %d && index != %d && gbuffer_depth(pixel) == 0.0) return float3(0.06);

		%s
		return float3(0.0);
	}

	bool inspect_is_normal(int index) {
		return %s;
	}

	int inspect_nth_entry(int n) {
		int seen = 0;

		for (int i = 0; i < 64; i++) {
			int bits = i < 32 ? debug_data.mask_low : debug_data.mask_high;

			if (((bits >> (i %% 32)) & 1) != 0) {
				if (seen == n) return i;

				seen++;
			}
		}

		return -1;
	}

	float4 inspect_target(int index, int2 pixel) {
		%s
		return float4(0.0);
	}

	void main() {
		if (!pass_init()) return;
		int2 pixel = pass_pixel;
		float3 shown = float3(0.0);

		if (debug_data.mode == %d || debug_data.mode == %d) {
			int count = debug_data.count;
			int columns = max(int(ceil(sqrt(float(count)))), 1);
			int rows = (count + columns - 1) / columns;
			float2 cell = debug_data.render_size / float2(float(columns), float(rows));
			int2 tile = int2(pass_coord / cell);
			int index = tile.y * columns + tile.x;

			if (index < count) {
				float2 local = (pass_coord - float2(tile) * cell) / cell;
				int2 sample_pixel = int2(local * debug_data.render_size);

				if (debug_data.mode == %d) {
					shown = inspect_target(index, sample_pixel).rgb;
				} else {
					int entry = inspect_nth_entry(index);
					shown = entry >= 0 ? inspect_entry(entry, sample_pixel) : float3(0.0);
				}

				if (min(min(local.x, local.y), min(1.0 - local.x, 1.0 - local.y)) < 0.004) shown = float3(0.0);
			}
		} else if (debug_data.mode == %d) {
			shown = inspect_entry(debug_data.index, pixel);

			if (inspect_is_normal(debug_data.index)) {
				float radius = debug_data.render_size.y * 0.1;
				float2 offset = float2(debug_data.render_size.x - radius * 1.4, debug_data.render_size.y - radius * 1.4);
				float2 d = (pass_coord - offset) / radius;
				d.y = -d.y;
				float len = length(d);

				if (len < 1.0) {
					float3 view_normal = float3(d, sqrt(1.0 - len * len));
					float3 sphere = debug_data.normal_source == 2 ? view_normal : normalize(mul(view_normal, float3x3(debug_data.inv_view)));
					shown = sphere * 0.5 + 0.5;
				} else if (len < 1.04) {
					shown = float3(0.0);
				}
			}
		} else {
			float4 raw = inspect_target(debug_data.index, pixel);

			if (debug_data.channel == 0) shown = raw.rgb;
			else shown = float3(raw[debug_data.channel - 1]);
		}

		set_color(float4(shown, 1.0));
	}
]]
	):format(
		gbuffer_inspect.GetEntry("depth").index,
		gbuffer_inspect.GetEntry("translucent_velocity").index,
		(table.concat(entry_glsl, "\n\t\t"):gsub("GBUFFER%.", "debug_data.")),
		table.concat(normal_indices, " || "),
		(table.concat(target_glsl, "\n\t\t"):gsub("GBUFFER%.", "debug_data.")),
		gbuffer_inspect.SHEET,
		gbuffer_inspect.TARGETS,
		gbuffer_inspect.TARGETS,
		gbuffer_inspect.FIELD
	)
return RenderPass.RegisterPass{
	Name = "gbuffer_inspect",
	ShouldDraw = function()
		return gbuffer_inspect.IsActive()
	end,
	Pipelines = {
		{
			Name = "gbuffer_inspect",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			Resolution = "internal",
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "debug_data",
					Block = {
						render3d.camera_block,
						gbuffer_layout.block,
						{"mode", "int"},
						{"index", "int"},
						{"channel", "int"},
						{"normal_source", "int"},
						{"mask_low", "int"},
						{"mask_high", "int"},
						{"count", "int"},
						{"translucent_motion_tex", "int"},
					},
					Write = function(self, block)
						block.translucent_motion_tex = render3d.IsPassEnabled("translucent") and
							self:GetTextureIndex(render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("motion")) or
							-1
						block.mode = gbuffer_inspect.GetMode()
						block.index = gbuffer_inspect.GetMode() == gbuffer_inspect.TARGET and
							gbuffer_inspect.GetTargetIndex() or
							gbuffer_inspect.GetEntryIndex()
						block.channel = gbuffer_inspect.GetChannelIndex()
						block.normal_source = gbuffer_inspect.GetNormalSourceIndex()
						block.mask_low, block.mask_high, block.count = gbuffer_inspect.GetTileMask()
						return block
					end,
				},
			},
			Shader = shader,
		},
	},
}
