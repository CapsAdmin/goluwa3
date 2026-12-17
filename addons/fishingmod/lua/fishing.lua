local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local new_event = import("goluwa/network/replicated_event.lua")
local players = import("goluwa/network/players.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
local fluid = import("goluwa/physics/fluid.lua")
local units = import("goluwa/static_world/units.lua")
local vfs = import("goluwa/vfs.lua")
local luadata = import("goluwa/codecs/luadata.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local pac_outfit = import("lua/source_loader/pac_outfit.lua")
local fishing = {}
fishing.Gravity = Vec3(0, -9.81, 0)
fishing.WaterDensity = 1000
fishing.DefaultStats = {
	rod_length = 1,
	rod_width = 1,
	string_length = 95,
	line_strength = 250,
	inventory = {},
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
-- and any components of its own, and the nodes of its pac3 outfit. options:
-- Name, Kind ("fish" or "bait"), Model, HideModel, Mass, BuoyancyDensity, AttachOffset, Nodes (child records), Outfit,
-- Components (more root components, the fish or bait one included), and the info fields Description, Rareness
-- (the chance a spawn of it is skipped) and MaxSpawned
function fishing.ItemPrefab(options)
	local kind = options.Kind
	local components = {
		model = not options.HideModel and {ModelPath = options.Model} or nil,
		fishing_item = {
			ShapeModel = options.Model,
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
		components[name] = values
	end

	local entities = {{guid = "root", components = components}}

	for _, record in ipairs(options.Nodes or {}) do
		entities[#entities + 1] = record
	end

	if options.Outfit then
		local records, info = pac_outfit.ToRecords(fishing.LoadOutfit(options.Outfit), {Parent = "root", Prefix = ""})

		if info.HideOwner then components.model = nil end

		for _, record in ipairs(records) do
			entities[#entities + 1] = record
		end
	end

	return {
		info = {
			Kind = kind,
			Label = options.Name:gsub("_", " "),
			Description = options.Description or "no description ...",
			Rareness = options.Rareness or 0,
			MaxSpawned = options.MaxSpawned or 30,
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

-- a bait or fish of the prefab class, sized options.Size or at random by options.Rareness
function fishing.Create(class, position, options)
	assert(network.HasAuthority(), "fishing entities are created by the authority")
	options = options or {}
	local entity = Entity.New{
		Name = class,
		transform = {Position = position, Rotation = options.Rotation or Quat(0, 0, 0, 1)},
		prefab = {Inputs = {Size = options.Size or fishing.GetRandomSize(options.Rareness)}, Path = class},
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

	function fishing.RemoveItem(player, class)
		local count = fishing.GetInventory(player)[class] or 0

		if count <= 0 then return false end

		fishing.SetItemCount(player, class, count - 1)
		return true
	end
end

-- pac3 part trees from the original addon, as scene records for prefabs
function fishing.LoadOutfit(name)
	return pac_outfit.Load("lua/fishing/outfits/" .. name .. ".lua")
end

return fishing
