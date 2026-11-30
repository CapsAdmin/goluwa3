local desktop = import("goluwa/render2d/ui/desktop.lua")
local commands = import("goluwa/cli/commands.lua")
desktop.RegisterProgram{
	Name = "Foliage",
	Icon = "tree",
	Create = function()
		return import("lua/procedural/editor.lua")(import("lua/foliage/foliage.lua"), "banana")
	end,
}

commands.Add("foliage_editor=string|nil", function(generator)
	import("lua/procedural/editor.lua")(import("lua/foliage/foliage.lua"), generator or "banana")
end)
