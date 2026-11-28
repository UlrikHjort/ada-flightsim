--  Geodesy: WGS84 ellipsoid, ECEF, local East-North-Up frames and
--  Web-Mercator ("slippy map") tile maths used for all global data sources.
with Math3D; use Math3D;

package Geo is

   A_WGS84  : constant := 6_378_137.0;
   F_WGS84  : constant := 1.0 / 298.257_223_563;
   E2_WGS84 : constant := F_WGS84 * (2.0 - F_WGS84);

   type Geodetic is record
      Lat, Lon : Real := 0.0;   --  degrees
      Alt      : Real := 0.0;   --  metres above ellipsoid (we treat as MSL)
   end record;

   function To_ECEF (P : Geodetic) return Vec3;
   function To_Geodetic (E : Vec3) return Geodetic;

   --  Rotation matrix whose rows are the East, North, Up unit vectors at (Lat, Lon):
   --  ENU = M * ECEF_delta
   function ECEF_To_ENU (Lat, Lon : Real) return Mat3;

   --  Radii of curvature (meridian, prime vertical) at latitude (deg)
   procedure Radii (Lat : Real; R_M, R_N : out Real);

   --  Great-circle-ish distance (m) and initial bearing (deg) between two points
   function Distance (Lat1, Lon1, Lat2, Lon2 : Real) return Real;
   function Bearing (Lat1, Lon1, Lat2, Lon2 : Real) return Real;
   --  Move (Lat, Lon) by East/North metres (small offsets)
   procedure Offset (Lat, Lon : in out Real; East, North : Real);

   --  Slippy-map tiles
   type Tile_Id is record
      Z : Natural := 0;
      X, Y : Integer := 0;
   end record;

   --  Fractional tile coordinates of a point
   procedure Tile_Coords (Lat, Lon : Real; Z : Natural; TX, TY : out Real);
   function Tile_Of (Lat, Lon : Real; Z : Natural) return Tile_Id;
   --  Lat/Lon of fractional tile coordinates
   procedure Tile_To_LatLon (TX, TY : Real; Z : Natural; Lat, Lon : out Real);
end Geo;
