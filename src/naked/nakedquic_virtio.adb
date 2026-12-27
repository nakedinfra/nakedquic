------------------------------------------------------------------------------
--  NakedQUIC_Virtio — Implementation                                       --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

with NakedCore.Drivers.Virtio.Net;

package body NakedQUIC_Virtio is

   use type NakedCore.Status_Code;

   procedure Start
     (St       : out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Local_IP : IPv4_Address;
      Mask     : IPv4_Address;
      Gateway  : IPv4_Address;
      Port     : Port_Number := NakedQUIC_NIC_Adapter.QUIC_Port;
      Status   : out NakedCore.Status_Code)
   is
      MAC : NakedCore.Drivers.Virtio.Net.MAC_Bytes := (others => 0);
      Cfg : Static_IPv4_Config;
   begin
      NakedCore.Drivers.Virtio.Net.Discover_And_Initialize (MAC, Status);
      Cfg :=
        (Local_MAC   => (for I in 1 .. 6 => MAC (I)),
         Local_IP    => Local_IP,
         Subnet_Mask => Mask,
         Gateway_IP  => Gateway);

      if Status /= NakedCore.Status_OK then
         St := (Cfg => Cfg, others => <>);
         return;
      end if;

      NakedQUIC_NIC_Adapter.Init (St, Cfg, Port, Status);
   end Start;

   procedure Poll_RX
     (St        : in out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Port      : Port_Number := NakedQUIC_NIC_Adapter.QUIC_Port;
      Now_Ms    : Unsigned_64;
      RX_Frame  : out Frame_Buffer;
      QUIC_View : out UDP_Datagram_View;
      QUIC_MAC  : out MAC_Address;
      Has_QUIC  : out Boolean;
      Status    : out NakedCore.Status_Code)
   is
      RX_Len    : Natural := 0;
      TX_Frame  : Frame_Buffer := (others => 0);
      TX_Len    : Frame_Length := 0;
      Received  : Boolean := False;
      Has_Reply : Boolean := False;
   begin
      RX_Frame  := (others => 0);
      QUIC_View := (others => <>);
      QUIC_MAC  := Zero_MAC;
      Has_QUIC  := False;
      Status    := NakedCore.Status_OK;

      if not NakedCore.Drivers.Virtio.Net.Is_Ready then
         Status := NakedCore.Status_Not_Initialized;
         return;
      end if;

      NakedCore.Drivers.Virtio.Net.Poll_Receive (RX_Frame, RX_Len, Received);
      if not Received or else RX_Len = 0 then
         return;
      end if;

      NakedQUIC_NIC_Adapter.Process_RX_Frame
        (St        => St,
         Port      => Port,
         In_Frame  => RX_Frame,
         In_Len    => RX_Len,
         Now_Ms    => Now_Ms,
         Out_Frame => TX_Frame,
         Out_Len   => TX_Len,
         Has_Reply => Has_Reply,
         QUIC_View => QUIC_View,
         QUIC_MAC  => QUIC_MAC,
         Has_QUIC  => Has_QUIC);

      if Has_Reply and then TX_Len > 0 then
         NakedCore.Drivers.Virtio.Net.Transmit (TX_Frame, TX_Len, Status);
      end if;
   end Poll_RX;

   procedure Send_QUIC
     (St       : in out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Dst_MAC  : MAC_Address;
      Dst_IP   : IPv4_Address;
      Src_Port : Port_Number;
      Dst_Port : Port_Number;
      Payload  : NakedCore.Byte_Array;
      Status   : out NakedCore.Status_Code)
   is
      TX_Frame : Frame_Buffer := (others => 0);
      TX_Len   : Frame_Length := 0;
   begin
      NakedQUIC_NIC_Adapter.Build_QUIC_TX_Frame
        (St        => St,
         Dst_MAC   => Dst_MAC,
         Dst_IP    => Dst_IP,
         Src_Port  => Src_Port,
         Dst_Port  => Dst_Port,
         Payload   => Payload,
         Out_Frame => TX_Frame,
         Out_Len   => TX_Len,
         Status    => Status);

      if Status = NakedCore.Status_OK and then TX_Len > 0 then
         NakedCore.Drivers.Virtio.Net.Transmit (TX_Frame, TX_Len, Status);
      end if;
   end Send_QUIC;

end NakedQUIC_Virtio;
