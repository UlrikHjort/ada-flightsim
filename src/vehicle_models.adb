-- ***************************************************************************
--                  Ada Flight Simulator - Vehicle_Models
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

with GL;           use GL;
with System;
with Interfaces.C;
with Shaders;
with Meshes;       use Meshes;
with Shapes;       use Shapes;
with Render_Ctx;
with Scenery;

package body Vehicle_Models is

   use type Interfaces.C.unsigned;

   Tint    : constant Vec3 := (1.0, 0.0, 1.0);
   Glass   : constant Vec3 := (0.10, 0.12, 0.15);
   Dark    : constant Vec3 := (0.06, 0.06, 0.07);
   Silver  : constant Vec3 := (0.80, 0.82, 0.84);
   White   : constant Vec3 := (0.92, 0.92, 0.90);
   Grey    : constant Vec3 := (0.45, 0.46, 0.48);

   Head    : constant Vec3 := (1.0, 0.95, 0.85);
   Tail    : constant Vec3 := (1.0, 0.06, 0.02);
   Window  : constant Vec3 := (1.0, 0.85, 0.6);
   Red_Nav   : constant Vec3 := (1.0, 0.12, 0.06);
   Green_Nav : constant Vec3 := (0.15, 1.0, 0.3);

   type Mesh_Pair is record
      Hull, Lights : Mesh;
   end record;
   Models : array (Kind) of Mesh_Pair;
   --  light points of each model (9 floats each: position, size/kind/blink, colour), body frame
   Light_Pts : array (Kind) of Float_Vectors.Vector;
   Light_Arr : array (Kind) of Float_Array_Access;        --  the same as plain arrays

   Current : Kind := Car;      --  the model being built (for Upload_Lights)

   procedure Upload_Lights (B : Builder; M : in out Mesh_Pair) is
      pragma Unreferenced (M);
   begin
      Light_Pts (Current) := B.Data;
   end Upload_Lights;

   --  light point: size, kind (1 normal, 0.5 night only, 3 seen from far), blink
   procedure Light (B : in out Builder; P : Vec3; Size, Kind_V : Real; Color : Vec3; Blink : Real := 0.0) is
   begin
      Vertex (B, P, (Size, Kind_V, Blink), Color);
   end Light;

   procedure Axle (B : in out Builder; X, Half_Track, R : Real) is
   begin
      Box (B, (X, -Half_Track, -R), (R, 0.13, R), Dark);
      Box (B, (X, Half_Track, -R), (R, 0.13, R), Dark);
   end Axle;

   procedure Road_Lights (B : in out Builder; Half_L, Half_W, Z_Head, Z_Tail : Real) is
   begin
      Light (B, (Half_L + 0.03, -(Half_W - 0.25), Z_Head), 0.5, 1.0, Head);
      Light (B, (Half_L + 0.03, Half_W - 0.25, Z_Head), 0.5, 1.0, Head);
      Light (B, (-Half_L - 0.03, -(Half_W - 0.2), Z_Tail), 0.4, 1.0, Tail);
      Light (B, (-Half_L - 0.03, Half_W - 0.2, Z_Tail), 0.4, 1.0, Tail);
   end Road_Lights;

   procedure Build_Car (M : in out Mesh_Pair) is
      B : Builder;
   begin
      Box (B, (0.0, 0.0, -0.62), (2.25, 0.88, 0.33), Tint);
      Box (B, (-0.3, 0.0, -1.15), (1.15, 0.8, 0.22), Glass);
      Box (B, (-0.3, 0.0, -1.4), (1.05, 0.78, 0.05), Tint);
      Axle (B, 1.4, 0.82, 0.32);
      Axle (B, -1.4, 0.82, 0.32);
      Upload (B, M.Hull);
      Clear (B);
      Road_Lights (B, 2.25, 0.88, -0.7, -0.8);
      Upload_Lights (B, M);
   end Build_Car;

   procedure Build_Van (M : in out Mesh_Pair) is
      B : Builder;
   begin
      Box (B, (-0.2, 0.0, -1.2), (2.55, 1.0, 0.85), Tint);
      Box (B, (2.35, 0.0, -0.75), (0.4, 0.98, 0.42), Tint);
      Box (B, (2.15, 0.0, -1.45), (0.25, 0.96, 0.32), Glass);
      Axle (B, 1.9, 0.9, 0.35);
      Axle (B, -1.8, 0.9, 0.35);
      Upload (B, M.Hull);
      Clear (B);
      Road_Lights (B, 2.75, 1.0, -0.8, -0.9);
      Upload_Lights (B, M);
   end Build_Van;

   procedure Build_Lorry (M : in out Mesh_Pair) is
      B : Builder;
   begin
      Box (B, (6.95, 0.0, -1.75), (1.2, 1.25, 1.3), Tint);                 --  cab
      Box (B, (7.95, 0.0, -2.1), (0.2, 1.2, 0.5), Glass);                  --  windscreen
      Box (B, (-1.2, 0.0, -2.25), (6.8, 1.27, 1.45), (0.88, 0.88, 0.86)); --  box trailer
      Box (B, (2.0, 0.0, -0.75), (6.0, 0.8, 0.2), Dark);                   --  chassis
      Axle (B, 7.2, 1.05, 0.5);
      Axle (B, 4.8, 1.05, 0.5);
      Axle (B, -5.0, 1.05, 0.5);
      Axle (B, -6.4, 1.05, 0.5);
      Upload (B, M.Hull);
      Clear (B);
      Road_Lights (B, 8.2, 1.25, -0.95, -1.0);
      Light (B, (8.0, 0.0, -3.1), 0.2, 1.0, (1.0, 0.6, 0.1));
      Upload_Lights (B, M);
   end Build_Lorry;

   procedure Build_Bus (M : in out Mesh_Pair) is
      B : Builder;
   begin
      Box (B, (0.0, 0.0, -1.7), (6.0, 1.25, 1.35), Tint);
      Box (B, (0.2, 0.0, -2.05), (5.6, 1.27, 0.48), Glass);
      Box (B, (5.95, 0.0, -1.9), (0.08, 1.2, 0.75), Glass);
      Axle (B, 3.8, 1.1, 0.5);
      Axle (B, -3.5, 1.1, 0.5);
      Upload (B, M.Hull);
      Clear (B);
      Road_Lights (B, 6.0, 1.25, -0.8, -0.9);
      for I in 0 .. 9 loop
         Light (B, (-4.8 + Real (I) * 1.05, -1.3, -2.05), 0.3, 0.5, Window);
         Light (B, (-4.8 + Real (I) * 1.05, 1.3, -2.05), 0.3, 0.5, Window);
      end loop;
      Upload_Lights (B, M);
   end Build_Bus;

   --  one coach of a three-car electric train; Nose: +1 at the front end, -1 at the rear end, 0 none
   procedure Build_Coach (M : in out Mesh_Pair; Nose : Integer) is
      B : Builder;
      Half : constant Real := 13.0;
   begin
      Box (B, (0.0, 0.0, -2.35), (Half, 1.5, 1.7), Silver);
      Box (B, (0.0, 0.0, -2.6), (Half - 0.7, 1.52, 0.45), Glass);
      Box (B, (0.0, 0.0, -4.1), (Half - 0.5, 1.2, 0.08), Grey);         --  roof equipment line
      Box (B, (Half - 4.0, 0.0, -0.45), (1.3, 1.1, 0.4), Dark);          --  bogies
      Box (B, (-Half + 4.0, 0.0, -0.45), (1.3, 1.1, 0.4), Dark);
      if Nose /= 0 then
         declare
            S : constant Real := Real (Nose);
         begin
            Box (B, (S * (Half + 0.7), 0.0, -2.2), (0.7, 1.4, 1.55), Silver);
            Box (B, (S * (Half + 1.35), 0.0, -2.9), (0.06, 1.25, 0.55), Glass);   --  cab windows
            Box (B, (S * (Half + 1.35), 0.0, -1.3), (0.08, 1.3, 0.45), Dark);     --  coupler fairing
         end;
      end if;
      Upload (B, M.Hull);
      Clear (B);
      for I in 0 .. 9 loop
         Light (B, (-11.0 + Real (I) * 2.45, -1.55, -2.6), 0.4, 0.5, Window);
         Light (B, (-11.0 + Real (I) * 2.45, 1.55, -2.6), 0.4, 0.5, Window);
      end loop;
      if Nose = 1 then
         Light (B, (Half + 1.45, -1.0, -1.3), 0.45, 1.0, Head);
         Light (B, (Half + 1.45, 1.0, -1.3), 0.45, 1.0, Head);
         Light (B, (Half + 1.4, 0.0, -3.6), 0.4, 1.0, Head);
      elsif Nose = -1 then
         Light (B, (-Half - 1.45, -1.0, -1.3), 0.35, 1.0, Tail);
         Light (B, (-Half - 1.45, 1.0, -1.3), 0.35, 1.0, Tail);
      end if;
      Upload_Lights (B, M);
   end Build_Coach;

   procedure Ship_Nav_Lights (B : in out Builder; Half_L, Half_W, Mast_X, Mast_H, Deck_H : Real) is
   begin
      Light (B, (Mast_X, 0.0, -Mast_H), 0.9, 3.0, (1.0, 1.0, 0.95));            --  masthead
      Light (B, (Mast_X - 20.0, 0.0, -Mast_H - 4.0), 0.9, 3.0, (1.0, 1.0, 0.95));
      Light (B, (Mast_X - 10.0, -Half_W, -Deck_H), 0.7, 3.0, Red_Nav);         --  port
      Light (B, (Mast_X - 10.0, Half_W, -Deck_H), 0.7, 3.0, Green_Nav);        --  starboard
      Light (B, (-Half_L, 0.0, -Deck_H), 0.7, 3.0, (1.0, 1.0, 0.95));          --  stern
   end Ship_Nav_Lights;

   procedure Build_Ferry (M : in out Mesh_Pair) is
      B : Builder;
   begin
      --  double-ended car ferry, about 110 m
      Loft (B, ((-55.0, 4.0, 4.0, -2.0), (-50.0, 11.0, 4.5, -2.0), (50.0, 11.0, 4.5, -2.0),
                (55.0, 4.0, 4.0, -2.0)), Tint, 12);
      Box (B, (0.0, 0.0, -6.5), (52.0, 11.5, 1.5), White);                 --  car deck
      Box (B, (0.0, 0.0, -10.5), (40.0, 11.0, 2.5), White);                --  passenger decks
      Box (B, (0.0, 0.0, -10.8), (39.0, 11.05, 0.7), Glass);              --  window band
      Box (B, (0.0, 0.0, -15.0), (28.0, 10.0, 2.0), White);
      Box (B, (0.0, 0.0, -15.3), (27.0, 10.05, 0.6), Glass);
      Box (B, (0.0, 0.0, -18.5), (7.0, 11.5, 1.5), White);                 --  bridge
      Box (B, (0.0, 0.0, -18.6), (7.05, 11.55, 0.5), Glass);
      Box (B, (-14.0, 0.0, -20.0), (3.5, 2.5, 3.0), Tint);                 --  funnels
      Box (B, (14.0, 0.0, -20.0), (3.5, 2.5, 3.0), Tint);
      Upload (B, M.Hull);
      Clear (B);
      Ship_Nav_Lights (B, 55.0, 11.6, 10.0, 26.0, 9.0);
      for I in 0 .. 25 loop
         Light (B, (-38.0 + Real (I) * 3.0, -11.2, -10.8), 0.5, 0.5, Window);
         Light (B, (-38.0 + Real (I) * 3.0, 11.2, -10.8), 0.5, 0.5, Window);
      end loop;
      for I in 0 .. 17 loop
         Light (B, (-26.0 + Real (I) * 3.0, -10.2, -15.3), 0.5, 0.5, Window);
         Light (B, (-26.0 + Real (I) * 3.0, 10.2, -15.3), 0.5, 0.5, Window);
      end loop;
      Upload_Lights (B, M);
   end Build_Ferry;

   procedure Build_Cargo_Ship (M : in out Mesh_Pair) is
      B : Builder;
      Box_Colors : constant array (0 .. 5) of Vec3 :=
        ((0.65, 0.12, 0.10), (0.10, 0.30, 0.55), (0.85, 0.55, 0.10), (0.15, 0.45, 0.25),
         (0.55, 0.55, 0.58), (0.80, 0.80, 0.78));
   begin
      --  container ship, about 180 m
      Box (B, (-8.0, 0.0, -3.5), (80.0, 14.0, 6.5), Tint);                 --  hull
      Loft (B, ((72.0, 14.0, 6.5, -3.5), (84.0, 9.0, 6.3, -3.5), (91.0, 1.0, 5.5, -4.5)), Tint, 12);  --  bow
      Box (B, (-8.0, 0.0, -10.1), (80.0, 14.05, 0.1), (0.55, 0.12, 0.10));  --  deck edge
      for I in 0 .. 10 loop
         Box (B, (-52.0 + Real (I) * 12.5, 0.0, -13.5), (5.9, 12.5, 3.4), Box_Colors (I mod 6));
         Box (B, (-52.0 + Real (I) * 12.5, 0.0, -18.0), (5.9, 12.0, 1.2), Box_Colors ((I * 5 + 2) mod 6));
      end loop;
      Box (B, (-75.0, 0.0, -20.0), (7.0, 13.0, 10.0), White);              --  deckhouse
      Box (B, (-72.0, 0.0, -27.5), (2.0, 13.05, 0.8), Glass);
      Box (B, (-82.0, 0.0, -30.0), (2.5, 3.0, 5.0), Tint);                 --  funnel
      Upload (B, M.Hull);
      Clear (B);
      Ship_Nav_Lights (B, 88.0, 14.2, 70.0, 22.0, 11.0);
      for I in 0 .. 6 loop
         Light (B, (-81.0 + Real (I) * 2.0, -13.2, -22.0), 0.5, 0.5, Window);
         Light (B, (-81.0 + Real (I) * 2.0, 13.2, -22.0), 0.5, 0.5, Window);
      end loop;
      Upload_Lights (B, M);
   end Build_Cargo_Ship;

   Inst_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_normal; layout(location=2) in vec3 a_color;" &
     "layout(location=3) in vec3 i_pos; layout(location=4) in vec3 i_fwd; layout(location=5) in vec3 i_right;" &
     "layout(location=6) in vec3 i_tint;" & ASCII.LF &
     "uniform mat4 u_vp; out vec3 v_normal; out vec3 v_color; out vec3 v_world;" & ASCII.LF &
     "void main() { vec3 dn = cross(i_fwd, i_right);" &
     " vec3 w = i_pos + i_fwd * a_pos.x + i_right * a_pos.y + dn * a_pos.z;" &
     " v_world = w; v_normal = i_fwd * a_normal.x + i_right * a_normal.y + dn * a_normal.z;" &
     " bool tinted = a_color.r > 0.99 && a_color.g < 0.01 && a_color.b > 0.99;" &
     " v_color = tinted ? i_tint : a_color; gl_Position = u_vp * vec4(w, 1.0); }";

   Inst_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec3 u_sun; uniform vec3 u_sun_color; uniform vec3 u_ambient;" & ASCII.LF &
     "in vec3 v_normal; in vec3 v_color; in vec3 v_world; out vec4 frag;" & ASCII.LF &
     "void main() { vec3 n = normalize(v_normal); if (!gl_FrontFacing) n = -n;" &
     " float d = max(dot(n, u_sun), 0.0);" &
     " vec3 c = v_color * (u_ambient + land_light(v_world) + u_sun_color * d * 0.9);" &
     " frag = vec4(apply_fog(c, length(v_world)), 1.0); }";

   Inst_Prog : GLuint := 0;
   Inst_VBO, Light_VBO, Light_VAO : aliased GLuint := 0;
   Inst_VAO : array (Kind) of aliased GLuint := (others => 0);
   --  per-frame batches in plain growing arrays (much cheaper than container appends)
   type Batch is record
      Data : Float_Array_Access;
      N    : Natural := 0;           --  floats used
   end record;
   Instances   : array (Kind) of Batch;      --  12 floats each: pos, fwd, right, tint
   Light_Batch : Batch;                      --  9 floats per point

   procedure Reserve (B : in out Batch; More : Natural) is
   begin
      if B.Data = null or else B.N + More > B.Data'Length then
         declare
            New_Data : constant Float_Array_Access :=
              new Float_Array (0 .. Natural'Max (4096, 2 * (B.N + More)) - 1);
         begin
            if B.Data /= null then
               New_Data (0 .. B.N - 1) := B.Data (0 .. B.N - 1);
               Free_Floats (B.Data);
            end if;
            B.Data := New_Data;
         end;
      end if;
   end Reserve;

   procedure Put (B : in out Batch; V : Vec3) is
   begin
      B.Data (B.N) := Float (V.X);
      B.Data (B.N + 1) := Float (V.Y);
      B.Data (B.N + 2) := Float (V.Z);
      B.N := B.N + 3;
   end Put;

   procedure Init_GL is
   begin
      Current := Car;          Build_Car (Models (Car));
      Current := Van;          Build_Van (Models (Van));
      Current := Lorry;        Build_Lorry (Models (Lorry));
      Current := Bus;          Build_Bus (Models (Bus));
      Current := Train_Front;  Build_Coach (Models (Train_Front), 1);
      Current := Train_Middle; Build_Coach (Models (Train_Middle), 0);
      Current := Train_Rear;   Build_Coach (Models (Train_Rear), -1);
      Current := Ferry;        Build_Ferry (Models (Ferry));
      Current := Cargo_Ship;   Build_Cargo_Ship (Models (Cargo_Ship));
      for K in Kind loop
         Light_Arr (K) := To_Array (Light_Pts (K));
      end loop;

      Inst_Prog := Shaders.Build (Inst_VS, Inst_FS, "a_pos,a_normal,a_color,i_pos,i_fwd,i_right,i_tint");
      Gen_Buffers (1, Inst_VBO'Access);
      for K in Kind loop
         Gen_Vertex_Arrays (1, Inst_VAO (K)'Access);
         Bind_Vertex_Array (Inst_VAO (K));
         Bind_Buffer (GL_ARRAY_BUFFER, Models (K).Hull.VBO);
         for I in 0 .. 2 loop
            Vertex_Attrib_Pointer (GLuint (I), 3, GL_FLOAT, GL_FALSE, 36, System'To_Address (I * 12));
            Enable_Vertex_Attrib_Array (GLuint (I));
         end loop;
         Bind_Buffer (GL_ARRAY_BUFFER, Inst_VBO);
         for I in 0 .. 3 loop
            Vertex_Attrib_Pointer (GLuint (3 + I), 3, GL_FLOAT, GL_FALSE, 48, System'To_Address (I * 12));
            Enable_Vertex_Attrib_Array (GLuint (3 + I));
            Vertex_Attrib_Divisor (GLuint (3 + I), 1);
         end loop;
      end loop;
      Gen_Vertex_Arrays (1, Light_VAO'Access);
      Gen_Buffers (1, Light_VBO'Access);
      Bind_Vertex_Array (Light_VAO);
      Bind_Buffer (GL_ARRAY_BUFFER, Light_VBO);
      for I in 0 .. 2 loop
         Vertex_Attrib_Pointer (GLuint (I), 3, GL_FLOAT, GL_FALSE, 36, System'To_Address (I * 12));
         Enable_Vertex_Attrib_Array (GLuint (I));
      end loop;
      Bind_Vertex_Array (0);
      Bind_Buffer (GL_ARRAY_BUFFER, 0);
   end Init_GL;

   function Length (K : Kind) return Real is
     (case K is
         when Car => 4.5, when Van => 5.5, when Lorry => 16.5, when Bus => 12.0,
         when Train_Front | Train_Rear => 27.4, when Train_Middle => 26.0,
         when Ferry => 110.0, when Cargo_Ship => 182.0);

   --  camera-relative frame (camera ENU)
   function To_Cam (P : Vec3) return Vec3 is
     (Render_Ctx.Frame.ECEF_To_Cam_ENU * (P - Render_Ctx.Frame.Cam_ECEF));

   procedure Upload_Stream (VBO : GLuint; B : Batch) is
   begin
      Bind_Buffer (GL_ARRAY_BUFFER, VBO);
      Buffer_Data (GL_ARRAY_BUFFER, GLsizeiptr (B.N * 4), B.Data.all'Address, GL_DYNAMIC_DRAW);
   end Upload_Stream;

   procedure Begin_Bodies is
   begin
      for K in Kind loop
         Instances (K).N := 0;
      end loop;
   end Begin_Bodies;

   procedure Add_Body (K : Kind; Pos : Vec3; Rot : Mat3; Tint : Vec3) is
      R : constant Mat3 := Render_Ctx.Frame.ECEF_To_Cam_ENU * Rot;
      P : constant Vec3 := To_Cam (Pos);
      B : Batch renames Instances (K);
   begin
      Reserve (B, 12);
      Put (B, P);
      Put (B, (R (1, 1), R (2, 1), R (3, 1)));
      Put (B, (R (1, 2), R (2, 2), R (3, 2)));
      Put (B, Tint);
   end Add_Body;

   procedure End_Bodies is
      F : Render_Ctx.Frame_State renames Render_Ctx.Frame;
      Started : Boolean := False;
   begin
      for K in Kind loop
         if Instances (K).N > 0 then
            if not Started then
               Use_Program (Inst_Prog);
               Shaders.Set (Inst_Prog, "u_vp", F.VP);
               Shaders.Set (Inst_Prog, "u_sun", Float (F.Sun_Dir.X), Float (F.Sun_Dir.Y), Float (F.Sun_Dir.Z));
               Shaders.Set (Inst_Prog, "u_sun_color", Float (F.Sun_Color.X), Float (F.Sun_Color.Y), Float (F.Sun_Color.Z));
               Shaders.Set (Inst_Prog, "u_ambient", Float (F.Ambient.X), Float (F.Ambient.Y), Float (F.Ambient.Z));
               Shaders.Set (Inst_Prog, "u_fog_color", Float (F.Fog_Color.X), Float (F.Fog_Color.Y), Float (F.Fog_Color.Z));
               Shaders.Set (Inst_Prog, "u_fog_dist", Float (F.Fog_Dist));
               Shaders.Set_Landing_Light (Inst_Prog);
               Started := True;
            end if;
            Upload_Stream (Inst_VBO, Instances (K));
            Bind_Vertex_Array (Inst_VAO (K));
            Draw_Arrays_Instanced (GL_TRIANGLES, 0, GLsizei (Models (K).Hull.Count),
                                   GLsizei (Instances (K).N / 12));
         end if;
      end loop;
      Bind_Vertex_Array (0);
      Bind_Buffer (GL_ARRAY_BUFFER, 0);
   end End_Bodies;

   procedure Begin_Lights is
   begin
      Light_Batch.N := 0;
   end Begin_Lights;

   procedure Add_Lights (K : Kind; Pos : Vec3; Rot : Mat3) is
      Pts : Float_Array_Access renames Light_Arr (K);
      I   : Natural := 0;
      M   : constant Mat3 := Render_Ctx.Frame.ECEF_To_Cam_ENU * Rot;
      C   : constant Vec3 := To_Cam (Pos);
   begin
      if Pts = null then
         return;
      end if;
      Reserve (Light_Batch, Pts'Length);
      while I + 8 <= Pts'Last loop
         Put (Light_Batch, C + M * Vec3'(Real (Pts (I)), Real (Pts (I + 1)), Real (Pts (I + 2))));
         Light_Batch.Data (Light_Batch.N .. Light_Batch.N + 5) := Pts (I + 3 .. I + 8);
         Light_Batch.N := Light_Batch.N + 6;
         I := I + 9;
      end loop;
   end Add_Lights;

   procedure End_Lights is
   begin
      if Light_Batch.N = 0 then
         return;
      end if;
      Scenery.Begin_Lights (Identity4);      --  points already in the camera frame
      Upload_Stream (Light_VBO, Light_Batch);
      Bind_Vertex_Array (Light_VAO);
      Draw_Arrays (GL_POINTS, 0, GLsizei (Light_Batch.N / 9));
      Bind_Vertex_Array (0);
      Bind_Buffer (GL_ARRAY_BUFFER, 0);
      Scenery.End_Lights;
   end End_Lights;
end Vehicle_Models;
