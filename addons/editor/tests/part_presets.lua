local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Armature = import("goluwa/entities/components/armature.lua")
local part_presets = import("lua/part_presets.lua")
Armature.RegisterSkeleton("part_presets_test", {{"root"}, {"head", "root"}})

T.Test("A part added to a character goes on its head, one added to a part on its origin", function()
	local character = Entity.New{transform = {}, armature = {Skeleton = "part_presets_test"}}
	local group = part_presets.Create("parts/group", character)
	T(group:GetParent())["=="](character)
	T(group.prefab)["=="](nil)
	T(group.transform:GetAttachment())["=="]("head")
	local light, on_bone = part_presets.Create("parts/light", group)
	T(on_bone)["=="](false)
	T(light.transform:GetAttachment())["=="]("root")
	T(light.light_point:GetLumen())[">"](0)
	local plain = Entity.New{transform = {}}
	local model = part_presets.Create("parts/model", plain, "models/box.lua")
	T(model:GetName())["=="]("box")
	T(model.model:GetModelPath())["=="]("models/box.lua")
	T(model.transform:GetAttachment())["=="]("root")
	-- a part of two entities names its other one, and a picked file is the one entry of a list
	local beam = part_presets.Create("parts/beam", plain)
	T(beam.beam:GetTarget())["=="](beam:GetChildren()[1]:GetGUID())
	T(beam:GetChildren()[1]:GetTransient())["=="](false)
	local sound = part_presets.Create("parts/sound", plain, "sound/a.wav")
	T(sound.sound_emitter:GetPaths()[1])["=="]("sound/a.wav")

	for _, preset in ipairs(part_presets.GetList()) do
		local part = part_presets.Create(preset.Name, plain)
		T(part:IsValid())["=="](true)
	end

	character:Remove()
	plain:Remove()
end)
