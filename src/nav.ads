-- ***************************************************************************
--                        Ada Flight Simulator - Nav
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

--  Radio navigation: VOR / NDB from OurAirports, and ILS for runways.
--  OurAirports has no ILS data, so an ILS is generated for long, lighted,
--  paved runways at medium and large airports: localizer beyond the far end
--  of the runway, 3 degree glide slope abeam the touchdown zone.  These are
--  marked "(synthetic)" and their frequencies are made up.
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Math3D;  use Math3D;
with Aircraft;

package Nav is

   type Station_Kind is (None, VOR, NDB, ILS);

   type Station is record
      Kind     : Station_Kind := None;
      Ident, Name : Unbounded_String;
      Freq     : Real := 0.0;          --  MHz (VOR/ILS) or kHz (NDB)
      Lat, Lon, Elev : Real := 0.0;    --  VOR/NDB antenna, ILS: localizer antenna
      Has_DME  : Boolean := False;
      Course   : Real := 0.0;          --  ILS front course, deg true
      GS_Lat, GS_Lon, GS_Elev : Real := 0.0;
      Thr_Lat, Thr_Lon : Real := 0.0;  --  ILS threshold
      Range_NM : Real := 100.0;
   end record;
   package Station_Vectors is new Ada.Containers.Vectors (Positive, Station);

   --  Stations near a point, nearest first
   function Nearby (Lat, Lon : Real; Kind : Station_Kind; Max_NM : Real := 150.0;
                    Limit : Positive := 40) return Station_Vectors.Vector;

   --  Radios
   NAV1 : Station;
   ADF  : Station;
   OBS  : Real := 0.0;                 --  deg true (our compass is true)

   --  Tune NAV1 to the ILS of the runway end most aligned with the heading
   --  within 50 km; returns False when there is none.
   function Tune_ILS_Ahead (S : Aircraft.State) return Boolean;
   procedure Tune (St : Station);      --  NAV1 (VOR/ILS) or ADF (NDB)

   --  the ILS of an airport's runway end ("22R"), if it has one
   function ILS_For (Airport_Idx : Positive; Rwy_Ident : String; St : out Station) return Boolean;

   --  a VOR by its ident, the one nearest to a point (within 30 nm)
   function VOR_Near (Ident : String; Lat, Lon : Real; St : out Station) return Boolean;

   type Indication is record
      Valid     : Boolean := False;    --  station received
      Needle    : Real := 0.0;         --  -1 .. 1, positive = fly right
      To_From   : Integer := 0;        --  1 TO, -1 FROM, 0 off
      GS_Valid  : Boolean := False;
      GS_Needle : Real := 0.0;         --  -1 .. 1, positive = fly up
      DME_Valid : Boolean := False;
      DME_NM    : Real := 0.0;
      Bearing   : Real := 0.0;         --  deg true from aircraft to station
   end record;

   function NAV1_Indication (S : Aircraft.State) return Indication;
   function ADF_Indication (S : Aircraft.State) return Indication;

   function Label (St : Station) return String;   --  "VOR KAS 112.50 Kastrup"
end Nav;
