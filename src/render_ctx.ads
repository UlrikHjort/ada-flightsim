--  Per-frame camera / lighting state shared by all renderers.
--
--  World rendering uses a floating origin: the "world" frame for the GPU is
--  East-North-Up centred on the camera, so all float coordinates stay small
--  no matter where on Earth we are.
with Math3D; use Math3D;

package Render_Ctx is

   type Frame_State is record
      Cam_ECEF    : Vec3;           --  camera position (ECEF, metres)
      Cam_Lat     : Real := 0.0;
      Cam_Lon     : Real := 0.0;
      Cam_Alt     : Real := 0.0;
      ECEF_To_Cam_ENU : Mat3 := Identity3;
      VP          : Mat4 := Identity4;   --  projection * eye-rotation (world frame -> clip)
      Sun_Dir     : Vec3 := (0.3, 0.3, 0.9);  --  unit vector toward sun, camera ENU
      Sun_Color   : Vec3 := (1.0, 0.96, 0.9);
      Ambient     : Vec3 := (0.35, 0.38, 0.45);
      Fog_Color   : Vec3 := (0.7, 0.78, 0.88);
      Fog_Dist    : Real := 30_000.0;
      Sky_Zenith  : Vec3 := (0.25, 0.45, 0.8);
      Width, Height : Integer := 1;
      Time_S      : Real := 0.0;
   end record;

   Frame : Frame_State;

   --  Model matrix for geometry whose vertices are given in a frame with
   --  rotation Local_To_ECEF about the ECEF point Center.
   --  Result maps local vertex -> camera ENU world frame.
   function Model (Center : Vec3; Local_To_ECEF : Mat3 := Identity3) return Mat4;
end Render_Ctx;
