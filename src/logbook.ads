-- ***************************************************************************
--                     Ada Flight Simulator - Logbook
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

--  The pilot's logbook: every flight, from take-off to the full stop (or
--  the crash), is written as a line to ~/.config/ada-flightsim/logbook.csv:
--  date, aircraft, from, to, time in the air, distance, highest altitude,
--  landings, the sink rate of the last touchdown, the result and notes (a
--  flight with ATC and its score, a night landing, a failure, the Christmas formation).
--  Report gives the list and the totals for the Logbook window.
with Aircraft;

package Logbook is

   --  each frame while flying (not paused, not walking); Dt in sim seconds
   procedure Update (Dt : Long_Float; P : Aircraft.State; Aircraft_Name : String;
                     Night : Boolean := False);

   --  the flight ends without a landing (reset, another airport, another
   --  aircraft): written as "not finished" if it was in the air a minute
   procedure Interrupt (Why : String);

   function In_Flight return Boolean;

   --  the logbook as text: the totals, hours per aircraft, the last Max flights
   function Report (Max : Positive := 200) return String;

   --  where the file is (tests may point it elsewhere)
   procedure Set_Path (Path : String);
   function Path return String;
end Logbook;
