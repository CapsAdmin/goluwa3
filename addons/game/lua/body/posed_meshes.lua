local Rig = import("goluwa/render3d/animation/rig.lua")
local AABB = import("goluwa/structs/aabb.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local hanging_skirt = import("lua/components/hanging_skirt.lua")
-- meshes of a body bent by a pose of pose.lua, for the previews. They are skinned as in the game
local posed_meshes = {}
-- how far what is on a bone goes from its joint at most
local REACH = 0.18
local META = {}
META.__index = META

function posed_meshes.New(pose)
	return setmetatable({Pose = pose, posed = {}}, META)
end

-- the bones as they are posed, extra has those on top of the ones of the body
function META:GetRig(extra)
	if self.rig_extra ~= extra or not self.rig then
		self.rig_extra = extra
		self.rig = Rig.New(body_skeleton.New(self.Pose.Body, extra), {})
		self.rig_version = nil
		-- the bones of an eye have a position
		self.skirt = extra and
			extra[1] and
			not extra[1].position and
			setmetatable({Cling = 0.12}, {__index = hanging_skirt})
	end

	if self.rig_version ~= self.Pose.Version then
		self.rig_version = self.Pose.Version
		self.Pose:Write(self.rig.pose.data)
		self.rig:Invalidate()

		if self.skirt then self.skirt:OnBonesMerged(self.rig, self.rig) end

		self.rig:Compute()
	end

	return self.rig
end

-- a mesh that bends with the pose. It is skinned as in the game, with the matrices of the rig of all pieces
function META:Get(id, mesh, extra)
	local rig = self:GetRig(extra)
	local entry = self.posed[id]

	if not entry or entry.mesh ~= mesh or entry.from ~= rig then
		if entry then entry.rig:Remove() end

		local clone = mesh:CloneDynamic()
		entry = {mesh = mesh, clone = clone, from = rig, bones = {}}
		entry.rig = Rig.New(
			rig.skeleton,
			{
				{
					bind_vertex_buffer = mesh.mesh.vertex_buffer,
					vertex_buffer = clone.mesh.vertex_buffer,
					skin = mesh.Skin,
				},
			}
		)
		entry.rig.matrices, entry.rig.dirty = rig.matrices, false
		clone.SkinRig = entry.rig
		local seen = {}

		for i = 0, mesh:GetVertexCount() - 1 do
			seen[mesh.Skin.BoneIndices[i * 4]] = true
		end

		for bone in pairs(seen) do
			entry.bones[#entry.bones + 1] = bone
		end

		self.posed[id] = entry
	end

	if entry.version ~= self.rig_version then
		entry.version = self.rig_version
		local box = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)
		local world = rig.world

		for _, bone in ipairs(entry.bones) do
			local x, y, z = world[bone * 12 + 3], world[bone * 12 + 7], world[bone * 12 + 11]
			box.min_x, box.max_x = math.min(box.min_x, x - REACH), math.max(box.max_x, x + REACH)
			box.min_y, box.max_y = math.min(box.min_y, y - REACH), math.max(box.max_y, y + REACH)
			box.min_z, box.max_z = math.min(box.min_z, z - REACH), math.max(box.max_z, z + REACH)
		end

		entry.clone:SetAABB(box)
		entry.rig:Skin()
	end

	return entry.clone
end

return posed_meshes
