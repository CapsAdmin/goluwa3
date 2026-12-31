local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local sprites = import("goluwa/render3d/vfx/sprites.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local ribbons = import("goluwa/render3d/vfx/blade_ribbons.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local actors = import("lua/actors.lua")
local impacts = import("lua/impacts.lua")
local screen_shake = import("lua/screen_shake.lua")
local sounds = import("lua/sounds.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
-- what the blades of the jrpg weapons look and sound like: the clips named blade_*, played by the moves (Effects), by
-- swings and by what they hit
local blade_effects = {}
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
local HOT = Color(1, 0.55, 0.22, 1)
local GROUND_REACH = 6
-- when what the charge gathers comes together: in its sound, and in the clip by default
local CHARGE_SOUND_TIME = 0.6
local CHARGE_TIME = 0.5
local HEAVY = 1.35
-- how hard a slam of size 1 strikes the ground, on the scale of impacts.GetStrength
local SLAM_STRENGTH = 3
blade_effects.Names = {
	"trail",
	"hit",
	"hit_ribbon",
	"mark",
	"slam",
	"slam_steel",
	"finish_steel",
	"pierce_steel",
	"crescent",
	"spin",
	"pierce",
	"charge",
	"dash",
	"rise",
	"finish",
	"draw",
}
blade_effects.GuardNames = {"guard_block", "guard_parry", "guard_break"}
-- the moves that throw something out: sparks of steel, or what the element is made of
local OWN = {
	finish = {Clip = "Finish", Spread = 130},
	pierce = {Clip = "Pierce", Forward = true, Spread = 14},
	slam = {Clip = "Slam", Spread = 80},
}
blade_effects.SteelClips = {
	Finish = "blade_finish_steel",
	Pierce = "blade_pierce_steel",
	Slam = "blade_slam_steel",
}
blade_effects.MoveNames = {"crescent", "spin", "pierce", "charge", "dash", "rise", "slam", "finish"}

clips.RegisterEvent("Sound", function(entry)
	local sound = entry.Sound
	return function(p)
		blade_sounds.Play(
			sound.Name,
			p[entry.At or "position"],
			(sound.Volume or 1) * (p.volume or 1),
			(sound.Pitch or 1) * (p.pitch or 1)
		)
	end
end)

clips.RegisterEvent("Shake", function(entry)
	local shake = entry.Shake
	return function(p)
		local distance = (render3d.GetCamera():GetPosition() - p.position):GetLength()
		local near = 1 - math.clamp(distance / shake.Range, 0, 1)

		if near > 0 then
			screen_shake.Add(shake.Amplitude * near * (p.size or 1), shake.Frequency, shake.Time)
		end
	end
end)

do
	local MIN_RAYS, MAX_RAYS = 7, 12
	-- needles of light thrown out of a hit, longest along the cut and level with the ground
	clips.RegisterScript(
		"blade_rays",
		{
			Setup = function(p, state)
				state.batch = sprites.GetBatch()
				state.rays = {}
				local cut = p.cut or p.right

				for i = 1, math.random(MIN_RAYS, MAX_RAYS) do
					local side = i % 2 == 0 and 1 or -1
					local along = math.random() < 0.7 and 1 or 0.25
					local direction = Vec3(
						cut.x * side * along + math.randomf(-0.5, 0.5),
						cut.y * side * along + math.randomf(-0.32, 0.42),
						cut.z * side * along + math.randomf(-0.5, 0.5)
					):GetNormalized()
					state.rays[i] = {
						direction = direction,
						reach = math.randomf(0.7, 2.7) * p.size * (0.4 + along * 0.6),
						width = math.randomf(0.004, 0.015) * p.size,
						delay = math.randomf(0, 0.22),
						heat = math.random(),
					}
				end
			end,
			Update = function(p, v, state)
				local position = p.position

				for _, ray in ipairs(state.rays) do
					local t = (v.f - ray.delay) / (1 - ray.delay)

					if t > 0 then
						local head = ray.reach * (1 - (1 - t) ^ 4)
						local tail = ray.reach * t ^ 1.4
						local middle = (head + tail) / 2
						local direction = ray.direction
						local left = 1 - t
						state.batch:AddStreak(
							position.x + direction.x * middle,
							position.y + direction.y * middle,
							position.z + direction.z * middle,
							direction.x,
							direction.y,
							direction.z,
							(head - tail) / 2 + 0.02,
							ray.width * left,
							22,
							22 * (0.42 + ray.heat * 0.35),
							22 * (0.10 + ray.heat * 0.28),
							left ^ 0.5
						)
					end
				end
			end,
		}
	)
end

do
	-- the line a blade leaves on what it hit, which opens at once and closes to nothing. A heavy one is crossed by another
	local OPEN = 0.12
	local REACH = 1.15
	local WIDTH = 0.034
	local GLOW_WIDTH = 0.12
	local TOWARDS_CAMERA = 0.35
	local STAR = 0.4

	local function add_line(batch, x, y, z, direction, length, width, color, f)
		local open = 1 - (1 - math.min(f / OPEN, 1)) ^ 3
		local left = 1 - math.max(f - OPEN, 0) / (1 - OPEN)
		length = length * (open + f * 0.15)
		batch:AddStreak(
			x,
			y,
			z,
			direction.x,
			direction.y,
			direction.z,
			length,
			GLOW_WIDTH * width * left ^ 2,
			color.r * 5,
			color.g * 5,
			color.b * 5,
			left * 0.6
		)
		batch:AddStreak(
			x,
			y,
			z,
			direction.x,
			direction.y,
			direction.z,
			length * 0.96,
			WIDTH * width * left ^ 1.5,
			26,
			26,
			26,
			1
		)
	end

	clips.RegisterScript(
		"blade_mark",
		{
			Setup = function(p, state)
				state.batch = sprites.GetBatch()
				local view = (render3d.GetCamera():GetPosition() - p.position):GetNormalized()
				state.position = p.position + view * TOWARDS_CAMERA
				state.cut = p.cut
				state.cross = p.cut:GetCross(view)
				state.reach = REACH

				-- what goes along the view or nearly so leaves a star
				if state.cross:GetLength() < STAR then
					state.cut = UP
					state.reach = REACH * 0.5
					state.star = true
				end

				state.cross = state.cut:GetCross(view):GetNormalized()
			end,
			Update = function(p, v, state)
				local at, size = state.position, p.size
				add_line(state.batch, at.x, at.y, at.z, state.cut, state.reach * size, size, p.color, v.f)

				if p.crossed or state.star then
					add_line(
						state.batch,
						at.x,
						at.y,
						at.z,
						state.cross,
						REACH * size * 0.45,
						size * 0.8,
						p.color,
						math.min(v.f * 1.35, 1)
					)
				end
			end,
		}
	)
end

-- the air left behind by something that was here a moment ago
clips.RegisterScript(
	"blade_speed_lines",
	{
		Setup = function(p, state)
			state.batch = sprites.GetBatch()
			state.lines = {}

			for i = 1, 22 do
				state.lines[i] = {
					across = math.randomf(-0.55, 0.55),
					height = math.randomf(-0.85, 0.75),
					back = math.randomf(-0.6, 1.6),
					length = math.randomf(0.35, 1.5),
					width = math.randomf(0.003, 0.012),
					delay = math.randomf(0, 0.3),
					white = math.random() ^ 2,
				}
			end
		end,
		Update = function(p, v, state)
			local center, back, right, color = p.center, p.back, p.right, p.color

			for _, line in ipairs(state.lines) do
				local t = (v.f - line.delay) / (1 - line.delay)

				if t > 0 then
					local distance = line.back + t * 1.2
					local w = line.white
					state.batch:AddStreak(
						center.x + right.x * line.across + back.x * distance,
						center.y + line.height,
						center.z + right.z * line.across + back.z * distance,
						back.x,
						back.y,
						back.z,
						line.length * (1 - t * 0.5),
						line.width * (1 - t),
						(color.r + (1 - color.r) * w) * 3,
						(color.g + (1 - color.g) * w) * 3,
						(color.b + (1 - color.b) * w) * 3,
						(1 - t) ^ 1.5
					)
				end
			end
		end,
	}
)
-- rings of pressure that open around a thrust
clips.RegisterScript(
	"blade_cone",
	{
		Event = function(p)
			local forward, right = p.forward, p.right
			local up = right:GetCross(forward):GetNormalized()

			for i = 0, 3 do
				local size = p.size * (0.30 - i * 0.045)
				ribbons.Arc(
					{
						Color = p.color,
						EndColor = p.color_end,
						Inner = size * 0.55,
						Outer = size,
						From = i * 70,
						To = i * 70 + 360,
						Time = 0.02,
						Life = 0.20 + i * 0.03,
						Delay = i * 0.02,
						Bands = 2,
						BandWidth = 0.09,
						BandReach = 0.6,
						Sheet = 0.04,
						Strength = 0.35,
						Taper = 0,
						Spread = 1.5,
						Samples = 32,
						Velocity = forward * (1.5 + i * 2.2),
						ExposureCompensation = vfx.exposure_compensation.trails,
					},
					p.position + forward * (i * 0.32 - 0.25),
					right,
					up
				)
			end
		end,
	}
)
clips.RegisterScript(
	"blade_follow",
	{
		Follow = function(p)
			local source = p.source
			p.position:Set(source.x, source.y, source.z)
		end,
	}
)

local function is_ground(entity, holder)
	return entity ~= holder and not entity:ContainsParent(holder)
end

function blade_effects.GetGround(position, holder)
	local hit = raycast.CastClosestUnskinned(position + UP * 0.8, DOWN, GROUND_REACH, is_ground, holder)
	return hit and hit.position or nil
end

-- look = {Clips, Color, EndColor, Size, Volume, Pitch}: how the weapon that does it looks and sounds
function blade_effects.GetParams(look, forward, position, center, feet)
	local flat = Vec3(forward.x, 0, forward.z):GetNormalized()
	return {
		color = look.Color,
		color_end = look.EndColor,
		hot = HOT,
		size = look.Size,
		volume = look.Volume,
		pitch = look.Pitch,
		forward = flat,
		back = flat * -1,
		right = Vec3(-flat.z, 0, flat.x),
		up = UP,
		position = position:Copy(),
		source = position,
		tip = position:Copy(),
		center = center:Copy(),
		ground = feet:Copy(),
		direction = flat,
	}
end

-- what a move asks for in its Effects: {phase, name, At, Size, Cut}
-- forward is the way it goes when that isn't the way the holder faces, which stays the same throughout a move
function blade_effects.PlayMove(effect, look, holder, tip, forward)
	local center = actors.GetCenter(holder)
	local feet = holder.transform:GetPosition()
	local at = effect.At or "tip"
	local position = tip

	if at == "center" then
		position = center
	elseif at == "feet" then
		position = feet
	elseif at == "ground" then
		position = blade_effects.GetGround(tip, holder)

		if not position then return end
	end

	local p = blade_effects.GetParams(look, forward or actors.GetForward(holder), position, center, feet)
	p.size = look.Size * (effect.Size or 1)
	p.duration = effect.Time

	if effect[2] == "charge" then
		p.pitch = math.clamp(CHARGE_SOUND_TIME / (effect.Time or CHARGE_TIME), 0.75, 1.6)
	end

	if at == "tip" then p.source = tip end

	local cut = effect.Cut

	if cut then
		p.cut = (p.right * cut[1] + UP * cut[2] + p.forward * cut[3]):GetNormalized()
	end

	local own = OWN[effect[2]]

	if own then
		p.burst = own.Forward and p.forward or UP
		p.strength = p.size
		p.wide = own.Spread
		clips.Play("jrpg_" .. look.Clips[own.Clip], p)
	end

	if effect[2] == "slam" then
		impacts.FireBlast(holder, position, SLAM_STRENGTH * p.size)
	end

	return clips.Play("jrpg_blade_" .. effect[2], p)
end

function blade_effects.Draw(look, holder, base, tip)
	local p = blade_effects.GetParams(
		look,
		actors.GetForward(holder),
		(base + tip) / 2,
		actors.GetCenter(holder),
		holder.transform:GetPosition()
	)
	p.along = (tip - base):GetNormalized()
	return clips.Play("jrpg_blade_draw", p)
end

-- strength is how hard it was, 1 for a plain swing. clip is played instead of the sparks of steel
-- steel is how loud the steel is next to what an element adds and pitch that of the weapon, both 1 when not given. A pitch
-- of 0 is silent
-- back is the way to who struck, when that is where the sparks go. element is the color of what the blade is charged with
function blade_effects.Hit(
	position,
	normal,
	cut,
	direction,
	color,
	strength,
	clip,
	steel,
	pitch,
	back,
	element
)
	local flat = Vec3(-normal.x, 0, -normal.z)

	if flat:GetLength() < 0.1 then flat = Vec3(cut.x, 0, cut.z) end

	if flat:GetLength() < 0.1 then flat = Vec3(0, 0, -1) end

	local p = blade_effects.GetParams(
		{
			Color = color,
			EndColor = color,
			Size = 0.5 + 0.5 * strength,
			Volume = (0.6 + 0.3 * strength) * (steel or 1),
			Pitch = (math.randomf(0.95, 1.06) - 0.06 * (strength - 1)) * (pitch or 1),
		},
		flat,
		position,
		position,
		position
	)
	p.normal = normal
	p.cut = cut
	p.direction = direction
	p.back = direction * -1 + normal * 0.6
	p.spew = back or direction
	-- out along the cut and back, or off a wall and on along it
	p.swing = back and cut or normal
	p.element = element or nil
	-- between the way the sparks leave and the one they turn to
	p.fling = (p.spew + p.swing * 0.7):GetNormalized()
	p.hot = element or p.hot

	if back then
		p.crossed = strength >= HEAVY
		clips.Play("jrpg_blade_mark", p)
	end

	if pitch ~= 0 then
		blade_sounds.Play(strength >= HEAVY and "hit_heavy" or "hit", position, p.volume, p.pitch)
	end

	return clips.Play("jrpg_" .. (clip or "blade_hit_ribbon"), p)
end

-- a guard that was hit at position, facing normal. cut is the way the blow went, kind one of GuardNames
function blade_effects.Guard(kind, position, normal, cut, color, strength, pitch, element)
	local p = blade_effects.GetParams(
		{
			Color = color,
			EndColor = color,
			Size = 0.6 + 0.4 * strength,
			Volume = 0.6 + 0.35 * strength,
			Pitch = (math.randomf(0.95, 1.06) - 0.08 * (strength - 1)) * pitch,
		},
		normal,
		position,
		position,
		position
	)
	-- what of the blow is left goes along the guard
	cut = cut - normal * cut:Dot(normal)
	cut = cut:GetLength() > 0.2 and cut:GetNormalized() or p.right
	p.normal = normal
	p.cut = cut
	p.across = cut:GetCross(normal):GetNormalized()
	p.burst = (normal + UP * 0.35):GetNormalized()
	p.element = element or nil
	p.hot = element or p.hot
	return clips.Play("jrpg_" .. kind, p)
end

return blade_effects
