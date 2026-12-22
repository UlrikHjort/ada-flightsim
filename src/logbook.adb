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

with Ada.Calendar;            use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;       use Ada.Strings.Fixed;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Airports;
with Atc_Flight;
with Failures;                use type Failures.Kind;
with Formation;
with Geo;
with Heli_Missions;
with Landing_Challenge;

package body Logbook is

   subtype Real is Long_Float;
   use type Aircraft.Engine_Kind;

   Sep : constant Character := ';';

   File_Path : Unbounded_String;

   type Stage is (Idle, Rising, Flying, Stopping);
   St : Stage := Idle;
   Up_T, Stop_T : Real := 0.0;          --  confirmation timers
   Start_Time : Time;
   Dep_Lat, Dep_Lon : Real := 0.0;      --  where it last stood
   Now_Lat, Now_Lon : Real := 0.0;      --  where it is
   Air_T, Dist_M, Max_Ft, Last_Fpm, Prev_VS : Real := 0.0;
   Landings : Natural := 0;
   Was_Ground : Boolean := True;
   Craft : Unbounded_String;
   Atc_Route : Unbounded_String;
   Failure : Failures.Kind := Failures.None;
   Julgran : Boolean := False;
   Challenge : Natural := 0;            --  the landing challenge flown
   Heli      : Natural := 0;            --  the helicopter mission flown
   Stood     : Boolean := False;        --  on the ground since the last start (else: started in the air)
   Night_Landing : Boolean := False;    --  the last touchdown was in the dark

   function Path return String is
   begin
      if Length (File_Path) = 0 then
         return (if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME")
                 else ".") & "/.config/ada-flightsim/logbook.csv";
      end if;
      return To_String (File_Path);
   end Path;

   procedure Set_Path (Path : String) is
   begin
      File_Path := To_Unbounded_String (Path);
   end Set_Path;

   function In_Flight return Boolean is (St in Flying | Stopping);

   function Img (X : Real) return String is (Trim (Integer'Image (Integer (X)), Ada.Strings.Left));
   function Count (N : Natural; Word : String) return String is
     (Img (Real (N)) & " " & Word & (if N = 1 then "" else "s"));

   --  the airport here (within 4 km), or the position
   function Place (Lat, Lon : Real; Heli : Boolean) return String is
      Best   : Natural := 0;
      Best_D : Real := 4_000.0;
   begin
      for K in Airports.All_Airports.First_Index .. Airports.All_Airports.Last_Index loop
         declare
            A : Airports.Airport renames Airports.All_Airports (K);
         begin
            if abs (A.Lat - Lat) < 0.05 and then abs (A.Lon - Lon) < 0.1
              and then (A.First_Rwy /= 0 or else Heli)
              and then To_String (A.Kind) /= "closed"
            then
               declare
                  D : constant Real := Geo.Distance (Lat, Lon, A.Lat, A.Lon);
               begin
                  if D < Best_D then
                     Best_D := D;
                     Best := K;
                  end if;
               end;
            end if;
         end;
      end loop;
      if Best /= 0 then
         return To_String (Airports.All_Airports (Best).Ident);
      end if;
      declare
         function F (X : Real; P, N : Character) return String is
            V : constant Integer := Integer (abs X * 100.0);
            Frac : constant String := Trim (Integer'Image (100 + V mod 100), Ada.Strings.Left);
         begin
            return Trim (Integer'Image (V / 100), Ada.Strings.Left) & "." & Frac (2 .. 3) & (if X >= 0.0 then P else N);
         end F;
      begin
         return F (Lat, 'N', 'S') & " " & F (Lon, 'E', 'W');
      end;
   end Place;

   function Hours (Sec : Real) return String is
      M : constant Integer := Integer (Sec / 60.0);
      Mm : constant String := Trim (Integer'Image (100 + M mod 60), Ada.Strings.Left);
   begin
      return Trim (Integer'Image (M / 60), Ada.Strings.Left) & ":" & Mm (2 .. 3);
   end Hours;

   procedure Write (Result : String; Lat, Lon : Real) is
      use Ada.Text_IO;
      F : File_Type;
      Rotor : constant Boolean := Aircraft.Current.Engine = Aircraft.Turboshaft;
      Notes : Unbounded_String;
      procedure Note (S : String) is
      begin
         Notes := Notes & (if Length (Notes) > 0 then ", " else "") & S;
      end Note;
      Score : constant Integer := Atc_Flight.Final_Score;
   begin
      if Length (Atc_Route) > 0 then
         Note ("ATC flight " & To_String (Atc_Route)
               & (if Score >= 0 and then Result = "Landed" then ", score" & Integer'Image (Score) & "/100" else ""));
      end if;
      if Julgran then
         Note ("Christmas tree formation");
      end if;
      case Failure is
         when Failures.None => null;
         when Failures.Engine => Note ("engine failure");
         when Failures.Engine_Fire => Note ("engine fire");
         when Failures.Hydraulics => Note ("hydraulic failure");
      end case;
      if Challenge /= 0 then
         Note ("landing challenge: " & Landing_Challenge.All_Challenges (Challenge).Title.all
               & (if Landing_Challenge.Final_Score >= 0
                  then ", score" & Integer'Image (Landing_Challenge.Final_Score) & "/100" else ""));
      end if;
      if Heli /= 0 then
         Note ("helicopter mission: " & Heli_Missions.All_Missions (Heli).Title.all
               & (if Heli_Missions.Final_Score >= 0 then ", score" & Integer'Image (Heli_Missions.Final_Score) & "/100"
                  else ""));
      end if;
      if Night_Landing then
         Note ("night landing");
      end if;
      if Landings > 1 then
         Note (Img (Real (Landings - 1)) & " touch-and-go");
      end if;
      declare
         Dir : constant String := Ada.Directories.Containing_Directory (Path);
      begin
         if not Ada.Directories.Exists (Dir) then
            Ada.Directories.Create_Path (Dir);
         end if;
      end;
      if Ada.Directories.Exists (Path) then
         Open (F, Append_File, Path);
      else
         Create (F, Out_File, Path);
         Put_Line (F, "Date (UTC);Aircraft;From;To;Air time;Distance km;Max altitude ft;Landings;"
                   & "Touchdown fpm;Result;Notes");
      end if;
      Put_Line (F, Ada.Calendar.Formatting.Image (Start_Time) (1 .. 16) & Sep & To_String (Craft) & Sep
                & Place (Dep_Lat, Dep_Lon, Rotor) & Sep & Place (Lat, Lon, Rotor) & Sep & Hours (Air_T) & Sep
                & Img (Dist_M / 1000.0) & Sep & Img (Max_Ft) & Sep & Img (Real (Landings)) & Sep
                & (if Landings > 0 then Img (Last_Fpm) else "") & Sep & Result & Sep & To_String (Notes));
      Close (F);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
   end Write;

   procedure Update (Dt : Long_Float; P : Aircraft.State; Aircraft_Name : String;
                     Night : Boolean := False) is
   begin
      Now_Lat := P.Lat;
      Now_Lon := P.Lon;
      case St is
         when Idle | Rising =>
            if P.On_Ground or else P.Crashed then
               St := Idle;
               Up_T := 0.0;
               Stood := True;
               Dep_Lat := P.Lat;
               Dep_Lon := P.Lon;
            elsif P.AGL > 10.0 then
               if not Stood then            --  a start in the air
                  Stood := True;
                  Dep_Lat := P.Lat;
                  Dep_Lon := P.Lon;
               end if;
               St := Rising;
               Up_T := Up_T + Dt;
               if Up_T > 3.0 then
                  St := Flying;
                  Start_Time := Clock;
                  Air_T := Up_T;
                  Dist_M := 0.0;
                  Max_Ft := P.Alt / 0.3048;
                  Landings := 0;
                  Night_Landing := False;
                  Craft := To_Unbounded_String (Aircraft_Name);
                  Atc_Route := To_Unbounded_String (Atc_Flight.Route_Name);
                  Failure := Failures.None;
                  Julgran := Formation.Active;
                  Challenge := Landing_Challenge.Current;
                  Heli := Heli_Missions.Current;
               end if;
            end if;
         when Flying | Stopping =>
            Dist_M := Dist_M + P.GS_Kt * 0.514_444 * Dt;
            Max_Ft := Real'Max (Max_Ft, P.Alt / 0.3048);
            if Failures.Failed /= Failures.None then
               Failure := Failures.Failed;
            end if;
            if not P.On_Ground then
               Air_T := Air_T + Dt;
            end if;
            if P.Crashed then
               Write ("Crashed", P.Lat, P.Lon);
               St := Idle;
               return;
            end if;
            if P.On_Ground and then not Was_Ground then
               Landings := Landings + 1;
               Last_Fpm := -Prev_VS;
               Night_Landing := Night;
            end if;
            if P.On_Ground and then P.GS_Kt < 30.0 then
               St := Stopping;
               Stop_T := Stop_T + Dt;
               if Stop_T > 3.0 then
                  Write ("Landed", P.Lat, P.Lon);
                  St := Idle;
                  Dep_Lat := P.Lat;
                  Dep_Lon := P.Lon;
               end if;
            else
               St := Flying;
               Stop_T := 0.0;
            end if;
      end case;
      Was_Ground := P.On_Ground;
      if not P.On_Ground then
         Prev_VS := P.VS_Fpm;
      end if;
   end Update;

   procedure Interrupt (Why : String) is
   begin
      if In_Flight and then Air_T > 60.0 then
         Write ("Not finished (" & Why & ")", Now_Lat, Now_Lon);
      end if;
      St := Idle;
      Up_T := 0.0;
      Stop_T := 0.0;
      Stood := False;
   end Interrupt;

   ------------------------------------------------------------------
   --  the report
   ------------------------------------------------------------------
   type Field_Array is array (1 .. 11) of Unbounded_String;

   function Split (Line : String) return Field_Array is
      R : Field_Array;
      K : Positive := 1;
      First : Positive := Line'First;
   begin
      for I in Line'Range loop
         if Line (I) = Sep and then K < R'Last then
            R (K) := To_Unbounded_String (Line (First .. I - 1));
            K := K + 1;
            First := I + 1;
         end if;
      end loop;
      R (K) := To_Unbounded_String (Line (First .. Line'Last));
      return R;
   end Split;

   function Minutes (H : String) return Natural is
      C : constant Natural := Index (H, ":");
   begin
      if C = 0 then
         return 0;
      end if;
      return Natural'Value (H (H'First .. C - 1)) * 60 + Natural'Value (H (C + 1 .. H'Last));
   exception
      when others => return 0;
   end Minutes;

   function Report (Max : Positive := 200) return String is
      use Ada.Text_IO;
      package Line_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
      Lines : Line_Vectors.Vector;
      type Craft_Total is record
         Name : Unbounded_String;
         Min, Flights, Lands : Natural := 0;
      end record;
      package Craft_Vectors is new Ada.Containers.Vectors (Positive, Craft_Total);
      Crafts : Craft_Vectors.Vector;
      F : File_Type;
      Total_Min, Flights, Lands, Crashes : Natural := 0;
      Out_S : Unbounded_String;
      NL : constant String := (1 => ASCII.LF);
      function Pad (S : String; N : Positive) return String is
        (if S'Length >= N then S (S'First .. S'First + N - 2) & " " else S & (1 .. N - S'Length => ' '));
   begin
      if not Ada.Directories.Exists (Path) then
         return "The logbook is empty: no flights yet." & NL & NL
           & "Every flight from take-off to the full stop is written down here by itself.";
      end if;
      Open (F, In_File, Path);
      if not End_Of_File (F) then
         Skip_Line (F);                    --  the header
      end if;
      while not End_Of_File (F) loop
         declare
            L : constant String := Get_Line (F);
         begin
            if L'Length > 10 then
               Lines.Append (To_Unbounded_String (L));
               declare
                  R : constant Field_Array := Split (L);
                  M : constant Natural := Minutes (To_String (R (5)));
                  N : constant Natural := Natural'Value ("0" & To_String (R (8)));
                  Found : Boolean := False;
               begin
                  Flights := Flights + 1;
                  Total_Min := Total_Min + M;
                  Lands := Lands + N;
                  if To_String (R (10)) = "Crashed" then
                     Crashes := Crashes + 1;
                  end if;
                  for C of Crafts loop
                     if C.Name = R (2) then
                        C.Min := C.Min + M;
                        C.Flights := C.Flights + 1;
                        C.Lands := C.Lands + N;
                        Found := True;
                     end if;
                  end loop;
                  if not Found then
                     Crafts.Append ((R (2), M, 1, N));
                  end if;
               end;
            end if;
         exception
            when others => null;
         end;
      end loop;
      Close (F);

      Out_S := To_Unbounded_String ("Total: " & Count (Flights, "flight") & ", "
                                    & Hours (Real (Total_Min) * 60.0) & " h in the air, "
                                    & Count (Lands, "landing") & ", " & Img (Real (Crashes)) & (if Crashes = 1 then " crash" else " crashes") & NL & NL);
      for C of Crafts loop
         Append (Out_S, "  " & Pad (To_String (C.Name), 40) & Pad (Hours (Real (C.Min) * 60.0) & " h", 10)
                 & Pad (Count (C.Flights, "flight"), 12) & Count (C.Lands, "landing") & NL);
      end loop;
      Append (Out_S, NL & Pad ("Date (UTC)", 18) & Pad ("Aircraft", 28) & Pad ("From", 15) & Pad ("To", 15)
              & Pad ("Time", 7) & Pad ("km", 6) & Pad ("Max ft", 8) & Pad ("Ldg", 5) & Pad ("fpm", 6)
              & "Result" & NL);
      for K in reverse Integer'Max (1, Lines.Last_Index - Max + 1) .. Lines.Last_Index loop
         declare
            R : constant Field_Array := Split (To_String (Lines (K)));
         begin
            Append (Out_S, Pad (To_String (R (1)), 18) & Pad (To_String (R (2)), 28) & Pad (To_String (R (3)), 15)
                    & Pad (To_String (R (4)), 15) & Pad (To_String (R (5)), 7) & Pad (To_String (R (6)), 6)
                    & Pad (To_String (R (7)), 8) & Pad (To_String (R (8)), 5) & Pad (To_String (R (9)), 6)
                    & To_String (R (10))
                    & (if Length (R (11)) > 0 then " - " & To_String (R (11)) else "") & NL);
         end;
      end loop;
      Append (Out_S, NL & "File: " & Path);
      return To_String (Out_S);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         return "The logbook could not be read: " & Path;
   end Report;
end Logbook;
