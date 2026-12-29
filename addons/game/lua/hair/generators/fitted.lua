local hair = import("lua/hair/hair.lua")
local skull = import("lua/hair/skull.lua")
local colors = import("lua/hair/colors.lua")
local makehuman = import("lua/body/makehuman.lua")
local face = import("lua/body/face.lua")
-- called through hair.OnHead, the import is what makes a change of it remake the hair
import("lua/hair/generators/crop.lua")
import("lua/hair/generators/spikes.lua")
local styles = {}
local names = {}

for i, style in ipairs(import("lua/hair/styles.lua")) do
	styles[style.name] = style
	names[i] = style.name
end

hair.Styles, hair.StyleNames = styles, names
-- a haircut (styles.lua) on the head of a build of makehuman, in the color that has. It is in meters from the head bone with the face to -z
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
		data = hair.SpikesData,
		assets = {makehuman.Path, face.Path},
		fallback = "crop",
		build = function(config)
			local style = styles[config.style] or styles[names[1]]
			local own = hair.OnHead[style.generator]
			local from = hair.Skulls[own and "layered_cut" or style.generator]
			local head = skull.FromHead(import("lua/body/dressing.lua").GetHead(config.build), from)
			local parts, covers

			if own then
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
