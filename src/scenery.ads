-- ***************************************************************************
--                      Ada Flight Simulator - Scenery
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

--  Man-made scenery:
--   * runways for every airport near the camera (OurAirports, global),
--     with procedural markings and runway lights
--   * OpenStreetMap features from cache/scenery/*.osf files (fetched by
--     tools/fetch_osm.py on first run): bridges; with --no-osm also
--     taxiways, aprons and buildings
with Math3D; use Math3D;

package Scenery is

   --  Load all .osf files in Dir (CPU side)
   procedure Load_OSM_Dir (Dir : String);
   --  Load <Data_Dir>/scenery and <Cache_Dir>/scenery; if the Øresund file is missing,
   --  fetch it in the background (tools/fetch_osm.py) and load it when it arrives
   procedure Load_Scenery (Data_Dir, Cache_Dir : String);

   procedure Init_GL;

   --  Per frame: rebuild the runway layer when the camera moved far
   procedure Update (Cam_Lat, Cam_Lon : Real);

   procedure Draw;          --  opaque geometry
   procedure Draw_Lights;   --  additive light points (after everything opaque)

   --  Shared shaders for other renderers (aircraft model etc.)
   procedure Begin_Lit (Model : Mat4);      --  lit (pos, normal, colour) meshes
   --  colour for vertices painted magenta (1, 0, 1), after Begin_Lit
   procedure Set_Tint (C : Vec3);
   --  after Begin_Lit: next object (cheaper than another Begin_Lit)
   procedure Set_Lit_Model (Model : Mat4);
   --  Light points: a1 = (size, kind, blink).  blink 0 steady, 1 slow, 2 strobe, 3 beacon.
   --  kind 1: normal (dimmed by day),
   --  2: always bright (afterburner), 0.5: only at night (street lights),
   --  3: aircraft lights (visible to 80 km at night)
   procedure Begin_Lights (Model : Mat4);   --  light points; call End_Lights after
   --  between Begin_Lights and End_Lights: next object, with its own blink phase
   procedure Set_Light_Model (Model : Mat4; Time_Offset : Real);
   procedure End_Lights;
   procedure Begin_Decal (Model : Mat4);    --  runway/taxiway/apron decals; call End_Decal after
   procedure End_Decal;

   --  When OSM vector tiles supply buildings, taxiways and aprons worldwide,
   --  only bridges are taken from the .osf scenery files
   Bridges_Only : Boolean := False;

   --  Simulated date (each frame): lights the Øresund Bridge pylon tops like advent
   --  candles, one more each Advent Sunday, all four until 1 January;
   --  lit 15:00 - 08:00 local time
   procedure Set_Date (Seconds_J2000 : Real);
   function Advent_Candles (Seconds_J2000 : Real) return Natural;

   --  True near a hand-modelled structure (bridge pylons): OSM buildings there are skipped,
   --  because OSM maps the pylons as tall buildings.  Safe to call from worker tasks.
   function Hand_Modelled (Lat, Lon : Real) return Boolean;

   --  surface wind for the wind socks (set every frame from the weather)
   Wind_From_Deg, Wind_Kt, Gust_Kt : Real := 0.0;

   --  0 = day, 1 = night (controls light intensity)
   Night_Factor : Real := 0.0;
end Scenery;
