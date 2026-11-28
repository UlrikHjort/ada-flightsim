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

--  Global terrain: a quadtree of Web-Mercator tiles (zoom 7..13).
--  Elevation: AWS Terrain Tiles (Terrarium PNG, Mapzen/Tilezen, global).
--  Imagery:   EOX Sentinel-2 cloudless (global, 10 m), (c) EOX IT Services,
--             contains modified Copernicus Sentinel data, CC BY-NC-SA 4.0.
--  Everything is cached in cache/tiles/ so it is downloaded only once.
with Math3D; use Math3D;
with Geo;

package Terrain is

   --  Areas forced to a fixed elevation (airports), registered before Start
   procedure Add_Flat_Zone (Lat, Lon, Radius, Elevation : Real);

   procedure Start (Cache_Dir : String; Workers : Positive := 6);  --  starts download tasks
   procedure Shutdown;

   --  GL resources; call with the GL context current
   procedure Init_GL;

   --  Per frame: choose LOD tiles around the camera, upload finished tiles, draw
   procedure Update (Cam_Lat, Cam_Lon, Cam_Alt : Real);
   procedure Draw;

   Night : Real := 0.0;   --  0 day .. 1 night: city lights from NASA Black Marble

   --  Ground elevation (m) at a point, using the finest loaded tile.
   --  Known = False if no tile covering the point is loaded yet.
   procedure Height_At (Lat, Lon : Real; H : out Real; Known : out Boolean);

   --  Zoom level of the finest loaded tile at a point (0 = none)
   function Detail_At (Lat, Lon : Real) return Natural;

   --  Elevation straight from the zoom-12 elevation tiles (downloading if
   --  needed), with airport flattening applied.  Main thread only; used to
   --  place buildings and other scenery when it is built.
   function Sample_Elevation (Lat, Lon : Real) return Real;

   --  Thread-safe ground height that matches the finest (zoom 14) terrain mesh
   --  exactly; each task keeps its own cache.  Used to place buildings, trees, water.
   type Height_Cache is limited private;
   function Mesh_Height (C : in out Height_Cache; Lat, Lon : Real) return Real;

   function Tiles_Loaded return Natural;
   function Tiles_Pending return Natural;
private
   type Height_Grid is array (0 .. 32, 0 .. 32) of Float;   --  (I = column/east, J = row/south)
   type Cache_Entry is record
      Id    : Geo.Tile_Id;
      Grid  : Height_Grid;
      Used  : Natural := 0;
      Valid : Boolean := False;
   end record;
   type Cache_Array is array (1 .. 6) of Cache_Entry;
   type Height_Cache is limited record
      Entries : Cache_Array;
      Clock   : Natural := 0;
   end record;
end Terrain;
