with System.Storage_Elements; use System.Storage_Elements;
with Interfaces;              use Interfaces;
with NakedCore;
with NakedCore.CPU;
with NakedCore.Drivers.Serial;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.App_Config;    use NakedQUIC.App_Config;
with NakedQUIC.Connection;    use NakedQUIC.Connection;
with NakedQUIC.Server_Engine; use NakedQUIC.Server_Engine;

package NakedWT_Kernel_State is
   Max_SMP_Cores : constant := 8;
   subtype SMP_Core_Idx is Natural range 0 .. Max_SMP_Cores - 1;

   --  Lock-free dual SPSC RX rings per core:
   --    * Fast_Ring (short-header 1-RTT): 1,024 packets x 8 cores = 8,192
   --    * HS_Ring   (long-header Initial/HS/0-RTT): 256 x 8 cores = 2,048
   --  Consumer always drains Fast_Ring first so TLS handshakes never
   --  head-of-line block queued 1-RTT heartbeats.
   RX_Ring_Cap : constant := 1_024;
   subtype RX_Ring_Idx is Natural range 0 .. RX_Ring_Cap - 1;

   HS_Ring_Cap : constant := 256;
   subtype HS_Ring_Idx is Natural range 0 .. HS_Ring_Cap - 1;

   type Queued_Pkt is record
      Peer   : Endpoint;
      Wire   : Datagram;
      Now_Ms : U64 := 0;
   end record;

   type RX_Ring_Array is array (RX_Ring_Idx) of Queued_Pkt;
   type HS_Ring_Array is array (HS_Ring_Idx) of Queued_Pkt;

   type Core_Mailbox is record
      Head      : aliased NakedCore.Word_64 := 0; --  consumer-owned (1-RTT)
      Tail      : aliased NakedCore.Word_64 := 0; --  producer-owned (1-RTT)
      Drops     : aliased NakedCore.Word_64 := 0;
      HS_Head   : aliased NakedCore.Word_64 := 0; --  consumer-owned (long hdr)
      HS_Tail   : aliased NakedCore.Word_64 := 0; --  producer-owned (long hdr)
      HS_Drops  : aliased NakedCore.Word_64 := 0;
      Ready     : aliased NakedCore.Word_64 := 0;
      Busy_Ck   : aliased NakedCore.Word_64 := 0;
      Pkt_Cnt   : aliased NakedCore.Word_64 := 0;
      Pkt_SumUs : aliased NakedCore.Word_64 := 0;
      Pkt_MaxUs : aliased NakedCore.Word_64 := 0;
      CPU_Pct   : aliased Unsigned_64       := 0;
      Last_Tick : U64                       := 0;
      Ring      : RX_Ring_Array;
      HS_Ring   : HS_Ring_Array;
   end record with Alignment => 64;

   type Shard_Ptr_Type is access all Shard_State;
   for Shard_Ptr_Type'Storage_Size use 0;

   type Conn_Array_Ptr is access all Conn_Array;
   for Conn_Array_Ptr'Storage_Size use 0;

   Cfg             : Server_Shared_Config;
   Active_SMP      : Positive    := 1;
   Dyn_Max_Conns   : Positive    := 1_024; --  total across all active cores
   Per_Core_Conns  : Positive    := 1_024;
   Dyn_Mapped_MB   : Unsigned_64 := 0;
   TSC_Per_Us_Save : NakedCore.Word_64 := 1_000;

   Dyn_Shard_Bytes : constant Unsigned_64 :=
     Unsigned_64 (Shard_State'Max_Size_In_Storage_Elements);
   Dyn_Conn_Bytes  : constant Unsigned_64 :=
     Unsigned_64 (Conn_Array'Max_Size_In_Storage_Elements / App_Max_Connections);

   Shards    : array (SMP_Core_Idx) of Shard_Ptr_Type := (others => null);
   Conns     : array (SMP_Core_Idx) of Conn_Array_Ptr := (others => null);
   Mailboxes : array (SMP_Core_Idx) of Core_Mailbox;

   --  Per-core trampoline scratch (each core owns its own slot!)
   Cur_Core_Pkt : array (SMP_Core_Idx) of Queued_Pkt;
   Cur_Core_Ms  : array (SMP_Core_Idx) of U64 := (others => 0);

   procedure Attach_Core_Memory
     (Core_I      : SMP_Core_Idx;
      Shard_Phys  : Unsigned_64;
      Conns_Phys  : Unsigned_64;
      Max_Slots   : Positive);

   procedure Enqueue_Core_Pkt
     (Core_I : SMP_Core_Idx;
      Peer   : Endpoint;
      Wire   : Datagram;
      Now_Ms : U64);

   procedure Run_Core_Step (Core_I : SMP_Core_Idx);
   procedure AP_Worker_Entry (Core : NakedCore.Core_ID);

   procedure Do_Handle_Core_0;
   procedure Do_Handle_Core_1;
   procedure Do_Handle_Core_2;
   procedure Do_Handle_Core_3;
   procedure Do_Handle_Core_4;
   procedure Do_Handle_Core_5;
   procedure Do_Handle_Core_6;
   procedure Do_Handle_Core_7;
   procedure Do_Ping;

   function Total_Packets_Rx return U64;
   function Total_Packets_Tx return U64;
   function Total_Handshakes return U64;
   function Total_Active_Conns return Natural;
   function Total_Send_Errors return U64;
   function Total_MB_Drops return NakedCore.Word_64;
end NakedWT_Kernel_State;
