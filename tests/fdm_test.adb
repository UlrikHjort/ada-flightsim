-- ***************************************************************************
--                     Ada Flight Simulator - Fdm_Test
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

--  Headless flight-model checks for the data-driven aircraft
with Ada.Text_IO; use Ada.Text_IO;
with Aircraft;   use Aircraft;
with Weather;
with Math3D;     use Math3D;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;

procedure Fdm_Test is
   type Name_List is array (Positive range <>) of access String;
   package R_IO is new Float_IO (Real);
   S : State;
   C : Controls;
   W : Weather.Conditions;
   procedure P (L : String; X : Real; Aft : Natural := 1) is
   begin
      Put (" " & L & "="); R_IO.Put (X, 1, Aft, 0);
   end P;
   procedure Show (Label : String) is
   begin
      Put (Label);
      P ("t", S.Time); P ("IAS", S.IAS_Kt, 0); P ("M", S.Mach, 2); P ("alt", S.Alt / 0.3048, 0);
      P ("VS", S.VS_Fpm, 0); P ("pitch", S.Pitch); P ("roll", S.Roll); P ("aoa", S.Alpha);
      P ("g", S.G_Load, 2); P ("hdg", S.Heading, 0); P ("gs", S.GS_Kt, 0);
      Put (" gnd=" & S.On_Ground'Image & (if S.Crashed then " CRASH" else ""));
      New_Line;
   end Show;
   procedure Run (Secs : Real; Every : Real; Label : String) is
      T : Real := 0.0;
      Next : Real := Every;
   begin
      while T < Secs loop
         Step (S, C, W, 0.02);
         T := T + 0.02;
         if T >= Next then Show (Label); Next := Next + Every; end if;
      end loop;
   end Run;
   procedure Air (Alt_M, Kts, Hdg : Real) is
   begin
      Reset (S, 55.62, 12.65, 5.0, Hdg);
      S.Alt := Alt_M;
      S.Q := From_Euler (0.0, 2.0 * Deg, Hdg * Deg);
      S.V_NED := (Kts * 0.5144 * Cos (Hdg * Deg), Kts * 0.5144 * Sin (Hdg * Deg), 0.0);
      S.Gear_Pos := 0.0;
      C := (others => <>);
      C.Parking_Brake := False;
      C.Gear_Down := False;
   end Air;
   --  airliner take-off: full thrust, rotate at Vr to 10 degrees, gear up after lift-off
   procedure Airliner_Takeoff (Name, File : String; Flaps : Natural; Vr : Real) is
      Lat0, Lon0 : Real;
      Lift_Kt, Lift_Dist : Real := 0.0;
      Lifted : Boolean := False;
   begin
      Put_Line ("=== " & Name);
      Load_Model (File);
      Reset (S, 55.62, 12.65, 5.0, 90.0);
      Lat0 := S.Lat;
      Lon0 := S.Lon;
      C := (others => <>);
      C.Parking_Brake := False;
      C.Flaps := Flaps;
      for I in 1 .. 50 loop Step (S, C, W, 0.02); end loop;
      Show ("at rest     ");
      C.Throttle := 0.95;
      for I in 1 .. 4500 loop
         Step (S, C, W, 0.02);
         if S.IAS_Kt > Vr then
            C.Elevator := Clamp (0.25 * (10.0 - S.Pitch) - 0.12 * S.Omega.Y / Deg, -1.0, 1.0);
         end if;
         if not S.On_Ground and then not Lifted then
            Lifted := True;
            Lift_Kt := S.IAS_Kt;
            Lift_Dist := Sqrt (((S.Lat - Lat0) * 111_320.0) ** 2 + ((S.Lon - Lon0) * 111_320.0 * Cos (S.Lat * Deg)) ** 2);
         end if;
         if S.AGL > 30.0 then C.Gear_Down := False; end if;
         if S.AGL > 300.0 then C.Flaps := 0; end if;
         if I mod 750 = 0 then Show ("takeoff     "); end if;
      end loop;
      Put (" lift-off at"); R_IO.Put (Lift_Kt, 1, 0, 0); Put (" kt after"); R_IO.Put (Lift_Dist, 1, 0, 0);
      Put_Line (" m");
   end Airliner_Takeoff;
begin
   W.Valid := True;
   --  a pilot's take-off: take-off flaps, half stick at Vr, then hold 8 degrees
   for F of Name_List'(new String'("data/aircraft/b737.acf"), new String'("data/aircraft/md82.acf"),
                       new String'("data/aircraft/b747.acf")) loop
      declare
         Lat0, Lon0, Dist : Real;
      begin
         Load_Model (F.all);
         Reset (S, 55.62, 12.65, 5.0, 90.0);
         Lat0 := S.Lat; Lon0 := S.Lon;
         C := (others => <>);
         C.Parking_Brake := False; C.Flaps := Current.Takeoff_Flaps; C.Throttle := 1.0;
         S.Flap_Deg := Flap_Angle (C.Flaps);
         for I in 1 .. 4000 loop
            Step (S, C, W, 0.02);
            if S.IAS_Kt > 145.0 then
               C.Elevator := (if S.Pitch < 8.0 then 0.5 else Clamp (0.1 * (8.0 - S.Pitch), -1.0, 1.0));
            end if;
            exit when S.Crashed or else (not S.On_Ground and then S.AGL > 3.0);
         end loop;
         Dist := Sqrt (((S.Lat - Lat0) * 111_320.0) ** 2 + ((S.Lon - Lon0) * 111_320.0 * Cos (S.Lat * Deg)) ** 2);
         Put ((if S.On_Ground or else S.Crashed or else Dist > 2000.0 then "FAIL  " else "ok    ")
              & F.all & ": airborne at"); R_IO.Put (S.IAS_Kt, 1, 0, 0); Put (" kt after"); R_IO.Put (Dist, 1, 0, 0);
         Put_Line (" m");
      end;
   end loop;
   Airliner_Takeoff ("737-800 class", "data/aircraft/b737.acf", 3, 145.0);
   Airliner_Takeoff ("MD-82 class", "data/aircraft/md82.acf", 1, 140.0);
   Airliner_Takeoff ("747-400 class", "data/aircraft/b747.acf", 4, 160.0);
   Put_Line ("=== Cessna 172");
   Load_Model ("data/aircraft/c172.acf");
   Reset (S, 55.62, 12.65, 5.0, 40.0);
   C := (others => <>);
   C.Parking_Brake := False; C.Throttle := 1.0; C.Flaps := 1;
   for I in 1 .. 1500 loop
      Step (S, C, W, 0.02);
      if S.IAS_Kt > 52.0 then C.Elevator := 0.5; end if;
      if S.AGL > 3.0 then C.Elevator := 0.1; end if;
      if I mod 500 = 0 then Show ("takeoff "); end if;
   end loop;
   Air (1000.0, 88.0, 40.0);
   C.Throttle := 0.65;
   Run (30.0, 10.0, "handsoff");

   Put_Line ("=== F-16");
   Load_Model ("data/aircraft/f16.acf");
   Reset (S, 55.62, 12.65, 5.0, 40.0);
   C := (others => <>);
   for I in 1 .. 50 loop Step (S, C, W, 0.02); end loop;
   Show ("at rest    ");
   C.Parking_Brake := False; C.Throttle := 1.0;
   for I in 1 .. 1500 loop
      Step (S, C, W, 0.02);
      if S.IAS_Kt > 150.0 and S.On_Ground then C.Elevator := 0.6; end if;
      if not S.On_Ground then C.Elevator := 0.0; C.Gear_Down := False; end if;
      if I mod 250 = 0 then Show ("AB takeoff "); end if;
   end loop;
   Air (3000.0, 350.0, 90.0);
   C.Throttle := 0.75;
   Run (20.0, 5.0, "hands-off ");
   C.Elevator := 1.0;
   Run (4.0, 1.0, "full pull ");
   C.Elevator := 0.0;
   Air (3000.0, 400.0, 90.0);
   C.Throttle := 0.85; C.Aileron := 1.0;
   Run (1.3, 0.25, "full roll ");
   C.Aileron := 0.0;
   Run (3.0, 1.0, "roll stop ");
   --  landing configuration: gear down, idle-ish, hold ~13 deg AoA with the stick
   Air (500.0, 170.0, 90.0);
   C.Gear_Down := True; S.Gear_Pos := 1.0; C.Throttle := 0.45;
   for I in 1 .. 1500 loop
      Step (S, C, W, 0.02);
      C.Elevator := Clamp (C.Elevator + 0.002 * (13.0 - S.Alpha) + 0.0004 * (-700.0 - S.VS_Fpm), -1.0, 1.0);
      if I mod 250 = 0 then Show ("approach   "); end if;
   end loop;
   Air (11000.0, 500.0, 90.0);
   C.Throttle := 1.0;
   Run (90.0, 15.0, "AB dash   ");

   Put_Line ("=== Helicopter");
   Load_Model ("data/aircraft/heli.acf");
   Reset (S, 55.62, 12.65, 5.0, 40.0);
   C := (others => <>);
   C.Parking_Brake := False;
   for I in 1 .. 100 loop Step (S, C, W, 0.02); end loop;
   Show ("on skids   ");
   --  lift off and hold a 10 m hover with the collective (a simple pilot)
   for I in 1 .. 1500 loop
      Step (S, C, W, 0.02);
      C.Throttle := Clamp (0.56 + 0.04 * (10.0 - S.AGL) - 0.08 * (-S.V_NED.Z), 0.0, 1.0);
      if I mod 250 = 0 then Show ("hover 10 m "); end if;
   end loop;
   Put (" hover collective="); R_IO.Put (C.Throttle, 1, 3, 0); New_Line;
   --  forward cyclic: accelerate, keep height with the collective
   C.Elevator := -0.5;
   for I in 1 .. 2500 loop
      Step (S, C, W, 0.02);
      C.Throttle := Clamp (0.5 + 0.03 * (30.0 - S.AGL) - 0.06 * (-S.V_NED.Z), 0.0, 1.0);
      if I mod 250 = 0 then Show ("forward    "); end if;
   end loop;
   --  stick back to centre: SAS levels the attitude; speed bleeds off slowly
   C.Elevator := 0.0;
   Run (10.0, 5.0, "centre     ");
   --  right pedal: yaw rate
   C.Rudder := 0.5;
   declare
      H0 : constant Real := S.Heading;
   begin
      Run (2.0, 1.0, "pedal      ");
      Put (" heading change in 2 s (deg) ="); R_IO.Put (S.Heading - H0, 1, 1, 0); New_Line;
   end;
   C.Rudder := 0.0;
   --  full forward cyclic from level flight at 300 m: top speed (collective held)
   S.Alt := 300.0;
   S.V_NED := (40.0 * Cos (S.Heading * Deg), 40.0 * Sin (S.Heading * Deg), 0.0);
   S.Omega := Zero3;
   S.Q := From_Euler (0.0, -5.0 * Deg, S.Heading * Deg);
   C.Elevator := -1.0;
   C.Throttle := 0.62;
   Run (40.0, 10.0, "full fwd   ");
end Fdm_Test;
