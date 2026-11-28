-- ***************************************************************************
--                    Ada Flight Simulator - Metar_Test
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

with Ada.Text_IO; use Ada.Text_IO;
with Weather; use Weather;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
procedure Metar_Test is
   procedure T (S : String) is
      C : Conditions;
   begin
      Parse_Metar (S, C);
      Put_Line (S);
      Put_Line ("  stn=" & To_String (C.Station) & " wind=" & Integer (C.Wind_From)'Image & "/"
                & Integer (C.Wind_Kt)'Image & " G" & Integer (C.Gust_Kt)'Image
                & " vis=" & Integer (C.Visibility_M)'Image & " T=" & Integer (C.Temp_C)'Image
                & " Td=" & Integer (C.Dewpoint_C)'Image & " Q=" & Integer (C.QNH_HPa)'Image
                & " layers=" & C.N_Layers'Image & " rain=" & C.Rain'Image & " snow=" & C.Snow'Image
                & " fog=" & C.Fog'Image);
      for I in 1 .. C.N_Layers loop
         Put_Line ("   " & C.Layers (I).Cover'Image & Integer (C.Layers (I).Base_M)'Image & "m cb=" & C.Layers (I).Cb'Image);
      end loop;
   end T;
begin
   T ("METAR EKCH 241750Z AUTO 01007KT 9999 OVC016/// M00/M03 Q1026 NOSIG");
   T ("METAR ESMS 241820Z 31003KT 9999 FEW019 M04/M06 Q1025");
   T ("EKCH 121220Z 24025G38KT 210V280 4000 -SHRA BKN012 SCT020CB 08/06 Q0998 TEMPO 1500 +SHRA");
   T ("KJFK 241751Z 31012G20KT 1 1/2SM BR OVC008 M02/M04 A3012 RMK AO2");
   T ("ESSA 241820Z VRB02KT 0300 R01L/0550N FG VV002 M01/M01 Q1030");
   T ("LFPG 241800Z 22005MPS CAVOK 12/03 Q1018 NOSIG");
end Metar_Test;
