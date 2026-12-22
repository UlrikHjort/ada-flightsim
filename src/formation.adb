-- ***************************************************************************
--                     Ada Flight Simulator - Formation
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
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with GL;
with Geo;
with Meshes;     use Meshes;
with Plane_Model;
with Render_Ctx;
with Scenery;
with Terrain;
with Voice;

package body Formation is
   use Math3D;

   subtype Real is Long_Float;

   ------------------------------------------------------------------
   --  The round of December 2026, from Ronneby (F 17) and back
   ------------------------------------------------------------------
   type Waypoint is record
      Lat, Lon : Real;
      Name     : Unbounded_String;
      Planned  : Real;                 --  timetable, seconds UTC (Swedish time - 1 h); < 0: none
   end record;
   function W (Lat, Lon : Real; Name : String; Hour : Natural := 0; Min : Natural := 0) return Waypoint is
     (Lat, Lon, To_Unbounded_String (Name),
      (if Hour = 0 then -1.0 else Real (Hour - 1) * 3600.0 + Real (Min) * 60.0));
   Route : constant array (Positive range <>) of Waypoint :=
     (W (56.2667, 15.2650, "Ronneby"),
      W (55.1037, 14.7065, "Rønne", 13, 30),
      W (55.4295, 13.8204, "Ystad"),
      W (55.3751, 13.1569, "Trelleborg"),
      W (55.4580, 12.1821, "Køge"),
      W (55.6761, 12.5683, "Copenhagen", 13, 50),
      W (55.8807, 12.5011, "Hørsholm"),
      W (56.0361, 12.6136, "Helsingør"),
      W (56.2428, 12.8622, "Ängelholm", 14, 4),
      W (56.0465, 12.6945, "Helsingborg"),
      W (55.8708, 12.8302, "Landskrona"),
      W (55.6050, 13.0038, "Malmö", 14, 14),
      W (55.4097, 12.9569, "Höllviken"),
      W (55.5363, 13.3762, "Malmö Airport"),
      W (55.9370, 13.5432, "Höör"),
      W (56.1590, 13.7668, "Hässleholm", 14, 30),
      W (56.0294, 14.1567, "Kristianstad"));
   Home       : constant := 18;                  --  target index for the way back to Ronneby (after the last)
   Malmo      : constant := 12;
   Landskrona : constant := 11;

   function WP (T : Positive) return Waypoint is (Route (if T > Route'Last then Route'First else T));
   function Next (K : Positive) return Positive is (if K = Route'Last then Route'First else K + 1);

   Alt_MSL  : constant Real := Alt_Ft * 0.3048;
   G0       : constant Real := 9.81;
   Max_Bank : constant Real := 30.0;
   Turn_R   : constant Real := Speed_MS ** 2 / (G0 * Tan (Max_Bank * Deg));
   Max_Rate : constant Real := G0 * Tan (Max_Bank * Deg) / Speed_MS / Deg;   --  deg/s

   procedure Local (Lat0, Lon0, Lat, Lon : Real; N, E : out Real) is
   begin
      N := (Lat - Lat0) * 110_540.0;
      E := (Lon - Lon0) * 111_320.0 * Cos (Lat0 * Deg);
   end Local;

   function Bearing (Lat0, Lon0, Lat, Lon : Real) return Real is
      N, E : Real;
   begin
      Local (Lat0, Lon0, Lat, Lon, N, E);
      return Arctan (E, N) / Deg;
   end Bearing;
   function Bearing (A, B : Waypoint) return Real is (Bearing (A.Lat, A.Lon, B.Lat, B.Lon));

   function Wrap180 (A : Real) return Real is
      X : Real := A;
   begin
      while X > 180.0 loop X := X - 360.0; end loop;
      while X < -180.0 loop X := X + 360.0; end loop;
      return X;
   end Wrap180;

   function Wrap360 (A : Real) return Real is
     (if A >= 360.0 then A - 360.0 elsif A < 0.0 then A + 360.0 else A);

   function Smooth (X : Real) return Real is
      T : constant Real := Clamp (X, 0.0, 1.0);
   begin
      return T * T * (3.0 - 2.0 * T);
   end Smooth;

   --  the lead (the player, or the computer when watching), as the formation sees it
   Lead_Lat, Lead_Lon, Lead_Alt : Real := 0.0;
   Lead_Hdg, Lead_Bank, Lead_Path : Real := 0.0;     --  deg, smoothed
   Leg     : Positive := 1;            --  watching: flying from Route (Leg) to Route (Next (Leg))
   Clock   : Real := 0.0;
   Join    : Real := 1.0;              --  0 lined up in trail (runway), 1 the tree
   Gear_Down : Boolean := False;

   --  flying: route progress and timetable
   Target   : Positive := 2;           --  next waypoint (Home: back to Ronneby)
   Finished : Boolean := False;
   Arrived  : array (Route'Range) of Real := (others => -1.0);
   Now_UTC  : Real := 0.0;
   P_Alt_Ft, P_Kt, P_Hdg : Real := 0.0;
   P_Ground : Boolean := True;
   P_GS     : Real := 0.0;
   Msg      : Unbounded_String;

   procedure Say (S : String) is
   begin
      Msg := To_Unbounded_String (S);
   end Say;

   function Take_Message return String is
      S : constant String := To_String (Msg);
   begin
      Msg := Null_Unbounded_String;
      return S;
   end Take_Message;

   function Two (N : Natural) return String is
      S : constant String := Natural'Image (N);
   begin
      return (if N < 10 then "0" & S (S'Last .. S'Last) else S (S'First + 1 .. S'Last));
   end Two;

   --  "13:30" Swedish time from seconds UTC
   function HHMM (UTC_S : Real) return String is
      L : constant Natural := Natural (Real'Floor (UTC_S + 3600.0)) mod 86_400;
   begin
      return Two (L / 3600) & ":" & Two ((L / 60) mod 60);
   end HHMM;

   function I (X : Real) return String is
      S : constant String := Integer'Image (Integer (X));
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end I;

   ------------------------------------------------------------------
   --  The flight controller: spoken calls (Voice) shown on screen as well
   ------------------------------------------------------------------
   Digit : constant array (0 .. 9) of access constant String :=
     (new String'("zero"), new String'("one"), new String'("two"), new String'("three"), new String'("four"),
      new String'("five"), new String'("six"), new String'("seven"), new String'("eight"), new String'("niner"));

   function Three (H : Real) return String is       --  "245" (shown)
      N : constant Natural := (Natural (Real'Rounding (Wrap360 (H) / 5.0)) * 5) mod 360;
      S : constant String := Natural'Image (N + 1000);
   begin
      return S (S'Last - 2 .. S'Last);
   end Three;

   function Spoken_Heading (H : Real) return String is    --  "two four five" (radio style)
      S : constant String (1 .. 3) := Three (H);
   begin
      return Digit (Character'Pos (S (1)) - 48).all & " " & Digit (Character'Pos (S (2)) - 48).all
        & " " & Digit (Character'Pos (S (3)) - 48).all;
   end Spoken_Heading;

   function Km (M : Real) return String is (I (Real'Max (1.0, M / 1000.0)));

   --  show Display on screen and speak Spoken
   procedure Call (Display, Spoken : String) is
   begin
      Msg := To_Unbounded_String (Display);
      Voice.Say (Spoken);
   end Call;

   --  controller memory (flying)
   Said_Cleared, Said_Formed, Said_Landing, Said_Gear : Boolean := False;
   Info_Band     : Integer := -1;        --  last 20 km band of the distance to the next point
   Since_Call    : Real := 0.0;          --  seconds since the last correction
   Off_Hdg_T, Off_Alt_T, Off_Spd_T : Real := 0.0;

   ------------------------------------------------------------------
   --  Slots: (forward, right, down) from the lead in metres.  Seen from
   --  below the tree points the way it flies: the star in front, rows of
   --  2, 3 and 4 behind, stepped down, and the trunk last.  On the runway
   --  they stand in trail behind the lead instead.
   ------------------------------------------------------------------
   Row_X : constant Real := 30.0;
   Col_Y : constant Real := 25.0;
   Step  : constant Real := 2.0;
   Tree : constant array (Slot_Id) of Vec3 :=
     (1  => (0.0, 0.0, 0.0),
      2  => (-Row_X, -0.5 * Col_Y, Step),       3 => (-Row_X, 0.5 * Col_Y, Step),
      4  => (-2.0 * Row_X, -Col_Y, 2.0 * Step), 5 => (-2.0 * Row_X, 0.0, 2.0 * Step),
      6  => (-2.0 * Row_X, Col_Y, 2.0 * Step),
      7  => (-3.0 * Row_X, -1.5 * Col_Y, 3.0 * Step), 8 => (-3.0 * Row_X, -0.5 * Col_Y, 3.0 * Step),
      9  => (-3.0 * Row_X, 0.5 * Col_Y, 3.0 * Step),  10 => (-3.0 * Row_X, 1.5 * Col_Y, 3.0 * Step),
      11 => (-4.2 * Row_X, 0.0, 4.0 * Step));
   function Trail (S : Slot_Id) return Vec3 is
     ((-40.0 * Real (S - 1), (if S = 1 then 0.0 elsif S mod 2 = 0 then -7.0 else 7.0), 0.0));

   --  what is drawn this frame
   Pos : array (Slot_Id) of Vec3 := (others => Zero3);
   Rot : array (Slot_Id) of Mat3 := (others => Identity3);
   NED_P : constant Mat3 := ((0.0, 1.0, 0.0), (1.0, 0.0, 0.0), (0.0, 0.0, -1.0));

   procedure Compute_Poses is
      J  : constant Real := Smooth (Join);
      Rm : constant Mat3 := To_Mat3 (From_Euler (Lead_Bank * J * Deg, Lead_Path * Deg, Lead_Hdg * Deg));
   begin
      for S in Slot_Id loop
         declare
            K : constant Real := Real (S);
            O : Vec3 := Trail (S) + (Tree (S) - Trail (S)) * J;
            Lat, Lon, Alt, H : Real;
            Known : Boolean;
            Roll : Real := Lead_Bank * J;
         begin
            if S > 1 then
               --  the small movements of a real pilot, once in the air
               O := O + Vec3'(0.9 * Sin (Clock * 0.37 + K * 1.3), 0.6 * Sin (Clock * 0.51 + K * 2.1),
                              0.5 * Sin (Clock * 0.43 + K * 0.7)) * J;
               Roll := Roll + 1.5 * J * Sin (Clock * 0.6 + K);
            end if;
            declare
               V : constant Vec3 := Rm * O;     --  NED metres
            begin
               Lat := Lead_Lat + V.X / 110_540.0;
               Lon := Lead_Lon + V.Y / (111_320.0 * Cos (Lead_Lat * Deg));
               Alt := Lead_Alt - V.Z;
            end;
            if S > 1 then
               Terrain.Height_At (Lat, Lon, H, Known);
               if Known and then Alt < H + 1.5 then
                  Alt := H + 1.5;      --  standing on the gear
               end if;
            end if;
            Pos (S) := Geo.To_ECEF ((Lat, Lon, Alt));
            Rot (S) := Transpose (Geo.ECEF_To_ENU (Lat, Lon)) * NED_P
              * To_Mat3 (From_Euler (Roll * Deg, Lead_Path * Deg, Lead_Hdg * Deg));
         end;
      end loop;
   end Compute_Poses;

   function Centre return Vec3 is
      C : Vec3 := Zero3;
   begin
      for S in Slot_Id loop
         C := C + Pos (S);
      end loop;
      return C * (1.0 / Real (Slots));
   end Centre;

   function Heading return Long_Float is (Lead_Hdg);

   procedure Lead_Pose (Lat, Lon, Alt, Hdg : out Long_Float) is
   begin
      Lat := Lead_Lat;
      Lon := Lead_Lon;
      Alt := Lead_Alt;
      Hdg := Lead_Hdg;
   end Lead_Pose;

   ------------------------------------------------------------------
   --  Start
   ------------------------------------------------------------------
   Start_UTC : Real := 0.0;
   function Start_Clock_UTC return Long_Float is (Start_UTC);

   procedure Start (Watch : Boolean) is
   begin
      Active := True;
      Watching := Watch;
      Clock := 0.0;
      Finished := False;
      Arrived := (others => -1.0);
      Target := 2;
      Said_Cleared := False;
      Said_Formed := False;
      Said_Landing := False;
      Said_Gear := False;
      Info_Band := -1;
      Since_Call := 0.0;
      Off_Hdg_T := 0.0;
      Off_Alt_T := 0.0;
      Off_Spd_T := 0.0;
      Lead_Bank := 0.0;
      Lead_Path := 0.0;
      if Watch then
         --  9 km before Malmö, coming down the coast from Landskrona
         declare
            Before : constant Real := 9_000.0;
         begin
            Leg := Landskrona;
            Lead_Hdg := Bearing (Route (Landskrona), Route (Malmo));
            Lead_Lat := Route (Malmo).Lat;
            Lead_Lon := Route (Malmo).Lon;
            Geo.Offset (Lead_Lat, Lead_Lon, -Before * Sin (Lead_Hdg * Deg), -Before * Cos (Lead_Hdg * Deg));
            Lead_Alt := Alt_MSL;
            Join := 1.0;
            Start_UTC := Route (Malmo).Planned - Before / Speed_MS;
         end;
      else
         --  on the runway at Ronneby, 13:10: take-off 20 minutes before Rønne
         Join := 0.0;
         Start_UTC := 12.0 * 3600.0 + 10.0 * 60.0;
      end if;
      Compute_Poses;
   end Start;

   procedure Stop is
   begin
      Active := False;
   end Stop;

   ------------------------------------------------------------------
   --  Watching: the computer flies the lead along the route
   ------------------------------------------------------------------
   procedure Lead_Step (Dt : Real) is
      A : constant Waypoint := Route (Leg);
      B : constant Waypoint := Route (Next (Leg));
      C : constant Waypoint := Route (Next (Next (Leg)));
      Course  : constant Real := Bearing (A, B);
      Course2 : constant Real := Bearing (B, C);
      N, E, Leg_N, Leg_E : Real;
   begin
      Local (A.Lat, A.Lon, Lead_Lat, Lead_Lon, N, E);
      Local (A.Lat, A.Lon, B.Lat, B.Lon, Leg_N, Leg_E);
      declare
         Cr      : constant Real := Course * Deg;
         Along   : constant Real := N * Cos (Cr) + E * Sin (Cr);
         Cross   : constant Real := -N * Sin (Cr) + E * Cos (Cr);
         Remain  : constant Real := Sqrt (Leg_N ** 2 + Leg_E ** 2) - Along;
         Turn    : constant Real := abs Wrap180 (Course2 - Course);
         Lead_In : constant Real := Real'Min (Turn_R * Tan (Turn / 2.0 * Deg), 6_000.0);
         Want    : constant Real := Course - Clamp (Arctan (Cross / 1_200.0) / Deg, -45.0, 45.0);
         Rate_Cmd : constant Real := Clamp (Wrap180 (Want - Lead_Hdg) * 0.3, -Max_Rate, Max_Rate);
         Bank_Cmd : constant Real := Arctan (Rate_Cmd * Deg * Speed_MS / G0) / Deg;
      begin
         if Remain < Lead_In then
            Leg := Next (Leg);
         end if;
         Lead_Bank := Lead_Bank + Clamp (Bank_Cmd - Lead_Bank, -8.0 * Dt, 8.0 * Dt);
         Lead_Hdg := Wrap360 (Lead_Hdg + G0 * Tan (Lead_Bank * Deg) / Speed_MS / Deg * Dt);
         Geo.Offset (Lead_Lat, Lead_Lon, Speed_MS * Dt * Sin (Lead_Hdg * Deg), Speed_MS * Dt * Cos (Lead_Hdg * Deg));
         Lead_Alt := Lead_Alt + Clamp (Alt_MSL - Lead_Alt, -5.0 * Dt, 5.0 * Dt);
      end;
   end Lead_Step;

   ------------------------------------------------------------------
   --  Flying: the player leads; the route is checked off as it is flown
   ------------------------------------------------------------------
   --  along the leg from the last point to the next: its course, corrected
   --  towards the line when off it (up to 45 degrees, 2 km of drift = 45)
   function Steer_Heading return Long_Float is
      A : constant Waypoint := WP (Target - 1);
      B : constant Waypoint := WP (Target);
      Course : constant Real := Bearing (A, B);
      N, E : Real;
   begin
      Local (A.Lat, A.Lon, Lead_Lat, Lead_Lon, N, E);
      declare
         Cr    : constant Real := Course * Deg;
         Cross : constant Real := -N * Sin (Cr) + E * Cos (Cr);
      begin
         return Wrap360 (Course - Clamp (Arctan (Cross / 2_000.0) / Deg, -45.0, 45.0));
      end;
   end Steer_Heading;

   function Route_Active return Boolean is
     (Active and then not Watching and then not Finished
      and then (Target /= Home or else Geo.Distance (Lead_Lat, Lead_Lon, WP (Home).Lat, WP (Home).Lon) > 15_000.0));

   procedure Check_Route (P : Aircraft.State) is
      B : constant Waypoint := WP (Target);
      A : constant Waypoint := WP (Target - 1);
      D : constant Real := Geo.Distance (P.Lat, P.Lon, B.Lat, B.Lon);
   begin
      if Finished then
         return;
      end if;
      if Target = Home then
         if P.On_Ground and then P.GS_Kt < 30.0 and then D < 4_000.0 then
            Finished := True;
            declare
               On_Time, Timed : Natural := 0;
            begin
               for K in Route'Range loop
                  if Route (K).Planned >= 0.0 then
                     Timed := Timed + 1;
                     if Arrived (K) >= 0.0 and then abs (Arrived (K) - Route (K).Planned) <= 120.0 then
                        On_Time := On_Time + 1;
                     end if;
                  end if;
               end loop;
               Say ("Julgransflygning complete: back at Ronneby " & HHMM (Now_UTC) & ", on time (2 min) at"
                    & On_Time'Image & " of" & Timed'Image & " timetable points");
               Voice.Say ("Julgran, welcome home. Taxi to the apron. Thank you for the flight.");
            end;
         end if;
         return;
      end if;
      --  over the point, or past it (abeam, the leg behind)
      declare
         N, E, Ln, Le : Real;
      begin
         Local (A.Lat, A.Lon, P.Lat, P.Lon, N, E);
         Local (A.Lat, A.Lon, B.Lat, B.Lon, Ln, Le);
         if D < 2_500.0
           or else (D < 8_000.0 and then N * Ln + E * Le > Ln * Ln + Le * Le)
         then
            Arrived (Target) := Now_UTC;
            Target := Target + 1;
            Since_Call := 0.0;             --  the call below gives the new heading
            Info_Band := -1;
            declare
               Nx    : constant Waypoint := WP (Target);
               Steer : constant Real := Bearing (B.Lat, B.Lon, Nx.Lat, Nx.Lon);
               Dist  : constant Real := Geo.Distance (P.Lat, P.Lon, Nx.Lat, Nx.Lon);
               Late  : constant Integer := Integer ((Now_UTC - B.Planned) / 60.0);
               Timing_Shown : constant String :=
                 (if B.Planned < 0.0 then ""
                  else " at " & HHMM (Now_UTC) & " (timetable " & HHMM (B.Planned)
                    & (if Late = 0 then ", on time)" elsif Late > 0 then "," & Late'Image & " min late)"
                       else "," & Integer'Image (-Late) & " min early)"));
               Timing_Said : constant String :=
                 (if B.Planned < 0.0 then ""
                  elsif Late = 0 then ", on time"
                  elsif abs Late = 1 then ", one minute " & (if Late > 0 then "late" else "early")
                  else "," & Integer'Image (abs Late) & " minutes " & (if Late > 0 then "late" else "early"));
               Next_Name : constant String := (if Target = Home then "Ronneby" else To_String (Nx.Name));
            begin
               Call ("Over " & To_String (B.Name) & Timing_Shown & ". Next " & Next_Name & ", heading "
                     & Three (Steer) & ", " & Km (Dist) & " km",
                     "Julgran, overhead " & To_String (B.Name) & Timing_Said & ". "
                     & (if Target = Home then "Return to Ronneby" else "Next " & Next_Name)
                     & ", heading " & Spoken_Heading (Steer) & ", " & Km (Dist) & " kilometres.");
            end;

         end if;
      end;
   end Check_Route;

   --  Ronneby runway 01/19 (8.7 / 188.7 degrees): the end that suits a heading
   function Runway_For (Hdg : Real) return String is
     (if abs Wrap180 (Hdg - 8.7) < 90.0 then "01" else "19");
   function Spoken_Runway (R : String) return String is
     (if R = "01" then "zero one" else "one niner");

   --  the controller, every frame while flying: clearances, distances and corrections
   procedure Controller (P : Aircraft.State; Dt : Real) is
      B      : constant Waypoint := WP (Target);
      Dist   : constant Real := Geo.Distance (P.Lat, P.Lon, B.Lat, B.Lon);
      Steer  : constant Real := Steer_Heading;
      Name   : constant String := (if Target = Home then "Ronneby" else To_String (B.Name));
      Alt_P  : constant Real := P.Alt / 0.3048;
      Turn   : constant Real := Wrap180 (Steer - P.Heading);
      Side   : constant String := (if Turn < 0.0 then "left" else "right");
   begin
      if Finished then
         return;
      end if;
      Since_Call := Since_Call + Dt;

      if P.On_Ground then
         if not Said_Cleared and then Clock > 4.0 and then Target = 2 then
            Said_Cleared := True;
            declare
               R : constant String := Runway_For (P.Heading);
            begin
               Call ("Ronneby tower: runway " & R & ", cleared for take-off. After departure turn " & Side
                     & " heading " & Three (Steer) & ", climb 1500 ft",
                     "Julgran, Ronneby tower, runway " & Spoken_Runway (R) & ", cleared for take-off. "
                     & "After departure, turn " & Side & " heading " & Spoken_Heading (Steer)
                     & ", climb one thousand five hundred feet.");
            end;
         end if;
         return;
      end if;

      if not Said_Formed and then Join >= 1.0 then
         Said_Formed := True;
         Since_Call := 0.0;
         Info_Band := Integer (Real'Floor (Dist / 20_000.0));
         Call ("The tree is formed. " & Name & " " & Km (Dist) & " km, heading " & Three (Steer),
               "Julgran, the tree is formed. " & Name & ", " & Km (Dist) & " kilometres, heading "
               & Spoken_Heading (Steer) & ".");
         return;
      end if;

      --  home: landing clearance, then only the gear
      if Target = Home and then Dist < 25_000.0 then
         if not Said_Landing then
            Said_Landing := True;
            declare
               R : constant String := Runway_For (Bearing (P.Lat, P.Lon, B.Lat, B.Lon));
            begin
               Call ("Ronneby tower: runway " & R & ", cleared to land. The formation lands behind you",
                     "Julgran, Ronneby tower, runway " & Spoken_Runway (R)
                     & ", cleared to land. The formation lands behind you.");
            end;
         elsif not Said_Gear and then Dist < 8_000.0 and then P.AGL < 600.0 and then P.Gear_Pos < 0.5 then
            Said_Gear := True;
            Call ("Check gear down", "Julgran, check gear down.");
         end if;
         return;
      end if;

      --  every 20 km: where to and how far
      declare
         Band : constant Integer := Integer (Real'Floor (Dist / 20_000.0));
      begin
         if Info_Band < 0 then
            Info_Band := Band;
         elsif Band < Info_Band then
            Info_Band := Band;
            if Dist > 5_000.0 and then Since_Call > 8.0 then
               Call (Name & " " & Km (Dist) & " km, heading " & Three (Steer),
                     Name & ", " & Km (Dist) & " kilometres, heading " & Spoken_Heading (Steer) & ".");
               return;
            end if;
         end if;
      end;

      --  corrections, when off for a while (heading first, then height, then speed)
      --  no nagging while already turning the right way (pilot or autopilot)
      Off_Hdg_T := (if abs Turn > 15.0 and then Dist > 3_000.0
                      and then not (Turn > 0.0 and then P.Roll > 8.0)
                      and then not (Turn < 0.0 and then P.Roll < -8.0)
                    then Off_Hdg_T + Dt else 0.0);
      Off_Alt_T := (if abs (Alt_P - Alt_Ft) > 300.0 and then Join > 0.5 then Off_Alt_T + Dt else 0.0);
      Off_Spd_T := (if abs (P.IAS_Kt - 300.0) > 40.0 and then Join >= 1.0 then Off_Spd_T + Dt else 0.0);
      if Off_Hdg_T > 6.0 and then Since_Call > 25.0 then
         Since_Call := 0.0;
         Off_Hdg_T := 0.0;
         Call ("Turn " & Side & " heading " & Three (Steer),
               "Julgran, turn " & Side & " heading " & Spoken_Heading (Steer) & ".");
      elsif Off_Alt_T > 8.0 and then Since_Call > 20.0 then
         Since_Call := 0.0;
         Off_Alt_T := 0.0;
         Call ((if Alt_P < Alt_Ft then "Climb" else "Descend") & " to 1500 ft",
               "Julgran, " & (if Alt_P < Alt_Ft then "climb" else "descend")
               & " to one thousand five hundred feet.");
      elsif Off_Spd_T > 10.0 and then Since_Call > 20.0 then
         Since_Call := 0.0;
         Off_Spd_T := 0.0;
         Call ((if P.IAS_Kt < 300.0 then "Increase" else "Reduce") & " speed to 300 kt",
               "Julgran, " & (if P.IAS_Kt < 300.0 then "increase" else "reduce")
               & " speed three hundred knots.");
      end if;
   end Controller;

   procedure Update (Dt : Long_Float; Player : Aircraft.State; Player_Flying : Boolean; UTC_S : Long_Float) is
   begin
      if not Active then
         return;
      end if;
      Now_UTC := UTC_S;
      if not Watching and then (Dt <= 0.0 or else Clock = 0.0) then
         --  stand where the player stands from the very first frame (also while paused or loading)
         Lead_Lat := Player.Lat;
         Lead_Lon := Player.Lon;
         Lead_Alt := Player.Alt;
         if Clock = 0.0 then
            Lead_Hdg := Player.Heading;
         end if;
         Compute_Poses;
      end if;
      if Dt <= 0.0 then
         return;
      end if;
      Clock := Clock + Dt;
      if Watching then
         Lead_Step (Dt);
         Join := 1.0;
      else
         declare
            K : constant Real := 1.0 - Exp (-Dt / 0.8);
            Vh : constant Real := Sqrt (Player.V_NED.X ** 2 + Player.V_NED.Y ** 2);
            Path : constant Real := (if Player.On_Ground or else Vh < 20.0 then 0.0
                                     else Arctan (-Player.V_NED.Z, Vh) / Deg);
         begin
            Lead_Lat := Player.Lat;
            Lead_Lon := Player.Lon;
            Lead_Alt := Player.Alt;
            Lead_Hdg := Wrap360 (Lead_Hdg + Wrap180 (Player.Heading - Lead_Hdg) * K);
            Lead_Bank := Lead_Bank + (Clamp (Player.Roll, -60.0, 60.0) - Lead_Bank) * K;
            Lead_Path := Lead_Path + (Clamp (Path, -20.0, 30.0) - Lead_Path) * K;
            P_Alt_Ft := Player.Alt / 0.3048;
            P_Kt := Player.IAS_Kt;
            P_Hdg := Player.Heading;
            P_Ground := Player.On_Ground;
            P_GS := Player.GS_Kt;
            --  wingmen: in trail on the ground, into the tree after take-off, back to trail to land
            if Player.On_Ground or else not Player_Flying then
               Join := Real'Max (0.0, Join - Dt / 5.0);
            elsif Target = Home and then Player.Gear_Pos > 0.5 and then Player.AGL < 500.0 then
               Join := Real'Max (0.0, Join - Dt / 15.0);
            elsif Player.AGL > 80.0 then
               Join := Real'Min (1.0, Join + Dt / 30.0);
            end if;
            Gear_Down := Join < 0.3 and then Player.Gear_Pos > 0.5;
            if Player_Flying then
               Check_Route (Player);
               Controller (Player, Dt);
            end if;
         end;
      end if;
      Compute_Poses;
   end Update;

   ------------------------------------------------------------------
   --  Drawing
   ------------------------------------------------------------------
   Lamp_M, Star_M, Marker_M, Beacon_M, Faint_M : Mesh;
   Built : Boolean := False;

   procedure Build is
      B : Builder;
   begin
      --  lights on, seen from the ground: a bright lamp under each aircraft, a warm star on the lead
      Vertex (B, (1.5, 0.0, 1.0), (0.9, 3.0, 0.0), (1.0, 0.97, 0.88));
      Vertex (B, (-2.0, 0.0, 0.8), (0.6, 3.0, 0.0), (1.0, 0.97, 0.88));
      Upload (B, Lamp_M);
      Clear (B);
      Vertex (B, (1.5, 0.0, 1.0), (1.5, 3.0, 0.0), (1.0, 0.80, 0.30));
      Vertex (B, (-2.0, 0.0, 0.8), (1.0, 3.0, 0.0), (1.0, 0.85, 0.40));
      Upload (B, Star_M);
      --  route markers: bright in daylight too (kind 2)
      Clear (B);
      Vertex (B, Zero3, (2.5, 2.0, 0.0), (1.0, 0.85, 0.15));
      Upload (B, Marker_M);
      Clear (B);
      Vertex (B, Zero3, (5.0, 2.0, 1.0), (1.0, 0.45, 0.08));
      Upload (B, Beacon_M);
      Clear (B);
      Vertex (B, Zero3, (1.6, 2.0, 0.0), (0.7, 0.6, 0.25));
      Upload (B, Faint_M);
      Built := True;
   end Build;

   function Shown (S : Slot_Id) return Boolean is (Watching or else S /= 1);

   function Near_Camera return Boolean is
     (Length (Pos (1) - Render_Ctx.Frame.Cam_ECEF) < 80_000.0);

   procedure Draw is
   begin
      if not Active or else not Near_Camera then
         return;
      end if;
      for S in Slot_Id loop
         if Shown (S) then
            Plane_Model.Draw_Static (Plane_Model.Delta_Fighter, Pos (S), Rot (S), Gear_Down);
         end if;
      end loop;
   end Draw;

   procedure Marker (M : Mesh; Lat, Lon, Alt : Real) is
   begin
      Scenery.Set_Light_Model (Render_Ctx.Model (Geo.To_ECEF ((Lat, Lon, Alt)), Identity3), 0.0);
      Draw (M, GL.GL_POINTS);
   end Marker;

   --  yellow lights every km along the leg ahead, a tall orange beacon at the
   --  next point, fainter lights along the leg after it
   procedure Draw_Markers is
      B  : constant Waypoint := WP (Target);
      A  : constant Waypoint := WP (Target - 1);
      Ln, Le, N, E : Real;
   begin
      Local (A.Lat, A.Lon, B.Lat, B.Lon, Ln, Le);
      Local (A.Lat, A.Lon, Lead_Lat, Lead_Lon, N, E);
      declare
         Len  : constant Real := Sqrt (Ln * Ln + Le * Le);
         Un   : constant Real := Ln / Len;
         Ue   : constant Real := Le / Len;
         S0   : constant Real := Clamp (N * Un + E * Ue, 0.0, Len);
         S    : Real := Real'Ceiling ((S0 + 400.0) / 1000.0) * 1000.0;
         Home_Leg : constant Boolean := Target = Home;
      begin
         while S < Len - 300.0 and then S < S0 + 25_000.0 loop
            if not (Home_Leg and then Len - S < 12_000.0) then
               Marker (Marker_M, A.Lat + S * Un / 110_540.0,
                       A.Lon + S * Ue / (111_320.0 * Cos (A.Lat * Deg)), Alt_MSL);
            end if;
            S := S + 1000.0;
         end loop;
      end;
      for K in 0 .. 8 loop
         Marker (Beacon_M, B.Lat, B.Lon, Alt_MSL - 150.0 + 50.0 * Real (K));
      end loop;
      if Target < Home then
         declare
            C  : constant Waypoint := WP (Target + 1);
            Cn, Ce : Real;
         begin
            Local (B.Lat, B.Lon, C.Lat, C.Lon, Cn, Ce);
            declare
               Len : constant Real := Sqrt (Cn * Cn + Ce * Ce);
               S   : Real := 2000.0;
            begin
               while S < Real'Min (Len, 14_000.0) loop
                  Marker (Faint_M, B.Lat + S * Cn / Len / 110_540.0,
                          B.Lon + S * Ce / Len / (111_320.0 * Cos (B.Lat * Deg)), Alt_MSL);
                  S := S + 2000.0;
               end loop;
            end;
         end;
      end if;
   end Draw_Markers;

   procedure Draw_Lights is
   begin
      if not Active then
         return;
      end if;
      if not Built then
         Build;
      end if;
      Scenery.Begin_Lights (Render_Ctx.Model (Pos (1), Rot (1)));
      if Near_Camera then
         for S in Slot_Id loop
            Scenery.Set_Light_Model (Render_Ctx.Model (Pos (S), Rot (S)), 0.13 * Real (S));
            if Shown (S) then
               Plane_Model.Draw_Static_Lights (Plane_Model.Delta_Fighter);
            end if;
            Draw ((if S = 1 then Star_M else Lamp_M), GL.GL_POINTS);
         end loop;
      end if;
      if not Watching and then not Finished then
         Draw_Markers;
      end if;
      Scenery.End_Lights;
   end Draw_Lights;

   ------------------------------------------------------------------
   --  HUD text
   ------------------------------------------------------------------
   --  distance along the route from the player to point K (K at or after Target)
   function Route_Dist (K : Positive) return Real is
      D : Real := Geo.Distance (Lead_Lat, Lead_Lon, WP (Target).Lat, WP (Target).Lon);
   begin
      for J in Target .. K - 1 loop
         D := D + Geo.Distance (WP (J).Lat, WP (J).Lon, WP (J + 1).Lat, WP (J + 1).Lon);
      end loop;
      return D;
   end Route_Dist;

   function Good return Boolean is
     (Active and then not Watching and then not P_Ground and then not Finished
      and then abs (P_Alt_Ft - Alt_Ft) < 200.0 and then abs (P_Kt - 300.0) < 25.0
      and then abs Wrap180 (Steer_Heading - P_Hdg) < 15.0);

   function Status (Line : Positive) return String is
      B : constant Waypoint := WP (Target);
   begin
      if not Active then
         return "";
      end if;
      if Watching then
         case Line is
            when 1 => return "Julgransflygning: 11 fighters in a Christmas tree, lights on";
            when 2 =>
               return "Lead heading for " & To_String (Route (Next (Leg)).Name)
                 & "  (PgUp/PgDn look up and down, C: view the formation)";
            when others => return "";
         end case;
      end if;
      case Line is
         when 1 =>
            return "Julgransflygning: you lead 10 Gripens, "
              & (if Join <= 0.0 then (if Finished then "all down at Ronneby" else "lined up behind you")
                 elsif Join < 1.0 and then Target = Home then "landing behind you"
                 elsif Join < 1.0 then "joining the tree"
                 else "the tree is formed");
         when 2 =>
            if Finished then
               return "Round complete. R flies it again, Missions > End mission stops";
            end if;
            return (if Target = Home then "Home: Ronneby " else "Next: " & To_String (B.Name) & " ")
              & I (Geo.Distance (Lead_Lat, Lead_Lon, B.Lat, B.Lon) / 1000.0) & " km, steer "
              & Three (Steer_Heading) & " deg   (yellow lights, orange beacon; D: autopilot follows)";
         when 3 =>
            if Finished then
               return "";
            elsif P_Ground and then Target = 2 then
               return "Take off along the runway; the formation follows you up";
            elsif Target = Home and then Geo.Distance (Lead_Lat, Lead_Lon, B.Lat, B.Lon) < 15_000.0 then
               return "Land at Ronneby (runway 01/19); the formation follows you down";
            end if;
            return "Hold " & I (Alt_Ft) & " ft and 300 kt     now " & I (P_Alt_Ft) & " ft, " & I (P_Kt) & " kt";
         when 4 =>
            if Finished then
               return "";
            end if;
            for K in Target .. Route'Last loop
               if Route (K).Planned >= 0.0 then
                  return "Timetable: " & To_String (Route (K).Name) & " " & HHMM (Route (K).Planned)
                    & (if P_Ground then ""
                       else ", you get there about " & HHMM (Now_UTC + Route_Dist (K) / Real'Max (P_GS * 0.514_444, 60.0)));
               end if;
            end loop;
            return "Timetable: done, home to Ronneby";
         when others => return "";
      end case;
   end Status;
   --  the round, back to Ronneby at the end
   function Map_Points return Natural is (if Active then Route'Length + 1 else 0);
   procedure Map_Pos (K : Positive; Lat, Lon : out Long_Float) is
   begin
      Lat := WP (K).Lat;
      Lon := WP (K).Lon;
   end Map_Pos;
   function Map_Ident (K : Positive) return String is (To_String (WP (K).Name));
   function Map_Target return Natural is (if Active and then not Watching then Target else 0);

end Formation;
