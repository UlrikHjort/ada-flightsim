--  Procedural 3D models of the aircraft (seen in external views).
--  The shape is chosen by the aircraft file ("shape c172" / "shape f16").
with Math3D; use Math3D;
with Aircraft;

package Plane_Model is
   procedure Init_GL;
   --  Body_To_ECEF: rotation body -> ECEF; Pos: CG position in ECEF
   procedure Draw (Pos : Vec3; Body_To_ECEF : Mat3; S : Aircraft.State; Prop_Angle : Real);
end Plane_Model;
