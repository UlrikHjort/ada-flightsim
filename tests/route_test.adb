-- ***************************************************************************
--                     Ada Flight Simulator - Route test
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

--  The julgransflygning flown by the autopilot in route mode (RTE), headless:
--  every checkpoint must be passed and the autopilot must hand over near Ronneby.
with Ada.Text_IO; use Ada.Text_IO;
with Aircraft;    use Aircraft;
with Autopilot;
with Formation;
with Voice;
with Weather;
with Geo;
with Math3D;      use Math3D;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;

procedure Route_Test is
   S : State;
   C : Controls;
   W : Weather.Conditions;
   T : Real := 0.0;
   Dt : constant Real := 0.02;
   UTC0 : constant Real := 12.0 * 3600.0 + 12.0 * 60.0;     --  13:12 Swedish time, just after take-off
   Calls : Natural := 0;
   Worst_Bank : Real := 0.0;
   Failed : Natural := 0;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));
begin
   Put_Line ("Voice: " & Voice.Engine);
   Load_Model ("data/aircraft/gripen.acf");
   Reset (S, 56.2560, 15.2620, 60.0, 190.0);     --  over Ronneby
   S.Alt := 1500.0 * 0.3048;
   S.Q := From_Euler (0.0, 1.0 * Deg, 190.0 * Deg);
   S.V_NED := (300.0 * 0.5144 * Cos (190.0 * Deg), 300.0 * 0.5144 * Sin (190.0 * Deg), 0.0);
   S.Gear_Pos := 0.0;
   C := (others => <>);
   C.Parking_Brake := False;
   C.Gear_Down := False;
   C.Throttle := 0.6;
   Step (S, C, W, 0.1);
   Formation.Start (Watch => False);
   Check (Autopilot.Toggle (S) = "", "autopilot on");
   Autopilot.Alt_Sel := 1500.0;
   Check (Autopilot.Toggle_AT (S) = "", "autothrottle on");
   Autopilot.Spd_Sel := 300.0;
   Autopilot.Lateral := Autopilot.Route;
   while T < 2.0 * 3600.0 loop
      Formation.Update (Dt, S, True, UTC0 + T);
      declare
         M : constant String := Formation.Take_Message;
      begin
         if M /= "" then
            Calls := Calls + 1;
            Put_Line ("  [" & Img (T / 60.0) & " min] " & M);
         end if;
      end;
      exit when not Formation.Route_Active;
      Autopilot.Route_Hdg := Formation.Steer_Heading;
      Autopilot.Update (S, C, 0.0, Dt);
      Step (S, C, W, Dt);
      T := T + Dt;
      if T > 120.0 then
         Worst_Bank := Real'Max (Worst_Bank, abs S.Roll);
      end if;
      exit when S.Crashed;
   end loop;
   declare
      D : constant Real := Geo.Distance (S.Lat, S.Lon, 56.2667, 15.2650);
   begin
      Put_Line ("  after" & Img (T / 60.0) & " min: " & Img (D / 1000.0) & " km from Ronneby, alt"
                & Img (S.Alt / 0.3048) & " ft, IAS" & Img (S.IAS_Kt) & " kt, worst bank" & Img (Worst_Bank));
      Check (not S.Crashed, "no crash");
      Check (not Formation.Route_Active and then D < 16_000.0, "route flown, handed over near Ronneby");
      Check (abs (S.Alt / 0.3048 - 1500.0) < 200.0, "1500 ft held");
      Check (Worst_Bank < 35.0, "turns at most 35 degrees bank");
      Check (Calls >= 17, "a call at every checkpoint");
   end;
   --  a pilot flying 60 degrees off the route, wings level: the controller must say so
   Put_Line ("=== off course");
   Autopilot.Disengage;
   Reset (S, 56.10, 15.20, 60.0, 250.0);
   S.Alt := 1500.0 * 0.3048;
   S.Q := From_Euler (0.0, 1.0 * Deg, 250.0 * Deg);
   S.V_NED := (300.0 * 0.5144 * Cos (250.0 * Deg), 300.0 * 0.5144 * Sin (250.0 * Deg), 0.0);
   S.Gear_Pos := 0.0;
   Step (S, C, W, 0.1);
   Formation.Start (Watch => False);
   Check (Autopilot.Toggle (S) = "", "autopilot on, heading hold 250");
   T := 0.0;
   declare
      Heard : Boolean := False;
   begin
      while T < 90.0 loop
         Formation.Update (Dt, S, True, UTC0 + T);
         declare
            M : constant String := Formation.Take_Message;
         begin
            if M'Length > 5 and then M (M'First .. M'First + 4) = "Turn " then
               Heard := True;
               Put_Line ("  [" & Img (T) & " s] " & M);
            end if;
         end;
         Autopilot.Update (S, C, 0.0, Dt);
         Step (S, C, W, Dt);
         T := T + Dt;
      end loop;
      Check (Heard, "told to turn back to the route");
   end;

   if Failed = 0 then
      Put_Line ("route_test: all passed");
   else
      Put_Line ("route_test:" & Failed'Image & " failed");
   end if;
end Route_Test;
