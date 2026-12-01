#pragma header

#define round(a) floor(a + 0.5)
#define time iTime * 0.1
#define DAMP 1.5

uniform float iTime;

float rand2D( vec2 uv ) {
  return fract(sin(dot(uv.xy, vec2(12.9898,78.233))) * 43758.5453123);
}

vec3 rand3( vec2 uv ) {
  return vec3 ( rand2D(fract(uv) ), rand2D(fract(uv + vec2(0.1))), rand2D( fract(uv - vec2( 0.1 ) )) );
}

vec3 rand3r( float r, vec2 uv ) {
  return rand3( round(uv * r)/r );
}

void main()
{
  if (openfl_TextureCoordv.y < 0.4160475483)
  {
    gl_FragColor = vec4(0.0);
    return;
  }

  vec2 uv = openfl_TextureCoordv.xy;
  vec2 a = uv;

  uv.x += DAMP * 0.02 * sin( uv.x * 7.365225+ time *-3.274389);
  uv.y += DAMP * ( 1.-a.y )* 0.02 * cos( uv.y * -5. + time * 2.3142597644);

  uv.y += sin(iTime*3.0) * 0.005;
  uv.y += cos(uv.x * 10.0 + iTime * 4.5) * 0.006;

  uv.x = mix( uv.x, a.x, pow(2.0* abs(0.5- a.x),3.0));
  uv.y = mix( uv.y, a.y, pow(2.0* abs(0.5- a.y),3.0));

  vec3 te = rand3r(15., uv + vec2(iTime * 0.08) );
  vec3 t3 = rand3r(10., uv - vec2 (uv.y * cos(0.0344 * iTime), uv.x * sin(-.0453 * iTime) ) - vec2(iTime * 0.02454945) );

  uv.x = fract(uv.x + time * 0.5);
  uv = uv + te.xy * 0.003 - t3.yz * 0.005;
  uv.x = fract(uv.x);

  gl_FragColor = flixel_texture2D(bitmap, uv);
  gl_FragColor.rgb *= mix( vec3(1.), rand3r( 100.0, uv + te.xy * 0.003 - t3.yz * 0.005 + vec2(time)), 0.04);
}
