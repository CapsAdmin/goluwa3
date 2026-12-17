local prefab = import("goluwa/entities/prefab.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local surface_properties = import("lua/source_loader/surface_properties.lua")
local prop_data = import("lua/source_loader/prop_data.lua")
local props = {}
prefab.Register(
		"prop_physics",
		{
			inputs = {
				{
					Name = "Model",
					Type = "string",
					Default = "",
					Targets = {{Node = "visual", Component = "visual", Property = "ModelPath"}},
				},
				{
					Name = "Offset",
					Type = "vec3",
					Default = Vec3(),
					Targets = {{Node = "visual", Component = "transform", Property = "Position"}},
				},
			},
			entities = {
				{guid = "root", components = {}},
				{
					guid = "visual",
					parent = "root",
					properties = {Name = "visual"},
					components = {transform = {}, visual = {}, animator = {Playing = false}},
				},
			},
		}
	).builtin = true
prefab.Register(
		"prop_ragdoll",
		{
			inputs = {
				{
					Name = "Model",
					Type = "string",
					Default = "",
					Targets = {
						{Node = "root", Component = "source_ragdoll", Property = "ModelPath"},
						{Node = "visual", Component = "visual", Property = "ModelPath"},
					},
				},
			},
			entities = {
				{guid = "root", components = {source_ragdoll = {}}},
				{
					guid = "visual",
					parent = "root",
					properties = {Name = "visual"},
					components = {transform = {}, visual = {}, animator = {Playing = false}},
				},
			},
		}
	).builtin = true
local CLEARANCE = 0.02
local BOX_DENSITY = 150
local MIN_BOX_EXTENT = 0.05
local DEFAULT_FRICTION = 0.8
local DEFAULT_RESTITUTION = 0.25

local function get_hull_children(physics)
	local children = {}

	for _, child in ipairs(physics.children) do
		if child.Polygon3D then child = convex_hull.FromPolygon3D(child.Polygon3D) end

		if child and child.ConvexHull then children[#children + 1] = child end
	end

	return children
end

local function get_lowest(children, rotation)
	local lowest = math.huge

	for _, child in ipairs(children) do
		for _, vertex in ipairs(child.ConvexHull.vertices) do
			lowest = math.min(lowest, rotation:VecMul(child.Position + vertex).y)
		end
	end

	return lowest
end

function props.Spawn(model_path, position, rotation, on_spawn, options)
	local done = false
	local exact = options and options.Exact
	local fade_out = options and options.Lifetime and {Time = options.Lifetime} or nil
	local data = not (options and options.Gib) and prop_data.Get(model_path)

	model_loader.LoadModel(
		model_path,
		function(model)
			if done then return end

			done = true
			local physics = model.physics
			local has_hulls = false

			if physics then
				for _, child in ipairs(physics.children) do
					if child.ConvexHull or child.Polygon3D then
						has_hulls = true

						break
					end
				end
			end

			if not has_hulls then
				local points = {}
				local vegetation = false

				for _, entry in ipairs(model) do
					local mesh = entry.mesh

					if mesh:GetLODLevel() == 0 then
						if mesh:GetBendHeight() > 0 then vegetation = true end

						for _, vertex in ipairs(mesh.packed and mesh:GetVertices() or mesh.Vertices) do
							points[#points + 1] = vertex
						end
					end
				end

				if not points[1] then
					local min, max = model.bounds.min, model.bounds.max

					for _, x in ipairs{min.x, max.x} do
						for _, y in ipairs{min.y, max.y} do
							for _, z in ipairs{min.z, max.z} do
								points[#points + 1] = {pos = Vec3(x, y, z)}
							end
						end
					end
				end

				local child = convex_hull.FromPolygon3D({Vertices = points})
				local center = child.Position
				local size = child.ConvexHull.bounds_max - child.ConvexHull.bounds_min
				local lowest = math.huge

				for _, vertex in ipairs(child.ConvexHull.vertices) do
					lowest = math.min(lowest, rotation:VecMul(center + vertex).y)
				end

				local entity = Entity.New{
					Transient = false,
					Name = model_path:match("([^/]+)%.%w+$") or model_path,
					transform = {
						Position = position + Vec3(0, exact and 0 or CLEARANCE - lowest, 0) + rotation:VecMul(center),
						Rotation = rotation,
					},
					network = SERVER and {} or nil,
					rigid_body = {
						ConvexHull = child.ConvexHull,
						MotionType = "dynamic",
						CollideWorldOnly = vegetation,
						Mass = math.max(size.x * size.y * size.z, MIN_BOX_EXTENT ^ 3) * BOX_DENSITY,
						AutomaticMass = false,
						Friction = DEFAULT_FRICTION,
						Restitution = DEFAULT_RESTITUTION,
						FrictionCombineMode = "multiply",
						RestitutionCombineMode = "multiply",
					},
					fade_out = fade_out,
					surface_exposure = RENDER_3D and {} or nil,
					prefab = {Path = "prop_physics", Inputs = {Model = model_path, Offset = center * -1}},
				}

				if on_spawn then on_spawn(entity) end

				return
			end

			if not physics.mass then
				local children = get_hull_children(physics)
				local lowest = get_lowest(children, rotation)
				local volume = 0

				for _, child in ipairs(children) do
					local size = child.ConvexHull.bounds_max - child.ConvexHull.bounds_min
					volume = volume + size.x * size.y * size.z
				end

				local entity = Entity.New{
					Transient = false,
					Name = model_path:match("([^/]+)%.%w+$") or model_path,
					transform = {
						Position = position + Vec3(0, exact and 0 or CLEARANCE - lowest, 0),
						Rotation = rotation,
					},
					network = SERVER and {} or nil,
					rigid_body = {
						ShapeModelPath = model_path,
						MotionType = "dynamic",
						Mass = math.max(volume, MIN_BOX_EXTENT ^ 3) * BOX_DENSITY,
						AutomaticMass = false,
						Friction = DEFAULT_FRICTION,
						Restitution = DEFAULT_RESTITUTION,
						FrictionCombineMode = "multiply",
						RestitutionCombineMode = "multiply",
					},
					fade_out = fade_out,
					surface_exposure = RENDER_3D and {} or nil,
					prefab = {Path = "prop_physics", Inputs = {Model = model_path}},
				}

				if on_spawn then on_spawn(entity) end

				return
			end

			if physics.ragdoll then
				local lowest = math.huge
				local root = physics.ragdoll.solids[1]
				local rest_rotation = root.bone_rotation
				local rest_position = root.bone_position + rest_rotation:VecMul(root.mass_center)

				for _, solid in ipairs(physics.ragdoll.solids) do
					for _, child in ipairs(solid.children) do
						for _, vertex in ipairs(child.ConvexHull.vertices) do
							lowest = math.min(
								lowest,
								rotation:VecMul(solid.bone_position + solid.bone_rotation:VecMul(child.Position + vertex)).y
							)
						end
					end
				end

				local entity = Entity.New{
					Transient = false,
					Name = model_path:match("([^/]+)%.%w+$") or model_path,
					transform = {
						Position = position + Vec3(0, exact and 0 or CLEARANCE - lowest, 0) + rotation:VecMul(rest_position),
						Rotation = rotation * rest_rotation,
					},
					network = SERVER and {} or nil,
					fade_out = fade_out,
					prefab = {Path = "prop_ragdoll", Inputs = {Model = model_path}},
				}

				if on_spawn then on_spawn(entity) end

				return
			end

			local surface = surface_properties.Get(physics.surface_property or "default")
			local hull_min, hull_max = Vec3(math.huge, math.huge, math.huge), Vec3(-math.huge, -math.huge, -math.huge)

			if data then
				for _, child in ipairs(physics.children) do
					for _, vertex in ipairs(child.ConvexHull.vertices) do
						local point = child.Position + vertex + physics.center_of_mass
						hull_min = Vec3(
							math.min(hull_min.x, point.x),
							math.min(hull_min.y, point.y),
							math.min(hull_min.z, point.z)
						)
						hull_max = Vec3(
							math.max(hull_max.x, point.x),
							math.max(hull_max.y, point.y),
							math.max(hull_max.z, point.z)
						)
					end
				end
			end

			local entity = Entity.New{
				Transient = false,
				Name = model_path:match("([^/]+)%.%w+$") or model_path,
				transform = {
					Position = position + (
							exact and
							Vec3() or
							Vec3(
								0,
								CLEARANCE - get_lowest(physics.children, rotation) - rotation:VecMul(physics.center_of_mass).y,
								0
							)
						),
					Rotation = rotation,
				},
				network = SERVER and {} or nil,
				rigid_body = {
					ShapeModelPath = model_path,
					MotionType = "dynamic",
					Mass = physics.mass,
					Inertia = physics.inertia,
					AutomaticMass = false,
					Friction = surface.friction,
					Restitution = surface.elasticity,
					FrictionCombineMode = "multiply",
					RestitutionCombineMode = "multiply",
					LinearDamping = physics.damping,
					AirLinearDamping = physics.damping,
					AngularDamping = physics.rotation_damping,
					AirAngularDamping = physics.rotation_damping,
				},
				health = data and
					{Health = data.Health, MaxHealth = data.Health, RemoveOnDeath = true} or
					nil,
				breakable = data and
					{
						Model = model_path,
						Center = (hull_min + hull_max) * 0.5,
						Size = hull_max - hull_min,
					} or
					nil,
				fade_out = fade_out,
				surface_exposure = RENDER_3D and {} or nil,
				prefab = {
					Path = "prop_physics",
					Inputs = {Model = model_path},
				},
			}

			if on_spawn then on_spawn(entity) end
		end,
		nil,
		function(err)
			wlog("failed to load %s: %s", model_path, tostring(err))
		end
	)
end

return props
