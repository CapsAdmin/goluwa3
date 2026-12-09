local loaders = import("goluwa/loaders.lua")
local steam = import("goluwa/steam/steam.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_scene = import("lua/ut2004_loader/scene.lua")
local thumbnail = import("lua/ut2004_loader/thumbnail.lua")
local ut2004_loader = {
	Find = function(name)
		local map = game.FindMap(name)

		if map then return map.name end

		return nil, "could not find ut2004 map " .. name
	end,
	Load = function(name)
		return ut_scene.Load(assert(game.FindMap(name)), {})
	end,
	GetGames = function()
		if not game.GetRoot() then return {} end

		return {
			{
				id = game.APPID,
				name = "Unreal Tournament 2004",
				image = steam.GetGameImage(game.APPID, "header"),
				mounted = true,
				mountable = false,
			},
		}
	end,
	GetMaps = function()
		local maps = {}

		for _, map in ipairs(game.GetMaps()) do
			local category, game_type = game.GetMapCategory(map)
			maps[#maps + 1] = {
				name = map.name,
				path = map.path,
				game = game.APPID,
				category = category,
				game_type = game_type,
			}
		end

		return maps
	end,
	GetMapThumbnail = function(map)
		if map.group then
			return map.game_type and
				map.game_type.Screenshot and
				thumbnail.GetCategory(map.game_type)
		end

		return thumbnail.Get(map)
	end,
}
loaders.Register("ut2004", ut2004_loader)
return ut2004_loader
