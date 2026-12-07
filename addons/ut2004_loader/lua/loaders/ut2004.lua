local loaders = import("goluwa/loaders.lua")
local steam = import("goluwa/steam/steam.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_scene = import("lua/ut2004_loader/scene.lua")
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
			maps[#maps + 1] = {name = map.name, game = game.APPID}
		end

		return maps
	end,
}
loaders.Register("ut2004", ut2004_loader)
return ut2004_loader
