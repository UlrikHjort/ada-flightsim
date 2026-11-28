-- ***************************************************************************
--                      Ada Flight Simulator - Precip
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

--  Rain and snow particles around the camera (from METAR present weather),
--  generated in the vertex shader; drift with the wind, streak with speed.
with Math3D; use Math3D;
with Weather;

package Precip is
   procedure Init_GL;

   --  0 .. 1: how hard it is raining or snowing here (0 above the clouds)
   function Intensity (W : Weather.Conditions; Cam_Alt : Real) return Real;

   --  Air_Vel_ENU: aircraft velocity relative to the ground (camera ENU, m/s)
   procedure Draw (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real; Air_Vel_ENU : Vec3);
end Precip;
