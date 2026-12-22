-- ***************************************************************************
--                     Ada Flight Simulator - Formation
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

--  "Julgransflygning": a formation of delta-canard fighters (Gripen class) in the
--  shape of a Christmas tree, all lights on, flying this year's round from Ronneby
--  over Bornholm, southern Skåne, Copenhagen, the Øresund coast and Malmö and back.
--
--  Flying, the player is the lead (the star at the front of the tree): ten
--  wingmen line up behind on the runway at Ronneby, join the tree after take-off
--  and follow the player; markers in the sky show the way.  Watching, the
--  computer flies the lead too, past the beach at Scaniabadet in Malmö.
with Aircraft;
with Math3D;

package Formation is

   Active   : Boolean := False;
   Watching : Boolean := False;       --  spectator: the computer flies the lead as well

   Slots : constant := 11;            --  1 the star (lead), rows of 2, 3 and 4, then the trunk
   subtype Slot_Id is Positive range 1 .. Slots;

   Speed_MS : constant := 154.0;      --  300 kt
   Alt_Ft   : constant := 1500.0;

   procedure Start (Watch : Boolean);
   procedure Stop;

   --  the time of day (seconds UTC) the timetable gives for the start
   function Start_Clock_UTC return Long_Float;

   --  where the lead is now (watching: for facing it)
   procedure Lead_Pose (Lat, Lon, Alt, Hdg : out Long_Float);

   --  the middle of the formation (ECEF) and its heading, for the formation view
   function Centre return Math3D.Vec3;
   function Heading return Long_Float;

   --  each frame while Active.  Player_Flying: the player's aircraft is in play
   --  (not crashed, not walking).  UTC_S: time of day, seconds UTC.
   procedure Update (Dt : Long_Float; Player : Aircraft.State; Player_Flying : Boolean; UTC_S : Long_Float);

   procedure Draw;            --  in each depth pass, with the other aircraft
   procedure Draw_Lights;     --  aircraft lights and the route markers

   --  for the HUD: a few lines of status
   function Status (Line : Positive) return String;     --  "" past the last line
   function Good return Boolean;                        --  on course, height and speed

   --  flying: the heading to steer along the route (leg course, corrected for
   --  drift off the line), and whether there is route left for the autopilot to
   --  follow (until 15 km from Ronneby at the end)
   function Steer_Heading return Long_Float;
   function Route_Active return Boolean;

   --  messages for the screen, "" if none; cleared when read
   --  the route, for the moving map: the points in order, and the next one
   --  (0: no route)
   function Map_Points return Natural;
   procedure Map_Pos (K : Positive; Lat, Lon : out Long_Float);
   function Map_Ident (K : Positive) return String;
   function Map_Target return Natural;

   function Take_Message return String;
end Formation;
