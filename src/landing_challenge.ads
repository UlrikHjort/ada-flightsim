-- ***************************************************************************
--                     Ada Flight Simulator - Landing challenge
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


--  Landing challenges: ready-made approaches, each with its airport, aircraft,
--  weather and hour, flown from the final approach to the full stop and
--  scored out of 100: how soft, how close to the centre line and to the
--  touchdown point, and staying on the runway.  The best scores are kept in
--  ~/.config/ada-flightsim/landing.cfg.
with Aircraft;

package Landing_Challenge is

   type Text is access constant String;

   type Challenge is record
      Id, Title, Hint, Airport, Runway, Aircraft_Id, Metar : Text;
      Height_Ft   : Long_Float;            --  above the threshold at the start (on a 3 degree slope)
      Speed_Kt    : Long_Float;
      Night       : Boolean := False;
      Engine_Out  : Boolean := False;
      Level       : Positive := 1;         --  1 easy, 2 medium, 3 hard
   end record;
   type Challenge_Array is array (Positive range <>) of Challenge;
   All_Challenges : constant Challenge_Array;

   --  how far before the threshold the approach starts (m)
   function Start_Distance (C : Challenge) return Long_Float;

   --  the aircraft is on the approach to challenge K; Lat .. Hdg: the runway
   --  start point (Airports.Runway_Start) and its height.  Keep: save a new best score
   procedure Start (K : Positive; Lat, Lon, Elev_M, Hdg : Long_Float; Keep : Boolean := True);
   procedure Stop;
   function Active return Boolean;
   function Current return Natural;           --  the challenge flown, 0: none

   procedure Update (Dt : Long_Float; P : Aircraft.State);     --  each frame

   function Status (Line : Positive) return String;   --  for the HUD box, "" past the last line
   function Good return Boolean;                      --  on the slope and the centre line
   function Take_Message return String;               --  "" if none; cleared when read
   function Final_Score return Integer;               --  -1 until it is over

   function Best (K : Positive) return Integer;       --  -1: not flown
   function Level_Name (Level : Positive) return String is
     (case Level is when 1 => "easy", when 2 => "medium", when others => "hard");

   --  the score of a landing (Total 0 .. 100)
   type Landing is record
      Sink_Fpm  : Long_Float := 0.0;       --  the hardest touchdown
      Along_M   : Long_Float := 0.0;       --  first touchdown, past the threshold
      Cross_M   : Long_Float := 0.0;       --  and from the centre line
      Bounces   : Natural := 0;
      Left_Rwy  : Boolean := False;        --  ran off the side or the end
   end record;
   type Points is record
      Soft, Centre, Point, Roll, Total : Natural := 0;    --  of 40, 20, 25, 15
   end record;
   function Aim_Point (Length_M : Long_Float) return Long_Float;
   function Score (L : Landing; Length_M : Long_Float) return Points;

   procedure Set_Path (Path : String);    --  the best scores' file (tests)

private

   function T (S : String) return Text is (new String'(S));

   All_Challenges : constant Challenge_Array :=
     ((T ("ronne"), T ("Calm morning at Rønne"),
       T ("A light wind down the runway and a clear sky. About 65 kt over the threshold, then flare."),
       T ("EKRN"), T ("29"), T ("c172"), T ("EKRN 221150Z 28006KT CAVOK 12/05 Q1020"),
       600.0, 80.0, Level => 1, others => <>),
      (T ("visby"), T ("Night at Visby"),
       T ("A clear night: the PAPI and the runway lights show the way."),
       T ("ESSV"), T ("21"), T ("md82"), T ("ESSV 222250Z 20008KT CAVOK 05/01 Q1015"),
       1_400.0, 145.0, Night => True, Level => 1, others => <>),
      (T ("fog"), T ("Low cloud at Copenhagen"),
       T ("The runway comes out of the cloud at 300 ft: T tunes the ILS."),
       T ("EKCH"), T ("22L"), T ("b737"), T ("EKCH 221150Z 22008KT 1500 BR OVC003 07/06 Q1009"),
       1_500.0, 150.0, Level => 2, others => <>),
      (T ("city"), T ("Short runway at London City"),
       T ("1500 m: arm the spoilers (Del), set the autobrake (/), and be down early."),
       T ("EGLC"), T ("27"), T ("b737"), T ("EGLC 221150Z 27008KT 9999 SCT030 11/05 Q1016"),
       1_300.0, 140.0, Level => 2, others => <>),
      (T ("sogndal"), T ("Sogndal, on the mountain"),
       T ("960 m on a shelf above the fjord, with gusts."),
       T ("ENSG"), T ("24"), T ("c172"), T ("ENSG 221150Z 25010G18KT 9999 FEW040 04/M02 Q1011"),
       700.0, 80.0, Level => 2, others => <>),
      (T ("gripen"), T ("Fighter home to Ronneby"),
       T ("A delta lands nose high and fast; the wind is from the right."),
       T ("ESDF"), T ("19"), T ("gripen"), T ("ESDF 221150Z 26014G22KT 9999 BKN025 06/02 Q1006"),
       1_400.0, 155.0, Level => 2, others => <>),
      (T ("billund"), T ("Crosswind at Billund"),
       T ("25 gusting 35 kt from the right: crab in, straighten with the rudder in the flare."),
       T ("EKBI"), T ("27"), T ("b737"), T ("EKBI 221150Z 34025G35KT 9999 SCT020 BKN035 07/02 Q0998"),
       1_400.0, 155.0, Level => 3, others => <>),
      (T ("engine"), T ("One engine at Arlanda"),
       T ("The left engine is about to fail: rudder to the right, more so when you add power."),
       T ("ESSA"), T ("01L"), T ("b737"), T ("ESSA 221150Z 02010KT 9999 BKN030 01/M03 Q1019"),
       1_500.0, 155.0, Engine_Out => True, Level => 3, others => <>),
      (T ("jumbo"), T ("The jumbo in the rain"),
       T ("Night, rain, gusts and 300 tonnes: small inputs, and early."),
       T ("EKCH"), T ("22L"), T ("b747"), T ("EKCH 222250Z 19018G28KT 3000 RA BKN008 OVC015 06/05 Q0994"),
       1_500.0, 160.0, Night => True, Level => 3, others => <>),
      (T ("innsbruck"), T ("Foehn at Innsbruck"),
       T ("Down the Inn valley between the mountains, with a gusty wind from the south."),
       T ("LOWI"), T ("26"), T ("b737"), T ("LOWI 221150Z 20020G34KT 9999 FEW080 14/01 Q1002"),
       1_400.0, 150.0, Level => 3, others => <>));
end Landing_Challenge;
