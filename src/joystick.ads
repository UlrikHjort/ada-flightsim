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

--  Joystick input via the Linux joystick API (/dev/input/jsN).
--  Picks the device whose name contains Preferred (default "WingMan"); otherwise
--  the first joystick not matching an ignored name (e.g. the "... for Android"
--  C64-style stick).  Reconnects automatically when the device is plugged in.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package Joystick is

   Preferred       : Unbounded_String := To_Unbounded_String ("WingMan");
   Ignore          : Unbounded_String := To_Unbounded_String ("Android");
   Invert_Throttle : Boolean := False;   --  command line: reverse the default throttle direction

   --  Call once per frame
   procedure Poll (Dt : Long_Float);

   function Connected return Boolean;
   function Name return String;

   --  Normalised axes (-1 .. 1, deadzone and expo applied to the flight controls)
   function Roll return Long_Float;        --  + right
   function Pitch return Long_Float;       --  + pull back
   function Yaw return Long_Float;         --  + twist right
   function Throttle return Long_Float;    --  0 .. 1
   function Has_Throttle return Boolean;
   function Has_Yaw return Boolean;
   --  True once after the throttle lever has been moved (so the keyboard can
   --  also set the throttle when the lever is idle)
   function Throttle_Moved return Boolean;
   function Hat_X return Integer;          --  -1, 0, 1
   function Hat_Y return Integer;          --  -1 up, 1 down

   --  Calibration ------------------------------------------------------------
   type Axis_Id is (Roll_Axis, Pitch_Axis, Yaw_Axis, Throttle_Axis);

   type Axis_Cal is record
      Min    : Integer := -32767;
      Center : Integer := 0;
      Max    : Integer := 32767;
      Invert : Boolean := False;
   end record;

   type Cal_Array is array (Axis_Id) of Axis_Cal;
   Cal : Cal_Array :=
     (Throttle_Axis => (-32767, 0, 32767, True),   --  lever forward (low raw) = full power
      others        => (-32767, 0, 32767, False));
   Deadzone : Long_Float := 0.04;    --  fraction of travel
   Expo     : Long_Float := 0.35;    --  0 = linear

   function Present (A : Axis_Id) return Boolean;
   function Raw (A : Axis_Id) return Integer;
   --  Calibrated output: -1 .. 1 (throttle 0 .. 1)
   function Value (A : Axis_Id) return Long_Float;

   --  Calibration run: move every axis through its full range, centre the
   --  stick, then call Finish_Calibration (records the centre).
   procedure Start_Calibration;
   procedure Finish_Calibration;
   procedure Cancel_Calibration;
   function Calibrating return Boolean;
   procedure Reset_Calibration;

   --  Saved per device in ~/.config/ada-flightsim/
   procedure Save_Calibration;
   function Config_Path return String;

   Max_Buttons : constant := 32;
   subtype Button_Index is Natural range 0 .. Max_Buttons - 1;
   function Button_Count return Natural;
   function Button (B : Button_Index) return Boolean;
   --  True once per press
   function Pressed (B : Button_Index) return Boolean;
end Joystick;
