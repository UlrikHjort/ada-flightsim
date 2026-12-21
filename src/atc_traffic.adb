-- ***************************************************************************
--                     Ada Flight Simulator - Traffic on the frequency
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

with Ada.Numerics.Float_Random;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Ada.Characters.Handling;
with Atc_Flight;
with Geo;
with Nav;
with Traffic;
with Voice;

package body Atc_Traffic is

   subtype Real is Long_Float;

   function I (X : Real) return String is
      S : constant String := Integer'Image (Integer (X));
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end I;

   function Wrap180 (A : Real) return Real is
      X : Real := A;
   begin
      while X > 180.0 loop X := X - 360.0; end loop;
      while X < -180.0 loop X := X + 360.0; end loop;
      return X;
   end Wrap180;

   ------------------------------------------------------------------
   --  Callsigns on the radio
   ------------------------------------------------------------------
   type Text is access constant String;
   type Airline is record
      Code : String (1 .. 3);
      Word : Text;
   end record;
   function A (C : String; W : String) return Airline is (C, new String'(W));
   Airlines : constant array (Positive range <>) of Airline :=
     (A ("SAS", "Scandinavian"), A ("NAX", "Norwegian"), A ("NOZ", "Norwegian"), A ("NSZ", "Rednose"),
      A ("DLH", "Lufthansa"), A ("KLM", "K L M"), A ("BAW", "Speedbird"), A ("FIN", "Finnair"),
      A ("RYR", "Ryanair"), A ("EZY", "Easy"), A ("EJU", "Alpine"), A ("WZZ", "Wizz Air"),
      A ("BTI", "Air Baltic"), A ("SWR", "Swiss"), A ("AFR", "Airfrance"), A ("UAE", "Emirates"),
      A ("QTR", "Qatari"), A ("THY", "Turkish"), A ("DTR", "Danish"), A ("EWG", "Eurowings"),
      A ("AUA", "Austrian"), A ("LOT", "Lot"), A ("ICE", "Iceair"), A ("TAP", "Air Portugal"),
      A ("IBE", "Iberia"), A ("AEE", "Aegean"), A ("CFG", "Condor"), A ("TRA", "Transavia"),
      A ("TFL", "Orange"), A ("TOM", "Tomjet"), A ("FDX", "Fedex"), A ("UPS", "U P S"),
      A ("DHK", "World Express"), A ("CLX", "Cargolux"), A ("NJE", "Fraction"), A ("VJT", "Vista"),
      A ("BRX", "Braathens"), A ("SCW", "Malmo"), A ("JTD", "Jettime"), A ("SXS", "Sunexpress"),
      A ("EIN", "Shamrock"), A ("ACA", "Air Canada"), A ("UAL", "United"), A ("DAL", "Delta"),
      A ("AAL", "American"), A ("CCA", "Air China"), A ("SIA", "Singapore"), A ("ETD", "Etihad"),
      A ("SVA", "Saudia"), A ("ELY", "El Al"), A ("WIF", "Wideroe"), A ("NWG", "Nordwind"),
      A ("SFR", "Air Safari"), A ("HVN", "Viet Nam Airlines"), A ("KAL", "Korean Air"));

   Phonetic : constant array (Character range 'A' .. 'Z') of access constant String :=
     (new String'("Alpha"), new String'("Bravo"), new String'("Charlie"), new String'("Delta"),
      new String'("Echo"), new String'("Foxtrot"), new String'("Golf"), new String'("Hotel"),
      new String'("India"), new String'("Juliett"), new String'("Kilo"), new String'("Lima"),
      new String'("Mike"), new String'("November"), new String'("Oscar"), new String'("Papa"),
      new String'("Quebec"), new String'("Romeo"), new String'("Sierra"), new String'("Tango"),
      new String'("Uniform"), new String'("Victor"), new String'("Whiskey"), new String'("X-ray"),
      new String'("Yankee"), new String'("Zulu"));

   --  letters in the phonetic alphabet, digits one by one
   function Spell_All (S : String) return String is
      R : Unbounded_String;
      procedure Add (W : String) is
      begin
         if Length (R) > 0 then
            Append (R, " ");
         end if;
         Append (R, W);
      end Add;
   begin
      for C of S loop
         if C in 'A' .. 'Z' then
            Add (Phonetic (C).all);
         elsif C in '0' .. '9' then
            Add (Atc_Flight.Say_Digits ((1 => C)));
         end if;
      end loop;
      return To_String (R);
   end Spell_All;

   function Spoken_Callsign (Callsign : String) return String is
      C : constant String := Ada.Characters.Handling.To_Upper (Ada.Strings.Fixed.Trim (Callsign, Ada.Strings.Both));
   begin
      if C'Length >= 4 and then C (C'First .. C'First + 2) = (C (C'First .. C'First + 2))
        and then (for all K in C'First .. C'First + 2 => C (K) in 'A' .. 'Z')
        and then C (C'First + 3) in '0' .. '9'
      then
         for L of Airlines loop
            if L.Code = C (C'First .. C'First + 2) then
               return L.Word.all & " " & Spell_All (C (C'First + 3 .. C'Last));
            end if;
         end loop;
      end if;
      return Spell_All (C);
   end Spoken_Callsign;

   --  "an Airbus", "a Boeing" ... from the ICAO type code
   function Type_Word (Code : String) return String is
      C : constant String := Ada.Strings.Fixed.Trim (Code, Ada.Strings.Both);
   begin
      if C'Length < 2 then
         return "";
      elsif C (C'First) = 'A' and then C (C'First + 1) in '0' .. '9' then
         return "an Airbus";
      elsif C (C'First) = 'B' and then C (C'First + 1) in '0' .. '9' then
         return "a Boeing";
      elsif C (C'First) = 'E' and then C (C'First + 1) in '0' .. '9' then
         return "an Embraer";
      elsif C (C'First .. C'First + 1) = "AT" then
         return "an A T R";
      elsif C (C'First .. C'First + 1) = "DH" then
         return "a Dash eight";
      elsif C (C'First .. C'First + 1) = "CR" then
         return "a regional jet";
      elsif C (C'First) = 'C' and then C (C'First + 1) in '0' .. '9' then
         return "a Cessna";
      elsif C (C'First) = 'P' and then C (C'First + 1) in '0' .. '9' then
         return "a Piper";
      elsif C (C'First) = 'H' or else C (C'First .. C'First + 1) = "EC" then
         return "a helicopter";
      end if;
      return "";
   end Type_Word;

   Hours : constant array (1 .. 12) of access constant String :=
     (new String'("one"), new String'("two"), new String'("three"), new String'("four"), new String'("five"),
      new String'("six"), new String'("seven"), new String'("eight"), new String'("nine"), new String'("ten"),
      new String'("eleven"), new String'("twelve"));

   function Advisory (Own_Hdg, Brg_Deg, Dist_M, Own_Alt_Ft, Alt_Ft, Track_Deg : Long_Float) return String is
      Rel   : constant Real := Wrap180 (Brg_Deg - Own_Hdg);
      H     : Integer := Integer (Real'Rounding ((if Rel < 0.0 then Rel + 360.0 else Rel) / 30.0));
      Dir   : constant Real := Wrap180 (Track_Deg - Own_Hdg);
      D_Alt : constant Real := Real'Rounding ((Alt_Ft - Own_Alt_Ft) / 100.0) * 100.0;
   begin
      if H = 0 then
         H := 12;
      end if;
      return Hours (H).all & " o'clock, " & I (Real'Max (1.0, Dist_M / 1000.0)) & " kilometres, "
        & (if abs Dir < 45.0 then "same direction"
           elsif abs Dir > 135.0 then "opposite direction"
           elsif Dir > 0.0 then "crossing left to right" else "crossing right to left")
        & ", "
        & (if abs D_Alt < 300.0 then "same level"
           else Atc_Flight.Say_Altitude (abs D_Alt) & (if D_Alt > 0.0 then " above" else " below"));
   end Advisory;

   ------------------------------------------------------------------
   --  The aircraft around, with their altitude a while ago (climbing?)
   ------------------------------------------------------------------
   Max_T : constant := 64;
   type Seen is record
      Call      : String (1 .. 8) := (others => ' ');
      Kind      : String (1 .. 4) := (others => ' ');
      Info      : Traffic.Target_Info;
      Old_Alt   : Real := 0.0;       --  altitude at Old_T
      Old_T     : Real := -1.0;
      VS_Fpm    : Real := 0.0;
      Last_Here : Real := -1.0;      --  last seen (clock)
      Talked    : Real := -1.0E9;    --  last exchange with it
      Advised   : Real := -1.0E9;    --  last advisory about it
   end record;
   Known  : array (1 .. Max_T) of Seen;
   Clock  : Real := 0.0;
   Next_Chat : Real := 40.0;
   Last_L : Unbounded_String;
   Gen    : Ada.Numerics.Float_Random.Generator;
   Seeded : Boolean := False;

   function Rand return Real is (Real (Ada.Numerics.Float_Random.Random (Gen)));

   function Pad (S : String; N : Positive) return String is
      R : String (1 .. N) := (others => ' ');
      T : constant String := Ada.Strings.Fixed.Trim (S, Ada.Strings.Both);
   begin
      R (1 .. Integer'Min (N, T'Length)) := T (T'First .. T'First + Integer'Min (N, T'Length) - 1);
      return R;
   end Pad;

   procedure Note (T : Traffic.Target_Info; Callsign, Type_Code : String) is
      C : constant String := Pad (Callsign, 8);
      Slot : Natural := 0;
      Oldest : Positive := 1;
   begin
      if Ada.Strings.Fixed.Trim (Callsign, Ada.Strings.Both) = "" then
         return;
      end if;
      for K in Known'Range loop
         if Known (K).Call = C then
            Slot := K;
            exit;
         end if;
         if Known (K).Last_Here < Known (Oldest).Last_Here then
            Oldest := K;
         end if;
      end loop;
      if Slot = 0 then
         Slot := Oldest;
         Known (Slot) := (Call => C, Kind => Pad (Type_Code, 4), Info => T, Old_Alt => T.Alt_Ft, Old_T => Clock,
                          VS_Fpm => 0.0, Last_Here => Clock, Talked => -1.0E9, Advised => -1.0E9);
      end if;
      Known (Slot).Info := T;
      Known (Slot).Last_Here := Clock;
      if Clock - Known (Slot).Old_T >= 15.0 then
         Known (Slot).VS_Fpm := (T.Alt_Ft - Known (Slot).Old_Alt) / (Clock - Known (Slot).Old_T) * 60.0;
         Known (Slot).Old_Alt := T.Alt_Ft;
         Known (Slot).Old_T := Clock;
      end if;
   end Note;

   procedure Reset is
   begin
      Known := (others => <>);
      Clock := 0.0;
      Next_Chat := 40.0;
      Last_L := Null_Unbounded_String;
   end Reset;

   function Last_Line return String is (To_String (Last_L));

   function Speaker_For (C : String) return Voice.Speaker_Id is
      H : Natural := 0;
   begin
      for Ch of C loop
         H := (H * 7 + Character'Pos (Ch)) mod 1009;
      end loop;
      return Voice.Speaker_Id'Val (Voice.Speaker_Id'Pos (Voice.Other_1) + H mod 3);
   end Speaker_For;

   function Trimmed (C : String) return String is (Ada.Strings.Fixed.Trim (C, Ada.Strings.Both));

   --  a short exchange between the controller and aircraft K
   procedure Chat (K : Positive) is
      T   : Seen renames Known (K);
      Cs  : constant String := Spoken_Callsign (T.Call);
      Who : constant Voice.Speaker_Id := Speaker_For (T.Call);
      Fac : constant String := Atc_Flight.Facility_Name;
      Alt : constant Real := T.Info.Alt_Ft;
      Pick : constant Real := Rand;
   begin
      T.Talked := Clock;
      if T.VS_Fpm > 500.0 then
         declare
            L : constant Real := Real'Ceiling (Alt / 1000.0) * 1000.0 + 2000.0;
         begin
            Voice.Say (Cs & ", climb " & Atc_Flight.Say_Altitude (L) & ".");
            Voice.Say ("Climb " & Atc_Flight.Say_Altitude (L) & ", " & Cs & ".", Who);
            Last_L := To_Unbounded_String (Trimmed (T.Call) & ": climb " & Atc_Flight.Show_Altitude (L));
         end;
      elsif T.VS_Fpm < -500.0 then
         declare
            L : constant Real := Real'Max (3000.0, Real'Floor (Alt / 1000.0) * 1000.0 - 2000.0);
         begin
            Voice.Say (Cs & ", descend " & Atc_Flight.Say_Altitude (L) & ".");
            Voice.Say ("Descend " & Atc_Flight.Say_Altitude (L) & ", " & Cs & ".", Who);
            Last_L := To_Unbounded_String (Trimmed (T.Call) & ": descend " & Atc_Flight.Show_Altitude (L));
         end;
      elsif Pick < 0.35 then
         --  checking in
         Voice.Say (Fac & ", " & Cs & ", " & Atc_Flight.Say_Altitude (Real'Rounding (Alt / 100.0) * 100.0) & ".", Who);
         Voice.Say (Cs & ", " & Fac & ", radar contact.");
         Last_L := To_Unbounded_String (Trimmed (T.Call) & " checks in at " & Atc_Flight.Show_Altitude (Alt));
      elsif Pick < 0.7 then
         --  direct to a VOR ahead of it
         declare
            Found : Boolean := False;
         begin
            for St of Nav.Nearby (T.Info.Lat, T.Info.Lon, Nav.VOR, 80.0, 12) loop
               declare
                  B : constant Real := Geo.Bearing (T.Info.Lat, T.Info.Lon, St.Lat, St.Lon);
                  D : constant Real := Geo.Distance (T.Info.Lat, T.Info.Lon, St.Lat, St.Lon);
               begin
                  if not Found and then abs Wrap180 (B - T.Info.Track_Deg) < 40.0 and then D > 20_000.0 then
                     Found := True;
                     Voice.Say (Cs & ", proceed direct " & To_String (St.Name) & ".");
                     Voice.Say ("Direct " & To_String (St.Name) & ", " & Cs & ".", Who);
                     Last_L := To_Unbounded_String (Trimmed (T.Call) & ": direct " & To_String (St.Ident));
                  end if;
               end;
            end loop;
            if not Found then
               Voice.Say (Cs & ", maintain " & Atc_Flight.Say_Altitude (Real'Rounding (Alt / 1000.0) * 1000.0) & ".");
               Voice.Say ("Maintain " & Atc_Flight.Say_Altitude (Real'Rounding (Alt / 1000.0) * 1000.0) & ", "
                          & Cs & ".", Who);
               Last_L := To_Unbounded_String (Trimmed (T.Call) & ": maintain "
                                              & Atc_Flight.Show_Altitude (Real'Rounding (Alt / 1000.0) * 1000.0));
            end if;
         end;
      else
         --  off to the next controller
         declare
            M  : constant Natural := 118 + Natural (Rand * 17.0);
            F  : constant Natural := Natural (Rand * 39.0) * 25;          --  .000 .. .975
            Fs : constant String := Natural'Image (1000 + F);
            Freq_Said : constant String := Atc_Flight.Say_Digits (I (Real (M))) & " decimal "
              & Atc_Flight.Say_Digits (Fs (Fs'Last - 2 .. Fs'Last - (if F mod 100 = 0 then 2 else 1)));
            Freq_Shown : constant String := I (Real (M)) & "." & Fs (Fs'Last - 2 .. Fs'Last);
         begin
            Voice.Say (Cs & ", contact " & (if Alt > 20_000.0 then "upper control" else "approach") & " on "
                       & Freq_Said & ", good day.");
            Voice.Say (Freq_Said & ", good day, " & Cs & ".", Who);
            Last_L := To_Unbounded_String (Trimmed (T.Call) & ": contact " & Freq_Shown);
         end;
      end if;
   end Chat;

   procedure Update (Dt : Long_Float; P : Aircraft.State) is
      Here : Real := 0.0;
      procedure Each (T : Traffic.Target_Info; Callsign, Type_Code : String) is
      begin
         Note (T, Callsign, Type_Code);
      end Each;
   begin
      if not Atc_Flight.Active then
         return;
      end if;
      if not Seeded then
         Ada.Numerics.Float_Random.Reset (Gen);
         Seeded := True;
      end if;
      Clock := Clock + Dt;
      Here := Clock;
      Traffic.For_Each (Each'Access);

      --  a traffic advisory: the nearest aircraft close to you, once in 3 minutes each
      if not P.On_Ground and then Atc_Flight.Radio_Free then
         declare
            Best : Natural := 0;
            Best_D : Real := 9_000.0;
         begin
            for K in Known'Range loop
               declare
                  T : Seen renames Known (K);
               begin
                  if T.Last_Here = Here and then not T.Info.On_Ground
                    and then abs (T.Info.Alt_Ft - P.Alt / 0.3048) < 1_500.0
                    and then Clock - T.Advised > 180.0
                  then
                     declare
                        D : constant Real := Geo.Distance (P.Lat, P.Lon, T.Info.Lat, T.Info.Lon);
                     begin
                        if D < Best_D then
                           Best_D := D;
                           Best := K;
                        end if;
                     end;
                  end if;
               end;
            end loop;
            if Best /= 0 then
               declare
                  T   : Seen renames Known (Best);
                  Adv : constant String :=
                    Advisory (P.Heading, Geo.Bearing (P.Lat, P.Lon, T.Info.Lat, T.Info.Lon), Best_D,
                              P.Alt / 0.3048, T.Info.Alt_Ft, T.Info.Track_Deg);
                  Ty  : constant String := Type_Word (T.Kind);
               begin
                  T.Advised := Clock;
                  Atc_Flight.Advise
                    ("Traffic: " & Adv & " (" & Trimmed (T.Call) & " " & Trimmed (T.Kind) & ")",
                     Atc_Flight.Own_Callsign & ", traffic, " & Adv & (if Ty /= "" then ", " & Ty else "") & ".",
                     "Looking out");
                  return;
               end;
            end if;
         end;
      end if;

      --  now and then: the controller and another aircraft
      Next_Chat := Next_Chat - Dt;
      if Next_Chat <= 0.0 and then Atc_Flight.Radio_Free then
         declare
            Cand  : array (1 .. Max_T) of Positive;
            N     : Natural := 0;
         begin
            for K in Known'Range loop
               declare
                  T : Seen renames Known (K);
               begin
                  if T.Last_Here = Here and then not T.Info.On_Ground and then T.Info.Alt_Ft > 2_000.0
                    and then Clock - T.Talked > 300.0
                    and then Geo.Distance (P.Lat, P.Lon, T.Info.Lat, T.Info.Lon) < 120_000.0
                  then
                     N := N + 1;
                     Cand (N) := K;
                  end if;
               end;
            end loop;
            if N > 0 then
               Chat (Cand (1 + Integer'Min (N - 1, Integer (Real'Floor (Rand * Real (N))))));
               Next_Chat := 45.0 + Rand * 75.0;
            else
               Next_Chat := 20.0;
            end if;
         end;
      end if;
   end Update;
end Atc_Traffic;
