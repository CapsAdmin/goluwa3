local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local steam = import("goluwa/steam/steam.lua")
local system = import("goluwa/system.lua")
local vfs = import("goluwa/vfs.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local event = import("goluwa/event.lua")
local pose_variation = import("lua/pose_variation.lua")
local physics = import("goluwa/physics.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local outfit_source = import("lua/outfit_source.lua")
local outfit = import("lua/outfit.lua")
import("addons/game/lua/autorun/network_players.lua")
import("addons/game/lua/autorun/characters.lua")
import("lua/components/player_input.lua")
import("lua/components/character_movement.lua")
import("lua/components/weapon_holder.lua")
import("lua/weapons.lua")

T.Test3D("the source outfit animates a gmod player model from the movement of the player", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local player = Entity.New{transform = {Position = Vec3(0, 0, 0)}, player_avatar = {}, character_pose = {}}
	local model

	T.WaitUntil(
		function()
			local outfit = player.player_avatar.outfit
			model = outfit and outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				player.player_avatar.armature
		end,
		30
	)

	T(model ~= nil)["=="](true)
	T(model.source_pose.added_events.Update)["=="](true)
	local animator = model.animator

	local function step(_, velocity)
		player.transform.RenderVelocity = velocity
		player.transform.RenderVelocityFrame = system.GetFrameNumber()

		for _ = 1, 60 do
			player.character_pose:OnUpdate(1 / 60)
			model.source_pose:OnUpdate(1 / 60)
		end
	end

	step(0.5, Vec3(0, 0, 0))
	T(animator:GetSequence())["=="]("idle_all_01")
	T(player.character_pose.driver)["=="](model.source_pose)
	local standing = player.player_avatar.armature:GetBoneMatrix("head").m31

	-- the way from the left shoulder to the right, as an angle around the up axis
	local function facing()
		local armature = player.player_avatar.armature
		local right, left = armature:GetBoneMatrix("upperarm_r"), armature:GetBoneMatrix("upperarm_l")
		return math.deg(math.atan2(right.m32 - left.m32, right.m30 - left.m30))
	end

	local animated_facing = facing()
	T(standing)[">"](1)
	step(1, Vec3(0, 0, -1.5))
	T(animator:GetSequence())["=="]("walk_all")
	T(animator:GetSpeed())["~"](1, 0.15)
	T(animator:GetPoseParameterByName("move_x"))[">"](0.5)
	step(1, Vec3(0, 0, -4))
	T(animator:GetSequence())["=="]("run_all_01")
	T(model.source_pose.sprinting)["=="](false)
	T(animator:GetSpeed())["<"](1.3)
	local forward_rate = animator:GetSpeed()
	step(1, Vec3(4, 0, 0))
	T(animator:GetSpeed() > forward_rate * 1.25)["=="](true)
	step(1, Vec3(0, 0, -7.62))
	T(animator:GetSequence())["=="]("run_all_02")
	T(model.source_pose.sprinting)["=="](true)
	T(animator:GetSpeed())[">"](1.3)
	T(animator:GetSpeed())["<"](1.7)

	-- at rest the rig stands in its bind pose whatever the player does, and animates again after
	local function rest_hand()
		animator:Animate(1 / 60)
		step(1, Vec3(0, 0, -7.62))
		local hand = player.player_avatar.armature:GetBoneMatrix("hand_r")
		return Vec3(hand.m30, hand.m31, hand.m32)
	end

	player.character_pose:SetRestPose(true)
	step(1, Vec3(0, 0, -7.62))
	T(animator:IsRest())["=="](true)
	local hand = rest_hand()
	-- the bind pose of a Source model faces a quarter turn away: at rest the character still faces the way it did
	T(math.abs(facing() - animated_facing))["<"](1)
	T(animator.clip)["=="](nil)
	T((rest_hand() - hand):GetLength())["<"](1e-5)
	player.character_pose:SetRestPose(false)
	step(1, Vec3(0, 0, -7.62))
	T(animator:IsRest())["=="](false)
	animator:Animate(1 / 60)
	T(animator.clip ~= nil)["=="](true)
	T(animator:GetSequence())["=="]("run_all_02")
	local restarts = 0
	local restart = animator.Restart
	animator.Restart = function(...)
		restarts = restarts + 1
		return restart(...)
	end
	player.transform.RenderVelocity = Vec3(0, 6, 0)
	player.transform.RenderVelocityFrame = system.GetFrameNumber()

	for _ = 1, 12 do
		player.character_pose:OnUpdate(1 / 60)
		model.source_pose:OnUpdate(1 / 60)
	end

	T(animator:GetSequence())["=="]("jump_holding_jump")
	T(player.character_pose.airborne)["=="](true)
	step(1, Vec3(0, 6, 0))
	T(animator:GetSequence())["=="]("jump_holding_glide")
	step(1, Vec3(0, 0.3, 0))
	T(animator:GetSequence())["=="]("jump_holding_glide")
	step(1, Vec3(0, -3, 0))
	T(animator:GetSequence())["=="]("jump_holding_glide")
	T(restarts)["=="](2)
	animator.Restart = restart
	player.character_pose.grounded = true
	player.character_pose.vertical_speed = 0
	player.character_pose:UpdateAirborne()
	model.source_pose:OnUpdate(1 / 60)
	T(player.character_pose.airborne)["=="](false)
	player:Remove()
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("an alyx character walks and runs on the gmod clips retargeted onto its rig", function()
	steam.MountSourceGame("gmod")
	local alyx = steam.FindSourceGame(546560)

	if alyx then steam.MountSourceGame(alyx) end

	local eli = "models/characters/eli/eli.vmdl_c"

	if not (vfs.IsFile(outfit_source.Model) and vfs.IsFile(eli)) then
		return T.Unavailable("gmod and alyx content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	pvars.SetSession("cl_outfit", outfit_source.GetName(eli))
	local player = Entity.New{transform = {Position = Vec3(0, 0, 0)}, player_avatar = {}, character_pose = {}}
	local model

	T.WaitUntil(
		function()
			local outfit = player.player_avatar.outfit
			model = outfit and outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				player.player_avatar.armature
		end,
		30
	)

	local animator = model.animator

	local function step(seconds, velocity)
		player.transform.RenderVelocity = velocity
		player.transform.RenderVelocityFrame = system.GetFrameNumber()

		for _ = 1, seconds * 60 do
			player.character_pose:OnUpdate(1 / 60)
			model.source_pose:OnUpdate(1 / 60)
		end
	end

	step(0.5, Vec3(0, 0, 0))
	T(animator:GetSequence())["=="]("idle_all_01")
	T(animator:GetClip() ~= nil)["=="](true)
	T(player.player_avatar.armature:GetBoneMatrix("head").m31)[">"](1)
	step(1, Vec3(0, 0, -1.5))
	T(animator:GetSequence())["=="]("walk_all")
	T(animator:GetClip():GetGroundSpeed{move_x = 1, move_y = 0})[">"](0.5)
	T(animator:GetSpeed())["~"](1, 0.3)
	step(1, Vec3(0, 0, -4))
	T(animator:GetSequence())["=="]("run_all_01")
	T(math.abs(select(2, animator:GetRig():GetBonePosition("pelvis")) - 0.7) < 0.1)["=="](true)
	player:Remove()
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("the head camera of the source outfit follows the head bone and stays within two capsule radii", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	pvars.SetSession("cl_outfit_head_smoothing", 0)
	local player = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		player_avatar = {},
		character_pose = {},
		player_input = {},
		player_controller = {Source = "queue"},
		character_movement = {},
	}
	local avatar = player.player_avatar

	T.WaitUntil(
		function()
			local model = avatar.outfit and avatar.outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				avatar.armature
		end,
		30
	)

	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:GetHeadOffset():GetLength())["=="](0)
	player.character_pose.grounded = true

	for _ = 1, 5 do
		avatar.outfit:GetChildren()[1].source_pose:OnUpdate(1 / 60)
	end

	pvars.SetSession("cl_outfit_head_camera", true)
	avatar:UpdateHeadOffset(1 / 60)
	local rig = avatar:GetEyeRig()
	T(#avatar.eye_bones)[">="](1)
	local middle = Vec3()

	for _, eye in ipairs(avatar.eye_bones) do
		middle = middle + Vec3(rig:GetBonePosition(eye))
	end

	middle = middle / #avatar.eye_bones
	local expected = middle - player.character_movement:GetEyeOffset()
	local offset = avatar:GetHeadOffset()
	local limit = player.character_movement:GetRadius() * 2
	T(offset:GetLength())["~"](expected:GetLength(), 1e-4)
	T(player.character_movement:ClampHeadOffset(offset):GetLength())["<="](limit + 1e-5)
	T(avatar:IsHeadCameraActive())["=="](true)
	avatar.player_hidden = true
	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:GetHeadOffset():GetLength())["=="](0)
	T(avatar:IsHeadCameraActive())["=="](false)
	avatar.player_hidden = false
	avatar:UpdateHeadOffset(1 / 60)
	pvars.SetSession("cl_outfit_head_vertical", false)
	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:GetHeadOffset().y)["=="](0)
	pvars.SetSession("cl_outfit_head_camera", false)
	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:IsHeadCameraActive())["=="](false)
	pvars.SetSession("cl_outfit_head_vertical", true)
	pvars.SetSession("cl_outfit_head_camera", true)
	pvars.SetSession("cl_outfit_head_smoothing", 0)
	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:IsHeadCameraActive())["=="](true)
	player.character_movement.dead = true
	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:IsHeadCameraActive())["=="](false)
	T(avatar:GetHeadOffset():GetLength())["=="](0)
	player.character_movement.dead = false
	avatar:UpdateHeadOffset(1 / 60)
	local target = avatar:GetHeadOffset():Copy()
	avatar.head_offset:Set(target.x + 0.5, target.y - 0.5, target.z)
	pvars.SetSession("cl_outfit_head_smoothing", 0.5)
	avatar:UpdateHeadOffset(1 / 60)
	T(avatar:GetHeadOffset():Distance(target))["<="](0.04 + 1e-6)
	T(avatar:GetHeadOffset():Distance(target) > 0.03)["=="](true)
	pvars.SetSession("cl_outfit_head_smoothing", 0.05)
	player:Remove()
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("a source outfit speaks from a mouth in front of its head, facing where the head looks", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	import("addons/game/lua/autorun/audio/voice.lua")
	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local sway_pitch, sway_yaw = pose_variation.SwayPitch, pose_variation.SwayYaw
	pose_variation.SwayPitch = 0
	pose_variation.SwayYaw = 0
	local player = Entity.New{
		ComponentSet = {"transform", "character_pose", "attachment_points", "player_avatar"},
		transform = {Position = Vec3(0, 0, 0)},
		player_avatar = {},
	}
	local avatar = player.player_avatar
	local model

	T.WaitUntil(
		function()
			model = avatar.outfit and avatar.outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				avatar.armature
		end,
		30
	)

	local function speak(yaw, pitch)
		player.transform:SetRotation(Quat(0, 0, 0, 1):RotateYaw(yaw))
		player.character_pose:SetViewRotation(Quat(0, 0, 0, 1):RotatePitch(pitch))

		for _ = 1, 30 do
			player.character_pose:OnUpdate(1 / 60)
			model.source_pose:OnUpdate(1 / 60)
		end

		return event.Call("ClientVoiceOrigin", player:GetOwnedBy())
	end

	local position, direction = speak(0, 0)
	local head = Vec3(avatar.armature:GetBoneMatrix("head"):GetTranslation())
	T(direction:GetDot(Vec3(0, 0, -1)))[">"](math.cos(math.rad(8)))
	T((position - head):GetDot(Vec3(0, 0, -1)))[">"](0.05)
	T(math.abs(position.y - head.y))["<"](0.06)
	position, direction = speak(0, math.rad(40))
	T(direction.y)["~"](math.sin(math.rad(40)), 0.1)
	position, direction = speak(math.rad(90), 0)
	T(direction:GetDot(Quat(0, 0, 0, 1):RotateYaw(math.rad(90)):GetForward()))[">"](math.cos(math.rad(8)))
	player:Remove()
	pose_variation.SwayPitch, pose_variation.SwayYaw = sway_pitch, sway_yaw
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("source animations of two players on different frame histories sit on the same cycle of the shared distance", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local players, models = {}, {}

	for i = 1, 2 do
		players[i] = Entity.New{
			transform = {Position = Vec3(i * 3, 0, 0)},
			player_avatar = {},
			character_pose = {},
		}
	end

	T.WaitUntil(
		function()
			for i = 1, 2 do
				local outfit = players[i].player_avatar.outfit
				local model = outfit and outfit:GetChildren()[1]
				models[i] = model

				if
					not (
						model and
						model.animator and
						model.animator:GetRig() and
						model.source_pose and
						players[i].player_avatar.armature
					)
				then
					return false
				end
			end

			return true
		end,
		30
	)

	for speed, name in pairs{[0] = "idle", [1.5] = "walk"} do
		for i = 1, 2 do
			local pose = players[i].character_pose
			pose.seed = 0.3
			pose.rate_scale = 1
			pose.rate_variation = 1
			pose.forward_speed = speed
			pose.right_speed = 0
			pose.grounded = true
			pose.Distance = 10
		end

		for step = 1, 240 do
			local dt = step % 2 == 0 and 1 / 30 or 1 / 120
			models[1].source_pose:OnUpdate(1 / 60)
			models[1].animator:Animate(1 / 60)
			models[2].source_pose:OnUpdate(dt)
			models[2].animator:Animate(dt)
		end

		local first, second = models[1].animator, models[2].animator
		T(first:GetSequence())["=="](second:GetSequence())
		local duration = first.clip.Duration
		local difference = math.abs(first.time - second.time) / duration
		T(math.min(difference, 1 - difference))["<"](0.05)
	end

	for i = 1, 2 do
		players[i]:Remove()
	end

	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("the source rig sinks by the gap between the origin and the ground so the feet stand on it", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))

	if not physics.instance then physics.Initialize() end

	local ground = Entity.New{
		transform = {Position = Vec3(0, -0.5, 0), Scale = Vec3(100, 1, 100)},
		rigid_body = {MotionType = "static", Shape = BoxShape.New(Vec3(1, 1, 1))},
	}
	local player = Entity.New{
		transform = {Position = Vec3(0, 0.03, 0)},
		player_avatar = {},
		character_pose = {},
	}
	local model

	T.WaitUntil(
		function()
			local outfit = player.player_avatar.outfit
			model = outfit and outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				player.player_avatar.armature
		end,
		30
	)

	for _ = 1, 10 do
		physics.UpdateFixed(1 / 60)
	end

	local pose = player.character_pose
	local source_pose = model.source_pose

	for _ = 1, 60 do
		pose.grounded = true
		source_pose:OnUpdate(1 / 60)
	end

	local sunk = player.player_avatar.armature:GetBoneMatrix("foot_r").m31
	T(source_pose.ground_sink)["~"](0.03, 0.002)
	player.transform:SetPosition(Vec3(0, 0, 0))

	for _ = 1, 60 do
		pose.grounded = true
		source_pose:OnUpdate(1 / 60)
	end

	T(source_pose.ground_sink)["~"](0, 0.002)
	T(player.player_avatar.armature:GetBoneMatrix("foot_r").m31 - sunk)["~"](0.03, 0.004)
	pose.grounded = false
	player.transform:SetPosition(Vec3(0, 0.03, 0))

	for _ = 1, 60 do
		source_pose:OnUpdate(1 / 60)
	end

	T(source_pose.ground_sink)["~"](0, 0.002)
	player:Remove()
	ground:Remove()
	physics.ResetState()
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("source models without a head or a foot bone still pose, mirror and ragdoll", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	local biped = import("lua/biped.lua")
	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local checked = {}

	for _, path in ipairs({"models/player/zombie_classic.mdl", "models/player/eli.mdl"}) do
		pvars.SetSession("cl_outfit", outfit_source.GetName(path))
		local player = Entity.New{
			transform = {Position = Vec3(0, 0, 0)},
			player_avatar = {},
			character_pose = {},
			ragdoll = {},
		}
		local model

		T.WaitUntil(
			function()
				local outfit = player.player_avatar.outfit
				model = outfit and outfit:GetChildren()[1]
				return model and
					model.animator and
					model.animator:GetRig() and
					model.source_pose and
					player.player_avatar.armature
			end,
			30
		)

		local rig = model.animator:GetRig()
		local missing = {}

		for name in pairs(biped.SourceBones) do
			if not biped.HasBone(rig, name) then missing[#missing + 1] = name end
		end

		checked[path] = missing
		local bones = {}
		biped.ReadBones(rig, bones)

		for name in pairs(biped.SourceBones) do
			T(bones[name] ~= nil)["=="](true)
		end

		player.character_pose.grounded = true

		for _ = 1, 5 do
			model.source_pose:OnUpdate(1 / 60)
		end

		player.player_avatar:SetFirstPerson(true)
		player.player_avatar:SetFirstPerson(false)
		T(player.player_avatar.armature:GetBoneMatrix("head") ~= nil)["=="](true)
		player.ragdoll:ComputePose()
		player:Remove()
	end

	T(table.has_value(checked["models/player/zombie_classic.mdl"], "head") ~= nil)["=="](true)
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("citizen jump clips are added to player models with a matching bind pose only", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	local mdl_decoder = import("lua/model_decoders/mdl.lua")
	local bones = {
		["valvebiped.bip01_pelvis"] = true,
		["valvebiped.bip01_l_thigh"] = true,
		["valvebiped.bip01_l_upperarm"] = true,
	}

	local function is_jump(name)
		return name:starts_with("jump_holding_")
	end

	local function skeleton_of(path)
		local entity = Entity.New{
			transform = {Position = Vec3(0, 0, 0)},
			model = {ModelPath = path},
			animator = {},
		}

		T.WaitUntil(
			function()
				return entity.animator and entity.animator:GetRig() and entity.animator.skeleton
			end,
			30
		)

		return entity.animator.skeleton, entity
	end

	local kleiner, kleiner_entity = skeleton_of("models/player/kleiner.mdl")
	T(mdl_decoder.AddAnimations(kleiner, "models/humans/male_shared", is_jump, bones))["=="](true)
	T(kleiner.ClipsByName.jump_holding_jump.Duration)["~"](0.433, 0.01)
	T(kleiner.ClipsByName.jump_holding_land ~= nil)["=="](true)
	kleiner_entity:Remove()
	local zombie, zombie_entity = skeleton_of("models/player/zombie_classic.mdl")
	T(mdl_decoder.AddAnimations(zombie, "models/humans/male_shared", is_jump, bones))["=="](false)
	T(zombie.ClipsByName.jump_holding_jump)["=="](nil)
	zombie_entity:Remove()
end)

T.Test3D("the source outfit eases its arms into a weapon and between two weapons", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local player = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		player_avatar = {},
		character_pose = {},
		weapon_holder = {},
	}
	local model

	T.WaitUntil(
		function()
			local outfit = player.player_avatar.outfit
			model = outfit and outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				player.player_avatar.armature
		end,
		30
	)

	local pose = player.character_pose

	local function tick(frames)
		for _ = 1, frames do
			pose:OnUpdate(1 / 60)
			model.source_pose:OnUpdate(1 / 60)
		end
	end

	local function hand()
		local m = player.player_avatar.armature:GetBoneMatrix("hand_r")
		return Vec3(m.m30, m.m31, m.m32)
	end

	tick(20)
	local idle = hand()
	pose.ready_time = 1e9
	player.weapon_holder:Give("weapon_pistol")
	tick(6)
	local rising = hand()
	tick(60)
	local held = hand()
	T(idle:Distance(held) > 0.2)["=="](true)
	T(rising:Distance(idle) > 0.02 and rising:Distance(held) > 0.05)["=="](true)
	player.weapon_holder:Equip(player.weapon_holder:Give("weapon_physgun"), "right")
	tick(6)
	local middle = hand()
	T(model.source_pose.prev_r ~= nil)["=="](true)
	tick(60)
	local second = hand()
	T(model.source_pose.prev_r)["=="](nil)
	T(held:Distance(second) > 0.1)["=="](true)
	T(middle:Distance(held) > 0.005 and middle:Distance(second) > 0.02)["=="](true)
	player:Remove()
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("landing from a sprint jump does not raise the weapon arms for a moment", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local player = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		player_avatar = {},
		character_pose = {},
		weapon_holder = {},
	}
	local model

	T.WaitUntil(
		function()
			local outfit = player.player_avatar.outfit
			model = outfit and outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				player.player_avatar.armature
		end,
		30
	)

	local pose = player.character_pose
	player.weapon_holder:Give("weapon_pistol")

	local function step(grounded, vertical)
		player.transform.RenderVelocity = Vec3(0, 0, -10)
		player.transform.RenderVelocityFrame = system.GetFrameNumber()
		pose.grounded = grounded
		pose.vertical_speed = vertical
		pose.forward_speed = 10
		pose:UpdateAirborne()
		pose:UpdateAnimations(1 / 60)
		model.source_pose:OnUpdate(1 / 60)
	end

	for _ = 1, 40 do
		step(true, 0)
	end

	local vertical = 5

	while vertical > -5 do
		vertical = vertical - 9.8 / 60
		step(false, vertical)
	end

	local highest = 0

	for _ = 1, 50 do
		step(true, 0)
		highest = math.max(highest, pose:GetWeight("hold"))
	end

	T(highest)["<"](0.01)
	player:Remove()
	pvars.SetSession("cl_outfit", "outfits/default")
end)

T.Test3D("a swimming player plays the swim clips of its stance instead of falling, faster as it swims faster", function()
	steam.MountSourceGame("gmod")

	if not vfs.IsFile(outfit_source.Model) then
		return T.Unavailable("gmod content not mounted")
	end

	pvars.SetSession("cl_outfit", outfit_source.GetName(outfit_source.Model))
	local player = Entity.New{
		transform = {Position = Vec3(0, 0, 0)},
		player_avatar = {},
		character_pose = {},
		weapon_holder = {},
	}
	local model

	T.WaitUntil(
		function()
			local outfit = player.player_avatar.outfit
			model = outfit and outfit:GetChildren()[1]
			return model and
				model.animator and
				model.animator:GetRig() and
				model.source_pose and
				player.player_avatar.armature
		end,
		30
	)

	local pose = player.character_pose
	local animator = model.animator

	local function step(seconds, swimming, forward, vertical)
		for _ = 1, seconds * 60 do
			pose.swimming = swimming
			pose.grounded = false
			pose.forward_speed = forward
			pose.right_speed = 0
			pose.vertical_speed = vertical

			-- what character_movement's odometer adds while swimming
			if swimming then
				pose.Distance = pose.Distance + math.sqrt(forward * forward + vertical * vertical) / 60
			end

			pose:UpdateAirborne()
			pose:UpdateAnimations(1 / 60)
			model.source_pose:OnUpdate(1 / 60)
			animator:Animate(1 / 60)
		end
	end

	local function cycles(seconds, forward, vertical)
		local travelled, last = 0, animator.time

		for _ = 1, seconds * 60 do
			step(1 / 60, true, forward, vertical)
			local duration = animator.clip.Duration
			travelled = travelled + (animator.time - last + duration * 0.5) % duration - duration * 0.5
			last = animator.time
		end

		return travelled / animator.clip.Duration
	end

	-- sinking into the water at falling speed neither glides nor lands
	step(0.5, false, 0, -6)
	T(pose.airborne)["=="](true)
	step(1, true, 0, 0)
	T(pose.airborne)["=="](false)
	T(pose:GetWeight("land"))["=="](0)
	T(animator:GetSequence())["=="]("swim_idle_all")
	step(1, true, 1.5, 0)
	T(animator:GetSequence())["=="]("swimming_all")
	-- the stroke cycle follows the odometer, faster as the player swims faster
	local slow = cycles(2, 1.5, 0)
	T(slow)[">"](0.5)
	local fast = cycles(2, 4, 0)
	T(fast > slow * 1.5)["=="](true)
	-- swimming straight up is still swimming
	step(1, true, 0, 2)
	T(animator:GetSequence())["=="]("swimming_all")
	T(cycles(2, 0, 2))[">"](0.5)
	pose.ready_time = 1e9
	player.weapon_holder:Give("weapon_pistol")
	step(1, true, 0, 0)
	T(animator:GetSequence())["=="]("swim_idle_pistol")
	step(1, true, 2, 0)
	T(animator:GetSequence())["=="]("swimming_pistol")
	player:Remove()
	pvars.SetSession("cl_outfit", "outfits/default")
end)
