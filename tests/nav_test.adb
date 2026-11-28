-- ***************************************************************************
--                     Ada Flight Simulator - Nav_Test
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
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Net; with Airports; with Geo; with Aircraft; with Nav; use Nav;
with Math3D; use Math3D;
procedure Nav_Test is
   S : Aircraft.State;
   procedure Show (L : String) is
      I : constant Indication := NAV1_Indication (S);
   begin
      Put_Line (L & " valid=" & I.Valid'Image & " needle=" & Integer (I.Needle * 100.0)'Image & "%"
                & " gs_valid=" & I.GS_Valid'Image & " gs=" & Integer (I.GS_Needle * 100.0)'Image & "%"
                & " tofrom=" & I.To_From'Image & " dme=" & Integer (I.DME_NM * 10.0)'Image & "/10 nm");
   end Show;
   procedure Place (D_Back, Right, Above_GS : Real) is
      St : constant Station := NAV1;
      Back : constant Real := (St.Course + 180.0) * Deg;
      Lat : Real := St.Thr_Lat;
      Lon : Real := St.Thr_Lon;
      GS_D : constant Real := D_Back + 300.0;
   begin
      Geo.Offset (Lat, Lon, D_Back * Sin (Back) + Right * Cos (St.Course * Deg),
                  D_Back * Cos (Back) - Right * Sin (St.Course * Deg));
      S.Lat := Lat; S.Lon := Lon;
      S.Alt := St.GS_Elev + 1.0 + Tan (3.0 * Deg) * GS_D + Above_GS;
   end Place;
begin
   Net.Init;
   Airports.Load ("cache");
   for St of Nearby (55.618, 12.656, ILS, 10.0, 10) loop
      Put_Line ("  " & Label (St) & " course" & Integer (St.Course)'Image);
   end loop;
   Tune (Nearby (55.618, 12.656, ILS, 10.0, 1).First_Element);
   Put_Line ("Tuned " & Label (NAV1));
   Place (9260.0, 0.0, 0.0);    Show ("5 nm, on course, on GS      ");
   Place (9260.0, 300.0, 100.0); Show ("5 nm, 300 m right, 100 m high");
   Place (9260.0, -300.0, -60.0); Show ("5 nm, 300 m left, 60 m low   ");
   --  VOR: nearest one, fly TO it on course 090 from the west
   Tune (Nearby (55.618, 12.656, VOR, 60.0, 1).First_Element);
   Put_Line ("Tuned " & Label (NAV1));
   OBS := 90.0;
   S.Lat := NAV1.Lat - 0.01; S.Lon := NAV1.Lon - 0.3; S.Alt := 1000.0;
   Show ("VOR west of station, OBS 090 (TO, aircraft south -> fly right)");
   S.Lat := NAV1.Lat - 0.01; S.Lon := NAV1.Lon + 0.3;
   Show ("VOR east of station, OBS 090 (FROM, aircraft south -> fly left)");
end Nav_Test;
