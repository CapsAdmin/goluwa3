local event = import("goluwa/event.lua")
local message = import("goluwa/network/message.lua")
local network = import("goluwa/network/network.lua")
local players = import("goluwa/network/players.lua")
local vfs = import("goluwa/vfs.lua")
local luadata = import("goluwa/codecs/luadata.lua")
-- what a player has and has done that outlives the session, as keys and values: the authority keeps and saves them
-- per player and sends a player's own to their client, which can read them for the local player only. Every change
-- fires PlayerStatChanged(player, key, value) on the authority and on the player's client. Addons name their keys
-- under their own prefix, like "fishing.money"
local player_stats = {}
local cache = {}
local received = {}
player_stats.Storage = {
	Load = function(id)
		local str = vfs.Read("data/players/" .. id .. ".lua")
		return str and luadata.Decode(str) or nil
	end,
	Save = function(id, values)
		vfs.Write("data/players/" .. id .. ".lua", luadata.Encode(values, true))
	end,
}

-- tests keep stats in memory
function player_stats.SetStorage(storage)
	player_stats.Storage = storage
	cache = {}
end

local function get_id(client)
	return client and client:GetUniqueID() or "local"
end

-- the name a player's saved files go by: their client's unique id, "local" for the player of a game with no server
function player_stats.GetID(player)
	return get_id(players.GetClient(player))
end

local function load(id)
	local values = cache[id]

	if not values then
		values = player_stats.Storage.Load(id) or {}
		cache[id] = values
	end

	return values
end

-- every value the player has; read only
function player_stats.GetAll(player)
	if network.HasAuthority() then return load(get_id(players.GetClient(player))) end

	return players.IsLocal(player) and received or {}
end

function player_stats.Get(player, key, default)
	local value = player_stats.GetAll(player)[key]

	if value == nil then return default end

	return value
end

-- on the authority
function player_stats.Set(player, key, value)
	local client = players.GetClient(player)
	local id = get_id(client)
	local values = load(id)
	values[key] = value
	player_stats.Storage.Save(id, values)

	if SERVER and network.IsStarted() and client and not players.IsLocal(player) then
		message.Send("player_stat", client, key, value)
	end

	event.Call("PlayerStatChanged", player, key, value)
end

function player_stats.Add(player, key, amount)
	player_stats.Set(player, key, player_stats.Get(player, key, 0) + amount)
end

-- what menus show of a player's stats: Key, Label, Category to group under, Default and Format(value) for the text
local displays = {}

function player_stats.RegisterDisplay(display)
	for i, other in ipairs(displays) do
		if other.Key == display.Key then
			displays[i] = display
			return
		end
	end

	displays[#displays + 1] = display
end

-- {category, {{label, text}, ...}} in the order they were registered
function player_stats.GetDisplayed(player)
	local groups, by_category = {}, {}

	for _, display in ipairs(displays) do
		local group = by_category[display.Category]

		if not group then
			group = {display.Category, {}}
			by_category[display.Category] = group
			groups[#groups + 1] = group
		end

		local value = player_stats.Get(player, display.Key, display.Default)
		local rows = group[2]
		rows[#rows + 1] = {display.Label, display.Format and display.Format(value) or tostring(value)}
	end

	return groups
end

if SERVER then
	event.AddListener("ClientWorldReady", "player_stats", function(client)
		if not client:IsBot() then
			message.Send("player_stats", client, load(get_id(client)))
		end
	end)
end

if CLIENT and not SERVER then
	message.AddListener("player_stats", function(values)
		received = values
		event.Call("PlayerStatChanged", players.GetLocal())
	end)

	message.AddListener("player_stat", function(key, value)
		received[key] = value
		event.Call("PlayerStatChanged", players.GetLocal(), key, value)
	end)
end

return player_stats
