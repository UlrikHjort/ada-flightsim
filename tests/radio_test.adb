-- ***************************************************************************
--                     Ada Flight Simulator - Radio voice test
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

--  Renders flight controller calls through the radio into WAV files:
--    radio_test DIR   ->  DIR/radio-1.wav ...
with Ada.Text_IO;       use Ada.Text_IO;
with Ada.Command_Line;
with Voice;

procedure Radio_Test is
   Dir : constant String := (if Ada.Command_Line.Argument_Count > 0 then Ada.Command_Line.Argument (1) else ".");
   Calls : constant array (1 .. 3) of access constant String :=
     (new String'("Julgran, Ronneby tower, runway one niner, cleared for take-off. After departure, turn right"
                  & " heading one niner five, climb one thousand five hundred feet."),
      new String'("Julgran, overhead Rønne, on time. Next Ystad, heading two niner zero, 62 kilometres."),
      new String'("Julgran, turn left heading one five zero."));
begin
   Put_Line ("Voice: " & Voice.Engine);
   for K in Calls'Range loop
      Voice.Render_To_File (Calls (K).all, Dir & "/radio-" & Integer'Image (K) (2 .. Integer'Image (K)'Last) & ".wav");
      Put_Line ("  " & Dir & "/radio-" & Integer'Image (K) (2 .. Integer'Image (K)'Last) & ".wav");
   end loop;
   --  your own read-back, in the pilot's voice
   Voice.Render_To_File ("Descend to three thousand one hundred feet, Q N H one zero one three, runway zero three,"
                         & " Oresund one two three.", Dir & "/radio-pilot.wav", Voice.Pilot);
   Put_Line ("  " & Dir & "/radio-pilot.wav (pilot)");
   Voice.Shutdown;
end Radio_Test;
