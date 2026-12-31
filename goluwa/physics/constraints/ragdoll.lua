local Constraint = import("goluwa/physics/constraint.lua")
local rows = import("goluwa/physics/constraint_rows.lua")
local objects = import("goluwa/objects/objects.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local META = objects.CreateTemplate("physics_ragdoll_constraint")
META.Base = Constraint
local INFINITY = math.huge
local LIMIT_KEYS = {
	{"TwistMin", "TwistMax", "TwistFriction"},
	{"SwingYMin", "SwingYMax", "SwingFriction"},
	{"SwingZMin", "SwingZMax", "SwingFriction"},
}

-- the axis the twist turns around: halfway between where the limb points and where it would without any swing
local function get_twist_axis(s0, s1)
	local x, y, z = s0.xx + s1.xx, s0.xy + s1.xy, s0.xz + s1.xz
	local length = math.sqrt(x * x + y * y + z * z)

	if length < 0.1 then return s1.xx, s1.xy, s1.xz end

	return x / length, y / length, z / length
end

-- how much the relative turn around each world axis changes the two swing angles. They are not the axes of the parent once the
-- limb has swung far: around the one it points along by then it only twists
local MIN_SINE = 0.25

local function get_swing_axes(s0, y, z)
	local angle = math.sqrt(y * y + z * z)

	if angle < 1e-4 then return s0.yx, s0.yy, s0.yz, s0.zx, s0.zy, s0.zz end

	local ny, nz = y / angle, z / angle
	local scale = angle / math.max(math.sin(angle), MIN_SINE)
	local across, along = math.cos(angle) * scale, math.sin(angle) * scale
	local yy, yz, yx = ny * ny + nz * nz * across, ny * nz * (1 - across), -nz * along
	local zz, zx = nz * nz + ny * ny * across, ny * along
	return s0.yx * yy + s0.zx * yz + s0.xx * yx,
	s0.yy * yy + s0.zy * yz + s0.xy * yx,
	s0.yz * yy + s0.zz * yz + s0.xz * yx,
	s0.yx * yz + s0.zx * zz + s0.xx * zx,
	s0.yy * yz + s0.zy * zz + s0.xy * zx,
	s0.yz * yz + s0.zz * zz + s0.xz * zx
end

function META.New(body_0, body_1, world_anchor, world_axis, config)
	config = config or {}
	local self = META:CreateObject{
		CollideConnected = config.CollideConnected or false,
		BreakForce = config.BreakForce,
		BreakTorque = config.BreakTorque,
		TwistMin = config.TwistMin,
		TwistMax = config.TwistMax,
		SwingYMin = config.SwingYMin,
		SwingYMax = config.SwingYMax,
		SwingZMin = config.SwingZMin,
		SwingZMax = config.SwingZMax,
		TwistFriction = config.TwistFriction or 0,
		SwingFriction = config.SwingFriction or 0,
		NeutralAngles = config.NeutralAngles,
		SpringHertz = config.SpringHertz or 0,
		SpringLimitHertz = config.SpringLimitHertz or 0,
		SpringDamping = config.SpringDamping or 1,
		SpringZone = config.SpringZone or 0.35,
		SpringImpulses = {0, 0, 0},
		LowerImpulses = {0, 0, 0},
		UpperImpulses = {0, 0, 0},
		FrictionImpulses = {0, 0, 0},
		PointImpulse = {0, 0, 0},
	}
	return self:SetupFrames(body_0, body_1, world_anchor, rows.FrameFromAxis(world_axis))
end

function META:SetSpring(neutral_angles, hertz, limit_hertz, damping, zone)
	self.NeutralAngles = neutral_angles
	self.SpringHertz = hertz
	self.SpringLimitHertz = limit_hertz
	self.SpringDamping = damping
	self.SpringZone = zone
	return self
end

function META:ClearSpring()
	self.NeutralAngles = nil
	self.SpringImpulses = {0, 0, 0}
	return self
end

function META:WarmStart()
	if not self:Prepare() then return end

	local s0, s1 = self.State0, self.State1
	local point = self.PointImpulse
	rows.WarmStartPoint(s0, s1, point)
	self:AddLinearImpulse(point[1], point[2], point[3])
	local _, angle_y, angle_z = rows.GetSwingTwist(s0, s1)
	local yx, yy, yz, zx, zy, zz = get_swing_axes(s0, angle_y, angle_z)

	for axis = 1, 3 do
		local along = self.FrictionImpulses[axis] + self.LowerImpulses[axis] - self.UpperImpulses[axis] + self.SpringImpulses[axis]
		local ax, ay, az

		if axis == 1 then
			ax, ay, az = get_twist_axis(s0, s1)
		elseif axis == 2 then
			ax, ay, az = yx, yy, yz
		else
			ax, ay, az = zx, zy, zz
		end

		ax, ay, az = ax * along, ay * along, az * along
		rows.Apply(s1, 1, 0, 0, 0, ax, ay, az)
		rows.Apply(s0, -1, 0, 0, 0, ax, ay, az)
		self:AddAngularImpulse(ax, ay, az)
	end
end

function META:GetAngles()
	return rows.GetSwingTwist(self:LoadStates())
end

do
	-- each axis is its own trace: unrolled into the constraint loop the three axes and their inlined rows run out of spill slots
	local function solve_axis(
		self,
		s0,
		s1,
		axis,
		ax,
		ay,
		az,
		angle,
		dt,
		relax,
		joint_bias_rate,
		soft_mass_scale,
		joint_impulse_scale
	)
		trace_break()
		local keys = LIMIT_KEYS[axis]
		local friction = self[keys[3]]

		if friction > 0 then
			local limit = friction * dt
			local before = self.FrictionImpulses[axis]
			local after = rows.AngularRow(s0, s1, ax, ay, az, 0, 0, 1, 0, before, -limit, limit)
			self.FrictionImpulses[axis] = after
			self:AddAngularImpulse(ax * (after - before), ay * (after - before), az * (after - before))
		end

		local lower = self[keys[1]]
		local upper = self[keys[2]]
		local neutral = self.NeutralAngles

		if neutral then
			local before = self.SpringImpulses[axis]
			local after = rows.SpringRow(
				s0,
				s1,
				ax,
				ay,
				az,
				angle,
				neutral[axis],
				lower,
				upper,
				dt,
				relax,
				self.SpringHertz,
				self.SpringLimitHertz,
				self.SpringDamping,
				self.SpringZone,
				before
			)
			self.SpringImpulses[axis] = after
			self:AddAngularImpulse(ax * (after - before), ay * (after - before), az * (after - before))
		end

		if lower then
			local bias, scale, impulse_scale = rows.GetLimitSoftness(
				angle - lower,
				dt,
				relax,
				joint_bias_rate,
				soft_mass_scale,
				joint_impulse_scale,
				relax and 0 or rows.GetPreSolveAngularSpeed(s0, s1, ax, ay, az)
			)
			local before = self.LowerImpulses[axis]
			local after = rows.AngularRow(s0, s1, ax, ay, az, 0, bias, scale, impulse_scale, before, 0, INFINITY)
			self.LowerImpulses[axis] = after
			self:AddAngularImpulse(ax * (after - before), ay * (after - before), az * (after - before))
		end

		if upper then
			local bias, scale, impulse_scale = rows.GetLimitSoftness(
				upper - angle,
				dt,
				relax,
				joint_bias_rate,
				soft_mass_scale,
				joint_impulse_scale,
				relax and 0 or -rows.GetPreSolveAngularSpeed(s0, s1, ax, ay, az)
			)
			local before = self.UpperImpulses[axis]
			local after = rows.AngularRow(s0, s1, -ax, -ay, -az, 0, bias, scale, impulse_scale, before, 0, INFINITY)
			self.UpperImpulses[axis] = after
			self:AddAngularImpulse(-ax * (after - before), -ay * (after - before), -az * (after - before))
		end
	end

	function META:Solve(dt, relax, joint_bias_rate, joint_impulse_scale)
		if not self:Prepare() then return end

		local s0, s1 = self.State0, self.State1
		local soft_mass_scale = 1 - joint_impulse_scale
		local angles_0, angles_1, angles_2 = rows.GetSwingTwist(s0, s1)
		local twist_x, twist_y, twist_z = get_twist_axis(s0, s1)
		local yx, yy, yz, zx, zy, zz = get_swing_axes(s0, angles_1, angles_2)
		solve_axis(
			self,
			s0,
			s1,
			1,
			twist_x,
			twist_y,
			twist_z,
			angles_0,
			dt,
			relax,
			joint_bias_rate,
			soft_mass_scale,
			joint_impulse_scale
		)
		solve_axis(
			self,
			s0,
			s1,
			2,
			yx,
			yy,
			yz,
			angles_1,
			dt,
			relax,
			joint_bias_rate,
			soft_mass_scale,
			joint_impulse_scale
		)
		solve_axis(
			self,
			s0,
			s1,
			3,
			zx,
			zy,
			zz,
			angles_2,
			dt,
			relax,
			joint_bias_rate,
			soft_mass_scale,
			joint_impulse_scale
		)
		trace_break()
		local lx, ly, lz = rows.SolvePoint(
			s0,
			s1,
			relax and 0 or joint_bias_rate,
			relax and 1 or soft_mass_scale,
			relax and 0 or joint_impulse_scale,
			self.PointImpulse
		)
		self:AddLinearImpulse(lx, ly, lz)
	end
end

return META:Register()
