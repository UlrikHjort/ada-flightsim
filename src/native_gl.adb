-- ***************************************************************************
--                     Ada Flight Simulator - Native_GL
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

package body Native_GL is

   function Get_Window (W : System.Address) return System.Address;
   pragma Import (C, Get_Window, "gtk_widget_get_window");
   function Ensure_Native (W : System.Address) return int;
   pragma Import (C, Ensure_Native, "gdk_window_ensure_native");
   function Get_Xid (W : System.Address) return unsigned_long;
   pragma Import (C, Get_Xid, "gdk_x11_window_get_xid");
   function Get_Display (W : System.Address) return System.Address;
   pragma Import (C, Get_Display, "gdk_window_get_display");
   function Get_XDisplay (D : System.Address) return System.Address;
   pragma Import (C, Get_XDisplay, "gdk_x11_display_get_xdisplay");

   function C_Create (Dpy : System.Address; Parent : unsigned_long; W, H, Samples : int) return int;
   pragma Import (C, C_Create, "glx_create");
   procedure C_Make_Current;
   pragma Import (C, C_Make_Current, "glx_make_current");
   procedure C_Swap;
   pragma Import (C, C_Swap, "glx_swap");
   procedure C_Resize (W, H : int);
   pragma Import (C, C_Resize, "glx_resize");

   function Create (Widget : access Gtk.Widget.Gtk_Widget_Record'Class;
                    Width, Height : Integer; Samples : Natural := 4) return String is
      Gdk_Win : constant System.Address := Get_Window (Widget.Get_Object);
   begin
      if Gdk_Win = Null_Address then
         return "widget has no window";
      end if;
      if Ensure_Native (Gdk_Win) = 0 then
         return "could not create a native window";
      end if;
      declare
         Rc : constant int := C_Create (Get_XDisplay (Get_Display (Gdk_Win)), Get_Xid (Gdk_Win),
                                        int (Width), int (Height), int (Samples));
      begin
         return (if Rc = 0 then "" else "GLX setup failed, code" & int'Image (Rc));
      end;
   end Create;

   procedure Make_Current is
   begin
      C_Make_Current;
   end Make_Current;

   procedure Swap is
   begin
      C_Swap;
   end Swap;

   procedure Resize (Width, Height : Integer) is
   begin
      C_Resize (int (Width), int (Height));
   end Resize;
end Native_GL;
