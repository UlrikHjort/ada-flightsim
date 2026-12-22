-- ***************************************************************************
--                        Ada Flight Simulator - Sim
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

with Ada.Real_Time;
with Ada.Text_IO;  use Ada.Text_IO;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Exceptions;
with Ada.Calendar;
with Aircraft; use type Aircraft.Engine_Kind;
with Gdk.Types.Keysyms; use Gdk.Types.Keysyms;
with GL;           use GL;
with Interfaces.C; use type Interfaces.C.unsigned;
with System;
use type Gdk.Types.Gdk_Key_Type;
with Geo;
with Ground_Control;
with Heli_Missions;
with Heli_Scene;
with Taxi_Lights;
with Net;
with Airports;
with Terrain;
with Scenery;
with Sky;
with Plane_Model;
with Precip;
with Ada.Numerics.Float_Random;
with Nav;
with Vector_Tiles;
with HUD_Layer;
with Joystick;
with Sound;
with Capture;
with Traffic;
with Formation;
with Atc_Flight;
with Atc_Traffic;
with Voice;
with Autopilot;
with Movers;
with Sea_Life;
with Activity;
with Failures;
with Logbook;
with Landing_Challenge;
with Vehicle_Models;
with Render_Ctx;   use Render_Ctx;

package body Sim is

   Cfg : Config;
   Width, Height : Integer := 1;

   Start_Lat, Start_Lon, Start_Elev, Start_Hdg : Real := 0.0;
   Start_Rwy : Unbounded_String;         --  the runway of the start

   --  held keys
   K_Up, K_Down, K_Left, K_Right, K_Rud_L, K_Rud_R : Boolean := False;
   K_Thr_Up, K_Thr_Dn, K_Brake, K_Trim_Up, K_Trim_Dn : Boolean := False;
   K_Orb_L, K_Orb_R, K_Orb_U, K_Orb_D, K_Zoom_In, K_Zoom_Out : Boolean := False;

   K_Look_L, K_Look_R : Boolean := False;
   Key_Elev, Key_Ail, Key_Rud : Real := 0.0;   --  keyboard contributions
   Prev_Joy_Thr : Real := -1.0;
   Keep_Throttle : Boolean := False;
   Pilot_Stick  : Real := 0.0;      --  the pilot's own stick deflection (for autopilot disconnect)
   Look_Yaw, Look_Pitch : Real := 0.0;         --  cockpit head direction, deg
   Last_Dt    : Real := 0.0;
   Clock_Real   : Boolean := True;   --  follow the computer clock (plus Clock_Offset)
   Clock_Offset : Real := 0.0;       --  seconds
   Clock_Fixed  : Real := 0.0;       --  J2000 seconds when not following the computer clock
   Orbit_Az   : Real := 0.0;     --  deg relative to aircraft heading (0 = behind)
   Orbit_El   : Real := 12.0;
   Orbit_Dist : Real := 22.0;
   Chase_Yaw  : Real := 0.0;
   Prop_Angle : Real := 0.0;

   Last_Us    : Long_Long_Integer := 0;
   Load_Time  : Real := 0.0;
   Fps_Acc    : Real := 0.0;
   Fps_Frames : Natural := 0;

   Gen : Ada.Numerics.Float_Random.Generator;
   Lightning : Real := 0.0;           --  current flash brightness
   Next_Strike : Real := 5.0;         --  seconds

   Flash_Text : Unbounded_String;
   Flash_Time : Real := 0.0;

   procedure Flash (Text : String) is
   begin
      Flash_Text := To_Unbounded_String (Text);
      Flash_Time := 4.0;
   end Flash;

   function Message return String is (if Flash_Time > 0.0 then To_String (Flash_Text) else "");

   Reset_Armed : Real := 0.0;          --  seconds left to confirm a reset with R

   procedure Toggle_Landing_Light is
   begin
      Landing_Light := not Landing_Light;
      Flash (if Landing_Light then "Landing light on" else "Landing light off");
   end Toggle_Landing_Light;

   procedure Toggle_Gear is
   begin
      if not Aircraft.Current.Retract then
         Flash ("This aircraft has fixed landing gear");
      elsif Ctl.Gear_Down and then Plane.On_Ground then
         Flash ("Gear stays down while on the ground");
      elsif Plane.Hyd_Failed then
         if Plane.Gear_Pos < 0.99 then
            Ctl.Gear_Down := True;
            Failures.Alternate_Gear (Plane);
         else
            Flash ("No hydraulics: the gear stays down");
         end if;
      else
         Ctl.Gear_Down := not Ctl.Gear_Down;
         Flash (if Ctl.Gear_Down then "Gear down" else "Gear up");
      end if;
   end Toggle_Gear;

   procedure Shift_Clock (Seconds : Real) is
   begin
      if Clock_Real then
         Clock_Offset := Clock_Offset + Seconds;
      else
         Clock_Fixed := Clock_Fixed + Seconds;
      end if;
   end Shift_Clock;

   procedure Place_At_Start is
      H : Real;
      Known : Boolean;
   begin
      Terrain.Height_At (Start_Lat, Start_Lon, H, Known);
      if not Known then
         H := Start_Elev;
      end if;
      Logbook.Interrupt ("new start");
      Aircraft.Reset (Plane, Start_Lat, Start_Lon, H, Start_Hdg);
      Failures.Restart;                    --  all well again; what was armed is armed again
      Autopilot.Disengage;
      Autopilot.AT_Engaged := False;
      Ctl := (others => <>);
      Ctl.Parking_Brake := True;
      Prev_Joy_Thr := -1.0;
      Keep_Throttle := Cfg.Air_Ft > 0.0 and then Cfg.Final_Kt > 0.0;
      Ctl.Gear_Down := True;
      Ctl.Flaps := Aircraft.Current.Takeoff_Flaps;
      Plane.Flap_Deg := Aircraft.Flap_Angle (Ctl.Flaps);
      if Cfg.Air_Ft > 0.0 then
         --  airborne start: 3 km behind the threshold (more for fast aircraft), on the centreline
         declare
            M   : Aircraft.Model renames Aircraft.Current;
            Lat : Real := Start_Lat;
            Lon : Real := Start_Lon;
            Final : constant Boolean := Cfg.Final_Kt > 0.0;
            V   : constant Real := (if Final then Cfg.Final_Kt else M.Air_Start_Kt) * 0.514_444;
            Back : constant Real := (if Final then Cfg.Air_Ft * 0.3048 / Tan (3.0 * Deg) - 300.0
                                     else Real'Max (3000.0, V * 30.0));
         begin
            if not Cfg.Use_Pos then
               Geo.Offset (Lat, Lon, -Back * Sin (Start_Hdg * Deg), -Back * Cos (Start_Hdg * Deg));
            end if;
            Plane.Lat := Lat;
            Plane.Lon := Lon;
            Plane.Alt := H + Cfg.Air_Ft * 0.3048;
            Plane.V_NED := (V * Cos (Start_Hdg * Deg), V * Sin (Start_Hdg * Deg), 0.0);
            Plane.Q := From_Euler (0.0, 2.5 * Deg, Start_Hdg * Deg);
            Ctl.Parking_Brake := False;
            Ctl.Throttle := M.Air_Start_Throttle;
            Plane.N1 := Ctl.Throttle / 0.95;
            if Final then                  --  gear and flaps out, going down the slope
               Plane.V_NED.Z := V * Sin (3.0 * Deg);
               Ctl.Flaps := Natural'Max (M.Flap_Notches - 1, Natural'Min (1, M.Flap_Notches));
               Plane.Flap_Deg := Aircraft.Flap_Angle (Ctl.Flaps);
               if not M.FBW then
                  Ctl.Trim := -0.03;
               end if;
               Plane.AGL := Cfg.Air_Ft * 0.3048;        --  the wind up here is not the wind at the surface
               Autopilot.Settle_On_Slope (Plane, Ctl, Cfg.Final_Kt, Start_Hdg, Wx);
            elsif M.Retract then
               Ctl.Gear_Down := False;
               Plane.Gear_Pos := 0.0;
            end if;
            if not M.FBW and then not Final then
               Ctl.Trim := -0.03;
            end if;
         end;
      end if;
      Chase_Yaw := Start_Hdg;
   end Place_At_Start;

   --  Choose the start point at airport Idx (runway "" = most into the wind)
   procedure Choose_Start (Idx : Positive; Runway : String) is
      A : constant Airports.Airport := Airports.All_Airports (Idx);
      Chosen : Unbounded_String;
   begin
      Airports.Runway_Start (Idx, Runway, Wx.Wind_From, Start_Lat, Start_Lon, Start_Elev, Start_Hdg, Chosen);
      Start_Rwy := Chosen;
      Start_Info := To_Unbounded_String
        (To_String (A.Ident) & " " & To_String (A.Name)
         & (if Length (Chosen) > 0 then "  runway " & To_String (Chosen) else ""));
      Put_Line ("Start: " & To_String (Start_Info));
   end Choose_Start;

   procedure Init (C : Config) is
      Idx : Natural;
      Cache : constant String := To_String (C.Cache_Dir);
   begin
      Cfg := C;
      Clock_Offset := C.Time_Offset_H * 3600.0;
      Aircraft.Load_Model (To_String (C.Data_Dir) & "/aircraft/" & To_String (C.Aircraft_Id) & ".acf");
      View := C.Start_View;
      Shot_Mode := Length (C.Shot_Path) > 0;
      if C.Orbit_Set then
         if C.Start_View /= Formation_View then
            View := Orbit;
         end if;
         Orbit_Az := C.Orbit_Az;
         Orbit_El := C.Orbit_El;
         Orbit_Dist := C.Orbit_Dist;
      end if;
      Net.Init;
      Airports.Load (Cache);
      Airports.Register_Flat_Zones;
      Terrain.Start (Cache, Workers => 8);
      if not C.No_OSM then
         Vector_Tiles.Start (Cache, Workers => 3);
         Scenery.Bridges_Only := True;      --  buildings/taxiways now come from the vector tiles
      end if;

      Idx := Airports.Find (To_String (C.Airport));
      if Idx = 0 then
         raise Program_Error with "unknown airport " & To_String (C.Airport);
      end if;
      declare
         A : constant Airports.Airport := Airports.All_Airports (Idx);
      begin
         if Length (C.Metar) > 0 then
            Weather.Set_Fixed_Metar (To_String (C.Metar));
         end if;
         if Length (C.Station) > 0 then
            Weather.Set_Station (To_String (C.Station));
         end if;
         if C.Use_Pos then
            Weather.Set_Position (C.Pos_Lat, C.Pos_Lon);
         else
            Weather.Set_Position (A.Lat, A.Lon);
         end if;
         Weather.Start;
         --  wait briefly for live weather so we can pick the runway into the wind
         for I in 1 .. 80 loop
            exit when Weather.Current.Valid;
            delay 0.1;
         end loop;
         Wx := Weather.Current;
         Choose_Start (Idx, To_String (C.Runway));
         if C.Use_Pos then
            Start_Lat := C.Pos_Lat;
            Start_Lon := C.Pos_Lon;
            Start_Hdg := C.Pos_Hdg;
            Start_Elev := Terrain.Sample_Elevation (C.Pos_Lat, C.Pos_Lon);
            Start_Info := To_Unbounded_String ("Free start position");
         end if;
      end;
      Place_At_Start;
      Map_Range_NM := C.Map_NM;
      if C.Tune_ILS and then Nav.Tune_ILS_Ahead (Plane) then
         Put_Line ("NAV1: " & Nav.Label (Nav.NAV1));
      end if;
      if not C.No_Sound then
         Sound.Start;
      end if;
      Scenery.Load_Scenery (To_String (C.Data_Dir), To_String (C.Cache_Dir));
      Traffic.Start;
      Sea_Life.Start (To_String (C.Data_Dir));
   end Init;

   procedure Begin_Julgran (Watch : Boolean);
   procedure Begin_Flight;
   procedure Begin_Challenge;
   procedure Begin_Heli;
   Form_Dist : Real := 420.0;
   Auto_Log  : Real := 0.0;
   Auto_Done : Boolean := False;

   --  C: cockpit, chase, orbit, and the whole formation when a mission flies one
   procedure Next_View is
   begin
      View := (if View = View_Kind'Last then View_Kind'First else View_Kind'Succ (View));
      if View = Formation_View and then not Formation.Active then
         View := Cockpit;
      end if;
   end Next_View;

   procedure Reset_Aircraft is
   begin
      Place_At_Start;
      if Landing_Challenge.Active then
         Begin_Challenge;                         --  R in a landing challenge: the approach again
      elsif Heli_Missions.Active then
         Begin_Heli;                              --  R in a helicopter mission: from the start again
      elsif Formation.Active then
         Begin_Julgran (Formation.Watching);      --  R in the mission: start the round again
      elsif Atc_Flight.Active then
         Begin_Flight;                            --  R in a flight: from the start again
      end if;
   end Reset_Aircraft;

   --  from the terrain itself: the derived On_Ground/AGL are stale until the first step
   function Height_Above_Ground return Real is
      H : Real;
      Known : Boolean;
   begin
      Terrain.Height_At (Plane.Lat, Plane.Lon, H, Known);
      if not Known then
         H := Terrain.Sample_Elevation (Plane.Lat, Plane.Lon);
      end if;
      return Plane.Alt - Aircraft.Gear_Height - H;
   end Height_Above_Ground;

   procedure Restore_Weather;    --  a flight's own weather off again (below)

   function Set_Aircraft (Id : String) return String is
   begin
      Logbook.Interrupt ("aircraft changed");
      if Landing_Challenge.Active or else Heli_Missions.Active then
         Restore_Weather;                  --  another aircraft: the challenge is off
         Cfg.Air_Ft := 0.0;
      end if;
      Aircraft.Load_Model (To_String (Cfg.Data_Dir) & "/aircraft/" & Id & ".acf");
      Cfg.Aircraft_Id := To_Unbounded_String (Id);
      Autopilot.Disengage;
      Autopilot.AT_Engaged := False;
      if Plane.Crashed then
         Place_At_Start;
      elsif Height_Above_Ground < 10.0 then
         --  swap in place: same spot and heading, at rest on the new aircraft's gear
         declare
            Lat : constant Real := Plane.Lat;
            Lon : constant Real := Plane.Lon;
            Hdg : constant Real := Plane.Heading;
            H   : Real := Plane.Ground_Elev;
            Known : Boolean;
         begin
            Terrain.Height_At (Lat, Lon, H, Known);
            if not Known then
               H := Plane.Ground_Elev;
            end if;
            Aircraft.Reset (Plane, Lat, Lon, H, Hdg);
            Ctl := (others => <>);
            Ctl.Parking_Brake := True;
            Ctl.Gear_Down := True;
            Ctl.Flaps := Aircraft.Current.Takeoff_Flaps;
            Plane.Flap_Deg := Aircraft.Flap_Angle (Ctl.Flaps);
         end;
         Flash ("Aircraft: " & Id);
      else
         --  in flight: keep position, attitude and track; bring the speed into the
         --  new aircraft's normal range (no 500 kt Cessna, no 100 kt F-16)
         declare
            M  : Aircraft.Model renames Aircraft.Current;
            Ref : constant Real := M.Air_Start_Kt * 0.514_444;
            Sp : constant Real := Length (Plane.V_NED);
            New_Sp : constant Real := Clamp (Sp, Ref * 0.8, Ref * 1.6);
         begin
            if Sp > 1.0 then
               Plane.V_NED := Plane.V_NED * (New_Sp / Sp);
            else
               Plane.V_NED := (Ref * Cos (Plane.Heading * Deg), Ref * Sin (Plane.Heading * Deg), 0.0);
            end if;
            Plane.Omega := Zero3;
            Plane.Fbw_Int := 0.0;
            Plane.Afterburner := False;
            Plane.Flap_Deg := 0.0;
            Plane.Speedbrake_Pos := 0.0;
            Ctl.Flaps := 0;
            Ctl.Speedbrake := False;
            Ctl.Parking_Brake := False;
            Ctl.Trim := (if M.FBW then 0.0 else -0.03);
            if not M.Retract then
               Ctl.Gear_Down := True;
               Plane.Gear_Pos := 1.0;
            else
               Plane.Gear_Pos := (if Ctl.Gear_Down then 1.0 else 0.0);
            end if;
            if Ctl.Throttle < 0.3 then
               Ctl.Throttle := M.Air_Start_Throttle;
            end if;
            Ctl.Throttle := Real'Min (Ctl.Throttle, 0.95);
            Plane.N1 := Ctl.Throttle / 0.95;
         end;
         Flash ("Aircraft: " & Id);
      end if;
      return "";
   exception
      when E : others =>
         return "Could not load aircraft " & Id & ": " & Ada.Exceptions.Exception_Message (E);
   end Set_Aircraft;

   function Aircraft_Id return String is (To_String (Cfg.Aircraft_Id));
   function Data_Dir return String is (To_String (Cfg.Data_Dir));

   function Relocate (Airport, Runway : String; Air_Ft : Real) return String is
      Idx : constant Natural := Airports.Find (Airport);
   begin
      if Idx = 0 then
         return "Unknown airport: " & Airport;
      elsif Airports.All_Airports (Idx).First_Rwy = 0 then
         return Airport & " has no runway data";
      end if;
      Cfg.Airport := To_Unbounded_String (Airport);
      Cfg.Runway := To_Unbounded_String (Runway);
      Cfg.Air_Ft := Air_Ft;
      Cfg.Final_Kt := 0.0;
      Cfg.Use_Pos := False;
      Formation.Stop;
      Atc_Flight.Stop;
      Restore_Weather;
      Weather.Set_Position (Airports.All_Airports (Idx).Lat, Airports.All_Airports (Idx).Lon);
      Weather.Refresh_Now;
      Choose_Start (Idx, Runway);
      Place_At_Start;
      Loading := True;
      Load_Time := 0.0;
      return "";
   end Relocate;

   function Clock_J2000 return Real is
     (if Clock_Real then Sky.Now_J2000 + Clock_Offset else Clock_Fixed);

   procedure Set_Clock (J2000 : Real) is
   begin
      Clock_Real := False;
      Clock_Fixed := J2000;
   end Set_Clock;

   procedure Use_Real_Clock is
   begin
      Clock_Real := True;
      Clock_Offset := 0.0;
      Clock_Rate := 1.0;
   end Use_Real_Clock;

   function Real_Clock return Boolean is (Clock_Real and then Clock_Offset = 0.0);

   procedure Init_GL is
      function C_Str (A : System.Address) return String is
         function Strlen (P : System.Address) return Interfaces.C.size_t;
         pragma Import (C, Strlen, "strlen");
         N : constant Natural := Natural (Strlen (A));
         S : String (1 .. N);
         for S'Address use A;
         pragma Import (Ada, S);
      begin
         return S;
      end C_Str;
   begin
      Put_Line ("OpenGL: " & C_Str (Get_String (GL_RENDERER)) & " / " & C_Str (Get_String (GL_VERSION)));
      Terrain.Init_GL;
      Scenery.Init_GL;
      Sky.Init_GL;
      Plane_Model.Init_GL;
      Traffic.Init_GL;
      Vehicle_Models.Init_GL;
      Vector_Tiles.Init_GL;
      Taxi_Lights.Init_GL;
      Heli_Scene.Init_GL;
      Precip.Init_GL;
      HUD_Layer.Init_GL;
   end Init_GL;

   procedure Resize (Width, Height : Integer) is
   begin
      Sim.Width := Integer'Max (Width, 1);
      Sim.Height := Integer'Max (Height, 1);
   end Resize;

   function Approach (Cur, Target, Rate, Dt : Real) return Real is
   begin
      if Cur < Target then
         return Real'Min (Target, Cur + Rate * Dt);
      else
         return Real'Max (Target, Cur - Rate * Dt);
      end if;
   end Approach;

   procedure Update_Controls (Dt : Real) is
      function Axis (Neg, Pos : Boolean) return Real is
        ((if Pos then 1.0 else 0.0) - (if Neg then 1.0 else 0.0));
      E : constant Real := Axis (K_Up, K_Down);       --  down arrow = pull
      A : constant Real := Axis (K_Left, K_Right);
      R : constant Real := Axis (K_Rud_L, K_Rud_R);
   begin
      Joystick.Poll (Dt);
      Key_Elev := Approach (Key_Elev, E, (if E /= 0.0 then 1.2 else 2.5), Dt);
      Key_Ail := Approach (Key_Ail, A, (if A /= 0.0 then 2.0 else 3.0), Dt);
      Key_Rud := Approach (Key_Rud, R, (if R /= 0.0 then 2.0 else 3.0), Dt);
      Ctl.Elevator := Clamp (Key_Elev + Joystick.Pitch, -1.0, 1.0);
      Ctl.Aileron := Clamp (Key_Ail + Joystick.Roll, -1.0, 1.0);
      Ctl.Rudder := Clamp (Key_Rud + Joystick.Yaw, -1.0, 1.0);

      Pilot_Stick := Real'Max (abs Ctl.Elevator, abs Ctl.Aileron);
      if (K_Thr_Up or K_Thr_Dn) and then Autopilot.AT_Engaged then
         Autopilot.AT_Engaged := False;
         Flash ("Autothrottle off");
      end if;
      if K_Thr_Up then
         Ctl.Throttle := Clamp (Ctl.Throttle + 0.5 * Dt, 0.0, 1.0);
      elsif K_Thr_Dn then
         Ctl.Throttle := Clamp (Ctl.Throttle - 0.5 * Dt, 0.0, 1.0);
      end if;
      --  throttle lever: whichever input changed last wins
      if Joystick.Has_Throttle then
         declare
            T : constant Real := Joystick.Throttle;
         begin
            if Keep_Throttle and then (Prev_Joy_Thr < 0.0 or else abs (T - Prev_Joy_Thr) < 0.03) then
               --  a trimmed start: the throttle stays until the lever really moves (it jitters a step or two)
               if Prev_Joy_Thr < 0.0 then
                  Prev_Joy_Thr := T;
               end if;
            elsif Prev_Joy_Thr < 0.0 or else abs (T - Prev_Joy_Thr) > 0.004 then
               if Prev_Joy_Thr >= 0.0 and then Autopilot.AT_Engaged and then abs (T - Prev_Joy_Thr) > 0.03 then
                  Autopilot.AT_Engaged := False;
                  Flash ("Autothrottle off");
               end if;
               Ctl.Throttle := T;
               Prev_Joy_Thr := T;
               Keep_Throttle := False;
            end if;
         end;
      end if;

      --  joystick buttons (WingMan Extreme Digital 3D layout)
      if Joystick.Pressed (1) then
         Next_View;
      end if;
      if Joystick.Pressed (2) then
         Ctl.Flaps := Natural'Max (Ctl.Flaps - 1, 0);
      end if;
      if Joystick.Pressed (3) then
         Ctl.Flaps := Natural'Min (Ctl.Flaps + 1, Aircraft.Current.Flap_Notches);
      end if;
      if Joystick.Pressed (6) then
         Capture.Request_Screenshot;
      end if;

      if K_Trim_Up or Joystick.Button (5) then
         Ctl.Trim := Clamp (Ctl.Trim + 0.15 * Dt, -0.5, 0.5);
      elsif K_Trim_Dn or Joystick.Button (4) then
         Ctl.Trim := Clamp (Ctl.Trim - 0.15 * Dt, -0.5, 0.5);
      end if;
      Ctl.Brake := (if K_Brake or Joystick.Button (0) then 1.0 else 0.0);
      if Ctl.Brake > 0.0 and then Ctl.Parking_Brake and then Joystick.Pressed (0) then
         Ctl.Parking_Brake := False;      --  trigger releases the parking brake
      end if;

      --  hat: look around in the cockpit, orbit in orbit view
      if View = Orbit then
         Orbit_Az := Orbit_Az + 60.0 * Dt * Real (Joystick.Hat_X);
         Orbit_El := Clamp (Orbit_El - 40.0 * Dt * Real (Joystick.Hat_Y), -10.0, 85.0);
         Look_Yaw := 0.0;
         Look_Pitch := 0.0;
      else
         Look_Yaw := Approach (Look_Yaw, 75.0 * Real (Joystick.Hat_X) + (if K_Look_L then -75.0 elsif K_Look_R then 75.0 else 0.0),
                               220.0, Dt);
         Look_Pitch := Approach (Look_Pitch, -25.0 * Real (Joystick.Hat_Y), 120.0, Dt);
      end if;

      if K_Orb_L then Orbit_Az := Orbit_Az - 60.0 * Dt; end if;
      if K_Orb_R then Orbit_Az := Orbit_Az + 60.0 * Dt; end if;
      if K_Orb_U then Orbit_El := Clamp (Orbit_El + 40.0 * Dt, -10.0, 85.0); end if;
      if K_Orb_D then Orbit_El := Clamp (Orbit_El - 40.0 * Dt, -10.0, 85.0); end if;
      if View = Formation_View then
         if K_Zoom_In then Form_Dist := Clamp (Form_Dist * (1.0 - 1.0 * Dt), 60.0, 5000.0); end if;
         if K_Zoom_Out then Form_Dist := Clamp (Form_Dist * (1.0 + 1.0 * Dt), 60.0, 5000.0); end if;
      else
         if K_Zoom_In then Orbit_Dist := Clamp (Orbit_Dist * (1.0 - 1.0 * Dt), 8.0, 2000.0); end if;
         if K_Zoom_Out then Orbit_Dist := Clamp (Orbit_Dist * (1.0 + 1.0 * Dt), 8.0, 2000.0); end if;
      end if;
   end Update_Controls;

   ------------------------------------------------------------------
   --  On foot
   ------------------------------------------------------------------
   Paces      : constant array (1 .. 3) of Real := (1.4, 3.0, 5.5);   --  m/s: walk, jog, bicycle
   Pace       : Positive := 1;
   Walk_Pitch : Real := 0.0;          --  deg, looking up/down
   Walk_Look_Up, Walk_Look_Dn : Boolean := False;
   Walk_Run   : Boolean := False;     --  Shift held: run (2.5 x the pace)
   Plane_Hidden : Boolean := False;   --  started on foot: no aircraft parked next to us
   Eye_H      : constant Real := 1.7;

   function Walk_Pace return String is
     ((case Pace is
          when 1 => (if Walk_Run then "running" else "walking"),
          when 2 => (if Walk_Run then "sprinting" else "jogging"),
          when others => (if Walk_Run then "racing" else "cycling"))
      & Integer'Image (Integer (Paces (Pace) * (if Walk_Run then 2.5 else 1.0) * 3.6)) & " km/h");

   function Ground_At (Lat, Lon : Real) return Real is
      H : Real;
      Known : Boolean;
   begin
      Terrain.Height_At (Lat, Lon, H, Known);
      if not Known then
         H := Terrain.Sample_Elevation (Lat, Lon);
      end if;
      return Real'Max (H, 0.0);       --  the sea (and the bathing piers) at sea level
   end Ground_At;

   procedure Toggle_Walk is
   begin
      if Walking then
         Walking := False;
         Plane_Hidden := False;
         Flash ("Back in the aircraft");
      elsif not Plane.On_Ground or else Plane.GS_Kt > 1.0 then
         Flash ("Stop on the ground first");
      else
         declare
            H : constant Real := Plane.Heading * Deg;
            Side : constant Real := 4.0 + 0.25 * Aircraft.Current.Chase_Dist;   --  clear of the wing
            N : constant Real := -Sin (H) * Side - Cos (H) * 3.0;
            E : constant Real := Cos (H) * Side - Sin (H) * 3.0;
         begin
            Walk_Lat := Plane.Lat + N / 110_540.0;
            Walk_Lon := Plane.Lon + E / (111_320.0 * Cos (Plane.Lat * Deg));
            Walk_Hdg := Plane.Heading + 90.0;     --  looking back at the aircraft
            Walk_Pitch := 0.0;
            Walking := True;
            Flash ("On foot: arrows walk (Shift runs), PgUp/PgDn look, + - pace, Ctrl+W back in");
         end;
      end if;
   end Toggle_Walk;

   procedure Walk_Update (Dt : Real) is
      V : constant Real := Paces (Pace) * (if Walk_Run then 2.5 else 1.0)
        * ((if K_Up then 1.0 else 0.0) - (if K_Down then 0.6 else 0.0));
      H : Real;
   begin
      Walk_Hdg := Walk_Hdg + 70.0 * Dt * ((if K_Right then 1.0 else 0.0) - (if K_Left then 1.0 else 0.0));
      if Walk_Hdg >= 360.0 then Walk_Hdg := Walk_Hdg - 360.0; elsif Walk_Hdg < 0.0 then Walk_Hdg := Walk_Hdg + 360.0; end if;
      Walk_Pitch := Clamp (Walk_Pitch + 50.0 * Dt * ((if Walk_Look_Up then 1.0 else 0.0) - (if Walk_Look_Dn then 1.0 else 0.0)),
                           -70.0, 70.0);
      H := Walk_Hdg * Deg;
      Walk_Lat := Walk_Lat + Cos (H) * V * Dt / 110_540.0;
      Walk_Lon := Walk_Lon + Sin (H) * V * Dt / (111_320.0 * Cos (Walk_Lat * Deg));
   end Walk_Update;

   ------------------------------------------------------------------
   --  Julgransflygning
   ------------------------------------------------------------------
   Scania_Lat : constant Real := 55.61743;
   Scania_Lon : constant Real := 12.97445;
   Pending_Julgran : Boolean := False;
   Pending_Watch   : Boolean := False;

   procedure Begin_Julgran (Watch : Boolean) is
   begin
      Formation.Start (Watch);
      if Cfg.Orbit_Set and then Cfg.Start_View = Formation_View then
         Form_Dist := Cfg.Orbit_Dist;          --  --orbit AZ,EL,DIST also places the formation view
      end if;
      --  the clock from this year's timetable (Rønne 13:30 ... Malmö 14:14), on the simulated day
      declare
         J   : constant Real := Clock_J2000;
         Day : constant Real := Real'Floor ((J + 43_200.0) / 86_400.0) * 86_400.0 - 43_200.0;
      begin
         Shift_Clock (Day + Formation.Start_Clock_UTC - J);
      end;
      if Watch then
         Walking := True;
         Plane_Hidden := True;
         Walk_Lat := Scania_Lat;
         Walk_Lon := Scania_Lon;
         --  face the formation as it comes down the coast from Landskrona
         declare
            Lat, Lon, Alt, Hdg : Real;
         begin
            Formation.Lead_Pose (Lat, Lon, Alt, Hdg);
            Walk_Hdg := Arctan ((Lon - Walk_Lon) * Cos (Walk_Lat * Deg), Lat - Walk_Lat) / Deg;
            if Walk_Hdg < 0.0 then
               Walk_Hdg := Walk_Hdg + 360.0;
            end if;
         end;
         Walk_Pitch := 8.0;
         Flash ("Julgransflygning: the formation comes down the coast from Landskrona");
      else
         Walking := False;
         Plane_Hidden := False;
         --  450 m down the runway, so the ten wingmen have room in trail behind
         declare
            Lat : Real := Start_Lat;
            Lon : Real := Start_Lon;
            H   : Real;
            Known : Boolean;
         begin
            Geo.Offset (Lat, Lon, 450.0 * Sin (Start_Hdg * Deg), 450.0 * Cos (Start_Hdg * Deg));
            Terrain.Height_At (Lat, Lon, H, Known);
            if not Known then
               H := Terrain.Sample_Elevation (Lat, Lon);
            end if;
            Aircraft.Reset (Plane, Lat, Lon, H, Start_Hdg);
            Chase_Yaw := Start_Hdg;
         end;
         Formation.Update (0.0, Plane, False, 0.0);     --  the wingmen line up behind at once
         Flash ("Julgransflygning: you lead. Take off, follow the yellow lights; Rønne (Bornholm) at 13:30");
      end if;
   end Begin_Julgran;

   procedure Start_Julgran (Watch : Boolean) is
   begin
      Formation.Stop;
      Atc_Flight.Stop;
      Restore_Weather;
      Pending_Julgran := True;
      Pending_Watch := Watch;
      Walking := False;
      Plane_Hidden := False;
      if Watch then
         Cfg.Use_Pos := True;
         Start_Lat := Scania_Lat;
         Start_Lon := Scania_Lon;
         Start_Hdg := 0.0;
         Start_Elev := 0.0;
         Start_Info := To_Unbounded_String ("Julgransflygning, Scaniabadet, Malmö");
      else
         declare
            Err : constant String := Set_Aircraft ("gripen");
            Idx : constant Natural := Airports.Find ("ESDF");
         begin
            if Err /= "" then
               Flash (Err);
            end if;
            Cfg.Use_Pos := False;
            Cfg.Airport := To_Unbounded_String ("ESDF");
            Cfg.Runway := Null_Unbounded_String;
            if Idx > 0 then
               Choose_Start (Idx, "");
            end if;
         end;
      end if;
      Cfg.Air_Ft := 0.0;
      Weather.Set_Position (Start_Lat, Start_Lon);
      Weather.Refresh_Now;
      Place_At_Start;
      Loading := True;
      Load_Time := 0.0;
   end Start_Julgran;

   ------------------------------------------------------------------
   --  Flights with ATC
   ------------------------------------------------------------------
   Pending_Flight : Boolean := False;
   Flight_Dep, Flight_Dest : Natural := 0;
   Flight_Wx : Atc_Flight.Wx_Scenario := Atc_Flight.Live;
   --  a flight's own weather replaces the fixed METAR (if any) until it ends
   Wx_Replaced : Boolean := False;
   Saved_Metar : Unbounded_String;
   Fog_Shown   : Boolean := False;

   --  a landing challenge: waiting for the scenery, and the clock before it
   Pending_Challenge, Challenge_Id : Natural := 0;
   Pending_Heli, Heli_Id : Natural := 0;       --  the same for a helicopter mission
   Saved_Clock_Real   : Boolean := True;
   Saved_Clock_Offset, Saved_Clock_Fixed : Real := 0.0;

   procedure Set_Flight_Metar (Raw : String) is
   begin
      if not Wx_Replaced then
         Saved_Metar := To_Unbounded_String (Weather.Fixed_Metar);
         Wx_Replaced := True;
      end if;
      Weather.Set_Fixed_Metar (Raw);
      Weather.Refresh_Now;
   end Set_Flight_Metar;

   procedure Restore_Weather is
   begin
      if Landing_Challenge.Active or else Pending_Challenge /= 0 or else Heli_Missions.Active or else Pending_Heli /= 0
      then
         Heli_Missions.Stop;
         Pending_Heli := 0;
         Landing_Challenge.Stop;
         Pending_Challenge := 0;
         Failures.Clear;
         Clock_Real := Saved_Clock_Real;   --  and the hour as it was
         Clock_Offset := Saved_Clock_Offset;
         Clock_Fixed := Saved_Clock_Fixed;
         Cfg.Final_Kt := 0.0;
      end if;
      if Wx_Replaced then
         Wx_Replaced := False;
         Fog_Shown := False;
         Weather.Set_Fixed_Metar (To_String (Saved_Metar));
         Weather.Refresh_Now;
      end if;
   end Restore_Weather;

   --  fog at the destination: shown within 40 km of it
   procedure Show_Fog is
      Lat, Lon : Real;
      Raw : Unbounded_String;
   begin
      if Atc_Flight.Fog_Field (Lat, Lon, Raw) then
         declare
            D : constant Real := Geo.Distance (Plane.Lat, Plane.Lon, Lat, Lon);
         begin
            if D < 40_000.0 and then not Fog_Shown then
               Fog_Shown := True;
               Set_Flight_Metar (To_String (Raw));
            elsif D > 45_000.0 and then Fog_Shown then
               Fog_Shown := False;
               Restore_Weather;
            end if;
         end;
      end if;
   end Show_Fog;

   function Taxi_Wanted return Boolean is
     (Taxi_Flights and then Aircraft."/=" (Aircraft.Current.Engine, Aircraft.Turboshaft));

   --  while the scenery loads: read the taxiways of the departure airport
   --  as well; True while that is under way
   function Taxiways_Loading return Boolean is
      use type Ground_Control.Load_State;
      Dep : Natural := 0;
   begin
      if Pending_Flight then
         Dep := Flight_Dep;
      elsif Length (Cfg.Mission) = 9 and then Element (Cfg.Mission, 5) = '-' then
         Dep := Airports.Find (Slice (Cfg.Mission, 1, 4));
      end if;
      if Dep = 0 or else not Taxi_Wanted then
         return False;
      end if;
      Ground_Control.Request (Dep);
      return Ground_Control.State (Dep) = Ground_Control.Waiting;
   end Taxiways_Loading;

   procedure Begin_Flight is
   begin
      if Flight_Dep = 0 or else Flight_Dest = 0 then
         return;
      end if;
      declare
         Rwy_Lat : constant Real := Start_Lat;
         Rwy_Lon : constant Real := Start_Lon;
         Rwy_Hdg : constant Real := Start_Hdg;
         Lat, Lon, Hdg : Real;
         Seed : constant Natural := Natural (Ada.Calendar.Seconds (Ada.Calendar.Clock));
         Taxi : constant Boolean := Taxi_Wanted
           and then Ground_Control.Start_Out (Flight_Dep, To_String (Start_Rwy), Seed, Lat, Lon, Hdg);
      begin
         if Taxi then                      --  on the apron; the runway stays the start of the route
            Start_Lat := Lat;
            Start_Lon := Lon;
            Start_Hdg := Hdg;
         end if;
         Place_At_Start;
         Start_Lat := Rwy_Lat;
         Start_Lon := Rwy_Lon;
         Start_Hdg := Rwy_Hdg;
         Atc_Flight.Start (Flight_Dep, Flight_Dest, To_String (Start_Rwy), Start_Lat, Start_Lon, Start_Hdg,
                           To_String (Cfg.Aircraft_Id), Flight_Wx, Taxi);
         if Shot_Mode then
            Ground_Control.Shown := True;       --  recordings: nobody there to ask for it
         end if;
      end;
      Atc_Traffic.Reset;
      Nav.NAV1 := (others => <>);
      Flash ("Flight to " & To_String (Airports.All_Airports (Flight_Dest).Name)
             & ": listen to the controller (F4 repeats)");
   end Begin_Flight;

   function Start_Flight (From, To, Aircraft_Id : String; Wx : Natural := 0; Part : Natural := 0) return String is
      Dep  : constant Natural := Airports.Find (From);
      Dest : constant Natural := Airports.Find (To);
   begin
      if Dep = 0 then
         return "Unknown airport: " & From;
      elsif Dest = 0 then
         return "Unknown airport: " & To;
      elsif Dep = Dest then
         return "Departure and destination are the same";
      elsif Airports.All_Airports (Dep).First_Rwy = 0 then
         return From & " has no runway data";
      elsif Airports.All_Airports (Dest).First_Rwy = 0 then
         return To & " has no runway data";
      end if;
      declare
         Err : constant String := Set_Aircraft (Aircraft_Id);
      begin
         if Err /= "" then
            return Err;
         end if;
      end;
      Formation.Stop;
      Pending_Julgran := False;
      Atc_Flight.Stop;
      Restore_Weather;
      Flight_Wx := Atc_Flight.Wx_Scenario'Val (Natural'Min (Wx, Atc_Flight.Wx_Scenario'Pos (Atc_Flight.Wx_Scenario'Last)));
      if Flight_Wx in Atc_Flight.Gusty_Crosswind | Atc_Flight.Low_Cloud then
         Set_Flight_Metar (Atc_Flight.Scenario_Metar (Flight_Wx, Dest));
      end if;
      Walking := False;
      Plane_Hidden := False;
      Flight_Dep := Dep;
      Flight_Dest := Dest;
      Cfg.Airport := To_Unbounded_String (From);
      Cfg.Runway := Null_Unbounded_String;
      Cfg.Air_Ft := 0.0;
      Cfg.Use_Pos := False;
      Weather.Set_Position (Airports.All_Airports (Dep).Lat, Airports.All_Airports (Dep).Lon);
      Weather.Refresh_Now;
      if Part in 1 .. 3 then
         Shift_Clock (Sky.Nearest (Sky.Day_Part'Val (Part - 1), Airports.All_Airports (Dep).Lat,
                                   Airports.All_Airports (Dep).Lon, Clock_J2000) - Clock_J2000);
      end if;
      Choose_Start (Dep, "");
      Place_At_Start;
      Pending_Flight := True;
      Loading := True;
      Load_Time := 0.0;
      return "";
   end Start_Flight;

   --  a challenge or helicopter mission: other missions off, its own weather
   --  and hour (put back by Restore_Weather), and its airport
   procedure Prepare_Mission (Idx : Positive; Runway, Metar : String; Air_Ft, Final_Kt : Real; Part : Sky.Day_Part) is
   begin
      Formation.Stop;
      Pending_Julgran := False;
      Atc_Flight.Stop;
      Pending_Flight := False;
      Restore_Weather;
      Set_Flight_Metar (Metar);
      Walking := False;
      Plane_Hidden := False;
      Cfg.Airport := To_Unbounded_String (To_String (Airports.All_Airports (Idx).Ident));
      Cfg.Runway := To_Unbounded_String (Runway);
      Cfg.Air_Ft := Air_Ft;
      Cfg.Final_Kt := Final_Kt;
      Cfg.Use_Pos := False;
      Weather.Set_Position (Airports.All_Airports (Idx).Lat, Airports.All_Airports (Idx).Lon);
      Weather.Refresh_Now;
      Saved_Clock_Real := Clock_Real;
      Saved_Clock_Offset := Clock_Offset;
      Saved_Clock_Fixed := Clock_Fixed;
      Shift_Clock (Sky.Nearest (Part, Airports.All_Airports (Idx).Lat,
                                Airports.All_Airports (Idx).Lon, Clock_J2000) - Clock_J2000);
      Choose_Start (Idx, Runway);
   end Prepare_Mission;

   procedure Begin_Heli is
   begin
      Failures.Clear;
      Wx := Weather.Current;
      Place_At_Start;
      Ctl.Parking_Brake := False;
      Heli_Missions.Start (Heli_Id, Start_Lat, Start_Lon, Keep => not Shot_Mode);
      Nav.NAV1 := (others => <>);
   end Begin_Heli;

   function Start_Heli (K : Positive) return String is
      M   : Heli_Missions.Mission renames Heli_Missions.All_Missions (K);
      Idx : constant Natural := Airports.Find (M.Airport.all);
   begin
      if Idx = 0 or else Airports.All_Airports (Idx).First_Rwy = 0 then
         return "No runway data for " & M.Airport.all;
      end if;
      declare
         Err : constant String := Set_Aircraft ("heli");
      begin
         if Err /= "" then
            return Err;
         end if;
      end;
      Prepare_Mission (Idx, "", M.Metar.all, 0.0, 0.0, Sky.Noon);
      Place_At_Start;
      Heli_Id := K;
      Pending_Heli := K;
      Loading := True;
      Load_Time := 0.0;
      return "";
   end Start_Heli;

   procedure Begin_Challenge is
      C : Landing_Challenge.Challenge renames Landing_Challenge.All_Challenges (Challenge_Id);
   begin
      Failures.Clear;
      if C.Engine_Out then
         Failures.Arm (Failures.Engine, Failures.Airborne_Time, 8.0);
      end if;
      Wx := Weather.Current;      --  now, not at the next frame: the start is trimmed for the challenge's wind
      Place_At_Start;
      Landing_Challenge.Start (Challenge_Id, Start_Lat, Start_Lon, Plane.Alt - Cfg.Air_Ft * 0.3048, Start_Hdg,
                               Keep => not Shot_Mode);
      Nav.NAV1 := (others => <>);
   end Begin_Challenge;

   function Start_Challenge (K : Positive) return String is
      C   : Landing_Challenge.Challenge renames Landing_Challenge.All_Challenges (K);
      Idx : constant Natural := Airports.Find (C.Airport.all);
   begin
      if Idx = 0 or else Airports.All_Airports (Idx).First_Rwy = 0 then
         return "No runway data for " & C.Airport.all;
      end if;
      declare
         Err : constant String := Set_Aircraft (C.Aircraft_Id.all);
      begin
         if Err /= "" then
            return Err;
         end if;
      end;
      Prepare_Mission (Idx, C.Runway.all, C.Metar.all, C.Height_Ft, C.Speed_Kt, (if C.Night then Sky.Midnight else Sky.Noon));
      Place_At_Start;
      Challenge_Id := K;
      Pending_Challenge := K;
      Loading := True;
      Load_Time := 0.0;
      return "";
   end Start_Challenge;

   procedure End_Mission is
   begin
      if Landing_Challenge.Active or else Pending_Challenge /= 0 then
         Restore_Weather;
         Cfg.Air_Ft := 0.0;                --  R is now a start on this runway
         Flash ("Challenge ended");
      elsif Heli_Missions.Active or else Pending_Heli /= 0 then
         Restore_Weather;
         Flash ("Mission ended");
      elsif Formation.Active then
         Formation.Stop;
         Pending_Julgran := False;
         Flash ("Mission ended");
      elsif Atc_Flight.Active or else Pending_Flight then
         Atc_Flight.Stop;
         Pending_Flight := False;
         Restore_Weather;
         Flash ("Flight ended");
      end if;
   end End_Mission;

   Shot_Wait  : Real := 0.0;
   Shot_Ready : Natural := 0;
   Shot_Draw  : Boolean := False;   --  screenshot mode draws nothing until the scenery is loaded
   Shot_Drawn : Natural := 0;
   Movie_Frame : Natural := 0;

   function Movie_Path (N : Positive) return String is
      P   : constant String := To_String (Cfg.Shot_Path);
      Dot : constant Natural := Ada.Strings.Fixed.Index (P, ".", Ada.Strings.Backward);
      Img : constant String := Integer'Image (10_000 + N);
      Num : constant String := Img (Img'Last - 3 .. Img'Last);
   begin
      if Dot = 0 then
         return P & "-" & Num & ".png";
      end if;
      return P (P'First .. Dot - 1) & "-" & Num & P (Dot .. P'Last);
   end Movie_Path;

   function Movie_Done return Boolean is
     (Cfg.Movie_S > 0.0 and then Movie_Frame >= Natural (Cfg.Movie_S * Cfg.Movie_Fps)
      and then Capture.Saved_Count >= Movie_Frame);

   procedure Tick (Frame_Time_Us : Long_Long_Integer) is
      Dt : Real := 0.0;
   begin
      if Last_Us /= 0 then
         Dt := Real (Frame_Time_Us - Last_Us) / 1.0E6;
      end if;
      Last_Us := Frame_Time_Us;
      Dt := Clamp (Dt, 0.0, 0.1);
      if Shot_Mode and then Cfg.Movie_S > 0.0 and then Shot_Draw then
         Dt := 1.0 / Cfg.Movie_Fps;      --  movie: fixed time step, however slow the renderer is
      end if;
      if Cfg.Orbit_Rate /= 0.0 and then (not Shot_Mode or else Shot_Draw) then
         Orbit_Az := Orbit_Az + Cfg.Orbit_Rate * Dt;
      end if;

      Fps_Acc := Fps_Acc + Dt;
      Fps_Frames := Fps_Frames + 1;
      if Fps_Acc > 0.5 then
         FPS := Real (Fps_Frames) / Fps_Acc;
         Fps_Acc := 0.0;
         Fps_Frames := 0;
      end if;

      Wx := Weather.Current;
      Update_Controls (Dt);
      if Cfg.Auto_Takeoff and then not Auto_Done and then not Loading and then not Walking and then not Paused
        and then Plane.Alt / 0.3048 > 1300.0 and then Plane.IAS_Kt > 250.0
      then
         --  hand over as a pilot would: A (1500 ft), Y (300 kt), D (route)
         Auto_Done := True;
         AP_Toggle;
         Autopilot.Alt_Sel := 1500.0;
         AT_Toggle;
         Autopilot.Spd_Sel := 300.0;
         AP_Approach;
      end if;
      if Cfg.Auto_Takeoff and then Auto_Done and then not Paused then
         Auto_Log := Auto_Log + Dt;
         if Auto_Log >= 10.0 then
            Auto_Log := 0.0;
            Put_Line ("auto: " & Autopilot.Lateral_Mode'Image (Autopilot.Lateral) & " hdg"
                      & Integer'Image (Integer (Plane.Heading)) & " steer"
                      & Integer'Image (Integer (Formation.Steer_Heading)) & " alt"
                      & Integer'Image (Integer (Plane.Alt / 0.3048)) & " ft IAS"
                      & Integer'Image (Integer (Plane.IAS_Kt)) & " bank" & Integer'Image (Integer (Plane.Roll))
                      & "  " & Formation.Status (2));
         end if;
      end if;
      if Cfg.Auto_Takeoff and then not Auto_Done and then not Loading and then not Walking and then not Paused then
         --  hidden, for recordings: take off and climb to 1500 ft at 300 kt, wings level
         declare
            Climb  : constant Boolean := not Plane.On_Ground or else Plane.IAS_Kt > 140.0;
            Target : constant Real :=
              (if not Climb then 0.0
               elsif Plane.Alt / 0.3048 < 1300.0 then 10.0
               else Clamp ((1500.0 - Plane.Alt / 0.3048) * 0.02 + 1.0, -3.0, 5.0));
         begin
            Ctl.Parking_Brake := False;
            Ctl.Brake := 0.0;
            Ctl.Throttle := (if Plane.On_Ground or else Plane.IAS_Kt < 200.0 then 1.0
                             else Clamp (0.6 + (300.0 - Plane.IAS_Kt) * 0.02, 0.15, 0.95));
            Ctl.Elevator := Clamp (0.04 * (Target - Plane.Pitch), -0.4, 0.4);
            Ctl.Aileron := Clamp (-0.02 * Plane.Roll, -0.3, 0.3);
            if Plane.AGL > 15.0 and then Ctl.Gear_Down then
               Ctl.Gear_Down := False;
            end if;
            if Plane.AGL > 60.0 then
               Ctl.Flaps := 0;
            end if;
            Auto_Log := Auto_Log + Dt;
            if Auto_Log >= 1.0 then
               Auto_Log := 0.0;
               Put_Line ("auto-takeoff: IAS" & Integer'Image (Integer (Plane.IAS_Kt)) & " kt, AGL"
                         & Integer'Image (Integer (Plane.AGL)) & " m, pitch" & Integer'Image (Integer (Plane.Pitch))
                         & ", thr" & Integer'Image (Integer (Ctl.Throttle * 100.0)) & "%, N1"
                         & Integer'Image (Integer (Plane.N1 * 100.0)) & "%, brake "
                         & Boolean'Image (Ctl.Parking_Brake) & Real'Image (Ctl.Brake));
            end if;
         end;
      end if;
      if not Loading and then not Paused and then Dialogs_Open = 0 and then not Walking then
         declare
            use type Autopilot.Lateral_Mode;
         begin
            if Autopilot.Lateral = Autopilot.Route and then Atc_Flight.Active then
               if Atc_Flight.Route_Active then
                  Autopilot.Route_Hdg := Atc_Flight.Steer_Heading;
               else
                  Autopilot.Lateral := Autopilot.Heading;
                  Autopilot.Hdg_Bug := Real'Rounding (Plane.Heading) - 360.0 * Real'Floor (Real'Rounding (Plane.Heading) / 360.0);
                  Flash (if Autopilot.Loc_Armed then "Route flown: the autopilot captures the ILS"
                         else "Route flown: the autopilot holds the heading");
               end if;
            elsif Autopilot.Lateral = Autopilot.Route then
               if Formation.Route_Active then
                  Autopilot.Route_Hdg := Formation.Steer_Heading;
               else
                  Autopilot.Lateral := Autopilot.Heading;
                  Autopilot.Hdg_Bug := Real'Rounding (Plane.Heading) - 360.0 * Real'Floor (Real'Rounding (Plane.Heading) / 360.0);
                  Flash ("Route flown: Ronneby ahead, the autopilot holds the heading. Land it (T: ILS, D: follow it)");
               end if;
            end if;
         end;
         --  a flight with ATC, the autopilot on the route (or the ILS after it):
         --  it flies the altitude and the speed the controller gives too
         declare
            use type Autopilot.Lateral_Mode;
            use type Autopilot.Vertical_Mode;
         begin
            if Atc_Flight.Active and then Autopilot.Engaged
              and then (Autopilot.Lateral = Autopilot.Route
                        or else (Autopilot.Lateral = Autopilot.Loc and then Nav."=" (Nav.NAV1.Kind, Nav.ILS)))
            then
               if Autopilot.Vertical /= Autopilot.Glide_Slope then
                  Autopilot.Set_Target_Altitude (Atc_Flight.Assigned_Ft, Plane.Alt / 0.3048);
               end if;
               if Autopilot.AT_Engaged then
                  Autopilot.Spd_Sel := Real'Rounding (Atc_Flight.Target_Kt (Plane));
               end if;
            end if;
         end;
         Autopilot.Update (Plane, Ctl, Pilot_Stick, Dt * Sim_Rate);
      end if;
      if Ctl.Reversers and then Plane.On_Ground and then Plane.GS_Kt < 25.0 then
         Ctl.Reversers := False;
         Flash ("Reversers stowed");
      end if;
      declare
         M : constant String := Autopilot.Take_Message;
      begin
         if M /= "" then
            Flash (M);
         end if;
      end;

      if Loading then
         Load_Time := Load_Time + Dt;
         if Taxiways_Loading and then Load_Time < 30.0 then
            null;
         elsif Terrain.Detail_At (Plane.Lat, Plane.Lon) >= 13
           or else (Load_Time > 45.0 and then Terrain.Detail_At (Plane.Lat, Plane.Lon) > 0)
           or else Load_Time > 90.0
         then
            Loading := False;
            Place_At_Start;
            if Length (Cfg.Mission) > 0 and then To_String (Cfg.Mission) = "julgran" then
               Cfg.Mission := Null_Unbounded_String;      --  once, at the first start
               Pending_Julgran := True;
               Pending_Watch := Cfg.Walk_Start;
            end if;
            if Cfg.Walk_Start then
               Cfg.Walk_Start := False;          --  only at the first start, not after a relocation
               Walking := True;
               Plane_Hidden := True;
               Walk_Lat := Cfg.Pos_Lat;
               Walk_Lon := Cfg.Pos_Lon;
               Walk_Hdg := Cfg.Pos_Hdg;
               Flash ("On foot: arrows walk (Shift runs), PgUp/PgDn look, + - pace");
            end if;
            if Pending_Julgran then
               Pending_Julgran := False;
               Begin_Julgran (Pending_Watch);
            end if;
            if Length (Cfg.Mission) = 9 and then Element (Cfg.Mission, 5) = '-' then
               --  --mission EKCH-ESDF: a flight with ATC, once at the first start
               Flight_Dep := Airports.Find (Slice (Cfg.Mission, 1, 4));
               Flight_Dest := Airports.Find (Slice (Cfg.Mission, 6, 9));
               Cfg.Mission := Null_Unbounded_String;
               Pending_Flight := Flight_Dep /= 0 and then Flight_Dest /= 0;
            end if;
            if Length (Cfg.Mission) in 9 .. 10 and then Slice (Cfg.Mission, 1, 8) = "landing-" then
               --  --mission landing-3: a landing challenge, once at the first start
               declare
                  K   : constant Positive := Positive'Value (Slice (Cfg.Mission, 9, Length (Cfg.Mission)));
                  Err : constant String := Start_Challenge (K);
               begin
                  Cfg.Mission := Null_Unbounded_String;
                  Loading := False;                --  the scenery here is already loaded
                  if Err /= "" then
                     Put_Line (Err);
                  end if;
               end;
            end if;
            if Pending_Challenge /= 0 then
               Pending_Challenge := 0;
               Begin_Challenge;
            end if;
            if Length (Cfg.Mission) = 6 and then Slice (Cfg.Mission, 1, 5) = "heli-" then
               --  --mission heli-2: a helicopter mission, once at the first start
               declare
                  Err : constant String := Start_Heli (Positive'Value (Slice (Cfg.Mission, 6, 6)));
               begin
                  Cfg.Mission := Null_Unbounded_String;
                  Loading := False;
                  if Err /= "" then
                     Put_Line (Err);
                  end if;
               end;
            end if;
            if Pending_Heli /= 0 then
               Pending_Heli := 0;
               Begin_Heli;
            end if;
            if Pending_Flight then
               Pending_Flight := False;
               Begin_Flight;
            end if;
            if Cfg.Start_AP and then Cfg.Air_Ft > 0.0 then
               Aircraft.Step (Plane, Ctl, Wx, 0.001);
               AP_Toggle;
               AT_Toggle;
               if Nav."/=" (Nav.NAV1.Kind, Nav.None) then
                  AP_Approach;
               end if;
            end if;
            if Shot_Mode then
               --  one tiny step fills the derived values (airspeed, AGL ...) the instruments show
               Aircraft.Step (Plane, Ctl, Wx, 0.001);
               Paused := True;      --  then freeze the aircraft where it was placed
            end if;
            Put_Line ("Scenery ready after" & Integer (Load_Time)'Image & " s");
         end if;
      elsif Walking then
         if not Paused and then Dialogs_Open = 0 then
            Walk_Update (Dt);
         end if;
      elsif not Paused and then Dialogs_Open = 0 then
         declare
            Was_On_Ground : constant Boolean := Plane.On_Ground;
            Sink : constant Real := Plane.V_NED.Z;
         begin
            declare
               Left : Real := Dt * Sim_Rate;     --  in pieces: Step takes at most 0.1 s (slow movie frame rates)
            begin
               loop
                  Aircraft.Step (Plane, Ctl, Wx, Real'Min (Left, 0.1));
                  Left := Left - 0.1;
                  exit when Left <= 1.0E-6;
               end loop;
            end;
            if Plane.On_Ground and not Was_On_Ground then
               Sound.Touchdown (Sink);
            end if;
         end;
         Weather.Set_Position (Plane.Lat, Plane.Lon);
      end if;
      if Formation.Active and then not Loading and then not Paused and then Dialogs_Open = 0 then
         declare
            J : constant Real := Clock_J2000 + 43_200.0;
         begin
            Formation.Update (Dt * Sim_Rate, Plane, not Walking and then not Plane.Crashed,
                              J - Real'Floor (J / 86_400.0) * 86_400.0);
         end;
      end if;
      declare
         M : constant String := Formation.Take_Message;
      begin
         if M /= "" then
            Flash (M);
         end if;
      end;
      if Atc_Flight.Active and then not Loading and then not Paused and then Dialogs_Open = 0 and then not Walking
      then
         Atc_Flight.Update (Dt * Sim_Rate, Plane);
         Atc_Traffic.Update (Dt * Sim_Rate, Plane);
         Show_Fog;
      end if;
      if not Loading and then not Paused and then Dialogs_Open = 0 and then not Walking then
         Failures.Update (Dt * Sim_Rate, Plane);
         Landing_Challenge.Update (Dt * Sim_Rate, Plane);
         Heli_Missions.Update (Dt * Sim_Rate, Plane, Ctl.Throttle);
         if not Shot_Mode then                --  recordings are not the pilot's flights
            Logbook.Update (Dt * Sim_Rate, Plane, To_String (Aircraft.Current.Name), Night => Sky.Night > 0.8);
         end if;
      end if;
      declare
         M : constant String := Landing_Challenge.Take_Message;
      begin
         if M /= "" then
            Flash (M);
         end if;
      end;
      declare
         M : constant String := Heli_Missions.Take_Message;
      begin
         if M /= "" then
            Flash (M);
         end if;
      end;
      declare
         M : constant String := Failures.Take_Message;
      begin
         if M /= "" then
            Flash (M);
         end if;
      end;
      declare
         M : constant String := Atc_Flight.Take_Message;
      begin
         if M /= "" then
            Flash (M);
         end if;
      end;
      --  screenshot mode: shoot when the scenery around the camera has finished loading
      if Shot_Mode and then not Loading and then not Shot_Taken then
         Shot_Wait := Shot_Wait + Dt;
         if Terrain.Tiles_Pending = 0 and then Vector_Tiles.Tiles_Pending = 0 and then Traffic.Settled then
            Shot_Ready := Shot_Ready + 1;
         else
            Shot_Ready := 0;
         end if;
         if not Shot_Draw and then (Shot_Ready >= 8 or else Shot_Wait > 240.0) then
            Shot_Draw := True;          --  scenery complete: start drawing
            if Cfg.Movie_S > 0.0 then
               Paused := False;         --  and let the movie run
            end if;
         elsif Shot_Draw and then Cfg.Movie_S > 0.0 then
            Shot_Drawn := Shot_Drawn + 1;
            if Shot_Drawn >= 3 then
               Movie_Frame := Movie_Frame + 1;
               Capture.Request_Screenshot (Movie_Path (Movie_Frame));
               if Movie_Frame >= Natural (Cfg.Movie_S * Cfg.Movie_Fps) then
                  Shot_Taken := True;
               end if;
            end if;
         elsif Shot_Draw then
            Shot_Drawn := Shot_Drawn + 1;
            if Shot_Drawn = 3 then
               Capture.Request_Screenshot (To_String (Cfg.Shot_Path));
               if Traffic.Status /= "" then
                  Put_Line (Traffic.Status);
               end if;
               for C in Activity.Category loop
                  if Movers.Vehicle_Count (C) > 0 then
                     Put_Line ("Vehicles " & Activity.Name (C) & ":" & Movers.Vehicle_Count (C)'Image);
                  end if;
               end loop;
               Shot_Taken := True;
            end if;
         end if;
      end if;
      Last_Dt := Dt;
      Flash_Time := Flash_Time - Dt;
      Reset_Armed := Real'Max (Reset_Armed - Dt, 0.0);
      --  lightning in thunderstorms: flicker, then thunder after a delay
      Lightning := Lightning * Exp (-9.0 * Dt);
      if Wx.Thunder and then not Paused and then Dialogs_Open = 0 then
         Next_Strike := Next_Strike - Dt;
         if Next_Strike < 0.0 then
            declare
               R : constant Real := Real (Ada.Numerics.Float_Random.Random (Gen));
            begin
               Lightning := 0.6 + 0.6 * R;
               Next_Strike := 3.0 + 15.0 * Real (Ada.Numerics.Float_Random.Random (Gen));
               declare
                  Under : constant Real := Sky.Storm_Below (Wx, Plane.Alt);
               begin
                  if Under > 0.02 then
                     Sound.Thunder (0.8 + 6.0 * R, (0.4 + 0.6 * (1.0 - R)) * Under);
                  end if;
               end;
            end;
         elsif Next_Strike < 0.25 and then Lightning < 0.2 and then Ada.Numerics.Float_Random.Random (Gen) < 0.05 then
            Lightning := 0.7;            --  re-strike flicker
         end if;
      end if;
      if not Paused and then Dialogs_Open = 0 then
         if not Clock_Real then
            Clock_Fixed := Clock_Fixed + Dt * Clock_Rate;
         elsif Clock_Rate /= 1.0 then
            Clock_Offset := Clock_Offset + Dt * (Clock_Rate - 1.0);
         end if;
      end if;
      Sound.Set ((RPM          => (if Loading then 0.0 else Plane.RPM),
                  Throttle     => Ctl.Throttle,
                  TAS          => Plane.TAS,
                  Ground_Spd   => Plane.GS_Kt * 0.514,
                  On_Ground    => Plane.On_Ground,
                  Stall        => Plane.Stall_Warn and not Plane.On_Ground,
                  Fire_Bell    => Failures.Fire,
                  Flaps_Moving => abs (Plane.Flap_Deg - Real (Ctl.Flaps) * Aircraft.Current.Flap_Max
                                       / Real (Natural'Max (Aircraft.Current.Flap_Notches, 1))) > 0.05
                                  or else (Plane.Gear_Pos > 0.01 and Plane.Gear_Pos < 0.99),
                  Jet          => Aircraft.Current.Engine = Aircraft.Jet,
                  Rotor        => Aircraft.Current.Engine = Aircraft.Turboshaft,
                  N1           => Plane.N1,
                  Afterburner  => Plane.Afterburner,
                  Crashed      => Plane.Crashed,
                  Paused       => Paused or Loading or Dialogs_Open > 0 or Walking,
                  Outside      => View /= Cockpit,
                  Rain         => Precip.Intensity (Wx, Plane.Alt)));
      if Aircraft.Current.Engine = Aircraft.Turboshaft then
         --  main rotor (about 395 rpm), shown slowed down like on video
         Prop_Angle := Prop_Angle + Plane.RPM / 100.0 * 6.6 * 2.0 * Pi * Dt * 0.22;
      else
         Prop_Angle := Prop_Angle + Plane.RPM / 60.0 * 2.0 * Pi * Dt * 0.13;   --  stroboscopic slow-down
      end if;
      --  chase camera follows heading smoothly
      declare
         D : Real := Plane.Heading - Chase_Yaw;
      begin
         if D > 180.0 then D := D - 360.0; elsif D < -180.0 then D := D + 360.0; end if;
         Chase_Yaw := Chase_Yaw + D * Clamp (2.0 * Dt, 0.0, 1.0);
      end;
      Frame.Time_S := Frame.Time_S + Dt;
   end Tick;

   --  NED -> ECEF rotation at a point
   function NED_To_ECEF (Lat, Lon : Real) return Mat3 is
      P : constant Mat3 := ((0.0, 1.0, 0.0), (1.0, 0.0, 0.0), (0.0, 0.0, -1.0));
   begin
      return Transpose (Geo.ECEF_To_ENU (Lat, Lon)) * P;
   end NED_To_ECEF;

   procedure Render is
      Plane_ECEF : constant Vec3 := Geo.To_ECEF ((Plane.Lat, Plane.Lon, Plane.Alt));
      N2E        : constant Mat3 := NED_To_ECEF (Plane.Lat, Plane.Lon);
      Body_ECEF  : constant Mat3 := N2E * To_Mat3 (Plane.Q);
      Cam        : Vec3;
      Fwd, Right, Up : Vec3;     --  camera axes in ECEF
      Fov        : Real := 60.0;
      Aspect     : constant Real := Real (Width) / Real (Height);
   begin
      Fov_Deg := (if View = Cockpit then 62.0 else 60.0);
      if Walking then
         declare
            P  : constant Vec3 := Geo.To_ECEF ((Walk_Lat, Walk_Lon, Ground_At (Walk_Lat, Walk_Lon) + Eye_H));
            WN : constant Mat3 := NED_To_ECEF (Walk_Lat, Walk_Lon);
            Yw : constant Real := (Walk_Hdg + Look_Yaw) * Deg;
            Pt : constant Real := (Walk_Pitch + Look_Pitch) * Deg;
            F_N : constant Vec3 := (Cos (Pt) * Cos (Yw), Cos (Pt) * Sin (Yw), -Sin (Pt));
            Up_E : constant Vec3 := WN * Vec3'(0.0, 0.0, -1.0);
         begin
            Cam := P;
            Fwd := WN * F_N;
            Right := Normalize (Cross (Fwd, Up_E));
            Up := Cross (Right, Fwd);
            Fov := 62.0;
         end;
      else
      case View is
         when Cockpit =>
            declare
               Eye_Body : constant Vec3 := Aircraft.Current.Eye;
               Tilt : constant Real := (-4.0 + Look_Pitch) * Deg;   --  slightly down over the cowling
               Yw   : constant Real := Look_Yaw * Deg;
               F_B  : constant Vec3 := (Cos (Tilt) * Cos (Yw), Cos (Tilt) * Sin (Yw), -Sin (Tilt));
               R_B  : constant Vec3 := (-Sin (Yw), Cos (Yw), 0.0);
               D_B  : constant Vec3 := Cross (F_B, R_B);
            begin
               Cam := Plane_ECEF + Body_ECEF * Eye_Body;
               Fwd := Body_ECEF * F_B;
               Right := Body_ECEF * R_B;
               Up := -(Body_ECEF * D_B);
               Fov := 62.0;
            end;
         when Formation_View =>
            --  the whole formation from outside: orbit keys turn, zoom keys move in and out
            declare
               Tgt  : constant Vec3 := (if Formation.Active then Formation.Centre else Plane_ECEF);
               TG   : constant Geo.Geodetic := Geo.To_Geodetic (Tgt);
               TN2E : constant Mat3 := NED_To_ECEF (TG.Lat, TG.Lon);
               Az   : constant Real := (Formation.Heading + Orbit_Az) * Deg;
               El   : constant Real := Clamp (Orbit_El + 18.0, -10.0, 85.0) * Deg;
               Off_NED : constant Vec3 := (-Cos (Az) * Cos (El) * Form_Dist, -Sin (Az) * Cos (El) * Form_Dist,
                                           -Sin (El) * Form_Dist);
               Up_E : constant Vec3 := TN2E * Vec3'(0.0, 0.0, -1.0);
            begin
               Cam := Tgt + TN2E * Off_NED;
               declare
                  G : constant Geo.Geodetic := Geo.To_Geodetic (Cam);
                  H : Real;
                  Known : Boolean;
               begin
                  Terrain.Height_At (G.Lat, G.Lon, H, Known);
                  if Known and then G.Alt < H + 2.0 then
                     Cam := Geo.To_ECEF ((G.Lat, G.Lon, H + 2.0));
                  end if;
               end;
               Fwd := Normalize (Tgt - Cam);
               Right := Normalize (Cross (Fwd, Up_E));
               Up := Cross (Right, Fwd);
            end;
         when Chase | Orbit =>
            declare
               Az   : constant Real :=
                 ((if View = Chase then Chase_Yaw else Plane.Heading) + Orbit_Az) * Deg;
               El   : constant Real := (if View = Chase then 8.0 else Orbit_El) * Deg;
               Dist : constant Real := (if View = Chase then Aircraft.Current.Chase_Dist else Orbit_Dist);
               Off_NED : constant Vec3 := (-Cos (Az) * Cos (El) * Dist, -Sin (Az) * Cos (El) * Dist, -Sin (El) * Dist);
               Up_E : constant Vec3 := N2E * Vec3'(0.0, 0.0, -1.0);
               Target : constant Vec3 := Plane_ECEF + Up_E * 1.0;
            begin
               Cam := Plane_ECEF + N2E * Off_NED;
               --  keep the camera above the ground
               declare
                  G : constant Geo.Geodetic := Geo.To_Geodetic (Cam);
                  H : Real;
                  Known : Boolean;
               begin
                  Terrain.Height_At (G.Lat, G.Lon, H, Known);
                  if Known and then G.Alt < H + 1.5 then
                     Cam := Geo.To_ECEF ((G.Lat, G.Lon, H + 1.5));
                  end if;
               end;
               Fwd := Normalize (Target - Cam);
               Right := Normalize (Cross (Fwd, Up_E));
               Up := Cross (Right, Fwd);
            end;
      end case;
      end if;

      declare
         G : constant Geo.Geodetic := Geo.To_Geodetic (Cam);
         To_ENU : constant Mat3 := Geo.ECEF_To_ENU (G.Lat, G.Lon);
         F : constant Vec3 := To_ENU * Fwd;
         R : constant Vec3 := To_ENU * Right;
         U : constant Vec3 := To_ENU * Up;
         Eye : constant Mat3 := ((R.X, R.Y, R.Z), (U.X, U.Y, U.Z), (-F.X, -F.Y, -F.Z));
         Eye4 : constant Mat4 := Rot_Trans (Eye, Zero3);
         Sun : constant Vec3 := Sky.Sun_ENU (G.Lat, G.Lon, Clock_J2000);
         Tan_Half : constant Real := Tan (Fov * Deg / 2.0);
      begin
         Frame.Cam_ECEF := Cam;
         Frame.Cam_Lat := G.Lat;
         Frame.Cam_Lon := G.Lon;
         Frame.Cam_Alt := G.Alt;
         Frame.ECEF_To_Cam_ENU := To_ENU;
         Frame.Width := Width;
         Frame.Height := Height;
         Sky.Set_Lighting (Wx, Sun, Sky.Moon_ENU (G.Lat, G.Lon, Clock_J2000), G.Lat, G.Lon, G.Alt);
         Sky.Set_Reflection (Wx, G.Lat, G.Lon, G.Alt, Activity."=" (Activity.Levels (Activity.Details), Activity.High));
         if Lightning > 0.01 then
            declare
               Flash_Seen : constant Real := Lightning * Sky.Storm_Below (Wx, G.Alt);
            begin
               Frame.Ambient := Frame.Ambient + Vec3'(0.75, 0.8, 1.0) * Flash_Seen;
               Frame.Fog_Color := Frame.Fog_Color + Vec3'(0.45, 0.48, 0.6) * Flash_Seen;
               Frame.Sky_Zenith := Frame.Sky_Zenith + Vec3'(0.35, 0.38, 0.5) * Flash_Seen;
            end;
         end if;
         --  the landing light: from the nose, a little down; in daylight it hardly shows
         if Landing_Light and then not Plane.Crashed then
            declare
               Nose : Vec3 := (1.5, 0.0, 0.5);
               Big  : constant Boolean := Aircraft.Current.Mass > 5_000.0;
            begin
               for K in 1 .. Aircraft.Current.N_Contacts loop
                  if Aircraft.Current.Contacts (K).Steer then
                     Nose := (Aircraft.Current.Contacts (K).P.X, 0.0, Aircraft.Current.Contacts (K).P.Z - 0.7);
                  end if;
               end loop;
               Frame.Land_Pos := To_ENU * (Plane_ECEF + Body_ECEF * Nose - Cam);
               Frame.Land_Dir := To_ENU * (Body_ECEF * Normalize (Vec3'(1.0, 0.0, (if Big then 0.05 else 0.08))));
               Frame.Land_Range := (if Big then 150.0 else 70.0);
               Frame.Land_Level := 0.08 + 0.92 * Sky.Night;
            end;
         else
            Frame.Land_Level := 0.0;
         end if;
         Scenery.Night_Factor := Sky.Night;
         Scenery.Set_Date (Clock_J2000);
         Scenery.Wind_From_Deg := Wx.Wind_From;
         Scenery.Wind_Kt := Wx.Wind_Kt;
         Scenery.Gust_Kt := Wx.Gust_Kt;
         Terrain.Night := Sky.Night;
         Vector_Tiles.Night := Sky.Night;

         declare
            use Ada.Real_Time;
            T0 : constant Time := Clock;
            T1, T2 : Time;
         begin
            Terrain.Update (G.Lat, G.Lon, G.Alt);
            T1 := Clock;
            Vector_Tiles.Update (G.Lat, G.Lon, Real'Max (Plane.AGL, 0.0));
            T2 := Clock;
            Scenery.Update (G.Lat, G.Lon);
            Traffic.Update (G.Lat, G.Lon, Wx.QNH_HPa, Last_Dt);
            Sea_Life.Update (G.Lat, G.Lon);
            Movers.Update (Frame.Cam_ECEF, (if Paused then 0.0 else Last_Dt * Sim_Rate));
            Update_Ms := (Float (To_Duration (T1 - T0)) * 1000.0, Float (To_Duration (T2 - T1)) * 1000.0,
                          Float (To_Duration (Clock - T2)) * 1000.0);
         end;
         if Shot_Mode and then not Shot_Draw then
            return;     --  loading only: drawing on a software renderer would take seconds per frame
         end if;

         Viewport (0, 0, GLsizei (Width), GLsizei (Height));
         Clear_Color (GLfloat (Frame.Fog_Color.X), GLfloat (Frame.Fog_Color.Y), GLfloat (Frame.Fog_Color.Z), 1.0);
         Clear (GL_COLOR_BUFFER_BIT + GL_DEPTH_BUFFER_BIT);
         Enable (GL_DEPTH_TEST);
         Depth_Func (GL_LEQUAL);
         Disable (GL_CULL_FACE);
         Sky.Draw_Background (Transpose (Eye), Tan_Half, Aspect);

         --  two depth ranges: far (800 m .. 400 km) then near (0.4 .. 800 m)
         for Pass in 1 .. 2 loop
            declare
               Near : constant Float := (if Pass = 1 then 790.0 else (if View = Cockpit then 0.35 else 0.8));
               Far  : constant Float := (if Pass = 1 then 400_000.0 else 800.0);
            begin
               Frame.VP := Perspective (Float (Fov * Deg), Float (Aspect), Near, Far) * Eye4;
               Clear (GL_DEPTH_BUFFER_BIT);
               Terrain.Draw;
               Vector_Tiles.Draw;
               Scenery.Draw;
               Traffic.Draw;
               Formation.Draw;
               Heli_Scene.Draw;
               Movers.Draw (Near => Pass = 2);
               if (View /= Cockpit or else Walking) and then not Plane_Hidden then
                  Plane_Model.Draw (Plane_ECEF, Body_ECEF, Plane, Prop_Angle);
               end if;
               Scenery.Draw_Lights;
               Vector_Tiles.Draw_Lights;
               Traffic.Draw_Lights;
               Formation.Draw_Lights;
               Taxi_Lights.Draw;
               Heli_Scene.Draw_Lights;
               Movers.Draw_Lights (Near => Pass = 2);
               Sky.Draw_Clouds (Wx, G.Lat, G.Lon, G.Alt);
               if Pass = 2 then
                  Precip.Draw (Wx, G.Lat, G.Lon, G.Alt, (Plane.V_NED.Y, Plane.V_NED.X, -Plane.V_NED.Z));
               end if;
            end;
         end loop;
      end;
      HUD_Layer.Draw (Width, Height);
      Capture.After_Render (Width, Height, Last_Dt);
   end Render;

   procedure AP_Message (Err, Ok : String) is
   begin
      if Err /= "" then
         Flash (Err);
      elsif Ok /= "" then
         Flash (Ok);
      end if;
   end AP_Message;

   --  speed brake lever: airliners OFF -> ARMED (ground spoilers) -> FLIGHT -> OFF; others on/off
   procedure Cycle_Spoilers is
      M : Aircraft.Model renames Aircraft.Current;
   begin
      if not M.Has_Speedbrake then
         Flash ("No speed brake on this aircraft");
      elsif M.Ground_Spoilers then
         if Ctl.Speedbrake then
            Ctl.Speedbrake := False;
            Ctl.Spoiler_Arm := False;
            Flash ("Speed brake down");
         elsif Ctl.Spoiler_Arm then
            Ctl.Speedbrake := True;
            Flash ("Speed brake: flight detent");
         else
            Ctl.Spoiler_Arm := True;
            Flash ("Spoilers armed for landing");
         end if;
      else
         Ctl.Speedbrake := not Ctl.Speedbrake;
      end if;
   end Cycle_Spoilers;

   procedure Toggle_Reversers is
   begin
      if Aircraft.Current.Reverse_Frac <= 0.0 then
         Flash ("No thrust reversers on this aircraft");
      else
         Ctl.Reversers := not Ctl.Reversers;
         Flash (if Ctl.Reversers then "Reversers: deploy on the ground" else "Reversers stowed");
      end if;
   end Toggle_Reversers;

   procedure Cycle_Autobrake is
      Names : constant array (0 .. 3) of String (1 .. 3) := ("OFF", "LO ", "MED", "MAX");
   begin
      if not Aircraft.Current.Autobrake then
         Flash ("No autobrake on this aircraft");
      else
         Ctl.Autobrake := (Ctl.Autobrake + 1) mod 4;
         Flash ("Autobrake " & Names (Ctl.Autobrake));
      end if;
   end Cycle_Autobrake;

   procedure AP_Toggle is
   begin
      AP_Message (Autopilot.Toggle (Plane), (if Autopilot.Engaged then "Autopilot on" else ""));
   end AP_Toggle;

   procedure AT_Toggle is
   begin
      AP_Message (Autopilot.Toggle_AT (Plane), (if Autopilot.AT_Engaged then "Autothrottle on" else "Autothrottle off"));
   end AT_Toggle;

   procedure AP_Approach is
      use type Autopilot.Lateral_Mode;
   begin
      if Atc_Flight.Route_Active and then Autopilot.Lateral /= Autopilot.Route then
         if not Autopilot.Engaged then
            Flash ("Engage the autopilot first (A)");
         else
            Autopilot.Route_Hdg := Atc_Flight.Steer_Heading;
            Autopilot.Lateral := Autopilot.Route;
            Flash ("Autopilot follows the route, the altitudes and (Y) the speeds of ATC; F5/F6 back to heading");
         end if;
      elsif Formation.Route_Active and then Autopilot.Lateral /= Autopilot.Route then
         --  a mission: D lets the autopilot fly the route (D again: the ILS or VOR approach)
         if not Autopilot.Engaged then
            Flash ("Engage the autopilot first (A)");
         else
            Autopilot.Route_Hdg := Formation.Steer_Heading;
            Autopilot.Lateral := Autopilot.Route;
            Flash ("Autopilot follows the route (RTE); F5/F6 back to heading");
         end if;
      else
         AP_Message (Autopilot.Arm_Approach (Plane), "Approach armed: " & Nav.Label (Nav.NAV1));
      end if;
   end AP_Approach;

   procedure Key (Keyval : Gdk.Types.Gdk_Key_Type; Pressed : Boolean) is
      K : constant Gdk.Types.Gdk_Key_Type := Keyval;
      function Is_Char (C : Character) return Boolean is
        (K = Gdk.Types.Gdk_Key_Type (Character'Pos (C))
         or else K = Gdk.Types.Gdk_Key_Type (Character'Pos (Ada.Characters.Handling.To_Upper (C))));
   begin
      if K = GDK_Shift_L or else K = GDK_Shift_R then
         Walk_Run := Pressed;            --  only used on foot
      end if;
      if Walking then
         if K = GDK_Page_Up then
            Walk_Look_Up := Pressed;
            return;
         elsif K = GDK_Page_Down then
            Walk_Look_Dn := Pressed;
            return;
         elsif Is_Char ('+') or else K = GDK_KP_Add or else Is_Char ('=') or else Is_Char ('-')
           or else K = GDK_KP_Subtract
         then
            if Pressed then
               Pace := (if Is_Char ('-') or else K = GDK_KP_Subtract then Positive'Max (Pace - 1, 1)
                        else Positive'Min (Pace + 1, Paces'Last));
               Flash (Walk_Pace);
            end if;
            return;
         end if;
      end if;
      if K = GDK_Up or K = GDK_KP_8 then K_Up := Pressed;
      elsif K = GDK_Down or K = GDK_KP_2 then K_Down := Pressed;
      elsif K = GDK_Left or K = GDK_KP_4 then K_Left := Pressed;
      elsif K = GDK_Right or K = GDK_KP_6 then K_Right := Pressed;
      elsif Is_Char ('z') or K = GDK_KP_0 then K_Rud_L := Pressed;
      elsif Is_Char ('x') or K = GDK_KP_Enter then K_Rud_R := Pressed;
      elsif K = GDK_Page_Up or Is_Char ('+') or K = GDK_KP_Add or Is_Char ('=') then K_Thr_Up := Pressed;
      elsif K = GDK_Page_Down or Is_Char ('-') or K = GDK_KP_Subtract then K_Thr_Dn := Pressed;
      elsif Is_Char ('b') or K = GDK_KP_Decimal then K_Brake := Pressed;
      elsif K = GDK_Home then K_Trim_Up := Pressed;
      elsif K = GDK_End then K_Trim_Dn := Pressed;
      elsif Is_Char ('j') then K_Orb_L := Pressed;
      elsif Is_Char ('l') then K_Orb_R := Pressed;
      elsif Is_Char ('i') then K_Orb_U := Pressed;
      elsif Is_Char ('k') then K_Orb_D := Pressed;
      elsif Is_Char ('u') then K_Zoom_In := Pressed;
      elsif Is_Char ('o') then K_Zoom_Out := Pressed;
      elsif Is_Char ('q') or K = GDK_KP_7 then K_Look_L := Pressed;
      elsif Is_Char ('e') or K = GDK_KP_9 then K_Look_R := Pressed;
      elsif Pressed then
         if K = Gdk.Types.Gdk_Key_Type (Character'Pos ('F')) then          --  Shift+F
            Ctl.Flaps := Natural'Max (Ctl.Flaps - 1, 0);
         elsif K = Gdk.Types.Gdk_Key_Type (Character'Pos ('f')) then
            Ctl.Flaps := Natural'Min (Ctl.Flaps + 1, Aircraft.Current.Flap_Notches);
         elsif Is_Char ('g') then
            Toggle_Gear;
         elsif Is_Char ('p') then
            Ctl.Parking_Brake := not Ctl.Parking_Brake;
         elsif Is_Char ('c') then
            Next_View;
         elsif Is_Char ('r') then
            --  reset only on a second R within 3 seconds
            if Reset_Armed > 0.0 then
               Reset_Armed := 0.0;
               Reset_Aircraft;
               Flash ("Reset to the start position");
            else
               Reset_Armed := 3.0;
               Flash ("Reset to the start?  Press R again to confirm");
            end if;
         elsif Is_Char ('h') or K = GDK_F1 then
            Show_Help := not Show_Help;
         elsif Is_Char ('w') then
            Show_Taf := not Show_Taf;
         elsif Is_Char ('v') then
            Show_Panel := not Show_Panel;
         elsif K = GDK_space then
            Paused := not Paused;
         elsif Is_Char ('[') then
            Shift_Clock (-3600.0);
         elsif Is_Char (']') then
            Shift_Clock (3600.0);
         elsif Is_Char ('m') then
            Sound.Toggle_Mute;
         elsif Is_Char ('<') or else Is_Char ('>') then
            Sound.Set_Volume (Sound.Volume + (if Is_Char ('>') then 10 else -10));
            Flash ("Volume" & Sound.Volume'Image & " %");
         elsif Is_Char ('s') or K = GDK_F12 or K = GDK_Print then
            Capture.Request_Screenshot;
         elsif K = GDK_F9 then
            Capture.Toggle_Recording;
         elsif K = GDK_F11 then
            Failures.Extinguish (Plane);
         elsif Is_Char ('t') then
            if Nav.Tune_ILS_Ahead (Plane) then
               Flash ("NAV1: " & Nav.Label (Nav.NAV1));
            else
               Flash ("No ILS runway ahead within 30 nm");
            end if;
         elsif Is_Char ('n') then
            Map_Range_NM := (if Map_Range_NM = 0.0 then 5.0 elsif Map_Range_NM = 5.0 then 15.0
                             elsif Map_Range_NM = 15.0 then 40.0 else 0.0);
         elsif Is_Char (',') then
            Nav.OBS := Real (Integer (Nav.OBS - 1.0 + 360.0) mod 360);
         elsif Is_Char ('.') then
            Nav.OBS := Real (Integer (Nav.OBS + 1.0) mod 360);
         elsif K = GDK_Insert or K = GDK_KP_Insert then
            Toggle_Gear;
         elsif K = GDK_Delete or K = GDK_KP_Delete then
            Cycle_Spoilers;
         elsif K = GDK_BackSpace then
            Toggle_Reversers;
         elsif Is_Char ('/') then
            Cycle_Autobrake;
         elsif Is_Char ('a') then
            AP_Toggle;
         elsif Is_Char ('y') then
            AT_Toggle;
         elsif Is_Char ('d') then
            AP_Approach;
         elsif K = GDK_Return and then Atc_Flight.Active then
            Atc_Flight.Talk;              --  read back, or send the request
         elsif K = GDK_Return and then Heli_Missions.Active then
            Heli_Missions.Act (Plane);           --  drop the water
         elsif K = GDK_Tab and then Atc_Flight.Active then
            Atc_Flight.Next_Request;
         elsif K = GDK_F4 then
            if Voice.Last = "" then
               Flash ("No call from the flight controller yet");
            else
               Voice.Repeat;
               Flash (Voice.Last);
            end if;
         elsif K = GDK_F5 then
            Autopilot.Bump_Heading (-1.0);
         elsif K = GDK_F6 then
            Autopilot.Bump_Heading (1.0);
         elsif K = GDK_F7 then
            Autopilot.Bump_Altitude (-100.0);
         elsif K = GDK_F8 then
            Autopilot.Bump_Altitude (100.0);
         elsif Is_Char ('9') then
            Autopilot.Bump_VS (-100.0);
         elsif Is_Char ('0') then
            Autopilot.Bump_VS (100.0);
         elsif K = GDK_F2 then
            Autopilot.Bump_Speed (-1.0);
         elsif K = GDK_F3 then
            Autopilot.Bump_Speed (1.0);
         elsif Is_Char ('1') then
            Sim_Rate := 1.0;
         elsif Is_Char ('2') then
            Sim_Rate := 2.0;
         elsif Is_Char ('4') then
            Sim_Rate := 4.0;
         end if;
      end if;
   end Key;

   procedure Shutdown is
   begin
      Logbook.Interrupt ("simulator closed");
      Capture.Shutdown;
      Sound.Stop;
      Voice.Shutdown;
      Terrain.Shutdown;
      Vector_Tiles.Shutdown;
      Weather.Shutdown;
   end Shutdown;
end Sim;
