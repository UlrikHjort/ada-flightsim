-- ***************************************************************************
--                     Ada Flight Simulator - Best scores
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


with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Text_IO;  use Ada.Text_IO;

package body Best_Scores is

   package Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Integer);
   Known : Maps.Map;                 --  "path|id" -> score; "path|" once the file is read

   function Config_Path (Name : String) return String is
     ((if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".")
      & "/.config/ada-flightsim/" & Name);

   procedure Read (Path : String) is
      F : File_Type;
   begin
      if Known.Contains (Path & "|") then
         return;
      end if;
      Known.Include (Path & "|", 0);
      if not Ada.Directories.Exists (Path) then
         return;
      end if;
      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            Row : constant String := Get_Line (F);
            Eq  : constant Natural := Ada.Strings.Fixed.Index (Row, "=");
         begin
            if Eq > Row'First then
               Known.Include (Path & "|" & Row (Row'First .. Eq - 1),
                              Integer'Max (0, Integer'Min (100, Integer'Value (Row (Eq + 1 .. Row'Last)))));
            end if;
         exception
            when Constraint_Error => null;          --  a line that is not ours
         end;
      end loop;
      Close (F);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
   end Read;

   function Get (Path, Id : String) return Integer is
   begin
      Read (Path);
      return (if Known.Contains (Path & "|" & Id) then Known (Path & "|" & Id) else -1);
   end Get;

   procedure Put (Path, Id : String; Score : Natural) is
      F : File_Type;
      Dir : constant String := Ada.Directories.Containing_Directory (Path);
   begin
      Read (Path);
      Known.Include (Path & "|" & Id, Score);
      Ada.Directories.Create_Path (Dir);
      Create (F, Out_File, Path);
      for C in Known.Iterate loop
         declare
            Key : constant String := Maps.Key (C);
         begin
            if Key'Length > Path'Length + 1 and then Key (1 .. Path'Length + 1) = Path & "|" then
               Put_Line (F, Key (Path'Length + 2 .. Key'Last) & "="
                         & Ada.Strings.Fixed.Trim (Integer'Image (Maps.Element (C)), Ada.Strings.Left));
            end if;
         end;
      end loop;
      Close (F);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         Put_Line ("Best scores could not be saved: " & Path);
   end Put;

   procedure Forget is
   begin
      Known.Clear;
   end Forget;
end Best_Scores;
