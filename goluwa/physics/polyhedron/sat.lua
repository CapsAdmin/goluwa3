local convex_sat = import("goluwa/physics/convex_sat.lua")
local polyhedron_geometry = import("goluwa/physics/polyhedron/geometry.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
-- a builtin LuaJIT cannot record ends the trace so the side traces after it do not inherit the locals of the axis loops
local trace_break = import("goluwa/jit/tracebreak.lua")
local polyhedron_sat = {}
local FACE_AXIS = Vec3()
local EDGE_AXIS_A = Vec3()
local EDGE_AXIS_B = Vec3()
local EDGE_NORMAL = Vec3()

-- how far apart the shapes may be on an axis and still count as touching, only given to axes steep enough to stand on
local function get_grounded_margin(axis_y, margin_overlap, support_axis_y)
	trace_break()
	return math.abs(axis_y) >= support_axis_y and margin_overlap or 0
end

function polyhedron_sat.CollectAxes(poly_a, rotation_a, poly_b, rotation_b, axes)
	axes = axes or {}

	for i = #axes, 1, -1 do
		axes[i] = nil
	end

	for _, face in ipairs(poly_a.faces or {}) do
		convex_sat.AddUniqueAxis(axes, rotation_a:VecMul(face.normal))
	end

	for _, face in ipairs(poly_b.faces or {}) do
		convex_sat.AddUniqueAxis(axes, rotation_b:VecMul(face.normal))
	end

	for _, edge_a in ipairs(poly_a.edges or {}) do
		local dir_a = rotation_a:VecMul(polyhedron_geometry.GetEdgeDirection(poly_a, edge_a))

		for _, edge_b in ipairs(poly_b.edges or {}) do
			local dir_b = rotation_b:VecMul(polyhedron_geometry.GetEdgeDirection(poly_b, edge_b))
			convex_sat.AddUniqueAxis(axes, dir_a:GetCross(dir_b))
		end
	end

	return axes
end

function polyhedron_sat.HasSeparatingAxis(vertices_a, vertices_b, axes)
	for _, axis in ipairs(axes) do
		if convex_sat.GetProjectedOverlap(vertices_a, vertices_b, axis) <= 0 then
			return true
		end
	end

	return false
end

function polyhedron_sat.UpdateFaceAxisCandidates(
	best,
	vertices_a,
	vertices_b,
	poly_data,
	rotation,
	center_delta,
	reference_body,
	epsilon
)
	for face_index, face in ipairs(poly_data.faces or {}) do
		convex_sat.TryUpdateAxis(
			best,
			vertices_a,
			vertices_b,
			rotation:VecMul(face.normal),
			center_delta,
			{
				kind = "face",
				reference_body = reference_body,
				face_index = face_index,
			},
			nil,
			false,
			epsilon
		)
	end

	return best
end

-- returns the index of the first face whose axis separates the shapes, nothing when none does
function polyhedron_sat.FindSeparatingFace(
	best,
	vertices_a,
	vertices_b,
	polyhedron,
	rotation,
	center_delta,
	candidate,
	margin_overlap,
	support_axis_y,
	epsilon
)
	for face_index, face in ipairs(polyhedron.faces or {}) do
		local axis = Quat.SetVecMul(FACE_AXIS, rotation, face.normal):Normalize()
		local margin = get_grounded_margin(axis.y, margin_overlap, support_axis_y)

		if
			not convex_sat.TryUpdateAxis(
				best,
				vertices_a,
				vertices_b,
				axis,
				center_delta,
				candidate,
				margin,
				false,
				epsilon
			)
		then
			return face_index
		end
	end
end

function polyhedron_sat.UpdateEdgeAxisCandidates(
	best,
	vertices_a,
	vertices_b,
	poly_a,
	rotation_a,
	poly_b,
	rotation_b,
	center_delta,
	epsilon
)
	for edge_index_a, edge_a in ipairs(poly_a.edges or {}) do
		local dir_a = rotation_a:VecMul(polyhedron_geometry.GetEdgeDirection(poly_a, edge_a))

		for edge_index_b, edge_b in ipairs(poly_b.edges or {}) do
			convex_sat.TryUpdateAxis(
				best,
				vertices_a,
				vertices_b,
				dir_a:GetCross(rotation_b:VecMul(polyhedron_geometry.GetEdgeDirection(poly_b, edge_b))),
				center_delta,
				{
					kind = "edge",
					edge_index_a = edge_index_a,
					edge_index_b = edge_index_b,
				},
				nil,
				true,
				epsilon
			)
		end
	end

	return best
end

-- returns the indices of the first edge of the polyhedron and of the triangle whose cross product separates the shapes, nothing when none does
function polyhedron_sat.FindSeparatingTriangleEdge(
	best,
	vertices_a,
	vertices_b,
	polyhedron,
	rotation,
	triangle_edges,
	center_delta,
	candidate,
	margin_overlap,
	support_axis_y,
	epsilon
)
	for edge_index, edge in ipairs(polyhedron.edges or {}) do
		local edge_axis = polyhedron_geometry.GetEdgeDirection(polyhedron, edge)

		if edge_axis then
			local world_edge_axis = Quat.SetVecMul(EDGE_AXIS_A, rotation, edge_axis)

			for triangle_edge_index = 1, 3 do
				local axis = Vec3.SetCross(EDGE_AXIS_B, world_edge_axis, triangle_edges[triangle_edge_index])
				local axis_length = axis:GetLength()

				if axis_length > epsilon then
					local normal = EDGE_NORMAL:CopyFrom(axis):Scale(1 / axis_length)
					local margin = get_grounded_margin(normal.y, margin_overlap, support_axis_y)

					if
						not convex_sat.TryUpdateAxis(
							best,
							vertices_a,
							vertices_b,
							normal,
							center_delta,
							candidate,
							margin,
							false,
							epsilon
						)
					then
						return edge_index, triangle_edge_index
					end
				end
			end
		end
	end
end

return polyhedron_sat
