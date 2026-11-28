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
