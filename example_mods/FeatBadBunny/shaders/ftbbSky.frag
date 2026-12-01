#pragma header

uniform float iTime;

void main()
{
  gl_FragColor = flixel_texture2D(
    bitmap,
    vec2(
      openfl_TextureCoordv.x,
      fract(openfl_TextureCoordv.y + iTime * 0.05)
    )
  );
}
