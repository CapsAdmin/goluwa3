local body = import("lua/body/body.lua")
local dressing = import("lua/body/dressing.lua")
local head_skin = import("lua/body/head_skin.lua")
local makehuman = import("lua/body/makehuman.lua")
local eyes = import("lua/body/eyes.lua")
local face = import("lua/body/face.lua")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local assets = {makehuman.Path, face.Path, eyes.Textures.fibers, eyes.Textures.veins}

for _, name in ipairs(shape.Bodies) do
	table.add(assets, head_skin.GetAssets(name))
end

-- a head without a body, to be worn or put anywhere. It faces x as the bodies do, and the head bone is at its origin
body.AddGenerator(
	"head",
	{
		category = "heads",
		is_head = true,
		-- what is different from the body as it is, see dressing.GetBuild
		defaults = {build = {}},
		keep = 12,
		data = {eyes.ShapeSource},
		assets = assets,
		fallback = "placeholder",
		build = function(config)
			local build = dressing.GetBuild(dressing.CleanBuild(config.build), shape.Bodies[1])
			local parts, extra = dressing.Build(build, nil, {is_head = true})

			for i, part in ipairs(parts) do
				parts[i] = {mesh = part.mesh, material = body.GetMaterial(part.material)}
			end

			parts.skeleton = body_skeleton.NewHead(build.body, extra)
			return parts
		end,
	}
)

for _, name in ipairs(shape.Bodies) do
	body.AddPreset("heads", name, "head", {build = {body = name}})
end
