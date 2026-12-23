-- the source of the script that poses the bones of a model as the pac3 bone parts under events are shown and
-- hidden
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local META = objects.CreateTemplate("pac_bones")
META:StartStorable()
-- the bone parts of the model this is on that events hide (pac_outfit.GetBonePose): its bone_pose is what they
-- and the ones that are always there add up to
META:GetSet("Bones", nil, {type = "table"})
META:EndStorable()
META.Icon = "bone"

function META:Describe()
	local names, seen = {}, {}

	for _, key in ipairs{"Scales", "Moves"} do
		for bone in pairs(self.Bones and self.Bones[key] or {}) do
			if not seen[bone] then
				seen[bone] = true
				names[#names + 1] = tostring(bone)
			end
		end
	end

	for _, part in ipairs(self.Bones and self.Bones.Parts or {}) do
		if part.Bone and not seen[part.Bone] then
			seen[part.Bone] = true
			names[#names + 1] = tostring(part.Bone)
		end
	end

	table.sort(names)
	return "sizes or moves " .. pac_part.Brief(names, tostring)
end

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:Update(dt)
	local pose = self.Owner.bone_pose

	if not pose then return end

	local pac_event = import("lua/pac3/event.lua")
	self.bone_memory = self.bone_memory or {}
	self.bones_shown = self.bones_shown or {}
	local state = pac_event.GetState(pac_part.FindWearer(self.Owner))
	local changed = false
	local runner = pac_part.GetRunner(self.Owner, dt)

	for i, part in ipairs(self.Bones.Parts) do
		self.bone_memory[i] = self.bone_memory[i] or {}
		local shown = not pac_event.IsHidden(part.Events, state, self.bone_memory[i])

		if shown ~= self.bones_shown[i] then
			self.bones_shown[i] = shown
			changed = true
		end

		-- one whose position or angles proxies set moves its bone anew every frame
		if shown and part.Proxied then
			self.bone_compiled = self.bone_compiled or {}
			self.bone_moves = self.bone_moves or {}

			if not self.bone_compiled[i] then
				self.bone_compiled[i] = {}

				for n, proxies in ipairs(part.Proxied) do
					self.bone_compiled[i][n] = runner:Compile(proxies)
				end
			end

			local rest = part.Rest
			local move = {rest[1], rest[2], rest[3], rest[4], rest[5], rest[6]}

			for _, compiled in ipairs(self.bone_compiled[i]) do
				local values = runner:Run(compiled)
				local angles, position = values.angles, values.position

				for n = 1, 3 do
					move[n] = move[n] + (position and position[n] or 0)
					move[n + 3] = move[n + 3] + (angles and angles[n] or 0)
				end
			end

			self.bone_moves[i] = {[part.Bone] = move}
			changed = true
		end
	end

	if not changed then return end

	local scales, transforms = import("lua/pac3/outfit.lua").GetBonePose(self.Bones, self.bones_shown, self.bone_moves)
	pose:SetBoneScales(scales)
	pose:SetBoneTransforms(transforms)
end

function META:OnLateUpdate(dt)
	if self.Bones then self:Update(dt) end
end

return META:Register()
]=]
