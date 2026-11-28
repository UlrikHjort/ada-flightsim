-- ***************************************************************************
--                  Ada Flight Simulator - Traffic_Models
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

--  Procedural 3-D models for other aircraft (live traffic): airliners,
--  business jets, helicopters; light singles and fighters come from
--  Plane_Model.  Body frame: x forward, y right, z down, origin at the CG.
--  Parts painted magenta take the per-aircraft tint (airline colour).
with Math3D; use Math3D;

package Traffic_Models is

   type Kind is (Light_Single, Business_Jet, Narrow_Body, Rear_Jet, Wide_Body, Jumbo, Fighter, Helicopter);

   procedure Init_GL;

   --  CG height above the ground when standing on the gear (m)
   function Gear_Height (K : Kind) return Real;
   --  rough length (m), for label placement and culling
   function Length (K : Kind) return Real;

   --  Pos: CG in ECEF; Rot: body -> ECEF.  Rotor_Angle turns helicopter rotors.
   procedure Draw (K : Kind; Pos : Vec3; Rot : Mat3; Tint : Vec3; Gear_Down : Boolean; Rotor_Angle : Real);

   --  Lights (call between Scenery.Begin_Lights / End_Lights).  Landing lights are separate.
   procedure Draw_Lights (K : Kind; Pos : Vec3; Rot : Mat3; Phase : Real; Landing_Lights, Strobes : Boolean);
end Traffic_Models;
