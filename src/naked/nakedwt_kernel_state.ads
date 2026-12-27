with NakedCore.Drivers.Serial;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.Connection;    use NakedQUIC.Connection;
with NakedQUIC.Server_Engine; use NakedQUIC.Server_Engine;

package NakedWT_Kernel_State is
   --  Placed in static .bss (0 bytes of boot stack!)
   Shard      : Shard_State;
   Conns      : Conn_Array;
   Cfg        : Server_Shared_Config;
   Cur_Peer   : Endpoint;
   Cur_Wire   : Datagram;
   Cur_Now_Ms : U64 := 0;

   procedure Do_Handle_Packet;
   procedure Do_Ping;
end NakedWT_Kernel_State;
