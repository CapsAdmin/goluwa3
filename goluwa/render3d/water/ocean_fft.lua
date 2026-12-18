local Texture = import("goluwa/render/texture.lua")
local water = import("goluwa/render3d/water/water.lua")
local ocean_fft = {}
local N = water.FFT_SIZE
local HALF_TEXEL = 0.5 / N
ocean_fft.textures = {}

local function create_texture(format, name, data)
	local texture = Texture.New{
		width = N,
		height = N,
		format = format,
		buffer = data,
		image = {usage = {"storage", "sampled", "transfer_src", "transfer_dst"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "repeat",
			wrap_t = "repeat",
		},
	}
	texture:SetDebugName("ocean fft " .. name)
	return texture
end

function ocean_fft.Update()
	local t = ocean_fft.textures
	local waves = water.GetOceanWaves()

	for i = 1, #water.FFT_CASCADES do
		local cascade = t[i]

		if not cascade then
			cascade = {}
			t[i] = cascade
			cascade.temp0 = create_texture("r32g32b32a32_sfloat", "temp0 " .. i)
			cascade.temp1 = create_texture("r32g32b32a32_sfloat", "temp1 " .. i)
			cascade.displacement = create_texture("r16g16b16a16_sfloat", "displacement " .. i)
			cascade.derivatives = create_texture("r16g16b16a16_sfloat", "derivatives " .. i)
		end

		if not cascade.h0 then
			cascade.h0 = create_texture("r32g32b32a32_sfloat", "h0 " .. i, waves.cascades[i].h0)
			cascade.omega = create_texture("r32_sfloat", "omega " .. i, waves.cascades[i].omega_index)
			cascade.back_h0 = create_texture("r32g32b32a32_sfloat", "h0 back " .. i)
			cascade.back_omega = create_texture("r32_sfloat", "omega back " .. i)
			cascade.version = water.spectrum_version
		elseif cascade.uploading then
			if cascade.back_h0:IsUploadDone() and cascade.back_omega:IsUploadDone() then
				cascade.h0, cascade.back_h0 = cascade.back_h0, cascade.h0
				cascade.omega, cascade.back_omega = cascade.back_omega, cascade.omega
				cascade.version = cascade.uploading
				cascade.uploading = nil
			end
		elseif cascade.version ~= water.spectrum_version then
			cascade.back_h0:UploadAsync(waves.cascades[i].h0)
			cascade.back_omega:UploadAsync(waves.cascades[i].omega_index)
			cascade.uploading = water.spectrum_version
		end
	end

	return t
end

-- the unit ripple textures (water.RIPPLE_CASCADES), made once: per cascade its first octave's height, its second's,
-- then the first's slope (out[1]), the second's slope and the first's second derivatives xx, zz (out[2]), the first's
-- xz and the second's xx, zz, xz (out[3])
ocean_fft.ripple_textures = {}

function ocean_fft.UpdateRipples()
	local t = ocean_fft.ripple_textures

	if t[1] then return t end

	local waves = water.GetRippleWaves()

	for i, spectrum in ipairs(waves.cascades) do
		local name = "ripple " .. i
		t[i] = {
			h0 = create_texture("r32g32b32a32_sfloat", name .. " h0", spectrum.h0),
			omega = create_texture("r32_sfloat", name .. " omega", spectrum.omega_index),
			temp = {
				create_texture("r32g32b32a32_sfloat", name .. " temp0"),
				create_texture("r32g32b32a32_sfloat", name .. " temp1"),
				create_texture("r32g32b32a32_sfloat", name .. " temp2"),
			},
			out = {
				create_texture("r16g16b16a16_sfloat", name .. " heights"),
				create_texture("r16g16b16a16_sfloat", name .. " slopes"),
				create_texture("r16g16b16a16_sfloat", name .. " curvature"),
			},
		}
	end

	return t
end

-- whether the ripple textures have been drawn, so that passes that run without water find none
function ocean_fft.HaveRipples()
	return ocean_fft.ripples_drawn == true
end

function ocean_fft.GetGLSL(block, count)
	local lines = {}

	local function add(...)
		lines[#lines + 1] = string.format(...)
	end

	local function uv(i)
		return string.format("p / %.6f + %.8f", water.FFT_CASCADES[i].size, HALF_TEXEL)
	end

	add("float2 fft_displacement(float2 p) {")
	add("\tfloat2 d = float2(0.0);")

	for i = 1, count do
		add(
			"\td += TEXTURE(%s.fft_tex[%d]).SampleLevel(%s, 0.0).xz;",
			block,
			(i - 1) * 2,
			uv(i)
		)
	end

	add("\treturn d;")
	add("}")
	add("")
	add("float2 fft_undisplace(float2 world_xz, float choppiness) {")
	add("\tfloat2 p = world_xz;")
	add("\tfor (int i = 0; i < 4; i++) p = world_xz - choppiness * fft_displacement(p);")
	add("\treturn p;")
	add("}")
	add("")
	add(
		"void fft_surface(float2 p, float choppiness, out float height, out float3 normal, out float jacobian) {"
	)
	add("\theight = 0.0;")
	add("\tfloat2 slope = float2(0.0);")
	add("\tfloat3 folds = float3(0.0);")

	for i = 1, count do
		add("\t{")
		add(
			"\t\tfloat4 a = TEXTURE(%s.fft_tex[%d]).SampleLevel(%s, 0.0);",
			block,
			(i - 1) * 2,
			uv(i)
		)
		add(
			"\t\tfloat4 b = TEXTURE(%s.fft_tex[%d]).SampleLevel(%s, 0.0);",
			block,
			(i - 1) * 2 + 1,
			uv(i)
		)
		add("\t\theight += a.y;")
		add("\t\tslope += b.xy;")
		add("\t\tfolds += float3(b.zw, a.w);")
		add("\t}")
	end

	add("\tfolds *= choppiness;")
	add("\tfloat3 tangent_x = float3(1.0 + folds.x, slope.x, folds.z);")
	add("\tfloat3 tangent_z = float3(folds.z, slope.y, 1.0 + folds.y);")
	add("\tnormal = normalize(cross(tangent_z, tangent_x));")
	add("\tjacobian = (1.0 + folds.x) * (1.0 + folds.y) - folds.z * folds.z;")
	add("}")
	return table.concat(lines, "\n")
end

return ocean_fft
