with LSC.Types;
package LSC.Debug with Pure is
   procedure Put (T : String) is null;
   procedure Put_Line (T : String) is null;
   procedure New_Line is null;
   procedure Print_Byte (I : in LSC.Types.Byte) is null;
   procedure Print_Word32 (I : in LSC.Types.Word32) is null;
   procedure Print_Word64 (I : in LSC.Types.Word64) is null;
   procedure Print_Index (I : in LSC.Types.Index) is null;
   procedure Print_Natural (I : in Natural) is null;
   procedure Print_Word32_Array
     (Block : in LSC.Types.Word32_Array_Type;
      Space : in Natural;
      Break : in LSC.Types.Index;
      Newln : in Boolean) is null;
   procedure Print_Word64_Array
     (Block : in LSC.Types.Word64_Array_Type;
      Space : in Natural;
      Break : in LSC.Types.Index;
      Newln : in Boolean) is null;
end LSC.Debug;
