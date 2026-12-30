local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local Quat = import("goluwa/structs/quat.lua")
local BonePose = objects.CreateTemplate("bone_pose")
BonePose.Is3D = true
BonePose:StartStorable()
-- the bones that are changed from how the model or its animation has them, one entry a bone:
--   Bone      its name
--   Position  {x, y, z} it is moved by in its own space, in meters, with the bones under it
--   Angles    {pitch, yaw, roll} it is turned by in its own space, in degrees, with the bones under it
--   Scale     {x, y, z} the size of what is skinned to it along its own axes. The bones under it stay
--   Enabled   false leaves the bone as it is without the entry being removed
-- This is what the editor shows and edits
BonePose:GetSet(
	"Bones",
	{},
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{
						key = "Bone",
						type = "enum",
						pick = "bone",
						enums = function(bone_pose)
							return bone_pose.GetBoneNames and bone_pose:GetBoneNames() or {}
						end,
					},
					{key = "Position", type = "vec3"},
					{key = "Angles", type = "vec3"},
					{key = "Scale", type = "vec3", default = {1, 1, 1}},
					{key = "Enabled", type = "boolean", default = true},
				},
			},
			label = function(entry)
				return entry.Bone and entry.Bone ~= "" and entry.Bone or "no bone"
			end,
			-- an entry's bone can be moved and turned in the scene, by whatever edits scenes
			item_buttons = function(bone_pose, entry)
				if not entry.Bone or entry.Bone == "" then return nil end

				return {
					{
						Icon = "move",
						Tooltip = "move and turn this bone in the scene",
						OnClick = function()
							event.Call("EditObjectPart", "bone", {target = bone_pose, bone = entry.Bone, toggle = true})
							return true
						end,
					},
				}
			end,
			-- a new entry is for the bone that is picked in the scene, when there is something to pick with
			add = function(bone_pose, insert)
				local listeners = event.active and event.active.PickObject

				if not (listeners and listeners[1]) or not bone_pose:GetBonePoints()[1] then
					return false
				end

				event.Call(
					"PickObject",
					"bone",
					function(name)
						if not bone_pose:IsValid() or bone_pose:FindBoneEntry(name) then return end

						insert({Bone = name})
						event.Call("EditObjectPart", "bone", {target = bone_pose, bone = name})
					end,
					{target = bone_pose}
				)
			end,
		},
	}
)
-- what something else drives while it runs, under what Bones says: bone name to {x, y, z} sizes, and bone name
-- to {x, y, z, qx, qy, qz, qw} moves and turns. A bone that Bones moves, turns or sizes is not driven
BonePose:GetSet("BoneScales", {}, {Hidden = true})
BonePose:GetSet("BoneTransforms", {}, {Hidden = true})
BonePose:EndStorable()

function BonePose:Initialize()
	-- Bones can have been set before this
	self.entries = self.entries or {}
end

function BonePose:GetBoneNames()
	return self.rig and self.rig:GetBoneNames() or {}
end

-- where each bone is in the world, as {Name, Position}, for picking one in the scene
function BonePose:GetBonePoints()
	local points = {}
	local animator = self.Owner.animator
	local transform = self.Owner.transform

	if not (animator and transform and self.rig) then return points end

	local world = transform:GetWorldMatrix()

	for _, name in ipairs(self:GetBoneNames()) do
		local bone = animator:GetBoneMatrix(name)

		if bone then
			local x, y, z = bone:GetMultiplied(world):GetTranslation()
			points[#points + 1] = {Name = name, Position = Vec3(x, y, z)}
		end
	end

	return points
end

local function is_value(v, rest)
	return v and not (v[1] == rest and v[2] == rest and v[3] == rest)
end

-- the entry of a bone that is on, and where it is in the list
function BonePose:GetBoneEntry(name)
	return self.entries and self.entries[name]
end

function BonePose:FindBoneEntry(name)
	for i, entry in ipairs(self.Bones) do
		if entry.Bone == name then return entry, i end
	end
end

function BonePose:GetBonePosition(name)
	local entry = self:FindBoneEntry(name)
	local v = entry and entry.Position
	return v and Vec3(v[1], v[2], v[3]) or Vec3(0, 0, 0)
end

-- in degrees
function BonePose:GetBoneAngles(name)
	local entry = self:FindBoneEntry(name)
	local v = entry and entry.Angles
	return v and Vec3(v[1], v[2], v[3]) or Vec3(0, 0, 0)
end

function BonePose:GetBoneScale(name)
	local entry = self:FindBoneEntry(name)
	local v = entry and entry.Scale or self.BoneScales[name]
	return v and Vec3(v[1], v[2], v[3]) or Vec3(1, 1, 1)
end

function BonePose:GetOffsetMatrix(name)
	local entry = self.entries[name]
	local position = entry and is_value(entry.Position, 0) and entry.Position
	local angles = entry and is_value(entry.Angles, 0) and entry.Angles
	local transform = self.BoneTransforms[name]

	if not (position or angles or transform) then return nil end

	local matrix = Matrix44()

	if position or angles then
		if angles then
			matrix:SetAngles(Ang3(math.rad(angles[1]), math.rad(angles[2]), math.rad(angles[3])))
		end

		if position then matrix:SetTranslation(position[1], position[2], position[3]) end
	else
		matrix:SetRotation(Quat(transform[4], transform[5], transform[6], transform[7]))
		matrix:SetTranslation(transform[1], transform[2], transform[3])
	end

	return matrix
end

function BonePose:Apply(name)
	-- a bone can be set before the component is initialized, and for a bone the model does not have
	if not self.rig or not self.rig.bone_indices[name:lower()] then return end

	local entry = self.entries[name]
	local scale = entry and is_value(entry.Scale, 1) and entry.Scale or self.BoneScales[name]

	if scale then
		self.rig:SetBoneScale(name, scale[1], scale[2], scale[3])
	else
		self.rig:SetBoneScale(name)
	end

	local matrix = self:GetOffsetMatrix(name)

	if not matrix then
		self.rig:ClearBone(name)
		return
	end

	self.rig:SetBone(name, matrix, "local")
end

function BonePose:SetBones(bones)
	local old = self.entries or {}
	self.Bones = bones or {}
	self.restore_names = nil
	self.entries = {}

	-- the first entry of a bone is the one that counts
	for _, entry in ipairs(self.Bones) do
		if
			entry.Enabled ~= false and
			type(entry.Bone) == "string" and
			entry.Bone ~= "" and
			not self.entries[entry.Bone]
		then
			self.entries[entry.Bone] = entry
		end
	end

	for name in pairs(old) do
		if not self.entries[name] then self:Apply(name) end
	end

	for name in pairs(self.entries) do
		self:Apply(name)
	end
end

-- sets one thing of a bone's entry, which is added when the bone has none
function BonePose:SetBoneValue(name, key, value)
	local bones = table.copy(self.Bones)
	local entry

	for _, other in ipairs(bones) do
		if other.Bone == name then
			entry = other

			break
		end
	end

	if not entry then
		entry = {Bone = name}
		bones[#bones + 1] = entry
	end

	entry[key] = value
	self:SetBones(bones)

	if self.property_change_listeners then
		objects.NotifyPropertyListeners(self, {var_name = "Bones"})
	end
end

function BonePose:SetBonePosition(name, position)
	self:SetBoneValue(name, "Position", {position.x, position.y, position.z})
end

-- in degrees
function BonePose:SetBoneAngles(name, angles)
	self:SetBoneValue(name, "Angles", {angles.x, angles.y, angles.z})
end

function BonePose:SetBoneScale(name, scale)
	self:SetBoneValue(name, "Scale", {scale.x, scale.y, scale.z})
end

function BonePose:SetBoneScales(scales)
	local old = self.BoneScales
	self.BoneScales = scales or {}

	for name in pairs(old) do
		self:Apply(name)
	end

	for name in pairs(self.BoneScales) do
		self:Apply(name)
	end
end

function BonePose:SetBoneTransforms(transforms)
	local old = self.BoneTransforms
	self.BoneTransforms = transforms or {}

	for name in pairs(old) do
		self:Apply(name)
	end

	for name in pairs(self.BoneTransforms) do
		self:Apply(name)
	end
end

function BonePose:ClearBones()
	self:SetBones({})
	self:SetBoneScales({})
	self:SetBoneTransforms({})
end

-- scenes saved before Bones was a list kept the moves and turns of bones apart from the properties
function BonePose:OnDeserialize(data)
	for name, v in pairs(data and data.positions or {}) do
		self:SetBonePosition(name, Vec3(v[1], v[2], v[3]))
	end

	for name, v in pairs(data and data.angles or {}) do
		self:SetBoneAngles(name, Vec3(math.deg(v[1]), math.deg(v[2]), math.deg(v[3])))
	end
end

-- puts every bone it has changed on another rig of the same skeleton
function BonePose:ApplyToRig(rig)
	local own = self.rig
	self.rig = rig

	for _, names in ipairs{self.entries, self.BoneScales, self.BoneTransforms} do
		for name in pairs(names) do
			self:Apply(name)
		end
	end

	self.rig = own
end

-- puts one bone it moves or turns on the rig again, after something else cleared that bone (by the rig's name
-- for it, in any case)
function BonePose:Restore(name)
	local own = self:FindOwnName(name)

	if own then self:Apply(own) end
end

-- its name for a bone it moves or turns, by the rig's name for it in any case
function BonePose:FindOwnName(name)
	local lookup = self.restore_names

	if not lookup or self.restore_rig ~= self.rig then
		lookup = {}
		self.restore_names, self.restore_rig = lookup, self.rig
	end

	local own = lookup[name]

	if own == nil then
		own = false
		local lower = name:lower()

		for _, names in ipairs{self.entries, self.BoneTransforms} do
			for candidate in pairs(names) do
				if candidate:lower() == lower then own = candidate end
			end
		end

		lookup[name] = own
	end

	return own or nil
end

-- how it moves and turns a bone in the bone's own frame, nil when it does neither
function BonePose:GetBoneOffset(name)
	local own = self:FindOwnName(name)
	return own and self:GetOffsetMatrix(own) or nil
end

-- puts every bone it has changed on the rig again, after something else cleared the rig's bones
function BonePose:Reapply()
	self.reapply = true
end

local function has_same_bones(a, b)
	if a == b then return true end

	if not a or not b or a.BoneCount ~= b.BoneCount then return false end

	for i = 1, a.BoneCount do
		if a.BoneNames[i] ~= b.BoneNames[i] then return false end
	end

	return true
end

function BonePose:Update()
	local animator = self.Owner.animator
	local rig = animator and animator.rig
	local changed = rig ~= self.rig

	if not (changed or self.reapply) then return end

	-- a model that is skinned anew (its clip planes changed) or made again has a new rig with the bones it had
	local skeleton = rig and rig.skeleton or nil
	local other_bones = skeleton ~= nil and not has_same_bones(skeleton, self.rig_skeleton)
	self.rig_skeleton = skeleton or self.rig_skeleton
	self.rig = rig
	self.reapply = nil

	if rig then
		for name in pairs(self.entries) do
			self:Apply(name)
		end

		for name in pairs(self.BoneScales) do
			self:Apply(name)
		end

		for name in pairs(self.BoneTransforms) do
			self:Apply(name)
		end
	end

	-- the bones there are to choose from are another model's. Not when the bones were only put back, which
	-- something that poses the model does every frame: whoever shows the properties makes its rows again
	if other_bones then
		objects.NotifyPropertyListeners(self, {var_name = "DynamicProperties"})
	end
end

function BonePose:OnFirstCreated()
	event.AddListener("Update", "bone_pose", function()
		for _, bone_pose in ipairs(BonePose.Instances) do
			bone_pose:Update()
		end
	end)
end

function BonePose:OnLastRemoved()
	event.RemoveListener("Update", "bone_pose")
end

return BonePose:Register()
