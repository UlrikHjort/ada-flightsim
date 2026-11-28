-- ***************************************************************************
--                      Ada Flight Simulator - Traffic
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

--  Live air traffic: real aircraft around the camera from open ADS-B data
--  (adsb.lol, ODbL), polled by a background task.  Between position reports
--  every aircraft is dead-reckoned along its track and blended smoothly onto
--  the next report.  Drawn with procedural models, navigation lights,
--  beacons, strobes and landing lights.  The density follows
--  Activity.Levels (Air_Traffic).
with Math3D; use Math3D;

package Traffic is

   procedure Start;      --  background poller (call once, after Net.Init)
   procedure Init_GL;

   --  per frame, main thread; QNH for pressure altitude -> altitude above sea level
   procedure Update (Cam_Lat, Cam_Lon : Real; QNH_HPa : Real; Dt : Real);
   procedure Draw;          --  in each render pass, with the opaque scenery
   procedure Draw_Lights;   --  in each render pass, with the other lights

   --  For the HUD: every aircraft being shown.  Sx, Sy: screen position in pixels
   --  (valid when On_Screen); Dist_M: distance from the camera.
   type Target_Info is record
      Lat, Lon      : Real;
      Alt_Ft        : Real;      --  above sea level
      Track_Deg     : Real;
      Gs_Kt         : Real;
      On_Ground     : Boolean;
      On_Screen     : Boolean;
      Sx, Sy        : Real;
      Dist_M        : Real;
   end record;
   procedure For_Each (Handle : not null access procedure (T : Target_Info; Callsign, Type_Code : String));

   --  "", or a short status such as "Traffic: 23 aircraft" / "Traffic: no connection"
   function Status return String;
   --  True once data arrived (or the traffic level is Off / the connection failed)
   function Settled return Boolean;
end Traffic;
