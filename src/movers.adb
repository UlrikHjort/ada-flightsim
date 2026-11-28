-- ***************************************************************************
--                      Ada Flight Simulator - Movers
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

with Ada.Containers.Indefinite_Vectors;
with Ada.Numerics.Float_Random;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Vehicle_Models;         use Vehicle_Models;
with Scenery;
with Render_Ctx;

package body Movers is

   use type Activity.Category;
   use type Activity.Level;
   use type Ada.Containers.Count_Type;

   Gen : Ada.Numerics.Float_Random.Generator;
   function Rnd return Real is (Real (Ada.Numerics.Float_Random.Random (Gen)));

   type Vehicle is record
      K      : Kind := Car;           --  for trains: the front coach
      S      : Real := 0.0;           --  distance along the lane of the front (m)
      Speed  : Real := 0.0;           --  m/s
      Cruise : Real := 0.0;           --  preferred speed
      Len    : Real := 4.5;           --  total length (trains: three coaches)
      Tint   : Vec3 := (0.5, 0.5, 0.5);
      Phase  : Real := 0.0;
   end record;
   package Vehicle_Vectors is new Ada.Containers.Vectors (Positive, Vehicle);

   type Lane is record
      Owner    : Unbounded_String;
      Cat      : Activity.Category := Activity.Road_Traffic;
      K        : Mix := Road_Right;
      Origin   : Vec3 := Zero3;
      To_ECEF  : Mat3 := Identity3;
      Pts      : Point_Vectors.Vector;
      Cum      : Point_Vectors.Vector;     --  X: cumulative length at each point
      Length   : Real := 0.0;
      Speed    : Real := 25.0;             --  m/s
      Spacing  : Real := 200.0;
      Side     : Real := 0.0;
      Tint     : Vec3 := (0.1, 0.15, 0.35);
      Next_Gap : Real := 0.0;              --  distance to keep before the next vehicle enters
      Filled   : Boolean := False;         --  populated for the current level
      Level    : Activity.Level := Activity.Off;
      Vs       : Vehicle_Vectors.Vector;   --  front-most first
   end record;
   package Lane_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, Lane);
   Lanes : Lane_Vectors.Vector;

   Car_Colors : constant array (0 .. 9) of Vec3 :=
     ((0.92, 0.92, 0.92), (0.08, 0.08, 0.09), (0.45, 0.47, 0.50), (0.70, 0.72, 0.74), (0.12, 0.22, 0.45),
      (0.55, 0.08, 0.07), (0.15, 0.28, 0.20), (0.92, 0.92, 0.92), (0.30, 0.31, 0.33), (0.75, 0.55, 0.25));

   procedure Add_Lane (Owner : String; Cat : Activity.Category; Kind : Mix;
                       Origin : Vec3; To_ECEF : Mat3; Points : Point_Vectors.Vector;
                       Speed_Kmh, Spacing_M : Real; Side_M : Real := 0.0;
                       Tint : Vec3 := (0.1, 0.15, 0.35)) is
      L : Lane;
      Acc : Real := 0.0;
   begin
      if Points.Length < 2 then
         return;
      end if;
      L.Owner := To_Unbounded_String (Owner);
      L.Cat := Cat;
      L.K := Kind;
      L.Origin := Origin;
      L.To_ECEF := To_ECEF;
      L.Pts := Points;
      for I in 1 .. Natural (Points.Length) loop
         if I > 1 then
            Acc := Acc + Length (Points (I) - Points (I - 1));
         end if;
         L.Cum.Append ((Acc, 0.0, 0.0));
      end loop;
      L.Length := Acc;
      L.Speed := Speed_Kmh / 3.6;
      L.Spacing := Spacing_M;
      L.Side := Side_M;
      L.Tint := Tint;
      Lanes.Append (L);
   end Add_Lane;

   procedure Remove_Owner (Owner : String) is
      I : Natural := 1;
   begin
      while I <= Natural (Lanes.Length) loop
         if To_String (Lanes (I).Owner) = Owner then
            Lanes.Delete (I);
         else
            I := I + 1;
         end if;
      end loop;
   end Remove_Owner;

   --  a new vehicle for this lane, standing at distance S
   function Make (L : Lane; S : Real) return Vehicle is
      V : Vehicle;
      R : constant Real := Rnd;
   begin
      V.S := S;
      V.Phase := Rnd * 10.0;
      case L.K is
         when Road_Right | Road_Left =>
            if L.K = Road_Right and then R < 0.14 then
               V.K := Lorry;
               V.Cruise := L.Speed * (0.78 + 0.06 * Rnd);
               V.Tint := Car_Colors (Integer (Real'Floor (Rnd * 9.99)));
            elsif L.K = Road_Right and then R < 0.19 then
               V.K := Bus;
               V.Cruise := L.Speed * 0.85;
               V.Tint := (if Rnd < 0.5 then (0.80, 0.12, 0.10) else (0.90, 0.75, 0.15));
            elsif R < 0.33 then
               V.K := Van;
               V.Cruise := L.Speed * (0.88 + 0.12 * Rnd);
               V.Tint := (if Rnd < 0.6 then (0.92, 0.92, 0.92) else Car_Colors (Integer (Real'Floor (Rnd * 9.99))));
            else
               V.K := Car;
               V.Cruise := L.Speed * (0.92 + (if L.K = Road_Left then 0.25 else 0.15) * Rnd);
               V.Tint := Car_Colors (Integer (Real'Floor (Rnd * 9.99)));
            end if;
            V.Len := Vehicle_Models.Length (V.K);
         when Train =>
            V.K := Train_Front;
            V.Cruise := L.Speed;
            V.Len := 2.0 * Vehicle_Models.Length (Train_Front) + Vehicle_Models.Length (Train_Middle);
         when Ferry_Route =>
            V.K := Ferry;
            V.Cruise := L.Speed * (0.9 + 0.2 * Rnd);
            V.Len := Vehicle_Models.Length (Ferry);
            V.Tint := L.Tint;
         when Shipping =>
            V.K := Cargo_Ship;
            V.Cruise := L.Speed * (0.8 + 0.4 * Rnd);
            V.Len := Vehicle_Models.Length (Cargo_Ship);
            V.Tint := (case Integer (Real'Floor (Rnd * 3.99)) is
                          when 0 => (0.45, 0.08, 0.06), when 1 => (0.08, 0.10, 0.14),
                          when 2 => (0.10, 0.22, 0.42), when others => (0.15, 0.32, 0.18));
      end case;
      V.Speed := V.Cruise;
      return V;
   end Make;

   function Gap_For (L : Lane) return Real is
      D : constant Real := Activity.Density (L.Cat);
   begin
      return L.Spacing / D * (0.45 + 1.1 * Rnd);
   end Gap_For;

   --  spread vehicles along the whole lane (on start-up or a new level)
   procedure Fill (L : in out Lane) is
      S : Real := L.Length - Rnd * L.Spacing / Activity.Density (L.Cat);
   begin
      L.Vs.Clear;
      while S > 0.0 loop
         declare
            V : constant Vehicle := Make (L, S);
         begin
            L.Vs.Append (V);
            S := S - V.Len - Gap_For (L);
         end;
      end loop;
      L.Next_Gap := Gap_For (L);
      L.Filled := True;
      L.Level := Activity.Levels (L.Cat);
   end Fill;

   procedure Update (Cam : Vec3; Dt : Real) is
      pragma Unreferenced (Cam);
   begin
      for L of Lanes loop
         if Activity.Levels (L.Cat) = Activity.Off then
            L.Vs.Clear;
            L.Filled := False;
         elsif not L.Filled or else L.Level /= Activity.Levels (L.Cat) then
            Fill (L);
         else
            --  move, keeping a safe distance to the vehicle ahead
            for I in 1 .. Natural (L.Vs.Length) loop
               declare
                  V : Vehicle renames L.Vs.Reference (I);
                  Want : Real := V.Cruise;
               begin
                  if I > 1 then
                     declare
                        A    : constant Vehicle := L.Vs (I - 1);
                        Gap  : constant Real := A.S - A.Len - V.S;
                        Safe : constant Real := Real'Max (8.0, V.Speed * 1.6) + (if L.K = Ferry_Route
                                                                                  or L.K = Shipping then 150.0 else 0.0);
                     begin
                        if Gap < Safe then
                           Want := Real'Min (Want, A.Speed * Real'Max (0.0, Gap) / Safe);
                        end if;
                     end;
                  end if;
                  if Want > V.Speed then
                     V.Speed := Real'Min (Want, V.Speed + 1.5 * Dt);
                  else
                     V.Speed := Real'Max (Want, V.Speed - 5.0 * Dt);
                  end if;
                  V.S := V.S + V.Speed * Dt;
               end;
            end loop;
            --  leave at the end
            while not L.Vs.Is_Empty and then L.Vs.First_Element.S - L.Vs.First_Element.Len > L.Length loop
               L.Vs.Delete_First;
            end loop;
            --  enter at the start
            if L.Vs.Is_Empty or else L.Vs.Last_Element.S - L.Vs.Last_Element.Len > L.Next_Gap then
               L.Vs.Append (Make (L, 0.0));
               L.Next_Gap := Gap_For (L);
            end if;
         end if;
      end loop;
   end Update;

   --  position (local) and direction at distance S along the lane
   procedure At_Distance (L : Lane; S : Real; P, Dir : out Vec3) is
      Lo : Positive := 1;
      Hi : Positive := Natural (L.Cum.Length);
      C  : constant Real := Real'Max (0.0, Real'Min (S, L.Length));
   begin
      while Hi - Lo > 1 loop
         declare
            M : constant Positive := (Lo + Hi) / 2;
         begin
            if L.Cum (M).X <= C then
               Lo := M;
            else
               Hi := M;
            end if;
         end;
      end loop;
      declare
         A   : constant Vec3 := L.Pts (Lo);
         B   : constant Vec3 := L.Pts (Hi);
         Seg : constant Real := Real'Max (L.Cum (Hi).X - L.Cum (Lo).X, 0.001);
         T   : constant Real := (C - L.Cum (Lo).X) / Seg;
      begin
         Dir := Normalize (B - A);
         P := A + (B - A) * T;
         if L.Side /= 0.0 then
            P := P + Normalize (Cross (Dir, (0.0, 0.0, 1.0))) * L.Side;
         end if;
      end;
   end At_Distance;

   --  ECEF pose of a vehicle whose centre is at distance S (body x along the lane)
   procedure Pose (L : Lane; S : Real; Pos : out Vec3; Rot : out Mat3) is
      P, Dir : Vec3;
   begin
      At_Distance (L, S, P, Dir);
      declare
         Rt : constant Vec3 := Normalize (Cross (Dir, (0.0, 0.0, 1.0)));
         Dn : constant Vec3 := Cross (Dir, Rt);
         M  : constant Mat3 := ((Dir.X, Rt.X, Dn.X), (Dir.Y, Rt.Y, Dn.Y), (Dir.Z, Rt.Z, Dn.Z));
      begin
         Pos := L.Origin + L.To_ECEF * P;
         Rot := L.To_ECEF * M;
      end;
   end Pose;

   function Range_Of (L : Lane; Lights : Boolean) return Real is
     (case L.K is
         when Road_Right | Road_Left => (if Lights then 12_000.0 else 5_000.0),
         when Train => (if Lights then 15_000.0 else 12_000.0),
         when Ferry_Route | Shipping => (if Lights then 40_000.0 else 30_000.0));

   --  calls Visit for every coach/vehicle body within range
   procedure Each_Body (Lights : Boolean;
                        Visit : not null access procedure (K : Kind; Pos : Vec3; Rot : Mat3; V : Vehicle)) is
      Cam : constant Vec3 := Render_Ctx.Frame.Cam_ECEF;
   begin
      for L of Lanes loop
         if not L.Vs.Is_Empty
           and then Length (L.Origin + L.To_ECEF * L.Pts (1) - Cam) < L.Length + Range_Of (L, Lights)
         then
            for V of L.Vs loop
               declare
                  Pos : Vec3;
                  Rot : Mat3;
               begin
                  if V.K = Train_Front then
                     declare
                        Lf : constant Real := Vehicle_Models.Length (Train_Front);
                        Lm : constant Real := Vehicle_Models.Length (Train_Middle);
                     begin
                        Pose (L, V.S - Lf / 2.0, Pos, Rot);
                        if Length (Pos - Cam) < Range_Of (L, Lights) then
                           Visit (Train_Front, Pos, Rot, V);
                           Pose (L, V.S - Lf - Lm / 2.0, Pos, Rot);
                           Visit (Train_Middle, Pos, Rot, V);
                           Pose (L, V.S - Lf - Lm - Lf / 2.0, Pos, Rot);
                           Visit (Train_Rear, Pos, Rot, V);
                        end if;
                     end;
                  else
                     Pose (L, V.S - V.Len / 2.0, Pos, Rot);
                     if Length (Pos - Cam) < Range_Of (L, Lights) then
                        Visit (V.K, Pos, Rot, V);
                     end if;
                  end if;
               end;
            end loop;
         end if;
      end loop;
   end Each_Body;

   procedure Draw is
      procedure One (K : Kind; Pos : Vec3; Rot : Mat3; V : Vehicle) is
      begin
         Vehicle_Models.Draw (K, Pos, Rot, V.Tint);
      end One;
   begin
      Each_Body (False, One'Access);
   end Draw;

   procedure Draw_Lights is
      Begun : Boolean := False;
      procedure One (K : Kind; Pos : Vec3; Rot : Mat3; V : Vehicle) is
      begin
         if not Begun then
            Scenery.Begin_Lights (Render_Ctx.Model (Pos, Rot));
            Begun := True;
         end if;
         Vehicle_Models.Draw_Lights (K, Pos, Rot, V.Phase);
      end One;
   begin
      Each_Body (True, One'Access);
      if Begun then
         Scenery.End_Lights;
      end if;
   end Draw_Lights;

   function Vehicle_Count (Cat : Activity.Category) return Natural is
      N : Natural := 0;
   begin
      for L of Lanes loop
         if L.Cat = Cat then
            N := N + Natural (L.Vs.Length);
         end if;
      end loop;
      return N;
   end Vehicle_Count;

begin
   Ada.Numerics.Float_Random.Reset (Gen, 1234);
end Movers;
