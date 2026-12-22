-- ***************************************************************************
--                     Ada Flight Simulator - Taxi test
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


--  The taxiway networks of real airports from the cached map tiles: routes
--  from the apron to every runway end, and from the runways back to a stand.
--  Usage: taxi_test [ident ...]   (missing tiles are downloaded to the cache)
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Calendar; use Ada.Calendar;
with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Fixed;
with Aircraft;
with Airports;
with Atc_Flight;
with Geo;
with Ground_Control;
with Terrain;
with Weather;
with Math3D;   use Math3D;
with Net;
with Taxiways; use Taxiways;
with Vector_Tiles;

procedure Taxi_Test is
   Failed : Natural := 0;
   procedure Check (Ok : Boolean; What : String) is
   begin
      if not Ok then
         Put_Line ("  FAIL  " & What);
         Failed := Failed + 1;
      end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));

   --  across the runway's centre line
   function Strip_Distance_Now (S : Aircraft.State; Lat, Lon, Hdg : Real) return Real is
     (abs (Geo.Distance (Lat, Lon, S.Lat, S.Lon)
           * Ada.Numerics.Long_Elementary_Functions.Sin ((Geo.Bearing (Lat, Lon, S.Lat, S.Lon) - Hdg) * Deg)));

   function Sharpest_Turn (R : Route) return Real is
      Most, X, Y, A, B : Real := 0.0;
   begin
      for K in 2 .. R.Points.Last_Index - 1 loop
         Along (R, R.Points (K).D - 0.1, X, Y, A);
         Along (R, R.Points (K).D + 0.1, X, Y, B);
         B := abs (B - A);
         Most := Real'Max (Most, (if B > 180.0 then 360.0 - B else B));
      end loop;
      return Most;
   end Sharpest_Turn;

   procedure Try (Id : String) is
      Nt : Network;
      T0 : constant Time := Clock;
      Stands : Natural := 0;
   begin
      Load (Airports.Find (Id), Vector_Tiles.Cached_Tile'Access, Nt);
      for N of Nt.Nodes loop
         if N.Stand then Stands := Stands + 1; end if;
      end loop;
      Put_Line ("=== " & Id & Nt.Nodes.Length'Image & " nodes," & Nt.Edges.Length'Image & " edges," & Stands'Image
                & " stands, " & Img (Real (Clock - T0) * 1000.0) & " ms");
      Check (Stands > 0, "stands");
      for S of Nt.Strips loop
         for E in 1 .. 2 loop
            declare
               Rwy : constant String := To_String (if E = 1 then S.Le else S.He);
               R, B : Route;
               H   : Real;
            begin
               To_Runway (Nt, Rwy, 3, R, H);
               Put ("  to " & Rwy & ":" & Img (Length (R)) & " m via " & Via (R) & (if R.Backtrack then " (backtrack)" else ""));
               for St of R.Stops loop
                  Put ("; " & (if St.Departure then "hold " else "cross ") & To_String (St.Runway) & " at" & Img (St.D));
               end loop;
               New_Line;
               --  short grass strips have no taxiway (the flight starts on the runway)
               Check (Length (R) > 250.0 or else S.Len < 1_000.0, "a way to " & Rwy);
               if Length (R) > 0.0 then
                  Check (R.Stops.Last_Element.Departure, "ends holding short of " & Rwy);
                  Check (Sharpest_Turn (R) < 126.0, "no hairpin:" & Img (Sharpest_Turn (R)));
               end if;
               --  landed: 60 % down the runway, still rolling
               To_Stand (Nt, (if E = 1 then S.X1 + 0.6 * (S.X2 - S.X1) else S.X2 + 0.6 * (S.X1 - S.X2)),
                         (if E = 1 then S.Y1 + 0.6 * (S.Y2 - S.Y1) else S.Y2 + 0.6 * (S.Y1 - S.Y2)),
                         Ada.Numerics.Long_Elementary_Functions.Arctan ((if E = 1 then S.X2 - S.X1 else S.X1 - S.X2),
                                  (if E = 1 then S.Y2 - S.Y1 else S.Y1 - S.Y2)) / Deg, B);
               Put_Line ("  from " & Rwy & ":" & Img (Length (B)) & " m via " & Via (B) & "," & B.Stops.Length'Image
                         & " crossings");
               Check (Length (B) > 100.0, "a way in from " & Rwy);
            end;
         end loop;
      end loop;
   end Try;
   --  the sharpest change of direction from 15 m behind to 70 m ahead
   function Bend (R : Route; D : Real) return Real is
      X, Y, A, B, Most : Real := 0.0;
   begin
      Along (R, Real'Max (D - 15.0, 0.0), X, Y, A);
      for K in -1 .. 7 loop
         Along (R, Real'Max (D + 10.0 * Real (K), 0.0), X, Y, B);
         Most := Real'Max (Most, abs (B - A - 360.0 * Real'Floor ((B - A + 180.0) / 360.0)));
      end loop;
      return Most;
   end Bend;

   ------------------------------------------------------------------
   --  a pilot who follows the route with the real flight model, reads
   --  everything back and stops at red bars.  Ignore: does not stop there
   ------------------------------------------------------------------
   type Pilot is (Careful, Ignores_Red, Misses_Turn);
   procedure Drive (From, To, Rwy, Model : String; How : Pilot := Careful) is
      use Ada.Numerics.Long_Elementary_Functions;
      use type Ground_Control.Load_State;
      Dep  : constant Positive := Airports.Find (From);
      S    : Aircraft.State;
      C    : Aircraft.Controls;
      W    : Weather.Conditions;
      Lat, Lon, Hdg, RLat, RLon, RElev, RHdg, H, Off_Most, T, Asked : Real := 0.0;
      Chosen : Unbounded_String;
      Missed : Boolean := False;
      Dt   : constant := 0.02;
      Fastest : Real := 0.0;
      New_Routes, Stood : Natural := 0;
   begin
      Put_Line ("=== taxi " & From & " to runway " & Rwy & ", " & Model & ", " & How'Image);
      Ground_Control.Request (Dep);
      while Ground_Control.State (Dep) = Ground_Control.Waiting loop
         delay 0.02;
      end loop;
      Aircraft.Load_Model ("data/aircraft/" & Model & ".acf");
      Airports.Runway_Start (Dep, Rwy, 0.0, RLat, RLon, RElev, RHdg, Chosen);
      if not Ground_Control.Start_Out (Dep, Rwy, 3, Lat, Lon, Hdg) then
         Check (False, "a stand and a route");
         return;
      end if;
      H := Terrain.Sample_Elevation (Lat, Lon);
      Aircraft.Reset (S, Lat, Lon, H, Hdg);
      Atc_Flight.Start (Dep, Airports.Find (To), Rwy, RLat, RLon, RHdg, Model, Taxi => True);
      Aircraft.Step (S, C, W, Dt);
      while T < 1_800.0 and then Atc_Flight.Taxiing_Out and then not S.Crashed loop
         declare
            X, Y, Tx, Ty, D1, D, Off, Want, Err : Real := 0.0;
         begin
            if Ground_Control.Shown then
               declare
                  Nt : Network renames Ground_Control.Net.all;
                  R  : Route renames Ground_Control.Current_Route.all;
                  Look : constant Real := 10.0 + S.GS_Kt * 0.6;
               begin
                  To_Local (Nt, S.Lat, S.Lon, X, Y);
                  Project (R, X, Y, Ground_Control.Progress - 20.0, Ground_Control.Progress + 40.0, D, Off);
                  if T > 60.0 then
                     Off_Most := Real'Max (Off_Most, Off);
                  end if;
                  Along (R, Ground_Control.Progress + Look, Tx, Ty, D1);
                  Err := Arctan (Tx - X, Ty - Y) / Deg - S.Heading;
                  Err := Err - 360.0 * Real'Floor ((Err + 180.0) / 360.0);
                  Along (R, Ground_Control.Progress, Tx, Ty, D1);
                  Want := (if Bend (R, Ground_Control.Progress) > 25.0 then 7.0 else 20.0);
                  if How = Misses_Turn and then not Missed and then Ground_Control.Progress > 100.0 then
                     Err := 0.0;                 --  straight on, until told
                     Want := 12.0;
                     Missed := New_Routes > 0;
                  end if;
                  if How /= Ignores_Red then
                     Want := Real'Min (Want, 1.0 * Real'Max (0.0, Ground_Control.Cleared_To - Ground_Control.Progress) ** 0.65);
                  end if;
               end;
            end if;
            if Atc_Flight.Status (5)'Length > 6 and then Atc_Flight.Status (5) (1 .. 6) = "Enter:" then
               Asked := Asked + Dt;
               if Asked > 4.0 and then not (How = Ignores_Red and then Ground_Control.Next_Runway /= ""
                                            and then Ground_Control.Cleared_To - Ground_Control.Progress < 160.0)
               then
                  Asked := 0.0;
                  Atc_Flight.Talk;
               end if;
            else
               Asked := 0.0;
            end if;
            C.Parking_Brake := False;
            C.Rudder := Clamp (Err * 0.05, -1.0, 1.0);
            C.Throttle := Clamp (0.06 + (Want - S.GS_Kt) * 0.05, 0.0, (if Want < 0.5 then 0.0 else 0.5));
            C.Brake := Clamp ((S.GS_Kt - Want - 1.0) * 0.15, 0.0, 0.8);
            if Want < 0.5 then
               C.Brake := 0.6;
               Stood := Stood + 1;
            end if;
         end;
         Aircraft.Step (S, C, W, Dt);
         Atc_Flight.Update (Dt, S);
         Fastest := Real'Max (Fastest, S.GS_Kt);
         T := T + Dt;
         declare
            M : constant String := Atc_Flight.Take_Message;
         begin
            if M /= "" then
               Put_Line ("  " & Img (T) & " s  " & M);
               if Ada.Strings.Fixed.Index (M, "New route") > 0 then
                  New_Routes := New_Routes + 1;
               end if;
            end if;
         end;
      end loop;
      Put_Line ("  after" & Img (T) & " s:" & Img (S.GS_Kt) & " kt, heading" & Img (S.Heading) & " (runway" & Img (RHdg)
                & "), most off the line" & Img (Off_Most) & " m, fastest" & Img (Fastest) & " kt, incursions"
                & Ground_Control.Incursions'Image & "; " & Atc_Flight.Status (1));
      Check (not S.Crashed and then not Atc_Flight.Taxiing_Out, "lined up on the runway");
      Check (Strip_Distance_Now (S, RLat, RLon, RHdg) < 12.0, "on the centre line");
      case How is
         when Careful =>
            Check (Ground_Control.Incursions = 0 and then New_Routes = 0, "no incursion, never off the route");
            Check (Off_Most < 20.0, "on the taxiway all the way");
         when Ignores_Red =>
            Check (Ground_Control.Incursions > 0, "a runway incursion is noticed");
         when Misses_Turn =>
            Check (New_Routes > 0, "a missed turn gives a new route");
      end case;
      Atc_Flight.Stop;
   end Drive;
   --  landed on Rwy at 40 kt: vacate, taxi in and park, by the route
   procedure Drive_In (At_Id, Rwy, Model : String; Down : Real) is
      use Ada.Numerics.Long_Elementary_Functions;
      Idx : constant Positive := Airports.Find (At_Id);
      S   : Aircraft.State;
      C   : Aircraft.Controls;
      W   : Weather.Conditions;
      Lat, Lon, Elev, Hdg, T, Off_Most : Real := 0.0;
      Chosen : Unbounded_String;
      Is_Parked : Boolean := False;
      Dt  : constant := 0.02;
   begin
      Put_Line ("=== taxi in at " & At_Id & " from runway " & Rwy & ", " & Model);
      Ground_Control.Request (Idx);
      while Ground_Control."=" (Ground_Control.State (Idx), Ground_Control.Waiting) loop
         delay 0.02;
      end loop;
      Aircraft.Load_Model ("data/aircraft/" & Model & ".acf");
      Airports.Runway_Start (Idx, Rwy, 0.0, Lat, Lon, Elev, Hdg, Chosen);
      Geo.Offset (Lat, Lon, Down * Sin (Hdg * Deg), Down * Cos (Hdg * Deg));
      Aircraft.Reset (S, Lat, Lon, Terrain.Sample_Elevation (Lat, Lon), Hdg);
      S.V_NED := (20.0 * Cos (Hdg * Deg), 20.0 * Sin (Hdg * Deg), 0.0);
      Aircraft.Step (S, C, W, Dt);
      Check (Ground_Control.Start_In (Idx, S), "a route in");
      Put_Line ("  " & Img (Length (Ground_Control.Current_Route.all)) & " m via " & Ground_Control.Via_Shown
                & "; " & Ground_Control.Guidance);
      while T < 900.0 and then not Is_Parked and then not S.Crashed loop
         declare
            X, Y, Tx, Ty, D1, D, Off, Want, Err : Real := 0.0;
            Nt : Network renames Ground_Control.Net.all;
            R  : Route renames Ground_Control.Current_Route.all;
         begin
            To_Local (Nt, S.Lat, S.Lon, X, Y);
            Project (R, X, Y, Ground_Control.Progress - 20.0, Ground_Control.Progress + 40.0, D, Off);
            Off_Most := Real'Max (Off_Most, Off);
            Along (R, Ground_Control.Progress + 10.0 + S.GS_Kt * 0.6, Tx, Ty, D1);
            Err := Arctan (Tx - X, Ty - Y) / Deg - S.Heading;
            Err := Err - 360.0 * Real'Floor ((Err + 180.0) / 360.0);
            Along (R, Ground_Control.Progress, Tx, Ty, D1);
            Want := (if Bend (R, Ground_Control.Progress) > 25.0 then 7.0 else 20.0);
            Want := Real'Min (Want, Real'Max (0.0, Length (R) - 12.0 - Ground_Control.Progress) ** 0.65);
            C.Parking_Brake := False;
            C.Rudder := Clamp (Err * 0.05, -1.0, 1.0);
            C.Throttle := Clamp (0.06 + (Want - S.GS_Kt) * 0.05, 0.0, (if Want < 0.5 then 0.0 else 0.5));
            C.Brake := (if Want < 0.5 then 0.6 else Clamp ((S.GS_Kt - Want - 1.0) * 0.15, 0.0, 0.8));
         end;
         Aircraft.Step (S, C, W, Dt);
         Ground_Control.Update (Dt, S);
         case Ground_Control.Take_Event is
            when Ground_Control.Parked => Is_Parked := True;
            when Ground_Control.Near_Crossing | Ground_Control.Near_Hold =>
               Put_Line ("  crossing " & Ground_Control.Next_Runway);
               Ground_Control.Clear_Next;
            when Ground_Control.Off_Route => Check (False, "off the route at" & Img (T) & " s");
            when others => null;
         end case;
         T := T + Dt;
      end loop;
      Put_Line ("  parked after" & Img (T) & " s, most off the line" & Img (Off_Most) & " m");
      Check (Is_Parked and then not S.Crashed, "parked");
      Ground_Control.Stop;
   end Drive_In;
begin
   Net.Init;
   Airports.Load ("cache");
   Vector_Tiles.Start ("cache");
   if Ada.Command_Line.Argument_Count > 0 then
      for K in 1 .. Ada.Command_Line.Argument_Count loop
         Try (Ada.Command_Line.Argument (K));
      end loop;
   else
      Try ("EKCH");
      Try ("ESDF");
      Airports.Register_Flat_Zones;
      Drive ("EKCH", "ESDF", "22R", "b737");
      Drive ("EKRN", "ESMS", "11", "c172");
      Drive ("EKCH", "ESDF", "22R", "b737", Ignores_Red);
      Drive ("EKCH", "ESDF", "04R", "b737", Misses_Turn);
      Drive ("EKCH", "ESDF", "04L", "b747");
      Drive ("ESDF", "EKRN", "19", "gripen");
      Drive_In ("ESDF", "19", "b737", 900.0);
      Drive_In ("EKCH", "22L", "b737", 1_800.0);
      Drive_In ("EKRN", "29", "c172", 500.0);
   end if;
   Put_Line (if Failed = 0 then "taxi_test: all passed" else "taxi_test:" & Failed'Image & " failed");
   Vector_Tiles.Shutdown;
end Taxi_Test;
