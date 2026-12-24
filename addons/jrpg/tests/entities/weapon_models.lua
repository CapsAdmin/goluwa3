local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local weapons = import("lua/weapons.lua")
local scene = import("goluwa/entities/scene.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
import("addons/jrpg/lua/autorun/weapons.lua")

T.Test("A staff comes back with its moveset after serializing", function()
	local staff = weapons.Spawn("weapon_staff", Vec3())
	local copy = scene.Deserialize(scene.SerializeEntities({staff}), Entity.World)[1]
	staff:Remove()
	T(copy.weapon_melee:GetMoveset())["=="]("staff")
	copy:Remove()
end)
