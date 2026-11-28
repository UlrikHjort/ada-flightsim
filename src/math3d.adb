-- ***************************************************************************
--                      Ada Flight Simulator - Math3D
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
with Ada.Numerics.Elementary_Functions;

package body Math3D is

   function "+" (A, B : Vec3) return Vec3 is ((A.X + B.X, A.Y + B.Y, A.Z + B.Z));
   function "-" (A, B : Vec3) return Vec3 is ((A.X - B.X, A.Y - B.Y, A.Z - B.Z));
   function "-" (A : Vec3) return Vec3 is ((-A.X, -A.Y, -A.Z));
   function "*" (S : Real; A : Vec3) return Vec3 is ((S * A.X, S * A.Y, S * A.Z));
   function "*" (A : Vec3; S : Real) return Vec3 is ((S * A.X, S * A.Y, S * A.Z));
   function "/" (A : Vec3; S : Real) return Vec3 is ((A.X / S, A.Y / S, A.Z / S));
   function Dot (A, B : Vec3) return Real is (A.X * B.X + A.Y * B.Y + A.Z * B.Z);
   function Cross (A, B : Vec3) return Vec3 is
     ((A.Y * B.Z - A.Z * B.Y, A.Z * B.X - A.X * B.Z, A.X * B.Y - A.Y * B.X));
   function Length (A : Vec3) return Real is (Sqrt (Dot (A, A)));

   function Normalize (A : Vec3) return Vec3 is
      L : constant Real := Length (A);
   begin
      if L < 1.0E-12 then
         return A;
      end if;
      return A / L;
   end Normalize;

   function "*" (M : Mat3; V : Vec3) return Vec3 is
     ((M (1, 1) * V.X + M (1, 2) * V.Y + M (1, 3) * V.Z,
       M (2, 1) * V.X + M (2, 2) * V.Y + M (2, 3) * V.Z,
       M (3, 1) * V.X + M (3, 2) * V.Y + M (3, 3) * V.Z));

   function "*" (A, B : Mat3) return Mat3 is
      R : Mat3 := (others => (others => 0.0));
   begin
      for I in 1 .. 3 loop
         for J in 1 .. 3 loop
            for K in 1 .. 3 loop
               R (I, J) := R (I, J) + A (I, K) * B (K, J);
            end loop;
         end loop;
      end loop;
      return R;
   end "*";

   function Transpose (M : Mat3) return Mat3 is
      R : Mat3;
   begin
      for I in 1 .. 3 loop
         for J in 1 .. 3 loop
            R (I, J) := M (J, I);
         end loop;
      end loop;
      return R;
   end Transpose;

   function "*" (A, B : Quat) return Quat is
     ((W => A.W * B.W - A.X * B.X - A.Y * B.Y - A.Z * B.Z,
       X => A.W * B.X + A.X * B.W + A.Y * B.Z - A.Z * B.Y,
       Y => A.W * B.Y - A.X * B.Z + A.Y * B.W + A.Z * B.X,
       Z => A.W * B.Z + A.X * B.Y - A.Y * B.X + A.Z * B.W));

   function Normalize (Q : Quat) return Quat is
      L : constant Real := Sqrt (Q.W * Q.W + Q.X * Q.X + Q.Y * Q.Y + Q.Z * Q.Z);
   begin
      return (Q.W / L, Q.X / L, Q.Y / L, Q.Z / L);
   end Normalize;

   function To_Mat3 (Q : Quat) return Mat3 is
      W : Real renames Q.W;
      X : Real renames Q.X;
      Y : Real renames Q.Y;
      Z : Real renames Q.Z;
   begin
      return ((1.0 - 2.0 * (Y * Y + Z * Z), 2.0 * (X * Y - W * Z), 2.0 * (X * Z + W * Y)),
              (2.0 * (X * Y + W * Z), 1.0 - 2.0 * (X * X + Z * Z), 2.0 * (Y * Z - W * X)),
              (2.0 * (X * Z - W * Y), 2.0 * (Y * Z + W * X), 1.0 - 2.0 * (X * X + Y * Y)));
   end To_Mat3;

   function From_Euler (Roll, Pitch, Yaw : Real) return Quat is
      Cr : constant Real := Cos (Roll / 2.0);
      Sr : constant Real := Sin (Roll / 2.0);
      Cp : constant Real := Cos (Pitch / 2.0);
      Sp : constant Real := Sin (Pitch / 2.0);
      Cy : constant Real := Cos (Yaw / 2.0);
      Sy : constant Real := Sin (Yaw / 2.0);
   begin
      return (W => Cr * Cp * Cy + Sr * Sp * Sy,
              X => Sr * Cp * Cy - Cr * Sp * Sy,
              Y => Cr * Sp * Cy + Sr * Cp * Sy,
              Z => Cr * Cp * Sy - Sr * Sp * Cy);
   end From_Euler;

   procedure To_Euler (Q : Quat; Roll, Pitch, Yaw : out Real) is
      S : constant Real := Clamp (2.0 * (Q.W * Q.Y - Q.Z * Q.X), -1.0, 1.0);
   begin
      Roll  := Atan2 (2.0 * (Q.W * Q.X + Q.Y * Q.Z), 1.0 - 2.0 * (Q.X * Q.X + Q.Y * Q.Y));
      Pitch := Arcsin (S);
      Yaw   := Atan2 (2.0 * (Q.W * Q.Z + Q.X * Q.Y), 1.0 - 2.0 * (Q.Y * Q.Y + Q.Z * Q.Z));
   end To_Euler;

   function Integrate (Q : Quat; Omega_Body : Vec3; Dt : Real) return Quat is
      Wq : constant Quat := (0.0, Omega_Body.X, Omega_Body.Y, Omega_Body.Z);
      D  : constant Quat := Q * Wq;
   begin
      return Normalize ((Q.W + 0.5 * Dt * D.W, Q.X + 0.5 * Dt * D.X,
                         Q.Y + 0.5 * Dt * D.Y, Q.Z + 0.5 * Dt * D.Z));
   end Integrate;

   function Atan2 (Y, X : Real) return Real is
     (if X = 0.0 and then Y = 0.0 then 0.0 else Arctan (Y, X));

   function Clamp (X, Lo, Hi : Real) return Real is
     (if X < Lo then Lo elsif X > Hi then Hi else X);

   function "*" (A, B : Mat4) return Mat4 is
      R : Mat4 := (others => 0.0);
   begin
      for C in 0 .. 3 loop
         for Row in 0 .. 3 loop
            for K in 0 .. 3 loop
               R (C * 4 + Row) := R (C * 4 + Row) + A (K * 4 + Row) * B (C * 4 + K);
            end loop;
         end loop;
      end loop;
      return R;
   end "*";

   function Perspective (Fov_Y_Rad, Aspect, Near, Far : Float) return Mat4 is
      F : constant Float := 1.0 / Ada.Numerics.Elementary_Functions.Tan (Fov_Y_Rad / 2.0);
      R : Mat4 := (others => 0.0);
   begin
      R (0) := F / Aspect;
      R (5) := F;
      R (10) := (Far + Near) / (Near - Far);
      R (11) := -1.0;
      R (14) := 2.0 * Far * Near / (Near - Far);
      return R;
   end Perspective;

   function Rot_Trans (M : Mat3; T : Vec3) return Mat4 is
      Tr : constant Vec3 := M * T;
      R  : Mat4 := Identity4;
   begin
      for Row in 0 .. 2 loop
         for C in 0 .. 2 loop
            R (C * 4 + Row) := Float (M (Row + 1, C + 1));
         end loop;
      end loop;
      R (12) := Float (Tr.X);
      R (13) := Float (Tr.Y);
      R (14) := Float (Tr.Z);
      return R;
   end Rot_Trans;

   function Translate (T : Vec3) return Mat4 is
      R : Mat4 := Identity4;
   begin
      R (12) := Float (T.X);
      R (13) := Float (T.Y);
      R (14) := Float (T.Z);
      return R;
   end Translate;
end Math3D;
