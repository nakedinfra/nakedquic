------------------------------------------------------------------------------
--  NakedQUIC_NIC_Adapter — Implementation                                  --
------------------------------------------------------------------------------
pragma SPARK_Mode (On);

with NakedCore.Networking.Ethernet;
with NakedCore.Networking.IPv4;

package body NakedQUIC_NIC_Adapter is

   use type NakedCore.Status_Code;
   use type NakedCore.Byte_Array;

   procedure Init
     (St     : out QUIC_NIC_State;
      Cfg    : Static_IPv4_Config;
      Port   : Port_Number := QUIC_Port;
      Status : out NakedCore.Status_Code)
   is
   begin
      St.Cfg         := Cfg;
      St.ARP_State   := (others => <>);
      St.UDP_State   := (others => <>);
      St.Stats       := (others => <>);
      St.Initialized := False;
      NakedCore.Networking.ARP.Initialize (St.ARP_State);
      NakedCore.Networking.UDP.Initialize (St.UDP_State);
      Bind_Port (St.UDP_State, Port, Status);
      St.Initialized := (Status = NakedCore.Status_OK);
   end Init;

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
      Has_QUIC  : out Boolean)
   is
      Eth_Hdr : NakedCore.Networking.Ethernet.Ethernet_Header;
      IP_Hdr  : NakedCore.Networking.IPv4.IPv4_Header;
      Matched : Boolean;
      Net_St  : NakedCore.Status_Code;
   begin
      Out_Frame := (others => 0);
      Out_Len   := 0;
      Has_Reply := False;
      QUIC_View := (others => <>);
      QUIC_MAC  := Zero_MAC;
      Has_QUIC  := False;

      if not St.Initialized then
         St.Stats.Dropped := St.Stats.Dropped + 1;
         return;
      end if;

      St.Stats.Frames_Rx := St.Stats.Frames_Rx + 1;

      NakedCore.Networking.Ethernet.Parse_Frame (In_Frame, In_Len, Eth_Hdr, Net_St);
      if Net_St /= NakedCore.Status_OK then
         St.Stats.Dropped := St.Stats.Dropped + 1;
         return;
      end if;

      if Eth_Hdr.EtherType = EtherType_ARP then
         Process_ARP_Frame
           (Tbl       => St.ARP_State,
            Cfg       => St.Cfg,
            Frame     => In_Frame,
            Frame_Len => In_Len,
            Now_Ms    => NakedCore.Word_64 (Now_Ms),
            Out_Frame => Out_Frame,
            Out_Len   => Out_Len,
            Has_Reply => Has_Reply,
            Status    => Net_St);
         if Has_Reply then
            St.Stats.ARP_Replies := St.Stats.ARP_Replies + 1;
         end if;
         return;
      end if;

      if Eth_Hdr.EtherType /= EtherType_IPv4 then
         St.Stats.Dropped := St.Stats.Dropped + 1;
         return;
      end if;

      NakedCore.Networking.IPv4.Parse_IPv4_Packet (In_Frame, In_Len, IP_Hdr, Net_St);
      if Net_St /= NakedCore.Status_OK or else IP_Hdr.Dst_IP /= St.Cfg.Local_IP then
         St.Stats.Dropped := St.Stats.Dropped + 1;
         return;
      end if;

      if IP_Hdr.Protocol = IP_Proto_ICMP then
         NakedCore.Networking.IPv4.Process_ICMP_Echo
           (Cfg         => St.Cfg,
            Frame       => In_Frame,
            Frame_Len   => In_Len,
            Eth_Src_MAC => Eth_Hdr.Src_MAC,
            IP_Hdr      => IP_Hdr,
            Out_Frame   => Out_Frame,
            Out_Len     => Out_Len,
            Has_Reply   => Has_Reply,
            Status      => Net_St);
         if Has_Reply then
            St.Stats.ICMP_Replies := St.Stats.ICMP_Replies + 1;
         end if;
         return;
      end if;

      if IP_Hdr.Protocol = IP_Proto_UDP then
         Parse_Datagram (St.UDP_State, In_Frame, In_Len, IP_Hdr, QUIC_View, Matched, Net_St);
         if Net_St = NakedCore.Status_OK
           and then Matched
           and then QUIC_View.Dst_Port = Port
           and then QUIC_View.Payload_Len > 0
         then
            QUIC_MAC := Eth_Hdr.Src_MAC;
            Has_QUIC := True;
            St.Stats.QUIC_Rx := St.Stats.QUIC_Rx + 1;
            return;
         end if;
      end if;

      St.Stats.Dropped := St.Stats.Dropped + 1;
   end Process_RX_Frame;

   procedure Build_QUIC_TX_Frame
     (St        : in out QUIC_NIC_State;
      Dst_MAC   : MAC_Address;
      Dst_IP    : IPv4_Address;
      Src_Port  : Port_Number;
      Dst_Port  : Port_Number;
      Payload   : NakedCore.Byte_Array;
      Out_Frame : out Frame_Buffer;
      Out_Len   : out Frame_Length;
      Status    : out NakedCore.Status_Code)
   is
   begin
      Out_Frame := (others => 0);
      Out_Len   := 0;
      if not St.Initialized then
         Status := NakedCore.Status_Not_Initialized;
         return;
      end if;

      Build_Datagram_Frame
        (Tbl       => St.UDP_State,
         Cfg       => St.Cfg,
         Dst_MAC   => Dst_MAC,
         Dst_IP    => Dst_IP,
         Src_Port  => Src_Port,
         Dst_Port  => Dst_Port,
         Payload   => Payload,
         Out_Frame => Out_Frame,
         Out_Len   => Out_Len,
         Status    => Status);

      if Status = NakedCore.Status_OK and then Out_Len > 0 then
         St.Stats.QUIC_Tx := St.Stats.QUIC_Tx + 1;
      end if;
   end Build_QUIC_TX_Frame;

end NakedQUIC_NIC_Adapter;
