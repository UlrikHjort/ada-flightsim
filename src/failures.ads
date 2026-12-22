-- ***************************************************************************
--                     Ada Flight Simulator - Failures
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

--  Failures and emergencies: an engine failure, an engine fire or a
--  hydraulic failure, now, after take-off or after some time in the air.
--  Engine: the left engine (the only one in a single) stops.  Fire: as
--  well, with a fire warning; F11 fires the extinguisher, and a fire left
--  burning for four minutes destroys the aircraft.  Hydraulics: the flaps
--  stay where they are and the gear comes down only by the alternate
--  (gravity) extension: G when the gear does not move.
with Aircraft;

package Failures is

   type Kind is (None, Engine, Engine_Fire, Hydraulics);
   type Trigger is (Now, After_Takeoff, Airborne_Time);

   --  what is to fail and when (Airborne_Time: after Seconds in the air)
   procedure Arm (K : Kind; When_Is : Trigger := Now; Seconds : Long_Float := 0.0);
   procedure Arm_Random;                  --  any of them, 2 .. 15 minutes after take-off
   procedure Clear;                       --  nothing armed, nothing failed
   procedure Restart;                     --  all well; the last choice armed again (R)

   --  each frame, with the player's aircraft
   procedure Update (Dt : Long_Float; S : in out Aircraft.State);

   procedure Extinguish (S : in out Aircraft.State);  --  F11
   procedure Alternate_Gear (S : in out Aircraft.State);  --  G with the hydraulics gone

   function Failed return Kind;          --  what has failed (None: all well)
   function Fire return Boolean;         --  burning now
   function Warning return String;       --  for the HUD, "" when all is well
   function Take_Message return String;  --  "" if none; cleared when read
end Failures;
