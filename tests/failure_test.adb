-- ***************************************************************************
--                     Ada Flight Simulator - Failures test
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

--  Failures, headless: an engine out in the twin-jet (less thrust, the nose
--  yaws towards the dead engine), in the single (no power, the propeller
--  windmills), an engine fire (put out by the extinguisher; left burning it
--  destroys the aircraft), the hydraulics (flaps stuck, the gear only by the
--  alternate extension), and the mayday call to the controller.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Aircraft;    use Aircraft;
with Airports;
with Atc_Flight;
with Failures;    use type Failures.Kind;
with Weather;
with Math3D;      use Math3D;

procedure Failure_Test is
   S : State;
   C : Controls;
   W : Weather.Conditions;
   Dt : constant Real := 0.02;
   Failed : Natural := 0;

   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));
   function Has (S, Sub : String) return Boolean is (Ada.Strings.Fixed.Index (S, Sub) > 0);

   --  level flight at Kt and Ft, gear and flaps up
   procedure Air_Start (Model : String; Kt, Ft, Thr : Real) is
   begin
      Load_Model ("data/aircraft/" & Model & ".acf");
      Reset (S, 55.6, 12.6, 0.0, 90.0);
      S.Alt := Ft * 0.3048;
      S.Q := From_Euler (0.0, 2.0 * Deg, 90.0 * Deg);
      S.V_NED := (0.0, Kt * 0.5144, 0.0);
      S.Gear_Pos := 0.0;
      S.N1 := 0.8;
      C := (others => <>);
      C.Parking_Brake := False;
      C.Gear_Down := not Current.Retract;
      C.Throttle := Thr;
      Failures.Clear;
   end Air_Start;

   --  Hold: a pilot keeps the wings level and the nose 2 deg up
   procedure Run (Seconds : Real; Hold : Boolean := True) is
      T : Real := 0.0;
   begin
      while T < Seconds loop
         if Hold then
            C.Aileron := Real'Max (-1.0, Real'Min (1.0, -0.04 * S.Roll - 0.3 * S.Omega.X));
            C.Elevator := Real'Max (-1.0, Real'Min (1.0, 0.06 * (2.0 - S.Pitch) - 0.4 * S.Omega.Y));
            C.Rudder := Real'Max (-1.0, Real'Min (1.0, 0.05 * S.Beta - 0.5 * S.Omega.Z));
         end if;
         Failures.Update (Dt, S);
         Step (S, C, W, Dt);
         T := T + Dt;
      end loop;
   end Run;
begin
   Airports.Load ("cache");
   Weather.Set_Fixed_Metar ("EKCH 221150Z 00000KT 9999 FEW030 05/01 Q1013");

   Put_Line ("=== engine failure, twin-jet");
   Air_Start ("b737", 250.0, 5_000.0, 0.8);
   Run (2.0);
   declare
      T0 : constant Real := S.Thrust;
      H0 : constant Real := S.Heading;
   begin
      Failures.Arm (Failures.Engine);
      Run (5.0, Hold => False);
      Put_Line ("  thrust" & Img (T0) & " ->" & Img (S.Thrust) & " N, heading" & Img (H0) & " ->" & Img (S.Heading));
      Check (Failures.Failed = Failures.Engine and then S.Engines_Out = 1, "engine 1 failed");
      Check (S.Thrust < 0.55 * T0 and then S.Thrust > 0.3 * T0, "about half the thrust left");
      Check (S.Heading < H0 - 1.0, "the nose yaws left, towards the dead engine");
      Check (Has (Failures.Take_Message, "ENGINE 1 FAILURE"), "message");
   end;

   Put_Line ("=== engine failure, single");
   Air_Start ("c172", 100.0, 3_000.0, 0.75);
   Failures.Arm (Failures.Engine);
   Run (5.0);
   Put_Line ("  thrust" & Img (S.Thrust) & " N, rpm" & Img (S.RPM));
   Check (S.Thrust <= 0.0, "no thrust");
   Check (S.RPM > 100.0 and then S.RPM < 600.0, "the propeller windmills");
   Check (Failures.Warning = "ENGINE FAILURE", "warning");

   Put_Line ("=== engine fire");
   Air_Start ("b737", 250.0, 5_000.0, 0.7);
   Failures.Arm (Failures.Engine_Fire);
   Run (60.0);
   Check (Failures.Fire and then Has (Failures.Warning, "FIRE"), "burning, with the warning");
   Failures.Extinguish (S);
   Run (240.0);
   Put_Line ("  altitude" & Img (S.Alt / 0.3048) & " ft");
   Check (not Failures.Fire and then not S.Crashed, "put out: the aircraft flies on");
   Check (Has (Failures.Warning, "SHUT DOWN"), "warning: engine shut down");
   Air_Start ("b737", 250.0, 5_000.0, 0.7);
   Failures.Arm (Failures.Engine_Fire);
   Run (245.0);
   Check (S.Crashed, "left burning: the aircraft is lost");

   Put_Line ("=== hydraulics");
   Air_Start ("b737", 200.0, 5_000.0, 0.6);
   Failures.Arm (Failures.Hydraulics);
   C.Flaps := 2;
   C.Gear_Down := True;
   Run (20.0);
   Put_Line ("  flaps" & Img (S.Flap_Deg) & " deg, gear" & Img (100.0 * S.Gear_Pos) & " %");
   Check (S.Flap_Deg < 0.1 and then S.Gear_Pos < 0.01, "flaps and gear do not move");
   Failures.Alternate_Gear (S);
   Run (27.0);
   Put_Line ("  gear" & Img (100.0 * S.Gear_Pos) & " %, crashed " & S.Crashed'Image);
   Check (S.Gear_Pos > 0.99, "the alternate extension: gear down");

   Put_Line ("=== restart");
   Failures.Arm (Failures.Engine, Failures.After_Takeoff);
   Failures.Restart;
   Check (Failures.Failed = Failures.None, "all well after a reset");
   Air_Start ("c172", 100.0, 3_000.0, 0.75);           --  (clears)
   Failures.Arm (Failures.Engine, Failures.After_Takeoff);
   Failures.Restart;
   Run (1.0);
   Check (Failures.Failed = Failures.Engine, "armed again: fails once in the air");

   Put_Line ("=== mayday");
   declare
      Dep  : constant Natural := Airports.Find ("ESSA");
      Dest : constant Natural := Airports.Find ("ESSV");
      Lat, Lon, Elev, Hdg : Real;
      Chosen : Unbounded_String;
      Heard_Ack, Sent : Boolean := False;
      T : Real := 0.0;
   begin
      Airports.Runway_Start (Dep, "", 0.0, Lat, Lon, Elev, Hdg, Chosen);
      Air_Start ("b737", 250.0, 9_000.0, 0.7);
      Reset (S, 58.90, 18.35, 40.0, 180.0);           --  150 km north of Visby
      S.Alt := 9_000.0 * 0.3048;
      S.Q := From_Euler (0.0, 1.0 * Deg, 180.0 * Deg);
      S.V_NED := (-250.0 * 0.5144, 0.0, 0.0);
      S.Gear_Pos := 0.0;
      C.Gear_Down := False;
      Step (S, C, W, Dt);
      Atc_Flight.Start (Dep, Dest, To_String (Chosen), Lat, Lon, Hdg, "b737");
      Failures.Arm (Failures.Engine);
      while T < 300.0 and then not Heard_Ack loop
         Failures.Update (Dt, S);
         Atc_Flight.Update (Dt, S);
         declare
            M : constant String := Atc_Flight.Take_Message;
         begin
            if M /= "" then
               Put_Line ("  [" & Img (T) & " s] " & M);
               Heard_Ack := Heard_Ack or else Has (M, "MAYDAY acknowledged");
            end if;
         end;
         if Has (Atc_Flight.Status (5), "Enter: read back") then
            Atc_Flight.Talk;
         elsif T > 20.0 and then Failures.Failed /= Failures.None then
            if Has (Atc_Flight.Status (5), "MAYDAY") then
               if not Sent then
                  Atc_Flight.Talk;
                  Sent := True;
               end if;
            elsif Has (Atc_Flight.Status (5), "Tab:") then
               Atc_Flight.Next_Request;
            end if;
         end if;
         Step (S, C, W, Dt);
         T := T + Dt;
      end loop;
      Put_Line ("  | " & Atc_Flight.Status (1));
      Check (Heard_Ack, "mayday acknowledged");
      Check (Atc_Flight.Steer_Heading >= 0.0, "a heading to the nearest airport");
      Atc_Flight.Stop;
   end;

   Failures.Clear;
   if Failed = 0 then
      Put_Line ("failure_test: all passed");
   else
      Put_Line ("failure_test:" & Failed'Image & " failed");
   end if;
end Failure_Test;
