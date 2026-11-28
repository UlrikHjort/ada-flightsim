-- ***************************************************************************
--                  Ada Flight Simulator - Traffic_Models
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

with GL;
with Meshes;       use Meshes;
with Shapes;       use Shapes;
with Render_Ctx;
with Scenery;
with Plane_Model;

package body Traffic_Models is

   White  : constant Vec3 := (0.93, 0.93, 0.94);
   Wing_C : constant Vec3 := (0.78, 0.79, 0.81);
   Engine : constant Vec3 := (0.84, 0.85, 0.87);
   Dark   : constant Vec3 := (0.07, 0.08, 0.10);
   Gear_C : constant Vec3 := (0.35, 0.35, 0.36);
   Tyre   : constant Vec3 := (0.08, 0.08, 0.08);
   Tint   : constant Vec3 := (1.0, 0.0, 1.0);     --  painted in the airline colour

   type Part is (Hull, Gear, Nav, Strobe, Land, Rotor, Tail_Rotor);
   type Part_Meshes is array (Part) of Mesh;
   Models : array (Kind) of Part_Meshes;

   Tail_Rotor_Pivot : constant Vec3 := (-6.55, 0.32, -0.95);

   --  light point: size, kind (1 normal, 2 always bright), blink (0 steady, 2 strobe, 3 beacon)
   procedure Light (B : in out Builder; P : Vec3; Size, Kind_V, Blink : Real; Color : Vec3) is
   begin
      Vertex (B, P, (Size, Kind_V, Blink), Color);
   end Light;

   Red_Nav   : constant Vec3 := (1.0, 0.12, 0.06);
   Green_Nav : constant Vec3 := (0.15, 1.0, 0.3);
   White_L   : constant Vec3 := (1.0, 1.0, 1.0);
   Beacon_C  : constant Vec3 := (1.0, 0.08, 0.03);

   --  Loft on the centre line, then shifted sideways by Y
   procedure Loft_At (B : in out Builder; S : Section_Array; Color : Vec3; Y : Real; Sides : Positive := 12) is
      T : Builder;
      K : Natural := 0;
   begin
      Loft (T, S, Color, Sides);
      while K + 8 < Natural (T.Data.Length) loop
         B.Data.Append (T.Data (K));
         B.Data.Append (T.Data (K + 1) + Float (Y));
         for J in 2 .. 8 loop
            B.Data.Append (T.Data (K + J));
         end loop;
         K := K + 9;
      end loop;
   end Loft_At;

   --  engine nacelle: intake at X0, length Ln, radius Er, centre (Y, Zc)
   procedure Nacelle (B : in out Builder; X0, Y, Zc, Ln, Er : Real) is
      function P (X, Rr : Real) return Section is ((X, Rr, Rr, Zc));
   begin
      Loft_At (B, (P (X0, 0.92 * Er), P (X0 - 0.15 * Ln, Er), P (X0 - 0.7 * Ln, 0.9 * Er), P (X0 - Ln, 0.55 * Er)),
               Engine, Y);
      Box (B, (X0 + 0.02, Y, Zc), (0.03, 0.82 * Er, 0.82 * Er), Dark);
   end Nacelle;

   --  Airliner-style jet.  L length, R fuselage radius, Span, Er engine radius,
   --  Rear: engines on the rear fuselage with a T-tail (business jets), else under the wings.
   procedure Build_Jet (M : in out Part_Meshes; L, R, Span, Er, Gear_H : Real; Rear : Boolean;
                        Four_Engines : Boolean := False; Hump : Boolean := False) is
      B : Builder;
      Half : constant Real := Span / 2.0;
      Sweep : constant Real := (if Rear then 0.30 else 0.47);       --  tan of the sweep angle
      Root_LE : constant Real := (if Rear then 0.02 * L else 0.10 * L);
      Root_C  : constant Real := (if Rear then 0.17 * L else 0.19 * L);
      Tip_C   : constant Real := (if Rear then 0.06 * L else 0.045 * L);
      Wz0 : constant Real := 0.45 * R;                               --  low wing
      Wz1 : constant Real := Wz0 - (Half - R) * 0.09;                --  dihedral
      Tip_LE : constant Real := Root_LE - (Half - R) * Sweep;
      Fin_Top : constant Real := -(0.85 * R + 0.15 * L);
   begin
      --  fuselage
      Loft (B, ((0.50 * L, 0.08 * R, 0.08 * R, 0.15 * R), (0.485 * L, 0.55 * R, 0.5 * R, 0.08 * R),
                (0.45 * L, 0.92 * R, 0.92 * R, 0.0), (0.40 * L, R, R, 0.0), (-0.24 * L, R, R, 0.0),
                (-0.38 * L, 0.68 * R, 0.75 * R, -0.3 * R), (-0.49 * L, 0.15 * R, 0.25 * R, -0.75 * R)),
            White, 14);
      if Hump then
         --  upper deck: a second, shorter body on top of the front fuselage
         Loft (B, ((0.47 * L, 0.10 * R, 0.08 * R, -0.55 * R), (0.43 * L, 0.55 * R, 0.45 * R, -0.75 * R),
                   (0.36 * L, 0.62 * R, 0.55 * R, -0.80 * R), (0.16 * L, 0.62 * R, 0.55 * R, -0.80 * R),
                   (0.08 * L, 0.20 * R, 0.25 * R, -0.85 * R)), White, 12);
         Box (B, (0.44 * L, 0.0, -1.1 * R), (0.010 * L, 0.45 * R, 0.10 * R), Dark);
         Box (B, (0.27 * L, 0.0, -1.0 * R), (0.10 * L, 0.63 * R, 0.06 * R), Dark);
      end if;
      Box (B, (0.462 * L, 0.0, -0.42 * R), (0.012 * L, 0.62 * R, 0.17 * R), Dark);          --  cockpit windows
      Box (B, (0.06 * L, 0.0, -0.28 * R), (0.31 * L, 1.004 * R, 0.07 * R), Dark);            --  cabin windows
      Box (B, (0.06 * L, 0.0, 0.12 * R), (0.33 * L, 1.006 * R, 0.07 * R), Tint);            --  cheat line
      --  wings (+ winglets)
      for Sg in -1 .. 1 loop
         if Sg /= 0 then
            declare
               S : constant Real := Real (Sg);
            begin
               Plate (B, (Root_LE, S * R, Wz0), (Tip_LE, S * Half, Wz1), (Tip_LE - Tip_C, S * Half, Wz1),
                      (Root_LE - Root_C, S * R, Wz0), 0.06 * R + 0.1, Wing_C, Up_N);
               Plate (B, (Tip_LE - 0.3 * Tip_C, S * Half, Wz1), (Tip_LE - 0.9 * Tip_C, S * Half, Wz1 - 0.06 * Half),
                      (Tip_LE - 1.2 * Tip_C, S * Half, Wz1 - 0.06 * Half), (Tip_LE - Tip_C, S * Half, Wz1),
                      0.08, Tint, Side_N);
            end;
         end if;
      end loop;
      --  engines
      if Rear then
         for Sg in -1 .. 1 loop
            if Sg /= 0 then
               declare
                  Y : constant Real := Real (Sg) * (R + Er * 1.15);
                  X0 : constant Real := -0.22 * L;
               begin
                  Nacelle (B, X0, Y, -0.35 * R, 0.16 * L, Er);
                  Box (B, (X0 - 0.07 * L, Y / 2.0, -0.35 * R), (0.04 * L, abs Y / 2.0, 0.12 * Er), Wing_C);   --  pylon
               end;
            end if;
         end loop;
      else
         declare
            Ys : constant array (1 .. 2) of Real := (0.34 * Half, 0.68 * Half);
            N  : constant Positive := (if Four_Engines then 2 else 1);
         begin
            for I in 1 .. N loop
               for Sg in -1 .. 1 loop
                  if Sg /= 0 then
                     declare
                        Y  : constant Real := Real (Sg) * Ys (I);
                        LE : constant Real := Root_LE - (abs Y - R) * Sweep;
                        Wz : constant Real := Wz0 + (Wz1 - Wz0) * (abs Y - R) / (Half - R);
                        Zc : constant Real := Wz + Er * 1.25;
                        X0 : constant Real := LE + 0.05 * L;
                     begin
                        Nacelle (B, X0, Y, Zc, 0.11 * L, Er);
                        Plate (B, (X0 - 0.02 * L, Y, Zc - Er * 0.9), (LE - 0.02 * L, Y, Wz),
                               (LE - 0.09 * L, Y, Wz), (X0 - 0.09 * L, Y, Zc - Er * 0.9), 0.3, Wing_C, Side_N);
                     end;
                  end if;
               end loop;
            end loop;
         end;
      end if;
      --  fin (airline colour) and horizontal tail
      Plate (B, (-0.30 * L, 0.0, -0.8 * R), (-0.43 * L, 0.0, Fin_Top), (-0.495 * L, 0.0, Fin_Top),
             (-0.47 * L, 0.0, -0.8 * R), 0.06 * R + 0.1, Tint, Side_N);
      declare
         Hz : constant Real := (if Rear then Fin_Top + 0.2 else -0.25 * R);
         Hx : constant Real := (if Rear then -0.43 * L else -0.36 * L);
         Hs : constant Real := (if Rear then 0.17 * Span else 0.19 * Span);
      begin
         for Sg in -1 .. 1 loop
            if Sg /= 0 then
               Plate (B, (Hx, 0.0, Hz), (Hx - Hs * 0.6, Real (Sg) * Hs, Hz), (Hx - Hs * 0.6 - 0.035 * L, Real (Sg) * Hs, Hz),
                      (Hx - 0.10 * L, 0.0, Hz), 0.06 * R + 0.05, (if Rear then Tint else Wing_C), Up_N);
            end if;
         end loop;
      end;
      Upload (B, M (Hull));

      --  landing gear
      Clear (B);
      declare
         Track : constant Real := (if Rear then 0.12 * L else 0.10 * L);
         Wr    : constant Real := 0.12 * Gear_H + 0.15;
         Mx    : constant Real := Root_LE - 0.16 * L;
      begin
         for Sg in -1 .. 1 loop
            if Sg /= 0 then
               Rod (B, (Mx, Real (Sg) * Track, Wz0), (Mx, Real (Sg) * Track, Gear_H - Wr), 0.12, Gear_C);
               Box (B, (Mx, Real (Sg) * Track, Gear_H - Wr), (Wr, 0.18 + 0.02 * L, Wr), Tyre);
            end if;
         end loop;
         Rod (B, (0.40 * L, 0.0, 0.8 * R), (0.40 * L, 0.0, Gear_H - Wr * 0.7), 0.08, Gear_C);
         Box (B, (0.40 * L, 0.0, Gear_H - Wr * 0.7), (Wr * 0.7, 0.25, Wr * 0.7), Tyre);
      end;
      Upload (B, M (Gear));

      --  navigation lights and beacons
      Clear (B);
      Light (B, (Tip_LE - Tip_C * 0.5, -Half - 0.1, Wz1), 0.5, 3.0, 0.0, Red_Nav);
      Light (B, (Tip_LE - Tip_C * 0.5, Half + 0.1, Wz1), 0.5, 3.0, 0.0, Green_Nav);
      Light (B, (-0.5 * L, 0.0, -0.75 * R), 0.4, 3.0, 0.0, White_L);
      Light (B, (0.0, 0.0, -R - 0.15), 0.6, 3.0, 3.0, Beacon_C);
      Light (B, (-0.05 * L, 0.0, R + 0.15), 0.6, 3.0, 3.0, Beacon_C);
      Upload (B, M (Nav));
      Clear (B);
      Light (B, (Tip_LE - Tip_C * 0.6, -Half - 0.15, Wz1), 0.9, 3.0, 2.0, White_L);
      Light (B, (Tip_LE - Tip_C * 0.6, Half + 0.15, Wz1), 0.9, 3.0, 2.0, White_L);
      Light (B, (-0.5 * L, 0.0, -0.8 * R), 0.7, 3.0, 2.0, White_L);
      Upload (B, M (Strobe));
      Clear (B);
      Light (B, (Root_LE, -R - 1.0, Wz0), 2.2, 3.0, 0.0, (1.0, 0.97, 0.9));
      Light (B, (Root_LE, R + 1.0, Wz0), 2.2, 3.0, 0.0, (1.0, 0.97, 0.9));
      Light (B, (0.40 * L, 0.0, 0.8 * R + 0.4), 1.4, 3.0, 0.0, (1.0, 0.97, 0.9));
      Upload (B, M (Land));
   end Build_Jet;

   procedure Build_Helicopter (M : in out Part_Meshes) is
      B : Builder;
   begin
      Loft (B, ((2.1, 0.2, 0.3, 0.1), (1.7, 0.68, 0.78, 0.0), (0.6, 0.75, 0.85, -0.1),
                (-0.9, 0.7, 0.8, -0.15), (-1.7, 0.38, 0.42, -0.45)), Tint, 12);
      Box (B, (1.45, 0.0, -0.3), (0.42, 0.62, 0.36), Dark);                --  canopy
      Box (B, (-0.3, 0.0, -1.0), (0.85, 0.42, 0.28), Tint);                --  engine fairing
      Rod (B, (-1.5, 0.0, -0.45), (-6.5, 0.0, -0.75), 0.17, Tint);         --  tail boom
      Plate (B, (-6.2, 0.0, -0.6), (-6.55, 0.0, -1.75), (-6.9, 0.0, -1.75), (-6.75, 0.0, -0.5), 0.08, Tint, Side_N);
      Plate (B, (-4.6, -0.9, -0.7), (-4.6, 0.9, -0.7), (-5.0, 0.9, -0.7), (-5.0, -0.9, -0.7), 0.06, Tint, Up_N);
      Rod (B, (0.0, 0.0, -1.2), (0.0, 0.0, -1.55), 0.07, Gear_C);           --  mast
      for Sg in -1 .. 1 loop
         if Sg /= 0 then
            Rod (B, (1.3, Real (Sg) * 0.95, 1.28), (-1.5, Real (Sg) * 0.95, 1.28), 0.05, Gear_C);   --  skids
            Rod (B, (0.8, Real (Sg) * 0.95, 1.28), (0.7, Real (Sg) * 0.55, 0.6), 0.04, Gear_C);
            Rod (B, (-0.8, Real (Sg) * 0.95, 1.28), (-0.8, Real (Sg) * 0.55, 0.6), 0.04, Gear_C);
         end if;
      end loop;
      Upload (B, M (Hull));
      Clear (B);
      Box (B, (0.0, 0.0, -1.58), (5.1, 0.16, 0.025), (0.15, 0.15, 0.16));  --  main rotor (two blades)
      Upload (B, M (Rotor));
      Clear (B);
      Box (B, (0.0, 0.0, 0.0), (0.06, 0.02, 0.78), (0.15, 0.15, 0.16));   --  tail rotor
      Upload (B, M (Tail_Rotor));
      Clear (B);
      Light (B, (0.2, -0.8, -0.25), 0.35, 3.0, 0.0, Red_Nav);
      Light (B, (0.2, 0.8, -0.25), 0.35, 3.0, 0.0, Green_Nav);
      Light (B, (-6.9, 0.0, -0.7), 0.3, 3.0, 0.0, White_L);
      Light (B, (-0.6, 0.0, -1.32), 0.5, 3.0, 3.0, Beacon_C);
      Upload (B, M (Nav));
      Clear (B);
      Light (B, (-6.8, 0.0, -1.8), 0.5, 3.0, 2.0, White_L);
      Upload (B, M (Strobe));
      Clear (B);
      Light (B, (1.9, 0.0, 0.45), 1.4, 3.0, 0.0, (1.0, 0.97, 0.9));
      Upload (B, M (Land));
   end Build_Helicopter;

   procedure Init_GL is
   begin
      Build_Jet (Models (Narrow_Body), L => 37.6, R => 1.98, Span => 34.1, Er => 1.0, Gear_H => 3.3, Rear => False);
      Build_Jet (Models (Wide_Body), L => 63.7, R => 2.95, Span => 60.9, Er => 1.55, Gear_H => 4.9, Rear => False);
      Build_Jet (Models (Business_Jet), L => 20.0, R => 1.05, Span => 19.0, Er => 0.55, Gear_H => 1.75, Rear => True);
      Build_Jet (Models (Rear_Jet), L => 45.1, R => 1.67, Span => 32.9, Er => 0.85, Gear_H => 2.9, Rear => True);
      Build_Jet (Models (Jumbo), L => 70.7, R => 3.2, Span => 64.4, Er => 1.4, Gear_H => 5.1, Rear => False,
                 Four_Engines => True, Hump => True);
      Build_Helicopter (Models (Helicopter));
   end Init_GL;

   function Gear_Height (K : Kind) return Real is
     (case K is
         when Light_Single => 1.15, when Business_Jet => 1.75, when Narrow_Body => 3.3, when Rear_Jet => 2.9,
         when Wide_Body => 4.9, when Jumbo => 5.1, when Fighter => 2.05, when Helicopter => 1.3);

   function Length (K : Kind) return Real is
     (case K is
         when Light_Single => 8.3, when Business_Jet => 20.0, when Narrow_Body => 37.6, when Rear_Jet => 45.1,
         when Wide_Body => 63.7, when Jumbo => 70.7, when Fighter => 15.0, when Helicopter => 12.0);

   procedure Draw (K : Kind; Pos : Vec3; Rot : Mat3; Tint : Vec3; Gear_Down : Boolean; Rotor_Angle : Real) is
      Parts : Part_Meshes renames Models (K);
   begin
      case K is
         when Light_Single =>
            Plane_Model.Draw_Static (Plane_Model.Light_Single, Pos, Rot, True);
         when Fighter =>
            Plane_Model.Draw_Static (Plane_Model.Fighter, Pos, Rot, Gear_Down);
         when others =>
            Scenery.Begin_Lit (Render_Ctx.Model (Pos, Rot));
            Scenery.Set_Tint (Tint);
            Draw (Parts (Hull));
            if Gear_Down then
               Draw (Parts (Gear));
            end if;
            if K = Helicopter then
               Scenery.Begin_Lit (Render_Ctx.Model (Pos, Rot * Axis_Rot ((0.0, 0.0, 1.0), Rotor_Angle)));
               Draw (Parts (Rotor));
               Scenery.Begin_Lit (Render_Ctx.Model (Pos + Rot * Tail_Rotor_Pivot,
                                                    Rot * Axis_Rot ((0.0, 1.0, 0.0), Rotor_Angle * 5.0)));
               Draw (Parts (Tail_Rotor));
            end if;
      end case;
   end Draw;

   procedure Draw_Lights (K : Kind; Pos : Vec3; Rot : Mat3; Phase : Real; Landing_Lights, Strobes : Boolean) is
      Parts : Part_Meshes renames Models (K);
   begin
      Scenery.Set_Light_Model (Render_Ctx.Model (Pos, Rot), Phase);
      case K is
         when Light_Single =>
            Plane_Model.Draw_Static_Lights (Plane_Model.Light_Single);
         when Fighter =>
            Plane_Model.Draw_Static_Lights (Plane_Model.Fighter);
         when others =>
            Draw (Parts (Nav), GL.GL_POINTS);
            if Strobes then
               Draw (Parts (Strobe), GL.GL_POINTS);
            end if;
            if Landing_Lights then
               Draw (Parts (Land), GL.GL_POINTS);
            end if;
      end case;
   end Draw_Lights;
end Traffic_Models;
