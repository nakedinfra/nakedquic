with System.Address_To_Access_Conversions;

package body NakedWT_Kernel_State is
   package Ser renames NakedCore.Drivers.Serial;
   package CA_Conv is new System.Address_To_Access_Conversions (Conn_Array);

   procedure Attach_High_RAM_Conns
     (Phys_Base : Unsigned_64;
      Max_Slots : Positive)
   is
      Raw : constant CA_Conv.Object_Pointer :=
        CA_Conv.To_Pointer (To_Address (Integer_Address (Phys_Base)));
   begin
      Conns_Ptr     := Conn_Array_Ptr (Raw);
      Dyn_Max_Conns := Max_Slots;
   end Attach_High_RAM_Conns;

   procedure Zero_Mapped_Conns (Max_Slots : Positive) is
      Total_Bytes : constant Unsigned_64 :=
        Unsigned_64 (Max_Slots) * Dyn_Conn_Bytes;
      type Byte_Buf is array (Unsigned_64 range <>) of Unsigned_8;
      --  Fast 64-bit zeroing via QWord array overlay
      type QWord_Buf is array (0 .. Total_Bytes / 8 - 1) of Unsigned_64;
      Q : QWord_Buf
        with Address => Conns_Ptr.all'Address, Import;
   begin
      for I in Q'Range loop
         Q (I) := 0;
      end loop;
   end Zero_Mapped_Conns;

   procedure Do_Ping is
   begin
      Ser.Put_Line ("[NakedQUIC] 2MiB stack trampoline OK");
   end Do_Ping;

   procedure Do_Handle_Packet is
   begin
      if Conns_Ptr = null then
         return;
      end if;
      Handle_Datagram (Shard, Conns_Ptr.all, Cfg, Cur_Peer, Cur_Wire, Cur_Now_Ms, ECN_Not_ECT);
      Flush_Dirty (Shard, Conns_Ptr.all, Cur_Now_Ms);
   end Do_Handle_Packet;
end NakedWT_Kernel_State;
