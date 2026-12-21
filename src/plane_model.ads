-- ***************************************************************************
--                    Ada Flight Simulator - Plane_Model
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

--  Procedural 3D models of the aircraft (seen in external views).
--  The shape is chosen by the aircraft file ("shape c172" / "f16" / "delta" ...).
with Math3D; use Math3D;
with Aircraft;

package Plane_Model is
   procedure Init_GL;
   --  Body_To_ECEF: rotation body -> ECEF; Pos: CG position in ECEF
   procedure Draw (Pos : Vec3; Body_To_ECEF : Mat3; S : Aircraft.State; Prop_Angle : Real);

   --  Other aircraft (live traffic) in the same shapes, surfaces neutral
   type Static_Shape is (Light_Single, Fighter, Delta_Fighter);
   procedure Draw_Static (Shape : Static_Shape; Pos : Vec3; Body_To_ECEF : Mat3; Gear_Down : Boolean);
   --  their light points (nav, strobes, beacon); call inside Scenery.Begin_Lights / End_Lights
   procedure Draw_Static_Lights (Shape : Static_Shape);
end Plane_Model;
