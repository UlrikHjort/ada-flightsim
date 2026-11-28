--  World airport and runway database from OurAirports (public domain),
--  https://ourairports.com/data/ - downloaded once into the cache.
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Math3D; use Math3D;

package Airports is

   type Runway_End is record
      Ident     : Unbounded_String;     --  e.g. "04L"
      Lat, Lon  : Real := 0.0;
      Elev_M    : Real := 0.0;
      Heading   : Real := 0.0;          --  true heading, deg
      Displaced : Real := 0.0;          --  displaced threshold, m
   end record;

   type Runway is record
      Airport   : Unbounded_String;
      Length_M, Width_M : Real := 0.0;
      Surface   : Unbounded_String;
      Lighted   : Boolean := False;
      Paved     : Boolean := True;
      Le, He    : Runway_End;
   end record;
   package Runway_Vectors is new Ada.Containers.Vectors (Positive, Runway);

   type Airport is record
      Ident, Name, Kind, City, Country : Unbounded_String;
      Lat, Lon, Elev_M : Real := 0.0;
      First_Rwy, Last_Rwy : Natural := 0;   --  index range into All_Runways
   end record;
   package Airport_Vectors is new Ada.Containers.Vectors (Positive, Airport);

   type Navaid_Kind is (VOR, NDB, DME_Only);
   type Navaid is record
      Ident, Name : Unbounded_String;
      Kind      : Navaid_Kind := VOR;
      Has_DME   : Boolean := False;
      Freq      : Real := 0.0;            --  MHz for VOR, kHz for NDB
      Lat, Lon, Elev_M : Real := 0.0;
      Mag_Var   : Real := 0.0;            --  deg, east positive
   end record;
   package Navaid_Vectors is new Ada.Containers.Vectors (Positive, Navaid);
   All_Navaids : Navaid_Vectors.Vector;

   All_Airports : Airport_Vectors.Vector;
   All_Runways  : Runway_Vectors.Vector;    --  grouped by airport

   --  Load (downloading if needed) the CSV files
   procedure Load (Cache_Dir : String);

   --  0 if not found
   function Find (Ident : String) return Natural;

   --  Start position at a runway threshold.  If Rwy_Ident = "" choose the
   --  runway end most into the wind (Wind_From deg true).
   procedure Runway_Start (Airport_Idx : Positive; Rwy_Ident : String; Wind_From : Real;
                           Lat, Lon, Elev, Heading : out Real; Chosen : out Unbounded_String);

   --  Register airport flattening zones with the terrain
   procedure Register_Flat_Zones;
end Airports;
