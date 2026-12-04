local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local floor = math.floor
props.AddGenerator(
	"step_ramp",
	{
		category = "street",
		defaults = {
			age = 0,
			kind = "plank",
			width = 0.6,
			run = 0.75,
			rise = 0.3,
			boards = 3,
			material = false,
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local width, run, rise = config.width, config.run, config.rise
			local length = math.sqrt(run * run + rise * rise)
			local c, s = run / length, rise / length

			local function map(u, v, w)
				return u, v * s + w * c, -run + v * c - w * s
			end

			local function bar(u0, u1, v0, v1, w0, w1)
				mesh:Slab(
					{{{u0, v0}, {u1, v0}, {u1, v1}, {u0, v1}}},
					w1 - w0,
					function(u, v, w)
						return map(u, v, w0 + w)
					end,
					0.5
				)
			end

			local thickness

			if config.kind == "plank" then
				thickness = 0.025
				local gap = 0.012
				local board = (width - (config.boards - 1) * gap) / config.boards

				for i = 0, config.boards - 1 do
					local u0 = -width / 2 + i * (board + gap)
					bar(u0, u0 + board, 0, length - rng:Range(0, 0.06), 0, thickness)
				end

				for _, v in ipairs{0.12, length * 0.6} do
					bar(
						-width / 2 + 0.03,
						width / 2 - 0.03,
						v - 0.03,
						v + 0.03,
						-0.03,
						0
					)
				end
			else
				assert(config.kind == "grate", "unknown step ramp kind " .. tostring(config.kind))
				thickness = 0.04

				for _, side in ipairs{-1, 1} do
					bar(side * width / 2 - 0.004, side * width / 2 + 0.004, 0, length, 0, thickness)
				end

				local rungs = floor(length / 0.11)

				for i = 0, rungs do
					local v = 0.03 + i * (length - 0.06) / rungs
					bar(-width / 2, width / 2, v - 0.02, v + 0.02, thickness - 0.006, thickness)
				end
			end

			local points = {}

			for _, u in ipairs{-width / 2, width / 2} do
				for _, v in ipairs{0, length - 0.06} do
					for _, w in ipairs{0, thickness} do
						points[#points + 1] = {map(u, v, w)}
					end
				end
			end

			collision:Points(points)
			local material = config.material or (config.kind == "plank" and "wood_weathered" or "metal_rusty")
			return {
				{
					mesh = mesh:Build{name = "props_step_ramp", static = true},
					material = props.GetMaterial(material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = config.kind == "plank" and "wood_furniture" or "metal",
				},
			}
		end,
	}
)
props.AddPreset("street", "step_ramp_plank", "step_ramp", {seed = 1})
props.AddPreset(
	"street",
	"step_ramp_grate",
	"step_ramp",
	{seed = 2, kind = "grate", width = 0.55}
)
