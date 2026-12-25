local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local actors = import("lua/actors.lua")
local character_scale = import("lua/character_scale.lua")
local camera_shots = {}
camera_shots.Battle = "battle"
-- seconds the camera takes to get to a shot whose key has no Blend of its own, 0 cuts
camera_shots.BlendTime = 0.6
camera_shots.Shots = {
	attacker_face = {Anchor = "face", Offset = {1, -0.35, 0.03}, Look = "face", Fov = 30},
	hero_low = {Anchor = "feet", Offset = {1.4, 0.9, 0.12}, Look = "face", Fov = 55},
}
camera_shots.NoAim = {0, 0}
local FACE_HEIGHT = 0.65
local MAX_PITCH = math.rad(89)

function camera_shots.Sample(keys, phase)
	local index = 0

	for i = 1, #keys do
		if keys[i][1] > phase then break end

		index = i
	end

	return index, keys[index] and keys[index][2]
end

do
	local face_world = Matrix44()

	function camera_shots.GetFace(entity)
		local agent = entity.ai_controller
		local bone = agent and agent:GetFaceBone()
		local matrix

		if bone then
			matrix = entity.animator:GetBoneMatrix(bone)
		else
			local armature = entity.armature
			matrix = armature and armature:GetBoneMatrix("mouth")
		end

		if not matrix then
			return actors.GetCenter(entity) + Vec3(0, FACE_HEIGHT * character_scale.Get(entity), 0)
		end

		matrix:GetMultiplied(entity.transform:GetWorldMatrix(), face_world)
		return Vec3(face_world:GetTranslation())
	end
end

local function get_point(part, attacker)
	if part == "face" then return camera_shots.GetFace(attacker) end

	return attacker.transform:GetPosition():Copy()
end

-- a key of a move names a shot and can have an Offset, an Aim, a Fov and a Roll of its own instead. The offset is forward,
-- right and up from the anchor, for a character of the reference size, and the aim is how many degrees the camera is
-- turned left and up from looking straight at what it looks at. Roll is how many degrees it leans left
function camera_shots.GetValues(key)
	local shot = camera_shots.Shots[key[2]]
	return key.Offset or shot.Offset,
	key.Aim or camera_shots.NoAim,
	key.Fov or shot.Fov,
	key.Roll or 0
end

local function get_angles(direction)
	return math.atan2(-direction.x, -direction.z),
	math.atan2(direction.y, math.sqrt(direction.x * direction.x + direction.z * direction.z))
end

-- returns where the camera is, the point it looks at, and its field of view and roll in radians
function camera_shots.Place(key, attacker, forward, right)
	local shot = camera_shots.Shots[key[2]]
	local offset, aim, fov, roll = camera_shots.GetValues(key)
	local scale = character_scale.Get(attacker)
	local origin = get_point(shot.Anchor, attacker) + (
			forward * offset[1] + right * offset[2]
		) * scale
	origin.y = origin.y + offset[3] * scale
	local look = get_point(shot.Look, attacker)

	if aim[1] ~= 0 or aim[2] ~= 0 then
		local direction = look - origin
		local yaw, pitch = get_angles(direction)
		local length = direction:GetLength()
		yaw = yaw + math.rad(aim[1])
		pitch = math.clamp(pitch + math.rad(aim[2]), -MAX_PITCH, MAX_PITCH)
		local flat = math.cos(pitch) * length
		look = origin + Vec3(-math.sin(yaw) * flat, math.sin(pitch) * length, -math.cos(yaw) * flat)
	end

	return origin, look, math.rad(fov), math.rad(roll)
end

do
	local function round(value, decimals)
		local scale = 10 ^ decimals
		return math.floor(value * scale + 0.5) / scale
	end

	-- the other way around: gives the key the camera that is at origin and looks in the direction
	function camera_shots.SetView(key, attacker, forward, right, origin, direction, fov, roll)
		local shot = camera_shots.Shots[key[2]]
		local from = (origin - get_point(shot.Anchor, attacker)) / character_scale.Get(attacker)
		local yaw, pitch = get_angles(direction)
		local look_yaw, look_pitch = get_angles(get_point(shot.Look, attacker) - origin)
		key.Offset = {round(from:GetDot(forward), 3), round(from:GetDot(right), 3), round(from.y, 3)}
		key.Aim = {
			round(math.deg(math.normalizeangle(yaw - look_yaw)), 2),
			round(math.deg(pitch - look_pitch), 2),
		}
		key.Fov = round(math.deg(fov), 1)
		key.Roll = round(math.deg(roll), 1)
	end
end

return camera_shots
