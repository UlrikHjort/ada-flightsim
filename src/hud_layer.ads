--  Draws the Cairo HUD into an offscreen image and composites it with
--  OpenGL as the last pass.  (A GTK overlay widget on top of the GL area
--  forces a slow CPU compositing path in GTK3; this keeps 60 fps.)
package HUD_Layer is
   procedure Init_GL;
   procedure Draw (Width, Height : Integer);
end HUD_Layer;
