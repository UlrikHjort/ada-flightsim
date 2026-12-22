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


with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Airports;
with Geo;
with Image_IO;  use Image_IO;
with MVT;
with Triangulate;

package body Taxiways is

   procedure Free_Data is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   Snap : constant := 1.5;               --  m: closer points are the same junction

   function Wrap180 (A : Real) return Real is (A - 360.0 * Real'Floor ((A + 180.0) / 360.0));

   function Direction (X1, Y1, X2, Y2 : Real) return Real is
     (if X1 = X2 and then Y1 = Y2 then 0.0 else Arctan (X2 - X1, Y2 - Y1) / Deg);

   function Hyp (X, Y : Real) return Real is (Sqrt (X * X + Y * Y));

   procedure To_Local (Net : Network; Lat, Lon : Real; X, Y : out Real) is
      Rm, Rn : Real;
   begin
      Geo.Radii (Net.Lat0, Rm, Rn);
      X := (Lon - Net.Lon0) * Deg * Rn * Cos (Net.Lat0 * Deg);
      Y := (Lat - Net.Lat0) * Deg * Rm;
   end To_Local;

   procedure To_Geo (Net : Network; X, Y : Real; Lat, Lon : out Real) is
      Rm, Rn : Real;
   begin
      Geo.Radii (Net.Lat0, Rm, Rn);
      Lat := Net.Lat0 + Y / Rm / Deg;
      Lon := Net.Lon0 + X / (Rn * Cos (Net.Lat0 * Deg)) / Deg;
   end To_Geo;

   --  nearest point of a segment: its parameter 0 .. 1, and the distance
   procedure Nearest (X1, Y1, X2, Y2, X, Y : Real; T, Dist : out Real) is
      Dx : constant Real := X2 - X1;
      Dy : constant Real := Y2 - Y1;
      L2 : constant Real := Dx * Dx + Dy * Dy;
   begin
      T := (if L2 < 1.0E-9 then 0.0 else Clamp (((X - X1) * Dx + (Y - Y1) * Dy) / L2, 0.0, 1.0));
      Dist := Hyp (X - X1 - T * Dx, Y - Y1 - T * Dy);
   end Nearest;

   function Strip_Distance (S : Strip; X, Y : Real) return Real is
      T, D : Real;
   begin
      Nearest (S.X1, S.Y1, S.X2, S.Y2, X, Y, T, D);
      return D;
   end Strip_Distance;

   function Runway_Distance (Net : Network; X, Y : Real) return Real is
      Best : Real := 1.0E9;
   begin
      for S of Net.Strips loop
         Best := Real'Min (Best, Strip_Distance (S, X, Y));
      end loop;
      return Best;
   end Runway_Distance;

   function On_Strip (Net : Network; X, Y : Real) return Natural is
   begin
      for K in 1 .. Net.Strips.Last_Index loop
         if Strip_Distance (Net.Strips (K), X, Y) < Real'Max (15.0, 0.5 * Net.Strips (K).Width) then
            return K;
         end if;
      end loop;
      return 0;
   end On_Strip;

   function Length (R : Route) return Real is
     (if R.Points.Is_Empty then 0.0 else R.Points.Last_Element.D);

   ------------------------------------------------------------------
   --  Building the network
   ------------------------------------------------------------------
   type Segment is record
      X1, Y1, X2, Y2 : Real;
      Name : Unbounded_String;
   end record;
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, Segment);
   package Real_Sets is new Ada.Containers.Ordered_Sets (Real);
   package Cell_Maps is new Ada.Containers.Ordered_Maps (Long_Long_Integer, Positive);

   package Ring_Vectors renames Triangulate.Ring_Vectors;

   function Inside (Ring : Triangulate.Point_Vectors.Vector; X, Y : Real) return Boolean is
      Odd  : Boolean := False;
      J    : Natural := Ring.Last_Index;
   begin
      for I in 1 .. Ring.Last_Index loop
         if (Ring (I).Y > Y) /= (Ring (J).Y > Y)
           and then X < (Ring (J).X - Ring (I).X) * (Y - Ring (I).Y) / (Ring (J).Y - Ring (I).Y) + Ring (I).X
         then
            Odd := not Odd;
         end if;
         J := I;
      end loop;
      return Odd;
   end Inside;

   procedure Add_Strips (Net : in out Network; A : Airports.Airport) is
   begin
      for K in A.First_Rwy .. A.Last_Rwy loop
         declare
            Rw : Airports.Runway renames Airports.All_Runways (K);
            S  : Strip;
         begin
            To_Local (Net, Rw.Le.Lat, Rw.Le.Lon, S.X1, S.Y1);
            To_Local (Net, Rw.He.Lat, Rw.He.Lon, S.X2, S.Y2);
            S.Len := Hyp (S.X2 - S.X1, S.Y2 - S.Y1);
            S.Width := Rw.Width_M;
            S.Hold := (if S.Len > 1_800.0 then 90.0 elsif S.Len > 1_100.0 then 70.0 else 40.0);
            S.Le := Rw.Le.Ident;
            S.He := Rw.He.Ident;
            if S.Len > 100.0 then
               Net.Strips.Append (S);
            end if;
         end;
      end loop;
   end Add_Strips;

   --  cut the lines where they meet, and join them into nodes and edges
   procedure Connect (Net : in out Network; Segs : Segment_Vectors.Vector) is
      Cell  : constant := 1.0;
      Cells : Cell_Maps.Map;

      function Key (Cx, Cy : Long_Long_Integer) return Long_Long_Integer is (Cx * 10_000_000 + Cy);

      function Node_At (X, Y : Real) return Positive is
         Cx : constant Long_Long_Integer := Long_Long_Integer (Real'Floor (X / Cell));
         Cy : constant Long_Long_Integer := Long_Long_Integer (Real'Floor (Y / Cell));
         C  : Cell_Maps.Cursor;
      begin
         for Dx in Long_Long_Integer range -2 .. 2 loop
            for Dy in Long_Long_Integer range -2 .. 2 loop
               C := Cells.Find (Key (Cx + Dx, Cy + Dy));
               if Cell_Maps.Has_Element (C) then
                  declare
                     N : Node renames Net.Nodes (Cell_Maps.Element (C));
                  begin
                     if Hyp (N.X - X, N.Y - Y) < Snap then
                        return Cell_Maps.Element (C);
                     end if;
                  end;
               end if;
            end loop;
         end loop;
         Net.Nodes.Append (Node'(X => X, Y => Y, others => <>));
         Cells.Include (Key (Cx, Cy), Net.Nodes.Last_Index);
         return Net.Nodes.Last_Index;
      end Node_At;

      procedure Join (A, B : Positive; Name : Unbounded_String) is
      begin
         if A = B then
            return;
         end if;
         for E of Net.Nodes (A).Links loop
            if Net.Edges (E).A = B or else Net.Edges (E).B = B then
               if Net.Edges (E).Name = Null_Unbounded_String then
                  Net.Edges (E).Name := Name;
               end if;
               return;                      --  twice: tiles overlap a little at their borders
            end if;
         end loop;
         Net.Edges.Append (Edge'(A, B, Hyp (Net.Nodes (A).X - Net.Nodes (B).X, Net.Nodes (A).Y - Net.Nodes (B).Y),
                                 Name));
         Net.Nodes (A).Links.Append (Net.Edges.Last_Index);
         Net.Nodes (B).Links.Append (Net.Edges.Last_Index);
      end Join;
   begin
      for I in 1 .. Segs.Last_Index loop
         declare
            S  : constant Segment := Segs (I);
            Dx : constant Real := S.X2 - S.X1;
            Dy : constant Real := S.Y2 - S.Y1;
            Lx : constant Real := Real'Min (S.X1, S.X2) - Snap;
            Hx : constant Real := Real'Max (S.X1, S.X2) + Snap;
            Ly : constant Real := Real'Min (S.Y1, S.Y2) - Snap;
            Hy : constant Real := Real'Max (S.Y1, S.Y2) + Snap;
            Cuts : Real_Sets.Set;
            Prev : Positive;
            T, D : Real;
         begin
            Cuts.Include (0.0);
            Cuts.Include (1.0);
            for J in 1 .. Segs.Last_Index loop
               declare
                  O : Segment renames Segs (J);
               begin
                  if J /= I and then Real'Max (O.X1, O.X2) >= Lx and then Real'Min (O.X1, O.X2) <= Hx
                    and then Real'Max (O.Y1, O.Y2) >= Ly and then Real'Min (O.Y1, O.Y2) <= Hy
                  then
                     Nearest (S.X1, S.Y1, S.X2, S.Y2, O.X1, O.Y1, T, D);
                     if D < Snap then
                        Cuts.Include (T);
                     end if;
                     Nearest (S.X1, S.Y1, S.X2, S.Y2, O.X2, O.Y2, T, D);
                     if D < Snap then
                        Cuts.Include (T);
                     end if;
                     declare
                        Ox  : constant Real := O.X2 - O.X1;
                        Oy  : constant Real := O.Y2 - O.Y1;
                        Den : constant Real := Dx * Oy - Dy * Ox;
                        U   : Real;
                     begin
                        if abs Den > 1.0E-3 * Hyp (Dx, Dy) * Hyp (Ox, Oy) then
                           T := ((O.X1 - S.X1) * Oy - (O.Y1 - S.Y1) * Ox) / Den;
                           U := ((O.X1 - S.X1) * Dy - (O.Y1 - S.Y1) * Dx) / Den;
                           if T > 0.0 and then T < 1.0 and then U >= 0.0 and then U <= 1.0 then
                              Cuts.Include (T);
                           end if;
                        end if;
                     end;
                  end if;
               end;
            end loop;
            Prev := Node_At (S.X1, S.Y1);
            for C of Cuts loop
               declare
                  N : constant Positive := Node_At (S.X1 + C * Dx, S.Y1 + C * Dy);
               begin
                  Join (Prev, N, S.Name);
                  Prev := N;
               end;
            end loop;
         end;
      end loop;
   end Connect;

   --  Places to park: on the main apron, where there is most paving around;
   --  dead ends if there are some, else junctions of taxilanes.  Airports
   --  without aprons on the map: dead ends anywhere
   procedure Find_Stands (Net : in out Network; Aprons : Ring_Vectors.Vector) is
      Near  : constant := 500.0;
      type Paved is record
         X, Y, Area : Real := 0.0;
      end record;
      Pieces : array (1 .. Integer'Max (1, Aprons.Last_Index)) of Paved;
      Around : array (1 .. Integer'Max (1, Net.Nodes.Last_Index)) of Real := (others => 0.0);
      Most   : Real := 0.0;
      Ends   : Natural := 0;

      function Candidate (N : Node) return Boolean is
        (Runway_Distance (Net, N.X, N.Y) > 110.0
         and then (if Aprons.Is_Empty then Natural (N.Links.Length) = 1 else N.Apron));
   begin
      for K in 1 .. Aprons.Last_Index loop
         declare
            Ring : Triangulate.Point_Vectors.Vector renames Aprons (K);
            P    : Triangulate.Point2 := Ring.Last_Element;
            Sum  : Real := 0.0;
         begin
            for V of Ring loop
               Sum := Sum + 0.5 * (P.X * V.Y - V.X * P.Y);
               Pieces (K).X := Pieces (K).X + V.X / Real (Ring.Length);
               Pieces (K).Y := Pieces (K).Y + V.Y / Real (Ring.Length);
               P := V;
            end loop;
            Pieces (K).Area := abs Sum;
         end;
      end loop;
      for K in 1 .. Net.Nodes.Last_Index loop
         if Candidate (Net.Nodes (K)) then
            Around (K) := 1.0;
            for P of Pieces loop
               if Hyp (P.X - Net.Nodes (K).X, P.Y - Net.Nodes (K).Y) < Near then
                  Around (K) := Around (K) + P.Area;
               end if;
            end loop;
            Most := Real'Max (Most, Around (K));
         end if;
      end loop;
      for K in 1 .. Net.Nodes.Last_Index loop
         if Around (K) > 0.6 * Most and then Natural (Net.Nodes (K).Links.Length) = 1 then
            Ends := Ends + 1;
         end if;
      end loop;
      for K in 1 .. Net.Nodes.Last_Index loop
         Net.Nodes (K).Stand := Around (K) > 0.6 * Most and then Around (K) > 0.0
           and then (Ends < 3 or else Natural (Net.Nodes (K).Links.Length) = 1);
      end loop;
   end Find_Stands;

   procedure Load (Airport_Idx : Positive; Tile : Tile_Source; Net : out Network) is
      A      : constant Airports.Airport := Airports.All_Airports (Airport_Idx);
      Margin : constant := 1_200.0;
      Zoom   : constant := 14;
      Segs   : Segment_Vectors.Vector;
      Aprons : Ring_Vectors.Vector;
      Lx, Ly : Real := 1.0E9;
      Hx, Hy : Real := -1.0E9;
      Tx, Ty : Natural := 0;             --  the tile being read

      procedure Convert (F : MVT.Feature; P : Triangulate.Point2; X, Y : out Real) is
         Lat, Lon : Real;
      begin
         Geo.Tile_To_LatLon (Real (Tx) + P.X / F.Extent, Real (Ty) + P.Y / F.Extent, Zoom, Lat, Lon);
         To_Local (Net, Lat, Lon, X, Y);
      end Convert;

      procedure Handle (Layer : String; F : MVT.Feature) is
         pragma Unreferenced (Layer);
         use type MVT.Geom_Kind;
         Class : constant String := MVT.Get (F, "class");
         X, Y, X0, Y0 : Real := 0.0;
      begin
         if Class = "taxiway" and then F.Kind = MVT.Line then
            for L of F.Lines loop
               for I in 1 .. L.Last_Index loop
                  Convert (F, L (I), X, Y);
                  if I > 1 and then Hyp (X - X0, Y - Y0) > 0.01
                    and then X > Lx and then X < Hx and then Y > Ly and then Y < Hy
                  then
                     Segs.Append (Segment'(X0, Y0, X, Y, To_Unbounded_String (MVT.Get (F, "ref"))));
                  end if;
                  X0 := X;
                  Y0 := Y;
               end loop;
            end loop;
         elsif Class = "apron" and then F.Kind = MVT.Polygon then
            for P of F.Polys loop
               declare
                  Ring : Triangulate.Point_Vectors.Vector;
               begin
                  for V of P.Outer loop
                     Convert (F, V, X, Y);
                     Ring.Append ((X, Y));
                  end loop;
                  if Natural (Ring.Length) >= 3 then
                     Aprons.Append (Ring);
                  end if;
               end;
            end loop;
         end if;
      end Handle;
   begin
      Net := (Airport => Airport_Idx, Lat0 => A.Lat, Lon0 => A.Lon, others => <>);
      if A.First_Rwy = 0 then
         return;
      end if;
      Add_Strips (Net, A);
      if Net.Strips.Is_Empty then
         return;
      end if;
      for S of Net.Strips loop
         Lx := Real'Min (Lx, Real'Min (S.X1, S.X2));
         Hx := Real'Max (Hx, Real'Max (S.X1, S.X2));
         Ly := Real'Min (Ly, Real'Min (S.Y1, S.Y2));
         Hy := Real'Max (Hy, Real'Max (S.Y1, S.Y2));
      end loop;
      Lx := Lx - Margin;
      Ly := Ly - Margin;
      Hx := Hx + Margin;
      Hy := Hy + Margin;
      declare
         Lat1, Lon1, Lat2, Lon2 : Real;
         T1, T2 : Geo.Tile_Id;
      begin
         To_Geo (Net, Lx, Hy, Lat1, Lon1);
         To_Geo (Net, Hx, Ly, Lat2, Lon2);
         T1 := Geo.Tile_Of (Lat1, Lon1, Zoom);
         T2 := Geo.Tile_Of (Lat2, Lon2, Zoom);
         if (T2.X - T1.X + 1) * (T2.Y - T1.Y + 1) > 120 then
            return;
         end if;
         for X in T1.X .. T2.X loop
            for Y in T1.Y .. T2.Y loop
               Tx := X;
               Ty := Y;
               declare
                  Path : constant String := Tile (Zoom, X, Y);
                  Data : Byte_Array_Access := (if Path = "" then null else MVT.Read_File (Path));
               begin
                  if Data /= null then
                     MVT.Decode (Data.all, "aeroway", Handle'Access);
                     Free_Data (Data);
                  end if;
               end;
            end loop;
         end loop;
      end;
      Connect (Net, Segs);
      for N of Net.Nodes loop
         N.Apron := (for some R of Aprons => Inside (R, N.X, N.Y));
      end loop;
      Find_Stands (Net, Aprons);
   end Load;

   ------------------------------------------------------------------
   --  Finding the way.  The search goes over directed edges, so that it can
   --  forbid turns: half-edge 2 E - 1 runs from A to B, 2 E from B to A
   ------------------------------------------------------------------
   Sharpest : constant := 125.0;         --  deg

   type Source is record
      Half : Positive;                   --  starts along this half-edge ...
      Cost : Real;                       --  ... at this cost already
      X, Y : Real;                       --  ... from this point
   end record;
   package Source_Vectors is new Ada.Containers.Vectors (Positive, Source);

   type Entry_T is record
      Cost : Real;
      Half : Positive;
   end record;
   function "<" (A, B : Entry_T) return Boolean is
     (A.Cost < B.Cost or else (A.Cost = B.Cost and then A.Half < B.Half));
   package Queues is new Ada.Containers.Ordered_Sets (Entry_T);

   function Tail (Net : Network; H : Positive) return Positive is
     (if H mod 2 = 1 then Net.Edges ((H + 1) / 2).A else Net.Edges ((H + 1) / 2).B);
   function Head (Net : Network; H : Positive) return Positive is
     (if H mod 2 = 1 then Net.Edges ((H + 1) / 2).B else Net.Edges ((H + 1) / 2).A);
   function Dir (Net : Network; H : Positive) return Real is
     (Direction (Net.Nodes (Tail (Net, H)).X, Net.Nodes (Tail (Net, H)).Y,
                 Net.Nodes (Head (Net, H)).X, Net.Nodes (Head (Net, H)).Y));

   procedure Append (R : in out Route; X, Y : Real; Name : Unbounded_String) is
   begin
      if R.Points.Is_Empty then
         R.Points.Append (Route_Point'(X, Y, 0.0, Name));
      else
         declare
            L : constant Route_Point := R.Points.Last_Element;
            D : constant Real := Hyp (X - L.X, Y - L.Y);
         begin
            if D > 0.5 then
               R.Points.Append (Route_Point'(X, Y, L.D + D, Name));
            end if;
         end;
      end if;
   end Append;

   --  Goal: the extra cost of ending with this half-edge, negative: not a goal
   procedure Search (Net : Network; From : Source_Vectors.Vector;
                     Goal : not null access function (H : Positive) return Real; R : in out Route)
   is
      N_Half : constant Natural := 2 * Net.Edges.Last_Index;
      Best   : array (1 .. N_Half) of Real := (others => 1.0E12);
      Prev   : array (1 .. N_Half) of Natural := (others => 0);
      Src    : array (1 .. N_Half) of Natural := (others => 0);
      Near   : array (1 .. Net.Nodes.Last_Index) of Boolean;     --  on a runway's centre line
      Q      : Queues.Set;
      End_Half : Natural := 0;
      End_Cost : Real := 1.0E12;

      --  on to a runway, or across one without a junction on it
      function Runway_Cost (H : Positive) return Real is
         A : constant Positive := Tail (Net, H);
         B : constant Positive := Head (Net, H);
         function Side (S : Strip; N : Node) return Real is
           ((N.X - S.X1) * (S.Y2 - S.Y1) - (N.Y - S.Y1) * (S.X2 - S.X1));
      begin
         if Near (A) and then Near (B) then
            return 2.0 * Net.Edges ((H + 1) / 2).Len;          --  along the runway
         elsif Near (B) then
            return 500.0;
         elsif Near (A) then
            return 0.0;
         end if;
         for S of Net.Strips loop
            if Side (S, Net.Nodes (A)) * Side (S, Net.Nodes (B)) < 0.0 then
               declare
                  Mid_X : constant Real := 0.5 * (Net.Nodes (A).X + Net.Nodes (B).X);
                  Mid_Y : constant Real := 0.5 * (Net.Nodes (A).Y + Net.Nodes (B).Y);
               begin
                  if Strip_Distance (S, Mid_X, Mid_Y) < 0.5 * Net.Edges ((H + 1) / 2).Len then
                     return 500.0;
                  end if;
               end;
            end if;
         end loop;
         return 0.0;
      end Runway_Cost;

      function Cost_Of (H : Positive) return Real is
         E : Edge renames Net.Edges ((H + 1) / 2);
      begin
         return E.Len * (if E.Name = Null_Unbounded_String then 1.2 else 1.0) + Runway_Cost (H);
      end Cost_Of;
   begin
      for K in Near'Range loop
         Near (K) := Runway_Distance (Net, Net.Nodes (K).X, Net.Nodes (K).Y) < 12.0;
      end loop;
      for K in 1 .. From.Last_Index loop
         declare
            H : constant Positive := From (K).Half;
            C : constant Real := From (K).Cost + Runway_Cost (H);
         begin
            if C < Best (H) then
               Best (H) := C;
               Src (H) := K;
               Q.Include ((C, H));
            end if;
         end;
      end loop;
      while not Q.Is_Empty loop
         declare
            E : constant Entry_T := Q.First_Element;
         begin
            Q.Delete_First;
            exit when E.Cost >= End_Cost;
            if E.Cost <= Best (E.Half) then
               declare
                  G : constant Real := Goal (E.Half);
                  N : constant Positive := Head (Net, E.Half);
                  D : constant Real := Dir (Net, E.Half);
               begin
                  if G >= 0.0 and then E.Cost + G < End_Cost then
                     End_Cost := E.Cost + G;
                     End_Half := E.Half;
                  end if;
                  for L of Net.Nodes (N).Links loop
                     declare
                        H : constant Positive := (if Net.Edges (L).A = N then 2 * L - 1 else 2 * L);
                        Turn : constant Real := abs Wrap180 (Dir (Net, H) - D);
                        C : Real;
                     begin
                        if L /= (E.Half + 1) / 2 and then Turn < Sharpest then
                           C := E.Cost + Cost_Of (H) + 0.4 * Turn;
                           if C < Best (H) - 1.0E-6 then
                              Best (H) := C;
                              Prev (H) := E.Half;
                              Src (H) := Src (E.Half);
                              Q.Include ((C, H));
                           end if;
                        end if;
                     end;
                  end loop;
               end;
            end if;
         end;
      end loop;
      if End_Half = 0 then
         R.Points.Clear;
         return;
      end if;
      declare
         Path : Index_Vectors.Vector;
         H    : Natural := End_Half;
         S    : constant Source := From (Src (End_Half));
      begin
         while H /= 0 loop
            Path.Prepend (H);
            H := Prev (H);
         end loop;
         Append (R, S.X, S.Y, Null_Unbounded_String);
         for P of Path loop
            Append (R, Net.Nodes (Head (Net, P)).X, Net.Nodes (Head (Net, P)).Y, Net.Edges ((P + 1) / 2).Name);
         end loop;
      end;
   end Search;

   ------------------------------------------------------------------
   procedure Along (R : Route; D : Real; X, Y, Dir : out Real) is
   begin
      X := 0.0;
      Y := 0.0;
      Dir := 0.0;
      if Natural (R.Points.Length) < 2 then
         return;
      end if;
      for K in 2 .. R.Points.Last_Index loop
         if D <= R.Points (K).D or else K = R.Points.Last_Index then
            declare
               A : Route_Point renames R.Points (K - 1);
               B : Route_Point renames R.Points (K);
               T : constant Real := Clamp ((D - A.D) / Real'Max (B.D - A.D, 0.01), 0.0, 1.0);
            begin
               X := A.X + T * (B.X - A.X);
               Y := A.Y + T * (B.Y - A.Y);
               Dir := Direction (A.X, A.Y, B.X, B.Y);
               if Dir < 0.0 then
                  Dir := Dir + 360.0;
               end if;
            end;
            return;
         end if;
      end loop;
   end Along;

   procedure Project (R : Route; X, Y, D_From, D_To : Real; D, Off : out Real) is
      T, Dist : Real;
   begin
      D := D_From;
      Off := 1.0E9;
      for K in 2 .. R.Points.Last_Index loop
         declare
            A : Route_Point renames R.Points (K - 1);
            B : Route_Point renames R.Points (K);
         begin
            if B.D >= D_From and then A.D <= D_To then
               Nearest (A.X, A.Y, B.X, B.Y, X, Y, T, Dist);
               if Dist < Off then
                  Off := Dist;
                  D := A.D + T * (B.D - A.D);
               end if;
            end if;
         end;
      end loop;
   end Project;

   --  Where the route meets runways: from the place on the centre line back
   --  to the hold distance, but not back along a taxiway beside the runway
   procedure Find_Stops (Net : Network; R : in out Route; Departure : String) is
      Pace  : constant := 3.0;
      Total : constant Real := Length (R);
      X, Y, Dir_U : Real;

      function Dist (S : Strip; D : Real) return Real is
      begin
         Along (R, D, X, Y, Dir_U);
         return Strip_Distance (S, X, Y);
      end Dist;

      package By_Place is new Ada.Containers.Ordered_Maps (Real, Stop);
      Found : By_Place.Map;
   begin
      R.Stops.Clear;
      for S of Net.Strips loop
         declare
            D  : Real := 0.0;
            Is_Dep : constant Boolean := Departure /= "" and then (S.Le = Departure or else S.He = Departure);
         begin
            while D < Total loop
               if Dist (S, D) < 12.0 then
                  declare
                     Back : Real := D;
                     Fwd  : Real := D;
                     Here : Real := Dist (S, D);
                     Next : Real;
                     Last : Boolean;
                     St   : Stop;
                  begin
                     while Back > 0.0 and then Here < S.Hold loop
                        Next := Dist (S, Back - Pace);
                        exit when Here > 30.0 and then Next < Here + 0.25 * Pace;
                        Here := Next;
                        Back := Back - Pace;
                     end loop;
                     while Fwd < Total and then Dist (S, Fwd) < 12.0 loop       --  along the runway
                        Fwd := Fwd + Pace;
                     end loop;
                     Last := Fwd >= Total;
                     Here := Dist (S, Real'Min (Fwd, Total));
                     while Fwd < Total and then Here < S.Hold loop
                        Next := Dist (S, Fwd + Pace);
                        exit when Here > 30.0 and then Next < Here + 0.25 * Pace;
                        Here := Next;
                        Fwd := Fwd + Pace;
                     end loop;
                     St.D := Real'Max (Back, 0.0);
                     St.Clear_D := Real'Min (Fwd, Total);
                     St.Departure := Is_Dep and then Last;
                     St.Runway := (if St.Departure then To_Unbounded_String (Departure) else S.Le & "/" & S.He);
                     if Back > 0.0 then
                        Found.Include (St.D, St);
                     end if;
                     D := Fwd;
                  end;
               end if;
               D := D + Pace;
            end loop;
         end;
      end loop;
      for St of Found loop
         R.Stops.Append (St);
      end loop;
   end Find_Stops;

   ------------------------------------------------------------------
   --  the strip with this runway end, its beginning and direction
   procedure Find_Runway (Net : Network; Rwy : String; K : out Natural; X0, Y0, Ux, Uy : out Real) is
   begin
      K := 0;
      X0 := 0.0;
      Y0 := 0.0;
      Ux := 0.0;
      Uy := 1.0;
      for I in 1 .. Net.Strips.Last_Index loop
         declare
            S : Strip renames Net.Strips (I);
         begin
            if S.Le = Rwy or else S.He = Rwy then
               K := I;
               Ux := (S.X2 - S.X1) / S.Len;
               Uy := (S.Y2 - S.Y1) / S.Len;
               if S.Le = Rwy then
                  X0 := S.X1;
                  Y0 := S.Y1;
               else
                  X0 := S.X2;
                  Y0 := S.Y2;
                  Ux := -Ux;
                  Uy := -Uy;
               end if;
               return;
            end if;
         end;
      end loop;
   end Find_Runway;

   procedure Runway_Search (Net : Network; Rwy : String; From : Source_Vectors.Vector; R : in out Route) is
      K : Natural;
      X0, Y0, Ux, Uy : Real;

      function Along_Rwy (X, Y : Real) return Real is ((X - X0) * Ux + (Y - Y0) * Uy);

      --  on the runway, the nearer to its beginning the better
      function Goal (H : Positive) return Real is
         N : Node renames Net.Nodes (Head (Net, H));
         T : Node renames Net.Nodes (Tail (Net, H));
         A : constant Real := Along_Rwy (N.X, N.Y);
         Cross : constant Real := abs ((N.X - X0) * Uy - (N.Y - Y0) * Ux);
      begin
         if Cross < Real'Max (20.0, 0.5 * Net.Strips (K).Width) and then A > -80.0 and then A < Net.Strips (K).Len
           and then abs ((T.X - X0) * Uy - (T.Y - Y0) * Ux) > Cross
           --  shorter than half the runway left: taxi back along it
           and then (A > 0.35 * Net.Strips (K).Len or else abs Wrap180 (Dir (Net, H) - Arctan (Ux, Uy) / Deg) < Sharpest)
         then
            return 2.5 * Real'Max (A, 0.0);
         end if;
         return -1.0;
      end Goal;
   begin
      Find_Runway (Net, Rwy, K, X0, Y0, Ux, Uy);
      if K = 0 or else Net.Edges.Is_Empty or else From.Is_Empty then
         R.Points.Clear;
         return;
      end if;
      Search (Net, From, Goal'Access, R);
      if Natural (R.Points.Length) < 2 then
         R.Points.Clear;
         return;
      end if;
      declare
         L : constant Route_Point := R.Points.Last_Element;
         A : constant Real := Along_Rwy (L.X, L.Y);
         procedure On_Centre (D : Real) is
         begin
            Append (R, X0 + D * Ux, Y0 + D * Uy, Null_Unbounded_String);
         end On_Centre;
      begin
         R.Backtrack := A > 0.35 * Net.Strips (K).Len;
         if R.Backtrack then
            On_Centre (A - 40.0);
            On_Centre (60.0);
         else
            On_Centre (Real'Max (A, 0.0) + 40.0);
            On_Centre (Real'Max (A, 0.0) + 180.0);
         end if;
      end;
      Find_Stops (Net, R, Rwy);
   end Runway_Search;

   procedure To_Runway (Net : Network; Rwy : String; Seed : Natural; R : out Route; Heading : out Real) is
      Stands, Others_On_Apron : Index_Vectors.Vector;
      Second : Route;                     --  the first way found with a taxi back along the runway

      procedure Try (List : Index_Vectors.Vector; Done : out Boolean) is
      begin
         Done := False;
         for T in 0 .. Integer'Min (List.Last_Index, 25) - 1 loop
            declare
               --  steps through all of them in a mixed order
               K : constant Positive := List ((Seed + T * 7) mod List.Last_Index + 1);
               From : Source_Vectors.Vector;
            begin
               for L of Net.Nodes (K).Links loop
                  From.Append (Source'((if Net.Edges (L).A = K then 2 * L - 1 else 2 * L), Net.Edges (L).Len,
                                       Net.Nodes (K).X, Net.Nodes (K).Y));
               end loop;
               R := (others => <>);
               Runway_Search (Net, Rwy, From, R);
               if Length (R) > 250.0 and then not R.Stops.Is_Empty then
                  Done := not R.Backtrack;
                  exit when Done;
                  if Second.Points.Is_Empty then
                     Second := R;
                  end if;
               end if;
            end;
         end loop;
      end Try;

      Done : Boolean;
      X, Y : Real;
   begin
      Heading := 0.0;
      for K in 1 .. Net.Nodes.Last_Index loop
         if Net.Nodes (K).Stand then
            Stands.Append (K);
         elsif Net.Nodes (K).Apron and then Runway_Distance (Net, Net.Nodes (K).X, Net.Nodes (K).Y) > 110.0 then
            Others_On_Apron.Append (K);
         end if;
      end loop;
      Try (Stands, Done);
      if not Done then
         Try (Others_On_Apron, Done);     --  rather another apron than back along the runway
      end if;
      if not Done then
         R := Second;
      end if;
      if not R.Points.Is_Empty then
         Along (R, 1.0, X, Y, Heading);
      end if;
   end To_Runway;

   --  the taxiways around a point, in both directions; the ones ahead first
   procedure Around (Net : Network; X, Y, Heading : Real; From : out Source_Vectors.Vector) is
      T, D  : Real;
      Reach : Real := 40.0;
   begin
      From.Clear;
      while From.Is_Empty and then Reach < 700.0 loop
         for E in 1 .. Net.Edges.Last_Index loop
            declare
               A  : Node renames Net.Nodes (Net.Edges (E).A);
               B  : Node renames Net.Nodes (Net.Edges (E).B);
               Px, Py, Turn, Way : Real;
            begin
               Nearest (A.X, A.Y, B.X, B.Y, X, Y, T, D);
               if D < Reach then
                  Px := A.X + T * (B.X - A.X);
                  Py := A.Y + T * (B.Y - A.Y);
                  for H in 2 * E - 1 .. 2 * E loop
                     Turn := abs Wrap180 (Dir (Net, H) - Heading);
                     Way := Net.Edges (E).Len * (if H mod 2 = 1 then 1.0 - T else T);
                     From.Append (Source'(H, Way + 3.0 * D + (if Turn > 100.0 then 900.0 else Turn), Px, Py));
                  end loop;
               end if;
            end;
         end loop;
         Reach := 2.0 * Reach;
      end loop;
   end Around;

   procedure To_Runway_From (Net : Network; Rwy : String; X, Y, Heading : Real; R : out Route) is
      From : Source_Vectors.Vector;
   begin
      R := (others => <>);
      Around (Net, X, Y, Heading, From);
      Append (R, X, Y, Null_Unbounded_String);
      Runway_Search (Net, Rwy, From, R);
   end To_Runway_From;

   procedure To_Stand (Net : Network; X, Y, Heading : Real; R : out Route) is
      From : Source_Vectors.Vector;
      --  the main apron; another one only if the way there is much shorter (no turning round on the runway)
      function Goal (H : Positive) return Real is
         N : Node renames Net.Nodes (Head (Net, H));
      begin
         return (if N.Stand then 0.0
                 elsif N.Apron and then Runway_Distance (Net, N.X, N.Y) > 110.0 then 4_000.0 else -1.0);
      end Goal;
      K : constant Natural := On_Strip (Net, X, Y);
   begin
      R := (others => <>);
      if Net.Edges.Is_Empty then
         return;
      end if;
      if K /= 0 then
         --  leave the runway by a taxiway ahead, else turn back
         declare
            S  : Strip renames Net.Strips (K);
            Rh : constant Real := Direction (S.X1, S.Y1, S.X2, S.Y2);
            Fwd : constant Real := (if abs Wrap180 (Rh - Heading) < 90.0 then Rh else Rh + 180.0);
         begin
            for N in 1 .. Net.Nodes.Last_Index loop
               declare
                  P : Node renames Net.Nodes (N);
                  Ahead : constant Real := (P.X - X) * Sin (Fwd * Deg) + (P.Y - Y) * Cos (Fwd * Deg);
               begin
                  if Strip_Distance (S, P.X, P.Y) < 15.0 then
                     for L of P.Links loop
                        declare
                           H : constant Positive := (if Net.Edges (L).A = N then 2 * L - 1 else 2 * L);
                           To : Node renames Net.Nodes (Head (Net, H));
                           Way : constant Real := (if Ahead > 120.0 then Fwd else Fwd + 180.0);
                        begin
                           if Strip_Distance (S, To.X, To.Y) > Strip_Distance (S, P.X, P.Y) + 1.0
                             and then abs Wrap180 (Dir (Net, H) - Way) < 110.0
                           then
                              From.Append (Source'(H, Net.Edges (L).Len + abs Ahead
                                                   + (if Ahead > 120.0 then 0.0 else 8_000.0), P.X, P.Y));
                           end if;
                        end;
                     end loop;
                  end if;
               end;
            end loop;
         end;
      end if;
      if From.Is_Empty then
         Around (Net, X, Y, Heading, From);
      end if;
      if From.Is_Empty then
         return;
      end if;
      Append (R, X, Y, Null_Unbounded_String);
      Search (Net, From, Goal'Access, R);
      if Natural (R.Points.Length) < 2 then
         R.Points.Clear;
      else
         Find_Stops (Net, R, "");
      end if;
   end To_Stand;

   function Via (R : Route; From_D : Real := 0.0) return String is
      Out_S : Unbounded_String;
      Last  : Unbounded_String;
      I     : Positive := 2;
   begin
      while I <= R.Points.Last_Index loop
         declare
            N    : constant Unbounded_String := R.Points (I).Name;
            From : constant Real := Real'Max (R.Points (I - 1).D, From_D);
            J    : Positive := I;
         begin
            while J < R.Points.Last_Index and then R.Points (J + 1).Name = N loop
               J := J + 1;
            end loop;
            --  not the short pieces across another taxiway
            if N /= Null_Unbounded_String and then Element (N, 1) in 'A' .. 'Z' and then N /= Last and then R.Points (J).D - From > 40.0
              and then Ada.Strings.Fixed.Index (To_String (N), " ") = 0 and then Length (N) <= 4
            then
               if Length (Out_S) > 0 then
                  Append (Out_S, ",");
               end if;
               Append (Out_S, N);
               Last := N;
            end if;
            I := J + 1;
         end;
      end loop;
      return To_String (Out_S);
   end Via;
end Taxiways;
