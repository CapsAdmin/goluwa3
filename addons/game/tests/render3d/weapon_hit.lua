local T = import("test/environment.lua")

T.Test3D("weapon events burst their emitters: the hit, the force, the muzzle flash, the tool hit and bullets leave holes", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local vfx = import("goluwa/render3d/vfx/vfx.lua")
	local sounds = import("lua/sounds.lua")
	local weapon_effects = import("lua/weapon_effects.lua")
	local bullet_impacts = import("lua/bullet_impacts.lua")
	import("addons/game/lua/autorun/render_3d/bullet_impacts.lua")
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
	bullet_impacts.ClearHoles()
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
	T(bullet_impacts.CountHoles())["=="](2)
	bullet_impacts.ClearHoles()
	sounds.Play = saved_play

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)

T.Test3D("bullet holes are marks that stay on what moves and go with it", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local shapes = import("goluwa/entities/shapes.lua")
	local physics = import("goluwa/physics.lua")

	if not physics.instance then physics.Initialize() end

	local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
	local sounds = import("lua/sounds.lua")
	local weapon_effects = import("lua/weapon_effects.lua")
	local bullet_impacts = import("lua/bullet_impacts.lua")
	import("addons/game/lua/autorun/render_3d/bullet_impacts.lua")
	local saved_play = sounds.Play
	sounds.Play = function() end
	local muzzle = Entity.New{transform = {Position = Vec3(0, 1, 0)}}
	local weapon = {weapon = {GetMuzzle = ||->muzzle}}
	local crate = shapes.Box{
		Position = Vec3(0, 1, -3.5),
		Size = Vec3(2, 2, 1),
		RigidBody = {MotionType = "kinematic"},
	}
	local pipeline = {
		GetTextureIndex = function()
			return 0
		end,
	}
	bullet_impacts.ClearHoles()
	runtime_decals.Clear()
	weapon_effects.Bullet(weapon, Vec3(0, 1, -3), Vec3(0, 0, 1), Vec3(0, 0, -4), crate, "concrete", 1)
	T(#runtime_decals.Query(Vec3(0, 1, -3)))["=="](1)
	crate.transform:SetPosition(Vec3(8, 1, -3.5))
	runtime_decals.Prepare(pipeline)
	T(#runtime_decals.Query(Vec3(0, 1, -3)))["=="](0)
	T(#runtime_decals.Query(Vec3(8, 1, -3)))["=="](1)
	crate:Remove()
	runtime_decals.Prepare(pipeline)
	T(runtime_decals.GetCount())["=="](0)
	bullet_impacts.ClearHoles()
	sounds.Play = saved_play

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)

T.Test3D("shooting flesh throws blood that flies out of the body and marks what stays still", function()
	local Vec3 = import("goluwa/structs/vec3.lua")
	local Entity = import("goluwa/entities/entity.lua")
	local shapes = import("goluwa/entities/shapes.lua")
	local physics = import("goluwa/physics.lua")
	local event = import("goluwa/event.lua")

	if not physics.instance then physics.Initialize() end

	local runtime_decals = import("goluwa/render3d/surfaces/runtime_decals.lua")
	local sounds = import("lua/sounds.lua")
	local weapon_effects = import("lua/weapon_effects.lua")
	local bullet_impacts = import("lua/bullet_impacts.lua")
	import("addons/game/lua/autorun/render_3d/bullet_impacts.lua")
	local blood = import("lua/blood.lua")
	local saved_play = sounds.Play
	sounds.Play = function() end
	local muzzle = Entity.New{transform = {Position = Vec3(0, 1, 3)}}
	local weapon = {weapon = {GetMuzzle = ||->muzzle}}
	shapes.Box{
		Position = Vec3(0, -0.5, 0),
		Size = Vec3(20, 1, 20),
		RigidBody = {MotionType = "static"},
	}
	local body = shapes.Box{
		Position = Vec3(0, 1.5, 0),
		Size = Vec3(0.6, 1, 0.6),
		RigidBody = {MotionType = "kinematic"},
	}
	bullet_impacts.ClearHoles()
	runtime_decals.Clear()
	blood.Clear()
	weapon_effects.Bullet(weapon, Vec3(0, 1.5, 0.3), Vec3(0, 0, 1), Vec3(0, 0, -4), body, "flesh", 1)

	for _ = 1, 120 do
		event.Call("Update", 1 / 60)
	end

	T(blood.CountSplats())[">"](0)
	-- the body has only the bullet hole, the rest of the marks are splats around it
	T(#runtime_decals.Query(Vec3(0, 1.5, 0.3), 0.3))["=="](1)
	T(#runtime_decals.Query(Vec3(0, 0, 0), 6))["=="](blood.CountSplats() + 1)
	blood.Clear()
	bullet_impacts.ClearHoles()
	T(runtime_decals.GetCount())["=="](0)
	sounds.Play = saved_play

	for _, child in ipairs(Entity.World:GetChildrenList()) do
		child:Remove()
	end
end)
