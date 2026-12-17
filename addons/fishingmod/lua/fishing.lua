local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local message = import("goluwa/network/message.lua")
local players = import("goluwa/network/players.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
local fluid = import("goluwa/physics/fluid.lua")
local units = import("goluwa/static_world/units.lua")
local vfs = import("goluwa/vfs.lua")
local luadata = import("goluwa/codecs/luadata.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local fishing = {}
fishing.Gravity = Vec3(0, -9.81, 0)
fishing.WaterDensity = 1000
-- cooking, as fishingmod 1 had it: a catch is worth up to nine times as much cooked medium, halfway to burnt, and
-- nothing left once burnt
fishing.BurntAt = 1000

function fishing.GetCookedMultiplier(cooked)
	local t = cooked / fishing.BurntAt
	local multiplier = (1 - math.abs((t - 0.5) * 2)) * 8 + 1

	if t > 0.5 then multiplier = multiplier - t end

	return multiplier
end

-- how done a catch is, in fishingmod 1's words
local DONENESS = {
	{200, "cooked rare"},
	{300, "cooked medium rare"},
	{500, "cooked medium"},
	{600, "cooked medium well"},
	{700, "cooked well done"},
	{900, "almost burnt"},
}

function fishing.GetDoneness(cooked)
	if cooked <= 0 then return "not cooked at all" end

	for _, step in ipairs(DONENESS) do
		if cooked < step[1] then return step[2] end
	end

	return "burnt"
end

-- in steps, since every tint is a material of its own
function fishing.GetCookedTint(cooked)
	local function step(x)
		return math.floor(math.clamp(x, 0, 1) * 20 + 0.5) / 20
	end

	return {
		step(1 - cooked / fishing.BurntAt),
		step(1 - cooked / (fishing.BurntAt * 0.8)),
		step(1 - cooked / (fishing.BurntAt * 0.8)),
	}
end

-- the rod length upgrade stretches the drawn pole and moves its tip, where the line leaves, out to the new end. false
-- while the rod's nodes are not there yet
fishing.RodPoleLength = 2.0955

function fishing.StretchRod(prefab, length)
	local pole = prefab:GetNode("rod_signpole001_model")
	local tip = prefab:GetNode("rod_reel_tip")

	if not (pole and tip) then return false end

	pole.transform:SetScale(Vec3(1, length, 1))
	tip.transform:SetPosition(Vec3(0, fishing.RodPoleLength * length, 0))
	return true
end

fishing.DefaultStats = {
	rod_length = 1,
	rod_width = 1,
	string_length = 95,
	reel_speed = 1,
	line_strength = 250,
	inventory = {},
	experience = 0,
	money = 0,
	catches = 0,
}

-- the models, sounds and materials come from garry's mod
function fishing.Mount()
	if fishing.mounted then return end

	fishing.mounted = true
	import("goluwa/steam/steam.lua").MountSourceGame("gmod")
end

-- distances in the original addon are in Source units
function fishing.Units(source_units)
	return source_units * units.meters
end

-- rareness is an exponent: higher keeps sizes closer to 1, the result is between 0 and 4
function fishing.GetRandomSize(rareness)
	rareness = rareness or 20
	return 1 + (math.random() ^ rareness) * 3 - (math.random() ^ rareness)
end

function fishing.GetWaterDepth(position)
	local depth = fluid.GetDepth(position.x, position.y, position.z)
	return depth and depth > 0 and depth or nil
end

-- the prefab of a bait or fish: a root with the item's model, body, health, the fishing_fish or fishing_bait component
-- and any components of its own, and the nodes below it. options:
-- Name, Kind ("fish" or "bait"), Model, Models (one of them at random per item, in place of Model), HideModel, Mass,
-- BuoyancyDensity, AttachOffset, Nodes (child records), Components (more root components, the fish or bait one
-- included), Swims (false for things that do not swim to the bait but go on the hook as they are caught), and the info
-- fields Description, MaxSpawned, Scalable (false for things that always spawn at size 1), Catch, and for bait the shop's
-- Price and Level when they are not worked out from the catches it brings.
-- Catch is how the first fishing mod caught it, for its gameplay: Bait (the bait models that catch it, nil for any or
-- none), MinDepth and MaxDepth (meters from the surface to the ground below the hook), Level, Experience, Value, Yank (how hard the bobber dips),
-- Rareness (its weight in the catch roll, 1000 and up, rarer when higher), Sellable (false for catches that are cashed
-- in by using them) and CashIn ({min, max} money for using it)
function fishing.ItemPrefab(options)
	local kind = options.Kind
	local model = options.Model or options.Models[1]
	local components = {
		model = not options.HideModel and {ModelPath = model} or nil,
		fishing_item = {
			Models = options.Models,
			ShapeModel = model,
			Mass = options.Mass or (kind == "fish" and 5 or 1),
			BuoyancyDensity = options.BuoyancyDensity or fishing.WaterDensity,
			AttachOffset = options.AttachOffset,
		},
		-- a fish dies from any hit, bait is eaten away and gone
		health = kind == "fish" and
			{Health = 1, MaxHealth = 1} or
			{Health = 100, MaxHealth = 100, RemoveOnDeath = true},
	}
	components["fishing_" .. kind] = {}

	for name, values in pairs(options.Components or {}) do
		components[name] = table.copy(values)
	end

	if kind == "fish" then components.fishing_fish.Swims = options.Swims ~= false end

	local entities = {{guid = "root", components = components}}

	for _, record in ipairs(options.Nodes or {}) do
		entities[#entities + 1] = record
	end

	return {
		info = {
			Kind = kind,
			Label = options.Name:gsub("_", " "),
			Description = options.Description or "no description ...",
			Swims = kind == "fish" and options.Swims ~= false,
			Models = options.Models or {model},
			Price = options.Price,
			Level = options.Level,
			MaxSpawned = options.MaxSpawned or 30,
			Scalable = options.Scalable ~= false,
			Catch = options.Catch,
			Category = "fishing",
			Spawnable = true,
		},
		inputs = {
			{
				Name = "Size",
				Type = "number",
				Default = 1,
				Min = 0,
				Targets = {{Node = "root", Component = "fishing_item", Property = "Size"}},
			},
		},
		entities = entities,
	}
end

function fishing.RegisterItem(options)
	local name = "fishing_" .. options.Name
	prefab.Register(name, fishing.ItemPrefab(options)).builtin = true
	return name
end

-- the bait and fish prefabs of a kind
function fishing.GetClasses(kind)
	return prefab.Find{Category = "fishing", Kind = kind}
end

function fishing.GetInfo(class)
	local definition = prefab.definitions[class]
	return definition and definition.info.Kind and definition.info or nil
end

-- a bait or fish of the prefab class, sized options.Size, else at random by options.Rareness when it is scalable
function fishing.Create(class, position, options)
	assert(network.HasAuthority(), "fishing entities are created by the authority")
	options = options or {}
	local size = options.Size or
		(
			fishing.GetInfo(class).Scalable and
			fishing.GetRandomSize(options.Rareness) or
			1
		)
	local entity = Entity.New{
		Name = class,
		transform = {Position = position, Rotation = options.Rotation or Quat(0, 0, 0, 1)},
		prefab = {Inputs = {Size = size}, Path = class},
		network = SERVER and {} or nil,
	}

	if options.Owner then entity:SetOwnedBy(options.Owner) end

	return entity
end

function fishing.GetPlayers()
	local PlayerController = import("lua/components/player_controller.lua")
	local out = {}

	for _, controller in ipairs(PlayerController.Instances or {}) do
		out[#out + 1] = controller.Owner
	end

	return out
end

function fishing.GetRod(player)
	local holder = player.weapon_holder
	local weapon = holder and holder:GetWeapon("right")
	return weapon and weapon.fishing_rod or nil
end

function fishing.GetRods()
	local FishingRod = import("lua/components/fishing_rod.lua")
	local out = {}

	for _, rod in ipairs(FishingRod.Instances or {}) do
		if rod:IsFishing() then out[#out + 1] = rod end
	end

	return out
end

function fishing.IsSomeoneFishing()
	return fishing.GetRods()[1] ~= nil
end

-- true when a player or a cast hook is near: entities there are not cleaned up or spawned in
function fishing.IsWatched(position, radius)
	radius = radius or 30

	for _, player in ipairs(fishing.GetPlayers()) do
		if player.transform:GetPosition():Distance(position) < radius then
			return true
		end
	end

	for _, rod in ipairs(fishing.GetRods()) do
		local hook = rod:GetHook()

		if hook and hook:GetPosition():Distance(position) < fishing.Units(500) then
			return true
		end
	end

	return false
end

do
	-- the authority calls fishing.Event(name, ...) and every side gets the Fishing<name> event
	fishing.Event = new_event("fishing_event", function(name, ...)
		event.Call("Fishing" .. name, ...)
	end)
end

do -- stats and inventory: kept by the authority per player, stored through a replaceable backend
	local cache = {}

	local function get_key(player)
		local client = players.GetClient(player)
		return client and client:GetUniqueID() or "local"
	end

	fishing.Storage = {
		Load = function(key)
			local str = vfs.Read("data/fishing/" .. key .. ".lua")
			return str and luadata.Decode(str) or nil
		end,
		Save = function(key, stats)
			vfs.Write("data/fishing/" .. key .. ".lua", luadata.Encode(stats, true))
		end,
	}

	function fishing.SetStorage(storage)
		fishing.Storage = storage
		cache = {}
	end

	function fishing.GetStats(player)
		local key = get_key(player)
		local stats = cache[key]

		if not stats then
			stats = table.merge(table.copy(fishing.DefaultStats), fishing.Storage.Load(key) or {})
			cache[key] = stats
		end

		return stats
	end

	function fishing.SetStat(player, key, value)
		local stats = fishing.GetStats(player)
		stats[key] = value
		fishing.Storage.Save(get_key(player), stats)
		local rod = fishing.GetRod(player)

		if rod then rod:SetStats(table.copy(stats)) end

		fishing.SendStats(player)
	end

	-- a player's own stats reach their client, for what shows them away from the rod (the merchant's upgrades)
	local received

	if CLIENT and not SERVER then
		message.AddListener("fishing_stats", function(stats)
			received = stats
			event.Call("FishingStatsChanged")
		end)
	end

	function fishing.SendStats(player)
		local client = players.GetClient(player)

		if SERVER and network.IsStarted() and client and not players.IsLocal(player) then
			message.Send("fishing_stats", client, fishing.GetStats(player))
		elseif players.IsLocal(player) then
			event.Call("FishingStatsChanged")
		end
	end

	function fishing.GetLocalStats()
		if network.HasAuthority() then return fishing.GetStats(players.GetLocal()) end

		return received or fishing.DefaultStats
	end

	function fishing.GetInventory(player)
		return fishing.GetStats(player).inventory
	end

	function fishing.GetInventorySorted(inventory)
		local out = {}

		for class, count in pairs(inventory) do
			out[#out + 1] = {class = class, count = count}
		end

		table.sort(out, function(a, b)
			return a.class < b.class
		end)

		return out
	end

	function fishing.SetItemCount(player, class, count)
		local inventory = table.copy(fishing.GetInventory(player))
		inventory[class] = count > 0 and count or nil
		fishing.SetStat(player, "inventory", inventory)
	end

	function fishing.AddItem(player, class)
		fishing.SetItemCount(player, class, (fishing.GetInventory(player)[class] or 0) + 1)
	end

	-- the original's curve: level L takes 100 * L^1.4 experience
	function fishing.GetLevel(experience)
		return math.floor((experience / 100) ^ (1 / 1.4))
	end

	function fishing.GetLevelExperience(level)
		return 100 * level ^ 1.4
	end

	function fishing.AddExperience(player, amount)
		local stats = fishing.GetStats(player)
		local level = fishing.GetLevel(stats.experience)
		fishing.SetStat(player, "experience", stats.experience + amount)
		local new_level = fishing.GetLevel(stats.experience)

		if new_level > level then fishing.Event("LevelUp", player, new_level) end
	end

	function fishing.AddMoney(player, amount)
		fishing.SetStat(player, "money", fishing.GetStats(player).money + amount)
	end

	-- a fish that bites a player's hook is theirs: it counts as a catch and gives its experience once
	function fishing.RewardCatch(player, item)
		if item.Catcher ~= "" then return end

		item:SetCatcher(player:GetGUID())
		local catch = fishing.GetInfo(item:GetClass()).Catch
		fishing.SetStat(player, "catches", fishing.GetStats(player).catches + 1)

		if catch and catch.Experience then
			fishing.AddExperience(player, catch.Experience)
		end
	end

	local function cook(item, value)
		if item.Cooked <= 0 then return value end

		return math.max(math.floor(value * fishing.GetCookedMultiplier(item.Cooked)), 1)
	end

	-- what the merchant pays: a cash in rolls its range, anything else is its value by size as the original paid
	function fishing.GetValue(item)
		local catch = fishing.GetInfo(item:GetClass()).Catch

		if not catch then return 0 end

		if catch.CashIn then
			return cook(item, math.random(catch.CashIn[1], catch.CashIn[2]))
		end

		return cook(item, math.floor((catch.Value or 0) * item.Size * 1.5))
	end

	-- the least and most GetValue can pay for it, the same for a catch that does not roll
	function fishing.GetValueRange(item)
		local catch = fishing.GetInfo(item:GetClass()).Catch

		if not catch then return 0, 0 end

		if catch.CashIn then
			return cook(item, catch.CashIn[1]), cook(item, catch.CashIn[2])
		end

		local value = fishing.GetValue(item)
		return value, value
	end

	function fishing.RemoveItem(player, class)
		local count = fishing.GetInventory(player)[class] or 0

		if count <= 0 then return false end

		fishing.SetItemCount(player, class, count - 1)
		return true
	end
end

return fishing
