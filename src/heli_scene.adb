-- ***************************************************************************
--                     Ada Flight Simulator - Helicopter mission scenery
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
with Aircraft;
with Geo;
with GL;
with Heli_Missions;  use Heli_Missions;
with Math3D;         use Math3D;
with Meshes;         use Meshes;
with Render_Ctx;
with Scenery;
with Sim;
with Terrain;

package body Heli_Scene is

   --  local frames: x east, y north, z up
   Raft, Person, Ambulance, Wreck, Pad, Legs, Puff, Tree, Rope : Mesh;
   Strobe, Flame, Blue : Mesh;

   Orange : constant Vec3 := (0.95, 0.35, 0.05);
   White  : constant Vec3 := (0.9, 0.9, 0.9);
   Dark   : constant Vec3 := (0.08, 0.08, 0.09);
   Tint   : constant Vec3 := (1.0, 0.0, 1.0);       --  takes the colour given when drawn

   procedure Ring_Of_Boxes (B : in out Builder; Radius, Z, Half_Z, Half_W : Real; Color : Vec3; N : Positive) is
   begin
      for K in 0 .. N - 1 loop
         declare
            A : constant Real := 2.0 * Pi * Real (K) / Real (N);
            M : constant Mat3 := ((Cos (A), -Sin (A), 0.0), (Sin (A), Cos (A), 0.0), (0.0, 0.0, 1.0));
         begin
            Box (B, (Radius * Cos (A), Radius * Sin (A), Z), (Half_W, Radius * Tan (Pi / Real (N)), Half_Z), Color, M);
         end;
      end loop;
   end Ring_Of_Boxes;

   procedure Init_GL is
      B : Builder;
      procedure Done (M : in out Mesh) is
      begin
         Upload (B, M);
         Clear (B);
      end Done;
   begin
      --  a life raft, 4 m across, with half a canopy
      Ring_Of_Boxes (B, 1.8, 0.35, 0.35, 0.3, Orange, 10);
      Box (B, (0.0, 0.0, 0.15), (1.6, 1.6, 0.08), Dark);
      Box (B, (0.0, 1.1, 1.1), (1.5, 0.6, 0.45), (0.95, 0.75, 0.1));
      Done (Raft);

      Box (B, (0.0, 0.0, 1.15), (0.25, 0.16, 0.35), (0.95, 0.5, 0.05));
      Box (B, (0.0, 0.0, 0.42), (0.2, 0.14, 0.42), (0.1, 0.12, 0.3));
      Box (B, (0.0, 0.0, 1.65), (0.13, 0.13, 0.15), (0.85, 0.65, 0.5));
      Done (Person);

      --  yellow and white ambulance, along x
      Box (B, (-0.5, 0.0, 1.5), (2.1, 1.05, 1.1), (0.95, 0.85, 0.1));
      Box (B, (2.2, 0.0, 1.0), (0.75, 1.0, 0.6), (0.95, 0.85, 0.1));
      Box (B, (2.0, 0.0, 1.75), (0.45, 0.92, 0.3), (0.15, 0.2, 0.25));
      Box (B, (-0.5, 0.0, 1.45), (2.12, 1.07, 0.2), (0.8, 0.08, 0.08));
      for X in 0 .. 1 loop
         for Y in 0 .. 1 loop
            Box (B, (-1.7 + 3.7 * Real (X), -1.0 + 2.0 * Real (Y), 0.35), (0.35, 0.12, 0.35), Dark);
         end loop;
      end loop;
      Done (Ambulance);

      Box (B, (0.0, 0.0, 0.75), (2.1, 0.85, 0.35), (0.25, 0.3, 0.55));
      Box (B, (-0.3, 0.0, 1.25), (1.1, 0.75, 0.25), (0.2, 0.25, 0.3));
      Done (Wreck);

      --  a deck of radius 1: green octagon with a white ring and an H; the top at z = 0
      declare
         N : constant := 24;
         function P (K : Integer; R, Z : Real) return Vec3 is
           (R * Cos (2.0 * Pi * Real (K) / Real (N)), R * Sin (2.0 * Pi * Real (K) / Real (N)), Z);
         Green : constant Vec3 := (0.12, 0.35, 0.18);
      begin
         for K in 0 .. N - 1 loop
            Triangle (B, (0.0, 0.0, 0.0), P (K, 1.0, 0.0), P (K + 1, 1.0, 0.0), Green);
            Triangle (B, (0.0, 0.0, -0.08), P (K + 1, 1.0, -0.08), P (K, 1.0, -0.08), (0.3, 0.3, 0.32));
            Quad (B, P (K, 1.0, -0.08), P (K + 1, 1.0, -0.08), P (K + 1, 1.0, 0.0), P (K, 1.0, 0.0), (0.4, 0.4, 0.42));
            Quad (B, P (K, 0.82, 0.004), P (K, 0.92, 0.004), P (K + 1, 0.92, 0.004), P (K + 1, 0.82, 0.004), White);
         end loop;
         Box (B, (-0.24, 0.0, 0.004), (0.06, 0.4, 0.003), White);
         Box (B, (0.24, 0.0, 0.004), (0.06, 0.4, 0.003), White);
         Box (B, (0.0, 0.0, 0.004), (0.2, 0.06, 0.003), White);
      end;
      Done (Pad);

      --  what carries a platform's deck: from z = 0 (the deck) down to -1; a
      --  box of rooms under it and four legs in the sea
      Box (B, (0.0, 0.0, -0.22), (0.95, 0.75, 0.16), (0.85, 0.75, 0.2));
      for X in 0 .. 1 loop
         for Y in 0 .. 1 loop
            Box (B, (-0.75 + 1.5 * Real (X), -0.6 + 1.2 * Real (Y), -0.65), (0.07, 0.07, 0.45), (0.9, 0.8, 0.15));
         end loop;
      end loop;
      Done (Legs);

      --  a puff of smoke: a rough ball of radius 1
      declare
         N : constant := 7;
         function P (I, K : Integer) return Vec3 is
            La : constant Real := -0.5 * Pi + Pi * Real (I) / 5.0;
            Lo : constant Real := 2.0 * Pi * Real (K) / Real (N);
         begin
            return (Cos (La) * Cos (Lo), Cos (La) * Sin (Lo), Sin (La));
         end P;
      begin
         for I in 0 .. 4 loop
            for K in 0 .. N - 1 loop
               Quad (B, P (I, K), P (I, K + 1), P (I + 1, K + 1), P (I + 1, K), Tint);
            end loop;
         end loop;
      end;
      Done (Puff);

      Box (B, (0.0, 0.0, 3.5), (0.22, 0.22, 3.5), (0.05, 0.04, 0.04));       --  a burnt trunk
      Box (B, (0.5, 0.0, 5.0), (0.5, 0.07, 0.07), (0.05, 0.04, 0.04));
      Done (Tree);

      Box (B, (0.0, 0.0, -0.5), (0.03, 0.03, 0.5), Dark);                    --  1 m, hanging down
      Done (Rope);

      Vertex (B, (0.0, 0.0, 0.0), (0.8, 3.0, 2.0), White);
      Done (Strobe);
      Vertex (B, (0.0, 0.0, 0.0), (3.0, 2.0, 0.0), (1.0, 0.4, 0.08));
      Done (Flame);
      Vertex (B, (0.8, -0.6, 2.8), (0.6, 2.0, 3.0), (0.1, 0.25, 1.0));
      Vertex (B, (0.8, 0.6, 2.8), (0.6, 2.0, 2.0), (0.1, 0.25, 1.0));
      Done (Blue);
   end Init_GL;

   --  local (east, north, up) -> ECEF at a place, turned by Hdg (deg) and stretched
   function Frame (Lat, Lon, Hdg : Real; Sx, Sy, Sz : Real := 1.0) return Mat3 is
      A : constant Real := (90.0 - Hdg) * Deg;
      M : constant Mat3 := ((Cos (A) * Sx, -Sin (A) * Sy, 0.0), (Sin (A) * Sx, Cos (A) * Sy, 0.0), (0.0, 0.0, Sz));
   begin
      return Transpose (Geo.ECEF_To_ENU (Lat, Lon)) * M;
   end Frame;

   function Ground_At (Lat, Lon : Real) return Real is
      H : Real;
      Known : Boolean;
   begin
      Terrain.Height_At (Lat, Lon, H, Known);
      return (if Known then H else 0.0);
   end Ground_At;

   function Place (Lat, Lon, H : Real) return Vec3 is (Geo.To_ECEF ((Lat, Lon, H)));

   --  X metres east and Y north of a place
   procedure Off (S : Step; X, Y : Real; Lat, Lon : out Real) is
   begin
      Lat := S.Lat;
      Lon := S.Lon;
      Geo.Offset (Lat, Lon, X, Y);
   end Off;

   function Close_By (S : Step; Reach : Real) return Boolean is
   begin
      return Length (Render_Ctx.Frame.Cam_ECEF - Place (S.Lat, S.Lon, 0.0)) < Reach;
   end Close_By;

   procedure Lit (M : Mesh; Lat, Lon, H, Hdg : Real; Sx, Sy, Sz : Real := 1.0) is
   begin
      Scenery.Set_Lit_Model (Render_Ctx.Model (Place (Lat, Lon, H), Frame (Lat, Lon, Hdg, Sx, Sy, Sz)));
      Draw (M);
   end Lit;

   procedure Draw is
      T   : constant Real := Render_Ctx.Frame.Time_S;
      Lat, Lon, G : Real;
   begin
      if not Active then
         return;
      end if;
      Scenery.Begin_Lit (Render_Ctx.Model (Render_Ctx.Frame.Cam_ECEF));
      for N in All_Missions (Current).Steps'Range loop
         declare
            S : constant Step := All_Missions (Current).Steps (N);
            Here : constant Boolean := Step_Now = N;
         begin
            if Close_By (S, (if S.Kind = Drop then 40_000.0 else 8_000.0)) then
               G := Ground_At (S.Lat, S.Lon);
               case S.Kind is
                  when Land =>
                     if S.Deck > 0.0 then
                        G := Terrain.Sample_Elevation (S.Lat, S.Lon) + S.Deck;
                        Lit (Pad, S.Lat, S.Lon, G, 0.0, S.Radius, S.Radius, 6.0);
                        if S.Deck < 50.0 then            --  a platform; a roof has its house below
                           Lit (Legs, S.Lat, S.Lon, G - 0.4, 0.0, S.Radius, S.Radius, S.Deck + 6.0);
                        else
                           Off (S, 0.0, 0.0, Lat, Lon);
                           Lit (Legs, S.Lat, S.Lon, G - 0.4, 0.0, 0.8 * S.Radius, 0.8 * S.Radius, 8.0);
                        end if;
                     elsif N = 1 then                     --  the accident
                        Off (S, 14.0, 24.0, Lat, Lon);
                        Lit (Ambulance, Lat, Lon, Ground_At (Lat, Lon), 60.0);
                        Off (S, 24.0, 30.0, Lat, Lon);
                        Lit (Wreck, Lat, Lon, Ground_At (Lat, Lon), 145.0);
                        for K in 0 .. (if Here then 2 else 1) loop
                           Off (S, 16.0 + 1.3 * Real (K), 20.0 - 0.8 * Real (K), Lat, Lon);
                           Lit (Person, Lat, Lon, Ground_At (Lat, Lon), 40.0 * Real (K));
                        end loop;
                     else
                        Lit (Pad, S.Lat, S.Lon, G + 0.35, 0.0, S.Radius, S.Radius, 2.0);
                     end if;
                  when Winch =>
                     declare
                        Bob  : constant Real := 0.35 * Sin (0.9 * T);
                        Left : constant Integer := (if Here then S.Count - People_Up elsif Step_Now > N or else Step_Now = 0
                                                    then 0 else S.Count);
                     begin
                        Lit (Raft, S.Lat, S.Lon, G + Bob, 20.0);
                        for K in 1 .. Left loop
                           if not (Here and then K = Left and then Progress > 0.25) then
                              Off (S, -0.9 + 0.6 * Real (K), -0.5, Lat, Lon);
                              Lit (Person, Lat, Lon, G + Bob + 0.2, 70.0 * Real (K), 1.0, 1.0, 0.8);
                           end if;
                        end loop;
                        if Here and then Progress > 0.0 then
                           --  down with the hook in the first quarter, then up with somebody on it
                           declare
                              P    : Aircraft.State renames Sim.Plane;
                              Down : constant Real := Real'Max (P.Alt - G - 1.6, 1.0);
                              Long : constant Real := Down * (if Progress < 0.25 then 4.0 * Progress
                                                              else 1.0 - (Progress - 0.25) / 0.75);
                              La, Lo : Real;
                           begin
                              La := P.Lat;
                              Lo := P.Lon;
                              Geo.Offset (La, Lo, 1.3 * Cos (P.Heading * Deg), -1.3 * Sin (P.Heading * Deg));   --  right door
                              Lit (Rope, La, Lo, P.Alt, 0.0, 1.0, 1.0, Real'Max (Long, 0.3));
                              if Progress > 0.25 then
                                 Lit (Person, La, Lo, P.Alt - Long - 1.8, 90.0);
                              end if;
                           end;
                        end if;
                     end;
                  when Dip =>
                     null;
                  when Drop =>
                     for K in 0 .. 13 loop                --  the burnt trees
                        Off (S, 22.0 * Sin (Real (K) * 2.4) * Sqrt (Real (K + 1) / 6.0),
                             22.0 * Cos (Real (K) * 2.4) * Sqrt (Real (K + 1) / 6.0), Lat, Lon);
                        Lit (Tree, Lat, Lon, Ground_At (Lat, Lon), 50.0 * Real (K), 1.0, 1.0, 0.8 + 0.05 * Real (K));
                     end loop;
                     --  smoke rising and drifting with the wind; white steam when nearly out
                     declare
                        Wind : constant Real := Sim.Wx.Wind_Kt * 0.5;
                        To   : constant Real := (Sim.Wx.Wind_From + 180.0) * Deg;
                        N_Puffs : constant Natural := (if Fire > 0.0 then 6 + Natural (30.0 * Fire) else 4);
                     begin
                        for K in 0 .. N_Puffs - 1 loop
                           declare
                              Life : constant Real := 60.0;
                              Raw  : constant Real := T / Life + Real (K) / Real (N_Puffs);
                              Age  : constant Real := (Raw - Real'Floor (Raw)) * Life;
                              Size : constant Real := (2.0 + 0.30 * Age) * (0.5 + 0.5 * Fire)
                                * Clamp ((Life - Age) / 10.0, 0.0, 1.0);
                              Grey : constant Real := (if Fire > 0.0 then 0.13 + 0.006 * Age else 0.75);
                           begin
                              Off (S, Wind * Age * Sin (To) + 6.0 * Sin (Real (K) * 5.1),
                                   Wind * Age * Cos (To) + 6.0 * Cos (Real (K) * 3.7), Lat, Lon);
                              Scenery.Set_Tint ((Grey, Grey, Grey));
                              Lit (Puff, Lat, Lon, G + 6.0 + 2.6 * Age, 37.0 * Real (K), Size, Size, 0.8 * Size);
                           end;
                        end loop;
                     end;
               end case;
            end if;
         end;
      end loop;
      --  the bucket under the helicopter, and the water falling
      if All_Missions (Current).Steps (1).Kind = Dip then
         declare
            P : Aircraft.State renames Sim.Plane;
            Age, La, Lo : Real;
         begin
            if not P.On_Ground then
               Lit (Rope, P.Lat, P.Lon, P.Alt - 0.8, 0.0, 1.0, 1.0, 4.0);
               Scenery.Set_Tint ((if Carrying then (0.9, 0.25, 0.05) else (0.6, 0.3, 0.15)));
               Lit (Puff, P.Lat, P.Lon, P.Alt - 5.4, 0.0, 0.7, 0.7, 0.7);
            end if;
            Last_Drop (Age, La, Lo);
            if Age < 3.0 then
               G := Ground_At (La, Lo);
               Scenery.Set_Tint ((0.75, 0.85, 0.95));
               for K in 0 .. 9 loop
                  declare
                     X : Real := La;
                     Y : Real := Lo;
                     R : constant Real := 1.0 + 3.0 * Age;
                  begin
                     Geo.Offset (X, Y, R * Sin (Real (K) * 2.4), R * Cos (Real (K) * 2.4));
                     Lit (Puff, X, Y, G + 20.0 * Real'Max (0.0, 1.0 - 0.5 * Age) * (0.4 + 0.06 * Real (K)), 0.0,
                          0.5 + 0.8 * Age, 0.5 + 0.8 * Age, 1.5);
                  end;
               end loop;
            end if;
         end;
      end if;
   end Draw;

   procedure Draw_Lights is
      T : constant Real := Render_Ctx.Frame.Time_S;
      Lat, Lon : Real;
      procedure Light (M : Mesh; Lat, Lon, H : Real; Hdg : Real := 0.0; Shift : Real := 0.0) is
      begin
         Scenery.Set_Light_Model (Render_Ctx.Model (Place (Lat, Lon, H), Frame (Lat, Lon, Hdg)), Shift);
         Draw (M, GL.GL_POINTS);
      end Light;
   begin
      if not Active or else Step_Now = 0 then
         return;
      end if;
      Scenery.Begin_Lights (Render_Ctx.Model (Render_Ctx.Frame.Cam_ECEF));
      declare
         S : constant Step := All_Missions (Current).Steps (Step_Now);
      begin
         case S.Kind is
            when Land =>
               if S.Deck > 0.0 then
                  for K in 0 .. 3 loop
                     Off (S, S.Radius * Sin (Real (K) * 0.5 * Pi + 0.7), S.Radius * Cos (Real (K) * 0.5 * Pi + 0.7), Lat, Lon);
                     Light (Strobe, Lat, Lon, Terrain.Sample_Elevation (S.Lat, S.Lon) + S.Deck + 0.4, 0.0, 0.2 * Real (K));
                  end loop;
               elsif Step_Now = 1 then
                  Off (S, 14.0, 24.0, Lat, Lon);
                  Light (Blue, Lat, Lon, Ground_At (Lat, Lon), 60.0);
               else
                  Light (Strobe, S.Lat, S.Lon, Ground_At (S.Lat, S.Lon) + 1.0);
               end if;
            when Winch =>
               Light (Strobe, S.Lat, S.Lon, Ground_At (S.Lat, S.Lon) + 2.0);
            when Dip | Drop =>
               null;
         end case;
      end;
      if Fire > 0.0 then
         for N in All_Missions (Current).Steps'Range loop
            declare
               S : constant Step := All_Missions (Current).Steps (N);
            begin
               if S.Kind = Drop then
                  for K in 0 .. Natural (24.0 * Fire) loop
                     Off (S, 16.0 * Sin (Real (K) * 2.4) * Sqrt (Real (K + 1) / 12.0),
                          16.0 * Cos (Real (K) * 2.4) * Sqrt (Real (K + 1) / 12.0), Lat, Lon);
                     Light (Flame, Lat, Lon, Ground_At (Lat, Lon) + 1.0 + 2.0 * abs Sin (T * (5.0 + 0.37 * Real (K)) + Real (K)));
                  end loop;
               end if;
            end;
         end loop;
      end if;
      Scenery.End_Lights;
   end Draw_Lights;
end Heli_Scene;
