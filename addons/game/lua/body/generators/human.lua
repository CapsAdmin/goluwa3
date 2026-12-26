local iso = import("goluwa/render3d/model/iso_surface.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local body = import("lua/body/body.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local shape = import("lua/body/shape.lua")
local skin = import("lua/body/skin.lua")
-- where the pieces meet: along the forearm, on the neck and on the shin. The skin goes this far under the suit and
-- lies this much deeper there
local CUFF, COLLAR, SOCK = 0.17, 1.535, 0.2
local OVERLAP, SINK = 0.014, 0.0016

local function cuff(x, y, z)
	z = math.abs(z)
	return z > 0.3 and shape.LowerArm.Local(x, y, z) - CUFF or -1
end

-- higher at the nape and at the sides
local function collar(x, y, z)
	return (y - COLLAR - math.abs(z) * 0.6 + (x + 0.05) * 0.3) / 1.2
end

-- moves the corners outside of an edge onto it, so that it is a line and not steps
local function trim(mesh, edge)
	local e = 1e-3

	for i = 0, mesh:GetVertexCount() - 1 do
		local x, y, z = mesh:GetPosition(i)
		local over = edge(x, y, z)

		if over < 0 then
			local gx = (edge(x + e, y, z) - edge(x - e, y, z)) / (2 * e)
			local gy = (edge(x, y + e, z) - edge(x, y - e, z)) / (2 * e)
			local gz = (edge(x, y, z + e) - edge(x, y, z - e)) / (2 * e)
			-- along the surface
			local nx, ny, nz = mesh:GetNormal(i)
			local off = gx * nx + gy * ny + gz * nz
			gx, gy, gz = gx - nx * off, gy - ny * off, gz - nz * off
			local step = over / math.max(gx * gx + gy * gy + gz * gz, 0.2)
			mesh:SetPosition(i, x - gx * step, y - gy * step, z - gz * step)
		end
	end
end

-- edge is how far a place is inside of the piece. A deep one goes under what it meets
local function piece(material, cell, smoothing, edge, deep, bounds)
	local mesh = MeshBuilder.New()
	local field = shape.Distance
	local inside = edge

	if deep then
		inside = function(x, y, z)
			return edge(x, y, z) + OVERLAP
		end
		field = function(x, y, z)
			local under = 1 - edge(x, y, z) / 0.006
			return shape.Distance(x, y, z) + (under > 0 and SINK * math.min(under, 1) or 0)
		end
	end

	for _, box in ipairs(bounds) do
		iso.Build(
			mesh,
			field,
			box[1],
			box[2],
			cell,
			{
				lipschitz = 1.7,
				keep = function(x, y, z)
					return inside(x, y, z) > -cell * 1.8
				end,
			}
		)
	end

	trim(mesh, inside)
	return {mesh = mesh, material = material, smoothing = smoothing}
end

local function sides(min, max)
	return {{min, max}, {{min[1], min[2], -max[3]}, {max[1], max[2], -min[3]}}}
end

local function build(config)
	local detail = config.detail
	local pieces = {
		piece(
			"suit",
			0.0115 / detail,
			6,
			function(x, y, z)
				return math.min(y - SOCK, -collar(x, y, z), -cuff(x, y, z))
			end,
			false,
			{{{-0.21, SOCK - 0.03, -0.56}, {0.17, 1.65, 0.56}}}
		),
		piece("skin", 0.0032 / detail, 4, cuff, true, sides({-0.17, 0.83, 0.44}, {0.08, 1.2, 0.72})),
		piece("skin", 0.0045 / detail, 4, collar, true, {{{-0.15, 1.45, -0.16}, {0.15, 1.86, 0.16}}}),
		piece(
			"suit",
			0.0048 / detail,
			4,
			function(x, y, z)
				return SOCK - y
			end,
			true,
			sides({-0.14, -0.02, 0.03}, {0.2, SOCK + 0.04, 0.19})
		),
	}
	local parts = {skeleton = body_skeleton.New()}

	for i, entry in ipairs(pieces) do
		local weights = skin.Bind(entry.mesh, entry.smoothing)
		local polygon = entry.mesh:Build{static = true, name = "human"}
		polygon.Skin = weights
		parts[i] = {mesh = polygon, material = body.GetMaterial(entry.material)}
	end

	return parts
end

body.AddGenerator(
	"human",
	{
		category = "characters",
		defaults = {detail = 1},
		build = function(config)
			return build(config)
		end,
	}
)
body.AddPreset("characters", "male", "human", {})
