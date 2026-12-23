local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local physics = import("goluwa/physics.lua")
local magic_projectile = import("lua/components/magic_projectile.lua")
local damage_types = import("lua/jrpg/damage_types.lua")

T.TestPhysics("magic projectiles of every element arc to their target and burst there, sooner than a second", function()
	local wall = Entity.New{
		transform = {Position = Vec3(0, 0, -10), Scale = Vec3(40, 40, 1)},
		rigid_body = {MotionType = "static", Shape = BoxShape.New(Vec3(1, 1, 1))},
	}

	for _, name in ipairs(damage_types.Names) do
		local projectile = magic_projectile.Cast(Vec3(), nil, Vec3(0, 0, -1), nil, Vec3(0, 0, -9.5), name, 10)
		local component = projectile.magic_projectile
		local strayed, last = 0, nil
		local steps = 0

		while projectile:IsValid() and steps < 60 do
			steps = steps + 1
			physics.UpdateFixed(1 / 60)
			last = projectile.rigid_body:GetPosition():Copy()
			strayed = math.max(strayed, math.sqrt(last.x ^ 2 + last.y ^ 2))
			component:OnUpdate(1 / 60)
		end

		T(projectile:IsValid())["=="](false)
		T(strayed)[">"](0.4)
		T((last - Vec3(0, 0, -9.5)):GetLength())["<"](1)
	end

	wall:Remove()
end)
