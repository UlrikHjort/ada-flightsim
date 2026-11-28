-- ***************************************************************************
--                     Ada Flight Simulator - Sea_Life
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

with Ada.Containers.Vectors;
with Ada.Text_IO;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Math3D;          use Math3D;
with Geo;             use Geo;
with MVT;
with Image_IO;
with Triangulate;     use Triangulate;
with Vector_Tiles;
with Movers;
with Activity;

package body Sea_Life is

   use type Ada.Containers.Count_Type;
   use type MVT.Geom_Kind;
   use type Image_IO.Byte_Array_Access;
   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Image_IO.Byte_Array, Image_IO.Byte_Array_Access);

   type LatLon is record
      Lat, Lon : Real;
   end record;
   package LL_Vectors is new Ada.Containers.Vectors (Positive, LatLon);
   package Route_Vectors is new Ada.Containers.Vectors (Positive, LL_Vectors.Vector, LL_Vectors."=");
   type Routes_Access is access Route_Vectors.Vector;
   procedure Free is new Ada.Unchecked_Deallocation (Route_Vectors.Vector, Routes_Access);

   Ferry_Tints : constant array (0 .. 3) of Vec3 :=
     ((0.08, 0.12, 0.30), (0.68, 0.08, 0.08), (0.10, 0.34, 0.55), (0.12, 0.12, 0.14));

   --  lane in a local frame at the first point, sub-divided every <= 400 m so the
   --  lane follows the curvature of the Earth on long routes
   procedure Add_Route (Owner : String; Pts : LL_Vectors.Vector; Kind : Movers.Mix;
                        Speed_Kmh, Spacing_M, Side_M : Real; Tint : Vec3) is
      O    : constant Vec3 := To_ECEF ((Pts (1).Lat, Pts (1).Lon, 0.0));
      E2L  : constant Mat3 := ECEF_To_ENU (Pts (1).Lat, Pts (1).Lon);
      Loc  : Movers.Point_Vectors.Vector;
   begin
      for I in 1 .. Natural (Pts.Length) - 1 loop
         declare
            A : constant LatLon := Pts (I);
            B : constant LatLon := Pts (I + 1);
            N : constant Positive :=
              Positive'Max (1, Integer (Real'Ceiling (Distance (A.Lat, A.Lon, B.Lat, B.Lon) / 400.0)));
         begin
            for K in 0 .. N - (if I = Natural (Pts.Length) - 1 then 0 else 1) loop
               declare
                  T : constant Real := Real (K) / Real (N);
               begin
                  Loc.Append (E2L * (To_ECEF ((A.Lat + (B.Lat - A.Lat) * T, A.Lon + (B.Lon - A.Lon) * T, 0.0)) - O));
               end;
            end loop;
         end;
      end loop;
      Movers.Add_Lane (Owner, Activity.Ships, Kind, O, Transpose (E2L), Loc, Speed_Kmh, Spacing_M, Side_M, Tint);
   end Add_Route;

   function Reversed (P : LL_Vectors.Vector) return LL_Vectors.Vector is
      R : LL_Vectors.Vector;
   begin
      for I in reverse 1 .. Natural (P.Length) loop
         R.Append (P (I));
      end loop;
      return R;
   end Reversed;

   function Route_Length (P : LL_Vectors.Vector) return Real is
      L : Real := 0.0;
   begin
      for I in 1 .. Natural (P.Length) - 1 loop
         L := L + Distance (P (I).Lat, P (I).Lon, P (I + 1).Lat, P (I + 1).Lon);
      end loop;
      return L;
   end Route_Length;

   ------------------------------------------------------------------
   --  shipping lanes (data/sea/lanes.txt)
   ------------------------------------------------------------------
   procedure Load_Lanes (Path : String) is
      use Ada.Text_IO;
      use Ada.Strings.Fixed;
      F : File_Type;
      Pts : LL_Vectors.Vector;
      Speed, Spacing : Real := 0.0;
      In_Lane : Boolean := False;
      Count : Natural := 0;
      procedure Finish is
      begin
         if In_Lane and then Pts.Length >= 2 then
            Add_Route ("shipping", Pts, Movers.Shipping, Speed * 1.852, Spacing * 1000.0, 350.0, (0.4, 0.1, 0.1));
            Add_Route ("shipping", Reversed (Pts), Movers.Shipping, Speed * 1.852, Spacing * 1000.0, 350.0,
                       (0.4, 0.1, 0.1));
            Count := Count + 1;
         end if;
         Pts.Clear;
         In_Lane := False;
      end Finish;
   begin
      if not Ada.Directories.Exists (Path) then
         return;
      end if;
      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            L : constant String := Trim (Get_Line (F), Ada.Strings.Both);
         begin
            if L'Length = 0 then
               Finish;
            elsif L (L'First) = '#' then
               null;
            elsif L'Length > 5 and then L (L'First .. L'First + 4) = "lane " then
               Finish;
               declare
                  --  lane NAME SPEED SPACING
                  S1 : constant Natural := Index (L, " ", L'First + 5);
                  S2 : constant Natural := Index (L, " ", S1 + 1);
               begin
                  Speed := Real'Value (L (S1 + 1 .. S2 - 1) & ".0");
                  Spacing := Real'Value (L (S2 + 1 .. L'Last) & ".0");
                  In_Lane := True;
               end;
            elsif In_Lane then
               declare
                  Sp : constant Natural := Index (L, " ");
               begin
                  Pts.Append ((Real'Value (L (L'First .. Sp - 1)), Real'Value (Trim (L (Sp + 1 .. L'Last), Ada.Strings.Both))));
               end;
            end if;
         exception
            when Constraint_Error =>
               Put_Line (Path & ": bad line ignored: " & L);
         end;
      end loop;
      Finish;
      Close (F);
      Put_Line ("Sea: " & Count'Image & " shipping lane(s)");
   end Load_Lanes;

   ------------------------------------------------------------------
   --  ferry routes from zoom-10 vector tiles (background task)
   ------------------------------------------------------------------
   Ferry_Zoom : constant := 10;

   protected Box is
      procedure Request (T : Tile_Id);
      entry Wait (T : out Tile_Id);
      procedure Deliver (R : Routes_Access);
      procedure Collect (R : out Routes_Access);
   private
      Wanted  : Tile_Id;
      Pending : Boolean := False;
      Result  : Routes_Access;
   end Box;

   protected body Box is
      procedure Request (T : Tile_Id) is
      begin
         Wanted := T;
         Pending := True;
      end Request;
      entry Wait (T : out Tile_Id) when Pending is
      begin
         T := Wanted;
         Pending := False;
      end Wait;
      procedure Deliver (R : Routes_Access) is
      begin
         Free (Result);
         Result := R;
      end Deliver;
      procedure Collect (R : out Routes_Access) is
      begin
         R := Result;
         Result := null;
      end Collect;
   end Box;

   --  pieces of ferry lines in a 3x3 block of tiles, each clipped to its own tile,
   --  joined where they meet at tile edges
   function Find_Routes (Centre : Tile_Id) return Routes_Access is
      Pieces : Route_Vectors.Vector;
      Side   : constant Integer := 2 ** Ferry_Zoom;
   begin
      for Dy in -1 .. 1 loop
         for Dx in -1 .. 1 loop
            declare
               TX : constant Integer := (Centre.X + Dx) mod Side;
               TY : constant Integer := Centre.Y + Dy;
            begin
               if TY in 0 .. Side - 1 then
                  declare
                     Path : constant String := Vector_Tiles.Cached_Tile (Ferry_Zoom, TX, TY);
                     Data : Image_IO.Byte_Array_Access;
                     procedure Handle (Layer : String; F : MVT.Feature) is
                        pragma Unreferenced (Layer);
                        E : constant Real := F.Extent;
                        function LL (P : Point2) return LatLon is
                           R : LatLon;
                        begin
                           Tile_To_LatLon (Real (TX) + P.X / E, Real (TY) + P.Y / E, Ferry_Zoom, R.Lat, R.Lon);
                           return R;
                        end LL;
                        function Inside (P : Point2) return Boolean is
                          (P.X >= 0.0 and then P.X <= E and then P.Y >= 0.0 and then P.Y <= E);
                        --  point where segment A->B leaves/enters the tile square
                        function Cross_Edge (A, B : Point2) return Point2 is
                           T : Real := 1.0;
                           procedure Clip (Pa, Pb, Lim : Real) is
                           begin
                              if (Pa - Lim) * (Pb - Lim) < 0.0 then
                                 T := Real'Min (T, (Lim - Pa) / (Pb - Pa));
                              end if;
                           end Clip;
                        begin
                           Clip (A.X, B.X, 0.0);
                           Clip (A.X, B.X, E);
                           Clip (A.Y, B.Y, 0.0);
                           Clip (A.Y, B.Y, E);
                           return (A.X + (B.X - A.X) * T, A.Y + (B.Y - A.Y) * T);
                        end Cross_Edge;
                     begin
                        if F.Kind /= MVT.Line or else MVT.Get (F, "class") /= "ferry" then
                           return;
                        end if;
                        for Part of F.Lines loop
                           declare
                              Cur : LL_Vectors.Vector;
                           begin
                              for I in 1 .. Natural (Part.Length) loop
                                 declare
                                    P : constant Point2 := Part (I);
                                 begin
                                    if Inside (P) then
                                       if Cur.Is_Empty and then I > 1 then
                                          Cur.Append (LL (Cross_Edge (P, Part (I - 1))));
                                       end if;
                                       Cur.Append (LL (P));
                                    elsif not Cur.Is_Empty then
                                       Cur.Append (LL (Cross_Edge (Part (I - 1), P)));
                                       Pieces.Append (Cur);
                                       Cur.Clear;
                                    end if;
                                 end;
                              end loop;
                              if Cur.Length >= 2 then
                                 Pieces.Append (Cur);
                              end if;
                           end;
                        end loop;
                     end Handle;
                  begin
                     if Path /= "" then
                        Data := MVT.Read_File (Path);
                        if Data /= null then
                           MVT.Decode (Data.all, "transportation", Handle'Access);
                           Free_Bytes (Data);
                        end if;
                     end if;
                  end;
               end if;
            end;
         end loop;
      end loop;

      --  join pieces end to end (either orientation)
      declare
         R    : constant Routes_Access := new Route_Vectors.Vector;
         Used : array (1 .. Natural (Pieces.Length)) of Boolean := (others => False);
         function Close (A, B : LatLon) return Boolean is (Distance (A.Lat, A.Lon, B.Lat, B.Lon) < 20.0);
      begin
         for I in Used'Range loop
            if not Used (I) then
               declare
                  Route : LL_Vectors.Vector := Pieces (I);
                  Grew  : Boolean := True;
               begin
                  Used (I) := True;
                  while Grew loop
                     Grew := False;
                     for J in Used'Range loop
                        if not Used (J) then
                           declare
                              P : constant LL_Vectors.Vector := Pieces (J);
                           begin
                              if Close (Route.Last_Element, P.First_Element) then
                                 for K in 2 .. Natural (P.Length) loop
                                    Route.Append (P (K));
                                 end loop;
                              elsif Close (Route.Last_Element, P.Last_Element) then
                                 for K in reverse 1 .. Natural (P.Length) - 1 loop
                                    Route.Append (P (K));
                                 end loop;
                              elsif Close (Route.First_Element, P.Last_Element) then
                                 for K in reverse 1 .. Natural (P.Length) - 1 loop
                                    Route.Prepend (P (K));
                                 end loop;
                              elsif Close (Route.First_Element, P.First_Element) then
                                 for K in 2 .. Natural (P.Length) loop
                                    Route.Prepend (P (K));
                                 end loop;
                              else
                                 goto Next;
                              end if;
                              Used (J) := True;
                              Grew := True;
                           end;
                        end if;
                        <<Next>>
                     end loop;
                  end loop;
                  if Route_Length (Route) > 1_000.0 then
                     R.Append (Route);
                  end if;
               end;
            end if;
         end loop;
         return R;
      end;
   end Find_Routes;

   task Finder is
      entry Go;
   end Finder;

   task body Finder is
      T : Tile_Id;
   begin
      select
         accept Go;
      or
         terminate;
      end select;
      loop
         Box.Wait (T);
         begin
            Box.Deliver (Find_Routes (T));
         exception
            when others =>
               null;
         end;
      end loop;
   end Finder;

   Started   : Boolean := False;
   Last_Tile : Tile_Id := (Z => 0, X => -1, Y => -1);
   N_Routes  : Natural := 0;

   procedure Start (Data_Dir : String) is
   begin
      Load_Lanes (Data_Dir & "/sea/lanes.txt");
      if not Started then
         Started := True;
         Finder.Go;
      end if;
   end Start;

   procedure Update (Cam_Lat, Cam_Lon : Long_Float) is
      use Activity;
      T : constant Tile_Id := Tile_Of (Cam_Lat, Cam_Lon, Ferry_Zoom);
      R : Routes_Access;
   begin
      if not Started or else Levels (Ships) = Off then
         return;
      end if;
      if T /= Last_Tile then
         Last_Tile := T;
         Box.Request (T);
      end if;
      Box.Collect (R);
      if R /= null then
         Movers.Remove_Owner ("ferries");
         N_Routes := Natural (R.Length);
         for I in 1 .. Natural (R.Length) loop
            declare
               Tint : constant Vec3 := Ferry_Tints ((I * 7) mod 4);
               Len  : constant Real := Route_Length (R.all (I));
               --  short crossings run all day (a ferry every ~15 min); long routes a few times a day,
               --  so about one ship per direction in the 75 km around the camera at the medium level
               Gap  : constant Real := (if Len < 20_000.0 then 6_000.0 else Real'Max (40_000.0, Len * 1.5));
            begin
               Add_Route ("ferries", R.all (I), Movers.Ferry_Route, 26.0, Gap, 90.0, Tint);
               Add_Route ("ferries", Reversed (R.all (I)), Movers.Ferry_Route, 26.0, Gap, 90.0, Tint);
            end;
         end loop;
         if N_Routes > 0 then
            Ada.Text_IO.Put_Line ("Sea:" & N_Routes'Image & " ferry route(s) nearby");
         end if;
         Free (R);
      end if;
   end Update;

   function Ferry_Routes return Natural is (N_Routes);
end Sea_Life;
