-- ***************************************************************************
--                     Ada Flight Simulator - Helicopter missions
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


--  Missions for the helicopter: an air ambulance, a rescue at sea with the
--  winch, a flight to an offshore platform and a forest fire.  Each is a list
--  of steps (land somewhere, hover over somebody, fill the water bucket, drop
--  the water), scored out of 100.  Best scores: ~/.config/ada-flightsim/heli.cfg.
with Aircraft;

package Heli_Missions is

   type Text is access constant String;

   type Step_Kind is
     (Land,        --  on the ground or a deck, collective down, for Hold seconds
      Winch,       --  hover over the place at Low .. High m, Hold seconds for each of Count people
      Dip,         --  hover low over water while the bucket fills
      Drop);       --  Enter drops the water; back to the Dip before it until the fire is out

   type Step is record
      Kind      : Step_Kind := Land;
      Name      : Text;                     --  short, for the map
      What      : Text;                     --  what to do
      Lat, Lon  : Long_Float := 0.0;
      Radius    : Long_Float := 15.0;       --  m
      Low, High : Long_Float := 0.0;        --  m above the surface
      Hold      : Long_Float := 10.0;       --  s
      Count     : Positive := 1;
      Deck      : Long_Float := 0.0;        --  > 0: a landing deck this high above the ground or sea
   end record;
   type Step_Array is array (Positive range <>) of Step;
   type Steps_Access is access constant Step_Array;

   type Mission is record
      Id, Title, Hint, Airport, Metar : Text;
      Level : Positive := 1;                --  1 easy, 2 medium, 3 hard
      Steps : Steps_Access;
   end record;
   type Mission_Array is array (Positive range <>) of Mission;
   All_Missions : constant Mission_Array;

   --  the helicopter stands at Lat, Lon; Keep: save a new best score
   procedure Start (K : Positive; Lat, Lon : Long_Float; Keep : Boolean := True);
   procedure Stop;
   function Active return Boolean;
   function Current return Natural;                    --  0: none

   procedure Update (Dt : Long_Float; P : Aircraft.State; Collective : Long_Float);
   procedure Act (P : Aircraft.State);                 --  Enter: drop the water

   function Status (Line : Positive) return String;    --  for the HUD box, "" past the last line
   function Good return Boolean;                       --  everything right for the step now
   function Take_Message return String;
   function Final_Score return Integer;                --  -1 until it is over
   function Best (K : Positive) return Integer;        --  -1: not flown
   procedure Set_Path (Path : String);                 --  the best scores' file (tests)

   --  the step now, 0 when over; its progress 0 .. 1 (for Winch: of this person)
   function Step_Now return Natural;
   function Progress return Long_Float;
   function People_Up return Natural;                  --  winched up in this step
   --  the target seen from the helicopter: metres ahead and to the right, distance
   procedure Target_Offset (Ahead, Right, Dist : out Long_Float);
   --  where water dropped now would land, seen the same way
   procedure Water_Offset (P : Aircraft.State; Ahead, Right : out Long_Float);
   --  the fire 0 .. 1, and the last drop: seconds since (large: none), and where
   function Fire return Long_Float;
   procedure Last_Drop (Age, Lat, Lon : out Long_Float);
   function Carrying return Boolean;                   --  a full bucket

   --  for the map, as in Atc_Flight
   function Map_Points return Natural;
   procedure Map_Pos (K : Positive; Lat, Lon : out Long_Float);
   function Map_Ident (K : Positive) return String;
   function Map_Target return Natural;

private

   function T (S : String) return Text is (new String'(S));

   All_Missions : constant Mission_Array :=
     ((T ("ambulance"), T ("Air ambulance to Rigshospitalet"),
       T ("A road accident at Taastrup: land in the field, then fly the patient to the pad on the hospital roof."),
       T ("EKRK"), T ("EKRK 221150Z 23008KT 9999 SCT035 08/03 Q1014"), 1,
       new Step_Array'
         ((Land, T ("ACCIDENT"), T ("Land in the field by the ambulance"), 55.6460, 12.2400, 35.0, 0.0, 0.0, 15.0, 1, 0.0),
          (Land, T ("RIGSHOSP"), T ("Land on the hospital roof"), 55.696662, 12.566769, 11.0, 0.0, 0.0, 8.0, 1, 72.5))),
      (T ("rescue"), T ("Rescue in the Baltic"),
       T ("Three people in a life raft south of Bornholm: hover over them, winch them up, then to the hospital."),
       T ("EKRN"), T ("EKRN 221150Z 24012KT 9999 BKN030 06/03 Q1008"), 2,
       new Step_Array'
         ((Winch, T ("RAFT"), T ("Hover over the raft and winch the people up"), 54.990, 14.580, 12.0, 8.0, 28.0, 15.0,
           3, 0.0),
          (Land, T ("HOSPITAL"), T ("Land at Bornholm Hospital"), 55.090753, 14.70809, 14.0, 0.0, 0.0, 8.0, 1, 0.0))),
      (T ("fire"), T ("Forest fire at Ronneby"),
       T ("Fill the bucket in the lake, drop the water on the fire (Enter), and again until it is out."),
       T ("ESDF"), T ("ESDF 221150Z 25009KT CAVOK 14/02 Q1018"), 2,
       new Step_Array'
         ((Dip, T ("LAKE"), T ("Hover low over the lake to fill the bucket"), 56.3265, 15.1852, 70.0, 2.0, 9.0, 8.0, 1,
           0.0),
          (Drop, T ("FIRE"), T ("Fly over the fire and drop the water: Enter"), 56.3345, 15.1950, 50.0, 10.0, 70.0, 0.0,
           1, 0.0))),
      (T ("platform"), T ("Spare parts to Horns Rev"),
       T ("The transformer platform of the wind farm: a small deck 30 m above the North Sea, in a gale."),
       T ("EKEB"), T ("EKEB 221150Z 27022G32KT 9999 BKN025 07/03 Q0996"), 3,
       new Step_Array'
         (1 => (Land, T ("PLATFORM"), T ("Land on the platform's deck"), 55.508949, 7.874917, 10.0, 0.0, 0.0, 12.0, 1,
                30.0))));
end Heli_Missions;
