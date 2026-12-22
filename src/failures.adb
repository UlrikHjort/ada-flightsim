-- ***************************************************************************
--                     Ada Flight Simulator - Failures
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

with Ada.Numerics.Float_Random;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;

package body Failures is

   subtype Real is Long_Float;

   Armed     : Kind := None;
   Armed_At  : Trigger := Now;
   Armed_S   : Real := 0.0;
   Now_Kind  : Kind := None;
   Burning   : Boolean := False;
   Burn_T    : Real := 0.0;
   Air_T     : Real := 0.0;              --  seconds in the air
   Msg       : Unbounded_String;
   Gen       : Ada.Numerics.Float_Random.Generator;
   Seeded    : Boolean := False;

   function Rand return Real is
   begin
      if not Seeded then
         Ada.Numerics.Float_Random.Reset (Gen);
         Seeded := True;
      end if;
      return Real (Ada.Numerics.Float_Random.Random (Gen));
   end Rand;

   Last_Kind    : Kind := None;          --  the last choice, for Restart
   Last_Trigger : Trigger := Now;
   Last_S       : Real := 0.0;
   Last_Random  : Boolean := False;

   procedure Arm (K : Kind; When_Is : Trigger := Now; Seconds : Long_Float := 0.0) is
   begin
      Last_Kind := K;
      Last_Trigger := When_Is;
      Last_S := Seconds;
      Last_Random := False;
      Armed := K;
      Armed_At := When_Is;
      Armed_S := Seconds;
      Air_T := 0.0;
   end Arm;

   procedure Arm_Random is
      R : constant Real := Rand;
   begin
      Arm ((if R < 0.4 then Engine elsif R < 0.7 then Engine_Fire else Hydraulics),
           Airborne_Time, 120.0 + Rand * 780.0);
      Last_Random := True;
   end Arm_Random;

   procedure Restart is
      K : constant Kind := Last_Kind;
      R : constant Boolean := Last_Random;
   begin
      Clear;
      if R then
         Arm_Random;
      elsif K /= None then
         Arm (K, (if Last_Trigger = Now then After_Takeoff else Last_Trigger), Last_S);
      end if;
   end Restart;

   procedure Clear is
   begin
      Last_Kind := None;
      Last_Random := False;
      Armed := None;
      Now_Kind := None;
      Burning := False;
      Burn_T := 0.0;
      Air_T := 0.0;
      Msg := Null_Unbounded_String;
   end Clear;

   function Single return Boolean is (Aircraft.Current.Engines = 1);

   procedure Fail (K : Kind; S : in out Aircraft.State) is
      use type Aircraft.Engine_Kind;
   begin
      if Aircraft.Current.Engine = Aircraft.Turboshaft and then K /= Hydraulics then
         Msg := To_Unbounded_String ("(no engine failures for the helicopter)");
         return;
      end if;
      Now_Kind := K;
      case K is
         when Engine =>
            S.Engines_Out := 1;
            Msg := To_Unbounded_String
              (if Single then "ENGINE FAILURE: no power. Glide: best speed, find a field or a runway"
               else "ENGINE 1 FAILURE: rudder against the yaw, power up on the others");
         when Engine_Fire =>
            S.Engines_Out := 1;
            Burning := True;
            Burn_T := 0.0;
            Msg := To_Unbounded_String ("ENGINE 1 FIRE: F11 fires the extinguisher, then land as soon as you can");
         when Hydraulics =>
            S.Hyd_Failed := True;
            Msg := To_Unbounded_String ("HYDRAULIC FAILURE: flaps stuck; gear: G for the alternate extension");
         when None =>
            null;
      end case;
   end Fail;

   procedure Update (Dt : Long_Float; S : in out Aircraft.State) is
   begin
      if S.Crashed then
         return;
      end if;
      if not S.On_Ground then
         Air_T := Air_T + Dt;
      end if;
      if Armed /= None then
         if Armed_At = Now
           or else (Armed_At = After_Takeoff and then not S.On_Ground and then S.AGL > 150.0)
           or else (Armed_At = Airborne_Time and then Air_T >= Armed_S)
         then
            declare
               K : constant Kind := Armed;
            begin
               Armed := None;
               Fail (K, S);
            end;
         end if;
      end if;
      if Burning then
         Burn_T := Burn_T + Dt;
         if Burn_T > 240.0 then
            Burning := False;
            S.Crashed := True;
            Msg := To_Unbounded_String ("The fire spread to the wing: the aircraft is lost");
         end if;
      end if;
   end Update;

   procedure Extinguish (S : in out Aircraft.State) is
      pragma Unreferenced (S);
   begin
      if Burning then
         Burning := False;
         Msg := To_Unbounded_String ("Fire extinguisher: the fire is out. Engine 1 stays shut down");
      else
         Msg := To_Unbounded_String ("No fire");
      end if;
   end Extinguish;

   procedure Alternate_Gear (S : in out Aircraft.State) is
   begin
      if S.Hyd_Failed and then not S.Gear_Alt then
         S.Gear_Alt := True;
         Msg := To_Unbounded_String ("Alternate gear extension: the gear falls into place by its weight (25 s)");
      end if;
   end Alternate_Gear;

   function Failed return Kind is (Now_Kind);
   function Fire return Boolean is (Burning);

   function Warning return String is
   begin
      case Now_Kind is
         when None => return "";
         when Engine =>
            return (if Aircraft.Current.Engines = 1 then "ENGINE FAILURE" else "ENGINE 1 FAILED");
         when Engine_Fire =>
            return (if Burning then "ENGINE 1 FIRE - F11 extinguisher" & Integer'Image (Integer (240.0 - Burn_T)) & " s"
                    else "ENGINE 1 SHUT DOWN (fire out)");
         when Hydraulics =>
            return "HYDRAULICS FAILED - flaps stuck, G: alternate gear";
      end case;
   end Warning;

   function Take_Message return String is
      M : constant String := To_String (Msg);
   begin
      Msg := Null_Unbounded_String;
      return M;
   end Take_Message;
end Failures;
