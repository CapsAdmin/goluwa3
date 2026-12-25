local Color = import("goluwa/structs/color.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
import("lua/jrpg/carries.lua")

-- a saved sword is given back before the autoruns of this addon have run
if RENDER_3D then import("lua/blades/blades.lua") end

local blade = {}
blade.StanceTilt = math.rad(65)
local IDLE_GLOW = 0.25
local TINT = 0.2

local function marker(name, distance)
	return {
		guid = name,
		parent = "grip_shift",
		properties = {Name = name},
		components = {transform = {Position = FORWARD * distance}},
	}
end

-- what the material of the parts that glow is when the weapon glows in this color
function blade.GetEnergyMaterial(color)
	return {
		Color = Color(color.r * TINT, color.g * TINT, color.b * TINT, 1),
		EmissiveMultiplier = Color(color.r, color.g, color.b, IDLE_GLOW),
	}
end

-- spec = {Model = one of lua/blades/generators, Color = of the parts that glow, Tilt or Rotation in the hand, Grip, Base, Tip = distances along the blade}
function blade.Nodes(spec)
	local path = "models/blades/generators/" .. spec.Model .. ".lua"
	return {
		{
			guid = "sword",
			parent = "model",
			properties = {Name = "sword"},
			components = {
				transform = {
					Rotation = spec.Rotation or Quat():SetAngles(Vec3(spec.Tilt or blade.StanceTilt, 0, 0)),
				},
			},
		},
		{
			guid = "grip_shift",
			parent = "sword",
			properties = {Name = "grip_shift"},
			components = {transform = {Position = FORWARD * spec.Grip}},
		},
		{
			guid = "blade_body",
			parent = "grip_shift",
			properties = {Name = "blade_body"},
			components = {transform = {}, model = {ModelPath = path, ModelOptions = {part = "body"}}},
		},
		{
			guid = "blade_energy",
			parent = "grip_shift",
			properties = {Name = "blade_energy"},
			components = {
				transform = {},
				model = {
					ModelPath = path,
					ModelOptions = {part = "energy"},
					MaterialOverridePath = "materials/blades/energy.lua",
					MaterialConfig = blade.GetEnergyMaterial(spec.Color),
				},
			},
		},
		marker("blade_base", spec.Base),
		marker("blade_tip", spec.Tip),
	}
end

function blade.SheathRotation(direction, tilt)
	local from = Quat():SetAngles(Vec3(tilt or blade.StanceTilt, 0, 0)):VecMul(FORWARD):GetNormalized()
	local to = direction:GetNormalized()
	local axis = from:GetCross(to)
	return QuatFromAxis(math.acos(math.clamp(from:Dot(to), -1, 1)), axis:GetNormalized())
end

return blade
