------------------------------------------------------------------------------
--  NakedWT_Kernel_Main — Full Bare-Metal NakedQUIC TLS 1.3 + HTTP/3 Kernel --
--  License: Apache-2.0 | Zero OS | Zero Libc | Zero OpenSSL                --
--                                                                          --
--  Boots directly on x86_64 (Dell I219-LM/e1000 or VirtIO-Net):            --
--    * Hardware RDRAND CSPRNG + RFC 9001 A.1 boot self-test (fail-closed)  --
--    * Hardware RDTSC monotonic millisecond clock                          --
--    * Quiet hot RX loop (zero per-packet UART/FB spam)                    --
--    * 1-second live telemetry HUD: CPU%, die temp (C), QUIC & NIC stats   --
------------------------------------------------------------------------------
with System;
with System.Machine_Code;    use System.Machine_Code;
with Interfaces;             use Interfaces;
with NakedCore.Boot;
with NakedCore.Drivers.Serial;
with NakedCore.Arch.X86_64.Platform;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.Header;        use NakedQUIC.Header;
with NakedQUIC.Crypto;        use NakedQUIC.Crypto;
with NakedQUIC.OS_FFI;        use NakedQUIC.OS_FFI;
with NakedQUIC.Server_Engine; use NakedQUIC.Server_Engine;
with NakedQUIC_E1000;
with NakedWT_Kernel_State;    use NakedWT_Kernel_State;
with NakedWT_IP_Config;

procedure NakedWT_Kernel_Main is
   package Ser renames NakedCore.Drivers.Serial;
   package Plat renames NakedCore.Arch.X86_64.Platform;

   procedure Call_On_Big_Stack (Fn : System.Address)
     with Import, Convention => C, External_Name => "nakedwt_call_on_big_stack";

   function CPU_Has_DTS return Boolean is
      EAX : Unsigned_32 := 0;
   begin
      Asm ("mov $6, %%eax; cpuid",
           Outputs  => Unsigned_32'Asm_Output ("=a", EAX),
           Clobber  => "ebx, ecx, edx, cc",
           Volatile => True);
      return (EAX and 16#01#) /= 0;
   end CPU_Has_DTS;

   function Read_MSR (MSR : Unsigned_32) return Unsigned_64 is
      Lo, Hi : Unsigned_32 := 0;
   begin
      Asm ("rdmsr",
           Inputs   => Unsigned_32'Asm_Input ("c", MSR),
           Outputs  => (Unsigned_32'Asm_Output ("=a", Lo),
                        Unsigned_32'Asm_Output ("=d", Hi)),
           Volatile => True);
      return Unsigned_64 (Lo) or Shift_Left (Unsigned_64 (Hi), 32);
   end Read_MSR;

   Has_DTS    : Boolean := False;
   Tj_Max_C   : Unsigned_64 := 100;

   procedure Read_CPU_Temp_C (Temp_C : out Unsigned_64; Valid : out Boolean) is
      Therm : Unsigned_64;
      Delta_C : Unsigned_64;
   begin
      Temp_C := 0;
      Valid  := False;
      if not Has_DTS then
         return;
      end if;
      Therm := Read_MSR (16#0000_019C#); --  IA32_THERM_STATUS
      if (Therm and 16#8000_0000#) = 0 then
         return;
      end if;
      Delta_C := Shift_Right (Therm, 16) and 16#7F#;
      if Delta_C < Tj_Max_C then
         Temp_C := Tj_Max_C - Delta_C;
         Valid  := True;
      end if;
   end Read_CPU_Temp_C;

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
   Win_Start_Ck : NakedCore.Word_64 := 0;
   Busy_Ck      : NakedCore.Word_64 := 0;
   T0_Ck, T1_Ck : NakedCore.Word_64 := 0;
   Total_Ck     : NakedCore.Word_64 := 0;
   CPU_Pct      : Unsigned_64 := 0;
   Temp_C       : Unsigned_64 := 0;
   Temp_OK      : Boolean := False;
   Peer         : Endpoint;
   Wire         : Datagram;
begin
   NakedCore.Boot.Initialize (Emit_Banner => True);
   Ser.Put_Line ("[NakedQUIC] Booting pure-SPARK QUIC v1/v2 + TLS 1.3 + HTTP/3...");
   Boot_Self_Test_RFC9001;

   Has_DTS := CPU_Has_DTS;
   if Has_DTS then
      declare
         Tgt : constant Unsigned_64 :=
           Shift_Right (Read_MSR (16#0000_01A2#), 16) and 16#FF#;
      begin
         if Tgt >= 60 and then Tgt <= 125 then
            Tj_Max_C := Tgt;
         end if;
      end;
   end if;

   FFI_Bind (Is_V6 => False, Addr16 => Addr16, Port => 443,
             Reuse_Port => False, Status => St);
   if St /= Ok then
      NakedCore.Boot.Panic ("NIC bind :443 failed (e1000/I219-LM and VirtIO-Net)");
   end if;

   Init_Shard (Shard, ID => 1, Count => 1);
   Ser.Put_Line ("[NakedQUIC] Testing 2MiB stack trampoline...");
   Call_On_Big_Stack (Do_Ping'Address);
   Ser.Put_Line ("[NakedQUIC] READY ip=" & NakedWT_IP_Config.IP_Label & " udp=443 alpn=h3 tls13=SPARKNaCl");
   Ser.Put_String ("[HW   ] tsc_hz=");
   Ser.Put_U64 (Plat.TSC_Frequency_Hz);
   Ser.Put_String (" dts_temp=");
   if Has_DTS then
      Ser.Put_String ("on tjmax=");
      Ser.Put_U64 (NakedCore.Word_64 (Tj_Max_C));
      Ser.Put_Line ("C");
   else
      Ser.Put_Line ("n/a");
   end if;

   Win_Start_Ck := Plat.Clock_Ticks;

   loop
      FFI_Monotonic_Ms (Now_Ms);
      FFI_Recv_ECN (Is_V6, P_Addr, P_Port, P_Data, P_Len, P_ECN, Got, St);

      if Got and then P_Len > 0 then
         T0_Ck := Plat.Clock_Ticks;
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
         T1_Ck := Plat.Clock_Ticks;
         if T1_Ck >= T0_Ck then
            Busy_Ck := Busy_Ck + (T1_Ck - T0_Ck);
         end if;
      end if;

      if Now_Ms >= Last_Tick_Ms + 50 then
         Last_Tick_Ms := Now_Ms;
         T0_Ck := Plat.Clock_Ticks;
         Tick_Connections (Shard, Conns, Now_Ms, Cfg.App_Cfg);
         T1_Ck := Plat.Clock_Ticks;
         if T1_Ck >= T0_Ck then
            Busy_Ck := Busy_Ck + (T1_Ck - T0_Ck);
         end if;
      end if;

      if Now_Ms >= Last_Stat_Ms + 1_000 then
         Last_Stat_Ms := Now_Ms;
         T1_Ck := Plat.Clock_Ticks;
         if T1_Ck > Win_Start_Ck then
            Total_Ck := T1_Ck - Win_Start_Ck;
            if Busy_Ck >= Total_Ck then
               CPU_Pct := 100;
            else
               CPU_Pct := Unsigned_64 ((Busy_Ck * 100) / Total_Ck);
            end if;
         else
            CPU_Pct := 0;
         end if;
         Win_Start_Ck := T1_Ck;
         Busy_Ck      := 0;

         Read_CPU_Temp_C (Temp_C, Temp_OK);
         Ser.Put_String ("[TELEM] up_s=");
         Ser.Put_U64 (NakedCore.Word_64 (Now_Ms / 1_000));
         Ser.Put_String (" cpu=");
         Ser.Put_U64 (NakedCore.Word_64 (CPU_Pct));
         Ser.Put_String ("% temp=");
         if Temp_OK then
            Ser.Put_U64 (NakedCore.Word_64 (Temp_C));
            Ser.Put_String ("C");
         else
            Ser.Put_String ("n/a");
         end if;
         Ser.Put_String (" hs=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Handshakes_Ok));
         Ser.Put_String (" conns=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Table.Active_Count));
         Ser.Put_String (" rx=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Packets_Rx));
         Ser.Put_String (" tx=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Packets_Tx));
         Ser.Put_String (" err=");
         Ser.Put_U64 (NakedCore.Word_64 (Shard.Metrics.Send_Errors));
         Ser.New_Line;
         NakedQUIC_E1000.E1000_Print_Telemetry;
      end if;
   end loop;
end NakedWT_Kernel_Main;
