--  Screenshots (PNG) and video recording (MP4 via ffmpeg, with the
--  simulator's sound) of the rendered frame, HUD included.
--  Files go to captures/.
package Capture is
   procedure Request_Screenshot;
   procedure Request_Screenshot (Path : String);   --  to this file
   function Saved_Count return Natural;            --  screenshots written so far
   procedure Toggle_Recording;
   function Recording return Boolean;
   function Recording_Seconds return Long_Float;

   --  Call after the frame is rendered, before the buffer swap (GL context current)
   procedure After_Render (Width, Height : Integer; Dt : Long_Float);

   --  Short status text for the HUD ("" when nothing to show)
   function Message return String;

   procedure Shutdown;   --  finish a running recording
end Capture;
