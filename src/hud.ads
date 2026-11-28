--  2D overlay drawn with Cairo: six-pack instrument panel, weather text,
--  status and help.
with Cairo;

package HUD is
   procedure Draw (Cr : Cairo.Cairo_Context; Width, Height : Integer);
end HUD;
