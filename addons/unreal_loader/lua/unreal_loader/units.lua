local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local planet = import("goluwa/planet.lua")
local units = {}
units.SCALE = 0.01

function units.ToEngine(x, y, z)
	return Vec3(y, z, -x)
end

function units.PositionToEngine(x, y, z)
	local position = Vec3(y, z, -x) * units.SCALE
	position.y = position.y - planet.GetDrop(position.x, position.z)
	return position
end

function units.RotatorAxes(pitch, yaw, roll)
	local sp, cp = math.sin(math.rad(pitch)), math.cos(math.rad(pitch))
	local sy, cy = math.sin(math.rad(yaw)), math.cos(math.rad(yaw))
	local sr, cr = math.sin(math.rad(roll)), math.cos(math.rad(roll))
	return {cp * cy, cp * sy, sp},
	{sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp},
	{-(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp}
end

function units.QuatAxes(x, y, z, w)
	local x2, y2, z2 = x + x, y + y, z + z
	local xx, xy, xz = x * x2, x * y2, x * z2
	local yy, yz, zz = y * y2, y * z2, z * z2
	local wx, wy, wz = w * x2, w * y2, w * z2
	return {1 - (yy + zz), xy + wz, xz - wy},
	{xy - wz, 1 - (xx + zz), yz + wx},
	{xz + wy, yz - wx, 1 - (xx + yy)}
end

function units.MakeTransform(location, axes, scale)
	local x, y, z = axes[1], axes[2], axes[3]
	return {
		{x[1] * scale[1], x[2] * scale[1], x[3] * scale[1]},
		{y[1] * scale[2], y[2] * scale[2], y[3] * scale[2]},
		{z[1] * scale[3], z[2] * scale[3], z[3] * scale[3]},
		{location[1], location[2], location[3]},
	}
end

function units.Multiply(a, b)
	local out = {}

	for i = 1, 4 do
		local r = a[i]
		local w = i == 4 and 1 or 0
		out[i] = {
			r[1] * b[1][1] + r[2] * b[2][1] + r[3] * b[3][1] + w * b[4][1],
			r[1] * b[1][2] + r[2] * b[2][2] + r[3] * b[3][2] + w * b[4][2],
			r[1] * b[1][3] + r[2] * b[2][3] + r[3] * b[3][3] + w * b[4][3],
		}
	end

	return out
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
