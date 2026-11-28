-- ***************************************************************************
--                        Ada Flight Simulator - Geo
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

with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;

package body Geo is

   function To_ECEF (P : Geodetic) return Vec3 is
      Phi : constant Real := P.Lat * Deg;
      Lam : constant Real := P.Lon * Deg;
      N   : constant Real := A_WGS84 / Sqrt (1.0 - E2_WGS84 * Sin (Phi) ** 2);
   begin
      return ((N + P.Alt) * Cos (Phi) * Cos (Lam),
              (N + P.Alt) * Cos (Phi) * Sin (Lam),
              (N * (1.0 - E2_WGS84) + P.Alt) * Sin (Phi));
   end To_ECEF;

   function To_Geodetic (E : Vec3) return Geodetic is
      P   : constant Real := Sqrt (E.X * E.X + E.Y * E.Y);
      Lon : constant Real := Atan2 (E.Y, E.X);
      Phi : Real := Arctan (E.Z, P * (1.0 - E2_WGS84));
      N   : Real := A_WGS84;
      H   : Real := 0.0;
   begin
      for I in 1 .. 5 loop
         N := A_WGS84 / Sqrt (1.0 - E2_WGS84 * Sin (Phi) ** 2);
         H := P / Cos (Phi) - N;
         Phi := Arctan (E.Z, P * (1.0 - E2_WGS84 * N / (N + H)));
      end loop;
      return (Phi / Deg, Lon / Deg, H);
   end To_Geodetic;

   function ECEF_To_ENU (Lat, Lon : Real) return Mat3 is
      Sp : constant Real := Sin (Lat * Deg);
      Cp : constant Real := Cos (Lat * Deg);
      Sl : constant Real := Sin (Lon * Deg);
      Cl : constant Real := Cos (Lon * Deg);
   begin
      return ((-Sl, Cl, 0.0),
              (-Sp * Cl, -Sp * Sl, Cp),
              (Cp * Cl, Cp * Sl, Sp));
   end ECEF_To_ENU;

   procedure Radii (Lat : Real; R_M, R_N : out Real) is
      S2 : constant Real := Sin (Lat * Deg) ** 2;
      D  : constant Real := 1.0 - E2_WGS84 * S2;
   begin
      R_N := A_WGS84 / Sqrt (D);
      R_M := A_WGS84 * (1.0 - E2_WGS84) / (D * Sqrt (D));
   end Radii;

   function Distance (Lat1, Lon1, Lat2, Lon2 : Real) return Real is
      R    : constant Real := 6_371_000.0;
      Dlat : constant Real := (Lat2 - Lat1) * Deg;
      Dlon : constant Real := (Lon2 - Lon1) * Deg;
      A    : constant Real := Sin (Dlat / 2.0) ** 2
        + Cos (Lat1 * Deg) * Cos (Lat2 * Deg) * Sin (Dlon / 2.0) ** 2;
   begin
      return 2.0 * R * Arctan (Sqrt (A), Sqrt (Real'Max (0.0, 1.0 - A)));
   end Distance;

   function Bearing (Lat1, Lon1, Lat2, Lon2 : Real) return Real is
      Dlon : constant Real := (Lon2 - Lon1) * Deg;
      Y    : constant Real := Sin (Dlon) * Cos (Lat2 * Deg);
      X    : constant Real := Cos (Lat1 * Deg) * Sin (Lat2 * Deg)
        - Sin (Lat1 * Deg) * Cos (Lat2 * Deg) * Cos (Dlon);
      B    : Real := (if X = 0.0 and then Y = 0.0 then 0.0 else Arctan (Y, X) / Deg);
   begin
      if B < 0.0 then
         B := B + 360.0;
      end if;
      return B;
   end Bearing;

   procedure Offset (Lat, Lon : in out Real; East, North : Real) is
      R_M, R_N : Real;
   begin
      Radii (Lat, R_M, R_N);
      Lat := Lat + North / R_M / Deg;
      Lon := Lon + East / (R_N * Cos (Lat * Deg)) / Deg;
   end Offset;

   procedure Tile_Coords (Lat, Lon : Real; Z : Natural; TX, TY : out Real) is
      N   : constant Real := 2.0 ** Z;
      Phi : constant Real := Lat * Deg;
   begin
      TX := (Lon + 180.0) / 360.0 * N;
      TY := (1.0 - Log (Tan (Phi) + 1.0 / Cos (Phi)) / Pi) / 2.0 * N;
   end Tile_Coords;

   function Tile_Of (Lat, Lon : Real; Z : Natural) return Tile_Id is
      TX, TY : Real;
   begin
      Tile_Coords (Lat, Lon, Z, TX, TY);
      return (Z, Integer (Real'Floor (TX)), Integer (Real'Floor (TY)));
   end Tile_Of;

   procedure Tile_To_LatLon (TX, TY : Real; Z : Natural; Lat, Lon : out Real) is
      N : constant Real := 2.0 ** Z;
   begin
      Lon := TX / N * 360.0 - 180.0;
      Lat := Arctan (Sinh (Pi * (1.0 - 2.0 * TY / N))) / Deg;
   end Tile_To_LatLon;
end Geo;
