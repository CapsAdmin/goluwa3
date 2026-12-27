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
local Tree = react.Element(import("goluwa/render2d/ui/widgets/tree.lua"))
local IconButton = import("goluwa/render2d/ui/widgets/icon_button.lua")
local ToolButton = react.Element(IconButton)
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local PropertyEditor = react.Element(import("goluwa/render2d/ui/widgets/property_editor.lua"))
local PanelElement = react.Element(Panel)
local render2d = import("goluwa/render2d/render2d.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local Color = import("goluwa/structs/color.lua")
local system = import("goluwa/system.lua")
local event = import("goluwa/event.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local SceneView = import("goluwa/render3d/core/scene_view.lua")
local Environment = import("goluwa/render3d/sky/environment.lua")
local OrbitCamera = import("goluwa/render3d/core/orbit_camera.lua")
local guides = import("lua/procedural/guides.lua")
local input = import("goluwa/input.lua")
local document_editor = import("lua/document_editor.lua")
local HistoryView = import("lua/history_view.lua")
local SCREEN_FRACTION = 0.9
local OUTLINE_WIDTH, SETTINGS_WIDTH = 330, 400
local SIZE_STEP = 16
local DEFAULT_ENVIRONMENT = "Studio"
local HELP = "drag to orbit, right drag to pan, wheel to zoom"
local OUTLINE_HELP = "click to select, drag an arrow to change a number, " .. HELP

-- order is a list of keys that come before the others, or nil
local function sorted_keys(tbl, order)
	local keys, places = {}, {}

	for i, key in ipairs(order or {}) do
		places[key] = i
	end

	for key in pairs(tbl) do
		keys[#keys + 1] = key
	end

	table.sort(keys, function(a, b)
		if places[a] or places[b] then
			return (places[a] or math.huge) < (places[b] or math.huge)
		end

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

-- signed is whether a number that is not below 0 can be made so, limits is the generator: ranges has {min, max} of
-- the keys that are sliders, choices a function for each key that has a list of what it can be, order a list of the keys that
-- come first
local function build_nodes(library, children, tbl, path, keys, on_change, signed, limits)
	for _, key in ipairs(keys) do
		local value = tbl[key]
		local node_key = path .. "/" .. tostring(key)
		local kind = type(value)

		if kind == "number" and limits and limits.ranges and limits.ranges[key] then
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = "number",
				Value = value,
				Min = limits.ranges[key][1],
				Max = limits.ranges[key][2],
				ShowSlider = true,
				Step = 0.01,
				Precision = 2,
				OnChange = function(_, new_value)
					tbl[key] = new_value
					on_change()
				end,
			}
		elseif kind == "number" then
			local integer = value == math.floor(value) and math.abs(value) >= 1
			local step = integer and 1 or number_step(value)
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = integer and "integer" or "number",
				Value = value,
				Min = value >= 0 and not signed and 0 or nil,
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
		elseif kind == "string" and limits and limits.choices and limits.choices[key] then
			children[#children + 1] = {
				Key = node_key,
				Text = tostring(key),
				Type = "enum",
				Options = limits.choices[key](),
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
			build_nodes(library, group.Children, value, node_key, sorted_keys(value), on_change, signed)
			children[#children + 1] = group
		end
	end
end

local function build_items(library, config, on_change, signed, limits)
	local prefixes = {}

	for key in pairs(config) do
		local value = config[key]
		local prefix = (type(value) ~= "table" or is_number_list(value)) and key:match("^(%a+)_")

		if prefix then prefixes[prefix] = (prefixes[prefix] or 0) + 1 end
	end

	local groups = {}
	local general = {}

	for _, key in ipairs(sorted_keys(config, limits and limits.order)) do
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
	build_nodes(library, children, config, "general", general, on_change, signed, limits)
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
				on_change,
				signed
			)
		else
			build_nodes(library, group_children, config, name, keys, on_change, signed, limits)
		end

		items[#items + 1] = {
			Key = name,
			Text = name:sub(1, 1):upper() .. name:sub(2),
			Children = group_children,
		}
	end

	return items
end

local function open_menu(anchor, items)
	local children = {}

	for i, item in ipairs(items) do
		children[i] = MenuItem{
			Text = item.Text,
			Icon = item.Icon,
			Tooltip = item.Tooltip,
			Disabled = item.Disabled,
			OnClick = item.OnClick,
		}
	end

	if not children[1] then return end

	Panel.OpenContextMenu(
		{
			Anchor = anchor,
			OnClose = function(self)
				self:Remove()
			end,
		},
		children
	)
	return true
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

-- brings some parts closer without turning
local function zoom_to(state, parts)
	local box

	for id, child in pairs(state.children or {}) do
		if parts[id] then
			local aabb = child.visual_primitive:GetPolygon3D():GetAABB()

			if not box then
				box = {aabb.min_x, aabb.min_y, aabb.min_z, aabb.max_x, aabb.max_y, aabb.max_z}
			else
				box = {
					math.min(box[1], aabb.min_x),
					math.min(box[2], aabb.min_y),
					math.min(box[3], aabb.min_z),
					math.max(box[4], aabb.max_x),
					math.max(box[5], aabb.max_y),
					math.max(box[6], aabb.max_z),
				}
			end
		end
	end

	if not box then return end

	local orbit = state.orbit
	local size = Vec3(box[4] - box[1], box[5] - box[2], box[6] - box[3])
	local aspect = math.min(state.view:GetWidth() / state.view:GetHeight(), 1)
	orbit:SetTarget(Vec3((box[1] + box[4]) / 2, (box[2] + box[5]) / 2, (box[3] + box[6]) / 2))
	orbit:SetDistance(
		math.max(size:GetLength() / 2, 0.05) / math.sin(math.atan(math.tan(orbit:GetFOV() / 2) * aspect)) * 1.1
	)
	orbit:Apply()
	state.view:Invalidate()
end

-- what is selected lights up for a moment on the model, and what the mouse is on in the list for as long as it is
local FLASH_SECONDS = 0.45
local FLASH = {2.2, 1.6, 0.7}
local lit_materials = setmetatable({}, {__mode = "k"})

local function get_lit(material)
	if not lit_materials[material] then
		local lit = material:Copy()
		local color = material:GetColorMultiplier()
		lit:SetColorMultiplier(Color(color.r * FLASH[1], color.g * FLASH[2], color.b * FLASH[3], color.a))
		lit_materials[material] = lit
	end

	return lit_materials[material]
end

local function update_light(state)
	if state.flash and system.GetTime() > state.flash_until then
		state.flash = nil
	end

	for id, child in pairs(state.children or {}) do
		local lit = state.pointed and state.pointed[id] or state.flash and state.flash[id]
		local material = lit and get_lit(child.part_material) or child.part_material

		if child.visual_primitive:GetMaterial() ~= material then
			child.visual_primitive:SetMaterial(material)
			state.view:Invalidate()
		end
	end
end

local function flash(state, parts)
	state.flash, state.flash_until = parts, system.GetTime() + FLASH_SECONDS
end

-- the part under a place in the picture, and where on it. x and y go from 0 to 1
local function pick(state, x, y)
	local camera, ids = state.view:GetCamera(), {}
	local viewport = camera:GetViewport()
	local direction = camera:ScreenToWorldDirection(Vec2(x * viewport.w, y * viewport.h), viewport.w, viewport.h)

	for id, child in pairs(state.children or {}) do
		ids[child.visual_primitive:GetPolygon3D()] = id
	end

	-- it is kept out of the scene, and rays pass through what is not visible
	local visual = state.entity.visual
	visual.Visible = true
	local ok, hit = pcall(
		raycast.CastClosestFromSource,
		raycast.CreateModelSource{visual},
		camera:GetPosition(),
		direction
	)
	visual.Visible = false

	if not ok then error(hit, 0) end

	if hit then return ids[hit.poly], hit.position, hit end
end

-- how long a preview may work in a frame
local PREVIEW_SECONDS = 0.012

-- parts are {mesh, material} and an id if they stay the same part when they are made again
local function show(state, parts)
	local entity, children, kept = state.entity, state.children or {}, {}
	local vertices = 0

	for index, part in ipairs(parts) do
		local id = part.id or index
		local child = children[id]

		if not child then
			child = Entity.New{Name = "procedural_editor_part_" .. id, Parent = entity}
			child:AddComponent("transform")
			child:AddComponent("visual_primitive")
		end

		if kept[id] then error("two parts with the id " .. id) end

		kept[id] = child
		local primitive = child.visual_primitive

		if primitive:GetPolygon3D() ~= part.mesh then
			primitive:SetPolygon3D(part.mesh)
		end

		-- update_light gives it this one
		child.part_material = part.material
		vertices = vertices + (part.mesh.SkinSource or part.mesh):GetVertexCount()
	end

	for id, child in pairs(children) do
		if not kept[id] then child:Remove() end
	end

	state.children = kept
	update_light(state)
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

-- a generator with preview() can show a change in parts instead of building all of it. That returns
-- {Config, Update(), Step(seconds), IsDone(), IsWhole(), GetParts(), GetStatus()}: Config is what is edited, Update takes
-- it over and Step does some of the work and returns whether there are other parts to show.
-- It can have an Outline, which is then shown as a tree with the settings of what is selected instead of all of Config:
-- {GetItems(), GetSettings(node), GetKey(name), CanDrop(drop), Drop(drop), OnChange, OnRestructure(select)}, see the garment_outline.lua
-- of the game, and Find(part id, position, hit) gives the key of the row for a place on the model.
-- With a Pose its skeleton can be shown and dragged: {GetBones() gives {{name, parent, x, y, z}, ...} with the first parent
-- at 0, Grab(index), Move(x, y, z), Roll(angle), Release(), Reset()}, GetParts then gives them bent. See pose.lua of the game.
-- With a Document next to the Outline it can be undone and saved: {History, Commit(), Release(), Step(redo), Save(),
-- SaveAs(name), Revert(), Refresh(), GetChanged(), CheckOutfitName(name), OnRestore}, see its garment_document.lua. Such a
-- preview is kept while the engine runs, so closing the window or looking at another one loses nothing
local kept = {}

local function open_preview(library, name)
	kept[library] = kept[library] or {}
	local preview = kept[library][name]

	if preview then
		preview.Document:Refresh()
		return preview
	end

	local generator = library.generators[name]
	preview = generator.preview and generator.preview()

	if preview and preview.Document then kept[library][name] = preview end

	return preview
end

local function get_changed_names(document)
	local names = {}

	for i, entry in ipairs(document:GetChanged()) do
		names[i] = entry.name
	end

	return names
end

-- what the buttons for a document show, as a string that is the same when they look the same
local function describe(document)
	local history = document.History
	local index = history:GetIndex()
	return table.concat(
		{
			index > 0 and
			history:GetEntries()[index].Name or
			"",
			history:CanRedo() and
			history:GetEntries()[index + 1].Name or
			"",
			unpack(get_changed_names(document)),
		},
		"\n"
	)
end

local function step_preview(state)
	local preview = state.preview

	if state.dirty then
		state.dirty = false
		local ok, message = pcall(preview.Update, preview)

		if not ok then return tostring(message) end
	elseif preview:IsDone() then
		return
	end

	local ok, changed = pcall(preview.Step, preview, PREVIEW_SECONDS)

	if not ok then return tostring(changed) end

	if not changed and not preview:IsDone() then return end

	local vertices = show(state, preview:GetParts())
	return ("%s, %d vertices"):format(preview:GetStatus(), vertices)
end

-- how far the mouse may go in a click
local CLICK_DISTANCE = 4

local function find_node(nodes, key)
	for _, node in ipairs(nodes) do
		if node.Key == key then return node end

		local found = node.Children and find_node(node.Children, key)

		if found then return found end
	end
end

-- the buttons at the end of a row of the outline
local function build_row_buttons(node)
	if not (node.Add or node.Switch) then return end

	local row = Panel.New{
		Name = "OutlineButtons",
		transform = true,
		layout = {
			Direction = "x",
			FitWidth = true,
			FitHeight = true,
			GrowWidth = 0,
			AlignmentY = "center",
		},
	}

	if node.Add then
		IconButton{
			Parent = row,
			Icon = "plus",
			Tooltip = "add something here",
			OnClick = function(self)
				open_menu(self, node.Add())
				return true
			end,
		}
	end

	if node.Switch then
		local off = node.IsOff()
		IconButton{
			Parent = row,
			Icon = node.Switch.Icons[off and 2 or 1],
			TextColor = off and "text_disabled" or nil,
			Tooltip = node.Switch.Tooltip,
			OnClick = function()
				node.Switch.OnClick()
				return true
			end,
		}
	end

	return row
end

local ProceduralEditor = react.Component(function(props)
	local generator_name, set_generator_name = react.UseState(props.Generator or next(props.Library.generators))
	local version, set_version = react.UseState(0)
	local status, set_status = react.UseState(HELP)
	local canvas = react.UseRef()
	local editor = react.UseRef()
	local tree = react.UseRef()
	-- of the outline: a number that changes with its rows, and the key of the selected one
	local revision, set_revision = react.UseState(0)
	local selected, set_selected = react.UseState(props.Selected)
	local _, set_description = react.UseState("")
	local history_shown, set_history_shown = react.UseState(false)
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

			local state = {
				library = props.Library,
				entity = entity,
				view = view,
				orbit = OrbitCamera.New(view:GetCamera()),
				dirty = true,
				fitted = false,
				sized = false,
				animate = true,
			}
			state.guides = guides.New(state)
			return state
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
			state.preview = open_preview(props.Library, generator_name)
			state.config = state.preview and state.preview.Config or table.copy(generator.defaults)
			state.dirty = true
			state.outline = state.preview and state.preview.Outline
			state.pointed, state.flash = nil, nil
			local document = state.preview and state.preview.Document
			state.document = document

			if document then
				function document.OnRestore(focus)
					state.dirty = true
					state.revision = (state.revision or 0) + 1
					set_revision(state.revision)
					set_description(describe(document))

					if focus then set_selected(focus) end
				end
			end

			if state.outline then
				function state.outline.OnChange(name, key, select)
					state.dirty = true

					if not document then return end

					document:Commit(name, key, input.IsMouseDown("button_1"), state.node and state.node.Key, select)
					set_description(describe(document))
				end

				function state.outline.OnRestructure(select)
					state.revision = (state.revision or 0) + 1
					set_revision(state.revision)

					if select then set_selected(select) end
				end

				return
			end

			return build_items(
				state.library,
				state.config,
				function()
					state.dirty = true
				end,
				state.preview ~= nil,
				generator
			)
		end,
		{generator_name, version}
	)
	local outline, document = state.outline, state.document

	react.UseEvent("ShowProceduralGenerator", function(library, name, key)
		if library ~= props.Library then return end

		if name ~= generator_name then
			state.fitted = false
			set_generator_name(name)
		end

		set_selected(key)
	end)

	local function save()
		local _, message = document:Save()
		set_status(message)
		set_description(describe(document))
		-- numbers go back to other ones now, and a garment may be worn by others
		state.revision = (state.revision or 0) + 1
		set_revision(state.revision)
	end

	local function save_as()
		import("lua/name_prompt.lua"){
			Title = "SAVE AS",
			Text = generator_name .. "_2",
			Validate = function(text)
				return document:CheckOutfitName(text)
			end,
			OnSubmit = function(text)
				local name, message = document:SaveAs(text)
				set_status(name and "saved " .. name or message)

				if name then
					state.fitted = false
					set_generator_name(name)
				end
			end,
		}
	end

	react.UseEvent("WindowKeyInput", function(_, key, press)
		if not document or not input.IsControlDown() then return end

		if key == "s" then
			if press then save() end

			return true
		end

		if key ~= "z" and key ~= "y" or document_editor.IsTyping() then return end

		if press and not state.guides.drag then
			document:Step(key == "y" or input.IsShiftDown())
		end

		return true
	end)

	local outline_items = react.UseMemo(function()
		return outline and outline:GetItems()
	end, {outline, revision})
	local node = outline and (find_node(outline_items, selected) or outline_items[1])
	local selected_key = node and node.Key
	state.node = node
	local settings = react.UseMemo(
		function()
			if not node then return end

			local title, help, items = outline:GetSettings(node)
			return {title = title, help = help, items = items}
		end,
		{outline, revision, selected_key}
	)

	react.UseEffect(
		function()
			if not (node and tree.current) then return end

			-- a list has nothing to set, what is in it is what one looks for
			tree.current:ExpandToKey(node.IsList and node.Children[1] and node.Children[1].Key or selected_key)
			tree.current:SetSelectedKey(selected_key)
			tree.current:EnsureVisible(selected_key)
		end,
		{outline, revision, selected_key}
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

		local message, whole

		if state.preview then
			message = step_preview(state)
			whole = message and state.preview:IsWhole()
		elseif state.dirty then
			state.dirty = false
			whole, message = rebuild(state)
		end

		if state.pose_changed and state.preview and not state.dirty then
			show(state, state.preview:GetParts())
		end

		state.pose_changed = nil

		if message then
			set_status(whole and message .. "   " .. (state.outline and OUTLINE_HELP or HELP) or message)

			if whole and not state.fitted then
				view:SetAutoRender(true)
				fit(state)
				state.fitted = true
			end
		end

		update_light(state)

		if state.document and not input.IsMouseDown("button_1") then
			state.document:Release()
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
				if press and not state.guides:Roll(button == "mwheel_up" and 1 or -1) then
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

			if button == "button_1" and press then
				if state.guides:Press(self:GetPointer():GetPosition()) then return true end

				state.pressed = self:GetPointer():GetPosition():Copy()
			end

			return drag.OnMouseInput(self, button, press, local_position)
		end,
		{}
	)
	local on_mouse_move = react.UseCallback(
		function(self, position)
			if state.guides:Move(position) then return true end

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

			if button == "button_1" and not press and state.guides:Release() then
				return true
			end

			-- a click that did not turn the model selects what it is on
			if button == "button_1" and not press and state.pressed then
				local at, from = self:GetPointer():GetPosition(), state.pressed
				state.pressed = nil

				if state.outline and (at - from):GetLength() < CLICK_DISTANCE then
					local spot, size = self.transform:GlobalToLocal(at), self.transform:GetSize()
					local id, position, hit = pick(state, spot.x / size.x, spot.y / size.y)
					local key = id and state.preview:Find(id, position, hit)

					if key then
						flash(state, {[id] = true})
						set_selected(key)
					end
				end
			end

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
			state.settings_editor = editor.current
			-- what is outside of the picture is not drawn over the rest of the window
			render2d.PushClipRect(0, 0, size.x, size.y)

			if state.bones_shown and state.fitted and state.preview and state.preview.Pose then
				state.guides:DrawBones(self.Owner, state.preview.Pose)
			else
				state.guides:HideBones()
			end

			state.guides:Draw(self.Owner)
			render2d.PopClip()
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
	local changed = document and get_changed_names(document)
	local dirty = changed and changed[1] ~= nil
	local tools

	if document then
		local history = document.History
		local entries, index = history:GetEntries(), history:GetIndex()

		local function step_button(icon, enabled, tooltip, redo)
			return ToolButton{
				-- a button does not change its icon color, so it is another one
				Key = icon .. tostring(enabled),
				Icon = icon,
				TextColor = not enabled and "text_disabled" or nil,
				Disabled = not enabled,
				Tooltip = tooltip,
				OnClick = function()
					document:Step(redo)
					return true
				end,
			}
		end

		tools = Row{layout = {GrowWidth = 1, AlignmentY = "center", ChildGap = 6}}{
			step_button(
				"undo",
				history:CanUndo(),
				history:CanUndo() and
					"undo " .. entries[index].Name .. " (ctrl+z)" or
					"nothing to undo",
				false
			),
			step_button(
				"redo",
				history:CanRedo(),
				history:CanRedo() and
					"redo " .. entries[index + 1].Name .. " (ctrl+y)" or
					"nothing to redo",
				true
			),
			ToolButton{
				Key = "history",
				Icon = "menu",
				Tooltip = "all steps",
				OnClick = function()
					set_history_shown(not history_shown)
					return true
				end,
			},
			Button{
				Text = "Save",
				Mode = "outline",
				Disabled = not dirty,
				Tooltip = dirty and
					"write " .. table.concat(changed, ", ") .. " (ctrl+s)" or
					"nothing was changed",
				OnClick = save,
			},
			Button{
				Text = "Save as",
				Mode = "outline",
				Tooltip = "write it under another name, and leave this one as it was",
				OnClick = save_as,
			},
			Button{
				Text = "Revert",
				Mode = "outline",
				Disabled = not dirty,
				Tooltip = "go back to what was saved. This can be undone",
				OnClick = function()
					document:Revert(state.node and state.node.Key)
				end,
			},
		}
	end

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
		not state.preview and
		Button{
			Text = "Random seed",
			Icon = "refresh",
			Mode = "outline",
			OnClick = function()
				state.config.seed = math.random(1, 100000)
				state.dirty = true
				editor.current:UpdateValueForKey("general/seed", state.config.seed)
			end,
		} or
		nil,
		not document and
		Button{
			Text = "Reset",
			Mode = "outline",
			Tooltip = "go back to how it was before all changes",
			OnClick = function()
				set_version(version + 1)
			end,
		} or
		nil,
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
			not outline and
			Checkbox{
				Text = "Wind",
				Value = true,
				Tooltip = "keep rendering so the plant moves in the wind",
				OnChange = function(value)
					state.animate = value
				end,
			} or
			nil,
			Button{
				Text = outline and "View all" or "Fit view",
				Mode = "outline",
				OnClick = function()
					fit(state)
				end,
			},
			outline and
			Button{
				Text = "Zoom to selected",
				Mode = "outline",
				OnClick = function()
					if state.node then zoom_to(state, state.node.Parts) end
				end,
			} or
			nil,
			state.preview and
			state.preview.Pose and
			Checkbox{
				Text = "Skeleton",
				Value = state.bones_shown == true,
				Tooltip = "show the bones through the model. Drag a joint to pose it, and use the wheel while dragging to turn it",
				OnChange = function(value)
					state.bones_shown = value
				end,
			} or
			nil,
			state.preview and
			state.preview.Pose and
			Button{
				Text = "Reset pose",
				Mode = "outline",
				OnClick = function()
					state.preview.Pose:Reset()
					state.pose_changed = true
				end,
			} or
			nil,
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
	local content

	if outline then
		content = Splitter{Key = "outline", InitialSize = OUTLINE_WIDTH}{
			Column{layout = column}{
				header,
				tools,
				ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
					Tree{
						Key = generator_name .. "/" .. version,
						Ref = tree,
						Items = outline_items,
						FlattenSingleRoot = true,
						CustomPanelPosition = "after_label",
						OnGetNodePanel = build_row_buttons,
						OnIsNodeDimmed = function(node)
							return node.IsOff and node.IsOff()
						end,
						OnSelect = function(node, key)
							flash(state, node.Parts)
							set_selected(key)
						end,
						OnNodeHover = function(node, _, _, _, hovered)
							if hovered then
								state.pointed = not node.IsRoot and node.Parts or nil
							elseif state.pointed == node.Parts then
								state.pointed = nil
							end
						end,
						OnNodeContextMenu = function(node)
							return open_menu(nil, node.Menu and node.Menu() or node.Add and node.Add() or {})
						end,
						OnCanDragNode = function(node)
							return node.List ~= nil and not node.IsList and not node.Fixed
						end,
						OnCanDropInside = function(node)
							return node.IsList == true
						end,
						OnCanDrop = function(drop)
							return outline:CanDrop(drop)
						end,
						OnDrop = function(drop)
							return outline:Drop(drop)
						end,
					},
				},
			},
			Splitter{InitialSize = size.x - OUTLINE_WIDTH - SETTINGS_WIDTH}{
				scene,
				Column{layout = column}{
					Text{Text = settings.title, Font = "body_strong M", layout = {GrowWidth = 1}},
					Text{
						Text = settings.help,
						Color = "text_disabled",
						Wrap = true,
						layout = {GrowWidth = 1},
					},
					settings.items[1] and
					ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
						PropertyEditor{
							-- rows are made anew only for another item or when there are others
							Key = generator_name .. "/" .. version .. "/" .. selected_key,
							Ref = editor,
							Items = settings.items,
							KeyWidth = 165,
							layout = {GrowWidth = 1, FitWidth = false},
						},
					} or
					nil,
				},
			},
		}
	else
		content = Splitter{Key = "all", InitialSize = 400}{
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
		}
	end

	return Window{
		Title = (props.Title or props.Library.namespace:upper() .. " EDITOR") .. (dirty and " *" or ""),
		Size = size,
		Padding = "none",
		Position = (screen - size) / 2,
		layout = {FitHeight = false, FitWidth = false},
		OnClose = props.Close,
	}{
		content,
		document and
		history_shown and
		react.Portal{Target = Panel.World}{
			HistoryView{
				Key = generator_name,
				History = document.History,
				Size = Vec2(300, 420),
				Position = Vec2(screen.x - 312, 80),
				OnClose = function()
					set_history_shown(false)
				end,
			},
		} or
		nil,
	}
end)

-- options: Title of the window, Show to go to the generator when the window is open with another one already, Focus is
-- the name of what is selected in the Outline
return function(library, generator, options)
	options = options or {}
	local preview = options.Focus and open_preview(library, generator)
	local selected = preview and preview.Outline and preview.Outline:GetKey(options.Focus)
	local window = react.OpenWindow(
		"ProceduralEditor_" .. library.namespace,
		ProceduralEditor,
		{Library = library, Generator = generator, Selected = selected, Title = options.Title}
	)

	if options.Show then
		event.Call("ShowProceduralGenerator", library, generator, selected)
	end

	return window
end
