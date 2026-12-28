local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local STEPS = 24
-- the collision has flat pieces of this many steps, with a back this thick
local PIECE = 4
local THICKNESS = 0.03
-- paper that hangs down a wall at z 0 and runs out over the floor toward +z in one curve
props.AddGenerator(
	"backdrop_sweep",
	{
		category = "studio",
		keep = 32,
		defaults = {
			width = 2.7,
			height = 2.8,
			length = 3.5,
			radius = 0.9,
			lift = 0.004,
			material = "studio_paper",
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local radius = math.min(config.radius, config.height - 0.1, config.length - 0.1)
			local floor, arc, wall = config.length - radius, radius * math.pi / 2, config.height - radius
			local lengths, positions = {0}, {{0, config.length}}

			for i = 0, STEPS do
				local angle = i / STEPS * math.pi / 2
				lengths[#lengths + 1] = floor + arc * i / STEPS
				positions[#positions + 1] = {radius * (1 - math.cos(angle)), radius * (1 - math.sin(angle))}
			end

			lengths[#lengths + 1] = floor + arc + wall
			positions[#positions + 1] = {config.height, 0}
			local first = mesh.vertex_count

			for i, position in ipairs(positions) do
				local angle = math.clamp((i - 2) / STEPS, 0, 1) * math.pi / 2

				for side = 0, 1 do
					mesh:Vertex(
						(side - 0.5) * config.width,
						config.lift + position[1],
						position[2],
						0,
						math.cos(angle),
						math.sin(angle),
						side * config.width,
						lengths[i]
					)
				end
			end

			for i = 0, #positions - 2 do
				local a = first + i * 2
				mesh:Quad(a, a + 1, a + 3, a + 2)
			end

			local collision = Collision.New()

			local function piece(from, to)
				local a, b = positions[from], positions[to]
				-- away from the side that is seen
				local up, out = a[2] - b[2], b[1] - a[1]
				local scale = THICKNESS / math.sqrt(up * up + out * out)
				local points = {}

				for _, position in ipairs{a, b} do
					for _, depth in ipairs{0, scale} do
						for side = -0.5, 0.5 do
							points[#points + 1] = {
								side * config.width,
								config.lift + position[1] - up * depth,
								position[2] - out * depth,
							}
						end
					end
				end

				collision:Points(points)
			end

			piece(1, 2)

			for i = 2, STEPS + 1, PIECE do
				piece(i, i + PIECE)
			end

			piece(STEPS + 2, STEPS + 3)
			local parts = {
				{
					mesh = mesh:Build{name = "props_backdrop_sweep", static = true},
					material = props.GetMaterial(config.material),
				},
			}
			parts.physics = collision:Build{MotionType = "static", Friction = 0.8, SurfaceType = "cardboard"}
			return parts
		end,
	}
)
