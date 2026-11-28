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

--  Ships around the aircraft: car ferries on the real ferry routes from
--  OpenStreetMap (OpenMapTiles "ferry" lines in zoom-10 vector tiles, found
--  by a background task for the area around the camera, anywhere on Earth)
--  and cargo ships on the hand-made shipping lanes in data/sea/lanes.txt.
--  The ships themselves move with Movers; the level is Activity.Ships.
package Sea_Life is

   --  Data_Dir: for data/sea/lanes.txt.  Ferries need the OSM vector tiles (Vector_Tiles.Start).
   procedure Start (Data_Dir : String);

   --  per frame (main thread)
   procedure Update (Cam_Lat, Cam_Lon : Long_Float);

   function Ferry_Routes return Natural;
end Sea_Life;
