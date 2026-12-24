local T = import("test/environment.lua")
local physics = import("goluwa/physics.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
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

local function falling_box()
	physics.instance.FrameAccumulator = 0
	return Entity.New{
		transform = {Position = Vec3(0, 10, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))},
	}
end

T.TestPhysics("steps queued by a frame run on the physics thread and are taken by the next", function()
	local box = falling_box()
	local body = box.rigid_body
	T(physics.QueueSteps(1 / 60))["=="](1)
	T(body.Position.y)["=="](10)
	physics.FinishSteps()
	T(body.Position.y)["<"](10)
	T(body.Velocity.y)["<"](0)
	T(box.transform:GetPosition().y)["=="](body.Position.y)
	box:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("a write made while a job runs is kept over what that job brings back", function()
	local box = falling_box()
	local body = box.rigid_body
	physics.QueueSteps(1 / 60)
	body:SetVelocity(Vec3(0, 10, 0))
	physics.FinishSteps()
	T(body.Velocity.y)["=="](10)
	T(body.Position.y)["<"](10)
	physics.QueueSteps(1 / 60)
	physics.FinishSteps()
	T(body.Velocity.y)["~"](10 - 9.81 / 60, 1e-3)
	box:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("a query made while a job runs sees the world that job leaves", function()
	local floor = create_box(Vec3(0, 0, 0))
	local box = falling_box()
	physics.QueueSteps(1 / 60)
	local hit = physics.RayCast(Vec3(0, 20, 0), Vec3(0, -1, 0), 100, nil, nil, {IgnoreRigidBodies = false})
	T(hit.entity == box)["=="](true)
	T(hit.position.y)["<"](10.5)
	physics.FinishSteps()
	floor:Remove()
	box:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("every step a frame owes sees where the last one left the bodies, and none loses its events to a call a listener makes", function()
	local ground = Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(8, 1, 8)), MotionType = "static"},
	}
	local box = falling_box()
	box.transform:SetPosition(Vec3(0, 0.52, 0))
	box.rigid_body:SetVelocity(Vec3(0, -6, 0))
	local impacts = 0
	local seen = {}

	event.AddListener("PhysicsImpact", "physics_state_test", function()
		impacts = impacts + 1
	end)

	event.AddListener("PhysicsUpdate", "physics_state_test", function()
		seen[#seen + 1] = box.rigid_body.Position.y
		physics.RayCast(Vec3(20, 5, 0), Vec3(0, -1, 0), 10)
	end)

	-- however slow the steps of other tests were
	local wait_time = physics.instance.MaxFrameWaitTime
	physics.instance.MaxFrameWaitTime = math.huge
	T(physics.QueueSteps(2 / 60))["=="](1)
	physics.FinishSteps()
	local first = box.rigid_body.Position.y
	physics.TakeSteps()
	physics.instance.MaxFrameWaitTime = wait_time
	event.RemoveListener("PhysicsImpact", "physics_state_test")
	event.RemoveListener("PhysicsUpdate", "physics_state_test")
	T(impacts)["=="](1)
	T(#seen)["=="](2)
	T(seen[2])["=="](first)
	T(seen[2])["<"](seen[1])
	box:Remove()
	ground:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("a frame that owes several ticks does not wait for slow steps, which run as one longer step that covers the same time", function()
	local system = import("goluwa/system.lua")
	local SLOW_STEP = "local stop = os.clock() + 0.05 while os.clock() < stop do end"
	local instance = physics.instance
	local box = falling_box()
	local body = box.rigid_body
	local listener_times = {}

	event.AddListener("PhysicsUpdate", "physics_state_test", function(dt)
		listener_times[#listener_times + 1] = dt
		physics.ExecDeferred(SLOW_STEP)
	end)

	physics.QueueSteps(1.01 / 60)
	physics.FinishSteps()
	physics.QueueSteps(3 / 60)
	local start = system.GetTime()
	physics.TakeSteps()
	physics.QueueSteps(1 / 60)
	T(system.GetTime() - start)["<"](0.03)
	event.RemoveListener("PhysicsUpdate", "physics_state_test")
	T(#listener_times)["=="](2)
	T(listener_times[2])["~"](3 / 60, 1e-9)
	physics.FinishSteps()
	T(body.Velocity.y)["~"](-9.81 * 4 / 60, 1e-2)
	T(body.Position.y)["~"](10 - 0.5 * 9.81 * (4 / 60) ^ 2, 5e-3)
	box:Remove()
	instance.FrameAccumulator = 0
	physics.FinishSteps()
end)

T.TestPhysics("a ray with a callback answers at once while the physics thread is idle and with the next job while it is busy", function()
	local floor = create_box(Vec3(0, -0.5, 0))
	physics.FinishSteps()
	local hits = {}

	local function answer(hit)
		hits[#hits + 1] = hit.entity
	end

	physics.RayCastThen(answer, Vec3(0, 5, 0), Vec3(0, -1, 0), 100, nil, nil, {IgnoreRigidBodies = false})
	T(#hits)["=="](1)
	physics.instance.FrameAccumulator = 0
	physics.ExecDeferred("local stop = os.clock() + 0.02 while os.clock() < stop do end")
	physics.QueueSteps(1.01 / 60)
	physics.RayCastThen(answer, Vec3(0, 5, 0), Vec3(0, -1, 0), 100, nil, nil, {IgnoreRigidBodies = false})
	T(#hits)["=="](1)
	physics.FinishSteps()
	T(#hits)["=="](1)
	physics.QueueSteps(1.01 / 60)
	physics.FinishSteps()
	T(#hits)["=="](2)
	T(hits[2] == floor)["=="](true)
	floor:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("an async ray answers at once while the physics thread is idle and never waits for a job", function()
	local remote = import("goluwa/physics/remote.lua")
	local floor = create_box(Vec3(0, -0.5, 0))
	local box = falling_box()
	local options = {IgnoreRigidBodies = false}
	physics.FinishSteps()
	local key = {}
	local idle_hit = physics.RayCastAsync(key, Vec3(0, 20, 0), Vec3(0, -1, 0), 100, nil, nil, options)
	T(idle_hit.entity == box)["=="](true)
	T(idle_hit.position.y)["~"](10.5, 1e-4)
	local late_key = {}

	local function ray_during_job()
		physics.ExecDeferred("local stop = os.clock() + 0.05 while os.clock() < stop do end")
		physics.QueueSteps(1 / 60)
		local hit = physics.RayCastAsync(late_key, Vec3(0, 20, 0), Vec3(0, -1, 0), 100, nil, nil, options)
		local idle = remote.IsIdle()
		physics.FinishSteps()
		return hit, idle
	end

	local hit, idle = ray_during_job()
	T(hit)["=="](nil)
	T(idle)["=="](false)
	physics.QueueSteps(1 / 60)
	physics.FinishSteps()
	local top = box.rigid_body.Position.y + 0.5
	hit = ray_during_job()
	T(hit.entity == box)["=="](true)
	T(hit.position.y)["~"](top, 1e-4)
	T(top)["<"](10.5)
	floor:Remove()
	box:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("a body removed while a job runs keeps its handle until the job that let go of it is taken", function()
	local remote = import("goluwa/physics/remote.lua")
	local first = falling_box()
	local handle = first.rigid_body.Handle
	physics.QueueSteps(1 / 60)
	first:Remove()
	physics.FinishSteps()
	local made = {}

	for i = 1, 64 do
		made[i] = Entity.New{transform = {}, rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))}}
		T(made[i].rigid_body.Handle ~= handle)["=="](true)
	end

	physics.QueueSteps(1 / 60)
	physics.FinishSteps()
	local reused = Entity.New{transform = {}, rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))}}
	T(reused.rigid_body.Handle)["=="](handle)
	T(remote.bodies[handle] == reused.rigid_body)["=="](true)
	reused:Remove()

	for _, entity in ipairs(made) do
		entity:Remove()
	end

	physics.FinishSteps()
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

	for i = 1, 256 do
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

T.TestPhysics("deferred code runs on the physics thread after the steps of the next job and answers with it", function()
	local record = physics.ExecDeferred("local worker, offset = ... return worker.physics.StepIndex + offset", 100)
	T(record.done)["=="](false)
	physics.Step(1 / 60)
	T(record.done)["=="](true)
	T(record.result)["=="](physics.instance.StepIndex + 100)
end)

T.TestPhysics("pushing a body that was removed this frame does nothing, as a bullet's push after the damage that removed it", function()
	local victim = falling_box()
	local other = falling_box()
	local body = victim.rigid_body
	victim:Remove()
	body:ApplyImpulse(Vec3(0, 1, 0))
	body:ApplyImpulse(Vec3(0, 1, 0), Vec3(0, 0, 0))
	body:ApplyAngularImpulse(Vec3(0, 1, 0))
	body:ApplyForce(Vec3(0, 1, 0))
	body:ApplyForceAt(0, 1, 0, 0, 0, 0)
	body:ApplyTorque(Vec3(0, 1, 0))
	physics.QueueSteps(1 / 60)
	physics.FinishSteps()
	T(other.rigid_body:GetPosition().y)["<"](10)
	other:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("removing a welded body lets go of the weld at once, before the body is made NULL and the physics state reports it", function()
	local constraints = import("goluwa/physics/constraints.lua")
	local objects = import("goluwa/objects/objects.lua")
	local a = falling_box()
	local b = Entity.New{
		transform = {Position = Vec3(0, 12, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))},
	}
	local weld = constraints.Weld(a.rigid_body, b.rigid_body, Vec3(0, 11, 0))
	b:Remove()
	T(weld:IsValid())["=="](false)
	objects.CheckRemovedObjects()
	physics.QueueSteps(1 / 60)
	physics.FinishSteps()
	physics.QueueSteps(1 / 60)
	physics.FinishSteps()
	weld:Remove()
	T(
		a.rigid_body:ShouldCollide(Entity.New{transform = {}, rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))}}.rigid_body)
	)["=="](true)
	a:Remove()
	physics.FinishSteps()
end)

T.TestPhysics("joints removed with their bodies, in any order, let go of them without restoring collision on removed bodies", function()
	local constraints = import("goluwa/physics/constraints.lua")
	local objects = import("goluwa/objects/objects.lua")

	local function box(y)
		return Entity.New{
			transform = {Position = Vec3(0, y, 0)},
			rigid_body = {Shape = BoxShape.New(Vec3(1, 1, 1))},
		}
	end

	local function step()
		objects.CheckRemovedObjects()
		physics.QueueSteps(1 / 60)
		physics.FinishSteps()
	end

	for _, order in ipairs{"joints first", "bodies first", "joints a step before"} do
		local a, b, c = box(10), box(12), box(14)
		local joints = {
			constraints.BallSocket(a.rigid_body, b.rigid_body, Vec3(0, 11, 0)),
			constraints.Hinge(b.rigid_body, c.rigid_body, Vec3(0, 13, 0), Vec3(1, 0, 0)),
		}
		step()

		if order ~= "bodies first" then
			for _, joint in ipairs(joints) do
				joint:Remove()
			end
		end

		if order == "joints a step before" then step() end

		b:Remove()
		c:Remove()
		a:Remove()

		for _ = 1, 4 do
			step()
		end
	end
end)
