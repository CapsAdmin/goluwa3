-- run in its own engine process by test/tests/render3d/media_emitter_light.lua: a room with black surfaces, one emissive cube and a lit particle cloud beside it, exposure locked. writes the cloud's mean scene luminance to MEDIA_EMITTER_LIGHT_OUT
local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Entity = import("goluwa/entities/entity.lua")
local View = import("goluwa/render3d/core/view.lua")
local Material = import("goluwa/render3d/material/material.lua")
local timer = import("goluwa/timer.lua")
local system = import("goluwa/system.lua")
local FrameRecorder = import("goluwa/render/frame_recorder.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local FRAMES = 90
test_scene.Reset{
	sun = {elevation = -40, azimuth = 30},
	ground_fog_visibility = 100000,
	aerosol_visibility = 20000,
}
test_scene.Ground{size = 60, material = test_scene.Matte(0)}
test_scene.Box{
	pos = Vec3(0, 2.5, 0),
	size = Vec3(0.8, 0.8, 0.8),
	rotation = QuatDeg3(30, 45, 10),
	material = Material.FromConfig{
		Color = Color(1, 0.7, 0.4, 1),
		Roughness = 0.8,
		Metallic = 0,
		AlbedoAlphaIsEmissive = true,
		EmissiveMultiplier = Color(1, 1, 1, 20),
	},
}
local cloud = Entity.New{
	Parent = test_scene.GetRoot(),
	transform = {Position = Vec3(2.5, 2.5, 0)},
	particle_emitter_gpu = {
		Rate = 0,
		Shape = "box",
		ShapeSize = Vec3(1.5, 2.5, 1.5),
		Speed = {0, 0},
		GravityScale = 0,
		Lifetime = {1000, 1000},
		Size = 0.12,
		Shader = "puff",
		Lit = true,
		MaxParticles = 3000,
	},
}
View.New{
	Priority = 100,
	Position = Vec3(1.2, 2.5, 9),
	Rotation = QuatDeg3(0, 0, 0),
	FOV = math.rad(50),
	ExposureLock = 1,
}:Activate()

timer.Delay(2, function()
	cloud.particle_emitter_gpu:Burst(3000)

	-- the froxel lights average the emitters' light over many frames
	timer.Delay(10, function()
		FrameRecorder.Record({
			frames = FRAMES,
			every = 1,
			channels = {{name = "scene", source = "scene", format = "r32f"}},
		}, function(clip)
			local channel = clip:GetChannel("scene")
			local w, h = channel.width, channel.height
			local sum, count = 0, 0

			for f = 1, FRAMES do
				local data = ffi.cast("float *", clip:ReadFrame("scene", f).data)

				-- the cloud's part of the screen, right of the cube
				for y = math.floor(h * 0.36), math.floor(h * 0.64) do
					for x = math.floor(w * 0.55), math.floor(w * 0.64) do
						local v = data[y * w + x]

						if v == v then
							sum = sum + v
							count = count + 1
						end
					end
				end
			end

			local file = assert(io.open(assert(os.getenv("MEDIA_EMITTER_LIGHT_OUT")), "wb"))
			file:write(string.format("%.9g", sum / count))
			file:close()
			system.ShutDown(0)
		end)
	end)
end)
