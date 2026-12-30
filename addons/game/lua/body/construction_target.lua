-- for drag_tool.lua: the numbers of what is selected in the construction of a garment (garment_construction.lua) as lines and arrows on the
-- character, which can be dragged. A click on the clothes selects what they are made of there, and a right click on an arrow puts its number back
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local guides = import("lua/body/construction_guides.lua")
local construction_tree = import("lua/body/construction_tree.lua")
local face_places = import("lua/face_places.lua")
local drag_tool = import("lua/drag_tool.lua")
local clothes_warp = import("lua/body/clothes_warp.lua")
local garment_target = import("lua/body/garment_target.lua")
local construction_target = {}
local NAME, REACH = "construction", 100
local Target = setmetatable({Name = NAME}, {__index = garment_target.Target})
Target.__index = Target
-- the camera as guides.lua takes it, on the whole screen
local screen_camera = {}

function screen_camera:GetViewport()
	local width, height = render2d.GetSize()
	return {w = width, h = height}
end

function screen_camera:WorldPositionToScreen(position, width, height)
	return render3d.GetMainCamera():WorldPositionToScreenUnjittered(position, width, height, true)
end

function screen_camera:GetPosition()
	return render3d.GetMainCamera():GetPosition()
end

function screen_camera:GetFOV()
	return render3d.GetMainCamera():GetFOV()
end

-- state is what the window shows: {construction, node, items, select(key), get_editor()}
function construction_target.New(component, state)
	local self = setmetatable({component = component, state = state, mouse = Vec2(-1, -1)}, Target)
	local outline = state.construction.outline
	self.guides = guides.New{
		view = {
			GetCamera = function()
				return screen_camera
			end,
		},
		outline = {
			GetGuides = function(_, node)
				return state.construction:GetGuides(node, screen_camera:GetPosition())
			end,
			GetNumber = function(_, key)
				return outline:GetNumber(key)
			end,
			SetNumber = function(_, key, value)
				return outline:SetNumber(key, value)
			end,
		},
		IsOver = function()
			local below = MouseInput.GetHoveredObject()
			return drag_tool.held or
				not (
					below and
					below:IsValid() and
					not desktop.IsBackdrop(below)
				)
		end,
	}
	-- what guides.lua takes for the panel with the picture
	self.panel = {
		transform = {
			GetSize = function()
				return Vec2(render2d.GetSize())
			end,
			GlobalToLocal = function(_, position)
				return position
			end,
		},
		GetPointer = function()
			return {
				GetPosition = function()
					return self.mouse
				end,
			}
		end,
	}
	return self
end

local function to_screen(ray)
	local width, height = render2d.GetSize()
	local spot = screen_camera:WorldPositionToScreen(ray.origin + ray.direction, width, height)
	return Vec2(spot.x, spot.y)
end

-- the row for what is under the mouse, and where that is
function Target:Find(ray)
	local dressed = self.component

	for _, hit in ipairs(raycast.Cast(ray.origin, ray.direction, REACH, face_places.IsPartOf, dressed.Owner)) do
		local model = hit.corners and dressed:GetClothesModel(hit.poly.SkinRig)

		if model and model:IsSeen(hit) then
			local slot, _, _, _, _, part, piece = model:FindHit(hit)

			-- the skin or the head, and nothing that is behind it
			if not slot then return end

			return self.state.construction:Find(slot, piece, clothes_warp.PartNames[part]),
			hit.position
		end
	end
end

function Target:Hover(ray, last)
	self.mouse = to_screen(ray)

	-- the arrow says what it is
	if self.guides.hovered then
		return last and
			last.is_arrow and
			last or
			{at = self:GetHandlePosition(self.guides.hovered), is_arrow = true}
	end

	local key, at = self:Find(ray)
	local node = key and construction_tree.Find(self.state.items, key)

	if not node then return end

	return {at = at, text = node.Text}
end

function Target:GetHandlePosition(wanted)
	for _, handle in ipairs(self.state.construction:GetGuides(self.state.node, screen_camera:GetPosition()).handles) do
		if handle.key == wanted.key then return Vec3(unpack(handle.at)) end
	end

	return Vec3(0, 0, 0)
end

local Arrow, Click = {}, {}
Arrow.__index, Click.__index = Arrow, Click

function Target:Press(ray)
	self.mouse = to_screen(ray)
	local handle = self.guides.hovered

	if handle and self.guides:Press(self.mouse) then
		self.component:SetHeld(true)
		return setmetatable(
			{
				target = self,
				at = self:GetHandlePosition(handle),
				text = self.state.construction.outline:GetNumber(handle.key).Text,
			},
			Arrow
		)
	end

	local key, at = self:Find(ray)

	if not key then return end

	self.state.select(key)
	return setmetatable({target = self, at = at}, Click)
end

function Arrow:IsValid()
	return self.target:IsValid()
end

function Arrow:Move(_, ray)
	-- the arrow goes along with what it changes instead
	self.goal = nil
	self.target.mouse = to_screen(ray)
	self.target.guides:Move(self.target.mouse)
end

function Arrow:Release()
	self.target.guides:Release()

	if self.target.component:IsValid() then
		self.target.component:SetHeld(false)
	end
end

function Arrow:GetName()
	return self.text:lower()
end

function Arrow:GetTexts()
	return {}
end

function Click:IsValid()
	return self.target:IsValid()
end

function Click:Move()
	self.goal = nil
end

function Click:Release() end

function Click:GetName()
	return "select"
end

function Click:GetTexts()
	return {}
end

function Target:ResetAt()
	local handle = self.guides.hovered
	local outline = self.state.construction.outline
	local before = handle and outline:GetDefault(handle.key)

	if not before then return end

	-- which is a step of the undo already
	outline:SetNumber(handle.key, before)
	self.state.refresh()
end

function Target:Draw()
	local state = self.state

	if not state.node or system.GetWindow():GetMouseTrapped() then return end

	self.guides.state.node = state.node
	self.guides.state.settings_editor = state.get_editor()
	self.guides:Draw(self.panel)
end

event.AddListener("Draw2D", "construction_target", function()
	if not drag_tool.IsActive(nil, NAME) then return end

	local target = drag_tool.GetTarget()

	if target:IsValid() then target:Draw() end
end)

return construction_target
