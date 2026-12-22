-- ***************************************************************************
--                     Ada Flight Simulator - Logbook test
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

--  The logbook, headless: a flight from Copenhagen to Malmö (take-off, a
--  the full stop), a crash and a flight cut short by a reset,
--  written to a file of its own (the first argument); then the report.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Aircraft;    use Aircraft;
with Airports;
with Logbook;
with Math3D;      use Math3D;

procedure Logbook_Test is
   P : State;
   Failed : Natural := 0;
   Dt : constant Real := 0.1;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Has (S, Sub : String) return Boolean is (Ada.Strings.Fixed.Index (S, Sub) > 0);

   --  Seconds of flight from (La0, Lo0) to (La1, Lo1) at Ft; on the ground at both ends
   procedure Fly (La0, Lo0, La1, Lo1, Ft, Seconds : Real; Land : Boolean := True) is
      N : constant Natural := Natural (Seconds / Dt);
   begin
      P.Crashed := False;
      for K in 0 .. 50 loop                   --  standing
         P.Lat := La0; P.Lon := Lo0; P.On_Ground := True; P.AGL := 0.0; P.GS_Kt := 0.0; P.Alt := 5.0;
         Logbook.Update (Dt, P, "Test aircraft");
      end loop;
      for K in 1 .. N loop
         declare
            F : constant Real := Real (K) / Real (N);
            Up : constant Real := Real'Min (1.0, Real'Min (F, 1.0 - F) * 10.0);
         begin
            P.Lat := La0 + (La1 - La0) * F;
            P.Lon := Lo0 + (Lo1 - Lo0) * F;
            P.On_Ground := Up <= 0.0 and then (Land or else F < 0.5);
            P.AGL := Up * Ft * 0.3048;
            P.Alt := 5.0 + P.AGL;
            P.GS_Kt := 110.0;
            P.VS_Fpm := (if F < 0.5 then 500.0 else -300.0);
            Logbook.Update (Dt, P, "Test aircraft");
         end;
      end loop;
      if Land then
         for K in 0 .. 60 loop                --  rolling out
            P.On_Ground := True; P.AGL := 0.0; P.GS_Kt := 20.0;
            Logbook.Update (Dt, P, "Test aircraft");
         end loop;
      end if;
   end Fly;

   Path : constant String := Ada.Command_Line.Argument (1);
begin
   Airports.Load ("cache");
   if Ada.Directories.Exists (Path) then
      Ada.Directories.Delete_File (Path);
   end if;
   Logbook.Set_Path (Path);
   Check (Has (Logbook.Report, "empty"), "empty at first");

   --  EKCH -> ESMS
   Fly (55.6180, 12.6560, 55.5363, 13.3762, 3_000.0, 600.0);
   Check (not Logbook.In_Flight, "landed: the flight is written");
   --  a crash in the Sound
   Fly (55.5363, 13.3762, 55.70, 12.90, 2_000.0, 300.0, Land => False);
   P.Crashed := True;
   Logbook.Update (Dt, P, "Test aircraft");
   --  a flight cut short
   Fly (55.6180, 12.6560, 55.70, 12.90, 2_000.0, 300.0, Land => False);
   P.On_Ground := False; P.AGL := 300.0;
   Logbook.Update (Dt, P, "Test aircraft");
   Logbook.Interrupt ("new start");
   --  a hop of a few seconds is not a flight
   Fly (55.6180, 12.6560, 55.6181, 12.6561, 50.0, 2.0);

   declare
      R : constant String := Logbook.Report;
   begin
      Put_Line (R);
      Check (Has (R, "Total: 3 flights"), "three flights");
      Check (Has (R, "EKCH") and then Has (R, "ESMS"), "from Copenhagen to Malmö");
      Check (Has (R, "Landed") and then Has (R, "Crashed") and then Has (R, "Not finished (new start)"), "results");
      Check (Has (R, "Test aircraft"), "aircraft");
   end;
   if Failed = 0 then
      Put_Line ("logbook_test: all passed");
   else
      Put_Line ("logbook_test:" & Failed'Image & " failed");
   end if;
end Logbook_Test;
