------------------------------------------------------------------------------
--  NakedQUIC_Virtio — Live VirtIO-Net Binding Over NakedCore               --
--  License: Apache-2.0 | SPARK_Mode => On | Zero Heap                      --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

with Interfaces; use Interfaces;
with NakedCore;
with NakedCore.Networking;     use NakedCore.Networking;
with NakedCore.Networking.UDP; use NakedCore.Networking.UDP;
with NakedQUIC_NIC_Adapter;

package NakedQUIC_Virtio is

   procedure Start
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

end NakedQUIC_Virtio;
