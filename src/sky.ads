--  Sky dome, sun position/lighting and METAR cloud layers
with Math3D; use Math3D;
with Weather;

package Sky is

   --  Sun direction in local ENU for a UTC instant (seconds since J2000 epoch)
   function Sun_ENU (Lat, Lon : Real; Seconds_J2000 : Real) return Vec3;

   --  Seconds since 2000-01-01 12:00 UTC, now, plus offset in hours
   function Now_J2000 (Offset_Hours : Real := 0.0) return Real;

   --  Fill Render_Ctx.Frame lighting/fog fields from the sun and weather
   procedure Set_Lighting (W : Weather.Conditions; Sun : Vec3; Cam_Lat, Cam_Lon, Cam_Alt : Real);

   --  0 .. 1: how deep inside cloud a point is (same noise as the drawn clouds)
   function Inside_Cloud (W : Weather.Conditions; Lat, Lon, Alt : Real) return Real;

   procedure Init_GL;
   --  Inv_Eye: rotation eye -> camera ENU world; Tan_Half_Fov, Aspect of projection
   procedure Draw_Background (Inv_Eye : Mat3; Tan_Half_Fov, Aspect : Real);
   --  Cloud layers (transparent, after opaque scene)
   procedure Draw_Clouds (W : Weather.Conditions; Cam_Lat, Cam_Lon, Cam_Alt : Real);

   Night : Real := 0.0;   --  0 day .. 1 night (set by Set_Lighting)
end Sky;
