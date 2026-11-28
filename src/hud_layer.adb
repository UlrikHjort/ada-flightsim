-- ***************************************************************************
--                     Ada Flight Simulator - HUD_Layer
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

with System;
with Ada.Unchecked_Deallocation;
with Glib;                use Glib;
with Cairo;               use Cairo;
with Cairo.Image_Surface; use Cairo.Image_Surface;
with Cairo.Surface;
with GL;                  use GL;
with Interfaces.C;        use type Interfaces.C.int;
with Shaders;
with HUD;

package body HUD_Layer is

   type Pixel_Buffer is array (Natural range <>) of aliased Interfaces.C.unsigned;
   pragma Convention (C, Pixel_Buffer);
   type Pixel_Buffer_Access is access Pixel_Buffer;
   procedure Free is new Ada.Unchecked_Deallocation (Pixel_Buffer, Pixel_Buffer_Access);

   Buf     : Pixel_Buffer_Access;
   Surface : Cairo_Surface := Null_Surface;
   Cur_W, Cur_H : Integer := 0;
   Tex     : aliased GLuint := 0;
   Prog    : GLuint := 0;
   VAO     : aliased GLuint := 0;

   VS : constant String :=
     "out vec2 v_uv; void main() { vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);" &
     " v_uv = vec2(p.x, 1.0 - p.y); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }";
   FS : constant String :=
     "uniform sampler2D u_tex; in vec2 v_uv; out vec4 frag; void main() { frag = texture(u_tex, v_uv); }";

   procedure Init_GL is
   begin
      Prog := Shaders.Build (VS, FS, "");
      Gen_Vertex_Arrays (1, VAO'Access);
      Gen_Textures (1, Tex'Access);
      Bind_Texture (GL_TEXTURE_2D, Tex);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
      Bind_Texture (GL_TEXTURE_2D, 0);
   end Init_GL;

   procedure Draw (Width, Height : Integer) is
      Cr : Cairo_Context;
   begin
      if Width < 1 or Height < 1 then
         return;
      end if;
      Bind_Texture (GL_TEXTURE_2D, Tex);
      if Width /= Cur_W or Height /= Cur_H then
         if Surface /= Null_Surface then
            Cairo.Surface.Destroy (Surface);
         end if;
         Free (Buf);
         Buf := new Pixel_Buffer (0 .. Width * Height - 1);
         Surface := Create_For_Data_Generic (Buf.all'Address, Cairo_Format_ARGB32,
                                             Gint (Width), Gint (Height), Gint (Width * 4));
         Cur_W := Width;
         Cur_H := Height;
         Tex_Image_2D (GL_TEXTURE_2D, 0, GL_RGBA8, GLsizei (Width), GLsizei (Height), 0,
                       GL_BGRA, GL_UNSIGNED_BYTE, System.Null_Address);
      end if;

      Cr := Create (Surface);
      Set_Operator (Cr, Cairo_Operator_Clear);
      Paint (Cr);
      Set_Operator (Cr, Cairo_Operator_Over);
      HUD.Draw (Cr, Width, Height);
      Destroy (Cr);
      Cairo.Surface.Flush (Surface);

      Pixel_Store_I (GL_UNPACK_ALIGNMENT, 4);
      Tex_Sub_Image_2D (GL_TEXTURE_2D, 0, 0, 0, GLsizei (Width), GLsizei (Height),
                        GL_BGRA, GL_UNSIGNED_BYTE, Buf.all'Address);

      Disable (GL_DEPTH_TEST);
      Enable (GL_BLEND);
      Blend_Func (GL_ONE, GL_ONE_MINUS_SRC_ALPHA);   --  Cairo uses premultiplied alpha
      Use_Program (Prog);
      Active_Texture (GL_TEXTURE0);
      Shaders.Set_Int (Prog, "u_tex", 0);
      Bind_Vertex_Array (VAO);
      Draw_Arrays (GL_TRIANGLES, 0, 3);
      Bind_Vertex_Array (0);
      Disable (GL_BLEND);
      Enable (GL_DEPTH_TEST);
      Bind_Texture (GL_TEXTURE_2D, 0);
   end Draw;
end HUD_Layer;
