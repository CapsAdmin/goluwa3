local desktop = import("goluwa/render2d/ui/desktop.lua")
local commands = import("goluwa/cli/commands.lua")
desktop.RegisterProgram{
	Name = "Foliage",
	Icon = "tree",
	Create = function()
		return import("lua/foliage/editor.lua")()
	end,
}

commands.Add("foliage_editor=string|nil", function(generator)
	import("lua/foliage/editor.lua")(generator)
end)
