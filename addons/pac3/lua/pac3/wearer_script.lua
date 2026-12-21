-- the source of the script that holds whoever wears the outfit in a sequence or a stance (the states of animations/forced.lua)
return [=[
local objects = import("goluwa/objects/objects.lua")
local META = objects.CreateTemplate("pac_wearer")
META:StartStorable()
-- what the wearer can be held in, in the order of the outfit: {Sequence = the arg of the "sequence" state} or
-- {Stance = the arg of the "stance" state}, each with the Events that hide it if any (event.lua). The last
-- of each kind that is shown is the one the wearer is in
META:GetSet(
	"Animations",
	nil,
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{key = "Sequence", type = "string", optional = true},
					{key = "Stance", type = "string", optional = true},
					-- pac3 proxies that set where in the sequence the wearer is (proxy.lua)
					{key = "Proxies", type = "table", optional = true},
				},
			},
		},
	}
)
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("Update")
end

local function find_pose(entity)
	local node = entity

	while node and node:IsValid() do
		if node.character_pose then return node.character_pose end

		node = node:GetParent()
	end
end

function META:Apply(sequence, stance)
	local pose = self.pose or find_pose(self.Owner)
	self.pose = pose

	if not pose or not pose:IsValid() then return end

	pose:SetState("sequence", sequence)
	pose:SetState("stance", stance)
end

function META:OnUpdate()
	local pose = self.pose or find_pose(self.Owner)
	self.pose = pose

	if not pose then return end

	local pac_event = import("lua/pac3/event.lua")
	local state = pac_event.GetState(pose.Owner)
	self.memories = self.memories or {}
	local sequence, stance, proxies

	for i, animation in ipairs(self.Animations or {}) do
		self.memories[i] = self.memories[i] or {}

		if not animation.Events or not pac_event.IsHidden(animation.Events, state, self.memories[i]) then
			if animation.Sequence then
				sequence = animation.Sequence
				proxies = animation.Proxies
			end

			stance = animation.Stance or stance
		end
	end

	-- a proxy on the animation's offset moves the wearer along its sequence
	local offset

	if proxies then
		self.proxy = self.proxy or import("lua/pac3/proxy.lua").New(pose.Owner, pose.Owner)
		self.compiled = self.compiled or {}
		self.compiled[proxies] = self.compiled[proxies] or self.proxy:Compile(proxies)
		self.proxy:Track(import("goluwa/system.lua").GetFrameTime())
		local value = self.proxy:Run(self.compiled[proxies]).anim_offset
		offset = value and value[1]
	end

	for _, inst in ipairs(pose.anims or {}) do
		if inst.def.Name == "sequence" then inst.live_offset = offset end
	end

	if sequence == self.applied_sequence and stance == self.applied_stance and self.applied then return end

	self.applied, self.applied_sequence, self.applied_stance = true, sequence, stance
	self:Apply(sequence, stance)
end

function META:OnRemove()
	self:Apply(nil, nil)
end

return META:Register()
]=]
