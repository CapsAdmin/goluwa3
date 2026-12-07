local loaders = import("goluwa/loaders.lua")
local fs = import("goluwa/filesystem/fs.lua")
local project = import("lua/unreal_loader/project.lua")
local unreal_scene = import("lua/unreal_loader/scene.lua")
local GAME_ID = "unreal"
local unreal_loader = {
	Find = function(name)
		local map = project.FindMap(name)

		if map then return map.id end

		return nil, "could not find unreal map " .. name
	end,
	Load = function(name)
		return unreal_scene.Load(assert(project.FindMap(name)), {})
	end,
	GetGames = function()
		return {
			{
				id = GAME_ID,
				name = "Unreal Engine projects",
				mounted = true,
				mountable = false,
			},
		}
	end,
	GetMaps = function()
		local maps = {}

		for _, map in ipairs(project.GetMaps()) do
			maps[#maps + 1] = {name = map.id, game = GAME_ID}
		end

		return maps
	end,
	GetMapThumbnail = function(map)
		local info = project.FindMap(map.name)

		if not info then return nil end

		for _, file in ipairs(fs.get_files(info.root) or {}) do
			if file:ends_with(".png") then return info.root .. file end
		end
	end,
}
loaders.Register("unreal", unreal_loader)
return unreal_loader
