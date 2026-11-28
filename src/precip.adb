-- ***************************************************************************
--                      Ada Flight Simulator - Precip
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

with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with GL;          use GL;
with Shaders;
with Render_Ctx;  use Render_Ctx;

package body Precip is

   Prog : GLuint := 0;
   VAO  : aliased GLuint := 0;
   Box  : constant := 60.0;           --  particle volume around the camera, metres
   Max_Particles : constant := 9000;

   VS : constant String :=
     "uniform mat4 u_vp; uniform vec3 u_shift; uniform vec3 u_streak; uniform float u_box; uniform float u_snow;" &
     ASCII.LF & "out float v_alpha;" & ASCII.LF &
     "vec3 hash3(float n) { return fract(sin(vec3(n, n * 1.37, n * 2.11)) * vec3(43758.5453, 22578.1459, 19642.3490)); }" &
     ASCII.LF &
     "void main() { int id = (u_snow > 0.5) ? gl_VertexID : gl_VertexID / 2; bool tail = (u_snow < 0.5) && (gl_VertexID % 2 == 1);" &
     " vec3 p = mod(hash3(float(id)) * u_box + u_shift, u_box) - 0.5 * u_box;" &
     " if (u_snow > 0.5) p.xy += vec2(sin(float(id) + u_shift.z * 0.3), cos(float(id) * 1.3 + u_shift.z * 0.27)) * 0.4;" &
     " if (tail) p -= u_streak;" &
     " v_alpha = (1.0 - smoothstep(0.25, 0.5, length(p) / u_box)) * (tail ? 0.0 : 1.0);" &
     " gl_PointSize = clamp(60.0 / max(length(p), 0.5), 1.0, 5.0);" &
     " gl_Position = u_vp * vec4(p, 1.0); }";

   FS : constant String :=
     "uniform vec3 u_color; uniform float u_strength; in float v_alpha; out vec4 frag;" & ASCII.LF &
     "void main() { frag = vec4(u_color, (0.25 + 0.75 * v_alpha) * u_strength); }";

   procedure Init_GL is
   begin
      Prog := Shaders.Build (VS, FS, "");
      Gen_Vertex_Arrays (1, VAO'Access);
   end Init_GL;

   function Intensity (W : Weather.Conditions; Cam_Alt : Real) return Real is
      Base : Real := Real'Last;
   begin
      if not (W.Rain or W.Snow or W.Drizzle or W.Thunder) then
         return 0.0;
      end if;
      for I in 1 .. W.N_Layers loop
         Base := Real'Min (Base, W.Station_Elev + W.Layers (I).Base_M);
      end loop;
      if Base < Real'Last and then Cam_Alt > Base + 150.0 then
         return 0.0;                --  above the cloud deck it is dry
      end if;
      return (if W.Drizzle and not (W.Rain or W.Snow) then 0.25 else 0.55)
        + 0.3 * Real (W.Intensity) + (if W.Thunder then 0.2 else 0.0);
   end Intensity;

   procedure Draw (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real; Air_Vel_ENU : Vec3) is
      I : constant Real := Clamp (Intensity (W, Cam_Alt), 0.0, 1.0);
      Snow : constant Boolean := W.Snow and not W.Rain;
      Fall : constant Real := (if Snow then 1.2 else 8.5);
      Wind : constant Vec3 := Weather.Wind_NED (W, 50.0);
      --  particle velocity in the world (ENU): wind + fall
      P_Vel : constant Vec3 := (Wind.Y, Wind.X, -Fall);
      T : constant Real := Frame.Time_S;
      East : constant Real := Cam_Lon * 111_320.0 * Cos (Cam_Lat * Deg);
      North : constant Real := Cam_Lat * 110_540.0;
      function Wrap (X : Real) return Float is (Float (X - Box * Real'Floor (X / Box)));
      Shift : constant Vec3 := (P_Vel.X * T - East, P_Vel.Y * T - North, P_Vel.Z * T - Cam_Alt);
      Rel   : constant Vec3 := P_Vel - Air_Vel_ENU;      --  motion relative to the camera
      Count : constant Natural := Natural (I * Real (Max_Particles));
   begin
      if Count < 10 then
         return;
      end if;
      Use_Program (Prog);
      Shaders.Set (Prog, "u_vp", Frame.VP);
      Shaders.Set (Prog, "u_shift", Wrap (Shift.X), Wrap (Shift.Y), Wrap (Shift.Z));
      Shaders.Set (Prog, "u_streak", Float (Rel.X * 0.035), Float (Rel.Y * 0.035), Float (Rel.Z * 0.035));
      Shaders.Set (Prog, "u_box", Float (Box));
      Shaders.Set (Prog, "u_snow", (if Snow then 1.0 else 0.0));
      declare
         L : constant Vec3 := Frame.Ambient * 1.6 + Frame.Sun_Color * 0.35;
      begin
         Shaders.Set (Prog, "u_color", Float (Clamp (L.X, 0.15, 1.0)), Float (Clamp (L.Y, 0.15, 1.0)),
                      Float (Clamp (L.Z, 0.17, 1.0)));
      end;
      Shaders.Set (Prog, "u_strength", (if Snow then 0.9 else 0.35));
      Enable (GL_BLEND);
      Blend_Func (GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
      Enable (GL_PROGRAM_POINT_SIZE);
      Depth_Mask (GL_FALSE);
      Bind_Vertex_Array (VAO);
      if Snow then
         Draw_Arrays (GL_POINTS, 0, GLsizei (Count));
      else
         Draw_Arrays (GL_LINES, 0, GLsizei (Count * 2));
      end if;
      Bind_Vertex_Array (0);
      Depth_Mask (GL_TRUE);
      Disable (GL_BLEND);
   end Draw;
end Precip;
