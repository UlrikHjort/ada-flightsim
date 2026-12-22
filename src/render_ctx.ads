-- ***************************************************************************
--                    Ada Flight Simulator - Render_Ctx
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
      --  lowest cloud layer for reflections in water (Cloud_Cover 0 = none / off)
      Cloud_E, Cloud_N : Real := 0.0;     --  cloud noise offset
      Cloud_Z     : Real := 0.0;          --  height of the layer's middle above the camera
      Cloud_Cover : Real := 0.0;
      --  the player's landing light: a cone from Land_Pos (camera ENU) along
      --  Land_Dir, full to Land_Range metres, then fading; Land_Level 0 = off
      Land_Pos    : Vec3 := Zero3;
      Land_Dir    : Vec3 := (1.0, 0.0, 0.0);
      Land_Range  : Real := 100.0;
      Land_Level  : Real := 0.0;
   end record;

   Frame : Frame_State;

   --  Model matrix for geometry whose vertices are given in a frame with
   --  rotation Local_To_ECEF about the ECEF point Center.
   --  Result maps local vertex -> camera ENU world frame.
   function Model (Center : Vec3; Local_To_ECEF : Mat3 := Identity3) return Mat4;
end Render_Ctx;
