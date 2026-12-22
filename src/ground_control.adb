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


with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Math3D;        use Math3D;
with Vector_Tiles;

package body Ground_Control is

   use Taxiways;

   function Wrap180 (A : Real) return Real is (A - 360.0 * Real'Floor ((A + 180.0) / 360.0));

   function I (X : Real) return String is
      S : constant String := Integer'Image (Integer (X));
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end I;

   ------------------------------------------------------------------
   --  loading
   ------------------------------------------------------------------
   type Loaded is record
      Airport : Positive := 1;
      Net     : Network_Access;               --  null while waiting
   end record;
   package Loaded_Vectors is new Ada.Containers.Vectors (Positive, Loaded);

   protected Store is
      procedure Want (Idx : Positive);
      function Look (Idx : Positive) return Load_State;
      function Get (Idx : Positive) return Network_Access;
      procedure Next (Idx : out Natural);     --  0: nothing to do
      procedure Put (Idx : Positive; N : Network_Access);
   private
      List : Loaded_Vectors.Vector;
   end Store;

   protected body Store is
      procedure Want (Idx : Positive) is
      begin
         if (for all L of List => L.Airport /= Idx) then
            List.Append (Loaded'(Idx, null));
         end if;
      end Want;

      function Look (Idx : Positive) return Load_State is
      begin
         for L of List loop
            if L.Airport = Idx then
               return (if L.Net = null then Waiting elsif L.Net.Edges.Is_Empty then Nothing else Ready);
            end if;
         end loop;
         return Unknown;
      end Look;

      function Get (Idx : Positive) return Network_Access is
      begin
         for L of List loop
            if L.Airport = Idx then
               return L.Net;
            end if;
         end loop;
         return null;
      end Get;

      procedure Next (Idx : out Natural) is
      begin
         Idx := 0;
         for L of List loop
            if L.Net = null then
               Idx := L.Airport;
               return;
            end if;
         end loop;
      end Next;

      procedure Put (Idx : Positive; N : Network_Access) is
      begin
         for L of List loop
            if L.Airport = Idx then
               L.Net := N;
            end if;
         end loop;
      end Put;
   end Store;

   type Var_Access is access all Network;

   task Loader is
      entry Kick;
   end Loader;

   task body Loader is
      Idx : Natural;
   begin
      loop
         select
            accept Kick;
         or
            terminate;
         end select;
         loop
            Store.Next (Idx);
            exit when Idx = 0;
            declare
               N : constant Var_Access := new Network;
            begin
               begin
                  Load (Idx, (if Source = null then Vector_Tiles.Cached_Tile'Access else Source), N.all);
               exception
                  when others => N.all := (others => <>);     --  a broken tile: no taxiways
               end;
               Store.Put (Idx, Network_Access (N));
            end;
         end loop;
      end loop;
   end Loader;

   procedure Wake is
   begin
      select
         Loader.Kick;
      or
         delay 0.002;                            --  busy: it looks for more work by itself
      end select;
   end Wake;

   procedure Request (Airport_Idx : Positive) is
   begin
      if Store.Look (Airport_Idx) = Unknown then
         Store.Want (Airport_Idx);
         Wake;
      end if;
   end Request;

   function State (Airport_Idx : Positive) return Load_State is (Store.Look (Airport_Idx));

   ------------------------------------------------------------------
   --  the route
   ------------------------------------------------------------------
   Now_Mode : Mode := Off;
   Cur_Net  : Network_Access;
   Way      : aliased Route;
   Runway   : Unbounded_String;              --  outbound: the departure runway
   Pos_D    : Real := 0.0;
   Nose     : Real := 0.0;                   --  the aircraft's heading
   Next_Stop : Positive := 1;                --  the first stop ahead (or not passed)
   Cleared   : Natural := 0;                 --  stops cleared
   Told      : Natural := 0;                 --  stops announced
   Caught    : Natural := 0;                 --  incursions already told
   N_Incursions : Natural := 0;
   Off_T, Fast_T, Quiet : Real := 0.0;
   Aligned  : Boolean := False;
   Ev       : Event := None;

   function Active return Mode is (Now_Mode);
   function Net return Network_Access is (if Now_Mode = Off then null else Cur_Net);
   function Current_Route return access constant Route is (Way'Access);
   function Progress return Long_Float is (Pos_D);
   function Incursions return Natural is (N_Incursions);

   procedure Begin_Route is
   begin
      Pos_D := 0.0;
      Next_Stop := 1;
      Cleared := 0;
      Told := 0;
      Caught := 0;
      Off_T := 0.0;
      Fast_T := 0.0;
      Ev := None;
   end Begin_Route;

   procedure Stop is
   begin
      Now_Mode := Off;
      Ev := None;
   end Stop;

   function Start_Out (Airport_Idx : Positive; Rwy : String; Seed : Natural;
                       Lat, Lon, Heading : out Long_Float) return Boolean is
      X, Y, D : Real;
   begin
      Lat := 0.0;
      Lon := 0.0;
      Heading := 0.0;
      Stop;
      if Store.Look (Airport_Idx) /= Ready then
         return False;
      end if;
      Cur_Net := Store.Get (Airport_Idx);
      To_Runway (Cur_Net.all, Rwy, Seed, Way, Heading);
      if Way.Points.Is_Empty then
         return False;
      end if;
      Along (Way, 0.0, X, Y, D);
      To_Geo (Cur_Net.all, X, Y, Lat, Lon);
      Runway := To_Unbounded_String (Rwy);
      Nose := Heading;
      Begin_Route;
      N_Incursions := 0;
      Aligned := False;
      Shown := False;                          --  when the pilot has asked for it
      Now_Mode := Outbound;
      return True;
   end Start_Out;

   function Start_In (Airport_Idx : Positive; P : Aircraft.State) return Boolean is
   begin
      Stop;
      if Store.Look (Airport_Idx) /= Ready then
         return False;
      end if;
      Cur_Net := Store.Get (Airport_Idx);
      Now_Mode := Inbound;
      N_Incursions := 0;
      if not New_Route (P) then
         Stop;
         return False;
      end if;
      Shown := True;
      return True;
   end Start_In;

   function New_Route (P : Aircraft.State) return Boolean is
      X, Y : Real;
      R    : Route;
   begin
      if Now_Mode = Off then
         return False;
      end if;
      Nose := P.Heading;
      To_Local (Cur_Net.all, P.Lat, P.Lon, X, Y);
      if Now_Mode = Outbound then
         To_Runway_From (Cur_Net.all, To_String (Runway), X, Y, P.Heading, R);
      else
         To_Stand (Cur_Net.all, X, Y, P.Heading, R);
      end if;
      if R.Points.Is_Empty then
         return False;
      end if;
      declare
         --  a runway already cleared stays cleared, also when the route is a new one
         Kept : constant String := (if Cleared >= Next_Stop then Next_Runway else "");
      begin
         Way := R;
         Begin_Route;
         Off_T := -8.0;                          --  time to find the new route
         if Kept /= "" and then Kept = Next_Runway then
            Cleared := 1;
            Told := 1;
         end if;
      end;
      return True;
   end New_Route;

   function Next_Runway return String is
     (if Now_Mode /= Off and then Next_Stop <= Way.Stops.Last_Index
      then To_String (Way.Stops (Next_Stop).Runway) else "");

   procedure Clear_Next is
   begin
      Cleared := Natural'Max (Cleared, Next_Stop);
   end Clear_Next;

   function Cleared_To return Long_Float is
     (if Cleared < Way.Stops.Last_Index then Way.Stops (Cleared + 1).D else Length (Way));

   function Take_Event return Event is
      E : constant Event := Ev;
   begin
      Ev := None;
      return E;
   end Take_Event;

   procedure Update (Dt : Long_Float; P : Aircraft.State) is
      X, Y, D, Off : Real;
   begin
      if Now_Mode = Ground_Control.Off or else not P.On_Ground or else Way.Points.Is_Empty then
         return;
      end if;
      Nose := P.Heading;
      To_Local (Cur_Net.all, P.Lat, P.Lon, X, Y);
      Project (Way, X, Y, Pos_D - 30.0, Pos_D + 120.0, D, Off);
      if Off < 30.0 then
         Pos_D := D;
         Off_T := 0.0;
      else
         Off_T := Off_T + Dt;
      end if;
      Quiet := Real'Max (0.0, Quiet - Dt);
      if Next_Stop <= Way.Stops.Last_Index and then Next_Stop <= Cleared
        and then Pos_D > Way.Stops (Next_Stop).Clear_D
      then
         Next_Stop := Next_Stop + 1;
      end if;
      if Ev /= None then
         return;                              --  not taken yet
      end if;
      if Next_Stop <= Way.Stops.Last_Index and then Cleared < Next_Stop then
         declare
            S : Taxiways.Stop renames Way.Stops (Next_Stop);
         begin
            if Pos_D > S.D + 25.0 and then Caught < Next_Stop then
               Caught := Next_Stop;
               N_Incursions := N_Incursions + 1;
               Ev := Incursion;
               return;
            elsif Told < Next_Stop and then S.D - Pos_D < 130.0 then
               Told := Next_Stop;
               Ev := (if S.Departure then Near_Hold else Near_Crossing);
               return;
            end if;
         end;
      end if;
      if Now_Mode = Outbound and then not Aligned then
         for S of Cur_Net.Strips loop
            if (S.Le = Runway or else S.He = Runway) and then Strip_Distance (S, X, Y) < 12.0 then
               declare
                  Rh : constant Real := Arctan (S.X2 - S.X1, S.Y2 - S.Y1) / Deg + (if S.Le = Runway then 0.0 else 180.0);
               begin
                  if abs Wrap180 (P.Heading - Rh) < 8.0 and then P.GS_Kt < 30.0 then
                     Aligned := True;
                     Ev := Lined_Up;
                     return;
                  end if;
               end;
            end if;
         end loop;
      elsif Now_Mode = Inbound and then P.GS_Kt < 1.0 and then Length (Way) - Pos_D < 35.0 then
         Ev := Parked;
         return;
      end if;
      if Off_T > 4.0 and then Now_Mode = Outbound and then Cleared >= Way.Stops.Last_Index
        and then On_Strip (Cur_Net.all, X, Y) /= 0
      then
         Off_T := 0.0;                        --  lining up: the runway is wide enough
      elsif Off_T > 4.0 then
         Off_T := 0.0;
         Ev := Off_Route;
         return;
      end if;
      Fast_T := (if P.GS_Kt > 33.0 and then On_Strip (Cur_Net.all, X, Y) = 0 then Fast_T + Dt else 0.0);
      if Fast_T > 3.0 and then Quiet <= 0.0 then
         Fast_T := 0.0;
         Quiet := 25.0;
         Ev := Too_Fast;
      end if;
   end Update;

   ------------------------------------------------------------------
   --  words
   ------------------------------------------------------------------
   type Text is access constant String;
   function T (S : String) return Text is (new String'(S));
   Letters : constant array (Character range 'A' .. 'Z') of Text :=
     (T ("alpha"), T ("bravo"), T ("charlie"), T ("delta"), T ("echo"), T ("foxtrot"), T ("golf"), T ("hotel"),
      T ("india"), T ("juliett"), T ("kilo"), T ("lima"), T ("mike"), T ("november"), T ("oscar"), T ("papa"),
      T ("quebec"), T ("romeo"), T ("sierra"), T ("tango"), T ("uniform"), T ("victor"), T ("whiskey"),
      T ("x-ray"), T ("yankee"), T ("zulu"));
   Digit : constant array (Character range '0' .. '9') of Text :=
     (T ("zero"), T ("one"), T ("two"), T ("three"), T ("four"), T ("five"), T ("six"), T ("seven"), T ("eight"),
      T ("niner"));

   --  at most six names: more is too long to say and to remember
   function Names (Said : Boolean) return String is
      V : constant String := (if Now_Mode = Off then "" else Via (Way, Pos_D));
      R : Unbounded_String;
      N : Natural := 0;
      New_Word : Boolean := True;
   begin
      for C of V loop
         if C = ',' then
            N := N + 1;
            exit when N = 6;
            Append (R, ", ");
            New_Word := True;
         elsif not Said then
            Append (R, C);
         elsif C in Letters'Range or else C in Digit'Range then
            Append (R, (if New_Word then "" else " ")
                    & (if C in Letters'Range then Letters (C).all else Digit (C).all));
            New_Word := False;
         end if;
      end loop;
      return To_String (R);
   end Names;

   function Via_Shown return String is (Names (False));
   function Via_Said return String is (Names (True));

   function Metres (D : Real) return String is
     (I (Real'Rounding (Real'Max (D, 0.0) / 10.0) * 10.0) & " m");

   function Guidance return String is
      Total : constant Real := Length (Way);
      Limit : constant Real := Cleared_To;
      X, Y, D1, D2 : Real;
      Cur  : Unbounded_String;               --  the taxiway we are on
   begin
      if Now_Mode = Off or else Way.Points.Is_Empty then
         return "";
      end if;
      Along (Way, Pos_D + 15.0, X, Y, D1);
      if Pos_D < Total - 30.0 and then abs Wrap180 (D1 - Nose) > 130.0 then
         return "Turn round: the route goes the other way";
      end if;
      for K in 2 .. Way.Points.Last_Index loop
         exit when Way.Points (K).D > Limit;
         if Way.Points (K).D > Pos_D + 5.0 then
            if Cur = Null_Unbounded_String then
               Cur := Way.Points (K).Name;
            end if;
            if K < Way.Points.Last_Index then
               Along (Way, Way.Points (K).D - 12.0, X, Y, D1);
               Along (Way, Way.Points (K).D + 25.0, X, Y, D2);
               declare
                  Turn : constant Real := Wrap180 (D2 - D1);
                  Name : Unbounded_String;
               begin
                  --  the name of what comes after the turn
                  for J in K + 1 .. Way.Points.Last_Index loop
                     exit when Way.Points (J).D > Way.Points (K).D + 60.0;
                     if Way.Points (J).Name /= Null_Unbounded_String then
                        Name := Way.Points (J).Name;
                     end if;
                  end loop;
                  if abs Turn > 35.0 then
                     return (if Turn < 0.0 then "Left" else "Right")
                       & (if Name /= Null_Unbounded_String and then Name /= Cur then " on " & To_String (Name) else "")
                       & " in " & Metres (Way.Points (K).D - Pos_D);
                  end if;
               end;
            end if;
         end if;
      end loop;
      if Limit < Total - 1.0 then
         return "Hold short of runway " & To_String (Way.Stops (Cleared + 1).Runway)
           & (if Pos_D > Limit - 15.0 then ": here" else " in " & Metres (Limit - Pos_D));
      elsif Now_Mode = Outbound then
         return (if Way.Backtrack then "Along the runway to its beginning, turn round there and line up on "
                 else "Line up on runway ") & To_String (Runway);
      end if;
      return "The stand is ahead, " & Metres (Total - Pos_D);
   end Guidance;
end Ground_Control;
