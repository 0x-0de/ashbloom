#version 450
layout(location = 0) in int draw_mode;
layout(location = 1) in vec4 bounds;
layout(location = 2) in vec4 slice;
layout(location = 3) in vec4 col;

layout(location = 0) out int f_draw_mode;
layout(location = 1) out vec2 f_pos;
layout(location = 2) out vec2 f_pos_t;
layout(location = 3) out vec4 f_slice;
layout(location = 4) out vec4 f_col;

vec2 positions[6] = vec2[]
(
	vec2(0, 0),
	vec2(1, 0),
	vec2(1, 1),
	vec2(0, 0),
	vec2(1, 1),
	vec2(0, 1)
);

layout(binding = 0) uniform Projection
{
	mat4 projection;
} proj;

void main()
{
	vec2 cur_pos = positions[gl_VertexIndex];

	f_pos = cur_pos;
	f_pos_t = f_pos * bounds.zw + bounds.xy;
	f_draw_mode = draw_mode;
	f_slice = slice;
	f_col = col;

	gl_Position = proj.projection * vec4(f_pos_t, 0, 1);
}
