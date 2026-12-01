#pragma header

uniform float iTime;

void main()
{
  vec2 uv = openfl_TextureCoordv.xy;
  float waveX = sin(uv.y * 90.0 + iTime * 4.5) * 0.003;
  float waveY = cos(uv.x * 90.0 + iTime * 4.5) * 0.003;

  gl_FragColor = flixel_texture2D(bitmap, clamp(uv + vec2(waveX, waveY), 0.0, 1.0));
}
