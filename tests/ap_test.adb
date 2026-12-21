-- ***************************************************************************
--                      Ada Flight Simulator - Ap_Test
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

--  Autopilot: altitude hold, heading change, climb with altitude capture, autothrottle
with Ada.Text_IO; use Ada.Text_IO;
with Aircraft;    use Aircraft;
with Autopilot;
with Weather;
with Math3D;      use Math3D;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Net;
with Airports;
with Geo;
with Nav;

procedure Ap_Test is
   package R_IO is new Float_IO (Real);
   S : State;
   C : Controls;
   W : Weather.Conditions;
   Failed : Natural := 0;
   procedure P (L : String; X : Real; Aft : Natural := 0) is
   begin
      Put (" " & L & "="); R_IO.Put (X, 1, Aft, 0);
   end P;
   procedure Show (L : String) is
   begin
      Put (L); P ("t", S.Time); P ("alt", S.Alt / 0.3048); P ("hdg", S.Heading); P ("IAS", S.IAS_Kt);
      P ("VS", S.VS_Fpm); P ("pitch", S.Pitch, 1); P ("roll", S.Roll, 1); P ("thr", C.Throttle, 2);
      P ("p", S.Omega.X / Deg, 1); P ("ail", C.Aileron, 2); New_Line;
   end Show;
   procedure Run (Secs : Real) is
      T : Real := 0.0;
   begin
      while T < Secs loop
         Autopilot.Update (S, C, 0.0, 0.02);
         Step (S, C, W, 0.02);
         T := T + 0.02;
      end loop;
   end Run;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Hdg_Err (Target : Real) return Real is
      D : Real := S.Heading - Target;
   begin
      while D > 180.0 loop D := D - 360.0; end loop;
      while D < -180.0 loop D := D + 360.0; end loop;
      return abs D;
   end Hdg_Err;
   procedure Air (File : String; Alt_Ft, Kts, Thr : Real) is
   begin
      Load_Model (File);
      Reset (S, 55.62, 12.65, 5.0, 90.0);
      S.Alt := Alt_Ft * 0.3048;
      S.Q := From_Euler (0.0, 2.0 * Deg, 90.0 * Deg);
      S.V_NED := (0.0, Kts * 0.5144, 0.0);
      S.Gear_Pos := 0.0;
      C := (others => <>);
      C.Parking_Brake := False;
      C.Gear_Down := False;
      C.Throttle := Thr;
      Run (1.0);
   end Air;
   procedure Exercise (Name, File : String; Alt_Ft, Kts, Thr, Spd : Real) is
      Msg : constant String := (if True then "" else "");
      pragma Unreferenced (Msg);
   begin
      Put_Line ("=== " & Name);
      Air (File, Alt_Ft, Kts, Thr);
      Check (Autopilot.Toggle (S) = "", "engage");
      Run (40.0);
      Show ("  hold      ");
      Check (abs (S.Alt / 0.3048 - Autopilot.Alt_Sel) < 100.0, "altitude held");
      Autopilot.Bump_Heading (90.0);
      Run (150.0);
      Show ("  hdg +90   ");
      Check (Hdg_Err (180.0) < 5.0, "turned to 180");
      Check (abs (S.Alt / 0.3048 - Autopilot.Alt_Sel) < 150.0, "altitude held in the turn");
      Autopilot.Bump_Altitude (1000.0);
      Check (Autopilot.AT_Engaged or else Autopilot.Toggle_AT (S) = "", "autothrottle");
      Autopilot.Spd_Sel := Spd;
      Run (180.0);
      Show ("  climb     ");
      Check (abs (S.Alt / 0.3048 - Autopilot.Alt_Sel) < 100.0, "climbed and captured");
      Check (abs (S.IAS_Kt - Spd) < 10.0, "speed held");
      Autopilot.Disengage;
      Autopilot.AT_Engaged := False;
   end Exercise;
   --  ILS approach: 15 km out, 1.5 km right of the centre line, 30 degrees intercept
   procedure Approach (Name, File : String; Kts, Thr, Flaps : Real) is
      St   : Nav.Station;
      Lat, Lon : Real;
      Back : Real;
      Worst_Loc, Worst_GS : Real := 0.0;
   begin
      Put_Line ("=== ILS approach, " & Name);
      Load_Model (File);
      St := Nav.NAV1;
      Back := (St.Course + 180.0) * Deg;
      Lat := St.Thr_Lat;
      Lon := St.Thr_Lon;
      Geo.Offset (Lat, Lon, 15_000.0 * Sin (Back) + 1_500.0 * Cos (St.Course * Deg),
                  15_000.0 * Cos (Back) - 1_500.0 * Sin (St.Course * Deg));
      Reset (S, Lat, Lon, 5.0, St.Course - 30.0);
      S.Alt := 2_500.0 * 0.3048;
      S.Q := From_Euler (0.0, 4.0 * Deg, (St.Course - 30.0) * Deg);
      S.V_NED := (Kts * 0.5144 * Cos ((St.Course - 30.0) * Deg), Kts * 0.5144 * Sin ((St.Course - 30.0) * Deg), 0.0);
      C := (others => <>);
      C.Parking_Brake := False;
      C.Throttle := Thr;
      C.Flaps := Natural (Flaps);
      S.Flap_Deg := Flap_Angle (C.Flaps);     --  already configured for the approach
      C.Gear_Down := True;
      S.Gear_Pos := 1.0;
      Run (1.0);
      Check (Autopilot.Toggle (S) = "", "engage");
      Check (Autopilot.Toggle_AT (S) = "", "autothrottle");
      Autopilot.Spd_Sel := Kts;
      Check (Autopilot.Arm_Approach (S) = "", "approach armed");
      declare
         T : Real := 0.0;
      begin
         while Autopilot.Engaged and then T < 600.0 loop
            Autopilot.Update (S, C, 0.0, 0.02);
            Step (S, C, W, 0.02);
            T := T + 0.02;
            if Autopilot."=" (Autopilot.Vertical, Autopilot.Glide_Slope) and then S.AGL < 600.0 then
               declare
                  I : constant Nav.Indication := Nav.NAV1_Indication (S);
               begin
                  Worst_Loc := Real'Max (Worst_Loc, abs I.Needle);
                  Worst_GS := Real'Max (Worst_GS, abs I.GS_Needle);
               end;
            end if;
         end loop;
      end;
      Show ("  handover  ");
      Check (Autopilot.Take_Message'Length > 0 and then S.AGL < 40.0, "followed the ILS down to 100 ft");
      Put ("  worst needles below 2000 ft: loc"); R_IO.Put (Worst_Loc, 1, 2, 0);
      Put ("  gs"); R_IO.Put (Worst_GS, 1, 2, 0); New_Line;
      Check (Worst_Loc < 0.3 and then Worst_GS < 0.4, "stayed on the localizer and glide slope");
      Autopilot.Disengage;
      Autopilot.AT_Engaged := False;
   end Approach;
begin
   W.Valid := True;
   Exercise ("Cessna 172", "data/aircraft/c172.acf", 3000.0, 100.0, 0.7, 100.0);
   Exercise ("F-16", "data/aircraft/f16.acf", 10000.0, 350.0, 0.75, 350.0);
   Exercise ("Gripen C class", "data/aircraft/gripen.acf", 1500.0, 300.0, 0.6, 300.0);
   Exercise ("737-800 class", "data/aircraft/b737.acf", 10000.0, 250.0, 0.5, 250.0);
   Exercise ("MD-82 class", "data/aircraft/md82.acf", 10000.0, 250.0, 0.55, 250.0);
   Exercise ("747-400 class", "data/aircraft/b747.acf", 10000.0, 250.0, 0.5, 250.0);
   Net.Init;
   Airports.Load ("cache");
   for St of Nav.Nearby (55.618, 12.656, Nav.ILS, 10.0, 10) loop
      if Integer (St.Course) in 215 .. 225 then
         Nav.Tune (St);
      end if;
   end loop;
   Put_Line ("Tuned " & Nav.Label (Nav.NAV1));
   Approach ("Cessna 172", "data/aircraft/c172.acf", 90.0, 0.5, 1.0);
   Approach ("737-800 class", "data/aircraft/b737.acf", 145.0, 0.5, 7.0);
   Approach ("MD-82 class", "data/aircraft/md82.acf", 140.0, 0.5, 3.0);
   Approach ("747-400 class", "data/aircraft/b747.acf", 150.0, 0.5, 5.0);
   if Failed = 0 then
      Put_Line ("ap_test: all passed");
   else
      Put_Line ("ap_test:" & Failed'Image & " FAILED");
      raise Program_Error;
   end if;
end Ap_Test;
