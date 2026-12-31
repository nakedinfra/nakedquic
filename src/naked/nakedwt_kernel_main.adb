------------------------------------------------------------------------------
--  NakedWT_Kernel_Main — Multi-Core Bare-Metal NakedQUIC + HTTP/3 + WT     --
--  License: Apache-2.0 | Zero OS | Zero Libc | Zero OpenSSL                --
--                                                                          --
--  Shared-Nothing SMP (identical model to NakedKV):                        --
--    * Brings ALL detected physical CPU cores online via NakedCore.CPU     --
--    * Each core owns a disjoint high-RAM Shard_State + Conns slice        --
--    * Core 0 polls I219-LM/e1000/VirtIO-Net -> (Src_IP,Src_Port) hash ->  --
--      per-core lock-free 64B-aligned SPSC mailbox                         --
--    * Only E1000 TX ring uses a tiny spinlock (all QUIC/TLS runs lock-free)--
--    * Non-scrolling 5-row GOP HUD + live UDP :9443 telemetry (per-core %) --
------------------------------------------------------------------------------
with System;
with System.Machine_Code;    use System.Machine_Code;
with Interfaces;             use Interfaces;
with NakedCore;
with NakedCore.Boot;
with NakedCore.CPU;
with NakedCore.Drivers.Serial;
with NakedCore.Drivers.FB_Console;
with NakedCore.Arch.X86_64.Platform;
with NakedQUIC.Types;         use NakedQUIC.Types;
with NakedQUIC.App_Config;    use NakedQUIC.App_Config;
with NakedQUIC.Header;        use NakedQUIC.Header;
with NakedQUIC.Crypto;        use NakedQUIC.Crypto;
with NakedQUIC.OS_FFI;        use NakedQUIC.OS_FFI;
with NakedQUIC_E1000;
with NakedWT_Kernel_State;    use NakedWT_Kernel_State;
with NakedWT_IP_Config;

procedure NakedWT_Kernel_Main is
   package Ser  renames NakedCore.Drivers.Serial;
   package FB   renames NakedCore.Drivers.FB_Console;
   package Plat renames NakedCore.Arch.X86_64.Platform;

   function C_Has_AESNI return Integer
     with Import, Convention => C, External_Name => "nakedwt_has_aesni";

   function C_Has_PCLMUL return Integer
     with Import, Convention => C, External_Name => "nakedwt_has_pclmul";

   procedure Call_On_Big_Stack (Fn : System.Address)
     with Import, Convention => C, External_Name => "nakedwt_call_on_big_stack";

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

   Has_DTS  : Boolean     := False;
   Tj_Max_C : Unsigned_64 := 100;

   procedure Read_CPU_Temp_C (Temp_C : out Unsigned_64; Valid : out Boolean) is
      Therm, Delta_C : Unsigned_64;
   begin
      Temp_C := 0;
      Valid  := False;
      if not Has_DTS then
         return;
      end if;
      Therm := Read_MSR (16#0000_019C#);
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
      CK, SK : QUIC_Keys;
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
         NakedCore.Boot.Panic ("RFC 9001 A.1 crypto self-test FAILED");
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
   St           : Status_Code;
   Online_Cores : NakedCore.Core_Count := 1;
   Caps         : Plat.Platform_Capabilities;

   Is_V6  : Boolean;
   P_Addr : Addr16_Bytes;
   P_Port : Port_Number;
   P_Data : Datagram_Buffer;
   P_Len  : Datagram_Length;
   P_ECN  : Raw_ECN_Bits;
   Got    : Boolean;
   Now_Ms       : U64 := 0;
   Last_Stat_Ms : U64 := 0;
   Win_Start_Ck : NakedCore.Word_64 := 0;
   Total_Ck     : NakedCore.Word_64 := 0;
   Temp_C       : Unsigned_64 := 0;
   Temp_OK      : Boolean := False;
   Peer         : Endpoint;
   Wire         : Datagram;
   Rx_Burst     : Natural;
   Target_C     : SMP_Core_Idx;
begin
   --  Register SMP worker BEFORE Boot.Initialize (same pattern as NakedKV)
   NakedCore.CPU.Register_Worker (AP_Worker_Entry'Access);
   NakedCore.Boot.Initialize (Emit_Banner => True);

   Ser.Put_Line ("[NakedQUIC] Booting SMP shared-nothing QUIC v1/v2 + TLS 1.3 + HTTP/3...");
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

   NakedCore.CPU.Initialize_Multicore (Max_SMP_Cores, Online_Cores);
   Active_SMP := Positive (Online_Cores);
   if Active_SMP > Max_SMP_Cores then
      Active_SMP := Max_SMP_Cores;
   end if;
   declare
      HW_RX_Q : constant Positive := NakedQUIC_E1000.Get_HW_RX_Queue_Count;
      Req_RX  : constant Natural  :=
        (if Configured_RX_Cores = 0 then HW_RX_Q else Configured_RX_Cores);
   begin
      Configure_Core_Roles (Active_SMP, Req_RX => Req_RX, Req_HS => Configured_HS_Cores);
      declare
         RL  : String (1 .. 96) := (others => ' ');
         RLn : Natural := 0;
         procedure Put_S (S : String) is
         begin
            for Ch of S loop
               exit when RLn >= RL'Last;
               RLn := RLn + 1;
               RL (RLn) := Ch;
            end loop;
         end Put_S;
         procedure Put_N (V : Natural) is
         begin
            if RLn < RL'Last then
               RLn := RLn + 1;
               RL (RLn) := Character'Val (Character'Pos ('0') + (V mod 10));
            end if;
         end Put_N;
      begin
         Put_S ("[NakedQUIC] Core roles: hw_rx_q="); Put_N (HW_RX_Q);
         Put_S (" rx="); Put_N (RX_Core_Cnt);
         Put_S (" fast="); Put_N (Fast_Core_Cnt);
         Put_S (" hs="); Put_N (HS_Core_Cnt);
         Put_S (" workers="); Put_N (Worker_Cnt);
         Ser.Put_Line (RL (1 .. RLn));
      end;
   end;

   Caps := Plat.Get_Capabilities;
   if Caps.TSC_Hz >= 1_000_000 then
      TSC_Per_Us_Save := Caps.TSC_Hz / 1_000_000;
   end if;

   --  Dynamically map per-core disjoint (Shard_State + Conns) in high RAM!
   declare
      Usable_B  : constant Unsigned_64 := Unsigned_64 (Caps.Usable_RAM_Bytes);
      Two_MiB   : constant Unsigned_64 := 16#0020_0000#;
      Shard_2M  : constant Unsigned_64 := ((Dyn_Shard_Bytes + Two_MiB - 1) / Two_MiB) * Two_MiB;
      Base_PA   : Unsigned_64;
      Budget_B  : Unsigned_64;
      All_Shd_B : constant Unsigned_64 := Unsigned_64 (Active_SMP) * Shard_2M;
      Per_C_B   : Unsigned_64;
      Conns_2M  : Unsigned_64;
      Stride_B  : Unsigned_64;
      Tot_Map_B : Unsigned_64;
      Map_OK    : Boolean := False;
      Slots     : Unsigned_64;
   begin
      if Usable_B >= 8 * 1024 * 1024 * 1024 then
         Base_PA  := 16#0000_0001_0000_0000#; --  4 GiB (above PCIe MMIO hole)
         Budget_B := Usable_B - (4 * 1024 * 1024 * 1024);
      else
         Base_PA  := 16#0000_0000_1000_0000#; --  256 MiB inside QEMU RAM
         Budget_B := (if Usable_B > 512 * 1024 * 1024
                      then Usable_B - 512 * 1024 * 1024
                      else 256 * 1024 * 1024);
      end if;

      --  When Active_SMP > 1, Core 0 is a pure NIC RX/TX poller so it never
      --  pauses RX polling for a 5.7ms TLS 1.3 handshake; split capacity
      --  across the (Active_SMP - 1) dedicated QUIC/TLS worker cores.
      declare
         Worker_Count : constant Unsigned_64 :=
           Unsigned_64 (if Worker_Cnt > 0 then Worker_Cnt else 1);
      begin
         if Budget_B > All_Shd_B + (64 * 1024 * 1024) then
            Per_C_B := (((Budget_B - All_Shd_B) * 4) / 5) / Worker_Count;
         else
            Per_C_B := 16 * 1024 * 1024;
         end if;

         Slots := Per_C_B / Dyn_Conn_Bytes;
         if Slots < 64 then
            Slots := 64;
         elsif Slots > Unsigned_64 (App_Max_Connections) then
            Slots := Unsigned_64 (App_Max_Connections);
         end if;
         if Slots * Worker_Count > Unsigned_64 (App_Max_Connections) then
            Slots := Unsigned_64 (App_Max_Connections) / Worker_Count;
            if Slots < 64 then
               Slots := 64;
            end if;
         end if;

         Conns_2M  := ((Slots * Dyn_Conn_Bytes + Two_MiB - 1) / Two_MiB) * Two_MiB;
         Stride_B  := Shard_2M + Conns_2M;
         Tot_Map_B := Unsigned_64 (Active_SMP) * Stride_B;

         Plat.Ensure_Physical_Mapped
           (Phys_Base  => NakedCore.Phys_Addr (Base_PA),
            Size_Bytes => NakedCore.Word_64 (Tot_Map_B),
            Is_MMIO    => False,
            Success    => Map_OK);
         if not Map_OK then
            NakedCore.Boot.Panic ("Ensure_Physical_Mapped failed for SMP Shards/Conns");
         end if;

         Per_Core_Conns := Positive (Slots);
         Dyn_Max_Conns  := Per_Core_Conns * Positive (Worker_Count);
         Dyn_Mapped_MB  := Tot_Map_B / (1024 * 1024);
         Cfg.App_Cfg.Soft_Max_Connections := Per_Core_Conns;
      end;

      for C in 0 .. Active_SMP - 1 loop
         Attach_Core_Memory
           (Core_I     => SMP_Core_Idx (C),
            Shard_Phys => Base_PA + Unsigned_64 (C) * Stride_B,
            Conns_Phys => Base_PA + Unsigned_64 (C) * Stride_B + Shard_2M,
            Max_Slots  => Per_Core_Conns);
      end loop;
   end;

   FFI_Bind (Is_V6 => False, Addr16 => Addr16, Port => 443,
             Reuse_Port => False, Status => St);
   if St /= Ok then
      NakedCore.Boot.Panic ("NIC bind :443 failed (e1000/I219-LM and VirtIO-Net)");
   end if;

   Ser.Put_Line ("[NakedQUIC] Testing per-core 2MiB stack trampolines...");
   Call_On_Big_Stack (Do_Ping'Address);
   Ser.Put_Line
     ("[NakedQUIC] READY ip=" & NakedWT_IP_Config.IP_Label &
      " udp=443 alpn=h3 tls13=SPARKNaCl aesni=" &
      (if C_Has_AESNI /= 0 then "1" else "0") &
      " pclmul=" &
      (if C_Has_PCLMUL /= 0 then "1" else "0"));
   Win_Start_Ck := Plat.Clock_Ticks;

   loop
      FFI_Monotonic_Ms (Now_Ms);

      --  Drain up to 32 RX frames per burst & steer by (Src_IP, Src_Port) hash
      Rx_Burst := 0;
      loop
         FFI_Recv_ECN (Is_V6, P_Addr, P_Port, P_Data, P_Len, P_ECN, Got, St);
         exit when not Got or else P_Len = 0;

         Peer :=
           (Addr => (Family => IPv4,
                     V4     => (P_Addr (1), P_Addr (2), P_Addr (3), P_Addr (4))),
            Port => P_Port);
         Wire.Data   := P_Data;
         Wire.Length := P_Len;

         if Active_SMP > 1 then
            declare
               H : Unsigned_32 :=
                 Shift_Left (Unsigned_32 (P_Addr (4)), 16)
                 xor Unsigned_32 (P_Port);
               Is_Long : constant Boolean :=
                 Wire.Length > 0 and then (Wire.Data (1) and 16#80#) /= 0;
            begin
               --  Avalanche mix so (Src_IP, Src_Port) spreads evenly across
               --  configured worker cores without modulo hotspot skew.
               H := (H xor Shift_Right (H, 16)) * 16#7FEB_352D#;
               H := (H xor Shift_Right (H, 15)) * 16#846C_A68B#;
               H := H xor Shift_Right (H, 16);
               Target_C := Select_Target_Core (H, Is_Long);
            end;
         else
            Target_C := 0;
         end if;
         Enqueue_Core_Pkt (Target_C, Peer, Wire, Now_Ms);

         Rx_Burst := Rx_Burst + 1;
         exit when Rx_Burst >= 64;
      end loop;

      --  On SMP systems Core 0 is dedicated to nonstop NIC RX polling so
      --  I219-LM's 256-entry RX ring never overflows (MPC=0) during TLS bursts.
      if Active_SMP = 1 then
         Run_Core_Step (0);
      elsif Rx_Burst = 0 then
         NakedCore.CPU.Pause;
      end if;

      if Now_Ms >= Last_Stat_Ms + 1_000 then
         Last_Stat_Ms := Now_Ms;
         declare
            T1_Ck    : constant NakedCore.Word_64 := Plat.Clock_Ticks;
            T_Line   : String (1 .. 160) := (others => ' ');
            T_Len    : Natural := 0;
            C_Line   : String (1 .. 160) := (others => ' ');
            C_Len    : Natural := 0;
            M_Line   : String (1 .. 160) := (others => ' ');
            M_Len    : Natural := 0;
            N_Line   : String (1 .. 160) := (others => ' ');
            N_Len    : Natural := 0;
            All_Ln   : String (1 .. 512) := (others => ' ');
            All_L    : Natural := 0;
            Sum_PPS  : NakedCore.Word_64 := 0;
            Sum_Us   : NakedCore.Word_64 := 0;
            Max_Us   : NakedCore.Word_64 := 0;
         begin
            Total_Ck := (if T1_Ck > Win_Start_Ck then T1_Ck - Win_Start_Ck else 1);
            Win_Start_Ck := T1_Ck;

            for C in 0 .. Active_SMP - 1 loop
               declare
                  BCk : constant NakedCore.Word_64 := Mailboxes (C).Busy_Ck;
                  Cnt : constant NakedCore.Word_64 := Mailboxes (C).Pkt_Cnt;
                  SUs : constant NakedCore.Word_64 := Mailboxes (C).Pkt_SumUs;
                  MUs : constant NakedCore.Word_64 := Mailboxes (C).Pkt_MaxUs;
               begin
                  Mailboxes (C).Busy_Ck   := 0;
                  Mailboxes (C).Pkt_Cnt   := 0;
                  Mailboxes (C).Pkt_SumUs := 0;
                  Mailboxes (C).Pkt_MaxUs := 0;
                  if BCk >= Total_Ck then
                     Mailboxes (C).CPU_Pct := 100;
                  else
                     Mailboxes (C).CPU_Pct := Unsigned_64 ((BCk * 100) / Total_Ck);
                  end if;
                  Sum_PPS := Sum_PPS + Cnt;
                  Sum_Us  := Sum_Us + SUs;
                  if MUs > Max_Us then
                     Max_Us := MUs;
                  end if;
               end;
            end loop;

            Read_CPU_Temp_C (Temp_C, Temp_OK);
            App_S (T_Line, T_Len, "[TELEM] up=");
            App_U (T_Line, T_Len, Unsigned_64 (Now_Ms / 1_000));
            App_S (T_Line, T_Len, "s temp=");
            if Temp_OK then
               App_U (T_Line, T_Len, Temp_C);
               App_S (T_Line, T_Len, "C");
            else
               App_S (T_Line, T_Len, "n/a");
            end if;
            App_S (T_Line, T_Len, " hs=");
            App_U (T_Line, T_Len, Unsigned_64 (Total_Handshakes));
            App_S (T_Line, T_Len, " conns=");
            App_U (T_Line, T_Len, Unsigned_64 (Total_Active_Conns));
            App_S (T_Line, T_Len, " rx=");
            App_U (T_Line, T_Len, Unsigned_64 (Total_Packets_Rx));
            App_S (T_Line, T_Len, " tx=");
            App_U (T_Line, T_Len, Unsigned_64 (Total_Packets_Tx));
            App_S (T_Line, T_Len, " err=");
            App_U (T_Line, T_Len, Unsigned_64 (Total_Send_Errors));
            App_S (T_Line, T_Len, " qd=");
            App_U (T_Line, T_Len, Unsigned_64 (Total_MB_Drops));

            App_S (C_Line, C_Len, "[CORES] ");
            App_U (C_Line, C_Len, Unsigned_64 (Active_SMP));
            App_S (C_Line, C_Len, "/");
            App_U (C_Line, C_Len, Unsigned_64 (Caps.Detected_Cores));
            for C in 0 .. Active_SMP - 1 loop
               App_S (C_Line, C_Len, " c");
               App_U (C_Line, C_Len, Unsigned_64 (C));
               App_S (C_Line, C_Len, "=");
               App_U (C_Line, C_Len, Mailboxes (C).CPU_Pct);
               App_S (C_Line, C_Len, "%");
            end loop;

            App_S (M_Line, M_Len, "[DEBUG] ram_mb=");
            App_U (M_Line, M_Len, Unsigned_64 (Caps.Usable_RAM_Bytes / (1024 * 1024)));
            App_S (M_Line, M_Len, " max_c=");
            App_U (M_Line, M_Len, Unsigned_64 (Dyn_Max_Conns));
            App_S (M_Line, M_Len, " map_mb=");
            App_U (M_Line, M_Len, Dyn_Mapped_MB);
            App_S (M_Line, M_Len, " cb=");
            App_U (M_Line, M_Len, Dyn_Conn_Bytes);
            App_S (M_Line, M_Len, " avg_us=");
            App_U (M_Line, M_Len, (if Sum_PPS > 0 then Unsigned_64 (Sum_Us / Sum_PPS) else 0));
            App_S (M_Line, M_Len, " max_us=");
            App_U (M_Line, M_Len, Unsigned_64 (Max_Us));
            App_S (M_Line, M_Len, " pps=");
            App_U (M_Line, M_Len, Unsigned_64 (Sum_PPS));

            App_S (All_Ln, All_L, T_Line (1 .. T_Len));
            App_S (All_Ln, All_L, (1 => ASCII.LF));
            App_S (All_Ln, All_L, C_Line (1 .. C_Len));
            App_S (All_Ln, All_L, (1 => ASCII.LF));
            App_S (All_Ln, All_L, M_Line (1 .. M_Len));
            NakedQUIC_E1000.Set_Telemetry_Summary (All_Ln (1 .. All_L));
            NakedQUIC_E1000.Format_NIC_Telemetry (N_Line, N_Len);

            if FB.Is_Active then
               FB.Draw_HUD_Line (0, "=== NAKEDWT SMP (" & NakedWT_IP_Config.IP_Label & " :443 / udp :9443) ===", Accent => True);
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
