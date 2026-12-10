local commands = import("goluwa/cli/commands.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local definition = import("lua/desktop_pet/definition.lua")
local Pet = import("lua/desktop_pet/pet.lua")

commands.Add("desktop_pet=number[1],string[random],number[1]", function(count, source, scale)
	for _ = 1, count do
		definition.Load(source, function(def)
			Pet{Parent = Panel.World, Definition = def, SpriteScale = scale}:Play()
		end)
	end
end)

commands.Add("desktop_pet_clear", function()
	for _, child in ipairs(list.copy(Panel.World:GetChildren())) do
		if child.Name == "desktop_pet" then child:Remove() end
	end
end)
