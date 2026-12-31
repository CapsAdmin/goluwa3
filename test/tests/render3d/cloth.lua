local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local solver = import("goluwa/render3d/cloth/solver.lua")
local SPACING = 0.1

local function chain_description(count, options)
	options = options or {}
	local rest, inv_mass, constraints = {}, {}, {}

	for i = 0, count - 1 do
		rest[i * 3 + 1], rest[i * 3 + 2], rest[i * 3 + 3] = i * SPACING, 0, 0
		inv_mass[i + 1] = i == 0 and 0 or 1

		if i > 0 then
			local o = #constraints
			constraints[o + 1], constraints[o + 2], constraints[o + 3], constraints[o + 4], constraints[o + 5] = i - 1, i, SPACING, SPACING, 0
		end
	end

	return solver.NewDescription{
		particles = count,
		rest = rest,
		inv_mass = inv_mass,
		constraints = constraints,
		substep = 1 / 240,
		iterations = 4,
		damping = options.damping or 2,
		pressure = options.pressure or 0,
		thickness = 0,
		friction = 0,
	}
end

local function sheet_description(size)
	local rest, inv_mass, constraints, triangles = {}, {}, {}, {}
	local count = (size + 1) * (size + 1)

	local function index(i, j)
		return j * (size + 1) + i
	end

	local function link(a, b)
		local ax, ay, bx, by = rest[a * 3 + 1], rest[a * 3 + 2], rest[b * 3 + 1], rest[b * 3 + 2]
		local d = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
		local o = #constraints
		constraints[o + 1], constraints[o + 2], constraints[o + 3], constraints[o + 4], constraints[o + 5] = a, b, d, d, 0
	end

	for j = 0, size do
		for i = 0, size do
			local p = index(i, j)
			rest[p * 3 + 1], rest[p * 3 + 2], rest[p * 3 + 3] = i * SPACING, -j * SPACING, 0
			inv_mass[p + 1] = j == 0 and 0 or 1
		end
	end

	for j = 0, size do
		for i = 0, size do
			if i < size then link(index(i, j), index(i + 1, j)) end

			if j < size then link(index(i, j), index(i, j + 1)) end

			if i < size and j < size then
				link(index(i, j), index(i + 1, j + 1))
				local a, b, c, d = index(i, j), index(i + 1, j), index(i + 1, j + 1), index(i, j + 1)

				for _, v in ipairs{a, b, c, a, c, d} do
					triangles[#triangles + 1] = v
				end
			end
		end
	end

	return solver.NewDescription{
		particles = count,
		rest = rest,
		inv_mass = inv_mass,
		constraints = constraints,
		triangles = triangles,
		substep = 1 / 240,
		iterations = 2,
		damping = 1,
		pressure = 4,
		skin = 0.15,
		thickness = 0,
		friction = 0,
	}
end

local function run(draw, instance, frames, frame_time, matrix_for_frame)
	local matrix = Matrix44()

	for frame = 1, frames do
		if matrix_for_frame then matrix_for_frame(matrix, frame) end

		instance:Advance(frame_time and frame_time(frame) or 1 / 60, matrix)
		instance:Prepare()
		solver.Queue(instance)
		draw()
	end

	render.GetDevice():WaitIdle()
	return ffi.cast("float *", instance.state:Map())
end

local function position(state, i)
	return state[i * 3], state[i * 3 + 1], state[i * 3 + 2]
end

T.Test3D("a chain pinned at one end hangs below its pin and keeps its lengths", function(draw)
	local count = 5
	local instance = solver.NewInstance(chain_description(count))
	local state = run(draw, instance, 180)
	local x0, y0 = position(state, 0)
	T(x0)["=="](0)
	T(y0)["=="](0)

	for i = 1, count - 1 do
		local x, y, z = position(state, i)
		local px, py, pz = position(state, i - 1)
		T(math.abs(math.sqrt((x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2) - SPACING))["<"](5e-3)
		T(y)["<"](py)
	end

	T(math.abs(select(1, position(state, count - 1))))["<"](0.05)
	instance:Remove()
end)

T.Test3D("cloth keeps its world position and trails behind its moving owner", function(draw)
	local instance = solver.NewInstance(chain_description(4, {damping = 8}))
	local state = run(
		draw,
		instance,
		240,
		nil,
		function(matrix, frame)
			matrix.m30 = math.max(frame - 180, 0) * 0.05
		end
	)
	T(select(1, position(state, 3)))["<"](-0.01)
	instance:Remove()
end)

T.Test3D("cloth particles are pushed out of a capsule collider", function(draw)
	local count = 5
	local instance = solver.NewInstance(chain_description(count))
	local colliders = instance:GetColliders()
	solver.WriteCapsule(
		colliders,
		0,
		0,
		-0.25,
		0.1,
		0,
		-0.25,
		-0.1,
		0,
		-0.25,
		0.1,
		0,
		-0.25,
		-0.1,
		0.15,
		0.15
	)
	instance:SetColliderCount(1)
	local state = run(draw, instance, 180)

	for i = 1, count - 1 do
		local x, y = position(state, i)
		T(math.sqrt(x * x + (y + 0.25) ^ 2))[">="](0.15 - 1e-3)
	end

	instance:Remove()
end)

T.Test3D("cloth settles at the same place whatever the frame time", function(draw)
	local function settle(frame_time)
		local instance = solver.NewInstance(chain_description(4, {damping = 6}))
		local state = run(
			draw,
			instance,
			180,
			function(i)
				return frame_time * (1 + 0.4 * math.sin(i * 1.7))
			end
		)
		local x, y = position(state, 3)
		instance:Remove()
		return x, y
	end

	local slow_x, slow_y = settle(1 / 30)
	local fast_x, fast_y = settle(1 / 120)
	T(math.abs(slow_x - fast_x))["<"](5e-3)
	T(math.abs(slow_y - fast_y))["<"](5e-3)
end)

T.Test3D("wind blows a hanging sheet downwind and lifts it", function(draw)
	local size = 6
	local wind = atmosphere.GetWind():Copy()

	local function bottom_row(wind_x)
		atmosphere.SetWind(Vec3(0, 0, wind_x))
		local instance = solver.NewInstance(sheet_description(size))
		local state = run(draw, instance, 120)
		local z, y = 0, 0

		for i = 0, size do
			local _, py, pz = position(state, size * (size + 1) + i)
			z, y = z + pz, y + py
		end

		instance:Remove()
		return z / (size + 1), y / (size + 1)
	end

	local still_z, still_y = bottom_row(0)
	local blown_z, blown_y = bottom_row(6)
	atmosphere.SetWind(wind)
	T(math.abs(still_z))["<"](0.02)
	T(blown_z)[">"](0.15)
	T(blown_y)[">"](still_y + 0.05)
end)

T.Test3D("cloth behind a moving owner is as calm with uneven frames as with even ones", function(draw)
	-- how high and low the end of a chain gets while its owner goes at an even speed, which is drawn slower now and then
	local function get_range(jitter, behind)
		local instance = solver.NewInstance(chain_description(6, {damping = 3, pressure = 1}))
		local moved, low, high = 0, math.huge, -math.huge

		local function frame_time(i)
			return 1 / 100 * (
					1 + jitter * math.sin(i * 1.7)
				) + (
					jitter > 0 and
					i % 40 == 0 and
					0.2 or
					0
				)
		end

		local function step(from, count)
			return run(
				draw,
				instance,
				count,
				function(i)
					return frame_time(from + i)
				end,
				function(matrix, i)
					moved = moved + frame_time(from + i) * 4
					-- a body is not where it should be in the slow frame, and catches up in the one after it
					matrix.m30 = moved - ((from + i) % 40 == 0 and behind or 0)
				end
			)
		end

		step(0, 300)

		for i = 1, 60 do
			local _, y = position(step(300 + i * 2, 2), 5)
			low, high = math.min(low, y), math.max(high, y)
		end

		instance:Remove()
		return low, high
	end

	local wind = atmosphere.GetWind():Copy()
	atmosphere.SetWind(Vec3(0, 0, 0))
	local even_low, even_high = get_range(0, 0)
	local low, high = get_range(0.6, 0)
	local hitch_low, hitch_high = get_range(0.6, 0.4)
	atmosphere.SetWind(wind)
	T(even_high - even_low)["<"](0.01)
	T(high - low)["<"](0.05)
	T(math.abs(high - even_high))["<"](0.05)
	T(hitch_high - hitch_low)["<"](0.25)
end)

T.Test3D("cloth worn on bones stays as it is until they press it together, and then folds away from the body", function(draw)
	local WornSheets = import("goluwa/render3d/animation/worn_sheet.lua")
	local SIZE, CELL = 12, 0.03
	local count = (SIZE + 1) ^ 2
	local places, corners = {}, {}
	local skin = {
		BoneIndices = ffi.new("uint8_t[?]", count * 4),
		BoneWeights = ffi.new("float[?]", count * 4),
		Sheet = {
			Id = 1,
			Count = count,
			Anchors = ffi.new("uint32_t[?]", count),
			Behind = ffi.new("float[?]", count * 4),
		},
	}

	-- upright, with the body 5 mm behind it, and from the lower bone to the upper one
	for j = 0, SIZE do
		for i = 0, SIZE do
			local p = j * (SIZE + 1) + i
			places[p + 1] = {i * CELL, j * CELL, 0}
			skin.BoneIndices[p * 4 + 1] = 1
			skin.BoneWeights[p * 4], skin.BoneWeights[p * 4 + 1] = 1 - j / SIZE, j / SIZE
			skin.Sheet.Anchors[p] = p
			skin.Sheet.Behind[p * 4 + 2], skin.Sheet.Behind[p * 4 + 3] = 1, 0.005

			if i < SIZE and j < SIZE then
				for _, v in ipairs{p, p + 1, p + SIZE + 2, p, p + SIZE + 2, p + SIZE + 1} do
					corners[#corners + 1] = v
				end
			end
		end
	end

	skin.Sheet.Triangles = ffi.new("uint16_t[?]", #corners, corners)
	local sheets = WornSheets.New{
		{
			skin = skin,
			polygon = {
				GetLODLevel = function()
					return 0
				end,
				GetVertexPosition = function(_, i)
					return unpack(places[i])
				end,
			},
		},
	}
	local entry = sheets.list[1]
	local matrices = ffi.new("float[?]", 24)

	for bone = 0, 1 do
		for k = 0, 2 do
			matrices[bone * 12 + k * 5] = 1
		end
	end

	local function get_range(frames)
		for _ = 1, frames do
			sheets:Advance(1 / 60, Matrix44():Identity(), 1)
			sheets:Apply{matrices = matrices}
			draw()
		end

		render.GetDevice():WaitIdle()
		local state, low, high = ffi.cast("float *", entry.instance.state:Map()), math.huge, -math.huge

		for i = 0, count - 1 do
			local z = state[i * 3 + 2]
			low, high = math.min(low, z), math.max(high, z)
		end

		return low, high
	end

	local low, high = get_range(20)
	T(low)[">"](-0.001)
	T(high)["<"](0.001)
	-- the upper bone comes down by a fifth
	matrices[12 + 7] = -SIZE * CELL / 5
	low, high = get_range(90)
	T(low)[">"](-0.0051)
	T(high)[">"](0.01)
	T(high)["<"](WornSheets.REACH + 0.001)
	-- further away it is only skinned
	sheets:Advance(1 / 60, Matrix44():Identity(), WornSheets.FADE_TO + 1)
	T(sheets:GetFrames(1))["=="](nil)
	sheets:Remove()
end)
