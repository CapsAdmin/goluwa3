local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Texture = import("goluwa/render/texture.lua")
local Material = import("goluwa/render3d/material/material.lua")
local shape_meshes = import("goluwa/render3d/model/shapes.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Canvas = import("lua/led_screen/canvas.lua")
local META = objects.CreateTemplate("led_screen")
META:StartStorable()
META:GetSet("Columns", 192, {callback = "Invalidate"})
META:GetSet("Rows", 32, {callback = "Invalidate"})
META:GetSet("Pitch", 0.01, {callback = "Invalidate"})
META:GetSet("DotsPerLed", 16, {callback = "Invalidate"})
META:GetSet("ModuleColumns", 32, {callback = "Invalidate"})
META:GetSet("ModuleRows", 16, {callback = "Invalidate"})
META:GetSet("CaseDepth", 0.06, {callback = "Invalidate"})
META:GetSet("Bezel", 0.025, {callback = "Invalidate"})
-- a static body for the case; screens carried on something that moves have none
META:GetSet("Collision", true, {callback = "Invalidate"})
META:GetSet("ColorMode", "full")
META:GetSet("ColorDepth", 8)
META:GetSet("MonoColor", Color(1, 0.12, 0.04, 1))
META:GetSet("Brightness", 1000, {callback = "OnBrightnessChanged"})
META:GetSet("EmissiveLight", nil, {callback = "OnEmissiveLightChanged"})
META:GetSet("UpdateRate", 30)
META:GetSet("Enabled", true)
META:EndStorable()
local active = {}
local COLOR_MODES = {full = 0, rgb7 = 1, mono = 2}
local LED_RADIUS = 0.32
local Constants = ffi.typeof([[struct {
	int source;
	int rows;
	int dots;
	int levels;
	int mode;
	int source_srgb;
	int mask;
	float mono[3];
	float scale;
}]])
local EXPAND_DECLARATIONS = [[
	struct LedConstants {
		int source;
		int rows;
		int dots;
		int levels;
		int mode;
		int source_srgb;
		int mask;
		float3 mono;
		float scale;
	};
[vk::push_constant] ConstantBuffer<LedConstants> led;
]]
local EXPAND_GLSL = (
	[[
	float3 srgb_encode(float3 c) {
		c = clamp(c, 0.0, 1.0);
		return lerp(c * 12.92, 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
	}

	float3 srgb_decode(float3 c) {
		return lerp(c / 12.92, pow((c + 0.055) / 1.055, float3(2.4)), step(0.04045, c));
	}

	float4 shade(float2 uv, float3 _cube_dir) {
		int2 pixel = int2(SHADE_PIXEL);
		int2 cell = pixel / led.dots;
		int2 source_cell = int2(cell.x, led.rows - 1 - cell.y);
		float3 drive = fetch_texel(TEXTURE(led.source), source_cell, 0).rgb;

		if (led.source_srgb != 0) drive = srgb_encode(drive);

		if (led.mode == 1) {
			drive = step(0.5, drive);
		} else if (led.mode == 2) {
			drive = led.mono * step(0.5, max(drive.r, max(drive.g, drive.b)));
		} else {
			drive = floor(clamp(drive, 0.0, 1.0) * float(led.levels) + 0.5) / float(led.levels);
		}

		float2 p = (float2(pixel - cell * led.dots) + 0.5) / float(led.dots) - 0.5;
		float mask = clamp((%.3f - length(p)) * float(led.dots) + 0.5, 0.0, 1.0);
		return float4(srgb_decode(drive) * mask * fetch_texel(TEXTURE(led.mask), source_cell, 0).r * led.scale, 1.0);
	}
]]
):format(LED_RADIUS)
local FACE_DECLARATIONS = [[
	struct LedFaceConstants {
		int dots;
		int module_columns;
		int module_rows;
		int rows;
		int mask;
	};
[vk::push_constant] ConstantBuffer<LedFaceConstants> face;
]]
local FACE_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		int2 pixel = int2(SHADE_PIXEL);
		int2 cell = pixel / face.dots;

		if (fetch_texel(TEXTURE(face.mask), int2(cell.x, face.rows - 1 - cell.y), 0).r < 0.5) return float4(float3(0.02), 1.0);

		float2 p = (float2(pixel - cell * face.dots) + 0.5) / float(face.dots) - 0.5;
		float texel = 1.0 / float(face.dots);
		float2 q = abs(p) - float2(0.3);
		float package = clamp((0.06 - (length(max(q, 0.0)) + min(max(q.x, q.y), 0.0))) / texel + 0.5, 0.0, 1.0);
		float lens = clamp((0.27 - length(p)) / texel + 0.5, 0.0, 1.0);
		float3 color = lerp(float3(0.02), float3(0.045), package);
		color = lerp(color, float3(0.16, 0.16, 0.15), lens);
		int2 module_cell = cell % int2(face.module_columns, face.module_rows);
		float2 seam = float2(
			module_cell.x == 0 ? p.x + 0.5 : module_cell.x == face.module_columns - 1 ? 0.5 - p.x : 1.0,
			module_cell.y == 0 ? p.y + 0.5 : module_cell.y == face.module_rows - 1 ? 0.5 - p.y : 1.0
		);
		color *= lerp(0.3, 1.0, step(0.04, min(seam.x, seam.y)));
		return float4(color, 1.0);
	}
]]

local function create_display_texture(self, format, mips)
	return Texture.New{
		width = self.Columns * self.DotsPerLed,
		height = self.Rows * self.DotsPerLed,
		format = format,
		mip_map_levels = mips,
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "linear",
			anisotropy = 16,
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

function META:Invalidate()
	self.dirty = true
end

function META:OnBrightnessChanged()
	if self.material then
		self.material:SetEmissiveMultiplier(Color(1, 1, 1, self.Brightness / render3d.EMISSIVE_REFERENCE_LUMINANCE))
	end
end

function META:OnEmissiveLightChanged()
	if self.material then self.material:SetEmissiveLight(self.EmissiveLight) end
end

local function release_canvases(self)
	for _, layer in ipairs(self.layers or {}) do
		if type(layer) == "table" and layer.canvas then
			layer.canvas:Remove()
			layer.canvas = nil
		end
	end
end

function META:SetLayers(layers)
	release_canvases(self)
	self.layers = layers
	self.time = 0
	self.next_tick = system.GetElapsedTime() - math.random() / self.UpdateRate
end

function META:SetMask(mask_function)
	self.mask_function = mask_function
	self.dirty = true
end

function META:GetLayers()
	return self.layers
end

function META:GetDisplayTexture()
	return self.display
end

function META:Clear()
	if self.face then self.face:Remove() end

	if self.case then self.case:Remove() end

	if self.source then self.source:Remove() end

	if self.display then self.display:Remove() end

	if self.albedo then self.albedo:Remove() end

	if self.mask then self.mask:Remove() end

	release_canvases(self)
	self.face = nil
	self.case = nil
	self.source = nil
	self.display = nil
	self.albedo = nil
	self.mask = nil
	self.material = nil
end

function META:Build()
	self:Clear()
	self.dirty = false
	local width, height = self.Columns * self.Pitch, self.Rows * self.Pitch
	self.source = render2d.CreateFramebuffer(
		self.Columns,
		self.Rows,
		{
			min_filter = "nearest",
			mag_filter = "nearest",
			clear_color = {0, 0, 0, 1},
			name = "led_screen source",
		}
	)
	self.display = create_display_texture(self, "r16g16b16a16_sfloat", "auto")
	self.display:SetDebugName("led_screen display")
	self.albedo = create_display_texture(self, "r8g8b8a8_srgb", "auto")
	self.albedo:SetDebugName("led_screen face")
	self.mask = Canvas.New(self.Columns, self.Rows)

	for y = 0, self.Rows - 1 do
		for x = 0, self.Columns - 1 do
			local present = not self.mask_function or self.mask_function(x, y)
			self.mask:Set(x, y, present and 1 or 0, 0, 0, 1)
		end
	end

	self.mask.texture:Upload(self.mask.pixels)
	self.albedo:Shade(
		FACE_GLSL,
		{
			custom_declarations = FACE_DECLARATIONS,
			textures = {self.mask.texture},
			push_constants = {
				size = 20,
				get_data = function(pipeline)
					return ffi.new(
						"int[5]",
						self.DotsPerLed,
						self.ModuleColumns,
						self.ModuleRows,
						self.Rows,
						pipeline:GetTextureIndex(self.mask.texture)
					)
				end,
			},
		}
	)
	self.material = Material.New()
	self.material:SetAlbedoTexture(self.albedo)
	self.material:SetRoughnessMultiplier(0.45)
	self.material:SetMetallicMultiplier(0)
	self.material:SetEmissiveTexture(self.display)
	self.material:SetEmissiveTextureIsColor(true)
	self.material:SetEmissiveLight(self.EmissiveLight)
	self.material:SetReactive(1)
	self:OnBrightnessChanged()
	self.face = shapes.Polygon{
		Name = "led_screen_face",
		Parent = self.Owner,
		Material = self.material,
		Collision = false,
		Polygon = function(poly)
			shape_meshes.BuildPlane(
				poly,
				Vec3(0, 0, self.CaseDepth / 2 + 0.001),
				Vec3(0, 0, 1),
				width / 2,
				height / 2,
				1,
				math.ceil(self.Columns / 8),
				math.ceil(self.Rows / 8)
			)
		end,
	}

	if self.CaseDepth > 0 then
		self.case = shapes.Box{
			Name = "led_screen_case",
			Parent = self.Owner,
			Size = Vec3(width + self.Bezel * 2, height + self.Bezel * 2, self.CaseDepth),
			Material = {Color = Color(0.05, 0.05, 0.055, 1), Roughness = 0.5, Metallic = 0.6},
			RigidBody = {MotionType = "static", Friction = 0.8, Restitution = 0},
			Collision = self.Collision,
		}
	end
end

do
	local current
	local constants = Constants()

	local function get_constants(pipeline)
		local self = current
		constants.source = pipeline:GetTextureIndex(self.source.color_texture)
		constants.rows = self.Rows
		constants.dots = self.DotsPerLed
		constants.levels = 2 ^ self.ColorDepth - 1
		constants.mode = COLOR_MODES[self.ColorMode]
		constants.source_srgb = self.source.color_texture:IsSRGB() and 1 or 0
		constants.mask = pipeline:GetTextureIndex(self.mask.texture)
		constants.mono[0] = self.MonoColor.r
		constants.mono[1] = self.MonoColor.g
		constants.mono[2] = self.MonoColor.b
		constants.scale = 1 / (math.pi * LED_RADIUS * LED_RADIUS)
		return constants
	end

	local shade_config = {
		custom_declarations = EXPAND_DECLARATIONS,
		push_constants = {size = ffi.sizeof(Constants), get_data = get_constants},
		textures = {},
	}

	local function draw_layers()
		local self = current
		local w, h, t = self.Columns, self.Rows, self.time
		render2d.SetColor(0, 0, 0, 1)
		render2d.SetTexture(nil)
		render2d.DrawRect(0, 0, w, h)

		for _, layer in ipairs(self.layers) do
			render2d.SetColor(1, 1, 1, 1)

			if type(layer) == "function" then
				layer(w, h, t, self)
			elseif layer.Draw then
				layer:Draw(w, h, t, self)
			else
				layer.canvas:Draw()
			end
		end
	end

	function META:Tick(cmd)
		if self.dirty then self:Build() end

		local now = system.GetElapsedTime()

		if not self.Enabled or not self.layers or now < self.next_tick then return end

		local step = 1 / self.UpdateRate
		self.next_tick = math.max(self.next_tick + step, now)
		self.time = self.time + step

		for _, layer in ipairs(self.layers) do
			if type(layer) == "table" and layer.Paint then
				layer.canvas = layer.canvas or Canvas.New(self.Columns, self.Rows)
				layer:Paint(layer.canvas, self.time, self)
				layer.canvas:Upload(cmd)
			end
		end

		current = self
		render2d.DrawToFramebuffer(cmd, self.source, draw_layers)
		shade_config.cmd = cmd
		shade_config.textures[1] = self.source.color_texture
		shade_config.textures[2] = self.mask.texture
		self.display:Shade(EXPAND_GLSL, shade_config)
		shade_config.cmd = nil
		current = nil
	end
end

function META:OnAdd()
	self.dirty = true
	active[self] = true
end

function META:OnRemove()
	active[self] = nil
	self:Clear()
end

event.AddListener(
	"PreRenderPass",
	"led_screens",
	function()
		if not next(active) then return end

		local cmd = render.GetCommandBuffer()
		gpu_timing.BeginScope(cmd, "led_screens")

		for screen in pairs(active) do
			screen:Tick(cmd)
		end

		gpu_timing.EndScope(cmd, "led_screens")
	end,
	{priority = 1}
)

return META:Register()
