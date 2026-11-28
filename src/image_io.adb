-- ***************************************************************************
--                     Ada Flight Simulator - Image_IO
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

with Interfaces.C; use Interfaces.C;
with System;       use System;
with Ada.Unchecked_Deallocation;

package body Image_IO is

   function Pb_New (File : char_array; Err : System.Address) return System.Address;
   pragma Import (C, Pb_New, "gdk_pixbuf_new_from_file");
   function Pb_W (P : System.Address) return int;
   pragma Import (C, Pb_W, "gdk_pixbuf_get_width");
   function Pb_H (P : System.Address) return int;
   pragma Import (C, Pb_H, "gdk_pixbuf_get_height");
   function Pb_Stride (P : System.Address) return int;
   pragma Import (C, Pb_Stride, "gdk_pixbuf_get_rowstride");
   function Pb_Chan (P : System.Address) return int;
   pragma Import (C, Pb_Chan, "gdk_pixbuf_get_n_channels");
   function Pb_Pixels (P : System.Address) return System.Address;
   pragma Import (C, Pb_Pixels, "gdk_pixbuf_get_pixels");
   procedure Unref (P : System.Address);
   pragma Import (C, Unref, "g_object_unref");
   procedure Clear_Error (E : System.Address);
   pragma Import (C, Clear_Error, "g_clear_error");

   function Load_RGB (Path : String; Img : out Image) return Boolean is
      Err : aliased System.Address := Null_Address;
      Pb  : constant System.Address := Pb_New (To_C (Path), Err'Address);
   begin
      Img := (0, 0, null);
      if Pb = Null_Address then
         Clear_Error (Err'Address);
         return False;
      end if;
      declare
         W  : constant Natural := Natural (Pb_W (Pb));
         H  : constant Natural := Natural (Pb_H (Pb));
         S  : constant Natural := Natural (Pb_Stride (Pb));
         Ch : constant Natural := Natural (Pb_Chan (Pb));
         Src : Byte_Array (0 .. S * (H - 1) + W * Ch - 1);
         for Src'Address use Pb_Pixels (Pb);
         pragma Import (Ada, Src);
      begin
         Img.Width := W;
         Img.Height := H;
         Img.Pixels := new Byte_Array (0 .. W * H * 3 - 1);
         for Y in 0 .. H - 1 loop
            for X in 0 .. W - 1 loop
               for C in 0 .. 2 loop
                  Img.Pixels ((Y * W + X) * 3 + C) := Src (Y * S + X * Ch + C);
               end loop;
            end loop;
         end loop;
      end;
      Unref (Pb);
      return True;
   end Load_RGB;

   procedure Free_Bytes is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   procedure Free (Img : in out Image) is
   begin
      Free_Bytes (Img.Pixels);
      Img.Width := 0;
      Img.Height := 0;
   end Free;
end Image_IO;
