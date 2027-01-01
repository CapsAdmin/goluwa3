local ffi = require("ffi")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Entity = import("goluwa/entities/entity.lua")
local event = import("goluwa/event.lua")
local Rig = import("goluwa/render3d/animation/rig.lua")
local skinning = import("goluwa/render3d/animation/skinning.lua")
local Material = import("goluwa/render3d/material/material.lua")
local phantoms = import("goluwa/render3d/vfx/phantoms.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local animations = import("lua/animations.lua")
local movesets = import("lua/movesets.lua")
-- the see-through ghosts of a move: {from, to, Fade, Ease, Color, Brightness, Blur, Count, Spacing, Falloff, Drift} freezes the attacker as it is at the phase from
-- and keeps that until to. Each is drawn from buffers of its own, so one that is over is kept to be posed again
local frozen_ghosts = {}
-- how much of its time a ghost fades for, at the end
frozen_ghosts.Fade = 0.6
frozen_ghosts.Alpha = 0.45
frozen_ghosts.Brightness = 2
-- how many metres it is smeared towards where the attacker went from there
frozen_ghosts.Blur = 0.8
-- the metres between the copies of one that has a Count, and how much fainter each is than the one before
frozen_ghosts.Spacing = 0.6
frozen_ghosts.Falloff = 0.35
-- how long the ghosts of an attacker who has not left one for a while are kept. Making one takes 10 to 20 ms, posing it
-- again next to nothing
local KEEP_TIME = 180
-- a scrub further than this many seconds past the frame of a ghost has not shown it
local MAX_STEP = 0.15
-- how many updates an attacker is held at a frame before it is in the pose of it
local SETTLE = 3
local SAME = 1e-3
local pools = {}
local ignored = table.weak("k")
local matrix = Matrix44()

local function add_visuals(entity, out)
	local visual = entity.visual

	if visual and visual.Visible and not visual.ViewHidden and not visual.RaysOnly then
		out[#out + 1] = visual
	end

	for _, child in ipairs(entity:GetChildren()) do
		add_visuals(child, out)
	end
end

-- what is solid of a visual, without the glows on it
local function get_entries(visual)
	local out = {}

	for _, entry in ipairs(visual:GetRenderEntries()) do
		local material = visual:GetResolvedMaterial(entry)

		if
			not material:GetAdditive() and
			not material:GetDecal()
			and
			not entry.primitive.ViewHidden
		then
			out[#out + 1] = entry
		end
	end

	return out
end

local function get_sources(attacker)
	local visuals = {}
	add_visuals(attacker, visuals)
	local out = {}

	for _, visual in ipairs(visuals) do
		local entries = get_entries(visual)

		if entries[1] then out[#out + 1] = {Visual = visual, Entries = entries} end
	end

	return out
end

local function is_copy_of(copy, sources)
	if #copy.Parts ~= #sources then return false end

	for i, part in ipairs(copy.Parts) do
		local source = sources[i]

		if part.Visual ~= source.Visual or #part.Polygons ~= #source.Entries then
			return false
		end

		for j, polygon in ipairs(part.Polygons) do
			if polygon ~= source.Entries[j].polygon3d then return false end
		end
	end

	return true
end

local function remove(copy)
	for _, part in ipairs(copy.Parts) do
		if part.Rig then part.Rig:Remove() end

		if part.Entity:IsValid() then part.Entity:Remove() end
	end
end

-- hair and the like have their shape from the alpha of their texture
local function get_material(source)
	local texture = (
			source:GetAlphaTest() or
			source:GetTranslucent()
		) and
		source:GetAlbedoTexture() or
		nil
	return Material.New{
		AlphaTest = texture ~= nil,
		AlbedoTexture = texture,
		DoubleSided = source:GetDoubleSided(),
	}
end

local function build(sources)
	local copy = {Parts = {}, Visuals = {}, Phantoms = {}, Places = {}}

	for i, source in ipairs(sources) do
		local entity = Entity.New{Name = "frozen_ghost"}
		entity:SetTransient(true)
		entity:AddComponent("transform")
		local visual = entity:AddComponent("visual")
		visual:SetVisible(false)
		visual:SetCastShadows(false)
		visual:SetInSceneBVH(false)
		visual:SetRaycast(false)
		local part = {Entity = entity, Visual = source.Visual, Polygons = {}}
		local buffers, skinned = {}, {}
		local source_rig

		for j, entry in ipairs(source.Entries) do
			local polygon = entry.polygon3d
			part.Polygons[j] = polygon

			if polygon.SkinRig then
				source_rig = polygon.SkinRig
				local original = polygon.SkinSource
				local clone = original:CloneDynamic(buffers[original.Skin])
				clone:SetAABB(polygon.AABB)

				if not buffers[original.Skin] then
					buffers[original.Skin] = clone.mesh.vertex_buffer
					skinned[#skinned + 1] = {
						bind_vertex_buffer = original.mesh.vertex_buffer,
						vertex_buffer = clone.mesh.vertex_buffer,
						skin = original.Skin,
					}
				end

				polygon = clone
			end

			visual:CreatePrimitiveEntity(
				polygon,
				get_material(source.Visual:GetResolvedMaterial(entry)),
				"frozen_ghost_primitive",
				entry.local_matrix
			)
		end

		if source_rig then
			part.Rig = Rig.New(source_rig.skeleton, skinned)

			-- it holds still, so there is nothing to simulate
			if part.Rig.cloth then
				part.Rig.cloth:Remove()
				part.Rig.cloth = nil
			end
		end

		copy.Visuals[i] = visual
		copy.Parts[i] = part
	end

	return copy
end

local function pose_rig(rig, source)
	if source.dirty then source:Compute() end

	for _, skinned in ipairs(source.skinned) do
		source:UpdateWeights(skinned)
	end

	ffi.copy(rig.matrices, source.matrices, ffi.sizeof(rig.matrices))

	if rig.morph_weight_count == source.morph_weight_count then
		ffi.copy(rig.morph_weights, source.morph_weights, ffi.sizeof(rig.morph_weights))
	end

	if rig.eye_floats and source.eye_floats then
		ffi.copy(rig.eye_floats, source.eye_floats, ffi.sizeof(rig.eye_floats))
		rig.eyes_turned = source.eyes_turned
	end

	for _, skinned in ipairs(rig.skinned) do
		skinned.skinned_once = false

		for _, other in ipairs(source.skinned) do
			if other.skin == skinned.skin then skinned.morph_active = other.morph_active end
		end
	end

	rig.version = rig.version + 1
	skinning.Queue(rig)
end

-- the copy at the frame it was frozen in is the first place, and the others follow where the attacker goes from there
local function add_place(copy, position)
	local places = copy.Places
	local phantom = copy.Phantoms[#places + 1]

	if not phantom then
		phantom = {Visuals = copy.Visuals, Color = Color(), Offset = Vec3()}
		copy.Phantoms[#places + 1] = phantom
	end

	phantom.Position = position
	phantom.Offset = position - copy.Position
	phantom.Smear = nil
	places[#places + 1] = {Phantom = phantom, Went = Vec3()}
	phantoms.Add(phantom)
end

local function remove_places(copy, count)
	for i = #copy.Places, count + 1, -1 do
		phantoms.Remove(table.remove(copy.Places).Phantom)
	end
end

local function hide(copy)
	remove_places(copy, 0)
end

local function update_places(copy, count, spacing, blur, position)
	-- edited
	if copy.Spacing ~= spacing then
		copy.Spacing = spacing
		remove_places(copy, 1)
	end

	remove_places(copy, count)

	while #copy.Places < count do
		local last = copy.Places[#copy.Places].Phantom.Position
		local way = position - last
		local length = way:GetLength()

		if length < spacing then break end

		add_place(copy, last + way * (spacing / length))
	end

	-- the smear of each follows the attacker until they are further away than it is long
	for _, place in ipairs(copy.Places) do
		if place.Went:GetLength() < math.abs(blur) then
			place.Went = position - place.Phantom.Position
		end
	end
end

-- t is how far into its time it is. The entry is read every time, to see it change as it is edited. Without an attacker
-- it stays where it got to
local function show(copy, entry, t, look_color, attacker)
	local blur = entry.Blur or frozen_ghosts.Blur

	if attacker then
		update_places(
			copy,
			entry.Count or 1,
			entry.Spacing or frozen_ghosts.Spacing,
			blur,
			attacker.transform:GetPosition()
		)
	end

	local fade = entry.Fade or frozen_ghosts.Fade
	local gone = fade > 0 and math.clamp((t - 1 + fade) / fade, 0, 1) or 0
	local color = entry.Color
	local alpha = color and color[4] or frozen_ghosts.Alpha
	alpha = alpha * (1 - animations.Eases[entry.Ease or "smooth"](gone))
	local left = 1 - (entry.Falloff or frozen_ghosts.Falloff)

	for i, place in ipairs(copy.Places) do
		local phantom = place.Phantom
		phantom.Color.r = color and color[1] or look_color.r
		phantom.Color.g = color and color[2] or look_color.g
		phantom.Color.b = color and color[3] or look_color.b
		phantom.Color.a = alpha * left ^ (i - 1)
		phantom.Brightness = entry.Brightness or frozen_ghosts.Brightness
		phantom.ExposureCompensation = vfx.exposure_compensation.trails
		local went = place.Went:GetLength()
		phantom.Smear = went > 0.01 and
			blur ~= 0 and
			place.Went * (
				math.min(went, math.abs(blur)) / went * (
					blur < 0 and
					-1 or
					1
				)
			)
			or
			nil
	end

	-- quick at first
	local moved = 1 - (1 - t) * (1 - t)
	local drift = entry.Drift

	for _, part in ipairs(copy.Parts) do
		matrix:CopyFrom(part.Matrix)

		if drift then
			local forward, right = copy.Forward, copy.Right
			matrix.m30 = matrix.m30 + (forward.x * drift[1] + right.x * drift[2]) * moved
			matrix.m31 = matrix.m31 + drift[3] * moved
			matrix.m32 = matrix.m32 + (forward.z * drift[1] + right.z * drift[2]) * moved
		end

		part.Entity.transform:SetFromMatrix(matrix)
	end
end

local function freeze(pool, attacker)
	local sources = get_sources(attacker)

	if not sources[1] then return end

	local copy

	while pool.Free[1] and not copy do
		local free = table.remove(pool.Free)

		if is_copy_of(free, sources) then copy = free else remove(free) end
	end

	copy = copy or build(sources)
	local rotation = attacker.transform:GetRotation()
	copy.Position = attacker.transform:GetPosition():Copy()
	copy.Forward, copy.Right = rotation:GetForward(), rotation:GetRight()

	for i, part in ipairs(copy.Parts) do
		part.Matrix = sources[i].Visual:GetWorldMatrix():Copy()

		if part.Rig then
			for _, polygon in ipairs(part.Polygons) do
				if polygon.SkinRig then
					pose_rig(part.Rig, polygon.SkinRig)

					break
				end
			end
		end
	end

	add_place(copy, copy.Position)
	return copy
end

local function release(pool, ghost)
	hide(ghost.Copy)
	pool.Free[#pool.Free + 1] = ghost.Copy
end

local function clear(pool)
	for _, ghost in pairs(pool.Ghosts) do
		release(pool, ghost)
	end

	for _, ghost in ipairs(pool.Leaving) do
		release(pool, ghost)
	end

	pool.Ghosts, pool.Leaving = {}, {}
end

local function get_pool(attacker)
	local pool = pools[attacker]

	if not pool then
		pool = {Free = {}, Ghosts = {}, Leaving = {}, Idle = 0, Phase = -1, Held = 0}
		pools[attacker] = pool
	end

	return pool
end

local function update_pool(pool, attacker, dt)
	local pose = attacker.character_pose
	local name, phase, rewinding = pose:GetActiveAction()
	local move = name and movesets.GetMove(name)
	local list = move and not rewinding and move.Ghosts
	local scrubbing = pose.scrub ~= nil

	-- the move was cut off or began again: what it left lives on by itself, but not in the editor
	if name ~= pool.Action or not scrubbing and phase and phase < pool.Phase then
		for _, ghost in pairs(pool.Ghosts) do
			if scrubbing then
				release(pool, ghost)
			else
				pool.Leaving[#pool.Leaving + 1] = ghost
			end
		end

		pool.Ghosts = {}
		pool.Phase = -1
	end

	pool.Action = name
	pool.Held = phase and math.abs(phase - pool.Phase) < SAME and pool.Held + 1 or 0

	if list and not ignored[attacker] then
		for i, entry in ipairs(list) do
			local from, to = entry[1], entry[2]
			local ghost = pool.Ghosts[i]

			if ghost and (ghost.From ~= from or phase < from - SAME or phase >= to) then
				release(pool, ghost)
				pool.Ghosts[i] = nil
				ghost = nil
			end

			if not ghost and phase >= from - SAME and phase < to then
				local passed = pool.Phase < from and
					(
						not scrubbing or
						(
							phase - from
						) * move.Duration < MAX_STEP and
						phase - pool.Phase < MAX_STEP / move.Duration
					)
				local held = scrubbing and math.abs(phase - from) < SAME and pool.Held >= SETTLE

				if passed or held then
					local copy = freeze(pool, attacker)

					if copy then
						ghost = {Copy = copy, From = from, Jumps = pose:GetJumps()}
						pool.Ghosts[i] = ghost
					end
				end
			end

			if ghost then
				ghost.Entry = entry
				ghost.Seconds = (to - from) * move.Duration
				local progress = math.clamp((phase - from) / (to - from), 0, 1)

				-- scrubbed back, the attacker has not been that far yet
				if progress < (ghost.Progress or 0) then
					hide(ghost.Copy)
					add_place(ghost.Copy, ghost.Copy.Position)
					ghost.Jumps = pose:GetJumps()
				end

				ghost.Progress = progress
				-- its trail ends where the attacker jumped away
				show(
					ghost.Copy,
					entry,
					ghost.Progress,
					pool.Color,
					ghost.Jumps == pose:GetJumps() and attacker or nil
				)
			end
		end

		-- keys that were removed
		for i, ghost in pairs(pool.Ghosts) do
			if not list[i] then
				release(pool, ghost)
				pool.Ghosts[i] = nil
			end
		end
	end

	pool.Phase = phase or -1

	for i = #pool.Leaving, 1, -1 do
		local ghost = pool.Leaving[i]
		ghost.Progress = ghost.Progress + dt / ghost.Seconds

		if ghost.Progress >= 1 then
			release(pool, table.remove(pool.Leaving, i))
		else
			show(ghost.Copy, ghost.Entry, ghost.Progress, pool.Color)
		end
	end
end

local function update(dt)
	for attacker, pool in pairs(pools) do
		if attacker:IsValid() then update_pool(pool, attacker, dt) end

		pool.Idle = (next(pool.Ghosts) or pool.Leaving[1]) and 0 or pool.Idle + dt

		if not attacker:IsValid() or pool.Idle > KEEP_TIME then
			clear(pool)

			for _, copy in ipairs(pool.Free) do
				remove(copy)
			end

			pools[attacker] = nil
		end
	end

	if not next(pools) then event.RemoveListener("LateUpdate", "frozen_ghosts") end
end

-- the attacker plays a move with ghosts, which are of that color unless they have their own
function frozen_ghosts.Watch(attacker, color)
	local pool = get_pool(attacker)
	pool.Color = color
	pool.Idle = 0
	event.AddListener("LateUpdate", "frozen_ghosts", update)
end

-- the pose they were frozen in is not that of the move anymore
function frozen_ghosts.Forget(attacker)
	if pools[attacker] then clear(pools[attacker]) end
end

-- one that only stands there to show a pose
function frozen_ghosts.Ignore(attacker)
	ignored[attacker] = true
end

-- the frame an attacker that is scrubbed to the phase has to be held at first, for a ghost that should be there but was
-- never frozen
function frozen_ghosts.GetMissing(attacker, move, phase)
	local pool = pools[attacker]

	for i, entry in ipairs(move.Ghosts or {}) do
		local ghost = pool and pool.Ghosts[i]

		if
			phase >= entry[1] - SAME and
			phase < entry[2] and
			not (
				ghost and
				ghost.From == entry[1]
			)
		then
			return entry[1]
		end
	end
end

return frozen_ghosts
