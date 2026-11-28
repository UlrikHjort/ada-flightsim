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
      P ("g", S.G_Load, 2); Put (" gnd=" & S.On_Ground'Image & (if S.Crashed then " CRASH" else ""));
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
begin
   W.Valid := True;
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
end Fdm_Test;
