package body NakedWT_Kernel_State is
   package Ser renames NakedCore.Drivers.Serial;

   procedure Do_Ping is
   begin
      Ser.Put_Line ("[NakedQUIC] 2MiB stack trampoline OK");
   end Do_Ping;

   procedure Do_Handle_Packet is
   begin
      Handle_Datagram (Shard, Conns, Cfg, Cur_Peer, Cur_Wire, Cur_Now_Ms, ECN_Not_ECT);
      Flush_Dirty (Shard, Conns, Cur_Now_Ms);
   end Do_Handle_Packet;
end NakedWT_Kernel_State;
