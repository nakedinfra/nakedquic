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
      Ser.Put_String ("[NakedQUIC] m: rx=");
      Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Packets_Rx));
      Ser.Put_String (" tx=");
      Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Packets_Tx));
      Ser.Put_String (" err=");
      Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Send_Errors));
      Ser.Put_String (" conns=");
      Ser.Put_U64 (NakedCore.Word_64 (Shard.Table.Active_Count));
      Ser.Put_String (" hs=");
      Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Handshakes_Ok));
      Ser.New_Line;
   end Do_Handle_Packet;
end NakedWT_Kernel_State;
