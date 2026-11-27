#version 450
layout(location = 0) in vec2 pos;
layout(location = 1) in float scl;
layout(location = 2) in vec3 col;

layout(location = 0) out vec2 f_pos;
layout(location = 1) out vec3 f_col;

vec2 quad_positions[6] = vec2[]
(
	vec2(-1, -1),
	vec2(1, -1),
	vec2(-1, 1),
	vec2(-1, 1),
	vec2(1, -1),
	vec2(1, 1)
);

layout(binding = 0) uniform Projection
{
	mat4 projection;
} proj;

void main()
{
	f_pos = quad_positions[gl_VertexIndex];
	f_col = col;
	gl_Position = proj.projection * vec4(f_pos * scl + pos, 0, 1);
}
