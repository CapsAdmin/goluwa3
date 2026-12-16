local T = import("test/environment.lua")

T.Test3D("weapon events burst their emitters: the hit, the force, the muzzle flash, the tool hit and bullets leave holes", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local vfx = import("goluwa/render3d/vfx/vfx.lua")
	local physics = import("goluwa/physics.lua")

	if not physics.instance then physics.Initialize() end

	local sounds = import("lua/sounds.lua")
	local weapon_effects = import("lua/weapon_effects.lua")
	import("lua/damage.lua")
	local saved_play = sounds.Play
	sounds.Play = function() end
	local muzzle = Entity.New{transform = {Position = Vec3(0, 1, 0)}}
	local weapon = {weapon = {GetMuzzle = ||->muzzle}}
	weapon_effects.MuzzleFlash(weapon, Vec3(0, 0, 1), "pistol")
	T(vfx.HasBurst("muzzle_flash"))["=="](true)
	weapon_effects.Hit(weapon, Vec3(0, 1, 2), Vec3(0, 0, -1), Vec3(0, 0, 0))
	T(vfx.HasBurst("hit_position"))["=="](true)
	T(vfx.HasBurst("hit_normal"))["=="](true)
	weapon_effects.Hit(weapon, Vec3(0, 1, 2), Vec3(0, 0, -1), Vec3(0, 0, 10))
	T(vfx.HasBurst("hit_force:Strength=3"))["=="](true)
	weapon_effects.ToolTrace(weapon, Vec3(0, 1, 3), Vec3(0, 0, -1))
	T(vfx.HasBurst("tool_hit"))["=="](true)
	weapon_effects.ClearHoles()
	weapon_effects.Bullet(weapon, Vec3(0, 1, -3), Vec3(0, 0, 1), Vec3(0, 0, -4), NULL, "concrete", 1)
	weapon_effects.Bullet(
		weapon,
		Vec3(0, 1, -3),
		Vec3(0, 0, 1),
		Vec3(0, 0, -4),
		Entity.New{transform = {}, health = {}},
		"flesh",
		1
	)
	T(weapon_effects.CountHoles())["=="](1)
	weapon_effects.ClearHoles()
	sounds.Play = saved_play

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)

T.Test3D("bullet holes are decals on static surfaces that take them and sprites elsewhere", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local shapes = import("goluwa/entities/shapes.lua")
	local Material = import("goluwa/render3d/material/material.lua")
	local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
	local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
	local physics = import("goluwa/physics.lua")

	if not physics.instance then physics.Initialize() end

	local sounds = import("lua/sounds.lua")
	local weapon_effects = import("lua/weapon_effects.lua")
	local saved_play = sounds.Play
	sounds.Play = function() end
	local muzzle = Entity.New{transform = {Position = Vec3(0, 1, 0)}}
	local weapon = {weapon = {GetMuzzle = ||->muzzle}}

	local function wall(x, receiver)
		local material = Material.New()
		material:SetDecalReceiver(receiver)
		return shapes.Box{
			Position = Vec3(x, 1, -3.5),
			Size = Vec3(2, 2, 1),
			Material = material,
			RigidBody = {MotionType = "static"},
		}
	end

	wall(0, projected_decals.RECEIVE_STATIC)
	wall(4, 0)
	weapon_effects.ClearHoles()
	runtime_decals.Clear()
	weapon_effects.Bullet(weapon, Vec3(0, 1, -3), Vec3(0, 0, 1), Vec3(0, 0, -4), NULL, "concrete", 1)
	T(runtime_decals.GetCount())["=="](1)
	weapon_effects.Bullet(weapon, Vec3(4, 1, -3), Vec3(0, 0, 1), Vec3(0, 0, -4), NULL, "concrete", 1)
	T(runtime_decals.GetCount())["=="](1)
	T(weapon_effects.CountHoles())["=="](2)
	weapon_effects.ClearHoles()
	T(runtime_decals.GetCount())["=="](0)
	sounds.Play = saved_play

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)
