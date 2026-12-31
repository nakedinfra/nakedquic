------------------------------------------------------------------------------
--  NakedQUIC_E1000 — Bare-Metal Intel 8254x & I219-LM (e1000e) DMA Driver  --
--  License: Apache-2.0 | Reused from NakedKV_E1000 on NakedCore             --
--                                                                          --
--  Supports Intel 82540EM (0x100E), 82545EM (0x100F), 82543GC (0x1004),    --
--  82574L (0x10D3), and Dell Latitude/Precision/OptiPlex I219-LM (0x0D4E). --
------------------------------------------------------------------------------
with Interfaces;                  use Interfaces;
with NakedCore;
with NakedCore.Networking;        use NakedCore.Networking;
with NakedCore.Networking.UDP;    use NakedCore.Networking.UDP;
with NakedQUIC_NIC_Adapter;

package NakedQUIC_E1000 is

   subtype Byte       is NakedCore.Byte;
   subtype Byte_Array is NakedCore.Byte_Array;

   procedure Init_Intel_E1000
     (MMIO_Base : Unsigned_64;
      MAC_Out   : out MAC_Address;
      Success   : out Boolean;
      Is_I219   : Boolean := False);

   procedure E1000_Poll_Receive_Frame
     (Frame_Out : out Byte_Array;
      Frame_Len : out Natural;
      Received  : out Boolean);

   procedure E1000_Transmit_Frame
     (Frame_In  : Byte_Array;
      Frame_Len : Positive;
      Sent_OK   : out Boolean);

   function Get_HW_RX_Queue_Count return Positive;

   procedure E1000_Dump_Status_If_Changed;

   procedure E1000_Print_Telemetry;

   Telemetry_Port : constant Port_Number := 9443;

   procedure Set_Telemetry_Summary (Text : String);

   procedure Format_NIC_Telemetry (Buf : out String; Last : out Natural);

   --  High-level NakedQUIC NIC adapter interface (mirrors NakedQUIC_Virtio).
   procedure Discover_And_Start
     (St       : out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Local_IP : IPv4_Address;
      Mask     : IPv4_Address;
      Gateway  : IPv4_Address;
      Port     : Port_Number := NakedQUIC_NIC_Adapter.QUIC_Port;
      Status   : out NakedCore.Status_Code);

   procedure Poll_RX
     (St        : in out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Port      : Port_Number := NakedQUIC_NIC_Adapter.QUIC_Port;
      Now_Ms    : Unsigned_64;
      RX_Frame  : out Frame_Buffer;
      QUIC_View : out UDP_Datagram_View;
      QUIC_MAC  : out MAC_Address;
      Has_QUIC  : out Boolean;
      Status    : out NakedCore.Status_Code);

   procedure Send_QUIC
     (St       : in out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Dst_MAC  : MAC_Address;
      Dst_IP   : IPv4_Address;
      Src_Port : Port_Number;
      Dst_Port : Port_Number;
      Payload  : NakedCore.Byte_Array;
      Status   : out NakedCore.Status_Code);

   --  SMP-safe transmit used by AP workers (uses TX spinlock + IP->MAC cache).
   procedure Send_QUIC_SMP
     (Dst_IP   : IPv4_Address;
      Src_Port : Port_Number;
      Dst_Port : Port_Number;
      Payload  : NakedCore.Byte_Array;
      Status   : out NakedCore.Status_Code);

end NakedQUIC_E1000;
