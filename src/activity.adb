-- ***************************************************************************
--                     Ada Flight Simulator - Activity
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

with Ada.Text_IO;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Characters.Handling;

package body Activity is

   function Density (C : Category) return Long_Float is
     (case Levels (C) is
         when Off => 0.0, when Low => 0.4, when Medium => 1.0, when High => 2.2);

   function Name (C : Category) return String is
     (case C is
         when Air_Traffic => "air", when Bridge_Traffic => "bridge", when Ships => "ships",
         when Road_Traffic => "roads", when Details => "details");

   function Title (C : Category) return String is
     (case C is
         when Air_Traffic    => "Live air traffic (ADS-B)",
         when Bridge_Traffic => "Trains and cars on the Øresund Bridge",
         when Ships          => "Ferries and ships",
         when Road_Traffic   => "Cars on the roads",
         when Details        => "Airport details and effects");

   function Path return String is
      Home : constant String :=
        (if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".");
   begin
      return Home & "/.config/ada-flightsim/activity.cfg";
   end Path;

   function Apply (Spec : String) return String is
      use Ada.Strings.Fixed;
      use Ada.Characters.Handling;
      S     : constant String := To_Lower (Spec);
      First : Positive := S'First;
   begin
      while First <= S'Last loop
         declare
            Last : constant Natural := (if Index (S (First .. S'Last), ",") = 0 then S'Last
                                        else Index (S (First .. S'Last), ",") - 1);
            Item : constant String := Trim (S (First .. Last), Ada.Strings.Both);
            Eq   : constant Natural := Index (Item, "=");
         begin
            if Item'Length > 0 then
               if Eq = 0 then
                  return "expected name=level, got """ & Item & """";
               end if;
               declare
                  Key : constant String := Item (Item'First .. Eq - 1);
                  Val : constant String := Item (Eq + 1 .. Item'Last);
                  Found : Boolean := False;
               begin
                  if Key = "labels" then
                     Show_Labels := Val in "yes" | "on" | "true" | "1";
                     Found := True;
                  elsif Key = "bridge_light" then
                     begin
                        Bridge_Light := Bridge_Colour'Value (Val);
                     exception
                        when Constraint_Error =>
                           return "unknown bridge light """ & Val & """ (white, blue, red)";
                     end;
                     Found := True;
                  else
                     for C in Category loop
                        if Name (C) = Key or else Key = "all" then
                           begin
                              Levels (C) := Level'Value (Val);
                           exception
                              when Constraint_Error =>
                                 return "unknown level """ & Val & """ (off, low, medium, high)";
                           end;
                           Found := True;
                        end if;
                     end loop;
                  end if;
                  if not Found then
                     return "unknown category """ & Key & """ (air, bridge, ships, roads, details, all, labels, bridge_light)";
                  end if;
               end;
            end if;
            First := Last + 2;
         end;
      end loop;
      return "";
   end Apply;

   procedure Load is
      F : Ada.Text_IO.File_Type;
   begin
      if not Ada.Directories.Exists (Path) then
         return;
      end if;
      Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Path);
      while not Ada.Text_IO.End_Of_File (F) loop
         declare
            L   : constant String := Ada.Text_IO.Get_Line (F);
            Err : constant String := (if L'Length = 0 or else L (L'First) = '#' then "" else Apply (L));
         begin
            if Err /= "" then
               Ada.Text_IO.Put_Line ("activity.cfg: " & Err);
            end if;
         end;
      end loop;
      Ada.Text_IO.Close (F);
   exception
      when others =>
         Ada.Text_IO.Put_Line ("activity.cfg: could not be read");
   end Load;

   procedure Save is
      F : Ada.Text_IO.File_Type;
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Path));
      Ada.Text_IO.Create (F, Ada.Text_IO.Out_File, Path);
      Ada.Text_IO.Put_Line (F, "# Ada Flight Simulator: traffic and activity levels (off, low, medium, high)");
      for C in Category loop
         Ada.Text_IO.Put_Line (F, Name (C) & "=" & Ada.Characters.Handling.To_Lower (Level'Image (Levels (C))));
      end loop;
      Ada.Text_IO.Put_Line (F, "labels=" & (if Show_Labels then "yes" else "no"));
      Ada.Text_IO.Put_Line (F, "bridge_light=" & Ada.Characters.Handling.To_Lower (Bridge_Colour'Image (Bridge_Light)));
      Ada.Text_IO.Close (F);
   exception
      when others =>
         Ada.Text_IO.Put_Line ("activity.cfg: could not be saved");
   end Save;
end Activity;
