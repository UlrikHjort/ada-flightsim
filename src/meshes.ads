--  Generic static meshes: every vertex has three vec3 attributes (9 floats).
--  Meaning depends on the shader, e.g. (position, normal, colour) for lit
--  objects or (position, uv+kind, info) for runway/taxiway decals.
with Ada.Containers.Vectors;
with GL;
with Math3D; use Math3D;

package Meshes is

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Float);

   type Float_Array is array (Natural range <>) of aliased Float;
   pragma Convention (C, Float_Array);
   type Float_Array_Access is access Float_Array;
   procedure Free_Floats (A : in out Float_Array_Access);
   --  copy a vector into a flat array (null when empty); slow for big vectors, do it in a worker
   function To_Array (V : Float_Vectors.Vector) return Float_Array_Access;

   type Builder is record
      Data   : Float_Vectors.Vector;
      Packed : Float_Array_Access;   --  set by Pack; Upload then sends it as is
   end record;

   --  Move Data into a flat array (call from worker tasks so Upload is cheap on the render thread)
   procedure Pack (B : in out Builder);
   --  Free the packed array
   procedure Release (B : in out Builder);

   procedure Vertex (B : in out Builder; A0, A1, A2 : Vec3);
   function Vertex_Count (B : Builder) return Natural;
   procedure Clear (B : in out Builder);

   --  Convenience for lit geometry (pos, normal, colour)
   procedure Triangle (B : in out Builder; P1, P2, P3 : Vec3; Color : Vec3);   --  flat normal
   procedure Quad (B : in out Builder; P1, P2, P3, P4 : Vec3; Color : Vec3);   --  CCW
   --  Axis-aligned-in-local-frame box given centre and half extents, with rotation M
   procedure Box (B : in out Builder; Center, Half : Vec3; Color : Vec3; M : Mat3 := Identity3);

   type Mesh is record
      VAO, VBO : aliased GL.GLuint := 0;
      Count    : Natural := 0;
   end record;

   procedure Upload (B : Builder; M : in out Mesh);   --  replaces existing contents
   procedure Draw (M : Mesh; Mode : GL.GLenum := GL.GL_TRIANGLES);
   procedure Free (M : in out Mesh);
end Meshes;
