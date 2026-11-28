-- ***************************************************************************
--                   Ada Flight Simulator - Vector_Tiles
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

with Ada.Real_Time;
with Ada.Containers.Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Unchecked_Deallocation;
with Ada.Directories;
with Ada.Strings.Fixed;      use Ada.Strings.Fixed;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Containers;         use type Ada.Containers.Count_Type;
with Interfaces.C;           use type Interfaces.C.unsigned; use type Interfaces.C.C_float;
with System;
with GL;                     use GL;
with Shaders;
with Meshes;                 use Meshes;
with Render_Ctx;
with Scenery;
with Terrain;
with Geo;                    use Geo;
with Net;
with Image_IO;               use Image_IO;
with MVT;                    use MVT;
with Triangulate;            use Triangulate;
with Movers;
with Activity;

package body Vector_Tiles is

   Zoom     : constant := 14;
   Max_Trees : constant := 16_000;      --  per tile

   Cache    : Unbounded_String := To_Unbounded_String ("cache");
   Template : Unbounded_String;          --  tile URL with {z}/{x}/{y}

   function Img (I : Integer) return String is (Trim (Integer'Image (I), Ada.Strings.Left));
   type Index_Triple is array (1 .. 3) of Positive;

   ------------------------------------------------------------------
   --  CPU-side tile data produced by the workers
   ------------------------------------------------------------------
   package Float_Vectors renames Meshes.Float_Vectors;

   --  a road piece for the moving cars (tile-local points, every <= 25 m, on the ground)
   type Road_Piece is record
      Speed_Kmh, Spacing_M : Real;
      Oneway   : Integer;              --  1 forward only, -1 backward only, 0 both ways
      Big      : Boolean;              --  motorway / trunk: a second (overtaking) lane
      Pts      : Movers.Point_Vectors.Vector;
   end record;
   package Road_Vectors is new Ada.Containers.Vectors (Positive, Road_Piece);

   type Tile_Data is record
      Id        : Tile_Id;
      Center    : Vec3;            --  ECEF
      To_ENU    : Mat3;
      Buildings, Water, Decals, Lights : Builder;
      Conifers, Broadleaf : Float_Vectors.Vector;   --  instances: x y z height
      Conifer_P, Broad_P  : Meshes.Float_Array_Access;   --  packed copies (worker)
      Roads     : Road_Vectors.Vector;
   end record;
   type Tile_Data_Access is access Tile_Data;
   procedure Free is new Ada.Unchecked_Deallocation (Tile_Data, Tile_Data_Access);
   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   function Hash01 (A, B : Real) return Real is
      X : constant Real := Sin (A * 12.9898 + B * 78.233) * 43_758.5453;
   begin
      return X - Real'Floor (X);
   end Hash01;

   --  "#rrggbb" -> colour, or the fallback
   function Parse_Colour (S : String; Fallback : Vec3) return Vec3 is
      function Hex (C : Character) return Natural is
        (case C is
            when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
            when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
            when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
            when others => 0);
   begin
      if S'Length = 7 and then S (S'First) = '#' then
         return (Real (Hex (S (S'First + 1)) * 16 + Hex (S (S'First + 2))) / 255.0,
                 Real (Hex (S (S'First + 3)) * 16 + Hex (S (S'First + 4))) / 255.0,
                 Real (Hex (S (S'First + 5)) * 16 + Hex (S (S'First + 6))) / 255.0);
      end if;
      return Fallback;
   end Parse_Colour;

   function Pack (C : Vec3) return Real is
     (Real (Integer (Clamp (C.X, 0.0, 1.0) * 255.0)) * 65_536.0
      + Real (Integer (Clamp (C.Y, 0.0, 1.0) * 255.0)) * 256.0
      + Real (Integer (Clamp (C.Z, 0.0, 1.0) * 255.0)));

   function Tile_URL (T : Tile_Id) return String is
      S : Unbounded_String := Template;
      procedure Sub (Key, Val : String) is
         P : constant Natural := Index (S, Key);
      begin
         if P > 0 then
            Replace_Slice (S, P, P + Key'Length - 1, Val);
         end if;
      end Sub;
   begin
      Sub ("{z}", Img (T.Z));
      Sub ("{x}", Img (T.X));
      Sub ("{y}", Img (T.Y));
      return To_String (S);
   end Tile_URL;

   function Tile_Path (T : Tile_Id) return String is
     (To_String (Cache) & "/vt/" & Img (T.Z) & "/" & Img (T.X) & "/" & Img (T.Y) & ".pbf");

   ------------------------------------------------------------------
   --  Building one tile (worker task)
   ------------------------------------------------------------------
   function Build (Id : Tile_Id; HC : in out Terrain.Height_Cache) return Tile_Data_Access is
      R : constant Tile_Data_Access := new Tile_Data;
      Lat_C, Lon_C : Real;
      Width_M : Real;
      Data : Byte_Array_Access;

      procedure LatLon (Px, Py, Extent : Real; Lat, Lon : out Real) is
      begin
         Tile_To_LatLon (Real (Id.X) + Px / Extent, Real (Id.Y) + Py / Extent, Zoom, Lat, Lon);
      end LatLon;

      function Local (Lat, Lon, H : Real) return Vec3 is
        (R.To_ENU * (To_ECEF ((Lat, Lon, H)) - R.Center));

      function Ground (Lat, Lon : Real) return Real is (Terrain.Mesh_Height (HC, Lat, Lon));

      function Inside_Tile (P : Point2; E : Real) return Boolean is
        (P.X >= 0.0 and then P.X < E and then P.Y >= 0.0 and then P.Y < E);

      --  convert a ring in tile units to local ENU x/y (for triangulation)
      function To_XY (Ring : Point_Vectors.Vector; E : Real) return Point_Vectors.Vector is
         V : Point_Vectors.Vector;
      begin
         for P of Ring loop
            declare
               Lat, Lon : Real;
               L : Vec3;
            begin
               LatLon (P.X, P.Y, E, Lat, Lon);
               L := Local (Lat, Lon, 0.0);
               V.Append ((L.X, L.Y));
            end;
         end loop;
         return V;
      end To_XY;

      ---------------------------------------------------------------
      procedure Add_Building (F : Feature; P : Poly) is
         E : constant Real := F.Extent;
         Cx, Cy : Real := 0.0;
      begin
         for Q of P.Outer loop
            Cx := Cx + Q.X;
            Cy := Cy + Q.Y;
         end loop;
         Cx := Cx / Real (P.Outer.Length);
         Cy := Cy / Real (P.Outer.Length);
         if not Inside_Tile ((Cx, Cy), E) then
            return;              --  owned by the neighbouring tile
         end if;
         declare
            C_Lat, C_Lon : Real;
         begin
            Tile_To_LatLon (Real (Id.X) + Cx / E, Real (Id.Y) + Cy / E, Zoom, C_Lat, C_Lon);
            if Scenery.Hand_Modelled (C_Lat, C_Lon) then
               return;           --  e.g. the Øresund Bridge pylons: our own model is drawn there
            end if;
         end;
         declare
            Lat, Lon : Real;
            H     : constant Real := Clamp (Get_Num (F, "render_height", 8.0), 2.5, 900.0);
            Min_H : constant Real := Clamp (Get_Num (F, "render_min_height", 0.0), 0.0, H - 0.5);
            Base  : Real;
            Hs    : constant Real := Hash01 (Cx + Real (Id.X), Cy + Real (Id.Y));
            Default_Wall : constant Vec3 :=
              (if H > 50.0 then (0.62 + 0.1 * Hs, 0.66 + 0.1 * Hs, 0.72 + 0.1 * Hs)
               elsif Hs < 0.3 then (0.78, 0.72, 0.62)
               elsif Hs < 0.55 then (0.70, 0.50, 0.40)
               elsif Hs < 0.8 then (0.82, 0.80, 0.76)
               else (0.64, 0.62, 0.60));
            Wall  : constant Vec3 := Parse_Colour (Get (F, "colour"), Default_Wall) * 0.85 + Default_Wall * 0.15;
            Roof  : constant Vec3 :=
              (if H < 14.0 and Hs < 0.45 then (0.50, 0.24, 0.18) else Wall * 0.62);
            Wall_P : constant Real := Pack (Wall);
            Roof_P : constant Real := Pack (Roof);
            Up    : constant Vec3 := (0.0, 0.0, 1.0);

            procedure Walls (Ring : Point_Vectors.Vector; Want_CCW : Boolean) is
               N   : constant Natural := Natural (Ring.Length);
               Bot, Top : array (1 .. N) of Vec3;
               Flip : Boolean;
               U   : Real := 0.0;
            begin
               for I in 1 .. N loop
                  declare
                     La, Lo : Real;
                  begin
                     LatLon (Ring (I).X, Ring (I).Y, E, La, Lo);
                     Bot (I) := Local (La, Lo, Base + Min_H - (if Min_H > 0.0 then 0.0 else 3.0));
                     Top (I) := Local (La, Lo, Base + H);
                  end;
               end loop;
               declare
                  A : Real := 0.0;
               begin
                  for I in 1 .. N loop
                     A := A + (Top (if I = 1 then N else I - 1).X * Top (I).Y - Top (I).X * Top (if I = 1 then N else I - 1).Y);
                  end loop;
                  Flip := (A > 0.0) /= Want_CCW;
               end;
               for K in 1 .. N loop
                  declare
                     I  : constant Positive := (if Flip then N - K + 1 else K);
                     J  : constant Positive := (if Flip then (if I = 1 then N else I - 1) else (if I = N then 1 else I + 1));
                     D  : constant Vec3 := Top (J) - Top (I);
                     Len : constant Real := Length (D);
                     Nrm : constant Vec3 := Normalize (Cross (D, Up));
                     V0 : constant Real := (if Min_H > 0.0 then Min_H else -3.0);
                  begin
                     if Len > 0.01 then
                        Vertex (R.Buildings, Bot (I), Nrm, (U, V0, Wall_P));
                        Vertex (R.Buildings, Bot (J), Nrm, (U + Len, V0, Wall_P));
                        Vertex (R.Buildings, Top (J), Nrm, (U + Len, H, Wall_P));
                        Vertex (R.Buildings, Bot (I), Nrm, (U, V0, Wall_P));
                        Vertex (R.Buildings, Top (J), Nrm, (U + Len, H, Wall_P));
                        Vertex (R.Buildings, Top (I), Nrm, (U, H, Wall_P));
                        U := U + Len;
                     end if;
                  end;
               end loop;
            end Walls;
         begin
            LatLon (Cx, Cy, E, Lat, Lon);
            Base := Ground (Lat, Lon);
            Walls (P.Outer, True);
            for Hole of P.Holes loop
               if Natural (Hole.Length) >= 3 then
                  Walls (Hole, False);     --  courtyard walls face into the courtyard
               end if;
            end loop;
            --  roof
            declare
               Holes_XY : Ring_Vectors.Vector;
               Pts  : Point_Vectors.Vector;
               Tris : Tri_Vectors.Vector;
               Z    : constant Real := Local (Lat, Lon, Base + H).Z;
            begin
               for Hole of P.Holes loop
                  if Natural (Hole.Length) >= 3 then
                     Holes_XY.Append (To_XY (Hole, E));
                  end if;
               end loop;
               Run_With_Holes (To_XY (P.Outer, E), Holes_XY, Pts, Tris);
               for T of Tris loop
                  for Idx of Index_Triple'(T.A, T.B, T.C) loop
                     Vertex (R.Buildings, (Pts (Idx).X, Pts (Idx).Y, Z), Up, (-1.0, H, Roof_P));
                  end loop;
               end loop;
            end;
         end;
      end Add_Building;

      ---------------------------------------------------------------
      --  point-in-polygon (even-odd over outer ring and holes)
      function Inside (P : Poly; X, Y : Real) return Boolean is
         In_Poly : Boolean := False;
         procedure Test (Ring : Point_Vectors.Vector) is
            J : Positive := Ring.Last_Index;
         begin
            for I in Ring.First_Index .. Ring.Last_Index loop
               if (Ring (I).Y > Y) /= (Ring (J).Y > Y)
                 and then X < (Ring (J).X - Ring (I).X) * (Y - Ring (I).Y) / (Ring (J).Y - Ring (I).Y) + Ring (I).X
               then
                  In_Poly := not In_Poly;
               end if;
               J := I;
            end loop;
         end Test;
      begin
         Test (P.Outer);
         for H of P.Holes loop
            Test (H);
         end loop;
         return In_Poly;
      end Inside;

      procedure Add_Forest (F : Feature; P : Poly) is
         E : constant Real := F.Extent;
         Spacing_M : constant Real := 13.0;
         Step : constant Real := Spacing_M / (Width_M / E);       --  in tile units
         Min_X, Min_Y : Real := Real'Last;
         Max_X, Max_Y : Real := Real'First;
      begin
         for Q of P.Outer loop
            Min_X := Real'Min (Min_X, Q.X); Max_X := Real'Max (Max_X, Q.X);
            Min_Y := Real'Min (Min_Y, Q.Y); Max_Y := Real'Max (Max_Y, Q.Y);
         end loop;
         Min_X := Real'Max (Min_X, 0.0); Min_Y := Real'Max (Min_Y, 0.0);
         Max_X := Real'Min (Max_X, E - 0.01); Max_Y := Real'Min (Max_Y, E - 0.01);
         declare
            Y : Real := Real'Floor (Min_Y / Step) * Step;
         begin
            while Y <= Max_Y loop
               declare
                  X : Real := Real'Floor (Min_X / Step) * Step;
               begin
                  while X <= Max_X loop
                     declare
                        --  jitter on a global grid so neighbouring tiles agree
                        Gx : constant Real := Real (Id.X) * E + X;
                        Gy : constant Real := Real (Id.Y) * E + Y;
                        Jx : constant Real := X + (Hash01 (Gx, Gy) - 0.5) * Step * 0.9;
                        Jy : constant Real := Y + (Hash01 (Gy, Gx + 7.0) - 0.5) * Step * 0.9;
                     begin
                        if Natural (R.Conifers.Length + R.Broadleaf.Length) / 4 < Max_Trees
                          and then Jx >= 0.0 and then Jx < E and then Jy >= 0.0 and then Jy < E
                          and then Inside (P, Jx, Jy)
                        then
                           declare
                              Lat, Lon : Real;
                              L : Vec3;
                              Hr : constant Real := Hash01 (Gx * 1.7, Gy * 0.3);
                              Height : constant Real := 9.0 + 14.0 * Hr;
                              Conifer : constant Boolean := Hash01 (Gx * 0.11, Gy * 0.13) < 0.55;
                              procedure Add (V : in out Float_Vectors.Vector) is
                              begin
                                 V.Append (Float (L.X));
                                 V.Append (Float (L.Y));
                                 V.Append (Float (L.Z));
                                 V.Append (Float (Height));
                              end Add;
                           begin
                              LatLon (Jx, Jy, E, Lat, Lon);
                              L := Local (Lat, Lon, Ground (Lat, Lon));
                              if Conifer then
                                 Add (R.Conifers);
                              else
                                 Add (R.Broadleaf);
                              end if;
                           end;
                        end if;
                     end;
                     X := X + Step;
                  end loop;
               end;
               Y := Y + Step;
            end loop;
         end;
      end Add_Forest;

      ---------------------------------------------------------------
      procedure Add_Water (F : Feature; P : Poly) is
         E : constant Real := F.Extent;
         Ocean : constant Boolean := Get (F, "class") = "ocean";
         Level : Real := Real'Last;
         Holes_XY : Ring_Vectors.Vector;
         Pts  : Point_Vectors.Vector;
         Tris : Tri_Vectors.Vector;
      begin
         if Ocean then
            Level := 0.05;
         else
            --  lakes: flat surface just above the lowest shore point
            for Q of P.Outer loop
               declare
                  La, Lo : Real;
               begin
                  LatLon (Q.X, Q.Y, E, La, Lo);
                  Level := Real'Min (Level, Ground (La, Lo));
               end;
            end loop;
            Level := Level + 0.25;
         end if;
         for H of P.Holes loop
            if Natural (H.Length) >= 3 then
               Holes_XY.Append (To_XY (H, E));
            end if;
         end loop;
         Run_With_Holes (To_XY (P.Outer, E), Holes_XY, Pts, Tris);
         declare
            Z : constant Real := Local (Lat_C, Lon_C, Level).Z;
            M_E : constant Real := 111_320.0 * Cos (Lat_C * Deg);
         begin
            for T of Tris loop
               for Idx of Index_Triple'(T.A, T.B, T.C) loop
                  declare
                     X : constant Real := Pts (Idx).X;
                     Y : constant Real := Pts (Idx).Y;
                     --  world-fixed wave coordinates, wrapped at 4096 m (the waves tile seamlessly)
                     Wx : constant Real := Lon_C * M_E + X;
                     Wy : constant Real := Lat_C * 110_540.0 + Y;
                     --  curvature: the local plane drops away from the tile centre
                     Zc : constant Real := Z - (X * X + Y * Y) / (2.0 * 6_371_000.0);
                  begin
                     Vertex (R.Water, (X, Y, Zc), (0.0, 0.0, 1.0),
                             (Wx - 4096.0 * Real'Floor (Wx / 4096.0), Wy - 4096.0 * Real'Floor (Wy / 4096.0), 0.0));
                  end;
               end loop;
            end loop;
         end;
      end Add_Water;

      ---------------------------------------------------------------
      procedure Add_Apron (F : Feature; P : Poly) is
         E : constant Real := F.Extent;
         Holes_XY : Ring_Vectors.Vector;
         Pts  : Point_Vectors.Vector;
         Tris : Tri_Vectors.Vector;
         Outer_LL : Point_Vectors.Vector;
      begin
         for H of P.Holes loop
            Holes_XY.Append (To_XY (H, E));
         end loop;
         Run_With_Holes (To_XY (P.Outer, E), Holes_XY, Pts, Tris);
         pragma Unreferenced (Outer_LL);
         for T of Tris loop
            for Idx of Index_Triple'(T.A, T.B, T.C) loop
               declare
                  G : constant Geodetic := To_Geodetic (R.Center + Transpose (R.To_ENU) * Vec3'(Pts (Idx).X, Pts (Idx).Y, 0.0));
                  L : constant Vec3 := Local (G.Lat, G.Lon, Ground (G.Lat, G.Lon) + 0.04);
               begin
                  Vertex (R.Decals, L, (L.X, L.Y, 3.0), Zero3);
               end;
            end loop;
         end loop;
      end Add_Apron;

      procedure Add_Taxiway (F : Feature; Line : Point_Vectors.Vector) is
         E : constant Real := F.Extent;
         Width : constant Real := Clamp (Get_Num (F, "width", 18.0), 8.0, 40.0);
         V : Real := 0.0;
      begin
         for I in Line.First_Index .. Line.Last_Index - 1 loop
            declare
               La1, Lo1, La2, Lo2 : Real;
            begin
               LatLon (Line (I).X, Line (I).Y, E, La1, Lo1);
               LatLon (Line (I + 1).X, Line (I + 1).Y, E, La2, Lo2);
               declare
                  A0 : constant Vec3 := Local (La1, Lo1, Ground (La1, Lo1) + 0.05);
                  B0 : constant Vec3 := Local (La2, Lo2, Ground (La2, Lo2) + 0.05);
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
                        Vertex (R.Decals, A - Rt, (-1.0, V0, 2.0), Info);
                        Vertex (R.Decals, A + Rt, (1.0, V0, 2.0), Info);
                        Vertex (R.Decals, B + Rt, (1.0, V1, 2.0), Info);
                        Vertex (R.Decals, A - Rt, (-1.0, V0, 2.0), Info);
                        Vertex (R.Decals, B + Rt, (1.0, V1, 2.0), Info);
                        Vertex (R.Decals, B - Rt, (-1.0, V1, 2.0), Info);
                     end;
                     V := V + Seg_Len;
                  end if;
               end;
            end;
         end loop;
      end Add_Taxiway;

      --  street lights along roads (shown at night only)
      procedure Add_Road_Lights (F : Feature; Line : Point_Vectors.Vector) is
         E : constant Real := F.Extent;
         Class : constant String := Get (F, "class");
         Spacing : constant Real := (if Class in "motorway" | "trunk" then 55.0 else 38.0);
         Warm : constant Vec3 := (1.0, 0.68, 0.32);
         Led  : constant Vec3 := (0.92, 0.92, 1.0);
         Carry : Real := Spacing * 0.5;
      begin
         if Get (F, "brunnel") = "tunnel" then
            return;
         end if;
         for I in Line.First_Index .. Line.Last_Index - 1 loop
            declare
               P1 : constant Point2 := Line (I);
               P2 : constant Point2 := Line (I + 1);
               Seg_M : constant Real := Sqrt ((P2.X - P1.X) ** 2 + (P2.Y - P1.Y) ** 2) * Width_M / E;
               T : Real := Carry;
            begin
               while T < Seg_M loop
                  declare
                     F_T : constant Real := T / Seg_M;
                     Px  : constant Real := P1.X + (P2.X - P1.X) * F_T;
                     Py  : constant Real := P1.Y + (P2.Y - P1.Y) * F_T;
                     La, Lo : Real;
                  begin
                     if Inside_Tile ((Px, Py), E) then
                        LatLon (Px, Py, E, La, Lo);
                        Vertex (R.Lights, Local (La, Lo, Ground (La, Lo) + 7.0), (0.22, 0.5, 0.0),
                                (if Hash01 (Px, Py) < 0.3 and then Class not in "motorway" | "trunk" then Led
                                 else Warm));
                     end if;
                  end;
                  T := T + Spacing;
               end loop;
               Carry := T - Seg_M;
            end;
         end loop;
      end Add_Road_Lights;

      --  road pieces inside this tile for the moving cars
      procedure Add_Road_Lane (F : Feature; Line : Point_Vectors.Vector) is
         E     : constant Real := F.Extent;
         Class : constant String := Get (F, "class");
         Piece : Road_Piece;
         procedure Flush is
         begin
            if Piece.Pts.Length >= 2 then
               R.Roads.Append (Piece);
            end if;
            Piece.Pts.Clear;
         end Flush;
         procedure Add_Point (Px, Py : Real) is
            La, Lo : Real;
         begin
            LatLon (Px, Py, E, La, Lo);
            Piece.Pts.Append (Local (La, Lo, Ground (La, Lo) + 0.05));
         end Add_Point;
      begin
         if Get (F, "brunnel") in "tunnel" | "bridge" then
            return;     --  cars would be underground, or on the ground under the bridge
         end if;
         Piece.Speed_Kmh := (if Class = "motorway" then 110.0 elsif Class = "trunk" then 90.0
                             elsif Class = "primary" then 70.0 elsif Class = "secondary" then 60.0
                             elsif Class = "tertiary" then 50.0 else 35.0);
         Piece.Spacing_M := (if Class = "motorway" then 160.0 elsif Class = "trunk" then 220.0
                             elsif Class = "primary" then 320.0 elsif Class = "secondary" then 600.0
                             elsif Class = "tertiary" then 1_100.0 else 3_000.0);
         Piece.Oneway := Integer (Get_Num (F, "oneway", 0.0));
         Piece.Big := Class in "motorway" | "trunk";
         for I in Line.First_Index .. Line.Last_Index - 1 loop
            declare
               P1 : constant Point2 := Line (I);
               P2 : constant Point2 := Line (I + 1);
               Seg_M : constant Real := Sqrt ((P2.X - P1.X) ** 2 + (P2.Y - P1.Y) ** 2) * Width_M / E;
               N : constant Positive := Positive'Max (1, Integer (Real'Ceiling (Seg_M / 25.0)));
            begin
               for K in 0 .. N loop
                  if K > 0 or else Piece.Pts.Is_Empty then
                     declare
                        T  : constant Real := Real (K) / Real (N);
                        Px : constant Real := P1.X + (P2.X - P1.X) * T;
                        Py : constant Real := P1.Y + (P2.Y - P1.Y) * T;
                     begin
                        --  keep only what lies in this tile (neighbours have their own copy)
                        if Inside_Tile ((Px, Py), E) then
                           Add_Point (Px, Py);
                        else
                           Flush;
                        end if;
                     end;
                  end if;
               end loop;
            end;
         end loop;
         Flush;
      end Add_Road_Lane;

      procedure Handle (Layer : String; F : Feature) is
      begin
         if Layer = "building" then
            if Get (F, "hide_3d") /= "true" then
               for P of F.Polys loop
                  Add_Building (F, P);
               end loop;
            end if;
         elsif Layer = "landcover" then
            if Get (F, "class") = "wood" then
               for P of F.Polys loop
                  Add_Forest (F, P);
               end loop;
            end if;
         elsif Layer = "water" then
            if Get (F, "brunnel") /= "tunnel" then
               for P of F.Polys loop
                  Add_Water (F, P);
               end loop;
            end if;
         elsif Layer = "aeroway" then
            declare
               C : constant String := Get (F, "class");
            begin
               if C = "apron" then
                  for P of F.Polys loop
                     Add_Apron (F, P);
                  end loop;
               elsif C = "taxiway" then
                  for L of F.Lines loop
                     Add_Taxiway (F, L);
                  end loop;
               end if;
            end;
         elsif Layer = "transportation" then
            if Get (F, "class") in "motorway" | "trunk" | "primary" | "secondary" | "tertiary" | "minor" then
               for L of F.Lines loop
                  Add_Road_Lights (F, L);
                  Add_Road_Lane (F, L);
               end loop;
            end if;
         end if;
      end Handle;
   begin
      R.Id := Id;
      Tile_To_LatLon (Real (Id.X) + 0.5, Real (Id.Y) + 0.5, Zoom, Lat_C, Lon_C);
      R.Center := To_ECEF ((Lat_C, Lon_C, 0.0));
      R.To_ENU := ECEF_To_ENU (Lat_C, Lon_C);
      Width_M := 40_075_016.7 * Cos (Lat_C * Deg) / 2.0 ** Zoom;
      declare
         Path : constant String := Tile_Path (Id);
      begin
         if not Ada.Directories.Exists (Path) and then Length (Template) > 0 then
            if not Net.Fetch_File (Tile_URL (Id), Path) then
               return R;          --  offline or missing: empty tile
            end if;
         end if;
         Data := Read_File (Path);
      end;
      if Data /= null and then Data'Length > 0 then
         begin
            Decode (Data.all, "building,landcover,water,aeroway,transportation", Handle'Access);
         exception
            when others =>
               Ada.Text_IO.Put_Line ("Vector tile " & Img (Id.X) & "/" & Img (Id.Y) & ": decode error");
         end;
         Free_Bytes (Data);
      end if;
      return R;
   end Build;

   ------------------------------------------------------------------
   --  job queue and results
   ------------------------------------------------------------------
   function Hash (T : Tile_Id) return Ada.Containers.Hash_Type is
     (Ada.Containers.Hash_Type'Mod (T.X * 7_919 + T.Y * 104_729));

   type Job is record
      Id   : Tile_Id;
      Prio : Real;
   end record;
   package Job_Vectors is new Ada.Containers.Vectors (Positive, Job);
   package Id_Maps is new Ada.Containers.Hashed_Maps (Tile_Id, Boolean, Hash, "=");
   package Result_Vectors is new Ada.Containers.Vectors (Positive, Tile_Data_Access);

   protected Jobs is
      procedure Replace (List : Job_Vectors.Vector);
      entry Pop (Id : out Tile_Id);
      procedure Done (Id : Tile_Id);
      procedure Stop;
      function Pending return Natural;
   private
      Queue   : Job_Vectors.Vector;
      In_Prog : Id_Maps.Map;
      Stopped : Boolean := False;
   end Jobs;

   protected body Jobs is
      procedure Replace (List : Job_Vectors.Vector) is
      begin
         Queue.Clear;
         for J of List loop
            if not In_Prog.Contains (J.Id) then
               Queue.Append (J);
            end if;
         end loop;
      end Replace;

      entry Pop (Id : out Tile_Id) when Stopped or else not Queue.Is_Empty is
         Best : Positive := 1;
      begin
         if Stopped then
            Id := (0, 0, 0);
            return;
         end if;
         for I in 2 .. Queue.Last_Index loop
            if Queue (I).Prio < Queue (Best).Prio then
               Best := I;
            end if;
         end loop;
         Id := Queue (Best).Id;
         Queue.Delete (Best);
         In_Prog.Include (Id, True);
      end Pop;

      procedure Done (Id : Tile_Id) is
      begin
         In_Prog.Exclude (Id);
      end Done;

      procedure Stop is
      begin
         Stopped := True;
      end Stop;

      function Pending return Natural is (Natural (Queue.Length) + Natural (In_Prog.Length));
   end Jobs;

   protected Results is
      procedure Put (R : Tile_Data_Access);
      procedure Get (R : out Tile_Data_Access);
   private
      List : Result_Vectors.Vector;
   end Results;

   protected body Results is
      procedure Put (R : Tile_Data_Access) is
      begin
         List.Append (R);
      end Put;
      procedure Get (R : out Tile_Data_Access) is
      begin
         if List.Is_Empty then
            R := null;
         else
            R := List.First_Element;
            List.Delete_First;
         end if;
      end Get;
   end Results;

   task type Worker is
      entry Start;
   end Worker;

   task body Worker is
      Id : Tile_Id;
      HC : Terrain.Height_Cache;
   begin
      select
         accept Start;
      or
         terminate;
      end select;
      loop
         Jobs.Pop (Id);
         exit when Id.Z = 0;
         begin
            declare
               D : constant Tile_Data_Access := Build (Id, HC);
            begin
               --  flatten everything here so the render thread only hands memory to GL
               Pack (D.Buildings);
               Pack (D.Water);
               Pack (D.Decals);
               Pack (D.Lights);
               D.Conifer_P := To_Array (D.Conifers);
               D.Broad_P := To_Array (D.Broadleaf);
               D.Conifers := Float_Vectors.Empty_Vector;
               D.Broadleaf := Float_Vectors.Empty_Vector;
               Results.Put (D);
            end;
         exception
            when others => null;
         end;
         Jobs.Done (Id);
      end loop;
   end Worker;

   Pool : array (1 .. 6) of Worker;

   procedure Start (Cache_Dir : String; Workers : Positive := 3) is
      Url_File : constant String := Cache_Dir & "/vt/tiles-url.txt";
   begin
      Cache := To_Unbounded_String (Cache_Dir);
      --  the tile URL contains a data version; ask the TileJSON for the current one
      declare
         J : constant String := Net.Fetch_String ("https://tiles.openfreemap.org/planet");
         P : constant Natural := Index (J, """tiles"":[""");
      begin
         if P > 0 then
            declare
               B : constant Positive := P + 10;
               E : constant Natural := Index (J (B .. J'Last), """");
            begin
               Template := To_Unbounded_String (J (B .. E - 1));
               Net.Make_Parent_Dirs (Url_File);
               declare
                  F : Ada.Text_IO.File_Type;
               begin
                  Ada.Text_IO.Create (F, Ada.Text_IO.Out_File, Url_File);
                  Ada.Text_IO.Put_Line (F, To_String (Template));
                  Ada.Text_IO.Close (F);
               end;
            end;
         elsif Ada.Directories.Exists (Url_File) then
            declare
               F : Ada.Text_IO.File_Type;
            begin
               Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Url_File);
               Template := To_Unbounded_String (Ada.Text_IO.Get_Line (F));
               Ada.Text_IO.Close (F);
            end;
         end if;
      end;
      Ada.Text_IO.Put_Line ("Vector tiles: " & (if Length (Template) > 0 then To_String (Template)
                                                 else "offline (cached tiles only)"));
      for I in 1 .. Natural'Min (Workers, Pool'Length) loop
         Pool (I).Start;
      end loop;
      Enabled := True;
   end Start;

   procedure Shutdown is
   begin
      Jobs.Stop;
   end Shutdown;

   ------------------------------------------------------------------
   --  GL side
   ------------------------------------------------------------------
   type Tree_Batch is record
      VAO, Inst : aliased GLuint := 0;
      Count     : Natural := 0;
   end record;

   type Tile_State is (Queued, Ready);
   type Tile is record
      Id        : Tile_Id;
      State     : Tile_State := Queued;
      Center    : Vec3;
      To_ENU    : Mat3;
      Buildings, Water, Decals, Lights : Mesh;
      Conifers, Broadleaf : Tree_Batch;
      Last_Used : Natural := 0;
      Dist      : Real := 0.0;
   end record;
   type Tile_Access is access Tile;
   procedure Free is new Ada.Unchecked_Deallocation (Tile, Tile_Access);
   package Tile_Maps is new Ada.Containers.Hashed_Maps (Tile_Id, Tile_Access, Hash, "=");
   Tiles : Tile_Maps.Map;
   Frame_No : Natural := 0;

   Building_Prog, Water_Prog, Tree_Prog : GLuint := 0;
   Conifer_Mesh, Broad_Mesh : Mesh;

   Building_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_normal; layout(location=2) in vec3 a_uvc;" &
     ASCII.LF & "uniform mat4 u_vp; uniform mat4 u_model;" & ASCII.LF &
     "out vec3 v_world; out vec3 v_normal; out vec2 v_uv; flat out float v_col;" & ASCII.LF &
     "void main() { vec4 w = u_model * vec4(a_pos, 1.0); v_world = w.xyz; v_normal = mat3(u_model) * a_normal;" &
     " v_uv = a_uvc.xy; v_col = a_uvc.z; gl_Position = u_vp * w; }";

   Building_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec3 u_sun; uniform vec3 u_sun_color; uniform vec3 u_ambient; uniform float u_night;" & ASCII.LF &
     "in vec3 v_world; in vec3 v_normal; in vec2 v_uv; flat in float v_col; out vec4 frag;" & ASCII.LF &
     "float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }" & ASCII.LF &
     "void main() { vec3 n = normalize(v_normal);" &
     " vec3 base = vec3(floor(v_col / 65536.0), mod(floor(v_col / 256.0), 256.0), mod(v_col, 256.0)) / 255.0;" &
     " vec3 c = base * (u_ambient + u_sun_color * max(dot(n, u_sun), 0.0) * 0.9);" &
     " if (v_uv.x > -0.5 && v_uv.y > 2.2) {" &              --  walls: window grid
     "   vec2 cell = vec2(v_uv.x / 3.3, (v_uv.y - 0.4) / 3.1); vec2 f = fract(cell);" &
     "   float win = step(0.22, f.x) * step(f.x, 0.78) * step(0.30, f.y) * step(f.y, 0.80);" &
     "   float near = 1.0 - smoothstep(600.0, 2500.0, length(v_world));" &
     "   c = mix(c, c * 0.45 + vec3(0.02, 0.03, 0.05), mix(0.25, win * 0.8, near));" &
     "   float lit = step(0.58, hash(floor(cell) + vec2(v_col * 0.0013, 0.0)));" &
     "   c += vec3(1.0, 0.78, 0.48) * mix(0.25, win * lit, near) * u_night * 0.85; }" &
     " frag = vec4(apply_fog(c, length(v_world)), 1.0); }";

   Water_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_normal; layout(location=2) in vec3 a_wave;" &
     ASCII.LF & "uniform mat4 u_vp; uniform mat4 u_model;" & ASCII.LF &
     "out vec3 v_world; out vec2 v_wave;" & ASCII.LF &
     "void main() { vec4 w = u_model * vec4(a_pos, 1.0); v_world = w.xyz; v_wave = a_wave.xy;" &
     " gl_Position = u_vp * w; }";

   Water_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec3 u_sun; uniform vec3 u_sun_color; uniform vec3 u_ambient; uniform float u_night;" & ASCII.LF &
     Shaders.Water_GLSL &
     "in vec3 v_world; in vec2 v_wave; out vec4 frag;" & ASCII.LF &
     "void main() { frag = vec4(apply_fog(water_color(v_wave, v_world), length(v_world)), 1.0); }";

   Tree_VS : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_normal; layout(location=2) in vec3 a_color;" &
     " layout(location=3) in vec4 a_inst;" & ASCII.LF &
     "uniform mat4 u_vp; uniform mat4 u_model;" & ASCII.LF &
     "out vec3 v_world; out vec3 v_normal; out vec3 v_color;" & ASCII.LF &
     "float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }" & ASCII.LF &
     "void main() { float h = a_inst.w; float r = hash(a_inst.xy);" &
     " vec3 p = a_inst.xyz + a_pos * vec3(h * (0.38 + 0.12 * r), h * (0.38 + 0.12 * r), h);" &
     " vec4 w = u_model * vec4(p, 1.0); v_world = w.xyz; v_normal = mat3(u_model) * a_normal;" &
     " v_color = a_color * (0.75 + 0.5 * r); gl_Position = u_vp * w; }";

   Tree_FS : constant String :=
     Shaders.Fog_GLSL &
     "uniform vec3 u_sun; uniform vec3 u_sun_color; uniform vec3 u_ambient;" & ASCII.LF &
     "in vec3 v_world; in vec3 v_normal; in vec3 v_color; out vec4 frag;" & ASCII.LF &
     "void main() { vec3 n = normalize(v_normal); float d = max(dot(n, u_sun), 0.0) * 0.8 + 0.2;" &
     " vec3 c = v_color * (u_ambient + u_sun_color * d);" &
     " frag = vec4(apply_fog(c, length(v_world)), 1.0); }";

   type Batch_Pair is array (1 .. 2) of Tree_Batch;

   procedure Build_Tree_Meshes is
      B : Builder;
      Sides : constant := 7;
      procedure Cone (Z0, Z1, Rad : Real; Color : Vec3) is
      begin
         for K in 0 .. Sides - 1 loop
            declare
               A0 : constant Real := 2.0 * Pi * Real (K) / Real (Sides);
               A1 : constant Real := 2.0 * Pi * Real (K + 1) / Real (Sides);
            begin
               Triangle (B, (Rad * Cos (A0), Rad * Sin (A0), Z0), (Rad * Cos (A1), Rad * Sin (A1), Z0),
                         (0.0, 0.0, Z1), Color);
               Triangle (B, (Rad * Cos (A1), Rad * Sin (A1), Z0), (Rad * Cos (A0), Rad * Sin (A0), Z0),
                         (0.0, 0.0, Z0), Color);
            end;
         end loop;
      end Cone;
      Trunk : constant Vec3 := (0.28, 0.20, 0.14);
   begin
      --  conifer: two stacked cones on a trunk (unit height, scaled per instance)
      Box (B, (0.0, 0.0, 0.1), (0.05, 0.05, 0.1), Trunk);
      Cone (0.12, 0.75, 1.0, (0.10, 0.21, 0.11));
      Cone (0.45, 1.0, 0.7, (0.12, 0.24, 0.12));
      Upload (B, Conifer_Mesh);
      --  broadleaf: a low-poly crown (two cones base to base) on a trunk
      Clear (B);
      Box (B, (0.0, 0.0, 0.2), (0.06, 0.06, 0.2), Trunk);
      Cone (0.55, 1.0, 1.0, (0.20, 0.31, 0.12));
      Cone (0.55, 0.25, 1.0, (0.18, 0.28, 0.11));
      Upload (B, Broad_Mesh);
   end Build_Tree_Meshes;

   procedure Init_GL is
   begin
      Building_Prog := Shaders.Build (Building_VS, Building_FS, "a_pos,a_normal,a_uvc");
      Water_Prog := Shaders.Build (Water_VS, Water_FS, "a_pos,a_normal,a_wave");
      Tree_Prog := Shaders.Build (Tree_VS, Tree_FS, "a_pos,a_normal,a_color,a_inst");
      Build_Tree_Meshes;
   end Init_GL;

   procedure Upload_Trees (T : in out Tree_Batch; Inst : Meshes.Float_Array_Access; Shape : Mesh) is
      N : constant Natural := (if Inst = null then 0 else Inst'Length);
   begin
      T.Count := N / 4;
      if T.Count = 0 then
         return;
      end if;
      Gen_Vertex_Arrays (1, T.VAO'Access);
      Bind_Vertex_Array (T.VAO);
      Bind_Buffer (GL_ARRAY_BUFFER, Shape.VBO);
      for I in 0 .. 2 loop
         Vertex_Attrib_Pointer (GLuint (I), 3, GL_FLOAT, GL_FALSE, 36, System'To_Address (I * 12));
         Enable_Vertex_Attrib_Array (GLuint (I));
      end loop;
      Gen_Buffers (1, T.Inst'Access);
      Bind_Buffer (GL_ARRAY_BUFFER, T.Inst);
      Buffer_Data (GL_ARRAY_BUFFER, GLsizeiptr (N * 4), Inst.all'Address, GL_STATIC_DRAW);
      Vertex_Attrib_Pointer (3, 4, GL_FLOAT, GL_FALSE, 16, System.Null_Address);
      Enable_Vertex_Attrib_Array (3);
      Vertex_Attrib_Divisor (3, 1);
      Bind_Vertex_Array (0);
   end Upload_Trees;

   procedure Free_Trees (T : in out Tree_Batch) is
   begin
      if T.Count > 0 then
         Delete_Vertex_Arrays (1, T.VAO'Access);
         Delete_Buffers (1, T.Inst'Access);
      end if;
      T := (others => <>);
   end Free_Trees;

   function Owner_Of (Id : Tile_Id) return String is ("vt" & Img (Id.X) & "/" & Img (Id.Y));

   procedure Add_Car_Lanes (Id : Tile_Id; Center : Vec3; To_ENU : Mat3; Roads : Road_Vectors.Vector) is
      To_ECEF : constant Mat3 := Transpose (To_ENU);
      function Reversed (P : Movers.Point_Vectors.Vector) return Movers.Point_Vectors.Vector is
         R : Movers.Point_Vectors.Vector;
      begin
         for I in reverse 1 .. Natural (P.Length) loop
            R.Append (P (I));
         end loop;
         return R;
      end Reversed;
      procedure Lane (Pts : Movers.Point_Vectors.Vector; Rd : Road_Piece) is
      begin
         if Rd.Big and then Rd.Oneway /= 0 then
            --  one carriageway of a dual road: two lanes
            Movers.Add_Lane (Owner_Of (Id), Activity.Road_Traffic, Movers.Road_Right, Center, To_ECEF, Pts,
                             Rd.Speed_Kmh, Rd.Spacing_M, 1.8);
            Movers.Add_Lane (Owner_Of (Id), Activity.Road_Traffic, Movers.Road_Left, Center, To_ECEF, Pts,
                             Rd.Speed_Kmh, Rd.Spacing_M * 3.0, -1.8);
         else
            Movers.Add_Lane (Owner_Of (Id), Activity.Road_Traffic, Movers.Road_Right, Center, To_ECEF, Pts,
                             Rd.Speed_Kmh, Rd.Spacing_M, (if Rd.Oneway /= 0 then 0.0 else 1.9));
         end if;
      end Lane;
   begin
      for Rd of Roads loop
         if Rd.Oneway >= 0 then
            Lane (Rd.Pts, Rd);
         end if;
         if Rd.Oneway <= 0 then
            Lane (Reversed (Rd.Pts), Rd);
         end if;
      end loop;
   end Add_Car_Lanes;

   procedure Release (T : in out Tile_Access) is
   begin
      Movers.Remove_Owner (Owner_Of (T.Id));
      Free (T.Buildings);
      Free (T.Water);
      Free (T.Decals);
      Free (T.Lights);
      Free_Trees (T.Conifers);
      Free_Trees (T.Broadleaf);
      Free (T);
   end Release;

   procedure Update (Cam_Lat, Cam_Lon, AGL : Real) is
      Radius : constant Real := Clamp (4_500.0 + AGL * 1.2, 4_500.0, 9_000.0);
      Width  : constant Real := 40_075_016.7 * Cos (Cam_Lat * Deg) / 2.0 ** Zoom;
      Ct     : constant Tile_Id := Tile_Of (Cam_Lat, Cam_Lon, Zoom);
      Span   : constant Integer := Integer (Real'Ceiling (Radius / Width));
      Wanted : Job_Vectors.Vector;
      D      : Tile_Data_Access;
      Side   : constant Integer := 2 ** Zoom;
      Upload_Start : constant Ada.Real_Time.Time := Ada.Real_Time.Clock;
      use type Ada.Real_Time.Time; use type Ada.Real_Time.Time_Span;
   begin
      if not Enabled then
         return;
      end if;
      Frame_No := Frame_No + 1;
      --  integrate finished tiles: a dense city tile can be several MB, so spread them out
      for I in 1 .. 3 loop
         exit when I > 1 and then Ada.Real_Time.Clock - Upload_Start > Ada.Real_Time.Microseconds (2_000);
         Results.Get (D);
         exit when D = null;
         declare
            C : constant Tile_Maps.Cursor := Tiles.Find (D.Id);
         begin
            if Tile_Maps.Has_Element (C) and then Tile_Maps.Element (C).State = Queued then
               declare
                  T : constant Tile_Access := Tile_Maps.Element (C);
               begin
                  T.Center := D.Center;
                  T.To_ENU := D.To_ENU;
                  Upload (D.Buildings, T.Buildings);
                  Upload (D.Water, T.Water);
                  Upload (D.Decals, T.Decals);
                  Upload (D.Lights, T.Lights);
                  Upload_Trees (T.Conifers, D.Conifer_P, Conifer_Mesh);
                  Upload_Trees (T.Broadleaf, D.Broad_P, Broad_Mesh);
                  Add_Car_Lanes (T.Id, T.Center, T.To_ENU, D.Roads);
                  T.State := Ready;
               end;
            end if;
         end;
         Release (D.Buildings);
         Release (D.Water);
         Release (D.Decals);
         Release (D.Lights);
         Meshes.Free_Floats (D.Conifer_P);
         Meshes.Free_Floats (D.Broad_P);
         Free (D);
      end loop;

      --  wanted tiles around the camera, nearest first
      for Dy in -Span .. Span loop
         for Dx in -Span .. Span loop
            if Ct.Y + Dy in 0 .. Side - 1 then
               declare
                  Id : constant Tile_Id := (Zoom, (Ct.X + Dx) mod Side, Ct.Y + Dy);
                  Lat, Lon : Real;
               begin
                  Tile_To_LatLon (Real (Id.X) + 0.5, Real (Id.Y) + 0.5, Zoom, Lat, Lon);
                  declare
                     Dist : constant Real := Geo.Distance (Cam_Lat, Cam_Lon, Lat, Lon);
                  begin
                     if Dist < Radius + Width * 0.7 then
                        declare
                           C : constant Tile_Maps.Cursor := Tiles.Find (Id);
                           T : Tile_Access;
                        begin
                           if Tile_Maps.Has_Element (C) then
                              T := Tile_Maps.Element (C);
                           else
                              T := new Tile;
                              T.Id := Id;
                              Tiles.Insert (Id, T);
                           end if;
                           T.Last_Used := Frame_No;
                           T.Dist := Dist;
                           if T.State = Queued then
                              Wanted.Append ((Id, Dist));
                           end if;
                        end;
                     end if;
                  end;
               end;
            end if;
         end loop;
      end loop;
      Jobs.Replace (Wanted);

      --  forget tiles that are no longer wanted
      declare
         package Lists is new Ada.Containers.Vectors (Positive, Tile_Access);
         Old : Lists.Vector;
      begin
         for T of Tiles loop
            if (T.State = Queued and then T.Last_Used /= Frame_No)
              or else T.Last_Used + 240 < Frame_No
            then
               Old.Append (T);
            end if;
         end loop;
         for T of Old loop
            declare
               X : Tile_Access := T;
            begin
               Tiles.Delete (X.Id);
               Release (X);
            end;
         end loop;
      end;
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
   end Set_Common;

   function Model_Of (T : Tile) return Mat4 is (Render_Ctx.Model (T.Center, Transpose (T.To_ENU)));

   procedure Draw is
      F : Render_Ctx.Frame_State renames Render_Ctx.Frame;
   begin
      if not Enabled then
         return;
      end if;
      --  water and airport surfaces lie on the ground: pulled forward in depth
      Set_Common (Water_Prog);
      Shaders.Set (Water_Prog, "u_zenith", Float (F.Sky_Zenith.X), Float (F.Sky_Zenith.Y), Float (F.Sky_Zenith.Z));
      Shaders.Set (Water_Prog, "u_time", Float (F.Time_S));
      Shaders.Set (Water_Prog, "u_night", Float (Night));
      Enable (GL_POLYGON_OFFSET_FILL);
      Polygon_Offset (-1.0, -4.0);
      for T of Tiles loop
         if T.State = Ready and then T.Water.Count > 0 then
            Shaders.Set (Water_Prog, "u_model", Model_Of (T.all));
            Draw (T.Water);
         end if;
      end loop;
      Disable (GL_POLYGON_OFFSET_FILL);
      for T of Tiles loop
         if T.State = Ready and then T.Decals.Count > 0 then
            Scenery.Begin_Decal (Model_Of (T.all));
            Draw (T.Decals);
            Scenery.End_Decal;
         end if;
      end loop;

      Set_Common (Building_Prog);
      Shaders.Set (Building_Prog, "u_night", Float (Night));
      for T of Tiles loop
         if T.State = Ready and then T.Buildings.Count > 0 then
            Shaders.Set (Building_Prog, "u_model", Model_Of (T.all));
            Draw (T.Buildings);
         end if;
      end loop;

      Set_Common (Tree_Prog);
      for T of Tiles loop
         if T.State = Ready and then T.Dist < 6_000.0 then
            Shaders.Set (Tree_Prog, "u_model", Model_Of (T.all));
            for B of Batch_Pair'(T.Conifers, T.Broadleaf) loop
               if B.Count > 0 then
                  Bind_Vertex_Array (B.VAO);
                  Draw_Arrays_Instanced (GL_TRIANGLES, 0,
                                         GLsizei (if B.VAO = T.Conifers.VAO then Conifer_Mesh.Count
                                                  else Broad_Mesh.Count),
                                         GLsizei (B.Count));
               end if;
            end loop;
         end if;
      end loop;
      Bind_Vertex_Array (0);
   end Draw;

   procedure Draw_Lights is
   begin
      if not Enabled or else Night < 0.05 then
         return;
      end if;
      for T of Tiles loop
         if T.State = Ready and then T.Lights.Count > 0 then
            Scenery.Begin_Lights (Model_Of (T.all));
            Draw (T.Lights, GL_POINTS);
            Scenery.End_Lights;
         end if;
      end loop;
   end Draw_Lights;

   function Tiles_Loaded return Natural is
      N : Natural := 0;
   begin
      for T of Tiles loop
         if T.State = Ready then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Tiles_Loaded;

   function Tiles_Pending return Natural is (Jobs.Pending);
   function Cached_Tile (Z, X, Y : Natural) return String is
      Id   : constant Tile_Id := (Z => Z, X => X, Y => Y);
      Path : constant String := Tile_Path (Id);
   begin
      if not Ada.Directories.Exists (Path) then
         if Length (Template) = 0 or else not Net.Fetch_File (Tile_URL (Id), Path) then
            return "";
         end if;
      end if;
      return Path;
   end Cached_Tile;

end Vector_Tiles;
