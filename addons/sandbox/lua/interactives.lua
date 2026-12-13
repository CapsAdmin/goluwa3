local prefab = import("goluwa/entities/prefab.lua")
local Entity = import("goluwa/entities/entity.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local interactives = {}
local DOOR_SCRIPT = [[
local objects = import("goluwa/objects/objects.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local CompoundShape = import("goluwa/physics/shapes/compound.lua")
local network = import("goluwa/network/network.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local META = objects.CreateTemplate("interactive_door")

function META:Initialize()
	self:AddGlobalEvent("Update")
	self.angle = 0
	self.solid = true
	self.pivot = self.Owner:GetNode("pivot")
	self.body = self.Owner:EnsureComponent(
		"rigid_body",
		{
			Shape = CompoundShape.New({
				{Shape = BoxShape.New(Vec3(1, 2.1, 0.08)), Position = Vec3(0.55, 1.05, 0)},
				{Shape = BoxShape.New(Vec3(0.1, 2.1, 0.16)), Position = Vec3(-0.05, 1.05, 0)},
			}),
			MotionType = "static",
		}
	)
end

function META:OnUsed(user)
	if network.HasAuthority() then
		local door = self.Owner:GetPrefab().prefab
		door:SetInput("Open", not door:GetInput("Open"))
	end

	return true
end

function META:OnUpdate(dt)
	local door = self.Owner:GetPrefab().prefab
	local open = door:GetInput("Open")
	local target = open and door:GetInput("Angle") or 0
	self.angle = self.angle + (target - self.angle) * math.min(dt * 5, 1)
	self.pivot.transform:SetRotation(Quat():SetAngles(Deg3(0, self.angle, 0)))
	self.Owner.usable:SetPrompt(open and "close" or "open")

	if self.solid == open then
		self.solid = not open
		self.body:SetCollisionMask(self.solid and -1 or 0)
	end
end

return META:Register()
]]
local LAMP_SCRIPT = [[
local objects = import("goluwa/objects/objects.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local CompoundShape = import("goluwa/physics/shapes/compound.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local META = objects.CreateTemplate("interactive_lamp")

function META:Initialize()
	self:AddGlobalEvent("Update")
	self.light = self.Owner:GetNode("bulb").light_point
	self.level = 1
	self.Owner:EnsureComponent(
		"rigid_body",
		{
			Shape = CompoundShape.New({
				{Shape = BoxShape.New(Vec3(0.4, 1.7, 0.4)), Position = Vec3(0, 0.85, 0)},
			}),
			MotionType = "static",
		}
	)
end

function META:OnUsed(user)
	if network.HasAuthority() then
		local lamp = self.Owner:GetPrefab().prefab
		lamp:SetInput("On", not lamp:GetInput("On"))
	end

	return true
end

function META:OnUpdate(dt)
	local lamp = self.Owner:GetPrefab().prefab
	local on = lamp:GetInput("On")
	self.level = self.level + ((on and 1 or 0) - self.level) * math.min(dt * 8, 1)
	self.light:SetLumen(lamp:GetInput("Lumen") * self.level)
	self.Owner.usable:SetPrompt(on and "turn off" or "turn on")
end

return META:Register()
]]
local RADIO_SCRIPT = [[
local objects = import("goluwa/objects/objects.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local CompoundShape = import("goluwa/physics/shapes/compound.lua")
local Entity = import("goluwa/entities/entity.lua")
local network = import("goluwa/network/network.lua")
local radio = CLIENT and AUDIO and import("goluwa/audio/radio.lua")
local radio_stations = import("lua/radio_stations.lua")
local radio_screen = RENDER_3D and import("lua/radio_screen.lua")
local react = RENDER_3D and import("goluwa/render2d/ui/react.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local META = objects.CreateTemplate("interactive_radio")
local SPEAKER_HEIGHT = 0.12
local SCREEN_WIDTH = 0.2
local SCREEN_NITS = 150
local SCREEN_RESOLUTION = 4

function META:Initialize()
	self:AddGlobalEvent("Update")
	self.led = self.Owner:GetNode("led").light_point
	self.level = 0
	self.Owner:EnsureComponent(
		"rigid_body",
		{
			Shape = CompoundShape.New({
				{Shape = BoxShape.New(Vec3(0.44, 0.24, 0.14)), Position = Vec3(0, 0.12, 0)},
			}),
			MotionType = "static",
		}
	)

	if radio_screen then
		self.screen = Entity.New{
			Name = "screen",
			Parent = self.Owner,
			Transient = true,
			transform = {Position = Vec3(0.09, 0.13, 0.0735)},
			ui_surface = {
				Width = radio_screen.Width,
				Height = radio_screen.Height,
				PixelSize = SCREEN_WIDTH / radio_screen.Width,
				Resolution = SCREEN_RESOLUTION,
				Brightness = 0,
			},
		}.ui_surface
		self.screen_props = {
			OnPower = function()
				self:SetInput("On", not self:GetInput("On"))
			end,
			OnStation = function(key)
				self:SetInput("Station", key)
			end,
			OnLevel = function(level)
				self:SetInput("Level", level)
			end,
		}
		self.ui = react.Mount(radio_screen.View(self.screen_props), self.screen:GetRoot())
	end
end

function META:GetInput(name)
	return self.Owner:GetPrefab().prefab:GetInput(name)
end

function META:SetInput(name, value)
	if network.HasAuthority() then self.Owner:GetPrefab().prefab:SetInput(name, value) end
end

function META:OnUsed(user)
	self:SetInput("On", not self:GetInput("On"))
	return true
end

function META:Tune(url)
	if self.station then
		self.station:Remove()
		self.station = nil
	end

	self.url = url

	if url then
		self.station = radio.New(url, function(sound)
			sound:SetReferenceDistance(1)
			sound:SetPosition(self:GetSpeakerPosition())
		end)
	end
end

function META:GetSpeakerPosition()
	local x, y, z = self.Owner.transform:GetWorldMatrix():GetTranslation()
	return Vec3(x, y + SPEAKER_HEIGHT, z)
end

function META:UpdateScreen(on)
	local props = self.screen_props
	local status = self.station and self.station:GetStatus() or radio and "off" or "no audio"
	local title = self.station and self.station:GetTitle()
	local station = self:GetInput("Station")
	local level = self:GetInput("Level")

	if
		props.On ~= on or
		props.Station ~= station or
		props.Level ~= level or
		props.Status ~= status or
		props.Title ~= title
	then
		props.On = on
		props.Station = station
		props.Level = level
		props.Status = status
		props.Title = title
		self.ui:Render(radio_screen.View(table.shallow_copy(props)))
	end

	local brightness = SCREEN_NITS * self.level

	if math.abs(self.screen:GetBrightness() - brightness) > 0.1 then
		self.screen:SetBrightness(brightness)
	end

	self.screen:SetEnabled(on or self.level > 0.01)
	-- a dark screen has nothing to use, so use on it reaches the power toggle
	self.screen:SetInteraction(on and "engage" or "aim")

	if not on then self.screen:Release() end
end

function META:OnUpdate(dt)
	local on = self:GetInput("On")
	local url = on and radio and radio_stations.GetUrl(self:GetInput("Station")) or nil

	if url ~= self.url then self:Tune(url) end

	self.level = self.level + ((on and 1 or 0) - self.level) * math.min(dt * 10, 1)
	self.led:SetLumen(self:GetInput("Lumen") * self.level)
	local prompt = on and "turn off" or "turn on"

	if self.screen then
		self:UpdateScreen(on)

		if on and self.screen:GetPointer():IsInside() then prompt = "use screen" end
	end

	self.Owner.usable:SetPrompt(prompt)
	local sound = self.station and self.station:GetSound()

	if sound then
		sound:SetPosition(self:GetSpeakerPosition())
		sound:SetLevel(self:GetInput("Level"))
	end
end

function META:OnRemove()
	if self.station then self.station:Remove() end

	if self.screen then self.screen.Owner:Remove() end
end

return META:Register()
]]
prefab.Register(
		"interactive_door",
		{
			inputs = {
				{Name = "Open", Type = "boolean", Default = false, Targets = {}},
				{
					Name = "Angle",
					Type = "number",
					Default = 100,
					Min = 0,
					Max = 170,
					Targets = {},
				},
			},
			entities = {
				{
					guid = "root",
					components = {usable = {Prompt = "open"}, script = {Source = DOOR_SCRIPT}},
				},
				{
					guid = "pivot",
					parent = "root",
					properties = {Name = "pivot"},
					components = {transform = {}},
				},
				{
					guid = "leaf",
					parent = "pivot",
					properties = {Name = "leaf"},
					components = {
						transform = {Position = Vec3(0.55, 1.05, 0)},
						model = {ModelPath = "models/box.lua", ModelOptions = {size = Vec3(1, 2.1, 0.08)}},
					},
				},
				{
					guid = "post",
					parent = "root",
					properties = {Name = "post"},
					components = {
						transform = {Position = Vec3(-0.05, 1.05, 0)},
						model = {ModelPath = "models/box.lua", ModelOptions = {size = Vec3(0.1, 2.1, 0.16)}},
					},
				},
			},
		}
	).builtin = true
prefab.Register(
		"interactive_lamp",
		{
			inputs = {
				{Name = "On", Type = "boolean", Default = true, Targets = {}},
				{Name = "Lumen", Type = "number", Default = 20000, Min = 0, Targets = {}},
				{
					Name = "Color",
					Type = "color",
					Default = Color(1, 0.8, 0.5, 1),
					Targets = {
						{Node = "bulb", Component = "light_point", Property = "Color"},
						{Node = "bulb", Component = "model", Property = "MaterialConfig", Key = "Color"},
					},
				},
			},
			entities = {
				{
					guid = "root",
					components = {usable = {Prompt = "turn off"}, script = {Source = LAMP_SCRIPT}},
				},
				{
					guid = "base",
					parent = "root",
					properties = {Name = "base"},
					components = {
						transform = {Position = Vec3(0, 0.025, 0)},
						model = {ModelPath = "models/box.lua", ModelOptions = {size = Vec3(0.4, 0.05, 0.4)}},
					},
				},
				{
					guid = "pole",
					parent = "root",
					properties = {Name = "pole"},
					components = {
						transform = {Position = Vec3(0, 0.75, 0)},
						model = {ModelPath = "models/box.lua", ModelOptions = {size = Vec3(0.06, 1.4, 0.06)}},
					},
				},
				{
					guid = "bulb",
					parent = "root",
					properties = {Name = "bulb"},
					components = {
						transform = {Position = Vec3(0, 1.55, 0)},
						model = {ModelPath = "models/sphere.lua", ModelOptions = {radius = 0.15}},
						light_point = {Range = 3000, OcclusionMap = false},
					},
				},
			},
		}
	).builtin = true
prefab.Register(
		"interactive_radio",
		{
			inputs = {
				{Name = "On", Type = "boolean", Default = false, Targets = {}},
				{Name = "Station", Type = "string", Default = "radio_paradise", Targets = {}},
				{Name = "Level", Type = "number", Default = 70, Targets = {}},
				{Name = "Lumen", Type = "number", Default = 150, Min = 0, Targets = {}},
			},
			entities = {
				{
					guid = "root",
					components = {usable = {Prompt = "turn on"}, script = {Source = RADIO_SCRIPT}},
				},
				{
					guid = "body",
					parent = "root",
					properties = {Name = "body"},
					components = {
						transform = {Position = Vec3(0, 0.12, 0)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.44, 0.24, 0.14)},
							MaterialConfig = {Color = Color(0.45, 0.28, 0.14, 1)},
						},
					},
				},
				{
					guid = "grille",
					parent = "root",
					properties = {Name = "grille"},
					components = {
						transform = {Position = Vec3(-0.12, 0.12, 0.072)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.16, 0.18, 0.006)},
							MaterialConfig = {Color = Color(0.08, 0.08, 0.08, 1)},
						},
					},
				},
				{
					guid = "bezel",
					parent = "root",
					properties = {Name = "bezel"},
					components = {
						transform = {Position = Vec3(0.09, 0.13, 0.071)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.214, 0.134, 0.004)},
							MaterialConfig = {Color = Color(0.03, 0.03, 0.03, 1)},
						},
					},
				},
				{
					guid = "led",
					parent = "root",
					properties = {Name = "led"},
					components = {
						transform = {Position = Vec3(0.205, 0.215, 0.075)},
						model = {
							ModelPath = "models/sphere.lua",
							ModelOptions = {radius = 0.006},
							MaterialConfig = {Color = Color(1, 0.2, 0.1, 1)},
						},
						light_point = {Range = 3000, OcclusionMap = false, Color = Color(1, 0.2, 0.1, 1)},
					},
				},
				{
					guid = "antenna",
					parent = "root",
					properties = {Name = "antenna"},
					components = {
						transform = {Position = Vec3(0.19, 0.42, -0.04)},
						model = {
							ModelPath = "models/box.lua",
							ModelOptions = {size = Vec3(0.008, 0.36, 0.008)},
							MaterialConfig = {Color = Color(0.7, 0.7, 0.72, 1)},
						},
					},
				},
			},
		}
	).builtin = true
interactives.Names = {"door", "lamp", "radio"}

function interactives.GetPrefabName(name)
	return "interactive_" .. name
end

function interactives.Spawn(name, position, yaw)
	return Entity.New{
		Name = name,
		Transient = false,
		transform = {Position = position:Copy(), Rotation = QuatFromAxis(yaw, Vec3(0, 1, 0))},
		prefab = {Path = interactives.GetPrefabName(name)},
		network = SERVER and {} or nil,
	}
end

return interactives
