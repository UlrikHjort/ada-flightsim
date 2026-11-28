--  Menu bar and dialogs: location, date & time, weather, joystick calibration,
--  view, capture and sound settings.
with Gtk.Window;
with Gtk.Menu_Bar;

package Menus is
   function Build (Win : Gtk.Window.Gtk_Window) return Gtk.Menu_Bar.Gtk_Menu_Bar;
end Menus;
