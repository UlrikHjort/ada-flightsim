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

--  Small GTK3 bindings missing from (or awkward in) GtkAda 21
with Gtk.Widget;

package Gtk_Extras is
   --  Called once per display frame with the frame time in microseconds
   type Tick_Callback is access procedure (Frame_Time_Us : Long_Long_Integer);
   procedure Add_Tick (Widget : access Gtk.Widget.Gtk_Widget_Record'Class; Cb : Tick_Callback);

   --  Stop GTK from painting the widget (we draw it with OpenGL ourselves)
   procedure Set_Double_Buffered (Widget : access Gtk.Widget.Gtk_Widget_Record'Class; Value : Boolean);
end Gtk_Extras;
