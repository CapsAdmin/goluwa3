local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local BINDING_EMITTERS = 13
local SCENE_BINDINGS = {scene = 8, hit = 30, materials = 11, light_grid = 12}
local VIEWS = {off = 0, emission = 1, clusters = 2}
pvars.StartGroup("Lighting", "Emitters", {store = false, prefix = "r_"})
local view = pvars.Setup2{
	key = "r_debug_emitters",
	default = "off",
	enums = {"off", "emission", "clusters"},
	help = "shows the emitters as the light tree sees them, traced from the camera. emission: each emitter triangle in the light it is sampled with (its power over its area, the whole triangle's average), other surfaces grey. clusters: each emitter triangle colored by the group the tree takes as one source from where the camera stands (fog_lights_emitter_clusters)",
}
pvars.EndGroup()
return RenderPass.RegisterPass{
	Name = "emitters_debug",
	ShouldDraw = function()
		return VIEWS[view:Get()] ~= 0
	end,
	Pipelines = {
		{
			Name = "emitters_debug",
			ComputePass = true,
			StorageImages = {{Attachment = "color"}},
			Resolution = "internal",
			ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
			UniformBuffers = {
				{
					Name = "debug_data",
					Block = {
						render3d.camera_block,
						post_source.pre_exposure_block,
						scene_hits.block,
						atmosphere.GetBlockLayout(),
						{"primary_sun_illuminance", "float"},
						{"env_tex", "int"},
						{"debug_view", "int"},
						{"emitter_count", "int"},
					},
					Write = function(self, block)
						local lights = render3d.GetLights()
						atmosphere.WriteBlock(
							self,
							block,
							render3d.GetCamera():GetPosition(),
							directional_shadows.GetPrimarySunDirection(lights)
						)
						block.primary_sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights)
						block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
						block.debug_view = VIEWS[view:Get()]
						block.emitter_count = scene_emitters.GetActiveCount()
						return block
					end,
				},
				scene_hits.GetRadianceCacheUniformBuffer(),
			},
			DescriptorSets = scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"),
			StorageBuffers = {{binding_index = BINDING_EMITTERS}},
			OnPreDraw = function(self, cmd, frame, desc)
				scene_hits.Bind(self, cmd, desc, SCENE_BINDINGS)
				local emitters = scene_emitters.BuildActive(cmd)
				self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
			end,
			CustomDeclarations = scene_hits.GetDeclarationGLSL(SCENE_BINDINGS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
			Shader = glsl_common.GetHashGLSL() .. glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. ibl.GetEnvironmentGLSLCode() .. "#define SCENE_HIT_SKY_RAYS 1\n#define SCENE_HIT_EMISSION false\n" .. string.format("#define SCENE_HIT_MASK 0x%02X\n", scene_instances.MASK_SURFACES) .. post_source.GetPreExposureGLSL("debug_data") .. atmosphere.GetGLSLDefines("debug_data", "debug_data.primary_sun_illuminance") .. atmosphere.GetAerialPerspectiveGLSLCode() .. scene_hits.GetGLSL("debug_data") .. scene_emitters.GetGLSL() .. [[
			void main() {
				if (!pass_init()) return;
				float2 ndc = in_uv * 2.0 - 1.0;
				float4 target = mul(float4(ndc, 0.0, 1.0), debug_data.inv_projection);
				float3 dir = normalize(mul((target.xyz / -target.z), float3x3(debug_data.inv_view)));
				float3 origin = debug_data.camera_position.xyz;
				float t;
				uint instance;
				uint primitive;
				float2 barycentrics;

				if (!scene_hits_ready() || !trace_scene_interval(origin, dir, 0.0, 100000.0, t, instance, primitive, barycentrics)) {
					set_color(float4(0.0, 0.0, 0.0, 1.0));
					return;
				}

				int e = debug_data.emitter_count > 0 ? emitter_of(instance, primitive) : -1;
				scene_triangle tri = scene_hit_tri(instance, primitive);
				float shade = 0.04 + 0.08 * abs(dot(tri.normal, dir));

				if (e < 0) {
					set_color(float4(float3(shade), 1.0));
					return;
				}

				uint leaf = emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 2u];
				uint at = emitter_words[3] + leaf * EMITTER_NODE_WORDS;
				float3 color_power = float3(asfloat(emitter_words[at + 13u]), asfloat(emitter_words[at + 14u]), asfloat(emitter_words[at + 15u]));
				float3 shown;

				if (debug_data.debug_view == ]] .. VIEWS.clusters .. [[) {
					uint cluster = emitter_cluster(e, origin);
					uint3 h = pcg3d(uint3(cluster == 0u ? uint(e) : cluster, cluster == 0u ? 7u : 3u, 0x9e37u));
					float3 hue = float3(h & 0xffu) / 255.0;
					shown = cluster == 0u ? hue * 0.15 : hue;
				} else {
					shown = color_power / max(0.5 * length(cross(tri.e1, tri.e2)), 1e-12) * get_pre_exposure();
				}

				set_color(float4(shown, 1.0));
			}
		]],
		},
	},
}
