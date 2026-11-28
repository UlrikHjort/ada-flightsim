-- ***************************************************************************
--                        Ada Flight Simulator - MVT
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

with Ada.Streams;            use Ada.Streams;
with Ada.Streams.Stream_IO;
with Ada.Directories;
with Ada.Strings.Fixed;
with Interfaces;             use Interfaces;

package body MVT is

   subtype U64 is Unsigned_64;

   function Get (F : Feature; Key : String; Default : String := "") return String is
   begin
      for A of F.Attrs loop
         if To_String (A.Key) = Key then
            return To_String (A.Value);
         end if;
      end loop;
      return Default;
   end Get;

   function Get_Num (F : Feature; Key : String; Default : Real) return Real is
      S : constant String := Get (F, Key);
   begin
      if S = "" then
         return Default;
      end if;
      return Real'Value (S);
   exception
      when Constraint_Error => return Default;
   end Get_Num;

   function Read_File (Path : String) return Byte_Array_Access is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      if not Ada.Directories.Exists (Path) then
         return null;
      end if;
      Open (F, In_File, Path);
      declare
         N : constant Natural := Natural (Size (F));
         R : constant Byte_Array_Access := new Byte_Array (0 .. N - 1);
         Buf : Stream_Element_Array (1 .. Stream_Element_Offset (N));
         Last : Stream_Element_Offset;
      begin
         Read (F, Buf, Last);
         Close (F);
         for I in 0 .. Natural (Last) - 1 loop
            R (I) := Unsigned_8 (Buf (Stream_Element_Offset (I + 1)));
         end loop;
         return R;
      end;
   end Read_File;

   ------------------------------------------------------------------
   --  protobuf primitives over a slice Data (First .. Last)
   ------------------------------------------------------------------
   procedure Varint (Data : Byte_Array; Pos : in out Natural; V : out U64) is
      Shift : Natural := 0;
      B : Unsigned_8;
   begin
      V := 0;
      loop
         B := Data (Pos);
         Pos := Pos + 1;
         V := V or Shift_Left (U64 (B and 16#7F#), Shift);
         exit when (B and 16#80#) = 0;
         Shift := Shift + 7;
         exit when Shift > 63;
      end loop;
   end Varint;

   function Zigzag (V : U64) return Long_Long_Integer is
     (if (V and 1) = 0 then Long_Long_Integer (V / 2) else -Long_Long_Integer (V / 2) - 1);

   --  skip a field of wire type T
   procedure Skip (Data : Byte_Array; Pos : in out Natural; T : U64) is
      V : U64;
   begin
      case T is
         when 0 => Varint (Data, Pos, V);
         when 1 => Pos := Pos + 8;
         when 2 => Varint (Data, Pos, V); Pos := Pos + Natural (V);
         when 5 => Pos := Pos + 4;
         when others => raise Constraint_Error with "bad wire type";
      end case;
   end Skip;

   function Str (Data : Byte_Array; First, Len : Natural) return String is
      S : String (1 .. Len);
   begin
      for I in 1 .. Len loop
         S (I) := Character'Val (Data (First + I - 1));
      end loop;
      return S;
   end Str;

   function Img (X : Real) return String is
      S : constant String := Ada.Strings.Fixed.Trim (Real'Image (X), Ada.Strings.Both);
   begin
      if X = Real'Floor (X) and then abs X < 1.0E15 then
         return Ada.Strings.Fixed.Trim (Long_Long_Integer'Image (Long_Long_Integer (X)), Ada.Strings.Both);
      end if;
      return S;
   end Img;

   --  Value message -> text
   function Value_Text (Data : Byte_Array; First, Last : Natural) return String is
      Pos : Natural := First;
      Key, V : U64;
   begin
      while Pos <= Last loop
         Varint (Data, Pos, Key);
         case Key / 8 is
            when 1 =>      --  string
               Varint (Data, Pos, V);
               return Str (Data, Pos, Natural (V));
            when 2 =>      --  float
               declare
                  Bits : Unsigned_32 := 0;
                  F : Float;
                  for F'Address use Bits'Address;
                  pragma Import (Ada, F);
               begin
                  for I in 0 .. 3 loop
                     Bits := Bits or Shift_Left (Unsigned_32 (Data (Pos + I)), 8 * I);
                  end loop;
                  return Img (Real (F));
               end;
            when 3 =>      --  double
               declare
                  Bits : Unsigned_64 := 0;
                  D : Long_Float;
                  for D'Address use Bits'Address;
                  pragma Import (Ada, D);
               begin
                  for I in 0 .. 7 loop
                     Bits := Bits or Shift_Left (Unsigned_64 (Data (Pos + I)), 8 * I);
                  end loop;
                  return Img (D);
               end;
            when 4 | 5 =>  --  int / uint
               Varint (Data, Pos, V);
               return Ada.Strings.Fixed.Trim (Long_Long_Integer'Image (Long_Long_Integer (V and 16#7FFF_FFFF_FFFF_FFFF#)),
                                              Ada.Strings.Both);
            when 6 =>      --  sint
               Varint (Data, Pos, V);
               return Ada.Strings.Fixed.Trim (Long_Long_Integer'Image (Zigzag (V)), Ada.Strings.Both);
            when 7 =>      --  bool
               Varint (Data, Pos, V);
               return (if V /= 0 then "true" else "false");
            when others =>
               Skip (Data, Pos, Key and 7);
         end case;
      end loop;
      return "";
   end Value_Text;

   package String_Vectors is new Ada.Containers.Vectors (Natural, Unbounded_String);

   function Signed_Area (R : Point_Vectors.Vector) return Real is
      S : Real := 0.0;
      J : Positive := R.Last_Index;
   begin
      for I in R.First_Index .. R.Last_Index loop
         S := S + (R (J).X * R (I).Y - R (I).X * R (J).Y);
         J := I;
      end loop;
      return S / 2.0;
   end Signed_Area;

   procedure Decode_Geometry (Data : Byte_Array; First, Last : Natural; F : in out Feature) is
      Pos : Natural := First;
      X, Y : Long_Long_Integer := 0;
      Cmd : U64;
      Ring : Point_Vectors.Vector;
      procedure Flush_Ring is
      begin
         if Natural (Ring.Length) = 0 then
            return;
         end if;
         case F.Kind is
            when Line =>
               if Natural (Ring.Length) >= 2 then
                  F.Lines.Append (Ring);
               end if;
            when Polygon =>
               if Natural (Ring.Length) >= 3 then
                  declare
                     A : constant Real := Signed_Area (Ring);
                  begin
                     if A > 0.0 then           --  exterior ring (MVT 2 convention)
                        F.Polys.Append ((Outer => Ring, Holes => Ring_Vectors.Empty_Vector));
                     elsif A < 0.0 and then not F.Polys.Is_Empty then
                        F.Polys.Reference (F.Polys.Last_Index).Holes.Append (Ring);
                     end if;
                  end;
               end if;
            when others =>
               null;
         end case;
         Ring.Clear;
      end Flush_Ring;
   begin
      while Pos <= Last loop
         Varint (Data, Pos, Cmd);
         declare
            Id    : constant U64 := Cmd and 7;
            Count : constant Natural := Natural (Cmd / 8);
            Dx, Dy : U64;
         begin
            case Id is
               when 1 | 2 =>     --  MoveTo / LineTo
                  for K in 1 .. Count loop
                     Varint (Data, Pos, Dx);
                     Varint (Data, Pos, Dy);
                     X := X + Zigzag (Dx);
                     Y := Y + Zigzag (Dy);
                     if Id = 1 then
                        if F.Kind = Point then
                           F.Points.Append ((Real (X), Real (Y)));
                        else
                           Flush_Ring;
                        end if;
                     end if;
                     if F.Kind /= Point then
                        Ring.Append ((Real (X), Real (Y)));
                     end if;
                  end loop;
               when 7 =>         --  ClosePath
                  Flush_Ring;
               when others =>
                  return;        --  malformed geometry: keep what we have
            end case;
         end;
      end loop;
      Flush_Ring;
   end Decode_Geometry;

   function In_List (Name, Wanted : String) return Boolean is
   begin
      if Wanted = "" then
         return True;
      end if;
      return Ada.Strings.Fixed.Index ("," & Wanted & ",", "," & Name & ",") > 0;
   end In_List;

   procedure Decode_Layer (Data : Byte_Array; First, Last : Natural; Wanted : String;
                           Handler : not null access procedure (Layer : String; F : Feature)) is
      Pos : Natural := First;
      Key, Len : U64;
      Name : Unbounded_String;
      Keys, Values : String_Vectors.Vector;
      Extent : Real := 4096.0;
      type Span is record
         First, Last : Natural;
      end record;
      package Span_Vectors is new Ada.Containers.Vectors (Positive, Span);
      Features : Span_Vectors.Vector;
   begin
      --  first pass: name, keys, values, extent and feature positions
      while Pos <= Last loop
         Varint (Data, Pos, Key);
         case Key / 8 is
            when 1 =>
               Varint (Data, Pos, Len);
               Name := To_Unbounded_String (Str (Data, Pos, Natural (Len)));
               Pos := Pos + Natural (Len);
            when 2 =>
               Varint (Data, Pos, Len);
               Features.Append ((Pos, Pos + Natural (Len) - 1));
               Pos := Pos + Natural (Len);
            when 3 =>
               Varint (Data, Pos, Len);
               Keys.Append (To_Unbounded_String (Str (Data, Pos, Natural (Len))));
               Pos := Pos + Natural (Len);
            when 4 =>
               Varint (Data, Pos, Len);
               Values.Append (To_Unbounded_String (Value_Text (Data, Pos, Pos + Natural (Len) - 1)));
               Pos := Pos + Natural (Len);
            when 5 =>
               Varint (Data, Pos, Len);
               Extent := Real (Len);
            when others =>
               Skip (Data, Pos, Key and 7);
         end case;
         exit when Key / 8 = 1 and then not In_List (To_String (Name), Wanted);
      end loop;
      if not In_List (To_String (Name), Wanted) then
         return;
      end if;

      for S of Features loop
         declare
            F : Feature;
            P : Natural := S.First;
            Geo_First, Geo_Last : Natural := 0;
            Has_Geo : Boolean := False;
         begin
            F.Extent := Extent;
            while P <= S.Last loop
               Varint (Data, P, Key);
               case Key / 8 is
                  when 2 =>      --  tags (packed key/value index pairs)
                     Varint (Data, P, Len);
                     declare
                        E : constant Natural := P + Natural (Len) - 1;
                        K, V : U64;
                     begin
                        while P <= E loop
                           Varint (Data, P, K);
                           Varint (Data, P, V);
                           if Natural (K) <= Keys.Last_Index and then Natural (V) <= Values.Last_Index then
                              F.Attrs.Append ((Keys (Natural (K)), Values (Natural (V))));
                           end if;
                        end loop;
                     end;
                  when 3 =>
                     Varint (Data, P, Len);
                     F.Kind := (case Len is when 1 => Point, when 2 => Line, when 3 => Polygon,
                                when others => Unknown);
                  when 4 =>
                     Varint (Data, P, Len);
                     Geo_First := P;
                     Geo_Last := P + Natural (Len) - 1;
                     Has_Geo := True;
                     P := P + Natural (Len);
                  when others =>
                     Skip (Data, P, Key and 7);
               end case;
            end loop;
            if Has_Geo and then F.Kind /= Unknown then
               Decode_Geometry (Data, Geo_First, Geo_Last, F);
               Handler (To_String (Name), F);
            end if;
         end;
      end loop;
   end Decode_Layer;

   procedure Decode (Data : Byte_Array; Wanted : String; Handler : not null access
                       procedure (Layer : String; F : Feature)) is
      Pos : Natural := Data'First;
      Key, Len : U64;
   begin
      while Pos <= Data'Last loop
         Varint (Data, Pos, Key);
         if Key / 8 = 3 and then (Key and 7) = 2 then
            Varint (Data, Pos, Len);
            Decode_Layer (Data, Pos, Pos + Natural (Len) - 1, Wanted, Handler);
            Pos := Pos + Natural (Len);
         else
            Skip (Data, Pos, Key and 7);
         end if;
      end loop;
   end Decode;
end MVT;
