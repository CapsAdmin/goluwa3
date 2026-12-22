local system = import("goluwa/system.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
-- the editor opened on the 2D world, to look at what is on screen and what it is made of
desktop.RegisterProgram{
	Name = "UI inspector",
	Icon = "layers",
	Positioned = true,
	Interactive = true,
	-- the desktop is among what is looked at
	KeepDesktop = true,
	Create = function()
		system.GetWindow():SetMouseTrapped(true)
		Panel.World:RemoveKeyed("EditorMenuBarContextMenu")
		return import("lua/editor.lua"){
			Key = "UIInspectorWindow",
			RequestMouse = true,
			Document = {Kind = "ui", Title = "UI INSPECTOR"},
			OnClose = function(self)
				Panel.World:RemoveKeyed("EditorMenuBarContextMenu")
				self:Remove()
			end,
		}
	end,
	OnEscape = function(window)
		window:Deselect()
		return true
	end,
}
