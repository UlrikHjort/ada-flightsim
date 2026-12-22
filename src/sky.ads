-- ***************************************************************************
--                        Ada Flight Simulator - Sky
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

--  Sky dome, sun position/lighting and METAR cloud layers
with Math3D; use Math3D;
with Weather;

package Sky is

   --  Sun direction in local ENU for a UTC instant (seconds since J2000 epoch)
   function Sun_ENU (Lat, Lon : Real; Seconds_J2000 : Real) return Vec3;

   --  The moon: direction (seen from the surface) and the lit part of its disc, 0 new .. 1 full
   function Moon_ENU (Lat, Lon : Real; Seconds_J2000 : Real) return Vec3;
   function Moon_Lit (Seconds_J2000 : Real) return Real;

   --  Noon, sunset or the middle of the night nearest to an instant (within
   --  12 hours of it); the instant itself where the sun does not set
   type Day_Part is (Noon, Sunset, Midnight);
   function Nearest (Part : Day_Part; Lat, Lon : Real; Seconds_J2000 : Real) return Real;

   --  Seconds since 2000-01-01 12:00 UTC, now, plus offset in hours
   function Now_J2000 (Offset_Hours : Real := 0.0) return Real;

   --  Fill Render_Ctx.Frame lighting/fog fields from the sun and weather
   --  (at night the directional light is the moon's)
   procedure Set_Lighting (W : Weather.Conditions; Sun, Moon : Vec3; Cam_Lat, Cam_Lon, Cam_Alt : Real);

   --  1 in or under a thunderstorm's clouds, fading to 0 from the top of the
   --  highest broken/overcast/CB layer to 600 m above it (lightning and thunder)
   function Storm_Below (W : Weather.Conditions; Alt : Real) return Real;

   --  0 .. 1: how deep inside cloud a point is (same noise as the drawn clouds)
   function Inside_Cloud (W : Weather.Conditions; Lat, Lon, Alt : Real) return Real;

   procedure Init_GL;
   --  Inv_Eye: rotation eye -> camera ENU world; Tan_Half_Fov, Aspect of projection
   procedure Draw_Background (Inv_Eye : Mat3; Tan_Half_Fov, Aspect : Real);
   --  Cloud layers (transparent, after opaque scene)
   procedure Draw_Clouds (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real);

   --  lowest cloud layer into Render_Ctx.Frame for the water reflections (Enabled: detail level)
   procedure Set_Reflection (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real; Enabled : Boolean);

   Night : Real := 0.0;   --  0 day .. 1 night (set by Set_Lighting)
end Sky;
