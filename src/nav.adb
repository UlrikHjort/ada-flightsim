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

with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Fixed;
with Ada.Containers.Generic_Array_Sort;
with Airports; use type Airports.Navaid_Kind;
with Geo;

package body Nav is

   M_Per_NM : constant := 1852.0;

   function Fmt (X : Real; Decimals : Natural) return String is
      Scale : constant Real := 10.0 ** Decimals;
      V : constant Long_Long_Integer := Long_Long_Integer (abs X * Scale);
      W : constant String := Ada.Strings.Fixed.Trim (Long_Long_Integer'Image (V / Long_Long_Integer (Scale)),
                                                     Ada.Strings.Left);
      F : constant String := Ada.Strings.Fixed.Trim
        (Long_Long_Integer'Image (V mod Long_Long_Integer (Scale) + Long_Long_Integer (Scale)), Ada.Strings.Left);
   begin
      return W & (if Decimals > 0 then "." & F (F'First + 1 .. F'Last) else "");
   end Fmt;

   function Label (St : Station) return String is
   begin
      case St.Kind is
         when None => return "(not tuned)";
         when VOR  => return "VOR " & To_String (St.Ident) & " " & Fmt (St.Freq, 2) & " " & To_String (St.Name);
         when NDB  => return "NDB " & To_String (St.Ident) & " " & Fmt (St.Freq, 0) & " " & To_String (St.Name);
         when ILS  => return "ILS " & To_String (St.Ident) & " " & Fmt (St.Freq, 2) & " " & To_String (St.Name);
      end case;
   end Label;

   --  synthetic ILS for one runway end (approach from End_A towards End_B)
   function Make_ILS (A : Airports.Airport; R : Airports.Runway; Le_End : Boolean) return Station is
      use Airports;
      Thr   : constant Runway_End := (if Le_End then R.Le else R.He);
      Other : constant Runway_End := (if Le_End then R.He else R.Le);
      Crs   : constant Real := Geo.Bearing (Thr.Lat, Thr.Lon, Other.Lat, Other.Lon);
      St    : Station;
      Id    : constant String := To_String (Thr.Ident);
      Code  : Natural := 0;
      Key   : constant String := To_String (A.Ident) & Id;
   begin
      for C of Key loop
         Code := (Code * 31 + Character'Pos (C)) mod 40;
      end loop;
      St.Kind := ILS;
      St.Ident := To_Unbounded_String ("I" & To_String (A.Ident) (To_String (A.Ident)'Last - 2 .. To_String (A.Ident)'Last));
      St.Name := To_Unbounded_String (To_String (A.Ident) & " RWY " & Id & " (synthetic)");
      St.Freq := 108.1 + 0.2 * Real (Code mod 20);            --  odd tenths, 108.10 .. 111.90
      St.Course := Crs;
      St.Has_DME := True;
      St.Thr_Lat := Thr.Lat;
      St.Thr_Lon := Thr.Lon;
      --  localizer 300 m beyond the far end, glide slope 300 m past the threshold, 120 m to the side
      St.Lat := Other.Lat;
      St.Lon := Other.Lon;
      Geo.Offset (St.Lat, St.Lon, 300.0 * Sin (Crs * Deg), 300.0 * Cos (Crs * Deg));
      St.Elev := Other.Elev_M;
      St.GS_Lat := Thr.Lat;
      St.GS_Lon := Thr.Lon;
      Geo.Offset (St.GS_Lat, St.GS_Lon, 300.0 * Sin (Crs * Deg) + 120.0 * Cos (Crs * Deg),
                  300.0 * Cos (Crs * Deg) - 120.0 * Sin (Crs * Deg));
      St.GS_Elev := Thr.Elev_M;
      St.Range_NM := 25.0;
      return St;
   end Make_ILS;

   function Has_ILS (A : Airports.Airport; R : Airports.Runway) return Boolean is
     (To_String (A.Kind) in "medium_airport" | "large_airport"
      and then R.Paved and then R.Lighted and then R.Length_M >= 1_400.0);

   function ILS_For (Airport_Idx : Positive; Rwy_Ident : String; St : out Station) return Boolean is
      A : constant Airports.Airport := Airports.All_Airports (Airport_Idx);
   begin
      if A.First_Rwy /= 0 then
         for K in A.First_Rwy .. A.Last_Rwy loop
            declare
               R : constant Airports.Runway := Airports.All_Runways (K);
            begin
               if Has_ILS (A, R) then
                  if To_String (R.Le.Ident) = Rwy_Ident then
                     St := Make_ILS (A, R, True);
                     return True;
                  elsif To_String (R.He.Ident) = Rwy_Ident then
                     St := Make_ILS (A, R, False);
                     return True;
                  end if;
               end if;
            end;
         end loop;
      end if;
      St := (others => <>);
      return False;
   end ILS_For;

   type Dist_Station is record
      D  : Real;
      St : Station;
   end record;
   type DS_Array is array (Positive range <>) of Dist_Station;
   function "<" (A, B : Dist_Station) return Boolean is (A.D < B.D);

   function Nearby (Lat, Lon : Real; Kind : Station_Kind; Max_NM : Real := 150.0;
                    Limit : Positive := 40) return Station_Vectors.Vector is
      package DS_Vectors is new Ada.Containers.Vectors (Positive, Dist_Station);
      Found : DS_Vectors.Vector;
      Max_M : constant Real := Max_NM * M_Per_NM;
      Result : Station_Vectors.Vector;
   begin
      if Kind in VOR | NDB then
         for N of Airports.All_Navaids loop
            if abs (N.Lat - Lat) < Max_M / 100_000.0 + 0.1
              and then (Kind = VOR) = (N.Kind = Airports.VOR)
            then
               declare
                  D : constant Real := Geo.Distance (Lat, Lon, N.Lat, N.Lon);
               begin
                  if D < Max_M then
                     Found.Append ((D, (Kind => Kind, Ident => N.Ident, Name => N.Name, Freq => N.Freq,
                                        Lat => N.Lat, Lon => N.Lon, Elev => N.Elev_M, Has_DME => N.Has_DME,
                                        Range_NM => (if Kind = VOR then 130.0 else 60.0), others => <>)));
                  end if;
               end;
            end if;
         end loop;
      elsif Kind = ILS then
         for A of Airports.All_Airports loop
            if A.First_Rwy /= 0 and then abs (A.Lat - Lat) < Max_M / 100_000.0 + 0.1 then
               declare
                  D : constant Real := Geo.Distance (Lat, Lon, A.Lat, A.Lon);
               begin
                  if D < Max_M then
                     for I in A.First_Rwy .. A.Last_Rwy loop
                        if Has_ILS (A, Airports.All_Runways (I)) then
                           Found.Append ((D, Make_ILS (A, Airports.All_Runways (I), True)));
                           Found.Append ((D, Make_ILS (A, Airports.All_Runways (I), False)));
                        end if;
                     end loop;
                  end if;
               end;
            end if;
         end loop;
      end if;
      declare
         Arr : DS_Array (1 .. Natural (Found.Length));
         procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Dist_Station, DS_Array);
      begin
         for I in Arr'Range loop
            Arr (I) := Found (I);
         end loop;
         Sort (Arr);
         for I in Arr'First .. Natural'Min (Arr'Last, Limit) loop
            Result.Append (Arr (I).St);
         end loop;
      end;
      return Result;
   end Nearby;

   function VOR_Near (Ident : String; Lat, Lon : Real; St : out Station) return Boolean is
   begin
      for X of Nearby (Lat, Lon, VOR, 30.0, 40) loop
         if To_String (X.Ident) = Ident then
            St := X;
            return True;
         end if;
      end loop;
      St := (others => <>);
      return False;
   end VOR_Near;

   procedure Tune (St : Station) is
   begin
      if St.Kind = NDB then
         ADF := St;
      else
         NAV1 := St;
         if St.Kind = ILS then
            OBS := St.Course;
         end if;
      end if;
   end Tune;

   function Angle_Diff (A, B : Real) return Real is
      D : Real := A - B;
   begin
      while D > 180.0 loop D := D - 360.0; end loop;
      while D < -180.0 loop D := D + 360.0; end loop;
      return D;
   end Angle_Diff;

   function Tune_ILS_Ahead (S : Aircraft.State) return Boolean is
      Best : Real := Real'Last;
      Found : Boolean := False;
   begin
      for St of Nearby (S.Lat, S.Lon, ILS, 30.0, 200) loop
         declare
            Brg_Thr : constant Real := Geo.Bearing (S.Lat, S.Lon, St.Thr_Lat, St.Thr_Lon);
            Score : constant Real := abs Angle_Diff (St.Course, S.Heading) * 3.0
              + abs Angle_Diff (Brg_Thr, St.Course)
              + Geo.Distance (S.Lat, S.Lon, St.Thr_Lat, St.Thr_Lon) / 2000.0;
         begin
            if abs Angle_Diff (St.Course, S.Heading) < 70.0 and then Score < Best then
               Best := Score;
               Tune (St);
               Found := True;
            end if;
         end;
      end loop;
      return Found;
   end Tune_ILS_Ahead;

   --  line-of-sight radio range (nm) for an aircraft at Alt_M
   function Radio_Horizon (Alt_M, Station_Elev : Real) return Real is
     (1.23 * (Sqrt (Real'Max (Alt_M / 0.3048, 0.0)) + Sqrt (Real'Max (Station_Elev / 0.3048, 0.0))) + 5.0);

   function NAV1_Indication (S : Aircraft.State) return Indication is
      St  : Station renames NAV1;
      Ind : Indication;
   begin
      if St.Kind = None or else St.Kind = NDB then
         return Ind;
      end if;
      declare
         D_M   : constant Real := Geo.Distance (S.Lat, S.Lon, St.Lat, St.Lon);
         D_NM  : constant Real := D_M / M_Per_NM;
         Brg   : constant Real := Geo.Bearing (S.Lat, S.Lon, St.Lat, St.Lon);   --  to station
         Radial : constant Real := Brg + 180.0;                                 --  from station
         Crs   : constant Real := (if St.Kind = ILS then St.Course else OBS);
         Dev   : constant Real := Angle_Diff (Radial, Crs);
         --  ahead of the station along the course?  (FROM)
         From  : constant Boolean := abs Dev < 90.0;
         Off   : constant Real := (if From then Dev else Angle_Diff (Radial, Crs + 180.0));
         Full  : constant Real := (if St.Kind = ILS then 2.5 else 10.0);
      begin
         Ind.Bearing := Brg;
         if D_NM > Real'Min (St.Range_NM, Radio_Horizon (S.Alt, St.Elev)) then
            return Ind;
         end if;
         if St.Kind = ILS then
            --  localizer: usable within 35 deg of the front course, approaching (TO side)
            if From or else abs Off > 35.0 then
               return Ind;
            end if;
         end if;
         Ind.Valid := True;
         Ind.To_From := (if From then -1 else 1);
         --  aircraft clockwise of the course line (seen from the station) -> fly the other way
         Ind.Needle := Clamp ((if From then -Off else Off) / Full, -1.0, 1.0);
         if St.Has_DME then
            Ind.DME_Valid := True;
            Ind.DME_NM := Sqrt (D_M ** 2 + (S.Alt - St.Elev) ** 2) / M_Per_NM;
         end if;
         if St.Kind = ILS then
            declare
               G_D : constant Real := Real'Max (Geo.Distance (S.Lat, S.Lon, St.GS_Lat, St.GS_Lon), 1.0);
               Ang : constant Real := Arctan (S.Alt - St.GS_Elev - 1.0, G_D) / Deg;
            begin
               if G_D < 10.0 * M_Per_NM and then abs Off < 10.0 then
                  Ind.GS_Valid := True;
                  Ind.GS_Needle := Clamp ((3.0 - Ang) / 0.7, -1.0, 1.0);
               end if;
            end;
         end if;
      end;
      return Ind;
   end NAV1_Indication;

   function ADF_Indication (S : Aircraft.State) return Indication is
      Ind : Indication;
   begin
      if ADF.Kind = NDB then
         declare
            D_NM : constant Real := Geo.Distance (S.Lat, S.Lon, ADF.Lat, ADF.Lon) / M_Per_NM;
         begin
            if D_NM < ADF.Range_NM then
               Ind.Valid := True;
               Ind.Bearing := Geo.Bearing (S.Lat, S.Lon, ADF.Lat, ADF.Lon);
               Ind.DME_NM := D_NM;
            end if;
         end;
      end if;
      return Ind;
   end ADF_Indication;
end Nav;
