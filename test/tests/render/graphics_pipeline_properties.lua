local ffi = require("ffi")
local T = import("test/environment.lua")
local render = import("goluwa/render/render.lua")
local render_helpers = import("test/tests/render/helpers.lua")
local EasyPipelineGraphics = import("goluwa/render/easy_pipeline_graphics.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local Vec2 = import("goluwa/structs/vec2.lua")

local function expect_error(callback)
	local ok = pcall(callback)

	if ok then error("expected failure") end
end

T.Test3D("GraphicsPipeline property validation and reset", function()
	local pipeline = render_helpers.CreatePipeline()
	pipeline:SetTopology("line_strip")
	pipeline:SetPolygonMode("line")
	pipeline:SetFrontStencilReference(4)
	pipeline:SetBackStencilReference(4)
	pipeline:SetBlendConstants{0.1, 0.2, 0.3, 0.4}
	T(pipeline:GetTopology())["=="]("line_strip")
	T(pipeline:GetPolygonMode())["=="]("line")
	T(pipeline:GetFrontStencilReference())["=="](4)
	T(pipeline:GetBackStencilReference())["=="](4)
	T(pipeline:GetBlendConstants()[1])["=="](0.1)

	expect_error(function()
		pipeline:SetTopology("triangles")
	end)

	expect_error(function()
		pipeline:SetPolygonMode("LINE")
	end)

	expect_error(function()
		pipeline:SetBlend("true")
	end)

	expect_error(function()
		pipeline:SetColorWriteMask("rq")
	end)

	expect_error(function()
		pipeline:SetBlendConstants({1, 2, 3})
	end)

	pipeline:ResetToBase()
	T(pipeline:GetTopology())["=="]("triangle_list")
	T(pipeline:GetPolygonMode())["=="]("fill")
	T(pipeline:GetFrontStencilReference())["=="](0)
	T(pipeline:GetBackStencilReference())["=="](0)
	T(pipeline:GetBlendConstants()[1])["=="](0)
	pipeline:Remove()
end)

T.Test3D("GraphicsPipeline constructor PascalCase properties", function()
	local supports_sample_shading = render.GetDevice().physical_device:GetFeatures().sampleRateShading ~= 0
	local pipeline = render_helpers.CreatePipeline{
		Topology = "line_list",
		ViewportWidth = 123,
		ViewportHeight = 45,
		ScissorWidth = 67,
		ScissorHeight = 23,
		SampleShading = supports_sample_shading,
		MinSampleShading = 0.5,
		Blend = true,
		SrcColorBlendFactor = "src_alpha",
		DstColorBlendFactor = "one_minus_src_alpha",
		ColorBlendOp = "add",
		FrontStencilReference = 9,
		BackStencilReference = 9,
		CullMode = "front",
	}
	T(pipeline:GetTopology())["=="]("line_list")
	T(pipeline:GetViewportWidth())["=="](123)
	T(pipeline:GetViewportHeight())["=="](45)
	T(pipeline:GetScissorWidth())["=="](67)
	T(pipeline:GetScissorHeight())["=="](23)
	T(pipeline:GetSampleShading())["=="](supports_sample_shading)
	T(pipeline:GetMinSampleShading())["=="](0.5)
	T(pipeline:GetBlend())["=="](true)
	T(pipeline:GetSrcColorBlendFactor())["=="]("src_alpha")
	T(pipeline:GetDstColorBlendFactor())["=="]("one_minus_src_alpha")
	T(pipeline:GetFrontStencilReference())["=="](9)
	T(pipeline:GetBackStencilReference())["=="](9)
	T(pipeline:GetCullMode())["=="]("front")
	T(pipeline.static_variant_dirty)["=="](false)
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](false)
	pipeline:Remove()

	if not supports_sample_shading then
		expect_error(function()
			render_helpers.CreatePipeline{
				SampleShading = true,
			}
		end)
	end
end)

T.Test3D("GraphicsPipeline constructor PascalCase config aliases", function()
	local color_format = render.target:GetColorFormat()
	local depth_format = render.target:GetDepthFormat()
	local samples = render.target:GetSamples()
	local pipeline = render_helpers.CreatePipeline{
		ColorFormat = color_format,
		DepthFormat = depth_format,
		RasterizationSamples = samples,
		DescriptorSetCount = 1,
	}
	T(pipeline:GetColorFormat())["=="](color_format)
	T(pipeline:GetDepthFormat())["=="](depth_format)
	T(pipeline:GetRasterizationSamples())["=="](samples)
	T(pipeline:GetDescriptorSetCount())["=="](1)
	pipeline:Remove()
end)

T.Test3D("GraphicsPipeline dirty tracking uses property dynamic state metadata", function()
	local pipeline = render_helpers.CreatePipeline()
	pipeline.dynamic_states = {
		polygon_mode_ext = true,
		stencil_reference = true,
	}
	pipeline:SetPolygonMode("line")
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](true)
	T(pipeline.static_variant_dirty)["=="](false)
	pipeline:ResetToBase()
	pipeline:SetFrontStencilReference(7)
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](true)
	T(pipeline.static_variant_dirty)["=="](false)
	pipeline:ResetToBase()
	pipeline:SetFrontStencilFailOp("replace")
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](true)
	T(pipeline.static_variant_dirty)["=="](true)
	pipeline:ResetToBase()
	pipeline:SetBlendConstants{0.4, 0.3, 0.2, 0.1}
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](true)
	T(pipeline.static_variant_dirty)["=="](true)
	pipeline:ResetToBase()
	pipeline:SetRasterizationSamples("4")
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](false)
	T(pipeline.static_variant_dirty)["=="](true)
	pipeline:ResetToBase()
	pipeline:SetSampleShading(true)
	T(pipeline.bind_state_dirty_regions ~= nil)["=="](false)
	T(pipeline.static_variant_dirty)["=="](true)
	pipeline:Remove()
end)

T.Test3D("EasyPipeline rejects nested public property config", function()
	expect_error(function()
		render_helpers.CreateEasyPipeline{
			input_assembly = {
				topology = "triangle_list",
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			rasterizer = {
				cull_mode = "none",
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			depth_stencil = {
				front = {
					fail_op = "replace",
				},
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			ColorBlend = {
				attachments = {
					{blend = true},
				},
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			multisampling = {
				rasterization_samples = "4",
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			multisampling = {
				sample_shading = true,
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			multisampling = {
				min_sample_shading = 0.5,
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			viewport = {
				w = 32,
			},
		}
	end)

	expect_error(function()
		render_helpers.CreateEasyPipeline{
			scissor = {
				w = 32,
			},
		}
	end)

	local pipeline = render_helpers.CreateEasyPipeline{
		ColorFormat = {render.target:GetColorFormat(), render.target:GetColorFormat()},
		ColorBlend = {
			attachments = {
				{},
				{},
			},
		},
	}
	pipeline:Remove()
end)

T.Test3D("EasyPipeline exposes push constant layout metadata", function()
	local writes = 0
	local pipeline = EasyPipelineGraphics.New{
		ColorFormat = render.target:GetColorFormat(),
		Vertex = {
			PushConstants = {
				{
					Name = "camera",
					Block = {
						{"projection_view_world", "mat4"},
					},
				},
			},
			Shader = [[
				void main() {
					gl_Position = camera.projection_view_world * float4(0.0, 0.0, 0.0, 1.0);
				}
			]],
		},
		Fragment = {
			PushConstants = {
				{
					Name = "fragment",
					Write = function(self, constants)
						writes = writes + 1
						constants.value = 7
					end,
					Block = {
						{"value", "int"},
					},
				},
			},
			Shader = [[
				void main() {
					out_color = float4(float(fragment.value) / 7.0, 1.0, 1.0, 1.0);
				}
			]],
		},
	}
	local camera_type = pipeline:GetPushConstantBlockType("camera")
	local fragment_type = pipeline:GetPushConstantBlockType("fragment")
	T(pipeline:GetPushConstantBlockOffset("camera"))["=="](0)
	T(pipeline:GetPushConstantBlockSize("camera"))["=="](64)
	T(pipeline:GetPushConstantBlockOffset("fragment"))["=="](64)
	T(pipeline:GetPushConstantBlockSize("fragment"))["=="](16)
	T(tonumber(ffi.offsetof(camera_type, "projection_view_world")))["=="](0)
	T(tonumber(ffi.offsetof(fragment_type, "value")))["=="](0)
	local fragment = fragment_type()
	pipeline.push_constant_blocks.fragment.Write(pipeline, fragment, pipeline.push_constant_blocks.fragment)
	T(writes)["=="](1)
	T(fragment.value)["=="](7)
	pipeline:Remove()
end)

T.Test3D("EasyPipeline resolves constants storage automatically", function()
	local pipeline = EasyPipelineGraphics.New{
		ColorFormat = render.target:GetColorFormat(),
		ConstantPlacement = {
			push_budget = 80,
		},
		Vertex = {
			Constants = {
				{
					Name = "camera",
					Storage = "push",
					Block = {
						{"projection_view_world", "mat4"},
					},
				},
			},
			Shader = [[
				void main() {
					gl_Position = camera.projection_view_world * float4(0.0, 0.0, 0.0, 1.0);
				}
			]],
		},
		Fragment = {
			Constants = {
				{
					Name = "draw",
					Storage = "auto",
					Prefer = "push",
					Block = {
						{"global_color", "vec4"},
						{"uv_transform", "vec4"},
					},
				},
			},
			Shader = [[
				void main() {
					out_color = draw.global_color + draw.uv_transform;
				}
			]],
		},
	}
	local camera = pipeline:GetConstantBlockInfo("camera")
	local draw = pipeline:GetConstantBlockInfo("draw")
	T(camera.storage)["=="]("push")
	T(camera.size)["=="](64)
	T(camera.offset)["=="](0)
	T(draw.storage)["=="]("uniform_buffer")
	T(draw.binding_index)["=="](0)
	T(draw.offset)["=="](nil)
	pipeline:Remove()
end)

T.Test2D("EasyPipeline runs uniform buffer constant write callbacks during upload", function()
	local writes = 0
	local pipeline = EasyPipelineGraphics.New{
		ColorFormat = render.target:GetColorFormat(),
		Vertex = {
			Shader = [[
				void main() {
					gl_Position = float4(0.0, 0.0, 0.0, 1.0);
				}
			]],
		},
		Fragment = {
			Constants = {
				{
					Name = "draw",
					Storage = "uniform_buffer",
					Write = function(self, constants)
						writes = writes + 1
						constants.value = 3.5
					end,
					Block = {
						{"value", "float"},
					},
				},
			},
			Shader = [[
				void main() {
					out_color = float4(draw.value / 3.5, 1.0, 1.0, 1.0);
				}
			]],
		},
	}
	pipeline:UploadConstants()
	local draw = pipeline:GetConstantBlockInfo("draw")
	local ubo_data = pipeline.uniform_buffers[draw.name]:GetData()
	return function()
		T(writes)["=="](1)
		T(ubo_data.value)["=="](3.5)
		pipeline:Remove()
	end
end)

T.Test2D("EasyPipeline copies constant block source slices before upload", function()
	local aggregate = glsl_meta.build_ffi_type(
		"scalar",
		"GraphicsPipelinePropertiesAggregate",
		{
			{"padding", "vec4"},
			{"value", "float"},
			{"uv", "vec2"},
		}
	)()
	aggregate.value = 2
	aggregate.uv[0] = 0.25
	aggregate.uv[1] = 0.75
	local pipeline = EasyPipelineGraphics.New{
		ColorFormat = render.target:GetColorFormat(),
		Vertex = {
			Shader = [[
				void main() {
					gl_Position = float4(0.0, 0.0, 0.0, 1.0);
				}
			]],
		},
		Fragment = {
			Constants = {
				{
					Name = "draw",
					Storage = "uniform_buffer",
					Source = {
						get = function()
							return aggregate
						end,
						ctype = ffi.typeof(aggregate),
						field = "value",
					},
					Write = function(self, constants)
						constants.value = constants.value * 2
					end,
					Block = {
						{"value", "float"},
						{"uv", "vec2"},
					},
				},
			},
			Shader = [[
				void main() {
					out_color = float4(draw.value, draw.uv.x, draw.uv.y, 1.0);
				}
			]],
		},
	}
	pipeline:UploadConstants()
	local draw = pipeline.uniform_buffers.draw:GetData()
	return function()
		T(draw.value)["=="](4)
		T(draw.uv[0])["=="](0.25)
		T(draw.uv[1])["=="](0.75)
		pipeline:Remove()
	end
end)

T.Test3D("EasyPipeline auto constants coexist with explicit push constants", function()
	local pipeline = EasyPipelineGraphics.New{
		ColorFormat = render.target:GetColorFormat(),
		ConstantPlacement = {
			push_budget = 96,
		},
		Vertex = {
			PushConstants = {
				{
					Name = "camera",
					Block = {
						{"projection_view_world", "mat4"},
					},
				},
			},
			Shader = [[
				void main() {
					gl_Position = camera.projection_view_world * float4(0.0, 0.0, 0.0, 1.0);
				}
			]],
		},
		Fragment = {
			Constants = {
				{
					Name = "draw",
					Storage = "auto",
					Prefer = "push",
					Priority = 100,
					Block = {
						{"uv_transform", "vec4"},
					},
				},
				{
					Name = "shape",
					Storage = "auto",
					Prefer = "push",
					Priority = 50,
					Block = {
						{"border_radius", "vec4"},
						{"rect_size", "vec2"},
					},
				},
			},
			Shader = [[
				void main() {
					out_color = draw.uv_transform + float4(shape.border_radius.xy, shape.rect_size);
				}
			]],
		},
	}
	local draw = pipeline:GetConstantBlockInfo("draw")
	local shape = pipeline:GetConstantBlockInfo("shape")
	T(pipeline:GetPushConstantBlockOffset("camera"))["=="](0)
	T(pipeline:GetPushConstantBlockSize("camera"))["=="](64)
	T(draw.storage)["=="]("push")
	T(draw.offset)["=="](64)
	T(shape.storage)["=="]("uniform_buffer")
	T(shape.binding_index)["=="](0)
	pipeline:Remove()
end)

T.Test3D("EasyPipeline rejects push layouts that exceed the configured budget", function()
	local ok, err = pcall(function()
		EasyPipelineGraphics.New{
			ColorFormat = render.target:GetColorFormat(),
			ConstantPlacement = {
				push_budget = 64,
			},
			Vertex = {
				PushConstants = {
					{
						Name = "camera",
						Block = {
							{"projection_view_world", "mat4"},
						},
					},
				},
				Shader = [[
					void main() {
						gl_Position = camera.projection_view_world * float4(0.0, 0.0, 0.0, 1.0);
					}
				]],
			},
			Fragment = {
				Constants = {
					{
						Name = "draw",
						Storage = "push",
						Block = {
							{"uv_transform", "vec4"},
						},
					},
				},
				Shader = [[
					void main() {
						out_color = draw.uv_transform;
					}
				]],
			},
		}
	end)
	T(ok)["=="](false)
	assert(tostring(err):find("configured budget is 64"))
end)

T.Test3D("EasyPipeline assigns uniform buffer bindings", function()
	local ok, err = pcall(function()
		render_helpers.CreateEasyPipeline{
			Fragment = {
				UniformBuffers = {
					{
						Name = "data",
						binding_index = 2,
						Block = {{"color", "vec4"}},
					},
				},
				Shader = [[
					void main() {
						out_color = data.color;
					}
				]],
			},
		}
	end)
	T(ok)["=="](false)
	assert(tostring(err):find("assigned automatically"))
	local pipeline = EasyPipelineCompute.New{
		Name = "uniform_buffer_binding_test",
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}, {binding_index = 3}},
		UniformBuffers = {
			{Name = "first", Block = {{"a", "vec4"}}},
			{Name = "second", Block = {{"b", "vec4"}}},
		},
		CustomDeclarations = [[
			struct A { float4 a[]; };
[vk::binding(0, 0)] GLSLShaderStorageBuffer<A, ScalarDataLayout> buffer_a;
			struct B { float4 b[]; };
[vk::binding(3, 0)] GLSLShaderStorageBuffer<B, ScalarDataLayout> buffer_b;
		]],
		Shader = [[
			void main() {
				buffer_a.a[0] = first.a;
				buffer_b.b[0] = second.b;
			}
		]],
	}
	T(pipeline.uniform_buffer_types.first.block.binding_index)["=="](4)
	T(pipeline.uniform_buffer_types.second.block.binding_index)["=="](5)
	pipeline:Remove()
end)

T.Test3D("EasyPipeline compute passes declare their images and bind them after the explicit bindings", function()
	local ok, err = pcall(
		EasyPipelineCompute.New,
		{
			Name = "image_binding_index_test",
			ColorFormat = {{"r8g8b8a8_unorm", {"color", "rgba"}}},
			FramebufferSize = {x = 4, y = 4},
			LocalSize = {x = 4, y = 4, z = 1},
			StorageImages = {{binding_index = 0, Attachment = "color"}},
			Shader = "void main() {}",
		}
	)
	T(ok)["=="](false)
	assert(tostring(err):find("unknown storage image key binding_index"))
	local source = render.CreateBlankTexture(Vec2(4, 4))
	local pipeline = EasyPipelineCompute.New{
		Name = "image_binding_test",
		ColorFormat = {{"r8g8b8a8_unorm", {"color", "rgba"}}},
		FramebufferSize = {x = 4, y = 4},
		LocalSize = {x = 4, y = 4, z = 1},
		StorageBuffers = {{binding_index = 2}},
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba8",
				Access = "writeonly",
				Attachment = "color",
			},
		},
		SampledImages = {
			{
				Name = "source_tex",
				GetTexture = function()
					return source
				end,
			},
		},
		CustomDeclarations = [[
			[vk::binding(2, 0)] RWStructuredBuffer<float4, ScalarDataLayout> values;
		]],
		Shader = [[
			void main() {
				int2 pos = int2(gl_GlobalInvocationID.xy);
				imageStore(out_color, pos, texelFetch(source_tex, pos, 0) + values[0]);
			}
		]],
	}
	T(pipeline.storage_images[1].binding_index)["=="](3)
	T(pipeline.sampled_images[1].binding_index)["=="](4)
	pipeline:Remove()
end)

T.Test3D("EasyPipeline writes the block pieces nested in a uniform buffer before the buffer's own write", function()
	local order = {}
	local piece = {
		{"a", "float"},
		Write = function(self, block)
			order[#order + 1] = "piece"
			block.a = 2
		end,
	}
	local pipeline = EasyPipelineCompute.New{
		Name = "block_piece_test",
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}},
		UniformBuffers = {
			{
				Name = "data",
				Block = {piece, {"b", "float"}},
				Write = function(self, block)
					order[#order + 1] = "entry"
					block.b = block.a + 1
				end,
			},
		},
		CustomDeclarations = [[
			struct Out { float values[]; };
[vk::binding(0, 0)] GLSLShaderStorageBuffer<Out, ScalarDataLayout> out_values;
		]],
		Shader = [[
			void main() {
				out_values.values[0] = data.a + data.b;
			}
		]],
	}
	pipeline:UploadConstants()
	local data = pipeline.uniform_buffers.data:GetData()
	T(data.a)["=="](2)
	T(data.b)["=="](3)
	T(order[1])["=="]("piece")
	T(order[2])["=="]("entry")
	pipeline:Remove()
end)

T.Test3D("EasyPipeline compute pipelines bind their images by name", function()
	local pipeline = EasyPipelineCompute.New{
		Name = "named_image_test",
		DescriptorSetCount = 1,
		LocalSize = {x = 4, y = 4, z = 1},
		StorageBuffers = {{binding_index = 0}},
		StorageImages = {{Name = "out_color", Format = "rgba8", Access = "writeonly"}},
		SampledImages = {{Name = "source_tex"}},
		CustomDeclarations = [[
			[vk::binding(0, 0)] RWStructuredBuffer<float4, ScalarDataLayout> values;
		]],
		Shader = [[
			void main() {
				int2 pos = int2(gl_GlobalInvocationID.xy);
				imageStore(out_color, pos, texelFetch(source_tex, pos, 0) + values[0]);
			}
		]],
	}
	T(pipeline:GetBindingIndex("out_color"))["=="](1)
	T(pipeline:GetBindingIndex("source_tex"))["=="](2)
	local ok, err = pcall(pipeline.GetBindingIndex, pipeline, "missing")
	T(ok)["=="](false)
	assert(tostring(err):find("has no image named missing"))
	local texture = render.CreateBlankTexture(Vec2(4, 4))
	pipeline:BindSampledImage(nil, 1, "source_tex", texture)
	pipeline:Remove()
end)
