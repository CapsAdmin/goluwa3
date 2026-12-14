# Blur

`goluwa/render/blur.lua` is the shared linear blur: a Gaussian pyramid whose level widths are known exactly, so any radial point spread that is a positive mix of Gaussians (power laws, the CIE glare function, a lens PSF, one Gaussian of any width) is a set of weights per level. Edge-aware filters (denoisers, bilateral upsamples) are not linear and do not belong here; they share their plane and normal weights through `glsl_common.GetEdgeWeightsGLSL()`.

## Pieces

- `blur.GLSL`: edge folding (`BLUR_EDGE`, from `blur.GetEdgeDefine(edge)`), bilinear and cubic B-spline reads in texel-index space (texel centres on whole numbers), the 2x B-spline upsample table, the [1,3,3,1] tent downsample (4 bilinear fetches), a merged-tap separable Gaussian, R11G11B10 round-to-nearest.
- `blur.Pyramid{format, edge, min_size}`: one mip-chain texture in `general` layout with a view per level. Level L is `ceil(size / 2)` shrunk L-1 times; each level knows its exact image extent `size / 2^L` (fractional for odd sizes) and reads fold about it. `Build(cmd, texture)` or write level 1 yourself (`GetStorageView(1)`) and `Downsample(cmd, 1)`. Levels stop while the short side keeps `min_size` texels.
- `Pyramid:Cascade(cmd, weights[, weights_texture])`: the weighted sum of every level brought back to level 1 through B-spline upsamples, plus far Gaussians: separable Gaussians run on the last level for widths the pyramid cannot reach. `weights[i]` is rgba per Gaussian (levels first, then far ones); a weights texture (texel i = Gaussian i) multiplies them when the weights are computed on the GPU.
- `include_source = true` keeps the full resolution image as mip 0 (level 0). GLSL `blur_sample_sigma(tex, uv, sigma, size)` then reads any width from it: the two levels around the asked sigma through the B-spline, mixed so the variance is exact (refraction behind rough glass). A box of w pixels is a sigma of `w / sqrt(12)`.
- `blur.Gaussian(cmd, source, scratch, target, sigma, edge)`: one exact separable Gaussian.
- Consumers read a level with `GetLevelDescriptor(level)` / `GetCascadeDescriptor(level)` (`{view, sampler, "general"}`, the `GetDescriptor` form of a compute pass's sampled image).

## Widths (per axis, in source pixels)

- Level L read as samples: variance `(4^L - 1) / 4` (one tent per step).
- Level L read back with a B-spline: plus `4^L / 3`.
- Through the cascade: `25/36 (4^L - 1)`. A far Gaussian of t last-level texels adds `(t 2^n)^2` to the last level's cascade variance.
- `blur.FitPowerLaw` gives the exact mixture weights of `(1 + (r/r0)^2)^(-p/2)`; `blur.GetRadialBands` gives radius bands centred on each Gaussian's median radius (1.18 sigma) for integrating any other radial PSF.

## Rules

- Mirror edges are the default for screen images: they keep a light at the border at full energy. Clamping duplicates border texels into the wide levels and brightens lights near the edge.
- Do not use a hardware box mip chain and `textureLod` as a blur: the level width is not a Gaussian, odd sizes shift, and the link between lod and sigma is unknown.
- `test/tests/render/blur.lua` checks energy and width of every level, the cascade, far Gaussians, a corner pixel and odd sizes against these formulas; keep it passing when changing the kernels.
