-- ***************************************************************************
--                     Ada Flight Simulator - Mvt_Test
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

--  Vector tile decoder and polygon-with-holes triangulation checks
with Ada.Text_IO;  use Ada.Text_IO;
with Ada.Containers.Indefinite_Ordered_Maps;
with MVT;          use MVT;
with Image_IO;     use Image_IO;
with Triangulate;  use Triangulate;
with Ada.Directories;
with Ada.Strings.Fixed;
with Net;

procedure Mvt_Test is
   package Counts is new Ada.Containers.Indefinite_Ordered_Maps (String, Natural);
   C : Counts.Map;
   Heights : Natural := 0;
   Holes   : Natural := 0;
   procedure Handle (Layer : String; F : Feature) is
   begin
      if C.Contains (Layer) then
         C.Replace (Layer, C.Element (Layer) + 1);
      else
         C.Insert (Layer, 1);
      end if;
      if Layer = "building" and then Get_Num (F, "render_height", -1.0) > 0.0 then
         Heights := Heights + 1;
      end if;
      for P of F.Polys loop
         Holes := Holes + Natural (P.Holes.Length);
      end loop;
   end Handle;
   --  OSM data is not shipped: the sample tile (Copenhagen airport, z14) is
   --  downloaded from OpenFreeMap into the cache on first run
   function Sample_Path return String is
      Path : constant String := "cache/vt/14/8763/5128.pbf";
   begin
      if not Ada.Directories.Exists (Path) then
         declare
            use Ada.Strings.Fixed;
            J : constant String := Net.Fetch_String ("https://tiles.openfreemap.org/planet");
            P : constant Natural := Index (J, """tiles"":[""");
         begin
            if P = 0 then
               raise Program_Error with "offline: cannot fetch the sample vector tile";
            end if;
            declare
               B : constant Positive := P + 10;
               E : constant Natural := Index (J (B .. J'Last), """");
               T : constant String := J (B .. E - 1);
               Z : constant Natural := Index (T, "{z}/{x}/{y}");
            begin
               if not Net.Fetch_File (T (T'First .. Z - 1) & "14/8763/5128" & T (Z + 11 .. T'Last), Path) then
                  raise Program_Error with "could not download the sample vector tile";
               end if;
            end;
         end;
      end if;
      return Path;
   end Sample_Path;

   Data : constant Byte_Array_Access := Read_File (Sample_Path);
begin
   Decode (Data.all, "", Handle'Access);
   for Cur in C.Iterate loop
      Put_Line (Counts.Key (Cur) & Natural'Image (Counts.Element (Cur)));
   end loop;
   Put_Line ("buildings with render_height:" & Heights'Image & "   polygon holes:" & Holes'Image);

   --  10x10 square with a 4x4 hole: area 84 -> 8 triangles
   declare
      O, H : Point_Vectors.Vector;
      Hs   : Ring_Vectors.Vector;
      Pts  : Point_Vectors.Vector;
      Tris : Tri_Vectors.Vector;
      A    : Long_Float := 0.0;
   begin
      O.Append ((0.0, 0.0)); O.Append ((10.0, 0.0)); O.Append ((10.0, 10.0)); O.Append ((0.0, 10.0));
      H.Append ((3.0, 3.0)); H.Append ((7.0, 3.0)); H.Append ((7.0, 7.0)); H.Append ((3.0, 7.0));
      Hs.Append (H);
      Run_With_Holes (O, Hs, Pts, Tris);
      for T of Tris loop
         A := A + Area ((Pts (T.A), Pts (T.B), Pts (T.C)));
      end loop;
      Put_Line ("square with hole:" & Tris.Length'Image & " triangles, area" & Long_Float'Image (A)
                & (if abs (A - 84.0) < 1.0E-6 then "  OK" else "  WRONG"));
   end;
end Mvt_Test;
