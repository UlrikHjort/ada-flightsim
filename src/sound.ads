-- ***************************************************************************
--                       Ada Flight Simulator - Sound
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

--  Procedural sound, synthesised in real time by an Ada task and played via
--  PulseAudio: engine and propeller, wind, wheel rumble, stall warning horn,
--  touchdown squeal, flap motor, crash and the fire bell.
with Math3D; use Math3D;

package Sound is

   type Params is record
      RPM        : Real := 0.0;
      Throttle   : Real := 0.0;
      TAS        : Real := 0.0;      --  m/s
      Ground_Spd : Real := 0.0;      --  m/s, only when rolling on the ground
      On_Ground  : Boolean := True;
      Stall      : Boolean := False;
      Flaps_Moving : Boolean := False;
      Crashed    : Boolean := False;
      Paused     : Boolean := False;
      Outside    : Boolean := False; --  external view: more engine, less wind
      Jet        : Boolean := False; --  turbofan instead of piston engine
      Rotor      : Boolean := False; --  helicopter: blade slap and turbine (RPM = rotor %)
      N1         : Real := 0.0;      --  jet spool 0 .. 1
      Afterburner : Boolean := False;
      Rain       : Real := 0.0;      --  0 .. 1 precipitation on the airframe
      Fire_Bell  : Boolean := False; --  engine fire warning
   end record;

   procedure Start;                  --  opens the audio device and starts the task
   procedure Set (P : Params);
   procedure Touchdown (Sink_Rate : Real);   --  wheel contact, m/s downward
   procedure Thunder (Delay_S, Loudness : Real);   --  rumble after a lightning flash
   procedure Toggle_Mute;
   --  master volume 0 .. 100 % (80 is the original level); saved in
   --  ~/.config/ada-flightsim/sound.cfg and read again by Start
   procedure Set_Volume (Percent : Integer);
   function Volume return Natural;
   --  engine, wind, wheels and the rest, 0 .. 100 % against the radio voice and
   --  the stall horn (default 30); saved with the volume
   procedure Set_Effects (Percent : Integer);
   function Effects return Natural;
   function Muted return Boolean;

   --  the radio: mono samples at 44.1 kHz (-1 .. 1), played after what is
   --  already queued; not affected by pause, only by volume and mute
   Voice_Rate : constant := 44_100;
   type Voice_Samples is array (Positive range <>) of Float;
   procedure Queue_Voice (Samples : Voice_Samples);
   function Voice_Pending return Natural;          --  samples still to play
   function Available return Boolean;
   procedure Stop;
end Sound;
