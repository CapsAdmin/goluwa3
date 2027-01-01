local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local model_pipeline = import("goluwa/render3d/gbuffer/model_pipeline.lua")
import("goluwa/render3d/scene/deformed_copies.lua")
import("goluwa/render3d/scatter/scatter.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local gbuffer_instancing = import("goluwa/render3d/gbuffer/instancing.lua")
local gbuffer_extras = import("goluwa/render3d/gbuffer/extras.lua")
local tessellation = import("goluwa/render3d/scene/tessellation.lua")
local cluster_stream = import("goluwa/render3d/scene/cluster_stream.lua")
local geometry_block = import("goluwa/render3d/gbuffer/geometry_block.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local sky_columns = import("goluwa/render3d/weather/sky_columns.lua")
local runoff = import("goluwa/render3d/weather/runoff.lua")
local surface_grime = import("goluwa/render3d/weather/surface_grime.lua")
local skin_detail = import("goluwa/render3d/material/skin_detail.lua")
local skin_layers = import("goluwa/render3d/material/skin_layers.lua")
local wrinkles = import("goluwa/render3d/material/wrinkles.lua")
local surface_cache = import("goluwa/render3d/surfaces/surface_cache.lua")
local grime_cache = import("goluwa/render3d/weather/grime_cache.lua")
local surface_conditions = import("goluwa/render3d/surfaces/conditions.lua")
local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local gbuffer_inspect = import("goluwa/render3d/gbuffer/inspect.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local shader_features = import("goluwa/render3d/gbuffer/shader_features.lua")
local shader_text = import("goluwa/render/shader_text.lua")
local visibility = import("goluwa/render3d/gbuffer/visibility.lua")
local software_raster = import("goluwa/render3d/scene/software_raster.lua")
local camera_block = geometry_block.New("gbuffer_data", {
	{"normal_source", "int"},
	{"eye_near_height_shell", "int"},
	{"lights", "uint64_t"},
	{"time", "float"},
}, function(self, block)
	block.lights = scene_lights.GetAddress(render3d.GetLights(), self)
	block.time = system.GetElapsedTime()
	block.normal_source = gbuffer_inspect.GetNormalSourceIndex()
	block.eye_near_height_shell = scene_draw.IsEyeNearHeightShell(render3d.GetCamera():GetPosition()) and 1 or 0
end)

local function build_base_pass(fragment_shader, enable_vertex_animation, program_source, bits)
	local fragment_source = model_pipeline.BuildPBRSurfaceGlsl("gbuffer_data", true, "gbuffer_data", program_source) .. runoff.GetGLSL("gbuffer_data") .. surface_weather.GetGLSL("gbuffer_data") .. nearshore_world.GetSurfaceGLSL("gbuffer_data") .. surface_grime.GetGLSL("gbuffer_data") .. surface_cache.GetGLSL("gbuffer_data", "grime_noise2") .. grime_cache.GetGLSL() .. surface_conditions.GetGLSL("gbuffer_data") .. surface_overlays.GetGLSL("gbuffer_data") .. gbuffer_layout.GetEncodeGLSL() .. skin_layers.GetGLSL() .. skin_detail.GetGLSL() .. wrinkles.GetGLSL() .. [[

			float3 get_screen_velocity(float3 world_pos, float3 prev_world_pos) {
				float4 clip = mul(float4(world_pos, 1.0), mul(gbuffer_data.view, gbuffer_data.projection));
				float4 prev_view_pos = mul(float4(prev_world_pos, 1.0), gbuffer_data.prev_view);
				float4 prev_clip = mul(prev_view_pos, gbuffer_data.prev_projection);

				if (clip.w <= 0.0001 || prev_clip.w <= 0.0001) {
					return float3(0.0, 0.0, -prev_view_pos.z);
				}

				float2 uv = (clip.xy / clip.w) * 0.5;
				float2 prev_uv = (prev_clip.xy / prev_clip.w) * 0.5;
				return float3(uv - prev_uv, -prev_view_pos.z);
			}

			void discard_lod_fade() {
				float fade = in_lod_fade;
				float t = frac(52.9829189 * frac(dot(frag_position.xy, float2(0.06711056, 0.00583715))));

				if (Billboard) {
					float facing = abs(dot(normalize(in_normal), normalize(gbuffer_data.camera_position.xyz - in_position)));
					float own = facing * facing;
					float visible = smoothstep(0.35, 0.7, own / max(own, 0.5 * (1.0 - own)));

					if (t >= visible) discard;
				}

				if (abs(fade) < 0.0001) return;

				if (fade > 0.0 ? t >= 1.0 - fade : t < -fade) discard;
			}

			void write_velocity(float3 world_pos, float3 prev_world_pos) {
				float3 motion = get_screen_velocity(world_pos, prev_world_pos);
				set_velocity(motion.xy);
				set_prev_view_depth(motion.z);
			}

	]] .. fragment_shader

	if bit.band(bits, shader_features.SOLID) ~= 0 then
		fragment_source = shader_text.Replace(fragment_source, "discard", "discard%s*;", "{}"):gsub("#define LEAVE_AFTER_DISCARD", "")
	end

	local uniform_buffers = model_pipeline.GetPBRUniformBuffers()
	table.insert(uniform_buffers, 1, camera_block)
	return {
		Name = "gbuffer",
		OnPreDraw = function(self, cmd)
			for _, extra in ipairs(gbuffer_extras) do
				if extra.PreDraw and render3d.HasPipelineVariants(extra.name) then
					extra.PreDraw(cmd)
				end
			end

			if not render3d.GetDrawGeometry() then
				local framebuffer = self:GetFramebuffer()
				software_raster.Rasterize(cmd, framebuffer.width, framebuffer.height)
			end
		end,
		OnDraw = function(self, cmd)
			local draw_geometry = render3d.GetDrawGeometry()

			if draw_geometry then
				draw_geometry(cmd)
				return
			end

			gbuffer_instancing.Reset()
			event.Call("PreDraw3D", dt)
			event.Call("Draw3DGeometry", dt)

			for _, extra in ipairs(gbuffer_extras) do
				if render3d.HasPipelineVariants(extra.name) then extra.Draw(cmd) end
			end

			-- displaced surfaces (terrain) are the most expensive per pixel and write their own depth, so they go last, where meshes and scatter drawn before them reject most of their fragments early
			event.Call("Draw3DDisplacedGeometry", dt)
			gbuffer_instancing.Flush()

			if render3d.pipelines.software_raster_emit then
				software_raster.Emit(cmd, render3d.pipelines.software_raster_emit)
			end
		end,
		ColorFormat = gbuffer_layout.color_format,
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		DepthClear = 0.0,
		ColorImageUsage = {"storage"},
		Fragment = {
			UniformBuffers = uniform_buffers,
			CustomDeclarations = shader_features.GetDefines(bits),
			Shader = fragment_source,
		},
		DepthClamp = false,
		Discard = false,
		PolygonMode = "fill",
		LineWidth = 1.0,
		CullMode = orientation.CULL_MODE,
		FrontFace = orientation.FRONT_FACE,
		DepthBias = false,
		LogicOpEnabled = false,
		LogicOp = "copy",
		BlendConstants = {0.0, 0.0, 0.0, 0.0},
		Blend = false,
		ColorWriteMask = "rgba",
		DepthTest = true,
		DepthWrite = true,
		DepthCompareOp = "greater_or_equal",
		DepthBoundsTest = false,
		StencilTest = false,
		Vertex = model_pipeline.CreateVertexStage{
			normal = true,
			tangent = true,
			uv = true,
			texture_blend = true,
			vertex_color = true,
			velocity = true,
			lod_fade = true,
			instance_overlay = true,
			instance_dynamic = true,
			effect_space = true,
			camera_block_name = "gbuffer_data",
			uniform_buffers = {
				camera_block,
			},
			enable_vertex_animation = enable_vertex_animation,
		},
	}
end

local function build_instanced_pass(fragment_shader, bits)
	local pass = build_base_pass(fragment_shader, true, nil, bits)
	pass.Name = "gbuffer_instanced"
	pass.DrawInPrerender = false
	pass.DontCreateFramebuffers = true
	pass.OnDraw = nil
	pass.Vertex = model_pipeline.CreateInstancedVertexStage{
		normal = true,
		tangent = true,
		uv = true,
		texture_blend = true,
		vertex_color = true,
		velocity = true,
		lod_fade = true,
		instance_overlay = true,
		instance_dynamic = true,
		effect_space = true,
		camera_block_name = "gbuffer_data",
		uniform_buffers = {
			camera_block,
		},
		enable_vertex_animation = true,
	}
	return pass
end

local multi_draw_block = {
	Name = "gbuffer_draw",
	Block = {
		{"batches", "uint64_t"},
		{"instances", "uint64_t"},
		{"prev_instances", "uint64_t"},
		{"draw_groups", "uint64_t"},
		{"time", "float"},
		{"prev_time", "float"},
		{"detail_time", "float"},
		{"prev_detail_time", "float"},
		{"context", "int"},
	},
	Write = function(self, block)
		block.batches = self.draw_batches_address
		block.instances = self.draw_instances_address
		block.prev_instances = self.draw_prev_instances_address
		block.draw_groups = self.draw_groups_address or 0
		block.time = atmosphere.GetWindTime()
		block.prev_time = atmosphere.GetPreviousWindTime()
		block.detail_time = atmosphere.GetWindDetailTime()
		block.prev_detail_time = atmosphere.GetPreviousWindDetailTime()
		block.context = self.draw_context or 0
		return block
	end,
}

local function build_multi_draw_pass(fragment_shader, bits, visibility_ids, vertex, program_source)
	local pass = build_base_pass(fragment_shader, true, program_source, bits)
	pass.Name = "gbuffer_multi_draw"
	pass.DrawInPrerender = false
	pass.DontCreateFramebuffers = true
	pass.OnDraw = nil
	pass.OnPreDraw = nil
	pass.Vertex = vertex or
		model_pipeline.CreateMultiDrawVertexStage{
			shell_offset_expr = "world_normal * batch_data.b[batch_index].m_displacement_model.HeightShell * (((abs(in_tangent.w) > 1.5 && abs(in_tangent.w) < 2.5) || abs(in_tangent.w) > 3.5 ? 0.0 : 1.0) - batch_data.b[batch_index].m_displacement_model.HeightMidlevel) + world_normal * (abs(in_tangent.w) > 1.5 ? 0.0 : batch_data.b[batch_index].m_terrain_model.TerrainShell * 1.1)",
			normal = true,
			tangent = true,
			uv = true,
			texture_blend = true,
			vertex_color = true,
			velocity = true,
			lod_fade = true,
			instance_overlay = true,
			instance_dynamic = true,
			effect_space = true,
			uv12 = program_source ~= nil,
			camera_block_name = "gbuffer_data",
			uniform_buffers = {camera_block, multi_draw_block},
			batches_expr = "gbuffer_draw.batches",
			instances_expr = "gbuffer_draw.instances",
			prev_instances_expr = "gbuffer_draw.prev_instances",
			batch_index_expr = "(gbuffer_draw.draw_groups != 0ul ? PBRDrawGroupData(gbuffer_draw.draw_groups).g[draw_id] : uint(draw_id))",
			time_expr = "gbuffer_draw.time",
			prev_time_expr = "gbuffer_draw.prev_time",
			detail_time_expr = "gbuffer_draw.detail_time",
			prev_detail_time_expr = "gbuffer_draw.prev_detail_time",
		}
	pass.Fragment.UniformBuffers = {camera_block, multi_draw_block}
	pass.Fragment.CustomDeclarations = pass.Fragment.CustomDeclarations .. string.format(
			"[vk::location(%d)] nointerpolation in uint in_batch;\n[vk::location(%d)] nointerpolation in uint in_instance;\n[vk::location(%d)] nointerpolation in uint in_triangle;\n",
			pass.Vertex.BatchLocation,
			pass.Vertex.BatchLocation + 1,
			pass.Vertex.BatchLocation + 2
		) .. model_pipeline.BuildPBRBatchRecordGlsl("gbuffer_draw.batches", "in_batch") .. [[
struct PrismVertexData_t { float v[]; }; typealias PrismVertexData = Ptr<PrismVertexData_t>;
struct PrismIndexData_t { uint i[]; }; typealias PrismIndexData = Ptr<PrismIndexData_t>;
struct PrismInstanceData_t { float4x4 worlds[]; }; typealias PrismInstanceData = Ptr<PrismInstanceData_t>;
]] .. vertex_layout.BuildGlslAccessors("prism_vertex", "PrismVertexData")

	if visibility_ids then
		pass.Visibility = true
		pass.VisibilityBits = bits
		pass.ColorWriteMask = ""
		pass.ColorBlend = {attachments = {}}

		for i = 1, #gbuffer_layout.color_format do
			pass.ColorBlend.attachments[i] = {
				color_write_mask = i == gbuffer_layout.attachment_index.visibility and "rgba" or "",
			}
		end
	end

	return pass
end

-- Metal on M2 (KosmicKrisp) writes garbage for cut out surfaces when a shader goes on after a discard, so a discarded
-- fragment leaves it right away. Elsewhere it goes on, as its neighbours use it for their derivatives
local LEAVE_AFTER_DISCARD = jit.os == "OSX" and "\n\t\t#define LEAVE_AFTER_DISCARD\n" or ""

local function build_ssdm_fragment_shader(write_depth, prism, tessellated, visibility_ids, layered_program)
	return LEAVE_AFTER_DISCARD .. [[
		struct SSDMData {
			float2 uv;
			float height;
			float3 world_pos;
			float3 texture_pos;
			float3 normal;
		};

		float3 get_view_dir_world(float3 world_pos) {
			return normalize(gbuffer_data.camera_position.xyz - world_pos);
		}

		float get_projected_depth(float3 world_pos) {
			float4 clip_pos = mul(float4(world_pos, 1.0), mul(gbuffer_data.view, gbuffer_data.projection));
			float clip_w = max(clip_pos.w, 0.0001);
			return clamp(clip_pos.z / clip_w, 0.0, 1.0);
		}

		static const float DECAL_DEPTH_BIAS_RELATIVE = 0.002;
		static const float DECAL_DEPTH_BIAS_ABSOLUTE = 0.002;

		]] .. (
			prism and
			[=[		struct PrismMesh {
			PrismVertexData vertices;
			PrismVertexData extras;
			PrismIndexData indices;
			bool indexed;
			bool index_32;
			float4x4 world;
			float3x3 normal_matrix;
			float lift;
			float sink;
		};

		uint prism_index(PrismMesh mesh, uint tri, uint k) {
			uint index = tri * 3u + k;

			if (!mesh.indexed) {
				return index;
			}

			if (mesh.index_32) {
				return mesh.indices.i[index];
			}

			uint word = mesh.indices.i[index >> 1];
			return (index & 1u) != 0u ? word >> 16 : word & 0xFFFFu;
		}

		float3 prism_position(PrismMesh mesh, uint index) {
			return (mul(float4(prism_vertex_position(mesh.vertices, index), 1.0), mesh.world)).xyz;
		}

		float3 prism_normal(PrismMesh mesh, uint index) {
			return normalize(mul(prism_vertex_normal(mesh.vertices, index), mesh.normal_matrix));
		}

		float2 prism_uv(PrismMesh mesh, uint index) {
			return prism_vertex_uv(mesh.vertices, index);
		}

		bool prism_locate(PrismMesh mesh, inout uint tri, float3 p, int max_hops, out float lambda, out float2 uv, out uint3 corners, out float3 weights) {
			uint i0 = 0u;
			uint i1 = 0u;
			uint i2 = 0u;
			float3 b = float3(1.0, 0.0, 0.0);
			bool inside = false;
			lambda = 0.0;

			for (int hop = 0; hop < max_hops; hop++) {
				i0 = prism_index(mesh, tri, 0u);
				i1 = prism_index(mesh, tri, 1u);
				i2 = prism_index(mesh, tri, 2u);
				float3 n0 = prism_normal(mesh, i0);
				float3 n1 = prism_normal(mesh, i1);
				float3 n2 = prism_normal(mesh, i2);
				float3 b0 = prism_position(mesh, i0) - n0 * mesh.sink;
				float3 b1 = prism_position(mesh, i1) - n1 * mesh.sink;
				float3 b2 = prism_position(mesh, i2) - n2 * mesh.sink;
				float3 d0 = n0 * mesh.lift;
				float3 d1 = n1 * mesh.lift;
				float3 d2 = n2 * mesh.lift;
				float3 face = normalize(cross(b1 - b0, b2 - b0));
				float rise = dot(d0 + d1 + d2, face) / 3.0;
				lambda = dot(p - b0, face) / (abs(rise) < 1e-6 ? 1e-6 : rise);

				for (int k = 0; k < 3; k++) {
					float3 v0 = b0 + d0 * lambda;
					float f = dot(p - v0, cross(b1 + d1 * lambda - v0, b2 + d2 * lambda - v0));
					float l2 = lambda + 1e-3;
					float3 w0 = b0 + d0 * l2;
					float f2 = dot(p - w0, cross(b1 + d1 * l2 - w0, b2 + d2 * l2 - w0));
					float df = (f2 - f) / 1e-3;
					lambda -= abs(df) > 1e-12 ? f / df : 0.0;
				}

				float3 v0 = b0 + d0 * lambda;
				float3 e1 = b1 + d1 * lambda - v0;
				float3 e2 = b2 + d2 * lambda - v0;
				float3 n = cross(e1, e2);
				float nn = max(dot(n, n), 1e-20);
				float3 w = p - v0;
				b.y = dot(cross(w, e2), n) / nn;
				b.z = dot(cross(e1, w), n) / nn;
				b.x = 1.0 - b.y - b.z;
				float lowest = min(b.x, min(b.y, b.z));

				if (lowest >= -1e-4) {
					inside = true;
					break;
				}

				int slot = b.x == lowest ? 0 : (b.y == lowest ? 1 : 2);
				float next = prism_vertex_pivot(mesh.extras, i0)[slot];

				if (next < 0.0) {
					break;
				}

				tri = uint(next + 0.5);
			}

			b = max(b, float3(0.0));
			b /= max(b.x + b.y + b.z, 1e-6);
			uv = prism_uv(mesh, i0) * b.x + prism_uv(mesh, i1) * b.y + prism_uv(mesh, i2) * b.z;
			corners = uint3(i0, i1, i2);
			weights = b;
			return inside;
		}

		float terrain_shell_ground(float2 uv, out float plane_cos) {
			int2 size = texture_size(TEXTURE(terrain_model.TerrainHeightTexture), 0);
			float2 q = clamp(uv * float2(size - 3) + 1.0, float2(0.0), float2(size - 1));
			int2 cell = min(int2(q), size - 2);
			float2 f = q - float2(cell);
			float h00 = fetch_texel(TEXTURE(terrain_model.TerrainHeightTexture), cell, 0).r;
			float h10 = fetch_texel(TEXTURE(terrain_model.TerrainHeightTexture), cell + int2(1, 0), 0).r;
			float h01 = fetch_texel(TEXTURE(terrain_model.TerrainHeightTexture), cell + int2(0, 1), 0).r;
			float h11 = fetch_texel(TEXTURE(terrain_model.TerrainHeightTexture), cell + int2(1, 1), 0).r;
			float spacing = terrain_model.TerrainBounds.z / float(size.x - 3);
			float2 slope = f.x > f.y ? float2(h10 - h00, h11 - h10) : float2(h11 - h01, h01 - h00);
			plane_cos = rsqrt(1.0 + dot(slope, slope) / (spacing * spacing));
			return h00 + dot(slope, f);
		}

		// steepest side the layer relief is assumed to have; lower values step over the flanks of boulders
		static const float TERRAIN_SHELL_RELIEF_SLOPE = 0.9;

		struct TerrainShellCoarse {
			float3 normal;
			float max_relief;
		};

		TerrainShellCoarse terrain_shell_coarse(float2 uv) {
			TerrainShellCoarse c;
			c.normal = get_terrain_world_normal(uv);
			float4 present = step(float4(0.001), sample_texture(TEXTURE(terrain_model.TerrainMaterialTexture), uv)) + step(float4(0.001), terrain_model.TerrainLayerCoverSlope);
			float4 relief = (terrain_model.TerrainLayerHeightScales * terrain_model.TerrainLayerScales + terrain_model.TerrainLayerCoverDepth) * min(present, float4(1.0));
			c.max_relief = max(max(relief.x, relief.y), max(relief.z, relief.w));

			if (terrain_model.TerrainMaterial2Texture != -1) {
				float4 present2 = step(float4(0.001), sample_texture(TEXTURE(terrain_model.TerrainMaterial2Texture), uv)) + step(float4(0.001), terrain_model.TerrainLayerCoverSlope2);
				float4 relief2 = (terrain_model.TerrainLayerHeightScales2 * terrain_model.TerrainLayerScales2 + terrain_model.TerrainLayerCoverDepth2) * min(present2, float4(1.0));
				c.max_relief = max(c.max_relief, max(max(relief2.x, relief2.y), max(relief2.z, relief2.w)));
			}

			return c;
		}

		struct ShellState {
			bool terrain;
			PrismMesh mesh;
			uint tri;
			float midlevel;
			float2 duv1;
			float2 duv2;
			float3 bounds;
			TerrainShellWeights weights;
			TerrainShellCoarse coarse;
			float2 gx[3];
			float2 gy[3];
			float shell;
			float lift;
			float max_step;
			float escape;
			int hops;
			int eye_hops;
		};

		float3x3 prism_frame(PrismMesh mesh, uint3 corners, float3 weights) {
			float3 n = float3(0.0);
			float4 t = float4(0.0);

			for (int k = 0; k < 3; k++) {
				n += prism_vertex_normal(mesh.vertices, corners[k]) * weights[k];
				t += prism_vertex_tangent(mesh.vertices, corners[k]) * weights[k];
			}

			float3 normal = normalize(mul(n, mesh.normal_matrix));
			float3 tangent = normalize(mul(t.xyz, float3x3(mesh.world)));
			tangent = normalize(tangent - normal * dot(normal, tangent));
			return float3x3(tangent, cross(normal, tangent) * sign(t.w), normal);
		}

		struct ShellSample {
			bool valid;
			float level;
			float clearance;
			float2 uv;
			uint3 corners;
			float3 weights;
			float3 foot;
		};

		ShellSample shell_sample(inout ShellState s, float3 p) {
			ShellSample r;

			if (s.terrain) {
				float2 uv = (p.xz - s.bounds.xy) / s.bounds.z;
				s.coarse = terrain_shell_coarse(clamp(uv, 0.0, 1.0));
				float3 normal = s.coarse.normal;
				float plane_cos;
				float height = (p.y - terrain_shell_ground(uv, plane_cos)) * plane_cos;
				float3 foot = p - normal * height;
				r.foot = foot;
				r.uv = (foot.xz - s.bounds.xy) / s.bounds.z;
				float margin = 0.95 / float(texture_size(TEXTURE(terrain_model.TerrainHeightTexture), 0).x - 3);
				r.valid = all((r.uv >= float2(-margin))) && all((r.uv <= float2(1.0 + margin)));
				r.level = height / s.lift;
				float headroom = height - s.coarse.max_relief;

				if (headroom > 0.0) {
					r.clearance = headroom;
					return r;
				}

				s.weights = terrain_shell_weights(r.uv, normal, in_position.y);
				r.clearance = height - terrain_shell_relief(foot, s.weights, s.gx, s.gy);
				return r;
			}

			float lambda;
			r.foot = p;
			r.valid = prism_locate(s.mesh, s.tri, p, s.hops, lambda, r.uv, r.corners, r.weights);
			r.level = lambda;
			float h = TEXTURE(displacement_model.HeightTexture).SampleGrad(r.uv, s.duv1, s.duv2).r;
			r.clearance = (lambda - h) * s.shell;
			return r;
		}

		SSDMData shell_trace(inout ShellState s, bool base_copy, bool side, float3 outward, inout float3x3 tbn) {
			float3 eye = gbuffer_data.camera_position.xyz;
			float3 to_fragment = in_position - eye;
			float t_fragment = length(to_fragment);
			float3 dir = to_fragment / t_fragment;
			float facing = dot(dir, normalize(in_normal));
			bool entering = side ? dot(dir, outward) < 0.0 : !base_copy && facing < 0.0;
			float t = t_fragment;
			float pixel_angle = 2.0 / (abs(gbuffer_data.projection[1][1]) * gbuffer_data.render_size.y);

			if (!s.terrain && entering && !side && s.lift < t_fragment * pixel_angle * 0.5) {
				float h = TEXTURE(displacement_model.HeightTexture).SampleGrad(in_uv, s.duv1, s.duv2).r;
				SSDMData flat_data;
				flat_data.uv = in_uv;
				flat_data.height = (h - s.midlevel) * s.lift;
				flat_data.world_pos = in_position + dir * ((1.0 - h) * s.lift / max(-facing, 0.25));
				flat_data.texture_pos = flat_data.world_pos;
				flat_data.normal = float3(0.0);
				return flat_data;
			}

			if (!entering) {
				int hops = s.hops;
				s.hops = s.eye_hops;
				ShellSample at_eye = shell_sample(s, eye);
				s.hops = hops;

				if (!at_eye.valid || at_eye.level < 0.0 || at_eye.level > 1.5) {
					discard;
				}

				t = 0.0;
			}

			float min_dt = s.shell / 16.0;
			float descent = max(-facing, 0.0) + 0.25;
			float lo = -1.0;
			float hi = -1.0;
			float air_t = -1.0;

			for (int i = 0; i < 128; i++) {
				ShellSample r = shell_sample(s, eye + dir * t);

				if (!r.valid && side && entering && t < t_fragment + s.shell * 0.1) {
					t += s.shell * 0.01;
					continue;
				}

				if (!r.valid || (i > 0 && r.level > s.escape)) {
					break;
				}

				if (r.clearance <= 0.0 || r.level < 0.0) {
					lo = air_t < 0.0 ? t : air_t;
					hi = t;
					break;
				}

				air_t = t;
				float advance = r.clearance / descent;

				if (s.terrain) {
					float along = dot(dir, s.coarse.normal);
					float ground_approach = max(-along, 0.0) + 0.05;
					float headroom = r.level * s.lift - s.coarse.max_relief;
					advance = max(headroom / ground_approach, r.clearance / (ground_approach + TERRAIN_SHELL_RELIEF_SLOPE * sqrt(max(1.0 - along * along, 0.0))));
				}

				t += clamp(advance * 0.8, max(min_dt, t * pixel_angle * 3.0), max(s.max_step, t * pixel_angle * 6.0));
			}

			if (hi < 0.0) {
				discard;
			}

			for (int i = 0; i < 4 && lo < hi; i++) {
				float mid = 0.5 * (lo + hi);
				ShellSample r = shell_sample(s, eye + dir * mid);

				if (r.valid && (r.clearance <= 0.0 || r.level < 0.0)) {
					hi = mid;
				} else {
					lo = mid;
				}
			}

			ShellSample hit = shell_sample(s, eye + dir * hi);

			if (!hit.valid || (!s.terrain && displacement_model.HeightShellClip > 0.5 && (hit.uv.x < -0.001 || hit.uv.y < -0.001 || hit.uv.x > 1.001 || hit.uv.y > 1.001))) {
				discard;
			}

			if (!s.terrain) {
				tbn = prism_frame(s.mesh, hit.corners, hit.weights);
			}

			SSDMData data;
			data.uv = hit.uv;
			data.height = (clamp(hit.level, 0.0, 1.0) - s.midlevel) * s.lift;
			data.world_pos = eye + dir * hi;
			data.texture_pos = hit.foot;
			data.normal = float3(0.0);

			if (s.terrain) {
				float3 n = s.coarse.normal;
				float3 t1 = normalize(cross(n, abs(n.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
				float3 t2 = cross(n, t1);
				float e = max(hi * pixel_angle, 0.005);
				float center = hit.level * s.lift - hit.clearance;
				float dx = terrain_shell_relief(hit.foot + t1 * e, s.weights, s.gx, s.gy) - center;
				float dy = terrain_shell_relief(hit.foot + t2 * e, s.weights, s.gx, s.gy) - center;
				data.normal = normalize(n - (t1 * dx + t2 * dy) / e);
			}
			return data;
		}

		SSDMData get_terrain_shell_data(float shell, inout float3x3 tbn) {
			ShellState s;
			s.terrain = true;
			s.midlevel = 0.0;
			s.bounds = terrain_model.TerrainBounds;
			s.shell = shell;
			s.lift = shell * 1.1;
			s.max_step = shell * 3.0;
			s.escape = 1.25;
			s.hops = 0;
			s.eye_hops = 0;
			s.weights.uv = float2(-1.0);
			float scale = max(terrain_model.TerrainLayerScales.y, 0.0001);
			s.gx = float2[3](ddx(terrain_side_x_uv(in_position)) / scale, ddx(in_position.xz) / scale, ddx(terrain_side_z_uv(in_position)) / scale);
			s.gy = float2[3](ddy(terrain_side_x_uv(in_position)) / scale, ddy(in_position.xz) / scale, ddy(terrain_side_z_uv(in_position)) / scale);
			float2 edge = min(in_uv, 1.0 - in_uv);
			bool side = min(edge.x, edge.y) < 1e-4;
			float2 out_uv = edge.x < edge.y ? float2(in_uv.x < 0.5 ? -1.0 : 1.0, 0.0) : float2(0.0, in_uv.y < 0.5 ? -1.0 : 1.0);
			return shell_trace(s, !side && abs(in_tangent.w) > 1.5, side, float3(out_uv.x, 0.0, out_uv.y), tbn);
		}

		SSDMData get_prism_data(float shell, float2 duv1, float2 duv2, inout float3x3 tbn) {
			ShellState s;
			s.terrain = false;
			uint4 addresses = PBRBatchData(gbuffer_draw.batches).b[in_batch].addresses;
			s.mesh.vertices = PrismVertexData(packUint2x32(addresses.xy));
			s.mesh.extras = PrismVertexData(packUint2x32(PBRBatchData(gbuffer_draw.batches).b[in_batch].extras_address));
			s.mesh.indexed = (addresses.z | addresses.w) != 0u;
			s.mesh.indices = PrismIndexData(packUint2x32(addresses.zw));
			s.mesh.index_32 = PBRBatchData(gbuffer_draw.batches).b[in_batch].index_is_32 != 0u;
			s.mesh.world = PrismInstanceData(gbuffer_draw.instances).worlds[in_instance];
			s.mesh.normal_matrix = transpose(matrix_inverse(float3x3(s.mesh.world)));
			s.midlevel = displacement_model.HeightMidlevel;
			s.mesh.lift = shell;
			s.mesh.sink = shell * s.midlevel;
			s.tri = in_triangle;
			s.duv1 = duv1;
			s.duv2 = duv2;
			s.shell = shell;
			s.lift = s.mesh.lift;
			s.max_step = shell * 0.15;
			s.escape = 4.0;
			s.hops = 24;
			s.eye_hops = gbuffer_data.eye_near_height_shell != 0 ? 256 : 0;
			bool side = abs(in_tangent.w) > 2.5;

			float3 face = normalize(cross(ddx(in_position), ddy(in_position)));
			float3 outward = face;

			if (side) {
				s.tri = uint(prism_vertex_pivot(s.mesh.extras, prism_index(s.mesh, in_triangle, 0u)).x + 0.5);
				float3 middle = (prism_position(s.mesh, prism_index(s.mesh, s.tri, 0u)) + prism_position(s.mesh, prism_index(s.mesh, s.tri, 1u)) + prism_position(s.mesh, prism_index(s.mesh, s.tri, 2u))) / 3.0;
				outward = face * sign(dot(face, in_position - middle));
			}

			return shell_trace(s, !side && abs(in_tangent.w) > 1.5, side, outward, tbn);
		}
]=] or
			""
		) .. [[

		SSDMData get_ssdm_data(inout float3x3 tbn) {
			SSDMData data;
			data.uv = in_uv;
			data.height = 0.0;
			data.world_pos = in_position;
			data.texture_pos = ]] .. (
			tessellated and
			"in_texture_position" or
			"in_position"
		) .. [[;
			data.normal = float3(0.0);
			float3 dp1 = ddx(in_position);
			float3 dp2 = ddy(in_position);
			float2 duv1 = ddx(in_uv);
			float2 duv2 = ddy(in_uv);

]] .. (
			prism and
			not tessellated and
			"\t\t\tif (TERRAIN_LAYERS != 0 && terrain_model.TerrainShell > 0.0) return get_terrain_shell_data(terrain_model.TerrainShell, tbn);\n" or
			""
		) .. [[
			if (!has_heightmap()) {
				return data;
			}
]] .. (
			tessellated and
			"\t\t\treturn data;\n" or
			""
		) .. [[

]] .. (
			prism and
			[=[
			if (displacement_model.HeightShell > 0.0) {
				return get_prism_data(displacement_model.HeightShell, duv1, duv2, tbn);
			}
]=] or
			""
		) .. [[

			float3 N = tbn[2];
			float3 dp2perp = cross(dp2, N);
			float3 dp1perp = cross(N, dp1);
			float det = dot(dp1, dp2perp);

			if (abs(det) < 1e-12) {
				return data;
			}

			float3 grad_u = (dp2perp * duv1.x + dp1perp * duv2.x) / det;
			float3 grad_v = (dp2perp * duv1.y + dp1perp * duv2.y) / det;
			float3 V = get_view_dir_world(in_position);
			float facing = dot(V, N);
			float view_n = max(facing, 0.05);
			float2 height_size = float2(texture_size(TEXTURE(displacement_model.HeightTexture), 0));
			float texels_per_pixel = max(length(duv1 * height_size), length(duv2 * height_size));
			float fade = (1.0 - smoothstep(2.0, 6.0, texels_per_pixel)) * smoothstep(0.04, 0.2, facing);

			if (fade <= 0.0) {
				return data;
			}

			float thickness = displacement_model.HeightScale * fade / sqrt(max(length(grad_u) * length(grad_v), 1e-12));
			float2 uv_per_depth = -float2(dot(grad_u, V), dot(grad_v, V)) / view_n;
			float midlevel = displacement_model.HeightMidlevel;
			int layer_count = clamp(int(float(get_height_layers()) * (0.5 + 1.5 * (1.0 - view_n))), 4, 64);
			float layer_height = 1.0 / float(layer_count);
			float2 top_uv = in_uv - uv_per_depth * (1.0 - midlevel) * thickness;
			float2 uv_step = uv_per_depth * thickness * layer_height;
			float level = 1.0;
			float2 current_uv = top_uv;
			float current_height = TEXTURE(displacement_model.HeightTexture).SampleGrad(current_uv, duv1, duv2).r;
			float previous_level = level;

			for (int i = 0; i < 64; i++) {
				if (i >= layer_count || level <= current_height) {
					break;
				}

				previous_level = level;
				level -= layer_height;
				current_uv += uv_step;
				current_height = TEXTURE(displacement_model.HeightTexture).SampleGrad(current_uv, duv1, duv2).r;
			}

			float hit_level = level;

			if (level <= current_height) {
				float below = level;
				float above = previous_level;

				for (int i = 0; i < 5; i++) {
					float mid = 0.5 * (below + above);
					float2 mid_uv = top_uv + uv_per_depth * (1.0 - mid) * thickness;
					float mid_height = TEXTURE(displacement_model.HeightTexture).SampleGrad(mid_uv, duv1, duv2).r;

					if (mid <= mid_height) {
						below = mid;
					} else {
						above = mid;
					}
				}

				hit_level = 0.5 * (below + above);
			}

			data.uv = top_uv + uv_per_depth * (1.0 - hit_level) * thickness;
			data.height = (hit_level - midlevel) * thickness;
			data.world_pos = in_position + V * (max(data.height, 0.0) / view_n);
			data.texture_pos = data.world_pos;
			return data;
		}

		void main() {
			gbuffer_set_defaults();
			discard_lod_fade();
			float3x3 tbn = get_tbn();
			SSDMData displacement = get_ssdm_data(tbn);
			// alpha discard must come before the snow march: after it, Metal on M2 (KosmicKrisp) intermittently writes discarded fragments' garbage outputs
			float alpha = get_alpha_uv(displacement.uv);

			if (Decal && DecalFade) {
				alpha *= 1.0 - in_texture_blend;
			}

			if (Decal && DecalBorder && (any((displacement.uv < float2(0.0))) || any((displacement.uv > float2(1.0))))) discard;

			if (Decal && factor_model.DecalAlphaClean > 0.0) {
				alpha = clamp((alpha - factor_model.DecalAlphaClean) / (1.0 - 2.0 * factor_model.DecalAlphaClean), 0.0, 1.0);
			}

			float snow_clump = 0.0;

			// snow lies on a cut out card (leaves) in clumps, over its leaves and the gaps between them alike, never as a
			// coat on every leaf; how leafy the gaps are is only worked out where the card would be cut away
			if (AlphaTest) {
				float amount = snow_leaf_amount(displacement.world_pos, tbn[2]);

				if (amount > 0.0) snow_clump = snow_leaf_clump(displacement.world_pos, amount, alpha < factor_model.AlphaCutoff ? get_alpha_density(displacement.uv) : 1.0);
			}

			alpha = max(alpha, snow_clump);
			#ifdef LEAVE_AFTER_DISCARD
			bool was_helper = IsHelperLane();
			#endif
			compute_translucency_and_discard(alpha);
			#ifdef LEAVE_AFTER_DISCARD
			if (IsHelperLane() && !was_helper) return;
			#endif
			surface_snow_force = snow_clump;

			// the snow volume's mesh carries its cascade in its second uv and how packed it is in that one's fraction; the
			// cascade is clamped, since attributes evaluated just outside a triangle can step past it
			if (SnowSurface) {
				float cascade = clamp(floor(displacement.uv.y), 0.0, ]] .. (
			sky_columns.MAX_CASCADES - 1
		) .. [[.0);

				if (snow_volume_handed_over(displacement.world_pos, int(cascade))) discard;

				surface_snow_force = 1.0;
				surface_snow_packed = clamp((displacement.uv.y - cascade - 0.25) * 2.0, 0.0, 1.0);
			}
			]] .. (
			visibility_ids and
			[[
			set_visibility(]] .. (
				tessellated and
				"uint4(uint(gbuffer_draw.context), in_patch, in_primitive, 0u)" or
				"uint4(uint(gbuffer_draw.context) | (in_draw << 10u), in_instance, in_vertex[0] | (in_vertex[1] << 21u), (in_vertex[1] >> 11u) | (in_vertex[2] << 10u))"
			) .. [[);
			return;
			]] or
			""
		) .. [[

			Surface surface;
			surface.world_pos = displacement.world_pos;
			surface.geometric_N = tbn[2];
			prepare_terrain_layers(displacement.uv, displacement.texture_pos);
			init_surface_features(surface, displacement.uv);
			]] .. (
			layered_program and
			[[
			surface.clearcoat *= surface_program_eval(displacement.uv).clearcoat;
			surface.subsurface *= surface_program_eval(displacement.uv).subsurface;
			surface.occlusion = max(surface.occlusion, surface_program_eval(displacement.uv).occlusion);
			surface.eye = surface_program_eval(displacement.uv).eye;
			surface.eye_axis = surface_program_eval(displacement.uv).eye_axis;
			surface.eye_place = surface_program_eval(displacement.uv).eye_place;
			]] or
			""
		) .. [[
			surface.alpha = alpha;
			surface.albedo = get_albedo_world(displacement.uv, displacement.world_pos);

			if (VertexTint) surface.albedo *= in_vertex_color.rgb;
			surface.N = dot(displacement.normal, displacement.normal) > 0.0 ? displacement.normal : get_normal(displacement.uv, tbn);
			#if SURFACE_PARAMS_STRAND
			surface.strand_T = DoubleSided && front_facing ? -tbn[1] : tbn[1];
			surface.strand_tilt = strand_tilt_at(displacement.uv);
			#endif
			#if SURFACE_PARAMS_SKIN_DETAIL
			apply_skin_layers(surface, displacement.uv, 1.0 - in_vertex_color.z);
			apply_skin_detail(surface, displacement.uv, tbn, in_vertex_color.x - in_vertex_color.y);
			#endif
			#if SURFACE_PARAMS_WRINKLES
			apply_wrinkles(surface, displacement.uv, tbn, in_vertex_color);
			apply_seams(surface, displacement.uv, in_texture_blend);
			#endif
			#if SURFACE_PARAMS_GRIME
			float grime_ground = in_instance_weathering.y;
			float4 weathering = surface.grime > 0.0 ? grime_cache_sample(surface.world_pos, surface.geometric_N, gbuffer_data.camera_position.xyz, grime_ground) : float4(0.0);

			if (gbuffer_data.grime_debug != 0 && surface.grime > 0.0) {
				surface.albedo = all(weathering == float4(0.0)) ? float3(1.0, 0.0, 1.0) : max(float3(weathering.x, weathering.z, weathering.w), float3(weathering.y));
			}

			apply_surface_grime(surface, weathering, float2(in_instance_weathering.x, grime_ground), surface.texture_cavity > 0.0 ? get_texture_cavity(displacement.uv) * surface.texture_cavity : 0.0);
			#endif
			apply_ground_dust(surface, gbuffer_data.ground_dust, in_instance_weathering.y);
			SurfaceWeather weather;
			prepare_surface_weather(surface, weather);

			// a card's snow is its clumps alone (surface_snow_force)
			if (AlphaTest) weather.snow_scale = 0.0;
			weather.hollow = 0.0;
			#if SURFACE_PARAMS_GRIME
			weather.hollow = weathering.x;
			#endif
			SurfaceConditions conditions;
			bool has_conditions = sample_surface_conditions(surface.world_pos, surface.geometric_N, in_instance_dynamic, in_effect_position, in_effect_normal, conditions);

			if (has_conditions) weather_surface_conditions(conditions, weather);

			apply_surface_weather(surface, weather);
			apply_beach_wetness(surface, weather);

			if (has_conditions) {
				float consumed = apply_surface_conditions(surface, weather, conditions);

				if (AlphaTest && consumed > frac(52.9829189 * frac(dot(frag_position.xy, float2(0.06711056, 0.00583715))))) discard;
			}

			apply_surface_overlays(surface, weather, in_instance_overlay, in_effect_position, in_effect_normal, in_uv);
			weather_surface_features(surface, weather);
			face_surface_features(surface, DoubleSided && front_facing);
			surface.roughness_alpha = get_antialiased_roughness(surface.N, surface.roughness_alpha);

			if (gbuffer_data.normal_source == 1) {
				surface.N = tbn[2];
			} else if (gbuffer_data.normal_source == 2) {
				surface.N = get_normal_map(displacement.uv);
			}

			if (in_instance_dynamic >= 1.5) surface.decal_receiver = 0.0;

			write_surface_features(surface);
			write_velocity(displacement.world_pos, in_prev_position + (displacement.world_pos - in_position));
			]] .. (
			write_depth and
			[[
			float3 depth_position = displacement.world_pos;

			if (Decal && surface_snow_force <= 0.0) {
				float3 to_camera = gbuffer_data.camera_position.xyz - depth_position;
				float camera_distance = max(length(to_camera), 0.0001);
				depth_position += to_camera / camera_distance * (camera_distance * DECAL_DEPTH_BIAS_RELATIVE + DECAL_DEPTH_BIAS_ABSOLUTE);
			}

			frag_depth = get_projected_depth(depth_position);]] or
			""
		) .. [[
		}
	]]
end

local passes = {}

for _, write_depth in ipairs({false, true}) do
	local suffix = write_depth and "_height_map" or ""
	local fragment_shader = build_ssdm_fragment_shader(write_depth)
	local classic = {
		["gbuffer" .. suffix] = function(bits)
			return build_base_pass(fragment_shader, false, nil, bits)
		end,
		["gbuffer_anim" .. suffix] = function(bits)
			return build_base_pass(fragment_shader, true, nil, bits)
		end,
		["gbuffer_instanced" .. suffix] = function(bits)
			return build_instanced_pass(fragment_shader, bits)
		end,
	}

	for _, name in ipairs{"gbuffer" .. suffix, "gbuffer_anim" .. suffix, "gbuffer_instanced" .. suffix} do
		local pass = classic[name](0)
		pass.Name = name

		if name ~= "gbuffer" then
			pass.DrawInPrerender = false
			pass.DontCreateFramebuffers = true
		end

		list.insert(passes, pass)
		render3d.RegisterPipelineVariants(
			name,
			{
				prewarm = {},
				label = shader_features.GetName,
				save = shader_features.GetName,
				load = shader_features.GetBits,
				build = function(bits)
					local variant = classic[name](bits)
					variant.Name = name
					variant.DrawInPrerender = false
					variant.DontCreateFramebuffers = true
					variant.OnDraw = nil
					variant.OnPreDraw = nil
					return variant
				end,
			}
		)
	end
end

do
	local SHAPE_NAMES = {
		[scene_draw.SHAPE_PLAIN] = "plain",
		[scene_draw.SHAPE_RELIEF] = "relief",
		[scene_draw.SHAPE_NEARER] = "nearer",
		[scene_draw.SHAPE_IDS] = "ids",
	}
	local FEATURES = shader_features.ALL - shader_features.REFRACTION
	-- only lean variants are built up front; a variant with features compiles when a row needs it,
	-- and the row draws through the lean nearer variant (draw.SetVariantKind) until then
	local prewarm = {
		scene_draw.GetVariant(scene_draw.SHAPE_PLAIN, 0),
		scene_draw.GetVariant(scene_draw.SHAPE_RELIEF, 0),
		scene_draw.GetVariant(scene_draw.SHAPE_NEARER, 0),
	}

	if visibility.enabled then
		list.insert(prewarm, scene_draw.GetVariant(scene_draw.SHAPE_IDS, 0))
	else
		list.insert(prewarm, scene_draw.GetVariant(scene_draw.SHAPE_PLAIN, shader_features.SOLID))
	end

	render3d.RegisterPipelineVariants(
		"gbuffer_multi_draw",
		{
			prewarm = prewarm,
			save = scene_draw.SaveVariant,
			load = scene_draw.LoadVariant,
			label = function(variant)
				local features = shader_features.GetName(scene_draw.GetVariantBits(variant))

				if scene_draw.IsProgramVariant(variant) then
					return "program," .. scene_draw.GetVariantProgram(variant).name .. (
							features ~= "" and
							"," .. features or
							""
						)
				end

				return SHAPE_NAMES[scene_draw.GetVariantShape(variant)] .. (
						features ~= "" and
						"," .. features or
						""
					)
			end,
			build = function(variant)
				-- a surface program draws through the plain shape with no features but those of a layered one's material, so
				-- only its own code is compiled
				if scene_draw.IsProgramVariant(variant) then
					return build_multi_draw_pass(
						build_ssdm_fragment_shader(false, true, false, false, scene_draw.GetVariantProgram(variant).layered),
						scene_draw.GetVariantBits(variant),
						false,
						nil,
						scene_draw.GetVariantProgram(variant).source
					)
				end

				local shape = scene_draw.GetVariantShape(variant)
				local visibility_ids = shape == scene_draw.SHAPE_IDS
				-- snow lying on everything moves hits nearer than the triangle, so the nearer shape cannot promise a less or equal depth
				local pass = build_multi_draw_pass(
					build_ssdm_fragment_shader(
						shape == scene_draw.SHAPE_RELIEF or shape == scene_draw.SHAPE_NEARER,
						true,
						false,
						visibility_ids
					),
					scene_draw.GetVariantBits(variant),
					visibility_ids
				)

				-- shell hits of entry fragments lie behind them, so the rasterized depth is a bound that keeps early depth rejection; hits marched from an eye inside the relief lie in front and only matter when something else sits between them and their exit surface
				if shape == scene_draw.SHAPE_RELIEF then pass.Fragment.Depth = "less_equal" end

				-- SV_PrimitiveID would do for CUTOUT_LAYER too, but reading it makes every triangle slower
				if visibility_ids then
					pass.Fragment.CustomDeclarations = pass.Fragment.CustomDeclarations .. string.format(
							"[vk::location(%d)] nointerpolation in uint in_draw;\n[vk::location(%d)] pervertex in uint in_vertex[3];\n#define CUTOUT_LAYER in_vertex[0]\n",
							pass.Vertex.BatchLocation + 3,
							pass.Vertex.BatchLocation + 4
						)
				end

				return pass
			end,
		}
	)
	scene_draw.SetVariantKind(0, {"gbuffer_multi_draw"}, FEATURES, true)

	if visibility.enabled then
		visibility.SetCamera(camera_block, orientation.FRONT_FACE)
		software_raster.SetCameraBlock(camera_block)
		visibility.SetKind(
			visibility.KIND_MULTI_DRAW,
			{
				indexed = true,
				second_bin_defines = "#define VERTEX_ANIMATION_OFFSET visibility_offset\n#define VERTEX_ANIMATION_PREVIOUS_OFFSET visibility_previous_offset",
				build = function(bits)
					return build_multi_draw_pass(build_ssdm_fragment_shader(false, true), bits)
				end,
			}
		)
		visibility.SetKind(
			visibility.KIND_TESSELLATION,
			{
				indexed = false,
				declarations = tessellation.VISIBILITY_DECLARATIONS,
				prepare = tessellation.VISIBILITY_PREPARE,
				classify = tessellation.VISIBILITY_CLASSIFY,
				merge_second_bin = true,
				classify_declarations = tessellation.VISIBILITY_CLASSIFY_DECLARATIONS,
				second_bin_defines = "#define TESS_SAMPLE_CACHED visibility_tess_cache\n#define VERTEX_ANIMATION_STATIC",
				before_fragment = "tess_batch = in_batch;",
				build = function(bits)
					return build_multi_draw_pass(
						build_ssdm_fragment_shader(false, true, true),
						bits,
						false,
						tessellation.CreateVertexStage({camera_block, multi_draw_block}, bits)
					)
				end,
			}
		)
	end

	render3d.RegisterPipelineVariants(
		tessellation.name,
		{
			prewarm = {},
			save = scene_draw.SaveVariant,
			load = scene_draw.LoadVariant,
			label = function(variant)
				local features = shader_features.GetName(scene_draw.GetVariantBits(variant))
				return "tessellated" .. (features ~= "" and "," .. features or "")
			end,
			build = function(variant)
				local visibility_ids = scene_draw.GetVariantShape(variant) == scene_draw.SHAPE_IDS
				local pass = build_multi_draw_pass(
					build_ssdm_fragment_shader(false, true, true, visibility_ids),
					scene_draw.GetVariantBits(variant),
					visibility_ids,
					tessellation.CreateVertexStage({camera_block, multi_draw_block}, scene_draw.GetVariantBits(variant))
				)
				pass.Name = tessellation.name

				if visibility_ids then
					pass.Fragment.CustomDeclarations = pass.Fragment.CustomDeclarations .. string.format(
							"[vk::location(%d)] nointerpolation in uint in_patch;\n[vk::location(%d)] nointerpolation in uint in_primitive;\n",
							pass.Vertex.BatchLocation + 3,
							pass.Vertex.BatchLocation + 4
						)
				end

				return pass
			end,
		}
	)
	render3d.RegisterPipelineVariants(
		cluster_stream.name,
		{
			prewarm = {},
			save = scene_draw.SaveVariant,
			load = scene_draw.LoadVariant,
			label = function(variant)
				local features = shader_features.GetName(scene_draw.GetVariantBits(variant))
				return "cluster_stream" .. (features ~= "" and "," .. features or "")
			end,
			build = function(variant)
				local pass = build_multi_draw_pass(
					build_ssdm_fragment_shader(false, true, true),
					scene_draw.GetVariantBits(variant),
					false,
					cluster_stream.CreateVertexStage({camera_block, multi_draw_block}, scene_draw.GetVariantBits(variant))
				)
				pass.Name = cluster_stream.name
				return pass
			end,
		}
	)
end

for _, extra in ipairs(gbuffer_extras) do
	if extra.BuildPass then list.insert(passes, extra.BuildPass(passes[1])) end
end

if visibility.enabled then
	list.insert(
		passes,
		software_raster.BuildEmitPass(build_base_pass("void main() {}", false, nil, 0))
	)
end

return RenderPass.RegisterPass{
	Name = "gbuffer",
	Pipelines = passes,
}
