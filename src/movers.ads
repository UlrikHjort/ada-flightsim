-- ***************************************************************************
--                      Ada Flight Simulator - Movers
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

--  Moving vehicles along lanes: cars and lorries on roads and bridges,
--  trains on railways, ferries and ships on sea routes.  A lane is a
--  polyline (with heights) in a local East-North-Up frame; vehicles enter at
--  its start, keep a safe distance to the one ahead and leave at its end.
--  The number of vehicles follows Activity.Density of the lane's category.
with Ada.Containers.Vectors;
with Math3D; use Math3D;
with Activity;

package Movers is

   package Point_Vectors is new Ada.Containers.Vectors (Positive, Vec3);

   --  what drives on a lane
   type Mix is (Road_Right,    --  cars, vans, lorries, buses
                Road_Left,     --  overtaking lane: mostly cars
                Train,         --  three-car electric trains
                Ferry_Route,   --  car ferries
                Shipping);     --  cargo ships

   --  Points: in the local ENU frame given by Origin (ECEF) and To_ECEF (ENU -> ECEF).
   --  Spacing_M: mean distance between vehicles at the Medium level.
   --  Side_M: drive this far to the right of the polyline.  Owner groups lanes for removal.
   procedure Add_Lane (Owner : String; Cat : Activity.Category; Kind : Mix;
                       Origin : Vec3; To_ECEF : Mat3; Points : Point_Vectors.Vector;
                       Speed_Kmh, Spacing_M : Real; Side_M : Real := 0.0;
                       Tint : Vec3 := (0.1, 0.15, 0.35));
   procedure Remove_Owner (Owner : String);

   --  Cam: camera position (ECEF)
   procedure Update (Cam : Vec3; Dt : Real);
   --  Near: the near depth pass (only vehicles within ~800 m), else the far pass
   procedure Draw (Near : Boolean);
   procedure Draw_Lights (Near : Boolean);

   function Vehicle_Count (Cat : Activity.Category) return Natural;
end Movers;
