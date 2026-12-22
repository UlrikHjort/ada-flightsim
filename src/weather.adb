-- ***************************************************************************
--                      Ada Flight Simulator - Weather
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

with Ada.Strings.Fixed;      use Ada.Strings.Fixed;
with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Text_IO;
with Ada.Calendar;
with Ada.Containers.Vectors;
with Net;
with Geo;
with Airports;

package body Weather is

   Kt : constant := 0.514_444;

   function Is_Digits (S : String) return Boolean is
     (S'Length > 0 and then (for all C of S => C in '0' .. '9'));

   function Int (S : String) return Integer is (Integer'Value (S));

   procedure Parse_Metar (Raw : String; C : in out Conditions) is
      Pos   : Natural := Raw'First;
      First_Tok : Boolean := True;

      function Next_Token return String is
         S, E : Natural;
      begin
         while Pos <= Raw'Last and then Raw (Pos) in ' ' | ASCII.LF | ASCII.CR | ASCII.HT loop
            Pos := Pos + 1;
         end loop;
         S := Pos;
         while Pos <= Raw'Last and then Raw (Pos) not in ' ' | ASCII.LF | ASCII.CR | ASCII.HT loop
            Pos := Pos + 1;
         end loop;
         E := Pos - 1;
         return Raw (S .. E);
      end Next_Token;

      Vis_Whole : Real := 0.0;   --  for US "1 1/2SM"
   begin
      C.Raw_Metar := To_Unbounded_String (Trim (Raw, Ada.Strings.Both));
      C.N_Layers := 0;
      C.Layers := (others => <>);
      C.Rain := False; C.Snow := False; C.Drizzle := False;
      C.Thunder := False; C.Fog := False; C.Mist := False;
      C.Gust_Kt := 0.0;
      C.Intensity := 0;
      loop
         declare
            T : constant String := Next_Token;
            L : constant Natural := T'Length;
         begin
            exit when L = 0 or else T = "RMK" or else T = "NOSIG" or else T = "BECMG"
              or else T = "TEMPO";
            begin
               if T = "METAR" or T = "SPECI" or T = "AUTO" or T = "COR" then
                  null;
               elsif First_Tok and then L = 4 then
                  C.Station := To_Unbounded_String (T);
                  First_Tok := False;
               elsif L = 7 and then T (T'Last) = 'Z' then
                  null;   --  observation time
               elsif L >= 7 and then (Tail (T, 2) = "KT" or Tail (T, 3) = "MPS") then
                  declare
                     Unit : constant Real := (if Tail (T, 2) = "KT" then 1.0 else 1.0 / Kt);
                     Body_End : constant Natural := T'Last - (if Tail (T, 2) = "KT" then 2 else 3);
                     G : constant Natural := Index (T (T'First .. Body_End), "G");
                     Spd_End : constant Natural := (if G = 0 then Body_End else G - 1);
                  begin
                     if T (T'First .. T'First + 2) = "VRB" then
                        C.Wind_From := 0.0;
                     else
                        C.Wind_From := Real (Int (T (T'First .. T'First + 2)));
                     end if;
                     C.Wind_Kt := Real (Int (T (T'First + 3 .. Spd_End))) * Unit;
                     if G /= 0 then
                        C.Gust_Kt := Real (Int (T (G + 1 .. Body_End))) * Unit;
                     end if;
                  end;
               elsif L = 7 and then T (T'First + 3) = 'V' and then Is_Digits (T (T'First .. T'First + 2)) then
                  null;   --  variable wind sector
               elsif T = "CAVOK" then
                  C.Visibility_M := 10_000.0;
                  C.N_Layers := 0;
               elsif L >= 4 and then Is_Digits (T (T'First .. T'First + 3))
                 and then (L = 4 or else T (T'First + 4 .. T'Last) = "NDV")
               then
                  C.Visibility_M := Real (Int (T (T'First .. T'First + 3)));
                  if C.Visibility_M >= 9999.0 then
                     C.Visibility_M := 10_000.0;
                  end if;
               elsif L = 1 and then Is_Digits (T) then
                  Vis_Whole := Real (Int (T));
               elsif L >= 3 and then Tail (T, 2) = "SM" then
                  declare
                     V : constant String := T (T'First .. T'Last - 2);
                     S : constant Natural := Index (V, "/");
                     Miles : Real;
                  begin
                     if S /= 0 then
                        declare
                           Num_First : constant Positive :=
                             (if V (V'First) = 'M' then V'First + 1 else V'First);   --  "M1/4" = less than
                        begin
                           Miles := Vis_Whole + Real (Int (V (Num_First .. S - 1)))
                             / Real (Int (V (S + 1 .. V'Last)));
                        end;
                     else
                        Miles := Real (Int (V (V'First .. V'Last)));
                     end if;
                     C.Visibility_M := Miles * 1609.34;
                  end;
               elsif T (T'First) = 'R' and then Index (T, "/") > 0 and then L > 5 then
                  null;   --  runway visual range
               elsif (L >= 6 and then (T (T'First .. T'First + 2) in "FEW" | "SCT" | "BKN" | "OVC"))
                 or else (L >= 5 and then T (T'First .. T'First + 1) = "VV")
               then
                  if C.N_Layers < C.Layers'Last then
                     declare
                        VV : constant Boolean := T (T'First .. T'First + 1) = "VV";
                        H0 : constant Natural := (if VV then T'First + 2 else T'First + 3);
                        Ly : Cloud_Layer;
                     begin
                        if Is_Digits (T (H0 .. H0 + 2)) then
                           Ly.Base_M := Real (Int (T (H0 .. H0 + 2))) * 100.0 * 0.3048;
                           Ly.Cover := (if VV then Obscured
                                        elsif T (T'First .. T'First + 2) = "FEW" then Few
                                        elsif T (T'First .. T'First + 2) = "SCT" then Scattered
                                        elsif T (T'First .. T'First + 2) = "BKN" then Broken
                                        else Overcast);
                           Ly.Cb := Index (T, "CB") > 0 or else Index (T, "TCU") > 0;
                           C.N_Layers := C.N_Layers + 1;
                           C.Layers (C.N_Layers) := Ly;
                        end if;
                     end;
                  end if;
               elsif T in "NSC" | "SKC" | "CLR" | "NCD" then
                  null;
               elsif Index (T, "/") > 1 and then L <= 7
                 and then (T (T'First) in '0' .. '9' | 'M')
               then
                  declare
                     S : constant Natural := Index (T, "/");
                     function Temp (X : String) return Real is
                       (if X'Length > 0 and then X (X'First) = 'M'
                        then -Real (Int (X (X'First + 1 .. X'Last)))
                        else Real (Int (X)));
                  begin
                     C.Temp_C := Temp (T (T'First .. S - 1));
                     if S < T'Last and then T (S + 1) /= '/' then
                        C.Dewpoint_C := Temp (T (S + 1 .. T'Last));
                     end if;
                  end;
               elsif L = 5 and then T (T'First) = 'Q' and then Is_Digits (T (T'First + 1 .. T'Last)) then
                  C.QNH_HPa := Real (Int (T (T'First + 1 .. T'Last)));
               elsif L = 5 and then T (T'First) = 'A' and then Is_Digits (T (T'First + 1 .. T'Last)) then
                  C.QNH_HPa := Real (Int (T (T'First + 1 .. T'Last))) / 100.0 * 33.8639;
               else
                  --  present weather group
                  declare
                     W : constant String := T;
                  begin
                     if W (W'First) = '-' then
                        C.Intensity := -1;
                     elsif W (W'First) = '+' then
                        C.Intensity := 1;
                     end if;
                     if Index (W, "RA") > 0 then C.Rain := True; end if;
                     if Index (W, "SN") > 0 then C.Snow := True; end if;
                     if Index (W, "DZ") > 0 then C.Drizzle := True; end if;
                     if Index (W, "TS") > 0 then C.Thunder := True; end if;
                     if Index (W, "FG") > 0 then C.Fog := True; end if;
                     if Index (W, "BR") > 0 or Index (W, "HZ") > 0 then C.Mist := True; end if;
                  end;
               end if;
            exception
               when Constraint_Error => null;   --  unparseable group: ignore it
            end;
         end;
      end loop;
      C.Valid := True;
   end Parse_Metar;

   function Wind_NED (C : Conditions; AGL : Real) return Vec3 is
      H      : constant Real := Clamp (AGL, 0.0, 3000.0);
      --  log-ish profile: x1.0 at 10 m, ~x1.5 above 600 m, veering 25 deg
      Factor : constant Real := 1.0 + 0.5 * Clamp (Log (Real'Max (H, 10.0) / 10.0) / Log (60.0), 0.0, 1.0);
      Veer   : constant Real := 25.0 * Clamp (H / 600.0, 0.0, 1.0);
      Spd    : constant Real := C.Wind_Kt * Kt * Factor;
      To_Dir : constant Real := (C.Wind_From + Veer + 180.0) * Deg;
   begin
      return (Spd * Cos (To_Dir), Spd * Sin (To_Dir), 0.0);
   end Wind_NED;

   function Turbulence_Sigma (C : Conditions; AGL, Alt : Real) return Real is
      Wind  : constant Real := C.Wind_Kt * Kt;
      Spread : constant Real := Real'Max (C.Gust_Kt - C.Wind_Kt, 0.0) * Kt;
      Low   : constant Real := 1.0 - Clamp (AGL / 900.0, 0.0, 1.0);     --  boundary layer
      Sigma : Real := 0.15 + (0.10 * Wind + 0.30 * Spread) * (0.35 + 0.65 * Low);
   begin
      for I in 1 .. C.N_Layers loop
         declare
            L    : constant Cloud_Layer := C.Layers (I);
            Base : constant Real := C.Station_Elev + L.Base_M;
            Top  : constant Real := Base + (if L.Cb then 6_000.0 else 400.0);
         begin
            if Alt > Base - 100.0 and then Alt < Top then
               Sigma := Sigma + (if L.Cb then 3.0 elsif L.Cover >= Broken then 0.9 else 0.5);
            elsif L.Cb and then Alt < Base then
               Sigma := Sigma + 1.2;       --  under a CB: gusty
            end if;
         end;
      end loop;
      if C.Thunder then
         Sigma := Sigma + 1.5;
      end if;
      return Sigma;
   end Turbulence_Sigma;

   ------------------------------------------------------------------
   package Cond_Vectors is new Ada.Containers.Vectors (Positive, Conditions);

   protected State is
      procedure Set (C : Conditions);
      procedure Set_Stations (L : Cond_Vectors.Vector);
      function Get return Conditions;
      function Get_Nearest_Only return Conditions;
      function Station_Count return Natural;
      procedure Set_Pos (Lat, Lon : Real);
      procedure Get_Pos (Lat, Lon : out Real);
      procedure Set_Forced (S : String);
      function Forced return String;
      procedure Set_Fixed (Raw : String);
      function Fixed return String;
      procedure Stop;
      function Stopped return Boolean;
   private
      Cur : Conditions;
      Stations : Cond_Vectors.Vector;     --  all reports in the area, for blending
      P_Lat, P_Lon : Real := 0.0;
      Forced_Station, Fixed_Raw : Unbounded_String;
      Done : Boolean := False;
   end State;

   protected body State is
      procedure Set (C : Conditions) is begin Cur := C; end Set;
      procedure Set_Stations (L : Cond_Vectors.Vector) is begin Stations := L; end Set_Stations;
      function Get_Nearest_Only return Conditions is (Cur);
      function Station_Count return Natural is (Natural (Stations.Length));

      --  Nearest report for clouds and present weather; wind, temperature,
      --  pressure and visibility blended by inverse-distance weighting.
      function Get return Conditions is
         Base : Conditions := Cur;
         Best : Real := Real'Last;
         Sw, Su, Sv, St, Sd, Sq, Svis, Sg : Real := 0.0;
         N : Natural := 0;
      begin
         if Fixed_Raw /= Null_Unbounded_String or else Forced_Station /= Null_Unbounded_String
           or else Stations.Is_Empty
         then
            return Cur;
         end if;
         for C of Stations loop
            declare
               D : constant Real := Geo.Distance (P_Lat, P_Lon, C.Station_Lat, C.Station_Lon);
            begin
               if D < Best then
                  Best := D;
                  Base := C;
               end if;
            end;
         end loop;
         Base.Raw_Taf := (if Base.Station = Cur.Station then Cur.Raw_Taf else Null_Unbounded_String);
         if Best < 3_000.0 then
            return Base;        --  at the airport: use its report as is
         end if;
         for C of Stations loop
            declare
               D : constant Real := Real'Max (Geo.Distance (P_Lat, P_Lon, C.Station_Lat, C.Station_Lon), 1_000.0);
            begin
               if D < 150_000.0 then
                  declare
                     W : constant Real := 1.0 / (D / 1_000.0) ** 2;
                     To : constant Real := (C.Wind_From + 180.0) * Deg;
                  begin
                     Sw := Sw + W;
                     Su := Su + W * C.Wind_Kt * Sin (To);
                     Sv := Sv + W * C.Wind_Kt * Cos (To);
                     Sg := Sg + W * Real'Max (C.Gust_Kt - C.Wind_Kt, 0.0);
                     St := St + W * C.Temp_C;
                     Sd := Sd + W * C.Dewpoint_C;
                     Sq := Sq + W * C.QNH_HPa;
                     Svis := Svis + W * Log (Real'Max (C.Visibility_M, 50.0));
                     N := N + 1;
                  end;
               end if;
            end;
         end loop;
         if N >= 2 then
            Base.Wind_Kt := Sqrt (Su * Su + Sv * Sv) / Sw;
            Base.Wind_From := Atan2 (Su, Sv) / Deg + 180.0;
            if Base.Wind_From >= 360.0 then
               Base.Wind_From := Base.Wind_From - 360.0;
            end if;
            Base.Gust_Kt := (if Sg / Sw > 3.0 then Base.Wind_Kt + Sg / Sw else 0.0);
            Base.Temp_C := St / Sw;
            Base.Dewpoint_C := Sd / Sw;
            Base.QNH_HPa := Sq / Sw;
            Base.Visibility_M := Exp (Svis / Sw);
            Base.Blended := N;
         end if;
         return Base;
      end Get;

      procedure Set_Pos (Lat, Lon : Real) is
      begin
         P_Lat := Lat;
         P_Lon := Lon;
      end Set_Pos;
      procedure Get_Pos (Lat, Lon : out Real) is
      begin
         Lat := P_Lat;
         Lon := P_Lon;
      end Get_Pos;
      procedure Set_Forced (S : String) is begin Forced_Station := To_Unbounded_String (S); end Set_Forced;
      function Forced return String is (To_String (Forced_Station));
      procedure Set_Fixed (Raw : String) is begin Fixed_Raw := To_Unbounded_String (Raw); end Set_Fixed;
      function Fixed return String is (To_String (Fixed_Raw));
      procedure Stop is begin Done := True; end Stop;
      function Stopped return Boolean is (Done);
   end State;

   function Img (X : Real) return String is   --  non-negative X, 2 decimals
      Hundredths : constant Natural := Natural (X * 100.0);
      Frac : constant String := Trim (Natural'Image (100 + Hundredths mod 100), Ada.Strings.Left);
   begin
      return Trim (Natural'Image (Hundredths / 100), Ada.Strings.Left) & "." & Frac (2 .. 3);
   end Img;

   function F (X : Real) return String is
      S : constant String := Img (abs X);
   begin
      return (if X < 0.0 then "-" else "") & S;
   end F;

   procedure Refresh is
      All_Reports : Cond_Vectors.Vector;
      Lat, Lon : Real;
      C : Conditions := State.Get;
      Best_D : Real := Real'Last;
      Best_Line : Unbounded_String;
      Best_Idx : Natural := 0;
   begin
      if State.Fixed /= "" then
         Parse_Metar (State.Fixed, C);
         State.Get_Pos (C.Station_Lat, C.Station_Lon);
         State.Set (C);
         return;
      end if;
      State.Get_Pos (Lat, Lon);
      declare
         Forced : constant String := State.Forced;
         URL : constant String :=
           (if Forced /= "" then
               "https://aviationweather.gov/api/data/metar?ids=" & Forced & "&format=raw"
            else
               "https://aviationweather.gov/api/data/metar?bbox=" & F (Lat - 1.0) & "," & F (Lon - 1.6) & ","
               & F (Lat + 1.0) & "," & F (Lon + 1.6) & "&format=raw");
         Text : constant String := Net.Fetch_String (URL);
         P : Natural := Text'First;
      begin
         while P <= Text'Last loop
            declare
               E : Natural := Index (Text (P .. Text'Last), "" & ASCII.LF);
            begin
               if E = 0 then
                  E := Text'Last + 1;
               end if;
               declare
                  Line : constant String := Trim (Text (P .. E - 1), Ada.Strings.Both);
                  Tmp  : Conditions;
               begin
                  if Line'Length > 10 then
                     Parse_Metar (Line, Tmp);
                     declare
                        Idx : constant Natural := Airports.Find (To_String (Tmp.Station));
                        D : Real;
                     begin
                        if Idx /= 0 then
                           Tmp.Station_Lat := Airports.All_Airports (Idx).Lat;
                           Tmp.Station_Lon := Airports.All_Airports (Idx).Lon;
                           Tmp.Station_Elev := Airports.All_Airports (Idx).Elev_M;
                           All_Reports.Append (Tmp);
                           D := Geo.Distance (Lat, Lon, Airports.All_Airports (Idx).Lat,
                                              Airports.All_Airports (Idx).Lon);
                           if D < Best_D then
                              Best_D := D;
                              Best_Line := To_Unbounded_String (Line);
                              Best_Idx := Idx;
                           end if;
                        end if;
                     end;
                  end if;
               end;
               P := E + 1;
            end;
         end loop;
      end;
      if Best_Idx = 0 then
         return;   --  keep the previous conditions
      end if;
      Parse_Metar (To_String (Best_Line), C);
      C.Station_Lat := Airports.All_Airports (Best_Idx).Lat;
      C.Station_Lon := Airports.All_Airports (Best_Idx).Lon;
      C.Station_Elev := Airports.All_Airports (Best_Idx).Elev_M;
      declare
         Taf : constant String := Net.Fetch_String
           ("https://aviationweather.gov/api/data/taf?ids=" & To_String (C.Station) & "&format=raw");
      begin
         C.Raw_Taf := To_Unbounded_String (Trim (Taf, Ada.Strings.Both));
      end;
      if State.Fixed /= "" then
         return;                         --  a fixed report was set while this one was on its way
      end if;
      State.Set (C);
      State.Set_Stations (All_Reports);
      Ada.Text_IO.Put_Line ("Weather: " & To_String (C.Raw_Metar) & "  (" & Natural'Image (Natural (All_Reports.Length))
                            & " stations nearby)");
   end Refresh;

   task Updater is
      entry Go;
      entry Kick;
   end Updater;

   task body Updater is
      use type Ada.Calendar.Time;
      Next : Ada.Calendar.Time;
   begin
      select
         accept Go;
      or
         terminate;
      end select;
      loop
         begin
            Refresh;
         exception
            when others => null;
         end;
         Next := Ada.Calendar.Clock + 600.0;
         while Ada.Calendar.Clock < Next and then not State.Stopped loop
            select
               accept Kick;
               exit;
            or
               delay 1.0;
            end select;
         end loop;
         exit when State.Stopped;
      end loop;
   end Updater;

   ------------------------------------------------------------------
   --  Single stations on request (a flight's destination)
   ------------------------------------------------------------------
   type Station_Report is record
      Ident : Unbounded_String;
      Raw   : Unbounded_String;
      Ready : Boolean := False;
   end record;
   type Report_Array is array (1 .. 8) of Station_Report;

   protected Reports is
      procedure Want (Ident : String);
      procedure Take (Ident : out Unbounded_String; Got : out Boolean);
      procedure Put (Ident, Raw : String);
      procedure Look (Ident : String; Raw : out Unbounded_String; Ready : out Boolean);
   private
      R    : Report_Array;
      Next : Positive := 1;           --  the slot to reuse next
   end Reports;

   protected body Reports is
      procedure Want (Ident : String) is
      begin
         for X of R loop
            if To_String (X.Ident) = Ident then
               X.Ready := False;       --  fetch again
               return;
            end if;
         end loop;
         R (Next) := (To_Unbounded_String (Ident), Null_Unbounded_String, False);
         Next := (if Next = R'Last then R'First else Next + 1);
      end Want;

      procedure Take (Ident : out Unbounded_String; Got : out Boolean) is
      begin
         for X of R loop
            if Length (X.Ident) > 0 and then not X.Ready then
               Ident := X.Ident;
               Got := True;
               return;
            end if;
         end loop;
         Got := False;
      end Take;

      procedure Put (Ident, Raw : String) is
      begin
         for X of R loop
            if To_String (X.Ident) = Ident then
               X.Raw := To_Unbounded_String (Raw);
               X.Ready := True;
            end if;
         end loop;
      end Put;

      procedure Look (Ident : String; Raw : out Unbounded_String; Ready : out Boolean) is
      begin
         for X of R loop
            if To_String (X.Ident) = Ident then
               Raw := X.Raw;
               Ready := X.Ready;
               return;
            end if;
         end loop;
         Raw := Null_Unbounded_String;
         Ready := False;
      end Look;
   end Reports;

   task Report_Fetcher is
      entry Wake;
   end Report_Fetcher;

   --  woken by Request_Report; fetches what is wanted, then waits again
   task body Report_Fetcher is
      Id  : Unbounded_String;
      Got : Boolean;
   begin
      loop
         select
            accept Wake;
         or
            terminate;
         end select;
         loop
            Reports.Take (Id, Got);
            exit when not Got or else State.Stopped;
            declare
               Ident : constant String := To_String (Id);
               Raw   : Unbounded_String;
            begin
               if State.Fixed /= "" then
                  Raw := To_Unbounded_String (State.Fixed);
               else
                  declare
                     Text : constant String :=
                       Net.Fetch_String ("https://aviationweather.gov/api/data/metar?ids=" & Ident & "&format=raw");
                     E : Natural := Index (Text, "" & ASCII.LF);
                  begin
                     if E = 0 then
                        E := Text'Last + 1;
                     end if;
                     Raw := To_Unbounded_String (Trim (Text (Text'First .. E - 1), Ada.Strings.Both));
                  end;
               end if;
               Reports.Put (Ident, To_String (Raw));
            exception
               when others =>
                  Reports.Put (Ident, "");
            end;
         end loop;
      end loop;
   end Report_Fetcher;

   procedure Request_Report (Ident : String) is
   begin
      Reports.Want (To_Upper (Trim (Ident, Ada.Strings.Both)));
      select
         Report_Fetcher.Wake;
      or
         delay 0.01;              --  busy fetching: it takes this one next
      end select;
   end Request_Report;

   procedure Report (Ident : String; Raw : out Unbounded_String; Ready : out Boolean) is
   begin
      Reports.Look (To_Upper (Trim (Ident, Ada.Strings.Both)), Raw, Ready);
   end Report;

   Started : Boolean := False;

   procedure Start is
   begin
      if not Started then
         Started := True;
         Updater.Go;
      end if;
   end Start;

   procedure Set_Position (Lat, Lon : Real) is
      Old_Lat, Old_Lon : Real;
   begin
      State.Get_Pos (Old_Lat, Old_Lon);
      State.Set_Pos (Lat, Lon);
      --  moved far from the reporting station: refresh early
      if Started and then State.Get.Valid
        and then Geo.Distance (Lat, Lon, State.Get.Station_Lat, State.Get.Station_Lon) > 60_000.0
        and then Geo.Distance (Lat, Lon, Old_Lat, Old_Lon) > 1.0
      then
         select
            Updater.Kick;
         else
            null;
         end select;
      end if;
   end Set_Position;

   procedure Set_Station (Ident : String) is
   begin
      State.Set_Forced (To_Upper (Trim (Ident, Ada.Strings.Both)));
   end Set_Station;

   procedure Set_Fixed_Metar (Raw : String) is
   begin
      State.Set_Fixed (Raw);
      if Raw /= "" then                  --  at once, without waiting for the updater
         declare
            C : Conditions;
         begin
            Parse_Metar (Raw, C);
            State.Get_Pos (C.Station_Lat, C.Station_Lon);
            State.Set (C);
         end;
      end if;
   end Set_Fixed_Metar;

   function Current return Conditions is (State.Get);

   procedure Refresh_Now is
   begin
      if Started then
         select
            Updater.Kick;
         or
            delay 0.5;
         end select;
      end if;
   end Refresh_Now;

   function Fixed_Metar return String is (State.Fixed);
   function Forced_Station return String is (State.Forced);

   procedure Shutdown is
   begin
      State.Stop;
   end Shutdown;
end Weather;
