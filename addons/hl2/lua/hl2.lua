local new_event = import("goluwa/network/replicated_event.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local damage = import("lua/damage.lua")
local explosions = import("lua/explosions.lua")
local grenade_effects = import("lua/grenade_effects.lua")
local model_replacements = import("lua/model_replacements.lua")
local bullets = import("lua/bullets.lua")
local hl2 = {}
hl2.GAMES = {220, "gmod"}
hl2.BACKWARD_Z = Quat(0, 0, 0, 1)
hl2.FORWARD_Z = Quat(0, 1, 0, 0)
hl2.GetEye = bullets.GetEye

function hl2.Model(key, path, position, rotation, scale)
	model_replacements.Register(
		key,
		{
			Game = hl2.GAMES,
			Path = path,
			Position = position,
			Rotation = rotation,
			Scale = Vec3(scale or 1, scale or 1, scale or 1),
		}
	)
end

do
	local aim_pose = import("lua/aim_pose.lua")
	local HAND = "valvebiped.bip01_r_hand"
	local IN_GRIP = Quat(0, 0, 1, 0)

	-- the hand that holds the model, in the model as it is drawn
	local function find_hand(path)
		local mdl = import("lua/model_decoders/mdl.lua")
		path = path:gsub("%.mdl$", "")
		local rotation, position, name = mdl.GetSingleBone(path)

		if name then
			assert(name:lower() == HAND, path .. " is not held by its bone " .. name)
			return rotation, position
		end

		local skeleton = mdl.LoadDrawnSkeleton(path)
		local bone = assert(skeleton:GetBoneIndex(HAND), path .. " has no bone for the hand that holds it")
		local bind = skeleton.BindLocal
		local rotation, position = Quat(0, 0, 0, 1), Vec3()

		while bone >= 0 do
			local o = bone * 7
			local parent = Quat(bind[o + 3], bind[o + 4], bind[o + 5], bind[o + 6])
			position = parent:VecMul(position) + Vec3(bind[o], bind[o + 1], bind[o + 2])
			rotation = parent * rotation
			bone = skeleton.parents[bone]
		end

		return rotation, position
	end

	-- a weapon's world model has the bone of the hand that holds it, which places it in the hand of the holder. With a
	-- barrel (the rotation that points it along -z) that is kept on the aim and the hand is turned to hold it. Without
	-- one the hand stays on the aim and the model is turned to how it is held
	function hl2.HeldModel(key, path, barrel)
		model_replacements.Register(
			key,
			{
				Game = hl2.GAMES,
				Path = path,
				Scale = Vec3(1, 1, 1),
				Fit = function(entry)
					local bone_rotation, bone_position = find_hand(path)
					local rotation = barrel or IN_GRIP * bone_rotation:GetConjugated()
					local hand = rotation * bone_rotation
					entry.Rotation = rotation
					entry.Position = (hand:VecMul(aim_pose.PalmOffset) + rotation:VecMul(bone_position)) * -1
					entry.HandTurn = barrel and IN_GRIP:GetConjugated() * hand or nil
				end,
			}
		)
	end
end

function hl2.AttachModel(owner, key, fallback)
	if not RENDER_3D then return end

	local entry = model_replacements.Get(key)
	local child = Entity.New{Name = key, Parent = owner, transform = {}}
	child:SetTransient(true)

	if entry then
		child.transform:SetPosition(entry.Position)
		child.transform:SetRotation(entry.Rotation)
		child.transform:SetScale(entry.Scale)
		child:AddComponent("model", {ModelPath = entry.Path})
	else
		child:AddComponent("model", fallback)
	end

	return child
end

function hl2.Explode(info)
	local position, normal = explosions.FindGround(info.Position, info.Inflictor)

	if info.Normal then position, normal = info.Position, info.Normal end

	explosions.Blast{
		Position = position,
		Attacker = info.Attacker,
		Inflictor = info.Inflictor,
		Damage = info.Damage,
		Radius = info.Radius,
		Impulse = info.Impulse or 8,
	}
	grenade_effects.ExplodeSmall(position, normal, info.Size or 2.2)
end

do
	local Color = import("goluwa/structs/color.lua")
	local BALL_COLOR = Color(0.55, 0.75, 1, 1)
	local clips

	local function visual_enabled()
		return RENDER_3D and import("goluwa/render/render.lua").IsInitialized()
	end

	local function init()
		if clips then return end

		clips = import("goluwa/render3d/animation/clips.lua")
		clips.Define(
			"hl2_ball_explode",
			{
				Duration = 0.6,
				Tracks = {
					flash = {{0, 1, "outQuart"}, {0.5, 0}},
					shock = {{0, 0.1, "outQuart"}, {0.6, 1.6}},
					shock_fade = {{0, 1, "outQuad"}, {0.6, 0}},
				},
				Bursts = {
					hl2_ball_sparks = {
						Spread = 180,
						Speed = {3, 12},
						Lifetime = {0.2, 0.6},
						Size = {Keys = {{0, 0.02}, {1, 0}}},
						Drag = 1,
						GravityScale = 0.3,
						Sparkle = 1,
						Lit = false,
						Collision = "none",
						MaxParticles = 256,
						Emissive = 4e5,
						Color = {Keys = {{0, Color(0.8, 0.9, 1, 1)}, {1, Color(0.3, 0.5, 1, 0)}}},
					},
				},
				Events = {
					{0, Burst = "hl2_ball_sparks", Count = 80, Direction = "normal"},
					{
						0,
						function(p)
							import("goluwa/render3d/vfx/vfx.lua").Flash(p.position, BALL_COLOR, 30000, 0.5, {Range = 10})
							import("goluwa/render3d/post/screen_fields.lua").Add{
								Position = p.position,
								Duration = 0.5,
								Radius = 3,
								Thickness = 0.3,
								Blur = 20,
								Ring = 0.03,
								Aberration = 6,
							}
						end,
					},
				},
				Layers = {
					{
						Type = "sprite",
						Texture = "flare",
						Radius = 1.2,
						Brightness = 30,
						Alpha = "flash",
					},
					{
						Type = "sprite",
						Texture = "ring",
						Radius = "shock",
						Brightness = 8,
						Alpha = "shock_fade",
					},
				},
			}
		)
	end

	hl2.BallExplode = new_event(
		"hl2_ball_explode",
		function(position)
			init()
			clips.Play(
				"hl2_ball_explode",
				{position = position:Copy(), normal = Vec3(0, 1, 0), color = BALL_COLOR}
			)
		end,
		visual_enabled
	)
end

function hl2.Launch(caster, weapon, origin, velocity, values)
	local entity = Entity.New{
		Name = "hl2_" .. values.Kind,
		transform = {Position = origin, Rotation = Quat():SetLookDirection(velocity:GetNormalized())},
		hl2_projectile = values,
		network = SERVER and {} or nil,
	}
	entity.hl2_projectile:Launch(caster, weapon, velocity)
	return entity
end

function hl2.GetLaunchOrigin(character, aim, forward_offset)
	return hl2.GetEye(character) + aim:GetForward() * (
			forward_offset or
			0.6
		) + aim:GetRight() * 0.15 - aim:GetUp() * 0.12
end

function hl2.DealHit(hit, info)
	if not network.HasAuthority() then return end

	local victim, multiplier

	if hit.entity then victim, multiplier = damage.GetVictim(hit.entity) end

	if victim and victim.health then
		info.Damage = info.Damage * multiplier
		info.Position = hit.point
		info.Normal = hit.normal
		info.Part = hit.entity.ragdoll_part and hit.entity.ragdoll_part.Group
		damage.Deal(victim, info)
		return victim
	end
end

function hl2.GetDynamicBody(hit)
	local body = hit.rigid_body or (hit.entity and hit.entity.rigid_body)
	return body and body:IsDynamic() and body or nil
end

return hl2
