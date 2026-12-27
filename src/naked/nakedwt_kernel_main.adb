------------------------------------------------------------------------------
--  NakedWT_Kernel_Main — Full Bare-Metal NakedQUIC TLS 1.3 + HTTP/3 Kernel --
--  License: Apache-2.0 | Zero OS | Zero Libc | Zero OpenSSL                --
--                                                                          --
--  Boots directly on x86_64 under QEMU via NakedCore.Boot:                 --
--    * Brings up VirtIO-Net PCI NIC via Sparquic.OS_FFI.FFI_Bind (:443)    --
--    * Initializes full Sparquic.Server_Engine (QUIC v1/v2 + TLS 1.3 + H3) --
--    * Feeds live UDP :443 datagrams straight into Handle_Datagram         --
--    * Emits real encrypted QUIC/TLS/HTTP3 responses back to Mac client    --
------------------------------------------------------------------------------
with System;
with NakedCore.Boot;
with NakedCore.Drivers.Serial;
with Sparquic.Types;         use Sparquic.Types;
with Sparquic.OS_FFI;        use Sparquic.OS_FFI;
with Sparquic.Server_Engine; use Sparquic.Server_Engine;
with NakedWT_Kernel_State;   use NakedWT_Kernel_State;

procedure NakedWT_Kernel_Main is
   package Ser renames NakedCore.Drivers.Serial;

   procedure Call_On_Big_Stack (Fn : System.Address)
     with Import, Convention => C, External_Name => "nakedwt_call_on_big_stack";

   Addr16 : constant Addr16_Bytes := (10, 0, 2, 15, others => 0);
   St     : Status_Code;

   Is_V6  : Boolean;
   P_Addr : Addr16_Bytes;
   P_Port : Port_Number;
   P_Data : Datagram_Buffer;
   P_Len  : Datagram_Length;
   P_ECN  : Raw_ECN_Bits;
   Got    : Boolean;
   Now_Ms : U64 := 0;
   Peer   : Endpoint;
   Wire   : Datagram;
begin
   NakedCore.Boot.Initialize (Emit_Banner => True);
   Ser.Put_Line ("[NakedQUIC] Booting pure-SPARK QUIC v1/v2 + TLS 1.3 + HTTP/3...");

   FFI_Bind (Is_V6 => False, Addr16 => Addr16, Port => 443,
             Reuse_Port => False, Status => St);
   if St /= Ok then
      NakedCore.Boot.Panic ("VirtIO-Net bind :443 failed");
   end if;

   Init_Shard (Shard, ID => 1, Count => 1);
   Ser.Put_Line ("[NakedQUIC] Testing 2MiB stack trampoline...");
   Call_On_Big_Stack (Do_Ping'Address);
   Ser.Put_Line ("[NakedQUIC] READY ip=10.0.2.15 udp=443 alpn=h3 tls13=SPARKNaCl");

   loop
      FFI_Monotonic_Ms (Now_Ms);
      FFI_Recv_ECN (Is_V6, P_Addr, P_Port, P_Data, P_Len, P_ECN, Got, St);

      if Got and then P_Len > 0 then
         Ser.Put_Line ("[NakedQUIC] RX datagram -> Handle_Datagram");
         Peer :=
           (Addr => (Family => IPv4,
                     V4     => (P_Addr (1), P_Addr (2), P_Addr (3), P_Addr (4))),
            Port => P_Port);
         Wire.Data   := P_Data;
         Wire.Length := P_Len;

         Cur_Peer   := Peer;
         Cur_Wire   := Wire;
         Cur_Now_Ms := Now_Ms;
         Call_On_Big_Stack (Do_Handle_Packet'Address);
         if Shard.Metrics.Packets_Tx > 0 then
            Ser.Put_Line ("[NakedQUIC] TX encrypted QUIC response!");
         end if;
         if Shard.Metrics.Handshakes_Ok > 0 then
            Ser.Put_Line ("[NakedQUIC] HANDSHAKE_OK (TLS 1.3 + QUIC v1 + H3)!");
         end if;
      end if;

      if (Now_Ms mod 64) = 0 then
         Tick_Connections (Shard, Conns, Now_Ms, Cfg.App_Cfg);
      end if;
   end loop;
end NakedWT_Kernel_Main;
