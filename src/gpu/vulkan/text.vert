#version 450

// Flat instanced mega-shader vertex stage: one Primitive per instance in a
// storage buffer (std430, 96 bytes: rect, uv, color, aux1, aux2, clip — all
// vec4). Quad corners are generated here from gl_VertexIndex (0..6) so the
// CPU uploads one primitive per quad instead of six 64-byte vertices
// (384 bytes/quad). The whole frame is a single draw:
//   vkCmdDraw(cmd, 6, primitive_count, 0, 0)
// with gl_InstanceIndex selecting the primitive. Per-primitive clipping is
// applied in the fragment shader (see text.frag), so nested clips and
// scrolling never split the batch.
struct Primitive {
    vec4 rect;   // x, y, w, h in device pixels
    vec4 uv;     // u0, v0, u1, v1 into the atlas (2,2,2,2 sentinel = SDF rect)
    vec4 color;  // straight-alpha RGBA
    vec4 aux1;   // SDF rect: center.xy, half-size.xy
    vec4 aux2;   // SDF rect: radius, blur, shadow_alpha, drop_y
    vec4 clip;   // clip.x, clip.y, clip.x+clip.w, clip.y+clip.h in device px
};

layout(set = 0, binding = 1, std430) readonly buffer PrimitiveBuffer {
    Primitive prims[];
} buf;

layout(push_constant) uniform PC {
    vec4 extent;   // framebuffer width, height in pixels (xy used)
} pc;

layout(location = 0) out vec2 uv;
layout(location = 1) out vec4 color;
layout(location = 2) out vec4 aux1;
layout(location = 3) out vec4 aux2;
layout(location = 4) out vec4 clip;

void main() {
    Primitive p = buf.prims[gl_InstanceIndex];
    // Two triangles: (0,0) (1,0) (1,1) / (0,0) (1,1) (0,1).
    int vi = gl_VertexIndex;
    float cx = (vi == 1 || vi == 2 || vi == 4) ? 1.0 : 0.0;
    float cy = (vi == 2 || vi == 4 || vi == 5) ? 1.0 : 0.0;
    vec2 corner = vec2(cx, cy);
    vec2 pos = p.rect.xy + corner * p.rect.zw;
    uv = mix(p.uv.xy, p.uv.zw, corner);
    color = p.color;
    aux1 = p.aux1;
    aux2 = p.aux2;
    clip = p.clip;
    // Pixel coordinates are transformed to normalized device coordinates.
    vec2 ndc = vec2(pos.x / pc.extent.x * 2.0 - 1.0,
                    pos.y / pc.extent.y * 2.0 - 1.0);
    gl_Position = vec4(ndc, 0.0, 1.0);
}
