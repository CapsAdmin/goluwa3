local ffi = require("ffi")
local Assembler = import("goluwa/moondust.lua")
local R = Assembler.Registers
local x, y, z = 0, 8, 16
local WORK_EPSILON = 7 * 8
local WORK_FIRST = 8 * 8
local WORK_SIZE = 12
local constant_bits = ffi.new(ffi.typeof("union { double d; uint64_t u; }"))

local function at(reg, offset)
	if offset == 0 then return reg:MemoryAddress() end

	return reg + offset
end

local function load_constant(asm, xmm, value)
	constant_bits.d = value
	asm:mov(R.rbx, constant_bits.u)
	asm:movq(xmm, R.rbx)
end

local function clamp01(asm, value, scratch)
	asm:xorpd(scratch, scratch)
	asm:maxsd(value, scratch)
	load_constant(asm, scratch, 1)
	asm:minsd(value, scratch)
end

local function dot(asm, dst, scratch, ax, ay, az, bx, by, bz)
	asm:movsd(dst, ax)
	asm:mulsd(dst, bx)
	asm:movsd(scratch, ay)
	asm:mulsd(scratch, by)
	asm:addsd(dst, scratch)
	asm:movsd(scratch, az)
	asm:mulsd(scratch, bz)
	asm:addsd(dst, scratch)
end

local function difference(asm, dst, a, b)
	for i, offset in ipairs({x, y, z}) do
		asm:movsd(dst[i], at(a, offset))
		asm:subsd(dst[i], at(b, offset))
	end
end

local function load3(asm, dst, ptr)
	for i, offset in ipairs({x, y, z}) do
		asm:movsd(dst[i], at(ptr, offset))
	end
end

local function store3(asm, ptr, offset, src)
	for i = 1, 3 do
		asm:movsd(ptr + offset + (i - 1) * 8, src[i])
	end
end

local function point_distance_sq(asm, point)
	for i, offset in ipairs({x, y, z}) do
		local d = R["xmm" .. (6 + i)]
		asm:movsd(d, at(point, offset))
		asm:subsd(d, R["xmm" .. i])
	end

	dot(asm, R.xmm0, R.xmm10, R.xmm7, R.xmm8, R.xmm9, R.xmm7, R.xmm8, R.xmm9)
end

-- point at rax, triangle at rsi, rdx, rcx -> xmm0 distance squared, xmm1-3 closest point
local function point_triangle(asm)
	local ab = {R.xmm1, R.xmm2, R.xmm3}
	local ac = {R.xmm4, R.xmm5, R.xmm6}
	local ap = {R.xmm7, R.xmm8, R.xmm9}
	local zero = R.xmm9
	asm:Label("point_triangle")
	difference(asm, ab, R.rdx, R.rsi)
	difference(asm, ac, R.rcx, R.rsi)
	difference(asm, ap, R.rax, R.rsi)
	dot(asm, R.xmm10, R.xmm0, ab[1], ab[2], ab[3], ap[1], ap[2], ap[3])
	dot(asm, R.xmm11, R.xmm0, ac[1], ac[2], ac[3], ap[1], ap[2], ap[3])
	dot(asm, R.xmm7, R.xmm0, ab[1], ab[2], ab[3], ac[1], ac[2], ac[3])
	dot(asm, R.xmm8, R.xmm0, ab[1], ab[2], ab[3], ab[1], ab[2], ab[3])
	asm:movsd(R.xmm12, R.xmm10)
	asm:subsd(R.xmm12, R.xmm8)
	asm:movsd(R.xmm13, R.xmm11)
	asm:subsd(R.xmm13, R.xmm7)
	asm:movsd(R.xmm14, R.xmm10)
	asm:subsd(R.xmm14, R.xmm7)
	dot(asm, R.xmm8, R.xmm0, ac[1], ac[2], ac[3], ac[1], ac[2], ac[3])
	asm:movsd(R.xmm15, R.xmm11)
	asm:subsd(R.xmm15, R.xmm8)
	-- regions d1..d6 are xmm10, xmm11, xmm12, xmm13, xmm14, xmm15
	-- conditions branch with jb/jbe on "not (a >= b)" so an unordered compare fails them like Lua does
	asm:xorpd(zero, zero)
	asm:ucomisd(zero, R.xmm10)
	asm:jb("point_triangle_not_a")
	asm:ucomisd(zero, R.xmm11)
	asm:jb("point_triangle_not_a")
	load3(asm, ab, R.rsi)
	point_distance_sq(asm, R.rax)
	asm:ret()
	asm:Label("point_triangle_not_a")
	asm:ucomisd(R.xmm12, zero)
	asm:jb("point_triangle_not_b")
	asm:ucomisd(R.xmm12, R.xmm13)
	asm:jb("point_triangle_not_b")
	load3(asm, ab, R.rdx)
	point_distance_sq(asm, R.rax)
	asm:ret()
	asm:Label("point_triangle_not_b")
	asm:ucomisd(R.xmm15, zero)
	asm:jb("point_triangle_not_c")
	asm:ucomisd(R.xmm15, R.xmm14)
	asm:jb("point_triangle_not_c")
	load3(asm, ab, R.rcx)
	point_distance_sq(asm, R.rax)
	asm:ret()
	asm:Label("point_triangle_not_c")
	-- vc = d1 * d4 - d3 * d2
	asm:movsd(R.xmm7, R.xmm10)
	asm:mulsd(R.xmm7, R.xmm13)
	asm:movsd(R.xmm0, R.xmm12)
	asm:mulsd(R.xmm0, R.xmm11)
	asm:subsd(R.xmm7, R.xmm0)
	asm:ucomisd(zero, R.xmm7)
	asm:jb("point_triangle_not_ab")
	asm:ucomisd(R.xmm10, zero)
	asm:jb("point_triangle_not_ab")
	asm:ucomisd(zero, R.xmm12)
	asm:jb("point_triangle_not_ab")
	asm:movsd(R.xmm0, R.xmm10)
	asm:movsd(R.xmm8, R.xmm10)
	asm:subsd(R.xmm8, R.xmm12)
	asm:divsd(R.xmm0, R.xmm8)

	for i, offset in ipairs({x, y, z}) do
		asm:mulsd(ab[i], R.xmm0)
		asm:addsd(ab[i], at(R.rsi, offset))
	end

	asm:jmp("point_triangle_finish")
	asm:Label("point_triangle_not_ab")
	-- vb = d5 * d2 - d1 * d6
	asm:movsd(R.xmm8, R.xmm14)
	asm:mulsd(R.xmm8, R.xmm11)
	asm:movsd(R.xmm0, R.xmm10)
	asm:mulsd(R.xmm0, R.xmm15)
	asm:subsd(R.xmm8, R.xmm0)
	asm:ucomisd(zero, R.xmm8)
	asm:jb("point_triangle_not_ac")
	asm:ucomisd(R.xmm11, zero)
	asm:jb("point_triangle_not_ac")
	asm:ucomisd(zero, R.xmm15)
	asm:jb("point_triangle_not_ac")
	asm:movsd(R.xmm1, R.xmm11)
	asm:subsd(R.xmm1, R.xmm15)
	asm:movsd(R.xmm0, R.xmm11)
	asm:divsd(R.xmm0, R.xmm1)

	for i, offset in ipairs({x, y, z}) do
		asm:mulsd(ac[i], R.xmm0)
		asm:movsd(ab[i], at(R.rsi, offset))
		asm:addsd(ab[i], ac[i])
	end

	asm:jmp("point_triangle_finish")
	asm:Label("point_triangle_not_ac")
	-- va = d3 * d6 - d5 * d4
	asm:movsd(R.xmm0, R.xmm12)
	asm:mulsd(R.xmm0, R.xmm15)
	asm:movsd(zero, R.xmm14)
	asm:mulsd(zero, R.xmm13)
	asm:subsd(R.xmm0, zero)
	asm:xorpd(zero, zero)
	asm:ucomisd(zero, R.xmm0)
	asm:jb("point_triangle_inside")
	asm:subsd(R.xmm13, R.xmm12)
	asm:ucomisd(R.xmm13, zero)
	asm:jb("point_triangle_inside")
	asm:subsd(R.xmm14, R.xmm15)
	asm:ucomisd(R.xmm14, zero)
	asm:jb("point_triangle_inside")
	asm:movsd(R.xmm9, R.xmm13)
	asm:addsd(R.xmm9, R.xmm14)
	asm:movsd(R.xmm10, R.xmm13)
	asm:divsd(R.xmm10, R.xmm9)

	for i, offset in ipairs({x, y, z}) do
		asm:movsd(ab[i], at(R.rcx, offset))
		asm:subsd(ab[i], at(R.rdx, offset))
		asm:mulsd(ab[i], R.xmm10)
		asm:addsd(ab[i], at(R.rdx, offset))
	end

	asm:jmp("point_triangle_finish")
	asm:Label("point_triangle_inside")
	asm:movsd(R.xmm10, R.xmm0)
	asm:addsd(R.xmm10, R.xmm8)
	asm:addsd(R.xmm10, R.xmm7)

	for i, offset in ipairs({x, y, z}) do
		asm:mulsd(ab[i], R.xmm8)
		asm:mulsd(ac[i], R.xmm7)
		asm:addsd(ab[i], ac[i])
		asm:divsd(ab[i], R.xmm10)
		asm:addsd(ab[i], at(R.rsi, offset))
	end

	asm:Label("point_triangle_finish")
	point_distance_sq(asm, R.rax)
	asm:ret()
end

-- point at rax, segment from r10 to r11 -> xmm0 distance squared, xmm1-3 closest point
local function point_segment(asm)
	local a = {R.xmm1, R.xmm2, R.xmm3}
	local d = {R.xmm4, R.xmm5, R.xmm6}
	asm:Label("point_segment")
	load3(asm, a, R.r10)
	load3(asm, d, R.r11)

	for i = 1, 3 do
		asm:subsd(d[i], a[i])
	end

	dot(asm, R.xmm7, R.xmm8, d[1], d[2], d[3], d[1], d[2], d[3])
	load_constant(asm, R.xmm8, 1e-30)
	asm:maxsd(R.xmm7, R.xmm8)

	for i, offset in ipairs({x, y, z}) do
		local term = i == 1 and R.xmm8 or R.xmm9
		asm:movsd(term, at(R.rax, offset))
		asm:subsd(term, a[i])
		asm:mulsd(term, d[i])

		if i > 1 then asm:addsd(R.xmm8, term) end
	end

	asm:divsd(R.xmm8, R.xmm7)
	clamp01(asm, R.xmm8, R.xmm9)

	for i = 1, 3 do
		asm:mulsd(d[i], R.xmm8)
		asm:addsd(a[i], d[i])
	end

	point_distance_sq(asm, R.rax)
	asm:ret()
end

-- segment at rdi, rdi + 24, edge from r10 to r11 -> xmm0 distance squared, xmm1-3 point on the segment, xmm4-6 point on the edge
local function segment_segment(asm)
	local u = {R.xmm1, R.xmm2, R.xmm3}
	local w = {R.xmm4, R.xmm5, R.xmm6}
	local v = {R.xmm7, R.xmm8, R.xmm9}
	local A, B, D, E, F = R.xmm10, R.xmm11, R.xmm12, R.xmm13, R.xmm14
	asm:Label("segment_segment")

	for i, offset in ipairs({x, y, z}) do
		asm:movsd(u[i], R.rdi + 24 + offset)
		asm:subsd(u[i], at(R.rdi, offset))
	end

	difference(asm, w, R.r11, R.r10)
	difference(asm, v, R.r10, R.rdi)
	dot(asm, A, R.xmm15, u[1], u[2], u[3], u[1], u[2], u[3])
	dot(asm, B, R.xmm15, u[1], u[2], u[3], v[1], v[2], v[3])
	dot(asm, D, R.xmm15, u[1], u[2], u[3], w[1], w[2], w[3])
	dot(asm, E, R.xmm15, w[1], w[2], w[3], w[1], w[2], w[3])
	dot(asm, F, R.xmm15, w[1], w[2], w[3], v[1], v[2], v[3])
	load_constant(asm, R.xmm15, 1e-12)
	asm:ucomisd(R.xmm15, A)
	asm:jae("segment_segment_point_a")
	asm:ucomisd(R.xmm15, E)
	asm:jae("segment_segment_point_c")
	asm:movsd(R.xmm15, A)
	asm:mulsd(R.xmm15, E)
	asm:movsd(R.xmm7, D)
	asm:mulsd(R.xmm7, D)
	asm:ucomisd(R.xmm7, R.xmm15)
	asm:jae("segment_segment_parallel")
	-- s = clamp((B * E - D * F) / (A * E - D * D))
	asm:movsd(R.xmm7, B)
	asm:mulsd(R.xmm7, E)
	asm:movsd(R.xmm8, D)
	asm:mulsd(R.xmm8, F)
	asm:subsd(R.xmm7, R.xmm8)
	asm:movsd(R.xmm8, A)
	asm:mulsd(R.xmm8, E)
	asm:movsd(R.xmm9, D)
	asm:mulsd(R.xmm9, D)
	asm:subsd(R.xmm8, R.xmm9)
	asm:divsd(R.xmm7, R.xmm8)
	clamp01(asm, R.xmm7, R.xmm9)
	-- t = clamp((s * D - F) / E)
	asm:movsd(R.xmm8, R.xmm7)
	asm:mulsd(R.xmm8, D)
	asm:subsd(R.xmm8, F)
	asm:divsd(R.xmm8, E)
	clamp01(asm, R.xmm8, R.xmm9)
	-- s = clamp((t * D + B) / A)
	asm:movsd(R.xmm7, R.xmm8)
	asm:mulsd(R.xmm7, D)
	asm:addsd(R.xmm7, B)
	asm:divsd(R.xmm7, A)
	clamp01(asm, R.xmm7, R.xmm9)

	for i, offset in ipairs({x, y, z}) do
		asm:mulsd(u[i], R.xmm7)
		asm:addsd(u[i], at(R.rdi, offset))
		asm:mulsd(w[i], R.xmm8)
		asm:addsd(w[i], at(R.r10, offset))
	end

	for i = 1, 3 do
		local term = i == 1 and R.xmm0 or R.xmm9
		asm:movsd(term, u[i])
		asm:subsd(term, w[i])
		asm:mulsd(term, term)

		if i > 1 then asm:addsd(R.xmm0, term) end
	end

	asm:ret()
	asm:Label("segment_segment_point_a")
	asm:mov(R.rax, R.rdi)
	asm:call("point_segment")

	for i = 1, 3 do
		asm:movsd(w[i], u[i])
	end

	load3(asm, u, R.rdi)
	asm:ret()
	asm:Label("segment_segment_point_c")
	asm:mov(R.rax, R.r10)
	asm:mov(R.r10, R.rdi)
	asm:lea(R.r11, R.rdi + 24)
	asm:call("point_segment")
	load3(asm, w, R.rax)
	asm:ret()
	asm:Label("segment_segment_parallel")
	asm:mov(R.rax, R.rdi)
	asm:call("point_segment")
	asm:movsd(R.r9 + WORK_FIRST, R.xmm0)
	store3(asm, R.r9, WORK_FIRST + 8, u)
	asm:mov(R.rax, R.r10)
	asm:mov(R.r10, R.rdi)
	asm:lea(R.r11, R.rdi + 24)
	asm:call("point_segment")
	asm:ucomisd(R.xmm0, R.r9 + WORK_FIRST)
	asm:ja("segment_segment_parallel_first")
	load3(asm, w, R.rax)
	asm:ret()
	asm:Label("segment_segment_parallel_first")
	asm:movsd(R.xmm0, R.r9 + WORK_FIRST)
	load3(asm, u, R.rdi)

	for i = 1, 3 do
		asm:movsd(w[i], R.r9 + WORK_FIRST + i * 8)
	end

	asm:ret()
end

local function edge_side(asm, from, to)
	local p = {R.xmm1, R.xmm2, R.xmm3}
	local pa = {R.xmm8, R.xmm9, R.xmm10}
	local e = {R.xmm11, R.xmm12, R.xmm13}

	for i, offset in ipairs({x, y, z}) do
		asm:movsd(pa[i], p[i])
		asm:subsd(pa[i], at(from, offset))
	end

	difference(asm, e, to, from)

	for i, terms in ipairs{
		{e[2], pa[3], e[3], pa[2]},
		{e[3], pa[1], e[1], pa[3]},
		{e[1], pa[2], e[2], pa[1]},
	} do
		local dst = i == 1 and R.xmm7 or R.xmm14
		asm:movsd(dst, terms[1])
		asm:mulsd(dst, terms[2])
		asm:movsd(R.xmm15, terms[3])
		asm:mulsd(R.xmm15, terms[4])
		asm:subsd(dst, R.xmm15)
		asm:mulsd(dst, at(R.r8, (i - 1) * 8))

		if i > 1 then asm:addsd(R.xmm7, R.xmm14) end
	end
end

local function store_candidate(asm, skip, point, closest)
	asm:movsd(R.xmm15, R.r9:MemoryAddress())
	asm:ucomisd(R.xmm15, R.xmm0)
	asm:jbe(skip)
	asm:movsd(R.r9:MemoryAddress(), R.xmm0)
	store3(asm, R.r9, 32, closest)

	if point[1] then
		store3(asm, R.r9, 8, point)
	else
		for i = 0, 2 do
			asm:movsd(R.xmm15, point + i * 8)
			asm:movsd(R.r9 + 8 + i * 8, R.xmm15)
		end
	end

	asm:Label(skip)
end

-- void (const double segment[6], const Vec3 *v0, *v1, *v2, const Vec3 *face_normal or NULL, double epsilon, double work[12])
-- work[0] is the distance squared, work[1..3] the point on the segment, work[4..6] the point on the triangle
local function build()
	local asm = Assembler()
	local p = {R.xmm1, R.xmm2, R.xmm3}
	asm:push(R.rbx)
	asm:movsd(R.r9 + WORK_EPSILON, R.xmm0)
	asm:cmp(R.r8, 0)
	asm:je("no_face")
	-- den = n . (b - a)
	difference(asm, p, R.rdi + 24, R.rdi)
	asm:movsd(R.xmm4, R.r8:MemoryAddress())
	asm:mulsd(R.xmm4, R.xmm1)

	for i = 2, 3 do
		asm:movsd(R.xmm5, R.r8 + (i - 1) * 8)
		asm:mulsd(R.xmm5, p[i])
		asm:addsd(R.xmm4, R.xmm5)
	end

	asm:xorpd(R.xmm5, R.xmm5)
	asm:subsd(R.xmm5, R.xmm4)
	asm:maxsd(R.xmm5, R.xmm4)
	asm:ucomisd(R.xmm5, R.r9 + WORK_EPSILON)
	asm:jbe("no_face")

	-- t = n . (v0 - a) / den
	for i, offset in ipairs({x, y, z}) do
		local term = i == 1 and R.xmm6 or R.xmm7
		asm:movsd(term, at(R.rsi, offset))
		asm:subsd(term, at(R.rdi, offset))
		asm:mulsd(term, at(R.r8, offset))

		if i > 1 then asm:addsd(R.xmm6, term) end
	end

	asm:divsd(R.xmm6, R.xmm4)
	asm:xorpd(R.xmm7, R.xmm7)
	asm:ucomisd(R.xmm6, R.xmm7)
	asm:jb("no_face")
	load_constant(asm, R.xmm7, 1)
	asm:ucomisd(R.xmm7, R.xmm6)
	asm:jb("no_face")

	for i, offset in ipairs({x, y, z}) do
		asm:mulsd(p[i], R.xmm6)
		asm:addsd(p[i], at(R.rdi, offset))
	end

	asm:xorpd(R.xmm0, R.xmm0)
	asm:subsd(R.xmm0, R.r9 + WORK_EPSILON)

	for _, edge in ipairs{{R.rsi, R.rdx}, {R.rdx, R.rcx}, {R.rcx, R.rsi}} do
		edge_side(asm, edge[1], edge[2])
		asm:ucomisd(R.xmm7, R.xmm0)
		asm:jb("no_face")
	end

	-- signed = (a - v0) . n + den * t
	for i, offset in ipairs({x, y, z}) do
		local term = i == 1 and R.xmm7 or R.xmm8
		asm:movsd(term, at(R.rdi, offset))
		asm:subsd(term, at(R.rsi, offset))
		asm:mulsd(term, at(R.r8, offset))

		if i > 1 then asm:addsd(R.xmm7, term) end
	end

	asm:movsd(R.xmm8, R.xmm4)
	asm:mulsd(R.xmm8, R.xmm6)
	asm:addsd(R.xmm7, R.xmm8)
	asm:movsd(R.xmm8, R.xmm7)
	asm:mulsd(R.xmm8, R.xmm7)
	asm:movsd(R.r9:MemoryAddress(), R.xmm8)
	store3(asm, R.r9, 8, p)

	for i, offset in ipairs({x, y, z}) do
		asm:movsd(R.xmm8, at(R.r8, offset))
		asm:mulsd(R.xmm8, R.xmm7)
		asm:movsd(R.xmm9, p[i])
		asm:subsd(R.xmm9, R.xmm8)
		asm:movsd(R.r9 + 32 + offset, R.xmm9)
	end

	asm:pop(R.rbx)
	asm:ret()
	asm:Label("no_face")
	asm:mov(R.rax, R.rdi)
	asm:call("point_triangle")
	asm:movsd(R.r9:MemoryAddress(), R.xmm0)
	store3(asm, R.r9, 32, p)

	for i = 0, 2 do
		asm:movsd(R.xmm15, R.rdi + i * 8)
		asm:movsd(R.r9 + 8 + i * 8, R.xmm15)
	end

	asm:lea(R.rax, R.rdi + 24)
	asm:call("point_triangle")
	store_candidate(asm, "skip_end_point", R.rdi + 24, p)

	for i, edge in ipairs{{R.rsi, R.rdx}, {R.rdx, R.rcx}, {R.rcx, R.rsi}} do
		asm:mov(R.r10, edge[1])
		asm:mov(R.r11, edge[2])
		asm:call("segment_segment")
		store_candidate(asm, "skip_edge_" .. i, p, {R.xmm4, R.xmm5, R.xmm6})
	end

	asm:pop(R.rbx)
	asm:ret()
	point_triangle(asm)
	point_segment(asm)
	segment_segment(asm)
	return asm:Build(
		"void (*)(const double *, const void *, const void *, const void *, const void *, double, double *)"
	)
end

local kernel = build()
local segment = ffi.new("double[6]")
local work = ffi.new("double[?]", WORK_SIZE)
return function(ax, ay, az, bx, by, bz, v0, v1, v2, face_normal, epsilon)
	segment[0], segment[1], segment[2], segment[3], segment[4], segment[5] = ax, ay, az, bx, by, bz
	kernel(segment, v0, v1, v2, face_normal, epsilon or 0.00001, work)
	return work[0], work[1], work[2], work[3], work[4], work[5], work[6]
end
