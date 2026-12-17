local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local use = import("goluwa/entities/use.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local damage = import("lua/damage.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")
local GADGETS = {
	"annoying_radio",
	"random_radio",
	"portal_radio",
	"gnome",
	"sawray",
	"tribal_cosmogram",
	"personality_core",
	"silver_ingot",
	"gold_ingot",
	"platinum_ingot",
	"diamond",
}

T.Test("the first mod's gadget catches are fish with how it caught them", function()
	for _, name in ipairs(GADGETS) do
		local info = fishing.GetInfo("fishing_" .. name)
		T(info.Kind)["=="]("fish")
		T(info.Catch.Level)[">"](0)
		T(info.Rareness)["=="](fishing.CatchRareness(info.Catch))
	end

	T(fishing.GetInfo("fishing_diamond").Catch.Sellable)["=="](false)
	T(fishing.GetInfo("fishing_diamond").Catch.CashIn[1])["=="](32000)
end)

if not T.HasGmod() then
	return T.Skip("fishing gadget catches", "gmod content not mounted")
end

local function tick(frames)
	for _ = 1, frames do
		physics.UpdateFixed(1 / 60)
		system.SetElapsedTime(system.GetElapsedTime() + 1 / 60)
		event.Call("Update", 1 / 60)
	end
end

local function create_ground()
	return Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(40, 1, 40)), MotionType = "static"},
	}
end

local function create_wrench(position)
	return Entity.New{
		transform = {Position = position},
		model = {ModelPath = "models/props_c17/tools_wrench01a.mdl"},
		rigid_body = {Shape = BoxShape.New(Vec3(0.3, 0.05, 0.05)), MotionType = "dynamic"},
	}
end

T.TestPhysics("a shot radio winds down to silence and a wrench brought to it fixes it", function()
	local ground = create_ground()
	local radio = fishing.Create("fishing_annoying_radio", Vec3(0, 0.3, 0), {Size = 1})
	tick(2)
	damage.Deal(radio, {Damage = 50})
	local component = radio.fishing_radio
	T(component:IsBroken())["=="](true)
	T(radio.fishing_item:IsDead())["=="](false)
	tick(120)
	T(component.Pitch)["=="](0)
	local wrench = create_wrench(radio.fishing_item:GetPosition() + Vec3(0, 0.2, 0))
	tick(5)
	T(component:IsBroken())["=="](false)
	T(component.Pitch)[">"](1)
	T(wrench:IsValid())["=="](false)
	radio:Remove()
	ground:Remove()
end)

-- the portal radio's own model is not mounted, and a missing model's fallback needs a renderer, so its break is
-- tried on the citizen radio
T.TestPhysics("a shot radio that fizzles goes quiet until a wrench gets it going", function()
	local ground = create_ground()
	local radio = fishing.Create("fishing_annoying_radio", Vec3(0, 0.3, 0), {Size = 1})
	radio.fishing_radio:SetBreaks("fizzle")
	tick(2)
	damage.Deal(radio, {Damage = 50})
	T(radio.fishing_radio.Silent)["=="](true)
	create_wrench(radio.fishing_item:GetPosition() + Vec3(0, 0.2, 0))
	tick(5)
	T(radio.fishing_radio.Silent)["=="](false)
	radio:Remove()
	ground:Remove()
end)

T.TestPhysics("a gnome shrugs off small hits and dies of a big one or a burn", function()
	local ground = create_ground()
	local first = fishing.Create("fishing_gnome", Vec3(0, 0.3, 0), {Size = 1})
	local second = fishing.Create("fishing_gnome", Vec3(1, 0.3, 0), {Size = 1})
	tick(2)
	damage.Deal(first, {Damage = 40})
	T(first.fishing_item:IsDead())["=="](false)
	damage.Deal(first, {Damage = 60})
	T(first.fishing_item:IsDead())["=="](true)
	damage.Deal(second, {Damage = 1, Attributes = {"fire"}})
	T(second.fishing_item:IsDead())["=="](true)
	first:Remove()
	second:Remove()
	ground:Remove()
end)

T.TestPhysics("a sawray goes for a melon in the water and bites it", function()
	local water = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(40, 10, 40)},
	}
	local sawray = fishing.Create("fishing_sawray", Vec3(0, -3, 0), {Size = 1})
	local melon = fishing.Create("fishing_melon", Vec3(4, -2, 0), {Size = 1})
	tick(2)
	local start = sawray.fishing_item:GetPosition():Distance(melon.fishing_item:GetPosition())
	tick(2)
	T(sawray.fishing_sawray.target)["=="](melon.fishing_item)
	local bitten = false

	for _ = 1, 600 do
		tick(1)

		if not melon:IsValid() or melon.health.Health < 100 then
			bitten = true

			break
		end
	end

	T(bitten)["=="](true)
	T(start)[">"](3)
	sawray:Remove()

	if melon:IsValid() then melon:Remove() end

	water:Remove()
end)

T.TestPhysics("using a tribal cosmogram sends the user to some ground elsewhere", function()
	local ground = create_ground()
	local cosmogram = fishing.Create("fishing_tribal_cosmogram", Vec3(0, 0.5, 0), {Size = 1})
	cosmogram.fishing_cosmogram:SetTeleportRange(15)
	tick(2)
	local destination
	local user = Entity.New{transform = {Position = Vec3(2, 0, 0)}}
	user.character_movement = {
		TeleportTo = function(_, position)
			destination = position
		end,
	}
	T(use.Fire(cosmogram, user))["=="](cosmogram)
	T(destination ~= nil)["=="](true)
	T(math.abs(destination.y))["<"](0.05)
	cosmogram:Remove()
	user:Remove()
	ground:Remove()
end)

T.TestPhysics("a personality core picks a core and plays its look on the core node, its model missing or not", function()
	local core = fishing.Create("fishing_personality_core", Vec3(0, 5, 0), {Size = 1})
	local node = core.prefab:GetNode("core")
	local index = core.fishing_personality_core:GetCore()
	T(index >= 0 and index <= 3)["=="](true)
	T(node.animator:GetSequence())["=="](index == 0 and "idle" or string.format("Look_%02d", index + 1))

	T.WaitUntil(function()
		return not node.visual:IsLoading()
	end)

	core:Remove()
end)
