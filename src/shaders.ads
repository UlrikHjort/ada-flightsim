-- ***************************************************************************
--                      Ada Flight Simulator - Shaders
--
--           Copyright (C) 2026 By Ulrik Hørlyk Hjort
--
-- Permission is hereby granted, free of charge, to any person obtaining
-- a copy of this software and associated documentation files (the
-- "Software"), to deal in the Software without restriction, including
-- without limitation the rights to use, copy, modify, merge, publish,
-- distribute, sublicense, and/or sell copies of the Software, and to
-- permit persons to whom the Software is furnished to do so, subject to
-- the following conditions:
--
-- The above copyright notice and this permission notice shall be
-- included in all copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
-- EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
-- MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
-- NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
-- LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
-- OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
-- WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
-- ***************************************************************************

--  GLSL program helpers
with GL;      use GL;
with Math3D;

package Shaders is
   Shader_Error : exception;

   --  Attribute locations are bound in order: names separated by ','
   --  e.g. "a_pos,a_normal,a_uv" -> 0, 1, 2
   function Build (Vertex_Src, Fragment_Src, Attributes : String) return GLuint;

   function Loc (Program : GLuint; Name : String) return GLint;

   procedure Set (Program : GLuint; Name : String; M : Math3D.Mat4);
   procedure Set (Program : GLuint; Name : String; V : Float);
   procedure Set (Program : GLuint; Name : String; X, Y, Z : Float);
   procedure Set (Program : GLuint; Name : String; X, Y, Z, W : Float);
   procedure Set_Int (Program : GLuint; Name : String; V : Integer);

   --  by location (look it up once with Loc): for uniforms set many times per frame
   procedure Set (Location : GLint; M : Math3D.Mat4);
   procedure Set (Location : GLint; V : Float);
   procedure Set (Location : GLint; X, Y, Z : Float);

   --  Shared GLSL snippet: fog + haze colour, used by every world shader.
   --  Requires uniforms u_fog_color (vec3), u_fog_dist (float).
   Fog_GLSL : constant String :=
     "uniform vec3 u_fog_color; uniform float u_fog_dist;" & ASCII.LF &
     "vec3 apply_fog(vec3 c, float d) {" & ASCII.LF &
     "  float f = 1.0 - exp(-pow(d / u_fog_dist, 1.6) * 3.0);" & ASCII.LF &
     "  return mix(c, u_fog_color, clamp(f, 0.0, 1.0)); }" & ASCII.LF &
     --  the player's landing light on a surface point (camera-relative): add it to u_ambient
     "uniform vec3 u_land_pos; uniform vec3 u_land_dir; uniform float u_land_range; uniform float u_land_level;" &
     ASCII.LF &
     "vec3 land_light(vec3 w) { if (u_land_level <= 0.0) return vec3(0.0);" &
     " vec3 v = w - u_land_pos; float d = max(length(v), 0.1);" &
     " float spot = smoothstep(0.940, 0.992, dot(v, u_land_dir) / d); float r = u_land_range / d;" &
     " return vec3(1.0, 0.95, 0.84) * (u_land_level * spot * min(r * r, 1.0)); }" & ASCII.LF;

   --  Cloud noise shared by the cloud layers and the water reflections: integer hash
   --  (identical to Sky.H01 on the CPU), value noise and 5-octave fbm.
   Cloud_Noise_GLSL : constant String :=
     "float cloud_h01(ivec2 q) { uvec2 p = uvec2(q) * uvec2(1597334673u, 3812015801u);" &
     " uint n = (p.x ^ p.y) * 1597334673u; return float(n >> 8u) / 16777216.0; }" & ASCII.LF &
     "float cloud_noise(vec2 p) { vec2 fl = floor(p); ivec2 i = ivec2(fl); vec2 f = p - fl; f = f*f*(3.0-2.0*f);" &
     " return mix(mix(cloud_h01(i), cloud_h01(i+ivec2(1,0)), f.x), mix(cloud_h01(i+ivec2(0,1)), cloud_h01(i+ivec2(1,1)), f.x), f.y); }" &
     ASCII.LF &
     "float cloud_fbm(vec2 p) { float s = 0.0, a = 0.5; for (int i = 0; i < 5; i++) { s += a * cloud_noise(p);" &
     " p = p * 2.03 + vec2(17.1, 9.3); a *= 0.5; } return s / 0.96875; }" & ASCII.LF;

   --  Shared water shading (terrain sea pixels and OSM water polygons look the same).
   --  Requires Fog_GLSL first and uniforms u_sun, u_sun_color, u_ambient, u_zenith, u_time;
   --  declares u_cloud_offset, u_cloud_z, u_cloud_cover (lowest cloud layer, reflected).
   --  Set the water uniforms with Set_Water_Uniforms.
   --  wave: world-fixed metres (pattern repeats every 4096 m); world: camera-relative position.
   Water_GLSL : constant String :=
     Cloud_Noise_GLSL &
     "uniform vec3 u_zenith; uniform float u_time;" &
     " uniform vec2 u_cloud_offset; uniform float u_cloud_z; uniform float u_cloud_cover;" & ASCII.LF &
     "const float WTP = 6.2831853 / 4096.0;" & ASCII.LF &
     "vec2 wave_slope(vec2 p) { vec2 s = vec2(0.0);" &
     --  metres per pixel: waves shorter than ~2 pixels fade out instead of aliasing into rings
     "  float fw = max(length(dFdx(p)), length(dFdy(p)));" &
     "  vec4 k[6] = vec4[6](vec4(512.0, 128.0, 0.020, 0.9), vec4(-256.0, 384.0, 0.016, 1.3)," &
     "     vec4(640.0, -448.0, 0.012, 1.7), vec4(-1024.0, -896.0, 0.009, 2.3), vec4(1536.0, 640.0, 0.006, 2.9)," &
     "     vec4(-2048.0, 1792.0, 0.004, 3.7));" &
     "  for (int i = 0; i < 6; i++) { vec2 d = k[i].xy * WTP; float ph = dot(d, p) + u_time * k[i].w;" &
     "     float lambda = 6.2831853 / length(d);" &
     "     float keep = 1.0 - smoothstep(0.08 * lambda, 0.3 * lambda, fw);" &
     "     s += d * k[i].z / length(d) * cos(ph) * 3.5 * keep; } return s; }" & ASCII.LF &
     "vec3 water_color(vec2 wave, vec3 world) { float dist = length(world); vec3 view = -world / max(dist, 0.001);" &
     " vec2 sl = wave_slope(wave) * (1.0 - smoothstep(200.0, 2500.0, dist));" &
     " vec3 n = normalize(vec3(-sl, 1.0));" &
     " float fres = 0.02 + 0.98 * pow(1.0 - max(dot(n, view), 0.0), 5.0);" &
     " vec3 r = reflect(-view, n);" &
     " vec3 sky = mix(u_fog_color, u_zenith, clamp(r.z * 2.5, 0.0, 1.0));" &
     --  the lowest cloud layer seen along the reflected ray
     " if (u_cloud_cover > 0.0 && r.z > 0.03) { float t = (u_cloud_z - world.z) / r.z;" &
     "   if (t > 0.0 && t < 60000.0) { vec2 q = (world.xy + r.xy * t + u_cloud_offset) / 2500.0;" &
     "     float th = 0.62 - 0.35 * u_cloud_cover; float a = smoothstep(th, th + 0.10, cloud_fbm(q));" &
     "     if (u_cloud_cover > 0.97) a = max(a, 0.92);" &
     "     vec3 cc = vec3(0.85) * (u_ambient * 1.35 + u_sun_color * (0.25 + 0.75 * max(u_sun.z, 0.0)) * 0.85);" &
     "     sky = mix(sky, cc, a * 0.85 * (1.0 - smoothstep(30000.0, 60000.0, t))); } }" &
     " vec3 deep = vec3(0.015, 0.06, 0.08) * (u_ambient * 1.5 + u_sun_color * max(u_sun.z, 0.0));" &
     " float spec = pow(max(dot(r, u_sun), 0.0), 120.0) * 0.9 * step(0.0, u_sun.z);" &
     " return mix(deep, sky, fres) + u_sun_color * spec; }" & ASCII.LF;
   --  the landing light uniforms from Render_Ctx.Frame
   procedure Set_Landing_Light (Program : GLuint);
   --  u_zenith, u_time and the cloud reflection uniforms from Render_Ctx.Frame
   procedure Set_Water_Uniforms (Program : GLuint);
end Shaders;
