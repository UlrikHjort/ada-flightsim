-- ***************************************************************************
--                     Ada Flight Simulator - Aircraft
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

--  6-DOF flight dynamics driven by aircraft data files (data/aircraft/*.acf).
--  Body axes: X forward, Y right wing, Z down.  Attitude Q rotates body -> local NED.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Math3D;  use Math3D;
with Weather;

package Aircraft is

   type Engine_Kind is (Piston, Jet, Turboshaft);   --  turboshaft: helicopter (rotor model)
   type Panel_Kind is (Six_Pack, Hud, Glass);   --  glass: PFD, ND and engine display (airliners)

   type Contact is record
      P      : Vec3 := Zero3;     --  body position relative to CG
      K, C   : Real := 0.0;       --  spring, damper
      Mu_Lat : Real := 0.5;
      Wheel  : Boolean := False;
      Skid   : Boolean := False;     --  helicopter skid: slides, takes landings
      Steer  : Boolean := False;
      Brake  : Boolean := False;
   end record;
   Max_Contacts : constant := 16;
   type Contact_Array is array (1 .. Max_Contacts) of Contact;

   type Detent_Array is array (0 .. 10) of Real;

   --  Everything that describes one aircraft type
   type Model is record
      Name      : Unbounded_String := To_Unbounded_String ("unnamed");
      Shape     : Unbounded_String := To_Unbounded_String ("c172");   --  3-D model builder
      Mass, S_W, B_W, C_W : Real := 1000.0;
      Ixx, Iyy, Izz : Real := 1000.0;
      CL0, CL_A, CL_Q, CL_Elev, CL_Flap : Real := 0.0;
      Alpha_Stall : Real := 16.0;       --  deg
      CD0, CD_Flap, K_Ind, CD_Gear, CD_Speedbrake : Real := 0.0;
      CY_B, CY_Rud : Real := 0.0;
      Cl_B, Cl_P, Cl_R, Cl_Ail : Real := 0.0;
      Cm0, Cm_A, Cm_Q, Cm_Elev, Cm_Flap, Cm_Stall : Real := 0.0;
      Cn_B, Cn_P, Cn_R, Cn_Ail, Cn_Rud : Real := 0.0;
      Engine    : Engine_Kind := Piston;
      Prop_T0, Prop_Vmax : Real := 0.0;              --  piston/propeller
      Thrust_Mil, Thrust_AB, Thrust_Idle, Spool_Time : Real := 0.0;   --  jet
      Flap_Notches : Natural := 3;
      Flap_Max  : Real := 30.0;         --  deg
      Flap_Rate : Real := 3.0;          --  deg/s
      Retract   : Boolean := False;     --  retractable gear
      Gear_Time : Real := 5.0;
      Has_Speedbrake : Boolean := False;
      Mach_Effects : Boolean := False;
      FBW       : Boolean := False;     --  fly-by-wire control laws
      G_Max, G_Min, Alpha_Limit, Roll_Rate_Max : Real := 0.0;
      Gear_Height : Real := 1.15;
      Sit_Offset  : Real := 0.09;       --  oleo compression at rest
      Crash_Sink  : Real := 4.0;        --  m/s gear limit
      Contacts  : Contact_Array;
      N_Contacts : Natural := 0;
      Eye       : Vec3 := (0.45, -0.28, -0.82);
      Panel     : Panel_Kind := Six_Pack;
      Asi_Max, White_Lo, White_Hi, Green_Lo, Green_Hi, Yellow_Hi : Real := 0.0;   --  kt
      Chase_Dist : Real := 20.0;
      Air_Start_Kt : Real := 95.0;
      Air_Start_Throttle : Real := 0.62;
      --  helicopter (engine turboshaft): main rotor, tail rotor, fuselage drag, stability augmentation
      Rotor_R, Hub_H, Rotor_T_Max, Cyclic_Max : Real := 0.0;   --  m, m, N (full collective, sea level), deg
      Hub_K, Rotor_Damp : Real := 0.0;          --  hub moment per rad of disc tilt; rate damping (Nm s)
      Yaw_Pedal, Yaw_Damp, Torque_K : Real := 0.0;
      Drag_Fwd, Drag_Side, Drag_Vert : Real := 0.0;   --  equivalent flat-plate areas, m^2
      Flapback : Real := 0.0;                   --  disc tilt back per m/s of forward speed (rad)
      SAS      : Real := 0.0;                   --  0 = raw rotor, 1 = attitude / yaw-rate command
      --  airliner systems
      Engines   : Positive := 1;                --  for the engine display (thrust figures are totals)
      Detents   : Detent_Array := (others => 0.0);   --  flap angle per notch (deg); all 0 = evenly spaced
      Slat_Alpha : Real := 0.0;                 --  stall angle gained with slats out (any flap notch), deg
      Ground_Spoilers : Boolean := False;       --  spoilers deploy on touchdown when armed
      CL_Spoiler : Real := 0.0;                 --  lift change at full spoilers (negative)
      Reverse_Frac : Real := 0.0;               --  reverse thrust as a fraction of forward thrust
      Autobrake : Boolean := False;
      AP_Pitch, AP_Roll : Real := 1.0;          --  autopilot gain scales (stick per degree)
      Yaw_Damper : Real := 0.0;                 --  rudder per rad/s of yaw-rate change (0 = none)
      Takeoff_Flaps : Natural := 0;             --  flap notch selected when starting on the ground
      Flap_Curve : Real := 1.0;                 --  flap lift ~ fraction ** curve (Fowler flaps: < 1)
      Thrust_Mach : Real := 0.15;               --  jet thrust change per Mach (high-bypass fans lose thrust)
   end record;

   Current : Model;

   --  Load an aircraft data file; raises Constraint_Error with a message on error
   procedure Load_Model (Path : String);

   type Controls is record
      Elevator : Real := 0.0;   --  -1 push .. +1 pull
      Aileron  : Real := 0.0;   --  -1 left .. +1 right
      Rudder   : Real := 0.0;   --  -1 left .. +1 right
      Throttle : Real := 0.0;   --   0 .. 1 (jet: > 0.95 = afterburner)
      Trim     : Real := 0.0;   --  elevator trim, -0.5 .. 0.5
      Brake    : Real := 0.0;   --   0 .. 1 (toe brakes, both)
      Parking_Brake : Boolean := True;
      Flaps    : Natural := 0;  --  notch 0 .. Current.Flap_Notches
      Gear_Down  : Boolean := True;
      Spoiler_Arm : Boolean := False;     --  ground spoilers armed (airliners)
      Reversers  : Boolean := False;      --  thrust reversers (on the ground)
      Autobrake  : Natural := 0;          --  0 off, 1 low, 2 medium, 3 max
      Speedbrake : Boolean := False;
   end record;

   type State is record
      Lat, Lon : Real := 0.0;         --  deg
      Alt      : Real := 0.0;         --  CG altitude, m MSL
      V_NED    : Vec3 := Zero3;       --  ground velocity, m/s
      Q        : Quat;                --  body -> NED
      Omega    : Vec3 := Zero3;       --  body rates p, q, r (rad/s)
      Flap_Deg : Real := 0.0;         --  actual flap angle (moves slowly)
      Gear_Pos : Real := 1.0;         --  0 up .. 1 down
      Speedbrake_Pos : Real := 0.0;       --  speed brake / spoilers 0 .. 1
      Reverser_Pos   : Real := 0.0;
      Yaw_Rate_Lp    : Real := 0.0;       --  yaw damper washout filter
      N1       : Real := 0.0;         --  jet spool 0 .. 1
      Fbw_Int  : Real := 0.0;         --  FBW pitch integrator
      Afterburner : Boolean := False;
      --  surface positions actually used (after FBW), for the 3-D model
      Elev_Out, Ail_Out, Rud_Out : Real := 0.0;

      --  derived outputs (updated by Step)
      Roll, Pitch, Heading : Real := 0.0;   --  deg
      TAS, IAS_Kt, GS_Kt, Mach : Real := 0.0;
      Alpha, Beta : Real := 0.0;            --  deg
      VS_Fpm    : Real := 0.0;
      AGL       : Real := 0.0;
      Ground_Elev : Real := 0.0;
      Ground_Known : Boolean := False;
      On_Ground : Boolean := True;
      Stall_Warn : Boolean := False;
      G_Load    : Real := 1.0;
      RPM       : Real := 0.0;
      Thrust    : Real := 0.0;              --  N
      Crashed   : Boolean := False;
      Wind      : Vec3 := Zero3;            --  NED, m/s (includes gusts)
      Time      : Real := 0.0;
      --  failures (set by Failures): engines out (the left ones first: the
      --  live ones yaw the nose towards them), hydraulics (the flaps stay where
      --  they are, the gear moves only by the alternate gravity extension)
      Engines_Out : Natural := 0;
      Hyd_Failed  : Boolean := False;
      Gear_Alt    : Boolean := False;
   end record;

   --  Place the aircraft at rest on the ground (Ground_Elev = terrain height)
   procedure Reset (S : out State; Lat, Lon, Ground_Elev, Heading_Deg : Real);

   --  Advance the simulation by Dt seconds (internally sub-stepped)
   procedure Step (S : in out State; C : Controls; W : Weather.Conditions; Dt : Real);

   --  flap angle (deg) for a notch of the current aircraft
   function Flap_Angle (Notch : Natural) return Real;

   --  raised landing decks (roofs, platforms): solid from above within Radius
   procedure Add_Deck (Lat, Lon, Radius, Elev_M : Real);
   procedure Clear_Decks;

   --  load carried besides the aircraft's own mass
   Payload_Kg : Real := 0.0;

   function Gear_Height return Real is (Current.Gear_Height);

   --  Air density (kg/m^3) and speed of sound (m/s) at altitude, METAR-adjusted ISA
   procedure Atmosphere (W : Weather.Conditions; Alt : Real; Rho, Sound_Speed : out Real);
end Aircraft;
