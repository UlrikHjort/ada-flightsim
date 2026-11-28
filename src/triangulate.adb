-- ***************************************************************************
--                    Ada Flight Simulator - Triangulate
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

package body Triangulate is

   function Area (P : Point2_Array) return Real is
      S : Real := 0.0;
      J : Positive := P'Last;
   begin
      for I in P'Range loop
         S := S + (P (J).X * P (I).Y - P (I).X * P (J).Y);
         J := I;
      end loop;
      return S / 2.0;
   end Area;

   function Cross (O, A, B : Point2) return Real is
     ((A.X - O.X) * (B.Y - O.Y) - (A.Y - O.Y) * (B.X - O.X));

   function Same (P, Q : Point2) return Boolean is (P.X = Q.X and then P.Y = Q.Y);

   --  points coinciding with a triangle corner (bridge duplicates) do not block an ear
   function Inside (P, A, B, C : Point2) return Boolean is
     (not (Same (P, A) or else Same (P, B) or else Same (P, C))
      and then Cross (A, B, P) >= 0.0 and then Cross (B, C, P) >= 0.0 and then Cross (C, A, P) >= 0.0);

   procedure Run (P : Point2_Array; Result : out Tri_Vectors.Vector) is
      N    : Natural := P'Length;
      Idx  : array (1 .. P'Length) of Positive;
      CCW  : constant Boolean := Area (P) > 0.0;
      Guard : Natural := 0;
      I    : Positive := 1;
   begin
      Result.Clear;
      if N < 3 then
         return;
      end if;
      for K in Idx'Range loop
         Idx (K) := (if CCW then P'First + K - 1 else P'Last - K + 1);
      end loop;
      while N > 3 and then Guard < 2 * N loop
         declare
            Ip : constant Positive := (if I = 1 then N else I - 1);
            In_N : constant Positive := (if I = N then 1 else I + 1);
            A  : constant Point2 := P (Idx (Ip));
            B  : constant Point2 := P (Idx (I));
            C  : constant Point2 := P (Idx (In_N));
            Ear : Boolean := Cross (A, B, C) > 1.0E-9;
         begin
            if Ear then
               for K in 1 .. N loop
                  if K /= Ip and then K /= I and then K /= In_N
                    and then Inside (P (Idx (K)), A, B, C)
                  then
                     Ear := False;
                     exit;
                  end if;
               end loop;
            end if;
            if Ear then
               Result.Append ((Idx (Ip), Idx (I), Idx (In_N)));
               for K in I .. N - 1 loop
                  Idx (K) := Idx (K + 1);
               end loop;
               N := N - 1;
               Guard := 0;
               if I > N then
                  I := 1;
               end if;
            else
               I := (if I = N then 1 else I + 1);
               Guard := Guard + 1;
            end if;
         end;
      end loop;
      if N = 3 then
         Result.Append ((Idx (1), Idx (2), Idx (3)));
      end if;
   end Run;
   function Ring_Area (R : Point_Vectors.Vector) return Real is
      S : Real := 0.0;
      J : Positive := R.Last_Index;
   begin
      for I in R.First_Index .. R.Last_Index loop
         S := S + (R (J).X * R (I).Y - R (I).X * R (J).Y);
         J := I;
      end loop;
      return S / 2.0;
   end Ring_Area;

   function Reversed (R : Point_Vectors.Vector) return Point_Vectors.Vector is
      V : Point_Vectors.Vector;
   begin
      for I in reverse R.First_Index .. R.Last_Index loop
         V.Append (R (I));
      end loop;
      return V;
   end Reversed;

   --  proper segment intersection (shared endpoints do not count)
   function Crosses (A, B, C, D : Point2) return Boolean is
      D1 : constant Real := Cross (C, D, A);
      D2 : constant Real := Cross (C, D, B);
      D3 : constant Real := Cross (A, B, C);
      D4 : constant Real := Cross (A, B, D);
   begin
      if Same (A, C) or else Same (A, D) or else Same (B, C) or else Same (B, D) then
         return False;
      end if;
      return ((D1 > 0.0 and D2 < 0.0) or (D1 < 0.0 and D2 > 0.0))
        and then ((D3 > 0.0 and D4 < 0.0) or (D3 < 0.0 and D4 > 0.0));
   end Crosses;

   procedure Run_With_Holes (Outer : Point_Vectors.Vector; Holes : Ring_Vectors.Vector;
                             Points : out Point_Vectors.Vector; Result : out Tri_Vectors.Vector) is
      Merged : Point_Vectors.Vector :=
        (if Ring_Area (Outer) < 0.0 then Reversed (Outer) else Outer);   --  outer ring CCW
      Pending : Ring_Vectors.Vector;
   begin
      Result.Clear;
      Points.Clear;
      if Natural (Merged.Length) < 3 then
         return;
      end if;
      for H of Holes loop
         if Natural (H.Length) >= 3 then
            Pending.Append (if Ring_Area (H) > 0.0 then Reversed (H) else H);   --  holes CW
         end if;
      end loop;
      --  bridge holes right-to-left (largest max-x first)
      while not Pending.Is_Empty loop
         declare
            Best_H : Positive := Pending.First_Index;
            Best_X : Real := Real'First;
         begin
            for K in Pending.First_Index .. Pending.Last_Index loop
               for P of Pending (K) loop
                  if P.X > Best_X then
                     Best_X := P.X;
                     Best_H := K;
                  end if;
               end loop;
            end loop;
            declare
               H  : constant Point_Vectors.Vector := Pending (Best_H);
               Mi : Positive := H.First_Index;
               Pi : Natural := 0;
               Best_D : Real := Real'Last;
            begin
               for I in H.First_Index .. H.Last_Index loop
                  if H (I).X > H (Mi).X then
                     Mi := I;
                  end if;
               end loop;
               --  nearest outer vertex that can be reached without crossing an edge
               for I in Merged.First_Index .. Merged.Last_Index loop
                  declare
                     D : constant Real := (Merged (I).X - H (Mi).X) ** 2 + (Merged (I).Y - H (Mi).Y) ** 2;
                     Ok : Boolean := D < Best_D;
                  begin
                     if Ok then
                        for J in Merged.First_Index .. Merged.Last_Index loop
                           declare
                              Jn : constant Positive := (if J = Merged.Last_Index then Merged.First_Index else J + 1);
                           begin
                              if Crosses (H (Mi), Merged (I), Merged (J), Merged (Jn)) then
                                 Ok := False;
                                 exit;
                              end if;
                           end;
                        end loop;
                     end if;
                     if Ok then
                        Best_D := D;
                        Pi := I;
                     end if;
                  end;
               end loop;
               if Pi = 0 then        --  fall back to the nearest vertex
                  for I in Merged.First_Index .. Merged.Last_Index loop
                     declare
                        D : constant Real := (Merged (I).X - H (Mi).X) ** 2 + (Merged (I).Y - H (Mi).Y) ** 2;
                     begin
                        if Pi = 0 or else D < Best_D then
                           Best_D := D;
                           Pi := I;
                        end if;
                     end;
                  end loop;
               end if;
               declare
                  New_Ring : Point_Vectors.Vector;
               begin
                  for I in Merged.First_Index .. Pi loop
                     New_Ring.Append (Merged (I));
                  end loop;
                  for K in 0 .. Natural (H.Length) loop      --  around the hole back to M
                     New_Ring.Append (H (H.First_Index + (Mi - H.First_Index + K) mod Natural (H.Length)));
                  end loop;
                  for I in Pi .. Merged.Last_Index loop
                     New_Ring.Append (Merged (I));
                  end loop;
                  Merged := New_Ring;
               end;
            end;
            Pending.Delete (Best_H);
         end;
      end loop;
      Points := Merged;
      declare
         Arr : Point2_Array (1 .. Natural (Merged.Length));
      begin
         for I in Arr'Range loop
            Arr (I) := Merged (Merged.First_Index + I - 1);
         end loop;
         Run (Arr, Result);
      end;
   end Run_With_Holes;
end Triangulate;
