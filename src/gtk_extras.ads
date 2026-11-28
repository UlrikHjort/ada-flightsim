--  Small GTK3 bindings missing from (or awkward in) GtkAda 21
with Gtk.Widget;

package Gtk_Extras is
   --  Called once per display frame with the frame time in microseconds
   type Tick_Callback is access procedure (Frame_Time_Us : Long_Long_Integer);
   procedure Add_Tick (Widget : access Gtk.Widget.Gtk_Widget_Record'Class; Cb : Tick_Callback);

   --  Stop GTK from painting the widget (we draw it with OpenGL ourselves)
   procedure Set_Double_Buffered (Widget : access Gtk.Widget.Gtk_Widget_Record'Class; Value : Boolean);
end Gtk_Extras;
