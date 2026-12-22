-- ***************************************************************************
--                     Ada Flight Simulator - Flights with ATC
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
with Ada.Numerics.Float_Random;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Airports;
with Failures;  use type Failures.Kind;
with Autopilot;
with Geo;
with Ground_Control;
with Math3D;     use Math3D;
with Nav;
with Voice;
with Weather;

package body Atc_Flight is

   subtype Real is Long_Float;

   ------------------------------------------------------------------
   --  Small helpers: numbers on screen and on the radio
   ------------------------------------------------------------------
   function I (X : Real) return String is
      S : constant String := Integer'Image (Integer (X));
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end I;

   function Wrap180 (A : Real) return Real is
      X : Real := A;
   begin
      while X > 180.0 loop X := X - 360.0; end loop;
      while X < -180.0 loop X := X + 360.0; end loop;
      return X;
   end Wrap180;

   function Wrap360 (A : Real) return Real is
      X : Real := A;
   begin
      while X >= 360.0 loop X := X - 360.0; end loop;
      while X < 0.0 loop X := X + 360.0; end loop;
      return X;
   end Wrap360;

   Digit : constant array (0 .. 9) of access constant String :=
     (new String'("zero"), new String'("one"), new String'("two"), new String'("three"), new String'("four"),
      new String'("five"), new String'("six"), new String'("seven"), new String'("eight"), new String'("niner"));

   --  digits one by one, runway letters as words: "22R" -> "two two right"
   function Spell (S : String) return String is
      R : Unbounded_String;
      procedure Add (W : String) is
      begin
         if Length (R) > 0 then
            Append (R, " ");
         end if;
         Append (R, W);
      end Add;
   begin
      for C of S loop
         case C is
            when '0' .. '9' => Add (Digit (Character'Pos (C) - 48).all);
            when 'L' => Add ("left");
            when 'R' => Add ("right");
            when 'C' => Add ("centre");
            when others => null;
         end case;
      end loop;
      return To_String (R);
   end Spell;

   --  "12/30" -> "one two, three zero"
   function Spell_Runways (S : String) return String is
   begin
      for K in S'Range loop
         if S (K) = '/' then
            return Spell (S (S'First .. K - 1)) & ", " & Spell (S (K + 1 .. S'Last));
         end if;
      end loop;
      return Spell (S);
   end Spell_Runways;

   function Three (H : Real) return String is       --  "245", to 5 degrees
      N : constant Natural := (Natural (Real'Rounding (Wrap360 (H) / 5.0)) * 5) mod 360;
      S : constant String := Natural'Image (N + 1000);
   begin
      return S (S'Last - 2 .. S'Last);
   end Three;

   function Spoken_Heading (H : Real) return String is (Spell (Three (H)));

   function Km (M : Real) return String is (I (Real'Max (1.0, M / 1000.0)));

   Transition_Ft : constant := 6000.0;      --  at and above: flight levels

   function Round100 (Ft : Real) return Real is (Real'Rounding (Ft / 100.0) * 100.0);

   function Alt_Shown (Ft : Real) return String is
   begin
      if Ft >= Transition_Ft then
         declare
            S : constant String := Integer'Image (Integer (Ft / 100.0) + 1000);
         begin
            return "FL" & S (S'Last - 2 .. S'Last);
         end;
      end if;
      return I (Round100 (Ft)) & " ft";
   end Alt_Shown;

   Small : constant array (1 .. 19) of access constant String :=
     (new String'("one"), new String'("two"), new String'("three"), new String'("four"), new String'("five"),
      new String'("six"), new String'("seven"), new String'("eight"), new String'("nine"), new String'("ten"),
      new String'("eleven"), new String'("twelve"), new String'("thirteen"), new String'("fourteen"),
      new String'("fifteen"), new String'("sixteen"), new String'("seventeen"), new String'("eighteen"),
      new String'("nineteen"));

   --  "flight level two five zero", "three thousand five hundred feet"
   function Alt_Said (Ft : Real) return String is
   begin
      if Ft >= Transition_Ft then
         return "flight level " & Spell (I (Ft / 100.0));
      end if;
      declare
         N : constant Natural := Natural (Round100 (Ft));
         T : constant Natural := N / 1000;
         H : constant Natural := (N mod 1000) / 100;
      begin
         return (if T > 0 then Small (T).all & " thousand" else "")
           & (if H > 0 then (if T > 0 then " " else "") & Small (H).all & " hundred" else "")
           & " feet";
      end;
   end Alt_Said;

   procedure Local (Lat0, Lon0, Lat, Lon : Real; N, E : out Real) is
   begin
      N := (Lat - Lat0) * 110_540.0;
      E := (Lon - Lon0) * 111_320.0 * Cos (Lat0 * Deg);
   end Local;

   function Bearing (Lat0, Lon0, Lat, Lon : Real) return Real is
      N, E : Real;
   begin
      Local (Lat0, Lon0, Lat, Lon, N, E);
      return Wrap360 (Arctan (E, N) / Deg);
   end Bearing;

   ------------------------------------------------------------------
   --  The aircraft: callsign and speeds
   ------------------------------------------------------------------
   type Profile is record
      Callsign, Spoken : Unbounded_String;
      Ceiling_Ft  : Real := 30_000.0;
      Cruise_Kt   : Real := 280.0;      --  IAS
      Approach_Kt : Real := 150.0;
      Clean_Kt    : Real := 200.0;      --  slowest with the flaps up
      Full_Flap   : Real := 30.0;       --  deg, 0: no flaps
      VS_Fpm      : Real := 1500.0;     --  autopilot climb and descent
      Light, Heli : Boolean := False;
   end record;

   function U (S : String) return Unbounded_String renames To_Unbounded_String;

   function Make_Profile (Id, Country : String) return Profile is
      Reg   : constant String := (if Country = "DK" then "OY-" else "SE-");
      Reg_S : constant String := (if Country = "DK" then "Oscar Yankee" else "Sierra Echo");
   begin
      if Id = "b737" then
         return (U ("ORS123"), U ("Oresund one two three"), 35_000.0, 280.0, 150.0, 210.0, 30.0, 1500.0, False, False);
      elsif Id = "md82" then
         return (U ("ORS456"), U ("Oresund four five six"), 33_000.0, 280.0, 145.0, 200.0, 28.0, 1500.0, False, False);
      elsif Id = "b747" then
         return (U ("ORS7"), U ("Oresund seven heavy"), 37_000.0, 290.0, 160.0, 220.0, 25.0, 1500.0, False, False);
      elsif Id = "gripen" then
         return (U ("VIKING11"), U ("Viking one one"), 30_000.0, 350.0, 150.0, 150.0, 0.0, 1500.0, False, False);
      elsif Id = "f16" then
         return (U ("VIPER11"), U ("Viper one one"), 30_000.0, 350.0, 160.0, 160.0, 0.0, 1500.0, False, False);
      elsif Id = "c172" then
         return (U (Reg & "KAB"), U (Reg_S & " Kilo Alpha Bravo"), 5_500.0, 105.0, 70.0, 70.0, 0.0, 700.0,
                 True, False);
      elsif Id = "heli" then
         return (U (Reg & "HRB"), U (Reg_S & " Hotel Romeo Bravo"), 1_500.0, 100.0, 60.0, 60.0, 0.0, 700.0,
                 False, True);
      end if;
      return (U ("ORS99"), U ("Oresund niner niner"), 30_000.0, 280.0, 150.0, 200.0, 30.0, 1500.0, False, False);
   end Make_Profile;

   Prof : Profile;

   function CS return String is (To_String (Prof.Spoken));      --  spoken callsign

   ------------------------------------------------------------------
   --  The route
   ------------------------------------------------------------------
   type Point_Kind is (Origin, Fix, Arrival, Downwind, IAF, IF_Fix, Threshold);
   type Point is record
      Lat, Lon : Real := 0.0;
      Ident    : Unbounded_String;      --  shown: "ALM"
      Name     : Unbounded_String;      --  spoken: "Alma"
      Kind     : Point_Kind := Fix;
   end record;
   Max_Pts : constant := 16;
   Pts     : array (1 .. Max_Pts) of Point;
   N_Pts   : Natural := 0;
   Target  : Positive := 2;            --  the next point

   procedure Add_Point (P : Point) is
   begin
      if N_Pts < Max_Pts then
         N_Pts := N_Pts + 1;
         Pts (N_Pts) := P;
      end if;
   end Add_Point;

   type Phase_Kind is (Taxi_Out, Ground, Climb_Out, Enroute, Descent, Approach, Final, Landed, Crashed);
   Phase : Phase_Kind := Ground;

   Dep_I, Dest_I : Positive := 1;
   Dep_Rwy       : Unbounded_String;
   Dep_Field_Ft  : Real := 0.0;
   Cruise_Ft, Initial_Ft, Assigned : Real := 0.0;
   Squawk        : Unbounded_String;
   Gen           : Ada.Numerics.Float_Random.Generator;

   --  the approach, once built (at the top of descent)
   Approach_Built : Boolean := False;
   Thr_Lat, Thr_Lon, Thr_Crs, Field_Ft, Int_Ft : Real := 0.0;
   Rwy           : Unbounded_String;
   Has_ILS       : Boolean := False;
   ILS           : Nav.Station;
   Cleared_App   : Boolean := False;

   --  state of the pilot's aircraft, as last seen
   Cur_Lat, Cur_Lon, Cur_Alt_Ft, Cur_Kt, Cur_Hdg : Real := 0.0;
   Cur_Ground    : Boolean := True;
   Cur_Target_Kt : Real := 0.0;
   Cur_Kt_Ground : Real := 0.0;      --  ground speed

   --  controller memory
   Clock, Since_Call, Takeoff_T : Real := 0.0;
   Said_Clearance, Said_Takeoff, Said_Departure, Said_Handoff, Said_Landing, Said_Gear : Boolean := False;
   Handoff_Wait  : Real := -1.0;      --  seconds until the next controller answers
   Info_Band     : Integer := -1;
   Off_Hdg_T, Off_Alt_T, Off_Spd_T : Real := 0.0;
   Corrections, Go_Arounds, Taxi_Incursions : Natural := 0;

   --  the landing
   Touched       : Boolean := False;
   Last_VZ       : Real := 0.0;
   Td_Sink, Td_Cross, Td_Along, Td_Time : Real := 0.0;
   Score         : Integer := 0;

   Msg : Unbounded_String;

   --  talking back: the read-back the controller waits for ("" none), the
   --  seconds it has waited, and how often it had to ask
   Pending_RB  : Unbounded_String;
   RB_Wait     : Real := 0.0;
   RB_Asked    : Natural := 0;
   Missed_RB   : Natural := 0;
   Clearance_Read : Boolean := False;

   --  requests: chosen with Tab, sent with Enter
   type Request is (Req_None, Req_Taxi, Req_Mayday, Req_Descent, Req_Direct, Req_Higher, Req_Lower, Req_Runway, Req_Divert, Req_Anyway);

   --  below minimums at the destination: the decision (divert or try), and the diversion
   Decision_Pending, Decision_Said, Approach_Anyway, Diverted, Said_Wind : Boolean := False;
   Decision_Wait : Real := 0.0;
   Alt_I, Alt_For : Natural := 0;     --  the alternate, for which destination
   Clear_On_RB : Boolean := False;      --  the runway ahead is cleared once the clearance is read back
   Taxi_Cleared, Told_Wait : Boolean := False;      --  taxiing out: may go; told not to go yet
   Emergency : Boolean := False;      --  mayday declared: priority, no corrections
   Chosen_Req : Request := Req_None;
   Reply_To   : Request := Req_None;     --  sent, the answer still to come
   Reply_Wait : Real := 0.0;

   procedure Call (Display, Spoken : String; Readback : String := "") is
   begin
      Msg := To_Unbounded_String (Display);
      Voice.Say (Spoken);
      Since_Call := 0.0;
      Pending_RB := To_Unbounded_String (Readback);
      Clear_On_RB := False;
      RB_Wait := 0.0;
      RB_Asked := 0;
   end Call;

   function Take_Message return String is
      S : constant String := To_String (Msg);
   begin
      Msg := Null_Unbounded_String;
      return S;
   end Take_Message;

   function Dep return Airports.Airport is (Airports.All_Airports (Dep_I));
   function Dest return Airports.Airport is (Airports.All_Airports (Dest_I));

   --  "Copenhagen", the name a controller uses
   function Place (A : Airports.Airport) return String is
     (if Length (A.City) > 0 then To_String (A.City) else To_String (A.Name));

   function Control_Name (Country : String) return String is
     (if Country = "SE" then "Sweden control"
      elsif Country = "DK" then "Copenhagen control"
      elsif Country = "NO" then "Norway control"
      elsif Country = "FI" then "Helsinki control"
      elsif Country = "DE" then "Bremen radar"
      elsif Country = "PL" then "Warszawa control"
      elsif Country = "NL" then "Amsterdam radar"
      elsif Country = "GB" then "London control"
      else Place (Dep) & " control");

   ------------------------------------------------------------------
   --  The weather at the destination: its own METAR (or a scenario's)
   ------------------------------------------------------------------
   Dest_Wx       : Weather.Conditions;
   Dest_Wx_Valid : Boolean := False;
   Dest_Asked    : Boolean := False;      --  a report is on its way
   Override_For  : Unbounded_String;      --  scenario: this airport reports Override_Raw
   Override_Raw  : Unbounded_String;

   --  the weather to land in: the destination's report when there is one
   function Land_Wx return Weather.Conditions is
     (if Dest_Wx_Valid then Dest_Wx else Weather.Current);

   --  lowest broken / overcast / obscured layer, ft above the field (99_999 none)
   function Ceiling_Ft (C : Weather.Conditions) return Real is
      use type Weather.Cover_Kind;
      Lowest : Real := 99_999.0;
   begin
      for K in 1 .. C.N_Layers loop
         if C.Layers (K).Cover in Weather.Broken | Weather.Overcast | Weather.Obscured then
            Lowest := Real'Min (Lowest, C.Layers (K).Base_M / 0.3048);
         end if;
      end loop;
      return Lowest;
   end Ceiling_Ft;

   --  CAT I ILS: 200 ft and 550 m; a visual approach: 1000 ft and 5 km
   function Above_Minimums (C : Weather.Conditions; With_ILS : Boolean) return Boolean is
     (C.Visibility_M >= (if With_ILS then 550.0 else 5_000.0)
      and then Ceiling_Ft (C) >= (if With_ILS then 200.0 else 1_000.0));

   function Wind_Shown (W : Weather.Conditions := Weather.Current) return String is
   begin
      if W.Wind_Kt < 2.0 then
         return "wind calm";
      end if;
      return "wind " & Three (Real'Rounding (W.Wind_From / 10.0) * 10.0) & "/" & I (W.Wind_Kt)
        & (if W.Gust_Kt > W.Wind_Kt then "G" & I (W.Gust_Kt) else "") & " kt";
   end Wind_Shown;

   function Wind_Said (W : Weather.Conditions := Weather.Current) return String is
   begin
      if W.Wind_Kt < 2.0 then
         return "wind calm";
      end if;
      return "wind " & Spell (Three (Real'Rounding (W.Wind_From / 10.0) * 10.0)) & " degrees, "
        & Spell (I (W.Wind_Kt)) & " knots"
        & (if W.Gust_Kt > W.Wind_Kt then ", gusting " & Spell (I (W.Gust_Kt)) else "");
   end Wind_Said;

   function Dist_To (K : Positive) return Real is (Geo.Distance (Cur_Lat, Cur_Lon, Pts (K).Lat, Pts (K).Lon));

   --  along the route from the aircraft to the last point
   function Remaining return Real is
      D : Real := Dist_To (Target);
   begin
      for K in Target .. N_Pts - 1 loop
         D := D + Geo.Distance (Pts (K).Lat, Pts (K).Lon, Pts (K + 1).Lat, Pts (K + 1).Lon);
      end loop;
      return D;
   end Remaining;

   --  semicircular rule: odd thousands eastbound, even westbound (VFR: + 500 ft)
   function Cruise_For (D_M, Course : Real) return Real is
      East : constant Boolean := Wrap360 (Course) < 180.0;
   begin
      if Prof.Heli then
         return 1_500.0;
      elsif Prof.Light then
         return (if East then (if D_M < 100_000.0 then 3_500.0 else 5_500.0)
                 else (if D_M < 60_000.0 then 2_500.0 else 4_500.0));
      end if;
      declare
         K : Integer := Integer (Clamp (D_M / 1000.0 * 70.0, 8_000.0, Prof.Ceiling_Ft) / 1000.0);
      begin
         if (K mod 2 = 1) /= East then
            K := (if Real (K + 1) * 1000.0 <= Prof.Ceiling_Ft then K + 1 else K - 1);
         end if;
         return Real (K) * 1000.0;
      end;
   end Cruise_For;

   --  VORs near the great circle, about one per 130 km
   procedure Plan (Lat, Lon : Real) is
      Dn, De : Real;
   begin
      N_Pts := 0;
      Add_Point ((Lat, Lon, Dep.Ident, U (Place (Dep)), Origin));
      Local (Lat, Lon, Dest.Lat, Dest.Lon, Dn, De);
      declare
         Len  : constant Real := Real'Max (1.0, Sqrt (Dn * Dn + De * De));
         Un   : constant Real := Dn / Len;
         Ue   : constant Real := De / Len;
         K    : constant Natural := (if Len < 70_000.0 then 0
                                     else Integer'Min (6, Integer'Max (1, Integer (Len / 130_000.0))));
         Max_X : constant Real := Clamp (0.12 * Len, 10_000.0, 40_000.0);
         Best  : array (1 .. 6) of Natural := (others => 0);
         Best_X : array (1 .. 6) of Real := (others => Real'Last);
      begin
         for V in Airports.All_Navaids.First_Index .. Airports.All_Navaids.Last_Index loop
            declare
               use type Airports.Navaid_Kind;
               X : Airports.Navaid renames Airports.All_Navaids (V);
               N, E : Real;
            begin
               if K > 0 and then X.Kind = Airports.VOR and then abs (X.Lat - Lat) < 6.0 then
                  Local (Lat, Lon, X.Lat, X.Lon, N, E);
                  declare
                     Along : constant Real := (N * Un + E * Ue) / Len;
                     Cross : constant Real := abs (-N * Ue + E * Un);
                  begin
                     if Along > 0.12 and then Along < 0.85 and then Cross < Max_X then
                        declare
                           B : constant Positive :=
                             Integer'Min (K, Integer (Real'Floor ((Along - 0.12) / 0.73 * Real (K))) + 1);
                        begin
                           if Cross < Best_X (B) then
                              Best_X (B) := Cross;
                              Best (B) := V;
                           end if;
                        end;
                     end if;
                  end;
               end if;
            end;
         end loop;
         for B in 1 .. K loop
            if Best (B) /= 0 then
               declare
                  X : constant Airports.Navaid := Airports.All_Navaids (Best (B));
               begin
                  Add_Point ((X.Lat, X.Lon, X.Ident, X.Name, Fix));
               end;
            end if;
         end loop;
      end;
      Add_Point ((Dest.Lat, Dest.Lon, Dest.Ident, U (Place (Dest)), Arrival));
      Target := 2;
   end Plan;

   --  the first VOR (or the destination) for the clearance
   function Via_Shown return String is
     (if Pts (2).Kind = Arrival then "direct" else "via " & To_String (Pts (2).Ident));
   function Via_Said return String is
     (if Pts (2).Kind = Arrival then "direct" else "via " & To_String (Pts (2).Name));

   --  NAV1 to the VOR ahead, OBS on the leg (the flight plan in the radio)
   procedure Tune_Next is
      St : Nav.Station;
   begin
      if not Cleared_App and then Target <= N_Pts and then Pts (Target).Kind = Fix
        and then Nav.VOR_Near (To_String (Pts (Target).Ident), Pts (Target).Lat, Pts (Target).Lon, St)
      then
         Nav.Tune (St);
         Nav.OBS := Bearing (Pts (Target - 1).Lat, Pts (Target - 1).Lon, Pts (Target).Lat, Pts (Target).Lon);
      end if;
   end Tune_Next;

   procedure Ask_Dest_Wx is
   begin
      if Override_For = Dest.Ident then
         return;
      end if;
      Weather.Request_Report (To_String (Dest.Ident));
      Dest_Asked := True;
   end Ask_Dest_Wx;

   procedure Poll_Dest_Wx is
      Raw   : Unbounded_String;
      Ready : Boolean;
   begin
      if Override_For = Dest.Ident then
         if not Dest_Wx_Valid then
            declare
               C : Weather.Conditions;
            begin
               Weather.Parse_Metar (To_String (Override_Raw), C);
               Dest_Wx := C;
               Dest_Wx_Valid := True;
            end;
         end if;
         return;
      end if;
      if Dest_Asked then
         Weather.Report (To_String (Dest.Ident), Raw, Ready);
         if Ready then
            Dest_Asked := False;
            if Length (Raw) > 10 then
               declare
                  C : Weather.Conditions;
               begin
                  Weather.Parse_Metar (To_String (Raw), C);
                  Dest_Wx := C;
                  Dest_Wx_Valid := True;
               end;
            end if;
         end if;
      end if;
   end Poll_Dest_Wx;

   --  the nearest airport 25 .. 250 km from the destination with an ILS
   function Alternate return Natural is
      D0 : constant Airports.Airport := Dest;
      Best_D : Real := 250_000.0;
   begin
      if Alt_For = Dest_I then
         return Alt_I;
      end if;
      Alt_I := 0;
      Alt_For := Dest_I;
      for K in Airports.All_Airports.First_Index .. Airports.All_Airports.Last_Index loop
         declare
            A : Airports.Airport renames Airports.All_Airports (K);
         begin
            if K /= Dest_I and then abs (A.Lat - D0.Lat) < 2.3 and then abs (A.Lon - D0.Lon) < 4.5
              and then To_String (A.Kind) in "medium_airport" | "large_airport" and then A.First_Rwy /= 0
            then
               declare
                  D  : constant Real := Geo.Distance (D0.Lat, D0.Lon, A.Lat, A.Lon);
                  St : Nav.Station;
               begin
                  if D > 25_000.0 and then D < Best_D
                    and then Nav.ILS_For (K, To_String (Airports.All_Runways (A.First_Rwy).Le.Ident), St)
                  then
                     Best_D := D;
                     Alt_I := K;
                  end if;
               end;
            end if;
         end;
      end loop;
      return Alt_I;
   end Alternate;

   --  an emergency: the nearest airport with a runway long enough (any size for
   --  light aircraft and helicopters), the destination included
   function Nearest_Field return Natural is
      Best   : Natural := 0;
      Best_D : Real := 400_000.0;
   begin
      for K in Airports.All_Airports.First_Index .. Airports.All_Airports.Last_Index loop
         declare
            A : Airports.Airport renames Airports.All_Airports (K);
         begin
            if abs (A.Lat - Cur_Lat) < 3.6 and then abs (A.Lon - Cur_Lon) < 7.0 and then A.First_Rwy /= 0
              and then (To_String (A.Kind) in "medium_airport" | "large_airport"
                        or else (Prof.Light or else Prof.Heli))
            then
               declare
                  D : constant Real := Geo.Distance (Cur_Lat, Cur_Lon, A.Lat, A.Lon);
               begin
                  if D < Best_D then
                     Best_D := D;
                     Best := K;
                  end if;
               end;
            end if;
         end;
      end loop;
      return Best;
   end Nearest_Field;

   ------------------------------------------------------------------
   --  The approach: the runway into the wind, an initial fix 30 degrees off
   --  the final course on the side the aircraft comes from, the final fix on
   --  the centre line (10 nm out; light aircraft 5 nm), then the threshold
   ------------------------------------------------------------------
   procedure Build_Approach (Runway : String := "") is
      Lat, Lon, Elev, Hdg : Real;
      Chosen : Unbounded_String;
   begin
      Ground_Control.Request (Dest_I);             --  its taxiways, for after the landing
      Airports.Runway_Start (Dest_I, Runway, Land_Wx.Wind_From, Lat, Lon, Elev, Hdg, Chosen);
      Thr_Lat := Lat;
      Thr_Lon := Lon;
      Thr_Crs := Hdg;
      Rwy := Chosen;
      Field_Ft := Elev / 0.3048;
      Has_ILS := not Prof.Heli and then Nav.ILS_For (Dest_I, To_String (Rwy), ILS);
      if Has_ILS then
         Thr_Crs := ILS.Course;
      end if;
      declare
         Light : constant Boolean := Prof.Light or else Prof.Heli;
         IF_D  : constant Real := (if Light then 9_300.0 else 18_500.0);
         Back  : constant Real := (if Light then 6_000.0 else 12_000.0);
         Off   : constant Real := Back * Tan (30.0 * Deg);
         N, E  : Real;
         C     : constant Real := Thr_Crs * Deg;
         Along, Cross : Real;
         Side  : Real;
         function At_Point (A, X : Real; Id, Name : String; K : Point_Kind) return Point is
            P : Point := (Thr_Lat, Thr_Lon, U (Id), U (Name), K);
         begin
            Geo.Offset (P.Lat, P.Lon, A * Sin (C) + X * Cos (C), A * Cos (C) - X * Sin (C));
            return P;
         end At_Point;
      begin
         Int_Ft := Round100 (Field_Ft + (if Light then 1_500.0 else 3_000.0));
         Local (Thr_Lat, Thr_Lon, Cur_Lat, Cur_Lon, N, E);
         Along := N * Cos (C) + E * Sin (C);
         Cross := -N * Sin (C) + E * Cos (C);
         Side := (if Cross >= 0.0 then 1.0 else -1.0);
         N_Pts := 0;
         Add_Point ((Cur_Lat, Cur_Lon, U ("PPOS"), U (""), Fix));
         if Along > -IF_D then
            --  coming from beyond the field: downwind first, abeam the runway
            Add_Point (At_Point (0.0, Side * (Off + 3_000.0), "DWND", "downwind", Downwind));
         end if;
         Add_Point (At_Point (-(IF_D + Back), Side * Off, "IAF", "the initial fix", IAF));
         Add_Point (At_Point (-IF_D, 0.0, "FAF", "the final fix", IF_Fix));
         Add_Point (At_Point (0.0, 0.0, "RWY" & To_String (Rwy), "runway " & Spell (To_String (Rwy)), Threshold));
         Target := 2;
      end;
      Approach_Built := True;
      Cleared_App := False;
      Said_Landing := False;
      Said_Gear := False;
      Info_Band := -1;
   end Build_Approach;

   function Thr_Dist return Real is
     (if Approach_Built then Geo.Distance (Cur_Lat, Cur_Lon, Thr_Lat, Thr_Lon) else Real'Last);

   --  along the final course from the threshold (negative: before it), and to the right of it
   procedure Runway_Coords (Lat, Lon : Real; Along, Cross : out Real) is
      N, E : Real;
      C : constant Real := Thr_Crs * Deg;
   begin
      Local (Thr_Lat, Thr_Lon, Lat, Lon, N, E);
      Along := N * Cos (C) + E * Sin (C);
      Cross := -N * Sin (C) + E * Cos (C);
   end Runway_Coords;

   ------------------------------------------------------------------
   function Steer_Heading return Long_Float is
   begin
      if not Active or else Target > N_Pts or else Target < 2 then
         return Cur_Hdg;
      end if;
      declare
         A : constant Point := Pts (Target - 1);
         B : constant Point := Pts (Target);
         Course : constant Real := Bearing (A.Lat, A.Lon, B.Lat, B.Lon);
         N, E : Real;
         Cr : constant Real := Course * Deg;
      begin
         Local (A.Lat, A.Lon, Cur_Lat, Cur_Lon, N, E);
         return Wrap360 (Course - Clamp (Arctan ((-N * Sin (Cr) + E * Cos (Cr)) / 2_000.0) / Deg, -45.0, 45.0));
      end;
   end Steer_Heading;

   function Route_Active return Boolean is
     (Active and then Phase in Climb_Out .. Approach and then Target <= N_Pts
      and then Pts (Target).Kind /= Threshold);

   function Assigned_Ft return Long_Float is (Assigned);

   function Flap_Min (P : Aircraft.State) return Real is
     (if Prof.Full_Flap <= 0.0 then Prof.Approach_Kt
      else Prof.Approach_Kt + (Prof.Clean_Kt - Prof.Approach_Kt) * (1.0 - Clamp (P.Flap_Deg / Prof.Full_Flap, 0.0, 1.0)));

   function Target_Kt (P : Aircraft.State) return Long_Float is
      Alt  : constant Real := P.Alt / 0.3048;
      Jet  : constant Boolean := not (Prof.Light or else Prof.Heli);
      Slow : constant Boolean := Jet and then Alt < 10_000.0;
      Base : Real;
   begin
      case Phase is
         when Approach =>
            Base := Prof.Approach_Kt
              + (if Prof.Light or else Prof.Heli then 15.0
                 elsif not Cleared_App then 70.0
                 elsif Thr_Dist > 20_000.0 then 40.0 else 20.0);
         when Final | Landed | Crashed =>
            Base := Prof.Approach_Kt + (if Thr_Dist > 6_000.0 then 10.0 else 0.0);
         when others =>
            Base := (if Slow then Real'Min (250.0, Prof.Cruise_Kt) else Prof.Cruise_Kt);
      end case;
      if Phase = Descent and then Jet and then Alt < 12_000.0 then
         Base := Real'Min (Base, 250.0);         --  slow down before FL100
      end if;
      return Real'Max (Base, Flap_Min (P));
   end Target_Kt;

   ------------------------------------------------------------------
   procedure Start (Dep_Idx, Dest_Idx : Positive; Rwy_Ident : String;
                    Lat, Lon, Hdg : Long_Float; Aircraft_Id : String; Wx : Wx_Scenario := Live;
                    Taxi : Boolean := False) is
      pragma Unreferenced (Hdg);
   begin
      Dep_I := Dep_Idx;
      Dest_I := Dest_Idx;
      Dep_Rwy := U (Rwy_Ident);
      Prof := Make_Profile (Aircraft_Id, To_String (Dep.Country));
      Cur_Lat := Lat;
      Cur_Lon := Lon;
      Dep_Field_Ft := Dep.Elev_M / 0.3048;
      Plan (Lat, Lon);
      declare
         D : constant Real := Geo.Distance (Lat, Lon, Dest.Lat, Dest.Lon);
      begin
         Cruise_Ft := Cruise_For (D, Bearing (Lat, Lon, Dest.Lat, Dest.Lon));
      end;
      Initial_Ft := (if Prof.Light or else Prof.Heli then Cruise_Ft
                     else Real'Min (Cruise_Ft, Round100 (Dep_Field_Ft / 1000.0) * 1000.0 + 5_000.0));
      Initial_Ft := Real'Min (Cruise_Ft, Real'Rounding (Initial_Ft / 1000.0) * 1000.0);
      Assigned := Initial_Ft;
      Ada.Numerics.Float_Random.Reset (Gen);
      declare
         function Oct return Character is
           (Character'Val (48 + Integer'Min (7, Integer (Real'Floor
              (Real (Ada.Numerics.Float_Random.Random (Gen)) * 8.0)))));
      begin
         Squawk := U ((1 => Character'Val (49 + Integer'Min (5, Integer (Real'Floor
                         (Real (Ada.Numerics.Float_Random.Random (Gen)) * 6.0))))) & Oct & Oct & Oct);
      end;
      Phase := (if Taxi then Taxi_Out else Ground);
      if not Taxi then
         Ground_Control.Stop;
      end if;
      Taxi_Cleared := False;
      Told_Wait := False;
      Approach_Built := False;
      Cleared_App := False;
      Clock := 0.0;
      Since_Call := 100.0;
      Takeoff_T := 0.0;
      Said_Clearance := False;
      Said_Takeoff := False;
      Said_Departure := False;
      Said_Handoff := False;
      Said_Landing := False;
      Said_Gear := False;
      Handoff_Wait := -1.0;
      Info_Band := -1;
      Off_Hdg_T := 0.0;
      Off_Alt_T := 0.0;
      Off_Spd_T := 0.0;
      Corrections := 0;
      Taxi_Incursions := 0;
      Go_Arounds := 0;
      Touched := False;
      Score := 0;
      Pending_RB := Null_Unbounded_String;
      Missed_RB := 0;
      Clearance_Read := False;
      Chosen_Req := Req_None;
      Reply_To := Req_None;
      Msg := Null_Unbounded_String;
      Decision_Pending := False;
      Decision_Said := False;
      Emergency := False;
      Approach_Anyway := False;
      Diverted := False;
      Said_Wind := False;
      Alt_For := 0;
      Dest_Wx_Valid := False;
      Override_For := Null_Unbounded_String;
      if Wx = Fog_At_Destination then
         Override_For := Dest.Ident;
         Override_Raw := U (Scenario_Metar (Wx, Dest_Idx));
      end if;
      Ask_Dest_Wx;
      Active := True;
   end Start;

   function Scenario_Metar (Kind : Wx_Scenario; Airport_Idx : Positive) return String is
      A   : constant Airports.Airport := Airports.All_Airports (Airport_Idx);
      Id  : constant String := To_String (A.Ident);
      Rh  : constant Real := (if A.First_Rwy /= 0 then Airports.All_Runways (A.First_Rwy).Le.Heading else 0.0);
      Dir : constant String := Three (Real'Rounding (Wrap360 (Rh + 70.0) / 10.0) * 10.0);
   begin
      case Kind is
         when Live => return "";
         when Gusty_Crosswind => return Id & " 221150Z " & Dir & "25G38KT 9999 SCT025 BKN040 08/03 Q0998";
         when Low_Cloud => return Id & " 221150Z 20015G25KT 2500 RA BKN004 OVC008 06/05 Q0995";
         when Fog_At_Destination => return Id & " 221150Z 00000KT 0150 FG VV001 02/02 Q1021";
      end case;
   end Scenario_Metar;

   function Fog_Field (Lat, Lon : out Long_Float; Raw : out Ada.Strings.Unbounded.Unbounded_String) return Boolean is
      K : constant Natural := (if Active and then Length (Override_For) > 0
                               then Airports.Find (To_String (Override_For)) else 0);
   begin
      Lat := 0.0;
      Lon := 0.0;
      Raw := Override_Raw;
      if K = 0 then
         return False;
      end if;
      Lat := Airports.All_Airports (K).Lat;
      Lon := Airports.All_Airports (K).Lon;
      return True;
   end Fog_Field;

   procedure Stop is
   begin
      Active := False;
      Ground_Control.Stop;
   end Stop;

   ------------------------------------------------------------------
   --  passing the points of the route
   ------------------------------------------------------------------
   procedure Check_Points (P : Aircraft.State) is
   begin
      if Target > N_Pts or else Pts (Target).Kind = Threshold or else Target < 2 then
         return;
      end if;
      declare
         A : constant Point := Pts (Target - 1);
         B : constant Point := Pts (Target);
         D : constant Real := Dist_To (Target);
         N, E, Ln, Le : Real;
         Pass_R : constant Real := (if Prof.Light or else Prof.Heli then 1_500.0 else 2_500.0);
      begin
         Local (A.Lat, A.Lon, P.Lat, P.Lon, N, E);
         Local (A.Lat, A.Lon, B.Lat, B.Lon, Ln, Le);
         if not (D < Pass_R or else (D < 8_000.0 and then N * Ln + E * Le > Ln * Ln + Le * Le)) then
            return;
         end if;
         if B.Kind = Arrival then
            --  over the destination before the descent (a short flight): the approach now
            Build_Approach;
            Phase := Descent;
            Assigned := Int_Ft;
            Call ("Descend to " & Alt_Shown (Int_Ft) & ", expect " & (if Has_ILS then "ILS" else "visual")
                  & " approach runway " & To_String (Rwy),
                  CS & ", descend to " & Alt_Said (Int_Ft) & ", expect " & (if Has_ILS then "I L S" else "visual")
                  & " approach runway " & Spell (To_String (Rwy)) & ".",
            "Descend to " & Alt_Said (Int_Ft) & ", expect runway " & Spell (To_String (Rwy)));
            return;
         end if;
         Target := Target + 1;
         Info_Band := -1;
         Off_Hdg_T := 0.0;
         declare
            Nx    : constant Point := Pts (Target);
            Steer : constant Real := Steer_Heading;
            Turn  : constant Real := Wrap180 (Steer - P.Heading);
            Side  : constant String := (if Turn < 0.0 then "left" else "right");
         begin
            case B.Kind is
               when Fix =>
                  if Nx.Kind = Fix or else Nx.Kind = Arrival then
                     Call ("Passing " & To_String (B.Ident) & ". Direct " & To_String (Nx.Ident) & " "
                           & To_String (Nx.Name) & ", heading " & Three (Steer) & ", " & Km (Dist_To (Target)) & " km",
                           CS & ", passing " & To_String (B.Name) & ", proceed direct " & To_String (Nx.Name)
                           & ", heading " & Spoken_Heading (Steer) & ", " & Km (Dist_To (Target)) & " kilometres.",
            "Direct " & To_String (Nx.Name) & ", heading " & Spoken_Heading (Steer));
                  end if;
                  Tune_Next;
               when Downwind =>
                  Call ("Turn " & Side & " heading " & Three (Steer) & ", downwind",
                        CS & ", turn " & Side & " heading " & Spoken_Heading (Steer) & ".",
            "Heading " & Spoken_Heading (Steer));
               when IAF =>
                  --  the approach clearance; the radio on the ILS, the autopilot armed
                  Phase := Approach;
                  Cleared_App := True;
                  Assigned := Int_Ft;
                  if Has_ILS then
                     Nav.Tune (ILS);
                     declare
                        use type Autopilot.Lateral_Mode;
                     begin
                        if Autopilot.Engaged and then Autopilot.Lateral = Autopilot.Route then
                           declare
                              Unused : constant String := Autopilot.Arm_Approach (P);
                              pragma Unreferenced (Unused);
                           begin
                              null;
                           end;
                        end if;
                     end;
                  end if;
                  Call ("Turn " & Side & " heading " & Three (Steer) & ", " & Alt_Shown (Int_Ft)
                        & ", cleared " & (if Has_ILS then "ILS" else "visual") & " approach runway "
                        & To_String (Rwy) & (if Has_ILS then "  (NAV1: " & Nav.Label (ILS) & ")" else ""),
                        CS & ", turn " & Side & " heading " & Spoken_Heading (Steer) & ", maintain "
                        & Alt_Said (Int_Ft) & " until established, cleared " & (if Has_ILS then "I L S" else "visual")
                        & " approach runway " & Spell (To_String (Rwy)) & ".",
            "Heading " & Spoken_Heading (Steer) & ", cleared " & (if Has_ILS then "I L S" else "visual") & " approach runway " & Spell (To_String (Rwy)));
               when others =>
                  null;
            end case;
         end;
      end;
   end Check_Points;

   --  how far out to start down: to the intercept altitude at the autopilot's rate, plus 25 km
   function Descent_Dist (P : Aircraft.State) return Real is
      To_Lose  : constant Real := Real'Max (0.0, P.Alt / 0.3048 - (Dest.Elev_M / 0.3048 + 3_000.0));
      Gs_M_Min : constant Real := Real'Max (P.GS_Kt, 100.0) * 0.514_444 * 60.0;
   begin
      return To_Lose / Prof.VS_Fpm * Gs_M_Min + 25_000.0;
   end Descent_Dist;

   procedure Start_Descent (Runway : String := "") is
   begin
      Build_Approach (Runway);
      Phase := Descent;
      Assigned := Int_Ft;
      Call (Place (Dest) & " approach: descend to " & Alt_Shown (Int_Ft) & ", QNH "
            & I (Land_Wx.QNH_HPa) & ", expect " & (if Has_ILS then "ILS" else "visual")
            & " runway " & To_String (Rwy) & ". Heading " & Three (Steer_Heading)
            & (if Pts (Target).Kind = Downwind then " for downwind" else ""),
            CS & ", " & Place (Dest) & " approach, descend to " & Alt_Said (Int_Ft) & ", Q N H "
            & Spell (I (Land_Wx.QNH_HPa)) & ", expect " & (if Has_ILS then "I L S" else "visual")
            & " approach runway " & Spell (To_String (Rwy)) & ". Turn heading "
            & Spoken_Heading (Steer_Heading) & ".",
            "Descend to " & Alt_Said (Int_Ft) & ", Q N H " & Spell (I (Land_Wx.QNH_HPa)) & ", runway "
            & Spell (To_String (Rwy)) & ", heading " & Spoken_Heading (Steer_Heading));
      if Dest_Wx_Valid and then not Approach_Anyway and then not Above_Minimums (Dest_Wx, Has_ILS) then
         Decision_Pending := True;            --  told after the read-back
         Decision_Said := False;
         Decision_Wait := 0.0;
      end if;
   end Start_Descent;

   function Vis_Shown (M : Real) return String is
     (if M >= 9_999.0 then "10 km+" elsif M >= 5_000.0 then I (M / 1000.0) & " km" else I (M) & " m");
   function Vis_Said (M : Real) return String is
     (if M >= 5_000.0 then I (Real'Min (M, 10_000.0) / 1000.0) & " kilometres" else I (M) & " metres");
   function Ceiling_Shown (Ft : Real) return String is
     (if Ft >= 99_999.0 then "no ceiling" else "ceiling " & I (Round100 (Ft)) & " ft");
   function Ceiling_Said (Ft : Real) return String is
     (if Ft >= 99_999.0 then "no ceiling" else "cloud base " & Alt_Said (Round100 (Ft)));

   --  to the alternate (or, in an emergency, the nearest field): a new destination, straight there
   procedure Divert (To : Natural := 0) is
      A : constant Natural := (if To /= 0 then To else Alternate);
   begin
      if A = 0 then
         return;
      end if;
      Dest_I := A;
      Diverted := True;
      Decision_Pending := False;
      Approach_Built := False;
      Cleared_App := False;
      Said_Landing := False;
      Said_Gear := False;
      Said_Wind := False;
      Touched := False;
      Info_Band := -1;
      Dest_Wx_Valid := False;
      Ask_Dest_Wx;
      N_Pts := 0;
      Add_Point ((Cur_Lat, Cur_Lon, U ("PPOS"), U (""), Fix));
      Add_Point ((Dest.Lat, Dest.Lon, Dest.Ident, U (Place (Dest)), Arrival));
      Target := 2;
      Phase := Enroute;
      declare
         D : constant Real := Geo.Distance (Cur_Lat, Cur_Lon, Dest.Lat, Dest.Lon);
      begin
         Cruise_Ft := Real'Min (Cruise_For (D, Bearing (Cur_Lat, Cur_Lon, Dest.Lat, Dest.Lon)),
                                Real'Max (Cur_Alt_Ft, Int_Ft + 2_000.0));
         Cruise_Ft := Real'Rounding (Cruise_Ft / 1000.0) * 1000.0;
      end;
      if Emergency then
         --  low and straight in: down to the intercept altitude at the pilot's discretion
         Cruise_Ft := Real'Min (Cur_Alt_Ft, Real'Max (Int_Ft, Real'Rounding (Cur_Alt_Ft / 1000.0) * 1000.0));
      end if;
      Assigned := Cruise_Ft;
      if Emergency then
         return;
      end if;
      Call ("Divert to " & To_String (Dest.Ident) & " " & Place (Dest) & ", heading " & Three (Steer_Heading)
            & ", " & Alt_Shown (Cruise_Ft),
            CS & ", cleared to divert to " & Place (Dest) & ", turn heading " & Spoken_Heading (Steer_Heading)
            & ", " & (if Cruise_Ft > Cur_Alt_Ft + 300.0 then "climb " elsif Cruise_Ft < Cur_Alt_Ft - 300.0
                      then "descend " else "maintain ") & Alt_Said (Cruise_Ft) & ".",
            "Divert to " & Place (Dest) & ", heading " & Spoken_Heading (Steer_Heading) & ", "
            & Alt_Said (Cruise_Ft));
   end Divert;

   --  the next runway end at the destination after the one in use
   function Other_Runway return String is
      A : constant Airports.Airport := Dest;
      First : Unbounded_String;
      Take  : Boolean := False;
   begin
      if A.First_Rwy = 0 then
         return "";
      end if;
      for K in A.First_Rwy .. A.Last_Rwy loop
         declare
            type Two is array (1 .. 2) of Airports.Runway_End;
            Ends : constant Two := (Airports.All_Runways (K).Le, Airports.All_Runways (K).He);
         begin
            for E of Ends loop
               if Length (First) = 0 then
                  First := E.Ident;
               end if;
               if Take then
                  return To_String (E.Ident);
               end if;
               Take := E.Ident = Rwy;
            end loop;
         end;
      end loop;
      return (if First = Rwy then "" else To_String (First));
   end Other_Runway;

   ------------------------------------------------------------------
   --  requests (Tab picks, Enter sends) and the controller's answers
   ------------------------------------------------------------------

   Level_Step : constant := 2_000.0;      --  keeps odd/even for the direction
   function Higher_Level return Real is (Cruise_Ft + Level_Step);
   function Lower_Level return Real is (Cruise_Ft - Level_Step);

   function Mayday_Said return String is
     ((if Failures.Failed = Failures.Hydraulics then "pan pan, pan pan, pan pan, " else "mayday, mayday, mayday, ")
      & (case Failures.Failed is
            when Failures.Engine => "engine failure",
            when Failures.Engine_Fire => "engine fire",
            when Failures.Hydraulics => "hydraulic failure",
            when Failures.None => "")
      & ", request vectors to the nearest airport");

   function Possible (R : Request) return Boolean is
     (case R is
         when Req_None    => True,
         when Req_Taxi    => Phase = Taxi_Out and then Said_Clearance and then not Taxi_Cleared,
         when Req_Descent => Phase = Enroute,
         when Req_Direct  => Phase in Climb_Out .. Enroute and then Target < N_Pts
                               and then Pts (Target).Kind = Fix,
         when Req_Higher  => Phase = Enroute and then Said_Departure and then Higher_Level <= Prof.Ceiling_Ft,
         when Req_Lower   => Phase = Enroute and then Said_Departure
                               and then Lower_Level >= (if Prof.Light or else Prof.Heli then 1_500.0 else 4_000.0),
         when Req_Runway  => Phase = Descent and then Approach_Built and then Other_Runway /= "",
         when Req_Divert  => Phase in Enroute .. Final and then not Diverted and then Alternate /= 0,
         when Req_Anyway  => Decision_Pending and then Decision_Said,
         when Req_Mayday  => Failures.Failed /= Failures.None and then not Emergency
                               and then Phase in Climb_Out .. Final);

   function Req_Shown (R : Request) return String is
     (case R is
         when Req_None    => "",
         when Req_Taxi    => "taxi",
         when Req_Descent => "descent",
         when Req_Direct  => "direct " & To_String (Pts (Integer'Min (Target + 1, N_Pts)).Ident),
         when Req_Higher  => "higher, " & Alt_Shown (Higher_Level),
         when Req_Lower   => "lower, " & Alt_Shown (Lower_Level),
         when Req_Runway  => "runway " & Other_Runway,
         when Req_Divert  => "divert to " & To_String (Airports.All_Airports (Alternate).Ident),
         when Req_Anyway  => "approach anyway",
         when Req_Mayday  => "MAYDAY");

   function Req_Said (R : Request) return String is
     (case R is
         when Req_None    => "",
         when Req_Taxi    => "taxi",
         when Req_Descent => "descent",
         when Req_Direct  => "direct " & To_String (Pts (Integer'Min (Target + 1, N_Pts)).Name),
         when Req_Higher  => Alt_Said (Higher_Level),
         when Req_Lower   => Alt_Said (Lower_Level),
         when Req_Runway  => "runway " & Spell (Other_Runway),
         when Req_Divert  => "diversion to " & Place (Airports.All_Airports (Alternate)),
         when Req_Anyway  => "approach to have a look",
         when Req_Mayday  => Mayday_Said);

   --  the controller you are talking to now
   function Facility return String is
     (case Phase is
         when Taxi_Out => Place (Dep) & " ground",
         when Landed => Place (Dest) & " ground",
         when Ground | Climb_Out => Place (Dep) & (if Phase = Ground then " tower" else " departure"),
         when Enroute => (if Said_Handoff then Control_Name (To_String (Dep.Country))
                          else Place (Dep) & " departure"),
         when Descent | Approach => Place (Dest) & " approach",
         when others => Place (Dest) & " tower");

   --  the ground controller's route: "Taxi to ... via K, M"
   procedure Taxi_Route (Display, Spoken, Readback : String) is
      Shown  : constant String := Ground_Control.Via_Shown;
      Said   : constant String := Ground_Control.Via_Said;
      Cross  : constant String := Ground_Control.Next_Runway;
      Hold   : constant Boolean := (for some C of Cross => C = '/');       --  a runway to cross on the way
   begin
      Call (Place (if Phase = Taxi_Out then Dep else Dest) & " ground: " & Display
            & (if Shown /= "" then " via " & Shown else ", follow the green lights")
            & (if Hold then ", hold short of runway " & Cross else ""),
            CS & ", " & Spoken & (if Said /= "" then " via " & Said else ", follow the greens")
            & (if Hold then ". Hold short of runway " & Spell_Runways (Cross) else "") & ".",
            Readback & (if Said /= "" then " via " & Said else ", following the greens")
            & (if Hold then ", holding short of runway " & Spell_Runways (Cross) else ""));
   end Taxi_Route;

   procedure Answer (R : Request; P : Aircraft.State) is
      procedure Mayday is
         N : constant Natural := Nearest_Field;
         Here : constant Boolean := N = 0 or else N = Dest_I
           or else Geo.Distance (Cur_Lat, Cur_Lon, Dest.Lat, Dest.Lon) < 60_000.0;
      begin
         Emergency := True;
         Decision_Pending := False;
         if not Here then
            Divert (N);
         end if;
         if Phase in Ground .. Enroute and then Here then
            Start_Descent;                   --  straight to the approach
         end if;
         Call ("MAYDAY acknowledged: priority to " & To_String (Dest.Ident) & " " & Place (Dest) & ", heading "
               & Three (Steer_Heading) & ", descend at your discretion, any runway. Emergency services standing by",
               CS & ", mayday acknowledged. You have priority. "
               & (if Here then "Continue to " else "Nearest airport is ") & Place (Dest) & ", turn heading "
               & Spoken_Heading (Steer_Heading) & ", descend at your discretion. Emergency services are standing by.",
               "Heading " & Spoken_Heading (Steer_Heading) & ", " & Place (Dest));
      end Mayday;
   begin
      if not Possible (R) then
         return;                           --  too late: things have moved on
      end if;
      case R is
         when Req_Taxi =>
            Taxi_Cleared := True;
            Ground_Control.Shown := True;
            Taxi_Route ("Taxi to holding point runway " & To_String (Dep_Rwy),
                        "taxi to holding point runway " & Spell (To_String (Dep_Rwy)),
                        "Taxi to holding point runway " & Spell (To_String (Dep_Rwy)));
         when Req_Descent =>
            declare
               Early : constant Real := Remaining - Descent_Dist (P);
            begin
               if Early < 60_000.0 then
                  Start_Descent;
               else
                  Call ("Unable, expect descent in " & Km (Early) & " km",
                        CS & ", unable, expect descent in " & Km (Early) & " kilometres.");
               end if;
            end;
         when Req_Direct =>
            Target := Target + 1;
            Info_Band := -1;
            Tune_Next;
            Call ("Cleared direct " & To_String (Pts (Target).Ident) & ", heading " & Three (Steer_Heading),
                  CS & ", cleared direct " & To_String (Pts (Target).Name) & ", heading "
                  & Spoken_Heading (Steer_Heading) & ".",
                  "Direct " & To_String (Pts (Target).Name) & ", heading " & Spoken_Heading (Steer_Heading));
         when Req_Higher | Req_Lower =>
            declare
               L  : constant Real := (if R = Req_Higher then Higher_Level else Lower_Level);
               Up : constant String := (if R = Req_Higher then "limb" else "escend");
            begin
               Cruise_Ft := L;
               Assigned := L;
               Call ((if R = Req_Higher then "C" else "D") & Up & " " & Alt_Shown (L),
                     CS & ", " & (if R = Req_Higher then "c" else "d") & Up & " " & Alt_Said (L) & ".",
                     (if R = Req_Higher then "C" else "D") & Up & " " & Alt_Said (L));
            end;
         when Req_Mayday =>
            Mayday;
         when Req_Divert =>
            Divert;
         when Req_Anyway =>
            Decision_Pending := False;
            Approach_Anyway := True;
            Call ("Approach approved. Missed approach: climb " & Alt_Shown (Int_Ft) & ", runway heading",
                  CS & ", roger, continue the approach. In case of missed approach, climb " & Alt_Said (Int_Ft)
                  & ", runway heading.",
                  "Continue the approach, missed approach " & Alt_Said (Int_Ft));
         when Req_Runway =>
            Start_Descent (Other_Runway);
         when Req_None =>
            null;
      end case;
   end Answer;

   function Radio_Free return Boolean is
     (Active and then Phase in Climb_Out .. Approach and then Length (Pending_RB) = 0
      and then Reply_To = Req_None and then Since_Call > 12.0 and then not Voice.Busy);

   function Facility_Name return String is (Facility);
   function Say_Altitude (Ft : Long_Float) return String is (Alt_Said (Ft));
   function Show_Altitude (Ft : Long_Float) return String is (Alt_Shown (Ft));
   function Say_Digits (S : String) return String is (Spell (S));
   function Own_Callsign return String is (CS);

   procedure Advise (Display, Spoken, Readback : String) is
   begin
      Call (Display, Spoken, Readback);
   end Advise;

   procedure Talk is
   begin
      if not Active or else Phase = Crashed
        or else (Phase = Landed and then Ground_Control."=" (Ground_Control.Active, Ground_Control.Off))
      then
         return;
      end if;
      if Length (Pending_RB) > 0 then
         Voice.Say (To_String (Pending_RB) & ", " & CS & ".", Voice.Pilot);
         Msg := "You: " & Pending_RB;
         if Clear_On_RB then
            Clear_On_RB := False;
            Ground_Control.Clear_Next;
         end if;
         if Phase = Ground and then Said_Clearance and then not Said_Takeoff then
            Clearance_Read := True;
         end if;
         Pending_RB := Null_Unbounded_String;
      elsif Chosen_Req /= Req_None and then Possible (Chosen_Req) and then Reply_To = Req_None then
         Voice.Say (Facility & ", " & CS & ", request " & Req_Said (Chosen_Req) & ".", Voice.Pilot);
         Msg := U ("You: request " & Req_Shown (Chosen_Req));
         Reply_To := Chosen_Req;
         Reply_Wait := 5.0;
         Chosen_Req := Req_None;
      else
         Msg := U ("Nothing to read back. Tab picks a request");
      end if;
   end Talk;

   procedure Next_Request is
      R : Request := Chosen_Req;
   begin
      if not Active then
         return;
      end if;
      for K in 1 .. Request'Pos (Request'Last) + 1 loop
         R := (if R = Request'Last then Request'First else Request'Succ (R));
         exit when R /= Req_None and then Possible (R);
      end loop;
      Chosen_Req := (if Possible (R) then R else Req_None);
      Msg := U (if Chosen_Req = Req_None then "No request fits now"
                else "Request " & Req_Shown (Chosen_Req) & ": Enter sends it, Tab the next");
   end Next_Request;

   ------------------------------------------------------------------
   --  the controller: clearances, hand-offs and corrections
   ------------------------------------------------------------------
   --  waiting for a read-back: ask for it (twice), then give up; True when it has just asked
   function Asked_Read_Back (Dt : Real) return Boolean is
   begin
      if Length (Pending_RB) > 0 and then not Voice.Busy then
         RB_Wait := RB_Wait + Dt;
         if RB_Wait > 15.0 and then Since_Call > 8.0 then
            if RB_Asked < 2 then
               RB_Asked := RB_Asked + 1;
               Missed_RB := Missed_RB + 1;
               RB_Wait := 0.0;
               Since_Call := 0.0;
               Msg := U ("ATC waits for your read-back: Enter");
               Voice.Say (CS & ", read back.");
               return True;
            end if;
            Pending_RB := Null_Unbounded_String;
            if Clear_On_RB then                  --  never mind: do not block the taxiway
               Clear_On_RB := False;
               Ground_Control.Clear_Next;
            end if;
         end if;
      end if;
      return False;
   end Asked_Read_Back;

   --  Taxiing, out and in: what the ground controller says to what happens
   procedure Taxi_Control (P : Aircraft.State; Dt : Real) is
      Out_Bound : constant Boolean := Phase = Taxi_Out;
      Ev : Ground_Control.Event;
   begin
      if Out_Bound and then not Taxi_Cleared then
         if P.GS_Kt > 4.0 and then not Told_Wait then
            Told_Wait := True;
            Call ("Hold position: you are not cleared to taxi yet", CS & ", hold position.");
         end if;
         return;
      elsif Since_Call < 3.0 or else Voice.Busy then
         Ground_Control.Update (Dt, P);          --  the events wait for a free radio
         return;
      end if;
      Ground_Control.Update (Dt, P);
      Ev := Ground_Control.Take_Event;
      declare
         Rw : constant String := Ground_Control.Next_Runway;
      begin
         case Ev is
            when Ground_Control.None =>
               null;
            when Ground_Control.Near_Crossing =>
               Call ("Cross runway " & Rw & ", " & Wind_Shown,
                     CS & ", cross runway " & Spell_Runways (Rw) & ".",
                     "Crossing runway " & Spell_Runways (Rw));
               Clear_On_RB := True;
            when Ground_Control.Near_Hold =>
               Call (Place (Dep) & " tower: line up and wait, runway " & Rw,
                     CS & ", " & Place (Dep) & " tower, runway " & Spell (Rw) & ", line up and wait.",
                     "Runway " & Spell (Rw) & ", line up and wait");
               Clear_On_RB := True;
            when Ground_Control.Incursion =>
               Ground_Control.Clear_Next;        --  too late to stop: get off it again
               Call ("RUNWAY INCURSION: you entered runway " & Rw & " without a clearance",
                     CS & ", you have entered runway " & Spell_Runways (Rw) & " without a clearance. "
                     & (if Out_Bound and then (for all C of Rw => C /= '/') then "Line up and wait."
                        else "Vacate it without delay."));
            when Ground_Control.Off_Route =>
               if Ground_Control.New_Route (P) then
                  Taxi_Route ("New route: " & (if Out_Bound then "runway " & To_String (Dep_Rwy) else "to the apron"),
                              "you have left the route. Continue to "
                              & (if Out_Bound then "runway " & Spell (To_String (Dep_Rwy)) else "the apron"),
                              "Continue to " & (if Out_Bound then "runway " & Spell (To_String (Dep_Rwy)) else "the apron"));
               end if;
            when Ground_Control.Too_Fast =>
               Msg := U ("Too fast: taxi at 30 kt at most, 10 in the turns");
            when Ground_Control.Lined_Up =>
               Phase := Ground;                  --  the take-off clearance comes next
               Clearance_Read := True;
               Ground_Control.Stop;
            when Ground_Control.Parked =>
               Ground_Control.Stop;
               Msg := U ("Parked at " & Place (Dest) & ". Set the parking brake: the flight is over");
         end case;
      end;
   end Taxi_Control;

   procedure Controller (P : Aircraft.State; Dt : Real) is
      Alt_P : constant Real := P.Alt / 0.3048;
      Steer : constant Real := Steer_Heading;
      Turn  : constant Real := Wrap180 (Steer - P.Heading);
      Side  : constant String := (if Turn < 0.0 then "left" else "right");
      VS    : constant Real := -P.V_NED.Z * 196.85;
   begin
      Since_Call := Since_Call + Dt;
      if Asked_Read_Back (Dt) then
         return;
      end if;
      --  the answer to a request, a few seconds after it
      if Reply_To /= Req_None then
         Reply_Wait := Reply_Wait - Dt;
         if Reply_Wait <= 0.0 and then Since_Call > 3.0 then
            declare
               R : constant Request := Reply_To;
            begin
               Reply_To := Req_None;
               Answer (R, P);
               return;
            end;
         end if;
      end if;
      if Chosen_Req /= Req_None and then not Possible (Chosen_Req) then
         Chosen_Req := Req_None;
      end if;
      --  the destination below minimums: tell, wait for a decision, else divert
      if Decision_Pending then
         if not Decision_Said and then Length (Pending_RB) = 0 and then Since_Call > 6.0 and then not Voice.Busy then
            Decision_Said := True;
            Decision_Wait := 0.0;
            Call (Place (Dest) & " below minimums: " & Vis_Shown (Dest_Wx.Visibility_M) & ", "
                  & Ceiling_Shown (Ceiling_Ft (Dest_Wx))
                  & ". Say intentions (Tab: divert to "
                  & (if Alternate /= 0 then To_String (Airports.All_Airports (Alternate).Ident) else "?")
                  & " or approach anyway)",
                  CS & ", " & Place (Dest) & " weather is below minimums, visibility " & Vis_Said (Dest_Wx.Visibility_M)
                  & ", " & Ceiling_Said (Ceiling_Ft (Dest_Wx)) & ". Say intentions.");
            return;
         elsif Decision_Said and then Reply_To = Req_None and then not Voice.Busy then
            Decision_Wait := Decision_Wait + Dt;
            if Decision_Wait > 45.0 then
               Divert;
               return;
            end if;
         end if;
      end if;
      if Phase = Taxi_Out then
         Taxi_Control (P, Dt);
         if Chosen_Req = Req_None and then Reply_To = Req_None and then Length (Pending_RB) = 0
           and then Possible (Req_Taxi)
         then
            Chosen_Req := Req_Taxi;              --  the next thing to say: Enter sends it
         end if;
      end if;
      case Phase is
         when Taxi_Out | Ground =>
            if not Said_Clearance and then Clock > 3.0 then
               Said_Clearance := True;
               Call (Place (Dep) & " delivery: " & To_String (Prof.Callsign) & " cleared to "
                     & To_String (Dest.Ident) & " " & Via_Shown & ", runway " & To_String (Dep_Rwy) & ", climb "
                     & Alt_Shown (Initial_Ft) & ", squawk " & To_String (Squawk),
                     CS & ", " & Place (Dep) & " delivery, cleared to " & Place (Dest) & " " & Via_Said
                     & ", departure runway " & Spell (To_String (Dep_Rwy)) & ", climb " & Alt_Said (Initial_Ft)
                     & ", squawk " & Spell (To_String (Squawk)) & ".",
            "Cleared to " & Place (Dest) & " " & Via_Said & ", runway " & Spell (To_String (Dep_Rwy))
            & ", climb " & Alt_Said (Initial_Ft) & ", squawk " & Spell (To_String (Squawk)));
               Clearance_Read := False;
            elsif Phase = Ground and then Said_Clearance and then not Said_Takeoff and then Clock > 16.0 and then Since_Call > 5.0
              and then (Clearance_Read or else Clock > 45.0)
            then
               Said_Takeoff := True;
               Call (Place (Dep) & " tower: runway " & To_String (Dep_Rwy) & ", " & Wind_Shown
                     & ", cleared for take-off",
                     CS & ", " & Place (Dep) & " tower, runway " & Spell (To_String (Dep_Rwy)) & ", "
                     & Wind_Said & ", cleared for take-off.",
            "Cleared for take-off runway " & Spell (To_String (Dep_Rwy)));
            end if;
            return;

         when Climb_Out =>
            if not Said_Departure and then P.AGL > 300.0 then
               Said_Departure := True;
               Assigned := Cruise_Ft;
               Phase := Enroute;
               Call (Place (Dep) & " departure: radar contact. Climb " & Alt_Shown (Cruise_Ft) & ", direct "
                     & To_String (Pts (Target).Ident) & ", heading " & Three (Steer),
                     CS & ", " & Place (Dep) & " departure, radar contact. Climb " & Alt_Said (Cruise_Ft)
                     & ", proceed direct " & To_String (Pts (Target).Name) & ", heading "
                     & Spoken_Heading (Steer) & ".",
            "Climb " & Alt_Said (Cruise_Ft) & ", direct " & To_String (Pts (Target).Name) & ", heading " & Spoken_Heading (Steer));
               Tune_Next;
            end if;
            return;

         when Enroute =>
            --  hand-off to the area controller, who answers a little later
            if not Said_Handoff and then Remaining > 80_000.0 and then Since_Call > 15.0
              and then Geo.Distance (P.Lat, P.Lon, Dep.Lat, Dep.Lon) > 45_000.0
            then
               Said_Handoff := True;
               Handoff_Wait := 9.0;
               Call ("Contact " & Control_Name (To_String (Dep.Country)),
                     CS & ", contact " & Control_Name (To_String (Dep.Country)) & ", good day.",
            Control_Name (To_String (Dep.Country)) & ", good day");
               return;
            end if;
            if Handoff_Wait >= 0.0 then
               Handoff_Wait := Handoff_Wait - Dt;
               if Handoff_Wait < 0.0 then
                  Call (Control_Name (To_String (Dep.Country)) & ": radar contact, "
                        & (if abs (Alt_P - Assigned) < 300.0 then "maintain " else "continue climb ")
                        & Alt_Shown (Assigned),
                        CS & ", " & Control_Name (To_String (Dep.Country)) & ", radar contact, "
                        & (if abs (Alt_P - Assigned) < 300.0 then "maintain " else "continue climb ")
                        & Alt_Said (Assigned) & ".");
                  return;
               end if;
            end if;
            --  top of descent: down to the intercept altitude at the autopilot's rate
            if Remaining <= Descent_Dist (P) and then Since_Call > 6.0 then
               Start_Descent;
               return;
            end if;
            --  where to and how far, every 50 km
            declare
               Band : constant Integer := Integer (Real'Floor (Dist_To (Target) / 50_000.0));
            begin
               if Info_Band < 0 then
                  Info_Band := Band;
               elsif Band < Info_Band then
                  Info_Band := Band;
                  if Since_Call > 30.0 then
                     Call (To_String (Pts (Target).Ident) & " " & Km (Dist_To (Target)) & " km, heading " & Three (Steer),
                           CS & ", " & To_String (Pts (Target).Name) & " " & Km (Dist_To (Target))
                           & " kilometres, heading " & Spoken_Heading (Steer) & ".");
                     return;
                  end if;
               end if;
            end;

         when Approach =>
            if Cleared_App and then not Said_Landing and then Thr_Dist < (if Prof.Light then 8_000.0 else 14_000.0)
              and then Target <= N_Pts and then Pts (Target).Kind = Threshold
            then
               Said_Landing := True;
               Phase := Final;
               Call (Place (Dest) & " tower: runway " & To_String (Rwy) & ", " & Wind_Shown (Land_Wx)
                     & ", cleared to land",
                     CS & ", " & Place (Dest) & " tower, runway " & Spell (To_String (Rwy)) & ", " & Wind_Said (Land_Wx)
                     & ", cleared to land.",
            "Cleared to land runway " & Spell (To_String (Rwy)));
               return;
            end if;

         when Descent =>
            null;

         when Final =>
            if not Said_Wind and then Thr_Dist < 5_000.0 and then Since_Call > 6.0
              and then (Land_Wx.Gust_Kt > Land_Wx.Wind_Kt or else Land_Wx.Wind_Kt >= 12.0)
            then
               Said_Wind := True;
               Call ("Wind check: " & Wind_Shown (Land_Wx), CS & ", wind check, " & Wind_Said (Land_Wx) & ".");
               return;
            end if;
            if not Said_Gear and then Thr_Dist < 7_000.0 and then P.AGL < 450.0 and then P.Gear_Pos < 0.5 then
               Said_Gear := True;
               Call ("Check gear down", CS & ", check gear down.",
            "Gear down");
            end if;
            return;

         when others =>
            return;
      end case;

      --  corrections (Enroute, Descent, Approach): heading, then altitude, then speed
      if Emergency then
         return;                              --  the pilot flies as needed
      end if;
      Off_Hdg_T := (if Route_Active and then abs Turn > 20.0 and then Dist_To (Target) > 3_000.0
                      and then not (Turn > 0.0 and then P.Roll > 8.0)
                      and then not (Turn < 0.0 and then P.Roll < -8.0)
                    then Off_Hdg_T + Dt else 0.0);
      Off_Alt_T := (if abs (Alt_P - Assigned) > 400.0
                      and then Target <= N_Pts and then Pts (Target).Kind /= Threshold   --  not on the glide slope
                      and then not ((Assigned - Alt_P) * VS > 0.0 and then abs VS > 300.0)
                    then Off_Alt_T + Dt else 0.0);
      Off_Spd_T := (if not (Prof.Light or else Prof.Heli) and then Alt_P < 10_000.0 and then P.IAS_Kt > 265.0
                    then Off_Spd_T + Dt else 0.0);
      if Off_Hdg_T > 8.0 and then Since_Call > 30.0 then
         Off_Hdg_T := 0.0;
         Corrections := Corrections + 1;
         Call ("Turn " & Side & " heading " & Three (Steer),
               CS & ", turn " & Side & " heading " & Spoken_Heading (Steer) & ".",
            "Heading " & Spoken_Heading (Steer));
      elsif Off_Alt_T > 12.0 and then Since_Call > 25.0 then
         Off_Alt_T := 0.0;
         Corrections := Corrections + 1;
         Call ((if Alt_P < Assigned then "Climb" else "Descend") & " and maintain " & Alt_Shown (Assigned),
               CS & ", " & (if Alt_P < Assigned then "climb" else "descend") & " and maintain "
               & Alt_Said (Assigned) & ".",
            (if Alt_P < Assigned then "Climb" else "Descend") & " and maintain " & Alt_Said (Assigned));
      elsif Off_Spd_T > 15.0 and then Since_Call > 25.0 then
         Off_Spd_T := 0.0;
         Corrections := Corrections + 1;
         Call ("Reduce speed to 250 kt below FL100",
               CS & ", reduce speed two five zero knots.",
            "Speed two five zero knots");
      end if;
   end Controller;

   ------------------------------------------------------------------
   --  landing, go-around and the score
   ------------------------------------------------------------------
   procedure Go_Around is
   begin
      Go_Arounds := Go_Arounds + 1;
      Touched := False;
      Build_Approach;
      Phase := Descent;
      Assigned := Int_Ft;
      Call ("Go around: climb " & Alt_Shown (Int_Ft) & ", fly runway heading, then the vectors again",
            CS & ", go around. Climb " & Alt_Said (Int_Ft) & ", fly runway heading.",
            "Going around, climb " & Alt_Said (Int_Ft));
   end Go_Around;

   procedure Landing (P : Aircraft.State; Was_Ground : Boolean) is
      Along, Cross : Real;
   begin
      if not Approach_Built or else Phase not in Descent .. Final then
         return;
      end if;
      Runway_Coords (P.Lat, P.Lon, Along, Cross);
      if P.On_Ground and then not Was_Ground and then not Touched and then abs Cross < 300.0
        and then Along > -1_000.0 and then Along < 5_000.0
      then
         Touched := True;
         Td_Sink := Last_VZ * 196.85;
         Td_Cross := Cross;
         Td_Along := Along;
         Td_Time := Clock - Takeoff_T;
      elsif Touched and then not P.On_Ground and then P.AGL > 30.0 then
         Go_Around;                           --  touch and go
      elsif Touched and then P.On_Ground and then P.GS_Kt < 40.0 then
         Phase := Landed;
         declare
            Pts_Lost : Integer := 0;
         begin
            Pts_Lost := Pts_Lost + (if Td_Sink > 600.0 then 30 elsif Td_Sink > 360.0 then 15
                                    elsif Td_Sink > 240.0 then 5 else 0);
            Pts_Lost := Pts_Lost + (if abs Td_Cross > 15.0 then 20 elsif abs Td_Cross > 7.0 then 8 else 0);
            Pts_Lost := Pts_Lost + (if Td_Along < 100.0 or else Td_Along > 900.0 then 15 else 0);
            if not Emergency then
               Pts_Lost := Pts_Lost + 5 * Corrections + 10 * Go_Arounds + 3 * Missed_RB + 10 * Taxi_Incursions;
            end if;
            Score := Integer'Max (0, 100 - Pts_Lost);
         end;
         if not Prof.Heli and then Ground_Control.Start_In (Dest_I, P) then
            Taxi_Route ("Landed at " & Place (Dest) & ", score" & Score'Image
                        & "/100. Vacate the runway, taxi to the apron",
                        "welcome to " & Place (Dest) & ". Vacate the runway and taxi to the apron",
                        "Taxi to the apron");
         else
            Call ("Landed at " & Place (Dest) & ". Score" & Score'Image & "/100",
                  CS & ", welcome to " & Place (Dest) & ". Vacate the runway when able, taxi to the apron.");
         end if;
      elsif not Touched and then not P.On_Ground and then Along > 1_500.0 and then abs Cross < 1_500.0
        and then P.AGL < 300.0 and then Cleared_App
      then
         Go_Around;                           --  over the runway and not down
      end if;
   end Landing;

   procedure Update (Dt : Long_Float; P : Aircraft.State) is
      Was_Ground : constant Boolean := Cur_Ground;
   begin
      if not Active then
         return;
      end if;
      Clock := Clock + Dt;
      Cur_Lat := P.Lat;
      Cur_Lon := P.Lon;
      Cur_Alt_Ft := P.Alt / 0.3048;
      Cur_Kt := P.IAS_Kt;
      Cur_Kt_Ground := P.GS_Kt;
      Cur_Hdg := P.Heading;
      Cur_Ground := P.On_Ground;
      Cur_Target_Kt := Target_Kt (P);
      if P.Crashed then
         if Phase /= Crashed then
            Phase := Crashed;
            Msg := U ("Crashed. R starts the flight again");
         end if;
         return;
      end if;
      if Phase = Landed then
         if Ground_Control."/=" (Ground_Control.Active, Ground_Control.Off) then
            Since_Call := Since_Call + Dt;
            if not Asked_Read_Back (Dt) then
               Taxi_Control (P, Dt);
            end if;
         end if;
         return;
      end if;
      if Phase in Taxi_Out | Ground and then not P.On_Ground and then P.AGL > 5.0 then
         Taxi_Incursions := Ground_Control.Incursions + (if Phase = Taxi_Out then 1 else 0);
         Ground_Control.Stop;
         Phase := Climb_Out;
         Takeoff_T := Clock;
         Said_Clearance := True;
         Said_Takeoff := True;
      end if;
      Poll_Dest_Wx;
      if Phase = Enroute and then not Dest_Asked and then Approach_Built = False
        and then Remaining < Descent_Dist (P) + 40_000.0 and then Remaining > Descent_Dist (P) + 30_000.0
      then
         Ask_Dest_Wx;                        --  a fresh report for the descent
      end if;
      Landing (P, Was_Ground);
      if Phase /= Landed then
         Check_Points (P);
         Controller (P, Dt);
      end if;
      if not P.On_Ground then
         Last_VZ := P.V_NED.Z;
      end if;
   end Update;

   ------------------------------------------------------------------
   --  HUD
   ------------------------------------------------------------------
   function Good return Boolean is
     (Active and then Phase in Enroute .. Final
      and then abs (Cur_Alt_Ft - Assigned) < 300.0
      and then (not Route_Active or else abs Wrap180 (Steer_Heading - Cur_Hdg) < 15.0));

   function Status (Line : Positive) return String is
      Head : constant String :=
        To_String (Prof.Callsign) & "  " & To_String (Dep.Ident) & " - " & To_String (Dest.Ident) & " "
        & Place (Dest) & ": ";
   begin
      if not Active then
         return "";
      end if;
      case Line is
         when 1 =>
            return Head &
              (case Phase is
                  when Taxi_Out  => (if Taxi_Cleared then "taxi to runway " & To_String (Dep_Rwy)
                                     else "on the apron, " & (if Said_Clearance then "ask for taxi" else "wait for the clearance")),
                  when Ground    => (if Said_Takeoff then "cleared for take-off, runway " & To_String (Dep_Rwy)
                                     else "on runway " & To_String (Dep_Rwy) & ", wait for the clearance"),
                  when Climb_Out => "take-off",
                  when Enroute   => (if abs (Cur_Alt_Ft - Cruise_Ft) < 300.0 then "cruise" else "climb"),
                  when Descent   => "descent",
                  when Approach  => (if Cleared_App then (if Has_ILS then "ILS" else "visual") & " approach runway "
                                     & To_String (Rwy) else "vectors"),
                  when Final     => "final, runway " & To_String (Rwy) & ", cleared to land",
                  when Landed    => "landed",
                  when Crashed   => "crashed");
         when 2 =>
            case Phase is
               when Landed =>
                  return "Touchdown " & I (Td_Sink) & " fpm ("
                    & (if Td_Sink < 240.0 then "smooth" elsif Td_Sink < 600.0 then "firm" else "hard") & "), "
                    & I (abs Td_Cross) & " m " & (if Td_Cross < 0.0 then "left" else "right") & " of the centre line, "
                    & I (Td_Along) & " m past the threshold";
               when Crashed =>
                  return "R starts the flight again, Missions > End mission stops";
               when Taxi_Out | Ground =>
                  if Phase = Taxi_Out and then Taxi_Cleared then
                     return Ground_Control.Guidance;
                  end if;
                  return "Route: " & (if N_Pts > 2 then To_String (Pts (2).Ident) & " ... " else "")
                    & To_String (Dest.Ident) & ", " & Km (Remaining) & " km at " & Alt_Shown (Cruise_Ft)
                    & "   (F4 repeats the last call)";
               when others =>
                  if Route_Active then
                     return "Next: " & To_String (Pts (Target).Ident)
                       & (if Pts (Target).Kind = Fix and then Length (Pts (Target).Name) > 0
                          then " " & To_String (Pts (Target).Name) else "")
                       & " " & Km (Dist_To (Target)) & " km, steer " & Three (Steer_Heading)
                       & " deg   (D: the autopilot follows route, altitude and speed)";
                  end if;
                  return "Runway " & To_String (Rwy) & " " & Km (Thr_Dist) & " km"
                    & (if Has_ILS then ": follow the ILS (" & Nav.Label (ILS) & ")" else ": land visually");
            end case;
         when 3 =>
            case Phase is
               when Landed =>
                  return "Flight " & I (Td_Time / 60.0) & " min," & Corrections'Image & " corrections,"
                    & Go_Arounds'Image & " go-arounds," & Missed_RB'Image & " read-backs missed.  Score"
                    & Score'Image & "/100.  R flies it again";
               when Crashed =>
                  return "";
               when Taxi_Out | Ground =>
                  if Phase = Taxi_Out and then Taxi_Cleared then
                     return (if Ground_Control.Via_Shown /= "" then "Via " & Ground_Control.Via_Shown & "   " else "")
                       & "(follow the green lights, " & I (Cur_Kt_Ground) & " kt)";
                  end if;
                  return (if Said_Clearance then "Cleared " & Alt_Shown (Initial_Ft) & ", squawk "
                          & To_String (Squawk) else "Wait for the clearance");
               when others =>
                  return "Cleared " & Alt_Shown (Assigned) & ", " & I (Real'Rounding (Cur_Target_Kt / 5.0) * 5.0)
                    & " kt      now " & I (Round100 (Cur_Alt_Ft)) & " ft, " & I (Cur_Kt) & " kt";
            end case;
         when 4 =>
            if Phase = Landed and then Ground_Control.Guidance /= "" then
               return "Taxi: " & Ground_Control.Guidance
                 & (if Ground_Control.Via_Shown /= "" then "   (via " & Ground_Control.Via_Shown & ")" else "");
            elsif Phase in Landed | Crashed then
               return "";
            elsif Dest_Wx_Valid and then Phase in Enroute .. Final then
               declare
                  W   : constant Weather.Conditions := Land_Wx;
                  Ang : constant Real := (W.Wind_From - Thr_Crs) * Deg;
                  X   : constant Real := W.Wind_Kt * Sin (Ang);
                  H   : constant Real := W.Wind_Kt * Cos (Ang);
               begin
                  return Place (Dest) & ": " & Wind_Shown (W) & ", vis " & Vis_Shown (W.Visibility_M) & ", "
                    & Ceiling_Shown (Ceiling_Ft (W))
                    & (if not Above_Minimums (W, Has_ILS or else not Approach_Built) then "  BELOW MINIMUMS" else "")
                    & (if Approach_Built and then W.Wind_Kt >= 2.0 then
                         "   runway " & To_String (Rwy) & ": crosswind " & I (abs X) & " kt from the "
                         & (if X > 0.0 then "right" else "left")
                         & (if H < -1.0 then ", TAILWIND " & I (-H) & " kt" else "")
                       else "");
               end;
            end if;
            return " ";
         when 5 =>
            if Phase = Crashed or else (Phase = Landed and then Length (Pending_RB) = 0) then
               return "";
            elsif Length (Pending_RB) > 0 then
               return "Enter: read back  (""" & To_String (Pending_RB) & """)";
            elsif Reply_To /= Req_None then
               return "Request " & Req_Shown (Reply_To) & " sent, ATC answers shortly";
            elsif Chosen_Req /= Req_None then
               return "Enter: request " & Req_Shown (Chosen_Req) & "   (Tab: the next request)";
            end if;
            for R in Req_Descent .. Request'Last loop
               if Possible (R) then
                  return "Tab: requests to ATC";
               end if;
            end loop;
            return " ";
         when others =>
            return "";
      end case;
   end Status;
   function Taxiing_Out return Boolean is (Active and then Phase = Taxi_Out);
   function Route_Name return String is
     (if Active then To_String (Dep.Ident) & "-" & To_String (Dest.Ident) else "");
   function Final_Score return Integer is (if Active and then Phase = Landed then Score else -1);

   function Map_Points return Natural is (if Active then N_Pts else 0);
   procedure Map_Pos (K : Positive; Lat, Lon : out Long_Float) is
   begin
      Lat := Pts (K).Lat;
      Lon := Pts (K).Lon;
   end Map_Pos;
   function Map_Ident (K : Positive) return String is (To_String (Pts (K).Ident));
   function Map_Target return Natural is
     (if Active and then Phase in Taxi_Out .. Final and then Target <= N_Pts then Target else 0);

end Atc_Flight;
