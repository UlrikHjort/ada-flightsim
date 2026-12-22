-- ***************************************************************************
--                     Ada Flight Simulator - Flightsim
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

--  Ada Flight Simulator - main program
--
--  flightsim [--airport ICAO] [--runway 04L] [--metar "RAW METAR"] [--station ICAO]
--            [--time-offset HOURS] [--air FEET] [--view cockpit|chase|orbit]
--            [--pos LAT,LON[,HEADING]]   (start anywhere in the world)
--            [--joystick NAME] [--invert-throttle] [--no-sound]
with Ada.Command_Line;          use Ada.Command_Line;
with Ada.Text_IO;               use Ada.Text_IO;
with Ada.Strings.Unbounded;     use Ada.Strings.Unbounded;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Glib;
with Ada.Real_Time;             use Ada.Real_Time;
with Ada.Environment_Variables;
with GNAT.OS_Lib;
with Capture;
with Activity;
with Vector_Tiles;
with Gdk.Event;
with Gdk.Types;                 use type Gdk.Types.Gdk_Key_Type;
with Gtk.Main;
with Gtk.Window;                use Gtk.Window;
with Gtk.Drawing_Area;          use Gtk.Drawing_Area;
with Gtk.Widget;                use Gtk.Widget;
with Gtk.Box;                   use Gtk.Box;
with Menus;
with Gtk_Extras;
with Native_GL;
with Sim;
with Failures;
with Heli_Missions;
with Landing_Challenge;
with Terrain;
with Joystick;

procedure Flightsim is
   Win     : Gtk_Window;
   Area    : Gtk_Drawing_Area;
   Vbox    : Gtk_Box;
   Cfg     : Sim.Config;
   GL_Ok   : Boolean := False;

   --  FLIGHTSIM_PROFILE=1 prints frame timing every 120 frames
   Win_W    : Integer := 1600;
   Win_H    : Integer := 900;
   MSAA     : Natural := 4;
   Profile  : constant Boolean := Ada.Environment_Variables.Exists ("FLIGHTSIM_PROFILE");
   R_Acc    : Duration := 0.0;
   N_Frames : Natural := 0;

   procedure Handle_Realize (Self : access Gtk_Widget_Record'Class) is
      Err : constant String := Native_GL.Create (Self, Integer (Self.Get_Allocated_Width),
                                                 Integer (Self.Get_Allocated_Height), MSAA);
   begin
      if Err /= "" then
         Put_Line (Standard_Error, "OpenGL: " & Err);
         return;
      end if;
      Sim.Init_GL;
      GL_Ok := True;
   end Handle_Realize;

   procedure Handle_Size (Self : access Gtk_Widget_Record'Class; Alloc : Gtk_Allocation) is
      pragma Unreferenced (Self);
   begin
      Native_GL.Resize (Integer (Alloc.Width), Integer (Alloc.Height));
      Sim.Resize (Integer (Alloc.Width), Integer (Alloc.Height));
   end Handle_Size;

   procedure Handle_Tick (Us : Long_Long_Integer) is
      T0 : constant Time := Clock;
   begin
      Sim.Tick (Us);
      if Sim.Shot_Taken and then Capture.Saved_Count > 0 and then (Cfg.Movie_S = 0.0 or else Sim.Movie_Done) then
         Put_Line ("Screenshot written: " & To_String (Cfg.Shot_Path));
         GNAT.OS_Lib.OS_Exit (0);
      end if;
      if GL_Ok then
         Native_GL.Make_Current;
         Sim.Render;
         Native_GL.Swap;     --  vsync'd
      end if;
      if Profile then
         if Clock - T0 > Milliseconds (25) then
            Put_Line ("hitch" & Integer (To_Duration (Clock - T0) * 1000)'Image & " ms: terrain"
                      & Integer (Sim.Update_Ms (1))'Image & "  osm" & Integer (Sim.Update_Ms (2))'Image
                      & "  scenery" & Integer (Sim.Update_Ms (3))'Image);
         end if;
         R_Acc := R_Acc + To_Duration (Clock - T0);
         N_Frames := N_Frames + 1;
         if N_Frames mod 120 = 0 then
            Put_Line ("fps" & Integer (Sim.FPS)'Image & "  tick+render+swap ms" & Duration'Image (R_Acc / 120 * 1000)
                      & "  terrain tiles" & Terrain.Tiles_Loaded'Image & " +" & Terrain.Tiles_Pending'Image
                      & "  osm" & Vector_Tiles.Tiles_Loaded'Image & " +" & Vector_Tiles.Tiles_Pending'Image);
            R_Acc := 0.0;
         end if;
      end if;
   exception
      when E : others =>
         Put_Line (Standard_Error, "frame: " & Ada.Exceptions.Exception_Information (E));
         GL_Ok := False;
   end Handle_Tick;

   function On_Key_Press (Self : access Gtk_Widget_Record'Class; Event : Gdk.Event.Gdk_Event_Key) return Boolean is
      pragma Unreferenced (Self);
      use type Gdk.Types.Gdk_Modifier_Type;
   begin
      --  Ctrl+Q quits
      if (Event.State and Gdk.Types.Control_Mask) /= 0
        and then (Event.Keyval = Character'Pos ('q') or Event.Keyval = Character'Pos ('Q'))
      then
         Gtk.Main.Main_Quit;
         return True;
      end if;
      --  Ctrl+L: the landing light
      if (Event.State and Gdk.Types.Control_Mask) /= 0
        and then (Event.Keyval = Gdk.Types.Gdk_Key_Type (Character'Pos ('l'))
                  or else Event.Keyval = Gdk.Types.Gdk_Key_Type (Character'Pos ('L')))
      then
         Sim.Toggle_Landing_Light;
         return True;
      end if;
      --  Ctrl+W: get out and walk (not in the menus)
      if (Event.State and Gdk.Types.Control_Mask) /= 0
        and then (Event.Keyval = Character'Pos ('w') or Event.Keyval = Character'Pos ('W'))
      then
         Sim.Toggle_Walk;
         return True;
      end if;
      --  Alt/Ctrl combinations and F10 go to GTK (menu mnemonics)
      if (Event.State and (Gdk.Types.Mod1_Mask or Gdk.Types.Control_Mask)) /= 0
        or else Event.Keyval = 16#FFC7#
      then
         return False;
      end if;
      if Event.Keyval = 16#FF1B# then   --  Escape: close the help overlay (never quits)
         Sim.Show_Help := False;
         return True;
      end if;
      Sim.Key (Event.Keyval, True);
      return True;
   end On_Key_Press;

   function On_Key_Release (Self : access Gtk_Widget_Record'Class; Event : Gdk.Event.Gdk_Event_Key) return Boolean is
      pragma Unreferenced (Self);
   begin
      Sim.Key (Event.Keyval, False);
      return True;
   end On_Key_Release;

   procedure Handle_Destroy (Self : access Gtk_Widget_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Gtk.Main.Main_Quit;
   end Handle_Destroy;

   procedure Usage is
   begin
      Put_Line ("usage: flightsim [--airport ICAO] [--runway ID] [--metar ""RAW""] [--station ICAO]"
                & " [--time-offset HOURS] [--air FEET] [--view cockpit|chase|orbit|formation_view] [--pos LAT,LON[,HDG]]"
                & " [--aircraft c172|f16|heli|b737|md82|b747] [--joystick NAME] [--invert-throttle] [--no-sound] [--no-osm] [--ils] [--map NM]"
                & " [--shot FILE.png] [--orbit AZ,EL,DIST] [--orbit-rate DEG/S] [--movie SECONDS[,FPS]] [--no-panel] [--ap]"
                & " [--mission julgran|EKCH-ESDF|landing-1..10|heli-1..4]"
                & " [--traffic air=LEVEL,bridge=..,ships=..,roads=..,details=..,labels=yes|no]"
                & " [--size WxH] [--msaa N]");
   end Usage;

   I : Positive := 1;
begin
   Activity.Load;      --  saved traffic levels; --traffic overrides them
   while I <= Argument_Count loop
      declare
         A : constant String := Argument (I);
         function Next return String is
         begin
            I := I + 1;
            if I > Argument_Count then
               Usage;
               GNAT.OS_Lib.OS_Exit (1);
            end if;
            return Argument (I);
         end Next;
      begin
         if A = "--airport" then
            Cfg.Airport := To_Unbounded_String (Next);
         elsif A = "--runway" then
            Cfg.Runway := To_Unbounded_String (Next);
         elsif A = "--metar" then
            Cfg.Metar := To_Unbounded_String (Next);
         elsif A = "--station" then
            Cfg.Station := To_Unbounded_String (Next);
         elsif A = "--air" then
            Cfg.Air_Ft := Long_Float'Value (Next);
         elsif A = "--pos" then
            declare
               V  : constant String := Next;
               C1 : Natural := 0;
               C2 : Natural := 0;
            begin
               for K in V'Range loop
                  if V (K) = ',' then
                     if C1 = 0 then C1 := K; else C2 := K; end if;
                  end if;
               end loop;
               Cfg.Use_Pos := True;
               Cfg.Pos_Lat := Long_Float'Value (V (V'First .. C1 - 1));
               Cfg.Pos_Lon := Long_Float'Value (V (C1 + 1 .. (if C2 = 0 then V'Last else C2 - 1)));
               Cfg.Pos_Hdg := (if C2 = 0 then 0.0 else Long_Float'Value (V (C2 + 1 .. V'Last)));
            end;
         elsif A = "--view" then
            Cfg.Start_View := Sim.View_Kind'Value (Next);
         elsif A = "--aircraft" then
            Cfg.Aircraft_Id := To_Unbounded_String (Next);
         elsif A = "--joystick" then
            Joystick.Preferred := To_Unbounded_String (Next);
         elsif A = "--invert-throttle" then
            Joystick.Invert_Throttle := True;
         elsif A = "--size" then
            declare
               V : constant String := Next;
               X : constant Natural := Ada.Strings.Fixed.Index (V, "x");
            begin
               Win_W := Integer'Value (V (V'First .. X - 1));
               Win_H := Integer'Value (V (X + 1 .. V'Last));
            end;
         elsif A = "--msaa" then
            MSAA := Natural'Value (Next);
         elsif A = "--ils" then
            Cfg.Tune_ILS := True;
         elsif A = "--ap" then
            Cfg.Start_AP := True;
         elsif A = "--map" then
            Cfg.Map_NM := Long_Float'Value (Next);
         elsif A = "--shot" then
            Cfg.Shot_Path := To_Unbounded_String (Next);
         elsif A = "--no-panel" then
            Sim.Show_Panel := False;
         elsif A = "--orbit" then
            declare
               V  : constant String := Next;
               C1 : constant Natural := Ada.Strings.Fixed.Index (V, ",");
               C2 : constant Natural := Ada.Strings.Fixed.Index (V (C1 + 1 .. V'Last), ",");
            begin
               Cfg.Orbit_Set := True;
               Cfg.Orbit_Az := Long_Float'Value (V (V'First .. C1 - 1));
               Cfg.Orbit_El := Long_Float'Value (V (C1 + 1 .. C2 - 1));
               Cfg.Orbit_Dist := Long_Float'Value (V (C2 + 1 .. V'Last));
            end;
         elsif A = "--walk" then
            --  secret: start on foot at Scaniabadet, Malmö, looking out over the Sound
            Cfg.Walk_Start := True;
            Cfg.Use_Pos := True;
            Cfg.Pos_Lat := 55.61743;
            Cfg.Pos_Lon := 12.97445;
            Cfg.Pos_Hdg := 294.0;
            Cfg.Air_Ft := 0.0;
         elsif A = "--auto-takeoff" then
            Cfg.Auto_Takeoff := True;        --  for recordings (not in the usage text)
         elsif A = "--fail" then
            --  for recordings and tests (not in the usage text): fails after take-off
            declare
               F : constant String := Next;
            begin
               Failures.Arm ((if F = "fire" then Failures.Engine_Fire elsif F = "hydraulics" then Failures.Hydraulics
                              else Failures.Engine), Failures.After_Takeoff);
            end;
         elsif A = "--mission" then
            Cfg.Mission := To_Unbounded_String (Next);
            if To_String (Cfg.Mission) /= "julgran"
              and then not (Length (Cfg.Mission) = 9 and then Element (Cfg.Mission, 5) = '-')
              and then not (for some K in Landing_Challenge.All_Challenges'Range =>
                              To_String (Cfg.Mission) = "landing-" & Ada.Strings.Fixed.Trim (K'Image, Ada.Strings.Left))
              and then not (for some K in Heli_Missions.All_Missions'Range =>
                              To_String (Cfg.Mission) = "heli-" & Ada.Strings.Fixed.Trim (K'Image, Ada.Strings.Left))
            then
               Put_Line ("--mission: unknown mission (julgran, a flight with ATC: EKCH-ESDF,"
                         & " landing-1 .. landing-10, or heli-1 .. heli-4)");
               GNAT.OS_Lib.OS_Exit (1);
            end if;
         elsif A = "--orbit-rate" then
            Cfg.Orbit_Rate := Long_Float'Value (Next);
         elsif A = "--movie" then
            declare
               V  : constant String := Next;
               C1 : constant Natural := Ada.Strings.Fixed.Index (V, ",");
            begin
               if C1 = 0 then
                  Cfg.Movie_S := Long_Float'Value (V);
               else
                  Cfg.Movie_S := Long_Float'Value (V (V'First .. C1 - 1));
                  Cfg.Movie_Fps := Long_Float'Value (V (C1 + 1 .. V'Last));
               end if;
            end;
         elsif A = "--traffic" then
            declare
               Err : constant String := Activity.Apply (Next);
            begin
               if Err /= "" then
                  Put_Line ("--traffic: " & Err);
                  GNAT.OS_Lib.OS_Exit (1);
               end if;
            end;
         elsif A = "--no-osm" then
            Cfg.No_OSM := True;
         elsif A = "--no-sound" then
            Cfg.No_Sound := True;
         elsif A = "--time-offset" then
            Cfg.Time_Offset_H := Long_Float'Value (Next);
         else
            Usage;
            GNAT.OS_Lib.OS_Exit (1);
         end if;
      end;
      I := I + 1;
   end loop;

   --  julgransflygning: start near the formation (in a Gripen-class fighter, or on foot with --walk)
   if To_String (Cfg.Mission) = "julgran" and then not Cfg.Walk_Start then
      Cfg.Use_Pos := False;
      Cfg.Airport := To_Unbounded_String ("ESDF");      --  Ronneby
      Cfg.Runway := Null_Unbounded_String;
      Cfg.Air_Ft := 0.0;
      Cfg.Aircraft_Id := To_Unbounded_String ("gripen");
   end if;
   --  a flight with ATC (EKCH-ESDF): on the departure runway
   if Length (Cfg.Mission) in 9 .. 10 and then Slice (Cfg.Mission, 1, 8) = "landing-" then
      declare
         C : Landing_Challenge.Challenge renames
           Landing_Challenge.All_Challenges (Positive'Value (Slice (Cfg.Mission, 9, Length (Cfg.Mission))));
      begin
         Cfg.Airport := To_Unbounded_String (C.Airport.all);
         Cfg.Runway := To_Unbounded_String (C.Runway.all);
         Cfg.Air_Ft := 0.0;
      end;
   elsif Length (Cfg.Mission) = 6 and then Slice (Cfg.Mission, 1, 5) = "heli-" then
      Cfg.Use_Pos := False;
      Cfg.Airport := To_Unbounded_String
        (Heli_Missions.All_Missions (Positive'Value (Slice (Cfg.Mission, 6, 6))).Airport.all);
      Cfg.Runway := Null_Unbounded_String;
      Cfg.Air_Ft := 0.0;
      Cfg.Aircraft_Id := To_Unbounded_String ("heli");
   elsif Length (Cfg.Mission) = 9 then
      Cfg.Use_Pos := False;
      Cfg.Airport := To_Unbounded_String (Slice (Cfg.Mission, 1, 4));
      Cfg.Runway := Null_Unbounded_String;
      Cfg.Air_Ft := 0.0;
   end if;
   Sim.Init (Cfg);

   --  OpenGL output uses GLX directly (fast path); on Wayland run through XWayland
   Ada.Environment_Variables.Set ("GDK_BACKEND", "x11");
   Gtk.Main.Init;
   Gtk_New (Win);
   Win.Set_Title ("Ada Flight Simulator");
   Win.Set_Default_Size (Glib.Gint (Win_W), Glib.Gint (Win_H));
   Win.On_Destroy (Handle_Destroy'Unrestricted_Access);
   Win.On_Key_Press_Event (On_Key_Press'Unrestricted_Access);
   Win.On_Key_Release_Event (On_Key_Release'Unrestricted_Access);

   Gtk_New_Vbox (Vbox, Homogeneous => False, Spacing => 0);
   Win.Add (Vbox);
   Vbox.Pack_Start (Menus.Build (Win), False, False, 0);

   Gtk_New (Area);
   Area.Set_App_Paintable (True);
   Gtk_Extras.Set_Double_Buffered (Area, False);
   Area.On_Realize (Handle_Realize'Unrestricted_Access, After => True);
   Area.On_Size_Allocate (Handle_Size'Unrestricted_Access);
   Vbox.Pack_Start (Area, True, True, 0);

   Gtk_Extras.Add_Tick (Area, Handle_Tick'Unrestricted_Access);
   Win.Show_All;
   Gtk.Main.Main;

   Sim.Shutdown;
   GNAT.OS_Lib.OS_Exit (0);   --  do not wait for in-flight downloads
end Flightsim;
