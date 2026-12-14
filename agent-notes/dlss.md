# DLSS

NVIDIA DLSS super resolution and ray reconstruction through NGX, bound with ffi (`goluwa/bindings/ngx.lua`), driven by `goluwa/render3d/aa/dlss.lua` and the passes in `goluwa/render3d/aa/dlss_pass.lua`. `r_aa` defaults to `taa`; `auto` picks `dlss_rr` when ray reconstruction is available, then `dlss`, otherwise `taa` (`render3d.GetAntiAliasingMode()`). Neither `r_aa` nor `r_upscale_height` is stored, so a session starts from the defaults. Nothing loads in bundles without the `dlss` pass or on non NVIDIA gpus. Test: `test/tests/render3d/dlss.lua`.

## Setup

- The driver ships the NGX core (`libnvidia-ngx.so.1`). The feature libraries (`libnvidia-ngx-dlss.so.*`, `libnvidia-ngx-dlssd.so.*`) come from the DLSS SDK (github.com/NVIDIA/DLSS, `lib/Linux_x86_64/rel`). Its license allows shipping them inside an app but not under an open source license, so they are not in the repository: `dlss.lua` pins a release tag and sha256 per file and downloads them into `r_dlss_library_directory` (default `storage/bin/ngx`, not stored, so a stale value cannot stick) on first use, unless `r_dlss_download` is off. To update, bump the tag and hashes. Streamline is not needed.
- The driver's own `libnvidia-ngx-builtin-dlssd.so` fails NGX's signature check on NixOS (the store copy is patched), so the SDK copy is needed there.
- The device needs `VK_NVX_binary_import`, `VK_NVX_image_view_handle`, `VK_KHR_push_descriptor` and `VK_KHR_buffer_device_address`; `vulkan_instance.lua` requests them when available. Without them NGX loads but reports `FeatureInitResult` `PlatformError`.
- `r_dlss_logging` writes NGX's logs to `storage/logs/ngx`, the first place to look when a feature does not initialize.

## NGX on Linux

- The feature library directory is only found through `NVSDK_NGX_FeatureCommonInfo` passed to `NVSDK_NGX_VULKAN_Init_ProjectID_Ext`; a config file or the app directory is not searched (notably on NixOS).
- A valid app id is required: use a GUID-like project id with the custom engine type, not `Init_Ext2` with app id 0.
- Of the discovery functions the driver core implements only `GetFeatureRequirements` and the deprecated `RequiredExtensions`; availability is read from the capability parameters (`SuperSampling.Available`, `SuperSamplingDenoising.Available`).
- `NVSDK_NGX_Parameter` is a vtable; setters and getters are slot calls (see the binding).
- The driver core's `NVSDK_NGX_VULKAN_Shutdown1` takes a second out pointer the SDK header does not show; without it, it segfaults. Features are released and NGX shut down on `RenderShutdown`, before the device is destroyed (destroying the device with NGX alive also crashes).
- Models are chosen with the render preset hints on creation: `r_dlss_preset` (SR, default `k`, the DLSS 4 transformer) and `r_dlss_rr_preset` (RR, default `e`, the latest transformer). Changing them recreates the feature.
- DLSS 5 ("neural rendering", NGX feature 18, `dlssnr`) has no public SDK and no Linux library; the Linux NGX core looks for `libnvidia-ngx-dlssnr.so` but nothing ships it.

## The passes

- `r_aa dlss` replaces taa: jittered color, gbuffer depth (reversed) and velocity in, an output sized image out. With `r_upscale_height` below the window height it also upscales; the NGX quality mode is picked from the upscale ratio (DLAA at 1, up to ultra performance above 2), since a mode rejects ratios outside its range.
- Guides beside the colour: `GBuffer.Emissive` (gbuffer emission, pre-exposed), the colour before and after transparency (`dlss_layers` copies the scene colour before particles, translucency and the forward overlay draw into it in place).
- `r_aa dlss_rr` is ray reconstruction: it also takes diffuse albedo, specular albedo, normal with roughness, specular motion and the diffuse and specular hit distances (`dlss_guides`, at the render size, as `DLSSD.DiffuseHitDistance` / `DLSSD.SpecularHitDistance`; `RayTracingHitDistance` is a noise estimate, not a distance) and denoises the color itself.
- Conventions: the jitter is taa's in pixels, the velocity (current minus previous in uv) is scaled by minus the render size. The gbuffer writes no velocity where nothing was drawn, so `dlss_motion` reprojects the sky as a direction through the camera (as taa does); with the sky at zero motion a camera turn smeared the sun's glow and left blocks along the horizon; the color is pre-exposed with `Pre.Exposure` 1 and auto exposure.
- The output gets the same rcas sharpening as taa (`dlss_sharpen`, `r_sharpen`): DLSS no longer sharpens itself, and without it the output looked soft next to sharpened taa (about three quarters of taa's fine detail on a face at native, all but a few percent with it).
- A feature is created with the command buffer of the frame that first needs it and recreated (after a device wait) when the render or output size changes.

## Raw samples for ray reconstruction

`render3d.IsDenoisingBypassed()` (true with `dlss_rr`) switches the engine's own denoisers off so the network sees noisy but unbiased light: the screen GI (`radiance`) skips temporal reuse, accumulation and filtering, ray shadows are traced per light in the lighting pass instead of the filtered `ray_shadow_*` passes, caustics drop their temporal history, and the path tracer writes the current frame's samples (`pt_raw`). Probe GI is not bypassed since its probes are already smooth.

- The screen GI runs at the render size with every pixel tracing (`radiance.GetScale`, `GetRayShare`), which also takes the reflection accumulation path (only used below full resolution) out. A gi pixel standing for a block, or a pixel borrowing a neighbour's ray, hands the network noise correlated over several pixels, which it keeps as blotches.
- With `r_upscale_height` -1 the scene renders at the gi's height cap (`radiance.GetHeightCap`) and DLSS upscales: native gi at 4K costs several GiB more. Pay for quality with `radiance_height`, not by reducing the gi resolution below the render size.
- Spatial reuse is off: against the path traced reference it gave the same mean with two to three times the frame to frame flicker.
- The mode is resolved once per frame (`render3d.UpdateAntiAliasingMode`, `AntiAliasingModeChanged`) so the gi framebuffers can be rebuilt before any pass records.

The principle: the network needs noise that is new every frame; anything carried over frames (reservoirs, history) looks like detail to it and survives as blotches. Judge sampler changes under `dlss_rr` by the output, not by the input's noise.

Inspecting: `lighting_debug_indirect` shows the indirect light times albedo (still a valid input for demodulation); `lighting_debug_reflections` shows the specular the lighting reads; `r_dlss_show_input` makes the post chain show what DLSS is given instead of its output while DLSS keeps running, so toggling it compares the same frame.

## Limitations

- Auto exposure: an exposure texture holding the headroom (the colour is pre-exposed with the exposure over `PRE_EXPOSURE_HEADROOM`) made the output blow up, so NGX meters the colour itself; it matches the reference within a few percent.
- No alpha or particle masks. The fog colour pair (`DLSSD.ColorBeforeFog`/`AfterFog`, before `volumetric_fog` and the `dlss_layers` copy) smeared dense fog into dark bands and is not passed.
- The reflected scene's motion covers moving instances (the hit point through the instance's current and previous matrix, mirrored about the surface normal), not skinned or deforming meshes.
