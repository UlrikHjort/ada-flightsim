-- ***************************************************************************
--                      Ada Flight Simulator - Capture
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

with Ada.Calendar;            use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;
with Ada.Directories;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Ada.Text_IO;
with Interfaces.C;            use Interfaces.C;
with System;
with GL;                      use GL;
with Image_IO;                use Image_IO;

package body Capture is

   Dir : constant String := "captures";

   function C_Save_Png (Rgb : System.Address; W, H : int; Path : char_array) return int;
   pragma Import (C, C_Save_Png, "cap_save_png");
   function C_Video_Start (W, H : int; Path : char_array; With_Audio : int) return int;
   pragma Import (C, C_Video_Start, "cap_video_start");
   function C_Video_Frame (Rgb : System.Address; Bytes : int) return int;
   pragma Import (C, C_Video_Frame, "cap_video_frame");
   procedure C_Video_Stop;
   pragma Import (C, C_Video_Stop, "cap_video_stop");

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   Want_Shot  : Boolean := False;
   Shot_Path  : Unbounded_String;
   Saved      : Natural := 0 with Atomic;
   Rec        : Boolean := False;
   Want_Rec   : Boolean := False;
   Rec_W, Rec_H : Integer := 0;
   Rec_Time   : Long_Float := 0.0;
   Frame_Buf  : Byte_Array_Access;
   Msg        : Unbounded_String;
   Msg_Time   : Long_Float := 0.0;

   function Stamp return String is
      S : constant String := Ada.Calendar.Formatting.Image
        (Clock, Time_Zone => Ada.Calendar.Time_Zones.UTC_Time_Offset);   --  "YYYY-MM-DD HH:MM:SS"
   begin
      return S (1 .. 4) & S (6 .. 7) & S (9 .. 10) & "-" & S (12 .. 13) & S (15 .. 16) & S (18 .. 19);
   end Stamp;

   procedure Say (S : String) is
   begin
      Msg := To_Unbounded_String (S);
      Msg_Time := 4.0;
      Ada.Text_IO.Put_Line (S);
   end Say;

   --  PNG encoding takes ~100 ms, so it runs in its own task
   task Saver is
      entry Save (Img : Byte_Array_Access; W, H : Integer; Path : Unbounded_String);
   end Saver;

   task body Saver is
      Pixels : Byte_Array_Access;
      Width, Height : Integer;
      File : Unbounded_String;
   begin
      loop
         select
            accept Save (Img : Byte_Array_Access; W, H : Integer; Path : Unbounded_String) do
               Pixels := Img;
               Width := W;
               Height := H;
               File := Path;
            end Save;
         or
            terminate;
         end select;
         if C_Save_Png (Pixels.all'Address, int (Width), int (Height), To_C (To_String (File))) /= 0 then
            Ada.Text_IO.Put_Line ("Screenshot failed: " & To_String (File));
         end if;
         Free (Pixels);
         Saved := Saved + 1;
      end loop;
   end Saver;

   procedure Request_Screenshot is
   begin
      Want_Shot := True;
   end Request_Screenshot;

   procedure Request_Screenshot (Path : String) is
   begin
      Shot_Path := To_Unbounded_String (Path);
      Want_Shot := True;
   end Request_Screenshot;

   function Saved_Count return Natural is (Saved);

   procedure Toggle_Recording is
   begin
      Want_Rec := not Rec;
      if Rec then
         C_Video_Stop;
         Rec := False;
         Say ("Recording stopped");
      end if;
   end Toggle_Recording;

   function Recording return Boolean is (Rec);
   function Recording_Seconds return Long_Float is (Rec_Time);

   procedure Read_Frame (W, H : Integer) is
   begin
      if Frame_Buf = null or else Frame_Buf'Length /= W * H * 3 then
         Free (Frame_Buf);
         Frame_Buf := new Byte_Array (0 .. W * H * 3 - 1);
      end if;
      Pixel_Store_I (GL_PACK_ALIGNMENT, 1);
      Read_Pixels (0, 0, GLsizei (W), GLsizei (H), GL_RGB, GL_UNSIGNED_BYTE, Frame_Buf.all'Address);
   end Read_Frame;

   procedure Ensure_Dir is
   begin
      if not Ada.Directories.Exists (Dir) then
         Ada.Directories.Create_Path (Dir);
      end if;
   end Ensure_Dir;

   procedure After_Render (Width, Height : Integer; Dt : Long_Float) is
   begin
      if Msg_Time > 0.0 then
         Msg_Time := Msg_Time - Dt;
      end if;

      if Want_Shot then
         Want_Shot := False;
         Ensure_Dir;
         Read_Frame (Width, Height);
         declare
            Row  : constant Natural := Width * 3;
            Img  : constant Byte_Array_Access := new Byte_Array (0 .. Width * Height * 3 - 1);
            Path : constant String :=
              (if Length (Shot_Path) > 0 then To_String (Shot_Path) else Dir & "/flightsim-" & Stamp & ".png");
         begin
            for Y in 0 .. Height - 1 loop     --  GL rows are bottom-up
               Img (Y * Row .. Y * Row + Row - 1) :=
                 Frame_Buf ((Height - 1 - Y) * Row .. (Height - 1 - Y) * Row + Row - 1);
            end loop;
            Saver.Save (Img, Width, Height, To_Unbounded_String (Path));
            Say ("Screenshot saved: " & Path);
         end;
      end if;

      if Want_Rec and not Rec then
         Want_Rec := False;
         Ensure_Dir;
         Rec_W := Width - Width mod 2;     --  H.264 / yuv420p need even sizes
         Rec_H := Height - Height mod 2;
         declare
            Path : constant String := Dir & "/flightsim-" & Stamp & ".mp4";
         begin
            if C_Video_Start (int (Rec_W), int (Rec_H), To_C (Path), 1) = 0 then
               Rec := True;
               Rec_Time := 0.0;
               Say ("Recording to " & Path);
            else
               Say ("Could not start ffmpeg");
            end if;
         end;
      end if;

      if Rec then
         if Width - Width mod 2 /= Rec_W or else Height - Height mod 2 /= Rec_H then
            C_Video_Stop;
            Rec := False;
            Say ("Recording stopped (window resized)");
            return;
         end if;
         Read_Frame (Rec_W, Rec_H);
         if C_Video_Frame (Frame_Buf.all'Address, int (Rec_W * Rec_H * 3)) /= 0 then
            C_Video_Stop;
            Rec := False;
            Say ("Recording stopped (ffmpeg error)");
         end if;
         Rec_Time := Rec_Time + Dt;
      end if;
   end After_Render;

   function Message return String is
     (if Msg_Time > 0.0 then To_String (Msg) else "");

   procedure Shutdown is
   begin
      if Rec then
         C_Video_Stop;
         Rec := False;
      end if;
   end Shutdown;
end Capture;
