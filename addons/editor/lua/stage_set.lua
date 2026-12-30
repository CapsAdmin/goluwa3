local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local Light = import("goluwa/entities/components/light.lua")
local pvars = import("goluwa/cli/pvars.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local exposure = import("goluwa/render3d/post/exposure.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
-- what is around the character on the stage (stage.lua) and what lights it. The world is only hidden, and everything that is changed is put
-- back by stage_set.Update(nil)
local stage_set = {}
local HIDER = "stage"
-- how far the paper of the backdrop is behind the character, in the size of the character
local BEHIND = 2.8
local RAIN = "r_feature_precipitation"
-- meters a second, ten meters up as all wind is. It is slower where a character is
stage_set.Winds = {still = 0, breeze = 5, strong = 12, storm = 22}
-- what the camera is set to with the lights of the stage, so that a dark background does not make them brighter. The grays of the color chart come out
-- as they are with it
local EXPOSURE = {
	["eye.enabled"] = false,
	["camera.mode"] = "manual",
	["camera.iso"] = 200,
	["camera.aperture"] = 4,
	["camera.shutter"] = 1 / 60,
	["camera.white_balance"] = 6500,
	["camera.white_balance_tint"] = 0,
}

-- turn is how far to the side of the front of the character it is, positive to the left of who looks at it, and up how high, in degrees.
-- Lux is what it gives where the character is
local function lamp(turn, up, lux, radius, color)
	return {
		Turn = turn,
		Up = up,
		Lux = lux,
		Radius = radius,
		Color = color or Color(1, 1, 1, 1),
	}
end

stage_set.Lights = {
	studio = {
		lamp(40, 32, 1300, 0.35),
		lamp(-50, 12, 420, 0.5),
		lamp(-150, 40, 1100, 0.15),
	},
	front = {lamp(20, 20, 750, 0.6), lamp(-20, 20, 750, 0.6)},
	side = {lamp(85, 15, 1500, 0.2), lamp(-60, 10, 70, 0.6)},
	above = {lamp(0, 65, 1600, 0.15), lamp(0, 5, 90, 0.6)},
	behind = {
		lamp(140, 30, 1800, 0.15),
		lamp(-140, 30, 1800, 0.15),
		lamp(0, 15, 130, 0.6),
	},
}
local DISTANCE = 3.2
local INNER, OUTER = 25, 58
local root, rig, backdrop
local hidden = {}
-- what was changed, by who changed it, as functions that put it back
local undo = {}
-- what the set is made for
local made = {}
local place_position
local place_yaw = 0

local function change(name, on, start)
	if on and not undo[name] then
		undo[name] = start()
	elseif not on and undo[name] then
		local restore = undo[name]
		undo[name] = nil
		restore()
	end
end

local function hide(entity)
	if hidden[entity] then return end

	hidden[entity] = {added = entity.visibility == nil}
	entity:EnsureComponent("visibility"):AddHider(HIDER)
end

local function update_hidden(on, player)
	if on then
		-- what the player holds is of the game as well
		for _, place in ipairs{"right", "left", "chest"} do
			local weapon = player.weapon_holder and player.weapon_holder:GetWeapon(place)

			if weapon then hide(weapon.Owner or weapon) end
		end

		for _, entity in ipairs(Entity.World:GetChildrenList()) do
			if
				entity:GetParent() == Entity.World and
				entity ~= player and
				entity ~= root and
				entity ~= weather.GetLight()
				and
				entity ~= weather.runoff_caster
			then
				hide(entity)
			end
		end

		return
	end

	for entity, info in pairs(hidden) do
		if entity:IsValid() and entity.visibility then
			entity.visibility:RemoveHider(HIDER)

			if info.added and entity.visibility.Visible then
				entity:RemoveComponent("visibility")
			end
		end
	end

	hidden = {}
end

local function start_exposure()
	local old = {}

	for key, value in pairs(EXPOSURE) do
		old[key] = exposure.Get(key)
		exposure.Set(key, value)
	end

	return function()
		for key, value in pairs(old) do
			exposure.Set(key, value)
		end
	end
end

-- nothing of the sky is left to light anything
local function start_dark()
	local enabled, intensity = atmosphere.enabled, atmosphere.GetEnvironmentMapIntensity()
	atmosphere.SetEnabled(false)
	atmosphere.SetEnvironmentMapIntensity(0)
	weather.UpdateSky()
	return function()
		atmosphere.SetEnabled(enabled)
		atmosphere.SetEnvironmentMapIntensity(intensity)
		weather.UpdateSky()
	end
end

local function start_no_ocean()
	local enabled = render3d.IsOceanEnabled()
	render3d.SetOceanEnabled(false)
	return function()
		render3d.SetOceanEnabled(enabled)
	end
end

local function start_no_rain()
	local enabled = pvars.Get(RAIN)
	pvars.Set(RAIN, false)
	return function()
		pvars.Set(RAIN, enabled)
	end
end

local function make_backdrop(color, scale)
	local entity = Entity.New{Name = "backdrop", Parent = root}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, BEHIND * scale))
	entity.transform:SetRotation(QuatDeg3(0, 180, 0))
	entity:AddComponent(
		"model",
		{
			ModelPath = "models/props/generators/backdrop_sweep.lua",
			ModelOptions = {
				width = 18 * scale,
				height = 9 * scale,
				length = 11 * scale,
				radius = 1.4 * scale,
				lift = 0,
			},
			MaterialOverridePath = "materials/props/studio_paper.lua",
			MaterialConfig = {Color = Color(color.r, color.g, color.b, 1), Roughness = 0.95},
		}
	)
	-- the sun can be behind it
	entity.visual:SetCastShadows(false)
	return entity
end

local function box(parent, name, position, size, color, roughness, metallic)
	local entity = Entity.New{Name = name, Parent = parent}
	entity:AddComponent("transform")
	entity.transform:SetPosition(position)
	entity:AddComponent(
		"model",
		{
			ModelPath = "models/box.lua",
			ModelOptions = {size = size},
			MaterialOverridePath = "materials/props/studio_object.lua",
			MaterialConfig = {
				Color = Color(color.r, color.g, color.b, 1),
				Roughness = roughness or 0.9,
				Metallic = metallic or 0,
			},
		}
	)
	return entity
end

-- the walls of a room are this far away, behind the lamps
local WIDE, HIGH, THICK = 3.6, 3.2, 0.15
local WOOD, WHITE, DARK = Color(0.23, 0.13, 0.07, 1),
Color(0.75, 0.75, 0.73, 1),
Color(0.03, 0.03, 0.03, 1)

-- everything in meters as for a person, the whole of it is made the size of the character. It is open to the front
local function make_room(color, scale, has_window, has_ceiling)
	local entity = Entity.New{Name = "room", Parent = root}
	entity:AddComponent("transform")
	entity.transform:SetScale(Vec3(scale, scale, scale))
	local depth = WIDE * 2
	box(entity, "floor", Vec3(0, -THICK / 2, 0), Vec3(depth, THICK, depth), WOOD, 0.45)
	box(entity, "back", Vec3(0, HIGH / 2, WIDE), Vec3(depth, HIGH, THICK), color)
	box(entity, "right", Vec3(-WIDE, HIGH / 2, 0), Vec3(THICK, HIGH, depth), color)
	box(
		entity,
		"skirting",
		Vec3(0, 0.05, WIDE - THICK / 2),
		Vec3(depth, 0.1, 0.03),
		WHITE,
		0.5
	)

	if has_ceiling then
		box(entity, "ceiling", Vec3(0, HIGH + THICK / 2, 0), Vec3(depth, THICK, depth), WHITE)
	end

	if has_window then
		local low, top, half = 0.8, 2.6, 1.3
		box(entity, "wall below", Vec3(WIDE, low / 2, 0), Vec3(THICK, low, depth), color)
		box(
			entity,
			"wall above",
			Vec3(WIDE, (HIGH + top) / 2, 0),
			Vec3(THICK, HIGH - top, depth),
			color
		)

		for side = -1, 1, 2 do
			box(
				entity,
				"wall beside",
				Vec3(WIDE, (low + top) / 2, side * (WIDE + half) / 2),
				Vec3(THICK, top - low, WIDE - half),
				color
			)
		end

		for i = -1, 1 do
			box(
				entity,
				"bar",
				Vec3(WIDE, (low + top) / 2, i * half),
				Vec3(0.06, top - low, 0.05),
				WHITE,
				0.5
			)
		end

		for _, y in ipairs{low, (low + top) / 2, top} do
			box(entity, "bar", Vec3(WIDE, y, 0), Vec3(0.06, 0.05, half * 2), WHITE, 0.5)
		end

		return entity
	end

	box(entity, "left", Vec3(WIDE, HIGH / 2, 0), Vec3(THICK, HIGH, depth), color)

	-- who looks from the front sees the back in them
	for side = -1, 1, 2 do
		local stand = Entity.New{Name = "mirror", Parent = entity}
		stand:AddComponent("transform")
		stand.transform:SetPosition(Vec3(side * 1.55, 1.12, 1.8))
		stand.transform:SetRotation(QuatDeg3(0, side * 29, 0))
		box(stand, "frame", Vec3(0, 0, 0.03), Vec3(1.18, 2.18, 0.04), DARK, 0.4)
		box(
			stand,
			"glass",
			Vec3(0, 0, 0),
			Vec3(1.1, 2.1, 0.01),
			Color(0.95, 0.95, 0.95, 1),
			0.01,
			1
		)
	end

	return entity
end

local function make_ball(entity, y, color, roughness, metallic)
	local ball = Entity.New{Name = "ball", Parent = entity}
	ball:AddComponent("transform")
	ball.transform:SetPosition(Vec3(0.62, y, 0))
	ball:AddComponent(
		"model",
		{
			ModelPath = "models/sphere.lua",
			ModelOptions = {radius = 0.1, segments = 64, rings = 32},
			MaterialOverridePath = "materials/props/studio_object.lua",
			MaterialConfig = {Color = color, Roughness = roughness, Metallic = metallic},
		}
	)
end

local RULER_HEIGHT, RULER_STEP, RULER_X, RULER_Z = 2.2, 0.1, -0.95, 0.1
-- what there is to compare the character with
local references = {
	Balls = function(entity)
		make_ball(entity, 1.62, Color(0.18, 0.18, 0.18, 1), 0.9, 0)
		make_ball(entity, 1.36, Color(0.95, 0.95, 0.95, 1), 0.02, 1)
	end,
	Chart = function(entity)
		local chart = Entity.New{
			Name = "chart",
			Parent = entity,
			prefab = {Path = "studio/color_chart", Inputs = {Height = 1.5}},
		}
		chart.transform:SetPosition(Vec3(-0.62, 0, 0))
	end,
	Ruler = function(entity)
		for i = 0, RULER_HEIGHT / RULER_STEP - 1 do
			box(
				entity,
				"ruler",
				Vec3(RULER_X, (i + 0.5) * RULER_STEP, RULER_Z),
				Vec3(0.07, RULER_STEP, 0.02),
				i % 2 == 0 and WHITE or DARK,
				0.8
			)
		end
	end,
}
stage_set.References = {"Balls", "Chart", "Ruler"}
local made_references = {}

-- calls draw with the text and the place in the world of what is written next to the ruler, in centimeters of a person
function stage_set.EachMark(draw)
	local entity = made_references.Ruler

	if not (entity and entity:IsValid()) then return end

	local world = entity.transform:GetWorldMatrix()

	for centimeters = 20, RULER_HEIGHT * 100, 20 do
		draw(
			tostring(centimeters),
			world:TransformVector(Vec3(RULER_X - 0.06, centimeters / 100, RULER_Z))
		)
	end
end

local function make_lights(name, power, scale)
	local entity = Entity.New{Name = "lights", Parent = root}
	entity:AddComponent("transform")
	local target = Vec3(0, 1.25, 0) * scale
	local distance = DISTANCE * scale

	for i, info in ipairs(stage_set.Lights[name]) do
		local turn, up = math.rad(info.Turn), math.rad(info.Up)
		local light = Entity.New{Name = "light " .. i, Parent = entity}
		light:AddComponent("transform")
		-- the front is at -z and the left of who looks from there at +x
		local way = Vec3(math.sin(turn) * math.cos(up), math.sin(up), -math.cos(turn) * math.cos(up))
		light.transform:SetPosition(target + way * distance)
		light.transform:SetRotation(QuatDeg3(0, math.deg(math.atan2(way.x, way.z)), 0) * QuatDeg3(-info.Up, 0, 0))
		light:AddComponent(
			"light_spot",
			{
				Color = info.Color,
				InnerCone = INNER,
				OuterCone = OUTER,
				SourceRadius = info.Radius * scale,
			}
		)
		light.light_spot:SetLumen(info.Lux * power * distance ^ 2 * light.light_spot:GetEmissionSolidAngle())
	end

	return entity
end

-- how large a meter of a person is in the world for this character
function stage_set.GetScale(player, body)
	return import("lua/character_scale.lua").Get(player) * body.transform:GetScale().y * 0.75
end

-- wanted is nil for the world as it is, or {Place = "world", "empty", "backdrop", "fitting" or "window", Light = "world" or a name of stage_set.Lights, Turn = in
-- degrees, Power, Color, Balls, Chart and Ruler for those things next to the character, Wind = "world" or a name of stage_set.Winds, WindFrom = how many degrees from the front it comes,
-- Spin = how far all of it is turned around it}. body is the entity of the model of the character, player the one it belongs to
function stage_set.Update(wanted, player, body)
	if wanted and not (body and body:IsValid() and player and player:IsValid()) then
		wanted = nil
	end

	local place = wanted and wanted.Place or "world"
	local light = wanted and wanted.Light or "world"
	local is_away, is_lit = place ~= "world", light ~= "world"
	local has_references = false

	for _, name in ipairs(stage_set.References) do
		has_references = has_references or wanted ~= nil and wanted[name]
	end

	local wind = wanted and stage_set.Winds[wanted.Wind]

	if is_away or is_lit or has_references or wind then
		local position = body.transform:GetWorldPosition()

		if not (root and root:IsValid()) then
			root = Entity.New{Name = "stage", Parent = Entity.World}
			root:AddComponent("transform")
			made, place_position, made_references = {}, nil, {}
		end

		-- the character can be moved, or turned by who plays it, but the set does not go along with every sway
		if not place_position or (place_position - position):GetLength() > 0.3 then
			local forward = body.transform:GetWorldMatrix():GetRotation():GetForward()
			place_position = position:Copy()
			root.transform:SetPosition(place_position)
			place_yaw = math.deg(math.atan2(-forward.x, -forward.z))
		end

		root.transform:SetRotation(QuatDeg3(0, place_yaw + (wanted.Spin or 0), 0))
		local scale = stage_set.GetScale(player, body)
		local color = wanted.Color
		local color_key = color.r .. " " .. color.g .. " " .. color.b
		local backdrop_key = is_away and
			place ~= "empty" and
			table.concat({place, color_key, scale, tostring(is_lit)}, " ") or
			false
		local light_key = is_lit and light .. " " .. wanted.Power .. " " .. scale or false

		if made.backdrop ~= backdrop_key then
			made.backdrop = backdrop_key

			if backdrop then backdrop:Remove() end

			backdrop = backdrop_key and
				(
					place == "backdrop" and
					make_backdrop(color, scale) or
					-- the lamps are higher than a ceiling
					make_room(color, scale, place == "window", place == "window" and not is_lit)
				)
				or
				nil
		end

		if made.light ~= light_key then
			made.light = light_key

			if rig then rig:Remove() end

			rig = light_key and make_lights(light, wanted.Power, scale) or nil
		end

		if rig then rig.transform:SetRotation(QuatDeg3(0, wanted.Turn, 0)) end

		for _, name in ipairs(stage_set.References) do
			local key = wanted[name] and scale or false

			if made[name] ~= key then
				made[name] = key

				if made_references[name] then made_references[name]:Remove() end

				made_references[name] = nil

				if key then
					local entity = Entity.New{Name = name:lower(), Parent = root}
					entity:AddComponent("transform")
					entity.transform:SetScale(Vec3(scale, scale, scale))
					made_references[name] = entity
					references[name](entity)
				end
			end
		end
	elseif root then
		if root:IsValid() then root:Remove() end

		root, rig, backdrop, made_references = nil, nil, nil, {}
	end

	update_hidden(is_away, player)
	Light.SetOnly(is_lit and root or nil)
	-- around the paper it is as dark as where no lamp reaches
	atmosphere.SetBackground(
		(
				place == "empty" or
				place == "fitting"
			)
			and
			wanted.Color or
			place == "backdrop" and
			wanted.Color * 0.1 or
			nil
	)

	if wind then
		-- as the lamps, but with the character and not with what turns around it
		local turn = math.rad(wanted.WindFrom)
		local from = QuatDeg3(0, place_yaw, 0):VecMul(Vec3(math.sin(turn), 0, -math.cos(turn)))
		atmosphere.HoldWind(from * -wind)
	else
		atmosphere.HoldWind(nil)
	end

	change("exposure", is_lit, start_exposure)
	change("dark", is_lit, start_dark)
	change("ocean", is_away, start_no_ocean)
	change("rain", is_away, start_no_rain)
	weather.SetSunTurn(not is_lit and wanted and wanted.Turn or 0)
end

function stage_set.GetRoot()
	return root
end

return stage_set
