# Wind

One wind field for everything that moves in the air: `goluwa/render3d/sky/wind_field.lua`. The weather sets only the mean wind (`weather.SetWind`); the field adds gust fronts that travel with it and swirls it carries along, so it varies in space and time.

- GLSL `wind_at(p, mean, time)` and Lua `wind_field.Sample(x, y, z, time, mean)` are the same function (the same integer hash and value noise), so CPU and GPU consumers agree. `time` is `atmosphere.GetWindTime()`. `wind_at_coarse` keeps only the largest swirls, for vertex animation where the full one costs too much.
- Swirls are the curl of a noise stream function, so they neither spread out nor bunch up, carried along by the mean wind and slowly turning over. `TURBULENCE` is the rms swirl speed over the mean speed and `GUST` the share the gust fronts add; `GRADIENT_RMS` and `VALUE_RMS` are measured from the noise so those hold (remeasure them if the noise changes).
- Consumers: rain and snow (each drop at its position), cloth (each particle), vegetation bending (`wind_at_coarse` at the plant's origin, the gust along the mean and the turn across it), fluid volumes (at the volume's centre), the wind audio (at the listener, its gusts are the local speed over the mean). Clouds, the rain map's lean and water waves still take the mean.
- `wind_debug tracers|arrows|both` shows it: tracers are streaks carried by `wind_at` on the GPU, arrows a grid of `wind_field.Sample` on the CPU, both coloured by speed against the mean (blue slower, white the mean, red faster). Tracers following the arrows means the two agree.
- It has no obstacles: no calm behind a wall and no channelling between buildings.
