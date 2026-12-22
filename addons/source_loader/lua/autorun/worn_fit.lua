local event = import("goluwa/event.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- what a bone of an item is named says what the item is worn on: it is merged onto that bone of whoever wears
-- it. Only the head is known here, the other bones of items are those of one Team Fortress 2 class. Each bone
-- with how it is turned in a character that stands upright and faces forward:
--   bip_head                 its first axis up (Team Fortress 2)
--   ValveBiped.Bip01_Head1   x forward, y right and z down, with x 14 degrees below where the face looks
local WORN_ON = {
	["bip_head"] = {"head", Quat(0.5, 0.5, 0.5, 0.5)},
	["valvebiped.bip01_head1"] = {"head", Quat(0.4353, 0.4353, -0.5572, 0.5572)},
}

-- the bone of a skeleton that says what it is worn on, where the model has it
local function find_worn_bone(skeleton)
	local parents = skeleton.parents
	local bind = skeleton.BindLocal
	local rotations, positions = {}, {}

	for i = 0, skeleton.BoneCount - 1 do
		local o = i * 7
		local rotation = Quat(bind[o + 3], bind[o + 4], bind[o + 5], bind[o + 6])
		local position = Vec3(bind[o], bind[o + 1], bind[o + 2])
		local parent = parents[i]

		if parent >= 0 then
			position = positions[parent] + rotations[parent]:VecMul(position)
			rotation = rotations[parent] * rotation
		end

		rotations[i], positions[i] = rotation, position
		local worn = WORN_ON[skeleton.BoneNames[i + 1]:lower()]

		if worn then return worn, rotation, position end
	end
end

local function find(path)
	local mdl = import("lua/model_decoders/mdl.lua")
	local rotation, position, name = mdl.GetSingleBone(path)

	if name then return WORN_ON[name:lower()], rotation, position end

	-- as the model is drawn, which need not be how it was bound (an item can be turned upright by its idle)
	local skeleton = mdl.LoadDrawnSkeleton(path)

	if skeleton then return find_worn_bone(skeleton) end
end

-- a Source model that is worn on a part of the body: the part, and how the model is turned and moved on that
-- part when it faces forward with y up, so that the model's bone is where the body's is
event.AddListener("GetModelWornFit", "source_loader", function(path)
	if not path:lower():ends_with(".mdl") then return end

	local ok, worn, bone_rotation, bone_position = pcall(find, (path:gsub("%.[mM][dD][lL]$", "")))

	if not (ok and worn) then return end

	local rotation = worn[2] * bone_rotation:GetConjugated()
	return worn[1], rotation, rotation:VecMul(bone_position) * -1
end)
