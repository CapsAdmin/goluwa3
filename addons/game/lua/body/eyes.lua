local Material = import("goluwa/render3d/material/material.lua")
local assets = import("goluwa/assets.lua")
local eye = import("goluwa/render3d/material/eye.lua")
local face_shapes = import("lua/body/face_shapes.lua")
-- the eyeballs of the makehuman people: what color they are by the sliders of a build. The shader (render3d/material/eye.lua) draws them
-- with the fibers and the veins that models/body/source/eyes.ts of goluwa-assets made, which all share
local eyes = {}
eyes.Kind = "eyes"
-- has the shape of an eyeball, so models with one are made again when it changes
eyes.ShapeSource = "goluwa/render3d/material/eye.lua"
-- the radius of an iris in radii of the eyeball, and how much larger and smaller its slider makes it, in shares
eyes.IrisSize = 0.36
local IRIS_MORE, IRIS_LESS = 0.4, 0.25
eyes.Textures = {
	fibers = "textures/body/eye_iris.dds",
	veins = "textures/body/eye_veins.dds",
	-- for what does not run the shader
	white = "textures/body/eye_white/albedo.lua",
}
-- along eyes_color, linear: the color of the fibers, that of the ring around the pupil and how much of it there is, how much the fibers
-- stand out, how dark the edge is, how wide that is in radii of the iris, and how dark it is around the pupil
local COLORS = {
	{-1, {0.026, 0.012, 0.006}, {0.045, 0.02, 0.009}, 0.7, 0.6, 0.6, 0.26, 0.4},
	{0, {0.092, 0.043, 0.018}, {0.18, 0.088, 0.032}, 0.8, 0.8, 0.8, 0.26, 0.45},
	{0.3, {0.14, 0.1, 0.045}, {0.21, 0.108, 0.036}, 0.9, 0.95, 0.75, 0.22, 0.3},
	{0.5, {0.15, 0.17, 0.095}, {0.19, 0.13, 0.05}, 0.8, 1, 0.72, 0.2, 0.25},
	{0.75, {0.15, 0.205, 0.25}, {0.24, 0.22, 0.165}, 0.5, 1.05, 0.72, 0.18, 0.2},
	{1, {0.23, 0.27, 0.295}, {0.27, 0.27, 0.23}, 0.4, 1.05, 0.7, 0.17, 0.2},
}
-- the color that the ring around the pupil goes to at -1 and at 1 of eyes_ring_color, for as light as it is there, and how much of it there is then
local RING_AMBER, RING_GREEN, RING_SHARE = {1.9, 0.85, 0.22}, {0.55, 1.3, 0.85}, 0.95
-- how much stronger the colors get with eyes_vivid, as a power of how far they are off gray, and how much lighter, in shares
local VIVID, VIVID_LIGHT = 1.1, 0.6
-- how much darker eyes_dark makes the iris, as a power of two
local DARK = 1.3
-- the radius of the pupil in radii of the iris, and how much larger and smaller its slider makes it, in shares
local PUPIL, PUPIL_MORE, PUPIL_LESS = 0.32, 0.5, 0.45
-- the white in front and to the sides, of the young and of the old
local YOUNG, YOUNG_SIDE = {0.52, 0.495, 0.485}, {0.47, 0.395, 0.355}
local OLD, OLD_SIDE = {0.48, 0.42, 0.36}, {0.4, 0.295, 0.22}

local function mix(a, b, t)
	if type(a) == "number" then return a + (b - a) * t end

	return {mix(a[1], b[1], t), mix(a[2], b[2], t), mix(a[3], b[3], t)}
end

-- in steps, as the material and the shape of the ball have it
function eyes.GetIrisSize(build)
	local value = math.round(math.clamp(face_shapes.Get(build, "eyes_iris_size"), -1, 1) * 20) / 20
	return eyes.IrisSize * (1 + value * (value > 0 and IRIS_MORE or IRIS_LESS))
end

local function get_light(color)
	return color[1] * 0.3 + color[2] * 0.6 + color[3] * 0.1
end

local function get_vivid(color, vivid)
	local light, out = get_light(color), {}

	for i = 1, 3 do
		out[i] = light * (color[i] / light) ^ (1 + vivid * VIVID * (vivid > 0 and 1 or 0.8))
	end

	-- as light as it was, and lighter for that
	local share = light / get_light(out) * (1 + math.max(vivid, 0) * VIVID_LIGHT)
	return mix({0, 0, 0}, out, share)
end

local function get_look(data)
	local from, to = COLORS[1], COLORS[2]

	for i = 2, #COLORS do
		from, to = COLORS[i - 1], COLORS[i]

		if data.color <= to[1] then break end
	end

	local t = (data.color - from[1]) / (to[1] - from[1])
	local age = data.age
	local ring_color = data.ring or 0
	local ring = mix(from[3], to[3], t)
	ring = mix(
		ring,
		mix({0, 0, 0}, ring_color > 0 and RING_GREEN or RING_AMBER, get_light(ring) * 1.15),
		math.abs(ring_color)
	)
	local size = data.pupil or 0
	local light = 2 ^ (-(data.dark or 0) * DARK)
	return {
		pupil = PUPIL * (1 + size * (size > 0 and PUPIL_MORE or PUPIL_LESS)) - 0.06 * age,
		-- which way around the fibers are
		seed = data.seed,
		color = mix({0, 0, 0}, get_vivid(mix(from[2], to[2], t), data.vivid or 0), light),
		ring = mix({0, 0, 0}, get_vivid(ring, data.vivid or 0), light),
		ring_share = mix(mix(from[4], to[4], t), RING_SHARE, math.abs(ring_color)),
		contrast = mix(from[5], to[5], t),
		edge = mix(from[6], to[6], t) * (1 - 0.35 * age),
		edge_width = mix(from[7], to[7], t),
		inner = mix(from[8], to[8], t),
		-- some have brown spots
		spots = data.seed % 3 == 1 and 0.8 or 0,
		white = mix(YOUNG, OLD, age),
		side = mix(YOUNG_SIDE, OLD_SIDE, age),
		veins = 0.4 + 0.7 * age,
		-- the pale ring that comes with age
		arcus = math.max(age - 0.6, 0) / 0.4 * 0.2,
	}
end

function eyes.Update(material, data)
	if material.eye_config then
		material.eye_config.iris_size = data.iris or eyes.IrisSize
	end

	eye.SetLook(material, get_look(data))
end

function eyes.New(data)
	local material = Material.New{MetallicMultiplier = 0}
	material:SetName("body/eye")

	if RENDER_3D then
		material:SetAlbedoTexture(assets.GetTexture(eyes.Textures.white))
		eye.Apply(
			material,
			{
				fibers = assets.GetTexture(eyes.Textures.fibers),
				veins = assets.GetTexture(eyes.Textures.veins),
				iris_size = data.iris or eyes.IrisSize,
				opening = 0.75,
				wet_roughness = 0.05,
				look = get_look(data),
			}
		)
	end

	return material
end

-- in steps, so that people share them
local function get_step(build, name)
	return math.round(math.clamp(face_shapes.Get(build, name), -1, 1) * 20) / 20
end

function eyes.GetMaterial(build)
	return {
		kind = eyes.Kind,
		data = {
			color = get_step(build, "eyes_color"),
			vivid = get_step(build, "eyes_vivid"),
			dark = get_step(build, "eyes_dark"),
			ring = get_step(build, "eyes_ring_color"),
			pupil = get_step(build, "eyes_pupil_size"),
			age = math.round(math.clamp(face_shapes.Get(build, "age"), 0, 1) * 8) / 8,
			seed = math.floor(tonumber(build[face_shapes.Seed]) or 0) % 8,
			iris = eyes.GetIrisSize(build),
		},
	}
end

return eyes
