with System.Storage_Elements; use System.Storage_Elements;
with Interfaces;              use Interfaces;
with NakedCore;
with NakedCore.Drivers.Serial;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.App_Config;    use NakedQUIC.App_Config;
with NakedQUIC.Connection;    use NakedQUIC.Connection;
with NakedQUIC.Server_Engine; use NakedQUIC.Server_Engine;

package NakedWT_Kernel_State is
   --  Shard sits in static .bss (~46 MiB with HS_Pool=256).
   --  Conns (up to 100,000 slots = ~2.48 GiB) is dynamically mapped in high RAM
   --  at boot based on Caps.Usable_RAM_Bytes via Ensure_Physical_Mapped!
   Shard      : Shard_State;
   Cfg        : Server_Shared_Config;
   Cur_Peer   : Endpoint;
   Cur_Wire   : Datagram;
   Cur_Now_Ms : U64 := 0;

   type Conn_Array_Ptr is access all Conn_Array;
   for Conn_Array_Ptr'Storage_Size use 0;

   Conns_Ptr      : Conn_Array_Ptr := null;
   Dyn_Max_Conns  : Positive       := 1_024;
   Dyn_Mapped_MB  : Unsigned_64    := 0;
   Dyn_Conn_Bytes : constant Unsigned_64 :=
     Unsigned_64 (Conn_Array'Max_Size_In_Storage_Elements / App_Max_Connections);

   procedure Attach_High_RAM_Conns
     (Phys_Base : Unsigned_64;
      Max_Slots : Positive);

   procedure Zero_Mapped_Conns (Max_Slots : Positive);

   procedure Do_Handle_Packet;
   procedure Do_Ping;
end NakedWT_Kernel_State;
