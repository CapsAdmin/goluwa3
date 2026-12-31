local Vec3 = import("goluwa/structs/vec3.lua")
local keyframes = import("lua/keyframes.lua")
local animations = import("lua/animations.lua")
local actors = import("lua/actors.lua")
local faces = import("lua/faces.lua")
local camera_shots = import("lua/camera_shots.lua")
local movesets = {}
movesets.Registered = {}
movesets.ByAction = {}
movesets.Source = {}
movesets.Paths = {}
local TARGET_CONE = 0.35
local TARGET_CLOSE = 1.2
local VIRTUAL_APPROACH = 1.5
local MIN_GAP = 0.45
movesets.MinGap = MIN_GAP
local SWING_LEAD = 0.14
local SWING_TRAIL = 0.06

local function first_distance(rows)
	for _, row in ipairs(rows) do
		if row[4] > 0 then return row[3] end
	end
end

local SET_KEYS = {
	ComboWindow = true,
	Hold = true,
	Combo = true,
	Heavy = true,
	Air = true,
	Dash = true,
	Crouch = true,
	CrouchHeavy = true,
	AirHeavy = true,
	Plunge = true,
	Vault = true,
	Evade = true,
	Special = true,
	Guard = true,
	Poses = true,
	Gestures = true,
	Moves = true,
}
local SLOTS = {
	"Heavy",
	"Air",
	"Dash",
	"Crouch",
	"CrouchHeavy",
	"AirHeavy",
	"Plunge",
	"Vault",
	"Evade",
	"Special",
}
movesets.Slots = SLOTS
local MOVE_KEYS = {
	-- what it is called where the player reads it
	Title = true,
	Duration = true,
	Stamina = true,
	Reach = true,
	Approach = true,
	Retreat = true,
	Cancel = true,
	Branch = true,
	Next = true,
	Face = true,
	FaceOut = true,
	Clips = true,
	Overlays = true,
	Sound = true,
	Speed = true,
	Crash = true,
	PoseWeapon = true,
	Group = true,
	Legs = true,
	CarryBones = true,
	GripHands = true,
	Hover = true,
	Relative = true,
	Dodge = true,
	Land = true,
	-- the phase it stays at for as long as its button is held
	Channel = true,
	Keys = true,
	Events = true,
	Shots = true,
	Effects = true,
	Faces = true,
	Locks = true,
	-- phase ranges in which the attacker goes through its victim instead of around it
	Through = true,
	-- frozen see-through copies of the attacker
	Ghosts = true,
	Follow = true,
	Rewind = true,
	Free = true,
	-- seconds that it takes to go over into another move that blends, instead of being cut off
	Blend = true,
}
local HOLDS = {light = true, heavy = true}
local GRIP_HANDS = {right = true, left = true}
local GUARD_ENTER = 0.08
local GUARD_EXIT = 0.15
local EVENT_TYPES = {
	hit = {
		keys = {
			Cut = 3,
			Damage = "number",
			Range = "number",
			Swing = 2,
			Knock = 3,
			Hang = "number",
		},
		required = {"Cut"},
	},
	strike = {
		keys = {Damage = "number", Range = "number", Force = "number", Until = "number"},
		required = {"Damage", "Range"},
	},
	cast = {
		keys = {Element = "string", Damage = "number"},
		required = {"Element", "Damage"},
	},
	-- Spell is cast from From (right, up and forward from the eye in the frame of the aim) at what is aimed at, or at
	-- the caster with a Target of self
	spell = {
		keys = {
			Spell = "string",
			Target = "string",
			Damage = "number",
			From = 3,
			Bow = 2,
			Swing = 2,
		},
		required = {"Spell"},
	},
	latch = {keys = {Range = "number"}, required = {"Range"}},
	release = {
		keys = {Damage = "number", Inherit = "number", Throw = 3},
		required = {"Damage", "Inherit", "Throw"},
	},
}
movesets.EventTypes = EVENT_TYPES
local EFFECT_FIELDS = {At = "string", Size = "number", Time = "number", Cut = "table"}
-- of a see-through ghost: how much of its time it fades for, at the end, by which ease, its color and how far it goes
-- meanwhile (forward, right, up)
-- each copy is drawn on its own
movesets.MAX_GHOST_COPIES = 12
movesets.MIN_GHOST_SPACING = 0.05
local GHOST_FIELDS = {
	Fade = "number",
	Ease = "string",
	Color = "table",
	Brightness = "number",
	Blur = "number",
	Count = "number",
	Spacing = "number",
	Falloff = "number",
	Drift = "table",
}
local GHOST_COUNTS = {Color = {3, 4}, Drift = {3, 3}}
local KEY_FIELDS = {ease = true, hold = true, Block = true, Edge = true, Time = true}
local OVERLAY_FIELDS = {In = true, Out = true, Speed = true, FadeIn = true, FadeOut = true}
local LINK_EDGES = {arrive = true, depart = true}
local CLIP_FIELDS = {In = true, Out = true, Speed = true, Blend = true}
local CLIP_ID = "Id"
local TRACKS = {}
local OVERLAY_TRACKS = {}

for _, track in ipairs(keyframes.Tracks) do
	TRACKS[track.Name] = track

	if track.Overlay then OVERLAY_TRACKS[track.Name] = track end
end

local function check_plain(value, path)
	local kind = type(value)

	if kind == "table" then
		assert(getmetatable(value) == nil, path .. " is not plain data")

		for k, v in pairs(value) do
			check_plain(v, path .. "." .. tostring(k))
		end
	else
		assert(
			kind == "number" or kind == "string" or kind == "boolean",
			path .. " is not plain data (" .. kind .. ")"
		)
	end
end

local function check_numbers(value, count, path)
	assert(
		type(value) == "table" and #value == count,
		path .. " must be a list of " .. count .. " numbers"
	)

	for i = 1, count do
		assert(type(value[i]) == "number", path .. "[" .. i .. "] must be a number")
	end
end

local function validate_pose(pose, path)
	for key, value in pairs(pose) do
		if key ~= "base" then
			local track = assert(OVERLAY_TRACKS[key], path .. " has an unknown track " .. tostring(key))
			assert(
				type(value) == "number" or type(value) == "table" and #value <= #track.Rest,
				path .. "." .. key .. " takes at most " .. #track.Rest .. " numbers"
			)
		end
	end
end

local function validate_gesture(gesture, poses, path)
	for key in pairs(gesture) do
		assert(
			key == "Duration" or key == "Keys",
			path .. " has an unknown field " .. tostring(key)
		)
	end

	assert(
		type(gesture.Duration) == "number" and gesture.Duration > 0,
		path .. ".Duration must be above 0"
	)
	assert(type(gesture.Keys) == "table" and gesture.Keys[1], path .. " needs Keys")
	local last = -1

	for i, frame in ipairs(gesture.Keys) do
		local at = path .. ".Keys[" .. i .. "]"
		assert(
			type(frame[1]) == "number" and frame[1] > last and frame[1] <= gesture.Duration,
			at .. " needs a time in order within the Duration"
		)
		last = frame[1]
		assert(
			frame[2] == nil or poses[frame[2]],
			at .. " names an unknown pose " .. tostring(frame[2])
		)

		for field, value in pairs(frame) do
			if type(field) == "string" and field ~= "ease" then
				local track = assert(OVERLAY_TRACKS[field], at .. " has an unknown track " .. field)
				assert(
					type(value) == "number" or type(value) == "table" and #value <= #track.Rest,
					at .. "." .. field .. " takes at most " .. #track.Rest .. " numbers"
				)
			elseif field == "ease" then
				assert(animations.Eases[value], at .. ".ease must be smooth, linear, in, out or snap")
			end
		end
	end
end

local function validate_move(move, poses, gestures, path)
	for key in pairs(move) do
		assert(MOVE_KEYS[key], path .. " has an unknown field " .. tostring(key))
	end

	assert(type(move.Duration) == "number", path .. ".Duration must be a number")
	assert(move.Title == nil or type(move.Title) == "string", path .. ".Title must be a string")
	assert(
		move.Rewind == nil or type(move.Rewind) == "boolean",
		path .. ".Rewind must be a boolean"
	)
	assert(
		move.Follow == nil or type(move.Follow) == "number" and move.Follow >= 0,
		path .. ".Follow must be a number of at least 0"
	)
	assert(
		move.FaceOut == nil or
			type(move.FaceOut) == "number" and
			move.FaceOut >= 0 and
			move.FaceOut <= 1,
		path .. ".FaceOut must be a number between 0 and 1"
	)
	assert(
		move.Sound == nil or type(move.Sound) == "string",
		path .. ".Sound must be a sound role"
	)
	assert(move.Speed == nil or type(move.Speed) == "number", path .. ".Speed must be a number")
	assert(
		move.GripHands == nil or GRIP_HANDS[move.GripHands],
		path .. ".GripHands must be right or left"
	)
	assert(
		move.Blend == nil or type(move.Blend) == "number" and move.Blend > 0,
		path .. ".Blend must be a number above 0"
	)
	assert(move.Free == nil or type(move.Free) == "boolean", path .. ".Free must be a boolean")
	assert(
		move.Hover == nil or type(move.Hover) == "boolean",
		path .. ".Hover must be a boolean"
	)
	assert(
		move.Relative == nil or type(move.Relative) == "boolean",
		path .. ".Relative must be a boolean"
	)

	if move.Dodge ~= nil then check_numbers(move.Dodge, 2, path .. ".Dodge") end

	assert(
		move.Land == nil or
			type(move.Land) == "number" and
			move.Land >= 0 and
			move.Land <= 1,
		path .. ".Land must be a phase between 0 and 1"
	)
	assert(
		move.Channel == nil or
			type(move.Channel) == "number" and
			move.Channel >= 0 and
			move.Channel <= 1,
		path .. ".Channel must be a phase between 0 and 1"
	)
	assert(move.Keys or move.Clips or move.Overlays, path .. " needs Keys, Clips or Overlays")
	local previous = {}

	for i, frame in ipairs(move.Keys or {}) do
		local at = path .. ".Keys[" .. i .. "]"
		assert(
			type(frame[1]) == "number" and frame[1] >= 0 and frame[1] <= 1,
			at .. " needs a time between 0 and 1"
		)
		assert(frame[2] == nil, at .. " cannot name a pose, pose tracks belong in Overlays")

		if frame.Block ~= nil then
			assert(
				LINK_EDGES[frame.Edge] or type(frame.Time) == "number",
				at .. " is linked to a block and needs an Edge of arrive or depart, or a Time in its pose animation"
			)
			local found

			for _, overlay in ipairs(move.Overlays or {}) do
				found = found or overlay.Id == frame.Block
			end

			assert(
				found,
				at .. " is linked to an overlay Id that does not exist: " .. tostring(frame.Block)
			)
		end

		for key, value in pairs(frame) do
			if type(key) == "string" then
				local track = TRACKS[key]
				assert(track or KEY_FIELDS[key], at .. " has an unknown field " .. key)

				if track then
					assert(not track.Overlay, at .. "." .. key .. " is a pose track and belongs in Overlays")
					assert(
						type(value) == "number" or type(value) == "table" and #value <= #track.Rest,
						at .. "." .. key .. " takes at most " .. #track.Rest .. " numbers"
					)
					assert(
						not previous[key] or frame[1] > previous[key],
						at .. "." .. key .. " is not later than the previous " .. key .. " key"
					)
					previous[key] = frame[1] + (frame.hold or 0)
				end
			end
		end
	end

	local last = 0

	for i, shot in ipairs(move.Shots or {}) do
		local at = path .. ".Shots[" .. i .. "]"
		assert(
			type(shot[1]) == "number" and shot[1] >= last and shot[1] <= 1,
			at .. " needs a time in order between 0 and 1"
		)
		assert(
			shot[2] == camera_shots.Battle or camera_shots.Shots[shot[2]],
			at .. " names an unknown shot " .. tostring(shot[2])
		)
		assert(
			shot.Blend == nil or type(shot.Blend) == "number" and shot.Blend >= 0,
			at .. ".Blend must be a time in seconds"
		)
		assert(
			shot.Fov == nil or type(shot.Fov) == "number" and shot.Fov > 0 and shot.Fov < 180,
			at .. ".Fov must be an angle in degrees"
		)
		assert(
			shot.Roll == nil or type(shot.Roll) == "number",
			at .. ".Roll must be an angle in degrees"
		)

		for field, count in pairs{Offset = 3, Aim = 2} do
			local values = shot[field]

			if values ~= nil then
				assert(
					type(values) == "table" and #values == count,
					at .. "." .. field .. " needs " .. count .. " numbers"
				)

				for _, value in ipairs(values) do
					assert(type(value) == "number", at .. "." .. field .. " needs " .. count .. " numbers")
				end
			end
		end

		last = shot[1]
	end

	last = 0

	for i, effect in ipairs(move.Effects or {}) do
		local at = path .. ".Effects[" .. i .. "]"
		assert(
			type(effect[1]) == "number" and effect[1] >= last and effect[1] <= 1,
			at .. " needs a time in order between 0 and 1"
		)
		assert(type(effect[2]) == "string", at .. " needs the name of an effect")

		for key, value in pairs(effect) do
			assert(
				key == 1 or key == 2 or EFFECT_FIELDS[key] == type(value),
				at .. " has an unknown or mistyped field " .. tostring(key)
			)
		end

		last = effect[1]
	end

	for _, list in ipairs{"Locks", "Through"} do
		last = 0

		for i, range in ipairs(move[list] or {}) do
			local at = path .. "." .. list .. "[" .. i .. "]"
			assert(
				type(range[1]) == "number" and
					type(range[2]) == "number" and
					range[1] >= last and
					range[1] < range[2] and
					range[2] <= 1,
				at .. " needs a start and an end in order between 0 and 1"
			)
			assert(
				range.Turn == nil or
					type(range.Turn) == "boolean" or
					type(range.Turn) == "number" and
					range.Turn > 0,
				at .. ".Turn must be a boolean or the seconds it takes"
			)
			last = range[2]
		end
	end

	last = 0

	for i, ghost in ipairs(move.Ghosts or {}) do
		local at = path .. ".Ghosts[" .. i .. "]"
		assert(
			type(ghost[1]) == "number" and
				type(ghost[2]) == "number" and
				ghost[1] >= last and
				ghost[1] < ghost[2] and
				ghost[2] <= 1,
			at .. " needs a start in order and an end after it, between 0 and 1"
		)

		for key, value in pairs(ghost) do
			assert(
				key == 1 or key == 2 or GHOST_FIELDS[key] == type(value),
				at .. " has an unknown or mistyped field " .. tostring(key)
			)
		end

		for field, count in pairs(GHOST_COUNTS) do
			local values = ghost[field]

			if values ~= nil then
				local valid = #values >= count[1] and #values <= count[2]

				for _, value in ipairs(values) do
					valid = valid and type(value) == "number"
				end

				assert(valid, at .. "." .. field .. " needs " .. count[1] .. " numbers")
			end
		end

		assert(
			ghost.Fade == nil or ghost.Fade >= 0 and ghost.Fade <= 1,
			at .. ".Fade must be between 0 and 1"
		)
		assert(
			ghost.Brightness == nil or ghost.Brightness >= 0,
			at .. ".Brightness must not be negative"
		)
		assert(
			ghost.Count == nil or
				ghost.Count % 1 == 0 and
				ghost.Count >= 1 and
				ghost.Count <= movesets.MAX_GHOST_COPIES,
			at .. ".Count must be a whole number from 1 to " .. movesets.MAX_GHOST_COPIES
		)
		assert(
			ghost.Spacing == nil or ghost.Spacing >= movesets.MIN_GHOST_SPACING,
			at .. ".Spacing must be at least " .. movesets.MIN_GHOST_SPACING
		)
		assert(ghost.Falloff == nil or ghost.Falloff <= 1, at .. ".Falloff must be 1 at most")
		assert(
			ghost.Ease == nil or animations.Eases[ghost.Ease],
			at .. ".Ease must be smooth, linear, in, out or snap"
		)
		last = ghost[1]
	end

	for i, clip in ipairs(move.Clips or {}) do
		local at = path .. ".Clips[" .. i .. "]"
		assert(
			type(clip[1]) == "number" and
				type(clip[2]) == "number" and
				clip[1] >= 0 and
				clip[1] < clip[2] and
				clip[2] <= 1,
			at .. " needs a start and an end between 0 and 1"
		)
		assert(type(clip[3]) == "string", at .. " needs a sequence name")

		for key, value in pairs(clip) do
			assert(
				key == 1 or
					key == 2 or
					key == 3 or
					CLIP_FIELDS[key] and
					type(value) == "number" or
					key == CLIP_ID and
					type(value) == "string",
				at .. " has an unknown or mistyped field " .. tostring(key)
			)
		end

		assert(not clip.In or not clip.Out or clip.In < clip.Out, at .. " needs In before Out")
		assert(not clip.Speed or clip.Speed > 0, at .. ".Speed must be above 0")

		if i > 1 then
			assert(clip[1] >= move.Clips[i - 1][1], at .. " starts before the clip before it")
		end

		if i > 2 then
			assert(clip[1] >= move.Clips[i - 2][2], at .. " overlaps two clips at once")
		end
	end

	for i, overlay in ipairs(move.Overlays or {}) do
		local at = path .. ".Overlays[" .. i .. "]"
		assert(
			type(overlay[1]) == "number" and
				type(overlay[2]) == "number" and
				overlay[1] >= 0 and
				overlay[1] < overlay[2] and
				overlay[2] <= 1,
			at .. " needs a start and an end between 0 and 1"
		)
		assert(
			type(overlay[3]) == "string" and (poses[overlay[3]] or gestures[overlay[3]]),
			at .. " names an unknown pose " .. tostring(overlay[3])
		)

		for key, value in pairs(overlay) do
			if key ~= 1 and key ~= 2 and key ~= 3 then
				if OVERLAY_FIELDS[key] then
					assert(type(value) == "number", at .. "." .. key .. " must be a number")
				elseif key == "Id" then
					assert(type(value) == "string", at .. ".Id must be a string")
				elseif key == "Ease" then
					assert(animations.Eases[value], at .. ".Ease must be smooth, linear, in, out or snap")
				else
					local track = assert(OVERLAY_TRACKS[key], at .. " has an unknown field " .. tostring(key))
					assert(
						type(value) == "number" or type(value) == "table" and #value <= #track.Rest,
						at .. "." .. key .. " takes at most " .. #track.Rest .. " numbers"
					)
				end
			end
		end

		assert(
			not overlay.In or not overlay.Out or overlay.In < overlay.Out,
			at .. " needs In before Out"
		)
		assert(not overlay.Speed or overlay.Speed > 0, at .. ".Speed must be above 0")

		if i > 1 then
			assert(overlay[1] >= move.Overlays[i - 1][1], at .. " starts before the overlay before it")
		end

		if i > 2 then
			assert(overlay[1] >= move.Overlays[i - 2][2], at .. " overlaps two overlays at once")
		end
	end

	last = 0

	for i, face in ipairs(move.Faces or {}) do
		local at = path .. ".Faces[" .. i .. "]"
		assert(
			type(face[1]) == "number" and face[1] >= last and face[1] <= 1,
			at .. " needs a time in order between 0 and 1"
		)
		assert(
			face[2] == nil or faces.Presets[face[2]],
			at .. " names an unknown face " .. tostring(face[2])
		)
		assert(
			face.victim == nil or faces.Presets[face.victim],
			at .. ".victim names an unknown face " .. tostring(face.victim)
		)

		for key in pairs(face) do
			assert(
				key == 1 or key == 2 or key == "victim",
				at .. " has an unknown field " .. tostring(key)
			)
		end

		last = face[1]
	end

	last = 0

	for i, event in ipairs(move.Events or {}) do
		local at = path .. ".Events[" .. i .. "]"
		local spec = assert(EVENT_TYPES[event.Type], at .. " has an unknown Type " .. tostring(event.Type))
		assert(
			type(event.At) == "number" and event.At >= last and event.At <= 1,
			at .. ".At must be in order between 0 and 1"
		)
		last = event.At

		if event.Clip ~= nil then
			assert(type(event.Time) == "number", at .. " is linked to a clip and needs a Time")
			local found

			for _, clip in ipairs(move.Clips or {}) do
				found = found or clip.Id == event.Clip
			end

			assert(
				found,
				at .. " is linked to a clip Id that does not exist: " .. tostring(event.Clip)
			)
		end

		for key, value in pairs(event) do
			if key ~= "At" and key ~= "Type" and key ~= "Clip" and key ~= "Time" then
				local kind = assert(spec.keys[key], at .. " (" .. event.Type .. ") has an unknown field " .. key)

				if kind == "number" then
					assert(type(value) == "number", at .. "." .. key .. " must be a number")
				elseif kind == "string" then
					assert(type(value) == "string", at .. "." .. key .. " must be a string")
				else
					check_numbers(value, kind, at .. "." .. key)
				end
			end
		end

		for _, key in ipairs(spec.required) do
			assert(event[key] ~= nil, at .. " (" .. event.Type .. ") needs " .. key)
		end
	end
end

function movesets.Validate(name, def)
	check_plain(def, name)

	for key in pairs(def) do
		assert(SET_KEYS[key], name .. " has an unknown field " .. tostring(key))
	end

	assert(def.Hold == nil or HOLDS[def.Hold], name .. ".Hold must be light or heavy")
	local poses = setmetatable(table.shallow_copy(def.Poses or {}), {__index = keyframes.Poses})
	local gestures = def.Gestures or {}

	for pose_name, pose in pairs(def.Poses or {}) do
		validate_pose(pose, name .. ".Poses." .. pose_name)
	end

	for gesture_name, gesture in pairs(gestures) do
		assert(
			not poses[gesture_name],
			name .. ".Gestures." .. gesture_name .. " has the name of a pose"
		)
		validate_gesture(gesture, poses, name .. ".Gestures." .. gesture_name)
	end

	for move_name, move in pairs(def.Moves) do
		validate_move(move, poses, gestures, name .. ".Moves." .. move_name)
	end

	for _, key in ipairs(SLOTS) do
		assert(
			def[key] == nil or def.Moves[def[key]],
			name .. "." .. key .. " names an unknown move " .. tostring(def[key])
		)
	end

	assert(
		def.Guard == nil or poses[def.Guard],
		name .. ".Guard names an unknown pose " .. tostring(def.Guard)
	)
end

function movesets.ResolveClipLinks(move, gestures)
	local frames = move.Keys

	if frames and move.Overlays then
		local arrive, depart = keyframes.GetOverlayTimes(move.Overlays, move.Duration)

		for _, frame in ipairs(frames) do
			if frame.Block then
				for i, overlay in ipairs(move.Overlays) do
					if overlay.Id == frame.Block then
						if frame.Time then
							local length = gestures[overlay[3]].Duration
							local from = overlay.In or 0
							local rate = overlay.Speed or
								(
									(
										overlay.Out or
										length
									) - from
								) / (
									(
										overlay[2] - overlay[1]
									) * move.Duration
								)
							frame[1] = math.clamp(
								overlay[1] + (frame.Time - from) / (rate * move.Duration),
								overlay[1],
								overlay[2]
							)
						else
							frame[1] = frame.Edge == "arrive" and arrive[i] or depart[i]
						end
					end
				end
			end
		end

		for i = 2, #frames do
			local item = frames[i]
			local j = i - 1

			while j >= 1 and frames[j][1] > item[1] do
				frames[j + 1] = frames[j]
				j = j - 1
			end

			frames[j + 1] = item
		end
	end

	local events = move.Events

	if not events or not move.Clips then return end

	for _, event in ipairs(events) do
		if event.Clip then
			for _, clip in ipairs(move.Clips) do
				if clip.Id == event.Clip then
					local rate = clip.Speed or
						(
							(
								clip.Out or
								0
							) - (
								clip.In or
								0
							)
						) / (
							(
								clip[2] - clip[1]
							) * move.Duration
						)

					if rate > 0 then
						event.At = math.clamp(
							clip[1] + (event.Time - (clip.In or 0)) / (rate * move.Duration),
							clip[1],
							clip[2]
						)
					end
				end
			end
		end
	end

	for i = 2, #events do
		local item = events[i]
		local j = i - 1

		while j >= 1 and events[j].At > item.At do
			events[j + 1] = events[j]
			j = j - 1
		end

		events[j + 1] = item
	end
end

function movesets.Register(name, def, path)
	for _, move in pairs(def.Moves) do
		movesets.ResolveClipLinks(move, def.Gestures)
	end

	movesets.Validate(name, def)
	movesets.Paths[name] = path or movesets.Paths[name]
	movesets.Source[name] = table.copy(def)
	local poses = def.Poses
	local gestures = def.Gestures
	def.Poses = nil
	def.Gestures = nil
	def.Name = name
	def.ComboWindow = def.ComboWindow or 0.5
	def.Hold = def.Hold or "heavy"
	def.Combo = def.Combo or {}

	for move_name, move in pairs(def.Moves) do
		move.Name = move_name
		move.Title = move.Title or move_name:gsub("_", " "):gsub("^%l", string.upper)
		move.Action = name .. "_" .. move_name
		move.Group = move.Group or "melee"
		move.PoseWeapon = move.PoseWeapon ~= false
		-- the legs of a free move are the player's: it neither turns to a target nor moves to it
		move.Face = move.Face ~= false and not move.Free
		move.Rewind = move.Rewind ~= false and not move.Free
		move.Stamina = move.Stamina or 10
		move.Reach = move.Reach or 4
		move.Approach = move.Approach or 0.5
		move.Retreat = move.Retreat or 0.3
		move.Events = move.Events or {}
		move.Locks = move.Locks or {}
		move.Through = move.Through or {}
		local last_event = 0

		for _, event in ipairs(move.Events) do
			if event.Type == "hit" then
				event.Damage = event.Damage or 1
				event.Swing = event.Swing or {event.At - SWING_LEAD, event.At + SWING_TRAIL}
				event.Cut = Vec3(unpack(event.Cut))

				if event.Knock then event.Knock = Vec3(unpack(event.Knock)) end
			elseif event.Type == "spell" then
				event.Swing = event.Swing or {event.At - SWING_LEAD, event.At + SWING_TRAIL}
			elseif event.Type == "release" then
				event.Throw = Vec3(unpack(event.Throw))
			end

			last_event = math.max(last_event, event.At)
		end

		move.Cancel = math.max(move.Cancel or 0.8, last_event)
		keyframes.Register(move.Action, move, poses, gestures)
		move.MotionKeys = move.MotionKeys or {{0, 0, 0, 0, 0}, {1, 0, 0, 0, 0}}
		move.Vertical = move.Hover == true
		-- what dives ends on the ground by itself
		move.Floats = move.Hover == true and move.Land == nil

		for _, row in ipairs(move.MotionKeys) do
			if row[5] ~= 0 then move.Vertical = true end
		end

		move.VirtualDistance = (
				first_distance(move.MotionKeys) or
				1.2
			) + math.min(move.Approach, VIRTUAL_APPROACH)
		movesets.ByAction[move.Action] = move
	end

	for i, move_name in ipairs(def.Combo) do
		def.Combo[i] = assert(def.Moves[move_name], name .. " has no move " .. move_name)
	end

	for _, key in ipairs(SLOTS) do
		if def[key] then def[key] = def.Moves[def[key]] end
	end

	if def.Guard then
		def.Guard = keyframes.Register(
				name .. "_guard",
				{
					Kind = "state",
					Enter = GUARD_ENTER,
					Exit = GUARD_EXIT,
					PoseWeapon = true,
					Overlays = {{0, 1, def.Guard, FadeIn = 0, FadeOut = 0}},
				},
				poses
			).Name
	end

	for _, move in pairs(def.Moves) do
		if move.Next then
			move.Next = assert(def.Moves[move.Next], name .. " has no move " .. move.Next)
		end

		if move.Branch then
			move.Branch = assert(def.Moves[move.Branch], name .. " has no move " .. move.Branch)
		end

		if move.Crash then
			move.Crash = assert(def.Moves[move.Crash], name .. " has no move " .. move.Crash)
		end
	end

	movesets.Registered[name] = def
	return def
end

function movesets.Update(name, def)
	return movesets.Register(name, table.copy(def))
end

do
	local vfs = import("goluwa/vfs.lua")
	local KEY_PRIORITY = {
		"Combo",
		"Heavy",
		"Air",
		"Dash",
		"Crouch",
		"CrouchHeavy",
		"AirHeavy",
		"Plunge",
		"Vault",
		"Evade",
		"Special",
		"Guard",
		"ComboWindow",
		"Hold",
		"Poses",
		"Gestures",
		"Moves",
		"Duration",
		"Stamina",
		"Reach",
		"Approach",
		"Retreat",
		"Cancel",
		"Branch",
		"Next",
		"Face",
		"FaceOut",
		"Sound",
		"Speed",
		"Crash",
		"PoseWeapon",
		"Group",
		"Legs",
		"CarryBones",
		"GripHands",
		"Hover",
		"Relative",
		"Dodge",
		"Land",
		"Channel",
		"Clips",
		"Overlays",
		"Keys",
		"Shots",
		"Effects",
		"Faces",
		"Locks",
		"Through",
		"Ghosts",
		"Follow",
		"Rewind",
		"Free",
		"Blend",
		"Events",
		"At",
		"Type",
	}

	function movesets.ReadFile(name)
		local path = assert(
			movesets.Paths[name] and vfs.GetAbsolutePath(movesets.Paths[name]),
			"there is no file for moveset " .. name
		)
		return assert(loadfile(path))()
	end

	function movesets.Reload(name)
		return movesets.Update(name, movesets.ReadFile(name))
	end

	function movesets.Save(name)
		local path = movesets.Paths[name] and vfs.GetAbsolutePath(movesets.Paths[name])
		assert(path, "there is no file for moveset " .. name)
		local file = assert(io.open(path, "wb"))
		file:write(table.to_source(movesets.Source[name], KEY_PRIORITY))
		file:close()
		return path
	end
end

function movesets.GetEvent(move, event_type)
	for _, event in ipairs(move.Events) do
		if event.Type == event_type then return event end
	end
end

function movesets.Get(name)
	return assert(movesets.Registered[name], "unknown moveset " .. name)
end

function movesets.GetMove(action)
	return movesets.ByAction[action]
end

function movesets.GetActive(pose)
	local name, phase = pose:GetActiveAction()
	local move = name and movesets.ByAction[name]

	if move then return move, phase end
end

function movesets.GetVictim(pose)
	local latch = pose.grab_latch

	if latch and latch.Victim:IsValid() then return latch.Victim end

	if pose.Focus:IsValid() then return pose.Focus end
end

function movesets.IsDodging(pose)
	local move, phase = movesets.GetActive(pose)
	local dodge = move and move.Dodge
	return dodge ~= nil and phase >= dodge[1] and phase <= dodge[2]
end

function movesets.IsLocking(move, phase)
	for _, lock in ipairs(move.Locks) do
		if phase >= lock[1] and phase <= lock[2] then return true end
	end

	return false
end

function movesets.IsPassing(move, phase)
	for _, range in ipairs(move.Through) do
		if phase >= range[1] and phase <= range[2] then return true end
	end

	return false
end

-- the last motion key that is jumped to after the first phase, up to the second
function movesets.GetJump(move, from, to)
	local found

	for _, key in ipairs(move.MotionKeys or {}) do
		if key[1] > to then break end

		if key.ease == "snap" and key[1] > from then found = key[1] end
	end

	return found
end

function movesets.IsSwinging(move, phase)
	for _, event in ipairs(move.Events) do
		if event.Swing and phase >= event.Swing[1] and phase <= event.Swing[2] then
			return event
		end
	end
end

function movesets.FindTarget(holder, center, forward, reach)
	local best, best_score

	for _, victim in ipairs(actors.Find(center, reach, holder)) do
		local to_victim = actors.GetCenter(victim) - center
		to_victim.y = 0
		local distance = to_victim:GetLength()

		if distance > 1e-3 then
			local dot = to_victim:Dot(forward) / distance

			if dot > TARGET_CONE or distance < TARGET_CLOSE then
				local score = distance * (2 - dot)

				if not best_score or score < best_score then
					best, best_score = victim, score
				end
			end
		end
	end

	return best
end

do
	local sample = {0, 0, 0, 0}

	function movesets.SampleMotion(move, f, frame, point, out)
		animations.SampleKeys(move.MotionKeys, f, sample, 4)
		local start = frame.distance
		local distance
		-- a move that goes through its victim gets to the other side however far it is
		local through = move.Through ~= nil and move.Through[1] ~= nil
		local nearest = through and -math.huge or start - move.Approach

		if move.Speed then
			distance = start - move.Speed * f * move.Duration
			sample[1] = 0
		elseif move.Relative then
			distance = math.clamp(start + sample[2] * sample[3], nearest, start + move.Retreat)
		else
			distance = math.clamp(math.lerp(sample[3], start, sample[2]), nearest, start + move.Retreat)
		end

		if not through then
			distance = math.max(distance, MIN_GAP)
		elseif math.abs(distance) < MIN_GAP and not movesets.IsPassing(move, f) then
			distance = distance < 0 and -MIN_GAP or MIN_GAP
		end

		local c, s = math.cos(sample[1]), math.sin(sample[1])
		local bearing, right = frame.bearing, frame.right
		return out:Set(
			point.x + (bearing.x * c + right.x * s) * distance,
			point.y,
			point.z + (bearing.z * c + right.z * s) * distance
		),
		sample[4]
	end
end

function movesets.Anchor(frame, point)
	local bearing = frame.start - point
	bearing.y = 0
	local distance = bearing:GetLength()
	bearing = distance > 1e-3 and bearing / distance or frame.forward * -1
	frame.point = point
	frame.bearing = bearing
	frame.right = Vec3(bearing.z, 0, -bearing.x)
	frame.distance = distance
	return frame
end

function movesets.NewFrame(holder, move, frame, target)
	local center = actors.GetCenter(holder)
	local forward = actors.GetForward(holder)
	target = target or
		not move.Free and
		movesets.FindTarget(holder, center, forward, move.Reach)
	frame.target = target or nil
	frame.start = center:Copy()
	frame.forward = forward
	return movesets.Anchor(
		frame,
		target and
			actors.GetCenter(target):Copy() or
			center + forward * move.VirtualDistance
	)
end

function movesets.GetFocus(frame)
	local target = frame.target

	if target and target:IsValid() and actors.IsAlive(target) then
		return actors.GetCenter(target)
	end

	return frame.point
end

return movesets
