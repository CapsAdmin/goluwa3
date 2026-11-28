local T = import("test/environment.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

if not physics.instance then physics.Initialize() end

local function build_triangle_hit(a, b, c, hit_position, hit_normal)
	return {
		primitive = {
			polygon3d = {
				Vertices = {
					{pos = a},
					{pos = b},
					{pos = c},
				},
			},
		},
		triangle_index = 0,
		position = hit_position,
		normal = hit_normal,
	}
end

local function build_indexed_triangle_hit(vertices, indices, triangle_index, hit_position, hit_normal)
	local poly_vertices = {}

	for i, vertex in ipairs(vertices) do
		poly_vertices[i] = {pos = vertex}
	end

	return {
		primitive = {
			polygon3d = {
				Vertices = poly_vertices,
				indices = indices,
			},
		},
		triangle_index = triangle_index,
		position = hit_position,
		normal = hit_normal,
	}
end

local function build_model_triangle_hit(primitives, primitive_index, triangle_index, hit_position, hit_normal)
	local model_primitives = {}

	for i, primitive in ipairs(primitives) do
		local poly_vertices = {}

		for vertex_index, vertex in ipairs(primitive.vertices) do
			poly_vertices[vertex_index] = {pos = vertex}
		end

		model_primitives[i] = {
			polygon3d = {
				Vertices = poly_vertices,
				indices = primitive.indices,
			},
		}
	end

	local model = {
		Primitives = model_primitives,
	}
	return {
		model = model,
		primitive = model_primitives[primitive_index],
		triangle_index = triangle_index,
		position = hit_position,
		normal = hit_normal,
	}
end

local function build_brush_hit(mins, maxs, hit_position, hit_normal)
	return {
		primitive = {
			brush_planes = {
				{normal = Vec3(1, 0, 0), dist = maxs.x},
				{normal = Vec3(-1, 0, 0), dist = -mins.x},
				{normal = Vec3(0, 1, 0), dist = maxs.y},
				{normal = Vec3(0, -1, 0), dist = -mins.y},
				{normal = Vec3(0, 0, 1), dist = maxs.z},
				{normal = Vec3(0, 0, -1), dist = -mins.z},
			},
		},
		position = hit_position,
		normal = hit_normal,
	}
end

T.Test("Triangle hit surface contact keeps interior face contacts stable", function()
	local hit = build_triangle_hit(
		Vec3(-1, 0, -1),
		Vec3(1, 0, -1),
		Vec3(-1, 0, 1),
		Vec3(-0.25, 0, -0.25),
		Vec3(0, 1, 0)
	)
	local reference_point = Vec3(-0.25, 0.6, -0.25)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	T(contact ~= nil)["=="](true)
	T(math.abs(contact.position.x + 0.25))["<"](0.0001)
	T(math.abs(contact.position.y))["<"](0.0001)
	T(math.abs(contact.position.z + 0.25))["<"](0.0001)
	T(contact.normal.y)[">"](0.999)
	T(math.abs(contact.normal.x))["<"](0.0001)
	T(math.abs(contact.normal.z))["<"](0.0001)
end)

T.Test("Triangle hit surface contact resolves edge features from closest point", function()
	local hit = build_triangle_hit(
		Vec3(0, 0, 0),
		Vec3(2, 0, 0),
		Vec3(0, 0, 2),
		Vec3(1.2, 0, 0.8),
		Vec3(0, 1, 0)
	)
	local reference_point = Vec3(1.6, 0.3, 1.6)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	T(contact ~= nil)["=="](true)
	T(math.abs(contact.position.x - 1))["<"](0.0001)
	T(math.abs(contact.position.y))["<"](0.0001)
	T(math.abs(contact.position.z - 1))["<"](0.0001)
	T(contact.normal.x)[">"](0.66)
	T(contact.normal.y)[">"](0.33)
	T(contact.normal.z)[">"](0.66)
end)

T.Test("Triangle hit surface contact crosses coplanar mesh seams to the nearest triangle", function()
	local hit = build_indexed_triangle_hit(
		{
			Vec3(0, 0, 0),
			Vec3(1, 0, 0),
			Vec3(0, 0, 1),
			Vec3(1, 0, 1),
		},
		{0, 1, 2, 1, 3, 2},
		0,
		Vec3(0.5, 0, 0.5),
		Vec3(0, 1, 0)
	)
	local reference_point = Vec3(0.8, 0.4, 0.8)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	T(contact ~= nil)["=="](true)
	T(math.abs(contact.position.x - 0.8))["<"](0.0001)
	T(math.abs(contact.position.y))["<"](0.0001)
	T(math.abs(contact.position.z - 0.8))["<"](0.0001)
	T(contact.normal.y)[">"](0.999)
	T(math.abs(contact.normal.x))["<"](0.0001)
	T(math.abs(contact.normal.z))["<"](0.0001)
end)

T.Test("Triangle hit surface contact crosses seams between separate model primitives", function()
	local hit = build_model_triangle_hit(
		{
			{
				vertices = {
					Vec3(0, 0, 0),
					Vec3(1, 0, 0),
					Vec3(0, 0, 1),
				},
			},
			{
				vertices = {
					Vec3(1, 0, 0),
					Vec3(1, 0, 1),
					Vec3(0, 0, 1),
				},
			},
		},
		1,
		0,
		Vec3(0.5, 0, 0.5),
		Vec3(0, 1, 0)
	)
	local reference_point = Vec3(0.8, 0.4, 0.8)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	T(contact ~= nil)["=="](true)
	T(math.abs(contact.position.x - 0.8))["<"](0.0001)
	T(math.abs(contact.position.y))["<"](0.0001)
	T(math.abs(contact.position.z - 0.8))["<"](0.0001)
	T(contact.normal.y)[">"](0.999)
	T(math.abs(contact.normal.x))["<"](0.0001)
	T(math.abs(contact.normal.z))["<"](0.0001)
end)

T.Test("Brush hit surface contact resolves face contacts from polygonized world meshes", function()
	local hit = build_brush_hit(Vec3(-1, -1, -1), Vec3(1, 1, 1), Vec3(1, 0.2, 0.1), Vec3(1, 0, 0))
	local reference_point = Vec3(1.4, 0.2, 0.1)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	T(contact ~= nil)["=="](true)
	T(math.abs(contact.position.x - 1))["<"](0.0001)
	T(math.abs(contact.position.y - 0.2))["<"](0.0001)
	T(math.abs(contact.position.z - 0.1))["<"](0.0001)
	T(contact.normal.x)[">"](0.999)
	T(math.abs(contact.normal.y))["<"](0.0001)
	T(math.abs(contact.normal.z))["<"](0.0001)
end)

T.Test("Brush hit surface contact resolves corner contacts from polygonized world meshes", function()
	local hit = build_brush_hit(Vec3(-1, -1, -1), Vec3(1, 1, 1), Vec3(1, 1, 1), Vec3(1, 0, 0))
	local reference_point = Vec3(1.4, 1.4, 1.4)
	local contact = physics.GetHitSurfaceContact(hit, reference_point)
	T(contact ~= nil)["=="](true)
	T(math.abs(contact.position.x - 1))["<"](0.0001)
	T(math.abs(contact.position.y - 1))["<"](0.0001)
	T(math.abs(contact.position.z - 1))["<"](0.0001)
	T(contact.normal.x)[">"](0.55)
	T(contact.normal.y)[">"](0.55)
	T(contact.normal.z)[">"](0.55)
end)

T.Test("Brush hit material is the material of the side the hit normal faces", function()
	local top, side = {}, {}
	local hit = build_brush_hit(Vec3(-1, -1, -1), Vec3(1, 1, 1), Vec3(0, 1, 0), Vec3(0, 1, 0))
	hit.primitive.brush_materials = {side, nil, top}
	T(physics.GetHitMaterial(hit))["=="](top)
	hit.normal = Vec3(0.99, 0.1, 0):GetNormalized()
	T(physics.GetHitMaterial(hit))["=="](side)
	hit.normal = Vec3(0, -1, 0)
	T(physics.GetHitMaterial(hit))["=="](nil)
end)

T.TestPhysics("Ray hits on a polygon collision shape carry the material of the polygon", function()
	local Entity = import("goluwa/entities/entity.lua")
	local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
	local poly = Polygon3D.New()
	poly.Vertices = {
		{pos = Vec3(-2, 0, -2)},
		{pos = Vec3(2, 0, -2)},
		{pos = Vec3(-2, 0, 2)},
		{pos = Vec3(2, 0, 2)},
	}
	poly.indices = {0, 2, 1, 1, 2, 3}
	poly:BuildBoundingBox()
	poly.material = {}
	local ground = Entity.New{Name = "polygon_ground"}
	ground:AddComponent("transform")
	ground:AddComponent(
		"rigid_body",
		{Shapes = {{Polygon3D = poly}}, MotionType = "static", WorldGeometry = true}
	)
	local hit = physics.RayCast(Vec3(0.5, 1, 0.5), Vec3(0, -1, 0), 2)
	T(hit ~= nil)["=="](true)
	T(physics.GetHitMaterial(hit))["=="](poly.material)
end)
