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

with Ada.Numerics.Float_Random;
with Ada.Unchecked_Deallocation;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Vehicle_Models;         use Vehicle_Models;
with Render_Ctx;
with Scenery;

package body Movers is

   use type Activity.Category;
   use type Activity.Level;

   Gen : Ada.Numerics.Float_Random.Generator;
   function Rnd return Real is (Real (Ada.Numerics.Float_Random.Random (Gen)));

   type Vehicle is record
      K      : Kind := Car;           --  for trains: the front coach
      S      : Real := 0.0;           --  distance along the lane of the front (m)
      Speed  : Real := 0.0;           --  m/s
      Cruise : Real := 0.0;           --  preferred speed
      Len    : Real := 4.5;           --  total length (trains: three coaches)
      Tint   : Vec3 := (0.5, 0.5, 0.5);
      --  pose this frame (computed once in Update for vehicles in range): body centre,
      --  or for trains the three coaches
      In_Range : Boolean := False;
      Seg    : Positive := 1;         --  segment hint for the front coach / vehicle centre
      Pos    : Vec3 := Zero3;
      Rot    : Mat3 := Identity3;
      Dist   : Real := 0.0;
      Pos2, Pos3 : Vec3 := Zero3;
      Rot2, Rot3 : Mat3 := Identity3;
   end record;
   --  plain arrays: this is the hot loop of the moving world (thousands of vehicles per frame)
   type Vehicle_Array is array (Positive range <>) of Vehicle;
   type Vehicle_Access is access Vehicle_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Vehicle_Array, Vehicle_Access);

   --  precomputed lane geometry (ECEF): fast poses without searching or normalising
   type Seg_Info is record
      P0  : Vec3;        --  start of the segment, side offset applied
      Dir : Vec3;        --  unit direction
      Rot : Mat3;        --  body -> ECEF for a vehicle on this segment
      S0  : Real;        --  distance along the lane at P0
      Len : Real;
   end record;
   type Seg_Array is array (Positive range <>) of Seg_Info;
   type Seg_Access is access Seg_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Seg_Array, Seg_Access);

   type Lane is record
      Owner    : Unbounded_String;
      Cat      : Activity.Category := Activity.Road_Traffic;
      K        : Mix := Road_Right;
      Length   : Real := 0.0;
      Speed    : Real := 25.0;             --  m/s
      Spacing  : Real := 200.0;
      Tint     : Vec3 := (0.1, 0.15, 0.35);
      Next_Gap : Real := 0.0;              --  distance to keep before the next vehicle enters
      Since    : Real := 0.0;              --  metres of traffic flow since the last one entered
      Filled   : Boolean := False;         --  populated for the current level
      Level    : Activity.Level := Activity.Off;
      Segs     : Seg_Access;
      Centre   : Vec3 := Zero3;            --  bounding sphere (ECEF) for culling
      Radius   : Real := 0.0;
      Vs       : Vehicle_Access;           --  Vs (1 .. N), front-most first
      N        : Natural := 0;
   end record;
   type Lane_Access is access Lane;
   procedure Free is new Ada.Unchecked_Deallocation (Lane, Lane_Access);
   package Lane_Vectors is new Ada.Containers.Vectors (Positive, Lane_Access);
   Lanes : Lane_Vectors.Vector;

   procedure Push (L : in out Lane; V : Vehicle) is
   begin
      if L.Vs = null or else L.N = L.Vs'Length then
         declare
            Bigger : constant Vehicle_Access := new Vehicle_Array (1 .. Natural'Max (8, 2 * L.N));
         begin
            if L.Vs /= null then
               Bigger (1 .. L.N) := L.Vs (1 .. L.N);
               Free (L.Vs);
            end if;
            L.Vs := Bigger;
         end;
      end if;
      L.N := L.N + 1;
      L.Vs (L.N) := V;
   end Push;

   procedure Drop_First (L : in out Lane) is
   begin
      L.Vs (1 .. L.N - 1) := L.Vs (2 .. L.N);
      L.N := L.N - 1;
   end Drop_First;

   Car_Colors : constant array (0 .. 9) of Vec3 :=
     ((0.92, 0.92, 0.92), (0.08, 0.08, 0.09), (0.45, 0.47, 0.50), (0.70, 0.72, 0.74), (0.12, 0.22, 0.45),
      (0.55, 0.08, 0.07), (0.15, 0.28, 0.20), (0.92, 0.92, 0.92), (0.30, 0.31, 0.33), (0.75, 0.55, 0.25));

   procedure Add_Lane (Owner : String; Cat : Activity.Category; Kind : Mix;
                       Origin : Vec3; To_ECEF : Mat3; Points : Point_Vectors.Vector;
                       Speed_Kmh, Spacing_M : Real; Side_M : Real := 0.0;
                       Tint : Vec3 := (0.1, 0.15, 0.35)) is
      N   : constant Natural := Natural (Points.Length);
      L   : Lane_Access;
      Cum : array (1 .. N) of Real;
   begin
      if N < 2 then
         return;
      end if;
      L := new Lane;
      Cum (1) := 0.0;
      for I in 2 .. N loop
         Cum (I) := Cum (I - 1) + Length (Points (I) - Points (I - 1));
      end loop;
      L.Owner := To_Unbounded_String (Owner);
      L.Cat := Cat;
      L.K := Kind;
      L.Length := Cum (N);
      declare
         Lo : Vec3 := Points (1);
         Hi : Vec3 := Points (1);
      begin
         for P of Points loop
            Lo := (Real'Min (Lo.X, P.X), Real'Min (Lo.Y, P.Y), Real'Min (Lo.Z, P.Z));
            Hi := (Real'Max (Hi.X, P.X), Real'Max (Hi.Y, P.Y), Real'Max (Hi.Z, P.Z));
         end loop;
         L.Centre := Origin + To_ECEF * ((Lo + Hi) / 2.0);
         L.Radius := Length (Hi - Lo) / 2.0 + abs Side_M + 100.0;
      end;
      L.Speed := Speed_Kmh / 3.6;
      L.Spacing := Spacing_M;
      L.Tint := Tint;
      L.Segs := new Seg_Array (1 .. N - 1);
      for I in L.Segs'Range loop
         declare
            A   : constant Vec3 := Points (I);
            B   : constant Vec3 := Points (I + 1);
            Dl  : constant Vec3 := (if Length (B - A) > 1.0E-6 then Normalize (B - A) else (1.0, 0.0, 0.0));
            Rt  : constant Vec3 := Normalize (Cross (Dl, (0.0, 0.0, 1.0)));
            Dn  : constant Vec3 := Cross (Dl, Rt);
            M   : constant Mat3 := ((Dl.X, Rt.X, Dn.X), (Dl.Y, Rt.Y, Dn.Y), (Dl.Z, Rt.Z, Dn.Z));
         begin
            L.Segs (I) := (P0  => Origin + To_ECEF * (A + Rt * Side_M),
                           Dir => To_ECEF * Dl,
                           Rot => To_ECEF * M,
                           S0  => Cum (I),
                           Len => Cum (I + 1) - Cum (I));
         end;
      end loop;
      Lanes.Append (L);
   end Add_Lane;

   procedure Remove_Owner (Owner : String) is
      I : Natural := 1;
   begin
      while I <= Natural (Lanes.Length) loop
         declare
            L : Lane_Access := Lanes (I);
         begin
            if To_String (L.Owner) = Owner then
               Free (L.Segs);
               Free (L.Vs);
               Free (L);
               Lanes.Delete (I);
            else
               I := I + 1;
            end if;
         end;
      end loop;
   end Remove_Owner;

   --  a new vehicle for this lane, standing at distance S
   function Make (L : Lane; S : Real) return Vehicle is
      V : Vehicle;
      R : constant Real := Rnd;
   begin
      V.S := S;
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
     (L.Spacing / Activity.Density (L.Cat) * (0.45 + 1.1 * Rnd));

   --  spread vehicles along the whole lane (on start-up or a new level)
   procedure Fill (L : in out Lane) is
      S : Real := L.Length - Rnd * L.Spacing / Activity.Density (L.Cat);
   begin
      L.N := 0;
      while S > 0.0 loop
         declare
            V : constant Vehicle := Make (L, S);
         begin
            Push (L, V);
            S := S - V.Len - Gap_For (L);
         end;
      end loop;
      L.Next_Gap := Gap_For (L);
      L.Since := Rnd * L.Next_Gap;
      L.Filled := True;
      L.Level := Activity.Levels (L.Cat);
   end Fill;

   function Range_Of (L : Lane; Lights : Boolean) return Real is
     (case L.K is
         when Road_Right | Road_Left => (if Lights then 5_000.0 else 3_000.0),
         when Train => (if Lights then 15_000.0 else 12_000.0),
         when Ferry_Route | Shipping => (if Lights then 40_000.0 else 30_000.0));

   procedure Fast_Pose (Segs : Seg_Array; S : Real; Hint : in out Positive; Pos : out Vec3; Rot : out Mat3) is
   begin
      while Hint < Segs'Last and then S > Segs (Hint).S0 + Segs (Hint).Len loop
         Hint := Hint + 1;
      end loop;
      while Hint > Segs'First and then S < Segs (Hint).S0 loop
         Hint := Hint - 1;
      end loop;
      declare
         G : Seg_Info renames Segs (Hint);
      begin
         Pos := G.P0 + G.Dir * Real'Max (0.0, Real'Min (S - G.S0, G.Len));
         Rot := G.Rot;
      end;
   end Fast_Pose;

   procedure Move (L : in out Lane; Dt : Real) is
      Extra : constant Real := (if L.K in Ferry_Route | Shipping then 150.0 else 0.0);
   begin
      --  keep a safe distance to the vehicle ahead
      for I in 1 .. L.N loop
         declare
            V    : Vehicle renames L.Vs (I);
            Want : Real := V.Cruise;
         begin
            if I > 1 then
               declare
                  A    : Vehicle renames L.Vs (I - 1);
                  Gap  : constant Real := A.S - A.Len - V.S;
                  Safe : constant Real := Real'Max (8.0, V.Speed * 1.6) + Extra;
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
      --  leave at the end, enter at the start
      while L.N > 0 and then L.Vs (1).S - L.Vs (1).Len > L.Length loop
         Drop_First (L);
      end loop;
      --  (counted as flow, so an empty quiet lane does not get a car every frame)
      L.Since := L.Since + L.Speed * Dt;
      if L.Since > L.Next_Gap and then (L.N = 0 or else L.Vs (L.N).S - L.Vs (L.N).Len > 10.0) then
         Push (L, Make (L, 0.0));
         L.Since := 0.0;
         L.Next_Gap := Gap_For (L);
      end if;
   end Move;

   --  poses for drawing (once per frame, only lanes in range)
   procedure Place (L : in out Lane; Cam : Vec3) is
      In_Lane_Range : constant Boolean := Length (L.Centre - Cam) - L.Radius < Range_Of (L, True);
      Max_D : constant Real := Range_Of (L, True);
   begin
      for I in 1 .. L.N loop
         declare
            V : Vehicle renames L.Vs (I);
         begin
            V.In_Range := False;
            if In_Lane_Range then
               if V.K = Train_Front then
                  declare
                     Lf : constant Real := Vehicle_Models.Length (Train_Front);
                     Lm : constant Real := Vehicle_Models.Length (Train_Middle);
                     H  : Positive;
                  begin
                     Fast_Pose (L.Segs.all, V.S - Lf / 2.0, V.Seg, V.Pos, V.Rot);
                     H := V.Seg;
                     Fast_Pose (L.Segs.all, V.S - Lf - Lm / 2.0, H, V.Pos2, V.Rot2);
                     Fast_Pose (L.Segs.all, V.S - Lf - Lm - Lf / 2.0, H, V.Pos3, V.Rot3);
                  end;
               else
                  Fast_Pose (L.Segs.all, V.S - V.Len / 2.0, V.Seg, V.Pos, V.Rot);
               end if;
               V.Dist := Length (V.Pos - Cam);
               V.In_Range := V.Dist < Max_D;
            end if;
         end;
      end loop;
   end Place;

   procedure Update (Cam : Vec3; Dt : Real) is
   begin
      for LA of Lanes loop
         declare
            L : Lane renames LA.all;
         begin
            if Activity.Levels (L.Cat) = Activity.Off then
               L.N := 0;
               L.Filled := False;
            elsif not L.Filled or else L.Level /= Activity.Levels (L.Cat) then
               Fill (L);
            else
               Move (L, Dt);
            end if;
            Place (L, Cam);
         end;
      end loop;
   end Update;

   --  calls Visit for every coach/vehicle body within range
   procedure Each_Body (Lights, Near : Boolean;
                        Visit : not null access procedure (K : Kind; Pos : Vec3; Rot : Mat3; V : Vehicle)) is
      Cam : constant Vec3 := Render_Ctx.Frame.Cam_ECEF;
      Night : constant Boolean := Scenery.Night_Factor > 0.2;    --  far lights only matter in the dark
      --  each depth pass draws only what it can show (passes overlap 760 .. 820 m)
      function In_Pass (D : Real) return Boolean is (if Near then D < 880.0 else D > 700.0);
   begin
      for LA of Lanes loop
         declare
            L : Lane renames LA.all;
            D : constant Real := Length (L.Centre - Cam);
         begin
            if L.N > 0 and then D - L.Radius < Range_Of (L, Lights)
              and then (if Near then D - L.Radius < 880.0 else D + L.Radius > 700.0)
            then
               for I in 1 .. L.N loop
                  declare
                     V : Vehicle renames L.Vs (I);
                  begin
                     if V.In_Range and then V.Dist < Range_Of (L, Lights) and then In_Pass (V.Dist + V.Len / 2.0)
                       and then (not Lights or else Night or else V.Dist < 400.0)
                       and then (Lights or else V.K not in Car | Van or else V.Dist < 2_000.0)
                     then
                        Visit (V.K, V.Pos, V.Rot, V);
                        if V.K = Train_Front then
                           Visit (Train_Middle, V.Pos2, V.Rot2, V);
                           Visit (Train_Rear, V.Pos3, V.Rot3, V);
                        end if;
                     end if;
                  end;
               end loop;
            end if;
         end;
      end loop;
   end Each_Body;

   procedure Draw (Near : Boolean) is
      procedure One (K : Kind; Pos : Vec3; Rot : Mat3; V : Vehicle) is
      begin
         Vehicle_Models.Add_Body (K, Pos, Rot, V.Tint);
      end One;
   begin
      Vehicle_Models.Begin_Bodies;
      Each_Body (False, Near, One'Access);
      Vehicle_Models.End_Bodies;
   end Draw;

   procedure Draw_Lights (Near : Boolean) is
      procedure One (K : Kind; Pos : Vec3; Rot : Mat3; V : Vehicle) is
         pragma Unreferenced (V);
      begin
         Vehicle_Models.Add_Lights (K, Pos, Rot);
      end One;
   begin
      Vehicle_Models.Begin_Lights;
      Each_Body (True, Near, One'Access);
      Vehicle_Models.End_Lights;
   end Draw_Lights;

   function Vehicle_Count (Cat : Activity.Category) return Natural is
      N : Natural := 0;
   begin
      for L of Lanes loop
         if L.Cat = Cat then
            N := N + L.N;
         end if;
      end loop;
      return N;
   end Vehicle_Count;

begin
   Ada.Numerics.Float_Random.Reset (Gen, 1234);
end Movers;
