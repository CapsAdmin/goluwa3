local loaders = import("goluwa/loaders.lua")
local steam = import("goluwa/steam/steam.lua")
local startup = import("goluwa/startup.lua")
local scene = import("goluwa/entities/scene.lua")
local Entity = import("goluwa/entities/entity.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local game = import("lua/crysis_loader/game.lua")
local level = import("lua/crysis_loader/level.lua")
local cry_scene = import("lua/crysis_loader/scene.lua")
local crysis_loader = {}

function crysis_loader.Load(name, options)
	options = options or {}
	local level_dir = assert(game.ResolveLevelDirectory(name))
	local level_name = level_dir:match("/([^/]+)/$") or level_dir
	local level_path = level_dir:match("/Game/Levels/(.+)/$") or level_dir
	startup.Begin("cry level load")
	local data = level.Load(level_dir)
	startup.End("cry level load")
	startup.Begin("cry scene translate")
	local scene_data = cry_scene.Translate(data, level_name, level_path, options)
	startup.End("cry scene translate")
	scene.Clear()
	startup.Begin("cry scene spawn")
	model_loader.Preload(model_loader.GetScenePaths(scene_data))

	if options.sync then
		scene.Deserialize(scene_data, Entity.World)
	else
		scene.SpawnAsync(
			scene_data,
			Entity.World,
			nil,
			function(...)
				startup.End("cry scene spawn")

				if options.done then options.done(...) end
			end
		)
	end

	return data
end

loaders.Register(
	"cry",
	{
		Find = function(name)
			local key, rest = name:match("^(%a+):(.+)$")
			local prefix = key and key .. ":" or ""

			for _, candidate in ipairs{name, prefix .. "Multiplayer/" .. (rest or name)} do
				if game.ResolveLevelDirectory(candidate) then return candidate end
			end

			return nil, "could not find Crysis level " .. name
		end,
		Load = crysis_loader.Load,
		GetGames = function()
			local games = {}

			for i, info in ipairs(game.GetInstalledGames()) do
				games[i] = {
					id = info.appid,
					name = info.name,
					image = steam.GetGameImage(info.appid, "header"),
					mounted = game.IsMounted(info.appid),
					mountable = true,
				}
			end

			return games
		end,
		MountGame = game.MountContent,
		UnmountGame = game.UnmountContent,
		IsMounted = game.IsMounted,
		GetMaps = function()
			local maps = {}

			for _, info in ipairs(game.GetInstalledGames()) do
				for _, level in ipairs(game.ListLevels(info)) do
					maps[#maps + 1] = {
						name = info.appid == game.CRYSIS_APPID and level or info.key .. ":" .. level,
						game = info.appid,
						mounted = true,
					}
				end
			end

			return maps
		end,
		GetMapThumbnail = function(map)
			return game.GetLevelThumbnail(map.name)
		end,
	}
)
return crysis_loader
