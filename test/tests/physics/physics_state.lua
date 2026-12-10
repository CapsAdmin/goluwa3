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
