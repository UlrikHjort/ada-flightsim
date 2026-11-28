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

--  Vector / matrix / quaternion maths.
--  Simulation uses Long_Float (Real); GPU matrices use Float (Mat4, column-major).
package Math3D is
   pragma Pure;

   subtype Real is Long_Float;

   Pi      : constant := 3.14159_26535_89793_23846;
   Deg     : constant := Pi / 180.0;      --  multiply degrees by Deg -> radians

   type Vec3 is record
      X, Y, Z : Real := 0.0;
   end record;

   Zero3 : constant Vec3 := (0.0, 0.0, 0.0);

   function "+" (A, B : Vec3) return Vec3;
   function "-" (A, B : Vec3) return Vec3;
   function "-" (A : Vec3) return Vec3;
   function "*" (S : Real; A : Vec3) return Vec3;
   function "*" (A : Vec3; S : Real) return Vec3;
   function "/" (A : Vec3; S : Real) return Vec3;
   function Dot (A, B : Vec3) return Real;
   function Cross (A, B : Vec3) return Vec3;
   function Length (A : Vec3) return Real;
   function Normalize (A : Vec3) return Vec3;

   --  Row-major 3x3 matrix; M (R, C)
   type Mat3 is array (1 .. 3, 1 .. 3) of Real;
   Identity3 : constant Mat3 := ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0));
   function "*" (M : Mat3; V : Vec3) return Vec3;
   function "*" (A, B : Mat3) return Mat3;
   function Transpose (M : Mat3) return Mat3;

   --  Unit quaternion, W + Xi + Yj + Zk
   type Quat is record
      W : Real := 1.0;
      X, Y, Z : Real := 0.0;
   end record;
   function "*" (A, B : Quat) return Quat;
   function Normalize (Q : Quat) return Quat;
   function To_Mat3 (Q : Quat) return Mat3;   --  rotation body -> parent
   --  Aerospace Z-Y-X Euler angles (yaw psi, pitch theta, roll phi)
   function From_Euler (Roll, Pitch, Yaw : Real) return Quat;
   procedure To_Euler (Q : Quat; Roll, Pitch, Yaw : out Real);
   --  Integrate body angular rate (rad/s) for Dt seconds
   function Integrate (Q : Quat; Omega_Body : Vec3; Dt : Real) return Quat;

   function Clamp (X, Lo, Hi : Real) return Real;
   --  atan2 that returns 0 for (0, 0) instead of raising Argument_Error
   function Atan2 (Y, X : Real) return Real;

   --  4x4 Float matrix, column-major as OpenGL expects: M (Col * 4 + Row)
   type Mat4 is array (0 .. 15) of aliased Float;
   pragma Convention (C, Mat4);
   Identity4 : constant Mat4 := (1.0, 0.0, 0.0, 0.0,
                                 0.0, 1.0, 0.0, 0.0,
                                 0.0, 0.0, 1.0, 0.0,
                                 0.0, 0.0, 0.0, 1.0);
   function "*" (A, B : Mat4) return Mat4;
   function Perspective (Fov_Y_Rad, Aspect, Near, Far : Float) return Mat4;
   --  Rotation (rows of M become the new axes) plus translation T applied first:
   --  result(v) = M * (v + T)
   function Rot_Trans (M : Mat3; T : Vec3) return Mat4;
   function Translate (T : Vec3) return Mat4;
end Math3D;
