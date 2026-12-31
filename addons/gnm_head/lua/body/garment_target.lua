-- for drag_tool.lua: drags the clothes of a dressed_body to change them. What is moved is what is near to where it is taken: a hem, a cuff or a
-- neckline, else how wide the garment is around there. Shift: how wide all of it is
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local shape = import("lua/body/shape.lua")
local files = import("lua/body/garment_files.lua")
local clothes_warp = import("lua/body/clothes_warp.lua")
local garment_controls = import("lua/body/garment_controls.lua")
local face_places = import("lua/face_places.lua")
local garment_target = {}
local REACH = 100
-- how near to an edge it is taken to be that, in meters
local NEAR_HEM, NEAR_CUFF, NEAR_NECK = 0.07, 0.05, 0.05
-- how far from where it is pulled a garment gets wider, and how much it can be, in centimeters
local WIDE, LEAST_WIDTH, MOST_WIDTH = 0.11, -2, 10
-- a change of less than this is none, in centimeters
local STILL = 0.15
-- and before it is more than a click
local START = 0.6
-- centimeters for each meter in the model
local CENTIMETERS = 100 / shape.Scale
local Target, Grab = {Name = "clothes", Property = "Garments", Radius = 0.8}, {}
Target.__index, Grab.__index = Target, Grab
garment_target.Target = Target

function garment_target.New(dressed)
	return setmetatable({component = dressed}, Target)
end

function Target:IsValid()
	return self.component:IsValid() and
		self.component.Owner:IsValid() and
		self.component.look ~= nil
end

function Target:Update() end

-- the middle of the body
function Target:GetFocus()
	local owner = self.component.Owner
	local rig = owner.animator and owner.animator:GetRig()
	local bone = rig and
		(
			rig.bone_indices["valvebiped.bip01_spine1"] or
			rig.bone_indices["valvebiped.bip01_pelvis"]
		)

	if not bone then return owner.transform:GetWorldPosition() end

	local o = bone * 12
	return Vec3(
		owner.transform:GetWorldMatrix():TransformVectorUnpacked(rig.world[o + 3], rig.world[o + 7], rig.world[o + 11])
	)
end

function Target:Snapshot()
	return table.copy(self.component:GetGarments() or {})
end

function Target:Restore(garments, component)
	component:SetGarments(table.copy(garments))
end

function Target:IsSame(a, b)
	return table.serialize_sorted(a) == table.serialize_sorted(b)
end

local function get_garment(self, slot)
	return self.component.look.worn[slot]
end

local function has_width(data, limb)
	for _, station in ipairs(garment_controls.GetStations(data)) do
		if station.limb == limb then return true end
	end

	return false
end

-- which control is moved from a place, and which way it is pulled for that to get larger: {control, way} with a way in the model as it was made
local function get_handle(self, model, slot, part, x, y, z, is_whole)
	local garment = get_garment(self, slot)
	local data = files.GetGarment(garment)
	local edges = clothes_warp.GetEdges(data)
	local limb = clothes_warp.PartNames[part]
	local is_arm = limb == "upper_arm" or limb == "lower_arm"
	x, y, z = x / shape.Scale, y / shape.Scale, z / shape.Scale

	local function has(control)
		return garment_controls.HasControl(garment, control)
	end

	if not is_whole then
		if is_arm and has("sleeves") and edges.cuff and edges.cuff.limb == limb then
			local along, ax, ay, az = model:GetAlong(limb, x, y, z)

			if edges.cuff.at - along < NEAR_CUFF then
				return {control = "sleeves", way = {ax, ay, az}}
			end
		end

		if
			not is_arm and
			has("length") and
			edges.hem and
			model:GetHeight(y) - edges.hem < NEAR_HEM
		then
			if limb then
				local _, ax, ay, az = model:GetAlong(limb, x, y, z)
				return {control = "length", way = {ax, ay, az}}
			end

			return {control = "length", way = {0, -1, 0}}
		end

		if not is_arm and has("neckline") and edges.neckline then
			local neck = model.figure.neck
			local ahead, up = x - neck[1], y - neck[2]
			local far = math.sqrt(ahead * ahead + up * up + z * z)

			if far - clothes_warp.GetNeckRadius(edges.neckline, ahead, z) < NEAR_NECK then
				return {control = "neckline", way = {ahead / far, up / far, z / far}}
			end
		end

		if
			has("collar") and
			edges.collar and
			model:GetHeight(y) > edges.collar - NEAR_NECK * 1.5
		then
			return {control = "collar", way = {0, 1, 0}}
		end
	end

	if not garment_controls.HasControl(garment, "fit") then return end

	-- out from the middle of the body or of the limb there, as it is seen
	local at, middle = nil, {-0.01, y, 0}
	local down = {0, -1, 0}

	if limb then
		local info = model.figure.limbs[limb]
		local ax, ay, az
		at, ax, ay, az = model:GetAlong(limb, x, y, z)
		local far = at / info.length
		local side = z < 0 and -1 or 1
		down = {ax, ay, az}
		middle = {
			info.from[1] + (
				info.to[1] - info.from[1]
			) * far,
			info.from[2] + (
				info.to[2] - info.from[2]
			) * far,
			(
				info.from[3] + (
					info.to[3] - info.from[3]
				) * far
			) * side,
		}
	else
		at = model:GetHeight(y)
	end

	return {
		-- one that only lies on what is below it is as wide as that everywhere
		control = (is_whole or not has_width(data, limb)) and "fit" or "width",
		out = {x - middle[1], y - middle[2], z - middle[3]},
		down = down,
		limb = limb,
		at = at,
	}
end

-- a way in the model as it was made, in the world as it is posed, and back
local function to_posed(self, matrix, way)
	local m = matrix
	local x, y, z = way[1], way[2], way[3]
	return face_places.GetWay(
		self.component.Owner,
		{
			(
				m[0] * x + m[1] * y + m[2] * z
			) * 1000,
			(
				m[4] * x + m[5] * y + m[6] * z
			) * 1000,
			(
				m[8] * x + m[9] * y + m[10] * z
			) * 1000,
		}
	)
end

-- for a control that moves along a way in the world
local function set_way(handle, way, direction)
	-- only what of it is seen can be pulled
	local seen = way - direction * way:Dot(direction)
	handle.world_way = way:GetNormalized()
	handle.seen_way = seen
	handle.rate = math.max(seen:GetLength() / way:GetLength(), 0.3)
	return handle
end

function Target:Find(ray, is_whole)
	local dressed = self.component
	local shown = dressed:GetClothesModel()
	local hanging, hanging_far, down

	if shown then
		hanging, hanging_far, down = shown:CastHanging(ray.origin, ray.direction, dressed.Owner.transform:GetWorldMatrix())

		-- not a tie
		if
			hanging and
			not (
				get_garment(self, hanging) and
				garment_controls.HasControl(get_garment(self, hanging), "length")
			)
		then
			hanging = nil
		end
	end

	local function get_hanging()
		return set_way(
			{
				control = "length",
				slot = hanging,
				hit = {position = ray.origin + ray.direction * hanging_far},
			},
			down,
			ray.direction
		)
	end

	for _, hit in ipairs(raycast.Cast(ray.origin, ray.direction, REACH, face_places.IsPartOf, dressed.Owner)) do
		local model = hit.corners and dressed:GetClothesModel(hit.poly.SkinRig)

		-- what other clothes are seen instead of is still there
		if model and model:IsSeen(hit) then
			if hanging and hanging_far < hit.distance then return get_hanging() end

			local slot, x, y, z, matrix, part = model:FindHit(hit)

			-- the skin or the head, and nothing that is behind it
			if not slot or not get_garment(self, slot) then return end

			local handle = get_handle(self, model, slot, part, x, y, z, is_whole)

			if not handle then return end

			handle.slot, handle.hit = slot, hit

			-- to the side it is on as it is seen, since how far it is pulled towards who looks is not
			if handle.out then
				local out, down = to_posed(self, matrix, handle.out),
				to_posed(self, matrix, handle.down):GetNormalized()
				local across = down:GetCross(ray.direction):GetNormalized()

				if across:Dot(out) < 0 then across = across * -1 end

				handle.world_way = across
				handle.rate = 1
			else
				set_way(handle, to_posed(self, matrix, handle.way), ray.direction)
			end

			return handle
		end
	end

	if hanging then return get_hanging() end
end

local function get_label(handle)
	return handle.slot .. " " .. handle.control
end

function Target:Hover(ray, last)
	local handle = self:Find(ray, import("goluwa/input.lua").IsKeyDown("left_shift"))

	if not handle then return end

	local text = get_label(handle)
	local at = handle.hit.position

	if last and last.text == text then
		last.at, last.way = at, handle.world_way
		last.ways[1].way = handle.world_way * 0.05
		return last
	end

	return {at = at, text = text, ways = {{text = "", way = handle.world_way * 0.05}}}
end

local function get_range(garment, control)
	for _, info in ipairs(garment_controls.Get(garment)) do
		if info.key == control then return info.low, info.high end
	end
end

function Target:Press(ray, options)
	local handle = self:Find(ray, options.Split)

	if not handle then return end

	local garment = get_garment(self, handle.slot)
	local grab = setmetatable(
		{
			target = self,
			handle = handle,
			garment = garment,
			at = handle.hit.position,
			from = handle.hit.position,
			by = 0,
		},
		Grab
	)

	if handle.control == "width" then
		grab.low, grab.high = LEAST_WIDTH, garment_controls.GetMostWidth(garment) or MOST_WIDTH
		grab.value = math.clamp(garment_controls.GetWidth(garment, handle.limb, handle.at), LEAST_WIDTH, grab.high)
	else
		grab.low, grab.high = get_range(garment, handle.control)
		grab.value = garment_controls.GetValue(garment, handle.control)
	end

	self.component:SetHeld(true)
	return grab
end

-- a garment that is wider by some centimeters around a place
local function widen(garment, handle, by)
	return garment_controls.ChangeWidths(garment, function(limb, at, before)
		if handle.limb ~= limb then return before end

		local share = math.exp(-((at - handle.at) / WIDE) ^ 2)

		if share < 0.02 then return before end

		return math.clamp(before + by * share, math.min(LEAST_WIDTH, before), math.max(MOST_WIDTH, before))
	end)
end

function Target:ResetAt(ray, options, done)
	local handle = self:Find(ray, options.Split)

	if not handle then return end

	local garment = get_garment(self, handle.slot)
	-- how wide it is around a place is what the fit moves as well
	garment = garment_controls.Reset(garment, handle.control == "width" and "fit" or handle.control)
	self.component:WearGarment(handle.slot, garment)
	done(get_label(handle))
end

function Grab:IsValid()
	return self.target:IsValid() and get_garment(self.target, self.handle.slot) ~= nil
end

function Grab:Move(goal)
	local handle = self.handle
	local world = self.target.component.Owner.transform:GetWorldMatrix()
	local size = Vec3(world:TransformVectorUnpacked(0, 1, 0)) - Vec3(world:TransformVectorUnpacked(0, 0, 0))
	local moved, rate = goal - self.from, handle.rate
	-- how far along its way it was pulled as it is seen
	local along = handle.seen_way and
		moved:Dot(handle.seen_way:GetNormalized()) / rate or
		moved:Dot(handle.world_way)
	local by = along / size:GetLength() * CENTIMETERS

	if not self.has_moved then
		if math.abs(by) < START then return end

		self.has_moved = true
	end

	by = math.clamp(self.value + by, self.low, self.high) - self.value

	-- the picture is drawn a bit to the side each frame, and with it where the mouse is
	if math.abs(by - self.by) < STILL then return end

	self.by = by
	self.at = self.from + handle.world_way * (by / CENTIMETERS * size:GetLength())
	local garment

	if handle.control == "width" then
		garment = widen(self.garment, handle, by)
	else
		garment = garment_controls.Change(self.garment, handle.control, self.value + by)
	end

	self.target.component:WearGarment(handle.slot, garment)
end

function Grab:Release()
	local dressed = self.target.component

	if not dressed:IsValid() then return end

	dressed:SetHeld(false)
	-- the rows of what was clicked
	event.Call(
		"EditorShowProperty",
		{
			guid = dressed.Owner:GetGUID(),
			component = "dressed_body",
			property = "Garments." .. self.handle.slot,
		}
	)
end

function Grab:GetName()
	return get_label(self.handle)
end

function Grab:GetTexts()
	return {
		get_label(self.handle) .. (
			" %+.1f cm"
		):format(math.round((self.value + self.by) * 10) / 10 + 0),
	}
end

return garment_target
