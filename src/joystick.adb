-- ***************************************************************************
--                     Ada Flight Simulator - Joystick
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

with Ada.Text_IO;            use Ada.Text_IO;
with Ada.Strings.Fixed;
with Ada.Directories;
with Ada.Environment_Variables;
with Interfaces.C;           use Interfaces.C;

package body Joystick is

   function C_Open (Path : char_array) return int;
   pragma Import (C, C_Open, "joy_open");
   procedure C_Close (Fd : int);
   pragma Import (C, C_Close, "joy_close");
   type Axmap_Array is array (0 .. 63) of unsigned_char;
   pragma Convention (C, Axmap_Array);
   function C_Info (Fd : int; Name : out char_array; Len : int; Axes, Buttons : out int;
                    Axmap : out Axmap_Array) return int;
   pragma Import (C, C_Info, "joy_info");
   function C_Read (Fd : int; Kind, Number, Value : out int) return int;
   pragma Import (C, C_Read, "joy_read");

   --  Linux ABS_* codes
   ABS_X        : constant := 0;
   ABS_Y        : constant := 1;
   ABS_Z        : constant := 2;
   ABS_RX       : constant := 3;
   ABS_RZ       : constant := 5;
   ABS_THROTTLE : constant := 6;
   ABS_RUDDER   : constant := 7;
   ABS_HAT0X    : constant := 16;
   ABS_HAT0Y    : constant := 17;

   Fd        : int := -1;
   Dev_Name  : Unbounded_String;
   Axmap     : Axmap_Array := (others => 0);
   N_Axes    : Natural := 0;
   N_Buttons : Natural := 0;
   --  raw values indexed by ABS code
   Raw_V     : array (0 .. 63) of Integer := (others => 0);
   Seen      : array (0 .. 63) of Boolean := (others => False);
   Btn       : array (Button_Index) of Boolean := (others => False);
   Btn_Edge  : array (Button_Index) of Boolean := (others => False);
   Thr_Moved : Boolean := False;
   Thr_Last  : Integer := Integer'First;
   Rescan_In : Long_Float := 0.0;

   Cal_Run   : Boolean := False;
   Run_Min, Run_Max : array (Axis_Id) of Integer := (others => 0);
   Default_Cal : constant Cal_Array := Cal;

   function Contains (S, Pattern : String) return Boolean is
     (Pattern'Length > 0 and then Ada.Strings.Fixed.Index (S, Pattern) > 0);

   function Img (N : Integer) return String is
     (Ada.Strings.Fixed.Trim (Integer'Image (N), Ada.Strings.Left));

   --  ABS code used for each logical axis
   function Code (A : Axis_Id) return Natural is
     (case A is
         when Roll_Axis => ABS_X,
         when Pitch_Axis => ABS_Y,
         when Yaw_Axis => (if Seen (ABS_RZ) then ABS_RZ elsif Seen (ABS_RUDDER) then ABS_RUDDER else ABS_RX),
         when Throttle_Axis => (if Seen (ABS_THROTTLE) then ABS_THROTTLE else ABS_Z));

   function Present (A : Axis_Id) return Boolean is (Fd >= 0 and then Seen (Code (A)));
   function Raw (A : Axis_Id) return Integer is (Raw_V (Code (A)));

   ------------------------------------------------------------------
   --  configuration file
   ------------------------------------------------------------------
   function Config_Path return String is
      Home : constant String :=
        (if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".");
      N : String := To_String (Dev_Name);
   begin
      for C of N loop
         if C not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' then
            C := '_';
         end if;
      end loop;
      return Home & "/.config/ada-flightsim/joystick-" & N & ".cfg";
   end Config_Path;

   procedure Save_Calibration is
      F : File_Type;
      Path : constant String := Config_Path;
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Path));
      Create (F, Out_File, Path);
      Put_Line (F, "# Ada Flight Simulator joystick calibration for " & To_String (Dev_Name));
      Put_Line (F, "# axis  min  center  max  reverse");
      Put_Line (F, "deadzone " & Long_Float'Image (Deadzone));
      Put_Line (F, "expo " & Long_Float'Image (Expo));
      for A in Axis_Id loop
         Put_Line (F, Axis_Id'Image (A) & " " & Img (Cal (A).Min) & " " & Img (Cal (A).Center) & " "
                   & Img (Cal (A).Max) & " " & (if Cal (A).Invert then "1" else "0"));
      end loop;
      Close (F);
      Put_Line ("Joystick calibration saved to " & Path);
   exception
      when others => Put_Line ("Could not save joystick calibration to " & Path);
   end Save_Calibration;

   procedure Load_Calibration is
      F : File_Type;
      Path : constant String := Config_Path;
   begin
      Cal := Default_Cal;
      if Ada.Directories.Exists (Path) then
         Open (F, In_File, Path);
         while not End_Of_File (F) loop
            declare
               L : constant String := Get_Line (F);
               P : Natural := L'First;
               function Word return String is
                  B : Natural;
               begin
                  while P <= L'Last and then L (P) = ' ' loop P := P + 1; end loop;
                  B := P;
                  while P <= L'Last and then L (P) /= ' ' loop P := P + 1; end loop;
                  return L (B .. P - 1);
               end Word;
            begin
               if L'Length > 0 and then L (L'First) /= '#' then
                  declare
                     K : constant String := Word;
                  begin
                     if K = "deadzone" then
                        Deadzone := Long_Float'Value (Word);
                     elsif K = "expo" then
                        Expo := Long_Float'Value (Word);
                     else
                        declare
                           A : constant Axis_Id := Axis_Id'Value (K);
                        begin
                           Cal (A).Min := Integer'Value (Word);
                           Cal (A).Center := Integer'Value (Word);
                           Cal (A).Max := Integer'Value (Word);
                           Cal (A).Invert := Word = "1";
                        end;
                     end if;
                  end;
               end if;
            exception
               when Constraint_Error => null;    --  ignore malformed lines
            end;
         end loop;
         Close (F);
         Put_Line ("Joystick calibration loaded from " & Path);
      end if;
      if Invert_Throttle then
         Cal (Throttle_Axis).Invert := not Cal (Throttle_Axis).Invert;
      end if;
   end Load_Calibration;

   ------------------------------------------------------------------
   function Sys_Name (N : Natural) return String is
      Path : constant String := "/sys/class/input/js" & Img (N) & "/device/name";
      F : File_Type;
   begin
      if not Ada.Directories.Exists (Path) then
         return "";
      end if;
      Open (F, In_File, Path);
      declare
         S : constant String := Get_Line (F);
      begin
         Close (F);
         return S;
      end;
   exception
      when others => return "";
   end Sys_Name;

   procedure Try_Open is
      Best : Integer := -1;
   begin
      for N in 0 .. 15 loop
         declare
            S : constant String := Sys_Name (N);
         begin
            if S /= "" and then not Contains (S, To_String (Ignore)) then
               if Contains (S, To_String (Preferred)) then
                  Best := N;
                  exit;
               elsif Best < 0 then
                  Best := N;
               end if;
            end if;
         end;
      end loop;
      if Best < 0 then
         return;
      end if;
      Fd := C_Open (To_C ("/dev/input/js" & Img (Best)));
      if Fd < 0 then
         return;
      end if;
      declare
         Nm : char_array (0 .. 127);
         A, B : int;
      begin
         if C_Info (Fd, Nm, 128, A, B, Axmap) /= 0 then
            C_Close (Fd);
            Fd := -1;
            return;
         end if;
         N_Axes := Natural (A);
         N_Buttons := Natural'Min (Natural (B), Max_Buttons);
         Dev_Name := To_Unbounded_String (To_Ada (Nm));
      end;
      Raw_V := (others => 0);
      Seen := (others => False);
      Btn := (others => False);
      Thr_Moved := False;
      Thr_Last := Integer'First;
      Cal_Run := False;
      Put_Line ("Joystick: " & To_String (Dev_Name) & " (" & Img (N_Axes) & " axes)");
      Load_Calibration;
   end Try_Open;

   procedure Poll (Dt : Long_Float) is
      Kind, Number, Value : int;
      Rc : int;
   begin
      Btn_Edge := (others => False);
      if Fd < 0 then
         Rescan_In := Rescan_In - Dt;
         if Rescan_In <= 0.0 then
            Rescan_In := 2.0;
            Try_Open;
         end if;
         return;
      end if;
      loop
         Rc := C_Read (Fd, Kind, Number, Value);
         exit when Rc = 0;
         if Rc < 0 then
            Put_Line ("Joystick disconnected: " & To_String (Dev_Name));
            C_Close (Fd);
            Fd := -1;
            Rescan_In := 2.0;
            return;
         end if;
         if Kind = 2 and then Natural (Number) < N_Axes then
            declare
               C : constant Natural := Natural (Axmap (Natural (Number)));
            begin
               Raw_V (C) := Integer (Value);
               Seen (C) := True;
               if C = ABS_THROTTLE then
                  if Thr_Last /= Integer'First and then abs (Integer (Value) - Thr_Last) > 600 then
                     Thr_Moved := True;
                  end if;
                  if Thr_Last = Integer'First then
                     Thr_Last := Integer (Value);
                  end if;
               end if;
            end;
         elsif Kind = 1 and then Natural (Number) <= Button_Index'Last then
            if Value /= 0 and then not Btn (Natural (Number)) then
               Btn_Edge (Natural (Number)) := True;
            end if;
            Btn (Natural (Number)) := Value /= 0;
         end if;
      end loop;
      if Cal_Run then
         for A in Axis_Id loop
            if Present (A) then
               Run_Min (A) := Integer'Min (Run_Min (A), Raw (A));
               Run_Max (A) := Integer'Max (Run_Max (A), Raw (A));
            end if;
         end loop;
      end if;
   end Poll;

   function Connected return Boolean is (Fd >= 0);
   function Name return String is (To_String (Dev_Name));

   ------------------------------------------------------------------
   --  calibrated values
   ------------------------------------------------------------------
   function Value (A : Axis_Id) return Long_Float is
      C : Axis_Cal renames Cal (A);
      R : constant Integer := Raw (A);
      V : Long_Float;
   begin
      if not Present (A) then
         return 0.0;
      end if;
      if A = Throttle_Axis then
         V := Long_Float (R - C.Min) / Long_Float (Integer'Max (C.Max - C.Min, 1));
         V := Long_Float'Max (0.0, Long_Float'Min (1.0, V));
         return (if C.Invert then 1.0 - V else V);
      end if;
      if R >= C.Center then
         V := Long_Float (R - C.Center) / Long_Float (Integer'Max (C.Max - C.Center, 1));
      else
         V := Long_Float (R - C.Center) / Long_Float (Integer'Max (C.Center - C.Min, 1));
      end if;
      V := Long_Float'Max (-1.0, Long_Float'Min (1.0, V));
      --  deadzone and expo (finer control around the centre)
      declare
         Mag : Long_Float := abs V;
      begin
         if Mag < Deadzone then
            return 0.0;
         end if;
         Mag := (Mag - Deadzone) / (1.0 - Deadzone);
         Mag := Expo * Mag ** 3 + (1.0 - Expo) * Mag;
         V := (if V < 0.0 then -Mag else Mag);
      end;
      return (if C.Invert then -V else V);
   end Value;

   function Roll return Long_Float is (Value (Roll_Axis));
   function Pitch return Long_Float is (Value (Pitch_Axis));
   function Has_Yaw return Boolean is
     (Connected and then (Seen (ABS_RZ) or Seen (ABS_RUDDER)));
   function Yaw return Long_Float is (if Has_Yaw then Value (Yaw_Axis) else 0.0);
   function Has_Throttle return Boolean is (Present (Throttle_Axis));
   function Throttle return Long_Float is (Value (Throttle_Axis));
   function Throttle_Moved return Boolean is (Thr_Moved);

   function Hat_X return Integer is
     (if not Connected then 0 elsif Raw_V (ABS_HAT0X) < -16000 then -1 elsif Raw_V (ABS_HAT0X) > 16000 then 1 else 0);
   function Hat_Y return Integer is
     (if not Connected then 0 elsif Raw_V (ABS_HAT0Y) < -16000 then -1 elsif Raw_V (ABS_HAT0Y) > 16000 then 1 else 0);

   function Button_Count return Natural is (if Connected then N_Buttons else 0);
   function Button (B : Button_Index) return Boolean is (Connected and then Btn (B));
   function Pressed (B : Button_Index) return Boolean is (Connected and then Btn_Edge (B));

   ------------------------------------------------------------------
   procedure Start_Calibration is
   begin
      for A in Axis_Id loop
         Run_Min (A) := Raw (A);
         Run_Max (A) := Raw (A);
      end loop;
      Cal_Run := True;
   end Start_Calibration;

   procedure Finish_Calibration is
   begin
      if not Cal_Run then
         return;
      end if;
      Cal_Run := False;
      for A in Axis_Id loop
         if Present (A) and then Run_Max (A) - Run_Min (A) > 4000 then   --  axis was actually moved
            Cal (A).Min := Run_Min (A);
            Cal (A).Max := Run_Max (A);
            if A /= Throttle_Axis then
               Cal (A).Center := Integer'Max (Run_Min (A) + 1, Integer'Min (Run_Max (A) - 1, Raw (A)));
            else
               Cal (A).Center := (Run_Min (A) + Run_Max (A)) / 2;
            end if;
         end if;
      end loop;
   end Finish_Calibration;

   procedure Cancel_Calibration is
   begin
      Cal_Run := False;
   end Cancel_Calibration;

   function Calibrating return Boolean is (Cal_Run);

   procedure Reset_Calibration is
   begin
      Cal := Default_Cal;
      Deadzone := 0.04;
      Expo := 0.35;
      Cal_Run := False;
   end Reset_Calibration;
end Joystick;
