local Color = import("goluwa/structs/color.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local blade = import("lua/weapons/blade.lua")
local nodes = import("lua/weapon_nodes.lua")
-- the nodes that lua/weapons/melee.lua needs of a weapon, around a model of Half-Life 2 instead of a generated blade
local hl2_melee = {}

local function between(from, to)
	local dot = math.clamp(from:Dot(to), -1, 1)
	local axis = from:GetCross(to)

	if axis:GetLength() < 1e-6 then return Quat(0, 0, 0, 1) end

	return QuatFromAxis(math.acos(dot), axis:GetNormalized())
end

-- spec = {Tip = the end of the model as hl2.HeldModel places it, from the hand, Base = how far from the hand the part
-- that hits begins, Turn = radians around its length that bring what should lead a swing to the side of an edge,
-- Size, Center and Material = of the box that stands in for the model}
function hl2_melee.Nodes(spec)
	local length = spec.Tip:GetLength()
	local along = spec.Tip:GetNormalized()

	local function marker(name, distance)
		return {
			guid = name,
			parent = "grip_shift",
			properties = {Name = name},
			components = {transform = {Position = FORWARD * distance}},
		}
	end

	local replacement = nodes.Replacement(spec.Size, spec.Center, spec.Material)
	replacement.parent = "held"
	return {
		{
			guid = "sword",
			parent = "model",
			properties = {Name = "sword"},
			components = {transform = {Rotation = Quat():SetAngles(Vec3(blade.StanceTilt, 0, 0))}},
		},
		{
			guid = "grip_shift",
			parent = "sword",
			properties = {Name = "grip_shift"},
			components = {transform = {}},
		},
		-- the model leans in the hand, the moves are made for what points along the blade
		{
			guid = "held",
			parent = "grip_shift",
			properties = {Name = "held"},
			components = {
				transform = {
					Rotation = QuatFromAxis(spec.Turn or 0, FORWARD) * between(along, FORWARD),
				},
			},
		},
		replacement,
		marker("blade_base", spec.Base),
		marker("blade_tip", length),
	}
end

return hl2_melee
