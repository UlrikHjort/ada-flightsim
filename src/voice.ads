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

--  The flight controller's voice: calls are spoken in a background task, one
--  after the other, through a radio (band-limited, static, squelch) mixed into
--  Sound, and printed as "ATC: ...".  Silent when the sound is off or muted.  Piper (neural voices, https://github.com/rhasspy/piper) is used when
--  it and a voice model are found, else espeak-ng.  Settings in
--  ~/.config/ada-flightsim/voice.cfg:
--    voice=on|off
--    piper=/path/to/piper            (else: on the PATH, ~/.local/bin, ~/piper, ~/prg/piper)
--    model=/path/to/voice.onnx       (else: ~/.local/share/piper, a female English voice first)
--    pilot_model=/path/to/voice.onnx (your own side of the radio; else a male voice if installed)
--  Other aircraft on the frequency get the remaining English voices in
--  ~/.local/share/piper (male ones first), each at its own pace.
package Voice is

   --  who is talking: the controller, you (read-backs and requests), or
   --  another aircraft on the frequency
   type Speaker_Id is (Controller, Pilot, Other_1, Other_2, Other_3);

   procedure Say (Text : String; Who : Speaker_Id := Controller);
   procedure Repeat;                     --  the controller's last call again
   function Busy return Boolean;         --  something is being said or waits to be said
   function Last return String;

   function Enabled return Boolean;
   procedure Set_Enabled (On : Boolean);
   function Available return Boolean;    --  Piper or espeak-ng found
   function Engine return String;        --  "Piper (en_US-kristin-medium)", "espeak-ng" or "none"
   procedure Shutdown;                   --  removes the temporary audio file

   --  one call through the radio into a WAV file (44.1 kHz), for listening tests
   procedure Render_To_File (Text, Path : String; Who : Speaker_Id := Controller);
end Voice;
