local objects = import("goluwa/objects/objects.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
-- puts bones of its entity's animated model where other entities are: Targets maps a bone name to the prefab
-- node (a record's guid) of an entity in the same prefab instance, and the bone takes that entity's place and
-- turn every frame. This is a model whose bones are laid onto markers, like a pair of boots whose knee, foot
-- and toe bones sit on markers on the wearer's legs
local BoneFollow = objects.CreateTemplate("bone_follow")
BoneFollow.Is3D = true
BoneFollow:StartStorable()
BoneFollow:GetSet("Enabled", true)
BoneFollow:GetSet(
	"Targets",
	nil,
	{
		type = "table",
		callback = "OnTargetsChanged",
		shape = {
			map = {type = "string"},
			keys = function(self)
				local animator = self.Owner and self.Owner.animator
				local rig = animator and animator:GetRig()
				return rig and rig:GetBoneNames() or {}
			end,
		},
	}
)
BoneFollow:EndStorable()
local inverse = Matrix44()
local bone = Matrix44()

function BoneFollow:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function BoneFollow:OnTargetsChanged()
	self:Clear()
	self.entities = nil
end

-- the entities of the prefab instance this one is in, by their node
local function find_nodes(entity)
	local top = entity

	while top:GetParent():IsValid() and top:GetParent().prefab_node do
		top = top:GetParent()
	end

	local nodes = {}

	for _, child in ipairs(top:GetChildrenList()) do
		if child.prefab_node then nodes[child.prefab_node] = child end
	end

	return nodes
end

function BoneFollow:OnLateUpdate()
	if not self.Enabled or not self.Targets then return end

	local animator = self.Owner.animator
	local rig = animator and animator:GetRig()

	if not rig then return end

	if self.rig ~= rig or not self.entities then
		self:Clear()
		self.rig = rig
		self.entities = {}
		local nodes = find_nodes(self.Owner)

		for name, node in pairs(self.Targets) do
			if rig.bone_indices[name:lower()] and nodes[node] then
				self.entities[name] = nodes[node]
			end
		end
	end

	self.Owner.transform:GetWorldMatrix():GetInverse(inverse)

	for name, entity in pairs(self.entities) do
		if entity:IsValid() then
			rig:SetBone(name, entity.transform:GetWorldMatrix():GetMultiplied(inverse, bone), "model")
		end
	end

	animator:Refresh()
end

function BoneFollow:Clear()
	if self.rig and self.entities then
		for name in pairs(self.entities) do
			self.rig:ClearBone(name)
		end
	end
end

function BoneFollow:OnRemove()
	self:Clear()
end

return BoneFollow:Register()
