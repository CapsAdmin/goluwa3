local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local event = import("goluwa/event.lua")
local use = import("goluwa/entities/use.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local test_render = import("test/test_render.lua")
local WIDTH, HEIGHT = 64, 32

local function create_surface(width, height)
	test_render.Init2D()
	local ent = Entity.New{Name = "ui_surface_test", Parent = Entity.World}
	ent:AddComponent("transform")
	ent.transform:SetPosition(Vec3(0, 1, 0))
	return ent:AddComponent(
		"ui_surface",
		{Width = width or WIDTH, Height = height or HEIGHT, PixelSize = 0.01}
	)
end

local function add_box(surface, position, size, components)
	local pnl = Panel.New{
		Parent = surface:GetRoot(),
		ComponentSet = components or {"transform", "visual", "mouse_input"},
	}
	pnl.transform:SetPosition(position)
	pnl.transform:SetSize(size)
	return pnl
end

local function aim(surface, x, y, held)
	local w, h = surface:GetWidth(), surface:GetHeight()
	local point = surface.Owner.transform:GetWorldMatrix():TransformVector(Vec3((x / w - 0.5) * w * 0.01, (0.5 - y / h) * h * 0.01, 0))
	use.Aim(
		NULL,
		point + Vec3(0, 0, 1),
		Vec3(0, 0, -1),
		{entity = surface.face, point = point},
		held
	)
	event.CallUpdate(1 / 60)
end

T.Test3D("a ui surface draws its root panel tree into the display texture upright", function(frames)
	local surface = create_surface()
	local box = add_box(surface, Vec2(0, 0), Vec2(WIDTH / 2, HEIGHT / 2), {"transform", "visual"})

	box:AddLocalListener("OnDraw", function()
		render2d.SetColor(1, 0, 0, 1)
		render2d.SetTexture(nil)
		render2d.DrawRect(0, 0, WIDTH / 2, HEIGHT / 2)
	end)

	frames()
	local img = surface:GetDisplayTexture():Download()
	local r, g, b = img:GetPixelFloat(4, HEIGHT - 4)
	T(r)["~"](1, 0.02)
	T(g + b)["~"](0, 0.02)
	r, g, b = img:GetPixelFloat(WIDTH - 4, 4)
	T(r + g + b)["~"](0, 0.02)
	surface.Owner:Remove()
end)

T.Test3D("holding use while aiming at a ui surface presses the panel under the aim and keeps the press past the edge", function(frames)
	local surface = create_surface()
	local button = add_box(surface, Vec2(8, 8), Vec2(16, 16))
	local events = {}

	button:AddLocalListener("OnMouseInput", function(_, key, press, local_pos)
		events[#events + 1] = {key = key, press = press, x = local_pos.x}
		return true
	end)

	frames()
	aim(surface, 16, 16, false)
	T(surface:GetPointer():GetHoveredObject() == button)["=="](true)
	T(button.mouse_input:GetHovered())["=="](true)
	aim(surface, 16, 16, true)
	T(#events)["=="](1)
	T(events[1].press)["=="](true)
	T(button.mouse_input:IsGlobalMouseButtonDown("button_1"))["=="](true)
	aim(surface, WIDTH + 20, 16, true)
	T(button.mouse_input:GetGlobalMousePosition().x)["~"](WIDTH + 20, 0.5)
	aim(surface, WIDTH + 20, 16, false)
	T(#events)["=="](2)
	T(events[2].press)["=="](false)
	T(button.mouse_input:IsGlobalMouseButtonDown("button_1"))["=="](false)
	aim(surface, 40, 24, true)
	T(#events)["=="](2)
	aim(surface, 40, 24, false)
	surface.Owner:Remove()
end)

T.Test3D("a use press on a ui surface is taken only where a panel is under it", function(frames)
	local surface = create_surface()
	add_box(surface, Vec2(0, 0), Vec2(16, 16))
	frames()
	local matrix = surface.Owner.transform:GetWorldMatrix()
	T(surface:OnUse(NULL, {point = matrix:TransformVector(Vec3(-0.28, 0.12, 0))}))["=="](true)
	T(surface:OnUse(NULL, {point = matrix:TransformVector(Vec3(0.2, -0.1, 0))}))["=="](nil)
	surface.Owner:Remove()
end)

T.Test3D("a stale aim leaves the ui surface and releases a held press", function(frames)
	local surface = create_surface()
	local button = add_box(surface, Vec2(0, 0), Vec2(WIDTH, HEIGHT))
	local released = false

	button:AddLocalListener("OnMouseInput", function(_, key, press)
		if not press then released = true end

		return true
	end)

	frames()
	aim(surface, 10, 10, false)
	aim(surface, 10, 10, true)
	frames()
	frames()
	event.CallUpdate(1 / 60)
	T(released)["=="](true)
	T(surface:GetPointer():IsInside())["=="](false)
	T(button.mouse_input:GetHovered())["=="](false)
	surface.Owner:Remove()
end)

T.Test3D("a dropdown on a ui surface opens its menu on that surface and selects with use", function(frames)
	local Dropdown = import("goluwa/render2d/ui/widgets/dropdown.lua")
	local surface = create_surface(256, 256)
	local selected
	local dropdown = Dropdown{
		Parent = surface:GetRoot(),
		Options = {"one", "two", "three"},
		Text = "pick",
		OnSelect = function(value)
			selected = value
		end,
	}
	frames()
	event.CallUpdate(1 / 60)

	local function click(pnl)
		local x1, y1, x2, y2 = pnl.transform:GetWorldBounds()
		local x, y = (x1 + x2) / 2, (y1 + y2) / 2
		aim(surface, x, y, false)
		aim(surface, x, y, true)
		aim(surface, x, y, false)
	end

	local function find_menu()
		for _, child in ipairs(surface:GetRoot():GetChildren()) do
			if child.is_context_menu then return child end
		end
	end

	click(dropdown)
	local menu = find_menu()
	T(menu ~= nil)["=="](true)

	for _, child in ipairs(Panel.World:GetChildren()) do
		T(child.is_context_menu)["=="](nil)
	end

	event.CallUpdate(1 / 60)
	frames()
	local item

	for _, child in ipairs(menu:GetChildrenList()) do
		if child.OptionIndex == 2 then item = child end
	end

	click(item)
	T(selected)["=="]("two")
	surface.Owner:Remove()
end)

do
	local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
	local render3d = import("goluwa/render3d/render3d.lua")
	local View = import("goluwa/render3d/core/view.lua")
	local objects = import("goluwa/objects/objects.lua")
	local system = import("goluwa/system.lua")

	local function with_window_mouse(cb)
		local window = system.GetWindow()
		local old_get_mouse_position, old_get_size = window.GetMousePosition, window.GetSize
		local mouse = Vec2()
		window.GetMousePosition = function()
			return mouse
		end
		window.GetSize = function()
			return Vec2(800, 600)
		end
		local ok, err = xpcall(cb, debug.traceback, function(world_position)
			local screen = render3d.GetMainCamera():WorldPositionToScreen(world_position, 800, 600, true)
			mouse.x, mouse.y = screen.x, screen.y
		end)
		window.GetMousePosition, window.GetSize = old_get_mouse_position, old_get_size

		if not ok then error(err, 0) end
	end

	local function engage(surface, frames)
		aim(surface, surface:GetPixelWidth() / 2, surface:GetPixelHeight() / 2, false)
		aim(surface, surface:GetPixelWidth() / 2, surface:GetPixelHeight() / 2, true)
		aim(surface, surface:GetPixelWidth() / 2, surface:GetPixelHeight() / 2, false)
		event.CallUpdate(1)
		frames()
	end

	local function panel_center(surface, pnl)
		local x1, y1, x2, y2 = pnl.transform:GetWorldBounds()
		local px, py = (x1 + x2) / 2 / surface:GetPixelWidth(), (y1 + y2) / 2 / surface:GetPixelHeight()
		return surface.Owner.transform:GetWorldMatrix():TransformVector(
			Vec3((px - 0.5) * surface:GetWidth() * 0.01, (0.5 - py) * surface:GetHeight() * 0.01, 0)
		)
	end

	T.Test3D("using an engaging ui surface frames it and gives it the window's mouse and keyboard until escape", function(frames)
		local TextEdit = import("goluwa/render2d/ui/elements/text_edit.lua")
		local surface = create_surface(200, 100)
		surface:SetInteraction("engage")
		surface:SetResolution(2)
		local button = add_box(surface, Vec2(10, 10), Vec2(40, 30))
		local edit = TextEdit{Parent = surface:GetRoot()}
		edit.transform:SetPosition(Vec2(10, 60))
		local clicks = {}

		button:AddLocalListener("OnMouseInput", function(_, key, press)
			clicks[#clicks + 1] = key .. (press and " down" or " up")
			return true
		end)

		frames()
		event.CallUpdate(1 / 60)

		with_window_mouse(function(move_mouse)
			engage(surface, frames)
			T(surface:IsEngaged())["=="](true)
			T(MouseInput.GetCapturePointer() == surface:GetPointer())["=="](true)
			T(View.GetActive() ~= nil)["=="](true)
			local view_position = surface:GetFramingView()
			T((render3d.GetMainCamera():GetPosition() - view_position):GetLength())["<"](0.01)
			move_mouse(panel_center(surface, button))
			event.CallUpdate(1 / 60)
			T(surface:GetPointer():GetHoveredObject() == button)["=="](true)
			event.Call("MouseInput", "button_2", true)
			event.Call("MouseInput", "button_2", false)
			event.Call("MouseInput", "mwheel_up", true)
			T(table.concat(clicks, ","))["=="]("button_2 down,button_2 up,mwheel_up down")
			move_mouse(panel_center(surface, edit))
			event.CallUpdate(1 / 60)
			event.Call("MouseInput", "button_1", true)
			event.Call("MouseInput", "button_1", false)
			T(objects.GetFocusedObject():GetRoot() == surface:GetRoot())["=="](true)
			event.Call("CharInput", "h")
			event.Call("CharInput", "i")
			event.Call("KeyInput", "e", true)
			event.Call("KeyInput", "e", false)
			T(surface:IsEngaged())["=="](true)
			T(edit:GetText())["=="]("hi")
			objects.SetFocusedObject(NULL)
			event.Call("KeyInput", "escape", true)
			event.Call("KeyInput", "escape", false)
			T(surface:IsEngaged())["=="](false)
			T(MouseInput.GetCapturePointer())["=="](nil)
			T(View.GetActive())["=="](nil)
		end)

		surface.Owner:Remove()
	end)

	T.Test3D("pressing outside an engaged ui surface or releasing the use key leaves it", function(frames)
		local surface = create_surface(200, 100)
		surface:SetInteraction("engage")
		frames()

		with_window_mouse(function(move_mouse)
			engage(surface, frames)
			move_mouse(surface.Owner.transform:GetWorldMatrix():TransformVector(Vec3(0, 0.6, 0)))
			event.CallUpdate(1 / 60)
			event.Call("MouseInput", "button_1", true)
			T(surface:IsEngaged())["=="](false)
			event.Call("MouseInput", "button_1", false)
			engage(surface, frames)
			-- the use key that engaged is still released later: only a press made while engaged leaves
			event.Call("KeyInput", "e", false)
			T(surface:IsEngaged())["=="](true)
			event.Call("KeyInput", "e", true)
			T(surface:IsEngaged())["=="](true)
			event.Call("KeyInput", "e", false)
			T(surface:IsEngaged())["=="](false)
		end)

		surface.Owner:Remove()
	end)

	T.Test3D("with the cursor free over a pass through panel the ui surface under it takes the mouse without engaging", function(frames)
		local surface = create_surface(200, 100)
		surface:SetInteraction("engage")
		local button = add_box(surface, Vec2(80, 30), Vec2(40, 40))
		local clicks = 0

		button:AddLocalListener("OnMouseInput", function(_, key, press)
			if key == "button_1" and press then clicks = clicks + 1 end

			return true
		end)

		local view = View.New{Position = Vec3(0, 1, 3), Rotation = QuatDeg3(0, 0, 0), Priority = 10}:Activate()
		local backdrop = Panel.New{Parent = Panel.World, ComponentSet = {"transform", "visual", "mouse_input"}}
		backdrop.transform:SetSize(Vec2(800, 600))
		backdrop.mouse_input:SetPassThrough(true)
		frames()
		event.CallUpdate(1 / 60)

		with_window_mouse(function(move_mouse)
			move_mouse(panel_center(surface, button))
			event.CallUpdate(1 / 60)
			event.CallUpdate(1 / 60)
			T(surface.GetUnderCursor() == surface)["=="](true)
			T(surface:GetPointer():GetHoveredObject() == button)["=="](true)
			event.Call("MouseInput", "button_1", true)
			event.Call("MouseInput", "button_1", false)
			T(clicks)["=="](1)
			T(surface:IsEngaged())["=="](false)
			T(View.GetActive() == view)["=="](true)
			move_mouse(Vec3(0, 3, 0))
			event.CallUpdate(1 / 60)
			event.CallUpdate(1 / 60)
			T(surface.GetUnderCursor())["=="](nil)
			T(MouseInput.GetCapturePointer())["=="](nil)
			move_mouse(panel_center(surface, button))
			event.CallUpdate(1 / 60)
			event.CallUpdate(1 / 60)
			T(surface.GetUnderCursor() == surface)["=="](true)
			backdrop:Remove()
			event.CallUpdate(1 / 60)
			event.CallUpdate(1 / 60)
			T(surface.GetUnderCursor())["=="](nil)
		end)

		view:Remove()
		surface.Owner:Remove()
	end)
end

T.Test3D("a ui surface with a Theme resolves and draws its panels in that theme", function(frames)
	local theme = import("goluwa/render2d/ui/theme.lua")
	local retro = theme.Get("retro")
	local active_padding = theme.active:GetPadding("L")
	T(retro:GetPadding("L"))["~="](active_padding)
	local surface = create_surface()
	local box = Panel.New{
		Parent = surface:GetRoot(),
		ComponentSet = {"transform", "visual", "layout"},
		layout = {Padding = "L"},
	}
	local drawn_in

	box:AddLocalListener("OnDraw", function()
		drawn_in = theme.active
	end)

	surface:SetTheme("retro")
	T(box.layout:GetPadding().x)["=="](retro:GetPadding("L"))
	local late = Panel.New{ComponentSet = {"transform", "visual", "layout"}, layout = {Padding = "L"}}
	late:SetParent(box)
	T(late.layout:GetPadding().x)["=="](retro:GetPadding("L"))
	frames()
	T(drawn_in == retro)["=="](true)
	T(theme.active == retro)["=="](false)
	surface:SetTheme("")
	T(box.layout:GetPadding().x)["=="](active_padding)
	T(late.layout:GetPadding().x)["=="](active_padding)
	surface.Owner:Remove()
end)
