with Ada.Text_IO; use Ada.Text_IO;
with Net; with Airports; with Terrain;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
procedure Elev_Test is
   package R_IO is new Float_IO (Long_Float);
begin
   Net.Init;
   Airports.Load ("cache");
   declare
      I : constant Natural := Airports.Find ("EKCH");
      A : constant Airports.Airport := Airports.All_Airports (I);
   begin
      Put ("EKCH elev_m="); R_IO.Put (A.Elev_M, 4, 2, 0); New_Line;
      for R in A.First_Rwy .. A.Last_Rwy loop
         declare
            W : constant Airports.Runway := Airports.All_Runways (R);
         begin
            Put (To_String (W.Le.Ident) & "/" & To_String (W.He.Ident) & " le_elev=");
            R_IO.Put (W.Le.Elev_M, 4, 2, 0); Put (" he_elev="); R_IO.Put (W.He.Elev_M, 4, 2, 0);
            Put (" len="); R_IO.Put (W.Length_M, 5, 0, 0); New_Line;
         end;
      end loop;
   end;
   Airports.Register_Flat_Zones;
   Put ("sample with zones at 55.6179 12.656: ");
   R_IO.Put (Terrain.Sample_Elevation (55.6179, 12.656), 4, 2, 0); New_Line;
   Put ("raw sample Amager 55.65 12.60: ");
   R_IO.Put (Terrain.Sample_Elevation (55.65, 12.60), 4, 2, 0); New_Line;
end Elev_Test;
