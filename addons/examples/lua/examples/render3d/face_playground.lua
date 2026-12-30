-- a head to try flexes on: drag the skin and the face follows, with a slider for each flex, each feeling and for how wet the eyes are.
-- It also plays the recorded acting of the characters of half-life alyx with their voices, and one of them can be next to it who does the same.
-- The flexes show what is there of all that, and what is done to them goes on top of the feelings.
-- Drag: both sides. Shift: only that side. Control: only the flex that gets the closest. Right click: resets what moves that place.
-- With "Shape" it is the face itself that is dragged, by the sliders of its build. Control is only the one that gets the closest there too, and a right
-- click sets those that move that place back to what a face has without them. The wheel turns what is held, and an eyeball holds the eye with its lids.
-- An eyeball turns the gaze, next to the head it turns the camera and the wheel zooms
local event = import("goluwa/event.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local flex_drag = import("goluwa/render3d/animation/flex_drag.lua")
local View = import("goluwa/render3d/core/view.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Window = import("goluwa/render2d/ui/widgets/window.lua")
local Button = import("goluwa/render2d/ui/widgets/button.lua")
local Collapsible = import("goluwa/render2d/ui/widgets/collapsible.lua")
local Column = import("goluwa/render2d/ui/elements/column.lua")
local Row = import("goluwa/render2d/ui/elements/row.lua")
local Slider = import("goluwa/render2d/ui/elements/slider.lua")
local ScrollablePanel = import("goluwa/render2d/ui/elements/scrollable_panel.lua")
local Text = import("goluwa/render2d/ui/elements/text.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
import("lua/examples/render3d/photo_studio.lua")
import("lua/studio/face_lights.lua")
local studio = import("lua/studio/studio.lua")
local face = import("lua/body/face.lua")
local face_drag = import("lua/body/face_drag.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local expressions = import("lua/expressions.lua")
import("lua/components/expression.lua")
import("lua/components/face_performance.lua")
local steam = import("goluwa/steam/steam.lua")
local performances = import("lua/performances.lua")
local source2_flexes = import("lua/body/source2_flexes.lua")

if _G.face_playground then _G.face_playground.Remove() end

local playground = {}
_G.face_playground = playground
-- where the middle between the eyes is
local EYES = Vec3(0, 1.62, 0)
local MIDDLE = Vec3(0, 1.585, 0.02)
local FACES = {
	{
		"Woman",
		{Outfit = "t_shirt", Head = "own", Build = {body = "female", hair = "none"}},
	},
	{
		"Man",
		{Outfit = "t_shirt", Head = "own", Build = {body = "male", hair = "none"}},
	},
	{"Cloud", {Outfit = "cloud", Head = "own", Build = {}}},
	{"Aerith", {Outfit = "aerith", Head = "own", Build = {}}},
}
local LIGHTS = {"Front", "Above"}
-- those that move both sides the same way, which is not what pulling at one of them means. In the middle of the face it is
local SKIP_SIDES = {jawLeft = true, jawRight = true, mouthLeft = true, mouthRight = true}
local MIDDLE_WIDTH = 0.012
-- which flexes are next to each other in the list, the first that fits
local SECTIONS = {
	{"Brows", {"^brow"}},
	{"Eyes, cheeks and nose", {"^eye", "^cheek", "^nose"}},
	{"Mouth and jaw", {""}},
}
local NAMED, LINE = 4, 18
-- whose acting can be played, by their names in performances.lua
local ACTORS = {{"The G-Man", "gman"}, {"Eli", "eli"}, {"Olga", "olga"}, {"Larry", "larry"}}
local ALYX = 546560
-- who can be next to the face, by the names of their models, how far to the side, and from how far away the camera looks at one and at both
local RIVALS = {
	{"Nobody"},
	{"G-Man", "gman"},
	{"Eli", "eli"},
	{"Olga", "olga"},
	{"Larry", "larry"},
}
local APART, ALONE_DISTANCE, BOTH_DISTANCE = 0.27, 1.1, 1.75
-- how far the acting of the one next to it may be from that of the face, in seconds
local RIVAL_DRIFT = 0.04
local CAPTION_WIDTH, MESSAGE_TIME = 700, 6
local view = View.New{Priority = 100, FOV = 2 * math.atan(12 / 85)}:Activate()
local camera = {yaw = 0, pitch = 0, distance = ALONE_DISTANCE}
local sliders = {}
-- who the face looks at when it looks at the camera, and how long it takes to go over to another feeling
local viewer = Entity.New{Name = "face playground viewer", Parent = Entity.World, transform = {}}
local VIEWER_HEIGHT, BLEND = 1.6, 0.6
local is_watched = false
-- the shape of the face is dragged instead of its expression
local is_shape = false
-- how far the wheel turns what is held each time, and at most, in degrees
local TURN, MOST_TURN = 3, 60
local figure, window, hovered, drag, orbit, gaze = NULL, NULL, nil, nil, nil, nil
-- the one next to it, and what of performances.lua it was last told to play
local rival, rival_performance = NULL, nil
-- a text and until when it is there
local message

local function get_dressed()
	return figure:IsValid() and figure.dressed_body or nil
end

-- whether what is dragged is the shape of the face or its expression
function playground.SetShaping(shaping)
	is_shape = shaping
	hovered = nil
end

function playground.ResetShape()
	local dressed = get_dressed()

	if not (dressed and dressed.look) then return end

	local values = {}

	for _, info in ipairs(face_shapes.Sliders) do
		if not info.is_skin then
			values[info.key] = dressed.look.plain_build[info.key] or
				face_shapes.GetDefault(info.key, dressed.look.build.body)
		end
	end

	hovered = nil
	dressed:ChangeBuilds(values)
end

function playground.SetLight(name)
	studio.Apply("Face " .. name)
end

-- the face looks at the camera as somebody would, with looks away and blinks, or straight ahead
function playground.SetWatched(watched)
	is_watched = watched
	figure.eyes:SetAutoLook(watched)
	figure.eyes:SetAutoBlink(watched)
	figure.eyes:SetLookEntity(watched and viewer or nil)
end

function playground.SetFace(name)
	for _, entry in ipairs(FACES) do
		if entry[1] == name then
			if figure:IsValid() then figure:Remove() end

			hovered, drag, gaze = nil, nil, nil
			figure = Entity.New{
				Name = "face playground " .. name,
				Parent = Entity.World,
				-- a source model is 3/4 of its size
				transform = {Scale = Vec3(1, 1, 1) / 0.75, Position = Vec3(0, 0, 0)},
				model = {ModelPath = ""},
				animator = {},
				face_skin = {},
				flex = {},
				eyes = {AutoBlink = false, AutoLook = false},
				expression = {},
				face_performance = {},
				dressed_body = table.copy(entry[2]),
			}
			figure.transform:SetRotation(QuatDeg3(0, -90, 0))
			playground.figure = figure
			playground.SetWatched(is_watched)
		end
	end
end

local function mount_alyx()
	local game = steam.FindSourceGame(ALYX)

	if not game then
		message = {"half-life alyx is not installed", system.GetElapsedTime() + MESSAGE_TIME}
		return false
	end

	steam.MountSourceGame(game)
	message = nil
	return true
end

-- somebody of half-life alyx next to the face, by the name of the model, or nobody without one
function playground.SetRival(name)
	if name and not mount_alyx() then return false end

	local was = rival:IsValid()

	if was then rival:Remove() end

	rival, rival_performance = NULL, nil

	if name then
		rival = Entity.New{
			Name = "face playground " .. name,
			Parent = Entity.World,
			-- 3/4 of its size as well
			transform = {Scale = Vec3(1, 1, 1) / 0.75, Position = Vec3(APART, 0, 0)},
			model = {ModelPath = "models/characters/" .. name .. "/" .. name .. ".vmdl_c"},
			animator = {},
			flex = {},
			eyes = {AutoBlink = false, AutoLook = false},
			face_performance = {Muted = true},
		}
		rival.transform:SetRotation(QuatDeg3(0, 180, 0))
		-- its idle animation walks away and has a face of its own
		rival.animator:SetRest(true)
	end

	playground.rival = rival

	if was ~= (name ~= nil) then
		camera.distance = name and BOTH_DISTANCE or ALONE_DISTANCE
	end

	return true
end

do
	local function set_layer(rig, name, order, values)
		local out = source2_flexes.Translate(values)

		-- not everybody has all of them
		for key in pairs(out) do
			if not rig:HasFlex(key) then out[key] = nil end
		end

		rival.flex:GetLayer(name, {Order = order}):SetValues(out)
	end

	-- it does what the face does, with its own flexes
	function playground.UpdateRival()
		local from = figure:IsValid() and figure.animator:GetRig()
		local rig = rival:IsValid() and rival.animator:GetRig()

		if not from or not rig or not rival.flex.rig then return end

		local player, other = figure.face_performance, rival.face_performance
		local performance = player:GetPerformance()

		if performance ~= rival_performance then
			rival_performance = performance

			if performance then other:Play(performance) else other:Stop() end
		end

		other:SetPaused(player:GetPaused())

		if
			other:GetDuration() > 0 and
			math.abs(other:GetTime() - player:GetTime()) > RIVAL_DRIFT
		then
			other:Seek(player:GetTime())
		end

		local is_acting = player:GetAmount() > 0
		local by_hand, below = {}, {}

		for _, name in ipairs(from:GetFlexNames()) do
			by_hand[name] = figure.flex:GetFlexByName(name)
			below[name] = figure.flex:GetLayeredFlex(name)
		end

		-- what is done by hand goes on top of the acting, which is a layer in between
		set_layer(rig, "by hand", 10, by_hand)

		-- the acting is in there too, and it has that of its own
		if is_acting then return end

		set_layer(rig, "feelings", 0, below)
		local angles = figure.eyes.angles[1]

		if angles then
			rival.eyes:SetLookYaw(math.deg(angles[1]))
			rival.eyes:SetLookPitch(math.deg(angles[2]))
		end

		rival.eyes:SetBlink(figure.eyes.applied_blink or 0)
	end
end

-- one of performances.lua
function playground.Play(performance)
	if not figure:IsValid() or not mount_alyx() then return false end

	figure.eyes:SetLookEntity(nil)
	figure.face_performance:Play(performance)
	return true
end

function playground.Stop()
	if figure:IsValid() then figure.face_performance:Stop() end

	playground.SetWatched(is_watched)
end

function playground.Reset()
	if not figure:IsValid() then return end

	playground.Stop()
	figure.flex:ClearFlexes()
	figure.expression:Clear(0)

	for _, name in ipairs{"WetEyes", "TearFilm", "Redness", "WetLids", "Blink", "LookYaw", "LookPitch"} do
		figure.eyes["Set" .. name](figure.eyes, 0)
	end
end

-- sets a flex by hand so that this much is there. What takes away from the acting would stay after it was put there and hide what the
-- recorded face does from then on, so that only adds to it
function playground.SetFlex(name, value)
	if
		figure.face_performance:GetAmount() > 0 and
		figure.flex.rig and
		figure.flex:GetFlexRange(name) == 0
	then
		value = math.max(value, figure.flex:GetLayeredFlex(name))
	end

	figure.flex:SetShownFlex(name, value)
end

local function get_rig()
	return figure:IsValid() and figure.animator:GetRig() or nil
end

-- mouthUpperUp is mouth upper up
local function get_label(name)
	return (name:gsub("%u", function(letter)
		return " " .. letter:lower()
	end))
end

-- the panel
do
	local function add_slider(min, max, get, set)
		local slider = Slider{
			Min = min,
			Max = max,
			Value = get(),
			OnChange = set,
			layout = {GrowWidth = 1, MinSize = Vec2(70, 16)},
		}
		sliders[#sliders + 1] = {slider = slider, get = get}
		return slider
	end

	local function add_label(text, width)
		return Text{
			Text = text,
			IgnoreMouseInput = true,
			layout = {MinSize = Vec2(width or 130, 0), MaxSize = Vec2(width or 130, 0)},
		}
	end

	local function add_row(children)
		return Row{layout = {GrowWidth = 1, ChildGap = "S", AlignmentY = "center"}}(children)
	end

	local function add_eye_slider(label, name, min, max)
		return add_row{
			add_label(label),
			add_slider(
				min,
				max,
				function()
					return figure:IsValid() and figure.eyes["Get" .. name](figure.eyes) or 0
				end,
				function(value)
					if figure:IsValid() then figure.eyes["Set" .. name](figure.eyes, value) end
				end
			),
		}
	end

	local flex = face.GetFlex()
	local ranges = {}

	for i, name in ipairs(flex.ControllerNames) do
		ranges[name] = {flex.ControllerMin[i], flex.ControllerMax[i]}
	end

	local function add_flex_slider(name)
		return add_slider(
			ranges[name][1],
			ranges[name][2],
			function()
				return figure:IsValid() and figure.flex:GetShownFlex(name) or 0
			end,
			function(value)
				if figure:IsValid() then playground.SetFlex(name, value) end
			end
		)
	end

	local function get_section(name)
		for i, section in ipairs(SECTIONS) do
			for _, pattern in ipairs(section[2]) do
				if name:find(pattern) then return i end
			end
		end
	end

	local rows = {}

	for i in ipairs(SECTIONS) do
		rows[i] = {}
	end

	for _, name in ipairs(flex.ControllerNames) do
		local both, is_left = flex_drag.GetSide(name)

		-- both sides are in one row, the right one of the face first as that is where it is
		if not is_left then
			local row = {add_label(get_label(both or name)), add_flex_slider(name)}

			if both then row[3] = add_flex_slider(both .. "Left") end

			table.insert(rows[get_section(both or name)], add_row(row))
		end
	end

	local function add_buttons(names, callback)
		local out = {}

		for i, name in ipairs(names) do
			out[i] = Button{
				Text = name,
				Mode = "outline",
				layout = {GrowWidth = 1},
				OnClick = function()
					callback(name)
				end,
			}
		end

		return add_row(out)
	end

	local function add_section(title, children, is_collapsed)
		return Collapsible{Title = title, HeaderMode = "text", Collapsed = is_collapsed}{
			Column{
				layout = {ChildGap = "XS", Padding = "S", GrowWidth = 1, AlignmentX = "stretch"},
			}(children),
		}
	end

	local names = {}

	for i, entry in ipairs(FACES) do
		names[i] = entry[1]
	end

	local feelings = {}

	-- a click goes over to only that one, the sliders mix them
	for i, name in ipairs(expressions.Names) do
		feelings[i] = add_row{
			Button{
				Text = name,
				Mode = "outline",
				layout = {MinSize = Vec2(130, 0), MaxSize = Vec2(130, 0)},
				OnClick = function()
					if figure:IsValid() then figure.expression:Show(name, 1, BLEND) end
				end,
			},
			add_slider(
				0,
				1,
				function()
					return figure:IsValid() and figure.expression:GetAmount(name) or 0
				end,
				function(value)
					if figure:IsValid() then figure.expression:SetAmount(name, value, 0) end
				end
			),
		}
	end

	local scenes = {
		add_buttons({"Stop", "Pause"}, function(name)
			if name == "Stop" then
				playground.Stop()
			elseif figure:IsValid() then
				figure.face_performance:SetPaused(not figure.face_performance:GetPaused())
			end
		end),
		add_slider(
			0,
			1,
			function()
				local player = figure:IsValid() and figure.face_performance
				return player and player:IsPlaying() and player:GetTime() / player:GetDuration() or 0
			end,
			function(value)
				if figure:IsValid() then
					figure.face_performance:Seek(value * figure.face_performance:GetDuration())
				end
			end
		),
	}

	for _, actor in ipairs(ACTORS) do
		local buttons = {}

		for i, performance in ipairs(performances[actor[2]]) do
			buttons[i] = add_buttons({performance.Title}, function()
				playground.Play(performance)
			end)
		end

		scenes[#scenes + 1] = add_section(actor[1], buttons, actor ~= ACTORS[1])
	end

	local rivals, rival_models = {}, {}

	for i, entry in ipairs(RIVALS) do
		rivals[i], rival_models[entry[1]] = entry[1], entry[2]
	end

	local children = {
		add_buttons(names, playground.SetFace),
		add_section(
			"Next to it, from Half-Life: Alyx",
			{
				add_buttons(rivals, function(name)
					playground.SetRival(rival_models[name])
				end),
			}
		),
		add_buttons({"Front", "Above"}, playground.SetLight),
		add_section(
			"What dragging changes",
			{
				add_buttons({"Expression", "Shape", "Reset shape"}, function(name)
					if name == "Reset shape" then
						playground.ResetShape()
					else
						playground.SetShaping(name == "Shape")
					end
				end),
			}
		),
		add_buttons({"Look at me", "Look ahead", "Reset"}, function(name)
			if name == "Reset" then
				playground.Reset()
			elseif figure:IsValid() then
				playground.SetWatched(name == "Look at me")
			end
		end),
		add_section("Acting of Half-Life: Alyx", scenes),
		add_section("Feelings", feelings),
		add_section(
			"Wet eyes and gaze",
			{
				add_eye_slider("wet eyes", "WetEyes", 0, 1),
				add_eye_slider("tear film", "TearFilm", -1, 1),
				add_eye_slider("redness", "Redness", -1, 1),
				add_eye_slider("wet lids", "WetLids", -1, 1),
				add_eye_slider("blink", "Blink", 0, 1),
				add_eye_slider("look sideways", "LookYaw", -35, 35),
				add_eye_slider("look up", "LookPitch", -25, 25),
			}
		),
	}

	for i, section in ipairs(SECTIONS) do
		children[#children + 1] = add_section(section[1], rows[i])
	end

	children[#children + 1] = Text{
		Text = "click a feeling to go over to it, or mix them\ndrag the skin or an eye, shift: one side, control: one flex or slider\nright click: reset there, wheel: zoom, or turn the shape that is held",
		Color = "text_disabled",
		IgnoreMouseInput = true,
	}
	window = Panel.World:Ensure(
		Window{
			Key = "FacePlaygroundWindow",
			Title = "FACE PLAYGROUND",
			RequestMouse = true,
			Minimizable = false,
			Maximizable = false,
			Size = Vec2(400, 760),
			Position = Vec2(16, 16),
			OnClose = function()
				playground.Remove()
			end,
		}{
			ScrollablePanel{
				ScrollX = false,
				ScrollY = true,
				layout = {GrowWidth = 1, GrowHeight = 1},
			}{
				Column{layout = {ChildGap = "S", Padding = "S", GrowWidth = 1, AlignmentX = "stretch"}}(children),
			},
		}
	)
	playground.window = window
end

local function get_ray(position)
	local width, height = render2d.GetSize()
	local cam = render3d.GetMainCamera()
	return cam:GetPosition(), cam:ScreenToWorldDirection(position, width, height)
end

local function is_figure(entity)
	while entity:IsValid() do
		if entity == figure then return true end

		entity = entity:GetParent()
	end

	return false
end

-- what is below the mouse: the place on the skin or an eye
local function pick(position)
	if not get_rig() then return end

	local origin, direction = get_ray(position)
	local hit = raycast.CastClosest(origin, direction, 10, is_figure)

	if not hit then return end

	local material = hit.primitive.material

	if material and material.eye_config then return hit, nil, true end

	if is_shape then return hit, face_drag.FromHit(get_dressed(), hit), false end

	return hit, flex_drag.FromHit(hit), false
end

playground.Pick = pick

local function get_skip(hit, is_split)
	if is_split or math.abs(hit.position.x - EYES.x) < MIDDLE_WIDTH then return end

	return SKIP_SIDES
end

function playground.Press(position, config)
	local hit, place, is_eye = pick(position)

	if is_eye and is_shape then
		place = face_drag.FromEye(get_dressed(), hit, (get_ray(position)))
	end

	if place and is_shape then
		config = config or {Single = input.IsKeyDown("left_control")}
		drag = {shape = place, rig = place.rig, is_single = config.Single, turned = 0}
		get_dressed():SetHeld(true)
	elseif place then
		config = config or
			{
				Split = input.IsKeyDown("left_shift"),
				Single = input.IsKeyDown("left_control"),
			}
		config.Skip = get_skip(hit, config.Split)
		-- the flexes start where they are, and the mouse stays where it took hold
		drag = {
			place = place,
			pull = flex_drag.New(place, config),
			rig = place.rig,
		}
	elseif is_eye then
		gaze = {position, figure.eyes:GetLookYaw(), figure.eyes:GetLookPitch()}
	else
		orbit = {position, camera.yaw, camera.pitch}
	end

	if drag then
		drag.normal = render3d.GetMainCamera():GetRotation():GetForward()
		drag.depth = (hit.position - render3d.GetMainCamera():GetPosition()):Dot(drag.normal)
		drag.at = hit.position

		if drag.shape and drag.shape.is_eye then
			-- it is held in the middle, wherever it was taken
			local x, y, z = figure.transform:GetWorldMatrix():TransformVectorUnpacked(drag.shape:Get())
			drag.at = Vec3(x, y, z)
			drag.grip = drag.at - hit.position
		end
	end
end

-- turns what is held by some degrees, clockwise as it is seen
function playground.Turn(degrees)
	if not (drag and drag.shape) then return end

	local turned = math.clamp(drag.turned + degrees, -MOST_TURN, MOST_TURN)

	if drag.shape:Turn(math.rad(turned), render3d.GetMainCamera():GetPosition()) then
		drag.turned = turned
	end
end

function playground.Move(position)
	if drag then
		local rig = get_rig()

		-- the model was made again
		if rig ~= drag.rig then
			playground.Release()
			return
		end

		local origin, direction = get_ray(position)
		local target = origin + direction * (drag.depth / direction:Dot(drag.normal))

		if drag.grip then target = target + drag.grip end

		local inverse = figure.transform:GetWorldMatrixInverse()
		local to = Vec3(inverse:TransformVectorUnpacked(target.x, target.y, target.z))
		local from = Vec3(inverse:TransformVectorUnpacked(origin.x, origin.y, origin.z))
		local along = (to - from):GetNormalized()
		drag.target = target

		if drag.shape then
			local x, y, z = drag.shape:Pull(to.x, to.y, to.z, along.x, along.y, along.z, drag.is_single)

			if x then
				local world = figure.transform:GetWorldMatrix()
				drag.at = Vec3(world:TransformVectorUnpacked(x, y, z))
				drag.ring = {}

				for i, pair in ipairs(drag.shape:GetRing(x, y, z, along.x, along.y, along.z)) do
					drag.ring[i] = {world:TransformVector(pair[1]), world:TransformVector(pair[2])}
				end
			end

			return
		end

		local values, x, y, z = drag.pull:Pull(to.x, to.y, to.z, along.x, along.y, along.z)

		for name, value in pairs(values) do
			if math.abs(value - figure.flex:GetShownFlex(name)) > 1e-4 then
				playground.SetFlex(name, math.abs(value) < 1e-3 and 0 or value)
			end
		end

		drag.at = Vec3(figure.transform:GetWorldMatrix():TransformVectorUnpacked(x, y, z))
	elseif gaze then
		-- as far as the front of the ball would go
		local _, height = render2d.GetSize()
		local per_pixel = 2 * math.tan(view:GetFOV() / 2) * camera.distance / height
		local moved = (position - gaze[1]) * math.deg(per_pixel / 0.016)
		figure.eyes:SetLookYaw(math.clamp(gaze[2] + moved.x, -35, 35))
		figure.eyes:SetLookPitch(math.clamp(gaze[3] - moved.y, -25, 25))
	elseif orbit then
		local moved = position - orbit[1]
		camera.yaw = orbit[2] - moved.x * 0.3
		camera.pitch = math.clamp(orbit[3] + moved.y * 0.3, -60, 60)
	end
end

function playground.Release()
	if drag and drag.shape and get_dressed() then get_dressed():SetHeld(false) end

	drag, gaze, orbit, hovered = nil, nil, nil, nil
end

function playground.ResetAt(position)
	local hit, place, is_eye = pick(position)

	if is_eye and is_shape then
		playground.resetting = face_drag.FromEye(get_dressed(), hit, (get_ray(position)))
	elseif is_eye then
		figure.eyes:SetLookYaw(0)
		figure.eyes:SetLookPitch(0)
	elseif place and is_shape then
		-- it takes a moment until it is known which ones they are
		playground.resetting = place
	elseif place then
		for _, group in ipairs(place:GetGroups(input.IsKeyDown("left_shift"))) do
			for _, name in ipairs(group.controllers) do
				figure.flex:SetFlexByName(name, 0)
			end
		end
	end

	hovered = nil
end

local function is_over_panel()
	local below = MouseInput.GetHoveredObject()
	return below and below:IsValid() and not desktop.IsBackdrop(below)
end

event.AddListener("MouseInput", "face_playground", function(button, press)
	local position = system.GetWindow():GetMousePosition()

	if not press then
		if button == "button_1" and (drag or gaze or orbit) then
			playground.Release()
			return true
		end

		return
	end

	if is_over_panel() then return end

	if button == "button_1" then
		playground.Press(position)
	elseif button == "button_2" then
		playground.ResetAt(position)
	elseif drag and drag.shape and (button == "mwheel_up" or button == "mwheel_down") then
		playground.Turn(button == "mwheel_up" and TURN or -TURN)
	elseif button == "mwheel_up" or button == "mwheel_down" then
		camera.distance = math.clamp(camera.distance * (button == "mwheel_up" and 0.88 or 1 / 0.88), 0.35, 4)
	else
		return
	end

	return true
end)

local function forget_hovered()
	if hovered and hovered.shape then hovered.shape:Cancel() end

	hovered = nil
end

function playground.Hover(position)
	local hit, place, is_eye = pick(position)

	if not hit or not (place or is_eye) then
		forget_hovered()
		return
	end

	local corner = hit.corners and hit.corners[1]

	-- the same triangle does the same
	if hovered and hovered.corner == corner and hovered.poly == hit.poly then
		hovered.at = hit.position

		if is_shape and place then place:Cancel() end

		return
	end

	forget_hovered()
	hovered = {
		at = hit.position,
		corner = corner,
		poly = hit.poly,
		is_eye = is_eye,
		shape = is_shape and place or nil,
		groups = place and not is_shape and place:GetGroups(false, get_skip(hit)) or {},
	}
end

-- keeps the middle between the eyes of an entity where it should be
local function hold_eyes(entity, goal)
	local rig = entity:IsValid() and entity.animator:GetRig()

	-- acting turns the head, which the camera does not follow
	if not rig or not rig.skeleton.Eyes or entity.face_performance:GetAmount() > 0 then
		return
	end

	local at = Vec3()

	for _, eye in ipairs(rig.skeleton.Eyes) do
		local o = rig.bone_indices[eye.name] * 12
		at = at + Vec3(rig.world[o + 3], rig.world[o + 7], rig.world[o + 11]) / #rig.skeleton.Eyes
	end

	local off = goal - entity.transform:GetWorldMatrix():TransformVector(at)

	if off:GetLength() > 0.0005 then
		entity.transform:SetPosition(entity.transform:GetPosition() + off)
	end
end

event.AddListener("Update", "face_playground", function()
	hold_eyes(figure, EYES)
	hold_eyes(rival, EYES + Vec3(APART, 0, 0))
	playground.UpdateRival()
	local resetting = playground.resetting

	if resetting and resetting.sliders then
		playground.resetting = nil

		if resetting:IsValid() then
			local look, values = resetting.dressed.look, {}

			for _, slider in ipairs(resetting.sliders) do
				values[slider.key] = look.plain_build[slider.key] or
					face_shapes.GetDefault(slider.key, look.build.body)
			end

			resetting.dressed:ChangeBuilds(values)
		end
	end

	-- so that it is there when the first place is dragged
	if is_shape and get_dressed() and get_rig() then
		get_dressed():PrepareLiveFace()
	end

	local middle = rival:IsValid() and MIDDLE + Vec3(APART / 2, 0, 0) or MIDDLE
	local yaw, pitch = math.rad(camera.yaw), math.rad(camera.pitch)
	local away = Vec3(math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch))
	view:SetPosition(middle + away * camera.distance)
	view:SetRotation(Quat():SetLookDirection(away * -1))
	viewer.transform:SetPosition(middle + away * camera.distance - Vec3(0, VIEWER_HEIGHT, 0))

	for _, entry in ipairs(sliders) do
		local value = entry.get()

		if entry.slider:IsValid() and entry.slider.Value ~= value then
			entry.slider:SetValue(value)
		end
	end

	if playground.held then return end

	local position = system.GetWindow():GetMousePosition()

	if drag or gaze or orbit then
		playground.Move(position)
	elseif is_over_panel() then
		hovered = nil
	elseif not hovered or hovered.mouse ~= position then
		-- it takes a while, and nothing changes as long as the mouse is still
		playground.Hover(position)

		if hovered then hovered.mouse = position end
	end
end)

local function to_screen(position)
	local width, height = render2d.GetSize()
	return render3d.GetMainCamera():WorldPositionToScreenUnjittered(position, width, height, true)
end

local function draw_line(a, b, width, r, g, b_, alpha)
	render2d.SetTexture(nil)
	render2d.SetColor(0, 0, 0, alpha * 0.5)
	render2d.DrawLine(a.x, a.y, b.x, b.y, width + 2)
	render2d.SetColor(r, g, b_, alpha)
	render2d.DrawLine(a.x, a.y, b.x, b.y, width)
end

local function draw_text(text, x, y, bright)
	local font = theme.active:GetFont("body", "M")
	render2d.SetColor(0, 0, 0, 0.8)
	font:DrawText(text, x + 1, y + 1)
	render2d.SetColor(1, 1, 1, bright and 1 or 0.75)
	font:DrawText(text, x, y)
end

local function draw_caption()
	local text = figure:IsValid() and figure.face_performance:GetText()

	if message then
		if system.GetElapsedTime() < message[2] then
			text = message[1]
		else
			message = nil
		end
	end

	if not text then return end

	local font = theme.active:GetFont("body", "M")
	local width, height = render2d.GetSize()
	text = font:WrapString(text, CAPTION_WIDTH)
	local size = Vec2(font:GetTextSize(text))
	draw_text(text, (width - size.x) / 2, height * 0.9 - size.y, true)
end

event.AddListener("Draw2D", "face_playground", function()
	draw_caption()

	if drag then
		local at = to_screen(drag.at)

		-- how far it is from where it is pulled
		if drag.target then
			draw_line(at, to_screen(drag.target), 1, 1, 0.6, 0.2, 0.9)
		end

		draw_line(at - Vec2(5, 0), at + Vec2(5, 0), 2, 1, 1, 1, 1)
		draw_line(at - Vec2(0, 5), at + Vec2(0, 5), 2, 1, 1, 1, 1)
		local y = at.y + 14
		local used = {}

		-- those around it, and where they would be if it was turned as it should be
		for _, pair in ipairs(drag.ring or {}) do
			local a = to_screen(pair[1])
			draw_line(a, to_screen(pair[2]), 1, 1, 0.6, 0.2, 0.9)
			draw_line(a - Vec2(1, 0), a + Vec2(1, 0), 2, 0.4, 0.8, 1, 0.8)
		end

		if drag.shape and drag.turned ~= 0 then
			used[1] = {("turn %d degrees"):format(drag.turned)}
		end

		for _, slider in ipairs(drag.shape and drag.shape.sliders or {}) do
			local change = (slider.now or slider.value) - slider.value

			if math.abs(change) > 0.01 and #used < NAMED * 2 then
				used[#used + 1] = {slider.key:gsub("_", " ") .. (" %+.2f"):format(change)}
			end
		end

		for _, group in ipairs(drag.pull and drag.pull.groups or {}) do
			local value = figure.flex:GetShownFlex(group.controllers[1])

			if math.abs(value) > 0.01 and #used < NAMED * 2 then
				used[#used + 1] = {get_label(group.name) .. (" %.2f"):format(value), math.abs(value)}
			end
		end

		for _, entry in ipairs(used) do
			draw_text(entry[1], at.x + 16, y, true)
			y = y + LINE
		end
	elseif hovered then
		local at = to_screen(hovered.at)
		draw_line(at - Vec2(3, 0), at + Vec2(3, 0), 2, 1, 1, 1, 1)
		draw_line(at - Vec2(0, 3), at + Vec2(0, 3), 2, 1, 1, 1, 1)

		if hovered.is_eye then
			draw_text(is_shape and "eye" or "gaze", at.x + 16, at.y + 14, true)
			return
		end

		local world = figure.transform:GetWorldMatrix()
		local ox, oy, oz = world:TransformVectorUnpacked(0, 0, 0)

		if hovered.shape and not hovered.shape.sliders then
			draw_text("...", at.x + 16, at.y + 14)
			return
		end

		local groups = hovered.shape and hovered.shape.sliders or hovered.groups

		for i = 1, math.min(NAMED, #groups) do
			local group = groups[i]
			local way = group.way
			local x, y, z = world:TransformVectorUnpacked(way[1] / 1000, way[2] / 1000, way[3] / 1000)
			-- which way it goes there
			draw_line(
				at,
				to_screen(hovered.at + Vec3(x - ox, y - oy, z - oz)),
				1,
				0.4,
				0.8,
				1,
				i == 1 and 1 or 0.6
			)
			draw_text(
				(
						group.key and
						group.key:gsub("_", " ") or
						get_label(group.name)
					) .. (
						" %.1f mm"
					):format(group.far / 0.75),
				at.x + 16,
				at.y + 14 + (i - 1) * LINE,
				i == 1
			)
		end
	end
end)

function playground.SetCamera(yaw, pitch, distance)
	camera.yaw, camera.pitch, camera.distance = yaw, pitch, distance
end

function playground.ToScreen(position)
	return to_screen(position)
end

function playground.Remove()
	event.RemoveListener("MouseInput", "face_playground")
	event.RemoveListener("Update", "face_playground")
	event.RemoveListener("Draw2D", "face_playground")

	if window:IsValid() then window:Remove() end

	if figure:IsValid() then figure:Remove() end

	if rival:IsValid() then rival:Remove() end

	viewer:Remove()
	view:Remove()
	_G.face_playground = nil
end

playground.GetDrag = function()
	return drag
end
playground.SetLight(LIGHTS[1])
playground.SetFace(FACES[1][1])
