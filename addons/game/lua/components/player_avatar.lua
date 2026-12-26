local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local Entity = import("goluwa/entities/entity.lua")
local prefab = import("goluwa/entities/prefab.lua")
local outfit = import("lua/outfit.lua")
local character_scale = import("lua/character_scale.lua")
import("lua/outfit_source.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local biped = import("lua/biped.lua")
local rig_profiles = import("lua/rig_profiles.lua")
local first_person_view = import("lua/components/first_person_view.lua")
local first_person_hiding = import("lua/first_person_hiding.lua")
local Quat = import("goluwa/structs/quat.lua")
local clients = import("goluwa/network/clients.lua")
local View = import("goluwa/render3d/core/view.lua")
local third_person = import("lua/third_person.lua")
local camera_modes = import("lua/camera_modes.lua")
local META = objects.CreateTemplate("player_avatar")
local HEAD_MAX_LAG = 0.04
-- how long what the view takes of the turning of its node is compared to, what is steadier than this is how
-- the node sits and not movement
local ROTATION_REST_TIME = 0.5
META.Network = {Scale = {"number", 0.1, "reliable", to_owner = true}}
META:GetSet("Outfit", nil)
META:GetSet("Scale", 1)

function META:SetScale(scale)
	self.Scale = scale
	local movement = self.Owner.character_movement

	if movement and movement.Scale ~= scale then movement:SetScale(scale) end
end

function META:Initialize()
	self.Owner:EnsureComponent("transform")
	local movement = self.Owner.character_movement

	if movement then self.Scale = movement.Scale end

	self.head_offset = Vec3()
	self.view_tilt = Quat(0, 0, 0, 1)
	self.hidden_visuals = setmetatable({}, {__mode = "k"})
	self.player_hidden = false
	self:AddGlobalEvent("Update")
end

event.AddListener("RemotePlayerCommands", "player_avatar", function(owner, commands)
	for _, avatar in ipairs(META.Instances or {}) do
		if avatar.Owner.network and avatar.Owner.network:GetNetworkOwner() == owner then
			avatar.Owner.character_pose:ApplyRelayedCommands(commands)
		end
	end
end)

event.AddListener("CreateMove", "player_avatar_head", function(owner, cmd)
	if owner.player_avatar then
		cmd.head:CopyFrom(owner.player_avatar:GetHeadOffset())
	end
end)

function META:OnAdd()
	if self.Outfit then return end

	local network = self.Owner.network
	local client = network and
		clients.GetByUniqueID(network:GetNetworkOwner()) or
		clients.GetLocalClient()

	if client:IsValid() then self.Owner:SetOwnedBy(client) end
end

function META:Build()
	self.first_person = false
	self.armature = self.Owner:AddComponent("armature")
	self.armature:SetSkeleton(biped.SkeletonName)
end

function META:SetFirstPerson(first_person)
	if self.first_person == first_person then return end

	self.first_person = first_person
	self.Owner.character_pose:SetFirstPerson(first_person)

	if self.outfit then self:ApplyFirstPerson() end
end

function META:ApplyFirstPerson()
	first_person_hiding.Apply(
		self.outfit,
		first_person_view.Find(self.outfit),
		self.first_person,
		self.hidden_visuals
	)
end

function META:UpdateWeaponHidden()
	local holder = self.Owner.weapon_holder
	local weapon = holder and holder:GetWeapon("right")
	local hidden = self.first_person and
		weapon ~= nil and
		weapon.weapon:IsHidesPlayer() and
		not holder:IsSeated()
	self.player_hidden = hidden

	if hidden then
		self.outfit.visibility:AddHider("weapon")
	else
		self.outfit.visibility:RemoveHider("weapon")
	end
end

function META:GetHeadOffset()
	return self.head_offset
end

-- the first_person_view of the outfit that the view is at, nothing while it is at the eye point of the capsule
function META:GetView()
	return self.view
end

-- what the view node adds to where one looks
function META:GetViewTilt()
	return self.view_tilt
end

function META:GetEyeRig()
	local outfit_entity = self.outfit

	if self.eye_rig_outfit ~= outfit_entity then
		self.eye_rig_outfit = outfit_entity
		self.eye_rig = nil
	end

	if not self.eye_rig and outfit_entity then
		for _, child in ipairs(outfit_entity:GetChildrenList()) do
			local rig = child.animator and child.animator:GetRig()
			local eye_bones = rig and rig_profiles.Get(rig.skeleton).Eyes

			if rig and not eye_bones and rig.skeleton.Eyes then
				eye_bones = {}

				for i, eye in ipairs(rig.skeleton.Eyes) do
					eye_bones[i] = eye.name
				end
			end

			if eye_bones and #eye_bones > 0 then
				self.eye_rig = rig
				self.eye_bones = eye_bones

				break
			end
		end
	end

	return self.eye_rig
end

function META:UpdateHeadOffset(dt)
	local owner = self.Owner
	local offset = self.head_offset
	local ragdoll = owner.ragdoll
	local view = self.outfit and
		owner.player_input and
		not self.player_hidden and
		not (
			owner.character_movement and
			owner.character_movement.dead
		)
		and
		not (
			ragdoll and
			ragdoll.Limp
		)
		and
		first_person_view.Find(self.outfit) or
		nil
	self.view = view
	local x, y, z = 0, 0, 0

	if view and view.Follow ~= "none" then
		local at = view.Owner.transform:GetWorldMatrix()
		local base = owner.transform:GetWorldMatrix()
		local eye = owner.character_movement:GetEyeOffset()
		x, y, z = at.m30 - base.m30 - eye.x, at.m31 - base.m31 - eye.y, at.m32 - base.m32 - eye.z

		if view.Follow == "horizontal" then y = 0 end
	end

	local smoothing = view and view.Smoothing or 0
	local alpha = smoothing > 0 and 1 - math.exp(-dt / smoothing) or 1
	local dx, dy, dz = x - offset.x, y - offset.y, z - offset.z
	local lag = math.sqrt(dx * dx + dy * dy + dz * dz) * (1 - alpha)

	if lag > HEAD_MAX_LAG then alpha = 1 - HEAD_MAX_LAG / (lag / (1 - alpha)) end

	offset:Set(offset.x + dx * alpha, offset.y + dy * alpha, offset.z + dz * alpha)
	self:UpdateViewTilt(dt, view)
end

-- the node is compared with where one looks, so that a head that turns with the look adds nothing, and then with
-- how it has mostly been lately, so that neither does the way it happens to be turned
function META:UpdateViewTilt(dt, view)
	if not view or view.FollowRotation <= 0 then
		self.view_rest = nil
		self.view_tilt:Identity()
		return
	end

	local look = self.Owner.player_input:GetRotation()
	local turned = look:GetConjugated() * view.Owner.transform:GetWorldRotation()
	self.view_rest = self.view_rest or turned:Copy()
	Quat.SetInterpolated(self.view_rest, self.view_rest, turned, 1 - math.exp(-dt / ROTATION_REST_TIME))
	self.view_tilt = Quat(0, 0, 0, 1):Interpolate(turned * self.view_rest:GetConjugated(), view.FollowRotation)
end

function META:ApplyViewHidden()
	local view = View.GetActive()
	local camera = self.Owner.camera
	local visibility = self.Owner:EnsureComponent("visibility")

	if camera and view and view:GetHidePlayer() and not camera:IsRendered() then
		visibility:AddHider("view")
	else
		visibility:RemoveHider("view")
	end
end

function META:UpdateOutfit()
	local network = self.Owner.network
	local name
	local worn_count

	if self.Outfit then
		name = self.Outfit
	elseif network and not network.linked then
		name = outfit.GetName(network:GetNetworkOwner())
	else
		name = outfit.LoadLocal()
		worn_count = outfit.GetWornCount()
	end

	-- the same one that is put on again is made again
	if
		self.outfit and
		(
			self.outfit_name ~= name or
			self.outfit_worn_count ~= worn_count
		)
	then
		self.outfit:Remove()
		self.outfit = nil
	end

	local definition = prefab.definitions[name]

	if not definition then return end

	if not self.outfit then
		self.outfit = Entity.New{
			Name = "outfit",
			Parent = self.Owner,
			prefab = {Path = name},
			visibility = {},
		}
		self.outfit_name = name
		self.outfit_worn_count = worn_count
	elseif self.outfit_revision == definition.revision then
		return
	end

	self.outfit_revision = definition.revision
	-- a source player model is sized with the character and the view can follow its eyes
	self.outfit_source = definition.info.Source == true
	self.outfit_scale = nil
	self:ApplyFirstPerson()
end

function META:UpdateOutfitScale()
	local scale = character_scale.Get(self.Owner)

	if self.outfit_scale == scale or not self.outfit_source then return end

	self.outfit_scale = scale
	self.outfit:EnsureComponent("transform"):SetScale(Vec3(scale, scale, scale))
end

function META:OnUpdate(dt)
	if not self.armature then
		if not (CLIENT and RENDER_3D) then return end

		self:Build()
	end

	self:ApplyViewHidden()
	local camera = self.Owner.camera

	if camera then
		self:SetFirstPerson(camera_modes.IsFirstPerson(third_person.IsEnabled()) and camera:IsRendered())
	end

	self:UpdateOutfit()

	if self.outfit then
		self:UpdateOutfitScale()
		self:UpdateWeaponHidden()

		-- parts load and are edited while it lasts
		if self.first_person then self:ApplyFirstPerson() end
	end
end

return META:Register()
