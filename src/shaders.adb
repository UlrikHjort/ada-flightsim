with Render_Ctx;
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

with Interfaces.C;         use Interfaces.C;
with Interfaces.C.Strings; use Interfaces.C.Strings;
with System;
with Ada.Strings.Fixed;
with Ada.Text_IO;

package body Shaders is

   Header : constant String := "#version 330 core" & ASCII.LF;

   function Compile (Kind : GLenum; Src : String) return GLuint is
      Sh     : constant GLuint := Create_Shader (Kind);
      Full   : aliased char_array := To_C (Header & Src);
      Ptr    : aliased chars_ptr := To_Chars_Ptr (Full'Unchecked_Access);
      Status : aliased GLint := 0;
   begin
      Shader_Source (Sh, 1, Ptr'Address, System.Null_Address);
      Compile_Shader (Sh);
      Get_Shader_Iv (Sh, GL_COMPILE_STATUS, Status'Access);
      if Status = 0 then
         declare
            Log : aliased char_array (0 .. 4095) := (others => nul);
            Len : aliased GLsizei := 0;
         begin
            Get_Shader_Info_Log (Sh, 4096, Len'Access, Log'Address);
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, To_Ada (Log));
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, Header & Src);
         end;
         raise Shader_Error with "shader compile failed";
      end if;
      return Sh;
   end Compile;

   function Build (Vertex_Src, Fragment_Src, Attributes : String) return GLuint is
      P      : constant GLuint := Create_Program;
      Status : aliased GLint := 0;
      Index  : GLuint := 0;
      First  : Positive := Attributes'First;
   begin
      Attach_Shader (P, Compile (GL_VERTEX_SHADER, Vertex_Src));
      Attach_Shader (P, Compile (GL_FRAGMENT_SHADER, Fragment_Src));
      while First <= Attributes'Last loop
         declare
            Comma : Natural := Ada.Strings.Fixed.Index (Attributes (First .. Attributes'Last), ",");
         begin
            if Comma = 0 then
               Comma := Attributes'Last + 1;
            end if;
            declare
               Name : aliased char_array := To_C (Attributes (First .. Comma - 1));
            begin
               Bind_Attrib_Location (P, Index, Name'Address);
            end;
            Index := Index + 1;
            First := Comma + 1;
         end;
      end loop;
      Link_Program (P);
      Get_Program_Iv (P, GL_LINK_STATUS, Status'Access);
      if Status = 0 then
         declare
            Log : aliased char_array (0 .. 4095) := (others => nul);
            Len : aliased GLsizei := 0;
         begin
            Get_Program_Info_Log (P, 4096, Len'Access, Log'Address);
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, To_Ada (Log));
         end;
         raise Shader_Error with "program link failed";
      end if;
      return P;
   end Build;

   function Loc (Program : GLuint; Name : String) return GLint is
      N : aliased char_array := To_C (Name);
   begin
      return Get_Uniform_Location (Program, N'Address);
   end Loc;

   procedure Set (Program : GLuint; Name : String; M : Math3D.Mat4) is
   begin
      Uniform_Matrix_4fv (Loc (Program, Name), 1, GL_FALSE, M'Address);
   end Set;

   procedure Set (Location : GLint; M : Math3D.Mat4) is
   begin
      Uniform_Matrix_4fv (Location, 1, GL_FALSE, M'Address);
   end Set;

   procedure Set (Location : GLint; V : Float) is
   begin
      Uniform_1f (Location, GLfloat (V));
   end Set;

   procedure Set (Location : GLint; X, Y, Z : Float) is
   begin
      Uniform_3f (Location, GLfloat (X), GLfloat (Y), GLfloat (Z));
   end Set;

   procedure Set (Program : GLuint; Name : String; V : Float) is
   begin
      Uniform_1f (Loc (Program, Name), GLfloat (V));
   end Set;

   procedure Set (Program : GLuint; Name : String; X, Y, Z : Float) is
   begin
      Uniform_3f (Loc (Program, Name), GLfloat (X), GLfloat (Y), GLfloat (Z));
   end Set;

   procedure Set (Program : GLuint; Name : String; X, Y, Z, W : Float) is
   begin
      Uniform_4f (Loc (Program, Name), GLfloat (X), GLfloat (Y), GLfloat (Z), GLfloat (W));
   end Set;

   procedure Set_Int (Program : GLuint; Name : String; V : Integer) is
   begin
      Uniform_1i (Loc (Program, Name), GLint (V));
   end Set_Int;
   procedure Set_Landing_Light (Program : GLuint) is
      F : Render_Ctx.Frame_State renames Render_Ctx.Frame;
   begin
      Set (Program, "u_land_pos", Float (F.Land_Pos.X), Float (F.Land_Pos.Y), Float (F.Land_Pos.Z));
      Set (Program, "u_land_dir", Float (F.Land_Dir.X), Float (F.Land_Dir.Y), Float (F.Land_Dir.Z));
      Set (Program, "u_land_range", Float (F.Land_Range));
      Set (Program, "u_land_level", Float (F.Land_Level));
   end Set_Landing_Light;

   procedure Set_Water_Uniforms (Program : GLuint) is
      F : Render_Ctx.Frame_State renames Render_Ctx.Frame;
   begin
      Set (Program, "u_zenith", Float (F.Sky_Zenith.X), Float (F.Sky_Zenith.Y), Float (F.Sky_Zenith.Z));
      Set (Program, "u_time", Float (F.Time_S));
      Uniform_2f (Loc (Program, "u_cloud_offset"), GLfloat (F.Cloud_E), GLfloat (F.Cloud_N));
      Set (Program, "u_cloud_z", Float (F.Cloud_Z));
      Set (Program, "u_cloud_cover", Float (F.Cloud_Cover));
   end Set_Water_Uniforms;
end Shaders;
