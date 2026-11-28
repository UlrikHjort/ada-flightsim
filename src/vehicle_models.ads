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

--  Procedural 3-D models of ground and sea vehicles: cars, vans, lorries,
--  buses, an electric multiple-unit train, ferries and cargo ships.
--  Body frame: x forward, y right, z down; origin on the road/rail/water
--  surface under the vehicle's centre.  Parts painted magenta take the
--  per-vehicle tint (car colour, ferry company colour).
with Math3D; use Math3D;

package Vehicle_Models is

   type Kind is (Car, Van, Lorry, Bus, Train_Front, Train_Middle, Train_Rear, Ferry, Cargo_Ship);

   procedure Init_GL;

   function Length (K : Kind) return Real;          --  metres
   function Is_Ship (K : Kind) return Boolean is (K in Ferry | Cargo_Ship);

   --  Pos: ECEF of the origin; Rot: body -> ECEF
   procedure Draw (K : Kind; Pos : Vec3; Rot : Mat3; Tint : Vec3);
   --  headlights, tail lights, lit windows, ship lights
   --  (between Scenery.Begin_Lights and End_Lights)
   procedure Draw_Lights (K : Kind; Pos : Vec3; Rot : Mat3; Phase : Real);
end Vehicle_Models;
