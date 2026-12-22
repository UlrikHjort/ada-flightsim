-- ***************************************************************************
--                     Ada Flight Simulator - Night test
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


--  The sun and the moon against known events of 2026 (full, new and quarter
--  moon, the eclipse of 12 August), the time of day for a flight, moonlight.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Math3D;     use Math3D;
with Render_Ctx;
with Sky;
with Weather;

procedure Night_Test is
   Failed : Natural := 0;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));
   Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2000, 1, 1, 12, 0, 0, 0.0, Time_Zone => 0);
   function J (Mo, D, H, Mi : Natural) return Real is
     (Real (Ada.Calendar.Formatting.Time_Of (2026, Mo, D, H, Mi, 0, 0.0, Time_Zone => 0) - Epoch));
   function Alt (V : Vec3) return Real is (Arcsin (V.Z) / Deg);
   Kas_Lat : constant := 55.618;
   Kas_Lon : constant := 12.656;
   T : Real;
begin
   Put_Line ("=== the moon");
   Check (Sky.Moon_Lit (J (12, 24, 1, 28)) > 0.99, "full moon 24 December 2026");
   Check (Sky.Moon_Lit (J (12, 9, 0, 52)) < 0.01, "new moon 9 December 2026");
   Check (abs (Sky.Moon_Lit (J (12, 17, 5, 43)) - 0.5) < 0.02, "first quarter 17 December 2026");
   --  the total eclipse of 12 August 2026, Reykjavik, about 17:48 UTC
   T := J (8, 12, 17, 48);
   declare
      Sep : constant Real := Arccos (Dot (Sky.Sun_ENU (64.15, -21.94, T), Sky.Moon_ENU (64.15, -21.94, T))) / Deg;
   begin
      Put_Line ("  sun to moon" & Img (Sep * 60.0) & " arc minutes, altitude" & Img (Alt (Sky.Sun_ENU (64.15, -21.94, T))));
      Check (Sep < 0.7, "the moon is at the sun in the eclipse of 12 August 2026");
   end;

   Put_Line ("=== the time of day at Kastrup, 22 December");
   T := J (12, 22, 11, 0);
   Check (abs (Sky.Nearest (Sky.Noon, Kas_Lat, Kas_Lon, T) - J (12, 22, 11, 8)) < 300.0, "noon 11:08 UTC");
   Check (abs (Sky.Nearest (Sky.Sunset, Kas_Lat, Kas_Lon, T) - J (12, 22, 14, 39)) < 300.0, "sunset 14:39 UTC");
   Check (Alt (Sky.Sun_ENU (Kas_Lat, Kas_Lon, Sky.Nearest (Sky.Midnight, Kas_Lat, Kas_Lon, T))) < -50.0, "night");
   Check (Sky.Nearest (Sky.Sunset, 69.65, 18.96, T) = T, "Tromsø: no sunset, the clock stays");

   Put_Line ("=== moonlight");
   declare
      W : Weather.Conditions;
      function Light (T : Real; Metar : String) return Real is
      begin
         Weather.Parse_Metar (Metar, W);
         Sky.Set_Lighting (W, Sky.Sun_ENU (Kas_Lat, Kas_Lon, T), Sky.Moon_ENU (Kas_Lat, Kas_Lon, T),
                           Kas_Lat, Kas_Lon, 100.0);
         return Render_Ctx.Frame.Sun_Color.Y;
      end Light;
      Clear    : constant String := "EKCH 240020Z 24010KT CAVOK 05/01 Q1013";
      Overcast : constant String := "EKCH 240020Z 24010KT 9999 OVC020 05/01 Q1013";
      Full : constant Real := Light (J (12, 24, 0, 0), Clear);
      Prev, Step : Real;
   begin
      Check (Full > 0.08 and then Full < 0.2, "a full moon lights the ground a little");
      Check (Light (J (12, 24, 0, 0), Overcast) < 0.2 * Full, "not under an overcast");
      Check (Light (J (12, 9, 0, 0), Clear) < 0.01, "dark at new moon");
      Check (Light (J (12, 22, 11, 0), Clear) > 0.5, "the sun by day");
      --  through the evening of the 23rd: no jump where the moon takes over
      Prev := Light (J (12, 23, 14, 0), Clear);
      Step := 0.0;
      for K in 1 .. 240 loop
         declare
            L : constant Real := Light (J (12, 23, 14, 0) + Real (K) * 60.0, Clear);
         begin
            Step := Real'Max (Step, abs (L - Prev));
            Prev := L;
         end;
      end loop;
      Check (Step < 0.03, "no jump from sunlight to moonlight");
   end;
   if Failed = 0 then
      Put_Line ("night_test: all passed");
   else
      Put_Line ("night_test:" & Failed'Image & " failed");
   end if;
end Night_Test;
