-- ***************************************************************************
--                     Ada Flight Simulator - ATC flight test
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

--  A flight with ATC, headless: Stockholm Arlanda to Visby in the twin-jet.
--  A scripted take-off, then the autopilot in route mode with the speeds and
--  altitudes of the controller, onto the ILS; a scripted flare and landing.
--  (The two fields are about the same height: without scenery the ground
--  stays at the height of the departure field.)
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Aircraft;    use Aircraft;
with Airports;
with Atc_Flight;
with Atc_Traffic;
with Autopilot; use type Autopilot.Lateral_Mode; use type Autopilot.Vertical_Mode;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Nav;
with Weather;
with Geo;
with Math3D;      use Math3D;

procedure Atc_Test is
   S : State;
   C : Controls;
   W : Weather.Conditions;
   T : Real := 0.0;
   Dt : constant Real := 0.02;
   Failed : Natural := 0;
   Dep, Dest : Natural;
   Lat, Lon, Elev, Hdg : Real;
   Chosen : Unbounded_String;
   AP_On, Captured, AP_Off : Boolean := False;
   Heard : array (1 .. 9) of Boolean := (others => False);
   Keys  : constant array (1 .. 9) of access constant String :=
     (new String'("delivery"), new String'("cleared for take-off"), new String'("departure: radar contact"),
      new String'("approach: descend"), new String'("approach runway"), new String'("cleared to land"),
      new String'("Landed at"), new String'("You: request higher"), new String'("Climb FL1"));
   RB_Delay : Real := 0.0;
   Asked    : Boolean := False;
   Readbacks : Natural := 0;
   Off_Dist, Off_Cross : Real := 0.0;
   E0, P0 : Real := 0.0;                 --  elevator and pitch when the autopilot lets go
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));
   function Has (S, Sub : String) return Boolean is (Ada.Strings.Fixed.Index (S, Sub) > 0);
begin
   Airports.Load ("cache");
   --  every station reports this (no network): light wind along Visby's runway 03
   Weather.Set_Fixed_Metar ("ESSV 221150Z 03008KT 9999 FEW030 05/01 Q1012");
   Dep := Airports.Find ("ESSA");
   Dest := Airports.Find ("ESSV");
   Airports.Runway_Start (Dep, "", 0.0, Lat, Lon, Elev, Hdg, Chosen);
   Load_Model ("data/aircraft/b737.acf");
   Reset (S, Lat, Lon, Elev, Hdg);
   C := (others => <>);
   C.Parking_Brake := False;
   C.Gear_Down := True;
   C.Flaps := Current.Takeoff_Flaps;
   Step (S, C, W, 0.01);
   Atc_Flight.Start (Dep, Dest, To_String (Chosen), Lat, Lon, Hdg, "b737");
   Put_Line ("  from runway " & To_String (Chosen) & " at ESSA");
   while T < 3.0 * 3600.0 loop
      Atc_Flight.Update (Dt, S);
      Atc_Traffic.Update (Dt, S);
      declare
         M : constant String := Atc_Flight.Take_Message;
      begin
         if M /= "" then
            Put_Line ("  [" & Img (T / 60.0) & " min] " & M);
            for K in Keys'Range loop
               if Has (M, Keys (K).all) then
                  Heard (K) := True;
               end if;
            end loop;
         end if;
      end;
      exit when Has (Atc_Flight.Status (1), "landed") or else S.Crashed;
      --  read back each clearance 3 s after it (Enter)
      if Has (Atc_Flight.Status (5), "Enter: read back") then
         RB_Delay := RB_Delay + Dt;
         if RB_Delay > 3.0 then
            Atc_Flight.Talk;
            Readbacks := Readbacks + 1;
            RB_Delay := 0.0;
         end if;
      else
         RB_Delay := 0.0;
      end if;
      --  in the climb: ask for a higher level (Tab until it is offered, Enter)
      if not Asked and then T > 240.0 and then Has (Atc_Flight.Status (5), "Tab:") then
         for K in 1 .. 6 loop
            Atc_Flight.Next_Request;
            exit when Has (Atc_Flight.Status (5), "request higher");
         end loop;
         Atc_Flight.Talk;
         Asked := True;
      end if;
      --  the pilot
      if not AP_On then
         --  take-off: full power after the take-off clearance, rotate at 150 kt
         if Heard (2) then
            C.Throttle := 1.0;
            C.Elevator := (if S.IAS_Kt > 150.0 or else not S.On_Ground
                           then Clamp (0.05 * (12.0 - S.Pitch), -0.5, 0.5) else 0.0);
            C.Aileron := Clamp (-0.02 * S.Roll, -0.3, 0.3);
         end if;
         if S.AGL > 15.0 then
            C.Gear_Down := False;
         end if;
         if S.AGL > 400.0 then
            C.Flaps := 0;
            C.Elevator := 0.0;
            Check (Autopilot.Toggle (S) = "", "autopilot on");
            Check (Autopilot.Toggle_AT (S) = "", "autothrottle on");
            Autopilot.Lateral := Autopilot.Route;
            AP_On := True;
         end if;
      elsif not AP_Off then
         --  what the sim does each frame: the route, the altitude and the speed of ATC
         if Autopilot.Lateral = Autopilot.Route then
            if Atc_Flight.Route_Active then
               Autopilot.Route_Hdg := Atc_Flight.Steer_Heading;
            else
               Autopilot.Lateral := Autopilot.Heading;
               Autopilot.Hdg_Bug := Real'Rounding (S.Heading);
            end if;
         end if;
         if Autopilot.Vertical /= Autopilot.Glide_Slope then
            Autopilot.Set_Target_Altitude (Atc_Flight.Assigned_Ft, S.Alt / 0.3048);
         end if;
         Autopilot.Spd_Sel := Real'Rounding (Atc_Flight.Target_Kt (S));
         --  flaps and gear on the approach
         if Heard (5) then
            C.Flaps := Natural'Max (C.Flaps, 5);
         end if;
         if Heard (6) then
            C.Flaps := 7;
            C.Gear_Down := True;
         end if;
         if Autopilot.Lateral = Autopilot.Loc and then Autopilot.Vertical = Autopilot.Glide_Slope then
            Captured := True;
         end if;
         Autopilot.Update (S, C, 0.0, Dt);
         if not Autopilot.Engaged then
            AP_Off := True;
            Autopilot.AT_Engaged := False;
            E0 := C.Elevator;
            P0 := S.Pitch;
            declare
               St : constant Nav.Station := Nav.NAV1;
               N, E : Real;
               Cr : constant Real := St.Course * Deg;
            begin
               Off_Dist := Geo.Distance (S.Lat, S.Lon, St.Thr_Lat, St.Thr_Lon);
               N := (S.Lat - St.Thr_Lat) * 110_540.0;
               E := (S.Lon - St.Thr_Lon) * 111_320.0 * Cos (St.Thr_Lat * Deg);
               Off_Cross := -N * Sin (Cr) + E * Cos (Cr);
               Put_Line ("  autopilot off" & Img (Off_Dist) & " m from the threshold," & Img (Off_Cross)
                         & " m off the centre line, IAS" & Img (S.IAS_Kt) & " kt, sink"
                         & Img (S.V_NED.Z * 196.85) & " fpm");
            end;
         end if;
      else
         --  flare by hand: idle, nose up a little, wings level; brakes on the ground
         C.Throttle := 0.0;
         declare
            Want : constant Real := Clamp (S.AGL * 0.12, 0.6, 4.0);     --  sink, m/s
            --  like the autopilot's pitch law, from where it left off: nose up while sinking too fast
            Pitch_T : constant Real := P0 + Clamp (2.0 * (S.V_NED.Z - Want), -2.0, 6.0);
         begin
            C.Elevator := Clamp (E0 + 0.05 * (Pitch_T - S.Pitch) - 0.045 * S.Omega.Y / Deg, -0.6, 0.8);
         end;
         C.Aileron := Clamp (-0.02 * S.Roll, -0.3, 0.3);
         if S.On_Ground then
            C.Brake := 0.6;
            C.Elevator := 0.0;
         end if;
      end if;
      Step (S, C, W, Dt);
      T := T + Dt;
      if S.Crashed then
         Put_Line ("  crash: pitch" & Img (S.Pitch) & " roll" & Img (S.Roll) & " sink" & Img (S.V_NED.Z * 196.85)
                   & " fpm AGL" & Img (S.AGL) & " IAS" & Img (S.IAS_Kt));
      end if;
   end loop;
   for K in 1 .. 3 loop
      Put_Line ("  | " & Atc_Flight.Status (K));
   end loop;
   Check (not S.Crashed, "no crash");
   for K in Keys'Range loop
      Check (Heard (K), "heard: " & Keys (K).all);
   end loop;
   Check (Captured, "the autopilot captured the localizer and the glide slope");
   Check (AP_Off and then Off_Dist < 3_000.0 and then abs Off_Cross < 30.0,
          "on the centre line at 100 ft");
   Check (Has (Atc_Flight.Status (3), " 0 corrections"), "no corrections for the autopilot");
   Check (Has (Atc_Flight.Status (3), " 0 read-backs missed") and then Readbacks >= 8,
          "every clearance read back (" & Img (Real (Readbacks)) & " )");
   Atc_Flight.Stop;

   --  fog at the destination: below minimums, the controller says so and, with
   --  no decision from the pilot, diverts the flight to the alternate
   Put_Line ("=== fog at the destination");
   declare
      Heard_Below, Heard_Divert : Boolean := False;
   begin
      Load_Model ("data/aircraft/b737.acf");
      Reset (S, 58.90, 18.35, 40.0, 180.0);           --  150 km north of Visby
      S.Alt := 15_000.0 * 0.3048;
      S.Q := From_Euler (0.0, 1.0 * Deg, 180.0 * Deg);
      S.V_NED := (-280.0 * 0.5144, 0.0, 0.0);
      S.Gear_Pos := 0.0;
      C := (others => <>);
      C.Gear_Down := False;
      C.Throttle := 0.6;
      Step (S, C, W, 0.1);
      Atc_Flight.Start (Dep, Dest, "01L", Lat, Lon, Hdg, "b737", Atc_Flight.Fog_At_Destination);
      Check (Autopilot.Toggle (S) = "", "autopilot on");
      Check (Autopilot.Toggle_AT (S) = "", "autothrottle on");
      Autopilot.Lateral := Autopilot.Route;
      T := 0.0;
      while T < 40.0 * 60.0 and then not Heard_Divert loop
         Atc_Flight.Update (Dt, S);
         declare
            M : constant String := Atc_Flight.Take_Message;
         begin
            if M /= "" then
               Put_Line ("  [" & Img (T / 60.0) & " min] " & M);
               Heard_Below := Heard_Below or else Has (M, "below minimums");
               Heard_Divert := Heard_Divert or else Has (M, "Divert to");
            end if;
         end;
         if Has (Atc_Flight.Status (5), "Enter: read back") then
            Atc_Flight.Talk;
         end if;
         if Autopilot.Lateral = Autopilot.Route and then Atc_Flight.Route_Active then
            Autopilot.Route_Hdg := Atc_Flight.Steer_Heading;
         end if;
         Autopilot.Set_Target_Altitude (Atc_Flight.Assigned_Ft, S.Alt / 0.3048);
         Autopilot.Spd_Sel := Real'Rounding (Atc_Flight.Target_Kt (S));
         Autopilot.Update (S, C, 0.0, Dt);
         Step (S, C, W, Dt);
         T := T + Dt;
      end loop;
      Put_Line ("  | " & Atc_Flight.Status (1));
      Put_Line ("  | " & Atc_Flight.Status (4));
      Check (Heard_Below, "told: below minimums");
      Check (Heard_Divert and then not Has (Atc_Flight.Status (1), "ESSV"), "diverted to the alternate");
      Atc_Flight.Stop;
   end;

   --  the other aircraft on the frequency
   Put_Line ("=== traffic on the frequency");
   declare
      procedure Same (Got, Want : String) is
      begin
         Check (Got = Want, """" & Got & """");
      end Same;
   begin
      Same (Atc_Traffic.Spoken_Callsign ("SAS472  "), "Scandinavian four seven two");
      Same (Atc_Traffic.Spoken_Callsign ("BAW19K"), "Speedbird one niner Kilo");
      Same (Atc_Traffic.Spoken_Callsign ("SEKMA"), "Sierra Echo Kilo Mike Alpha");
      Same (Atc_Traffic.Advisory (90.0, 150.0, 6_200.0, 5_000.0, 6_000.0, 270.0),
            "two o'clock, 6 kilometres, opposite direction, one thousand feet above");
      Same (Atc_Traffic.Advisory (0.0, 355.0, 3_000.0, 9_000.0, 8_900.0, 80.0),
            "twelve o'clock, 3 kilometres, crossing left to right, same level");
   end;

   --  the ready-made flights: each must plan, with a clearance
   Put_Line ("=== ready-made flights");
   for F of Atc_Flight.Presets loop
      declare
         A : constant Natural := Airports.Find (F.From);
         B : constant Natural := Airports.Find (F.To);
         Got : Boolean := False;
      begin
         Check (A /= 0 and then B /= 0, F.From & " - " & F.To & " known");
         if A /= 0 and then B /= 0 then
            Airports.Runway_Start (A, "", 0.0, Lat, Lon, Elev, Hdg, Chosen);
            Load_Model ("data/aircraft/" & F.Aircraft_Id.all & ".acf");
            Reset (S, Lat, Lon, Elev, Hdg);
            C := (others => <>);
            Step (S, C, W, 0.01);
            Atc_Flight.Start (A, B, To_String (Chosen), Lat, Lon, Hdg, F.Aircraft_Id.all);
            for K in 1 .. 250 loop
               Atc_Flight.Update (Dt, S);
               declare
                  M : constant String := Atc_Flight.Take_Message;
               begin
                  if M /= "" then
                     Put_Line ("    " & M);
                     Got := Got or else Has (M, "delivery");
                  end if;
               end;
            end loop;
            Put_Line ("    " & Atc_Flight.Status (2));
            Check (Got, "clearance for " & F.Title.all);
            Atc_Flight.Stop;
         end if;
      end;
   end loop;

   if Failed = 0 then
      Put_Line ("atc_test: all passed");
   else
      Put_Line ("atc_test:" & Failed'Image & " failed");
   end if;
end Atc_Test;
