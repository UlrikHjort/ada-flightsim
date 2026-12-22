-- ***************************************************************************
--                     Ada Flight Simulator - Taxi lights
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
with Geo;
with GL;
with Ground_Control;
with Math3D;   use Math3D;
with Meshes;   use Meshes;
with Render_Ctx;
with Scenery;
with Taxiways;
with Terrain;

package body Taxi_Lights is

   Green, Red : Mesh;

   procedure Init_GL is
      B : Builder;
   begin
      Vertex (B, Zero3, (0.35, 2.0, 0.0), (0.05, 1.0, 0.25));       --  kind 2: seen by day as well
      Upload (B, Green);
      Clear (B);
      Vertex (B, Zero3, (0.35, 2.0, 0.0), (1.0, 0.05, 0.03));
      Upload (B, Red);
   end Init_GL;

   procedure Draw is
      use type Ground_Control.Network_Access;
      Net : constant Ground_Control.Network_Access := Ground_Control.Net;

      procedure Put (X, Y : Real; M : Mesh) is
         Lat, Lon, H : Real;
         Known : Boolean;
      begin
         Taxiways.To_Geo (Net.all, X, Y, Lat, Lon);
         Terrain.Height_At (Lat, Lon, H, Known);
         if Known then
            Scenery.Set_Light_Model (Render_Ctx.Model (Geo.To_ECEF ((Lat, Lon, H + 0.25))), 0.0);
            Draw (M, GL.GL_POINTS);
         end if;
      end Put;

      Pace  : constant := 15.0;
      Reach : constant := 700.0;
      D, X, Y, Dir : Real;
   begin
      if Net = null or else not Ground_Control.Shown then
         return;
      end if;
      Scenery.Begin_Lights (Render_Ctx.Model (Render_Ctx.Frame.Cam_ECEF));
      declare
         R     : Taxiways.Route renames Ground_Control.Current_Route.all;
         Limit : constant Real := Ground_Control.Cleared_To;
      begin
         --  at fixed places along the route: they do not creep along with the aircraft
         D := Pace * (Real'Floor (Ground_Control.Progress / Pace) + 1.0);
         while D < Real'Min (Limit, Ground_Control.Progress + Reach) loop
            Taxiways.Along (R, D, X, Y, Dir);
            Put (X, Y, Green);
            D := D + Pace;
         end loop;
         if Limit < Taxiways.Length (R) - 1.0 and then Limit < Ground_Control.Progress + 2.0 * Reach then
            Taxiways.Along (R, Limit, X, Y, Dir);
            for K in -4 .. 4 loop
               Put (X + Real (K) * 3.0 * Cos (Dir * Deg), Y - Real (K) * 3.0 * Sin (Dir * Deg), Red);
            end loop;
         end if;
      end;
      Scenery.End_Lights;
   end Draw;
end Taxi_Lights;
