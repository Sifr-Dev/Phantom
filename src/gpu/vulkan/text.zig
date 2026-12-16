//! GPU text pipeline: a flat SSBO of per-frame `Primitive`s (one 96-byte
//! primitive per glyph/rect/SDF quad) drawn with a single instanced draw
//! (`vkCmdDraw(cmd, 6, primitive_count, 0, 0)`); the vertex shader generates
//! quad corners from `gl_VertexIndex`/`gl_InstanceIndex` and the fragment
//! shader discards outside each primitive's clip rect. Frames pipeline
//! through a `VK_MAX_FRAMES_IN_FLIGHT` ring of SSBOs, command buffers and
//! fences (wait-before-write per slot) and sample a device-local R8 atlas
//! texture (uploaded from the CPU atlas built by src/ui/text/atlas.zig).
//! Same present path as frame.zig: render pass into an offscreen color
//! attachment, then vkCmdCopyImageToBuffer into a host-visible buffer
//! (BGRA == wl_shm ARGB8888).
const std = @import("std");
const d = @import("device.zig");
const shader = @import("shader.zig");
const swapchain_mod = @import("swapchain.zig");

pub const Vulkan = d.Vulkan;
pub const Device = d.Device;

/// One quad in pixel coordinates (y-down) + atlas UVs + color.
pub const Quad = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    u0: f32,
    v0: f32,
    u1: f32,
    v1: f32,
    color: [4]f32,
    /// SDF shadow-rect auxiliaries; all zeros = normal quad.
    aux1: [4]f32 = .{ 0, 0, 0, 0 },
    aux2: [4]f32 = .{ 0, 0, 0, 0 },
};

/// Flat GPU primitive uploaded to the per-frame SSBO (std430 in the shader:
/// six vec4s = 96 bytes, 16-byte aligned). One primitive replaces six
/// 64-byte vertices (384 bytes/quad). `clip` is (x0, y0, x1, y1) in device
/// pixels, enforced per-fragment in text.frag.
pub const Primitive = extern struct {
    rect: [4]f32, // x, y, w, h
    uv: [4]f32, // u0, v0, u1, v1
    color: [4]f32,
    aux1: [4]f32, // SDF rect: (center.xy, half-size.xy)
    aux2: [4]f32, // SDF rect: (radius, blur, shadow_alpha, drop_y)
    clip: [4]f32, // x0, y0, x1, y1
};

/// Frames-in-flight ring size (matches the swapchain semaphore ring).
pub const FRAMES_IN_FLIGHT: usize = swapchain_mod.VK_MAX_FRAMES_IN_FLIGHT;

/// Must match layout(push_constant) in text.vert / text.frag.
pub const PushConstants = extern struct {
    extent: [4]f32, // xy = width/height in pixels
};

// 65536 quads covers large terminal grids and UI. The ReleaseFast memory-type
// failure was caused by const-qualified driver output pointers in device.zig,
// not by this allocation's size; mutable pointers pass with the full buffer.
const MAX_QUADS: usize = 65536;

pub const GpuText = struct {
    width: u32,
    height: u32,
    atlas_w: u32,
    atlas_h: u32,

    image: d.VkImage = undefined,
    image_view: d.VkImageView = undefined,
    image_mem: d.VkDeviceMemory = undefined,
    buffer: d.VkBuffer = undefined,
    buffer_mem: d.VkDeviceMemory = undefined,
    mapped: [*]u8 = undefined,

    atlas_image: d.VkImage = undefined,
    atlas_view: d.VkImageView = undefined,
    atlas_mem: d.VkDeviceMemory = undefined,
    sampler: d.VkSampler = undefined,

    desc_layout: d.VkDescriptorSetLayout = undefined,
    desc_pool: d.VkDescriptorPool = undefined,
    /// One descriptor set per ring slot (binding 0 = atlas sampler,
    /// binding 1 = that slot's primitive SSBO).
    desc_sets: [FRAMES_IN_FLIGHT]d.VkDescriptorSet = undefined,

    vert_module: d.VkShaderModule = undefined,
    frag_module: d.VkShaderModule = undefined,
    render_pass: d.VkRenderPass = undefined,
    framebuffer: d.VkFramebuffer = undefined,
    pipeline_layout: d.VkPipelineLayout = undefined,
    pipeline: d.VkPipeline = undefined,

    pool: d.VkCommandPool = undefined,
    /// Per-frame-in-flight ring state. A slot's SSBO, command buffer and
    /// staging buffer are only touched after that slot's fence has been
    /// waited on (see render/renderPresent).
    cmd_ring: [FRAMES_IN_FLIGHT]d.VkCommandBuffer = undefined,
    fence_ring: [FRAMES_IN_FLIGHT]d.VkFence = undefined,
    ssbo: [FRAMES_IN_FLIGHT]d.VkBuffer = undefined,
    ssbo_mem: [FRAMES_IN_FLIGHT]d.VkDeviceMemory = undefined,
    ssbo_mapped: [FRAMES_IN_FLIGHT][*]u8 = undefined,
    /// Monotone submission counter; slot = ring_index % FRAMES_IN_FLIGHT.
    ring_index: u32 = 0,

    /// PHANTOM_DUMP_FRAME cached once at init (no per-frame getenv).
    dump_frame: bool = false,
    /// Persistent per-slot atlas staging buffers; a slot's staging is
    /// refilled only after that slot's fence has been waited on.
    atlas_stage: [FRAMES_IN_FLIGHT]d.VkBuffer = undefined,
    atlas_stage_mem: [FRAMES_IN_FLIGHT]d.VkDeviceMemory = undefined,
    atlas_stage_mapped: [FRAMES_IN_FLIGHT][*]u8 = undefined,
    /// Layout last recorded for atlas_image (UNDEFINED until first upload).
    atlas_layout: u32 = d.VK_IMAGE_LAYOUT_UNDEFINED,
    /// Queued in-frame atlas upload (rows [atlas_pending_y0, y1)).
    atlas_pending: bool = false,
    atlas_pending_y0: u32 = 0,
    atlas_pending_y1: u32 = 0,
    /// Timestamp query pools (2 queries each), created only when the
    /// driver reports a non-zero timestampPeriod. Null = unsupported.
    query_pools: [FRAMES_IN_FLIGHT]?d.VkQueryPool = .{ null, null },
    timestamp_period_ns: f32 = 0,
    /// GPU time of the last completed frame in microseconds, if measured.
    last_gpu_us: ?f64 = null,
    /// Per-slot: true between writing a timestamp pair into a submitted
    /// batch and reading it back after that batch's fence. Results are
    /// only read while pending: reading never-written queries is invalid
    /// (and with VK_QUERY_RESULT_WAIT_BIT it can block/spin somewhere).
    timestamps_pending: [FRAMES_IN_FLIGHT]bool = .{ false, false },

    /// GPU microseconds of the most recent completed frame, when the
    /// driver reported a valid timestampPeriod and queries succeeded.
    pub fn lastGpuUs(self: *const GpuText) ?f64 {
        return self.last_gpu_us;
    }

    fn findMemoryType(vk: *Vulkan, dev: *const Device, type_bits: u32, properties: u32) !u32 {
        var props: d.VkPhysicalDeviceMemoryProperties = undefined;
        vk.vkGetPhysicalDeviceMemoryProperties(dev.physical, &props);
        var i: u32 = 0;
        while (i < props.memoryTypeCount) : (i += 1) {
            const bit: u32 = @as(u32, 1) << @intCast(i);
            if ((type_bits & bit) != 0 and
                (props.memoryTypes[i].propertyFlags & properties) == properties)
            {
                return i;
            }
        }
        return error.NoSuitableMemoryType;
    }

    fn createModule(vk: *Vulkan, dev_handle: d.VkDevice, spv: []const u32) !d.VkShaderModule {
        const info = d.VkShaderModuleCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .codeSize = spv.len * 4,
            .pCode = @ptrCast(spv.ptr),
        };
        var module: d.VkShaderModule = undefined;
        if (vk.vkCreateShaderModule(dev_handle, &info, null, &module) != d.VK_SUCCESS)
            return error.CreateShaderModuleFailed;
        return module;
    }

    fn makeHostBuffer(vk: *Vulkan, dev: *const Device, size: u64, usage: u32) !struct { d.VkBuffer, d.VkDeviceMemory, [*]u8 } {
        const dev_handle = dev.device;
        const binfo = d.VkBufferCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .size = size,
            .usage = usage,
            .sharingMode = d.VK_SHARING_MODE_EXCLUSIVE,
            .queueFamilyIndexCount = 0,
            .pQueueFamilyIndices = null,
        };
        var buf: d.VkBuffer = undefined;
        const rcs = vk.vkCreateBuffer(dev_handle, &binfo, null, &buf);
        if (rcs != d.VK_SUCCESS)
            return error.CreateBufferFailed;
        // Zeroed, not undefined: the driver writes these, but an uninitialized
        // local is undefined behavior in Zig and has produced invalid memory
        // requirements on some driver stacks.
        var reqs: d.VkMemoryRequirements = .{ .size = 0, .alignment = 0, .memoryTypeBits = 0, ._pad = 0 };
        vk.vkGetBufferMemoryRequirements(dev_handle, buf, &reqs);
        const mt = try findMemoryType(vk, dev, reqs.memoryTypeBits, d.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | d.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        const ainfo = d.VkMemoryAllocateInfo{
            .sType = d.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .pNext = null,
            .allocationSize = reqs.size,
            .memoryTypeIndex = mt,
        };
        var mem: d.VkDeviceMemory = undefined;
        if (vk.vkAllocateMemory(dev_handle, &ainfo, null, &mem) != d.VK_SUCCESS)
            return error.AllocateMemoryFailed;
        if (vk.vkBindBufferMemory(dev_handle, buf, mem, 0) != d.VK_SUCCESS)
            return error.BindBufferMemoryFailed;
        var mapped: *anyopaque = undefined;
        if (vk.vkMapMemory(dev_handle, mem, 0, size, 0, &mapped) != d.VK_SUCCESS)
            return error.MapMemoryFailed;
        return .{ buf, mem, @ptrCast(mapped) };
    }

    fn makeColorTarget(vk: *Vulkan, dev: *const Device, width: u32, height: u32) !struct { d.VkImage, d.VkImageView, d.VkDeviceMemory } {
        const dev_handle = dev.device;
        const image_info = d.VkImageCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .imageType = d.VK_IMAGE_TYPE_2D,
            .format = d.VK_FORMAT_R8G8B8A8_UNORM,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = d.VK_SAMPLE_COUNT_1_BIT,
            .tiling = d.VK_IMAGE_TILING_OPTIMAL,
            .usage = d.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | d.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
            .sharingMode = d.VK_SHARING_MODE_EXCLUSIVE,
            .queueFamilyIndexCount = 0,
            .pQueueFamilyIndices = null,
            .initialLayout = d.VK_IMAGE_LAYOUT_UNDEFINED,
        };
        var image: d.VkImage = undefined;
        if (vk.vkCreateImage(dev_handle, &image_info, null, &image) != d.VK_SUCCESS)
            return error.CreateImageFailed;
        var reqs: d.VkMemoryRequirements = undefined;
        vk.vkGetImageMemoryRequirements(dev_handle, image, &reqs);
        const mt = try findMemoryType(vk, dev, reqs.memoryTypeBits, d.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        const ainfo = d.VkMemoryAllocateInfo{
            .sType = d.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .pNext = null,
            .allocationSize = reqs.size,
            .memoryTypeIndex = mt,
        };
        var mem: d.VkDeviceMemory = undefined;
        if (vk.vkAllocateMemory(dev_handle, &ainfo, null, &mem) != d.VK_SUCCESS)
            return error.AllocateImageMemoryFailed;
        if (vk.vkBindImageMemory(dev_handle, image, mem, 0) != d.VK_SUCCESS)
            return error.BindImageMemoryFailed;
        const view_info = d.VkImageViewCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .image = image,
            .viewType = d.VK_IMAGE_VIEW_TYPE_2D,
            .format = d.VK_FORMAT_R8G8B8A8_UNORM,
            .components = .{
                .r = d.VK_COMPONENT_SWIZZLE_IDENTITY,
                .g = d.VK_COMPONENT_SWIZZLE_IDENTITY,
                .b = d.VK_COMPONENT_SWIZZLE_IDENTITY,
                .a = d.VK_COMPONENT_SWIZZLE_IDENTITY,
            },
            .subresourceRange = .{
                .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
                .baseMipLevel = 0,
                .levelCount = 1,
                .baseArrayLayer = 0,
                .layerCount = 1,
            },
        };
        var view: d.VkImageView = undefined;
        if (vk.vkCreateImageView(dev_handle, &view_info, null, &view) != d.VK_SUCCESS)
            return error.CreateImageViewFailed;
        return .{ image, view, mem };
    }

    fn makeRenderPass(vk: *Vulkan, dev: *const Device) !d.VkRenderPass {
        const dev_handle = dev.device;
        const attachment = d.VkAttachmentDescription{
            .flags = 0,
            .format = d.VK_FORMAT_R8G8B8A8_UNORM,
            .samples = d.VK_SAMPLE_COUNT_1_BIT,
            .loadOp = d.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = d.VK_ATTACHMENT_STORE_OP_STORE,
            .stencilLoadOp = 0,
            .stencilStoreOp = 0,
            .initialLayout = d.VK_IMAGE_LAYOUT_UNDEFINED,
            .finalLayout = d.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        };
        const att_ref = d.VkAttachmentReference{
            .attachment = 0,
            .layout = d.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        };
        const subpass = d.VkSubpassDescription{
            .flags = 0,
            .pipelineBindPoint = d.VK_PIPELINE_BIND_POINT_GRAPHICS,
            .inputAttachmentCount = 0,
            .pInputAttachments = null,
            .colorAttachmentCount = 1,
            .pColorAttachments = @ptrCast(&att_ref),
            .pResolveAttachments = null,
            .pDepthStencilAttachment = null,
            .preserveAttachmentCount = 0,
            .pPreserveAttachments = null,
        };
        const dependency = d.VkSubpassDependency{
            .srcSubpass = d.VK_SUBPASS_EXTERNAL,
            .dstSubpass = 0,
            .srcStageMask = d.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
            .dstStageMask = d.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
            .srcAccessMask = 0,
            .dstAccessMask = d.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
            .dependencyFlags = 0,
        };
        const rp_info = d.VkRenderPassCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .attachmentCount = 1,
            .pAttachments = @ptrCast(&attachment),
            .subpassCount = 1,
            .pSubpasses = @ptrCast(&subpass),
            .dependencyCount = 1,
            .pDependencies = @ptrCast(&dependency),
        };
        var rp: d.VkRenderPass = undefined;
        if (vk.vkCreateRenderPass(dev_handle, &rp_info, null, &rp) != d.VK_SUCCESS)
            return error.CreateRenderPassFailed;
        return rp;
    }

    pub fn init(vk: *Vulkan, dev: *const Device, width: u32, height: u32, atlas_w: u32, atlas_h: u32) !GpuText {
        var self = @import("zero.zig").zeroed(GpuText);
        self.width = width;
        self.height = height;
        self.atlas_w = atlas_w;
        self.atlas_h = atlas_h;
        const dev_handle = dev.device;
        const family = dev.queue_family_index;
        const size: u64 = @as(u64, width) * height * 4;

        // Color target + host staging buffer.
        const target = try makeColorTarget(vk, dev, width, height);
        self.image = target[0];
        self.image_view = target[1];
        self.image_mem = target[2];
        const stage = try makeHostBuffer(vk, dev, size, d.VK_IMAGE_USAGE_TRANSFER_DST_BIT);
        self.buffer = stage[0];
        self.buffer_mem = stage[1];
        self.mapped = stage[2];

        // R8 atlas texture (device local) + view + sampler.
        const atlas_info = d.VkImageCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .imageType = d.VK_IMAGE_TYPE_2D,
            .format = d.VK_FORMAT_R8_UNORM,
            .extent = .{ .width = atlas_w, .height = atlas_h, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = d.VK_SAMPLE_COUNT_1_BIT,
            .tiling = d.VK_IMAGE_TILING_OPTIMAL,
            .usage = d.VK_IMAGE_USAGE_TRANSFER_DST_BIT | d.VK_IMAGE_USAGE_SAMPLED_BIT,
            .sharingMode = d.VK_SHARING_MODE_EXCLUSIVE,
            .queueFamilyIndexCount = 0,
            .pQueueFamilyIndices = null,
            .initialLayout = d.VK_IMAGE_LAYOUT_UNDEFINED,
        };
        if (vk.vkCreateImage(dev_handle, &atlas_info, null, &self.atlas_image) != d.VK_SUCCESS)
            return error.CreateImageFailed;
        var areqs: d.VkMemoryRequirements = undefined;
        vk.vkGetImageMemoryRequirements(dev_handle, self.atlas_image, &areqs);
        const amt = try findMemoryType(vk, dev, areqs.memoryTypeBits, d.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        const aainfo = d.VkMemoryAllocateInfo{
            .sType = d.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .pNext = null,
            .allocationSize = areqs.size,
            .memoryTypeIndex = amt,
        };
        if (vk.vkAllocateMemory(dev_handle, &aainfo, null, &self.atlas_mem) != d.VK_SUCCESS)
            return error.AllocateImageMemoryFailed;
        if (vk.vkBindImageMemory(dev_handle, self.atlas_image, self.atlas_mem, 0) != d.VK_SUCCESS)
            return error.BindImageMemoryFailed;
        const aview_info = d.VkImageViewCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .image = self.atlas_image,
            .viewType = d.VK_IMAGE_VIEW_TYPE_2D,
            .format = d.VK_FORMAT_R8_UNORM,
            .components = .{
                .r = d.VK_COMPONENT_SWIZZLE_IDENTITY,
                .g = d.VK_COMPONENT_SWIZZLE_IDENTITY,
                .b = d.VK_COMPONENT_SWIZZLE_IDENTITY,
                .a = d.VK_COMPONENT_SWIZZLE_IDENTITY,
            },
            .subresourceRange = .{
                .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
                .baseMipLevel = 0,
                .levelCount = 1,
                .baseArrayLayer = 0,
                .layerCount = 1,
            },
        };
        if (vk.vkCreateImageView(dev_handle, &aview_info, null, &self.atlas_view) != d.VK_SUCCESS)
            return error.CreateImageViewFailed;
        const sampler_info = d.VkSamplerCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .magFilter = d.VK_SAMPLER_FILTER_NEAREST,
            .minFilter = d.VK_SAMPLER_FILTER_NEAREST,
            .mipmapMode = d.VK_SAMPLER_MIPMAP_MODE_NEAREST,
            .addressModeU = d.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeV = d.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeW = d.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .mipLodBias = 0,
            .anisotropyEnable = 0,
            .maxAnisotropy = 1,
            .compareEnable = 0,
            .compareOp = 0,
            .minLod = 0,
            .maxLod = 1,
            .borderColor = 0,
            .unnormalizedCoordinates = 0,
        };
        if (vk.vkCreateSampler(dev_handle, &sampler_info, null, &self.sampler) != d.VK_SUCCESS)
            return error.CreateSamplerFailed;

        // Per-slot primitive SSBOs (host-visible, one 96-byte Primitive per
        // quad) for the frames-in-flight ring.
        for (0..FRAMES_IN_FLIGHT) |slot| {
            const sb = try makeHostBuffer(vk, dev, MAX_QUADS * @sizeOf(Primitive), d.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);
            self.ssbo[slot] = sb[0];
            self.ssbo_mem[slot] = sb[1];
            self.ssbo_mapped[slot] = sb[2];
        }

        // Descriptor sets: binding 0 = combined image sampler (atlas,
        // fragment), binding 1 = storage buffer (primitives, vertex).
        // One set per ring slot so each slot's SSBO is bound by its frame.
        const bindings = [_]d.VkDescriptorSetLayoutBinding{
            .{
                .binding = 0,
                .descriptorType = d.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
                .descriptorCount = 1,
                .stageFlags = d.VK_SHADER_STAGE_FRAGMENT_BIT,
                .pImmutableSamplers = null,
            },
            .{
                .binding = 1,
                .descriptorType = d.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
                .descriptorCount = 1,
                .stageFlags = d.VK_SHADER_STAGE_VERTEX_BIT,
                .pImmutableSamplers = null,
            },
        };
        const dl_info = d.VkDescriptorSetLayoutCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .bindingCount = 2,
            .pBindings = @ptrCast(&bindings),
        };
        if (vk.vkCreateDescriptorSetLayout(dev_handle, &dl_info, null, &self.desc_layout) != d.VK_SUCCESS)
            return error.CreateDescriptorSetLayoutFailed;
        const pool_sizes = [_]d.VkDescriptorPoolSize{
            .{ .type = d.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = FRAMES_IN_FLIGHT },
            .{ .type = d.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = FRAMES_IN_FLIGHT },
        };
        const dp_info = d.VkDescriptorPoolCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .maxSets = FRAMES_IN_FLIGHT,
            .poolSizeCount = 2,
            .pPoolSizes = @ptrCast(&pool_sizes),
        };
        if (vk.vkCreateDescriptorPool(dev_handle, &dp_info, null, &self.desc_pool) != d.VK_SUCCESS)
            return error.CreateDescriptorPoolFailed;
        var set_layouts: [FRAMES_IN_FLIGHT]d.VkDescriptorSetLayout = undefined;
        for (0..FRAMES_IN_FLIGHT) |slot| set_layouts[slot] = self.desc_layout;
        const ds_info = d.VkDescriptorSetAllocateInfo{
            .sType = d.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            .pNext = null,
            .descriptorPool = self.desc_pool,
            .descriptorSetCount = FRAMES_IN_FLIGHT,
            .pSetLayouts = @ptrCast(&set_layouts),
        };
        if (vk.vkAllocateDescriptorSets(dev_handle, &ds_info, @ptrCast(&self.desc_sets)) != d.VK_SUCCESS)
            return error.AllocateDescriptorSetsFailed;
        const img_info = d.VkDescriptorImageInfo{
            .sampler = self.sampler,
            .imageView = self.atlas_view,
            .imageLayout = d.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        };
        for (0..FRAMES_IN_FLIGHT) |slot| {
            const buf_info = d.VkDescriptorBufferInfo{
                .buffer = self.ssbo[slot],
                .offset = 0,
                .range = MAX_QUADS * @sizeOf(Primitive),
            };
            const writes = [_]d.VkWriteDescriptorSet{
                .{
                    .sType = d.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
                    .pNext = null,
                    .dstSet = self.desc_sets[slot],
                    .dstBinding = 0,
                    .dstArrayElement = 0,
                    .descriptorCount = 1,
                    .descriptorType = d.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
                    .pImageInfo = @ptrCast(&img_info),
                    .pBufferInfo = null,
                    .pTexelBufferView = null,
                },
                .{
                    .sType = d.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
                    .pNext = null,
                    .dstSet = self.desc_sets[slot],
                    .dstBinding = 1,
                    .dstArrayElement = 0,
                    .descriptorCount = 1,
                    .descriptorType = d.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
                    .pImageInfo = null,
                    .pBufferInfo = @ptrCast(&buf_info),
                    .pTexelBufferView = null,
                },
            };
            vk.vkUpdateDescriptorSets(dev_handle, 2, @ptrCast(&writes), 0, null);
        }

        // Render pass + framebuffer (same shape as frame.zig).
        self.render_pass = try makeRenderPass(vk, dev);
        const fb_info = d.VkFramebufferCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .renderPass = self.render_pass,
            .attachmentCount = 1,
            .pAttachments = @ptrCast(&self.image_view),
            .width = width,
            .height = height,
            .layers = 1,
        };
        if (vk.vkCreateFramebuffer(dev_handle, &fb_info, null, &self.framebuffer) != d.VK_SUCCESS)
            return error.CreateFramebufferFailed;

        // Shaders + pipeline layout (set 0 + 24-byte push constants).
        self.vert_module = try createModule(vk, dev_handle, shader.text_vert_spv);
        self.frag_module = try createModule(vk, dev_handle, shader.text_frag_spv);
        const push_range = d.VkPushConstantRange{
            .stageFlags = d.VK_SHADER_STAGE_VERTEX_BIT | d.VK_SHADER_STAGE_FRAGMENT_BIT,
            .offset = 0,
            .size = @sizeOf(PushConstants),
        };
        const pl_info = d.VkPipelineLayoutCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .setLayoutCount = 1,
            .pSetLayouts = @ptrCast(&self.desc_layout),
            .pushConstantRangeCount = 1,
            .pPushConstantRanges = @ptrCast(&push_range),
        };
        if (vk.vkCreatePipelineLayout(dev_handle, &pl_info, null, &self.pipeline_layout) != d.VK_SUCCESS)
            return error.CreatePipelineLayoutFailed;

        // Graphics pipeline with NO vertex inputs: primitives come from
        // the SSBO (binding 1) and corners from gl_VertexIndex.
        const stages = [_]d.VkPipelineShaderStageCreateInfo{
            .{
                .sType = d.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
                .pNext = null,
                .flags = 0,
                .stage = d.VK_SHADER_STAGE_VERTEX_BIT,
                .module = self.vert_module,
                .pName = &"main"[0],
                .pSpecializationInfo = null,
            },
            .{
                .sType = d.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
                .pNext = null,
                .flags = 0,
                .stage = d.VK_SHADER_STAGE_FRAGMENT_BIT,
                .module = self.frag_module,
                .pName = &"main"[0],
                .pSpecializationInfo = null,
            },
        };
        const vi = d.VkPipelineVertexInputStateCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .vertexBindingDescriptionCount = 0,
            .pVertexBindingDescriptions = null,
            .vertexAttributeDescriptionCount = 0,
            .pVertexAttributeDescriptions = null,
        };
        const ia = d.VkPipelineInputAssemblyStateCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .topology = d.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
            .primitiveRestartEnable = 0,
        };
        const viewport = d.VkViewport{ .x = 0, .y = 0, .width = @floatFromInt(width), .height = @floatFromInt(height), .minDepth = 0, .maxDepth = 1 };
        const scissor = d.VkRect2D{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = width, .height = height } };
        const vps = d.VkPipelineViewportStateCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .viewportCount = 1,
            .pViewports = @ptrCast(&viewport),
            .scissorCount = 1,
            .pScissors = @ptrCast(&scissor),
        };
        const rs = d.VkPipelineRasterizationStateCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .depthClampEnable = 0,
            .rasterizerDiscardEnable = 0,
            .polygonMode = d.VK_POLYGON_MODE_FILL,
            .cullMode = d.VK_CULL_MODE_NONE,
            .frontFace = d.VK_FRONT_FACE_COUNTER_CLOCKWISE,
            .depthBiasEnable = 0,
            .depthBiasConstantFactor = 0,
            .depthBiasClamp = 0,
            .depthBiasSlopeFactor = 0,
            .lineWidth = 1.0,
        };
        const ms = d.VkPipelineMultisampleStateCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .rasterizationSamples = d.VK_SAMPLE_COUNT_1_BIT,
            .sampleShadingEnable = 0,
            .minSampleShading = 0,
            .pSampleMask = null,
            .alphaToCoverageEnable = 0,
            .alphaToOneEnable = 0,
        };
        const cba = d.VkPipelineColorBlendAttachmentState{
            .blendEnable = 1,
            .srcColorBlendFactor = 6, // VK_BLEND_FACTOR_SRC_ALPHA
            .dstColorBlendFactor = 7, // VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
            .colorBlendOp = 0, // VK_BLEND_OP_ADD
            .srcAlphaBlendFactor = 1, // VK_BLEND_FACTOR_ONE
            .dstAlphaBlendFactor = 7, // VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
            .alphaBlendOp = 0,
            .colorWriteMask = d.VK_COLOR_COMPONENT_R_BIT | d.VK_COLOR_COMPONENT_G_BIT | d.VK_COLOR_COMPONENT_B_BIT | d.VK_COLOR_COMPONENT_A_BIT,
        };
        const cbs = d.VkPipelineColorBlendStateCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .logicOpEnable = 0,
            .logicOp = 0,
            .attachmentCount = 1,
            .pAttachments = @ptrCast(&cba),
            .blendConstants = .{ 0, 0, 0, 0 },
        };
        const gp_info = d.VkGraphicsPipelineCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = null,
            .flags = 0,
            .stageCount = 2,
            .pStages = &stages,
            .pVertexInputState = &vi,
            .pInputAssemblyState = &ia,
            .pTessellationState = null,
            .pViewportState = &vps,
            .pRasterizationState = &rs,
            .pMultisampleState = &ms,
            .pDepthStencilState = null,
            .pColorBlendState = &cbs,
            .pDynamicState = null,
            .layout = self.pipeline_layout,
            .renderPass = self.render_pass,
            .subpass = 0,
            .basePipelineHandle = null,
            .basePipelineIndex = -1,
        };
        if (vk.vkCreateGraphicsPipelines(dev_handle, null, 1, &gp_info, null, &self.pipeline) != d.VK_SUCCESS)
            return error.CreateGraphicsPipelineFailed;

        // Command pool + per-slot command buffers + fences (ring).
        const pool_info = d.VkCommandPoolCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .pNext = null,
            .flags = d.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
            .queueFamilyIndex = family,
        };
        if (vk.vkCreateCommandPool(dev_handle, &pool_info, null, &self.pool) != d.VK_SUCCESS)
            return error.CreateCommandPoolFailed;
        const cmd_alloc = d.VkCommandBufferAllocateInfo{
            .sType = d.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .pNext = null,
            .commandPool = self.pool,
            .level = d.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = FRAMES_IN_FLIGHT,
        };
        if (vk.vkAllocateCommandBuffers(dev_handle, &cmd_alloc, @ptrCast(&self.cmd_ring)) != d.VK_SUCCESS)
            return error.AllocateCommandBuffersFailed;
        const fence_info = d.VkFenceCreateInfo{
            .sType = d.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,
            .pNext = null,
            .flags = d.VK_FENCE_CREATE_SIGNALED_BIT,
        };
        for (0..FRAMES_IN_FLIGHT) |slot| {
            if (vk.vkCreateFence(dev_handle, &fence_info, null, &self.fence_ring[slot]) != d.VK_SUCCESS)
                return error.CreateFenceFailed;
        }

        // Persistent per-slot atlas staging (reused; see queueAtlasUpload).
        for (0..FRAMES_IN_FLIGHT) |slot| {
            const astage = try makeHostBuffer(vk, dev, @as(u64, atlas_w) * atlas_h, d.VK_BUFFER_USAGE_TRANSFER_SRC_BIT);
            self.atlas_stage[slot] = astage[0];
            self.atlas_stage_mem[slot] = astage[1];
            self.atlas_stage_mapped[slot] = astage[2];
        }

        self.dump_frame = std.c.getenv("PHANTOM_DUMP_FRAME") != null;

        // Timestamp queries: best-effort. A driver reporting period == 0
        // (or lavapipe-style software ICDs without usable ticks) simply
        // leaves lastGpuUs() null; rendering is unaffected.
        var phys_props: d.VkPhysicalDeviceProperties = undefined;
        vk.vkGetPhysicalDeviceProperties(dev.physical, &phys_props);
        const period = d.timestampPeriodNs(&phys_props);
        if (period > 0) {
            const qp_info = d.VkQueryPoolCreateInfo{
                .sType = d.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
                .pNext = null,
                .flags = 0,
                .queryType = d.VK_QUERY_TYPE_TIMESTAMP,
                .queryCount = 2,
            };
            self.timestamp_period_ns = period;
            for (0..FRAMES_IN_FLIGHT) |slot| {
                var qp: d.VkQueryPool = undefined;
                if (vk.vkCreateQueryPool(dev_handle, &qp_info, null, &qp) == d.VK_SUCCESS) {
                    self.query_pools[slot] = qp;
                }
            }
        }

        return self;
    }

    /// Destroy all device-child objects before the device and instance.
    /// Used on resize and on the final teardown path.
    pub fn deinitSoft(self: *GpuText, vk: *Vulkan, dev: *const Device) void {
        const h = dev.device;
        for (0..FRAMES_IN_FLIGHT) |slot| {
            if (self.query_pools[slot]) |qp| vk.vkDestroyQueryPool(h, qp, null);
            vk.vkDestroyBuffer(h, self.atlas_stage[slot], null);
            vk.vkFreeMemory(h, self.atlas_stage_mem[slot], null);
            vk.vkDestroyFence(h, self.fence_ring[slot], null);
            vk.vkDestroyBuffer(h, self.ssbo[slot], null);
            vk.vkFreeMemory(h, self.ssbo_mem[slot], null);
        }
        vk.vkDestroyCommandPool(h, self.pool, null);
        vk.vkDestroyPipeline(h, self.pipeline, null);
        vk.vkDestroyPipelineLayout(h, self.pipeline_layout, null);
        vk.vkDestroyFramebuffer(h, self.framebuffer, null);
        vk.vkDestroyRenderPass(h, self.render_pass, null);
        vk.vkDestroyShaderModule(h, self.vert_module, null);
        vk.vkDestroyShaderModule(h, self.frag_module, null);
        vk.vkDestroyDescriptorPool(h, self.desc_pool, null);
        vk.vkDestroyDescriptorSetLayout(h, self.desc_layout, null);
        vk.vkDestroySampler(h, self.sampler, null);
        vk.vkDestroyImageView(h, self.atlas_view, null);
        vk.vkDestroyImage(h, self.atlas_image, null);
        vk.vkFreeMemory(h, self.atlas_mem, null);
        vk.vkDestroyImageView(h, self.image_view, null);
        vk.vkDestroyImage(h, self.image, null);
        vk.vkFreeMemory(h, self.image_mem, null);
        vk.vkDestroyBuffer(h, self.buffer, null);
        vk.vkFreeMemory(h, self.buffer_mem, null);
    }

    /// Host-visible frame bytes, BGRA order == wl_shm ARGB8888 on little-endian.
    pub fn pixels(self: *const GpuText) []const u8 {
        const len = @as(usize, self.width) * self.height * 4;
        return self.mapped[0..len];
    }

    fn submitAndWait(self: *GpuText, vk: *Vulkan, dev: *const Device, cmd: d.VkCommandBuffer, fence: d.VkFence) !void {
        _ = self;
        const dev_handle = dev.device;
        const cmds = [_]d.VkCommandBuffer{cmd};
        const submit_info = d.VkSubmitInfo{
            .sType = d.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .pNext = null,
            .waitSemaphoreCount = 0,
            .pWaitSemaphores = null,
            .pWaitDstStageMask = null,
            .commandBufferCount = 1,
            .pCommandBuffers = @ptrCast(&cmds),
            .signalSemaphoreCount = 0,
            .pSignalSemaphores = null,
        };
        if (vk.vkQueueSubmit(dev.queue, 1, &submit_info, fence) != d.VK_SUCCESS)
            return error.QueueSubmitFailed;
        if (vk.vkWaitForFences(dev_handle, 1, @ptrCast(&fence), d.VK_TRUE, std.math.maxInt(u64)) != d.VK_SUCCESS)
            return error.WaitFenceFailed;
    }

    fn readLastGpuUs(self: *GpuText, vk: *Vulkan, dev: *const Device, slot: usize) void {
        const qp = self.query_pools[slot] orelse return;
        if (self.timestamp_period_ns <= 0) return;
        if (!self.timestamps_pending[slot]) return;
        // Callers invoke this only after waiting the slot fence of the
        // batch that wrote the pair, so results are available (no WAIT).
        var ticks: [2]u64 = .{ 0, 0 };
        const rc = vk.vkGetQueryPoolResults(dev.device, qp, 0, 2, @sizeOf([2]u64), @ptrCast(&ticks), @sizeOf(u64), d.VK_QUERY_RESULT_64_BIT);
        if (rc != d.VK_SUCCESS) return;
        self.timestamps_pending[slot] = false;
        if (ticks[1] < ticks[0]) return;
        self.last_gpu_us = @as(f64, @floatFromInt(ticks[1] - ticks[0])) * @as(f64, self.timestamp_period_ns) / 1000.0;
    }

    /// Record the query reset inside the current command buffer (must be
    /// called after vkBeginCommandBuffer). The in-command form is used
    /// because lavapipe's host vkResetQueryPool dispatch is null.
    fn resetTimestamps(self: *GpuText, vk: *Vulkan, cmd: d.VkCommandBuffer, slot: usize) void {
        if (self.query_pools[slot]) |qp| vk.vkCmdResetQueryPool(cmd, qp, 0, 2);
    }

    fn writeTimestamp(self: *GpuText, vk: *Vulkan, cmd: d.VkCommandBuffer, slot: usize, index: u32, stage: u32) void {
        const qp = self.query_pools[slot] orelse return;
        vk.vkCmdWriteTimestamp(cmd, stage, qp, index);
    }

    /// Ring slot the next submitted frame will use.
    fn nextSlot(self: *const GpuText) usize {
        return @intCast(self.ring_index % FRAMES_IN_FLIGHT);
    }

    /// Queue an atlas upload to be recorded at the start of the next
    /// frame's command buffer (before the render pass) — no separate
    /// submitAndWait stall. Only rows [y0, y1) are copied (dirty region);
    /// y1 <= y0 means the full atlas. The rows are staged into the next
    /// ring slot's persistent staging buffer after that slot's fence is
    /// waited, so an in-flight frame using the same slot can never be
    /// overwritten. Repeated queues before a frame coalesce (union).
    pub fn queueAtlasUpload(self: *GpuText, vk: *Vulkan, dev: *const Device, data: []const u8, y0_in: u32, y1_in: u32) !void {
        const dev_handle = dev.device;
        std.debug.assert(data.len == @as(usize, self.atlas_w) * self.atlas_h);
        const slot = self.nextSlot();
        if (vk.vkWaitForFences(dev_handle, 1, @ptrCast(&self.fence_ring[slot]), d.VK_TRUE, std.math.maxInt(u64)) != d.VK_SUCCESS)
            return error.WaitFenceFailed;
        var y0 = y0_in;
        var y1 = y1_in;
        if (y1 <= y0 or y1 > self.atlas_h) {
            y0 = 0;
            y1 = self.atlas_h;
        }
        if (self.atlas_pending) {
            y0 = @min(y0, self.atlas_pending_y0);
            y1 = @max(y1, self.atlas_pending_y1);
        }
        const w: usize = self.atlas_w;
        @memcpy(self.atlas_stage_mapped[slot][@as(usize, y0) * w .. @as(usize, y1) * w], data[@as(usize, y0) * w .. @as(usize, y1) * w]);
        self.atlas_pending = true;
        self.atlas_pending_y0 = y0;
        self.atlas_pending_y1 = y1;
    }

    /// Record the queued atlas upload (barriers + dirty-region
    /// vkCmdCopyBufferToImage) into `cmd` before the render pass.
    fn recordAtlasUpload(self: *GpuText, vk: *Vulkan, cmd: d.VkCommandBuffer, slot: usize) void {
        if (!self.atlas_pending) return;
        const y0 = self.atlas_pending_y0;
        const y1 = self.atlas_pending_y1;
        const subrange = d.VkImageSubresourceRange{
            .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
            .baseMipLevel = 0,
            .levelCount = 1,
            .baseArrayLayer = 0,
            .layerCount = 1,
        };
        const b1 = d.VkImageMemoryBarrier{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
            .pNext = null,
            .srcAccessMask = if (self.atlas_layout == d.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL) d.VK_ACCESS_SHADER_READ_BIT else 0,
            .dstAccessMask = d.VK_ACCESS_TRANSFER_WRITE_BIT,
            .oldLayout = self.atlas_layout,
            .newLayout = d.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            .srcQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
            .image = self.atlas_image,
            .subresourceRange = subrange,
        };
        // Re-uploads read the atlas from the fragment shader, so the source
        // stage must be FRAGMENT (TOP_OF_PIPE supports no access types;
        // validation VUID-02819). First upload has no prior access.
        const b1_src_stage: u32 = if (self.atlas_layout == d.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
            d.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT
        else
            d.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT;
        vk.vkCmdPipelineBarrier(cmd, b1_src_stage, d.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, null, 0, null, 1, @ptrCast(&b1));
        const region_h = y1 - y0;
        const copy = d.VkBufferImageCopy{
            .bufferOffset = @as(u64, y0) * self.atlas_w,
            .bufferRowLength = self.atlas_w,
            .bufferImageHeight = region_h,
            .imageSubresource = .{
                .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
                .mipLevel = 0,
                .baseArrayLayer = 0,
                .layerCount = 1,
            },
            .imageOffset = .{ .x = 0, .y = @intCast(y0), .z = 0 },
            .imageExtent = .{ .width = self.atlas_w, .height = region_h, .depth = 1 },
        };
        vk.vkCmdCopyBufferToImage(cmd, self.atlas_stage[slot], self.atlas_image, d.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, @ptrCast(&copy));
        const b2 = d.VkImageMemoryBarrier{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
            .pNext = null,
            .srcAccessMask = d.VK_ACCESS_TRANSFER_WRITE_BIT,
            .dstAccessMask = d.VK_ACCESS_SHADER_READ_BIT,
            .oldLayout = d.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            .newLayout = d.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            .srcQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
            .image = self.atlas_image,
            .subresourceRange = subrange,
        };
        vk.vkCmdPipelineBarrier(cmd, d.VK_PIPELINE_STAGE_TRANSFER_BIT, d.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, 0, 0, null, 0, null, 1, @ptrCast(&b2));
        self.atlas_layout = d.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
        self.atlas_pending = false;
    }

    /// Compatibility wrapper: queue a full-atlas upload for the next frame.
    pub fn uploadAtlas(self: *GpuText, vk: *Vulkan, dev: *const Device, data: []const u8) !void {
        try self.queueAtlasUpload(vk, dev, data, 0, 0);
    }

    /// Write one Primitive per quad into the slot SSBO. Callers must have
    /// waited the slot fence first (the GPU may still read the SSBO).
    /// Returns the primitive count (instances for the single draw).
    fn fillPrimitives(self: *GpuText, slot: usize, quads: []const Quad) !usize {
        if (quads.len > MAX_QUADS) return error.TooManyQuads;
        const prims = @as([*]Primitive, @ptrCast(@alignCast(self.ssbo_mapped[slot])))[0..quads.len];
        const fw: f32 = @floatFromInt(self.width);
        const fh: f32 = @floatFromInt(self.height);
        for (quads, 0..) |q, i| {
            prims[i] = .{
                .rect = .{ q.x, q.y, q.w, q.h },
                .uv = .{ q.u0, q.v0, q.u1, q.v1 },
                .color = q.color,
                .aux1 = q.aux1,
                .aux2 = q.aux2,
                // No UI clip stack yet (see recordCommand callers): every
                // primitive carries the full frame as its clip rect. The
                // shader enforces it per-fragment, so a future clip stack
                // needs no batching changes.
                .clip = .{ 0, 0, fw, fh },
            };
        }
        return quads.len;
    }

    /// Record the shared barrier+renderpass+draw sequence into `cmd`.
    /// barrier_image: attachment image to transition UNDEFINED->COLOR_ATTACHMENT_OPTIMAL
    /// (offscreen self.image or the swapchain image). The draw is the single
    /// instanced mega-draw: 6 generated corners x `n_prims` SSBO instances.
    fn recordCommand(self: *GpuText, vk: *Vulkan, cmd: d.VkCommandBuffer, slot: usize, barrier_image: d.VkImage, render_pass: d.VkRenderPass, framebuffer: d.VkFramebuffer, n_prims: usize, dump_copy: bool, dump_final_layout: u32) void {
        const subrange = d.VkImageSubresourceRange{
            .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
            .baseMipLevel = 0,
            .levelCount = 1,
            .baseArrayLayer = 0,
            .layerCount = 1,
        };
        const barrier1 = d.VkImageMemoryBarrier{
            .sType = d.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
            .pNext = null,
            .srcAccessMask = 0,
            .dstAccessMask = d.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
            .oldLayout = d.VK_IMAGE_LAYOUT_UNDEFINED,
            .newLayout = d.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            .srcQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
            .dstQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
            .image = barrier_image,
            .subresourceRange = subrange,
        };
        vk.vkCmdPipelineBarrier(cmd, d.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, d.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, 0, null, 0, null, 1, @ptrCast(&barrier1));

        // Clear in BGRA order (R8G8B8A8 attachment channels get B,G,R,A) so the
        // host copy is directly wl_shm ARGB8888: void #04060B -> bytes 0B 06 04 FF.
        const clear = d.VkClearValue{ .color = .{ 11.0 / 255.0, 6.0 / 255.0, 4.0 / 255.0, 1.0 } };
        const rp_begin = d.VkRenderPassBeginInfo{
            .sType = d.VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO,
            .pNext = null,
            .renderPass = render_pass,
            .framebuffer = framebuffer,
            .renderArea = .{ .offset = .{ .x = 0, .y = 0 }, .extent = .{ .width = self.width, .height = self.height } },
            .clearValueCount = 1,
            .pClearValues = @ptrCast(&clear),
        };
        vk.vkCmdBeginRenderPass(cmd, &rp_begin, 0);
        vk.vkCmdBindPipeline(cmd, d.VK_PIPELINE_BIND_POINT_GRAPHICS, self.pipeline);
        vk.vkCmdBindDescriptorSets(cmd, d.VK_PIPELINE_BIND_POINT_GRAPHICS, self.pipeline_layout, 0, 1, @ptrCast(&self.desc_sets[slot]), 0, null);
        const pc = PushConstants{
            .extent = .{ @floatFromInt(self.width), @floatFromInt(self.height), 0, 0 },
        };
        vk.vkCmdPushConstants(cmd, self.pipeline_layout, d.VK_SHADER_STAGE_VERTEX_BIT | d.VK_SHADER_STAGE_FRAGMENT_BIT, 0, @sizeOf(PushConstants), @ptrCast(&pc));
        if (n_prims > 0) vk.vkCmdDraw(cmd, 6, @intCast(n_prims), 0, 0);
        vk.vkCmdEndRenderPass(cmd);

        if (dump_copy) {
            const subrange2 = d.VkImageSubresourceRange{
                .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
                .baseMipLevel = 0,
                .levelCount = 1,
                .baseArrayLayer = 0,
                .layerCount = 1,
            };
            const barrier2 = d.VkImageMemoryBarrier{
                .sType = d.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                .pNext = null,
                .srcAccessMask = d.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
                .dstAccessMask = d.VK_ACCESS_TRANSFER_READ_BIT,
                .oldLayout = dump_final_layout,
                .newLayout = d.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                .srcQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
                .dstQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
                .image = barrier_image,
                .subresourceRange = subrange2,
            };
            vk.vkCmdPipelineBarrier(cmd, d.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, d.VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, null, 0, null, 1, @ptrCast(&barrier2));
            const copy = d.VkBufferImageCopy{
                .bufferOffset = 0,
                .bufferRowLength = 0,
                .bufferImageHeight = 0,
                .imageSubresource = .{
                    .aspectMask = d.VK_IMAGE_ASPECT_COLOR_BIT,
                    .mipLevel = 0,
                    .baseArrayLayer = 0,
                    .layerCount = 1,
                },
                .imageOffset = .{ .x = 0, .y = 0, .z = 0 },
                .imageExtent = .{ .width = self.width, .height = self.height, .depth = 1 },
            };
            vk.vkCmdCopyImageToBuffer(cmd, barrier_image, d.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, self.buffer, 1, @ptrCast(&copy));
            if (dump_final_layout != d.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL) {
                // Presentation requires its own layout even after a readback.
                // Transfer reads must finish before the image is presented.
                const present_barrier = d.VkImageMemoryBarrier{
                    .sType = d.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
                    .pNext = null,
                    .srcAccessMask = d.VK_ACCESS_TRANSFER_READ_BIT,
                    .dstAccessMask = 0,
                    .oldLayout = d.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                    .newLayout = dump_final_layout,
                    .srcQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
                    .dstQueueFamilyIndex = d.VK_QUEUE_FAMILY_IGNORED,
                    .image = barrier_image,
                    .subresourceRange = subrange2,
                };
                vk.vkCmdPipelineBarrier(cmd, d.VK_PIPELINE_STAGE_TRANSFER_BIT, d.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, null, 0, null, 1, @ptrCast(&present_barrier));
            }
        }
    }

    /// Copy primitives into a slot SSBO (Primitive-direct producers that
    /// already built the flat GPU array; see RenderBackend). Callers must
    /// have waited the slot fence first.
    fn copyPrimitives(self: *GpuText, slot: usize, prims: []const Primitive) !usize {
        if (prims.len > MAX_QUADS) return error.TooManyQuads;
        const dst = self.ssbo_mapped[slot][0 .. prims.len * @sizeOf(Primitive)];
        @memcpy(dst, std.mem.sliceAsBytes(prims));
        return prims.len;
    }

    const FillFn = *const fn (ctx: *anyopaque, gt: *GpuText, slot: usize) anyerror!usize;

    fn fillQuads(ctx: *anyopaque, gt: *GpuText, slot: usize) anyerror!usize {
        const q: *const []const Quad = @ptrCast(@alignCast(ctx));
        return gt.fillPrimitives(slot, q.*);
    }

    fn fillPrims(ctx: *anyopaque, gt: *GpuText, slot: usize) anyerror!usize {
        const p: *const []const Primitive = @ptrCast(@alignCast(ctx));
        return gt.copyPrimitives(slot, p.*);
    }

    /// WSI path: acquire a swapchain image, render into it, present it.
    /// No readback, no wl_shm copy, no BARRIER-to-TRANSFER; the render pass's
    /// finalLayout is PRESENT_SRC_KHR.
    fn submitPresent(self: *GpuText, vk: *Vulkan, dev: *const Device, swap: *swapchain_mod.Swapchain, fill: FillFn, ctx: *anyopaque) !void {
        const dev_handle = dev.device;
        const slot = self.nextSlot();
        const cmd = self.cmd_ring[slot];
        const fence = &self.fence_ring[slot];
        // Wait BEFORE writing this slot's SSBO/staging: the submission from
        // FRAMES_IN_FLIGHT frames ago may still be reading them.
        if (vk.vkWaitForFences(dev_handle, 1, @ptrCast(fence), d.VK_TRUE, std.math.maxInt(u64)) != d.VK_SUCCESS)
            return error.WaitFenceFailed;
        self.readLastGpuUs(vk, dev, slot);
        if (vk.vkResetFences(dev_handle, 1, @ptrCast(fence)) != d.VK_SUCCESS)
            return error.ResetFenceFailed;
        const n_prims = try fill(ctx, self, slot);

        const frame = swap.frame_index % swapchain_mod.VK_MAX_FRAMES_IN_FLIGHT;

        const image_index = try swap.acquire(vk, dev);
        const sc_image = swap.images[image_index];
        const sc_framebuffer = swap.framebuffers[image_index];

        const begin_info = d.VkCommandBufferBeginInfo{
            .sType = d.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .pNext = null,
            .flags = d.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
            .pInheritanceInfo = null,
        };
        if (vk.vkBeginCommandBuffer(cmd, &begin_info) != d.VK_SUCCESS)
            return error.BeginCommandBufferFailed;
        self.resetTimestamps(vk, cmd, slot);
        self.writeTimestamp(vk, cmd, slot, 0, d.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT);
        self.recordAtlasUpload(vk, cmd, slot);
        self.recordCommand(vk, cmd, slot, sc_image, swap.render_pass, sc_framebuffer, n_prims, self.dump_frame, d.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
        self.writeTimestamp(vk, cmd, slot, 1, d.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT);
        if (vk.vkEndCommandBuffer(cmd) != d.VK_SUCCESS)
            return error.EndCommandBufferFailed;

        const cmds = [_]d.VkCommandBuffer{cmd};
        const wait_sems = [_]d.VkSemaphore{swap.acquire_sem[frame]};
        const signal_sems = [_]d.VkSemaphore{swap.render_sem[frame]};
        const wait_stages = [_]u32{d.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT};
        const submit_info = d.VkSubmitInfo{
            .sType = d.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .pNext = null,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &wait_sems,
            .pWaitDstStageMask = &wait_stages,
            .commandBufferCount = 1,
            .pCommandBuffers = @ptrCast(&cmds),
            .signalSemaphoreCount = 1,
            .pSignalSemaphores = &signal_sems,
        };
        if (vk.vkQueueSubmit(dev.queue, 1, &submit_info, self.fence_ring[slot]) != d.VK_SUCCESS)
            return error.QueueSubmitFailed;
        self.timestamps_pending[slot] = self.query_pools[slot] != null;
        self.ring_index += 1;

        if (self.dump_frame) {
            if (vk.vkWaitForFences(dev_handle, 1, @ptrCast(fence), d.VK_TRUE, std.math.maxInt(u64)) != d.VK_SUCCESS)
                return error.WaitFenceFailed;
            self.readLastGpuUs(vk, dev, slot);
        }

        try swap.present(vk, dev, image_index);
    }

    /// WSI submission from CPU quads (the runtime's path).
    pub fn renderPresent(self: *GpuText, vk: *Vulkan, dev: *const Device, quads: []const Quad, swap: *swapchain_mod.Swapchain) !void {
        var q = quads;
        try self.submitPresent(vk, dev, swap, &fillQuads, @ptrCast(&q));
    }

    /// WSI submission from a flat Primitive slice (RenderBackend path).
    pub fn renderPresentPrimitives(self: *GpuText, vk: *Vulkan, dev: *const Device, prims: []const Primitive, swap: *swapchain_mod.Swapchain) !void {
        var p = prims;
        try self.submitPresent(vk, dev, swap, &fillPrims, @ptrCast(&p));
    }

    fn submitOffscreen(self: *GpuText, vk: *Vulkan, dev: *const Device, fill: FillFn, ctx: *anyopaque) !void {
        const dev_handle = dev.device;
        const slot = self.nextSlot();
        const cmd = self.cmd_ring[slot];
        const fence = &self.fence_ring[slot];

        // Wait before writing this slot's SSBO (same race as renderPresent).
        if (vk.vkWaitForFences(dev_handle, 1, @ptrCast(fence), d.VK_TRUE, std.math.maxInt(u64)) != d.VK_SUCCESS)
            return error.WaitFenceFailed;
        self.readLastGpuUs(vk, dev, slot);
        if (vk.vkResetFences(dev_handle, 1, @ptrCast(fence)) != d.VK_SUCCESS)
            return error.ResetFenceFailed;
        const n_prims = try fill(ctx, self, slot);

        const begin_info = d.VkCommandBufferBeginInfo{
            .sType = d.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .pNext = null,
            .flags = d.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
            .pInheritanceInfo = null,
        };
        if (vk.vkBeginCommandBuffer(cmd, &begin_info) != d.VK_SUCCESS)
            return error.BeginCommandBufferFailed;

        self.resetTimestamps(vk, cmd, slot);
        self.writeTimestamp(vk, cmd, slot, 0, d.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT);
        self.recordAtlasUpload(vk, cmd, slot);
        self.recordCommand(vk, cmd, slot, self.image, self.render_pass, self.framebuffer, n_prims, true, d.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
        self.writeTimestamp(vk, cmd, slot, 1, d.VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT);

        if (vk.vkEndCommandBuffer(cmd) != d.VK_SUCCESS)
            return error.EndCommandBufferFailed;
        self.timestamps_pending[slot] = self.query_pools[slot] != null;
        try self.submitAndWait(vk, dev, cmd, self.fence_ring[slot]);
        self.readLastGpuUs(vk, dev, slot);
        self.ring_index += 1;
    }

    /// Offscreen submission from CPU quads (tests / readback path).
    pub fn render(self: *GpuText, vk: *Vulkan, dev: *const Device, quads: []const Quad) !void {
        var q = quads;
        try self.submitOffscreen(vk, dev, &fillQuads, @ptrCast(&q));
    }

    /// Offscreen submission from a flat Primitive slice (RenderBackend).
    pub fn renderPrimitives(self: *GpuText, vk: *Vulkan, dev: *const Device, prims: []const Primitive) !void {
        var p = prims;
        try self.submitOffscreen(vk, dev, &fillPrims, @ptrCast(&p));
    }
};

test "Primitive SSBO layout matches std430 shader struct" {
    // Six vec4s, 96 bytes, no padding (text.vert Primitive / std430).
    try std.testing.expectEqual(@as(usize, 96), @sizeOf(Primitive));
    try std.testing.expectEqual(@as(usize, 0), @offsetOf(Primitive, "rect"));
    try std.testing.expectEqual(@as(usize, 16), @offsetOf(Primitive, "uv"));
    try std.testing.expectEqual(@as(usize, 32), @offsetOf(Primitive, "color"));
    try std.testing.expectEqual(@as(usize, 48), @offsetOf(Primitive, "aux1"));
    try std.testing.expectEqual(@as(usize, 64), @offsetOf(Primitive, "aux2"));
    try std.testing.expectEqual(@as(usize, 80), @offsetOf(Primitive, "clip"));
    // Zig aligns [4]f32 arrays to 4; std430 vec4 offsets above are what
    // must match (every field lands on a 16-byte boundary, size 96).
    try std.testing.expectEqual(@as(usize, 2), FRAMES_IN_FLIGHT);
}
