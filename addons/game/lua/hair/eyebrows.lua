local ffi = require("ffi")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local textures = import("goluwa/render3d/procedural/textures.lua")
local face = import("goluwa/render3d/animation/face.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sin, cos, rad, floor, min, max = math.sin, math.cos, math.rad, math.floor, math.min, math.max
local eyebrows = {}
-- `shape` is where the brow is painted on the face, per eye: {side, lower edge, upper edge} in millimeters from the
-- middle of the eyeball seen from the front, from the inner end to the outer. Tufts of hair lie on it, `length` long,
-- and go `angles` degrees up from the way to the outer end at the inner end, the middle and the outer end, turned
-- `gather` degrees more toward the middle line at the edges. `lift` is how far their tips stand off the skin. `loose` ones have
-- an inner end that fades out, and hairs beside the edges, lie on finer hairs that are painted on a sheet with the material `paint` and go
-- where FLOW says instead of `angles` and `gather`
local MAN = {
	{-15.5, 2.5, 6.7},
	{-12, 2, 7.8},
	{-6, 2.8, 9.6},
	{0, 4.3, 10.9},
	{6, 6.6, 12.4},
	{12, 8.6, 13.2},
	{16.5, 7.6, 10.8},
	{19.5, 5.5, 7.1},
}
local WOMAN = {
	{-14.5, 5.1, 7.9},
	{-10, 5.5, 9.7},
	{-5, 7.4, 12.2},
	{0, 9.7, 14.3},
	{6, 11.9, 16.1},
	{12, 12.7, 16.1},
	{16.5, 10.2, 12.6},
	{19.5, 7.4, 8.8},
}
-- where the hairs go along the brow, in degrees up from the way to its outer end: at the lower edge, in the middle and at the upper edge. At
-- the inner end they stand, and further out those of both edges meet in the middle
local FLOW = {
	{0, 72, 92, 106},
	{0.1, 42, 66, 86},
	{0.2, 31, 50, 60},
	{0.3, 23, 31, 28},
	{0.45, 15, 8, -1},
	{0.6, 11, -5, -13},
	{0.8, -4, -23, -27},
	{1, -14, -24, -30},
}
eyebrows.Styles = {
	-- on the heads of makehuman, whose two sides are the same
	man = {
		material = "eyebrows_man",
		paint = "eyebrows_man_paint",
		shape = {MAN, MAN},
		loose = true,
		tufts = 400,
		length = 8.6,
		width = 1.8,
		lift = 1.25,
		wild = 9,
	},
	woman = {
		material = "eyebrows_woman",
		paint = "eyebrows_woman_paint",
		shape = {WOMAN, WOMAN},
		loose = true,
		tufts = 330,
		length = 6.6,
		width = 1.5,
		lift = 0.8,
		wild = 6,
	},
	breen = {
		material = "eyebrows_breen",
		shape = {
			{
				{-13.5, 11, 16},
				{-10, 11.5, 18.5},
				{-5, 11.5, 19.6},
				{0, 11.5, 19},
				{5, 11.5, 18},
				{10, 11.7, 17},
				{15, 11.2, 13.8},
				{16.5, 11.2, 12.2},
			},
			{
				{-16.5, 10.2, 13.5},
				{-13, 11, 18},
				{-8, 11.3, 19.2},
				{0, 10.8, 19},
				{8, 10.6, 18.2},
				{12, 11, 16},
				{17, 10.4, 11.6},
			},
		},
		tufts = 76,
		length = 6.2,
		width = 2.9,
		lift = 1.5,
		angles = {74, 30, -14},
		gather = 24,
		wild = 16,
	},
	mossman = {
		material = "eyebrows_mossman",
		shape = {
			{
				{-14, 9.9, 11.6},
				{-10, 10.3, 14.1},
				{-5, 11.3, 15.8},
				{0, 12.5, 16.8},
				{5, 13.4, 17.3},
				{10, 13.7, 17.7},
				{15, 12.9, 16.2},
				{18, 10.6, 13},
				{19, 9.9, 10.9},
			},
			{
				{-12.6, 9.9, 11.2},
				{-10, 10, 13.3},
				{-5, 10.7, 15.3},
				{0, 11.7, 16.3},
				{5, 13.4, 16.6},
				{10, 13.6, 16.8},
				{15, 13.1, 14.9},
				{18.5, 11.3, 12.1},
			},
		},
		tufts = 78,
		length = 4,
		width = 2,
		lift = 0.45,
		angles = {62, 20, -30},
		gather = 20,
		wild = 6,
	},
}
local CELLS, ROWS = 8, 5
-- what the sliders of the brows do at 1, in millimeters: how far to the nose the inner end goes and how far out the outer one, and how far up
-- the whole, the middle of it and the outer end. head_skin.lua does the same to what is on the skin
-- edge is the share of its width that is trimmed from below and from above.
-- shorter is how far in the outer end goes at -1, and flatter how far down the middle does. By how much of itself it is thicker at 1 and thinner at -1, and thinner at one end than in the middle
eyebrows.Reach = {
	inner = 8,
	outer = 9,
	shorter = 16,
	height = 5,
	arch = 4.5,
	flatter = 3,
	tail = 5,
	thicker = 0.8,
	thinner = 0.6,
	taper = 1.1,
	edge = 0.42,
	-- about how wide a brow is
	width = 6,
}
-- what trimming does at 1. How strictly it is done: how much of what is beside the outline of the brow is gone, how much of how they lie
-- across and of how uneven they are the hairs lose, and by how many millimeters they still end differently. And the outline: how much more a
-- corner stands up in the arch, how far the start slants, and how much narrower the end is
local TRIM_BESIDE, TRIM_LIE, TRIM_WILD, TRIM_UNEVEN = 0.93, 0.6, 0.7, 0.5
-- the hairs that are painted below the others go as soon as there is this much of it, so far into the skin in meters, and there are more others
local TRIM_START, TRIM_SINK, TRIM_MORE = 0.12, 0.0015, 0.5
local TRIM_CORNER, TRIM_SLANT, TRIM_POINT = 1, 6, 0.85
-- the least there is left of a hair, and how closely it is looked where one leaves the outline, in millimeters
local TRIM_LEAST, TRIM_STEP = 1.2, 0.4
-- the most hairs there are, as a share of those of a style. What is not needed is in the head, so that the mesh of a style always has the
-- same vertices, which can be moved while the sliders are (live_face_job.lua)
local MOST = 2.2
local HIDDEN = 0.02
-- how far hairs curl down at 1, about, in degrees. Up below 0
local CURL = 65
-- the fine hairs below a brow and next to its end: the most there are, which share of them is below it, how far on from its end they go and how
-- wide the card of one is, in millimeters
local FINE, FINE_BELOW, FINE_FAR, FINE_WIDTH = 88, 0.72, 3, 1.2
local GOLDEN = 0.6180339887
-- how large bunches of hairs are, in millimeters
local BUNCH = 2
-- by name, also for the models that have them in them
eyebrows.Materials = {}
-- of the eight tufts of a texture
local SINGLES = 3
-- how many straight pieces a hair has that is drawn one by one
local HAIR_PIECES = 4
-- the sheet with painted hairs, in millimeters like the shapes: from where to where it goes to the side and up
local SHEET = {-22, 28, 1, 23}
local SHEET_CELL = 1.1
-- this far from the outline of the brow there are still some
local SHEET_ROOM = 4.5

local function get_outline(name, shape)
	local points = {}

	for i, point in ipairs(shape) do
		points[i] = ("float3(%f, %f, %f)"):format(point[1], point[2], point[3])
	end

	return (
		"static const float3 %s[%d] = {%s};\n"
	):format(name, #points, table.concat(points, ", "))
end

local PAINTED = {"man", "woman"}
local outlines = {}

for i, name in ipairs(PAINTED) do
	outlines[i] = (
		"#if STYLE == %d\n%sstatic const int POINTS = %d;\n#endif\n"
	):format(
		i,
		get_outline("OUTLINE", eyebrows.Styles[name].shape[1]),
		#eyebrows.Styles[name].shape[1]
	)
end

do
	local places = {}

	for i, place in ipairs(FLOW) do
		places[i] = ("float4(%f, %f, %f, %f)"):format(unpack(place))
	end

	outlines[#outlines + 1] = (
			"static const int FLOW_PLACES = %d;\nstatic const float4 FLOW[%d] = {%s};\n"
		):format(#FLOW, #FLOW, table.concat(places, ", ")) .. [[
float get_flow(float along, float across) {
	int k = 0;
	while (k < FLOW_PLACES - 2 && FLOW[k + 1].x < along) k++;
	float3 at = lerp(FLOW[k].yzw, FLOW[k + 1].yzw, saturate((along - FLOW[k].x) / (FLOW[k + 1].x - FLOW[k].x)));
	return across < 0.5 ? lerp(at.x, at.y, saturate(across * 2.0)) : lerp(at.y, at.z, saturate(across * 2.0 - 1.0));
}
]]
end

-- single hairs of a brow on the skin, those of one eye next to those of the other. They are dense in the middle of it and go
-- on beyond its outline, finer and fewer
textures.AddKind(
	"eyebrow_paint",
	{
		cutout = true,
		width = 4096,
		height = 1024,
		defaults = {
			-- which outline, see PAINTED
			style = 1,
			color = {0.9, 0.9, 0.9},
			hairs = 460,
			strays = 60,
			length = 7.4,
			thickness = 1,
			wild = 13,
			roughness = 0.6,
			bump = 0.0005,
		},
		glsl = table.concat(outlines) .. (
				"static const float4 SHEET = float4(%f, %f, %f, %f);\n"
			):format(unpack(SHEET)) .. [[
Surface surface_at(float2 uv) {
	int seed = uv.x >= 0.5 ? 8192 : 0;
	float2 p = float2(lerp(SHEET.x, SHEET.y, frac(uv.x * 2.0)), lerp(SHEET.z, SHEET.w, uv.y));
	float first = OUTLINE[0].x, last = OUTLINE[POINTS - 1].x;
	float clear = 1.0;
	float height = 0.0;
	float tone = 0.5;

	for (int i = 0; i < int(HAIRS + STRAYS); i++) {
		int id = seed + i;
		bool stray = i >= int(HAIRS);
		float along = rand(id, 0);
		float inner = saturate(1.0 - along / 0.25);
		// the inner end is not a line
		float x = lerp(first - 1.0, last + 2.0, along) + (rand(id, 11) + rand(id, 12) - 1.0) * 5.0 * inner;

		// quick, as most of them are elsewhere
		if (abs(p.x - x) > LENGTH * 1.3) continue;

		int k = 0;
		while (k < POINTS - 2 && OUTLINE[k + 1].x < x) k++;
		float2 edges = lerp(OUTLINE[k].yz, OUTLINE[k + 1].yz, saturate((x - OUTLINE[k].x) / (OUTLINE[k + 1].x - OUTLINE[k].x)));
		// most of them in the middle
		float across = (rand(id, 1) + rand(id, 2)) * 0.5;
		across = lerp(rand(id, 3), across, 0.6);
		float width = edges.y - edges.x;
		float y = edges.x + width * lerp(-0.12, 0.92, across);

		if (stray) {
			float side = rand(id, 1) < 0.6 ? 1.0 : -1.0;
			float off = rand(id, 2) * rand(id, 3) * 2.6;
			y = side > 0.0 ? edges.y - width * 0.15 + off * 0.7 : edges.x - off;
		}


		// as dense where it is narrow, and thinner to the inner end
		if (rand(id, 13) > lerp(0.2, 1.0, saturate(width / 6.5)) * (1.0 - 0.4 * inner) * lerp(1.0, 0.65, along)) continue;

		// it bends down on its way, get_flow is the middle of that
		float angle = get_flow(along, across) + 7.0 + (rand(id, 4) - 0.5) * 2.0 * WILD * (stray ? 1.6 : 1.0 - 0.3 * inner);
		angle = radians(angle);
		float2 way = float2(cos(angle), sin(angle));
		float2 d = p - float2(x, y);
		float reach = LENGTH * lerp(0.55, 1.05, rand(id, 5)) * lerp(0.6, 1.0, saturate(width / 5.0)) * (1.0 - 0.45 * inner * rand(id, 14)) * (stray ? 0.6 : 1.0);
		float t = dot(d, way) / reach;

		if (t < 0.0 || t > 1.0) continue;

		// it bends down toward the outer end
		float center = -(rand(id, 6) * 0.34 - 0.08) * reach * t * t;
		float half_width = 0.05 * THICKNESS * lerp(0.6, 1.15, rand(id, 7)) * (stray ? 0.55 : 1.0) * pow(1.0 - t, 0.5) + 0.012;
		float off = abs(dot(d, float2(-way.y, way.x)) - center) / half_width;
		float a = (1.0 - smoothstep(0.5, 1.5, off)) * smoothstep(0.0, 0.08, t);
		a *= stray ? lerp(0.2, 0.5, rand(id, 8)) : lerp(0.6, 1.0, rand(id, 8));

		if (a > 0.3) {
			height = sqrt(saturate(1.0 - off * off)) * (0.6 + 0.4 * rand(id, 9));
			tone = rand(id, 10);
		}

		clear *= 1.0 - a;
	}

	return surface(COLOR * (0.6 + 0.8 * tone), 1.0 - clear, height, ROUGHNESS, 0.0);
}
]],
	}
)

local function add_material(name, config, kind)
	kind = kind or "eyebrow_tufts"
	-- what is painted has no direction the light could know
	local is_strand = kind == "eyebrow_tufts"
	eyebrows.Materials[name] = {
		textures = {
			albedo = {kind, config},
			normal = {kind, config},
			roughness = {kind, config},
		},
		material = {
			MetallicMultiplier = 0,
			SpecularMultiplier = is_strand and 0.7 or 0.1,
			Strand = is_strand and 1 or nil,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
		},
	}
	hair.AddMaterial(name, eyebrows.Materials[name])
end

add_material(
	"eyebrows_breen",
	{color = {0.25, 0.19, 0.155}, hairs = 6, thickness = 0.6, grey = 0.05}
)
-- in the color of the hair, see colors.lua
add_material(
	"eyebrows_man",
	{
		color = {0.9, 0.9, 0.9},
		hairs = 3,
		thickness = 0.85,
		uneven = 1,
		singles = SINGLES,
	}
)
add_material(
	"eyebrows_woman",
	{
		color = {0.9, 0.9, 0.9},
		hairs = 3,
		thickness = 0.85,
		uneven = 1,
		singles = SINGLES,
	}
)
add_material("eyebrows_man_paint", {style = 1}, "eyebrow_paint")
add_material(
	"eyebrows_woman_paint",
	{style = 2, hairs = 380, length = 5.8, wild = 9},
	"eyebrow_paint"
)
add_material("eyebrows_mossman", {color = {0.4, 0.215, 0.14}, hairs = 5, thickness = 0.62})

local function mix(a, b, t)
	return a + (b - a) * t
end

local function get_flow(along, across)
	local k = 1

	while k < #FLOW - 1 and FLOW[k + 1][1] < along do
		k = k + 1
	end

	local a, b = FLOW[k], FLOW[k + 1]
	local t = min(max((along - a[1]) / (b[1] - a[1]), 0), 1)
	local low, middle, high = mix(a[2], b[2], t), mix(a[3], b[3], t), mix(a[4], b[4], t)

	if across < 0.5 then return mix(low, middle, max(across * 2, 0)) end

	return mix(middle, high, min(across * 2 - 1, 1))
end

local function sample(shape, side)
	local k = 1

	while k < #shape - 1 and shape[k + 1][1] < side do
		k = k + 1
	end

	local a, b = shape[k], shape[k + 1]
	local t = min(max((side - a[1]) / (b[1] - a[1]), 0), 1)
	return mix(a[2], b[2], t), mix(a[3], b[3], t)
end

-- the sliders of a build, {[name] = value}
function eyebrows.GetForm(build)
	local form = {}

	for _, name in ipairs{
		"thickness",
		"taper",
		"inner_end",
		"outer_end",
		"hair_height",
		"arch",
		"tail",
		"density",
		"fine",
		"curl",
		"trim",
		"trim_lower",
		"trim_upper",
		"trim_arch",
		"trim_start",
		"trim_tail",
	} do
		form[name] = face_shapes.Get(build, "brows_" .. name)
	end

	return form
end

-- how much thicker a brow is, from 0 at its inner to 1 at its outer end
local function get_scale(form, t)
	local thickness, reach = form.thickness, eyebrows.Reach
	return (
			1 + thickness * (
				thickness > 0 and
				reach.thicker or
				reach.thinner
			)
		) * (
			1 - form.taper * reach.taper * (
				t - 0.4
			)
		)
end

local function get_shift(form, t)
	local reach = eyebrows.Reach
	local outer = min(max((t - 0.4) / 0.6, 0), 1)
	return form.hair_height * reach.height + form.arch * (
			form.arch > 0 and
			reach.arch or
			reach.flatter
		) * sin(math.pi * min(max(t, 0), 1) ^ 1.36) + form.tail * reach.tail * outer * outer * (
			3 - 2 * outer
		)
end

local function smoothstep(from, to, x)
	local t = min(max((x - from) / (to - from), 0), 1)
	return t * t * (3 - 2 * t)
end

-- from 0 to 1: whether it is trimmed at all
local function get_trimmed(form)
	return min(form.trim / TRIM_START, 1)
end

-- the outline a brow is trimmed to: a function that returns its lower and its upper edge, from 0 at its inner to 1 at its outer end
local function get_edges(shape, form)
	local first, last = shape[1][1], shape[#shape][1]

	local function get(t)
		local low, high = sample(shape, mix(first, last, t))
		local middle, scale, shift = (low + high) / 2, get_scale(form, t), get_shift(form, t)
		return middle + (low - middle) * scale + shift,
		middle + (high - middle) * scale + shift
	end

	-- the arch goes from here over the highest place of the brow to its end
	local from, peak = 0.12, 0
	local top = 0

	for _, point in ipairs(shape) do
		if point[3] > top then
			top, peak = point[3], (point[1] - first) / (last - first)
		end
	end

	local starts, peaks, ends, half = {get(from)}, {get(peak)}, {get(1)}, {get(0.5)}
	local arch = form.trim_arch

	local function bend(edge, y, t)
		-- straight edges go on to the start, a round one begins next to it
		if arch == 0 or arch < 0 and t <= from then return y end

		local a, b, c = starts[edge], peaks[edge], ends[edge]

		if arch > 0 then
			local up = t < peak and (t - from) / (peak - from) or (1 - t) / (1 - peak)
			return mix(y, mix(t < peak and a or c, b, up) + max(up, 0) * TRIM_CORNER, arch)
		end

		-- one round curve through the same three places
		local s, at = (t - from) / (1 - from), (peak - from) / (1 - from)
		return mix(y, mix(a, c, s) + s * (1 - s) * (b - mix(a, c, at)) / (at * (1 - at)), -arch)
	end

	return function(t)
		t = min(max(t, 0), 1)
		local low, high = get(t)
		low, high = bend(1, low, t), bend(2, high, t)
		local width = high - low
		low, high = low + form.trim_lower * eyebrows.Reach.edge * width,
		high - form.trim_upper * eyebrows.Reach.edge * width
		local middle = (low + high) / 2
		width = high - low

		if form.trim_tail > 0 then
			width = width * (1 - form.trim_tail * TRIM_POINT * max((t - 0.3) / 0.7, 0) ^ 1.6)
		elseif form.trim_tail < 0 then
			width = mix(
				width,
				max(width, (half[2] - half[1]) * 0.8),
				-form.trim_tail * smoothstep(0.55, 0.9, t)
			)
		end

		return middle - width / 2, middle + width / 2
	end
end

-- how a form bends the brow of a style: a function that returns where a place on it goes, how much steeper it is there in degrees and, for a trimmed
-- one, how steep
local function get_bend(shape, form)
	if not form then return function(x, y)
		return x, y, 0
	end end

	local first, last = shape[1][1], shape[#shape][1]
	local inner = -form.inner_end * eyebrows.Reach.inner
	local outer = form.outer_end * (
			form.outer_end > 0 and
			eyebrows.Reach.outer or
			eyebrows.Reach.shorter
		)
	local length = last - first + outer - inner

	if
		form.trim ~= 0 or
		form.trim_lower ~= 0 or
		form.trim_upper ~= 0 or
		form.trim_arch ~= 0 or
		form.trim_start ~= 0 or
		form.trim_tail ~= 0
	then
		local get = get_edges(shape, form)
		local beside = 1 - TRIM_BESIDE * form.trim

		-- how far in the brow starts at this share of its height
		local function get_start(across, t)
			return form.trim_start * TRIM_SLANT * (
					min(max(across, 0), 1) - 0.5
				) * (
					1 - smoothstep(0, 0.3, t)
				)
		end

		local function is_inside(x, y)
			local t = (x - first - inner) / length
			local low, high = get(t)
			return y >= low and
				y <= high and
				t <= 1 and
				t * length >= get_start((y - low) / (high - low), 0)
		end

		return function(x, y)
			local t = min(max((x - first) / (last - first), 0), 1)
			local low, high = sample(shape, x)
			local to_low, to_high = get(t)
			local across = (y - low) / (high - low)
			local slope, before = 0, 0

			do
				local a, b = max(t - 0.02, 0), min(t + 0.02, 1)
				local low_a, high_a = get(a)
				local low_b, high_b = get(b)
				slope = (low_b + high_b - low_a - high_a) / (2 * (b - a) * length)
				low_a, high_a = sample(shape, mix(first, last, a))
				low_b, high_b = sample(shape, mix(first, last, b))
				before = (low_b + high_b - low_a - high_a) / (2 * (b - a) * (last - first))
			end

			-- what is beside the outline goes to its edge
			local scale = get_scale(form, t)
			local to = to_low + (to_high - to_low) * min(max(across, 0), 1)

			if across < 0 then
				to = to + (y - low) * scale * beside
			elseif across > 1 then
				to = to + (y - high) * scale * beside
			end

			return first + inner + length * t + (
					x - mix(first, last, t)
				) * beside + get_start(across, t),
			to,
			math.deg(math.atan(slope) - math.atan(before)),
			math.deg(math.atan(slope))
		end,
		length / (last - first),
		is_inside
	end

	return function(x, y)
		local t = min(max((x - first) / (last - first), 0), 1)
		local low, high = sample(shape, x)
		local middle = (low + high) / 2
		local slope = (get_shift(form, t + 0.02) - get_shift(form, t - 0.02)) / (0.04 * length)
		return x + inner + (outer - inner) * t,
		middle + (y - middle) * get_scale(form, t) + get_shift(form, t),
		math.deg(math.atan(slope))
	end,
	length / (last - first)
end

-- the triangles of a surface are in cells of this many millimeters, from the middle of the eye
local CELL = 3

local function get_cell(at)
	return min(max(math.floor(at / CELL), -20), 20)
end

local function new_surface(eye)
	local side, up = normalize{eye.side[1], 0, eye.side[3]}, {0, 1, 0}
	local forward = cross(side, up)

	if dot(forward, eye.out) < 0 then
		forward = {-forward[1], -forward[2], -forward[3]}
	end

	return {eye = eye, side = side, up = up, forward = forward, points = {}}
end

-- most of the head is somewhere else
local function is_near(eye, x, y, z)
	x, y, z = x - eye[1], y - eye[2], z - eye[3]
	return x * x + y * y + z * z < 0.0064
end

local function new_point(surface, i, x, y, z, normal_x, normal_y, normal_z)
	local eye, side, up, forward = surface.eye.position, surface.side, surface.up, surface.forward
	local dx, dy, dz = x - eye[1], y - eye[2], z - eye[3]
	return {
		index = i,
		position_x = x,
		position_y = y,
		position_z = z,
		normal_x = normal_x,
		normal_y = normal_y,
		normal_z = normal_z,
		x = (dx * side[1] + dy * side[2] + dz * side[3]) * 1000,
		y = (dx * up[1] + dy * up[2] + dz * up[3]) * 1000,
		z = (dx * forward[1] + dy * forward[2] + dz * forward[3]) * 1000,
	}
end

local function get_point(surface, vertices, i)
	local point = surface.points[i]

	if not point then
		local p, n = vertices[i].position, vertices[i].normal
		point = new_point(surface, i, p[0], p[1], p[2], n[0], n[1], n[2])
		surface.points[i] = point
	end

	return point
end

-- first is where the triangle is in the indices
local function add_triangle(surface, first, a, b, c)
	local low_x, high_x = min(a.x, b.x, c.x), max(a.x, b.x, c.x)
	local low_y, high_y = min(a.y, b.y, c.y), max(a.y, b.y, c.y)

	if
		high_x <= -34 or
		low_x >= 42 or
		high_y <= -4 or
		low_y >= 42 or
		max(a.z, b.z, c.z) <= -20
	then
		return
	end

	local area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)

	if math.abs(area) <= 1e-6 then return end

	local triangle = {a, b, c, area = area, first = first}

	for x = get_cell(low_x - 0.01), get_cell(high_x + 0.01) do
		for y = get_cell(low_y - 0.01), get_cell(high_y + 0.01) do
			local key = x * 64 + y
			surface[key] = surface[key] or {}
			table.insert(surface[key], triangle)
		end
	end
end

-- the triangles of the face around an eye as they are seen from the front, in the cells they reach into
local surfaces = table.weak("k")

local function get_surface(geometry, eye)
	if surfaces[eye] then return surfaces[eye] end

	local surface = new_surface(eye)
	local vertices, indices, middle = geometry.vertices, geometry.indices, eye.position

	for i = 0, geometry.index_count - 3, 3 do
		local a, b, c = indices[i], indices[i + 1], indices[i + 2]
		local p, q, r = vertices[a].position, vertices[b].position, vertices[c].position

		if
			is_near(middle, p[0], p[1], p[2]) or
			is_near(middle, q[0], q[1], q[2]) or
			is_near(middle, r[0], r[1], r[2])
		then
			add_triangle(
				surface,
				i,
				get_point(surface, vertices, a),
				get_point(surface, vertices, b),
				get_point(surface, vertices, c)
			)
		end
	end

	surfaces[eye] = surface
	return surface
end

-- the triangles around each vertex of a geometry, for what a flex changes of its surfaces
local neighbors = table.weak("k")

local function get_neighbors(geometry)
	local found = neighbors[geometry]

	if found then return found end

	local count, last = geometry.index_count - geometry.index_count % 3, 0

	for i = 0, count - 1 do
		last = max(last, geometry.indices[i])
	end

	-- those of vertex i are in list from starts[i] up to starts[i + 1]
	local starts, list = ffi.new("int32_t[?]", last + 3), ffi.new("int32_t[?]", count + 1)

	for i = 0, count - 1 do
		local at = geometry.indices[i] + 2
		starts[at] = starts[at] + 1
	end

	for i = 2, last + 2 do
		starts[i] = starts[i] + starts[i - 1]
	end

	for i = 0, count - 1 do
		local at = geometry.indices[i] + 1
		list[starts[at]] = i - i % 3
		starts[at] = starts[at] + 1
	end

	found = {
		last = last,
		starts = starts,
		list = list,
		-- the number of the flex that last moved a vertex or a triangle, which entry of it the vertex is, and the triangles it moved
		flex = 0,
		vertex_flex = ffi.new("int32_t[?]", last + 1),
		vertex_entry = ffi.new("int32_t[?]", last + 1),
		triangle_flex = ffi.new("int32_t[?]", count + 1),
		moved = ffi.new("int32_t[?]", count + 1),
		moved_count = 0,
		-- of get_moved_surface, by the flex and the eye: the sheet below the hairs and the hairs ask for the same ones
		surfaces = {},
	}
	neighbors[geometry] = found
	return found
end

-- marks what a flex moves, until the next one is marked
local function mark_moved(near, flex)
	near.flex = near.flex + 1
	near.moved_count = 0

	for k = 0, flex.Count - 1 do
		local i = flex.Indices[k]

		if i <= near.last then
			near.vertex_flex[i] = near.flex
			near.vertex_entry[i] = k

			for at = near.starts[i], near.starts[i + 1] - 1 do
				local first = near.list[at]

				if near.triangle_flex[first] ~= near.flex then
					near.triangle_flex[first] = near.flex
					near.moved[near.moved_count] = first
					near.moved_count = near.moved_count + 1
				end
			end
		end
	end
end

-- only the triangles that the marked flex moves, where they are then
local function get_moved_surface(geometry, near, flex, rest)
	local known = near.surfaces[flex]

	if not known then
		known = {}
		near.surfaces[flex] = known
	end

	if known[rest] then return known[rest] end

	local surface = new_surface(rest.eye)
	known[rest] = surface
	local vertices, indices, middle = geometry.vertices, geometry.indices, rest.eye.position
	local deltas, vertex_flex, vertex_entry, number = flex.Deltas, near.vertex_flex, near.vertex_entry, near.flex

	local function is_moved_near(i)
		local p = vertices[i].position

		if vertex_flex[i] ~= number then
			return is_near(middle, p[0], p[1], p[2])
		end

		local k = vertex_entry[i] * 6
		return is_near(middle, p[0] + deltas[k], p[1] + deltas[k + 1], p[2] + deltas[k + 2])
	end

	local function get_moved_point(i)
		if vertex_flex[i] ~= number then return get_point(rest, vertices, i) end

		local point = surface.points[i]

		if not point then
			local p, n, k = vertices[i].position, vertices[i].normal, vertex_entry[i] * 6
			point = new_point(
				surface,
				i,
				p[0] + deltas[k],
				p[1] + deltas[k + 1],
				p[2] + deltas[k + 2],
				n[0] + deltas[k + 3],
				n[1] + deltas[k + 4],
				n[2] + deltas[k + 5]
			)
			surface.points[i] = point
		end

		return point
	end

	for at = 0, near.moved_count - 1 do
		local first = near.moved[at]
		local a, b, c = indices[first], indices[first + 1], indices[first + 2]

		if is_moved_near(a) or is_moved_near(b) or is_moved_near(c) then
			add_triangle(surface, first, get_moved_point(a), get_moved_point(b), get_moved_point(c))
		end
	end

	return surface
end

-- the frontmost triangle at x, y, the first of those that are as far, and the shares of its corners. near leaves out those that are moved
local function find_triangle(surface, x, y, near, best, best_z, b1, b2, b3)
	local cell = surface[get_cell(x) * 64 + get_cell(y)]

	for i = 1, cell and #cell or 0 do
		local triangle = cell[i]

		if not near or near.triangle_flex[triangle.first] ~= near.flex then
			local a, b, c = triangle[1], triangle[2], triangle[3]
			local w1 = ((b.x - x) * (c.y - y) - (c.x - x) * (b.y - y)) / triangle.area
			local w2 = ((c.x - x) * (a.y - y) - (a.x - x) * (c.y - y)) / triangle.area
			local w3 = 1 - w1 - w2

			if w1 >= -1e-6 and w2 >= -1e-6 and w3 >= -1e-6 then
				local z = a.z * w1 + b.z * w2 + c.z * w3

				if not best or z > best_z or (z == best_z and triangle.first < best.first) then
					best, best_z, b1, b2, b3 = triangle, z, w1, w2, w3
				end
			end
		end
	end

	return best, best_z, b1, b2, b3
end

-- the place on the face at x, y seen from the front: its position, its normal and what holds it, nil off the face. With moved, the
-- surface is that of a face that is moved by the marked flex
local function project(surface, x, y, moved, near)
	local best, best_z, b1, b2, b3 = find_triangle(surface, x, y, near)

	if moved then
		best, best_z, b1, b2, b3 = find_triangle(moved, x, y, nil, best, best_z, b1, b2, b3)
	end

	if not best then return end

	local a, b, c = best[1], best[2], best[3]
	return {
		a.position_x * b1 + b.position_x * b2 + c.position_x * b3,
		a.position_y * b1 + b.position_y * b2 + c.position_y * b3,
		a.position_z * b1 + b.position_z * b2 + c.position_z * b3,
	},
	normalize{
		a.normal_x * b1 + b.normal_x * b2 + c.normal_x * b3,
		a.normal_y * b1 + b.normal_y * b2 + c.normal_y * b3,
		a.normal_z * b1 + b.normal_z * b2 + c.normal_z * b3,
	},
	{{a.index, b1}, {b.index, b2}, {c.index, b3}}
end

-- the same place on a face as on the one it was looked up on
local function move(vertices, by)
	local position, normal = {0, 0, 0}, {0, 0, 0}

	for _, entry in ipairs(by) do
		local v = vertices[entry[1]]
		position = add(position, {v.position[0], v.position[1], v.position[2]}, entry[2])
		normal = add(normal, {v.normal[0], v.normal[1], v.normal[2]}, entry[2])
	end

	return position, normalize(normal)
end

-- a hair is only taken along by the end of it that goes up more than this, in meters
local LEAST_RAISE = 0.0005
-- how far above a hair the skin is that takes it along as well, in millimeters
local ABOVE_HAIR = 7
-- and goes back no more than this
local MOST_BEHIND = 0.002

-- for face.BuildPolygon: the skin slides along below the brows as the lids open and close, and does not take them with it. hairs
-- has the places of the tuft a vertex is of, or only its own on the painted sheet. The lowest ones start on the skin that is laid in below
-- the brow, which stays behind as that goes up: all of the tuft goes as far as the highest of it, and lies on the skin that is there then
local function get_mover(found, held, heights, hairs)
	local geometry = found.geometry
	local vertices = geometry.vertices
	local near = get_neighbors(geometry)
	-- what is the same for all flexes: where the places are that hold the vertices, and what takes a hair along
	local places, held_by = {}, {}

	-- the one that is the closest
	local function get_eye(position)
		local best, distance

		for k, eye in ipairs(found.eyes) do
			local way = add(position, eye.position, -1)
			local length = dot(way, way)

			if not distance or length < distance then best, distance = k, length end
		end

		return found.eyes[best]
	end

	local function get_place(by)
		local place = places[by]

		if not place then
			local position, normal = move(vertices, by)
			place = {position = position, normal = normal}
			places[by] = place
		end

		return place
	end

	local function get_held_by(hair)
		local out = held_by[hair]

		if out then return out end

		out = {}

		for k, place in ipairs(hair) do
			out[k] = place[1]
		end

		-- and as the skin a little above it, for those that are all below the brow
		local top = move(vertices, hair[#hair][1])
		local eye = get_eye(top)
		local surface = get_surface(geometry, eye)
		local d = add(top, eye.position, -1)
		local _, _, by = project(surface, dot(d, surface.side) * 1000, d[2] * 1000 + ABOVE_HAIR)
		out[#out + 1] = by
		held_by[hair] = out
		return out
	end

	return function(flex)
		if not flex.OfLids and not hairs then return end

		mark_moved(near, flex)
		local deltas, vertex_flex, vertex_entry, number = flex.Deltas, near.vertex_flex, near.vertex_entry, near.flex
		local highest = {}

		local function get_way(hair)
			local way = {0, 0, 0}

			for _, held in ipairs(get_held_by(hair)) do
				local x, y, z = 0, 0, 0

				for k = 1, #held do
					local by = held[k]
					local i, share = by[1], by[2]

					if vertex_flex[i] == number then
						local at = vertex_entry[i] * 6
						x = x + deltas[at] * share
						y = y + deltas[at + 1] * share
						z = z + deltas[at + 2] * share
					end
				end

				if y > way[2] then way = {x, y, z} end
			end

			return way
		end

		return function(i, delta, is_moved)
			local height = heights[i]

			if height < 0 then return end

			local way = {0, 0, 0}

			if flex.OfLids then
				if not is_moved then return end
			else
				local hair = hairs[i]

				if not hair then return end

				way = highest[hair]

				if not way then
					way = get_way(hair)
					highest[hair] = way
				end

				if way[2] < LEAST_RAISE or way[2] <= delta[2] then return end
			end

			local place = get_place(held[i])
			local position, normal = place.position, place.normal
			local at = add(position, way, 1)
			local eye = get_eye(at)
			local d = add(at, eye.position, -1)
			local surface = get_surface(geometry, eye)
			local to, turned = project(
				surface,
				dot(d, surface.side) * 1000,
				d[2] * 1000,
				get_moved_surface(geometry, near, flex, surface),
				near
			)

			if not to then return end

			local before, after = add(position, normal, height), add(to, turned, height)
			-- where the lid slid away there is only the inside of the fold, far behind the hairs
			local behind = dot(add(after, before, -1), eye.out)
			local most = flex.OfLids and 0 or -MOST_BEHIND

			if behind < most then after = add(after, eye.out, most - behind) end

			return add(after, before, -1), add(turned, normal, -1)
		end
	end
end

-- for GetPlaces, which only needs to know what holds the vertices
local NoMesh = {
	OrientedTriangle = function() end,
}

-- a mesh whose vertices are each held by a place on the face, so many meters above it
local function new_held_mesh(found, reference, is_plan)
	local self = {
		mesh = is_plan and NoMesh or MeshBuilder.New(),
		held = {},
		heights = {},
		tufts = {},
	}
	local vertices = reference and found.geometry.vertices

	-- position and normal are those of the place on the face it was looked up on. Returns the vertex and the normal
	function self:Vertex(by, height, position, normal, u, v)
		self.held[#self.held + 1] = by
		self.heights[#self.held] = height

		if is_plan then return #self.held - 1, normal end

		if vertices then position, normal = move(vertices, by) end

		local p = add(position, normal, height)
		return self.mesh:Vertex(p[1], p[2], p[3], normal[1], normal[2], normal[3], u, v),
		normal
	end

	return self
end

local function make_paint(found, style, reference, form, is_plan)
	local out = new_held_mesh(found, reference, is_plan)
	local mesh = out.mesh
	local columns = math.ceil((SHEET[2] - SHEET[1]) / SHEET_CELL)
	local rows = math.ceil((SHEET[4] - SHEET[3]) / SHEET_CELL)

	for k, eye in ipairs(found.eyes) do
		local surface = get_surface((reference or found).geometry, reference and reference.eyes[k] or eye)
		local shape = style.shape[eye.index]
		local bend = get_bend(shape, form)
		local hidden = {project(surface, 2, 12)}
		local vertices = {}

		local function get_vertex(i, j)
			local at = j * (columns + 1) + i

			if vertices[at] then return vertices[at] end

			local u, v = i / columns, j / rows
			-- the sheet is bent, what is on it stays the same
			local x, y = bend(mix(SHEET[1], SHEET[2], u), mix(SHEET[3], SHEET[4], v))
			local position, normal, by = project(surface, x, y)
			-- the skin is finer than this sheet, and must not come through
			local height = 0.3 / 1000

			-- they do not lie along a trimmed one and end where it does, so they all go into the skin
			if form then height = height - TRIM_SINK * get_trimmed(form) end

			if not position then
				position, normal, by = unpack(hidden)
				height = -HIDDEN - at / 1000000
			end

			vertices[at] = {
				out:Vertex(by, height, position, normal, (u + eye.index - 1) / 2, v),
			}
			-- it goes up with the brow as the tufts do, or what is painted low on it is drawn out into the fold
			out.tufts[#out.held] = {{by}}
			return vertices[at]
		end

		for i = 0, columns - 1 do
			local x = SHEET[1] + (i + 0.5) * SHEET_CELL
			local low, high = sample(shape, x)

			for j = 0, rows - 1 do
				local y = SHEET[3] + (j + 0.5) * SHEET_CELL

				if
					x > shape[1][1] - SHEET_ROOM and
					x < shape[#shape][1] + SHEET_ROOM + 2 and
					y > low - SHEET_ROOM and
					y < high + SHEET_ROOM
				then
					local a, b = get_vertex(i, j), get_vertex(i + 1, j)
					local c, d = get_vertex(i, j + 1), get_vertex(i + 1, j + 1)
					local n = a[2]
					mesh:OrientedTriangle(a[1], b[1], d[1], n[1], n[2], n[3])
					mesh:OrientedTriangle(a[1], d[1], c[1], n[1], n[2], n[3])
				end
			end
		end
	end

	return out
end

-- the sheet that has the painted hairs of a style, closely on the skin. Like BuildOn, nil for styles without
function eyebrows.BuildPaintOn(found, style, reference, form)
	style = eyebrows.Styles[style]

	if not style.paint then return end

	local made = make_paint(found, style, reference, form)
	return face.BuildPolygon(
		"eyebrow_paint",
		made.mesh,
		found.skin,
		made.held,
		reference and get_mover(found, made.held, made.heights, made.tufts)
	)
end

local function make_hairs(found, style, reference, form, is_plan)
	local out = new_held_mesh(found, reference, is_plan)
	local mesh = out.mesh
	local seed = 1
	local hairs = style.loose and
		not is_plan and
		strands.New{Color = {0.9, 0.9, 0.9}, Roughness = 0.6}
	local hair_seed = 7

	local function random(low, high)
		seed = (seed * 16807) % 2147483647
		return low + (high - low) * seed / 2147483647
	end

	-- numbers of their own, so that the tufts are the same with and without the hairs
	local function vary()
		hair_seed = (hair_seed * 16807) % 2147483647
		return hair_seed / 2147483647
	end

	-- the hairs of a tuft whose first vertex this is, as its texture has them
	local function add_hairs(vertex, width, count)
		local tip = 0.5 + (vary() - 0.5) * 0.4

		for i = 0, count - 1 do
			local reach = 0.45 + 0.53 * vary()

			-- the tip of one that stands alone is where it was put
			if count == 1 then reach = 0.98 end

			local root = 0.12 + 0.76 * (i + vary()) / count
			local last = min(max(mix(root, tip, 0.25 + 0.55 * vary()) + (vary() - 0.5) * 0.3, 0.06), 0.94)
			local bow = (vary() - 0.5) * 0.12
			local power = 1 + vary()
			local thick = 0.022 * (0.7 + 0.6 * vary()) * (0.35 + 0.8 * vary())
			local tone = vary()

			for k = 0, HAIR_PIECES do
				local t = k / HAIR_PIECES
				local at = t * reach * ROWS
				local j = floor(at)
				hairs:Add(
					vertex + j * 2,
					2,
					mix(root, last, t ^ power) + bow * sin(math.pi * t),
					at - j,
					(thick * (1 - t) ^ 0.6 * min(0.55 + 4 * t, 1) + 0.002) * width / 1000,
					t * reach,
					tone,
					k == HAIR_PIECES
				)
			end
		end
	end

	-- how much a hair of this number curls with the slider, not all as much
	local function get_curl(i)
		return form and rad(form.curl * CURL * (0.35 + (i * GOLDEN * 5) % 1)) or 0
	end

	-- how far a hair has turned on its way to its tip, and back at its root, so that all of it still goes the same way
	local function get_turn(bend, curl, v)
		return bend * v + curl * (v * v - 1 / 3)
	end

	-- a tuft with that many hairs which grows at x, y, seen from the front
	local function add_card(
		surface,
		hidden,
		is_there,
		x,
		y,
		angle,
		bend,
		curl,
		length,
		width,
		lift,
		roll,
		cell,
		count
	)
		local places = is_there and {}
		local px, py = x, y

		for j = 0, places and ROWS or -1 do
			local v = j / ROWS
			-- it bends down toward the outer end as it goes
			local a = angle - get_turn(bend, curl, v)
			local dx, dy = cos(a), sin(a)

			if j > 0 then px, py = px + dx * length / ROWS, py + dy * length / ROWS end

			for k = 0, 1 do
				local s = k - 0.5
				local position, normal, by = project(surface, px - dy * s * width, py + dx * s * width)

				if not position then
					places = nil

					break
				end

				local height = 0.12 + lift * sin(v * 2.1) + roll * s * width * v
				places[#places + 1] = {by, max(height, 0.08) / 1000, position, normal}
			end

			if not places then break end
		end

		if not places and style.loose then
			places = {}

			for j = 0, ROWS * 2 + 1 do
				places[j + 1] = {hidden[3], -HIDDEN - j / 100000, hidden[1], hidden[2]}
			end
		end

		if places then
			local vertices, n = {}, nil

			for j, place in ipairs(places) do
				vertices[j], n = out:Vertex(
					place[1],
					place[2],
					place[3],
					place[4],
					(cell + 0.03 + 0.94 * ((j - 1) % 2)) / CELLS,
					0.01 + 0.98 * floor((j - 1) / 2) / ROWS
				)

				if place[2] > 0 then out.tufts[#out.held] = places end
			end

			if hairs then add_hairs(vertices[1], width, count) end

			for j = 0, ROWS - 1 do
				local a, b, c, d = vertices[j * 2 + 1], vertices[j * 2 + 2], vertices[j * 2 + 3], vertices[j * 2 + 4]
				mesh:OrientedTriangle(a, b, d, n[1], n[2], n[3])
				mesh:OrientedTriangle(a, d, c, n[1], n[2], n[3])
			end
		end
	end

	-- below the outer half of a brow, and on from its end, there are some that are short, fine and far apart. They come from below, and their
	-- tips are along its lower edge
	local function add_fine_hairs(k, surface, hidden, shape, bend_brow)
		local first, last = shape[1][1], shape[#shape][1]
		local fine = form and form.fine or 0
		-- none at -1
		local share = fine > 0 and mix(0.55, 1, fine) or 0.55 * (1 + fine)
		local fine_seed, kept = 100 + k, hair_seed
		hair_seed = 200 + k

		local function pick(low, high)
			fine_seed = (fine_seed * 16807) % 2147483647
			return low + (high - low) * fine_seed / 2147483647
		end

		-- the first few of these are alike
		for _ = 1, 5 do
			pick(0, 1)
		end

		-- the middle of the brow, or its lower edge, and how steep it is there
		local function get_place(x, across)
			local low, high = sample(shape, x)
			local at_x, at_y = bend_brow(x, mix(low, high, across))
			low, high = sample(shape, x - 2)
			local before_x, before_y = bend_brow(x - 2, mix(low, high, across))
			return at_x,
			at_y,
			math.deg(math.atan2(at_y - before_y, max(at_x - before_x, 0.1)))
		end

		for i = 1, FINE do
			local at = (i - 0.5 + pick(-0.5, 0.5)) / FINE
			local x, y, steep
			local length, start

			if at < FINE_BELOW then
				local t = at / FINE_BELOW
				x, y, steep = get_place(mix(first, last, mix(0.4, 1, t ^ 0.8)), 0.45)
				-- not all of them reach the brow
				y = y - pick(0, 1) ^ 2 * 0.9 * sin(math.pi * mix(0.15, 0.95, t))
				length = pick(2.4, 4.4)
				start = mix(78, 82, t)
			else
				local t = (at - FINE_BELOW) / (1 - FINE_BELOW)
				x, y, steep = get_place(last, 0.6)
				local way = rad(max(steep, -42) - 10 * t)
				local far = (t * 1.05 - 0.05) * FINE_FAR
				x, y = x + cos(way) * far, y + sin(way) * far - pick(0, 1) ^ 2 * 0.4
				length = pick(1.4, 2.6)
				start = mix(76, 42, t)
			end

			local curl = get_curl(i)
			local angle, bend = rad(start + max(steep, -42) * 0.5 + pick(-8, 8)), rad(pick(28, 52))

			-- from the tip to where it grows
			for j = 1, ROWS do
				local a = angle - get_turn(bend, curl, j / ROWS)
				x, y = x - cos(a) * length / ROWS, y - sin(a) * length / ROWS
			end

			add_card(
				surface,
				hidden,
				(i * GOLDEN) % 1 < share,
				x,
				y,
				angle,
				bend,
				curl,
				length,
				FINE_WIDTH * pick(0.75, 1.2),
				0.3,
				0,
				CELLS - 1 - i % SINGLES,
				1
			)
		end

		hair_seed = kept
	end

	for k, eye in ipairs(found.eyes) do
		local surface = get_surface((reference or found).geometry, reference and reference.eyes[k] or eye)
		local shape = style.shape[eye.index]
		local first, last = shape[1][1], shape[#shape][1]
		local bend_brow, longer, is_inside = get_bend(shape, form)
		local trim = is_inside and form.trim or 0
		local hidden = {project(surface, 2, 12)}
		-- how many of the tufts there are, as many for each millimeter unless they are to be denser
		local cover = 1

		if form then
			cover = (
					1 + form.density * (
						form.density > 0 and
						0.9 or
						0.75
					)
				) * longer * max(get_scale(form, 0.5), 1) * (
					1 + TRIM_MORE * get_trimmed(form)
				)
		end

		for i = 1, style.loose and floor(style.tufts * MOST) or style.tufts do
			-- those that are more than the style has are spread over all of it as well
			local place = (i - 1) % style.tufts + 1
			local more = floor((i - 1) / style.tufts)
			-- thinner toward the inner end
			local along = min(max((place - 0.5 + random(-0.5, 0.5)) / style.tufts, 0), 1) ^ 0.86
			-- and at the upper and lower edges
			local across = (i * GOLDEN) % 1
			across = mix(across, 0.5 + 4 * (across - 0.5) ^ 3, 0.4) + random(-0.08, 0.08)
			-- the inner end has no edge: fewer hairs, that are shorter and less in order
			local loose = style.loose and max(1 - along / 0.25, 0) or 0
			local is_single = false

			if style.loose then
				-- the edges are not a line: some are beside them, and those next to them have fewer hairs
				if random(0, 1) < 0.2 then
					across = random(0, 1) < 0.5 and random(-0.32, 0.05) or random(0.92, 1.28)
					is_single = true
				else
					is_single = random(0.2, 0.5) < math.abs(across - 0.5)
				end
			end

			-- none beside the edges, and the start is as full as the rest
			across = mix(across, (i * GOLDEN) % 1, trim)
			loose = loose * (1 - trim)
			local x = mix(first, last, along) + (
					style.loose and
					(
						random(-1, 1) + random(-1, 1)
					) * 2.4 * loose or
					0
				)
			local low, high = sample(shape, x)
			local at = x
			local _, bent_low, tilt, steep = bend_brow(at, low)
			x, high = bend_brow(at, high)
			low = bent_low
			-- hair that goes up starts lower
			local y = mix(low, high, 0.04 + mix(0.78, 0.92, trim) * across)

			-- the start slants
			if is_inside then
				local low_before, high_before = sample(shape, at)
				x = bend_brow(at, mix(low_before, high_before, min(max(across, 0), 1)))
			end

			local angle, bend
			local bunch = 0

			if style.loose then
				-- hairs that grow close to each other lean the same way, and there is more room between some of them
				local id = floor(x / BUNCH) * 57 + floor(y / BUNCH) * 131 + k * 17
				bunch = sin(id * 12.9898) * 43758.5453 % 1
				bend = random(4, 30)
				angle = get_flow(along, across) + bend / 2 + (bunch - 0.5) * 2 * style.wild * (1 + along)
			else
				local inner, middle, outer = style.angles[1], style.angles[2], style.angles[3]
				angle = along < 0.4 and
					mix(inner, middle, (along / 0.4) ^ 0.7) or
					mix(middle, outer, (along - 0.4) / 0.6)
				angle = angle + (0.5 - across) * 2 * style.gather
			end

			-- those of a trimmed one lie more along it, but less so at the start
			local lie = TRIM_LIE * trim * (0.45 + 0.55 * smoothstep(0, 0.3, along))
			angle = rad(
				mix(angle + tilt, (steep or 0) + (bend or 0) / 2, lie) + random(-1, 1) * style.wild * (
						1 - TRIM_WILD * trim
					)
			)
			local thin = min(1, (high - low) / 4)
			local length = style.length * mix(0.55, 1, thin) * random(0.7, 1.1) * (
					1 - 0.35 * loose
				) * (
					style.loose and
					is_single and
					0.8 or
					1
				)
			-- next to the nose they are fine and stand alone
			local width = style.width * mix(0.6, 1, thin) * random(0.8, 1.15) * (1 - 0.5 * loose)
			bend = rad(bend or random(-10, 22))
			local stub = 0

			-- a hair that would leave the outline is cut, and grows from further back if it can
			if trim > 0 then
				local way = angle - bend / 2
				local dx, dy = cos(way), sin(way)
				local ahead, behind = 0, 0

				while
					ahead < length and
					is_inside(x + dx * (ahead + TRIM_STEP), y + dy * (ahead + TRIM_STEP))
				do
					ahead = ahead + TRIM_STEP
				end

				while
					ahead + behind < length and
					is_inside(x - dx * (behind + TRIM_STEP), y - dy * (behind + TRIM_STEP))
				do
					behind = behind + TRIM_STEP
				end

				local cut = min(length, max(ahead + behind, TRIM_LEAST))
				local back = min(max(cut - ahead, 0), behind) * trim
				x, y = x - dx * back, y - dy * back
				length = mix(length, cut + (i * GOLDEN * 3) % 1 * TRIM_UNEVEN, trim)
				-- stubs would be as wide as they are long
				width = width * mix(1, min(length / 4, 1), trim)
				stub = trim * (1 - smoothstep(TRIM_LEAST, 3, length))
			end

			local lift = style.lift * random(0.35, 1) * (1 - 0.4 * trim)
			local roll = random(-0.18, 0.18)
			local cell = floor(random(0, CELLS - 0.001))

			if is_single then
				cell = CELLS - 1 - cell % SINGLES
			elseif style.loose then
				cell = cell % (CELLS - SINGLES)
			end

			-- as dense where it is narrow
			local share = 1 - loose * 0.55

			if style.loose then
				share = share * mix(0.2, 1, min((high - low) / 6.5, 1)) * mix(1, 0.72, along) * mix(0.35, 1, bunch * 7 % 1)
			end

			share = share * min(max(cover - more, 0), 1) * (1 - 0.8 * stub)
			add_card(
				surface,
				hidden,
				(i * GOLDEN * 7) % 1 >= 1 - share,
				x,
				y,
				angle,
				bend,
				get_curl(i),
				length,
				width,
				lift,
				roll,
				cell,
				is_single and 2 or 3
			)
		end

		if style.loose then add_fine_hairs(k, surface, hidden, shape, bend_brow) end
	end

	out.hairs = hairs
	return out
end

-- returns a mesh for a face (face.Find) with the skin and the flexes of what it lies on: each
-- of its vertices is held by the place on the face it is above
-- With a reference, the same face with another shape, the style is made for that one and its places are taken over. form is from GetForm, or
-- nil for the style as it is
function eyebrows.BuildOn(found, style, reference, form)
	local made = make_hairs(found, eyebrows.Styles[style], reference, form)
	local polygon = face.BuildPolygon(
		"eyebrows",
		made.mesh,
		found.skin,
		made.held,
		reference and get_mover(found, made.held, made.heights, made.tufts)
	)
	polygon.Strands = made.hairs
	return polygon
end

-- what BuildOn (or BuildPaintOn with is_paint) puts on faces like the reference, for Place: what holds each vertex and how far above it is
function eyebrows.GetPlaces(reference, style, form, is_paint)
	local made = (
		is_paint and
		make_paint or
		make_hairs
	)(reference, eyebrows.Styles[style], nil, form, true)
	return {held = made.held, heights = made.heights}
end

-- the position and the normal of vertex i, from 1, on the face that has these vertices
function eyebrows.Place(places, vertices, i)
	local position, normal = move(vertices, places.held[i])
	return add(position, normal, places.heights[i]), normal
end

-- the same for the model of a visual, and the material
function eyebrows.Build(visual, skeleton, style)
	local found = face.Find(visual, skeleton)

	if not found then return end

	return eyebrows.BuildOn(found, style),
	hair.GetMaterial(eyebrows.Styles[style].material)
end

return eyebrows
