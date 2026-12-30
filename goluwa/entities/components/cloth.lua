local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local AABB = import("goluwa/structs/aabb.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local solver = import("goluwa/render3d/cloth/solver.lua")
local mesh_cloth = import("goluwa/render3d/cloth/mesh_cloth.lua")
local Followers = import("goluwa/render3d/cloth/followers.lua")
local guides = import("goluwa/render3d/strands/guides.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local GROUND_PROBE_MOVE = 1
local GROUND_PROBE_DISTANCE = 200
local DOWN = Vec3(0, -1, 0)
local DOWN_FROM = Vec3()
local GROUND_PROBE_OPTIONS = {IncludeRigidBodies = true}
local Cloth = objects.CreateTemplate("cloth")
Cloth.Is3D = true
Cloth.MAX_DISTANCE = 150
-- hair, which only goes along with the head from further away
Cloth.MAX_STRAND_DISTANCE = 20
local descriptions = setmetatable({}, {__mode = "k"})

function Cloth:Initialize()
	self.targets = {}
	self.bounds = {min_x = 0, min_y = 0, min_z = 0, max_x = 0, max_y = 0, max_z = 0}
end

function Cloth:GetInstance()
	return self.instance
end

function Cloth:Unbind()
	if self.instance then self.instance:Remove() end

	for _, target in ipairs(self.targets) do
		if target.primitive:IsValid() then
			target.primitive:SetPolygon3D(target.original)
		end
	end

	self.targets = {}
	self.instance = nil
	self.followers = nil
	self.spec, self.moved, self.moved_capsules = nil, nil, nil
	self.max_distance = nil
end

-- the hairs of a primitive whose guides are simulated, and the cards that cast their shadow
function Cloth:BindStrands(primitive)
	self:Unbind()
	local polygon = primitive:GetPolygon3D()
	local source = polygon.Strands.Guides
	local description = source:GetDescription()
	local b = description.rest_bounds
	self.center_x, self.center_y, self.center_z = (b[1] + b[4]) * 0.5, (b[2] + b[5]) * 0.5, (b[3] + b[6]) * 0.5
	self.reach = math.sqrt((b[4] - b[1]) ^ 2 + (b[5] - b[2]) ^ 2 + (b[6] - b[3]) ^ 2)
	self.max_distance = Cloth.MAX_STRAND_DISTANCE
	local clone = polygon:CloneDynamic()
	local box = polygon:GetAABB()
	local low, high = box:GetMin(), box:GetMax()
	local more = (high - low):GetLength() * 0.15
	clone:SetAABB(
		AABB(
			low.x - more,
			low.y - more,
			low.z - more,
			high.x + more,
			high.y + more,
			high.z + more
		)
	)
	primitive:SetPolygon3D(clone)
	self.targets[1] = {primitive = primitive, original = polygon}
	self.instance = solver.NewInstance(description)
	clone.StrandMotion = self.instance

	if description.meshes[1] then
		local vertex_buffer = clone.mesh.vertex_buffer
		self.instance:SetMeshes{
			{
				bind_address = polygon.mesh.vertex_buffer:GetBuffer():GetDeviceAddress(),
				destination_address = vertex_buffer:GetBuffer():GetDeviceAddress(),
				previous_address = vertex_buffer.previous_positions:GetDeviceAddress(),
			},
		}
	end

	self.followers = guides.NewWearer(source, self.Owner)
end

-- primitives[part] is the visual primitive of each model part the spec names
function Cloth:Bind(spec, primitives)
	self:Unbind()
	local polygons = {}

	for part, primitive in pairs(primitives) do
		polygons[part] = primitive:GetPolygon3D()
	end

	local description = descriptions[spec]

	if not description then
		description = mesh_cloth.Build(spec, polygons)
		descriptions[spec] = description
	end

	local b = description.rest_bounds
	local reach = math.sqrt((b[4] - b[1]) ^ 2 + (b[5] - b[2]) ^ 2 + (b[6] - b[3]) ^ 2)
	self.center_x, self.center_y, self.center_z = (b[1] + b[4]) * 0.5, (b[2] + b[5]) * 0.5, (b[3] + b[6]) * 0.5
	self.reach = reach
	local meshes = {}

	for i, part in ipairs(description.output_parts) do
		local primitive = primitives[part]
		local polygon = polygons[part]
		local clone = polygon:CloneDynamic()
		clone:SetAABB(
			AABB(
				self.center_x - reach,
				self.center_y - reach,
				self.center_z - reach,
				self.center_x + reach,
				self.center_y + reach,
				self.center_z + reach
			)
		)
		primitive:SetPolygon3D(clone)
		self.targets[i] = {primitive = primitive, original = polygon}
		local vertex_buffer = clone.mesh.vertex_buffer
		meshes[i] = {
			bind_address = polygon.mesh.vertex_buffer:GetBuffer():GetDeviceAddress(),
			destination_address = vertex_buffer:GetBuffer():GetDeviceAddress(),
			previous_address = vertex_buffer.previous_positions:GetDeviceAddress(),
		}
	end

	self.spec = spec
	self.instance = solver.NewInstance(description)
	self.instance:SetMeshes(meshes)
	self.instance:Prewarm(description.prewarm)
end

-- for what is worn by someone who is changed without another model: pins and capsules that are there instead of those of the spec, as many and in
-- the same order, or nil for those. The cloth goes after them
function Cloth:SetWorn(worn)
	local spec = self.spec

	if not (spec and spec.pins and spec.capsules) then return end

	local moved, capsules

	if worn then
		moved = {}

		for i, pin in ipairs(spec.pins) do
			moved[pin] = worn.pins[i]
		end

		if #worn.capsules == #spec.capsules then
			capsules = worn.capsules

			for i, capsule in ipairs(spec.capsules) do
				moved[capsule[1]], moved[capsule[2]] = capsules[i][1], capsules[i][2]
			end
		end
	end

	self.moved, self.moved_capsules = moved, capsules

	if self.followers then self.followers:SetMoved(moved, capsules) end
end

function Cloth:OnRemove()
	self:Unbind()
end

-- the body of who wears it does not push it, the capsules do that. It is asked for each time as what is worn can be made
-- before it is put on someone
function Cloth:GetWearer()
	local wearer = self.Owner

	while not wearer.rigid_body and wearer:GetParent():IsValid() do
		wearer = wearer:GetParent()
	end

	return wearer
end

-- one that is worn goes with the bones of the model it is a part of. Returns false as long as there are none
function Cloth:FindBones()
	if not self.instance.description.capsules then return true end

	local animator = self.Owner.animator
	local rig = animator and animator:GetRig()

	-- a visual that got another model has the bones of the one before it until its animator updates
	if not rig or rig.skeleton ~= self.Owner.visual.Skeleton then return false end

	if not self.followers or self.followers.rig ~= rig then
		self.followers = Followers.New(self.instance.description, rig)
		self.followers:SetMoved(self.moved, self.moved_capsules)
		self.instance.reset = true
	end

	return true
end

function Cloth:Step()
	if not self:FindBones() then return end

	local instance, followers = self.instance, self.followers
	-- of all frames since the last one it was seen in
	local time = physics.GetMovedTime()
	instance:Advance(time - (self.time or time), self.Owner.transform:GetWorldMatrix())
	self.time = time
	local frame = instance:Prepare()
	local m = instance.next_matrix
	local cx, cy, cz = self.center_x, self.center_y, self.center_z
	local count = 0

	if followers then
		count = followers:Apply(instance, frame)
		cx, cy, cz = followers.center_x, followers.center_y, followers.center_z
	end

	local wx = m[0] * cx + m[1] * cy + m[2] * cz + m[3]
	local wy = m[4] * cx + m[5] * cy + m[6] * cz + m[7]
	local wz = m[8] * cx + m[9] * cy + m[10] * cz + m[11]
	local reach = self.reach * math.sqrt(m[0] * m[0] + m[4] * m[4] + m[8] * m[8])
	local bounds = self.bounds
	bounds.min_x, bounds.min_y, bounds.min_z = wx - reach, wy - reach, wz - reach
	bounds.max_x, bounds.max_y, bounds.max_z = wx + reach, wy + reach, wz + reach
	instance:SetColliderCount(solver.CollectBodies(instance, count, bounds, self:GetWearer()))
	-- the ground under the cloth, for how much the wind is slowed at its height: probed again once it has moved
	local probe = self.ground_probe

	if
		(
			not probe or
			(
				wx - probe.x
			) ^ 2 + (
				wz - probe.z
			) ^ 2 > GROUND_PROBE_MOVE ^ 2 or
			math.abs(wy - probe.y) > GROUND_PROBE_MOVE
		)
		and
		physics.IsIdle()
	then
		probe = probe or {}
		probe.x, probe.y, probe.z = wx, wy, wz
		self.ground_probe = probe
		DOWN_FROM.x, DOWN_FROM.y, DOWN_FROM.z = wx, wy, wz
		local hit = physics.RayCast(DOWN_FROM, DOWN, GROUND_PROBE_DISTANCE, self.Owner, nil, GROUND_PROBE_OPTIONS)
		instance.ground_y = hit and wy - hit.distance or nil
	end

	solver.Queue(instance)
	self.Owner.visual:NotifyGeometryChanged()
end

function Cloth:OnFirstCreated()
	-- after the bones are where they will be, those of clothes are merged in LateUpdate too
	event.AddListener(
		"LateUpdate",
		"cloth",
		function()
			local camera = render3d.GetCamera():GetPosition()
			local scale = render3d.GetViewScale()

			for _, cloth in ipairs(Cloth.Instances) do
				local visual = cloth.Owner.visual

				if cloth.instance and visual and visual.Visible and visual:IsWithinCullDistance() then
					local m = cloth.Owner.transform:GetWorldMatrix()
					local dx, dy, dz = m.m30 - camera.x, m.m31 - camera.y, m.m32 - camera.z
					local max_distance = (cloth.max_distance or Cloth.MAX_DISTANCE) * scale

					if dx * dx + dy * dy + dz * dz < max_distance * max_distance then
						cloth:Step()
					end
				end
			end
		end,
		{priority = -1}
	)
end

function Cloth:OnLastRemoved()
	event.RemoveListener("LateUpdate", "cloth")
end

return Cloth:Register()
