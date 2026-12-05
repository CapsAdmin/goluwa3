local T = import("test/environment.lua")
local process = import("goluwa/bindings/process.lua")
local fs = import("goluwa/filesystem/fs.lua")
local vfs = import("goluwa/vfs.lua")
local directory = vfs.GetStorageDirectory("storage") .. "logs/media_emitter_light/"
local working_directory = vfs.GetStorageDirectory("working_directory")

local function read_file(path)
	local file = io.open(path, "rb")

	if not file then return nil end

	local data = file:read("*a")
	file:close()
	return data
end

-- the test renderer's frames differ from the game loop's in ways the probes notice (their emitter light lands in other channels there), so the scene runs in a real engine process
local function measure(name, pvars)
	local out = directory .. name .. ".result"
	local log = directory .. name .. ".log"
	os.remove(out)
	local command = string.format(
		"MEDIA_EMITTER_LIGHT_OUT='%s' GOLUWA_PVARS='%s' exec timeout -k 2 120 luajit glw --3d --background --exit-on-error lua test/media_emitter_light/scene.lua < /dev/null > '%s' 2>&1",
		out,
		pvars,
		log
	)
	local proc = assert(
		process.spawn{
			command = "sh",
			args = {"-c", command},
			cwd = working_directory ~= "" and working_directory or nil,
		}
	)
	local exited = false

	T.WaitUntilReal(
		function()
			if read_file(out) then return true end

			if proc:try_wait() then
				exited = true
				return true
			end
		end,
		130,
		name
	)

	if not proc:try_wait() then proc:kill() end

	local value = tonumber(read_file(out) or "")

	if not value then
		error(
			string.format(
				"%s %s\n--- log ---\n%s",
				name,
				exited and "exited without a result" or "timed out",
				(read_file(log) or ""):sub(-3000)
			),
			0
		)
	end

	return value
end

-- with black surfaces nothing bounces: the probes hold only the cube's direct light, which the froxel lights already give the cloud, so the probes must add next to nothing
T.Slow(T.Test, "Graphics render3d particles near an emitter are not lit by it twice", function()
	fs.create_directory_recursive(directory)
	local with_probes = measure("probes", "")
	local without_probes = measure("no_probes", "r_radiance_cache=none")
	T(without_probes)[">"](0)
	T(with_probes / without_probes)["<"](1.1)
end)
