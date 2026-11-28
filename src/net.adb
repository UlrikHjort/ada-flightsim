-- ***************************************************************************
--                        Ada Flight Simulator - Net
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

with Interfaces.C;         use Interfaces.C;
with Interfaces.C.Strings; use Interfaces.C.Strings;
with Ada.Directories;

package body Net is

   procedure C_Init;
   pragma Import (C, C_Init, "net_init");
   function C_Fetch_File (URL, Path : char_array) return int;
   pragma Import (C, C_Fetch_File, "net_fetch_file");
   function C_Fetch_String (URL : char_array) return chars_ptr;
   pragma Import (C, C_Fetch_String, "net_fetch_string");
   procedure C_Free (P : chars_ptr);
   pragma Import (C, C_Free, "net_free");

   procedure Init is
   begin
      C_Init;
   end Init;

   procedure Make_Parent_Dirs (Path : String) is
      Dir : constant String := Ada.Directories.Containing_Directory (Path);
   begin
      if not Ada.Directories.Exists (Dir) then
         Ada.Directories.Create_Path (Dir);
      end if;
   exception
      when others => null;   --  another task may have created it concurrently
   end Make_Parent_Dirs;

   function Fetch_File (URL, Path : String) return Boolean is
   begin
      Make_Parent_Dirs (Path);
      return C_Fetch_File (To_C (URL), To_C (Path)) = 200;
   end Fetch_File;

   function Fetch_String (URL : String) return String is
      P : constant chars_ptr := C_Fetch_String (To_C (URL));
   begin
      if P = Null_Ptr then
         return "";
      end if;
      declare
         S : constant String := Value (P);
      begin
         C_Free (P);
         return S;
      end;
   end Fetch_String;
end Net;
