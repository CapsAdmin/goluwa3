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
local snow_press = import("goluwa/render3d/weather/snow_press.lua")
local snow_surface = {}
-- the snow lying on the topmost surfaces as a mesh of its own: a grid over the snow map whose vertices a compute pass
-- puts on the snow's top whenever the map is built, drawn like any surface with the snow's look; it carries the
-- snow's thickness in its uv, and where that thins out the surface under it shows
-- one mesh must stay under 2^21 triangles (the visibility buffer's index bits)
snow_surface.MAX_CELLS = 1000
-- the levels around the camera share the fine snow map, each a square of it half its size (from the map's centre),
-- and give way to the next finer one; the coarse map's mesh is the level past them
snow_surface.LEVELS = 3
-- the ground, the caps on narrow things and the snow on canopies, a mesh per level each (the canopy only near)
snow_surface.MAX_SURFACES = 3 * snow_surface.LEVELS + 2
local shared = {}
local params = {
	inverse = ffi.new("float[16]"),
	coarse_matrix = ffi.new("float[16]"),
	coarse_inverse = ffi.new("float[16]"),
	coarse_size = 0,
	blend = 0,
	caps = 0,
	grid_min = {0, 0},
	grid_count = {0, 0},
}

local function get_pipeline()
	if shared.pipeline then return shared.pipeline end

	shared.pipeline = EasyPipelineCompute.New{
		Name = "snow_surface",
		DescriptorSetCount = 2 * snow_surface.MAX_SURFACES,
		LocalSize = {x = 64, y = 1, z = 1},
		SampledImages = {{Name = "snow_map"}, {Name = "coarse_map"}},
		StorageImages = {{Name = "press_map", Format = "r32ui", Access = "readonly", Type = "uimage2D"}},
		UniformBuffers = {
			{
				Name = "snow_surface_params",
				Block = {
					{"inverse", "mat4"},
					{"vertices", "uint64_t"},
					{"size", "int"},
					{"samples", "int"},
					{"depth_per_meter", "float"},
					{"level", "float"},
					{"half_size", "float"},
					{"coarse_matrix", "mat4"},
					{"coarse_inverse", "mat4"},
					{"coarse_size", "int"},
					{"blend", "int"},
					{"caps", "int"},
					{"step_jump", "float"},
					{"step_slope", "float"},
					{"max_edge", "float"},
					{"grid_min", "ivec2"},
					{"grid_count", "ivec2"},
					unpack(snow_press.BLOCK),
				},
				Write = function(self, block)
					ffi.copy(block.inverse, params.inverse, 64)
					block.vertices = params.vertices
					block.size = params.size
					block.samples = params.samples
					block.depth_per_meter = params.depth_per_meter
					block.level = params.level
					block.half_size = params.half_size
					ffi.copy(block.coarse_matrix, params.coarse_matrix, 64)
					ffi.copy(block.coarse_inverse, params.coarse_inverse, 64)
					block.coarse_size = params.coarse_size
					block.blend = params.blend
					block.caps = params.caps
					block.step_jump = params.step_jump
					block.step_slope = params.step_slope
					block.max_edge = params.max_edge
					block.grid_min[0], block.grid_min[1] = params.grid_min[1], params.grid_min[2]
					block.grid_count[0], block.grid_count[1] = params.grid_count[1], params.grid_count[2]
					snow_press.WriteBlock(block)
					return block
				end,
			},
		},
		CustomDeclarations = [[
			layout(buffer_reference, scalar) buffer SnowVertices { float v[]; };
			]] .. vertex_layout.BuildGlslAccessors("snow_vertices", "SnowVertices", true) .. [[
		]],
		Shader = snow_press.GetGLSL("press_map", "snow_surface_params") .. [[
			// snow pressed down where something went through it: the top lowered straight down to the pressed height,
			// packed to no less than a share of its depth; a press far below the surface is one on another layer
			// (the ground under a roof) and leaves it alone. w is how pressed it is, 0 to 1
			vec4 snow_pressed(vec3 top, float surface_y) {
				float pressed = snow_pressed_height(top, top.y);
				float packed = mix(surface_y, top.y, snow_surface_params.press_packed);

				if (pressed >= top.y - 1e-4 || pressed < surface_y - (top.y - surface_y)) return vec4(top, 0.0);

				float y = max(pressed, packed);
				return vec4(top.x, y, top.z, (top.y - y) / max(top.y - packed, 1e-6));
			}

			// the snow's top over a grid point, x the snow map's top depth and y the surface's; the map holds 2 where it
			// saw nothing
			vec2 grid_uv(ivec2 grid) {
				return 0.5 + (vec2(grid) / float(snow_surface_params.samples - 1) - 0.5) * 2.0 * snow_surface_params.half_size;
			}

			vec2 snow_at(ivec2 grid) {
				ivec2 size = ivec2(snow_surface_params.size);
				vec2 uv = grid_uv(grid);
				return texelFetch(snow_map, clamp(ivec2(uv * vec2(size)), ivec2(0), size - 1), 0).rg;
			}

			vec3 snow_world(ivec2 grid, float depth) {
				vec2 uv = grid_uv(grid);
				vec4 p = snow_surface_params.inverse * vec4(uv * 2.0 - 1.0, depth, 1.0);
				return p.xyz / p.w;
			}

			void main() {
				int i = int(gl_GlobalInvocationID.x);
				int samples = snow_surface_params.samples;
				ivec2 count = snow_surface_params.grid_count;

				if (i >= count.x * count.y) return;

				ivec2 grid = snow_surface_params.grid_min + ivec2(i % count.x, i / count.x);
				i = grid.y * samples + grid.x;
				vec2 here = snow_at(grid);
				SnowVertices vertices = SnowVertices(snow_surface_params.vertices);
				uint vertex = uint(i);

				// nothing below: a position that is not a number drops every triangle touching it. caps lie on narrow tops
				// and end at their rim, so where they are bare (the steep side of a post under a rail) they are empty
				bool caps = snow_surface_params.caps != 0;
				float bare_thickness = 0.005 * snow_surface_params.depth_per_meter;

				if (here.x > 1.5 || caps && here.y - here.x <= bare_thickness) {
					snow_vertices_set_position(vertices, vertex, vec3(uintBitsToFloat(0x7fc00000u)));
					snow_vertices_set_normal(vertices, vertex, vec3(0.0, 1.0, 0.0));
					snow_vertices_set_uv(vertices, vertex, vec2(-1.0, 0.0));
					snow_vertices_set_tangent(vertices, vertex, vec4(1.0, 0.0, 0.0, 1.0));
					return;
				}

				vec3 position = snow_world(grid, here.x);
				vec3 sides[4];
				float side_surfaces[4];
				const ivec2 OFFSETS[4] = ivec2[4](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1));
				// a ledge to a neighbour (as the snow passes judge one) is the edge of a roof, a rail or a wall: the
				// triangles across it would hang a curtain of snow down to the ground, so the vertex at its foot drops them;
				// the one on top is the snow's rim, put on the surface it lies on, so the snow there comes down onto the
				// edge as a dome instead of floating above it with nothing under its side. caps have only empty map around
				// them, which is the edge of what they lie on
				bool edge = false;
				bool rim = false;
				bool snow_beside = false;
				float jump = snow_surface_params.step_jump;
				float steep = snow_surface_params.step_slope;

				for (int k = 0; k < 4; k++) {
					ivec2 other = clamp(grid + OFFSETS[k], ivec2(0), ivec2(samples - 1));
					vec2 s = snow_at(other);
					bool empty = s.x > 1.5 || caps && s.y - s.x <= bare_thickness;
					sides[k] = !empty ? snow_world(other, s.x) : caps ? snow_world(grid, here.y) : position;
					side_surfaces[k] = empty ? sides[k].y : snow_world(other, s.y).y;
					vec3 rise = sides[k] - position;
					edge = edge || empty && !caps || rise.y > jump && rise.y > steep * length(rise.xz);
					rim = rim || empty && caps || -rise.y > jump && -rise.y > steep * length(rise.xz);
					bool ledge = abs(rise.y) > jump && abs(rise.y) > steep * length(rise.xz);
					snow_beside = snow_beside || !empty && !ledge && s.y - s.x > bare_thickness;
				}

				// where nothing lies (too steep to hold snow) the mesh drops out, except beside snow on the same surface (not
				// across a ledge), where it thins out to nothing; a rim is the edge of snow lying on top, which bare steep ground (a sphere's flank) has none of
				bool bare = here.y - here.x <= bare_thickness;
				edge = edge || bare && !snow_beside;
				rim = rim && !bare;

				if (edge) {
					snow_vertices_set_position(vertices, vertex, vec3(uintBitsToFloat(0x7fc00000u)));
					snow_vertices_set_normal(vertices, vertex, vec3(0.0, 1.0, 0.0));
					snow_vertices_set_uv(vertices, vertex, vec2(-1.0, 0.0));
					snow_vertices_set_tangent(vertices, vertex, vec4(1.0, 0.0, 0.0, 1.0));
					return;
				}

				bool pressable = !caps && !rim;

				if (pressable) {
					for (int k = 0; k < 4; k++) sides[k] = snow_pressed(sides[k], side_surfaces[k]).xyz;
				}

				vec3 normal = cross(sides[2] - sides[3], sides[0] - sides[1]);
				normal = dot(normal, normal) > 1e-12 ? normalize(normal) : vec3(0.0, 1.0, 0.0);

				if (normal.y < 0.0) normal = -normal;

				vec3 tangent = normalize(sides[0] - sides[1] + vec3(1e-6, 0.0, 0.0));
				float thickness = (here.y - here.x) / snow_surface_params.depth_per_meter;

				// toward the edge of the fine map the snow turns into the coarse map's, which its passes shape somewhat
				// differently, so the two meet without a step; both look along the fall, so a point moves along its ray
				if (snow_surface_params.blend != 0 && !rim) {
					vec2 uv = grid_uv(grid);
					float w = smoothstep(0.8, 1.0, max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2.0);
					vec4 c = snow_surface_params.coarse_matrix * vec4(position, 1.0);
					vec2 coarse_uv = c.xy / c.w * 0.5 + 0.5;
					ivec2 coarse_size = ivec2(snow_surface_params.coarse_size);
					vec2 coarse = texelFetch(coarse_map, clamp(ivec2(coarse_uv * vec2(coarse_size)), ivec2(0), coarse_size - 1), 0).rg;

					vec4 top = snow_surface_params.coarse_inverse * vec4(c.xy / c.w, coarse.x, 1.0);

					// the coarse map sees a step (a roof's edge) a texel of its own away from where the fine one does; across
					// it the two are on different surfaces, and turning one into the other would stretch a slab between them
					if (w > 0.0 && coarse.x < 1.5 && abs(top.y / top.w - position.y) < snow_surface_params.step_jump) {
						position = mix(position, top.xyz / top.w, w);
						thickness = mix(thickness, (coarse.y - coarse.x) / snow_surface_params.depth_per_meter, w);
					}
				}

				float packed = 0.0;

				if (pressable) {
					vec4 pressed = snow_pressed(position, snow_world(grid, here.y).y);
					position = pressed.xyz;
					packed = pressed.w;
					thickness *= 1.0 - packed * (1.0 - snow_surface_params.press_packed);
				}

				position = rim ? snow_world(grid, here.y) : position;
				// whatever the rules above missed, snow is never a long sliver: a vertex with an edge longer than snow
				// stands (its depth, leaning along the fall) drops its triangles and leaves a cell bare instead
				float longest = 0.0;

				for (int k = 0; k < 4; k++) {
					if (snow_at(clamp(grid + OFFSETS[k], ivec2(0), ivec2(samples - 1))).x < 1.5) longest = max(longest, distance(sides[k], position));
				}

				for (int k = -1; k <= 1; k += 2) {
					ivec2 other = clamp(grid + ivec2(k), ivec2(0), ivec2(samples - 1));
					vec2 s = snow_at(other);

					if (s.x < 1.5) longest = max(longest, distance(snow_world(other, s.x), position));
				}

				if (longest > snow_surface_params.max_edge) {
					snow_vertices_set_position(vertices, vertex, vec3(uintBitsToFloat(0x7fc00000u)));
					snow_vertices_set_normal(vertices, vertex, vec3(0.0, 1.0, 0.0));
					snow_vertices_set_uv(vertices, vertex, vec2(-1.0, 0.0));
					snow_vertices_set_tangent(vertices, vertex, vec4(1.0, 0.0, 0.0, 1.0));
					return;
				}

				// how packed the snow is rides in the fraction of the level
				snow_vertices_set_position(vertices, vertex, position);
				snow_vertices_set_normal(vertices, vertex, normal);
				snow_vertices_set_uv(vertices, vertex, vec2(rim ? 1.0 : thickness, snow_surface_params.level + packed * 0.45));
				snow_vertices_set_tangent(vertices, vertex, vec4(tangent, 1.0));
			}
		]],
	}
	return shared.pipeline
end

-- a snow mesh over the square of its snow map within half_size of the centre (in uv), carrying its level in its uv's
-- y so the next finer one takes over where it covers; caps is set for a mesh of the caps on narrow things, whose map is
-- empty around them. each takes two of the pipeline's descriptor slots
local SnowSurface = {}
SnowSurface.__index = SnowSurface
local count = 0

function snow_surface.New(name, level, half_size, cells, caps)
	assert(cells <= snow_surface.MAX_CELLS, "too many snow surface cells")
	assert(
		count < snow_surface.MAX_SURFACES,
		"too many snow surfaces for the descriptor slots"
	)
	count = count + 1
	return setmetatable(
		{
			name = name,
			level = level,
			half_size = half_size,
			cells = cells,
			caps = caps or false,
			slot_base = (count - 1) * 2,
		},
		SnowSurface
	)
end

local function create_mesh(state)
	local cells = state.cells
	local samples = cells + 1
	local vertex_count = samples * samples
	local vertices = Polygon3D.VertexType(vertex_count)

	for i = 0, vertex_count - 1 do
		vertices[i].normal[1] = 1
		vertices[i].tangent[0] = 1
		vertices[i].tangent[3] = 1
	end

	local indices = ffi.new("uint32_t[?]", cells * cells * 6)
	local index = 0

	for z = 0, cells - 1 do
		for x = 0, cells - 1 do
			local p00 = z * samples + x
			local p10 = p00 + 1
			local p01 = p00 + samples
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
		vertex_count,
		vertex_layout.GetAttributes(0, "core"),
		"snow surface vertices",
		"device"
	)
	state.index_buffer = IndexBuffer.FromPointer(indices, index, "uint32_t", "snow surface indices", false)
	state.uniform_extras = vertex_layout.GetUniformExtras(vertices, vertex_count)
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
	state.entity = Entity.New{Name = "snow_surface_" .. state.name, Parent = Entity.World}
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
local function get_world_aabb(inverse, half_size)
	local box = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)

	for i = 0, 7 do
		local x, y, z = (i % 2 * 2 - 1) * 2 * half_size,
		(math.floor(i / 2) % 2 * 2 - 1) * 2 * half_size,
		math.floor(i / 4) % 2
		local wx, wy, wz = inverse:TransformVectorUnpacked(x, y, z)
		box.min_x, box.min_y, box.min_z = math.min(box.min_x, wx), math.min(box.min_y, wy), math.min(box.min_z, wz)
		box.max_x, box.max_y, box.max_z = math.max(box.max_x, wx), math.max(box.max_y, wy), math.max(box.max_z, wz)
	end

	return box
end

-- records putting the grid on the snow's top from snow_map (the light space matrix m it was built with); the caller
-- orders it after the map is written. coarse, when given ({texture, matrix, inverse} of the coarse cover), is what the
-- outermost fine level turns into toward its edge
local function dispatch(self, cmd, min_x, min_y, count_x, count_y)
	local built = self.built
	built.inverse:CopyToFloatPointer(params.inverse)
	params.vertices = self.vertex_buffer.buffer:GetDeviceAddress()
	params.size = built.size
	params.depth_per_meter = built.depth_per_meter
	params.step_jump = built.step_jump
	params.step_slope = built.step_slope
	params.max_edge = math.max(built.depth * 1.5, built.texel * 2 * self.half_size * built.size / self.cells * 3)
	params.level = self.level
	params.half_size = self.half_size
	params.samples = self.cells + 1
	params.grid_min[1], params.grid_min[2] = min_x, min_y
	params.grid_count[1], params.grid_count[2] = count_x, count_y
	local coarse = built.coarse
	local blend = coarse and self.half_size >= 0.5 and self.level < snow_surface.LEVELS
	params.blend = blend and 1 or 0
	params.caps = self.caps and 1 or 0

	if blend then
		ffi.copy(params.coarse_matrix, coarse.matrix, 64)
		ffi.copy(params.coarse_inverse, coarse.inverse, 64)
		params.coarse_size = coarse.texture:GetWidth()
	end

	local pipeline = get_pipeline()
	local slot = ((render.GetCurrentFrame() or 1) - 1) % 2 + 1 + self.slot_base
	pipeline:BindSampledImage(cmd, slot, "snow_map", built.snow_map)
	pipeline:BindSampledImage(cmd, slot, "coarse_map", blend and coarse.texture or built.snow_map)
	pipeline:BindStorageImage(cmd, slot, "press_map", snow_press.GetTexture())
	pipeline:UploadConstants()
	pipeline.pipeline:Dispatch(cmd, math.ceil(count_x * count_y / 64), 1, 1, slot, pipeline.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

-- cover holds the cover's depth_per_meter, depth, texel, step_jump and step_slope: what the snow passes call a ledge,
-- so the mesh drops the curtain across the same steps
function SnowSurface:Build(cmd, snow_map, m, size, cover, coarse)
	local state = self

	if not state.vertex_buffer then create_mesh(state) end

	local inverse = m:GetInverse(Matrix44())
	self.built = {
		snow_map = snow_map,
		matrix = m:Copy(),
		inverse = inverse,
		size = size,
		depth_per_meter = cover.depth_per_meter,
		step_jump = cover.step_jump,
		step_slope = cover.step_slope,
		depth = cover.depth,
		texel = cover.texel,
		coarse = coarse,
	}
	dispatch(self, cmd, 0, 0, self.cells + 1, self.cells + 1)
	-- in place: the visual's render entry keeps the polygon's box it saw first, and a new box would never reach it
	local box = get_world_aabb(inverse, self.half_size)
	local aabb = state.polygon:GetAABB()
	aabb.min_x, aabb.min_y, aabb.min_z = box.min_x, box.min_y, box.min_z
	aabb.max_x, aabb.max_y, aabb.max_z = box.max_x, box.max_y, box.max_z

	if state.primitive:GetPolygon3D() ~= state.polygon then
		state.primitive:SetPolygon3D(state.polygon)
		state.primitive:SetMaterial(state.material)
	end

	state.visual:BuildAABB()
	state.visual:SetVisible(true)
end

-- puts the grid back on the snow where it was pressed within the world box ({min_x, min_y, min_z, max_x, max_y,
-- max_z}), or everywhere for "all"
function SnowSurface:Refresh(cmd, box)
	if not self.built then return end

	local samples = self.cells + 1

	if box == "all" then
		dispatch(self, cmd, 0, 0, samples, samples)
		return
	end

	local m = self.built.matrix
	local half = self.half_size
	local min_u, min_v, max_u, max_v = math.huge, math.huge, -math.huge, -math.huge

	for i = 0, 7 do
		local x, y = m:TransformVectorUnpacked(
			i % 2 == 0 and box[1] or box[4],
			math.floor(i / 2) % 2 == 0 and box[2] or box[5],
			math.floor(i / 4) == 0 and box[3] or box[6]
		)
		local u = ((x * 0.5 + 0.5) - (0.5 - half)) / (2 * half) * (samples - 1)
		local v = ((y * 0.5 + 0.5) - (0.5 - half)) / (2 * half) * (samples - 1)
		min_u, min_v, max_u, max_v = math.min(min_u, u), math.min(min_v, v), math.max(max_u, u), math.max(max_v, v)
	end

	local x0 = math.max(math.floor(min_u) - 2, 0)
	local y0 = math.max(math.floor(min_v) - 2, 0)
	local x1 = math.min(math.ceil(max_u) + 2, samples - 1)
	local y1 = math.min(math.ceil(max_v) + 2, samples - 1)

	if x1 < x0 or y1 < y0 then return end

	dispatch(self, cmd, x0, y0, x1 - x0 + 1, y1 - y0 + 1)
end

function SnowSurface:Hide()
	if self.visual then self.visual:SetVisible(false) end
end

return snow_surface
