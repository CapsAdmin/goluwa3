local desktop = import("goluwa/render2d/ui/desktop.lua")
local commands = import("goluwa/cli/commands.lua")
desktop.RegisterProgram{
	Name = "Props",
	Icon = "cube",
	Create = function()
		return import("lua/procedural/editor.lua")(import("lua/props/props.lua"), "plastic_stool")
	end,
}

commands.Add("props_editor=string|nil", function(generator)
	import("lua/procedural/editor.lua")(import("lua/props/props.lua"), generator or "plastic_stool")
end)
