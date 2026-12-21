-- what pac3 parts do over time, as the source of a script component on the part's node: a part that aims at
-- another part turns to face it, a jiggle part trails behind where it is held like a mass on a spring, and
-- proxy parts set the node's angles or position from an expression
return [=[
local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local units = import("goluwa/static_world/units.lua")
local META = objects.CreateTemplate("pac_part")
META:StartStorable()
-- the prefab node of the part this one faces, and the part's own angles, which pac3 adds to the facing
META:GetSet("AimTarget", "")
-- what the part faces: the AimTarget part, the viewer's camera, where the wearer is looking (its eyes component's
-- look target, straight ahead without one), or the nearest other character
META:GetSet("AimAt", "part", {enums = {"part", "viewer", "look", "nearest"}})
-- "yaw" or "pitch" turns the part only that way
META:GetSet("AimAxis", "all", {enums = {"all", "yaw", "pitch"}})
META:GetSet("AimPitch", 0)
META:GetSet("AimYaw", 0)
META:GetSet("AimRoll", 0)
-- the model of the part is put where in its animator's sequence pac3's animation part says: the part of the
-- sequence from AnimMin to AnimMax (0 to 1) is played at AnimRate times its own speed, starting AnimOffset in,
-- back and forth with AnimPingPong, held at its end without AnimLoop, backwards with AnimInvert. A rate of 0
-- holds the pose at the offset
META:GetSet("Animate", false)
META:GetSet("AnimRate", 1)
META:GetSet("AnimOffset", 0)
META:GetSet("AnimMin", 0)
META:GetSet("AnimMax", 1)
META:GetSet("AnimPingPong", false)
META:GetSet("AnimLoop", true)
META:GetSet("AnimInvert", false)
-- the events that hide the part while their condition holds, or while it does not with Invert, those of the parts
-- it is under first: {Event, Arguments, Operator, Invert} (pac_event.lua)
META:GetSet(
	"Events",
	nil,
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{key = "Event", type = "string"},
					{key = "Arguments", type = "string", optional = true},
					{key = "Operator", type = "string", optional = true},
					{key = "Invert", type = "boolean", optional = true},
				},
			},
			label = function(event)
				return (event.Invert and "show while " or "hide while ") .. tostring(event.Event)
			end,
		},
	}
)
-- the bone parts of the model this is on that events hide (pac_outfit.GetBonePose): its bone_pose is what they
-- and the ones that are always there add up to
META:GetSet("Bones", nil, {type = "table"})
META:GetSet("Jiggle", false)
META:GetSet("JiggleSpeed", 1)
META:GetSet("JiggleStrain", 0.5)
-- in Source units: nearer than this to where it is held the part stays where it is
META:GetSet("JiggleStopRadius", 0)
-- {Kind = "angles" or "position", Expression, Axis, Additive, ZeroEyePitch, Base = {a, b, c}}: a pac3 proxy
-- expression gives up to three numbers (pitch, yaw, roll or x, y, z, in Source's terms), nil leaves one as it is
META:GetSet(
	"Proxies",
	nil,
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{key = "Kind", type = "enum", enums = {"angles", "position"}, default = "angles"},
					{key = "Expression", type = "string"},
					{key = "Axis", type = "string", optional = true},
					{key = "Additive", type = "boolean", optional = true},
					{key = "ZeroEyePitch", type = "boolean", optional = true},
					{key = "Base", type = "vec3"},
				},
			},
			label = function(proxy)
				return tostring(proxy.Kind) .. " = " .. tostring(proxy.Expression)
			end,
		},
	}
)
META:EndStorable()
-- pac3 steps the spring once a frame, and outfits were tuned at about this many frames a second
local JIGGLE_RATE = 66

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

local function find_node(entity, id)
	local top = entity

	while top:GetParent():IsValid() and top:GetParent().prefab_node do
		top = top:GetParent()
	end

	for _, child in ipairs(top:GetChildrenList()) do
		if child.prefab_node == id then return child end
	end
end

-- the wearer is what the outfit's prefab is on
local function find_wearer(entity)
	local top = entity

	while top:GetParent():IsValid() and top:GetParent().prefab_node do
		top = top:GetParent()
	end

	local holder = top:GetParent():IsValid() and top:GetParent() or top
	-- the outfit may be an entity of its own on the character
	local node = holder

	while node:IsValid() do
		if node.character_pose then return node end

		node = node:GetParent()
	end

	return holder
end

function META:UpdateJiggle(dt)
	local transform = self.Owner.transform
	self.held = self.held or transform:GetPosition():Copy()
	local target = transform:GetParentWorldMatrix():TransformVector(self.held)

	if not self.position then
		self.position = target:Copy()
		self.velocity = Vec3(0, 0, 0)
	end

	local stop = self.JiggleStopRadius * units.meters

	if stop ~= 0 and (self.position - target):GetLength() < stop then
		self.velocity = Vec3(0, 0, 0)
	else
		self.step = math.min((self.step or 0) + dt * JIGGLE_RATE, 8)

		while self.step >= 1 do
			self.step = self.step - 1
			self.velocity = self.velocity + (target - self.position)
			self.position = self.position + self.velocity * (self.JiggleSpeed / JIGGLE_RATE)
			self.velocity = self.velocity * self.JiggleStrain
		end
	end

	transform:SetPosition(transform:WorldToLocalPosition(self.position))
end

function META:UpdateEvents()
	local pac_event = import("lua/source_loader/pac_event.lua")
	self.wearer = self.wearer or find_wearer(self.Owner)
	self.event_memory = self.event_memory or {}
	local state = pac_event.GetState(self.wearer)
	local hide = pac_event.IsHidden(self.Events, state, self.event_memory)

	if hide == self.event_hidden then return end

	self.event_hidden = hide

	-- a merged model is not under the part's node
	for _, entity in ipairs{self.Owner, find_node(self.Owner, tostring(self.Owner.prefab_node) .. "_model")} do
		if entity.visibility then
			if hide then
				entity.visibility:AddHider("pac_event")
			else
				entity.visibility:RemoveHider("pac_event")
			end
		end
	end
end

function META:UpdateBones()
	local pose = self.Owner.bone_pose

	if not pose then return end

	local pac_event = import("lua/source_loader/pac_event.lua")
	self.wearer = self.wearer or find_wearer(self.Owner)
	self.bone_memory = self.bone_memory or {}
	self.bones_shown = self.bones_shown or {}
	local state = pac_event.GetState(self.wearer)
	local changed = false

	for i, part in ipairs(self.Bones.Parts) do
		self.bone_memory[i] = self.bone_memory[i] or {}
		local shown = not pac_event.IsHidden(part.Events, state, self.bone_memory[i])

		if shown ~= self.bones_shown[i] then
			self.bones_shown[i] = shown
			changed = true
		end
	end

	if not changed then return end

	local scales, transforms = import("lua/source_loader/pac_outfit.lua").GetBonePose(self.Bones, self.bones_shown)
	pose:SetBoneScales(scales)
	pose:SetBoneTransforms(transforms)
end

function META:UpdateAnimation(dt)
	if not (self.model and self.model:IsValid()) then
		self.model = find_node(self.Owner, tostring(self.Owner.prefab_node) .. "_model")

		if not self.model then return end
	end

	local animator = self.model.animator
	local clip = animator and animator:GetClip()

	if not clip or clip.Duration <= 0 then return end

	local min, max = self.AnimMin, self.AnimMax
	local range = max - min
	local cycle = min

	if range ~= 0 then
		local frame = (self.frame or 0) + self.AnimRate / clip.Duration / math.abs(range) * dt

		if self.AnimLoop then
			frame = frame % 2
		else
			frame = math.clamp(frame, 0, self.AnimPingPong and 2 or 1)
		end

		self.frame = frame

		if self.AnimPingPong then
			cycle = min + math.abs(1 - (frame + 1 + self.AnimOffset) % 2) * range
		else
			cycle = min + (frame + self.AnimOffset) % 1 * range
		end
	end

	if self.AnimInvert then cycle = 1 - cycle end

	animator:SetTime(math.clamp(cycle, 0, 1) * clip.Duration)
end

-- the point in the world the part faces, nil when there is none
function META:GetAimPosition(from)
	local at = self.AimAt

	if at == "viewer" then
		return import("goluwa/render3d/render3d.lua").GetCamera():GetPosition()
	elseif at == "look" then
		self.wearer = self.wearer or find_wearer(self.Owner)
		local eyes = self.wearer.eyes
		local position = eyes and eyes:GetLookPosition()

		if position then return position end

		-- straight ahead, level with the part
		local matrix = self.wearer.transform:GetWorldMatrix()
		local forward = Vec3(-matrix.m20, -matrix.m21, -matrix.m22):GetNormalized()
		return from + forward * (100 * units.meters)
	elseif at == "nearest" then
		self.wearer = self.wearer or find_wearer(self.Owner)
		local Eyes = import("goluwa/entities/components/eyes.lua")
		local found = {}
		local count = 0

		for _, source in ipairs(Eyes.TargetSources) do
			count = source(found, count)
		end

		local best, best_distance

		for i = 1, count do
			local entity = found[i]

			if entity ~= self.wearer and entity:IsValid() then
				local position = Eyes.GetTargetPosition(entity)
				local distance = (position - from):GetLength()

				if not best_distance or distance < best_distance then
					best, best_distance = position, distance
				end
			end
		end

		return best
	end

	if not (self.target and self.target:IsValid()) then
		self.target = find_node(self.Owner, self.AimTarget)

		if not self.target then return end
	end

	return self.target.transform:GetWorldPosition()
end

function META:UpdateAim()
	local transform = self.Owner.transform
	local from = transform:GetWorldPosition()
	local to = self:GetAimPosition(from)

	if not to then return end

	local direction = units.PositionFromEngine(to - from)
	local flat = math.sqrt(direction.x * direction.x + direction.y * direction.y)

	if flat < 1e-6 and math.abs(direction.z) < 1e-6 then return end

	local pitch = math.deg(math.atan2(-direction.z, flat))
	local yaw = math.deg(math.atan2(direction.y, direction.x))

	if self.AimAxis == "yaw" then
		pitch = 0
	elseif self.AimAxis == "pitch" then
		yaw = 0
	end

	local world = Matrix44():Identity()
	world:SetRotation(units.AnglesToEngine(self.AimPitch + pitch, self.AimYaw + yaw, self.AimRoll))
	world.m30, world.m31, world.m32 = from.x, from.y, from.z
	transform:SetWorldMatrix(world)
end

-- pac3 measures how far something moved in a tenth of a second, backwards (where it was less where it is), a
-- fifth of that, smoothed. Velocities in expressions are in those terms
local function track(state, position, dt)
	state.elapsed = (state.elapsed or 0) + dt

	if not state.last then
		state.last = position:Copy()
		state.velocity = Vec3(0, 0, 0)
		state.smooth = Vec3(0, 0, 0)
	end

	if state.elapsed >= 0.1 then
		state.velocity = units.PositionFromEngine(state.last - position) * (0.1 / state.elapsed)
		state.last = position:Copy()
		state.elapsed = 0
	end

	state.smooth = state.smooth + (state.velocity - state.smooth) * math.min(dt * 10, 1)
	return state.smooth / 5
end

local function get_axes(matrix)
	-- Source's forward, right and up of a node, in Source's terms
	local forward = units.PositionFromEngine(Vec3(-matrix.m20, -matrix.m21, -matrix.m22)):GetNormalized()
	local right = units.PositionFromEngine(Vec3(matrix.m00, matrix.m01, matrix.m02)):GetNormalized()
	local up = units.PositionFromEngine(Vec3(matrix.m10, matrix.m11, matrix.m12)):GetNormalized()
	return forward, right, up
end

function META:CompileProxies()
	local system = import("goluwa/system.lua")
	local top = self.Owner

	while top:GetParent():IsValid() and top:GetParent().prefab_node do
		top = top:GetParent()
	end

	-- the wearer is what the outfit's prefab is on
	local wearer = top:GetParent():IsValid() and top:GetParent() or top
	local started = system.GetElapsedTime()
	local current
	local env = {
		sin = math.sin,
		cos = math.cos,
		tan = math.tan,
		abs = math.abs,
		min = math.min,
		max = math.max,
		floor = math.floor,
		ceil = math.ceil,
		sqrt = math.sqrt,
		exp = math.exp,
		log = math.log,
		pi = math.pi,
		PI = math.pi,
		rand = math.random,
		randx = function(a, b)
			return a + (b - a) * math.random()
		end,
		clamp = function(x, a, b)
			return math.min(math.max(x, a or 0), b or 1)
		end,
		lerp = function(t, a, b)
			return a + (b - a) * t
		end,
		time = system.GetElapsedTime,
		timeex = function()
			return system.GetElapsedTime() - started
		end,
	}

	local function owner_axes()
		local forward, right, up = get_axes(wearer.transform:GetWorldMatrix())

		if current.ZeroEyePitch then
			forward.z = 0
			forward = forward:GetNormalized()
		end

		return forward, right, up
	end

	env.owner_velocity_length = function()
		return self.owner_velocity:GetLength()
	end
	env.owner_velocity_forward = function()
		return (owner_axes()):GetDot(self.owner_velocity)
	end
	env.owner_velocity_right = function()
		local _, right = owner_axes()
		return right:GetDot(self.owner_velocity)
	end
	env.owner_velocity_up = function()
		local _, _, up = owner_axes()
		return up:GetDot(self.owner_velocity)
	end
	env.parent_velocity_length = function()
		return self.parent_velocity:GetLength()
	end
	env.parent_velocity_forward = function()
		return -(get_axes(self.Owner.transform:GetWorldMatrix())):GetDot(self.parent_velocity)
	end
	env.parent_velocity_right = function()
		local _, right = get_axes(self.Owner.transform:GetWorldMatrix())
		return right:GetDot(self.parent_velocity)
	end
	env.parent_velocity_up = function()
		local _, _, up = get_axes(self.Owner.transform:GetWorldMatrix())
		return up:GetDot(self.parent_velocity)
	end
	self.wearer = wearer
	self.owner_state, self.parent_state = {}, {}
	self.compiled = {}

	for _, proxy in ipairs(self.Proxies) do
		-- an expression is Lua; one that uses something that is not here is left out
		local chunk = loadstring("return " .. proxy.Expression, "=proxy")

		if chunk then
			setfenv(chunk, env)
			self.compiled[#self.compiled + 1] = {
				proxy = proxy,
				run = function()
					current = proxy
					return pcall(chunk)
				end,
				sum = {0, 0, 0},
			}
		end
	end
end

local AXES = {p = 1, pitch = 1, x = 1, y = 2, yaw = 2, r = 3, roll = 3, z = 3}

function META:UpdateProxies(dt)
	if not self.compiled then self:CompileProxies() end

	local transform = self.Owner.transform
	self.owner_velocity = track(self.owner_state, self.wearer.transform:GetWorldPosition(), dt)
	self.parent_velocity = track(self.parent_state, transform:GetWorldPosition(), dt)
	local angles, position

	for _, entry in ipairs(self.compiled) do
		local proxy = entry.proxy
		local ok, x, y, z = entry.run()

		if ok then
			local result = {tonumber(x), tonumber(y), tonumber(z)}

			if proxy.Additive then
				for i = 1, 3 do
					if result[i] then
						entry.sum[i] = entry.sum[i] + result[i]
						result[i] = entry.sum[i]
					end
				end
			end

			local value

			if proxy.Kind == "angles" then
				angles = angles or {proxy.Base[1], proxy.Base[2], proxy.Base[3]}
				value = angles
			else
				position = position or {proxy.Base[1], proxy.Base[2], proxy.Base[3]}
				value = position
			end

			-- on the y axis pac3 takes "y" as yaw for angles
			local axis = AXES[proxy.Axis]

			if axis then
				value[axis] = result[1] or 0
			else
				for i = 1, 3 do
					value[i] = result[i] or value[i]
				end
			end
		end
	end

	if angles then
		if self.AimTarget ~= "" or self.AimAt ~= "part" then
			self.AimPitch, self.AimYaw, self.AimRoll = angles[1], angles[2], angles[3]
		else
			transform:SetRotation(units.AnglesToEngine(angles[1], angles[2], angles[3]))
		end
	end

	if position then
		transform:SetPosition(units.PositionToEngine(Vec3(position[1], position[2], position[3])))
		self.held = nil
	end
end

function META:OnLateUpdate(dt)
	dt = dt or 1 / JIGGLE_RATE

	if self.Events then self:UpdateEvents() end

	if self.Bones then self:UpdateBones() end

	if self.Proxies then self:UpdateProxies(dt) end

	if self.Animate then self:UpdateAnimation(dt) end

	if self.Jiggle then self:UpdateJiggle(dt) end

	if self.AimTarget ~= "" or self.AimAt ~= "part" then self:UpdateAim() end
end

return META:Register()
]=]
