local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Texture = import("goluwa/render/texture.lua")
local Material = import("goluwa/render3d/material/material.lua")
local shape_meshes = import("goluwa/render3d/model/shapes.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local system = import("goluwa/system.lua")
local input = import("goluwa/input.lua")
local View = import("goluwa/render3d/core/view.lua")
local Quat = import("goluwa/structs/quat.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local players = import("goluwa/network/players.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local META = objects.CreateTemplate("ui_surface")
META:StartStorable()
META:GetSet("Width", 512, {callback = "Invalidate"})
META:GetSet("Height", 256, {callback = "Invalidate"})
META:GetSet("PixelSize", 0.001, {callback = "Invalidate"})
META:GetSet("Resolution", 1, {callback = "Invalidate"})
META:GetSet("Brightness", 150, {callback = "OnBrightnessChanged"})
META:GetSet("Enabled", true)
META:GetSet("Interaction", "aim", {enums = {"aim", "engage"}})
-- a ui theme name for this surface's panels instead of the active one; empty follows the active theme
META:GetSet("Theme", "", {callback = "ApplyTheme"})
META:EndStorable()
local active = {}
local COPY_DECLARATIONS = [[
	struct UiSurfaceConstants {
		int source;
		int height;
		int source_srgb;
	};
[vk::push_constant] ConstantBuffer<UiSurfaceConstants> surface;
]]
local COPY_GLSL = [[
	float3 srgb_decode(float3 c) {
		return lerp(c / 12.92, pow((c + 0.055) / 1.055, float3(2.4)), step(0.04045, c));
	}

	float4 shade(float2 uv, float3 _cube_dir) {
		int2 pixel = int2(SHADE_PIXEL);
		float4 color = fetch_texel(TEXTURE(surface.source), int2(pixel.x, surface.height - 1 - pixel.y), 0);

		if (surface.source_srgb == 0) color.rgb = srgb_decode(clamp(color.rgb, 0.0, 1.0));

		return float4(color.rgb, 1.0);
	}
]]

function META:Invalidate()
	self.dirty = true
end

function META:OnBrightnessChanged()
	if self.material then
		self.material:SetEmissiveMultiplier(Color(1, 1, 1, self.Brightness / render3d.EMISSIVE_REFERENCE_LUMINANCE))
	end
end

function META:GetRoot()
	return self.root
end

function META:ApplyTheme()
	-- props are applied before OnAdd makes the root, which applies it then
	if not self.root then return end

	self.root.tree_theme = self.Theme ~= "" and theme.Get(self.Theme) or nil
	Panel.RefreshTreeTheme(self.root)
end

function META:GetPointer()
	return self.pointer
end

function META:GetDisplayTexture()
	return self.display
end

function META:Clear()
	if self.face then self.face:Remove() end

	if self.framebuffer then self.framebuffer:Remove() end

	if self.display then self.display:Remove() end

	self.face = nil
	self.framebuffer = nil
	self.display = nil
	self.material = nil
end

function META:Build()
	self:Clear()
	self.dirty = false
	self.root.transform:SetSize(Vec2(self.Width, self.Height))
	self.root.transform:SetScale(Vec2(self.Resolution, self.Resolution))
	self.framebuffer = render2d.CreateFramebuffer(
		self:GetPixelWidth(),
		self:GetPixelHeight(),
		{clear_color = {0, 0, 0, 1}, name = "ui_surface source"}
	)
	self.display = Texture.New{
		width = self:GetPixelWidth(),
		height = self:GetPixelHeight(),
		format = "r16g16b16a16_sfloat",
		mip_map_levels = "auto",
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "linear",
			anisotropy = 16,
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	self.display:SetDebugName("ui_surface display")
	self.material = Material.New()
	self.material:SetAlbedoTexture(self.display)
	self.material:SetRoughnessMultiplier(0.35)
	self.material:SetMetallicMultiplier(0)
	self.material:SetEmissiveTexture(self.display)
	self.material:SetEmissiveTextureIsColor(true)
	self.material:SetReactive(1)
	self:OnBrightnessChanged()
	local half_width, half_height = self.Width * self.PixelSize / 2, self.Height * self.PixelSize / 2
	self.face = shapes.Polygon{
		Name = "ui_surface_face",
		Parent = self.Owner,
		Material = self.material,
		Collision = false,
		Polygon = function(poly)
			shape_meshes.BuildPlane(poly, Vec3(0, 0, 0), Vec3(0, 0, 1), half_width, half_height, 1, 1, 1)
		end,
	}
end

-- the pointer and the texture work in pixels, Resolution per ui unit; panels lay out in ui units
function META:GetPixelWidth()
	return math.floor(self.Width * self.Resolution + 0.5)
end

function META:GetPixelHeight()
	return math.floor(self.Height * self.Resolution + 0.5)
end

function META:LocalToPixel(position)
	return (position.x / (self.Width * self.PixelSize) + 0.5) * self:GetPixelWidth(),
	(0.5 - position.y / (self.Height * self.PixelSize)) * self:GetPixelHeight()
end

-- the pixel where a ray meets the plane of the face from the front, which may lie off the face
function META:RayToPixel(origin, direction)
	local inverse = self.Owner.transform:GetWorldMatrixInverse()
	local o = inverse:TransformVector(origin)
	local d = inverse:TransformVector(origin + direction) - o

	if d.z >= 0 or o.z <= 0 then return end

	return self:LocalToPixel(o + d * (-o.z / d.z))
end

function META:IsOnFace(x, y)
	return x and
		x >= 0 and
		y >= 0 and
		x <= self:GetPixelWidth()
		and
		y <= self:GetPixelHeight()
end

function META:Leave()
	if self.pointer:IsButtonDown("button_1") then
		self.pointer:DispatchButton("button_1", false)
	end

	self.pointer:Leave()
end

-- a use press on a panel of the face belongs to that panel (on an engaging surface, the whole face), so a usable parent does not also act on it
function META:OnUse(user, hit)
	local x, y = self:LocalToPixel(self.Owner.transform:GetWorldMatrixInverse():TransformVector(hit.point))

	if
		self:IsOnFace(x, y) and
		(
			self.Interaction == "engage" or
			self.pointer:GetObjectAt(Vec2(x, y))
		)
	then
		return true
	end
end

do
	local aimed
	local pressing
	local engaged
	local was_held = false
	local aim_frame = 0
	local use_key_down = false

	local function find_surface(entity)
		local current = entity

		while current:IsValid() do
			if current.ui_surface then return current.ui_surface end

			current = current:GetParent()
		end
	end

	event.AddListener("UseAim", "ui_surface", function(user, origin, direction, hit, held)
		if engaged then return end

		aim_frame = system.GetFrameNumber()
		-- a press stays with the surface it started on, so dragging off the edge keeps dragging
		local surface = pressing or hit and find_surface(hit.entity)

		if aimed and aimed ~= surface then aimed:Leave() end

		aimed = surface

		if surface then
			local x, y = surface:RayToPixel(origin, direction)

			if surface == pressing and x or surface:IsOnFace(x, y) then
				surface.pointer:SetPosition(x, y)
			else
				surface.pointer:Leave()
			end

			if held and not was_held and surface.pointer:IsInside() then
				if surface.Interaction == "engage" then
					was_held = held
					surface:Engage()
					return
				end

				pressing = surface
				surface.pointer:DispatchButton("button_1", true)
			end
		end

		if pressing and not held then
			pressing.pointer:DispatchButton("button_1", false)
			pressing = nil
		end

		was_held = held
	end)

	local cursor_surface

	local function get_cursor_ray()
		local camera = render3d.GetMainCamera()
		local window = system.GetWindow()
		local size = window:GetSize()
		return camera:GetPosition(),
		camera:ScreenToWorldDirection(window:GetMousePosition(), size.x, size.y)
	end

	local function track_window_mouse(pointer)
		local surface = pointer.surface
		local x, y = surface:RayToPixel(get_cursor_ray())

		-- a held button keeps following off the face, like a drag on the window
		if surface:IsOnFace(x, y) or x and next(pointer.buttons) then
			pointer:SetPosition(x, y)
		else
			pointer:Leave()
		end
	end

	local function release_on_press_outside()
		engaged:Release()
		return true
	end

	local function pass_press_outside() end

	local function capture(surface, on_press_outside)
		surface.pointer.Track = track_window_mouse
		surface.pointer.OnPressOutside = on_press_outside
		MouseInput.SetCapturePointer(surface.pointer)
	end

	local function uncapture(surface)
		local pointer = surface.pointer

		for button in pairs(pointer.buttons) do
			pointer:DispatchButton(button, false)
		end

		pointer:Leave()
		pointer.Track = nil
		pointer.OnPressOutside = nil
		MouseInput.SetCapturePointer(nil)
		local focused = objects.GetFocusedObject()

		if focused and focused:IsValid() and focused:GetRoot() == surface.root then
			objects.SetFocusedObject(NULL)
		end
	end

	local CURSOR_REACH = 10

	local function is_not_player(entity, player)
		return entity ~= player and not entity:ContainsParent(player)
	end

	-- with the cursor free over a pass through panel (the held desktop) the world shows through, so the surface under
	-- the cursor takes the window's mouse directly, without engaging
	local function update_cursor_surface()
		if engaged then return end

		local hovered = MouseInput.GetHoveredObject()
		local surface

		if hovered:IsValid() and hovered.mouse_input:GetPassThrough() then
			local origin, direction = get_cursor_ray()
			local hit = raycast.CastClosestUnskinned(origin, direction, CURSOR_REACH, is_not_player, players.GetLocal() or NULL)
			surface = hit and find_surface(hit.entity)
		end

		-- a drag stays with the surface it started on
		if cursor_surface and next(cursor_surface.pointer.buttons) then
			surface = cursor_surface
		end

		if surface == cursor_surface then return end

		if cursor_surface then uncapture(cursor_surface) end

		cursor_surface = surface

		if surface then capture(surface, pass_press_outside) end
	end

	event.AddListener("Update", "ui_surface_cursor", update_cursor_surface)

	function META.GetUnderCursor()
		return cursor_surface
	end

	local FRAME_MARGIN = 1.1
	local FRAME_SECONDS = 0.35

	function META:GetFramingView()
		local matrix = self.Owner.transform:GetWorldMatrix()
		local center = matrix:TransformVector(Vec3(0, 0, 0))
		local right = matrix:TransformVector(Vec3(1, 0, 0)) - center
		local normal = (matrix:TransformVector(Vec3(0, 0, 1)) - center):GetNormalized()
		local up = (matrix:TransformVector(Vec3(0, 1, 0)) - center):GetNormalized()
		local size = system.GetWindow():GetSize()
		local tan_half = math.tan(render3d.GetMainCamera():GetFOV() / 2)
		local scale = right:GetLength() * self.PixelSize * FRAME_MARGIN / 2
		local distance = math.max(self.Height * scale / tan_half, self.Width * scale / (tan_half * size.x / size.y))
		return center + normal * distance,
		Quat():SetLookDirection(normal * -1, up),
		distance
	end

	-- the window's mouse, buttons and keyboard go to the surface until Release: the camera frames it, the player stops
	function META:Engage()
		if engaged == self then return end

		if engaged then engaged:Release() end

		if aimed == self then aimed = nil end

		if pressing == self then pressing = nil end

		if cursor_surface then
			uncapture(cursor_surface)
			cursor_surface = nil
		end

		self:Leave()
		engaged = self
		use_key_down = false
		capture(self, release_on_press_outside)
		system.GetWindow():PushMouseTrapRequest(self, false)
		input.PushDisableFocus()
		local position, rotation, distance = self:GetFramingView()
		local camera = render3d.GetMainCamera()
		self.view = View.New{
			Priority = 1000,
			HideHud = true,
			NearZ = math.min(camera:GetNearZ(), distance / 4),
		}
		self.view_from_position = camera:GetPosition():Copy()
		self.view_from_rotation = camera:GetRotation():Copy()
		self.view_to_position = position
		self.view_to_rotation = rotation
		self.view_time = 0
		self.view:Activate()
	end

	function META:Release()
		if engaged ~= self then return end

		engaged = nil
		uncapture(self)
		system.GetWindow():PopMouseTrapRequest(self)
		input.PopDisableFocus()
		self.view:Remove()
		self.view = nil
		render3d.CutCamera()
	end

	function META:IsEngaged()
		return engaged == self
	end

	function META.GetEngaged()
		return engaged
	end

	-- escape and the use key leave; both go to a focused panel first (a menu closes on escape) and never while typing
	event.AddListener(
		"KeyInput",
		"ui_surface_engaged",
		function(key, press)
			if not engaged then return end

			local focused = objects.GetFocusedObject()

			if focused and focused:IsValid() and focused.text and focused.text:GetEditable() then
				return
			end

			if key == "escape" then
				if press then engaged:Release() end

				return true
			end

			-- the use key leaves on release, so the player never sees it held and uses again
			if key == "e" then
				if press then
					use_key_down = true
				elseif use_key_down then
					use_key_down = false
					engaged:Release()
				end

				return true
			end
		end,
		{priority = 99}
	)

	function META:UpdatePointer(dt)
		if engaged == self then
			self.view_time = self.view_time + dt
			local t = math.min(self.view_time / FRAME_SECONDS, 1)
			t = t * t * (3 - 2 * t)
			self.view:SetPosition(self.view_from_position + (self.view_to_position - self.view_from_position) * t)
			self.view:SetRotation(self.view_from_rotation:Interpolate(self.view_to_rotation, t))
			return
		end

		if self == aimed and aim_frame < system.GetFrameNumber() - 1 then
			self:Leave()
			aimed = nil
			pressing = nil
		end

		if self ~= cursor_surface then self.pointer:Update() end
	end

	function META:OnRemove()
		self:Release()

		if cursor_surface == self then
			uncapture(self)
			cursor_surface = nil
		end

		if aimed == self then aimed = nil end

		if pressing == self then pressing = nil end

		active[self] = nil
		self:Clear()
		self.root:Remove()
	end
end

do
	local current
	local constants = ffi.new("int[3]")

	local function get_constants(pipeline)
		constants[0] = pipeline:GetTextureIndex(current.framebuffer.color_texture)
		constants[1] = current.framebuffer.height
		constants[2] = current.framebuffer.color_texture:IsSRGB() and 1 or 0
		return constants
	end

	local shade_config = {
		custom_declarations = COPY_DECLARATIONS,
		push_constants = {size = ffi.sizeof(constants), get_data = get_constants},
		textures = {},
	}

	local function draw_root()
		local tree_theme = current.root.tree_theme

		if tree_theme then theme.Push(tree_theme) end

		current.root.visual:DrawRecursive()

		if tree_theme then theme.Pop() end
	end

	function META:Tick(cmd)
		if self.dirty then self:Build() end

		if not self.Enabled then return end

		current = self
		render2d.DrawToFramebuffer(cmd, self.framebuffer, draw_root)
		shade_config.cmd = cmd
		shade_config.textures[1] = self.framebuffer.color_texture
		self.display:Shade(COPY_GLSL, shade_config)
		shade_config.cmd = nil
		current = nil
	end
end

function META:OnAdd()
	self.root = Panel.New{
		Parent = NULL,
		Name = "UISurfaceRoot",
		ComponentSet = {"transform", "visual", "layout"},
	}
	self.root.transform:SetPivot(Vec2(0, 0))
	self.pointer = MouseInput.NewPointer(self.root)
	self.pointer.surface = self
	self.dirty = true
	self:ApplyTheme()
	active[self] = true
end

event.AddListener("Update", "ui_surfaces", function(dt)
	for surface in pairs(active) do
		surface:UpdatePointer(dt)
	end
end)

event.AddListener(
	"PreRenderPass",
	"ui_surfaces",
	function()
		if not next(active) then return end

		local cmd = render.GetCommandBuffer()
		gpu_timing.BeginScope(cmd, "ui_surfaces")

		for surface in pairs(active) do
			surface:Tick(cmd)
		end

		gpu_timing.EndScope(cmd, "ui_surfaces")
	end,
	{priority = 1}
)

return META:Register()
