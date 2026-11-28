-- ***************************************************************************
--                    Ada Flight Simulator - Cloud_Test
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

--  Fraction of positions inside cloud at mid-layer for each cover type
with Ada.Text_IO; use Ada.Text_IO;
with Weather; use Weather;
with Sky;
with Math3D; use Math3D;
procedure Cloud_Test is
   W : Conditions;
   procedure Try (Cov : Cover_Kind; Label : String) is
      Inside, Total : Natural := 0;
   begin
      W.N_Layers := 1;
      W.Layers (1) := (Cover => Cov, Base_M => 366.0, Cb => False);
      for I in 0 .. 59 loop
         for J in 0 .. 59 loop
            Total := Total + 1;
            if Sky.Inside_Cloud (W, 55.4 + Real (I) * 0.01, 12.3 + Real (J) * 0.015, 366.0 + 200.0) > 0.5 then
               Inside := Inside + 1;
            end if;
         end loop;
      end loop;
      Put_Line (Label & ": inside at mid-layer" & Integer'Image (Inside * 100 / Total) & "%");
   end Try;
begin
   Try (Few, "FEW"); Try (Scattered, "SCT"); Try (Broken, "BKN"); Try (Overcast, "OVC");
   W.Layers (1).Cover := Broken;
   Put_Line ("below the base:" & Real'Image (Sky.Inside_Cloud (W, 55.6, 12.6, 200.0))
             & "   above the top:" & Real'Image (Sky.Inside_Cloud (W, 55.6, 12.6, 1200.0)));
end Cloud_Test;
