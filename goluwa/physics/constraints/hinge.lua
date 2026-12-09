local Constraint = import("goluwa/physics/constraint.lua")
local rows = import("goluwa/physics/constraint_rows.lua")
local objects = import("goluwa/objects/objects.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local META = objects.CreateTemplate("physics_hinge_constraint")
META.Base = Constraint
local INFINITY = math.huge

function META.New(body_0, body_1, world_anchor, world_axis, config)
	config = config or {}
	local self = META:CreateObject{
		CollideConnected = config.CollideConnected or false,
		BreakForce = config.BreakForce,
		BreakTorque = config.BreakTorque,
		LowerAngle = config.LowerAngle,
		UpperAngle = config.UpperAngle,
		MotorSpeed = config.MotorSpeed or 0,
		MaxMotorTorque = config.MaxMotorTorque or 0,
		NeutralAngle = config.NeutralAngle,
		SpringHertz = config.SpringHertz or 0,
		SpringLimitHertz = config.SpringLimitHertz or 0,
		SpringDamping = config.SpringDamping or 1,
		SpringZone = config.SpringZone or 0.35,
		SpringImpulse = 0,
		Friction = config.Friction or 0,
		Angle = 0,
		RawAngle = 0,
		FrictionImpulse = 0,
		MotorImpulse = 0,
		LowerImpulse = 0,
		UpperImpulse = 0,
		PointImpulse = {0, 0, 0},
		AxisImpulse = {0, 0, 0},
	}
	return self:SetupFrames(body_0, body_1, world_anchor, rows.FrameFromAxis(world_axis))
end

function META:SetLimits(lower, upper)
	self.LowerAngle = lower
	self.UpperAngle = upper
	return self
end

function META:SetSpring(neutral_angle, hertz, limit_hertz, damping, zone)
	self.NeutralAngle = neutral_angle
	self.SpringHertz = hertz
	self.SpringLimitHertz = limit_hertz
	self.SpringDamping = damping
	self.SpringZone = zone
	return self
end

function META:ClearSpring()
	self.NeutralAngle = nil
	self.SpringImpulse = 0
	return self
end

function META:SetMotor(speed, max_torque)
	self.MotorSpeed = speed
	self.MaxMotorTorque = max_torque
	return self
end

function META:SetFriction(torque)
	self.Friction = torque
	return self
end

function META:WarmStart()
	if not self:Prepare() then return end

	local s0, s1 = self.State0, self.State1
	self:GetPoseAngle()
	local point = self.PointImpulse
	local axis = self.AxisImpulse
	local along = self.FrictionImpulse + self.MotorImpulse + self.LowerImpulse - self.UpperImpulse + self.SpringImpulse
	local ax, ay, az = s0.xx * along, s0.xy * along, s0.xz * along
	rows.RemoveAxis(axis, s0.xx, s0.xy, s0.xz)
	rows.WarmStartPoint(s0, s1, point)
	rows.WarmStartAngular(s0, s1, axis)
	rows.Apply(s1, 1, 0, 0, 0, ax, ay, az)
	rows.Apply(s0, -1, 0, 0, 0, ax, ay, az)
	self:AddLinearImpulse(point[1], point[2], point[3])
	self:AddAngularImpulse(axis[1] + ax, axis[2] + ay, axis[3] + az)
end

function META:UpdateAngle(s0, s1)
	local raw = rows.GetTwist(s0, s1)
	local delta = raw - self.RawAngle

	if delta > math.pi then
		delta = delta - 2 * math.pi
	elseif delta < -math.pi then
		delta = delta + 2 * math.pi
	end

	self.RawAngle = raw
	self.Angle = self.Angle + delta
	return self.Angle
end

function META:GetAngle()
	return self:UpdateAngle(self:LoadStates())
end

-- the twist only changes with the loaded pose, later calls in the same pose would add a zero delta
function META:GetPoseAngle()
	if self.AnglePose ~= self.LoadedPose then
		self.AnglePose = self.LoadedPose
		self:UpdateAngle(self.State0, self.State1)
	end

	return self.Angle
end

function META:GetAxisError()
	local s0, s1 = self:LoadStates()
	local ex = s0.xy * s1.xz - s0.xz * s1.xy
	local ey = s0.xz * s1.xx - s0.xx * s1.xz
	local ez = s0.xx * s1.xy - s0.xy * s1.xx
	return math.sqrt(ex * ex + ey * ey + ez * ez)
end

function META:Solve(dt, relax, joint_bias_rate, joint_impulse_scale)
	trace_break()

	if not self:Prepare() then return end

	if self.Friction > 0 then
		local limit = self.Friction * dt
		local before = self.FrictionImpulse
		self.FrictionImpulse = rows.AngularRow(
			self.State0,
			self.State1,
			self.State0.xx,
			self.State0.xy,
			self.State0.xz,
			0,
			0,
			1,
			0,
			before,
			-limit,
			limit
		)
		local delta = self.FrictionImpulse - before
		self:AddAngularImpulse(self.State0.xx * delta, self.State0.xy * delta, self.State0.xz * delta)
	end

	if self.MaxMotorTorque > 0 then
		local limit = self.MaxMotorTorque * dt
		local before = self.MotorImpulse
		self.MotorImpulse = rows.AngularRow(
			self.State0,
			self.State1,
			self.State0.xx,
			self.State0.xy,
			self.State0.xz,
			self.MotorSpeed,
			0,
			1,
			0,
			before,
			-limit,
			limit
		)
		local delta = self.MotorImpulse - before
		self:AddAngularImpulse(self.State0.xx * delta, self.State0.xy * delta, self.State0.xz * delta)
	end

	if self.NeutralAngle then
		local before = self.SpringImpulse
		self.SpringImpulse = rows.SpringRow(
			self.State0,
			self.State1,
			self.State0.xx,
			self.State0.xy,
			self.State0.xz,
			self:GetPoseAngle(),
			self.NeutralAngle,
			self.LowerAngle,
			self.UpperAngle,
			dt,
			relax,
			self.SpringHertz,
			self.SpringLimitHertz,
			self.SpringDamping,
			self.SpringZone,
			before
		)
		local delta = self.SpringImpulse - before
		self:AddAngularImpulse(self.State0.xx * delta, self.State0.xy * delta, self.State0.xz * delta)
	end

	trace_break()

	if self.LowerAngle or self.UpperAngle then
		local angle = self:GetPoseAngle()

		if self.LowerAngle then
			local bias, scale, impulse_scale = rows.GetLimitSoftness(
				angle - self.LowerAngle,
				dt,
				relax,
				joint_bias_rate,
				1 - joint_impulse_scale,
				joint_impulse_scale,
				relax and
					0 or
					rows.GetPreSolveAngularSpeed(self.State0, self.State1, self.State0.xx, self.State0.xy, self.State0.xz)
			)
			local before = self.LowerImpulse
			self.LowerImpulse = rows.AngularRow(
				self.State0,
				self.State1,
				self.State0.xx,
				self.State0.xy,
				self.State0.xz,
				0,
				bias,
				scale,
				impulse_scale,
				before,
				0,
				INFINITY
			)
			local delta = self.LowerImpulse - before
			self:AddAngularImpulse(self.State0.xx * delta, self.State0.xy * delta, self.State0.xz * delta)
		end

		if self.UpperAngle then
			local bias, scale, impulse_scale = rows.GetLimitSoftness(
				self.UpperAngle - angle,
				dt,
				relax,
				joint_bias_rate,
				1 - joint_impulse_scale,
				joint_impulse_scale,
				relax and
					0 or
					-rows.GetPreSolveAngularSpeed(self.State0, self.State1, self.State0.xx, self.State0.xy, self.State0.xz)
			)
			local before = self.UpperImpulse
			self.UpperImpulse = rows.AngularRow(
				self.State0,
				self.State1,
				-self.State0.xx,
				-self.State0.xy,
				-self.State0.xz,
				0,
				bias,
				scale,
				impulse_scale,
				before,
				0,
				INFINITY
			)
			local delta = self.UpperImpulse - before
			self:AddAngularImpulse(-self.State0.xx * delta, -self.State0.xy * delta, -self.State0.xz * delta)
		end
	end

	trace_break()
	local lx, ly, lz = rows.SolvePoint(
		self.State0,
		self.State1,
		relax and 0 or joint_bias_rate,
		relax and 1 or 1 - joint_impulse_scale,
		relax and 0 or joint_impulse_scale,
		self.PointImpulse
	)
	self:AddLinearImpulse(lx, ly, lz)
	trace_break()
	lx, ly, lz = rows.SolveAxisAlign(
		self.State0,
		self.State1,
		self.State0.xx,
		self.State0.xy,
		self.State0.xz,
		self.State1.xx,
		self.State1.xy,
		self.State1.xz,
		relax and 0 or joint_bias_rate,
		relax and 1 or 1 - joint_impulse_scale,
		relax and 0 or joint_impulse_scale,
		self.AxisImpulse
	)
	self:AddAngularImpulse(lx, ly, lz)
end

return META:Register()
