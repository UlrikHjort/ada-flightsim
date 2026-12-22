-- ***************************************************************************
--                     Ada Flight Simulator - Taxiway network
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


--  The taxiways of an airport as a network, from the OpenStreetMap vector
--  tiles (zoom 14, layer "aeroway"): junctions, names, runways and stands;
--  and routes through it: from a stand to a runway, from a runway to a stand.
--  A route has no turns that an aircraft cannot make, crosses as few runways
--  as possible and knows where to hold short of them.
--  Coordinates: metres east (X) and north (Y) of the airport's reference point.
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Math3D;                use Math3D;

package Taxiways is

   package Index_Vectors is new Ada.Containers.Vectors (Positive, Positive);

   type Node is record
      X, Y  : Real := 0.0;
      Apron : Boolean := False;
      Stand : Boolean := False;          --  a place to park
      Links : Index_Vectors.Vector;      --  the edges that meet here
   end record;
   package Node_Vectors is new Ada.Containers.Vectors (Positive, Node);

   type Edge is record
      A, B : Positive := 1;
      Len  : Real := 0.0;
      Name : Unbounded_String;           --  "K2", "" when the map has none
   end record;
   package Edge_Vectors is new Ada.Containers.Vectors (Positive, Edge);

   type Strip is record                  --  a runway
      X1, Y1, X2, Y2 : Real := 0.0;      --  its ends, "le" and "he"
      Len, Width     : Real := 0.0;
      Hold           : Real := 90.0;     --  hold short: this far from the centre line
      Le, He         : Unbounded_String;
   end record;
   package Strip_Vectors is new Ada.Containers.Vectors (Positive, Strip);

   type Network is record
      Airport    : Natural := 0;
      Lat0, Lon0 : Real := 0.0;
      Nodes      : Node_Vectors.Vector;
      Edges      : Edge_Vectors.Vector;
      Strips     : Strip_Vectors.Vector;
   end record;

   --  path of a vector tile on disk, "" if there is none
   type Tile_Source is access function (Z, X, Y : Natural) return String;

   --  reads the tiles around the airport's runways; no Nodes: no taxiways known
   procedure Load (Airport_Idx : Positive; Tile : Tile_Source; Net : out Network);

   procedure To_Local (Net : Network; Lat, Lon : Real; X, Y : out Real);
   procedure To_Geo (Net : Network; X, Y : Real; Lat, Lon : out Real);

   type Route_Point is record
      X, Y : Real := 0.0;
      D    : Real := 0.0;                --  metres from the start of the route
      Name : Unbounded_String;           --  of the taxiway that leads here
   end record;
   package Point_Vectors is new Ada.Containers.Vectors (Positive, Route_Point);

   --  a runway on the way: hold at D; past it again at Clear_D
   type Stop is record
      D, Clear_D : Real := 0.0;
      Runway     : Unbounded_String;     --  "12/30", or "22R" for the departure
      Departure  : Boolean := False;
   end record;
   package Stop_Vectors is new Ada.Containers.Vectors (Positive, Stop);

   type Route is record
      Points    : Point_Vectors.Vector;
      Stops     : Stop_Vectors.Vector;
      Backtrack : Boolean := False;      --  departure: along the runway to its beginning, and turn round
   end record;

   function Length (R : Route) return Real;

   --  from a stand (chosen by Seed) to runway Rwy, up to the line-up on its
   --  centre line; the heading (deg) to stand with.  No points: no way
   procedure To_Runway (Net : Network; Rwy : String; Seed : Natural; R : out Route; Heading : out Real);
   --  the same from where the aircraft is
   procedure To_Runway_From (Net : Network; Rwy : String; X, Y, Heading : Real; R : out Route);
   --  from where the aircraft is (on a runway: by an exit ahead if possible) to a stand
   procedure To_Stand (Net : Network; X, Y, Heading : Real; R : out Route);

   --  the names along the route from D on, in order: "K,M,B2"
   function Via (R : Route; From_D : Real := 0.0) return String;

   --  point and direction (deg) at D metres along the route
   procedure Along (R : Route; D : Real; X, Y, Dir : out Real);
   --  nearest place of the route between D_From and D_To: where, and how far off
   procedure Project (R : Route; X, Y, D_From, D_To : Real; D, Off : out Real);

   --  the strip this point is on (within its width), 0 none
   function On_Strip (Net : Network; X, Y : Real) return Natural;
   --  distance to a strip's centre line
   function Strip_Distance (S : Strip; X, Y : Real) return Real;
end Taxiways;
