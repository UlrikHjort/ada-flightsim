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
