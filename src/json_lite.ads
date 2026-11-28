-- ***************************************************************************
--                     Ada Flight Simulator - Json_Lite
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

--  Minimal JSON reader for web API responses: walks the objects of one
--  top-level array and hands each one over as a map of its scalar fields
--  (strings unquoted; numbers, true/false and null as written).  Nested
--  arrays and objects inside the objects are skipped.  Safe for tasks.
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Strings.Hash;

package Json_Lite is

   package Field_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type => String, Element_Type => String, Hash => Ada.Strings.Hash, Equivalent_Keys => "=");
   subtype Fields is Field_Maps.Map;

   Parse_Error : exception;

   --  Calls Handle for every object in the array stored under Array_Key at the top level
   procedure For_Each_Object (Text : String; Array_Key : String;
                              Handle : not null access procedure (Obj : Fields));

   function Has (F : Fields; Key : String) return Boolean;
   --  value text ("" when missing or null)
   function Text (F : Fields; Key : String) return String;
   --  numeric value, or Default when missing / not a number
   function Number (F : Fields; Key : String; Default : Long_Float := 0.0) return Long_Float;
   function Is_Number (F : Fields; Key : String) return Boolean;
end Json_Lite;
