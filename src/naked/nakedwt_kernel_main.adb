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
with NakedCore.Drivers.FB_Console;
with NakedCore.Arch.X86_64.Platform;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.App_Config;    use NakedQUIC.App_Config;
with NakedQUIC.Header;        use NakedQUIC.Header;
with NakedQUIC.Crypto;        use NakedQUIC.Crypto;
with NakedQUIC.OS_FFI;        use NakedQUIC.OS_FFI;
with NakedQUIC.Server_Engine; use NakedQUIC.Server_Engine;
with NakedQUIC_E1000;
with NakedWT_Kernel_State;    use NakedWT_Kernel_State;
with NakedWT_IP_Config;

procedure NakedWT_Kernel_Main is
   package Ser renames NakedCore.Drivers.Serial;
   package FB  renames NakedCore.Drivers.FB_Console;
   package Plat renames NakedCore.Arch.X86_64.Platform;

   procedure App_S (B : in out String; P : in out Natural; S : String) is
   begin
      for I in S'Range loop
         exit when P >= B'Last;
         P := P + 1;
         B (P) := S (I);
      end loop;
   end App_S;

   procedure App_U (B : in out String; P : in out Natural; V : Unsigned_64) is
      Tmp : String (1 .. 20);
      Idx : Natural := 0;
      Cur : Unsigned_64 := V;
   begin
      if Cur = 0 then
         App_S (B, P, "0");
         return;
      end if;
      while Cur > 0 and then Idx < Tmp'Last loop
         Idx := Idx + 1;
         Tmp (Idx) := Character'Val (Character'Pos ('0') + Natural (Cur mod 10));
         Cur := Cur / 10;
      end loop;
      for I in reverse 1 .. Idx loop
         App_S (B, P, (1 => Tmp (I)));
      end loop;
   end App_U;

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
   CPU_Pct       : Unsigned_64 := 0;
   Temp_C        : Unsigned_64 := 0;
   Temp_OK       : Boolean := False;
   Caps          : Plat.Platform_Capabilities;
   TSC_Per_Us    : NakedCore.Word_64 := 1_000;
   Win_Pkt_Cnt   : NakedCore.Word_64 := 0;
   Win_Pkt_MaxUs : NakedCore.Word_64 := 0;
   Win_Pkt_SumUs : NakedCore.Word_64 := 0;
   Peer          : Endpoint;
   Wire          : Datagram;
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

   Caps := Plat.Get_Capabilities;
   if Caps.TSC_Hz >= 1_000_000 then
      TSC_Per_Us := Caps.TSC_Hz / 1_000_000;
   end if;

   --  Dynamic RAM-aware high-memory connection table mapping:
   --    * >= 8 GiB RAM (e.g. 24 GB Dell): map at 4 GiB (above PCI MMIO hole)
   --    * <  8 GiB RAM (e.g.  2 GB QEMU): map at 256 MiB inside guest RAM
   declare
      Usable_B  : constant Unsigned_64 := Unsigned_64 (Caps.Usable_RAM_Bytes);
      Base_PA   : Unsigned_64;
      Budget_B  : Unsigned_64;
      Slot_Cap  : Unsigned_64;
      Map_B     : Unsigned_64;
      Map_OK    : Boolean := False;
      Two_MiB   : constant Unsigned_64 := 16#0020_0000#;
      Reserve_B : constant Unsigned_64 := 512 * 1024 * 1024;
   begin
      if Usable_B >= 8 * 1024 * 1024 * 1024 then
         Base_PA  := 16#0000_0001_0000_0000#; --  4 GiB
         Budget_B := Usable_B - (4 * 1024 * 1024 * 1024);
      else
         Base_PA  := 16#0000_0000_1000_0000#; --  256 MiB
         Budget_B := (if Usable_B > Reserve_B then Usable_B - Reserve_B else 16 * 1024 * 1024);
      end if;

      --  Use up to 50% of available high-RAM budget (capped at App_Max_Connections)
      Budget_B := Budget_B / 2;
      Slot_Cap := Budget_B / Dyn_Conn_Bytes;
      if Slot_Cap < 64 then
         Slot_Cap := 64;
      elsif Slot_Cap > Unsigned_64 (App_Max_Connections) then
         Slot_Cap := Unsigned_64 (App_Max_Connections);
      end if;

      Map_B := ((Slot_Cap * Dyn_Conn_Bytes + Two_MiB - 1) / Two_MiB) * Two_MiB;
      Plat.Ensure_Physical_Mapped
        (Phys_Base  => NakedCore.Phys_Addr (Base_PA),
         Size_Bytes => NakedCore.Word_64 (Map_B),
         Is_MMIO    => False,
         Success    => Map_OK);
      if not Map_OK then
         NakedCore.Boot.Panic ("Ensure_Physical_Mapped failed for dynamic Conns table");
      end if;

      Attach_High_RAM_Conns (Base_PA, Positive (Slot_Cap));
      Dyn_Mapped_MB := Map_B / (1024 * 1024);
      Zero_Mapped_Conns (Positive (Slot_Cap));
      Cfg.App_Cfg.Soft_Max_Connections := Positive (Slot_Cap);
      Ser.Put_String ("[MEM  ] Dynamic Conns=");
      Ser.Put_U64 (NakedCore.Word_64 (Dyn_Max_Conns));
      Ser.Put_String (" mapped_mb=");
      Ser.Put_U64 (NakedCore.Word_64 (Dyn_Mapped_MB));
      Ser.Put_String (" conn_b=");
      Ser.Put_U64 (NakedCore.Word_64 (Dyn_Conn_Bytes));
      Ser.New_Line;
   end;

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
            declare
               Delta_Ck : constant NakedCore.Word_64 := T1_Ck - T0_Ck;
               Delta_Us : constant NakedCore.Word_64 := Delta_Ck / TSC_Per_Us;
            begin
               Busy_Ck       := Busy_Ck + Delta_Ck;
               Win_Pkt_Cnt   := Win_Pkt_Cnt + 1;
               Win_Pkt_SumUs := Win_Pkt_SumUs + Delta_Us;
               if Delta_Us > Win_Pkt_MaxUs then
                  Win_Pkt_MaxUs := Delta_Us;
               end if;
            end;
         end if;
      else
         --  Reduce die temperature & power draw while idle (was 98C tight-spin)
         for P in 1 .. 16 loop
            pragma Unreferenced (P);
            Asm ("pause", Volatile => True);
         end loop;
      end if;

      if Now_Ms >= Last_Tick_Ms + 50 then
         Last_Tick_Ms := Now_Ms;
         T0_Ck := Plat.Clock_Ticks;
         Tick_Connections (Shard, Conns_Ptr.all, Now_Ms, Cfg.App_Cfg);
         T1_Ck := Plat.Clock_Ticks;
         if T1_Ck >= T0_Ck then
            declare
               Delta_Ck : constant NakedCore.Word_64 := T1_Ck - T0_Ck;
               Delta_Us : constant NakedCore.Word_64 := Delta_Ck / TSC_Per_Us;
            begin
               Busy_Ck       := Busy_Ck + Delta_Ck;
               Win_Pkt_Cnt   := Win_Pkt_Cnt + 1;
               Win_Pkt_SumUs := Win_Pkt_SumUs + Delta_Us;
               if Delta_Us > Win_Pkt_MaxUs then
                  Win_Pkt_MaxUs := Delta_Us;
               end if;
            end;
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
         declare
            T_Line : String (1 .. 160) := (others => ' ');
            T_Len  : Natural := 0;
            C_Line : String (1 .. 160) := (others => ' ');
            C_Len  : Natural := 0;
            M_Line : String (1 .. 160) := (others => ' ');
            M_Len  : Natural := 0;
            N_Line : String (1 .. 160) := (others => ' ');
            N_Len  : Natural := 0;
            All_Ln : String (1 .. 512) := (others => ' ');
            All_L  : Natural := 0;
            Avg_Us : constant Unsigned_64 :=
              (if Win_Pkt_Cnt > 0 then Unsigned_64 (Win_Pkt_SumUs / Win_Pkt_Cnt) else 0);
         begin
            App_S (T_Line, T_Len, "[TELEM] up=");
            App_U (T_Line, T_Len, Unsigned_64 (Now_Ms / 1_000));
            App_S (T_Line, T_Len, "s c0=");
            App_U (T_Line, T_Len, CPU_Pct);
            App_S (T_Line, T_Len, "% temp=");
            if Temp_OK then
               App_U (T_Line, T_Len, Temp_C);
               App_S (T_Line, T_Len, "C");
            else
               App_S (T_Line, T_Len, "n/a");
            end if;
            App_S (T_Line, T_Len, " hs=");
            App_U (T_Line, T_Len, Unsigned_64 (Shard.Metrics.Handshakes_Ok));
            App_S (T_Line, T_Len, " conns=");
            App_U (T_Line, T_Len, Unsigned_64 (Shard.Table.Active_Count));
            App_S (T_Line, T_Len, " rx=");
            App_U (T_Line, T_Len, Unsigned_64 (Shard.Metrics.Packets_Rx));
            App_S (T_Line, T_Len, " tx=");
            App_U (T_Line, T_Len, Unsigned_64 (Shard.Metrics.Packets_Tx));
            App_S (T_Line, T_Len, " err=");
            App_U (T_Line, T_Len, Unsigned_64 (Shard.Metrics.Send_Errors));

            App_S (C_Line, C_Len, "[CORES] det=");
            App_U (C_Line, C_Len, Unsigned_64 (Caps.Detected_Cores));
            App_S (C_Line, C_Len, " on=");
            App_U (C_Line, C_Len, Unsigned_64 (Caps.Online_Cores));
            App_S (C_Line, C_Len, " numa=");
            App_U (C_Line, C_Len, Unsigned_64 (Caps.NUMA_Nodes));
            App_S (C_Line, C_Len, " c0=");
            App_U (C_Line, C_Len, CPU_Pct);
            App_S (C_Line, C_Len, "% c1..N=idle tsc_mhz=");
            App_U (C_Line, C_Len, Unsigned_64 (Caps.TSC_Hz / 1_000_000));
            App_S (C_Line, C_Len, " tjmax=");
            App_U (C_Line, C_Len, Tj_Max_C);
            App_S (C_Line, C_Len, "C");

            App_S (M_Line, M_Len, "[DEBUG] ram_mb=");
            App_U (M_Line, M_Len, Unsigned_64 (Caps.Usable_RAM_Bytes / (1024 * 1024)));
            App_S (M_Line, M_Len, " max_c=");
            App_U (M_Line, M_Len, Unsigned_64 (Dyn_Max_Conns));
            App_S (M_Line, M_Len, " map_mb=");
            App_U (M_Line, M_Len, Dyn_Mapped_MB);
            App_S (M_Line, M_Len, " avg_us=");
            App_U (M_Line, M_Len, Avg_Us);
            App_S (M_Line, M_Len, " max_us=");
            App_U (M_Line, M_Len, Unsigned_64 (Win_Pkt_MaxUs));
            App_S (M_Line, M_Len, " pps=");
            App_U (M_Line, M_Len, Unsigned_64 (Win_Pkt_Cnt));
            App_S (M_Line, M_Len, " rdrand=");
            App_S (M_Line, M_Len, (if Caps.Has_RdRand then "1" else "0"));
            App_S (M_Line, M_Len, " iommu=");
            App_S (M_Line, M_Len, (if Caps.Has_IOMMU then "1" else "0"));

            Win_Pkt_Cnt   := 0;
            Win_Pkt_SumUs := 0;
            Win_Pkt_MaxUs := 0;

            --  Publish all 3 lines to UDP :9443 responder (+ [NIC  ] appended there)
            App_S (All_Ln, All_L, T_Line (1 .. T_Len));
            App_S (All_Ln, All_L, (1 => ASCII.LF));
            App_S (All_Ln, All_L, C_Line (1 .. C_Len));
            App_S (All_Ln, All_L, (1 => ASCII.LF));
            App_S (All_Ln, All_L, M_Line (1 .. M_Len));
            NakedQUIC_E1000.Set_Telemetry_Summary (All_Ln (1 .. All_L));
            NakedQUIC_E1000.Format_NIC_Telemetry (N_Line, N_Len);

            --  Fixed non-scrolling 5-row bottom HUD (zero GOP scroll stall!)
            if FB.Is_Active then
               FB.Draw_HUD_Line (0, "=== NAKEDWEBTRANSPORT TELEMETRY (ip=" & NakedWT_IP_Config.IP_Label & " :443 / udp :9443) ===", Accent => True);
               FB.Draw_HUD_Line (1, T_Line (1 .. T_Len));
               FB.Draw_HUD_Line (2, C_Line (1 .. C_Len));
               FB.Draw_HUD_Line (3, M_Line (1 .. M_Len));
               FB.Draw_HUD_Line (4, N_Line (1 .. N_Len));
            else
               Ser.Put_Line (T_Line (1 .. T_Len));
               Ser.Put_Line (C_Line (1 .. C_Len));
               Ser.Put_Line (M_Line (1 .. M_Len));
               Ser.Put_Line (N_Line (1 .. N_Len));
            end if;
         end;
      end if;
   end loop;
end NakedWT_Kernel_Main;
