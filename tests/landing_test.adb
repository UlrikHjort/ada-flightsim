-- ***************************************************************************
--                     Ada Flight Simulator - Landing challenge test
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


--  The landing challenges, headless: every one has its airport, runway,
--  aircraft and weather, a clear way down the slope through the terrain, and
--  an aircraft that flies steadily from the start; the score; a landing, a
--  go-around, a crash and the best scores' file (the first argument).
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Aircraft;    use Aircraft;
with Airports;
with Autopilot;
with Geo;
with Landing_Challenge; use Landing_Challenge;
with Math3D;      use Math3D;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Net;
with Terrain;
with Weather;

procedure Landing_Test is
   Failed : Natural := 0;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "  ok    " else "  FAIL  ") & What);
      if not Ok then Failed := Failed + 1; end if;
   end Check;
   function Img (X : Real) return String is (Integer'Image (Integer (X)));
   function Has (S, Sub : String) return Boolean is (Ada.Strings.Fixed.Index (S, Sub) > 0);
   Path : constant String := Ada.Command_Line.Argument (1);
   Lat, Lon, Elev, Hdg : Real;
   Chosen : Unbounded_String;
begin
   Net.Init;
   Airports.Load ("cache");
   Airports.Register_Flat_Zones;
   if Ada.Directories.Exists (Path) then
      Ada.Directories.Delete_File (Path);
   end if;
   Set_Path (Path);

   for K in All_Challenges'Range loop
      declare
         Ch : Challenge renames All_Challenges (K);
         A  : constant Natural := Airports.Find (Ch.Airport.all);
         W  : Weather.Conditions;
         S  : State;
         C  : Controls;
         Back : constant Real := Start_Distance (Ch);
         Least : Real := 1.0E9;
         V  : constant Real := Ch.Speed_Kt * 0.514_444;
         T  : Real := 0.0;
         Calm : constant Weather.Conditions := (others => <>);
         Steady : Weather.Conditions;       --  its wind without the gusts
         Start : State;
      begin
         Put_Line ("=== " & Ch.Title.all);
         Airports.Runway_Start (A, Ch.Runway.all, 0.0, Lat, Lon, Elev, Hdg, Chosen);
         Check (To_String (Chosen) = Ch.Runway.all, Ch.Airport.all & " runway " & Ch.Runway.all);
         Weather.Parse_Metar (Ch.Metar.all, W);
         Steady.Wind_From := W.Wind_From;
         Steady.Wind_Kt := W.Wind_Kt;
         Elev := Terrain.Sample_Elevation (Lat, Lon);
         --  the terrain under the slope, 80 m to either side as well
         for I in 5 .. Integer (Back / 100.0) loop
            for Side in -1 .. 1 loop
               declare
                  La : Real := Lat;
                  Lo : Real := Lon;
                  D  : constant Real := Real (I) * 100.0;
                  X  : constant Real := Real (Side) * 80.0;
               begin
                  Geo.Offset (La, Lo, -D * Sin (Hdg * Deg) + X * Cos (Hdg * Deg),
                              -D * Cos (Hdg * Deg) - X * Sin (Hdg * Deg));
                  Least := Real'Min (Least, Elev + (D + 300.0) * 0.0524 - Terrain.Sample_Elevation (La, Lo));
               end;
            end loop;
         end loop;
         Put_Line ("  start" & Img (Back) & " m out, lowest over the terrain" & Img (Least) & " m, wind"
                   & Img (W.Wind_Kt * Cos ((W.Wind_From - Hdg) * Deg)) & " kt ahead,"
                   & Img (W.Wind_Kt * Sin ((W.Wind_From - Hdg) * Deg)) & " kt from the right");
         Check (Least > 15.0, "clear of the terrain");
         Check (W.Wind_Kt * Cos ((W.Wind_From - Hdg) * Deg) > 0.0, "no tailwind");
         --  the start as in the sim
         Load_Model ("data/aircraft/" & Ch.Aircraft_Id.all & ".acf");
         Reset (S, Lat, Lon, Elev, Hdg);
         S.Alt := Elev + Ch.Height_Ft * 0.3048;
         S.Q := From_Euler (0.0, 1.0 * Deg, Hdg * Deg);
         S.V_NED := (V * Cos (Hdg * Deg), V * Sin (Hdg * Deg), V * Sin (3.0 * Deg));
         C.Parking_Brake := False;
         C.Flaps := Natural'Max (Aircraft.Current.Flap_Notches - 1, 1);
         S.Flap_Deg := Flap_Angle (C.Flaps);
         C.Throttle := Aircraft.Current.Air_Start_Throttle;
         S.N1 := C.Throttle / 0.95;
         S.AGL := Ch.Height_Ft * 0.3048;          --  as in Sim.Place_At_Start
         Autopilot.Settle_On_Slope (S, C, Ch.Speed_Kt, Hdg, Steady);
         Start := S;
         --  hands off for 6 s in the steady wind (which has some turbulence of its own), the
         --  mean of forty flights: down the slope, at the speed, along the runway
         declare
            N    : constant := 40;
            Kt, Vs, Roll, Trk : Real := 0.0;
            Vs_T : constant Real := -Ch.Speed_Kt * 101.27 * 0.0524;
         begin
            for K in 1 .. N loop
               S := Start;
               for I in 1 .. 300 loop
                  Step (S, C, Steady, 0.02);
               end loop;
               Kt := Kt + S.IAS_Kt / Real (N);
               Vs := Vs + (Start.Alt - S.Alt) / 6.0 * (-196.85) / Real (N);
               Roll := Roll + S.Roll / Real (N);
               Trk := Trk + (Geo.Bearing (Start.Lat, Start.Lon, S.Lat, S.Lon) - Hdg) / Real (N);
            end loop;
            Put_Line ("  hands off, 6 s:" & Img (Kt) & " kt (" & Img (Ch.Speed_Kt) & "), " & Img (Vs) & " fpm (" & Img (Vs_T)
                      & "), roll" & Img (Roll) & ", track off" & Img (Trk) & " deg, throttle" & Img (100.0 * C.Throttle)
                      & " %, trim" & Img (100.0 * C.Trim));
            Check (abs (Kt - Ch.Speed_Kt) < 6.0 and then abs (Vs - Vs_T) < 350.0, "steady down the slope");
            Check (abs Roll < 6.0 and then abs Trk < 3.0, "along the runway");
         end;
         --  hands off in the gusts, from twenty starts: the bank after 2 s
         declare
            G   : State;
            Sum, Most : Real := 0.0;
         begin
            for N in 1 .. 20 loop
               G := Start;
               for I in 1 .. 100 loop
                  Step (G, C, W, 0.02);
               end loop;
               Sum := Sum + G.Roll / 20.0;
               Most := Real'Max (Most, abs G.Roll);
            end loop;
            Put_Line ("  in the gusts, 2 s: bank" & Img (Sum) & " deg on average," & Img (Most) & " at most");
            Check (abs Sum < 6.0 and then Most < 25.0, "the gusts do not throw it over");
         end;
      end;
   end loop;

   Put_Line ("=== the score");
   Check (Score ((150.0, 300.0, 1.0, 0, False), 2_000.0).Total = 100, "a perfect landing: 100");
   Check (Score ((400.0, 300.0, 1.0, 0, False), 2_000.0).Total in 75 .. 85, "firm: about 80");
   Check (Score ((150.0, 300.0, 1.0, 0, True), 2_000.0).Total = 40, "off the runway: 40 at most");
   Check (Score ((700.0, -20.0, 20.0, 3, False), 2_000.0).Total = 0, "nothing right: 0");
   Check (Score ((150.0, 150.0, 1.0, 0, False), 960.0).Total = 100, "a short runway: touch down earlier");

   Put_Line ("=== a landing");
   declare
      P : State;
      --  Sec seconds along the runway from Along, at Agl, sinking Fpm, Off m to the right
      procedure Move (Along0, Along1, Agl, Fpm, Off, Kt : Real; Ground : Boolean) is
         N : constant := 40;
      begin
         for I in 1 .. N loop
            declare
               D : constant Real := Along0 + (Along1 - Along0) * Real (I) / Real (N) - 30.0;
            begin
               P.Lat := Lat;
               P.Lon := Lon;
               Geo.Offset (P.Lat, P.Lon, D * Sin (Hdg * Deg) + Off * Cos (Hdg * Deg),
                           D * Cos (Hdg * Deg) - Off * Sin (Hdg * Deg));
               P.AGL := Agl;
               P.Alt := Elev + Agl;
               P.VS_Fpm := Fpm;
               P.GS_Kt := Kt;
               P.On_Ground := Ground;
               Update (0.1, P);
            end;
         end loop;
      end Move;
   begin
      Airports.Runway_Start (Airports.Find ("EKRN"), "29", 0.0, Lat, Lon, Elev, Hdg, Chosen);
      Start (1, Lat, Lon, Elev, Hdg);
      Check (Active and then Best (1) = -1 and then Take_Message /= "", "started, no best score yet");
      Move (-2_000.0, 200.0, 30.0, -300.0, 3.0, 65.0, False);
      Put_Line ("  | " & Status (2));
      Move (310.0, 700.0, 0.0, 0.0, 3.0, 50.0, True);
      Move (700.0, 710.0, 0.0, 0.0, 3.0, 5.0, True);
      for I in 1 .. 4 loop
         Put_Line ("  | " & Status (I));
      end loop;
      Check (Final_Score in 80 .. 95 and then Best (1) = Final_Score, "landed, scored, a best score");
      declare
         First : constant Integer := Final_Score;
      begin
         --  a go-around, then harder and with a bounce: the old best stays
         Start (1, Lat, Lon, Elev, Hdg);
         Move (310.0, 320.0, 0.0, 0.0, 3.0, 50.0, True);
         for I in 1 .. 4 loop
            Move (400.0, 900.0, 100.0, 500.0, 0.0, 70.0, False);
         end loop;
         Check (Has (Status (2), "over the runway"), "went around: on the approach again");
         Move (-2_000.0, 200.0, 10.0, -500.0, 6.0, 65.0, False);
         Move (500.0, 510.0, 0.0, 0.0, 6.0, 50.0, True);
         Move (510.0, 560.0, 1.0, -200.0, 6.0, 50.0, False);
         Move (560.0, 570.0, 0.0, 0.0, 6.0, 5.0, True);
         Put_Line ("  | " & Status (3));
         Check (Final_Score < First and then Has (Status (3), "1 bounced"), "a worse one, with a bounce");
         Set_Path (Path);                          --  read again from the file
         Check (Best (1) = First and then Best (2) = -1, "the best score is kept in the file");
         Start (1, Lat, Lon, Elev, Hdg);
         P.Crashed := True;
         Update (0.1, P);
         Check (Final_Score = 0 and then Best (1) = First, "a crash: 0");
         Stop;
         Check (not Active and then Status (1) = "", "stopped");
      end;
   end;
   if Failed = 0 then
      Put_Line ("landing_test: all passed");
   else
      Put_Line ("landing_test:" & Failed'Image & " failed");
   end if;
end Landing_Test;
