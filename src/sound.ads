--  Procedural sound, synthesised in real time by an Ada task and played via
--  PulseAudio: engine and propeller, wind, wheel rumble, stall warning horn,
--  touchdown squeal, flap motor and crash.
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
      N1         : Real := 0.0;      --  jet spool 0 .. 1
      Afterburner : Boolean := False;
      Rain       : Real := 0.0;      --  0 .. 1 precipitation on the airframe
   end record;

   procedure Start;                  --  opens the audio device and starts the task
   procedure Set (P : Params);
   procedure Touchdown (Sink_Rate : Real);   --  wheel contact, m/s downward
   procedure Thunder (Delay_S, Loudness : Real);   --  rumble after a lightning flash
   procedure Toggle_Mute;
   function Muted return Boolean;
   function Available return Boolean;
   procedure Stop;
end Sound;
