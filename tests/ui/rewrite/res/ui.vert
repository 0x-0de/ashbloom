#version 450
layout(location = 0) in vec4 bounds;
layout(location = 1) in vec4 col;

layout(location = 0) out vec4 f_col;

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
	f_col = col;

	gl_Position = proj.projection * vec4(cur_pos * bounds.zw + bounds.xy, 0, 1);
}
