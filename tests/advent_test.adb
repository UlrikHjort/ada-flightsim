--  Øresund Bridge advent lights: number of lit pylon tops for given dates
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Math3D; use Math3D;
with Scenery;

procedure Advent_Test is
   Epoch : constant Time := Formatting.Time_Of (2000, 1, 1, 12, 0, 0);
   Failed : Natural := 0;
   --  Hour in UTC
   procedure Check (Y, M, D, Hour : Integer; Expect : Natural) is
      T : constant Time := Formatting.Time_Of (Year_Number (Y), Month_Number (M), Day_Number (D),
                                               Formatting.Hour_Number (Hour), 0, 0);
      N : constant Natural := Scenery.Advent_Candles (Real (T - Epoch));
   begin
      Put_Line (Y'Image & M'Image & D'Image & Hour'Image & "h UTC ->" & N'Image
                & (if N = Expect then "" else "   FAIL, expected" & Expect'Image));
      if N /= Expect then
         Failed := Failed + 1;
      end if;
   end Check;
begin
   --  2026: Advent Sundays 29 Nov, 6, 13, 20 Dec
   --  lit 15:00 - 08:00 local (UTC+1); a night counts from the evening it started
   Check (2026, 11, 28, 22, 0);
   Check (2026, 11, 28, 23, 0);    --  00:00 local Sunday 29 Nov: still Saturday's night
   Check (2026, 11, 29, 13, 0);    --  14:00 local on the 1st Advent: daylight, off
   Check (2026, 11, 29, 14, 1);    --  15:00 local: the first candle lights
   Check (2026, 11, 30, 6, 1);     --  07:00 local Monday: still burning
   Check (2026, 11, 30, 7, 0);     --  08:00 local: off for the day
   Check (2026, 12, 10, 11, 0);    --  noon: off
   Check (2026, 12, 5, 18, 1);
   Check (2026, 12, 6, 18, 2);
   Check (2026, 12, 13, 18, 3);
   Check (2026, 12, 19, 18, 3);
   Check (2026, 12, 20, 18, 4);
   Check (2026, 12, 31, 18, 4);
   Check (2027, 1, 1, 18, 4);
   Check (2027, 1, 1, 11, 0);      --  noon on 1 January: off
   Check (2027, 1, 2, 6, 4);       --  07:00 local 2 January: the last night ends
   Check (2027, 1, 2, 7, 0);
   Check (2027, 1, 2, 18, 0);
   Check (2027, 6, 1, 12, 0);
   --  2023: 24 Dec was a Sunday, so it was the 4th Advent; the 1st was 3 Dec
   Check (2023, 12, 2, 18, 0);
   Check (2023, 12, 3, 18, 1);
   Check (2023, 12, 24, 18, 4);
   --  2025: 30 Nov, 7, 14, 21 Dec
   Check (2025, 11, 30, 18, 1);
   Check (2025, 12, 21, 18, 4);
   if Failed = 0 then
      Put_Line ("advent_test: all passed");
   else
      Put_Line ("advent_test:" & Failed'Image & " FAILED");
      raise Program_Error;
   end if;
end Advent_Test;
