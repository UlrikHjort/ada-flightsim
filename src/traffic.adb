-- ***************************************************************************
--                      Ada Flight Simulator - Traffic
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

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Containers.Generic_Array_Sort;
with Ada.Strings.Hash;
with Ada.Strings.Fixed;      use Ada.Strings.Fixed;
with Ada.Real_Time;          use Ada.Real_Time;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Net;
with Json_Lite;
with Activity;               use Activity;
with Geo;
with Terrain;
with Render_Ctx;
with Scenery;
with Traffic_Models;         use Traffic_Models;

package body Traffic is

   Source_URL : constant String := "https://api.adsb.lol/v2/point/";

   --  one position report
   type Fix is record
      Hex       : String (1 .. 8) := (others => ' ');
      Callsign  : String (1 .. 8) := (others => ' ');
      Type_Code : String (1 .. 4) := (others => ' ');
      Category  : String (1 .. 2) := (others => ' ');
      Lat, Lon  : Real := 0.0;
      Ground    : Boolean := False;
      Alt_Ft    : Real := 0.0;      --  pressure altitude (1013.25 hPa)
      Gs_Kt     : Real := 0.0;
      Has_Track : Boolean := False;
      Track     : Real := 0.0;
      Vrate_Fpm : Real := 0.0;
      Age_S     : Real := 0.0;      --  how old the position was when received
   end record;
   package Fix_Vectors is new Ada.Containers.Vectors (Positive, Fix);
   type Snapshot is access Fix_Vectors.Vector;
   procedure Free is new Ada.Unchecked_Deallocation (Fix_Vectors.Vector, Snapshot);

   function Pad (S : String; N : Positive) return String is
     (if S'Length >= N then S (S'First .. S'First + N - 1) else S & (1 .. N - S'Length => ' '));

   ------------------------------------------------------------------
   --  background poller
   ------------------------------------------------------------------
   protected Link is
      procedure Set_Request (Lat, Lon, Radius_NM : Real; Enabled : Boolean);
      procedure Get_Request (Lat, Lon, Radius_NM : out Real; Enabled : out Boolean);
      procedure Put (S : Snapshot; At_Time : Time);
      procedure Take (S : out Snapshot; At_Time : out Time);
      procedure Set_Failed (F : Boolean);
      function Failed return Boolean;
   private
      R_Lat, R_Lon, R_Radius : Real := 0.0;
      R_Enabled : Boolean := False;
      Pending   : Snapshot;
      Pending_T : Time := Time_First;
      Fail      : Boolean := False;
   end Link;

   protected body Link is
      procedure Set_Request (Lat, Lon, Radius_NM : Real; Enabled : Boolean) is
      begin
         R_Lat := Lat;
         R_Lon := Lon;
         R_Radius := Radius_NM;
         R_Enabled := Enabled;
      end Set_Request;
      procedure Get_Request (Lat, Lon, Radius_NM : out Real; Enabled : out Boolean) is
      begin
         Lat := R_Lat;
         Lon := R_Lon;
         Radius_NM := R_Radius;
         Enabled := R_Enabled;
      end Get_Request;
      procedure Put (S : Snapshot; At_Time : Time) is
      begin
         Free (Pending);    --  an older one nobody took yet
         Pending := S;
         Pending_T := At_Time;
      end Put;
      procedure Take (S : out Snapshot; At_Time : out Time) is
      begin
         S := Pending;
         At_Time := Pending_T;
         Pending := null;
      end Take;
      procedure Set_Failed (F : Boolean) is
      begin
         Fail := F;
      end Set_Failed;
      function Failed return Boolean is (Fail);
   end Link;

   --  "55.6180" style, no exponent
   function Fmt (X : Real) return String is
      N : constant Long_Long_Integer := Long_Long_Integer (abs X * 10_000.0);
      F : constant String := Long_Long_Integer'Image (10_000 + N mod 10_000);
   begin
      return (if X < 0.0 then "-" else "") & Trim (Long_Long_Integer'Image (N / 10_000), Ada.Strings.Left)
        & "." & F (F'Last - 3 .. F'Last);
   end Fmt;

   function Parse (Json : String) return Snapshot is
      S : constant Snapshot := new Fix_Vectors.Vector;
      procedure Handle (F : Json_Lite.Fields) is
         use Json_Lite;
         X : Fix;
         Cat : constant String := Text (F, "category");
         Typ : constant String := Text (F, "t");
      begin
         if not (Is_Number (F, "lat") and then Is_Number (F, "lon")) then
            return;
         end if;
         --  ground vehicles, towers, balloons, parachutists, drones, space
         if (Cat'Length > 0 and then Cat (Cat'First) = 'C')
           or else Cat in "B2" | "B3" | "B6" | "B7"
           or else Typ in "TWR" | "GND" | "GRND" | "SERV" | "EMER"
         then
            return;
         end if;
         X.Hex := Pad (Text (F, "hex"), 8);
         X.Callsign := Pad (Trim (Text (F, "flight"), Ada.Strings.Both), 8);
         X.Type_Code := Pad (Typ, 4);
         X.Category := Pad (Cat, 2);
         X.Lat := Number (F, "lat");
         X.Lon := Number (F, "lon");
         X.Ground := Text (F, "alt_baro") = "ground";
         X.Alt_Ft := Number (F, "alt_baro", Number (F, "alt_geom", 0.0));
         X.Gs_Kt := Number (F, "gs", 0.0);
         if Is_Number (F, "track") then
            X.Has_Track := True;
            X.Track := Number (F, "track");
         elsif Is_Number (F, "true_heading") then
            X.Has_Track := True;
            X.Track := Number (F, "true_heading");
         end if;
         X.Vrate_Fpm := Number (F, "baro_rate", Number (F, "geom_rate", 0.0));
         X.Age_S := Number (F, "seen_pos", Number (F, "seen", 0.0));
         if X.Age_S < 60.0 then
            S.Append (X);
         end if;
      end Handle;
   begin
      Json_Lite.For_Each_Object (Json, "ac", Handle'Access);
      return S;
   end Parse;

   task Poller is
      entry Go;
   end Poller;

   task body Poller is
      Lat, Lon, Radius : Real;
      Enabled : Boolean;
   begin
      select
         accept Go;
      or
         terminate;
      end select;
      loop
         Link.Get_Request (Lat, Lon, Radius, Enabled);
         if Enabled then
            declare
               Json : constant String :=
                 Net.Fetch_String (Source_URL & Fmt (Lat) & "/" & Fmt (Lon) & "/"
                                   & Trim (Integer'Image (Integer (Radius)), Ada.Strings.Left));
            begin
               if Json'Length = 0 then
                  Link.Set_Failed (True);
               else
                  Link.Put (Parse (Json), Clock);
                  Link.Set_Failed (False);
               end if;
            exception
               when others =>
                  Link.Set_Failed (True);
            end;
            delay (if Levels (Air_Traffic) = Low then 15.0 else 10.0);
         else
            delay 1.0;
         end if;
      end loop;
   end Poller;

   Started : Boolean := False;

   procedure Start is
   begin
      if not Started then
         Started := True;
         Poller.Go;
      end if;
   end Start;

   ------------------------------------------------------------------
   --  aircraft being shown (main thread)
   ------------------------------------------------------------------
   type Target is record
      F          : Fix;
      Fix_Time   : Time;              --  when the reported position was valid
      Lat, Lon   : Real := 0.0;       --  displayed
      Alt_M      : Real := 0.0;
      Heading    : Real := 0.0;       --  deg
      Pitch, Roll : Real := 0.0;      --  deg
      Corr_N, Corr_E, Corr_U : Real := 0.0;   --  blend offset (m), decays to 0
      K          : Kind := Light_Single;
      Tint       : Vec3 := (0.5, 0.5, 0.5);
      Phase      : Real := 0.0;
      Rotor      : Real := 0.0;
      Gear_Down  : Boolean := True;
      Landing    : Boolean := False;
      Shown      : Boolean := False;
      Dist_M     : Real := 0.0;
      Sx, Sy     : Real := 0.0;
      On_Screen  : Boolean := False;
   end record;

   package Target_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type => String, Element_Type => Target, Hash => Ada.Strings.Hash, Equivalent_Keys => "=");
   Targets : Target_Maps.Map;
   Have_Data : Boolean := False;

   function Starts (S, Prefix : String) return Boolean is
     (S'Length >= Prefix'Length and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);

   function Kind_Of (F : Fix) return Kind is
      T : constant String := Trim (F.Type_Code, Ada.Strings.Both);
      C : constant String := Trim (F.Category, Ada.Strings.Both);
      function Any (Prefixes : String) return Boolean is
         --  Prefixes: space separated, e.g. "A33 B77"
         P : Positive := Prefixes'First;
      begin
         while P <= Prefixes'Last loop
            declare
               E : constant Natural := Index (Prefixes (P .. Prefixes'Last), " ");
               W : constant String := Prefixes (P .. (if E = 0 then Prefixes'Last else E - 1));
            begin
               if Starts (T, W) then
                  return True;
               end if;
               P := P + W'Length + 1;
            end;
         end loop;
         return False;
      end Any;
      Heli_Types  : constant String := "EC1 EC2 EC3 EC4 EC5 EC6 H125 H130 H135 H145 H160 H175 AS32 AS35 AS50 AS55 AS65 "
        & "B06 B407 B412 B429 S76 S92 A109 A119 A139 A169 A189 AW1 R22 R44 R66 NH90 EH10 MI8 BK17";
      Fighter_Types : constant String := "F16 F15 F18 F22 F35 EUFI RFAL JAS3 HAWK T38 MIRA";
      Wide_Types  : constant String := "A30 A31 A33 A34 A35 A38 B74 B76 B77 B78 MD11 DC10 IL96 A124 A225 B52 KC1 K35";
      Jet_Types   : constant String := "A2 A3 B71 B72 B73 B75 B3 E1 E2 E7 E9 CRJ BCS MD8 MD9 F70 F100 RJ AT4 AT7 DH8 SF34 SB20 "
        & "J328 SU95 C919";
      Biz_Types   : constant String := "C25 C50 C51 C52 C55 C56 C65 C68 C70 C75 GLF GLEX GL5 GL6 GL7 FA5 FA7 FA8 F2TH F900 "
        & "LJ PC24 E50 E55 HDJT CL30 CL35 CL60 H25 PRM1 BE40";
   begin
      if Any ("B74") then
         return Jumbo;
      elsif Any ("MD8 MD9 B712 B722 B727 CRJ F100 F70 F28 DC9 GLF4 GLF5 E50") then
         return (if Any ("CRJ GLF E50") then Business_Jet else Rear_Jet);
      elsif C = "A7" or else Any (Heli_Types) then
         return Helicopter;
      elsif C = "A6" or else Any (Fighter_Types) then
         return Fighter;
      elsif C = "A5" or else Any (Wide_Types) or else T = "C17" or else T = "A400" then
         return Wide_Body;
      elsif C in "A3" | "A4" then
         return Narrow_Body;
      elsif C = "A2" then
         return (if Any (Biz_Types) then Business_Jet elsif Any (Jet_Types) then Narrow_Body else Business_Jet);
      elsif C = "A1" or else (C'Length > 0 and then C (C'First) = 'B') then
         return Light_Single;
      elsif Any (Biz_Types) then
         return Business_Jet;
      elsif Any (Jet_Types) then
         return Narrow_Body;
      end if;
      return Light_Single;
   end Kind_Of;

   function Hash01 (S : String; Salt : Natural := 0) return Real is
      H : Natural := 5381 + Salt;
   begin
      for C of S loop
         H := (H * 33 + Character'Pos (C)) mod 1_000_003;
      end loop;
      return Real (H mod 1000) / 1000.0;
   end Hash01;

   --  tail colour from the airline (first three letters of the callsign)
   function Tint_Of (F : Fix) return Vec3 is
      A : constant String := F.Callsign (1 .. 3);
      Palette : constant array (0 .. 7) of Vec3 :=
        ((0.08, 0.14, 0.38), (0.72, 0.08, 0.10), (0.05, 0.45, 0.70), (0.95, 0.45, 0.05),
         (0.10, 0.40, 0.20), (0.55, 0.55, 0.60), (0.40, 0.10, 0.35), (0.85, 0.70, 0.10));
   begin
      if A = "SAS" or A = "DLH" or A = "BAW" then
         return (0.07, 0.12, 0.32);
      elsif A = "KLM" then
         return (0.0, 0.62, 0.87);
      elsif A = "RYR" then
         return (0.05, 0.15, 0.42);
      elsif A = "EZY" then
         return (1.0, 0.40, 0.0);
      elsif A in "NOZ" | "NAX" | "NSZ" | "IBK" | "THY" | "UAE" then
         return (0.75, 0.06, 0.10);
      elsif A = "FIN" then
         return (0.05, 0.22, 0.58);
      elsif A = "WZZ" then
         return (0.72, 0.18, 0.52);
      elsif A = "   " then
         return (0.85, 0.85, 0.88);
      end if;
      return Palette (Integer (Real'Floor (Hash01 (A) * 7.999)));
   end Tint_Of;

   function Wrap180 (A : Real) return Real is
      X : Real := A;
   begin
      while X > 180.0 loop
         X := X - 360.0;
      end loop;
      while X < -180.0 loop
         X := X + 360.0;
      end loop;
      return X;
   end Wrap180;

   function Max_Shown return Natural is
     (case Levels (Air_Traffic) is
         when Off => 0, when Low => 12, when Medium => 40, when High => 120);

   function Radius_NM return Real is
     (case Levels (Air_Traffic) is
         when Off => 0.0, when Low => 25.0, when Medium => 60.0, when High => 120.0);

   --  predicted (dead-reckoned) position of a report at time Now, without the blend offset
   procedure Predict (T : Target; Now : Time; QNH : Real; Lat, Lon, Alt_M : out Real) is
      Dt  : constant Real := Real'Min (Real (To_Duration (Now - T.Fix_Time)), 40.0);
      V   : constant Real := T.F.Gs_Kt * 0.514_444;
      Trk : constant Real := (if T.F.Has_Track then T.F.Track else T.Heading) * Ada.Numerics.Pi / 180.0;
      Vn  : constant Real := V * Cos (Trk);
      Ve  : constant Real := V * Sin (Trk);
   begin
      Lat := T.F.Lat + Vn * Dt / 111_320.0;
      Lon := T.F.Lon + Ve * Dt / (111_320.0 * Real'Max (Cos (T.F.Lat * Ada.Numerics.Pi / 180.0), 0.05));
      Alt_M := (T.F.Alt_Ft + (QNH - 1013.25) * 27.3) * 0.3048
        + (if T.F.Ground then 0.0 else T.F.Vrate_Fpm * 0.3048 / 60.0 * Real'Min (Dt, 20.0));
   end Predict;

   procedure Merge (S : Snapshot; Received : Time; QNH : Real) is
      Now : constant Time := Clock;
   begin
      for X of S.all loop
         declare
            Key : constant String := Trim (X.Hex, Ada.Strings.Both);
            Fix_T : constant Time := Received - To_Time_Span (Duration (X.Age_S));
            C : constant Target_Maps.Cursor := Targets.Find (Key);
         begin
            if Target_Maps.Has_Element (C) then
               declare
                  T : Target := Target_Maps.Element (C);
                  Old_Lat : constant Real := T.Lat;
                  Old_Lon : constant Real := T.Lon;
                  Old_Alt : constant Real := T.Alt_M;
                  N_Lat, N_Lon, N_Alt : Real;
               begin
                  if Fix_T > T.Fix_Time then
                     T.F := X;
                     T.Fix_Time := Fix_T;
                     Predict (T, Now, QNH, N_Lat, N_Lon, N_Alt);
                     --  keep showing the old position and slide onto the new track
                     T.Corr_N := (Old_Lat - N_Lat) * 111_320.0;
                     T.Corr_E := (Old_Lon - N_Lon) * 111_320.0 * Cos (N_Lat * Ada.Numerics.Pi / 180.0);
                     T.Corr_U := (if X.Ground then 0.0 else Old_Alt - N_Alt);
                     if abs T.Corr_N > 3000.0 or else abs T.Corr_E > 3000.0 or else abs T.Corr_U > 600.0 then
                        T.Corr_N := 0.0;
                        T.Corr_E := 0.0;
                        T.Corr_U := 0.0;
                     end if;
                     Targets.Replace_Element (C, T);
                  end if;
               end;
            else
               declare
                  T : Target;
               begin
                  T.F := X;
                  T.Fix_Time := Fix_T;
                  T.K := Kind_Of (X);
                  T.Tint := Tint_Of (X);
                  T.Phase := Hash01 (Key, 7) * 10.0;
                  T.Heading := (if X.Has_Track then X.Track else 0.0);
                  Predict (T, Now, QNH, T.Lat, T.Lon, T.Alt_M);
                  Targets.Insert (Key, T);
               end;
            end if;
         end;
      end loop;
   end Merge;

   type Dist_Key is record
      D : Real;
      C : Target_Maps.Cursor;
   end record;
   type Dist_Array is array (Positive range <>) of Dist_Key;
   function Less (A, B : Dist_Key) return Boolean is (A.D < B.D);
   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Dist_Key, Dist_Array, Less);

   procedure Update (Cam_Lat, Cam_Lon : Real; QNH_HPa : Real; Dt : Real) is
      Now : constant Time := Clock;
      S   : Snapshot;
      Got : Time;
   begin
      Link.Set_Request (Cam_Lat, Cam_Lon, Radius_NM, Levels (Air_Traffic) /= Off);
      if Levels (Air_Traffic) = Off then
         Targets.Clear;
         Have_Data := False;
         return;
      end if;
      Link.Take (S, Got);
      if S /= null then
         Merge (S, Got, QNH_HPa);
         Free (S);
         Have_Data := True;
      end if;

      --  drop aircraft that stopped reporting or are out of range
      declare
         Gone : array (1 .. Natural (Targets.Length)) of Target_Maps.Cursor;
         N : Natural := 0;
      begin
         for C in Targets.Iterate loop
            declare
               T : Target renames Targets.Constant_Reference (C);
            begin
               if Real (To_Duration (Now - T.Fix_Time)) > 60.0
                 or else Geo.Distance (Cam_Lat, Cam_Lon, T.Lat, T.Lon) > Radius_NM * 1852.0 * 1.3
               then
                  N := N + 1;
                  Gone (N) := C;
               end if;
            end;
         end loop;
         for I in 1 .. N loop
            Targets.Delete (Gone (I));
         end loop;
      end;

      --  move everybody
      for T of Targets loop
         declare
            Lat, Lon, Alt : Real;
            H     : Real;
            Known : Boolean;
            Decay : constant Real := Exp (-Dt / 2.5);
            V     : constant Real := T.F.Gs_Kt * 0.514_444;
            Want_H : constant Real :=
              (if T.F.Has_Track and then (not T.F.Ground or else T.F.Gs_Kt > 3.0) then T.F.Track else T.Heading);
            Turn  : constant Real := Wrap180 (Want_H - T.Heading) * Real'Min (1.0, Dt * 1.2);
            Rate  : constant Real := (if Dt > 0.0 then Turn / Dt else 0.0);    --  deg/s
            Want_Roll, Want_Pitch : Real;
         begin
            T.Corr_N := T.Corr_N * Decay;
            T.Corr_E := T.Corr_E * Decay;
            T.Corr_U := T.Corr_U * Decay;
            Predict (T, Now, QNH_HPa, Lat, Lon, Alt);
            T.Lat := Lat + T.Corr_N / 111_320.0;
            T.Lon := Lon + T.Corr_E / (111_320.0 * Real'Max (Cos (Lat * Ada.Numerics.Pi / 180.0), 0.05));
            T.Alt_M := Alt + T.Corr_U;
            T.Heading := T.Heading + Turn;
            if T.Heading < 0.0 then
               T.Heading := T.Heading + 360.0;
            elsif T.Heading >= 360.0 then
               T.Heading := T.Heading - 360.0;
            end if;
            Terrain.Height_At (T.Lat, T.Lon, H, Known);
            if T.F.Ground then
               if Known then
                  T.Alt_M := H + Gear_Height (T.K);
               end if;
               Want_Roll := 0.0;
               Want_Pitch := 0.0;
            else
               if Known then
                  T.Alt_M := Real'Max (T.Alt_M, H + Gear_Height (T.K));
               end if;
               Want_Roll := Real'Max (-30.0, Real'Min (30.0,
                              Arctan (V * Rate * Ada.Numerics.Pi / 180.0 / 9.81) * 180.0 / Ada.Numerics.Pi));
               Want_Pitch := Arctan (T.F.Vrate_Fpm * 0.3048 / 60.0, Real'Max (V, 30.0)) * 180.0 / Ada.Numerics.Pi
                 + (if T.K = Helicopter then 0.0 else 2.5);
            end if;
            T.Roll := T.Roll + (Want_Roll - T.Roll) * Real'Min (1.0, Dt * 1.5);
            T.Pitch := T.Pitch + (Want_Pitch - T.Pitch) * Real'Min (1.0, Dt * 1.0);
            declare
               AGL : constant Real := (if Known then T.Alt_M - H else 10_000.0);
            begin
               T.Gear_Down := T.F.Ground or else AGL < 600.0;
               T.Landing := (not T.F.Ground and then AGL < 3000.0) or else (T.F.Ground and then T.F.Gs_Kt > 40.0);
            end;
            T.Rotor := T.Rotor + Dt * 40.0;
            T.Dist_M := Geo.Distance (Cam_Lat, Cam_Lon, T.Lat, T.Lon);
         end;
      end loop;

      --  show the nearest ones
      declare
         A : Dist_Array (1 .. Natural (Targets.Length));
         I : Natural := 0;
      begin
         for C in Targets.Iterate loop
            I := I + 1;
            A (I) := (Targets.Constant_Reference (C).Dist_M, C);
         end loop;
         Sort (A);
         for J in A'Range loop
            Targets.Reference (A (J).C).Shown := J <= Max_Shown;
         end loop;
      end;
   end Update;

   NED_P : constant Mat3 := ((0.0, 1.0, 0.0), (1.0, 0.0, 0.0), (0.0, 0.0, -1.0));

   procedure Pose (T : Target; Pos : out Vec3; Rot : out Mat3) is
      D : constant Real := Ada.Numerics.Pi / 180.0;
   begin
      Pos := Geo.To_ECEF ((T.Lat, T.Lon, T.Alt_M));
      Rot := Transpose (Geo.ECEF_To_ENU (T.Lat, T.Lon)) * NED_P
        * To_Mat3 (From_Euler (T.Roll * D, T.Pitch * D, T.Heading * D));
   end Pose;

   procedure Init_GL is
   begin
      Traffic_Models.Init_GL;
   end Init_GL;

   procedure Draw is
   begin
      for T of Targets loop
         if T.Shown and then T.Dist_M < 60_000.0 then
            declare
               Pos : Vec3;
               Rot : Mat3;
            begin
               Pose (T, Pos, Rot);
               Traffic_Models.Draw (T.K, Pos, Rot, T.Tint, T.Gear_Down, T.Rotor);
            end;
         end if;
      end loop;
   end Draw;

   procedure Draw_Lights is
      F : Render_Ctx.Frame_State renames Render_Ctx.Frame;
      Begun : Boolean := False;
   begin
      for T of Targets loop
         T.On_Screen := False;
         if T.Shown then
            declare
               Pos : Vec3;
               Rot : Mat3;
               W   : Vec3;
               M   : Mat4 renames F.VP;
               Cx, Cy, Cw : Float;
            begin
               Pose (T, Pos, Rot);
               if not Begun then
                  Scenery.Begin_Lights (Render_Ctx.Model (Pos, Rot));
                  Begun := True;
               end if;
               Traffic_Models.Draw_Lights (T.K, Pos, Rot, T.Phase, T.Landing, not T.F.Ground);
               --  screen position for the label
               W := F.ECEF_To_Cam_ENU * (Pos - F.Cam_ECEF);
               Cx := M (0) * Float (W.X) + M (4) * Float (W.Y) + M (8) * Float (W.Z) + M (12);
               Cy := M (1) * Float (W.X) + M (5) * Float (W.Y) + M (9) * Float (W.Z) + M (13);
               Cw := M (3) * Float (W.X) + M (7) * Float (W.Y) + M (11) * Float (W.Z) + M (15);
               if Cw > 0.1 then
                  T.Sx := (Real (Cx / Cw) * 0.5 + 0.5) * Real (F.Width);
                  T.Sy := (0.5 - Real (Cy / Cw) * 0.5) * Real (F.Height);
                  T.On_Screen := abs (Cx / Cw) < 1.1 and then abs (Cy / Cw) < 1.1;
               end if;
            end;
         end if;
      end loop;
      if Begun then
         Scenery.End_Lights;
      end if;
   end Draw_Lights;

   procedure For_Each (Handle : not null access procedure (T : Target_Info; Callsign, Type_Code : String)) is
   begin
      for T of Targets loop
         if T.Shown then
            Handle ((Lat => T.Lat, Lon => T.Lon, Alt_Ft => T.Alt_M / 0.3048, Track_Deg => T.Heading,
                     Gs_Kt => T.F.Gs_Kt, On_Ground => T.F.Ground, On_Screen => T.On_Screen,
                     Sx => T.Sx, Sy => T.Sy, Dist_M => T.Dist_M),
                    Trim (T.F.Callsign, Ada.Strings.Both), Trim (T.F.Type_Code, Ada.Strings.Both));
         end if;
      end loop;
   end For_Each;

   function Status return String is
      N : Natural := 0;
   begin
      if Levels (Air_Traffic) = Off then
         return "";
      end if;
      for T of Targets loop
         if T.Shown then
            N := N + 1;
         end if;
      end loop;
      if Link.Failed and then not Have_Data then
         return "Traffic: no connection";
      elsif not Have_Data then
         return "Traffic: waiting for data";
      end if;
      return "Traffic:" & N'Image & " aircraft" & (if Link.Failed then " (connection lost)" else "");
   end Status;
   function Settled return Boolean is
     (Levels (Air_Traffic) = Off or else Have_Data or else Link.Failed);

end Traffic;
