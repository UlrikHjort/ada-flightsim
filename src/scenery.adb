-- ***************************************************************************
--                      Ada Flight Simulator - Scenery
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

with Ada.Text_IO;            use Ada.Text_IO;
with Ada.Directories;        use Ada.Directories;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with GL;          use GL;
with Interfaces.C; use type Interfaces.C.C_float;
with Shaders;
with Meshes;      use Meshes;
with Render_Ctx;
with Geo;
with Terrain;
with Airports;
with Triangulate;
with Shapes;
with Movers;
with Activity;
with GNAT.OS_Lib;
with Ada.Calendar;

package body Scenery is

   --  A layer = geometry expressed in the ENU frame of an origin point
   type Layer is record
      Origin_Lat, Origin_Lon : Real := 0.0;
      Origin  : Vec3 := Zero3;     --  ECEF
      To_ENU  : Mat3 := Identity3;
      Decals, Objects, Lines, Lights : Builder;
      M_Decals, M_Objects, M_Lines, M_Lights : Mesh;
      Dirty   : Boolean := False;
      Socks   : Movers.Point_Vectors.Vector;   --  wind sock pivots (top of the pole), layer frame
   end record;

   procedure Set_Origin (L : in out Layer; Lat, Lon : Real) is
   begin
      L.Origin_Lat := Lat;
      L.Origin_Lon := Lon;
      L.Origin := Geo.To_ECEF ((Lat, Lon, 0.0));
      L.To_ENU := Geo.ECEF_To_ENU (Lat, Lon);
   end Set_Origin;

   function Local (L : Layer; Lat, Lon, H : Real) return Vec3 is
     (L.To_ENU * (Geo.To_ECEF ((Lat, Lon, H)) - L.Origin));

   Runway_Layer : aliased Layer;
   OSM_Layer    : aliased Layer;
   Landmark_Layer : aliased Layer;     --  hand-modelled landmarks (Gladsaxe mast ...)
   Beacon_Layer   : aliased Layer;     --  obstruction lights on tall buildings drawn from OSM
   Beacons_Built  : Boolean := False;

   --  Øresund Bridge advent lights: one pylon top per Advent Sunday (in OSM_Layer coordinates).
   --  Order seen from the north: 1 left back, 2 left front, 3 right back, 4 right front.
   type Advent_Index is range 1 .. 4;
   Advent_B : array (Advent_Index) of Builder;
   Advent_M : array (Advent_Index) of Mesh;
   --  floodlight glow along the pylon legs, one mesh per colour (seen from far away at night)
   Pylon_B : array (Activity.Bridge_Colour) of Builder;
   Pylon_M : array (Activity.Bridge_Colour) of Mesh;
   Pylon_Colour : constant array (Activity.Bridge_Colour) of Vec3 :=
     ((0.30, 0.28, 0.24), (0.05, 0.12, 0.40), (0.40, 0.04, 0.03));
   Advent_Lit : Natural := 0;
   type Layer_Ptr is access all Layer;
   type Layer_Ptrs is array (Positive range <>) of Layer_Ptr;
   type Positive_Array is array (Positive range <>) of Positive;
   type Vec3_List is array (Positive range <>) of Vec3;
   GL_Ready     : Boolean := False;

   Lit_Prog, Decal_Prog, Light_Prog : GLuint := 0;
   Sock_Mesh : Mesh;          --  wind sock cone along +x, pivot at the origin
   --  uniforms set once per object (looked up once)
   Lit_Model_Loc, Lit_Tint_Loc, Light_Model_Loc, Light_Time_Loc : GLint := GLint (-1);

   ------------------------------------------------------------------
   --  Runways
   ------------------------------------------------------------------
   function Ident_Code (Id : String) return Natural is
      Num : Natural := 0;
      Digits_Seen : Natural := 0;
      Suf : Natural := 15;
   begin
      for C of Id loop
         if C in '0' .. '9' then
            Num := Num * 10 + Character'Pos (C) - Character'Pos ('0');
            Digits_Seen := Digits_Seen + 1;
         elsif C = 'L' then
            Suf := 10;
         elsif C = 'R' then
            Suf := 11;
         elsif C = 'C' then
            Suf := 12;
         end if;
      end loop;
      if Digits_Seen = 0 or else Num > 36 then
         return 15 * 16 + 15;     --  no marking
      end if;
      return Num * 16 + Suf;
   end Ident_Code;

   procedure Add_Runway (L : in out Layer; R : Airports.Runway) is
      Elev : constant Real := Terrain.Sample_Elevation ((R.Le.Lat + R.He.Lat) / 2.0, (R.Le.Lon + R.He.Lon) / 2.0)
        + 0.05;
      P1   : constant Vec3 := Local (L, R.Le.Lat, R.Le.Lon, Elev);
      P2   : constant Vec3 := Local (L, R.He.Lat, R.He.Lon, Elev);
      Len  : constant Real := Length (P2 - P1);
      Dir  : constant Vec3 := (P2 - P1) / Len;
      Up   : constant Vec3 := Normalize (Local (L, R.Le.Lat, R.Le.Lon, Elev + 10.0) - P1);
      Right : constant Vec3 := Normalize (Cross (Dir, Up));
      Hw   : constant Real := R.Width_M / 2.0;
      Kind : constant Real := (if R.Paved then 0.0 else 1.0);
      Info : constant Vec3 :=
        (Len, R.Width_M,
         Real (Ident_Code (To_String (R.Le.Ident)) * 1024 + Ident_Code (To_String (R.He.Ident))));
      --  Point on the centre line at fraction T, following the Earth's curvature
      --  (a single flat quad sags 25 cm below the ground over 3.6 km).
      function Centre (T : Real; Extra_H : Real := 0.0) return Vec3 is
        (Local (L, R.Le.Lat + (R.He.Lat - R.Le.Lat) * T, R.Le.Lon + (R.He.Lon - R.Le.Lon) * T, Elev + Extra_H));
      Sections : constant Positive := Positive'Max (1, Integer (Real'Ceiling (Len / 100.0)));
   begin
      for K in 0 .. Sections - 1 loop
         declare
            T0 : constant Real := Real (K) / Real (Sections);
            T1 : constant Real := Real (K + 1) / Real (Sections);
            C0 : constant Vec3 := Centre (T0);
            C1 : constant Vec3 := Centre (T1);
            A  : constant Vec3 := C0 - Right * Hw;
            B  : constant Vec3 := C0 + Right * Hw;
            C  : constant Vec3 := C1 + Right * Hw;
            D  : constant Vec3 := C1 - Right * Hw;
         begin
            Vertex (L.Decals, A, (-1.0, T0 * Len, Kind), Info);
            Vertex (L.Decals, B, (1.0, T0 * Len, Kind), Info);
            Vertex (L.Decals, C, (1.0, T1 * Len, Kind), Info);
            Vertex (L.Decals, A, (-1.0, T0 * Len, Kind), Info);
            Vertex (L.Decals, C, (1.0, T1 * Len, Kind), Info);
            Vertex (L.Decals, D, (-1.0, T1 * Len, Kind), Info);
         end;
      end loop;

      if R.Lighted then
         declare
            N : constant Natural := Natural (Len / 60.0);
            White : constant Vec3 := (1.0, 0.92, 0.75);
            Green : constant Vec3 := (0.2, 1.0, 0.4);
            Red   : constant Vec3 := (1.0, 0.15, 0.1);
            Lift  : constant Vec3 := Up * 0.4;
         begin
            for I in 0 .. N loop
               declare
                  P : constant Vec3 := Centre (Real (I) / Real (Natural'Max (N, 1))) + Lift;
               begin
                  Vertex (L.Lights, P + Right * (Hw + 1.5), (1.0, 1.0, 0.0), White);
                  Vertex (L.Lights, P - Right * (Hw + 1.5), (1.0, 1.0, 0.0), White);
               end;
            end loop;
            for K in 0 .. 11 loop
               declare
                  X : constant Real := -Hw + R.Width_M * Real (K) / 11.0;
               begin
                  Vertex (L.Lights, P1 + Right * X - Dir * 1.5 + Lift, (1.2, 1.0, 0.0), Green);
                  Vertex (L.Lights, P2 + Right * X + Dir * 1.5 + Lift, (1.2, 1.0, 0.0), Green);
                  Vertex (L.Lights, P1 + Right * X - Dir * 3.5 + Lift, (1.0, 1.0, 0.0), Red);
                  Vertex (L.Lights, P2 + Right * X + Dir * 3.5 + Lift, (1.0, 1.0, 0.0), Red);
               end;
            end loop;
            declare
               Lvl : constant Activity.Level := Activity.Levels (Activity.Details);
               use type Activity.Level;
               Full_ALS : constant Boolean := Lvl >= Activity.Medium and then R.Paved and then Len >= 2_000.0;
            begin
               for E in 1 .. 2 loop
                  declare
                     --  threshold, landing direction, the pilot's left
                     T    : constant Vec3 := (if E = 1 then P1 else P2);
                     Land : constant Vec3 := (if E = 1 then Dir else -Dir);
                     Left : constant Vec3 := (if E = 1 then -Right else Right);
                     Out_Dir : constant Vec3 := -Land;      --  towards the approaching aircraft
                  begin
                     if Full_ALS then
                        --  900 m approach lights: centreline barrettes, crossbar at 300 m,
                        --  and sequenced flashers running towards the runway twice a second
                        for K in 2 .. 30 loop
                           declare
                              C : constant Vec3 := T - Land * (30.0 * Real (K)) + Up * 1.0;
                           begin
                              for J in -2 .. 2 loop
                                 Vertex (L.Lights, C + Left * (0.9 * Real (J)), (1.1, 1.0, 0.0), White);
                              end loop;
                              if K = 10 then
                                 for J in 3 .. 16 loop
                                    Vertex (L.Lights, C + Left * Real (J), (1.1, 1.0, 0.0), White);
                                    Vertex (L.Lights, C - Left * Real (J), (1.1, 1.0, 0.0), White);
                                 end loop;
                              end if;
                              if K >= 10 then
                                 Vertex (L.Lights, C + Up * 0.6, (2.0, 2.0, 7.0 + Real (30 - K) / 21.0 * 0.5),
                                         (1.0, 1.0, 1.0));
                              end if;
                           end;
                        end loop;
                     else
                        --  simple approach light bar (white), 300 m, every 30 m
                        for K in 1 .. 10 loop
                           Vertex (L.Lights, T - Land * (30.0 * Real (K)) + Up * 1.0, (1.3, 1.0, 0.0), White);
                        end loop;
                     end if;
                     if Lvl >= Activity.Low and then R.Paved and then Len >= 800.0 then
                        --  PAPI: four units left of the touchdown zone; each shows white above
                        --  its angle and red below (on a 3 degree path: two white, two red)
                        declare
                           Angles : constant array (0 .. 3) of Real := (3.5, 3.17, 2.83, 2.5);
                           Base : constant Vec3 := T + Land * Real'Min (300.0, Len * 0.2) + Up * 0.6;
                           A    : constant Vec3 := Normalize ((Out_Dir.X, Out_Dir.Y, 0.0));
                        begin
                           for U in 0 .. 3 loop
                              Vertex (L.Lights, Base + Left * (Hw + 15.0 + 9.0 * Real (U)), (1.1, 2.0, 6.0),
                                      (Angles (U), A.X, A.Y));
                           end loop;
                        end;
                     end if;
                  end;
               end loop;
            end;
         end;
      end if;
      --  wind socks: left of each threshold, 150 m in
      declare
         use type Activity.Level;
      begin
         if Activity.Levels (Activity.Details) >= Activity.Medium then
            for E in 1 .. 2 loop
               declare
                  T    : constant Vec3 := (if E = 1 then P1 else P2);
                  Land : constant Vec3 := (if E = 1 then Dir else -Dir);
                  Left : constant Vec3 := (if E = 1 then -Right else Right);
                  Foot : constant Vec3 := T + Land * Real'Min (150.0, Len * 0.15) + Left * (Hw + 45.0);
               begin
                  Shapes.Rod (L.Objects, Foot, Foot + Up * 6.0, 0.07, (0.85, 0.85, 0.85));
                  L.Socks.Append (Foot + Up * 6.0);
               end;
            end loop;
         end if;
      end;
   end Add_Runway;

   Runway_Radius : constant := 120_000.0;

   Built_Details : Activity.Level := Activity.Off;   --  detail level the runway layer was built with

   procedure Build_Runways (L : in out Layer; Lat, Lon : Real) is
      Count : Natural := 0;
   begin
      Clear (L.Decals);
      Clear (L.Lights);
      Clear (L.Objects);
      L.Socks.Clear;
      Built_Details := Activity.Levels (Activity.Details);
      Set_Origin (L, Lat, Lon);
      for A of Airports.All_Airports loop
         if A.First_Rwy /= 0 and then abs (A.Lat - Lat) < 1.2
           and then Geo.Distance (Lat, Lon, A.Lat, A.Lon) < Runway_Radius
         then
            for I in A.First_Rwy .. A.Last_Rwy loop
               Add_Runway (L, Airports.All_Runways (I));
               Count := Count + 1;
            end loop;
            --  rotating beacon (white / green) on a 25 m mast beside the first lit runway
            declare
               use type Activity.Level;
               R : constant Airports.Runway := Airports.All_Runways (A.First_Rwy);
            begin
               if Built_Details >= Activity.Low and then R.Lighted
                 and then To_String (A.Kind) in "medium_airport" | "large_airport"
               then
                  declare
                     P1 : constant Vec3 := Local (L, R.Le.Lat, R.Le.Lon, 0.0);
                     P2 : constant Vec3 := Local (L, R.He.Lat, R.He.Lon, 0.0);
                     Dr : constant Vec3 := Normalize (P2 - P1);
                     Rt : constant Vec3 := Normalize (Cross (Dr, (0.0, 0.0, 1.0)));
                     M  : constant Vec3 := (P1 + P2) / 2.0 + Rt * (R.Width_M / 2.0 + 250.0);
                     Lat_B, Lon_B : Real;
                     H  : constant Real := abs (A.Lat * 1_291.23 + A.Lon * 7_823.31);
                     Ph : constant Real := (H - Real'Floor (H)) * 0.99;    --  beacons do not turn in step
                  begin
                     Lat_B := L.Origin_Lat + M.Y / 110_540.0;
                     Lon_B := L.Origin_Lon + M.X / (111_320.0 * Cos (L.Origin_Lat * Ada.Numerics.Pi / 180.0));
                     declare
                        Top : constant Vec3 := Local (L, Lat_B, Lon_B, Terrain.Sample_Elevation (Lat_B, Lon_B) + 25.0);
                     begin
                        Vertex (L.Lights, Top, (2.4, 1.0, 4.0 + Ph), (1.0, 1.0, 0.92));
                        Vertex (L.Lights, Top, (2.4, 1.0, 5.0 + Ph), (0.15, 1.0, 0.35));
                        Shapes.Rod (L.Objects, Top - (0.0, 0.0, 25.0), Top - (0.0, 0.0, 0.5), 0.6, (0.55, 0.56, 0.58));
                     end;
                  end;
               end if;
            end;
         end if;
      end loop;
      L.Dirty := True;
      Put_Line ("Scenery: built" & Count'Image & " runways");
   end Build_Runways;

   --  Later rebuilds (every 60 km) run in the background: the elevation lookups can
   --  hit the disk or the network and took up to two seconds on the render thread.
   Pending_Runways : Layer;

   protected Runway_Done is
      procedure Set;
      function Is_Set return Boolean;
      procedure Reset;
   private
      Flag : Boolean := False;
   end Runway_Done;

   protected body Runway_Done is
      procedure Set is
      begin
         Flag := True;
      end Set;
      function Is_Set return Boolean is (Flag);
      procedure Reset is
      begin
         Flag := False;
      end Reset;
   end Runway_Done;

   task Runway_Builder is
      entry Build (Lat, Lon : Real);
   end Runway_Builder;

   task body Runway_Builder is
      B_Lat, B_Lon : Real;
   begin
      loop
         select
            accept Build (Lat, Lon : Real) do
               B_Lat := Lat;
               B_Lon := Lon;
            end Build;
         or
            terminate;
         end select;
         begin
            Build_Runways (Pending_Runways, B_Lat, B_Lon);
            Pack (Pending_Runways.Decals);
            Pack (Pending_Runways.Lights);
            Pack (Pending_Runways.Objects);
         exception
            when others =>
               Put_Line ("Scenery: runway rebuild failed");
         end;
         Runway_Done.Set;
      end loop;
   end Runway_Builder;

   ------------------------------------------------------------------
   --  OSM features
   ------------------------------------------------------------------
   type LatLon is record
      Lat, Lon : Real;
   end record;
   package LL_Vectors is new Ada.Containers.Vectors (Positive, LatLon);

   type Span is record
      P1, P2 : LatLon;     --  pylons
      Pylon_H, Deck_H : Real;
   end record;
   package Span_Vectors is new Ada.Containers.Vectors (Positive, Span);
   Spans : Span_Vectors.Vector;

   function Hash01 (A, B : Real) return Real is
      X : constant Real := Sin (A * 12_989.8 + B * 78_233.0) * 43_758.545;
   begin
      return X - Real'Floor (X);
   end Hash01;

   procedure Add_Building (L : in out Layer; Pts : LL_Vectors.Vector; Height, Min_H : Real) is
      use Triangulate;
      N : constant Natural := Natural (Pts.Length) - 1;    --  closed ring: drop repeat
      Clat, Clon : Real := 0.0;
   begin
      if N < 3 then
         return;
      end if;
      for I in 1 .. N loop
         Clat := Clat + Pts (I).Lat;
         Clon := Clon + Pts (I).Lon;
      end loop;
      Clat := Clat / Real (N);
      Clon := Clon / Real (N);
      declare
         Base : constant Real := Terrain.Sample_Elevation (Clat, Clon);
         Bot  : array (1 .. N) of Vec3;
         Top  : array (1 .. N) of Vec3;
         P2   : Point2_Array (1 .. N);
         Tris : Tri_Vectors.Vector;
         H    : constant Real := Hash01 (Clat, Clon);
         Wall : constant Vec3 :=
           (if Height > 60.0 then (0.62, 0.66, 0.72) + (0.1 * H, 0.1 * H, 0.1 * H)
            elsif H < 0.3 then (0.78, 0.72, 0.62)
            elsif H < 0.55 then (0.70, 0.52, 0.42)
            elsif H < 0.8 then (0.80, 0.79, 0.76)
            else (0.62, 0.60, 0.58));
         Roof : constant Vec3 :=
           (if H < 0.4 then (0.45, 0.25, 0.20) else (0.40, 0.40, 0.42));
         CCW  : Boolean;
      begin
         for I in 1 .. N loop
            Bot (I) := Local (L, Pts (I).Lat, Pts (I).Lon, Base + Min_H - (if Min_H > 0.0 then 0.0 else 3.0));
            Top (I) := Local (L, Pts (I).Lat, Pts (I).Lon, Base + Height);
            P2 (I) := (Top (I).X, Top (I).Y);
         end loop;
         CCW := Area (P2) > 0.0;
         for I in 1 .. N loop
            declare
               J : constant Positive := (if I = N then 1 else I + 1);
            begin
               if CCW then
                  Quad (L.Objects, Bot (I), Bot (J), Top (J), Top (I), Wall);
               else
                  Quad (L.Objects, Bot (J), Bot (I), Top (I), Top (J), Wall);
               end if;
            end;
         end loop;
         Run (P2, Tris);
         for T of Tris loop
            Triangle (L.Objects, Top (T.A), Top (T.B), Top (T.C), Roof);
         end loop;
         if Height > 100.0 then
            --  aviation obstruction light
            Vertex (L.Lights, Local (L, Clat, Clon, Base + Height + 2.0), (1.5, 1.0, 1.0), (1.0, 0.1, 0.05));
         end if;
      end;
   end Add_Building;

   procedure Add_Ribbon (L : in out Layer; Pts : LL_Vectors.Vector; Width, Kind : Real) is
      V : Real := 0.0;
   begin
      for I in 1 .. Natural (Pts.Length) - 1 loop
         declare
            E1 : constant Real := Terrain.Sample_Elevation (Pts (I).Lat, Pts (I).Lon) + 0.03;
            E2 : constant Real := Terrain.Sample_Elevation (Pts (I + 1).Lat, Pts (I + 1).Lon) + 0.03;
            A0 : constant Vec3 := Local (L, Pts (I).Lat, Pts (I).Lon, E1);
            B0 : constant Vec3 := Local (L, Pts (I + 1).Lat, Pts (I + 1).Lon, E2);
            Seg_Len : constant Real := Length (B0 - A0);
         begin
            if Seg_Len > 0.1 then
               declare
                  Dir : constant Vec3 := (B0 - A0) / Seg_Len;
                  Rt  : constant Vec3 := Normalize (Cross (Dir, (0.0, 0.0, 1.0))) * (Width / 2.0);
                  Ext : constant Vec3 := Dir * (Width / 2.0);
                  A   : constant Vec3 := A0 - Ext;
                  B   : constant Vec3 := B0 + Ext;
                  Info : constant Vec3 := (Seg_Len, Width, 0.0);
                  V0  : constant Real := V - Width / 2.0;
                  V1  : constant Real := V + Seg_Len + Width / 2.0;
               begin
                  Vertex (L.Decals, A - Rt, (-1.0, V0, Kind), Info);
                  Vertex (L.Decals, A + Rt, (1.0, V0, Kind), Info);
                  Vertex (L.Decals, B + Rt, (1.0, V1, Kind), Info);
                  Vertex (L.Decals, A - Rt, (-1.0, V0, Kind), Info);
                  Vertex (L.Decals, B + Rt, (1.0, V1, Kind), Info);
                  Vertex (L.Decals, B - Rt, (-1.0, V1, Kind), Info);
               end;
               V := V + Seg_Len;
            end if;
         end;
      end loop;
   end Add_Ribbon;

   procedure Add_Area (L : in out Layer; Pts : LL_Vectors.Vector; Kind : Real) is
      use Triangulate;
      N : constant Natural := Natural (Pts.Length) - 1;
   begin
      if N < 3 then
         return;
      end if;
      declare
         P3 : array (1 .. N) of Vec3;
         P2 : Point2_Array (1 .. N);
         Tris : Tri_Vectors.Vector;
      begin
         for I in 1 .. N loop
            P3 (I) := Local (L, Pts (I).Lat, Pts (I).Lon,
                             Terrain.Sample_Elevation (Pts (I).Lat, Pts (I).Lon) + 0.02);
            P2 (I) := (P3 (I).X, P3 (I).Y);
         end loop;
         Run (P2, Tris);
         for T of Tris loop
            for K of Positive_Array'(T.A, T.B, T.C) loop
               Vertex (L.Decals, P3 (K), (P3 (K).X, P3 (K).Y, Kind), (0.0, 0.0, 0.0));
            end loop;
         end loop;
      end;
   end Add_Area;

   --  Road deck height along bridges; cable-stayed spans raise the deck
   function Deck_Height (Lat, Lon : Real) return Real is
      H : Real := Terrain.Sample_Elevation (Lat, Lon) + 9.0;
   begin
      for S of Spans loop
         declare
            Mid_Lat : constant Real := (S.P1.Lat + S.P2.Lat) / 2.0;
            Mid_Lon : constant Real := (S.P1.Lon + S.P2.Lon) / 2.0;
            Half    : constant Real := Geo.Distance (S.P1.Lat, S.P1.Lon, S.P2.Lat, S.P2.Lon) / 2.0;
            D       : constant Real := Geo.Distance (Lat, Lon, Mid_Lat, Mid_Lon);
         begin
            H := Real'Max (H, S.Deck_H - 0.0165 * Real'Max (0.0, D - Half - 350.0));
         end;
      end loop;
      return H;
   end Deck_Height;

   procedure Oriented_Box (L : in out Layer; A, B : Vec3; Width, Bottom_Off, Top_Off : Real; Color : Vec3) is
      --  box along A->B, centred horizontally, spanning heights A.Z+Bottom_Off .. +Top_Off
      Dir : constant Vec3 := Normalize (B - A);
      Up  : constant Vec3 := (0.0, 0.0, 1.0);
      Rt  : constant Vec3 := Normalize (Cross (Dir, Up));
      Up2 : constant Vec3 := Cross (Rt, Dir);
      M   : constant Mat3 := ((Dir.X, Rt.X, Up2.X), (Dir.Y, Rt.Y, Up2.Y), (Dir.Z, Rt.Z, Up2.Z));
      Mid : constant Vec3 := (A + B) / 2.0 + Up2 * ((Bottom_Off + Top_Off) / 2.0);
   begin
      Box (L.Objects, Mid, (Length (B - A) / 2.0 + 0.3, Width / 2.0, (Top_Off - Bottom_Off) / 2.0), Color, M);
   end Oriented_Box;

   procedure Add_Bridge (L : in out Layer; Pts : LL_Vectors.Vector; Width : Real; Rail : Boolean) is
      Concrete : constant Vec3 := (0.72, 0.72, 0.70);
      Deck     : constant Vec3 := (0.0, 1.0, 1.0);      --  marker: street-lit concrete (see Lit_FS)
      Steel    : constant Vec3 := (0.55, 0.58, 0.60);
      Since_Pier : Real := 0.0;
      Since_Lamp : Real := 0.0;
   begin
      for I in 1 .. Natural (Pts.Length) - 1 loop
         declare
            H1 : constant Real := Deck_Height (Pts (I).Lat, Pts (I).Lon);
            H2 : constant Real := Deck_Height (Pts (I + 1).Lat, Pts (I + 1).Lon);
            A  : constant Vec3 := Local (L, Pts (I).Lat, Pts (I).Lon, H1);
            B  : constant Vec3 := Local (L, Pts (I + 1).Lat, Pts (I + 1).Lon, H2);
            Seg_Len : constant Real := Length (B - A);
         begin
            if Seg_Len > 0.5 then
               if Rail then
                  --  lower deck: open steel truss carrying the railway under the road
                  --  (per track: floor, top and bottom chords, diagonals), so trains show through
                  declare
                     Rt  : constant Vec3 := Normalize (Cross (B - A, (0.0, 0.0, 1.0)));
                     Dir : constant Vec3 := Normalize (B - A);
                     N   : constant Natural := Natural (Real'Floor (Seg_Len / 9.0));
                  begin
                     Oriented_Box (L, A, B, 7.4, -10.6, -10.0, Steel);
                     for Side in -1 .. 1 loop
                        if Side /= 0 then
                           declare
                              O : constant Vec3 := Rt * (3.6 * Real (Side));
                           begin
                              Oriented_Box (L, A + O, B + O, 0.5, -10.6, -9.7, Steel);
                              Oriented_Box (L, A + O, B + O, 0.5, -2.4, -1.5, Steel);
                              for K in 0 .. N - 1 loop
                                 declare
                                    P0 : constant Vec3 := A + O + Dir * (9.0 * Real (K));
                                    Z0 : constant Real := A.Z + (B.Z - A.Z) * (9.0 * Real (K) / Seg_Len);
                                    Lo : constant Vec3 := (P0.X, P0.Y, Z0 - 9.9);
                                    Hi : constant Vec3 := (P0.X + Dir.X * 9.0, P0.Y + Dir.Y * 9.0, Z0 - 2.0);
                                 begin
                                    if K mod 2 = 0 then
                                       Shapes.Rod (L.Objects, Lo, Hi, 0.2, Steel);
                                    else
                                       Shapes.Rod (L.Objects, (Lo.X, Lo.Y, Hi.Z), (Hi.X, Hi.Y, Lo.Z), 0.2, Steel);
                                    end if;
                                 end;
                              end loop;
                           end;
                        end if;
                     end loop;
                  end;
               else
                  Oriented_Box (L, A, B, Width, -1.2, 0.0, Deck);
                  --  parapets
                  declare
                     Rt : constant Vec3 := Normalize (Cross (B - A, (0.0, 0.0, 1.0))) * (Width / 2.0 - 0.3);
                     Dir : constant Vec3 := Normalize (B - A);
                     T  : Real := 60.0 - Since_Lamp;
                  begin
                     Oriented_Box (L, A + Rt, B + Rt, 0.4, 0.0, 1.1, Deck);
                     Oriented_Box (L, A - Rt, B - Rt, 0.4, 0.0, 1.1, Deck);
                     --  street lamps every 60 m on the outer (right-hand) edge, night only
                     while T <= Seg_Len loop
                        Vertex (L.Lights, A + Dir * T + Rt + (0.0, 0.0, 11.0), (1.6, 0.5, 0.0), (1.0, 0.82, 0.55));
                        T := T + 60.0;
                     end loop;
                     Since_Lamp := Seg_Len - (T - 60.0);
                  end;
               end if;
               --  piers roughly every 140 m (skipped inside cable-stayed spans)
               Since_Pier := Since_Pier + Seg_Len;
               if Since_Pier > 140.0 then
                  Since_Pier := 0.0;
                  declare
                     In_Span : Boolean := False;
                  begin
                     for S of Spans loop
                        if Geo.Distance (Pts (I).Lat, Pts (I).Lon, (S.P1.Lat + S.P2.Lat) / 2.0,
                                         (S.P1.Lon + S.P2.Lon) / 2.0)
                          < Geo.Distance (S.P1.Lat, S.P1.Lon, S.P2.Lat, S.P2.Lon) / 2.0 + 20.0
                        then
                           In_Span := True;
                        end if;
                     end loop;
                     if not In_Span then
                        declare
                           Gnd : constant Real := Terrain.Sample_Elevation (Pts (I).Lat, Pts (I).Lon) - 4.0;
                           Top_Z : constant Real := (if Rail then -10.5 else -1.2);
                           Dir : constant Vec3 := Normalize (B - A);
                           Bot : constant Vec3 := A + (0.0, 0.0, Gnd - H1);
                        begin
                           if A.Z + Top_Z > Bot.Z + 1.0 then
                              Oriented_Box (L, Bot - Dir * 2.5, Bot + Dir * 2.5,
                                            (if Rail then 10.0 else Width * 0.6),
                                            0.0, (A.Z + Top_Z) - Bot.Z, Concrete);
                           end if;
                        end;
                     end if;
                  end;
               end if;
            end if;
         end;
      end loop;
   end Add_Bridge;

   --  pylon positions, read by the vector-tile workers
   type LatLon_Array is array (1 .. 16) of LatLon;
   protected Structures is
      procedure Add (P : LatLon);
      function Near (Lat, Lon, Radius_M : Real) return Boolean;
   private
      List : LatLon_Array;
      Count : Natural := 0;
   end Structures;

   protected body Structures is
      procedure Add (P : LatLon) is
      begin
         if Count < List'Last then
            Count := Count + 1;
            List (Count) := P;
         end if;
      end Add;
      function Near (Lat, Lon, Radius_M : Real) return Boolean is
      begin
         for I in 1 .. Count loop
            if Geo.Distance (Lat, Lon, List (I).Lat, List (I).Lon) < Radius_M then
               return True;
            end if;
         end loop;
         return False;
      end Near;
   end Structures;

   function Hand_Modelled (Lat, Lon : Real) return Boolean is (Structures.Near (Lat, Lon, 45.0));

   procedure Add_Cable_Stayed (L : in out Layer; S : Span) is
      Concrete : constant Vec3 := (1.0, 1.0, 0.0);     --  marker: floodlit concrete (see Lit_FS)
      Cable    : constant Vec3 := (0.85, 0.85, 0.85);
      P1 : constant Vec3 := Local (L, S.P1.Lat, S.P1.Lon, 0.0);
      P2 : constant Vec3 := Local (L, S.P2.Lat, S.P2.Lon, 0.0);
      Dir : constant Vec3 := Normalize (P2 - P1);
      Rt  : constant Vec3 := Normalize (Cross (Dir, (0.0, 0.0, 1.0)));
      Up  : constant Vec3 := Normalize (Local (L, S.P1.Lat, S.P1.Lon, 100.0) - P1);
      Half_Span : constant Real := Length (P2 - P1) / 2.0;
      Leg_Off : constant Real := 17.0;     --  legs stand outside the 30 m wide deck
      N_Cables : constant := 20;
   begin
      Structures.Add (S.P1);
      Structures.Add (S.P2);
      for P of Vec3_List'(P1, P2) loop
         declare
            Toward_Mid : constant Vec3 := (if P = P1 then Dir else -Dir);
         begin
            for Side in -1 .. 1 loop
               if Side /= 0 then
                  declare
                     Base : constant Vec3 := P + Rt * (Real (Side) * Leg_Off);
                     Segments : constant := 6;
                  begin
                     --  tapered leg, built from stacked boxes
                     for K in 0 .. Segments - 1 loop
                        declare
                           Z0 : constant Real := -5.0 + S.Pylon_H * Real (K) / Real (Segments);
                           Z1 : constant Real := -5.0 + S.Pylon_H * Real (K + 1) / Real (Segments) + 5.0 / Real (Segments);
                           T  : constant Real := 1.0 - 0.5 * Real (K) / Real (Segments);
                        begin
                           Box (L.Objects, Base + Up * ((Z0 + Z1) / 2.0),
                                (4.5 * T, 3.5 * T, (Z1 - Z0) / 2.0), Concrete);
                        end;
                     end loop;
                     Vertex (L.Lights, Base + Up * (S.Pylon_H + 1.0), (2.0, 1.0, 1.0), (1.0, 0.1, 0.05));
                     for K in 1 .. Natural (S.Pylon_H / 6.0) loop
                        for C in Activity.Bridge_Colour loop
                           Vertex (Pylon_B (C), Base + Up * (6.0 * Real (K)), (5.0, 0.5, 0.0), Pylon_Colour (C));
                        end loop;
                     end loop;
                     --  advent candle on top of this leg.  Seen from the north (looking south),
                     --  left = east and front = north.
                     declare
                        Other : constant Vec3 := (if P = P1 then P2 else P1);
                        East  : constant Boolean := P.X > Other.X;
                        Out_V : constant Vec3 := Rt * Real (Side);
                        North : constant Boolean := Out_V.Y > 0.0;
                        K : constant Advent_Index :=
                          (if East then (if North then 2 else 1) else (if North then 4 else 3));
                        Top : constant Vec3 := Base + Up * S.Pylon_H;
                     begin
                        --  a flame: wide warm glow at the base, narrower and whiter towards the tip
                        Vertex (Advent_B (K), Top + Up * 3.0, (9.0, 2.0, 0.0), (1.0, 0.55, 0.15));
                        Vertex (Advent_B (K), Top + Up * 7.0, (7.0, 2.0, 0.0), (1.0, 0.75, 0.35));
                        Vertex (Advent_B (K), Top + Up * 11.0, (5.0, 2.0, 0.0), (1.0, 0.9, 0.6));
                        Vertex (Advent_B (K), Top + Up * 14.5, (3.0, 2.0, 0.0), (1.0, 0.95, 0.85));
                        --  floodlit top of the leg
                        for Z in 1 .. 4 loop
                           Vertex (Advent_B (K), Top - Up * (6.0 * Real (Z)) + Rt * (Real (Side) * 3.0),
                                   (4.0, 1.0, 0.0), (0.8, 0.7, 0.5));
                        end loop;
                     end;
                     --  harp cables (parallel) on both sides of the pylon
                     for C in 1 .. N_Cables loop
                        declare
                           H_Leg : constant Real := S.Deck_H + 15.0 + (S.Pylon_H - S.Deck_H - 20.0) * Real (C) / Real (N_Cables);
                           Reach : constant Real := (H_Leg - S.Deck_H) * Half_Span / (S.Pylon_H - S.Deck_H);
                           Top   : constant Vec3 := Base + Up * H_Leg;
                           Deck_In  : constant Vec3 := P + Toward_Mid * Reach + Rt * (Real (Side) * 14.0) + Up * S.Deck_H;
                           Deck_Out : constant Vec3 := P - Toward_Mid * Reach + Rt * (Real (Side) * 14.0) + Up * S.Deck_H;
                        begin
                           Vertex (L.Lines, Top, Up, Cable);
                           Vertex (L.Lines, Deck_In, Up, Cable);
                           Vertex (L.Lines, Top, Up, Cable);
                           Vertex (L.Lines, Deck_Out, Up, Cable);
                        end;
                     end loop;
                  end;
               end if;
            end loop;
         end;
      end loop;
   end Add_Cable_Stayed;

   --  bridge ways (one per direction, node order = driving direction, split into
   --  segments in OSM) chained into continuous lanes for the moving traffic
   type Way is record
      Rail : Boolean;
      Pts  : LL_Vectors.Vector;
   end record;
   package Way_Vectors is new Ada.Containers.Vectors (Positive, Way);

   procedure Add_Bridge_Lanes (L : in out Layer; Ways : Way_Vectors.Vector) is
      Used : array (1 .. Natural (Ways.Length)) of Boolean := (others => False);
      --  joints share a node; the opposite carriageway ends nearby too, so also check the direction
      function Near (A, B : LatLon) return Boolean is (Geo.Distance (A.Lat, A.Lon, B.Lat, B.Lon) < 3.0);
      function Continues (Before, After : LL_Vectors.Vector) return Boolean is
         N  : constant Natural := Natural (Before.Length);
         B1 : constant Real := Geo.Bearing (Before (N - 1).Lat, Before (N - 1).Lon, Before (N).Lat, Before (N).Lon);
         B2 : constant Real := Geo.Bearing (After (1).Lat, After (1).Lon, After (2).Lat, After (2).Lon);
         D  : constant Real := abs (B2 - B1);
      begin
         return Near (Before (N), After (1)) and then Real'Min (D, 360.0 - D) < 60.0;
      end Continues;
      function Is_Continuation (I : Positive) return Boolean is
      begin
         for J in Used'Range loop
            if J /= I and then Ways (J).Rail = Ways (I).Rail and then Continues (Ways (J).Pts, Ways (I).Pts) then
               return True;
            end if;
         end loop;
         return False;
      end Is_Continuation;
   begin
      for Start in Used'Range loop
         if not Used (Start) and then not Is_Continuation (Start) then
            declare
               Rail  : constant Boolean := Ways (Start).Rail;
               Chain : LL_Vectors.Vector := Ways (Start).Pts;
               Found : Boolean := True;
               Pts   : Movers.Point_Vectors.Vector;
            begin
               Used (Start) := True;
               while Found loop
                  Found := False;
                  for J in Used'Range loop
                     if not Used (J) and then Ways (J).Rail = Rail and then Continues (Chain, Ways (J).Pts) then
                        for K in 2 .. Natural (Ways (J).Pts.Length) loop
                           Chain.Append (Ways (J).Pts (K));
                        end loop;
                        Used (J) := True;
                        Found := True;
                     end if;
                  end loop;
               end loop;
               --  points every <= 40 m, at deck height (rail: on the floor of the truss)
               for I in 1 .. Natural (Chain.Length) - 1 loop
                  declare
                     A : constant LatLon := Chain (I);
                     B : constant LatLon := Chain (I + 1);
                     N : constant Positive :=
                       Positive'Max (1, Integer (Real'Ceiling (Geo.Distance (A.Lat, A.Lon, B.Lat, B.Lon) / 40.0)));
                  begin
                     for K in 0 .. N - (if I = Natural (Chain.Length) - 1 then 0 else 1) loop
                        declare
                           T   : constant Real := Real (K) / Real (N);
                           Lat : constant Real := A.Lat + (B.Lat - A.Lat) * T;
                           Lon : constant Real := A.Lon + (B.Lon - A.Lon) * T;
                        begin
                           Pts.Append (Local (L, Lat, Lon, Deck_Height (Lat, Lon) - (if Rail then 10.0 else 0.0)));
                        end;
                     end loop;
                  end;
               end loop;
               if Rail then
                  Movers.Add_Lane ("bridge", Activity.Bridge_Traffic, Movers.Train, L.Origin, Transpose (L.To_ENU),
                                   Pts, Speed_Kmh => 160.0, Spacing_M => 26_000.0);
               else
                  Movers.Add_Lane ("bridge", Activity.Bridge_Traffic, Movers.Road_Right, L.Origin, Transpose (L.To_ENU),
                                   Pts, Speed_Kmh => 110.0, Spacing_M => 220.0, Side_M => 1.9);
                  Movers.Add_Lane ("bridge", Activity.Bridge_Traffic, Movers.Road_Left, L.Origin, Transpose (L.To_ENU),
                                   Pts, Speed_Kmh => 110.0, Spacing_M => 650.0, Side_M => -1.9);
               end if;
            end;
         end if;
      end loop;
   end Add_Bridge_Lanes;

   procedure Load_File (L : in out Layer; Path : String) is
      F : File_Type;
      Line_No : Natural := 0;
      type Feature is record
         Kind : Unbounded_String;
         P1, P2 : Real;
         Pts : LL_Vectors.Vector;
      end record;
      package Feature_Vectors is new Ada.Containers.Vectors (Positive, Feature);
      Features : Feature_Vectors.Vector;
      N_Bldg, N_Twy, N_Apron, N_Bridge : Natural := 0;
      Bridge_Ways : Way_Vectors.Vector;
   begin
      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            S : constant String := Get_Line (F);
            Pos : Natural := S'First;
            function Tok return String is
               B : Natural;
            begin
               while Pos <= S'Last and then S (Pos) = ' ' loop
                  Pos := Pos + 1;
               end loop;
               B := Pos;
               while Pos <= S'Last and then S (Pos) /= ' ' loop
                  Pos := Pos + 1;
               end loop;
               return S (B .. Pos - 1);
            end Tok;
            Ft : Feature;
         begin
            Line_No := Line_No + 1;
            if S'Length > 0 and then S (S'First) /= '#' then
               Ft.Kind := To_Unbounded_String (Tok);
               Ft.P1 := Real'Value (Tok);
               Ft.P2 := Real'Value (Tok);
               declare
                  N : constant Natural := Natural'Value (Tok);
               begin
                  for I in 1 .. N loop
                     declare
                        La : constant Real := Real'Value (Tok);
                        Lo : constant Real := Real'Value (Tok);
                     begin
                        Ft.Pts.Append ((La, Lo));
                     end;
                  end loop;
               end;
               Features.Append (Ft);
            end if;
         exception
            when Constraint_Error =>
               Put_Line (Path & ":" & Line_No'Image & ": bad line ignored");
         end;
      end loop;
      Close (F);

      --  spans first: bridge decks depend on them
      for Ft of Features loop
         if Ft.Kind = "CABLESTAYED" and then Natural (Ft.Pts.Length) = 2 then
            Spans.Append ((Ft.Pts (1), Ft.Pts (2), Ft.P1, Ft.P2));
            Add_Cable_Stayed (L, Spans.Last_Element);
         end if;
      end loop;
      for Ft of Features loop
         declare
            K : constant String := To_String (Ft.Kind);
         begin
            if Bridges_Only and then K in "BLDG" | "TWY" | "APRON" then
               null;
            elsif K = "BLDG" then
               Add_Building (L, Ft.Pts, Ft.P1, Ft.P2);
               N_Bldg := N_Bldg + 1;
            elsif K = "TWY" then
               Add_Ribbon (L, Ft.Pts, Ft.P1, 2.0);
               N_Twy := N_Twy + 1;
            elsif K = "APRON" then
               Add_Area (L, Ft.Pts, 3.0);
               N_Apron := N_Apron + 1;
            elsif K = "BRIDGE" then
               Add_Bridge (L, Ft.Pts, Ft.P1, Ft.P2 > 0.5);
               N_Bridge := N_Bridge + 1;
               Bridge_Ways.Append ((Ft.P2 > 0.5, Ft.Pts));
            end if;
         end;
      end loop;
      Add_Bridge_Lanes (L, Bridge_Ways);
      Put_Line ("Scenery: " & Simple_Name (Path) & ":" & N_Bldg'Image & " buildings," & N_Twy'Image
                & " taxiways," & N_Apron'Image & " aprons," & N_Bridge'Image & " bridge ways,"
                & Spans.Length'Image & " cable-stayed spans");
   end Load_File;

   Have_Origin : Boolean := False;

   --  Load one .osf file into the OSM layer (the first file sets the layer origin)
   procedure Load_One (Path : String) is
   begin
      if not Have_Origin then
         --  origin: first coordinate of the first file is good enough
         declare
            F : File_Type;
         begin
            Open (F, In_File, Path);
            while not End_Of_File (F) loop
               declare
                  S : constant String := Get_Line (F);
                  Sp : Natural := 0;
                  Fields : array (1 .. 6) of Natural := (others => 0);
                  C : Natural := 0;
               begin
                  if S'Length > 0 and then S (S'First) /= '#' then
                     for I in S'Range loop
                        if S (I) = ' ' then
                           C := C + 1;
                           exit when C > 6;
                           Fields (C) := I;
                        end if;
                     end loop;
                     Sp := Fields (6);
                     Set_Origin (OSM_Layer, Real'Value (S (Fields (4) + 1 .. Fields (5) - 1)),
                                 Real'Value (S (Fields (5) + 1 .. (if Sp = 0 then S'Last else Sp - 1))));
                     Have_Origin := True;
                     exit;
                  end if;
               end;
            end loop;
            Close (F);
         end;
      end if;
      Load_File (OSM_Layer, Path);
      OSM_Layer.Dirty := True;
   end Load_One;

   procedure Load_OSM_Dir (Dir : String) is
      Search : Search_Type;
      Ent    : Directory_Entry_Type;
   begin
      if not Exists (Dir) then
         return;
      end if;
      Start_Search (Search, Dir, "*.osf");
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Ent);
         Load_One (Full_Name (Ent));
      end loop;
      End_Search (Search);
   end Load_OSM_Dir;

   --  OSM-derived scenery is not shipped: it is fetched from Overpass on first use
   --  (tools/fetch_osm.py, in the background) and loaded as soon as it arrives.
   Fetch_Path : Unbounded_String;     --  file we are waiting for ("" = none)
   Fetch_Next : Ada.Calendar.Time := Ada.Calendar.Clock;

   ------------------------------------------------------------------
   --  Gladsaxesenderen: 220 m TV mast on Tinghøj, Gladsaxe (ground 49 m, top 267 m
   --  above sea level).  A 202 m guyed lattice mast in red and white bands with a
   --  17 m tube mast for the TV antennas on top, white strobes on the top and every 50 m.
   ------------------------------------------------------------------
   procedure Build_Gladsaxe (L : in out Layer) is
      Lat  : constant Real := 55.0 + 44.0 / 60.0 + 5.29 / 3600.0;
      Lon  : constant Real := 12.0 + 29.0 / 60.0 + 30.4 / 3600.0;
      Gnd  : constant Real := 47.0;          --  top at 267 m
      Lat_H : constant Real := 202.0;        --  lattice part
      Tube_H : constant Real := 18.0;
      Side : constant Real := 2.6;           --  triangular cross-section, side length
      R_Leg : constant Real := Side / Sqrt (3.0);
      Red   : constant Vec3 := (0.78, 0.16, 0.12);
      White : constant Vec3 := (0.90, 0.90, 0.88);
      Steel : constant Vec3 := (0.62, 0.63, 0.65);
      Guy   : constant Vec3 := (0.35, 0.35, 0.37);
      Bands : constant := 7;                 --  aviation marking
      Base : constant LatLon := (Lat, Lon);
      O    : Vec3;
      Up   : constant Vec3 := (0.0, 0.0, 1.0);
      function Leg (K : Natural; Z : Real) return Vec3 is
        (O + (R_Leg * Cos (Real (K) * 2.0 * Pi / 3.0 + Pi / 2.0),
              R_Leg * Sin (Real (K) * 2.0 * Pi / 3.0 + Pi / 2.0), Z));
      function Band_Color (Z : Real) return Vec3 is
        (if Natural (Real'Floor (Z / (Lat_H / Real (Bands)))) mod 2 = 0 then Red else White);
      procedure Line (A, B : Vec3; C : Vec3) is
      begin
         Vertex (L.Lines, A, Up, C);
         Vertex (L.Lines, B, Up, C);
      end Line;
      --  high-intensity white strobes (seen some 70 km away): kind 3, like aircraft lights, mode 8
      procedure Light (P : Vec3) is
      begin
         Vertex (L.Lights, P, (4.0, 3.0, 8.0), (0.95, 0.97, 1.0));
      end Light;
      Step : constant Real := 2.0;           --  lattice bay height
   begin
      Set_Origin (L, Lat, Lon);
      O := Local (L, Lat, Lon, Gnd);
      Structures.Add (Base);                 --  no OSM building at the foot of the mast
      --  legs: thin boxes per bay, coloured by band
      declare
         Z : Real := -4.0;
      begin
         while Z < Lat_H loop
            for K in 0 .. 2 loop
               Box (L.Objects, Leg (K, Z + Step / 2.0), (0.12, 0.12, Step / 2.0), Band_Color (Real'Max (Z, 0.0)));
            end loop;
            --  bracing: horizontals and zig-zag diagonals on the three faces
            for K in 0 .. 2 loop
               Line (Leg (K, Z + Step), Leg ((K + 1) mod 3, Z + Step), Band_Color (Real'Max (Z, 0.0)));
               Line (Leg (K, Z), Leg ((K + 1) mod 3, Z + Step), Band_Color (Real'Max (Z, 0.0)));
            end loop;
            Z := Z + Step;
         end loop;
      end;
      --  platform and tube mast with the antenna panels
      Box (L.Objects, O + (0.0, 0.0, Lat_H + 0.3), (2.2, 2.2, 0.3), Steel);
      Box (L.Objects, O + (0.0, 0.0, Lat_H + Tube_H / 2.0), (0.6, 0.6, Tube_H / 2.0), White);
      for K in 0 .. 3 loop
         declare
            A : constant Real := Real (K) * Pi / 2.0;
         begin
            Box (L.Objects, O + (0.75 * Cos (A), 0.75 * Sin (A), Lat_H + 9.0), (0.15, 0.15, 6.0), Steel);
         end;
      end loop;
      --  guy wires: three directions, four levels, anchored on two rings
      for K in 0 .. 2 loop
         declare
            A   : constant Real := Real (K) * 2.0 * Pi / 3.0 + Pi / 2.0;
            Dir : constant Vec3 := (Cos (A), Sin (A), 0.0);
         begin
            for Lv in 1 .. 4 loop
               declare
                  H      : constant Real := Lat_H * Real (Lv) / 4.0 - 4.0;
                  Radius : constant Real := (if Lv <= 2 then 95.0 else 150.0);
               begin
                  Line (Leg (K, H), O + Dir * Radius + (0.0, 0.0, 0.5), Guy);
               end;
            end loop;
            for Ring in 1 .. 2 loop
               Box (L.Objects, O + Dir * (if Ring = 1 then 95.0 else 150.0), (1.5, 1.5, 0.6), (0.6, 0.6, 0.58));
            end loop;
         end;
      end loop;
      --  obstruction lights: on the top and every 50 m down the mast (on each leg, facing out),
      --  all flashing together
      Light (O + (0.0, 0.0, Lat_H + Tube_H + 1.0));
      for Lv in 1 .. 4 loop
         for K in 0 .. 2 loop
            Light (Leg (K, 50.0 * Real (Lv)) + (Leg (K, 0.0) - O) * 0.4);
         end loop;
      end loop;
      L.Dirty := True;
   end Build_Gladsaxe;

   ------------------------------------------------------------------
   --  Aviation obstruction lights on tall buildings (the buildings themselves
   --  come from OSM).  Heights are above the ground; built the first time the
   --  camera comes near, so the elevation tiles are there.
   ------------------------------------------------------------------
   procedure Build_Beacons (L : in out Layer) is
      Red   : constant Vec3 := (1.0, 0.08, 0.04);
      White : constant Vec3 := (1.0, 1.0, 0.97);
      procedure Light (Lat, Lon, H : Real; Size, Kind, Mode : Real; Col : Vec3) is
      begin
         Vertex (L.Lights, Local (L, Lat, Lon, Terrain.Sample_Elevation (Lat, Lon) + H), (Size, Kind, Mode), Col);
      end Light;
      --  Turning Torso, Malmö (190 m): twisting tower about 25 m across
      TT_Lat : constant Real := 55.613284;
      TT_Lon : constant Real := 12.976328;
   begin
      Set_Origin (L, 55.68, 12.70);
      --  Herlev Hospital, bed tower (120 m): red flash on the roof every two seconds,
      --  seen 15 km and more away (kind 3, like the aircraft lights)
      Light (55.7314525, 12.4438756, 121.5, 2.5, 3.0, 9.0, Red);
      --  Turning Torso: white flash on top
      Light (TT_Lat, TT_Lon, 191.0, 2.5, 2.0, 3.0, White);
      --  steady red on all four sides, 20 m above and below the middle
      for Lv in 0 .. 1 loop
         for K in 0 .. 3 loop
            declare
               A  : constant Real := Real (K) * Pi / 2.0;
               Rd : constant Real := 14.0;
            begin
               Light (TT_Lat + Cos (A) * Rd / 110_540.0, TT_Lon + Sin (A) * Rd / (111_320.0 * Cos (TT_Lat * Deg)),
                      (if Lv = 0 then 75.0 else 115.0), 1.5, 1.0, 0.0, Red);
            end;
         end loop;
      end loop;
      L.Dirty := True;
   end Build_Beacons;

   procedure Load_Scenery (Data_Dir, Cache_Dir : String) is
      Region : constant String := Cache_Dir & "/scenery/oresund.osf";
   begin
      Build_Gladsaxe (Landmark_Layer);
      Load_OSM_Dir (Data_Dir & "/scenery");          --  hand-made scenery, if any
      Load_OSM_Dir (Cache_Dir & "/scenery");
      if not Exists (Region) then
         declare
            use GNAT.OS_Lib;
            Py : GNAT.OS_Lib.String_Access := Locate_Exec_On_Path ("python3");
            Args : Argument_List :=
              (new String'("tools/fetch_osm.py"), new String'("oresund"), new String'("--bridges-only"),
               new String'("--out"), new String'(Cache_Dir & "/scenery"));
            Pid : Process_Id;
         begin
            if Py = null or else not Is_Regular_File ("tools/fetch_osm.py") then
               Put_Line ("Scenery: Øresund Bridge data missing; run: python3 tools/fetch_osm.py --bridges-only");
            else
               Put_Line ("Scenery: fetching Øresund Bridge data from OpenStreetMap in the background");
               Pid := Non_Blocking_Spawn (Py.all, Args);
               if Pid /= Invalid_Pid then
                  Fetch_Path := To_Unbounded_String (Region);
               end if;
            end if;
            Free (Py);
            for A of Args loop
               Free (A);
            end loop;
         end;
      end if;
   end Load_Scenery;

   ------------------------------------------------------------------
   --  GL
   ------------------------------------------------------------------
   Lit_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_normal; layout(location=2) in vec3 a_color;" &
     ASCII.LF & "uniform mat4 u_vp; uniform mat4 u_model;" & ASCII.LF &
     "out vec3 v_normal; out vec3 v_color; out vec3 v_world;" & ASCII.LF &
     "void main() { vec4 w = u_model * vec4(a_pos, 1.0); v_world = w.xyz; v_normal = mat3(u_model) * a_normal;" &
     " v_color = a_color; gl_Position = u_vp * w; }";

   Lit_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec3 u_sun; uniform vec3 u_sun_color; uniform vec3 u_ambient; uniform vec3 u_tint;" & ASCII.LF &
     "uniform vec3 u_glow; uniform vec3 u_glow2;" & ASCII.LF &
     "in vec3 v_normal; in vec3 v_color; in vec3 v_world; out vec4 frag;" & ASCII.LF &
     "void main() { vec3 n = normalize(v_normal); if (!gl_FrontFacing) n = -n;" &
     " float d = max(dot(n, u_sun), 0.0);" &
     --  magenta marks parts painted in the per-object tint (airline tail colours);
     --  yellow: floodlit concrete (u_glow, the bridge pylons), cyan: street-lit concrete (u_glow2, the deck)
     " vec3 base = v_color; vec3 emit = vec3(0.0);" &
     " if (v_color.r > 0.99 && v_color.g < 0.01 && v_color.b > 0.99) base = u_tint;" &
     " else if (v_color.r > 0.99 && v_color.g > 0.99 && v_color.b < 0.01) { base = vec3(0.75, 0.75, 0.73);" &
     "   emit = base * u_glow * (0.75 + 0.25 * abs(n.z)); }" &
     " else if (v_color.r < 0.01 && v_color.g > 0.99 && v_color.b > 0.99) { base = vec3(0.72, 0.72, 0.70);" &
     "   emit = base * u_glow2; }" &
     " vec3 c = base * (u_ambient + land_light(v_world) + u_sun_color * d * 0.9);" &
     --  lights carry through the haze much further than lit surfaces
     " float dist = length(v_world);" &
     " float t = exp(-pow(dist / (u_fog_dist * 2.5), 1.6) * 3.0);" &
     " frag = vec4(apply_fog(c, dist) + emit * t, 1.0); }";

   Decal_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_uvk; layout(location=2) in vec3 a_info;" &
     ASCII.LF & "uniform mat4 u_vp; uniform mat4 u_model;" & ASCII.LF &
     "out vec3 v_uvk; flat out vec3 v_info; out vec3 v_world;" & ASCII.LF &
     "void main() { vec4 w = u_model * vec4(a_pos, 1.0); v_world = w.xyz; v_uvk = a_uvk; v_info = a_info;" &
     " gl_Position = u_vp * w; }";

   Decal_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec3 u_sun; uniform vec3 u_sun_color; uniform vec3 u_ambient;" & ASCII.LF &
     "in vec3 v_uvk; flat in vec3 v_info; in vec3 v_world; out vec4 frag;" & ASCII.LF &
     "float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }" & ASCII.LF &
     "float noise(vec2 p) { vec2 i = floor(p), f = fract(p); f = f*f*(3.0-2.0*f);" &
     " return mix(mix(hash(i), hash(i+vec2(1,0)), f.x), mix(hash(i+vec2(0,1)), hash(i+vec2(1,1)), f.x), f.y); }" &
     ASCII.LF &
     --  7-segment glyphs: 0-9, L, R(as P), C
     "const int GLYPH[13] = int[13](63, 6, 91, 79, 102, 109, 125, 7, 127, 111, 56, 115, 57);" & ASCII.LF &
     "bool glyph(vec2 p, int code) {" &
     "  if (code > 12 || p.x < 0.0 || p.x > 3.0 || p.y < 0.0 || p.y > 9.0) return false;" &
     "  int m = GLYPH[code]; float s = 0.9;" &
     "  bool hi = p.y > 4.5;" &
     "  if ((m & 1) != 0 && p.y > 9.0 - s) return true;" &
     "  if ((m & 8) != 0 && p.y < s) return true;" &
     "  if ((m & 64) != 0 && abs(p.y - 4.5) < s * 0.5) return true;" &
     "  if ((m & 2) != 0 && hi && p.x > 3.0 - s) return true;" &
     "  if ((m & 4) != 0 && !hi && p.x > 3.0 - s) return true;" &
     "  if ((m & 32) != 0 && hi && p.x < s) return true;" &
     "  if ((m & 16) != 0 && !hi && p.x < s) return true;" &
     "  return false; }" & ASCII.LF &
     "bool designator(vec2 p, int code) {" &       --  p: x across (m, 0 = centre), y along from start of band
     "  int num = code / 16; int suf = code - num * 16; if (num == 15) return false;" &
     "  float ny = (suf < 15) ? 12.0 : 0.0;" &
     "  if (suf < 15 && glyph(vec2(p.x + 1.5, p.y), suf)) return true;" &
     "  return glyph(vec2(p.x + 4.5, p.y - ny), num / 10) || glyph(vec2(p.x - 1.5, p.y - ny), num - (num / 10) * 10); }" &
     ASCII.LF &
     "void main() { int kind = int(v_uvk.z + 0.5); vec3 col; float m = 0.0;" &
     "  vec2 wp = v_world.xy;" &
     "  if (kind <= 1) {" &
     "    float L = v_info.x, W = v_info.y, hw = W * 0.5; float x = v_uvk.x * hw, v = v_uvk.y;" &
     "    float n = noise(vec2(x, v) * 0.15) * 0.5 + noise(vec2(x, v) * 1.3) * 0.5;" &
     "    if (kind == 1) { col = vec3(0.30, 0.36, 0.20) * (0.8 + 0.4 * n); } else {" &
     "      col = vec3(0.24, 0.24, 0.25) * (0.8 + 0.35 * n);" &
     "      bool atLe = v < L * 0.5; float d = atLe ? v : L - v; float xs = atLe ? x : -x;" &
     "      int code = int(v_info.z + 0.5); int c = atLe ? code / 1024 : code - (code / 1024) * 1024;" &
     "      if (abs(x) > hw - 1.8 && abs(x) < hw - 0.9 && W > 20.0) m = 1.0;" &
     "      if (d > 6.0 && d < 36.0 && abs(x) < hw - 3.0 && abs(x) > 1.5 && fract(abs(x) / 3.6) < 0.5) m = 1.0;" &
     "      if (designator(vec2(xs, d - 42.0), c)) m = 1.0;" &
     "      if (d > 90.0 && abs(x) < 0.45 && fract(v / 50.0) < 0.6) m = 1.0;" &
     "      if (L > 1200.0 && d > 400.0 && d < 445.0 && abs(x) > 6.0 && abs(x) < 16.0) m = 1.0;" &
     "      if (L > 1500.0 && d > 150.0 && d < 172.0 && abs(x) > 6.0 && abs(x) < 9.0) m = 1.0;" &
     "      if (L > 1800.0 && d > 600.0 && d < 622.0 && abs(x) > 6.0 && abs(x) < 9.0) m = 1.0;" &
     "      col = mix(col, vec3(0.82, 0.82, 0.80) * (0.9 + 0.1 * n), m * (0.85 + 0.15 * n)); }" &
     "  } else if (kind == 2) {" &
     "    float n = noise(wp * 0.2); col = vec3(0.27, 0.27, 0.28) * (0.85 + 0.3 * n);" &
     "    if (abs(v_uvk.x * v_info.y * 0.5) < 0.3) col = vec3(0.75, 0.62, 0.12);" &
     "  } else {" &
     "    float n = noise(wp * 0.25) * 0.6 + noise(wp * 2.0) * 0.4;" &
     "    col = vec3(0.47, 0.47, 0.45) * (0.85 + 0.3 * n);" &
     "    vec2 g = fract(wp / 7.5); if (min(g.x, g.y) < 0.012) col *= 0.8; }" &
     "  vec3 c = col * (u_ambient + land_light(v_world) + u_sun_color * max(u_sun.z, 0.0) * 0.9);" &
     "  frag = vec4(apply_fog(c, length(v_world)), 1.0); }";

   Light_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_size; layout(location=2) in vec3 a_color;" &
     ASCII.LF & "uniform mat4 u_vp; uniform mat4 u_model; uniform float u_night; uniform float u_time;" & ASCII.LF &
     "out vec3 v_color; out float v_fade;" & ASCII.LF &
     "void main() { vec4 w = u_model * vec4(a_pos, 1.0); float d = length(w.xyz);" &
     --  a_size.z: blink mode (integer part) and phase (fraction).
     --  0 steady, 1 slow on/off, 2 strobe (double flash), 3 anti-collision beacon (short red flash),
     --  4/5 rotating airport beacon white/green beam, 6 PAPI unit, 7 sequenced approach flasher,
     --  8 mast obstruction strobe, 9 slow red obstruction flash (0.5 Hz)
     " float mode = floor(a_size.z + 0.001); float ph = a_size.z - mode;" &
     " float f = fract(u_time * 0.8); float blink = 1.0; vec3 col = a_color;" &
     " vec2 to_cam = normalize(-w.xy + vec2(1e-4));" &
     " if (mode == 1.0) blink = step(0.5, fract(u_time * 0.75)) * 0.8 + 0.2;" &
     " else if (mode == 2.0) blink = max(step(f, 0.035), step(abs(f - 0.14), 0.02));" &
     " else if (mode == 3.0) blink = step(fract(u_time * 0.9 + 0.4), 0.14);" &
     " else if (mode == 4.0 || mode == 5.0) {" &
     "   float a = (u_time * 0.2 + ph + (mode == 5.0 ? 0.5 : 0.0)) * 6.2831853;" &
     "   blink = pow(max(dot(vec2(cos(a), sin(a)), to_cam), 0.0), 60.0) * 1.6 + 0.03; }" &
     " else if (mode == 6.0) {" &
     --  PAPI: a_color = (transition angle in degrees, approach direction x, y in the model frame)
     "   vec3 ad = mat3(u_model) * vec3(a_color.g, a_color.b, 0.0);" &
     "   float elev = degrees(asin(clamp(-w.z / max(d, 1.0), -1.0, 1.0)));" &
     "   col = elev > a_color.r ? vec3(1.0, 1.0, 0.95) : vec3(1.0, 0.08, 0.04);" &
     "   blink = smoothstep(0.80, 0.94, dot(normalize(ad.xy), to_cam)); }" &
     " else if (mode == 7.0) blink = step(fract(u_time * 2.0 - ph), 0.06) * 1.5;" &
     --  8: high-intensity white strobes on a tall mast, all levels together 40 times a minute, day and night
     " else if (mode == 8.0) blink = step(fract(u_time / 1.5), 0.07) * 1.8;" &
     --  9: red obstruction flash on a tall building, once every two seconds
     " else if (mode == 9.0) blink = step(fract(u_time * 0.5), 0.12) * 1.5;" &
     --  kind 3: aircraft lights, seen from far away at night
     " bool plane = a_size.y > 2.5;" &
     " float bright = plane ? max(u_night, 0.3) : max(u_night, step(1.5, a_size.y));" &
     " v_color = col * blink;" &
     " v_fade = clamp(1.0 - d / (plane ? 80000.0 : 25000.0), 0.0, 1.0) * mix(0.35, 1.0, bright)" &
     "   * (a_size.y < 0.75 ? u_night : 1.0);" &
     " gl_PointSize = clamp(a_size.x * 2500.0 / max(d, 1.0), plane ? 3.5 : 1.5, 9.0 + 40.0 * step(1.5, a_size.y))" &
     "   * mix(0.6, 1.0, bright);" &
     " gl_Position = u_vp * w; }";

   Light_FS : constant String :=
     "in vec3 v_color; in float v_fade; out vec4 frag;" & ASCII.LF &
     "void main() { vec2 p = gl_PointCoord * 2.0 - 1.0; float r = dot(p, p); if (r > 1.0) discard;" &
     " float a = exp(-r * 3.0) * v_fade; frag = vec4(v_color * a, a); }";

   procedure Init_GL is
   begin
      Lit_Prog := Shaders.Build (Lit_VS, Lit_FS, "a_pos,a_normal,a_color");
      Decal_Prog := Shaders.Build (Decal_VS, Decal_FS, "a_pos,a_uvk,a_info");
      Light_Prog := Shaders.Build (Light_VS, Light_FS, "a_pos,a_size,a_color");
      declare
         B : Builder;
         Orange : constant Vec3 := (0.95, 0.38, 0.05);
         White  : constant Vec3 := (0.92, 0.92, 0.90);
      begin
         for K in 0 .. 4 loop
            Shapes.Loft (B, ((0.72 * Real (K), 0.45 - 0.05 * Real (K), 0.45 - 0.05 * Real (K), 0.0),
                             (0.72 * Real (K + 1), 0.40 - 0.05 * Real (K), 0.40 - 0.05 * Real (K), 0.0)),
                         (if K mod 2 = 0 then Orange else White), 10);
         end loop;
         Upload (B, Sock_Mesh);
      end;
      Lit_Model_Loc := Shaders.Loc (Lit_Prog, "u_model");
      Lit_Tint_Loc := Shaders.Loc (Lit_Prog, "u_tint");
      Light_Model_Loc := Shaders.Loc (Light_Prog, "u_model");
      Light_Time_Loc := Shaders.Loc (Light_Prog, "u_time");
      GL_Ready := True;
   end Init_GL;

   procedure Upload_If_Dirty (L : in out Layer) is
   begin
      if L.Dirty and GL_Ready then
         Upload (L.Decals, L.M_Decals);
         Upload (L.Objects, L.M_Objects);
         Upload (L.Lines, L.M_Lines);
         Upload (L.Lights, L.M_Lights);
         Clear (L.Decals);
         Clear (L.Objects);
         Clear (L.Lines);
         Clear (L.Lights);
         L.Dirty := False;
      end if;
   end Upload_If_Dirty;

   Have_Runways : Boolean := False;
   Runway_Busy  : Boolean := False;

   procedure Update (Cam_Lat, Cam_Lon : Real) is
   begin
      if not Have_Runways then
         Build_Runways (Runway_Layer, Cam_Lat, Cam_Lon);     --  first time: synchronous
         Have_Runways := True;
      elsif Runway_Busy then
         if Runway_Done.Is_Set then
            --  swap in the new layer (builders hold packed arrays, so this is cheap)
            Runway_Done.Reset;
            Runway_Busy := False;
            Clear (Runway_Layer.Decals);
            Clear (Runway_Layer.Lights);
            Runway_Layer.Origin_Lat := Pending_Runways.Origin_Lat;
            Runway_Layer.Origin_Lon := Pending_Runways.Origin_Lon;
            Runway_Layer.Origin := Pending_Runways.Origin;
            Runway_Layer.To_ENU := Pending_Runways.To_ENU;
            Clear (Runway_Layer.Objects);
            Runway_Layer.Decals.Packed := Pending_Runways.Decals.Packed;
            Runway_Layer.Lights.Packed := Pending_Runways.Lights.Packed;
            Runway_Layer.Objects.Packed := Pending_Runways.Objects.Packed;
            Pending_Runways.Decals.Packed := null;
            Pending_Runways.Lights.Packed := null;
            Pending_Runways.Objects.Packed := null;
            Runway_Layer.Socks := Pending_Runways.Socks;
            Runway_Layer.Dirty := True;
         end if;
      elsif Geo.Distance (Cam_Lat, Cam_Lon, Runway_Layer.Origin_Lat, Runway_Layer.Origin_Lon)
          > Runway_Radius * 0.5
        or else Activity."/=" (Activity.Levels (Activity.Details), Built_Details)
      then
         Runway_Busy := True;
         Runway_Builder.Build (Cam_Lat, Cam_Lon);
      end if;
      --  waiting for the background OSM fetch: look for the file every 2 s
      if Length (Fetch_Path) > 0 and then Ada.Calendar.">" (Ada.Calendar.Clock, Fetch_Next) then
         Fetch_Next := Ada.Calendar."+" (Ada.Calendar.Clock, 2.0);
         if Exists (To_String (Fetch_Path)) then
            Load_One (To_String (Fetch_Path));
            Put_Line ("Scenery: loaded " & To_String (Fetch_Path));
            Fetch_Path := Null_Unbounded_String;
         end if;
      end if;
      Upload_If_Dirty (Runway_Layer);
      if OSM_Layer.Dirty and GL_Ready then
         for C in Activity.Bridge_Colour loop
            Upload (Pylon_B (C), Pylon_M (C));
            Clear (Pylon_B (C));
         end loop;
         for K in Advent_Index loop
            Upload (Advent_B (K), Advent_M (K));
            Clear (Advent_B (K));
         end loop;
      end if;
      Upload_If_Dirty (OSM_Layer);
      Upload_If_Dirty (Landmark_Layer);
      if not Beacons_Built and then Geo.Distance (Cam_Lat, Cam_Lon, 55.68, 12.70) < 80_000.0 then
         Build_Beacons (Beacon_Layer);
         Beacons_Built := True;
      end if;
      Upload_If_Dirty (Beacon_Layer);
   end Update;

   procedure Set_Common (Prog : GLuint) is
      F : Render_Ctx.Frame_State renames Render_Ctx.Frame;
   begin
      Use_Program (Prog);
      Shaders.Set (Prog, "u_vp", F.VP);
      Shaders.Set (Prog, "u_sun", Float (F.Sun_Dir.X), Float (F.Sun_Dir.Y), Float (F.Sun_Dir.Z));
      Shaders.Set (Prog, "u_sun_color", Float (F.Sun_Color.X), Float (F.Sun_Color.Y), Float (F.Sun_Color.Z));
      Shaders.Set (Prog, "u_ambient", Float (F.Ambient.X), Float (F.Ambient.Y), Float (F.Ambient.Z));
      Shaders.Set (Prog, "u_fog_color", Float (F.Fog_Color.X), Float (F.Fog_Color.Y), Float (F.Fog_Color.Z));
      Shaders.Set (Prog, "u_fog_dist", Float (F.Fog_Dist));
      Shaders.Set_Landing_Light (Prog);
   end Set_Common;

   function Model_Of (L : Layer) return Mat4 is (Render_Ctx.Model (L.Origin, Transpose (L.To_ENU)));

   --  wind socks point downwind, hang down in calm air and fill out at 15 kt
   procedure Draw_Socks is
      L   : Layer renames Runway_Layer;
      To_ECEF : constant Mat3 := Transpose (L.To_ENU);
      Cam : constant Vec3 := Render_Ctx.Frame.Cam_ECEF;
      T   : constant Real := Render_Ctx.Frame.Time_S;
      Kt  : constant Real := Real'Min (Wind_Kt, 25.0);
      I   : Natural := 0;
   begin
      for P of L.Socks loop
         I := I + 1;
         declare
            Pos : constant Vec3 := L.Origin + To_ECEF * P;
         begin
            if Length (Pos - Cam) < 4_000.0 then
               declare
                  Ph    : constant Real := Real (I) * 1.7;
                  Gusty : constant Real := Real'Max (0.0, Gust_Kt - Wind_Kt);
                  Sway  : constant Real := (0.05 + 0.01 * Gusty) * Sin (T * 1.9 + Ph) + 0.03 * Sin (T * 4.3 + Ph);
                  Psi   : constant Real := (Wind_From_Deg + 180.0) * Ada.Numerics.Pi / 180.0 + Sway;
                  Droop : constant Real := (1.0 - Real'Min (Kt, 15.0) / 15.0) * 1.35
                    + 0.04 * Sin (T * 2.7 + Ph) * Real'Min (Kt, 10.0) / 10.0;
                  X : constant Vec3 := (Sin (Psi) * Cos (Droop), Cos (Psi) * Cos (Droop), -Sin (Droop));
                  Y : constant Vec3 := Normalize (Cross ((0.0, 0.0, 1.0), X));
                  Z : constant Vec3 := Cross (X, Y);
                  M : constant Mat3 := ((X.X, Y.X, Z.X), (X.Y, Y.Y, Z.Y), (X.Z, Y.Z, Z.Z));
               begin
                  Shaders.Set (Lit_Model_Loc, Render_Ctx.Model (Pos, To_ECEF * M));
                  Draw (Sock_Mesh);
               end;
            end if;
         end;
      end loop;
   end Draw_Socks;

   procedure Draw is
   begin
      --  ground decals: pulled toward the camera in depth so they win over terrain
      Set_Common (Decal_Prog);
      Enable (GL_POLYGON_OFFSET_FILL);
      Polygon_Offset (-2.0, -8.0);
      for L of Layer_Ptrs'(OSM_Layer'Access, Runway_Layer'Access, Landmark_Layer'Access, Beacon_Layer'Access) loop
         Shaders.Set (Decal_Prog, "u_model", Model_Of (L.all));
         Draw (L.M_Decals);
      end loop;
      Disable (GL_POLYGON_OFFSET_FILL);

      Set_Common (Lit_Prog);
      --  night lighting of the Øresund Bridge: floodlit pylons (white, blue or red), street-lit deck
      declare
         N : constant Real := Night_Factor;
         P : constant Vec3 :=
           (case Activity.Bridge_Light is
               when Activity.White => (1.0, 0.93, 0.80) * 0.9,
               when Activity.Blue  => (0.12, 0.35, 1.0) * 0.95,
               when Activity.Red   => (1.0, 0.10, 0.08) * 0.95) * N;
      begin
         Shaders.Set (Lit_Prog, "u_glow", Float (P.X), Float (P.Y), Float (P.Z));
         Shaders.Set (Lit_Prog, "u_glow2", Float (0.30 * N), Float (0.25 * N), Float (0.17 * N));
      end;
      for L of Layer_Ptrs'(OSM_Layer'Access, Runway_Layer'Access, Landmark_Layer'Access, Beacon_Layer'Access) loop
         Shaders.Set (Lit_Prog, "u_model", Model_Of (L.all));
         Draw (L.M_Objects);
         Draw (L.M_Lines, GL_LINES);
      end loop;
      Shaders.Set (Lit_Prog, "u_glow", 0.0, 0.0, 0.0);
      Shaders.Set (Lit_Prog, "u_glow2", 0.0, 0.0, 0.0);
      Draw_Socks;
   end Draw;

   procedure Begin_Lit (Model : Mat4) is
   begin
      Set_Common (Lit_Prog);
      Shaders.Set (Lit_Prog, "u_model", Model);
      Shaders.Set (Lit_Prog, "u_tint", 0.9, 0.9, 0.92);
   end Begin_Lit;

   procedure Set_Lit_Model (Model : Mat4) is
   begin
      Shaders.Set (Lit_Model_Loc, Model);
   end Set_Lit_Model;

   procedure Set_Tint (C : Vec3) is
   begin
      Shaders.Set (Lit_Tint_Loc, Float (C.X), Float (C.Y), Float (C.Z));
   end Set_Tint;

   procedure Set_Light_Model (Model : Mat4; Time_Offset : Real) is
   begin
      Shaders.Set (Light_Model_Loc, Model);
      Shaders.Set (Light_Time_Loc, Float (Render_Ctx.Frame.Time_S + Time_Offset));
   end Set_Light_Model;

   procedure Begin_Lights (Model : Mat4) is
   begin
      Use_Program (Light_Prog);
      Shaders.Set (Light_Prog, "u_vp", Render_Ctx.Frame.VP);
      Shaders.Set (Light_Prog, "u_night", Float (Night_Factor));
      Shaders.Set (Light_Prog, "u_time", Float (Render_Ctx.Frame.Time_S));
      Shaders.Set (Light_Prog, "u_model", Model);
      Enable (GL_PROGRAM_POINT_SIZE);
      Enable (GL_BLEND);
      Blend_Func (GL_ONE, GL_ONE);
      Depth_Mask (GL_FALSE);
   end Begin_Lights;

   procedure Begin_Decal (Model : Mat4) is
   begin
      Set_Common (Decal_Prog);
      Shaders.Set (Decal_Prog, "u_model", Model);
      Enable (GL_POLYGON_OFFSET_FILL);
      Polygon_Offset (-2.0, -8.0);
   end Begin_Decal;

   procedure End_Decal is
   begin
      Disable (GL_POLYGON_OFFSET_FILL);
   end End_Decal;

   procedure End_Lights is
   begin
      Depth_Mask (GL_TRUE);
      Disable (GL_BLEND);
   end End_Lights;

   procedure Draw_Lights is
   begin
      Use_Program (Light_Prog);
      Shaders.Set (Light_Prog, "u_vp", Render_Ctx.Frame.VP);
      Shaders.Set (Light_Prog, "u_night", Float (Night_Factor));
      Shaders.Set (Light_Prog, "u_time", Float (Render_Ctx.Frame.Time_S));
      Enable (GL_PROGRAM_POINT_SIZE);
      Enable (GL_BLEND);
      Blend_Func (GL_ONE, GL_ONE);
      Depth_Mask (GL_FALSE);
      for L of Layer_Ptrs'(OSM_Layer'Access, Runway_Layer'Access, Landmark_Layer'Access, Beacon_Layer'Access) loop
         Shaders.Set (Light_Prog, "u_model", Model_Of (L.all));
         Draw (L.M_Lights, GL_POINTS);
      end loop;
      Shaders.Set (Light_Prog, "u_model", Model_Of (OSM_Layer));
      Draw (Pylon_M (Activity.Bridge_Light), GL_POINTS);
      --  advent candles (Advent_Candles already applies the 15:00 - 08:00 burning time)
      if Advent_Lit > 0 then
         Shaders.Set (Light_Prog, "u_model", Model_Of (OSM_Layer));
         for K in 1 .. Advent_Index (Natural'Min (Advent_Lit, 4)) loop
            Draw (Advent_M (K), GL_POINTS);
         end loop;
      end if;
      Depth_Mask (GL_TRUE);
      Disable (GL_BLEND);
   end Draw_Lights;

   --  days since 2000-01-01 for a civil date (H. Hinnant's algorithm)
   function Days_From_Civil (Y0, M, D : Integer) return Integer is
      Y   : constant Integer := (if M <= 2 then Y0 - 1 else Y0);
      Era : constant Integer := (if Y >= 0 then Y else Y - 399) / 400;
      Yoe : constant Integer := Y - Era * 400;
      Doy : constant Integer := (153 * (if M > 2 then M - 3 else M + 9) + 2) / 5 + D - 1;
      Doe : constant Integer := Yoe * 365 + Yoe / 4 - Yoe / 100 + Doy;
   begin
      return Era * 146_097 + Doe - 719_468 - 10_957;
   end Days_From_Civil;

   procedure Civil_From_Days (Days : Integer; Y, M, D : out Integer) is
      Z   : constant Integer := Days + 10_957 + 719_468;
      Era : constant Integer := (if Z >= 0 then Z else Z - 146_096) / 146_097;
      Doe : constant Integer := Z - Era * 146_097;
      Yoe : constant Integer := (Doe - Doe / 1460 + Doe / 36_524 - Doe / 146_096) / 365;
      Doy : constant Integer := Doe - (365 * Yoe + Yoe / 4 - Yoe / 100);
      Mp  : constant Integer := (5 * Doy + 2) / 153;
   begin
      D := Doy - (153 * Mp + 2) / 5 + 1;
      M := (if Mp < 10 then Mp + 3 else Mp - 9);
      Y := Yoe + Era * 400 + (if M <= 2 then 1 else 0);
   end Civil_From_Days;

   function Advent_Candles (Seconds_J2000 : Real) return Natural is
      --  local (Danish/Swedish winter) time: UTC+1; J2000 epoch is 2000-01-01 12:00 UTC
      Local_S : constant Real := Seconds_J2000 + 43_200.0 + 3_600.0;
      Day  : constant Integer := Integer (Real'Floor (Local_S / 86_400.0));
      Hour : constant Real := (Local_S - Real (Day) * 86_400.0) / 3_600.0;
      --  the lights burn 15:00 .. 08:00; a night belongs to the day it started
      Eve  : Integer;
      Y, M, D : Integer;
   begin
      if Hour >= 15.0 then
         Eve := Day;
      elsif Hour < 8.0 then
         Eve := Day - 1;
      else
         return 0;                               --  daytime: off
      end if;
      Civil_From_Days (Eve, Y, M, D);
      if M = 1 and then D = 1 then
         return 4;                               --  all four stay on until 1 January
      end if;
      declare
         Dec24 : constant Integer := Days_From_Civil (Y, 12, 24);
         --  day 1 (2000-01-02) was a Sunday
         Adv4  : constant Integer := Dec24 - (Dec24 - 1) mod 7;   --  last Sunday on or before 24 Dec
         Adv1  : constant Integer := Adv4 - 21;
      begin
         if Eve < Adv1 then
            return 0;
         end if;
         return Natural'Min (4, (Eve - Adv1) / 7 + 1);
      end;
   end Advent_Candles;

   procedure Set_Date (Seconds_J2000 : Real) is
   begin
      Advent_Lit := Advent_Candles (Seconds_J2000);
   end Set_Date;
end Scenery;
