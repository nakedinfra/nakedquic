------------------------------------------------------------------------------
--  test_nakedquic_nic — Host verification for NakedQUIC L2-L4 adapter      --
------------------------------------------------------------------------------
with Ada.Text_IO;           use Ada.Text_IO;
with Interfaces;            use Interfaces;
with NakedCore;
with NakedCore.Networking;  use NakedCore.Networking;
with NakedCore.Networking.ARP;
with NakedCore.Networking.Ethernet;
with NakedCore.Networking.IPv4;
with NakedCore.Networking.UDP;
with NakedQUIC_NIC_Adapter;

procedure Test_NakedQUIC_NIC is
   use type NakedCore.Status_Code;

   Srv_Cfg : constant Static_IPv4_Config :=
     (Local_MAC   => (16#52#, 16#54#, 16#00#, 16#44#, 16#33#, 16#01#),
      Local_IP    => (192, 168, 50, 10),
      Subnet_Mask => (255, 255, 255, 0),
      Gateway_IP  => (192, 168, 50, 1));
   Cli_Cfg : constant Static_IPv4_Config :=
     (Local_MAC   => (16#AA#, 16#BB#, 16#CC#, 16#00#, 16#00#, 16#99#),
      Local_IP    => (192, 168, 50, 20),
      Subnet_Mask => (255, 255, 255, 0),
      Gateway_IP  => (192, 168, 50, 1));

   St        : NakedQUIC_NIC_Adapter.QUIC_NIC_State;
   Cli_UDP   : UDP.UDP_Table;
   Net_St    : NakedCore.Status_Code;
   TX_Frame  : Frame_Buffer := (others => 0);
   TX_Len    : Frame_Length := 0;
   RX_Frame  : Frame_Buffer := (others => 0);
   RX_Len    : Frame_Length := 0;
   Has_Reply : Boolean := False;
   Has_QUIC  : Boolean := False;
   Q_View    : UDP.UDP_Datagram_View;
   Q_MAC     : MAC_Address;

   --  Minimal QUIC v1 Long Header Initial marker bytes (0xC0, version 0x00000001)
   QUIC_Init : constant NakedCore.Byte_Array (1 .. 16) :=
     (16#C0#, 16#00#, 16#00#, 16#00#, 16#01#, 16#04#,
      16#DE#, 16#AD#, 16#BE#, 16#EF#, 16#00#, 16#00#,
      16#00#, 16#00#, 16#00#, 16#00#);
begin
   NakedQUIC_NIC_Adapter.Init (St, Srv_Cfg, Port => 443, Status => Net_St);
   pragma Assert (Net_St = NakedCore.Status_OK and then St.Initialized);

   UDP.Initialize (Cli_UDP);
   UDP.Bind_Port (Cli_UDP, 54321, Net_St);
   pragma Assert (Net_St = NakedCore.Status_OK);

   --  1. ARP who-has 192.168.50.10
   ARP.Build_ARP_Frame
     (Out_Frame  => RX_Frame,
      Out_Len    => RX_Len,
      Eth_Dst    => Broadcast_MAC,
      Operation  => ARP.ARP_Op_Request,
      Sender_MAC => Cli_Cfg.Local_MAC,
      Sender_IP  => Cli_Cfg.Local_IP,
      Target_MAC => Zero_MAC,
      Target_IP  => Srv_Cfg.Local_IP);
   NakedQUIC_NIC_Adapter.Process_RX_Frame
     (St, 443, RX_Frame, RX_Len, Now_Ms => 1_000,
      Out_Frame => TX_Frame, Out_Len => TX_Len, Has_Reply => Has_Reply,
      QUIC_View => Q_View, QUIC_MAC => Q_MAC, Has_QUIC => Has_QUIC);
   pragma Assert (Has_Reply and then not Has_QUIC and then TX_Len = ARP_Frame_Bytes);
   Put_Line ("[PASS] ARP who-has 192.168.50.10 replied");

   --  2. ICMP Echo (ping)
   RX_Frame := (others => 0);
   Ethernet.Write_Header (RX_Frame, Srv_Cfg.Local_MAC, Cli_Cfg.Local_MAC, EtherType_IPv4);
   IPv4.Write_IPv4_Header
     (RX_Frame, Payload_Len => 8, Ident => 7, Protocol => IP_Proto_ICMP,
      Src_IP => Cli_Cfg.Local_IP, Dst_IP => Srv_Cfg.Local_IP, Total_Frame => RX_Len);
   RX_Frame (35) := 8;
   Write_BE16 (RX_Frame, 37, Internet_Checksum (RX_Frame, 35, 8));
   NakedQUIC_NIC_Adapter.Process_RX_Frame
     (St, 443, RX_Frame, RX_Len, Now_Ms => 1_010,
      Out_Frame => TX_Frame, Out_Len => TX_Len, Has_Reply => Has_Reply,
      QUIC_View => Q_View, QUIC_MAC => Q_MAC, Has_QUIC => Has_QUIC);
   pragma Assert (Has_Reply and then not Has_QUIC and then TX_Frame (35) = 0);
   Put_Line ("[PASS] ICMP Echo (ping) replied");

   --  3. QUIC v1 Initial datagram on UDP :443
   UDP.Build_Datagram_Frame
     (Cli_UDP, Cli_Cfg, Srv_Cfg.Local_MAC, Srv_Cfg.Local_IP,
      Src_Port => 54321, Dst_Port => 443, Payload => QUIC_Init,
      Out_Frame => RX_Frame, Out_Len => RX_Len, Status => Net_St);
   pragma Assert (Net_St = NakedCore.Status_OK);
   NakedQUIC_NIC_Adapter.Process_RX_Frame
     (St, 443, RX_Frame, RX_Len, Now_Ms => 1_020,
      Out_Frame => TX_Frame, Out_Len => TX_Len, Has_Reply => Has_Reply,
      QUIC_View => Q_View, QUIC_MAC => Q_MAC, Has_QUIC => Has_QUIC);
   pragma Assert (Has_QUIC and then not Has_Reply);
   pragma Assert (Q_View.Src_Port = 54321 and then Q_View.Dst_Port = 443);
   pragma Assert (Q_View.Payload_Len = QUIC_Init'Length);
   Put_Line ("[PASS] UDP :443 QUIC v1 Initial datagram extracted");

   --  4. Build QUIC TX reply frame and verify via NakedCore L2-L4 parser
   NakedQUIC_NIC_Adapter.Build_QUIC_TX_Frame
     (St, Q_MAC, Q_View.Src_IP, Src_Port => 443, Dst_Port => Q_View.Src_Port,
      Payload => QUIC_Init, Out_Frame => TX_Frame, Out_Len => TX_Len, Status => Net_St);
   pragma Assert (Net_St = NakedCore.Status_OK and then TX_Len = 42 + QUIC_Init'Length);
   pragma Assert (St.Stats.QUIC_Tx = 1);
   Put_Line ("[PASS] QUIC TX frame built via NakedCore.Networking.UDP");

   --  5. Non-443 UDP datagram dropped cleanly
   UDP.Build_Datagram_Frame
     (Cli_UDP, Cli_Cfg, Srv_Cfg.Local_MAC, Srv_Cfg.Local_IP,
      Src_Port => 54321, Dst_Port => 9999, Payload => QUIC_Init,
      Out_Frame => RX_Frame, Out_Len => RX_Len, Status => Net_St);
   NakedQUIC_NIC_Adapter.Process_RX_Frame
     (St, 443, RX_Frame, RX_Len, Now_Ms => 1_030,
      Out_Frame => TX_Frame, Out_Len => TX_Len, Has_Reply => Has_Reply,
      QUIC_View => Q_View, QUIC_MAC => Q_MAC, Has_QUIC => Has_QUIC);
   pragma Assert (not Has_QUIC and then not Has_Reply and then St.Stats.Dropped = 1);
   Put_Line ("[PASS] Non-443 UDP port dropped cleanly");

   Put_Line ("ALL NAKEDQUIC NIC TESTS PASSED");
end Test_NakedQUIC_NIC;
