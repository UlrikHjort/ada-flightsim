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

--  Simulator core: owns aircraft state, controls, camera and frame rendering.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Gdk.Types;
with Math3D;   use Math3D;
with Aircraft;
with Weather;

package Sim is

   type View_Kind is (Cockpit, Chase, Orbit, Formation_View);

   type Config is record
      Airport    : Unbounded_String := To_Unbounded_String ("EKCH");
      Runway     : Unbounded_String;           --  "" = best into wind
      Metar      : Unbounded_String;           --  fixed METAR (offline / testing)
      Station    : Unbounded_String;           --  force weather station
      Time_Offset_H : Real := 0.0;             --  shift sun time
      Air_Ft     : Real := 0.0;                --  > 0: start airborne this high above the runway
      Final_Kt   : Real := 0.0;                --  > 0: that start is on a 3 degree final at this speed, gear and flaps out
      Start_View : View_Kind := Cockpit;
      Shot_Path  : Unbounded_String;      --  screenshot mode: save this PNG when loaded, then quit
      Orbit_Set  : Boolean := False;
      Orbit_Az, Orbit_El, Orbit_Dist : Real := 0.0;
      Orbit_Rate : Real := 0.0;                --  deg/s the orbit camera turns by itself
      Movie_S    : Real := 0.0;                --  > 0 with Shot_Path: render this many seconds as PNG frames
      Movie_Fps  : Real := 15.0;
      Auto_Takeoff : Boolean := False;         --  hidden, for recordings: the computer takes off
      Mission    : Unbounded_String;           --  "julgran": the Christmas tree formation
      Walk_Start : Boolean := False;           --  secret --walk: start on foot (at Scaniabadet, Malmö)               --  (fixed time step, PATH-0001.png ...)
      No_Sound   : Boolean := False;
      No_OSM     : Boolean := False;
      Tune_ILS   : Boolean := False;            --  tune NAV1 to the ILS ahead at start
      Start_AP   : Boolean := False;            --  airborne starts: autopilot on (and approach armed with --ils)
      Map_NM     : Real := 0.0;            --  disable worldwide OSM vector-tile scenery
      Aircraft_Id : Unbounded_String := To_Unbounded_String ("c172");   --  data/aircraft/<id>.acf
      Use_Pos    : Boolean := False;               --  start at Pos_* instead of a runway
      Pos_Lat, Pos_Lon, Pos_Hdg : Real := 0.0;
      Cache_Dir  : Unbounded_String := To_Unbounded_String ("cache");
      Data_Dir   : Unbounded_String := To_Unbounded_String ("data");
   end record;

   procedure Init (C : Config);       --  before the window exists
   procedure Init_GL;
   procedure Resize (Width, Height : Integer);
   procedure Tick (Frame_Time_Us : Long_Long_Integer);
   procedure Render;
   procedure Key (Keyval : Gdk.Types.Gdk_Key_Type; Pressed : Boolean);
   procedure Shutdown;

   --  State read by the HUD
   Plane      : Aircraft.State;
   Ctl        : Aircraft.Controls;
   Wx         : Weather.Conditions;
   View       : View_Kind := Cockpit;
   Paused     : Boolean := False;
   Dialogs_Open : Natural := 0;      --  simulation is frozen while a dialog is open
   Loading    : Boolean := True;
   Show_Help  : Boolean := False;
   Show_Taf   : Boolean := False;
   Show_Panel : Boolean := True;
   Shot_Mode  : Boolean := False;   --  clean frame (no status text), frozen aircraft
   Shot_Taken : Boolean := False;
   function Movie_Done return Boolean;   --  --movie: all frames rendered and saved
   FPS        : Real := 0.0;

   --  On foot (secret: Ctrl+W gets out of the aircraft on the ground and back in;
   --  --walk starts at Scaniabadet in Malmö).  Arrows walk and turn (Shift runs), PgUp/PgDn look
   --  up and down, + and - change the pace (walk, jog, bicycle).
   Walking    : Boolean := False;
   Walk_Lat, Walk_Lon, Walk_Hdg : Real := 0.0;
   procedure Toggle_Walk;

   --  Julgransflygning (Christmas tree formation): lead it from the runway at
   --  Ronneby, or watch it from Scaniabadet in Malmö.  Moves there, loads, starts.
   procedure Start_Julgran (Watch : Boolean);

   --  A flight with ATC from one airport (ICAO) to another in an aircraft
   --  ("b737"); "" on success, else an error message.  Moves there, loads, starts.
   --  Wx: 0 live weather, 1 gusty crosswind, 2 low cloud and rain, 3 fog at the
   --  destination (Atc_Flight.Wx_Scenario)
   --  Part: 0 the clock as it is, 1 day, 2 sunset, 3 night (the nearest one at From)
   function Start_Flight (From, To, Aircraft_Id : String; Wx : Natural := 0; Part : Natural := 0) return String;

   --  flights with ATC start on the apron (where the map has taxiways), not on the runway
   Taxi_Flights : Boolean := True;

   Landing_Light : Boolean := True;       --  Ctrl+L
   procedure Toggle_Landing_Light;

   --  A landing challenge (index in Landing_Challenge.All_Challenges); as Start_Flight
   function Start_Challenge (K : Positive) return String;
   --  A helicopter mission (index in Heli_Missions.All_Missions); as Start_Flight
   function Start_Heli (K : Positive) return String;
   procedure End_Mission;
   function Walk_Pace return String;   --  "walking 5 km/h"
   Clock_Rate : Real := 1.0;          --  how fast simulated time passes (sun, stars)

   --  Simulation date/time, seconds since 2000-01-01 12:00 UTC
   function Clock_J2000 return Real;
   procedure Set_Clock (J2000 : Real);   --  fixed date/time (then advances with Clock_Rate)
   procedure Use_Real_Clock;             --  follow the computer clock again
   function Real_Clock return Boolean;
   procedure Shift_Clock (Seconds : Real);

   --  Move to another airport; "" on success, else an error message
   function Relocate (Airport, Runway : String; Air_Ft : Real) return String;
   procedure Reset_Aircraft;
   procedure Toggle_Gear;
   procedure Cycle_Spoilers;      --  airliners: off -> armed -> flight detent
   procedure Toggle_Reversers;
   procedure Cycle_Autobrake;
   procedure AP_Toggle;
   procedure AT_Toggle;
   procedure AP_Approach;

   --  Switch aircraft type (data/aircraft/<Id>.acf); "" on success, else an error
   function Set_Aircraft (Id : String) return String;
   function Aircraft_Id return String;
   function Data_Dir return String;
   Start_Info : Unbounded_String;
   Sim_Rate   : Real := 1.0;
   Fov_Deg    : Real := 60.0;
   Map_Range_NM : Real := 0.0;         --  moving map range, 0 = off

   --  short on-screen message (a few seconds)
   procedure Flash (Text : String);
   function Message return String;          --  vertical field of view of the current view
   --  profiling: ms spent last frame in Terrain / Vector_Tiles / Scenery updates
   type Update_Times is array (1 .. 3) of Float;
   Update_Ms : Update_Times := (others => 0.0);

end Sim;
