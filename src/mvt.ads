--  Mapbox Vector Tile (MVT 2.x) decoder: protobuf layers -> features with
--  attributes and geometry in tile units (0 .. Extent, y pointing down).
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Image_IO;               use Image_IO;
with Triangulate;            use Triangulate;
with Math3D;                 use Math3D;

package MVT is

   type Geom_Kind is (Unknown, Point, Line, Polygon);

   type Attribute is record
      Key, Value : Unbounded_String;
   end record;
   package Attr_Vectors is new Ada.Containers.Vectors (Positive, Attribute);

   type Poly is record
      Outer : Point_Vectors.Vector;
      Holes : Ring_Vectors.Vector;
   end record;
   package Poly_Vectors is new Ada.Containers.Vectors (Positive, Poly);

   type Feature is record
      Kind   : Geom_Kind := Unknown;
      Attrs  : Attr_Vectors.Vector;
      Polys  : Poly_Vectors.Vector;      --  Polygon features
      Lines  : Ring_Vectors.Vector;      --  Line features (one entry per part)
      Points : Point_Vectors.Vector;     --  Point features
      Extent : Real := 4096.0;
   end record;

   function Get (F : Feature; Key : String; Default : String := "") return String;
   function Get_Num (F : Feature; Key : String; Default : Real) return Real;

   type Feature_Handler is access procedure (Layer : String; F : Feature);

   --  Decode a whole tile, calling Handler for every feature of the layers
   --  listed in Wanted (comma separated, e.g. "building,water"); "" = all layers.
   procedure Decode (Data : Byte_Array; Wanted : String; Handler : not null access
                       procedure (Layer : String; F : Feature));

   --  Read a file into memory (null if missing)
   function Read_File (Path : String) return Byte_Array_Access;
end MVT;
