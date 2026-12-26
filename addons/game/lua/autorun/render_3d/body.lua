local desktop = import("goluwa/render2d/ui/desktop.lua")
local commands = import("goluwa/cli/commands.lua")
local body = import("lua/body/body.lua")
desktop.RegisterProgram{
	Name = "Body",
	Icon = "cube",
	Create = function()
		return import("lua/procedural/editor.lua")(body, "tweed_suit")
	end,
}

commands.Add("body_editor=string|nil", function(generator)
	import("lua/procedural/editor.lua")(body, generator or "tweed_suit")
end)
