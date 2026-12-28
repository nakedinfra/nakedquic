with System.Address_To_Access_Conversions;
with NakedCore.Arch.X86_64.Platform;

package body NakedWT_Kernel_State is
   package Ser  renames NakedCore.Drivers.Serial;
   package Plat renames NakedCore.Arch.X86_64.Platform;
   package S_Conv  is new System.Address_To_Access_Conversions (Shard_State);
   package CA_Conv is new System.Address_To_Access_Conversions (Conn_Array);

   procedure Call_On_Core_Stack (Fn : System.Address; Core_I : Unsigned_64)
     with Import, Convention => C, External_Name => "nakedwt_call_on_core_stack";

   procedure Zero_Region (Phys : Unsigned_64; Bytes : Unsigned_64) is
      type QWord_Buf is array (0 .. Bytes / 8 - 1) of Unsigned_64;
      Q : QWord_Buf
        with Address => To_Address (Integer_Address (Phys)), Import;
   begin
      for I in Q'Range loop
         Q (I) := 0;
      end loop;
   end Zero_Region;

   procedure Attach_Core_Memory
     (Core_I     : SMP_Core_Idx;
      Shard_Phys : Unsigned_64;
      Conns_Phys : Unsigned_64;
      Max_Slots  : Positive)
   is
      S_Raw  : constant S_Conv.Object_Pointer :=
        S_Conv.To_Pointer (To_Address (Integer_Address (Shard_Phys)));
      CA_Raw : constant CA_Conv.Object_Pointer :=
        CA_Conv.To_Pointer (To_Address (Integer_Address (Conns_Phys)));
   begin
      Zero_Region (Shard_Phys, Dyn_Shard_Bytes);
      Zero_Region (Conns_Phys, Unsigned_64 (Max_Slots) * Dyn_Conn_Bytes);
      Shards (Core_I) := Shard_Ptr_Type (S_Raw);
      Conns (Core_I)  := Conn_Array_Ptr (CA_Raw);
      --  Always pass Count => 1 because steering uses (Src_IP, Src_Port) hash.
      Init_Shard (Shards (Core_I).all, ID => 1, Count => 1);
      Mailboxes (Core_I).Head      := 0;
      Mailboxes (Core_I).Tail      := 0;
      Mailboxes (Core_I).Drops     := 0;
      Mailboxes (Core_I).HS_Head   := 0;
      Mailboxes (Core_I).HS_Tail   := 0;
      Mailboxes (Core_I).HS_Drops  := 0;
      Mailboxes (Core_I).Busy_Ck   := 0;
      Mailboxes (Core_I).Pkt_Cnt   := 0;
      Mailboxes (Core_I).Pkt_SumUs := 0;
      Mailboxes (Core_I).Pkt_MaxUs := 0;
      Mailboxes (Core_I).CPU_Pct   := 0;
      Mailboxes (Core_I).Last_Tick := 0;
      NakedCore.CPU.Full_Memory_Barrier;
      Mailboxes (Core_I).Ready     := 1;
   end Attach_Core_Memory;

   procedure Enqueue_Core_Pkt
     (Core_I : SMP_Core_Idx;
      Peer   : Endpoint;
      Wire   : Datagram;
      Now_Ms : U64)
   is
      Is_Long : constant Boolean :=
        Wire.Length > 0 and then (Wire.Data (1) and 16#80#) /= 0;
   begin
      if Is_Long then
         declare
            Head : constant NakedCore.Word_64 :=
              NakedCore.CPU.Atomic_Load_64 (Mailboxes (Core_I).HS_Head'Address);
            Tail : constant NakedCore.Word_64 := Mailboxes (Core_I).HS_Tail;
            Slot : constant HS_Ring_Idx :=
              HS_Ring_Idx (Tail mod NakedCore.Word_64 (HS_Ring_Cap));
         begin
            if Tail - Head >= NakedCore.Word_64 (HS_Ring_Cap) then
               Mailboxes (Core_I).HS_Drops := Mailboxes (Core_I).HS_Drops + 1;
               return;
            end if;
            Mailboxes (Core_I).HS_Ring (Slot).Peer   := Peer;
            Mailboxes (Core_I).HS_Ring (Slot).Wire   := Wire;
            Mailboxes (Core_I).HS_Ring (Slot).Now_Ms := Now_Ms;
            NakedCore.CPU.Full_Memory_Barrier;
            Mailboxes (Core_I).HS_Tail := Tail + 1;
         end;
      else
         declare
            Head : constant NakedCore.Word_64 :=
              NakedCore.CPU.Atomic_Load_64 (Mailboxes (Core_I).Head'Address);
            Tail : constant NakedCore.Word_64 := Mailboxes (Core_I).Tail;
            Slot : constant RX_Ring_Idx :=
              RX_Ring_Idx (Tail mod NakedCore.Word_64 (RX_Ring_Cap));
         begin
            if Tail - Head >= NakedCore.Word_64 (RX_Ring_Cap) then
               Mailboxes (Core_I).Drops := Mailboxes (Core_I).Drops + 1;
               return;
            end if;
            Mailboxes (Core_I).Ring (Slot).Peer   := Peer;
            Mailboxes (Core_I).Ring (Slot).Wire   := Wire;
            Mailboxes (Core_I).Ring (Slot).Now_Ms := Now_Ms;
            NakedCore.CPU.Full_Memory_Barrier;
            Mailboxes (Core_I).Tail := Tail + 1;
         end;
      end if;
   end Enqueue_Core_Pkt;

   procedure Handle_One_Pkt (Core_I : SMP_Core_Idx) is
      T0, T1 : NakedCore.Word_64;
   begin
      T0 := Plat.Clock_Ticks;
      Handle_Datagram
        (Shards (Core_I).all,
         Conns (Core_I).all,
         Cfg,
         Cur_Core_Pkt (Core_I).Peer,
         Cur_Core_Pkt (Core_I).Wire,
         Cur_Core_Pkt (Core_I).Now_Ms,
         ECN_Not_ECT);
      Flush_Dirty (Shards (Core_I).all, Conns (Core_I).all, Cur_Core_Pkt (Core_I).Now_Ms);
      T1 := Plat.Clock_Ticks;
      if T1 >= T0 then
         declare
            DCk : constant NakedCore.Word_64 := T1 - T0;
            DUs : constant NakedCore.Word_64 := DCk / TSC_Per_Us_Save;
         begin
            Mailboxes (Core_I).Busy_Ck   := Mailboxes (Core_I).Busy_Ck + DCk;
            Mailboxes (Core_I).Pkt_Cnt   := Mailboxes (Core_I).Pkt_Cnt + 1;
            Mailboxes (Core_I).Pkt_SumUs := Mailboxes (Core_I).Pkt_SumUs + DUs;
            if DUs > Mailboxes (Core_I).Pkt_MaxUs then
               Mailboxes (Core_I).Pkt_MaxUs := DUs;
            end if;
         end;
      end if;
   end Handle_One_Pkt;

   procedure Handle_Core_On_Stack (Core_I : SMP_Core_Idx) is
      Head, Tail       : NakedCore.Word_64;
      HS_Head, HS_Tail : NakedCore.Word_64;
      Slot             : RX_Ring_Idx;
      HS_Slot          : HS_Ring_Idx;
      T0, T1           : NakedCore.Word_64;
      Did_Work         : Boolean := False;
      Now_Ms           : U64;
      Drained          : Natural := 0;
   begin
      --  1. Priority lane: drain up to 16 short-header 1-RTT packets first
      Head := Mailboxes (Core_I).Head;
      Tail := NakedCore.CPU.Atomic_Load_64 (Mailboxes (Core_I).Tail'Address);
      NakedCore.CPU.Full_Memory_Barrier;

      while Head /= Tail and then Drained < 16 loop
         Did_Work := True;
         Slot := RX_Ring_Idx (Head mod NakedCore.Word_64 (RX_Ring_Cap));
         Cur_Core_Pkt (Core_I) := Mailboxes (Core_I).Ring (Slot);
         Head := Head + 1;
         Mailboxes (Core_I).Head := Head;
         Drained := Drained + 1;
         Handle_One_Pkt (Core_I);
      end loop;

      --  2. Handshake lane: process at most 1 long-header packet per step so
      --     expensive TLS 1.3 bursts cannot stall queued 1-RTT echoes.
      HS_Head := Mailboxes (Core_I).HS_Head;
      HS_Tail := NakedCore.CPU.Atomic_Load_64 (Mailboxes (Core_I).HS_Tail'Address);
      NakedCore.CPU.Full_Memory_Barrier;

      if HS_Head /= HS_Tail then
         Did_Work := True;
         HS_Slot := HS_Ring_Idx (HS_Head mod NakedCore.Word_64 (HS_Ring_Cap));
         Cur_Core_Pkt (Core_I) := Mailboxes (Core_I).HS_Ring (HS_Slot);
         HS_Head := HS_Head + 1;
         Mailboxes (Core_I).HS_Head := HS_Head;
         Handle_One_Pkt (Core_I);
      end if;

      Now_Ms := U64 (Plat.Clock_Microseconds / 1_000);
      if Now_Ms >= Mailboxes (Core_I).Last_Tick + 500 then
         Mailboxes (Core_I).Last_Tick := Now_Ms;
         T0 := Plat.Clock_Ticks;
         Tick_Connections (Shards (Core_I).all, Conns (Core_I).all, Now_Ms, Cfg.App_Cfg);
         T1 := Plat.Clock_Ticks;
         if T1 >= T0 then
            Mailboxes (Core_I).Busy_Ck := Mailboxes (Core_I).Busy_Ck + (T1 - T0);
         end if;
      end if;

      if not Did_Work then
         --  Thermal & bus-contention backoff: leave Turbo headroom for busy
         --  cores and keep idle die temp down on laptop hardware.
         for K in 1 .. 64 loop
            NakedCore.CPU.Pause;
         end loop;
      end if;
   end Handle_Core_On_Stack;

   procedure Do_Handle_Core_0 is begin Handle_Core_On_Stack (0); end Do_Handle_Core_0;
   procedure Do_Handle_Core_1 is begin Handle_Core_On_Stack (1); end Do_Handle_Core_1;
   procedure Do_Handle_Core_2 is begin Handle_Core_On_Stack (2); end Do_Handle_Core_2;
   procedure Do_Handle_Core_3 is begin Handle_Core_On_Stack (3); end Do_Handle_Core_3;
   procedure Do_Handle_Core_4 is begin Handle_Core_On_Stack (4); end Do_Handle_Core_4;
   procedure Do_Handle_Core_5 is begin Handle_Core_On_Stack (5); end Do_Handle_Core_5;
   procedure Do_Handle_Core_6 is begin Handle_Core_On_Stack (6); end Do_Handle_Core_6;
   procedure Do_Handle_Core_7 is begin Handle_Core_On_Stack (7); end Do_Handle_Core_7;

   function Handler_Addr (Core_I : SMP_Core_Idx) return System.Address is
   begin
      case Core_I is
         when 0 => return Do_Handle_Core_0'Address;
         when 1 => return Do_Handle_Core_1'Address;
         when 2 => return Do_Handle_Core_2'Address;
         when 3 => return Do_Handle_Core_3'Address;
         when 4 => return Do_Handle_Core_4'Address;
         when 5 => return Do_Handle_Core_5'Address;
         when 6 => return Do_Handle_Core_6'Address;
         when 7 => return Do_Handle_Core_7'Address;
      end case;
   end Handler_Addr;

   procedure Run_Core_Step (Core_I : SMP_Core_Idx) is
   begin
      if NakedCore.CPU.Atomic_Load_64 (Mailboxes (Core_I).Ready'Address) = 0 then
         NakedCore.CPU.Pause;
         return;
      end if;
      --  Run EVERYTHING (including Tick_Connections & ring drain) on the 2 MiB
      --  per-core stack trampoline so AP boot stacks never touch large frames.
      Call_On_Core_Stack (Handler_Addr (Core_I), Unsigned_64 (Core_I));
   end Run_Core_Step;

   procedure AP_Worker_Entry (Core : NakedCore.Core_ID) is
   begin
      if Natural (Core) < Max_SMP_Cores then
         Run_Core_Step (SMP_Core_Idx (Core));
      end if;
   end AP_Worker_Entry;

   procedure Do_Ping is
   begin
      Ser.Put_Line ("[NakedQUIC] Per-core 2MiB stack trampolines OK");
   end Do_Ping;

   function Total_Packets_Rx return U64 is
      Acc : U64 := 0;
   begin
      for C in 0 .. Active_SMP - 1 loop
         if Shards (C) /= null then
            Acc := Acc + Shards (C).Metrics.Packets_Rx;
         end if;
      end loop;
      return Acc;
   end Total_Packets_Rx;

   function Total_Packets_Tx return U64 is
      Acc : U64 := 0;
   begin
      for C in 0 .. Active_SMP - 1 loop
         if Shards (C) /= null then
            Acc := Acc + Shards (C).Metrics.Packets_Tx;
         end if;
      end loop;
      return Acc;
   end Total_Packets_Tx;

   function Total_Handshakes return U64 is
      Acc : U64 := 0;
   begin
      for C in 0 .. Active_SMP - 1 loop
         if Shards (C) /= null then
            Acc := Acc + Shards (C).Metrics.Handshakes_Ok;
         end if;
      end loop;
      return Acc;
   end Total_Handshakes;

   function Total_Active_Conns return Natural is
      Acc : Natural := 0;
   begin
      for C in 0 .. Active_SMP - 1 loop
         if Shards (C) /= null then
            Acc := Acc + Shards (C).Table.Active_Count;
         end if;
      end loop;
      return Acc;
   end Total_Active_Conns;

   function Total_Send_Errors return U64 is
      Acc : U64 := 0;
   begin
      for C in 0 .. Active_SMP - 1 loop
         if Shards (C) /= null then
            Acc := Acc + Shards (C).Metrics.Send_Errors;
         end if;
      end loop;
      return Acc;
   end Total_Send_Errors;

   function Total_MB_Drops return NakedCore.Word_64 is
      Acc : NakedCore.Word_64 := 0;
   begin
      for C in 0 .. Active_SMP - 1 loop
         Acc := Acc + Mailboxes (C).Drops + Mailboxes (C).HS_Drops;
      end loop;
      return Acc;
   end Total_MB_Drops;
end NakedWT_Kernel_State;
