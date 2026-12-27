local objects = import("goluwa/objects/objects.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
-- moves the bones of a jacket's skirt (body_skeleton.SkirtBones) from the thighs of what it is worn on: the front is
-- lifted by a thigh that goes forward and the back by one that goes back, else they hang from the hips
local META = objects.CreateTemplate("hanging_skirt")
-- how much of the way they go along with a thigh that moves away from them
META:GetSet("Cling", 0.12)
-- cloth bends where it is itself and not in the hip: how far in front of or behind that and over it, in lengths of the
-- thigh, and how much further over it for a thigh that is level, which needs more room
local PIVOT_OUT, PIVOT_UP, PIVOT_LEVEL = 0.19, 0.1, 0.14
local sin, cos, atan2, asin, max, min = math.sin, math.cos, math.atan2, math.asin, math.max, math.min
local pelvis, thigh, calf = Matrix44(), Matrix44(), Matrix44()
local turned, placed = Matrix44(), Matrix44()

local function inverse_bind(skeleton, bone)
	local b, o, m = skeleton.InverseBind, bone * 12, Matrix44()
	m.m00, m.m10, m.m20, m.m30 = b[o], b[o + 1], b[o + 2], b[o + 3]
	m.m01, m.m11, m.m21, m.m31 = b[o + 4], b[o + 5], b[o + 6], b[o + 7]
	m.m02, m.m12, m.m22, m.m32 = b[o + 8], b[o + 9], b[o + 10], b[o + 11]
	return m
end

function META:FindBones(rig)
	self.rig = rig
	self.legs = {}
	local skeleton = rig.skeleton
	local hips = skeleton:GetBoneIndex("ValveBiped.Bip01_Pelvis")

	if not hips or not skeleton:GetBoneIndex("Skirt_Front_R") then return end

	self.from_hips = inverse_bind(skeleton, hips)

	for _, side in ipairs{"R", "L"} do
		local name = "ValveBiped.Bip01_" .. side
		local knee = inverse_bind(skeleton, skeleton:GetBoneIndex(name .. "_Calf")):GetInverse()
		local bind = inverse_bind(skeleton, skeleton:GetBoneIndex(name .. "_Thigh")):GetInverse()
		local x, y, z = knee.m30 - bind.m30, knee.m31 - bind.m31, knee.m32 - bind.m32
		self.legs[#self.legs + 1] = {
			thigh = name .. "_Thigh",
			calf = name .. "_Calf",
			front = "Skirt_Front_" .. side,
			back = "Skirt_Back_" .. side,
			bind = bind,
			length = math.sqrt(x * x + y * y + z * z),
			forward = atan2(x, -y),
			out = asin(z / math.sqrt(x * x + y * y + z * z)),
		}
	end
end

-- the skirt turned forward and to the side around a place that is ahead and up from the hip, in the space the model is bound
-- in, then with the hips
local function place(rig, name, bind, to_model, forward, out, ahead, up)
	local cf, sf, co, so = cos(forward), sin(forward), cos(out), sin(out)
	local m = turned
	-- around x, then around z: down goes to the side, then forward
	m.m00, m.m01, m.m02 = cf, sf, 0
	m.m10, m.m11, m.m12 = -sf * co, cf * co, -so
	m.m20, m.m21, m.m22 = -sf * so, cf * so, co
	local x, y, z = bind.m30 + ahead, bind.m31 + up, bind.m32
	m.m30 = x - (x * m.m00 + y * m.m10 + z * m.m20)
	m.m31 = y - (x * m.m01 + y * m.m11 + z * m.m21)
	m.m32 = z - (x * m.m02 + y * m.m12 + z * m.m22)
	bind:GetMultiplied(m, placed)
	rig:SetBone(name, placed:GetMultiplied(to_model, Matrix44()), "model")
end

function META:OnBonesMerged(rig, source_rig)
	if self.rig ~= rig then self:FindBones(rig) end

	if not self.legs[1] then return end

	-- from how the model is bound to how the hips have it, and back
	local to_model = self.from_hips:GetMultiplied(source_rig:GetBone("ValveBiped.Bip01_Pelvis", pelvis), Matrix44())
	local to_bind = to_model:GetInverse()

	for _, leg in ipairs(self.legs) do
		source_rig:GetBone(leg.thigh, thigh)
		source_rig:GetBone(leg.calf, calf)
		local dx, dy, dz = calf.m30 - thigh.m30, calf.m31 - thigh.m31, calf.m32 - thigh.m32
		local x = dx * to_bind.m00 + dy * to_bind.m10 + dz * to_bind.m20
		local y = dx * to_bind.m01 + dy * to_bind.m11 + dz * to_bind.m21
		local z = dx * to_bind.m02 + dy * to_bind.m12 + dz * to_bind.m22
		local length = math.sqrt(x * x + y * y + z * z)
		local forward = atan2(x, -y) - leg.forward

		-- a knee drawn up past level is further forward, not behind
		if forward < -2.2 then forward = forward + math.pi * 2 end

		local out = asin(max(min(z / length, 1), -1)) - leg.out
		local cling, ahead = self.Cling, leg.length * PIVOT_OUT
		local up = leg.length * (
				PIVOT_UP + PIVOT_LEVEL * sin(max(min(forward, math.pi / 2), 0)) ^ 2
			)
		place(rig, leg.front, leg.bind, to_model, max(forward, forward * cling), out, ahead, up)
		place(
			rig,
			leg.back,
			leg.bind,
			to_model,
			min(forward, forward * cling),
			out * 0.6,
			-ahead,
			up
		)
	end
end

return META:Register()
