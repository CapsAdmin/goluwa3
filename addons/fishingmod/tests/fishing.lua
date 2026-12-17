local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local physics = import("goluwa/physics.lua")
local damage = import("lua/damage.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local pac_outfit = import("lua/source_loader/pac_outfit.lua")
local fishing = import("lua/fishing.lua")
import("addons/fishingmod/lua/autorun/fishing.lua")

local function use_memory_storage()
	local saved = {}
	fishing.SetStorage{
		Load = function(key)
			return saved[key]
		end,
		Save = function(key, stats)
			saved[key] = table.copy(stats)
		end,
	}
	return saved
end

T.Test("every bait and fish from the original is registered under its own name", function()
	local bait = fishing.GetClasses("bait")
	local fish = fishing.GetClasses("fish")
	T(table.concat(bait, ","))["=="]("chinese,hula_flyer,melon")
	T(#fish)[">="](6)
	T(fishing.Get("hula_flyer").Name)["=="]("hula flyer")
	T(fishing.Get("bomb").Type)["=="]("fish")
	T(fishing.Get("base_fish").Name)["=="]("base fish")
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
	T(saved["local"].inventory.melon)["=="](2)
	player:Remove()
end)

T.Test("the rod outfit keeps its attach points, offset frames and clip planes", function()
	local records, info = pac_outfit.ToRecords(fishing.LoadOutfit("rod"), {Parent = "model", Root = "w physics"})
	local by_guid = {}

	for _, record in ipairs(records) do
		by_guid[record.guid] = record
	end

	T(info.Nodes["first attach point"] ~= nil)["=="](true)
	T(info.Nodes["second attach point"] ~= nil)["=="](true)
	local toolgun = by_guid[info.Models["w toolgun"]]
	T(#toolgun.components.visual.ClipPlanes)["=="](3)
	-- model 7 has a position and angle offset, so its model and children hang under an offset node
	local screen_pivot = by_guid[info.Nodes.screen]
	local offset = by_guid[screen_pivot.parent]
	T(offset.properties.Name)["=="]("model 7 offset")
	T(by_guid[info.Models["model 7"]].parent)["=="](offset.guid)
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
	local bait = fishing.Create("melon", Vec3(0, 2, 0), {Size = 2})
	local component = bait.fishing_entity
	T(component.Size)["=="](2)
	T(component:GetDefinition().ClassName)["=="]("melon")
	T(bait.rigid_body:GetMass())["~"](fishing.Get("melon").Mass * 2)
	T(fishing.CountClass("melon"))["=="](1)
	bait:Remove()
end)

T.TestPhysics("a fish swims under water and floats up once it is dead", function()
	create_water()
	local fish = fishing.Create("aqua_mine", Vec3(0, -4, 0), {Size = 1})
	step(120)
	local alive_y = fish.transform:GetPosition().y
	T(alive_y < -0.5)["=="](true)
	damage.Deal(fish, {Damage = 10000, Type = "generic"})
	T(fish.health:IsDead())["=="](true)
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
	local bait = fishing.Create("melon", hook:GetPosition())
	hold(0, 2)
	T(hook:GetAttached("bait"))["=="](bait.fishing_entity)
	local cast_length = rod.Length
	hold(BUTTON.ATTACK2, 60)
	T(rod.Length < cast_length - 1)["=="](true)
	T(rod.Snapped)["=="](false)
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
