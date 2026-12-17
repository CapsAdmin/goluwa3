local T = import("test/environment.lua")
local pac_outfit = import("lua/source_loader/pac_outfit.lua")

local function part(self, children)
	return {self = self, children = children or {}}
end

local function clip(angles)
	return part{ClassName = "clip", Angles = angles, Position = {x = 0, y = 0, z = 0}}
end

local outfit = {
	children = {
		part({ClassName = "model", Name = "w physics", Model = "models/weapons/w_physics.mdl"}, {
			part({ClassName = "model", Name = "w toolgun", Model = "models/weapons/w_toolgun.mdl"}, {
				clip{p = 0, y = 0, r = 0},
				clip{p = 90, y = 0, r = 0},
				clip{p = 0, y = 90, r = 0},
				part{ClassName = "model", Name = "first attach point", Size = 0},
			}),
			part({
				ClassName = "model",
				Name = "model 7",
				PositionOffset = {x = 1, y = 0, z = 0},
				AngleOffset = {p = 0, y = 90, r = 0},
			}, {
				part{ClassName = "model", Name = "screen"},
			}),
		}),
		part{ClassName = "model", Name = "elsewhere"},
	},
}

T.Test("a pac3 outfit keeps its attach points, offset frames and clip planes from the named root part down", function()
	local records, info = pac_outfit.ToRecords(outfit, {Parent = "model", Root = "w physics"})
	local by_guid = {}

	for _, record in ipairs(records) do
		by_guid[record.guid] = record
	end

	T(by_guid[info.Nodes["w physics"]].parent)["=="]("model")
	T(info.Nodes["first attach point"] ~= nil)["=="](true)
	T(info.Models["first attach point"])["=="](nil)
	T(info.Nodes.elsewhere)["=="](nil)
	T(#by_guid[info.Models["w toolgun"]].components.visual.ClipPlanes)["=="](3)
	-- model 7 has a position and angle offset, so its model and children hang under an offset node
	local offset = by_guid[by_guid[info.Nodes.screen].parent]
	T(offset.properties.Name)["=="]("model 7 offset")
	T(by_guid[info.Models["model 7"]].parent)["=="](offset.guid)
end)
