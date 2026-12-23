local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
import("lua/components/character_movement.lua")
import("addons/game/lua/autorun/characters.lua")
local BUTTON = usercmd.BUTTON

local function create(speed)
	Entity.New{
		transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(100, 1, 100)},
		rigid_body = {
			MotionType = "static",
			WorldGeometry = true,
			Shape = BoxShape.New(Vec3(1, 1, 1)),
		},
	}
	local entity = Entity.New{
		ComponentSet = {"transform", "ai_controller", "character_pose", "health"},
		transform = {Position = Vec3(0, 0.05, 0)},
		ai_controller = {Wander = false},
	}
	entity.ai_controller:Teleport(Vec3(0, 0.05, 0), 0)
	entity.character_movement:SetGroundSpeed(speed or 3.81)
	return entity
end

-- holds a command and returns how many times the character started to do what `is` asks for
local function hold(entity, seconds, buttons, forward, is)
	local movement = entity.character_movement
	local count, was = 0, false

	function entity.ai_controller:NextCommand()
		local cmd = self.cmd
		cmd.pressed = bit.band(buttons, bit.bnot(cmd.buttons))
		cmd.buttons = buttons
		cmd.forward = forward
		cmd.side = 0
		return cmd
	end

	for _ = 1, seconds * 60 do
		physics.UpdateFixed(1 / 60)
		entity.character_pose:OnUpdate(1 / 60)
		local now = movement[is](movement)

		if now and not was then count = count + 1 end

		was = now
	end

	return count
end

local RUN = bit.bor(BUTTON.ACTIVE, BUTTON.SPRINT)
local DUCK = bit.bor(BUTTON.ACTIVE, BUTTON.CROUCH)

T.TestPhysics("holding crouch and forward out of a jump rolls once and goes on crouched", function()
	local entity = create()
	hold(entity, 1, RUN, 1, "IsRolling")
	hold(entity, 0.1, bit.bor(RUN, BUTTON.JUMP), 1, "IsRolling")
	T(hold(entity, 3, DUCK, 1, "IsRolling"))["=="](1)
	local movement = entity.character_movement
	local speed = entity.rigid_body:GetVelocity():GetLength()
	T(movement:IsCrouching())["=="](true)
	T(speed)["~"](movement.GroundSpeed * movement.CrouchMultiplier, 0.1)
	entity:Remove()
end)

T.TestPhysics("holding crouch alone out of a running jump slides to a stop", function()
	local entity = create()
	hold(entity, 1, RUN, 1, "IsSliding")
	hold(entity, 0.1, bit.bor(RUN, BUTTON.JUMP), 1, "IsSliding")
	T(hold(entity, 3, DUCK, 0, "IsSliding"))["=="](1)
	T(entity.character_movement:IsCrouching())["=="](true)
	T(entity.rigid_body:GetVelocity():GetLength())["<"](0.3)
	entity:Remove()
end)

T.TestPhysics("turning around at a sprint skids once, before the character runs back", function()
	local entity = create()
	hold(entity, 1, RUN, 1, "IsSkidding")
	T(hold(entity, 0.15, RUN, -1, "IsSkidding"))["=="](1)
	local before = entity.rigid_body:GetVelocity().z
	T(hold(entity, 1, RUN, -1, "IsSkidding"))["<"](2)
	T(before * entity.rigid_body:GetVelocity().z)["<"](0)
	T(hold(entity, 0.5, RUN, -1, "IsSkidding"))["=="](0)
	entity:Remove()
end)

T.TestPhysics("a character that strolls turns around without a skid", function()
	local entity = create(1.5)
	hold(entity, 1, BUTTON.ACTIVE, 1, "IsSkidding")
	T(hold(entity, 1, BUTTON.ACTIVE, -1, "IsSkidding"))["=="](0)
	entity:Remove()
end)

T.TestPhysics("feet that skid strike the ground every so often along the way, and coming down from a height does once", function()
	local entity = create()
	local seen = {skid = 0, land = 0}
	local along

	event.AddListener("Impact", "footwork_test", function(info)
		if info.Entity ~= entity or not seen[info.Kind] then return end

		seen[info.Kind] = seen[info.Kind] + 1

		if info.Kind == "skid" then along = info.Force end
	end)

	hold(entity, 1, RUN, 1, "IsSkidding")
	T(seen.skid)["=="](0)
	hold(entity, 0.5, RUN, -1, "IsSkidding")
	T(seen.skid)[">"](1)
	T(along.z)["<"](0)
	entity.ai_controller:Teleport(Vec3(0, 2, 0), 0)
	hold(entity, 1.5, BUTTON.ACTIVE, 0, "IsSkidding")
	event.RemoveListener("Impact", "footwork_test")
	T(seen.land)["=="](1)
	entity:Remove()
end)
