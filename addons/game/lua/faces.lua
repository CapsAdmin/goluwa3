local source_flexes = import("lua/body/source_flexes.lua")
local faces = {}
faces.Presets = {
	neutral = {Scale = 1, Flex = {}},
	indifferent = {
		Scale = 2,
		Flex = {
			right_lid_raiser = 0.02,
			left_lid_raiser = 1,
			right_lid_tightener = 0.98,
			left_lid_tightener = 0.59,
			right_lid_droop = 0.6,
			left_lid_droop = 0.89,
			right_lid_closer = 0.36,
			left_lid_closer = 0.53,
			half_closed = 0.76,
			right_inner_raiser = 0.19,
			left_inner_raiser = 0.94,
			right_outer_raiser = 0.1,
			left_outer_raiser = 0.87,
			right_lowerer = 0.39,
			left_lowerer = 0.03,
			right_cheek_raiser = 0.13,
			left_cheek_raiser = 0.41,
			wrinkler = 0.14,
			dilator = 0.45,
			right_upper_raiser = 0.73,
			left_upper_raiser = 0.64,
			right_corner_puller = 0.57,
			left_corner_puller = 0.36,
			right_corner_depressor = 1,
			left_corner_depressor = 0.18,
			chin_raiser = 0.48,
			right_part = 0.22,
			left_part = 0.3,
			right_puckerer = 0.97,
			left_puckerer = 0.04,
			right_funneler = 0.22,
			left_funneler = 0.15,
			right_stretcher = 0.08,
			left_stretcher = 0.16,
			bite = 0.07,
			presser = 1,
			tightener = 0.3,
			jaw_clencher = 0.05,
			jaw_drop = 0.03,
			right_mouth_drop = 0.54,
			left_mouth_drop = 0.33,
			smile = 0.68,
			lower_lip = 0.5,
		},
	},
	annoyed = {
		Scale = 2,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_lid_closer = 0.2,
			left_lid_closer = 0.23,
			right_inner_raiser = 0.49,
			left_inner_raiser = 0.2,
			right_outer_raiser = 0.31,
			left_outer_raiser = 0.96,
			right_lowerer = 0.9,
			left_lowerer = 0.77,
			right_cheek_raiser = 0.97,
			left_cheek_raiser = 0.29,
			wrinkler = 0.37,
			dilator = 0.51,
			right_upper_raiser = 0.53,
			left_upper_raiser = 0.34,
			right_corner_puller = 0.61,
			left_corner_puller = 0.44,
			right_corner_depressor = 0.79,
			left_corner_depressor = 0.75,
			chin_raiser = 0.05,
			right_part = 0.1,
			left_part = 0.84,
			right_puckerer = 0.03,
			left_puckerer = 0.91,
			right_funneler = 0.69,
			left_funneler = 0.01,
			right_stretcher = 0.73,
			left_stretcher = 0.67,
			bite = 0.93,
			presser = 0.85,
			jaw_clencher = 0.68,
			jaw_drop = 0.15,
			right_mouth_drop = 0.11,
			left_mouth_drop = 0.88,
			smile = 0.6,
			lower_lip = 0.79,
		},
	},
	blowing = {
		Scale = 1,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_lid_droop = 1,
			left_lid_droop = 1,
			right_lid_closer = 1,
			left_lid_closer = 1,
			half_closed = 1,
			right_inner_raiser = 0.03,
			left_inner_raiser = 0.04,
			right_upper_raiser = 1,
			left_upper_raiser = 1,
			right_corner_puller = 0.46,
			left_corner_puller = 0.47,
			right_corner_depressor = 0.37,
			left_corner_depressor = 0.87,
			right_part = 0.11,
			left_part = 0.1,
			right_puckerer = 0.13,
			left_puckerer = 0.12,
			right_funneler = 0.89,
			left_funneler = 0.78,
			right_stretcher = 0.71,
			left_stretcher = 0.95,
			bite = 1,
			presser = 1,
			tightener = 1,
			jaw_drop = 0.8,
			left_mouth_drop = 1,
			smile = 0.23,
			lower_lip = 0.75,
		},
	},
	sorry = {
		Scale = 1,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_inner_raiser = 1,
			left_inner_raiser = 1,
			wrinkler = 0.47,
			right_corner_depressor = 1,
			left_corner_depressor = 1,
			chin_raiser = 0.99,
			left_part = 0.54,
			right_puckerer = 1,
			left_puckerer = 1,
			left_stretcher = 1,
			bite = 1,
			jaw_clencher = 1,
			right_mouth_drop = 1,
			left_mouth_drop = 1,
		},
	},
	joker = {
		Scale = 7.24,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_lid_tightener = 1,
			left_lid_tightener = 1,
			right_lid_droop = 1,
			left_lid_droop = 1,
			right_outer_raiser = 0.66,
			left_outer_raiser = 0.49,
			dilator = 1,
			right_upper_raiser = 1,
			left_upper_raiser = 1,
			right_corner_puller = 1,
			left_corner_puller = 1,
			right_part = 1,
			left_part = 1,
			right_funneler = 1,
			left_funneler = 1,
			right_stretcher = 1,
			left_stretcher = 1,
			right_mouth_drop = 1,
			smile = 0.63,
		},
	},
	happy = {
		Scale = 2.4,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_lid_droop = 0.65,
			left_lid_droop = 0.43,
			right_inner_raiser = 0.65,
			left_inner_raiser = 0.68,
			right_lowerer = 0.48,
			left_lowerer = 0.46,
			right_cheek_raiser = 0.14,
			left_cheek_raiser = 0.37,
			wrinkler = 0.91,
			dilator = 0.17,
			right_corner_puller = 1,
			left_corner_puller = 1,
			right_corner_depressor = 0.79,
			left_corner_depressor = 0.78,
			right_part = 1,
			left_part = 1,
			right_stretcher = 1,
			left_stretcher = 1,
			jaw_clencher = 1,
			jaw_drop = 0.44,
			smile = 0.75,
			lower_lip = 0.14,
		},
	},
	disbelief = {
		Scale = 2.4,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_inner_raiser = 1,
			left_inner_raiser = 1,
			right_outer_raiser = 0.58,
			left_outer_raiser = 0.56,
			right_corner_puller = 1,
			left_corner_puller = 1,
			right_corner_depressor = 1,
			left_corner_depressor = 1,
			right_part = 1,
			left_part = 1,
			right_stretcher = 1,
			left_stretcher = 1,
			jaw_clencher = 1,
			jaw_drop = 1,
			right_mouth_drop = 1,
			left_mouth_drop = 1,
		},
	},
	grin = {
		Scale = 2,
		Flex = {
			right_upper_raiser = 1,
			left_upper_raiser = 1,
			right_corner_puller = 1,
			left_corner_puller = 1,
			right_part = 1,
			left_part = 1,
			right_stretcher = 1,
			left_stretcher = 1,
			jaw_drop = 1,
			smile = 1,
			lower_lip = 1,
		},
	},
	smile = {
		Scale = 2,
		Flex = {
			right_upper_raiser = 1,
			left_upper_raiser = 1,
			right_corner_puller = 1,
			left_corner_puller = 1,
			right_part = 0.6,
			left_part = 0.4,
			right_stretcher = 1,
			left_stretcher = 1,
			right_mouth_drop = 1,
			left_mouth_drop = 1,
		},
	},
	sad = {
		Scale = 2,
		Flex = {
			right_inner_raiser = 1,
			left_inner_raiser = 1,
			right_corner_depressor = 1,
			left_corner_depressor = 1,
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			chin_raiser = 0.5,
		},
	},
	fury = {
		Scale = 2,
		Flex = {
			right_lid_tightener = 0.7,
			left_lid_tightener = 0.7,
			right_lowerer = 1,
			left_lowerer = 1,
			wrinkler = 0.8,
			dilator = 0.6,
			right_upper_raiser = 1,
			left_upper_raiser = 1,
			right_corner_depressor = 0.3,
			left_corner_depressor = 0.3,
			right_part = 1,
			left_part = 1,
			right_stretcher = 0.8,
			left_stretcher = 0.8,
			jaw_drop = 0.75,
			right_mouth_drop = 0.6,
			left_mouth_drop = 0.6,
		},
	},
	determined = {
		Scale = 1.8,
		Flex = {
			right_lid_tightener = 0.6,
			left_lid_tightener = 0.6,
			right_lowerer = 0.7,
			left_lowerer = 0.7,
			right_corner_depressor = 0.2,
			left_corner_depressor = 0.2,
			chin_raiser = 0.4,
			presser = 0.5,
			tightener = 0.4,
			jaw_clencher = 1,
		},
	},
	smirk = {
		Scale = 2,
		Flex = {
			right_lid_tightener = 0.3,
			left_lid_tightener = 0.3,
			right_outer_raiser = 0.4,
			left_lowerer = 0.4,
			right_cheek_raiser = 0.5,
			right_corner_puller = 1,
			presser = 0.3,
			smile = 0.3,
		},
	},
	pain = {
		Scale = 1.7,
		Flex = {
			right_lid_closer = 0.35,
			left_lid_closer = 0.35,
			right_lid_tightener = 0.6,
			left_lid_tightener = 0.6,
			right_inner_raiser = 1,
			left_inner_raiser = 1,
			right_lowerer = 0.5,
			left_lowerer = 0.5,
			right_cheek_raiser = 0.8,
			left_cheek_raiser = 0.8,
			wrinkler = 1,
			right_upper_raiser = 0.8,
			left_upper_raiser = 0.8,
			right_corner_depressor = 0.5,
			left_corner_depressor = 0.5,
			right_part = 0.7,
			left_part = 0.7,
			right_stretcher = 1,
			left_stretcher = 1,
			jaw_drop = 0.25,
		},
	},
	shock = {
		Scale = 2,
		Flex = {
			right_lid_raiser = 1,
			left_lid_raiser = 1,
			right_inner_raiser = 1,
			left_inner_raiser = 1,
			right_outer_raiser = 1,
			left_outer_raiser = 1,
			dilator = 0.5,
			right_part = 1,
			left_part = 1,
			right_stretcher = 0.6,
			left_stretcher = 0.6,
			jaw_drop = 0.7,
			right_mouth_drop = 0.4,
			left_mouth_drop = 0.4,
		},
	},
	dead = {
		Scale = 1,
		Flex = {
			right_lid_droop = 1,
			left_lid_droop = 1,
			half_closed = 0.7,
			right_part = 0.5,
			left_part = 0.5,
			jaw_drop = 0.4,
		},
	},
}

function faces.Sample(keys, phase)
	local attacker, victim

	for i = 1, #keys do
		local key = keys[i]

		if key[1] > phase then break end

		attacker = key[2] or attacker
		victim = key.victim or victim
	end

	return attacker, victim
end

function faces.GetRig(entity)
	local animator = entity.animator
	local rig = animator and animator:GetRig()

	if rig and rig.skeleton.Flex then return rig end

	local avatar = entity.player_avatar
	rig = avatar and avatar:GetEyeRig()

	if rig and rig.skeleton.Flex then return rig end
end

-- what a feeling does to a face at its strongest, for somebody who is not in the middle of a move. Brows and mouth can go
-- past 1 to be seen from some way off, the eyelids can not without coming off the eyes
faces.Feelings = {
	Anger = {
		right_lid_tightener = 0.7,
		left_lid_tightener = 0.7,
		right_lowerer = 1.7,
		left_lowerer = 1.7,
		wrinkler = 1.2,
		dilator = 0.9,
		right_upper_raiser = 0.7,
		left_upper_raiser = 0.7,
		right_corner_depressor = 0.9,
		left_corner_depressor = 0.9,
		chin_raiser = 0.4,
		presser = 0.8,
		jaw_clencher = 0.7,
	},
	Fear = {
		right_lid_raiser = 1,
		left_lid_raiser = 1,
		right_inner_raiser = 1.7,
		left_inner_raiser = 1.7,
		right_outer_raiser = 0.8,
		left_outer_raiser = 0.8,
		right_lowerer = 0.6,
		left_lowerer = 0.6,
		dilator = 0.6,
		right_stretcher = 1.5,
		left_stretcher = 1.5,
		right_corner_depressor = 0.6,
		left_corner_depressor = 0.6,
		right_part = 1,
		left_part = 1,
		jaw_drop = 0.5,
	},
	-- not a feeling, but it is on the face in the same way: light in the eyes, see lua/glare.lua
	Glare = {
		right_lid_tightener = 0.8,
		left_lid_tightener = 0.8,
		right_cheek_raiser = 1.2,
		left_cheek_raiser = 1.2,
		right_lowerer = 0.8,
		left_lowerer = 0.8,
		wrinkler = 0.6,
		right_upper_raiser = 0.35,
		left_upper_raiser = 0.35,
	},
	-- for who it follows
	Loyalty = {
		right_corner_puller = 0.8,
		left_corner_puller = 0.8,
		right_cheek_raiser = 0.5,
		left_cheek_raiser = 0.5,
		smile = 0.35,
	},
}

do
	-- a scare is on the face at once and stays there for a while after it is over
	local RISE, FALL = 7, 0.5
	local GLARE_RISE, GLARE_FALL = 14, 2
	local STEPS = 50
	local states = table.weak("k")

	local function step(state, name, target, dt, rise, fall)
		local level = state[name] or 0
		level = level + (
				target - level
			) * (
				1 - math.exp(-dt * (target > level and (rise or RISE) or (fall or FALL)))
			)
		state[name] = level
		return math.floor(level * STEPS + 0.5) / STEPS
	end

	-- the face an npc has from what it feels and the light in its eyes, by flex controller, or nil. It is another table each time it changes
	function faces.GetFeeling(agent, dt, glare)
		local state = states[agent]

		if not state then
			state = {}
			states[agent] = state
		end

		local anger = step(state, "anger", agent.Anger, dt)
		local fear = step(state, "fear", agent.Fear, dt)
		local fond = step(state, "fond", agent.Following:IsValid() and agent.Loyalty or 0, dt)
		local blinded = step(state, "glare", glare or 0, dt, GLARE_RISE, GLARE_FALL)
		fond = fond * (1 - math.max(anger, fear))

		if
			state.shown_anger ~= anger or
			state.shown_fear ~= fear or
			state.shown_fond ~= fond or
			state.shown_glare ~= blinded
		then
			state.shown_anger, state.shown_fear, state.shown_fond, state.shown_glare = anger, fear, fond, blinded
			local flexes

			for name, level in pairs{Anger = anger, Fear = fear, Loyalty = fond, Glare = blinded} do
				if level > 0 then
					flexes = flexes or {}

					for controller, value in pairs(faces.Feelings[name]) do
						flexes[controller] = math.max(flexes[controller] or 0, value * level)
					end
				end
			end

			-- wide eyes do not stay wide in the light
			if flexes and flexes.right_lid_raiser then
				flexes.right_lid_raiser = flexes.right_lid_raiser * (1 - blinded)
				flexes.left_lid_raiser = flexes.left_lid_raiser * (1 - blinded)
			end

			state.flexes = flexes
		end

		return state.flexes
	end
end

do
	local states = table.weak("k")

	-- with an amount, that much of the expression is shown without the preset's exaggeration, which is for fights and
	-- pushes the eyelids off the eyes. mouth is a shape by flex controller that replaces the expression's own mouth.
	-- feeling is what faces.GetFeeling has, it is under an expression with an amount and hidden by one without
	function faces.Show(rig, name, amount, mouth, feeling)
		if rig:IsHeld() then return end

		if name and not amount then feeling = nil end

		local state = states[rig]

		if not state then
			state = {shown = {}, next = {}, sliders = {}}
			states[rig] = state
		end

		if
			state.name == name and
			state.amount == amount and
			state.feeling == feeling and
			not mouth and
			not state.speaking
		then
			return
		end

		local preset = faces.Presets[name or "neutral"]
		local scale = amount and 1 or preset.Scale
		local strength = amount or 1
		local flexes, shown = state.next, state.shown
		table.clear(flexes)

		for controller, value in pairs(preset.Flex) do
			flexes[controller] = value * strength
		end

		if feeling then
			for controller, value in pairs(feeling) do
				flexes[controller] = math.max(flexes[controller] or 0, value)
			end
		end

		if mouth then
			for controller, value in pairs(mouth) do
				flexes[controller] = value / scale
			end
		end

		if source_flexes.IsFor(rig) then
			flexes, state.sliders = state.sliders, flexes
			table.clear(flexes)
			source_flexes.Translate(state.sliders, flexes)
		end

		if rig:GetFlexScale() ~= scale then rig:SetFlexScale(scale) end

		for controller in pairs(shown) do
			if not flexes[controller] and rig:HasFlex(controller) then
				rig:SetFlex(controller, 0)
			end
		end

		for controller, value in pairs(flexes) do
			if rig:HasFlex(controller) then rig:SetFlex(controller, value) end
		end

		state.shown, state.next = flexes, shown
		state.name = name
		state.amount = amount
		state.feeling = feeling
		state.speaking = mouth
	end
end

return faces
