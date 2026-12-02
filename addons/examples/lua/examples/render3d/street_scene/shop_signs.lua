local fonts = import("goluwa/render2d/fonts.lua")
import("lua/props/props.lua")
local signs = import("lua/props/signs.lua")
local layers = import("lua/led_screen/layers.lua")
local shop_signs = {}
local WEIGHT = {
	heavy = 0.03,
	body = 0.03,
	narrow = 0.02,
	wide = 0.01,
	condensed = 0.008,
	serif = 0.012,
	display = 0,
	retro = 0,
	script = 0.006,
}
local FONTS = {
	heavy = {"Be Vietnam Pro", 800},
	body = {"Be Vietnam Pro", 500},
	display = {"Anton", 400},
	condensed = {"Oswald", 700},
	serif = {"Playfair Display", 700},
	script = {"Dancing Script", 700},
	retro = {"Lobster", 400},
	wide = {"Montserrat", 800},
	narrow = {"Roboto Condensed", 700},
}
shop_signs.STREET = "Lý Thái Tổ"
shop_signs.CITY = "P. Đông Ngàn, TP. Bắc Ninh"

function shop_signs.LoadFonts(callback)
	local paths, left = {}, 0

	for _ in pairs(FONTS) do
		left = left + 1
	end

	-- the Google Fonts request fails now and then (ssl eof); an error thrown here would stop every other download in flight
	local function load(key, font, tries)
		fonts.DownloadGoogleFont{name = font[1], weight = font[2], subset = "latin,vietnamese"}:Then(function(path)
			paths[key] = path
			left = left - 1

			if left == 0 then callback(paths) end
		end):Catch(function(err)
			if tries < 5 then return load(key, font, tries + 1) end

			error(
				(
					"loading sign font %s %d or building with it: %s"
				):format(font[1], font[2], tostring(err))
			)
		end)
	end

	for key, font in pairs(FONTS) do
		load(key, font, 1)
	end
end

local WHITE = {0.97, 0.97, 0.95}
local BLACK = {0.06, 0.06, 0.07}
local RED = {0.82, 0.07, 0.07}
local YELLOW = {0.99, 0.82, 0.12}
local BLUE = {0.06, 0.25, 0.62}
local GOLD = {0.86, 0.66, 0.28}
shop_signs.BUSINESSES = {
	{
		name = "PHỞ BÒ NAM ĐỊNH",
		tagline = "Gia truyền từ năm 1985",
		services = "Phở tái - Phở chín - Phở gà - Bún bò",
		style = "flat",
		bg = RED,
		fg = YELLOW,
		accent = WHITE,
		font = "heavy",
		kind = "food",
		old = true,
	},
	{
		name = "CƠM TẤM SÀI GÒN",
		tagline = "Cơm văn phòng - Nhận đặt suất",
		services = "Sườn nướng - Bì - Chả trứng - Canh chua",
		style = "flat",
		bg = {0.95, 0.5, 0.08},
		fg = WHITE,
		accent = {0.35, 0.1, 0.02},
		font = "condensed",
		kind = "food",
		emblem = "CT",
	},
	{
		name = "BÚN CHẢ HÀ NỘI",
		tagline = "Bún chả - Nem cua bể",
		services = "Mở cửa 10h - 21h",
		style = "flat",
		bg = {0.1, 0.45, 0.2},
		fg = WHITE,
		accent = YELLOW,
		font = "display",
		kind = "food",
	},
	{
		name = "BÁNH MÌ CÔ BA",
		tagline = "Bánh mì Sài Gòn chính hiệu",
		services = "Pate - Xíu mại - Trứng ốp - Thịt nướng",
		style = "lightbox",
		bg = YELLOW,
		fg = {0.7, 0.12, 0.05},
		accent = {0.2, 0.1, 0.05},
		font = "retro",
		kind = "stall",
		glow = 0.3,
	},
	{
		name = "TẠP HÓA THU HẰNG",
		tagline = "Bánh kẹo - Nước giải khát - Đồ dùng gia đình",
		services = "Bia - Rượu - Thuốc lá - Gas",
		style = "flat",
		bg = BLUE,
		fg = WHITE,
		accent = YELLOW,
		font = "heavy",
		kind = "grocery",
		old = true,
	},
	{
		name = "SỬA XE MÁY TUẤN",
		tagline = "Vá săm - Thay dầu - Rửa xe",
		services = "Chuyên xe số - Xe ga - Xe điện",
		style = "flat",
		bg = WHITE,
		fg = {0.1, 0.2, 0.55},
		accent = RED,
		font = "narrow",
		kind = "repair",
		old = true,
	},
	{
		name = "NHÀ THUỐC AN TÂM",
		tagline = "Dược sĩ tư vấn miễn phí",
		services = "Thuốc tân dược - Thực phẩm chức năng - Dụng cụ y tế",
		style = "pharmacy",
		bg = {0.05, 0.55, 0.3},
		fg = WHITE,
		accent = WHITE,
		font = "wide",
		kind = "clinic",
		blade = true,
	},
	{
		name = "Mộc Café",
		tagline = "CÀ PHÊ RANG XAY",
		style = "raised",
		bg = {0.16, 0.11, 0.08},
		fg = GOLD,
		accent = {0.8, 0.7, 0.55},
		font = "serif",
		kind = "cafe",
		metallic = 1,
	},
	{
		name = "THE NOOK COFFEE",
		tagline = "SPECIALTY COFFEE & TEA",
		style = "channel",
		fg = {1, 0.93, 0.8},
		side = {0.12, 0.12, 0.12},
		font = "wide",
		kind = "cafe",
		glow = 1.2,
		blade = true,
	},
	{
		name = "TIỆM VÀNG KIM THÀNH",
		tagline = "Mua bán vàng bạc - Đá quý - Trang sức",
		services = "Vàng 9999 - Vàng tây - Bạc ta",
		style = "raised",
		bg = {0.6, 0.03, 0.04},
		fg = {0.95, 0.75, 0.3},
		accent = {1, 0.85, 0.45},
		font = "serif",
		kind = "gold",
		metallic = 1,
	},
	{
		name = "Salon Tóc Minh",
		tagline = "CẮT - UỐN - NHUỘM - GỘI ĐẦU DƯỠNG SINH",
		style = "split",
		bg = WHITE,
		fg = {0.85, 0.2, 0.45},
		accent = {0.15, 0.15, 0.18},
		font = "script",
		kind = "salon",
		mark = "M",
	},
	{
		name = "MAY ĐO HẰNG NGA",
		tagline = "Áo dài - Comple - Váy cưới - Sửa quần áo",
		services = "Nhận may theo yêu cầu",
		style = "flat",
		bg = {0.45, 0.15, 0.5},
		fg = WHITE,
		accent = {1, 0.75, 0.9},
		font = "serif",
		kind = "salon",
	},
	{
		name = "ĐIỆN THOẠI HẢI NAM",
		tagline = "Mua bán - Sửa chữa - Phụ kiện",
		services = "Thay màn hình - Ép kính - Dán cường lực",
		style = "checker",
		bg = RED,
		fg = WHITE,
		accent = YELLOW,
		font = "heavy",
		kind = "phone",
		led = {
			rows = 16,
			text = "TRẢ GÓP 0%  •  THU CŨ ĐỔI MỚI  •  ÉP KÍNH LẤY NGAY  •  ĐT: {phone}",
			color = "rainbow",
			border = "traffic",
		},
	},
	{
		name = "VĂN PHÒNG PHẨM HOA MAI",
		tagline = "Photocopy - In ấn - Ép plastic - Đóng sách",
		services = "Sách vở - Dụng cụ học tập",
		style = "flat",
		bg = {0.95, 0.95, 0.92},
		fg = {0.1, 0.35, 0.7},
		accent = {0.9, 0.3, 0.05},
		font = "narrow",
		kind = "shop",
		emblem = "HM",
	},
	{
		name = "ĐIỆN LẠNH PHÚC AN",
		tagline = "Sửa chữa - Lắp đặt - Bảo dưỡng",
		services = "Điều hòa - Tủ lạnh - Máy giặt - Bình nóng lạnh",
		style = "flat",
		bg = {0.08, 0.4, 0.75},
		fg = WHITE,
		accent = {0.6, 0.9, 1},
		font = "condensed",
		kind = "repair",
	},
	{
		name = "NHA KHOA SMILE",
		tagline = "Răng sứ - Niềng răng - Implant - Tẩy trắng",
		style = "raised",
		bg = {0.96, 0.97, 0.97},
		fg = {0.05, 0.55, 0.6},
		accent = {0.3, 0.35, 0.4},
		font = "wide",
		kind = "clinic",
		glow = 0.8,
	},
	{
		name = "BIA HƠI HÀ NỘI",
		tagline = "Lẩu - Nướng - Hải sản tươi sống",
		services = "Nhận đặt bàn - Liên hoan",
		style = "flat",
		bg = YELLOW,
		fg = RED,
		accent = {0.15, 0.1, 0.05},
		font = "display",
		kind = "beer",
		old = true,
		led = {
			stand = true,
			columns = 64,
			rows = 32,
			mode = "rgb7",
			lines = {"BIA HƠI", "15K/CỐC"},
			border = "candy",
		},
	},
	{
		name = "Linh Nail & Spa",
		tagline = "NAIL - MI - GỘI ĐẦU - CHĂM SÓC DA",
		style = "raised",
		bg = {0.08, 0.08, 0.09},
		fg = {0.92, 0.68, 0.6},
		accent = {0.92, 0.68, 0.6},
		font = "script",
		kind = "salon",
		metallic = 1,
		blade = true,
	},
	{
		name = "GẠO NGỌC ANH",
		tagline = "Gạo ngon các loại - Giao hàng tận nhà",
		services = "Tám thơm - ST25 - Nếp cái hoa vàng",
		style = "flat",
		bg = {0.98, 0.93, 0.75},
		fg = {0.4, 0.22, 0.08},
		accent = {0.25, 0.5, 0.15},
		font = "heavy",
		kind = "grocery",
		emblem = "NA",
	},
	{
		name = "VẬT LIỆU XÂY DỰNG HÙNG CƯỜNG",
		tagline = "Sắt thép - Xi măng - Gạch ốp lát - Thiết bị vệ sinh",
		services = "Giao hàng tận công trình",
		style = "flat",
		bg = {0.75, 0.08, 0.06},
		fg = WHITE,
		accent = YELLOW,
		font = "condensed",
		kind = "repair",
		old = true,
	},
	{
		name = "Sunrise English",
		tagline = "TIẾNG ANH TRẺ EM - GIAO TIẾP - IELTS",
		style = "split",
		bg = WHITE,
		fg = {0.08, 0.25, 0.55},
		accent = {0.98, 0.5, 0.1},
		font = "wide",
		kind = "school",
		mark = "S",
	},
	{
		name = "Hoa Tươi Bình Minh",
		tagline = "HOA CƯỚI - LẴNG KHAI TRƯƠNG - HOA SINH NHẬT",
		style = "lightbox",
		bg = {1, 0.85, 0.9},
		fg = {0.75, 0.1, 0.35},
		accent = {0.2, 0.45, 0.2},
		font = "script",
		kind = "flowers",
		glow = 0.25,
	},
	{
		name = "TRÀ SỮA MAMA",
		tagline = "Trà sữa - Trà trái cây - Đồ ăn vặt",
		services = "Free ship bán kính 3km",
		style = "lightbox",
		bg = {0.55, 0.85, 0.75},
		fg = {0.35, 0.15, 0.08},
		accent = WHITE,
		font = "retro",
		kind = "cafe",
		glow = 0.3,
	},
	{
		name = "KHÓA 24H",
		tagline = "Đánh chìa khóa - Sửa khóa - Mở khóa",
		services = "Khóa xe máy - Khóa két - Khóa cửa",
		style = "flat",
		bg = YELLOW,
		fg = BLACK,
		accent = RED,
		font = "display",
		kind = "repair",
		old = true,
		led = {
			rows = 16,
			mode = "mono",
			text = "ĐÁNH CHÌA KHÓA - MỞ KHÓA 24/24  •  {phone}",
		},
	},
	{
		name = "CHÈ BÀ TƯ",
		tagline = "Chè thập cẩm - Sữa chua mít - Tào phớ",
		services = "Quán ngon từ năm 1992",
		style = "flat",
		bg = {0.15, 0.5, 0.55},
		fg = {1, 0.95, 0.8},
		accent = {1, 0.75, 0.35},
		font = "retro",
		kind = "food",
		old = true,
	},
	{
		name = "KÍNH MẮT QUANG MINH",
		tagline = "Đo mắt miễn phí - Kính cận - Kính râm",
		style = "raised",
		bg = {0.07, 0.12, 0.25},
		fg = {0.85, 0.87, 0.9},
		accent = {0.85, 0.87, 0.9},
		font = "condensed",
		kind = "shop",
		metallic = 1,
	},
	{
		name = "ĐIỆN MÁY HƯNG THỊNH",
		tagline = "Tivi - Tủ lạnh - Quạt - Nồi cơm điện",
		services = "Trả góp 0% - Bảo hành tận nhà",
		style = "flat",
		bg = {0.05, 0.3, 0.65},
		fg = YELLOW,
		accent = WHITE,
		font = "heavy",
		kind = "phone",
		emblem = "HT",
	},
	{
		name = "GIẶT LÀ SẠCH",
		tagline = "Giặt khô - Giặt hấp - Là hơi",
		services = "Nhận đồ trước 9h - Trả trong ngày",
		style = "split",
		bg = {0.92, 0.96, 1},
		fg = {0.1, 0.4, 0.75},
		accent = {0.3, 0.7, 0.9},
		font = "heavy",
		kind = "shop",
		mark = "S",
	},
	{
		name = "KARAOKE ÁNH SAO",
		tagline = "PHÒNG VIP - ÂM THANH CHUẨN",
		style = "channel",
		fg = {1, 0.2, 0.75},
		side = {0.2, 0.05, 0.15},
		font = "display",
		kind = "none",
		glow = 2,
		led = {
			rows = 32,
			text = "KARAOKE ÁNH SAO  •  PHÒNG VIP  •  GIẢM 20% TRƯỚC 18H",
			color = {1, 1, 1},
			outline = {0.3, 0, 0.25},
			border = "rainbow",
			background = "Ripples",
		},
	},
	{
		name = "Bánh Kem Hạnh Phúc",
		tagline = "BÁNH SINH NHẬT - BÁNH CƯỚI - BÁNH MÌ NGỌT",
		style = "raised",
		bg = {1, 0.93, 0.85},
		fg = {0.75, 0.3, 0.35},
		accent = {0.5, 0.3, 0.2},
		font = "script",
		kind = "flowers",
	},
	{
		name = "ĐÔNG Y PHÚC THỌ",
		tagline = "Bốc thuốc nam - Châm cứu - Xoa bóp bấm huyệt",
		services = "Lương y Nguyễn Văn Thọ",
		style = "flat",
		bg = {0.55, 0.12, 0.08},
		fg = {0.98, 0.85, 0.45},
		accent = {0.98, 0.85, 0.45},
		font = "serif",
		kind = "clinic",
		old = true,
	},
}

local function phone(rng)
	return (
		"%s %03d %03d"
	):format(
		rng:Choose{"0912", "0983", "0904", "0868", "0397", "0975", "0359", "0886"},
		rng:Int(0, 999),
		rng:Int(0, 999)
	)
end

shop_signs.Phone = phone

function shop_signs.LedLayers(led, F, info)
	local list = {}

	if led.background then
		list[#list + 1] = layers[led.background]{brightness = 0.35}
	end

	if led.lines then
		for i, line in ipairs(led.lines) do
			list[#list + 1] = layers.Text{
				text = line,
				size = 13,
				direction = "static",
				y = (i - 0.5) * 32 / #led.lines,
				color = i == 1 and {1, 1, 0} or {0, 1, 1},
				font_path = F.condensed,
			}
		end
	else
		list[#list + 1] = layers.Text{
			text = led.text:gsub("{phone}", info.phone),
			size = led.rows - 4,
			speed = 24,
			color = led.color or {1, 1, 1},
			outline = led.outline,
			font_path = F.heavy,
		}
	end

	if led.border then
		list[#list + 1] = layers.Border{
			pattern = led.border,
			mode = led.mode == "mono" and "blink" or "clockwise",
			speed = 24,
		}
	end

	return list
end

function shop_signs.Address(number)
	return ("Số %d %s, %s"):format(number, shop_signs.STREET, shop_signs.CITY)
end

local function text(str, size, x, y, color, font, extra)
	local layer = {text = str, size = size, x = x, y = y, color = color, font = font}

	for key, value in pairs(extra or {}) do
		layer[key] = value
	end

	return layer
end

local function bold(layer, amount)
	if amount == 0 then return layer end

	layer.outline = {width = layer.size * (amount or 0.035), color = layer.color}
	return layer
end

local function footer(layers, b, F, w, h, info, color)
	local y = -h / 2 + 0.08
	layers[#layers + 1] = text(
		"ĐC: " .. info.address,
		0.05,
		-w / 2 + 0.12,
		y,
		color,
		F.body,
		{align = "left", fit = w * 0.55}
	)
	layers[#layers + 1] = text(
		"ĐT: " .. info.phone,
		0.055,
		w / 2 - 0.12,
		y,
		color,
		F.heavy,
		{align = "right", fit = w * 0.35}
	)
end

local STYLES = {}

function STYLES.flat(b, F, w, h, info)
	local layers = {}
	local name_x, name_fit = 0, w - 0.35

	if b.emblem then
		local ex = -w / 2 + 0.45
		layers[#layers + 1] = {shape = "circle", radius = 0.3, x = ex, y = 0.02, color = b.accent}
		layers[#layers + 1] = {shape = "ring", radius = 0.26, width = 0.02, x = ex, y = 0.02, color = b.bg}
		layers[#layers + 1] = bold(text(b.emblem, 0.17, ex, 0.02, b.bg, F.heavy), 0.05)
		name_x, name_fit = 0.38, w - 1.25
	end

	layers[#layers + 1] = text(b.tagline, 0.075, name_x, h / 2 - 0.15, b.accent, F.body, {fit = name_fit})
	layers[#layers + 1] = bold(
		text(b.name, 0.27, name_x, 0.06, b.fg, F[b.font], {fit = name_fit}),
		WEIGHT[b.font]
	)

	if b.services then
		layers[#layers + 1] = text(b.services, 0.075, name_x, -0.24, b.fg, F.body, {fit = name_fit})
	end

	footer(layers, b, F, w, h, info, b.accent)
	return {
		size = {w, h},
		thickness = 0.04,
		color = b.bg,
		roughness = 0.55,
		border = {margin = 0.015, width = 0.018, color = b.accent},
		layers = layers,
	}
end

function STYLES.lightbox(b, F, w, h, info)
	local config = STYLES.flat(b, F, w, h, info)
	config.thickness = 0.18
	config.glow = b.glow
	config.roughness = 0.3
	config.border = nil

	for _, layer in ipairs(config.layers) do
		layer.emissive = b.glow
	end

	return config
end

function STYLES.checker(b, F, w, h, info)
	local config = STYLES.flat(b, F, w, h, info)
	config.border = nil
	local off, on = signs.Checker(
		w,
		h,
		0.012,
		2,
		0.032,
		{color = WHITE, emissive = 2.5, roughness = 0.2},
		{color = {b.bg[1] * 0.7, b.bg[2] * 0.7, b.bg[3] * 0.7}}
	)
	table.insert(config.layers, 1, on)
	table.insert(config.layers, 1, off)

	for _, layer in ipairs(config.layers) do
		if layer.text and layer.size >= 0.2 then
			layer.mode, layer.depth, layer.side = "extrude",
			0.04,
			{layer.color[1] * 0.7, layer.color[2] * 0.7, layer.color[3] * 0.7}
		end
	end

	return config
end

function STYLES.raised(b, F, w, h, info)
	local name = bold(
		text(b.name, 0.32, 0, 0.08, b.fg, F[b.font], {fit = w - 0.6}),
		WEIGHT[b.font] * 0.6
	)
	name.mode, name.depth, name.metallic, name.roughness = "extrude", 0.035, b.metallic or 0, 0.3
	name.side = b.metallic and b.fg or {b.fg[1] * 0.6, b.fg[2] * 0.6, b.fg[3] * 0.6}
	name.emissive = b.glow
	local tagline = text(b.tagline, 0.085, 0, -0.27, b.accent, F.body, {fit = w - 0.8, spacing = 0.08})
	tagline.mode, tagline.depth, tagline.metallic, tagline.side = "extrude", 0.012, b.metallic or 0, b.accent
	local layers = {
		{
			shape = "rect",
			w = w - 0.3,
			h = 0.006,
			y = -0.17,
			color = b.accent,
			metallic = b.metallic,
		},
		name,
		tagline,
		text(info.phone, 0.05, w / 2 - 0.15, -h / 2 + 0.08, b.accent, F.body, {align = "right"}),
	}
	return {
		size = {w, h},
		thickness = 0.06,
		color = b.bg,
		roughness = 0.35,
		border = {
			margin = 0,
			width = 0.03,
			color = {b.bg[1] * 0.6, b.bg[2] * 0.6, b.bg[3] * 0.6},
			metallic = b.metallic,
		},
		layers = layers,
	}
end

function STYLES.channel(b, F, w, h)
	local name = bold(text(b.name, 0.4, 0, 0.1, b.fg, F[b.font], {fit = w - 0.3}), WEIGHT[b.font] * 0.6)
	name.mode, name.depth, name.side, name.emissive = "extrude", 0.07, b.side, b.glow
	local tagline = text(b.tagline, 0.1, 0, -0.32, b.fg, F.body, {fit = w - 1, spacing = 0.1})
	tagline.mode, tagline.depth, tagline.side, tagline.emissive = "extrude", 0.03, b.side, b.glow * 0.6
	return {shape = "none", size = {w, h}, layers = {name, tagline}}
end

function STYLES.split(b, F, w, h, info)
	local block = h * 0.9
	local bx = -w / 2 + block / 2 + 0.06
	local right = bx + block / 2 + 0.15
	local span = w / 2 - right - 0.12
	local layers = {
		{shape = "rect", w = block, h = block, radius = 0.08, x = bx, color = b.accent},
		bold(text(b.mark, 0.45, bx, 0.02, WHITE, F.wide), 0.03),
		bold(
			text(b.name, 0.3, right, 0.12, b.fg, F[b.font], {align = "left", fit = span}),
			WEIGHT[b.font] * 0.6
		),
		{
			shape = "rect",
			w = span,
			h = 0.008,
			x = right + span / 2,
			y = -0.1,
			color = b.accent,
		},
		text(b.tagline, 0.065, right, -0.2, b.fg, F.body, {align = "left", fit = span}),
		text(
			info.phone .. "   |   " .. info.address,
			0.045,
			right,
			-h / 2 + 0.1,
			{0.4, 0.4, 0.42},
			F.body,
			{align = "left", fit = span}
		),
	}
	layers[3].mode, layers[3].depth, layers[3].side = "extrude", 0.025, b.fg
	return {
		size = {w, h},
		thickness = 0.05,
		color = b.bg,
		roughness = 0.25,
		material = {SpecularMultiplier = 1.2},
		layers = layers,
	}
end

function STYLES.pharmacy(b, F, w, h, info)
	local cross_x = -w / 2 + 0.5
	local arm = 0.42
	local layers = {
		{shape = "rect", w = arm, h = arm / 3, x = cross_x, color = WHITE, emissive = 2},
		{shape = "rect", w = arm / 3, h = arm, x = cross_x, color = WHITE, emissive = 2},
		bold(
			text(b.name, 0.27, 0.35, 0.1, b.fg, F[b.font], {fit = w - 1.3, emissive = 0.8}),
			WEIGHT[b.font]
		),
		text(b.tagline, 0.07, 0.35, -0.16, b.accent, F.body, {fit = w - 1.3, emissive = 0.8}),
		text(b.services, 0.055, 0.35, -0.28, b.accent, F.body, {fit = w - 1.3, emissive = 0.8}),
	}
	footer(layers, b, F, w, h, info, b.accent)
	return {
		size = {w, h},
		thickness = 0.14,
		color = b.bg,
		roughness = 0.3,
		glow = 0.15,
		layers = layers,
	}
end

function shop_signs.Design(b, F, w, h, info)
	local config = STYLES[b.style](b, F, w, h, info)
	config.density = 420
	config.age = info.age
	config.fade = b.old and 0.35 + info.age * 0.35 or info.age * 0.15
	return config
end

function shop_signs.Blade(b, F, info)
	local w, h = 0.5, 1.7
	local config = {
		size = {w, h},
		thickness = 0.12,
		color = b.style == "channel" and BLACK or b.bg,
		roughness = 0.3,
		glow = 0.3,
		density = 420,
		age = info.age,
		layers = {
			bold(
				text(
					b.name,
					0.22,
					0,
					0,
					b.fg,
					F[b.font],
					{angle = 90, fit = h - 0.25, emissive = math.min(b.glow or 1, 1.5)}
				),
				WEIGHT[b.font]
			),
		},
	}
	return config
end

function shop_signs.Stand(b, F, info)
	local w, h = 0.6, 1.3
	local layers = {
		{shape = "rect", x = 0, y = h / 2 - 0.2, w = w, h = 0.4, color = b.accent},
		bold(
			text(b.name, 0.085, 0, h / 2 - 0.2, b.bg, F[b.font], {fit = w - 0.08}),
			WEIGHT[b.font]
		),
	}
	local items = {}

	for item in ((b.services or "") .. " - " .. (b.tagline or "")):gmatch("[^%-]+") do
		item = item:match("^%s*(.-)%s*$")

		if item ~= "" and #items < 6 then items[#items + 1] = item end
	end

	for i, item in ipairs(items) do
		layers[#layers + 1] = text(
			"• " .. item,
			0.05,
			-w / 2 + 0.05,
			h / 2 - 0.5 - (i - 1) * 0.1,
			b.fg,
			F.body,
			{align = "left", fit = w - 0.1}
		)
	end

	layers[#layers + 1] = {shape = "rect", x = 0, y = -h / 2 + 0.09, w = w, h = 0.18, color = b.fg}
	layers[#layers + 1] = bold(text(info.phone, 0.065, 0, -h / 2 + 0.09, b.bg, F.heavy, {fit = w - 0.08}), 0.03)
	return {
		size = {w, h},
		color = b.bg,
		roughness = 0.45,
		density = 420,
		age = info.age,
		fade = b.old and 0.3 + info.age * 0.3 or info.age * 0.15,
		layers = layers,
	}
end

function shop_signs.HouseNumber(number, F)
	return {
		size = {0.3, 0.2},
		radius = 0.02,
		thickness = 0.002,
		color = BLUE,
		border = {margin = 0.008, width = 0.006, color = WHITE, height = 0.001},
		layers = {
			bold(text(tostring(number), 0.075, 0, 0.022, WHITE, F.heavy), 0.04),
			text(shop_signs.STREET:upper(), 0.022, 0, -0.062, WHITE, F.body, {fit = 0.24}),
		},
	}
end

function shop_signs.ForRent(kind, info, F)
	local title = kind == "rent" and "CHO THUÊ NHÀ" or "BÁN NHÀ CHÍNH CHỦ"
	return {
		size = {0.9, 0.5},
		thickness = 0.003,
		color = WHITE,
		roughness = 0.6,
		age = info.age,
		fade = info.age * 0.3,
		layers = {
			bold(text(title, 0.1, 0, 0.1, RED, F.heavy, {fit = 0.8})),
			text(
				kind == "rent" and
					"Mặt bằng kinh doanh - 4 tầng" or
					"Sổ đỏ chính chủ - Miễn trung gian",
				0.04,
				0,
				-0.04,
				BLUE,
				F.body,
				{fit = 0.8}
			),
			bold(text("LH: " .. info.phone, 0.06, 0, -0.15, BLACK, F.heavy, {fit = 0.8})),
		},
	}
end

local function circle_sign(layers, color, ring)
	return {
		shape = "circle",
		size = {0.6, 0.6},
		color = color,
		roughness = 0.35,
		border = ring and {margin = 0, width = 0.07, color = RED} or nil,
		layers = layers,
	}
end

function shop_signs.StreetSigns(F)
	local white = {0.97, 0.97, 0.97}
	return {
		street_name = {
			size = {0.95, 0.3},
			radius = 0.02,
			color = BLUE,
			border = {margin = 0.012, width = 0.01, color = white, indent = 0.0015},
			layers = {
				bold(
					text(
						"ĐƯỜNG " .. shop_signs.STREET:upper(),
						0.085,
						0,
						0.03,
						white,
						F.heavy,
						{fit = 0.85}
					)
				),
				text(shop_signs.CITY:upper(), 0.032, 0, -0.085, white, F.body, {fit = 0.8}),
			},
		},
		speed = circle_sign({bold(text("40", 0.22, 0, 0, BLACK, F.heavy), 0.04)}, white, true),
		no_parking = circle_sign({{shape = "rect", w = 0.5, h = 0.06, angle = 45, color = RED}}, BLUE, true),
		no_stopping = circle_sign(
			{
				{shape = "rect", w = 0.5, h = 0.06, angle = 45, color = RED},
				{shape = "rect", w = 0.5, h = 0.06, angle = -45, color = RED},
			},
			BLUE,
			true
		),
		curve = {
			shape = "triangle",
			size = {0.7, 0.7 * math.sqrt(3) / 2},
			color = YELLOW,
			border = {margin = 0, width = 0.05, color = RED},
			layers = {
				{
					shape = "line",
					points = {-0.06, -0.15, -0.06, -0.02, -0.04, 0.03, 0.0, 0.06, 0.06, 0.07},
					width = 0.045,
					color = BLACK,
				},
				{shape = "polygon", points = {0.05, 0.12, 0.13, 0.07, 0.05, 0.02}, color = BLACK},
			},
		},
		crossing = {
			size = {0.6, 0.6},
			radius = 0.03,
			color = BLUE,
			border = {margin = 0.01, width = 0.012, color = white, indent = 0.0015},
			layers = {
				{shape = "polygon", points = {0, 0.24, 0.24, -0.18, -0.24, -0.18}, color = white},
				{shape = "circle", radius = 0.028, x = 0.01, y = 0.08, color = BLACK},
				{shape = "line", points = {0.0, 0.04, -0.02, -0.05}, width = 0.03, color = BLACK},
				{
					shape = "line",
					points = {-0.02, -0.05, -0.07, -0.13},
					width = 0.025,
					color = BLACK,
				},
				{
					shape = "line",
					points = {-0.02, -0.05, 0.05, -0.13},
					width = 0.025,
					color = BLACK,
				},
				{
					shape = "line",
					points = {-0.05, 0.0, 0.0, 0.03, 0.05, -0.01},
					width = 0.02,
					color = BLACK,
				},
			},
		},
		bus = {
			size = {0.6, 0.75},
			radius = 0.02,
			color = BLUE,
			border = {margin = 0.01, width = 0.012, color = white, indent = 0.0015},
			layers = {
				{shape = "rect", w = 0.38, h = 0.22, radius = 0.03, y = 0.14, color = white},
				{shape = "rect", w = 0.3, h = 0.08, y = 0.17, color = BLUE},
				{shape = "circle", radius = 0.035, x = -0.11, y = 0.03, color = white},
				{shape = "circle", radius = 0.035, x = 0.11, y = 0.03, color = white},
				bold(text("XE BUÝT", 0.07, 0, -0.1, white, F.heavy)),
				text("Tuyến 01 - 10 - 86", 0.04, 0, -0.22, white, F.body),
			},
		},
		hours = {
			size = {0.5, 0.2},
			color = white,
			border = {margin = 0.006, width = 0.006, color = BLACK},
			layers = {bold(text("6h - 22h", 0.07, 0, 0, BLACK, F.heavy))},
		},
	}
end

return shop_signs
