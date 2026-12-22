-- ***************************************************************************
--                     Ada Flight Simulator - Autopilot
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

--  Autopilot and autothrottle for the aeroplanes.
--  Lateral: HDG (heading select) or LOC/NAV (ILS localizer or VOR course on NAV1,
--  armed and then captured).  Vertical: ALT hold, V/S with altitude capture, G/S
--  (glide slope, captured after the localizer).  Autothrottle: speed hold.
--  It writes the stick and throttle each frame while engaged; a firm stick input
--  disconnects it, and it hands over to the pilot at 100 ft on an approach.
with Aircraft;
with Weather;

package Autopilot is

   type Lateral_Mode is (Lat_Off, Heading, Loc, Route);  --  Loc: ILS localizer or VOR course; Route: a mission's route
   type Vertical_Mode is (Vert_Off, Alt_Hold, Vert_Speed, Glide_Slope);

   Engaged    : Boolean := False;
   AT_Engaged : Boolean := False;
   Lateral    : Lateral_Mode := Lat_Off;
   Vertical   : Vertical_Mode := Vert_Off;
   Loc_Armed, GS_Armed : Boolean := False;

   Hdg_Bug  : Long_Float := 0.0;     --  deg
   Route_Hdg : Long_Float := 0.0;    --  Route mode: the heading to steer, set each frame by the mission
   Alt_Sel  : Long_Float := 3000.0;  --  ft
   VS_Sel   : Long_Float := 0.0;     --  fpm
   Spd_Sel  : Long_Float := 250.0;   --  kt IAS

   --  frame time (Render_Ctx) of the last target change: the HUD shows the targets for a while
   Last_Touch : Long_Float := -100.0;

   --  "" when it worked, else a reason ("no autopilot in the helicopter", ...)
   function Toggle (S : Aircraft.State) return String;
   function Toggle_AT (S : Aircraft.State) return String;
   function Arm_Approach (S : Aircraft.State) return String;
   procedure Disengage (Why : String := "");

   procedure Bump_Heading (D : Long_Float);
   --  a new altitude from outside (ATC, the route): climb or descend to it,
   --  also out of a vertical speed the other way
   procedure Set_Target_Altitude (Ft, Current_Ft : Long_Float);
   procedure Bump_Altitude (D : Long_Float);
   procedure Bump_VS (D : Long_Float);
   procedure Bump_Speed (D : Long_Float);

   --  each frame after the pilot's inputs; Pilot_Stick: largest stick deflection of the pilot
   procedure Update (S : Aircraft.State; C : in out Aircraft.Controls; Pilot_Stick : Long_Float; Dt : Long_Float);

   --  Trim the aircraft for a start in the air on a 3 degree slope at Kt: S and C
   --  (gear and flaps as they are) come back in steady flight, hands off, with
   --  the track along Hdg in the wind W (crabbing).  The position is kept.
   procedure Settle_On_Slope (S : in out Aircraft.State; C : in out Aircraft.Controls; Kt, Hdg : Long_Float;
                              W : Weather.Conditions);

   --  last disconnect message for the HUD ("" if none), cleared when read
   function Take_Message return String;
end Autopilot;
