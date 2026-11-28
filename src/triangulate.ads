-- ***************************************************************************
--                    Ada Flight Simulator - Triangulate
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

--  Ear-clipping triangulation of simple 2D polygons (OSM areas, roofs).
with Ada.Containers.Vectors;
with Math3D; use Math3D;

package Triangulate is
   type Point2 is record
      X, Y : Real;
   end record;
   type Point2_Array is array (Positive range <>) of Point2;

   type Tri is record
      A, B, C : Positive;   --  indices into the input polygon
   end record;
   package Tri_Vectors is new Ada.Containers.Vectors (Positive, Tri);

   --  Signed area (> 0 counter-clockwise)
   function Area (P : Point2_Array) return Real;

   package Point_Vectors is new Ada.Containers.Vectors (Positive, Point2);
   package Ring_Vectors is new Ada.Containers.Vectors (Positive, Point_Vectors.Vector, Point_Vectors."=");

   --  Polygon with holes: holes are bridged into the outer ring, which is then
   --  ear-clipped.  Points receives the merged vertex list that Result indexes.
   procedure Run_With_Holes (Outer : Point_Vectors.Vector; Holes : Ring_Vectors.Vector;
                             Points : out Point_Vectors.Vector; Result : out Tri_Vectors.Vector);

   --  Triangles (counter-clockwise) for polygon P (either winding, no repeated
   --  closing vertex).  Degenerate input yields fewer triangles, never fails.
   procedure Run (P : Point2_Array; Result : out Tri_Vectors.Vector);
end Triangulate;
