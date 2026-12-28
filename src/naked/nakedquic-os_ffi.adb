------------------------------------------------------------------------------
--  NakedQUIC.OS_FFI (Bare-Metal NakedCore / VirtIO-Net Body)                --
--  License: Apache-2.0 | Zero POSIX | Zero Libc | Zero OpenSSL             --
--                                                                          --
--  Routes QUIC UDP :443 I/O directly through NakedQUIC_Virtio (which       --
--  handles ARP + ICMP Echo + IPv4 + UDP via NakedCore.Drivers.Virtio.Net). --
------------------------------------------------------------------------------
pragma SPARK_Mode (Off);

with Interfaces;            use Interfaces;
with System.Machine_Code;    use System.Machine_Code;
with NakedCore;
with NakedCore.Networking;
with NakedCore.Networking.UDP;
with NakedQUIC_NIC_Adapter;
with NakedQUIC_Virtio;
with NakedQUIC_E1000;

package body NakedQUIC.OS_FFI is

   use type NakedCore.Status_Code;
   package Net renames NakedCore.Networking;

   Local_IP_Default : constant Net.IPv4_Address := (10, 0, 2, 15);
   Mask_Default     : constant Net.IPv4_Address := (255, 255, 255, 0);
   GW_Default       : constant Net.IPv4_Address := (10, 0, 2, 2);

   NIC_St      : NakedQUIC_NIC_Adapter.QUIC_NIC_State;
   Use_E1000   : Boolean     := False;
   Bound_Port  : Port_Number := 443;
   Is_Bound    : Boolean     := False;
   Tick_Ms     : U64         := 0;
   Poll_Count  : U64         := 0;
   Last_MAC    : Net.MAC_Address := Net.Broadcast_MAC;

   function CPU_Has_RDRAND return Boolean is
      ECX : Unsigned_32 := 0;
   begin
      Asm ("mov $1, %%eax; cpuid",
           Outputs  => Unsigned_32'Asm_Output ("=c", ECX),
           Clobber  => "eax, ebx, edx, cc",
           Volatile => True);
      return (ECX and 16#4000_0000#) /= 0;
   end CPU_Has_RDRAND;

   procedure RDRAND_U64 (Val : out Unsigned_64; Ok_Flag : out Boolean) is
      Res : Unsigned_64 := 0;
      CF  : Unsigned_8  := 0;
   begin
      for Attempt in 1 .. 10 loop
         Asm ("rdrand %0; setc %1",
              Outputs  => (Unsigned_64'Asm_Output ("=r", Res),
                           Unsigned_8'Asm_Output  ("=qm", CF)),
              Clobber  => "cc",
              Volatile => True);
         if CF /= 0 then
            Val     := Res;
            Ok_Flag := True;
            return;
         end if;
      end loop;
      Val     := 0;
      Ok_Flag := False;
   end RDRAND_U64;

   procedure FFI_Bind
     (Is_V6      : Boolean;
      Addr16     : Addr16_Bytes;
      Port       : Port_Number;
      Reuse_Port : Boolean;
      Status     : out Status_Code)
   is
      pragma Unreferenced (Is_V6, Reuse_Port);
      IP     : Net.IPv4_Address := Local_IP_Default;
      Net_St : NakedCore.Status_Code;
   begin
      if (for some I in 1 .. 4 => Addr16 (I) /= 0) then
         IP := (NakedCore.Byte (Addr16 (1)),
                NakedCore.Byte (Addr16 (2)),
                NakedCore.Byte (Addr16 (3)),
                NakedCore.Byte (Addr16 (4)));
      end if;
      Bound_Port := Port;
      Use_E1000  := False;
      NakedQUIC_E1000.Discover_And_Start
        (St       => NIC_St,
         Local_IP => IP,
         Mask     => Mask_Default,
         Gateway  => GW_Default,
         Port     => NakedCore.Networking.Port_Number (Port),
         Status   => Net_St);
      if Net_St = NakedCore.Status_OK then
         Use_E1000 := True;
      else
         NakedQUIC_Virtio.Start
           (St       => NIC_St,
            Local_IP => IP,
            Mask     => Mask_Default,
            Gateway  => GW_Default,
            Port     => NakedCore.Networking.Port_Number (Port),
            Status   => Net_St);
      end if;
      Is_Bound := (Net_St = NakedCore.Status_OK);
      Status   := (if Is_Bound then Ok else IO_Error);
   end FFI_Bind;

   function FFI_Has_Reuseport_LB return Boolean is (False);

   procedure FFI_Bind_Workers
     (Num_Workers : Positive;
      Is_V6       : Boolean;
      Addr16      : Addr16_Bytes;
      Port        : Port_Number;
      Status      : out Status_Code)
   is
      pragma Unreferenced (Num_Workers);
   begin
      FFI_Bind (Is_V6, Addr16, Port, False, Status);
   end FFI_Bind_Workers;

   procedure FFI_Activate_Worker (Worker_ID : Positive) is
      pragma Unreferenced (Worker_ID);
   begin
      null;
   end FFI_Activate_Worker;

   procedure FFI_Park_Worker (Worker_ID : Positive; Timeout_Ms : Integer) is
      pragma Unreferenced (Worker_ID, Timeout_Ms);
   begin
      null;
   end FFI_Park_Worker;

   procedure FFI_Unpark_Worker (Worker_ID : Positive) is
      pragma Unreferenced (Worker_ID);
   begin
      null;
   end FFI_Unpark_Worker;

   procedure FFI_CPU_Relax is
   begin
      null;
   end FFI_CPU_Relax;

   procedure FFI_Send_ECN
     (Is_V6   : Boolean;
      Addr16  : Addr16_Bytes;
      Port    : Port_Number;
      Data    : Datagram_Buffer;
      Len     : Positive;
      Raw_ECN : Raw_ECN_Bits;
      Status  : out Status_Code)
   is
      pragma Unreferenced (Is_V6, Raw_ECN);
      Dst_IP  : constant Net.IPv4_Address :=
        (NakedCore.Byte (Addr16 (1)),
         NakedCore.Byte (Addr16 (2)),
         NakedCore.Byte (Addr16 (3)),
         NakedCore.Byte (Addr16 (4)));
      Payload : NakedCore.Byte_Array (1 .. Len);
      Net_St  : NakedCore.Status_Code;
   begin
      if not Is_Bound then
         Status := Closed;
         return;
      end if;
      for I in 1 .. Len loop
         Payload (I) := NakedCore.Byte (Data (I));
      end loop;
      if Use_E1000 then
         NakedQUIC_E1000.Send_QUIC
           (St       => NIC_St,
            Dst_MAC  => Last_MAC,
            Dst_IP   => Dst_IP,
            Src_Port => NakedCore.Networking.Port_Number (Bound_Port),
            Dst_Port => NakedCore.Networking.Port_Number (Port),
            Payload  => Payload,
            Status   => Net_St);
      else
         NakedQUIC_Virtio.Send_QUIC
           (St       => NIC_St,
            Dst_MAC  => Last_MAC,
            Dst_IP   => Dst_IP,
            Src_Port => NakedCore.Networking.Port_Number (Bound_Port),
            Dst_Port => NakedCore.Networking.Port_Number (Port),
            Payload  => Payload,
            Status   => Net_St);
      end if;
      Status := (if Net_St = NakedCore.Status_OK then Ok else IO_Error);
   end FFI_Send_ECN;

   procedure FFI_Send_Batch_ECN
     (Items  : TX_Batch_Array;
      Count  : TX_Batch_Count;
      Status : out Status_Code)
   is
      A16 : Addr16_Bytes := (others => 0);
      St  : Status_Code := Ok;
   begin
      Status := Ok;
      for I in 1 .. Count loop
         if Items (I).Dest.Addr.Family = IPv4 then
            for K in 1 .. 4 loop
               A16 (K) := Items (I).Dest.Addr.V4 (K);
            end loop;
         end if;
         FFI_Send_ECN
           (Items (I).Dest.Addr.Family = IPv6, A16, Items (I).Dest.Port,
            Items (I).Pkt.Data, Items (I).Pkt.Length, 0, St);
         if St /= Ok then
            Status := St;
         end if;
      end loop;
   end FFI_Send_Batch_ECN;

   procedure FFI_Recv_ECN
     (Is_V6      : out Boolean;
      Addr16     : out Addr16_Bytes;
      Port       : out Port_Number;
      Data       : out Datagram_Buffer;
      Out_Len    : out Datagram_Length;
      Raw_ECN    : out Raw_ECN_Bits;
      Got_Packet : out Boolean;
      Status     : out Status_Code)
   is
      RX_Frame : Net.Frame_Buffer;
      Q_View   : NakedCore.Networking.UDP.UDP_Datagram_View;
      Q_MAC    : Net.MAC_Address;
      Has_Q    : Boolean;
      Net_St   : NakedCore.Status_Code;
   begin
      Is_V6      := False;
      Addr16     := (others => 0);
      Port       := 0;
      Data       := (others => 0);
      Out_Len    := 0;
      Raw_ECN    := 0;
      Got_Packet := False;
      if not Is_Bound then
         Status := Closed;
         return;
      end if;

      Tick_Ms := Tick_Ms + 1;
      if Use_E1000 then
         NakedQUIC_E1000.Poll_RX
           (St        => NIC_St,
            Port      => NakedCore.Networking.Port_Number (Bound_Port),
            Now_Ms    => Unsigned_64 (Tick_Ms),
            RX_Frame  => RX_Frame,
            QUIC_View => Q_View,
            QUIC_MAC  => Q_MAC,
            Has_QUIC  => Has_Q,
            Status    => Net_St);
      else
         NakedQUIC_Virtio.Poll_RX
           (St        => NIC_St,
            Port      => NakedCore.Networking.Port_Number (Bound_Port),
            Now_Ms    => Unsigned_64 (Tick_Ms),
            RX_Frame  => RX_Frame,
            QUIC_View => Q_View,
            QUIC_MAC  => Q_MAC,
            Has_QUIC  => Has_Q,
            Status    => Net_St);
      end if;

      Status := Ok;
      if Has_Q and then Q_View.Payload_Len > 0
        and then Q_View.Payload_Len <= Max_Datagram_Size
      then
         Last_MAC   := Q_MAC;
         Got_Packet := True;
         Port       := Port_Number (Q_View.Src_Port);
         Out_Len    := Q_View.Payload_Len;
         for K in 1 .. 4 loop
            Addr16 (K) := Byte (Q_View.Src_IP (K));
         end loop;
         for I in 1 .. Q_View.Payload_Len loop
            Data (I) := Byte (RX_Frame (Q_View.Payload_First - 1 + I));
         end loop;
      end if;
   end FFI_Recv_ECN;

   procedure FFI_Recv_Batch_ECN
     (Items  : in out RX_Batch_Array;
      Count  : out RX_Batch_Count;
      Status : out Status_Code)
   is
      Is_V6  : Boolean;
      A16    : Addr16_Bytes;
      P      : Port_Number;
      D      : Datagram_Buffer;
      L      : Datagram_Length;
      ECN    : Raw_ECN_Bits;
      Got    : Boolean;
      St     : Status_Code;
   begin
      Count  := 0;
      Status := Ok;
      if not Is_Bound then
         Status := Closed;
         return;
      end if;
      FFI_Recv_ECN (Is_V6, A16, P, D, L, ECN, Got, St);
      Status := St;
      if St = Ok and then Got then
         Count := 1;
         Items (1).From.Addr := (Family => IPv4, V4 => (A16 (1), A16 (2), A16 (3), A16 (4)));
         Items (1).From.Port := P;
         Items (1).Pkt.Data   := D;
         Items (1).Pkt.Length := L;
         Items (1).Rx_ECN     := ECN_Not_ECT;
      end if;
   end FFI_Recv_Batch_ECN;

   procedure FFI_Wait_Readable
     (Timeout_Ms : Natural;
      Readable   : out Boolean;
      Status     : out Status_Code)
   is
      pragma Unreferenced (Timeout_Ms);
   begin
      if Is_Bound then
         Readable := True;
         Status   := Ok;
      else
         Readable := False;
         Status   := Closed;
      end if;
   end FFI_Wait_Readable;

   procedure FFI_Close is
   begin
      Is_Bound := False;
   end FFI_Close;

   --  Hardware CSPRNG via x86_64 RDRAND (Intel/AMD/QEMU -cpu max).
   --  Fail-closed: returns IO_Error if RDRAND is absent or fails all retries.
   procedure FFI_Random_Bytes
     (Buf    : out Byte_Array;
      Status : out Status_Code)
   is
      Pos  : Natural := Buf'First;
      Word : Unsigned_64;
      Good : Boolean;
   begin
      if not CPU_Has_RDRAND then
         Buf    := (others => 0);
         Status := IO_Error;
         return;
      end if;
      while Pos <= Buf'Last loop
         RDRAND_U64 (Word, Good);
         if not Good then
            Buf    := (others => 0);
            Status := IO_Error;
            return;
         end if;
         for K in 0 .. 7 loop
            exit when Pos > Buf'Last;
            Buf (Pos) := Byte (Shift_Right (Word, K * 8) and 16#FF#);
            Pos       := Pos + 1;
         end loop;
      end loop;
      Status := Ok;
   end FFI_Random_Bytes;

   procedure FFI_Monotonic_Ms (Now_Ms : out U64) is
   begin
      Poll_Count := Poll_Count + 1;
      if (Poll_Count mod 50_000) = 0 then
         Tick_Ms := Tick_Ms + 1;
      end if;
      Now_Ms := Tick_Ms;
   end FFI_Monotonic_Ms;

   procedure FFI_Install_Signals (Reset_Flags : Boolean) is
      pragma Unreferenced (Reset_Flags);
   begin
      null;
   end FFI_Install_Signals;

   procedure FFI_Check_Shutdown (Shutdown : out Boolean) is
   begin
      Shutdown := False;
   end FFI_Check_Shutdown;

   procedure FFI_Take_Reload (Reload : out Boolean) is
   begin
      Reload := False;
   end FFI_Take_Reload;

   procedure FFI_Set_Exit_Failure is
   begin
      null;
   end FFI_Set_Exit_Failure;

   procedure FFI_OS_Exit (Code : Natural) is
      pragma Unreferenced (Code);
   begin
      loop
         null;
      end loop;
   end FFI_OS_Exit;

   procedure FFI_Log_Line (Msg : String) is
      pragma Unreferenced (Msg);
   begin
      null;
   end FFI_Log_Line;

   function FFI_Arg_Count return Natural is (0);
   function Spec_CLI_Arg (Idx : Positive) return Ghost_CLI_Arg is
      pragma Unreferenced (Idx);
      R : Ghost_CLI_Arg;
   begin
      return R;
   end Spec_CLI_Arg;
   function FFI_Arg_Is_Nonempty (Idx : Positive) return Boolean is
      pragma Unreferenced (Idx);
   begin
      return False;
   end FFI_Arg_Is_Nonempty;
   procedure FFI_Get_Arg
     (Idx : Positive; Buf : out CLI_Arg_Buffer;
      Len : out CLI_Arg_Len_Type; Truncated : out Boolean)
   is
      pragma Unreferenced (Idx);
   begin
      Buf := (others => ' '); Len := 0; Truncated := False;
   end FFI_Get_Arg;

   procedure FFI_Open_Config_File (Path : String; Opened : out Boolean) is
      pragma Unreferenced (Path);
   begin
      Opened := False;
   end FFI_Open_Config_File;
   procedure FFI_Read_Config_Line
     (Buf      : out Cfg_Line_Buffer;
      Len      : out Cfg_Line_Len_Type;
      EOF      : out Boolean;
      Overflow : out Boolean)
   is
   begin
      Buf := (others => ' '); Len := 0; EOF := True; Overflow := False;
   end FFI_Read_Config_Line;
   procedure FFI_Close_Config_File is
   begin
      null;
   end FFI_Close_Config_File;

   procedure FFI_Load_Cert_Path
     (Path   : String;
      Buf    : out Byte_Array;
      Length : out Natural;
      Loaded : out Boolean)
   is
      pragma Unreferenced (Path);
   begin
      Buf := (others => 0); Length := 0; Loaded := False;
   end FFI_Load_Cert_Path;

   procedure FFI_Load_Key_Path
     (Path   : String;
      Seed   : out Byte_Array;
      Loaded : out Boolean)
   is
      pragma Unreferenced (Path);
   begin
      Seed := (others => 0); Loaded := False;
   end FFI_Load_Key_Path;

   procedure FFI_Load_Any_Key_Path
     (Path     : String;
      Seed     : out Byte_Array;
      RSA_DER  : out Byte_Array;
      RSA_Len  : out Natural;
      Key_Kind : out Natural;
      Loaded   : out Boolean)
   is
      pragma Unreferenced (Path);
   begin
      Seed := (others => 0); RSA_DER := (others => 0);
      RSA_Len := 0; Key_Kind := 0; Loaded := False;
   end FFI_Load_Any_Key_Path;

   procedure FFI_Load_Raw_Path
     (Path   : String;
      Buf    : out Byte_Array;
      Length : out Natural;
      Loaded : out Boolean)
   is
      pragma Unreferenced (Path);
   begin
      Buf := (others => 0); Length := 0; Loaded := False;
   end FFI_Load_Raw_Path;

   procedure FFI_Read_WWW_Path
     (Root_Path   : String;
      Rel_Path    : Byte_Array;
      Path_Len    : Positive;
      File_Offset : U64;
      Buf         : out Byte_Array;
      Bytes_Read  : out Natural;
      Total_Size  : out U64;
      Found       : out Boolean)
   is
      pragma Unreferenced (Root_Path, Rel_Path, Path_Len, File_Offset);
   begin
      Buf := (others => 0); Bytes_Read := 0; Total_Size := 0; Found := False;
   end FFI_Read_WWW_Path;

   procedure FFI_Map_Zero_BSS (Arr : out Array_Type) is
   begin
      for I in Arr'Range loop
         null;
      end loop;
   end FFI_Map_Zero_BSS;

   procedure FFI_Reclaim_Tail_Pages
     (Arr   : in out Array_Type;
      First : Index_Type;
      Last  : Index_Type)
   is
      pragma Unreferenced (Arr, First, Last);
   begin
      null;
   end FFI_Reclaim_Tail_Pages;

end NakedQUIC.OS_FFI;
