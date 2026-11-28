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

   function Tiles_Loaded return Natural;
   function Tiles_Pending return Natural;
end Vector_Tiles;
