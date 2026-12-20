-- The sea as geometry in the ray traced scene, so that everything that traces the scene (reflections, light, and the
-- water pass itself, which finds the surface by tracing it) meets it. It is how the sea is found wherever the GPU can trace
-- rays; a GPU that cannot has the water pass march the wave field instead (r_water_mesh turns it off to compare).
--
-- Two meshes, each written every frame by a compute pass from what the water pass reads (the FFT cascades and the surf
-- simulation), with the scene's acceleration structure refitted to them:
--   far    a grid that follows the camera, packed close in around it and spread wide towards the horizon
--   patch  a grid laid over the surf simulation's square, fine enough for the water that runs up thin over the sand. The
--          far mesh is sunk out of the way where the patch is, so that only one of them is met
local ffi = require("ffi")
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local planet = import("goluwa/planet.lua")
local Entity = import("goluwa/entities/entity.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local render = import("goluwa/render/render.lua")
local VertexBuffer = import("goluwa/render/vertex_buffer.lua")
local IndexBuffer = import("goluwa/render/index_buffer.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local water = import("goluwa/render3d/water/water.lua")
local ocean_fft = import("goluwa/render3d/water/ocean_fft.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local Color = import("goluwa/structs/color.lua")
local AABB = import("goluwa/structs/aabb.lua")
local water_mesh = {}
pvars.StartGroup("Environment", "Water", {store = false, prefix = "water_"})
local enabled = pvars.Setup2{
	key = "r_water_mesh",
	default = true,
	help = "draw the sea as a tessellated mesh in the scene, which the water pass finds the surface in, where rays can be traced. off, the pass marches the wave field instead",
}
pvars.EndGroup()
-- the far mesh: vertices along a side, how far it reaches, and how fast its spacing grows outwards
local FAR_SIDE = 257
local REACH = 3000
local GROWTH = 7.5
-- the horizon mesh: reaches so far that the sea has no edge to be seen, and leaves out what the far mesh covers
local HORIZON_SIDE = 129
local HORIZON_REACH = 3e5
local HORIZON_GROWTH = 9
local HORIZON_HOLE = REACH - 100
-- the patch mesh: vertices along a side, over the simulation's square
local PATCH_SIDE = 961
-- how far past the simulation's square it reaches on every side, so that the steps where the simulation gives way to the sea
-- are in the fine mesh
local PATCH_PAD = 24
local layers = {}
local material

-- how far a vertex along a side is from the middle of its grid
local function grid_offset(layer, index)
	local u = (index - (layer.side - 1) / 2) / ((layer.side - 1) / 2)
	local sign = u < 0 and -1 or 1
	return sign * layer.reach * (
			math.exp(layer.growth * math.abs(u)) - 1
		) / (
			math.exp(layer.growth) - 1
		)
end

-- the glsl of a layer that says where vertex ix, iz is and how far it is from its neighbours
local GRID = {
	far = [[
		float grid_offset(int index) {
			float half_side = float(SIDE - 1) * 0.5;
			float u = (float(index) - half_side) / half_side;
			return sign(u) * REACH * (exp(GROWTH * abs(u)) - 1.0) / (exp(GROWTH) - 1.0);
		}

		// what lies within the hole, where another mesh is, is drawn in on its edge, to nothing
		float grid_edge(int index) {
			float offset = grid_offset(index);
			return abs(offset) < HOLE ? (offset < 0.0 ? -HOLE : HOLE) : offset;
		}

		float2 grid_xz(int ix, int iz, out float spacing) {
			spacing = max(abs(grid_offset(min(ix + 1, SIDE - 1)) - grid_offset(max(ix - 1, 0))), abs(grid_offset(min(iz + 1, SIDE - 1)) - grid_offset(max(iz - 1, 0)))) * 0.5;
			return water_data.center + float2(grid_edge(ix), grid_edge(iz));
		}

		// under the patch mesh, which is the surface there, a margin of this mesh's own spacing in from the patch's edge
		// so that what is sunk is never left on the patch's edge with nothing over it
		static const float SINK = 60.0;
		float grid_sink(float2 xz, float spacing) {
			if (!SINKS || water_data.near_surface_tex < 0) return 0.0;

			float2 m = nearshore_local(xz);
			float k = 1.5 * spacing - PAD;
			float size = water_data.near_rect.z;
			return all(m > float2(k)) && all(m < float2(size - k)) ? SINK : 0.0;
		}
	]],
	patch = [[
		float2 grid_xz(int ix, int iz, out float spacing) {
			float step = (water_data.near_rect.z + 2.0 * PAD) / float(SIDE - 1);
			float2 axis = water_data.near_axis.xy;
			spacing = step;
			return water_data.near_rect.xy + axis * (float(ix) * step - PAD) + float2(-axis.y, axis.x) * (float(iz) * step - PAD);
		}

		float grid_sink(float2 xz, float spacing) {
			return 0.0;
		}
	]],
}

local function get_pipeline(layer)
	if layer.pipeline then return layer.pipeline end

	local cascades = #water.FFT_CASCADES
	local sizes = {}

	for i, cascade in ipairs(water.FFT_CASCADES) do
		sizes[i] = string.format("%.6f", cascade.size)
	end

	layer.pipeline = EasyPipelineCompute.New{
		Name = "water_mesh_vertices_" .. layer.name,
		LocalSize = {x = 64, y = 1, z = 1},
		UniformBuffers = {
			{
				Name = "water_data",
				Block = {
					{"vertices", "uint64_t"},
					{"center", "vec2"},
					{"ocean_level", "float"},
					{"choppiness", "float"},
					{"fft_disp", "int", cascades},
					{"fft_der", "int", cascades},
					nearshore_world.GetFields(),
				},
				Write = function(self, block)
					local textures = ocean_fft.Update()
					block.vertices = layer.vertex_buffer.buffer:GetDeviceAddress()
					block.center[0], block.center[1] = layer.center_x or 0, layer.center_z or 0
					block.ocean_level = render3d.GetOceanLevel()
					block.choppiness = water.GetOceanWaves().choppiness

					for i = 1, cascades do
						block.fft_disp[i - 1] = self:GetTextureIndex(textures[i].displacement)
						block.fft_der[i - 1] = self:GetTextureIndex(textures[i].derivatives)
					end

					nearshore_world.WriteBlock(self, block)
				end,
			},
		},
		Shader = planet.GLSL .. nearshore_world.GetGLSL("water_data") .. [[
			struct WaterVertices_t { float v[]; }; typealias WaterVertices = Ptr<WaterVertices_t>;
			]] .. vertex_layout.BuildGlslAccessors("water_vertices", "WaterVertices", true) .. [[

			static const int SIDE = ]] .. layer.side .. [[;
			static const float REACH = ]] .. string.format("%.1f", layer.reach) .. [[;
			static const float GROWTH = ]] .. layer.growth .. [[;
			static const float HOLE = ]] .. string.format("%.1f", layer.hole or 0) .. [[;
			static const float PAD = ]] .. PATCH_PAD .. [[.0;
			static const bool SINKS = ]] .. tostring(layer.name == "far") .. [[;
			static const float FFT_SIZE = ]] .. water.FFT_SIZE .. [[.0;
			static const float FFT_TILES[]] .. cascades .. [[] = {]] .. table.concat(sizes, ", ") .. [[};

			]] .. GRID[layer.name == "patch" and
			"patch" or
			"far"] .. [[

			void main() {
				int i = int(thread_id.x);

				if (i >= SIDE * SIDE) return;

				float spacing;
				float2 xz = grid_xz(i % SIDE, i / SIDE, spacing);
				float height = 0.0;
				float2 slope = float2(0.0);

				// the cascades of the sea, each averaged over as many of its texels as a vertex spans
				for (int c = 0; c < ]] .. cascades .. [[; c++) {
					float tile = FFT_TILES[c];
					float2 uv = xz / tile + 0.5 / FFT_SIZE;

					if (c == 0) {
						float2 shifted = xz - water_data.choppiness * TEXTURE(water_data.fft_disp[0]).SampleLevel(uv, 0.0).xz;
						uv = shifted / tile + 0.5 / FFT_SIZE;
					}

					float lod = max(log2(spacing / (tile / FFT_SIZE)), 0.0);
					float4 derivatives = TEXTURE(water_data.fft_der[c]).SampleLevel(uv, lod);
					height += TEXTURE(water_data.fft_disp[c]).SampleLevel(uv, lod).y;
					slope += derivatives.xy / (1.0 + water_data.choppiness * derivatives.zw);
				}

				// near a shore the simulation is the surface
				float near = nearshore_weight(xz);

				if (near > 0.0) {
					float4 surface = nearshore_surface(xz);
					// water only a few centimeters deep is lifted to stand clear of the ground the sand is drawn at, which is not the
					// ground the simulation has to the centimeter; the water pass takes its depth from the simulation
					float film = 0.05 * smoothstep(0.002, 0.02, surface.w) * (1.0 - smoothstep(0.05, 0.15, surface.w));
					height = lerp(height, surface.x + film, near);
					slope = lerp(slope, surface.yz, near);
				}

				WaterVertices vertices = WaterVertices(water_data.vertices);
				uint vertex = uint(i);
				water_vertices_set_position(vertices, vertex, float3(xz.x, water_data.ocean_level - planet_drop(xz) + height - grid_sink(xz, spacing), xz.y));
				water_vertices_set_normal(vertices, vertex, normalize(float3(-slope.x, 1.0, -slope.y)));
				water_vertices_set_uv(vertices, vertex, xz * 0.1);
				water_vertices_set_tangent(vertices, vertex, float4(1.0, 0.0, 0.0, 1.0));
			}
		]],
	}
	return layer.pipeline
end

local function create_layer(name, side, reach, growth, hole)
	local count = side * side
	local reference = Polygon3D.VertexType(1)
	reference[0].normal[1] = 1
	reference[0].tangent[0] = 1
	reference[0].tangent[3] = 1
	local indices = ffi.new("uint32_t[?]", (side - 1) * (side - 1) * 6)
	local k = 0

	for j = 0, side - 2 do
		for i = 0, side - 2 do
			local a = j * side + i
			local b = a + 1
			local c = a + side
			local d = c + 1
			indices[k], indices[k + 1], indices[k + 2] = a, b, c
			indices[k + 3], indices[k + 4], indices[k + 5] = b, d, c
			k = k + 6
		end
	end

	local vertex_buffer = VertexBuffer.New(
		count,
		vertex_layout.GetAttributes(0, "core"),
		"water mesh " .. name .. " vertices",
		"device"
	)
	local index_buffer = IndexBuffer.FromPointer(
		indices,
		(side - 1) * (side - 1) * 6,
		"uint32_t",
		"water mesh " .. name .. " indices",
		false
	)
	local polygon = Polygon3D.New()
	polygon.Dynamic = true
	polygon:UseVertexBuffer(
		vertex_buffer,
		index_buffer,
		AABB(-reach, -60, -reach, reach, 60, reach),
		vertex_layout.GetUniformExtras(reference, 1)
	)
	local entity = Entity.New{Name = "water_mesh_" .. name}
	entity:SetTransient(true)
	entity:AddComponent("transform")
	entity:AddComponent("visual")
	local visual = entity.visual
	visual:SetCastShadows(false)
	visual:SetRaycast(false)
	visual:SetUseOcclusionCulling(false)
	visual:SetReceivesDecals(false)
	visual:SetCullDistance(1e8)
	-- in the ray traced scene only: the water pass finds the surface there and draws it itself
	visual:SetRaysOnly(true)
	-- found by the queries that ask for light bodies, which the water pass does, and by those that ask for everything,
	-- but not by the ones that light and shade surfaces, which would shadow the sea with itself
	visual.SceneMask = instances.MASK_LIGHT_BODY
	local layer = {
		name = name,
		side = side,
		reach = reach,
		growth = growth,
		hole = hole,
		count = count,
		vertex_buffer = vertex_buffer,
		index_buffer = index_buffer,
		polygon = polygon,
		entity = entity,
		primitive = visual:CreatePrimitiveEntity(polygon, material, "water_primitive_" .. name),
	}
	layers[name] = layer
	return layer
end

local function create()
	material = Material.New{
		Color = Color(0.02, 0.16, 0.26, 1),
		Roughness = 0.03,
		Metallic = 0,
		-- not solid to the rays that look for ground (the seabed), but opaque to every other: alpha tested with nothing
		-- to cut
		AlphaTest = true,
		DoubleSided = true,
	}
	create_layer("far", FAR_SIDE, REACH, GROWTH)
	create_layer("horizon", HORIZON_SIDE, HORIZON_REACH, HORIZON_GROWTH, HORIZON_HOLE)
end

-- the ids of the meshes' instances in the ray traced scene, which the water pass finds the surface with, or -1
function water_mesh.GetInstanceIds()
	local ids = {-1, -1, -1}

	if not enabled:Get() then return ids[1], ids[2], ids[3] end

	for i, name in ipairs{"far", "patch", "horizon"} do
		local layer = layers[name]
		local list = layer and layer.entity:IsValid() and layer.entity.visual.scene_instances
		ids[i] = list and list[1] and list[1].id or -1
	end

	return ids[1], ids[2], ids[3]
end

-- takes the meshes out of the scene, to be made again when they are next wanted: for a scene that is torn down, and for a
-- test, which wants none of the entities that it did not make left behind
local function remove_layers()
	for _, layer in pairs(layers) do
		meshes.UnmarkWritten(tonumber(layer.vertex_buffer.buffer:GetDeviceAddress()))

		if layer.entity:IsValid() then layer.entity:Remove() end
	end

	layers = {}
end

function water_mesh.Clear()
	remove_layers()
end

function water_mesh.IsEnabled()
	return enabled:Get() and render.GetDevice().acceleration_structure_supported == true
end

local function set_bounds(layer, min_x, min_z, max_x, max_z)
	local aabb = layer.polygon.AABB
	aabb.min_x, aabb.min_z, aabb.max_x, aabb.max_z = min_x, min_z, max_x, max_z
	layer.primitive.visual_primitive:SetLocalAABB(aabb)
	layer.entity.visual:BuildAABB()
end

-- a mesh that is centered on the camera, which moves in whole steps of its finest spacing so the sea does not swim
local function follow_camera(layer)
	local camera = render3d.GetCamera():GetPosition()
	layer.step = layer.step or
		math.max(
			grid_offset(layer, (layer.side + 1) / 2) - grid_offset(layer, (layer.side - 1) / 2),
			0.05
		)
	layer.center_x = math.floor(camera.x / layer.step + 0.5) * layer.step
	layer.center_z = math.floor(camera.z / layer.step + 0.5) * layer.step
	set_bounds(
		layer,
		layer.center_x - layer.reach,
		layer.center_z - layer.reach,
		layer.center_x + layer.reach,
		layer.center_z + layer.reach
	)
end

-- the patch over the simulation's square. It is made once the simulation is up, so that the structure the scene builds
-- over it is built over vertices that have been written
local function follow_patch()
	local min_x, min_z, axis_x, axis_z = nearshore_world.GetFrame()

	if not min_x or not nearshore_world.IsReady() then return nil end

	local layer = layers.patch or create_layer("patch", PATCH_SIDE, 0, 0)
	local config = nearshore_world.GetConfig()
	local extent = config.size * config.cell
	local x0, x1, z0, z1 = math.huge, -math.huge, math.huge, -math.huge

	for _, corner in ipairs{
		{-PATCH_PAD, -PATCH_PAD},
		{extent + PATCH_PAD, -PATCH_PAD},
		{-PATCH_PAD, extent + PATCH_PAD},
		{extent + PATCH_PAD, extent + PATCH_PAD},
	} do
		local x = min_x + axis_x * corner[1] - axis_z * corner[2]
		local z = min_z + axis_z * corner[1] + axis_x * corner[2]
		x0, x1, z0, z1 = math.min(x0, x), math.max(x1, x), math.min(z0, z), math.max(z1, z)
	end

	set_bounds(layer, x0, z0, x1, z1)
	return layer
end

local function dispatch(cmd, layer)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	gpu_timing.BeginScope(cmd, "water_mesh_" .. layer.name, "scene acceleration")
	get_pipeline(layer):Dispatch(cmd, math.ceil(layer.count / 64), 1, 1)
	gpu_timing.EndScope(cmd, "water_mesh_" .. layer.name)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	meshes.MarkWritten(tonumber(layer.vertex_buffer.buffer:GetDeviceAddress()))
end

-- after the scene has built its structures for the frame, which refit to what is written here at the next
event.AddListener(
	"PreRenderPass",
	"water_mesh",
	function()
		local on = water_mesh.IsEnabled() and render3d.IsOceanEnabled()

		-- a scene that is cleared takes the meshes with it (or leaves them without their visuals): they are made anew
		for name, layer in pairs(layers) do
			if not layer.entity:IsValid() or not layer.entity.visual then
				remove_layers()

				break
			end
		end

		if not on then
			for _, layer in pairs(layers) do
				layer.entity.visual:SetVisible(false)
			end

			return
		end

		if not layers.far then create() end

		local cmd = render.GetCommandBuffer()

		for _, name in ipairs{"far", "horizon"} do
			local layer = layers[name]
			layer.entity.visual:SetVisible(true)
			follow_camera(layer)
			dispatch(cmd, layer)
		end

		local patch = follow_patch()

		if patch then
			patch.entity.visual:SetVisible(true)
			dispatch(cmd, patch)
		end
	end,
	{priority = -100}
)

return water_mesh
