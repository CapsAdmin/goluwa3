local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local easing = import("goluwa/math/easing.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local weapons = import("lua/weapons.lua")
local weapon_categories = import("lua/weapon_categories.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local player_stats = import("lua/player_stats.lua")
local inventory_ui = {}
local PANEL_WIDTH = 560
-- of the one about the weapon, without the part that fades out
local INFO_WIDTH = 480
local PANEL_PADDING = 36
local PANEL_FADE = 140
local PLACE_NAMES = {right = "Right hand", left = "Left hand"}
local MAX_FRAME = 1 / 30
local OPEN_TIME = 0.45
local CLOSE_TIME = 0.25
local ROW_STAGGER = 0.05
local root = NULL
local mounted
local closing
local panel = NULL
local info_panel = NULL
local appear_state = setmetatable({}, {__mode = "k"})

local function pre_draw(entity)
	render2d.PushAlphaMultiplier(appear_state[entity].value)
end

local function post_draw()
	render2d.PopAlphaMultiplier()
end

-- slides in from the left by distance, from the right when that is negative
local function make_appear(entity, distance)
	appear_state[entity] = {value = 0, distance = distance}
	entity.transform:SetDrawPositionOffset(Vec2(-distance, 0))
end

local function appear_to(entity, target, time, delay, ease, callback)
	local state = appear_state[entity]
	local total = delay + time
	entity.animation:Animate{
		id = "appear",
		get = function()
			return state.value
		end,
		set = function(value)
			state.value = value
			entity.transform:SetDrawPositionOffset(Vec2((value - 1) * state.distance, 0))
		end,
		to = target,
		time = total,
		max_dt = MAX_FRAME,
		interpolation = function(t)
			return easing[ease](math.clamp((t * total - delay) / time, 0, 1))
		end,
		callback = callback,
	}
end

local function draw_backdrop(panel)
	theme.active:DrawSidePanel(panel.transform:GetSize())
end

local function draw_info_backdrop(panel)
	theme.active:DrawSidePanel(panel.transform:GetSize(), "right")
end

local function get_signature()
	local subject = inventory_menu.GetSubject()
	local parts = {#inventory_menu.GetSubjects()}

	for _, place in ipairs(inventory_menu.GetPlaces()) do
		local weapon = subject.weapon_holder:GetWeapon(place)
		parts[#parts + 1] = weapon and weapon:GetName() or ""
	end

	return table.concat(parts, "|")
end

local function get_place_name(place)
	return PLACE_NAMES[place] or place:sub(1, 1):upper() .. place:sub(2)
end

local function get_title(weapon)
	return weapon and weapon.weapon:GetTitle() or "Empty"
end

local function get_category(weapon)
	return weapon_categories.Get(weapon.weapon.Category)
end

local function get_icon(weapon)
	return weapon and get_category(weapon).Icon or "minus"
end

local function get_rarity_color(weapon)
	return weapons.Roller and weapons.Roller.GetColor(weapon.weapon.Rarity) or "text"
end

local function get_summary(info)
	local rarity = info.Rarity ~= "" and info.Rarity or "common"
	local hands = info:IsTwoHanded() and "two hands" or info:IsOffhand() and "off hand" or "one hand"
	return rarity:sub(1, 1):upper() .. rarity:sub(2) .. "  ·  " .. hands
end

local function get_stats(info)
	local stats = {}

	if info:GetDamageScale() ~= 1 then
		stats[#stats + 1] = {"Damage bonus", ("x%.2f"):format(info:GetDamageScale())}
	end

	if #info.Attributes > 0 then
		stats[#stats + 1] = {"Attributes", table.concat(info.Attributes, ", ")}
	end

	if #info.Statuses > 0 then
		stats[#stats + 1] = {"Statuses", table.concat(info.Statuses, ", ")}
	end

	if info:UsesAmmo() then
		stats[#stats + 1] = {"Magazine", tostring(info.ClipSize)}
		stats[#stats + 1] = {"Reload", ("%.1f s"):format(info.ReloadTime)}
	end

	if info.Category == "weapons" then
		stats[#stats + 1] = {"Rate of fire", ("%.1f / s"):format(info.RateMultiplier / info.FireRate)}
	end

	return stats
end

local KEY_HEIGHT = 20
local KEY_FONT_SIZE = 12
local TITLE_FONT_SIZE = 18
local STEP_FONT_SIZE = 13
local COMBO_HEIGHT = 46
local SEPARATOR = " › "
local STAT_HEIGHT = 22

local function get_key_width(key, font, weight)
	return math.max(render2d.GetTextSize(key, font, KEY_FONT_SIZE, weight) + 12, KEY_HEIGHT)
end

-- its name and what to press on one line, the moves on the other. While it is being done, what was done is lit
local function draw_combo(entity, combo)
	local size = entity.transform:GetSize()
	local active = theme.active
	local font, weight = active:GetTextStyle("body")
	local text, muted, accent = active:GetColor("text"), active:GetColor("text_disabled"), active:GetColor("primary")
	local _, playing, at = weapons.Guide.GetPlaying()
	at = playing == combo and at or nil
	render2d.DrawText{
		text = combo.Title,
		x = 0,
		y = 3,
		font = font,
		weight = weight,
		size = TITLE_FONT_SIZE,
		foreground_color = at and accent or text,
	}
	local x = size.x

	for i = #combo.Steps, 1, -1 do
		local keys = combo.Steps[i].Keys

		for j = #keys, 1, -1 do
			local width = get_key_width(keys[j], font, weight)
			x = x - width
			active:DrawKeycap(x, 4, width, KEY_HEIGHT, keys[j], KEY_FONT_SIZE, at and i > at and 0.35 or 1)
			x = x - (j > 1 and 2 or 0)
		end

		x = x - 7
	end

	-- its only move has the name that is already there
	if not combo.Steps[2] then
		render2d.DrawText{
			text = combo.Hint,
			x = 0,
			y = 28,
			font = font,
			weight = weight,
			size = STEP_FONT_SIZE,
			foreground_color = muted,
		}
		return
	end

	local separator = render2d.GetTextSize(SEPARATOR, font, STEP_FONT_SIZE, weight)
	x = 0

	for i, step in ipairs(combo.Steps) do
		render2d.DrawText{
			text = step.Title,
			x = x,
			y = 28,
			font = font,
			weight = weight,
			size = STEP_FONT_SIZE,
			foreground_color = at == i and text or at and i < at and accent or muted,
		}
		x = x + render2d.GetTextSize(step.Title, font, STEP_FONT_SIZE, weight)

		if combo.Steps[i + 1] then
			render2d.DrawText{
				text = SEPARATOR,
				x = x,
				y = 28,
				font = font,
				weight = weight,
				size = STEP_FONT_SIZE,
				foreground_color = muted,
			}
			x = x + separator
		end
	end
end

local Appear = react.Component(
	|props|-> do
		local ref = react.UseRef()
		react.UseLayoutEffect(
			||-> do
				appear_to(ref.current, 1, props.Time ?? 0.3, props.Delay ?? 0, "outCubic")
			end,
			{}
		)
		return ui.Panel{
			Ref = |entity|-> do
				ref.current = entity
				if entity then make_appear(entity, props.Distance ?? 32) end
			end,
			transform = true,
			visual = true,
			animation = true,
			OnPreDraw = pre_draw,
			OnPostDraw = post_draw,
			layout = {Direction = "y", GrowWidth = 1, FitHeight = true, AlignmentX = "stretch"},
		}{props.children}
	end
)
local Stat = react.Component(
	|props|->ui.Row{layout = {GrowWidth = 1, MinSize = Vec2(0, props.Height ?? 0), AlignmentY = "center"}}{
		ui.Text{Text = props.Label, Color = "text_disabled"},
		ui.Panel{layout = {GrowWidth = 1}},
		ui.Text{Text = props.Value},
	}
)
local StatBar = react.Component(
	|props|->ui.Row{layout = {GrowWidth = 1, MinSize = Vec2(0, STAT_HEIGHT), AlignmentY = "center", ChildGap = "S"}}{
		ui.Text{Text = props.Label, Color = "text_disabled", layout = {MinSize = Vec2(70, 0), FitWidth = false}},
		ui.ProgressBar{
			Value = props.Value,
			Color = "primary",
			transform = {Size = Vec2(100, 5)},
			layout = {GrowWidth = 1, FitHeight = false, MinSize = Vec2(0, 5), MaxSize = Vec2(10000, 5)},
		},
		ui.Text{Text = props.Text, AlignX = 1, layout = {MinSize = Vec2(84, 0), FitWidth = false}},
	}
)
local ComboRow = react.Component(
	|props|-> do
		local combo = props.Combo
		return ui.Clickable{
			Mode = "menu",
			Padding = Rect(12, 3, 12, 3),
			OnClick = props.OnClick,
			layout = {Direction = "y", GrowWidth = 1, FitHeight = true, AlignmentX = "stretch"},
		}{
			ui.Panel{
				transform = true,
				visual = true,
				OnDraw = |entity|->draw_combo(entity, combo),
				layout = {GrowWidth = 1, MinSize = Vec2(0, COMBO_HEIGHT)},
			},
		}
	end
)
-- about what is held in the selected place
local WeaponInfo = react.Component(
	|props|-> do
		local weapon, subject = props.Weapon, props.Subject
		local guide = weapons.Guide
		local bars = guide && guide.GetStats(weapon) ?? {}
		local combos = guide && guide.GetCombos(weapon)
		local can_play = guide && props.Place == "right" && guide.CanPlay()
		local rows = {}
		local group

		for i, combo in ipairs(combos ?? {}) do
			if combo.Group ~= group then
				group = combo.Group
				rows[#rows + 1] = ui.Row{Key = group, layout = {GrowWidth = 1, MinSize = Vec2(0, 30), AlignmentY = "end"}}{
					ui.Text{Text = group, Color = "text_disabled"},
				}
			end

			rows[#rows + 1] = Appear{Key = "combo" .. i, Delay = 0.1 + math.min(i, 12) * 0.025, Time = 0.25, Distance = -24}{
				ComboRow{Combo = combo, OnClick = can_play && (||->guide.Play(subject, weapon, combo)) ?? nil},
			}
		end

		return ui.Column{layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, ChildGap = "S", AlignmentX = "stretch"}}{
			ui.Row{layout = {ChildGap = "S", AlignmentY = "center"}}{
				ui.Icon{Icon = get_icon(weapon), IconColor = get_category(weapon).Color},
				ui.Text{Text = get_title(weapon), FontSize = "L", Color = get_rarity_color(weapon)},
			},
			ui.Row{layout = {GrowWidth = 1, MinSize = Vec2(0, STAT_HEIGHT + 8), AlignmentY = "center"}}{
				ui.Text{Text = get_summary(weapon.weapon), Color = "text_disabled"},
			},
			list.map(bars, |row|->StatBar{Key = row[1], Label = row[1], Text = row[2], Value = math.min(row[3], 1)}),
			list.map(get_stats(weapon.weapon), |row|->Stat{Key = row[1], Label = row[1], Value = row[2], Height = STAT_HEIGHT}),
			combos && ui.Row{layout = {GrowWidth = 1, MinSize = Vec2(0, 40), AlignmentY = "end"}}{
				ui.Text{Text = "Combos", FontSize = "M"},
				ui.Panel{layout = {GrowWidth = 1}},
				can_play && ui.Text{Text = "click one to see it", Color = "text_disabled"},
			},
			combos && ui.ScrollablePanel{
				Padding = "XS",
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false},
			}{
				ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XXS", AlignmentX = "stretch"}}{rows},
			},
		}
	end
)
local InventoryMenu = react.Component(
	||-> do
		local _, set_version = react.UseState(0)
		react.UseEvent("InventoryMenuChanged", ||->set_version(|version|->version + 1))
		react.UseEvent("PlayerStatChanged", ||->set_version(|version|->version + 1))
		react.UsePoll(get_signature, 0.1)
		local state = inventory_menu.GetState()
		local subjects = inventory_menu.GetSubjects()
		local subject = inventory_menu.GetSubject()
		local holder = subject.weapon_holder
		local place = state.place
		local current = holder:GetWeapon(place)
		local names = {}
		react.UseLayoutEffect(
			||-> do
				appear_to(panel, 1, OPEN_TIME, 0, "outExpo")
			end,
			{}
		)

		for i, other in ipairs(subjects) do
			names[i] = players.IsLocal(other) and "You" or (other:GetName() .. " " .. i)
		end

		react.UseLayoutEffect(
			||-> do
				if info_panel:IsValid() then
					appear_to(info_panel, 1, OPEN_TIME, 0, "outExpo")
				end
			end,
			{current ?? false}
		)

		return ui.Panel{
			Ref = |entity|-> do
				root = entity ?? NULL
			end,
			transform = true,
			layout = {Direction = "x", AlignmentY = "stretch"},
			mouse_input = {RequestMouse = true},
		}{
			ui.Panel{
				Ref = |entity|-> do
					panel = entity ?? NULL
					if entity then make_appear(entity, PANEL_WIDTH * 0.6) end
				end,
				transform = true,
				visual = true,
				animation = true,
				OnPreDraw = pre_draw,
				OnPostDraw = post_draw,
				OnDraw = draw_backdrop,
				layout = {
					Padding = Rect(PANEL_PADDING, PANEL_PADDING, PANEL_FADE, PANEL_PADDING),
					Direction = "y",
					GrowWidth = 0,
					GrowHeight = 1,
					FitHeight = false,
					MinSize = Vec2(PANEL_WIDTH, 0),
					MaxSize = Vec2(PANEL_WIDTH, 100000),
					AlignmentX = "stretch",
					ChildGap = "S",
				},
			}{
				#subjects > 1 && ui.TabBar{
					Tabs = names,
					Value = names[state.subject],
					Backed = true,
					OnChange = |name|-> do
						for i, other in ipairs(names) do
							if other == name then inventory_menu.SetSubject(i) end
						end
					end,
				},
				ui.Text{Text = names[state.subject], FontSize = "L"},
				ui.Text{Text = "Equipment", Color = "text_disabled"},
				list.map(
					inventory_menu.GetPlaces(),
					|name, i|->Appear{Key = name, Delay = 0.12 + i * ROW_STAGGER, Time = 0.35}{
						ui.MenuItem{
							Text = get_place_name(name) .. "   " .. get_title(holder:GetWeapon(name)),
							Icon = get_icon(holder:GetWeapon(name)),
							Padding = "S",
							Selected = name == place,
							OnClick = ||->inventory_menu.SetPlace(name),
						},
					}
				),
				not inventory_menu.IsMount(place) && ui.Text{Text = "Change " .. get_place_name(place):lower(), Color = "text_disabled"},
				not inventory_menu.IsMount(place) && ui.ScrollablePanel{
					Padding = "XS",
					ScrollX = false,
					ScrollY = true,
					layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false},
				}{
					ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XXS", AlignmentX = "stretch"}}{
						list.map(
							inventory_menu.GetCandidates(place),
							|weapon, i|->Appear{
								Key = place .. ":" .. (weapon and weapon:GetName() or "empty"),
								Delay = (i - 1) * 0.03,
								Time = 0.25,
								Distance = 24,
							}{
								ui.MenuItem{
									Icon = get_icon(weapon),
									Text = get_title(weapon) .. ((weapon or false) == (current or false) and "   (equipped)" or ""),
									Padding = "S",
									Selected = (weapon or false) == (current or false),
									OnClick = ||->inventory_menu.Equip(weapon, place),
								},
							}
						),
					},
				},
				players.IsLocal(subject) && Appear{Key = "stats", Delay = 0.2, Time = 0.3, Distance = 20}{
					ui.Column{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "S", AlignmentX = "stretch"}}{
						list.map(
							player_stats.GetDisplayed(subject),
							|group|->ui.Column{
								Key = group[1],
								layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XXS", AlignmentX = "stretch"},
							}{
								ui.Text{Text = group[1], FontSize = "M"},
								list.map(group[2], |row|->Stat{Key = row[1], Label = row[1], Value = row[2]}),
							}
						),
					},
				},
				ui.Button{Text = "Close", Padding = "S", OnClick = inventory_menu.Close},
			},
			ui.Panel{layout = {GrowWidth = 1}},
			current && ui.Panel{
				Key = place .. ":" .. current:GetName(),
				Ref = |entity|-> do
					info_panel = entity ?? NULL
					if entity then make_appear(entity, -INFO_WIDTH * 0.4) end
				end,
				transform = true,
				visual = true,
				animation = true,
				OnPreDraw = pre_draw,
				OnPostDraw = post_draw,
				OnDraw = draw_info_backdrop,
				layout = {
					Padding = Rect(PANEL_FADE, PANEL_PADDING, PANEL_PADDING, PANEL_PADDING),
					Direction = "y",
					GrowWidth = 0,
					GrowHeight = 1,
					FitHeight = false,
					MinSize = Vec2(INFO_WIDTH + PANEL_FADE, 0),
					MaxSize = Vec2(INFO_WIDTH + PANEL_FADE, 100000),
					AlignmentX = "stretch",
				},
			}{
				WeaponInfo{Weapon = current, Subject = subject, Place = place},
			},
		}
	end
)

function inventory_ui.Sync()
	if inventory_menu.IsOpen() then
		if mounted and not closing then return end

		if mounted then mounted:Unmount() end

		closing = false
		mounted = react.Mount(InventoryMenu{}, Panel.World)
		root.transform:SetSize(Panel.World.transform:GetSize())
	elseif mounted and not closing then
		closing = true
		local closing_mount = mounted

		if info_panel:IsValid() then
			appear_to(info_panel, 0, CLOSE_TIME, 0, "inCubic")
		end

		appear_to(
			panel,
			0,
			CLOSE_TIME,
			0,
			"inCubic",
			function()
				if mounted ~= closing_mount then return end

				mounted:Unmount()
				mounted = nil
				closing = false
			end
		)
	end
end

event.AddListener("InventoryMenuChanged", "inventory_ui", inventory_ui.Sync)
return inventory_ui
