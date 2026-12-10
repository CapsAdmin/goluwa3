local T = import("test/environment.lua")
local physics = import("goluwa/physics.lua")
local Entity = import("goluwa/entities/entity.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local CapsuleShape = import("goluwa/physics/shapes/capsule.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local AABB = import("goluwa/structs/aabb.lua")
local sweep_helpers = import("goluwa/physics/shapes/sweep_helpers.lua")
local Collision = import("goluwa/physics/collision_builder.lua")

local function create_brush_box_body(name, mins, maxs)
	local ent = Entity.New({Name = name or "sweep_world_brush"})
	ent:AddComponent("transform")
	local model = {
		Owner = ent,
		Visible = true,
		WorldSpaceVertices = true,
		AABB = AABB(mins.x, mins.y, mins.z, maxs.x, maxs.y, maxs.z),
		Primitives = {
			{
				brush_planes = {
					{normal = Vec3(1, 0, 0), dist = maxs.x},
					{normal = Vec3(-1, 0, 0), dist = -mins.x},
					{normal = Vec3(0, 1, 0), dist = maxs.y},
					{normal = Vec3(0, -1, 0), dist = -mins.y},
					{normal = Vec3(0, 0, 1), dist = maxs.z},
					{normal = Vec3(0, 0, -1), dist = -mins.z},
				},
				aabb = AABB(mins.x, mins.y, mins.z, maxs.x, maxs.y, maxs.z),
			},
		},
	}
	ent:AddComponent(
		"rigid_body",
		{
			Shape = MeshShape.New{Model = model},
			MotionType = "static",
			GravityScale = 0,
			WorldGeometry = true,
		}
	)
	return ent
end

local function create_triangle_world_body(name)
	local ent = Entity.New({Name = name or "sweep_world_triangle"})
	ent:AddComponent("transform")
	local poly = Polygon3D.New()
	poly:AddVertex{pos = Vec3(-2, 0, -2), uv = Vec2(0, 0), normal = Vec3(0, 1, 0)}
	poly:AddVertex{pos = Vec3(2, 0, -2), uv = Vec2(1, 0), normal = Vec3(0, 1, 0)}
	poly:AddVertex{pos = Vec3(0, 0, 2), uv = Vec2(0.5, 1), normal = Vec3(0, 1, 0)}
	poly:BuildBoundingBox()
	ent:AddComponent(
		"rigid_body",
		{
			Shape = MeshShape.New{Polygon3D = poly},
			MotionType = "static",
			GravityScale = 0,
			WorldGeometry = true,
		}
	)
	return ent
end

local function create_mesh_body(name, position)
	local ent = Entity.New({Name = name})
	ent:AddComponent("transform")
	ent.transform:SetPosition(position or Vec3())
	local poly = Polygon3D.New()
	poly:AddVertex{pos = Vec3(-2, 0, -2), uv = Vec2(0, 0), normal = Vec3(0, 1, 0)}
	poly:AddVertex{pos = Vec3(2, 0, -2), uv = Vec2(1, 0), normal = Vec3(0, 1, 0)}
	poly:AddVertex{pos = Vec3(0, 0, 2), uv = Vec2(0.5, 1), normal = Vec3(0, 1, 0)}
	poly:BuildBoundingBox()
	ent:AddComponent(
		"rigid_body",
		{
			Shape = MeshShape.New{Polygon3D = poly},
			MotionType = "static",
			GravityScale = 0,
		}
	)
	return ent
end

T.TestPhysics("Physics sweep sphere hits brush world", function()
	local world_ent = create_brush_box_body("sweep_world_brush", Vec3(-2, 0, -2), Vec3(2, 1, 2))
	local hit = physics.Sweep(Vec3(2.8, 0.5, 0), Vec3(-1.5, 0, 0), 0.5, nil, nil, {})
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](world_ent.rigid_body)
	T(hit.normal.x)[">"](0.9)
	T(hit.position.x)[">="](1.99)
	T(hit.position.x)["<="](2.01)
	world_ent:Remove()
end)

T.TestPhysics("Physics sweep point hits triangle floor", function()
	local ent = create_triangle_world_body("sweep_world_triangle")
	local hit = physics.Sweep(Vec3(0, 2, 0), Vec3(0, -3, 0), 0, nil, nil, {})
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](ent.rigid_body)
	T(hit.normal.y)[">"](0.9)
	T(hit.position.y)[">="](-0.01)
	T(hit.position.y)["<="](0.01)
	T(hit.point.y)[">="](-0.01)
	T(hit.point.y)["<="](0.01)
	T(hit.triangle_index)["=="](0)
	ent:Remove()
end)

T.TestPhysics("Physics sweep collider box hits triangle floor", function()
	local world_ent = create_triangle_world_body("sweep_world_triangle_box")
	local ent = Entity.New({Name = "sweep_box_body"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 1.5, 0))
	local body = ent:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local hit = physics.SweepCollider(body, Vec3(0, 1.5, 0), Vec3(0, -2.0, 0), ent, nil, {})
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](world_ent.rigid_body)
	T(hit.normal.y)[">"](0.9)
	T(hit.position.y)[">="](-0.01)
	T(hit.position.y)["<="](0.01)
	body:GetOwner():Remove()
	world_ent:Remove()
end)

T.TestPhysics("Physics sweep collider capsule hits triangle floor", function()
	local world_ent = create_triangle_world_body("sweep_world_triangle_capsule")
	local ent = Entity.New({Name = "sweep_capsule_body"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 2.2, 0))
	local body = ent:AddComponent("rigid_body", {
		Shape = CapsuleShape.New(0.5, 2.0),
		GravityScale = 0,
	})
	local hit = physics.SweepCollider(body, Vec3(0, 2.2, 0), Vec3(0, -2.5, 0), ent, nil, {})
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](world_ent.rigid_body)
	T(hit.normal.y)[">"](0.9)
	T(hit.position.y)[">="](-0.01)
	T(hit.position.y)["<="](0.01)
	body:GetOwner():Remove()
	world_ent:Remove()
end)

T.TestPhysics("Physics sweep sphere hits rigid body box", function()
	local ent = Entity.New({Name = "sweep_body_box"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 0.5, 0))
	ent:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local hit = physics.Sweep(
		Vec3(2.5, 0.5, 0),
		Vec3(-3, 0, 0),
		0.5,
		nil,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["~="](nil)
	T(hit.normal.x)[">"](0.9)
	ent:Remove()
end)

T.TestPhysics("Physics sweep sphere hits rigid body sphere", function()
	local ent = Entity.New({Name = "sweep_body_sphere"})
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 0, 0))
	ent:AddComponent(
		"rigid_body",
		{
			Shape = SphereShape.New(0.6),
			Radius = 0.6,
			GravityScale = 0,
		}
	)
	local hit = physics.Sweep(
		Vec3(2.5, 0, 0),
		Vec3(-3, 0, 0),
		0.5,
		nil,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["~="](nil)
	T(hit.normal.x)[">"](0.9)
	ent:Remove()
end)

T.TestPhysics("Physics sweep sphere uses moving rigid body previous pose", function()
	local ent = Entity.New({Name = "sweep_body_sphere_moving"})
	ent:AddComponent("transform")
	local body = ent:AddComponent(
		"rigid_body",
		{
			Shape = SphereShape.New(0.6),
			Radius = 0.6,
			GravityScale = 0,
		}
	)
	body:SetPreviousPosition(Vec3(0, 0, 0))
	body:SetPosition(Vec3(5, 0, 0))
	local hit = physics.Sweep(
		Vec3(2.5, 0, 0),
		Vec3(-5, 0, 0),
		0.5,
		nil,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](body)
	T(hit.fraction)["<"](0.6)
	ent:Remove()
end)

T.TestPhysics("Physics sweep collider box hits rigid body box", function()
	local target = Entity.New({Name = "sweep_target_box"})
	target:AddComponent("transform")
	target.transform:SetPosition(Vec3(0, 0.5, 0))
	target:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local query = Entity.New({Name = "sweep_query_box"})
	query:AddComponent("transform")
	query.transform:SetPosition(Vec3(2.4, 0.5, 0))
	local body = query:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local hit = physics.SweepCollider(
		body,
		Vec3(2.4, 0.5, 0),
		Vec3(-3, 0, 0),
		query,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["~="](nil)
	T(hit.normal.x)[">"](0.9)
	query:Remove()
	target:Remove()
end)

T.TestPhysics("Physics sweep collider capsule hits rigid body sphere", function()
	local target = Entity.New({Name = "sweep_target_sphere"})
	target:AddComponent("transform")
	target.transform:SetPosition(Vec3(0, 0.8, 0))
	target:AddComponent(
		"rigid_body",
		{
			Shape = SphereShape.New(0.6),
			Radius = 0.6,
			GravityScale = 0,
		}
	)
	local query = Entity.New({Name = "sweep_query_capsule"})
	query:AddComponent("transform")
	query.transform:SetPosition(Vec3(2.3, 0.8, 0))
	local body = query:AddComponent(
		"rigid_body",
		{
			Shape = CapsuleShape.New(0.45, 1.8),
			GravityScale = 0,
		}
	)
	local hit = physics.SweepCollider(
		body,
		Vec3(2.3, 0.8, 0),
		Vec3(-3, 0, 0),
		query,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["~="](nil)
	T(hit.normal.x)[">"](0.9)
	query:Remove()
	target:Remove()
end)

T.TestPhysics("Physics sweeps hit compound hulls away from the body origin", function()
	local collision = Collision.New()
	collision:Box(5, 0.1, 3, 2, 0.2, 2)
	local target = Entity.New{
		Name = "sweep_target_compound",
		transform = {Position = Vec3(0, 0, 0)},
		rigid_body = {MotionType = "static", Shapes = collision:Build().children},
	}
	local query = Entity.New{
		Name = "sweep_query_capsule",
		transform = {Position = Vec3(5, 2, 3)},
		rigid_body = {Shape = CapsuleShape.New(0.3, 1.2), GravityScale = 0},
	}
	local options = {IncludeRigidBodies = true}
	local hit = physics.SweepCollider(query.rigid_body, Vec3(5, 2, 3), Vec3(0, -3, 0), query, nil, options)
	T(hit)["~="](nil)
	T(hit.rigid_body == target.rigid_body)["=="](true)
	T(hit.position.y)["~"](0.2, 0.01)
	local sphere_hit = physics.Sweep(Vec3(5, 2, 3), Vec3(0, -3, 0), 0.25, query, nil, options)
	T(sphere_hit)["~="](nil)
	T(sphere_hit.rigid_body == target.rigid_body)["=="](true)
	T(sphere_hit.position.y)["~"](0.2, 0.01)
	T(
		physics.SweepCollider(query.rigid_body, Vec3(0, 2, 0), Vec3(0, -3, 0), query, nil, options)
	)["=="](nil)
	query:Remove()
	target:Remove()
end)

T.TestPhysics("Physics sweep sphere hits rigid body mesh", function()
	local target = create_mesh_body("sweep_target_mesh", Vec3(0, 0, 0))
	local hit = physics.Sweep(
		Vec3(0, 2, 0),
		Vec3(0, -3, 0),
		0,
		nil,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](target.rigid_body)
	T(hit.primitive)["~="](nil)
	T(hit.triangle_index)["=="](0)
	T(hit.normal.y)[">"](0.9)
	T(hit.position.y)[">="](-0.01)
	T(hit.position.y)["<="](0.01)
	target:Remove()
end)

T.TestPhysics("Physics sweep collider box hits rigid body mesh", function()
	local target = create_mesh_body("sweep_target_mesh_box", Vec3(0, 0, 0))
	local query = Entity.New({Name = "sweep_query_box_mesh"})
	query:AddComponent("transform")
	query.transform:SetPosition(Vec3(0, 1.5, 0))
	local body = query:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local hit = physics.SweepCollider(
		body,
		Vec3(0, 1.5, 0),
		Vec3(0, -2.0, 0),
		query,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](target.rigid_body)
	T(hit.primitive)["~="](nil)
	T(hit.triangle_index)["=="](0)
	T(hit.normal.y)[">"](0.9)
	query:Remove()
	target:Remove()
end)

T.TestPhysics("Physics sweep hits world geometry rigid body by default", function()
	local target = create_mesh_body("sweep_target_world_mesh", Vec3(0, 0, 0))
	target.rigid_body:SetWorldGeometry(true)
	local hit = physics.Sweep(Vec3(0, 2, 0), Vec3(0, -3, 0), 0, nil, nil, {})
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](target.rigid_body)
	T(hit.primitive)["~="](nil)
	T(hit.triangle_index)["=="](0)
	T(hit.normal.y)[">"](0.9)
	target:Remove()
end)

T.TestPhysics("Physics sweep collider box uses moving rigid body previous pose", function()
	local target = Entity.New({Name = "sweep_target_box_moving"})
	target:AddComponent("transform")
	local target_body = target:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(0.4, 1, 1.6)),
			GravityScale = 0,
		}
	)
	target_body:SetPreviousPosition(Vec3(0, 0.5, 0))
	target_body:SetPosition(Vec3(5, 0.5, 0))
	local query = Entity.New({Name = "sweep_query_box_moving_target"})
	query:AddComponent("transform")
	query.transform:SetPosition(Vec3(2.5, 0.5, 0))
	local body = query:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local hit = physics.SweepCollider(
		body,
		Vec3(2.5, 0.5, 0),
		Vec3(-5, 0, 0),
		query,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](target_body)
	T(hit.fraction)["<"](0.7)
	query:Remove()
	target:Remove()
end)

T.TestPhysics("Physics sweep collider box handles rotating rigid body target pose", function()
	local target = Entity.New({Name = "sweep_target_box_rotating"})
	target:AddComponent("transform")
	target.transform:SetPosition(Vec3(0, 0.5, 0))
	local target_body = target:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local previous_rotation = Quat()
	previous_rotation:Identity()
	local current_rotation = Quat()
	current_rotation:Identity()
	current_rotation:RotateYaw(math.pi / 2)
	target_body:SetPreviousRotation(previous_rotation)
	target_body:SetRotation(current_rotation)
	local query = Entity.New({Name = "sweep_query_box_rotating_target"})
	query:AddComponent("transform")
	query.transform:SetPosition(Vec3(2.4, 0.5, 0))
	local body = query:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local hit = physics.SweepCollider(
		body,
		Vec3(2.4, 0.5, 0),
		Vec3(-3, 0, 0),
		query,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](target_body)
	T(hit.normal.x)[">"](0.7)
	query:Remove()
	target:Remove()
end)

T.TestPhysics("Physics sweep sphere handles rotating rigid body target pose", function()
	local target = Entity.New({Name = "sweep_target_box_rotating_sphere_query"})
	target:AddComponent("transform")
	local target_body = target:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(1, 1, 1)),
			GravityScale = 0,
		}
	)
	local previous_rotation = Quat()
	previous_rotation:Identity()
	local current_rotation = Quat()
	current_rotation:Identity()
	current_rotation:RotateYaw(math.pi / 2)
	target_body:SetPreviousRotation(previous_rotation)
	target_body:SetRotation(current_rotation)
	local hit = physics.Sweep(
		Vec3(2.5, 0.5, 0),
		Vec3(-3, 0, 0),
		0.5,
		nil,
		nil,
		{
			IncludeRigidBodies = true,
			IgnoreWorld = true,
		}
	)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](target_body)
	T(hit.normal.x)[">"](0.7)
	target:Remove()
end)

T.TestPhysics("Point sweep hits triangles far from the origin", function()
	local sweep_mesh = import("goluwa/physics/sweep_mesh.lua")
	local triangles = {
		{
			Vec3(-62.788799285888672, 205.604248046875, 31.089822769165039),
			Vec3(-51.206401824951172, 204.50349426269531, 43.078632354736328),
			Vec3(-51.206401824951172, 204.09580993652344, 31.089822769165039),
		},
		{
			Vec3(-39.462074279785156, 209.23002624511719, 24.236129760742188),
			Vec3(-39.462074279785156, 209.27342224121094, 25.482742309570312),
			Vec3(-39.109649658203125, 209.24285888671875, 24.917135238647461),
		},
		{
			Vec3(4.3338737487792969, 3.357410192489624, 77.114402770996094),
			Vec3(6.0198001861572266, 3.3704972267150879, 75.209396362304688),
			Vec3(4.3338737487792969, 3.0459420680999756, 75.209396362304688),
		},
	}

	for _, triangle in ipairs(triangles) do
		local a, b, c = triangle[1], triangle[2], triangle[3]
		local normal = (b - a):GetCross(c - a):GetNormalized()
		local centroid = (a + b + c) / 3
		local hit = sweep_mesh.SweepSphereAgainstTriangle(centroid + normal * 0.02, normal * -0.04, 0, a, b, c, 1)
		T(hit)["~="](nil)
		T(math.abs(hit.t - 0.5))["<"](0.01)
	end
end)

T.TestPhysics("Sphere sweep point contact with a tilted box follows the rounded corner, not the end face plane", function()
	local rad = math.rad(10)
	local length = 8
	local thickness = 0.5
	local corner = Vec3(0, 2.5, 0)
	local direction = Vec3(0, math.sin(rad), -math.cos(rad))
	local normal = Vec3(0, math.cos(rad), math.sin(rad))
	local ramp = Entity.New({Name = "point_contact_ramp"})
	ramp:AddComponent("transform")
	ramp.transform:SetPosition(corner - direction * (length / 2) - normal * (thickness / 2))
	ramp.transform:SetRotation(Quat(math.sin(rad / 2), 0, 0, math.cos(rad / 2)))
	local body = ramp:AddComponent(
		"rigid_body",
		{
			Shape = BoxShape.New(Vec3(8, thickness, length)),
			MotionType = "static",
			GravityScale = 0,
		}
	)
	local collider = body:GetColliders()[1]
	local polyhedron = collider:GetPhysicsShape():GetPolyhedron(body)
	local radius = 0.305
	local movement = Vec3(0, 0, 0.06)

	local function contact(point)
		return sweep_helpers.GetPolyhedronContactForPointAtPose(
			collider,
			polyhedron,
			point,
			radius,
			body:GetPosition(),
			body:GetRotation(),
			movement
		)
	end

	T(contact(Vec3(0, 2.825, -0.2)))["=="](nil)
	local over_corner = contact(Vec3(0, 2.5 + 0.2, 0.1))
	T(over_corner)["~="](nil)
	T(over_corner.normal.y)[">"](0.9)
	local over_face = contact(corner + normal * 0.2 - direction * 1)
	T(over_face)["~="](nil)
	T(over_face.normal:Dot(normal))[">"](0.999)
	ramp:Remove()
end)

T.TestPhysics("Physics point sweep hits a small box at the end of a long sweep", function()
	local ent = Entity.New{
		transform = {Position = Vec3(150, 0, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(0.3, 0.3, 0.3)), MotionType = "static"},
	}
	local options = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}
	local hit = physics.Sweep(Vec3(0, 0.1, 0), Vec3(300, 0, 0), 0, nil, nil, options)
	T(hit)["~="](nil)
	T(hit.rigid_body)["=="](ent.rigid_body)
	T(hit.position.x)["~"](149.85, 1e-3)
	ent:Remove()
end)
