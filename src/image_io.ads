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
