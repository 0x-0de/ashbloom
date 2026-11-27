#version 450
layout(location = 0) out vec4 color;

layout(location = 0) in vec2 f_pos;
layout(location = 1) in vec3 f_col;

void main()
{
	float len = length(f_pos);
	float alpha = (len > 0.9) ? 1 : 0.25;
	if(len > 1) discard;
	
	color = vec4(f_col, alpha);
}
