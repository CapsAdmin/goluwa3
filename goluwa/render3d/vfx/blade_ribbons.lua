local ffi = require("ffi")
local event = import("goluwa/event.lua")
local list = import("goluwa/list.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local exposure_compensation = import("goluwa/render3d/translucent/exposure_compensation.lua")
-- the sheet a blade leaves in the air: a strip between the two edges it swept, shaded as bands of light that thin
-- out and tear up with age. The gpu ages it from the time of each sample, so nothing is written once it is swung
local ribbons = {}
ribbons.MAX_RIBBONS = 96
ribbons.MAX_SAMPLES = 48
ribbons.SUBDIVISIONS = 8
-- between the hilt and the tip: they move in different directions, which shears what is drawn on a quad that spans both
ribbons.ROWS = 8
ribbons.DEFAULTS = {
	Color = {0.5, 0.8, 1},
	EndColor = false,
	CoreColor = {1, 1, 1},
	Strength = 3,
	Life = 0.3,
	Samples = 32,
	-- lines of light next to each other from the tip inwards
	Bands = 3,
	BandWidth = 0.03,
	BandReach = 0.65,
	-- the haze and the hairlines between them
	Sheet = 0.14,
	Streaks = 0.4,
	-- how much of the tail is torn up by noise, and how long the noise is along the swing
	Erosion = 0.7,
	Grain = 1.3,
	-- 0 is light, 1 is fire: strands that curl apart and rise, CoreColor where they are hottest and EndColor where they cool
	Flame = 0,
	-- 1 is ice: a sheet that freezes into plates, which split along their cracks and shrink away
	Frost = 0,
	-- 1 is slime: a wet sheet that sags, tears open and ends as strings and drops
	Goo = 0,
	-- 1 is light: folds like those of thin silk that come apart into dust
	Veil = 0,
	-- 1 is air: a few thin lines of flow that curl apart, clear between them
	Wind = 0,
	-- 1 is water: a thin clear film with a crest of foam that wears off into spray
	Water = 0,
	-- 1 is dark: black fibres that are eaten away and crumble, with a hair of light where it still eats and fine writing in it
	Dark = 0,
	-- 1 is a broken picture: a white core with black blocks in it that is drawn out into rows whose channels come apart
	Tech = 0,
	-- how much the finished picture is broken where the ribbon is, see post/corruption.lua
	Corrupt = 0,
	-- metres: above 0 in square blocks this coarse, with red and blue apart by CorruptSplit
	CorruptPixels = 0,
	CorruptSplit = 0,
	-- the part of its length the bands take to grow out of a point at the oldest end
	Taper = 0.6,
	-- the part of its life the newest end takes to come up, for a sweep drawn at once
	Head = 0,
	-- metres a second it grows away from its center by
	Spread = 0,
	Velocity = {0, 0, 0},
	ExposureCompensation = 0,
}
local FRAME_BUFFERS = 3
local get_time = system.GetElapsedTime
local Header = ffi.typeof([[struct {
	float color[3];
	float strength;
	float end_color[3];
	float life;
	float core_color[3];
	float start;
	float center[3];
	float spread;
	float velocity[3];
	float seed;
	float bands;
	float band_width;
	float band_reach;
	float sheet;
	float streaks;
	float erosion;
	float grain;
	float head_fade;
	float exposure_compensation;
	float taper;
	float flame;
	float frost;
	float goo;
	float veil;
	float wind;
	float water;
	float dark;
	float corrupt;
	float corrupt_pixels;
	float corrupt_split;
	float tech;
	float length;
	int32_t count;
	int32_t head;
	int32_t live;
}]])
local HEADER_BYTES = ffi.sizeof(Header) * ribbons.MAX_RIBBONS
local SAMPLE_FLOATS = 12
local SAMPLE_BYTES = SAMPLE_FLOATS * 4
local SAMPLES_BYTES = ribbons.MAX_RIBBONS * ribbons.MAX_SAMPLES * SAMPLE_BYTES
local headers = ffi.typeof("$[?]", Header)(ribbons.MAX_RIBBONS)
local samples = ffi.new("float[?]", ribbons.MAX_RIBBONS * ribbons.MAX_SAMPLES * SAMPLE_FLOATS)
local active = {}
local free_slots = {}
local high_water = 0
local buffers = {}
local current_buffer
local META = {}
META.__index = META

for i = ribbons.MAX_RIBBONS - 1, 0, -1 do
	free_slots[#free_slots + 1] = i
end

local function write_color(destination, color)
	destination[0], destination[1], destination[2] = color.r or color[1], color.g or color[2], color.b or color[3]
end

local function get(config, key)
	local value = config[key]

	if value == nil then return ribbons.DEFAULTS[key] end

	return value
end

local function take_oldest()
	local oldest = active[1]
	oldest:Free()
	return table.remove(free_slots)
end

function ribbons.Acquire(config)
	local slot = table.remove(free_slots) or take_oldest()
	local header = headers[slot]
	local color = get(config, "Color")
	write_color(header.color, color)
	write_color(header.end_color, get(config, "EndColor") or color)
	write_color(header.core_color, get(config, "CoreColor"))
	header.strength = get(config, "Strength")
	header.life = get(config, "Life")
	header.start = get_time()
	header.spread = get(config, "Spread")
	header.velocity[0], header.velocity[1], header.velocity[2] = 0, 0, 0
	header.center[0], header.center[1], header.center[2] = 0, 0, 0
	header.seed = math.random() * 64
	header.bands = get(config, "Bands")
	header.band_width = get(config, "BandWidth")
	header.band_reach = get(config, "BandReach")
	header.sheet = get(config, "Sheet")
	header.streaks = get(config, "Streaks")
	header.erosion = get(config, "Erosion")
	header.grain = get(config, "Grain")
	header.head_fade = get(config, "Head")
	header.exposure_compensation = get(config, "ExposureCompensation")
	header.taper = get(config, "Taper")
	header.flame = get(config, "Flame")
	header.frost = get(config, "Frost")
	header.goo = get(config, "Goo")
	header.veil = get(config, "Veil")
	header.wind = get(config, "Wind")
	header.water = get(config, "Water")
	header.dark = get(config, "Dark")
	header.corrupt = get(config, "Corrupt")
	header.corrupt_pixels = get(config, "CorruptPixels")
	header.corrupt_split = get(config, "CorruptSplit")
	header.tech = get(config, "Tech")
	header.length = 1
	header.count = math.min(get(config, "Samples"), ribbons.MAX_SAMPLES)
	header.head = 0
	header.live = 0
	local self = setmetatable({slot = slot, primed = false, distance = 0, ends = math.huge}, META)
	active[#active + 1] = self
	high_water = math.max(high_water, slot + 1)
	return self
end

local function write_sample(slot, index, base, tip, time, intensity, distance)
	local o = (slot * ribbons.MAX_SAMPLES + index) * SAMPLE_FLOATS
	samples[o], samples[o + 1], samples[o + 2], samples[o + 3] = base.x, base.y, base.z, time
	samples[o + 4], samples[o + 5], samples[o + 6], samples[o + 7] = tip.x, tip.y, tip.z, intensity
	samples[o + 8] = distance
end

-- the center is what the sweep goes around, so that the few places a fast blade was at are joined by arcs
function META:Push(base, tip, center, intensity)
	local slot = self.slot
	local header = headers[slot]
	local now = get_time()
	header.center[0], header.center[1], header.center[2] = center.x, center.y, center.z

	if not self.primed then
		self.primed = true
		header.live = 1

		for i = 0, header.count - 1 do
			write_sample(slot, i, base, tip, now, 0, 0)
		end
	else
		local dx, dy, dz = tip.x - self.x, tip.y - self.y, tip.z - self.z
		self.distance = self.distance + math.sqrt(dx * dx + dy * dy + dz * dz)
		write_sample(slot, header.head, base, tip, now, intensity or 1, self.distance)
		header.head = (header.head + 1) % header.count
		header.length = math.max(self.distance, 0.1)
	end

	self.x, self.y, self.z = tip.x, tip.y, tip.z
end

-- lets go of it: what has been swept ages away and the ribbon frees itself
function META:Finish()
	self.ends = get_time() + headers[self.slot].life
end

function META:Free()
	headers[self.slot].live = 0
	free_slots[#free_slots + 1] = self.slot
	list.remove_value(active, self)
end

function META:SetStrength(strength)
	headers[self.slot].strength = strength
end

-- a sweep drawn without a blade: around position in the plane of right and up, from an angle to another in degrees,
-- between two radii that can differ at its ends (Inner = {from, to}), over Time seconds
function ribbons.Arc(config, position, right, up)
	local self = ribbons.Acquire(config)
	local slot = self.slot
	local header = headers[slot]
	local now = header.start
	local count = header.count
	local inner, outer = config.Inner or 0.6, config.Outer or 1
	local inner_from, inner_to = inner, inner
	local outer_from, outer_to = outer, outer

	if type(inner) == "table" then inner_from, inner_to = inner[1], inner[2] end

	if type(outer) == "table" then outer_from, outer_to = outer[1], outer[2] end

	local from, to = math.rad(config.From or -80), math.rad(config.To or 80)
	local time = config.Time or 0.1
	local lift = config.Lift or 0
	local velocity = config.Velocity or ribbons.DEFAULTS.Velocity
	local squash = config.Squash or 1
	local crescent = config.Crescent or 0
	local delay = config.Delay or 0
	local distance = 0
	local nx, ny, nz = right.y * up.z - right.z * up.y,
	right.z * up.x - right.x * up.z,
	right.x * up.y - right.y * up.x
	header.center[0], header.center[1], header.center[2] = position.x, position.y, position.z
	header.velocity[0], header.velocity[1], header.velocity[2] = velocity.x or velocity[1], velocity.y or velocity[2], velocity.z or velocity[3]
	header.live = 1
	self.primed = true
	local base, tip = {}, {}

	for i = 0, count - 1 do
		local t = i / (count - 1)
		local angle = from + (to - from) * t
		local c, s = math.cos(angle), math.sin(angle) * squash
		local high = outer_from + (outer_to - outer_from) * t
		local low = inner_from + (inner_to - inner_from) * t
		-- a crescent closes to a point at both ends
		low = high - (high - low) * (1 - crescent * (1 - math.sin(t * math.pi) ^ 0.8))
		local rise = lift * t
		base.x = position.x + (right.x * c + up.x * s) * low + nx * rise
		base.y = position.y + (right.y * c + up.y * s) * low + ny * rise
		base.z = position.z + (right.z * c + up.z * s) * low + nz * rise
		tip.x = position.x + (right.x * c + up.x * s) * high + nx * rise
		tip.y = position.y + (right.y * c + up.y * s) * high + ny * rise
		tip.z = position.z + (right.z * c + up.z * s) * high + nz * rise
		distance = distance + math.abs(to - from) / (count - 1) * high
		write_sample(slot, i, base, tip, now + delay + time * t, 1, distance)
	end

	header.length = distance
	self.ends = now + delay + time + header.life
	return self
end

function ribbons.Clear()
	for i = #active, 1, -1 do
		active[i]:Free()
	end
end

function ribbons.GetActiveCount()
	return #active
end

ribbons.name = "blade_ribbons"

function ribbons.IsActive()
	return active[1] ~= nil and render3d.IsPassEnabled("translucent")
end

function ribbons.IsCorrupting()
	if not ribbons.IsActive() then return false end

	for _, ribbon in ipairs(active) do
		if headers[ribbon.slot].corrupt > 0 then return true end
	end

	return false
end

event.AddListener("Update", "blade_ribbons", function()
	local now = get_time()

	for i = #active, 1, -1 do
		if now >= active[i].ends then active[i]:Free() end
	end
end)

event.AddListener("PreDraw3DTranslucent", "blade_ribbons", function()
	if not ribbons.IsActive() then return end

	render3d.ExtendTranslucentDepthRange(0.1, 300)
	local index = system.GetFrameNumber() % FRAME_BUFFERS
	local buffer = buffers[index]

	if not buffer then
		buffer = render.CreateBuffer{
			byte_size = HEADER_BYTES + SAMPLES_BYTES,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "blade_ribbons",
		}
		buffers[index] = buffer
	end

	local mapped = buffer:Map()
	ffi.copy(mapped, headers, HEADER_BYTES)

	for _, ribbon in ipairs(active) do
		local offset = ribbon.slot * ribbons.MAX_SAMPLES * SAMPLE_BYTES
		ffi.copy(
			mapped + HEADER_BYTES + offset,
			ffi.cast("uint8_t *", samples) + offset,
			headers[ribbon.slot].count * SAMPLE_BYTES
		)
	end

	current_buffer = buffer
end)

local draw_block = {
	Name = "ribbon_draw",
	Block = {
		render3d.camera_block,
		render3d.prev_camera_block,
		post_source.pre_exposure_block,
		{"b0_tex", "int"},
		{"moments_tex", "int"},
		{"depth_range", "uint64_t"},
		{"depth_limits", "vec4"},
		{"headers", "uint64_t"},
		{"samples", "uint64_t"},
		{"time", "float"},
		{"depth_tex", "int"},
		{"output_size", "vec2"},
	},
	Write = function(self, block)
		block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
		local output_size = render.GetRenderImageSize()
		block.output_size[0], block.output_size[1] = output_size.x, output_size.y
		local b0, moments = translucent_moments.GetTextures()
		block.b0_tex = self:GetTextureIndex(b0)
		block.moments_tex = self:GetTextureIndex(moments)
		translucent_moments.WriteDepthRange(block)
		local address = current_buffer:GetDeviceAddress()
		block.headers = address
		block.samples = address + HEADER_BYTES
		block.time = get_time()
		return block
	end,
	UploadScope = "frame",
}
local common_glsl = [[
	static const int RIBBON_MAX_SAMPLES = ]] .. ribbons.MAX_SAMPLES .. [[;
	static const int RIBBON_SUBDIVISIONS = ]] .. ribbons.SUBDIVISIONS .. [[;
	static const int RIBBON_ROWS = ]] .. ribbons.ROWS .. [[;
	static const int RIBBON_ROW_VERTICES = ((RIBBON_MAX_SAMPLES - 1) * RIBBON_SUBDIVISIONS + 1) * 2;

	struct RibbonHeader {
		float3 color;
		float strength;
		float3 end_color;
		float life;
		float3 core_color;
		float start;
		float3 center;
		float spread;
		float3 velocity;
		float seed;
		float bands;
		float band_width;
		float band_reach;
		float sheet;
		float streaks;
		float erosion;
		float grain;
		float head_fade;
		float exposure_compensation;
		float taper;
		float flame;
		float frost;
		float goo;
		float veil;
		float wind;
		float water;
		float dark;
		float corrupt;
		float corrupt_pixels;
		float corrupt_split;
		float tech;
		float length;
		int count;
		int head;
		int live;
	};

	struct RibbonSample {
		float3 base;
		float time;
		float3 tip;
		float intensity;
		float distance;
		float3 unused;
	};

	struct RibbonHeaderBuffer_t { RibbonHeader h[]; }; typealias RibbonHeaderBuffer = Ptr<RibbonHeaderBuffer_t>;
	struct RibbonSampleBuffer_t { RibbonSample s[]; }; typealias RibbonSampleBuffer = Ptr<RibbonSampleBuffer_t>;
]]
local vertex_glsl = common_glsl .. [[
	RibbonSample ribbon_sample(int slot, RibbonHeader header, int logical) {
		int index = clamp(logical, 0, header.count - 1);
		return RibbonSampleBuffer(ribbon_draw.samples).s[slot * RIBBON_MAX_SAMPLES + (header.head + index) % header.count];
	}

	// through the samples around the center, with the distance to it blended on its own so an arc keeps its radius
	float3 ribbon_curve(float3 p0, float3 p1, float3 p2, float3 p3, float u) {
		float3 a = -p0 + p2;
		float3 b = 2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3;
		float3 c = -p0 + 3.0 * p1 - 3.0 * p2 + p3;
		float3 position = 0.5 * (2.0 * p1 + a * u + b * u * u + c * u * u * u);
		float reach = length(position);
		return reach > 1e-3 ? position / reach * lerp(length(p1), length(p2), u) : position;
	}

	void main() {
		int slot = instance_id;
		RibbonHeader header = RibbonHeaderBuffer(ribbon_draw.headers).h[slot];
		clip_position = float4(2.0, 2.0, 2.0, 1.0);
		out_position = float3(0.0);
		out_strip = float4(0.0);
		out_slot = float(slot);
		out_motion = float2(0.0);

		if (header.live == 0) return;

		// one strip a row, joined by two vertices that repeat the last of a row and the first of the next
		int row = vertex_id / (RIBBON_ROW_VERTICES + 2);
		int corner = vertex_id % (RIBBON_ROW_VERTICES + 2);

		if (corner == RIBBON_ROW_VERTICES) corner--;

		if (corner > RIBBON_ROW_VERTICES) {
			row++;
			corner = 0;
		}

		float s = min(float(corner >> 1) / float(RIBBON_SUBDIVISIONS), float(header.count - 1));
		int j = min(int(floor(s)), header.count - 2);
		float u = s - float(j);
		RibbonSample s0 = ribbon_sample(slot, header, j - 1);
		RibbonSample s1 = ribbon_sample(slot, header, j);
		RibbonSample s2 = ribbon_sample(slot, header, j + 1);
		RibbonSample s3 = ribbon_sample(slot, header, j + 2);
		float3 center = header.center;
		float3 base = ribbon_curve(s0.base - center, s1.base - center, s2.base - center, s3.base - center, u);
		float3 tip = ribbon_curve(s0.tip - center, s1.tip - center, s2.tip - center, s3.tip - center, u);
		// a little wider than the blade, so the band along its tip has room to glow
		float across = lerp(-0.04, 1.10, float(row + (corner & 1)) / float(RIBBON_ROWS));
		float3 offset = lerp(base, tip, across);
		float reach = length(offset);
		float since = max(ribbon_draw.time - header.start, 0.0);
		offset += reach > 1e-3 ? offset / reach * header.spread * since : float3(0.0);
		float3 world = center + offset + header.velocity * since;
		float sample_age = saturate((ribbon_draw.time - lerp(s1.time, s2.time, u)) / header.life);
		// slime and water fall
		world.y -= (header.goo + header.water * 0.5) * 4.9 * sample_age * sample_age * header.life * header.life;
		world.y += header.flame * sample_age * sample_age * header.life * 0.9;
		out_position = world;
		out_strip = float4(across, (ribbon_draw.time - lerp(s1.time, s2.time, u)) / header.life, lerp(s1.distance, s2.distance, u), lerp(s1.intensity, s2.intensity, u));
		float4 clip = mul(float4(world, 1.0), mul(ribbon_draw.view, ribbon_draw.projection));
		float4 prev_clip = mul(float4(world, 1.0), mul(ribbon_draw.prev_view, ribbon_draw.prev_projection));
		out_motion = clip.w > 0.0001 && prev_clip.w > 0.0001 ? (clip.xy / clip.w - prev_clip.xy / prev_clip.w) * 0.5 : float2(0.0);
		clip_position = clip;
	}
]]

function ribbons.Draw(pipeline, cmd)
	if not pipeline or not current_buffer then return end

	pipeline:UploadConstants()
	cmd:Draw(
		(((ribbons.MAX_SAMPLES - 1) * ribbons.SUBDIVISIONS + 1) * 2 + 2) * ribbons.ROWS - 2,
		high_water,
		0,
		0
	)
end

local vertex_stage = {
	Outputs = {
		{"position", "vec3"},
		{"strip", "vec4"},
		{"slot", "float"},
		{"motion", "vec2"},
	},
	UniformBuffers = {draw_block},
	Shader = vertex_glsl,
}

function ribbons.BuildPasses()
	return {
		{
			Name = "blade_ribbons_accumulate",
			DrawInPrerender = false,
			DontCreateFramebuffers = true,
			ColorFormat = {
				{"r16g16b16a16_sfloat", {"color", "rgba"}},
				{"r16g16b16a16_sfloat", {"motion", "rgba"}},
				{"r16g16b16a16_sfloat", {"additive", "rgba"}},
				{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
			},
			DepthFormat = gbuffer_layout.DEPTH_FORMAT,
			Topology = "triangle_strip",
			Vertex = vertex_stage,
			Fragment = {
				UniformBuffers = {draw_block},
				Shader = common_glsl .. glsl_common.GetHashGLSL() .. post_source.GetPreExposureGLSL("ribbon_draw") .. exposure_compensation.GetGLSL() .. translucent_moments.GLSL .. render3d.GetEmissiveGLSL() .. [[
					float ribbon_hash(int2 c) {
						return pcg_unorm(pcg3d(uint3(uint2(c + 4096), 71u)).x);
					}

					float ribbon_noise(float2 p) {
						int2 c = int2(floor(p));
						float2 f = frac(p);
						f = f * f * (3.0 - 2.0 * f);
						return lerp(
							lerp(ribbon_hash(c), ribbon_hash(c + int2(1, 0)), f.x),
							lerp(ribbon_hash(c + int2(0, 1)), ribbon_hash(c + int2(1, 1)), f.x),
							f.y
						);
					}

					// how thick the slime is, below 0 there is none: a sheet that is thickest by the tip, whose holes grow until
					// only strings along the swing are left, and then lumps on them
					float ribbon_goo(RibbonHeader header, float along, float across, float age, float shown) {
						float x = along * header.grain + header.seed;
						float bend = (ribbon_noise(float2(x * 1.6 + 3.0, across * 2.0)) - 0.5) * 0.22 + (ribbon_noise(float2(x * 5.0 + 23.0, across * 4.0)) - 0.5) * 0.07;
						float y = across + bend;
						float strings = ribbon_noise(float2(x * 0.9, y * 15.0 + header.seed * 3.1));
						float lumps = ribbon_noise(float2(x * 5.5 + 40.0, y * 9.0));
						float holes = ribbon_noise(float2(x * 2.4 + 80.0, y * 6.0));
						float torn = smoothstep(0.0, 0.5, age);
						float body = lerp(holes * 0.5 + strings * 0.35 + lumps * 0.15, strings * 0.6 + lumps * 0.4, torn);
						float lip = exp(-abs(y - 0.93) * 18.0) * 0.3;
						float place = smoothstep(0.45, 1.0, y) * 0.36 + lip * (1.0 - age * 0.5);
						float end = smoothstep(0.98, 1.06, y) * 1.5 + smoothstep(0.35, 0.1, y);
						return body * 1.25 + place - 0.93 - age * 0.45 - (1.0 - shown) * 0.5 - end;
					}

					// loose drops, a cell of p has one or none and they are drawn out along x
					float ribbon_drops(float2 p, float chance) {
						float2 c = floor(p);
						int2 cell = int2(c);
						float size = lerp(0.1, 0.32, ribbon_hash(cell + int2(311, 0)));
						float2 middle = 0.35 + 0.3 * float2(ribbon_hash(cell + int2(0, 97)), ribbon_hash(cell + int2(53, 193)));
						float away = length((p - c - middle) * float2(0.7, 1.0)) / size;
						float soft = clamp(fwidth(p.y) / size, 0.25, 1.0);
						return step(ribbon_hash(cell), chance) * (1.0 - smoothstep(1.0 - soft, 1.0 + soft * 0.3, away));
					}

					// distance to a sign nobody can read: a line that goes on between the points of a small grid
					float ribbon_sign(float2 p, int2 cell) {
						float best = 9.0;
						float2 from = float2(0.0);

						for (int i = 0; i < 6; i++) {
							int2 at = cell * 7 + int2(i * 131, i * 57);
							float2 to = (floor(float2(ribbon_hash(at), ribbon_hash(at + int2(19, 401))) * float2(2.99, 3.99)) - float2(1.0, 1.5)) * float2(0.3, 0.27);

							if (i > 0 && ribbon_hash(at + int2(77, 5)) < 0.85) {
								float2 way = to - from;
								best = min(best, length(p - from - way * saturate(dot(p - from, way) / max(dot(way, way), 1e-4))));
							}

							from = to;
						}

						return best;
					}

					void main() {
						RibbonHeader header = RibbonHeaderBuffer(ribbon_draw.headers).h[int(in_slot + 0.5)];
						float across = in_strip.x;
						float age = in_strip.y;
						float along = in_strip.z;
						float pixel = clamp(fwidth(across), 1e-4, 0.2);
						set_color(float4(0.0));
						set_motion(float4(0.0));
						set_additive(float4(0.0));
						set_modulate(float4(1.0));

						if (age < 0.0 || age >= 1.0 || in_strip.w <= 0.0) return;

						float left = 1.0 - age;
						float grown = header.taper > 0.0 ? smoothstep(0.0, header.taper, along / header.length) : 1.0;
						float2 grain = float2(along * header.grain + header.seed, across * 13.0 + header.seed * 3.1);
						float noise = ribbon_noise(grain) * 0.6 + ribbon_noise(grain * float2(2.3, 3.1) + 17.0) * 0.4;
						float hair = ribbon_noise(float2(along * header.grain * 0.45 + 31.0, across * 74.0 + header.seed));
						float inside = smoothstep(0.0, 0.25, across) * (1.0 - smoothstep(0.99, 1.0 + pixel * 2.0, across));
						float profile = inside * (0.25 + 0.75 * across * across);
						float torn = lerp(1.0, smoothstep(-0.16, 0.12, noise - (age * 1.35 - 0.28)), header.erosion);
						float sheet = profile * pow(left, 2.4) * (0.35 + 0.65 * smoothstep(0.3, 0.75, noise)) * header.sheet;
						float hairs = profile * pow(left, 1.7) * pow(smoothstep(0.55, 1.0, hair), 1.6) * header.streaks;
						float core = 0.0;
						float halo = 0.0;
						int count = int(header.bands + 0.5);

						for (int i = 0; i < count; i++) {
							float order = float(i) / float(max(count, 1));
							float jitter = ribbon_hash(int2(i, int(header.seed * 16.0)));
							float place = 0.975 - order * header.band_reach - (i > 0 ? jitter * 0.09 : 0.0);
							// they drift apart and wander as they fade
							place += age * (jitter - 0.6) * 0.10 + (ribbon_noise(float2(along * 0.8 + float(i) * 9.0, header.seed)) - 0.5) * 0.05 * age;
							float last = 1.0 - order * 0.55 * (0.6 + 0.4 * jitter);
							float rest = saturate(1.0 - age / last);
							float width = header.band_width * (i == 0 ? 1.0 : 0.38 + 0.4 * jitter) * pow(rest, 0.75) * lerp(0.15, 1.0, grown) + 1e-4;
							float distance_to = abs(across - place);
							float drawn = max(width, pixel * 0.75);
							// a band thinner than a pixel is drawn a pixel wide and as much darker
							float line = (1.0 - smoothstep(drawn * 0.45, drawn + pixel, distance_to)) * width / drawn;
							float bright = pow(rest, 1.25) * (i == 0 ? 1.0 : 0.62 - 0.25 * order);
							core += line * bright;
							halo += exp(-distance_to * distance_to / (width * width * 9.0 + 1e-5)) * bright * bright * 0.13;
						}

						float head = exp(-age * 22.0) * inside;
						float rise = header.head_fade > 0.0 ? smoothstep(0.0, header.head_fade, age) : 1.0;
						float3 tint = lerp(header.end_color, header.color, pow(left, 1.4));
						float heat = saturate(pow(left, 2.0) * 1.35);
						// what is not the core is deeper in color, so that it stays colored where many layers add up
						float3 deep = tint * lerp(tint, float3(1.0), 0.15);
						float3 light = deep * (sheet + hairs * 0.9 + halo) * torn;
						light += lerp(tint, header.core_color, heat) * core * lerp(torn, 1.0, left * 0.5) * 2.6;
						light += deep * head * (0.3 + hair) * header.sheet * 2.0;
						light *= header.strength * in_strip.w * rise * grown;

						float hidden = 0.0;

						if (header.flame > 0.0) {
							float run = ribbon_draw.time * 1.7;
							// strands that run along the swing and curl apart as they get older
							float2 flow = float2(along * header.grain * 0.45 - run * 0.4 + header.seed, across * 7.5 + header.seed * 3.1);
							float2 warp = float2(ribbon_noise(flow * 0.9 + 5.0), ribbon_noise(flow * 0.9 + 31.0)) - 0.5;
							flow += warp * float2(0.6, 1.8 + age * 3.0);
							float2 rough = float2(ribbon_noise(flow * float2(2.2, 1.6) + 71.0), ribbon_noise(flow * float2(4.0, 3.0) + 83.0)) - 0.5;
							flow.y += rough.x * 0.9 + rough.y * 0.35;
							float wide = 1.0 - abs(ribbon_noise(flow) * 2.0 - 1.0);
							float fine = 1.0 - abs(ribbon_noise(flow * float2(1.9, 2.7) + warp * 1.5 + 13.0) * 2.0 - 1.0);
							float lumps = smoothstep(0.25, 0.75, ribbon_noise(float2(along * header.grain * 2.2 + 91.0, across * 4.0 - run)));
							// where the noise is flat a ridge would be a blob
							float strands = pow(wide, 9.0) * pow(1.0 - abs(ribbon_noise(flow * float2(0.7, 1.6) + 57.0) - 0.5), 3.0) * (0.2 + 0.8 * lumps) + pow(fine, 7.0) * 0.5 * (1.0 - lumps * 0.5);
							float haze = ribbon_noise(flow * 1.3 + 47.0);
							haze = haze * haze * haze * (0.04 + 0.4 * lumps);
							float place = smoothstep(0.3 + warp.x * 0.5, 1.0, across) * (1.0 - smoothstep(0.9, 1.08, across + warp.y * 0.2));
							float edge_line = exp(-abs(across - 0.96 - warp.y * 0.1 * (0.3 + age)) * lerp(26.0, 60.0, age)) * pow(left, 1.5);
							float torn_away = smoothstep(age * 1.1 - 0.25, age * 1.1 + 0.25, haze * 1.2 + strands * 0.5 + 0.3 * (1.0 - age));
							float body = ((strands + haze) * place * torn_away + edge_line * 0.9) * pow(left, 1.3);
							body *= smoothstep(0.02, 0.2, body);
							body /= 1.0 + body * 0.45;
							float3 fire = lerp(header.end_color * 0.7, header.color, smoothstep(0.05, 0.45, body));
							fire = lerp(fire, header.core_color * 2.4, smoothstep(0.4, 1.1, body)) * body;
							light = lerp(light, fire * header.strength * in_strip.w * grown, header.flame);
							hidden = header.flame * saturate(body * 1.2) * saturate(in_strip.w * grown) * 0.6;
						}

						if (header.frost > 0.0) {
							// slanted splinters. Their edges stay straight: bent by noise they look like bubbles
							float2 at = float2(along * header.grain * 5.5 + across * 5.0 + header.seed, across * 34.0 + header.seed * 3.1);
							int2 base = int2(floor(at));
							float nearest = 8.0;
							float second = 8.0;
							int2 id = base;
							float2 away = float2(0.0);

							for (int y = -1; y <= 1; y++) {
								for (int x = -1; x <= 1; x++) {
									int2 c = base + int2(x, y);
									float2 d = float2(c) + float2(ribbon_hash(c), ribbon_hash(c + int2(913, 377))) - at;
									float far = dot(d, d);

									if (far < nearest) {
										second = nearest;
										nearest = far;
										id = c;
										away = d;
									} else if (far < second) {
										second = far;
									}
								}
							}

							float split = sqrt(second) - sqrt(nearest);
							float chance = ribbon_hash(id + int2(57, 1201));
							float shade = ribbon_hash(id + int2(2203, 419));
							// each goes at its own time, those by the hilt first
							float ends = 0.25 + 0.75 * chance;
							float shrunk = smoothstep(ends - 0.4, ends, age) * 0.75;
							float softness = max(fwidth(at.y) * 1.5, 0.04);
							float plate = smoothstep(shrunk, shrunk + softness, split) * step(age, ends);
							// most are nearly clear, a few catch the light
							float facet = 0.02 + 0.8 * pow(shade, 9.0) * (0.4 + 0.6 * saturate(dot(away, float2(0.6, 0.8)) + 0.5)) + 0.1 * shade * shade;
							float crack = exp(-abs(split - shrunk) * 16.0) * step(age, ends);
							float drift = ribbon_noise(float2(along * header.grain * 1.1 + 51.0, across * 3.0 + header.seed));
							float place = smoothstep(0.35, 1.0, across + (drift - 0.5) * 0.7) * (1.0 - smoothstep(0.985, 1.0 + pixel * 2.0, across));
							float streaks = ribbon_noise(float2(along * header.grain * 0.9 + 7.0, across * 40.0 + header.seed)) * 0.6 + hair * 0.4;
							float haze = (0.12 + 0.9 * streaks * streaks * streaks) * smoothstep(0.15, 0.85, drift) * pow(left, 1.4);
							float edge_line = exp(-abs(across - 0.975) * lerp(70.0, 130.0, age)) * pow(left, 2.0) * (0.15 + 0.5 * noise);
							float body = ((facet * plate + crack * 0.45 * shade * shade * shade) * (0.25 + 1.1 * drift) * left + haze) * place + edge_line * 0.9;
							body /= 1.0 + body * 0.4;
							float3 ice = lerp(header.end_color, header.color, smoothstep(0.04, 0.4, body));
							ice = lerp(ice, header.core_color * 1.6, smoothstep(0.4, 1.0, body)) * body;
							light = lerp(light, ice * header.strength * in_strip.w * grown, header.frost);
							hidden = header.frost * saturate(body) * saturate(in_strip.w * grown) * 0.5;
						}

						if (header.goo > 0.0) {
							float shown = grown * saturate(in_strip.w);
							float2 e = float2(0.03, 0.012);
							float field = ribbon_goo(header, along, across, age, shown);
							float2 slope = float2(ribbon_goo(header, along + e.x, across, age, shown), ribbon_goo(header, along, across + e.y, age, shown)) - field;
							float thick = saturate(field * 3.0);
							float3 normal = normalize(float3(-slope * float2(10.0, 9.0), 0.4));
							float lit = saturate(dot(normal, normalize(float3(-0.45, 0.7, 0.55))));
							float through = saturate(dot(normal, normalize(float3(0.5, -0.75, 0.35))));
							float wet = pow(saturate(dot(normal, normalize(float3(-0.3, 0.5, 0.95)))), 50.0);
							float cover = smoothstep(0.0, max(fwidth(field) * 1.5, 0.015), field);
							float3 goo = lerp(header.end_color, header.color, saturate(lit * lit * lit + 0.15 * (1.0 - thick)));
							goo += header.color * float3(1.4, 1.15, 1.4) * through * through * 0.6;
							goo += header.core_color * wet * 1.8;
							light = lerp(light, goo * cover * header.strength, header.goo);
							hidden = header.goo * cover * lerp(0.7, 0.95, thick);
						}

						if (header.veil > 0.0) {
							float x = along * header.grain + header.seed;
							float2 sway = float2(ribbon_noise(float2(x * 0.7, across * 2.0 + 11.0)), ribbon_noise(float2(x * 1.7 + 40.0, across * 3.0))) - 0.5;
							float fold = ribbon_noise(float2(x * 0.45 + sway.x, across * 6.0 + sway.y * 1.2 + header.seed * 3.1));
							float crest = 1.0 - abs(fold * 2.0 - 1.0);
							// a crest has a sharp side and one that falls off, as cloth has
							float silk = pow(crest, 7.0) * 0.8 + pow(crest, 2.5) * 0.07 * step(0.5, fold);
							float threads = ribbon_noise(float2(x * 0.35 + 7.0, (across + sway.x * 0.1) * 60.0));
							silk += threads * threads * threads * 0.22;
							float place = smoothstep(0.35, 1.0, across + sway.y * 0.3);
							place *= place * (1.0 - smoothstep(0.985, 1.0 + pixel * 2.0, across));
							float2 at = float2(along * 42.0, across * 34.0);
							float grit = ribbon_noise(at * 0.8) * 0.2 + fold * 0.3 + ribbon_noise(float2(x * 1.4 + 60.0, across * 7.0)) * 0.5;
							float gone = age * 1.35 - 0.25;
							float keep = smoothstep(gone - 0.3, gone + 0.3, grit);
							// what comes off it is dust
							int2 cell = int2(floor(at));
							float2 spot = frac(at) - 0.25 - 0.5 * float2(ribbon_hash(cell), ribbon_hash(cell + int2(313, 71)));
							float chance = ribbon_hash(cell + int2(57, 1201));
							float speck = exp(-dot(spot, spot) * 60.0) * step(0.72, chance) * (1.0 - keep) * smoothstep(1.0, 0.55, age + chance * 0.2);
							float edge_line = exp(-abs(across - 0.97) * lerp(60.0, 130.0, age)) * pow(left, 1.6);
							float body = silk * place * keep * pow(left, 1.4) + edge_line * 0.8 + speck * place * 0.9;
							body /= 1.0 + body * 0.35;
							float3 glow = lerp(header.end_color, header.color, smoothstep(0.03, 0.35, body));
							glow = lerp(glow, header.core_color * 1.5, smoothstep(0.35, 0.9, body)) * body;
							float shown = saturate(in_strip.w * grown);
							light = lerp(light, glow * header.strength * shown, header.veil);
							hidden = header.veil * smoothstep(0.02, 0.5, body) * shown * 0.4;
						}

						if (header.wind > 0.0) {
							float x = along * header.grain + header.seed;
							// straight behind the blade, it only starts to curl when it is left alone
							float loose = age * (0.35 + 0.65 * age);
							float2 curl = float2(ribbon_noise(float2(x * 1.1, across * 2.5 + 11.0 + age)), ribbon_noise(float2(x * 2.6 + 40.0, across * 5.0 - age))) - 0.5;
							float y = across + (curl.x * 0.5 + curl.y * 0.22) * loose;
							float body = 0.0;

							for (int i = 0; i < 2; i++) {
								float scale = i == 0 ? 21.0 : 52.0;
								float order = float(i);
								float2 at = float2(x * (0.5 + 0.35 * order) + order * 19.0, y * scale + header.seed * 3.1);
								float row = floor(at.y);
								float jitter = ribbon_hash(int2(int(row), 517 + i));
								// a line in most rows, thick in the middle and gone at both ends
								float run = ribbon_noise(float2(at.x * 2.2 + jitter * 40.0, row * 7.0 + order));
								float shown = smoothstep(0.45 + age * 0.4, 0.9 + age * 0.1, run);
								float wide = lerp(0.03, 0.26, shown) * (0.25 + 0.75 * jitter * jitter);
								float off = abs(frac(at.y) - 0.5 - (jitter - 0.5) * 0.3);
								float soft = max(fwidth(at.y), 0.02);
								float line = 1.0 - smoothstep(wide * 0.4, wide + soft, off);
								body += line * shown * (i == 0 ? 1.0 : 0.45) * wide / (wide + soft * 0.5);
							}

							float place = smoothstep(0.2, 0.95, y) * (1.0 - smoothstep(0.985, 1.0 + pixel * 2.0, across));
							float edge_line = exp(-abs(across - 0.972) * lerp(80.0, 150.0, age)) * pow(left, 3.0) * (0.4 + 0.6 * noise);
							float haze = smoothstep(0.4, 0.9, noise) * 0.07;
							body = (body + haze) * place * pow(left, 1.3) + edge_line * 0.9;
							body /= 1.0 + body * 0.3;
							float3 air = lerp(header.end_color, header.color, smoothstep(0.03, 0.35, body));
							air = lerp(air, header.core_color * 1.4, smoothstep(0.4, 1.0, body)) * body;
							float shown = saturate(in_strip.w * grown);
							light = lerp(light, air * header.strength * shown, header.wind);
							hidden = header.wind * smoothstep(0.05, 0.7, body) * shown * 0.3;
						}

						if (header.water > 0.0) {
							// a film too thin to have lumps, streaked by its flow, which wears off into froth and spray
							float shown = grown * saturate(in_strip.w);
							float x = along + header.seed;
							float y = across + (ribbon_noise(float2(x * 1.7, across * 3.0)) - 0.5) * 0.05 * (0.4 + age * 2.0);
							float flow = ribbon_noise(float2(x * 1.4 + 9.0, y * 8.0));
							float streak = ribbon_noise(float2(x * 1.8, y * 44.0)) * 0.55 + ribbon_noise(float2(x * 4.0 + 31.0, y * 105.0)) * 0.45;
							float froth = ribbon_noise(float2(x * 34.0, y * 42.0)) * 0.55 + ribbon_noise(float2(x * 85.0 + 7.0, y * 100.0)) * 0.45;
							float wear = age * 1.1 + (1.0 - shown) * 0.7 + (1.0 - smoothstep(0.45, 0.95, y)) * 0.55;
							float film = smoothstep(wear - 0.2, wear + 0.35, flow * 0.45 + streak * 0.55 + 0.1) * (1.0 - smoothstep(0.97, 1.01, y));
							float threads = film * smoothstep(0.52, 0.85, streak);
							float crest = exp(-abs(y - 0.965) * 30.0) * (1.0 - age) + threads * 0.35 + smoothstep(0.1, 0.5, age) * film * 0.3;
							float foam = smoothstep(0.75, 1.15, froth + crest * 0.75) * smoothstep(0.0, 0.3, crest) * shown;
							float fly = y - age * 0.07;
							float chance = exp(-abs(fly - 0.95) * 13.0) * smoothstep(0.0, 0.3, age) * (1.0 - age) * shown * 0.55;
							float drops = max(ribbon_drops(float2(x * 48.0, fly * 80.0), chance * 0.5) * 0.7, ribbon_drops(float2(x * 95.0 + 5.0, fly * 150.0), chance) * 0.55);
							float white = max(foam, drops);
							float3 water = header.end_color * film * 0.3 + header.color * (film * 0.16 + threads * 0.4);
							water = lerp(water, header.core_color * 0.8, white * 0.8);
							light = lerp(light, water * header.strength, header.water);
							hidden = header.water * max(film * 0.16 + threads * 0.22, white * 0.7);
						}

						if (header.dark > 0.0) {
							float shown = grown * saturate(in_strip.w);
							float x = along + header.seed;
							float2 drag = float2(ribbon_noise(float2(x * 2.6, across * 5.0 + age * 1.5)), ribbon_noise(float2(x * 3.1 + 31.0, across * 4.0 - age * 1.5))) - 0.5;
							float2 q = float2(x, across) + drag * float2(0.3, 0.12) * (0.35 + age);
							// fibres along the swing that get as fine across as there are pixels for
							float rot = 0.0;
							float weight = 0.5;
							float2 octave = q * float2(1.5, 17.0);

							for (int i = 0; i < 7; i++) {
								float seen = 1.0 - smoothstep(0.25, 0.7, octave.y / max(abs(q.y), 0.05) * pixel);
								rot += weight * lerp(0.5, ribbon_noise(octave + float(i) * 17.3), seen);
								octave *= float2(2.35, 1.85);
								weight *= 0.74;
							}

							rot = (rot * 0.592 - 0.5) * 1.35 + 0.5;

							float body = smoothstep(0.42, 0.86, across) * (1.0 - smoothstep(0.96, 1.08, across));
							float gone = 0.98 - body * shown * (0.61 - 0.46 * age);
							float by = rot - gone;
							float black = smoothstep(0.0, 0.03, by);
							float eats = exp(-abs(by - 0.012) * 170.0) * smoothstep(0.5, 0.75, ribbon_noise(q * float2(7.0, 24.0) + 50.0));
							// roots in what is left
							float root = abs(ribbon_noise(q * float2(5.0, 30.0) + 80.0) - 0.5) + abs(ribbon_noise(q * float2(16.0, 70.0) + 13.0) - 0.5) * 0.35;
							root = (1.0 - smoothstep(0.02, 0.05, root)) * black;
							// and script too fine to read, in places
							float2 page = float2(x * 58.0, across * 50.0);
							int2 cell = int2(floor(page));
							float written = 1.0 - smoothstep(0.03, 0.03 + clamp(fwidth(page.y), 0.04, 0.5), ribbon_sign(frac(page) - 0.5, cell + int2(0, int(ribbon_hash(cell) * 40.0))));
							written *= black * smoothstep(0.5, 0.62, ribbon_noise(q * float2(2.5, 7.0) + 5.0)) * (1.0 - age);
							float3 glow = header.color * (eats * 0.9 + root * 0.35 + written * 0.4) + header.core_color * eats * eats * 0.35;
							light = lerp(light, glow * header.strength * shown, header.dark);
							hidden = header.dark * black * 0.97;
						}

						if (header.tech > 0.0) {
							float shown = grown * saturate(in_strip.w);
							int beat = int(ribbon_draw.time * 15.0);
							float place = smoothstep(0.5, 0.97, across) * step(across, 1.0);
							// as many rows as there are pixels for
							float rows = 220.0 / exp2(ceil(max(log2(pixel * 220.0), 0.0)));
							int row = int(floor(across * rows));
							int band = int(floor(across * 46.0));
							float slip = step(ribbon_hash(int2(band, beat)), 0.25) * (ribbon_hash(int2(band + 90, beat)) - 0.5) * (0.1 + age * 0.6);
							float wear = age * 0.75 + (1.0 - place) * 0.75 + (1.0 - shown) * 0.5;
							float3 rgb = float3(0.0);

							for (int i = 0; i < 3; i++) {
								// the channels are read from places that drift apart
								float x = along + header.seed + slip + float(i - 1) * (0.02 + age * 0.14);
								float run = ribbon_noise(float2(x * 1.5 + ribbon_hash(int2(row, 7)) * 40.0, float(row) * 7.0)) * 0.7 + ribbon_noise(float2(x * 11.0, float(row) * 3.0)) * 0.3;
								int2 cell = int2(int(floor(x * 9.0 + ribbon_hash(int2(band, 3)) * 5.0)), band);
								float solid = step(ribbon_hash(cell), (1.0 - wear) * 1.2 - 0.55);
								rgb[i] = max(solid, step(wear + 0.12, run) * (0.35 + 0.65 * ribbon_hash(int2(row, 19 + i))));
							}

							float2 at = float2(along + header.seed + slip, across);
							float2 blocks = at * float2(7.0, 34.0);
							float2 wedges = at * float2(3.5, 7.0) + float2(0.0, floor(at.x * 3.5) * 0.37);
							int2 wedge = int2(floor(wedges));
							// blocks, and larger wedges
							float turned = ribbon_hash(wedge + int2(900, beat / 3)) * 6.2831853;
							float black = max(
								step(ribbon_hash(int2(floor(blocks)) + int2(700, beat / 3)), 0.14),
								step(ribbon_hash(wedge + int2(800, beat / 3)), 0.3) * step(0.08, dot(frac(wedges) - 0.5, float2(cos(turned), sin(turned))))
							) * place * step(age, 0.85) * step(0.05, shown);
							rgb *= 1.0 - black;
							light = lerp(light, rgb * header.core_color * header.strength, header.tech);
							hidden = header.tech * max(black * 0.96, max(rgb.r, max(rgb.g, rgb.b)) * 0.85);
						}

						int2 texel = int2(frag_position.xy);
						float transmittance = moments_transmittance(
							fetch_texel(TEXTURE(ribbon_draw.b0_tex), texel, 0).r,
							fetch_texel(TEXTURE(ribbon_draw.moments_tex), texel, 0),
							moments_warp_depth(distance(in_position, ribbon_draw.camera_position), moments_depth_warp(ribbon_draw.depth_range, ribbon_draw.depth_limits))
						);
						float3 emission = min(light * EMISSIVE_REFERENCE_LUMINANCE, float3(EMISSIVE_MAX_LUMINANCE)) * get_pre_exposure() * effect_exposure_gain(ribbon_draw.pre_exposure_tex, header.exposure_compensation);
						float coverage = max(saturate(dot(light, float3(0.3333)) * 2.0), hidden);
						set_motion(float4(in_motion * coverage, coverage, 0.0) * transmittance);
						set_additive(float4(min(emission, float3(65504.0)), 0.0) * transmittance);
						set_modulate(float4(float3(1.0 - hidden * transmittance), 1.0));
					}
				]],
			},
			CullMode = "none",
			Blend = true,
			SrcColorBlendFactor = "one",
			DstColorBlendFactor = "one",
			ColorBlendOp = "add",
			SrcAlphaBlendFactor = "one",
			DstAlphaBlendFactor = "one",
			AlphaBlendOp = "add",
			ColorBlend = {
				attachments = {
					{},
					translucent_moments.ADDITIVE,
					translucent_moments.ADDITIVE,
					translucent_moments.MULTIPLY,
				},
			},
			DepthTest = true,
			DepthWrite = false,
			DepthCompareOp = "greater_or_equal",
		},
	}
end

-- how far aside the picture is to be taken from, along the swing
function ribbons.BuildCorruptionPass()
	return {
		Name = "blade_ribbons_corruption",
		DrawInPrerender = false,
		DontCreateFramebuffers = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"look", "rgba"}},
		},
		Topology = "triangle_strip",
		Vertex = vertex_stage,
		Fragment = {
			UniformBuffers = {draw_block},
			Shader = common_glsl .. glsl_common.GetHashGLSL() .. [[
				float random(int a, int b) {
					return pcg_unorm(pcg3d(uint3(uint2(int2(a, b) + 4096), 71u)).x);
				}

				float smooth_random(float2 p) {
					int2 c = int2(floor(p));
					float2 f = frac(p);
					f = f * f * (3.0 - 2.0 * f);
					return lerp(lerp(random(c.x, c.y), random(c.x + 1, c.y), f.x), lerp(random(c.x, c.y + 1), random(c.x + 1, c.y + 1), f.x), f.y);
				}

				void main() {
					RibbonHeader header = RibbonHeaderBuffer(ribbon_draw.headers).h[int(in_slot + 0.5)];
					float across = in_strip.x;
					float age = in_strip.y;
					float along = in_strip.z;
					float2 slope = float2(ddx(along), ddy(along));
					float2 thin = float2(fwidth(across), fwidth(along));
					float2 size = float2(ribbon_draw.output_size);
					float depth = fetch_texel(TEXTURE(ribbon_draw.depth_tex), int2(frag_position.xy / size * float2(texture_size(TEXTURE(ribbon_draw.depth_tex), 0))), 0).r;

					if (header.corrupt <= 0.0 || age < 0.0 || age >= 1.0 || frag_position.z < depth) discard;

					float shown = saturate(in_strip.w) * (header.taper > 0.0 ? smoothstep(0.0, header.taper, along / header.length) : 1.0);
					int beat = int(ribbon_draw.time * 13.0);
					float near_edge = 1.0 - smoothstep(0.06, 0.32, abs(across - 0.82));

					if (header.corrupt_pixels > 0.0) {
						// lines one pixel thin, along the swing and slanted through it
						for (int k = 0; k < 7; k++) {
							float place = k < 4 ? across - lerp(0.35, 1.08, random(k, beat + 700)) : along + across * (random(k, beat + 701) - 0.5) * 2.0 - header.length * random(k, beat + 702);
							float start = random(k, beat + 703) * 0.7;

							if (abs(place) < thin[k < 4 ? 0 : 1] * 0.5 && shown > 0.05 && age > start && age < start + 0.5) {
								set_color(float4(0.0, 0.0, 0.0, frag_position.z));
								set_look(float4(0.0, 0.0, 0.0, float(k + 1)));
								return;
							}
						}

						float2 at = float2(along + header.seed, across) / (header.corrupt_pixels * 2.5);
						int2 cell = int2(floor(at * 0.5));
						int large = random(cell.x, cell.y + beat * 31) < 0.4 ? 2 : 1;
						cell = int2(floor(at / float(large)));
						int id = cell.x * 61 + cell.y * 7 + large;

						if (random(id, beat + 100) >= header.corrupt * shown * sqrt(1.0 - age) * near_edge) discard;

						// most have lost a corner or more, and some run another way
						float torn = random(id, beat + 800);
						float2 corner = frac(at / float(large)) - 0.5;

						if (torn < 0.65 && dot(corner, float2(cos(torn * 9.67), sin(torn * 9.67))) > 0.04) discard;

						float jump = random(id, beat + 400) < 0.4 ? (random(id, beat + 200) - 0.5) * 0.3 * (0.35 + age) : 0.0;
						float2 moved = slope / max(dot(slope, slope), 1e-8) * jump / size;
						moved *= min(1.0, 0.06 / max(length(moved), 1e-5));
						set_color(float4(moved, 0.0, frag_position.z));
						set_look(float4(header.corrupt_pixels * float(large) * lerp(0.35, 1.0, random(id, beat + 500)), header.corrupt_split * (random(id, beat + 600) * 2.0 - 0.6), torn < 0.35 ? float((id & 255) + 1) : 0.0, 0.0));
						return;
					}

					// what is seen past it is dragged along the swing in tatters
					float2 at = float2((along + header.seed) * 9.0, across * 70.0);
					float torn = smooth_random(at) * 0.6 + smooth_random(at * 2.7 + 9.0) * 0.4;
					float chance = header.corrupt * shown * sqrt(1.0 - age) * near_edge;

					if (torn > chance * 0.9) discard;

					float slip = (smooth_random(at * float2(0.5, 1.0) + 60.0) - 0.5) * 0.22 * (0.35 + age) * smoothstep(0.0, 0.2, chance * 0.9 - torn);
					float2 aside = slope / max(dot(slope, slope), 1e-8) * slip / size;
					aside *= min(1.0, 0.08 / max(length(aside), 1e-5));
					set_color(float4(aside, 0.0, frag_position.z));
					set_look(float4(0.0));
				}
			]],
		},
		CullMode = "none",
		Blend = false,
		DepthTest = false,
		DepthWrite = false,
	}
end

return ribbons
