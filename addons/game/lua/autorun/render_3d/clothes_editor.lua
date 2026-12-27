local desktop = import("goluwa/render2d/ui/desktop.lua")
local commands = import("goluwa/cli/commands.lua")
-- the generators have to be there for the models they make
import("lua/body/body.lua")
desktop.RegisterProgram{
	Name = "Clothes",
	Icon = "cube",
	Create = function()
		return import("lua/body/open_editor.lua")()
	end,
}

commands.Add("clothes_editor=string|nil", function(outfit)
	import("lua/body/open_editor.lua")(outfit)
end)
