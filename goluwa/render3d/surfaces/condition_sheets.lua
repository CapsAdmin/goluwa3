local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local surface_conditions = import("goluwa/render3d/surfaces/conditions.lua")
local media = import("goluwa/render3d/media/media.lua")
local sheets = {}
sheets.name = "surface_condition_sheets"
sheets.PER_SITE = 4
sheets.SHEET_DEPTH = 0.5
sheets.OPACITY = media.GetOpacity("flame", sheets.SHEET_DEPTH)
sheets.GLOW = 0.35
local kinds = surface_conditions.kinds

function sheets.IsActive()
	return render3d.IsPassEnabled("translucent") and
		surface_conditions.GetSiteCount() > 0 and
		surface_conditions.GetSitesAddress() ~= 0
end

event.AddListener("PreDraw3DTranslucent", "surface_condition_sheets", function()
	if sheets.IsActive() then render3d.ExtendTranslucentDepthRange(0.1, 300) end
end)

local draw_block = {
	Name = "sheet_draw",
	Block = {
		render3d.camera_block,
		post_source.pre_exposure_block,
		{"b0_tex", "int"},
		{"moments_tex", "int"},
		{"depth_range", "uint64_t"},
		{"depth_limits", "vec4"},
		{"depth_tex", "int"},
		{"noise_tex", "int"},
		{"sites", "uint64_t"},
		{"site_header", "uint64_t"},
		{"time", "float"},
		{"wind", "vec3"},
		{
			"sheet_kinds",
			{
				{"height", "float"},
				{"width", "float"},
				{"lift", "float"},
				{"spread", "float"},
				{"count", "int"},
				{"value_index", "int"},
			},
			#kinds,
		},
	},
	Write = function(self, block)
		local b0, moments = translucent_moments.GetTextures()
		block.b0_tex = self:GetTextureIndex(b0)
		block.moments_tex = self:GetTextureIndex(moments)
		translucent_moments.WriteDepthRange(block)
		block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
		block.noise_tex = self:GetTextureIndex(surface_conditions.GetNoiseTexture())
		block.sites = surface_conditions.GetSitesAddress()
		block.site_header = surface_conditions.GetSiteHeaderAddress()
		block.time = surface_conditions.GetTime()
		atmosphere.GetWind():CopyToFloatPointer(block.wind)

		for _, kind in ipairs(kinds) do
			local entry = block.sheet_kinds[kind.index]
			local sheet = kind.sheet

			if sheet then
				entry.height = sheet.Height
				entry.width = sheet.Width
				entry.lift = sheet.Lift
				entry.spread = sheet.Spread
				entry.count = math.min(sheet.Count, sheets.PER_SITE)
				entry.value_index = sheet.Value
			else
				entry.count = 0
			end
		end

		return block
	end,
	UploadScope = "frame",
}
local vertex_outputs = {
	{"position", "vec3"},
	{"uv", "vec2"},
	{"value", "float"},
	{"seed", "float"},
	{"phase", "vec2"},
	{"kind", "float"},
	{"fade", "float"},
}

-- sites lie in a range per kind; every kind with sheets up to the last one that has sites is drawn over its whole
-- range, and the vertex stage drops the sites past the count the last step wrote
function sheets.GetInstanceCount()
	local last = -1

	for _, kind in ipairs(kinds) do
		if kind.sheet then
			local _, count = surface_conditions.GetKindSites(kind)

			if count > 0 then last = kind.index end
		end
	end

	return (last + 1) * surface_conditions.SITES_PER_KIND * sheets.PER_SITE
end

function sheets.Draw(pipeline, cmd)
	if not pipeline then return end

	pipeline:UploadConstants()
	cmd:Draw(4, sheets.GetInstanceCount(), 0, 0)
end

function sheets.BuildPasses()
	local functions = {}
	local cases = {}

	for _, kind in ipairs(kinds) do
		if kind.sheet then
			functions[#functions + 1] = string.format(
				"float4 %s_sheet(float2 uv, float value, float seed, float time) {\n%s\n}\n",
				kind.name,
				kind.sheet.glsl
			)
			cases[#cases + 1] = string.format(
				"case %du: result = %s_sheet(in_uv, in_value, in_seed, floored_mod(sheet_draw.time * in_phase.y + in_phase.x, 1000.0)); break;",
				kind.index,
				kind.name
			)
		end
	end

	local vertex = {
		Outputs = vertex_outputs,
		UniformBuffers = {draw_block},
		Shader = glsl_common.GetHashGLSL() .. surface_conditions.GetSitesGLSL() .. [[
					void main() {
						uint site_index = uint(instance_id) / ]] .. sheets.PER_SITE .. [[u;
						uint sheet = uint(instance_id) % ]] .. sheets.PER_SITE .. [[u;
						uint kind = site_index / SURFACE_CONDITION_SITES_PER_KIND;
						sheet_kinds_t k = sheet_draw.sheet_kinds[kind];
						bool live = site_index % SURFACE_CONDITION_SITES_PER_KIND < surface_condition_site_count(sheet_draw.site_header, kind);
						SurfaceConditionSite site = SurfaceConditionSites(sheet_draw.sites).s[live ? site_index : 0u];
						float value = live ? site.values[k.value_index] : 0.0;

						if (sheet >= uint(k.count) || value <= 0.002) {
							clip_position = float4(2.0, 2.0, 2.0, 1.0);
							out_position = float3(0.0);
							out_uv = float2(0.0);
							out_value = 0.0;
							out_seed = 0.0;
							out_phase = float2(0.0);
							out_kind = 0.0;
							out_fade = 0.0;
							return;
						}

						float3 r = pcg3d_unorm(uint3(site.kind_seed >> 4u, sheet, 51u));
						float3 up = float3(0.0, 1.0, 0.0);
						float3 base = site.position + site.normal * k.lift + float3(r.x - 0.5, 0.0, r.y - 0.5) * 2.0 * k.spread;
						float3 view_dir = normalize(base - sheet_draw.camera_position);
						float3 right = cross(view_dir, up);
						float side_on = length(right);
						right = side_on < 1e-3 ? float3x3(sheet_draw.inv_view)[0] : right / side_on;
						float3 axis = cross(right, view_dir);
						float height = k.height * lerp(0.75, 1.25, r.z) * (0.45 + 0.55 * value) * lerp(0.45, 1.0, side_on);
						float width = k.width * lerp(0.8, 1.2, frac(r.z * 7.31)) * (0.6 + 0.4 * value);
						float across = float(vertex_id & 1) * 2.0 - 1.0;
						float along = float(vertex_id >> 1);
						float3 lean = float3(sheet_draw.wind.x, 0.0, sheet_draw.wind.z) * 0.08 * height;
						float lean_length = length(lean);
						lean *= min(lean_length, height * 1.4) / max(lean_length, 1e-4);
						float3 position = base + right * across * width * 0.5 + axis * (along - 0.1) * height + lean * along;
						out_position = position;
						out_uv = float2(across, along);
						out_value = value;
						out_seed = frac(r.x * 13.1 + r.y * 7.7);
						float3 phase = pcg3d_unorm(uint3(site.kind_seed >> 4u, sheet, 77u));
						out_phase = float2(phase.x * 1000.0, lerp(0.75, 1.3, phase.y));
						out_kind = float(kind);
						out_fade = lerp(0.5, 1.0, side_on);
						clip_position = mul(float4(position, 1.0), mul(sheet_draw.view, sheet_draw.projection));
					}
				]],
	}
	local fragment_common = translucent_moments.GLSL .. glsl_common.GetBlackbodyGLSL() .. [[
		float4 sheet_noise(float2 uv) {
			return sample_texture(TEXTURE(sheet_draw.noise_tex), uv);
		}

		]] .. table.concat(functions, "\n") .. [[

		float4 sample_sheet(out float distance_to_fragment) {
			int2 pixel = int2(frag_position.xy);
			float depth = fetch_texel(TEXTURE(sheet_draw.depth_tex), pixel, 0).r;
			distance_to_fragment = distance(in_position, sheet_draw.camera_position);
			float soft = 1.0;

			if (depth > 0.0) {
				float2 uv = frag_position.xy / float2(sheet_draw.render_size);
				float4 view_pos = mul(float4(uv * 2.0 - 1.0, depth, 1.0), sheet_draw.inv_projection);
				soft = smoothstep(0.0, 0.6, length(view_pos.xyz / view_pos.w) - distance_to_fragment);
			}

			soft *= smoothstep(0.2, 0.8, distance_to_fragment) * in_fade;
			float4 result = float4(0.0);

			switch (uint(in_kind + 0.5)) {
				]] .. table.concat(cases, "\n") .. [[
			}

			return float4(result.rgb * soft, min(result.a * ]] .. string.format("%.3f", sheets.OPACITY) .. [[, 0.98) * soft);
		}
	]]
	local blend = {
		CullMode = "none",
		Blend = true,
		SrcColorBlendFactor = "one",
		DstColorBlendFactor = "one",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "one",
		DstAlphaBlendFactor = "one",
		AlphaBlendOp = "add",
		DepthTest = true,
		DepthWrite = false,
		DepthCompareOp = "greater_or_equal",
	}
	return {
		table.merge(
			{
				Name = "surface_condition_sheets_moments",
				DrawInPrerender = false,
				DontCreateFramebuffers = true,
				ColorFormat = {
					{"r32_sfloat", {"b0", "r"}},
					{"r32g32b32a32_sfloat", {"moments", "rgba"}},
				},
				DepthFormat = gbuffer_layout.DEPTH_FORMAT,
				Topology = "triangle_strip",
				Vertex = vertex,
				Fragment = {
					UniformBuffers = {draw_block},
					Shader = fragment_common .. [[
						void main() {
							float distance_to_fragment;
							float4 sheet = sample_sheet(distance_to_fragment);

							if (sheet.a <= 0.001) discard;

							float absorbance = -log(1.0 - sheet.a);
							float depth = moments_warp_depth(distance_to_fragment, moments_depth_warp(sheet_draw.depth_range, sheet_draw.depth_limits));
							float depth2 = depth * depth;
							set_b0(absorbance);
							set_moments(float4(depth, depth2, depth2 * depth, depth2 * depth2) * absorbance);
						}
					]],
				},
				ColorBlend = {attachments = {{}, translucent_moments.ADDITIVE}},
			},
			blend
		),
		table.merge(
			{
				Name = "surface_condition_sheets_accumulate",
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
				Vertex = vertex,
				Fragment = {
					UniformBuffers = {draw_block},
					Shader = post_source.GetPreExposureGLSL("sheet_draw") .. fragment_common .. [[
						void main() {
							float distance_to_fragment;
							float4 sheet = sample_sheet(distance_to_fragment);

							if (sheet.a <= 0.001 && dot(sheet.rgb, float3(1.0)) <= 0.0) discard;

							int2 pixel = int2(frag_position.xy);
							float transmittance = moments_transmittance(
								fetch_texel(TEXTURE(sheet_draw.b0_tex), pixel, 0).r,
								fetch_texel(TEXTURE(sheet_draw.moments_tex), pixel, 0),
								moments_warp_depth(distance_to_fragment, moments_depth_warp(sheet_draw.depth_range, sheet_draw.depth_limits))
							);
							float3 radiance = sheet.rgb / max(sheet.a, 1e-3);
							set_color(float4(min(radiance * sheet.a * get_pre_exposure(), float3(65504.0)), sheet.a) * transmittance);
							set_motion(float4(0.0));
							set_additive(float4(min(sheet.rgb * ]] .. string.format("%.3f", sheets.GLOW) .. [[ * transmittance * get_pre_exposure(), float3(65504.0)), 0.0));
							set_modulate(float4(1.0));
						}
					]],
				},
				ColorBlend = {
					attachments = {
						{},
						translucent_moments.ADDITIVE,
						translucent_moments.ADDITIVE,
						translucent_moments.MULTIPLY,
					},
				},
			},
			blend
		),
	}
end

return sheets
