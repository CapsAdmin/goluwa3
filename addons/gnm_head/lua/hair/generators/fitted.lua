local hair = import("lua/hair/hair.lua")
local skull = import("lua/hair/skull.lua")
local colors = import("lua/hair/colors.lua")
local strips = import("lua/hair/strips.lua")
local Random = import("goluwa/math/random.lua")
local body_model = import("lua/gnm/body_model.lua")
local figure = import("lua/gnm/figure.lua")
local scalp_hair = import("lua/gnm/scalp_hair.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local grown_materials = import("lua/gnm/hair/library.lua").materials
-- called through hair.OnHead, the import is what makes a change of it remake the hair
import("lua/hair/generators/crop.lua")
import("lua/hair/generators/modeled.lua")
hair.AddMaterial(
	"grown_locks",
	{
		textures = grown_materials.locks.textures,
		material = grown_materials.locks.material,
	}
)
local styles = {}
local names = {}

for i, style in ipairs(import("lua/hair/styles.lua")) do
	styles[style.name] = style
	names[i] = style.name
end

hair.Styles, hair.StyleNames = styles, names

-- a haircut made of single hairs (strips.lua)
local function build_strands(style, head)
	local resolved = hair.Resolve(style.generator, style.options)
	local list = hair.Strips[style.generator](resolved, head)
	local config = style.strands or {}
	local is_short = style.generator == "crop"

	-- the skin is not seen between the locks
	if style.under then
		for _, strip in ipairs(hair.Strips.crop(hair.Resolve("crop", style.under), head)) do
			strip.density, strip.has_no_card = 0.5, true
			list[#list + 1] = strip
		end
	end

	return strips.Build(
		list,
		hair.Skulls[is_short and "layered_cut" or style.generator],
		head,
		Random.New(resolved.seed),
		{
			hairs = config.hairs or is_short and 85 or 60,
			radius = config.radius or 0.00006,
			stray = config.stray or 0.04,
			budget = config.budget or 700000,
			gather = config.gather or is_short and 0.3 or 0.6,
			scatter = config.scatter or is_short and 0.006 or 0.003,
			-- short ones are as far from each other at their tips
			scatter_tip = is_short and 0.8 or 0.1,
			uneven = is_short and 1 or 1.7,
			depth = is_short and 0.0006 or 0.0009,
			dense = config.dense,
			cards = is_short and {every = 2, wide = 1.4} or nil,
			-- a crop is too short to move
			stiffness = not is_short and (config.stiffness or 1.3) or nil,
			held = config.held or 0.01,
		}
	)
end

-- one of lua/gnm/hair/styles.lua, which grows out of the skin of a build. It is turned as the model of that is, see GetHair of lua/body/dressing.lua
local function build_grown(name, build)
	local skeleton = body_skeleton.New(build.body)
	local bones = body_skeleton.GetIndices()
	local head = skeleton.InverseBind + bones.Head1 * 12
	local x, y, z = head[3], head[7], head[11]
	return scalp_hair.Build(
		figure.New(build).person,
		name,
		{
			-(
				head[0] * x + head[4] * y + head[8] * z
			),
			-(
				head[1] * x + head[5] * y + head[9] * z
			),
			-(
				head[2] * x + head[6] * y + head[10] * z
			),
		},
		function(bone, x, y, z)
			local m = skeleton.InverseBind + bones[bone] * 12
			return "ValveBiped.Bip01_" .. bone,
			m[0] * x + m[1] * y + m[2] * z + m[3],
			m[4] * x + m[5] * y + m[6] * z + m[7],
			m[8] * x + m[9] * y + m[10] * z + m[11]
		end
	)
end

-- a haircut (styles.lua) on the head of a build, in the color that has. It is in meters from the head bone with the face to -z
hair.AddGenerator(
	"fitted",
	{
		category = "fitted",
		defaults = {style = names[1], build = {body = "male"}},
		choices = {
			style = function()
				return names
			end,
		},
		-- one for each change of a slider
		keep = 32,
		assets = {body_model.Path, body_model.StylesPath, unpack(hair.ModeledPaths)},
		fallback = "crop",
		build = function(config)
			local style = styles[config.style] or styles[names[1]]

			if style.is_grown then
				return {
					{
						mesh = build_grown(style.name, config.build),
						material = hair.GetMaterial(colors.GetMaterial("grown_locks", config.build)),
					},
				}
			end

			local own = hair.OnHead[style.generator]
			local from = hair.Skulls[own and "layered_cut" or style.generator]
			local head = skull.FromHead(import("lua/body/dressing.lua").GetHead(config.build), from)
			local parts, covers

			if hair.Strips[style.generator] then
				parts, covers = {
					{mesh = build_strands(style, head), material = hair.GetMaterial("locks")},
				},
				true
			elseif own then
				local resolved = hair.Resolve(style.generator, style.options)
				parts, covers = own(resolved, head)
			else
				parts = {}

				for i, part in ipairs(hair.Build(style.generator, style.options)) do
					parts[i] = {mesh = head:Fit(part.mesh, from), material = part.material}
				end
			end

			if style.under and not covers then
				-- which has meshes for further away, that do not take the place of the cut
				for _, part in ipairs(parts) do
					part.mesh:SetLODKeep(true)
				end

				for _, part in ipairs(hair.OnHead.crop(hair.Resolve("crop", style.under), head)) do
					table.insert(parts, part)
				end
			end

			for _, part in ipairs(parts) do
				-- what is not hair stays as it is
				if part.material:GetStrand() > 0 then
					part.material = hair.GetMaterial(colors.GetMaterial(part.mesh.Strands and "locks" or "white", config.build))
				end
			end

			return parts
		end,
	}
)
