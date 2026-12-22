-- ***************************************************************************
--                        Ada Flight Simulator - Sky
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

with Interfaces;
with Ada.Calendar;            use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with GL;          use GL;
with Shaders;
with Meshes;
with Render_Ctx;  use Render_Ctx;

package body Sky is

   function Now_J2000 (Offset_Hours : Real := 0.0) return Real is
      Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2000, 1, 1, 12, 0, 0, 0.0, Time_Zone => 0);
   begin
      return Real (Clock - Epoch) + Offset_Hours * 3600.0;
   end Now_J2000;

   --  ecliptic longitude and latitude (deg) to local east-north-up, D days since J2000
   function Ecliptic_ENU (Lam, Bet, Lat, Lon, D : Real) return Vec3 is
      E    : constant Real := (23.439 - 0.000_000_36 * D) * Deg;
      L    : constant Real := Lam * Deg;
      B    : constant Real := Bet * Deg;
      --  equatorial unit vector
      X    : constant Real := Cos (B) * Cos (L);
      Y    : constant Real := Cos (E) * Cos (B) * Sin (L) - Sin (E) * Sin (B);
      Z    : constant Real := Sin (E) * Cos (B) * Sin (L) + Cos (E) * Sin (B);
      GMST : constant Real := 18.697_374_558 + 24.065_709_824_419_08 * D;   --  hours
      Th   : constant Real := (GMST * 15.0 + Lon) * Deg;
      Phi  : constant Real := Lat * Deg;
      Xh   : constant Real := X * Cos (Th) + Y * Sin (Th);        --  towards the local meridian
      Ye   : constant Real := Y * Cos (Th) - X * Sin (Th);        --  east
   begin
      return (Ye, Z * Cos (Phi) - Xh * Sin (Phi), Z * Sin (Phi) + Xh * Cos (Phi));
   end Ecliptic_ENU;

   function Sun_Lambda (D : Real) return Real is
      G : constant Real := (357.529 + 0.985_600_28 * D) * Deg;
   begin
      return 280.459 + 0.985_647_36 * D + 1.915 * Sin (G) + 0.020 * Sin (2.0 * G);
   end Sun_Lambda;

   function Sun_ENU (Lat, Lon : Real; Seconds_J2000 : Real) return Vec3 is
      D : constant Real := Seconds_J2000 / 86_400.0;
   begin
      return Ecliptic_ENU (Sun_Lambda (D), 0.0, Lat, Lon, D);
   end Sun_ENU;

   --  low-precision series of the Astronomical Almanac (about 0.3 deg)
   procedure Moon_Ecliptic (D : Real; Lam, Bet : out Real) is
      T : constant Real := D / 36_525.0;
      function S (A, B : Real) return Real is (Sin ((A + B * T) * Deg));
   begin
      Lam := 218.32 + 481_267.881 * T + 6.29 * S (135.0, 477_198.87) - 1.27 * S (259.3, -413_335.36)
        + 0.66 * S (235.7, 890_534.22) + 0.21 * S (269.9, 954_397.74)
        - 0.19 * S (357.5, 35_999.05) - 0.11 * S (186.5, 966_404.03);
      Bet := 5.13 * S (93.3, 483_202.02) + 0.28 * S (228.2, 960_400.89)
        - 0.28 * S (318.3, 6_003.15) - 0.17 * S (217.6, -407_332.21);
   end Moon_Ecliptic;

   function Moon_ENU (Lat, Lon : Real; Seconds_J2000 : Real) return Vec3 is
      D : constant Real := Seconds_J2000 / 86_400.0;
      Lam, Bet : Real;
      V : Vec3;
   begin
      Moon_Ecliptic (D, Lam, Bet);
      V := Ecliptic_ENU (Lam, Bet, Lat, Lon, D);
      --  seen from the surface, not the centre of the Earth: up to 1 deg lower
      return Normalize (V - Vec3'(0.0, 0.0, 1.0 / 60.27));
   end Moon_ENU;

   function Moon_Lit (Seconds_J2000 : Real) return Real is
      D : constant Real := Seconds_J2000 / 86_400.0;
      Lam, Bet : Real;
   begin
      Moon_Ecliptic (D, Lam, Bet);
      return 0.5 * (1.0 - Cos (Bet * Deg) * Cos ((Lam - Sun_Lambda (D)) * Deg));
   end Moon_Lit;

   function Nearest (Part : Day_Part; Lat, Lon : Real; Seconds_J2000 : Real) return Real is
      H0   : constant Real := Sin (-0.833 * Deg);
      Best : Real := Seconds_J2000;
      V, Prev, Best_V : Real;
      T0   : constant Real := Seconds_J2000 - 43_200.0;
   begin
      Prev := Sun_ENU (Lat, Lon, T0).Z;
      Best_V := (if Part = Midnight then Real'Last else Real'First);
      for K in 1 .. 24 * 60 loop
         V := Sun_ENU (Lat, Lon, T0 + Real (K) * 60.0).Z;
         if (Part = Sunset and then Prev > H0 and then V <= H0)
           or else (Part = Noon and then V > Best_V) or else (Part = Midnight and then V < Best_V)
         then
            Best := T0 + Real (K) * 60.0;
            Best_V := V;
         end if;
         Prev := V;
      end loop;
      return Best;
   end Nearest;

   function Smooth (E0, E1, X : Real) return Real is
      T : constant Real := Clamp ((X - E0) / (E1 - E0), 0.0, 1.0);
   begin
      return T * T * (3.0 - 2.0 * T);
   end Smooth;

   function Mix (A, B : Vec3; T : Real) return Vec3 is (A + (B - A) * T);

   --  Cloud cover above the camera dims the sun and greys the sky
   function Overcast_Factor (W : Weather.Conditions; Cam_Alt : Real) return Real is
      F : Real := 0.0;
   begin
      for I in 1 .. W.N_Layers loop
         declare
            Top : constant Real := W.Station_Elev + W.Layers (I).Base_M + 450.0;
            C : constant Real :=
              (case W.Layers (I).Cover is
                  when Weather.Overcast | Weather.Obscured => 0.85,
                  when Weather.Broken => 0.55,
                  when Weather.Scattered => 0.25,
                  when Weather.Few => 0.08,
                  when Weather.Clear => 0.0);
         begin
            if Cam_Alt < Top then
               F := Real'Max (F, C);
            end if;
         end;
      end loop;
      return F;
   end Overcast_Factor;

   ------------------------------------------------------------------
   --  Cloud layers.  The same noise is evaluated on the GPU (to draw the
   --  clouds) and here on the CPU (to know whether the camera is inside one),
   --  using an integer hash so both give identical results.
   ------------------------------------------------------------------
   Noise_Scale : constant := 2500.0;          --  metres per noise cell
   Wrap        : constant := 2500.0 * 64.0;   --  keep coordinates small (pattern repeats)
   Slices      : constant := 6;               --  slices per layer

   function Cover_Of (L : Weather.Cloud_Layer) return Real is
     (case L.Cover is
         when Weather.Few => 0.18, when Weather.Scattered => 0.42,
         when Weather.Broken => 0.72, when Weather.Overcast | Weather.Obscured => 1.0,
         when Weather.Clear => 0.0);

   function Thickness (L : Weather.Cloud_Layer) return Real is
     (if L.Cb then 1_800.0
      else (case L.Cover is
               when Weather.Few => 250.0, when Weather.Scattered => 350.0,
               when Weather.Broken => 450.0, when others => 500.0));

   function Storm_Below (W : Weather.Conditions; Alt : Real) return Real is
      Top : Real := W.Station_Elev + 3_000.0;    --  no layer reported: assume a 3 km storm top
      Any : Boolean := False;
   begin
      for I in 1 .. W.N_Layers loop
         declare
            use type Weather.Cover_Kind;
            L : constant Weather.Cloud_Layer := W.Layers (I);
         begin
            if L.Cb or else L.Cover >= Weather.Broken then
               Top := (if Any then Real'Max (Top, W.Station_Elev + L.Base_M + Thickness (L))
                       else W.Station_Elev + L.Base_M + Thickness (L));
               Any := True;
            end if;
         end;
      end loop;
      return 1.0 - Smooth (Top, Top + 600.0, Alt);
   end Storm_Below;

   --  world-fixed noise coordinates of the camera (metres, wrapped), drifting with the wind
   procedure Cloud_Offset (W : Weather.Conditions; Lat, Lon : Real; E, N : out Real) is
      East   : constant Real := Lon * 111_320.0 * Cos (Lat * Deg);
      North  : constant Real := Lat * 110_540.0;
      Drift  : constant Real := Frame.Time_S * W.Wind_Kt * 0.514 * 1.5;
      To_Dir : constant Real := (W.Wind_From + 180.0) * Deg;
      Oe     : constant Real := East - Drift * Sin (To_Dir);
      On     : constant Real := North - Drift * Cos (To_Dir);
   begin
      E := Oe - Wrap * Real'Floor (Oe / Wrap);
      N := On - Wrap * Real'Floor (On / Wrap);
   end Cloud_Offset;

   --  CPU twin of the shader noise (single precision, like the GPU)
   function H01 (X, Y : Integer) return Float is
      use Interfaces;
      Px : constant Unsigned_32 := Unsigned_32'Mod (X) * 1_597_334_673;
      Py : constant Unsigned_32 := Unsigned_32'Mod (Y) * 3_812_015_801;
      N  : constant Unsigned_32 := (Px xor Py) * 1_597_334_673;
   begin
      return Float (Shift_Right (N, 8)) / 16_777_216.0;
   end H01;

   function Value_Noise (X, Y : Float) return Float is
      Ix : constant Integer := Integer (Float'Floor (X));
      Iy : constant Integer := Integer (Float'Floor (Y));
      Fx : Float := X - Float'Floor (X);
      Fy : Float := Y - Float'Floor (Y);
   begin
      Fx := Fx * Fx * (3.0 - 2.0 * Fx);
      Fy := Fy * Fy * (3.0 - 2.0 * Fy);
      return (H01 (Ix, Iy) * (1.0 - Fx) + H01 (Ix + 1, Iy) * Fx) * (1.0 - Fy)
        + (H01 (Ix, Iy + 1) * (1.0 - Fx) + H01 (Ix + 1, Iy + 1) * Fx) * Fy;
   end Value_Noise;

   function Fbm (X0, Y0 : Float) return Float is
      X : Float := X0;
      Y : Float := Y0;
      S : Float := 0.0;
      A : Float := 0.5;
   begin
      for I in 1 .. 5 loop
         S := S + A * Value_Noise (X, Y);
         X := X * 2.03 + 17.1;
         Y := Y * 2.03 + 9.3;
         A := A * 0.5;
      end loop;
      return S / 0.96875;
   end Fbm;

   --  cloud opacity at a noise sample for a height fraction H (0 base .. 1 top)
   function Cloud_Alpha (N, Cover, H : Real) return Real is
      Thr : constant Real := 0.62 - 0.35 * Cover + 0.10 * (2.0 * abs (H - 0.45)) ** 2;
      T   : constant Real := Clamp ((N - Thr) / 0.10, 0.0, 1.0);
      A   : constant Real := T * T * (3.0 - 2.0 * T);
   begin
      return (if Cover > 0.97 then Real'Max (A, 0.92) else A);
   end Cloud_Alpha;

   --  0 .. 1: how deep inside cloud the camera is
   function In_Cloud (W : Weather.Conditions; Lat, Lon, Alt : Real) return Real is
      E, N : Real;
      Inside : Real := 0.0;
   begin
      Cloud_Offset (W, Lat, Lon, E, N);
      for I in 1 .. W.N_Layers loop
         declare
            L    : constant Weather.Cloud_Layer := W.Layers (I);
            Base : constant Real := W.Station_Elev + L.Base_M;
            Th   : constant Real := Thickness (L);
         begin
            if Cover_Of (L) > 0.0 and then Alt > Base and then Alt < Base + Th then
               Inside := Real'Max (Inside, Cloud_Alpha (Real (Fbm (Float (E / Noise_Scale), Float (N / Noise_Scale))),
                                                        Cover_Of (L), (Alt - Base) / Th));
            end if;
         end;
      end loop;
      return Inside;
   end In_Cloud;

   True_Sun, Moon_Dir : Vec3 := (0.0, 0.0, 1.0);    --  for the moon's disc
   Moon_Seen : Real := 0.0;

   procedure Set_Lighting (W : Weather.Conditions; Sun, Moon : Vec3; Cam_Lat, Cam_Lon, Cam_Alt : Real) is
      H     : constant Real := Arcsin (Clamp (Sun.Z, -1.0, 1.0)) / Deg;
      Day   : constant Real := Smooth (-8.0, 8.0, H);
      Low   : constant Real := Smooth (0.0, 25.0, H);
      Ovc   : constant Real := Overcast_Factor (W, Cam_Alt);
      Dusk  : constant Real := Smooth (-8.0, 0.0, H) * (1.0 - Smooth (2.0, 12.0, H));
      Grey  : constant Vec3 := (0.62, 0.64, 0.67);
      Vis   : constant Real := (if W.Visibility_M >= 9999.0 then 40_000.0 else Real'Max (W.Visibility_M, 150.0));
      --  moonlight: by the lit part of the disc (a half moon gives far less
      --  than half of a full moon's light), its height and the cloud
      Lit   : constant Real := 0.5 * (1.0 - Dot (Sun, Moon));
      Shine : constant Real := Lit ** 2 * Smooth (-0.01, 0.35, Moon.Z) * (1.0 - Smooth (-13.0, -8.0, H))
        * (1.0 - Ovc);
   begin
      Night := 1.0 - Day;
      True_Sun := Sun;
      Moon_Dir := Moon;
      Moon_Seen := (1.0 - Ovc) * (0.25 + 0.75 * Night) * Smooth (-0.01, 0.04, Moon.Z);
      Frame.Sun_Dir := Sun;
      Frame.Sun_Color := Mix ((1.0, 0.55, 0.3), (1.0, 0.96, 0.9), Low) * (Day * (1.0 - 0.75 * Ovc) * 1.05);
      if H < -8.0 then                     --  no sunlight left: the moon is the light
         Frame.Sun_Dir := Moon;
         Frame.Sun_Color := Vec3'(0.62, 0.72, 0.95) * (0.17 * Shine);
      end if;
      Frame.Ambient := Mix ((0.035, 0.04, 0.07), (0.36, 0.40, 0.48), Day) * (1.0 - 0.15 * Ovc)
        + Vec3'(0.6, 0.7, 1.0) * (0.03 * Shine);
      Frame.Sky_Zenith := Mix (Mix ((0.008, 0.012, 0.035), (0.20, 0.40, 0.78), Day), Grey * (0.15 + 0.85 * Day), Ovc);
      Frame.Fog_Color := Mix (Mix ((0.03, 0.035, 0.055), (0.68, 0.76, 0.86), Day), Grey * (0.12 + 0.85 * Day), Ovc);
      Frame.Fog_Color := Mix (Frame.Fog_Color, (0.85, 0.5, 0.35), Dusk * 0.45 * (1.0 - Ovc));
      Frame.Fog_Dist := Vis;
      if W.Fog or else W.Mist then
         Frame.Fog_Dist := Real'Min (Frame.Fog_Dist, W.Visibility_M);
      end if;
      --  inside cloud: white-out (only where the drawn clouds are), sky greyed too
      declare
         Inside : constant Real := In_Cloud (W, Cam_Lat, Cam_Lon, Cam_Alt);
         Murk   : constant Vec3 := Grey * (0.22 + 0.85 * Day);
      begin
         if Inside > 0.0 then
            Frame.Fog_Dist := Frame.Fog_Dist + (60.0 - Frame.Fog_Dist) * Inside ** 0.5;
            Frame.Fog_Color := Mix (Frame.Fog_Color, Murk, Inside);
            Frame.Sky_Zenith := Mix (Frame.Sky_Zenith, Murk, Inside);
            Frame.Sun_Color := Frame.Sun_Color * (1.0 - 0.8 * Inside);
            Moon_Seen := Moon_Seen * (1.0 - Inside);
         end if;
      end;
   end Set_Lighting;

   ------------------------------------------------------------------
   Sky_Prog, Cloud_Prog : GLuint := 0;
   Quad : Meshes.Mesh;
   Empty_VAO : aliased GLuint := 0;

   Sky_VS : constant String :=
     "out vec2 v_ndc; void main() { vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2) * 2.0 - 1.0;" &
     " v_ndc = p; gl_Position = vec4(p, 0.9999, 1.0); }";

   Sky_FS : constant String :=
     "uniform mat4 u_inv_eye; uniform vec2 u_tan; uniform vec3 u_sun; uniform vec3 u_zenith;" &
     " uniform vec3 u_horizon; uniform vec3 u_sun_color; uniform float u_night;" &
     " uniform vec3 u_moon; uniform vec3 u_true_sun; uniform float u_moon_seen;" & ASCII.LF &
     "in vec2 v_ndc; out vec4 frag;" & ASCII.LF &
     "float hash(vec3 p) { return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }" & ASCII.LF &
     "void main() { vec3 d = normalize(mat3(u_inv_eye) * vec3(v_ndc * u_tan, -1.0));" &
     " float e = max(d.z, 0.0);" &
     " vec3 c = mix(u_horizon, u_zenith, pow(e, 0.45));" &
     " float s = max(dot(d, u_sun), 0.0);" &
     --  the sun with its glow; by night the light is the moon's, with a faint halo
     " c += u_sun_color * (u_true_sun.z < -0.139 ? pow(s, 3000.0) * 0.8 + pow(s, 40.0) * 0.25" &
     "                                           : pow(s, 900.0) * 6.0 + pow(s, 12.0) * 0.25);" &
     " if (d.z < 0.0) c = u_horizon;" &
     " if (u_night > 0.5 && d.z > 0.0) { vec3 q = floor(d * 400.0); float h = hash(q);" &
     "   if (h > 0.9985) c += vec3(0.8) * (h - 0.9985) / 0.0015 * (u_night - 0.5) * 2.0 * e; }" &
     --  the moon, a little larger than life (0.4 deg radius), lit by the sun from where it is: the phase
     " if (u_moon_seen > 0.0 && d.z > 0.0 && dot(d, u_moon) > 0.9) {" &
     "   vec3 o = (d - u_moon * dot(d, u_moon)) / 0.007; float r2 = dot(o, o);" &
     "   if (r2 < 1.0) { vec3 n = o - u_moon * sqrt(1.0 - r2);" &
     "     float lit = smoothstep(-0.05, 0.20, dot(n, u_true_sun));" &
     "     float maria = 0.80 + 0.20 * sin(o.x * 5.0 + 1.3) * sin(o.z * 4.0 + o.y * 3.0);" &
     "     c += vec3(1.0, 0.97, 0.88) * (0.02 + lit * maria) * u_moon_seen * smoothstep(1.0, 0.85, r2); } }" &
     " frag = vec4(c, 1.0); }";

   Cloud_VS : constant String :=
     "layout(location=0) in vec3 a_pos; uniform mat4 u_vp; uniform float u_z; uniform float u_radius;" & ASCII.LF &
     "out vec3 v_world;" & ASCII.LF &
     "void main() { vec3 w = vec3(a_pos.xy * u_radius, u_z); v_world = w; gl_Position = u_vp * vec4(w, 1.0); }";

   Cloud_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec2 u_offset; uniform float u_cover; uniform float u_h; uniform vec3 u_sun; uniform vec3 u_sun_color;" &
     " uniform vec3 u_ambient; uniform float u_radius; uniform float u_slice_alpha;" & ASCII.LF &
     "in vec3 v_world; out vec4 frag;" & ASCII.LF &
     Shaders.Cloud_Noise_GLSL &
     "void main() { vec2 p = (v_world.xy + u_offset) / 2500.0;" &
     " float n = cloud_fbm(p);" &
     " float thr = 0.62 - 0.35 * u_cover + 0.10 * pow(2.0 * abs(u_h - 0.45), 2.0);" &
     " float a = smoothstep(thr, thr + 0.10, n); if (u_cover > 0.97) a = max(a, 0.92);" &
     " float edge = 1.0 - smoothstep(u_radius * 0.6, u_radius, length(v_world.xy));" &
     --  sunlit tops, darker bases, denser cores darker underneath
     " float shade = mix(0.50 + 0.15 * (1.0 - n), 1.0, u_h);" &
     " vec3 c = vec3(shade) * (u_ambient * 1.35 + u_sun_color * (0.25 + 0.75 * max(u_sun.z, 0.0)) * 0.85);" &
     " frag = vec4(apply_fog(c, length(v_world)), a * edge * u_slice_alpha); }";

   procedure Init_GL is
      B : Meshes.Builder;
      N : constant := 48;
   begin
      Sky_Prog := Shaders.Build (Sky_VS, Sky_FS, "");
      Cloud_Prog := Shaders.Build (Cloud_VS, Cloud_FS, "a_pos");
      Gen_Vertex_Arrays (1, Empty_VAO'Access);
      --  unit disc as a triangle fan expressed as triangles
      for I in 0 .. N - 1 loop
         declare
            A0 : constant Real := 2.0 * Pi * Real (I) / Real (N);
            A1 : constant Real := 2.0 * Pi * Real (I + 1) / Real (N);
         begin
            Meshes.Vertex (B, Zero3, Zero3, Zero3);
            Meshes.Vertex (B, (Cos (A0), Sin (A0), 0.0), Zero3, Zero3);
            Meshes.Vertex (B, (Cos (A1), Sin (A1), 0.0), Zero3, Zero3);
         end;
      end loop;
      Meshes.Upload (B, Quad);
   end Init_GL;

   procedure Set3 (P : GLuint; Name : String; V : Vec3) is
   begin
      Shaders.Set (P, Name, Float (V.X), Float (V.Y), Float (V.Z));
   end Set3;

   procedure Draw_Background (Inv_Eye : Mat3; Tan_Half_Fov, Aspect : Real) is
   begin
      Use_Program (Sky_Prog);
      Shaders.Set (Sky_Prog, "u_inv_eye", Rot_Trans (Inv_Eye, Zero3));
      Uniform_2f (Shaders.Loc (Sky_Prog, "u_tan"), GLfloat (Tan_Half_Fov * Aspect), GLfloat (Tan_Half_Fov));
      Set3 (Sky_Prog, "u_sun", Frame.Sun_Dir);
      Set3 (Sky_Prog, "u_zenith", Frame.Sky_Zenith);
      Set3 (Sky_Prog, "u_horizon", Frame.Fog_Color);
      Set3 (Sky_Prog, "u_sun_color", Frame.Sun_Color);
      Shaders.Set (Sky_Prog, "u_night", Float (Night));
      Set3 (Sky_Prog, "u_moon", Moon_Dir);
      Set3 (Sky_Prog, "u_true_sun", True_Sun);
      Shaders.Set (Sky_Prog, "u_moon_seen", Float (Moon_Seen));
      Depth_Mask (GL_FALSE);
      Bind_Vertex_Array (Empty_VAO);
      Draw_Arrays (GL_TRIANGLES, 0, 3);
      Bind_Vertex_Array (0);
      Depth_Mask (GL_TRUE);
   end Draw_Background;

   procedure Draw_Clouds (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real) is
      Radius : constant Real := 45_000.0;
      E, N   : Real;
      type Slice is record
         Z, H, Cover : Real;
      end record;
      List  : array (1 .. Weather.Layer_Array'Length * Slices) of Slice;
      Count : Natural := 0;
   begin
      if W.N_Layers = 0 then
         return;
      end if;
      Cloud_Offset (W, Cam_Lat, Cam_Lon, E, N);
      for I in 1 .. W.N_Layers loop
         declare
            L    : constant Weather.Cloud_Layer := W.Layers (I);
            Base : constant Real := W.Station_Elev + L.Base_M;
            Th   : constant Real := Thickness (L);
         begin
            if Cover_Of (L) > 0.0 then
               for K in 0 .. Slices - 1 loop
                  declare
                     H : constant Real := Real (K) / Real (Slices - 1);
                  begin
                     Count := Count + 1;
                     List (Count) := (Base + H * Th - Cam_Alt, H, Cover_Of (L));
                  end;
               end loop;
            end if;
         end;
      end loop;
      --  farthest slices first (simple insertion sort on |z|)
      for I in 2 .. Count loop
         declare
            X : constant Slice := List (I);
            J : Natural := I - 1;
         begin
            while J >= 1 and then abs List (J).Z < abs X.Z loop
               List (J + 1) := List (J);
               J := J - 1;
            end loop;
            List (J + 1) := X;
         end;
      end loop;

      Use_Program (Cloud_Prog);
      Shaders.Set (Cloud_Prog, "u_vp", Frame.VP);
      Shaders.Set (Cloud_Prog, "u_radius", Float (Radius));
      Set3 (Cloud_Prog, "u_sun", Frame.Sun_Dir);
      Set3 (Cloud_Prog, "u_sun_color", Frame.Sun_Color);
      Set3 (Cloud_Prog, "u_ambient", Frame.Ambient);
      Set3 (Cloud_Prog, "u_fog_color", Frame.Fog_Color);
      Shaders.Set (Cloud_Prog, "u_fog_dist", Float (Real'Max (Frame.Fog_Dist, 25_000.0)));
      Uniform_2f (Shaders.Loc (Cloud_Prog, "u_offset"), GLfloat (E), GLfloat (N));
      Shaders.Set (Cloud_Prog, "u_slice_alpha", 0.55);
      Enable (GL_BLEND);
      Blend_Func (GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
      Depth_Mask (GL_FALSE);
      for I in 1 .. Count loop
         Shaders.Set (Cloud_Prog, "u_z", Float (List (I).Z));
         Shaders.Set (Cloud_Prog, "u_h", Float (List (I).H));
         Shaders.Set (Cloud_Prog, "u_cover", Float (List (I).Cover));
         Meshes.Draw (Quad);
      end loop;
      Depth_Mask (GL_TRUE);
      Disable (GL_BLEND);
   end Draw_Clouds;

   function Inside_Cloud (W : Weather.Conditions; Lat, Lon, Alt : Real) return Real renames In_Cloud;

   procedure Set_Reflection (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real; Enabled : Boolean) is
      E, N : Real;
   begin
      Frame.Cloud_Cover := 0.0;
      if not Enabled then
         return;
      end if;
      for I in 1 .. W.N_Layers loop
         if Cover_Of (W.Layers (I)) > 0.0 then
            Cloud_Offset (W, Cam_Lat, Cam_Lon, E, N);
            Frame.Cloud_E := E;
            Frame.Cloud_N := N;
            Frame.Cloud_Z := W.Station_Elev + W.Layers (I).Base_M + 0.45 * Thickness (W.Layers (I)) - Cam_Alt;
            Frame.Cloud_Cover := Cover_Of (W.Layers (I));
            return;          --  the lowest layer comes first in a METAR
         end if;
      end loop;
   end Set_Reflection;
end Sky;
