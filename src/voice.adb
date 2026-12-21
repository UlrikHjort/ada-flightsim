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
with Ada.Unchecked_Deallocation;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with Ada.Streams.Stream_IO;
with Ada.Streams; use Ada.Streams;
with Ada.Numerics.Float_Random;
with Ada.Numerics.Elementary_Functions; use Ada.Numerics.Elementary_Functions;
with Interfaces; use Interfaces;
with Sound;

package body Voice is

   function Home return String is
     (if Ada.Environment_Variables.Exists ("HOME") then Ada.Environment_Variables.Value ("HOME") else ".");

   function Cfg_Path return String is (Home & "/.config/ada-flightsim/voice.cfg");

   --  settings from voice.cfg
   On_Flag    : Boolean := True;
   Piper_Cfg, Model_Cfg, Pilot_Cfg : Unbounded_String;

   procedure Load is
      F : Ada.Text_IO.File_Type;
   begin
      if Ada.Directories.Exists (Cfg_Path) then
         Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Cfg_Path);
         while not Ada.Text_IO.End_Of_File (F) loop
            declare
               L : constant String := Ada.Strings.Fixed.Trim (Ada.Text_IO.Get_Line (F), Ada.Strings.Both);
            begin
               if L = "voice=off" then
                  On_Flag := False;
               elsif L'Length > 6 and then L (L'First .. L'First + 5) = "piper=" then
                  Piper_Cfg := To_Unbounded_String (L (L'First + 6 .. L'Last));
               elsif L'Length > 6 and then L (L'First .. L'First + 5) = "model=" then
                  Model_Cfg := To_Unbounded_String (L (L'First + 6 .. L'Last));
               end if;
               if L'Length > 12 and then L (L'First .. L'First + 11) = "pilot_model=" then
                  Pilot_Cfg := To_Unbounded_String (L (L'First + 12 .. L'Last));
               end if;
            end;
         end loop;
         Ada.Text_IO.Close (F);
      end if;
   exception
      when others => null;
   end Load;

   function Is_Exec (P : String) return Boolean is
     (P /= "" and then GNAT.OS_Lib.Is_Executable_File (P));

   Places : constant array (1 .. 3) of access constant String :=
     (new String'("/.local/bin/piper"), new String'("/piper/piper"), new String'("/prg/piper/piper"));

   function Find_Piper return String is
      On_Path : constant GNAT.OS_Lib.String_Access := GNAT.OS_Lib.Locate_Exec_On_Path ("piper");
   begin
      if Is_Exec (To_String (Piper_Cfg)) then
         return To_String (Piper_Cfg);
      elsif GNAT.OS_Lib."/=" (On_Path, null) then
         return On_Path.all;
      end if;
      for P of Places loop
         if Is_Exec (Home & P.all) then
            return Home & P.all;
         end if;
      end loop;
      return "";
   end Find_Piper;

   Prefer : constant array (1 .. 5) of access constant String :=
     (new String'("en_US-kristin-medium"), new String'("en_GB-cori-high"), new String'("en_GB-cori-medium"),
      new String'("en_US-lessac-high"), new String'("en_US-lessac-medium"));

   --  the configured model, else a female English voice (softest first), else any English one
   function Find_Model return String is
      Dir : constant String := Home & "/.local/share/piper";
   begin
      if To_String (Model_Cfg) /= "" and then Ada.Directories.Exists (To_String (Model_Cfg)) then
         return To_String (Model_Cfg);
      end if;
      if not Ada.Directories.Exists (Dir) then
         return "";
      end if;
      for P of Prefer loop
         if Ada.Directories.Exists (Dir & "/" & P.all & ".onnx") then
            return Dir & "/" & P.all & ".onnx";
         end if;
      end loop;
      declare
         use Ada.Directories;
         Srch : Search_Type;
         E    : Directory_Entry_Type;
      begin
         Start_Search (Srch, Dir, "en_*.onnx", (Ordinary_File => True, others => False));
         if More_Entries (Srch) then
            Get_Next_Entry (Srch, E);
            return Full_Name (E);
         end if;
      end;
      return "";
   exception
      when others => return "";
   end Find_Model;

   --  "sample_rate": N in the model's .onnx.json (Piper voices are mostly 22050 Hz)
   function Sample_Rate (Model_Path : String) return Positive is
      F : Ada.Text_IO.File_Type;
      Key : constant String := """sample_rate"":";
   begin
      Ada.Text_IO.Open (F, Ada.Text_IO.In_File, Model_Path & ".json");
      while not Ada.Text_IO.End_Of_File (F) loop
         declare
            L : constant String := Ada.Text_IO.Get_Line (F);
            K : constant Natural := Ada.Strings.Fixed.Index (L, Key);
         begin
            if K > 0 then
               declare
                  Rest : constant String := L (K + Key'Length .. L'Last);
                  E    : Natural := Rest'First;
               begin
                  while E <= Rest'Last and then Rest (E) not in '0' .. '9' loop
                     E := E + 1;
                  end loop;
                  declare
                     B : constant Natural := E;
                  begin
                     while E <= Rest'Last and then Rest (E) in '0' .. '9' loop
                        E := E + 1;
                     end loop;
                     Ada.Text_IO.Close (F);
                     return Positive'Value (Rest (B .. E - 1));
                  end;
               end;
            end if;
         end;
      end loop;
      Ada.Text_IO.Close (F);
      return 22_050;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (F) then
            Ada.Text_IO.Close (F);
         end if;
         return 22_050;
   end Sample_Rate;

   Piper  : Unbounded_String;
   Rate   : Positive := 22_050;
   Model  : Unbounded_String;            --  the controller's

   --  each speaker: a Piper model and its rate, a pace, an espeak-ng voice and the static
   type Voice_Setup is record
      Model  : Unbounded_String;
      Rate   : Positive := 22_050;
      Pace   : Unbounded_String;          --  Piper --length_scale
      Espeak : Unbounded_String;
      Static : Float := 1.0;
   end record;
   Setup : array (Speaker_Id) of Voice_Setup :=
     (Controller => (Null_Unbounded_String, 22_050, To_Unbounded_String ("1.0"), To_Unbounded_String ("en-gb+f3"), 1.0),
      Pilot      => (Null_Unbounded_String, 22_050, To_Unbounded_String ("0.95"), To_Unbounded_String ("en-gb+m3"), 0.5),
      Other_1    => (Null_Unbounded_String, 22_050, To_Unbounded_String ("0.9"), To_Unbounded_String ("en-us+m1"), 1.4),
      Other_2    => (Null_Unbounded_String, 22_050, To_Unbounded_String ("1.05"), To_Unbounded_String ("en+m4"), 1.6),
      Other_3    => (Null_Unbounded_String, 22_050, To_Unbounded_String ("0.85"), To_Unbounded_String ("en-gb+m2"), 1.8));

   --  the pilot: a male voice first
   Pilot_Prefer : constant array (1 .. 7) of access constant String :=
     (new String'("en_US-ryan-high"), new String'("en_GB-alan-medium"), new String'("en_US-joe-medium"),
      new String'("en_GB-northern_english_male-medium"), new String'("en_US-john-medium"),
      new String'("en_GB-cori-high"), new String'("en_US-lessac-high"));
   Other_Prefer : constant array (1 .. 9) of access constant String :=
     (new String'("en_US-ryan-high"), new String'("en_GB-alan-medium"), new String'("en_US-joe-medium"),
      new String'("en_GB-northern_english_male-medium"), new String'("en_US-john-medium"),
      new String'("en_GB-cori-high"), new String'("en_US-lessac-medium"), new String'("en_US-lessac-high"),
      new String'("en_GB-cori-medium"));

   --  the voices for the pilot and the other aircraft, from what is installed
   procedure Assign_Voices is
      Dir  : constant String := Home & "/.local/share/piper";
      Used : array (Speaker_Id) of Boolean := (others => False);
      function Path (N : String) return String is (Dir & "/" & N & ".onnx");
      function Taken (P : String) return Boolean is
      begin
         for S in Speaker_Id loop
            if To_String (Setup (S).Model) = P then
               return True;
            end if;
         end loop;
         return False;
      end Taken;
      procedure Give (S : Speaker_Id; P : String) is
      begin
         Setup (S).Model := To_Unbounded_String (P);
         Setup (S).Rate := Sample_Rate (P);
         Used (S) := True;
      end Give;
   begin
      Give (Controller, To_String (Model));
      if Length (Pilot_Cfg) > 0 and then Ada.Directories.Exists (To_String (Pilot_Cfg)) then
         Give (Pilot, To_String (Pilot_Cfg));
      else
         for N of Pilot_Prefer loop
            if not Used (Pilot) and then Ada.Directories.Exists (Path (N.all)) and then not Taken (Path (N.all)) then
               Give (Pilot, Path (N.all));
            end if;
         end loop;
      end if;
      for S in Other_1 .. Other_3 loop
         for N of Other_Prefer loop
            if not Used (S) and then Ada.Directories.Exists (Path (N.all)) and then not Taken (Path (N.all)) then
               Give (S, Path (N.all));
            end if;
         end loop;
      end loop;
      --  not enough voices: share them (the pace still differs)
      for S in Speaker_Id loop
         if not Used (S) then
            Give (S, To_String (Setup (if S = Other_2 then Pilot elsif S = Other_3 then Other_1
                                       else Controller).Model));
         end if;
      end loop;
   exception
      when others => null;
   end Assign_Voices;
   Espeak : GNAT.OS_Lib.String_Access;
   Shell  : constant String := "/bin/sh";

   function Use_Piper return Boolean is (Length (Piper) > 0 and then Length (Model) > 0);
   function Available return Boolean is (Use_Piper or else GNAT.OS_Lib."/=" (Espeak, null));

   function Engine return String is
     (if Use_Piper then "Piper (" & Ada.Directories.Base_Name (To_String (Model)) & ")"
      elsif GNAT.OS_Lib."/=" (Espeak, null) then "espeak-ng" else "none");

   Last_Call : Unbounded_String;

   function Enabled return Boolean is (On_Flag);
   function Last return String is (To_String (Last_Call));

   procedure Set_Enabled (On : Boolean) is
      F : Ada.Text_IO.File_Type;
   begin
      On_Flag := On;
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Cfg_Path));
      Ada.Text_IO.Create (F, Ada.Text_IO.Out_File, Cfg_Path);
      Ada.Text_IO.Put_Line (F, "# Ada Flight Simulator: flight controller voice");
      Ada.Text_IO.Put_Line (F, (if On then "voice=on" else "voice=off"));
      if Length (Piper_Cfg) > 0 then
         Ada.Text_IO.Put_Line (F, "piper=" & To_String (Piper_Cfg));
      end if;
      if Length (Model_Cfg) > 0 then
         Ada.Text_IO.Put_Line (F, "model=" & To_String (Model_Cfg));
      end if;
      if Length (Pilot_Cfg) > 0 then
         Ada.Text_IO.Put_Line (F, "pilot_model=" & To_String (Pilot_Cfg));
      end if;
      Ada.Text_IO.Close (F);
   exception
      when others =>
         Ada.Text_IO.Put_Line ("voice.cfg: could not be saved");
   end Set_Enabled;

   --  calls waiting to be spoken: a short queue, the oldest dropped when it is full
   Max_Wait : constant := 6;
   type Call_Array is array (1 .. Max_Wait) of Unbounded_String;

   protected Queue is
      procedure Put (S : String);
      procedure Get (S : out Unbounded_String; Got : out Boolean);
      function Waiting return Natural;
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
      function Waiting return Natural is (Count);
   end Queue;

   Speaking : Boolean := False with Atomic;     --  the speaker task is making a call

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

   ------------------------------------------------------------------
   --  The radio: the synthesised voice is band-limited (350 .. 2800 Hz),
   --  slightly overdriven and mixed with static; the squelch opens with a
   --  click and a hiss and closes with a short tail.  Played by Sound.
   ------------------------------------------------------------------
   type Samples is array (Natural range <>) of Float;
   type Samples_Access is access Samples;
   procedure Free is new Ada.Unchecked_Deallocation (Samples, Samples_Access);

   function Tmp_File return String is
     ((if Ada.Environment_Variables.Exists ("TMPDIR") then Ada.Environment_Variables.Value ("TMPDIR") else "/tmp")
      & "/ada-flightsim-voice-"
      & Ada.Strings.Fixed.Trim (Integer'Image (GNAT.OS_Lib.Pid_To_Integer (GNAT.OS_Lib.Current_Process_Id)),
                                Ada.Strings.Left) & ".pcm");

   --  16-bit mono samples of the file: raw (Piper) or a WAV (espeak-ng, rate from its header)
   procedure Read_Audio (Path : String; Out_Rate : in out Positive; Result : out Samples_Access) is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      Result := null;
      Open (F, In_File, Path);
      declare
         Len  : constant Stream_Element_Offset := Stream_Element_Offset (Size (F));
         Data : Stream_Element_Array (1 .. Len);
         Last : Stream_Element_Offset;
         First : Stream_Element_Offset := 1;
         Stop  : Stream_Element_Offset := Len;
         function U32 (At_I : Stream_Element_Offset) return Natural is
           (Natural (Data (At_I)) + 256 * Natural (Data (At_I + 1)) + 65_536 * Natural (Data (At_I + 2))
            + 16_777_216 * Natural (Data (At_I + 3) mod 64));
      begin
         Read (F, Data, Last);
         Close (F);
         if Last > 44 and then Character'Val (Data (1)) = 'R' and then Character'Val (Data (2)) = 'I' then
            --  RIFF/WAVE: walk the chunks to "fmt " (rate) and "data"
            declare
               K : Stream_Element_Offset := 13;
            begin
               while K + 8 <= Last loop
                  declare
                     Id   : constant String := (Character'Val (Data (K)), Character'Val (Data (K + 1)),
                                                 Character'Val (Data (K + 2)), Character'Val (Data (K + 3)));
                     Size_C : constant Natural := U32 (K + 4);
                  begin
                     if Id = "fmt " then
                        Out_Rate := Positive (U32 (K + 12));
                     elsif Id = "data" then
                        First := K + 8;
                        Stop := Stream_Element_Offset'Min (Last, K + 7 + Stream_Element_Offset (Size_C));
                        exit;
                     end if;
                     K := K + 8 + Stream_Element_Offset (Size_C);
                  end;
               end loop;
            end;
         else
            Stop := Last;
         end if;
         declare
            N : constant Natural := Natural ((Stop - First + 1) / 2);
         begin
            Result := new Samples (0 .. Integer'Max (N, 1) - 1);
            Result.all := (others => 0.0);
            for I in 0 .. N - 1 loop
               declare
                  Lo : constant Unsigned_16 := Unsigned_16 (Data (First + Stream_Element_Offset (2 * I)));
                  Hi : constant Unsigned_16 := Unsigned_16 (Data (First + Stream_Element_Offset (2 * I + 1)));
                  U  : constant Unsigned_16 := Lo or Shift_Left (Hi, 8);
               begin
                  Result (I) := Float (Integer_16'Val (if U >= 32_768 then Integer (U) - 65_536 else Integer (U)))
                    / 32_768.0;
               end;
            end loop;
         end;
      end;
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         Result := null;
   end Read_Audio;

   --  RBJ biquad
   type Biquad is record
      B0, B1, B2, A1, A2 : Float := 0.0;
      X1, X2, Y1, Y2 : Float := 0.0;
   end record;

   function Make (High_Pass : Boolean; Fc, Fs : Float) return Biquad is
      W0    : constant Float := 2.0 * Ada.Numerics.Pi * Fc / Fs;
      Alpha : constant Float := Sin (W0) / (2.0 * 0.707);
      C     : constant Float := Cos (W0);
      A0    : constant Float := 1.0 + Alpha;
      Q     : Biquad;
   begin
      if High_Pass then
         Q.B0 := (1.0 + C) / 2.0 / A0;
         Q.B1 := -(1.0 + C) / A0;
      else
         Q.B0 := (1.0 - C) / 2.0 / A0;
         Q.B1 := (1.0 - C) / A0;
      end if;
      Q.B2 := Q.B0;
      Q.A1 := -2.0 * C / A0;
      Q.A2 := (1.0 - Alpha) / A0;
      return Q;
   end Make;

   function Run (Q : in out Biquad; X : Float) return Float is
      Y : constant Float := Q.B0 * X + Q.B1 * Q.X1 + Q.B2 * Q.X2 - Q.A1 * Q.Y1 - Q.A2 * Q.Y2;
   begin
      Q.X2 := Q.X1;
      Q.X1 := X;
      Q.Y2 := Q.Y1;
      Q.Y1 := Y;
      return Y;
   end Run;

   --  a radio band: two high-passes at 350 Hz and two low-passes at 2800 Hz
   type Band is record
      H1, H2, L1, L2 : Biquad;
   end record;
   function Make_Band (Fs : Float) return Band is
     (Make (True, 350.0, Fs), Make (True, 350.0, Fs), Make (False, 2800.0, Fs), Make (False, 2800.0, Fs));
   function Run (B : in out Band; X : Float) return Float is
     (Run (B.L2, Run (B.L1, Run (B.H2, Run (B.H1, X)))));

   Gen : Ada.Numerics.Float_Random.Generator;
   function White return Float is (2.0 * Ada.Numerics.Float_Random.Random (Gen) - 1.0);

   --  the voice through the radio, at Sound.Voice_Rate
   function Transmit (V : Samples; Fs_In : Positive; Static_Gain : Float := 1.0) return Sound.Voice_Samples is
      Fs     : constant Float := Float (Fs_In);
      Open_N : constant Natural := Natural (0.22 * Fs);     --  squelch hiss before the voice
      Tail_N : constant Natural := Natural (0.16 * Fs);     --  squelch tail after it
      Total  : constant Natural := Open_N + V'Length + Tail_N;
      Out_N  : constant Natural := Natural (Float (Total) * Float (Sound.Voice_Rate) / Fs);
      Radio  : Samples (0 .. Total - 1);
      VB     : Band := Make_Band (Fs);
      NB     : Band := Make_Band (Fs);
      Peak   : Float := 1.0E-3;
      Drive  : constant Float := 2.2;
      Wander, Crackle : Float := 0.0;
   begin
      for X of V loop
         Peak := Float'Max (Peak, abs X);
      end loop;
      for I in Radio'Range loop
         declare
            Voice : Float := 0.0;
            Noise_Level : Float;
            Static : Float;
         begin
            if I >= Open_N and then I < Open_N + V'Length then
               Voice := Run (VB, V (V'First + I - Open_N) * 0.8 / Peak);
               Voice := Tanh (Drive * Voice) / Tanh (Drive);
            end if;
            --  static: wavering band-limited hiss, louder while the squelch opens and closes
            Wander := Wander + (White * 0.5 - Wander) * (3.0 / Fs);
            Noise_Level := 0.06 + 0.04 * Wander;
            if I < Open_N then
               Noise_Level := Noise_Level + 0.10;
            elsif I >= Open_N + V'Length then
               Noise_Level := Noise_Level + 0.30 * (1.0 - Float (I - Open_N - V'Length) / Float (Tail_N));
            end if;
            if Ada.Numerics.Float_Random.Random (Gen) < 0.0006 then
               Crackle := 0.25 * White;          --  a crackle
            end if;
            Crackle := Crackle * 0.93;
            Static := (Run (NB, White) * 2.5 * Noise_Level + Crackle) * Static_Gain;
            Radio (I) := 0.85 * Voice + Static;
            --  the clicks of the transmit key
            if I < Natural (0.004 * Fs) or else I >= Total - Natural (0.004 * Fs) then
               Radio (I) := Radio (I) + 0.3 * White;
            end if;
         end;
      end loop;
      --  to the mixer rate (linear interpolation)
      declare
         Out_S : Sound.Voice_Samples (1 .. Out_N);
         Step  : constant Float := Fs / Float (Sound.Voice_Rate);
      begin
         for K in Out_S'Range loop
            declare
               Pos : constant Float := Float (K - 1) * Step;
               J   : constant Natural := Natural'Min (Natural (Float'Floor (Pos)), Total - 2);
               F   : constant Float := Pos - Float (J);
            begin
               Out_S (K) := Float'Max (-1.0, Float'Min (1.0, Radio (J) * (1.0 - F) + Radio (J + 1) * F));
            end;
         end loop;
         return Out_S;
      end;
   end Transmit;

   --  the call through the radio ("" if no voice could be made)
   function Synthesize (Text : String; Who : Speaker_Id := Controller) return Sound.Voice_Samples is
      File : constant String := Tmp_File;
      --  sh -c '...' sh TEXT PROGRAM MODEL FILE: the voice into FILE (overwritten each call)
      Args : GNAT.OS_Lib.Argument_List :=
        (if Use_Piper then
           (new String'("-c"),
            new String'("printf '%s' ""$1"" | ""$2"" --model ""$3"" --length_scale ""$5"" --output_raw > ""$4"""
                        & " 2>/dev/null"),
            new String'("sh"), new String'(Text), new String'(To_String (Piper)),
            new String'(To_String (Setup (Who).Model)), new String'(File), new String'(To_String (Setup (Who).Pace)))
         elsif GNAT.OS_Lib."/=" (Espeak, null) then
           (new String'("-c"),
            new String'("""$2"" -v ""$3"" -s 160 --stdout ""$1"" > ""$4"" 2>/dev/null"),
            new String'("sh"), new String'(Text), new String'(Espeak.all),
            new String'(To_String (Setup (Who).Espeak)), new String'(File))
         else (1 .. 0 => null));
      Ok  : Boolean := False;
      Fs  : Positive := (if Use_Piper then Setup (Who).Rate else Rate);
      Pcm : Samples_Access;
   begin
      if Args'Length > 0 then
         GNAT.OS_Lib.Spawn (Shell, Args, Ok);
         for A of Args loop
            GNAT.OS_Lib.Free (A);
         end loop;
      end if;
      if Ok then
         Read_Audio (File, Fs, Pcm);
         if Pcm /= null and then Pcm'Length > 100 then
            declare
               R : constant Sound.Voice_Samples := Transmit (Pcm.all, Fs, Setup (Who).Static);
            begin
               Free (Pcm);
               return R;
            end;
         end if;
         Free (Pcm);
      end if;
      if Use_Piper and then Who /= Controller and then Setup (Who).Model /= Setup (Controller).Model then
         --  this voice does not work with this Piper: from now on the controller's, at this speaker's pace
         Ada.Text_IO.Put_Line ("voice: " & Ada.Directories.Simple_Name (To_String (Setup (Who).Model))
                               & " gives no sound, using " & Ada.Directories.Simple_Name (To_String (Model)));
         Setup (Who).Model := Setup (Controller).Model;
         Setup (Who).Rate := Setup (Controller).Rate;
         return Synthesize (Text, Who);
      end if;
      return (1 .. 0 => 0.0);
   end Synthesize;

   procedure Render_To_File (Text, Path : String; Who : Speaker_Id := Controller) is
      use Ada.Streams.Stream_IO;
      R : constant Sound.Voice_Samples := Synthesize (Plain (Text), Who);
      F : File_Type;
      procedure Put32 (X : Natural) is
      begin
         Write (F, (Stream_Element (X mod 256), Stream_Element ((X / 256) mod 256),
                    Stream_Element ((X / 65_536) mod 256), Stream_Element (X / 16_777_216)));
      end Put32;
      procedure Put_S (T : String) is
      begin
         for C of T loop
            Write (F, (1 => Stream_Element (Character'Pos (C))));
         end loop;
      end Put_S;
      Data : Stream_Element_Array (1 .. Stream_Element_Offset (2 * R'Length));
   begin
      for K in R'Range loop
         declare
            V : constant Integer := Integer (R (K) * 32_000.0);
            U : constant Natural := (if V < 0 then V + 65_536 else V);
         begin
            Data (Stream_Element_Offset (2 * (K - R'First) + 1)) := Stream_Element (U mod 256);
            Data (Stream_Element_Offset (2 * (K - R'First) + 2)) := Stream_Element (U / 256);
         end;
      end loop;
      Create (F, Out_File, Path);
      Put_S ("RIFF"); Put32 (36 + Data'Length); Put_S ("WAVE");
      Put_S ("fmt "); Put32 (16);
      Write (F, (1, 0, 1, 0));                        --  PCM, mono
      Put32 (Sound.Voice_Rate); Put32 (2 * Sound.Voice_Rate);
      Write (F, (2, 0, 16, 0));                       --  2 bytes per frame, 16 bits
      Put_S ("data"); Put32 (Data'Length);
      Write (F, Data);
      Close (F);
   end Render_To_File;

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
            Speaking := True;
            Queue.Get (S, Got);
            exit when not Got;
            declare
               --  the first character is the speaker
               Who : constant Speaker_Id := Speaker_Id'Val (Character'Pos (Element (S, 1)) - 48);
               R : constant Sound.Voice_Samples := Synthesize (Slice (S, 2, Length (S)), Who);
            begin
               if R'Length > 0 then
                  Sound.Queue_Voice (R);
               end if;
            end;
         end loop;
         Speaking := False;
      end loop;
   exception
      when others =>
         Speaking := False;
   end Speaker;

   procedure Shutdown is
   begin
      if Ada.Directories.Exists (Tmp_File) then
         Ada.Directories.Delete_File (Tmp_File);
      end if;
   exception
      when others => null;
   end Shutdown;


   procedure Say (Text : String; Who : Speaker_Id := Controller) is
   begin
      if Who = Controller then
         Last_Call := To_Unbounded_String (Text);
      end if;
      Ada.Text_IO.Put_Line ((case Who is when Controller => "ATC: ", when Pilot => "Pilot: ",
                             when others => "Radio: ") & Text);
      if On_Flag and then Available and then Sound.Available and then not Sound.Muted then
         Queue.Put (Character'Val (48 + Speaker_Id'Pos (Who)) & Plain (Text));
         select
            Speaker.Wake;
         or
            delay 0.02;     --  busy speaking: it takes the queued call next
         end select;
      end if;
   end Say;

   function Busy return Boolean is
     (Speaking or else Queue.Waiting > 0 or else Sound.Voice_Pending > 0);

   procedure Repeat is
   begin
      if Length (Last_Call) > 0 then
         Say (To_String (Last_Call));
      end if;
   end Repeat;
begin
   Ada.Numerics.Float_Random.Reset (Gen);
   Load;
   Piper := To_Unbounded_String (Find_Piper);
   if Length (Piper) > 0 then
      Model := To_Unbounded_String (Find_Model);
      if Length (Model) > 0 then
         Rate := Sample_Rate (To_String (Model));
         Assign_Voices;
      end if;
   end if;
   Espeak := GNAT.OS_Lib.Locate_Exec_On_Path ("espeak-ng");
end Voice;
