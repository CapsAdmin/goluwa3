local Ang3 = import("goluwa/structs/ang3.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local structs = import("goluwa/structs/structs.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local META = structs.Template("Quat")
local ffi = require("ffi")
local CTOR
local Matrix44
META.Args = {{"x", "y", "z", "w"}}
structs.AddAllOperators(META)

function QuatDeg3(...)
	return CTOR():SetAngles(Deg3(...))
end

function QuatFromAxis(rad, axis)
	rad = rad * 0.5
	local s = math.sin(rad)
	return CTOR(axis.x * s, axis.y * s, axis.z * s, math.cos(rad))
end

function META:Identity()
	self.x = 0
	self.y = 0
	self.z = 0
	self.w = 1
	return self
end

function META.__mul(a, b)
	if type(b) == "number" then
		return CTOR(a.x * b, a.y * b, a.z * b, a.w * b)
	end

	return META.SetMul(CTOR(), a, b)
end

function META.Mul(a, b)
	return META.SetMul(a, a, b)
end

function META.SetMul(out, a, b)
	local w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
	local x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y
	local y = a.w * b.y + a.y * b.w + a.z * b.x - a.x * b.z
	local z = a.w * b.z + a.z * b.w + a.x * b.y - a.y * b.x
	out.x, out.y, out.z, out.w = x, y, z, w
	return out
end

function META.VecMul(a, b)
	return META.SetVecMul(Vec3(), a, b)
end

function META.SetVecMul(out, a, b)
	local tx = 2 * (a.y * b.z - a.z * b.y)
	local ty = 2 * (a.z * b.x - a.x * b.z)
	local tz = 2 * (a.x * b.y - a.y * b.x)
	out.x = b.x + a.w * tx + (a.y * tz - a.z * ty)
	out.y = b.y + a.w * ty + (a.z * tx - a.x * tz)
	out.z = b.z + a.w * tz + (a.x * ty - a.y * tx)
	return out
end

do
	local BACK_VECTOR = -orientation.FORWARD_VECTOR

	function META.SetRightAxis(out, rotation)
		return META.SetVecMul(out, rotation, orientation.RIGHT_VECTOR)
	end

	function META.SetUpAxis(out, rotation)
		return META.SetVecMul(out, rotation, orientation.UP_VECTOR)
	end

	function META.SetForwardAxis(out, rotation)
		return META.SetVecMul(out, rotation, orientation.FORWARD_VECTOR)
	end

	function META.SetBackAxis(out, rotation)
		return META.SetVecMul(out, rotation, BACK_VECTOR)
	end

	function META:Right()
		return self:VecMul(orientation.RIGHT_VECTOR)
	end

	META.GetRight = META.Right

	function META:Left()
		return self:VecMul(-orientation.RIGHT_VECTOR)
	end

	META.GetLeft = META.Left

	function META:Up()
		return self:VecMul(orientation.UP_VECTOR)
	end

	META.GetUp = META.Up

	function META:Down()
		return self:VecMul(-orientation.UP_VECTOR)
	end

	META.GetDown = META.Down

	function META:Front()
		return self:VecMul(orientation.FORWARD_VECTOR)
	end

	META.GetFront = META.Front

	function META:Back()
		return self:VecMul(BACK_VECTOR)
	end

	META.GetBack = META.Back
	META.Forward = META.Front
	META.GetForward = META.Front
	META.Backward = META.Back
	META.GetBackward = META.Back
end

function META.__div(a, b)
	if type(b) == "number" then
		return CTOR(a.x / b, a.y / b, a.z / b, a.w / b)
	end

	return a:GetConjugated():__div(a:Dot(a))
end

function META:Conjugate()
	self.x = -self.x
	self.y = -self.y
	self.z = -self.z
	return self
end

function META.SetConjugated(out, a)
	out.x, out.y, out.z, out.w = -a.x, -a.y, -a.z, a.w
	return out
end

structs.AddGetFunc(META, "Conjugate", "Conjugated")

function META.Lerp(a, mult, b)
	a.x = (b.x - a.x) * mult + a.x
	a.y = (b.y - a.y) * mult + a.y
	a.z = (b.z - a.z) * mult + a.z
	a.w = (b.w - a.w) * mult + a.w
	return a
end

structs.AddGetFunc(META, "Lerp", "Lerped")

function META.SetInterpolated(out, a, b, t)
	local x, y, z, w = b.x, b.y, b.z, b.w

	if a:Dot(b) < 0 then x, y, z, w = -x, -y, -z, -w end

	out.x, out.y, out.z, out.w = a.x + (x - a.x) * t, a.y + (y - a.y) * t, a.z + (z - a.z) * t, a.w + (w - a.w) * t
	return out:Normalize()
end

function META:Interpolate(other, t)
	return META.SetInterpolated(CTOR(), self, other, t)
end

function META:Dot(vec)
	return self.w * vec.w + self.x * vec.x + self.y * vec.y + self.z * vec.z
end

function META:GetLength()
	return math.sqrt(self:Dot(self))
end

function META:Normalize()
	local len = self:GetLength()

	if len > 0 then
		local div = 1 / len
		self.x = self.x * div
		self.y = self.y * div
		self.z = self.z * div
		self.w = self.w * div
	else
		self:Identity()
	end

	return self
end

structs.AddGetFunc(META, "Normalize", "Normalized")

function META:SetAngles(ang)
	self:Identity()

	if ang.z ~= 0 then
		local fx, fy, fz = (-orientation.FORWARD_VECTOR):Unpack()
		local half = ang.z * 0.5
		local s = math.sin(half)
		local roll_q = CTOR(fx * s, fy * s, fz * s, math.cos(half))
		local result = roll_q * self
		self.x, self.y, self.z, self.w = result.x, result.y, result.z, result.w
	end

	if ang.x ~= 0 then
		local rx, ry, rz = orientation.RIGHT_VECTOR:Unpack()
		local half = ang.x * 0.5
		local s = math.sin(half)
		local pitch_q = CTOR(rx * s, ry * s, rz * s, math.cos(half))
		local result = pitch_q * self
		self.x, self.y, self.z, self.w = result.x, result.y, result.z, result.w
	end

	if ang.y ~= 0 then
		local ux, uy, uz = orientation.UP_VECTOR:Unpack()
		local half = ang.y * 0.5
		local s = math.sin(half)
		local yaw_q = CTOR(ux * s, uy * s, uz * s, math.cos(half))
		local result = yaw_q * self
		self.x, self.y, self.z, self.w = result.x, result.y, result.z, result.w
	end

	return self
end

do
	local function twoaxisrot(r11, r12, r21, r31, r32)
		return Ang3(math.atan2(r11, r12), math.acos(r21), math.atan2(r31, r32))
	end

	local function threeaxisrot(r11, r12, r21, r31, r32)
		return Ang3(math.atan2(r31, r32), math.asin(r21), math.atan2(r11, r12))
	end

	function META.GetAngles(q, seq)
		if not seq then
			local x, y, z, w = q.x, q.y, q.z, q.w
			local sin_pitch = 2.0 * (w * x - y * z)

			-- looking straight up or down, yaw and roll turn about the same axis and the terms below that tell
			-- them apart are both nothing: all of it is yaw then, what is left when the pitch is taken out
			if math.abs(sin_pitch) > 0.999999 then
				local pitch = sin_pitch > 0 and math.pi / 2 or -math.pi / 2
				local yawed = q * CTOR():SetAngles(Ang3(pitch, 0, 0)):GetConjugated()
				return Ang3(pitch, yawed:GetAngles().y, 0)
			end

			local pitch = math.asin(math.max(-1, math.min(1, 2.0 * (w * x - y * z))))
			local yaw = math.atan2(2.0 * (w * y + x * z), w * w - x * x - y * y + z * z)
			local roll = math.atan2(2.0 * (w * z + x * y), w * w - x * x + y * y - z * z)
			return Ang3(pitch, yaw, roll)
		end

		if seq == "zxy" then
			return threeaxisrot(
				2 * (q.x * q.y + q.w * q.z),
				q.w * q.w + q.x * q.x - q.y * q.y - q.z * q.z,
				-2 * (q.x * q.z - q.w * q.y),
				2 * (q.y * q.z + q.w * q.x),
				q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z
			)
		elseif seq == "zyz" then
			return twoaxisrot(
				2 * (q.y * q.z - q.w * q.x),
				2 * (q.x * q.z + q.w * q.y),
				q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z,
				2 * (q.y * q.z + q.w * q.x),
				-2 * (q.x * q.z - q.w * q.y)
			)
		elseif seq == "zxy" then
			return threeaxisrot(
				-2 * (q.x * q.y - q.w * q.z),
				q.w * q.w - q.x * q.x + q.y * q.y - q.z * q.z,
				2 * (q.y * q.z + q.w * q.x),
				-2 * (q.x * q.z - q.w * q.y),
				q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z
			)
		elseif seq == "zxz" then
			return twoaxisrot(
				2 * (q.x * q.z + q.w * q.y),
				-2 * (q.y * q.z - q.w * q.x),
				q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z,
				2 * (q.x * q.z - q.w * q.y),
				2 * (q.y * q.z + q.w * q.x)
			)
		elseif seq == "yxz" then
			return threeaxisrot(
				2 * (q.x * q.z + q.w * q.y),
				q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z,
				-2 * (q.y * q.z - q.w * q.x),
				2 * (q.x * q.y + q.w * q.z),
				q.w * q.w - q.x * q.x + q.y * q.y - q.z * q.z
			)
		elseif seq == "yxy" then
			return twoaxisrot(
				2 * (q.x * q.y - q.w * q.z),
				2 * (q.y * q.z + q.w * q.x),
				q.w * q.w - q.x * q.x + q.y * q.y - q.z * q.z,
				2 * (q.x * q.y + q.w * q.z),
				-2 * (q.y * q.z - q.w * q.x)
			)
		elseif seq == "yzx" then
			return threeaxisrot(
				-2 * (q.x * q.z - q.w * q.y),
				q.w * q.w + q.x * q.x - q.y * q.y - q.z * q.z,
				2 * (q.x * q.y + q.w * q.z),
				-2 * (q.y * q.z - q.w * q.x),
				q.w * q.w - q.x * q.x + q.y * q.y - q.z * q.z
			)
		elseif seq == "yzy" then
			return twoaxisrot(
				2 * (q.y * q.z + q.w * q.x),
				-2 * (q.x * q.y - q.w * q.z),
				q.w * q.w - q.x * q.x + q.y * q.y - q.z * q.z,
				2 * (q.y * q.z - q.w * q.x),
				2 * (q.x * q.y + q.w * q.z)
			)
		elseif seq == "xyz" then
			return threeaxisrot(
				-2 * (q.y * q.z - q.w * q.x),
				q.w * q.w - q.x * q.x - q.y * q.y + q.z * q.z,
				2 * (q.x * q.z + q.w * q.y),
				-2 * (q.x * q.y - q.w * q.z),
				q.w * q.w + q.x * q.x - q.y * q.y - q.z * q.z
			)
		elseif seq == "xyx" then
			return twoaxisrot(
				2 * (q.x * q.y + q.w * q.z),
				-2 * (q.x * q.z - q.w * q.y),
				q.w * q.w + q.x * q.x - q.y * q.y - q.z * q.z,
				2 * (q.x * q.y - q.w * q.z),
				2 * (q.x * q.z + q.w * q.y)
			)
		elseif seq == "xzy" then
			return threeaxisrot(
				2 * (q.y * q.z + q.w * q.x),
				q.w * q.w - q.x * q.x + q.y * q.y - q.z * q.z,
				-2 * (q.x * q.y - q.w * q.z),
				2 * (q.x * q.z + q.w * q.y),
				q.w * q.w + q.x * q.x - q.y * q.y - q.z * q.z
			)
		elseif seq == "xzx" then
			return twoaxisrot(
				2 * (q.x * q.z - q.w * q.y),
				2 * (q.x * q.y + q.w * q.z),
				q.w * q.w + q.x * q.x - q.y * q.y - q.z * q.z,
				2 * (q.x * q.z + q.w * q.y),
				-2 * (q.x * q.y - q.w * q.z)
			)
		end
	end
end

function META:GetMatrix()
	local m = Matrix44()
	local xx = self.x * self.x
	local xy = self.x * self.y
	local xz = self.x * self.z
	local xw = self.x * self.w
	local yy = self.y * self.y
	local yz = self.y * self.z
	local yw = self.y * self.w
	local zz = self.z * self.z
	local zw = self.z * self.w
	m.m00 = 1 - 2 * (yy + zz)
	m.m01 = 2 * (xy + zw)
	m.m02 = 2 * (xz - yw)
	m.m03 = 0
	m.m10 = 2 * (xy - zw)
	m.m11 = 1 - 2 * (xx + zz)
	m.m12 = 2 * (yz + xw)
	m.m13 = 0
	m.m20 = 2 * (xz + yw)
	m.m21 = 2 * (yz - xw)
	m.m22 = 1 - 2 * (xx + yy)
	m.m23 = 0
	m.m30 = 0
	m.m31 = 0
	m.m32 = 0
	m.m33 = 1
	return m
end

function META:SetLookDirection(direction, up)
	up = up or orientation.UP_VECTOR
	local forward = orientation.FORWARD_VECTOR
	local dot = forward:Dot(direction)

	if dot < -0.999999 then
		self.x, self.y, self.z, self.w = up.x, up.y, up.z, 0
	else
		self.x = forward.y * direction.z - forward.z * direction.y
		self.y = forward.z * direction.x - forward.x * direction.z
		self.z = forward.x * direction.y - forward.y * direction.x
		self.w = 1 + dot
		self:Normalize()
	end

	local up_dot = up:Dot(direction)
	local tx, ty, tz = up.x - direction.x * up_dot,
	up.y - direction.y * up_dot,
	up.z - direction.z * up_dot
	local target_length = math.sqrt(tx * tx + ty * ty + tz * tz)

	if target_length < 1e-6 then return self end

	tx, ty, tz = tx / target_length, ty / target_length, tz / target_length
	local current = self:VecMul(orientation.UP_VECTOR)
	local cx = current.y * tz - current.z * ty
	local cy = current.z * tx - current.x * tz
	local cz = current.x * ty - current.y * tx
	local angle = math.atan2(
		direction.x * cx + direction.y * cy + direction.z * cz,
		current.x * tx + current.y * ty + current.z * tz
	)
	local roll = QuatFromAxis(angle, direction)
	local result = roll * self
	self.x, self.y, self.z, self.w = result.x, result.y, result.z, result.w
	return self
end

function META:Rotate(angle, x, y, z)
	if angle == 0 then return self end

	local mag = math.sqrt(x * x + y * y + z * z)

	if mag <= 1.0e-4 then return self end

	x = x / mag
	y = y / mag
	z = z / mag
	local half_angle = angle * 0.5
	local s = math.sin(half_angle)
	local rotation = CTOR(x * s, y * s, z * s, math.cos(half_angle))
	local result = self * rotation
	self.x = result.x
	self.y = result.y
	self.z = result.z
	self.w = result.w
	return self
end

function META:RotatePitch(angle)
	local x, y, z = orientation.RIGHT_VECTOR:Unpack()
	return self:Rotate(angle, x, y, z)
end

function META:RotateYaw(angle)
	local x, y, z = orientation.UP_VECTOR:Unpack()
	return self:Rotate(angle, x, y, z)
end

function META:RotateRoll(angle)
	local x, y, z = (-orientation.FORWARD_VECTOR):Unpack()
	return self:Rotate(angle, x, y, z)
end

CTOR = structs.Register(META)
import.loaded["goluwa/structs/quat.lua"] = CTOR
Matrix44 = import("goluwa/structs/matrix44.lua")
return CTOR
