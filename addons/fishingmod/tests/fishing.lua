local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local damage = import("lua/damage.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function use_memory_storage()
	local saved = {}
	import("lua/player_stats.lua").SetStorage{
		Load = function(key)
			return saved[key]
		end,
		Save = function(key, stats)
			saved[key] = table.copy(stats)
		end,
	}
	return saved
end

T.Test("every bait and fish from the original is a spawnable prefab of its own", function()
	local prefab = import("goluwa/entities/prefab.lua")
	local sold = {}

	for _, class in ipairs(fishing.GetClasses("bait")) do
		for _, model in ipairs(fishing.GetInfo(class).Models) do
			sold[model:lower()] = true
		end
	end

	for _, class in ipairs(fishing.GetClasses("fish")) do
		local catch = fishing.GetInfo(class).Catch
		local found = not (catch and catch.Bait)

		for _, model in ipairs(catch and catch.Bait or {}) do
			found = found or sold[model:lower()]
		end

		T(found and "some bait catches it" or class)["=="]("some bait catches it")
	end

	T(#fishing.GetClasses("fish"))[">="](6)
	T(fishing.GetInfo("fishing_hula_flyer").Label)["=="]("hula flyer")
	T(fishing.GetInfo("fishing_bomb").Kind)["=="]("fish")
	T(fishing.GetInfo("fishing_hook"))["=="](nil)

	for _, class in ipairs(prefab.Find{Category = "fishing", Spawnable = true}) do
		if class ~= "fishing_merchant" then
			local root = prefab.Get(class).entities[1].components
			T(root.fishing_item ~= nil or root.bird ~= nil)["=="](true)
		end
	end

	-- the parts of an item are nodes of its prefab
	local nodes = {}

	for _, record in ipairs(prefab.Get("fishing_bomb").entities) do
		nodes[record.guid] = record
	end

	T(nodes.propeller1_model.components.visual ~= nil)["=="](true)
end)

T.Test("the inventory counts items and drops the ones that run out", function()
	local saved = use_memory_storage()
	local player = Entity.New{transform = {}}
	fishing.SetItemCount(player, "melon", 2)
	fishing.AddItem(player, "chinese")
	T(fishing.GetInventory(player).melon)["=="](2)
	T(fishing.RemoveItem(player, "chinese"))["=="](true)
	T(fishing.RemoveItem(player, "chinese"))["=="](false)
	T(fishing.GetInventory(player).chinese)["=="](nil)
	local sorted = fishing.GetInventorySorted{melon = 2, chinese = 1}
	T(sorted[1].class)["=="]("chinese")
	T(sorted[2].count)["=="](2)
	T(saved["local"]["fishing.inventory"].melon)["=="](2)
	player:Remove()
end)

if not T.HasGmod() then
	return T.Skip("fishing entities in water", "gmod content not mounted")
end

local function create_water()
	return Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		water_volume = {Size = Vec3(40, 10, 40)},
	}
end

local function step(frames)
	for _ = 1, frames do
		physics.UpdateFixed(1 / 60)
	end
end

T.TestPhysics("bait spawns with a body scaled by its size", function()
	local FishingItem = import("lua/components/fishing_item.lua")
	local bait = fishing.Create("fishing_melon", Vec3(0, 2, 0), {Size = 2})
	local component = bait.fishing_item
	T(component.Size)["=="](2)
	T(component:GetClass())["=="]("fishing_melon")
	T(component:GetKind())["=="]("bait")
	T(bait.transform:GetScale().x)["=="](2)
	T(bait.rigid_body:GetMass())["~"](component.Mass * 2)
	T(#FishingItem.FindByClass("fishing_melon"))["=="](1)
	bait:Remove()
end)

T.TestPhysics("a fish swims under water and floats up once it is dead", function()
	create_water()
	local fish = fishing.Create("fishing_aqua_mine", Vec3(0, -4, 0), {Size = 1})
	step(120)
	local alive_y = fish.transform:GetPosition().y
	T(alive_y < -0.5)["=="](true)
	damage.Deal(fish, {Damage = 10000, Type = "generic"})
	T(fish.fishing_item:IsDead())["=="](true)
	step(600)
	T(fish.transform:GetPosition().y > alive_y + 1)["=="](true)
end)

local function create_angler(position)
	local usercmd = import("goluwa/network/usercmd.lua")
	local cmd = usercmd.New()
	local owner = Entity.New{transform = {Position = position}, weapon_holder = {}}
	owner.character_movement = {
		Scale = 1,
		GetCommand = function()
			return cmd
		end,
		GetViewOffset = function()
			return Vec3(0, 1.6, 0)
		end,
	}
	local weapon = owner.weapon_holder:Give("weapon_fishing_rod")
	owner.weapon_holder:Equip(weapon, "right")
	local previous = 0

	-- holds these buttons for the given ticks, pressed on the first; the player is always in control (ACTIVE)
	local function hold(buttons, frames)
		buttons = bit.bor(buttons, usercmd.BUTTON.ACTIVE)

		for _ = 1, frames do
			cmd.buttons = buttons
			cmd.pressed = bit.band(buttons, bit.bnot(previous))
			previous = buttons
			physics.UpdateFixed(1 / 60)
		end
	end

	return owner, weapon.fishing_rod, hold, cmd
end

T.TestPhysics("a rod casts its hook into the water, hooks bait and reels it back in", function()
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	local hook = rod:GetHook()
	T(hook ~= nil)["=="](true)
	T(rod.Length)["~"](rod.MinLength)
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	T(rod.Length > 6)["=="](true)
	T(hook:IsInWater())["=="](true)
	local bait = fishing.Create("fishing_melon", hook:GetPosition())
	hold(0, 2)
	T(hook:GetAttached("bait"))["=="](bait.fishing_item)
	local cast_length = rod.Length
	hold(BUTTON.ATTACK2, 60)
	T(rod.Length < cast_length - 1)["=="](true)
	T(rod.Snapped)["=="](false)
	owner:Remove()
end)

T.TestPhysics("a fish that bites a baited hook is the angler's catch and gives its experience", function()
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	local hook = rod:GetHook()
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	local melon = fishing.Create("fishing_melon", hook:GetPosition())
	hold(0, 2)
	T(hook:GetAttached("bait"))["=="](melon.fishing_item)
	local fish = fishing.Create("fishing_dumb_fish", hook:GetPosition(), {Size = 1}).fishing_item
	hold(0, 2)
	T(hook:GetAttached("fish"))["=="](fish)
	T(hook:GetAttached("bait"))["=="](nil)
	T(melon:IsValid())["=="](false)
	T(fish:GetCatcher())["=="](owner)
	T(fishing.GetStats(owner).catches)["=="](1)
	T(fishing.GetStats(owner).experience)["=="](300)
	owner:Remove()
end)

T.TestPhysics("a hooked fish is afraid of the angler and pulls on the line", function()
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	local hook = rod:GetHook()
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	fishing.Create("fishing_melon", hook:GetPosition())
	hold(0, 2)
	local fish = fishing.Create("fishing_dumb_fish", hook:GetPosition(), {Size = 1})
	hold(0, 2)
	T(hook:GetAttached("fish"))["=="](fish.fishing_item)
	hold(0, 60)
	T(fish.ai_controller:GetMood())["=="]("afraid")
	T(rod.Tension)[">"](0)
	owner:Remove()
end)

T.TestPhysics("a line snaps when it pulls harder than it holds", function()
	use_memory_storage()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	hold(BUTTON.ATTACK1, 30)
	hold(0, 30)
	T(rod.Snapped)["=="](false)
	fishing.SetStat(owner, "line_strength", 5)
	hold(0, 90)
	T(rod.Snapped)["=="](true)
	T(rod:GetHook())["=="](nil)
	rod:UpdateScrollInput()
	T(rod.Owner.weapon.ScrollInput)["=="](false)
	local weapon = owner.weapon_holder:FindWeapon("weapon_fishing_rod")
	owner.weapon_holder:Unequip(weapon)
	owner.weapon_holder:Equip(weapon, "right")
	T(rod.Snapped)["=="](false)
	rod:UpdateScrollInput()
	T(rod.Owner.weapon.ScrollInput)["=="](true)
	owner:Remove()
end)

T.TestPhysics("a reeled in line yanked about, as a quick turn whips the hook, has no tension and holds", function()
	use_memory_storage()
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	local body = rod:GetHook():GetBody()
	hold(0, 90)
	local most = 0

	for i = 1, 120 do
		body:ApplyImpulse(Vec3(i % 8 < 4 and 30 or -30, 0, 0) * body:GetMass())
		hold(0, 1)
		most = math.max(most, rod.rope.Force)
		T(rod.Tension)["=="](0)
	end

	T(most)[">"](rod:GetStat("line_strength"))
	T(rod.Snapped)["=="](false)
	owner:Remove()
end)

-- physics ticks and the frame updates that run the components' thinking
local function tick(frames)
	local event = import("goluwa/event.lua")
	local system = import("goluwa/system.lua")

	for _ = 1, frames do
		physics.UpdateFixed(1 / 60)
		system.SetElapsedTime(system.GetElapsedTime() + 1 / 60)
		event.Call("Update", 1 / 60)
	end
end

T.TestPhysics("a dead bomb blows up a fuse later and takes the bombs near it with it", function()
	create_water()
	local first = fishing.Create("fishing_bomb", Vec3(0, -3, 0), {Size = 1})
	local second = fishing.Create("fishing_bomb", Vec3(1, -3, 0), {Size = 1})
	local far = fishing.Create("fishing_bomb", Vec3(15, -3, 0), {Size = 1})
	tick(2)
	first.fishing_item:Kill()
	T(first.fishing_item:IsDead())["=="](true)
	tick(60)
	T(first:IsValid())["=="](true)
	tick(90)
	T(first:IsValid())["=="](false)
	T(second.fishing_item:IsDead())["=="](true)
	T(far.fishing_item:IsDead())["=="](false)
	tick(150)
	T(second:IsValid())["=="](false)
	far:Remove()
end)

T.TestPhysics("a seagull grabs bait it is close to, and a rowing zombie shoots at it", function()
	local ground = Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {
			Shape = import("goluwa/physics/shapes/box.lua").New(Vec3(40, 1, 40)),
			MotionType = "static",
		},
	}
	local bait = fishing.Create("fishing_chinese", Vec3(3, 0.3, 0), {Size = 1})
	local seagull = Entity.New{
		transform = {Position = Vec3(3, 1, 0)},
		prefab = {Path = "fishing_seagull"},
	}
	T(seagull.health ~= nil)["=="](true)

	for _ = 1, 20 do
		if seagull.bird.Carried == bait then break end

		tick(15)
	end

	T(seagull.bird.Carried)["=="](bait)
	local zombie = fishing.Create("fishing_rowing_zombie", Vec3(0, 0.5, 8), {Size = 1})
	tick(30)
	T(zombie.fishing_rowing_zombie.Aiming)["=="](true)
	-- the bait is gone first (eaten, undone), then the seagull that held it
	bait:Remove()
	tick(5)
	seagull:Remove()
	tick(5)
	zombie:Remove()
	ground:Remove()
end)

T.TestPhysics("a seagull that grabs a fish on the ground flies off with it", function()
	local ground = Entity.New{
		transform = {Position = Vec3(0, -0.5, 0)},
		rigid_body = {
			Shape = import("goluwa/physics/shapes/box.lua").New(Vec3(40, 1, 40)),
			MotionType = "static",
		},
	}
	local highest = 0

	-- where it goes is random, and it only hops to a perch nearby
	for _ = 1, 6 do
		local fish = fishing.Create("fishing_dumb_fish", Vec3(3, 0.3, 0), {Size = 1})
		local seagull = Entity.New{
			transform = {Position = Vec3(3, 1, 0)},
			prefab = {Path = "fishing_seagull"},
		}

		for _ = 1, 40 do
			tick(15)

			if seagull.bird.Carried == fish then
				highest = math.max(highest, seagull.transform:GetPosition().y)
			end
		end

		fish:Remove()
		seagull:Remove()

		if highest > 3 then break end
	end

	T(highest)[">"](3)
	ground:Remove()
end)

T.TestPhysics("a rowing zombie strokes once for every stroke length the boat moves forward, its oars swinging in their oarlocks", function()
	local zombie = fishing.Create("fishing_rowing_zombie", Vec3(0, 5, 0), {Size = 1})
	local rower = zombie.fishing_rowing_zombie
	local forward = zombie.transform:GetRotation():VecMul(zombie.fishing_fish.Forward)
	local oar = zombie.prefab:GetNode("oar_right").transform
	zombie.rigid_body:SetVelocity(forward * rower.StrokeLength * 0.25)
	rower:OnUpdate(1)
	T(rower.stroke)["~"](0.25)
	local swept = oar:GetRotation():Copy()
	zombie.rigid_body:SetVelocity(forward * rower.StrokeLength * 0.25)
	rower:OnUpdate(1)
	T(rower.stroke)["~"](0.5)
	T(math.abs(oar:GetRotation():Dot(swept)))["<"](0.999)
	zombie:Remove()
end)

T.Test("a catch bites by the first fishing mod's rules: bait, hook depth and level", function()
	local spawning = import("lua/fishing/spawning.lua")
	local melon = "models/props_junk/watermelon01.mdl"
	local deep = fishing.Units(300)
	T(spawning.CanCatch("fishing_angry_baby", melon, deep, 3))["=="](true)
	T(spawning.CanCatch("fishing_angry_baby", melon, deep, 2))["=="](false)
	T(spawning.CanCatch("fishing_angry_baby", melon, fishing.Units(100), 3))["=="](false)
	T(spawning.CanCatch("fishing_angry_baby", "models/props_lab/huladoll.mdl", deep, 3))["=="](false)
	T(spawning.CanCatch("fishing_angry_baby", nil, deep, 3))["=="](false)
	T(spawning.CanCatch("fishing_junk", nil, deep, 0))["=="](true)
	T(spawning.CanCatch("fishing_junk", melon, deep, 0))["=="](true)
end)

local function only_catch(class)
	local spawning = import("lua/fishing/spawning.lua")
	local chance = spawning.GetCatchChance
	spawning.GetCatchChance = function(other)
		return other == class and 1 or 0
	end
	return function()
		spawning.GetCatchChance = chance
	end
end

T.TestPhysics("a catch that does not swim is on the hook as soon as it bites", function()
	local spawning = import("lua/fishing/spawning.lua")
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	local melon = fishing.Create("fishing_melon", rod:GetHook():GetPosition())
	hold(0, 2)
	local restore = only_catch("fishing_junk")
	spawning.Reset()
	spawning.SpawnFish()
	restore()
	T(melon:IsValid())["=="](false)
	local junk = rod:GetHook():GetAttached("fish")
	T(junk:GetClass())["=="]("fishing_junk")
	T(junk:GetCatcher())["=="](owner)
	spawning.SpawnFish()
	T(#import("lua/components/fishing_item.lua").FindByClass("fishing_junk"))["=="](1)
	owner:Remove()
end)

T.TestPhysics("a fish that swims shows up near the bait and is hooked when it bites", function()
	local spawning = import("lua/fishing/spawning.lua")
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	local hook = rod:GetHook()
	fishing.Create("fishing_melon", hook:GetPosition())
	hold(0, 2)
	fishing.AddExperience(owner, fishing.GetLevelExperience(3))
	local restore = only_catch("fishing_angry_baby")
	spawning.Reset()
	local baby = spawning.SpawnCatch(rod, hook)
	restore()
	T(baby.prefab.Path)["=="]("fishing_angry_baby")
	T(baby.fishing_item:GetPosition():Distance(hook:GetPosition()))["<="](spawning.MaxDistance + 0.01)
	T(spawning.IsApproaching(hook))["=="](true)
	T(spawning.SpawnFish())["=="](nil)
	local event = import("goluwa/event.lua")
	local bitten

	event.AddListener("FishingFishBite", "spawning_test", function(_, entity)
		bitten = entity
	end)

	for _ = 1, 30 do
		if bitten then break end

		hold(0, 60)
	end

	event.RemoveListener("FishingFishBite", "spawning_test")
	T(bitten)["=="](baby)
	T(baby.fishing_item:GetCatcher())["=="](owner)
	owner:Remove()
end)

T.TestPhysics("the bite cheat brings what would bite next, or the named catch, right away", function()
	local spawning = import("lua/fishing/spawning.lua")
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))
	T(select(2, spawning.ForceCatch(owner)))["=="]("the hook is not in the water")
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	local hook = rod:GetHook()
	spawning.Reset()
	local entity = spawning.ForceCatch(owner)
	T(fishing.GetInfo(entity.prefab.Path).Catch.Level)["=="](0)
	T(hook:GetAttached("fish"))["=="](entity.fishing_item)
	T(select(2, spawning.ForceCatch(owner)))["=="]("something is already on the hook")
	hook:DetachAll()
	entity:Remove()
	fishing.Create("fishing_melon", hook:GetPosition())
	hold(0, 2)
	local baby = spawning.ForceCatch(owner, "fishing_angry_baby")
	T(baby.prefab.Path)["=="]("fishing_angry_baby")
	T(spawning.IsApproaching(hook))["=="](true)
	owner:Remove()
end)

T.TestPhysics("the rod's camera looks over the shoulder, towards the screen reeled in and the bait once cast", function()
	local Quat = import("goluwa/structs/quat.lua")
	use_memory_storage()
	create_water()
	local BUTTON = import("goluwa/network/usercmd.lua").BUTTON
	local owner, rod, hold = create_angler(Vec3(0, 0.5, 0))

	local function view()
		local out = {
			Position = Vec3(0, 2.1, 0),
			Rotation = Quat(0, 0, 0, 1),
			FOV = math.rad(90),
			FirstPerson = true,
		}
		T(rod.Owner:CallLocalEvent("OnWeaponCamera", out, owner, 1))["=="](true)
		return out
	end

	T(rod.Owner:CallLocalEvent("HasWeaponCamera", owner))["=="](true)
	local held = view()
	T(held.FirstPerson)["=="](false)
	T(held.Position.x)["<"](-0.3)
	T(held.Position.z)[">"](0.5)
	T(held.FOV)["=="](math.rad(90))
	-- looking straight up still keeps the holder's chest in the frame
	local up = {
		Position = Vec3(0, 2.1, 0),
		Rotation = Quat():SetLookDirection(Vec3(0, 1, 0.01):GetNormalized(), Vec3(0, 0, -1)),
		FOV = math.rad(90),
		FirstPerson = true,
	}
	rod.Owner:CallLocalEvent("OnWeaponCamera", up, owner, 1)
	local to_chest = (Vec3(0, 2.1 - rod.CameraChest, 0) - up.Position):GetNormalized()
	T(math.acos(up.Rotation:GetForward():Dot(to_chest)))["<="](math.rad(45) * rod.CameraKeepInView + 0.01)
	-- reeled in, it leans towards the rod's screen
	local screen = Entity.New{transform = {Position = Vec3(0.5, 1.8, -0.6)}}
	rod.screen = screen

	for _ = 1, 10 do
		view()
	end

	local menu = view()
	local to_screen = (screen.transform:GetWorldPosition() - menu.Position):GetNormalized()
	T(menu.FOV)["<"](math.rad(90))
	T(menu.Rotation:GetForward():Dot(to_screen))[">"](Quat(0, 0, 0, 1):GetForward():Dot(to_screen))
	rod.screen = nil
	screen:Remove()
	hold(BUTTON.ATTACK1, 90)
	hold(0, 120)
	rod.Owner:CallLocalEvent("OnWeaponCameraDisabled")

	for _ = 1, 10 do
		view()
	end

	local cast = view()
	local to_hook = (rod:GetHook():GetPosition() - cast.Position):GetNormalized()
	T(cast.FOV)["<"](math.rad(90))
	T(cast.Rotation:GetForward():Dot(to_hook))[">"](Quat(0, 0, 0, 1):GetForward():Dot(to_hook))
	owner:Remove()
end)
