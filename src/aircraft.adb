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

with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Numerics.Float_Random;
with Ada.Text_IO;            use Ada.Text_IO;
with Ada.Strings.Fixed;      use Ada.Strings.Fixed;
with Ada.Characters.Handling;
with Geo;
with Terrain;

package body Aircraft is

   G0    : constant := 9.80665;
   Kt    : constant := 0.514_444;

   Gen   : Ada.Numerics.Float_Random.Generator;
   Turb  : Vec3 := Zero3;     --  Gauss-Markov turbulence state (m/s, NED)

   function Gauss return Real is
      U1 : constant Real := Real'Max (Real (Ada.Numerics.Float_Random.Random (Gen)), 1.0E-9);
      U2 : constant Real := Real (Ada.Numerics.Float_Random.Random (Gen));
   begin
      return Sqrt (-2.0 * Log (U1)) * Cos (2.0 * Pi * U2);
   end Gauss;

   ------------------------------------------------------------------
   --  aircraft files:  "key value ..." lines, '#' comments
   ------------------------------------------------------------------
   procedure Load_Model (Path : String) is
      F : File_Type;
      M : Model;
      Line_No : Natural := 0;
   begin
      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            L : constant String := Get_Line (F);
            P : Natural := L'First;
            function Word return String is
               B : Natural;
            begin
               while P <= L'Last and then L (P) in ' ' | ASCII.HT loop P := P + 1; end loop;
               B := P;
               while P <= L'Last and then L (P) not in ' ' | ASCII.HT loop P := P + 1; end loop;
               return L (B .. P - 1);
            end Word;
            function Num return Real is (Real'Value (Word));
            function Rest return String is (Trim (L (P .. L'Last), Ada.Strings.Both));
            function Flag return Boolean is (Word in "1" | "yes" | "true");
         begin
            Line_No := Line_No + 1;
            if L'Length > 0 and then Trim (L, Ada.Strings.Both)'Length > 0
              and then Trim (L, Ada.Strings.Left) (Trim (L, Ada.Strings.Left)'First) /= '#'
            then
               declare
                  K : constant String := Ada.Characters.Handling.To_Lower (Word);
               begin
                  if    K = "name" then M.Name := To_Unbounded_String (Rest);
                  elsif K = "shape" then M.Shape := To_Unbounded_String (Word);
                  elsif K = "mass" then M.Mass := Num;
                  elsif K = "wing_area" then M.S_W := Num;
                  elsif K = "span" then M.B_W := Num;
                  elsif K = "chord" then M.C_W := Num;
                  elsif K = "inertia" then M.Ixx := Num; M.Iyy := Num; M.Izz := Num;
                  elsif K = "cl0" then M.CL0 := Num;
                  elsif K = "cl_alpha" then M.CL_A := Num;
                  elsif K = "cl_q" then M.CL_Q := Num;
                  elsif K = "cl_elev" then M.CL_Elev := Num;
                  elsif K = "cl_flap" then M.CL_Flap := Num;
                  elsif K = "alpha_stall" then M.Alpha_Stall := Num;
                  elsif K = "cd0" then M.CD0 := Num;
                  elsif K = "cd_flap" then M.CD_Flap := Num;
                  elsif K = "k_induced" then M.K_Ind := Num;
                  elsif K = "cd_gear" then M.CD_Gear := Num;
                  elsif K = "cd_speedbrake" then M.CD_Speedbrake := Num; M.Has_Speedbrake := True;
                  elsif K = "cy_beta" then M.CY_B := Num;
                  elsif K = "cy_rudder" then M.CY_Rud := Num;
                  elsif K = "croll_beta" then M.Cl_B := Num;
                  elsif K = "croll_p" then M.Cl_P := Num;
                  elsif K = "croll_r" then M.Cl_R := Num;
                  elsif K = "croll_aileron" then M.Cl_Ail := Num;
                  elsif K = "cm0" then M.Cm0 := Num;
                  elsif K = "cm_alpha" then M.Cm_A := Num;
                  elsif K = "cm_q" then M.Cm_Q := Num;
                  elsif K = "cm_elev" then M.Cm_Elev := Num;
                  elsif K = "cm_flap" then M.Cm_Flap := Num;
                  elsif K = "cm_stall" then M.Cm_Stall := Num;
                  elsif K = "cn_beta" then M.Cn_B := Num;
                  elsif K = "cn_p" then M.Cn_P := Num;
                  elsif K = "cn_r" then M.Cn_R := Num;
                  elsif K = "cn_aileron" then M.Cn_Ail := Num;
                  elsif K = "cn_rudder" then M.Cn_Rud := Num;
                  elsif K = "engine" then M.Engine := Engine_Kind'Value (Word);
                  elsif K = "prop" then M.Prop_T0 := Num; M.Prop_Vmax := Num;
                  elsif K = "jet" then
                     M.Thrust_Idle := Num; M.Thrust_Mil := Num; M.Thrust_AB := Num; M.Spool_Time := Num;
                  elsif K = "flaps" then M.Flap_Notches := Natural'Value (Word); M.Flap_Max := Num;
                     M.Flap_Rate := Num;
                  elsif K = "retractable_gear" then M.Retract := True; M.Gear_Time := Num;
                  elsif K = "mach_effects" then M.Mach_Effects := Flag;
                  elsif K = "fbw" then
                     M.FBW := True; M.G_Max := Num; M.G_Min := Num; M.Alpha_Limit := Num;
                     M.Roll_Rate_Max := Num;
                  elsif K = "gear_height" then M.Gear_Height := Num; M.Sit_Offset := Num;
                  elsif K = "crash_sink" then M.Crash_Sink := Num;
                  elsif K = "contact" then
                     if M.N_Contacts < Max_Contacts then
                        M.N_Contacts := M.N_Contacts + 1;
                        declare
                           Ct : Contact renames M.Contacts (M.N_Contacts);
                           X : constant Real := Num;
                           Y : constant Real := Num;
                           Z : constant Real := Num;
                        begin
                           Ct.P := (X, Y, Z);
                           Ct.K := Num;
                           Ct.C := Num;
                           Ct.Mu_Lat := Num;
                           declare
                              Kind : constant String := Word;
                           begin
                              Ct.Wheel := Kind in "nose" | "main";
                              Ct.Skid := Kind = "skid";
                              Ct.Steer := Kind = "nose";
                              Ct.Brake := Kind = "main";
                           end;
                        end;
                     end if;
                  elsif K = "eye" then M.Eye := (Num, Num, Num);
                  elsif K = "panel" then M.Panel := Panel_Kind'Value (Word);
                  elsif K = "asi" then
                     M.Asi_Max := Num; M.White_Lo := Num; M.White_Hi := Num; M.Green_Lo := Num;
                     M.Green_Hi := Num; M.Yellow_Hi := Num;
                  elsif K = "chase_distance" then M.Chase_Dist := Num;
                  elsif K = "rotor" then
                     M.Rotor_R := Num; M.Hub_H := Num; M.Rotor_T_Max := Num; M.Cyclic_Max := Num;
                  elsif K = "rotor_hub" then M.Hub_K := Num; M.Rotor_Damp := Num;
                  elsif K = "tail_rotor" then M.Yaw_Pedal := Num; M.Yaw_Damp := Num; M.Torque_K := Num;
                  elsif K = "fuselage_drag" then M.Drag_Fwd := Num; M.Drag_Side := Num; M.Drag_Vert := Num;
                  elsif K = "flapback" then M.Flapback := Num;
                  elsif K = "sas" then M.SAS := Num;
                  elsif K = "engines" then M.Engines := Positive'Value (Word);
                  elsif K = "flap_detents" then
                     --  angle per notch after 0: "flap_detents 1 2 5 10 15 25 30 40"
                     declare
                        N : Natural := 0;
                     begin
                        while N < 10 loop
                           declare
                              W : constant String := Word;
                           begin
                              exit when W = "" or else W (W'First) = '#';
                              N := N + 1;
                              M.Detents (N) := Real'Value (W);
                           end;
                        end loop;
                        M.Flap_Notches := N;
                        M.Flap_Max := M.Detents (N);
                     end;
                  elsif K = "slats" then M.Slat_Alpha := Num;
                  elsif K = "autopilot" then M.AP_Pitch := Num; M.AP_Roll := Num;
                  elsif K = "jet_mach" then M.Thrust_Mach := Num;
                  elsif K = "flap_curve" then M.Flap_Curve := Num;
                  elsif K = "takeoff_flaps" then M.Takeoff_Flaps := Natural'Value (Word);
                  elsif K = "yaw_damper" then M.Yaw_Damper := Num;
                  elsif K = "ground_spoilers" then M.Ground_Spoilers := True; M.CL_Spoiler := Num;
                  elsif K = "reversers" then M.Reverse_Frac := Num;
                  elsif K = "autobrake" then M.Autobrake := Flag;
                  elsif K = "air_start" then M.Air_Start_Kt := Num; M.Air_Start_Throttle := Num;
                  else
                     Put_Line (Path & ":" & Line_No'Image & ": unknown key " & K);
                  end if;
               end;
            end if;
         exception
            when Constraint_Error =>
               Close (F);
               raise Constraint_Error with Path & ": bad value on line" & Line_No'Image;
         end;
      end loop;
      Close (F);
      Current := M;
      Put_Line ("Aircraft: " & To_String (M.Name));
   end Load_Model;

   ------------------------------------------------------------------
   Last_Ground : Real := 0.0;

   type Deck is record
      Lat, Lon, Radius, Elev : Real := 0.0;
   end record;
   Decks   : array (1 .. 8) of Deck;
   N_Decks : Natural := 0;

   procedure Add_Deck (Lat, Lon, Radius, Elev_M : Real) is
   begin
      if N_Decks < Decks'Last then
         N_Decks := N_Decks + 1;
         Decks (N_Decks) := (Lat, Lon, Radius, Elev_M);
      end if;
   end Add_Deck;

   procedure Clear_Decks is
   begin
      N_Decks := 0;
   end Clear_Decks;

   --  the ground under Alt (m)
   procedure Ground (Lat, Lon, Alt : Real; H : out Real; Known : out Boolean) is
   begin
      Terrain.Height_At (Lat, Lon, H, Known);
      if Known then
         Last_Ground := H;
      else
         H := Last_Ground;
      end if;
      for K in 1 .. N_Decks loop
         if Alt > Decks (K).Elev - 1.5 and then abs (Lat - Decks (K).Lat) < 0.001
           and then Geo.Distance (Lat, Lon, Decks (K).Lat, Decks (K).Lon) < Decks (K).Radius
         then
            H := Real'Max (H, Decks (K).Elev);
         end if;
      end loop;
   end Ground;

   procedure Reset (S : out State; Lat, Lon, Ground_Elev, Heading_Deg : Real) is
   begin
      S := (others => <>);
      S.Lat := Lat;
      S.Lon := Lon;
      Last_Ground := Ground_Elev;
      S.Alt := Ground_Elev + Current.Gear_Height - Current.Sit_Offset;
      S.Q := From_Euler (0.0, 0.0, Heading_Deg * Deg);
      S.Heading := Heading_Deg;
      S.Ground_Elev := Ground_Elev;
      Turb := Zero3;
   end Reset;

   --  ISA atmosphere adjusted to METAR temperature and QNH, with stratosphere
   procedure Atmosphere (W : Weather.Conditions; Alt : Real; Rho, Sound_Speed : out Real) is
      T0_K  : constant Real := W.Temp_C + 273.15 + 0.0065 * W.Station_Elev;
      P0    : constant Real := W.QNH_HPa * 100.0;
      H_Trop : constant := 11_000.0;
      T_Trop : constant Real := T0_K - 0.0065 * H_Trop;
      T, P  : Real;
   begin
      if Alt <= H_Trop then
         T := T0_K - 0.0065 * Real'Max (Alt, -500.0);
         P := P0 * (T / T0_K) ** 5.2559;
      else
         T := T_Trop;
         P := P0 * (T_Trop / T0_K) ** 5.2559 * Exp (-G0 / (287.05 * T_Trop) * (Alt - H_Trop));
      end if;
      Rho := P / (287.05 * T);
      Sound_Speed := Sqrt (1.4 * 287.05 * T);
   end Atmosphere;

   function Smooth (E0, E1, X : Real) return Real is
      T : constant Real := Clamp ((X - E0) / (E1 - E0), 0.0, 1.0);
   begin
      return T * T * (3.0 - 2.0 * T);
   end Smooth;

   ------------------------------------------------------------------
   --  helicopter: main rotor (thrust along the tilted disc), tail rotor, fuselage
   ------------------------------------------------------------------
   procedure Rotor_Forces (S : in out State; C : Controls; M : Model; Rt : Mat3; Wind : Vec3;
                           Rho, A_Snd, Dt : Real; F_B, M_B : out Vec3) is
      pragma Unreferenced (Dt);
      V_B   : constant Vec3 := Rt * (S.V_NED - Wind);      --  airflow in body axes (x fwd, y right, z down)
      V     : constant Real := Length (V_B);
      V_Hor : constant Real := Sqrt (V_B.X ** 2 + V_B.Y ** 2);
      Coll  : constant Real := Clamp (C.Throttle, 0.0, 1.0);
      Dens  : constant Real := Rho / 1.225;
      Phi   : constant Real := S.Roll * Deg;
      Theta : constant Real := S.Pitch * Deg;
      G     : constant Real := M.SAS;
      --  thrust: collective, density, effective translational lift, ground effect, inflow
      --  climbing (relative to the air) reduces the blade angle of attack, sinking increases it
      Climb : constant Real := -(S.V_NED.Z - Wind.Z);
      ETL   : constant Real := 1.0 + 0.18 * Smooth (4.0, 12.0, V_Hor) - 0.10 * Smooth (35.0, 65.0, V_Hor);
      H_Rot : constant Real := Real'Max (S.AGL + M.Gear_Height + M.Hub_H, 0.0);
      IGE   : constant Real := 1.0 + 0.16 * (1.0 - Clamp (H_Rot / (2.0 * M.Rotor_R), 0.0, 1.0));
      Inflow : constant Real := Clamp (1.0 - 0.075 * Climb, 0.55, 1.35);
      --  vortex ring state: sinking fast into your own downwash at low airspeed
      VRS   : constant Real := 1.0 - 0.35 * Smooth (3.0, 6.0, -Climb) * (1.0 - Smooth (6.0, 14.0, V_Hor));
      --  retreating blade stall limits the top speed (about 120 - 140 kt): less thrust,
      --  nose up, roll towards the retreating side (left, anticlockwise rotor)
      RBS   : constant Real := Smooth (60.0, 72.0, V_Hor);
      T     : constant Real := M.Rotor_T_Max * (0.04 + 0.96 * Coll) * Dens * ETL * IGE * Inflow * VRS
        * (1.0 - 0.25 * RBS);
      --  cyclic -> disc tilt (a1 longitudinal: + = aft, b1 lateral: + = right); with SAS the stick
      --  commands an attitude and the rates are damped
      Att_P : constant Real := Clamp (C.Elevator + C.Trim, -1.0, 1.0) * 20.0 * Deg;
      Att_R : constant Real := C.Aileron * 30.0 * Deg;
      Cyc_P : constant Real := (1.0 - G) * Clamp (C.Elevator + C.Trim, -1.0, 1.0)
        + G * Clamp (4.0 * (Att_P - Theta) - 1.4 * S.Omega.Y, -1.0, 1.0);
      Cyc_R : constant Real := (1.0 - G) * C.Aileron
        + G * Clamp (3.2 * (Att_R - Phi) - 1.1 * S.Omega.X, -1.0, 1.0);
      A1    : constant Real := Cyc_P * M.Cyclic_Max * Deg + M.Flapback * V_B.X;
      B1    : constant Real := Cyc_R * M.Cyclic_Max * Deg - M.Flapback * V_B.Y;
      N_D   : constant Vec3 := Normalize ((-Sin (A1), Sin (B1), -Cos (A1) * Cos (B1)));   --  disc normal (up)
      F_Rot : constant Vec3 := N_D * T;
      Hub   : constant Vec3 := (0.0, 0.0, -M.Hub_H);
      --  torque: changes with collective away from the hover setting; pedals (tail rotor) and the fin
      Torque : constant Real := M.Torque_K * (T / (M.Mass * G0) - 1.0);
      R_Cmd  : constant Real := C.Rudder * 50.0 * Deg;
      Pedal  : constant Real := (1.0 - G) * C.Rudder + G * Clamp (1.6 * (R_Cmd - S.Omega.Z), -1.0, 1.0);
      Beta   : constant Real := (if V > 2.0 then Arcsin (Clamp (V_B.Y / V, -1.0, 1.0)) else 0.0);
      --  the fin turns the nose into the airflow (sideslip to the right -> nose right)
      Fin    : constant Real := 0.5 * Rho * V * V * 2.4 * 6.5 * Beta * Smooth (5.0, 20.0, V);
      --  fuselage drag (flat plates per axis)
      Drag   : constant Vec3 := (-0.5 * Rho * abs V_B.X * V_B.X * M.Drag_Fwd,
                                 -0.5 * Rho * abs V_B.Y * V_B.Y * M.Drag_Side,
                                 -0.5 * Rho * abs V_B.Z * V_B.Z * M.Drag_Vert);
   begin
      F_B := F_Rot + Drag;
      M_B := Cross (Hub, F_Rot)
        + (M.Hub_K * B1 - M.Rotor_Damp * S.Omega.X - 0.5 * M.Hub_K * 0.1 * RBS,
           M.Hub_K * (-A1) - M.Rotor_Damp * S.Omega.Y + M.Hub_K * 0.06 * RBS,
           Torque * (1.0 - 0.8 * G) + M.Yaw_Pedal * Pedal - M.Yaw_Damp * S.Omega.Z + Fin);
      S.Elev_Out := Cyc_P;
      S.Ail_Out := Cyc_R;
      S.Rud_Out := Pedal;
      S.Thrust := T;
      S.TAS := V;
      S.Mach := V / A_Snd;
      S.IAS_Kt := V_Hor * Sqrt (Dens) / Kt;      --  pitot reads forward speed only
      S.Alpha := 0.0;
      S.Beta := Beta / Deg;
      S.Stall_Warn := VRS < 0.85;                 --  warn of vortex ring state
      S.N1 := 1.0;
      S.RPM := 100.0 * (1.0 - 0.03 * Coll);     --  rotor rpm %, the governor droops a little
   end Rotor_Forces;

   procedure Sub_Step (S : in out State; C : Controls; W : Weather.Conditions; Dt : Real) is
      M     : Model renames Current;
      R     : constant Mat3 := To_Mat3 (S.Q);     --  body -> NED
      Rt    : constant Mat3 := Transpose (R);
      Gnd   : Real;
      Known : Boolean;
      Rho, A_Snd : Real;
      Wind  : Vec3;
      F_B   : Vec3 := Zero3;     --  body forces
      M_B   : Vec3 := Zero3;     --  body moments
      F_N   : Vec3 := (0.0, 0.0, (M.Mass + Payload_Kg) * G0);   --  NED forces (gravity)
      Flap_Frac : constant Real := (if M.Flap_Max > 0.0 then S.Flap_Deg / M.Flap_Max else 0.0);
      On_Gnd : Boolean := False;
      Elev, Ail, Rud : Real;
   begin
      Ground (S.Lat, S.Lon, S.Alt, Gnd, Known);
      S.Ground_Elev := Gnd;
      S.Ground_Known := Known;
      S.AGL := S.Alt - M.Gear_Height - Gnd;
      Atmosphere (W, S.Alt, Rho, A_Snd);

      --  turbulence: first-order Gauss-Markov process per axis
      declare
         Sigma : constant Real := Weather.Turbulence_Sigma (W, Real'Max (S.AGL, 0.0), S.Alt);
         Vel   : constant Real := Real'Max (Length (S.V_NED), 20.0);
         Tau   : constant Real := (if S.AGL < 300.0 then 150.0 else 400.0) / Vel;
         K     : constant Real := Sigma * Sqrt (2.0 * Dt / Tau);
         D     : constant Real := Dt / Tau;
      begin
         Turb := (Turb.X * (1.0 - D) + K * Gauss, Turb.Y * (1.0 - D) + K * Gauss,
                  Turb.Z * (1.0 - D) + 0.6 * K * Gauss);
      end;
      Wind := Weather.Wind_NED (W, Real'Max (S.AGL, 0.0)) + Turb * Clamp (S.AGL / 20.0, 0.15, 1.0);
      S.Wind := Wind;

      if M.Engine = Turboshaft then
         Rotor_Forces (S, C, M, Rt, Wind, Rho, A_Snd, Dt, F_B, M_B);
      else
      --  aerodynamics
      declare
         V_B   : constant Vec3 := Rt * (S.V_NED - Wind);
         V     : constant Real := Length (V_B);
         Va    : constant Real := Real'Max (V, 5.0);
         Alpha : constant Real := (if V > 0.5 then Atan2 (V_B.Z, V_B.X) else 0.0);
         Beta  : constant Real := (if V > 0.5 then Arcsin (Clamp (V_B.Y / V, -1.0, 1.0)) else 0.0);
         Qbar  : constant Real := 0.5 * Rho * V * V;
         Mach  : constant Real := V / A_Snd;
         Ph    : constant Real := S.Omega.X * M.B_W / (2.0 * Va);
         Qh    : constant Real := S.Omega.Y * M.C_W / (2.0 * Va);
         Rh    : constant Real := S.Omega.Z * M.B_W / (2.0 * Va);
         A_Stall : constant Real :=
           (M.Alpha_Stall - 2.0 * Flap_Frac + M.Slat_Alpha * Clamp (S.Flap_Deg / 0.5, 0.0, 1.0)) * Deg;
         Sigma : constant Real := 1.0 / (1.0 + Exp (-(abs Alpha - A_Stall) / 0.025));
         --  supersonic: lift slope falls, aerodynamic centre moves aft (more pitch stability)
         Mach_CL : constant Real := (if M.Mach_Effects then 1.0 - 0.35 * Smooth (1.0, 2.0, Mach) else 1.0);
         Mach_Cm : constant Real := (if M.Mach_Effects then 1.0 + 2.0 * Smooth (0.9, 1.4, Mach) else 1.0);
         CD_Wave : constant Real :=
           (if M.Mach_Effects then 0.028 * Smooth (0.85, 1.05, Mach) - 0.006 * Smooth (1.2, 2.0, Mach) else 0.0);
         CL_Lin : constant Real := (M.CL0 + M.CL_A * Alpha) * Mach_CL
           + M.CL_Flap * (if Flap_Frac > 0.0 then Flap_Frac ** M.Flap_Curve else 0.0);
         CL_Fp  : constant Real := 1.8 * Sin (Alpha) * Cos (Alpha);
         Ca    : constant Real := Cos (Alpha);
         Sa    : constant Real := Sin (Alpha);
         Thrust : Real;
         Asym   : Real := 0.0;        --  yaw moment from engines out on one side
      begin
         --  control laws ------------------------------------------------------
         if M.FBW and then V > 40.0 then
            declare
               --  gain scheduling: surface effectiveness grows with dynamic pressure
               Sched : constant Real := Clamp (20_000.0 / Real'Max (Qbar, 1.0), 0.15, 6.0);
               Stick : constant Real := Clamp (C.Elevator + C.Trim, -1.0, 1.0);
               N_Cmd : constant Real :=
                 (if Stick >= 0.0 then 1.0 + Stick * (M.G_Max - 1.0) else 1.0 + Stick * (1.0 - M.G_Min));
               Phi   : constant Real := S.Roll * Deg;
               Theta : constant Real := S.Pitch * Deg;
               --  g command: feed-forward pitch rate plus load-factor feedback
               Q_Cmd0 : constant Real := (N_Cmd - Cos (Phi) * Cos (Theta)) * G0 / Real'Max (V, 60.0)
                 + 0.04 * (N_Cmd - S.G_Load);
               --  angle-of-attack limiter
               Q_Lim : constant Real := 2.0 * (M.Alpha_Limit * Deg - Alpha);
               --  gear down (takeoff/landing mode): gentle pitch-rate command
               Q_Max : constant Real := (if S.Gear_Pos > 0.5 then 0.15 else 0.6);
               Q_Cmd : constant Real := Clamp (Real'Min (Q_Cmd0, Q_Lim), -Q_Max, Q_Max);
               Err_Q : constant Real := Q_Cmd - S.Omega.Y;
               P_Cmd : constant Real := C.Aileron * M.Roll_Rate_Max * Deg
                 * Clamp (Qbar / 8_000.0, 0.25, 1.0);
            begin
               if S.On_Ground then
                  --  on the wheels the integrator must not wind up against the ground
                  S.Fbw_Int := Clamp (S.Fbw_Int + 1.5 * Err_Q * Sched * Dt, -0.15, 0.15);
               else
                  S.Fbw_Int := Clamp (S.Fbw_Int + 1.5 * Err_Q * Sched * Dt, -1.0, 1.0);
               end if;
               Elev := Clamp (0.6 * Err_Q * Sched + S.Fbw_Int, -1.0, 1.0);
               Ail := Clamp (0.35 * (P_Cmd - S.Omega.X) * Sched, -1.0, 1.0);
               --  yaw damper and sideslip suppression, pedals still active
               Rud := (if S.On_Ground then C.Rudder
                       else Clamp (0.6 * C.Rudder + (-0.6 * S.Omega.Z + 2.0 * Beta + 0.2 * S.Omega.X * Sa) * Sched,
                                   -1.0, 1.0));
            end;
         else
            Elev := Clamp (C.Elevator + C.Trim, -1.0, 1.0);
            Ail := C.Aileron;
            Rud := C.Rudder;
            if M.Yaw_Damper > 0.0 and then not S.On_Ground then
               --  yaw damper: oppose changes of the yaw rate (washout, so steady turns are left alone)
               S.Yaw_Rate_Lp := S.Yaw_Rate_Lp + (S.Omega.Z - S.Yaw_Rate_Lp) * Clamp (Dt / 3.0, 0.0, 1.0);
               Rud := Clamp (Rud - M.Yaw_Damper * (S.Omega.Z - S.Yaw_Rate_Lp), -1.0, 1.0);
            end if;
            if M.FBW then
               S.Fbw_Int := Clamp (C.Trim, -1.0, 1.0);
            end if;
         end if;
         S.Elev_Out := Elev;
         S.Ail_Out := Ail;
         S.Rud_Out := Rud;

         --  engine ------------------------------------------------------------
         case M.Engine is
            when Piston =>
               declare
                  Thr_Eff : constant Real := 0.03 + 0.97 * Clamp (C.Throttle, 0.0, 1.0);
               begin
                  Thrust := Thr_Eff * M.Prop_T0 * Real'Max (1.0 - V_B.X / M.Prop_Vmax, 0.0) * (Rho / 1.225);
                  S.RPM := 650.0 + 1900.0 * Clamp (C.Throttle, 0.0, 1.0) + 8.0 * V;
                  S.N1 := S.RPM / 2700.0;
               end;
            when Jet =>
               declare
                  Target : constant Real := Clamp (C.Throttle / 0.95, 0.0, 1.0);
                  Dens   : constant Real := (Rho / 1.225) ** 0.8;
                  AB_On  : constant Boolean :=
                    M.Thrust_AB > M.Thrust_Mil and then C.Throttle > 0.955 and then S.N1 > 0.97;
               begin
                  S.N1 := S.N1 + (Target - S.N1) * Clamp (Dt / M.Spool_Time, 0.0, 1.0);
                  Thrust := (M.Thrust_Idle + (M.Thrust_Mil - M.Thrust_Idle) * S.N1 ** 2) * Dens
                    * Real'Max (0.3, 1.0 + M.Thrust_Mach * Mach);
                  if AB_On then
                     Thrust := Thrust + (M.Thrust_AB - M.Thrust_Mil) * Dens * (1.0 + 0.7 * Mach)
                       * Clamp ((C.Throttle - 0.955) / 0.045, 0.3, 1.0);
                  end if;
                  S.Afterburner := AB_On;
                  --  reversers: the fan air goes forward (most effective at high N1)
                  Thrust := Thrust * (1.0 - S.Reverser_Pos * (1.0 + M.Reverse_Frac));
                  S.RPM := 60.0 + 40.0 * S.N1;     --  shown as % N1
               end;
            when Turboshaft =>
               Thrust := 0.0;                    --  rotor forces are computed in Rotor_Forces
         end case;
         --  failed engines give nothing (a windmilling one a little drag); the live
         --  ones on the other side yaw the aircraft towards the dead one
         if S.Engines_Out > 0 and then M.Engine /= Turboshaft then
            declare
               Live : constant Natural := Natural'Max (0, M.Engines - S.Engines_Out);
               Per  : constant Real := Thrust / Real (M.Engines);
            begin
               Thrust := Per * Real (Live) - 0.02 * M.Thrust_Mil * Real (M.Engines - Live) / Real (M.Engines)
                 * Clamp (V / 100.0, 0.0, 1.0);
               if Live > 0 and then Live < M.Engines then
                  Asym := -Per * Real (M.Engines - Live) * 0.15 * M.B_W;
               end if;
               if Live = 0 and then M.Engine = Piston then
                  S.RPM := 8.0 * V;              --  the propeller windmills
               end if;
            end;
         end if;
         S.Thrust := Thrust;

         declare
            CL : constant Real := (1.0 - Sigma) * CL_Lin + Sigma * CL_Fp + M.CL_Q * Qh + M.CL_Elev * Elev
              + M.CL_Spoiler * S.Speedbrake_Pos;
            CD : constant Real := M.CD0 + CD_Wave + M.CD_Flap * Flap_Frac + M.CD_Gear * S.Gear_Pos
              + M.CD_Speedbrake * S.Speedbrake_Pos
              + M.K_Ind * CL_Lin * CL_Lin * (1.0 - Sigma) + Sigma * 1.5 * Sa ** 2 + 0.17 * Beta * Beta;
            CY : constant Real := M.CY_B * Beta + M.CY_Rud * Rud;
            C_Roll : constant Real := M.Cl_B * Beta + M.Cl_P * (1.0 - 0.6 * Sigma) * Ph + M.Cl_R * Rh
              + M.Cl_Ail * Ail * (1.0 - 0.5 * Sigma);
            C_Pitch : constant Real := M.Cm0 + M.Cm_A * Alpha * Mach_Cm + M.Cm_Q * Qh + M.Cm_Elev * Elev
              + M.Cm_Flap * Flap_Frac + M.Cm_Stall * Sigma;
            C_Yaw : constant Real := M.Cn_B * Beta + M.Cn_P * Ph + M.Cn_R * Rh + M.Cn_Ail * Ail + M.Cn_Rud * Rud;
            --  propwash keeps the rudder/elevator alive at low speed (propeller aircraft)
            Wash : constant Real :=
              (if M.Engine = Piston
               then 0.5 * Rho * 15.0 * 15.0 * (0.03 + 0.97 * Clamp (C.Throttle, 0.0, 1.0))
                    * (1.0 - Clamp (V / 30.0, 0.0, 1.0))
               else 0.0);
         begin
            F_B := (Qbar * M.S_W * (-CD * Ca + CL * Sa) + Thrust,
                    Qbar * M.S_W * CY,
                    Qbar * M.S_W * (-CD * Sa - CL * Ca));
            M_B := (Qbar * M.S_W * M.B_W * C_Roll,
                    Qbar * M.S_W * M.C_W * C_Pitch + Wash * M.S_W * M.C_W * M.Cm_Elev * Elev * 0.5,
                    Qbar * M.S_W * M.B_W * C_Yaw + Wash * M.S_W * M.B_W * M.Cn_Rud * Rud + Asym);
         end;
         S.TAS := V;
         S.Mach := Mach;
         S.IAS_Kt := V * Sqrt (Rho / 1.225) / Kt;
         S.Alpha := Alpha / Deg;
         S.Beta := Beta / Deg;
         S.Stall_Warn := Alpha > A_Stall - 3.0 * Deg and then V > 3.0;
      end;
      end if;

      --  ground contacts
      if S.AGL < 15.0 then
         for I in 1 .. M.N_Contacts loop
            declare
               K     : Contact renames M.Contacts (I);
               Gear_Ok : constant Boolean := not K.Wheel or else S.Gear_Pos > 0.95;
               --  retracted wheels: the belly takes the load near the CG
               P_B   : constant Vec3 :=
                 (if Gear_Ok then K.P else (K.P.X * 0.8, K.P.Y * 0.3, M.Gear_Height * 0.45));
               P_N   : constant Vec3 := R * P_B;
               Pt_Alt : constant Real := S.Alt - P_N.Z;
               Pen   : constant Real := Gnd - Pt_Alt;
               Wheel : constant Boolean := K.Wheel and then Gear_Ok;
            begin
               if Pen > 0.0 then
                  declare
                     V_P   : constant Vec3 := S.V_NED + R * Cross (S.Omega, P_B);
                     N     : constant Real := Real'Max (K.K * Pen + K.C * V_P.Z, 0.0);
                     Fwd_B : constant Vec3 := R * (1.0, 0.0, 0.0);
                     Steer : constant Real :=
                       (if K.Steer and Wheel then C.Rudder * Real'Max
                           (12.0 * Deg * Clamp (1.0 - S.TAS / 40.0, 0.2, 1.0),
                            --  slow, as with the tiller: up to 60 degrees, but at most 1.5 m/s2 sideways
                            Real'Min (60.0 * Deg, Arctan (1.5 * Real'Max (K.P.X, 1.0) / Real'Max (S.TAS ** 2, 1.0))))
                        else 0.0);
                     Hdg   : constant Real := Atan2 (Fwd_B.Y, Fwd_B.X) + Steer;
                     Fw    : constant Vec3 := (Cos (Hdg), Sin (Hdg), 0.0);
                     Sd    : constant Vec3 := (-Sin (Hdg), Cos (Hdg), 0.0);
                     V_Lon : constant Real := Dot (V_P, Fw);
                     V_Lat : constant Real := Dot (V_P, Sd);
                     --  autobrake after touchdown with the thrust at idle
                     Auto  : constant Real :=
                       (if M.Autobrake and then C.Autobrake > 0 and then C.Throttle < 0.15 and then S.TAS > 8.0
                        then (case C.Autobrake is when 1 => 0.3, when 2 => 0.55, when others => 1.0) else 0.0);
                     Brk   : constant Real :=
                       (if K.Brake and Wheel then Real'Max (Real'Max (C.Brake, Auto), (if C.Parking_Brake then 1.0 else 0.0))
                        else 0.0);
                     Mu_L  : constant Real := (if Wheel then 0.02 + 0.65 * Brk elsif K.Skid then 0.55 else 0.45);
                     F_Lon : constant Real := -N * Mu_L * Tanh (V_Lon / 0.15);
                     F_Lat : constant Real := -N * (if Wheel then K.Mu_Lat else 0.45) * Tanh (V_Lat / 0.15);
                     F     : constant Vec3 := F_Lon * Fw + F_Lat * Sd + (0.0, 0.0, -N);
                  begin
                     F_N := F_N + F;
                     M_B := M_B + Cross (P_B, Rt * F);
                     if Wheel or else K.Skid then
                        On_Gnd := True;
                        if V_P.Z > M.Crash_Sink then
                           S.Crashed := True;     --  hard landing, gear collapse
                        end if;
                     elsif K.Wheel then
                        --  gear-up landing: survivable belly slide when gentle
                        On_Gnd := True;
                        if V_P.Z > 2.0 then
                           S.Crashed := True;
                        end if;
                     elsif Length (V_P) > 8.0 or else V_P.Z > 2.5 then
                        S.Crashed := True;        --  wing / tail / prop strike
                     end if;
                  end;
               end if;
            end;
         end loop;
      end if;
      S.On_Ground := On_Gnd;

      --  integrate translational motion (NED, flat-earth locally)
      declare
         Acc : constant Vec3 := (F_N + R * F_B) / (M.Mass + Payload_Kg);
         R_M, R_N : Real;
      begin
         S.G_Load := -Vec3'(Rt * (Acc - (0.0, 0.0, G0))).Z / G0;
         S.V_NED := S.V_NED + Acc * Dt;
         Geo.Radii (S.Lat, R_M, R_N);
         S.Lat := S.Lat + S.V_NED.X / (R_M + S.Alt) * Dt / Deg;
         S.Lon := S.Lon + S.V_NED.Y / ((R_N + S.Alt) * Cos (S.Lat * Deg)) * Dt / Deg;
         S.Alt := S.Alt - S.V_NED.Z * Dt;
         if S.Lon > 180.0 then
            S.Lon := S.Lon - 360.0;
         elsif S.Lon < -180.0 then
            S.Lon := S.Lon + 360.0;
         end if;
         S.Lat := Clamp (S.Lat, -89.9, 89.9);

         --  rotational motion (Euler's equations, diagonal inertia)
         declare
            P : Real renames S.Omega.X;
            Q : Real renames S.Omega.Y;
            Rr : Real renames S.Omega.Z;
            Pd : constant Real := (M_B.X - (M.Izz - M.Iyy) * Q * Rr) / M.Ixx;
            Qd : constant Real := (M_B.Y - (M.Ixx - M.Izz) * Rr * P) / M.Iyy;
            Rd : constant Real := (M_B.Z - (M.Iyy - M.Ixx) * P * Q) / M.Izz;
            --  transport rate: the local NED frame turns as we move over the Earth
            Tr : constant Vec3 := (S.V_NED.Y / (R_N + S.Alt), -S.V_NED.X / (R_M + S.Alt),
                                   -S.V_NED.Y * Tan (S.Lat * Deg) / (R_N + S.Alt));
         begin
            S.Omega := S.Omega + (Pd, Qd, Rd) * Dt;
            S.Q := Integrate (S.Q, S.Omega - Rt * Tr, Dt);
         end;
      end;
   end Sub_Step;

   procedure Step (S : in out State; C : Controls; W : Weather.Conditions; Dt : Real) is
      M  : Model renames Current;
      H  : constant Real := 1.0 / 800.0;
      N  : constant Positive := Positive'Max (1, Integer (Real'Min (Dt, 0.1) / H));
      Hs : constant Real := Real'Min (Dt, 0.1) / Real (N);
      Target_Flap : constant Real := Flap_Angle (C.Flaps);
      --  spoilers: flight detent half out; on the ground (armed or flight detent, thrust at idle) all out
      Ground_Spoil : constant Boolean :=
        M.Ground_Spoilers and then S.On_Ground and then (C.Spoiler_Arm or C.Speedbrake) and then C.Throttle < 0.15;
      Target_Spoil : constant Real :=
        (if not M.Has_Speedbrake then 0.0 elsif Ground_Spoil then 1.0
         elsif C.Speedbrake then (if M.Ground_Spoilers then 0.5 else 1.0) else 0.0);
      Target_Rev : constant Real := (if C.Reversers and then S.On_Ground and then M.Reverse_Frac > 0.0 then 1.0 else 0.0);
      Target_Gear : constant Real := (if not M.Retract or else C.Gear_Down then 1.0 else 0.0);
   begin
      if S.Crashed then
         S.V_NED := Zero3;
         S.Omega := Zero3;
         return;
      end if;
      for I in 1 .. N loop
         if not S.Hyd_Failed then
            S.Flap_Deg := S.Flap_Deg + Clamp (Target_Flap - S.Flap_Deg, -M.Flap_Rate * Hs, M.Flap_Rate * Hs);
         end if;
         --  the gear cannot retract while the weight is on the wheels
         if S.Hyd_Failed then
            if S.Gear_Alt then
               S.Gear_Pos := Real'Min (1.0, S.Gear_Pos + Hs / 25.0);     --  falls down by its weight
            end if;
         elsif not (S.On_Ground and Target_Gear < S.Gear_Pos) then
            S.Gear_Pos := S.Gear_Pos + Clamp (Target_Gear - S.Gear_Pos, -Hs / M.Gear_Time, Hs / M.Gear_Time);
         end if;
         S.Speedbrake_Pos := S.Speedbrake_Pos + Clamp (Target_Spoil - S.Speedbrake_Pos, -Hs, 1.5 * Hs);
         S.Reverser_Pos := S.Reverser_Pos + Clamp (Target_Rev - S.Reverser_Pos, -0.5 * Hs, 0.5 * Hs);
         Sub_Step (S, C, W, Hs);
         S.Time := S.Time + Hs;
         exit when S.Crashed;
      end loop;
      declare
         Roll, Pitch, Yaw : Real;
      begin
         To_Euler (S.Q, Roll, Pitch, Yaw);
         S.Roll := Roll / Deg;
         S.Pitch := Pitch / Deg;
         S.Heading := Yaw / Deg;
         if S.Heading < 0.0 then
            S.Heading := S.Heading + 360.0;
         end if;
      end;
      S.GS_Kt := Sqrt (S.V_NED.X ** 2 + S.V_NED.Y ** 2) / Kt;
      S.VS_Fpm := -S.V_NED.Z / 0.3048 * 60.0;
   end Step;

   function Flap_Angle (Notch : Natural) return Real is
      M : Model renames Current;
      N : constant Natural := Natural'Min (Notch, M.Flap_Notches);
   begin
      if M.Flap_Notches = 0 then
         return 0.0;
      elsif M.Detents (M.Flap_Notches) > 0.0 then
         return M.Detents (N);
      end if;
      return Real (N) * M.Flap_Max / Real (M.Flap_Notches);
   end Flap_Angle;

begin
   Ada.Numerics.Float_Random.Reset (Gen, 4711);

end Aircraft;
