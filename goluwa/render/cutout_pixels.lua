local ffi = require("ffi")
local cutout_pixels = {}

function cutout_pixels.Dilate(pixels, width, height, tile_width, passes)
	local count = width * height
	local filled = ffi.new("uint8_t[?]", count)
	local queue = ffi.new("uint32_t[?]", count)
	local depths = ffi.new("uint8_t[?]", count)
	local tail = 0
	local sum_r, sum_g, sum_b = 0, 0, 0

	for i = 0, count - 1 do
		if pixels[i * 4 + 3] > 0 then
			filled[i] = 1
			queue[tail] = i
			tail = tail + 1
			sum_r, sum_g, sum_b = sum_r + pixels[i * 4], sum_g + pixels[i * 4 + 1], sum_b + pixels[i * 4 + 2]
		end
	end

	if tail == 0 then return end

	local opaque = tail
	local head = 0

	while head < tail do
		local i = queue[head]
		head = head + 1
		local depth = depths[i]

		if depth < passes then
			local x, y = i % width, math.floor(i / width)
			local tile_start = x - x % tile_width

			for dy = -1, 1 do
				local ny = y + dy

				if ny >= 0 and ny < height then
					for dx = -1, 1 do
						local nx = x + dx

						if nx >= tile_start and nx < tile_start + tile_width then
							local j = ny * width + nx

							if filled[j] == 0 then
								filled[j] = 1
								depths[j] = depth + 1
								pixels[j * 4], pixels[j * 4 + 1], pixels[j * 4 + 2] = pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2]
								queue[tail] = j
								tail = tail + 1
							end
						end
					end
				end
			end
		end
	end

	local r, g, b = sum_r / opaque, sum_g / opaque, sum_b / opaque

	for i = 0, count - 1 do
		if filled[i] == 0 then
			pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2] = r, g, b
		end
	end
end

function cutout_pixels.BuildMipChain(pixels, width, height, cutoff)
	local levels = {{width = width, height = height, offset = 0, size = width * height * 4}}
	local total = width * height * 4
	local w, h = width, height

	while w > 1 or h > 1 do
		w, h = math.max(math.floor(w / 2), 1), math.max(math.floor(h / 2), 1)
		levels[#levels + 1] = {width = w, height = h, offset = total, size = w * h * 4}
		total = total + w * h * 4
	end

	local data = ffi.new("uint8_t[?]", total)
	ffi.copy(data, pixels, width * height * 4)
	local threshold = cutoff * 255
	local passing = 0

	for i = 0, width * height - 1 do
		if pixels[i * 4 + 3] >= threshold then passing = passing + 1 end
	end

	local coverage = passing / (width * height)

	for level = 2, #levels do
		local source, destination = levels[level - 1], levels[level]
		local source_pixels, destination_pixels = data + source.offset, data + destination.offset
		local alpha = ffi.new("float[?]", destination.width * destination.height)

		for y = 0, destination.height - 1 do
			local y0 = math.min(y * 2, source.height - 1)
			local y1 = math.min(y * 2 + 1, source.height - 1)

			for x = 0, destination.width - 1 do
				local x0 = math.min(x * 2, source.width - 1)
				local x1 = math.min(x * 2 + 1, source.width - 1)
				local i = y * destination.width + x
				local a, b, c, d = (y0 * source.width + x0) * 4,
				(y0 * source.width + x1) * 4,
				(y1 * source.width + x0) * 4,
				(y1 * source.width + x1) * 4

				for k = 0, 2 do
					destination_pixels[i * 4 + k] = (
							source_pixels[a + k] + source_pixels[b + k] + source_pixels[c + k] + source_pixels[d + k] + 2
						) / 4
				end

				alpha[i] = (
						source_pixels[a + 3] + source_pixels[b + 3] + source_pixels[c + 3] + source_pixels[d + 3]
					) / 4
			end
		end

		local count = destination.width * destination.height
		local histogram = ffi.new("uint32_t[256]")

		for i = 0, count - 1 do
			histogram[math.min(math.floor(alpha[i] + 0.5), 255)] = histogram[math.min(math.floor(alpha[i] + 0.5), 255)] + 1
		end

		local wanted, seen, quantile = coverage * count, 0, 0

		for bin = 255, 1, -1 do
			seen = seen + histogram[bin]
			quantile = bin

			if seen >= wanted then break end
		end

		local high = math.min(math.max(threshold / math.max(quantile, 1), 1), 32)

		for i = 0, count - 1 do
			destination_pixels[i * 4 + 3] = math.min(alpha[i] * high + 0.5, 255)
		end

		if destination.width == 1 and destination.height == 1 then
			destination_pixels[3] = alpha[0] > 0 and 255 or 0
		end
	end

	return data, levels, total
end

do
	local function cross(o, a, b)
		return (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1])
	end

	local function convex_hull(points)
		table.sort(points, function(a, b)
			return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
		end)

		local hull = {}

		for pass = 1, 2 do
			local start = #hull

			for i = pass == 1 and 1 or #points, pass == 1 and #points or 1, pass == 1 and 1 or -1 do
				local p = points[i]

				while #hull >= start + 2 and cross(hull[#hull - 1], hull[#hull], p) <= 0 do
					hull[#hull] = nil
				end

				hull[#hull + 1] = p
			end

			hull[#hull] = nil
		end

		return hull
	end

	local function intersect(a, da, b, db)
		local denominator = da[1] * db[2] - da[2] * db[1]

		if math.abs(denominator) < 1e-9 then return nil end

		local t = ((b[1] - a[1]) * db[2] - (b[2] - a[2]) * db[1]) / denominator
		local u = ((b[1] - a[1]) * da[2] - (b[2] - a[2]) * da[1]) / denominator
		return {a[1] + da[1] * t, a[2] + da[2] * t}, t, u
	end

	local function reduce(poly, max_vertices)
		while #poly > max_vertices do
			local best, best_area, best_point = nil, math.huge, nil
			local n = #poly

			for i = 1, n do
				local p0, p1, p2, p3 = poly[(i - 2) % n + 1], poly[i], poly[i % n + 1], poly[(i + 1) % n + 1]
				local point, t, u = intersect(p1, {p1[1] - p0[1], p1[2] - p0[2]}, p2, {p2[1] - p3[1], p2[2] - p3[2]})

				if point and t >= 0 and u >= 0 then
					local area = math.abs(cross(p1, point, p2)) / 2

					if area < best_area then best, best_area, best_point = i, area, point end
				end
			end

			if not best then break end

			poly[best] = best_point
			table.remove(poly, best % n + 1)
		end

		return poly
	end

	local function offset(poly, distance)
		local n = #poly
		local lines = {}

		for i = 1, n do
			local a, b = poly[i], poly[i % n + 1]
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local length = math.sqrt(dx * dx + dy * dy)
			local nx, ny = dy / length * distance, -dx / length * distance
			lines[i] = {{a[1] + nx, a[2] + ny}, {dx, dy}}
		end

		local out = {}

		for i = 1, n do
			local previous, current = lines[(i - 2) % n + 1], lines[i]
			out[i] = intersect(previous[1], previous[2], current[1], current[2]) or current[1]
		end

		return out
	end

	local function clip(poly, axis, value, keep_below)
		local out = {}
		local n = #poly

		for i = 1, n do
			local a, b = poly[i], poly[i % n + 1]
			local a_in = keep_below and a[axis] <= value or not keep_below and a[axis] >= value
			local b_in = keep_below and b[axis] <= value or not keep_below and b[axis] >= value

			if a_in then out[#out + 1] = a end

			if a_in ~= b_in then
				local t = (value - a[axis]) / (b[axis] - a[axis])
				local point = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
				point[axis] = value
				out[#out + 1] = point
			end
		end

		return out
	end

	function cutout_pixels.Outline(pixels, width, height, tile_width, max_vertices, padding)
		local tiles = {}

		for tile = 0, width / tile_width - 1 do
			local x0 = tile * tile_width
			local points = {}

			for y = 0, height - 1 do
				local row = y * width
				local first, last

				for x = x0, x0 + tile_width - 1 do
					if pixels[(row + x) * 4 + 3] > 0 then
						first = first or x
						last = x
					end
				end

				if first then
					points[#points + 1] = {first - x0, y}
					points[#points + 1] = {first - x0, y + 1}
					points[#points + 1] = {last - x0 + 1, y}
					points[#points + 1] = {last - x0 + 1, y + 1}
				end
			end

			local poly

			if #points == 0 then
				poly = {}
			else
				poly = offset(reduce(convex_hull(points), max_vertices), padding)
				poly = clip(poly, 1, 0, false)
				poly = clip(poly, 1, tile_width, true)
				poly = clip(poly, 2, 0, false)
				poly = clip(poly, 2, height, true)

				for i, p in ipairs(poly) do
					poly[i] = {p[1] / tile_width, p[2] / height}
				end
			end

			tiles[tile + 1] = poly
		end

		return tiles
	end
end

return cutout_pixels
