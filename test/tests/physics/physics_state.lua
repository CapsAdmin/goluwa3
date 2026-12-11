local T = import("test/environment.lua")
local physics = import("goluwa/physics.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local test_helpers = import("test/physics_helpers.lua")

T.TestPhysics("the physics state loads no entity, window or render modules", function()
	local loaded = physics.ExecInWorker[[
		local out = {}

		for path in pairs(import.loaded) do
			out[#out + 1] = path
		end

		return out
	]]
	local forbidden = {}

	for _, path in ipairs(loaded) do
		if
			path:find("^goluwa/entities/") or
			path:find("^goluwa/window") or
			path:find("^goluwa/render/") or
			path:find("^goluwa/render2d/") or
			(
				path:find("^goluwa/render3d/") and
				not path:find("^goluwa/render3d/core/")
			)
		then
			forbidden[#forbidden + 1] = path
		end
	end

	T(table.concat(forbidden, ", "))["=="]("")
end)

local function create_box(position)
	local entity = Entity.New{
		transform = {Position = position},
		rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1)), MotionType = "static"},
	}
	return entity
end

T.TestPhysics("a filtered ray skips the owners the filter rejects and hits the nearest one it accepts", function()
	local near = create_box(Vec3(0, 0, 5))
	local middle = create_box(Vec3(0, 0, 10))
	local far = create_box(Vec3(0, 0, 15))
	local options = {IgnoreRigidBodies = false}
	local hit = physics.RayCast(
		Vec3(0, 0, 0),
		Vec3(0, 0, 1),
		100,
		nil,
		function(entity)
			return entity == far
		end,
		options
	)
	T(hit.entity == far)["=="](true)
	T(hit.distance)["~"](14.5, 1e-4)
	hit = physics.RayCast(Vec3(0, 0, 0), Vec3(0, 0, 1), 100, near, nil, options)
	T(hit.entity == middle)["=="](true)
	near:Remove()
	middle:Remove()
	far:Remove()
end)

T.TestPhysics("a transform moved before a step reaches the physics state before that step", function()
	local ground = test_helpers.CreateFlatGround("physics_state_ground")
	local box = Entity.New{
		transform = {Position = Vec3(0, 2, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(0.5, 0.5, 0.5)), GravityScale = 0},
	}
	test_helpers.Simulate(1, 1 / 60)
	box.transform:SetPosition(Vec3(3, 2, 0))
	test_helpers.Simulate(1, 1 / 60)
	T(box.rigid_body.Position.x)["~"](3, 1e-4)
	T(box.transform:GetPosition().x)["~"](3, 1e-4)
	box:Remove()
	ground:Remove()
end)

T.TestPhysics("a write on the mirror reaches the physics state and a step copies the result back", function()
	local box = Entity.New{
		transform = {Position = Vec3(1, 2, 3)},
		rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1)), GravityScale = 0},
	}
	local body = box.rigid_body
	body:SetVelocity(Vec3(4, 5, 6))
	local position, velocity = unpack(
		physics.ExecInWorker(
			"local _, body = ... return {body.Position:Copy(), body.Velocity:Copy()}",
			body
		)
	)
	T(position.x)["=="](1)
	T(position.z)["=="](3)
	T(velocity.y)["=="](5)
	physics.ExecInWorker("local _, body = ... body.Velocity:Set(7, 8, 9)", body)
	T(body.Velocity.x)["=="](4)
	physics.Step(1 / 60)
	T(body.Velocity.x)["=="](7)
	box:Remove()
end)

T.TestPhysics("a removed body's row is reused only after a step has let go of it", function()
	local remote = import("goluwa/physics/remote.lua")
	local first = Entity.New{transform = {}, rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))}}
	local handle = first.rigid_body.Handle
	first:Remove()
	local second = Entity.New{transform = {}, rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))}}
	T(second.rigid_body.Handle ~= handle)["=="](true)
	test_helpers.Simulate(1, 1 / 60)
	local made = {}
	local reused

	for i = 1, 64 do
		made[i] = Entity.New{
			transform = {Position = Vec3(i * 3, 5, 0)},
			rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))},
		}

		if made[i].rigid_body.Handle == handle then
			reused = made[i]

			break
		end
	end

	T(reused ~= nil)["=="](true)
	T(remote.bodies[handle] == reused.rigid_body)["=="](true)
	test_helpers.Simulate(1, 1 / 60)
	T(reused.rigid_body.Position.y)[">"](4.9)
	second:Remove()

	for _, entity in ipairs(made) do
		entity:Remove()
	end
end)
