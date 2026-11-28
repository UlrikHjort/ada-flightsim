-- ***************************************************************************
--                        Ada Flight Simulator - GL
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

--  Thin OpenGL 3.3 core binding (only what the simulator uses).
--  Linked against libOpenGL (GLVND), which dispatches to the context
--  that GTK makes current for the Gtk_GL_Area.
with Interfaces.C;
with System;

package GL is
   pragma Preelaborate;

   subtype GLenum is Interfaces.C.unsigned;
   subtype GLbitfield is Interfaces.C.unsigned;
   subtype GLuint is Interfaces.C.unsigned;
   subtype GLint is Interfaces.C.int;
   subtype GLsizei is Interfaces.C.int;
   subtype GLfloat is Interfaces.C.C_float;
   subtype GLboolean is Interfaces.C.unsigned_char;
   type GLsizeiptr is new Interfaces.C.ptrdiff_t;
   type GLintptr is new Interfaces.C.ptrdiff_t;

   type GLuint_Array is array (Natural range <>) of aliased GLuint;
   pragma Convention (C, GLuint_Array);

   GL_FALSE : constant GLboolean := 0;
   GL_TRUE  : constant GLboolean := 1;

   GL_DEPTH_BUFFER_BIT   : constant := 16#0100#;
   GL_COLOR_BUFFER_BIT   : constant := 16#4000#;
   GL_POINTS             : constant := 16#0000#;
   GL_LINES              : constant := 16#0001#;
   GL_LINE_STRIP         : constant := 16#0003#;
   GL_TRIANGLES          : constant := 16#0004#;
   GL_TRIANGLE_STRIP     : constant := 16#0005#;
   GL_DEPTH_TEST         : constant := 16#0B71#;
   GL_CULL_FACE          : constant := 16#0B44#;
   GL_BLEND              : constant := 16#0BE2#;
   GL_POLYGON_OFFSET_FILL : constant := 16#8037#;
   GL_PROGRAM_POINT_SIZE : constant := 16#8642#;
   GL_LEQUAL             : constant := 16#0203#;
   GL_LESS               : constant := 16#0201#;
   GL_SRC_ALPHA          : constant := 16#0302#;
   GL_ONE_MINUS_SRC_ALPHA : constant := 16#0303#;
   GL_ONE                : constant := 1;
   GL_BACK               : constant := 16#0405#;
   GL_UNSIGNED_BYTE      : constant := 16#1401#;
   GL_UNSIGNED_INT       : constant := 16#1405#;
   GL_FLOAT              : constant := 16#1406#;
   GL_RGB                : constant := 16#1907#;
   GL_RGBA               : constant := 16#1908#;
   GL_RGB8               : constant := 16#8051#;
   GL_RGBA8              : constant := 16#8058#;
   GL_BGRA               : constant := 16#80E1#;
   GL_TEXTURE_2D         : constant := 16#0DE1#;
   GL_TEXTURE0           : constant := 16#84C0#;
   GL_TEXTURE_MAG_FILTER : constant := 16#2800#;
   GL_TEXTURE_MIN_FILTER : constant := 16#2801#;
   GL_TEXTURE_WRAP_S     : constant := 16#2802#;
   GL_TEXTURE_WRAP_T     : constant := 16#2803#;
   GL_LINEAR             : constant := 16#2601#;
   GL_LINEAR_MIPMAP_LINEAR : constant := 16#2703#;
   GL_CLAMP_TO_EDGE      : constant := 16#812F#;
   GL_TEXTURE_MAX_ANISOTROPY : constant := 16#84FE#;
   GL_UNPACK_ALIGNMENT   : constant := 16#0CF5#;
   GL_PACK_ALIGNMENT     : constant := 16#0D05#;
   GL_ARRAY_BUFFER       : constant := 16#8892#;
   GL_ELEMENT_ARRAY_BUFFER : constant := 16#8893#;
   GL_STATIC_DRAW        : constant := 16#88E4#;
   GL_DYNAMIC_DRAW       : constant := 16#88E8#;
   GL_FRAGMENT_SHADER    : constant := 16#8B30#;
   GL_VERTEX_SHADER      : constant := 16#8B31#;
   GL_COMPILE_STATUS     : constant := 16#8B81#;
   GL_LINK_STATUS        : constant := 16#8B82#;

   procedure Clear (Mask : GLbitfield);
   pragma Import (C, Clear, "glClear");
   procedure Clear_Color (R, G, B, A : GLfloat);
   pragma Import (C, Clear_Color, "glClearColor");
   procedure Enable (Cap : GLenum);
   pragma Import (C, Enable, "glEnable");
   procedure Disable (Cap : GLenum);
   pragma Import (C, Disable, "glDisable");
   procedure Viewport (X, Y : GLint; W, H : GLsizei);
   pragma Import (C, Viewport, "glViewport");
   procedure Depth_Func (Func : GLenum);
   pragma Import (C, Depth_Func, "glDepthFunc");
   procedure Depth_Mask (Flag : GLboolean);
   pragma Import (C, Depth_Mask, "glDepthMask");
   procedure Blend_Func (S, D : GLenum);
   pragma Import (C, Blend_Func, "glBlendFunc");
   procedure Cull_Face (Mode : GLenum);
   pragma Import (C, Cull_Face, "glCullFace");
   procedure Polygon_Offset (Factor, Units : GLfloat);
   pragma Import (C, Polygon_Offset, "glPolygonOffset");
   procedure Line_Width (W : GLfloat);
   pragma Import (C, Line_Width, "glLineWidth");
   GL_VENDOR   : constant := 16#1F00#;
   GL_RENDERER : constant := 16#1F01#;
   GL_VERSION  : constant := 16#1F02#;
   function Get_String (Name : GLenum) return System.Address;
   pragma Import (C, Get_String, "glGetString");
   procedure Finish;
   pragma Import (C, Finish, "glFinish");
   function Get_Error return GLenum;
   pragma Import (C, Get_Error, "glGetError");

   function Create_Shader (Kind : GLenum) return GLuint;
   pragma Import (C, Create_Shader, "glCreateShader");
   procedure Shader_Source (Shader : GLuint; Count : GLsizei;
                            Strings : System.Address; Lengths : System.Address);
   pragma Import (C, Shader_Source, "glShaderSource");
   procedure Compile_Shader (Shader : GLuint);
   pragma Import (C, Compile_Shader, "glCompileShader");
   procedure Get_Shader_Iv (Shader : GLuint; Pname : GLenum; Param : access GLint);
   pragma Import (C, Get_Shader_Iv, "glGetShaderiv");
   procedure Get_Shader_Info_Log (Shader : GLuint; Max : GLsizei;
                                  Len : access GLsizei; Log : System.Address);
   pragma Import (C, Get_Shader_Info_Log, "glGetShaderInfoLog");
   function Create_Program return GLuint;
   pragma Import (C, Create_Program, "glCreateProgram");
   procedure Attach_Shader (Program, Shader : GLuint);
   pragma Import (C, Attach_Shader, "glAttachShader");
   procedure Link_Program (Program : GLuint);
   pragma Import (C, Link_Program, "glLinkProgram");
   procedure Get_Program_Iv (Program : GLuint; Pname : GLenum; Param : access GLint);
   pragma Import (C, Get_Program_Iv, "glGetProgramiv");
   procedure Get_Program_Info_Log (Program : GLuint; Max : GLsizei;
                                   Len : access GLsizei; Log : System.Address);
   pragma Import (C, Get_Program_Info_Log, "glGetProgramInfoLog");
   procedure Use_Program (Program : GLuint);
   pragma Import (C, Use_Program, "glUseProgram");
   procedure Bind_Attrib_Location (Program, Index : GLuint; Name : System.Address);
   pragma Import (C, Bind_Attrib_Location, "glBindAttribLocation");
   function Get_Uniform_Location (Program : GLuint; Name : System.Address) return GLint;
   pragma Import (C, Get_Uniform_Location, "glGetUniformLocation");
   procedure Uniform_Matrix_4fv (Loc : GLint; Count : GLsizei;
                                 Transpose : GLboolean; Value : System.Address);
   pragma Import (C, Uniform_Matrix_4fv, "glUniformMatrix4fv");
   procedure Uniform_1f (Loc : GLint; V : GLfloat);
   pragma Import (C, Uniform_1f, "glUniform1f");
   procedure Uniform_2f (Loc : GLint; X, Y : GLfloat);
   pragma Import (C, Uniform_2f, "glUniform2f");
   procedure Uniform_3f (Loc : GLint; X, Y, Z : GLfloat);
   pragma Import (C, Uniform_3f, "glUniform3f");
   procedure Uniform_4f (Loc : GLint; X, Y, Z, W : GLfloat);
   pragma Import (C, Uniform_4f, "glUniform4f");
   procedure Uniform_1i (Loc : GLint; V : GLint);
   pragma Import (C, Uniform_1i, "glUniform1i");

   procedure Gen_Vertex_Arrays (N : GLsizei; Arrays : access GLuint);
   pragma Import (C, Gen_Vertex_Arrays, "glGenVertexArrays");
   procedure Delete_Vertex_Arrays (N : GLsizei; Arrays : access GLuint);
   pragma Import (C, Delete_Vertex_Arrays, "glDeleteVertexArrays");
   procedure Bind_Vertex_Array (A : GLuint);
   pragma Import (C, Bind_Vertex_Array, "glBindVertexArray");
   procedure Gen_Buffers (N : GLsizei; Buffers : access GLuint);
   pragma Import (C, Gen_Buffers, "glGenBuffers");
   procedure Delete_Buffers (N : GLsizei; Buffers : access GLuint);
   pragma Import (C, Delete_Buffers, "glDeleteBuffers");
   procedure Bind_Buffer (Target : GLenum; Buffer : GLuint);
   pragma Import (C, Bind_Buffer, "glBindBuffer");
   procedure Buffer_Data (Target : GLenum; Size : GLsizeiptr;
                          Data : System.Address; Usage : GLenum);
   pragma Import (C, Buffer_Data, "glBufferData");
   procedure Vertex_Attrib_Pointer (Index : GLuint; Size : GLint; Kind : GLenum;
                                    Normalized : GLboolean; Stride : GLsizei;
                                    Offset : System.Address);
   pragma Import (C, Vertex_Attrib_Pointer, "glVertexAttribPointer");
   procedure Enable_Vertex_Attrib_Array (Index : GLuint);
   pragma Import (C, Enable_Vertex_Attrib_Array, "glEnableVertexAttribArray");
   procedure Draw_Arrays (Mode : GLenum; First : GLint; Count : GLsizei);
   pragma Import (C, Draw_Arrays, "glDrawArrays");
   procedure Draw_Arrays_Instanced (Mode : GLenum; First : GLint; Count, Instances : GLsizei);
   pragma Import (C, Draw_Arrays_Instanced, "glDrawArraysInstanced");
   procedure Vertex_Attrib_Divisor (Index, Divisor : GLuint);
   pragma Import (C, Vertex_Attrib_Divisor, "glVertexAttribDivisor");
   procedure Draw_Elements (Mode : GLenum; Count : GLsizei; Kind : GLenum;
                            Offset : System.Address);
   pragma Import (C, Draw_Elements, "glDrawElements");

   procedure Gen_Textures (N : GLsizei; Textures : access GLuint);
   pragma Import (C, Gen_Textures, "glGenTextures");
   procedure Delete_Textures (N : GLsizei; Textures : access GLuint);
   pragma Import (C, Delete_Textures, "glDeleteTextures");
   procedure Bind_Texture (Target : GLenum; Texture : GLuint);
   pragma Import (C, Bind_Texture, "glBindTexture");
   procedure Active_Texture (Unit : GLenum);
   pragma Import (C, Active_Texture, "glActiveTexture");
   procedure Tex_Image_2D (Target : GLenum; Level, Internal : GLint;
                           W, H : GLsizei; Border : GLint;
                           Format, Kind : GLenum; Data : System.Address);
   pragma Import (C, Tex_Image_2D, "glTexImage2D");
   procedure Tex_Sub_Image_2D (Target : GLenum; Level, X, Y : GLint; W, H : GLsizei;
                               Format, Kind : GLenum; Data : System.Address);
   pragma Import (C, Tex_Sub_Image_2D, "glTexSubImage2D");
   procedure Tex_Parameter_I (Target, Pname : GLenum; Param : GLint);
   pragma Import (C, Tex_Parameter_I, "glTexParameteri");
   procedure Tex_Parameter_F (Target, Pname : GLenum; Param : GLfloat);
   pragma Import (C, Tex_Parameter_F, "glTexParameterf");
   procedure Generate_Mipmap (Target : GLenum);
   pragma Import (C, Generate_Mipmap, "glGenerateMipmap");
   procedure Pixel_Store_I (Pname : GLenum; Param : GLint);
   pragma Import (C, Pixel_Store_I, "glPixelStorei");
   procedure Read_Pixels (X, Y : GLint; W, H : GLsizei; Format, Kind : GLenum; Data : System.Address);
   pragma Import (C, Read_Pixels, "glReadPixels");

end GL;
