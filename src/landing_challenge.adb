-- ***************************************************************************
--                     Ada Flight Simulator - Landing challenge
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


with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Fixed;       use Ada.Strings.Fixed;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Airports;
with Geo;
with Math3D;                  use Math3D;

package body Landing_Challenge is

   Slope : constant := 0.052_41;            --  3 degrees

   type Stage is (Off, Approach, Rolling, Over);
   St       : Stage := Off;
   Cur      : Natural := 0;
   Save_It  : Boolean := True;
   O_Lat, O_Lon, O_Elev, O_Hdg : Real := 0.0;       --  the runway start point
   O_Along  : constant Real := 30.0;                 --  the start point is this far past the landing threshold
   Rwy_Len, Width : Real := 2_000.0;         --  from the landing threshold; full width
   Along, Cross, Slope_Dev : Real := 0.0;
   Was_Ground : Boolean := False;
   Prev_VS, Air_T, Stop_T : Real := 0.0;
   L        : Landing;
   Pt       : Points;
   Result   : Integer := -1;
   Verdict  : Unbounded_String;
   Msg      : Unbounded_String;
   File     : Unbounded_String;
   Bests    : array (All_Challenges'Range) of Integer := (others => -1);
   Loaded   : Boolean := False;

   function Img (X : Real) return String is (Trim (Integer'Image (Integer (X)), Ada.Strings.Left));

   ------------------------------------------------------------------
   --  best scores
   ------------------------------------------------------------------
   function Path return String is
     (if Length (File) > 0 then To_String (File)
      else (if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".")
        & "/.config/ada-flightsim/landing.cfg");

   procedure Set_Path (Path : String) is
   begin
      File := To_Unbounded_String (Path);
      Loaded := False;
   end Set_Path;

   procedure Load is
      use Ada.Text_IO;
      F : File_Type;
   begin
      if Loaded then
         return;
      end if;
      Loaded := True;
      Bests := (others => -1);
      if not Ada.Directories.Exists (Path) then
         return;
      end if;
      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            Row : constant String := Get_Line (F);
            Eq  : constant Natural := Index (Row, "=");
         begin
            for K in Bests'Range loop
               if Eq > 1 and then Row (Row'First .. Eq - 1) = All_Challenges (K).Id.all then
                  Bests (K) := Integer'Max (-1, Integer'Min (100, Integer'Value (Row (Eq + 1 .. Row'Last))));
               end if;
            end loop;
         exception
            when Constraint_Error => null;          --  a line that is not ours
         end;
      end loop;
      Close (F);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
   end Load;

   procedure Save is
      use Ada.Text_IO;
      F : File_Type;
      Dir : constant String := Ada.Directories.Containing_Directory (Path);
   begin
      if not Ada.Directories.Exists (Dir) then
         Ada.Directories.Create_Path (Dir);
      end if;
      Create (F, Out_File, Path);
      for K in Bests'Range loop
         if Bests (K) >= 0 then
            Put_Line (F, All_Challenges (K).Id.all & "=" & Img (Real (Bests (K))));
         end if;
      end loop;
      Close (F);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
   end Save;

   function Best (K : Positive) return Integer is
   begin
      Load;
      return Bests (K);
   end Best;

   ------------------------------------------------------------------
   --  the score
   ------------------------------------------------------------------
   function Aim_Point (Length_M : Long_Float) return Long_Float is (if Length_M < 1_200.0 then 150.0 else 300.0);

   function Score (L : Landing; Length_M : Long_Float) return Points is
      --  Full up to A, falling to nothing at B
      function Part (Full : Natural; X, A, B : Real) return Natural is
        (Natural (Real (Full) * Clamp ((B - X) / (B - A), 0.0, 1.0)));
      Aim : constant Real := Aim_Point (Length_M);
      R   : Points;
   begin
      R.Soft := Part (40, L.Sink_Fpm, 180.0, 650.0);
      R.Centre := Part (20, abs L.Cross_M, 2.0, 15.0);
      R.Point := (if L.Along_M < 0.0 then 0 else Part (25, abs (L.Along_M - Aim), Aim / 3.0, Aim * 1.6));
      R.Roll := (if L.Left_Rwy then 0 else Natural'Max (0, 15 - 5 * L.Bounces));
      R.Total := R.Soft + R.Centre + R.Point + R.Roll;
      if L.Left_Rwy or else L.Along_M < 0.0 then
         R.Total := Natural'Min (R.Total, 40);      --  not a landing on the runway
      end if;
      return R;
   end Score;

   ------------------------------------------------------------------
   function Start_Distance (C : Challenge) return Long_Float is (C.Height_Ft * 0.3048 / Slope - 300.0);

   procedure Start (K : Positive; Lat, Lon, Elev_M, Hdg : Long_Float; Keep : Boolean := True) is
      A : constant Natural := Airports.Find (All_Challenges (K).Airport.all);
   begin
      Cur := K;
      Save_It := Keep;
      O_Lat := Lat;
      O_Lon := Lon;
      O_Elev := Elev_M;
      O_Hdg := Hdg;
      Rwy_Len := 2_000.0;
      Width := 45.0;
      if A /= 0 and then Airports.All_Airports (A).First_Rwy /= 0 then
         for I in Airports.All_Airports (A).First_Rwy .. Airports.All_Airports (A).Last_Rwy loop
            declare
               R : constant Airports.Runway := Airports.All_Runways (I);
            begin
               if To_String (R.Le.Ident) = All_Challenges (K).Runway.all then
                  Rwy_Len := R.Length_M - R.Le.Displaced;
                  Width := R.Width_M;
               elsif To_String (R.He.Ident) = All_Challenges (K).Runway.all then
                  Rwy_Len := R.Length_M - R.He.Displaced;
                  Width := R.Width_M;
               end if;
            end;
         end loop;
      end if;
      St := Approach;
      L := (others => <>);
      Pt := (others => <>);
      Result := -1;
      Was_Ground := False;
      Prev_VS := 0.0;
      Air_T := 0.0;
      Stop_T := 0.0;
      Verdict := Null_Unbounded_String;
      Msg := To_Unbounded_String (All_Challenges (K).Title.all & ": " & All_Challenges (K).Hint.all);
   end Start;

   procedure Stop is
   begin
      St := Off;
      Cur := 0;
      Result := -1;
      Msg := Null_Unbounded_String;
   end Stop;

   function Active return Boolean is (St /= Off);
   function Current return Natural is (Cur);
   function Final_Score return Integer is (Result);

   procedure Finish (Total : Natural; Text : String) is
      Old : constant Integer := Best (Cur);
   begin
      St := Over;
      Result := Total;
      Verdict := To_Unbounded_String (Text);
      if Total > Old and then Total > 0 then
         Bests (Cur) := Total;
         if Old >= 0 then
            Append (Verdict, "  New best (before:" & Integer'Image (Old) & ")");
         end if;
         if Save_It then
            Save;
         end if;
      end if;
      Msg := To_Unbounded_String (Text & ": " & Img (Real (Total)) & "/100");
   end Finish;

   procedure Update (Dt : Long_Float; P : Aircraft.State) is
      D : constant Real := Geo.Distance (O_Lat, O_Lon, P.Lat, P.Lon);
      B : constant Real := (Geo.Bearing (O_Lat, O_Lon, P.Lat, P.Lon) - O_Hdg) * Deg;
   begin
      if St in Off | Over then
         return;
      end if;
      Along := D * Cos (B) + O_Along;
      Cross := D * Sin (B);
      Slope_Dev := (if Along < -200.0 and then P.AGL > 1.0
                    then Arctan (P.Alt - Aircraft.Gear_Height - O_Elev, 300.0 - Along) / Deg - 3.0 else 0.0);
      if P.Crashed then
         Finish (0, "Crashed");
         return;
      end if;
      if P.On_Ground then
         if not Was_Ground then
            if St = Approach then
               St := Rolling;
               L.Along_M := Along;
               L.Cross_M := Cross;
            elsif Air_T > 0.5 then
               L.Bounces := L.Bounces + 1;
            end if;
            L.Sink_Fpm := Real'Max (L.Sink_Fpm, -Prev_VS);
         end if;
         Air_T := 0.0;
         if abs Cross > Width / 2.0 + 2.0 or else Along > Rwy_Len + 10.0 then
            L.Left_Rwy := True;
         end if;
         Stop_T := (if P.GS_Kt < 25.0 then Stop_T + Dt else 0.0);
         if Stop_T > 1.0 then
            Pt := Score (L, Rwy_Len);
            Finish (Pt.Total,
                    (if L.Along_M < 0.0 then "Short of the runway"
                     elsif L.Left_Rwy then "Off the runway"
                     elsif Pt.Total >= 90 then "Excellent landing"
                     elsif Pt.Total >= 75 then "Good landing"
                     elsif Pt.Total >= 50 then "A landing"
                     else "Any landing you can walk away from"));
         end if;
      else
         Air_T := Air_T + Dt;
         Prev_VS := P.VS_Fpm;
         if St = Rolling and then Air_T > 8.0 then
            St := Approach;                    --  went around: only the next landing counts
            L := (others => <>);
         elsif D > 30_000.0 then
            Finish (0, "Flown away from the runway");
         end if;
      end if;
      Was_Ground := P.On_Ground;
   end Update;

   function Good return Boolean is
     (case St is
         when Approach => (abs Slope_Dev < 0.7 or else Along > -400.0) and then abs Cross < Real'Max (20.0, -Along * 0.03),
         when Rolling => not L.Left_Rwy,
         when Over => Result >= 75,
         when Off => True);

   function Status (Line : Positive) return String is
      C : Challenge renames All_Challenges (Integer'Max (Cur, 1));
      function Side (X : Real) return String is (if X > 0.0 then " right" else " left");
   begin
      if St = Off then
         return "";
      end if;
      if Line = 1 then
         return "Landing challenge" & Integer'Image (Cur) & ": " & C.Title.all & "  (" & Level_Name (C.Level)
           & (if Best (Cur) >= 0 then ", best" & Integer'Image (Bests (Cur)) else "") & ")";
      end if;
      case St is
         when Approach =>
            case Line is
               when 2 =>
                  return "Runway " & C.Runway.all & ", " & Img (Rwy_Len) & " m: "
                    & (if Along < 0.0 then Img (Real'Rounding (-Along / 100.0) * 100.0) & " m to the threshold" else "over the runway")
                    & (if abs Cross > 5.0 then ", " & Img (abs Cross) & " m" & Side (Cross) & " of the centre line"
                       else ", on the centre line");
               when 3 =>
                  return (if Along > -200.0 then "Touch down about " & Img (Aim_Point (Rwy_Len)) & " m in"
                          elsif Slope_Dev > 0.4 then "High: above the 3 degree slope"
                          elsif Slope_Dev < -0.4 then "LOW: below the 3 degree slope"
                          else "On the 3 degree slope");
               when others => return "";
            end case;
         when Rolling =>
            return (if Line = 2 then "Down: keep it straight and brake (B)" else "");
         when Over =>
            case Line is
               when 2 => return To_String (Verdict) & "   " & Img (Real (Result)) & "/100";
               when 3 =>
                  return (if Pt.Total = 0 and then Result = 0 then "R R: again"
                          else "Soft" & Pt.Soft'Image & "/40 (" & Img (L.Sink_Fpm) & " fpm)   Centre" & Pt.Centre'Image
                            & "/20 (" & Img (abs L.Cross_M) & " m" & (if abs L.Cross_M >= 1.0 then Side (L.Cross_M) else "")
                            & ")   Point" & Pt.Point'Image & "/25 (" & Img (L.Along_M) & " m in, best "
                            & Img (Aim_Point (Rwy_Len)) & ")   Roll" & Pt.Roll'Image & "/15"
                            & (if L.Bounces > 0 then " (" & Img (Real (L.Bounces)) & " bounced)" else ""));
               when 4 =>
                  return (if Pt.Total = 0 and then Result = 0 then "" else "R R: again   Missions: another one");
               when others => return "";
            end case;
         when Off => return "";
      end case;
   end Status;

   function Take_Message return String is
      M : constant String := To_String (Msg);
   begin
      Msg := Null_Unbounded_String;
      return M;
   end Take_Message;
end Landing_Challenge;
