local Vec2 = import("goluwa/structs/vec2.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local rod_screen = {}
rod_screen.Width = 160
rod_screen.Height = 160
rod_screen.Theme = "retro"
local SONAR_RANGE = 12
local VISIBLE_ROWS = 6
local REFRESH = 0.1

local function read(rod)
	if rod.Snapped then return {Mode = "snapped"} end

	local hook = rod:GetHook()

	if rod:IsReeledIn() or not hook then
		local items = {}

		for i, item in ipairs(fishing.GetInventorySorted(rod:GetInventory())) do
			local info = fishing.GetInfo(item.class)
			items[i] = {Class = item.class, Name = info and info.Label or item.class, Count = item.count}
		end

		local selected = rod:GetSelectedClass()
		local info = selected and fishing.GetInfo(selected)
		local experience = rod:GetStat("experience")
		local level = fishing.GetLevel(experience)
		local from, to = fishing.GetLevelExperience(level), fishing.GetLevelExperience(level + 1)
		return {
			Mode = "inventory",
			Items = items,
			Selected = selected,
			Description = info and info.Description,
			Level = level,
			Progress = (experience - from) / (to - from),
			Money = rod:GetStat("money"),
		}
	end

	return {
		Mode = "sonar",
		Length = rod.Length,
		Tension = rod.Tension,
		Strength = rod:GetStat("line_strength"),
		Depth = hook:GetWaterDepth(),
	}
end

local function label(text, color, grow)
	return ui.Text{
		Text = text,
		Color = color or "text",
		IgnoreMouseInput = true,
		layout = grow and {GrowWidth = 1} or nil,
	}
end

local function header(title, info)
	return ui.Frame{
		Name = "window_header",
		IgnoreMouseInput = true,
		layout = {
			Direction = "x",
			GrowWidth = 1,
			FitHeight = true,
			AlignmentY = "center",
			Padding = "header_padding",
		},
	}{
		ui.Text{Text = title, Font = "heading", IgnoreMouseInput = true, layout = {GrowWidth = 1}},
		info and label(info),
	}
end

local function body(children)
	return ui.Column{
		layout = {
			GrowWidth = 1,
			GrowHeight = 1,
			FitHeight = false,
			Padding = "S",
			ChildGap = "S",
			AlignmentX = "stretch",
		},
	}(children)
end

-- the original broke descriptions into lines for its screen; here they wrap to the width
local function clean_description(description)
	local words = {}

	for _, line in ipairs(description:split("\n")) do
		line = line:trim()

		if line ~= "" then words[#words + 1] = line end
	end

	return table.concat(words, " ")
end

local function inventory(state)
	local selected_index = 1

	for i, item in ipairs(state.Items) do
		if item.Class == state.Selected then selected_index = i end
	end

	local first = math.max(math.min(selected_index - math.floor(VISIBLE_ROWS / 2), #state.Items - VISIBLE_ROWS + 1), 1)
	local rows = {}

	for i = first, math.min(#state.Items, first + VISIBLE_ROWS - 1) do
		local item = state.Items[i]
		local color = item.Class == state.Selected and "secondary" or "text"
		rows[#rows + 1] = ui.Row{Key = item.Class, layout = {GrowWidth = 1, FitHeight = true, ChildGap = "XS"}}{
			label(item.Class == state.Selected and ">" or " ", color),
			label(item.Name, color, true),
			label("x" .. item.Count, color),
		}
	end

	if not rows[1] then rows[1] = label("no bait", "text_disabled") end

	return {
		header("INVENTORY", #state.Items > VISIBLE_ROWS and (selected_index .. "/" .. #state.Items) or nil),
		body{
			ui.Row{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "S", AlignmentY = "center"}}{
				label("LV " .. state.Level, "secondary"),
				ui.ProgressBar{
					Value = state.Progress,
					Color = "positive",
					layout = {GrowWidth = 1, MinSize = Vec2(0, 6), MaxSize = Vec2(math.huge, 6)},
				},
				label("$" .. state.Money),
			},
			ui.Column{
				layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, AlignmentX = "stretch", ChildGap = "XXS"},
			}(rows),
			ui.Frame{Emphasis = 1, IgnoreMouseInput = true, layout = {GrowWidth = 1, FitHeight = true, Padding = "S"}}{
				ui.Text{
					Text = state.Description and clean_description(state.Description) or "?????",
					Color = "text_disabled",
					Wrap = true,
					IgnoreMouseInput = true,
					layout = {GrowWidth = 1},
				},
			},
		},
	}
end

-- a fish finder: what is around the hook seen from above, turned so up is where the angler faces; deeper is dimmer
local function draw_sonar(visual, rod)
	local size = visual.Owner.transform:GetSize()
	local w, h = size.x, size.y
	local active = theme.active
	active:DrawSurface(size, "ink")
	local hook = rod:GetHook()

	if not hook then return end

	local cx, cy = w / 2, h / 2
	local radius = math.min(w, h) / 2 - 4
	local scale = radius / SONAR_RANGE
	local ring = active:GetColor("primary")
	local fish = active:GetColor("lime")
	local bait = active:GetColor("secondary")
	render2d.SetTexture(nil)

	for i = 1, 3 do
		local r = i / 3 * radius
		render2d.SetColor(ring.r, ring.g, ring.b, 0.6)

		for s = 0, 47 do
			local angle = s / 48 * math.pi * 2
			render2d.DrawRect(math.floor(cx + math.cos(angle) * r), math.floor(cy + math.sin(angle) * r), 1, 1)
		end
	end

	local sweep = system.GetElapsedTime() * 2

	for i = 0, 8 do
		local angle = sweep - i * 0.05
		local r = radius * (i / 8)
		render2d.SetColor(fish.r, fish.g, fish.b, 0.8)
		render2d.DrawRect(math.floor(cx + math.cos(angle) * r), math.floor(cy + math.sin(angle) * r), 1, 1)
	end

	local origin = hook:GetPosition()
	local player = rod:GetPlayer()
	local forward = player and player.transform:GetRotation():GetForward()
	local fx, fz = 0, -1

	if forward and forward.x * forward.x + forward.z * forward.z > 0 then
		local length = math.sqrt(forward.x * forward.x + forward.z * forward.z)
		fx, fz = forward.x / length, forward.z / length
	end

	for _, component in ipairs(FishingItem.FindInRadius(origin, SONAR_RANGE)) do
		local offset = component:GetPosition() - origin
		local x = offset.x * -fz + offset.z * fx
		local y = -(offset.x * fx + offset.z * fz)
		local bright = math.clamp(1 - (component:GetWaterDepth() or 0) / 20, 0.3, 1)
		local color = component:GetKind() == "fish" and fish or bait
		local blip = component:GetKind() == "fish" and math.clamp(math.floor(component.Size * 2), 2, 6) or 2
		render2d.SetColor(color.r * bright, color.g * bright, color.b * bright, 1)
		render2d.DrawRect(math.floor(cx + x * scale - blip / 2), math.floor(cy + y * scale - blip / 2), blip, blip)
	end

	render2d.SetColor(1, 1, 1, 1)
	render2d.DrawRect(math.floor(cx) - 1, math.floor(cy) - 1, 3, 3)
end

local Sonar = react.Component(|props|-> do
	local draw = react.UseCallback(|visual|-> draw_sonar(visual, props.Rod), {props.Rod})
	return ui.Panel{
		Name = "sonar",
		transform = true,
		layout = {GrowWidth = 1, GrowHeight = 1},
		visual = {OnDraw = draw},
	}
end)

local function sonar(state, rod)
	local stress = state.Strength > 0 and state.Tension / state.Strength or 0
	return {
		header("SONAR", string.format("%.1fm", state.Length)),
		body{
			Sonar{Rod = rod},
			ui.Row{layout = {GrowWidth = 1, FitHeight = true, ChildGap = "S", AlignmentY = "center"}}{
				label("pull"),
				ui.ProgressBar{
					Value = math.min(stress, 1),
					Color = stress > 0.75 and "negative" or stress > 0.4 and "neutral" or "positive",
					layout = {GrowWidth = 1, MinSize = Vec2(0, 10), MaxSize = Vec2(math.huge, 10)},
				},
			},
			label(state.Depth and string.format("depth %.1fm", state.Depth) or "above water", "text_disabled"),
		},
	}
end

local function snapped()
	return {
		header("LINE SNAPPED"),
		body{
			ui.Icon{Icon = "error", IconColor = "negative", IgnoreMouseInput = true},
			ui.Text{
				Text = "PANIC: attempt to index string, a nil value. Restart the rod to continue.",
				Wrap = true,
				IgnoreMouseInput = true,
				layout = {GrowWidth = 1},
			},
		},
	}
end

rod_screen.View = react.Component(|props|-> do
	local state, set_state = react.UseState(||-> read(props.Rod))
	local elapsed = react.UseRef(0)
	react.UseEvent("Update", |dt|-> do
		elapsed.current = elapsed.current + dt

		if elapsed.current >= REFRESH then
			elapsed.current = 0
			set_state(read(props.Rod))
		end
	end)
	local children

	if state.Mode == "snapped" then
		children = snapped()
	elseif state.Mode == "inventory" then
		children = inventory(state)
	else
		children = sonar(state, props.Rod)
	end

	return ui.Frame{
		IgnoreMouseInput = true,
		layout = {
			Direction = "y",
			GrowWidth = 1,
			GrowHeight = 1,
			FitHeight = false,
			AlignmentX = "stretch",
			Padding = "XXS",
		},
	}(children)
end)

return rod_screen
