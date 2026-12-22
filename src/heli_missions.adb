-- ***************************************************************************
--                     Ada Flight Simulator - Helicopter missions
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
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with Best_Scores;
with Geo;
with Math3D;                  use Math3D;
with Terrain;

package body Heli_Missions is

   Water_Kg  : constant := 500.0;
   Person_Kg : constant := 85.0;

   Cur      : Natural := 0;
   At_Step  : Natural := 0;                 --  0: over
   Save_It  : Boolean := True;
   O_Lat, O_Lon : Real := 0.0;
   Clock, Par : Real := 0.0;
   Held     : Real := 0.0;                  --  s of the hold done
   Up       : Natural := 0;
   Fire_Left : Real := 1.0;
   Drops    : Natural := 0;
   Drop_T, Drop_Lat, Drop_Lon : Real := 0.0;
   Full     : Boolean := False;
   Ok_Now   : Boolean := False;
   Ahead, Right, Dist, Bearing, Height, Speed : Real := 0.0;
   Own_Lat, Own_Lon, Own_Hdg : Real := 0.0;
   Ground_Was : Boolean := True;
   Last_VS  : Real := 0.0;
   Hardest  : Real := 0.0;                  --  fpm
   Miss_Sum : Real := 0.0;                  --  0 .. 1 per place
   Miss_N   : Natural := 0;
   Result   : Integer := -1;
   Pt_Time, Pt_Soft, Pt_Place : Natural := 0;
   Msg, File, Verdict : Unbounded_String;

   function Img (X : Real) return String is
     (Ada.Strings.Fixed.Trim (Integer'Image (Integer (X)), Ada.Strings.Left));

   function Path return String is
     (if Length (File) > 0 then To_String (File) else Best_Scores.Config_Path ("heli.cfg"));
   procedure Set_Path (Path : String) is
   begin
      File := To_Unbounded_String (Path);
      Best_Scores.Forget;
   end Set_Path;
   function Best (K : Positive) return Integer is (Best_Scores.Get (Path, All_Missions (K).Id.all));

   function Active return Boolean is (Cur /= 0);
   function Current return Natural is (Cur);
   function Step_Now return Natural is (if Cur = 0 then 0 else At_Step);
   function Now return Step is (All_Missions (Cur).Steps (At_Step));
   function People_Up return Natural is (Up);
   function Fire return Long_Float is (Fire_Left);
   function Carrying return Boolean is (Full);
   function Final_Score return Integer is (if Cur = 0 then -1 else Result);
   function Good return Boolean is (Cur /= 0 and then At_Step /= 0 and then Ok_Now);
   function Progress return Long_Float is
     (if Cur = 0 or else At_Step = 0 then 0.0 else Clamp (Held / Real'Max (Now.Hold, 0.1), 0.0, 1.0));

   procedure Target_Offset (Ahead, Right, Dist : out Long_Float) is
   begin
      Ahead := Heli_Missions.Ahead;
      Right := Heli_Missions.Right;
      Dist := Heli_Missions.Dist;
   end Target_Offset;

   procedure Last_Drop (Age, Lat, Lon : out Long_Float) is
   begin
      Age := (if Drops = 0 then 1.0E6 else Clock - Drop_T);
      Lat := Drop_Lat;
      Lon := Drop_Lon;
   end Last_Drop;

   function Take_Message return String is
      S : constant String := To_String (Msg);
   begin
      Msg := Null_Unbounded_String;
      return S;
   end Take_Message;

   procedure Say (S : String) is
   begin
      Msg := To_Unbounded_String (S);
   end Say;

   function Pad3 (Deg_V : Real) return String is
      N : constant String := Integer'Image (1000 + Integer (Deg_V) mod 360);
   begin
      return N (N'Last - 2 .. N'Last);
   end Pad3;

   --  where the place of this step is, seen from the helicopter
   procedure Aim is
      B : Real;
   begin
      Dist := Geo.Distance (Own_Lat, Own_Lon, Now.Lat, Now.Lon);
      Bearing := Geo.Bearing (Own_Lat, Own_Lon, Now.Lat, Now.Lon);
      B := (Bearing - Own_Hdg) * Deg;
      Ahead := Dist * Cos (B);
      Right := Dist * Sin (B);
   end Aim;

   procedure Start (K : Positive; Lat, Lon : Long_Float; Keep : Boolean := True) is
      La : Real := Lat;
      Lo : Real := Lon;
      Leg : Real := 0.0;
   begin
      Stop;
      Cur := K;
      At_Step := 1;
      Save_It := Keep;
      O_Lat := Lat;
      O_Lon := Lon;
      Clock := 0.0;
      Held := 0.0;
      Up := 0;
      Fire_Left := 1.0;
      Drops := 0;
      Full := False;
      Ok_Now := False;
      Ground_Was := True;
      Hardest := 0.0;
      Miss_Sum := 0.0;
      Miss_N := 0;
      Result := -1;
      --  the time to beat: 90 kt from place to place, and a while at each
      Par := 45.0;
      for S of All_Missions (K).Steps.all loop
         Leg := Geo.Distance (La, Lo, S.Lat, S.Lon);
         Par := Par + Leg / 46.0 + 75.0 + S.Hold * Real (S.Count);
         if S.Kind = Drop then
            Par := Par + 2.0 * (2.0 * Leg / 35.0 + 80.0);        --  three rounds in all
         end if;
         La := S.Lat;
         Lo := S.Lon;
         if S.Deck > 0.0 then
            Aircraft.Add_Deck (S.Lat, S.Lon, S.Radius + 1.0, Terrain.Sample_Elevation (S.Lat, S.Lon) + S.Deck);
         end if;
      end loop;
      Own_Lat := Lat;
      Own_Lon := Lon;
      Aim;
      Say (All_Missions (K).Title.all & ": " & Now.Name.all & ", heading " & Pad3 (Bearing));
   end Start;

   procedure Stop is
   begin
      if Cur /= 0 then
         Aircraft.Clear_Decks;
         Aircraft.Payload_Kg := 0.0;
      end if;
      Cur := 0;
      At_Step := 0;
   end Stop;

   procedure Finish (Crashed : Boolean) is
      Miss : constant Real := (if Miss_N = 0 then 0.0 else Miss_Sum / Real (Miss_N));
   begin
      At_Step := 0;
      Ok_Now := False;
      if Crashed then
         Result := 0;
         Verdict := To_Unbounded_String ("Crashed");
         return;
      end if;
      Pt_Time := Natural (40.0 * Clamp (2.0 - Clock / Par, 0.0, 1.0));
      Pt_Soft := (if Drops > 0 then Integer'Max (0, 30 - 8 * Integer'Max (0, Drops - 3))
                  else Natural (30.0 * Clamp ((600.0 - Hardest) / 400.0, 0.0, 1.0)));
      Pt_Place := Natural (30.0 * Clamp (1.25 * (1.0 - Miss), 0.0, 1.0));
      Result := Pt_Time + Pt_Soft + Pt_Place;
      Verdict := To_Unbounded_String (if Result >= 85 then "Mission accomplished, very well flown"
                                      elsif Result >= 60 then "Mission accomplished" else "Done, but only just");
      if Save_It and then Result > Best (Cur) then
         Best_Scores.Put (Path, All_Missions (Cur).Id.all, Result);
      end if;
      Say (To_String (Verdict) & ":" & Result'Image & "/100");
   end Finish;

   procedure Next_Step is
   begin
      Held := 0.0;
      Up := 0;
      Ok_Now := False;
      if At_Step = All_Missions (Cur).Steps'Last then
         Finish (Crashed => False);
      else
         At_Step := At_Step + 1;
         Aim;
      end if;
   end Next_Step;

   procedure Placed (D : Real) is
   begin
      Miss_Sum := Miss_Sum + Clamp (D / Now.Radius, 0.0, 1.0);
      Miss_N := Miss_N + 1;
   end Placed;

   --  where the water lands: it keeps most of the speed on its way down
   procedure Impact (P : Aircraft.State; Lat, Lon : out Real) is
      Fall : constant Real := Sqrt (2.0 * Real'Max (P.AGL, 0.0) / 9.81);
   begin
      Lat := P.Lat;
      Lon := P.Lon;
      Geo.Offset (Lat, Lon, 0.8 * P.V_NED.Y * Fall, 0.8 * P.V_NED.X * Fall);
   end Impact;

   procedure Water_Offset (P : Aircraft.State; Ahead, Right : out Long_Float) is
      Fall : constant Real := 0.8 * Sqrt (2.0 * Real'Max (P.AGL, 0.0) / 9.81);
      H    : constant Real := P.Heading * Deg;
   begin
      Ahead := Fall * (P.V_NED.X * Cos (H) + P.V_NED.Y * Sin (H));
      Right := Fall * (P.V_NED.Y * Cos (H) - P.V_NED.X * Sin (H));
   end Water_Offset;

   procedure Act (P : Aircraft.State) is
   begin
      if Cur = 0 or else At_Step = 0 or else Now.Kind /= Drop or else not Full then
         return;
      elsif Dist > 500.0 then
         Say ("The fire is " & Img (Dist) & " m away: keep the water");
         return;
      end if;
      declare
         S     : constant Step := Now;
         H     : constant Real := Real'Max (P.AGL, 0.0);
         Err, Hit : Real;
      begin
         Impact (P, Drop_Lat, Drop_Lon);
         Drop_T := Clock;
         Drops := Drops + 1;
         Full := False;
         Aircraft.Payload_Kg := 0.0;
         Err := Geo.Distance (Drop_Lat, Drop_Lon, S.Lat, S.Lon);
         --  from high up most of it is spray
         Hit := 0.4 * Clamp (1.0 - (Err - 12.0) / 35.0, 0.0, 1.0) * Clamp (1.0 - (H - 45.0) / 80.0, 0.0, 1.0);
         Fire_Left := Real'Max (0.0, Fire_Left - Hit);
         Placed (Err);
         if Fire_Left < 0.05 then
            Fire_Left := 0.0;
            Next_Step;
            return;
         end if;
         Say ((if Hit > 0.3 then "On target" elsif Hit > 0.0 then "Partly on the fire" else "Missed")
              & " (" & Img (Err) & " m off): " & Img (100.0 * Fire_Left) & " % still burning. Fill the bucket again");
         At_Step := At_Step - 1;
         Held := 0.0;
         Aim;
      end;
   end Act;

   procedure Update (Dt : Long_Float; P : Aircraft.State; Collective : Long_Float) is
   begin
      if Cur = 0 then
         return;
      end if;
      if At_Step = 0 then
         Clock := Clock + (if Drops > 0 then Dt else 0.0);       --  the last water still falls
         return;
      end if;
      Clock := Clock + Dt;
      if P.Crashed then
         Finish (Crashed => True);
         return;
      end if;
      declare
         S : constant Step := Now;
      begin
         Own_Lat := P.Lat;
         Own_Lon := P.Lon;
         Own_Hdg := P.Heading;
         Aim;
         Height := P.AGL;
         Speed := P.GS_Kt;
         if P.On_Ground and then not Ground_Was and then S.Kind = Land and then Dist < 150.0 then
            Hardest := Real'Max (Hardest, -Last_VS);
         end if;
         Ground_Was := P.On_Ground;
         if not P.On_Ground then
            Last_VS := P.VS_Fpm;
         end if;
         case S.Kind is
            when Land =>
               Ok_Now := P.On_Ground and then Dist < S.Radius and then Speed < 1.5;
               if Ok_Now and then Collective < 0.3 then
                  if Held = 0.0 then
                     Placed (Dist);
                  end if;
                  Held := Held + Dt;
                  if Held >= S.Hold then
                     Aircraft.Payload_Kg := (if At_Step < All_Missions (Cur).Steps'Last then 2.0 * Person_Kg else 0.0);
                     Next_Step;
                     if At_Step /= 0 then
                        Say ("On board. Next: " & Now.What.all);
                     end if;
                  end if;
               end if;
            when Winch | Dip =>
               Ok_Now := not P.On_Ground and then Dist < S.Radius and then Height >= S.Low and then Height <= S.High
                 and then Speed < (if S.Kind = Winch then 5.0 else 8.0);
               if Ok_Now then
                  Held := Held + Dt;
                  Miss_Sum := Miss_Sum + (if S.Kind = Winch then Dt / (S.Hold * Real (S.Count)) * Dist / S.Radius else 0.0);
               else
                  Held := Real'Max (0.0, Held - 0.5 * Dt);          --  the winch waits, the bucket spills
               end if;
               if Held >= S.Hold then
                  Held := 0.0;
                  Up := Up + 1;
                  if S.Kind = Dip then
                     Full := True;
                     Aircraft.Payload_Kg := Water_Kg;
                  else
                     Aircraft.Payload_Kg := Aircraft.Payload_Kg + Person_Kg;
                  end if;
                  if Up = S.Count then
                     if S.Kind = Winch then
                        Miss_N := Miss_N + 1;
                     end if;
                     Next_Step;
                     Say ((if S.Kind = Dip then "The bucket is full: the helicopter is heavy now. "
                           else "All on board. ") & Now.What.all);
                  else
                     Say (Img (Real (Up)) & " of" & S.Count'Image & " on board, hold the hover");
                  end if;
               end if;
            when Drop =>
               Ok_Now := Dist < S.Radius and then Height >= S.Low and then Height <= S.High;
         end case;
      end;
   end Update;

   function Clock_Img (S : Real) return String is
      N : constant Natural := Natural (Real'Max (S, 0.0));
      Sec : constant String := Integer'Image (100 + N mod 60);
   begin
      return Img (Real (N / 60)) & ":" & Sec (Sec'Last - 1 .. Sec'Last);
   end Clock_Img;

   function Status (Line : Positive) return String is
   begin
      if Cur = 0 then
         return "";
      elsif At_Step = 0 then
         return (case Line is
                    when 1 => All_Missions (Cur).Title.all,
                    when 2 => To_String (Verdict) & "   " & Img (Real (Result)) & "/100",
                    when 3 => (if Result = 0 then "R R: again"
                               else "Time" & Pt_Time'Image & "/40 (" & Clock_Img (Clock) & ", par " & Clock_Img (Par) & ")   "
                               & (if Drops > 0 then "Drops" & Pt_Soft'Image & "/30 (" & Img (Real (Drops)) & ")"
                                  else "Soft" & Pt_Soft'Image & "/30 (" & Img (Hardest) & " fpm)")
                               & "   Place" & Pt_Place'Image & "/30"),
                    when 4 => (if Result = 0 then "" else "R R: again   Missions: another one"),
                    when others => "");
      end if;
      declare
         S : constant Step := Now;
      begin
         case Line is
            when 1 =>
               return All_Missions (Cur).Title.all & "   (step" & At_Step'Image & " of"
                 & All_Missions (Cur).Steps'Length'Image
                 & (if Best (Cur) >= 0 then ", best" & Best (Cur)'Image else "") & ")";
            when 2 =>
               return S.What.all & ": "
                 & (if Dist > 1_500.0 then "heading " & Pad3 (Bearing) & ", " & Img (Dist / 1000.0) & " km"
                    elsif Dist > S.Radius then "heading " & Pad3 (Bearing) & ", " & Img (Dist) & " m" else "you are there");
            when 3 =>
               case S.Kind is
                  when Land =>
                     return (if Ok_Now then (if Held > 0.0 then "Down: collective down, wait " & Img (S.Hold - Held) & " s"
                                             else "Down: lower the collective")
                             else "Within " & Img (S.Radius) & " m, height " & Img (Height) & " m, " & Img (Speed) & " kt");
                  when Winch | Dip =>
                     return "Height " & Img (Height) & " m (" & Img (S.Low) & " to " & Img (S.High) & "), " & Img (Speed) & " kt"
                       & (if S.Kind = Winch then ", " & Img (Real (Up)) & " of" & S.Count'Image & " on board" else "")
                       & (if Ok_Now then "   " & (if S.Kind = Winch then "winching " else "filling ") & Img (100.0 * Progress) & " %"
                          else "   under " & (if S.Kind = Winch then "5" else "8") & " kt, within " & Img (S.Radius) & " m");
                  when Drop =>
                     return "Height " & Img (Height) & " m (" & Img (S.Low) & " to " & Img (S.High) & "), the fire "
                       & Img (100.0 * Fire_Left) & " %" & (if Ok_Now then "   Enter: DROP" else "   Enter drops the water");
               end case;
            when 4 =>
               return "Time " & Clock_Img (Clock) & " (par " & Clock_Img (Par) & ")";
            when others =>
               return "";
         end case;
      end;
   end Status;

   function Map_Points return Natural is (if Cur = 0 then 0 else 1 + All_Missions (Cur).Steps'Length);
   procedure Map_Pos (K : Positive; Lat, Lon : out Long_Float) is
   begin
      Lat := (if K = 1 then O_Lat else All_Missions (Cur).Steps (K - 1).Lat);
      Lon := (if K = 1 then O_Lon else All_Missions (Cur).Steps (K - 1).Lon);
   end Map_Pos;
   function Map_Ident (K : Positive) return String is
     (if K = 1 then All_Missions (Cur).Airport.all else All_Missions (Cur).Steps (K - 1).Name.all);
   function Map_Target return Natural is (if Cur = 0 or else At_Step = 0 then 0 else At_Step + 1);
end Heli_Missions;
