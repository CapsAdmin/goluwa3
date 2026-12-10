local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local pvars = import("goluwa/cli/pvars.lua")
local system = import("goluwa/system.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local runoff = {}
-- the water rain leaves on the ground around the camera, run downhill over the surfaces seen from straight above (the
-- runoff height map) by a shallow water model of pipes between cells: it gathers in low spots, along curbs and at the
-- foot of walls, pours off roofs and edges and soaks away slowly
runoff.SIZE = 512
runoff.CELL = 0.125
runoff.SNAP = 16
-- the longest step the pipes stay stable at with centimetres of water
runoff.MAX_STEP = 0.08
runoff.GROUP = 8
-- how fast the flow between cells dies away without a slope to drive it, per second
runoff.FRICTION = 4
-- the ground's Manning roughness for sheet flow over hard ground (paving, worn stone, roofs), where runoff shows: a film
-- millimetres deep is held back by the bed far more than deeper water, so it runs a few tenths of a metre per second and
-- faster where it gathers into rivulets
runoff.MANNING = 0.02
-- loss to drains, the ground and the air, metres per second of water depth (5 mm/h): lighter rain only wets the ground
runoff.LOSS = 5 / 3600000
-- a few centimetres of relief no flat surface is free of, so water on a flat plane gathers into puddles
runoff.RELIEF = 0.02
runoff.RELIEF_SCALE = 2.5
-- the water shown and what the height map must cover
runoff.HEIGHT_MAP_SIZE = 1024
runoff.HEIGHT_MAP_DEPTH = 300
pvars.StartGroup("Environment", "Precipitation", {store = false, prefix = "rain_"})
local enabled = pvars.Setup2{
	key = "rain_runoff",
	default = true,
	help = "simulate the water rain leaves on the ground around the camera, running downhill over the surfaces seen from above into puddles, along curbs and off edges",
}
local speed = pvars.Setup2{
	key = "rain_runoff_speed",
	default = 30,
	help = "how many seconds of rain and runoff pass per second, since real rain takes many minutes to gather into puddles",
	callback = function(value)
		assert(value > 0, "rain_runoff_speed must be above 0")
	end,
}
pvars.EndGroup()
runoff.height_map = nil
runoff.wetness = 0
local state

function runoff.SetHeightMap(map)
	runoff.height_map = map
end

-- the wetness the weather sets: with no rain and no wetness there is no water to keep, so the runoff stops and starts dry
function runoff.SetWetness(wetness)
	runoff.wetness = wetness
end

function runoff.IsActive()
	return enabled:Get() and
		atmosphere.IsEnabled() and
		runoff.height_map ~= nil and
		(
			atmosphere.rain_rate > 0 or
			runoff.wetness > 0
		)
end

-- the snapped corner of the grid around a position and the map's centre
function runoff.GetOrigin(position)
	local step = runoff.CELL * runoff.SNAP
	local half = runoff.SIZE * runoff.CELL / 2
	local x = math.floor(position.x / step + 0.5) * step - half
	local z = math.floor(position.z / step + 0.5) * step - half
	return x, z, x + half, z + half
end

local COMMON_GLSL = wind_field.GetGLSL() .. atmosphere.GetRainGLSL(
		"runoff_",
		"1.0",
		"compute.rain_top",
		"compute.rain_map",
		"compute.rain_rect"
	) .. atmosphere.GetRainMotionGLSL("runoff_", "compute.wind.xyz", "compute.wind_time", "compute.camera_point.xyz") .. [[
	#define SIZE ]] .. runoff.SIZE .. [[

	#define CELL ]] .. string.format("%.6f", runoff.CELL) .. [[

	struct RunoffCell {
		float depth;
		float ground;
		float2 velocity;
	};

	struct RunoffCells_t { RunoffCell c[]; }; typealias RunoffCells = Ptr<RunoffCells_t>;
	struct RunoffFlux_t { float4 f[]; }; typealias RunoffFlux = Ptr<RunoffFlux_t>;

	uint cell_index(int2 p) {
		return uint(p.y * SIZE + p.x);
	}

	bool inside(int2 p) {
		return all((p >= int2(0))) && all((p < int2(SIZE)));
	}
]]
local GROUND_GLSL = [[
	// the top surface under a cell from the height map, or -1e30 where the map saw nothing
	float height_map_ground(float2 xz) {
		float4x4 m = compute.height_matrix;
		float4 p = mul(float4(xz.x, 0.0, xz.y, 1.0), m);
		float2 uv = p.xy / p.w * 0.5 + 0.5;

		if (any((uv < float2(0.0))) || any((uv > float2(1.0)))) return -1e30;

		int2 size = texture_size(TEXTURE(compute.height_texture), 0);
		float stored = fetch_texel(TEXTURE(compute.height_texture), min(int2(uv * float2(size)), size - 1), 0).r;

		if (stored <= 0.0 || stored >= 1.0) return -1e30;

		// straight down, so depth changes with height alone
		return (stored - m[3].z) / m[1].z;
	}
]]

local function build_pipeline(name, body)
	return EasyPipelineCompute.New{
		Name = "rain_runoff_" .. name,
		DescriptorSetCount = math.max(render.GetSwapchainImageCount() or 1, 1) + 1,
		LocalSize = {x = runoff.GROUP, y = runoff.GROUP, z = 1},
		Block = {
			{"cells", "uint64_t"},
			{"previous", "uint64_t"},
			{"flux", "uint64_t"},
			{"height_matrix", "mat4"},
			{"rain_rect", "vec4"},
			{"wind", "vec4"},
			{"camera_point", "vec4"},
			{"origin", "vec2"},
			{"shift_x", "int"},
			{"shift_z", "int"},
			{"wind_time", "float"},
			{"dt", "float"},
			{"rain", "float"},
			{"loss", "float"},
			{"rain_top", "float"},
			{"height_texture", "int"},
			{"rain_map", "int"},
		},
		Write = function(self, block)
			local p = state.params
			block.cells, block.previous, block.flux = p.cells, p.previous or 0, p.flux
			block.shift_x, block.shift_z = p.shift[0], p.shift[1]
			block.origin[0], block.origin[1] = p.origin[0], p.origin[1]
			block.dt, block.rain, block.loss = p.dt, p.rain, p.loss
			block.height_texture = p.height_texture
			ffi.copy(block.height_matrix, p.height_matrix, 64)
			block.rain_map = p.rain_map
			ffi.copy(block.rain_rect, p.rain_rect, 16)
			block.rain_top = p.rain_top
			ffi.copy(block.wind, p.wind, 12)
			block.wind_time = p.wind_time
			ffi.copy(block.camera_point, p.camera_point, 12)
			return block
		end,
		Shader = COMMON_GLSL .. GROUND_GLSL .. body,
	}
end

local rain_runoff_pipelines = pipeline_registry.Register{
	Name = "rain_runoff",
	Group = "weather",
	Create = function()
		local pipelines = {}
		-- a cell's ground, the water it gains from the rain and loses, its velocity from the flux through it
		pipelines.shift_pipeline = build_pipeline(
			"shift",
			[[
		void main() {
			int2 p = int2(thread_id.xy);

			if (!inside(p)) return;

			int2 from = p + int2(compute.shift_x, compute.shift_z);
			RunoffCells cells = RunoffCells(compute.cells);
			cells.c[cell_index(p)] = inside(from) ? RunoffCells(compute.previous).c[cell_index(from)] : RunoffCell(0.0, -1e30, float2(0.0));
			RunoffFlux(compute.flux).f[cell_index(p)] = float4(0.0);
		}
	]]
		)
		pipelines.source_pipeline = build_pipeline(
			"source",
			[[
		float relief(float2 xz) {
			return wind_field_noise(float3(xz / ]] .. string.format("%.3f", runoff.RELIEF_SCALE) .. [[, 7.3)).x * ]] .. string.format("%.4f", runoff.RELIEF) .. [[;
		}

		void main() {
			int2 p = int2(thread_id.xy);

			if (!inside(p)) return;

			RunoffCells cells = RunoffCells(compute.cells);
			uint i = cell_index(p);
			RunoffCell c = cells.c[i];
			float2 xz = compute.origin + (float2(p) + 0.5) * CELL;
			float ground = height_map_ground(xz);
			ground = ground > -1e29 ? ground + relief(xz) : ground;

			// the rain falling on this cell, at its local rate, less what soaks away
			if (ground > -1e29) {
				float3 point = float3(xz.x * ]] .. string.format("%.9g", atmosphere.METERS_TO_UNITS) .. [[, ]] .. string.format("%.9g", atmosphere.PLANET_RADIUS + atmosphere.SEA_LEVEL_HEIGHT) .. [[ + ground * ]] .. string.format("%.9g", atmosphere.METERS_TO_UNITS) .. [[, xz.y * ]] .. string.format("%.9g", atmosphere.METERS_TO_UNITS) .. [[);
				c.depth = max(c.depth + compute.dt * (compute.rain * runoff_rain_column(point).x * runoff_rain_motion(point) - compute.loss), 0.0);
			} else {
				c.depth = 0.0;
			}

			c.ground = ground;
			cells.c[i] = c;
		}
	]]
		)
		-- the flux through the pipes to each neighbour, from the difference of their water levels; only reads the cells
		pipelines.flux_pipeline = build_pipeline(
			"flux",
			[[
		static const float G = 9.81;
		static const float MANNING = ]] .. string.format("%.4f", runoff.MANNING) .. [[;

		void main() {
			float FRICTION = exp(-compute.dt * ]] .. string.format("%.2f", runoff.FRICTION) .. [[);
			int2 p = int2(thread_id.xy);

			if (!inside(p)) return;

			RunoffCells cells = RunoffCells(compute.cells);
			uint i = cell_index(p);
			RunoffCell c = cells.c[i];
			float level = c.ground + c.depth;
			const int2 OFFSETS[4] = int2[4](int2(-1, 0), int2(1, 0), int2(0, -1), int2(0, 1));
			float4 flux = RunoffFlux(compute.flux).f[i];
			float4 out_flux;

			for (int k = 0; k < 4; k++) {
				int2 q = p + OFFSETS[k];
				// past the grid's edge, and where the map saw nothing, the water drains away
				float other = level - 1.0;
				float other_depth = 0.0;

				if (inside(q)) {
					RunoffCell n = cells.c[cell_index(q)];

					if (n.ground > -1e29) {
						other = n.ground + n.depth;
						other_depth = n.depth;
					}
				}

				// the pipe is as deep as the water leaving through it (upwind: the mean of both cells ripples in bands across
				// a flow held back by its bed), so a film millimetres thin flows slowly and stays stable
				float depth = max(level > other ? c.depth : other_depth, 1e-4);
				float area = CELL * depth;
				float bed = compute.dt * G * MANNING * MANNING * abs(flux[k] / area) / pow(depth, 4.0 / 3.0);

				// a film of water millimetres deep is held back by the ground far more than it is carried by its own
				// momentum; little friction leaves the pipes ringing between neighbouring cells in a checkerboard
				out_flux[k] = max((flux[k] * FRICTION + compute.dt * G * area * (level - other) / CELL) / (1.0 + bed), 0.0);
			}

			float total = out_flux.x + out_flux.y + out_flux.z + out_flux.w;
			// a cell cannot give away more water than it holds
			out_flux *= total > 0.0 ? min(1.0, c.depth * CELL * CELL / (total * compute.dt)) : 0.0;
			RunoffFlux(compute.flux).f[i] = out_flux;
		}
	]]
		)
		pipelines.water_pipeline = build_pipeline(
			"water",
			[[
		void main() {
			int2 p = int2(thread_id.xy);

			if (!inside(p)) return;

			RunoffCells cells = RunoffCells(compute.cells);
			RunoffFlux flux = RunoffFlux(compute.flux);
			uint i = cell_index(p);
			RunoffCell c = cells.c[i];
			float4 out_flux = flux.f[i];
			// what flows in from each neighbour is its flux toward this cell
			float from_left = p.x > 0 ? flux.f[cell_index(p + int2(-1, 0))].y : 0.0;
			float from_right = p.x < SIZE - 1 ? flux.f[cell_index(p + int2(1, 0))].x : 0.0;
			float from_down = p.y > 0 ? flux.f[cell_index(p + int2(0, -1))].w : 0.0;
			float from_up = p.y < SIZE - 1 ? flux.f[cell_index(p + int2(0, 1))].z : 0.0;
			float before = c.depth;
			c.depth = max(c.depth + compute.dt * (from_left + from_right + from_down + from_up - out_flux.x - out_flux.y - out_flux.z - out_flux.w) / (CELL * CELL), 0.0);
			float mean = max(0.5 * (before + c.depth), 1e-4);
			c.velocity = float2(from_left - out_flux.x + out_flux.y - from_right, from_down - out_flux.z + out_flux.w - from_up) * 0.5 / (CELL * mean);
			cells.c[i] = c;
		}
	]]
		)
		return pipelines
	end,
}

local function get_state()
	if state then return state end

	local count = runoff.SIZE * runoff.SIZE

	local function buffer(stride, label)
		return render.CreateBuffer{
			byte_size = count * stride,
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
			memory_property = {"device_local"},
			label = label,
		}
	end

	state = {
		cells = {buffer(16, "runoff cells a"), buffer(16, "runoff cells b")},
		flux = buffer(16, "runoff flux"),
		current = 1,
		params = {
			shift = ffi.new("int[2]"),
			origin = ffi.new("float[2]"),
			height_matrix = ffi.new("float[16]"),
			rain_rect = ffi.new("float[4]"),
			wind = ffi.new("float[3]"),
			camera_point = ffi.new("float[3]"),
		},
		cleared = false,
	}

	for key, pipeline in pairs(rain_runoff_pipelines:Create()) do
		state[key] = pipeline
	end

	return state
end

function runoff.Update(cmd)
	if not runoff.IsActive() then
		if state then
			state.cleared = false
			state.ready = false
			state.origin_x = nil
		end

		return
	end

	local map = runoff.height_map

	if not (map:IsEnabled() and map:IsCascadeSampleable(1)) then return end

	local s = get_state()
	local p = s.params
	local camera = render3d.GetCamera():GetPosition()
	local x, z = runoff.GetOrigin(camera)
	local shift_x, shift_z = 0, 0

	if s.origin_x then
		shift_x = math.floor((x - s.origin_x) / runoff.CELL + 0.5)
		shift_z = math.floor((z - s.origin_z) / runoff.CELL + 0.5)
	end

	s.origin_x, s.origin_z = x, z
	p.origin[0], p.origin[1] = x, z
	p.shift[0], p.shift[1] = shift_x, shift_z
	local total = math.min(system.GetFrameTime(), 1 / 20) * speed:Get()
	local substeps = math.ceil(total / runoff.MAX_STEP)
	p.dt = total / substeps
	p.rain = atmosphere.rain_rate / 3600000
	p.loss = runoff.LOSS
	map:GetLightSpaceMatrix(1):CopyToFloatPointer(p.height_matrix)
	local rain_map = atmosphere.GetRainMap()
	p.rain_map = rain_map and s.source_pipeline:GetTextureIndex(rain_map.texture) or -1
	p.rain_rect[0] = rain_map and rain_map.min_x or 0
	p.rain_rect[1] = rain_map and rain_map.min_z or 0
	p.rain_rect[2] = rain_map and rain_map.inv_size or 0
	p.rain_rect[3] = rain_map and rain_map.mean or 1
	p.rain_top = atmosphere.GetPrecipitationTopAltitude()
	local wind = atmosphere.GetWind()
	p.wind[0], p.wind[1], p.wind[2] = wind.x, wind.y, wind.z
	p.wind_time = atmosphere.GetWindTime()
	p.camera_point[0] = camera.x * atmosphere.METERS_TO_UNITS
	p.camera_point[1] = atmosphere.PLANET_RADIUS + atmosphere.SEA_LEVEL_HEIGHT + camera.y * atmosphere.METERS_TO_UNITS
	p.camera_point[2] = camera.z * atmosphere.METERS_TO_UNITS
	local slot = (
			(
				render.GetCurrentFrame() or
				1
			) - 1
		) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
	local groups = runoff.SIZE / runoff.GROUP
	local height_texture = map:GetDepthTexture(1)
	gpu_timing.BeginScope(cmd, "rain_runoff", "lighting")

	if not s.cleared then
		for _, buffer in ipairs{s.cells[1], s.cells[2], s.flux} do
			cmd:FillBuffer(buffer, 0, buffer:GetSize(), 0)
		end

		s.cleared = true
	end

	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}

	if shift_x ~= 0 or shift_z ~= 0 then
		p.previous = s.cells[s.current]:GetDeviceAddress()
		s.current = 3 - s.current
		p.cells = s.cells[s.current]:GetDeviceAddress()
		p.flux = s.flux:GetDeviceAddress()
		p.height_texture = s.shift_pipeline:GetTextureIndex(height_texture)
		s.shift_pipeline:Dispatch(cmd, groups, groups, 1, slot)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	end

	p.cells = s.cells[s.current]:GetDeviceAddress()
	p.flux = s.flux:GetDeviceAddress()

	for _ = 1, substeps do
		p.height_texture = s.source_pipeline:GetTextureIndex(height_texture)
		s.source_pipeline:Dispatch(cmd, groups, groups, 1, slot)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
		s.flux_pipeline:Dispatch(cmd, groups, groups, 1, slot)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
		s.water_pipeline:Dispatch(cmd, groups, groups, 1, slot)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	gpu_timing.EndScope(cmd, "rain_runoff")
	s.ready = true
end

runoff.block = {
	{"runoff_cells", "uint64_t"},
	{"runoff_origin", "vec4"},
}

function runoff.WriteBlock(block)
	local s = state

	if not (s and s.ready and runoff.IsActive()) then
		block.runoff_cells = 0
		return block
	end

	block.runoff_cells = s.cells[s.current]:GetDeviceAddress()
	block.runoff_origin[0] = s.origin_x
	block.runoff_origin[1] = s.origin_z
	block.runoff_origin[2] = runoff.CELL
	block.runoff_origin[3] = runoff.SIZE
	return block
end

-- the water at a world position from the runoff, x its depth in metres and yz its velocity, where the surface is the top
-- one the rain reaches (not under a roof); zero elsewhere
function runoff.GetGLSL(block_name)
	return (
		[[
		struct RunoffSample {
			float depth;
			float ground;
			float2 velocity;
		};

		struct RunoffSamples_t { RunoffSample c[]; }; typealias RunoffSamples = Ptr<RunoffSamples_t>;

		// runoff water this deep (m) starts to cover a surface and covers it fully
		static const float2 RUNOFF_FILM = float2(0.0005, 0.003);
		// water running this fast (m/s) starts to and fully shows waves across its flow, about this far apart, at this
		// slope; the pattern is renewed over this many seconds
		static const float2 RUNOFF_RIPPLE_SPEED = float2(0.03, 0.3);
		static const float RUNOFF_RIPPLE_LENGTH = 0.12;
		static const float RUNOFF_RIPPLE_SLOPE = 0.3;
		static const float RUNOFF_RIPPLE_PERIOD = 0.8;
		static const float RUNOFF_REACTIVE = 0.35;
		// the bubbles rain beats into running water: flecks about this wide gathered in patches about this wide, covering
		// this much of the surface on average at the rain rate (mm/h) that covers most
		static const float RUNOFF_FOAM_FLECK = 0.02;
		static const float RUNOFF_FOAM_PATCH = 0.25;
		static const float RUNOFF_FOAM_MEAN = 0.12;
		static const float RUNOFF_FOAM_RATE = 60.0;

		float get_runoff_flowing(float3 water) {
			return smoothstep(RUNOFF_FILM.x, RUNOFF_FILM.y, water.x) * smoothstep(RUNOFF_RIPPLE_SPEED.x, RUNOFF_RIPPLE_SPEED.y, length(water.yz));
		}

		// a cubic b-spline over 4x4 cells, so where the water ends against ground it does not cover (under a roof, beside
		// a ledge) the edge is smooth instead of following the cells; the velocity is weighted by depth, since the last
		// millimetre of water at an edge has no meaningful speed of its own. a cell counts where its ground continues this
		// surface's plane, so a slope does not take the water of the floor at its foot (which runs toward it) or the
		// floor that of the slope
		float3 get_runoff_water(float3 world_pos, float3 normal) {
			if (BLOCK.runoff_cells == 0ul) return float3(0.0);

			int size = int(BLOCK.runoff_origin.w);
			float2 g = (world_pos.xz - BLOCK.runoff_origin.xy) / BLOCK.runoff_origin.z - 0.5;
			int2 base = int2(floor(g)) - 1;
			float2 f = g - floor(g);

			if (any((base < int2(0))) || any((base + 3 > int2(size - 1)))) return float3(0.0);

			float2 f2 = f * f;
			float2 f3 = f2 * f;
			float2 wx[4] = float2[4]((1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0, (3.0 * f3 - 6.0 * f2 + 4.0) / 6.0, (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0) / 6.0, f3 / 6.0);
			RunoffSamples cells = RunoffSamples(BLOCK.runoff_cells);
			float depth = 0.0;
			float2 momentum = float2(0.0);

			for (int y = 0; y < 4; y++) {
				for (int x = 0; x < 4; x++) {
					RunoffSample c = cells.c[(base.y + y) * size + base.x + x];
					float2 offset = BLOCK.runoff_origin.xy + (float2(base + int2(x, y)) + 0.5) * BLOCK.runoff_origin.z - world_pos.xz;
					float plane = world_pos.y - dot(normal.xz, offset) / normal.y;
					float w = wx[x].x * wx[y].y * (1.0 - smoothstep(0.03, 0.08, abs(c.ground - plane)));
					depth += c.depth * w;
					momentum += c.depth * c.velocity * w;
				}
			}

			return float3(depth, momentum / max(depth, 1e-6));
		}
	]]
	):gsub("BLOCK%.", block_name .. "."),
	nil
end

if HOTRELOAD then state = nil end

return runoff
