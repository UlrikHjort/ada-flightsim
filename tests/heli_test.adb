-- ***************************************************************************
--                     Ada Flight Simulator - Helicopter mission test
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


--  The helicopter missions, flown by a simple pilot with the real flight model
--  in the mission's own wind and gusts; raised decks; a crash; the best
--  scores' file (the first argument).
with Ada.Command_Line;
with Ada.Directories;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;   use Ada.Text_IO;
with Aircraft;      use Aircraft;
with Airports;
with Geo;
with Heli_Missions; use Heli_Missions;
with Math3D;        use Math3D;
with Net;
with Terrain;
with Weather;

procedure Heli_Test is
   Failed : Natural := 0;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));

   Path : constant String := Ada.Command_Line.Argument (1);
   Dt   : constant := 0.02;
   S    : State;
   C    : Controls;
   W    : Weather.Conditions;
   Coll_I : Real := 0.5;
   Vn_I, Ve_I : Real := 0.0;

   --  fly to Lat, Lon at height Agl above what is below (Alt_Min: at least this altitude)
   procedure Fly (Lat, Lon, Alt_Want, Top_Speed : Real) is
      D   : constant Real := Geo.Distance (S.Lat, S.Lon, Lat, Lon);
      B   : constant Real := Geo.Bearing (S.Lat, S.Lon, Lat, Lon) * Deg;
      V   : constant Real := Real'Min (Top_Speed, 0.16 * D);
      En  : constant Real := V * Cos (B) - S.V_NED.X;
      Ee  : constant Real := V * Sin (B) - S.V_NED.Y;
      H   : constant Real := S.Heading * Deg;
      Fwd, Rgt, Yaw, Vz : Real;
   begin
      Vn_I := Clamp (Vn_I + 0.10 * En * Dt, -8.0, 8.0);
      Ve_I := Clamp (Ve_I + 0.10 * Ee * Dt, -8.0, 8.0);
      Fwd := (2.2 * En + Vn_I) * Cos (H) + (2.2 * Ee + Ve_I) * Sin (H);           --  deg of tilt
      Rgt := -(2.2 * En + Vn_I) * Sin (H) + (2.2 * Ee + Ve_I) * Cos (H);
      C.Elevator := Clamp (-Fwd, -14.0, 12.0) / 20.0;
      C.Aileron := Clamp (Rgt, -14.0, 14.0) / 30.0;
      Yaw := (if D > 60.0 then B / Deg - S.Heading else 0.0);
      Yaw := Yaw - 360.0 * Real'Floor ((Yaw + 180.0) / 360.0);
      C.Rudder := Clamp (0.03 * Yaw, -0.6, 0.6);
      Vz := Clamp (0.35 * (Alt_Want - S.Alt), -3.0, 5.0);
      if S.GS_Kt < 25.0 then
         Vz := Real'Max (Vz, -2.0);                   --  not into the vortex ring
      end if;
      if abs (Alt_Want - S.Alt) < 4.0 or else S.AGL < 6.0 then
         Vz := Clamp (Vz, -0.7, 1.5);
      end if;
      Coll_I := Clamp (Coll_I + 0.05 * (Vz + S.V_NED.Z) * Dt, 0.1, 1.0);
      C.Throttle := Clamp (Coll_I + 0.10 * (Vz + S.V_NED.Z), 0.0, 1.0);
   end Fly;

   procedure Try (K : Positive; Limit : Real) is
      M   : Mission renames All_Missions (K);
      Lat, Lon, Elev, Hdg, T : Real := 0.0;
      Chosen : Unbounded_String;
      Base   : Real;
   begin
      Put_Line ("=== " & M.Title.all);
      Load_Model ("data/aircraft/heli.acf");
      Airports.Runway_Start (Airports.Find (M.Airport.all), "", 250.0, Lat, Lon, Elev, Hdg, Chosen);
      Weather.Parse_Metar (M.Metar.all, W);
      Reset (S, Lat, Lon, 0.0, Hdg);
      C := (others => <>);
      C.Parking_Brake := False;
      Coll_I := 0.5;
      Vn_I := 0.0;
      Ve_I := 0.0;
      Heli_Missions.Start (K, Lat, Lon);
      Put_Line ("  | " & Take_Message);
      --  without a window no terrain is loaded and the ground is flat at 0 m:
      --  the real ground at the places, as wide decks
      for Stp of M.Steps.all loop
         Add_Deck (Stp.Lat, Stp.Lon, 400.0, Terrain.Sample_Elevation (Stp.Lat, Stp.Lon));
      end loop;
      while Step_Now /= 0 and then T < Limit loop
         declare
            Stp  : Heli_Missions.Step renames M.Steps (Step_Now);
            D    : constant Real := Geo.Distance (S.Lat, S.Lon, Stp.Lat, Stp.Lon);
            Surf : constant Real := Terrain.Sample_Elevation (Stp.Lat, Stp.Lon) + Stp.Deck;
         begin
            Base := (if D > (if Stp.Kind = Drop then 1_200.0 else 400.0) then Real'Max (Surf, S.Ground_Elev) + 110.0
                     elsif D > 40.0 then Surf + 30.0
                     else (case Stp.Kind is
                              when Land => (if D < 5.0 or else S.Alt < Surf + 6.0 then Surf - 3.0 else Surf + 15.0),
                              when Winch => Surf + 18.0, when Dip => Surf + 6.5, when Drop => Surf + 30.0));
            if Stp.Kind = Land and then S.On_Ground and then D < Stp.Radius then
               C := (Throttle => 0.0, others => <>);
               Coll_I := 0.45;
               Vn_I := 0.0;
               Ve_I := 0.0;
            else
               Fly (Stp.Lat, Stp.Lon, Base + Gear_Height, 48.0);
            end if;
            if Stp.Kind = Drop and then S.AGL < 60.0 then
               declare                                  --  as on the hover display
                  A, R, Ta, Tr, Td : Real;
               begin
                  Water_Offset (S, A, R);
                  Target_Offset (Ta, Tr, Td);
                  if Td < 200.0 and then abs (A - Ta) < 6.0 and then abs (R - Tr) < 12.0 then
                     Act (S);
                  end if;
               end;
            end if;
         end;
         Aircraft.Step (S, C, W, Dt);
         Update (Dt, S, C.Throttle);
         T := T + Dt;
         declare
            Text : constant String := Take_Message;
         begin
            if Text /= "" then
               Put_Line ("  |" & Img (T) & " s  " & Text);
            end if;
         end;
         if Step_Now /= 0 and then Integer (T / Dt) mod 6_000 = 0 then
            Put_Line ("  |" & Img (T) & " s  " & Status (2) & " / " & Status (3));
         end if;
      end loop;
      for I in 1 .. 4 loop
         Put_Line ("  | " & Status (I));
      end loop;
      Check (Step_Now = 0 and then not S.Crashed, "flown to the end");
      Check (Final_Score >= 60, "a fair score:" & Final_Score'Image);
      Check (Best (K) = Final_Score, "kept as the best");
      if M.Steps (M.Steps'Last).Deck > 0.0 then
         Check (S.On_Ground and then S.Alt > Terrain.Sample_Elevation (S.Lat, S.Lon) + M.Steps (M.Steps'Last).Deck,
                "standing on the deck");
      end if;
      Stop;
      Check (Payload_Kg = 0.0 and then not Active, "ended, nothing on board");
   end Try;
begin
   Net.Init;
   Airports.Load ("cache");
   Airports.Register_Flat_Zones;
   if Ada.Directories.Exists (Path) then
      Ada.Directories.Delete_File (Path);
   end if;
   Set_Path (Path);
   for K in All_Missions'Range loop
      Check (Best (K) = -1, "not flown yet");
      Try (K, 2_400.0);
   end loop;
   Put_Line ("=== the rest");
   Heli_Missions.Start (3, 56.3265, 15.1852);
   S := (others => <>);
   S.Lat := 56.3265;
   S.Lon := 15.1852;
   S.AGL := 5.0;
   S.On_Ground := False;
   for I in 1 .. 600 loop
      Update (Dt, S, 0.5);
   end loop;
   Check (Step_Now = 2 and then Carrying and then Payload_Kg > 0.0, "the bucket fills over the lake");
   Act (S);
   Check (Carrying and then Step_Now = 2 and then Fire = 1.0, "Enter far from the fire keeps the water");
   Stop;
   declare
      First : constant Integer := Best (1);
   begin
      Set_Path (Path);                                   --  read again
      Check (Best (1) = First and then First > 0, "the best score comes back from the file");
      Heli_Missions.Start (1, 55.58, 12.13);
      S.Crashed := True;
      Update (Dt, S, 0.0);
      Check (Final_Score = 0 and then Best (1) = First, "a crash: 0, the best stays");
      Stop;
   end;
   Put_Line (if Failed = 0 then "heli_test: all passed" else "heli_test:" & Failed'Image & " failed");
end Heli_Test;
