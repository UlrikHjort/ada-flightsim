-- ***************************************************************************
--                    Ada Flight Simulator - Gtk_Extras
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

with Interfaces.C; use Interfaces.C;
with System;       use System;

package body Gtk_Extras is

   type C_Tick is access function (W, Clock, Data : System.Address) return int;
   pragma Convention (C, C_Tick);
   function C_Add_Tick (W : System.Address; Cb : C_Tick; Data, Notify : System.Address) return unsigned;
   pragma Import (C, C_Add_Tick, "gtk_widget_add_tick_callback");
   function C_Frame_Time (Clock : System.Address) return Long_Long_Integer;
   pragma Import (C, C_Frame_Time, "gdk_frame_clock_get_frame_time");
   procedure C_Set_Double_Buffered (W : System.Address; V : int);
   pragma Import (C, C_Set_Double_Buffered, "gtk_widget_set_double_buffered");

   Tick_Cb : Tick_Callback;

   function T_Tick (W, Clock, Data : System.Address) return int;
   pragma Convention (C, T_Tick);
   function T_Tick (W, Clock, Data : System.Address) return int is
      pragma Unreferenced (W, Data);
   begin
      Tick_Cb (C_Frame_Time (Clock));
      return 1;   --  G_SOURCE_CONTINUE
   end T_Tick;

   procedure Add_Tick (Widget : access Gtk.Widget.Gtk_Widget_Record'Class; Cb : Tick_Callback) is
      Id : unsigned;
   begin
      Tick_Cb := Cb;
      Id := C_Add_Tick (Widget.Get_Object, T_Tick'Access, Null_Address, Null_Address);
      pragma Unreferenced (Id);
   end Add_Tick;

   procedure Set_Double_Buffered (Widget : access Gtk.Widget.Gtk_Widget_Record'Class; Value : Boolean) is
   begin
      C_Set_Double_Buffered (Widget.Get_Object, Boolean'Pos (Value));
   end Set_Double_Buffered;
end Gtk_Extras;
