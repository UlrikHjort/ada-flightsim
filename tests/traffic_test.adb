-- ***************************************************************************
--                   Ada Flight Simulator - Traffic_Test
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

--  JSON reader (ADS-B style response, made-up data) and traffic level settings
with Ada.Text_IO; use Ada.Text_IO;
with Json_Lite;   use Json_Lite;
with Activity;    use Activity;

procedure Traffic_Test is
   Failed : Natural := 0;
   procedure Check (Ok : Boolean; What : String) is
   begin
      Put_Line ((if Ok then "ok    " else "FAIL  ") & What);
      if not Ok then
         Failed := Failed + 1;
      end if;
   end Check;

   Sample : constant String :=
     "{ ""ac"": [" & ASCII.LF
     & "  {""hex"":""abc123"",""flight"":""TEST12  "",""t"":""A20N"",""category"":""A3"","
     & """lat"":55.6,""lon"":12.65,""alt_baro"":2400,""gs"":152.5,""track"":221.3,""baro_rate"":-704,"
     & """mlat"":[],""nav_modes"":[""autopilot"",""approach""],""seen_pos"":0.4}," & ASCII.LF
     & "  {""hex"":""def456"",""t"":""C172"",""lat"":55.61,""lon"":12.6,""alt_baro"":""ground"",""gs"":0,"
     & """extra"":{""nested"":[1,2,{""x"":null}]},""flight"":null}," & ASCII.LF
     & "  {""hex"":""~0f00aa"",""lat"":-33.9,""lon"":151.2,""alt_baro"":-75,""note"":""a \""quoted\"" text""}" & ASCII.LF
     & "], ""now"": 1795880934501, ""msg"": ""No error"" }";

   N : Natural := 0;
   procedure Handle (F : Fields) is
   begin
      N := N + 1;
      case N is
         when 1 =>
            Check (Text (F, "flight") = "TEST12  ", "string with trailing spaces");
            Check (Number (F, "alt_baro") = 2400.0, "integer number");
            Check (abs (Number (F, "track") - 221.3) < 1.0E-9, "decimal number");
            Check (Number (F, "baro_rate") = -704.0, "negative number");
            Check (not Has (F, "mlat") and then not Has (F, "nav_modes"), "nested arrays skipped");
         when 2 =>
            Check (Text (F, "alt_baro") = "ground", "alt_baro ""ground""");
            Check (not Is_Number (F, "alt_baro"), "ground is not a number");
            Check (not Has (F, "flight"), "null left out");
            Check (Number (F, "gs") = 0.0, "zero");
         when 3 =>
            Check (Text (F, "hex") = "~0f00aa", "non-ICAO address");
            Check (Number (F, "lat") = -33.9 and then Number (F, "alt_baro") = -75.0, "southern hemisphere, negative altitude");
            Check (Text (F, "note") = "a ""quoted"" text", "escaped quotes");
         when others =>
            null;
      end case;
   end Handle;
begin
   For_Each_Object (Sample, "ac", Handle'Access);
   Check (N = 3, "three aircraft");

   Check (Apply ("air=high,ships=off,labels=no") = "", "apply levels");
   Check (Levels (Air_Traffic) = High and then Levels (Ships) = Off and then not Show_Labels, "levels set");
   Check (Apply ("all=low") = "" and then (for all C in Category => Levels (C) = Low), "all=low");
   Check (Apply ("planes=high") /= "", "unknown category rejected");
   Check (Apply ("air=lots") /= "", "unknown level rejected");
   Check (Density (Air_Traffic) > 0.0 and then Apply ("air=off") = "" and then Density (Air_Traffic) = 0.0, "density");

   if Failed = 0 then
      Put_Line ("traffic_test: all passed");
   else
      Put_Line ("traffic_test:" & Failed'Image & " FAILED");
      raise Program_Error;
   end if;
end Traffic_Test;
