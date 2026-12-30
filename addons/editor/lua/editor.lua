local ffi = require("ffi")
local Rect = import("goluwa/structs/rect.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local objects = import("goluwa/objects/objects.lua")
local Entity = import("goluwa/entities/entity.lua")
local input = import("goluwa/input.lua")
local event = import("goluwa/event.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local Gizmo = import("lua/gizmo.lua")
local highlight = import("lua/highlight.lua")
-- those that take the mouse in the view. In one table as the function of the window is at the limit of 60 upvalues
-- gives the flex component its button
import("lua/flex_target.lua")
local tools = {
	render2d = import("goluwa/render2d/render2d.lua"),
	brush = import("lua/brush_editor.lua"),
	terrain = import("lua/terrain_editor.lua"),
	drag = import("lua/drag_tool.lua"),
	stage = import("lua/stage.lua"),
	entity_mix = import("lua/entity_mix.lua"),
}
local Brush = import("goluwa/entities/components/brush.lua")
local static_world = import("goluwa/entities/components/static_world.lua")
local units = import("goluwa/static_world/units.lua")
local Breadcrumb = react.Element(import("goluwa/render2d/ui/widgets/breadcrumb.lua"))
local IconButton = react.Element(import("goluwa/render2d/ui/widgets/icon_button.lua"))
local MenuBar = react.Element(import("goluwa/render2d/ui/widgets/menu_bar.lua"))
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local MenuSpacer = import("goluwa/render2d/ui/elements/menu_spacer.lua")
local PropertyEditor = react.Element(import("goluwa/render2d/ui/widgets/property_editor.lua"))
local ScrollablePanel = react.Element(import("goluwa/render2d/ui/elements/scrollable_panel.lua"))
local Splitter = react.Element(import("goluwa/render2d/ui/elements/splitter.lua"))
local Column = react.Element(import("goluwa/render2d/ui/elements/column.lua"))
local TextEdit = react.Element(import("goluwa/render2d/ui/elements/text_edit.lua"))
local EntityTree = react.Element(import("goluwa/render2d/ui/widgets/entity_tree.lua"))
local Window = react.Element(import("goluwa/render2d/ui/widgets/window.lua"))
local PanelElement = react.Element(Panel)
local nearby = import("lua/nearby.lua")
local scene = import("goluwa/entities/scene.lua")
local scene_export = import("goluwa/render3d/tools/scene_export.lua")
local prefab = import("goluwa/entities/prefab.lua")
local prefab_tools = import("lua/prefab_tools.lua")
local part_presets = import("lua/part_presets.lua")
local players = import("goluwa/network/players.lua")
local network = import("goluwa/network/network.lua")
local scene_sync = import("goluwa/network/scene_sync.lua")
local name_prompt = import("lua/name_prompt.lua")
local part_tools = import("lua/part_tools.lua")
local AssetBrowser = import("lua/asset_browser.lua")
local vfs = import("goluwa/vfs.lua")
local View = import("goluwa/render3d/core/view.lua")
local camera = import("lua/camera.lua")
local picker = import("lua/picker.lua")
local editor_history = import("lua/editor_history.lua")
local HistoryPanel = import("lua/history_panel.lua")
local history = editor_history.history
local COMPONENT_ORDER = {
	"prefab",
	"script",
	"dressed_body",
	"head_shape",
	"transform",
	"model",
	"visual",
	"rigid_body",
	"network",
}
local NEARBY_COUNT = 10
local NEARBY_SETTLE_TIME = 0.3
local SPAWN_DISTANCE = 200
local BRUSH_MATERIAL = "dev/dev_measuregeneric01"
local BRUSH_GRID = 8

-- the local player's pose, which the T-pose option holds still
local function get_player_pose()
	local player = players.GetLocal()
	return player and player:IsValid() and player.character_pose or nil
end

local function is_hidden(entity, editor_window)
	if entity == editor_window then return true end

	if entity.Type == "panel_context_menu" then return true end

	if entity:GetName() == "TooltipOverlay" then return true end

	if entity.visual_primitive then return true end

	return false
end

local function entity_tree_filter_callback(entity, editor_window)
	if is_hidden(entity, editor_window) then return true end

	local parent = entity:GetRoot(1) or NULL

	if parent:IsValid() and is_hidden(parent, editor_window) then return true end

	return false
end

local function get_focus_bounds(entity)
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
	local found = false

	local function add(visual)
		local aabb = visual:GetWorldAABB()

		if aabb and aabb.min_x <= aabb.max_x then
			found = true
			min_x, min_y, min_z = math.min(min_x, aabb.min_x),
			math.min(min_y, aabb.min_y),
			math.min(min_z, aabb.min_z)
			max_x, max_y, max_z = math.max(max_x, aabb.max_x),
			math.max(max_y, aabb.max_y),
			math.max(max_z, aabb.max_z)
		end
	end

	if entity.visual then add(entity.visual) end

	for _, child in ipairs(entity:GetChildrenList()) do
		if child.visual then add(child.visual) end
	end

	if found then
		local dx, dy, dz = max_x - min_x, max_y - min_y, max_z - min_z
		return Vec3((min_x + max_x) / 2, (min_y + max_y) / 2, (min_z + max_z) / 2),
		math.sqrt(dx * dx + dy * dy + dz * dz) / 2
	end

	if entity.transform then return entity.transform:GetWorldPosition(), 0 end
end

local function view_from_front(entity)
	local center, radius = get_focus_bounds(entity)

	if not center then return end

	camera.ViewFromFront(
		center,
		camera.GetFramingDistance(radius),
		entity.transform:GetWorldMatrix():GetRotation()
	)
end

local function go_to_entity(entity)
	local center, radius = get_focus_bounds(entity)

	if not center then return end

	camera.SetPosition(center - camera.GetRotation():GetForward() * camera.GetFramingDistance(radius))
end

local function get_spawn_position()
	local position = camera.GetPosition()
	local forward = camera.GetRotation():GetForward()
	local hit = tools.terrain.CastSurface(position, forward)

	if hit and (hit - position):GetLength() < SPAWN_DISTANCE then return hit end

	return position + forward * 4
end

local function can_edit_components(entity)
	return entity ~= Entity.World and entity ~= Panel.World and not entity:GetSingleton()
end

-- the value another entity gets when a property was changed from old to new on the first: of a value with several
-- parts only the parts that changed are taken over, anything else is the new value whole
local function merge_changed_parts(old_value, new_value, other_value)
	if
		type(old_value) ~= "cdata" or
		type(new_value) ~= "cdata" or
		type(other_value) ~= "cdata" or
		not new_value.Unpack or
		ffi.typeof(old_value) ~= ffi.typeof(new_value) or
		ffi.typeof(other_value) ~= ffi.typeof(new_value) or
		-- the parts of a rotation mean nothing one at a time
		new_value.GetConjugated
	then
		return type(new_value) == "cdata" and new_value:Copy() or new_value
	end

	local old_parts = {old_value:Unpack()}
	local new_parts = {new_value:Unpack()}
	local parts = {other_value:Unpack()}

	for i = 1, #new_parts do
		if old_parts[i] ~= new_parts[i] then parts[i] = new_parts[i] end
	end

	return ffi.typeof(new_value)(unpack(parts))
end

local function rest_pose_item(h)
	return MenuItem{
		Text = "T-pose" .. (tools.stage.Get("Pose") == "rest" and " (on)" or " (off)"),
		Icon = "entity",
		Disabled = not get_player_pose(),
		OnClick = function()
			tools.stage.Set("Pose", tools.stage.Get("Pose") == "rest" and "live" or "rest")
		end,
	}
end

-- menu entries a document brings as plain tables (Text, Icon, Disabled, Tooltip, OnClick, Items, or Spacer) become
-- menu items
local function to_menu_items(entries)
	local items = {}

	for i, entry in ipairs(entries) do
		if entry.Spacer then
			items[i] = MenuSpacer{}
		else
			items[i] = MenuItem{
				Text = entry.Text,
				Icon = entry.Icon,
				Disabled = entry.Disabled,
				Tooltip = entry.Tooltip,
				OnClick = entry.OnClick,
				Items = entry.Items and
					function()
						return to_menu_items(type(entry.Items) == "function" and entry.Items() or entry.Items)
					end or
					nil,
			}
		end
	end

	return items
end

local function view_menu_items(h)
	return {
		MenuItem{
			Text = "Stage",
			Icon = "user",
			Tooltip = "how the character stands, where it looks and what is seen around it while it is edited",
			Disabled = not get_player_pose(),
			OnClick = tools.stage.Open,
		},
		rest_pose_item(h),
		MenuItem{
			Text = "Reset view position",
			Icon = "target",
			OnClick = h.reset_view,
		},
		MenuItem{
			Text = "Reset zoom (R)",
			Icon = "reset",
			Disabled = not camera.IsZoomed(),
			OnClick = camera.ResetZoom,
		},
	}
end

-- the tools of the TOOLS menu, done to what is selected in the editor whose handlers are given
-- does a tool to each of the given entities as one step of the history. The tool is given the
-- entity and what to set a property with
local function run_tool(name, entities, tool)
	editor_history.Begin(name)

	for _, entity in ipairs(entities) do
		if entity:IsValid() then tool(entity, editor_history.SetProperty) end
	end

	editor_history.End()
end

local function scale_selection(h)
	local roots = h.get_selection_roots()

	name_prompt{
		Title = "SCALE THIS AND CHILDREN",
		Text = "1",
		Hint = "how many times larger",
		Validate = function(text)
			local factor = tonumber(text)

			if not factor or factor <= 0 then return "a number above 0" end
		end,
		OnSubmit = function(text)
			local factor = tonumber(text)

			run_tool("scale by " .. text, roots, function(entity, set)
				part_tools.Scale(entity, factor, set)
			end)
		end,
	}
end

local function mirror_selection(h, axis)
	run_tool("mirror along " .. axis, h.get_selection_roots(), function(entity, set)
		part_tools.Mirror(entity, axis, set)
	end)
end

local function clone_and_mirror_selection(h, axis)
	editor_history.Begin("clone and mirror along " .. axis)
	local clones = h.clone_entities(h.get_changeable_roots())

	run_tool("mirror", clones, function(entity, set)
		part_tools.Mirror(entity, axis, set)
	end)

	editor_history.End()
end

local function round_selection(h)
	run_tool("round numbers", h.get_selection_roots(), function(entity, set)
		part_tools.RoundNumbers(entity, set)
	end)
end

-- the bones of the model that is selected, or that what is selected is on, are all listed among the
-- bones it changes
local function populate_bones(h)
	local boned = part_tools.FindBoned(h.get_selection_roots()[1])

	if not boned then return end

	editor_history.Begin("populate " .. boned:GetName() .. " with bones")
	local bone_pose = editor_history.EnsureComponent(boned, "bone_pose")
	part_tools.PopulateBones(boned, bone_pose, editor_history.SetProperty)
	editor_history.End()
	h.set_selected_target(boned)
end

local function make_menu_items(h)
	local f = h.f
	return {
		{
			Text = "FILE",
			Items = function()
				local items = {
					MenuItem{
						Text = "asset browser",
						Icon = "folder",
						OnClick = function()
							AssetBrowser{Key = "AssetBrowserWindow"}
						end,
					},
					MenuItem{
						Text = f.document.SaveText or
							#h.get_unsaved() > 0 and
							("save prefabs (" .. table.concat(h.get_unsaved(), ", ") .. ")") or
							"save prefabs",
						Icon = "save",
						Disabled = #h.get_unsaved() == 0 and not f.document.OnSave,
						Tooltip = "write the prefabs that were changed to their files (ctrl + s)",
						OnClick = h.save_prefabs,
					},
					MenuItem{
						Text = "revert prefabs",
						Icon = "undo",
						Disabled = #h.get_unsaved() == 0,
						Tooltip = "drop the changes to prefabs that are not saved",
						OnClick = h.revert_prefabs,
					},
					f.document.Kind == "scene" and
					MenuItem{
						Text = "save scene",
						Icon = "save",
						OnClick = function()
							name_prompt{
								Title = "SAVE SCENE",
								Text = f.scene_name or "scene",
								Options = {
									{Key = "materials", Text = "materials", Value = f.scene_save_options.materials},
									{Key = "models", Text = "models (with their materials)", Value = f.scene_save_options.models},
									{Key = "terrain", Text = "terrain", Value = f.scene_save_options.terrain},
									{
										Key = "textures",
										Text = "textures (with their materials)",
										Value = f.scene_save_options.textures,
									},
								},
								OnSubmit = function(name, options)
									name = name:gsub("[^%w_%-%. ]", "_")
									f.scene_name = name
									f.scene_save_options = options
									options.materials = options.materials or options.textures or options.models
									local stats = scene_export.Save(name, options)
									logf(
										"saved %d entities to %s, %d materials, %d models, %d terrains, %d textures (%.1f mb), %d failed to load back, %d differ after loading, %d textures could not be read\n",
										stats.entities,
										scene.GetPath(name),
										stats.materials,
										stats.models,
										stats.terrains,
										stats.copied_textures,
										stats.bytes / 1048576,
										table.count(stats.failed),
										table.count(stats.mismatched),
										table.count(stats.missing_textures)
									)
								end,
							}
						end,
					} or
					nil,
					f.document.Kind == "scene" and
					MenuItem{
						Text = "load scene",
						Icon = "folder_open",
						Items = function()
							local items = {}

							for _, name in ipairs(vfs.Find(scene.GetDirectory()) or {}) do
								if name:find("^[%w_%-%. ]+$") and vfs.IsFile(scene.GetPath(name)) then
									items[#items + 1] = MenuItem{
										Text = name,
										Icon = "file",
										OnClick = function()
											f.scene_name = name
											editor_history.Barrier("a scene was loaded")
											scene.LoadAsync(name)
										end,
									}
								end
							end

							return items
						end,
					} or
					nil,
				}
				-- a table with holes would lose what follows them
				local list = {}

				for i = 1, table.maxn(items) do
					if items[i] then list[#list + 1] = items[i] end
				end

				-- what the document itself can do: an outfit is worn, cleared, loaded
				if f.document.GetFileItems then
					list[#list + 1] = MenuSpacer{}

					for _, item in ipairs(to_menu_items(f.document.GetFileItems())) do
						list[#list + 1] = item
					end
				end

				list[#list + 1] = MenuSpacer{}
				list[#list + 1] = MenuItem{
					Text = "Exit",
					Icon = "close",
					OnClick = h.close,
				}
				return list
			end,
		},
		{
			Text = "EDIT",
			Items = function()
				local entries = history:GetEntries()
				local undo_entry = entries[history:GetIndex()]
				local redo_entry = entries[history:GetIndex() + 1]
				return {
					MenuItem{
						Text = undo_entry and ("Undo " .. undo_entry.Name) or "Undo",
						Icon = "undo",
						Disabled = not undo_entry,
						OnClick = function()
							history:Undo()
						end,
					},
					MenuItem{
						Text = redo_entry and ("Redo " .. redo_entry.Name) or "Redo",
						Icon = "redo",
						Disabled = not redo_entry,
						OnClick = function()
							history:Redo()
						end,
					},
					MenuSpacer{},
					MenuItem{
						Text = "Cut (ctrl + x)",
						Icon = "move",
						Disabled = not h.get_changeable_roots()[1],
						OnClick = h.cut_selection,
					},
					MenuItem{
						Text = f.cut and f.cut:IsValid() and ("Paste " .. f.cut:GetName() .. " (ctrl + v)") or "Paste (ctrl + v)",
						Icon = "paste",
						Disabled = not h.can_paste_into_selected(),
						OnClick = h.paste_into_selected,
					},
					MenuItem{
						Text = "Clone",
						Icon = "copy",
						Disabled = not h.get_changeable_roots()[1],
						OnClick = function()
							h.clone_entities(h.get_selection_roots())
						end,
					},
					MenuItem{
						Text = "Delete (delete)",
						Icon = "trash",
						Disabled = not h.get_changeable_roots()[1],
						OnClick = function()
							h.remove_entities(h.get_selection_roots())
						end,
					},
					MenuSpacer{},
					MenuItem{
						Text = "History",
						Icon = "menu",
						OnClick = function()
							HistoryPanel()
						end,
					},
					MenuItem{
						Text = "Clear history",
						Icon = "trash",
						Disabled = #entries == 0,
						OnClick = function()
							history:Clear()
						end,
					},
				}
			end,
		},
		{
			Text = "TOOLS",
			Items = function()
				local selected = h.get_selection_roots()
				local none = not selected[1]
				local changeable = h.get_changeable_roots()

				local function axis_items(run)
					local items = {}

					for i, axis in ipairs{"x", "y", "z"} do
						items[i] = MenuItem{
							Text = "along " .. axis,
							OnClick = function()
								run(axis)
							end,
						}
					end

					return items
				end

				return {
					MenuItem{
						Text = "Scale this and children",
						Icon = "scale",
						Disabled = none,
						OnClick = function()
							scale_selection(h)
						end,
					},
					MenuItem{
						Text = "Mirror this and children",
						Icon = "transform",
						Disabled = none,
						Items = function()
							return axis_items(function(axis)
								mirror_selection(h, axis)
							end)
						end,
					},
					MenuItem{
						Text = "Clone and mirror this and children",
						Icon = "copy",
						Disabled = not changeable[1],
						Items = function()
							return axis_items(function(axis)
								clone_and_mirror_selection(h, axis)
							end)
						end,
					},
					MenuSpacer{},
					MenuItem{
						Text = "Round numbers",
						Icon = "edit",
						Disabled = none,
						OnClick = function()
							round_selection(h)
						end,
					},
					MenuItem{
						Text = "Populate with bones",
						Icon = "entity",
						Disabled = not (selected[1] and part_tools.FindBoned(selected[1])),
						OnClick = function()
							populate_bones(h)
						end,
					},
				}
			end,
		},
		{
			Text = "GIZMO",
			Items = function()
				local function add_gizmo_menu_item(icon, label, setter, value, current)
					if value == current then label = label .. " (active)" end

					return MenuItem{
						Text = label,
						Icon = icon,
						OnClick = function()
							setter(value)
						end,
					}
				end

				-- the sizes a grid can have, with the one it has marked. Without one, shift still snaps
				local function add_grid_menu(label, kind, sizes, unit)
					local current = Gizmo.GetGrid(kind)
					return MenuItem{
						Text = label .. (current > 0 and (" (" .. current .. unit .. ")") or " (off)"),
						Icon = "grid",
						Items = function()
							local items = {}

							for i, size in ipairs(sizes) do
								local text = size == 0 and "off" or (size .. unit)

								if size == current then text = text .. " (active)" end

								items[i] = MenuItem{
									Text = text,
									OnClick = function()
										Gizmo.SetGrid(kind, size)
									end,
								}
							end

							return items
						end,
					}
				end

				local function add_gizmo_feature_item(name, label)
					local enabled = Gizmo.GetFeature(name)
					return MenuItem{
						Text = label .. (enabled and " (on)" or " (off)"),
						OnClick = function()
							Gizmo.SetFeature(name, not enabled)
						end,
					}
				end

				return {
					add_gizmo_menu_item("move", "Move", Gizmo.SetMode, "move", Gizmo.GetMode()),
					add_gizmo_menu_item("rotate", "Rotate", Gizmo.SetMode, "rotate", Gizmo.GetMode()),
					add_gizmo_menu_item("scale", "Scale", Gizmo.SetMode, "scale", Gizmo.GetMode()),
					add_gizmo_menu_item("transform", "Combined", Gizmo.SetMode, "combined", Gizmo.GetMode()),
					MenuSpacer{},
					add_gizmo_feature_item("move_axes", "Move arrows"),
					add_gizmo_feature_item("move_planes", "Move planes"),
					add_gizmo_feature_item("rotate_arcs", "Rotation arcs"),
					add_gizmo_feature_item("rotate_view", "Screen rotation ring (alt)"),
					add_gizmo_feature_item("scale_axes", "Scale spheres"),
					add_gizmo_feature_item("box_corners", "Box corners"),
					add_gizmo_feature_item("box_faces", "Box faces"),
					MenuSpacer{},
					add_grid_menu("Position grid", "position", {0, 0.01, 0.05, 0.1, 0.25, 0.5, 1}, " m"),
					add_grid_menu("Angle grid", "angle", {0, 1, 5, 15, 45, 90}, "°"),
					MenuSpacer{},
					MenuItem{
						Text = "Reset pivot",
						Icon = "move",
						Disabled = not Gizmo.HasPivot(),
						OnClick = function()
							Gizmo.ResetPivot()
						end,
					},
					MenuSpacer{},
					add_gizmo_menu_item("cube", "Local Space", Gizmo.SetSpace, "local", Gizmo.GetSpace()),
					add_gizmo_menu_item("world", "World Space", Gizmo.SetSpace, "world", Gizmo.GetSpace()),
				}
			end,
		},
		{
			Text = "VIEW",
			Items = function()
				local items = view_menu_items(h)

				-- what the document itself has to show: an outfit has how the view follows its head
				if f.document.GetViewItems then
					items[#items + 1] = MenuSpacer{}

					for _, item in ipairs(to_menu_items(f.document.GetViewItems())) do
						items[#items + 1] = item
					end
				end

				items[#items + 1] = MenuSpacer{}
				items[#items + 1] = MenuItem{
					Text = "Clear solo and mute",
					Icon = "eye",
					Disabled = not f.mix:IsAny(),
					OnClick = ||->f.mix:Clear(),
				}
				items[#items + 1] = MenuItem{
					Text = "Show nearby" .. (f.nearby and " (on)" or " (off)"),
					Icon = "target",
					OnClick = function()
						f.nearby = not f.nearby
						f.nearby_dirty = true
						h.tree.current:SetNearbyRoot(f.nearby and Entity.World or nil)
					end,
				}
				items[#items + 1] = MenuItem{
					Text = "Show transient entities" .. (f.transient and " (on)" or " (off)"),
					Icon = "eye",
					OnClick = function()
						h.set_transient(not f.transient)
					end,
				}
				return items
			end,
		},
	}
end

-- the parts that can be added under parent, a spacer between categories
local function add_part_menu(h, parent, owner)
	return MenuItem{
		Text = "Add",
		Icon = "plus",
		Items = function()
			local items = {}
			local category

			for _, preset in ipairs(part_presets.GetList()) do
				local info = preset.Info

				if category and category ~= info.Category then
					items[#items + 1] = MenuSpacer{}
				end

				category = info.Category
				items[#items + 1] = MenuItem{
					Text = info.Label or preset.Name,
					Icon = info.Icon,
					OnClick = function()
						h.add_part(preset.Name, parent, owner)
					end,
				}
			end

			return items
		end,
	}
end

-- in_view is a menu opened in the scene instead of on a row of the tree, which also has what belongs to the view
local function open_node_menu(node, h, in_view)
	local f = h.f

	if node.OwnerGroup then
		if node.Root ~= Entity.World then return false end

		Panel.OpenContextMenu(
			{
				OnClose = function(self)
					self:Remove()
				end,
			},
			{
				-- what belongs to the view comes first, the pose before anything as it is used the most
				in_view and
				rest_pose_item(h) or
				nil,
				in_view and
				MenuItem{
					Text = "Reset view position",
					Icon = "target",
					OnClick = h.reset_view,
				} or
				nil,
				in_view and
				MenuItem{
					Text = "Reset zoom (R)",
					Icon = "reset",
					Disabled = not camera.IsZoomed(),
					OnClick = camera.ResetZoom,
				} or
				nil,
				in_view and
				MenuSpacer{} or
				nil,
				add_part_menu(h, node.Root, node.Owner),
				MenuItem{
					Text = "Prefab",
					Icon = "layers",
					OnClick = function()
						h.pick_child_prefab(node.Root, node.Owner)
					end,
				},
				MenuItem{
					Text = "Brush",
					Icon = "cube",
					OnClick = function()
						h.create_brush(node.Root)
					end,
				},
				h.can_paste(node.Root) and
				MenuItem{
					Text = "Paste " .. f.cut:GetName(),
					Icon = "paste",
					OnClick = function()
						h.paste_into(node.Root, node.Owner)
					end,
				} or
				nil,
			}
		)
		return true
	end

	local entity = node.Entity

	if not entity then return false end

	local editing = f.stack[#f.stack]
	local can_create_shapes = entity:GetRoot() == Entity.World
	local is_edit_root = entity == editing
	local can_remove = can_edit_components(entity) and not is_edit_root

	if not can_create_shapes and not can_remove and not in_view then return false end

	local has_above_remove = can_create_shapes
	Panel.OpenContextMenu(
		{
			OnClose = function(self)
				self:Remove()
			end,
		},
		{
			in_view and
			rest_pose_item(h) or
			nil,
			in_view and
			MenuItem{
				Text = "Reset view position",
				Icon = "target",
				OnClick = h.reset_view,
			} or
			nil,
			in_view and
			MenuItem{
				Text = "Reset zoom (R)",
				Icon = "reset",
				Disabled = not camera.IsZoomed(),
				OnClick = camera.ResetZoom,
			} or
			nil,
			in_view and
			MenuSpacer{} or
			nil,
			can_create_shapes and
			MenuItem{
				Text = "Go to",
				Icon = "target",
				OnClick = function()
					go_to_entity(entity)
				end,
			} or
			nil,
			can_create_shapes and
			MenuSpacer{} or
			nil,
			is_edit_root and
			-- the prefab the editor was opened on is not left
			not (f.document.GetEntity and #f.stack <= 1) and
			MenuItem{
				Text = "Exit prefab",
				Icon = "arrow_left",
				OnClick = function()
					h.exit_prefab_edit()
				end,
			} or
			nil,
			-- a built in prefab stays as it is: it is edited as a copy
			not is_edit_root and
			entity.prefab and
			entity.prefab.definition and
			not entity.prefab.definition.builtin and
			MenuItem{
				Text = "Edit prefab",
				Icon = "layers",
				OnClick = function()
					h.enter_prefab_edit(entity)
				end,
			} or
			nil,
			can_remove and
			MenuItem{
				Text = "Rename",
				Icon = "edit",
				OnClick = function()
					h.rename(entity)
				end,
			} or
			nil,
			can_create_shapes and
			can_remove and
			MenuItem{
				Text = "Cut",
				Icon = "move",
				OnClick = function()
					h.cut_selection()
				end,
			} or
			nil,
			can_create_shapes and
			h.can_paste(entity) and
			MenuItem{
				Text = "Paste " .. f.cut:GetName(),
				Icon = "paste",
				OnClick = function()
					h.paste_into(entity)
				end,
			} or
			nil,
			can_create_shapes and
			add_part_menu(h, entity) or
			nil,
			can_create_shapes and
			MenuItem{
				Text = "Prefab",
				Icon = "layers",
				OnClick = function()
					h.pick_child_prefab(entity)
				end,
			} or
			nil,
			can_create_shapes and
			MenuItem{
				Text = "Brush",
				Icon = "cube",
				OnClick = function()
					h.create_brush(entity)
				end,
			} or
			nil,
			can_remove and
			entity.brush and
			MenuItem{
				Text = "Carve",
				Icon = "minus",
				OnClick = function()
					h.carve(entity)
				end,
			} or
			nil,
			can_create_shapes and
			can_remove and
			not scene.IsTransientEntity(entity)
			and
			MenuItem{
				Text = "Clone",
				Icon = "copy",
				OnClick = function()
					local roots = h.get_selection_roots()

					if not (roots[2] and list.has_value(roots, entity)) then roots = {entity} end

					h.clone_entities(roots)
				end,
			} or
			nil,
			can_create_shapes and
			can_remove and
			network.IsConnected() and
			MenuItem{
				Text = "Send to server",
				Icon = "upload",
				OnClick = function()
					scene_sync.Push(entity)
				end,
			} or
			nil,
			can_create_shapes and
			can_remove and
			network.IsConnected() and
			MenuItem{
				Text = "Remove on server",
				Icon = "trash",
				OnClick = function()
					scene_sync.RemoveOnServer(entity)
				end,
			} or
			nil,
			can_create_shapes and
			can_remove and
			prefab_tools.GetMenuItem(entity, h.set_selected_target) or
			nil,
			can_remove and
			has_above_remove and
			MenuSpacer{} or
			nil,
			can_remove and
			MenuItem{
				Text = "Remove",
				Icon = "trash",
				OnClick = function()
					local roots = h.get_selection_roots()

					if not list.has_value(roots, entity) then roots = {entity} end

					h.remove_entities(roots)
				end,
			} or
			nil,
		}
	)
	return true
end

local CornerButton = react.Component(
	|props|-> do
		local button = react.UseRef()
		local follow = ||-> do
			local anchor = props.Anchor.current

			if not (anchor and anchor:IsValid()) then return end

			local _, _, x, y = anchor.transform:GetWorldRectFast()
			local size = button.current.transform:GetSize()
			button.current.transform:SetPosition(
				button.current:GetParent().transform:GlobalToLocal(Vec2(x - size.x + props.OffsetX, y - size.y + props.OffsetY))
			)
		end
		react.UseLayoutEffect(follow, {})
		react.UseEvent("Update", follow)
		return IconButton{
			Ref = button,
			Name = props.Name,
			Icon = props.Icon,
			Size = Vec2(28, 28),
			Padding = "XXS",
			Mode = "outline",
			Active = props.Active,
			Tooltip = props.Tooltip,
			layout = {Floating = true},
			OnClick = props.OnClick,
		}
	end
)
-- what the editor is opened on decides what it shows. A scene is the 3D world. A prefab is one instance of it, such
-- as the outfit the player wears: its nodes are all there is, with no way out to the scene around it. The ui is the
-- 2D world, to look at what is on screen
local SCENE = {Kind = "scene", Title = "SCENE EDITOR"}

local function get_document_roots(document)
	if document.Kind == "ui" then return {Panel.World}, {[Panel.World] = "2D World"} end

	return {Entity.World}, {[Entity.World] = "3D World"}
end

local Editor = react.Component(
	|props|-> do
		local document = props.Document or SCENE
		local window = react.UseRef()
		local tree = react.UseRef()
		local tree_scroll = react.UseRef()
		local property_scroll = react.UseRef()
		local property_editor = react.UseRef()
		local flags = react.UseRef{
			stack = {},
			transient = false,
			nearby = false,
			nearby_dirty = true,
			scene_save_options = {},
			document = document,
		}
		local edit_stack, set_edit_stack = react.UseState({})
		local playing, set_playing = react.UseState(false)
		local sync, sync_properties = react.UseState(0)
		local search, set_search = react.UseState("")
		local applied_search = react.UseDebounce(search, 0.25)
		local picking = react.UsePoll(picker.IsActive)
		local size = react.UseMemo(||->Vec2(400, Panel.World.transform:GetSize().y), {})
		local view = react.UseResource(||->View.New{Priority = 10, HidePlayer = false}:Activate(), |view|->view:Remove(), {})
		flags.current.mix = react.UseResource(||->tools.entity_mix.New(), |mix|->mix:Remove(), {})
		local h = react.UseMemo(
			||-> do
				local f = flags.current
				local h = {f = f, tree = tree}
				picker.include_transient = false

				function h.set_transient(show)
					f.transient = show
					picker.include_transient = show
					tree.current:Refresh(true)
				end

				function h.resolve_target(target)
					local editing = f.stack[#f.stack]
					local stop = editing and editing.prefab or nil

					while target.prefab_owner and target.prefab_owner ~= stop do
						target = target.prefab_owner.Owner
					end

					return target
				end

				-- every selected entity, the one the gizmo and the properties are on first
				function h.get_selection()
					local selection = {}

					for _, entity in ipairs(tree.current:GetSelectedEntities()) do
						if entity:IsValid() then selection[#selection + 1] = entity end
					end

					return selection
				end

				-- the selected entities that are not inside another selected one: what an action on the selection
				-- is done to, since what is inside goes along
				function h.get_selection_roots()
					local selection = h.get_selection()
					local roots = {}

					for _, entity in ipairs(selection) do
						local inside = false

						for _, other in ipairs(selection) do
							if other ~= entity and entity:ContainsParent(other) then inside = true end
						end

						if not inside then roots[#roots + 1] = entity end
					end

					return roots
				end

				-- the gizmo, the prefab watch and the properties follow what is selected along with the first
				function h.sync_selection()
					local selection = h.get_selection()
					local roots = h.get_selection_roots()
					local primary = table.remove(selection, 1)
					local companions = {}

					for _, entity in ipairs(roots) do
						if entity ~= primary and not (primary and entity:ContainsParent(primary)) then
							companions[#companions + 1] = entity
						end
					end

					Gizmo.SetCompanions(companions)
					prefab_tools.Watch(primary, selection)
					sync_properties(|n|->n + 1)
				end

				function h.set_selection(entities)
					if not entities[1] then return h.deselect() end

					h.set_selected_target(entities[1])
					local resolved = {}

					for _, entity in ipairs(entities) do
						entity = h.resolve_target(entity)

						if not list.has_value(resolved, entity) then
							resolved[#resolved + 1] = entity
						end
					end

					tree.current:SetSelectedEntities(resolved)
					h.sync_selection()
				end

				-- a ctrl click on something in the view adds it to the selection or takes it out
				function h.toggle_selected(target)
					target = h.resolve_target(target)
					local selection = h.get_selection()
					local index = list.get_index(selection, target)

					if index then
						table.remove(selection, index)
					else
						table.insert(selection, 1, target)
					end

					h.set_selection(selection)
				end

				-- what of the selection can be cut, cloned and removed: not what the editor is opened on or has
				-- stepped into, which is what all the rest is in
				function h.get_changeable_roots()
					local roots = {}

					for _, entity in ipairs(h.get_selection_roots()) do
						if h.can_cut(entity) then roots[#roots + 1] = entity end
					end

					return roots
				end

				function h.clone_entities(roots)
					local editing = f.stack[#f.stack]
					local clones = {}

					if roots[2] then editor_history.Begin("clone " .. #roots .. " entities") end

					for _, source in ipairs(roots) do
						if
							source ~= editing and
							can_edit_components(source) and
							source:GetRoot() == Entity.World and
							not scene.IsTransientEntity(source)
						then
							local clone = scene.Clone(source)
							editor_history.RecordCreate("clone " .. source:GetName(), clone)
							clones[#clones + 1] = clone
						end
					end

					if roots[2] then editor_history.End() end

					if clones[1] then h.set_selection(clones) end

					return clones
				end

				function h.can_paste_into_selected()
					local entity = tree.current:GetSelectedEntity()
					return entity ~= nil and entity:IsValid() and h.can_paste(entity)
				end

				function h.paste_into_selected()
					if h.can_paste_into_selected() then
						h.paste_into(tree.current:GetSelectedEntity())
					end
				end

				-- looks at what the editor is opened on from its front, or at what is selected, or at the player
				function h.reset_view()
					local entity = f.stack[1]

					if not (entity and entity:IsValid()) then
						entity = tree.current:GetSelectedEntity()
					end

					if not (entity and entity:IsValid() and entity.transform and not entity.transform.Is2D) then
						entity = players.GetLocal()
					end

					if entity and entity:IsValid() and entity.transform then view_from_front(entity) end
				end

				function h.close()
					props.OnClose(window.current, tree.current:GetSelectedEntityGUID())
				end

				-- removes the entities and what is in them as one step in the history
				function h.remove_entities(entities)
					local editing = f.stack[#f.stack]
					local removable = {}

					for _, entity in ipairs(entities) do
						if entity:IsValid() and can_edit_components(entity) and entity ~= editing then
							removable[#removable + 1] = entity
						end
					end

					if not removable[1] then return false end

					local parent = removable[1]:GetParent()

					if removable[2] then
						editor_history.Begin("remove " .. #removable .. " entities")
					end

					local cleared = false

					for _, entity in ipairs(removable) do
						if entity:GetRoot() == Entity.World then
							editor_history.RemoveEntity(entity)
						else
							local entity_parent = entity:GetParent()
							entity:Remove()
							prefab.MarkStructureDirty(entity_parent)
							cleared = true
						end
					end

					if removable[2] then editor_history.End() end

					if cleared then editor_history.Barrier("a 2D panel was removed") end

					if parent:IsValid() then
						h.set_selected_target(parent)
					else
						h.deselect()
					end

					return true
				end

				-- a property edited on the first selected entity is set on the others that have it too. Of a
				-- value with several parts (a position, a colour) only the parts that changed are, so entities
				-- moved along one axis keep where they are on the others
				function h.on_property_edited(target, info, old_value, new_value, set)
					local selection = h.get_selection()
					local primary = table.remove(selection, 1)

					if not selection[1] or not primary then
						return editor_history.RecordProperty(target, info, old_value, new_value, set)
					end

					local component_name

					if target ~= primary then
						for name, component in pairs(primary.component_map) do
							if component == target then component_name = name end
						end

						if not component_name then
							return editor_history.RecordProperty(target, info, old_value, new_value, set)
						end
					end

					editor_history.Begin(
						info.var_name .. " of " .. (#selection + 1) .. " entities",
						"selection/" .. primary:GetGUID() .. "/" .. (component_name or "") .. "/" .. info.var_name
					)

					for _, entity in ipairs(selection) do
						local other = component_name and entity.component_map[component_name] or
							not component_name and
							entity

						if other then
							local ok, before = pcall(objects.GetProperty, other, info.var_name)

							if ok and before ~= nil then
								local value = merge_changed_parts(old_value, new_value, before)
								before = type(before) == "cdata" and before:Copy() or before

								if pcall(objects.SetProperty, other, info.var_name, value) then
									editor_history.RecordProperty(other, info, before, objects.GetProperty(other, info.var_name))
								end
							end
						end
					end

					-- last, as what the step is about
					editor_history.RecordProperty(target, info, old_value, new_value, set)
					editor_history.End()
				end

				-- a property that is not the same on everything selected says so
				function h.get_property_badge(object, info)
					local badge = prefab_tools.GetPropertyBadge(object, info)

					if badge then return badge end

					local selection = h.get_selection()
					local primary = table.remove(selection, 1)

					if not selection[1] or not primary then return end

					local component_name

					if object ~= primary then
						for name, component in pairs(primary.component_map) do
							if component == object then component_name = name end
						end

						if not component_name then return end
					end

					local ok, value = pcall(objects.GetProperty, object, info.var_name)

					if not ok then return end

					for _, entity in ipairs(selection) do
						local other = component_name and entity.component_map[component_name] or
							not component_name and
							entity
						local other_ok, other_value

						if other then
							other_ok, other_value = pcall(objects.GetProperty, other, info.var_name)
						end

						if other_ok and not scene.ValuesEqual(value, other_value) then
							return {
								Text = "mixed",
								Color = "neutral",
								Tooltip = "Not the same on everything selected. Changing it here sets it on all of them",
							}
						end
					end
				end

				function h.set_selected_target(target)
					target = h.resolve_target(target)

					-- opened on a prefab, what is around it is not there to select
					if f.document.GetEntity then
						local base = f.stack[1]

						if not base or (target ~= base and not target:ContainsParent(base)) then return end
					end

					-- what was just added to a prefab belongs to it only once that is written back, and only then is it
					-- listed in the tree of the prefab being edited and are its edits written back too
					prefab.Flush()

					if not f.transient and target:IsRuntime() then h.set_transient(true) end

					Gizmo.EnableGizmo(target)
					tree.current:SelectEntity(target)
					tree.current:ExpandToEntity(target)
					tree.current:EnsureEntityVisible(target)
					h.sync_selection()
				end

				-- lets go of the selection. With something being dragged (drag_tool.lua) or a part of a brush selected (a face, an edge), that goes first
				function h.deselect()
					if tools.drag.Stop() or tools.brush.ClearSelection() then return end

					local selected = tree.current:GetSelectedEntity()
					local parent = selected and selected:IsValid() and selected:GetParent()
					f.select_context = parent and parent:IsValid() and parent or nil
					Gizmo.EnableGizmo(nil)
					Gizmo.SetCompanions(nil)
					prefab_tools.Watch(nil)
					tree.current:DeselectEntity()
					property_editor.current:SetObject(nil)
					_G.SELECTED_OBJECT = nil
				end

				-- whether the mouse is over the scene itself, with no tool or handle that wants the click
				function h.can_pick_in_viewport()
					local hovered = MouseInput.GetHoveredObject()
					local status = Gizmo.GetStatus()
					return not (
						f.playing or
						picker.IsActive() or
						system.GetWindow():GetMouseTrapped() or
						(
							hovered:IsValid() and
							hovered ~= Panel.World
						)
						or
						MouseInput.IsPressCapturedByUI() or
						status.hidden or
						status.active_drag or
						status.hovered_handle or
						tools.brush.IsBusy() or
						tools.terrain.IsBusy() or
						tools.drag.IsActive()
					)
				end

				-- the entity a click at this point selects. Nothing for the world itself and for 2d entities.
				--
				-- Groups come before their parts: the click goes to the outermost group around what was hit, and
				-- clicking inside the selected group goes one level further in. A group that holds the current
				-- selection is already "open", so its other parts are picked directly. A group the camera is
				-- inside of (the scene, a room) is skipped: it is not something being looked at
				function h.find_viewport_target(mouse_pos)
					local entity = picker.find_3d_pick_target(mouse_pos)

					if not (entity and entity:IsValid()) then return nil end

					if entity.VisualOwner then entity = entity.VisualOwner.Owner end

					entity = h.resolve_target(entity)

					if not Gizmo.CanEdit(entity) then return nil end

					local chain = {entity}
					local parent = entity:GetParent()

					while parent:IsValid() and parent ~= Entity.World and Gizmo.CanEdit(parent) do
						chain[#chain + 1] = parent
						parent = parent:GetParent()
					end

					local selected = tree.current:GetSelectedEntity()

					for i, link in ipairs(chain) do
						if link == selected then return chain[i - 1] or link end
					end

					-- with nothing selected, the group the last selection was in stays open
					local open = selected or f.select_context

					if open and not open:IsValid() then open = nil end

					local camera_position = camera.GetPosition()

					for i = #chain, 2, -1 do
						local link = chain[i]

						if
							not (
								open and
								(
									open == link or
									open:ContainsParent(link)
								)
							)
							and
							not Gizmo.IsPointInBounds(link, camera_position)
						then
							return link
						end
					end

					return entity
				end

				-- it goes at the origin of the entity it is put under, and in front of the camera directly under the
				-- world, as a part does
				function h.add_child_entity(entity, parent_entity, owner, name)
					entity:SetParent(parent_entity)

					if owner then entity:SetOwnedBy(owner) end

					if parent_entity == Entity.World or not parent_entity.transform then
						entity.transform:SetPosition(get_spawn_position())
					end

					editor_history.RecordCreate("create " .. name, entity)
					h.set_selected_target(entity)
				end

				-- adds a part under the entity, after picking its asset when it wants one. It goes on the head of the
				-- character it is on or at the entity's origin, and in front of the camera directly under the world
				function h.add_part(name, parent_entity, owner)
					local info = prefab.Get(name).info

					local function add(asset)
						local entity = part_presets.Create(name, parent_entity, asset)

						if owner then entity:SetOwnedBy(owner) end

						if parent_entity == Entity.World or not parent_entity.transform then
							entity.transform:SetPosition(get_spawn_position())
						end

						editor_history.RecordCreate("add " .. entity:GetName(), entity)
						h.set_selected_target(entity)
					end

					if not info.Pick then return add() end

					picker.PickAsset(info.Pick.Category, nil, add)
				end

				function h.pick_child_prefab(parent_entity, owner)
					AssetBrowser{
						Key = "AssetPicker",
						PickerCategory = "prefabs",
						Exclude = prefab_tools.WouldNestItself,
						OnPick = function(asset)
							local entity = Entity.New{Name = asset.name, prefab = {Path = prefab.GetAssetName(asset)}}
							entity:SetTransient(false)
							h.add_child_entity(entity, parent_entity, owner, asset.name)
						end,
					}
				end

				function h.rename(entity)
					name_prompt{
						Title = "RENAME",
						Text = entity:GetName(),
						OnSubmit = function(name)
							editor_history.SetProperty(entity, "Name", name)
							tree.current:Refresh()
						end,
					}
				end

				function h.create_brush(target)
					local world = target.static_world or static_world.Find(target)

					if not world then
						for _, root in ipairs(Entity.World:GetChildren()) do
							if root.static_world then
								world = root.static_world

								break
							end
						end
					end

					editor_history.Begin("create brush")

					if not world then
						local entity = Entity.New{Name = "world geometry", Parent = Entity.World}
						entity:SetTransient(false)
						entity:AddComponent("transform")
						world = entity:AddComponent("static_world")
						editor_history.RecordCreate("create world geometry", entity)
					end

					local position = get_spawn_position()
					local a = units.PositionFromEngine(position - Vec3(1, 0, 1))
					local b = units.PositionFromEngine(position + Vec3(1, 2, 1))
					local min, max = Vec3(), Vec3()

					for _, axis in ipairs{"x", "y", "z"} do
						min[axis] = math.floor(math.min(a[axis], b[axis]) / BRUSH_GRID + 0.5) * BRUSH_GRID
						max[axis] = math.floor(math.max(a[axis], b[axis]) / BRUSH_GRID + 0.5) * BRUSH_GRID
					end

					local entity = Brush.CreateBox(world.Owner, min, max, BRUSH_MATERIAL)
					editor_history.RecordCreate("create brush", entity)
					editor_history.End()
					h.set_selected_target(entity)
				end

				function h.carve(entity)
					editor_history.Begin("carve with " .. entity:GetName())

					for _, result in ipairs(entity.brush:Carve()) do
						for _, piece in ipairs(result.pieces) do
							editor_history.RecordCreate("carve piece", piece)
						end

						editor_history.RemoveEntity(result.target)
					end

					editor_history.End()
					h.set_selected_target(entity)
				end

				function h.can_cut(entity)
					return can_edit_components(entity) and entity ~= f.stack[#f.stack]
				end

				-- what is selected is what is cut: the first one, and with it the others that can be
				function h.cut_selection()
					local roots = h.get_selection_roots()
					f.cut = nil
					f.cut_more = nil

					for _, entity in ipairs(roots) do
						if entity:GetRoot() == Entity.World and h.can_cut(entity) then
							if not f.cut then
								f.cut = entity
							else
								f.cut_more = f.cut_more or {}
								f.cut_more[#f.cut_more + 1] = entity
							end
						end
					end
				end

				function h.can_paste(target)
					local cut = f.cut

					if not (cut and cut:IsValid()) then return false end

					if target == cut or target:ContainsParent(cut) then return false end

					local root = cut:GetRoot()
					return target == root or target:GetRoot() == root
				end

				-- what was cut along with the first goes to the same place, as one step in the history
				function h.paste_into(target, owner)
					local more = f.cut_more or {}
					f.cut_more = nil

					if not more[1] then return h.paste_one(target, owner) end

					local pasted = {f.cut}
					editor_history.Begin("move " .. (#more + 1) .. " entities")
					h.paste_one(target, owner)

					for _, entity in ipairs(more) do
						f.cut = entity

						if entity:IsValid() and h.can_paste(target) then
							h.paste_one(target, owner)
							pasted[#pasted + 1] = entity
						end
					end

					f.cut = nil
					editor_history.End()
					h.set_selection(pasted)
				end

				function h.paste_one(target, owner)
					if not h.can_paste(target) then return end

					local entity = f.cut
					local old_parent = entity:GetParent()
					f.cut = nil

					if old_parent == target and not owner then return end

					local transform = entity.transform
					local keep_world = transform and
						not transform.Is2D and
						target.transform and
						transform.Attachment == "root"
					local world_position, world_rotation

					if keep_world then
						world_position = transform:GetWorldPosition()
						world_rotation = transform:GetWorldMatrix():GetRotation()
					end

					entity.prefab_patch = nil
					entity:SetParent(target)

					if owner then entity:SetOwnedBy(owner) end

					if keep_world then
						transform:SetPosition(transform:WorldToLocalPosition(world_position))
						transform:SetRotation(target.transform:GetWorldMatrix():GetRotation():GetConjugated() * world_rotation)
					end

					editor_history.RecordReparent(entity, old_parent, target)
					h.set_selected_target(entity)
				end

				function h.set_stack(stack)
					f.stack = stack
					set_edit_stack(stack)
					local editing = stack[#stack]
					prefab.SetEditing(editing and editing.prefab or nil)

					if editing then
						tree.current:SetGroupByOwner(false)
						tree.current:SetRootLabels{[editing] = editing:GetName()}
						tree.current:SetRootEntities({editing})
					else
						local roots, labels = get_document_roots(f.document)
						tree.current:SetGroupByOwner(true)
						tree.current:SetRootLabels(labels)
						tree.current:SetRootEntities(roots)
					end

					tree.current:ExpandRoots()
				end

				function h.enter_prefab_edit(entity)
					local stack = {table.unpack(f.stack)}
					stack[#stack + 1] = entity
					h.set_stack(stack)
					h.set_selected_target(entity)
				end

				-- after an undo or redo the editor shows what it was about, as a text editor puts the cursor where
				-- the undone change was: it steps into the prefabs it was in then, selects the entity and, for a
				-- property, shows its row. The camera is left where it is
				function h.show_focus(focus, direction)
					local entity = objects.GetObjectByGUID(focus[direction])

					if not entity:IsValid() or not entity.component_map then return end

					-- what is not in this document is left alone
					local roots = get_document_roots(f.document)
					local root = entity:GetRoot()
					local inside = false

					for _, candidate in ipairs(roots) do
						if candidate == root or candidate == entity then inside = true end
					end

					if not inside then return end

					if focus.stack then
						local stack = {}

						for i, guid in ipairs(focus.stack) do
							stack[i] = objects.GetObjectByGUID(guid)

							if not stack[i]:IsValid() then
								stack = nil

								break
							end
						end

						-- opened on a prefab, the one it was opened on stays the first
						if stack and f.document.GetEntity and stack[1] ~= f.stack[1] then stack = nil end

						if stack then
							local same = #stack == #f.stack

							for i = 1, #stack do
								if stack[i] ~= f.stack[i] then same = false end
							end

							if not same then h.set_stack(stack) end
						end
					end

					f.focus_property = focus.property and
						focus.component and
						(
							focus[direction] .. "/" .. focus.component .. "/" .. focus.property
						)
						or
						nil
					h.set_selected_target(entity)

					-- a step that was about several entities selects them all again
					if focus.group then
						local entities = {entity}

						for _, entry in ipairs(focus.group) do
							local other = entry.Focus and objects.GetObjectByGUID(entry.Focus[direction])

							if
								other and
								other:IsValid() and
								other.component_map and
								not list.has_value(entities, other)
							then
								entities[#entities + 1] = other
							end
						end

						if entities[2] then h.set_selection(entities) end
					end
				end

				function h.exit_prefab_edit()
					local stack = {table.unpack(f.stack)}

					-- the prefab the editor was opened on is not left
					if f.document.GetEntity and #stack <= 1 then return end

					local left = table.remove(stack)

					if not left then return end

					h.set_stack(stack)

					if left:IsValid() then h.set_selected_target(left) end
				end

				-- shown: the editor stays on screen while the game has the controls, to watch it while moving around
				function h.set_playing(value, shown)
					if f.playing == value then return end

					f.playing = value

					if value then
						if picker.IsActive() then picker.Stop() end

						f.playing_selection = tree.current:GetSelectedEntity()
						Gizmo.EnableGizmo(nil)
					elseif f.playing_selection and f.playing_selection:IsValid() then
						Gizmo.EnableGizmo(f.playing_selection)
					end

					window.current.visual:SetVisible(not value or shown == true)
					set_playing(value)
					tools.stage.SetPlaying(value)
					event.Call("EditorControlsChanged", value)
				end

				function h.filter(entity)
					if entity_tree_filter_callback(entity, window.current) then return true end

					local editing = f.stack[#f.stack]

					if editing then
						return entity ~= editing and entity.prefab_owner ~= editing.prefab
					end

					return entity.prefab_owner ~= nil or
						(
							not f.transient and
							entity ~= Entity.World and
							entity ~= Panel.World and
							entity:IsRuntime()
						)
				end

				function h.on_select(node, key)
					local target = node and (node.Entity or node.Object) or objects.GetObjectByGUID(key)
					Gizmo.EnableGizmo(target)
					h.sync_selection()
					_G.SELECTED_OBJECT = target
				end

				function h.on_selection_changed()
					h.sync_selection()
				end

				function h.on_hover(node, key, path, row_info, hovered)
					highlight.SetEntity(hovered and node and node.Entity or nil)
				end

				-- solo and mute, of all that is selected when the row is
				function h.get_node_buttons(node)
					local entity = node.Entity

					if not entity or entity == Entity.World or entity:GetRoot() ~= Entity.World then
						return
					end

					local function button(kind, icon, active_icon, color, tooltip)
						return {
							Name = kind,
							Icon = icon,
							ActiveIcon = active_icon,
							Color = color,
							Tooltip = tooltip,
							IsActive = ||->entity:IsValid() and f.mix:Is(kind, entity),
							OnClick = ||-> do
								local entities = {entity}
								local selection = h.get_selection()

								if list.has_value(selection, entity) then
									for _, other in ipairs(selection) do
										if other ~= entity and other ~= Entity.World then entities[#entities + 1] = other end
									end
								end

								f.mix:Toggle(kind, entities)
							end,
						}
					end

					return {
						button("Solo", "solo", "solo", "yellow", "solo: show only this here, and what else is soloed"),
						button("Mute", "eye", "eye_off", "negative", "mute: hide this here, with all that is in it"),
					}
				end

				function h.is_dimmed(node)
					return f.cut ~= nil and
						(
							node.Entity == f.cut or
							f.cut_more and
							list.has_value(f.cut_more, node.Entity)
						)
				end

				function h.on_double_click(node)
					local entity = node.Entity

					if
						entity and
						entity.prefab and
						entity.prefab.definition and
						-- a built in prefab stays as it is
						not entity.prefab.definition.builtin and
						entity ~= f.stack[#f.stack]
					then
						h.enter_prefab_edit(entity)
						return true
					end
				end

				function h.on_context_menu(node)
					return open_node_menu(node, h)
				end

				-- a right click in the scene opens the menu of what is selected, as its row in the tree would, or
				-- the world's with nothing selected
				function h.open_viewport_menu()
					local entity = tree.current:GetSelectedEntity()

					if entity and entity:IsValid() then
						return open_node_menu({Entity = entity}, h, true)
					end

					return open_node_menu({OwnerGroup = true, Root = Entity.World}, h, true)
				end

				function h.on_category_menu(_, name, entity)
					if not entity.component_list or not can_edit_components(entity) then return end

					return {
						MenuItem{
							Text = "Remove",
							Icon = "trash",
							OnClick = function()
								editor_history.RemoveComponent(entity, name)
							end,
						},
					}
				end

				function h.on_breadcrumb(index)
					-- opened on a prefab, the first crumb is that prefab and not the scene
					if f.document.GetEntity then index = index + 1 end

					while #f.stack >= index do
						h.exit_prefab_edit()
					end
				end

				-- the prefabs with changes that saving or reverting is about: all there are, or the document's own
				function h.get_unsaved()
					return f.document.GetUnsaved and f.document.GetUnsaved() or prefab.GetUnsaved()
				end

				-- changes to prefabs are kept until they are saved: this writes them to their files
				function h.save_prefabs()
					prefab.Flush()

					-- the document saves itself another way, such as by asking for a name first
					if f.document.OnSave and f.document.OnSave() == false then return end

					for _, name in ipairs(h.get_unsaved()) do
						prefab.Save(name)
						logf("saved prefab %s\n", name)
					end
				end

				function h.revert_prefabs()
					prefab.Flush()

					for _, name in ipairs(h.get_unsaved()) do
						prefab.Revert(name)
					end

					editor_history.Barrier("prefabs were reverted")
				end

				h.menu_items = make_menu_items(h)
				return h
			end,
			{}
		)
		local f = h.f
		react.UseEvent(
			"Update",
			|dt|-> do
				local stack = f.stack

				if stack[1] then
					-- what is still there to edit: up to the first that was removed or is no longer a prefab
					local pruned = {}

					for i, entity in ipairs(stack) do
						if not (entity:IsValid() and entity.prefab) then break end

						pruned[i] = entity
					end

					if #pruned ~= #stack then h.set_stack(pruned) end
				end

				-- opened on a prefab, the instance of it that is there now is what is edited: it is another when what
				-- has it made it again
				if f.document.GetEntity and not f.stack[1] then
					local entity = f.document.GetEntity()

					if entity and entity:IsValid() and entity.prefab and entity.prefab.definition then
						h.set_stack({entity})
						h.set_selected_target(entity)
						-- the first one is looked at from its front, all of it in view. The camera is left where it was
						-- put for one that takes its place, such as another outfit that is loaded
						local center, radius

						if not f.viewed_document then center, radius = get_focus_bounds(entity) end

						f.viewed_document = true

						if center then
							camera.ViewFromFront(center, camera.GetFramingDistance(radius), entity.transform:GetWorldRotation())
						end
					end
				end

				if f.scroll_to_property then
					local pending = f.scroll_to_property
					local row = property_editor.current:GetPanelForKey(pending.key)
					pending.frames = pending.frames - 1

					if not row or pending.frames <= 0 then f.scroll_to_property = nil end

					if row then property_scroll.current:ScrollChildIntoView(row, 24) end
				end

				local focused = objects:GetFocusedObject()
				local hovered = MouseInput.GetHoveredObject()
				local gizmo_status = Gizmo.GetStatus()
				camera.SetBlockMovement(
					(
							focused:IsValid() and
							window.current:ContainsParent(focused) and
							(
								focused.text ~= nil or
								focused.Name == "TextEdit"
							)
						)
						or
						f.playing
				)
				camera.SetBlockDragging(
					f.playing or
						(
							hovered:IsValid() and
							hovered ~= Panel.World
						)
						or
						MouseInput.IsPressCapturedByUI()
						or
						gizmo_status.active_drag or
						gizmo_status.hovered_handle or
						tools.brush.IsBusy() or
						tools.terrain.IsBusy() or
						tools.drag.IsBusy()
				)

				-- once it is held still, or it would not be posed yet
				if f.look_at_dragged then
					f.look_at_dragged = f.look_at_dragged > 1 and f.look_at_dragged - 1 or nil

					if not f.look_at_dragged then camera.ViewDragged() end
				end

				camera.Update(dt)
				view:SetPosition(camera.GetPosition():Copy())
				view:SetRotation(camera.GetRotation():Copy())
				view:SetFOV(camera.GetFOV())
				view:SetNearZ(camera.GetNearZ())
				local position = camera.GetPosition()

				-- outline what a click would select. Not while a button is held: that is a camera or gizmo drag
				if
					h.can_pick_in_viewport() and
					not input.IsMouseDown("button_1") and
					not input.IsMouseDown(camera.orbit_button)
				then
					local mouse_pos = system.GetWindow():GetMousePosition()
					local rotation = camera.GetRotation()
					local last = f.hover_pick

					-- the pick is a raycast through the scene, so it is only redone when the mouse or camera moved
					if
						not last or
						(last.mouse - mouse_pos):GetLength() > 0 or
						(last.position - position):GetLength() > 0 or
						last.rotation.x ~= rotation.x or
						last.rotation.y ~= rotation.y or
						last.rotation.z ~= rotation.z or
						last.rotation.w ~= rotation.w
					then
						last = {
							mouse = mouse_pos:Copy(),
							position = position:Copy(),
							rotation = rotation:Copy(),
							entity = h.find_viewport_target(mouse_pos),
						}
						f.hover_pick = last
					end

					Gizmo.SetHoverEntity(last.entity)
				else
					f.hover_pick = nil
					Gizmo.SetHoverEntity(nil)
				end

				if not f.camera_position or (position - f.camera_position):GetLength() > 0.001 then
					f.camera_position = position:Copy()
					f.camera_moved = system.GetUnscaledElapsedTime()
					f.nearby_dirty = true
				elseif
					f.nearby and
					f.nearby_dirty and
					system.GetUnscaledElapsedTime() - f.camera_moved >= NEARBY_SETTLE_TIME
				then
					f.nearby_dirty = false
					tree.current:SetNearby(nearby.Collect(position, NEARBY_COUNT))
				end
			end
		)
		react.UseEffect(||->tree.current:SetSearch(applied_search), {applied_search})
		react.UseEffect(
			||-> do
				local target = tree.current:GetSelectedEntity()

				if target then
					tree.current:BlockMutations()
					property_editor.current:SetObject(target)
					property_editor.current:ExpandAll()
					tree.current:UnblockMutations()
					local key = f.focus_property
					f.focus_property = nil

					-- the row of the property an undo or redo was about is marked and brought into view

					-- the rows were only just made and are not laid out yet, so the row is brought into view over
					-- the next frames, once they are
					if key and property_editor.current:PointOutKey(key) then
						f.scroll_to_property = {key = key, frames = 3}
					end
				end
			end,
			{sync}
		)
		react.UseEvent("EditorSelect", |target|->h.set_selected_target(target))
		-- what was clicked in the view has a row: {guid, component, property}
		react.UseEvent("EditorShowProperty", |focus|->h.show_focus(focus, "guid"))
		react.UseEvent(
			"HistoryApplied",
			|applied,entry,direction|-> do
				if applied == history and entry.Focus then
					h.show_focus(entry.Focus, direction)
				end
			end
		)
		-- the player is as the game has it again when the editor goes away
		-- closed from the desktop it is only hidden, and then all is seen as well
		react.UseEvent(
			"Update",
			||-> do
				local entity = window.current

				f.mix:SetPaused(f.playing == true or not (entity.visual:GetVisible() or entity:IsMinimized()))
			end
		)
		react.UseEffect(
			||-> do
				tools.stage.Begin(document.Stage)

				return tools.stage.Close
			end,
			{}
		)
		-- the hud belongs to the game, so it is only there while that has the controls. What is on screen is what the
		-- inspector of the 2D world is for
		react.UseEffect(
			||-> do
				tools.render2d.SetHudHidden(f, document.Kind ~= "ui" and not playing)

				return ||->tools.render2d.SetHudHidden(f, false)
			end,
			{playing}
		)
		-- the player holds still while a part of it is dragged
		react.UseEvent(
			"DragToolChanged",
			|active|-> do
				tools.stage.SetEditing(active)

				if active then
					f.look_at_dragged = 4
				else
					f.look_at_dragged = nil
					camera.LeaveDragged()
				end
			end
		)
		react.UseEvent("PrefabInputsChanged", ||->sync_properties(|n|->n + 1))
		react.UseEvent(
			"EntityTreeReparent",
			|entity,old_parent,new_parent,before|->editor_history.RecordReparent(entity, old_parent, new_parent, before)
		)
		react.UseEvent(
			"WindowMouseInput",
			|_,button,press|-> do
				-- the wheel steps the camera along its view, when it is over the scene and not over a panel that scrolls
				if button == "mwheel_up" or button == "mwheel_down" then
					local hovered = MouseInput.GetHoveredObject()

					if
						press and
						not f.playing and
						not system.GetWindow():GetMouseTrapped()
						and
						not (
							hovered:IsValid() and
							hovered ~= Panel.World
						)
					then
						camera.Dolly(button == "mwheel_up" and -1 or 1)
					end

					return
				end

				-- a double click of the orbit button turns the camera to face the middle of the selection
				if button == camera.orbit_button then
					if not press then return end

					local now = system.GetUnscaledElapsedTime()
					local entity = tree.current:GetSelectedEntity()
					local hovered = MouseInput.GetHoveredObject()

					if
						f.orbit_press and
						now - f.orbit_press < 0.35 and
						entity and
						not f.playing and
						not (
							hovered:IsValid() and
							hovered ~= Panel.World
						)
					then
						f.orbit_press = nil
						local center = get_focus_bounds(entity)

						if not center and Gizmo.CanEdit(entity) then
							center = Gizmo.GetPivotWorldPosition(entity)
						end

						if center then camera.LookAt(center) end
					else
						f.orbit_press = now
					end

					return
				end

				if button == "button_2" then
					local mouse_pos = system.GetWindow():GetMousePosition()

					if press then
						f.viewport_menu_press = h.can_pick_in_viewport() and mouse_pos:Copy() or nil
					else
						local pressed_at = f.viewport_menu_press
						f.viewport_menu_press = nil

						if pressed_at and (mouse_pos - pressed_at):GetLength() <= 4 then
							h.open_viewport_menu()
						end
					end

					return
				end

				if button ~= "button_1" then return end

				local mouse_pos = system.GetWindow():GetMousePosition()

				if press then
					f.viewport_press = h.can_pick_in_viewport() and mouse_pos:Copy() or nil
					return
				end

				local pressed_at = f.viewport_press
				f.viewport_press = nil

				-- a press that moved before its release was a camera drag, not a click
				if not pressed_at or (mouse_pos - pressed_at):GetLength() > 4 then return end

				-- a click beside the brush being edited lets go of its face or points before anything else
				if not tools.brush.IsHovering() and tools.brush.ClearSelection() then
					return
				end

				local target = h.find_viewport_target(mouse_pos)

				if target and input.IsControlDown() then
					h.toggle_selected(target)
				elseif target then
					if target ~= tree.current:GetSelectedEntity() or h.get_selection()[2] then
						h.set_selected_target(target)
					end
				elseif not input.IsControlDown() then
					h.deselect()
				end
			end
		)
		react.UseEvent(
			"KeyInput",
			|key,press|-> do
				if press and key == "e" and input.IsControlDown() then
					h.set_playing(not f.playing)
					return true
				end

				-- alt + e gives the game the controls as ctrl + e does and leaves the editor shown
				if press and key == "e" and input.IsAltDown() then
					h.set_playing(not f.playing, true)
					return true
				end

				-- delete removes what is selected, unless a field is being typed into
				if press and key == "delete" and not f.playing and not Gizmo.GetStatus().active_drag then
					local focused = objects:GetFocusedObject()

					if
						not (
							focused:IsValid() and
							(
								focused.text ~= nil or
								focused.Name == "TextEdit"
							)
						)
						and
						h.remove_entities(h.get_selection_roots())
					then
						return true
					end
				end

				-- r puts the zoom back, unless it is being typed into a field
				if
					press and
					key == "r" and
					not f.playing and
					camera.IsZoomed() and
					not input.IsControlDown() and
					not input.IsAltDown()
				then
					local focused = objects:GetFocusedObject()

					if
						not (
							focused:IsValid() and
							(
								focused.text ~= nil or
								focused.Name == "TextEdit"
							)
						)
					then
						camera.ResetZoom()
						return true
					end
				end

				if press and key == "f2" and not f.playing then
					local entity = tree.current:GetSelectedEntity()

					if entity and can_edit_components(entity) then
						h.rename(entity)
						return true
					end
				end
			end
		)
		react.UseEvent(
			"WindowKeyInput",
			|_,key,press|-> do
				if not press or not input.IsControlDown() then return end

				local focused = objects:GetFocusedObject()

				if
					focused:IsValid() and
					window.current:ContainsParent(focused) and
					(
						focused.text ~= nil or
						focused.Name == "TextEdit"
					)
				then
					return
				end

				if Gizmo.GetStatus().active_drag then return end

				if key == "x" then
					local entity = tree.current:GetSelectedEntity()

					if entity and entity:GetRoot() == Entity.World and h.can_cut(entity) then
						h.cut_selection()
						return true
					end
				end

				if key == "v" then
					local entity = tree.current:GetSelectedEntity()

					if h.can_paste_into_selected() then
						h.paste_into_selected()
						return true
					end
				end

				if key == "s" then
					h.save_prefabs()
					return true
				end

				if key == "z" and not input.IsShiftDown() then
					history:Undo()
					return true
				end

				if key == "y" or key == "z" and input.IsShiftDown() then
					history:Redo()
					return true
				end
			end
		)
		react.UseEffect(
			||-> do
				local removers = {}

				for _, world in ipairs{Entity.World, Panel.World} do
					removers[#removers + 1] = world:AddLocalListener(
						"OnEntityComponentChanged",
						|_,entity,_,name|-> do
							local selected_entity = tree.current and tree.current:GetSelectedEntity()

							if selected_entity and entity == selected_entity then
								sync_properties(|n|->n + 1)
								prefab_tools.Watch(selected_entity)

								if name == "terrain" or name == "scatter_placements" then
									tools.terrain.SetEntity(selected_entity)
								end
							end

							if name == "prefab" or name == "script" or name:starts_with("script:") then
								tree.current:Refresh()
							end
						end
					)
				end

				return ||-> do
					for _, remove in ipairs(removers) do
						remove()
					end

					event.Call("EditorControlsChanged", false)
					highlight.SetEntity()
					prefab_tools.Watch(nil)
					prefab.SetEditing(nil)
					Gizmo.SetHoverEntity(nil)
					Gizmo.Clear()
					render3d.GetCamera():SetViewport(Rect(0, 0, Panel.World.transform:GetSize().x, Panel.World.transform:GetSize().y))
				end
			end,
			{}
		)
		react.UseLayoutEffect(
			||-> do
				local entity = window.current

				function entity:SetPlaying(value, shown)
					h.set_playing(value, shown)
				end

				function entity:IsPlaying()
					return f.playing == true
				end

				function entity:Deselect()
					h.deselect()
				end

				camera.SetPosition(render3d.GetCamera():GetPosition():Copy())
				camera.SetRotation(render3d.GetCamera():GetRotation():Copy())
				camera.SetBaseFOV(render3d.GetCamera():GetFOV())

				-- the prefabs stepped into are kept with each history entry, to step into them again on undo
				function editor_history.GetStack()
					if not window.current or not window.current:IsValid() then return nil end

					local guids = {}

					for i, stacked in ipairs(f.stack) do
						if not stacked:IsValid() then return nil end

						guids[i] = stacked:GetGUID()
					end

					return guids
				end
				tree.current:CollapseOwnerGroup(Entity.World, Entity.World)

				-- the 2D world starts with nothing selected: what is near the camera is not in it
				if not props.SelectedEntityGUID and f.document.Kind ~= "ui" then
					local initial = event.Call("EditorInitialSelection")

					if initial then
						h.set_selected_target(initial)
					else
						local closest = nearby.Collect(camera.GetPosition(), 1)[1]

						if closest then h.set_selected_target(closest.entity) end
					end
				end

				local selected = tree.current:GetSelectedEntity()

				if selected and selected:IsValid() and selected.transform then
					view_from_front(selected)
				end
			end,
			{}
		)
		local names = {}

		if edit_stack[1] then
			if not document.GetEntity then names[1] = "scene" end

			for _, entity in ipairs(edit_stack) do
				-- one can be gone before the stack is told, as this is drawn first
				if not (entity:IsValid() and entity.prefab) then break end

				names[#names + 1] = entity.prefab.Path
			end
		end

		-- a star in the title says there are changes to prefabs that are not saved
		local unsaved = react.UsePoll(||->h.get_unsaved()[1] ~= nil)

		return Window{
			Ref = window,
			RequestMouse = props.RequestMouse,
			Title = (document.Title or "EDITOR") .. (unsaved and " *" or ""),
			Name = "entity editor",
			Size = size,
			Position = Vec2(0, 0),
			Padding = Rect(),
			MinSize = Vec2(320, 320),
			OnClose = |self|->props.OnClose(self, tree.current:GetSelectedEntityGUID()),
		}{
			MenuBar{
				MenuKey = "EditorMenuBarContextMenu",
				Items = h.menu_items,
				layout = {GrowWidth = 1},
			},
			Splitter{
				InitialSize = math.floor(size.y * 0.45),
				MinSplitSize = 120,
				Vertical = true,
				Padding = Rect(),
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{
				Column{
					layout = {
						Direction = "y",
						GrowWidth = 1,
						GrowHeight = 1,
						FitHeight = false,
						ChildGap = 2,
						AlignmentX = "stretch",
					},
				}{
					TextEdit{
						Hint = "search: name, model:path, name:text",
						Size = Vec2(0, 28),
						MinSize = Vec2(100, 28),
						MaxSize = Vec2(0, 28),
						Wrap = false,
						ScrollX = false,
						ScrollY = false,
						OnTextChanged = |_,text|->set_search(text),
						layout = {GrowWidth = 1},
					},
					Breadcrumb{Items = names, Icons = {scene = "world"}, OnSelect = h.on_breadcrumb},
					ScrollablePanel{
						Ref = tree_scroll,
						ScrollX = false,
						ScrollY = true,
						Padding = Rect(),
						layout = {GrowWidth = 1, GrowHeight = 1},
					}{
						EntityTree{
							Ref = tree,
							RootEntities = (get_document_roots(document)),
							RootLabels = select(2, get_document_roots(document)),
							SelectedKey = props.SelectedEntityGUID,
							ShowVirtualChildren = true,
							GroupByOwner = true,
							-- a prefab being edited is the one root: it is the tree's header, not a level
							FlattenSingleRoot = true,
							FilterCallback = h.filter,
							layout = {GrowWidth = 1, FitHeight = true},
							MultiSelect = true,
							OnSelect = h.on_select,
							OnSelectionChanged = h.on_selection_changed,
							OnNodeHover = h.on_hover,
							OnIsNodeDimmed = h.is_dimmed,
							OnGetNodeButtons = h.get_node_buttons,
							OnNodeDoubleClick = h.on_double_click,
							OnNodeContextMenu = h.on_context_menu,
						},
					},
				},
				ScrollablePanel{
					Ref = property_scroll,
					ScrollX = false,
					ScrollY = true,
					Padding = "none",
					layout = {GrowWidth = 1, GrowHeight = 1},
				}{
					PanelElement{
						Name = "PropertyEditorFrame",
						transform = true,
						layout = {
							GrowWidth = 1,
							FitHeight = true,
							FitWidth = false,
							MinSize = Vec2(size.x - 24, 0),
							Padding = Rect(2, 2, 2, 2),
						},
					}{
						PropertyEditor{
							Ref = property_editor,
							OnPropertyEdited = h.on_property_edited,
							CategoryOrder = COMPONENT_ORDER,
							OnContextActions = prefab_tools.GetPropertyActions,
							OnCategoryContextMenu = h.on_category_menu,
							OnGetCategoryBadge = prefab_tools.GetCategoryBadge,
							OnGetPropertyBadge = h.get_property_badge,
							layout = {
								GrowWidth = 1,
								GrowHeight = 1,
								FitWidth = false,
								MinSize = Vec2(size.x - 28, 0),
							},
						},
					},
				},
			},
			CornerButton{
				Name = "PickerButton",
				Icon = "target",
				Tooltip = "pick an entity in the scene",
				Anchor = tree_scroll,
				OffsetX = -4,
				OffsetY = 0,
				Active = picking,
				OnClick = |self|-> do
					if picker.IsActive() then
						picker.Stop()
					else
						self.mouse_input:SetCursorOverride("crosshair")
						picker.Start{
							mode = "entity",
							on_pick = |target|->h.set_selected_target(target),
							on_stop = ||->self.mouse_input:ClearCursorOverride(),
						}
					end

					return true
				end,
			},
			CornerButton{
				Name = "AddComponentButton",
				Icon = "plus",
				Tooltip = "add a component to the selected entity",
				Anchor = property_scroll,
				OffsetX = -16,
				OffsetY = -8,
				OnClick = ||-> do
					local entity = tree.current:GetSelectedEntity()

					if not entity or not can_edit_components(entity) then return true end

					AssetBrowser{
						Key = "AssetPicker",
						PickerCategory = "components",
						ComponentTarget = entity,
						OnPick = |asset|->editor_history.AddComponent(entity, asset.name),
					}
					return true
				end,
			},
		}
	end
)
-- one editor at a time has the gizmo, the camera and the prefab that is edited: opening it on something else closes
-- the one that is open
local open

return function(props)
	if open and open:IsValid() and open.editor_key ~= props.Key then open:Remove() end

	open = react.OpenWindow(
		props.Key,
		Editor,
		{
			RequestMouse = props.RequestMouse,
			SelectedEntityGUID = props.SelectedEntityGUID,
			OnClose = props.OnClose,
			Document = props.Document,
		}
	)
	open.editor_key = props.Key
	return open
end
