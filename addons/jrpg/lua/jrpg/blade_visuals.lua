local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local water = import("goluwa/render3d/water/impacts.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local prefab = import("goluwa/entities/prefab.lua")
local actors = import("lua/actors.lua")
local sounds = import("lua/sounds.lua")
local movesets = import("lua/movesets.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local EnergyGlow = import("lua/jrpg/energy_glow.lua")
local blade_effects = import("lua/jrpg/blade_effects.lua")
local blade_sounds = import("lua/jrpg/blade_sounds.lua")
local frozen_ghosts = import("lua/jrpg/frozen_ghosts.lua")
local magic_visuals = import("lua/jrpg/magic_visuals.lua")
local spells = import("lua/jrpg/spells.lua")
-- what a melee weapon looks and sounds like while it is held, sheathed and swung: the glow of its energy, the ribbon behind
-- the blade, the side of the blade that leads and the effects its moves ask for
local BladeVisuals = {}
BladeVisuals.__index = BladeVisuals
local ROLL_AXIS = Vec3(0, 0, 1)
local TRAIL_RELEASE = 0.05
local SWING_SPL = 96
-- seconds before a hit that its swing is loudest
local SWING_AHEAD = 0.03
local EDGE_SPEED = 7
local EDGE_RATE = 26
local EDGE_RETURN_RATE = 7
local GLOW_SHEATHED = 0.02
local GLOW_IDLE = 0.03
local GLOW_MOVE = 0.035
local GLOW_SWING = 0.06
local GLOW_CHARGE = 0.3
local TWO_PI = math.pi * 2
-- a blade swung through water splashes every so many metres that it cuts
local WATER_SPACING = 0.35
local WATER_SPEED = 3
local WATER_STEP = 0.25
-- a dash shows its way once the holder went this many metres. after this many seconds a smaller step has to do, or the
-- way it faces
local DASH_TRAVEL = 0.15
local DASH_TRAVEL_LEAST = 0.03
local DASH_WAIT = 0.1
local JUMP_FRAMES = 2
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
-- how hard the element on a blade burns
local HEAT_IDLE = 0.4
local HEAT_MOVE = 1
local HEAT_CHARGE = 2
-- what a blade without an element leaves in the air is steel with a trace of the color of its weapon
local STEEL = Color(0.8, 0.88, 1, 1)
local TRACE = 0.3

function BladeVisuals.New(script)
	return setmetatable(
		{
			script = script,
			-- the moves of a weapon with sounds of its own are silent too
			look = {
				Size = script.EffectSize,
				Volume = #script.SwingSounds > 0 and 0 or 1,
				Pitch = script.SwingPitch ^ 0.35,
			},
			base = Vec3(),
			tip = Vec3(),
			head = Vec3(),
			center = Vec3(),
			last_center = Vec3(),
			last_tip = Vec3(),
			last_cut = Vec3(),
			velocity = Vec3(),
			roll = 0,
			glow = EnergyGlow.New(script.Owner.prefab),
			phase = 0,
			next_effect = 1,
			next_swing = 1,
			jumps = 0,
			jumping = 0,
		},
		BladeVisuals
	)
end

function BladeVisuals:UpdateColor()
	local script = self.script
	local attributes = script.Owner.weapon.Attributes

	if self.attributes == attributes then return end

	self.attributes = attributes
	local look = self.look
	look.Color = STEEL:GetLerped(TRACE, script.TrailColor)
	look.EndColor = STEEL:GetLerped(TRACE, script.TrailEndColor)
	look.Trail = "blade_trail"
	look.Clips = blade_effects.SteelClips
	look.SwingSound = nil
	self:EndElement()
	self.element_clip = nil
	local energy_color = script.TrailColor

	if #attributes > 0 then
		local definition = damage_types.Get(attributes[1])
		look.Color = damage_types.MixColor(attributes)
		look.EndColor = definition.EndColor or look.Color
		look.SwingSound = definition.SwingSound

		if definition.Clips then
			look.Trail = definition.Clips.Trail
			look.Clips = definition.Clips
			self.element_clip = definition.Clips.Blade
		end

		energy_color = look.Color
	end

	if script.Focus then
		if self.focus then self.focus:Remove() end

		self.focus = magic_visuals.NewHeld(attributes[1] or "generic")
		self.element_clip = nil
	end

	self.glow:SetColor(energy_color, #attributes > 0)
end

-- the hand holds the blade one way through a whole move, so the blade turns in the grip to meet what it is swung at with its edge
function BladeVisuals:UpdateEdge(dt, moving)
	local tip, last, velocity = self.tip, self.last_tip, self.velocity
	velocity:Set((tip.x - last.x) / dt, (tip.y - last.y) / dt, (tip.z - last.z) / dt)
	last:Set(tip.x, tip.y, tip.z)

	if self.script.EdgeCount == 0 or not moving and self.roll == 0 then return end

	local target, rate = 0, EDGE_RETURN_RATE
	local instance = self.script.Owner.prefab

	if moving then
		local to_local = instance:GetNode("sword").transform:GetWorldRotation():GetConjugated()
		local along = to_local:VecMul(velocity)
		local speed = math.sqrt(along.x * along.x + along.y * along.y)
		target = self.roll

		if speed > EDGE_SPEED then
			target = math.atan2(-along.y, -along.x)
			rate = EDGE_RATE

			if self.script.EdgeCount == 2 then
				target = target - math.pi * math.floor(target / math.pi + 0.5)
			end
		end
	end

	local turn = TWO_PI / self.script.EdgeCount
	local difference = target - self.roll
	difference = difference - turn * math.floor(difference / turn + 0.5)
	self.roll = self.roll + difference * (1 - math.exp(-rate * dt))
	self.roll = self.roll - turn * math.floor(self.roll / turn + 0.5)

	if not moving and math.abs(self.roll) < 0.01 then self.roll = 0 end

	prefab.Suppress()
	instance:GetNode("grip_shift").transform:SetRotation(QuatFromAxis(self.roll, ROLL_AXIS))
	prefab.Unsuppress()
end

-- the way the holder went since it was at from, or nil when it hardly moved
local function get_travel(from, to, least)
	local x, z = to.x - from.x, to.z - from.z

	if x * x + z * z < least * least then return end

	return Vec3(x, 0, z)
end

-- a jump is not a way it goes. What is drawn gets there a frame later, or after a hitstop
function BladeVisuals:UpdateJump(pose)
	if not pose then return end

	local jumps = pose:GetJumps()

	if jumps ~= self.jumps then
		self.jumps = jumps
		self.jumping = JUMP_FRAMES
	end

	if self.jumping == 0 then return end

	if not pose:IsFrozen() then self.jumping = self.jumping - 1 end

	self.last_center:Set(self.center.x, self.center.y, self.center.z)

	if self.dash then self.dash.From = self.center:Copy() end
end

-- a dash is drawn along the way it goes, which is known as soon as the holder is on its way
function BladeVisuals:UpdateDash(holder, move, phase)
	local dash = self.dash

	if not dash then return end

	local way = get_travel(dash.From, self.center, DASH_TRAVEL)

	if not way then
		if (phase - dash.Effect[1]) * move.Duration < DASH_WAIT then return end

		way = get_travel(dash.From, self.center, DASH_TRAVEL_LEAST)
	end

	self.dash = nil
	blade_effects.PlayMove(dash.Effect, self.look, holder, self.tip, way)
end

function BladeVisuals:UpdateEffects(holder, name, phase, rewinding)
	if name ~= self.action or name and phase < self.phase - 0.1 then
		self.next_effect = 1
		self.dash = nil

		if self.charge then
			if name ~= self.action then self.charge:Stop() end

			self.charge = nil
		end
	end

	self.action = name
	self.phase = phase or 0

	if not name then return end

	local move = movesets.GetMove(name)
	local list = move and move.Effects

	if move and move.Ghosts and move.Ghosts[1] then
		frozen_ghosts.Watch(holder, self.look.Color)
	end

	if not list or rewinding then return end

	while list[self.next_effect] and list[self.next_effect][1] <= phase do
		local effect = list[self.next_effect]
		self.next_effect = self.next_effect + 1

		if effect[2] == "dash" then
			self.dash = {Effect = effect, From = self.last_center:Copy()}
		else
			local clip = blade_effects.PlayMove(effect, self.look, holder, self.tip)

			if effect[2] == "charge" then self.charge = clip end
		end
	end

	self:UpdateDash(holder, move, phase)
end

-- a swing is loudest just before it hits, so its sound starts as long before that as it takes to get there
function BladeVisuals:UpdateSwingSounds(name, phase, rewinding)
	if name ~= self.action or name and phase < self.phase - 0.1 then
		self.next_swing = 1
	end

	local move = name and movesets.GetMove(name)

	-- a staff is silent until the spell leaves it
	if not move or rewinding or self.focus then return end

	local own = self.script.SwingSounds
	local sound, element = "swing_" .. self.script.Sound, self.look.SwingSound
	local lead = 0

	if #own > 0 then
		for _, path in ipairs(own) do
			lead = math.max(lead, sounds.GetPeakTime(path))
		end
	else
		lead = blade_sounds.GetPeakTime(sound)

		if element then lead = math.max(lead, blade_sounds.GetPeakTime(element)) end
	end

	while move.Events[self.next_swing] do
		local swing = move.Events[self.next_swing]
		local left = (swing.At - phase) * move.Duration - SWING_AHEAD

		if swing.Swing and left > lead then return end

		self.next_swing = self.next_swing + 1

		if swing.Swing then
			left = math.max(left, 0)
			local power = 0.2 * math.min(swing.Damage or 1, 2)

			if #own > 0 then
				sounds.PlayAhead(
					own[math.random(#own)],
					left,
					self.tip,
					sounds.SPLToVolume(SWING_SPL),
					math.randomf(0.94, 1.08)
				)
			else
				blade_sounds.Play(sound, self.tip, 0.4 + power, math.randomf(0.94, 1.08), left)

				if element then
					blade_sounds.Play(element, self.tip, 0.3 + power, math.randomf(0.9, 1.1), left)
				end
			end
		end
	end
end

function BladeVisuals:UpdateTrail(holder, swing)
	if swing ~= self.swing and self.trail then self:EndTrail() end

	self.swing = swing

	if not swing then return end

	if not self.trail then
		local look = self.look
		self.trail = clips.Play(
			"jrpg_" .. look.Trail,
			{
				color = look.Color,
				color_end = look.EndColor,
				power = math.clamp(0.75 + 0.25 * (swing.Damage or 1), 0.8, 1.5),
				base = self.base:Copy(),
				tip = self.tip:Copy(),
				center = self.center:Copy(),
				position = self.tip:Copy(),
			}
		)
	end

	local params = self.trail.params
	params.base:Set(self.base.x, self.base.y, self.base.z)
	params.tip:Set(self.tip.x, self.tip.y, self.tip.z)
	params.center:Set(self.center.x, self.center.y, self.center.z)
	params.position:Set(self.tip.x, self.tip.y, self.tip.z)
end

-- the way it points
function BladeVisuals:GetAlong()
	return (self.tip - self.base):GetNormalized()
end

function BladeVisuals:EndTrail()
	self.trail:End(TRAIL_RELEASE)
	self.trail = nil
end

-- what the element does along the blade for as long as it is drawn
function BladeVisuals:UpdateElement(dt, heat, swinging)
	if not self.element_clip then return end

	if not heat then return self:EndElement() end

	if not self.element then
		self.element = clips.Play(
			"jrpg_" .. self.element_clip,
			{
				base = self.base,
				tip = self.tip,
				center = self.center,
				position = self.tip,
				color = self.look.Color,
				heat = heat,
				wind = 0,
			}
		)
	end

	local params = self.element.params
	params.heat = heat
	-- what winds around the blade would be drawn out into straight lines by a swing
	params.wind = math.clamp(params.wind + (swinging and -dt * 12 or dt * 2), 0, 1)
end

function BladeVisuals:EndElement()
	if not self.element then return end

	self.element:Stop()
	self.element = nil
end

-- the spell that hovers in the head of a staff, winds up as a move begins and leaves with what the move casts
function BladeVisuals:UpdateFocus(dt, holder, name, phase, rewinding, drawn)
	local focus = self.focus

	if not focus then return end

	local head = self.head
	head:Set(
		(self.base.x + self.tip.x) / 2,
		(self.base.y + self.tip.y) / 2,
		(self.base.z + self.tip.z) / 2
	)

	if drawn and not self.focused then focus:Wield(holder, head) end

	self.focused = drawn
	local move = drawn and name and not rewinding and movesets.GetMove(name)

	if not move then
		self.cast = nil
	else
		if self.cast ~= move or phase < self.cast_phase then
			self.cast = move
			self.next_cast = 1
			local first = movesets.GetEvent(move, "spell")

			if first and phase < first.At then
				focus:WindUp(
					head,
					(first.At - phase) * move.Duration / self.script.Owner.weapon.RateMultiplier
				)
			end
		end

		self.cast_phase = phase

		while move.Events[self.next_cast] and phase >= move.Events[self.next_cast].At do
			if move.Events[self.next_cast].Type == "spell" then
				local spell = spells.Get(move.Events[self.next_cast].Spell)
				focus:Release(
					holder,
					head,
					spell.Up and UP or spell.Down and DOWN or holder.character_pose.aim:GetForward()
				)
			end

			self.next_cast = self.next_cast + 1
		end

		if move.Channel and self.next_cast > 1 and phase <= move.Channel then
			focus:Burn()
		end
	end

	focus:Update(dt, head, drawn)
end

function BladeVisuals:UpdateWater(holder, swing)
	if not swing then
		self.cutting = false
		return
	end

	if self.velocity:GetLength() < WATER_SPEED then return end

	local base, tip = self.base, self.tip
	local x, y, z = water.FindCrossing(base.x, base.y, base.z, tip.x, tip.y, tip.z, WATER_STEP)

	if not x then return end

	local position = Vec3(x, y, z)

	if self.cutting and (position - self.last_cut):GetLength() < WATER_SPACING then
		return
	end

	self.cutting = true
	self.last_cut:Set(position.x, position.y, position.z)
	event.Call(
		"Impact",
		{
			Kind = "blade",
			Strength = self.look.Size,
			Entity = holder,
			Surface = "water",
			Position = position,
			Normal = UP,
			Force = self.velocity:Copy(),
		}
	)
end

function BladeVisuals:Update(dt, holder, name, phase, rewinding)
	local instance = self.script.Owner.prefab
	self.base:Set(instance:GetNode("blade_base").transform:GetWorldMatrix():GetTranslation())
	self.tip:Set(instance:GetNode("blade_tip").transform:GetWorldMatrix():GetTranslation())
	self:UpdateColor()
	local held = holder ~= nil
	local swing

	if held then
		local center = actors.GetCenter(holder)
		self.last_center:Set(self.center.x, self.center.y, self.center.z)
		self.center:Set(center.x, center.y, center.z)
		self:UpdateJump(holder.character_pose)
		local move = name and movesets.GetMove(name)
		swing = move and not rewinding and movesets.IsSwinging(move, phase) or nil
	end

	local drawn = held and not self.script.Owner.weapon:IsSheathed()

	if drawn and self.drawn == false then
		self.glow:Flash(GLOW_CHARGE)

		if not self.focus and #self.script.SwingSounds == 0 then
			blade_effects.Draw(self.look, holder, self.base, self.tip)
		end
	end

	self.drawn = drawn
	self:UpdateEdge(dt, held and name ~= nil)
	self:UpdateSwingSounds(name, phase, rewinding)
	self:UpdateEffects(holder, name, phase, rewinding)
	self:UpdateTrail(holder, swing)
	self:UpdateWater(holder, swing)
	self:UpdateFocus(dt, holder, name, phase, rewinding, drawn)
	self:UpdateElement(
		dt,
		drawn and (self.charge and HEAT_CHARGE or name and HEAT_MOVE or HEAT_IDLE) or nil,
		name ~= nil
	)
	self.glow:Update(
		dt,
		self.charge and
			GLOW_CHARGE or
			swing and
			GLOW_SWING or
			name and
			GLOW_MOVE or
			drawn and
			GLOW_IDLE or
			GLOW_SHEATHED
	)
end

function BladeVisuals:Remove()
	if self.trail then self.trail:Stop() end

	self:EndElement()

	if self.charge then self.charge:Stop() end

	if self.focus then self.focus:Remove() end
end

return BladeVisuals
