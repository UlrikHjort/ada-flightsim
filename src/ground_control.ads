-- ***************************************************************************
--                     Ada Flight Simulator - Ground control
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


--  Taxiing: the airport's taxiway network (loaded in the background), the
--  route the ground controller has given, how far along it the aircraft is,
--  the runways to hold short of, and what goes wrong on the way: a missed
--  turn, too much speed, a runway entered without a clearance.
--  Atc_Flight does the talking; the HUD and Taxi_Lights show the route.
with Aircraft;
with Taxiways;

package Ground_Control is

   type Network_Access is access constant Taxiways.Network;

   --  where the tiles come from (the tests may use another source)
   Source : Taxiways.Tile_Source;         --  null: Vector_Tiles.Cached_Tile

   --  read the taxiways of an airport in the background; cheap to call again
   procedure Request (Airport_Idx : Positive);
   type Load_State is (Unknown, Waiting, Ready, Nothing);      --  Nothing: no taxiways on the map
   function State (Airport_Idx : Positive) return Load_State;

   type Mode is (Off, Outbound, Inbound);
   function Active return Mode;

   --  Outbound: a stand and a route to the runway; False: there is none.
   --  Lat, Lon, Heading: where the aircraft is to stand
   function Start_Out (Airport_Idx : Positive; Rwy : String; Seed : Natural;
                       Lat, Lon, Heading : out Long_Float) return Boolean;
   --  Inbound: from where the aircraft has landed to a stand
   function Start_In (Airport_Idx : Positive; P : Aircraft.State) return Boolean;
   --  a new route from here to the same end; False: none
   function New_Route (P : Aircraft.State) return Boolean;
   procedure Stop;

   type Event is
     (None,
      Near_Crossing,        --  coming up to a runway to cross: clear it with Clear_Next
      Near_Hold,            --  coming up to the departure runway: the same
      Incursion,            --  on to a runway without a clearance
      Off_Route,            --  away from the route: New_Route
      Too_Fast,
      Lined_Up,             --  on the departure runway, along it
      Parked);
   --  each frame; the events come out one by one
   procedure Update (Dt : Long_Float; P : Aircraft.State);
   function Take_Event return Event;

   Shown : Boolean := False;                     --  the route is given: show it, light it

   procedure Clear_Next;                         --  past the next runway
   function Next_Runway return String;           --  "12/30", "22R", "" none left
   function Incursions return Natural;

   --  the names of the taxiways still to come: "K, M, B" and "kilo, mike, bravo"; "" none
   function Via_Shown return String;
   function Via_Said return String;
   --  "Left on K in 120 m", "Hold short of runway 22R, 80 m"
   function Guidance return String;

   --  for drawing: the network and route, how far along, and how far it is cleared
   function Net return Network_Access;           --  null when Off
   function Current_Route return access constant Taxiways.Route;
   function Progress return Long_Float;
   function Cleared_To return Long_Float;
end Ground_Control;
