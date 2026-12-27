------------------------------------------------------------------------------
--  NakedQUIC_NIC_Adapter — Zero-OS L2-L4 UDP :443 Glue Over NakedCore      --
--  License: Apache-2.0 | SPARK_Mode => On | Zero Heap                      --
--                                                                          --
--  Bridges NakedCore (Ethernet, ARP, IPv4, ICMP, UDP) directly to a        --
--  NakedQUIC datagram handler on port 443 (QUIC v1/v2 + HTTP/3 + WT).      --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

with Interfaces; use Interfaces;
with NakedCore;
with NakedCore.Networking;     use NakedCore.Networking;
with NakedCore.Networking.ARP; use NakedCore.Networking.ARP;
with NakedCore.Networking.UDP; use NakedCore.Networking.UDP;

package NakedQUIC_NIC_Adapter is

   QUIC_Port : constant Port_Number := 443;

   type Adapter_Stats is record
      Frames_Rx    : Unsigned_64 := 0;
      ARP_Replies  : Unsigned_64 := 0;
      ICMP_Replies : Unsigned_64 := 0;
      QUIC_Rx      : Unsigned_64 := 0;
      QUIC_Tx      : Unsigned_64 := 0;
      Dropped      : Unsigned_64 := 0;
   end record;

   type QUIC_NIC_State is record
      Cfg         : Static_IPv4_Config := (others => <>);
      ARP_State   : ARP_Table          := (others => <>);
      UDP_State   : UDP_Table          := (others => <>);
      Stats       : Adapter_Stats      := (others => <>);
      Initialized : Boolean            := False;
   end record;

   procedure Init
     (St     : out QUIC_NIC_State;
      Cfg    : Static_IPv4_Config;
      Port   : Port_Number := QUIC_Port;
      Status : out NakedCore.Status_Code);

   --  Classify one received Ethernet II frame:
   --    * ARP request -> builds ARP reply immediately (Has_Reply = True).
   --    * ICMP echo   -> builds ICMP echo reply immediately (Has_Reply = True).
   --    * UDP :Port   -> extracts bounded datagram view (Has_QUIC = True)
   --                     for direct dispatch into NakedQUIC's engine.
   procedure Process_RX_Frame
     (St        : in out QUIC_NIC_State;
      Port      : Port_Number := QUIC_Port;
      In_Frame  : Frame_Buffer;
      In_Len    : Frame_Length;
      Now_Ms    : Unsigned_64;
      Out_Frame : out Frame_Buffer;
      Out_Len   : out Frame_Length;
      Has_Reply : out Boolean;
      QUIC_View : out UDP_Datagram_View;
      QUIC_MAC  : out MAC_Address;
      Has_QUIC  : out Boolean);

   --  Wrap a QUIC/HTTP3/WebTransport response datagram into a full
   --  Ethernet II + IPv4 + UDP frame using NakedCore.Networking.UDP.
   procedure Build_QUIC_TX_Frame
     (St        : in out QUIC_NIC_State;
      Dst_MAC   : MAC_Address;
      Dst_IP    : IPv4_Address;
      Src_Port  : Port_Number;
      Dst_Port  : Port_Number;
      Payload   : NakedCore.Byte_Array;
      Out_Frame : out Frame_Buffer;
      Out_Len   : out Frame_Length;
      Status    : out NakedCore.Status_Code);

end NakedQUIC_NIC_Adapter;
