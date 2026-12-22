-- ***************************************************************************
--                    Ada Flight Simulator - Plane_Model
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

with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with GL;
with Meshes;     use Meshes;
with Render_Ctx;
with Scenery;
with Shapes;     use Shapes;
with Traffic_Models;

package body Plane_Model is

   White : constant Vec3 := (0.92, 0.92, 0.90);
   Red   : constant Vec3 := (0.70, 0.08, 0.08);
   Blue  : constant Vec3 := (0.10, 0.18, 0.45);
   Glass : constant Vec3 := (0.08, 0.10, 0.14);
   Dark  : constant Vec3 := (0.12, 0.12, 0.12);
   Grey  : constant Vec3 := (0.55, 0.55, 0.56);

   --  F-16 colours
   Viper   : constant Vec3 := (0.56, 0.59, 0.62);
   Viper_D : constant Vec3 := (0.46, 0.49, 0.53);
   Canopy  : constant Vec3 := (0.30, 0.26, 0.14);
   Nozzle  : constant Vec3 := (0.22, 0.21, 0.20);

   --  Gripen-class colours
   Gripen   : constant Vec3 := (0.50, 0.53, 0.56);
   Gripen_D : constant Vec3 := (0.42, 0.45, 0.48);

   --  on the delta: Aileron_L/R are the elevons, Elevator_L/R the canards
   type Part_Kind is (Fuselage, Prop, Lights, Gear, Flame,
                      Aileron_L, Aileron_R, Flap_L, Flap_R, Elevator_L, Elevator_R, Rudder_M);
   type Shape_Meshes is array (Part_Kind) of Mesh;
   C172, F16, Delta_M : Shape_Meshes;

   --  hinge positions (body frame: x fwd, y right, z down)
   type Hinge_Array is array (Part_Kind) of Vec3;
   C172_Hinge : constant Hinge_Array :=
     (Aileron_L => (-0.85, -4.45, -1.12), Aileron_R => (-0.85, 4.45, -1.12),
      Flap_L => (-0.85, -2.25, -1.12), Flap_R => (-0.85, 2.25, -1.12),
      Elevator_L => (-4.5, 0.0, -0.55), Elevator_R => (-4.5, 0.0, -0.55),
      Rudder_M => (-4.7, 0.0, -1.25), Prop => (2.3, 0.0, -0.05), others => Zero3);
   F16_Hinge : constant Hinge_Array :=
     (Aileron_L => (-3.05, -2.0, 0.0), Aileron_R => (-3.05, 2.0, 0.0),
      Elevator_L => (-6.3, -1.7, 0.05), Elevator_R => (-6.3, 1.7, 0.05),
      Rudder_M => (-6.85, 0.0, -1.9), others => Zero3);
   Delta_Hinge : constant Hinge_Array :=
     (Aileron_L => (-4.55, -2.5, 0.05), Aileron_R => (-4.55, 2.5, 0.05),
      Elevator_L => (2.6, -1.0, -0.25), Elevator_R => (2.6, 1.0, -0.25),
      Rudder_M => (-6.45, 0.0, -1.95), others => Zero3);

   procedure Build_C172 is
      B : Builder;
   begin
      Box (B, (1.65, 0.0, -0.05), (0.6, 0.47, 0.42), White);                --  cowling
      Box (B, (2.15, 0.0, 0.25), (0.15, 0.3, 0.12), Dark);                  --  air intake
      Box (B, (0.25, 0.0, -0.45), (0.95, 0.56, 0.62), White);               --  cabin
      Box (B, (0.45, 0.0, -0.78), (0.62, 0.575, 0.22), Glass);              --  side windows
      Box (B, (1.12, 0.0, -0.75), (0.12, 0.5, 0.24), Glass);                --  windshield
      Box (B, (-1.2, 0.0, -0.42), (0.5, 0.5, 0.5), White);
      Box (B, (-2.2, 0.0, -0.47), (0.5, 0.40, 0.40), White);
      Box (B, (-3.2, 0.0, -0.52), (0.5, 0.28, 0.30), White);
      Box (B, (-4.2, 0.0, -0.55), (0.5, 0.16, 0.22), White);
      Box (B, (-1.4, 0.0, -0.28), (2.6, 0.515, 0.07), Red);                 --  cheat line
      Box (B, (-1.4, 0.0, -0.13), (2.6, 0.512, 0.04), Blue);
      Box (B, (-0.1, 0.0, -1.12), (0.75, 5.5, 0.08), White);
      Box (B, (-0.1, -5.3, -1.12), (0.76, 0.2, 0.085), Red);
      Box (B, (-0.1, 5.3, -1.12), (0.76, 0.2, 0.085), Red);
      Rod (B, (0.15, -0.5, 0.25), (-0.05, -2.7, -1.05), 0.05, Grey);
      Rod (B, (0.15, 0.5, 0.25), (-0.05, 2.7, -1.05), 0.05, Grey);
      Box (B, (-4.15, 0.0, -0.55), (0.35, 1.7, 0.05), White);
      Box (B, (-4.25, 0.0, -1.2), (0.45, 0.05, 0.65), White);
      Box (B, (-4.3, 0.0, -1.5), (0.4, 0.055, 0.12), Red);
      Rod (B, (1.05, 0.0, 0.3), (1.05, 0.0, 1.0), 0.04, Grey);
      Box (B, (1.05, 0.0, 1.0), (0.2, 0.07, 0.2), Dark);
      Rod (B, (-0.45, -0.45, 0.35), (-0.55, -1.25, 0.95), 0.05, Grey);
      Rod (B, (-0.45, 0.45, 0.35), (-0.55, 1.25, 0.95), 0.05, Grey);
      Box (B, (-0.55, -1.25, 0.95), (0.21, 0.08, 0.21), Dark);
      Box (B, (-0.55, 1.25, 0.95), (0.21, 0.08, 0.21), Dark);
      Box (B, (-0.55, -1.25, 0.88), (0.3, 0.11, 0.16), White);
      Box (B, (-0.55, 1.25, 0.88), (0.3, 0.11, 0.16), White);
      Box (B, (2.22, 0.0, -0.05), (0.1, 0.16, 0.16), Grey);                 --  spinner
      Upload (B, C172 (Fuselage));

      Clear (B);
      Box (B, (-0.18, 0.0, 0.0), (0.18, 0.85, 0.05), White);
      Upload (B, C172 (Aileron_L));
      Upload (B, C172 (Aileron_R));
      Clear (B);
      Box (B, (-0.18, 0.0, 0.0), (0.18, 1.3, 0.05), White);
      Upload (B, C172 (Flap_L));
      Upload (B, C172 (Flap_R));
      Clear (B);
      Box (B, (-0.2, 0.0, 0.0), (0.2, 1.6, 0.04), White);
      Upload (B, C172 (Elevator_L));
      Clear (B);
      Box (B, (-0.18, 0.0, 0.0), (0.18, 0.04, 0.65), White);
      Box (B, (-0.18, 0.0, -0.45), (0.185, 0.045, 0.1), Red);
      Upload (B, C172 (Rudder_M));
      Clear (B);
      Box (B, (0.0, 0.0, 0.0), (0.03, 0.95, 0.07), Dark);
      Upload (B, C172 (Prop));

      --  navigation / anti-collision lights  (a1 = size, kind 3 = aircraft light, blink 2 strobe / 3 beacon)
      Clear (B);
      Vertex (B, (-0.1, -5.6, -1.12), (0.25, 3.0, 0.0), (1.0, 0.1, 0.05));
      Vertex (B, (-0.1, 5.6, -1.12), (0.25, 3.0, 0.0), (0.1, 1.0, 0.2));
      Vertex (B, (-4.75, 0.0, -1.85), (0.2, 3.0, 0.0), (1.0, 1.0, 1.0));
      Vertex (B, (-0.15, -5.62, -1.1), (0.35, 3.0, 2.0), (1.0, 1.0, 1.0));
      Vertex (B, (-0.15, 5.62, -1.1), (0.35, 3.0, 2.0), (1.0, 1.0, 1.0));
      Vertex (B, (-4.3, 0.0, -1.95), (0.3, 3.0, 3.0), (1.0, 0.15, 0.05));
      Upload (B, C172 (Lights));
   end Build_C172;

   procedure Build_F16 is
      B : Builder;
      procedure Wing (Sgn : Real) is
         function W (X, Y, Z : Real) return Vec3 is ((X, Sgn * Y, Z));
      begin
         --  main wing (40 deg leading-edge sweep), leading-edge extension, missile rail
         Plate (B, W (1.2, 0.8, 0.0), W (-2.07, 4.7, 0.0), W (-3.45, 4.7, 0.0), W (-3.6, 0.8, 0.0),
                0.14, Viper, Up_N);
         Plate (B, W (4.6, 0.55, -0.05), W (1.2, 0.8, 0.0), W (-0.5, 0.9, 0.0), W (1.0, 0.75, -0.02),
                0.10, Viper, Up_N);
         Rod (B, W (-0.4, 4.95, 0.0), W (-3.4, 4.95, 0.0), 0.07, White);           --  AIM-9 on the tip
         Rod (B, W (-0.4, 4.95, 0.0), W (0.0, 4.95, 0.0), 0.035, Grey);
         Plate (B, W (-3.0, 4.95, 0.0), W (-3.4, 5.2, 0.0), W (-3.6, 5.2, 0.0), W (-3.4, 4.95, 0.0),
                0.02, White, Up_N);
         Plate (B, W (-3.0, 4.95, 0.0), W (-3.4, 4.70, 0.0), W (-3.6, 4.70, 0.0), W (-3.4, 4.95, 0.0),
                0.02, White, Up_N);
         --  ventral fin
         Plate (B, W (-4.6, 0.55, 0.55), W (-5.2, 0.7, 1.15), W (-5.8, 0.7, 1.15), W (-5.8, 0.55, 0.55),
                0.05, Viper_D, Side_N);
      end Wing;
   begin
      Loft (B, ((7.6, 0.02, 0.02, 0.12), (6.9, 0.24, 0.26, 0.08), (5.9, 0.46, 0.48, 0.0),
                (4.6, 0.60, 0.62, -0.05), (3.0, 0.74, 0.66, 0.0), (0.0, 0.86, 0.72, 0.0),
                (-3.0, 0.86, 0.66, 0.0), (-5.5, 0.72, 0.6, -0.05), (-6.8, 0.58, 0.55, -0.05),
                (-7.1, 0.52, 0.52, -0.05)), Viper, 12);
      Loft (B, ((-7.05, 0.53, 0.53, -0.05), (-7.6, 0.46, 0.46, -0.05)), Nozzle, 12);
      Loft (B, ((3.7, 0.52, 0.36, 0.78), (2.0, 0.54, 0.42, 0.72), (-1.5, 0.46, 0.32, 0.55),
                (-3.0, 0.3, 0.2, 0.4)), Viper_D, 10);                              --  intake
      Box (B, (3.75, 0.0, 0.78), (0.05, 0.46, 0.3), Dark);                        --  intake mouth
      Loft (B, ((5.9, 0.04, 0.04, -0.52), (5.3, 0.34, 0.34, -0.66), (4.0, 0.42, 0.46, -0.72),
                (2.7, 0.32, 0.32, -0.62), (1.9, 0.05, 0.05, -0.48)), Canopy, 12);
      Loft (B, ((2.6, 0.32, 0.25, -0.5), (-1.0, 0.36, 0.26, -0.5), (-4.0, 0.32, 0.22, -0.48)), Viper, 8);  --  spine
      Wing (1.0);
      Wing (-1.0);
      --  vertical fin (in the x-z plane)
      Plate (B, (-4.0, 0.0, -0.55), (-6.35, 0.0, -3.4), (-7.25, 0.0, -3.4), (-6.85, 0.0, -0.55),
             0.12, Viper, Side_N);
      Upload (B, F16 (Fuselage));

      --  moving surfaces around their hinges
      Clear (B);
      Plate (B, (0.0, -0.9, 0.0), (0.0, 0.9, 0.0), (-0.55, 0.9, 0.0), (-0.55, -0.9, 0.0), 0.06, Viper, Up_N);
      Upload (B, F16 (Aileron_L));
      Upload (B, F16 (Aileron_R));
      Clear (B);
      --  all-moving horizontal tail (pivot near its middle)
      Plate (B, (1.0, -0.8, 0.0), (-0.3, 1.3, 0.0), (-1.1, 1.3, 0.0), (-1.0, -0.8, 0.0), 0.08, Viper, Up_N);
      Upload (B, F16 (Elevator_R));
      Clear (B);
      Plate (B, (1.0, 0.8, 0.0), (-0.3, -1.3, 0.0), (-1.1, -1.3, 0.0), (-1.0, 0.8, 0.0), 0.08, Viper, Up_N);
      Upload (B, F16 (Elevator_L));
      Clear (B);
      Plate (B, (0.0, 0.0, 0.9), (0.0, 0.0, -1.3), (-0.45, 0.0, -1.3), (-0.4, 0.0, 0.9), 0.08, Viper, Side_N);
      Upload (B, F16 (Rudder_M));

      --  landing gear
      Clear (B);
      Rod (B, (3.6, 0.0, 0.9), (3.6, 0.0, 1.45), 0.06, Grey);
      Box (B, (3.6, 0.0, 1.5), (0.28, 0.1, 0.28), Dark);
      for Sgn in -1 .. 1 loop
         if Sgn /= 0 then
            Rod (B, (-0.7, 0.5 * Real (Sgn), 0.55), (-0.75, 1.2 * Real (Sgn), 1.35), 0.08, Grey);
            Box (B, (-0.75, 1.2 * Real (Sgn), 1.38), (0.36, 0.12, 0.36), Dark);
         end if;
      end loop;
      Upload (B, F16 (Gear));

      Clear (B);
      Vertex (B, (-2.3, -5.0, 0.0), (0.25, 3.0, 0.0), (1.0, 0.1, 0.05));
      Vertex (B, (-2.3, 5.0, 0.0), (0.25, 3.0, 0.0), (0.1, 1.0, 0.2));
      Vertex (B, (-7.25, 0.0, -3.4), (0.25, 3.0, 2.0), (1.0, 1.0, 1.0));
      Vertex (B, (-1.0, 0.0, -0.75), (0.25, 3.0, 3.0), (1.0, 0.15, 0.05));
      Upload (B, F16 (Lights));

      --  afterburner flame: bright points (intensity 2 = visible in daylight)
      Clear (B);
      for K in 0 .. 9 loop
         declare
            X : constant Real := -7.7 - Real (K) * 0.45;
            T : constant Real := Real (K) / 9.0;
         begin
            Vertex (B, (X, 0.0, -0.05), (0.9 - 0.6 * T, 2.0, 0.0),
                    (1.0, 0.75 - 0.4 * T, 0.35 - 0.3 * T + (if K mod 3 = 0 then 0.4 else 0.0)));
         end;
      end loop;
      Upload (B, F16 (Flame));
   end Build_F16;


   --  Delta-canard light fighter (Gripen class): 14 m long, 8.4 m span, close-coupled canards
   procedure Build_Delta is
      B : Builder;
      procedure Wing (Sgn : Real) is
         function W (X, Y, Z : Real) return Vec3 is ((X, Sgn * Y, Z));
      begin
         --  delta wing with a straight trailing edge (elevons hinge on it)
         Plate (B, W (1.2, 0.75, 0.05), W (-3.5, 4.15, 0.05), W (-4.55, 4.15, 0.05), W (-4.55, 0.75, 0.05),
                0.14, Gripen, Up_N);
         --  wing-tip missile rail and a small missile
         Rod (B, W (-1.6, 4.25, 0.05), W (-4.3, 4.25, 0.05), 0.065, White);
         Plate (B, W (-3.8, 4.25, 0.05), W (-4.2, 4.5, 0.05), W (-4.4, 4.5, 0.05), W (-4.2, 4.25, 0.05),
                0.02, White, Up_N);
      end Wing;
   begin
      Loft (B, ((7.0, 0.02, 0.02, 0.05), (6.2, 0.26, 0.28, 0.02), (5.2, 0.48, 0.52, 0.0),
                (3.8, 0.62, 0.62, 0.0), (1.5, 0.72, 0.66, 0.0), (-2.0, 0.72, 0.64, 0.0),
                (-5.0, 0.62, 0.58, -0.02), (-6.6, 0.50, 0.50, -0.05), (-6.9, 0.46, 0.46, -0.05)), Gripen, 12);
      Loft (B, ((-6.85, 0.47, 0.47, -0.05), (-7.4, 0.42, 0.42, -0.05)), Nozzle, 12);
      --  intakes (both sides) and their mouths
      for Sgn in -1 .. 1 loop
         if Sgn /= 0 then
            declare
               Y : constant Real := 0.78 * Real (Sgn);
            begin
               Box (B, (1.6, Y, 0.12), (2.4, 0.24, 0.38), Gripen_D);
               Box (B, (4.02, Y, 0.12), (0.04, 0.20, 0.33), Dark);
            end;
         end if;
      end loop;
      Loft (B, ((5.6, 0.04, 0.04, -0.50), (5.0, 0.32, 0.30, -0.62), (3.9, 0.40, 0.40, -0.68),
                (2.7, 0.30, 0.30, -0.60), (2.0, 0.05, 0.05, -0.48)), Canopy, 12);
      Loft (B, ((2.6, 0.30, 0.22, -0.48), (-1.5, 0.34, 0.24, -0.50), (-4.5, 0.26, 0.20, -0.46)), Gripen, 8);  --  spine
      Wing (1.0);
      Wing (-1.0);
      --  vertical fin
      Plate (B, (-3.4, 0.0, -0.55), (-5.7, 0.0, -3.35), (-6.6, 0.0, -3.35), (-6.4, 0.0, -0.55),
             0.12, Gripen, Side_N);
      Upload (B, Delta_M (Fuselage));

      --  elevons, around their hinges on the trailing edge
      Clear (B);
      Plate (B, (0.0, -1.7, 0.0), (0.0, 1.6, 0.0), (-0.55, 1.6, 0.0), (-0.55, -1.7, 0.0), 0.06, Gripen, Up_N);
      Upload (B, Delta_M (Aileron_R));
      Clear (B);
      Plate (B, (0.0, -1.6, 0.0), (0.0, 1.7, 0.0), (-0.55, 1.7, 0.0), (-0.55, -1.6, 0.0), 0.06, Gripen, Up_N);
      Upload (B, Delta_M (Aileron_L));
      --  all-moving canards, pivot near their middle
      Clear (B);
      Plate (B, (0.75, -0.25, 0.0), (-0.15, 1.55, 0.0), (-0.75, 1.55, 0.0), (-0.75, -0.25, 0.0), 0.07, Gripen, Up_N);
      Upload (B, Delta_M (Elevator_R));
      Clear (B);
      Plate (B, (0.75, 0.25, 0.0), (-0.15, -1.55, 0.0), (-0.75, -1.55, 0.0), (-0.75, 0.25, 0.0), 0.07, Gripen, Up_N);
      Upload (B, Delta_M (Elevator_L));
      Clear (B);
      Plate (B, (0.0, 0.0, 1.4), (0.0, 0.0, -1.35), (-0.40, 0.0, -1.35), (-0.40, 0.0, 1.4), 0.08, Gripen, Side_N);
      Upload (B, Delta_M (Rudder_M));

      --  landing gear (short, main legs fold into the fuselage)
      Clear (B);
      Rod (B, (4.0, 0.0, 0.6), (4.0, 0.0, 1.30), 0.06, Grey);
      Box (B, (4.0, 0.0, 1.32), (0.26, 0.10, 0.26), Dark);
      for Sgn in -1 .. 1 loop
         if Sgn /= 0 then
            Rod (B, (-0.9, 0.5 * Real (Sgn), 0.55), (-0.95, 1.1 * Real (Sgn), 1.22), 0.08, Grey);
            Box (B, (-0.95, 1.1 * Real (Sgn), 1.25), (0.33, 0.11, 0.33), Dark);
         end if;
      end loop;
      Upload (B, Delta_M (Gear));

      Clear (B);
      Vertex (B, (-3.9, -4.3, 0.05), (0.25, 3.0, 0.0), (1.0, 0.1, 0.05));
      Vertex (B, (-3.9, 4.3, 0.05), (0.25, 3.0, 0.0), (0.1, 1.0, 0.2));
      Vertex (B, (-6.6, 0.0, -3.35), (0.25, 3.0, 2.0), (1.0, 1.0, 1.0));
      Vertex (B, (-0.5, 0.0, -0.72), (0.25, 3.0, 3.0), (1.0, 0.15, 0.05));
      Upload (B, Delta_M (Lights));

      Clear (B);
      for K in 0 .. 9 loop
         declare
            X : constant Real := -7.5 - Real (K) * 0.42;
            T : constant Real := Real (K) / 9.0;
         begin
            Vertex (B, (X, 0.0, -0.05), (0.8 - 0.55 * T, 2.0, 0.0),
                    (1.0, 0.75 - 0.4 * T, 0.35 - 0.3 * T + (if K mod 3 = 0 then 0.4 else 0.0)));
         end;
      end loop;
      Upload (B, Delta_M (Flame));
   end Build_Delta;

   procedure Init_GL is
   begin
      Build_C172;
      Build_F16;
      Build_Delta;
   end Init_GL;

   procedure Draw_Fixed_Wing (Pos : Vec3; Body_To_ECEF : Mat3; S : Aircraft.State; Prop_Angle : Real);

   procedure Draw (Pos : Vec3; Body_To_ECEF : Mat3; S : Aircraft.State; Prop_Angle : Real) is
   begin
      if To_String (Aircraft.Current.Shape) in "narrow" | "rear_jet" | "jumbo" then
         --  airliners: the traffic models, in a neutral scheme; gear and lights follow the aircraft
         declare
            Shape : constant String := To_String (Aircraft.Current.Shape);
            K : constant Traffic_Models.Kind :=
              (if Shape = "narrow" then Traffic_Models.Narrow_Body
               elsif Shape = "rear_jet" then Traffic_Models.Rear_Jet else Traffic_Models.Jumbo);
         begin
            Traffic_Models.Draw (K, Pos, Body_To_ECEF, (0.20, 0.26, 0.38), S.Gear_Pos > 0.5, 0.0);
            Scenery.Begin_Lights (Render_Ctx.Model (Pos, Body_To_ECEF));
            Traffic_Models.Draw_Lights (K, Pos, Body_To_ECEF, 0.0, Render_Ctx.Frame.Land_Level > 0.0, not S.On_Ground);
            Scenery.End_Lights;
         end;
      elsif To_String (Aircraft.Current.Shape) = "heli" then
         --  the helicopter model shared with the live traffic, in a red and white scheme
         Traffic_Models.Draw (Traffic_Models.Helicopter, Pos, Body_To_ECEF, (0.72, 0.10, 0.08), True, Prop_Angle);
         Scenery.Begin_Lights (Render_Ctx.Model (Pos, Body_To_ECEF));
         Traffic_Models.Draw_Lights (Traffic_Models.Helicopter, Pos, Body_To_ECEF, 0.0, Render_Ctx.Frame.Land_Level > 0.0, True);
         Scenery.End_Lights;
      else
         Draw_Fixed_Wing (Pos, Body_To_ECEF, S, Prop_Angle);
      end if;
   end Draw;

   procedure Draw_Fixed_Wing (Pos : Vec3; Body_To_ECEF : Mat3; S : Aircraft.State; Prop_Angle : Real) is
      Is_Delta : constant Boolean := To_String (Aircraft.Current.Shape) = "delta";
      Is_F16 : constant Boolean := To_String (Aircraft.Current.Shape) = "f16" or else Is_Delta;
      Parts  : constant Shape_Meshes := (if Is_Delta then Delta_M elsif Is_F16 then F16 else C172);
      Hinge  : constant Hinge_Array :=
        (if Is_Delta then Delta_Hinge elsif Is_F16 then F16_Hinge else C172_Hinge);
      procedure Part (K : Part_Kind; Rot : Mat3) is
      begin
         Scenery.Begin_Lit (Render_Ctx.Model (Pos + Body_To_ECEF * Hinge (K), Body_To_ECEF * Rot));
         Draw (Parts (K));
      end Part;
      Y_Axis : constant Vec3 := (0.0, 1.0, 0.0);
      Z_Axis : constant Vec3 := (0.0, 0.0, 1.0);
      X_Axis : constant Vec3 := (1.0, 0.0, 0.0);
   begin
      Part (Fuselage, Identity3);
      if Is_Delta then
         --  elevons (roll + pitch), canards (pitch: leading edge up to raise the nose)
         Part (Aileron_L, Axis_Rot (Y_Axis, -S.Ail_Out * 0.35 + S.Elev_Out * 0.25));
         Part (Aileron_R, Axis_Rot (Y_Axis, S.Ail_Out * 0.35 + S.Elev_Out * 0.25));
         Part (Elevator_L, Axis_Rot (Y_Axis, -S.Elev_Out * 0.30));
         Part (Elevator_R, Axis_Rot (Y_Axis, -S.Elev_Out * 0.30));
         Part (Rudder_M, Axis_Rot (Z_Axis, -S.Rud_Out * 0.4));
         if S.Gear_Pos > 0.25 then
            Part (Gear, Identity3);
         end if;
      elsif Is_F16 then
         --  flaperons (roll + flaps), all-moving tail (pitch + differential roll)
         Part (Aileron_L, Axis_Rot (Y_Axis, -S.Ail_Out * 0.35 - S.Flap_Deg * Deg));
         Part (Aileron_R, Axis_Rot (Y_Axis, S.Ail_Out * 0.35 - S.Flap_Deg * Deg));
         Part (Elevator_L, Axis_Rot (Y_Axis, S.Elev_Out * 0.35 - S.Ail_Out * 0.12));
         Part (Elevator_R, Axis_Rot (Y_Axis, S.Elev_Out * 0.35 + S.Ail_Out * 0.12));
         Part (Rudder_M, Axis_Rot (Z_Axis, -S.Rud_Out * 0.4));
         if S.Gear_Pos > 0.25 then
            Part (Gear, Identity3);
         end if;
      else
         Part (Aileron_L, Axis_Rot (Y_Axis, -S.Ail_Out * 0.35));
         Part (Aileron_R, Axis_Rot (Y_Axis, S.Ail_Out * 0.35));
         Part (Flap_L, Axis_Rot (Y_Axis, -S.Flap_Deg * Deg));
         Part (Flap_R, Axis_Rot (Y_Axis, -S.Flap_Deg * Deg));
         Part (Elevator_L, Axis_Rot (Y_Axis, S.Elev_Out * 0.4));
         Part (Rudder_M, Axis_Rot (Z_Axis, -S.Rud_Out * 0.3));
         Part (Prop, Axis_Rot (X_Axis, Prop_Angle));
      end if;
      Scenery.Begin_Lights (Render_Ctx.Model (Pos, Body_To_ECEF));
      Draw (Parts (Lights), GL.GL_POINTS);
      if Is_F16 and then S.Afterburner then
         Draw (Parts (Flame), GL.GL_POINTS);
      end if;
      Scenery.End_Lights;
   end Draw_Fixed_Wing;

   procedure Draw_Static (Shape : Static_Shape; Pos : Vec3; Body_To_ECEF : Mat3; Gear_Down : Boolean) is
      Parts : constant Shape_Meshes :=
        (case Shape is when Fighter => F16, when Delta_Fighter => Delta_M, when Light_Single => C172);
      Hinge : constant Hinge_Array :=
        (case Shape is when Fighter => F16_Hinge, when Delta_Fighter => Delta_Hinge, when Light_Single => C172_Hinge);
   begin
      for K in Part_Kind loop
         if K not in Lights | Flame and then (K /= Gear or else Gear_Down) then
            Scenery.Begin_Lit (Render_Ctx.Model (Pos + Body_To_ECEF * Hinge (K), Body_To_ECEF));
            Draw (Parts (K));
         end if;
      end loop;
   end Draw_Static;

   procedure Draw_Static_Lights (Shape : Static_Shape) is
   begin
      Draw ((case Shape is
                when Fighter => F16 (Lights), when Delta_Fighter => Delta_M (Lights),
                when Light_Single => C172 (Lights)), GL.GL_POINTS);
   end Draw_Static_Lights;
end Plane_Model;
