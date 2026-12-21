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
-- what the size and scale proxies size: the prefab node that has the model's size, whether the model is an obj
-- (sized in Source units, its Scale not turned), and the part's own {Size, Scale x, y, z}
META:GetSet("ScaleNode", "")
META:GetSet("ScaleObj", false)
META:GetSet("ScaleBase", nil, {type = "table"})
-- what the color, alpha and brightness proxies start from: the part's own {red, green, blue (0 to 255), Alpha,
-- Brightness} and the red, green, blue its material tints it by
META:GetSet("TintBase", nil, {type = "table"})
-- a pac3 sprite part: {Material = a Source material, Size, SizeX, SizeY (in Source units), Color = {red, green,
-- blue (0 to 255)}, Alpha, IgnoreZ}. Drawn where the node is, facing the camera, added to what is behind it
META:GetSet("Sprite", nil, {type = "table"})
-- a pac3 sound part, played where the node is when the part is shown: what pac_sound.New takes, and PitchScale,
-- how many times the sound's own speed a pitch of 1 from a proxy is
META:GetSet("Sound", nil, {type = "table"})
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

	local scales, transforms = import("lua/source_loader/pac_outfit.lua").GetBonePose(self.Bones, self.bones_shown, self.bone_moves)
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

-- the runner of this part's proxies (pac_proxy.lua)
-- how bright a sprite of full colour and opacity is
local SPRITE_STRENGTH = 2
local SPRITE_IGNORE_Z = {IgnoreZ = true}

function META:DrawSprite()
	if not RENDER_3D or self.event_hidden then return end

	local sprite = self.Sprite

	if self.sprite_material == nil then
		local ok, material = pcall(import("goluwa/assets.lua").GetMaterial, sprite.Material)
		material = ok and material and (material.value or material)
		self.sprite_material = material and material.GetAlbedoTexture and material or false
	end

	-- a material without a texture of its own (one that bends what is behind it) is not drawn
	local texture = self.sprite_material and self.sprite_material:GetAlbedoTexture()

	if not texture then return end

	local set = self.sprite_values or sprite
	local size = (set.size or sprite.Size) * 0.5
	local width = units.LengthToEngine(size * (set.size_x or sprite.SizeX))
	local height = units.LengthToEngine(size * (set.size_y or sprite.SizeY))
	local color = set.color or sprite.Color
	local strength = math.max(set.alpha or sprite.Alpha, 0) * SPRITE_STRENGTH / 255

	if width <= 0 or height <= 0 or strength <= 0 then return end

	local x, y, z = self.Owner.transform:GetWorldMatrix():GetTranslation()
	import("goluwa/render3d/vfx/sprites.lua").GetBatch(texture, sprite.IgnoreZ and SPRITE_IGNORE_Z or nil):Add(
		x,
		y,
		z,
		width,
		color[1] * strength,
		color[2] * strength,
		color[3] * strength,
		1,
		nil,
		nil,
		height
	)
end

function META:UpdateSound()
	local shown = not self.event_hidden
	local position = Vec3(self.Owner.transform:GetWorldMatrix():GetTranslation())
	self.sound = self.sound or import("lua/source_loader/pac_sound.lua").New(self.Sound)

	if shown ~= self.sound_shown then
		self.sound_shown = shown

		if shown then
			self.sound:Play(position, self.sound_pitch, self.sound_volume)
		else
			self.sound:Hide()
		end
	end

	self.sound:Update(position, self.sound_pitch, self.sound_volume)
end

function META:OnRemove()
	if self.sound then self.sound:Remove() end
end

function META:GetProxyRunner()
	if not self.proxy then
		self.wearer = self.wearer or find_wearer(self.Owner)
		self.proxy = import("lua/source_loader/pac_proxy.lua").New(self.Owner, self.wearer)
		self.compiled = self.proxy:Compile(self.Proxies or {})
	end

	return self.proxy
end

function META:UpdateProxies()
	local transform = self.Owner.transform
	local values = self.proxy:Run(self.compiled)
	local angles, position = values.angles, values.position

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

	if values.anim_offset then self.AnimOffset = values.anim_offset[1] end

	if self.Sound then
		self.sound_pitch = values.pitch and values.pitch[1] * self.Sound.PitchScale
		self.sound_volume = values.volume and values.volume[1]
	end

	if self.Sprite then
		self.sprite_values = {
			size = values.size and values.size[1],
			size_x = values.size_x and values.size_x[1],
			size_y = values.size_y and values.size_y[1],
			alpha = values.alpha and values.alpha[1],
			color = values.color,
		}
	end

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
	dt = dt or 1 / JIGGLE_RATE

	if self.Events then self:UpdateEvents() end

	if self.Proxies or self.Bones then self:GetProxyRunner():Track(dt) end

	if self.Bones then self:UpdateBones() end

	if self.Proxies then self:UpdateProxies() end

	if self.Sprite then self:DrawSprite() end

	if self.Sound then self:UpdateSound() end

	if self.Animate then self:UpdateAnimation(dt) end

	if self.Jiggle then self:UpdateJiggle(dt) end

	if self.AimTarget ~= "" or self.AimAt ~= "part" then self:UpdateAim() end
end

return META:Register()
]=]
