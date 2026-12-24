local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local M = {}
local COMPUTE_DESCRIPTOR_SET_COUNT = 1024

local function get_pipelines()
	if M.pipelines then return M.pipelines end

	M.pipelines = {
		combine = EasyPipelineCompute.New{
			Name = "msdf_combine",
			DescriptorSetCount = COMPUTE_DESCRIPTOR_SET_COUNT,
			Bindless = false,
			StorageImages = {{Name = "out_tex", Format = "rgba8", Access = "writeonly"}},
			StorageBuffers = {{binding_index = 1}},
			Block = {
				{"max_dist", "float"},
				{"num_edges", "int"},
				{"even_odd", "int"},
				{"pseudo", "int"},
			},
			Write = function(self, block)
				block.max_dist = self.current_max_dist
				block.num_edges = self.current_num_edges
				block.even_odd = self.current_even_odd
				block.pseudo = self.current_pseudo
				return block
			end,
			Shader = [[

				[vk::binding(1, 0)] globallycoherent RWStructuredBuffer<float, Std430DataLayout> edge_buf;

				struct Best {
					float dist;
					float ortho;
					float signed_dist;
				};

				void consider(inout Best best, float dist, float ortho, float signed_dist) {
					if (dist < best.dist - 1e-5 || (dist < best.dist + 1e-5 && ortho < best.ortho)) {
						best.dist = dist;
						best.ortho = ortho;
						best.signed_dist = signed_dist;
					}
				}

				void main() {
					int2 pos = int2(thread_id.xy);
					int2 size = image_size(out_tex);
					if (pos.x >= size.x || pos.y >= size.y) return;
					float2 p = float2(pos) + 0.5;

					int winding = 0;
					for (int i = 0; i < compute.num_edges; i++) {
						int idx = i * 6;
						float ay = edge_buf[idx + 1];
						float by = edge_buf[idx + 3];
						if ((ay > p.y) != (by > p.y)) {
							float x_int = edge_buf[idx] + (p.y - ay) / (by - ay) * (edge_buf[idx + 2] - edge_buf[idx]);
							if (x_int > p.x) winding += (by > ay) ? 1 : -1;
						}
					}
					bool inside = compute.even_odd != 0 ? ((winding & 1) != 0) : (winding != 0);
					float d_sign = inside ? 1.0 : -1.0;

					Best best_r = Best(1e10, 1e10, d_sign * 1e10);
					Best best_g = best_r;
					Best best_b = best_r;
					float nearest = 1e10;

					for (int i = 0; i < compute.num_edges; i++) {
						int idx = i * 6;
						float2 a = float2(edge_buf[idx], edge_buf[idx + 1]);
						float2 b = float2(edge_buf[idx + 2], edge_buf[idx + 3]);
						int channel = int(edge_buf[idx + 4] + 0.5);
						float side = edge_buf[idx + 5];

						float2 ab = b - a;
						float2 ap = p - a;
						float len2 = max(dot(ab, ab), 1e-12);
						float t = dot(ap, ab) / len2;
						float2 q = ap - ab * clamp(t, 0.0, 1.0);
						float dist = length(q);
						float signed_dist = d_sign * dist;
						float ortho = 0.0;

						if (compute.pseudo != 0 && (t <= 0.0 || t >= 1.0)) {
							float perp = (ab.x * ap.y - ab.y * ap.x) * rsqrt(len2);
							ortho = abs(dot(q, ab)) / max(dist * sqrt(len2), 1e-9);
							signed_dist = side * perp;
						}

						nearest = min(nearest, dist);

						if ((channel & 1) != 0) consider(best_r, dist, ortho, signed_dist);
						if ((channel & 2) != 0) consider(best_g, dist, ortho, signed_dist);
						if ((channel & 4) != 0) consider(best_b, dist, ortho, signed_dist);
					}

					float3 sd = float3(best_r.signed_dist, best_g.signed_dist, best_b.signed_dist);
					float3 v = clamp(sd / compute.max_dist + 0.5, 0.0, 1.0);
					float a = clamp(d_sign * nearest / compute.max_dist + 0.5, 0.0, 1.0);
					out_tex[pos] = float4(v, a);
				}
			]],
		},
	}
	return M.pipelines
end

local function get_contour_ranges(edges)
	local ranges = {}

	for i, edge in ipairs(edges) do
		local range = ranges[edge.contour]

		if not range then
			range = {first = i, last = i, area = 0}
			ranges[edge.contour] = range
		end

		range.last = i
		range.area = range.area + (edge.p0.x * edge.p1.y - edge.p1.x * edge.p0.y) / 2
	end

	return ranges
end

local function point_in_contour(edges, range, x, y)
	local inside = false

	for i = range.first, range.last do
		local e = edges[i]
		local ay, by = e.p0.y, e.p1.y

		if (ay > y) ~= (by > y) then
			if e.p0.x + (y - ay) / (by - ay) * (e.p1.x - e.p0.x) > x then
				inside = not inside
			end
		end
	end

	return inside
end

local function compute_contour_sides(edges, fill_rule)
	local ranges = get_contour_ranges(edges)
	local sides = {}

	if fill_rule == "evenodd" then
		for id, range in pairs(ranges) do
			local first = edges[range.first]
			local depth = 0

			for other_id, other in pairs(ranges) do
				if other_id ~= id and point_in_contour(edges, other, first.p0.x, first.p0.y) then
					depth = depth + 1
				end
			end

			local orientation = range.area >= 0 and 1 or -1
			sides[id] = depth % 2 == 0 and orientation or -orientation
		end
	else
		local largest, largest_area = nil, -1

		for id, range in pairs(ranges) do
			if math.abs(range.area) > largest_area then
				largest, largest_area = id, math.abs(range.area)
			end
		end

		local orientation = ranges[largest].area >= 0 and 1 or -1

		for id in pairs(ranges) do
			sides[id] = orientation
		end
	end

	return sides
end

-- fonts draw a glyph out of shapes that lie over each other, or that cross themselves. what is left of the edges is the
-- outline of all of it together, the parts that are buried inside would make holes
local get_visible_edges

do
	local EPSILON = 1e-9
	local OFFSET = 1e-3

	local function is_inside(edges, x, y)
		local winding = 0

		for i = 1, #edges do
			local a, b = edges[i].p0, edges[i].p1

			if (a.y > y) ~= (b.y > y) then
				if a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) > x then
					winding = winding + (b.y > a.y and 1 or -1)
				end
			end
		end

		return winding ~= 0
	end

	local function by_position(a, b)
		return a.t < b.t
	end

	local function is_between(t)
		return t > EPSILON and t < 1 - EPSILON
	end

	local function add_cut(cuts, i, t, point)
		cuts[i] = cuts[i] or {}
		table.insert(cuts[i], {t = t, point = point})
	end

	-- both edges get the very same point, so that there is no gap between what is left of them
	local function find_cuts(edges)
		local cuts = {}

		for i = 1, #edges do
			local a = edges[i]
			local ax, ay = a.p0.x, a.p0.y
			local adx, ady = a.p1.x - ax, a.p1.y - ay
			local min_x, max_x = math.min(ax, a.p1.x), math.max(ax, a.p1.x)
			local min_y, max_y = math.min(ay, a.p1.y), math.max(ay, a.p1.y)

			for j = i + 1, #edges do
				local b = edges[j]
				local bx, by, cx, cy = b.p0.x, b.p0.y, b.p1.x, b.p1.y

				if
					math.max(bx, cx) >= min_x and
					math.min(bx, cx) <= max_x and
					math.max(by, cy) >= min_y and
					math.min(by, cy) <= max_y
				then
					local bdx, bdy = cx - bx, cy - by
					local determinant = adx * bdy - ady * bdx

					if math.abs(determinant) > EPSILON then
						local t = ((bx - ax) * bdy - (by - ay) * bdx) / determinant
						local u = ((bx - ax) * ady - (by - ay) * adx) / determinant

						if t > -EPSILON and t < 1 + EPSILON and u > -EPSILON and u < 1 + EPSILON then
							local point = {x = ax + adx * t, y = ay + ady * t}

							if is_between(t) then add_cut(cuts, i, t, point) end

							if is_between(u) then add_cut(cuts, j, u, point) end
						end
					end
				end
			end
		end

		return cuts
	end

	function get_visible_edges(edges)
		local cuts = find_cuts(edges)

		if not next(cuts) and edges[1].contour == edges[#edges].contour then
			return edges
		end

		local out = {}

		local function add(edge, p0, p1)
			local dx, dy = p1.x - p0.x, p1.y - p0.y
			local length = math.sqrt(dx * dx + dy * dy)

			if length < EPSILON then return end

			local x, y = (p0.x + p1.x) / 2, (p0.y + p1.y) / 2
			local nx, ny = -dy / length * OFFSET, dx / length * OFFSET

			if is_inside(edges, x + nx, y + ny) and is_inside(edges, x - nx, y - ny) then
				return
			end

			out[#out + 1] = {p0 = p0, p1 = p1, channel = edge.channel, contour = edge.contour}
		end

		for i, edge in ipairs(edges) do
			local from = edge.p0

			if cuts[i] then
				table.sort(cuts[i], by_position)

				for _, cut in ipairs(cuts[i]) do
					add(edge, from, cut.point)
					from = cut.point
				end
			end

			add(edge, from, edge.p1)
		end

		return out
	end
end

local function create_edge_buffer(edges, channel_override, fill_rule)
	local sides = compute_contour_sides(edges, fill_rule)

	if fill_rule == "nonzero" and #edges > 0 then
		edges = get_visible_edges(edges)
	end

	local count = #edges
	local edge_data = ffi.new("float[?]", count * 6)

	for i, edge in ipairs(edges) do
		local idx = (i - 1) * 6
		edge_data[idx + 0] = edge.p0.x
		edge_data[idx + 1] = edge.p0.y
		edge_data[idx + 2] = edge.p1.x
		edge_data[idx + 3] = edge.p1.y
		edge_data[idx + 4] = channel_override or edge.channel
		edge_data[idx + 5] = sides[edge.contour]
	end

	local edge_buffer = Buffer.New{
		device = render.GetDevice(),
		size = count * 6 * 4,
		usage = {"storage_buffer"},
	}
	edge_buffer:CopyData(edge_data, count * 6 * 4)
	return edge_buffer, count
end

function M.Build(opts)
	opts = opts or {}
	local width = assert(opts.width, "msdf.Build requires width")
	local height = assert(opts.height, "msdf.Build requires height")
	local spread = assert(opts.spread, "msdf.Build requires spread")
	local format = opts.format or "r8g8b8a8_unorm"
	local filter = opts.filter or "linear"
	local msdf_mode = opts.mode == "msdf"
	local edges = assert(opts.edges, "msdf.Build requires edges")
	local fill_rule = opts.fill_rule or "nonzero"
	local channel_override

	if not msdf_mode then channel_override = 7 end

	local edge_buffer, edge_count = create_edge_buffer(edges, channel_override, fill_rule)
	local texture = render.ExecuteCommand(function(cmd)
		local p = get_pipelines()
		local tex_final = Texture.New{
			width = width,
			height = height,
			format = format,
			sampler = {
				min_filter = filter,
				mag_filter = filter,
				wrap_s = "clamp_to_border",
				wrap_t = "clamp_to_border",
			},
			image = {usage = {"storage", "transfer_src", "sampled"}},
		}
		local pipe = p.combine
		pipe.current_max_dist = spread
		pipe.current_num_edges = edge_count
		pipe.current_even_odd = fill_rule == "evenodd" and 1 or 0
		pipe.current_pseudo = msdf_mode and 1 or 0
		pipe:Bind(cmd, {storage = {tex_final}, buffers = {edge_buffer}})
		pipe:DispatchForSize(cmd, width, height, 1)
		render.TransitionResourceToShaderRead(tex_final, {cmd = cmd, srcStage = "compute", srcAccess = "shader_write"})
		return tex_final
	end)
	edge_buffer:Remove()
	return texture
end

do
	local CHANNEL_R, CHANNEL_G, CHANNEL_B = 1, 2, 4
	local CHANNEL_WHITE = CHANNEL_R + CHANNEL_G + CHANNEL_B
	local CHANNEL_CYCLE = {CHANNEL_R + CHANNEL_G, CHANNEL_G + CHANNEL_B, CHANNEL_B + CHANNEL_R}
	local CORNER_ANGLE_THRESHOLD = math.rad(30)

	function M.ColorPolyline(poly, contour)
		local unique = {}

		for _, pt in ipairs(poly) do
			local last = unique[#unique]

			if not last or math.abs(pt.x - last.x) > 1e-9 or math.abs(pt.y - last.y) > 1e-9 then
				unique[#unique + 1] = pt
			end
		end

		local first, last = unique[1], unique[#unique]

		if
			#unique > 1 and
			math.abs(first.x - last.x) <= 1e-9 and
			math.abs(first.y - last.y) <= 1e-9
		then
			unique[#unique] = nil
		end

		poly = unique
		local n = #poly

		if n < 2 then return {} end

		local dirs = {}

		for i = 1, n do
			local a = poly[i]
			local b = poly[(i % n) + 1]
			local dx, dy = b.x - a.x, b.y - a.y
			local len = math.sqrt(dx * dx + dy * dy)

			if len < 1e-9 then
				dirs[i] = {x = 0, y = 0}
			else
				dirs[i] = {x = dx / len, y = dy / len}
			end
		end

		local corners = {}

		for i = 1, n do
			local prev = dirs[((i - 2) % n) + 1]
			local this = dirs[i]
			local cross = prev.x * this.y - prev.y * this.x
			local dot = prev.x * this.x + prev.y * this.y

			if math.atan2(math.abs(cross), dot) > CORNER_ANGLE_THRESHOLD then
				corners[#corners + 1] = i
			end
		end

		local edge_color = {}

		if #corners == 0 then
			for i = 1, n do
				edge_color[i] = CHANNEL_WHITE
			end
		else
			local run_starts = corners

			if #corners == 1 then
				local parts = math.min(3, n)
				run_starts = {}

				for k = 0, parts - 1 do
					run_starts[#run_starts + 1] = ((corners[1] - 1 + math.floor(k * n / parts)) % n) + 1
				end
			end

			local run_count = #run_starts

			for r = 1, run_count do
				local color_idx = (r - 1) % 3 + 1

				if r == run_count and run_count > 1 and color_idx == 1 then color_idx = 2 end

				local first = run_starts[r]
				local count = run_count == 1 and n or ((run_starts[r % run_count + 1] - first - 1) % n) + 1

				for k = 0, count - 1 do
					edge_color[((first - 1 + k) % n) + 1] = CHANNEL_CYCLE[color_idx]
				end
			end
		end

		local edges = {}

		for i = 1, n do
			edges[i] = {
				p0 = poly[i],
				p1 = poly[(i % n) + 1],
				channel = edge_color[i],
				contour = contour,
			}
		end

		return edges
	end
end

return M
