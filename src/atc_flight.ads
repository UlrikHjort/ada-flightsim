-- ***************************************************************************
--                     Ada Flight Simulator - Flights with ATC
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

--  Flights with ATC: from one airport to another under the instructions of a
--  (listen-only) air traffic controller.  The route goes over VORs near the
--  great circle; the controller gives the clearance, the take-off clearance,
--  climb and hand-offs, the descent, radar vectors to a 30 degree intercept
--  of the ILS and the landing clearance, corrects heading, altitude and the
--  250 kt limit below FL100, and scores the landing.  The autopilot in route
--  mode (D) follows the route, the altitudes and the speeds.
with Aircraft;
with Ada.Strings.Unbounded;

package Atc_Flight is

   Active : Boolean := False;

   --  the weather of a flight: the live reports, or a made-up METAR -
   --  everywhere (gusty crosswind at the destination's runway, low cloud and
   --  rain), or only at the destination (fog, below minimums: divert)
   type Wx_Scenario is (Live, Gusty_Crosswind, Low_Cloud, Fog_At_Destination);
   function Scenario_Metar (Kind : Wx_Scenario; Airport_Idx : Positive) return String;

   --  fog at the destination: where, and its METAR (for the sim to show it close by)
   function Fog_Field (Lat, Lon : out Long_Float; Raw : out Ada.Strings.Unbounded.Unbounded_String) return Boolean;

   --  a new flight: the aircraft stands on runway Rwy_Ident of the departure
   --  airport (threshold Lat/Lon, runway heading Hdg); Aircraft_Id "b737" ...
   --  Taxi: it stands on the apron instead, where Ground_Control.Start_Out
   --  has put it, and the ground controller brings it to the runway
   procedure Start (Dep_Idx, Dest_Idx : Positive; Rwy_Ident : String;
                    Lat, Lon, Hdg : Long_Float; Aircraft_Id : String; Wx : Wx_Scenario := Live;
                    Taxi : Boolean := False);
   procedure Stop;

   --  each frame while Active
   procedure Update (Dt : Long_Float; P : Aircraft.State);

   --  for the HUD: a few lines of status ("" past the last line)
   function Status (Line : Positive) return String;
   function Good return Boolean;               --  on course, height and speed

   --  the heading to steer along the route, and whether there is route left
   --  for the autopilot to follow (until the final approach fix)
   function Steer_Heading return Long_Float;
   function Route_Active return Boolean;

   --  the altitude (ft) ATC has cleared, and the speed (kt IAS) to fly now
   function Assigned_Ft return Long_Float;
   function Target_Kt (P : Aircraft.State) return Long_Float;

   --  talking back.  Enter: read back the clearance the controller waits
   --  for, or else send the request chosen with Tab (descent, direct to the
   --  point after the next, a higher or lower level, another runway; below
   --  minimums at the destination: divert to the alternate or approach anyway)
   procedure Talk;
   procedure Next_Request;

   --  for the other aircraft on the frequency (Atc_Traffic): the radio is
   --  free for a while, the controller you are talking to, your callsign
   --  (spoken), and a traffic advisory to you that wants an answer
   function Radio_Free return Boolean;
   function Facility_Name return String;
   function Own_Callsign return String;
   procedure Advise (Display, Spoken, Readback : String);

   --  true from the start on the apron until lined up on the runway
   function Taxiing_Out return Boolean;

   --  radio words: "flight level two five zero" / "three thousand feet",
   --  "FL250" / "3000 ft", and digits one by one ("22R" -> "two two right")
   function Say_Altitude (Ft : Long_Float) return String;
   function Show_Altitude (Ft : Long_Float) return String;
   function Say_Digits (S : String) return String;

   --  messages for the screen, "" if none; cleared when read
   --  for the logbook: "EKCH-ESDF" ("" when no flight), the score once landed (-1 before)
   function Route_Name return String;
   function Final_Score return Integer;

   --  the route, for the moving map: the points in order, and the next one
   --  (0: no route)
   function Map_Points return Natural;
   procedure Map_Pos (K : Positive; Lat, Lon : out Long_Float);
   function Map_Ident (K : Positive) return String;
   function Map_Target return Natural;

   function Take_Message return String;

   --  ready-made flights for the Missions menu
   type Text is access constant String;
   type Preset is record
      From, To    : String (1 .. 4);
      Aircraft_Id : Text;
      Title       : Text;
   end record;
   Presets : constant array (Positive range <>) of Preset :=
     (("EKCH", "ESDF", new String'("b737"), new String'("Copenhagen - Ronneby, twin-jet airliner")),
      ("ESGG", "EKCH", new String'("b737"), new String'("Göteborg - Copenhagen, twin-jet airliner")),
      ("ESMS", "ESSV", new String'("md82"), new String'("Malmö - Visby, rear-engine airliner")),
      ("EKBI", "ESMS", new String'("md82"), new String'("Billund - Malmö, rear-engine airliner")),
      ("ESSA", "EKCH", new String'("b747"), new String'("Stockholm Arlanda - Copenhagen, jumbo")),
      ("ESDF", "EKRN", new String'("gripen"), new String'("Ronneby - Bornholm, delta-canard fighter")),
      ("EKRK", "ESTA", new String'("c172"), new String'("Roskilde - Ängelholm, Cessna 172")));
end Atc_Flight;
