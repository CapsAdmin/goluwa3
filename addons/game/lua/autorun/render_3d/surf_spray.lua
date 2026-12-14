-- White water thrown up where the simulated surf breaks (SurfSpray, render3d/water/nearshore_world.lua): drops that
-- fly and fall back, and the finer mist that hangs over the front
local event = import("goluwa/event.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- an emitter takes one burst a frame, so there are as many as there are spots thrown from in one
local SLOTS = 6
-- particles for a square metre of fully breaking water in a second
local DROPS = 7
local MIST = 2.5
local slot, drops_carry, mist_carry = 0, 0, 0

-- white water sends back more light than one drop of it would, it is drops behind drops
local function white(alpha)
	return Color(1.5, 1.55, 1.6, alpha)
end

for i = 1, SLOTS do
	-- clumps of drops that are thrown and fall back
	vfx.DefineBurst(
		"surf_drops_" .. i,
		{
			Shader = "puff",
			ShaderParams = {Sprite = "sea_spray", Grow = 2, FadeIn = 0.08, FadeStart = 0.5},
			MaxParticles = 512,
			Shape = "box",
			ShapeSize = Vec3(1.6, 0.15, 1.6),
			Spread = 35,
			Speed = {1.4, 3.8},
			Lifetime = {0.4, 0.9},
			Drag = 0.5,
			GravityScale = 1,
			Size = {Keys = {{0, 0.12}, {1, 0.45}}},
			Spin = {-90, 90},
			FlipRandom = 1,
			Color = {Keys = {{0, white(0.9)}, {1, white(0.7)}}},
			Lit = true,
			Collision = "none",
		}
	)
	-- and the finer part that hangs over the front
	vfx.DefineBurst(
		"surf_mist_" .. i,
		{
			Shader = "puff",
			ShaderParams = {Sprite = "sea_spray", Grow = 2, FadeIn = 0.15, FadeStart = 0.3},
			MaxParticles = 384,
			Shape = "box",
			ShapeSize = Vec3(2.4, 0.2, 2.4),
			Spread = 45,
			Speed = {0.4, 1.4},
			Lifetime = {0.8, 1.8},
			Drag = 1.6,
			GravityScale = 0.15,
			Size = {Keys = {{0, 0.4}, {1, 1.3}}},
			Spin = {-40, 40},
			FlipRandom = 1,
			Color = {Keys = {{0, white(0.3)}, {1, white(0.15)}}},
			Lit = true,
			Collision = "none",
		}
	)
end

event.AddListener("SurfSpray", "surf_spray", function(info)
	slot = slot % SLOTS + 1
	local position = Vec3(info.X, info.Y + 0.05, info.Z)
	-- up, and on with the front
	local forward = math.clamp(info.Speed * 0.25, 0.2, 0.8)
	local direction = Vec3(info.DirectionX * forward, 1, info.DirectionZ * forward):GetNormalized()
	drops_carry = drops_carry + info.Amount * DROPS
	mist_carry = mist_carry + info.Amount * MIST
	local drops, mist = math.floor(drops_carry), math.floor(mist_carry)
	drops_carry, mist_carry = drops_carry - drops, mist_carry - mist

	if drops > 0 then
		vfx.Burst("surf_drops_" .. slot, position, direction, drops)
	end

	if mist > 0 then vfx.Burst("surf_mist_" .. slot, position, direction, mist) end
end)
