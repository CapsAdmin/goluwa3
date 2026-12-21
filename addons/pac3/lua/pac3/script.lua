-- what pac3 parts do over time, as the source of a script component on the part's node: events show and hide
-- the node, bone parts under an event pose the model's bones while they are shown, an animation part plays the
-- model's sequence, and proxy parts set the node's angles and position and its model's, sprite's and sound's
-- size, colour, pitch and volume from expressions. Facing, jiggling, sprites and sounds themselves are engine
-- components on the node
return [=[
local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local units = import("goluwa/static_world/units.lua")
local META = objects.CreateTemplate("pac_part")
META:StartStorable()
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
-- it is under first: {Event, Arguments, Operator, Invert} (event.lua)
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
-- what the size and scale proxies size: the prefab node that has the model's size, whether the model is an obj
-- (sized in Source units, its Scale not turned), and the part's own {Size, Scale x, y, z}
META:GetSet("ScaleNode", "")
META:GetSet("ScaleObj", false)
META:GetSet("ScaleBase", nil, {type = "table"})
-- what the color, alpha and brightness proxies start from: the part's own {red, green, blue (0 to 255), Alpha,
-- Brightness} and the red, green, blue its material tints it by
META:GetSet("TintBase", nil, {type = "table"})
-- what the proxies of a sprite part start from, for the sprite component on the node: {Size, SizeX, SizeY (in
-- Source units), red, green, blue (0 to 255), Alpha, how bright full colour is}
META:GetSet("SpriteBase", nil, {type = "table"})
-- for the proxies of a sound part, whose sound emitter component is on the node: {how many times the sound's own
-- speed a pitch of 1 is, the most its volume is}
META:GetSet("SoundLimits", nil, {type = "table"})
-- {Kind = what is set, Expression, Axis, Additive, ZeroEyePitch, Base = {a, b, c} or {a}}: a pac3 proxy
-- expression (one without is written out as one: its function of its input, between its Min and Max) gives up to three numbers (pitch, yaw, roll or x, y, z, in Source's terms), nil leaves one as it is
META:GetSet(
	"Proxies",
	nil,
	{
		type = "table",
		shape = {
			list = {
				fields = {
					{
						key = "Kind",
						type = "enum",
						enums = {
							"angles",
							"position",
							"size",
							"scale",
							"color",
							"alpha",
							"brightness",
							"size_x",
							"size_y",
							"pitch",
							"volume",
							"anim_offset",
						},
						default = "angles",
					},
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
-- the frame rate outfits were tuned at, for an update that is not told how long the frame was
local FRAME_RATE = 66

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

-- the entity of another node of the outfit's prefab
local function find_node(entity, id)
	local instance = entity.prefab_owner or entity.prefab
	return instance and instance:GetNode(id)
end

-- the wearer is what the outfit's prefab is on
local function find_wearer(entity)
	local instance = entity.prefab_owner or entity.prefab
	local holder = instance and instance.Owner or entity
	-- the outfit may be an entity of its own on the character
	local node = holder

	while node:IsValid() do
		if node.character_pose then return node end

		node = node:GetParent()
	end

	return holder
end

function META:UpdateEvents()
	local pac_event = import("lua/pac3/event.lua")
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

	local pac_event = import("lua/pac3/event.lua")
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

		-- one whose position or angles proxies set moves its bone anew every frame
		if shown and part.Proxied then
			self.bone_compiled = self.bone_compiled or {}
			self.bone_moves = self.bone_moves or {}

			if not self.bone_compiled[i] then
				self.bone_compiled[i] = {}

				for n, proxies in ipairs(part.Proxied) do
					self.bone_compiled[i][n] = self.proxy:Compile(proxies)
				end
			end

			local move = {unpack(part.Rest)}

			for _, compiled in ipairs(self.bone_compiled[i]) do
				local values = self.proxy:Run(compiled)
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
-- the runner of this part's proxies (proxy.lua)
function META:GetProxyRunner()
	if not self.proxy then
		self.wearer = self.wearer or find_wearer(self.Owner)
		self.proxy = import("lua/pac3/proxy.lua").New(self.Owner, self.wearer)
		self.compiled = self.proxy:Compile(self.Proxies or {})
	end

	return self.proxy
end

function META:UpdateProxies()
	local transform = self.Owner.transform
	local values = self.proxy:Run(self.compiled)
	local angles, position = values.angles, values.position

	if angles then
		-- a part that faces something adds its angles to the facing
		if self.Owner.look_at then
			self.Owner.look_at:SetAngles(Vec3(angles[1], angles[2], angles[3]))
		else
			transform:SetRotation(units.AnglesToEngine(angles[1], angles[2], angles[3]))
		end
	end

	if position then
		position = units.PositionToEngine(Vec3(position[1], position[2], position[3]))

		-- a part that jiggles is held there
		if self.Owner.spring_follow then
			self.Owner.spring_follow:SetHeldPosition(position)
		else
			transform:SetPosition(position)
		end
	end

	if values.anim_offset then self.AnimOffset = values.anim_offset[1] end

	self:ApplySound(values)
	self:ApplySprite(values)
	self:ApplyScale(values)
	self:ApplyTint(values)
end

-- the pitch and volume of the part's sound emitter
function META:ApplySound(values)
	local emitter = self.SoundLimits and self.Owner.sound_emitter

	if emitter then
		if values.pitch then emitter:SetPitch(values.pitch[1] * self.SoundLimits[1]) end

		if values.volume then
			emitter:SetVolume(math.min(math.max(values.volume[1], 0), self.SoundLimits[2]))
		end
	end

end

-- the size and colour of the part's sprite
function META:ApplySprite(values)
	local sprite = self.SpriteBase and self.Owner.sprite

	if sprite then
		local base = self.SpriteBase
		local size = values.size and values.size[1] or base[1]
		local color = values.color or {base[4], base[5], base[6]}
		local alpha = values.alpha and values.alpha[1] or base[7]
		sprite:SetSize(
			Vec2(
				units.LengthToEngine(size * (values.size_x and values.size_x[1] or base[2])),
				units.LengthToEngine(size * (values.size_y and values.size_y[1] or base[3]))
			)
		)
		sprite:SetColor(Color(color[1] / 255, color[2] / 255, color[3] / 255, math.max(alpha, 0) * base[8]))
	end

end

-- the size of the part's model
function META:ApplyScale(values)
	if (values.size or values.scale) and self.ScaleNode ~= "" then
		local node = find_node(self.Owner, self.ScaleNode)
		local base = self.ScaleBase
		local size = values.size and values.size[1] or base[1]
		local scale = values.scale or {base[2], base[3], base[4]}

		if node then
			if self.ScaleObj then
				size = size * units.meters
				node.transform:SetScale(Vec3(scale[1] * size, scale[2] * size, scale[3] * size))
			else
				node.transform:SetScale(units.ScaleToEngine(Vec3(scale[1], scale[2], scale[3])) * size)
			end
		end
	end

end

-- the colour of the part's model, and whether it is there at all
function META:ApplyTint(values)
	if (values.color or values.alpha or values.brightness) and self.TintBase then
		local node = find_node(self.Owner, tostring(self.Owner.prefab_node) .. "_model")
		local base = self.TintBase
		local color = values.color or base
		local alpha = values.alpha and values.alpha[1] or base[4]
		local brightness = values.brightness and values.brightness[1] or base[5]

		if node and node.visual then
			-- a colour is in gamma terms, the tint is linear. It is taken in steps: every tint is a copy of the
			-- material
			local tint = {}

			for i = 1, 3 do
				local linear = math.min(math.max(color[i] / 255 * base[5 + i] * brightness, 0) ^ 2.2, 1)
				tint[i] = math.floor(linear * 32 + 0.5) / 32
			end

			local key = tint[1] .. "," .. tint[2] .. "," .. tint[3]

			if key ~= self.tint_key then
				self.tint_key = key
				local old = node.visual:GetTint() or {}
				tint[4] = old[4] or 1
				tint.DoubleSided, tint.Unlit = old.DoubleSided, old.Unlit
				node.visual:SetTint(tint)
			end

			-- nothing here is drawn see through: a model with no opacity is not drawn
			local hide = alpha <= 0

			if hide ~= self.alpha_hidden and node.visibility then
				self.alpha_hidden = hide

				if hide then
					node.visibility:AddHider("pac_alpha")
				else
					node.visibility:RemoveHider("pac_alpha")
				end
			end
		end
	end
end

function META:OnLateUpdate(dt)
	dt = dt or 1 / FRAME_RATE

	if self.Events then self:UpdateEvents() end

	if self.Proxies or self.Bones then self:GetProxyRunner():Track(dt) end

	if self.Bones then self:UpdateBones() end

	if self.Proxies then self:UpdateProxies() end


	if self.Animate then self:UpdateAnimation(dt) end

end

return META:Register()
]=]
