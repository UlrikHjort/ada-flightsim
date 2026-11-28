--  Rain and snow particles around the camera (from METAR present weather),
--  generated in the vertex shader; drift with the wind, streak with speed.
with Math3D; use Math3D;
with Weather;

package Precip is
   procedure Init_GL;

   --  0 .. 1: how hard it is raining or snowing here (0 above the clouds)
   function Intensity (W : Weather.Conditions; Cam_Alt : Real) return Real;

   --  Air_Vel_ENU: aircraft velocity relative to the ground (camera ENU, m/s)
   procedure Draw (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real; Air_Vel_ENU : Vec3);
end Precip;
