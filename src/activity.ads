-- ***************************************************************************
--                     Ada Flight Simulator - Activity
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

--  Levels for the moving world around the aircraft: live air traffic, bridge
--  traffic, ships, road traffic and animated airport details.  Saved in
--  ~/.config/ada-flightsim/activity.cfg; the command line can override them.
package Activity is

   type Level is (Off, Low, Medium, High);
   type Category is (Air_Traffic, Bridge_Traffic, Ships, Road_Traffic, Details);

   Levels : array (Category) of Level :=
     (Air_Traffic => Medium, Bridge_Traffic => Medium, Ships => Medium,
      Road_Traffic => Medium, Details => High);

   --  callsign / type / altitude labels next to live traffic
   Show_Labels : Boolean := True;

   --  colour of the floodlights on the Øresund Bridge pylons at night
   type Bridge_Colour is (White, Blue, Red);
   Bridge_Light : Bridge_Colour := White;

   --  0 for Off, rising with the level (Low 0.4, Medium 1, High 2.2): a density multiplier
   function Density (C : Category) return Long_Float;

   function Name (C : Category) return String;     --  "air", "bridge", "ships", "roads", "details"
   function Title (C : Category) return String;    --  for dialogs

   procedure Load;
   procedure Save;

   --  "air=high,ships=off,labels=no" -> applied; returns "" or an error message
   function Apply (Spec : String) return String;
end Activity;
