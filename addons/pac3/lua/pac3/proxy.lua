-- pac3's proxy parts: an expression, run every frame, sets a value of the part it is on. This is what the
-- expressions can ask and how a list of them is run, for the part script and for whoever else has proxies
local Vec3 = import("goluwa/structs/vec3.lua")
local units = import("goluwa/static_world/units.lua")
local system = import("goluwa/system.lua")
local pac_event = import("lua/pac3/event.lua")
local pac_proxy = {}

-- pac3 measures how far something moved in a tenth of a second, backwards (where it was less where it is), a
-- fifth of that, smoothed. Velocities in expressions are in those terms
local function track(state, position, dt)
	state.elapsed = (state.elapsed or 0) + dt

	if not state.last then
		state.last = position:Copy()
		state.velocity = Vec3(0, 0, 0)
		state.smooth = Vec3(0, 0, 0)
	end

	if state.elapsed >= 0.1 then
		state.velocity = units.PositionFromEngine(state.last - position) * (0.1 / state.elapsed)
		state.last = position:Copy()
		state.elapsed = 0
	end

	state.smooth = state.smooth + (state.velocity - state.smooth) * math.min(dt * 10, 1)
	return state.smooth / 5
end

local function get_axes(matrix)
	-- Source's forward, right and up of a node, in Source's terms
	local forward = units.PositionFromEngine(Vec3(-matrix.m20, -matrix.m21, -matrix.m22)):GetNormalized()
	local right = units.PositionFromEngine(Vec3(matrix.m00, matrix.m01, matrix.m02)):GetNormalized()
	local up = units.PositionFromEngine(Vec3(matrix.m10, matrix.m11, matrix.m12)):GetNormalized()
	return forward, right, up
end

-- the axis a proxy's Axis names, in what it sets: "y" is yaw for angles, "r" is red for a colour
local AXES = {
	angles = {p = 1, pitch = 1, x = 1, y = 2, yaw = 2, r = 3, roll = 3, z = 3},
	color = {r = 1, g = 2, b = 3, x = 1, y = 2, z = 3},
	other = {x = 1, y = 2, z = 3},
}

-- what a list of compiled proxies makes of what they set, by Kind: three numbers (angles as pitch, yaw, roll and
-- a position or scale as x, y, z in Source's terms, a colour as red, green, blue) or one, starting from the
-- Base of the first that sets it. An expression gives up to three numbers, nil leaves one as it is
local function run(self, compiled)
	local values = {}

	for _, entry in ipairs(compiled) do
		local proxy = entry.proxy
		local ok, x, y, z = entry.run()

		if ok then
			local result = {tonumber(x), tonumber(y), tonumber(z)}

			if proxy.Additive then
				for i = 1, 3 do
					if result[i] then
						entry.sum[i] = entry.sum[i] + result[i]
						result[i] = entry.sum[i]
					end
				end
			end

			local value = values[proxy.Kind]

			if not value then
				value = {proxy.Base[1], proxy.Base[2], proxy.Base[3]}
				values[proxy.Kind] = value
			end

			local axis = (AXES[proxy.Kind] or AXES.other)[proxy.Axis]

			if #proxy.Base == 1 then
				value[1] = result[1] or value[1]
			elseif axis then
				value[axis] = result[1] or 0
			else
				for i = 1, 3 do
					value[i] = result[i] or value[i]
				end
			end
		end
	end

	return values
end

-- what runs the proxies of the part node entity, worn by wearer: Track(dt) once a frame, Compile(proxies) once
-- for a list, Run(compiled) for what the list makes of what it sets
function pac_proxy.New(entity, wearer)
	local self = {Owner = entity}
	local started = system.GetElapsedTime()
	local travelled = 0
	local current
	local env = {
		sin = math.sin,
		cos = math.cos,
		tan = math.tan,
		abs = math.abs,
		min = math.min,
		max = math.max,
		floor = math.floor,
		ceil = math.ceil,
		sqrt = math.sqrt,
		exp = math.exp,
		log = math.log,
		pi = math.pi,
		PI = math.pi,
		rand = math.random,
		randx = function(a, b)
			return a + (b - a) * math.random()
		end,
		random = function(a, b)
			a, b = a or 0, b or 1
			return a + (b - a) * math.random()
		end,
		-- the functions of a proxy that has no expression
		none = function(n)
			return n
		end,
		mod = function(n, m)
			return n % m
		end,
		sgn = function(n)
			return n > 0 and 1 or n < 0 and -1 or 0
		end,
		synced_time = system.GetElapsedTime,
		frametime = system.GetFrameTime,
		ftime = system.GetFrameTime,
		-- pac3 asks the game how much of the part is in view; here it always is
		visible = function()
			return 1
		end,
		-- nobody speaks, and no command sets a number
		voice_volume = function()
			return 0
		end,
		command = function()
			return 0, 0, 0
		end,
		owner_health = function()
			return pac_event.GetState(wearer).owner_health
		end,
		owner_armor = function()
			return pac_event.GetState(wearer).owner_armor
		end,
		-- 0 looking straight down to 1 straight up; the wearer looks level
		owner_eye_angle_pitch = function()
			return 0.5
		end,
		owner_eye_angle_yaw = function()
			return 0
		end,
		owner_eye_angle_roll = function()
			return 0
		end,
		owner_fov = function()
			local camera = import("goluwa/render3d/render3d.lua").GetCamera()
			return camera.GetFOV and math.deg(camera:GetFOV()) or 90
		end,
		-- in Source units
		eye_position_distance = function()
			local camera = import("goluwa/render3d/render3d.lua").GetCamera():GetPosition()
			return (camera - self.Owner.transform:GetWorldPosition()):GetLength() / units.meters
		end,
		-- a colour as three numbers from a hue in degrees, 0 to 255
		hsv_to_color = function(h, s, v)
			h, s, v = (tonumber(h) or 0) % 360 / 60, tonumber(s) or 1, tonumber(v) or 1
			local c = v * s
			local x = c * (1 - math.abs(h % 2 - 1))
			local m = v - c
			local r, g, b

			if h < 1 then
				r, g, b = c, x, 0
			elseif h < 2 then
				r, g, b = x, c, 0
			elseif h < 3 then
				r, g, b = 0, c, x
			elseif h < 4 then
				r, g, b = 0, x, c
			elseif h < 5 then
				r, g, b = x, 0, c
			else
				r, g, b = c, 0, x
			end

			return (r + m) * 255, (g + m) * 255, (b + m) * 255
		end,
		clamp = function(x, a, b)
			return math.min(math.max(x, a or 0), b or 1)
		end,
		lerp = function(t, a, b)
			return a + (b - a) * t
		end,
		time = system.GetElapsedTime,
		timeex = function()
			return system.GetElapsedTime() - started
		end,
	}

	local function owner_axes()
		local forward, right, up = get_axes(wearer.transform:GetWorldMatrix())

		if current.ZeroEyePitch then
			forward.z = 0
			forward = forward:GetNormalized()
		end

		return forward, right, up
	end

	env.owner_velocity_length = function()
		return self.owner_velocity:GetLength()
	end
	-- how far the wearer has gone, at the speed the velocity is given in
	env.owner_velocity_length_increase = function()
		travelled = travelled + self.owner_velocity:GetLength() * system.GetFrameTime()
		return travelled
	end
	env.owner_velocity_forward = function()
		return (owner_axes()):GetDot(self.owner_velocity)
	end
	env.owner_velocity_right = function()
		local _, right = owner_axes()
		return right:GetDot(self.owner_velocity)
	end
	env.owner_velocity_up = function()
		local _, _, up = owner_axes()
		return up:GetDot(self.owner_velocity)
	end
	env.parent_velocity_length = function()
		return self.parent_velocity:GetLength()
	end
	env.parent_velocity_forward = function()
		return -(get_axes(self.Owner.transform:GetWorldMatrix())):GetDot(self.parent_velocity)
	end
	env.parent_velocity_right = function()
		local _, right = get_axes(self.Owner.transform:GetWorldMatrix())
		return right:GetDot(self.parent_velocity)
	end
	env.parent_velocity_up = function()
		local _, _, up = get_axes(self.Owner.transform:GetWorldMatrix())
		return up:GetDot(self.parent_velocity)
	end
	self.wearer = wearer
	self.owner_state, self.parent_state = {}, {}

	function self:Compile(proxies)
		local compiled = {}

		for _, proxy in ipairs(proxies) do
			-- an expression is Lua; one that uses something that is not here is left out
			local chunk = loadstring("return " .. proxy.Expression, "=proxy")

			if chunk then
				setfenv(chunk, env)

				if proxy.Expression:find("owner_velocity", 1, true) then
					self.tracks_owner = true
				end

				if proxy.Expression:find("parent_velocity", 1, true) then
					self.tracks_parent = true
				end

				compiled[#compiled + 1] = {
					proxy = proxy,
					run = function()
						current = proxy
						return pcall(chunk)
					end,
					sum = {0, 0, 0},
				}
			end
		end

		return compiled
	end

	-- how fast the wearer and the part are going, for the proxies of this frame that ask for it
	function self:Track(dt)
		if self.tracks_owner then
			self.owner_velocity = track(self.owner_state, wearer.transform:GetWorldPosition(), dt)
		end

		if self.tracks_parent then
			self.parent_velocity = track(self.parent_state, entity.transform:GetWorldPosition(), dt)
		end
	end

	self.Run = run
	self.owner_velocity, self.parent_velocity = Vec3(0, 0, 0), Vec3(0, 0, 0)
	return self
end

return pac_proxy
