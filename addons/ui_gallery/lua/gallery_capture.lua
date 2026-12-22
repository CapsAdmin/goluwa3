-- pictures of the ui in every state it has, to compare a theme before and after a change:
--
-- luajit glw --2d --background --exit-on-error --no-audio lua "import('addons/ui_gallery/lua/gallery_capture.lua'){Out = 'tmp/ui/before/'}"
--
-- Out: folder the pngs go to, Theme: theme name, Filter: lua pattern on the scene names, Shard and Shards: take every
-- nth scene, to run several processes at once, Pvars: {name = value} for this run only. A scene is drawn
-- into a texture of its own size, so the size of the window does not matter, and the
-- clock advances a fixed step a frame, so two runs of the same code give the same pictures.
local Vec2 = import("goluwa/structs/vec2.lua")
local system = import("goluwa/system.lua")
local tasks = import("goluwa/tasks.lua")
local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local pvars = import("goluwa/cli/pvars.lua")
local objects = import("goluwa/objects/objects.lua")
local readiness = import("goluwa/readiness.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local driver = import("addons/mcp/lua/ui_driver.lua")
local FRAME_TIME = 1 / 60
local SETTLE_FRAMES = 40
local PAGE_WIDTH = 900
local SCENE = Vec2(1280, 720)
local OFFSCREEN = Vec2(-100, -100)
local scenes = {}

local function add(name, size, run)
	scenes[#scenes + 1] = {name = name, size = size, run = run}
end

local function mount(tree)
	local root = react.Mount(tree, Panel.World)
	react.Flush()
	return root
end

-- something other than black behind the ui, windows are seen over a game
local function draw_backdrop(w, h)
	render2d.SetTexture(nil)

	for i = 0, 15 do
		local t = i / 15
		render2d.SetColor(0.2 + t * 0.12, 0.27 + t * 0.06, 0.36 - t * 0.12, 1)
		render2d.DrawRect(0, h * i / 16, w, h / 16 + 1)
	end

	render2d.SetColor(0.5, 0.42, 0.3, 1)
	render2d.DrawRect(w * 0.62, h * 0.35, w * 0.16, h * 0.65)
	render2d.SetColor(0.12, 0.18, 0.14, 1)
	render2d.DrawRect(w * 0.12, h * 0.55, w * 0.2, h * 0.45)
end

local function draw_scene(size)
	return render2d.DrawToTexture(size.x, size.y, function()
		draw_backdrop(size.x, size.y)
		Panel.World.visual:DrawRecursive()
	end)
end

do
	local MAX_HEIGHT = 4000

	for _, file in ipairs(vfs.Find("lua/gallery/%.lua$")) do
		add("page_" .. file:gsub("%.lua$", ""), Vec2(PAGE_WIDTH, MAX_HEIGHT), function(scene)
			local frame
			mount(
				ui.Frame{
					Ref = |panel|-> do
						frame = panel or frame
					end,
					Size = Vec2(PAGE_WIDTH, MAX_HEIGHT),
					layout = {Direction = "y", AlignmentX = "stretch"},
				}{import("lua/gallery/" .. file).View{}}
			)
			scene.settle()
			local height = math.ceil(frame:GetChildren()[1].transform:GetHeight())
			frame.transform:SetSize(Vec2(PAGE_WIDTH, height))
			scene.resize(Vec2(PAGE_WIDTH, math.clamp(height, 64, MAX_HEIGHT)))
			scene.settle()
			scene.shoot()
		end)
	end
end

local function gallery(page, size, position)
	return import("addons/ui_gallery/lua/gallery_browser.lua"){SelectedPage = page, Size = size or SCENE, Position = position or Vec2(0, 0)}
end

add("gallery_window", SCENE, function(scene)
	gallery("buttons", Vec2(1160, 640), Vec2(60, 40))
	scene.settle()
	scene.shoot()
end)

local function text_window(title, position, size, children)
	return ui.Window{Key = title, Title = title, Position = position, Size = size, Pinnable = true}{children}
end

add("windows_overlapping", SCENE, function(scene)
	mount(
		react.Fragment{
			text_window(
				"INVENTORY",
				Vec2(60, 60),
				Vec2(520, 380),
				ui.Text{Text = "A window behind the others.", IgnoreMouseInput = true}
			),
			text_window(
				"SETTINGS",
				Vec2(360, 180),
				Vec2(460, 360),
				ui.Column{layout = {ChildGap = "S", GrowWidth = 1, AlignmentX = "stretch"}}{
					ui.Checkbox{Text = "Fullscreen", Value = true},
					ui.Checkbox{Text = "Vertical sync"},
					ui.Slider{Value = 0.6, Min = 0, Max = 1, layout = {GrowWidth = 1}},
					ui.ProgressBar{Value = 0.4, layout = {GrowWidth = 1}},
					ui.TextEdit{Text = "player one", layout = {GrowWidth = 1}},
					ui.Row{layout = {ChildGap = "S"}}{
						ui.Button{Text = "Apply"},
						ui.Button{Text = "Cancel", Mode = "outline"},
						ui.Button{Text = "Reset", ButtonColor = "negative"},
					},
				}
			),
			ui.Window{Key = "small", Title = "CONFIRM", Ornament = "dial", Position = Vec2(880, 100), Size = Vec2(300, 150), Minimizable = false, Maximizable = false}{
				ui.Text{Text = "Leave the party?", IgnoreMouseInput = true},
			},
			ui.Window{Key = "headerless", Headerless = true, Position = Vec2(900, 420), Size = Vec2(280, 160)}{
				ui.Text{Text = "A window without a header.", Wrap = true, IgnoreMouseInput = true, layout = {GrowWidth = 1}},
			},
		}
	)
	scene.settle()
	scene.shoot()
end)

-- windows over each other with the mouse, which is the light of the jrpg theme, in some places
add("window_depth", SCENE, function(scene)
	local children = {}

	for i = 1, 4 do
		children[i] = text_window(
			"LAYER " .. i,
			Vec2(90 + i * 130, 40 + i * 85),
			Vec2(460, 270),
			ui.Column{layout = {ChildGap = "S", GrowWidth = 1, AlignmentX = "stretch"}}{
				ui.Text{Text = "The last one is in front.", IgnoreMouseInput = true},
				ui.TextEdit{Text = "player " .. i, layout = {GrowWidth = 1}},
				ui.Row{layout = {ChildGap = "S"}}{ui.Button{Text = "Apply"}, ui.Button{Text = "Cancel", Mode = "outline"}},
			}
		)
	end

	mount(react.Fragment{children})

	for name, pos in pairs{left = Vec2(610, 520), right = Vec2(1120, 420), top = Vec2(420, 60)} do
		driver.MoveTo(pos)
		scene.settle()
		scene.shoot(name)
	end
end)

-- the window behind is brought to the front and then dragged
add("window_front", Vec2(760, 420), function(scene)
	mount(
		react.Fragment{
			text_window("BEHIND", Vec2(60, 40), Vec2(380, 240), ui.Text{Text = "Comes to the front."}),
			text_window("FRONT", Vec2(320, 140), Vec2(380, 240), ui.Text{Text = "Goes behind."}),
		}
	)
	driver.MoveTo(Vec2(20, 400))
	scene.settle()
	scene.shoot("before")
	local window

	for _, found in ipairs(driver.Find{type = "panel_window"}) do
		if found.Title == "BEHIND" then window = found end
	end

	window:BringToFront()
	scene.film(8, 5, "raise")
	scene.settle()

	for i = 1, 6 do
		window.transform:SetPosition(window.transform:GetPosition() + Vec2(18, 8))
		driver.WaitFrames(1)
	end

	scene.shoot("drag")
end)

add("window_opening", Vec2(420, 260), function(scene)
	scene.settle()
	mount(ui.Window{Title = "STATUS", Position = Vec2(20, 20), Size = Vec2(380, 220)}{ui.Text{Text = "Level 42"}})
	scene.film(8, 3)
end)

add("window_actions", Vec2(760, 460), function(scene)
	mount(text_window("STATUS", Vec2(80, 60), Vec2(380, 240), ui.Text{Text = "Level 42"}))
	scene.settle()
	local window = driver.FindOne{type = "panel_window"}
	window:Maximize()
	driver.WaitFrames(1)
	scene.film(4, 3, "maximize")
	scene.settle()
	window:Restore()
	driver.WaitFrames(1)
	scene.film(4, 3, "unmaximize")
	scene.settle()
	window:Minimize()
	scene.film(6, 2, "minimize")
	scene.settle()
	window:Restore()
	scene.film(4, 3, "restore")
	scene.settle()
	window:RequestClose()
	scene.film(7, 2, "close")
end)

add("desktop", SCENE, function(scene)
	desktop.Show(true)
	scene.settle()
	scene.shoot()
	desktop.Hide()
end)

for _, name in ipairs{"Perf", "Pipelines", "Pvars", "Load"} do
	add("program_" .. name:lower(), SCENE, function(scene)
		if not desktop.GetProgram(name) then return end

		desktop.Show(true)
		desktop.Open(name)
		scene.settle()
		scene.shoot()
		desktop.Close(name)
		desktop.Hide()
	end)
end

add("code_editor", SCENE, function(scene)
	local editor = import("goluwa/render2d/ui/widgets/code_editor.lua"){
		Parent = Panel.World,
		Code = "function OnUpdate(self, dt)\n\tself.time = self.time + dt\nend\n",
	}
	editor:SetStatus("line 2: unexpected symbol")
	scene.settle()
	scene.shoot()
end)

local function build_menu()
	return {
		MenuItem{Text = "New", Icon = "plus"},
		MenuItem{Text = "Open", Icon = "folder"},
		MenuItem{
			Text = "Recent",
			Icon = "folder",
			Items = function()
				return {MenuItem{Text = "cavern.scene"}, MenuItem{Text = "airship.scene", Selected = true}, MenuItem{Text = "castle.scene"}}
			end,
		},
		import("goluwa/render2d/ui/elements/menu_spacer.lua"){},
		MenuItem{Text = "Save as...", Disabled = true},
		MenuItem{Text = "Quit"},
	}
end

add("menu_open", Vec2(640, 360), function(scene)
	mount(ui.Window{Title = "MENUS", Position = Vec2(20, 20), Size = Vec2(600, 300)}{
		ui.MenuBar{Items = {{Text = "File", Items = build_menu}, {Text = "Edit", Items = build_menu}, {Text = "Off", Disabled = true}}},
	})
	scene.settle()
	driver.Click(driver.GetCenter(driver.FindOne{type = "panel_button", text = "File"}))
	scene.film(6, 2)
	driver.MoveTo(driver.GetCenter(driver.FindOne{type = "panel_context_menu_item", text = "Recent"}))
	scene.settle()
	scene.shoot("submenu")
end)

add("dropdown_open", Vec2(640, 420), function(scene)
	local options = {}

	for i = 1, 60 do
		options[i] = "option " .. i
	end

	mount(ui.Window{Title = "DROPDOWNS", Position = Vec2(20, 20), Size = Vec2(600, 380)}{
		ui.Column{layout = {ChildGap = "S"}}{
			ui.Dropdown{Options = {"Fire", "Ice", "Thunder", "Holy"}, Value = "Ice"},
			ui.Dropdown{Options = options, Value = "option 3", Searchable = true},
		},
	})
	scene.settle()

	for i, dropdown in ipairs(driver.Find{type = "panel_dropdown"}) do
		driver.Click(driver.GetCenter(dropdown))
		driver.MoveTo(driver.GetCenter(dropdown) + Vec2(0, 60))
		scene.settle()
		scene.shoot("list" .. i)
		Panel.CloseContextMenu()
		scene.settle()
	end
end)

add("tooltip", Vec2(480, 200), function(scene)
	mount(ui.Window{Title = "TOOLTIP", Position = Vec2(20, 20), Size = Vec2(440, 150)}{
		ui.Button{Text = "Potion", Tooltip = "Restores a small amount of health to one member of the party.", TooltipOptions = {Delay = 0}},
	})
	scene.settle()
	driver.MoveTo(driver.GetCenter(driver.FindOne{type = "panel_button", text = "Potion"}))
	scene.settle()
	scene.shoot()
end)

add("text_focus", Vec2(480, 260), function(scene)
	mount(ui.Window{Title = "TEXT", Position = Vec2(20, 20), Size = Vec2(440, 210)}{
		ui.Column{layout = {ChildGap = "S", GrowWidth = 1, AlignmentX = "stretch"}}{
			ui.TextEdit{Text = "focused and selected", layout = {GrowWidth = 1}},
			ui.TextEdit{Text = "not focused", layout = {GrowWidth = 1}},
			ui.TextEdit{Hint = "a hint", layout = {GrowWidth = 1}},
			ui.TextEdit{Text = "read only", Editable = false, layout = {GrowWidth = 1}},
		},
	})
	scene.settle()
	driver.Click(driver.GetCenter(driver.Find{type = "panel_text_edit"}[4]))
	driver.Key("ctrl+a")
	scene.settle()
	scene.shoot()
end)

add("button_press", Vec2(320, 90), function(scene)
	mount(ui.Frame{Position = Vec2(10, 10), Padding = "M", Size = Vec2(300, 70), layout = {ChildGap = "S", Direction = "x"}}{
		ui.Button{Text = "Attack"},
		ui.Button{Text = "Magic", Mode = "outline"},
	})
	scene.settle()
	driver.MoveTo(driver.GetCenter(driver.FindOne{type = "panel_button", text = "Attack"}))
	scene.film(6, 2, "hover")
	driver.Press("button_1")
	driver.WaitFrames(2)
	driver.Release("button_1")
	scene.film(8, 2, "release")
end)

add("checkbox_toggle", Vec2(200, 60), function(scene)
	mount(ui.Frame{Position = Vec2(5, 5), Padding = "M", Size = Vec2(190, 50)}{ui.Checkbox{Text = "Auto battle"}})
	scene.settle()
	driver.Click(driver.GetCenter(driver.FindOne{type = "panel_checkbox"}))
	scene.film(8, 2)
end)

-- values that change, a word in a number field, a click on a disabled button and one on a destructive one
add("value_changed", Vec2(420, 220), function(scene)
	local number = react.Element(import("goluwa/render2d/ui/widgets/properties/number.lua"))
	mount(ui.Window{Title = "EVENTS", Position = Vec2(20, 20), Size = Vec2(380, 180)}{
		ui.Column{layout = {ChildGap = "S", GrowWidth = 1, AlignmentX = "stretch"}}{
			ui.Slider{Value = 0.2, layout = {GrowWidth = 1}},
			number{Value = 12, layout = {GrowWidth = 1}},
			number{Value = 34, layout = {GrowWidth = 1}},
			ui.Row{layout = {ChildGap = "S"}}{
				ui.Button{Text = "Disabled", Disabled = true},
				ui.Button{Text = "Delete", ButtonColor = "negative"},
			},
		},
	})
	scene.settle()
	local fields = driver.Find{type = "panel_property_number"}
	driver.FindOne{type = "panel_slider"}:SetValue(0.8)
	fields[1]:SetValue(99)
	scene.film(5, 5, "changed")
	scene.settle()
	fields[2]:BeginEdit()
	fields[2]._text.text:SetText("potion")
	fields[2]:EndEdit(true)
	scene.film(5, 4, "rejected")
	scene.settle()
	driver.Click(driver.GetCenter(driver.FindOne{type = "panel_button", text = "Disabled"}))
	scene.film(3, 4, "disabled")
	scene.settle()
	driver.Click(driver.GetCenter(driver.FindOne{type = "panel_button", text = "Delete"}))
	scene.film(3, 4, "delete")
end)

add("idle_motion", Vec2(420, 220), function(scene)
	mount(ui.Window{Title = "IDLE", Position = Vec2(20, 20), Size = Vec2(380, 180)}{
		ui.ProgressBar{Value = 0.7, layout = {GrowWidth = 1}},
		ui.Button{Text = "Active", Active = true},
	})
	scene.settle()
	scene.film(8, 20)
end)

add("dock", Vec2(640, 200), function(scene)
	mount(
		react.Fragment{
			ui.Window{Key = "a", Title = "MAP", Position = Vec2(20, 20), Size = Vec2(200, 120)},
			ui.Window{Key = "b", Title = "QUESTS", Position = Vec2(240, 20), Size = Vec2(200, 120)},
		}
	)
	scene.settle()

	for _, window in ipairs(driver.Find{type = "panel_window"}) do
		window:Minimize()
	end

	scene.settle()
	scene.shoot()
end)

return function(options)
	local out = vfs.GetStorageDirectory("root") .. (options.Out or "tmp/ui/")
	local shards, shard = options.Shards or 1, options.Shard or 1
	fs.create_directory_recursive(out)
	system.SetFixedFrameTime(FRAME_TIME)
	-- every texture, font and icon a scene asks for is there before it is drawn
	driver.Attach()

	for key, value in pairs(options.Pvars or {}) do
		pvars.SetSession(key, value)
	end

	theme.LoadTheme(options.Theme or "jrpg")

	local function settle()
		local ready = false

		readiness.WhenReady(function()
			ready = true
		end, SETTLE_FRAMES)

		while not ready do
			driver.WaitFrames(1)
		end
	end

	local function run(scene)
		Panel.World.transform:SetSize(scene.size:Copy())
		driver.MoveTo(OFFSCREEN)

		local function save(texture, suffix)
			texture:SaveWithoutAlpha(out .. scene.name .. (suffix and "_" .. suffix or "") .. ".png")
		end

		scene.run{
			settle = settle,
			resize = function(size)
				scene.size = size
				Panel.World.transform:SetSize(size:Copy())
			end,
			shoot = function(suffix)
				save(draw_scene(scene.size), suffix)
			end,
			film = function(count, step, suffix)
				-- frames of an animation, one picture each
				for i = 1, count do
					save(draw_scene(scene.size), (suffix or "film") .. string.format("%02d", i))
					driver.WaitFrames(step)
				end
			end,
		}
		objects.SetFocusedObject(NULL)

		for _, child in ipairs(list.copy(Panel.World:GetChildren())) do
			if not desktop.IsBackdrop(child) then child:Remove() end
		end
	end

	tasks.CreateTask(
		function()
			local taken = 0

			for i, scene in ipairs(scenes) do
				if (i - 1) % shards == shard - 1 and scene.name:find(options.Filter or "") then
					run(scene)
					taken = taken + 1
				end
			end

			logf("[gallery] captured %i scenes to %s\n", taken, out)
			system.ShutDown(0)
		end,
		nil,
		true,
		function(_, err)
			logf("[gallery] capture failed: %s\n", err)
			system.ShutDown(1)
		end
	)
end
