-- two heads next to each other in the light of a photo studio, doing the same thing: ours and one to tune it by.
-- face_compare.Show(name) is a feeling of expressions.lua or a flex of ARKit, with or without a side.
-- face_compare.Play(performance) is one of performances.lua on all of them, and Hold(time) stops it there
local event = import("goluwa/event.lua")
local readiness = import("goluwa/readiness.lua")
local View = import("goluwa/render3d/core/view.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
import("lua/examples/render3d/photo_studio.lua")
import("lua/studio/face_lights.lua")
local steam = import("goluwa/steam/steam.lua")
local studio = import("lua/studio/studio.lua")
local face_flexes = import("lua/gnm/face_flexes.lua")
local expressions = import("lua/expressions.lua")
import("lua/components/face_performance.lua")

if _G.face_compare then _G.face_compare.Remove() end

local compare = {}
_G.face_compare = compare
compare.heads = {}
-- between the two of them
local MIDDLE = Vec3(0, 1.585, 0.02)
local APART = 0.27
-- how far the eyes are over that
local EYES = 0.035
local view = View.New{Priority = 100, FOV = 2 * math.atan(12 / 85)}:Activate()

local function get_x(side)
	return side * APART / 2
end

-- a person of ours. side is -1 or 1, build and outfit are what dressed_body takes
function compare.AddOwn(side, build, outfit)
	local entity = Entity.New{
		Name = "face compare own",
		Parent = Entity.World,
		-- a source model is 3/4 of its size
		transform = {Scale = Vec3(1, 1, 1) / 0.75, Position = Vec3(get_x(side), 0, 0)},
		model = {ModelPath = ""},
		animator = {},
		face_skin = {},
		flex = {},
		eyes = {AutoBlink = false, AutoLook = false},
		face_performance = {},
		dressed_body = {Outfit = outfit or "t_shirt", Head = "own", Build = build},
	}
	entity.transform:SetRotation(QuatDeg3(0, -90, 0))
	return compare.AddHead{
		entity = entity,
		side = side,
		SetFlexes = function(values)
			entity.flex:ClearFlexes()

			for name, value in pairs(values) do
				entity.flex:SetFlexByName(name, value)
			end
		end,
	}
end

local ALYX = 546560

-- somebody of half-life alyx, by the name of the model. flexes makes the values for its own controllers out of those of ARKit
function compare.AddSource2(side, name, flexes)
	steam.MountSourceGame(steam.FindSourceGame(ALYX))
	local entity = Entity.New{
		Name = "face compare " .. name,
		Parent = Entity.World,
		-- 3/4 of its size as well
		transform = {Scale = Vec3(1, 1, 1) / 0.75, Position = Vec3(get_x(side), 0, 0)},
		model = {ModelPath = "models/characters/" .. name .. "/" .. name .. ".vmdl_c"},
		animator = {},
		flex = {},
		eyes = {AutoBlink = false, AutoLook = false},
		face_performance = {},
	}
	entity.transform:SetRotation(QuatDeg3(0, 180, 0))
	-- its idle animation walks away and has a face of its own
	entity.animator:SetRest(true)
	return compare.AddHead{
		entity = entity,
		side = side,
		SetFlexes = function(values)
			entity.flex:ClearFlexes()
			local rig = entity.animator:GetRig()

			for key, value in pairs(flexes(values)) do
				-- not everybody has all of them
				if rig:HasFlex(key) then entity.flex:SetFlexByName(key, value) end
			end
		end,
	}
end

-- anything with an entity, a side and a SetFlexes that takes the values of ARKit flexes by their names
function compare.AddHead(head)
	compare.heads[#compare.heads + 1] = head
	return head
end

function compare.GetX(side)
	return get_x(side)
end

-- the flexes of what Show takes
function compare.GetFlexes(name, amount)
	local out = {}
	amount = amount or 1

	if expressions.List[name] then
		for key, value in pairs(expressions.Get(name).Flex) do
			out[key] = value * amount
		end
	elseif name ~= "neutral" then
		local controllers = face_flexes.GetFlex().controllers

		if controllers[name] then
			out[name] = amount
		else
			assert(controllers[name .. "Left"], "unknown flex " .. name)
			out[name .. "Left"], out[name .. "Right"] = amount, amount
		end
	end

	return out
end

function compare.Show(name, amount)
	local values = compare.GetFlexes(name, amount)

	for _, head in ipairs(compare.heads) do
		head.SetFlexes(values)
	end
end

-- only the first head is heard
function compare.Play(performance)
	for i, head in ipairs(compare.heads) do
		head.entity.face_performance:SetMuted(i > 1)
		head.entity.face_performance:SetPaused(false)
		head.entity.face_performance:Play(performance)
	end
end

-- time is in the clip, as those in performances.lua
function compare.Hold(time)
	for _, head in ipairs(compare.heads) do
		local player = head.entity.face_performance
		player:SetPaused(true)
		player:Seek(time - (player:GetPerformance().From or 0))
	end
end

-- the middle between the eyes in the world
local function get_eyes(entity)
	local rig = entity.animator:GetRig()
	local eyes = rig.skeleton.Eyes
	local names = eyes and {eyes[1].name, eyes[2].name} or {"eye_L", "eye_R"}
	local at = (Vec3(rig:GetBonePosition(names[1])) + Vec3(rig:GetBonePosition(names[2]))) / 2
	return entity.transform:GetWorldMatrix():TransformVector(at)
end

-- moves all of them so that their eyes are at the same place on their side, once they are loaded. A head has GetEyes when its entity has no point for them
function compare.Align()
	for _, head in ipairs(compare.heads) do
		local transform = head.entity.transform
		local eyes = head.GetEyes and head.GetEyes() or get_eyes(head.entity)
		local position = transform:GetPosition()
		transform:SetPosition(position + Vec3(get_x(head.side), MIDDLE.y + EYES, 0) - eyes)
	end
end

-- a body that is new is made in the background, which readiness does not know of
function compare.WhenLoaded(callback)
	event.AddListener("Update", "face_compare", function()
		for _, head in ipairs(compare.heads) do
			if not head.entity.animator:GetRig() then return end
		end

		event.RemoveListener("Update", "face_compare")
		readiness.WhenReady(callback)
	end)
end

function compare.SetLight(name)
	studio.Apply("Face " .. name)
end

-- yaw turns the camera around the two, x is what it looks at
function compare.SetCamera(yaw, distance, x, y)
	local middle = MIDDLE + Vec3(x or 0, y or 0, 0)
	local away = Vec3(math.sin(math.rad(yaw)), 0, math.cos(math.rad(yaw)))
	view:SetPosition(middle + away * distance)
	view:SetRotation(Quat():SetLookDirection(away * -1))
end

function compare.Remove()
	for _, head in ipairs(compare.heads) do
		if head.entity:IsValid() then head.entity:Remove() end
	end

	event.RemoveListener("Update", "face_compare")
	view:Remove()
	_G.face_compare = nil
end

compare.SetLight("Front")
compare.SetCamera(0, 1.75)
compare.AddOwn(-1, {body = "female", hair = "none"})
