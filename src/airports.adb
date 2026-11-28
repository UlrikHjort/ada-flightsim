-- ***************************************************************************
--                     Ada Flight Simulator - Airports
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

with Ada.Text_IO;            use Ada.Text_IO;
with Ada.Directories;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Strings.Hash;
with Ada.Characters.Handling;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Net;
with Geo;
with Terrain;

package body Airports is

   Ft : constant := 0.3048;

   package Index_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (String, Positive, Ada.Strings.Hash, "=");
   By_Ident : Index_Maps.Map;

   package Field_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
   subtype Fields is Field_Vectors.Vector;

   procedure Split_CSV (Line : String; F : out Fields) is
      Cur : Unbounded_String;
      In_Q : Boolean := False;
      I : Natural := Line'First;
   begin
      F.Clear;
      while I <= Line'Last loop
         declare
            C : constant Character := Line (I);
         begin
            if In_Q then
               if C = '"' then
                  if I < Line'Last and then Line (I + 1) = '"' then
                     Append (Cur, '"');
                     I := I + 1;
                  else
                     In_Q := False;
                  end if;
               else
                  Append (Cur, C);
               end if;
            elsif C = '"' then
               In_Q := True;
            elsif C = ',' then
               F.Append (Cur);
               Cur := Null_Unbounded_String;
            elsif C /= ASCII.CR then
               Append (Cur, C);
            end if;
         end;
         I := I + 1;
      end loop;
      F.Append (Cur);
   end Split_CSV;

   --  Read one CSV record; quoted fields may contain line breaks
   function Get_Record (F : File_Type) return String is
      Rec : Unbounded_String := To_Unbounded_String (Get_Line (F));
      function Open_Quote return Boolean is
         N : Natural := 0;
      begin
         for C of To_String (Rec) loop
            if C = '"' then
               N := N + 1;
            end if;
         end loop;
         return N mod 2 = 1;
      end Open_Quote;
   begin
      while Open_Quote and then not End_Of_File (F) loop
         Append (Rec, ' ' & Get_Line (F));
      end loop;
      return To_String (Rec);
   end Get_Record;

   function Col (Header : Fields; Name : String) return Positive is
   begin
      for I in Header.First_Index .. Header.Last_Index loop
         if To_String (Header (I)) = Name then
            return I;
         end if;
      end loop;
      raise Constraint_Error with "CSV column missing: " & Name;
   end Col;

   function Get (F : Fields; I : Positive) return String is
     (if I <= F.Last_Index then To_String (F (I)) else "");

   function Num (S : String; Default : Real := 0.0) return Real is
   begin
      if S = "" then
         return Default;
      end if;
      return Real'Value (S);
   exception
      when Constraint_Error => return Default;
   end Num;

   function Has_Num (S : String) return Boolean is
   begin
      if S = "" then
         return False;
      end if;
      declare
         X : constant Real := Real'Value (S);
         pragma Unreferenced (X);
      begin
         return True;
      end;
   exception
      when Constraint_Error => return False;
   end Has_Num;

   procedure Ensure (Cache_Dir, Name : String) is
      Path : constant String := Cache_Dir & "/ourairports/" & Name;
   begin
      if not Ada.Directories.Exists (Path) then
         Put_Line ("Downloading " & Name & " from OurAirports ...");
         if not Net.Fetch_File ("https://davidmegginson.github.io/ourairports-data/" & Name, Path) then
            raise Program_Error with "could not download " & Name;
         end if;
      end if;
   end Ensure;

   procedure Load (Cache_Dir : String) is
      F      : File_Type;
      Header, Row : Fields;
      package Rwy_Lists is new Ada.Containers.Indefinite_Hashed_Maps
        (String, Runway_Vectors.Vector, Ada.Strings.Hash, "=", Runway_Vectors."=");
      Pending : Rwy_Lists.Map;
   begin
      Ensure (Cache_Dir, "airports.csv");
      Ensure (Cache_Dir, "runways.csv");
      Ensure (Cache_Dir, "navaids.csv");

      --  runways first, grouped by airport ident
      Open (F, In_File, Cache_Dir & "/ourairports/runways.csv");
      Split_CSV (Get_Record (F), Header);
      declare
         C_Apt : constant Positive := Col (Header, "airport_ident");
         C_Len : constant Positive := Col (Header, "length_ft");
         C_Wid : constant Positive := Col (Header, "width_ft");
         C_Sur : constant Positive := Col (Header, "surface");
         C_Lit : constant Positive := Col (Header, "lighted");
         C_Clo : constant Positive := Col (Header, "closed");
         C_LeI : constant Positive := Col (Header, "le_ident");
         C_LeLa : constant Positive := Col (Header, "le_latitude_deg");
         C_LeLo : constant Positive := Col (Header, "le_longitude_deg");
         C_LeEl : constant Positive := Col (Header, "le_elevation_ft");
         C_LeHd : constant Positive := Col (Header, "le_heading_degT");
         C_LeDt : constant Positive := Col (Header, "le_displaced_threshold_ft");
         C_HeI : constant Positive := Col (Header, "he_ident");
         C_HeLa : constant Positive := Col (Header, "he_latitude_deg");
         C_HeLo : constant Positive := Col (Header, "he_longitude_deg");
         C_HeEl : constant Positive := Col (Header, "he_elevation_ft");
         C_HeHd : constant Positive := Col (Header, "he_heading_degT");
         C_HeDt : constant Positive := Col (Header, "he_displaced_threshold_ft");
      begin
         while not End_Of_File (F) loop
            Split_CSV (Get_Record (F), Row);
            if Get (Row, C_Clo) /= "1" and then Has_Num (Get (Row, C_LeLa))
              and then Has_Num (Get (Row, C_HeLa))
            then
               declare
                  R : Runway;
                  S : constant String := Ada.Characters.Handling.To_Upper (Get (Row, C_Sur));
                  Key : constant String := Get (Row, C_Apt);
               begin
                  R.Airport := To_Unbounded_String (Key);
                  R.Length_M := Num (Get (Row, C_Len)) * Ft;
                  R.Width_M := Num (Get (Row, C_Wid), 75.0) * Ft;
                  if R.Width_M < 5.0 then
                     R.Width_M := 23.0;
                  end if;
                  R.Surface := To_Unbounded_String (S);
                  R.Lighted := Get (Row, C_Lit) = "1";
                  R.Paved := S'Length >= 3 and then
                    (S (S'First .. S'First + 2) in "ASP" | "CON" | "BIT" | "PEM" | "TAR");
                  R.Le := (To_Unbounded_String (Get (Row, C_LeI)), Num (Get (Row, C_LeLa)),
                           Num (Get (Row, C_LeLo)), Num (Get (Row, C_LeEl)) * Ft,
                           Num (Get (Row, C_LeHd), -1.0), Num (Get (Row, C_LeDt)) * Ft);
                  R.He := (To_Unbounded_String (Get (Row, C_HeI)), Num (Get (Row, C_HeLa)),
                           Num (Get (Row, C_HeLo)), Num (Get (Row, C_HeEl)) * Ft,
                           Num (Get (Row, C_HeHd), -1.0), Num (Get (Row, C_HeDt)) * Ft);
                  --  fill in missing headings / length from the coordinates
                  R.Le.Heading := Geo.Bearing (R.Le.Lat, R.Le.Lon, R.He.Lat, R.He.Lon);
                  R.He.Heading := Geo.Bearing (R.He.Lat, R.He.Lon, R.Le.Lat, R.Le.Lon);
                  R.Length_M := Geo.Distance (R.Le.Lat, R.Le.Lon, R.He.Lat, R.He.Lon);
                  if R.Length_M > 50.0 and then R.Length_M < 6_000.0 then
                     if not Pending.Contains (Key) then
                        Pending.Insert (Key, Runway_Vectors.Empty_Vector);
                     end if;
                     Pending.Reference (Key).Append (R);
                  end if;
               end;
            end if;
         end loop;
      end;
      Close (F);

      Open (F, In_File, Cache_Dir & "/ourairports/airports.csv");
      Split_CSV (Get_Record (F), Header);
      declare
         C_Id   : constant Positive := Col (Header, "ident");
         C_Type : constant Positive := Col (Header, "type");
         C_Name : constant Positive := Col (Header, "name");
         C_Lat  : constant Positive := Col (Header, "latitude_deg");
         C_Lon  : constant Positive := Col (Header, "longitude_deg");
         C_El   : constant Positive := Col (Header, "elevation_ft");
         C_Ctry : constant Positive := Col (Header, "iso_country");
         C_City : constant Positive := Col (Header, "municipality");
      begin
         while not End_Of_File (F) loop
            Split_CSV (Get_Record (F), Row);
            declare
               A : Airport;
               Id : constant String := Get (Row, C_Id);
            begin
               A.Ident := To_Unbounded_String (Id);
               A.Kind := To_Unbounded_String (Get (Row, C_Type));
               A.Name := To_Unbounded_String (Get (Row, C_Name));
               A.Lat := Num (Get (Row, C_Lat));
               A.Lon := Num (Get (Row, C_Lon));
               A.Elev_M := Num (Get (Row, C_El)) * Ft;
               A.Country := To_Unbounded_String (Get (Row, C_Ctry));
               A.City := To_Unbounded_String (Get (Row, C_City));
               if Pending.Contains (Id) then
                  A.First_Rwy := All_Runways.Last_Index + 1;
                  for R of Pending.Element (Id) loop
                     declare
                        RR : Runway := R;
                     begin
                        --  reject runways whose ends are nowhere near the airport (data errors)
                        if Geo.Distance (A.Lat, A.Lon, RR.Le.Lat, RR.Le.Lon) > 8_000.0
                          or else Geo.Distance (A.Lat, A.Lon, RR.He.Lat, RR.He.Lon) > 8_000.0
                        then
                           goto Skip;
                        end if;
                        if RR.Le.Elev_M = 0.0 then
                           RR.Le.Elev_M := A.Elev_M;
                        end if;
                        if RR.He.Elev_M = 0.0 then
                           RR.He.Elev_M := A.Elev_M;
                        end if;
                        All_Runways.Append (RR);
                        <<Skip>>
                     end;
                  end loop;
                  A.Last_Rwy := All_Runways.Last_Index;
                  if A.Last_Rwy < A.First_Rwy then
                     A.First_Rwy := 0;
                     A.Last_Rwy := 0;
                  end if;
               end if;
               All_Airports.Append (A);
               By_Ident.Include (Id, All_Airports.Last_Index);
            end;
         end loop;
      end;
      Close (F);
      --  radio navigation aids
      Open (F, In_File, Cache_Dir & "/ourairports/navaids.csv");
      Split_CSV (Get_Record (F), Header);
      declare
         C_Id   : constant Positive := Col (Header, "ident");
         C_Name : constant Positive := Col (Header, "name");
         C_Type : constant Positive := Col (Header, "type");
         C_Freq : constant Positive := Col (Header, "frequency_khz");
         C_Lat  : constant Positive := Col (Header, "latitude_deg");
         C_Lon  : constant Positive := Col (Header, "longitude_deg");
         C_El   : constant Positive := Col (Header, "elevation_ft");
         C_Var  : constant Positive := Col (Header, "magnetic_variation_deg");
      begin
         while not End_Of_File (F) loop
            Split_CSV (Get_Record (F), Row);
            declare
               T : constant String := Get (Row, C_Type);
               N : Navaid;
            begin
               if Has_Num (Get (Row, C_Lat)) and then Has_Num (Get (Row, C_Freq)) then
                  N.Ident := To_Unbounded_String (Get (Row, C_Id));
                  N.Name := To_Unbounded_String (Get (Row, C_Name));
                  N.Lat := Num (Get (Row, C_Lat));
                  N.Lon := Num (Get (Row, C_Lon));
                  N.Elev_M := Num (Get (Row, C_El)) * Ft;
                  N.Mag_Var := Num (Get (Row, C_Var));
                  N.Has_DME := T in "VOR-DME" | "VORTAC" | "NDB-DME" | "DME" | "TACAN";
                  if T in "VOR" | "VOR-DME" | "VORTAC" then
                     N.Kind := VOR;
                     N.Freq := Num (Get (Row, C_Freq)) / 1000.0;
                     All_Navaids.Append (N);
                  elsif T in "NDB" | "NDB-DME" then
                     N.Kind := NDB;
                     N.Freq := Num (Get (Row, C_Freq));
                     All_Navaids.Append (N);
                  end if;
               end if;
            end;
         end loop;
      end;
      Close (F);
      Put_Line ("Airports:" & All_Airports.Length'Image & " airports," & All_Runways.Length'Image & " runways,"
                & All_Navaids.Length'Image & " VOR/NDB");
   end Load;

   function Find (Ident : String) return Natural is
      C : constant Index_Maps.Cursor := By_Ident.Find (Ada.Characters.Handling.To_Upper (Ident));
   begin
      return (if Index_Maps.Has_Element (C) then Index_Maps.Element (C) else 0);
   end Find;

   procedure Runway_Start (Airport_Idx : Positive; Rwy_Ident : String; Wind_From : Real;
                           Lat, Lon, Elev, Heading : out Real; Chosen : out Unbounded_String) is
      A : constant Airport := All_Airports (Airport_Idx);
      Best_Score : Real := Real'First;
      procedure Consider (E, Other : Runway_End; R : Runway) is
         Score : Real := Cos ((E.Heading - Wind_From) * Deg) * 1000.0 + R.Length_M / 100.0;
      begin
         if not R.Paved then
            Score := Score - 2000.0;
         end if;
         if (Rwy_Ident /= "" and then To_String (E.Ident) = Rwy_Ident)
           or else (Rwy_Ident = "" and then Score > Best_Score)
         then
            Best_Score := (if Rwy_Ident /= "" then Real'Last else Score);
            Chosen := E.Ident;
            Heading := E.Heading;
            Elev := E.Elev_M;
            --  line up 30 m (or past displaced threshold) down the runway
            Lat := E.Lat;
            Lon := E.Lon;
            declare
               Along : constant Real := E.Displaced + 30.0;
               F : constant Real := Along / Real'Max (R.Length_M, 1.0);
            begin
               Lat := E.Lat + (Other.Lat - E.Lat) * F;
               Lon := E.Lon + (Other.Lon - E.Lon) * F;
            end;
         end if;
      end Consider;
   begin
      Lat := A.Lat;
      Lon := A.Lon;
      Elev := A.Elev_M;
      Heading := 0.0;
      Chosen := Null_Unbounded_String;
      if A.First_Rwy = 0 then
         return;
      end if;
      for I in A.First_Rwy .. A.Last_Rwy loop
         Consider (All_Runways (I).Le, All_Runways (I).He, All_Runways (I));
         Consider (All_Runways (I).He, All_Runways (I).Le, All_Runways (I));
      end loop;
   end Runway_Start;

   procedure Register_Flat_Zones is
   begin
      for A of All_Airports loop
         if A.First_Rwy /= 0 and then To_String (A.Kind) in "small_airport" | "medium_airport" | "large_airport"
         then
            declare
               Clat, Clon, Rad : Real := 0.0;
               Elev : Real := 0.0;
               Cnt : Natural := 0;
            begin
               for I in A.First_Rwy .. A.Last_Rwy loop
                  Clat := Clat + All_Runways (I).Le.Lat + All_Runways (I).He.Lat;
                  Clon := Clon + All_Runways (I).Le.Lon + All_Runways (I).He.Lon;
                  Elev := Elev + All_Runways (I).Le.Elev_M + All_Runways (I).He.Elev_M;
                  Cnt := Cnt + 2;
               end loop;
               Clat := Clat / Real (Cnt);
               Clon := Clon / Real (Cnt);
               Elev := Elev / Real (Cnt);
               for I in A.First_Rwy .. A.Last_Rwy loop
                  Rad := Real'Max (Rad, Geo.Distance (Clat, Clon, All_Runways (I).Le.Lat, All_Runways (I).Le.Lon));
                  Rad := Real'Max (Rad, Geo.Distance (Clat, Clon, All_Runways (I).He.Lat, All_Runways (I).He.Lon));
               end loop;
               if Rad < 5_000.0 then
                  Terrain.Add_Flat_Zone (Clat, Clon, Rad + 150.0, Elev);
               end if;
            end;
         end if;
      end loop;
   end Register_Flat_Zones;
end Airports;
