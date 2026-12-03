local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local anchors = import("lua/foliage/anchors.lua")
local fairy_lights = {}
local sin, cos, sqrt, floor, max, min, pi = math.sin, math.cos, math.sqrt, math.floor, math.max, math.min, math.pi
local TAU = pi * 2
local frame_at, profile_radius = anchors.FrameAt, anchors.ProfileRadius

local function wrap_path(frames, profile, slabs, origin, from, to, config, rng)
	local path = {}
	local angle = rng:Next() * TAU
	local spin = rng:Next() < 0.5 and -1 or 1
	local s = from
	local length = 0
	local step = TAU / 40
	local turn_pitch = config.pitch
	local loop = 0
	local offset = config.wire_radius + config.standoff
	local turns = 0

	local function place(a, at)
		local cx, cy, cz, f = frame_at(frames, at)
		local r = profile_radius(profile, slabs, origin, at, a) + offset
		local c, sn = cos(a), sin(a)
		local ux, uy, uz = f.nx * c + f.bx * sn, f.ny * c + f.by * sn, f.nz * c + f.bz * sn
		return {x = cx + ux * r, y = cy + uy * r, z = cz + uz * r, ox = ux, oy = uy, oz = uz}
	end

	local first = place(angle, s)
	path[1] = {
		x = first.x + first.ox * 0.08,
		y = 0.02,
		z = first.z + first.oz * 0.08,
		ox = first.ox,
		oy = first.oy,
		oz = first.oz,
	}
	local prev = path[1]

	while length < config.wire_length and s < to do
		local point = place(angle, s)
		local dx, dy, dz = point.x - prev.x, point.y - prev.y, point.z - prev.z
		length = length + sqrt(dx * dx + dy * dy + dz * dz)
		path[#path + 1] = point
		prev = point
		angle = angle + step * spin
		turns = turns + step / TAU

		if turns >= 1 then
			turns = turns - 1
			turn_pitch = config.pitch * (1 + config.pitch_jitter * (rng:Next() * 2 - 1))

			if rng:Next() < config.loops then loop = 0.5 end
		end

		local pitch = turn_pitch

		if loop > 0 then
			pitch = -config.pitch * 0.6
			loop = loop - step / TAU
		end

		s = max(s + pitch * step / TAU, from)
	end

	return path
end

local function add_bulb(plastic, glow, pos, dir, size, phase)
	local socket = 0.012 * size
	local r = 0.006 * size
	local x, y, z = pos.x, pos.y, pos.z
	local dx, dy, dz = dir[1], dir[2], dir[3]
	plastic:Tube(
		{
			{x, y, z, r * 0.9, 0, phase, 1},
			{x + dx * socket, y + dy * socket, z + dz * socket, r, 0, phase, 1},
		},
		{sides = 5}
	)
	local bx, by, bz = x + dx * socket, y + dy * socket, z + dz * socket
	glow:Tube(
		{
			{bx, by, bz, r * 1.05, 0, phase, 1},
			{bx + dx * r * 0.9, by + dy * r * 0.9, bz + dz * r * 0.9, r * 0.85, 0, phase, 1},
		},
		{sides = 5, cap = true}
	)
end

function fairy_lights.Wrap(trunk, chain, config, rng)
	local frames, ground, profile = anchors.Unpack(trunk)
	local path = wrap_path(
		frames,
		profile,
		trunk.slabs,
		trunk.from,
		ground + config.start,
		ground + config.top,
		config,
		rng:Fork("path")
	)
	local plastic, glow = MeshBuilder.New(), MeshBuilder.New()
	plastic:SetChain(unpack(chain))
	glow:SetChain(unpack(chain))
	local wire = config.style == "rope" and glow or plastic
	local ring = {}

	for i, point in ipairs(path) do
		ring[i] = {point.x, point.y, point.z, config.wire_radius, 0, 0, 1}
	end

	wire:Tube(ring, {sides = config.style == "rope" and 6 or 4})

	if config.style == "bulbs" then
		local bulb_rng = rng:Fork("bulbs")
		local next_at = config.spacing * bulb_rng:Next()
		local travelled = 0

		for i = 2, #path do
			local a, b = path[i - 1], path[i]
			local tx, ty, tz = b.x - a.x, b.y - a.y, b.z - a.z
			local segment = sqrt(tx * tx + ty * ty + tz * tz)

			if segment > 0 then
				tx, ty, tz = tx / segment, ty / segment, tz / segment

				while next_at <= travelled + segment do
					local k = (next_at - travelled) / segment
					local pos = {
						x = a.x + tx * segment * k,
						y = a.y + ty * segment * k,
						z = a.z + tz * segment * k,
					}
					local swing = bulb_rng:Range(-0.7, 0.7)
					local lift = bulb_rng:Range(-0.35, 0.35)
					local dx, dy, dz = b.ox + tx * swing, b.oy + lift + ty * swing, b.oz + tz * swing
					local dlen = sqrt(dx * dx + dy * dy + dz * dz)
					add_bulb(
						plastic,
						glow,
						pos,
						{dx / dlen, dy / dlen, dz / dlen},
						config.bulb_size,
						bulb_rng:Next()
					)
					next_at = next_at + config.spacing * bulb_rng:Range(0.85, 1.15)
				end
			end

			travelled = travelled + segment
		end
	end

	return plastic, glow
end

foliage.AddGenerator(
	"tree_lights",
	{
		category = "lights",
		defaults = {
			tree = {"oak", {}},
			style = "bulbs",
			material = "fairy_bulb_cool",
			plastic = "fairy_plastic",
			start = 0.3,
			top = 3.5,
			wire_length = 40,
			pitch = 0.12,
			pitch_jitter = 0.5,
			loops = 0.06,
			spacing = 0.1,
			wire_radius = 0.0025,
			standoff = 0.006,
			bulb_size = 1,
		},
		build = function(config, rng)
			local tree = foliage.Build(config.tree[1], config.tree[2]).anchors
			local plastic, glow = fairy_lights.Wrap(tree.trunk, tree.trunk_chain, config, rng)
			local build = {
				bend_height = tree.height,
				name = "foliage_tree_lights",
				root_chain = tree.root_chain,
			}
			local parts = {}

			if not plastic:IsEmpty() then
				parts[#parts + 1] = {mesh = plastic:Build(build), material = foliage.GetMaterial(config.plastic)}
			end

			parts[#parts + 1] = {mesh = glow:Build(build), material = foliage.GetMaterial(config.material)}
			return parts
		end,
	}
)
foliage.AddPreset(
	"lights",
	"oak_fairy_lights",
	"tree_lights",
	{seed = 5, tree = {"oak", {seed = 5}}}
)
foliage.AddPreset(
	"lights",
	"oak_rope_lights",
	"tree_lights",
	{
		seed = 6,
		tree = {"oak", {seed = 6}},
		style = "rope",
		material = "fairy_rope_warm",
		pitch = 0.07,
		pitch_jitter = 0.2,
		loops = 0,
		wire_radius = 0.006,
		wire_length = 60,
		top = 3.2,
	}
)
foliage.AddPreset(
	"lights",
	"banyan_fairy_lights",
	"tree_lights",
	{
		seed = 3,
		tree = {"banyan", {seed = 3}},
		material = "fairy_bulb_warm",
		top = 3.4,
		wire_length = 110,
		pitch = 0.26,
	}
)
return fairy_lights
