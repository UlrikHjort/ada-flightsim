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

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body Json_Lite is

   procedure For_Each_Object (Text : String; Array_Key : String;
                              Handle : not null access procedure (Obj : Fields)) is
      P : Natural := Text'First;

      procedure Skip_WS is
      begin
         while P <= Text'Last and then Text (P) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
            P := P + 1;
         end loop;
      end Skip_WS;

      procedure Expect (C : Character) is
      begin
         Skip_WS;
         if P > Text'Last or else Text (P) /= C then
            raise Parse_Error with "expected '" & C & "'";
         end if;
         P := P + 1;
      end Expect;

      function Peek return Character is
      begin
         Skip_WS;
         if P > Text'Last then
            raise Parse_Error with "unexpected end";
         end if;
         return Text (P);
      end Peek;

      --  at an opening quote; returns the unescaped contents
      function Read_String return String is
         R : Unbounded_String;
      begin
         Expect ('"');
         while P <= Text'Last and then Text (P) /= '"' loop
            if Text (P) = '\' and then P < Text'Last then
               P := P + 1;
               case Text (P) is
                  when 'n' => Append (R, ' ');
                  when 't' => Append (R, ' ');
                  when 'u' => Append (R, '?');           --  \uXXXX: not needed here
                     P := P + 4;
                  when others => Append (R, Text (P));
               end case;
            else
               Append (R, Text (P));
            end if;
            P := P + 1;
         end loop;
         P := P + 1;     --  closing quote
         return To_String (R);
      end Read_String;

      --  number / true / false / null
      function Read_Atom return String is
         S : constant Positive := P;
      begin
         while P <= Text'Last and then Text (P) not in ',' | '}' | ']' | ' ' | ASCII.LF | ASCII.CR | ASCII.HT loop
            P := P + 1;
         end loop;
         return Text (S .. P - 1);
      end Read_Atom;

      procedure Skip_Value;

      procedure Skip_Container (Close : Character) is
      begin
         P := P + 1;
         loop
            if Peek = Close then
               P := P + 1;
               return;
            end if;
            if Close = '}' then
               declare
                  Unused : constant String := Read_String;
               begin
                  Expect (':');
               end;
            end if;
            Skip_Value;
            if Peek = ',' then
               P := P + 1;
            end if;
         end loop;
      end Skip_Container;

      procedure Skip_Value is
      begin
         case Peek is
            when '{' => Skip_Container ('}');
            when '[' => Skip_Container (']');
            when '"' =>
               declare
                  Unused : constant String := Read_String;
               begin
                  null;
               end;
            when others =>
               declare
                  Unused : constant String := Read_Atom;
               begin
                  null;
               end;
         end case;
      end Skip_Value;

      procedure Read_Object is
         F : Fields;
      begin
         Expect ('{');
         loop
            if Peek = '}' then
               P := P + 1;
               exit;
            end if;
            declare
               Key : constant String := Read_String;
            begin
               Expect (':');
               case Peek is
                  when '"' => F.Include (Key, Read_String);
                  when '{' | '[' => Skip_Value;
                  when others =>
                     declare
                        A : constant String := Read_Atom;
                     begin
                        if A /= "null" then
                           F.Include (Key, A);
                        end if;
                     end;
               end case;
            end;
            if Peek = ',' then
               P := P + 1;
            end if;
         end loop;
         Handle (F);
      end Read_Object;
   begin
      Expect ('{');
      loop
         if Peek = '}' then
            return;          --  key not present
         end if;
         declare
            Key : constant String := Read_String;
         begin
            Expect (':');
            if Key = Array_Key and then Peek = '[' then
               P := P + 1;
               loop
                  if Peek = ']' then
                     return;
                  end if;
                  if Peek = '{' then
                     Read_Object;
                  else
                     Skip_Value;
                  end if;
                  if Peek = ',' then
                     P := P + 1;
                  end if;
               end loop;
            else
               Skip_Value;
            end if;
         end;
         if Peek = ',' then
            P := P + 1;
         end if;
      end loop;
   end For_Each_Object;

   function Has (F : Fields; Key : String) return Boolean is (F.Contains (Key));

   function Text (F : Fields; Key : String) return String is
     (if F.Contains (Key) then F.Element (Key) else "");

   function Is_Number (F : Fields; Key : String) return Boolean is
     (F.Contains (Key) and then Number (F, Key, -1.0E300) /= -1.0E300);

   function Number (F : Fields; Key : String; Default : Long_Float := 0.0) return Long_Float is
   begin
      if not F.Contains (Key) then
         return Default;
      end if;
      declare
         S : constant String := F.Element (Key);
      begin
         --  Ada needs a digit before/after '.', JSON may give "12" or "-0.5"
         if S'Length > 0 and then (for all C of S => C in '0' .. '9' | '-') then
            return Long_Float (Long_Long_Integer'Value (S));
         end if;
         return Long_Float'Value (S);
      end;
   exception
      when Constraint_Error =>
         return Default;
   end Number;
end Json_Lite;
