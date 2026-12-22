-- ***************************************************************************
--                        Ada Flight Simulator - HUD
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
with Ada.Strings.Fixed;      use Ada.Strings.Fixed;
with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Gtkada.Types;
with Glib;                   use Glib;
with Cairo;                  use Cairo;
with Math3D;                 use Math3D;
with Sim; use type Sim.View_Kind;
with Aircraft; use type Aircraft.Panel_Kind;
with Terrain;
with Vector_Tiles;
with Weather;
with Joystick;
with Nav; use type Nav.Station_Kind;
with Traffic;
with Activity;
with Autopilot;
with Formation;
with Atc_Flight;
with Atc_Traffic;
with Render_Ctx;
with Geo;
with Ground_Control;
with Heli_Missions;
with Taxiways;
with Airports; use type Airports.Navaid_Kind;
with Sound;
with Capture;
with Failures;
with Landing_Challenge;
with Sky;

package body HUD is

   Cr : Cairo_Context;
   Max_G : Real := 1.0;

   type Real_List is array (Positive range <>) of Real;
   type String_Array is array (Positive range <>) of Unbounded_String;

   --  Real-valued wrappers -------------------------------------------------
   procedure Color (R, G, B : Real; A : Real := 1.0) is
   begin
      Set_Source_Rgba (Cr, Gdouble (R), Gdouble (G), Gdouble (B), Gdouble (A));
   end Color;
   procedure Move (X, Y : Real) is begin Move_To (Cr, Gdouble (X), Gdouble (Y)); end Move;
   procedure Line (X, Y : Real) is begin Line_To (Cr, Gdouble (X), Gdouble (Y)); end Line;
   procedure Width (W : Real) is begin Set_Line_Width (Cr, Gdouble (W)); end Width;
   procedure Circle (X, Y, R : Real) is
   begin
      New_Path (Cr);
      Arc (Cr, Gdouble (X), Gdouble (Y), Gdouble (R), 0.0, Gdouble (2.0 * Pi));
   end Circle;
   procedure Arc_Path (X, Y, R, A0, A1 : Real) is
   begin
      New_Path (Cr);
      Arc (Cr, Gdouble (X), Gdouble (Y), Gdouble (R), Gdouble (A0), Gdouble (A1));
   end Arc_Path;
   procedure Rect (X, Y, W, H : Real) is
   begin
      Rectangle (Cr, Gdouble (X), Gdouble (Y), Gdouble (W), Gdouble (H));
   end Rect;
   procedure Font (Size : Real; Bold : Boolean := False; Mono : Boolean := False) is
   begin
      Select_Font_Face (Cr, (if Mono then "Monospace" else "Sans"), Cairo_Font_Slant_Normal,
                        (if Bold then Cairo_Font_Weight_Bold else Cairo_Font_Weight_Normal));
      Set_Font_Size (Cr, Gdouble (Size));
   end Font;
   function Text_Width (S : String) return Real is
      E : aliased Cairo_Text_Extents;
      P : constant Gtkada.Types.Chars_Ptr := Gtkada.Types.New_String (S);
   begin
      Text_Extents (Cr, P, E'Access);
      Gtkada.Types.g_free (P);
      return Real (E.X_Advance);
   end Text_Width;
   procedure Text (X, Y : Real; S : String) is
   begin
      Move (X, Y);
      Show_Text (Cr, S);
   end Text;
   procedure Text_C (X, Y : Real; S : String) is   --  centred
   begin
      Text (X - Text_Width (S) / 2.0, Y, S);
   end Text_C;

   function I (X : Real) return String is (Trim (Integer'Image (Integer (X)), Ada.Strings.Left));
   function Pad (X : Integer; W : Positive) return String is
      S : constant String := Trim (Integer'Image (abs X), Ada.Strings.Left);
   begin
      return (if S'Length < W then (W - S'Length) * '0' & S else S);
   end Pad;
   --  fixed-point formatting with N decimals
   function Fix (X : Real; N : Natural := 1) return String is
      Scale : constant Real := 10.0 ** N;
      V : constant Long_Long_Integer := Long_Long_Integer (abs X * Scale);
      Whole : constant String := Trim (Long_Long_Integer'Image (V / Long_Long_Integer (Scale)), Ada.Strings.Left);
      Frac : constant String := Trim (Long_Long_Integer'Image (V mod Long_Long_Integer (Scale) + Long_Long_Integer (Scale)),
                                      Ada.Strings.Left);
   begin
      return (if X < 0.0 and V /= 0 then "-" else "") & Whole
        & (if N > 0 then "." & Frac (Frac'First + 1 .. Frac'Last) else "");
   end Fix;

   --  Gauges ---------------------------------------------------------------
   procedure Bezel (X, Y, R : Real) is
   begin
      Circle (X, Y, R + 4.0);
      Color (0.18, 0.18, 0.19);
      Fill (Cr);
      Circle (X, Y, R);
      Color (0.05, 0.05, 0.06);
      Fill (Cr);
   end Bezel;

   procedure Needle (X, Y, R, Ang : Real; W : Real := 3.0; Frac : Real := 0.85) is
   begin
      Width (W);
      Color (0.95, 0.95, 0.95);
      Move (X, Y);
      Line (X + Cos (Ang) * R * Frac, Y + Sin (Ang) * R * Frac);
      Stroke (Cr);
      Circle (X, Y, W * 1.2);
      Fill (Cr);
   end Needle;

   procedure Ticks (X, Y, R, A0, A1 : Real; N : Positive; Len : Real; W : Real := 1.5) is
   begin
      Width (W);
      Color (0.9, 0.9, 0.9);
      for K in 0 .. N loop
         declare
            A : constant Real := A0 + (A1 - A0) * Real (K) / Real (N);
         begin
            Move (X + Cos (A) * (R - Len), Y + Sin (A) * (R - Len));
            Line (X + Cos (A) * (R - 2.0), Y + Sin (A) * (R - 2.0));
         end;
      end loop;
      Stroke (Cr);
   end Ticks;

   procedure Airspeed (X, Y, R : Real) is
      M   : Aircraft.Model renames Aircraft.Current;
      Max : constant Real := (if M.Asi_Max > 0.0 then M.Asi_Max else 200.0);
      Step : constant Real := Max / 10.0;
      A0  : constant Real := -Pi / 2.0;
      function Ang (V : Real) return Real is (A0 + Clamp (V, 0.0, Max) / Max * 2.0 * Pi * 0.92);
      procedure Band (V0, V1, Rr : Real; Wd : Real) is
      begin
         Width (Wd);
         Arc_Path (X, Y, Rr, Ang (V0), Ang (V1));
         Stroke (Cr);
      end Band;
   begin
      Bezel (X, Y, R);
      if M.White_Hi > 0.0 then
         Color (0.9, 0.9, 0.9); Band (M.White_Lo, M.White_Hi, R * 0.80, R * 0.06);
      end if;
      if M.Green_Hi > 0.0 then
         Color (0.1, 0.75, 0.2); Band (M.Green_Lo, M.Green_Hi, R * 0.88, R * 0.07);
      end if;
      if M.Yellow_Hi > 0.0 then
         Color (0.95, 0.8, 0.1); Band (M.Green_Hi, M.Yellow_Hi, R * 0.88, R * 0.07);
         Color (0.9, 0.1, 0.1); Band (M.Yellow_Hi - 1.0, M.Yellow_Hi + 2.0, R * 0.88, R * 0.12);
      end if;
      Ticks (X, Y, R, Ang (0.0), Ang (Max), 20, R * 0.12);
      Font (R * 0.16, True);
      Color (0.95, 0.95, 0.95);
      for V in 1 .. 9 loop
         declare
            A : constant Real := Ang (Real (V) * Step);
         begin
            Text_C (X + Cos (A) * R * 0.62, Y + Sin (A) * R * 0.62 + R * 0.06, I (Real (V) * Step));
         end;
      end loop;
      Font (R * 0.12);
      Text_C (X, Y + R * 0.38, "KNOTS");
      Needle (X, Y, R, Ang (Sim.Plane.IAS_Kt));
   end Airspeed;

   procedure Attitude (X, Y, R : Real) is
      Px_Deg : constant Real := R / 28.0;
   begin
      Bezel (X, Y, R);
      Save (Cr);
      Circle (X, Y, R - 2.0);
      Clip (Cr);
      Translate (Cr, Gdouble (X), Gdouble (Y));
      Rotate (Cr, Gdouble (-Sim.Plane.Roll * Deg));
      Translate (Cr, 0.0, Gdouble (Sim.Plane.Pitch * Px_Deg));
      Color (0.25, 0.55, 0.9);
      Rect (-2.0 * R, -4.0 * R, 4.0 * R, 4.0 * R);
      Fill (Cr);
      Color (0.55, 0.35, 0.15);
      Rect (-2.0 * R, 0.0, 4.0 * R, 4.0 * R);
      Fill (Cr);
      Color (1.0, 1.0, 1.0);
      Width (2.0);
      Move (-2.0 * R, 0.0); Line (2.0 * R, 0.0);
      Stroke (Cr);
      Width (1.5);
      for P in -6 .. 6 loop
         if P /= 0 then
            declare
               Yp : constant Real := -Real (P) * 5.0 * Px_Deg;
               Hw : constant Real := (if P mod 2 = 0 then R * 0.28 else R * 0.14);
            begin
               Move (-Hw, Yp); Line (Hw, Yp);
            end;
         end if;
      end loop;
      Stroke (Cr);
      Restore (Cr);
      --  bank scale
      Save (Cr);
      Translate (Cr, Gdouble (X), Gdouble (Y));
      Width (2.0);
      Color (1.0, 1.0, 1.0);
      for B of Real_List'(-60.0, -45.0, -30.0, -20.0, -10.0, 10.0, 20.0, 30.0, 45.0, 60.0) loop
         declare
            A : constant Real := (B - 90.0) * Deg;
            L : constant Real := (if abs B = 30.0 or abs B = 60.0 then R * 0.14 else R * 0.08);
         begin
            Move (Cos (A) * (R - 2.0), Sin (A) * (R - 2.0));
            Line (Cos (A) * (R - 2.0 - L), Sin (A) * (R - 2.0 - L));
         end;
      end loop;
      Stroke (Cr);
      Rotate (Cr, Gdouble (-Sim.Plane.Roll * Deg));
      Color (1.0, 0.85, 0.1);
      Move (0.0, -R + 4.0); Line (-R * 0.06, -R + 16.0); Line (R * 0.06, -R + 16.0); Close_Path (Cr);
      Fill (Cr);
      Restore (Cr);
      --  fixed aircraft symbol
      Color (1.0, 0.75, 0.05);
      Width (4.0);
      Move (X - R * 0.55, Y); Line (X - R * 0.18, Y); Line (X - R * 0.08, Y + R * 0.08);
      Move (X + R * 0.55, Y); Line (X + R * 0.18, Y); Line (X + R * 0.08, Y + R * 0.08);
      Stroke (Cr);
      Circle (X, Y, 3.5);
      Fill (Cr);
   end Attitude;

   procedure Altimeter (X, Y, R : Real) is
      Ft : constant Real := Sim.Plane.Alt / 0.3048 - 3.7;   --  CG height minus pitot offset ~ indicated
      function Ang (Frac : Real) return Real is (-Pi / 2.0 + Frac * 2.0 * Pi);
   begin
      Bezel (X, Y, R);
      Ticks (X, Y, R, Ang (0.0), Ang (1.0), 50, R * 0.07, 1.0);
      Ticks (X, Y, R, Ang (0.0), Ang (1.0), 10, R * 0.14, 2.0);
      Font (R * 0.18, True);
      Color (0.95, 0.95, 0.95);
      for K in 0 .. 9 loop
         Text_C (X + Cos (Ang (Real (K) / 10.0)) * R * 0.66, Y + Sin (Ang (Real (K) / 10.0)) * R * 0.66 + R * 0.07,
                 I (Real (K)));
      end loop;
      --  digital drum
      Color (0.0, 0.0, 0.0);
      Rect (X - R * 0.42, Y + R * 0.18, R * 0.84, R * 0.24);
      Fill (Cr);
      Font (R * 0.19, True, True);
      Color (0.95, 0.95, 0.95);
      Text_C (X, Y + R * 0.36, I (Real'Floor (Ft / 10.0) * 10.0));
      Font (R * 0.11);
      Color (0.7, 0.7, 0.7);
      Text_C (X, Y - R * 0.3, "QNH " & I (Sim.Wx.QNH_HPa));
      Width (5.0);
      Color (0.95, 0.95, 0.95);
      Move (X, Y);
      Line (X + Cos (Ang (Ft / 10_000.0)) * R * 0.45, Y + Sin (Ang (Ft / 10_000.0)) * R * 0.45);
      Stroke (Cr);
      Needle (X, Y, R, Ang (Ft / 1000.0 - Real'Floor (Ft / 1000.0)), 2.5, 0.9);
   end Altimeter;

   procedure Turn_Coordinator (X, Y, R : Real) is
      P : Vec3 renames Sim.Plane.Omega;
      Phi : constant Real := Sim.Plane.Roll * Deg;
      Yaw_Rate : constant Real := (P.Y * Sin (Phi) + P.Z * Cos (Phi)) / Real'Max (Cos (Sim.Plane.Pitch * Deg), 0.2);
      Tilt : constant Real := Clamp (Yaw_Rate / (3.0 * Deg) * 20.0, -40.0, 40.0) * Deg;
      Ball : constant Real := Clamp (-Sim.Plane.Beta * 0.06, -1.0, 1.0);
   begin
      Bezel (X, Y, R);
      Width (2.5);
      Color (0.95, 0.95, 0.95);
      for A of Real_List'(0.0, 20.0, -20.0) loop
         declare
            Aa : constant Real := (A + 180.0) * Deg;
            Ab : constant Real := (A) * Deg;
         begin
            Move (X + Cos (Aa) * R * 0.92, Y + Sin (Aa) * R * 0.92 + (if A = 0.0 then 0.0 else 0.0));
            Line (X + Cos (Aa) * R * 0.78, Y + Sin (Aa) * R * 0.78);
            Move (X + Cos (Ab) * R * 0.92, Y + Sin (Ab) * R * 0.92);
            Line (X + Cos (Ab) * R * 0.78, Y + Sin (Ab) * R * 0.78);
         end;
      end loop;
      Stroke (Cr);
      Save (Cr);
      Translate (Cr, Gdouble (X), Gdouble (Y));
      Rotate (Cr, Gdouble (Tilt));
      Width (4.0);
      Move (-R * 0.7, 0.0); Line (R * 0.7, 0.0);
      Move (0.0, 0.0); Line (0.0, -R * 0.22);
      Stroke (Cr);
      Circle (0.0, 0.0, R * 0.1);
      Fill (Cr);
      Restore (Cr);
      --  inclinometer
      Color (0.15, 0.15, 0.15);
      Rect (X - R * 0.5, Y + R * 0.4, R * 1.0, R * 0.2);
      Fill (Cr);
      Color (0.95, 0.95, 0.95);
      Width (1.5);
      Move (X - R * 0.09, Y + R * 0.4); Line (X - R * 0.09, Y + R * 0.6);
      Move (X + R * 0.09, Y + R * 0.4); Line (X + R * 0.09, Y + R * 0.6);
      Stroke (Cr);
      Color (0.0, 0.0, 0.0);
      Circle (X + Ball * R * 0.4, Y + R * 0.5, R * 0.08);
      Fill (Cr);
      Font (R * 0.11);
      Color (0.8, 0.8, 0.8);
      Text_C (X, Y - R * 0.45, "TURN COORDINATOR");
      Text (X - R * 0.85, Y + R * 0.28, "L");
      Text (X + R * 0.75, Y + R * 0.28, "R");
   end Turn_Coordinator;

   procedure Heading_Ind (X, Y, R : Real) is
      Hdg : constant Real := Sim.Plane.Heading;
   begin
      Bezel (X, Y, R);
      Save (Cr);
      Translate (Cr, Gdouble (X), Gdouble (Y));
      Rotate (Cr, Gdouble (-Hdg * Deg));
      Width (1.5);
      Color (0.9, 0.9, 0.9);
      for K in 0 .. 71 loop
         declare
            A : constant Real := Real (K) * 5.0 * Deg - Pi / 2.0;
            L : constant Real := (if K mod 2 = 0 then R * 0.12 else R * 0.07);
         begin
            Move (Cos (A) * (R - 3.0), Sin (A) * (R - 3.0));
            Line (Cos (A) * (R - 3.0 - L), Sin (A) * (R - 3.0 - L));
         end;
      end loop;
      Stroke (Cr);
      Font (R * 0.17, True);
      for K in 0 .. 11 loop
         declare
            Lbl : constant String :=
              (case K is when 0 => "N", when 3 => "E", when 6 => "S", when 9 => "W", when others => I (Real (K * 3)));
         begin
            Save (Cr);
            Rotate (Cr, Gdouble (Real (K) * 30.0 * Deg));
            Text_C (0.0, -R * 0.62, Lbl);
            Restore (Cr);
         end;
      end loop;
      Restore (Cr);
      --  lubber line and aircraft
      Color (1.0, 0.6, 0.1);
      Width (3.0);
      Move (X, Y - R + 2.0); Line (X, Y - R * 0.78);
      Stroke (Cr);
      Color (0.95, 0.95, 0.95);
      Width (3.0);
      Move (X, Y - R * 0.3); Line (X, Y + R * 0.3);
      Move (X - R * 0.25, Y - R * 0.02); Line (X + R * 0.25, Y - R * 0.02);
      Move (X - R * 0.1, Y + R * 0.25); Line (X + R * 0.1, Y + R * 0.25);
      Stroke (Cr);
      Font (R * 0.14, True, True);
      Color (0.0, 0.0, 0.0);
      Rect (X - R * 0.22, Y + R * 0.36, R * 0.44, R * 0.2);
      Fill (Cr);
      Color (1.0, 1.0, 1.0);
      Text_C (X, Y + R * 0.51, Pad (Integer (Hdg) mod 360, 3));
      --  ADF bearing pointer (yellow), relative to the heading card
      declare
         A : constant Nav.Indication := Nav.ADF_Indication (Sim.Plane);
      begin
         if A.Valid then
            declare
               Ang : constant Real := (A.Bearing - Hdg - 90.0) * Deg;
            begin
               Color (1.0, 0.85, 0.1);
               Width (3.0);
               Move (X - Cos (Ang) * R * 0.75, Y - Sin (Ang) * R * 0.75);
               Line (X + Cos (Ang) * R * 0.75, Y + Sin (Ang) * R * 0.75);
               Stroke (Cr);
               Move (X + Cos (Ang) * R * 0.78, Y + Sin (Ang) * R * 0.78);
               Line (X + Cos (Ang + 2.7) * R * 0.6, Y + Sin (Ang + 2.7) * R * 0.6);
               Line (X + Cos (Ang - 2.7) * R * 0.6, Y + Sin (Ang - 2.7) * R * 0.6);
               Close_Path (Cr);
               Fill (Cr);
            end;
         end if;
      end;
   end Heading_Ind;

   --  NAV1 course deviation indicator with glide slope and DME
   procedure CDI (X, Y, R : Real) is
      Ind : constant Nav.Indication := Nav.NAV1_Indication (Sim.Plane);
      Is_ILS : constant Boolean := Nav.NAV1.Kind = Nav.ILS;
   begin
      Bezel (X, Y, R);
      --  OBS card
      Save (Cr);
      Translate (Cr, Gdouble (X), Gdouble (Y));
      Rotate (Cr, Gdouble (-Nav.OBS * Deg));
      Width (1.2);
      Color (0.85, 0.85, 0.85);
      for K in 0 .. 35 loop
         declare
            A : constant Real := Real (K) * 10.0 * Deg - Pi / 2.0;
            L : constant Real := (if K mod 3 = 0 then R * 0.12 else R * 0.06);
         begin
            Move (Cos (A) * (R - 3.0), Sin (A) * (R - 3.0));
            Line (Cos (A) * (R - 3.0 - L), Sin (A) * (R - 3.0 - L));
         end;
      end loop;
      Stroke (Cr);
      Font (R * 0.13, True);
      for K in 0 .. 3 loop
         Save (Cr);
         Rotate (Cr, Gdouble (Real (K) * 90.0 * Deg));
         Text_C (0.0, -R * 0.7, (case K is when 0 => "N", when 1 => "E", when 2 => "S", when others => "W"));
         Restore (Cr);
      end loop;
      Restore (Cr);
      --  dots
      Color (0.9, 0.9, 0.9);
      for K in -5 .. 5 loop
         if K /= 0 then
            Circle (X + Real (K) * R * 0.11, Y, 2.0);
            Fill (Cr);
            Circle (X, Y + Real (K) * R * 0.11, 2.0);
            Fill (Cr);
         end if;
      end loop;
      if Ind.Valid then
         --  course needle
         Width (3.0);
         Color (1.0, 1.0, 1.0);
         Move (X + Ind.Needle * R * 0.55, Y - R * 0.55);
         Line (X + Ind.Needle * R * 0.55, Y + R * 0.55);
         Stroke (Cr);
         --  TO / FROM
         Color (1.0, 1.0, 1.0);
         Font (R * 0.13, True);
         Text_C (X + R * 0.45, Y - R * 0.2, (if Ind.To_From > 0 then "TO" else "FR"));
         if Is_ILS then
            if Ind.GS_Valid then
               Color (1.0, 1.0, 1.0);
               Move (X - R * 0.55, Y - Ind.GS_Needle * R * 0.55);
               Line (X + R * 0.55, Y - Ind.GS_Needle * R * 0.55);
               Stroke (Cr);
            else
               Color (0.9, 0.15, 0.1);
               Rect (X - R * 0.62, Y - R * 0.38, R * 0.18, R * 0.12);
               Fill (Cr);
               Font (R * 0.09, True);
               Color (1.0, 1.0, 1.0);
               Text (X - R * 0.61, Y - R * 0.29, "GS");
            end if;
         end if;
      else
         Color (0.9, 0.15, 0.1);
         Rect (X - R * 0.2, Y - R * 0.45, R * 0.4, R * 0.15);
         Fill (Cr);
         Font (R * 0.11, True);
         Color (1.0, 1.0, 1.0);
         Text_C (X, Y - R * 0.34, "NAV");
      end if;
      --  labels: station ident and DME
      Font (R * 0.12, True, True);
      Color (0.3, 1.0, 0.4);
      Text_C (X, Y + R * 0.72, (if Nav.NAV1.Kind = Nav.None then "----"
                                 else To_String (Nav.NAV1.Ident)
                                      & (if Ind.DME_Valid then " " & Fix (Ind.DME_NM, 1) & "nm" else "")));
      Font (R * 0.1);
      Color (0.8, 0.8, 0.8);
      Text_C (X, Y - R * 0.82, (if Is_ILS then "ILS" else "OBS " & Pad (Integer (Nav.OBS) mod 360, 3)));
   end CDI;

   procedure VSI (X, Y, R : Real) is
      function Ang (V : Real) return Real is (Pi + Clamp (V, -2000.0, 2000.0) / 2000.0 * Pi * 0.9);
   begin
      Bezel (X, Y, R);
      Ticks (X, Y, R, Ang (-2000.0), Ang (2000.0), 20, R * 0.1);
      Font (R * 0.17, True);
      Color (0.95, 0.95, 0.95);
      for K in -4 .. 4 loop
         declare
            A : constant Real := Ang (Real (K) * 500.0);
         begin
            Text_C (X + Cos (A) * R * 0.64, Y + Sin (A) * R * 0.64 + R * 0.06, I (Real (abs K) * 5.0));
         end;
      end loop;
      Font (R * 0.11);
      Text_C (X + R * 0.15, Y - R * 0.12, "UP");
      Text_C (X + R * 0.15, Y + R * 0.2, "DOWN");
      Text_C (X + R * 0.15, Y + R * 0.42, "100 FT/MIN");
      Needle (X, Y, R, Ang (Sim.Plane.VS_Fpm));
   end VSI;

   procedure Tach (X, Y, R : Real) is
      Heli : constant Boolean := Aircraft."=" (Aircraft.Current.Engine, Aircraft.Turboshaft);
      --  aeroplanes: engine rpm 0 .. 3500; helicopter: rotor rpm 0 .. 120 %
      Top  : constant Real := (if Heli then 120.0 else 3500.0);
      function Ang (V : Real) return Real is (Pi * 0.75 + Clamp (V, 0.0, Top) / Top * Pi * 1.5);
   begin
      Bezel (X, Y, R);
      Color (0.1, 0.75, 0.2);
      Width (R * 0.08);
      if Heli then
         Arc_Path (X, Y, R * 0.86, Ang (95.0), Ang (104.0));
      else
         Arc_Path (X, Y, R * 0.86, Ang (2100.0), Ang (2700.0));
      end if;
      Stroke (Cr);
      Ticks (X, Y, R, Ang (0.0), Ang (Top), (if Heli then 6 else 7), R * 0.14);
      Font (R * 0.17, True);
      Color (0.95, 0.95, 0.95);
      if Heli then
         for K in 0 .. 6 loop
            Text_C (X + Cos (Ang (Real (K) * 20.0)) * R * 0.62, Y + Sin (Ang (Real (K) * 20.0)) * R * 0.62 + R * 0.06,
                    I (Real (K) * 20.0));
         end loop;
         Font (R * 0.11);
         Text_C (X, Y + R * 0.35, "ROTOR %");
         --  torque in % of the maximum (100 % = full collective at sea level)
         Text_C (X, Y + R * 0.55, "TQ " & I (100.0 * Sim.Plane.Thrust / Real'Max (Aircraft.Current.Rotor_T_Max, 1.0)));
      else
         for K in 0 .. 7 loop
            Text_C (X + Cos (Ang (Real (K) * 500.0)) * R * 0.62, Y + Sin (Ang (Real (K) * 500.0)) * R * 0.62 + R * 0.06,
                    I (Real (K) * 5.0));
         end loop;
         Font (R * 0.11);
         Text_C (X, Y + R * 0.45, "RPM x100");
      end if;
      Needle (X, Y, R, Ang (Sim.Plane.RPM));
   end Tach;

   procedure Panel (W, H : Real) is
      --  6 gauges + tachometer + levers/annunciators need about 19.5 R of width
      R   : constant Real := Real'Min (Real'Min (230.0, H * 0.3) * 0.42, W / 21.8);
      Ph  : constant Real := R / 0.42;
      Top : constant Real := H - Ph;
      Gap : constant Real := R * 2.25;
      X0  : Real := (W - R * 21.8) / 2.0 + R * 1.1;
      Cy  : constant Real := Top + Ph / 2.0;
   begin
      Color (0.11, 0.11, 0.12, 0.92);
      Rect (0.0, Top, W, Ph);
      Fill (Cr);
      Color (0.22, 0.22, 0.24);
      Rect (0.0, Top, W, 3.0);
      Fill (Cr);
      Airspeed (X0, Cy, R);           X0 := X0 + Gap;
      Attitude (X0, Cy, R);           X0 := X0 + Gap;
      Altimeter (X0, Cy, R);          X0 := X0 + Gap;
      Turn_Coordinator (X0, Cy, R);   X0 := X0 + Gap;
      Heading_Ind (X0, Cy, R);        X0 := X0 + Gap;
      VSI (X0, Cy, R);                X0 := X0 + Gap;
      CDI (X0, Cy, R);                X0 := X0 + Gap;
      Tach (X0, Cy, R * 0.8);         X0 := X0 + Gap * 0.85;
      --  throttle, flaps, trim column
      declare
         Bx : constant Real := X0 - R * 0.6;
         By : constant Real := Top + Ph * 0.12;
         Bh : constant Real := Ph * 0.62;
         procedure Bar (Xb : Real; Frac : Real; Label : String; C1, C2, C3 : Real) is
         begin
            Color (0.05, 0.05, 0.05);
            Rect (Xb, By, R * 0.22, Bh);
            Fill (Cr);
            Color (C1, C2, C3);
            Rect (Xb, By + Bh * (1.0 - Clamp (Frac, 0.0, 1.0)), R * 0.22, Bh * Clamp (Frac, 0.0, 1.0));
            Fill (Cr);
            Font (R * 0.12, True);
            Color (0.85, 0.85, 0.85);
            Text_C (Xb + R * 0.11, By + Bh + R * 0.2, Label);
         end Bar;
      begin
         Bar (Bx, Sim.Ctl.Throttle, (if Aircraft."=" (Aircraft.Current.Engine, Aircraft.Turboshaft) then "COLL" else "THR"),
              0.2, 0.4, 0.95);
         Bar (Bx + R * 0.45, Sim.Plane.Flap_Deg / 30.0, "FLAP", 0.9, 0.9, 0.9);
         --  trim: centred bar
         Color (0.05, 0.05, 0.05);
         Rect (Bx + R * 0.9, By, R * 0.22, Bh);
         Fill (Cr);
         Color (0.3, 0.85, 0.3);
         Rect (Bx + R * 0.9, By + Bh / 2.0 - Sim.Ctl.Trim * Bh - 2.0, R * 0.22, 4.0);
         Fill (Cr);
         Font (R * 0.12, True);
         Color (0.85, 0.85, 0.85);
         Text_C (Bx + R * 1.01, By + Bh + R * 0.2, "TRIM");
         --  annunciators
         Font (R * 0.13, True);
         if Sim.Ctl.Parking_Brake then
            Color (1.0, 0.25, 0.2);
            Text (Bx + R * 1.35, By + R * 0.25, "PARK BRK");
         elsif Sim.Ctl.Brake > 0.0 then
            Color (1.0, 0.7, 0.2);
            Text (Bx + R * 1.35, By + R * 0.25, "BRAKES");
         end if;
         if Sim.Plane.Stall_Warn then
            Color (1.0, 0.15, 0.1);
            Text (Bx + R * 1.35, By + R * 0.6, "STALL");
         end if;
         Color (0.8, 0.8, 0.8);
         Font (R * 0.12, False, True);
         Text (Bx + R * 1.35, By + R * 0.95, "G  " & Fix (Sim.Plane.G_Load));
         Text (Bx + R * 1.35, By + R * 1.2, "AGL" & I (Sim.Plane.AGL / 0.3048) & "ft");
         Text (Bx + R * 1.35, By + R * 1.45, "GS " & I (Sim.Plane.GS_Kt) & "kt");
      end;
      if Sky.Night > 0.0 then               --  at night the gauges are lit dim and red
         Color (0.13, 0.015, 0.0, 0.50 * Sky.Night);
         Rect (0.0, Top, W, Ph);
         Fill (Cr);
      end if;
   end Panel;


   procedure Text_Box (X, Y : Real; Lines : String_Array; Size : Real := 14.0);

   --  F-16 style head-up display ---------------------------------------------
   procedure Hud_Green (A : Real := 1.0) is
   begin
      Color (0.3, 1.0, 0.45, A);
   end Hud_Green;

   procedure Fighter_Hud (W, H : Real) is
      P     : Aircraft.State renames Sim.Plane;
      Cx    : constant Real := W / 2.0;
      Cy    : constant Real := H * 0.45;
      Px_Deg : constant Real := H / Sim.Fov_Deg;          --  screen pixels per degree
      Sc    : constant Real := Real'Max (H / 900.0, 0.7);  --  symbol scale
      Fpm_X : constant Real := Cx + P.Beta * Px_Deg * 0.0 - 0.0;
      Fpm_Y : constant Real := Cy + P.Alpha * Px_Deg;      --  velocity vector is AoA below the nose
      Roll  : constant Real := P.Roll * Deg;
      Box_W : constant Real := 90.0 * Sc;
   begin
      Set_Line_Width (Cr, Gdouble (1.6 * Sc));
      Hud_Green;
      --  boresight / waterline
      Move (Cx - 22.0 * Sc, Cy); Line (Cx - 10.0 * Sc, Cy); Line (Cx - 5.0 * Sc, Cy + 7.0 * Sc);
      Line (Cx, Cy); Line (Cx + 5.0 * Sc, Cy + 7.0 * Sc); Line (Cx + 10.0 * Sc, Cy); Line (Cx + 22.0 * Sc, Cy);
      Stroke (Cr);

      --  pitch ladder, centred on the flight path marker, rotated by roll
      Save (Cr);
      Rectangle (Cr, Gdouble (Cx - W * 0.32), Gdouble (Cy - H * 0.34), Gdouble (W * 0.64), Gdouble (H * 0.62));
      Clip (Cr);
      Translate (Cr, Gdouble (Fpm_X), Gdouble (Fpm_Y));
      Rotate (Cr, Gdouble (-Roll));
      for K in -18 .. 18 loop
         declare
            Ang : constant Real := Real (K) * 5.0;
            Yp  : constant Real := (P.Pitch - P.Alpha - Ang) * Px_Deg;   --  relative to the flight path
            Hw  : constant Real := (if K = 0 then 160.0 else 70.0) * Sc;
            Gap : constant Real := 30.0 * Sc;
         begin
            if abs Yp < H * 0.6 then
               if K < 0 then
                  Set_Dash (Cr, (1 => 8.0, 2 => 6.0), 0.0);
               end if;
               Move (-Hw, Yp); Line (-Gap, Yp);
               Move (Gap, Yp); Line (Hw, Yp);
               if K /= 0 then
                  Move (-Hw, Yp); Line (-Hw, Yp + (if K > 0 then 8.0 else -8.0) * Sc);
                  Move (Hw, Yp); Line (Hw, Yp + (if K > 0 then 8.0 else -8.0) * Sc);
               end if;
               Stroke (Cr);
               Set_Dash (Cr, (1 .. 0 => 0.0), 0.0);
               if K /= 0 then
                  Font (13.0 * Sc, True);
                  Text (Hw + 6.0 * Sc, Yp + 5.0 * Sc, I (abs Ang));
                  Text (-Hw - 26.0 * Sc, Yp + 5.0 * Sc, I (abs Ang));
               end if;
            end if;
         end;
      end loop;
      Restore (Cr);

      --  flight path marker
      Circle (Fpm_X, Fpm_Y, 7.0 * Sc);
      Stroke (Cr);
      Move (Fpm_X - 18.0 * Sc, Fpm_Y); Line (Fpm_X - 7.0 * Sc, Fpm_Y);
      Move (Fpm_X + 7.0 * Sc, Fpm_Y); Line (Fpm_X + 18.0 * Sc, Fpm_Y);
      Move (Fpm_X, Fpm_Y - 7.0 * Sc); Line (Fpm_X, Fpm_Y - 15.0 * Sc);
      Stroke (Cr);

      --  airspeed (left) and altitude (right) boxes with moving tapes
      declare
         Lx : constant Real := Cx - W * 0.25;
         Rx : constant Real := Cx + W * 0.25;
         procedure Tape (X : Real; Value, Step_Val, Px_Per_Step : Real; Left : Boolean) is
            Base : constant Real := Real'Floor (Value / Step_Val) * Step_Val;
         begin
            for K in -4 .. 4 loop
               declare
                  V : constant Real := Base + Real (K) * Step_Val;
                  Yt : constant Real := Cy - (V - Value) / Step_Val * Px_Per_Step;
               begin
                  if abs (Yt - Cy) > 16.0 * Sc then
                     Move ((if Left then X + Box_W / 2.0 else X - Box_W / 2.0), Yt);
                     Line ((if Left then X + Box_W / 2.0 - 10.0 * Sc else X - Box_W / 2.0 + 10.0 * Sc), Yt);
                     Stroke (Cr);
                     Font (12.0 * Sc);
                     Text_C (X, Yt + 4.0 * Sc, I (V));
                  end if;
               end;
            end loop;
         end Tape;
      begin
         Tape (Lx, P.IAS_Kt, 20.0, 34.0 * Sc, True);
         Tape (Rx, P.Alt / 0.3048, 200.0, 34.0 * Sc, False);
         Color (0.0, 0.0, 0.0, 0.35);
         Rect (Lx - Box_W / 2.0, Cy - 14.0 * Sc, Box_W, 28.0 * Sc);
         Rect (Rx - Box_W / 2.0, Cy - 14.0 * Sc, Box_W, 28.0 * Sc);
         Fill (Cr);
         Hud_Green;
         Rect (Lx - Box_W / 2.0, Cy - 14.0 * Sc, Box_W, 28.0 * Sc);
         Rect (Rx - Box_W / 2.0, Cy - 14.0 * Sc, Box_W, 28.0 * Sc);
         Stroke (Cr);
         Font (18.0 * Sc, True, True);
         Text_C (Lx, Cy + 7.0 * Sc, I (P.IAS_Kt));
         Text_C (Rx, Cy + 7.0 * Sc, I (Real'Floor (P.Alt / 0.3048 / 10.0) * 10.0));
         Font (14.0 * Sc, True, True);
         --  data blocks outside the tapes
         Text (Lx - Box_W / 2.0 - 100.0 * Sc, Cy - 20.0 * Sc, "AOA " & Fix (P.Alpha, 1));
         Text (Lx - Box_W / 2.0 - 100.0 * Sc, Cy + 5.0 * Sc, "M  " & Fix (P.Mach, 2));
         Text (Lx - Box_W / 2.0 - 100.0 * Sc, Cy + 30.0 * Sc, "G  " & Fix (P.G_Load, 1));
         Text (Lx - Box_W / 2.0 - 100.0 * Sc, Cy + 55.0 * Sc, "MX " & Fix (Max_G, 1));
         Text (Rx + Box_W / 2.0 + 14.0 * Sc, Cy - 20.0 * Sc, "QNH " & I (Sim.Wx.QNH_HPa));
         Text (Rx + Box_W / 2.0 + 14.0 * Sc, Cy + 5.0 * Sc, "VS  " & I (P.VS_Fpm));
         Text (Rx + Box_W / 2.0 + 14.0 * Sc, Cy + 30.0 * Sc, "AGL " & I (P.AGL / 0.3048));
      end;

      --  heading tape (top)
      declare
         Ty : constant Real := Cy - H * 0.3;
         Pxd : constant Real := 6.0 * Sc;
         Base : constant Integer := Integer (Real'Floor (P.Heading / 5.0)) * 5;
      begin
         for K in -6 .. 7 loop
            declare
               Hd : constant Integer := Base + K * 5;
               Xt : constant Real := Cx + (Real (Hd) - P.Heading) * Pxd;
            begin
               if abs (Xt - Cx) < 45.0 * Pxd then
                  Move (Xt, Ty); Line (Xt, Ty + (if Hd mod 10 = 0 then 10.0 else 5.0) * Sc);
                  Stroke (Cr);
                  if Hd mod 10 = 0 then
                     Font (12.0 * Sc);
                     Text_C (Xt, Ty - 4.0 * Sc, Pad ((Hd / 10) mod 36, 2));
                  end if;
               end if;
            end;
         end loop;
         Move (Cx, Ty + 14.0 * Sc); Line (Cx - 6.0 * Sc, Ty + 22.0 * Sc); Line (Cx + 6.0 * Sc, Ty + 22.0 * Sc);
         Close_Path (Cr);
         Stroke (Cr);
         Font (14.0 * Sc, True, True);
         Text_C (Cx, Ty - 22.0 * Sc, Pad (Integer (P.Heading) mod 360, 3));
      end;

      --  ILS / NAV deviation (localizer bar, glide slope bar) and DME
      declare
         Ind : constant Nav.Indication := Nav.NAV1_Indication (P);
         Sz  : constant Real := 110.0 * Sc;
      begin
         if Ind.Valid then
            Hud_Green;
            Set_Line_Width (Cr, Gdouble (2.0 * Sc));
            Move (Cx + Ind.Needle * Sz, Cy - Sz); Line (Cx + Ind.Needle * Sz, Cy + Sz);
            Stroke (Cr);
            if Ind.GS_Valid then
               Move (Cx - Sz, Cy - Ind.GS_Needle * Sz); Line (Cx + Sz, Cy - Ind.GS_Needle * Sz);
               Stroke (Cr);
            end if;
            Set_Line_Width (Cr, Gdouble (1.6 * Sc));
            Font (14.0 * Sc, True, True);
            Text (Cx + W * 0.25 + Box_W / 2.0 + 14.0 * Sc, Cy + 55.0 * Sc,
                  To_String (Nav.NAV1.Ident) & (if Ind.DME_Valid then " " & Fix (Ind.DME_NM, 1) else ""));
         end if;
      end;

      --  status line (bottom)
      declare
         By : constant Real := Cy + H * 0.36;
         Thr : constant Real := Sim.Ctl.Throttle;
      begin
         Font (15.0 * Sc, True, True);
         Text (Cx - 150.0 * Sc, By,
               (if P.Afterburner then "AB " elsif Thr > 0.94 then "MIL" else "THR") & " " & I (Thr * 100.0) & "%"
               & "  N1 " & I (P.N1 * 100.0) & "%");
         Text (Cx - 150.0 * Sc, By + 20.0 * Sc,
               (if P.Gear_Pos > 0.99 then "GEAR DN" elsif P.Gear_Pos < 0.01 then "       " else "GEAR TR")
               & (if P.Speedbrake_Pos > 0.05 then "  SPD BRK" else "")
               & (if Sim.Ctl.Flaps > 0 then "  FLAPS" else "")
               & (if Sim.Ctl.Parking_Brake and P.On_Ground then "  PARK BRK" else ""));
         if P.Alpha > Aircraft.Current.Alpha_Limit - 2.0 and not P.On_Ground then
            Color (1.0, 0.3, 0.2);
            Font (22.0 * Sc, True);
            Text_C (Cx, Cy + 60.0 * Sc, "AOA LIMIT");
         end if;
         if P.Gear_Pos < 0.99 and then P.AGL < 300.0 and then P.VS_Fpm < -300.0 and then not P.On_Ground then
            Color (1.0, 0.3, 0.2);
            Font (22.0 * Sc, True);
            Text_C (Cx, Cy + 90.0 * Sc, "GEAR");
         end if;
      end;
   end Fighter_Hud;

   --  compact data block for the outside views of the jet
   procedure Fighter_Data (W, H : Real) is
      P : Aircraft.State renames Sim.Plane;
   begin
      Text_Box (W / 2.0 - 260.0, H - 30.0,
        (1 => To_Unbounded_String
           (I (P.IAS_Kt) & " KIAS   M " & Fix (P.Mach, 2) & "   " & I (P.Alt / 0.3048) & " FT   HDG "
            & Pad (Integer (P.Heading) mod 360, 3) & "   G " & Fix (P.G_Load, 1) & "   "
            & (if P.Afterburner then "AB" else "THR " & I (Sim.Ctl.Throttle * 100.0) & "%")
            & (if P.Gear_Pos > 0.99 then "   GEAR DN" elsif P.Gear_Pos > 0.01 then "   GEAR TR" else "")
            & (if P.Speedbrake_Pos > 0.05 then "   SPD BRK" else ""))), 15.0);
   end Fighter_Data;


   --  Heading-up moving map ----------------------------------------------------
   procedure Map_In_Box (X0, Y0, Side, Rng : Real);

   procedure Moving_Map (W, H : Real) is
      Side  : constant Real := Real'Min (400.0, H * 0.45);
   begin
      Map_In_Box (W - Side - 16.0,
                  (if Sim.Show_Panel and Aircraft.Current.Panel /= Aircraft.Hud
                   then H - Real'Min (230.0, H * 0.3) - Side - 12.0 else H - Side - 16.0),
                  Side, Real'Max (Sim.Map_Range_NM, 1.0));
   end Moving_Map;

   --  the track flown: a point every 300 m (the last 600, about 180 km)
   Trail_Max : constant := 600;
   type Trail_Point is record
      Lat, Lon : Real := 0.0;
   end record;
   Trail     : array (0 .. Trail_Max - 1) of Trail_Point;
   Trail_N, Trail_Head : Natural := 0;     --  points kept; the next slot

   procedure Record_Trail is
      P : Aircraft.State renames Sim.Plane;
   begin
      if P.On_Ground or else P.Crashed then
         return;                           --  the track stays while standing
      end if;
      if Trail_N > 0 then
         declare
            L : Trail_Point renames Trail ((Trail_Head + Trail_Max - 1) mod Trail_Max);
            D : constant Real := Geo.Distance (L.Lat, L.Lon, P.Lat, P.Lon);
         begin
            if D > 20_000.0 then
               Trail_N := 0;               --  moved somewhere else: a new track
            elsif D < 300.0 then
               return;
            end if;
         end;
      end if;
      Trail (Trail_Head) := (P.Lat, P.Lon);
      Trail_Head := (Trail_Head + 1) mod Trail_Max;
      Trail_N := Natural'Min (Trail_N + 1, Trail_Max);
   end Record_Trail;

   --  the route on the map: a flight with ATC, a helicopter mission or the formation's round
   type Route_Of is (Atc, Heli, Round);
   function Whose return Route_Of is
     (if Atc_Flight.Map_Points > 0 then Atc elsif Heli_Missions.Map_Points > 0 then Heli else Round);
   function Route_Points return Natural is
     (case Whose is when Atc => Atc_Flight.Map_Points, when Heli => Heli_Missions.Map_Points,
                    when Round => Formation.Map_Points);
   function Route_Target return Natural is
     (case Whose is when Atc => Atc_Flight.Map_Target, when Heli => Heli_Missions.Map_Target,
                    when Round => Formation.Map_Target);
   function Route_Ident (K : Positive) return String is
     (case Whose is when Atc => Atc_Flight.Map_Ident (K), when Heli => Heli_Missions.Map_Ident (K),
                    when Round => Formation.Map_Ident (K));
   procedure Route_Pos (K : Positive; Lat, Lon : out Real) is
   begin
      case Whose is
         when Atc => Atc_Flight.Map_Pos (K, Lat, Lon);
         when Heli => Heli_Missions.Map_Pos (K, Lat, Lon);
         when Round => Formation.Map_Pos (K, Lat, Lon);
      end case;
   end Route_Pos;

   --  Helicopter missions, close to the place: seen from above, the nose up.
   --  The circle is where to be, the line the way it drifts in 3 s, the blue
   --  dot where the water would land; on the right the height and its limits
   procedure Hover_Display (H : Real) is
      Side  : constant Real := 170.0;
      X0    : constant Real := 16.0;
      Y0    : constant Real := H - Side - 16.0
        - (if Sim.Show_Panel and then Aircraft."/=" (Aircraft.Current.Panel, Aircraft.Hud) then Real'Min (230.0, H * 0.3)
           else 0.0);
      Cx    : constant Real := X0 + 72.0;
      Cy    : constant Real := Y0 + Side / 2.0 + 6.0;
      P     : Aircraft.State renames Sim.Plane;
      Hd    : constant Real := P.Heading * Deg;
      Ahead, Right, Dist, Scale, X, Y : Real;
   begin
      if Heli_Missions.Step_Now = 0 then
         return;
      end if;
      Heli_Missions.Target_Offset (Ahead, Right, Dist);
      if Dist > 400.0 then
         return;
      end if;
      Scale := 62.0 / (if Dist > 180.0 then 400.0 elsif Dist > 70.0 then 180.0 elsif Dist > 25.0 then 70.0 else 25.0);
      Color (0.02, 0.05, 0.08, 0.8);
      Rect (X0, Y0, Side, Side);
      Fill (Cr);
      declare
         S : Heli_Missions.Step renames
           Heli_Missions.All_Missions (Heli_Missions.Current).Steps (Heli_Missions.Step_Now);
      begin
         Save (Cr);
         Rect (X0, Y0, 144.0, Side);
         Clip (Cr);
         X := Cx + Right * Scale;
         Y := Cy - Ahead * Scale;
         if Heli_Missions.Good then
            Color (0.2, 1.0, 0.4);
         else
            Color (1.0, 0.8, 0.2);
         end if;
         Width (2.5);
         Arc_Path (X, Y, Real'Max (4.0, S.Radius * Scale), 0.0, 2.0 * Pi);
         Stroke (Cr);
         Circle (X, Y, 3.0);
         Fill (Cr);
         --  the helicopter and its drift
         Color (1.0, 1.0, 1.0);
         Width (2.0);
         Move (Cx - 8.0, Cy); Line (Cx + 8.0, Cy);
         Move (Cx, Cy - 11.0); Line (Cx, Cy + 11.0);
         Stroke (Cr);
         Color (0.4, 0.9, 1.0);
         Move (Cx, Cy);
         Line (Cx + 3.0 * (P.V_NED.Y * Cos (Hd) - P.V_NED.X * Sin (Hd)) * Scale,
               Cy - 3.0 * (P.V_NED.X * Cos (Hd) + P.V_NED.Y * Sin (Hd)) * Scale);
         Stroke (Cr);
         if Heli_Missions.Carrying then
            Heli_Missions.Water_Offset (P, Ahead, Right);
            Color (0.35, 0.6, 1.0);
            Circle (Cx + Right * Scale, Cy - Ahead * Scale, 5.0);
            Fill (Cr);
         end if;
         Restore (Cr);
         --  the height, 0 to twice the upper limit (landing: 30 m)
         declare
            Hi  : constant Real := (if S.High > 0.0 then S.High else 15.0);
            Bx  : constant Real := X0 + 150.0;
            Bot : constant Real := Y0 + Side - 14.0;
            Len : constant Real := Side - 44.0;
            function At_H (M : Real) return Real is (Bot - Len * Clamp (M / (2.0 * Hi), 0.0, 1.0));
         begin
            Color (0.3, 0.35, 0.4);
            Rect (Bx, Bot - Len, 8.0, Len);
            Fill (Cr);
            if S.High > 0.0 then
               Color (0.1, 0.6, 0.25);
               Rect (Bx, At_H (S.High), 8.0, At_H (S.Low) - At_H (S.High));
               Fill (Cr);
            end if;
            Color (1.0, 1.0, 1.0);
            Rect (Bx - 4.0, At_H (P.AGL) - 1.5, 16.0, 3.0);
            Fill (Cr);
         end;
         if Heli_Missions.Progress > 0.0 then
            Color (0.2, 1.0, 0.4);
            Rect (X0 + 4.0, Y0 + Side - 8.0, 138.0 * Heli_Missions.Progress, 5.0);
            Fill (Cr);
         end if;
      end;
      Font (11.0, True, True);
      Color (0.9, 0.95, 1.0);
      Text (X0 + 6.0, Y0 + 15.0, I (Dist) & " m   " & I (P.GS_Kt) & " kt   " & I (Real'Max (P.AGL, 0.0)) & " m up");
   end Hover_Display;

   --  heading-up map in a square box: runways, navaids, NAV1 course, route, track, traffic, wind
   --  taxiing: the airport's taxiways and names, runways, the route, heading up
   procedure Ground_Map (X0, Y0, Side : Real) is
      Ax    : constant Real := X0 + Side / 2.0;
      Ay    : constant Real := Y0 + Side * 0.68;
      Reach : constant := 650.0;                             --  m from the aircraft to the top
      Scale : constant Real := Side * 0.62 / Reach;          --  px per metre
      Net   : Taxiways.Network renames Ground_Control.Net.all;
      R     : Taxiways.Route renames Ground_Control.Current_Route.all;
      Hdg   : constant Real := Sim.Plane.Heading * Deg;
      Px, Py : Real;

      procedure Project (X, Y : Real; Sx, Sy : out Real) is
         Dx : constant Real := X - Px;
         Dy : constant Real := Y - Py;
      begin
         Sx := Ax + (Dx * Cos (Hdg) - Dy * Sin (Hdg)) * Scale;
         Sy := Ay - (Dx * Sin (Hdg) + Dy * Cos (Hdg)) * Scale;
      end Project;
      function Near (X, Y : Real) return Boolean is (abs (X - Px) < 1_500.0 and then abs (Y - Py) < 1_500.0);
      function Visible (X, Y : Real) return Boolean is
        (X > X0 + 8.0 and then X < X0 + Side - 14.0 and then Y > Y0 + 28.0 and then Y < Y0 + Side - 24.0);

      procedure Route_Part (D1, D2 : Real) is
         X, Y, Dir, Sx, Sy : Real;
         D : Real := D1;
      begin
         if D2 <= D1 then
            return;
         end if;
         Taxiways.Along (R, D1, X, Y, Dir);
         Project (X, Y, Sx, Sy);
         Move (Sx, Sy);
         while D < D2 loop
            D := Real'Min (D + 6.0, D2);
            Taxiways.Along (R, D, X, Y, Dir);
            Project (X, Y, Sx, Sy);
            Line (Sx, Sy);
         end loop;
         Stroke (Cr);
      end Route_Part;

      type Label is record
         Name : Unbounded_String;
         X, Y : Real := 0.0;
         D    : Real := 1.0E9;
      end record;
      Labels : array (1 .. 40) of Label;       --  each name once, where it is nearest
      N_Labels : Natural := 0;
      Sx, Sy, Tx, Ty : Real;
   begin
      Taxiways.To_Local (Net, Sim.Plane.Lat, Sim.Plane.Lon, Px, Py);
      Color (0.02, 0.05, 0.08, 0.9);
      Rect (X0, Y0, Side, Side);
      Fill (Cr);
      Save (Cr);
      Rect (X0, Y0, Side, Side);
      Clip (Cr);
      Color (0.38, 0.42, 0.48);
      for St of Net.Strips loop
         Width (Real'Max (3.0, St.Width * Scale));
         Project (St.X1, St.Y1, Sx, Sy);
         Project (St.X2, St.Y2, Tx, Ty);
         Move (Sx, Sy);
         Line (Tx, Ty);
         Stroke (Cr);
      end loop;
      Color (0.25, 0.42, 0.6);
      Width (2.0);
      for E of Net.Edges loop
         declare
            A : Taxiways.Node renames Net.Nodes (E.A);
            B : Taxiways.Node renames Net.Nodes (E.B);
         begin
            if Near (A.X, A.Y) then
               Project (A.X, A.Y, Sx, Sy);
               Project (B.X, B.Y, Tx, Ty);
               Move (Sx, Sy);
               Line (Tx, Ty);
               if Length (E.Name) in 1 .. 4 and then Visible (0.5 * (Sx + Tx), 0.5 * (Sy + Ty)) then
                  declare
                     D : constant Real := abs (0.5 * (A.X + B.X) - Px) + abs (0.5 * (A.Y + B.Y) - Py);
                     K : Natural := 0;
                  begin
                     for J in 1 .. N_Labels loop
                        if Labels (J).Name = E.Name then
                           K := J;
                        end if;
                     end loop;
                     if K = 0 and then N_Labels < Labels'Last then
                        N_Labels := N_Labels + 1;
                        K := N_Labels;
                        Labels (K).Name := E.Name;
                     end if;
                     if K /= 0 and then D < Labels (K).D then
                        Labels (K).X := 0.5 * (Sx + Tx);
                        Labels (K).Y := 0.5 * (Sy + Ty);
                        Labels (K).D := D;
                     end if;
                  end;
               end if;
            end if;
         end;
      end loop;
      Stroke (Cr);
      if Ground_Control.Shown then
         declare
            Limit : constant Real := Ground_Control.Cleared_To;
            X, Y, Dir : Real;
         begin
            Color (0.75, 0.6, 0.15);                         --  not cleared yet
            Width (2.5);
            Route_Part (Limit, Taxiways.Length (R));
            Color (0.15, 1.0, 0.35);
            Width (4.0);
            Route_Part (Ground_Control.Progress, Limit);
            if Limit < Taxiways.Length (R) - 1.0 then
               Taxiways.Along (R, Limit, X, Y, Dir);
               Dir := Dir * Deg;
               Color (1.0, 0.15, 0.1);
               Width (4.0);
               Project (X - 28.0 * Cos (Dir), Y + 28.0 * Sin (Dir), Sx, Sy);
               Project (X + 28.0 * Cos (Dir), Y - 28.0 * Sin (Dir), Tx, Ty);
               Move (Sx, Sy);
               Line (Tx, Ty);
               Stroke (Cr);
            end if;
         end;
      end if;
      Font (11.0, True, True);
      for K in 1 .. N_Labels loop
         Color (0.02, 0.05, 0.08, 0.8);
         Rect (Labels (K).X - 2.0, Labels (K).Y - 10.0, Text_Width (To_String (Labels (K).Name)) + 4.0, 13.0);
         Fill (Cr);
         Color (1.0, 0.85, 0.2);
         Text (Labels (K).X, Labels (K).Y, To_String (Labels (K).Name));
      end loop;
      for St of Net.Strips loop
         for E in 1 .. 2 loop
            if E = 1 then
               Project (St.X1, St.Y1, Sx, Sy);
            else
               Project (St.X2, St.Y2, Sx, Sy);
            end if;
            if Visible (Sx, Sy) then
               Color (1.0, 1.0, 1.0);
               Text (Sx + 6.0, Sy - 4.0, To_String (if E = 1 then St.Le else St.He));
            end if;
         end loop;
      end loop;
      Restore (Cr);
      --  own aircraft
      Color (1.0, 0.85, 0.1);
      Move (Ax, Ay - 9.0);
      Line (Ax - 6.0, Ay + 7.0);
      Line (Ax + 6.0, Ay + 7.0);
      Close_Path (Cr);
      Fill (Cr);
      Color (0.4, 0.55, 0.7);
      Width (1.5);
      Rect (X0, Y0, Side, Side);
      Stroke (Cr);
      Font (12.0, True, True);
      Color (0.9, 0.95, 1.0);
      Text (X0 + 8.0, Y0 + 18.0, "GROUND  GS " & I (Sim.Plane.GS_Kt));
      if Ground_Control.Shown then
         declare
            Words : constant String := Ground_Control.Guidance;
         begin
            Font (11.0, True, True);
            Font (Real'Max (6.0, 11.0 * Real'Min (1.0, (Side - 16.0) / Real'Max (Text_Width (Words), 1.0))), True, True);
            Color (0.4, 1.0, 0.55);
            Text (X0 + 8.0, Y0 + Side - 9.0, Words);
         end;
      end if;
   end Ground_Map;

   function On_Ground_Map return Boolean is
     (Ground_Control."/=" (Ground_Control.Net, null) and then Sim.Plane.On_Ground);

   procedure Map_In_Box (X0, Y0, Side, Rng : Real) is
      Ax    : constant Real := X0 + Side / 2.0;
      Ay    : constant Real := Y0 + Side * 0.68;
      Scale : constant Real := Side * 0.62 / (Rng * 1852.0);       --  px per metre
      P     : Aircraft.State renames Sim.Plane;
      Hdg   : constant Real := P.Heading;
      procedure Project (Lat, Lon : Real; X, Y : out Real) is
         D : constant Real := Geo.Distance (P.Lat, P.Lon, Lat, Lon);
         B : constant Real := (Geo.Bearing (P.Lat, P.Lon, Lat, Lon) - Hdg) * Deg;
      begin
         X := Ax + Sin (B) * D * Scale;
         Y := Ay - Cos (B) * D * Scale;
      end Project;
      function Visible (X, Y : Real) return Boolean is
        (X > X0 + 4.0 and then X < X0 + Side - 4.0 and then Y > Y0 + 4.0 and then Y < Y0 + Side - 4.0);
      Box_Deg : constant Real := Rng * 1852.0 * 1.6 / 111_000.0;
   begin
      if On_Ground_Map then
         Ground_Map (X0, Y0, Side);
         return;
      end if;
      Color (0.02, 0.05, 0.08, 0.85);
      Rect (X0, Y0, Side, Side);
      Fill (Cr);
      Save (Cr);
      Rect (X0, Y0, Side, Side);
      Clip (Cr);
      --  range ring
      Color (0.3, 0.45, 0.6, 0.8);
      Width (1.0);
      Arc_Path (Ax, Ay, Side * 0.31, 0.0, 2.0 * Pi);
      Stroke (Cr);
      Arc_Path (Ax, Ay, Side * 0.62, 0.0, 2.0 * Pi);
      Stroke (Cr);
      --  airports and runways
      for A of Airports.All_Airports loop
         if A.First_Rwy /= 0 and then abs (A.Lat - P.Lat) < Box_Deg
           and then abs (A.Lon - P.Lon) < Box_Deg / Real'Max (Cos (P.Lat * Deg), 0.2)
         then
            declare
               X, Y : Real;
            begin
               Project (A.Lat, A.Lon, X, Y);
               if Visible (X, Y) then
                  Color (0.9, 0.9, 0.95);
                  Width ((if To_String (A.Kind) = "large_airport" then 3.0 else 2.0));
                  for I in A.First_Rwy .. A.Last_Rwy loop
                     declare
                        R : constant Airports.Runway := Airports.All_Runways (I);
                        X1, Y1, X2, Y2 : Real;
                     begin
                        Project (R.Le.Lat, R.Le.Lon, X1, Y1);
                        Project (R.He.Lat, R.He.Lon, X2, Y2);
                        Move (X1, Y1);
                        Line (X2, Y2);
                     end;
                  end loop;
                  Stroke (Cr);
                  if Rng <= 15.0 or else To_String (A.Kind) /= "small_airport" then
                     Font (11.0, True, True);
                     Color (0.6, 0.85, 1.0);
                     Text (X + 6.0, Y - 6.0, To_String (A.Ident));
                  end if;
               end if;
            end;
         end if;
      end loop;
      --  navaids
      for N of Airports.All_Navaids loop
         if abs (N.Lat - P.Lat) < Box_Deg and then abs (N.Lon - P.Lon) < Box_Deg / Real'Max (Cos (P.Lat * Deg), 0.2) then
            declare
               X, Y : Real;
            begin
               Project (N.Lat, N.Lon, X, Y);
               if Visible (X, Y) then
                  Width (1.5);
                  if N.Kind = Airports.VOR then
                     Color (0.2, 0.9, 0.9);
                     for K in 0 .. 6 loop
                        declare
                           A : constant Real := Real (K) * Pi / 3.0;
                        begin
                           if K = 0 then
                              Move (X + 6.0 * Cos (A), Y + 6.0 * Sin (A));
                           else
                              Line (X + 6.0 * Cos (A), Y + 6.0 * Sin (A));
                           end if;
                        end;
                     end loop;
                     Stroke (Cr);
                  else
                     Color (0.9, 0.4, 0.9);
                     Circle (X, Y, 4.0);
                     Stroke (Cr);
                  end if;
                  Font (10.0, False, True);
                  Text (X + 7.0, Y + 12.0, To_String (N.Ident));
               end if;
            end;
         end if;
      end loop;
      --  NAV1 course line
      if Nav.NAV1.Kind /= Nav.None then
         declare
            Crs : constant Real := (if Nav.NAV1.Kind = Nav.ILS then Nav.NAV1.Course else Nav.OBS);
            O_Lat : constant Real := (if Nav.NAV1.Kind = Nav.ILS then Nav.NAV1.Thr_Lat else Nav.NAV1.Lat);
            O_Lon : constant Real := (if Nav.NAV1.Kind = Nav.ILS then Nav.NAV1.Thr_Lon else Nav.NAV1.Lon);
            E_Lat : Real := O_Lat;
            E_Lon : Real := O_Lon;
            X1, Y1, X2, Y2 : Real;
            Len : constant Real := (if Nav.NAV1.Kind = Nav.ILS then -18_520.0 else 150_000.0);
         begin
            Geo.Offset (E_Lat, E_Lon, Len * Sin (Crs * Deg), Len * Cos (Crs * Deg));
            Project (O_Lat, O_Lon, X1, Y1);
            Project (E_Lat, E_Lon, X2, Y2);
            Color (0.3, 1.0, 0.4, 0.9);
            Width (2.0);
            Set_Dash (Cr, (1 => 8.0, 2 => 5.0), 0.0);
            Move (X1, Y1);
            Line (X2, Y2);
            Stroke (Cr);
            Set_Dash (Cr, (1 .. 0 => 0.0), 0.0);
         end;
      end if;
      --  the track flown: a dotted trail
      if Trail_N > 1 then
         Color (1.0, 0.85, 0.1, 0.55);
         for K in 0 .. Trail_N - 1 loop
            declare
               T : Trail_Point renames Trail ((Trail_Head + Trail_Max - Trail_N + K) mod Trail_Max);
               X, Y : Real;
            begin
               Project (T.Lat, T.Lon, X, Y);
               if Visible (X, Y) then
                  Circle (X, Y, 1.4);
                  Fill (Cr);
               end if;
            end;
         end loop;
      end if;
      --  the route of the mission: legs flown dim, the active leg bright, the
      --  next point named in bold
      declare
         N   : constant Natural := Route_Points;
         Tgt : constant Natural := Route_Target;
         procedure Pos (K : Positive; X, Y : out Real) is
            La, Lo : Real;
         begin
            Route_Pos (K, La, Lo);
            Project (La, Lo, X, Y);
         end Pos;
         function Ident (K : Positive) return String is
           (Route_Ident (K));
         X1, Y1, X2, Y2 : Real;
      begin
         if N >= 2 then
            for K in 2 .. N loop
               Pos (K - 1, X1, Y1);
               Pos (K, X2, Y2);
               if Tgt /= 0 and then K < Tgt then
                  Color (0.75, 0.35, 0.8, 0.35);
                  Width (1.5);
               elsif K = Tgt then
                  Color (1.0, 0.3, 1.0, 1.0);
                  Width (3.0);
               else
                  Color (0.9, 0.35, 0.95, 0.8);
                  Width (2.0);
               end if;
               Move (X1, Y1);
               Line (X2, Y2);
               Stroke (Cr);
            end loop;
            if Tgt /= 0 then                --  straight to the next point
               Pos (Tgt, X2, Y2);
               Color (1.0, 0.3, 1.0, 0.6);
               Width (1.0);
               Set_Dash (Cr, (1 => 3.0, 2 => 4.0), 0.0);
               Move (Ax, Ay);
               Line (X2, Y2);
               Stroke (Cr);
               Set_Dash (Cr, (1 .. 0 => 0.0), 0.0);
            end if;
            for K in 1 .. N loop
               Pos (K, X1, Y1);
               if Visible (X1, Y1) and then Ident (K) /= "PPOS" then
                  Color (1.0, 0.45, 1.0, (if Tgt /= 0 and then K < Tgt then 0.45 else 1.0));
                  Width (1.5);
                  Move (X1, Y1 - 5.0); Line (X1 + 5.0, Y1); Line (X1, Y1 + 5.0); Line (X1 - 5.0, Y1);
                  Close_Path (Cr);
                  if K = Tgt then
                     Fill (Cr);
                  else
                     Stroke (Cr);
                  end if;
                  Font ((if K = Tgt then 11.0 else 10.0), K = Tgt, True);
                  Text (X1 + 7.0, Y1 - 4.0, Ident (K));
               end if;
            end loop;
         end if;
      end;
      --  live traffic (TCAS style: relative altitude in hundreds of feet)
      declare
         procedure Show (T : Traffic.Target_Info; Callsign, Type_Code : String) is
            pragma Unreferenced (Type_Code);
            X, Y : Real;
            A    : constant Real := (T.Track_Deg - Hdg) * Deg;
            Rel  : constant Integer := Integer ((T.Alt_Ft - P.Alt / 0.3048) / 100.0);
            Sz   : constant Real := (if T.On_Ground then 4.0 else 6.0);
         begin
            Project (T.Lat, T.Lon, X, Y);
            if Visible (X, Y) then
               if T.On_Ground then
                  Color (0.6, 0.6, 0.65);
               elsif abs Rel < 10 then
                  Color (1.0, 0.75, 0.2);
               else
                  Color (0.3, 0.9, 1.0);
               end if;
               Move (X + Sin (A) * Sz * 1.6, Y - Cos (A) * Sz * 1.6);
               Line (X + Sin (A + 2.5) * Sz, Y - Cos (A + 2.5) * Sz);
               Line (X + Sin (A - 2.5) * Sz, Y - Cos (A - 2.5) * Sz);
               Close_Path (Cr);
               Fill (Cr);
               if not T.On_Ground then
                  Font (9.0, False, True);
                  Text (X + 7.0, Y + 3.0, (if Rel >= 0 then "+" else "-") & Pad (abs Rel, 2)
                        & (if Rng <= 15.0 and Callsign /= "" then " " & Callsign else ""));
               end if;
            end if;
         end Show;
      begin
         Traffic.For_Each (Show'Access);
      end;
      Restore (Cr);
      --  own aircraft
      Color (1.0, 0.85, 0.1);
      Width (2.5);
      Move (Ax, Ay - 10.0); Line (Ax, Ay + 10.0);
      Move (Ax - 9.0, Ay - 2.0); Line (Ax + 9.0, Ay - 2.0);
      Move (Ax - 4.0, Ay + 8.0); Line (Ax + 4.0, Ay + 8.0);
      Stroke (Cr);
      --  frame and labels
      Color (0.4, 0.55, 0.7);
      Width (1.5);
      Rect (X0, Y0, Side, Side);
      Stroke (Cr);
      Font (12.0, True, True);
      Color (0.9, 0.95, 1.0);
      Text (X0 + 8.0, Y0 + 18.0, "TRK " & Pad (Integer (Hdg) mod 360, 3) & "  GS " & I (P.GS_Kt));
      Text (X0 + 8.0, Y0 + Side - 10.0, I (Rng) & " NM");
      declare
         Tgt : constant Natural := Route_Target;
         La, Lo : Real;
      begin
         if Tgt /= 0 then
            Route_Pos (Tgt, La, Lo);
            declare
               D   : constant Real := Geo.Distance (P.Lat, P.Lon, La, Lo);
               Brg : constant Real := Geo.Bearing (P.Lat, P.Lon, La, Lo);
               Min : constant Real := D / Real'Max (P.GS_Kt * 0.514_444, 1.0) / 60.0;
               Id  : constant String := Route_Ident (Tgt);
               Txt : constant String := Id & "  " & Pad (Integer (Brg) mod 360, 3) & "  " & I (D / 1852.0) & " nm"
                 & (if P.GS_Kt > 30.0 then "  " & I (Min) & " min" else "");
            begin
               Font (11.0, True, True);
               Color (0.02, 0.05, 0.08, 0.9);        --  the route may run behind it
               Rect (X0 + Side - Text_Width (Txt) - 13.0, Y0 + Side - 23.0, Text_Width (Txt) + 11.0, 18.0);
               Fill (Cr);
               Color (1.0, 0.45, 1.0);
               Text (X0 + Side - Text_Width (Txt) - 8.0, Y0 + Side - 10.0, Txt);
            end;
         end if;
      end;
      declare
         Wd : constant Real := (Sim.Wx.Wind_From - Hdg + 180.0) * Deg;   --  arrow: direction the wind blows to
         Wnd_X : constant Real := X0 + Side - 30.0;
         Wy  : constant Real := Y0 + 30.0;
      begin
         if Sim.Wx.Wind_Kt >= 1.0 then
            Color (0.6, 0.85, 1.0);
            Width (2.0);
            Move (Wnd_X - Sin (Wd) * 14.0, Wy + Cos (Wd) * 14.0);
            Line (Wnd_X + Sin (Wd) * 14.0, Wy - Cos (Wd) * 14.0);
            Stroke (Cr);
            Circle (Wnd_X + Sin (Wd) * 14.0, Wy - Cos (Wd) * 14.0, 3.0);
            Fill (Cr);
            Font (10.0, False, True);
            Text (Wnd_X - 18.0, Wy + 28.0, I (Sim.Wx.Wind_Kt) & "kt");
         end if;
      end;
      if Nav.NAV1.Kind /= Nav.None then
         Font (11.0, False, True);
         Color (0.3, 1.0, 0.4);
         Text (X0 + 8.0, Y0 + 34.0, "NAV1 " & To_String (Nav.NAV1.Ident) & " " & Fix (Nav.NAV1.Freq, 2));
      end if;
   end Map_In_Box;

   --  Text overlays ------------------------------------------------------------
   procedure Text_Box (X, Y : Real; Lines : String_Array; Size : Real := 14.0) is
      Max_W : Real := 0.0;
      Lh : constant Real := Size * 1.35;
   begin
      Font (Size, False, True);
      for L of Lines loop
         Max_W := Real'Max (Max_W, Text_Width (To_String (L)));
      end loop;
      Color (0.0, 0.0, 0.0, 0.55);
      Rect (X - 8.0, Y - Size - 4.0, Max_W + 16.0, Lh * Real (Lines'Length) + 8.0);
      Fill (Cr);
      Color (0.92, 0.95, 0.92);
      for K in Lines'Range loop
         Text (X, Y + Lh * Real (K - Lines'First), To_String (Lines (K)));
      end loop;
   end Text_Box;

   function U (S : String) return Unbounded_String renames To_Unbounded_String;

   function Utc_Time return String is
      use Ada.Calendar;
      Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2000, 1, 1, 12, 0, 0, 0.0, Time_Zone => 0);
      Img : constant String := Ada.Calendar.Formatting.Image (Epoch + Duration (Sim.Clock_J2000), Time_Zone => 0);
   begin
      return Img (1 .. 16) & "Z";     --  "YYYY-MM-DD HH:MM"
   end Utc_Time;

   function Taf_Lines (Taf : String) return String_Array is
      Result : String_Array (1 .. 12);
      N : Natural := 0;
      Cur : Unbounded_String;
      P : Natural := Taf'First;
   begin
      while P <= Taf'Last loop
         declare
            E : Natural := P;
         begin
            while E <= Taf'Last and then Taf (E) not in ' ' | ASCII.LF | ASCII.CR loop
               E := E + 1;
            end loop;
            declare
               W : constant String := Taf (P .. E - 1);
            begin
               if W'Length > 0 then
                  if (W in "TEMPO" | "BECMG" or else (W'Length >= 2 and then W (W'First .. W'First + 1) = "FM")
                      or else (W'Length >= 4 and then W (W'First .. W'First + 3) = "PROB"))
                    and then Length (Cur) > 0 and then N < Result'Last
                  then
                     N := N + 1;
                     Result (N) := Cur;
                     Cur := U ("    ");
                  end if;
                  Append (Cur, W & " ");
               end if;
            end;
            P := E + 1;
         end;
      end loop;
      if Length (Cur) > 0 and then N < Result'Last then
         N := N + 1;
         Result (N) := Cur;
      end if;
      return Result (1 .. N);
   end Taf_Lines;


   ------------------------------------------------------------------
   --  Glass cockpit (airliners): PFD, ND (the moving map) and engine/system display
   ------------------------------------------------------------------
   type Real_Array is array (Positive range <>) of Real;

   procedure Glass_Cockpit (W, H : Real) is
      P    : Aircraft.State renames Sim.Plane;
      M    : Aircraft.Model renames Aircraft.Current;
      Ph   : constant Real := Real'Min (H * 0.36, 330.0);
      Top  : constant Real := H - Ph;
      Sz   : constant Real := Ph - 16.0;
      Ew   : constant Real := Sz * 0.8;
      Xp   : constant Real := (W - (2.0 * Sz + Ew + 20.0)) / 2.0;
      Xn   : constant Real := Xp + Sz + 10.0;
      Xe   : constant Real := Xn + Sz + 10.0;
      Y0   : constant Real := Top + 8.0;
      Magenta : constant array (1 .. 3) of Real := (1.0, 0.35, 1.0);
      procedure Mag is
      begin
         Color (Magenta (1), Magenta (2), Magenta (3));
      end Mag;

      procedure PFD is
         Cx  : constant Real := Xp + Sz / 2.0;
         Cy  : constant Real := Y0 + Sz * 0.45;
         Ar  : constant Real := Sz * 0.29;              --  half size of the attitude window
         Ppd : constant Real := Ar / 25.0;              --  px per degree of pitch
         Tw  : constant Real := Sz * 0.13;              --  tape width
      begin
         Color (0.02, 0.02, 0.03);
         Rect (Xp, Y0, Sz, Sz);
         Fill (Cr);
         --  attitude
         Save (Cr);
         Rect (Cx - Ar, Cy - Ar, 2.0 * Ar, 2.0 * Ar);
         Clip (Cr);
         Translate (Cr, Gdouble (Cx), Gdouble (Cy));
         Rotate (Cr, Gdouble (-P.Roll * Deg));
         Color (0.16, 0.45, 0.85);
         Rect (-3.0 * Ar, -4.0 * Ar + P.Pitch * Ppd, 6.0 * Ar, 4.0 * Ar);
         Fill (Cr);
         Color (0.52, 0.33, 0.16);
         Rect (-3.0 * Ar, P.Pitch * Ppd, 6.0 * Ar, 4.0 * Ar);
         Fill (Cr);
         Color (1.0, 1.0, 1.0);
         Width (2.0);
         Move (-3.0 * Ar, P.Pitch * Ppd);
         Line (3.0 * Ar, P.Pitch * Ppd);
         Stroke (Cr);
         Font (Sz * 0.035, False, True);
         Width (1.5);
         for K in -8 .. 8 loop
            if K /= 0 then
               declare
                  Y  : constant Real := (P.Pitch - Real (K) * 5.0) * Ppd;
                  Hw : constant Real := (if K mod 2 = 0 then Ar * 0.28 else Ar * 0.14);
               begin
                  if abs Y < Ar * 1.1 then
                     Move (-Hw, Y);
                     Line (Hw, Y);
                     Stroke (Cr);
                     if K mod 2 = 0 then
                        Text (Hw + 4.0, Y + Sz * 0.012, I (Real (abs K) * 5.0));
                     end if;
                  end if;
               end;
            end if;
         end loop;
         Restore (Cr);
         --  bank scale and pointer
         Color (1.0, 1.0, 1.0);
         Width (1.5);
         for A of Real_Array'(-60.0, -45.0, -30.0, -20.0, -10.0, 0.0, 10.0, 20.0, 30.0, 45.0, 60.0) loop
            declare
               R1 : constant Real := Ar * 0.98;
               R2 : constant Real := Ar * (if abs A in 30.0 | 60.0 | 0.0 then 1.10 else 1.05);
               T  : constant Real := (A - 90.0) * Deg;
            begin
               Move (Cx + Cos (T) * R1, Cy + Sin (T) * R1);
               Line (Cx + Cos (T) * R2, Cy + Sin (T) * R2);
               Stroke (Cr);
            end;
         end loop;
         declare
            T : constant Real := (-P.Roll - 90.0) * Deg;
            R : constant Real := Ar * 0.95;
         begin
            Color (1.0, 1.0, 1.0);
            Move (Cx + Cos (T) * R, Cy + Sin (T) * R);
            Line (Cx + Cos (T - 0.06) * (R - 10.0), Cy + Sin (T - 0.06) * (R - 10.0));
            Line (Cx + Cos (T + 0.06) * (R - 10.0), Cy + Sin (T + 0.06) * (R - 10.0));
            Close_Path (Cr);
            Fill (Cr);
         end;
         --  aircraft symbol
         Color (1.0, 0.85, 0.1);
         Rect (Cx - Ar * 0.45, Cy - 2.5, Ar * 0.3, 5.0);
         Rect (Cx + Ar * 0.15, Cy - 2.5, Ar * 0.3, 5.0);
         Rect (Cx - 3.0, Cy - 3.0, 6.0, 6.0);
         Fill (Cr);
         --  ILS diamonds
         if Nav.NAV1.Kind = Nav.ILS then
            declare
               Ind : constant Nav.Indication := Nav.NAV1_Indication (P);
               procedure Diamond (X, Y : Real) is
               begin
                  Move (X, Y - 7.0); Line (X + 6.0, Y); Line (X, Y + 7.0); Line (X - 6.0, Y); Close_Path (Cr);
                  Fill (Cr);
               end Diamond;
            begin
               if Ind.Valid then
                  Mag;
                  Diamond (Cx + Clamp (Ind.Needle, -1.0, 1.0) * Ar * 0.8, Cy + Ar - 10.0);
               end if;
               if Ind.GS_Valid then
                  Mag;
                  Diamond (Cx + Ar - 10.0, Cy - Clamp (Ind.GS_Needle, -1.0, 1.0) * Ar * 0.8);
               end if;
            end;
         end if;
         --  radio altitude near the ground
         if P.AGL < 762.0 then
            Font (Sz * 0.05, True, True);
            Color (1.0, 1.0, 1.0);
            Text_C (Cx, Cy + Ar * 0.75, "RA " & I (Real'Max (P.AGL, 0.0) / 0.3048));
         end if;

         --  speed tape (left) and altitude tape (right)
         declare
            procedure Tape (X : Real; Value, Px_Per, Step : Real; Label_Every : Natural; Bug : Real;
                            Show_Bug : Boolean; Left_Side : Boolean) is
               Base : constant Real := Real'Floor (Value / Step) * Step;
            begin
               Color (0.18, 0.18, 0.22, 0.9);
               Rect (X, Cy - Ar, Tw, 2.0 * Ar);
               Fill (Cr);
               Save (Cr);
               Rect (X, Cy - Ar, Tw, 2.0 * Ar);
               Clip (Cr);
               Color (1.0, 1.0, 1.0);
               Width (1.5);
               Font (Sz * 0.038, False, True);
               for K in -12 .. 12 loop
                  declare
                     V : constant Real := Base + Real (K) * Step;
                     Y : constant Real := Cy - (V - Value) * Px_Per;
                     Lbl : constant Boolean := Integer (V / Step) mod Label_Every = 0;
                  begin
                     if V >= 0.0 then
                        if Left_Side then
                           Move (X + Tw - (if Lbl then 10.0 else 6.0), Y); Line (X + Tw, Y);
                        else
                           Move (X, Y); Line (X + (if Lbl then 10.0 else 6.0), Y);
                        end if;
                        Stroke (Cr);
                        if Lbl then
                           Text ((if Left_Side then X + 4.0 else X + 13.0), Y + Sz * 0.013, I (V));
                        end if;
                     end if;
                  end;
               end loop;
               if Show_Bug then
                  Mag;
                  declare
                     Y : constant Real := Cy - (Bug - Value) * Px_Per;
                     Bx : constant Real := (if Left_Side then X + Tw - 6.0 else X);
                  begin
                     Rect (Bx, Y - 6.0, 6.0, 12.0);
                     Fill (Cr);
                  end;
               end if;
               Restore (Cr);
               --  current value box
               Color (0.0, 0.0, 0.0);
               Rect (X - 2.0, Cy - Sz * 0.035, Tw + 4.0, Sz * 0.07);
               Fill (Cr);
               Color (1.0, 1.0, 1.0);
               Width (1.5);
               Rect (X - 2.0, Cy - Sz * 0.035, Tw + 4.0, Sz * 0.07);
               Stroke (Cr);
               Font (Sz * 0.05, True, True);
               Text (X + 3.0, Cy + Sz * 0.018, I (Value));
            end Tape;
            use type Autopilot.Vertical_Mode;
         begin
            Tape (Cx - Ar - Tw - 6.0, P.IAS_Kt, Ar / 40.0, 10.0, 2, Autopilot.Spd_Sel,
                  Autopilot.AT_Engaged, True);
            Tape (Cx + Ar + 6.0, P.Alt / 0.3048, Ar / 400.0, 100.0, 5, Autopilot.Alt_Sel,
                  Autopilot.Engaged or else Autopilot.Vertical /= Autopilot.Vert_Off, False);
         end;
         --  vertical speed: a pointer at the far right, +-2000 fpm
         declare
            X : constant Real := Cx + Ar + Tw + 14.0;
            Y : constant Real := Cy - Clamp (P.VS_Fpm / 2000.0, -1.0, 1.0) * Ar * 0.9;
         begin
            Color (0.18, 0.18, 0.22, 0.9);
            Rect (X, Cy - Ar, 12.0, 2.0 * Ar);
            Fill (Cr);
            Color (1.0, 1.0, 1.0);
            Width (2.0);
            Move (X, Cy);
            Line (X + 12.0, Y);
            Stroke (Cr);
            Font (Sz * 0.032, False, True);
            if abs P.VS_Fpm > 100.0 then
               Text (X - 4.0, (if P.VS_Fpm > 0.0 then Cy - Ar - 4.0 else Cy + Ar + Sz * 0.04),
                     I (Real (Integer (P.VS_Fpm / 50.0) * 50)));
            end if;
         end;
         --  heading scale (bottom)
         declare
            Yh : constant Real := Cy + Ar + Sz * 0.06;
            Pdh : constant Real := Ar / 30.0;
            Base : constant Real := Real'Floor (P.Heading / 5.0) * 5.0;
         begin
            Save (Cr);
            Rect (Cx - Ar, Yh - 4.0, 2.0 * Ar, Sz * 0.12);
            Clip (Cr);
            Color (1.0, 1.0, 1.0);
            Width (1.5);
            Font (Sz * 0.036, False, True);
            for K in -8 .. 8 loop
               declare
                  Hd : constant Real := Base + Real (K) * 5.0;
                  X  : constant Real := Cx + (Hd - P.Heading) * Pdh;
                  Hn : constant Integer := Integer (Hd) mod 360;
               begin
                  Move (X, Yh); Line (X, Yh + (if Hn mod 10 = 0 then 9.0 else 5.0));
                  Stroke (Cr);
                  if Hn mod 10 = 0 then
                     Text_C (X, Yh + Sz * 0.06, Pad (Hn / 10, 2));
                  end if;
               end;
            end loop;
            if Autopilot.Engaged then
               declare
                  D : Real := Autopilot.Hdg_Bug - P.Heading;
               begin
                  if D > 180.0 then D := D - 360.0; elsif D < -180.0 then D := D + 360.0; end if;
                  Mag;
                  Rect (Cx + Clamp (D, -32.0, 32.0) * Pdh - 5.0, Yh - 4.0, 10.0, 5.0);
                  Fill (Cr);
               end;
            end if;
            Restore (Cr);
            Color (1.0, 0.85, 0.1);
            Move (Cx, Yh - 4.0); Line (Cx - 5.0, Yh - 11.0); Line (Cx + 5.0, Yh - 11.0); Close_Path (Cr);
            Fill (Cr);
         end;
      end PFD;

      procedure Engine_Display is
         N  : constant Positive := M.Engines;
         Gr : constant Real := Real'Min (Ew / (2.0 * Real (N) + 1.0), Sz * 0.13);
         Ly : Real := Y0 + Gr * 2.8 + 10.0;
         procedure Row (Label, Value : String; R, G, B : Real := 1.0) is
         begin
            Color (0.7, 0.75, 0.8);
            Text (Xe + 10.0, Ly, Label);
            Color (R, G, B);
            Text (Xe + Ew * 0.48, Ly, Value);
            Ly := Ly + Sz * 0.075;
         end Row;
      begin
         Color (0.02, 0.02, 0.03);
         Rect (Xe, Y0, Ew, Sz);
         Fill (Cr);
         for E in 1 .. N loop
            declare
               X  : constant Real := Xe + Ew * (Real (E) - 0.5) / Real (N);
               Y  : constant Real := Y0 + Gr * 1.4;
               N1 : constant Real := Clamp (P.N1 * 100.0, 0.0, 110.0);
               A0 : constant Real := Pi * 0.75;
               A  : constant Real := A0 + N1 / 110.0 * Pi * 1.2;
            begin
               Color (0.4, 0.4, 0.45);
               Width (2.0);
               Arc_Path (X, Y, Gr, A0, A0 + Pi * 1.2);
               Stroke (Cr);
               Color (1.0, 1.0, 1.0);
               Width (3.0);
               Move (X, Y);
               Line (X + Cos (A) * Gr, Y + Sin (A) * Gr);
               Stroke (Cr);
               Font (Sz * 0.045, True, True);
               Text_C (X, Y + Gr * 0.95, Fix (N1, 1));
               if P.Reverser_Pos > 0.1 then
                  Color (1.0, 0.75, 0.1);
                  Text_C (X, Y - Gr * 0.35, "REV");
               end if;
            end;
         end loop;
         Font (Sz * 0.034, False, True);
         Color (0.7, 0.75, 0.8);
         Text_C (Xe + Ew / 2.0, Y0 + Gr * 2.55, "N1 %");
         Font (Sz * 0.045, True, True);
         Row ("THR", I (Sim.Ctl.Throttle * 100.0) & "%");
         Row ("FLAPS", (if Sim.Ctl.Flaps = 0 and then P.Flap_Deg < 0.5 then "UP" else I (P.Flap_Deg)),
              (if abs (P.Flap_Deg - Aircraft.Flap_Angle (Sim.Ctl.Flaps)) > 0.5 then 1.0 else 0.3),
              (if abs (P.Flap_Deg - Aircraft.Flap_Angle (Sim.Ctl.Flaps)) > 0.5 then 0.75 else 1.0),
              (if abs (P.Flap_Deg - Aircraft.Flap_Angle (Sim.Ctl.Flaps)) > 0.5 then 0.1 else 0.4));
         if P.Gear_Pos > 0.99 then
            Row ("GEAR", "DOWN", 0.3, 1.0, 0.4);
         elsif P.Gear_Pos < 0.01 then
            Row ("GEAR", "UP");
         else
            Row ("GEAR", "TRANSIT", 1.0, 0.75, 0.1);
         end if;
         if M.Has_Speedbrake then
            Row ("SPLR", (if P.Speedbrake_Pos > 0.6 then "GROUND" elsif P.Speedbrake_Pos > 0.05 then "FLIGHT"
                          elsif Sim.Ctl.Spoiler_Arm then "ARMED" else "-"),
                 (if P.Speedbrake_Pos > 0.05 then 1.0 else 0.3), (if P.Speedbrake_Pos > 0.05 then 0.75 else 1.0),
                 (if P.Speedbrake_Pos > 0.05 then 0.1 else 0.4));
         end if;
         if M.Autobrake then
            Row ("A/BRK", (case Sim.Ctl.Autobrake is when 0 => "OFF", when 1 => "LO", when 2 => "MED",
                           when others => "MAX"));
         end if;
         Row ("TRIM", Fix (Sim.Ctl.Trim * 10.0, 1));
         Row ("GW", Fix (M.Mass / 1000.0, 1) & " t");
      end Engine_Display;
   begin
      Color (0.11, 0.11, 0.12, 0.95);
      Rect (0.0, Top, W, Ph);
      Fill (Cr);
      PFD;
      Map_In_Box (Xn, Y0, Sz, (if Sim.Map_Range_NM > 0.0 then Sim.Map_Range_NM else 15.0));
      Engine_Display;
   end Glass_Cockpit;

   --  callsign, type and altitude next to nearby live traffic
   procedure Traffic_Labels is
      procedure Show (T : Traffic.Target_Info; Callsign, Type_Code : String) is
         L1 : constant String := (if Callsign /= "" then Callsign else "(no callsign)")
           & (if Type_Code /= "" then "  " & Type_Code else "");
         L2 : constant String :=
           (if T.On_Ground then "on ground" & (if T.Gs_Kt > 3.0 then "  " & I (T.Gs_Kt) & " kt" else "")
            else I (Real (Integer (T.Alt_Ft / 50.0) * 50)) & " ft  " & I (T.Gs_Kt) & " kt");
      begin
         if T.On_Screen and then T.Dist_M < 25_000.0 and then T.Dist_M > 30.0 then
            declare
               X : constant Real := T.Sx + 12.0;
               Y : constant Real := T.Sy - 14.0;
               Fade : constant Real := Real'Min (1.0, (25_000.0 - T.Dist_M) / 5_000.0);
            begin
               Color (0.0, 0.0, 0.0, 0.45 * Fade);
               Rect (X - 3.0, Y - 12.0, Real'Max (Text_Width (L1), Text_Width (L2)) + 6.0, 28.0);
               Fill (Cr);
               Color (0.75, 0.95, 1.0, Fade);
               Width (1.0);
               Move (T.Sx + 3.0, T.Sy - 3.0);
               Line (X - 3.0, Y + 14.0);
               Stroke (Cr);
               Text (X, Y, L1);
               Text (X, Y + 13.0, L2);
            end;
         end if;
      end Show;
   begin
      Font (11.0, False, True);
      Traffic.For_Each (Show'Access);
   end Traffic_Labels;

   --  autopilot flight mode annunciator: top centre; active modes green, armed white
   procedure Autopilot_Strip (W : Real) is
      use Autopilot;
      Recent : constant Boolean := Render_Ctx.Frame.Time_S - Last_Touch < 6.0;
      type Cell is record
         Text  : Unbounded_String;
         State : Integer;      --  2 active, 1 armed, 0 target only
      end record;
      Cells : array (1 .. 8) of Cell;
      N : Natural := 0;
      procedure Add (T : String; St : Integer) is
      begin
         N := N + 1;
         Cells (N) := (To_Unbounded_String (T), St);
      end Add;
      function Signed (X : Real) return String is ((if X >= 0.0 then "+" else "-") & I (abs X));
      X, Total : Real := 0.0;
   begin
      if not (Engaged or else AT_Engaged or else Recent) then
         return;
      end if;
      Add ((if AT_Engaged then "A/T " else "SPD ") & I (Spd_Sel), (if AT_Engaged then 2 else 0));
      Add ("HDG " & Pad (Integer (Hdg_Bug) mod 360, 3), (if Engaged and then Lateral = Heading then 2 else 0));
      if Lateral = Route then
         Add ("RTE", 2);
      end if;
      if Lateral = Loc or else Loc_Armed then
         Add ((if Nav."=" (Nav.NAV1.Kind, Nav.ILS) then "LOC" else "NAV"), (if Lateral = Loc then 2 else 1));
      end if;
      Add ("ALT " & I (Alt_Sel), (if Engaged and then Vertical = Alt_Hold then 2 else 0));
      Add ("V/S " & Signed (VS_Sel), (if Engaged and then Vertical = Vert_Speed then 2 else 0));
      if Vertical = Glide_Slope or else GS_Armed then
         Add ("G/S", (if Vertical = Glide_Slope then 2 else 1));
      end if;
      Add ((if Engaged then "AP" else "AP OFF"), (if Engaged then 2 else 0));
      Font (14.0, True, True);
      for K in 1 .. N loop
         Total := Total + Text_Width (To_String (Cells (K).Text)) + 18.0;
      end loop;
      X := W / 2.0 - Total / 2.0;
      Color (0.0, 0.0, 0.0, 0.6);
      Rect (X - 6.0, 8.0, Total + 12.0, 26.0);
      Fill (Cr);
      for K in 1 .. N loop
         case Cells (K).State is
            when 2 => Color (0.25, 1.0, 0.4);
            when 1 => Color (1.0, 1.0, 1.0);
            when others => Color (0.55, 0.65, 0.75);
         end case;
         Text (X + 3.0, 26.0, To_String (Cells (K).Text));
         X := X + Text_Width (To_String (Cells (K).Text)) + 18.0;
         if K < N then
            Color (0.4, 0.4, 0.45);
            Width (1.0);
            Move (X - 9.0, 11.0);
            Line (X - 9.0, 31.0);
            Stroke (Cr);
         end if;
      end loop;
   end Autopilot_Strip;

   procedure Draw (Cr : Cairo.Cairo_Context; Width, Height : Integer) is
      W : constant Real := Real (Width);
      H : constant Real := Real (Height);
      Wx : Weather.Conditions renames Sim.Wx;
   begin
      HUD.Cr := Cr;
      Record_Trail;                        --  also while the map is off

      --  top-left: location + weather (not in screenshot mode)
      if not Sim.Shot_Mode then
      declare
         Wind : constant String :=
           (if Wx.Wind_Kt < 1.0 then "calm"
            else Pad (Integer (Wx.Wind_From), 3) & "/" & Pad (Integer (Wx.Wind_Kt), 2) & "kt"
                 & (if Wx.Gust_Kt > 0.0 then " G" & I (Wx.Gust_Kt) else ""));
         Vis : constant String :=
           (if Wx.Visibility_M >= 9999.0 then ">10km" else I (Wx.Visibility_M) & "m");
         Lines : constant String_Array :=
           (U (To_String (Sim.Start_Info)),
            U (if Wx.Valid then To_String (Wx.Raw_Metar) else "METAR: waiting for weather ..."),
            U ("Wind " & Wind & "  Vis " & Vis & "  T " & I (Wx.Temp_C) & "C  QNH " & I (Wx.QNH_HPa)
               & "  " & Utc_Time & (if Sim.Real_Clock then "" else " (sim time)")
               & (if Wx.Blended >= 2 then "  [" & I (Real (Wx.Blended)) & " stations]" else "")));
      begin
         Text_Box (16.0, 26.0, Lines, 13.0);
      end;
      if Sim.Show_Taf and then Length (Wx.Raw_Taf) > 0 then
         Text_Box (16.0, 100.0, Taf_Lines (To_String (Wx.Raw_Taf)), 13.0);
      end if;

      --  top-right: status
      declare
         Lines : constant String_Array :=
           (U ("FPS " & I (Sim.FPS) & "   view " & Sim.View_Kind'Image (Sim.View)
               & (if Sim.Sim_Rate /= 1.0 then "   x" & I (Sim.Sim_Rate) else "")),
            U ("Terrain tiles " & I (Real (Terrain.Tiles_Loaded)) & " (" & I (Real (Terrain.Tiles_Pending)) & " pending)"
               & "  OSM " & I (Real (Vector_Tiles.Tiles_Loaded)) & " (" & I (Real (Vector_Tiles.Tiles_Pending)) & ")"),
            U (if Sim.Walking then Fix (Sim.Walk_Lat, 5) & "N " & Fix (Sim.Walk_Lon, 5) & "E  on foot"
               else Fix (Sim.Plane.Lat, 4) & "N " & Fix (Sim.Plane.Lon, 4) & "E  " & I (Sim.Plane.Alt / 0.3048) & "ft MSL"),
            U (if Joystick.Connected then "Joystick: " & Joystick.Name else "Joystick: none (keyboard)"),
            U (if Traffic.Status /= "" then Traffic.Status else "Traffic: off"),
            U ((if Sound.Muted then "Sound muted (M)" elsif Sound.Available then "Sound" & Sound.Volume'Image & " % (M, < >)" else "Sound off")
               & "   H = help"));
         Max_W : Real := 0.0;
      begin
         Font (13.0, False, True);
         for L of Lines loop
            Max_W := Real'Max (Max_W, Text_Width (To_String (L)));
         end loop;
         Text_Box (W - 24.0 - Max_W, 26.0, Lines, 13.0);
      end;
      end if;

      Max_G := Real'Max (Max_G, Sim.Plane.G_Load);
      if Sim.Plane.On_Ground then
         Max_G := 1.0;
      end if;
      if Sim.Walking then
         declare
            T : constant String := "On foot, " & Sim.Walk_Pace & ", heading " & Pad (Integer (Sim.Walk_Hdg) mod 360, 3)
              & "   (arrows, Shift runs, PgUp/PgDn, + -, Ctrl+W)";
         begin
            Font (14.0, False, True);
            Text_Box (W / 2.0 - Text_Width (T) / 2.0, H - 40.0, (1 => U (T)), 14.0);
         end;
      elsif Aircraft.Current.Panel = Aircraft.Hud then
         if Sim.View = Sim.Cockpit then
            Fighter_Hud (W, H);
         elsif Sim.Show_Panel then
            Fighter_Data (W, H);
         end if;
      elsif Aircraft.Current.Panel = Aircraft.Glass then
         if Sim.Show_Panel then
            Glass_Cockpit (W, H);
         end if;
      elsif Sim.Show_Panel then
         Panel (W, H);
      end if;

      if Activity.Show_Labels then
         Traffic_Labels;
      end if;
      if not Sim.Walking then
         Autopilot_Strip (W);
      end if;
      if Heli_Missions.Active and then not Sim.Walking then
         Hover_Display (H);
      end if;
      if (Formation.Active or else Atc_Flight.Active or else Landing_Challenge.Active or else Heli_Missions.Active)
        and then not Sim.Shot_Mode
      then
         declare
            N_Own : Natural := 0;
            function Own (K : Positive) return String is
              (if Landing_Challenge.Active then Landing_Challenge.Status (K)
               elsif Heli_Missions.Active then Heli_Missions.Status (K)
               elsif Formation.Active then Formation.Status (K) else Atc_Flight.Status (K));
            --  in a flight with ATC: the last exchange of the other aircraft below
            function Line (K : Positive) return String is
              (if K <= N_Own then Own (K)
               elsif K = N_Own + 1 and then Atc_Flight.Active and then Atc_Traffic.Last_Line /= ""
               then "Radio: " & Atc_Traffic.Last_Line
               else "");
            N : Natural := 0;
         begin
            while Own (N_Own + 1) /= "" loop
               N_Own := N_Own + 1;
            end loop;
            while Line (N + 1) /= "" loop
               N := N + 1;
            end loop;
            declare
               Lines : String_Array (1 .. N);
            begin
               for K in Lines'Range loop
                  Lines (K) := U (Line (K));
               end loop;
               Font (14.0, (if Landing_Challenge.Active then Landing_Challenge.Good
                             elsif Heli_Missions.Active then Heli_Missions.Good
                             elsif Formation.Active then Formation.Good else Atc_Flight.Good), True);
               Text_Box (16.0, 132.0, Lines, 14.0);
            end;
         end;
      end if;
      if (Sim.Map_Range_NM > 0.0 or else On_Ground_Map) and then not Sim.Walking
        and then not (Aircraft.Current.Panel = Aircraft.Glass and then Sim.Show_Panel)
      then
         Moving_Map (W, H);
      end if;
      --  a failure: a red warning at the top, blinking while the engine burns
      if Failures.Warning /= "" and then not Sim.Shot_Mode and then not Sim.Walking
        and then (not Failures.Fire or else Sim.Plane.Time - Real'Floor (Sim.Plane.Time) < 0.6)
      then
         declare
            T  : constant String := Failures.Warning;
            Tw : Real;
         begin
            Font (17.0, True);
            Tw := Text_Width (T);
            Color (0.55, 0.0, 0.0, 0.8);
            Rect (W / 2.0 - Tw / 2.0 - 10.0, 52.0, Tw + 20.0, 28.0);
            Color (1.0, 0.92, 0.85);
            Text (W / 2.0 - Tw / 2.0, 72.0, T);
         end;
      end if;
      if Sim.Message /= "" and then not Sim.Shot_Mode then
         Font (15.0, False, True);
         Text_Box (W / 2.0 - Text_Width (Sim.Message) / 2.0, 96.0, (1 => U (Sim.Message)), 15.0);
      end if;

      --  capture status
      if Capture.Recording then
         declare
            T : constant Integer := Integer (Real'Floor (Capture.Recording_Seconds));
         begin
            Color (0.0, 0.0, 0.0, 0.55);
            Rect (W / 2.0 - 70.0, 10.0, 140.0, 30.0);
            Fill (Cr);
            if T mod 2 = 0 then
               Color (1.0, 0.1, 0.1);
               Circle (W / 2.0 - 50.0, 25.0, 7.0);
               Fill (Cr);
            end if;
            Font (16.0, True, True);
            Color (1.0, 1.0, 1.0);
            Text (W / 2.0 - 35.0, 31.0, "REC " & Pad (T / 60, 2) & ":" & Pad (T mod 60, 2));
         end;
      end if;
      if Capture.Message /= "" and then not Sim.Shot_Mode then
         Font (14.0, False, True);
         Text_Box (W / 2.0 - Text_Width (Capture.Message) / 2.0, 66.0, (1 => U (Capture.Message)), 14.0);
      end if;

      --  centre messages
      Font (34.0, True);
      if Sim.Loading then
         Color (1.0, 1.0, 1.0);
         Text_C (W / 2.0, H * 0.35, "Loading scenery ...");
         Font (16.0);
         Text_C (W / 2.0, H * 0.35 + 30.0,
                 "Downloading elevation and Sentinel-2 imagery (cached for next time)");
      elsif Sim.Plane.Crashed then
         Color (1.0, 0.2, 0.15);
         Text_C (W / 2.0, H * 0.35, "CRASHED  -  press R to restart");
      elsif Sim.Paused and then Sim.Dialogs_Open = 0 and then not Sim.Shot_Mode then
         Color (1.0, 1.0, 1.0);
         Text_C (W / 2.0, H * 0.35, "PAUSED");
      end if;

      if Sim.Show_Help then
         Text_Box (W / 2.0 - 330.0, H * 0.08,
           (U ("Arrows / keypad      elevator & ailerons (down = pull)"),
            U ("Z / X                rudder left / right (nosewheel steering)"),
            U ("PgUp PgDn  + -       throttle"),
            U ("Home / End           elevator trim nose up / down"),
            U ("F / Shift+F          flaps down / up"),
            U ("G                    landing gear up / down"),
            U ("Del / Backspace / /  spoilers (off-armed-flight) / reversers / autobrake"),
            U ("A  Y  D              autopilot / autothrottle / approach (ILS, VOR); mission: route"),
            U ("F4                   repeat the flight controller's last call"),
            U ("F5 F6  F7 F8         autopilot heading / altitude"),
            U ("9 0  F2 F3           vertical speed / speed"),
            U ("B                    wheel brakes (hold)"),
            U ("P                    parking brake"),
            U ("C                    view: cockpit / chase / orbit"),
            U ("J L I K U O          orbit camera: around, up/down, zoom"),
            U ("V                    instrument panel on/off"),
            U ("W                    show TAF"),
            U ("Q / E                look left / right (cockpit)"),
            U ("Del                  speed brake (F-16)"),
            U ("T                    tune the ILS of the runway ahead"),
            U (", .                  NAV1 course (OBS) - / +"),
            U ("N                    moving map: 5 / 15 / 40 nm / off"),
            U ("S / F12              screenshot  (captures/)"),
            U ("F9                   start / stop video recording (MP4 with sound)"),
            U ("F11                  engine fire extinguisher"),
            U ("Ctrl+L               landing light on / off"),
            U ("M                    mute sound"),
            U ("< / >                volume down / up"),
            U ("[ ]                  time of day -1h / +1h"),
            U ("1 2 4                simulation rate"),
            U ("Space                pause"),
            U ("Alt+letter           menus (date & time, weather, location, joystick ...)"),
            U ("R  R                 reset to the start (press twice)"),
            U ("H / Esc              close help        Ctrl+Q  quit")), 15.0);
      end if;
   end Draw;
end HUD;
