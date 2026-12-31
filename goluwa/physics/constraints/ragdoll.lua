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

	for axis = 1, 3 do
		local along = self.FrictionImpulses[axis] + self.LowerImpulses[axis] - self.UpperImpulses[axis] + self.SpringImpulses[axis]
		local ax, ay, az

		if axis == 1 then
			ax, ay, az = get_twist_axis(s0, s1)
		elseif axis == 2 then
			ax, ay, az = s0.yx, s0.yy, s0.yz
		else
			ax, ay, az = s0.zx, s0.zy, s0.zz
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
			s0.yx,
			s0.yy,
			s0.yz,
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
			s0.zx,
			s0.zy,
			s0.zz,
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
