local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local model_pipeline = import("goluwa/render3d/gbuffer/model_pipeline.lua")
local exposure_compensation = import("goluwa/render3d/translucent/exposure_compensation.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local phantoms = import("goluwa/render3d/vfx/phantoms.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local matrix = Matrix44()
local current, coloring
local drawing = false
local NO_SMEAR = Vec3()
local camera_block = {
	Name = "phantom_camera",
	Block = {
		render3d.camera_block,
		post_source.pre_exposure_block,
		exposure_compensation.block,
		{"depth_tex", "int"},
	},
	Write = function(self, block)
		block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
		return block
	end,
	UploadScope = "frame",
}

local function draw_visuals(pipeline, cmd)
	local offset = current.Offset

	for _, visual in ipairs(current.Visuals) do
		if visual:IsValid() then
			for _, entry in ipairs(visual:GetRenderEntries()) do
				local world = entry.transform and entry.transform:GetWorldMatrix() or visual:GetWorldMatrix()
				local material = visual:GetResolvedMaterial(entry)

				if offset then
					matrix:CopyFrom(world)
					matrix.m30 = matrix.m30 + offset.x
					matrix.m31 = matrix.m31 + offset.y
					matrix.m32 = matrix.m32 + offset.z
					world = matrix
				end

				render3d.SetWorldMatrix(world, world)
				render3d.SetCurrentPolygon3D(entry.polygon3d)
				render3d.SetMaterial(material)
				pipeline:UploadConstantsBound()
				cmd:SetCullMode(material:GetCullMode())
				entry.polygon3d:Draw()
			end
		end
	end
end

-- goes with the pipelines of the translucent pass, into whose accumulation they are laid
return {
	{
		Name = "phantoms_layer",
		DrawInPrerender = false,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		DepthClear = 0.0,
		ClearColors = {{0, 0, 0, 0}},
		OnDraw = function(self, cmd)
			-- the depth first, so that only the nearest surface is there to be colored
			for i = 1, 2 do
				coloring = i == 2
				draw_visuals(self, cmd)
			end
		end,
		Vertex = model_pipeline.CreateVertexStage{
			normal = true,
			uv = true,
			camera_block_name = "phantom_camera",
			uniform_buffers = {camera_block},
		},
		Fragment = {
			PushConstants = {
				{
					Name = "phantom",
					Block = {
						{"color", "vec4"},
						{"brightness", "float"},
						{"rim", "float"},
						{"rim_power", "float"},
						{"exposure_compensation", "float"},
						{"coloring", "int"},
					},
					Write = function(self, block)
						local color = current.Color
						block.color[0] = color.r
						block.color[1] = color.g
						block.color[2] = color.b
						block.color[3] = color.a
						block.brightness = current.Brightness or phantoms.Brightness
						block.rim = current.Rim or phantoms.Rim
						block.rim_power = current.RimPower or phantoms.RimPower
						block.exposure_compensation = current.ExposureCompensation or 0
						block.coloring = coloring and 1 or 0
						return block
					end,
				},
			},
			UniformBuffers = {
				camera_block,
				{
					Name = "model",
					Block = model_pipeline.GetSurfaceMaterialBlock(),
					Write = model_pipeline.WriteSurfaceMaterialBlock,
				},
			},
			Shader = model_pipeline.BuildSurfaceSamplingGlsl() .. post_source.GetPreExposureGLSL("phantom_camera") .. exposure_compensation.GetGLSL() .. render3d.GetEmissiveGLSL() .. [[
					void main() {
						discard_surface_alpha(get_surface_color());

						// behind the scene
						if (frag_position.z < fetch_texel(TEXTURE(phantom_camera.depth_tex), int2(frag_position.xy), 0).r) discard;

						if (phantom.coloring == 0) {
							set_color(float4(0.0));
							return;
						}

						float3 view_dir = normalize(phantom_camera.camera_position.xyz - in_position);
						float rim = pow(1.0 - abs(dot(normalize(in_normal), view_dir)), phantom.rim_power) * phantom.rim;
						float alpha = saturate(phantom.color.a * (1.0 + rim));
						float3 light = phantom.color.rgb * phantom.brightness * (1.0 + rim) * EMISSIVE_REFERENCE_LUMINANCE;
						light = min(light, float3(EMISSIVE_MAX_LUMINANCE)) * get_pre_exposure() * effect_exposure_gain(phantom_camera.exposure_compensation_tex, phantom.exposure_compensation);
						set_color(float4(min(light, float3(65504.0)) * alpha, alpha));
					}
				]],
		},
		CullMode = orientation.CULL_MODE,
		FrontFace = orientation.FRONT_FACE,
		DepthTest = true,
		DepthWrite = true,
		DepthCompareOp = "greater_or_equal",
		Blend = true,
		SrcColorBlendFactor = "one",
		DstColorBlendFactor = "one_minus_src_alpha",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "one",
		DstAlphaBlendFactor = "one_minus_src_alpha",
		AlphaBlendOp = "add",
	},
	{
		Name = "phantoms",
		IsEnabled = phantoms.IsActive,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"motion", "rgba"}},
			{"r16g16b16a16_sfloat", {"additive", "rgba"}},
			{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
		},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		DontCreateFramebuffers = true,
		-- what is in there is known to the anti aliasing and the motion blur, which would keep the old frames of a
		-- phantom otherwise
		TargetFramebuffer = function()
			return render3d.pipelines.translucent_accumulate:GetFramebuffer()
		end,
		-- one at a time: each is drawn into the layer and that added to the accumulation. The draw this is called for is
		-- the one of the last
		OnPreDraw = function(self, cmd)
			if drawing then return end

			drawing = true
			local list = phantoms.GetDrawn()

			for i, phantom in ipairs(list) do
				current = phantom
				render3d.pipelines.phantoms_layer:Draw(cmd)
				cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "all_commands", memoryBarrier = true}

				if i < #list then self:Draw(cmd) end
			end

			drawing = false
		end,
		Fragment = {
			UniformBuffers = {
				{
					Name = "phantom_composite",
					Block = {
						render3d.camera_block,
						render3d.prev_camera_block,
						{"layer_tex", "int"},
						{"depth_tex", "int"},
						{"position", "vec3"},
						{"smear", "vec3"},
						{"frame", "int"},
					},
					Write = function(self, block)
						block.layer_tex = self:GetTextureIndex(render3d.pipelines.phantoms_layer:GetFramebuffer():GetAttachment("color"))
						block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
						local smear = current.Smear or NO_SMEAR
						smear:CopyToFloatPointer(block.smear)
						local position = current.Position or NO_SMEAR
						position:CopyToFloatPointer(block.position)
						block.frame = render3d.GetTemporalFrame()
						return block
					end,
				},
			},
			Shader = screen_reconstruct.GetViewRayFromUVGLSL("phantom_composite") .. screen_reconstruct.GetViewDepthGLSL("phantom_composite") .. [[
					static const int SAMPLES = 32;
					// thin parts would hardly show with their light spread over the whole smear
					static const float SMEAR_GAIN = 1.2;

					void write(float4 layer, float2 motion) {
						set_color(float4(0.0));
						set_motion(float4(motion * layer.a, layer.a, 0.0));
						set_additive(float4(layer.rgb, 0.0));
						set_modulate(float4(float3(1.0 - layer.a), 1.0));
					}

					void main() {
						int2 pixel = int2(frag_position.xy);
						float4 sharp = fetch_texel(TEXTURE(phantom_composite.layer_tex), pixel, 0);
						float3 smear = phantom_composite.smear;

						// the body is taken as flat, facing the camera where it stands
						float2 uv = frag_position.xy / phantom_composite.render_size;
						float3 forward = normalize(mul(float3(0.0, 0.0, -1.0), float3x3(phantom_composite.inv_view)));
						float3 ray = get_view_ray(uv);
						ray /= dot(ray, forward);
						float depth = dot(phantom_composite.position - phantom_composite.camera_position, forward);
						float4x4 view_projection = mul(phantom_composite.view, phantom_composite.projection);
						float4 here = float4(phantom_composite.camera_position + ray * depth, 1.0);
						float4 clip = mul(here, view_projection);
						float4 prev_clip = mul(here, mul(phantom_composite.prev_view, phantom_composite.prev_projection));
						float2 motion = clip.w > 0.0001 && prev_clip.w > 0.0001 ? (clip.xy / clip.w - prev_clip.xy / prev_clip.w) * 0.5 : float2(0.0);

						if (dot(smear, smear) < 1e-6) {
							write(sharp, motion);
							return;
						}

						float slope = dot(smear, forward);
						float scene = fetch_texel(TEXTURE(phantom_composite.depth_tex), pixel, 0).r;
						float scene_depth = scene > 0.0 ? get_view_depth(uv, scene) : 1e30;
						float noise = frac(52.9829189 * frac(dot(frag_position.xy + float(phantom_composite.frame % 8) * 5.588238, float2(0.06711056, 0.00583715))));
						float4 sum = float4(0.0);
						float total = 0.0;

						for (int i = 0; i < SAMPLES; i++) {
							float t = (float(i) + noise) / float(SAMPLES);
							float weight = 1.0 - t;
							total += weight;
							float at = depth + slope * t;

							if (at <= 0.0 || at > scene_depth) continue;

							// what is here, that far along the smear, was drawn there
							float3 source = ray * at - smear * t;
							clip = mul(float4(phantom_composite.camera_position + source, 1.0), view_projection);

							if (clip.w <= 0.0) continue;

							float2 source_uv = clip.xy / clip.w * 0.5 + 0.5;

							if (any(source_uv < 0.0) || any(source_uv > 1.0)) continue;

							sum += TEXTURE(phantom_composite.layer_tex).SampleLevel(source_uv, 0.0) * weight;
						}

						write(max(sharp, sum / total * SMEAR_GAIN), motion);
					}
				]],
		},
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
