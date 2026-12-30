local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Eyes = objects.CreateTemplate("eyes")
Eyes.Is3D = true
Eyes:StartStorable()
-- the eyes point straight ahead, whoever is near and whatever they are told to look at
Eyes:GetSet("LookAhead", false)
-- how much somebody cries, 0 to 1: the eyes get red, then tears gather along the lids and then the lids and the lashes get wet. Tears that run
-- down the face are not a part of it
Eyes:GetSet("WetEyes", 0, {validate = "number"})
-- what is added to each of those three, -1 to 1, so that there can be one without the others
Eyes:GetSet("TearFilm", 0, {validate = "number"})
Eyes:GetSet("Redness", 0, {validate = "number"})
Eyes:GetSet("WetLids", 0, {validate = "number"})
Eyes:EndStorable()
Eyes:GetSet("LookYaw", 0)
Eyes:GetSet("LookPitch", 0)
Eyes:GetSet("LookTarget", nil)
-- with AutoLook, the entity to look at instead of the nearest one
Eyes:GetSet("LookEntity", nil)
-- the eyes stay as they are, open or shut: those of the dead
Eyes:GetSet("Still", false)
-- how much light blinds them, 0 to 1: they blink more often and do not hold an idle look for long
Eyes:GetSet("Glare", 0)
Eyes:GetSet("Blink", 0)
Eyes:GetSet("AutoBlink", false)
Eyes:GetSet("AutoLook", false)
Eyes:GetSet("LookDistance", 15)
Eyes:GetSet("ViewAngle", math.rad(100))
Eyes.TargetSources = Eyes.TargetSources or {}
local BLINK_DURATION = 0.18
local BLINK_INTERVAL_MIN = 2
local BLINK_INTERVAL_MAX = 6
local SCAN_INTERVAL = 0.5
local MAX_YAW = math.rad(35)
local MAX_PITCH = math.rad(25)
-- the eyes jump, they do not glide: a jump is over in a few hundredths of a second
local FOLLOW_RATE = 45
-- the brows follow the eyes when they look further up than this, all the way at the most they do, and are much slower than them,
-- so a short look does not move them. They also sink a little when the eyes look down
local BROW_FROM = math.rad(6)
local BROW_RATE = 5
local GLANCE_YAW = math.rad(22)
local GLANCE_PITCH = math.rad(8)
-- who is looked at is looked at in one eye, the other and the mouth in turn: right and up from between the
-- eyes in meters, and for how long
local FACE_POINTS = {{-0.032, 0}, {0.032, 0}, {0, -0.07}}
local FIXATION_MIN, FIXATION_MAX = 0.25, 1.3
-- how long somebody holds a look, and looks elsewhere in between: at who they mean to look at, and at whoever
-- happens to be there
local HOLD_MIN, HOLD_MAX = 3, 9
local AWAY_MIN, AWAY_MAX = 0.4, 1.4
local IDLE_HOLD_MIN, IDLE_HOLD_MAX = 1.5, 5
local IDLE_AWAY_MIN, IDLE_AWAY_MAX = 1.5, 6
-- people tend to blink when their eyes jump far
local JUMP_BLINK_CHANCE = 0.4
-- how many seconds earlier than they would somebody who is blinded blinks, and looks away
local GLARE_BLINK = 2.5
local GLARE_HOLD = 3
-- the same for a mood in which they blink more, and how many times longer somebody holds a look who stares, or looks away who avoids it
local MOOD_BLINK = 2
local MOOD_AWAY = 4
local MOVE_EPSILON = 1e-4
local candidates = {}
local up_offset = Vec3(0, 1.6, 0)

local function rotate_by_skin(m, o, x, y, z)
	return m[o] * x + m[o + 1] * y + m[o + 2] * z,
	m[o + 4] * x + m[o + 5] * y + m[o + 6] * z,
	m[o + 8] * x + m[o + 9] * y + m[o + 10] * z
end

function Eyes.AddTargetSource(source)
	Eyes.TargetSources[#Eyes.TargetSources + 1] = source
end

function Eyes.GetTargetPosition(entity)
	local animator = entity.animator
	local rig = animator and animator.rig

	if entity.eyes and rig and rig.skeleton.Eyes then
		local bone = rig.bone_indices[rig.skeleton.Eyes[1].name] * 12
		local world = rig.world
		return entity.transform:GetWorldMatrix():TransformVector(Vec3(world[bone + 3], world[bone + 7], world[bone + 11]))
	end

	return entity.transform:GetWorldPosition() + up_offset
end

-- they look ahead for as long as the body is held in its rest pose, without LookAhead being changed by it
function Eyes:SetRest(rest)
	self.rest = rest
end

-- they do not blink on their own while the body is held still
function Eyes:SetHeldOpen(open)
	self.held_open = open
end

function Eyes:IsLookingAhead()
	return self.LookAhead or self.rest or false
end

-- what somebody feels shows in how they look at things. mood is a table or nil, and all in it is 0 when left out:
--	Wet, Red	added to WetEyes and Redness
--	Away		-1 to 1: stares and hardly looks away, or avoids to look at who is there
--	Down		how far down they look when at nobody, in degrees
--	Blink		-1 to 1: blinks less or more often
function Eyes:SetMood(mood)
	self.mood = mood
end

local NO_MOOD = {}

local function get_mood(self, name)
	return (self.mood or NO_MOOD)[name] or 0
end

-- where the eyes are looking, in the world: the LookTarget, or what AutoLook found. nil when at nothing
function Eyes:GetLookPosition()
	if self:IsLookingAhead() then return end

	if self.LookTarget then return self.LookTarget end

	local entity = self:GetWatched()
	return entity and Eyes.GetTargetPosition(entity)
end

-- where the eyes are in the world, the way they look and what is up for the head, as nine numbers. nil without a rig
function Eyes:GetView()
	local animator = self.Owner.animator
	local rig = animator and animator.rig
	local info = rig and rig.skeleton.Eyes
	local angles = self.angles[1]

	if not info or not angles then return end

	local first = info[1]
	local matrices, bones = rig.matrices, rig.world
	local o = rig.skeleton.parents[rig.bone_indices[first.name]] * 12
	local f, u = first.forward, first.up
	local fx, fy, fz = rotate_by_skin(matrices, o, f[1], f[2], f[3])
	local ux, uy, uz = rotate_by_skin(matrices, o, u[1], u[2], u[3])
	local rx, ry, rz = fy * uz - fz * uy, fz * ux - fx * uz, fx * uy - fy * ux
	local cos_pitch = math.cos(angles[2])
	local along, side, up = math.cos(angles[1]) * cos_pitch,
	-math.sin(angles[1]) * cos_pitch,
	math.sin(angles[2])
	local gx, gy, gz = fx * along + rx * side + ux * up,
	fy * along + ry * side + uy * up,
	fz * along + rz * side + uz * up
	local m = self.Owner.transform:GetWorldMatrix()
	local bone = rig.bone_indices[first.name] * 12
	local x, y, z = m:TransformVectorUnpacked(bones[bone + 3], bones[bone + 7], bones[bone + 11])
	local scale = 1 / math.sqrt(m.m00 * m.m00 + m.m01 * m.m01 + m.m02 * m.m02)
	return x,
	y,
	z,
	(gx * m.m00 + gy * m.m10 + gz * m.m20) * scale,
	(gx * m.m01 + gy * m.m11 + gz * m.m21) * scale,
	(gx * m.m02 + gy * m.m12 + gz * m.m22) * scale,
	(ux * m.m00 + uy * m.m10 + uz * m.m20) * scale,
	(ux * m.m01 + uy * m.m11 + uz * m.m21) * scale,
	(ux * m.m02 + uy * m.m12 + uz * m.m22) * scale
end

-- how far the eyes are turned in the head, yaw to the left and pitch up in radians, while they are on somebody. nil
-- while they look elsewhere
function Eyes:GetWatchAngles()
	local right, left = self.angles[1], self.angles[2]

	if self.away or self.LookTarget or not right or not self:GetWatched() then
		return
	end

	left = left or right
	return (right[1] + left[1]) / 2, (right[2] + left[2]) / 2
end

-- who AutoLook has them look at
function Eyes:GetWatched()
	if self:IsLookingAhead() then return end

	local entity = self.LookEntity

	if entity and entity:IsValid() then return entity end

	entity = self.auto_target

	if entity and entity:IsValid() then return entity end
end

function Eyes:Initialize()
	self.blink_time = nil
	self.clock = 0
	self.next_blink = BLINK_INTERVAL_MIN
	self.next_scan = math.random() * SCAN_INTERVAL
	self.next_glance = 0
	self.glance_yaw, self.glance_pitch = 0, 0
	self.glancing = false
	self.away = false
	self.hold_until = 0
	self.face_point = FACE_POINTS[1]
	self.angles = {}
end

function Eyes:OnAnimatorBind(skeleton)
	if not RENDER_3D or not skeleton.Eyes or (self.socket and self.socket:IsValid()) then
		return
	end

	-- the mesh of its face goes on behind the lids
	if skeleton.Eyes[1].is_closed then return end

	local visual = self.Owner.visual
	local polygon, face = import("goluwa/render3d/animation/eye_socket.lua").Get(visual, skeleton)

	if polygon then
		self.socket = visual:AddModelPrimitive(polygon, {material = face:GetMaterial()})
		self.face = face
		self.face_texture = nil
	end
end

-- the flesh between the lids and the eyeballs takes its color from the texture of the face
function Eyes:UpdateSocket()
	if not self.socket or not self.socket:IsValid() or not self.face:IsValid() then
		return
	end

	local material = self.face:GetMaterial()
	local texture = material and material:GetAlbedoTexture()

	if not texture or texture == self.face_texture then return end

	self.face_texture = texture
	self.socket:SetMaterial(import("goluwa/render3d/animation/eye_socket.lua").GetMaterial(material))
end

function Eyes:GetAutoBlinkAmount(dt)
	if self.blink_time then
		self.blink_time = self.blink_time + dt

		if self.blink_time >= BLINK_DURATION then
			self.blink_time = nil
			self.next_blink = self.clock + math.random(BLINK_INTERVAL_MIN * 100, BLINK_INTERVAL_MAX * 100) / 100
			return 0
		end

		return math.sin(self.blink_time / BLINK_DURATION * math.pi)
	end

	if
		self.clock >= self.next_blink - self.Glare * GLARE_BLINK - get_mood(self, "Blink") * MOOD_BLINK
	then
		self.blink_time = 0
	end

	return 0
end

-- from where the eyes are, along the way the face points
function Eyes:ScanTargets(ox, oy, oz, forward_x, forward_y, forward_z)
	local best, best_distance = nil, self.LookDistance
	local cos_view = math.cos(self.ViewAngle)
	local count = 0

	for _, source in ipairs(Eyes.TargetSources) do
		count = source(candidates, count)
	end

	for i = 1, count do
		local entity = candidates[i]
		candidates[i] = nil

		if entity ~= self.Owner and entity:IsValid() then
			local position = Eyes.GetTargetPosition(entity)
			local dx, dy, dz = position.x - ox, position.y - oy, position.z - oz
			local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

			if
				distance < best_distance and
				distance > 0.05 and
				(
					dx * forward_x + dy * forward_y + dz * forward_z
				) / distance > cos_view
			then
				best, best_distance = entity, distance
			end
		end
	end

	self.auto_target = best
end

local function between(min, max)
	return min + math.random() * (max - min)
end

function Eyes:Glance(duration)
	self.glancing = true
	self.glance_yaw = (math.random() * 2 - 1) * GLANCE_YAW
	self.glance_pitch = (math.random() * 2 - 1) * GLANCE_PITCH
	self.next_glance = self.clock + duration

	if self.AutoBlink and not self.blink_time and math.random() < JUMP_BLINK_CHANCE then
		self.blink_time = 0
	end
end

function Eyes:StopGlance()
	self.glancing = false
	self.glance_yaw, self.glance_pitch = 0, 0
end

-- where the eyes jump to next. watched is who they look at, if anybody
function Eyes:UpdateGlance(watched)
	-- somebody new is looked at at once
	if watched ~= self.watched then
		self.watched = watched
		self.away = false
		self:StopGlance()
		self.next_glance = self.clock + between(FIXATION_MIN, FIXATION_MAX)
		self.hold_until = self.clock + between(HOLD_MIN, HOLD_MAX)
	end

	if self.clock < self.next_glance then return end

	if not watched then
		if self.glancing then
			self:StopGlance()
			self.next_glance = self.clock + between(1, 4)
		else
			self:Glance(between(0.4, 1.6))
		end

		return
	end

	local meant = watched == self.LookEntity
	local longer_away = MOOD_AWAY ^ get_mood(self, "Away")

	if self.away then
		-- an idle look away is long enough to look at several things
		if self.clock < self.away_until then
			self:Glance(math.min(between(0.4, 1.6), self.away_until - self.clock))
			return
		end

		self.away = false
		self:StopGlance()
		self.hold_until = self.clock + (
				meant and
				between(HOLD_MIN, HOLD_MAX) or
				between(IDLE_HOLD_MIN, IDLE_HOLD_MAX)
			) / longer_away
	elseif self.clock >= self.hold_until - (meant and 0 or self.Glare * GLARE_HOLD) then
		self.away = true
		self.away_until = self.clock + (
				meant and
				between(AWAY_MIN, AWAY_MAX) or
				between(IDLE_AWAY_MIN, IDLE_AWAY_MAX)
			) * longer_away
		self:Glance(math.min(between(0.4, 1.6), self.away_until - self.clock))
		return
	end

	self.face_point = FACE_POINTS[math.random(#FACE_POINTS)]
	self.next_glance = self.clock + between(FIXATION_MIN, FIXATION_MAX)
end

function Eyes:Update(dt)
	self:UpdateSocket()
	local owner = self.Owner
	local animator = owner.animator
	local rig = animator and animator.rig

	if not rig or not rig.skeleton.Eyes then return end

	if self.Still then return end

	self.clock = self.clock + dt
	local blink = self.Blink

	if self.AutoBlink and not self.held_open then
		blink = math.max(blink, self:GetAutoBlinkAmount(dt))
	end

	local visual = owner.visual
	local active = visual and visual.Visible and visual:IsWithinCullDistance()
	local eyes_info = rig.skeleton.Eyes

	if rig ~= self.applied_rig then
		self.applied_rig = rig
		self.applied_blink = nil
		self.angles, self.brows = {}, {}

		for index in ipairs(eyes_info) do
			self.brows[index] = 0
			self.angles[index] = {0, 0}
		end
	end

	if blink ~= self.applied_blink then
		self.applied_blink = blink
		rig:SetBlink(blink)
	end

	if not active then return end

	if rig.dirty then rig:Compute() end

	local world = owner.transform:GetWorldMatrix()
	local inverse = owner.transform:GetWorldMatrixInverse()
	local matrices, bones = rig.matrices, rig.world
	local first = eyes_info[1]
	local head = rig.skeleton.parents[rig.bone_indices[first.name]]
	local head_offset = head * 12
	local ahead = self:IsLookingAhead()
	local manual = not ahead and self.LookTarget or nil
	local auto = self.AutoLook and not manual and not ahead
	local target = manual
	local face_point

	if auto then
		local f = first.forward
		local fx = matrices[head_offset] * f[1] + matrices[head_offset + 1] * f[2] + matrices[head_offset + 2] * f[3]
		local fy = matrices[head_offset + 4] * f[1] + matrices[head_offset + 5] * f[2] + matrices[head_offset + 6] * f[3]
		local fz = matrices[head_offset + 8] * f[1] + matrices[head_offset + 9] * f[2] + matrices[head_offset + 10] * f[3]
		local wx = fx * world.m00 + fy * world.m10 + fz * world.m20
		local wy = fx * world.m01 + fy * world.m11 + fz * world.m21
		local wz = fx * world.m02 + fy * world.m12 + fz * world.m22

		if not self.LookEntity and self.clock >= self.next_scan then
			self.next_scan = self.clock + SCAN_INTERVAL
			local bone = rig.bone_indices[first.name] * 12
			local ox, oy, oz = world:TransformVectorUnpacked(bones[bone + 3], bones[bone + 7], bones[bone + 11])
			self:ScanTargets(ox, oy, oz, wx, wy, wz)
		end

		local watched = self:GetWatched()
		self:UpdateGlance(watched)

		if watched and not self.away then
			target = Eyes.GetTargetPosition(watched)
			face_point = self.face_point
		end
	end

	local follow = 1 - math.exp(-dt * FOLLOW_RATE)
	local glance_yaw, glance_pitch = 0, 0

	if auto then glance_yaw, glance_pitch = self.glance_yaw, self.glance_pitch end

	-- who they look at is where they are, whatever the mood
	if not target and not ahead then
		glance_pitch = glance_pitch - math.rad(get_mood(self, "Down"))
	end

	local tx, ty, tz

	if target then
		tx, ty, tz = inverse:TransformVectorUnpacked(target.x, target.y, target.z)
	end

	for index, eye in ipairs(eyes_info) do
		local bone = rig.bone_indices[eye.name] * 12
		local goal_yaw, goal_pitch = 0, 0

		if not ahead then
			goal_yaw, goal_pitch = math.rad(self.LookYaw), math.rad(self.LookPitch)
		end

		if target then
			local dx, dy, dz = tx - bones[bone + 3], ty - bones[bone + 7], tz - bones[bone + 11]
			local length = math.sqrt(dx * dx + dy * dy + dz * dz)

			if length > 0.01 then
				dx, dy, dz = dx / length, dy / length, dz / length
				local f, u = eye.forward, eye.up
				local rx, ry, rz = f[2] * u[3] - f[3] * u[2], f[3] * u[1] - f[1] * u[3], f[1] * u[2] - f[2] * u[1]
				local ho = head_offset
				local ax, ay, az = rotate_by_skin(matrices, ho, f[1], f[2], f[3])
				local bx, by, bz = rotate_by_skin(matrices, ho, u[1], u[2], u[3])
				local cx, cy, cz = rotate_by_skin(matrices, ho, rx, ry, rz)
				local forward = dx * ax + dy * ay + dz * az
				local upward = dx * bx + dy * by + dz * bz
				local sideways = dx * cx + dy * cy + dz * cz
				goal_yaw = math.atan2(-sideways, forward)
				goal_pitch = math.asin(math.clamp(upward, -1, 1))

				if face_point then
					goal_yaw = goal_yaw + math.atan2(face_point[1], length)
					goal_pitch = goal_pitch + math.atan2(face_point[2], length)
				end
			end
		end

		goal_yaw = math.clamp(goal_yaw + glance_yaw, -MAX_YAW, MAX_YAW)
		goal_pitch = math.clamp(goal_pitch + glance_pitch, -MAX_PITCH, MAX_PITCH)
		local angles = self.angles[index]
		local yaw = angles[1] + (goal_yaw - angles[1]) * follow
		local pitch = angles[2] + (goal_pitch - angles[2]) * follow
		local brow = self.brows[index]
		local goal_brow = goal_pitch > 0 and
			math.max(goal_pitch - BROW_FROM, 0) / (
				MAX_PITCH - BROW_FROM
			)
			or
			goal_pitch / MAX_PITCH

		if math.abs(goal_brow - brow) > 0.002 then
			self.brows[index] = brow + (goal_brow - brow) * (1 - math.exp(-dt * BROW_RATE))
			rig:SetBrowGaze(index, self.brows[index])
		end

		if
			math.abs(yaw - angles[1]) > MOVE_EPSILON or
			math.abs(pitch - angles[2]) > MOVE_EPSILON
		then
			angles[1], angles[2] = yaw, pitch
			rig:SetEyeAngles(index, yaw, pitch)
			self.eyes_moved = true
		end
	end
end

local function smoothstep(low, high, x)
	x = math.clamp((x - low) / (high - low), 0, 1)
	return x * x * (3 - 2 * x)
end

-- how much of a film of tears there is, how red the eyes are and how wet the lids and the lashes, each from 0 to 1
function Eyes:GetWetness()
	local wet = math.min(self.WetEyes + get_mood(self, "Wet"), 1)
	return math.clamp(math.clamp(wet, 0, 1) + self.TearFilm, 0, 1),
	math.clamp(
		smoothstep(-0.3, 0.7, wet) * (
				wet > 0 and
				1 or
				0
			) * math.min(wet * 4, 1) + self.Redness + get_mood(self, "Red"),
		0,
		1
	),
	math.clamp(smoothstep(0.2, 1, wet) + self.WetLids, 0, 1)
end

function Eyes:UpdateLashes(visual, wet)
	local strands = import("goluwa/render3d/strands/strands.lua")

	for _, primitive in ipairs(visual.ModelPrimitives) do
		local polygon = primitive:IsValid() and primitive:GetPolygon3D()
		local hairs = polygon and strands.Get(polygon)

		if hairs and hairs.HasClumps then primitive.StrandWetness = wet end
	end
end

-- the eyes get a material of their own, with where their lids are now
function Eyes:UpdateTears()
	local owner = self.Owner
	local rig = owner.animator and owner.animator.rig
	local visual = owner.visual

	if
		not RENDER_3D or
		not rig or
		not rig.skeleton.Eyes or
		not rig.skeleton.Eyes[1].ball or
		not visual or
		not visual.Visible or
		not visual:IsWithinCullDistance()
	then
		return
	end

	if rig ~= self.tear_rig then
		self.tear_rig, self.tear_line, self.tear_floats, self.tear_version = rig
	end

	-- something gave the model another one since
	if
		self.tear_floats and
		self.eye_primitive:IsValid() and
		self.eye_primitive:GetMaterial() ~= self.eye_material
	then
		self.tear_floats, self.tear_version = nil, nil
	end

	if not self.tear_floats then
		for _, primitive in ipairs(visual.ModelPrimitives) do
			local shared = primitive:IsValid() and primitive:GetMaterial()

			if shared and shared.eye_config then
				local material = self.eye_material

				if not material or material.eye_config ~= shared.eye_config then
					local eye = import("goluwa/render3d/material/eye.lua")
					material = import("goluwa/render3d/material/material.lua").New()
					material:CopyFrom(shared)
					material:SetName(shared:GetName())
					-- what is made by a recipe can still be changed for this one
					material.procedural_recipe, material.procedural_library = shared.procedural_recipe, shared.procedural_library
					eye.Apply(material, shared.eye_config)
					self.eye_material = material
				end

				self.eye_primitive, self.eye_look = primitive, material.eye_config.look
				primitive:SetMaterial(material)
				self.tear_line = self.tear_line or
					import("goluwa/render3d/animation/tear_line.lua").Get(visual, rig.skeleton)
				self.tear_floats = ffi.cast("float *", material.eye_params:Map())
			end
		end
	end

	if self.tear_floats and self.eye_look ~= self.eye_material.eye_config.look then
		self.eye_look = self.eye_material.eye_config.look
		import("goluwa/render3d/material/eye.lua").WriteLook(self.eye_material)
	end

	local film, red, lids = self:GetWetness()
	self:UpdateLashes(visual, lids)

	if
		self.tear_floats and
		(
			self.wet_floats ~= self.tear_floats or
			self.wet_film ~= film or
			self.wet_red ~= red
		)
	then
		self.wet_floats, self.wet_film, self.wet_red = self.tear_floats, film, red
		import("goluwa/render3d/material/eye.lua").WriteWetness(self.eye_material, film, red)
	end

	if self.tear_line and (self.tear_version ~= rig.version or self.eyes_moved) then
		self.tear_version, self.eyes_moved = rig.version, false
		import("goluwa/render3d/animation/tear_line.lua").Write(self.tear_line, rig, self.angles, self.tear_floats)
	end
end

function Eyes:OnFirstCreated()
	event.AddListener("Update", "eyes", function(dt)
		for _, eyes in ipairs(Eyes.Instances) do
			eyes:Update(dt)
			eyes:UpdateTears()
		end
	end)
end

function Eyes:OnLastRemoved()
	event.RemoveListener("Update", "eyes")
end

return Eyes:Register()
