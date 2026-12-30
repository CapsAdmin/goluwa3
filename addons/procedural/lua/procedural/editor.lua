local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Rect = import("goluwa/structs/rect.lua")
local Entity = import("goluwa/entities/entity.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local Window = react.Element(import("goluwa/render2d/ui/widgets/window.lua"))
local Splitter = react.Element(import("goluwa/render2d/ui/elements/splitter.lua"))
local Column = react.Element(import("goluwa/render2d/ui/elements/column.lua"))
local Row = react.Element(import("goluwa/render2d/ui/elements/row.lua"))
local Text = react.Element(import("goluwa/render2d/ui/elements/text.lua"))
local Button = react.Element(import("goluwa/render2d/ui/widgets/button.lua"))
local Dropdown = react.Element(import("goluwa/render2d/ui/widgets/dropdown.lua"))
local Checkbox = react.Element(import("goluwa/render2d/ui/elements/checkbox.lua"))
local ScrollablePanel = react.Element(import("goluwa/render2d/ui/elements/scrollable_panel.lua"))
local PropertyEditor = react.Element(import("goluwa/render2d/ui/widgets/property_editor.lua"))
local PanelElement = react.Element(Panel)
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local SceneView = import("goluwa/render3d/core/scene_view.lua")
local Environment = import("goluwa/render3d/sky/environment.lua")
local OrbitCamera = import("goluwa/render3d/core/orbit_camera.lua")
local SCREEN_FRACTION = 0.9
local SIZE_STEP = 16
local DEFAULT_ENVIRONMENT = "Studio"
local HELP = "drag to orbit, right drag to pan, wheel to zoom"

local function sorted_keys(tbl)
	local keys = {}

	for key in pairs(tbl) do
		keys[#keys + 1] = key
	end

	table.sort(keys, function(a, b)
		if type(a) == "number" and type(b) == "number" then return a < b end

		return tostring(a) < tostring(b)
	end)

	return keys
end

local function is_number_list(value)
	if #value == 0 then return false end

	for key, item in pairs(value) do
		if type(key) ~= "number" or type(item) ~= "number" then return false end
	end

	return true
end

local function number_step(value)
	value = math.abs(value)

	if value == 0 then return 0.01 end

	return math.max(10 ^ math.floor(math.log10(value)) / 10, 0.0001)
end

-- how many decimals to show: those of the step, and all that are there, as what is shown is what an edit writes back
local function get_precision(step, ...)
	local digits = math.max(-math.floor(math.log10(step) + 1e-9), 0)

	for _, value in ipairs{...} do
		while
			digits < 5 and
			math.abs(value * 10 ^ digits - math.floor(value * 10 ^ digits + 0.5)) > 1e-6
		do
			digits = digits + 1
		end
	end

	return digits
end

-- what an entry of a list is, if it says so
local function get_label(key, value)
	local label = type(key) == "number" and (value.name or value.kind)
	return label and key .. " " .. label or tostring(key)
end

-- choices has a function for each key that has a list of what it can be
local function build_nodes(library, children, tbl, path, keys, on_change, choices)
	for _, key in ipairs(keys) do
		local value = tbl[key]
		local node_key = path .. "/" .. tostring(key)
		local kind = type(value)

		if kind == "number" then
			local integer = value == math.floor(value) and math.abs(value) >= 1
			local step = integer and 1 or number_step(value)
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = integer and "integer" or "number",
				Value = value,
				Min = value >= 0 and 0 or nil,
				Step = step,
				Precision = integer and 0 or get_precision(step, value),
				OnChange = function(_, new_value)
					tbl[key] = new_value
					on_change()
				end,
			}
		elseif kind == "boolean" then
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = "boolean",
				Value = value,
				OnChange = function(_, new_value)
					tbl[key] = new_value
					on_change()
				end,
			}
		elseif kind == "string" and choices and choices[key] then
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = "enum",
				Options = choices[key](),
				Value = value,
				OnChange = function(_, new_value)
					tbl[key] = new_value
					on_change()
				end,
			}
		elseif kind == "string" and library.materials[value] then
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = "enum",
				Options = sorted_keys(library.materials),
				Value = value,
				OnChange = function(_, new_value)
					tbl[key] = new_value
					on_change()
				end,
			}
		elseif kind == "string" then
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = "string",
				Value = value,
				OnChange = function(_, new_value)
					tbl[key] = new_value
					on_change()
				end,
			}
		elseif kind == "table" and is_number_list(value) and (#value == 2 or #value == 3) then
			local components = #value
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = components == 2 and "vec2" or "vec3",
				Value = components == 2 and
					Vec2(value[1], value[2]) or
					Vec3(value[1], value[2], value[3]),
				Precision = get_precision(number_step(math.max(math.abs(value[1]), math.abs(value[2]))), unpack(value)),
				OnChange = function(_, new_value)
					tbl[key] = components == 2 and
						{new_value.x, new_value.y} or
						{new_value.x, new_value.y, new_value.z}
					on_change()
				end,
			}
		elseif kind == "table" then
			local group = {Key = node_key, Text = get_label(key, value), Children = {}}
			build_nodes(library, group.Children, value, node_key, sorted_keys(value), on_change)
			children[#children + 1] = group
		end
	end
end

local function build_items(library, config, on_change, choices)
	local prefixes = {}

	for key in pairs(config) do
		local value = config[key]
		local prefix = (type(value) ~= "table" or is_number_list(value)) and key:match("^(%a+)_")

		if prefix then prefixes[prefix] = (prefixes[prefix] or 0) + 1 end
	end

	local groups = {}
	local general = {}

	for _, key in ipairs(sorted_keys(config)) do
		if key ~= "lod" then
			local value = config[key]
			local prefix = key:match("^(%a+)_")

			if type(value) == "table" and not is_number_list(value) then
				groups[key] = groups[key] or {}
				table.insert(groups[key], key)
			elseif prefix and prefixes[prefix] > 1 then
				groups[prefix] = groups[prefix] or {}
				table.insert(groups[prefix], key)
			else
				general[#general + 1] = key
			end
		end
	end

	local items = {}
	local children = {}
	build_nodes(library, children, config, "general", general, on_change, choices)
	items[1] = {Key = "general", Text = "General", Children = children}

	for _, name in ipairs(sorted_keys(groups)) do
		local keys = groups[name]
		local group_children = {}

		if
			#keys == 1 and
			type(config[keys[1]]) == "table" and
			not is_number_list(config[keys[1]])
		then
			build_nodes(
				library,
				group_children,
				config[keys[1]],
				name,
				sorted_keys(config[keys[1]]),
				on_change
			)
		else
			build_nodes(library, group_children, config, name, keys, on_change, choices)
		end

		items[#items + 1] = {
			Key = name,
			Text = name:sub(1, 1):upper() .. name:sub(2),
			Children = group_children,
		}
	end

	return items
end

local function get_render_size(canvas_size)
	return math.max(math.floor(canvas_size.x / SIZE_STEP) * SIZE_STEP, SIZE_STEP * 4),
	math.max(math.floor(canvas_size.y / SIZE_STEP) * SIZE_STEP, SIZE_STEP * 4)
end

local function fit(state)
	local visual = state.entity.visual
	visual:BuildAABB()
	local aabb = visual:GetWorldAABB()
	local size = Vec3(aabb.max_x - aabb.min_x, aabb.max_y - aabb.min_y, aabb.max_z - aabb.min_z)
	local center = Vec3(
		(aabb.min_x + aabb.max_x) / 2,
		(aabb.min_y + aabb.max_y) / 2,
		(aabb.min_z + aabb.max_z) / 2
	)
	state.orbit:Fit(
		center,
		math.max(size:GetLength() / 2, 1e-3),
		state.view:GetWidth() / state.view:GetHeight()
	)
	state.orbit:Apply()
	state.view:Invalidate()
end

-- parts are {mesh, material}
local function show(state, parts)
	local entity, children, kept = state.entity, state.children or {}, {}
	local vertices = 0

	for index, part in ipairs(parts) do
		local child = children[index]

		if not child then
			child = Entity.New{Name = "procedural_editor_part_" .. index, Parent = entity}
			child:AddComponent("transform")
			child:AddComponent("visual_primitive")
		end

		kept[index] = child
		local primitive = child.visual_primitive

		if primitive:GetPolygon3D() ~= part.mesh then
			primitive:SetPolygon3D(part.mesh)
		end

		primitive:SetMaterial(part.material)
		vertices = vertices + part.mesh:GetVertexCount()
	end

	for index, child in pairs(children) do
		if not kept[index] then child:Remove() end
	end

	state.children = kept
	entity.visual:BuildAABB()
	state.view:Invalidate()
	return vertices
end

local function rebuild(state)
	local generator = state.library.generators[state.generator]
	local started = system.GetTime()
	local ok, parts = pcall(generator.build, state.config, state.library.Random.New(state.config.seed))

	if not ok then return false, tostring(parts) end

	local seconds = system.GetTime() - started
	local vertices = show(state, parts)
	return true,
	(
		"%d parts, %d vertices, built in %.1f ms"
	):format(#parts, vertices, seconds * 1000)
end

local ProceduralEditor = react.Component(function(props)
	local generator_name, set_generator_name = react.UseState(props.Generator or next(props.Library.generators))
	local version, set_version = react.UseState(0)
	local status, set_status = react.UseState(HELP)
	local canvas = react.UseRef()
	local editor = react.UseRef()
	local state = react.UseResource(
		function()
			local entity = Entity.New{Name = "procedural_editor_model", Transient = true}
			entity:AddComponent("transform")
			entity:AddComponent("visual")
			entity.visual:SetVisible(false)
			entity.visual:SetUseOcclusionCulling(false)
			local view = SceneView.New{TransparentSky = false}
			view:SetEnvironment(Environment.GetPreset(DEFAULT_ENVIRONMENT))

			function view.OnDrawGeometry()
				SceneView.DrawVisual(entity.visual)
			end

			return {
				library = props.Library,
				entity = entity,
				view = view,
				orbit = OrbitCamera.New(view:GetCamera()),
				dirty = true,
				fitted = false,
				sized = false,
				animate = true,
			}
		end,
		function(state)
			state.view:Remove()
			state.entity:Remove()
		end,
		{}
	)
	local items = react.UseMemo(
		function()
			state.generator = generator_name
			local generator = props.Library.generators[generator_name]
			state.config = table.copy(generator.defaults)
			state.dirty = true
			return build_items(
				state.library,
				state.config,
				function()
					state.dirty = true
				end,
				generator.choices or {}
			)
		end,
		{generator_name, version}
	)

	react.UseEvent("Update", function()
		local panel = canvas.current

		if not panel then return end

		local view = state.view
		local width, height = get_render_size(panel.transform:GetSize())

		if width ~= view:GetWidth() or height ~= view:GetHeight() then
			view:SetWidth(width)
			view:SetHeight(height)
			view:SetSupersample(width * height <= 900 * 600 and 2 or 1)
			state.sized = true
		end

		if state.dirty then
			state.dirty = false
			local whole, message = rebuild(state)
			set_status(whole and message .. "   " .. HELP or message)

			if whole and not state.fitted then
				view:SetAutoRender(true)
				fit(state)
				state.fitted = true
			end
		end

		if state.animate then view:Invalidate() end
	end)

	local drag = react.UseDrag{
		OnDrag = function(_, _, dx, dy)
			state.orbit:Rotate(dx, dy)
			state.orbit:Apply()
			state.view:Invalidate()
		end,
	}
	local on_mouse_input = react.UseCallback(
		function(self, button, press, local_position)
			if button == "mwheel_up" or button == "mwheel_down" then
				if press then
					state.orbit:Zoom(button == "mwheel_up" and -1 or 1)
					state.orbit:Apply()
					state.view:Invalidate()
				end

				return true
			end

			if button == "button_2" then
				state.panning = press
				state.pan_x, state.pan_y = system.GetWindow():GetMousePosition():Unpack()
				return true
			end

			return drag.OnMouseInput(self, button, press, local_position)
		end,
		{}
	)
	local on_mouse_move = react.UseCallback(
		function(self, position)
			if state.panning then
				local x, y = position.x, position.y
				state.orbit:Pan(x - state.pan_x, y - state.pan_y, state.view:GetHeight())
				state.pan_x, state.pan_y = x, y
				state.orbit:Apply()
				state.view:Invalidate()
				return true
			end

			return drag.OnGlobalMouseMove(self, position)
		end,
		{}
	)
	local on_global_mouse_input = react.UseCallback(
		function(self, button, press)
			if button == "button_2" and not press then state.panning = false end

			return drag.OnGlobalMouseInput(self, button, press)
		end,
		{}
	)
	local draw = react.UseCallback(
		function(self)
			local size = self.Owner.transform:GetSize()
			render2d.SetTexture(nil)
			render2d.SetColor(0.07, 0.08, 0.09, 1)
			render2d.DrawRect(0, 0, size.x, size.y)

			if not state.view:HasRendered() then return end

			render2d.PushTexture(state.view:GetTexture())
			render2d.PushColorUV(0, 1, 1, 0, 0)
			render2d.SetColor(1, 1, 1, 1)
			render2d.DrawRect(0, 0, size.x, size.y)
			render2d.PopColorUV()
			render2d.PopTexture()
		end,
		{}
	)
	local padding = Rect() + theme.active:GetPadding("S")
	local screen = Panel.World.transform:GetSize()
	local size = screen * SCREEN_FRACTION
	local column = {
		GrowWidth = 1,
		GrowHeight = 1,
		FitHeight = false,
		AlignmentX = "stretch",
		ChildGap = 6,
		Padding = padding,
	}
	local header = Row{layout = {GrowWidth = 1, AlignmentY = "center", ChildGap = 6}}{
		Dropdown{
			Options = sorted_keys(props.Library.generators),
			Value = generator_name,
			Padding = "XS",
			Searchable = true,
			OnSelect = function(value)
				state.fitted = false
				set_generator_name(value)
			end,
			layout = {GrowWidth = 1},
		},
		Button{
			Text = "Random seed",
			Icon = "refresh",
			Mode = "outline",
			OnClick = function()
				state.config.seed = math.random(1, 100000)
				state.dirty = true
				editor.current:UpdateValueForKey("general/seed", state.config.seed)
			end,
		},
		Button{
			Text = "Reset",
			Mode = "outline",
			Tooltip = "go back to how it was before all changes",
			OnClick = function()
				set_version(version + 1)
			end,
		},
	}
	local scene = Column{layout = column}{
		Row{layout = {GrowWidth = 1, ChildGap = 10, AlignmentY = "center"}}{
			Dropdown{
				Options = Environment.GetPresetNames(),
				Value = DEFAULT_ENVIRONMENT,
				Padding = "XS",
				OnSelect = function(value)
					state.view:SetEnvironment(Environment.GetPreset(value))
				end,
				layout = {MinSize = Vec2(180, 0), MaxSize = Vec2(180, 0), GrowWidth = 0},
			},
			Checkbox{
				Text = "Wind",
				Value = true,
				Tooltip = "keep rendering so the plant moves in the wind",
				OnChange = function(value)
					state.animate = value
				end,
			},
			Button{
				Text = "Fit view",
				Mode = "outline",
				OnClick = function()
					fit(state)
				end,
			},
		},
		PanelElement{
			Name = "ProceduralEditorCanvas",
			Ref = canvas,
			transform = true,
			layout = {GrowWidth = 1, GrowHeight = 1},
			mouse_input = {Cursor = "sizeall"},
			visual = {OnDraw = draw},
			OnMouseInput = on_mouse_input,
			OnGlobalMouseMove = on_mouse_move,
			OnGlobalMouseInput = on_global_mouse_input,
		},
		Text{Text = status, Color = "text_disabled", layout = {GrowWidth = 1}},
	}
	return Window{
		Title = props.Library.namespace:upper() .. " EDITOR",
		Size = size,
		Padding = "none",
		Position = (screen - size) / 2,
		layout = {FitHeight = false, FitWidth = false},
		OnClose = props.Close,
	}{
		Splitter{InitialSize = 400}{
			Column{layout = column}{
				header,
				ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
					PropertyEditor{
						Key = generator_name .. "/" .. version,
						Ref = editor,
						Items = items,
						KeyWidth = 150,
						layout = {GrowWidth = 1, FitWidth = false},
					},
				},
			},
			scene,
		},
	}
end)
return function(library, generator)
	return react.OpenWindow(
		"ProceduralEditor_" .. library.namespace,
		ProceduralEditor,
		{Library = library, Generator = generator}
	)
end
