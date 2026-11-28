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

--  Building blocks for procedural 3-D models (aircraft, vehicles, ships).
--  Body frame as for the aircraft: x forward, y right, z down.
with Math3D; use Math3D;
with Meshes; use Meshes;

package Shapes is
   --  rotation by Angle (rad) about a unit axis
   function Axis_Rot (Axis : Vec3; Angle : Real) return Mat3;

   --  square rod of half-thickness R from P1 to P2
   procedure Rod (B : in out Builder; P1, P2 : Vec3; R : Real; Color : Vec3);

   --  Lofted body: elliptical cross-sections (x, half-width, half-height, centre z)
   type Section is record
      X, Ry, Rz, Zc : Real;
   end record;
   type Section_Array is array (Positive range <>) of Section;
   procedure Loft (B : in out Builder; S : Section_Array; Color : Vec3; Sides : Positive := 10);

   --  Thin plate from a planform quad (A B C D in order) at the given thickness
   procedure Plate (B : in out Builder; A, Bp, C, D : Vec3; Thick : Real; Color : Vec3; Normal : Vec3);

   Up_N   : constant Vec3 := (0.0, 0.0, -1.0);
   Side_N : constant Vec3 := (0.0, 1.0, 0.0);
end Shapes;
