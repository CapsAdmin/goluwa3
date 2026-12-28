local objects = import("goluwa/objects/objects.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local react = RENDER_3D and import("goluwa/render2d/ui/react.lua")
-- the screen of the studio's control panel: the presets, and the inputs of every piece on the set
local META = objects.CreateTemplate("studio_panel")
local SCREEN_WIDTH = 0.8

function META:Initialize()
	if not RENDER_3D then return end

	local prefab = import("goluwa/entities/prefab.lua")

	prefab.WhenBuilt(function()
		if not self:IsValid() then return end

		local panel = import("lua/studio/panel.lua")
		self.screen = Entity.New{
			Name = "screen",
			Parent = self.Owner.prefab:GetNode("case"),
			Transient = true,
			transform = {Position = Vec3(0, 0, 0.021)},
			ui_surface = {
				Width = panel.Width,
				Height = panel.Height,
				PixelSize = SCREEN_WIDTH / panel.Width,
				Resolution = 2,
				Brightness = 60,
				Interaction = "engage",
			},
		}
		self.ui = react.Mount(panel.View{}, self.screen.ui_surface:GetRoot())
	end)
end

function META:OnRemove()
	if self.ui then self.ui:Unmount() end
end

return META:Register()
