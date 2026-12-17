local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local fishing = import("lua/fishing.lua")
local hob = import("lua/fishing/hob.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function step(state, seconds, loads, blocked)
	local sounds = {}

	for _ = 1, math.floor(seconds * 10 + 0.5) do
		local sound = hob.Step(state, 0.1, loads or {}, blocked)

		if sound then sounds[#sounds + 1] = sound end
	end

	return sounds
end

local function display(state, index)
	return hob.GetDisplay(hob.Snapshot(state), index, 0)
end

T.Test("a zone does nothing until switched on and switches itself off if no level is picked", function()
	local state = hob.New(2)
	T(hob.Press(state, "plus", 1))["=="]("deny")
	T(hob.Press(state, "power", 1))["=="]("beep")
	T(display(state, 1))["=="](" 0")
	local sounds = step(state, hob.SelectTimeout + 0.1, {true})
	T(state.Zones[1].On)["=="](false)
	T(sounds[#sounds])["=="]("alarm")
end)

T.Test("minus from nothing goes straight to nine and plus stops there", function()
	local state = hob.New(2)
	hob.Press(state, "power", 1)
	hob.Press(state, "minus", 1)
	T(state.Zones[1].Level)["=="](9)
	T(hob.Press(state, "plus", 1))["=="]("deny")
	hob.Press(state, "minus", 1)
	T(state.Zones[1].Level)["=="](8)
end)

T.Test("an empty zone blinks E0 and gives up", function()
	local state = hob.New(2)
	hob.Press(state, "power", 1)
	hob.Press(state, "plus", 1)
	step(state, 1, {false})
	T(hob.GetDisplay(hob.Snapshot(state), 1, 0))["=="]("E0")
	T(hob.GetDisplay(hob.Snapshot(state), 1, 0.7))["=="](" 1")
	step(state, hob.NoPanTimeout, {false})
	T(state.Zones[1].On)["=="](false)
end)

T.Test("boost takes power from the other zone and ends at nine", function()
	local state = hob.New(2)
	hob.Press(state, "power", 1)
	hob.Press(state, "minus", 1)
	hob.Press(state, "power", 2)
	hob.Press(state, "plus", 2)
	hob.Press(state, "boost", 2)
	T(state.Zones[1].Level)["=="](hob.SharedLevel)
	T(hob.Press(state, "plus", 1))["=="]("deny")
	T(hob.Press(state, "boost", 1))["=="]("deny")
	T(display(state, 2))["=="](" P")
	T(hob.GetPower(state.Zones[2]))["=="](hob.BoostPower)
	step(state, hob.BoostTime + 0.1, {true, true})
	T(state.Zones[2].Level)["=="](9)
	T(hob.Press(state, "plus", 1))["=="]("beep")
end)

T.Test("the lock refuses every touch and shows L", function()
	local state = hob.New(2)
	hob.Press(state, "power", 1)
	hob.ToggleLock(state)
	T(hob.Press(state, "power", 1))["=="]("deny")
	T(state.Zones[1].On)["=="](true)
	T(display(state, 1))["=="](" L")
	step(state, hob.LockShown + 0.1, {true})
	T(display(state, 1))["=="](" 0")
end)

T.Test("something left on the controls switches everything off with E3 until power is pressed", function()
	local state = hob.New(2)
	hob.Press(state, "power", 1)
	hob.Press(state, "minus", 1)
	local sounds = step(state, hob.BlockedTimeout + 0.1, {true}, true)
	T(sounds[#sounds])["=="]("alarm")
	T(state.Zones[1].On)["=="](false)
	T(display(state, 1))["=="]("E3")
	T(hob.Press(state, "power", 1))["=="]("deny")
	step(state, 0.1, {true}, false)
	T(hob.Press(state, "power", 1))["=="]("beep")
	T(state.Fault)["=="](false)
end)

T.Test("a zone stays hot for a while after it is switched off", function()
	local state = hob.New(2)
	hob.Press(state, "power", 1)
	hob.Press(state, "minus", 1)
	step(state, 30, {true})
	hob.Press(state, "power", 1)
	step(state, 1, {true})
	T(display(state, 1))["=="](" H")
	step(state, 120, {true})
	T(display(state, 1))["=="]("  ")
end)

T.Test("a cooked catch is worth most half way to burnt", function()
	T(fishing.GetCookedMultiplier(0))["=="](1)
	T(fishing.GetCookedMultiplier(fishing.BurntAt / 2))["=="](9)
	T(fishing.GetCookedMultiplier(fishing.BurntAt) < 1)["=="](true)
end)

T.Test("doneness reads as fishingmod 1 put it", function()
	T(fishing.GetDoneness(0))["=="]("not cooked at all")
	T(fishing.GetDoneness(150))["=="]("cooked rare")
	T(fishing.GetDoneness(550))["=="]("cooked medium well")
	T(fishing.GetDoneness(800))["=="]("almost burnt")
	T(fishing.GetDoneness(fishing.BurntAt))["=="]("burnt")
end)

T.TestPhysics("a catch's price range is its price, or the cash in's range, cooked", function()
	local fish = fishing.Create("fishing_dumb_fish", Vec3(0, 5, 0), {Size = 2}).fishing_item
	local low, high = fishing.GetValueRange(fish)
	T(low)["=="](fishing.GetValue(fish))
	T(high)["=="](low)
	fish:SetCooked(fishing.BurntAt / 2)
	T(fishing.GetValueRange(fish))["=="](low * 9)
	local money = fishing.Create("fishing_small_money", Vec3(2, 5, 0), {Size = 1}).fishing_item
	low, high = fishing.GetValueRange(money)
	T(low)["=="](1)
	T(high)["=="](300)
	fish.Owner:Remove()
	money.Owner:Remove()
end)

local function tick(seconds)
	for _ = 1, math.floor(seconds * 60) do
		physics.UpdateFixed(1 / 60)
		system.SetElapsedTime(system.GetElapsedTime() + 1 / 60)
		event.Call("Update", 1 / 60)
	end
end

T.TestPhysics("a catch put on a lit zone is snapped to its center, dies and cooks to a better price", function()
	local ground = Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {Shape = BoxShape.New(Vec3(40, 1, 40)), MotionType = "static"},
	}
	local stove = fishing.Create("fishing_stove", Vec3(0, 0.4, 0), {Size = 1})
	tick(1)
	local zone = stove.transform:GetPosition() + Vec3(0.235, 0.45, 0.07)
	local fish = fishing.Create("fishing_dumb_fish", zone, {Size = 1})
	local raw = fishing.GetValue(fish.fishing_item)
	tick(1)
	local component = stove.fishing_stove
	component:Press(nil, "power", 1)

	for _ = 1, 5 do
		component:Press(nil, "plus", 1)
	end

	tick(4)
	local item = fish.fishing_item
	T(item.Cooked > 0)["=="](true)
	T(item:IsDead())["=="](true)
	local offset = item:GetPosition() - zone
	T(math.abs(offset.x) < 0.01 and math.abs(offset.z) < 0.01)["=="](true)
	T(stove.fishing_stove.welds[item]:IsValid())["=="](true)
	T(fishing.GetValue(item) > raw)["=="](true)
	T(component:GetState().Zones[1].On)["=="](true)
	fish:Remove()
	stove:Remove()
	ground:Remove()
end)
