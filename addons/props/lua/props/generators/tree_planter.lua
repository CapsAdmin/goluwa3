local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local floor = math.floor

props.AddGenerator(
	"tree_planter",
	{
		category = "street",
		defaults = {
			age = 0,
			width = 1.2,
			depth = 1.2,
			height = 0.2,
			stone_width = 0.12,
			stone_length = 0.6,
			soil = 0.06,
			material = "granite_light",
			soil_material = "soil",
		},
		build = function(config, rng)
			local border, soil = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local hw, hd, h, sw = config.width / 2, config.depth / 2, config.height, config.stone_width
			local jitter = rng:Fork("stones")

			local function run(from, to, fixed, along_x)
				local length = to - from
				local count = math.max(1, floor(length / config.stone_length + 0.5))
				local each = length / count

				for k = 0, count - 1 do
					local mid = from + (k + 0.5) * each
					local lift = jitter:Range(-0.004, 0.004)
					local size = each - 0.008

					if along_x then
						border:Box(mid, (h + lift) / 2, fixed, size, h + lift, sw, 0.008, 0.5)
					else
						border:Box(fixed, (h + lift) / 2, mid, sw, h + lift, size, 0.008, 0.5)
					end
				end

				if along_x then
					collision:Box((from + to) / 2, h / 2, fixed, length, h, sw)
				else
					collision:Box(fixed, h / 2, (from + to) / 2, sw, h, length)
				end
			end

			run(-hw, hw, -hd + sw / 2, true)
			run(-hw, hw, hd - sw / 2, true)
			run(-hd + sw, hd - sw, -hw + sw / 2, false)
			run(-hd + sw, hd - sw, hw - sw / 2, false)
			local iw, id = hw - sw, hd - sw
			local top = h - config.soil

			soil:Patch(12, 12, function(a, b)
				local x, z = (b * 2 - 1) * iw, (a * 2 - 1) * id
				local mound = (1 - (x / iw) ^ 2) * (1 - (z / id) ^ 2) * 0.03
				return x, top + mound, z, x / 0.5, z / 0.5
			end)

			collision:Box(0, top / 2, 0, iw * 2, top, id * 2)
			return {
				{
					mesh = border:Build{name = "props_tree_planter", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = soil:Build{name = "props_tree_planter_soil", static = true},
					material = props.GetMaterial(config.soil_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "rock",
				},
			}
		end,
	}
)
props.AddPreset("street", "tree_planter", "tree_planter", {seed = 1})
props.AddPreset("street", "tree_planter_long", "tree_planter", {seed = 2, width = 2.4})
