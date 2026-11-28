-- ***************************************************************************
--                      Ada Flight Simulator - Terrain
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
with Ada.Strings.Fixed;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Interfaces;
with Interfaces.C; use type Interfaces.C.int; use type Interfaces.C.unsigned;
with Ada.Containers; use type Ada.Containers.Count_Type;
with System;
with GL;         use GL;
with Shaders;
with Render_Ctx;
with Geo;        use Geo;
with Net;
with Image_IO;   use Image_IO;

package body Terrain is

   N         : constant := 33;          --  vertices per tile side
   Seg       : constant := N - 1;
   Min_Zoom  : constant := 7;
   Max_Zoom  : constant := 14;
   Tex_Size  : constant := 512;         --  2x2 imagery tiles of zoom z+1
   Split_K   : constant := 2.2;         --  split tile if distance < Split_K * width
   Floats_Per_Vertex : constant := 8;   --  pos3 normal3 uv2
   Num_Vertices : constant := N * N + 4 * N;
   Num_Indices  : constant := Seg * Seg * 6 + 4 * Seg * 6;


   type Float_Array is array (Natural range <>) of aliased Float;
   pragma Convention (C, Float_Array);
   type Float_Array_Access is access Float_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Float_Array, Float_Array_Access);

   type Tile_Data is record
      Id      : Tile_Id;
      Center  : Vec3;
      Heights : Height_Grid;
      Verts   : Float_Array_Access;
      Img     : Image;
      Lights  : Image;          --  night lights (NASA Black Marble), 64 x 64
      Water   : Byte_Array_Access;  --  sea mask per imagery pixel (0 / 255)
      Rgba    : Byte_Array_Access;  --  imagery RGB + sea mask in alpha, ready for upload
   end record;
   type Tile_Data_Access is access Tile_Data;
   procedure Free is new Ada.Unchecked_Deallocation (Tile_Data, Tile_Data_Access);
   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   type Tile_State is (Queued, Ready);
   type Tile is record
      Id        : Tile_Id;
      State     : Tile_State := Queued;
      Center    : Vec3;
      Heights   : Height_Grid;
      VAO, VBO, Tex, Light_Tex : aliased GLuint := 0;
      Width_M   : Real := 1000.0;
      Wave_E, Wave_N : Real := 0.0;    --  world-fixed wave coordinates of the NW corner (m mod 4096)
      Last_Used : Natural := 0;
   end record;
   type Tile_Access is access Tile;
   procedure Free is new Ada.Unchecked_Deallocation (Tile, Tile_Access);

   function Hash (T : Tile_Id) return Ada.Containers.Hash_Type is
     (Ada.Containers.Hash_Type'Mod (T.Z * 1_000_003 + T.X * 7_919 + T.Y));

   package Tile_Maps is new Ada.Containers.Hashed_Maps (Tile_Id, Tile_Access, Hash, "=");
   Tiles : Tile_Maps.Map;

   package Tile_Lists is new Ada.Containers.Vectors (Positive, Tile_Access);
   Draw_List : Tile_Lists.Vector;

   type Flat_Zone is record
      Lat, Lon, Radius, Elev : Real;
   end record;
   package Zone_Vectors is new Ada.Containers.Vectors (Positive, Flat_Zone);
   Zones : Zone_Vectors.Vector;     --  immutable once workers start
   Blend : constant := 500.0;

   Cache : access String := new String'("cache");

   ------------------------------------------------------------------
   --  Job queue and results (shared with worker tasks)
   ------------------------------------------------------------------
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

      function Pending return Natural is
        (Natural (Queue.Length) + Natural (In_Prog.Length));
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

   ------------------------------------------------------------------
   --  Tile building (runs in worker tasks)
   ------------------------------------------------------------------
   function Img (I : Integer) return String is
     (Ada.Strings.Fixed.Trim (Integer'Image (I), Ada.Strings.Left));

   function Path_Of (Kind, Ext : String; T : Tile_Id) return String is
     (Cache.all & "/tiles/" & Kind & "/" & Img (T.Z) & "/" & Img (T.X) & "/" & Img (T.Y) & "." & Ext);

   function Ensure (URL, Path : String) return Boolean is
   begin
      if Ada.Directories.Exists (Path) then
         return True;
      end if;
      return Net.Fetch_File (URL, Path);
   end Ensure;

   function Terrarium_URL (T : Tile_Id) return String is
     ("https://s3.amazonaws.com/elevation-tiles-prod/terrarium/"
      & Img (T.Z) & "/" & Img (T.X) & "/" & Img (T.Y) & ".png");

   --  NASA GIBS VIIRS Black Marble (night lights), levels 0 .. 8
   function Night_URL (T : Tile_Id) return String is
     ("https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/2016-01-01/"
      & "GoogleMapsCompatible_Level8/" & Img (T.Z) & "/" & Img (T.Y) & "/" & Img (T.X) & ".png");

   function Imagery_URL (T : Tile_Id) return String is
     ("https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2020_3857/default/g/"
      & Img (T.Z) & "/" & Img (T.Y) & "/" & Img (T.X) & ".jpg");

   function Tile_Width_M (Z : Natural; Lat : Real) return Real is
     (40_075_016.7 * Cos (Lat * Deg) / 2.0 ** Z);

   function Apply_Zones (Lat, Lon, H0 : Real; List : Zone_Vectors.Vector) return Real is
      H : Real := H0;
   begin
      for Z of List loop
         declare
            D : constant Real := Distance (Lat, Lon, Z.Lat, Z.Lon);
            W : Real;
         begin
            if D < Z.Radius + Blend then
               W := (if D <= Z.Radius then 1.0 else 1.0 - (D - Z.Radius) / Blend);
               W := W * W * (3.0 - 2.0 * W);
               H := H + W * (Z.Elev - H);
            end if;
         end;
      end loop;
      return H;
   end Apply_Zones;

   --  Terrain heights at the mesh vertices of a tile (thread-safe).
   --  Heights: what is rendered (sea clamped to 0, airports flattened); Raw: the DEM.
   procedure Compute_Heights (Id : Tile_Id; Heights, Raw : out Height_Grid) is
      Hpath  : constant String := Path_Of ("terrarium", "png", Id);
      Himg   : Image;
      Have_H : Boolean := False;
      Lat_C, Lon_C : Real;
      Local_Zones : Zone_Vectors.Vector;

      function Px_Height (X, Y : Natural) return Float is
         O : constant Natural := (Y * Himg.Width + X) * 3;
      begin
         return Float (Himg.Pixels (O)) * 256.0 + Float (Himg.Pixels (O + 1))
           + Float (Himg.Pixels (O + 2)) / 256.0 - 32768.0;
      end Px_Height;

      function Sample (Px, Py : Real) return Float is
         X  : constant Real := Clamp (Px, 0.0, Real (Himg.Width - 1));
         Y  : constant Real := Clamp (Py, 0.0, Real (Himg.Height - 1));
         X0 : constant Natural := Natural (Real'Floor (X));
         Y0 : constant Natural := Natural (Real'Floor (Y));
         X1 : constant Natural := Natural'Min (X0 + 1, Himg.Width - 1);
         Y1 : constant Natural := Natural'Min (Y0 + 1, Himg.Height - 1);
         Fx : constant Float := Float (X - Real (X0));
         Fy : constant Float := Float (Y - Real (Y0));
      begin
         return (Px_Height (X0, Y0) * (1.0 - Fx) + Px_Height (X1, Y0) * Fx) * (1.0 - Fy)
           + (Px_Height (X0, Y1) * (1.0 - Fx) + Px_Height (X1, Y1) * Fx) * Fy;
      end Sample;
   begin
      Raw := (others => (others => 0.0));
      if Ensure (Terrarium_URL (Id), Hpath) then
         Have_H := Load_RGB (Hpath, Himg);
      end if;
      Tile_To_LatLon (Real (Id.X) + 0.5, Real (Id.Y) + 0.5, Id.Z, Lat_C, Lon_C);
      declare
         Reach : constant Real := Tile_Width_M (Id.Z, Lat_C) * 0.75 + Blend;
      begin
         for Z of Zones loop
            if Distance (Lat_C, Lon_C, Z.Lat, Z.Lon) < Reach + Z.Radius then
               Local_Zones.Append (Z);
            end if;
         end loop;
      end;
      for J in 0 .. Seg loop
         for I in 0 .. Seg loop
            declare
               Lat, Lon : Real;
               H : Real := 0.0;
            begin
               Tile_To_LatLon (Real (Id.X) + Real (I) / Real (Seg),
                               Real (Id.Y) + Real (J) / Real (Seg), Id.Z, Lat, Lon);
               if Have_H then
                  H := Real (Sample (Real (I) / Real (Seg) * Real (Himg.Width) - 0.5,
                                     Real (J) / Real (Seg) * Real (Himg.Height) - 0.5));
               end if;
               Raw (I, J) := Float (H);
               H := Real'Max (H, 0.0);           --  sea surface at 0
               Heights (I, J) := Float (Apply_Zones (Lat, Lon, H, Local_Zones));
            end;
         end loop;
      end loop;
      if Have_H then
         Free (Himg);
      end if;
   end Compute_Heights;

   --  Height inside a tile grid, interpolated on the same triangles as the mesh
   function Grid_Height (G : Height_Grid; Id : Tile_Id; Lat, Lon : Real) return Real is
      TX, TY : Real;
      Fx, Fy, U, V : Real;
      I, J : Natural;
      A, B, Cc, D : Real;
   begin
      Tile_Coords (Lat, Lon, Id.Z, TX, TY);
      Fx := Clamp ((TX - Real (Id.X)) * Real (Seg), 0.0, Real (Seg) - 1.0E-6);
      Fy := Clamp ((TY - Real (Id.Y)) * Real (Seg), 0.0, Real (Seg) - 1.0E-6);
      I := Natural (Real'Floor (Fx));
      J := Natural (Real'Floor (Fy));
      U := Fx - Real (I);
      V := Fy - Real (J);
      A := Real (G (I, J));
      B := Real (G (I + 1, J));
      Cc := Real (G (I, J + 1));
      D := Real (G (I + 1, J + 1));
      if U + V <= 1.0 then
         return A + U * (B - A) + V * (Cc - A);
      else
         return D + (1.0 - U) * (Cc - D) + (1.0 - V) * (B - D);
      end if;
   end Grid_Height;

   function Mesh_Height (C : in out Height_Cache; Lat, Lon : Real) return Real is
      Id : constant Tile_Id := Tile_Of (Lat, Lon, Max_Zoom);
      Oldest : Positive := 1;
      Raw : Height_Grid;
   begin
      C.Clock := C.Clock + 1;
      for K in C.Entries'Range loop
         if C.Entries (K).Valid and then C.Entries (K).Id = Id then
            C.Entries (K).Used := C.Clock;
            return Grid_Height (C.Entries (K).Grid, Id, Lat, Lon);
         end if;
         if C.Entries (K).Used < C.Entries (Oldest).Used then
            Oldest := K;
         end if;
      end loop;
      Compute_Heights (Id, C.Entries (Oldest).Grid, Raw);
      C.Entries (Oldest).Id := Id;
      C.Entries (Oldest).Valid := True;
      C.Entries (Oldest).Used := C.Clock;
      return Grid_Height (C.Entries (Oldest).Grid, Id, Lat, Lon);
   end Mesh_Height;

   function Build (Id : Tile_Id) return Tile_Data_Access is
      R      : constant Tile_Data_Access := new Tile_Data;
      Raw    : Height_Grid;
      Lat_C, Lon_C : Real;

      P   : array (0 .. Seg, 0 .. Seg) of Vec3;
      Nrm : array (0 .. Seg, 0 .. Seg) of Vec3;
      Skirt : constant Real := Tile_Width_M (Id.Z, 0.0) / Real (Seg) * 0.3 + 20.0;

      procedure Put_Vertex (Index : Natural; Pos, Nr : Vec3; U, V : Real) is
         B : constant Natural := Index * Floats_Per_Vertex;
         Q : constant Vec3 := Pos - R.Center;
      begin
         R.Verts (B .. B + 7) := (Float (Q.X), Float (Q.Y), Float (Q.Z),
                                  Float (Nr.X), Float (Nr.Y), Float (Nr.Z), Float (U), Float (V));
      end Put_Vertex;
   begin
      R.Id := Id;
      Tile_To_LatLon (Real (Id.X) + 0.5, Real (Id.Y) + 0.5, Id.Z, Lat_C, Lon_C);
      R.Center := To_ECEF ((Lat_C, Lon_C, 0.0));
      Compute_Heights (Id, R.Heights, Raw);
      for J in 0 .. Seg loop
         for I in 0 .. Seg loop
            declare
               Lat, Lon : Real;
            begin
               Tile_To_LatLon (Real (Id.X) + Real (I) / Real (Seg),
                               Real (Id.Y) + Real (J) / Real (Seg), Id.Z, Lat, Lon);
               P (I, J) := To_ECEF ((Lat, Lon, Real (R.Heights (I, J))));
            end;
         end loop;
      end loop;

      for J in 0 .. Seg loop
         for I in 0 .. Seg loop
            declare
               Dx : constant Vec3 := P (Integer'Min (I + 1, Seg), J) - P (Integer'Max (I - 1, 0), J);
               Dy : constant Vec3 := P (I, Integer'Min (J + 1, Seg)) - P (I, Integer'Max (J - 1, 0));
            begin
               Nrm (I, J) := Normalize (Cross (Dy, Dx));
            end;
         end loop;
      end loop;

      R.Verts := new Float_Array (0 .. Num_Vertices * Floats_Per_Vertex - 1);
      for J in 0 .. Seg loop
         for I in 0 .. Seg loop
            Put_Vertex (J * N + I, P (I, J), Nrm (I, J), Real (I) / Real (Seg), Real (J) / Real (Seg));
         end loop;
      end loop;
      for K in 0 .. Seg loop
         declare
            procedure Skirt_V (Slot, I, J : Natural) is
               Down : constant Vec3 := Normalize (P (I, J)) * Skirt;
            begin
               Put_Vertex (N * N + Slot, P (I, J) - Down, Nrm (I, J),
                           Real (I) / Real (Seg), Real (J) / Real (Seg));
            end Skirt_V;
         begin
            Skirt_V (K, K, 0);
            Skirt_V (N + K, K, Seg);
            Skirt_V (2 * N + K, 0, K);
            Skirt_V (3 * N + K, Seg, K);
         end;
      end loop;

      --  imagery: 2x2 tiles of zoom z+1 composed into Tex_Size^2
      R.Img := (Tex_Size, Tex_Size, new Byte_Array (0 .. Tex_Size * Tex_Size * 3 - 1));
      for Dy in 0 .. 1 loop
         for Dx in 0 .. 1 loop
            declare
               C    : constant Tile_Id := (Id.Z + 1, Id.X * 2 + Dx, Id.Y * 2 + Dy);
               Path : constant String := Path_Of ("s2", "jpg", C);
               Sub  : Image;
               Ok   : Boolean := False;
               Half : constant := Tex_Size / 2;
            begin
               if Ensure (Imagery_URL (C), Path) then
                  Ok := Load_RGB (Path, Sub);
                  if Ok and then (Sub.Width /= Half or Sub.Height /= Half) then
                     Free (Sub);
                     Ok := False;
                  end if;
               end if;
               for Y in 0 .. Half - 1 loop
                  for X in 0 .. Half - 1 loop
                     declare
                        Dst : constant Natural := ((Dy * Half + Y) * Tex_Size + Dx * Half + X) * 3;
                     begin
                        if Ok then
                           R.Img.Pixels (Dst .. Dst + 2) := Sub.Pixels ((Y * Half + X) * 3 .. (Y * Half + X) * 3 + 2);
                        else
                           declare
                              Gi : constant Natural := Natural'Min (Seg, (Dx * Half + X) * Seg / Tex_Size);
                              Gj : constant Natural := Natural'Min (Seg, (Dy * Half + Y) * Seg / Tex_Size);
                           begin
                              if Raw (Gi, Gj) <= 0.0 then
                                 R.Img.Pixels (Dst .. Dst + 2) := (25, 50, 75);
                              else
                                 R.Img.Pixels (Dst .. Dst + 2) := (80, 100, 60);
                              end if;
                           end;
                        end if;
                     end;
                  end loop;
               end loop;
               if Ok then
                  Free (Sub);
               end if;
            end;
         end loop;
      end loop;
      --  sea mask: at or below sea level in the elevation data AND dark in the imagery
      --  (so low-lying farmland stays land); lakes come from the OSM vector tiles
      R.Water := new Byte_Array'(0 .. Tex_Size * Tex_Size - 1 => 0);
      declare
         Hp  : constant String := Path_Of ("terrarium", "png", Id);
         Dem : Image;
      begin
         if Load_RGB (Hp, Dem) then
            for Y in 0 .. Tex_Size - 1 loop
               for X in 0 .. Tex_Size - 1 loop
                  declare
                     Dx : constant Natural := Natural'Min (Dem.Width - 1, X * Dem.Width / Tex_Size);
                     Dy : constant Natural := Natural'Min (Dem.Height - 1, Y * Dem.Height / Tex_Size);
                     O  : constant Natural := (Dy * Dem.Width + Dx) * 3;
                     H  : constant Float := Float (Dem.Pixels (O)) * 256.0 + Float (Dem.Pixels (O + 1))
                       + Float (Dem.Pixels (O + 2)) / 256.0 - 32768.0;
                     Q  : constant Natural := (Y * Tex_Size + X) * 3;
                     Lum : constant Float := (0.3 * Float (R.Img.Pixels (Q)) + 0.5 * Float (R.Img.Pixels (Q + 1))
                                              + 0.2 * Float (R.Img.Pixels (Q + 2))) / 255.0;
                  begin
                     if H <= 0.3 and then Lum < 0.24 then
                        R.Water (Y * Tex_Size + X) := 255;
                     end if;
                  end;
               end loop;
            end loop;
            Free (Dem);
         end if;
      end;

      --  interleave imagery + sea mask here in the worker, not on the render thread
      R.Rgba := new Byte_Array (0 .. Tex_Size * Tex_Size * 4 - 1);
      for I in 0 .. Tex_Size * Tex_Size - 1 loop
         R.Rgba (I * 4 .. I * 4 + 2) := R.Img.Pixels (I * 3 .. I * 3 + 2);
         R.Rgba (I * 4 + 3) := R.Water (I);
      end loop;

      --  night lights: crop the covering Black Marble tile (max level 8)
      declare
         Lz   : constant Natural := Natural'Min (Id.Z, 8);
         Sh   : constant Natural := Id.Z - Lz;
         Anc  : constant Tile_Id := (Lz, Id.X / 2 ** Sh, Id.Y / 2 ** Sh);
         Path : constant String := Path_Of ("blackmarble", "png", Anc);
         Src  : Image;
         N    : constant := 64;
      begin
         R.Lights := (N, N, new Byte_Array'(0 .. N * N * 3 - 1 => 0));
         if Ensure (Night_URL (Anc), Path) and then Load_RGB (Path, Src) then
            declare
               Span : constant Real := Real (Src.Width) / 2.0 ** Sh;      --  source pixels covered
               X0   : constant Real := Real (Id.X mod 2 ** Sh) * Span;
               Y0   : constant Real := Real (Id.Y mod 2 ** Sh) * Span;
            begin
               for Y in 0 .. N - 1 loop
                  for X in 0 .. N - 1 loop
                     declare
                        --  bilinear sample at the texel centre
                        Fx : constant Real := Clamp (X0 + (Real (X) + 0.5) / Real (N) * Span - 0.5, 0.0,
                                                     Real (Src.Width) - 1.001);
                        Fy : constant Real := Clamp (Y0 + (Real (Y) + 0.5) / Real (N) * Span - 0.5, 0.0,
                                                     Real (Src.Height) - 1.001);
                        Ix : constant Natural := Natural (Real'Floor (Fx));
                        Iy : constant Natural := Natural (Real'Floor (Fy));
                        Ax : constant Real := Fx - Real (Ix);
                        Ay : constant Real := Fy - Real (Iy);
                        function Px (Xx, Yy, C : Natural) return Real is
                          (Real (Src.Pixels ((Yy * Src.Width + Xx) * 3 + C)));
                     begin
                        for C in 0 .. 2 loop
                           R.Lights.Pixels ((Y * N + X) * 3 + C) := Interfaces.Unsigned_8
                             (Clamp ((Px (Ix, Iy, C) * (1.0 - Ax) + Px (Ix + 1, Iy, C) * Ax) * (1.0 - Ay)
                                     + (Px (Ix, Iy + 1, C) * (1.0 - Ax) + Px (Ix + 1, Iy + 1, C) * Ax) * Ay,
                                     0.0, 255.0));
                        end loop;
                     end;
                  end loop;
               end loop;
            end;
            Free (Src);
         end if;
      end;
      return R;
   end Build;

   task type Worker is
      entry Start;
   end Worker;

   task body Worker is
      Id : Tile_Id;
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
            Results.Put (Build (Id));
         exception
            when others => null;   --  give up on this tile; it will be requested again
         end;
         Jobs.Done (Id);
      end loop;
   end Worker;

   Pool : array (1 .. 12) of Worker;
   Num_Workers : Natural := 0;

   procedure Add_Flat_Zone (Lat, Lon, Radius, Elevation : Real) is
   begin
      Zones.Append ((Lat, Lon, Radius, Elevation));
   end Add_Flat_Zone;

   procedure Start (Cache_Dir : String; Workers : Positive := 6) is
   begin
      Cache := new String'(Cache_Dir);
      Num_Workers := Natural'Min (Workers, Pool'Length);
      for I in 1 .. Num_Workers loop
         Pool (I).Start;
      end loop;
   end Start;

   procedure Shutdown is
   begin
      Jobs.Stop;
   end Shutdown;

   ------------------------------------------------------------------
   --  GL side (main thread)
   ------------------------------------------------------------------
   Program : GLuint := 0;
   EBO     : aliased GLuint := 0;
   Frame_No : Natural := 0;

   Vertex_Src : constant String :=
     "layout(location=0) in vec3 a_pos; layout(location=1) in vec3 a_normal;" &
     "layout(location=2) in vec2 a_uv;" & ASCII.LF &
     "uniform mat4 u_vp; uniform mat4 u_model;" & ASCII.LF &
     "out vec3 v_normal; out vec2 v_uv; out vec3 v_world;" & ASCII.LF &
     "void main() { vec4 w = u_model * vec4(a_pos, 1.0); v_world = w.xyz;" &
     " v_normal = mat3(u_model) * a_normal; v_uv = a_uv; gl_Position = u_vp * w; }";

   Fragment_Src : constant String :=
     Shaders.Fog_GLSL &
     "uniform sampler2D u_tex; uniform sampler2D u_lights; uniform vec3 u_sun; uniform vec3 u_sun_color;" &
     " uniform vec3 u_ambient; uniform float u_night; uniform float u_tile_m; uniform vec2 u_wave_origin;" &
     ASCII.LF & Shaders.Water_GLSL &
     "in vec3 v_normal; in vec2 v_uv; in vec3 v_world; out vec4 frag;" & ASCII.LF &
     "float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }" & ASCII.LF &
     "float noise(vec2 p) { vec2 i = floor(p), f = fract(p); f = f*f*(3.0-2.0*f);" &
     " return mix(mix(hash(i), hash(i+vec2(1,0)), f.x), mix(hash(i+vec2(0,1)), hash(i+vec2(1,1)), f.x), f.y); }" &
     ASCII.LF &
     "void main() { vec3 n = normalize(v_normal); float dist = length(v_world);" &
     " vec4 tx = texture(u_tex, v_uv); vec3 albedo = pow(tx.rgb, vec3(0.9)) * 1.25;" &
     --  detail texture: breaks up the blur of 10 m imagery close to the ground
     " vec2 dp = v_uv * u_tile_m;" &
     " float det = noise(dp * 0.35) * 0.5 + noise(dp * 1.7) * 0.3 + noise(dp * 6.0) * 0.2;" &
     " albedo *= mix(1.0, 0.78 + 0.44 * det, 1.0 - smoothstep(300.0, 2500.0, dist));" &
     " float d = max(dot(n, u_sun), 0.0);" &
     " vec3 c = albedo * (u_ambient + u_sun_color * (0.35 + 0.65 * d));" &
     --  night lights (VIIRS Black Marble): warm sodium glow where the satellite saw light
     " vec3 l = texture(u_lights, v_uv).rgb; float lum = dot(l, vec3(0.3, 0.5, 0.2));" &
     " float glow = smoothstep(0.16, 0.75, lum);" &
     --  only built-up areas glow: grey/brown in the day imagery, not fields, forest or water
     " float green = albedo.g - max(albedo.r, albedo.b);" &
     " float urban = clamp(1.0 - 8.0 * green, 0.0, 1.0) * smoothstep(0.10, 0.30, dot(albedo, vec3(0.33)));" &
     --  street-light sparkle close up, smooth glow far away
     " float sparkle = mix(0.15 + 3.0 * pow(noise(dp * 0.12), 5.0) + 0.6 * pow(noise(dp * 0.5), 8.0), 1.0," &
     "                     smoothstep(2000.0, 12000.0, dist));" &
     " c += vec3(1.0, 0.70, 0.38) * glow * urban * sparkle * 0.9 * u_night;" &
     --  sea: same shading as the OSM water polygons, so they blend seamlessly
     " float sea = smoothstep(0.35, 0.65, tx.a);" &
     " if (sea > 0.0) c = mix(c, water_color(u_wave_origin + vec2(v_uv.x, -v_uv.y) * u_tile_m, v_world), sea);" &
     " frag = vec4(apply_fog(c, dist * (1.0 - 0.5 * u_night)), 1.0); }";

   procedure Init_GL is
      type Index_Array is array (0 .. Num_Indices - 1) of aliased GLuint;
      pragma Convention (C, Index_Array);
      Idx : Index_Array;
      K   : Natural := 0;
      procedure Tri (A, B, C : Natural) is
      begin
         Idx (K) := GLuint (A);
         Idx (K + 1) := GLuint (B);
         Idx (K + 2) := GLuint (C);
         K := K + 3;
      end Tri;
      procedure Strip (E0, S0 : Natural; Step_E, Step_S : Natural) is
      begin
         for I in 0 .. Seg - 1 loop
            declare
               E1 : constant Natural := E0 + I * Step_E;
               E2 : constant Natural := E1 + Step_E;
               S1 : constant Natural := S0 + I * Step_S;
               S2 : constant Natural := S1 + Step_S;
            begin
               Tri (E1, S1, E2);
               Tri (E2, S1, S2);
            end;
         end loop;
      end Strip;
   begin
      Program := Shaders.Build (Vertex_Src, Fragment_Src, "a_pos,a_normal,a_uv");
      for J in 0 .. Seg - 1 loop
         for I in 0 .. Seg - 1 loop
            declare
               A : constant Natural := J * N + I;
            begin
               Tri (A, A + N, A + 1);
               Tri (A + 1, A + N, A + N + 1);
            end;
         end loop;
      end loop;
      Strip (0, N * N, 1, 1);                       --  north edge
      Strip (Seg * N, N * N + N, 1, 1);             --  south edge
      Strip (0, N * N + 2 * N, N, 1);               --  west edge
      Strip (Seg, N * N + 3 * N, N, 1);             --  east edge
      Gen_Buffers (1, EBO'Access);
      Bind_Buffer (GL_ELEMENT_ARRAY_BUFFER, EBO);
      Buffer_Data (GL_ELEMENT_ARRAY_BUFFER, GLsizeiptr (Num_Indices * 4), Idx'Address, GL_STATIC_DRAW);
      Bind_Buffer (GL_ELEMENT_ARRAY_BUFFER, 0);
   end Init_GL;

   procedure Upload (T : Tile_Access; D : Tile_Data_Access) is
      Stride : constant GLsizei := Floats_Per_Vertex * 4;
   begin
      Gen_Vertex_Arrays (1, T.VAO'Access);
      Bind_Vertex_Array (T.VAO);
      Gen_Buffers (1, T.VBO'Access);
      Bind_Buffer (GL_ARRAY_BUFFER, T.VBO);
      Buffer_Data (GL_ARRAY_BUFFER, GLsizeiptr (D.Verts'Length * 4), D.Verts.all'Address, GL_STATIC_DRAW);
      Vertex_Attrib_Pointer (0, 3, GL_FLOAT, GL_FALSE, Stride, System'To_Address (0));
      Enable_Vertex_Attrib_Array (0);
      Vertex_Attrib_Pointer (1, 3, GL_FLOAT, GL_FALSE, Stride, System'To_Address (12));
      Enable_Vertex_Attrib_Array (1);
      Vertex_Attrib_Pointer (2, 2, GL_FLOAT, GL_FALSE, Stride, System'To_Address (24));
      Enable_Vertex_Attrib_Array (2);
      Bind_Buffer (GL_ELEMENT_ARRAY_BUFFER, EBO);
      Bind_Vertex_Array (0);

      Gen_Textures (1, T.Tex'Access);
      Bind_Texture (GL_TEXTURE_2D, T.Tex);
      Pixel_Store_I (GL_UNPACK_ALIGNMENT, 1);
      Tex_Image_2D (GL_TEXTURE_2D, 0, GL_RGBA8, GLsizei (D.Img.Width), GLsizei (D.Img.Height), 0,
                    GL_RGBA, GL_UNSIGNED_BYTE, D.Rgba.all'Address);
      Generate_Mipmap (GL_TEXTURE_2D);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
      Tex_Parameter_F (GL_TEXTURE_2D, GL_TEXTURE_MAX_ANISOTROPY, 8.0);
      Bind_Texture (GL_TEXTURE_2D, 0);

      Gen_Textures (1, T.Light_Tex'Access);
      Bind_Texture (GL_TEXTURE_2D, T.Light_Tex);
      Tex_Image_2D (GL_TEXTURE_2D, 0, GL_RGB8, GLsizei (D.Lights.Width), GLsizei (D.Lights.Height), 0,
                    GL_RGB, GL_UNSIGNED_BYTE, D.Lights.Pixels.all'Address);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
      Tex_Parameter_I (GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
      Bind_Texture (GL_TEXTURE_2D, 0);
      declare
         Lat, Lon : Real;
      begin
         Tile_To_LatLon (Real (D.Id.X) + 0.5, Real (D.Id.Y) + 0.5, D.Id.Z, Lat, Lon);
         T.Width_M := Tile_Width_M (D.Id.Z, Lat);
         declare
            Lat_N, Lon_W : Real;
            E, N : Real;
         begin
            Tile_To_LatLon (Real (D.Id.X), Real (D.Id.Y), D.Id.Z, Lat_N, Lon_W);
            E := Lon_W * 111_320.0 * Cos (Lat * Deg);
            N := Lat_N * 110_540.0;
            T.Wave_E := E - 4096.0 * Real'Floor (E / 4096.0);
            T.Wave_N := N - 4096.0 * Real'Floor (N / 4096.0);
         end;
      end;

      T.Center := D.Center;
      T.Heights := D.Heights;
      T.State := Ready;
   end Upload;

   procedure Release (T : in out Tile_Access) is
   begin
      if T.State = Ready then
         Delete_Vertex_Arrays (1, T.VAO'Access);
         Delete_Buffers (1, T.VBO'Access);
         Delete_Textures (1, T.Tex'Access);
         Delete_Textures (1, T.Light_Tex'Access);
      end if;
      Free (T);
   end Release;

   procedure Update (Cam_Lat, Cam_Lon, Cam_Alt : Real) is
      Cam    : constant Vec3 := To_ECEF ((Cam_Lat, Cam_Lon, Cam_Alt));
      Wanted : Job_Vectors.Vector;

      function Request (Id : Tile_Id; Prio : Real) return Tile_Access is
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
         if T.State = Queued then
            Wanted.Append ((Id, Prio));
         end if;
         return T;
      end Request;

      procedure Visit (Id : Tile_Id) is
         Lat, Lon : Real;
         Center   : Vec3;
         Dist, Width : Real;
         T : Tile_Access;
      begin
         Tile_To_LatLon (Real (Id.X) + 0.5, Real (Id.Y) + 0.5, Id.Z, Lat, Lon);
         Center := To_ECEF ((Lat, Lon, 0.0));
         Dist := Length (Center - Cam);
         Width := Tile_Width_M (Id.Z, Lat);
         T := Request (Id, Real (Id.Z) * 1.0E7 + Dist);
         if T.State /= Ready then
            return;
         end if;
         if Id.Z < Max_Zoom and then Dist < Split_K * Width then
            declare
               All_Ready : Boolean := True;
            begin
               for Dy in 0 .. 1 loop
                  for Dx in 0 .. 1 loop
                     declare
                        C : constant Tile_Id := (Id.Z + 1, Id.X * 2 + Dx, Id.Y * 2 + Dy);
                     begin
                        if Request (C, Real (C.Z) * 1.0E7 + Dist).State /= Ready then
                           All_Ready := False;
                        end if;
                     end;
                  end loop;
               end loop;
               if All_Ready then
                  for Dy in 0 .. 1 loop
                     for Dx in 0 .. 1 loop
                        Visit ((Id.Z + 1, Id.X * 2 + Dx, Id.Y * 2 + Dy));
                     end loop;
                  end loop;
                  return;
               end if;
            end;
         end if;
         Draw_List.Append (T);
      end Visit;

      Root : constant Tile_Id := Tile_Of (Cam_Lat, Cam_Lon, Min_Zoom);
      Side : constant Integer := 2 ** Min_Zoom;
      D    : Tile_Data_Access;
      Upload_Start : constant Ada.Real_Time.Time := Ada.Real_Time.Clock;
      use type Ada.Real_Time.Time; use type Ada.Real_Time.Time_Span;
   begin
      Frame_No := Frame_No + 1;

      --  integrate finished tiles: at most ~3 ms of uploads per frame (always at least one)
      for I in 1 .. 12 loop
         exit when I > 1 and then Ada.Real_Time.Clock - Upload_Start > Ada.Real_Time.Microseconds (3_000);
         Results.Get (D);
         exit when D = null;
         declare
            C : constant Tile_Maps.Cursor := Tiles.Find (D.Id);
            T : Tile_Access;
         begin
            if Tile_Maps.Has_Element (C) then
               T := Tile_Maps.Element (C);
            else
               T := new Tile;
               T.Id := D.Id;
               T.Last_Used := Frame_No;
               Tiles.Insert (D.Id, T);
            end if;
            if T.State = Queued then
               Upload (T, D);
            end if;
         end;
         Free (D.Verts);
         Free (D.Img);
         Free (D.Lights);
         Free_Bytes (D.Water);
         Free_Bytes (D.Rgba);
         Free (D);
      end loop;

      Draw_List.Clear;
      for Dy in -1 .. 1 loop
         for Dx in -1 .. 1 loop
            if Root.Y + Dy in 0 .. Side - 1 then
               Visit ((Min_Zoom, (Root.X + Dx) mod Side, Root.Y + Dy));
            end if;
         end loop;
      end loop;
      Jobs.Replace (Wanted);

      --  forget stale queued requests; evict old tiles when the cache grows
      declare
         Old : Tile_Lists.Vector;
      begin
         for T of Tiles loop
            if (T.State = Queued and then T.Last_Used /= Frame_No)
              or else (Tiles.Length > 1200 and then T.Last_Used + 600 < Frame_No)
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

   procedure Draw is
      use Render_Ctx;
      F : Frame_State renames Render_Ctx.Frame;
   begin
      Use_Program (Program);
      Shaders.Set (Program, "u_vp", F.VP);
      Shaders.Set (Program, "u_sun", Float (F.Sun_Dir.X), Float (F.Sun_Dir.Y), Float (F.Sun_Dir.Z));
      Shaders.Set (Program, "u_sun_color", Float (F.Sun_Color.X), Float (F.Sun_Color.Y), Float (F.Sun_Color.Z));
      Shaders.Set (Program, "u_ambient", Float (F.Ambient.X), Float (F.Ambient.Y), Float (F.Ambient.Z));
      Shaders.Set (Program, "u_fog_color", Float (F.Fog_Color.X), Float (F.Fog_Color.Y), Float (F.Fog_Color.Z));
      Shaders.Set (Program, "u_fog_dist", Float (F.Fog_Dist));
      Shaders.Set_Int (Program, "u_tex", 0);
      Shaders.Set_Int (Program, "u_lights", 1);
      Shaders.Set (Program, "u_night", Float (Night));
      Shaders.Set (Program, "u_zenith", Float (F.Sky_Zenith.X), Float (F.Sky_Zenith.Y), Float (F.Sky_Zenith.Z));
      Shaders.Set (Program, "u_time", Float (F.Time_S));
      Active_Texture (GL_TEXTURE0);
      for T of Draw_List loop
         Shaders.Set (Program, "u_model", Model (T.Center));
         Shaders.Set (Program, "u_tile_m", Float (T.Width_M));
         Uniform_2f (Shaders.Loc (Program, "u_wave_origin"), GLfloat (T.Wave_E), GLfloat (T.Wave_N));
         Active_Texture (GL_TEXTURE0 + 1);
         Bind_Texture (GL_TEXTURE_2D, T.Light_Tex);
         Active_Texture (GL_TEXTURE0);
         Bind_Texture (GL_TEXTURE_2D, T.Tex);
         Bind_Vertex_Array (T.VAO);
         Draw_Elements (GL_TRIANGLES, Num_Indices, GL_UNSIGNED_INT, System.Null_Address);
      end loop;
      Bind_Vertex_Array (0);
   end Draw;

   procedure Height_At (Lat, Lon : Real; H : out Real; Known : out Boolean) is
   begin
      for Z in reverse Min_Zoom .. Max_Zoom loop
         declare
            Id : constant Tile_Id := Tile_Of (Lat, Lon, Z);
            C  : constant Tile_Maps.Cursor := Tiles.Find (Id);
         begin
            if Tile_Maps.Has_Element (C) and then Tile_Maps.Element (C).State = Ready then
               declare
               begin
                  H := Grid_Height (Tile_Maps.Element (C).Heights, Id, Lat, Lon);
                  Known := True;
                  return;
               end;
            end if;
         end;
      end loop;
      H := 0.0;
      Known := False;
   end Height_At;

   function Detail_At (Lat, Lon : Real) return Natural is
   begin
      for Z in reverse Min_Zoom .. Max_Zoom loop
         declare
            C : constant Tile_Maps.Cursor := Tiles.Find (Tile_Of (Lat, Lon, Z));
         begin
            if Tile_Maps.Has_Element (C) and then Tile_Maps.Element (C).State = Ready then
               return Z;
            end if;
         end;
      end loop;
      return 0;
   end Detail_At;

   --  decoded zoom-12 elevation tiles for Sample_Elevation (guarded by Raw_Lock)
   type Height_Pixels is array (0 .. 255, 0 .. 255) of Float;
   type Raw_Heights is record
      H    : Height_Pixels := (others => (others => 0.0));
      Near : Zone_Vectors.Vector;     --  flatten zones that can affect this tile
   end record;
   type Raw_Heights_Access is access Raw_Heights;
   package Raw_Maps is new Ada.Containers.Hashed_Maps (Tile_Id, Raw_Heights_Access, Hash, "=");
   Raw_Cache : Raw_Maps.Map;

   --  Sample_Elevation is called from the main thread and the runway builder task;
   --  the lock is held outside any protected action, so file and network I/O are fine
   protected Raw_Lock is
      entry Seize;
      procedure Release;
   private
      Busy : Boolean := False;
   end Raw_Lock;

   protected body Raw_Lock is
      entry Seize when not Busy is
      begin
         Busy := True;
      end Seize;
      procedure Release is
      begin
         Busy := False;
      end Release;
   end Raw_Lock;

   function Sample_Elevation_Unlocked (Lat, Lon : Real) return Real is
      Z  : constant := 12;
      Id : constant Tile_Id := Tile_Of (Lat, Lon, Z);
      C  : constant Raw_Maps.Cursor := Raw_Cache.Find (Id);
      R  : Raw_Heights_Access;
      TX, TY : Real;
      H  : Real;
   begin
      if Raw_Maps.Has_Element (C) then
         R := Raw_Maps.Element (C);
      else
         R := new Raw_Heights;
         declare
            Clat, Clon : Real;
            Path : constant String := Path_Of ("terrarium", "png", Id);
            Img  : Image;
         begin
            if Ensure (Terrarium_URL (Id), Path) and then Load_RGB (Path, Img) then
               if Img.Width = 256 and Img.Height = 256 then
                  for Y in 0 .. 255 loop
                     for X in 0 .. 255 loop
                        declare
                           O : constant Natural := (Y * 256 + X) * 3;
                        begin
                           R.H (X, Y) := Float (Img.Pixels (O)) * 256.0 + Float (Img.Pixels (O + 1))
                             + Float (Img.Pixels (O + 2)) / 256.0 - 32768.0;
                        end;
                     end loop;
                  end loop;
               end if;
               Free (Img);
            end if;
            Tile_To_LatLon (Real (Id.X) + 0.5, Real (Id.Y) + 0.5, Z, Clat, Clon);
            for Zn of Zones loop
               if Distance (Clat, Clon, Zn.Lat, Zn.Lon) < Zn.Radius + Blend + Tile_Width_M (Z, Clat) then
                  R.Near.Append (Zn);
               end if;
            end loop;
         end;
         Raw_Cache.Insert (Id, R);
      end if;
      Tile_Coords (Lat, Lon, Z, TX, TY);
      declare
         Px : constant Real := Clamp ((TX - Real (Id.X)) * 256.0 - 0.5, 0.0, 254.999);
         Py : constant Real := Clamp ((TY - Real (Id.Y)) * 256.0 - 0.5, 0.0, 254.999);
         X0 : constant Natural := Natural (Real'Floor (Px));
         Y0 : constant Natural := Natural (Real'Floor (Py));
         Fx : constant Real := Px - Real (X0);
         Fy : constant Real := Py - Real (Y0);
      begin
         H := (Real (R.H (X0, Y0)) * (1.0 - Fx) + Real (R.H (X0 + 1, Y0)) * Fx) * (1.0 - Fy)
           + (Real (R.H (X0, Y0 + 1)) * (1.0 - Fx) + Real (R.H (X0 + 1, Y0 + 1)) * Fx) * Fy;
      end;
      return Apply_Zones (Lat, Lon, Real'Max (H, 0.0), R.Near);
   end Sample_Elevation_Unlocked;

   function Sample_Elevation (Lat, Lon : Real) return Real is
      H : Real;
   begin
      Raw_Lock.Seize;
      H := Sample_Elevation_Unlocked (Lat, Lon);
      Raw_Lock.Release;
      return H;
   exception
      when others =>
         Raw_Lock.Release;
         raise;
   end Sample_Elevation;

   function Tiles_Loaded return Natural is
      Count : Natural := 0;
   begin
      for T of Tiles loop
         if T.State = Ready then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Tiles_Loaded;

   function Tiles_Pending return Natural is (Jobs.Pending);
end Terrain;
