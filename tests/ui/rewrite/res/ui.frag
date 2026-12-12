#version 450
layout(location = 0) out vec4 color;

layout(location = 0) in vec2 f_pos;
layout(location = 1) in vec4 f_slice;
layout(location = 2) in vec4 f_col;

void main()
{
	if(f_slice.z != 0 && f_slice.w != 0)
	{
		float min_slice_x = f_slice.x;
		float min_slice_y = f_slice.y;

		float max_slice_x = f_slice.x + f_slice.z;
		float max_slice_y = f_slice.y + f_slice.w;

		if(!(f_pos.x >= min_slice_x && f_pos.x < max_slice_x && f_pos.y >= min_slice_y && f_pos.y < max_slice_y)) discard;
	}
	color = f_col;
}
