--  HTTP(S) access via libcurl (see net_shim.c).  Safe to call from tasks.
package Net is
   procedure Init;   --  call once at program start, before any task uses Net

   --  Download URL to Path (creating parent directories). True on success.
   function Fetch_File (URL, Path : String) return Boolean;

   --  Download URL into a string; "" on failure.
   function Fetch_String (URL : String) return String;

   --  Ensure the directory part of Path exists
   procedure Make_Parent_Dirs (Path : String);
end Net;
