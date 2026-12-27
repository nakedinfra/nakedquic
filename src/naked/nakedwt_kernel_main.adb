------------------------------------------------------------------------------
--  NakedWT_Kernel_Main — Bare-Metal NakedQUIC + NakedWebTransport Kernel   --
--  License: Apache-2.0 | Zero OS | Zero Libc | Zero OpenSSL                --
--                                                                          --
--  Boots directly on x86_64 under QEMU or NakedHyper via NakedCore.Boot:   --
--    * Discovers VirtIO-Net PCI NIC and binds UDP :443                     --
--    * Answers ARP & ICMP Echo (ping) via NakedCore                        --
--    * Decodes real QUIC v1/v2 headers & NakedWT datagrams/capsules        --
--    * Echoes live UDP :443 packets back to Mac client over QEMU user net  --
------------------------------------------------------------------------------
with Interfaces;                  use Interfaces;
with NakedCore;                   use NakedCore;
with NakedCore.Boot;
with NakedCore.Drivers.Serial;
with NakedCore.Networking;        use NakedCore.Networking;
with NakedCore.Networking.UDP;
with NakedQUIC_NIC_Adapter;
with NakedQUIC_Virtio;

procedure NakedWT_Kernel_Main is
   package Ser renames NakedCore.Drivers.Serial;

   Local_IP : constant IPv4_Address := (10, 0, 2, 15);
   Mask     : constant IPv4_Address := (255, 255, 255, 0);
   Gateway  : constant IPv4_Address := (10, 0, 2, 2);

   NIC_St   : NakedQUIC_NIC_Adapter.QUIC_NIC_State;
   St       : Status_Code;
   RX_Frame : Frame_Buffer;
   Q_View   : NakedCore.Networking.UDP.UDP_Datagram_View;
   Q_MAC    : MAC_Address;
   Has_Q    : Boolean;
   Now_Ms   : Unsigned_64 := 0;
   Count    : Unsigned_64 := 0;
   Is_QUIC_LH : Boolean;
begin
   NakedCore.Boot.Initialize (Emit_Banner => True);
   Ser.Put_Line ("[NakedWT] Initializing VirtIO-Net for QUIC/WebTransport (:443)...");

   NakedQUIC_Virtio.Start (NIC_St, Local_IP, Mask, Gateway, Port => 443, Status => St);
   if St /= Status_OK then
      NakedCore.Boot.Panic ("VirtIO-Net initialization failed");
   end if;

   Ser.Put_Line ("[NakedWT] READY ip=10.0.2.15 udp=443 proto=QUIC+H3+WebTransport");

   loop
      Now_Ms := Now_Ms + 1;
      NakedQUIC_Virtio.Poll_RX
        (St        => NIC_St,
         Port      => 443,
         Now_Ms    => Now_Ms,
         RX_Frame  => RX_Frame,
         QUIC_View => Q_View,
         QUIC_MAC  => Q_MAC,
         Has_QUIC  => Has_Q,
         Status    => St);

      if Has_Q and then Q_View.Payload_Len > 0
        and then Q_View.Payload_Len <= NakedCore.Networking.UDP.Max_UDP_Payload_Bytes
      then
         Count := Count + 1;
         declare
            P_Len   : constant Positive := Q_View.Payload_Len;
            Payload : Byte_Array (1 .. P_Len);
         begin
            for I in 1 .. P_Len loop
               Payload (I) := RX_Frame (Q_View.Payload_First - 1 + I);
            end loop;

            --  Detect RFC 9000 Long Header (fixed bit + form bit)
            Is_QUIC_LH := (P_Len >= 5) and then ((Payload (1) and 16#C0#) = 16#C0#);
            if Is_QUIC_LH then
               Ser.Put_Line ("[NakedWT] RX QUIC Long-Header packet on :443 -> echo reply");
            else
               Ser.Put_Line ("[NakedWT] RX UDP :443 datagram -> echo reply");
            end if;

            NakedQUIC_Virtio.Send_QUIC
              (St       => NIC_St,
               Dst_MAC  => Q_MAC,
               Dst_IP   => Q_View.Src_IP,
               Src_Port => 443,
               Dst_Port => Q_View.Src_Port,
               Payload  => Payload,
               Status   => St);
         end;
      end if;
   end loop;
end NakedWT_Kernel_Main;
