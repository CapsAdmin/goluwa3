-- what a projected strip of film does to the picture
local filters = import("goluwa/render3d/post/filters.lua")
local system = import("goluwa/system.lua")
filters.Register{
	Name = "film_damage",
	Label = "Film damage",
	Category = "Film",
	Help = "an old print: it wobbles in the gate, flickers, and carries dust, hairs and scratches",
	Extended = true,
	Params = {
		{
			key = "weave",
			default = 0.4,
			min = 0,
			max = 1,
			help = "how far the picture wobbles",
		},
		{
			key = "flicker",
			default = 0.4,
			min = 0,
			max = 1,
			help = "how unevenly the frames are lit",
		},
		{
			key = "dust",
			default = 0.4,
			min = 0,
			max = 1,
			help = "specks and hairs, new ones each frame",
		},
		{
			key = "scratches",
			default = 0.4,
			min = 0,
			max = 1,
			help = "lines running along the strip",
		},
	},
	Passes = {
		{
			Name = "print",
			Shader = [[
				float film_random(float a, float b) {
					return filter_hash(float3(a, b, 7.0));
				}

				float3 filter_pixel(float2 uv) {
					// the strip runs at 24 frames a second
					float frame = floor(filter_data.time * 24.0);
					float scale = filter_data.output_size.y / 1080.0;
					float2 pixel = uv * filter_data.output_size / scale;
					float2 weave = float2(film_random(frame, 1.0), film_random(frame, 2.0)) - 0.5;
					weave += float2(sin(filter_data.time * 2.3), sin(filter_data.time * 3.7)) * 0.3;
					float3 color = read_input(uv + weave * params.weave * 8.0 * scale / filter_data.output_size);
					float lit = film_random(frame, 3.0) - 0.5 + 0.6 * (filter_noise(float2(filter_data.time * 7.0, 0.5)) - 0.5);
					color *= 1.0 + lit * params.flicker * 0.35;

					// dust: a speck in a few of the cells, dark on the print or light where it was on the negative
					float2 cell = floor(pixel / 120.0);
					float seed = filter_hash(float3(cell, frame));

					if (seed < params.dust * 0.08) {
						float2 center = (cell + 0.2 + 0.6 * float2(filter_hash(float3(cell, frame + 0.3)), filter_hash(float3(cell, frame + 0.6)))) * 120.0;
						float radius = 2.0 + 9.0 * pow(filter_hash(float3(cell, frame + 0.9)), 3.0);
						float2 offset = pixel - center;
						float shape = length(offset) + (filter_noise(offset * 0.35 + cell * 13.0) - 0.5) * radius * 1.6;
						float speck = 1.0 - smoothstep(radius * 0.6, radius, shape);
						float tone = filter_hash(float3(cell, frame + 1.2)) < 0.75 ? 0.03 : 0.95;
						color = lerp(color, float3(tone), speck * 0.9);
					}

					// now and then a hair lies across a frame
					if (film_random(frame, 4.0) < params.dust * 0.25) {
						float2 size = filter_data.output_size / scale;
						float2 offset = pixel - float2(film_random(frame, 5.0), film_random(frame, 6.0)) * size;
						float angle = film_random(frame, 8.0) * 6.2831853;
						float along = dot(offset, float2(cos(angle), sin(angle)));
						float across = dot(offset, float2(-sin(angle), cos(angle)));
						float bend = sin(along * 0.045 + frame) * 14.0 + (filter_noise(float2(along * 0.08, frame)) - 0.5) * 9.0;
						float hair = (1.0 - smoothstep(0.6, 1.8, abs(across - bend))) * (1.0 - smoothstep(50.0, 80.0, abs(along)));
						color = lerp(color, float3(0.04), hair * 0.85);
					}

					// scratches stay for a while, drifting a little from frame to frame
					for (int i = 0; i < 4; i++) {
						float life = floor(filter_data.time * 0.8 + float(i) * 0.27);

						if (film_random(life, 10.0 + float(i)) >= params.scratches * 0.8) continue;

						float x = film_random(life, 20.0 + float(i)) * filter_data.output_size.x / scale + (film_random(frame, 30.0 + float(i)) - 0.5) * 3.0;
						float line = 1.0 - smoothstep(0.4, 1.4, abs(pixel.x - x));
						float broken = smoothstep(0.25, 0.6, filter_noise(float2(pixel.y * 0.012 + frame * 3.1, float(i))));
						color = lerp(color, float3(i == 3 ? 0.05 : 0.9), line * broken * 0.6);
					}

					return color;
				}
			]],
		},
	},
}
filters.Register{
	Name = "frame_hold",
	Label = "Frame hold",
	Category = "Film",
	Help = "the picture changes only so many times a second, the steps before this one hold with it",
	Extended = true,
	Params = {{key = "fps", default = 16, min = 1, max = 60, help = "pictures a second"}},
	Block = {{"advance", "int"}},
	Write = function(block, params, state)
		-- decided once a frame, the block can be written more than that
		local frame = system.GetFrameNumber()

		if state.frame ~= frame then
			local tick = math.floor(system.GetElapsedTime() * params.fps)
			state.advance = tick ~= state.tick
			state.tick, state.frame = tick, frame
		end

		block.advance = state.advance and 1 or 0
	end,
	Passes = {
		{
			Name = "hold",
			History = true,
			Shader = [[
				float3 filter_pixel(float2 uv) {
					if (filter_data.has_history == 0 || filter_data.advance != 0) return read_input(uv);

					return read_history(uv);
				}
			]],
		},
	},
}
