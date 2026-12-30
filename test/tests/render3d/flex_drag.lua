local T = import("test/environment.lua")
local ffi = require("ffi")
local Rig = import("goluwa/render3d/animation/rig.lua")
local skinning = import("goluwa/render3d/animation/skinning.lua")
local flex_drag = import("goluwa/render3d/animation/flex_drag.lua")

-- one triangle that is a face: two brows that go up by 10 mm, a jaw that goes down and a slider that only moves other vertices
local function make_rig()
	local names = {"right_brow", "left_brow", "jaw", "faint", "elsewhere"}
	local ways = {
		{0, 0.01, 0},
		{0, 0.01, 0},
		{0, -0.02, 0.002},
		{0.001, 0.001, 0},
		{0, 0.01, 0},
	}
	local flexes = {}

	for i, way in ipairs(ways) do
		-- the left brow is another vertex
		local count = i == 2 and 1 or 3
		local flex = {
			Desc = i - 1,
			Pair = 0,
			Targets = {0, 1, 1, 1},
			Count = count,
			Indices = ffi.new("uint32_t[?]", count),
			Deltas = ffi.new("float[?]", count * 6),
			Sides = ffi.new("uint8_t[?]", count),
		}

		for k = 0, count - 1 do
			flex.Indices[k] = (i == 2 or i == 5) and 3 + k or k
			ffi.copy(flex.Deltas + k * 6, ffi.new("float[3]", way), 12)
		end

		flex.Targets[4] = 11
		flex.Targets[3] = 10
		flexes[i] = flex
	end

	local skin = {
		Flexes = flexes,
		BoneIndices = ffi.new("uint16_t[24]"),
		BoneWeights = ffi.new("float[24]"),
	}

	for i = 0, 5 do
		skin.BoneWeights[i * 4] = 1
	end

	local rig = setmetatable(
		{
			skeleton = {
				Flex = {
					ControllerNames = names,
					ControllerMin = {0, 0, 0, 0, 0},
					ControllerMax = {1, 1, 1, 1, 1},
					Compute = function(_, src, dest)
						for i = 0, 4 do
							dest[i] = src[i]
						end
					end,
				},
			},
			flex_controllers = ffi.new("float[5]"),
			flex_descriptors = ffi.new("float[5]"),
			flex_indices = {},
			flex_scale = 1,
			eye_pitch = {},
			morph_weights = ffi.new("float[10]"),
			matrices = ffi.new("float[12]", {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0}),
			skinned = {{skin = skin, morph = true, weight_offset = 0}},
		},
		Rig
	)

	for i, name in ipairs(names) do
		rig.flex_indices[name] = i - 1
	end

	local corners = {{0, 0, 0}, {0.1, 0, 0}, {0, 0.1, 0}, {1, 0, 0}, {1.1, 0, 0}, {1, 0.1, 0}}
	local source = {
		GetVertexPosition = function(_, i)
			return corners[i][1], corners[i][2], corners[i][3]
		end,
	}
	local place = flex_drag.NewPlace(rig, skin, source, {0, 1, 2}, {0.5, 0.25, 0.25})
	return rig, place, skin, source
end

T.Test("dragging a place up raises the slider that moves it, on both sides", function()
	local rig, place = make_rig()
	local x, y, z = place:Get()
	local drag = flex_drag.New(place)
	local values, _, ry = drag:Pull(x, y + 0.006, z, 0, 0, 1)
	T(math.abs(values.right_brow - 0.6) < 0.1)["=="](true)
	T(values.left_brow)["=="](values.right_brow)
	T(values.jaw)["=="](0)
	T(values.faint or 0)["=="](0)
	T(values.elsewhere)["=="](nil)
	T(math.abs(ry - y - 0.006) < 0.001)["=="](true)
	-- only tried
	T(rig:GetFlex("right_brow"))["=="](0)
	-- as far as it goes
	T(drag:Pull(x, y + 0.1, z, 0, 0, 1).right_brow > 0.99)["=="](true)
	T(drag:Pull(x, y + 0.1, z, 0, 0, 1).right_brow)["=="](1)
end)

T.Test("dragging a place takes the slider for its way, one side or one slider if asked to", function()
	local _, place = make_rig()
	local x, y, z = place:Get()
	-- what is along the view does not count
	local values = flex_drag.New(place):Pull(x, y - 0.006, z + 5, 0, 0, 1)
	T(math.abs(values.jaw - 0.3) < 0.03)["=="](true)
	T(values.right_brow)["=="](0)
	T(flex_drag.New(place, {Split = true}):Pull(x, y + 0.005, z, 0, 0, 1).left_brow)["=="](nil)
	values = flex_drag.New(place, {Single = true}):Pull(x + 0.0005, y + 0.005, z, 0, 0, 1)
	T(math.abs(values.right_brow - 0.5) < 0.01)["=="](true)
	T(values.faint or 0)["=="](0)
	T(flex_drag.New(place, {Skip = {jaw = true}}):Pull(x, y - 0.006, z, 0, 0, 1).jaw)["=="](nil)
end)

T.Test("vertices are posed with the flexes", function()
	local rig, _, skin, source = make_rig()
	local out = ffi.new("float[18]")
	rig:SetFlex("right_brow", 0.5)
	rig:ComputeFlex()
	skinning.PosePositions(skin, rig.matrices, source, 6, out, rig:GetMorphWeights(skin))
	T(math.abs(out[1] - 0.005) < 1e-6)["=="](true)
	T(math.abs(out[9] - 1) < 1e-6)["=="](true)
	T(math.abs(out[10]) < 1e-6)["=="](true)
	T(rig:GetMorphWeights({}))["=="](nil)
end)

T.Test("several places at once are solved like one", function()
	local columns, now, low, high = {{0, 10, 0}, {3, -8, 1}}, {0, 0}, {-1, -1}, {1, 1}
	local one = flex_drag.Solve(columns, 1, 5, 0, now, low, high)
	local many = flex_drag.SolveMany(columns, {1, 5, 0}, now, low, high)
	T(math.abs(one[1] - many[1]) + math.abs(one[2] - many[2]) < 1e-9)["=="](true)
	-- two ends that go opposite ways are turned by what does that, and not by what lifts both
	many = flex_drag.SolveMany({{0, 10, 0, 10}, {0, 10, 0, -10}}, {0, 5, 0, -5}, now, low, high)
	T(many[1])["=="](0)
	T(math.abs(many[2] - 0.5) < 0.05)["=="](true)
end)
