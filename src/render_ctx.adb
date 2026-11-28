package body Render_Ctx is

   function Model (Center : Vec3; Local_To_ECEF : Mat3 := Identity3) return Mat4 is
      R : constant Mat3 := Frame.ECEF_To_Cam_ENU * Local_To_ECEF;
      T : constant Vec3 := Frame.ECEF_To_Cam_ENU * (Center - Frame.Cam_ECEF);
      M : Mat4 := Identity4;
   begin
      for Row in 0 .. 2 loop
         for C in 0 .. 2 loop
            M (C * 4 + Row) := Float (R (Row + 1, C + 1));
         end loop;
      end loop;
      M (12) := Float (T.X);
      M (13) := Float (T.Y);
      M (14) := Float (T.Z);
      return M;
   end Model;
end Render_Ctx;
