local dressing = import("lua/body/dressing.lua")
local face_shapes = import("lua/body/face_shapes.lua")
-- the rows in the editor for the build of a component (dressed_body, head_shape): its `look` has the `build` that is shown and the `plain_build`
-- without what was changed, Build has what is different, and ChangeBuild(key, value) changes that
local build_rows = {}

-- Build of a component with other values, by their keys
function build_rows.Change(component, values)
	local out, look = table.copy(component.Build or {}), component.look

	for key, value in pairs(values) do
		local plain = look.plain_build[key]

		if plain == nil and type(value) == "number" then
			plain = face_shapes.GetDefault(key, look.build.body)
		end

		local is_other = value ~= plain

		if type(value) == "number" then
			is_other = math.abs(value - plain) > 0.0001
		end

		out[key] = is_other and value or nil
	end

	return out
end

function build_rows.AddSlider(out, category, text, key)
	out[#out + 1] = {
		var_name = text,
		key = "Build." .. key,
		category = category,
		category_collapsed = category ~= "body",
		type = "number",
		min = dressing.LowestBuild[key],
		max = 1,
		slider = true,
		get = function(self)
			return self.look and
				(
					self.look.build[key] or
					face_shapes.GetDefault(key, self.look.build.body)
				)
		end,
		set = function(self, value)
			self:ChangeBuild(key, value)
		end,
	}
end

-- the button to drag the face in the view, see shape_target.lua
function build_rows.AddFaceDrag(out, component)
	if not (RENDER_3D and RENDER_2D) then return end

	local shape_target = import("lua/body/shape_target.lua")

	if not shape_target.CanEdit(component) then return end

	import("lua/drag_tool.lua").AddRows(
		out,
		component,
		{
			text = "drag the face",
			button = "Edit face",
			key = "Face",
			name = "face",
			new = shape_target.New,
		}
	)
end

local CATEGORIES = {
	body = "body",
	hair = "hair",
	beard = "hair",
	eyebrows = "hair",
	eyelashes = "hair",
}

-- choices are those of dressing.BuildChoices to have
function build_rows.AddFace(out, choices)
	for _, key in ipairs(choices) do
		out[#out + 1] = {
			var_name = key == "hair" and "haircut" or key,
			key = "Build." .. key,
			category = CATEGORIES[key],
			type = "string",
			get_enums = function()
				return dressing.BuildChoices[key]
			end,
			get = function(self)
				return self.look and (self.look.build[key] or dressing.GetDefault(self.look.build, key))
			end,
			set = function(self, value)
				self:ChangeBuild(key, value)
			end,
		}
	end

	out[#out + 1] = {
		var_name = "random face",
		key = "Build." .. face_shapes.Seed,
		category = "face",
		category_collapsed = true,
		type = "number",
		min = 0,
		max = face_shapes.MostSeed,
		get = function(self)
			return self.look and self.look.build[face_shapes.Seed] or 0
		end,
		set = function(self, value)
			self:ChangeBuild(face_shapes.Seed, math.floor(value))
		end,
		get_row_buttons = function(self)
			return {
				{
					Icon = "user",
					Tooltip = "another one",
					OnClick = function()
						self:ChangeBuild(face_shapes.Seed, math.random(1, face_shapes.MostSeed))
						return true
					end,
				},
			}
		end,
	}

	-- the main ones, and then all others by the part they are of
	for _, is_main in ipairs{true, false} do
		for _, info in ipairs(face_shapes.Sliders) do
			if info.is_main == is_main then
				local name = info.part == "face" and info.name or info.part .. " " .. info.name
				build_rows.AddSlider(
					out,
					info.part == "hair" and
						"hair" or
						is_main and
						"face" or
						"face: " .. info.part,
					is_main and name or info.name,
					info.key
				)
			end
		end
	end
end

return build_rows
