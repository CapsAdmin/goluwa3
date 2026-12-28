local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local prefab = import("goluwa/entities/prefab.lua")
local exposure = import("goluwa/render3d/post/exposure.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local View = import("goluwa/render3d/core/view.lua")
import("lua/studio/prefabs.lua")
local SENSOR_HEIGHT = 24
local studio = {}
studio.presets = {}
studio.current = nil
studio.root = NULL
studio.subjects = true

-- {Name, Exposure = {ISO, Aperture, Shutter, WhiteBalance}, Pieces = {{Prefab, Name, Position, Yaw or Target, Inputs}}}
-- a Target is a point the piece is turned to, and tilted to when it has a Height and Tilt
function studio.AddPreset(preset)
	studio.presets[#studio.presets + 1] = preset
end

function studio.FindPreset(name)
	for _, preset in ipairs(studio.presets) do
		if preset.Name == name then return preset end
	end

	error("no studio preset " .. tostring(name), 2)
end

function studio.AddPiece(piece)
	local path = "studio/" .. piece.Prefab
	local inputs = table.shallow_copy(piece.Inputs or {})
	local yaw = piece.Yaw or 0

	if piece.Target then
		local x, z = piece.Target.x - piece.Position.x, piece.Target.z - piece.Position.z
		yaw = math.deg(math.atan2(-x, -z))

		if inputs.Height and not inputs.Tilt then
			inputs.Tilt = math.deg(math.atan2(piece.Target.y - inputs.Height, math.sqrt(x * x + z * z)))
		end
	end

	local entity = Entity.New{
		Name = piece.Name or prefab.Get(path).info.Label,
		Parent = studio.root,
		prefab = {Inputs = inputs, Path = path},
	}
	entity.transform:SetPosition(piece.Position)
	entity.transform:SetRotation(QuatDeg3(0, yaw, 0))
	return entity
end

local function set_exposure(settings)
	exposure.Set("camera.mode", "manual")
	exposure.Set("camera.iso", settings.ISO)
	exposure.Set("camera.aperture", settings.Aperture)
	exposure.Set("camera.shutter", settings.Shutter)
	exposure.Set("camera.white_balance", settings.WhiteBalance)
end

local function add_pieces(preset, subjects)
	for _, piece in ipairs(preset.Pieces) do
		if (prefab.Get("studio/" .. piece.Prefab).info.Subject == true) == subjects then
			studio.AddPiece(piece)
		end
	end
end

-- whether presets come with what they are made for, the person or the objects. Without it the set is free for one's own,
-- which always stay
function studio.SetSubjects(on)
	studio.subjects = on

	if studio.root:IsValid() then
		for _, piece in ipairs(studio.GetPieces()) do
			if
				piece.Owner:GetParent() == studio.root and
				prefab.Get(piece.Path).info.Subject
			then
				piece.Owner:Remove()
			end
		end

		if on then add_pieces(studio.FindPreset(studio.current), true) end
	end

	event.Call("StudioChanged")
end

-- replaces the set. what it makes is saved with the scene and edited like anything else
function studio.Apply(name)
	local preset = studio.FindPreset(name)

	if studio.root:IsValid() then studio.root:Remove() end

	studio.root = Entity.New{Name = "studio set", Parent = Entity.World}
	studio.root:AddComponent("transform")
	studio.root:SetTransient(false)
	add_pieces(preset, false)

	if studio.subjects then add_pieces(preset, true) end

	set_exposure(preset.Exposure)
	studio.current = name
	event.Call("StudioChanged")
end

-- a preset is seen through the camera on its set until a key is pressed
function studio.LookThrough()
	local camera

	for _, piece in ipairs(studio.GetPieces()) do
		if piece.Path == "studio/camera" then camera = piece end
	end

	if not camera then return end

	if studio.view then studio.view:Remove() end

	local view = View.New{Priority = 50}
	studio.view = view

	local function follow()
		local eye = camera.Owner:GetNode("head").transform
		view:SetPosition(eye:GetWorldMatrix():TransformVector(Vec3(0, 0, -0.14)))
		view:SetRotation(camera.Owner.transform:GetRotation() * QuatDeg3(camera:GetInput("Tilt"), 0, 0))
		view:SetFOV(2 * math.atan(SENSOR_HEIGHT / 2 / camera:GetInput("Focal length")))
	end

	follow()
	view:Activate()
	local opened = system.GetFrameNumber()

	local function leave(_, press)
		if press and system.GetFrameNumber() > opened then
			view:Remove()
			studio.view = nil
			event.RemoveListener("Update", "studio_camera")
			event.RemoveListener("KeyInput", "studio_camera")
		end
	end

	event.AddListener("Update", "studio_camera", function()
		if camera:IsValid() then follow() else leave(nil, true) end
	end)

	event.AddListener("KeyInput", "studio_camera", leave)
end

-- the prefab components of every piece in the scene, also those that were added by hand
function studio.GetPieces()
	local out = {}

	for _, name in ipairs(prefab.Find{Category = "Studio"}) do
		for component in pairs(prefab.Get(name).instances) do
			if component:IsValid() then out[#out + 1] = component end
		end
	end

	table.sort(out, function(a, b)
		local name_a, name_b = a.Owner:GetName(), b.Owner:GetName()

		if name_a ~= name_b then return name_a < name_b end

		return a.Owner:GetGUID() < b.Owner:GetGUID()
	end)

	return out
end

return studio
