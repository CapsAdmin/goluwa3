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
local usercmd = import("goluwa/network/usercmd.lua")
local pac_outfit = import("lua/source_loader/pac_outfit.lua")
local fishing = {}
fishing.Definitions = fishing.Definitions or {}
fishing.Classes = fishing.Classes or {bait = {}, fish = {}}
fishing.Outfits = fishing.Outfits or {}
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

do -- the shared defaults every bait and fish starts from
	local BASE = {
		Type = "base",
		Model = "models/dav0r/hoverball.mdl",
		Mass = 5,
		Health = 100,
		Rareness = 0,
		MaxSpawned = 30,
		AttachOffset = Vec3(),
		AttachRotation = Quat(0, 0, 0, 1),
		BuoyancyDensity = fishing.WaterDensity,
		Description = "no description ...",
	}

	function BASE:GetSpawnSize(rareness)
		return fishing.GetRandomSize(rareness)
	end

	function BASE:GetBodyConfig(component)
		return {
			ShapeModelPath = self.Model,
			MotionType = "dynamic",
			Mass = self.Mass * component.Size,
			AutomaticMass = false,
			BuoyancyDensity = self.BuoyancyDensity,
			Friction = 0.6,
			Restitution = 0.1,
			CollisionGroup = usercmd.HELD_COLLISION_GROUP,
			-- like debris: no players and no other fishing entities
			CollisionMask = bit.bnot(usercmd.HELD_COLLISION_GROUP),
		}
	end

	fishing.Base = BASE
end

function fishing.Register(definition)
	local class = definition.ClassName
	local kind = definition.Type
	local base = definition.Base or "base_" .. kind
	definition.Name = definition.Name or class:gsub("_", " ")
	local parent = class == base and
		fishing.Base or
		assert(fishing.Definitions[base], "unknown base " .. base)
	setmetatable(definition, {__index = parent})
	fishing.Definitions[class] = definition
	local classes = fishing.Classes[kind]

	if not class:starts_with("base") and not table.has_value(classes, class) then
		list.insert(classes, class)
		table.sort(classes)
	end

	return definition
end

function fishing.Get(class)
	return fishing.Definitions[class]
end

function fishing.GetClasses(kind)
	return fishing.Classes[kind]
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

function fishing.Create(class, position, options)
	assert(network.HasAuthority(), "fishing entities are created by the authority")
	local definition = assert(fishing.Get(class), "unknown fishing class " .. tostring(class))
	options = options or {}
	local size = options.Size or definition:GetSpawnSize(options.Rareness)
	local entity = Entity.New{
		Name = "fishing_" .. class,
		transform = {
			Position = position,
			Rotation = options.Rotation or Quat(0, 0, 0, 1),
			Scale = Vec3(size, size, size),
		},
		network = SERVER and {} or nil,
		health = {
			Health = definition.Health,
			MaxHealth = definition.Health,
			RemoveOnDeath = definition.Type == "bait",
		},
		fishing_entity = {Class = class, Size = size},
	}

	if options.Owner then entity:SetOwnedBy(options.Owner) end

	return entity
end

function fishing.GetEntities(kind)
	local out = {}
	local FishingEntity = import("lua/components/fishing_entity.lua")

	for _, component in ipairs(FishingEntity.Instances or {}) do
		if not kind or component:GetType() == kind then out[#out + 1] = component end
	end

	return out
end

function fishing.CountClass(class)
	local count = 0
	local FishingEntity = import("lua/components/fishing_entity.lua")

	for _, component in ipairs(FishingEntity.Instances or {}) do
		if component.Class == class then count = count + 1 end
	end

	return count
end

function fishing.FindInRadius(position, radius, kind)
	local out = {}
	local FishingEntity = import("lua/components/fishing_entity.lua")

	for _, component in ipairs(FishingEntity.Instances or {}) do
		if
			(
				not kind or
				component:GetType() == kind
			)
			and
			component:GetPosition():Distance(position) < radius
		then
			out[#out + 1] = component
		end
	end

	return out
end

function fishing.RemoveAll(kind)
	for _, component in ipairs(fishing.GetEntities(kind)) do
		component.Owner:Remove()
	end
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

do -- outfits: pac3 part trees from the original addon, turned into prefabs
	function fishing.LoadOutfit(name)
		return pac_outfit.Load("lua/fishing/outfits/" .. name .. ".lua")
	end

	function fishing.GetOutfitRecords(name, options)
		local records, info = pac_outfit.ToRecords(fishing.LoadOutfit(name), options)
		fishing.Outfits[name] = info
		return records, info
	end

	-- returns the prefab name and the part name to node guid lookups
	function fishing.RegisterOutfit(name)
		local records, info = fishing.GetOutfitRecords(name, {Parent = "root"})
		local entities = {{guid = "root", components = {transform = {}}}}

		for _, record in ipairs(records) do
			entities[#entities + 1] = record
		end

		local path = "fishing_outfit_" .. name
		prefab.Register(path, {inputs = {}, entities = entities}).builtin = true
		info.Path = path
		return info
	end
end

return fishing
