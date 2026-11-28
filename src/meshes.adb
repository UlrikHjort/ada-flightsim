-- ***************************************************************************
--                      Ada Flight Simulator - Meshes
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
with GL; use GL;
with Interfaces.C; use type Interfaces.C.unsigned;

package body Meshes is

   type Vec3_Array is array (1 .. 3) of Vec3;
   procedure Dealloc is new Ada.Unchecked_Deallocation (Float_Array, Float_Array_Access);
   procedure Free_Floats (A : in out Float_Array_Access) is
   begin
      Dealloc (A);
   end Free_Floats;

   function To_Array (V : Float_Vectors.Vector) return Float_Array_Access is
      N : constant Natural := Natural (V.Length);
      A : Float_Array_Access;
      I : Natural := 0;
   begin
      if N = 0 then
         return null;
      end if;
      A := new Float_Array (0 .. N - 1);
      for X of V loop
         A (I) := X;
         I := I + 1;
      end loop;
      return A;
   end To_Array;

   procedure Pack (B : in out Builder) is
   begin
      Free_Floats (B.Packed);
      B.Packed := To_Array (B.Data);
      B.Data := Float_Vectors.Empty_Vector;
   end Pack;

   procedure Release (B : in out Builder) is
   begin
      Free_Floats (B.Packed);
   end Release;

   procedure Vertex (B : in out Builder; A0, A1, A2 : Vec3) is
   begin
      for V of Vec3_Array'(A0, A1, A2) loop
         B.Data.Append (Float (V.X));
         B.Data.Append (Float (V.Y));
         B.Data.Append (Float (V.Z));
      end loop;
   end Vertex;

   function Vertex_Count (B : Builder) return Natural is (Natural (B.Data.Length) / 9);

   procedure Clear (B : in out Builder) is
   begin
      B.Data.Clear;
      Free_Floats (B.Packed);
   end Clear;

   procedure Triangle (B : in out Builder; P1, P2, P3 : Vec3; Color : Vec3) is
      N : constant Vec3 := Normalize (Cross (P2 - P1, P3 - P1));
   begin
      Vertex (B, P1, N, Color);
      Vertex (B, P2, N, Color);
      Vertex (B, P3, N, Color);
   end Triangle;

   procedure Quad (B : in out Builder; P1, P2, P3, P4 : Vec3; Color : Vec3) is
   begin
      Triangle (B, P1, P2, P3, Color);
      Triangle (B, P1, P3, P4, Color);
   end Quad;

   procedure Box (B : in out Builder; Center, Half : Vec3; Color : Vec3; M : Mat3 := Identity3) is
      function P (Sx, Sy, Sz : Real) return Vec3 is
        (Center + M * Vec3'(Sx * Half.X, Sy * Half.Y, Sz * Half.Z));
   begin
      Quad (B, P (1.0, -1.0, -1.0), P (1.0, 1.0, -1.0), P (1.0, 1.0, 1.0), P (1.0, -1.0, 1.0), Color);
      Quad (B, P (-1.0, -1.0, -1.0), P (-1.0, -1.0, 1.0), P (-1.0, 1.0, 1.0), P (-1.0, 1.0, -1.0), Color);
      Quad (B, P (-1.0, 1.0, -1.0), P (-1.0, 1.0, 1.0), P (1.0, 1.0, 1.0), P (1.0, 1.0, -1.0), Color);
      Quad (B, P (-1.0, -1.0, -1.0), P (1.0, -1.0, -1.0), P (1.0, -1.0, 1.0), P (-1.0, -1.0, 1.0), Color);
      Quad (B, P (-1.0, -1.0, 1.0), P (1.0, -1.0, 1.0), P (1.0, 1.0, 1.0), P (-1.0, 1.0, 1.0), Color);
      Quad (B, P (-1.0, -1.0, -1.0), P (-1.0, 1.0, -1.0), P (1.0, 1.0, -1.0), P (1.0, -1.0, -1.0), Color);
   end Box;

   procedure Upload (B : Builder; M : in out Mesh) is
      N : constant Natural :=
        (if B.Packed /= null then B.Packed'Length else Natural (B.Data.Length));
   begin
      if M.VAO = 0 then
         Gen_Vertex_Arrays (1, M.VAO'Access);
         Gen_Buffers (1, M.VBO'Access);
      end if;
      M.Count := N / 9;
      Bind_Vertex_Array (M.VAO);
      Bind_Buffer (GL_ARRAY_BUFFER, M.VBO);
      if B.Packed /= null then
         Buffer_Data (GL_ARRAY_BUFFER, GLsizeiptr (N * 4), B.Packed.all'Address, GL_STATIC_DRAW);
      elsif N > 0 then
         declare
            A : Float_Array_Access := To_Array (B.Data);
         begin
            Buffer_Data (GL_ARRAY_BUFFER, GLsizeiptr (N * 4), A.all'Address, GL_STATIC_DRAW);
            Free_Floats (A);
         end;
      end if;
      for I in 0 .. 2 loop
         Vertex_Attrib_Pointer (GLuint (I), 3, GL_FLOAT, GL_FALSE, 36, System'To_Address (I * 12));
         Enable_Vertex_Attrib_Array (GLuint (I));
      end loop;
      Bind_Vertex_Array (0);
   end Upload;

   procedure Draw (M : Mesh; Mode : GL.GLenum := GL.GL_TRIANGLES) is
   begin
      if M.Count > 0 then
         Bind_Vertex_Array (M.VAO);
         Draw_Arrays (Mode, 0, GLsizei (M.Count));
         Bind_Vertex_Array (0);
      end if;
   end Draw;

   procedure Free (M : in out Mesh) is
   begin
      if M.VAO /= 0 then
         Delete_Vertex_Arrays (1, M.VAO'Access);
         Delete_Buffers (1, M.VBO'Access);
         M := (others => <>);
      end if;
   end Free;
end Meshes;
