local body_skeleton = import("lua/body/skeleton.lua")
local shape = import("lua/body/shape.lua")
-- a pose of the skeleton of a body that is made by dragging its joints: hands and feet pull the limb they are at the end
-- of, the hips move the body over its feet, and other joints turn the bones before them. All is in the space of the model
local pose = {}
local META = {}
META.__index = META
local sqrt, acos, atan2, sin, cos, max, min, pi = math.sqrt, math.acos, math.atan2, math.sin, math.cos, math.max, math.min, math.pi
local STEPS = 12
-- how much the collarbone goes up with an arm that is raised from where it is bound
local COLLARBONE_SHARE = 0.25

local function dot(a, b)
	return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
end

local function cross(a, b)
	return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end

local function sub(a, b)
	return {a[1] - b[1], a[2] - b[2], a[3] - b[3]}
end

local function normalize(a)
	local length = max(sqrt(dot(a, a)), 1e-9)
	return {a[1] / length, a[2] / length, a[3] / length}, length
end

local function multiply(a, b)
	return {
		a[4] * b[1] + a[1] * b[4] + a[2] * b[3] - a[3] * b[2],
		a[4] * b[2] - a[1] * b[3] + a[2] * b[4] + a[3] * b[1],
		a[4] * b[3] + a[1] * b[2] - a[2] * b[1] + a[3] * b[4],
		a[4] * b[4] - a[1] * b[1] - a[2] * b[2] - a[3] * b[3],
	}
end

local function invert(q)
	return {-q[1], -q[2], -q[3], q[4]}
end

local function rotate(q, v)
	local t = cross(q, v)
	t = {t[1] * 2, t[2] * 2, t[3] * 2}
	local u = cross(q, t)
	return {v[1] + q[4] * t[1] + u[1], v[2] + q[4] * t[2] + u[2], v[3] + q[4] * t[3] + u[3]}
end

local function around(axis, angle)
	local s = sin(angle / 2)
	return {axis[1] * s, axis[2] * s, axis[3] * s, cos(angle / 2)}
end

-- the shortest turn from one direction to another, share is how much of it
local function between(a, b, share)
	a, b = normalize(a), normalize(b)
	local axis, length = normalize(cross(a, b))

	if length < 1e-7 then return end

	return around(axis, atan2(length, dot(a, b)) * share)
end

local CHAINS = {
	Spine = {"Pelvis"},
	Spine1 = {"Spine"},
	Spine2 = {"Spine", "Spine1"},
	Spine4 = {"Spine", "Spine1", "Spine2"},
	Neck1 = {"Spine", "Spine1", "Spine2", "Spine4"},
	Head1 = {"Spine4", "Neck1"},
	Face = {"Head1"},
}
for _, side in ipairs{"R_", "L_"} do
	CHAINS[side .. "Clavicle"] = {"Spine", "Spine1", "Spine2", "Spine4"}
	CHAINS[side .. "UpperArm"] = {side .. "Clavicle"}
	CHAINS[side .. "Forearm"] = {side .. "UpperArm"}
	CHAINS[side .. "Thigh"] = {"Pelvis"}
	CHAINS[side .. "Calf"] = {side .. "Thigh"}
	CHAINS[side .. "Toe0"] = {side .. "Foot"}
	CHAINS[side .. "Toe end"] = {side .. "Toe0"}

	for i = 0, 4 do
		local name = side .. "Finger" .. i
		CHAINS[name] = {side .. "Hand"}
		CHAINS[name .. "1"] = {name}
		CHAINS[name .. "2"] = {name, name .. "1"}
		CHAINS[name .. " end"] = {name, name .. "1", name .. "2"}
	end
end

local LIMBS = {}

for _, side in ipairs{"R_", "L_"} do
	LIMBS[side .. "Hand"] = {side .. "UpperArm", side .. "Forearm"}
	LIMBS[side .. "Foot"] = {side .. "Thigh", side .. "Calf"}
end

-- where nothing comes after the last bone there is a point to turn it by: its name, the bone and where it is on the body
local function get_ends(figure)
	local ends = {}

	for _, side in ipairs{"R_", "L_"} do
		local mirror = side == "R_" and 1 or -1
		local ball = figure.Joints.ball
		ends[#ends + 1] = {side .. "Toe end", side .. "Toe0", {ball[1] + 0.065, ball[2], ball[3] * mirror}}

		for _, finger in ipairs(figure.Fingers) do
			local name = side .. finger.bone
			local a, b = finger[2], finger[3]
			local along = normalize(sub(b, a))
			ends[#ends + 1] = {
				name .. " end",
				name .. "2",
				{
					b[1] + along[1] * finger.tip,
					b[2] + along[2] * finger.tip,
					(
						b[3] + along[3] * finger.tip
					) * mirror,
				},
			}
		end
	end

	return ends
end

-- body is the name of one (shape.Get)
function pose.New(body)
	local self = setmetatable({Body = body, Version = 0, index = {}, bones = {}}, META)
	local model = body_skeleton.GetModelBones(body)

	for i, bone in ipairs(body_skeleton.GetBones(body)) do
		local name = bone[1]:gsub("^ValveBiped%.Bip01_", ""):gsub("^ValveBiped%.forward$", "Face")
		self.bones[i] = {
			name = name,
			parent = bone[2] + 1,
			at = {bone[3], bone[4], bone[5]},
			turn = {bone[6], bone[7], bone[8], bone[9]},
			rest = {bone[6], bone[7], bone[8], bone[9]},
		}
		self.index[name] = i
	end

	self.count = #self.bones

	for _, info in ipairs(get_ends(shape.Get(body))) do
		local parent = self.index[info[2]]
		local bone = model[parent]
		local scale = shape.Scale
		local at = {
			info[3][1] * scale - bone[3],
			info[3][2] * scale - bone[4],
			info[3][3] * scale - bone[5],
		}
		self.bones[#self.bones + 1] = {
			name = info[1],
			parent = parent,
			at = rotate(invert{bone[6], bone[7], bone[8], bone[9]}, at),
			turn = {0, 0, 0, 1},
			rest = {0, 0, 0, 1},
		}
		self.index[info[1]] = #self.bones
	end

	self.root = self.bones[1].at
	self:update()

	-- the line that a knee or an elbow bends around, on its upper bone. They are bound a bit bent
	for _, limb in pairs(LIMBS) do
		local upper, lower = self:get(limb[1]), self:get(limb[2])
		local last = self:get_child(limb[2])
		local axis = normalize(cross(sub(lower.position, upper.position), sub(last.position, lower.position)))
		upper.hinge = rotate(invert(upper.rotation), axis)
	end

	self.chest_up = rotate(invert(self:get("Spine4").rotation), {0, 1, 0})
	self.bound_raise = math.asin(normalize(sub(self:get("R_Forearm").position, self:get("R_UpperArm").position))[2])
	return self
end

function META:get(name)
	return self.bones[self.index[name]]
end

function META:get_child(name)
	for last, limb in pairs(LIMBS) do
		if limb[2] == name then return self:get(last) end
	end
end

function META:update()
	for _, bone in ipairs(self.bones) do
		local parent = self.bones[bone.parent]

		if parent then
			local at = rotate(parent.rotation, bone.at)
			local from = parent.position
			bone.position = {from[1] + at[1], from[2] + at[2], from[3] + at[3]}
			bone.rotation = multiply(parent.rotation, bone.turn)
		else
			bone.position, bone.rotation = bone.at, bone.turn
		end
	end
end

-- turns a bone and all after it around where it is
function META:turn(bone, turn)
	if not turn then return end

	self:set_rotation(bone, multiply(turn, bone.rotation))
end

function META:set_rotation(bone, rotation)
	local parent = self.bones[bone.parent]
	local q = parent and multiply(invert(parent.rotation), rotation) or rotation
	local length = sqrt(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2 + q[4] ^ 2)
	bone.turn = {q[1] / length, q[2] / length, q[3] / length, q[4] / length}
	self:update()
end

-- how far the arm is up from where it is bound, seen from the chest, and which way is up there
function META:get_raised(side)
	local chest, upper = self:get("Spine4"), self:get(side .. "UpperArm")
	local up = rotate(chest.rotation, self.chest_up)
	local along = normalize(sub(self:get(side .. "Forearm").position, upper.position))
	return max(math.asin(max(min(dot(along, up), 1), -1)) - self.bound_raise, 0), up
end

-- a hand takes the collarbone along when it is raised, as otherwise the skin over the shoulder folds
function META:reach_hand(name, target)
	local side = name:sub(1, 2)
	local before = self:get_raised(side)
	self:reach(name, target)
	local raised, up = self:get_raised(side)
	local collarbone = self:get(side .. "Clavicle")
	local axis, length = normalize(cross(sub(self:get(side .. "UpperArm").position, collarbone.position), up))

	if raised == before or length < 1e-6 then return end

	self:turn(collarbone, around(axis, (raised - before) * COLLARBONE_SHARE))
	self:reach(name, target)
end

function META:reach(name, target)
	local limb = LIMBS[name]
	local upper, lower, last = self:get(limb[1]), self:get(limb[2]), self:get(name)
	local first, a = normalize(sub(lower.position, upper.position))
	local second, b = normalize(sub(last.position, lower.position))
	local _, distance = normalize(sub(target, upper.position))
	-- as straight as it is bound at most, so that it knows where to bend to
	distance = max(min(distance, (a + b) * 0.9995), math.abs(a - b) + (a + b) * 0.12)
	local bend = pi - acos(max(min((a * a + b * b - distance * distance) / (2 * a * b), 1), -1))
	local hinge = rotate(upper.rotation, upper.hinge)
	local now = atan2(dot(cross(first, second), hinge), dot(first, second))
	self:turn(lower, around(hinge, bend - now))
	self:turn(
		upper,
		between(sub(last.position, upper.position), sub(target, upper.position), 1)
	)
end

function META:copy()
	local turns = {}

	for i, bone in ipairs(self.bones) do
		turns[i] = bone.turn
	end

	return {turns = turns, root = self.bones[1].at}
end

function META:paste(copy)
	for i, bone in ipairs(self.bones) do
		bone.turn = copy.turns[i]
	end

	self.bones[1].at = copy.root
	self:update()
end

-- the joint by its place in GetBones. What Move does is always from how it was then
function META:Grab(index)
	local bone = self.bones[self.shown[index]]
	self.grabbed = {
		name = bone.name,
		start = self:copy(),
		target = bone.position,
		roll = 0,
		feet = {},
	}

	for _, name in ipairs{"R_Foot", "L_Foot"} do
		local foot = self:get(name)
		self.grabbed.feet[name] = {foot.position, foot.rotation}
	end

	return bone.position[1], bone.position[2], bone.position[3]
end

function META:Release()
	self.grabbed = nil
end

function META:solve()
	local grabbed = self.grabbed
	local name, target = grabbed.name, grabbed.target
	self:paste(grabbed.start)
	local bone = self:get(name)
	-- what is turned around its own line with Roll
	local rolled
	local hips = name == "Pelvis"

	if LIMBS[name] then
		if name:find("Hand", nil, true) then
			self:reach_hand(name, target)
		else
			self:reach(name, target)
		end

		rolled = self:get(LIMBS[name][1])
	elseif CHAINS[name] then
		local chain = CHAINS[name]
		hips = chain[1] == "Pelvis"

		for _ = 1, #chain == 1 and 1 or STEPS do
			for _, other in ipairs(chain) do
				local pivot = self:get(other)
				self:turn(
					pivot,
					between(
						sub(bone.position, pivot.position),
						sub(target, pivot.position),
						#chain == 1 and 1 or 0.5
					)
				)
			end
		end

		rolled = self:get(chain[#chain])
	else
		bone.at = target
		self:update()
	end

	if grabbed.roll ~= 0 then
		local axis = rolled and normalize(sub(bone.position, rolled.position)) or {0, 1, 0}
		self:turn(rolled or bone, around(axis, grabbed.roll))
	end

	if hips then
		for foot, held in pairs(grabbed.feet) do
			self:reach(foot, held[1])
			self:set_rotation(self:get(foot), held[2])
		end
	end

	self.posed = true
	self.Version = self.Version + 1
end

function META:Move(x, y, z)
	self.grabbed.target = {x, y, z}
	self:solve()
end

-- turns what is held around its own line: a limb between its ends, or else the bone before the joint
function META:Roll(angle)
	self.grabbed.roll = self.grabbed.roll + angle
	self:solve()
end

function META:Reset()
	for _, bone in ipairs(self.bones) do
		bone.turn = bone.rest
	end

	self.bones[1].at = self.root
	self.grabbed = nil
	self.posed = false
	self.Version = self.Version + 1
	self:update()
end

function META:IsPosed()
	return self.posed == true
end

-- {name, parent, x, y, z}, the first parent is 0
function META:GetBones()
	if self.seen ~= self.Version then
		self.seen, self.shown, self.list = self.Version, {}, {}
		local places = {}

		for i, bone in ipairs(self.bones) do
			-- what only holds things
			if not bone.name:find("Attachment", nil, true) then
				places[i] = #self.list
				self.shown[#self.shown + 1] = i
				local at = bone.position
				self.list[#self.list + 1] = {bone.name, places[bone.parent] or -1, at[1], at[2], at[3]}
			end
		end
	end

	return self.list
end

-- into the data of a pose of a skeleton.lua, which may have other bones after these
function META:Write(data)
	for i = 1, self.count do
		local bone, o = self.bones[i], (i - 1) * 7

		for k = 1, 3 do
			data[o + k - 1] = bone.at[k]
		end

		for k = 1, 4 do
			data[o + k + 2] = bone.turn[k]
		end
	end
end

return pose
