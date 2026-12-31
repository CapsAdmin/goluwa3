local players = import("goluwa/network/players.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Rect = import("goluwa/structs/rect.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local tooltip = import("goluwa/render2d/ui/tooltip.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local physics = import("goluwa/physics.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local clipboard = import("goluwa/bindings/clipboard.lua")
local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local previews = import("goluwa/render3d/tools/asset_preview.lua")
local assets = import("goluwa/assets.lua")
local prefab = import("goluwa/entities/prefab.lua")
local model_catalog = import("lua/model_catalog.lua")
local model_families = import("lua/model_families.lua")
local weapons = import("lua/weapons.lua")
local weapon_categories = import("lua/weapon_categories.lua")
local npcs = import("lua/npcs.lua")
local interactives = import("lua/interactives.lua")
local vehicles = import("lua/vehicles.lua")
local spawn_requests = import("lua/spawn_requests.lua")
local toolgun = import("lua/toolgun.lua")
local spawnmenu = {}
local TILE_SIZE = 84
local LABELED_TILE_SIZE = 120
local LABEL_HEIGHT = 20
local PAGE_LAYOUT = {
	GrowWidth = 1,
	GrowHeight = 1,
	FitHeight = false,
	Direction = "y",
	AlignmentX = "stretch",
}
local SPAWN_RANGE = 40
local DEFAULT_DISTANCE = 3
local TRACE_OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}
local LEFT_TABS = {"Models", "Weapons", "Interactive", "Vehicles", "NPCs", "Entities"}
local root = NULL
local colors = {}

local function refresh_colors()
	local active = theme.active

	if colors.theme == active then return end

	colors.theme = active
	colors.text = active:GetColor("text")
	colors.primary = active:GetColor("primary")
	colors.border = active:GetColor("border")
	colors.fill = active:GetColor("surface_alt")
	colors.preview_background = {r = 0.2, g = 0.21, b = 0.24, a = 1}
	colors.pulse = {r = colors.text.r, g = colors.text.g, b = colors.text.b, a = 0.15}
	colors.font = active:GetFont("body", "XS")
end

local function get_aim()
	local camera = render3d.GetCamera()
	local origin = camera:GetPosition()
	local forward = camera:GetRotation():GetForward()
	local hit = physics.Sweep(origin, forward * SPAWN_RANGE, 0, players.GetLocal(), nil, TRACE_OPTIONS)
	local position = hit and hit.position or origin + forward * DEFAULT_DISTANCE
	local yaw = math.atan2(-forward.x, -forward.z)
	return position, yaw
end

local STATUSES_PER_ROW = 7
local function new_roll()
	return {rarity = "common", bonus = 0, names = {}}
end

local weapon_state = {roll = new_roll()}
local npc_state = {
	roll = new_roll(),
	weapon = "",
	faction = "friend",
	friendly_fire = false,
	reaction = "",
	health = 0,
	god = false,
	scale = "",
	caps = {},
}

local function get_spawn_options(kind)
	if kind == "weapon" then return weapons.Roller and weapon_state.roll or nil end

	if kind == "npc" then
		return {
			Faction = npc_state.faction,
			FriendlyFire = npc_state.friendly_fire,
			FearCap = npc_state.caps.FearCap,
			AngerCap = npc_state.caps.AngerCap,
			LoyaltyCap = npc_state.caps.LoyaltyCap,
			Weapon = npc_state.weapon ~= "" and npc_state.weapon or nil,
			Roll = npc_state.weapon ~= "" and weapons.Roller and npc_state.roll or nil,
			Reaction = npc_state.reaction ~= "" and npc_state.reaction or nil,
			Health = npc_state.health > 0 and npc_state.health or nil,
			God = npc_state.god or nil,
			Scale = tonumber(npc_state.scale),
		}
	end
end

-- an entry like those of the asset index, for a prefab that is listed here under its own label
local function make_prefab_entry(name, label, spawn_name, kind)
	local category = assets.categories.prefabs
	return {
		category = "prefabs",
		root = category.roots[1],
		name = name,
		path = category.get_path(name),
		label = label,
		spawn_name = spawn_name,
		kind = kind,
	}
end

local function make_weapon_entries(category)
	local entries = {}

	for _, name in ipairs(weapons.GetNames()) do
		local definition = weapons.Definitions[name]

		if definition.Category ~= category then goto continue end

		entries[#entries + 1] = make_prefab_entry(name, definition.DisplayName ?? name, name, "weapon")
		::continue::
	end

	return entries
end

local function make_interactive_entries()
	local entries = {}

	for _, name in ipairs(interactives.Names) do
		entries[#entries + 1] = make_prefab_entry(interactives.GetPrefabName(name), name, name, "interactive")
	end

	return entries
end

local function make_vehicle_entries()
	local entries = {}

	for _, name in ipairs(vehicles.Names) do
		entries[#entries + 1] = make_prefab_entry(vehicles.GetPrefabName(name), vehicles.Definitions[name].DisplayName, name, "vehicle")
	end

	return entries
end

local function make_npc_entries()
	local entries = {}

	for _, name in ipairs(npcs.GetNames()) do
		if npcs.IsKinematic(name) then
			entries[#entries + 1] = {
				category = "animals",
				name = name,
				path = name,
				label = name,
				spawn_name = name,
				kind = "npc",
			}
		else
			entries[#entries + 1] = make_prefab_entry(npcs.GetPrefabName(name), name, name, "npc")
		end
	end

	return entries
end

-- spawnable prefabs from any addon, grouped by the Category of their info
local function get_prefab_categories()
	local result = {}
	local seen = {}

	for _, name in ipairs(prefab.Find{Spawnable = true}) do
		local category = prefab.definitions[name].info.Category or "other"

		if not seen[category] then
			seen[category] = true
			result[#result + 1] = category
		end
	end

	table.sort(result)
	return result
end

local function make_prefab_entries(category)
	local entries = {}

	for _, name in ipairs(prefab.Find{Spawnable = true}) do
		local info = prefab.definitions[name].info

		if (info.Category or "other") == category then
			entries[#entries + 1] = make_prefab_entry(name, info.Label or name, name, "prefab")
		end
	end

	return entries
end

function spawnmenu.Spawn(entry)
	local position, yaw = get_aim()
	local kind = entry.category == "models" and "prop" or entry.kind
	local name = kind == "prop" and entry.path or entry.spawn_name
	spawn_requests.Spawn(kind, name, position, yaw, get_spawn_options(kind))
end

local function open_entry_menu(entry)
	local copy = MenuItem{Text = "Copy path", Icon = "copy", OnClick = ||->clipboard.Set(entry.path)}

	if entry.kind == "weapon" then
		Panel.OpenContextMenu(
			{OnClose = |menu|->menu:Remove()},
			MenuItem{Text = "Spawn", Icon = "plus", OnClick = ||->spawnmenu.Spawn(entry)},
			MenuItem{Text = "Give", Icon = "user", OnClick = ||->spawn_requests.Give(entry.spawn_name, get_spawn_options("weapon"))},
			copy
		)
		return
	end

	Panel.OpenContextMenu({OnClose = |menu|->menu:Remove()}, copy)
end

local function draw_tile(item, index, x, y, w, h, selected, hovered)
	refresh_colors()
	render2d.DrawBox(
		x,
		y,
		w,
		h,
		4,
		colors.preview_background,
		hovered and colors.primary or colors.border,
		hovered and -2 or -1
	)
	local label = item.label ?? item.name
	local preview = previews.Request(item)
	local size = math.min(w, h - LABEL_HEIGHT) - 4

	if preview.status == "ready" then
		previews.Draw(preview, x + (w - size) / 2, y + 2, size, size)
	elseif preview.status == "loading" or preview.status == "queued" then
		colors.pulse.a = 0.12 + 0.08 * math.sin(system.GetUnscaledElapsedTime() * 5 + index)
		render2d.DrawBox(x + w * 0.3, y + (h - LABEL_HEIGHT) * 0.45, w * 0.4, 6, 3, colors.pulse)
	end

	do
		if item.label_width ~= w then
			item.label_width = w
			item.elided = colors.font:ElideText(label, w - 4)
		end

		local tw = colors.font:GetTextSize(item.elided)
		render2d.SetTexture(nil)
		render2d.SetColor(1, 1, 1, 1)
		colors.font:DrawText(item.elided, x + (w - tw) / 2, y + h - LABEL_HEIGHT + 3, 0)
	end
end

local TileGrid = react.Component(
	|props|-> do
		local hovered, set_hovered = react.UseState()
		local size = props.Items[1] and props.Items[1].label and LABELED_TILE_SIZE or TILE_SIZE
		return ui.Column{
			layout = {
				GrowWidth = 1,
				GrowHeight = 1,
				FitHeight = false,
				ChildGap = 4,
				AlignmentX = "stretch",
			},
		}{
			ui.VirtualGrid{
				Items = props.Items,
				CellWidth = size,
				ExtraHeight = 0,
				Gap = 4,
				ContentPadding = 4,
				OnDrawItem = draw_tile,
				OnClick = spawnmenu.Spawn,
				OnContextMenu = open_entry_menu,
				OnHoverItem = set_hovered,
				layout = {GrowWidth = 1, GrowHeight = 1},
			},
			ui.Text{
				Text = hovered ? hovered.path : "",
				Color = "text_disabled",
				Elide = true,
				layout = {GrowWidth = 1, FitWidth = false},
			},
		}
	end
)

local make_tree_item
local TOOLTIP_OPTIONS = {Delay = 0.4, MaxWidth = 560}

local function show_entry_tooltip(grid, entry)
	if entry then
		tooltip.Show(grid:GetContentPanel(), (entry.game ?? entry.source) .. "\n" .. entry.path, TOOLTIP_OPTIONS)
	else
		tooltip.Hide()
	end
end
local function ensure_item_children(item)
	if item.ChildrenLoaded then return false end

	item.ChildrenLoaded = true
	item.Children = {}

	for _, child in ipairs(item.Source.Children) do
		item.Children[#item.Children + 1] = make_tree_item(child, item.Key .. "/" .. child.Name, item.Depth + 1)
	end

	return true
end

function make_tree_item(node, key, depth)
	local branch = #node.Children > 0
	local item = {
		Key = key,
		Text = node.Name,
		Source = node,
		Depth = depth,
		Icon = branch and
			(
				|_,expanded|->expanded and
				"folder_open" or
				"folder"
			)
			or
			"layers",
		Children = branch and {__lazy = true} or {},
		ChildrenLoaded = not branch,
	}

	if branch and depth < 2 then ensure_item_children(item) end

	return item
end

local ModelsPage = react.Component(
	||-> do
		local generation, set_generation = react.UseState(0)
		react.UseEffect(||->model_catalog.ListenMounts(||->set_generation(|g|->g + 1)), {})
		local roots = react.UseMemo(model_catalog.Build, {generation})
		local tree_items = react.UseMemo(
			||-> do
				local items = {}

				for _, node in ipairs(roots) do
					items[#items + 1] = make_tree_item(node, node.Name, 0)
				end

				return items
			end,
			{roots}
		)
		local selected, set_selected = react.UseState(roots[1])
		local query, set_query = react.UseState("")
		local version, set_version = react.UseState(0)
		local hovered, set_hovered = react.UseState()
		local applied_query = react.UseDebounce(query, 0.12)
		local expanded = react.UseRef({})
		local tree = react.UseRef()
		local grid = react.UseRef()
		react.UseEffect(
			||->model_families.Listen(||->set_version(|v|->v + 1)),
			{}
		)
		local items = react.UseMemo(
			||-> do
				local scope = model_catalog.Collect(selected)
				local text = applied_query:match("^%s*(.-)%s*$")

				if text == "" then return scope end

				return assets.Search("models", text, {entries = scope})
			end,
			{selected, applied_query, version}
		)
		local pending, total = model_families.GetPending()
		react.UseLayoutEffect(
			||-> do
				set_selected(roots[1])

				if tree.current then tree.current:SetSelectedKey(tree_items[1].Key) end
			end,
			{tree_items}
		)
		local status = hovered and hovered.path or ("%d models"):format(#items)

		if pending > 0 then
			status = status .. ("  (sizes %d%%)"):format(math.floor((1 - pending / total) * 100))
		end

		return ui.Column{
			layout = {
				GrowWidth = 1,
				GrowHeight = 1,
				FitHeight = false,
				ChildGap = 6,
				AlignmentX = "stretch",
			},
		}{
			ui.TextEdit{
				Hint = "Search",
				Wrap = false,
				ScrollX = false,
				ScrollY = false,
				ScrollbarVisible = false,
				Size = Vec2(0, 26),
				MinSize = Vec2(0, 26),
				MaxSize = Vec2(0, 26),
				OnTextChanged = |_,text|->set_query(text),
				layout = {GrowWidth = 1},
			},
			ui.Splitter{InitialSize = 220, layout = {GrowWidth = 1, GrowHeight = 1}}{
				ui.ScrollablePanel{
					Padding = Rect(),
					ScrollX = false,
					ScrollY = true,
					layout = {GrowWidth = 1, GrowHeight = 1},
				}{
					ui.Tree{
						Ref = tree,
						Items = tree_items,
						LabelGrow = true,
						layout = {GrowWidth = 1, FitHeight = true},
						OnIsExpanded = |_,_,key|->expanded.current[key] == true,
						OnToggle = |node,is_expanded,key|-> do
							expanded.current[key] = is_expanded == true

							if is_expanded and ensure_item_children(node) then
								tree.current:RefreshBranchForKey(key)
							end
						end,
						OnSelect = |node|-> do
							if node then set_selected(node.Source) end
						end,
					},
				},
				ui.Column{
					layout = {
						GrowWidth = 1,
						GrowHeight = 1,
						FitHeight = false,
						ChildGap = 4,
						AlignmentX = "stretch",
					},
				}{
					ui.VirtualGrid{
						Ref = grid,
						Items = items,
						CellWidth = LABELED_TILE_SIZE,
						ExtraHeight = 0,
						Gap = 4,
						ContentPadding = 4,
						OnDrawItem = draw_tile,
						OnClick = spawnmenu.Spawn,
						OnContextMenu = open_entry_menu,
						OnHoverItem = |entry|-> do
							set_hovered(entry)
							show_entry_tooltip(grid.current, entry)
						end,
						layout = {GrowWidth = 1, GrowHeight = 1},
					},
					ui.Text{
						Text = status,
						Color = "text_disabled",
						Elide = true,
						layout = {GrowWidth = 1, FitWidth = false},
					},
				},
			},
		}
	end
)
local LEFT_PANE_SHARE = 0.54
local LEFT_PANE_INSET = 118
local NPC_GRID_GAP = 4
local NPC_GRID_PADDING = 4
local EntryGrid = react.Component(
	|props|-> do
		local items = react.UseMemo(props.Make, {props.Group})
		local columns = math.max(
			math.floor((Panel.World.transform:GetSize().x * LEFT_PANE_SHARE - LEFT_PANE_INSET) / (LABELED_TILE_SIZE + NPC_GRID_GAP)),
			1
		)
		local height = math.ceil(#items / columns) * (LABELED_TILE_SIZE + NPC_GRID_GAP * 2) + NPC_GRID_PADDING * 2 + NPC_GRID_GAP * 2
		return ui.VirtualGrid{
			Items = items,
			CellWidth = LABELED_TILE_SIZE,
			ExtraHeight = 0,
			Gap = NPC_GRID_GAP,
			ContentPadding = NPC_GRID_PADDING,
			OnDrawItem = draw_tile,
			OnClick = spawnmenu.Spawn,
			OnContextMenu = open_entry_menu,
			Size = Vec2(0, height),
			MinSize = Vec2(0, height),
			MaxSize = Vec2(0, height),
			layout = {GrowWidth = 1},
		}
	end
)
local RollPanel = react.Component(
	|props|-> do
		local roller = weapons.Roller
		local roll, set_roll = react.UseState(props.State.roll)
		local version, set_version = react.UseState(0)
		local rarity_options = react.UseMemo(
			||->list.map(roller.Rarities, |rarity|->{Text = rarity.name, Value = rarity.name}),
			{}
		)
		local bonus_options = react.UseMemo(
			||-> do
				local options = {}

				for i = 0, roller.MaxBonus do
					options[#options + 1] = {Text = "+" .. i, Value = i}
				end

				return options
			end,
			{}
		)
		local status_rows = react.UseMemo(
			||-> do
				local rows = {}

				for i, name in ipairs(roller.Names) do
					local row = math.ceil(i / STATUSES_PER_ROW)
					rows[row] = rows[row] ?? {}
					table.insert(rows[row], name)
				end

				return rows
			end,
			{}
		)
		local function update(rarity, bonus, names)
			props.State.roll = {rarity = rarity, bonus = bonus, names = names}
			set_roll(props.State.roll)
		end

		return ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XS", AlignmentX = "stretch"}}{
			ui.Row{layout = {ChildGap = "S", AlignmentY = "center"}}{
				ui.Text{Text = "Rarity", Color = "text_disabled"},
				ui.Dropdown{
					Key = "rarity" .. version,
					Options = rarity_options,
					Value = roll.rarity,
					Padding = "XS",
					OnSelect = |value|->update(value, roll.bonus, roll.names),
				},
				ui.Text{Text = "Bonus", Color = "text_disabled"},
				ui.Dropdown{
					Key = "bonus" .. version,
					Options = bonus_options,
					Value = roll.bonus,
					Padding = "XS",
					OnSelect = |value|->update(roll.rarity, value, roll.names),
				},
				ui.Button{
					Text = "Randomize",
					OnClick = ||-> do
						local random = roller.RandomRoll()
						update(random.rarity, random.bonus, random.names)
						set_version(|current|->current + 1)
					end,
				},
				ui.Button{
					Text = "Reset",
					OnClick = ||-> do
						update("common", 0, {})
						set_version(|current|->current + 1)
					end,
				},
			},
			list.map(
				status_rows,
				|row|->ui.Row{Key = row[1], layout = {ChildGap = "M", AlignmentY = "center"}}{
					list.map(
						row,
						|name|->ui.Checkbox{
							Key = name .. version,
							Text = name,
							Value = list.find(roll.names, |candidate|->candidate == name) ~= nil,
							OnChange = |checked|-> do
								local names = list.filter(roll.names, |candidate|->candidate ~= name)

								if checked then names[#names + 1] = name end

								update(roll.rarity, roll.bonus, names)
							end,
						}
					),
				}
			),
		}
	end
)
local NPC_FACTIONS = {
	{Text = "Yours", Value = "friend"},
	{Text = "Against you", Value = "enemy"},
	{Text = "Neutral", Value = "neutral"},
}
local NPC_FEELINGS = {
	{Text = "Fear", Key = "FearCap"},
	{Text = "Anger", Key = "AngerCap"},
	{Text = "Loyalty", Key = "LoyaltyCap"},
}
local NPC_REACTIONS = {
	{Text = "Normal hits", Value = ""},
	{Text = "Always flinch", Value = "flinch"},
	{Text = "Always stagger", Value = "stagger"},
	{Text = "Always knock out", Value = "knockdown"},
}
local NPC_HEALTHS = {
	{Text = "Default", Value = 0},
	{Text = "1", Value = 1},
	{Text = "10", Value = 10},
	{Text = "100", Value = 100},
	{Text = "1000", Value = 1000},
	{Text = "100000", Value = 100000},
}
local NpcOptions = react.Component(
	||-> do
		local weapon, set_weapon = react.UseState(npc_state.weapon)
		local faction, set_faction = react.UseState(npc_state.faction)
		local friendly_fire, set_friendly_fire = react.UseState(npc_state.friendly_fire)
		local caps, set_caps = react.UseState(npc_state.caps)
		local reaction, set_reaction = react.UseState(npc_state.reaction)
		local health, set_health = react.UseState(npc_state.health)
		local god, set_god = react.UseState(npc_state.god)
		local weapon_options = react.UseMemo(
			||-> do
				local options = {{Text = "None", Value = ""}}

				for _, name in ipairs(weapons.GetNames()) do
					options[#options + 1] = {Text = weapons.Definitions[name].DisplayName ?? name, Value = name}
				end

				return options
			end,
			{}
		)
		return ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XS", AlignmentX = "stretch"}}{
			ui.Row{layout = {ChildGap = "S", AlignmentY = "center"}}{
				ui.Text{Text = "Weapon", Color = "text_disabled"},
				ui.Dropdown{
					Options = weapon_options,
					Value = weapon,
					Padding = "XS",
					OnSelect = |value|-> do
						npc_state.weapon = value
						set_weapon(value)
					end,
				},
				ui.Text{Text = "Faction", Color = "text_disabled"},
				ui.Dropdown{
					Options = NPC_FACTIONS,
					Value = faction,
					Padding = "XS",
					OnSelect = |value|-> do
						npc_state.faction = value
						set_faction(value)
					end,
				},
				ui.Checkbox{
					Text = "Friendly fire",
					Value = friendly_fire,
					OnChange = |checked|-> do
						npc_state.friendly_fire = checked
						set_friendly_fire(checked)
					end,
				},
			},
			ui.Row{layout = {ChildGap = "S", AlignmentY = "center"}}{
				list.map(
					NPC_FEELINGS,
					|feeling|->ui.Row{Key = feeling.Key, layout = {ChildGap = "XS", AlignmentY = "center", GrowWidth = 1}}{
						ui.Text{
							Text = feeling.Text .. (caps[feeling.Key] and string.format(" %d%%", caps[feeling.Key] * 100) or " (kind)"),
							Color = "text_disabled",
						},
						ui.Slider{
							Value = caps[feeling.Key] ?? 1,
							Min = 0,
							Max = 1,
							OnChange = |value|-> do
								local next_caps = table.copy(npc_state.caps)
								next_caps[feeling.Key] = value
								npc_state.caps = next_caps
								set_caps(next_caps)
							end,
							layout = {GrowWidth = 1, MinSize = Vec2(80, 24)},
						},
					}
				),
				ui.Button{
					Text = "Kind defaults",
					OnClick = ||-> do
						npc_state.caps = {}
						set_caps(npc_state.caps)
					end,
				},
			},
			ui.Row{layout = {ChildGap = "S", AlignmentY = "center"}}{
				ui.Text{Text = "Reaction", Color = "text_disabled"},
				ui.Dropdown{
					Options = NPC_REACTIONS,
					Value = reaction,
					Padding = "XS",
					OnSelect = |value|-> do
						npc_state.reaction = value
						set_reaction(value)
					end,
				},
				ui.Text{Text = "Health", Color = "text_disabled"},
				ui.Dropdown{
					Options = NPC_HEALTHS,
					Value = health,
					Padding = "XS",
					OnSelect = |value|-> do
						npc_state.health = value
						set_health(value)
					end,
				},
				ui.Text{Text = "Scale", Color = "text_disabled"},
				ui.TextEdit{
					Hint = "1",
					Text = npc_state.scale,
					Wrap = false,
					ScrollX = false,
					ScrollY = false,
					ScrollbarVisible = false,
					Size = Vec2(70, 26),
					MinSize = Vec2(70, 26),
					MaxSize = Vec2(70, 26),
					OnTextChanged = |_, text|-> do
						npc_state.scale = text
					end,
				},
				ui.Checkbox{
					Text = "God mode (regenerates instead of dying)",
					Value = god,
					OnChange = |checked|-> do
						npc_state.god = checked
						set_god(checked)
					end,
				},
			},
			weapon ~= "" and weapons.Roller and RollPanel{State = npc_state},
		}
	end
)
local NpcsPage = react.Component(
	||->ui.Column{
		layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, ChildGap = 6, AlignmentX = "stretch"},
	}{
		ui.ScrollablePanel{
			Padding = "XS",
			ScrollX = false,
			ScrollY = true,
			layout = {GrowWidth = 1, GrowHeight = 1},
		}{
			EntryGrid{Group = "npcs", Make = make_npc_entries},
		},
		NpcOptions{},
	}
)
local WeaponsPage = react.Component(
	||-> do
		local categories = react.UseMemo(
			||-> do
				local result = {}
				local seen = {}

				for _, name in ipairs(weapons.GetNames()) do
					local category = weapons.Definitions[name].Category

					if not seen[category] then
						seen[category] = true
						result[#result + 1] = category
					end
				end

				table.sort(result)
				return result
			end,
			{}
		)
		return ui.Column{
			layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, ChildGap = 6, AlignmentX = "stretch"},
		}{
			ui.ScrollablePanel{
				Padding = "XS",
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{
				ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XS", AlignmentX = "stretch"}}{
					list.map(
						categories,
						|category|->ui.Collapsible{
							Key = category,
							Title = weapon_categories.Get(category).Label,
							HeaderMode = "text",
						}{
							EntryGrid{Group = category, Make = ||->make_weapon_entries(category)},
						}
					),
				},
			},
			weapons.Roller and RollPanel{State = weapon_state},
		}
	end
)
local EntitiesPage = react.Component(
	||-> do
		local categories = react.UseMemo(get_prefab_categories, {})
		return ui.ScrollablePanel{
			Padding = "XS",
			ScrollX = false,
			ScrollY = true,
			layout = {GrowWidth = 1, GrowHeight = 1},
		}{
			ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XS", AlignmentX = "stretch"}}{
				list.map(
					categories,
					|category|->ui.Collapsible{Key = category, Title = category, HeaderMode = "text"}{
						EntryGrid{Group = "prefab_" .. category, Make = ||->make_prefab_entries(category)},
					}
				),
			},
		}
	end
)
local ListPage = react.Component(
	|props|-> do
		local items = react.UseMemo(props.Make, {})
		return TileGrid{Items = items}
	end
)
local UtilitiesPage = react.Component(
	|props|-> do
		local version, set_version = react.UseState(0)
		local selected, set_selected = react.UseState("Sun")
		local programs = react.UseMemo(
			||->list.filter(desktop.GetPrograms(), |program|->program.Content ~= nil),
			{version}
		)
		local program = list.find(programs, |candidate|->candidate.Name == selected) ?? programs[1]
		react.UseEvent("DesktopChanged", ||->set_version(|current|->current + 1))
		local categories = react.UseMemo(
			||-> do
				local result = {}
				local by_name = {}

				for _, candidate in ipairs(programs) do
					local name = candidate.Category ?? "desktop"

					if not by_name[name] then
						by_name[name] = {Name = name, Programs = {}}
						result[#result + 1] = by_name[name]
					end

					list.insert(by_name[name].Programs, candidate)
				end

				return result
			end,
			{programs}
		)
		return ui.Splitter{InitialSize = 180, layout = {GrowWidth = 1, GrowHeight = 1}}{
			ui.ScrollablePanel{
				Padding = "XS",
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{
				ui.Column{
					layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XXS", AlignmentX = "stretch"},
				}{
					list.map(
						categories,
						|category|->ui.Collapsible{Key = category.Name, Title = category.Name, HeaderMode = "text"}{
							list.map(
								category.Programs,
								|candidate|->ui.MenuItem{
									Key = candidate.Name,
									Text = candidate.Name,
									Icon = candidate.Icon,
									Padding = "S",
									Selected = candidate == program,
									OnClick = ||->set_selected(candidate.Name),
								}
							),
						}
					),
				},
			},
			ui.Column{
				layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, AlignmentX = "stretch"},
			}{
				program and
				program.Content{Key = program.Name, BarHidden = false},
			},
		}
	end
)
local function select_tool(name)
	toolgun.Select(name)
	local holder = players.GetLocal().weapon_holder
	local weapon = holder:FindWeapon("weapon_toolgun")

	if weapon then holder:Equip(weapon, "right") end
end

local function build_tool_items(tool, on_change)
	local children = {}

	for i, setting in ipairs(tool.Settings) do
		children[i] = {
			Key = setting.Key,
			Text = setting.Text,
			Type = setting.Type,
			Value = toolgun.GetSetting(players.GetLocal(), tool.Name, setting.Key),
			Default = setting.Default,
			Min = setting.Min,
			Max = setting.Max,
			Precision = setting.Precision,
			ShowSlider = setting.Min ~= nil and setting.Max ~= nil,
			Options = setting.Options,
			Description = setting.Description,
			OnChange = |_,value|->on_change(setting.Key, value),
		}
	end

	return {{Key = tool.Name, Text = "Settings", Expanded = true, Children = children}}
end

local ToolsPage = react.Component(
	||-> do
		local selected, set_selected = react.UseState(toolgun.GetSelected(players.GetLocal()))
		local revision, set_revision = react.UseState(0)
		local editing = react.UseRef(false)
		local tool = toolgun.Tools[selected]
		react.UseEvent(
			"ToolgunChanged",
			|name,key|-> do
				if not key then
					set_selected(name)
				elseif not editing.current then
					set_revision(|current|->current + 1)
				end
			end
		)
		local on_change = react.UseCallback(
			|key,value|-> do
				editing.current = true
				toolgun.SetSetting(selected, key, value)
				editing.current = false
			end,
			{selected}
		)
		local items = react.UseMemo(||->build_tool_items(tool, on_change), {selected, revision})
		return ui.Splitter{InitialSize = 190, layout = {GrowWidth = 1, GrowHeight = 1}}{
			ui.ScrollablePanel{
				Padding = "XS",
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{
				ui.Column{
					layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XXS", AlignmentX = "stretch"},
				}{
					list.map(
						toolgun.Categories,
						|category|->ui.Collapsible{Key = category, Title = category, HeaderMode = "text"}{
							list.map(
								toolgun.GetTools(category),
								|candidate|->ui.MenuItem{
									Key = candidate.Name,
									Text = candidate.DisplayName,
									Padding = "S",
									Selected = candidate.Name == selected,
									OnClick = ||->select_tool(candidate.Name),
								}
							),
						}
					),
				},
			},
			ui.ScrollablePanel{
				Padding = "M",
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{
				ui.Column{
					layout = {GrowWidth = 1, FitHeight = true, ChildGap = "S", AlignmentX = "stretch"},
				}{
					ui.Text{Key = "title", Text = tool.DisplayName, Font = "heading L", IgnoreMouseInput = true},
					ui.Text{
						Key = "description",
						Text = tool.Description,
						Color = "text_disabled",
						Wrap = true,
						IgnoreMouseInput = true,
						layout = {GrowWidth = 1, FitWidth = false},
					},
					tool.Settings[1] and
					ui.PropertyEditor{Key = selected .. revision, Items = items, layout = {GrowWidth = 1}},
				},
			},
		}
	end
)
local LEFT_PAGES = {
	Models = ||->ModelsPage{},
	Weapons = ||->WeaponsPage{},
	Interactive = ||->ListPage{Make = make_interactive_entries},
	Vehicles = ||->ListPage{Make = make_vehicle_entries},
	NPCs = ||->NpcsPage{},
	Entities = ||->EntitiesPage{},
}
local SpawnMenu = react.Component(
	||-> do
		local tab, set_tab = react.UseState("Models")
		local right_tab, set_right_tab = react.UseState("Tools")
		local width = react.UseMemo(||->Panel.World.transform:GetSize().x, {})
		return ui.Panel{
			Ref = |entity|-> do
				root = entity ?? NULL
			end,
			transform = true,
			layout = {Direction = "x", AlignmentY = "stretch", Padding = Rect() + 48},
			visual = true,
			mouse_input = {RequestMouse = true},
			OnMouseInput = |_,button,press|-> do
				if button == "button_1" and press and MouseInput.GetHoveredObject() == root then
					spawnmenu.Hide()
				end
			end,
		}{
			ui.Splitter{InitialSize = width * 0.54 - 48, layout = {GrowWidth = 1, GrowHeight = 1}}{
				ui.Tabs{
					Value = tab,
					OnChange = set_tab,
					Backed = true,
					layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false},
				}{
					list.map(
						LEFT_TABS,
						|name|->ui.Frame{Key = name, Tab = name, Padding = "S", layout = PAGE_LAYOUT}{LEFT_PAGES[name]()}
					),
				},
				ui.Tabs{
					Value = right_tab,
					OnChange = set_right_tab,
					Backed = true,
					layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false},
				}{
					ui.Frame{Key = "tools", Tab = "Tools", Padding = "S", layout = PAGE_LAYOUT}{ToolsPage{}},
					ui.Frame{Key = "utilities", Tab = "Utilities", Padding = "S", layout = PAGE_LAYOUT}{
						UtilitiesPage{},
					},
				},
			},
		}
	end
)

function spawnmenu.IsShown()
	return root:IsValid() and root.visual:GetVisible()
end

function spawnmenu.Show()
	if not root:IsValid() then react.Mount(SpawnMenu{}, Panel.World) end

	root.transform:SetSize(Panel.World.transform:GetSize())
	root.visual:SetVisible(true)
	players.GetLocal().player_input:SetKeyboardMovement(true)
end

function spawnmenu.Hide()
	if not spawnmenu.IsShown() then return end

	root.visual:SetVisible(false)
	players.GetLocal().player_input:SetKeyboardMovement(false)
end

function spawnmenu.IsEditing()
	local focused = objects.GetFocusedObject()
	return focused and
		focused:IsValid() and
		focused.text and
		focused.text:GetEditable() or
		false
end

function spawnmenu.Hold()
	if spawnmenu.IsShown() then spawnmenu.Hide() else spawnmenu.Show() end
end

function spawnmenu.Release()
	if not spawnmenu.IsEditing() then spawnmenu.Hide() end
end

return spawnmenu
