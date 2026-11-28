-- ***************************************************************************
--                      Ada Flight Simulator - Shapes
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

package body Shapes is

   function Axis_Rot (Axis : Vec3; Angle : Real) return Mat3 is
      C : constant Real := Cos (Angle);
      S : constant Real := Sin (Angle);
      T : constant Real := 1.0 - C;
      X : Real renames Axis.X;
      Y : Real renames Axis.Y;
      Z : Real renames Axis.Z;
   begin
      return ((T * X * X + C, T * X * Y - S * Z, T * X * Z + S * Y),
              (T * X * Y + S * Z, T * Y * Y + C, T * Y * Z - S * X),
              (T * X * Z - S * Y, T * Y * Z + S * X, T * Z * Z + C));
   end Axis_Rot;

   procedure Rod (B : in out Builder; P1, P2 : Vec3; R : Real; Color : Vec3) is
      D   : constant Vec3 := P2 - P1;
      Dir : constant Vec3 := Normalize (D);
      Ref : constant Vec3 := (if abs Dir.Z < 0.9 then (0.0, 0.0, 1.0) else (1.0, 0.0, 0.0));
      S1  : constant Vec3 := Normalize (Cross (Dir, Ref));
      S2  : constant Vec3 := Cross (Dir, S1);
      M   : constant Mat3 := ((Dir.X, S1.X, S2.X), (Dir.Y, S1.Y, S2.Y), (Dir.Z, S1.Z, S2.Z));
   begin
      Box (B, (P1 + P2) / 2.0, (Length (D) / 2.0, R, R), Color, M);
   end Rod;

   procedure Loft (B : in out Builder; S : Section_Array; Color : Vec3; Sides : Positive := 10) is
      function P (Sec : Section; K : Natural) return Vec3 is
         A : constant Real := 2.0 * Pi * Real (K) / Real (Sides);
      begin
         return (Sec.X, Sec.Ry * Cos (A), Sec.Zc + Sec.Rz * Sin (A));
      end P;
   begin
      for I in S'First .. S'Last - 1 loop
         for K in 0 .. Sides - 1 loop
            Quad (B, P (S (I), K), P (S (I), K + 1), P (S (I + 1), K + 1), P (S (I + 1), K), Color);
         end loop;
      end loop;
      --  end caps
      for K in 0 .. Sides - 1 loop
         Triangle (B, (S (S'First).X, 0.0, S (S'First).Zc), P (S (S'First), K + 1), P (S (S'First), K), Color);
         Triangle (B, (S (S'Last).X, 0.0, S (S'Last).Zc), P (S (S'Last), K), P (S (S'Last), K + 1), Color);
      end loop;
   end Loft;

   --  Thin plate from a planform quad (A B C D in order) at the given thickness
   procedure Plate (B : in out Builder; A, Bp, C, D : Vec3; Thick : Real; Color : Vec3; Normal : Vec3) is
      H : constant Vec3 := Normal * (Thick / 2.0);
   begin
      Quad (B, A - H, Bp - H, C - H, D - H, Color);
      Quad (B, D + H, C + H, Bp + H, A + H, Color);
      Quad (B, A - H, A + H, Bp + H, Bp - H, Color);
      Quad (B, Bp - H, Bp + H, C + H, C - H, Color);
      Quad (B, C - H, C + H, D + H, D - H, Color);
      Quad (B, D - H, D + H, A + H, A - H, Color);
   end Plate;
end Shapes;
