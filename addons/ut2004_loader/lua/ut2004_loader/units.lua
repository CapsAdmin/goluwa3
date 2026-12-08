local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local planet = import("goluwa/planet.lua")
local units = {}
-- Epic: an unreal unit is 2 cm in the Unreal Tournament games, which makes UT2004's 88 unit tall pawn 1.76 m
units.SCALE = 0.02
units.ROTATOR_TO_RADIANS = math.pi * 2 / 65536

function units.ToEngine(x, y, z)
	return Vec3(y, z, -x)
end

function units.PositionToEngine(x, y, z)
	local position = Vec3(y, z, -x) * units.SCALE
	position.y = position.y - planet.GetDrop(position.x, position.z)
	return position
end

function units.RotatorAxes(rotator)
	local k = units.ROTATOR_TO_RADIANS
	local pitch, yaw, roll = rotator.pitch * k, rotator.yaw * k, rotator.roll * k
	local sp, cp = math.sin(pitch), math.cos(pitch)
	local sy, cy = math.sin(yaw), math.cos(yaw)
	local sr, cr = math.sin(roll), math.cos(roll)
	return {cp * cy, cp * sy, sp},
	{sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp},
	{-(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp}
end

-- an actor's local to world: -PrePivot, then scale, rotation and location, rows are the axes and the origin
function units.ActorTransform(props)
	local location = props.Location or {x = 0, y = 0, z = 0}
	local rotation = props.Rotation or {pitch = 0, yaw = 0, roll = 0}
	local draw_scale = props.DrawScale or 1
	local scale_3d = props.DrawScale3D or {x = 1, y = 1, z = 1}
	local pivot = props.PrePivot or {x = 0, y = 0, z = 0}
	local x, y, z = units.RotatorAxes(rotation)
	local sx, sy, sz = scale_3d.x * draw_scale, scale_3d.y * draw_scale, scale_3d.z * draw_scale
	local m = {
		{x[1] * sx, x[2] * sx, x[3] * sx},
		{y[1] * sy, y[2] * sy, y[3] * sy},
		{z[1] * sz, z[2] * sz, z[3] * sz},
	}
	m[4] = {
		location.x - (
			pivot.x * m[1][1] + pivot.y * m[2][1] + pivot.z * m[3][1]
		),
		location.y - (
			pivot.x * m[1][2] + pivot.y * m[2][2] + pivot.z * m[3][2]
		),
		location.z - (
			pivot.x * m[1][3] + pivot.y * m[2][3] + pivot.z * m[3][3]
		),
	}
	return m
end

function units.TransformPoint(m, x, y, z)
	return x * m[1][1] + y * m[2][1] + z * m[3][1] + m[4][1],
	x * m[1][2] + y * m[2][2] + z * m[3][2] + m[4][2],
	x * m[1][3] + y * m[2][3] + z * m[3][3] + m[4][3]
end

function units.ToEngineTransform(m)
	local ex = units.ToEngine(m[2][1], m[2][2], m[2][3])
	local ey = units.ToEngine(m[3][1], m[3][2], m[3][3])
	local ez = units.ToEngine(-m[1][1], -m[1][2], -m[1][3])
	local sx, sy, sz = ex:GetLength(), ey:GetLength(), ez:GetLength()

	if ex:GetCross(ey):GetDot(ez) < 0 then sx = -sx end

	local right = math.abs(sx) > 1e-6 and ex / sx or Vec3(1, 0, 0)
	local up = sy > 1e-6 and ey / sy or Vec3(0, 1, 0)
	local back = sz > 1e-6 and ez / sz or Vec3(0, 0, 1)
	local rotation = Matrix44()
	rotation:Identity()
	rotation.m00, rotation.m01, rotation.m02 = right.x, right.y, right.z
	rotation.m10, rotation.m11, rotation.m12 = up.x, up.y, up.z
	rotation.m20, rotation.m21, rotation.m22 = back.x, back.y, back.z
	return {
		position = units.PositionToEngine(m[4][1], m[4][2], m[4][3]),
		rotation = rotation:GetRotation(Quat()):GetNormalized(),
		scale = Vec3(math.abs(sx) > 1e-6 and sx or 1, sy > 1e-6 and sy or 1, sz > 1e-6 and sz or 1),
	}
end

return units
