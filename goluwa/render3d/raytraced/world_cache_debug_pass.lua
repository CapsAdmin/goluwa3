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
local world_cache = import("goluwa/render3d/raytraced/world_cache.lua")
local VIEWS = {off = 0, cells = 1, direct = 2, indirect = 3, light = 4, steady = 5}

if not world_cache.IsSupported() then
	return RenderPass.RegisterPass{Name = "world_cache_debug", Pipelines = {}}
end

return RenderPass.RegisterPass{
	Name = "world_cache_debug",
	ShouldDraw = function()
		return world_cache.GetDebugView() ~= "off"
	end,
	Pipelines = {
		{
			Name = "world_cache_debug",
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
						block.debug_view = VIEWS[world_cache.GetDebugView()]
						block.emitter_count = scene_emitters.GetActiveCount()
						return block
					end,
				},
				scene_hits.GetGIUniformBuffer(),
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

				scene_triangle tri = scene_hit_tri(instance, primitive);
				float3 N = dot(tri.normal, dir) > 0.0 ? -tri.normal : tri.normal;
				float3 P = origin + dir * t;
				int level = world_cache_level(P, 0.0);
				float3 n2 = N * N;
				float face_pick = n2.x >= max(n2.y, n2.z) ? 0.0 : n2.y >= n2.z ? n2.x + 0.5 * n2.y : 0.9999;
				uint slot = world_cache_available() ? world_cache_find(world_cache_cell(P, N, level, float2(0.5)), level, world_cache_face(N, face_pick), false) : WORLD_CACHE_NONE;
				float3 direct;
				float3 indirect;
				world_cache_steady = debug_data.debug_view == ]] .. VIEWS.steady .. [[;
				bool found = world_cache_irradiance(P, N, P + N * 0.02 * debug_data.view_scale, float4(0.5, 0.5, face_pick, 0.0), WORLD_CACHE_READ_ONLY, direct, indirect);
				float3 shown;

				if (debug_data.debug_view == ]] .. VIEWS.cells .. [[) {
					shown = slot == WORLD_CACHE_NONE ? float3(0.02) : float3(pcg3d(uint3(slot, 7u, 3u)) & 0xffu) / 255.0 * (found ? 1.0 : 0.2);
					shown *= 0.3 + 0.7 * abs(dot(N, dir));
				} else {
					shown = (debug_data.debug_view == ]] .. VIEWS.direct .. [[ ? direct : debug_data.debug_view == ]] .. VIEWS.indirect .. [[ || debug_data.debug_view == ]] .. VIEWS.steady .. [[ ? indirect : direct + indirect) * get_pre_exposure();
				}

				set_color(float4(shown, 1.0));
			}
		]],
		},
	},
}
