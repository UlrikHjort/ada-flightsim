-- ***************************************************************************
--                      Ada Flight Simulator - Weather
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

--  Real-world weather: METAR/TAF from aviationweather.gov (NOAA AWC).
--  A background task keeps the nearest station's report up to date.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Math3D; use Math3D;

package Weather is

   type Cover_Kind is (Clear, Few, Scattered, Broken, Overcast, Obscured);

   type Cloud_Layer is record
      Cover   : Cover_Kind := Clear;
      Base_M  : Real := 0.0;        --  metres AGL (above station)
      Cb      : Boolean := False;   --  cumulonimbus / towering cumulus
   end record;
   type Layer_Array is array (1 .. 4) of Cloud_Layer;

   type Conditions is record
      Valid        : Boolean := False;
      Station      : Unbounded_String;
      Raw_Metar    : Unbounded_String;
      Raw_Taf      : Unbounded_String;
      Station_Lat, Station_Lon, Station_Elev : Real := 0.0;
      Wind_From    : Real := 0.0;      --  deg true
      Wind_Kt      : Real := 0.0;
      Gust_Kt      : Real := 0.0;
      Visibility_M : Real := 20_000.0;
      Temp_C       : Real := 15.0;
      Dewpoint_C   : Real := 5.0;
      QNH_HPa      : Real := 1013.25;
      Layers       : Layer_Array;
      N_Layers     : Natural := 0;
      Rain, Snow, Drizzle, Thunder, Fog, Mist : Boolean := False;
      Intensity    : Integer := 0;     --  -1 light, 0 moderate, +1 heavy
      Blended      : Natural := 0;     --  number of stations blended (0 = single report)
   end record;

   --  Parse a raw METAR string (station position fields left untouched)
   procedure Parse_Metar (Raw : String; C : in out Conditions);

   --  Start background updates (call after Airports.Load)
   procedure Start;
   procedure Set_Position (Lat, Lon : Real);
   --  Force a specific station (e.g. from the command line); "" = nearest
   procedure Set_Station (Ident : String);
   --  Use a fixed METAR instead of live data (testing / offline)
   procedure Set_Fixed_Metar (Raw : String);
   function Current return Conditions;
   procedure Refresh_Now;            --  fetch / re-parse immediately
   function Fixed_Metar return String;
   function Forced_Station return String;
   procedure Shutdown;

   --  The report of one station, fetched in the background (a flight's
   --  destination or alternate): Request_Report starts it, Report gives it
   --  once there (Ready); Raw = "" when the station has none.  With a fixed
   --  METAR every station reports that.
   procedure Request_Report (Ident : String);
   procedure Report (Ident : String; Raw : out Unbounded_String; Ready : out Boolean);

   --  Wind vector (m/s, North-East-Down, the direction the air moves to)
   --  at a height above ground, including a simple boundary-layer profile.
   function Wind_NED (C : Conditions; AGL : Real) return Vec3;

   --  Turbulence intensity (standard deviation of gust velocity, m/s) at a
   --  height above ground / altitude MSL: mechanical (wind, gusts) near the
   --  ground, in-cloud, and convective (CB / thunderstorms).
   function Turbulence_Sigma (C : Conditions; AGL, Alt : Real) return Real;
end Weather;
