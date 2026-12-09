local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local VertexBuffer = import("goluwa/render/vertex_buffer.lua")
local IndexBuffer = import("goluwa/render/index_buffer.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Entity = import("goluwa/entities/entity.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local snow_surface = {}
-- the snow lying on the topmost surfaces as a mesh of its own: a grid over the snow map whose vertices a compute pass
-- puts on the snow's top whenever the map is built, drawn like any surface with the snow's look; it carries the
-- snow's thickness in its uv, and where that thins out the surface under it shows
snow_surface.CELLS = 512
local SAMPLES = snow_surface.CELLS + 1
local VERTEX_COUNT = SAMPLES * SAMPLES
local state = {}
local params = {inverse = ffi.new("float[16]")}

local function get_pipeline()
	if state.pipeline then return state.pipeline end

	state.pipeline = EasyPipelineCompute.New{
		Name = "snow_surface",
		DescriptorSetCount = 4,
		LocalSize = {x = 64, y = 1, z = 1},
		SampledImages = {{Name = "snow_map"}},
		UniformBuffers = {
			{
				Name = "snow_surface_params",
				Block = {
					{"inverse", "mat4"},
					{"vertices", "uint64_t"},
					{"size", "int"},
					{"samples", "int"},
					{"depth_per_meter", "float"},
				},
				Write = function(self, block)
					ffi.copy(block.inverse, params.inverse, 64)
					block.vertices = params.vertices
					block.size = params.size
					block.samples = SAMPLES
					block.depth_per_meter = params.depth_per_meter
					return block
				end,
			},
		},
		CustomDeclarations = [[
			layout(buffer_reference, scalar) buffer SnowVertices { float v[]; };
			]] .. vertex_layout.BuildGlslAccessors("snow_vertices", "SnowVertices", true) .. [[
		]],
		Shader = [[
			// the snow's top over a grid point, x the snow map's top depth and y the surface's; the map holds 2 where it
			// saw nothing
			vec2 snow_at(ivec2 grid) {
				ivec2 size = ivec2(snow_surface_params.size);
				vec2 uv = vec2(grid) / float(snow_surface_params.samples - 1);
				return texelFetch(snow_map, clamp(ivec2(uv * vec2(size)), ivec2(0), size - 1), 0).rg;
			}

			vec3 snow_world(ivec2 grid, float depth) {
				vec2 uv = vec2(grid) / float(snow_surface_params.samples - 1);
				vec4 p = snow_surface_params.inverse * vec4(uv * 2.0 - 1.0, depth, 1.0);
				return p.xyz / p.w;
			}

			void main() {
				int i = int(gl_GlobalInvocationID.x);
				int samples = snow_surface_params.samples;

				if (i >= samples * samples) return;

				ivec2 grid = ivec2(i % samples, i / samples);
				vec2 here = snow_at(grid);
				SnowVertices vertices = SnowVertices(snow_surface_params.vertices);
				uint vertex = uint(i);

				// nothing below: a position that is not a number drops every triangle touching it
				if (here.x > 1.5) {
					snow_vertices_set_position(vertices, vertex, vec3(uintBitsToFloat(0x7fc00000u)));
					snow_vertices_set_normal(vertices, vertex, vec3(0.0, 1.0, 0.0));
					snow_vertices_set_uv(vertices, vertex, vec2(-1.0, 0.0));
					snow_vertices_set_tangent(vertices, vertex, vec4(1.0, 0.0, 0.0, 1.0));
					return;
				}

				vec3 position = snow_world(grid, here.x);
				vec3 sides[4];
				const ivec2 OFFSETS[4] = ivec2[4](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1));
				// a step to a neighbour steeper than any slope snow lies on is the edge of a roof or a wall: the triangles
				// across it would hang a curtain of snow down to the ground, so the vertex at its foot drops them and the
				// one on top keeps its snow out to the edge
				float spacing = distance(snow_world(ivec2(0), 0.0), snow_world(ivec2(1, 0), 0.0));
				float jump = (0.5 + 1.5 * spacing) * snow_surface_params.depth_per_meter;
				bool edge = false;

				for (int k = 0; k < 4; k++) {
					ivec2 other = clamp(grid + OFFSETS[k], ivec2(0), ivec2(samples - 1));
					vec2 s = snow_at(other);
					edge = edge || s.x > 1.5 || here.x - s.x > jump;
					sides[k] = s.x > 1.5 ? position : snow_world(other, s.x);
				}

				if (edge) {
					snow_vertices_set_position(vertices, vertex, vec3(uintBitsToFloat(0x7fc00000u)));
					snow_vertices_set_normal(vertices, vertex, vec3(0.0, 1.0, 0.0));
					snow_vertices_set_uv(vertices, vertex, vec2(-1.0, 0.0));
					snow_vertices_set_tangent(vertices, vertex, vec4(1.0, 0.0, 0.0, 1.0));
					return;
				}

				vec3 normal = cross(sides[2] - sides[3], sides[0] - sides[1]);
				normal = dot(normal, normal) > 1e-12 ? normalize(normal) : vec3(0.0, 1.0, 0.0);

				if (normal.y < 0.0) normal = -normal;

				vec3 tangent = normalize(sides[0] - sides[1] + vec3(1e-6, 0.0, 0.0));
				snow_vertices_set_position(vertices, vertex, position);
				snow_vertices_set_normal(vertices, vertex, normal);
				snow_vertices_set_uv(vertices, vertex, vec2((here.y - here.x) / snow_surface_params.depth_per_meter, 0.0));
				snow_vertices_set_tangent(vertices, vertex, vec4(tangent, 1.0));
			}
		]],
	}
	return state.pipeline
end

local function create_mesh()
	local vertices = Polygon3D.VertexType(VERTEX_COUNT)

	for i = 0, VERTEX_COUNT - 1 do
		vertices[i].normal[1] = 1
		vertices[i].tangent[0] = 1
		vertices[i].tangent[3] = 1
	end

	local cells = snow_surface.CELLS
	local indices = ffi.new("uint32_t[?]", cells * cells * 6)
	local index = 0

	for z = 0, cells - 1 do
		for x = 0, cells - 1 do
			local p00 = z * SAMPLES + x
			local p10 = p00 + 1
			local p01 = p00 + SAMPLES
			local p11 = p01 + 1
			indices[index] = p00
			indices[index + 1] = p11
			indices[index + 2] = p01
			indices[index + 3] = p00
			indices[index + 4] = p10
			indices[index + 5] = p11
			index = index + 6
		end
	end

	state.vertex_buffer = VertexBuffer.New(
		VERTEX_COUNT,
		vertex_layout.GetAttributes(0, "core"),
		"snow surface vertices",
		"device"
	)
	state.index_buffer = IndexBuffer.FromPointer(indices, index, "uint32_t", "snow surface indices", false)
	state.uniform_extras = vertex_layout.GetUniformExtras(vertices, VERTEX_COUNT)
	state.polygon = Polygon3D.New()
	state.polygon:UseVertexBuffer(
		state.vertex_buffer,
		state.index_buffer,
		AABB(0, 0, 0, 0, 0, 0),
		state.uniform_extras
	)
	state.material = Material.New{
		Name = "snow_surface",
		SnowSurface = true,
		DoubleSided = true,
		Roughness = 0.75,
		Metallic = 0,
	}
	state.entity = Entity.New{Name = "snow_surface", Parent = Entity.World}
	state.entity:AddComponent("transform")
	local visual = state.entity:AddComponent("visual")
	visual:SetCastShadows(false)
	visual:SetInSceneBVH(false)
	visual:SetUseOcclusionCulling(false)
	visual:SetCullDistance(1e8)
	state.visual = visual
	local primitive_entity = Entity.New{Name = "snow_surface_primitive", Parent = state.entity}
	primitive_entity:AddComponent("transform")
	state.primitive = primitive_entity:AddComponent("visual_primitive")
end

-- the world box the light space box of the snow map covers
local function get_world_aabb(inverse)
	local box = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)

	for i = 0, 7 do
		local x, y, z = i % 2 * 2 - 1, math.floor(i / 2) % 2 * 2 - 1, math.floor(i / 4) % 2
		local wx, wy, wz = inverse:TransformVectorUnpacked(x, y, z)
		box.min_x, box.min_y, box.min_z = math.min(box.min_x, wx), math.min(box.min_y, wy), math.min(box.min_z, wz)
		box.max_x, box.max_y, box.max_z = math.max(box.max_x, wx), math.max(box.max_y, wy), math.max(box.max_z, wz)
	end

	return box
end

-- records putting the grid on the snow's top from snow_map (the light space matrix m it was built with); the caller
-- orders it after the map is written
function snow_surface.Build(cmd, snow_map, m, size, depth_per_meter)
	if not state.vertex_buffer then create_mesh() end

	local inverse = m:GetInverse(Matrix44())
	inverse:CopyToFloatPointer(params.inverse)
	params.vertices = state.vertex_buffer.buffer:GetDeviceAddress()
	params.size = size
	params.depth_per_meter = depth_per_meter
	local pipeline = get_pipeline()
	local slot = ((render.GetCurrentFrame() or 1) - 1) % 4 + 1
	pipeline:BindSampledImage(cmd, slot, "snow_map", snow_map)
	pipeline:UploadConstants()
	pipeline.pipeline:Dispatch(cmd, math.ceil(VERTEX_COUNT / 64), 1, 1, slot, pipeline.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	state.polygon:SetAABB(get_world_aabb(inverse))

	if state.primitive:GetPolygon3D() ~= state.polygon then
		state.primitive:SetPolygon3D(state.polygon)
		state.primitive:SetMaterial(state.material)
	end

	state.visual:BuildAABB()
	state.visual:SetVisible(true)
end

function snow_surface.Hide()
	if state.visual then state.visual:SetVisible(false) end
end

return snow_surface
