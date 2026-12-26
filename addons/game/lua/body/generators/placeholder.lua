local iso = import("goluwa/render3d/model/iso_surface.lua")
local body = import("lua/body/body.lua")
local body_mesh = import("lua/body/mesh.lua")
local shape = import("lua/body/shape.lua")
-- rods along the bones, for as long as the file of the bodies is not there
local BODY = "male"
local J = shape.Get(BODY).Joints
local SOFTNESS = 0.03
-- the bone (without its side), from where to where, and how thick it is there. Those of the arms and legs are on both sides
local RODS = {
	{"Pelvis", {0, 0.95, 0.05}, {0, 1.08, 0.04}, 0.12, 0.11},
	{"Spine2", {0, 1.08, 0.04}, {-0.02, 1.3, 0.06}, 0.11, 0.11},
	{"Spine4", {-0.02, 1.3, 0.06}, {-0.04, 1.44, 0.1}, 0.11, 0.08},
	{"Neck1", {-0.05, 1.45, 0}, {-0.02, 1.62, 0}, 0.06, 0.055},
	{"Head1", {0.02, 1.68, 0}, {0, 1.75, 0}, 0.08, 0.085},
	{"UpperArm", J.shoulder, J.elbow, 0.055, 0.042, true},
	{"Forearm", J.elbow, J.wrist, 0.042, 0.03, true},
	{"Hand", J.wrist, {-0.06, 0.93, 0.64}, 0.032, 0.025, true},
	{"Thigh", J.hip, J.knee, 0.085, 0.055, true},
	{"Calf", J.knee, J.ankle, 0.055, 0.038, true},
	{"Foot", {-0.06, 0.045, 0.1033}, {0.13, 0.035, 0.115}, 0.045, 0.035, true},
}

local function get_distance(rod, x, y, side)
	local a, b = rod[2], rod[3]
	return iso.Cone(x, y, side, a[1], a[2], a[3], b[1], b[2], b[3], rod[4], rod[5])
end

local function distance(x, y, z)
	local side, d = math.abs(z), 1

	for i = 1, #RODS do
		local rod = RODS[i]
		local a, b = rod[2], rod[3]
		d = iso.SmoothUnion(
			d,
			iso.Cone(x, y, side, a[1], a[2], a[3], b[1], b[2], b[3], rod[4], rod[5]),
			SOFTNESS
		)
	end

	return d
end

local rods = {Name = BODY}

function rods.AddWeights(add, x, y, z)
	local nearest, best = math.huge

	for _, rod in ipairs(RODS) do
		local d = get_distance(rod, x, y, math.abs(z))

		if d < nearest then nearest, best = d, rod end
	end

	add((best[6] and (z < 0 and "L_" or "R_") or "") .. best[1], 1)
end

body.AddGenerator(
	"placeholder",
	{
		category = "characters",
		defaults = {},
		build = function()
			return body_mesh.Finish(
				function(detail)
					return {
						body_mesh.Piece{
							field = distance,
							material = "suit",
							cell = 0.015 / detail,
							smoothing = 3,
							bounds = {{{-0.2, -0.03, -0.72}, {0.2, 1.88, 0.72}}},
						},
					}
				end,
				body.GetMaterial,
				"placeholder",
				rods
			)
		end,
	}
)
