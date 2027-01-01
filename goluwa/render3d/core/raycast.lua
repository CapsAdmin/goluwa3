local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local BVH = import("goluwa/spatial/bvh.lua")
local triangle_geometry = import("goluwa/physics/triangle_geometry.lua")
local raycast = {}
import.loaded["goluwa/render3d/core/raycast.lua"] = raycast
local Visual = import("goluwa/entities/components/visual.lua")
local skinning = import("goluwa/render3d/animation/skinning.lua")
local BVH_BUILD_TRIANGLE_THRESHOLD = 8
local BVH_LEAF_TRIANGLE_COUNT = 8
local MODEL_BVH_LEAF_ITEM_COUNT = 8
local MODEL_PRIMITIVE_BVH_THRESHOLD = 16
local MODEL_PRIMITIVE_BVH_LEAF_ITEM_COUNT = 8

-- a ray with AsSeen meets the models in the detail they are drawn with from where it starts
local function get_ray_primitives(ray, model)
	if ray.AsSeen then return model:GetLODEntriesAt(ray.origin) end

	return model:GetRenderEntries()
end

local function get_spatial_local_aabb(model)
	return model:GetAABB()
end

local function get_model_transforms(model)
	local transform = model.Owner.transform
	return transform:GetWorldMatrixInverse(), transform:GetWorldMatrix()
end

local function create_ray(origin, direction, max_distance)
	local tbl = {}
	tbl.origin = origin
	tbl.direction = direction:GetNormalized()
	tbl.max_distance = max_distance or math.huge
	tbl.inv_direction = Vec3(
		BVH.GetInverse(tbl.direction.x),
		BVH.GetInverse(tbl.direction.y),
		BVH.GetInverse(tbl.direction.z)
	)
	return tbl
end

local function create_scratch_ray()
	return {
		origin = Vec3(),
		direction = Vec3(),
		inv_direction = Vec3(),
		max_distance = math.huge,
	}
end

local model_ray = create_scratch_ray()
local primitive_space_ray = create_scratch_ray()

local function transform_ray(ray, world_to_local, out)
	if not world_to_local then return ray end

	local m = world_to_local
	local origin, direction = ray.origin, ray.direction
	local dx, dy, dz = direction.x, direction.y, direction.z
	local local_dir_x = m.m00 * dx + m.m10 * dy + m.m20 * dz
	local local_dir_y = m.m01 * dx + m.m11 * dy + m.m21 * dz
	local local_dir_z = m.m02 * dx + m.m12 * dy + m.m22 * dz
	out.origin:Set(m:TransformVectorUnpacked(origin.x, origin.y, origin.z))
	out.direction:Set(local_dir_x, local_dir_y, local_dir_z)
	out.inv_direction:Set(
		BVH.GetInverse(local_dir_x),
		BVH.GetInverse(local_dir_y),
		BVH.GetInverse(local_dir_z)
	)
	out.max_distance = ray.max_distance
	return out
end

local function has_model_geometry(model)
	local primitives = model:GetRenderEntries()
	return primitives and primitives[1] ~= nil and get_spatial_local_aabb(model) ~= nil
end

local function add_model_acceleration_item(items, model, bounds)
	if not bounds then return end

	items[#items + 1] = {
		component = model,
		min_x = bounds.min_x,
		min_y = bounds.min_y,
		min_z = bounds.min_z,
		max_x = bounds.max_x,
		max_y = bounds.max_y,
		max_z = bounds.max_z,
		centroid_x = (bounds.min_x + bounds.max_x) * 0.5,
		centroid_y = (bounds.min_y + bounds.max_y) * 0.5,
		centroid_z = (bounds.min_z + bounds.max_z) * 0.5,
	}
end

local function get_bvh_item_bounds(item)
	return item
end

local function get_bvh_item_centroid(item)
	return item.centroid_x, item.centroid_y, item.centroid_z
end

local function build_static_model_source(models)
	local items = {}

	for _, model in ipairs(models or {}) do
		if has_model_geometry(model) then
			add_model_acceleration_item(items, model, model:GetWorldAABB())
		end
	end

	local source = {
		items = items,
		dynamic_models = {},
		traversal_context = {node_stack = {}, tmin_stack = {}},
		tree = #items > 0 and
			BVH.Build(
				items,
				get_bvh_item_bounds,
				get_bvh_item_centroid,
				MODEL_BVH_LEAF_ITEM_COUNT
			) or
			nil,
	}

	if source.tree then
		source.tree.components = source.tree.items
		source.tree.items = nil
	else
		source.dynamic_models = models or {}
	end

	return source
end

local scene_source = {traversal_context = {node_stack = {}, tmin_stack = {}}}

local function get_scene_source()
	local acceleration = Visual.Library.GetRayAcceleration()
	scene_source.grid = acceleration.grid
	scene_source.dynamic_models = acceleration.loose_components
	return scene_source
end

local ray_triangle_intersection = triangle_geometry.RayIntersection

local function get_index_buffer(poly3d, vertices, indices)
	if indices then return indices, math.floor(#indices / 3) end

	local vertex_count = #vertices
	local triangle_count = math.floor(vertex_count / 3)

	if
		poly3d.raycast_sequential_indices and
		poly3d.raycast_sequential_vertex_count == vertex_count
	then
		return poly3d.raycast_sequential_indices, triangle_count
	end

	local sequential = {}

	for i = 1, vertex_count do
		sequential[i] = i
	end

	poly3d.raycast_sequential_indices = sequential
	poly3d.raycast_sequential_vertex_count = vertex_count
	return sequential, triangle_count
end

local function test_triangle_vertices(
	ray,
	vertices,
	i0,
	i1,
	i2,
	tri_idx,
	primitive_idx,
	entity,
	cached_face_normal,
	cull_back
)
	local v0_data = vertices[i0]
	local v1_data = vertices[i1]
	local v2_data = vertices[i2]

	if not (v0_data and v1_data and v2_data) then return nil end

	local v0 = v0_data.pos
	local v1 = v1_data.pos
	local v2 = v2_data.pos
	local hit, distance, u, v = ray_triangle_intersection(ray, v0, v1, v2)

	if not hit then return nil end

	local face_normal = cached_face_normal or (v1 - v0):Cross(v2 - v0):GetNormalized()

	if cull_back and face_normal:Dot(ray.direction) <= 0 then return nil end

	local result = {}
	result.entity = entity
	result.distance = distance or math.huge
	result.position = ray.origin + ray.direction * distance
	result.primitive_index = primitive_idx
	result.triangle_index = tri_idx
	result.face_normal = face_normal

	if v0_data.normal and v1_data.normal and v2_data.normal then
		local w = 1.0 - u - v
		result.normal = (v0_data.normal * w + v1_data.normal * u + v2_data.normal * v):GetNormalized()
	else
		result.normal = result.face_normal
	end

	return result
end

local function build_triangle_acceleration(vertices, indices, triangle_count)
	local triangles = {}

	for tri_idx = 0, triangle_count - 1 do
		local base = tri_idx * 3
		local i0 = indices[base + 1]
		local i1 = indices[base + 2]
		local i2 = indices[base + 3]
		local v0_data = vertices[i0]
		local v1_data = vertices[i1]
		local v2_data = vertices[i2]

		if v0_data and v1_data and v2_data and v0_data.pos and v1_data.pos and v2_data.pos then
			local v0 = v0_data.pos
			local v1 = v1_data.pos
			local v2 = v2_data.pos
			local face_normal = (v1 - v0):Cross(v2 - v0):GetNormalized()
			local min_x = math.min(v0.x, v1.x, v2.x)
			local min_y = math.min(v0.y, v1.y, v2.y)
			local min_z = math.min(v0.z, v1.z, v2.z)
			local max_x = math.max(v0.x, v1.x, v2.x)
			local max_y = math.max(v0.y, v1.y, v2.y)
			local max_z = math.max(v0.z, v1.z, v2.z)
			triangles[#triangles + 1] = {
				tri_idx = tri_idx,
				i0 = i0,
				i1 = i1,
				i2 = i2,
				min_x = min_x,
				min_y = min_y,
				min_z = min_z,
				max_x = max_x,
				max_y = max_y,
				max_z = max_z,
				face_normal = face_normal,
				centroid_x = (v0.x + v1.x + v2.x) / 3,
				centroid_y = (v0.y + v1.y + v2.y) / 3,
				centroid_z = (v0.z + v1.z + v2.z) / 3,
			}
		end
	end

	if #triangles == 0 then return nil end

	local tree = BVH.Build(
		triangles,
		get_bvh_item_bounds,
		get_bvh_item_centroid,
		BVH_LEAF_TRIANGLE_COUNT
	)

	if not tree then return nil end

	tree.triangles = tree.items
	tree.items = nil
	return tree
end

local function get_triangle_acceleration(primitive, vertices, indices, triangle_count)
	if triangle_count < BVH_BUILD_TRIANGLE_THRESHOLD then return nil end

	local acceleration_owner = primitive.acceleration_owner or primitive
	local accel = acceleration_owner.raycast_acceleration

	if
		accel and
		accel.vertices == vertices and
		accel.indices == indices and
		accel.triangle_count == triangle_count
	then
		return accel
	end

	local built = build_triangle_acceleration(vertices, indices, triangle_count)

	if not built then
		acceleration_owner.raycast_acceleration = nil
		return nil
	end

	built.vertices = vertices
	built.indices = indices
	built.triangle_count = triangle_count
	built.traversal_context = built.traversal_context or
		{
			acceleration = built,
			node_stack = {},
			tmin_stack = {},
		}
	acceleration_owner.raycast_acceleration = built
	return built
end

local function get_mesh_vertices(poly3d)
	if not poly3d or not poly3d.Vertices then return nil end

	if poly3d.packed then poly3d:GetVertices() end

	return poly3d.Vertices
end

local function build_model_primitive_acceleration(primitives)
	local items = {}
	local uncached_indices = {}

	for primitive_idx, primitive in ipairs(primitives) do
		local bounds = primitive.aabb

		if bounds then
			items[#items + 1] = {
				primitive = primitive,
				primitive_idx = primitive_idx,
				min_x = bounds.min_x,
				min_y = bounds.min_y,
				min_z = bounds.min_z,
				max_x = bounds.max_x,
				max_y = bounds.max_y,
				max_z = bounds.max_z,
				centroid_x = (bounds.min_x + bounds.max_x) * 0.5,
				centroid_y = (bounds.min_y + bounds.max_y) * 0.5,
				centroid_z = (bounds.min_z + bounds.max_z) * 0.5,
			}
		else
			uncached_indices[#uncached_indices + 1] = primitive_idx
		end
	end

	if #items < MODEL_PRIMITIVE_BVH_THRESHOLD then return nil end

	local tree = BVH.Build(
		items,
		get_bvh_item_bounds,
		get_bvh_item_centroid,
		MODEL_PRIMITIVE_BVH_LEAF_ITEM_COUNT
	)

	if not tree then return nil end

	tree.primitives = tree.items
	tree.items = nil
	tree.traversal_context = tree.traversal_context or
		{
			acceleration = tree,
			node_stack = {},
			tmin_stack = {},
		}
	return {
		tree = tree,
		primitive_table = primitives,
		primitive_count = #primitives,
		uncached_indices = uncached_indices,
	}
end

local function get_model_primitive_acceleration(model, primitives)
	local accel = model.raycast_primitive_acceleration

	if
		accel and
		accel.primitive_table == primitives and
		accel.primitive_count == #primitives
	then
		return accel
	end

	accel = build_model_primitive_acceleration(primitives)
	model.raycast_primitive_acceleration = accel
	return accel
end

local function test_convex_plane_primitive(ray, planes, primitive_idx, entity, max_hit_distance)
	if not (planes and planes[1]) then return nil end

	local epsilon = 0.000001
	local origin_x = ray.origin.x
	local origin_y = ray.origin.y
	local origin_z = ray.origin.z
	local dir_x = ray.direction.x
	local dir_y = ray.direction.y
	local dir_z = ray.direction.z
	local t_enter = 0
	local t_exit = max_hit_distance or ray.max_distance or math.huge
	local enter_normal = nil
	local exit_normal = nil
	local origin_inside = true
	local nearest_inside_normal = nil
	local nearest_inside_distance = -math.huge

	for _, plane in ipairs(planes) do
		local normal = plane.normal
		local origin_distance = origin_x * normal.x + origin_y * normal.y + origin_z * normal.z
		local signed_distance = origin_distance - plane.dist
		local denom = dir_x * normal.x + dir_y * normal.y + dir_z * normal.z

		if signed_distance > epsilon then
			origin_inside = false
		elseif signed_distance > nearest_inside_distance then
			nearest_inside_distance = signed_distance
			nearest_inside_normal = normal
		end

		if math.abs(denom) <= epsilon then
			if signed_distance > epsilon then return nil end
		else
			local t = (plane.dist - origin_distance) / denom

			if denom < 0 then
				if t > t_enter then
					t_enter = t
					enter_normal = normal
				end
			else
				if t < t_exit then
					t_exit = t
					exit_normal = normal
				end
			end

			if t_enter - t_exit > epsilon then return nil end
		end
	end

	local distance = origin_inside and 0 or t_enter
	local face_normal = origin_inside and (nearest_inside_normal or exit_normal) or enter_normal

	if
		not distance or
		(
			not origin_inside and
			distance <= epsilon
		)
		or
		distance > (
			max_hit_distance or
			ray.max_distance or
			math.huge
		)
	then
		return nil
	end

	if not face_normal then return nil end

	return {
		entity = entity,
		distance = distance,
		position = ray.origin + ray.direction * distance,
		primitive_index = primitive_idx,
		face_normal = face_normal,
		normal = face_normal,
	}
end

local function test_triangle(ray, vertices, indices, tri_idx, primitive_idx, entity, cull_back)
	local i0 = indices[tri_idx * 3 + 1]
	local i1 = indices[tri_idx * 3 + 2]
	local i2 = indices[tri_idx * 3 + 3]
	return test_triangle_vertices(ray, vertices, i0, i1, i2, tri_idx, primitive_idx, entity, nil, cull_back)
end

local function visit_triangle_bvh_leaf(node, context, best_hit, best_distance)
	for i = node.first, node.last do
		local tri = context.acceleration.triangles[i]
		local hit = test_triangle_vertices(
			context.local_ray,
			context.vertices,
			tri.i0,
			tri.i1,
			tri.i2,
			tri.tri_idx,
			context.primitive_idx,
			context.entity,
			tri.face_normal,
			context.cull_back
		)

		if hit and hit.distance < best_distance then
			best_hit = hit
			best_distance = hit.distance
		end
	end

	return best_hit, best_distance
end

local function test_static_polygon(
	primitive,
	poly3d,
	primitive_ray,
	primitive_idx,
	entity,
	max_hit_distance,
	cull_back
)
	local vertices = get_mesh_vertices(poly3d)

	if not vertices then return nil end

	local closest_hit = nil
	local indices, triangle_count = get_index_buffer(poly3d, vertices, poly3d.indices)
	local acceleration = get_triangle_acceleration(primitive, vertices, indices, triangle_count)

	if acceleration then
		local traversal_context = acceleration.traversal_context
		traversal_context.acceleration = acceleration
		traversal_context.local_ray = primitive_ray
		traversal_context.vertices = vertices
		traversal_context.primitive_idx = primitive_idx
		traversal_context.entity = entity
		traversal_context.cull_back = cull_back
		closest_hit = BVH.TraverseRay(
			primitive_ray,
			acceleration.root,
			visit_triangle_bvh_leaf,
			traversal_context,
			nil,
			max_hit_distance or math.huge
		)
	else
		for tri_idx = 0, triangle_count - 1 do
			local hit = test_triangle(primitive_ray, vertices, indices, tri_idx, primitive_idx, entity, cull_back)

			if
				hit and
				hit.distance <= (
					max_hit_distance or
					math.huge
				)
				and
				(
					not closest_hit or
					hit.distance < closest_hit.distance
				)
			then
				closest_hit = hit
			end
		end
	end

	return closest_hit
end

local function get_skinned_source_indices(source)
	local packed = source.packed

	if not packed then
		return get_index_buffer(source, source.Vertices, source.indices)
	end

	local indices = source.raycast_packed_indices

	if not indices then
		indices = {}

		for i = 1, packed.index_count do
			indices[i] = packed.indices[i - 1] + 1
		end

		source.raycast_packed_indices = indices
	end

	return indices, math.floor(#indices / 3)
end

-- where the vertices of a skinned mesh are in the model as its rig is posed, three numbers each, and the triangles as a list of indices from 1 with
-- how many there are. nil for one without any
function raycast.GetPosed(poly3d)
	local source = poly3d.SkinSource
	local count = source:GetVertexCount()

	if count == 0 then return nil end

	local rig = poly3d.SkinRig
	local posed = poly3d.raycast_posed

	if not posed or posed.count ~= count then
		posed = {version = -1, count = count, positions = ffi.new("float[?]", count * 3)}
		poly3d.raycast_posed = posed
	end

	if posed.version ~= rig.version then
		skinning.PosePositions(
			poly3d.Skin,
			rig.matrices,
			rig:GetVertexSource(poly3d.Skin) or source,
			count,
			posed.positions,
			rig:GetMorphWeights(poly3d.Skin)
		)
		posed.version = rig.version
	end

	return posed.positions, get_skinned_source_indices(source)
end

local function test_skinned_polygon(ray, poly3d, primitive_idx, entity, max_hit_distance, cull_back)
	local positions, indices, triangle_count = raycast.GetPosed(poly3d)

	if not positions then return nil end

	local origin, direction = ray.origin, ray.direction
	local ox, oy, oz = origin.x, origin.y, origin.z
	local dx, dy, dz = direction.x, direction.y, direction.z
	local best_t = max_hit_distance or math.huge
	local best_tri, best_nx, best_ny, best_nz

	-- the do blocks end temporaries before the next test: an exit carries every local in scope and more than 16 numbers do not fit a side trace
	for tri = 0, triangle_count - 1 do
		local e1x, e1y, e1z, e2x, e2y, e2z, tx, ty, tz

		do
			local base = tri * 3
			local a = (indices[base + 1] - 1) * 3
			local b = (indices[base + 2] - 1) * 3
			local c = (indices[base + 3] - 1) * 3
			local ax, ay, az = positions[a], positions[a + 1], positions[a + 2]
			e1x, e1y, e1z = positions[b] - ax, positions[b + 1] - ay, positions[b + 2] - az
			e2x, e2y, e2z = positions[c] - ax, positions[c + 1] - ay, positions[c + 2] - az
			tx, ty, tz = ox - ax, oy - ay, oz - az
		end

		local det, u_dot

		do
			local px, py, pz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
			det = e1x * px + e1y * py + e1z * pz
			u_dot = tx * px + ty * py + tz * pz
		end

		if det > 1e-12 or det < -1e-12 then
			local inv = 1 / det
			local u = u_dot * inv

			if u >= 0 and u <= 1 then
				local qx, qy, qz = ty * e1z - tz * e1y, tz * e1x - tx * e1z, tx * e1y - ty * e1x
				local v = (dx * qx + dy * qy + dz * qz) * inv

				if v >= 0 and u + v <= 1 then
					local t = (e2x * qx + e2y * qy + e2z * qz) * inv

					if t > 0 and t < best_t then
						local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
						local length = math.sqrt(nx * nx + ny * ny + nz * nz)
						nx, ny, nz = nx / length, ny / length, nz / length

						if not cull_back or nx * dx + ny * dy + nz * dz > 0 then
							best_t, best_tri, best_nx, best_ny, best_nz = t, tri, nx, ny, nz
						end
					end
				end
			end
		end
	end

	if not best_tri then return nil end

	local face_normal = Vec3(best_nx, best_ny, best_nz)
	return {
		entity = entity,
		distance = best_t,
		position = origin + direction * best_t,
		primitive_index = primitive_idx,
		triangle_index = best_tri,
		-- its first corner, for GetVertexPosition of the SkinSource
		vertex_index = indices[best_tri * 3 + 1],
		-- all of them, from 0, and where it is among the vertices as they are posed (animation/flex_drag.lua)
		corners = {
			indices[best_tri * 3 + 1] - 1,
			indices[best_tri * 3 + 2] - 1,
			indices[best_tri * 3 + 3] - 1,
		},
		posed_position = origin + direction * best_t,
		face_normal = face_normal,
		normal = face_normal,
	}
end

local function test_primitive_with_limit(
	ray,
	local_ray,
	primitive,
	primitive_idx,
	entity,
	local_to_world,
	max_hit_distance
)
	if ray.SkipSeeThrough then
		local material = primitive.material

		if material and (material:GetAlphaTest() or material:GetTranslucent()) then
			return nil
		end
	end

	if primitive.aabb then
		local aabb_hit = BVH.RayAABBIntersection(local_ray, primitive.aabb)

		if not aabb_hit then return nil end
	end

	if primitive.brush_planes then
		local brush_hit = test_convex_plane_primitive(
			local_ray,
			primitive.brush_planes,
			primitive_idx,
			entity,
			max_hit_distance
		)

		if brush_hit then brush_hit.primitive = primitive end

		return brush_hit
	end

	local poly3d = primitive.polygon3d

	if not poly3d then return nil end

	local primitive_ray = local_ray

	if primitive.local_matrix_inverse then
		primitive_ray = transform_ray(local_ray, primitive.local_matrix_inverse, primitive_space_ray)
	end

	local material = primitive.material
	local cull_back = material ~= nil and not material:GetDoubleSided()
	local closest_hit

	if poly3d.SkinRig then
		if ray.SkipSkinned then return nil end

		closest_hit = test_skinned_polygon(primitive_ray, poly3d, primitive_idx, entity, max_hit_distance, cull_back)
	else
		closest_hit = test_static_polygon(
			primitive,
			poly3d,
			primitive_ray,
			primitive_idx,
			entity,
			max_hit_distance,
			cull_back
		)
	end

	if closest_hit then
		closest_hit.poly = poly3d
		closest_hit.primitive = primitive
	end

	if closest_hit and primitive.local_matrix then
		local local_position = closest_hit.position
		closest_hit.position = Vec3(
			primitive.local_matrix:TransformVectorUnpacked(local_position.x, local_position.y, local_position.z)
		)
		local normal_end = local_position + closest_hit.normal
		local transformed_normal_end = Vec3(primitive.local_matrix:TransformVectorUnpacked(normal_end.x, normal_end.y, normal_end.z))
		closest_hit.normal = (transformed_normal_end - closest_hit.position):GetNormalized()

		if closest_hit.face_normal then
			local local_face_end = local_position + closest_hit.face_normal
			local transformed_face_end = Vec3(
				primitive.local_matrix:TransformVectorUnpacked(local_face_end.x, local_face_end.y, local_face_end.z)
			)
			closest_hit.face_normal = (transformed_face_end - closest_hit.position):GetNormalized()
		end
	end

	if closest_hit and local_to_world then
		local local_position = closest_hit.position
		closest_hit.position = Vec3(
			local_to_world:TransformVectorUnpacked(local_position.x, local_position.y, local_position.z)
		)
		local normal_end = local_position + closest_hit.normal
		local world_normal_end = Vec3(local_to_world:TransformVectorUnpacked(normal_end.x, normal_end.y, normal_end.z))
		closest_hit.normal = (world_normal_end - closest_hit.position):GetNormalized()

		if closest_hit.face_normal then
			local local_face_end = local_position + closest_hit.face_normal
			local world_face_end = Vec3(
				local_to_world:TransformVectorUnpacked(local_face_end.x, local_face_end.y, local_face_end.z)
			)
			closest_hit.face_normal = (world_face_end - closest_hit.position):GetNormalized()
		end

		closest_hit.distance = (closest_hit.position - ray.origin):GetLength()
		closest_hit.entity = entity
	end

	if closest_hit and closest_hit.normal and closest_hit.normal:Dot(ray.direction) > 0 then
		closest_hit.normal = closest_hit.normal * -1
	end

	if
		closest_hit and
		closest_hit.face_normal and
		closest_hit.face_normal:Dot(ray.direction) > 0
	then
		closest_hit.face_normal = closest_hit.face_normal * -1
	end

	return closest_hit
end

local function test_primitive(ray, local_ray, primitive, primitive_idx, entity, local_to_world)
	return test_primitive_with_limit(ray, local_ray, primitive, primitive_idx, entity, local_to_world, math.huge)
end

local function visit_primitive_bvh_leaf_closest(node, context, best_hit, best_distance)
	for i = node.first, node.last do
		local item = context.acceleration.primitives[i]
		local hit = test_primitive_with_limit(
			context.ray,
			context.local_ray,
			item.primitive,
			item.primitive_idx,
			context.entity,
			context.local_to_world,
			best_distance
		)

		if hit and hit.distance < best_distance then
			best_hit = hit
			best_distance = hit.distance
		end
	end

	return best_hit, best_distance
end

local function visit_primitive_bvh_leaf_collect(node, context, best_hit, best_distance)
	for i = node.first, node.last do
		local item = context.acceleration.primitives[i]
		local hit = test_primitive(
			context.ray,
			context.local_ray,
			item.primitive,
			item.primitive_idx,
			context.entity,
			context.local_to_world
		)

		if hit then context.hits[#context.hits + 1] = hit end
	end

	return best_hit, best_distance
end

local ray_misses_local_aabb

do
	local math_min = math.min
	local math_max = math.max
	local huge = math.huge

	function ray_misses_local_aabb(ray, m, bounds, closest_distance)
		local origin, direction = ray.origin, ray.direction
		local ox, oy, oz = origin.x, origin.y, origin.z
		local dx, dy, dz = direction.x, direction.y, direction.z
		local div = ox * m.m03 + oy * m.m13 + oz * m.m23 + m.m33
		local lox = (ox * m.m00 + oy * m.m10 + oz * m.m20 + m.m30) / div
		local loy = (ox * m.m01 + oy * m.m11 + oz * m.m21 + m.m31) / div
		local loz = (ox * m.m02 + oy * m.m12 + oz * m.m22 + m.m32) / div
		local ldx = m.m00 * dx + m.m10 * dy + m.m20 * dz
		local ldy = m.m01 * dx + m.m11 * dy + m.m21 * dz
		local ldz = m.m02 * dx + m.m12 * dy + m.m22 * dz
		local ix = ldx ~= 0 and 1 / ldx or huge
		local iy = ldy ~= 0 and 1 / ldy or huge
		local iz = ldz ~= 0 and 1 / ldz or huge
		local tx1 = (bounds.min_x - lox) * ix
		local tx2 = (bounds.max_x - lox) * ix
		local tmin = math_min(tx1, tx2)
		local tmax = math_max(tx1, tx2)
		local ty1 = (bounds.min_y - loy) * iy
		local ty2 = (bounds.max_y - loy) * iy
		tmin = math_max(tmin, math_min(ty1, ty2))
		tmax = math_min(tmax, math_max(ty1, ty2))
		local tz1 = (bounds.min_z - loz) * iz
		local tz2 = (bounds.max_z - loz) * iz
		tmin = math_max(tmin, math_min(tz1, tz2))
		tmax = math_min(tmax, math_max(tz1, tz2))
		return not (
				tmax >= tmin and
				tmax >= 0 and
				tmin <= ray.max_distance
			) or
			tmin > closest_distance
	end
end

local function test_model_closest(
	ray,
	model,
	filter_fn,
	a,
	b,
	c,
	d,
	e,
	f,
	closest_distance,
	skip_model_aabb
)
	if not model.Visible or not model.Raycast then return nil end

	if not skip_model_aabb then
		local world_aabb = model:GetWorldAABB()

		if world_aabb then
			local aabb_hit, model_tmin = BVH.RayAABBIntersection(ray, world_aabb)

			if not aabb_hit or model_tmin > closest_distance then return nil end
		end
	end

	local world_to_local, local_to_world = get_model_transforms(model)
	local local_aabb = get_spatial_local_aabb(model)

	if
		not skip_model_aabb and
		local_aabb and
		world_to_local and
		ray_misses_local_aabb(ray, world_to_local, local_aabb, closest_distance)
	then
		return nil
	end

	if filter_fn and not filter_fn(model.Owner, a, b, c, d, e, f) then return nil end

	local primitives = get_ray_primitives(ray, model)

	if not (primitives and primitives[1]) then return nil end

	local local_ray = transform_ray(ray, world_to_local, model_ray)
	local closest_hit = nil
	local primitive_acceleration = get_model_primitive_acceleration(model, primitives)

	if primitive_acceleration and primitive_acceleration.tree then
		local traversal_context = primitive_acceleration.tree.traversal_context
		traversal_context.acceleration = primitive_acceleration.tree
		traversal_context.ray = ray
		traversal_context.local_ray = local_ray
		traversal_context.entity = model.Owner
		traversal_context.local_to_world = local_to_world
		closest_hit, closest_distance = BVH.TraverseRay(
			local_ray,
			primitive_acceleration.tree.root,
			visit_primitive_bvh_leaf_closest,
			traversal_context,
			nil,
			closest_distance
		)

		for _, primitive_idx in ipairs(primitive_acceleration.uncached_indices or {}) do
			local primitive = primitives[primitive_idx]
			local hit = test_primitive_with_limit(
				ray,
				local_ray,
				primitive,
				primitive_idx,
				model.Owner,
				local_to_world,
				closest_distance
			)

			if hit and (not closest_hit or hit.distance < closest_hit.distance) then
				hit.model = model
				closest_hit = hit
				closest_distance = hit.distance
			end
		end

		if closest_hit then closest_hit.model = model end

		return closest_hit
	end

	for prim_idx, primitive in ipairs(primitives) do
		local hit = test_primitive_with_limit(
			ray,
			local_ray,
			primitive,
			prim_idx,
			model.Owner,
			local_to_world,
			closest_distance
		)

		if hit and (not closest_hit or hit.distance < closest_hit.distance) then
			hit.model = model
			closest_hit = hit
			closest_distance = hit.distance
		end
	end

	if closest_hit then closest_hit.model = model end

	return closest_hit
end

local function collect_model_hits(ray, model, filter_fn, a, b, c, d, e, f, hits, skip_model_aabb)
	if filter_fn and not filter_fn(model.Owner, a, b, c, d, e, f) then return end

	local primitives = get_ray_primitives(ray, model)

	if not model.Visible or not model.Raycast or not (primitives and primitives[1]) then
		return
	end

	local world_to_local, local_to_world = get_model_transforms(model)
	local local_ray = transform_ray(ray, world_to_local, model_ray)
	local local_aabb = get_spatial_local_aabb(model)

	if not skip_model_aabb and local_aabb then
		local aabb_hit = BVH.RayAABBIntersection(local_ray, local_aabb)

		if not aabb_hit then return end
	end

	local primitive_acceleration = get_model_primitive_acceleration(model, primitives)

	if primitive_acceleration and primitive_acceleration.tree then
		local traversal_context = primitive_acceleration.tree.traversal_context
		traversal_context.acceleration = primitive_acceleration.tree
		traversal_context.ray = ray
		traversal_context.local_ray = local_ray
		traversal_context.entity = model.Owner
		traversal_context.local_to_world = local_to_world
		traversal_context.hits = hits
		BVH.TraverseRay(
			local_ray,
			primitive_acceleration.tree.root,
			visit_primitive_bvh_leaf_collect,
			traversal_context,
			nil,
			math.huge
		)

		for _, primitive_idx in ipairs(primitive_acceleration.uncached_indices or {}) do
			local primitive = primitives[primitive_idx]
			local hit = test_primitive(ray, local_ray, primitive, primitive_idx, model.Owner, local_to_world)

			if hit then
				hit.model = model
				hits[#hits + 1] = hit
			end
		end

		return
	end

	for prim_idx, primitive in ipairs(primitives) do
		local hit = test_primitive(ray, local_ray, primitive, prim_idx, model.Owner, local_to_world)

		if hit then
			hit.model = model
			hits[#hits + 1] = hit
		end
	end
end

local function visit_model_bvh_leaf_closest(node, context, best_hit, best_distance)
	for i = node.first, node.last do
		local item = context.acceleration.components[i]

		if item.dead then goto continue end

		local hit = test_model_closest(
			context.ray,
			item.component,
			context.filter_fn,
			context.a,
			context.b,
			context.c,
			context.d,
			context.e,
			context.f,
			best_distance,
			true
		)

		if hit and hit.distance < best_distance then
			best_hit = hit
			best_distance = hit.distance
		end

		::continue::
	end

	return best_hit, best_distance
end

local function visit_model_bvh_leaf_collect(node, context, best_hit, best_distance)
	for i = node.first, node.last do
		local item = context.acceleration.components[i]

		if item.dead then goto continue end

		collect_model_hits(
			context.ray,
			item.component,
			context.filter_fn,
			context.a,
			context.b,
			context.c,
			context.d,
			context.e,
			context.f,
			context.hits,
			true
		)

		::continue::
	end

	return best_hit, best_distance
end

local function visit_grid_closest(model, context, closest_distance)
	local hit = test_model_closest(
		context.ray,
		model,
		context.filter_fn,
		context.a,
		context.b,
		context.c,
		context.d,
		context.e,
		context.f,
		closest_distance,
		false
	)

	if hit and hit.distance < closest_distance then
		context.grid_hit = hit
		return hit.distance
	end

	return closest_distance
end

local function visit_grid_collect(model, context, limit)
	collect_model_hits(
		context.ray,
		model,
		context.filter_fn,
		context.a,
		context.b,
		context.c,
		context.d,
		context.e,
		context.f,
		context.hits,
		false
	)
	return limit
end

local find_closest_hit_in_source

local function find_closest_hit(ray, filter_fn, a, b, c, d, e, f)
	return find_closest_hit_in_source(get_scene_source(), ray, filter_fn, a, b, c, d, e, f)
end

find_closest_hit_in_source = function(source, ray, filter_fn, a, b, c, d, e, f)
	if not source then return nil end

	local closest_hit = nil
	local closest_distance = ray.max_distance or math.huge

	if source.tree then
		local traversal_context = source.traversal_context
		traversal_context.acceleration = source.tree
		traversal_context.ray = ray
		traversal_context.filter_fn = filter_fn
		traversal_context.a = a
		traversal_context.b = b
		traversal_context.c = c
		traversal_context.d = d
		traversal_context.e = e
		traversal_context.f = f
		closest_hit, closest_distance = BVH.TraverseRay(
			ray,
			source.tree.root,
			visit_model_bvh_leaf_closest,
			traversal_context,
			nil,
			closest_distance
		)
	end

	if source.grid then
		local traversal_context = source.traversal_context
		traversal_context.ray = ray
		traversal_context.filter_fn = filter_fn
		traversal_context.a = a
		traversal_context.b = b
		traversal_context.c = c
		traversal_context.d = d
		traversal_context.e = e
		traversal_context.f = f
		traversal_context.grid_hit = nil
		source.grid:WalkRay(ray, closest_distance, visit_grid_closest, traversal_context)
		local hit = traversal_context.grid_hit

		if hit then
			traversal_context.grid_hit = nil
			closest_hit = hit
			closest_distance = hit.distance
		end
	end

	for _, model in ipairs(source.dynamic_models) do
		local hit = test_model_closest(ray, model, filter_fn, a, b, c, d, e, f, closest_distance, false)

		if hit and hit.distance < closest_distance then
			closest_hit = hit
			closest_distance = hit.distance
		end
	end

	return closest_hit
end

local function distance_sort(a, b)
	return a.distance < b.distance
end

local function collect_hits_in_source(source, ray, filter_fn, a, b, c, d, e, f)
	local hits = {}

	if not source then return hits end

	if source.tree then
		local traversal_context = source.traversal_context
		traversal_context.acceleration = source.tree
		traversal_context.ray = ray
		traversal_context.filter_fn = filter_fn
		traversal_context.a = a
		traversal_context.b = b
		traversal_context.c = c
		traversal_context.d = d
		traversal_context.e = e
		traversal_context.f = f
		traversal_context.hits = hits
		BVH.TraverseRay(
			ray,
			source.tree.root,
			visit_model_bvh_leaf_collect,
			traversal_context,
			nil,
			math.huge
		)
	end

	if source.grid then
		local traversal_context = source.traversal_context
		traversal_context.ray = ray
		traversal_context.filter_fn = filter_fn
		traversal_context.a = a
		traversal_context.b = b
		traversal_context.c = c
		traversal_context.d = d
		traversal_context.e = e
		traversal_context.f = f
		traversal_context.hits = hits
		source.grid:WalkRay(ray, ray.max_distance, visit_grid_collect, traversal_context)
	end

	for _, model in ipairs(source.dynamic_models) do
		collect_model_hits(ray, model, filter_fn, a, b, c, d, e, f, hits, false)
	end

	table.sort(hits, distance_sort)
	return hits
end

function raycast.Cast(origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	max_distance = max_distance or math.huge
	local ray = create_ray(origin, direction, max_distance)
	return collect_hits_in_source(get_scene_source(), ray, filter_fn, a, b, c, d, e, f)
end

function raycast.CastClosest(origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	max_distance = max_distance or math.huge
	local ray = create_ray(origin, direction, max_distance)
	return find_closest_hit(ray, filter_fn, a, b, c, d, e, f)
end

function raycast.CastClosestAsSeen(origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	local ray = create_ray(origin, direction, max_distance)
	ray.AsSeen = true
	return find_closest_hit(ray, filter_fn, a, b, c, d, e, f)
end

function raycast.CastClosestSolid(origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	local ray = create_ray(origin, direction, max_distance)
	ray.SkipSeeThrough = true
	return find_closest_hit(ray, filter_fn, a, b, c, d, e, f)
end

function raycast.CastClosestSolidAsSeen(origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	local ray = create_ray(origin, direction, max_distance)
	ray.SkipSeeThrough = true
	ray.AsSeen = true
	return find_closest_hit(ray, filter_fn, a, b, c, d, e, f)
end

function raycast.CastClosestUnskinned(origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	local ray = create_ray(origin, direction, max_distance)
	ray.SkipSkinned = true
	return find_closest_hit(ray, filter_fn, a, b, c, d, e, f)
end

do
	local function has_unskinned(model)
		for _, primitive in ipairs(model:GetRenderEntries()) do
			local polygon = primitive.polygon3d

			if primitive.brush_planes or polygon and not polygon.SkinRig then return true end
		end

		return false
	end

	local boxes, box_room = ffi.new("double[?]", 6 * 64), 64

	local function gather_unskinned(model, models)
		if not (model.Visible and model.Raycast and has_unskinned(model)) then return end

		local bounds = model:GetWorldAABB()
		local index = #models

		if index == box_room then
			local wider = ffi.new("double[?]", 6 * box_room * 2)
			ffi.copy(wider, boxes, 6 * box_room * 8)
			boxes, box_room = wider, box_room * 2
		end

		models[index + 1] = model
		index = index * 6
		boxes[index], boxes[index + 1], boxes[index + 2] = bounds.min_x, bounds.min_y, bounds.min_z
		boxes[index + 3], boxes[index + 4], boxes[index + 5] = bounds.max_x, bounds.max_y, bounds.max_z
	end

	-- fills models with what CastClosestUnskinned could hit inside the box, for many short rays next to each other:
	-- cast them with CastClosestUnskinnedFrom before anything else is gathered
	function raycast.GatherUnskinned(box, models)
		table.clear(models)
		Visual.Library.VisitBox(box, gather_unskinned, models)
	end

	local ray = create_scratch_ray()
	ray.SkipSkinned = true

	function raycast.CastClosestUnskinnedFrom(models, origin, direction, max_distance)
		local length = math.sqrt(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z)
		local dx, dy, dz = direction.x / length, direction.y / length, direction.z / length
		local ox, oy, oz = origin.x, origin.y, origin.z
		local ex, ey, ez = ox + dx * max_distance, oy + dy * max_distance, oz + dz * max_distance
		local min_x, min_y, min_z = math.min(ox, ex), math.min(oy, ey), math.min(oz, ez)
		local max_x, max_y, max_z = math.max(ox, ex), math.max(oy, ey), math.max(oz, ez)
		ray.origin.x, ray.origin.y, ray.origin.z = ox, oy, oz
		ray.direction.x, ray.direction.y, ray.direction.z = dx, dy, dz
		ray.inv_direction.x = BVH.GetInverse(dx)
		ray.inv_direction.y = BVH.GetInverse(dy)
		ray.inv_direction.z = BVH.GetInverse(dz)
		ray.max_distance = max_distance
		local closest_hit
		local closest_distance = max_distance

		for i = 1, #models do
			local box = (i - 1) * 6

			if
				boxes[box] <= max_x and
				boxes[box + 3] >= min_x and
				boxes[box + 1] <= max_y and
				boxes[box + 4] >= min_y and
				boxes[box + 2] <= max_z and
				boxes[box + 5] >= min_z
			then
				local hit = test_model_closest(ray, models[i], nil, nil, nil, nil, nil, nil, nil, closest_distance, false)

				if hit and hit.distance < closest_distance then
					closest_hit = hit
					closest_distance = hit.distance
				end
			end
		end

		return closest_hit
	end
end

function raycast.CastClosestFromCamera(camera, filter_fn, a)
	local width, height = render2d.GetSize()
	return raycast.CastClosestAsSeen(
		camera:GetPosition(),
		camera:ScreenToWorldDirection(Vec2(width / 2, height / 2), width, height),
		math.huge,
		filter_fn,
		a
	)
end

function raycast.CreateModelSource(models)
	return build_static_model_source(models)
end

function raycast.CastClosestFromSource(source, origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	max_distance = max_distance or math.huge
	local ray = create_ray(origin, direction, max_distance)
	return find_closest_hit_in_source(source, ray, filter_fn, a, b, c, d, e, f)
end

function raycast.CastFromSource(source, origin, direction, max_distance, filter_fn, a, b, c, d, e, f)
	max_distance = max_distance or math.huge
	local ray = create_ray(origin, direction, max_distance)
	return collect_hits_in_source(source, ray, filter_fn, a, b, c, d, e, f)
end

return raycast
