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

--  Image decoding through gdk-pixbuf (PNG, JPEG, ...).  Safe for worker tasks.
with Interfaces;

package Image_IO is
   type Byte_Array is array (Natural range <>) of aliased Interfaces.Unsigned_8;
   pragma Convention (C, Byte_Array);
   type Byte_Array_Access is access Byte_Array;

   --  Tightly packed RGB (3 bytes/pixel), top row first
   type Image is record
      Width, Height : Natural := 0;
      Pixels        : Byte_Array_Access;
   end record;

   function Load_RGB (Path : String; Img : out Image) return Boolean;
   procedure Free (Img : in out Image);
end Image_IO;
