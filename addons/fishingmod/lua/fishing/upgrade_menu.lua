local event = import("goluwa/event.lua")
local players = import("goluwa/network/players.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local easing = import("goluwa/math/easing.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local fishing = import("lua/fishing.lua")
local upgrades = import("lua/fishing/upgrades.lua")
-- the merchant's rod upgrades: the camera frames him on the left (autorun/render_3d/fishing_upgrade_camera.lua) while
-- this panel slides in on the right, as the inventory menu does on the other side
local upgrade_menu = {}
upgrade_menu.WalkAwayDistance = 3
local PANEL_WIDTH = 520
local PANEL_PADDING = 36
local PANEL_FADE = 140
local MAX_FRAME = 1 / 30
local OPEN_TIME = 0.45
local CLOSE_TIME = 0.3
local ROW_STAGGER = 0.06
local state = {open = false}
local root = NULL
local panel = NULL
local mounted
local closing
local appear_state = setmetatable({}, {__mode = "k"})

function upgrade_menu.IsOpen()
	return state.open
end

function upgrade_menu.GetMerchant()
	return state.merchant
end

function upgrade_menu.Open(merchant)
	state.open = true
	state.merchant = merchant
	event.Call("FishingUpgradeMenuChanged")
end

function upgrade_menu.Close()
	if not state.open then return end

	state.open = false
	event.Call("FishingUpgradeMenuChanged")
end

local function pre_draw(entity)
	render2d.PushAlphaMultiplier(appear_state[entity].value)
end

local function post_draw()
	render2d.PopAlphaMultiplier()
end

-- slides in from the right by distance
local function make_appear(entity, distance)
	appear_state[entity] = {value = 0, distance = distance}
	entity.transform:SetDrawPositionOffset(Vec2(distance, 0))
end

local function appear_to(entity, target, time, delay, ease, callback)
	local appear = appear_state[entity]
	local total = delay + time
	entity.animation:Animate{
		id = "appear",
		get = function()
			return appear.value
		end,
		set = function(value)
			appear.value = value
			entity.transform:SetDrawPositionOffset(Vec2((1 - value) * appear.distance, 0))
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

local function draw_backdrop(entity)
	theme.active:DrawSidePanel(entity.transform:GetSize(), "right")
end

local Appear = react.Component(function(props)
	local ref = react.UseRef()

	react.UseLayoutEffect(
		function()
			appear_to(ref.current, 1, props.Time or 0.35, props.Delay or 0, "outCubic")
		end,
		{}
	)

	return ui.Panel{
		Ref = function(entity)
			ref.current = entity

			if entity then make_appear(entity, props.Distance or 32) end
		end,
		transform = true,
		visual = true,
		animation = true,
		OnPreDraw = pre_draw,
		OnPostDraw = post_draw,
		layout = {Direction = "y", GrowWidth = 1, FitHeight = true, AlignmentX = "stretch"},
	}{props.children}
end)
local Upgrade = react.Component(function(props)
	local upgrade, stats = props.Upgrade, props.Stats
	local level = upgrades.GetLevel(stats, upgrade.Key)
	local maxed = upgrades.IsMaxed(stats, upgrade.Key)
	local affordable = stats.money >= upgrade.Price
	local now = upgrade.Format(stats[upgrade.Key])
	local next_value = upgrade.Format(upgrades.GetValue(upgrade.Key, level + 1))
	return ui.Column{
		layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XXS", AlignmentX = "stretch"},
	}{
		ui.Row{layout = {GrowWidth = 1, AlignmentY = "center"}}{
			ui.Text{Text = upgrade.Label, FontSize = "M"},
			ui.Panel{layout = {GrowWidth = 1}},
			ui.Text{
				Text = upgrade.Max and (level .. " / " .. upgrade.Max) or ("level " .. level),
				Color = "text_disabled",
			},
		},
		ui.Text{
			Text = upgrade.Description,
			Color = "text_disabled",
			Wrap = true,
			layout = {GrowWidth = 1},
		},
		ui.Row{layout = {GrowWidth = 1, AlignmentY = "center", ChildGap = "S"}}{
			ui.Text{Text = maxed and now or (now .. "  >  " .. next_value)},
			ui.Panel{layout = {GrowWidth = 1}},
			ui.Button{
				Text = maxed and "Maxed" or ("Upgrade  $" .. upgrade.Price),
				Padding = "S",
				Disabled = maxed or not affordable,
				OnClick = function()
					upgrades.Request(upgrade.Key)
				end,
			},
		},
	}
end)
local UpgradeMenu = react.Component(function()
	local _, set_version = react.UseState(0)

	local function refresh()
		set_version(function(version)
			return version + 1
		end)
	end

	react.UseEvent("FishingStatsChanged", refresh)
	react.UseEvent("FishingUpgradeBought", refresh)

	react.UseLayoutEffect(function()
		appear_to(panel, 1, OPEN_TIME, 0, "outExpo")
	end, {})

	local stats = fishing.GetLocalStats()
	local rows = {}

	for i, upgrade in ipairs(upgrades.List) do
		rows[i] = Appear{Key = upgrade.Key, Delay = 0.12 + i * ROW_STAGGER, Time = 0.35}{
			Upgrade{Upgrade = upgrade, Stats = stats},
		}
	end

	return ui.Panel{
		Ref = function(entity)
			root = entity or NULL
		end,
		transform = true,
		layout = {Direction = "x", AlignmentY = "stretch"},
		mouse_input = {RequestMouse = true},
	}{
		ui.Panel{layout = {GrowWidth = 1}},
		ui.Panel{
			Ref = function(entity)
				panel = entity or NULL

				if entity then make_appear(entity, PANEL_WIDTH * 0.6) end
			end,
			transform = true,
			visual = true,
			animation = true,
			OnPreDraw = pre_draw,
			OnPostDraw = post_draw,
			OnDraw = draw_backdrop,
			layout = {
				Padding = Rect(PANEL_FADE, PANEL_PADDING, PANEL_PADDING, PANEL_PADDING),
				Direction = "y",
				GrowWidth = 0,
				GrowHeight = 1,
				FitHeight = false,
				MinSize = Vec2(PANEL_WIDTH + PANEL_FADE, 0),
				MaxSize = Vec2(PANEL_WIDTH + PANEL_FADE, 100000),
				AlignmentX = "stretch",
				ChildGap = "M",
			},
		}{
			ui.Column{layout = {GrowWidth = 1, FitHeight = true, AlignmentX = "stretch"}}{
				ui.Text{Text = "Grigori", FontSize = "L"},
				ui.Row{layout = {GrowWidth = 1, AlignmentY = "center"}}{
					ui.Text{Text = "Rod upgrades", Color = "text_disabled"},
					ui.Panel{layout = {GrowWidth = 1}},
					ui.Text{Text = "$" .. stats.money, Color = "positive", FontSize = "M"},
				},
			},
			rows,
			ui.Panel{layout = {GrowHeight = 1}},
			ui.Button{Text = "Close", Padding = "S", OnClick = upgrade_menu.Close},
		},
	}
end)

local function sync()
	if state.open then
		if mounted and not closing then return end

		if mounted then mounted:Unmount() end

		closing = false
		mounted = react.Mount(UpgradeMenu{}, Panel.World)
		root.transform:SetSize(Panel.World.transform:GetSize())
	elseif mounted and not closing then
		closing = true
		local closing_mount = mounted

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

event.AddListener("FishingUpgradeMenuChanged", "fishing_upgrade_menu", sync)

event.AddListener("KeyInput", "fishing_upgrade_menu", function(key, press)
	if not state.open or key ~= "escape" or not press then return end

	upgrade_menu.Close()
	return true
end)

-- walking away from him, or him going away, closes it
event.AddListener("Update", "fishing_upgrade_menu", function()
	if not state.open then return end

	local merchant = state.merchant
	local rig = players.GetLocal()

	if
		not (
			merchant:IsValid() and
			rig and
			rig:IsValid()
		) or
		rig.transform:GetPosition():Distance(merchant.transform:GetWorldPosition()) > upgrade_menu.WalkAwayDistance
	then
		upgrade_menu.Close()
	end
end)

return upgrade_menu
