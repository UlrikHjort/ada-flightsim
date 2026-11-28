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

--  Worldwide OpenStreetMap scenery from OpenFreeMap vector tiles (OpenMapTiles
--  schema, zoom 14), streamed around the aircraft:
--    buildings (real heights, colours, courtyards; lit windows at night),
--    forests (instanced 3-D trees), water (reflective animated surface),
--    taxiways and aprons, and street lights along roads at night.
--  Tiles are downloaded once into cache/vt/ and built by worker tasks.
--  Data (c) OpenStreetMap contributors (ODbL), tiles by OpenFreeMap.
with Math3D; use Math3D;

package Vector_Tiles is
   procedure Start (Cache_Dir : String; Workers : Positive := 3);
   procedure Init_GL;

   --  Per frame: request / unload tiles around the camera, upload finished ones
   procedure Update (Cam_Lat, Cam_Lon, AGL : Real);
   procedure Draw;          --  water, taxiways/aprons, buildings, trees
   procedure Draw_Lights;   --  street lights (night)
   procedure Shutdown;

   Night   : Real := 0.0;   --  0 day .. 1 night
   Enabled : Boolean := False;

   --  Path of a cached vector tile of any zoom, downloaded first if needed;
   --  "" when unavailable (offline, or OSM scenery not started).  Safe for tasks.
   function Cached_Tile (Z, X, Y : Natural) return String;

   function Tiles_Loaded return Natural;
   function Tiles_Pending return Natural;
end Vector_Tiles;
