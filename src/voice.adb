-- ***************************************************************************
--                     Ada Flight Simulator - Voice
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
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with Sound;

package body Voice is

   Exe : constant GNAT.OS_Lib.String_Access := GNAT.OS_Lib.Locate_Exec_On_Path ("espeak-ng");

   function Available return Boolean is (GNAT.OS_Lib."/=" (Exe, null));

   function Cfg_Path return String is
     ((if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".")
      & "/.config/ada-flightsim/voice.cfg");

   function Load return Boolean is
      F  : Ada.Text_IO.File_Type;
      On : Boolean := True;
   begin
      if Ada.Directories.Exists (Cfg_Path) then
         Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Cfg_Path);
         while not Ada.Text_IO.End_Of_File (F) loop
            declare
               L : constant String := Ada.Strings.Fixed.Trim (Ada.Text_IO.Get_Line (F), Ada.Strings.Both);
            begin
               if L = "voice=off" then
                  On := False;
               end if;
            end;
         end loop;
         Ada.Text_IO.Close (F);
      end if;
      return On;
   exception
      when others => return True;
   end Load;

   On_Flag : Boolean := Load;
   Last_Call : Unbounded_String;

   function Enabled return Boolean is (On_Flag);
   function Last return String is (To_String (Last_Call));

   procedure Set_Enabled (On : Boolean) is
      F : Ada.Text_IO.File_Type;
   begin
      On_Flag := On;
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Cfg_Path));
      Ada.Text_IO.Create (F, Ada.Text_IO.Out_File, Cfg_Path);
      Ada.Text_IO.Put_Line (F, "# Ada Flight Simulator: flight controller voice (on / off)");
      Ada.Text_IO.Put_Line (F, (if On then "voice=on" else "voice=off"));
      Ada.Text_IO.Close (F);
   exception
      when others =>
         Ada.Text_IO.Put_Line ("voice.cfg: could not be saved");
   end Set_Enabled;

   --  calls waiting to be spoken: a short queue, the oldest dropped when it is full
   Max_Wait : constant := 3;
   type Call_Array is array (1 .. Max_Wait) of Unbounded_String;

   protected Queue is
      procedure Put (S : String);
      procedure Get (S : out Unbounded_String; Got : out Boolean);
   private
      Items : Call_Array;
      Count : Natural := 0;
   end Queue;

   protected body Queue is
      procedure Put (S : String) is
      begin
         if Count = Max_Wait then
            Items (1 .. Max_Wait - 1) := Items (2 .. Max_Wait);
            Count := Count - 1;
         end if;
         Count := Count + 1;
         Items (Count) := To_Unbounded_String (S);
      end Put;

      procedure Get (S : out Unbounded_String; Got : out Boolean) is
      begin
         Got := Count > 0;
         if Got then
            S := Items (1);
            Items (1 .. Max_Wait - 1) := Items (2 .. Max_Wait);
            Count := Count - 1;
         end if;
      end Get;
   end Queue;

   --  woken by Say; speaks what is queued, one call after the other
   task Speaker is
      entry Wake;
   end Speaker;

   task body Speaker is
      S   : Unbounded_String;
      Got : Boolean;
   begin
      loop
         select
            accept Wake;
         or
            terminate;
         end select;
         loop
            Queue.Get (S, Got);
            exit when not Got;
            declare
               --  espeak amplitude 0 .. 200 (100 normal), following the master volume
               Amp  : constant Integer := Integer'Min (200, Sound.Volume * 130 / 80);
               Args : GNAT.OS_Lib.Argument_List :=
                 (new String'("-v"), new String'("en-gb+m3"), new String'("-s"), new String'("168"),
                  new String'("-a"), new String'(Ada.Strings.Fixed.Trim (Amp'Image, Ada.Strings.Left)),
                  new String'(To_String (S)));
               Ok : Boolean;
            begin
               GNAT.OS_Lib.Spawn (Exe.all, Args, Ok);
               for A of Args loop
                  GNAT.OS_Lib.Free (A);
               end loop;
            end;
         end loop;
      end loop;
   exception
      when others => null;
   end Speaker;

   --  Scandinavian letters for the English voice: Rønne -> Ronne, Ängelholm -> Engelholm
   function Plain (T : String) return String is
      R : Unbounded_String;
      K : Natural := T'First;
   begin
      while K <= T'Last loop
         if Character'Pos (T (K)) = 16#C3# and then K < T'Last then
            case Character'Pos (T (K + 1)) is
               when 16#B8# | 16#B6# | 16#A5# => Append (R, 'o');     --  ø ö å
               when 16#98# | 16#96# | 16#85# => Append (R, 'O');     --  Ø Ö Å
               when 16#A4# | 16#A6# => Append (R, 'e');              --  ä æ
               when 16#84# | 16#86# => Append (R, 'E');              --  Ä Æ
               when others => null;
            end case;
            K := K + 2;
         else
            Append (R, T (K));
            K := K + 1;
         end if;
      end loop;
      return To_String (R);
   end Plain;

   procedure Say (Text : String) is
   begin
      Last_Call := To_Unbounded_String (Text);
      Ada.Text_IO.Put_Line ("ATC: " & Text);
      if On_Flag and then Available and then Sound.Available and then not Sound.Muted then
         Queue.Put (Plain (Text));
         select
            Speaker.Wake;
         or
            delay 0.02;     --  busy speaking: it takes the queued call next
         end select;
      end if;
   end Say;

   procedure Repeat is
   begin
      if Length (Last_Call) > 0 then
         Say (To_String (Last_Call));
      end if;
   end Repeat;
end Voice;
