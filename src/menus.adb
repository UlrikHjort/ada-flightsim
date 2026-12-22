-- ***************************************************************************
--                       Ada Flight Simulator - Menus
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

with Ada.Calendar;             use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;  use Ada.Calendar.Time_Zones;
with Ada.Strings.Fixed;        use Ada.Strings.Fixed;
with Ada.Strings.Unbounded;    use Ada.Strings.Unbounded;
with Ada.Characters.Handling;
with Ada.Numerics.Long_Elementary_Functions; use Ada.Numerics.Long_Elementary_Functions;
with GNAT.OS_Lib;
with Activity;
with Ada.Text_IO;
with Ada.Directories;
with Glib;                     use Glib;
with Glib.Main;
with Cairo;                    use Cairo;
with Gtk.Main;
with Gtk.Box;                  use Gtk.Box;
with Gtk.Button;               use Gtk.Button;
with Gtk.Combo_Box;
with Gtk.GRange;
with Gtk.Calendar;             use Gtk.Calendar;
with Gtk.Check_Button;         use Gtk.Check_Button;
with Gtk.Combo_Box_Text;       use Gtk.Combo_Box_Text;
with Gtk.Dialog;               use Gtk.Dialog;
with Gtk.Drawing_Area;         use Gtk.Drawing_Area;
with Gtk.Enums;                use Gtk.Enums;
with Gtk.GEntry;               use Gtk.GEntry;
with Gtk.Grid;                 use Gtk.Grid;
with Gtk.Label;                use Gtk.Label;
with Gtk.Menu;                 use Gtk.Menu;
with Gtk.Menu_Item;            use Gtk.Menu_Item;
with Gtk.Message_Dialog;       use Gtk.Message_Dialog;
with Gtk.Scale;                use Gtk.Scale;
with Gtk.Separator_Menu_Item;  use Gtk.Separator_Menu_Item;
with Gtk.Spin_Button;          use Gtk.Spin_Button;
with Gtk.Toggle_Button;        use Gtk.Toggle_Button;
with Gtk.Widget;               use Gtk.Widget;
with Gtk.Window;               use Gtk.Window;
with Gtk.Menu_Bar;             use Gtk.Menu_Bar;
with Gtk.Scrolled_Window;      use Gtk.Scrolled_Window;
with Gtk.Text_View;            use Gtk.Text_View;
with Logbook;
with Heli_Missions;
with Landing_Challenge;
with Pango.Font;
with Math3D;                   use Math3D;
with Sim;
with Sky;
with Weather;
with Airports;
with Atc_Flight;
with Failures;  use type Failures.Trigger;
with Geo;
with Joystick;
with Sound;
with Voice;
with Capture;
with Nav; use type Nav.Station_Kind;

package body Menus is

   Main_Win : Gtk_Window;

   ------------------------------------------------------------------
   --  helpers
   ------------------------------------------------------------------
   function Img (N : Integer; W : Natural := 0) return String is
      S : constant String := Trim (Integer'Image (abs N), Ada.Strings.Left);
   begin
      return (if N < 0 then "-" else "") & (if S'Length < W then (W - S'Length) * '0' & S else S);
   end Img;

   function New_Dialog (Title : String) return Gtk_Dialog is
      D : Gtk_Dialog;
   begin
      Gtk_New (D, Title, Main_Win, Modal + Destroy_With_Parent);
      D.Set_Border_Width (10);
      return D;
   end New_Dialog;

   function Label (Text : String; Markup : Boolean := False) return Gtk_Label is
      L : Gtk_Label;
   begin
      Gtk_New (L);
      if Markup then
         L.Set_Markup (Text);
      else
         L.Set_Text (Text);
      end if;
      L.Set_Halign (Align_Start);
      return L;
   end Label;

   procedure Message (Text : String) is
      M : Gtk_Message_Dialog;
      R : Gtk_Response_Type;
      pragma Unreferenced (R);
   begin
      Gtk_New (M, Main_Win, Modal, Message_Info, Buttons_Ok, Text);
      Sim.Dialogs_Open := Sim.Dialogs_Open + 1;
      R := M.Run;
      Sim.Dialogs_Open := Sim.Dialogs_Open - 1;
      M.Destroy;
   end Message;

   --  run a dialog with the simulation paused
   function Run_Paused (D : Gtk_Dialog) return Gtk_Response_Type is
      R : Gtk_Response_Type;
   begin
      Sim.Dialogs_Open := Sim.Dialogs_Open + 1;
      D.Show_All;
      R := D.Run;
      Sim.Dialogs_Open := Sim.Dialogs_Open - 1;
      return R;
   end Run_Paused;

   ------------------------------------------------------------------
   --  Date & time
   ------------------------------------------------------------------
   Epoch : constant Time := Ada.Calendar.Formatting.Time_Of (2000, 1, 1, 12, 0, 0, 0.0, Time_Zone => 0);

   Date_Cal : Gtk_Calendar;
   Hour_Sp, Min_Sp : Gtk_Spin_Button;
   Zone_Cb, Rate_Cb : Gtk_Combo_Box_Text;

   function Zone_Offset (T : Time) return Time_Offset is
     (if Zone_Cb.Get_Active = 0 then 0 else UTC_Time_Offset (T));

   procedure Show_Time (J2000 : Real) is
      T : constant Time := Epoch + Duration (J2000);
      Y : Year_Number; Mo : Month_Number; D : Day_Number;
      H : Ada.Calendar.Formatting.Hour_Number; Mi : Ada.Calendar.Formatting.Minute_Number;
      S : Ada.Calendar.Formatting.Second_Number; Ss : Ada.Calendar.Formatting.Second_Duration;
   begin
      Ada.Calendar.Formatting.Split (T, Y, Mo, D, H, Mi, S, Ss, Time_Zone => Zone_Offset (T));
      Date_Cal.Select_Month (Guint (Mo - 1), Guint (Y));
      Date_Cal.Select_Day (Guint (D));
      Hour_Sp.Set_Value (Gdouble (H));
      Min_Sp.Set_Value (Gdouble (Mi));
   end Show_Time;

   function Read_Time return Real is
      Y, Mo, D : Guint;
      T : Time;
   begin
      Date_Cal.Get_Date (Y, Mo, D);
      T := Ada.Calendar.Formatting.Time_Of
        (Year_Number (Y), Month_Number (Mo + 1), Day_Number (D),
         Ada.Calendar.Formatting.Hour_Number (Hour_Sp.Get_Value_As_Int),
         Ada.Calendar.Formatting.Minute_Number (Min_Sp.Get_Value_As_Int), 0, 0.0, Time_Zone => 0);
      if Zone_Cb.Get_Active /= 0 then
         T := T - Duration (UTC_Time_Offset (T)) * 60.0;
      end if;
      return Real (T - Epoch);
   end Read_Time;

   --  Find a sun event on the selected day at the aircraft position
   type Sun_Event is (Sunrise, Noon, Sunset, Midnight);

   procedure Set_Sun_Event (E : Sun_Event) is
      Y, Mo, D : Guint;
      Day0 : Real;
      Best_T : Real := 0.0;
      Best_V : Real := (if E = Midnight then Real'Last else Real'First);
      Found : Boolean := False;
      Prev : Real := 0.0;
      function Elev (T : Real) return Real is
        (Sky.Sun_ENU (Sim.Plane.Lat, Sim.Plane.Lon, T).Z);
      H0 : constant Real := Sin (-0.833 * Deg);
   begin
      Date_Cal.Get_Date (Y, Mo, D);
      --  start the search at local solar midnight so events fall on the selected day
      Day0 := Real (Ada.Calendar.Formatting.Time_Of (Year_Number (Y), Month_Number (Mo + 1), Day_Number (D),
                                                     0, 0, 0, 0.0, Time_Zone => 0) - Epoch)
        - Sim.Plane.Lon / 15.0 * 3600.0;
      Prev := Elev (Day0);
      for K in 1 .. 24 * 60 loop
         declare
            T : constant Real := Day0 + Real (K) * 60.0;
            V : constant Real := Elev (T);
         begin
            case E is
               when Sunrise =>
                  if not Found and then Prev < H0 and then V >= H0 then
                     Best_T := T; Found := True;
                  end if;
               when Sunset =>
                  if not Found and then Prev > H0 and then V <= H0 then
                     Best_T := T; Found := True;
                  end if;
               when Noon =>
                  if V > Best_V then Best_V := V; Best_T := T; Found := True; end if;
               when Midnight =>
                  if V < Best_V then Best_V := V; Best_T := T; Found := True; end if;
            end case;
            Prev := V;
         end;
      end loop;
      if Found then
         Show_Time (Best_T);
      else
         Message ("The sun does not " & (if E = Sunrise then "rise" else "set") & " on that day here.");
      end if;
   end Set_Sun_Event;

   procedure Btn_Now (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Show_Time (Sky.Now_J2000);
   end Btn_Now;
   procedure Btn_Sunrise (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Set_Sun_Event (Sunrise);
   end Btn_Sunrise;
   procedure Btn_Noon (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Set_Sun_Event (Noon);
   end Btn_Noon;
   procedure Btn_Sunset (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Set_Sun_Event (Sunset);
   end Btn_Sunset;
   procedure Btn_Night (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Set_Sun_Event (Midnight);
   end Btn_Night;

   Shown_J2000 : Real := 0.0;
   procedure Zone_Changed (C : access Gtk.Combo_Box.Gtk_Combo_Box_Record'Class) is
      pragma Unreferenced (C);
   begin
      Show_Time (Shown_J2000);
   end Zone_Changed;

   Use_Real_Response : constant Gtk_Response_Type := 1;
   Rates : constant array (0 .. 4) of Real := (1.0, 10.0, 60.0, 300.0, 1800.0);

   procedure Date_Time_Dialog is
      D    : constant Gtk_Dialog := New_Dialog ("Date and time");
      G    : Gtk_Grid;
      Hb   : Gtk_Box;
      B    : Gtk_Button;
      W    : Gtk_Widget;
      R    : Gtk_Response_Type;
      pragma Unreferenced (W);
   begin
      Gtk_New (G);
      G.Set_Row_Spacing (6);
      G.Set_Column_Spacing (8);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);

      Gtk_New (Date_Cal);
      G.Attach (Date_Cal, 0, 0, 4, 1);
      G.Attach (Label ("Time (hh:mm)"), 0, 1);
      Gtk_New (Hour_Sp, 0.0, 23.0, 1.0);
      Gtk_New (Min_Sp, 0.0, 59.0, 1.0);
      Hour_Sp.Set_Wrap (True);
      Min_Sp.Set_Wrap (True);
      G.Attach (Hour_Sp, 1, 1);
      G.Attach (Min_Sp, 2, 1);
      Gtk_New (Zone_Cb);
      Zone_Cb.Append_Text ("UTC");
      Zone_Cb.Append_Text ("Local (computer time zone)");
      Zone_Cb.Set_Active (1);
      G.Attach (Zone_Cb, 3, 1);

      G.Attach (Label ("Set to"), 0, 2);
      Gtk_New_Hbox (Hb, Homogeneous => True, Spacing => 4);
      Gtk_New (B, "Now");     B.On_Clicked (Btn_Now'Access);     Hb.Pack_Start (B);
      Gtk_New (B, "Sunrise"); B.On_Clicked (Btn_Sunrise'Access); Hb.Pack_Start (B);
      Gtk_New (B, "Noon");    B.On_Clicked (Btn_Noon'Access);    Hb.Pack_Start (B);
      Gtk_New (B, "Sunset");  B.On_Clicked (Btn_Sunset'Access);  Hb.Pack_Start (B);
      Gtk_New (B, "Night");   B.On_Clicked (Btn_Night'Access);   Hb.Pack_Start (B);
      G.Attach (Hb, 1, 2, 3, 1);
      G.Attach (Label ("<small>Sun times are for the aircraft's position.</small>", True), 1, 3, 3, 1);

      G.Attach (Label ("Time passes"), 0, 4);
      Gtk_New (Rate_Cb);
      Rate_Cb.Append_Text ("normally (1x)");
      Rate_Cb.Append_Text ("10x faster");
      Rate_Cb.Append_Text ("60x faster (1 hour per minute)");
      Rate_Cb.Append_Text ("300x faster");
      Rate_Cb.Append_Text ("1800x faster (1 day in 48 s)");
      Rate_Cb.Set_Active (0);
      for K in Rates'Range loop
         if Sim.Clock_Rate = Rates (K) then
            Rate_Cb.Set_Active (Gint (K));
         end if;
      end loop;
      G.Attach (Rate_Cb, 1, 4, 3, 1);

      G.Attach (Label ("<small>Live weather (METAR) stays current regardless of the date chosen.</small>", True),
                0, 5, 4, 1);

      Shown_J2000 := Sim.Clock_J2000;
      Show_Time (Shown_J2000);
      Zone_Cb.On_Changed (Zone_Changed'Access);

      W := D.Add_Button ("Use real time", Use_Real_Response);
      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Apply", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK then
         Sim.Set_Clock (Read_Time);
         Sim.Clock_Rate := Rates (Integer (Rate_Cb.Get_Active));
      elsif R = Use_Real_Response then
         Sim.Use_Real_Clock;
      end if;
      D.Destroy;
   end Date_Time_Dialog;

   ------------------------------------------------------------------
   --  Weather
   ------------------------------------------------------------------
   Wx_Mode    : Gtk_Combo_Box_Text;
   Wx_Station : Gtk_Entry;
   Wx_Metar   : Gtk_Entry;
   Wx_Example : Gtk_Combo_Box_Text;

   type Example is record
      Name, Metar : Unbounded_String;
   end record;
   function E (N, M : String) return Example is (To_Unbounded_String (N), To_Unbounded_String (M));
   Examples : constant array (1 .. 7) of Example :=
     (E ("Clear and calm (CAVOK)", "XXXX 241200Z 00000KT CAVOK 15/05 Q1020"),
      E ("Fair weather cumulus", "XXXX 241200Z 24008KT 9999 FEW035 SCT050 18/08 Q1015"),
      E ("Low overcast, drizzle", "XXXX 241200Z 20012KT 4000 -DZ BR OVC006 08/07 Q1003"),
      E ("Fog (CAT II)", "XXXX 240600Z 00000KT 0300 FG VV001 02/02 Q1028"),
      E ("Gusty crosswind", "XXXX 241200Z 30025G40KT 9999 SCT030 10/02 Q0998"),
      E ("Thunderstorm", "XXXX 241600Z 22018G35KT 3000 +TSRA BKN015CB OVC060 22/19 Q1006"),
      E ("Snow showers", "XXXX 240900Z 04015KT 2500 SHSN BKN012 OVC025 M02/M04 Q1012"));

   procedure Example_Chosen (C : access Gtk.Combo_Box.Gtk_Combo_Box_Record'Class) is
      K : constant Gint := C.Get_Active;
   begin
      if K >= 1 then
         Wx_Metar.Set_Text (To_String (Examples (Integer (K)).Metar));
         Wx_Mode.Set_Active (2);
      end if;
   end Example_Chosen;

   ------------------------------------------------------------------
   --  Traffic and activity levels
   ------------------------------------------------------------------
   procedure Activity_Dialog is
      D  : constant Gtk_Dialog := New_Dialog ("Traffic and activity");
      G  : Gtk_Grid;
      Cb : array (Activity.Category) of Gtk_Combo_Box_Text;
      Lb : Gtk_Check_Button;
      W  : Gtk_Widget;
      R  : Gtk_Response_Type;
      Row : Gint := 0;
      pragma Unreferenced (W);
   begin
      Gtk_New (G);
      G.Set_Row_Spacing (6);
      G.Set_Column_Spacing (12);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);
      for C in Activity.Category loop
         G.Attach (Label (Activity.Title (C)), 0, Row);
         Gtk_New (Cb (C));
         for L in Activity.Level loop
            Cb (C).Append_Text (Ada.Characters.Handling.To_Lower (Activity.Level'Image (L)));
         end loop;
         Cb (C).Set_Active (Gint (Activity.Level'Pos (Activity.Levels (C))));
         G.Attach (Cb (C), 1, Row);
         Row := Row + 1;
      end loop;
      Gtk_New (Lb, "Show callsign labels next to live traffic");
      Lb.Set_Active (Activity.Show_Labels);
      G.Attach (Lb, 0, Row, 2, 1);
      G.Attach (Label ("<small>Live traffic is real-time ADS-B data from adsb.lol (needs internet): it shows what"
                       & ASCII.LF & "is flying right now, whatever date and time the simulator is set to."
                       & ASCII.LF & "Low, medium and high show aircraft within 25, 60 and 120 nm."
                       & ASCII.LF & "Airport details: low = rotating beacons and PAPI lights; medium adds approach"
                       & ASCII.LF & "lights with sequenced flashers and wind socks; high adds clouds reflected in water.</small>",
                       True),
                0, Row + 1, 2, 1);

      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("OK", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK then
         for C in Activity.Category loop
            if Cb (C).Get_Active >= 0 then
               Activity.Levels (C) := Activity.Level'Val (Integer (Cb (C).Get_Active));
            end if;
         end loop;
         Activity.Show_Labels := Lb.Get_Active;
         Activity.Save;
      end if;
      D.Destroy;
   end Activity_Dialog;

   procedure Weather_Dialog is
      D  : constant Gtk_Dialog := New_Dialog ("Weather");
      G  : Gtk_Grid;
      W  : Gtk_Widget;
      R  : Gtk_Response_Type;
      C  : constant Weather.Conditions := Weather.Current;
      pragma Unreferenced (W);
   begin
      Gtk_New (G);
      G.Set_Row_Spacing (6);
      G.Set_Column_Spacing (8);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);

      G.Attach (Label ("<b>Current METAR</b>", True), 0, 0, 2, 1);
      declare
         L : constant Gtk_Label := Label (To_String (C.Raw_Metar));
      begin
         L.Set_Selectable (True);
         L.Set_Line_Wrap (True);
         G.Attach (L, 0, 1, 2, 1);
      end;
      if Length (C.Raw_Taf) > 0 then
         G.Attach (Label ("<b>TAF</b>", True), 0, 2, 2, 1);
         declare
            L : constant Gtk_Label := Label (To_String (C.Raw_Taf));
         begin
            L.Set_Selectable (True);
            L.Set_Line_Wrap (True);
            L.Set_Max_Width_Chars (90);
            G.Attach (L, 0, 3, 2, 1);
         end;
      end if;

      G.Attach (Label ("Weather source"), 0, 4);
      Gtk_New (Wx_Mode);
      Wx_Mode.Append_Text ("Live: nearest reporting station");
      Wx_Mode.Append_Text ("Live: this station");
      Wx_Mode.Append_Text ("Custom METAR (fixed)");
      Wx_Mode.Set_Active
        (if Weather.Fixed_Metar /= "" then 2 elsif Weather.Forced_Station /= "" then 1 else 0);
      G.Attach (Wx_Mode, 1, 4);

      G.Attach (Label ("Station (ICAO)"), 0, 5);
      Gtk_New (Wx_Station);
      Wx_Station.Set_Text (if Weather.Forced_Station /= "" then Weather.Forced_Station else To_String (C.Station));
      Wx_Station.Set_Width_Chars (6);
      G.Attach (Wx_Station, 1, 5);

      G.Attach (Label ("Custom METAR"), 0, 6);
      Gtk_New (Wx_Metar);
      Wx_Metar.Set_Text (if Weather.Fixed_Metar /= "" then Weather.Fixed_Metar else To_String (C.Raw_Metar));
      Wx_Metar.Set_Width_Chars (70);
      G.Attach (Wx_Metar, 1, 6);

      G.Attach (Label ("Examples"), 0, 7);
      Gtk_New (Wx_Example);
      Wx_Example.Append_Text ("(choose an example to fill in the custom METAR)");
      for X of Examples loop
         Wx_Example.Append_Text (To_String (X.Name));
      end loop;
      Wx_Example.Set_Active (0);
      Wx_Example.On_Changed (Example_Chosen'Access);
      G.Attach (Wx_Example, 1, 7);

      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Apply", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK then
         case Wx_Mode.Get_Active is
            when 0 =>
               Weather.Set_Fixed_Metar ("");
               Weather.Set_Station ("");
            when 1 =>
               Weather.Set_Fixed_Metar ("");
               Weather.Set_Station (Wx_Station.Get_Text);
            when others =>
               Weather.Set_Fixed_Metar (Wx_Metar.Get_Text);
         end case;
         Weather.Refresh_Now;
      end if;
      D.Destroy;
   end Weather_Dialog;

   ------------------------------------------------------------------
   --  Location
   ------------------------------------------------------------------
   Loc_Icao  : Gtk_Entry;
   Loc_Name  : Gtk_Label;
   Loc_Rwy   : Gtk_Combo_Box_Text;
   Loc_Air   : Gtk_Spin_Button;

   procedure Fill_Runways is
      Id  : constant String := Ada.Characters.Handling.To_Upper (Trim (Loc_Icao.Get_Text, Ada.Strings.Both));
      Idx : constant Natural := Airports.Find (Id);
      Selected : Natural := 0;
   begin
      Loc_Rwy.Remove_All;
      Loc_Rwy.Append_Text ("best into the wind");
      if Idx = 0 then
         Loc_Name.Set_Text ("(unknown airport)");
      else
         declare
            A : constant Airports.Airport := Airports.All_Airports (Idx);
         begin
            Loc_Name.Set_Text (To_String (A.Name) & ", " & To_String (A.City) & " (" & To_String (A.Country) & ")"
                               & (if A.First_Rwy = 0 then "  - no runway data" else ""));
            if A.First_Rwy /= 0 then
               declare
                  Info_S : constant String := To_String (Sim.Start_Info);
                  --  the airport we are at: we know its wind, and preselect its current runway
                  Here : constant Boolean := Info_S'Length > Id'Length
                    and then Info_S (Info_S'First .. Info_S'First + Id'Length) = Id & " ";
                  Cur_Rwy : constant String :=
                    (if Here and then Index (Info_S, "runway ") > 0
                     then Info_S (Index (Info_S, "runway ") + 7 .. Info_S'Last) else "");
                  N : Natural := 0;
                  procedure Add (E : Airports.Runway_End; Rw : Airports.Runway) is
                     Hdg : constant Integer := Integer (E.Heading) mod 360;
                     Head_Kt : constant Integer :=
                       Integer (Sim.Wx.Wind_Kt * Cos ((Sim.Wx.Wind_From - E.Heading) * Ada.Numerics.Pi / 180.0));
                     Wind : constant String :=
                       (if not Here or else Sim.Wx.Wind_Kt < 1.0 then ""
                        elsif Head_Kt >= 0 then ", headwind" & Head_Kt'Image & " kt"
                        else ", TAILWIND" & Integer'Image (-Head_Kt) & " kt");
                  begin
                     Loc_Rwy.Append_Text (To_String (E.Ident) & "  heading " & (if Hdg < 10 then "00" elsif Hdg < 100 then "0" else "")
                                          & Img (Hdg) & "°  (" & Img (Integer (Rw.Length_M)) & " m, "
                                          & To_String (Rw.Surface) & Wind & ")");
                     N := N + 1;
                     if To_String (E.Ident) = Cur_Rwy then
                        Selected := N;
                     end if;
                  end Add;
               begin
                  for R in A.First_Rwy .. A.Last_Rwy loop
                     Add (Airports.All_Runways (R).Le, Airports.All_Runways (R));
                     Add (Airports.All_Runways (R).He, Airports.All_Runways (R));
                  end loop;
               end;
            end if;
         end;
      end if;
      Loc_Rwy.Set_Active (Gint (Selected));
   end Fill_Runways;

   procedure Lookup_Clicked (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Fill_Runways;
   end Lookup_Clicked;

   procedure Icao_Activate (E : access Gtk_Entry_Record'Class) is
      pragma Unreferenced (E);
   begin
      Fill_Runways;
   end Icao_Activate;

   procedure Location_Dialog is
      D  : constant Gtk_Dialog := New_Dialog ("Location");
      G  : Gtk_Grid;
      B  : Gtk_Button;
      W  : Gtk_Widget;
      R  : Gtk_Response_Type;
      pragma Unreferenced (W);
   begin
      Gtk_New (G);
      G.Set_Row_Spacing (6);
      G.Set_Column_Spacing (8);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);

      G.Attach (Label ("Airport (ICAO)"), 0, 0);
      Gtk_New (Loc_Icao);
      Loc_Icao.Set_Width_Chars (8);
      Loc_Icao.Set_Text (Head (To_String (Sim.Start_Info), Index (To_String (Sim.Start_Info) & " ", " ") - 1));
      Loc_Icao.On_Activate (Icao_Activate'Access);
      G.Attach (Loc_Icao, 1, 0);
      Gtk_New (B, "Look up");
      B.On_Clicked (Lookup_Clicked'Access);
      G.Attach (B, 2, 0);
      Gtk_New (Loc_Name);
      Loc_Name.Set_Halign (Align_Start);
      G.Attach (Loc_Name, 0, 1, 3, 1);
      G.Attach (Label ("Runway"), 0, 2);
      Gtk_New (Loc_Rwy);
      G.Attach (Loc_Rwy, 1, 2, 2, 1);
      G.Attach (Label ("Start airborne (ft above runway, 0 = on the runway)"), 0, 3, 2, 1);
      Gtk_New (Loc_Air, 0.0, 15_000.0, 100.0);
      Loc_Air.Set_Value (0.0);
      G.Attach (Loc_Air, 2, 3);
      G.Attach (Label ("<small>Airborne starts are 3 km before the threshold, on the extended centre line."
                       & ASCII.LF & "Scenery for a new area downloads automatically (first visit takes a while).</small>",
                       True), 0, 4, 3, 1);
      Fill_Runways;

      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Go", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK then
         declare
            Choice : constant String := Loc_Rwy.Get_Active_Text;
            Rwy    : constant String :=
              (if Loc_Rwy.Get_Active <= 0 then "" else Choice (Choice'First .. Index (Choice, " ") - 1));
            Err    : constant String := Sim.Relocate
              (Ada.Characters.Handling.To_Upper (Trim (Loc_Icao.Get_Text, Ada.Strings.Both)), Rwy,
               Real (Loc_Air.Get_Value));
         begin
            if Err /= "" then
               Message (Err);
            end if;
         end;
      end if;
      D.Destroy;
   end Location_Dialog;

   ------------------------------------------------------------------
   --  Joystick calibration
   ------------------------------------------------------------------
   Jc_Area   : Gtk_Drawing_Area;
   Jc_Cal_Btn : Gtk_Button;
   Jc_Info   : Gtk_Label;
   Jc_Rev    : array (Joystick.Axis_Id) of Gtk_Check_Button;
   Jc_Dead, Jc_Expo : Gtk_Scale;
   Jc_Timer  : Glib.Main.G_Source_Id := 0;

   Axis_Names : constant array (Joystick.Axis_Id) of Unbounded_String :=
     (To_Unbounded_String ("Roll (stick left/right)"), To_Unbounded_String ("Pitch (stick fwd/back)"),
      To_Unbounded_String ("Yaw (twist)"), To_Unbounded_String ("Throttle lever"));

   function Jc_Tick return Boolean is
   begin
      Jc_Area.Queue_Draw;
      if Joystick.Calibrating then
         Jc_Cal_Btn.Set_Label ("Finish calibration (stick centred)");
      else
         Jc_Cal_Btn.Set_Label ("Start calibration");
      end if;
      return True;
   end Jc_Tick;

   function Jc_Draw (W : access Gtk_Widget_Record'Class; Cr : Cairo_Context) return Boolean is
      Width : constant Gdouble := Gdouble (W.Get_Allocated_Width);
      Bx    : constant Gdouble := 190.0;
      Bw    : constant Gdouble := Width - Bx - 20.0;
      Y     : Gdouble := 10.0;
      function X_Of (Raw : Integer) return Gdouble is (Bx + Bw * Gdouble (Raw + 32768) / 65535.0);
   begin
      Set_Source_Rgb (Cr, 0.12, 0.12, 0.13);
      Paint (Cr);
      Select_Font_Face (Cr, "Sans", Cairo_Font_Slant_Normal, Cairo_Font_Weight_Normal);
      Set_Font_Size (Cr, 12.0);
      if not Joystick.Connected then
         Set_Source_Rgb (Cr, 1.0, 0.6, 0.3);
         Move_To (Cr, 10.0, 30.0);
         Show_Text (Cr, "No joystick connected.");
         return True;
      end if;
      for A in Joystick.Axis_Id loop
         declare
            use Joystick;
            C : constant Axis_Cal := Cal (A);
            V : constant Long_Float := Value (A);
         begin
            Set_Source_Rgb (Cr, 0.9, 0.9, 0.9);
            Move_To (Cr, 10.0, Y + 13.0);
            Show_Text (Cr, To_String (Axis_Names (A)) & (if Present (A) then "" else "  (n/a)"));
            --  raw bar with calibrated range
            Set_Source_Rgb (Cr, 0.05, 0.05, 0.05);
            Rectangle (Cr, Bx, Y, Bw, 16.0);
            Cairo.Fill (Cr);
            Set_Source_Rgb (Cr, 0.25, 0.35, 0.5);
            Rectangle (Cr, X_Of (C.Min), Y, X_Of (C.Max) - X_Of (C.Min), 16.0);
            Cairo.Fill (Cr);
            if A /= Throttle_Axis then
               Set_Source_Rgb (Cr, 0.8, 0.8, 0.3);
               Rectangle (Cr, X_Of (C.Center) - 1.0, Y, 2.0, 16.0);
               Cairo.Fill (Cr);
            end if;
            Set_Source_Rgb (Cr, 1.0, 1.0, 1.0);
            Rectangle (Cr, X_Of (Raw (A)) - 2.0, Y - 2.0, 4.0, 20.0);
            Cairo.Fill (Cr);
            Move_To (Cr, Bx + Bw - 60.0, Y + 13.0);
            Set_Source_Rgb (Cr, 0.7, 0.7, 0.7);
            Show_Text (Cr, "raw" & Integer'Image (Raw (A)));
            --  output bar
            Y := Y + 22.0;
            Set_Source_Rgb (Cr, 0.6, 0.6, 0.6);
            Move_To (Cr, 24.0, Y + 12.0);
            Show_Text (Cr, "output");
            Set_Source_Rgb (Cr, 0.05, 0.05, 0.05);
            Rectangle (Cr, Bx, Y, Bw, 12.0);
            Cairo.Fill (Cr);
            Set_Source_Rgb (Cr, 0.2, 0.8, 0.3);
            if A = Throttle_Axis then
               Rectangle (Cr, Bx, Y, Bw * Gdouble (V), 12.0);
            else
               Rectangle (Cr, Bx + Bw / 2.0, Y, Bw / 2.0 * Gdouble (V), 12.0);
            end if;
            Cairo.Fill (Cr);
            Move_To (Cr, Bx + Bw + 4.0 - 4.0, Y + 11.0);
            Y := Y + 30.0;
         end;
      end loop;
      --  buttons and hat
      Set_Source_Rgb (Cr, 0.9, 0.9, 0.9);
      Move_To (Cr, 10.0, Y + 12.0);
      Show_Text (Cr, "Buttons");
      for B in 0 .. Integer'Min (Joystick.Button_Count, 16) - 1 loop
         if Joystick.Button (B) then
            Set_Source_Rgb (Cr, 0.2, 0.9, 0.3);
         else
            Set_Source_Rgb (Cr, 0.3, 0.3, 0.3);
         end if;
         Arc (Cr, Bx + 10.0 + Gdouble (B) * 26.0, Y + 8.0, 9.0, 0.0, 6.2832);
         Cairo.Fill (Cr);
         Set_Source_Rgb (Cr, 0.0, 0.0, 0.0);
         Move_To (Cr, Bx + 6.0 + Gdouble (B) * 26.0 - (if B >= 9 then 3.0 else 0.0), Y + 12.0);
         Show_Text (Cr, Img (B + 1));
      end loop;
      Set_Source_Rgb (Cr, 0.9, 0.9, 0.9);
      Move_To (Cr, Bx + 10.0 + Gdouble (Joystick.Button_Count) * 26.0 + 20.0, Y + 12.0);
      Show_Text (Cr, "Hat " & Img (Joystick.Hat_X) & "," & Img (Joystick.Hat_Y));
      return True;
   end Jc_Draw;

   procedure Jc_Cal_Clicked (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      if Joystick.Calibrating then
         Joystick.Finish_Calibration;
         Jc_Info.Set_Text ("Calibration recorded. Check the output bars, then Save.");
      else
         Joystick.Start_Calibration;
         Jc_Info.Set_Text ("Move the stick to all corners, twist fully both ways and move the throttle"
                           & ASCII.LF & "from end to end. Then let the stick centre and press Finish.");
      end if;
   end Jc_Cal_Clicked;

   procedure Jc_Reset_Clicked (B : access Gtk_Button_Record'Class) is
      pragma Unreferenced (B);
   begin
      Joystick.Reset_Calibration;
      for A in Joystick.Axis_Id loop
         Jc_Rev (A).Set_Active (Joystick.Cal (A).Invert);
      end loop;
      Jc_Dead.Set_Value (Gdouble (Joystick.Deadzone * 100.0));
      Jc_Expo.Set_Value (Gdouble (Joystick.Expo * 100.0));
   end Jc_Reset_Clicked;

   procedure Jc_Rev_Toggled (T : access Gtk_Toggle_Button_Record'Class) is
      pragma Unreferenced (T);
   begin
      for A in Joystick.Axis_Id loop
         Joystick.Cal (A).Invert := Jc_Rev (A).Get_Active;
      end loop;
   end Jc_Rev_Toggled;

   procedure Jc_Scale_Changed (R : access Gtk.GRange.Gtk_Range_Record'Class) is
      pragma Unreferenced (R);
   begin
      Joystick.Deadzone := Long_Float (Jc_Dead.Get_Value) / 100.0;
      Joystick.Expo := Long_Float (Jc_Expo.Get_Value) / 100.0;
   end Jc_Scale_Changed;

   procedure Joystick_Dialog is
      D  : constant Gtk_Dialog := New_Dialog ("Joystick calibration");
      Vb : constant Gtk_Box := D.Get_Content_Area;
      G  : Gtk_Grid;
      B  : Gtk_Button;
      W  : Gtk_Widget;
      R  : Gtk_Response_Type;
      Saved_Cal : constant Joystick.Cal_Array := Joystick.Cal;
      Saved_Dz  : constant Long_Float := Joystick.Deadzone;
      Saved_Ex  : constant Long_Float := Joystick.Expo;
      pragma Unreferenced (W);
   begin
      Vb.Pack_Start (Label ("<b>" & (if Joystick.Connected then Joystick.Name else "No joystick") & "</b>", True),
                     False, False, 2);
      Gtk_New (Jc_Area);
      Jc_Area.Set_Size_Request (620, 285);
      Jc_Area.On_Draw (Jc_Draw'Access);
      Vb.Pack_Start (Jc_Area, True, True, 4);

      Gtk_New (Jc_Info, "Press Start calibration and follow the instructions.");
      Jc_Info.Set_Halign (Align_Start);
      Vb.Pack_Start (Jc_Info, False, False, 4);

      Gtk_New (G);
      G.Set_Row_Spacing (4);
      G.Set_Column_Spacing (12);
      Vb.Pack_Start (G, False, False, 4);
      Gtk_New (Jc_Cal_Btn, "Start calibration");
      Jc_Cal_Btn.On_Clicked (Jc_Cal_Clicked'Access);
      G.Attach (Jc_Cal_Btn, 0, 0, 2, 1);
      Gtk_New (B, "Reset to defaults");
      B.On_Clicked (Jc_Reset_Clicked'Access);
      G.Attach (B, 2, 0, 2, 1);

      G.Attach (Label ("Reverse:"), 0, 1);
      for A in Joystick.Axis_Id loop
         Gtk_New (Jc_Rev (A), (case A is
                                  when Joystick.Roll_Axis => "roll",
                                  when Joystick.Pitch_Axis => "pitch",
                                  when Joystick.Yaw_Axis => "yaw",
                                  when Joystick.Throttle_Axis => "throttle"));
         Jc_Rev (A).Set_Active (Joystick.Cal (A).Invert);
         Jc_Rev (A).On_Toggled (Jc_Rev_Toggled'Access);
         G.Attach (Jc_Rev (A), Gint (Joystick.Axis_Id'Pos (A)) + 1, 1);
      end loop;

      G.Attach (Label ("Dead zone %"), 0, 2);
      Gtk_New_With_Range (Jc_Dead, Orientation_Horizontal, 0.0, 20.0, 0.5);
      Jc_Dead.Set_Value (Gdouble (Joystick.Deadzone * 100.0));
      Jc_Dead.On_Value_Changed (Jc_Scale_Changed'Access);
      G.Attach (Jc_Dead, 1, 2, 4, 1);
      G.Attach (Label ("Expo (fine centre) %"), 0, 3);
      Gtk_New_With_Range (Jc_Expo, Orientation_Horizontal, 0.0, 100.0, 1.0);
      Jc_Expo.Set_Value (Gdouble (Joystick.Expo * 100.0));
      Jc_Expo.On_Value_Changed (Jc_Scale_Changed'Access);
      G.Attach (Jc_Expo, 1, 3, 4, 1);
      Jc_Dead.Set_Hexpand (True);

      Vb.Pack_Start (Label ("<small>Buttons: 1 trigger = brakes, 2 = view, 3/4 = flaps up/down, 5/6 = trim, "
                            & "7 = screenshot, hat = look around.</small>", True), False, False, 4);

      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Save", Gtk_Response_OK);
      Jc_Timer := Glib.Main.Timeout_Add (40, Jc_Tick'Access);
      R := Run_Paused (D);
      Glib.Main.Remove (Jc_Timer);
      Joystick.Cancel_Calibration;
      if R = Gtk_Response_OK then
         if Joystick.Connected then
            Joystick.Save_Calibration;
         end if;
      else
         Joystick.Cal := Saved_Cal;
         Joystick.Deadzone := Saved_Dz;
         Joystick.Expo := Saved_Ex;
      end if;
      D.Destroy;
   end Joystick_Dialog;

   ------------------------------------------------------------------
   --  Radios
   ------------------------------------------------------------------
   procedure Radios_Dialog is
      D   : constant Gtk_Dialog := New_Dialog ("Radios");
      G   : Gtk_Grid;
      W   : Gtk_Widget;
      R   : Gtk_Response_Type;
      Nav_Cb, Adf_Cb : Gtk_Combo_Box_Text;
      Obs_Sp : Gtk_Spin_Button;
      Navs : Nav.Station_Vectors.Vector;
      Ndbs : constant Nav.Station_Vectors.Vector :=
        Nav.Nearby (Sim.Plane.Lat, Sim.Plane.Lon, Nav.NDB, 60.0, 25);
      pragma Unreferenced (W);
   begin
      for St of Nav.Nearby (Sim.Plane.Lat, Sim.Plane.Lon, Nav.ILS, 40.0, 24) loop
         Navs.Append (St);
      end loop;
      for St of Nav.Nearby (Sim.Plane.Lat, Sim.Plane.Lon, Nav.VOR, 150.0, 20) loop
         Navs.Append (St);
      end loop;
      Gtk_New (G);
      G.Set_Row_Spacing (6);
      G.Set_Column_Spacing (8);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);

      G.Attach (Label ("<b>NAV1</b> (VOR / ILS)", True), 0, 0);
      Gtk_New (Nav_Cb);
      Nav_Cb.Append_Text ("(off)");
      Nav_Cb.Set_Active (0);
      for I in Navs.First_Index .. Navs.Last_Index loop
         Nav_Cb.Append_Text (Nav.Label (Navs (I)));
         if Nav.NAV1.Kind /= Nav.None and then Navs (I).Ident = Nav.NAV1.Ident
           and then Navs (I).Name = Nav.NAV1.Name
         then
            Nav_Cb.Set_Active (Gint (I));
         end if;
      end loop;
      G.Attach (Nav_Cb, 1, 0);
      G.Attach (Label ("Course (OBS), deg"), 0, 1);
      Gtk_New (Obs_Sp, 0.0, 359.0, 1.0);
      Obs_Sp.Set_Wrap (True);
      Obs_Sp.Set_Value (Gdouble (Nav.OBS));
      G.Attach (Obs_Sp, 1, 1);
      G.Attach (Label ("<b>ADF</b> (NDB)", True), 0, 2);
      Gtk_New (Adf_Cb);
      Adf_Cb.Append_Text ("(off)");
      Adf_Cb.Set_Active (0);
      for I in Ndbs.First_Index .. Ndbs.Last_Index loop
         Adf_Cb.Append_Text (Nav.Label (Ndbs (I)));
         if Nav.ADF.Kind /= Nav.None and then Ndbs (I).Ident = Nav.ADF.Ident then
            Adf_Cb.Set_Active (Gint (I));
         end if;
      end loop;
      G.Attach (Adf_Cb, 1, 2);
      G.Attach (Label ("<small>Stations are listed nearest first.  OurAirports has no ILS data, so ILS"
                       & " approaches are generated" & ASCII.LF
                       & "for long lighted runways (synthetic frequencies).  Courses are true, like the"
                       & " heading indicator.</small>", True), 0, 3, 2, 1);

      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Apply", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK then
         Nav.OBS := Real (Obs_Sp.Get_Value_As_Int);
         if Nav_Cb.Get_Active <= 0 then
            Nav.NAV1 := (others => <>);
         else
            Nav.Tune (Navs (Integer (Nav_Cb.Get_Active)));
         end if;
         if Adf_Cb.Get_Active <= 0 then
            Nav.ADF := (others => <>);
         else
            Nav.Tune (Ndbs (Integer (Adf_Cb.Get_Active)));
         end if;
      end if;
      D.Destroy;
   end Radios_Dialog;

   ------------------------------------------------------------------
   --  About
   ------------------------------------------------------------------
   procedure About_Dialog is
   begin
      Message ("Ada Flight Simulator" & ASCII.LF & ASCII.LF
               & "Written in Ada with GtkAda and OpenGL." & ASCII.LF & ASCII.LF
               & "Elevation: AWS Terrain Tiles (Mapzen/Tilezen)" & ASCII.LF
               & "Imagery: Sentinel-2 cloudless by EOX IT Services (CC BY-NC-SA 4.0)," & ASCII.LF
               & "  contains modified Copernicus Sentinel data" & ASCII.LF
               & "Airports: OurAirports (public domain)" & ASCII.LF
               & "Buildings, taxiways, bridges: (c) OpenStreetMap contributors (ODbL)" & ASCII.LF
               & "Weather: NOAA Aviation Weather Center");
   end About_Dialog;

   ------------------------------------------------------------------
   --  menu callbacks
   ------------------------------------------------------------------
   procedure M_Pause (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Paused := not Sim.Paused;
   end M_Pause;
   procedure M_Reset (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
      M : Gtk_Message_Dialog;
      R : Gtk_Response_Type;
   begin
      Gtk_New (M, Main_Win, Modal, Message_Question, Buttons_Yes_No,
               "Reset the aircraft to the start position?");
      Sim.Dialogs_Open := Sim.Dialogs_Open + 1;
      R := M.Run;
      Sim.Dialogs_Open := Sim.Dialogs_Open - 1;
      M.Destroy;
      if R = Gtk_Response_Yes then
         Sim.Reset_Aircraft;
      end if;
   end M_Reset;
   procedure M_Location (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Location_Dialog;
   end M_Location;
   procedure M_Quit (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Gtk.Main.Main_Quit;
   end M_Quit;
   procedure M_Time (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Date_Time_Dialog;
   end M_Time;
   procedure M_Real_Time (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Use_Real_Clock;
   end M_Real_Time;
   procedure M_Julgran_Fly (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Start_Julgran (Watch => False);
   end M_Julgran_Fly;
   procedure M_Julgran_Watch (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Start_Julgran (Watch => True);
   end M_Julgran_Watch;
   function Aircraft_Name (Path : String) return String;

   --  a ready-made flight with ATC: the item's name is its index in Atc_Flight.Presets
   procedure M_Flight (I : access Gtk_Menu_Item_Record'Class) is
      F   : constant Atc_Flight.Preset := Atc_Flight.Presets (Positive'Value (I.Get_Name));
      Err : constant String := Sim.Start_Flight (F.From, F.To, F.Aircraft_Id.all);
   begin
      if Err /= "" then
         Message (Err);
      end if;
   end M_Flight;

   --  plan a flight: from, to and the aircraft
   Fl_From, Fl_To : Gtk_Entry;
   Fl_Info        : Gtk_Label;
   Fl_Air, Fl_Wx, Fl_Part : Gtk_Combo_Box_Text;
   Fl_Ids         : array (1 .. 32) of Ada.Strings.Unbounded.Unbounded_String;

   procedure Fl_Update (E : access Gtk_Entry_Record'Class) is
      pragma Unreferenced (E);
      function Name (Id : String) return String is
         K : constant Natural := Airports.Find (Ada.Characters.Handling.To_Upper (Trim (Id, Ada.Strings.Both)));
      begin
         return (if K = 0 then "(unknown)" else To_String (Airports.All_Airports (K).Name));
      end Name;
      A : constant Natural := Airports.Find (Ada.Characters.Handling.To_Upper (Trim (Fl_From.Get_Text, Ada.Strings.Both)));
      B : constant Natural := Airports.Find (Ada.Characters.Handling.To_Upper (Trim (Fl_To.Get_Text, Ada.Strings.Both)));
   begin
      Fl_Info.Set_Text
        (Name (Fl_From.Get_Text) & "  to  " & Name (Fl_To.Get_Text)
         & (if A /= 0 and then B /= 0 then
              "  (" & Img (Integer (Geo.Distance (Airports.All_Airports (A).Lat, Airports.All_Airports (A).Lon,
                                                Airports.All_Airports (B).Lat, Airports.All_Airports (B).Lon)
                                   / 1000.0)) & " km)"
            else ""));
   end Fl_Update;

   --  a helicopter mission: the item's name is its index
   procedure M_Heli (I : access Gtk_Menu_Item_Record'Class) is
      Err : constant String := Sim.Start_Heli (Positive'Value (I.Get_Name));
   begin
      if Err /= "" then
         Message (Err);
      end if;
   end M_Heli;

   procedure M_Taxi (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Taxi_Flights := not Sim.Taxi_Flights;
      Sim.Flash (if Sim.Taxi_Flights then "Flights with ATC start on the apron: taxi with the ground controller"
                 else "Flights with ATC start on the runway");
   end M_Taxi;

   procedure M_Plan_Flight (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
      use Ada.Directories;
      D : constant Gtk_Dialog := New_Dialog ("Plan a flight with ATC");
      G : Gtk_Grid;
      W : Gtk_Widget;
      R : Gtk_Response_Type;
      N : Natural := 0;
      Search : Search_Type;
      Ent    : Directory_Entry_Type;
      Taxi   : Gtk_Check_Button;
      pragma Unreferenced (W);
   begin
      Gtk_New (G);
      G.Set_Row_Spacing (6);
      G.Set_Column_Spacing (8);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);
      G.Attach (Label ("From (ICAO)"), 0, 0);
      Gtk_New (Fl_From);
      Fl_From.Set_Width_Chars (8);
      Fl_From.Set_Text (Head (To_String (Sim.Start_Info), Index (To_String (Sim.Start_Info) & " ", " ") - 1));
      Fl_From.On_Activate (Fl_Update'Access);
      G.Attach (Fl_From, 1, 0);
      G.Attach (Label ("To (ICAO)"), 2, 0);
      Gtk_New (Fl_To);
      Fl_To.Set_Width_Chars (8);
      Fl_To.On_Activate (Fl_Update'Access);
      G.Attach (Fl_To, 3, 0);
      Gtk_New (Fl_Info);
      Fl_Info.Set_Halign (Align_Start);
      G.Attach (Fl_Info, 0, 1, 4, 1);
      G.Attach (Label ("Aircraft"), 0, 2);
      Gtk_New (Fl_Air);
      if Exists (Sim.Data_Dir & "/aircraft") then
         Start_Search (Search, Sim.Data_Dir & "/aircraft", "*.acf");
         while More_Entries (Search) and then N < Fl_Ids'Last loop
            Get_Next_Entry (Search, Ent);
            N := N + 1;
            Fl_Ids (N) := To_Unbounded_String (Base_Name (Simple_Name (Ent)));
            Fl_Air.Append_Text (Aircraft_Name (Full_Name (Ent)));
            if To_String (Fl_Ids (N)) = Sim.Aircraft_Id then
               Fl_Air.Set_Active (Gint (N - 1));
            end if;
         end loop;
         End_Search (Search);
      end if;
      G.Attach (Fl_Air, 1, 2, 3, 1);
      G.Attach (Label ("Weather"), 0, 3);
      Gtk_New (Fl_Wx);
      Fl_Wx.Append_Text ("Live (the real reports)");
      Fl_Wx.Append_Text ("Gusty crosswind at the destination");
      Fl_Wx.Append_Text ("Low cloud and rain");
      Fl_Wx.Append_Text ("Fog at the destination: below minimums, divert");
      Fl_Wx.Set_Active (0);
      G.Attach (Fl_Wx, 1, 3, 3, 1);
      G.Attach (Label ("Time of day"), 0, 4);
      Gtk_New (Fl_Part);
      Fl_Part.Append_Text ("As the clock is");
      Fl_Part.Append_Text ("Day");
      Fl_Part.Append_Text ("Sunset, into the night");
      Fl_Part.Append_Text ("Night");
      Fl_Part.Set_Active (0);
      G.Attach (Fl_Part, 1, 4, 3, 1);
      Gtk_New (Taxi, "Start on the apron and taxi to the runway with the ground controller");
      Taxi.Set_Active (Sim.Taxi_Flights);
      G.Attach (Taxi, 1, 5, 3, 1);
      G.Attach (Label ("<small>The controller gives the clearance, the climb, the route over VORs, the descent"
                       & ASCII.LF & "and radar vectors to the ILS (Enter in a field shows the airport); F4 repeats a call. With the autopilot on (A, Y),"
                       & ASCII.LF & "D lets it fly the route, the altitudes and the speeds.</small>", True),
                0, 6, 4, 1);
      Fl_Update (Fl_From);
      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Fly", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK and then Fl_Air.Get_Active >= 0 then
         Sim.Taxi_Flights := Taxi.Get_Active;
         declare
            Err : constant String := Sim.Start_Flight
              (Ada.Characters.Handling.To_Upper (Trim (Fl_From.Get_Text, Ada.Strings.Both)),
               Ada.Characters.Handling.To_Upper (Trim (Fl_To.Get_Text, Ada.Strings.Both)),
               To_String (Fl_Ids (Integer (Fl_Air.Get_Active) + 1)),
               Natural (Integer'Max (0, Integer (Fl_Wx.Get_Active))),
               Natural (Integer'Max (0, Integer (Fl_Part.Get_Active))));
         begin
            if Err /= "" then
               Message (Err);
            end if;
         end;
      end if;
      D.Destroy;
   end M_Plan_Flight;

   --  failures: the item's name is "<kind> <trigger>" or "random" / "clear"
   procedure M_Failure (I : access Gtk_Menu_Item_Record'Class) is
      N : constant String := I.Get_Name;
   begin
      if N = "random" then
         Failures.Arm_Random;
         Sim.Flash ("A failure will come some time in the first 15 minutes in the air");
      elsif N = "clear" then
         Failures.Clear;
         Failures.Restart;
         Sim.Flash ("No failures (from the next reset)");
      else
         declare
            Sp : constant Natural := Ada.Strings.Fixed.Index (N, " ");
            T  : constant Failures.Trigger := Failures.Trigger'Value (N (Sp + 1 .. N'Last));
         begin
            Failures.Arm (Failures.Kind'Value (N (N'First .. Sp - 1)), T);
            if T = Failures.After_Takeoff then
               Sim.Flash ("Armed: the failure comes just after take-off");
            end if;
         end;
      end if;
   end M_Failure;

   --  landing challenges: the list with the best scores, and what each one is
   Lc_Pick : Gtk_Combo_Box_Text;
   Lc_Info : Gtk_Label;
   procedure Lc_Changed (C : access Gtk.Combo_Box.Gtk_Combo_Box_Record'Class) is
      K : constant Integer := Integer (C.Get_Active) + 1;
   begin
      if K in Landing_Challenge.All_Challenges'Range then
         declare
            L : Landing_Challenge.Challenge renames Landing_Challenge.All_Challenges (K);
         begin
            Lc_Info.Set_Text (L.Hint.all & ASCII.LF
                              & L.Airport.all & " runway " & L.Runway.all & ", "
                              & Aircraft_Name (Sim.Data_Dir & "/aircraft/" & L.Aircraft_Id.all & ".acf") & ASCII.LF
                              & L.Metar.all);
         end;
      end if;
   end Lc_Changed;

   procedure M_Landing (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
      D : constant Gtk_Dialog := New_Dialog ("Landing challenge");
      G : Gtk_Grid;
      W : Gtk_Widget;
      R : Gtk_Response_Type;
      pragma Unreferenced (W);
   begin
      Gtk_New (G);
      G.Set_Row_Spacing (8);
      D.Get_Content_Area.Pack_Start (G, True, True, 0);
      Gtk_New (Lc_Pick);
      for K in Landing_Challenge.All_Challenges'Range loop
         Lc_Pick.Append_Text
           (Trim (Integer'Image (K), Ada.Strings.Left) & ". " & Landing_Challenge.All_Challenges (K).Title.all
            & "  (" & Landing_Challenge.Level_Name (Landing_Challenge.All_Challenges (K).Level) & ")"
            & (if Landing_Challenge.Best (K) >= 0
               then "   best" & Integer'Image (Landing_Challenge.Best (K)) & "/100" else "   not flown yet"));
      end loop;
      Lc_Pick.On_Changed (Lc_Changed'Access);
      G.Attach (Lc_Pick, 0, 0);
      Gtk_New (Lc_Info);
      Lc_Info.Set_Halign (Align_Start);
      G.Attach (Lc_Info, 0, 1);
      G.Attach (Label ("<small>You start on the final approach, gear down and flaps out, and fly it to the full stop."
                       & ASCII.LF & "100 points: 40 for a soft touchdown, 20 for the centre line, 25 for the touchdown"
                       & ASCII.LF & "point, 15 for a straight roll without bouncing. R R flies it again.</small>", True),
                0, 2);
      Lc_Pick.Set_Active (Gint (Integer'Max (Landing_Challenge.Current, 1) - 1));
      W := D.Add_Button ("Cancel", Gtk_Response_Cancel);
      W := D.Add_Button ("Fly", Gtk_Response_OK);
      D.Set_Default_Response (Gtk_Response_OK);
      R := Run_Paused (D);
      if R = Gtk_Response_OK and then Lc_Pick.Get_Active >= 0 then
         declare
            Err : constant String := Sim.Start_Challenge (Integer (Lc_Pick.Get_Active) + 1);
         begin
            if Err /= "" then
               Message (Err);
            end if;
         end;
      end if;
      D.Destroy;
   end M_Landing;

   --  the logbook: totals, hours per aircraft and the flights, newest first
   procedure M_Logbook (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
      D  : constant Gtk_Dialog := New_Dialog ("Logbook");
      Sw : Gtk_Scrolled_Window;
      T  : Gtk_Text_View;
      W  : Gtk_Widget;
      R  : Gtk_Response_Type;
      pragma Unreferenced (W, R);
   begin
      Gtk_New (Sw);
      Sw.Set_Policy (Policy_Automatic, Policy_Automatic);
      Sw.Set_Size_Request (1100, 520);
      Gtk_New (T);
      T.Set_Editable (False);
      T.Set_Cursor_Visible (False);
      T.Override_Font (Pango.Font.From_String ("Monospace 10"));
      T.Get_Buffer.Set_Text (Logbook.Report);
      Sw.Add (T);
      D.Get_Content_Area.Pack_Start (Sw, True, True, 0);
      W := D.Add_Button ("Close", Gtk_Response_Close);
      R := Run_Paused (D);
      D.Destroy;
   end M_Logbook;

   procedure M_Landing_Light (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Toggle_Landing_Light;
   end M_Landing_Light;

   procedure M_End_Mission (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.End_Mission;
   end M_End_Mission;

   procedure M_Bridge_Light (I : access Gtk_Menu_Item_Record'Class) is
   begin
      Activity.Bridge_Light := Activity.Bridge_Colour'Value (I.Get_Name);
      Activity.Save;
   end M_Bridge_Light;

   procedure M_Activity (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Activity_Dialog;
   end M_Activity;
   procedure M_Weather (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Weather_Dialog;
   end M_Weather;
   procedure M_Cockpit (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.View := Sim.Cockpit;
   end M_Cockpit;
   procedure M_Chase (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.View := Sim.Chase;
   end M_Chase;
   procedure M_Orbit (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.View := Sim.Orbit;
   end M_Orbit;
   procedure M_Panel (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Show_Panel := not Sim.Show_Panel;
   end M_Panel;
   procedure M_Taf (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Show_Taf := not Sim.Show_Taf;
   end M_Taf;
   procedure M_Joystick (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Joystick_Dialog;
   end M_Joystick;
   procedure M_Shot (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Capture.Request_Screenshot;
   end M_Shot;
   procedure M_Record (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Capture.Toggle_Recording;
   end M_Record;
   procedure M_Open_Captures (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
      Args : GNAT.OS_Lib.Argument_List (1 .. 1) := (1 => new String'("captures"));
      Pid  : GNAT.OS_Lib.Process_Id;
      pragma Unreferenced (Pid);
   begin
      if not GNAT.OS_Lib.Is_Directory ("captures") then
         GNAT.OS_Lib.Free (Args (1));
         Message ("No captures yet. Press S for a screenshot or F9 to record.");
         return;
      end if;
      Pid := GNAT.OS_Lib.Non_Blocking_Spawn ("/usr/bin/xdg-open", Args);
      GNAT.OS_Lib.Free (Args (1));
   end M_Open_Captures;
   procedure M_Voice (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Voice.Set_Enabled (not Voice.Enabled);
      Sim.Flash (if not Voice.Enabled then "Flight controller voice off (the calls are still shown)"
                 elsif Voice.Available then "Flight controller voice on: " & Voice.Engine
                 else "Flight controller voice on, but neither Piper nor espeak-ng is installed");
   end M_Voice;

   procedure M_Mute (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sound.Toggle_Mute;
   end M_Mute;
   Vol_Scale, Eff_Scale : Gtk_Scale;
   procedure Eff_Changed (R : access Gtk.GRange.Gtk_Range_Record'Class) is
      pragma Unreferenced (R);
   begin
      Sound.Set_Effects (Integer (Eff_Scale.Get_Value));
   end Eff_Changed;
   procedure Vol_Changed (R : access Gtk.GRange.Gtk_Range_Record'Class) is
      pragma Unreferenced (R);
   begin
      Sound.Set_Volume (Integer (Vol_Scale.Get_Value));
   end Vol_Changed;
   procedure M_Volume (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
      D : constant Gtk_Dialog := New_Dialog ("Volume");
      W : Gtk_Widget;
      R : Gtk_Response_Type;
      pragma Unreferenced (W, R);
   begin
      Gtk_New_With_Range (Vol_Scale, Orientation_Horizontal, 0.0, 100.0, 5.0);
      Vol_Scale.Set_Value (Gdouble (Sound.Volume));
      Vol_Scale.Set_Size_Request (320, -1);
      Vol_Scale.On_Value_Changed (Vol_Changed'Access);
      D.Get_Content_Area.Pack_Start (Vol_Scale, True, True, 8);
      D.Get_Content_Area.Pack_Start
        (Label ("<small>All sound. Keys: &lt; and &gt;, M mutes. 80 % is the normal level.</small>", True),
         False, False, 4);
      Gtk_New_With_Range (Eff_Scale, Orientation_Horizontal, 0.0, 100.0, 5.0);
      Eff_Scale.Set_Value (Gdouble (Sound.Effects));
      Eff_Scale.Set_Size_Request (320, -1);
      Eff_Scale.On_Value_Changed (Eff_Changed'Access);
      D.Get_Content_Area.Pack_Start (Eff_Scale, True, True, 8);
      D.Get_Content_Area.Pack_Start
        (Label ("<small>Engine, wind and wheels, against the radio and the stall horn (30 %).</small>", True),
         False, False, 4);
      W := D.Add_Button ("Close", Gtk_Response_OK);
      R := Run_Paused (D);
      D.Destroy;
   end M_Volume;
   procedure M_Aircraft (I : access Gtk_Menu_Item_Record'Class) is
      Err : constant String := Sim.Set_Aircraft (I.Get_Name);
   begin
      if Err /= "" then
         Message (Err);
      end if;
   end M_Aircraft;
   procedure M_Gear (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Toggle_Gear;
   end M_Gear;
   procedure M_Speedbrake (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Cycle_Spoilers;
   end M_Speedbrake;
   procedure M_Reversers (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Toggle_Reversers;
   end M_Reversers;
   procedure M_Autobrake (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Cycle_Autobrake;
   end M_Autobrake;
   procedure M_AP (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.AP_Toggle;
   end M_AP;
   procedure M_AT (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.AT_Toggle;
   end M_AT;
   procedure M_APP (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.AP_Approach;
   end M_APP;

   --  "name" line of an aircraft file
   function Aircraft_Name (Path : String) return String is
      use Ada.Text_IO;
      F : File_Type;
   begin
      Open (F, In_File, Path);
      while not End_Of_File (F) loop
         declare
            L : constant String := Trim (Get_Line (F), Ada.Strings.Both);
         begin
            if L'Length > 5 and then L (L'First .. L'First + 4) = "name " then
               Close (F);
               return Trim (L (L'First + 5 .. L'Last), Ada.Strings.Both);
            end if;
         end;
      end loop;
      Close (F);
      return Ada.Directories.Base_Name (Path);
   end Aircraft_Name;

   procedure M_Radios (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Radios_Dialog;
   end M_Radios;
   procedure M_Tune_ILS (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      if Nav.Tune_ILS_Ahead (Sim.Plane) then
         Sim.Flash ("NAV1: " & Nav.Label (Nav.NAV1));
      else
         Sim.Flash ("No ILS runway ahead within 30 nm");
      end if;
   end M_Tune_ILS;
   procedure M_Map (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Map_Range_NM := (if Sim.Map_Range_NM = 0.0 then 15.0 else 0.0);
   end M_Map;

   procedure M_Help (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      Sim.Show_Help := not Sim.Show_Help;
   end M_Help;
   procedure M_About (I : access Gtk_Menu_Item_Record'Class) is
      pragma Unreferenced (I);
   begin
      About_Dialog;
   end M_About;

   function Build (Win : Gtk_Window) return Gtk_Menu_Bar is
      Bar : Gtk_Menu_Bar;

      function Add_Menu (Title : String) return Gtk_Menu is
         Top : Gtk_Menu_Item;
         M   : Gtk_Menu;
      begin
         Gtk_New_With_Mnemonic (Top, Title);
         Gtk_New (M);
         Top.Set_Submenu (M);
         Bar.Append (Top);
         return M;
      end Add_Menu;

      procedure Item (M : Gtk_Menu; Text : String; Cb : Cb_Gtk_Menu_Item_Void) is
         It : Gtk_Menu_Item;
      begin
         Gtk_New_With_Mnemonic (It, Text);
         It.On_Activate (Cb);
         M.Append (It);
      end Item;

      procedure Separator (M : Gtk_Menu) is
         S : Gtk_Separator_Menu_Item;
      begin
         Gtk_New (S);
         M.Append (S);
      end Separator;

      M : Gtk_Menu;
   begin
      Main_Win := Win;
      Gtk_New (Bar);

      M := Add_Menu ("_Simulation");
      Item (M, "_Location / airport...", M_Location'Access);
      Item (M, "_Reset to start...   (R R)", M_Reset'Access);
      Item (M, "_Pause / resume   (Space)", M_Pause'Access);
      Separator (M);
      Item (M, "_Quit   (Ctrl+Q)", M_Quit'Access);

      M := Add_Menu ("_Aircraft");
      declare
         use Ada.Directories;
         Search : Search_Type;
         Ent    : Directory_Entry_Type;
      begin
         if Exists (Sim.Data_Dir & "/aircraft") then
            Start_Search (Search, Sim.Data_Dir & "/aircraft", "*.acf");
            while More_Entries (Search) loop
               Get_Next_Entry (Search, Ent);
               declare
                  It : Gtk_Menu_Item;
               begin
                  Gtk_New_With_Label (It, Aircraft_Name (Full_Name (Ent)));
                  It.Set_Name (Base_Name (Simple_Name (Ent)));
                  It.On_Activate (M_Aircraft'Access);
                  M.Append (It);
               end;
            end loop;
            End_Search (Search);
         end if;
      end;
      Separator (M);
      Item (M, "_Gear up/down   (G)", M_Gear'Access);
      Item (M, "_Speed brake / spoilers   (Del)", M_Speedbrake'Access);
      Item (M, "Thrust _reversers   (Backspace)", M_Reversers'Access);
      Item (M, "_Autobrake off / lo / med / max   (/)", M_Autobrake'Access);

      M := Add_Menu ("_Environment");
      Item (M, "_Date and time...", M_Time'Access);
      Item (M, "Use _real time", M_Real_Time'Access);
      Separator (M);
      Item (M, "_Weather...", M_Weather'Access);
      Item (M, "_Traffic and activity...", M_Activity'Access);
      Separator (M);
      for C in Activity.Bridge_Colour loop
         declare
            It : Gtk_Menu_Item;
         begin
            Gtk_New_With_Label
              (It, "Øresund Bridge pylons: " & Ada.Characters.Handling.To_Lower (Activity.Bridge_Colour'Image (C))
                   & " light");
            It.Set_Name (Activity.Bridge_Colour'Image (C));
            It.On_Activate (M_Bridge_Light'Access);
            M.Append (It);
         end;
      end loop;

      M := Add_Menu ("_Missions");
      Item (M, "_Julgransflygning: fly in the Christmas tree formation", M_Julgran_Fly'Access);
      Item (M, "Julgransflygning: _watch from Scaniabadet, Malmö", M_Julgran_Watch'Access);
      Separator (M);
      for K in Atc_Flight.Presets'Range loop
         declare
            It : Gtk_Menu_Item;
         begin
            Gtk_New_With_Label (It, "Fly with ATC: " & Atc_Flight.Presets (K).Title.all);
            It.Set_Name (Integer'Image (K));
            It.On_Activate (M_Flight'Access);
            M.Append (It);
         end;
      end loop;
      Item (M, "_Plan a flight with ATC...", M_Plan_Flight'Access);
      Item (M, "Flights with ATC: start on the _apron or on the runway", M_Taxi'Access);
      Item (M, "Landing _challenge...", M_Landing'Access);
      for K in Heli_Missions.All_Missions'Range loop
         declare
            It : Gtk_Menu_Item;
         begin
            Gtk_New_With_Label (It, "Helicopter: " & Heli_Missions.All_Missions (K).Title.all & "  ("
                                & Landing_Challenge.Level_Name (Heli_Missions.All_Missions (K).Level) & ")");
            It.Set_Name (Integer'Image (K));
            It.On_Activate (M_Heli'Access);
            M.Append (It);
         end;
      end loop;
      Separator (M);
      Item (M, "_End mission", M_End_Mission'Access);
      Item (M, "_Logbook...", M_Logbook'Access);
      Separator (M);
      declare
         type Text is access constant String;
         type Choice is record
            Label, Name : Text;
         end record;
         type Choices is array (Positive range <>) of Choice;
         L : constant Choices :=
           ((new String'("Failure: engine, _now"), new String'("ENGINE NOW")),
            (new String'("Failure: engine, after _take-off"), new String'("ENGINE AFTER_TAKEOFF")),
            (new String'("Failure: engine _fire, now"), new String'("ENGINE_FIRE NOW")),
            (new String'("Failure: engine fire, after take-off"), new String'("ENGINE_FIRE AFTER_TAKEOFF")),
            (new String'("Failure: _hydraulics, now"), new String'("HYDRAULICS NOW")),
            (new String'("Failure: _surprise me during the flight"), new String'("random")),
            (new String'("Failures: _none"), new String'("clear")));
      begin
         for C of L loop
            declare
               It : Gtk_Menu_Item;
            begin
               Gtk_New_With_Mnemonic (It, C.Label.all);
               It.Set_Name (C.Name.all);
               It.On_Activate (M_Failure'Access);
               M.Append (It);
            end;
         end loop;
      end;

      M := Add_Menu ("_View");
      Item (M, "_Cockpit", M_Cockpit'Access);
      Item (M, "C_hase", M_Chase'Access);
      Item (M, "_Orbit", M_Orbit'Access);
      Separator (M);
      Item (M, "Instrument _panel on/off   (V)", M_Panel'Access);
      Item (M, "_TAF on/off   (W)", M_Taf'Access);
      Item (M, "_Landing light on/off   (Ctrl+L)", M_Landing_Light'Access);

      M := Add_Menu ("_Navigation");
      Item (M, "_Radios (NAV1, ADF)...", M_Radios'Access);
      Item (M, "_Tune ILS for the runway ahead   (T)", M_Tune_ILS'Access);
      Item (M, "_Moving map on/off   (N cycles range)", M_Map'Access);
      Separator (M);
      Item (M, "_Autopilot on/off   (A)", M_AP'Access);
      Item (M, "Auto_throttle on/off   (Y)", M_AT'Access);
      Item (M, "Approach: follow the ILS / VOR   (D)", M_APP'Access);

      M := Add_Menu ("_Controls");
      Item (M, "_Joystick calibration...", M_Joystick'Access);

      M := Add_Menu ("C_apture");
      Item (M, "_Screenshot   (S / F12)", M_Shot'Access);
      Item (M, "Start/stop _recording   (F9)", M_Record'Access);
      Item (M, "_Open captures folder", M_Open_Captures'Access);

      M := Add_Menu ("S_ound");
      Item (M, "_Mute on/off   (M)", M_Mute'Access);
      Item (M, "_Volume...   (< >)", M_Volume'Access);
      Item (M, "Flight controller v_oice on/off   (F4 repeats)", M_Voice'Access);

      M := Add_Menu ("_Help");
      Item (M, "_Keys   (H)", M_Help'Access);
      Item (M, "_About and data credits", M_About'Access);
      return Bar;
   end Build;
end Menus;
