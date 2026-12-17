local T = import("test/environment.lua")
local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")
local CATCHES = {
	"fishing_dumb_fish",
	"fishing_junk",
	"fishing_furniture",
	"fishing_building_props",
	"fishing_explosive_barrel",
	"fishing_small_money",
	"fishing_big_money",
	"fishing_present",
	"fishing_rock",
	"fishing_ancient_pottery",
	"fishing_copper_ingot",
	"fishing_iron_ingot",
	"fishing_steel_ingot",
	"fishing_thumper",
	"fishing_claw_scanner",
	"fishing_hopper_mine",
	"fishing_stove",
	"fishing_angry_baby",
	"fishing_aqua_mine",
	"fishing_bomb",
	"fishing_heavy",
	"fishing_tribal_figurines",
}

local function tick(frames)
	for _ = 1, frames do
		physics.UpdateFixed(1 / 60)
		system.SetElapsedTime(system.GetElapsedTime() + 1 / 60)
		event.Call("Update", 1 / 60)
	end
end

T.Test("the first fishing mod's catches are fish with how it caught them", function()
	for _, class in ipairs(CATCHES) do
		local info = fishing.GetInfo(class)
		T(info.Kind)["=="]("fish")
		T(info.Catch.Level >= 0 and info.Catch.Rareness >= 1000)["=="](true)
		T(info.Rareness >= 0 and info.Rareness < 1)["=="](true)
	end

	T(fishing.GetInfo("fishing_junk").Catch.Bait)["=="](nil)
	T(fishing.GetInfo("fishing_dumb_fish").Catch.Bait[1])["=="]("models/weapons/w_bugbait.mdl")
	T(fishing.GetInfo("fishing_rock").Catch.Sellable)["=="](false)
	T(fishing.GetInfo("fishing_explosive_barrel").Rareness)["=="](0)
end)

T.TestPhysics("a catch with many models is one of them, and a catch that does not scale spawns at size 1", function()
	local models = import("goluwa/entities/prefab.lua").Get("fishing_junk").entities[1].components.fishing_item.Models
	local junk = fishing.Create("fishing_junk", Vec3(0, 5, 0))
	local shape = junk.fishing_item:GetShapeModel()
	T(table.has_value(models, shape) ~= false)["=="](true)
	T(junk.model:GetModelPath())["=="](shape)
	T(junk.fishing_item:GetSize())["=="](1)
	junk:Remove()
end)

T.TestPhysics("an explosive barrel blows up when it is hit", function()
	local barrel = fishing.Create("fishing_explosive_barrel", Vec3(0, 5, 0))
	tick(2)
	barrel.fishing_item:Kill()
	tick(2)
	T(barrel:IsValid())["=="](false)
end)
