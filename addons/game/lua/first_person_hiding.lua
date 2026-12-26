-- what of an outfit its wearer does not see in first person: the meshes skinned to some bones, and whatever is
-- put on those bones or the ones below them. It all still casts its shadow
local rig_profiles = import("lua/rig_profiles.lua")
local first_person_hiding = {}
local DEFAULT_BONES = {}

for _, profile in ipairs{rig_profiles.ValveBiped, rig_profiles.Alyx} do
	for _, name in ipairs{"head", "neck"} do
		DEFAULT_BONES[#DEFAULT_BONES + 1] = profile.Bones[name]
	end
end

local NO_BONES = {}

-- the animated model whose bone, or attachment, a node is put on, and that bone's index
local function get_bone(node)
	local name = node.transform.Attachment
	local above = node:GetParent()

	while above:IsValid() do
		local rig = above.animator and above.animator:GetRig()

		if rig then
			local index = rig.bone_indices[name:lower()]

			if not index then
				local attachments = above.animator.skeleton.Attachments
				local attachment = attachments and attachments[name:lower()]
				index = attachment and rig.bone_indices[attachment.bone:lower()]
			end

			if index then return rig.skeleton, index end
		end

		above = above:GetParent()
	end
end

local function is_on_bones(node, outfit, bones)
	while node:IsValid() and node ~= outfit do
		if node.transform and node.transform.Attachment ~= "root" then
			local skeleton, index = get_bone(node)

			while index and index >= 0 do
				if bones[skeleton.BoneNames[index + 1]:lower()] then return true end

				index = skeleton.parents[index]
			end
		end

		node = node:GetParent()
	end

	return false
end

-- hides it, or shows again what was hidden. It is called again as long as first person lasts, as parts load and
-- the outfit is edited. hidden is what this has hidden so far, which is all it ever shows again
function first_person_hiding.Apply(outfit, view, first_person, hidden)
	local names = view and view.HiddenBones[1] and view.HiddenBones or DEFAULT_BONES
	local wanted = first_person and names or NO_BONES
	local bones = {}

	for _, name in ipairs(wanted) do
		bones[name:lower()] = true
	end

	for _, node in ipairs(outfit:GetChildrenList()) do
		if node.animator and node.animator.ViewHiddenBones ~= wanted then
			node.animator:SetViewHiddenBones(wanted)
		end

		local visual = node.visual

		if visual then
			if first_person and is_on_bones(node, outfit, bones) then
				if not visual.ViewHidden then
					visual:SetViewHidden(true)
					hidden[visual] = true
				end
			elseif hidden[visual] then
				visual:SetViewHidden(false)
				hidden[visual] = nil
			end
		end
	end
end

return first_person_hiding
