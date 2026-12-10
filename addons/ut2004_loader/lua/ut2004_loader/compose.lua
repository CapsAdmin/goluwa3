local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local crypto = import("goluwa/crypto.lua")
local ut_texture = import("lua/ut2004_loader/texture.lua")
-- UE2 material expressions drawn into the albedo, roughness and emissive textures a material samples.
-- A node is {texture = {pkg, export}}, {scale = node, u, v}, {constant = {r, g, b, a}} or
-- {combine = op, alpha = op, a = node, b = node, mask = node, invert, modulate} (Combiner.uc)
local compose = {}
compose.ROUGHNESS = 0.8
compose.LAMP_GLOW_START = 0.35
compose.LAMP_GLOW_FULL = 0.7
compose.GLOSSY_ROUGHNESS = 0.25
compose.MAX_SIZE = 2048
local MAX_SLOTS = 8
local ShadeTextures = ffi.typeof("struct { int32_t index[$]; }", MAX_SLOTS)
local DECLARATIONS = string.format(
	"struct ShadeTextures { int index[%d]; }; [vk::push_constant] ConstantBuffer<ShadeTextures> shade_textures;\n",
	MAX_SLOTS
)
local SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "repeat",
	wrap_t = "repeat",
	anisotropy = 16,
}
local COMBINE_RGB = {
	[0] = "%A.rgb",
	"%B.rgb",
	"%A.rgb * %B.rgb * %modulate",
	"%A.rgb + %B.rgb",
	"%A.rgb - %B.rgb",
	"lerp(%B.rgb, %A.rgb, %m)",
	"%A.rgb + %B.rgb * %m",
	"%M.rgb",
}
local COMBINE_ALPHA = {[0] = "%m", "%A.a * %B.a", "%A.a + %B.a", "%A.a", "%B.a"}

function compose.FirstTexture(node)
	if not node then return nil end

	if node.texture then return node.texture end

	if node.scale then return compose.FirstTexture(node.scale) end

	if node.combine then
		return compose.FirstTexture(node.a) or compose.FirstTexture(node.b)
	end
end

local function is_plain(node)
	return node ~= nil and node.texture ~= nil
end

local Generator = {}
Generator.__index = Generator

local function new_generator()
	return setmetatable(
		{lines = {}, textures = {}, slots = {}, count = 0, width = 1, height = 1},
		Generator
	)
end

function Generator:Var(expression)
	self.count = self.count + 1
	local name = "v" .. self.count
	self.lines[#self.lines + 1] = string.format("\tfloat4 %s = %s;\n", name, expression)
	return name
end

function Generator:Slot(texture)
	local key = texture.export

	if self.slots[key] == nil then
		assert(
			#self.textures < MAX_SLOTS,
			"more than " .. MAX_SLOTS .. " textures in one ut2004 material"
		)
		local loaded = ut_texture.Load(texture.pkg, texture.export, true)
		self.textures[#self.textures + 1] = loaded
		self.slots[key] = #self.textures - 1
		self.width = math.max(self.width, loaded:GetWidth())
		self.height = math.max(self.height, loaded:GetHeight())
	end

	return self.slots[key]
end

function Generator:Expr(node, uv)
	if not node then return self:Var("float4(1.0)") end

	if node.texture then
		return self:Var(
			string.format(
				"sample_texture(TEXTURE(shade_textures.index[%d]), %s)",
				self:Slot(node.texture),
				uv
			)
		)
	elseif node.scale then
		return self:Expr(node.scale, string.format("(%s) * float2(%.6f, %.6f)", uv, node.u, node.v))
	elseif node.constant then
		local c = node.constant
		return self:Var(string.format("float4(%.6f, %.6f, %.6f, %.6f)", c[1], c[2], c[3], c[4]))
	end

	local a = self:Expr(node.a, uv)
	local b = self:Expr(node.b, uv)
	local mask = node.mask and self:Expr(node.mask, uv) or a
	local m = node.invert and "(1.0 - " .. mask .. ".a)" or mask .. ".a"

	local function fill(template)
		return (
			template:gsub(
				"%%(%a+)",
				{A = a, B = b, M = mask, m = m, modulate = string.format("%.1f", node.modulate)}
			)
		)
	end

	return self:Var(
		string.format(
			"clamp(float4(%s, %s), 0.0, 1.0)",
			fill(COMBINE_RGB[node.combine] or COMBINE_RGB[0]),
			fill(COMBINE_ALPHA[node.alpha] or COMBINE_ALPHA[0])
		)
	)
end

function Generator:Draw(name, result, srgb)
	local body = table.concat(self.lines) .. "\treturn " .. result .. ";\n"
	local width = math.min(self.width, compose.MAX_SIZE)
	local height = math.min(self.height, compose.MAX_SIZE)
	local texture = Texture.New{
		width = width,
		height = height,
		format = srgb and "r8g8b8a8_srgb" or "r8g8b8a8_unorm",
		mip_map_levels = "auto",
		image = {
			usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
		},
		sampler = SAMPLER,
		cache_key = string.format("ut2004_compose:%s:%s:%s", name, crypto.CRC32(body), width .. "x" .. height),
	}

	if texture.ut2004_composed then return texture end

	local constants = ShadeTextures()
	local textures = self.textures
	texture:Shade(
		body,
		{
			name = "ut2004_compose",
			textures = textures,
			custom_declarations = DECLARATIONS,
			push_constants = {
				size = ffi.sizeof(ShadeTextures),
				get_data = function(pipeline)
					for i, source in ipairs(textures) do
						constants.index[i - 1] = pipeline:GetTextureIndex(source)
					end

					return constants
				end,
			},
		}
	)
	texture.ut2004_composed = true
	return texture
end

-- the textures for desc: the plain texture itself when nothing has to be combined, else a composed one
function compose.Outputs(desc, uses_alpha)
	local out = {}
	local node = desc.node

	if node then
		local same_alpha = not uses_alpha or
			not desc.opacity or
			is_plain(node) and
			is_plain(desc.opacity) and
			desc.opacity.texture.export == node.texture.export

		if is_plain(node) and same_alpha and not desc.emissive_mask then
			out.albedo = ut_texture.Load(node.texture.pkg, node.texture.export, true)
		else
			local gen = new_generator()
			local color = gen:Expr(node, "uv")
			local alpha = "1.0"

			if uses_alpha then
				alpha = desc.opacity and gen:Expr(desc.opacity, "uv") .. ".a" or color .. ".a"
			end

			local rgb = color .. ".rgb"

			if desc.emissive_mask then
				rgb = rgb .. " * (1.0 - " .. gen:Expr(desc.emissive_mask, "uv") .. ".a)"
			end

			out.albedo = gen:Draw(desc.name .. ":albedo", string.format("float4(%s, %s)", rgb, alpha), true)
		end
	end

	if desc.specular_mask then
		local gen = new_generator()
		local mask = gen:Expr(desc.specular_mask, "uv")
		out.roughness = gen:Draw(
			desc.name .. ":roughness",
			string.format(
				"float4(lerp(%.3f, %.3f, %s.a), 0.0, 0.0, 1.0)",
				compose.ROUGHNESS,
				compose.GLOSSY_ROUGHNESS,
				mask
			),
			false
		)
	end

	if desc.lamp then
		local gen = new_generator()
		local rgb = gen:Expr(desc.node, "uv") .. ".rgb"
		out.emissive = gen:Draw(
			desc.name .. ":lamp",
			string.format(
				"float4(%s * smoothstep(%.3f, %.3f, dot(%s, float3(0.2126, 0.7152, 0.0722))), 1.0)",
				rgb,
				compose.LAMP_GLOW_START,
				compose.LAMP_GLOW_FULL,
				rgb
			),
			true
		)
	elseif desc.emissive then
		if is_plain(desc.emissive) and not desc.emissive_mask then
			out.emissive = ut_texture.Load(desc.emissive.texture.pkg, desc.emissive.texture.export, true)
		else
			local gen = new_generator()
			local rgb = gen:Expr(desc.emissive, "uv") .. ".rgb"

			if desc.emissive_mask then
				rgb = rgb .. " * " .. gen:Expr(desc.emissive_mask, "uv") .. ".a"
			end

			out.emissive = gen:Draw(desc.name .. ":emissive", "float4(" .. rgb .. ", 1.0)", true)
		end
	end

	return out
end

return compose
