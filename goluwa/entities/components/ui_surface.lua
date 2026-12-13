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
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local system = import("goluwa/system.lua")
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

-- a use press on a panel of the face belongs to that panel, so a usable parent does not also act on it
function META:OnUse(user, hit)
	local x, y = self:LocalToPixel(self.Owner.transform:GetWorldMatrixInverse():TransformVector(hit.point))

	if self:IsOnFace(x, y) and self.pointer:GetObjectAt(Vec2(x, y)) then return true end
end

do
	local aimed
	local pressing
	local was_held = false
	local aim_frame = 0

	local function find_surface(entity)
		local current = entity

		while current:IsValid() do
			if current.ui_surface then return current.ui_surface end

			current = current:GetParent()
		end
	end

	event.AddListener("UseAim", "ui_surface", function(user, origin, direction, hit, held)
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

	function META:UpdatePointer()
		if self == aimed and aim_frame < system.GetFrameNumber() - 1 then
			self:Leave()
			aimed = nil
			pressing = nil
		end

		self.pointer:Update()
	end

	function META:OnRemove()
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
		current.root.visual:DrawRecursive()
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
	self.dirty = true
	active[self] = true
end

event.AddListener("Update", "ui_surfaces", function()
	for surface in pairs(active) do
		surface:UpdatePointer()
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
