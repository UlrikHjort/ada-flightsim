-- ***************************************************************************
--                     Ada Flight Simulator - Autopilot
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
with Math3D;                 use Math3D;
with Nav;                    use type Nav.Station_Kind;
with Render_Ctx;

package body Autopilot is

   use type Aircraft.Engine_Kind;

   P_Int   : Real := 0.0;     --  pitch target integrator (deg)
   E_Int   : Real := 0.0;     --  elevator trim integrator
   T_Int   : Real := 0.0;     --  throttle integrator
   Loc_Int : Real := 0.0;     --  localizer wind correction (deg)
   Last_IAS, Last_Loc, Last_GS : Real := 0.0;   --  for rates
   Last_VS, VS_Accel : Real := 0.0;             --  fpm, filtered fpm/s
   Have_Last : Boolean := False;
   Msg     : Unbounded_String;

   function Wrap180 (A : Real) return Real is
      X : Real := A;
   begin
      while X > 180.0 loop
         X := X - 360.0;
      end loop;
      while X < -180.0 loop
         X := X + 360.0;
      end loop;
      return X;
   end Wrap180;

   function Round_To (X, Step : Real) return Real is (Real'Rounding (X / Step) * Step);

   procedure Disengage (Why : String := "") is
   begin
      if Engaged and then Why /= "" then
         Msg := To_Unbounded_String (Why);
      end if;
      Engaged := False;
      Lateral := Lat_Off;
      Vertical := Vert_Off;
      Loc_Armed := False;
      GS_Armed := False;
   end Disengage;

   function Toggle (S : Aircraft.State) return String is
   begin
      if Engaged then
         Disengage ("Autopilot off");
         return "";
      elsif Aircraft.Current.Engine = Aircraft.Turboshaft then
         return "No autopilot in the helicopter";
      elsif S.On_Ground then
         return "The autopilot works in the air only";
      end if;
      Engaged := True;
      Lateral := Heading;
      Hdg_Bug := Round_To (S.Heading, 1.0);
      if Hdg_Bug >= 360.0 then
         Hdg_Bug := Hdg_Bug - 360.0;
      end if;
      Vertical := Alt_Hold;
      Alt_Sel := Round_To (S.Alt / 0.3048, 100.0);
      VS_Sel := 0.0;
      P_Int := S.Pitch;
      E_Int := 0.0;
      Loc_Int := 0.0;
      Have_Last := False;
      return "";
   end Toggle;

   function Toggle_AT (S : Aircraft.State) return String is
   begin
      if AT_Engaged then
         AT_Engaged := False;
         return "";
      elsif Aircraft.Current.Engine = Aircraft.Turboshaft then
         return "No autothrottle in the helicopter";
      end if;
      AT_Engaged := True;
      Spd_Sel := Round_To (S.IAS_Kt, 1.0);
      T_Int := -1.0;          --  taken from the throttle on the next update
      return "";
   end Toggle_AT;

   function Arm_Approach (S : Aircraft.State) return String is
      pragma Unreferenced (S);
   begin
      if not Engaged then
         return "Engage the autopilot first (A)";
      elsif Nav.NAV1.Kind not in Nav.ILS | Nav.VOR then
         return "Tune NAV1 to an ILS or VOR first (T or Navigation menu)";
      end if;
      Loc_Armed := True;
      GS_Armed := Nav.NAV1.Kind = Nav.ILS;
      return "";
   end Arm_Approach;

   procedure Bump_Heading (D : Real) is
   begin
      Last_Touch := Render_Ctx.Frame.Time_S;
      Hdg_Bug := Hdg_Bug + D;
      Hdg_Bug := Hdg_Bug - 360.0 * Real'Floor (Hdg_Bug / 360.0);
      if Engaged and then Lateral /= Loc then
         Lateral := Heading;
      end if;
   end Bump_Heading;

   procedure Set_Target_Altitude (Ft, Current_Ft : Long_Float) is
   begin
      Alt_Sel := Ft;
      if Engaged and then Vertical = Vert_Speed and then (Ft - Current_Ft) * VS_Sel < 0.0 then
         Vertical := Alt_Hold;           --  then at once V/S towards the new altitude
      end if;
   end Set_Target_Altitude;

   procedure Bump_Altitude (D : Real) is
   begin
      Last_Touch := Render_Ctx.Frame.Time_S;
      Alt_Sel := Real'Max (0.0, Real'Min (50_000.0, Alt_Sel + D));
   end Bump_Altitude;

   procedure Bump_VS (D : Real) is
   begin
      Last_Touch := Render_Ctx.Frame.Time_S;
      VS_Sel := Real'Max (-6000.0, Real'Min (6000.0, VS_Sel + D));
      if Engaged and then Vertical in Alt_Hold | Vert_Speed then
         Vertical := (if VS_Sel = 0.0 then Alt_Hold else Vert_Speed);
      end if;
   end Bump_VS;

   procedure Bump_Speed (D : Real) is
   begin
      Last_Touch := Render_Ctx.Frame.Time_S;
      Spd_Sel := Real'Max (40.0, Real'Min (600.0, Spd_Sel + D));
   end Bump_Speed;

   procedure Update (S : Aircraft.State; C : in out Aircraft.Controls; Pilot_Stick : Real; Dt : Real) is
      M : Aircraft.Model renames Aircraft.Current;
      Alt_Ft : constant Real := S.Alt / 0.3048;
      Roll_Cmd, VS_Cmd : Real := 0.0;
      Ind : Nav.Indication;
      Loc_Lead, GS_Lead : Real := 0.0;     --  needles with a look-ahead (for damping)
   begin
      if Dt <= 0.0 then
         return;
      end if;
      if (Engaged or AT_Engaged) and then S.Crashed then
         Disengage;
         AT_Engaged := False;
         return;
      end if;
      --  autothrottle (also on its own): PI on the speed error plus the speed trend, so the
      --  slow spool-up of a jet does not make it hunt
      declare
         Accel : constant Real := (if Have_Last then (S.IAS_Kt - Last_IAS) / Dt else 0.0);   --  kt/s
      begin
         Last_IAS := S.IAS_Kt;
         if AT_Engaged then
            if T_Int < 0.0 then
               T_Int := C.Throttle;
            end if;
            declare
               Err : constant Real := Spd_Sel - S.IAS_Kt;
            begin
               T_Int := Clamp (T_Int + 0.002 * Err * Dt, 0.0, 0.95);
               C.Throttle := Clamp (T_Int + 0.012 * Err - 0.10 * Accel, 0.0, 0.95);
            end;
         end if;
      end;
      if not Engaged then
         return;
      end if;
      if Pilot_Stick > 0.4 then
         Disengage ("Autopilot disconnected by the stick");
         return;
      end if;

      Ind := Nav.NAV1_Indication (S);
      declare
         Loc_Rate : constant Real := (if Have_Last and Ind.Valid then (Ind.Needle - Last_Loc) / Dt else 0.0);
         GS_Rate  : constant Real := (if Have_Last and Ind.GS_Valid then (Ind.GS_Needle - Last_GS) / Dt else 0.0);
      begin
         Last_Loc := (if Ind.Valid then Ind.Needle else 0.0);
         Last_GS := (if Ind.GS_Valid then Ind.GS_Needle else 0.0);
         Loc_Lead := Clamp ((if Ind.Valid then Ind.Needle else 0.0) + 8.0 * Loc_Rate, -1.0, 1.0);
         GS_Lead := Clamp ((if Ind.GS_Valid then Ind.GS_Needle else 0.0) + 4.0 * GS_Rate, -1.0, 1.0);
         --  the beam narrows towards the runway: less gain close in (by DME)
         if Ind.DME_Valid then
            Loc_Lead := Loc_Lead * Clamp (Ind.DME_NM / 6.0, 0.3, 1.0);
            GS_Lead := GS_Lead * Clamp (Ind.DME_NM / 5.0, 0.35, 1.0);
         end if;
      end;
      Have_Last := True;

      --  mode transitions --------------------------------------------------
      if Loc_Armed and then Ind.Valid and then abs Ind.Needle < 0.9
        and then (Nav.NAV1.Kind /= Nav.ILS or else Ind.To_From >= 0)
      then
         Loc_Armed := False;
         Lateral := Loc;
         Loc_Int := 0.0;
      end if;
      if GS_Armed and then Lateral = Loc and then Ind.GS_Valid and then abs Ind.GS_Needle < 0.3 then
         GS_Armed := False;
         Vertical := Glide_Slope;
      end if;
      if Vertical = Glide_Slope and then S.AGL < 30.0 then
         Disengage ("Autopilot off at 100 ft: land it!");
         return;
      end if;
      if Vertical = Vert_Speed
        and then abs (Alt_Sel - Alt_Ft) < Real'Max (150.0, abs S.VS_Fpm / 8.0)
        and then (Alt_Sel - Alt_Ft) * VS_Sel >= 0.0
      then
         Vertical := Alt_Hold;           --  altitude capture
         VS_Sel := 0.0;
      end if;
      if Vertical = Alt_Hold and then abs (Alt_Sel - Alt_Ft) > 250.0 then
         --  a new altitude was selected: climb or descend at 1500 fpm towards it
         Vertical := Vert_Speed;
         declare
            Rate : constant Real := (if M.Engine = Aircraft.Piston then 700.0 else 1500.0);
         begin
            VS_Sel := (if Alt_Sel > Alt_Ft then Rate else -Rate);
         end;
      end if;

      --  lateral ---------------------------------------------------------------
      case Lateral is
         when Heading | Lat_Off =>
            Roll_Cmd := Clamp (1.5 * Wrap180 (Hdg_Bug - S.Heading), -25.0, 25.0);
         when Route =>
            Hdg_Bug := Real'Rounding (Route_Hdg) - 360.0 * Real'Floor (Real'Rounding (Route_Hdg) / 360.0);
            Roll_Cmd := Clamp (1.5 * Wrap180 (Route_Hdg - S.Heading), -25.0, 25.0);
         when Loc =>
            declare
               Course : constant Real := (if Nav.NAV1.Kind = Nav.ILS then Nav.NAV1.Course else Nav.OBS);
               N      : constant Real := (if Ind.Valid then Ind.Needle else 0.0);
            begin
               --  wind correction only once established (else it winds up during the intercept)
               if abs N < 0.15 then
                  Loc_Int := Clamp (Loc_Int + 1.5 * N * Dt, -20.0, 20.0);
               end if;
               Roll_Cmd := Clamp (1.5 * Wrap180 (Course + 30.0 * Loc_Lead + Loc_Int - S.Heading), -25.0, 25.0);
            end;
      end case;
      C.Aileron := Clamp (M.AP_Roll * (0.045 * (Roll_Cmd - S.Roll) - 0.012 * S.Omega.X / Deg), -1.0, 1.0);

      --  vertical: vertical speed -> pitch -> stick ----------------------------
      case Vertical is
         when Alt_Hold | Vert_Off =>
            VS_Cmd := Clamp (4.0 * (Alt_Sel - Alt_Ft), -1500.0, 1500.0);
         when Vert_Speed =>
            VS_Cmd := VS_Sel;
         when Glide_Slope =>
            --  3 degree path for the groundspeed, corrected by the glide slope needle
            VS_Cmd := -S.GS_Kt * 101.27 * Tan (3.0 * Deg)
              + (if Ind.GS_Valid then 900.0 * GS_Lead else 0.0);
      end case;
      --  speed protection: give up climb when too slow, descent when too fast
      declare
         Slow : constant Real := (if AT_Engaged then Spd_Sel - 8.0 else M.Air_Start_Kt * 0.8);
         Fast : constant Real := (if AT_Engaged then Spd_Sel + 15.0
                                  elsif M.Yellow_Hi > 0.0 then M.Yellow_Hi else M.Air_Start_Kt * 1.6);
      begin
         if VS_Cmd > 0.0 and then S.IAS_Kt < Slow then
            VS_Cmd := VS_Cmd * Clamp (1.0 - (Slow - S.IAS_Kt) / 10.0, 0.0, 1.0);
         elsif VS_Cmd < 0.0 and then S.IAS_Kt > Fast then
            VS_Cmd := VS_Cmd * Clamp (1.0 - (S.IAS_Kt - Fast) / 10.0, 0.0, 1.0);
         end if;
      end;
      declare
         E_VS : constant Real := (VS_Cmd - S.VS_Fpm) / 1000.0;
         Pitch_Cmd : Real;
         --  stall protection: keep the angle of attack 4 degrees below the stall (flaps and slats included)
         Flap_Frac : constant Real := (if M.Flap_Max > 0.0 then S.Flap_Deg / M.Flap_Max else 0.0);
         A_Limit   : constant Real := M.Alpha_Stall - 2.0 * Flap_Frac
           + (if S.Flap_Deg > 0.5 then M.Slat_Alpha else 0.0) - 4.0;
      begin
         --  vertical speed trend damps the loop (heavy aircraft follow pitch slowly)
         VS_Accel := VS_Accel + ((if Have_Last then (S.VS_Fpm - Last_VS) / Dt else 0.0) - VS_Accel)
           * Clamp (Dt / 0.5, 0.0, 1.0);
         Last_VS := S.VS_Fpm;
         P_Int := Clamp (P_Int + 2.5 * E_VS * Dt, -10.0, 15.0);
         Pitch_Cmd := Clamp (P_Int + 3.0 * E_VS - 4.0 * VS_Accel / 1000.0, -10.0, 18.0);
         if S.Alpha > A_Limit and then not M.FBW then
            Pitch_Cmd := Real'Min (Pitch_Cmd, S.Pitch - (S.Alpha - A_Limit));
            P_Int := Real'Min (P_Int, Pitch_Cmd);
         end if;
         E_Int := Clamp (E_Int + M.AP_Pitch * 0.02 * (Pitch_Cmd - S.Pitch) * Dt, -0.6, 0.6);
         C.Elevator := Clamp (E_Int + M.AP_Pitch * (0.05 * (Pitch_Cmd - S.Pitch) - 0.045 * S.Omega.Y / Deg),
                              -1.0, 1.0);
      end;
   end Update;

   function Take_Message return String is
      S : constant String := To_String (Msg);
   begin
      Msg := Null_Unbounded_String;
      return S;
   end Take_Message;
   procedure Settle_On_Slope (S : in out Aircraft.State; C : in out Aircraft.Controls; Kt, Hdg : Long_Float;
                              W : Weather.Conditions) is
      Dt    : constant Real := 0.02;
      Calm  : constant Weather.Conditions := (others => <>);
      Lat   : constant Real := S.Lat;
      Lon   : constant Real := S.Lon;
      Alt   : constant Real := S.Alt;
      Hgt   : constant Real := S.AGL;
      Tm    : constant Real := S.Time;
      Sel   : constant Real := Spd_Sel;
      Asel  : constant Real := Alt_Sel;
      Thr_Sum : Real := 0.0;
      Wind  : constant Vec3 := Weather.Wind_NED (W, Real'Max (Hgt, 100.0));
      Pitch, Air, Crab, Along, Head : Real;

      --  Solve for the pitch attitude (deg), the elevator trim and the throttle
      --  where nothing accelerates: Newton steps with the flight model itself
      procedure Solve is
         type Three is array (1 .. 3) of Real;
         X   : Three := (S.Pitch, C.Trim, C.Throttle);
         V   : Real := Kt * 0.514_444;            --  true airspeed (corrected for density below)
         E   : constant Three := (0.05, 0.002, 0.005);
         procedure Put (X : Three) is
         begin
            S.Q := From_Euler (0.0, X (1) * Deg, Hdg * Deg);
            S.V_NED := (V * Cos (3.0 * Deg) * Cos (Hdg * Deg), V * Cos (3.0 * Deg) * Sin (Hdg * Deg),
                        V * Sin (3.0 * Deg));
            S.Omega := Zero3;
            S.Yaw_Rate_Lp := 0.0;
            C.Trim := X (2);
            C.Throttle := X (3);
            S.N1 := Clamp (X (3) / 0.95, 0.0, 1.0);
            S.Lat := Lat;
            S.Lon := Lon;
            S.Alt := Alt;
         end Put;
         --  accelerations along and down (m/s2) and in pitch (rad/s2)
         function Rates (X : Three) return Three is
            V0 : Vec3;
         begin
            Put (X);
            V0 := S.V_NED;
            Aircraft.Step (S, C, Calm, 0.005);
            return (((S.V_NED.X - V0.X) * Cos (Hdg * Deg) + (S.V_NED.Y - V0.Y) * Sin (Hdg * Deg)) / 0.005,
                    (S.V_NED.Z - V0.Z) / 0.005, S.Omega.Y / 0.005);
         end Rates;
         R, Rk, D : Three;
         J : array (1 .. 3) of Three;             --  J (k): the change of the rates with X (k)
         function Det (A, B, C : Three) return Real is
           (A (1) * (B (2) * C (3) - B (3) * C (2)) - B (1) * (A (2) * C (3) - A (3) * C (2))
            + C (1) * (A (2) * B (3) - A (3) * B (2)));
         Dt3 : Real;
      begin
         for N in 1 .. 25 loop
            R := Rates (X);
            V := V * (1.0 + 0.8 * (Kt / Real'Max (S.IAS_Kt, 1.0) - 1.0));
            for K in 1 .. 3 loop
               declare
                  Xk : Three := X;
               begin
                  Xk (K) := Xk (K) + E (K);
                  Rk := Rates (Xk);
                  for M in 1 .. 3 loop
                     J (K) (M) := (Rk (M) - R (M)) / E (K);
                  end loop;
               end;
            end loop;
            Dt3 := Det (J (1), J (2), J (3));
            exit when abs Dt3 < 1.0E-9;
            D := (Det (R, J (2), J (3)) / Dt3, Det (J (1), R, J (3)) / Dt3, Det (J (1), J (2), R) / Dt3);
            X := (Clamp (X (1) - Clamp (D (1), -2.0, 2.0), -12.0, 14.0),
                  Clamp (X (2) - Clamp (D (2), -0.1, 0.1), -0.5, 0.5),
                  Clamp (X (3) - Clamp (D (3), -0.2, 0.2), 0.03, 0.94));
         end loop;
         R := Rates (X);                          --  fills the derived values
         Put (X);
         S.Pitch := X (1);
      end Solve;
   begin
      Disengage;
      AT_Engaged := False;
      Aircraft.Step (S, C, Calm, 0.001);          --  fills the derived values (airspeed, in the air ...)
      if not Aircraft.Current.FBW then
         Solve;
      elsif Toggle (S) = "" and then Toggle_AT (S) = "" then
         --  fly-by-wire: let the autopilot fly until the control laws have settled
         Vertical := Vert_Speed;
         Alt_Sel := -10_000.0;                    --  out of reach: no altitude capture on the way
         Spd_Sel := Kt;
         for K in 1 .. 5_000 loop
            VS_Sel := -S.GS_Kt * 101.27 * 0.0524;
            Update (S, C, 0.0, Dt);
            Aircraft.Step (S, C, Calm, Dt);
            S.Lat := Lat;
            S.Lon := Lon;
            S.Alt := Alt;
            if K > 2_000 then                     --  the autothrottle hunts a little: its mean is what holds the speed
               Thr_Sum := Thr_Sum + C.Throttle / 3_000.0;
            end if;
         end loop;
         C.Throttle := Thr_Sum;
         S.N1 := Clamp (Thr_Sum / 0.95, 0.0, 1.0);
      end if;
      Disengage;
      AT_Engaged := False;
      Spd_Sel := Sel;
      Alt_Sel := Asel;
      declare
         Unused : constant String := Take_Message;       --  not a disconnection the pilot needs to hear of
         pragma Unreferenced (Unused);
      begin
         null;
      end;
      C.Elevator := 0.0;
      C.Aileron := 0.0;
      C.Rudder := 0.0;
      S.Omega := Zero3;
      S.Time := Tm;
      --  then the wind: the nose into it, so that the track is along Hdg
      Pitch := S.Pitch;
      Air := Sqrt (S.V_NED.X ** 2 + S.V_NED.Y ** 2);
      Along := Wind.X * Cos (Hdg * Deg) + Wind.Y * Sin (Hdg * Deg);
      Crab := Arcsin (Clamp ((Wind.X * Sin (Hdg * Deg) - Wind.Y * Cos (Hdg * Deg)) / Real'Max (Air, 1.0), -0.7, 0.7));
      Head := Hdg * Deg + Crab;
      Along := Air * Cos (Crab) + Along;
      S.V_NED := (Along * Cos (Hdg * Deg), Along * Sin (Hdg * Deg), S.V_NED.Z);
      S.Q := From_Euler (0.0, Pitch * Deg, Head);
   end Settle_On_Slope;

end Autopilot;
