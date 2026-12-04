local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local climate = import("goluwa/render3d/sky/climate.lua")
local shell = {}
shell.LIGHT_COLOR = Color(1, 0.8, 0.6, 1)

function shell.Matte(value)
	return Material.FromConfig{Color = Color(value, value, value, 1), Roughness = 0.9, Metallic = 0}
end

function shell.Emissive(color, luminance)
	local material = Material.FromConfig{Color = color, Roughness = 0.8, Metallic = 0, AlbedoAlphaIsEmissive = true}
	material:SetEmissiveMultiplier(
		Color(
			1,
			1,
			1,
			luminance / (color:GetLuminance() * render3d.EMISSIVE_REFERENCE_LUMINANCE)
		)
	)
	return material
end

function shell.Random(seed)
	return function()
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end
end

function shell.Box(parent, name, position, size, material, rotation)
	return shapes.Box{
		Name = name,
		Parent = parent,
		Position = position,
		Size = size,
		Rotation = rotation,
		Material = material,
		RigidBody = {MotionType = "static", Friction = 0.85},
	}
end

function shell.Build(parent, center)
	local rand = shell.Random(7)
	local material = shell.Matte(0.35)

	for i = 1, 140 do
		local z = rand() * 2 - 1
		local phi = rand() * math.pi * 2
		local r = math.sqrt(1 - z * z)
		local dir = Vec3(r * math.cos(phi), z, r * math.sin(phi))
		local size = 1.6 + rand() * 2.2
		shell.Box(
			parent,
			"shell_cube",
			center + dir * (6 + (rand() - 0.5) * 1.2),
			Vec3(size, size * (0.6 + rand() * 0.8), size * (0.6 + rand() * 0.8)),
			material,
			QuatDeg3(rand() * 360, rand() * 360, rand() * 360)
		)
	end

	local light = Entity.New{Name = "shell_light", Parent = parent}
	light:AddComponent("transform")
	light.transform:SetPosition(center)
	return light
end

function shell.SetLight(light, kind)
	for _, child in ipairs(light:GetChildrenList()) do
		child:Remove()
	end

	if light.light_point then light:RemoveComponent("light_point") end

	if kind == "emitter" then
		shell.Box(
			light,
			"shell_emitter",
			Vec3(0, 0, 0),
			Vec3(1.5, 1.5, 1.5),
			shell.Emissive(shell.LIGHT_COLOR, 40000),
			QuatDeg3(30, 45, 10)
		)
	elseif kind == "point" or kind == "area" then
		local component = light:AddComponent("light_point")
		component:SetColor(shell.LIGHT_COLOR)
		component:SetLumen(200000)
		component:SetSourceRadius(kind == "area" and 1.2 or 0.05)
	else
		error("unknown shell light " .. tostring(kind) .. ", try emitter point area")
	end
end

function shell.SetNight(ground_fog_visibility, aerosol_visibility)
	weather.SetTimeScale(0)
	weather.SetLocation(21.1777703, 106.070245)
	weather.SetTime(1795033497.5)
	climate.SetPreset(
		{
			ground_fog_visibility = ground_fog_visibility,
			aerosol_visibility = aerosol_visibility,
		},
		0
	)
end

function shell.Spawn(parent, position, yaw)
	local spawn = Entity.New{Name = "fog_spawn", Parent = parent}
	spawn:AddComponent("transform"):SetPosition(position)
	spawn.transform:SetRotation(QuatDeg3(0, yaw, 0))
	spawn:AddComponent("spawn_point", {Group = "start"})
	local cam = render3d.GetCamera()
	cam:SetPosition(position + Vec3(0, 1.7, 0))
	cam:SetAngles(Deg3(-3, yaw, 0))
	local rig = Entity.World:GetKeyed("player_camera_rig")

	if rig and rig:IsValid() then
		rig.character_movement:SetEyePosition(cam:GetPosition())

		if rig.player_input and rig.player_input.SyncFromCamera then
			rig.player_input:SyncFromCamera(cam)
		end
	end
end

return shell
