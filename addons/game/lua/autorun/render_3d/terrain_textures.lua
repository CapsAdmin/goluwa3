local assets = import("goluwa/assets.lua")
local layer_texture = import("goluwa/terrain/layer_texture.lua")
local LAYERS = {}
LAYERS.grass = {
	Depth = 0.04,
	Height = [=[
		float grass_tufts(float2 uv) {
			float2 w = tile_warp(uv + float2(0.13, 0.41), 5.0, 0.05);
			float3 c = tile_cells(w, 16.0);
			float present = smoothstep(0.25, 0.6, tile_hash(c.yz + 3.0));
			float size = lerp(0.5, 0.95, tile_hash(c.yz + 9.0));
			float tuft = 1.0 - smoothstep(0.1, size, c.x);
			return tuft * tuft * present;
		}

		float grass_blades(float2 uv) {
			float a = tile_fbm(uv, float2(24.0, 96.0), 3, 0.5);
			float b = tile_fbm(uv + 0.37, float2(96.0, 24.0), 3, 0.5);
			float c = tile_fbm(float2(uv.x + uv.y, uv.y - uv.x) * 0.5 + 0.61, float2(24.0, 96.0), 3, 0.5);
			float mixer = tile_fbm(uv + 0.71, 4.0, 2, 0.5);
			float mixer2 = tile_fbm(uv + 2.31, 5.0, 2, 0.5);
			return lerp(lerp(a, b, smoothstep(0.35, 0.65, mixer)), c, smoothstep(0.4, 0.7, mixer2));
		}

		float layer_height(float2 uv) {
			float tufts = grass_tufts(uv);
			float blades = grass_blades(uv);
			float fine = tile_fbm(uv + 2.7, 200.0, 2, 0.5);
			float ground = tile_fbm(uv, 4.0, 3, 0.5);
			return tufts * 0.35 + blades * 0.4 + fine * 0.1 + ground * 0.15;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float tufts = grass_tufts(uv);
		float blades = grass_blades(uv);
		float fine = tile_fbm(uv + 2.7, 200.0, 2, 0.5);
		float patches = tile_fbm(uv + 0.7, 3.0, 4, 0.5);
		float dry = smoothstep(0.55, 0.78, tile_fbm(uv + 2.3, 4.0, 4, 0.55));
		float thin = smoothstep(0.55, 0.75, tile_fbm(uv * 2.0 + 5.9, 7.0, 3, 0.5));
		float3 green = float3(0.095, 0.14, 0.05);
		float3 lush = float3(0.075, 0.135, 0.04);
		float3 straw = float3(0.24, 0.21, 0.11);
		float3 soil = float3(0.10, 0.08, 0.05);
		float3 col = lerp(green, lush, smoothstep(0.35, 0.65, patches));
		col = lerp(col, straw, dry * 0.55);
		col *= lerp(0.7, 1.1, blades);
		col *= lerp(0.9, 1.1, fine);
		col *= lerp(0.75, 1.1, h);
		col = lerp(col, soil, thin * (1.0 - tufts) * 0.6);
		col = lerp(col, soil * 0.6, (1.0 - smoothstep(0.08, 0.3, h)) * 0.5);
		float roughness = 0.93 - tufts * 0.06;
		return float4(col, roughness);
	]=],
}
LAYERS.dirt = {
	Depth = 0.07,
	Height = [=[
		float3 dirt_stones(float2 uv) {
			float2 w = tile_warp(uv + 0.5, 6.0, 0.03);
			float3 c = tile_cells(w, 28.0);
			float present = step(0.88, tile_hash(c.yz + 3.0));
			float size = lerp(0.1, 0.28, tile_hash(c.yz + 7.0));
			float shape = 1.0 - smoothstep(size * 0.5, size, c.x);
			return float3(sqrt(clamp(shape, 0.0, 1.0)) * present, c.yz);
		}

		float layer_height(float2 uv) {
			float base = tile_fbm(uv, 12.0, 4, 0.5);
			float lumps = tile_fbm(uv + 1.3, 28.0, 3, 0.55);
			float stones = dirt_stones(uv).x;
			float grit = tile_fbm(uv + 5.1, 120.0, 3, 0.5);
			float h = base * 0.3 + lumps * 0.3 + grit * 0.3;
			h = max(h, 0.4 + stones * 0.2);
			return h + 0.05;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float3 stones = dirt_stones(uv);
		float wet = tile_fbm(uv + 1.9, 10.0, 4, 0.5);
		float lumps = tile_fbm(uv + 1.3, 28.0, 3, 0.55);
		float grit = tile_fbm(uv + 5.1, 120.0, 3, 0.5);
		float3 soil = float3(0.26, 0.19, 0.12);
		float3 dark = float3(0.18, 0.135, 0.09);
		float3 stone = lerp(float3(0.25, 0.22, 0.19), float3(0.17, 0.15, 0.13), tile_hash(stones.yz + 11.0));
		float3 col = lerp(dark, soil, smoothstep(0.3, 0.8, wet));
		col *= lerp(0.85, 1.1, grit);
		col *= lerp(0.9, 1.08, lumps);
		col = lerp(col, stone, stones.x * 0.7);
		col *= lerp(0.75, 1.08, h);
		float roughness = 0.94 - stones.x * 0.25;
		return float4(col, roughness);
	]=],
}
LAYERS.rock = {
	Depth = 0.06,
	Height = [=[
		float2 rock_warp(float2 uv) {
			return tile_warp(uv + 0.1, 3.0, 0.07);
		}

		float rock_cracks(float2 uv) {
			float2 w = rock_warp(uv);
			float2 big = tile_cells2(w, 4.0);
			float2 small = tile_cells2(tile_warp(uv + 0.6, 5.0, 0.04), 10.0);
			float crack_big = 1.0 - smoothstep(0.0, 0.03, big.y - big.x);
			float crack_small = 1.0 - smoothstep(0.0, 0.02, small.y - small.x);
			float mask_big = smoothstep(0.45, 0.7, tile_fbm(uv + 7.7, 5.0, 3, 0.5));
			float mask_small = smoothstep(0.55, 0.75, tile_fbm(uv + 2.2, 4.0, 3, 0.5));
			return max(crack_big * mask_big, crack_small * mask_small * 0.5);
		}

		float rock_blocks(float2 uv) {
			float3 big = tile_cells(rock_warp(uv), 4.0);
			float3 small = tile_cells(tile_warp(uv + 0.6, 5.0, 0.04), 10.0);
			return tile_hash(big.yz + 5.0) * 0.7 + tile_hash(small.yz + 5.0) * 0.3;
		}

		float rock_strata(float2 uv) {
			float warp = tile_gfbm(uv + 0.9, 3.0, 3, 0.5) * 0.09;
			float band = sin((uv.y + warp + uv.x * 0.2) * 6.2831853 * 8.0);
			return smoothstep(-0.7, 0.7, band);
		}

		float layer_height(float2 uv) {
			float cracks = rock_cracks(uv);
			float blocks = rock_blocks(uv);
			float strata = rock_strata(uv);
			float chips = tile_ridged(uv + 3.7, 14.0, 4, 0.5);
			float lumps = tile_gfbm(uv + 5.5, 2.0, 3, 0.5) * 0.5 + 0.5;
			float bumps = tile_fbm(uv + 6.3, 30.0, 3, 0.5);
			float grain = tile_fbm(uv + 8.1, 160.0, 2, 0.5);
			float h = 0.1 + lumps * 0.3 + blocks * 0.15 + strata * 0.04 + chips * 0.15 + bumps * 0.18 + grain * 0.06;
			return h - cracks * 0.15;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float cracks = rock_cracks(uv);
		float blocks = rock_blocks(uv);
		float strata = rock_strata(uv);
		float grain = tile_fbm(uv + 8.1, 160.0, 2, 0.5);
		float weather = tile_fbm(uv + 4.4, 5.0, 4, 0.5);
		float stain = smoothstep(0.55, 0.8, tile_fbm(uv * 3.0 + 1.1, 6.0, 4, 0.5));
		float lichen = smoothstep(0.7, 0.82, tile_fbm(uv * 2.0 + 6.4, 13.0, 4, 0.5));
		float speck = step(0.93, tile_noise(uv * 400.0, 400.0));
		float3 grey = float3(0.21, 0.205, 0.20);
		float3 warm = float3(0.26, 0.225, 0.18);
		float3 dark = float3(0.13, 0.125, 0.12);
		float3 col = lerp(grey, warm, smoothstep(0.3, 0.7, weather));
		col = lerp(col, dark, strata * 0.3);
		col = lerp(col, dark * 0.8, stain * 0.5);
		col *= 0.9 + blocks * 0.2;
		col *= lerp(0.9, 1.1, grain);
		col = lerp(col, float3(0.34, 0.36, 0.2), lichen * 0.4);
		col = lerp(col, float3(0.32), speck * 0.5);
		col *= lerp(0.7, 1.08, h);
		col *= 1.0 - cracks * 0.3;
		float roughness = 0.84 - h * 0.1 + lichen * 0.1;
		return float4(col, roughness);
	]=],
}
LAYERS.snow = {
	Depth = 0.045,
	Height = [=[
		float snow_ripples(float2 uv) {
			float warp = tile_gfbm(uv + 0.4, 2.0, 3, 0.5) * 0.14;
			float r = sin((uv.x + warp + uv.y * 0.2) * 6.2831853 * 11.0);
			float mask = smoothstep(0.3, 0.6, tile_fbm(uv + 3.3, 3.0, 3, 0.5));
			return (r * 0.5 + 0.5) * mask;
		}

		float layer_height(float2 uv) {
			float drifts = tile_gfbm(uv, 3.0, 4, 0.5) * 0.5 + 0.5;
			float ripples = snow_ripples(uv);
			float crust = tile_fbm(uv + 8.2, 48.0, 3, 0.5);
			float lumps = 1.0 - smoothstep(0.0, 0.5, tile_cells(tile_warp(uv + 0.8, 4.0, 0.03), 22.0).x);
			float lump_mask = smoothstep(0.5, 0.7, tile_fbm(uv + 1.4, 4.0, 3, 0.5));
			return drifts * 0.6 + ripples * 0.12 + crust * 0.15 + lumps * lump_mask * 0.13;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float crust = tile_fbm(uv + 8.2, 48.0, 3, 0.5);
		float sparkle = step(0.988, tile_hash(floor(uv * 512.0)));
		float3 shadowed = float3(0.76, 0.81, 0.90);
		float3 lit = float3(0.90, 0.92, 0.95);
		float3 col = lerp(shadowed, lit, smoothstep(0.2, 0.8, h));
		col *= lerp(0.96, 1.02, crust);
		col += sparkle * 0.06;
		float roughness = 0.6 + (1.0 - h) * 0.2;
		return float4(col, roughness);
	]=],
}
LAYERS.sand = {
	Size = 1024,
	Depth = 0.025,
	Height = [=[
		float sand_ripples(float2 uv) {
			// Two-scale warp breaks the sine periodicity
			float warp = tile_gfbm(uv + 0.2, 3.0, 3, 0.5) * 0.22
			           + tile_gfbm(uv + 1.9, 11.0, 2, 0.5) * 0.08;
			// Primary ripples: fewer cycles, irregular phase
			float r = sin((uv.y + warp + uv.x * 0.12) * 6.2831853 * 18.0);
			r = r * 0.5 + 0.5;
			r = r * r * (3.0 - 2.0 * r);
			// Faint cross-ripples break the striped look
			float warp2 = tile_gfbm(uv + 3.1, 4.0, 2, 0.5) * 0.14;
			float r2 = sin((uv.x + warp2 + uv.y * 0.07) * 6.2831853 * 7.0);
			r2 = (r2 * 0.5 + 0.5) * 0.28;
			// Patchy mask so ripples come and go naturally
			float mask = smoothstep(0.2, 0.65, tile_fbm(uv + 2.1, 2.5, 4, 0.5));
			return (r + r2) * mask;
		}

		float3 sand_pebbles(float2 uv) {
			float3 c = tile_cells(tile_warp(uv + 0.3, 8.0, 0.02), 40.0);
			float present = step(0.93, tile_hash(c.yz + 5.0));
			float shape = 1.0 - smoothstep(0.08, 0.2, c.x);
			return float3(shape * present, c.yz);
		}

		float layer_height(float2 uv) {
			float dunes = tile_fbm(uv, 4.0, 3, 0.5);
			float grains = tile_fbm(uv + 4.4, 256.0, 2, 0.5);
			return dunes * 0.35 + sand_ripples(uv) * 0.35 + grains * 0.12 + sand_pebbles(uv).x * 0.15;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float3 pebbles = sand_pebbles(uv);
		float tone  = tile_fbm(uv + 7.7,  5.0, 4, 0.5);
		float broad = tile_fbm(uv + 3.3, 22.0, 3, 0.5); // large-scale wet/dry patches
		float grains = tile_fbm(uv + 4.4, 256.0, 2, 0.5);
		float specks = step(0.975, tile_hash(floor(uv * 700.0)));
		float3 pale = float3(0.63, 0.56, 0.42);
		float3 warm = float3(0.50, 0.40, 0.28);
		float3 wet  = float3(0.40, 0.33, 0.23);
		float3 col = lerp(warm, pale, smoothstep(0.3, 0.75, tone));
		col = lerp(col, wet, smoothstep(0.6, 0.88, broad) * 0.30);
		col *= lerp(0.90, 1.06, grains);
		col *= lerp(0.93, 1.04, h);
		col = lerp(col, float3(0.20, 0.19, 0.18), specks * 0.45);
		float3 pebble = lerp(float3(0.70, 0.66, 0.60), float3(0.28, 0.26, 0.24), tile_hash(pebbles.yz + 3.0));
		col = lerp(col, pebble, pebbles.x * 0.75);
		return float4(col, 0.91 - pebbles.x * 0.18);
	]=],
}
LAYERS.boulders = {
	Size = 1024,
	Depth = 0.3,
	Height = [=[
		float3 boulder_cell(float2 uv) {
			float2 w = tile_warp(uv + 0.21, 4.0, 0.035);
			float3 c = tile_cells(w, 7.0);
			float radius = lerp(0.42, 0.78, tile_hash(c.yz + 1.7));
			float peak = lerp(0.55, 1.0, tile_hash(c.yz + 8.3));
			float t = clamp(c.x / radius, 0.0, 1.0);
			return float3(sqrt(1.0 - t * t) * peak, c.yz);
		}

		float layer_height(float2 uv) {
			float3 b = boulder_cell(uv);
			float chips = tile_fbm(uv + 3.7, 48.0, 3, 0.55);
			float grit = tile_fbm(uv + 1.1, 200.0, 2, 0.5);
			return b.x * 0.82 + chips * 0.12 * b.x + grit * 0.04;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float3 b = boulder_cell(uv);
		float tone = tile_hash(b.yz + 4.4);
		float lichen = smoothstep(0.6, 0.78, tile_fbm(uv + 4.4, 14.0, 4, 0.5)) * b.x;
		float3 col = lerp(float3(0.2, 0.195, 0.19), float3(0.36, 0.3, 0.23), tone);
		col = lerp(col, float3(0.3, 0.36, 0.2), lichen * 0.5);
		col *= lerp(0.45, 1.15, smoothstep(0.0, 0.7, h));
		col *= lerp(0.9, 1.1, tile_fbm(uv + 2.0, 120.0, 2, 0.5));
		return float4(col, 0.78 - h * 0.1);
	]=],
}
LAYERS.gravel = {
	Size = 1024,
	Depth = 0.12,
	Height = [=[
		float3 gravel_cell(float2 uv) {
			float2 w = tile_warp(uv + 0.37, 9.0, 0.02);
			float3 c = tile_cells(w, 46.0);
			float radius = lerp(0.35, 0.62, tile_hash(c.yz + 2.9));
			float peak = lerp(0.5, 1.0, tile_hash(c.yz + 6.1));
			float t = clamp(c.x / radius, 0.0, 1.0);
			return float3(sqrt(1.0 - t * t) * peak, c.yz);
		}

		float layer_height(float2 uv) {
			float3 g = gravel_cell(uv);
			float sand = tile_fbm(uv, 12.0, 3, 0.5);
			float grit = tile_fbm(uv + 5.5, 220.0, 2, 0.5);
			return g.x * 0.85 + sand * 0.07 + grit * 0.05;
		}
	]=],
	Albedo = [=[
		float h = layer_height(uv);
		float3 g = gravel_cell(uv);
		float a = tile_hash(g.yz + 3.3);
		float b = tile_hash(g.yz + 9.9);
		float3 stone = lerp(float3(0.34, 0.31, 0.27), float3(0.09, 0.085, 0.08), a);
		stone = lerp(stone, float3(0.3, 0.19, 0.12), smoothstep(0.75, 0.95, b) * 0.7);
		float3 sand = lerp(float3(0.16, 0.13, 0.09), float3(0.24, 0.2, 0.14), tile_fbm(uv + 7.7, 6.0, 3, 0.5));
		float3 col = lerp(sand, stone, smoothstep(0.08, 0.35, g.x));
		col *= lerp(0.55, 1.1, smoothstep(0.0, 0.6, h));
		return float4(col, 0.86);
	]=],
}
local terrain_component = import("goluwa/entities/components/terrain.lua")
local LAYER_SETTINGS = {
	grass = {scale = 3, surface = "grass"},
	dirt = {scale = 3, surface = "dirt"},
	rock = {scale = 8, surface = "rock"},
	snow = {scale = 6, surface = "snow"},
	sand = {scale = 3, surface = "sand"},
	boulders = {scale = 7, surface = "boulder", height_scale = 0.1, height_blend = 1},
	gravel = {scale = 2.5, surface = "gravel", height_scale = 0.025, height_blend = 1},
}
local terrain_textures = {}

for name, config in pairs(LAYERS) do
	local albedo_path = "textures/terrain/" .. name .. "_albedo.lua"
	local normal_path = "textures/terrain/" .. name .. "_normal.lua"

	assets.RegisterVirtualTexture(albedo_path, function()
		return layer_texture.BakeAlbedo(config)
	end)

	assets.RegisterVirtualTexture(normal_path, function()
		return layer_texture.BakeNormal(config)
	end)

	local height_path = "textures/terrain/" .. name .. "_height.lua"

	assets.RegisterVirtualTexture(height_path, function()
		return layer_texture.BakeHeight(config)
	end)

	terrain_textures[name] = {albedo = albedo_path, normal = normal_path, height = height_path}
	local settings = LAYER_SETTINGS[name]
	terrain_component.RegisterLayer(
		name,
		table.merge(
			{
				albedo = albedo_path,
				normal = normal_path,
				height = settings.height_scale and height_path or nil,
			},
			settings
		)
	)
end

return terrain_textures
