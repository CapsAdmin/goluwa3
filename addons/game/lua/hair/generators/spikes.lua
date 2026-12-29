local Color = import("goluwa/structs/color.lua")
local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local guides = import("goluwa/render3d/strands/guides.lua")
local vfs = import("goluwa/vfs.lua")
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")
local sin, cos, rad, floor, sqrt, abs = math.sin, math.cos, math.rad, math.floor, math.sqrt, math.abs
local min, max = math.min, math.max
-- long hair in thick pointed locks that stand up and out all around, from a parting above the forehead. It is made on any head (skull.lua) out of
-- single hairs (render3d/strands), and its mesh is a thinner tube in each lock, for the shadows
local CELLS = 8
-- when this is there, written by strips.Convert, its locks are taken over instead of LOCKS
local MODEL = "local_stuff/cloud_strife/hair_strips.lua"
-- so that what is in the cache is made again when it comes or goes
hair.SpikesData = vfs.IsFile(MODEL) and {MODEL} or {}
-- the locks that the look depends on: the yaw from the face, to its right, and the pitch that one grows at, the way it goes there and at its
-- tip (to its right, up, back), in centimeters how long and how wide it is, and how early it has turned from
-- the one way to the other, 1 for at the tip
local LOCKS = {
	-- up from the parting
	{16, 55, {0.25, 1, -0.3}, {0.45, 1, 0.15}, 10.5, 3.2},
	{-4, 58, {0, 1, -0.2}, {0.1, 1, 0.4}, 9.5, 3},
	{-22, 55, {-0.3, 1, -0.25}, {-0.15, 1, 0.35}, 11.5, 3.3},
	{36, 54, {0.6, 0.8, -0.3}, {1, 0.4, 0.1}, 9.5, 3},
	{-44, 54, {-0.6, 0.8, -0.15}, {-0.75, 0.65, 0.55}, 10, 3.2},
	{-10, 49, {-0.15, 0.9, -0.65}, {-0.4, 1, 0}, 6, 1.9},
	{18, 48, {0.4, 0.75, -0.65}, {0.95, 0.5, -0.25}, 8, 2.3},
	{64, 60, {0.6, 0.7, 0.15}, {0.7, 0.6, 0.75}, 9, 3},
	{-72, 62, {-0.55, 0.8, 0.2}, {-0.45, 0.7, 0.85}, 9.5, 3},
	{178, 84, {0.05, 0.9, 0.35}, {0, 0.75, 0.8}, 9, 3},
	-- to the sides
	{44, 47, {0.8, 0.35, -0.4}, {0.7, -0.6, 0.25}, 9.5, 2.8},
	{62, 47, {0.8, 0.35, 0.1}, {0.85, -0.1, 0.75}, 9.5, 3},
	{54, 38, {0.75, 0.05, -0.2}, {0.5, -0.9, 0.35}, 9.5, 2.8},
	{-46, 47, {-0.8, 0.35, -0.35}, {-0.7, -0.5, 0.45}, 10, 2.9},
	{-64, 47, {-0.8, 0.35, 0.15}, {-0.7, -0.05, 0.9}, 10.5, 3},
	{-56, 38, {-0.75, 0.05, -0.1}, {-0.4, -0.8, 0.6}, 10, 2.8},
	-- over the forehead
	{33, 48, {0.55, 0.25, -0.75}, {0.3, -1, 0.02}, 13.5, 2.8, 1.8},
	{23, 48, {0.4, 0.25, -0.85}, {0.25, -1, -0.02}, 12, 2.6, 1.8},
	{12, 48, {0.2, 0.25, -0.95}, {0.15, -1, 0}, 10.5, 2.4, 1.9},
	{4, 48, {0.02, 0.25, -0.95}, {-0.12, -1, 0.02}, 12, 1.7, 1.9},
	{-6, 48, {-0.1, 0.25, -0.95}, {-0.25, -1, 0}, 10, 2.3, 1.9},
	{-17, 48, {-0.35, 0.25, -0.9}, {-0.4, -1, 0}, 12, 2.7, 1.8},
	{-30, 47, {-0.55, 0.25, -0.75}, {-0.3, -1, 0.02}, 13.5, 2.8, 1.8},
	-- long ones next to the face
	{40, 40, {0.6, 0, -0.6}, {0.08, -1, 0}, 16.5, 2.4, 2.2},
	{50, 32, {0.65, -0.2, -0.35}, {0.08, -1, 0.04}, 12.5, 2.4, 2.2},
	{-40, 40, {-0.6, 0, -0.6}, {-0.03, -1, 0}, 18, 2.4, 2.2},
	{-50, 32, {-0.65, -0.2, -0.35}, {-0.06, -1, 0.04}, 13, 2.4, 2.2},
	-- in front of and over the ears
	{62, 26, {0.6, -0.5, 0}, {0.12, -1, 0.3}, 8.5, 2.8, 1.8},
	{-62, 26, {-0.6, -0.5, 0}, {-0.12, -1, 0.3}, 8.5, 2.8, 1.8},
	{68, 15, {0.5, -0.7, 0.1}, {0.12, -1, 0.35}, 6, 2.3, 1.8},
	{-68, 15, {-0.5, -0.7, 0.1}, {-0.12, -1, 0.35}, 6, 2.3, 1.8},
	-- above and behind them
	{80, 19, {0.4, -0.6, 0.5}, {0.25, -0.6, 1}, 5, 3.6},
	{92, 16, {0.35, -0.6, 0.7}, {0.3, -0.5, 1}, 5, 3.4},
	{-80, 19, {-0.4, -0.6, 0.5}, {-0.25, -0.6, 1}, 5, 3.6},
	{-92, 16, {-0.35, -0.6, 0.7}, {-0.3, -0.5, 1}, 5, 3.4},
	{74, 24, {0.4, -0.25, 0.8}, {0.35, -0.2, 1}, 8, 3},
	{88, 20, {0.3, -0.3, 1}, {0.35, -0.15, 1}, 8, 3},
	{100, 10, {0.25, -0.5, 1}, {0.35, -0.25, 1}, 7.5, 3},
	{110, -3, {0.2, -0.7, 0.8}, {0.35, -0.45, 1}, 7, 2.8},
	{118, -16, {0.15, -0.8, 0.6}, {0.3, -0.7, 0.9}, 6, 2.6},
	{-74, 24, {-0.4, -0.25, 0.8}, {-0.35, -0.2, 1}, 8, 3},
	{-88, 20, {-0.3, -0.3, 1}, {-0.35, -0.15, 1}, 8, 3},
	{-100, 10, {-0.25, -0.5, 1}, {-0.35, -0.25, 1}, 7.5, 3},
	{-110, -3, {-0.2, -0.7, 0.8}, {-0.35, -0.45, 1}, 7, 2.8},
	{-118, -16, {-0.15, -0.8, 0.6}, {-0.3, -0.7, 0.9}, 6, 2.6},
	{76, 34, {0.7, -0.1, 0.5}, {0.35, -0.5, 1}, 10, 3.2},
	{-76, 34, {-0.7, -0.1, 0.5}, {-0.35, -0.5, 1}, 10, 3.2},
}
-- where all of it grows away from
local PARTING = {yaw = 2, pitch = 50}
-- the pitch that the other locks go down to, by the yaw from the face
local LOW = {
	{0, 60},
	{66, 46},
	{78, 18},
	{92, 10},
	{106, -6},
	{120, -24},
	{142, -38},
	{180, -43},
}

local function clamp(x, low, high)
	return x < low and low or x > high and high or x
end

local function smoothstep(low, high, x)
	x = clamp((x - low) / (high - low), 0, 1)
	return x * x * (3 - 2 * x)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function look_up(list, x)
	for i = 2, #list do
		local a, b = list[i - 1], list[i]

		if x <= b[1] then
			return lerp(a[2], b[2], clamp((x - a[1]) / (b[1] - a[1]), 0, 1))
		end
	end

	return list[#list][2]
end

local function normalize(x, y, z)
	local length = max(sqrt(x * x + y * y + z * z), 1e-9)
	return x / length, y / length, z / length
end

local function cross(ax, ay, az, bx, by, bz)
	return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
end

local function get_direction(yaw, pitch)
	yaw, pitch = rad(yaw), rad(pitch)
	return sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)
end

-- how wide a lock is along it, as a share of its width
local function get_profile(t)
	return lerp(0.62, 1, smoothstep(0, 0.35, t)) * (1 - t ^ 2.1) ^ 0.85 + 0.015
end

-- the locks of the crown, the sides behind the ears, the back and the nape
local function add_fill(locks, rng, config)
	local px, py, pz = get_direction(PARTING.yaw, PARTING.pitch)

	local function add(count, long, wide, lift, turn)
		for i = 1, count do
			local y = 1 - (i - 0.5) / count * 1.62
			local around = i * 2.39996323 + turn
			local flat = sqrt(max(1 - y * y, 0))
			local x, z = sin(around) * flat, -cos(around) * flat
			x, y, z = normalize(
				x + rng:Range(-0.07, 0.07),
				y + rng:Range(-0.05, 0.05),
				z + rng:Range(-0.07, 0.07)
			)
			local yaw, pitch = math.deg(math.atan2(x, -z)), math.deg(math.asin(y))
			local low = look_up(LOW, abs(yaw))

			if pitch > low then
				-- away from the parting over the head
				local wx, wy, wz = x - px, y - py, z - pz
				local along = wx * x + wy * y + wz * z
				wx, wy, wz = normalize(wx - x * along, wy - y * along, wz - z * along)
				-- toward the back on the sides, and down close to the neck
				local side = smoothstep(0.35, 0.9, abs(x)) * smoothstep(0.95, 0.5, y)
				wz = wz + 0.9 * side
				local nape = smoothstep(0, -32, pitch)
				local out = lift * rng:Range(0.75, 1.2) * lerp(1, 0.4, nape)
				local length = lerp(lerp(11.5, 8.5, smoothstep(45, 0, pitch)), 5, nape) * long * rng:Range(0.8, 1.2)
				-- along the head at first, only the tips leave it
				local a, b, c = normalize(wx + x * out * 0.6, wy + y * out * 0.6, wz + z * out * 0.6)
				local d, e, f = normalize(
					wx + x * out * 1.7 + rng:Range(-0.2, 0.2),
					wy + y * out * 1.2 + (
							0.55 * smoothstep(-5, 35, pitch) + 0.15
						) * (
							1 - nape
						) + rng:Range(-0.14, 0.14),
					wz + z * out * 1.7 + 0.35 + rng:Range(-0.1, 0.1)
				)
				locks[#locks + 1] = {
					yaw,
					pitch,
					{a, b, c},
					{d, e, f},
					length,
					lerp(3.1, 2.2, nape) * wide * rng:Range(0.85, 1.15),
				}
			end
		end
	end

	add(floor(130 * config.density), 1, 0.9, 0.42, 0)
	-- shorter ones that lie closer, for what is seen between the others
	add(floor(70 * config.density), 0.72, 1.35, 0.25, 1.3)
end

-- the middle of a lock from its root to its tip and which way it is wide there
local function get_path(head, lock, stand)
	local STEPS = 24
	local rx, ry, rz = get_direction(lock[1], lock[2])
	local center = head.center
	-- it grows out of the skin next to an ear and only lies over that further out
	local x, y, z = center[1] + rx * 0.2, center[2] + ry * 0.2, center[3] + rz * 0.2
	local above = head:GetHeight(x, y, z, 0) + 0.002
	x, y, z = x - rx * above, y - ry * above, z - rz * above
	local ax, ay, az = normalize(unpack(lock[3]))
	local bx, by, bz = normalize(unpack(lock[4]))
	local length, half = lock[5] / 100 * stand, lock[6] / 200
	local path = {length = length, half = half}
	local step = length / STEPS

	for i = 0, STEPS do
		local t = i / STEPS
		local turn = smoothstep(0, 1, min(t * (lock[7] or 1), 1) ^ 0.8)
		local dx, dy, dz = normalize(lerp(ax, bx, turn), lerp(ay, by, turn), lerp(az, bz, turn))
		local px, py, pz = x, y, z
		-- as thick as it is, it lies on the head and not in it
		local height = head:GetHeight(px, py, pz, smoothstep(0.15, 0.5, t))
		local least = lerp(-0.002, half * 0.45 * get_profile(t) + 0.0015, smoothstep(0, 0.2, t))

		if height < least then
			local ux, uy, uz = normalize(px - center[1], py - center[2], pz - center[3])
			local push = least - height
			x, y, z = x + ux * push, y + uy * push, z + uz * push
			px, py, pz = x, y, z
		end

		local ox, oy, oz = normalize(px - center[1], py - center[2], pz - center[3])
		local wx, wy, wz = cross(dx, dy, dz, ox, oy, oz)

		-- straight out of the head it is wide around it
		if wx * wx + wy * wy + wz * wz < 0.02 and path[i] == nil and path[i - 1] then
			wx, wy, wz = path[i - 1].wx, path[i - 1].wy, path[i - 1].wz
		end

		wx, wy, wz = normalize(wx, wy, wz)

		if path[i - 1] then
			local before = path[i - 1]

			if wx * before.wx + wy * before.wy + wz * before.wz < 0 then
				wx, wy, wz = -wx, -wy, -wz
			end

			wx, wy, wz = normalize(before.wx * 0.7 + wx * 0.3, before.wy * 0.7 + wy * 0.3, before.wz * 0.7 + wz * 0.3)
		end

		local ux, uy, uz = normalize(cross(wx, wy, wz, dx, dy, dz))
		path[i] = {
			x = px,
			y = py,
			z = pz,
			dx = dx,
			dy = dy,
			dz = dz,
			wx = wx,
			wy = wy,
			wz = wz,
			ux = ux,
			uy = uy,
			uz = uz,
		}
		x, y, z = x + dx * step, y + dy * step, z + dz * step
	end

	path.steps = STEPS
	return path
end

-- a place at t along a lock, u to its side and v out of it, from -1 to 1 in it. out has x, y, z and the way from its middle
local THICK = 0.55
local place = {}

local function get_place(path, t, u, v)
	local at = clamp(t, 0, 1) * path.steps
	local i = min(floor(at), path.steps - 1)
	local f = at - i
	local a, b = path[i], path[i + 1]
	local size = path.half * get_profile(min(t, 1))
	local wx, wy, wz = lerp(a.wx, b.wx, f), lerp(a.wy, b.wy, f), lerp(a.wz, b.wz, f)
	local ux, uy, uz = lerp(a.ux, b.ux, f), lerp(a.uy, b.uy, f), lerp(a.uz, b.uz, f)
	local w, d = u * size, v * size * THICK
	place.x = lerp(a.x, b.x, f) + wx * w + ux * d
	place.y = lerp(a.y, b.y, f) + wy * w + uy * d
	place.z = lerp(a.z, b.z, f) + wz * w + uz * d
	place.nx, place.ny, place.nz = normalize(wx * u * THICK + ux * v, wy * u * THICK + uy * v, wz * u * THICK + uz * v)
	return place
end

local function add_tube(mesh, path, rng)
	local STEPS, SIDES, INSIDE = 9, 6, 0.6
	local cell = rng:Int(0, 3)
	local before

	for i = 0, STEPS do
		local t = i / STEPS
		local ring = {}
		local shade = lerp(0.6, 1, t)
		mesh:SetColor(shade, shade, shade)

		for k = 0, SIDES do
			local angle = k / SIDES * math.pi * 2
			local p = get_place(path, t * 0.93, cos(angle) * INSIDE, sin(angle) * INSIDE)
			ring[k] = mesh:Vertex(
				p.x,
				p.y,
				p.z,
				p.nx,
				p.ny,
				p.nz,
				(cell + 0.12 + 0.76 * abs(k / SIDES * 2 - 1)) / CELLS,
				lerp(0.25, 0.85, t)
			)
		end

		if before then
			for k = 0, SIDES - 1 do
				mesh:Quad(before[k], before[k + 1], ring[k + 1], ring[k])
			end
		end

		before = ring
	end
end

local function add_hairs(hairs, head, path, rng, config)
	local center = head.center
	local count = floor(path.half * 200 * config.hairs * lerp(0.7, 1, smoothstep(0.05, 0.12, path.length)))
	local steps = clamp(floor(path.length / 0.0095) + 3, 6, 20)
	-- a lock falls apart into a few smaller ones, whose tips do not end together
	local parts, part_count = {}, clamp(floor(path.half * 300 + 0.5), 2, 6)

	for i = 1, part_count do
		local angle = (i + rng:Range(-0.3, 0.3)) / part_count * math.pi * 2
		local far = rng:Range(0.35, 0.75)
		parts[i] = {
			u = cos(angle) * far,
			v = sin(angle) * far,
			length = i == 1 and 1 or rng:Range(0.78, 1),
			side = rng:Range(-1, 1) * 0.006,
			up = rng:Range(-1, 1) * 0.006,
			tone = rng:Range(-0.08, 0.08),
		}
	end

	local lock_tone = 0.5 + rng:Range(-0.1, 0.1)

	for _ = 1, count do
		local part = parts[rng:Int(1, part_count)]
		local angle, far = rng:Range(0, math.pi * 2), sqrt(rng:Range(0, 1))
		local u, v = cos(angle) * far, sin(angle) * far
		local stray = rng:Range(0, 1) < config.stray and rng:Range(0.4, 1.6) or 0
		local length = part.length * (1 - 0.42 * rng:Range(0, 1) ^ 2.2)
		local wave, phase = rng:Range(0.0002, 0.0009) * (1 + stray * 2), rng:Range(0, 6.28)
		local speed = rng:Range(3, 8)
		local tone = clamp(lock_tone + part.tone + rng:Gaussian() * 0.12, 0, 1)
		local radius = config.radius * rng:Range(0.75, 1.2)
		local from = rng:Range(0, 0.04)
		local side, up = rng:Range(-1, 1) * stray * 0.009, rng:Range(-1, 1) * stray * 0.009

		for k = 0, steps do
			-- they bend the most where they come out
			local s = (k / steps) ^ 1.35
			local t = lerp(from, length, s)
			local gather = smoothstep(0.1, 0.9, t) * 0.62
			local p = get_place(
				path,
				t,
				lerp(u, part.u + u * 0.3, gather) * (1 + stray * 0.35 * t),
				lerp(v, part.v + v * 0.3, gather) * (1 + stray * 0.35 * t)
			)
			local a = path[floor(t * path.steps + 0.5)]
			local bend = t * t
			local w = (part.side + side) * bend + wave * sin(phase + t * speed) * t
			local d = (part.up + up) * bend + wave * cos(phase * 1.7 + t * speed) * t
			local x, y, z = p.x + a.wx * w + a.ux * d, p.y + a.wy * w + a.uy * d, p.z + a.wz * w + a.uz * d
			local height = head:GetHeight(x, y, z, smoothstep(0.15, 0.5, t))
			local least = lerp(0, 0.0012, smoothstep(0, 0.25, s))

			if height < least then
				local ox, oy, oz = normalize(x - center[1], y - center[2], z - center[3])
				x, y, z = x + ox * (least - height), y + oy * (least - height), z + oz * (least - height)
			end

			hairs:AddFree(
				x,
				y,
				z,
				p.nx,
				p.ny,
				p.nz,
				1,
				radius * (1 - 0.8 * smoothstep(0.7, 1, s)),
				t,
				tone,
				k == steps
			)
		end
	end
end

-- the locks of LOCKS and those that fill the rest
local function grow_locks(hairs, mesh, head, rng, config)
	local locks = {}
	local beside = rng:Fork("beside")

	for _, lock in ipairs(LOCKS) do
		locks[#locks + 1] = lock

		-- thinner ones that part from it
		for i = 1, 2 do
			local side = i == 1 and -1 or 1
			local from, to = {}, {}

			for k = 1, 3 do
				from[k] = lock[3][k] + beside:Range(-0.12, 0.12)
				to[k] = lock[4][k] + beside:Range(-0.24, 0.24)
			end

			locks[#locks + 1] = {
				lock[1] + side * beside:Range(3, 6) / cos(rad(lock[2])) * 0.7,
				lock[2] + beside:Range(-3, 3),
				from,
				to,
				lock[5] * beside:Range(0.62, 0.92),
				lock[6] * beside:Range(0.45, 0.7),
				lock[7],
			}
		end
	end

	add_fill(locks, rng:Fork("fill"), config)
	local tubes, single = rng:Fork("tubes"), rng:Fork("hairs")

	for _, lock in ipairs(locks) do
		local path = get_path(head, lock, config.length)
		add_tube(mesh, path, tubes)
		add_hairs(hairs, head, path, single, config)
	end
end

local function build(config, head)
	local rng = Random.New(config.seed)
	local mesh = MeshBuilder.New()
	local model = strips.Load(MODEL)
	-- without a head it is on that of the model
	local on = head or model and model.head or hair.Skulls.layered_cut
	local own = model and guides.New({on:GetCapsule()}, 7)
	local hairs = strands.New{
		Color = {0.8, 0.74, 0.66},
		ColorTip = {1, 0.97, 0.92},
		Roughness = 0.36,
		IsFree = true,
		Guides = own,
	}
	head = on

	if model then
		local move = head:GetMove(model.head)
		-- it is held in shape, and mostly its tips move
		local chains = strips.AddGuides(
			own,
			model,
			move,
			head,
			170,
			{
				stiffness = 2.6,
				is_held = function(x, y, z)
					return head:GetHeight(x, y, z, 1) < 0.006
				end,
			}
		)
		strips.Grow(
			hairs,
			model,
			move,
			head,
			rng:Fork("hairs"),
			{
				hairs = config.hairs * config.density * 0.7,
				radius = config.radius * 0.8,
				stray = config.stray,
			},
			chains
		)
		strips.GrowGround(hairs, head, rng:Fork("ground"), 30000, config.radius * 1.6)
		strips.BuildCards(mesh, model, move, head, rng:Fork("cards"), own, chains)
	else
		grow_locks(hairs, mesh, head, rng, config)
	end

	hairs:BakeOpenness(function(x, y, z)
		return head:GetHeight(x, y, z, 1)
	end, 0.45, model and 0.5)

	hairs:RemoveHidden(0.1)
	local polygon = mesh:Build{static = true}
	polygon:SetKeepDetail(true)
	polygon.Strands = hairs
	-- and if it covers the head on its own
	return {{mesh = polygon, material = hair.GetMaterial(config.material)}},
	model ~= nil
end

hair.AddMaterial(
	"locks",
	{
		textures = hair.materials.white.textures,
		material = hair.GetMaterialConfig{
			StrandScatter = 1,
			TransmissionColor = Color(1, 1, 1, 1),
			LightOpacity = 0.6,
		},
	}
)
hair.AddGenerator(
	"spikes",
	{
		category = "long",
		data = hair.SpikesData,
		defaults = {
			-- how long the locks of LOCKS are, 1 for as they are listed
			length = 1,
			density = 1,
			-- how many hairs there are in a lock for each centimeter that it is wide, their radius in meters, and the share that leaves it
			hairs = 130,
			radius = 0.00007,
			stray = 0.04,
			material = "locks",
		},
		build = function(config)
			return build(config)
		end,
	}
)
hair.AddPreset("spikes", "spikes", "spikes", {})
hair.OnHead = hair.OnHead or {}
hair.OnHead.spikes = build
