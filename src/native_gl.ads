--  OpenGL output through a native X11 child window and GLX (see glx_shim.c)
with Gtk.Widget;

package Native_GL is
   --  Create the GL window inside a realized widget.  "" on success, else an error.
   function Create (Widget : access Gtk.Widget.Gtk_Widget_Record'Class;
                    Width, Height : Integer; Samples : Natural := 4) return String;
   procedure Make_Current;
   procedure Swap;
   procedure Resize (Width, Height : Integer);
end Native_GL;
