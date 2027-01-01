local T = import("test/environment.lua")
local props = import("lua/props/props.lua")
local test_render = import("test/test_render.lua")

do
	local Entity = import("goluwa/entities/entity.lua")
	local Vec3 = import("goluwa/structs/vec3.lua")
	local physics = import("goluwa/physics.lua")
	local helpers = import("test/physics_helpers.lua")
	local loader = import("goluwa/render3d/model/loader.lua")
	local RAYS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

	local function drop(path)
		local loaded = false

		-- until its collision is loaded the body would settle on the shape it has without
		loader.LoadModel(path, function()
			loaded = true
		end)

		T.WaitUntilReal(function()
			return loaded
		end, 10, "the collision of " .. path)

		local entity = Entity.New{
			Name = path,
			transform = {Position = Vec3(0, 0.3, 0)},
			rigid_body = {ShapeModelPath = path, MotionType = "dynamic"},
		}
		helpers.SimulateSettled(entity.rigid_body, 1200)
		return entity
	end

	T.TestPhysics("a dropped plastic stool settles upright on its collision and keeps its windows open", function()
		local ground = helpers.CreateFlatGround("props_ground", 4)
		ground.rigid_body:SetFriction(0.8)
		local stool = drop(props.GetModelPath("furniture", "stool_red_low"))
		local resolved = props.Resolve("plastic_stool", props.presets.furniture.stool_red_low.config)
		T(stool.rigid_body:GetMass())["~"](resolved.mass, 1e-6)
		local y = stool.transform:GetPosition().y
		T(stool.transform:GetPosition().x)["~"](0, 0.05)
		T(y > -0.002 and y < 0.025)["=="](true)
		T(stool.transform:GetRotation():Up().y > 0.999)["=="](true)
		local window_y = (
				resolved.gap + resolved.rail + resolved.height - resolved.seat_thickness - resolved.band
			) / 2
		local at = stool.transform:GetPosition()
		T(physics.RayCast(at + Vec3(-1, window_y, 0.06), Vec3(1, 0, 0), 2, nil, nil, RAYS) == nil)["=="](true)
		T(physics.RayCast(at + Vec3(0.06, window_y, -1), Vec3(0, 0, 1), 2, nil, nil, RAYS) == nil)["=="](true)
		local seat = physics.RayCast(at + Vec3(0.02, resolved.height + 0.1, 0.02), Vec3(0, -1, 0), 1, nil, nil, RAYS)
		T(seat.entity == stool)["=="](true)
		T(resolved.height + 0.1 - seat.distance)["~"](resolved.height, 0.03)
		stool:Remove()
		ground:Remove()
	end)

	T.TestPhysics("a dropped folding table settles on its feet and leaves room under the top", function()
		local ground = helpers.CreateFlatGround("props_ground", 4)
		ground.rigid_body:SetFriction(0.8)
		local table_entity = drop(props.GetModelPath("furniture", "table_inox_120"))
		local y = table_entity.transform:GetPosition().y
		T(y > -0.002 and y < 0.025)["=="](true)
		T(table_entity.transform:GetRotation():Up().y > 0.999)["=="](true)
		T(
			physics.RayCast(table_entity.transform:GetPosition() + Vec3(-1, 0.45, 0.15), Vec3(1, 0, 0), 2, nil, nil, RAYS) == nil
		)["=="](true)
		T(physics.RayCast(table_entity.transform:GetPosition() + Vec3(0, 1, 0.15), Vec3(0, -1, 0), 1, nil, nil, RAYS).entity == table_entity)["=="](true)
		table_entity:Remove()
		ground:Remove()
	end)
end

T.Test3D("every props preset builds, is the same for the same seed and stands on the ground (at its height when it has one)", function()
	test_render.Init2D()

	for category, presets in pairs(props.presets) do
		for name, entry in pairs(presets) do
			local parts = props.Build(entry.generator, entry.config)
			T(#parts > 0)["=="](true)
			local resolved = props.Resolve(entry.generator, entry.config)
			local low, high = math.huge, -math.huge

			for _, part in ipairs(parts) do
				T(part.material ~= nil)["=="](true)

				if not part.planar_card then
					local vertices = part.mesh.packed.vertices

					for i = 0, part.mesh:GetVertexCount() - 1 do
						low, high = math.min(low, vertices[i].position[1]), math.max(high, vertices[i].position[1])
					end
				end
			end

			if not props.generators[entry.generator].hangs then
				T(math.abs(low) < 1e-4)["=="](true)
			end

			if resolved.height then
				T(math.abs(high - resolved.height) < 0.01)["=="](true)
			end

			props.cache = {}
			local again = props.Build(entry.generator, entry.config)
			T(again[1].mesh:GetVertexCount())["=="](parts[1].mesh:GetVertexCount())
		end
	end
end)

T.Test3D("every props preset has collision that stands on the ground inside the model", function()
	test_render.Init2D()

	for _, presets in pairs(props.presets) do
		for _, entry in pairs(presets) do
			local parts = props.Build(entry.generator, entry.config)
			local physics = parts.physics
			T(#physics.children >= 1)["=="](true)
			T(physics.body.MotionType == "static" or physics.body.Mass > 0)["=="](true)
			T(physics.body.SurfaceType ~= nil)["=="](true)
			local mesh_high = -math.huge

			for _, part in ipairs(parts) do
				local vertices = part.mesh.packed.vertices

				for i = 0, part.mesh:GetVertexCount() - 1 do
					mesh_high = math.max(mesh_high, vertices[i].position[1])
				end
			end

			local low, high = math.huge, -math.huge

			for _, child in ipairs(physics.children) do
				for _, vertex in ipairs(child.ConvexHull.vertices) do
					local y = vertex.y + child.Position.y
					low, high = math.min(low, y), math.max(high, y)
				end
			end

			if not props.generators[entry.generator].hangs then
				T(math.abs(low) < 0.002)["=="](true)
			end

			T(high < mesh_high + 0.01)["=="](true)
		end
	end
end)

T.Test3D("a street path chains straights and arcs and offsets its sharp corners", function()
	local street = import("lua/props/street.lua")
	local path = street.Path{
		start = {0, 0},
		heading = 0,
		{length = 10},
		{radius = 5, angle = 90},
		{length = 10},
	}
	T(path.length)["~"](20 + 5 * math.pi / 2, 1e-9)
	local x, z, heading = path:Frame(path.length)
	T(x)["~"](15, 1e-9)
	T(z)["~"](15, 1e-9)
	T(heading)["~"](math.pi / 2, 1e-9)
	x, z = path:Frame(10 + 5 * math.pi / 4)
	T(math.sqrt((x - 10) ^ 2 + (z - 5) ^ 2))["~"](5, 1e-9)
	x, z = path:Point(5, 2)
	T(x)["~"](5, 1e-9)
	T(z)["~"](2, 1e-9)
	local offset = path:Offset(2)
	T(#offset)["=="](3)

	for i, expected in ipairs{{0, 2}, {13, 2}, {13, 15}} do
		T(offset[i][1])["~"](expected[1], 1e-9)
		T(offset[i][2])["~"](expected[2], 1e-9)
	end
end)

do
	local lint = import("goluwa/render3d/procedural/lint.lua")

	T.Test3D("every props preset is held together without slivers or hairline gaps", function()
		test_render.Init2D()
		local findings = {}

		for category, presets in pairs(props.presets) do
			for name, entry in pairs(presets) do
				local generator = props.generators[entry.generator]

				for _, finding in ipairs(
					lint.Check(
						props.Build(entry.generator, entry.config),
						{
							gap = 0.003,
							touch = 1e-4,
							mounts = generator.mounts or (generator.hangs and {} or {"-y"}),
						}
					)
				) do
					findings[#findings + 1] = category .. "/" .. name .. ": " .. finding
				end
			end
		end

		table.sort(findings)
		T(table.concat(findings, "\n"))["=="]("")
	end)

	T.Test3D("articulated props swing through their range without passing through themselves", function()
		test_render.Init2D()
		local findings = {}

		for name, generator in pairs(props.generators) do
			for key, range in pairs(generator.articulation or {}) do
				local rest, rest_islands = lint.Crossings(props.Build(name, {}))

				for step = 0, 12 do
					local value = range[1] + (range[2] - range[1]) * step / 12
					local crossings, islands = lint.Crossings(props.Build(name, {[key] = value}))
					T(#islands)["=="](#rest_islands)

					for pair, island in pairs(crossings) do
						if not rest[pair] then
							findings[#findings + 1] = string.format(
								"%s %s = %g: pieces %s cross near (%.3f %.3f %.3f)",
								name,
								key,
								value,
								pair,
								(island.min_x + island.max_x) / 2,
								(island.min_y + island.max_y) / 2,
								(island.min_z + island.max_z) / 2
							)
						end
					end
				end
			end
		end

		table.sort(findings)
		T(table.concat(findings, "\n"))["=="]("")
	end)
end
