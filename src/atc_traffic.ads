-- ***************************************************************************
--                     Ada Flight Simulator - Traffic on the frequency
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

--  The other aircraft on the frequency during a flight with ATC: the real
--  aircraft around you (Traffic, from ADS-B) get climbs, descents, directs
--  and hand-offs from the same controller and answer in their own voices,
--  now and then when the radio is quiet.  When one comes close (9 km,
--  1500 ft) the controller gives you a traffic advisory.
with Aircraft;

package Atc_Traffic is

   --  each frame during a flight with ATC (after Traffic.Update)
   procedure Update (Dt : Long_Float; P : Aircraft.State);
   procedure Reset;

   --  the last exchange heard, for the HUD ("" none)
   function Last_Line return String;

   --  "SAS472" -> "Scandinavian four seven two", "SEKMA" -> "Sierra Echo Kilo Mike Alpha"
   function Spoken_Callsign (Callsign : String) return String;

   --  "two o'clock, 6 kilometres, opposite direction, one thousand feet above"
   function Advisory (Own_Hdg, Brg_Deg, Dist_M, Own_Alt_Ft, Alt_Ft, Track_Deg : Long_Float) return String;
end Atc_Traffic;
