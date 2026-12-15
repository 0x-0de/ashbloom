#version 450
layout(location = 0) out vec4 color;

layout(location = 0) flat in int f_draw_mode;
layout(location = 1) in vec2 f_pos;
layout(location = 2) in vec2 f_pos_t;
layout(location = 3) in vec4 f_slice;
layout(location = 4) in vec4 f_col;

layout(binding = 1) uniform sampler2D tex;

void main()
{
	if(f_slice.z != 0 && f_slice.w != 0)
	{
		float min_slice_x = f_slice.x;
		float min_slice_y = f_slice.y;

		float max_slice_x = f_slice.x + f_slice.z;
		float max_slice_y = f_slice.y + f_slice.w;

		if(!(f_pos_t.x >= min_slice_x && f_pos_t.x < max_slice_x && f_pos_t.y >= min_slice_y && f_pos_t.y < max_slice_y)) discard;
	}

	vec4 tex_pixel = texture(tex, f_pos * f_col.zw + f_col.xy);

	switch(f_draw_mode)
	{
		case 0:
			color = f_col;
			break;
		case 1:
			color = tex_pixel;
			break;
		case 2:
			color = tex_pixel;
			break;
	}
}
