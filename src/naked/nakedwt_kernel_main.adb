------------------------------------------------------------------------------
--  NakedWT_Kernel_Main — Full Bare-Metal NakedQUIC TLS 1.3 + HTTP/3 Kernel --
--  License: Apache-2.0 | Zero OS | Zero Libc | Zero OpenSSL                --
--                                                                          --
--  Boots directly on x86_64 under QEMU via NakedCore.Boot:                 --
--    * Brings up VirtIO-Net PCI NIC via NakedQUIC.OS_FFI.FFI_Bind (:443)    --
--    * Initializes full NakedQUIC.Server_Engine (QUIC v1/v2 + TLS 1.3 + H3) --
--    * Feeds live UDP :443 datagrams straight into Handle_Datagram         --
--    * Emits real encrypted QUIC/TLS/HTTP3 responses back to Mac client    --
------------------------------------------------------------------------------
with System;
with NakedCore.Boot;
with NakedCore.Drivers.Serial;
with NakedCore.Arch.X86_64.Platform;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.Header;        use NakedQUIC.Header;
with NakedQUIC.Crypto;        use NakedQUIC.Crypto;
with NakedQUIC.OS_FFI;        use NakedQUIC.OS_FFI;
with NakedQUIC.Server_Engine; use NakedQUIC.Server_Engine;
with NakedWT_Kernel_State;   use NakedWT_Kernel_State;
with NakedWT_IP_Config;

procedure NakedWT_Kernel_Main is
   package Ser renames NakedCore.Drivers.Serial;

   procedure Call_On_Big_Stack (Fn : System.Address)
     with Import, Convention => C, External_Name => "nakedwt_call_on_big_stack";

   procedure Boot_Self_Test_RFC9001 is
      DCID : Connection_ID := Empty_CID;
      CK   : QUIC_Keys;
      SK   : QUIC_Keys;
      Exp_Key : constant Byte_Array (1 .. 16) :=
        (16#1F#, 16#36#, 16#96#, 16#13#, 16#DD#, 16#76#, 16#D5#, 16#46#,
         16#77#, 16#30#, 16#EF#, 16#CB#, 16#E3#, 16#B1#, 16#A2#, 16#2D#);
      Exp_IV : constant Byte_Array (1 .. 12) :=
        (16#FA#, 16#04#, 16#4B#, 16#2F#, 16#42#, 16#A3#,
         16#FD#, 16#3B#, 16#46#, 16#FB#, 16#25#, 16#5C#);
      Exp_HP : constant Byte_Array (1 .. 16) :=
        (16#9F#, 16#50#, 16#44#, 16#9E#, 16#04#, 16#A0#, 16#E8#, 16#10#,
         16#28#, 16#3A#, 16#1E#, 16#99#, 16#33#, 16#AD#, 16#ED#, 16#D2#);
      RNG_Test : Byte_Array (1 .. 16);
      RNG_St   : Status_Code;
   begin
      DCID.Length := 8;
      DCID.Data (1 .. 8) := (16#83#, 16#94#, 16#C8#, 16#F0#, 16#3E#, 16#51#, 16#57#, 16#08#);
      Derive_Initial_Keys_Version (1, DCID, CK, SK);
      if CK.Key /= Exp_Key or else CK.IV /= Exp_IV or else CK.HP /= Exp_HP then
         NakedCore.Boot.Panic ("RFC 9001 A.1 crypto self-test FAILED (check compiler opt)");
      end if;
      FFI_Random_Bytes (RNG_Test, RNG_St);
      if RNG_St /= Ok then
         NakedCore.Boot.Panic ("Hardware RDRAND CSPRNG unavailable (fail-closed)");
      end if;
      Ser.Put_Line ("[NakedQUIC] Self-test PASS: RFC9001 A.1 + hardware RDRAND OK");
   end Boot_Self_Test_RFC9001;

   Addr16 : constant Addr16_Bytes :=
     (NakedWT_IP_Config.IP_1, NakedWT_IP_Config.IP_2,
      NakedWT_IP_Config.IP_3, NakedWT_IP_Config.IP_4, others => 0);
   St     : Status_Code;

   Is_V6  : Boolean;
   P_Addr : Addr16_Bytes;
   P_Port : Port_Number;
   P_Data : Datagram_Buffer;
   P_Len  : Datagram_Length;
   P_ECN  : Raw_ECN_Bits;
   Got    : Boolean;
   Now_Ms       : U64 := 0;
   Last_Tick_Ms : U64 := 0;
   Last_Stat_Ms : U64 := 0;
   Last_HS_Ok   : U64 := 0;
   RX_Events    : U64 := 0;
   Peer         : Endpoint;
   Wire         : Datagram;
begin
   NakedCore.Boot.Initialize (Emit_Banner => True);
   Ser.Put_Line ("[NakedQUIC] Booting pure-SPARK QUIC v1/v2 + TLS 1.3 + HTTP/3...");
   Boot_Self_Test_RFC9001;

   FFI_Bind (Is_V6 => False, Addr16 => Addr16, Port => 443,
             Reuse_Port => False, Status => St);
   if St /= Ok then
      NakedCore.Boot.Panic ("NIC bind :443 failed (e1000/I219-LM and VirtIO-Net)");
   end if;

   Init_Shard (Shard, ID => 1, Count => 1);
   Ser.Put_Line ("[NakedQUIC] Testing 2MiB stack trampoline...");
   Call_On_Big_Stack (Do_Ping'Address);
   Ser.Put_Line ("[NakedQUIC] READY ip=" & NakedWT_IP_Config.IP_Label & " udp=443 alpn=h3 tls13=SPARKNaCl");
   Ser.Put_String ("[NakedQUIC] TSC Hz=");
   Ser.Put_U64 (NakedCore.Arch.X86_64.Platform.TSC_Frequency_Hz);
   Ser.New_Line;

   loop
      FFI_Monotonic_Ms (Now_Ms);
      FFI_Recv_ECN (Is_V6, P_Addr, P_Port, P_Data, P_Len, P_ECN, Got, St);

      if Got and then P_Len > 0 then
         RX_Events := RX_Events + 1;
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
         if Shard.Metrics.Handshakes_Ok > Last_HS_Ok then
            Last_HS_Ok := Shard.Metrics.Handshakes_Ok;
            Ser.Put_String ("[NakedQUIC] HANDSHAKE_OK #");
            Ser.Put_U64 (NakedCore.Word_64 (Last_HS_Ok));
            Ser.Put_String (" t_ms=");
            Ser.Put_U64 (NakedCore.Word_64 (Now_Ms));
            Ser.New_Line;
         end if;
      end if;

      if Now_Ms >= Last_Tick_Ms + 50 then
         Last_Tick_Ms := Now_Ms;
         Tick_Connections (Shard, Conns, Now_Ms, Cfg.App_Cfg);
      end if;

      if Now_Ms >= Last_Stat_Ms + 5_000 then
         Last_Stat_Ms := Now_Ms;
         Ser.Put_String ("[TELEM] up_ms=");
         Ser.Put_U64 (NakedCore.Word_64 (Now_Ms));
         Ser.Put_String (" rx=");
         Ser.Put_U64 (NakedCore.Word_64 (RX_Events));
         Ser.Put_String (" tx=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Packets_Tx));
         Ser.Put_String (" hs=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Handshakes_Ok));
         Ser.New_Line;
      end if;
   end loop;
end NakedWT_Kernel_Main;
