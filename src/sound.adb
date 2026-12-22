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

with Ada.Numerics;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with Ada.Numerics.Elementary_Functions; use Ada.Numerics.Elementary_Functions;
with Interfaces;
with Interfaces.C;   use Interfaces.C;

package body Sound is

   Vol : Natural := 80 with Atomic;   --  master volume %, read by the synth task

   Rate  : constant := 44_100;
   Block : constant := 256;
   Two_Pi : constant := 2.0 * Ada.Numerics.Pi;

   function C_Open (R : int) return int;
   pragma Import (C, C_Open, "snd_open");
   type Sample_Block is array (0 .. Block - 1) of aliased short;
   pragma Convention (C, Sample_Block);
   function C_Write (Buf : Sample_Block; N : int) return int;
   pragma Import (C, C_Write, "snd_write");

   protected Shared is
      procedure Set (P : Params);
      procedure Get (P : out Params; Touch : out Float; Mute : out Boolean; Stop : out Boolean);
      procedure Add_Touch (A : Float);
      procedure Add_Thunder (Delay_S, Loud : Float);
      procedure Get_Thunder (Delay_S, Loud : out Float);
      procedure Toggle;
      function Is_Muted return Boolean;
      procedure Set_Ok (V : Boolean);
      function Ok return Boolean;
      procedure Request_Stop;
   private
      Cur : Params;
      Touch_Pending : Float := 0.0;
      Thunder_Delay, Thunder_Loud : Float := 0.0;
      Mute_Flag, Stop_Flag, Ok_Flag : Boolean := False;
   end Shared;

   protected body Shared is
      procedure Set (P : Params) is begin Cur := P; end Set;
      procedure Get (P : out Params; Touch : out Float; Mute : out Boolean; Stop : out Boolean) is
      begin
         P := Cur;
         Touch := Touch_Pending;
         Touch_Pending := 0.0;
         Mute := Mute_Flag;
         Stop := Stop_Flag;
      end Get;
      procedure Add_Touch (A : Float) is
      begin
         Touch_Pending := Float'Max (Touch_Pending, A);
      end Add_Touch;
      procedure Add_Thunder (Delay_S, Loud : Float) is
      begin
         Thunder_Delay := Delay_S;
         Thunder_Loud := Loud;
      end Add_Thunder;
      procedure Get_Thunder (Delay_S, Loud : out Float) is
      begin
         Delay_S := Thunder_Delay;
         Loud := Thunder_Loud;
         Thunder_Loud := 0.0;
      end Get_Thunder;
      procedure Toggle is begin Mute_Flag := not Mute_Flag; end Toggle;
      function Is_Muted return Boolean is (Mute_Flag);
      procedure Set_Ok (V : Boolean) is begin Ok_Flag := V; end Set_Ok;
      function Ok return Boolean is (Ok_Flag);
      procedure Request_Stop is begin Stop_Flag := True; end Request_Stop;
   end Shared;

   Eff : Natural := 30 with Atomic;   --  engine, wind, wheels ... %, read by the synth task

   --  the radio channel: a ring of samples, filled by Voice, emptied by the synth
   Ring_Size : constant := 44_100 * 60;
   type Ring_Array is array (0 .. Ring_Size - 1) of Float;
   type Voice_Block is array (0 .. Block - 1) of Float;

   protected Voice_Ring is
      procedure Put (V : Voice_Samples);
      procedure Take (B : out Voice_Block; N : out Natural);
      function Pending return Natural;
   private
      Data : Ring_Array := (others => 0.0);
      Head, Count : Natural := 0;     --  Head: next sample to play
   end Voice_Ring;

   protected body Voice_Ring is
      procedure Put (V : Voice_Samples) is
      begin
         for X of V loop
            exit when Count = Ring_Size;     --  full: the rest is dropped
            Data ((Head + Count) mod Ring_Size) := X;
            Count := Count + 1;
         end loop;
      end Put;

      procedure Take (B : out Voice_Block; N : out Natural) is
      begin
         N := Natural'Min (Count, Block);
         for I in 0 .. N - 1 loop
            B (I) := Data ((Head + I) mod Ring_Size);
         end loop;
         for I in N .. Block - 1 loop
            B (I) := 0.0;
         end loop;
         Head := (Head + N) mod Ring_Size;
         Count := Count - N;
      end Take;

      function Pending return Natural is (Count);
   end Voice_Ring;

   procedure Queue_Voice (Samples : Voice_Samples) is
   begin
      Voice_Ring.Put (Samples);
   end Queue_Voice;

   function Voice_Pending return Natural is (Voice_Ring.Pending);

   --  one-pole low-pass
   type LP is record
      Y : Float := 0.0;
   end record;
   function Coef (Fc : Float) return Float is (1.0 - Exp (-Two_Pi * Fc / Float (Rate)));
   function Run (F : in out LP; X, A : Float) return Float is
   begin
      F.Y := F.Y + A * (X - F.Y);
      return F.Y;
   end Run;

   Seed : Interfaces.Unsigned_32 := 22_222;
   function Noise return Float is
      use type Interfaces.Unsigned_32;
   begin
      Seed := Seed * 1_664_525 + 1_013_904_223;
      return Float (Seed / 256) / 8_388_608.0 - 1.0;
   end Noise;

   function Frac (X : Float) return Float is (X - Float'Floor (X));

   task Synth is
      entry Go;
   end Synth;

   task body Synth is
      Buf : Sample_Block;
      VB  : Voice_Block;
      VN  : Natural;
      Voice_Gain : Float;
      Duck       : Float := 1.0;      --  the rest of the sound, lowered while the radio speaks
      Duck_Hold  : Natural := 0;      --  samples to stay lowered after the last voice sample
      P   : Params;
      Touch_In : Float;
      Mute, Stop_Now : Boolean;
      --  state
      Eng_Phase : Float := 0.0;          --  in firing cycles
      Rpm_S     : Float := 0.0;          --  smoothed
      Thr_S     : Float := 0.0;
      Wind_A, Rumble_A, Horn_A, Flap_A, Master : Float := 0.0;
      Eng_LP, Wind_LP1, Wind_LP2, Rum_LP, Crash_LP, Prop_LP : LP;
      Horn_Phase, Flap_Phase : Float := 0.0;
      Bell_Phase, Bell_Env : Float := 0.0;
      Bell_Count : Integer := 0;             --  samples to the next strike
      Whine_Phase, Whine2_Phase, N1_S, AB_S : Float := 0.0;
      Blade_Phase : Float := 0.0;
      Rain_S : Float := 0.0;
      Rain_LP, Rain_HP, Thunder_LP, Thunder_LP2 : LP;
      Thunder_Wait : Integer := -1;          --  samples until the rumble starts
      Thunder_Env, Thunder_Amp, Thunder_Mod : Float := 0.0;
      Th_Delay, Th_Loud : Float;
      Touch_Env, Thump_Env, Squeal_Phase, Thump_Phase : Float := 0.0;
      Touch_Amp : Float := 0.0;
      Crash_Env : Float := 0.0;
      Was_Crashed : Boolean := False;
      Smooth : constant Float := 1.0 - Exp (-1.0 / (0.05 * Float (Rate)));   --  50 ms parameter glide
   begin
      select
         accept Go;
      or
         terminate;
      end select;
      Shared.Set_Ok (C_Open (Rate) = 0);
      while Shared.Ok loop
         Shared.Get (P, Touch_In, Mute, Stop_Now);
         exit when Stop_Now;
         if Touch_In > 0.0 then
            Touch_Amp := Touch_In;
            Touch_Env := 1.0;
            Thump_Env := 1.0;
         end if;
         Shared.Get_Thunder (Th_Delay, Th_Loud);
         if Th_Loud > 0.0 then
            Thunder_Wait := Integer (Th_Delay * Float (Rate));
            Thunder_Amp := Th_Loud;
         end if;
         if P.Crashed and not Was_Crashed then
            Crash_Env := 1.0;
         end if;
         Was_Crashed := P.Crashed;
         Voice_Ring.Take (VB, VN);
         Voice_Gain := (if Mute then 0.0 else 1.0 * (Float (Vol) / 80.0) ** 2);
         if VN > 0 then
            Duck_Hold := Rate / 2;    --  half a second after the call ends
         end if;
         declare
            Target_Master : constant Float := 
              (if Mute or P.Paused then 0.0 else 0.9 * (Float (Vol) / 80.0) ** 2);
            Tas  : constant Float := Float (P.TAS);
            Wind_Target : constant Float :=
              Float'Min ((Tas / 55.0) ** 2, 1.6) * (if P.Outside then 0.12 else 0.28);
            Rum_Target : constant Float :=
              (if P.On_Ground then Float'Min (Float (P.Ground_Spd) / 25.0, 1.0) * 0.35 else 0.0);
            Horn_Target : constant Float := (if P.Stall and not P.Crashed then 0.13 else 0.0);
            Flap_Target : constant Float := (if P.Flaps_Moving then 0.035 else 0.0);
            Rpm_Target : constant Float := (if P.Crashed then 0.0 else Float (P.RPM));
            A_Wind : constant Float := Coef (150.0 + Tas * 30.0);
            A_Wind2 : constant Float := Coef (300.0 + Tas * 45.0);
         begin
            for I in Buf'Range loop
               Rpm_S := Rpm_S + Smooth * (Rpm_Target - Rpm_S);
               Thr_S := Thr_S + Smooth * (Float (P.Throttle) - Thr_S);
               Wind_A := Wind_A + Smooth * (Wind_Target - Wind_A);
               Rumble_A := Rumble_A + Smooth * (Rum_Target - Rumble_A);
               Horn_A := Horn_A + Smooth * 0.5 * (Horn_Target - Horn_A);
               Flap_A := Flap_A + Smooth * (Flap_Target - Flap_A);
               Master := Master + Smooth * (Target_Master - Master);
               N1_S := N1_S + Smooth * ((if P.Crashed then 0.0 else Float (P.N1)) - N1_S);
               AB_S := AB_S + Smooth * 0.3 * ((if P.Afterburner and not P.Crashed then 1.0 else 0.0) - AB_S);
               Rain_S := Rain_S + Smooth * 0.2 * (Float (P.Rain) - Rain_S);
               if Thunder_Wait > 0 then
                  Thunder_Wait := Thunder_Wait - 1;
               elsif Thunder_Wait = 0 then
                  Thunder_Wait := -1;
                  Thunder_Env := 1.0;
               end if;
               declare
                  Fire_Hz : constant Float := Rpm_S / 60.0 * 2.0;   --  4 cylinders, 4-stroke
                  Ph  : Float;
                  Eng, Prop, Wind, Rum, Horn, Flap, Touch, Crash, S : Float;
                  Load : constant Float := 0.3 + 0.7 * Thr_S;
                  Running : constant Float := Float'Min (Rpm_S / 500.0, 1.0);
               begin
                  if P.Rotor then
                     --  helicopter: blade slap ("whop") at the blade-pass frequency (2 blades,
                     --  about 395 rpm), harder with more collective, plus the turbine whine
                     declare
                        Bpf  : constant Float := 13.2 * Rpm_S / 100.0;
                        Slap : Float;
                     begin
                        Blade_Phase := Frac (Blade_Phase + Bpf / Float (Rate));
                        Slap := Run (Prop_LP, Noise, Coef (220.0)) * 4.0 * Exp (-Blade_Phase * 9.0)
                          * (0.35 + 0.9 * Thr_S)
                          + 0.35 * Sin (Two_Pi * Blade_Phase) * Exp (-Blade_Phase * 4.0);
                        Whine_Phase := Frac (Whine_Phase + 6200.0 / Float (Rate));
                        Eng := 0.018 * Sin (Two_Pi * Whine_Phase) + Run (Eng_LP, Noise, Coef (900.0)) * 0.12;
                        Prop := Slap * (if P.Outside then 1.3 else 0.9) * Float'Min (Rpm_S / 50.0, 1.0);
                     end;
                  elsif P.Jet then
                     --  turbofan: blade-pass whine, broadband roar, afterburner rumble with crackle
                     declare
                        N : constant Float := Float'Min (N1_S, 1.1);
                        Crackle : constant Float :=
                          (if AB_S > 0.05 and then Noise > 0.985 then Noise * 3.0 else 0.0);
                     begin
                        Whine_Phase := Frac (Whine_Phase + (900.0 + 5200.0 * N) / Float (Rate));
                        Whine2_Phase := Frac (Whine2_Phase + (1500.0 + 7600.0 * N) / Float (Rate));
                        Eng := (0.05 * Sin (Two_Pi * Whine_Phase) + 0.025 * Sin (Two_Pi * Whine2_Phase))
                          * N * (if P.Outside then 0.7 else 1.0);
                        Eng := Eng + Run (Eng_LP, Noise, Coef (250.0 + 1800.0 * N)) * (0.05 + 0.55 * N * N)
                          * (if P.Outside then 1.4 else 1.0);
                        Prop := (Run (Prop_LP, Noise, Coef (110.0)) * 3.0 + Crackle) * AB_S * 0.9;
                     end;
                  else
                     Eng_Phase := Frac (Eng_Phase + Fire_Hz / Float (Rate) / 4.0);
                     Ph := Eng_Phase * 4.0;      --  4 firings per engine cycle
                     --  engine: firing pulses + harmonics + a slower half-order roughness
                     Eng := 0.50 * Sin (Two_Pi * Ph) + 0.28 * Sin (2.0 * Two_Pi * Ph + 0.6)
                       + 0.16 * Sin (3.0 * Two_Pi * Ph + 1.1) + 0.22 * Sin (Two_Pi * Eng_Phase * 2.0)
                       + 0.45 * Noise * Exp (-Frac (Ph) * 7.0) * Load;
                     Eng := Run (Eng_LP, Eng, Coef (500.0 + 900.0 * Thr_S)) * Load * Running
                       * (if P.Outside then 1.3 else 1.0);
                     --  propeller: blade-pass modulated air noise
                     Prop := Run (Prop_LP, Noise, Coef (900.0));
                     Prop := Prop * (0.5 + 0.5 * Sin (Two_Pi * Ph)) * (Rpm_S / 2700.0) ** 2 * 0.35;
                  end if;
                  Wind := Run (Wind_LP2, Run (Wind_LP1, Noise, A_Wind), A_Wind2) * Wind_A * 2.5;
                  Rum := Run (Rum_LP, Noise, Coef (70.0)) * Rumble_A * 4.0;
                  --  fire bell: a strike every 0.25 s, ringing out
                  if P.Fire_Bell and then not P.Crashed then
                     Bell_Count := Bell_Count - 1;
                     if Bell_Count <= 0 then
                        Bell_Count := Rate / 4;
                        Bell_Env := 1.0;
                     end if;
                  end if;
                  Bell_Env := Bell_Env * (1.0 - 9.0 / Float (Rate));
                  Bell_Phase := Frac (Bell_Phase + 2_300.0 / Float (Rate));
                  Horn_Phase := Frac (Horn_Phase + 1650.0 / Float (Rate));
                  Horn := Float'Max (-0.7, Float'Min (0.7, 2.5 * Sin (Two_Pi * Horn_Phase))) * Horn_A
                    * (0.85 + 0.15 * Sin (Two_Pi * Horn_Phase * 0.0045));
                  Flap_Phase := Frac (Flap_Phase + 330.0 / Float (Rate));
                  Flap := (Sin (Two_Pi * Flap_Phase) + 0.4 * Sin (2.0 * Two_Pi * Flap_Phase) + 0.3 * Noise) * Flap_A;
                  --  touchdown: tyre squeal (falling chirp) + thump
                  Touch := 0.0;
                  if Touch_Env > 0.001 then
                     Squeal_Phase := Frac (Squeal_Phase + (650.0 + 350.0 * Touch_Env) / Float (Rate));
                     Touch := (0.6 * Sin (Two_Pi * Squeal_Phase) + 0.4 * Noise) * Touch_Env * Touch_Amp * 0.35;
                     Touch_Env := Touch_Env * (1.0 - 1.0 / (0.12 * Float (Rate)));
                  end if;
                  if Thump_Env > 0.001 then
                     Thump_Phase := Frac (Thump_Phase + 55.0 / Float (Rate));
                     Touch := Touch + Sin (Two_Pi * Thump_Phase) * Thump_Env * Touch_Amp * 0.6;
                     Thump_Env := Thump_Env * (1.0 - 1.0 / (0.08 * Float (Rate)));
                  end if;
                  Crash := 0.0;
                  if Crash_Env > 0.001 then
                     Crash := Run (Crash_LP, Noise, Coef (600.0)) * Crash_Env * 1.5;
                     Crash_Env := Crash_Env * (1.0 - 1.0 / (0.6 * Float (Rate)));
                  end if;
                  --  rain drumming on the airframe: band-passed noise with random drops
                  declare
                     Hiss : constant Float := Run (Rain_LP, Noise, Coef (4000.0)) - Run (Rain_HP, Noise, Coef (600.0));
                     Drop : constant Float := (if Noise > 0.995 then Noise * 0.6 else 0.0);
                     Thunder : Float := 0.0;
                  begin
                     if Thunder_Env > 0.0005 then
                        Thunder_Mod := Thunder_Mod + 0.0004 * (Noise - Thunder_Mod * 0.02);
                        Thunder := Run (Thunder_LP2, Run (Thunder_LP, Noise, Coef (160.0)), Coef (90.0))
                          * Thunder_Env * Thunder_Amp * 9.0 * (0.6 + 0.4 * abs (Thunder_Mod) * 20.0);
                        Thunder_Env := Thunder_Env * (1.0 - 1.0 / (1.6 * Float (Rate)));
                     end if;
                     Wind := Wind + (Hiss * 0.5 + Drop) * Rain_S * (if P.Outside then 0.4 else 0.9) + Thunder;
                  end;
                  --  ducking: down to 40 % in about 0.1 s, back up over about 0.6 s
                  if Duck_Hold > 0 then
                     Duck_Hold := Duck_Hold - 1;
                     Duck := Duck + (0.4 - Duck) * (1.0 / (0.1 * Float (Rate)));
                  else
                     Duck := Duck + (1.0 - Duck) * (1.0 / (0.6 * Float (Rate)));
                  end if;
                  S := (Eng * 0.55 + Prop + Wind + Rum + Flap + Touch + Crash) * Master * Duck * (Float (Eff) / 100.0)
                    + Horn * Master + VB (I) * Voice_Gain
                    + 0.09 * Bell_Env * (Sin (Two_Pi * Bell_Phase) + 0.5 * Sin (2.76 * Two_Pi * Bell_Phase));     --  the stall horn is never lowered
                  S := Tanh (S);    --  soft clip
                  Buf (I) := short (S * 30_000.0);
               end;
            end loop;
         end;
         exit when C_Write (Buf, Block) /= 0;
      end loop;
      Shared.Set_Ok (False);
   exception
      when others => Shared.Set_Ok (False);
   end Synth;

   Started : Boolean := False;

   function Cfg_Path return String is
     ((if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".")
      & "/.config/ada-flightsim/sound.cfg");

   procedure Load_Volume is
      F : Ada.Text_IO.File_Type;
   begin
      if Ada.Directories.Exists (Cfg_Path) then
         Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Cfg_Path);
         while not Ada.Text_IO.End_Of_File (F) loop
            declare
               L : constant String := Ada.Strings.Fixed.Trim (Ada.Text_IO.Get_Line (F), Ada.Strings.Both);
            begin
               if L'Length > 7 and then L (L'First .. L'First + 6) = "volume=" then
                  Vol := Natural'Max (0, Integer'Min (100, Integer'Value (L (L'First + 7 .. L'Last))));
               end if;
               if L'Length > 8 and then L (L'First .. L'First + 7) = "effects=" then
                  Eff := Natural'Max (0, Integer'Min (100, Integer'Value (L (L'First + 8 .. L'Last))));
               end if;
            end;
         end loop;
         Ada.Text_IO.Close (F);
      end if;
   exception
      when others =>
         Ada.Text_IO.Put_Line ("sound.cfg: could not be read");
   end Load_Volume;

   procedure Save is
      F : Ada.Text_IO.File_Type;
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Cfg_Path));
      Ada.Text_IO.Create (F, Ada.Text_IO.Out_File, Cfg_Path);
      Ada.Text_IO.Put_Line (F, "# Ada Flight Simulator: sound");
      Ada.Text_IO.Put_Line (F, "volume=" & Ada.Strings.Fixed.Trim (Vol'Image, Ada.Strings.Left));
      Ada.Text_IO.Put_Line (F, "effects=" & Ada.Strings.Fixed.Trim (Eff'Image, Ada.Strings.Left));
      Ada.Text_IO.Close (F);
   exception
      when others =>
         Ada.Text_IO.Put_Line ("sound.cfg: could not be saved");
   end Save;

   procedure Set_Volume (Percent : Integer) is
   begin
      Vol := Natural'Max (0, Integer'Min (100, Percent));
      Save;
   end Set_Volume;

   procedure Set_Effects (Percent : Integer) is
   begin
      Eff := Natural'Max (0, Integer'Min (100, Percent));
      Save;
   end Set_Effects;

   function Effects return Natural is (Eff);

   function Volume return Natural is (Vol);

   procedure Start is
   begin
      if not Started then
         Started := True;
         Load_Volume;
         Synth.Go;
      end if;
   end Start;

   procedure Set (P : Params) is
   begin
      Shared.Set (P);
   end Set;

   procedure Touchdown (Sink_Rate : Real) is
   begin
      if Sink_Rate > 0.3 then
         Shared.Add_Touch (Float (Clamp (Sink_Rate / 2.0, 0.15, 1.0)));
      end if;
   end Touchdown;

   procedure Thunder (Delay_S, Loudness : Real) is
   begin
      Shared.Add_Thunder (Float (Delay_S), Float (Loudness));
   end Thunder;

   procedure Toggle_Mute is
   begin
      Shared.Toggle;
   end Toggle_Mute;

   function Muted return Boolean is (Shared.Is_Muted);
   function Available return Boolean is (Shared.Ok);

   procedure Stop is
   begin
      Shared.Request_Stop;
   end Stop;
end Sound;
